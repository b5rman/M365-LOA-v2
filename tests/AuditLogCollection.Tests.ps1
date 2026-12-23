using module ..\modules\Classes.psm1
# AuditLogCollection.Tests.ps1 -- Pester tests for modules/AuditLogCollection.psm1 (the audit-log collector) and, from Task 6 on, for the
# Exchange preflight Get-UnifiedAuditLogIngestionState in modules/ExoCollection.psm1. Each Describe covers one function of a module.
#
# Fixture protocol shared by every audit-log container: dot-source tests/AuditLogTestFixtures.ps1 in BeforeAll, call
# Reset-LoaAuditTestFixtures in the BeforeEach of any Describe that touches a mock, and call Remove-LoaAuditTestFixtures
# in the last AfterAll.
#
# One BeforeAll / AfterAll / BeforeEach / AfterEach per block (the file or a Describe); a second one of the same kind
# silently replaces the first (measured 2026-10-18 with a two-block spike: the first BeforeAll's variables were not
# visible and the first AfterAll never ran). Whatever several Describes share therefore belongs INSIDE the file's single
# BeforeAll / AfterAll, or in a Describe's own block.
#
# $PSDefaultParameterValues: a scriptblock VALUE is not the default. The engine RUNS it at every bind and its output becomes
# the default (measured 2026-10-18 on pwsh 7.6.4). To default a scriptblock parameter such as -Clock or -Sleep, assign a block
# that RETURNS the scriptblock: $PSDefaultParameterValues['Cmd:Clock'] = { $global:LoaAuditTestTick }.

BeforeAll {
    . "$PSScriptRoot\AuditLogTestFixtures.ps1"
    # Pinned like pester.yml and the suite runner: a by-name import loads a newer installed SDK beside the pin.
    Import-Module Microsoft.Graph.Authentication -RequiredVersion 2.36.1 -ErrorAction Stop
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:now = [datetime]::new(2026, 10, 18, 12, 0, 0, [DateTimeKind]::Utc)
    # The module's own source, for the source pins (a $PSScriptRoot path does not resolve inside an It).
    $script:auditLogModulePath = (Resolve-Path "$PSScriptRoot\..\modules\AuditLogCollection.psm1").Path
    # The repository root, for the static pin over the production PowerShell (revision 8d).
    $script:auditLogRepoRoot = (Resolve-Path "$PSScriptRoot\..").Path
    # Runs the private wrapper inside the module. $Arguments are its parameters (Method, Uri, Deadline ...); the fake clock
    # and the advancing sleep are added, the sleep unless the caller supplies its own. Returns the outcome hashtable.
    function script:Invoke-AuditRequest([hashtable]$Arguments, [scriptblock]$Sleep = $global:LoaAuditTestAdvance) {
        InModuleScope AuditLogCollection -Parameters @{ callArguments = $Arguments; tick = $global:LoaAuditTestTick; sleepBlock = $Sleep } {
            param($callArguments, $tick, $sleepBlock)
            Invoke-AuditLogRequest @callArguments -Clock $tick -Sleep $sleepBlock
        }
    }
    # Installs a module-scope Invoke-GraphWithRetry mock that plays a script: one step per call, the last step repeating.
    # A step is @{ Status = <int>; RetryAfter = <int> } (throws that HTTP error, with a Retry-After header when above zero),
    # @{ Response = <object> } (returns it) or @{ IdPrefix = <text> } (answers like the queries POST, with a search id that
    # names the call: @{ id = '<text><call number>'; status = 'notStarted' }). Every call records the parameters it was given
    # in $global:LoaAuditTestCounter.seen. The mock reads only globals (harness H1, H2).
    function script:Install-ScriptedGraphMock([object[]]$Steps) {
        $global:LoaAuditTestCounter.steps = $Steps
        $global:LoaAuditTestCounter.seen = [System.Collections.Generic.List[object]]::new()
        InModuleScope AuditLogCollection {
            Mock Invoke-GraphWithRetry {
                $state = $global:LoaAuditTestCounter
                $state.v++
                $state.seen.Add(@{ Method = $Method; Uri = $Uri; Body = $Body; MaxRetries = $MaxRetries; ContentType = $ContentType })
                $step = $state.steps[[math]::Min($state.v, $state.steps.Count) - 1]
                if ($step.ContainsKey('Status')) { throw (New-LoaAuditTestGraphError $step.Status $step.RetryAfter) }
                if ($step.ContainsKey('IdPrefix')) { return @{ id = "$($step.IdPrefix)$($state.v)"; status = 'notStarted' } }
                $step.Response
            }
        }
    }
    # Installs a mock of Invoke-MgGraphRequest in the Helpers module scope, BENEATH the real Invoke-GraphWithRetry, that plays a script: one step per
    # call, the last step repeating. It models the Graph SDK 2.36.1 on a failure BEFORE the request is sent (InvokeMgGraphRequest.cs, ProcessRecord;
    # an HTTP 4xx/5xx writes no record): a step with Record first WRITES a non-terminating error record, a PipelineStoppedException ("The pipeline
    # has been stopped."), and then does the rest of the step. The
    # record is written with an explicit -ErrorAction Continue because Pester runs every scope, the global one included, under
    # $ErrorActionPreference = 'Stop' (measured on 5.7.1), which would turn a plain write into a throw. A step is a hashtable:
    #   Record    write the error record first
    #   Status    then throw an HttpResponseException-shaped error with this HTTP status (RetryAfter seconds in its Retry-After header when above 0)
    #   Throw     or throw this exception object
    #   Response  or return this object
    # A step with none of the last three returns nothing. Every call is counted in $global:LoaAuditTestCounter.sdkCalls and its URI kept in .sdkUris.
    # The mock reads only globals (harness H1, H2).
    function script:Install-SdkRecordMock([object[]]$Steps) {
        $global:LoaAuditTestCounter.sdkSteps = $Steps
        $global:LoaAuditTestCounter.sdkCalls = 0
        $global:LoaAuditTestCounter.sdkUris = [System.Collections.Generic.List[string]]::new()
        InModuleScope Helpers {
            Mock Invoke-MgGraphRequest {
                $state = $global:LoaAuditTestCounter
                $state.sdkCalls++
                $state.sdkUris.Add([string]$Uri)
                $step = $state.sdkSteps[[math]::Min($state.sdkCalls, $state.sdkSteps.Count) - 1]
                if ($step.ContainsKey('Record')) { Write-Error -Exception ([System.Management.Automation.PipelineStoppedException]::new()) -ErrorAction Continue }
                if ($step.ContainsKey('Status')) { throw (New-LoaAuditTestGraphError $step.Status $step.RetryAfter) }
                if ($step.ContainsKey('Throw')) { throw $step.Throw }
                if ($step.ContainsKey('Response')) { $step.Response }
            }
        }
    }
    # The module's count of the error records its attempt function kept off the console (the module-scope counter of Invoke-AuditLogGraphAttempt).
    function script:Get-HiddenRecordCount {
        InModuleScope AuditLogCollection { $script:AuditLogHiddenErrorRecordCount }
    }
    # A Graph auditLogRecord shaped as Invoke-MgGraphRequest returns it (checked against Microsoft.Graph.Authentication
    # 2.36.1): a case-insensitive Hashtable whose createdDateTime is a [datetime] of Kind Utc and whose auditData is a nested
    # Hashtable. Called from test code only, so a script-scope function is enough (no module-scope mock reads it).
    function script:New-AuditRecord([string]$Id, [string]$Op, [string]$Upn, [datetime]$At, [hashtable]$Data = @{}, [string]$UserType = 'regular') {
        @{ id = $Id; createdDateTime = $At.ToUniversalTime(); operation = $Op; userPrincipalName = $Upn; userType = $UserType; service = 'Test'; auditData = $Data }
    }
    # The text of every Write-Log line of one level that the Start-AuditLogQueries Describe's module-scope Write-Log mock
    # captured in $global:LoaAuditTestCounter.logs (the Describe's BeforeEach creates the list).
    function script:Get-LoggedMessages([string]$Level) {
        @($global:LoaAuditTestCounter.logs | Where-Object { $_.Level -eq $Level } | ForEach-Object { $_.Message })
    }
    # What each submission recorded by Install-ScriptedGraphMock asked for, in the order the POSTs were made, as
    # "<family> <slice end>". Read off the raw JSON text with regular expressions: ConvertFrom-Json would turn the ISO bounds
    # into [datetime] objects, and the property order of the body is not part of the contract.
    function script:Get-SubmittedSearches {
        @($global:LoaAuditTestCounter.seen | ForEach-Object {
            $family = [regex]::Match($_.Body, '"displayName":"LOA (\w+) ').Groups[1].Value
            $sliceEnd = [regex]::Match($_.Body, '"filterEndDateTime":"([^"]+)"').Groups[1].Value
            "$family $sliceEnd"
        })
    }

    # ---- Task 2a fixtures: the Copilot identity (plan revision 8, "AppIdentity before AppHost") ------------------------------
    # The identity of a Microsoft 365 Copilot interaction as Learn writes it (purview/audit-copilot, read 2026-10-18). A record that
    # carries it is IDENTITY-CONFIRMED, and only such a record's prompts count in CopilotPrompts: a test whose prompt must count builds
    # its record with this identity in auditData. A record with no identity at all is classified by its host alone (HOST-ONLY).
    $script:confirmedIdentity = 'Copilot.MicrosoftCopilot.Microsoft365Copilot'
    # The identity of a Copilot Studio agent as Learn writes it; Learn's own example runs it on AppHost Teams.
    $script:studioIdentity = 'Copilot.Studio.f4d97b45-1deb-40ce-9004-b473b79eab85'
    # The records one 'aggregates by class' row names, for one user: a comma-separated list, one record per name, each with its own id.
    #   studioPrompt             a Studio identity on Teams, one prompt
    #   confirmedPrompt          a Microsoft Copilot identity on Word, one prompt
    #   confirmedPromptNewHost   the same on a host outside Learn's table
    #   confirmedNoPrompt        a Microsoft Copilot identity on Word, message metadata and no prompt
    #   confirmedNoMeta          a Microsoft Copilot identity on Word, no message metadata
    #   hostOnlyPrompt           no identity on Word, one prompt
    #   hostOnly                 no identity on Word, message metadata and no prompt
    #   chatSurfaces             a Microsoft Copilot identity on each of BizChat, Bing, Edge, M365App and Office
    function script:New-ClassRecords([string]$Spec, [string]$Upn = 'class@example.test') {
        $onePrompt = @(@{ Id = 'p1'; isPrompt = $true }, @{ Id = 'p2'; isPrompt = $false })
        $noPrompt = @(@{ Id = 'p3'; isPrompt = $false })
        $count = 0
        foreach ($name in ($Spec -split ',')) {
            $count++
            $id = "$name-$count"
            switch ($name) {
                'studioPrompt' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ AppIdentity = $script:studioIdentity; CopilotEventData = @{ AppHost = 'Teams'; Messages = $onePrompt } } }
                'confirmedPrompt' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = $onePrompt } } }
                'confirmedPromptNewHost' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'NewHost'; Messages = $onePrompt } } }
                'confirmedNoPrompt' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = $noPrompt } } }
                'confirmedNoMeta' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word' } } }
                'hostOnlyPrompt' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = $onePrompt } } }
                'hostOnly' { New-AuditRecord $id 'CopilotInteraction' $Upn $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = $noPrompt } } }
                'chatSurfaces' { foreach ($chatHost in 'BizChat', 'Bing', 'Edge', 'M365App', 'Office') { New-AuditRecord "$id-$chatHost" 'CopilotInteraction' $Upn $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = $chatHost } } } }
                default { throw "New-ClassRecords: unknown record name '$name'" }
            }
        }
    }
    # The identity reading of one record, through the private function (the test script cannot call it directly).
    function script:Get-IdentityOf($Record) {
        InModuleScope AuditLogCollection -Parameters @{ record = $Record } { param($record) Get-AuditLogCopilotIdentity -Record $record }
    }
    # A submitted handle with ONE pending slice (family flow, Index 0, no search id) and a not-before time $NotBeforeSeconds after
    # $script:now: what Start leaves after a throttled first submission. Task 2a review item A.
    function script:New-WaitingHandle([double]$NotBeforeSeconds) {
        $waiting = New-Handle @('flow') 1
        $waiting.Slices[0].QueryId = ''; $waiting.Slices[0].Status = 'pending'; $waiting.Pending = @($waiting.Slices[0])
        $waiting.SubmitThrottled = $true
        $waiting.NotBeforeUtc = $script:now.AddTicks([long]($NotBeforeSeconds * 10000000))
        $waiting
    }
    # ---- Task 6 fixtures: the two 403 sentences (plan revision 8a) and the Retry-After doubles ---------------------------------------
    # What a warning says about a 403 depends on where it happened. Start's first submission is refused before any search was accepted, so
    # the application permission may be missing. A poll or a page is refused AFTER a search was accepted, so the permission that submits
    # searches is granted, and the drain's family warning says so with a sentence of its own. Both texts are fixed: a test that pins one
    # pins it exactly, and the two must never swap.
    $script:startPermissionSentence = 'the AuditLogsQuery.Read.All application permission may be missing'
    $script:drainPermissionSentence = 'refused with status 403 after the search was accepted, so AuditLogsQuery.Read.All is granted (Microsoft''s page for reading a search''s status names ThreatIntelligence.Read.All, which this audit does not request)'
    # Installs a module-scope Invoke-GraphWithRetry mock whose FIRST call takes $CallSeconds of the fake clock and then fails with a 429 whose
    # Retry-After header holds $Header exactly (a real response header, stored as text the way a service's answer is), and whose later calls
    # succeed. It reads only GLOBAL fixtures (harness H1, H2).
    function script:Install-RetryAfterMock([string]$Header, [double]$CallSeconds = 0) {
        $global:LoaAuditTestCounter.header = $Header
        $global:LoaAuditTestCounter.callSeconds = $CallSeconds
        InModuleScope AuditLogCollection {
            Mock Invoke-GraphWithRetry {
                $global:LoaAuditTestCounter.v++
                if ($global:LoaAuditTestCounter.v -eq 1) {
                    $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds($global:LoaAuditTestCounter.callSeconds)
                    $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]429)
                    [void]$response.Headers.TryAddWithoutValidation('Retry-After', [string]$global:LoaAuditTestCounter.header)
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('HTTP 429 (test)', $response)
                }
                @{ ok = 1 }
            }
        }
    }
    # A 429 response whose Retry-After header holds $Header exactly, or one with no Retry-After header at all when $Header is $null.
    function script:New-RetryAfterResponse($Header) {
        $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]429)
        [void]$response.Headers.TryAddWithoutValidation('X-Unrelated-Number', '99')
        if ($null -ne $Header) { [void]$response.Headers.TryAddWithoutValidation('Retry-After', [string]$Header) }
        $response
    }
    # A stand-in response that hands over $Header EXACTLY as written: a real response's header collection canonicalises every date its HTTP
    # stack can parse (RFC 850, asctime, a zone offset) into the IMF-fixdate of the same instant when it is enumerated, so only a double
    # shows what the function itself makes of the other forms. $null gives a response with no Retry-After header.
    function script:New-RetryAfterDouble($Header) {
        $headers = @([pscustomobject]@{ Key = 'X-Unrelated-Number'; Value = @('99') })
        if ($null -ne $Header) { $headers += [pscustomobject]@{ Key = 'Retry-After'; Value = @([string]$Header) } }
        [pscustomobject]@{ Headers = $headers }
    }
    # The seconds Get-AuditLogRetryAfterDelay reads from $Response at the clock reading $At ($null = no clock reading is passed in).
    function script:Get-RetryAfterDelay($Response, $At) {
        InModuleScope AuditLogCollection -Parameters @{ response = $Response; at = $At } {
            param($response, $at)
            if ($null -eq $at) { Get-AuditLogRetryAfterDelay -Response $response } else { Get-AuditLogRetryAfterDelay -Response $response -Now $at }
        }
    }
    # ---- Task 5 fixtures: the submitted handle, the drain's fake Graph router and the per-test setup ---------------------
    # A submitted handle as Start-AuditLogQueries leaves it, built from the module's own window and slice functions: $Slices
    # weekly slices (or the slices of a $WindowDays-day window), NEWEST FIRST (Index 0 ends at $script:now), listed slice by
    # slice and family by family as Start lists them, every slice 'submitted' and holding the search id "<family>-<index>".
    # A test turns a slice into a pending one by setting its Status to 'pending' and its QueryId to '' (what Start leaves)
    # or $null (what a hand-built handle may hold).
    function script:New-Handle([string[]]$Families, [int]$Slices, [int]$WindowDays = 0) {
        $days = if ($WindowDays -gt 0) { $WindowDays } else { 7 * $Slices }
        $window = Get-AuditLogWindow -ReportPeriod "D$days" -Now $script:now
        $listed = foreach ($cut in @(Get-AuditLogSlices -Window $window)) {
            foreach ($family in $Families) {
                @{ Family = $family; Index = $cut.Index; StartUtc = $cut.StartUtc; EndUtc = $cut.EndUtc; QueryId = "$family-$($cut.Index)"; Status = 'submitted' }
            }
        }
        @{
            Submitted = $true; SubmitThrottled = $false; NotBeforeUtc = $null; WindowDays = $window.WindowDays
            WindowStartUtc = $window.StartUtc; WindowEndUtc = $window.EndUtc; IngestionEnabled = $true
            Slices = @($listed); Pending = @(); SkipReason = ''
        }
    }
    # The state the drain's fake Graph router keeps beside what Reset-LoaAuditTestFixtures creates in the shared fake. Call it
    # right after that reset.
    #   PostScript    one entry per POST CALL (a wrapper attempt is a call): $null accepts it, @{ Status; RetryAfter } fails it
    #   PostCalls / PostTimes   every POST call and the fake clock at that call; Posts / PostedBodies count the accepted ones
    #   CallLog       every call in order: 'POST', 'poll:<id>' and 'page:<id>' (one per page request)
    #   PollCounts / PollLog    status polls per search id, and (id, clock) per poll call
    #   Queries[id]   a queue of poll answers, the last repeating; @{ HttpStatus; RetryAfter } fails that poll;
    #                 DefaultQuery answers an id with no entry (no entry and no default is a 404)
    #   Records[id]   the pages of a search, served in order; 'FAIL' (a 500), @{ HttpStatus; RetryAfter } or $null/text answer
    #   Cursor / PageRequests   which page the next nextLink request means, and how many page requests were made
    #   PageCostSeconds   fake seconds each served page takes; Open / MaxOpen   accepted searches not yet read, and the peak
    function script:Reset-DrainFake {
        $fake = $global:LoaAuditTestFake
        $fake.PostCalls = 0; $fake.PostScript = @(); $fake.PostTimes = [System.Collections.Generic.List[datetime]]::new(); $fake.CallLog = [System.Collections.Generic.List[string]]::new()
        $fake.PollLog = [System.Collections.Generic.List[object]]::new(); $fake.PollCounts = @{}
        $fake.DefaultQuery = $null; $fake.Cursor = $null; $fake.PageRequests = 0; $fake.PageCostSeconds = 0
        $fake.Open = [System.Collections.Generic.HashSet[string]]::new(); $fake.MaxOpen = 0
    }
    # The fake Graph router: a module-scope Invoke-GraphWithRetry mock that answers the three kinds of request the drain makes
    # (a POST that submits a search, a GET that polls it, a GET that reads a page of its records). It reads GLOBAL fixtures
    # only (harness H1, H2). A nextLink is any GET that is neither a poll nor a first-page URI: it means the page after the
    # one last delivered, and a retry of an undelivered page (the wrapper repeats the same URI) serves the same page again.
    function script:Install-DrainRouter {
        InModuleScope AuditLogCollection {
            Mock Invoke-GraphWithRetry {
                $fake = $global:LoaAuditTestFake
                $at = $global:LoaAuditTestClock.T
                if ($Method -eq 'POST') {
                    $fake.PostCalls++
                    $fake.PostTimes.Add($at)
                    $fake.CallLog.Add('POST')
                    $scripted = $null
                    if (@($fake.PostScript).Count -ge $fake.PostCalls) { $scripted = @($fake.PostScript)[$fake.PostCalls - 1] }
                    if ($scripted -is [hashtable]) { throw (New-LoaAuditTestGraphError $scripted.Status $scripted.RetryAfter) }
                    $fake.Posts++
                    $postedText = [string]$Body
                    $fake.PostedBodies.Add(@{
                        displayName         = [regex]::Match($postedText, '"displayName":"([^"]*)"').Groups[1].Value
                        filterStartDateTime = [regex]::Match($postedText, '"filterStartDateTime":"([^"]*)"').Groups[1].Value
                        filterEndDateTime   = [regex]::Match($postedText, '"filterEndDateTime":"([^"]*)"').Groups[1].Value
                    })
                    $postedId = "posted-$($fake.Posts)"
                    [void]$fake.Open.Add($postedId)
                    $fake.MaxOpen = [math]::Max($fake.MaxOpen, $fake.Open.Count)
                    return @{ id = $postedId; status = 'notStarted' }
                }
                if ($Uri -match '/queries/([^/?]+)$') {
                    $queryId = [uri]::UnescapeDataString($Matches[1])
                    $fake.PollCounts[$queryId] = 1 + [int]$fake.PollCounts[$queryId]
                    $fake.PollLog.Add(@{ Id = $queryId; At = $at })
                    $fake.CallLog.Add("poll:$queryId")
                    $queue = $fake.Queries[$queryId]
                    if ($null -eq $queue) { $queue = $fake.DefaultQuery }
                    if ($null -eq $queue) { throw (New-LoaAuditTestGraphError 404 0) }
                    $queue = @($queue)
                    $answer = $queue[[math]::Min($fake.PollCounts[$queryId], $queue.Count) - 1]
                    if ($answer -is [hashtable] -and $answer.ContainsKey('HttpStatus')) { throw (New-LoaAuditTestGraphError $answer.HttpStatus $answer.RetryAfter) }
                    return $answer
                }
                if ($Uri -match '/queries/([^/?]+)/records(\?|$)') {
                    $fake.Cursor = @{ Id = [uri]::UnescapeDataString($Matches[1]); Index = 0; Delivered = $false }
                    [void]$fake.Open.Remove($fake.Cursor.Id)
                }
                elseif ($null -ne $fake.Cursor) {
                    if ($fake.Cursor.Delivered) { $fake.Cursor.Index++; $fake.Cursor.Delivered = $false }
                }
                else { throw 'router: a next page was requested before any first page' }
                $fake.PageRequests++
                $fake.CallLog.Add("page:$($fake.Cursor.Id)")
                $pages = $fake.Records[$fake.Cursor.Id]
                if ($null -eq $pages) { $pages = @(@{ value = @() }) }
                $pages = @($pages)
                if ($fake.Cursor.Index -ge $pages.Count) { throw (New-LoaAuditTestGraphError 404 0) }
                $page = $pages[$fake.Cursor.Index]
                if ($page -is [string] -and $page -ceq 'FAIL') { throw (New-LoaAuditTestGraphError 500 0) }
                if ($page -is [hashtable] -and $page.ContainsKey('HttpStatus')) { throw (New-LoaAuditTestGraphError $page.HttpStatus $page.RetryAfter) }
                $fake.Cursor.Delivered = $true
                if ($fake.PageCostSeconds -gt 0) { $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds($fake.PageCostSeconds) }
                return $page
            }
        }
    }
    # What every Complete-AuditLogQueries test needs, called from the Describe's BeforeEach right after
    # Reset-LoaAuditTestFixtures: the extra router state, Write-Log / Write-Host / Write-Progress
    # captured in $global:LoaAuditTestCounter (logs, console, progress), the router, and the fake clock and sleep as the
    # defaults of -Clock and -Sleep. Each default is a block that RETURNS the scriptblock: a bare scriptblock value would be
    # executed at bind time (measured on pwsh 7.6.4, plan revision 7a). The default clock is the fake clock behind a runaway
    # guard: the fake clock moves only when something sleeps, so a drain that loops without ever sleeping (a regression that
    # submits the same slice again and again, or that never closes a spent submission) would hang the suite instead of failing
    # it. Each read through the default is counted, and the read past the cap throws; the busiest test reads the clock 287 times
    # (measured over the 165 drain tests). A loop that never reads the clock (Wait ignoring a closed submission while nothing runs)
    # is caught the same way through Write-Progress: every round writes one update, so its mock counts the calls and throws past the
    # same cap (Task 5 review item B: that mutant hung the container until its 600 s timeout). The clock cap's exception is contained by
    # the drain as any unexpected one is, so the loop ends -- and a test whose own assertions still pass would pass although the drain
    # spun. The progress cap's exception is NOT contained: the finally block of Complete-AuditLogQueries calls Write-Progress -Completed,
    # the mock throws again (the count is still past the cap) and that second exception leaves Complete-AuditLogQueries, so such a test
    # fails by itself (the guard test below expects exactly that throw).
    # Every drain Describe's AfterEach therefore calls Assert-DrainStayedUnderCaps, which fails a test whose counters passed the cap
    # (Task 5 review item C). A test that passes -Clock itself must pass this one, $global:LoaAuditDrainClock; the plain fake clock
    # ($global:LoaAuditTestTick) would bypass the guard. $global:LoaAuditDrainStepTicks above 0 makes every read of this clock move
    # the fake time on by that many ticks (100 ns), like a real clock does, which is what exposes a loop that goes round until the
    # clock happens to realign (Task 5 review item A). $global:LoaAuditDrainScriptedTimes, a queue of datetimes, makes the next reads
    # return exactly those instants first (for a test that needs the clock to cross a whole-second boundary between two reads).
    function script:Initialize-DrainTest {
        Reset-DrainFake
        $global:LoaAuditDrainCap = 5000
        $global:LoaAuditDrainProgressCalls = 0
        $global:LoaAuditTestCounter.logs = [System.Collections.Generic.List[object]]::new()
        $global:LoaAuditTestCounter.console = [System.Collections.Generic.List[string]]::new()
        $global:LoaAuditTestCounter.progress = [System.Collections.Generic.List[object]]::new()
        InModuleScope AuditLogCollection {
            Mock Write-Log { $global:LoaAuditTestCounter.logs.Add(@{ Level = $Level; Message = $Message }) }
            Mock Write-Host { $global:LoaAuditTestCounter.console.Add([string]$Object) }
            Mock Write-Progress {
                $global:LoaAuditDrainProgressCalls++
                if ($global:LoaAuditDrainProgressCalls -gt $global:LoaAuditDrainCap) { throw "runaway: Write-Progress was called more than $($global:LoaAuditDrainCap) times in one test" }
                $global:LoaAuditTestCounter.progress.Add(@{ Activity = $Activity; Status = $Status; Percent = $PercentComplete; Completed = [bool]$Completed; Preference = [string]$ProgressPreference })
            }
        }
        Install-DrainRouter
        $global:LoaAuditDrainClockReads = 0
        $global:LoaAuditDrainStepTicks = 0
        $global:LoaAuditDrainScriptedTimes = $null
        $global:LoaAuditDrainClock = {
            $global:LoaAuditDrainClockReads++
            if ($global:LoaAuditDrainClockReads -gt $global:LoaAuditDrainCap) { throw "runaway: the fake clock was read more than $($global:LoaAuditDrainCap) times in one test" }
            if ($null -ne $global:LoaAuditDrainScriptedTimes -and $global:LoaAuditDrainScriptedTimes.Count -gt 0) { $global:LoaAuditTestClock.T = $global:LoaAuditDrainScriptedTimes.Dequeue() }
            elseif ($global:LoaAuditDrainStepTicks -gt 0) { $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddTicks($global:LoaAuditDrainStepTicks) }
            & $global:LoaAuditTestTick
        }
        $PSDefaultParameterValues['Complete-AuditLogQueries:Clock'] = { $global:LoaAuditDrainClock }
        $PSDefaultParameterValues['Complete-AuditLogQueries:Sleep'] = { $global:LoaAuditTestAdvance }
    }
    function script:Remove-DrainSeams {
        $PSDefaultParameterValues.Remove('Complete-AuditLogQueries:Clock'); $PSDefaultParameterValues.Remove('Complete-AuditLogQueries:Sleep')
        Remove-Variable -Name LoaAuditDrainClock, LoaAuditDrainClockReads, LoaAuditDrainStepTicks, LoaAuditDrainScriptedTimes, LoaAuditDrainCap, LoaAuditDrainProgressCalls -Scope Global -ErrorAction SilentlyContinue
    }
    # Called by every drain Describe's AfterEach before Remove-DrainSeams (Task 5 review item C): a test whose drain tripped a runaway
    # cap fails here although its own assertions passed. The clock cap makes the drain contain an exception and end, so a drain that
    # spun and then ended in the expected state would otherwise pass its test (the progress cap's exception is not contained, see above).
    # Both counters are incremented before the cap is checked, so
    # a trip reads cap + 1.
    function script:Assert-DrainStayedUnderCaps {
        $cap = $global:LoaAuditDrainCap
        $global:LoaAuditDrainClockReads | Should -BeLessOrEqual $cap -Because "the drain read the fake clock more than $cap times in one test: it spun, and the runaway guard that stopped it must fail the test, not end it quietly"
        $global:LoaAuditDrainProgressCalls | Should -BeLessOrEqual $cap -Because "Write-Progress was called more than $cap times in one test: every round writes one update, so the drain spun"
    }
    # The distinct .NET type names of every object reachable from $Root (dictionary keys and values, enumerable items), each
    # object visited once. A result that holds a HashSet, a List or a store shows it here.
    function script:Get-ObjectGraphTypes($Root) {
        $typeNames = [System.Collections.Generic.HashSet[string]]::new()
        $visited = [System.Collections.Generic.HashSet[object]]::new([System.Collections.Generic.ReferenceEqualityComparer]::Instance)
        $pending = [System.Collections.Generic.Stack[object]]::new()
        $pending.Push($Root)
        while ($pending.Count -gt 0) {
            $node = $pending.Pop()
            if ($null -eq $node) { continue }
            [void]$typeNames.Add($node.GetType().FullName)
            if ($node -is [string] -or $node.GetType().IsValueType) { continue }
            if (-not $visited.Add($node)) { continue }
            if ($node -is [System.Collections.IDictionary]) { foreach ($key in $node.Keys) { $pending.Push($key); $pending.Push($node[$key]) } }
            elseif ($node -is [System.Collections.IEnumerable]) { foreach ($item in $node) { $pending.Push($item) } }
        }
        , @($typeNames | Sort-Object)
    }
    # ---- Task 11 fixture: the probe summary's text, used by BOTH Get-AuditLogProbeSummary Describes -----------------------------------
    # It lives here and not in the first Describe's BeforeAll: the second Describe ('... against what a real drain returns') calls it too, and a
    # helper that only the earlier Describe defines lets the later one pass in file order and fail when it runs alone (the mutation runner's
    # targeted stage, a name filter). Whatever several Describes share belongs in this one BeforeAll (see the header of this file).
    # The summary for the given inputs, joined with line feeds. Every input has a default, so a test names only what it varies; a $null
    # that a test passes on purpose is kept (the defaults apply to an input that was not passed at all).
    function script:Get-ProbeText {
        param($Ingestion = $true, $Handle = $null, $Result = $null, $Observations = $null, $Elapsed = ([timespan]::FromSeconds(42)), $Warnings = @())
        if (-not $PSBoundParameters.ContainsKey('Handle')) { $Handle = New-Handle @('powerapps', 'flow', 'copilot') 1 }
        if (-not $PSBoundParameters.ContainsKey('Result')) { $Result = Get-AuditLogDefaultResult -SkipReason '' }
        if (-not $PSBoundParameters.ContainsKey('Observations')) { $Observations = [System.Collections.Generic.List[object]]::new() }
        $lines = Get-AuditLogProbeSummary -IngestionEnabled $Ingestion -Handle $Handle -Result $Result -Observations $Observations -Elapsed $Elapsed -Warnings $Warnings
        ($lines -join "`n")
    }

    # A list of observation tuples, the type the drain's observer fills (shared by the probe-summary Describes).
    function script:New-Observations {
        param([object[]]$Tuples)
        $list = [System.Collections.Generic.List[object]]::new()
        foreach ($tuple in $Tuples) { $list.Add($tuple) }
        , $list
    }

    # ---- Identity-fix fixtures (Task 1 of plan 2026-10-24-audit-log-identity-fix.md; synthetic records, contoso labels only) ---------------------
    # A copilot-family record shaped like the ones the owner's Purview export of a recording tenant showed: the identity at the top of auditData, and the host, the
    # messages (a prompt flag on the first, none on the second) and, when $Licence is given, the undocumented LicenseType in CopilotEventData. $Identity
    # $null leaves the identity out. $Extra is merged into CopilotEventData (AccessedResources, AISystemPlugin ...). $DaysAgo moves the timestamp.
    function script:New-IdRecord {
        param([string]$Id, $Identity, [string]$AppHost = 'Word', [bool]$Prompt = $true, $Licence = $null, [string]$Op = 'CopilotInteraction', [string]$Upn = 'testuser@contoso.com',
            [string]$UserType = 'regular', [hashtable]$Extra = @{}, [int]$DaysAgo = 0)
        $eventData = @{ AppHost = $AppHost; Messages = @(@{ Id = '1'; isPrompt = $Prompt }, @{ Id = '2'; isPrompt = $false }) }
        if ($null -ne $Licence) { $eventData['LicenseType'] = $Licence }
        foreach ($extraKey in $Extra.Keys) { $eventData[$extraKey] = $Extra[$extraKey] }
        $data = @{ CopilotEventData = $eventData }
        if ($null -ne $Identity) { $data['AppIdentity'] = $Identity }
        New-AuditRecord $Id $Op $Upn $script:now.AddDays(-$DaysAgo) $data $UserType
    }
    # The profile entry the store holds for one user after the given records of one family.
    function script:Get-EntryOfRecords([string]$Family, $Records, [string]$Upn = 'testuser@contoso.com') {
        $store = New-AuditLogProfileStore
        $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($record in @($Records)) { [void](Add-AuditLogRecord -Store $store -Family $Family -Record $record -SeenIds $seenIds) }
        (Complete-AuditLogProfile -Store $store)[$Upn]
    }
    # The nine-value observation of one record through the module's private builder: family, operation, host, hasMessages, identityFamily,
    # identitySource, identityForm, licenceCategory, actorCategory (InModuleScope hands the tuple back as the one array it is).
    function script:Get-ObservationOf([string]$Family, $Record) {
        InModuleScope AuditLogCollection -Parameters @{ family = $Family; record = $Record } { param($family, $record) Get-AuditLogObservation -Family $family -Record $record }
    }
    # The probe summary's lines for @{ Family; Record } rows run through the REAL builder, tally and summary.
    function script:Get-ProbeLinesOfRecords($Rows) {
        $observations = [System.Collections.Generic.List[object]]::new()
        foreach ($row in @($Rows)) { $observations.Add((Get-ObservationOf $row.Family $row.Record)) }
        (Get-ProbeText -Observations $observations) -split "`n"
    }

    # ---- Revision 8d fixtures: the module's own pin and the static pin over the production PowerShell ------------------------------
    # The CommandAst nodes of $Ast whose command is one of $Names. A name is compared without its module qualification
    # (Microsoft.Graph.Authentication\Set-MgRequestContext reads as Set-MgRequestContext) and without regard to case. A command
    # whose name is not a literal in the source (a call through & with a variable, a name built from pieces, a splatted name) has
    # no name at parse time and is never found: the static pin below names that limit.
    function script:Find-CommandsNamed($Ast, [string[]]$Names) {
        @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | Where-Object {
                $commandName = $_.GetCommandName()
                if ([string]::IsNullOrEmpty($commandName)) { return $false }
                $Names -contains $commandName.Substring($commandName.LastIndexOf('\') + 1)
            })
    }
    # The PowerShell files of the production tree under $Root: .ps1, .psm1 and .psd1, relative to $Root with '/' separators, tests/ left
    # out, sorted, one entry per file. The Git-visible ones (tracked, and untracked but not ignored) are listed the way
    # tools/Invoke-LoaScriptAnalysis.ps1 lists them (NUL separated, the output decoded as UTF-8: a console code page would drop a
    # non-ASCII file name without a word). Where git cannot list them -- the mutation runner's scratch copy is no Git working tree --
    # the files below $Root stand in, with tests, node_modules, output and the dot folders left out. The M365-LOA.ps1 baseline is not
    # special-cased: this tree has no such file (git lists none), and one that appeared would be scanned like any other.
    function script:Get-ProductionPowerShellFile([string]$Root) {
        $extensions = @('.ps1', '.psm1', '.psd1')
        $listed = $null
        $git = Get-Command git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($null -ne $git) {
            $start = [System.Diagnostics.ProcessStartInfo]::new()
            $start.FileName = $git.Source
            $start.UseShellExecute = $false
            $start.RedirectStandardOutput = $true
            $start.RedirectStandardError = $true
            $start.StandardOutputEncoding = [System.Text.Encoding]::UTF8
            foreach ($argument in '-C', $Root, '-c', 'core.quotepath=false', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', '*.ps1', '*.psm1', '*.psd1') { $start.ArgumentList.Add($argument) }
            $process = [System.Diagnostics.Process]::Start($start)
            $gitOutput = $process.StandardOutput.ReadToEndAsync()
            $gitErrors = $process.StandardError.ReadToEndAsync() # read so that a full error pipe can never block git
            if ($process.WaitForExit(60000)) {
                if ($process.ExitCode -eq 0) { $listed = @($gitOutput.GetAwaiter().GetResult().Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries)) }
            }
            else { $process.Kill($true) }
        }
        if ($null -eq $listed) {
            $rootFull = [System.IO.Path]::GetFullPath($Root)
            $skipFolders = @('tests', 'node_modules', 'output')
            $found = [System.Collections.Generic.List[string]]::new()
            foreach ($entry in Get-ChildItem -LiteralPath $rootFull -Force) {
                if ($entry.PSIsContainer) {
                    if ($skipFolders -contains $entry.Name -or $entry.Name.StartsWith('.')) { continue }
                    $inside = @(Get-ChildItem -LiteralPath $entry.FullName -Recurse -File -Force)
                }
                else { $inside = @($entry) }
                foreach ($file in $inside) {
                    if ($extensions -contains $file.Extension.ToLowerInvariant()) { $found.Add([System.IO.Path]::GetRelativePath($rootFull, $file.FullName).Replace('\', '/')) }
                }
            }
            $listed = $found.ToArray()
        }
        $kept = foreach ($relative in $listed) {
            if ($relative.StartsWith('tests/', [System.StringComparison]::OrdinalIgnoreCase)) { continue }
            if (Test-Path -LiteralPath (Join-Path $Root $relative) -PathType Leaf) { $relative }
        }
        @($kept | Sort-Object -Unique)
    }
    # Parses every production PowerShell file under $Root and collects the parse errors and the calls of Set-MgRequestContext, each as
    # "<relative path>:<line>". Files is the list that was scanned, so a test can assert that the scan read something.
    function script:Get-SetMgRequestContextScan([string]$Root) {
        $files = @(Get-ProductionPowerShellFile -Root $Root)
        $parseFailures = [System.Collections.Generic.List[string]]::new()
        $calls = [System.Collections.Generic.List[string]]::new()
        foreach ($relative in $files) {
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $Root $relative), [ref]$null, [ref]$parseErrors)
            foreach ($parseError in @($parseErrors)) { $parseFailures.Add("${relative}:$($parseError.Extent.StartLineNumber) $($parseError.ErrorId)") }
            foreach ($call in @(Find-CommandsNamed $ast @('Set-MgRequestContext'))) { $calls.Add("${relative}:$($call.Extent.StartLineNumber)") }
        }
        [pscustomobject]@{ Files = $files; ParseFailures = $parseFailures.ToArray(); Calls = $calls.ToArray() }
    }
}

Describe 'Get-AuditLogWindow' {
    It 'maps <Period> to <Days> days ending now' -ForEach @(
        @{ Period = 'D7'; Days = 7 }, @{ Period = 'D30'; Days = 30 }, @{ Period = 'D90'; Days = 90 }, @{ Period = 'D180'; Days = 180 }
    ) {
        $w = Get-AuditLogWindow -ReportPeriod $Period -Now $script:now
        $w.WindowDays | Should -Be $Days; $w.EndUtc | Should -Be $script:now; $w.StartUtc | Should -Be $script:now.AddDays(-$Days)
    }
    It 'caps a longer D-token at 180 days and defaults a blank or malformed one to 90' {
        (Get-AuditLogWindow -ReportPeriod 'D365' -Now $script:now).WindowDays | Should -Be 180
        (Get-AuditLogWindow -ReportPeriod '' -Now $script:now).WindowDays | Should -Be 90
        (Get-AuditLogWindow -ReportPeriod 'XYZ' -Now $script:now).WindowDays | Should -Be 90
    }
}
Describe 'Get-AuditLogSlices' {
    It 'cuts <Days> days into <Count> disjoint 7-day slices that tile the window, NEWEST FIRST' -ForEach @(
        @{ Days = 7; Count = 1 }, @{ Days = 30; Count = 5 }, @{ Days = 90; Count = 13 }, @{ Days = 180; Count = 26 }
    ) {
        $w = Get-AuditLogWindow -ReportPeriod "D$Days" -Now $script:now
        $s = @(Get-AuditLogSlices -Window $w)
        $s.Count | Should -Be $Count
        $s[0].EndUtc | Should -Be $w.EndUtc -Because 'slice 0 is the newest: it ends at the report window''s end'
        $s[-1].StartUtc | Should -Be $w.StartUtc -Because 'the last slice is the oldest: it starts at the window''s start'
        for ($i = 1; $i -lt $s.Count; $i++) { $s[$i].EndUtc | Should -Be $s[$i-1].StartUtc -Because 'each next slice is the one immediately older' }
        for ($i = 0; $i -lt $s.Count; $i++) { $s[$i].Index | Should -Be $i }
        ($s | ForEach-Object { ($_.EndUtc - $_.StartUtc).TotalDays } | Measure-Object -Sum).Sum | Should -Be $Days
    }
    It 'keeps the 7-day boundaries counted from the window start, so the short slice is the newest (D30)' {
        $w = Get-AuditLogWindow -ReportPeriod 'D30' -Now $script:now
        $s = @(Get-AuditLogSlices -Window $w)
        @($s | ForEach-Object { ($_.EndUtc - $_.StartUtc).TotalDays }) | Should -Be @(2, 7, 7, 7, 7)
        @($s | ForEach-Object { ($_.StartUtc - $w.StartUtc).TotalDays }) | Should -Be @(28, 21, 14, 7, 0)
    }
}
Describe 'Get-AuditLogQueryBody' {
    BeforeAll { $script:slice = @{ Index = 0; StartUtc = $script:now.AddDays(-7); EndUtc = $script:now } }
    It 'filters the powerapps family by record type powerAppsApp with ISO UTC bounds' {
        $b = Get-AuditLogQueryBody -Family 'powerapps' -Slice $script:slice
        $b.recordTypeFilters | Should -Be @('powerAppsApp'); $b.ContainsKey('operationFilters') | Should -BeFalse
        ($b | ConvertTo-Json -Compress) | Should -Match '"recordTypeFilters":\["powerAppsApp"\]'
        $b.filterStartDateTime | Should -Be '2026-10-11T12:00:00Z'; $b.filterEndDateTime | Should -Be '2026-10-18T12:00:00Z'
    }
    It 'filters the flow family by record type microsoftFlow' {
        $b = Get-AuditLogQueryBody -Family 'flow' -Slice $script:slice
        $b.recordTypeFilters | Should -Be @('microsoftFlow'); $b.ContainsKey('operationFilters') | Should -BeFalse
        ($b | ConvertTo-Json -Compress) | Should -Match '"recordTypeFilters":\["microsoftFlow"\]'
    }
    It 'filters the copilot family by the six operations and no record type' {
        $b = Get-AuditLogQueryBody -Family 'copilot' -Slice $script:slice
        $b.operationFilters | Should -Be @('CopilotInteraction','BotCreate','BotUpdateOperation-BotPublish','BotUpdateOperation-BotShare','BotComponentCreate','BotComponentUpdate')
        $b.ContainsKey('recordTypeFilters') | Should -BeFalse
    }
    It 'rejects an unknown family' { { Get-AuditLogQueryBody -Family 'x' -Slice $script:slice } | Should -Throw }
    It 'names the query without any tenant or user value' { (Get-AuditLogQueryBody -Family 'flow' -Slice $script:slice).displayName | Should -Be 'LOA flow 2026-10-11' }
    It 'formats the bounds and the display name with the invariant culture and a 24-hour clock under the th-TH culture' {
        $slice = @{ Index = 0; StartUtc = [datetime]::new(2026, 10, 11, 13, 5, 9, [DateTimeKind]::Utc); EndUtc = [datetime]::new(2026, 10, 18, 13, 5, 9, [DateTimeKind]::Utc) }
        $originalCulture = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = [cultureinfo]::new('th-TH')
            $thaiYear = $slice.StartUtc.ToString('yyyy', [cultureinfo]::CurrentCulture)
            $body = Get-AuditLogQueryBody -Family 'flow' -Slice $slice
        }
        finally {
            [cultureinfo]::CurrentCulture = $originalCulture
        }
        $thaiYear | Should -Be '2569' -Because 'under th-TH a culture-bound date format writes the Buddhist-calendar year, so this test can fail'
        $body.filterStartDateTime | Should -Be '2026-10-11T13:05:09Z'
        $body.filterEndDateTime | Should -Be '2026-10-18T13:05:09Z'
        $body.displayName | Should -Be 'LOA flow 2026-10-11'
    }
}

# Guards two gaps the three Describes above leave. 'rejects an unknown family' also passes when the function does not exist
# at all (a missing command throws too -- measured against an empty module), so the second test below pins the module's own
# error. Get-AuditLogFamilies has no direct assertion above; its exact list is a contract: the families are exactly powerapps, flow and copilot.
Describe 'Get-AuditLogFamilies and the unknown-family error' {
    It 'lists exactly powerapps, flow and copilot, in submission order' { @(Get-AuditLogFamilies) | Should -Be @('powerapps','flow','copilot') }
    It 'rejects an unknown family with the module''s own named error, which a missing function cannot satisfy' {
        $slice = @{ Index = 0; StartUtc = $script:now.AddDays(-7); EndUtc = $script:now }
        { Get-AuditLogQueryBody -Family 'x' -Slice $slice } | Should -Throw -ExpectedMessage '*Unknown audit-log family*'
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 2: record classification and per-user aggregation
# ---------------------------------------------------------------------------------------------------------------------

Describe 'The operation and host tables' {
    It 'lists the canvas-app launch operation' { @(Get-AuditLogLaunchOperations) | Should -Be @('LaunchPowerApp') }
    It 'lists the create, edit and share flow operations' { @(Get-AuditLogFlowAuthoringOperations) | Should -Be @('CreateFlow','EditFlow','EditPermissions','PutPermissions') }
    It 'lists the 18 hosts of the fallback table, each a Microsoft 365 Copilot row of Learn''s AppHost table' {
        $fallback = @('Word', 'WordOnCanvas', 'Excel', 'PowerPoint', 'PowerPointOnCanvas', 'OneNote', 'OutlookSidepane', 'OutlookOnCanvas', 'Loop', 'Whiteboard', 'Planner', 'Stream', 'Forms', 'Designer', 'Bookings', 'VivaEngage', 'VivaGoals', 'VivaPulse')
        @(Get-AuditLogCopilotHosts | Sort-Object) | Should -Be @($fallback | Sort-Object)
    }
    It 'classifies a record without an identity on every fallback host as a host-only Microsoft 365 Copilot interaction' {
        foreach ($documentedHost in @(Get-AuditLogCopilotHosts)) {
            Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'h' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = $documentedHost } }) | Should -BeExactly 'copilotByHost' -Because $documentedHost
        }
    }
}

Describe 'Get-AuditLogRecordClass and Test-AuditLogUserActor' {
    It 'classifies Launched app as launch and any other powerapps operation as other' {
        Get-AuditLogRecordClass -Family powerapps -Record (New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now) | Should -Be 'launch'
        Get-AuditLogRecordClass -Family powerapps -Record (New-AuditRecord 'b' 'PublishPowerApp' 'u@x' $script:now) | Should -Be 'other'
    }
    It 'counts only create, edit and share flow operations as flowAuthoring' -ForEach @(
        @{ Op = 'CreateFlow'; Class = 'flowAuthoring' }, @{ Op = 'EditFlow'; Class = 'flowAuthoring' }, @{ Op = 'PutPermissions'; Class = 'flowAuthoring' }, @{ Op = 'EditPermissions'; Class = 'flowAuthoring' },
        @{ Op = 'DeleteFlow'; Class = 'other' }, @{ Op = 'DeletePermissions'; Class = 'other' }, @{ Op = 'StartPaidTrial'; Class = 'other' }, @{ Op = 'RenewPaidTrial'; Class = 'other' }, @{ Op = 'SomethingNew'; Class = 'other' }
    ) { Get-AuditLogRecordClass -Family flow -Record (New-AuditRecord 'c' $Op 'u@x' $script:now) | Should -Be $Class }
    It 'skips a record whose actor is not a user, whatever the operation' -ForEach @(@{ T = 'system' }, @{ T = 'application' }, @{ T = 'servicePrincipal' }, @{ T = '' }) {
        Test-AuditLogUserActor -Record (New-AuditRecord 'd' 'CreateFlow' 'u@x' $script:now @{} $T) | Should -BeFalse
        Get-AuditLogRecordClass -Family flow -Record (New-AuditRecord 'd' 'CreateFlow' 'u@x' $script:now @{} $T) | Should -Be 'skip'
    }
    It 'accepts regular, admin and guest actors and rejects a blank UPN' {
        foreach ($t in 'regular','Admin','guest') { Test-AuditLogUserActor -Record (New-AuditRecord 'e' 'CreateFlow' 'u@x' $script:now @{} $t) | Should -BeTrue }
        Test-AuditLogUserActor -Record (New-AuditRecord 'e' 'CreateFlow' '' $script:now) | Should -BeFalse
    }
    It 'classifies copilot-family records in the rule order: Bot* first, the identity second, the host fallback third, other last' {
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'f' 'BotCreate' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Teams' } }) | Should -Be 'agentAuthoring'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'g' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'SomeNewHost' } }) | Should -Be 'copilot'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'g2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'word' } }) | Should -Be 'copilotByHost'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'h' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'SomeNewHost' } }) | Should -Be 'other'
        (Get-Command Get-AuditLogStudioHosts -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty -Because 'an agent needs the Studio identity, so the Studio host table is gone'
    }
    It 'rejects a whitespace-only UPN and a record with no user type or no UPN at all' {
        Test-AuditLogUserActor -Record (New-AuditRecord 'e' 'CreateFlow' '   ' $script:now) | Should -BeFalse
        Test-AuditLogUserActor -Record @{ id = 'x'; operation = 'CreateFlow'; userPrincipalName = 'u@x' } | Should -BeFalse
        Test-AuditLogUserActor -Record @{ id = 'x'; operation = 'CreateFlow'; userType = 'regular' } | Should -BeFalse
        Test-AuditLogUserActor -Record @{} | Should -BeFalse
    }
    It 'matches operations case-insensitively' {
        Get-AuditLogRecordClass -Family powerapps -Record (New-AuditRecord 'a' 'launchpowerapp' 'u@x' $script:now) | Should -Be 'launch'
        Get-AuditLogRecordClass -Family flow -Record (New-AuditRecord 'a' 'createflow' 'u@x' $script:now) | Should -Be 'flowAuthoring'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'a' 'botcreate' 'u@x' $script:now) | Should -Be 'agentAuthoring'
    }
    It 'classifies every Bot operation the copilot family searches for as agent authoring, whatever the host' {
        foreach ($botOperation in 'BotCreate','BotUpdateOperation-BotPublish','BotUpdateOperation-BotShare','BotComponentCreate','BotComponentUpdate') {
            Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'b' $botOperation 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }) | Should -Be 'agentAuthoring' -Because $botOperation
        }
    }
    It 'puts an operation of another family, and a copilot record without a usable CopilotEventData, in other' {
        Get-AuditLogRecordClass -Family flow -Record (New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now) | Should -Be 'other'
        Get-AuditLogRecordClass -Family powerapps -Record (New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now) | Should -Be 'other'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'a' 'CopilotInteraction' 'u@x' $script:now @{}) | Should -Be 'other'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'a' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = 'Teams' }) | Should -Be 'other'
        Get-AuditLogRecordClass -Family copilot -Record @{ id = 'a'; operation = 'CopilotInteraction'; userPrincipalName = 'u@x'; userType = 'regular'; auditData = 'Teams' } | Should -Be 'other'
    }
    It 'rejects an unknown family with the module''s own named error, before the actor is looked at' {
        { Get-AuditLogRecordClass -Family 'x' -Record (New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now @{} 'system') } | Should -Throw -ExpectedMessage '*Unknown audit-log family*'
    }
}

Describe 'New-AuditLogProfileStore' {
    It 'returns an empty store keyed by user principal name, case-insensitively' {
        $s = New-AuditLogProfileStore
        $s | Should -BeOfType ([System.Collections.Generic.Dictionary[string, hashtable]])
        $s.Count | Should -Be 0
        $s.Add('User@Example.test', @{})
        $s.ContainsKey('USER@example.TEST') | Should -BeTrue
    }
    It 'returns a new store on every call' {
        [object]::ReferenceEquals((New-AuditLogProfileStore), (New-AuditLogProfileStore)) | Should -BeFalse
    }
}

Describe 'Add-AuditLogRecord / Complete-AuditLogProfile' {
    BeforeEach { $script:store = New-AuditLogProfileStore; $script:seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal) }
    It 'counts launches, distinct apps and the last launch, and keys the profile case-insensitively' {
        foreach ($r in @(
            (New-AuditRecord 'r1' 'LaunchPowerApp' 'User@Example.test' $script:now.AddDays(-3) @{ AppName = 'A' }),
            (New-AuditRecord 'r2' 'LaunchPowerApp' 'user@example.TEST' $script:now.AddDays(-1) @{ AppName = 'A' }),
            (New-AuditRecord 'r3' 'LaunchPowerApp' 'user@example.test' $script:now.AddDays(-2) @{ AppName = 'B' }))) { Add-AuditLogRecord -Store $script:store -Family powerapps -Record $r -SeenIds $script:seen | Should -BeTrue }
        $p = Complete-AuditLogProfile -Store $script:store
        $p.Keys | Should -HaveCount 1
        $p['USER@EXAMPLE.TEST'].AppLaunches | Should -Be 3; $p['USER@EXAMPLE.TEST'].AppsDistinct | Should -Be 2
        $p['USER@EXAMPLE.TEST'].AppLastLaunchUtc | Should -Be $script:now.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
    }
    It 'counts a duplicate id once across calls' {
        $r = New-AuditRecord 'dup' 'LaunchPowerApp' 'u@x' $script:now
        Add-AuditLogRecord -Store $script:store -Family powerapps -Record $r -SeenIds $script:seen | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family powerapps -Record $r -SeenIds $script:seen | Should -BeFalse
        (Complete-AuditLogProfile -Store $script:store)['u@x'].AppLaunches | Should -Be 1
    }
    It 'counts nothing for a non-user actor and for a trial event' {
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 's1' 'CreateFlow' 'u@x' $script:now @{} 'system') -SeenIds $script:seen | Should -BeFalse
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 's2' 'RenewPaidTrial' 'u@x' $script:now) -SeenIds $script:seen | Should -BeFalse
        (Complete-AuditLogProfile -Store $script:store).Count | Should -Be 0
    }
    It 'aggregates copilot interactions, days, hosts, grounded and plugins; prompts from metadata' {
        $d = @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id='1'; isPrompt=$true }, @{ Id='2'; isPrompt=$false }, @{ Id='3'; isPrompt=$true }); AccessedResources = @(@{ Name='secret.docx'; SiteUrl='https://x/s' }); AISystemPlugin = @(@{ Id='BingWebSearch'; Name='BuiltIn' }, @{ Id='p1'; Name='Plugin' }) } }
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'c1' 'CopilotInteraction' 'u@x' $script:now.AddDays(-1) $d) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'c2' 'CopilotInteraction' 'u@x' $script:now.AddDays(-1).AddHours(-2) @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Bing'; Messages = @(@{ Id='4'; isPrompt=$true }) } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotInteractions | Should -Be 2; $e.CopilotPrompts | Should -Be 3; $e.CopilotDaysActive | Should -Be 1
        $e.CopilotHosts | Should -Be 'Chat 1; Teams 1'; $e.CopilotGroundedInteractions | Should -Be 1; $e.CopilotPluginsEnabled | Should -Be 1
        $e.CopilotLastInteractionUtc | Should -Be $script:now.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
        $e.CopilotPrompts | Should -BeOfType [int]; $e.CopilotPromptsVerified | Should -BeTrue
    }
    It 'absent or empty message metadata is no prompt figure; metadata on every record with zero prompts is a verified zero; a mix is no figure' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @() } }) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n2' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotInteractions | Should -Be 2; $e.CopilotPrompts | Should -Be ''; $e.CopilotPromptsVerified | Should -BeFalse
        $e.CopilotPrompts | Should -BeOfType [string] -Because "0 -eq '' is true in PowerShell, so the type is what tells a blank from a zero"
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n3' 'CopilotInteraction' 'v@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id='9'; isPrompt=$false }) } }) -SeenIds $script:seen
        $v = (Complete-AuditLogProfile -Store $script:store)['v@x']; $v.CopilotPrompts | Should -Be 0; $v.CopilotPromptsVerified | Should -BeTrue
        $v.CopilotPrompts | Should -BeOfType [int]
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n4' 'CopilotInteraction' 'w@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id='9'; isPrompt=$false }) } }) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n5' 'CopilotInteraction' 'w@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen
        $w = (Complete-AuditLogProfile -Store $script:store)['w@x']; $w.CopilotPrompts | Should -Be ''; $w.CopilotPromptsVerified | Should -BeFalse
        $w.CopilotPrompts | Should -BeOfType [string]
    }
    It 'an empty Messages array alone, and an absent key alone, each give no prompt figure' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'e1' 'CopilotInteraction' 'empty@example.test' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @() } }) -SeenIds $script:seen | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'a1' 'CopilotInteraction' 'absent@example.test' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen | Should -BeTrue
        $profileByUser = Complete-AuditLogProfile -Store $script:store
        foreach ($upn in 'empty@example.test', 'absent@example.test') {
            $entry = $profileByUser[$upn]
            $entry.CopilotInteractions | Should -Be 1 -Because "$upn holds exactly one class-2 record"
            $entry.CopilotPrompts | Should -BeOfType [string] -Because "$upn has no message metadata, so no prompt figure"
            $entry.CopilotPrompts | Should -BeExactly '' -Because $upn
            $entry.CopilotPromptsVerified | Should -BeFalse -Because $upn
        }
    }
    It 'a positive prompt count is kept even when another record of the user carried no metadata' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'q1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id='1'; isPrompt=$true }) } }) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'q2' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']; $e.CopilotPrompts | Should -Be 1; $e.CopilotPromptsVerified | Should -BeFalse
    }
    It 'routes agent authoring, agent interactions and unclassified hosts to their own counters, never to interactions' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'b1' 'BotCreate' 'u@x' $script:now @{}) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'o1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Unknown9' } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.AgentAuthoringEvents | Should -Be 1; $e.CopilotOtherInteractions | Should -Be 1; $e.CopilotInteractions | Should -Be 0; $e.AgentInteractions | Should -Be 0
    }
    It 'keeps no resource name, URL, thread, message id, app name or UPN fragment anywhere in the finalized profile values' {
        $d = @{ AppIdentity = 'Copilot.MicrosoftCopilot.identity-ZZ'; CopilotEventData = @{ AppHost = 'Teams'; ThreadId = 'thread-ZZ'; Messages = @(@{ Id='msg-ZZ'; isPrompt=$true }); AccessedResources = @(@{ Name='secret-ZZ.docx'; SiteUrl='https://zz.example/x' }) } }
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'p1' 'CopilotInteraction' 'leakcheck@x' $script:now $d) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family powerapps -Record (New-AuditRecord 'p2' 'LaunchPowerApp' 'leakcheck@x' $script:now @{ AppName = 'App-ZZ' }) -SeenIds $script:seen
        $p = Complete-AuditLogProfile -Store $script:store
        $entry = $p['leakcheck@x']
        $entry.CopilotInteractions | Should -Be 1 -Because 'the leak check must read a real entry: a null one serialises to a harmless "null"'
        $entry.AppLaunches | Should -Be 1; $entry.AppsDistinct | Should -Be 1
        $json = $entry | ConvertTo-Json -Depth 8 -Compress
        $json | Should -Not -Match 'ZZ'
        $json | Should -Not -Match 'leakcheck'
        foreach ($k in $entry.Keys) { (($entry[$k] -is [int]) -or ($entry[$k] -is [string]) -or ($entry[$k] -is [bool])) | Should -BeTrue -Because "the value of $k must be a scalar count, date, flag or label" }
    }
    It 'remembers the id of every record it sees, counted or not, and does not count a record without an id' {
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 's1' 'CreateFlow' 'u@x' $script:now @{} 'system') -SeenIds $script:seen | Should -BeFalse
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 'o1' 'RenewPaidTrial' 'u@x' $script:now) -SeenIds $script:seen | Should -BeFalse
        $script:seen.Contains('s1') | Should -BeTrue; $script:seen.Contains('o1') | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 's1' 'CreateFlow' 'u@x' $script:now) -SeenIds $script:seen | Should -BeFalse -Because 'a repeat of a skipped id stays skipped'
        $script:seen.Count | Should -Be 2
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord '' 'CreateFlow' 'u@x' $script:now) -SeenIds $script:seen | Should -BeFalse
        Add-AuditLogRecord -Store $script:store -Family flow -Record @{ operation = 'CreateFlow'; userPrincipalName = 'u@x'; userType = 'regular' } -SeenIds $script:seen | Should -BeFalse
        $script:seen.Count | Should -Be 2
        (Complete-AuditLogProfile -Store $script:store).Count | Should -Be 0
    }
    It 'reads createdDateTime as a UTC or zone-less datetime, as a datetimeoffset or as ISO text, always as UTC, and an unreadable one only costs the date' {
        $cases = @(
            @{ Value = [datetime]::new(2026, 10, 17, 12, 0, 0, [DateTimeKind]::Utc); Expected = '2026-10-17T12:00:00Z' },
            @{ Value = [datetime]::new(2026, 10, 17, 12, 0, 0, [DateTimeKind]::Unspecified); Expected = '2026-10-17T12:00:00Z' },
            @{ Value = [datetimeoffset]::new(2026, 10, 17, 14, 0, 0, [timespan]::FromHours(2)).LocalDateTime; Expected = '2026-10-17T12:00:00Z' },
            @{ Value = [datetimeoffset]::new(2026, 10, 17, 14, 0, 0, [timespan]::FromHours(2)); Expected = '2026-10-17T12:00:00Z' },
            @{ Value = '2026-10-17T12:00:00Z'; Expected = '2026-10-17T12:00:00Z' },
            @{ Value = '2026-10-17T12:00:00.9876543Z'; Expected = '2026-10-17T12:00:00Z' },
            @{ Value = '2026-10-17T14:00:00+02:00'; Expected = '2026-10-17T12:00:00Z' },
            @{ Value = '2026-10-17T12:00:00'; Expected = '2026-10-17T12:00:00Z' },
            @{ Value = 'not a date'; Expected = '' },
            @{ Value = ''; Expected = '' },
            @{ Value = $null; Expected = '' },
            @{ Value = 12345; Expected = '' }
        )
        $n = 0
        foreach ($case in $cases) {
            $n++
            $store = New-AuditLogProfileStore
            $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $record = New-AuditRecord "t$n" 'LaunchPowerApp' 'u@x' $script:now
            $record['createdDateTime'] = $case.Value
            Add-AuditLogRecord -Store $store -Family powerapps -Record $record -SeenIds $seenIds | Should -BeTrue -Because "case $n still counts the launch"
            $entry = (Complete-AuditLogProfile -Store $store)['u@x']
            $entry.AppLaunches | Should -Be 1
            $entry.AppLastLaunchUtc | Should -BeExactly $case.Expected -Because "case $n"
            $entry.AppLastLaunchUtc | Should -BeOfType [string]
        }
    }
    It 'counts days active by the UTC date of the record, however its timestamp is written' {
        $inUtcDay17 = New-AuditRecord 'd1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }
        $inUtcDay17['createdDateTime'] = '2026-10-17T10:00:00Z'
        $offsetSameUtcDay = New-AuditRecord 'd2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }
        $offsetSameUtcDay['createdDateTime'] = '2026-10-18T01:30:00+02:00'
        foreach ($r in $inUtcDay17, $offsetSameUtcDay) { Add-AuditLogRecord -Store $script:store -Family copilot -Record $r -SeenIds $script:seen | Should -BeTrue }
        (Complete-AuditLogProfile -Store $script:store)['u@x'].CopilotDaysActive | Should -Be 1 -Because '01:30 on the 18th at +02:00 is 23:30 UTC on the 17th'
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'd3' 'CopilotInteraction' 'u@x' ([datetime]::new(2026, 10, 18, 0, 0, 0, [DateTimeKind]::Utc)) @{ CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen | Should -BeTrue
        (Complete-AuditLogProfile -Store $script:store)['u@x'].CopilotDaysActive | Should -Be 2
    }
    It 'keeps the latest interaction and launch time whatever the order the records arrive in' {
        $stamps = @{ early = $script:now.AddDays(-3); late = $script:now.AddDays(-1); middle = $script:now.AddDays(-2) }
        foreach ($stampName in 'early', 'late', 'middle') {
            Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord "ci-$stampName" 'CopilotInteraction' 'u@x' $stamps[$stampName] @{ CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen | Should -BeTrue
            Add-AuditLogRecord -Store $script:store -Family powerapps -Record (New-AuditRecord "pa-$stampName" 'LaunchPowerApp' 'u@x' $stamps[$stampName]) -SeenIds $script:seen | Should -BeTrue
        }
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $expected = $stamps['late'].ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
        $e.CopilotLastInteractionUtc | Should -Be $expected; $e.AppLastLaunchUtc | Should -Be $expected
    }
    It 'matches Copilot hosts case-insensitively, labels the Chat surfaces as Chat and counts each interaction once' {
        $i = 0
        foreach ($appHost in 'word', 'WORD', 'Word') {
            $i++
            Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord "h$i" 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = $appHost } }) -SeenIds $script:seen | Should -BeTrue
        }
        foreach ($chatHost in 'Bing', 'bing', 'M365App') {
            $i++
            Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord "h$i" 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = $chatHost } }) -SeenIds $script:seen | Should -BeTrue
        }
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotHosts | Should -BeExactly 'Chat 3; Word 3'
        $e.CopilotInteractions | Should -Be 6
    }
    It 'counts each enabled plugin once, never the built-in web search, and names a plugin by its Name when it has no Id' {
        $first = @(@{ Id = 'BingWebSearch'; Name = 'BuiltIn' }, @{ Id = 'plugin-a'; Name = 'A' }, @{ Name = 'NameOnly' })
        $second = @(@{ Id = 'PLUGIN-A'; Name = 'A' }, @{ Id = 'BingWebSearch' }, @{ Id = 'other-builtin'; Name = 'BuiltIn' })
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'pl1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; AISystemPlugin = $first } }) -SeenIds $script:seen | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'pl2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; AISystemPlugin = $second } }) -SeenIds $script:seen | Should -BeTrue
        (Complete-AuditLogProfile -Store $script:store)['u@x'].CopilotPluginsEnabled | Should -Be 2
    }
    It 'counts an interaction as grounded once however many resources it read, and not for an empty list or for Contexts alone' {
        $payloads = @(
            @{ AppHost = 'Word'; AccessedResources = @(@{ Name = 'a' }, @{ Name = 'b' }, @{ Name = 'c' }) },
            @{ AppHost = 'Word'; AccessedResources = @() },
            @{ AppHost = 'Word'; Contexts = @(@{ Id = 'c1'; Type = 'docx' }) },
            @{ AppHost = 'Word' }
        )
        $i = 0
        foreach ($payload in $payloads) {
            $i++
            Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord "g$i" 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = $payload }) -SeenIds $script:seen | Should -BeTrue
        }
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotInteractions | Should -Be 4; $e.CopilotGroundedInteractions | Should -Be 1
    }
    It 'a Messages array without a message object carries no metadata' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'm1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @('text only') } }) -SeenIds $script:seen | Should -BeTrue
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotPrompts | Should -BeOfType [string]; $e.CopilotPrompts | Should -Be ''; $e.CopilotPromptsVerified | Should -BeFalse
    }
    It 'compares isPrompt as a boolean: the text false, a missing flag and a response are not prompts' {
        $messages = @(@{ Id = '1'; isPrompt = 'false' }, @{ Id = '2' }, @{ Id = '3'; isPrompt = $false }, @{ Id = '4'; isPrompt = $true })
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'ip1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = $messages } }) -SeenIds $script:seen | Should -BeTrue
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotPrompts | Should -Be 1; $e.CopilotPrompts | Should -BeOfType [int]
    }
    It 'a message counts as metadata only when it carries a boolean isPrompt: <Case> alone gives no prompt figure' -ForEach @(
        @{ Case = 'a message without the flag'; Messages = @(@{ Id = 'm9' }) },
        @{ Case = 'the text yes'; Messages = @(@{ Id = 'm9'; isPrompt = 'yes' }) },
        @{ Case = 'the text true'; Messages = @(@{ Id = 'm9'; isPrompt = 'true' }) },
        @{ Case = 'the text false'; Messages = @(@{ Id = 'm9'; isPrompt = 'false' }) },
        @{ Case = 'the number 0'; Messages = @(@{ Id = 'm9'; isPrompt = 0 }) },
        @{ Case = 'the number 1'; Messages = @(@{ Id = 'm9'; isPrompt = 1 }) },
        @{ Case = 'a null flag'; Messages = @(@{ Id = 'm9'; isPrompt = $null }) }
    ) {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'fl1' 'CopilotInteraction' 'flag@example.test' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = $Messages } }) -SeenIds $script:seen | Should -BeTrue
        $entry = (Complete-AuditLogProfile -Store $script:store)['flag@example.test']
        $entry.CopilotInteractions | Should -Be 1
        $entry.CopilotPrompts | Should -BeOfType [string] -Because $Case
        $entry.CopilotPrompts | Should -BeExactly '' -Because $Case
        $entry.CopilotPromptsVerified | Should -BeFalse -Because $Case
    }
    It 'reads the isPrompt flag of a message held in a generic Dictionary like one held in a Hashtable' {
        $flagged = [System.Collections.Generic.Dictionary[string, object]]::new(); $flagged['isPrompt'] = $true
        $unflagged = [System.Collections.Generic.Dictionary[string, object]]::new(); $unflagged['Id'] = 'm9'
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'gd1' 'CopilotInteraction' 'flagged@example.test' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @($flagged) } }) -SeenIds $script:seen | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'gd2' 'CopilotInteraction' 'unflagged@example.test' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @($unflagged) } }) -SeenIds $script:seen | Should -BeTrue
        $profileByUser = Complete-AuditLogProfile -Store $script:store
        $profileByUser['flagged@example.test'].CopilotPrompts | Should -Be 1
        $profileByUser['flagged@example.test'].CopilotPrompts | Should -BeOfType [int]
        $profileByUser['unflagged@example.test'].CopilotPrompts | Should -BeOfType [string]
        $profileByUser['unflagged@example.test'].CopilotPrompts | Should -BeExactly ''
        $profileByUser['unflagged@example.test'].CopilotPromptsVerified | Should -BeFalse
    }
    It 'counts a Copilot Studio agent interaction only in AgentInteractions' {
        $payload = @{ AppHost = 'Teams'; Messages = @(@{ Id = '1'; isPrompt = $true }); AccessedResources = @(@{ Name = 'a' }); AISystemPlugin = @(@{ Id = 'p1'; Name = 'Plugin' }) }
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'ag1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:studioIdentity; CopilotEventData = $payload }) -SeenIds $script:seen | Should -BeTrue
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.AgentInteractions | Should -Be 1
        $e.CopilotInteractions | Should -Be 0; $e.CopilotOtherInteractions | Should -Be 0; $e.CopilotGroundedInteractions | Should -Be 0
        $e.CopilotPrompts | Should -BeOfType [string]; $e.CopilotHosts | Should -BeOfType [string]; $e.CopilotHosts | Should -Be ''; $e.CopilotPluginsEnabled | Should -Be 0
        $e.CopilotLastInteractionUtc | Should -Be ''; $e.CopilotDaysActive | Should -Be 0; $e.CopilotPromptsVerified | Should -BeFalse
    }
    It 'finalizes every user to the same seventeen keys, counts as integers and unread text as empty strings' {
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 'f1' 'CreateFlow' 'f@x' $script:now) -SeenIds $script:seen | Should -BeTrue
        $e = (Complete-AuditLogProfile -Store $script:store)['f@x']
        $expectedKeys = 'AgentAuthoringEvents','AgentInteractions','AppLastLaunchUtc','AppLaunches','AppsDistinct','CopilotDaysActive','CopilotDaysVerified','CopilotGroundedInteractions','CopilotHosts','CopilotInteractions','CopilotLastInteractionUtc','CopilotOtherInteractions','CopilotPluginsEnabled','CopilotPrompts','CopilotPromptsVerified','FlowAuthoringEvents','MicrosoftAgentInteractions'
        $expectedKeys.Count | Should -Be 17 -Because 'the entry gained MicrosoftAgentInteractions (identity fix, ID-8)'
        @($e.Keys | Sort-Object) | Should -Be @($expectedKeys | Sort-Object)
        $e.FlowAuthoringEvents | Should -Be 1
        foreach ($k in 'AgentAuthoringEvents','AgentInteractions','AppLaunches','AppsDistinct','CopilotDaysActive','CopilotGroundedInteractions','CopilotInteractions','CopilotOtherInteractions','CopilotPluginsEnabled','FlowAuthoringEvents','MicrosoftAgentInteractions') { $e[$k] | Should -BeOfType [int] -Because $k }
        $e.MicrosoftAgentInteractions | Should -Be 0 -Because 'a user with no first-party agent interaction has a measured count of zero in the entry; the stamper and the absence predicate decide what the context shows'
        foreach ($k in 'AppLastLaunchUtc','CopilotHosts','CopilotLastInteractionUtc','CopilotPrompts') { $e[$k] | Should -BeOfType [string] -Because $k; $e[$k] | Should -BeExactly '' -Because $k }
        $e.CopilotPromptsVerified | Should -BeOfType [bool]; $e.CopilotPromptsVerified | Should -BeFalse
        $e.CopilotDaysVerified | Should -BeOfType [bool]; $e.CopilotDaysVerified | Should -BeFalse -Because 'a user with no Copilot interaction has no day count to verify'
    }
    It 'finalizing leaves the store unchanged and hands out no live reference to it' {
        Add-AuditLogRecord -Store $script:store -Family powerapps -Record (New-AuditRecord 'l1' 'LaunchPowerApp' 'u@x' $script:now @{ AppName = 'A' }) -SeenIds $script:seen | Should -BeTrue
        $first = Complete-AuditLogProfile -Store $script:store
        $first['u@x'].AppLaunches = 99; $first['u@x']['Extra'] = 1
        $second = Complete-AuditLogProfile -Store $script:store
        $second['u@x'].AppLaunches | Should -Be 1; $second['u@x'].ContainsKey('Extra') | Should -BeFalse
        [object]::ReferenceEquals($first['u@x'], $second['u@x']) | Should -BeFalse
        Add-AuditLogRecord -Store $script:store -Family powerapps -Record (New-AuditRecord 'l2' 'LaunchPowerApp' 'u@x' $script:now @{ AppName = 'B' }) -SeenIds $script:seen | Should -BeTrue
        $third = Complete-AuditLogProfile -Store $script:store
        $third['u@x'].AppLaunches | Should -Be 2; $third['u@x'].AppsDistinct | Should -Be 2
    }
    It 'writes nothing to any stream beyond its result, so no payload value or UPN can reach a log or console line' {
        $d = @{ AppIdentity = 'Copilot.MicrosoftCopilot.identity-ZZ'; CopilotEventData = @{ AppHost = 'Teams'; ThreadId = 'thread-ZZ'; Messages = @(@{ Id = 'msg-ZZ'; isPrompt = $true }); AccessedResources = @(@{ Name = 'secret-ZZ.docx'; SiteUrl = 'https://zz.example/x' }) } }
        $record = New-AuditRecord 'w1' 'CopilotInteraction' 'leakcheck@x' $script:now $d
        $emitted = @(
            Test-AuditLogUserActor -Record $record -Verbose *>&1
            Get-AuditLogRecordClass -Family copilot -Record $record -Verbose *>&1
            Add-AuditLogRecord -Store $script:store -Family copilot -Record $record -SeenIds $script:seen -Verbose *>&1
            Complete-AuditLogProfile -Store $script:store -Verbose *>&1
        )
        $emitted.Count | Should -Be 4 -Because 'one result per call and no information, verbose, warning, debug or error record'
        @($emitted | Where-Object { $_ -is [System.Management.Automation.InformationRecord] -or $_ -is [System.Management.Automation.VerboseRecord] -or $_ -is [System.Management.Automation.WarningRecord] -or $_ -is [System.Management.Automation.DebugRecord] -or $_ -is [System.Management.Automation.ErrorRecord] }).Count | Should -Be 0
        $emitted[0] | Should -BeTrue; $emitted[1] | Should -Be 'copilot'; $emitted[2] | Should -BeTrue
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 2a: Copilot classification by AppIdentity (plan revision 8; owner decision 2026-10-18, "AppIdentity before AppHost")
# ---------------------------------------------------------------------------------------------------------------------
# A copilot-family record is classified by its AppIdentity first (Copilot.Studio. = agent, Copilot.MicrosoftCopilot. = Microsoft 365
# Copilot, anything else = other, the host never consulted) and by the explicit host fallback table only when it carries no identity.
# Only a prompt on an IDENTITY-CONFIRMED Microsoft 365 Copilot interaction counts in CopilotPrompts, so a host-only match can never
# supply the COPILOT_RECLAIM veto. The decision's nine acceptance checks (docs/superpowers/decisions/2026-10-18-copilot-appidentity-
# classification.md) sit in this Describe: Studio on Teams with a prompt is an agent (classifier row 1, 'studioPrompt'); a Microsoft
# Copilot identity on an unfamiliar host is a Copilot interaction whose prompt counts (row 2, 'confirmedPromptNewHost'); without
# positive prompt metadata it gives no prompt ('confirmedNoMeta', 'confirmedNoPrompt'); another or unknown identity on a familiar
# host is other (rows 3-4); a malformed identity or an empty suffix is other (rows 5-8); a missing or blank identity on a fallback
# host is a fallback match whose prompt never counts (rows 11-12, 'hostOnlyPrompt'); on Teams or another ambiguous host it is other
# (rows 13-15); prefix case does not matter (rows 9-10); an authoring operation keeps its precedence (row 16). Learn's AppHost table
# was re-read for the table tests (purview/audit-copilot, 2026-10-18): 38 rows, 18 of them in the fallback, 20 left out, and BizChat
# described beside the table.

Describe 'Copilot classification by AppIdentity' {
    Context 'the classifier' {
        It 'classifies <Name>' -ForEach @(
            @{ Name = 'a Studio identity on Teams with a prompt as agent';              Id = 'Copilot.Studio.f4d97b45';          AppHost = 'Teams';   Op = 'CopilotInteraction'; Class = 'agent' }
            @{ Name = 'a Microsoft Copilot identity on an unfamiliar host as copilot'; Id = 'Copilot.MicrosoftCopilot.BizChat'; AppHost = 'NewHost'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'another identity on a familiar host as other';                  Id = 'Copilot.Security.SecurityCopilot'; AppHost = 'Word';    Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'an unknown identity family as other';                           Id = 'Foo.Bar.Baz';                      AppHost = 'Word';    Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'a Studio prefix with an empty remainder as other';              Id = 'Copilot.Studio.';                  AppHost = 'Teams';   Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'a Microsoft Copilot prefix with a blank remainder as other';    Id = 'Copilot.MicrosoftCopilot.   ';     AppHost = 'Word';    Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'Studio inside a longer string as other';                        Id = 'X.Copilot.Studio.abc';             AppHost = 'Teams';   Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'a prefix without its dot as other';                             Id = 'Copilot.StudioX.abc';              AppHost = 'Teams';   Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'a lower-case Studio identity as agent';                         Id = 'copilot.studio.abc';               AppHost = 'Teams';   Op = 'CopilotInteraction'; Class = 'agent' }
            @{ Name = 'an upper-case Microsoft Copilot identity as copilot';           Id = 'COPILOT.MICROSOFTCOPILOT.BIZCHAT'; AppHost = 'BizChat'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'no identity on a fallback host as copilotByHost';               Id = $null;                              AppHost = 'Word';    Op = 'CopilotInteraction'; Class = 'copilotByHost' }
            @{ Name = 'a blank identity on a fallback host as copilotByHost';          Id = '   ';                              AppHost = 'Word';    Op = 'CopilotInteraction'; Class = 'copilotByHost' }
            @{ Name = 'no identity on Teams as other';                                 Id = $null;                              AppHost = 'Teams';   Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'no identity on BizChat as other';                               Id = $null;                              AppHost = 'BizChat'; Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'no identity on a host outside the table as other';              Id = $null;                              AppHost = 'NewHost'; Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'an authoring operation with a Microsoft Copilot identity as agentAuthoring'; Id = 'Copilot.MicrosoftCopilot.BizChat'; AppHost = 'Word'; Op = 'BotCreate'; Class = 'agentAuthoring' }
            # The identity fix (owner decisions ID-1 to ID-3 and ID-8, 2026-10-24): the observed alias is Microsoft 365 Copilot, a MicrosoftAgent identity
            # is a first-party agent on the interaction operation alone, and a Bot* operation keeps its authoring precedence whatever the identity says.
            @{ Name = 'the observed alias Copilot.M365Copilot.Apps on a fallback host as copilot (identity-confirmed), never copilotByHost'; Id = 'Copilot.M365Copilot.Apps'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'the observed alias Copilot.M365Copilot.Bizchat on Office as copilot';                                                  Id = 'Copilot.M365Copilot.Bizchat'; AppHost = 'Office'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'the observed alias Copilot.M365Copilot.WebChat on Office as copilot';                                                  Id = 'Copilot.M365Copilot.WebChat'; AppHost = 'Office'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'the observed alias Copilot.M365Copilot.CoworkChat on the cowork host as copilot';                                      Id = 'Copilot.M365Copilot.CoworkChat'; AppHost = 'cowork'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'the observed alias on Teams as copilot (the identity decides, the shared host is never consulted)';                    Id = 'Copilot.M365Copilot.Apps'; AppHost = 'Teams'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'an upper-case observed alias as copilot';                                                                              Id = 'COPILOT.M365COPILOT.APPS'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'a mixed-case observed alias as copilot';                                                                               Id = 'COPILOT.m365copilot.apps'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'an observed alias with a surface Learn does not know as copilot (the prefix decides, the surface is only a remainder)'; Id = 'Copilot.M365Copilot.SomethingNew'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'copilot' }
            @{ Name = 'the observed alias prefix with nothing after it as other';                                                             Id = 'Copilot.M365Copilot.'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'the observed alias prefix with a blank remainder as other';                                                            Id = 'Copilot.M365Copilot.   '; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'a first-party agent on a CopilotInteraction as firstPartyAgent (the drafting agent of the first probe)';                Id = 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent'; AppHost = 'OutlookSidepane'; Op = 'CopilotInteraction'; Class = 'firstPartyAgent' }
            @{ Name = 'a first-party agent on a fallback host as firstPartyAgent, never copilotByHost';                                        Id = 'MicrosoftAgent.Word.BuiltIn_WordAgent'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'firstPartyAgent' }
            @{ Name = 'a first-party agent of any app, listed or not, as firstPartyAgent (the prefix decides)';                                Id = 'MicrosoftAgent.SomeNewApp.SomeNewAgent'; AppHost = 'NewHost'; Op = 'CopilotInteraction'; Class = 'firstPartyAgent' }
            @{ Name = 'a lower-case first-party agent as firstPartyAgent';                                                                    Id = 'microsoftagent.word.x'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'firstPartyAgent' }
            @{ Name = 'a first-party agent on a lower-case copilotinteraction operation as firstPartyAgent (operations compare case-insensitively)'; Id = 'MicrosoftAgent.Word.x'; AppHost = 'Word'; Op = 'copilotinteraction'; Class = 'firstPartyAgent' }
            @{ Name = 'a first-party agent on an unrecognised operation as other (never the interaction the metric counts)';                  Id = 'MicrosoftAgent.Word.BuiltIn_WordAgent'; AppHost = 'Word'; Op = 'UnrecognisedOperation'; Class = 'other' }
            @{ Name = 'a first-party agent on BotCreate as agentAuthoring (the Bot* precedence holds, review finding IF-R3)';                  Id = 'MicrosoftAgent.Word.BuiltIn_WordAgent'; AppHost = 'Word'; Op = 'BotCreate'; Class = 'agentAuthoring' }
            @{ Name = 'a first-party agent on BotUpdateOperation-BotPublish as agentAuthoring';                                               Id = 'MicrosoftAgent.Word.BuiltIn_WordAgent'; AppHost = 'Word'; Op = 'BotUpdateOperation-BotPublish'; Class = 'agentAuthoring' }
            @{ Name = 'the first-party agent prefix with nothing after it as other';                                                          Id = 'MicrosoftAgent.'; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'other' }
            @{ Name = 'the first-party agent prefix with a blank remainder as other';                                                         Id = 'MicrosoftAgent.   '; AppHost = 'Word'; Op = 'CopilotInteraction'; Class = 'other' }
        ) {
            # The plan's rows name the host key `Host`, which is PowerShell's read-only $Host: a -ForEach row cannot bind it
            # ("Cannot overwrite variable Host because it is read-only or constant", measured 2026-10-18), so the key is AppHost.
            $data = @{ CopilotEventData = @{ AppHost = $AppHost; Messages = @(@{ Id = 'm1'; isPrompt = $true }) } }
            if ($null -ne $Id) { $data['AppIdentity'] = $Id }
            Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'k1' $Op 'u@x' $script:now $data) | Should -BeExactly $Class
        }
        It 'reads the identity from CopilotEventData when auditData has none, and prefers auditData when both carry one' {
            $onlyEvent = New-AuditRecord 'ie1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Teams'; AppIdentity = 'Copilot.MicrosoftCopilot.BizChat' } }
            $both = New-AuditRecord 'ie2' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 'Copilot.Studio.a'; CopilotEventData = @{ AppHost = 'Teams'; AppIdentity = 'Copilot.MicrosoftCopilot.b' } }
            $neither = New-AuditRecord 'ie3' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Teams' } }
            Get-AuditLogRecordClass -Family copilot -Record $onlyEvent | Should -BeExactly 'copilot'
            Get-AuditLogRecordClass -Family copilot -Record $both | Should -BeExactly 'agent'
            Get-AuditLogRecordClass -Family copilot -Record $neither | Should -BeExactly 'other'
            $fromEvent = Get-IdentityOf $onlyEvent; $fromBoth = Get-IdentityOf $both; $fromNeither = Get-IdentityOf $neither
            $fromEvent.Family | Should -BeExactly 'microsoftCopilot'; $fromEvent.Source | Should -BeExactly 'eventData'
            $fromBoth.Family | Should -BeExactly 'studio'; $fromBoth.Source | Should -BeExactly 'auditData'
            $fromNeither.Family | Should -BeExactly 'absent'; $fromNeither.Source | Should -BeExactly ''
        }
        It 'reads the observed alias as the Microsoft 365 Copilot family and a MicrosoftAgent identity as the first-party agent family: <Value>' -ForEach @(
            @{ Value = 'Copilot.M365Copilot.Apps'; Family = 'microsoftCopilot' }
            @{ Value = 'Copilot.M365Copilot.Bizchat'; Family = 'microsoftCopilot' }
            @{ Value = 'COPILOT.M365COPILOT.WEBCHAT'; Family = 'microsoftCopilot' }
            @{ Value = '  Copilot.M365Copilot.CoworkChat  '; Family = 'microsoftCopilot' }
            @{ Value = 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent'; Family = 'microsoftAgent' }
            @{ Value = 'MICROSOFTAGENT.word.x'; Family = 'microsoftAgent' }
            @{ Value = 'Copilot.M365Copilot.'; Family = 'other' }
            @{ Value = 'MicrosoftAgent.'; Family = 'other' }
            @{ Value = 'Copilot.MicrosoftCopilot.MicrosoftAgent.abc'; Family = 'microsoftCopilot' }
            @{ Value = 'MicrosoftAgent.Copilot.M365Copilot.abc'; Family = 'microsoftAgent' }
        ) {
            $found = Get-IdentityOf (New-AuditRecord 'idf1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $Value; CopilotEventData = @{ AppHost = 'Word' } })
            $found.Family | Should -BeExactly $Family -Because 'the whole dotted prefix at the start decides, and a later word never does'
            $found.Source | Should -BeExactly 'auditData'
            @($found.Keys | Sort-Object) | Should -Be @('Family', 'Source') -Because 'the identity text is never part of what the reader returns'
        }
        It 'takes the first identity that is not blank after trimming, auditData before CopilotEventData: <Case>' -ForEach @(
            @{ Case = 'a blank auditData value falls through to CopilotEventData'; AuditValue = '   '; EventValue = 'Copilot.Studio.a'; Family = 'studio'; Source = 'eventData' }
            @{ Case = 'an empty auditData value falls through'; AuditValue = ''; EventValue = 'Copilot.MicrosoftCopilot.a'; Family = 'microsoftCopilot'; Source = 'eventData' }
            @{ Case = 'a null auditData value falls through'; AuditValue = $null; EventValue = 'Copilot.MicrosoftCopilot.a'; Family = 'microsoftCopilot'; Source = 'eventData' }
            @{ Case = 'two blank values read as no identity'; AuditValue = ' '; EventValue = "`t"; Family = 'absent'; Source = '' }
            @{ Case = 'an unrecognised auditData identity wins over a recognised CopilotEventData one'; AuditValue = 'Foo.Bar'; EventValue = 'Copilot.MicrosoftCopilot.a'; Family = 'other'; Source = 'auditData' }
            @{ Case = 'surrounding white space is trimmed before the prefix is matched'; AuditValue = "  Copilot.Studio.abc`t"; EventValue = $null; Family = 'studio'; Source = 'auditData' }
            @{ Case = 'a recognised prefix whose remainder is only white space is malformed once trimmed'; AuditValue = "Copilot.Studio.`t "; EventValue = 'Copilot.MicrosoftCopilot.a'; Family = 'other'; Source = 'auditData' }
        ) {
            $eventData = @{ AppHost = 'Word' }
            if ($null -ne $EventValue) { $eventData['AppIdentity'] = $EventValue }
            $payload = @{ CopilotEventData = $eventData }
            $payload['AppIdentity'] = $AuditValue
            $found = Get-IdentityOf (New-AuditRecord 'ib1' 'CopilotInteraction' 'u@x' $script:now $payload)
            $found.Family | Should -BeExactly $Family -Because $Case
            $found.Source | Should -BeExactly $Source -Because $Case
        }
        It 'reads an identity that is not text as present and unrecognised: other from where it sits, never the host fallback (<Case>)' -ForEach @(
            @{ Case = 'a number'; Value = 12345 }, @{ Case = 'a nested object'; Value = @{ Name = 'Copilot.Studio.a' } }, @{ Case = 'a list holding a Studio identity'; Value = @('Copilot.Studio.a') }, @{ Case = 'a boolean'; Value = $true }
        ) {
            $record = New-AuditRecord 'ib2' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $Value; CopilotEventData = @{ AppHost = 'Word' } }
            $found = Get-IdentityOf $record
            $found.Family | Should -BeExactly 'other'; $found.Source | Should -BeExactly 'auditData'
            Get-AuditLogRecordClass -Family copilot -Record $record | Should -BeExactly 'other' -Because 'Word would be a fallback host, but a present identity decides alone'
        }
        It 'returns only a family and a source: never the identity text, in any member' {
            $found = Get-IdentityOf (New-AuditRecord 'ib3' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 'Copilot.Studio.ZZ-0000'; CopilotEventData = @{ AppHost = 'Teams' } })
            @($found.Keys | Sort-Object) | Should -Be @('Family', 'Source')
            foreach ($member in $found.Values) { $member | Should -BeOfType [string] }
            ($found.Values -join '|') | Should -Not -Match 'ZZ'
            $found.Family | Should -BeExactly 'studio'
        }
        It 'skips a system actor whatever its identity' {
            $record = New-AuditRecord 'sy1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 'Copilot.MicrosoftCopilot.x'; CopilotEventData = @{ AppHost = 'Word' } } 'system'
            Get-AuditLogRecordClass -Family copilot -Record $record | Should -BeExactly 'skip'
        }
        It 'skips an application, service-principal or typeless actor whatever its identity: <UserType>' -ForEach @(
            @{ UserType = 'system' }, @{ UserType = 'application' }, @{ UserType = 'servicePrincipal' }, @{ UserType = '' }
        ) {
            foreach ($identity in 'Copilot.MicrosoftCopilot.x', 'Copilot.Studio.x', 'Foo.Bar.Baz', $null) {
                $data = @{ CopilotEventData = @{ AppHost = 'Word' } }
                if ($null -ne $identity) { $data['AppIdentity'] = $identity }
                $record = New-AuditRecord 'sk1' 'CopilotInteraction' 'u@x' $script:now $data $UserType
                Get-AuditLogRecordClass -Family copilot -Record $record | Should -BeExactly 'skip' -Because "user type '$UserType', identity '$identity'"
            }
            $store = New-AuditLogProfileStore; $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            Add-AuditLogRecord -Store $store -Family copilot -Record (New-AuditRecord 'sk2' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 'Copilot.MicrosoftCopilot.x'; CopilotEventData = @{ AppHost = 'Word' } } $UserType) -SeenIds $seenIds | Should -BeFalse
            (Complete-AuditLogProfile -Store $store).Count | Should -Be 0
        }
        It 'keeps an authoring operation as agentAuthoring whatever the identity says: <Identity>' -ForEach @(
            @{ Identity = 'Copilot.Studio.a' }, @{ Identity = 'Copilot.MicrosoftCopilot.BizChat' }, @{ Identity = 'Foo.Bar.Baz' }, @{ Identity = '' },
            @{ Identity = 'Copilot.M365Copilot.Apps' }, @{ Identity = 'MicrosoftAgent.Word.BuiltIn_WordAgent' }, @{ Identity = 'MicrosoftAgent.' }
        ) {
            foreach ($operation in 'BotCreate', 'BotUpdateOperation-BotPublish', 'BotUpdateOperation-BotShare', 'BotComponentCreate', 'BotComponentUpdate') {
                Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'ba1' $operation 'u@x' $script:now @{ AppIdentity = $Identity; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = $true }) } }) | Should -BeExactly 'agentAuthoring' -Because $operation
            }
        }
        It 'returns exactly the documented fallback table, without Teams, SharePoint or any Chat surface' {
            $expected = @('Word', 'WordOnCanvas', 'Excel', 'PowerPoint', 'PowerPointOnCanvas', 'OneNote', 'OutlookSidepane', 'OutlookOnCanvas', 'Loop', 'Whiteboard', 'Planner', 'Stream', 'Forms', 'Designer', 'Bookings', 'VivaEngage', 'VivaGoals', 'VivaPulse')
            @(Get-AuditLogCopilotHosts).Count | Should -Be 18
            @(Get-AuditLogCopilotHosts | Sort-Object) | Should -Be @($expected | Sort-Object)
            foreach ($left in 'Teams', 'SharePoint', 'OneDrive', 'BizChat', 'Bing', 'Edge', 'M365App', 'Office', 'Outlook') { @(Get-AuditLogCopilotHosts) | Should -Not -Contain $left }
            (Get-Command Get-AuditLogStudioHosts -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty -Because 'an agent needs the Studio identity, so the Studio host table is gone'
            (Get-Module AuditLogCollection).ExportedCommands.ContainsKey('Get-AuditLogStudioHosts') | Should -BeFalse
            InModuleScope AuditLogCollection { [bool](Get-Command Get-AuditLogStudioHosts -ErrorAction SilentlyContinue) } | Should -BeFalse
        }
        It 'leaves every other host of Learn''s AppHost table out of the fallback, and the older Management API names too: without an identity the record is other' {
            # The 20 rows of Learn's table (purview/audit-copilot, read 2026-10-18) that the fallback does not take, BizChat (described
            # beside the table) and the four older names that are no longer on the page.
            $leftOut = @('Teams', 'SharePoint', 'OneDrive', 'Bing', 'Edge', 'M365App', 'Office', 'Outlook', 'OfficeCopilotNotebook', 'OneNoteCopilotNotebook', 'OfficeCopilotSearchAnswer',
                'M365AdminCenter', 'TeamsAdminPortal', 'Copilot in Defender', 'Copilot in Intune', 'Microsoft Purview', 'Security Copilot Standalone', 'Copilot in Azure', 'Logic App', 'Power BI',
                'BizChat', 'DevUI', 'BashTool', 'VivaCopilot', 'Assist365')
            $leftOut.Count | Should -Be 25
            foreach ($left in $leftOut) {
                Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'lo1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = $left } }) | Should -BeExactly 'other' -Because $left
            }
        }
        It 'does not look for the identity words inside a string, or accept a near miss of a prefix: <Case>' -ForEach @(
            @{ Case = 'MicrosoftCopilot inside a longer string'; Value = 'X.Copilot.MicrosoftCopilot.abc' }
            @{ Case = 'a MicrosoftCopilot prefix without its dot'; Value = 'Copilot.MicrosoftCopilotX.abc' }
            @{ Case = 'the two words split by a dot'; Value = 'Copilot.Microsoft.Copilot.abc' }
            @{ Case = 'the bare word MicrosoftCopilot'; Value = 'MicrosoftCopilot' }
            @{ Case = 'the bare word Studio'; Value = 'Studio' }
            @{ Case = 'Studio as a later segment'; Value = 'Copilot.Other.Studio.abc' }
            @{ Case = 'a leading dot'; Value = '.Copilot.Studio.abc' }
            @{ Case = 'M365Copilot inside a longer string'; Value = 'X.Copilot.M365Copilot.abc' }
            @{ Case = 'an M365Copilot prefix without its dot'; Value = 'Copilot.M365CopilotX.Apps' }
            @{ Case = 'the two words split by a dot'; Value = 'Copilot.M365.Copilot.Apps' }
            @{ Case = 'the bare word M365Copilot'; Value = 'M365Copilot' }
            @{ Case = 'the alias spelled without its first word'; Value = 'M365Copilot.Apps' }
            @{ Case = 'M365Copilot as a later segment'; Value = 'Copilot.Other.M365Copilot.abc' }
            @{ Case = 'MicrosoftAgent inside a longer string'; Value = 'X.MicrosoftAgent.Word.abc' }
            @{ Case = 'a MicrosoftAgent prefix without its dot'; Value = 'MicrosoftAgentX.Word.abc' }
            @{ Case = 'a plural MicrosoftAgents prefix'; Value = 'MicrosoftAgents.Word.abc' }
            @{ Case = 'the two words split by a dot (Microsoft.Agent)'; Value = 'Microsoft.Agent.Word.abc' }
            @{ Case = 'the bare word MicrosoftAgent'; Value = 'MicrosoftAgent' }
            @{ Case = 'MicrosoftAgent as a later segment'; Value = 'Copilot.Other.MicrosoftAgent.abc' }
        ) {
            $record = New-AuditRecord 'nw1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $Value; CopilotEventData = @{ AppHost = 'Word' } }
            Get-AuditLogRecordClass -Family copilot -Record $record | Should -BeExactly 'other' -Because 'Word is a fallback host, but a present identity that is not a recognised prefix decides alone'
            (Get-IdentityOf $record).Family | Should -BeExactly 'other'
        }
        It 'matches the fallback host case-insensitively' {
            Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'ch1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'wordoncanvas' } }) | Should -BeExactly 'copilotByHost'
            Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'ch2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'VIVAPULSE' } }) | Should -BeExactly 'copilotByHost'
        }
        It 'labels each host of Learn''s AppHost table and BizChat by its own name, the five Chat surfaces as Chat and any other host as Other' {
            # The 38 rows of Learn's table (read 2026-10-18) and BizChat: 34 show their own name, BizChat, Bing, Edge, M365App and Office show as Chat.
            $chat = @('BizChat', 'Bing', 'Edge', 'M365App', 'Office')
            $ownName = @('Bookings', 'Copilot in Azure', 'Copilot in Defender', 'Copilot in Intune', 'Designer', 'Excel', 'Forms', 'Logic App', 'Loop', 'M365AdminCenter', 'Microsoft Purview',
                'OfficeCopilotNotebook', 'OfficeCopilotSearchAnswer', 'OneDrive', 'OneNote', 'OneNoteCopilotNotebook', 'Outlook', 'OutlookOnCanvas', 'OutlookSidepane', 'Planner', 'Power BI',
                'PowerPoint', 'PowerPointOnCanvas', 'Security Copilot Standalone', 'SharePoint', 'Stream', 'Teams', 'TeamsAdminPortal', 'VivaEngage', 'VivaGoals', 'VivaPulse', 'Whiteboard', 'Word', 'WordOnCanvas')
            $ownName.Count | Should -Be 34
            $other = @('NewHost', '', 'Defender', 'DevUI', 'BashTool', 'VivaCopilot', 'Assist365', 'Teams2')
            $labels = InModuleScope AuditLogCollection -Parameters @{ chat = $chat; own = $ownName; other = $other } {
                param($chat, $own, $other)
                @{
                    chat  = @($chat | ForEach-Object { Get-AuditLogCopilotHostLabel -AppHost $_ })
                    own   = @($own | ForEach-Object { Get-AuditLogCopilotHostLabel -AppHost $_ })
                    other = @($other | ForEach-Object { Get-AuditLogCopilotHostLabel -AppHost $_ })
                    lower = Get-AuditLogCopilotHostLabel -AppHost 'bizchat'
                    upper = Get-AuditLogCopilotHostLabel -AppHost 'POWER BI'
                    none  = Get-AuditLogCopilotHostLabel -AppHost $null
                }
            }
            @($labels.chat | Select-Object -Unique) | Should -Be @('Chat'); $labels.chat.Count | Should -Be 5
            @($labels.own) | Should -Be $ownName
            @($labels.other | Select-Object -Unique) | Should -Be @('Other'); $labels.other.Count | Should -Be $other.Count
            $labels.lower | Should -BeExactly 'Chat'
            $labels.upper | Should -BeExactly 'Power BI' -Because 'the label is the table''s own spelling, however the record cased it'
            $labels.none | Should -BeExactly 'Other'
        }
    }

    Context 'the aggregation' {
        It 'aggregates by class: <Name>' -ForEach @(
            @{ Name = 'a Studio prompt adds an agent interaction and no Copilot prompt';    Records = 'studioPrompt';             Expect = @{ AgentInteractions = 1; CopilotInteractions = 0; CopilotPrompts = '' } }
            @{ Name = 'a confirmed prompt on an unfamiliar host counts, labelled Other';     Records = 'confirmedPromptNewHost';   Expect = @{ CopilotInteractions = 1; CopilotPrompts = 1; CopilotHosts = 'Other 1' } }
            @{ Name = 'a confirmed interaction without metadata leaves prompts unverified'; Records = 'confirmedNoMeta';          Expect = @{ CopilotInteractions = 1; CopilotPrompts = '' } }
            @{ Name = 'a host-only prompt is an interaction and never a prompt';            Records = 'hostOnlyPrompt';           Expect = @{ CopilotInteractions = 1; CopilotPrompts = ''; CopilotHosts = 'Word 1' } }
            @{ Name = 'a host-only record blocks the verified zero';                        Records = 'confirmedNoPrompt,hostOnly'; Expect = @{ CopilotInteractions = 2; CopilotPrompts = '' } }
            @{ Name = 'confirmed records with metadata and no prompt give a verified zero'; Records = 'confirmedNoPrompt';        Expect = @{ CopilotInteractions = 1; CopilotPrompts = 0 } }
            @{ Name = 'a confirmed prompt is kept beside a host-only prompt, not added to'; Records = 'confirmedPrompt,hostOnlyPrompt'; Expect = @{ CopilotInteractions = 2; CopilotPrompts = 1 } }
            @{ Name = 'every Copilot Chat surface shows as Chat';                           Records = 'chatSurfaces';             Expect = @{ CopilotHosts = 'Chat 5' } }
        ) {
            $store = New-AuditLogProfileStore; $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($record in @(New-ClassRecords $Records)) { Add-AuditLogRecord -Store $store -Family copilot -Record $record -SeenIds $seenIds | Out-Null }
            $entry = (Complete-AuditLogProfile -Store $store)['class@example.test']
            foreach ($key in $Expect.Keys) {
                $entry[$key] | Should -BeOfType $Expect[$key].GetType() -Because "$key keeps the type that tells a blank from a zero"
                $entry[$key] | Should -BeExactly $Expect[$key] -Because $key
            }
        }
        It 'keeps the verified flag on the rule that gates the prompt zero: <Records> is <Verified>' -ForEach @(
            @{ Records = 'studioPrompt'; Verified = $false }
            @{ Records = 'confirmedPromptNewHost'; Verified = $true }
            @{ Records = 'confirmedNoMeta'; Verified = $false }
            @{ Records = 'hostOnlyPrompt'; Verified = $false }
            @{ Records = 'hostOnly'; Verified = $false }
            @{ Records = 'confirmedNoPrompt,hostOnly'; Verified = $false }
            @{ Records = 'confirmedNoPrompt'; Verified = $true }
            @{ Records = 'confirmedNoPrompt,confirmedPrompt'; Verified = $true }
            @{ Records = 'confirmedPrompt,hostOnlyPrompt'; Verified = $false }
            @{ Records = 'confirmedNoPrompt,confirmedNoMeta'; Verified = $false }
            @{ Records = 'chatSurfaces'; Verified = $false }
        ) {
            $store = New-AuditLogProfileStore; $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            foreach ($record in @(New-ClassRecords $Records)) { Add-AuditLogRecord -Store $store -Family copilot -Record $record -SeenIds $seenIds | Out-Null }
            (Complete-AuditLogProfile -Store $store)['class@example.test'].CopilotPromptsVerified | Should -BeExactly $Verified
        }
        It 'counts a host-only record in every class-2 figure but prompts: interactions, days, last time, host, resources and plugins' {
            $store = New-AuditLogProfileStore; $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $data = @{ CopilotEventData = @{ AppHost = 'Excel'; Messages = @(@{ Id = 'm'; isPrompt = $true }); AccessedResources = @(@{ Name = 'a' }); AISystemPlugin = @(@{ Id = 'p1'; Name = 'Plugin' }) } }
            Add-AuditLogRecord -Store $store -Family copilot -Record (New-AuditRecord 'ho1' 'CopilotInteraction' 'h@x' $script:now.AddDays(-1) $data) -SeenIds $seenIds | Should -BeTrue
            $entry = (Complete-AuditLogProfile -Store $store)['h@x']
            $entry.CopilotInteractions | Should -Be 1; $entry.CopilotDaysActive | Should -Be 1; $entry.CopilotHosts | Should -BeExactly 'Excel 1'
            $entry.CopilotGroundedInteractions | Should -Be 1; $entry.CopilotPluginsEnabled | Should -Be 1
            $entry.CopilotLastInteractionUtc | Should -BeExactly $script:now.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
            $entry.CopilotPrompts | Should -BeOfType [string]; $entry.CopilotPrompts | Should -BeExactly ''
            $entry.AgentInteractions | Should -Be 0; $entry.CopilotOtherInteractions | Should -Be 0
        }
        It 'counts an identity-confirmed record that carries no CopilotEventData as an interaction under the host label Other' {
            $store = New-AuditLogProfileStore; $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            Add-AuditLogRecord -Store $store -Family copilot -Record (New-AuditRecord 'ne1' 'CopilotInteraction' 'n@x' $script:now @{ AppIdentity = $script:confirmedIdentity }) -SeenIds $seenIds | Should -BeTrue
            $entry = (Complete-AuditLogProfile -Store $store)['n@x']
            $entry.CopilotInteractions | Should -Be 1; $entry.CopilotHosts | Should -BeExactly 'Other 1'; $entry.CopilotGroundedInteractions | Should -Be 0; $entry.CopilotPluginsEnabled | Should -Be 0
            $entry.CopilotPrompts | Should -BeExactly ''; $entry.CopilotPromptsVerified | Should -BeFalse
        }
        It 'counts a record of another identity family only in CopilotOtherInteractions, whatever its familiar host' {
            $store = New-AuditLogProfileStore; $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            Add-AuditLogRecord -Store $store -Family copilot -Record (New-AuditRecord 'ot1' 'CopilotInteraction' 'o@x' $script:now @{ AppIdentity = 'Copilot.Security.SecurityCopilot'; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = $true }) } }) -SeenIds $seenIds | Should -BeTrue
            $entry = (Complete-AuditLogProfile -Store $store)['o@x']
            $entry.CopilotOtherInteractions | Should -Be 1; $entry.CopilotInteractions | Should -Be 0; $entry.AgentInteractions | Should -Be 0
            $entry.CopilotHosts | Should -BeExactly ''; $entry.CopilotPrompts | Should -BeExactly ''; $entry.CopilotDaysActive | Should -Be 0
        }

        # ---- The identity fix (owner decisions ID-1 to ID-8, 2026-10-24; plan 2026-10-24-audit-log-identity-fix.md, Task 1) ----------------------
        It 'counts a Microsoft first-party agent interaction in MicrosoftAgentInteractions and in nothing else, whatever the record carries (ID-8, mutants ID-M4 and ID-M5)' {
            $carried = @{ AccessedResources = @(@{ Name = 'a' }); AISystemPlugin = @(@{ Id = 'p1'; Name = 'Plugin' }) }
            $record = New-IdRecord 'fp1' 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent' -AppHost 'OutlookSidepane' -Prompt $true -Licence 'Premium' -Extra $carried -DaysAgo 1
            $entry = Get-EntryOfRecords copilot @($record)
            $expected = [ordered]@{
                AppLaunches = 0; AppsDistinct = 0; AppLastLaunchUtc = ''; FlowAuthoringEvents = 0
                CopilotInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false; CopilotDaysVerified = $false; CopilotDaysActive = 0
                CopilotLastInteractionUtc = ''; CopilotHosts = ''; CopilotGroundedInteractions = 0; CopilotPluginsEnabled = 0
                AgentInteractions = 0; AgentAuthoringEvents = 0; CopilotOtherInteractions = 0; MicrosoftAgentInteractions = 1
            }
            @($entry.Keys | Sort-Object) | Should -Be @($expected.Keys | Sort-Object)
            foreach ($key in $expected.Keys) {
                $entry[$key] | Should -BeOfType $expected[$key].GetType() -Because "$key keeps the type that tells a blank from a zero"
                $entry[$key] | Should -BeExactly $expected[$key] -Because "${key}: a first-party agent record, with prompt metadata, a resource, a plugin and a timestamp, changes MicrosoftAgentInteractions and nothing else"
            }
        }
        It 'counts every first-party agent interaction of a user, of any app, once each, and leaves the Copilot figures of the same user alone' {
            $records = @(
                (New-IdRecord 'fp-a' 'MicrosoftAgent.Word.BuiltIn_WordAgent' -AppHost 'Word' -Licence 'Premium')
                (New-IdRecord 'fp-b' 'MicrosoftAgent.PowerPoint.BuiltIn_PowerPointAgent' -AppHost 'PowerPoint')
                (New-IdRecord 'fp-c' 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent' -AppHost 'OutlookSidepane')
                (New-IdRecord 'cp-a' 'Copilot.M365Copilot.Apps' -AppHost 'Word' -Prompt $false)
            )
            $entry = Get-EntryOfRecords copilot $records
            $entry.MicrosoftAgentInteractions | Should -Be 3
            $entry.CopilotInteractions | Should -Be 1 -Because 'the one alias record; the agent records add nothing to it'
            $entry.CopilotHosts | Should -BeExactly 'Word 1' -Because 'no host of a first-party agent record reaches the host list'
            $entry.CopilotPrompts | Should -BeOfType [int] -Because 'a measured zero, not a blank: the one Copilot interaction carries metadata'
            $entry.CopilotPrompts | Should -Be 0 -Because 'the one Copilot interaction carries no prompt; the three agent prompts are not counted'
        }
        It 'counts a first-party agent identity on a Bot* operation as agent authoring and never as a first-party agent interaction (the collision, review finding IF-R3, mutant ID-M2b)' {
            $entry = Get-EntryOfRecords copilot @((New-IdRecord 'col1' 'MicrosoftAgent.Word.BuiltIn_WordAgent' -Op 'BotCreate'))
            $entry.AgentAuthoringEvents | Should -Be 1 -Because 'the Bot* precedence of the classifier is unchanged whatever the identity'
            $entry.MicrosoftAgentInteractions | Should -Be 0
            $entry.CopilotInteractions | Should -Be 0; $entry.AgentInteractions | Should -Be 0; $entry.CopilotOtherInteractions | Should -Be 0
        }
        It 'counts a first-party agent identity on an operation that is neither the interaction nor an authoring one in CopilotOtherInteractions only (mutant ID-M2)' {
            $entry = Get-EntryOfRecords copilot @((New-IdRecord 'oth1' 'MicrosoftAgent.Word.BuiltIn_WordAgent' -Op 'UnrecognisedOperation'))
            $entry.CopilotOtherInteractions | Should -Be 1
            $entry.MicrosoftAgentInteractions | Should -Be 0
            $entry.CopilotInteractions | Should -Be 0; $entry.AgentAuthoringEvents | Should -Be 0; $entry.AgentInteractions | Should -Be 0
        }
        It 'counts nothing for a first-party agent record whose actor is not an eligible person: <Case> (the actor check comes before every class, ID-8)' -ForEach @(
            @{ Case = 'a system actor'; UserType = 'system'; Upn = 'testuser@contoso.com' }
            @{ Case = 'a service principal'; UserType = 'servicePrincipal'; Upn = 'testuser@contoso.com' }
            @{ Case = 'an agent actor'; UserType = 'agent'; Upn = 'testuser@contoso.com' }
            @{ Case = 'an unresolved user type'; UserType = 'unknownFutureValue'; Upn = 'testuser@contoso.com' }
            @{ Case = 'a person type with a blank principal name'; UserType = 'regular'; Upn = '' }
        ) {
            $store = New-AuditLogProfileStore
            $seenIds = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
            $record = New-IdRecord 'na1' 'MicrosoftAgent.Word.BuiltIn_WordAgent' -Upn $Upn -UserType $UserType
            Get-AuditLogRecordClass -Family copilot -Record $record | Should -BeExactly 'skip' -Because $Case
            Add-AuditLogRecord -Store $store -Family copilot -Record $record -SeenIds $seenIds | Should -BeFalse -Because $Case
            (Complete-AuditLogProfile -Store $store).Count | Should -Be 0 -Because 'a first-party agent record from a non-person actor counts nothing and is a diagnostic row only'
        }
        It 'counts an observed-alias interaction as an identity-confirmed Microsoft 365 Copilot interaction with its prompt, exactly as Learn''s form does: <Surface> (ID-1, mutant ID-M1)' -ForEach @(
            @{ Surface = 'Apps'; AppHost = 'Word' }, @{ Surface = 'Bizchat'; AppHost = 'Office' }, @{ Surface = 'WebChat'; AppHost = 'Office' }, @{ Surface = 'CoworkChat'; AppHost = 'cowork' }
        ) {
            $entry = Get-EntryOfRecords copilot @((New-IdRecord 'al1' "Copilot.M365Copilot.$Surface" -AppHost $AppHost -Prompt $true))
            $entry.CopilotInteractions | Should -Be 1
            $entry.CopilotPrompts | Should -BeOfType [int]; $entry.CopilotPrompts | Should -Be 1 -Because 'the alias is identity-confirmed, so its prompt counts'
            $entry.CopilotPromptsVerified | Should -BeOfType [bool]; $entry.CopilotPromptsVerified | Should -BeTrue
            $entry.CopilotOtherInteractions | Should -Be 0; $entry.MicrosoftAgentInteractions | Should -Be 0; $entry.AgentInteractions | Should -Be 0
        }
        It 'counts an observed-alias interaction the same whatever its licence type says: <Case> (ID-4: no licence type erases an interaction or a prompt)' -ForEach @(
            @{ Case = 'Premium'; Licence = 'Premium' }, @{ Case = 'Starter'; Licence = 'Starter' }, @{ Case = 'an unrecognised value'; Licence = 'Gold' }
            @{ Case = 'an empty value'; Licence = '' }, @{ Case = 'a blank value'; Licence = '   ' }, @{ Case = 'a number'; Licence = 42 }, @{ Case = 'no value'; Licence = $null }
        ) {
            $without = Get-EntryOfRecords copilot @((New-IdRecord 'lt1' 'Copilot.M365Copilot.WebChat' -AppHost 'Office' -Prompt $true))
            $with = Get-EntryOfRecords copilot @((New-IdRecord 'lt1' 'Copilot.M365Copilot.WebChat' -AppHost 'Office' -Prompt $true -Licence $Licence))
            $with.CopilotInteractions | Should -Be 1 -Because 'a Starter interaction is still an identity-confirmed Microsoft 365 Copilot interaction'
            $with.CopilotPrompts | Should -Be 1
            $with.CopilotPromptsVerified | Should -BeTrue
            @($with.Keys | Sort-Object) | Should -Be @($without.Keys | Sort-Object)
            foreach ($key in $without.Keys) { $with[$key] | Should -BeExactly $without[$key] -Because "$key must not depend on the licence type" }
        }
        It 'reads the five records of the first probe end to end: four Microsoft 365 Copilot interactions with three prompts and one first-party agent interaction (evidence E3, on the new code)' {
            $records = @(
                (New-IdRecord 'e3-1' 'Copilot.M365Copilot.Bizchat' -AppHost 'Office' -Prompt $true -Licence 'Premium')
                (New-IdRecord 'e3-2' 'Copilot.M365Copilot.Apps' -AppHost 'Word' -Prompt $true)
                (New-IdRecord 'e3-3' 'Copilot.M365Copilot.Apps' -AppHost 'Outlook' -Prompt $false)
                (New-IdRecord 'e3-4' 'Copilot.M365Copilot.WebChat' -AppHost 'Office' -Prompt $true -Licence 'Starter')
                (New-IdRecord 'e3-5' 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent' -AppHost 'OutlookSidepane' -Prompt $true -Licence 'Premium')
            )
            $entry = Get-EntryOfRecords copilot $records
            $entry.CopilotInteractions | Should -Be 4 -Because 'master read all five as other: CopilotInteractions 0 beside real use'
            $entry.CopilotPrompts | Should -BeOfType [int]; $entry.CopilotPrompts | Should -Be 3
            $entry.CopilotPromptsVerified | Should -BeOfType [bool]; $entry.CopilotPromptsVerified | Should -BeTrue
            $entry.CopilotOtherInteractions | Should -Be 0
            $entry.MicrosoftAgentInteractions | Should -Be 1
            $entry.AgentInteractions | Should -Be 0; $entry.AgentAuthoringEvents | Should -Be 0
            $entry.CopilotHosts | Should -BeExactly 'Chat 2; Outlook 1; Word 1' -Because 'the first-party agent record is in no host figure'
            $entry.CopilotDaysActive | Should -Be 1; $entry.CopilotDaysVerified | Should -BeTrue
        }
        It 'reads the observed alias exactly as Learn''s form, key by key: the same raw records with every alias identity rewritten give an identical entry (the twin comparison, hosts and a Teams host included)' {
            $rows = @(
                @{ Identity = 'Copilot.M365Copilot.Bizchat'; AppHost = 'Office'; Prompt = $true; Licence = 'Premium'; Days = 2; Extra = @{} }
                @{ Identity = 'Copilot.M365Copilot.Apps'; AppHost = 'Word'; Prompt = $true; Licence = $null; Days = 1; Extra = @{ AccessedResources = @(@{ Name = 'a' }); AISystemPlugin = @(@{ Id = 'p1'; Name = 'Plugin' }) } }
                @{ Identity = 'Copilot.M365Copilot.Apps'; AppHost = 'Outlook'; Prompt = $false; Licence = $null; Days = 1; Extra = @{} }
                @{ Identity = 'Copilot.M365Copilot.Apps'; AppHost = 'Teams'; Prompt = $true; Licence = $null; Days = 3; Extra = @{ AISystemPlugin = @(@{ Id = 'p2'; Name = 'Other plugin' }) } }
                @{ Identity = 'Copilot.M365Copilot.WebChat'; AppHost = 'Office'; Prompt = $true; Licence = 'Starter'; Days = 4; Extra = @{} }
                @{ Identity = 'Copilot.M365Copilot.CoworkChat'; AppHost = 'cowork'; Prompt = $false; Licence = $null; Days = 4; Extra = @{} }
            )
            $build = {
                param([bool]$Rewrite)
                $n = 0
                foreach ($row in $rows) {
                    $n++
                    $identity = $row.Identity
                    if ($Rewrite) { $identity = $identity -replace '^Copilot\.M365Copilot\.', 'Copilot.MicrosoftCopilot.' }
                    New-IdRecord "tw-$n" $identity -AppHost $row.AppHost -Prompt $row.Prompt -Licence $row.Licence -DaysAgo $row.Days -Extra $row.Extra
                }
            }
            $aliasRecords = @(& $build $false); $learnRecords = @(& $build $true)
            foreach ($record in $aliasRecords) { $record.auditData.AppIdentity | Should -BeLike 'Copilot.M365Copilot.*' }
            foreach ($record in $learnRecords) { $record.auditData.AppIdentity | Should -BeLike 'Copilot.MicrosoftCopilot.*' -Because 'every alias identity is rewritten to Learn''s form, or the comparison compares a set with itself' }
            $alias = Get-EntryOfRecords copilot $aliasRecords
            $learn = Get-EntryOfRecords copilot $learnRecords
            $alias.CopilotInteractions | Should -Be 6 -Because 'non-vacuity: the alias records are read, or the comparison below proves nothing'
            $alias.CopilotPrompts | Should -Be 4; $alias.CopilotGroundedInteractions | Should -Be 1; $alias.CopilotPluginsEnabled | Should -Be 2; $alias.CopilotDaysActive | Should -Be 4
            $alias.CopilotHosts | Should -Match 'Teams 1' -Because 'the Teams-hosted alias record is a Copilot interaction of the Teams host, as Learn''s form is'
            @($alias.Keys | Sort-Object) | Should -Be @($learn.Keys | Sort-Object)
            foreach ($key in $learn.Keys) {
                $alias[$key] | Should -BeOfType $learn[$key].GetType() -Because "$key"
                $alias[$key] | Should -BeExactly $learn[$key] -Because "$key must be identical for the alias and for Learn's form"
            }
        }
    }

    Context 'through the drain and the probe''s observation' {
        BeforeEach {
            Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
            $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
        }
        AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

        It 'never lets a raw AppIdentity reach the profile, a stream, the log or -Observe' {
            $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
            $leakUpn = 'leak-ZZ@example.test'
            $records = @(
                (New-AuditRecord 'iz1' 'CopilotInteraction' $leakUpn $script:now @{ AppIdentity = 'Copilot.Studio.ZZ-0000'; CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id = 'msg-ZZ'; isPrompt = $true }) } }),
                (New-AuditRecord 'iz2' 'CopilotInteraction' $leakUpn $script:now @{ CopilotEventData = @{ AppHost = 'BizChat'; AppIdentity = 'Copilot.MicrosoftCopilot.ZZ'; Messages = @(@{ Id = 'msg-ZZ2'; isPrompt = $true }) } }),
                (New-AuditRecord 'iz3' 'CopilotInteraction' $leakUpn $script:now @{ AppIdentity = 'Copilot.Security.ZZ-sec'; CopilotEventData = @{ AppHost = 'Word' } }),
                (New-AuditRecord 'iz4' 'CopilotInteraction' $leakUpn $script:now @{ AppIdentity = @{ Name = 'ZZ-object' }; CopilotEventData = @{ AppHost = 'Word' } }),
                (New-AuditRecord 'iz5' 'BotCreate' $leakUpn $script:now @{ AppIdentity = 'Copilot.Studio.ZZ-author' })
            )
            $script:fake.Records['copilot-0'] = @(@{ value = @($records[0], $records[1], $records[2], $records[3], $records[4], 'text-record-ZZ', $null); '@odata.nextLink' = 'https://graph.example/next?token=ZZ' }, 'FAIL')
            $observed = [System.Collections.Generic.List[object]]::new()
            $VerbosePreference = 'Continue'; $InformationPreference = 'Continue'; $DebugPreference = 'Continue'; $WarningPreference = 'Continue'
            $streams = @(Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn -Observe { $observed.Add(@($args)) } *>&1)
            $result = @($streams | Where-Object { $_ -is [hashtable] })
            $result.Count | Should -Be 1 -Because 'the result, and no information, verbose, warning, debug or error record'
            @($streams | Where-Object { $_ -isnot [hashtable] }).Count | Should -Be 0
            $entry = $result[0].AuditLogProfile[$leakUpn]
            $entry.AgentInteractions | Should -Be 1 -Because 'the canary records must really be read, or the scans below prove nothing'
            $entry.CopilotInteractions | Should -Be 1; $entry.CopilotOtherInteractions | Should -Be 2; $entry.AgentAuthoringEvents | Should -Be 1
            foreach ($value in $entry.Values) { (($value -is [int]) -or ($value -is [string]) -or ($value -is [bool])) | Should -BeTrue }
            ($entry | ConvertTo-Json -Depth 8 -Compress) | Should -Not -Match 'ZZ'
            $everyLine = @($script:warn) + @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message }) + @($global:LoaAuditTestCounter.console) + @($global:LoaAuditTestCounter.progress | ForEach-Object { "$($_.Activity) $($_.Status)" })
            $everyLine.Count | Should -BeGreaterThan 3 -Because 'a scan over a few lines proves little'
            foreach ($line in $everyLine) { $line | Should -Not -Match 'ZZ|Copilot\.Studio|Copilot\.MicrosoftCopilot|Copilot\.Security|token' }
            $observed.Count | Should -Be 5
            # Nine values since the identity fix: the identity FORM (a constant built from finite lists, <masked> in place of any other component) is among
            # them, so the tuple legitimately holds the words Copilot.Studio and Copilot.MicrosoftCopilot; the canary still never appears.
            foreach ($tuple in $observed) { $tuple.Count | Should -Be 9; (($tuple | ForEach-Object { [string]$_ }) -join '|') | Should -Not -Match 'ZZ|leak|example' }
            @($observed | ForEach-Object { $_[4] }) | Should -Be @('studio', 'microsoftCopilot', 'other', 'other', 'studio')
            @($observed | ForEach-Object { $_[5] }) | Should -Be @('auditData', 'eventData', 'auditData', 'auditData', 'auditData')
            @($observed | ForEach-Object { $_[6] }) | Should -Be @('Copilot.Studio.<masked>', 'Copilot.MicrosoftCopilot.<masked>', '<masked>', '<masked>', 'Copilot.Studio.<masked>') -Because 'the canary components are masked, whatever their spelling'
            @($observed | ForEach-Object { $_[7] }) | Should -Be @('missing', 'missing', 'missing', 'missing', 'missing')
            @($observed | ForEach-Object { $_[8] }) | Should -Be @('eligible human actor', 'eligible human actor', 'eligible human actor', 'eligible human actor', 'eligible human actor') -Because 'the category names no user'
            $script:warn.Count | Should -BeGreaterThan 0
        }
        It 'tells the observer the identity family, where it was found, the identity form, the licence-type category and the actor category, nine arguments in all: family, operation, host, hasMessages, identityFamily, identitySource, identityForm, licenceCategory, actorCategory' {
            foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
            $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'o-pa' 'LaunchPowerApp' 'u@x' $script:now @{ AppName = 'A'; AppIdentity = 'Copilot.Studio.a'; CopilotEventData = @{ AppHost = 'Teams'; AppIdentity = 'Copilot.Studio.a' } })) })
            $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'o-fl' 'CreateFlow' 'u@x' $script:now @{ AppIdentity = 'Copilot.MicrosoftCopilot.a' })) })
            $script:fake.Records['copilot-0'] = @(@{ value = @(
                (New-AuditRecord 'o1' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:studioIdentity; CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id = 'm'; isPrompt = $true }) } }),
                (New-AuditRecord 'o2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'BizChat'; AppIdentity = 'Copilot.MicrosoftCopilot.BizChat' } }),
                (New-AuditRecord 'o3' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 'Copilot.Security.SecurityCopilot'; CopilotEventData = @{ AppHost = 'Defender' } }),
                (New-AuditRecord 'o4' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }),
                (New-AuditRecord 'o5' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = '   '; CopilotEventData = @{ AppHost = 'Teams' } }),
                (New-AuditRecord 'o6' 'BotCreate' 'u@x' $script:now @{ AppIdentity = $script:studioIdentity }),
                (New-AuditRecord 'o7' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 12345; CopilotEventData = @{ AppHost = 'Word' } }),
                (New-AuditRecord 'o8' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = 'Copilot.Studio.x' } 'system')
            ) })
            $observed = [System.Collections.Generic.List[object]]::new()
            Complete-AuditLogQueries -Handle (New-Handle @('powerapps', 'flow', 'copilot') 1) -SkippedWarnings $script:warn -Observe { $observed.Add(@($args)) } | Out-Null
            $lines = @($observed | ForEach-Object { ($_ | ForEach-Object { [string]$_ }) -join '|' })
            $lines | Should -Be @(
                'powerapps|LaunchPowerApp||False|||||eligible human actor'
                'flow|CreateFlow||False|||||eligible human actor'
                'copilot|CopilotInteraction|Teams|True|studio|auditData|Copilot.Studio.<masked>|missing|eligible human actor'
                'copilot|CopilotInteraction|BizChat|False|microsoftCopilot|eventData|Copilot.MicrosoftCopilot.BizChat|missing|eligible human actor'
                'copilot|CopilotInteraction|Defender|False|other|auditData|<masked>|missing|eligible human actor'
                'copilot|CopilotInteraction|Word|False|absent|||missing|eligible human actor'
                'copilot|CopilotInteraction|Teams|False|absent|||missing|eligible human actor'
                'copilot|BotCreate||False|studio|auditData|Copilot.Studio.<masked>|missing|eligible human actor'
                'copilot|CopilotInteraction|Word|False|other|auditData|<masked>|missing|eligible human actor'
                'copilot|CopilotInteraction||False|studio|auditData|Copilot.Studio.<masked>|missing|explicit non-human actor'
            )
            foreach ($tuple in $observed) { $tuple.Count | Should -Be 9 }
        }
    }
}

# The shared fixtures Task 5's router depends on. PostedBodies is where the fake Graph router records the parsed body of
# every POST it receives, so a test can assert the submission order; a missing or shared list would fail there with no
# named cause.
Describe 'The shared fixtures: PostedBodies' {
    It 'gives every reset a new, empty List[object] beside the other fake-router state' {
        Reset-LoaAuditTestFixtures -Now $script:now
        $first = $global:LoaAuditTestFake.PostedBodies
        $global:LoaAuditTestFake.ContainsKey('PostedBodies') | Should -BeTrue
        ($first -is [System.Collections.Generic.List[object]]) | Should -BeTrue -Because 'the router appends with Add(), which a fixed-size array does not support'
        $first.Count | Should -Be 0
        $first.Add(@{ filterEndDateTime = '2026-10-18T12:00:00Z' })
        Reset-LoaAuditTestFixtures -Now $script:now
        $global:LoaAuditTestFake.PostedBodies.Count | Should -Be 0 -Because 'a reset must not carry the previous test''s bodies'
        [object]::ReferenceEquals($first, $global:LoaAuditTestFake.PostedBodies) | Should -BeFalse
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 3: the deadline-aware request wrapper
# ---------------------------------------------------------------------------------------------------------------------
# Every module-scope mock below reads GLOBAL fixtures only (harness H1, H2). The real Microsoft.Graph.Authentication is imported by
# the container. Since plan revision 8d the wrapper never reads or changes the SDK request context; the Describe that follows this one
# pins that.

Describe 'Invoke-AuditLogRequest' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
    }
    It 'returns Ok on the first attempt with what the helper answered' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { @{ id = 'q1' } } }
        $r = Invoke-AuditRequest @{ Method = 'POST'; Uri = 'u'; Body = '{}'; Deadline = $script:now.AddMinutes(2) }
        $r.Ok | Should -BeTrue; $r.Response.id | Should -Be 'q1'; $r.Status | Should -Be 200; $r.Throttled | Should -BeFalse
    }
    It 'passes -MaxRetries 0 on every helper call (the lane owns retries)' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { @{} } }
        Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) } | Out-Null
        Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $MaxRetries -eq 0 }
    }
    It 'waits Retry-After on a 429 inside the deadline and then succeeds' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; if ($global:LoaAuditTestCounter.v -eq 1) { throw (New-LoaAuditTestGraphError 429 30) }; @{ ok = 1 } } }
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) }
        $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(30); $global:LoaAuditTestCounter.v | Should -Be 2
    }
    It 'starts a request only while at least one whole second of the deadline is left: with <Left> s left it <Outcome>' -ForEach @(
        @{ Left = 900; Starts = $true; Outcome = 'starts it' }, @{ Left = 7.9; Starts = $true; Outcome = 'starts it' }, @{ Left = 1; Starts = $true; Outcome = 'starts it' }
        @{ Left = 0.999; Starts = $false; Outcome = 'starts none' }, @{ Left = 0.2; Starts = $false; Outcome = 'starts none' }, @{ Left = 0; Starts = $false; Outcome = 'starts none' }
    ) {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; @{ ok = 1 } } }
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds($Left) }
        if ($Starts) { $r.Ok | Should -BeTrue; $global:LoaAuditTestCounter.v | Should -Be 1 }
        else { $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $global:LoaAuditTestCounter.v | Should -Be 0 -Because 'under one whole second no request may start' }
    }
    It 'a wait past the deadline returns Throttled without sleeping and reports the not-before time' {
        Mock Invoke-GraphWithRetry { throw (New-LoaAuditTestGraphError 429 600) } -ModuleName AuditLogCollection
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(90) }
        $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $r.NotBeforeUtc | Should -Be $script:now.AddSeconds(600); $global:LoaAuditTestSleeps.Count | Should -Be 0
        $r.Status | Should -Be 429 -Because 'a Throttled outcome after a failed attempt keeps that attempt''s status'
    }
    It 'a deadline already passed returns Throttled before the first call' {
        Mock Invoke-GraphWithRetry { throw 'must not be called' } -ModuleName AuditLogCollection
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(-1) }
        $r.Throttled | Should -BeTrue; Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 0
        $r.Ok | Should -BeFalse; $r.NotBeforeUtc | Should -BeNullOrEmpty -Because 'nothing server-directed is outstanding, only the deadline'
    }
    It 'a not-before time inside the deadline is waited out before the first call; outside it returns Throttled' {
        Mock Invoke-GraphWithRetry { @{ ok = 1 } } -ModuleName AuditLogCollection
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(5); NotBeforeUtc = $script:now.AddSeconds(45) }
        $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(45)
        $r2 = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(60); NotBeforeUtc = $script:now.AddSeconds(900) }
        $r2.Throttled | Should -BeTrue; $r2.NotBeforeUtc | Should -Be $script:now.AddSeconds(900)
    }
    It 'backs off 2,4,8 seconds on 503 without Retry-After and gives up at MaxAttempts' {
        Mock Invoke-GraphWithRetry { throw (New-LoaAuditTestGraphError 503 0) } -ModuleName AuditLogCollection
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 4 }
        $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(2,4,8)
        Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 4 -Exactly
    }
    It 'returns Failed with the status at once on 403, never sleeps, and the error carries no URI' {
        Mock Invoke-GraphWithRetry { throw (New-LoaAuditTestGraphError 403 0) } -ModuleName AuditLogCollection
        $r = Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph/secret-ZZ'; Body = '{"x":"ZZ"}'; Deadline = $script:now.AddMinutes(2) }
        $r.Ok | Should -BeFalse; $r.Throttled | Should -BeFalse; $r.Status | Should -Be 403; $global:LoaAuditTestSleeps.Count | Should -Be 0; $r.Error | Should -Not -Match 'ZZ'
        Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 1 -Exactly
    }

    Context 'what the wrapper hands the helper' {
        It 'sends a body with its JSON content type and no body on a GET, passing the method and the URI through unchanged' {
            Install-ScriptedGraphMock @(@{ Response = @{ ok = 1 } })
            Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/q'; Body = '{"a":1}'; Deadline = $script:now.AddMinutes(2) } | Out-Null
            Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/r'; Deadline = $script:now.AddMinutes(2) } | Out-Null
            $seen = $global:LoaAuditTestCounter.seen
            $seen.Count | Should -Be 2
            $seen[0].Method | Should -Be 'POST'; $seen[0].Uri | Should -Be 'https://graph.example/q'; $seen[0].Body | Should -Be '{"a":1}'; $seen[0].ContentType | Should -Be 'application/json'; $seen[0].MaxRetries | Should -Be 0
            $seen[1].Method | Should -Be 'GET'; $seen[1].Uri | Should -Be 'https://graph.example/r'; $seen[1].Body | Should -BeNullOrEmpty; $seen[1].ContentType | Should -BeNullOrEmpty; $seen[1].MaxRetries | Should -Be 0
        }
    }

    Context 'through the real Invoke-GraphWithRetry' {
        It 'the helper makes one attempt per call and never sleeps, the wrapper reads the 429 it rethrows, and the body reaches Invoke-MgGraphRequest' {
            Mock Invoke-MgGraphRequest { $global:LoaAuditTestCounter.v++; if ($global:LoaAuditTestCounter.v -eq 1) { throw (New-LoaAuditTestGraphError 429 30) }; @{ ok = 1 } } -ModuleName Helpers
            Mock Start-Sleep {} -ModuleName Helpers
            Mock Write-Log {} -ModuleName Helpers
            Mock Write-Host {} -ModuleName Helpers
            $r = Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/q'; Body = '{"a":1}'; Deadline = $script:now.AddMinutes(2) }
            $r.Ok | Should -BeTrue; $r.Response.ok | Should -Be 1
            $global:LoaAuditTestCounter.v | Should -Be 2 -Because 'one SDK call per wrapper attempt'
            $global:LoaAuditTestSleeps | Should -Be @(30) -Because 'the wrapper waited the 429''s Retry-After itself'
            Should -Invoke Start-Sleep -ModuleName Helpers -Times 0 -Because 'with -MaxRetries 0 the helper rethrows at once instead of sleeping and retrying'
            Should -Invoke Invoke-MgGraphRequest -ModuleName Helpers -Times 2 -Exactly -ParameterFilter { $Method -eq 'POST' -and $Uri -eq 'https://graph.example/q' -and $Body -eq '{"a":1}' -and $ContentType -eq 'application/json' }
        }
    }

    Context 'Retry-After and the back-off' {
        It 'waits <Expected> s on a 429 whose Retry-After header reads <Header>' -ForEach @(
            @{ Header = '1'; Expected = 1 }, @{ Header = '30'; Expected = 30 }, @{ Header = '120'; Expected = 120 },
            @{ Header = 'soon'; Expected = 2 }, @{ Header = '0'; Expected = 2 }, @{ Header = '-5'; Expected = 2 }, @{ Header = '+5'; Expected = 2 }, @{ Header = '7.0'; Expected = 2 }, @{ Header = '2147483648'; Expected = 2 }
            # An HTTP-date (RFC 7231 IMF-fixdate) counts from the fake clock, which starts at 2026-10-18 12:00:00 UTC, a Sunday. A date after it
            # is waited as the whole seconds to it; a date at or before it, a wrong weekday and an ISO 8601 date back off.
            @{ Header = 'Sun, 18 Oct 2026 12:00:30 GMT'; Expected = 30 }, @{ Header = 'Sun, 18 Oct 2026 12:02:00 GMT'; Expected = 120 }
            @{ Header = 'Sun, 18 Oct 2026 12:00:00 GMT'; Expected = 2 }, @{ Header = 'Sun, 18 Oct 2026 11:59:30 GMT'; Expected = 2 }, @{ Header = 'Sat, 17 Oct 2026 12:00:30 GMT'; Expected = 2 }
            @{ Header = 'Mon, 18 Oct 2026 12:00:30 GMT'; Expected = 2 }, @{ Header = '2026-10-18T12:00:30Z'; Expected = 2 }
        ) {
            $global:LoaAuditTestCounter.header = $Header
            InModuleScope AuditLogCollection {
                Mock Invoke-GraphWithRetry {
                    $global:LoaAuditTestCounter.v++
                    if ($global:LoaAuditTestCounter.v -eq 1) {
                        $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]429)
                        [void]$response.Headers.TryAddWithoutValidation('X-Unrelated-Number', '99')
                        [void]$response.Headers.TryAddWithoutValidation('Retry-After', [string]$global:LoaAuditTestCounter.header)
                        throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('HTTP 429 (test)', $response)
                    }
                    @{ ok = 1 }
                }
            }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeTrue
            $global:LoaAuditTestSleeps | Should -Be @($Expected) -Because 'a usable Retry-After is waited as given, even when shorter than the back-off; anything else falls back to the back-off'
        }
        It 'defaults to six attempts and backs off 2, 4, 8, 16 and 32 seconds' {
            Install-ScriptedGraphMock @(@{ Status = 503; RetryAfter = 0 })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue
            $global:LoaAuditTestCounter.v | Should -Be 6
            $global:LoaAuditTestSleeps | Should -Be @(2, 4, 8, 16, 32)
        }
        It 'makes exactly one attempt with MaxAttempts 1 and never sleeps' {
            Install-ScriptedGraphMock @(@{ Status = 503; RetryAfter = 0 })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 1 }
            $r.Throttled | Should -BeTrue; $global:LoaAuditTestCounter.v | Should -Be 1; $global:LoaAuditTestSleeps.Count | Should -Be 0
        }
        It 'gives up at MaxAttempts without a further wait and reports when another attempt could be made' {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 5 })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 2 }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $r.Status | Should -Be 429
            $global:LoaAuditTestCounter.v | Should -Be 2; $global:LoaAuditTestSleeps | Should -Be @(5)
            $r.NotBeforeUtc | Should -Be $script:now.AddSeconds(10) -Because 'the second 429 came 5 s into the run and asked for 5 s more'
        }
        It 'measures a retry wait from the clock after the failed attempt, not from the clock before it' {
            # The call itself takes 20 s of the fake clock and then fails with a 429 whose Retry-After asks for 30 s.
            InModuleScope AuditLogCollection {
                Mock Invoke-GraphWithRetry {
                    $global:LoaAuditTestCounter.v++
                    if ($global:LoaAuditTestCounter.v -eq 1) {
                        $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds(20)
                        throw (New-LoaAuditTestGraphError 429 30)
                    }
                    @{ ok = 1 }
                }
            }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeTrue
            $global:LoaAuditTestSleeps | Should -Be @(30) -Because 'the 429 arrived 20 s into the call and asked for 30 s from then; counted from the clock before the call, only 10 s would be waited'
            $global:LoaAuditTestClock.T | Should -Be $script:now.AddSeconds(50) -Because '20 s of call plus the 30 s wait'
            # The same time base is what the wrapper reports when it cannot wait: the next attempt is allowed 30 s after the failure.
            $global:LoaAuditTestCounter.v = 0; $global:LoaAuditTestClock.T = $script:now; $global:LoaAuditTestSleeps.Clear()
            $limited = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 1 }
            $limited.Throttled | Should -BeTrue
            $limited.NotBeforeUtc | Should -Be $script:now.AddSeconds(50) -Because 'the failure happened at +20 s and the 429 asked for 30 s more'
        }
        It 'rounds the wait for an HTTP-date UP to whole seconds, so the request never starts before the date: a clock 0.8 s into the second waits 30 s for a date 29.2 s away' {
            Install-RetryAfterMock 'Sun, 18 Oct 2026 12:00:30 GMT'
            $global:LoaAuditTestClock.T = $script:now.AddSeconds(0.8)
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeTrue
            $global:LoaAuditTestSleeps | Should -Be @(30) -Because 'the date is 29.2 s away and a wait rounded down would end 0.2 s before it'
            $global:LoaAuditTestClock.T | Should -BeGreaterOrEqual $script:now.AddSeconds(30)
        }
        It 'counts an HTTP-date from the clock after the failed attempt, like a number of seconds: a call that takes 20 s and a date 50 s after its start waits 30 s' {
            Install-RetryAfterMock 'Sun, 18 Oct 2026 12:00:50 GMT' 20
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeTrue
            $global:LoaAuditTestSleeps | Should -Be @(30) -Because 'the answer came 20 s into the call and the date lies 30 s after that; counted from the clock before the call, 50 s would be waited'
            $global:LoaAuditTestClock.T | Should -Be $script:now.AddSeconds(50) -Because 'the second request starts at the date itself, not 20 s after it'
            # The same time base is what the wrapper reports when it cannot wait: the date is the earliest time for another attempt.
            $global:LoaAuditTestCounter.v = 0; $global:LoaAuditTestClock.T = $script:now; $global:LoaAuditTestSleeps.Clear()
            $limited = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 1 }
            $limited.Throttled | Should -BeTrue
            $limited.NotBeforeUtc | Should -Be $script:now.AddSeconds(50) -Because 'the date itself is the earliest time for another attempt'
        }
        It 'hands back an HTTP-date it cannot wait for inside the deadline, without sleeping: the date is the not-before time' {
            Install-RetryAfterMock 'Sun, 18 Oct 2026 12:10:00 GMT'
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(90) }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $r.Status | Should -Be 429
            $r.NotBeforeUtc | Should -Be $script:now.AddSeconds(600)
            $global:LoaAuditTestSleeps.Count | Should -Be 0; $global:LoaAuditTestCounter.v | Should -Be 1
        }
        It 'reads an HTTP-date the same under <Culture>: it waits 30 s' -ForEach @(
            @{ Culture = 'de-DE'; Format = 'ddd'; English = 'Sun' }, @{ Culture = 'th-TH'; Format = 'yyyy'; English = '2026' }, @{ Culture = 'tr-TR'; Format = 'MMM'; English = 'Oct' }
        ) {
            Install-RetryAfterMock 'Sun, 18 Oct 2026 12:00:30 GMT'
            $originalCulture = [cultureinfo]::CurrentCulture
            try {
                [cultureinfo]::CurrentCulture = [cultureinfo]::new($Culture)
                $localSpelling = $script:now.ToString($Format, [cultureinfo]::CurrentCulture)
                $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            }
            finally {
                [cultureinfo]::CurrentCulture = $originalCulture
            }
            $localSpelling | Should -Not -Be $English -Because "under $Culture a culture-bound parse of the header reads it differently, so this test can fail"
            $r.Ok | Should -BeTrue
            $global:LoaAuditTestSleeps | Should -Be @(30)
        }
        It 'reads a date in an obsolete form too, because the HTTP stack hands every date it can parse over as IMF-fixdate (platform behaviour, measured 2026-10-19): <Header> waits 30 s' -ForEach @(
            @{ Header = 'Sunday, 18-Oct-26 12:00:30 GMT' }, @{ Header = 'Sun Oct 18 12:00:30 2026' }, @{ Header = 'Sun, 18 Oct 2026 13:00:30 +0100' }
        ) {
            Install-RetryAfterMock $Header
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeTrue
            $global:LoaAuditTestSleeps | Should -Be @(30) -Because 'the response headers enumerate such a date as the IMF-fixdate of the same instant, which is the one form this function parses'
        }
    }

    Context 'the deadline and the not-before time' {
        It 'takes a wait that leaves exactly one whole second of the deadline' {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 30 }, @{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(31) }
            $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(30)
            $global:LoaAuditTestCounter.v | Should -Be 2 -Because 'one whole second is left after the wait, so the second request may start'
        }
        It 'refuses a wait that leaves less than one whole second of the deadline, without sleeping' {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 30 }, @{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(30.9) }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $r.NotBeforeUtc | Should -Be $script:now.AddSeconds(30)
            $global:LoaAuditTestSleeps.Count | Should -Be 0 -Because 'a wait that would leave under a second is a wait for nothing'
            $global:LoaAuditTestCounter.v | Should -Be 1
        }
        It 'does not start a request after a sleep that overran the deadline: the clock is read again after waiting' {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 30 }, @{ Response = @{ ok = 1 } })
            $overrunningSleep = { param($s) $global:LoaAuditTestSleeps.Add([int]$s); $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds($s + 100) }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(60) } $overrunningSleep
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue
            $global:LoaAuditTestCounter.v | Should -Be 1 -Because 'the second attempt would start 70 s past the deadline'
        }
        It 'does not wait for a not-before time that is <Case>' -ForEach @(
            @{ Case = 'unset'; Offset = $null }, @{ Case = 'five seconds past'; Offset = -5 }, @{ Case = 'exactly now'; Offset = 0 }
        ) {
            Mock Invoke-GraphWithRetry { @{ ok = 1 } } -ModuleName AuditLogCollection
            $arguments = @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2); NotBeforeUtc = $null }
            if ($null -ne $Offset) { $arguments.NotBeforeUtc = $script:now.AddSeconds($Offset) }
            $r = Invoke-AuditRequest $arguments
            $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps.Count | Should -Be 0
        }
        It 'rounds a fractional wait UP to whole seconds, so the request never starts before the not-before time' {
            Mock Invoke-GraphWithRetry { @{ ok = 1 } } -ModuleName AuditLogCollection
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(5); NotBeforeUtc = $script:now.AddSeconds(44.3) }
            $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(45)
            $global:LoaAuditTestClock.T | Should -BeGreaterOrEqual $script:now.AddSeconds(44.3)
        }
        It 'does not report a not-before time that has already passed' {
            Mock Invoke-GraphWithRetry { throw 'must not be called' } -ModuleName AuditLogCollection
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(-1); NotBeforeUtc = $script:now.AddSeconds(-30) }
            $r.Throttled | Should -BeTrue; $r.NotBeforeUtc | Should -BeNullOrEmpty
        }
        It 'carries a not-before time it could not wait for, also when the deadline is already past' {
            Mock Invoke-GraphWithRetry { throw 'must not be called' } -ModuleName AuditLogCollection
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(-1); NotBeforeUtc = $script:now.AddSeconds(30) }
            $r.Throttled | Should -BeTrue; $r.NotBeforeUtc | Should -Be $script:now.AddSeconds(30)
            Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 0
        }
        It 'reads a Deadline and a NotBeforeUtc given as local time as the same instants' {
            Install-ScriptedGraphMock @(@{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2).ToLocalTime(); NotBeforeUtc = $script:now.AddSeconds(45).ToLocalTime() }
            $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(45) -Because 'a not-before time read as another instant would be waited as another number of seconds'
            $global:LoaAuditTestCounter.v | Should -Be 1
            # A deadline 40 s away cannot take a 45 s wait: the same kind of input, the wait refused, the not-before time handed back as the same instant.
            $global:LoaAuditTestCounter.v = 0; $global:LoaAuditTestClock.T = $script:now; $global:LoaAuditTestSleeps.Clear()
            $refused = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(40).ToLocalTime(); NotBeforeUtc = $script:now.AddSeconds(45).ToLocalTime() }
            $refused.Ok | Should -BeFalse; $refused.Throttled | Should -BeTrue; $refused.NotBeforeUtc | Should -Be $script:now.AddSeconds(45)
            $global:LoaAuditTestSleeps.Count | Should -Be 0; $global:LoaAuditTestCounter.v | Should -Be 0
        }
    }

    Context 'the outcome object and the Error text' {
        It 'returns the same six keys with the same types on <Path>' -ForEach @(
            @{ Path = 'a success'; Steps = @(@{ Response = @{ ok = 1 } }); Deadline = 120; Attempts = 6; Ok = $true; Throttled = $false; Status = 200 }
            @{ Path = 'a non-retryable failure'; Steps = @(@{ Status = 403; RetryAfter = 0 }); Deadline = 120; Attempts = 6; Ok = $false; Throttled = $false; Status = 403 }
            @{ Path = 'a wait past the deadline'; Steps = @(@{ Status = 429; RetryAfter = 600 }); Deadline = 90; Attempts = 6; Ok = $false; Throttled = $true; Status = 429 }
            @{ Path = 'exhausted attempts'; Steps = @(@{ Status = 503; RetryAfter = 0 }); Deadline = 600; Attempts = 2; Ok = $false; Throttled = $true; Status = 503 }
            @{ Path = 'a deadline already past'; Steps = @(@{ Response = @{ ok = 1 } }); Deadline = -1; Attempts = 6; Ok = $false; Throttled = $true; Status = 0 }
        ) {
            Install-ScriptedGraphMock $Steps
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds($Deadline); MaxAttempts = $Attempts }
            @($r.Keys | Sort-Object) | Should -Be @('Error', 'NotBeforeUtc', 'Ok', 'Response', 'Status', 'Throttled')
            $r.Ok | Should -BeOfType [bool]; $r.Throttled | Should -BeOfType [bool]; $r.Status | Should -BeOfType [int]; $r.Error | Should -BeOfType [string]
            $r.Ok | Should -Be $Ok; $r.Throttled | Should -Be $Throttled; $r.Status | Should -Be $Status
            if ($Ok) { $r.Response.ok | Should -Be 1; $r.Error | Should -BeExactly ''; $r.NotBeforeUtc | Should -BeNullOrEmpty }
            else { $r.Response | Should -BeNullOrEmpty }
            if (-not $Throttled -and -not $Ok) { $r.NotBeforeUtc | Should -BeNullOrEmpty }
        }
        It 'treats <Status> as <Kind>' -ForEach @(
            @{ Status = 400; Kind = 'Failed' }, @{ Status = 401; Kind = 'Failed' }, @{ Status = 403; Kind = 'Failed' }, @{ Status = 404; Kind = 'Failed' }, @{ Status = 451; Kind = 'Failed' },
            @{ Status = 429; Kind = 'Throttled' }, @{ Status = 500; Kind = 'Throttled' }, @{ Status = 502; Kind = 'Throttled' }, @{ Status = 503; Kind = 'Throttled' }, @{ Status = 504; Kind = 'Throttled' }, @{ Status = 511; Kind = 'Throttled' }
        ) {
            Install-ScriptedGraphMock @(@{ Status = $Status; RetryAfter = 0 })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 2 }
            $r.Ok | Should -BeFalse; $r.Status | Should -Be $Status
            if ($Kind -eq 'Failed') { $r.Throttled | Should -BeFalse; $global:LoaAuditTestCounter.v | Should -Be 1; $global:LoaAuditTestSleeps.Count | Should -Be 0 }
            else { $r.Throttled | Should -BeTrue; $global:LoaAuditTestCounter.v | Should -Be 2; $global:LoaAuditTestSleeps | Should -Be @(2) }
            $r.Error | Should -BeExactly "HttpResponseException, status $Status"
        }
        It 'treats the exact edges of the 5xx range as written: <Status> is <Kind>' -ForEach @(
            @{ Status = 499; Kind = 'Failed' }, @{ Status = 599; Kind = 'Throttled' }, @{ Status = 600; Kind = 'Failed' }
        ) {
            $global:LoaAuditTestCounter.status = $Status
            InModuleScope AuditLogCollection {
                Mock Invoke-GraphWithRetry {
                    $global:LoaAuditTestCounter.v++
                    # 499, 599 and 600 are not members of HttpStatusCode and PowerShell rejects a plain cast to an undefined member, so
                    # the shared error factory cannot build them; Enum.ToObject can.
                    $response = [System.Net.Http.HttpResponseMessage]::new([System.Enum]::ToObject([System.Net.HttpStatusCode], [int]$global:LoaAuditTestCounter.status))
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('HTTP error (test)', $response)
                }
            }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 2 }
            $r.Ok | Should -BeFalse; $r.Status | Should -Be $Status
            if ($Kind -eq 'Failed') { $r.Throttled | Should -BeFalse; $global:LoaAuditTestCounter.v | Should -Be 1 }
            else { $r.Throttled | Should -BeTrue; $global:LoaAuditTestCounter.v | Should -Be 2 }
        }
        It 'puts only the exception type name and the status into Error, never the message, the URI, the body or the response text: <Case>' -ForEach @(
            @{ Case = 'a Failed 400'; Status = 400; Expected = 'HttpResponseException, status 400' }
            @{ Case = 'a Throttled 503'; Status = 503; Expected = 'HttpResponseException, status 503' }
            @{ Case = 'an exception without a response'; Status = 0; Expected = 'InvalidOperationException, status 0' }
        ) {
            $global:LoaAuditTestCounter.status = $Status
            InModuleScope AuditLogCollection {
                Mock Invoke-GraphWithRetry {
                    $statusToThrow = [int]$global:LoaAuditTestCounter.status
                    $message = 'Response status code does not indicate success for https://graph.example/secret-ZZ with body {"x":"ZZ"} and response text ZZ-detail'
                    if ($statusToThrow -eq 0) { throw [System.InvalidOperationException]::new($message) }
                    $response = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]$statusToThrow)
                    $response.Content = [System.Net.Http.StringContent]::new('{"error":{"message":"ZZ-response-text"}}')
                    throw [Microsoft.PowerShell.Commands.HttpResponseException]::new($message, $response)
                }
            }
            $r = Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/secret-ZZ'; Body = '{"x":"ZZ"}'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 2 }
            $r.Ok | Should -BeFalse
            $r.Error | Should -BeExactly $Expected
            $r.Error | Should -Not -Match 'ZZ'
            $r.Error | Should -Not -Match 'graph\.example'
        }
        It 'retries an exception that carries no response as status 0, and the Error names its type' {
            InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; throw [System.TimeoutException]::new('the operation timed out') } }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 3 }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeTrue; $r.Status | Should -Be 0
            $global:LoaAuditTestCounter.v | Should -Be 3; $global:LoaAuditTestSleeps | Should -Be @(2, 4)
            $r.Error | Should -BeExactly 'TimeoutException, status 0'
        }
        It 'writes nothing to any stream beyond its outcome, on a success after a retry, a failure and a throttle' {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 5 }, @{ Response = @{ ok = 1 } })
            $emitted = @(Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/secret-ZZ'; Body = '{"x":"ZZ"}'; Deadline = $script:now.AddMinutes(2) } *>&1)
            $emitted.Count | Should -Be 1; $emitted[0].Ok | Should -BeTrue
            Install-ScriptedGraphMock @(@{ Status = 403; RetryAfter = 0 })
            $emitted = @(Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/secret-ZZ'; Body = '{"x":"ZZ"}'; Deadline = $script:now.AddMinutes(2) } *>&1)
            $emitted.Count | Should -Be 1; $emitted[0].Status | Should -Be 403
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 900 })
            $emitted = @(Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/secret-ZZ'; Body = '{"x":"ZZ"}'; Deadline = $script:now.AddMinutes(2) } *>&1)
            $emitted.Count | Should -Be 1; $emitted[0].Throttled | Should -BeTrue
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Revision 8d, behaviour: the lane never reads or changes the Graph SDK request context
# ---------------------------------------------------------------------------------------------------------------------
# Why (Microsoft.Graph.Authentication 2.36.1, SDK source read 2026-10-19): Set-MgRequestContext sets the SDK's cached HTTP client to null, and
# the next call rebuilds it from the SDK's session environment; an Invoke-MgGraphRequest call with an absolute URI replaces that environment
# with one that has no sign-in authority and does not restore it, so the rebuild fails with a UriFormatException. On the first probe run every
# Graph call after the first accepted search failed that way. The lane therefore leaves the context alone, and the SDK keeps its own retries
# and timeout inside one call: the deadline limits when a request STARTS (revision 8d).
#
# Both cmdlets are mocked in MODULE scope here, so a call from the module counts against the mock and fails the assertion below. The
# control It proves the mocks see a call made from the module's scope, so a zero cannot come from a mock installed in the wrong place. Every
# test also asserts its OUTCOMES (what the second request returned, what failed, what stayed unread), so none can pass because nothing ran.

Describe 'The lane never touches the Graph SDK request context (revision 8d)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
        Mock Get-MgRequestContext {} -ModuleName AuditLogCollection
        Mock Set-MgRequestContext {} -ModuleName AuditLogCollection
    }

    It 'control: both mocks count a call made from inside the module, so a zero in the tests below is a real zero' {
        InModuleScope AuditLogCollection { Get-MgRequestContext | Out-Null; Set-MgRequestContext -MaxRetry 0 | Out-Null }
        Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 1 -Exactly
        Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 1 -Exactly
    }

    Context 'the request wrapper' {
        It 'answers two consecutive successful requests, a POST and then a GET, and neither reads nor changes the context' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' }, @{ Response = @{ ok = 1 } })
            $first = Invoke-AuditRequest @{ Method = 'POST'; Uri = 'https://graph.example/q'; Body = '{"a":1}'; Deadline = $script:now.AddMinutes(2) }
            $second = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q/query-1'; Deadline = $script:now.AddMinutes(2) }
            $first.Ok | Should -BeTrue; $first.Response.id | Should -Be 'query-1'
            $second.Ok | Should -BeTrue; $second.Response.ok | Should -Be 1
            $global:LoaAuditTestCounter.v | Should -Be 2 -Because 'one helper call per request'
            Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
        }
        It 'a request that fails for good does not disturb the next one: the 404 is a Failed outcome with no response, the following request succeeds, and the context is untouched' {
            Install-ScriptedGraphMock @(@{ Status = 404; RetryAfter = 0 }, @{ Response = @{ ok = 2 } })
            $failed = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/missing'; Deadline = $script:now.AddMinutes(2) }
            $next = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q'; Deadline = $script:now.AddMinutes(2) }
            $failed.Ok | Should -BeOfType [bool]; $failed.Throttled | Should -BeOfType [bool] -Because 'a flag that is missing would also pass -BeFalse'
            $failed.Ok | Should -BeFalse; $failed.Throttled | Should -BeFalse; $failed.Status | Should -Be 404; $failed.Response | Should -BeNullOrEmpty
            $failed.Error | Should -BeExactly 'HttpResponseException, status 404' -Because 'a failure is named, never read as an empty answer'
            $next.Ok | Should -BeTrue; $next.Response.ok | Should -Be 2
            $global:LoaAuditTestCounter.v | Should -Be 2; $global:LoaAuditTestSleeps.Count | Should -Be 0 -Because 'a 404 is not retried'
            Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
        }
        It 'a retryable failure retried to success leaves the context alone: <Case>' -ForEach @(
            @{ Case = 'a 503 backed off 2 s'; Step = @{ Status = 503; RetryAfter = 0 }; Waits = @(2) }
            @{ Case = 'a 429 whose Retry-After asks for 30 s'; Step = @{ Status = 429; RetryAfter = 30 }; Waits = @(30) }
        ) {
            Install-ScriptedGraphMock @($Step, @{ Response = @{ ok = 3 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q'; Deadline = $script:now.AddMinutes(10) }
            $r.Ok | Should -BeTrue; $r.Throttled | Should -BeFalse; $r.Response.ok | Should -Be 3
            $global:LoaAuditTestCounter.v | Should -Be 2 -Because 'the failed attempt and the one that succeeded'
            $global:LoaAuditTestSleeps | Should -Be $Waits
            Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
        }
    }

    Context 'a short Start-AuditLogQueries and Complete-AuditLogQueries run' {
        BeforeEach {
            Initialize-DrainTest
            $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
        }
        AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

        It 'submits, polls and pages through the fake router without reading or changing the context, and the search it cannot read stays unread' {
            # D7 is three searches, accepted as posted-1 (powerapps), posted-2 (flow) and posted-3 (copilot). The powerapps search holds one launch,
            # the flow search cannot be polled (a 404, failed for good) and the copilot search succeeds with no record.
            foreach ($searchId in 'posted-1', 'posted-3') { $script:fake.Queries[$searchId] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
            $script:fake.Queries['posted-2'] = @(@{ HttpStatus = 404 })
            $script:fake.Records['posted-1'] = @(@{ value = @((New-AuditRecord 'launch-1' 'LaunchPowerApp' 'u@x' $script:now.AddDays(-2) @{ AppName = 'A' })) })
            $handle = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance
            $result = Complete-AuditLogQueries -Handle $handle -SkippedWarnings $script:warn
            # The run really ran: three searches accepted, each polled once, the two readable ones paged.
            $handle.Submitted | Should -BeTrue; @($handle.Slices | ForEach-Object QueryId) | Should -Be @('posted-1', 'posted-2', 'posted-3')
            $script:fake.PostCalls | Should -Be 3
            foreach ($searchId in 'posted-1', 'posted-2', 'posted-3') { $script:fake.PollCounts[$searchId] | Should -Be 1 -Because "$searchId is polled once" }
            $script:fake.PageRequests | Should -Be 2
            # What it read is right, and what it could not read is not a measured zero.
            $result.Families.powerapps.Loaded | Should -BeTrue; $result.Families.powerapps.Complete | Should -BeTrue
            $result.AuditLogProfile['u@x'].AppLaunches | Should -Be 1
            foreach ($flag in $result.Families.flow.Loaded, $result.Families.flow.Complete, $result.Families.flow.PipelineObserved, $result.Families.copilot.Complete, $result.Families.copilot.PipelineObserved, $result.AuditLogComplete) {
                $flag | Should -BeOfType [bool] -Because 'a flag that is missing would also pass -BeFalse'
            }
            $result.Families.flow.Loaded | Should -BeFalse; $result.Families.flow.Complete | Should -BeFalse; $result.Families.flow.PipelineObserved | Should -BeFalse
            $result.Families.copilot.Complete | Should -BeTrue; $result.Families.copilot.PipelineObserved | Should -BeFalse -Because 'a search that returned nothing does not show that the log records anything'
            $result.AuditLogComplete | Should -BeFalse
            @($script:warn | Where-Object { $_ -match '^Audit log - the flow searches were not read completely: 0 of 1 slice\(s\) fully read' }).Count | Should -Be 1
            Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Exactly
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Revision 8d, the error records the call writes: the Graph SDK's extra record stays off the console and is counted
# ---------------------------------------------------------------------------------------------------------------------
# Microsoft.Graph.Authentication 2.36.1, InvokeMgGraphRequest.cs: a request that fails with an HTTP status throws it to the caller and writes no
# extra record; a failure BEFORE the request is sent (the first probe run's UriFormatException) is caught by ProcessRecordAsync's outer catch and
# ProcessRecord then WRITES one non-terminating error record ("The pipeline has been stopped.", about lines 1094-1110) while the real error still
# reaches the caller's catch. The first probe run showed one such console line per failed call. The SDK cannot be driven offline (without a sign-in it fails before its
# asynchronous part), so these tests MODEL it: a mocked Invoke-MgGraphRequest, beneath the REAL Invoke-GraphWithRetry so that the helper's own
# try / rethrow path is exercised, writes a PipelineStoppedException record and then throws, returns, or both. The probe's error-handling check
# (Test-AuditLogErrorHandling) is what shows the real thing, live. Every case asserts what it measures: the outcome, how often the mock ran, the
# module's counter, and the streams 2 to 6 of the wrapper call (captured with *>&1: only the outcome may come out).

Describe 'The lane keeps the error records the Graph SDK writes off the console and counts them (revision 8d)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
        Mock Start-Sleep {} -ModuleName Helpers
        Mock Write-Log {} -ModuleName Helpers
        Mock Write-Host {} -ModuleName Helpers
    }

    Context 'a call that wrote a record and then threw is judged by what it threw' {
        It '(i) a record, then a <Status> thrown: a Failed outcome with that status, no wait, one call, the record counted once and shown nowhere' -ForEach @(
            @{ Status = 404 }, @{ Status = 403 }, @{ Status = 400 }
        ) {
            Install-SdkRecordMock @(@{ Record = $true; Status = $Status; RetryAfter = 0 })
            $before = Get-HiddenRecordCount
            $emitted = @(Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q/missing'; Deadline = $script:now.AddMinutes(2) } *>&1)
            $emitted.Count | Should -Be 1 -Because 'streams 2 to 6 of the call hold nothing: only the outcome comes out'
            $outcome = $emitted[0]
            $outcome | Should -BeOfType ([hashtable])
            $outcome.Ok | Should -BeOfType ([bool]); $outcome.Ok | Should -BeFalse
            $outcome.Throttled | Should -BeOfType ([bool]); $outcome.Throttled | Should -BeFalse
            $outcome.Status | Should -Be $Status
            $outcome.Error | Should -BeExactly "HttpResponseException, status $Status" -Because 'what was thrown is judged as before: its exception type and its HTTP status'
            $global:LoaAuditTestSleeps.Count | Should -Be 0
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 1 -Because 'the mock ran once, so the case is not vacuous'
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 1
        }
        It '(i) control: the same 404 thrown WITHOUT a record is the same outcome and leaves the counter alone, so the counter counts records and not failures' {
            Install-SdkRecordMock @(@{ Status = 404; RetryAfter = 0 })
            $before = Get-HiddenRecordCount
            $emitted = @(Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q/missing'; Deadline = $script:now.AddMinutes(2) } *>&1)
            $emitted.Count | Should -Be 1
            $emitted[0].Status | Should -Be 404; $emitted[0].Error | Should -BeExactly 'HttpResponseException, status 404'
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 1
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 0
        }
        It '(i) a record, then an exception with no HTTP status thrown: judged by that exception (its type, status 0, retryable), not by the record''s type' {
            Install-SdkRecordMock @(@{ Record = $true; Throw = [System.TimeoutException]::new('the operation timed out') })
            $before = Get-HiddenRecordCount
            $emitted = @(InModuleScope AuditLogCollection { Invoke-AuditLogGraphAttempt -Method GET -Uri 'https://graph.example/q' } *>&1)
            $emitted.Count | Should -Be 1
            $attempt = $emitted[0]
            $attempt.Succeeded | Should -BeOfType ([bool]); $attempt.Succeeded | Should -BeFalse
            $attempt.Status | Should -Be 0; $attempt.ErrorName | Should -BeExactly 'TimeoutException'
            $attempt.Retryable | Should -BeOfType ([bool]); $attempt.Retryable | Should -BeTrue
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 1
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 1
        }
    }

    Context 'a call that wrote a record and did not throw has failed' {
        It '(ii) <Case>: a failed attempt without a status, named by the record''s type, retryable, never a success and never a response' -ForEach @(
            @{ Case = 'the call returns nothing'; Step = @{ Record = $true } }
            @{ Case = 'the call also returns a response'; Step = @{ Record = $true; Response = @{ id = 'late' } } }
        ) {
            Install-SdkRecordMock @($Step)
            $before = Get-HiddenRecordCount
            $emitted = @(InModuleScope AuditLogCollection { Invoke-AuditLogGraphAttempt -Method GET -Uri 'https://graph.example/q' } *>&1)
            $emitted.Count | Should -Be 1 -Because 'the record is not shown'
            $attempt = $emitted[0]
            $attempt.Succeeded | Should -BeOfType ([bool]); $attempt.Succeeded | Should -BeFalse
            $attempt.Status | Should -Be 0
            $attempt.ErrorName | Should -BeExactly 'PipelineStoppedException'
            $attempt.Retryable | Should -BeOfType ([bool]); $attempt.Retryable | Should -BeTrue
            $attempt.Response | Should -BeNullOrEmpty -Because 'a failed attempt carries no response, even when the call returned one'
            $attempt.FailedResponse | Should -BeNullOrEmpty
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 1
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 1
        }
        It '(ii) through the wrapper the status rule applies: status 0 is retried with the back-off to the attempt limit, one record counted per attempt, and the outcome is Throttled with the record''s type' {
            Install-SdkRecordMock @(@{ Record = $true })
            $before = Get-HiddenRecordCount
            $emitted = @(Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q'; Deadline = $script:now.AddMinutes(10) } *>&1)
            $emitted.Count | Should -Be 1
            $outcome = $emitted[0]
            $outcome.Ok | Should -BeOfType ([bool]); $outcome.Ok | Should -BeFalse
            $outcome.Throttled | Should -BeOfType ([bool]); $outcome.Throttled | Should -BeTrue
            $outcome.Status | Should -Be 0; $outcome.Error | Should -BeExactly 'PipelineStoppedException, status 0'
            $outcome.Response | Should -BeNullOrEmpty
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 6 -Because 'six attempts by default'
            $global:LoaAuditTestSleeps | Should -Be @(2, 4, 8, 16, 32)
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 6
        }
    }

    Context 'a call that wrote nothing is as it always was' {
        It '(iii) a success returns the very object the call returned (a hashtable is not enumerated), and the counter does not move' {
            $response = @{ id = 'q1'; status = 'notStarted' }
            Install-SdkRecordMock @(@{ Response = $response })
            $before = Get-HiddenRecordCount
            $emitted = @(Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q'; Deadline = $script:now.AddMinutes(2) } *>&1)
            $emitted.Count | Should -Be 1
            $outcome = $emitted[0]
            $outcome.Ok | Should -BeOfType ([bool]); $outcome.Ok | Should -BeTrue
            $outcome.Status | Should -Be 200
            [object]::ReferenceEquals($outcome.Response, $response) | Should -BeTrue -Because 'the response passes through the capture unchanged'
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 1
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 0
        }
        It '(iii) none, one or many outputs of the call read as they do from a plain assignment: <Case>' -ForEach @(
            @{ Case = 'nothing'; Step = @{}; Kind = 'none' }
            @{ Case = 'one value'; Step = @{ Response = 'only' }; Kind = 'one' }
            @{ Case = 'two values'; Step = @{ Response = @('a', 'b') }; Kind = 'many' }
        ) {
            Install-SdkRecordMock @($Step)
            $attempt = InModuleScope AuditLogCollection { Invoke-AuditLogGraphAttempt -Method GET -Uri 'https://graph.example/q' }
            $attempt.Succeeded | Should -BeOfType ([bool]); $attempt.Succeeded | Should -BeTrue
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 1
            switch ($Kind) {
                'none' { $attempt.Response | Should -BeNullOrEmpty }
                'one' { $attempt.Response | Should -BeExactly 'only' }
                'many' { ($attempt.Response -is [object[]]) | Should -BeTrue; @($attempt.Response) | Should -Be @('a', 'b') }
            }
        }
    }

    Context 'the Retry-After survives a record' {
        It '(iv) a 429 with a Retry-After that also wrote a record is retried after exactly the wait it asked for, and the retry succeeds' {
            Install-SdkRecordMock @(@{ Record = $true; Status = 429; RetryAfter = 30 }, @{ Response = @{ ok = 4 } })
            $before = Get-HiddenRecordCount
            $emitted = @(Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q'; Deadline = $script:now.AddMinutes(10) } *>&1)
            $emitted.Count | Should -Be 1
            $outcome = $emitted[0]
            $outcome.Ok | Should -BeOfType ([bool]); $outcome.Ok | Should -BeTrue
            $outcome.Response.ok | Should -Be 4
            $global:LoaAuditTestSleeps | Should -Be @(30) -Because 'the Retry-After header was read from the thrown error and honoured; the record changed nothing'
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 2
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 1
        }
        It '(iv) the same 429 that keeps failing waits its Retry-After each time to the attempt limit, one record counted per attempt' {
            Install-SdkRecordMock @(@{ Record = $true; Status = 429; RetryAfter = 30 })
            $before = Get-HiddenRecordCount
            $emitted = @(Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/q'; Deadline = $script:now.AddMinutes(10); MaxAttempts = 3 } *>&1)
            $emitted.Count | Should -Be 1
            $outcome = $emitted[0]
            $outcome.Ok | Should -BeFalse; $outcome.Throttled | Should -BeTrue; $outcome.Status | Should -Be 429
            $global:LoaAuditTestSleeps | Should -Be @(30, 30)
            $global:LoaAuditTestCounter.sdkCalls | Should -Be 3
            $delta = (Get-HiddenRecordCount) - $before
            $delta | Should -Be 3
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Revision 8d, the probe's live check: Test-AuditLogErrorHandling
# ---------------------------------------------------------------------------------------------------------------------
# One GET of the audit-log searches collection plus a fresh GUID, through the request wrapper, with a deadline of 60 seconds of its own. The same
# model of the SDK as above (the mocked Invoke-MgGraphRequest beneath the real Invoke-GraphWithRetry) answers it; the fake clock and the advancing
# sleep are passed in, so the waits the wrapper starts are counted without waiting.

Describe 'Test-AuditLogErrorHandling (revision 8d)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
        Mock Start-Sleep {} -ModuleName Helpers
        Mock Write-Log {} -ModuleName Helpers
        Mock Write-Host {} -ModuleName Helpers
        Mock Write-Log {} -ModuleName AuditLogCollection
        Mock Write-Host {} -ModuleName AuditLogCollection
    }

    It 'answers <Verdict> for <Case>: status <Status>, <Waits> wait(s), <Hidden> hidden record(s), after <Calls> call(s)' -ForEach @(
        @{ Case = 'a record and a 404'; Steps = @(@{ Record = $true; Status = 404; RetryAfter = 0 }); Verdict = 'not-found'; Status = 404; Ok = $false; Waits = 0; Hidden = 1; Calls = 1 }
        @{ Case = 'a 404 without a record'; Steps = @(@{ Status = 404; RetryAfter = 0 }); Verdict = 'not-found'; Status = 404; Ok = $false; Waits = 0; Hidden = 0; Calls = 1 }
        @{ Case = 'a record and a 403'; Steps = @(@{ Record = $true; Status = 403; RetryAfter = 0 }); Verdict = 'refused'; Status = 403; Ok = $false; Waits = 0; Hidden = 1; Calls = 1 }
        @{ Case = 'a 400'; Steps = @(@{ Status = 400; RetryAfter = 0 }); Verdict = 'other-status'; Status = 400; Ok = $false; Waits = 0; Hidden = 0; Calls = 1 }
        @{ Case = 'a 503 that outlasts the check''s 60 s'; Steps = @(@{ Status = 503; RetryAfter = 0 }); Verdict = 'other-status'; Status = 503; Ok = $false; Waits = 4; Hidden = 0; Calls = 5 }
        @{ Case = 'a 429 whose Retry-After would cross the 60 s'; Steps = @(@{ Status = 429; RetryAfter = 900 }); Verdict = 'other-status'; Status = 429; Ok = $false; Waits = 0; Hidden = 0; Calls = 1 }
        @{ Case = 'a failure with no HTTP status'; Steps = @(@{ Throw = [System.TimeoutException]::new('the operation timed out') }); Verdict = 'no-status'; Status = 0; Ok = $false; Waits = 4; Hidden = 0; Calls = 5 }
        @{ Case = 'a record and nothing thrown'; Steps = @(@{ Record = $true }); Verdict = 'no-status'; Status = 0; Ok = $false; Waits = 4; Hidden = 5; Calls = 5 }
        @{ Case = 'a success'; Steps = @(@{ Response = @{ id = 'x' } }); Verdict = 'succeeded'; Status = 200; Ok = $true; Waits = 0; Hidden = 0; Calls = 1 }
        @{ Case = 'a 429 retried once and then a success'; Steps = @(@{ Record = $true; Status = 429; RetryAfter = 30 }, @{ Response = @{ id = 'x' } }); Verdict = 'succeeded'; Status = 200; Ok = $true; Waits = 1; Hidden = 1; Calls = 2 }
    ) {
        Install-SdkRecordMock $Steps
        $emitted = @(Test-AuditLogErrorHandling -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance *>&1)
        $emitted.Count | Should -Be 1 -Because 'nothing is written to any stream: the result is all that comes out'
        $result = $emitted[0]
        $result | Should -BeOfType ([hashtable])
        @($result.Keys | Sort-Object) | Should -Be @('HiddenRecords', 'Ok', 'Status', 'Verdict', 'Waits')
        $result.Verdict | Should -BeOfType ([string]); $result.Verdict | Should -BeExactly $Verdict
        $result.Status | Should -BeOfType ([int]); $result.Status | Should -Be $Status
        $result.Ok | Should -BeOfType ([bool]); $result.Ok | Should -Be $Ok
        $result.Waits | Should -BeOfType ([int]); $result.Waits | Should -Be $Waits
        $result.HiddenRecords | Should -BeOfType ([int]); $result.HiddenRecords | Should -Be $Hidden
        $global:LoaAuditTestCounter.sdkCalls | Should -Be $Calls -Because 'the mock answered exactly the calls the wrapper made'
        $global:LoaAuditTestSleeps.Count | Should -Be $Waits -Because 'the waits it reports are the waits that were started'
    }

    It 'reads ONE search by a fresh GUID under the audit-log searches collection and never returns, logs or prints that GUID or the URI' {
        Install-SdkRecordMock @(@{ Record = $true; Status = 404; RetryAfter = 0 })
        $first = @(Test-AuditLogErrorHandling -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance *>&1)
        $second = @(Test-AuditLogErrorHandling -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance *>&1)
        $uris = @($global:LoaAuditTestCounter.sdkUris)
        $uris.Count | Should -Be 2 -Because 'one GET per call'
        foreach ($uri in $uris) { $uri | Should -Match '^https://graph\.microsoft\.com/v1\.0/security/auditLog/queries/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' }
        $uris[0] | Should -Not -BeExactly $uris[1] -Because 'a fresh GUID every time'
        $first.Count | Should -Be 1; $second.Count | Should -Be 1
        $everything = (($first + $second) | ForEach-Object { ($_ | ConvertTo-Json -Depth 5 -Compress) + ($_ | Out-String) }) -join "`n"
        foreach ($uri in $uris) {
            $guid = $uri.Substring($uri.LastIndexOf('/') + 1)
            $everything | Should -Not -Match ([regex]::Escape($guid)) -Because 'the result does not carry the GUID'
            $everything | Should -Not -Match 'graph\.microsoft\.com'
        }
        Should -Invoke Write-Log -ModuleName AuditLogCollection -Times 0 -Exactly -Because 'the check logs nothing'
        Should -Invoke Write-Host -ModuleName AuditLogCollection -Times 0 -Exactly
    }

    It 'gives the request its own deadline of 60 seconds from the clock: a wait that would cross it is not started' {
        Install-SdkRecordMock @(@{ Status = 429; RetryAfter = 61 })
        $result = Test-AuditLogErrorHandling -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance
        $result.Waits | Should -Be 0 -Because 'a 61 s wait leaves less than a second of a 60 s deadline'
        $global:LoaAuditTestCounter.sdkCalls | Should -Be 1
        $global:LoaAuditTestClock.T | Should -Be $script:now -Because 'nothing slept'
        Install-SdkRecordMock @(@{ Status = 429; RetryAfter = 59 }, @{ Response = @{ id = 'x' } })
        $global:LoaAuditTestSleeps.Clear()
        $again = Test-AuditLogErrorHandling -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance
        $again.Waits | Should -Be 1 -Because 'a 59 s wait leaves exactly one whole second of the 60 s'
        $again.Verdict | Should -BeExactly 'succeeded'
    }

    It 'counts the hidden records of its own call only: the change of the module''s counter, whatever the counter held before' {
        Install-SdkRecordMock @(@{ Record = $true; Status = 404; RetryAfter = 0 })
        InModuleScope AuditLogCollection { $script:AuditLogHiddenErrorRecordCount += 40 }
        $result = Test-AuditLogErrorHandling -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance
        $result.HiddenRecords | Should -Be 1
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 6, carried item (owner question 2026-10-18, the throttling docs re-check): Retry-After may also be an HTTP-date
# ---------------------------------------------------------------------------------------------------------------------
# Retry-After is a number of seconds or an HTTP-date (RFC 7231 IMF-fixdate). Get-AuditLogRetryAfterDelay is private and takes the clock reading
# as a parameter: it never reads the system clock. Every date below is relative to $script:now, 2026-10-18 12:00:00 UTC (a Sunday), and a
# function that read the real clock (days later) would see each of these dates as already past.

Describe 'Get-AuditLogRetryAfterDelay -- whole seconds and HTTP-dates' {
    It 'reads <Case> as <Expected> s' -ForEach @(
        @{ Case = 'an HTTP-date 30 s after the clock'; Date = 30; Clock = 0; Expected = 30 }
        @{ Case = 'an HTTP-date 29.2 s after the clock (rounded UP, never down)'; Date = 30; Clock = 0.8; Expected = 30 }
        @{ Case = 'an HTTP-date 29.01 s after the clock (rounded UP, never down)'; Date = 30; Clock = 0.99; Expected = 30 }
        @{ Case = 'an HTTP-date 1 s after the clock'; Date = 1; Clock = 0; Expected = 1 }
        @{ Case = 'an HTTP-date 0.2 s after the clock (at least 1 s)'; Date = 1; Clock = 0.8; Expected = 1 }
        @{ Case = 'an HTTP-date an hour after the clock'; Date = 3600; Clock = 0; Expected = 3600 }
        @{ Case = 'an HTTP-date three days after the clock (the deadline caps a wait, not this function)'; Date = 259200; Clock = 0; Expected = 259200 }
        @{ Case = 'an HTTP-date exactly at the clock (nothing to wait: the back-off applies)'; Date = 0; Clock = 0; Expected = 0 }
        @{ Case = 'an HTTP-date 0.5 s before the clock'; Date = 0; Clock = 0.5; Expected = 0 }
        @{ Case = 'an HTTP-date 1 s before the clock'; Date = -1; Clock = 0; Expected = 0 }
        @{ Case = 'an HTTP-date a day before the clock'; Date = -86400; Clock = 0; Expected = 0 }
    ) {
        $header = $script:now.AddSeconds($Date).ToString('r', [cultureinfo]::InvariantCulture)
        $reading = $script:now.AddSeconds($Clock)
        $delay = Get-RetryAfterDelay (New-RetryAfterResponse $header) $reading
        $delay | Should -BeOfType [int] -Because 'the caller adds it to a clock reading'
        $delay | Should -Be $Expected -Because "the header reads '$header' and the clock is $($reading.ToString('HH:mm:ss.f', [cultureinfo]::InvariantCulture))"
    }
    It 'reads a whole number of seconds as it always did, with or without a clock reading: <Header> is <Expected> s' -ForEach @(
        @{ Header = '30'; Expected = 30 }, @{ Header = '1'; Expected = 1 }, @{ Header = '120'; Expected = 120 }, @{ Header = '0'; Expected = 0 }, @{ Header = '2147483647'; Expected = 2147483647 }
        @{ Header = '2147483648'; Expected = 0 }, @{ Header = '-5'; Expected = 0 }, @{ Header = '+5'; Expected = 0 }, @{ Header = '7.0'; Expected = 0 }
    ) {
        (Get-RetryAfterDelay (New-RetryAfterResponse $Header) $null) | Should -Be $Expected
        (Get-RetryAfterDelay (New-RetryAfterResponse $Header) $script:now) | Should -Be $Expected
    }
    It 'reads <Case> as no usable Retry-After (0 s) when the header text is handed over as written, so the caller backs off' -ForEach @(
        @{ Case = 'text'; Header = 'soon' }
        @{ Case = 'a date with the wrong weekday'; Header = 'Mon, 18 Oct 2026 12:00:30 GMT' }
        @{ Case = 'a zone other than GMT'; Header = 'Sun, 18 Oct 2026 12:00:30 +0100' }
        @{ Case = 'UTC in place of GMT'; Header = 'Sun, 18 Oct 2026 12:00:30 UTC' }
        @{ Case = 'an ISO 8601 date'; Header = '2026-10-18T12:00:30Z' }
        @{ Case = 'the obsolete RFC 850 form'; Header = 'Sunday, 18-Oct-26 12:00:30 GMT' }
        @{ Case = 'the obsolete asctime form'; Header = 'Sun Oct 18 12:00:30 2026' }
        @{ Case = 'a date without seconds'; Header = 'Sun, 18 Oct 2026 12:00 GMT' }
        @{ Case = 'hour 24'; Header = 'Sun, 18 Oct 2026 24:00:00 GMT' }
        @{ Case = 'a month that does not exist'; Header = 'Sun, 18 Foo 2026 12:00:30 GMT' }
        @{ Case = 'a date followed by text'; Header = 'Sun, 18 Oct 2026 12:00:30 GMT soon' }
    ) {
        $early = $script:now.AddSeconds(-3600)
        (Get-RetryAfterDelay (New-RetryAfterDouble $Header) $early) | Should -Be 0 -Because "'$Header' is no Retry-After this function reads, and the clock is an hour before the date it names, so a lenient parse would give a wait"
    }
    It 'reads an HTTP-date as 0 s when no clock reading is passed in, and reads nothing from a response with no Retry-After header or from no response' {
        $future = $script:now.AddSeconds(30).ToString('r', [cultureinfo]::InvariantCulture)
        (Get-RetryAfterDelay (New-RetryAfterResponse $future) $null) | Should -Be 0 -Because 'a date means nothing without the clock to count from, and the function never reads one itself'
        (Get-RetryAfterDelay (New-RetryAfterResponse $null) $script:now) | Should -Be 0
        (Get-RetryAfterDelay $null $script:now) | Should -Be 0
    }
    It 'keeps a far date exact while it fits an Int32 and clamps one beyond the range instead of overflowing' {
        $far = $script:now.AddYears(60)
        (Get-RetryAfterDelay (New-RetryAfterResponse $far.ToString('r', [cultureinfo]::InvariantCulture)) $script:now) | Should -Be ([int](($far - $script:now).TotalSeconds))
        (Get-RetryAfterDelay (New-RetryAfterResponse 'Fri, 31 Dec 2100 23:59:59 GMT') $script:now) | Should -Be ([int]::MaxValue)
        (Get-RetryAfterDelay (New-RetryAfterResponse 'Fri, 31 Dec 9999 23:59:59 GMT') $script:now) | Should -Be ([int]::MaxValue)
    }
    It 'reads an HTTP-date the same under <Culture>' -ForEach @(
        @{ Culture = 'de-DE'; Format = 'ddd'; English = 'Sun' }, @{ Culture = 'th-TH'; Format = 'yyyy'; English = '2026' }, @{ Culture = 'tr-TR'; Format = 'MMM'; English = 'Oct' }
    ) {
        $originalCulture = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = [cultureinfo]::new($Culture)
            $localSpelling = $script:now.ToString($Format, [cultureinfo]::CurrentCulture)
            $delay = Get-RetryAfterDelay (New-RetryAfterResponse 'Sun, 18 Oct 2026 12:00:30 GMT') $script:now
        }
        finally {
            [cultureinfo]::CurrentCulture = $originalCulture
        }
        $localSpelling | Should -Not -Be $English -Because "under $Culture a culture-bound parse of the header reads it differently, so this test can fail"
        $delay | Should -Be 30
    }
}

# Source pins on the module text, read off the parse tree so a comment or a string that mentions a command never counts.
Describe 'Invoke-AuditLogRequest source pins' {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $script:moduleAst = [System.Management.Automation.Language.Parser]::ParseFile($script:auditLogModulePath, [ref]$tokens, [ref]$parseErrors)
        $script:moduleParseErrors = @($parseErrors)
        $script:commandsNamed = {
            param($Ast, [string]$Name)
            @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq $Name }, $true))
        }
        $script:helperCalls = @(& $script:commandsNamed $script:moduleAst 'Invoke-GraphWithRetry')
    }
    It 'parses without errors and calls Invoke-GraphWithRetry at least once, so the pins below read something' {
        $script:moduleParseErrors.Count | Should -Be 0
        $script:helperCalls.Count | Should -BeGreaterThan 0
    }
    It 'carries a literal -MaxRetries 0 on every Invoke-GraphWithRetry call: as many occurrences as calls (a splat would hide it)' {
        $calls = $script:helperCalls.Count
        $calls | Should -BeGreaterThan 0 -Because 'a pin over no call proves nothing'
        $withoutZero = [System.Collections.Generic.List[int]]::new()
        foreach ($call in $script:helperCalls) {
            $maxRetriesArgument = $null
            $elements = $call.CommandElements
            for ($i = 0; $i -lt $elements.Count; $i++) {
                if ($elements[$i] -isnot [System.Management.Automation.Language.CommandParameterAst] -or $elements[$i].ParameterName -ne 'MaxRetries') { continue }
                $maxRetriesArgument = $elements[$i].Argument
                if ($null -eq $maxRetriesArgument -and ($i + 1) -lt $elements.Count) { $maxRetriesArgument = $elements[$i + 1] }
            }
            $isLiteralZero = ($maxRetriesArgument -is [System.Management.Automation.Language.ConstantExpressionAst]) -and ($maxRetriesArgument.Value -eq 0)
            if (-not $isLiteralZero) { $withoutZero.Add($call.Extent.StartLineNumber) }
        }
        $withZero = $calls - $withoutZero.Count
        $withZero | Should -Be $calls -Because "the module calls Invoke-GraphWithRetry $calls time(s) and $withZero carry a literal -MaxRetries 0; the lane owns every retry (no literal zero on line(s) $($withoutZero -join ', '))"
    }
    It 'never reads or changes the Graph SDK request context: the module names neither Get-MgRequestContext nor Set-MgRequestContext, qualified or not (revision 8d)' {
        $script:helperCalls.Count | Should -BeGreaterThan 0 -Because 'a pin over no call proves nothing'
        $found = @(Find-CommandsNamed $script:moduleAst @('Get-MgRequestContext', 'Set-MgRequestContext') | ForEach-Object { "$($_.GetCommandName()) on line $($_.Extent.StartLineNumber)" })
        $found | Should -BeNullOrEmpty -Because "the lane leaves the SDK request context alone; found: $($found -join '; ')"
    }
    It 'makes the Graph call with stream 2 merged into the pipeline and sorted out by ForEach-Object, with no -ErrorAction, and sets no preference variable: the SDK''s extra error record is captured and never becomes the caught error (revision 8d)' {
        $script:helperCalls.Count | Should -Be 1 -Because 'one call site of the retry helper'
        $call = $script:helperCalls[0]
        $parameterNames = @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] } | ForEach-Object { $_.ParameterName })
        @($parameterNames | Where-Object { $_ -match '^(ErrorAction|EA|ErrorVariable|EV|WarningAction|WA)$' }).Count | Should -Be 0 -Because 'the capture is the one mechanism and the call carries no -ErrorAction (on a replica of the 2.36.1 cmdlet Stop changed nothing the lane sees, and today''s helper is a simple function that ignores the argument), so this pin is the only guard'
        $merges = @($call.Redirections | Where-Object { $_ -is [System.Management.Automation.Language.MergingRedirectionAst] -and "$($_.FromStream)" -eq 'Error' -and "$($_.ToStream)" -eq 'Output' })
        $merges.Count | Should -Be 1 -Because 'stream 2 of the call is merged into the pipeline, where its records are sorted out as they pass'
        ($call.Parent -is [System.Management.Automation.Language.PipelineAst]) | Should -BeTrue
        $call.Parent.PipelineElements.Count | Should -Be 2
        $call.Parent.PipelineElements[1].GetCommandName() | Should -BeExactly 'ForEach-Object' -Because 'the records are collected as they pass: an array assignment would lose them when the call throws after writing one'
        $assignments = @($script:moduleAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -match '(?i)Preference$' }, $true))
        $assignedNames = @($assignments | ForEach-Object { $_.Left.VariablePath.UserPath })
        ($assignedNames -join ',') | Should -BeExactly 'ProgressPreference' -Because 'the one preference variable the module sets is the drain''s own progress-bar opt-in, a plain local with no scope prefix; ErrorActionPreference is never set, at any scope, and nothing is set globally'
    }
    It 'never calls Invoke-MgGraphRequest itself: every Graph call of the lane goes through the one wrapper' {
        @(& $script:commandsNamed $script:moduleAst 'Invoke-MgGraphRequest').Count | Should -Be 0
    }
    It 'defaults -Clock to the system UTC clock and -Sleep to Start-Sleep in seconds, the only parts an injected test cannot reach' {
        $wrapper = $script:moduleAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Invoke-AuditLogRequest' }, $true)
        ($null -ne $wrapper) | Should -BeTrue
        $defaults = @{}
        foreach ($parameter in $wrapper.Body.ParamBlock.Parameters) { $defaults[$parameter.Name.VariablePath.UserPath] = $parameter.DefaultValue.Extent.Text }
        $defaults['Clock'] | Should -Match '^\{\s*\[datetime\]::UtcNow\s*\}$'
        $defaults['Sleep'] | Should -Match '^\{\s*param\(\$s\)\s*Start-Sleep\s+-Seconds\s+\$s\s*\}$'
    }
    It 'defaults Start-AuditLogQueries'' -Clock and -Sleep the same way' {
        $starter = $script:moduleAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Start-AuditLogQueries' }, $true)
        ($null -ne $starter) | Should -BeTrue
        $defaults = @{}
        foreach ($parameter in $starter.Body.ParamBlock.Parameters) { if ($null -ne $parameter.DefaultValue) { $defaults[$parameter.Name.VariablePath.UserPath] = $parameter.DefaultValue.Extent.Text } }
        $defaults['Clock'] | Should -Match '^\{\s*\[datetime\]::UtcNow\s*\}$'
        $defaults['Sleep'] | Should -Match '^\{\s*param\(\$s\)\s*Start-Sleep\s+-Seconds\s+\$s\s*\}$'
    }
    It 'defaults Complete-AuditLogQueries'' -Clock and -Sleep the same way, -WaitMinutes to 15 and -PollSeconds to 10' {
        $drain = $script:moduleAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Complete-AuditLogQueries' }, $true)
        ($null -ne $drain) | Should -BeTrue
        $defaults = @{}
        foreach ($parameter in $drain.Body.ParamBlock.Parameters) { if ($null -ne $parameter.DefaultValue) { $defaults[$parameter.Name.VariablePath.UserPath] = $parameter.DefaultValue.Extent.Text } }
        $defaults['Clock'] | Should -Match '^\{\s*\[datetime\]::UtcNow\s*\}$'
        $defaults['Sleep'] | Should -Match '^\{\s*param\(\$s\)\s*Start-Sleep\s+-Seconds\s+\$s\s*\}$'
        $defaults['WaitMinutes'] | Should -Be '15'; $defaults['PollSeconds'] | Should -Be '10'
    }
    It 'caps the drain''s own submissions at the number Start-AuditLogQueries defaults MaxInFlight to' {
        $starter = $script:moduleAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Start-AuditLogQueries' }, $true)
        ($null -ne $starter) | Should -BeTrue
        $startDefault = $null
        foreach ($parameter in $starter.Body.ParamBlock.Parameters) { if ($parameter.Name.VariablePath.UserPath -eq 'MaxInFlight') { $startDefault = $parameter.DefaultValue.Extent.Text } }
        $startDefault | Should -Be '40'
        InModuleScope AuditLogCollection { $script:AuditLogDrainMaxInFlight } | Should -Be 40
    }
    It 'clears the drain''s progress bar from the finally block of Complete-AuditLogQueries, so a throw clears it too' {
        $drain = $script:moduleAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Complete-AuditLogQueries' }, $true)
        ($null -ne $drain) | Should -BeTrue
        $isCompleted = { param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Write-Progress' -and @($node.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'Completed' }).Count -gt 0 }
        $finallyBlocks = @($drain.FindAll({ param($node) $node -is [System.Management.Automation.Language.TryStatementAst] -and $null -ne $node.Finally }, $true) | ForEach-Object { $_.Finally })
        $finallyBlocks.Count | Should -Be 1
        @($finallyBlocks[0].FindAll($isCompleted, $true)).Count | Should -Be 1
        @($drain.FindAll($isCompleted, $true)).Count | Should -Be 1 -Because 'the function clears the bar nowhere else'
    }
    It 'writes its function list to Export-ModuleMember positionally, with no named parameter, and exports exactly the functions of the plan' {
        # PSScriptAnalyzer 1.25.0 resolves a named Export-ModuleMember parameter (CommandInfo.ResolveParameter) from two rules that run
        # in parallel, and one of them can throw a NullReferenceException; the positional form exports the same functions and was clean
        # in 40 of 40 runs (orchestrator diagnosis, 2026-10-18). A named -Function would bring the intermittent analyzer failure back.
        $exportCalls = @(& $script:commandsNamed $script:moduleAst 'Export-ModuleMember')
        $exportCalls.Count | Should -Be 1 -Because 'one export statement ends the module'
        $namedParameters = @($exportCalls[0].CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] })
        $namedParameters.Count | Should -Be 0 -Because "Export-ModuleMember carries a named parameter (-$($namedParameters.ParameterName -join ', -')); write the function list positionally"
        $listed = @($exportCalls[0].CommandElements | Select-Object -Skip 1 | ForEach-Object { if ($_ -is [System.Management.Automation.Language.ArrayLiteralAst]) { $_.Elements } else { $_ } } | ForEach-Object { $_.Value })
        $expected = @('Add-AuditLogRecord', 'Complete-AuditLogProfile', 'Complete-AuditLogQueries', 'Get-AuditLogConfirmedFamilies', 'Get-AuditLogCopilotHosts', 'Get-AuditLogDefaultResult', 'Get-AuditLogFamilies', 'Get-AuditLogFlowAuthoringOperations',
            'Get-AuditLogLaunchOperations', 'Get-AuditLogProbeSummary', 'Get-AuditLogQueryBody', 'Get-AuditLogRecordClass', 'Get-AuditLogSlices', 'Get-AuditLogWindow', 'Get-LoaAuditCollectionOutcome', 'New-AuditLogProfileStore', 'Start-AuditLogQueries', 'Test-AuditLogErrorHandling', 'Test-AuditLogUserActor')
        $expected.Count | Should -Be 19
        @($listed | Sort-Object) | Should -Be @($expected | Sort-Object) -Because 'the statement lists the plan''s functions and no other'
        $module = Get-Module AuditLogCollection
        @($module.ExportedFunctions.Keys | Sort-Object) | Should -Be @($expected | Sort-Object) -Because 'the imported module exports exactly those functions'
        $module.ExportedCmdlets.Count | Should -Be 0; $module.ExportedAliases.Count | Should -Be 0; $module.ExportedVariables.Count | Should -Be 0
    }
    It 'keeps Invoke-AuditLogRequest private' {
        (Get-Module AuditLogCollection).ExportedCommands.ContainsKey('Invoke-AuditLogRequest') | Should -BeFalse
        InModuleScope AuditLogCollection { [bool](Get-Command Invoke-AuditLogRequest -ErrorAction SilentlyContinue) } | Should -BeTrue -Because 'the pin must see the function it keeps private'
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Revision 8d, the static pin: no production PowerShell file calls Set-MgRequestContext
# ---------------------------------------------------------------------------------------------------------------------
# Set-MgRequestContext makes the Graph SDK discard its cached HTTP client, and the rebuilt client failed on every call after the first on the
# first probe run (see the Describe above). The pin reads every PowerShell file of the production tree through the parser, so a comment or a
# string that mentions the cmdlet never counts and a call does, wherever it sits (a function, a scriptblock, a nested statement). Production =
# the Git-visible .ps1, .psm1 and .psd1 files outside tests/ (Get-ProductionPowerShellFile). The frozen M365-LOA.ps1 baseline is not special-cased:
# this tree has no such file, and one that appeared would be scanned like any other, since a pin with a hole in it proves less.
#
# The floor on the number of files scanned (100) comes from counting them: the tree holds 114 Git-visible production files at head c619231
#   git -c core.quotepath=false ls-files -z --cached --others --exclude-standard -- '*.ps1' '*.psm1' '*.psd1' | tr '\0' '\n' | grep -vc '^tests/'
# and a mutation runner's scratch copy, which holds the folders the tests load (modules, scenarios, tools and the root scripts), 112. The sentinels
# name one file of every folder the copy holds, so a scan that reads many files of the wrong folders still fails.
#
# NAMED, NOT COUNTED (the static-pin stopping rule): a call whose command name is not a literal in the source -- through & with a variable or a
# name built from pieces, through an alias, through a splatted command name, through Invoke-Expression or [scriptblock]::Create -- has no name at
# parse time and is not found. A call through & with a LITERAL string is found (the control below says so), and so is a module-qualified name.

Describe 'No production PowerShell calls Set-MgRequestContext (revision 8d)' {
    BeforeAll {
        $script:productionScan = Get-SetMgRequestContextScan -Root $script:auditLogRepoRoot
    }

    It 'scans at least 100 production files, among them the module under test, the orchestrator and a file of every folder of the copy' {
        $scanned = @($script:productionScan.Files)
        $scanned.Count | Should -BeGreaterOrEqual 100 -Because "$($scanned.Count) file(s) is not a scan of the production tree (114 are Git-visible, 112 in a mutation scratch copy)"
        foreach ($sentinel in 'modules/AuditLogCollection.psm1', 'modules/Helpers.psm1', 'scenarios/100-CopilotAdoption.ps1', 'tools/Invoke-AuditLogProbe.ps1', 'Invoke-M365LOA.ps1') {
            $scanned | Should -Contain $sentinel -Because "$sentinel is a production file the scan must read"
        }
        @($scanned | Where-Object { $_ -like 'tests/*' }).Count | Should -Be 0 -Because 'the tests are not production code'
    }
    It 'parses every one of them without a parse error' {
        $script:productionScan.ParseFailures | Should -BeNullOrEmpty -Because "a file that does not parse cannot be searched: $($script:productionScan.ParseFailures -join '; ')"
    }
    It 'finds no call of Set-MgRequestContext in any of them, however the name is qualified or cased' {
        $script:productionScan.Calls | Should -BeNullOrEmpty -Because "no production file may change the Graph SDK request context; found at: $($script:productionScan.Calls -join ', ')"
    }
    It 'control: the matcher finds a plain call, a module-qualified call, a differently cased one and a literal-string call through &, wherever they sit, and nothing else' {
        $withCalls = @'
function Lower-Context { Set-MgRequestContext -MaxRetry 0 | Out-Null }
Microsoft.Graph.Authentication\Set-MgRequestContext -ClientTimeout 7 | Out-Null
set-mgrequestcontext -RetryDelay 1
& 'Set-MgRequestContext' -MaxRetry 1
$job = { if ($true) { Set-MgRequestContext -MaxRetry 2 } }
'@
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseInput($withCalls, [ref]$null, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0 -Because 'a control source that does not parse proves nothing'
        $lines = @(Find-CommandsNamed $ast @('Set-MgRequestContext') | ForEach-Object { $_.Extent.StartLineNumber })
        $lines | Should -Be @(1, 2, 3, 4, 5) -Because 'the plain, qualified, lower-case and literal-string calls and the one inside a scriptblock are all found'
        $withoutCalls = @'
Get-MgRequestContext | Out-Null
Microsoft.Graph.Authentication\Get-MgRequestContext | Out-Null
Write-Host 'Set-MgRequestContext'
# Set-MgRequestContext -MaxRetry 0
$name = 'Set-MgRequestContext'
Get-Help Set-MgRequestContext
function Set-MgRequestContextExtra { }
Set-MgRequestContextExtra
'@
        $decoyAst = [System.Management.Automation.Language.Parser]::ParseInput($withoutCalls, [ref]$null, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
        @(Find-CommandsNamed $decoyAst @('Set-MgRequestContext')).Count | Should -Be 0 -Because 'a read, a string, a comment, an argument and a longer name are no call of the cmdlet'
    }
    It 'control: the scan itself can fail: a call in a production-shaped tree is reported with its file and line, and a call under tests/ is not' {
        New-Item -ItemType Directory -Path (Join-Path $TestDrive 'modules'), (Join-Path $TestDrive 'tests') -Force | Out-Null
        Set-Content -LiteralPath (Join-Path $TestDrive 'modules\Clean.psm1') -Value 'function Get-Thing { 1 }' -Encoding ascii
        Set-Content -LiteralPath (Join-Path $TestDrive 'modules\Lowering.psm1') -Value ('# a comment', 'function Lower { Microsoft.Graph.Authentication\Set-MgRequestContext -MaxRetry 0 }') -Encoding ascii
        Set-Content -LiteralPath (Join-Path $TestDrive 'tests\Lowering.Tests.ps1') -Value 'Set-MgRequestContext -MaxRetry 0' -Encoding ascii
        $scan = Get-SetMgRequestContextScan -Root $TestDrive
        @($scan.Files) | Should -Be @('modules/Clean.psm1', 'modules/Lowering.psm1')
        $scan.ParseFailures | Should -BeNullOrEmpty
        $scan.Calls | Should -Be @('modules/Lowering.psm1:2')
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 4: Start-AuditLogQueries -- the bounded, newest-first submission of the weekly searches
# ---------------------------------------------------------------------------------------------------------------------
# The Graph helper is mocked in module scope and the real request wrapper sits above it, so these tests see the wrapper's
# outcomes exactly as the submission step does. Every mock reads GLOBAL fixtures only (harness H1, H2). The fake clock and the
# advancing sleep reach Start-AuditLogQueries through $PSDefaultParameterValues, so no call can fall back to the real clock.
# Write-Log and Write-Host are captured in module scope so that every line the step writes can be read back.

Describe 'Start-AuditLogQueries' {
    # One row per way a submission ends in a warning, shared by the tests that walk them all: the Graph script the mock plays,
    # the ingestion state handed in, the text the warning must name, and what the handle must say. D30 (15 searches) gives the
    # failures after the first acceptance room to stop the step. 'ZZ' in the search ids is the leak canary.
    $warningPaths = @(
        @{ Path = 'ingestion off'; Ingestion = $false; Steps = @(@{ IdPrefix = 'queryZZ-' }); Names = @('switched off'); Submitted = $false; SkipReason = 'auditing-off'; Throttled = $false }
        @{ Path = 'a 403 on the first submission'; Ingestion = $true; Steps = @(@{ Status = 403; RetryAfter = 0 }); Names = @('powerapps', 'slice 0', 'status 403', 'AuditLogsQuery\.Read\.All'); Submitted = $false; SkipReason = 'scope'; Throttled = $false }
        @{ Path = 'a 400 on the first submission'; Ingestion = $true; Steps = @(@{ Status = 400; RetryAfter = 0 }); Names = @('powerapps', 'slice 0', 'status 400'); Submitted = $false; SkipReason = 'error'; Throttled = $false }
        @{ Path = 'a 401 on the first submission'; Ingestion = $true; Steps = @(@{ Status = 401; RetryAfter = 0 }); Names = @('powerapps', 'slice 0', 'status 401'); Submitted = $false; SkipReason = 'error'; Throttled = $false }
        @{ Path = 'an answer without a search id on the first submission'; Ingestion = $true; Steps = @(@{ Response = @{ status = 'notStarted' } }); Names = @('powerapps', 'slice 0', 'no search id'); Submitted = $false; SkipReason = 'error'; Throttled = $false }
        @{ Path = 'a 429 on the first submission'; Ingestion = $true; Steps = @(@{ Status = 429; RetryAfter = 900 }); Names = @('submission stopped at the powerapps search for slice 0: throttled, or the submit time budget ran out', 'status 429'); Submitted = $true; SkipReason = ''; Throttled = $true }
        @{ Path = 'a 503 on the first submission, retried to the wrapper''s limit'; Ingestion = $true; Steps = @(@{ Status = 503; RetryAfter = 0 }); Names = @('submission stopped at the powerapps search for slice 0: throttled, or the submit time budget ran out', 'status 503'); Submitted = $true; SkipReason = ''; Throttled = $true }
        @{ Path = 'a 400 after the first acceptance'; Ingestion = $true; Steps = @(@{ IdPrefix = 'queryZZ-' }, @{ Status = 400; RetryAfter = 0 }); Names = @('flow', 'slice 0', 'status 400'); Submitted = $true; SkipReason = ''; Throttled = $false }
        @{ Path = 'an answer without a search id after the first acceptance'; Ingestion = $true; Steps = @(@{ IdPrefix = 'queryZZ-' }, @{ Response = @{ status = 'notStarted' } }); Names = @('flow', 'slice 0', 'no search id'); Submitted = $true; SkipReason = ''; Throttled = $false }
        @{ Path = 'a 429 after the first acceptance'; Ingestion = $true; Steps = @(@{ IdPrefix = 'queryZZ-' }, @{ Status = 429; RetryAfter = 900 }); Names = @('submission stopped at the flow search for slice 0: throttled, or the submit time budget ran out', 'status 429'); Submitted = $true; SkipReason = ''; Throttled = $true }
    )

    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; $script:warn = [System.Collections.Generic.List[string]]::new()
        $global:LoaAuditTestCounter.logs = [System.Collections.Generic.List[object]]::new()
        $global:LoaAuditTestCounter.console = [System.Collections.Generic.List[string]]::new()
        InModuleScope AuditLogCollection {
            Mock Write-Log { $global:LoaAuditTestCounter.logs.Add(@{ Level = $Level; Message = $Message }) }
            Mock Write-Host { $global:LoaAuditTestCounter.console.Add([string]$Object) }
        }
        # A scriptblock VALUE in $PSDefaultParameterValues is not the default: the engine RUNS it at every bind and uses its
        # output as the default (measured 2026-10-18 on pwsh 7.6.4: assigning the fake sleep itself ran it with an engine-built
        # object as its argument). So each value is a block that RETURNS the fake clock / sleep, which is then bound as the
        # scriptblock default.
        $PSDefaultParameterValues['Start-AuditLogQueries:Clock'] = { $global:LoaAuditTestTick }
        $PSDefaultParameterValues['Start-AuditLogQueries:Sleep'] = { $global:LoaAuditTestAdvance }
    }
    AfterEach { $PSDefaultParameterValues.Remove('Start-AuditLogQueries:Clock'); $PSDefaultParameterValues.Remove('Start-AuditLogQueries:Sleep') }

    It 'submits 3 searches for D7, interleaving families, and returns Submitted with no pending slice' {
        Mock Invoke-GraphWithRetry { @{ id = "q$([guid]::NewGuid())"; status = 'notStarted' } } -ModuleName AuditLogCollection
        $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
        $h.Submitted | Should -BeTrue; @($h.Slices).Count | Should -Be 3; @($h.Pending).Count | Should -Be 0
        @($h.Slices | ForEach-Object Family) | Should -Be @('powerapps','flow','copilot'); @($h.Slices | ForEach-Object Status) | Should -Be @('submitted','submitted','submitted')
    }
    It 'caps D180 at MaxInFlight and leaves the rest pending, newest slices first for every family' {
        Mock Invoke-GraphWithRetry { @{ id = [guid]::NewGuid().ToString(); status = 'notStarted' } } -ModuleName AuditLogCollection
        $h = Start-AuditLogQueries -ReportPeriod D180 -Now $script:now -IngestionEnabled $true -MaxInFlight 40 -SkippedWarnings $script:warn
        @($h.Slices).Count | Should -Be 78; @($h.Slices | Where-Object Status -eq 'submitted').Count | Should -Be 40; @($h.Pending).Count | Should -Be 38
        foreach ($f in @('powerapps','flow','copilot')) {
            $sub = @($h.Slices | Where-Object { $_.Family -eq $f -and $_.Status -eq 'submitted' } | Sort-Object Index)
            @($sub | ForEach-Object Index) | Should -Be @(0..($sub.Count - 1))
            $sub[0].EndUtc | Should -Be $script:now -Because 'the first submitted slice of every family ends at the report window''s end'
            for ($i = 1; $i -lt $sub.Count; $i++) { $sub[$i].EndUtc | Should -Be $sub[$i-1].StartUtc -Because 'each next submission is the slice immediately older' }
        }
    }
    It 'stops before any submission when ingestion is off' {
        Mock Invoke-GraphWithRetry { throw 'must not be called' } -ModuleName AuditLogCollection
        $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $false -SkippedWarnings $script:warn
        $h.Submitted | Should -BeFalse; $h.SkipReason | Should -Be 'auditing-off'; $script:warn.Count | Should -Be 1
    }
    It 'still submits when ingestion state is unread (null)' {
        Mock Invoke-GraphWithRetry { @{ id = 'q'; status = 'notStarted' } } -ModuleName AuditLogCollection
        (Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $null -SkippedWarnings $script:warn).Submitted | Should -BeTrue
    }
    It 'a 403 on the first submission reads scope and nothing else moves' {
        Mock Invoke-GraphWithRetry { throw (New-LoaAuditTestGraphError 403 0) } -ModuleName AuditLogCollection
        $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
        $h.Submitted | Should -BeFalse; $h.SkipReason | Should -Be 'scope'; $script:warn.Count | Should -Be 1
    }
    It 'throttle after the first acceptance keeps the handle, stops submitting, records not-before, leaves the rest pending' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; if ($global:LoaAuditTestCounter.v -gt 1) { throw (New-LoaAuditTestGraphError 429 900) }; @{ id = 'q1'; status = 'notStarted' } } }
        $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SubmitBudgetSeconds 120 -SkippedWarnings $script:warn
        $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -BeTrue; $h.NotBeforeUtc | Should -Be $script:now.AddSeconds(900)
        @($h.Slices | Where-Object Status -eq 'submitted').Count | Should -Be 1; @($h.Slices | Where-Object Status -eq 'pending').Count | Should -Be 2; @($h.Pending).Count | Should -Be 2
        $global:LoaAuditTestSleeps.Count | Should -Be 0; $script:warn.Count | Should -Be 1; $global:LoaAuditTestCounter.v | Should -Be 2
    }
    It 'a non-throttle failure after the first acceptance marks that slice not-submitted, stops the step, keeps the accepted handle and queues the rest' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; if ($global:LoaAuditTestCounter.v -eq 2) { throw (New-LoaAuditTestGraphError 400 0) }; @{ id = "q$($global:LoaAuditTestCounter.v)"; status = 'notStarted' } } }
        $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
        $h.Submitted | Should -BeTrue
        @($h.Slices | ForEach-Object Status) | Should -Be @('submitted','not-submitted','pending'); @($h.Pending).Count | Should -Be 1
        $global:LoaAuditTestCounter.v | Should -Be 2 -Because 'the step stops after the failure: the third slice is never submitted'
    }
    It 'writes no SkippedWarnings line when the list is null (the guard idiom)' {
        Mock Invoke-GraphWithRetry { throw (New-LoaAuditTestGraphError 403 0) } -ModuleName AuditLogCollection
        { Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true } | Should -Not -Throw
    }

    Context 'the handle and the requests' {
        It 'returns the handle for <Period>: the window, the ingestion state, the MaxInFlight and <Count> six-key slices, each holding the id its search was accepted with' -ForEach @(
            @{ Period = 'D7'; Days = 7; Count = 3 }, @{ Period = 'D30'; Days = 30; Count = 15 }, @{ Period = 'D90'; Days = 90; Count = 39 }
        ) {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod $Period -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            @($h.Keys | Sort-Object) | Should -Be @('IngestionEnabled', 'MaxInFlight', 'NotBeforeUtc', 'Pending', 'SkipReason', 'Slices', 'SubmitThrottled', 'Submitted', 'WindowDays', 'WindowEndUtc', 'WindowStartUtc' | Sort-Object)
            $h.MaxInFlight | Should -BeOfType [int]; $h.MaxInFlight | Should -Be 40 -Because 'Start was not given a MaxInFlight, so the handle carries its default'
            $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -BeFalse; $h.SkipReason | Should -BeExactly ''; $h.NotBeforeUtc | Should -BeNullOrEmpty; $h.IngestionEnabled | Should -BeTrue
            $h.WindowDays | Should -Be $Days; $h.WindowDays | Should -BeOfType [int]
            $h.WindowEndUtc | Should -Be $script:now; $h.WindowStartUtc | Should -Be $script:now.AddDays(-$Days)
            @($h.Slices).Count | Should -Be $Count; @($h.Pending).Count | Should -Be 0
            for ($k = 0; $k -lt $Count; $k++) {
                $s = $h.Slices[$k]
                $s | Should -BeOfType [hashtable]
                @($s.Keys | Sort-Object) | Should -Be @('EndUtc', 'Family', 'Index', 'QueryId', 'StartUtc', 'Status' | Sort-Object)
                $s.Status | Should -BeExactly 'submitted'
                $s.QueryId | Should -BeExactly "query-$($k + 1)" -Because 'the id answered to the k-th POST belongs to the k-th slice'
            }
        }
        It 'reads the 90-day window when ReportPeriod is left out' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.WindowDays | Should -Be 90; @($h.Slices).Count | Should -Be 39
        }
        It 'queues the searches newest slice first, every family for a slice before the next slice (D30)' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D30 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            # The D30 window starts 2026-09-18T12:00:00Z; the 7-day boundaries counted from it leave the 2-day slice as the newest.
            $ends = @('2026-10-18T12:00:00Z', '2026-10-16T12:00:00Z', '2026-10-09T12:00:00Z', '2026-10-02T12:00:00Z', '2026-09-25T12:00:00Z')
            $starts = @('2026-10-16T12:00:00Z', '2026-10-09T12:00:00Z', '2026-10-02T12:00:00Z', '2026-09-25T12:00:00Z', '2026-09-18T12:00:00Z')
            $families = @('powerapps', 'flow', 'copilot')
            $expectedOrder = foreach ($sliceIndex in 0..4) { foreach ($family in $families) { "$family $($ends[$sliceIndex])" } }
            @(Get-SubmittedSearches) | Should -Be @($expectedOrder) -Because 'the POSTs are made slice by slice, newest first'
            for ($k = 0; $k -lt 15; $k++) {
                $s = $h.Slices[$k]; $sliceIndex = [int][math]::Floor($k / 3)
                $s.Index | Should -Be $sliceIndex; $s.Family | Should -Be $families[$k % 3]
                $s.StartUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture) | Should -Be $starts[$sliceIndex]
                $s.EndUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture) | Should -Be $ends[$sliceIndex]
            }
        }
        It 'POSTs each search to the audit-log queries endpoint as compressed JSON carrying the slice bounds and the family''s filters' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn | Out-Null
            $posts = @($global:LoaAuditTestCounter.seen)
            $posts.Count | Should -Be 3
            foreach ($post in $posts) {
                $post.Method | Should -Be 'POST'; $post.Uri | Should -BeExactly 'https://graph.microsoft.com/v1.0/security/auditLog/queries'
                $post.ContentType | Should -Be 'application/json'; $post.MaxRetries | Should -Be 0
                $post.Body | Should -BeOfType [string]
                $post.Body | Should -Match '"filterStartDateTime":"2026-10-11T12:00:00Z"' -Because 'the D7 slice starts 7 days before the window end'
                $post.Body | Should -Match '"filterEndDateTime":"2026-10-18T12:00:00Z"'
                $post.Body | Should -Not -Match '[\r\n]' -Because 'the body is compressed JSON on one line'
                $post.Body | Should -Not -Match '":\s' -Because 'compressed JSON has no space after a colon'
            }
            $posts[0].Body | Should -Match '"displayName":"LOA powerapps 2026-10-11"'
            $posts[0].Body | Should -Match '"recordTypeFilters":\["powerAppsApp"\]'
            $posts[0].Body | Should -Not -Match 'operationFilters'
            $posts[1].Body | Should -Match '"displayName":"LOA flow 2026-10-11"'
            $posts[1].Body | Should -Match '"recordTypeFilters":\["microsoftFlow"\]'
            $posts[1].Body | Should -Not -Match 'operationFilters'
            $posts[2].Body | Should -Match '"displayName":"LOA copilot 2026-10-11"'
            $posts[2].Body | Should -Match '"operationFilters":\["CopilotInteraction","BotCreate","BotUpdateOperation-BotPublish","BotUpdateOperation-BotShare","BotComponentCreate","BotComponentUpdate"\]'
            $posts[2].Body | Should -Not -Match 'recordTypeFilters'
        }
        It 'submits only MaxInFlight searches, the newest first, and queues the rest' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D30 -Now $script:now -IngestionEnabled $true -MaxInFlight 4 -SkippedWarnings $script:warn
            @(Get-SubmittedSearches) | Should -Be @('powerapps 2026-10-18T12:00:00Z', 'flow 2026-10-18T12:00:00Z', 'copilot 2026-10-18T12:00:00Z', 'powerapps 2026-10-16T12:00:00Z')
            $global:LoaAuditTestCounter.v | Should -Be 4
            @($h.Slices | Where-Object Status -eq 'submitted').Count | Should -Be 4; @($h.Pending).Count | Should -Be 11
            $h.SubmitThrottled | Should -BeFalse; $script:warn.Count | Should -Be 0
        }
        It 'hands the pending slices on in submission order, as the very objects Slices holds, with no search id' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D180 -Now $script:now -IngestionEnabled $true -MaxInFlight 40 -SkippedWarnings $script:warn
            $families = @('powerapps', 'flow', 'copilot')
            $submissionOrder = foreach ($sliceIndex in 0..25) { foreach ($family in $families) { "$family $sliceIndex" } }
            @($h.Slices | ForEach-Object { "$($_.Family) $($_.Index)" }) | Should -Be @($submissionOrder)
            @($h.Pending | ForEach-Object { "$($_.Family) $($_.Index)" }) | Should -Be @($submissionOrder | Select-Object -Skip 40)
            $queued = @($h.Slices | Where-Object { $_.Status -eq 'pending' })
            $queued.Count | Should -Be 38
            for ($k = 0; $k -lt $queued.Count; $k++) {
                [object]::ReferenceEquals($h.Pending[$k], $queued[$k]) | Should -BeTrue -Because 'a drain that submits a pending slice must update the slice the handle lists'
                $queued[$k].QueryId | Should -BeExactly ''
            }
        }
    }

    Context 'ingestion' {
        It 'reads an ingestion value that is not a boolean, <Case>, as unread: it still submits and the handle says unread' -ForEach @(
            @{ Case = 'the text False'; Value = 'False' }, @{ Case = 'the number 0'; Value = 0 }, @{ Case = 'the text no'; Value = 'no' }, @{ Case = 'an empty string'; Value = '' }, @{ Case = 'null'; Value = $null }
        ) {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $Value -SkippedWarnings $script:warn
            $h.Submitted | Should -BeTrue; $h.IngestionEnabled | Should -BeNullOrEmpty; $script:warn.Count | Should -Be 0
            $global:LoaAuditTestCounter.v | Should -Be 3
        }
        It 'carries a confirmed ingestion state into the handle' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.IngestionEnabled | Should -BeOfType [bool]; $h.IngestionEnabled | Should -BeTrue
        }
    }

    Context 'throttles' {
        It 'a throttle on the FIRST submission is not a skip: the handle is Submitted and SubmitThrottled, every slice pending, the not-before time kept' {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 900 })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -BeTrue; $h.SkipReason | Should -BeExactly ''
            $h.NotBeforeUtc | Should -Be $script:now.AddSeconds(900)
            @($h.Slices).Count | Should -Be 3; @($h.Pending).Count | Should -Be 3
            @($h.Slices | ForEach-Object Status) | Should -Be @('pending', 'pending', 'pending')
            @($h.Slices | ForEach-Object Family) | Should -Be @('powerapps', 'flow', 'copilot')
            foreach ($s in $h.Slices) { $s.QueryId | Should -BeExactly '' }
            $global:LoaAuditTestCounter.v | Should -Be 1 -Because 'a throttle stops the step at once'
            $global:LoaAuditTestSleeps.Count | Should -Be 0; $script:warn.Count | Should -Be 1
        }
        It 'a submit budget already used up is a throttle without a not-before time, and no call is made' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $global:LoaAuditTestClock.T = $script:now.AddSeconds(500)
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SubmitBudgetSeconds 120 -SkippedWarnings $script:warn
            $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -BeTrue; $h.SkipReason | Should -BeExactly ''
            $h.NotBeforeUtc | Should -BeNullOrEmpty -Because 'nothing server-directed is outstanding: the budget simply ran out'
            @($h.Slices | ForEach-Object Status) | Should -Be @('pending', 'pending', 'pending'); @($h.Pending).Count | Should -Be 3
            $global:LoaAuditTestCounter.v | Should -Be 0; $script:warn.Count | Should -Be 1
            $script:warn[0] | Should -Match 'submission stopped at the powerapps search for slice 0: throttled, or the submit time budget ran out'
            $script:warn[0] | Should -Not -Match 'submission was throttled' -Because 'a spent budget is no throttle, so the lead must be true in both cases'
            $script:warn[0] | Should -BeExactly 'Audit log - submission stopped at the powerapps search for slice 0: throttled, or the submit time budget ran out; the searches not yet submitted are left for the drain.' -Because 'the lead already says the budget ran out, so the detail is not repeated in brackets'
            $script:warn[0] | Should -Not -Match 'ran out \(the submit time budget ran out\)'
        }
        # The wrapper waits a Retry-After out only when at least one whole second of the deadline is left after it, so a budget of
        # 120 s takes a 119 s wait and refuses a 120 s one: the two default-budget rows pin the default at exactly 120.
        It 'honours the submit budget: a <RetryAfter> s Retry-After under <Case> is <Outcome>' -ForEach @(
            @{ Case = 'a budget of 120 s'; Budget = 120; RetryAfter = 60; Outcome = 'waited out'; Throttled = $false }
            @{ Case = 'a budget of 40 s'; Budget = 40; RetryAfter = 60; Outcome = 'a throttle'; Throttled = $true }
            @{ Case = 'the default budget'; Budget = $null; RetryAfter = 119; Outcome = 'waited out'; Throttled = $false }
            @{ Case = 'the default budget'; Budget = $null; RetryAfter = 120; Outcome = 'a throttle'; Throttled = $true }
        ) {
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = $RetryAfter }, @{ IdPrefix = 'query-' })
            $budgetArgument = @{}
            if ($null -ne $Budget) { $budgetArgument.SubmitBudgetSeconds = $Budget }
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn @budgetArgument
            $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -Be $Throttled
            if ($Throttled) {
                $global:LoaAuditTestSleeps.Count | Should -Be 0
                $h.NotBeforeUtc | Should -Be $script:now.AddSeconds($RetryAfter)
                @($h.Slices | ForEach-Object Status) | Should -Be @('pending', 'pending', 'pending')
            }
            else {
                $global:LoaAuditTestSleeps | Should -Be @($RetryAfter)
                @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'submitted', 'submitted'); $script:warn.Count | Should -Be 0
            }
        }
    }

    Context 'failures' {
        It 'a failure after the first acceptance keeps the ids already won, marks only that slice not-submitted and leaves later slices without an id' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' }, @{ Status = 400; RetryAfter = 0 }, @{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -BeFalse; $h.SkipReason | Should -BeExactly ''; $h.NotBeforeUtc | Should -BeNullOrEmpty
            @($h.Slices | ForEach-Object Family) | Should -Be @('powerapps', 'flow', 'copilot')
            @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'not-submitted', 'pending')
            $h.Slices[0].QueryId | Should -BeExactly 'query-1'; $h.Slices[1].QueryId | Should -BeExactly ''; $h.Slices[2].QueryId | Should -BeExactly ''
            @($h.Pending).Count | Should -Be 1; $h.Pending[0].Family | Should -Be 'copilot'
            [object]::ReferenceEquals($h.Pending[0], $h.Slices[2]) | Should -BeTrue
            $global:LoaAuditTestCounter.v | Should -Be 2; $global:LoaAuditTestSleeps.Count | Should -Be 0
        }
        It 'a response without a search id is not an acceptance: on the first submission it skips the lane as an error (<Case>)' -ForEach @(
            @{ Case = 'no id key'; Response = @{ status = 'notStarted' } }
            @{ Case = 'an empty id'; Response = @{ id = ''; status = 'notStarted' } }
            @{ Case = 'a white-space id'; Response = @{ id = '   '; status = 'notStarted' } }
            @{ Case = 'a null id'; Response = @{ id = $null; status = 'notStarted' } }
            @{ Case = 'an id that is not text'; Response = @{ id = 12345; status = 'notStarted' } }
            @{ Case = 'no response at all'; Response = $null }
            @{ Case = 'a response that is not an object'; Response = 'accepted' }
        ) {
            Install-ScriptedGraphMock @(@{ Response = $Response })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.Submitted | Should -BeFalse; $h.SkipReason | Should -Be 'error'; $h.SubmitThrottled | Should -BeFalse
            @($h.Slices).Count | Should -Be 0; @($h.Pending).Count | Should -Be 0
            $global:LoaAuditTestCounter.v | Should -Be 1; $script:warn.Count | Should -Be 1
        }
        It 'a later response without a search id marks that slice not-submitted and stops the step' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' }, @{ Response = @{ status = 'notStarted' } }, @{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.Submitted | Should -BeTrue; $h.SkipReason | Should -BeExactly ''
            @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'not-submitted', 'pending')
            $h.Slices[1].QueryId | Should -BeExactly ''
            $global:LoaAuditTestCounter.v | Should -Be 2; $script:warn.Count | Should -Be 1
        }
        It 'accepts an answer on its search id alone, whatever status or other members it carries' {
            Install-ScriptedGraphMock @(@{ Response = @{ id = 'query-A'; status = 'running'; displayName = 'something else' } })
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            @($h.Slices | ForEach-Object QueryId) | Should -Be @('query-A', 'query-A', 'query-A'); @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'submitted', 'submitted')
        }
        It 'reports an unexpected exception by its type name alone and treats it as a failed submission' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'queryZZ-' })
            Mock Get-AuditLogQueryBody { throw [System.InvalidOperationException]::new('boom ZZ https://graph.example/secret-ZZ') } -ModuleName AuditLogCollection
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            $h.Submitted | Should -BeFalse; $h.SkipReason | Should -Be 'error'; $global:LoaAuditTestCounter.v | Should -Be 0
            $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match 'InvalidOperationException'
            foreach ($line in @($script:warn) + @(Get-LoggedMessages 'WARN') + @($global:LoaAuditTestCounter.console)) { $line | Should -Not -Match 'ZZ|boom|graph\.example' }
        }
    }

    Context 'warnings and the console' {
        It 'warns once on <Path>: the same text to the log and SkippedWarnings, naming the family and the slice, with no URI, body, search id, date or tenant value' -ForEach $warningPaths {
            Install-ScriptedGraphMock $Steps
            $h = Start-AuditLogQueries -ReportPeriod D30 -Now $script:now -IngestionEnabled $Ingestion -SkippedWarnings $script:warn
            $h.Submitted | Should -Be $Submitted; $h.SkipReason | Should -BeExactly $SkipReason; $h.SubmitThrottled | Should -Be $Throttled
            if (-not $Submitted) { @($h.Slices).Count | Should -Be 0; @($h.Pending).Count | Should -Be 0 -Because 'a skipped lane hands on nothing for the drain' }
            $script:warn.Count | Should -Be 1
            $logged = @(Get-LoggedMessages 'WARN')
            $logged.Count | Should -Be 1; $logged[0] | Should -BeExactly $script:warn[0]
            foreach ($name in $Names) { $script:warn[0] | Should -Match $name }
            if ($Names -notcontains 'AuditLogsQuery\.Read\.All') { $script:warn[0] | Should -Not -Match 'AuditLogsQuery' -Because 'the permission hint belongs to a 403 alone' }
            $everyLine = @($script:warn) + @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message }) + @($global:LoaAuditTestCounter.console)
            $everyLine.Count | Should -BeGreaterThan 1 -Because 'a leak check over a single line proves little'
            foreach ($line in $everyLine) { $line | Should -Not -Match 'ZZ|graph\.microsoft|auditLog/|https?:|filter|LOA |2026|T\d\d:|query-?\d' }
            @($global:LoaAuditTestCounter.console).Count | Should -Be $(if ($Submitted) { 1 } else { 0 }) -Because 'only a run that goes on to the drain writes the summary line'
        }
        It 'writes no SkippedWarnings line and does not throw when the list is null, on <Path>' -ForEach $warningPaths {
            Install-ScriptedGraphMock $Steps
            { Start-AuditLogQueries -ReportPeriod D30 -Now $script:now -IngestionEnabled $Ingestion } | Should -Not -Throw
            @(Get-LoggedMessages 'WARN').Count | Should -Be 1 -Because 'the WARN line is written whatever the list is'
        }
        It 'words the first-submission 403 warning with its own sentence: the permission may be missing, and the drain''s sentence is not used (Task 6, plan revision 8a)' {
            Install-ScriptedGraphMock @(@{ Status = 403; RetryAfter = 0 })
            Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn | Out-Null
            $script:warn.Count | Should -Be 1
            $script:warn[0] | Should -BeExactly "Audit log - the powerapps search for slice 0 could not be submitted (HttpResponseException, status 403); $($script:startPermissionSentence), so no search was submitted and Power Apps, Power Automate and Copilot activity is not collected."
            $script:warn[0] | Should -Not -Match 'is granted|ThreatIntelligence' -Because 'nothing was accepted yet, so the drain''s sentence would be false here'
            @(Get-LoggedMessages 'WARN')[0] | Should -BeExactly $script:warn[0]
        }
        It 'adds its warning at the end of a list that already holds lines, and changes nothing else in it' {
            Install-ScriptedGraphMock @(@{ Status = 403; RetryAfter = 0 })
            $script:warn.Add('an earlier warning')
            Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn | Out-Null
            $script:warn.Count | Should -Be 2; $script:warn[0] | Should -BeExactly 'an earlier warning'; $script:warn[1] | Should -Match 'powerapps'
        }
        It 'writes one DarkGreen console line and one matching INFO line after a submitting run: <Case>' -ForEach @(
            @{ Case = 'D7, all submitted'; Period = 'D7'; Steps = @(@{ IdPrefix = 'query-' }); Line = 'Audit log: 3 search(es) submitted, 0 pending (7-day window)' }
            @{ Case = 'D180, capped at 40'; Period = 'D180'; Steps = @(@{ IdPrefix = 'query-' }); Line = 'Audit log: 40 search(es) submitted, 38 pending (180-day window)' }
            @{ Case = 'D7, throttled on the first search'; Period = 'D7'; Steps = @(@{ Status = 429; RetryAfter = 900 }); Line = 'Audit log: 0 search(es) submitted, 3 pending (7-day window)' }
            @{ Case = 'D7, a failure on the second search'; Period = 'D7'; Steps = @(@{ IdPrefix = 'query-' }, @{ Status = 400; RetryAfter = 0 }); Line = 'Audit log: 1 search(es) submitted, 1 pending (7-day window)' }
        ) {
            Install-ScriptedGraphMock $Steps
            Start-AuditLogQueries -ReportPeriod $Period -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn | Out-Null
            @($global:LoaAuditTestCounter.console).Count | Should -Be 1
            $global:LoaAuditTestCounter.console[0] | Should -BeExactly "    $Line"
            @(Get-LoggedMessages 'INFO').Count | Should -Be 1; @(Get-LoggedMessages 'INFO')[0] | Should -BeExactly $Line
            Should -Invoke Write-Host -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $ForegroundColor -eq 'DarkGreen' }
        }
    }

    Context 'the MaxInFlight the handle carries (Task 2a)' {
        It 'carries the value it was given: Start''s handle holds its MaxInFlight as an integer, the default 40 when none is given, on every path that returns a handle: <Case>' -ForEach @(
            @{ Case = 'submitting, given 7'; Ingestion = $true; Steps = @(@{ IdPrefix = 'query-' }); Arguments = @{ MaxInFlight = 7 }; Expected = 7 }
            @{ Case = 'submitting, the default'; Ingestion = $true; Steps = @(@{ IdPrefix = 'query-' }); Arguments = @{}; Expected = 40 }
            @{ Case = 'the lowest value, 1'; Ingestion = $true; Steps = @(@{ IdPrefix = 'query-' }); Arguments = @{ MaxInFlight = 1 }; Expected = 1 }
            @{ Case = 'the highest value, 50'; Ingestion = $true; Steps = @(@{ IdPrefix = 'query-' }); Arguments = @{ MaxInFlight = 50 }; Expected = 50 }
            @{ Case = 'ingestion off, given 12'; Ingestion = $false; Steps = @(@{ IdPrefix = 'query-' }); Arguments = @{ MaxInFlight = 12 }; Expected = 12 }
            @{ Case = 'a 403 on the first submission, given 50'; Ingestion = $true; Steps = @(@{ Status = 403; RetryAfter = 0 }); Arguments = @{ MaxInFlight = 50 }; Expected = 50 }
            @{ Case = 'a 400 on the first submission, the default'; Ingestion = $true; Steps = @(@{ Status = 400; RetryAfter = 0 }); Arguments = @{}; Expected = 40 }
            @{ Case = 'a throttle on the first submission, given 3'; Ingestion = $true; Steps = @(@{ Status = 429; RetryAfter = 900 }); Arguments = @{ MaxInFlight = 3 }; Expected = 3 }
        ) {
            Install-ScriptedGraphMock $Steps
            $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $Ingestion -SkippedWarnings $script:warn @Arguments
            $h.ContainsKey('MaxInFlight') | Should -BeTrue
            $h.MaxInFlight | Should -BeOfType [int]
            $h.MaxInFlight | Should -Be $Expected
        }
        It 'bounds its own submissions by the value it stores, so the drain and the step read one limit' {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod D30 -Now $script:now -IngestionEnabled $true -MaxInFlight 4 -SkippedWarnings $script:warn
            $h.MaxInFlight | Should -Be 4
            @($h.Slices | Where-Object Status -eq 'submitted').Count | Should -Be $h.MaxInFlight
        }
    }

    Context 'parameters and the module surface' {
        It 'rejects <Case> before any call' -ForEach @(
            @{ Case = 'a MaxInFlight of 0'; Arguments = @{ MaxInFlight = 0 } }, @{ Case = 'a MaxInFlight of 51'; Arguments = @{ MaxInFlight = 51 } }, @{ Case = 'a negative submit budget'; Arguments = @{ SubmitBudgetSeconds = -1 } }
        ) {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            { Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true @Arguments } | Should -Throw -ExpectedMessage '*Cannot validate argument on parameter*'
            $global:LoaAuditTestCounter.v | Should -Be 0
        }
        It 'exports Start-AuditLogQueries and keeps its helpers private' {
            $exported = (Get-Module AuditLogCollection).ExportedCommands
            $exported.ContainsKey('Start-AuditLogQueries') | Should -BeTrue
            foreach ($helper in 'Submit-AuditLogSlice', 'Get-AuditLogResponseId', 'Initialize-AuditLogHandle', 'Format-AuditLogSubmitProblem', 'Write-AuditLogSubmitWarning', 'Write-AuditLogSubmitSummary') {
                $exported.ContainsKey($helper) | Should -BeFalse -Because "$helper is a private helper"
                InModuleScope AuditLogCollection -Parameters @{ name = $helper } { param($name) [bool](Get-Command $name -ErrorAction SilentlyContinue) } | Should -BeTrue -Because "the pin must see $helper, which the module is expected to define"
            }
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 5: Complete-AuditLogQueries -- the drain: poll, submit the pending slices, page, aggregate, and the default result
# ---------------------------------------------------------------------------------------------------------------------
# The Graph helper is mocked in module scope by the fake router (Install-DrainRouter) and the real request wrapper sits above
# it, so the drain sees the wrapper's outcomes exactly as production does. Every mock reads GLOBAL fixtures only (harness H1,
# H2). The fake clock and the advancing sleep reach Complete-AuditLogQueries through $PSDefaultParameterValues (each value a
# block that RETURNS the scriptblock, plan revision 7a), so no call can fall back to the real clock. Write-Log, Write-Host and
# Write-Progress are captured in module scope. A query id the router knows is a key of $script:fake.Queries; a page list is a
# key of $script:fake.Records; a POST during the drain is answered "posted-<n>".

Describe 'Complete-AuditLogQueries' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }
    It 'drains three succeeded slices into a complete result with the profile and per-family observation' {
        foreach ($q in 'powerapps-0','flow-0','copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now.AddDays(-1))) })
        $script:fake.Records['flow-0'] = @(@{ value = @() }); $script:fake.Records['copilot-0'] = @(@{ value = @() })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('powerapps','flow','copilot') 1) -SkippedWarnings $script:warn
        $r.AuditLogLoaded | Should -BeTrue; $r.AuditLogComplete | Should -BeTrue; $r.AuditLogDaysRead | Should -Be 7
        $r.Families.powerapps.PipelineObserved | Should -BeTrue; $r.Families.flow.PipelineObserved | Should -BeFalse; $r.Families.flow.Loaded | Should -BeTrue
        $r.AuditLogProfile['u@x'].AppLaunches | Should -Be 1
    }
    It 'follows nextLink pages and counts a record repeated across pages once' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $rec = New-AuditRecord 'same' 'CreateFlow' 'u@x' $script:now
        $script:fake.Records['flow-0'] = @(@{ value = @($rec); '@odata.nextLink' = 'next' }, @{ value = @($rec) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 1; $r.Families.flow.RecordCount | Should -Be 1
    }
    It 'a slice whose second page fails keeps page-one positives: family Loaded, not Complete, DaysRead 0' {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'c' 'CopilotInteraction' 'u@x' $script:now.AddDays(-1) @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost='Teams'; Messages = @(@{ Id='1'; isPrompt=$true }) } })); '@odata.nextLink' = 'next' }, 'FAIL')
        $r = Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn
        $r.Families.copilot.Loaded | Should -BeTrue; $r.Families.copilot.Complete | Should -BeFalse; $r.Families.copilot.DaysRead | Should -Be 0
        $r.AuditLogLoaded | Should -BeTrue; $r.AuditLogProfile['u@x'].CopilotPrompts | Should -Be 1; $script:warn.Count | Should -Be 1
    }
    It 'a capped slice keeps positives and withholds zeros: family Complete false, DaysRead excludes it' {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $true }); $script:fake.Queries['copilot-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'c' 'CopilotInteraction' 'u@x' $script:now.AddDays(-10) @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost='Teams' } })) }); $script:fake.Records['copilot-1'] = @(@{ value = @() })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('copilot') 2) -SkippedWarnings $script:warn
        $r.Families.copilot.Complete | Should -BeFalse; $r.Families.copilot.DaysRead | Should -Be 7; $r.AuditLogComplete | Should -BeFalse; $r.AuditLogProfile['u@x'].CopilotInteractions | Should -Be 1
    }
    It 'polls a running slice, sleeping PollSeconds, until it succeeds' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }, @{ status = 'running' }, @{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['flow-0'] = @(@{ value = @() })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -PollSeconds 10 -SkippedWarnings $script:warn -Clock $global:LoaAuditDrainClock -Sleep $global:LoaAuditTestAdvance
        $r.Families.flow.Complete | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(10,10)
    }
    It 'stops at the deadline: a still-running slice leaves its family unloaded and the drained ones intact' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['flow-0'] = @(@{ value = @() })
        $script:fake.Queries['copilot-0'] = @(@{ status = 'running' }) * 1000
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow','copilot') 1) -WaitMinutes 1 -PollSeconds 20 -SkippedWarnings $script:warn -Clock $global:LoaAuditDrainClock -Sleep $global:LoaAuditTestAdvance
        $r.Families.flow.Complete | Should -BeTrue; $r.Families.copilot.Complete | Should -BeFalse; $r.Families.copilot.Loaded | Should -BeFalse
        $r.AuditLogLoaded | Should -BeTrue; $r.AuditLogComplete | Should -BeFalse; $script:warn.Count | Should -Be 1
    }
    It 'submits pending slices newest first: the next pending slice is always the most recent one left' {
        $h = New-Handle @('flow') 3; foreach ($i in 1, 2) { $h.Slices[$i].QueryId = $null; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[1], $h.Slices[2])
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['flow-0'] = @(@{ value = @() })
        foreach ($q in 'posted-1', 'posted-2') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records[$q] = @(@{ value = @() }) }
        Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn | Out-Null
        $script:fake.Posts | Should -Be 2
        @($script:fake.PostedBodies | ForEach-Object { $_.filterEndDateTime }) | Should -Be @($h.Slices[1].EndUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture), $h.Slices[2].EndUtc.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)) -Because 'pending slices are submitted newest first'
    }
    It 'submits pending slices as earlier ones reach a terminal state' {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = $null; $h.Slices[1].Status = 'pending'; $h.Pending = @($h.Slices[1])
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['flow-0'] = @(@{ value = @() })
        $script:fake.Queries['posted-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['posted-1'] = @(@{ value = @() })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.Posts | Should -Be 1; $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'the drain honours the handle''s not-before time: waits for it inside the deadline, skips submission beyond it' {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = $null; $h.Slices[1].Status = 'pending'; $h.Pending = @($h.Slices[1]); $h.NotBeforeUtc = $script:now.AddSeconds(30)
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['flow-0'] = @(@{ value = @() })
        $script:fake.Queries['posted-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records['posted-1'] = @(@{ value = @() })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn -Clock $global:LoaAuditDrainClock -Sleep $global:LoaAuditTestAdvance
        $script:fake.Posts | Should -Be 1; $global:LoaAuditTestSleeps | Should -Contain 30; $r.Families.flow.Complete | Should -BeTrue
        $h2 = New-Handle @('flow') 2; $h2.Slices[1].QueryId = $null; $h2.Slices[1].Status = 'pending'; $h2.Pending = @($h2.Slices[1]); $h2.NotBeforeUtc = $script:now.AddMinutes(30)
        $script:fake.Posts = 0; $global:LoaAuditTestClock.T = $script:now
        $r2 = Complete-AuditLogQueries -Handle $h2 -WaitMinutes 1 -SkippedWarnings $script:warn -Clock $global:LoaAuditDrainClock -Sleep $global:LoaAuditTestAdvance
        $script:fake.Posts | Should -Be 0; $r2.Families.flow.Complete | Should -BeFalse
    }
    It 'a failed query marks its family incomplete and unloaded, and the run continues' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'failed' })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.Loaded | Should -BeFalse; $r.AuditLogLoaded | Should -BeFalse
    }
    It 'zero records in every family with ingestion unread reads unread, not zero' {
        foreach ($q in 'powerapps-0','flow-0','copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records[$q] = @(@{ value = @() }) }
        $h = New-Handle @('powerapps','flow','copilot') 1; $h.IngestionEnabled = $null
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.AuditLogLoaded | Should -BeFalse; $r.SkipReason | Should -Be 'no-records-unverified'
    }
    It 'zero records in every family with ingestion confirmed stays loaded (a quiet tenant is a measurement)' {
        foreach ($q in 'powerapps-0','flow-0','copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Records[$q] = @(@{ value = @() }) }
        $h = New-Handle @('powerapps','flow','copilot') 1; $h.IngestionEnabled = $true
        (Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn).AuditLogLoaded | Should -BeTrue
    }
    It 'calls -Observe for every unique returned record before classification, with family, operation, host, hasMessages, identityFamily, identitySource, identityForm, licenceCategory and actorCategory only' {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'z' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost='Teams'; Messages=@(@{ Id='1'; isPrompt=$true }) } }), (New-AuditRecord 'z' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost='Teams' } }), (New-AuditRecord 'y' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost='Teams' } } 'system')) })
        $seen = [System.Collections.Generic.List[object]]::new()
        Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -Observe { $seen.Add(@($args)) } | Out-Null
        $seen.Count | Should -Be 2 -Because 'the duplicate id is observed once and the system-actor record is observed although it counts nothing'
        $seen[0].Count | Should -Be 9
        $seen[0] | Should -Be @('copilot','CopilotInteraction','Teams',$true,'absent','','','missing','eligible human actor')
    }
    It 'an unfamiliar Power Apps operation is observed and counted as returned, and adds no launch' {
        $script:fake.Queries['powerapps-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'u1' 'AppLaunched' 'u@x' $script:now)) })
        $seen = [System.Collections.Generic.List[object]]::new()
        $r = Complete-AuditLogQueries -Handle (New-Handle @('powerapps') 1) -Observe { param($f,$o,$h,$m) $seen.Add(@($f,$o,$h,$m)) }
        $seen[0][1] | Should -Be 'AppLaunched'; $r.Families.powerapps.ReturnedCount | Should -Be 1; $r.Families.powerapps.PipelineObserved | Should -BeTrue
        $r.AuditLogProfile.ContainsKey('u@x') | Should -BeFalse
    }
    It 'never writes a resource name, URL, thread id or UPN to the log, console or SkippedWarnings, on the success and the failure path' {
        Mock Write-Log {} -ModuleName AuditLogCollection; Mock Write-Host {} -ModuleName AuditLogCollection
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'z' 'CopilotInteraction' 'leak-ZZ@x' $script:now @{ CopilotEventData = @{ AppHost='Teams'; ThreadId='thread-ZZ'; AccessedResources=@(@{ Name='secret-ZZ.docx'; SiteUrl='https://zz.example' }) } })); '@odata.nextLink' = 'https://graph/next?token=ZZ' }, 'FAIL')
        Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn | Out-Null
        Should -Invoke Write-Log -ModuleName AuditLogCollection -Times 0 -ParameterFilter { $Message -match 'ZZ' }
        Should -Invoke Write-Host -ModuleName AuditLogCollection -Times 0 -ParameterFilter { $Object -match 'ZZ' }
        ($script:warn -join "`n") | Should -Not -Match 'ZZ'; $script:warn.Count | Should -BeGreaterThan 0
    }
}
Describe 'Get-AuditLogDefaultResult' {
    It 'carries every key of the drained result at its default' {
        $d = Get-AuditLogDefaultResult
        $d.AuditLogLoaded | Should -BeFalse; $d.AuditLogComplete | Should -BeTrue; $d.AuditLogDaysRead | Should -Be 0; $d.SkipReason | Should -Be 'SkipAuditLog'
        foreach ($f in 'powerapps','flow','copilot') { $d.Families[$f].Loaded | Should -BeFalse; $d.Families[$f].Complete | Should -BeTrue; $d.Families[$f].PipelineObserved | Should -BeFalse; $d.Families[$f].DaysRead | Should -Be 0; $d.Families[$f].RecordCount | Should -Be 0; $d.Families[$f].ReturnedCount | Should -Be 0 }
        $d.AuditLogProfile.Count | Should -Be 0
    }
}


# ---------------------------------------------------------------------------------------------------------------------
# Task 5, beyond the plan's Its: the pending slices the drain submits itself (brief decisions 1, 2 and 3)
# ---------------------------------------------------------------------------------------------------------------------

Describe 'Complete-AuditLogQueries -- the pending slices the drain submits itself' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'submits a pending slice picked by its Status, whatever kind of blank its QueryId is: <Case>' -ForEach @(
        @{ Case = 'an empty string, as Start leaves it'; Blank = '' }
        @{ Case = 'null, as a hand-built handle may hold it'; Blank = $null }
    ) {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = $Blank; $h.Slices[1].Status = 'pending'; $h.Pending = @($h.Slices[1])
        foreach ($q in 'flow-0', 'posted-1') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.Posts | Should -Be 1
        $h.Slices[1].Status | Should -BeExactly 'submitted'; $h.Slices[1].QueryId | Should -BeExactly 'posted-1'
        @($h.Pending).Count | Should -Be 0
        $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'trusts the Status of each slice, not the handle''s Pending list: <Case>' -ForEach @(
        @{ Case = 'a pending slice missing from Pending is submitted'; Status = 'pending'; Listed = $false; Posts = 1 }
        @{ Case = 'a not-submitted slice listed in Pending is not'; Status = 'not-submitted'; Listed = $true; Posts = 0 }
    ) {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = ''; $h.Slices[1].Status = $Status; $h.Pending = @(); if ($Listed) { $h.Pending = @($h.Slices[1]) }
        foreach ($q in 'flow-0', 'posted-1') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn | Out-Null
        $script:fake.Posts | Should -Be $Posts
    }
    It 'neither submits nor polls a slice whose Status is <Case>, whatever its QueryId' -ForEach @(
        @{ Case = 'something else'; Status = 'weird' }, @{ Case = 'blank'; Status = '' }, @{ Case = 'null'; Status = $null }
    ) {
        $h = New-Handle @('flow') 2; $h.Slices[1].Status = $Status
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 0
        @($script:fake.PollLog | ForEach-Object { $_.Id }) | Should -Be @('flow-0')
        $r.Families.flow.SliceCount | Should -Be 2; $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse
    }
    It 'ignores what is no slice: an entry that is no hashtable, a family it does not know, and a not-before time that is no date' {
        $h = New-Handle @('flow') 1
        $h.Slices = @($h.Slices[0], 'not-a-slice', $null, @{ Family = 'sharepoint'; Index = 0; StartUtc = $script:now.AddDays(-7); EndUtc = $script:now; QueryId = ''; Status = 'pending' })
        $h.NotBeforeUtc = 'soon'
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 0
        $r.Families.flow.SliceCount | Should -Be 1; $r.Families.flow.Complete | Should -BeTrue
        @($r.Families.Keys | Sort-Object) | Should -Be @('copilot', 'flow', 'powerapps')
        $script:warn.Count | Should -Be 0
        $h.Slices[3].Status | Should -BeExactly 'pending' -Because 'a slice of a family the drain does not know is left exactly as it was found'
        @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed })[0].Status | Should -BeExactly '1 of 1 slice(s) finished, 0 running, 0 waiting to be submitted' -Because 'what is no slice is not counted'
    }
    It 'does not submit a slice marked not-submitted, although its QueryId is as blank as a pending one''s' {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = ''; $h.Slices[1].Status = 'not-submitted'
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 0
        $h.Slices[1].Status | Should -BeExactly 'not-submitted'
        $r.Families.flow.SliceCount | Should -Be 2; $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not submitted'
    }
    It 'never polls a slice listed as submitted without a search id: it reads as not submitted' {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = ''
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        @($script:fake.PollLog | ForEach-Object { $_.Id }) | Should -Be @('flow-0')
        $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse
        $script:warn[0] | Should -Match '1 not submitted'
    }
    It 'keeps at most 40 searches in flight: of 78 pending slices it submits the first 40 when none of them finishes' {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 26
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'running' }
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        @($h.Slices).Count | Should -Be 78
        $script:fake.Posts | Should -Be 40; $script:fake.MaxOpen | Should -Be 40
        @($h.Slices | Select-Object -First 40 | Where-Object { $_.Status -ne 'submitted' }).Count | Should -Be 0 -Because 'the first 40 of the handle''s order, newest slice first, are the ones submitted'
        @($h.Slices | Select-Object -Skip 40 | Where-Object { $_.Status -ne 'pending' }).Count | Should -Be 0
        @($h.Pending).Count | Should -Be 38
        $r.AuditLogComplete | Should -BeFalse
    }
    # ---- Task 2a: the drain keeps at most Handle.MaxInFlight searches in flight (40 when the handle names none) -------------------
    It 'keeps at most Handle.MaxInFlight searches in flight: MaxInFlight 2 and five pending slices, none finishing, POST two' {
        $h = New-Handle @('flow') 5; $h.MaxInFlight = 2
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'running' }
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        $script:fake.Posts | Should -Be 2 -Because 'never more than two POSTed before a slice ends'; $script:fake.MaxOpen | Should -Be 2
        @($h.Slices | Where-Object Status -eq 'submitted').Count | Should -Be 2; @($h.Slices | Where-Object Status -eq 'pending').Count | Should -Be 3
        @($h.Pending).Count | Should -Be 3
        @($h.Slices | Select-Object -First 2 | Where-Object { $_.Status -ne 'submitted' }).Count | Should -Be 0 -Because 'the newest two, in the handle''s order'
        $r.Families.flow.Complete | Should -BeFalse
    }
    It 'submits the next pending slice as a search ends, never more than Handle.MaxInFlight open at once: a limit of <Limit>' -ForEach @(
        @{ Limit = 1; MostOpen = 1 }, @{ Limit = 2; MostOpen = 2 }, @{ Limit = 3; MostOpen = 3 }, @{ Limit = 7; MostOpen = 5 }
    ) {
        $h = New-Handle @('flow') 5; $h.MaxInFlight = $Limit
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'succeeded'; isRecordCountLimitExceeded = $false }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.Posts | Should -Be 5; $script:fake.MaxOpen | Should -Be $MostOpen
        $r.Families.flow.SlicesDrained | Should -Be 5; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'reads the whole range 1 to 50 of Handle.MaxInFlight as given: <Limit>' -ForEach @(@{ Limit = 1 }, @{ Limit = 50 }) {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 26; $h.MaxInFlight = $Limit
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'running' }
        Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn | Out-Null
        $script:fake.Posts | Should -Be $Limit; $script:fake.MaxOpen | Should -Be $Limit
    }
    It 'reads 40 when the handle carries no MaxInFlight, or one that is not an integer from 1 to 50: <Case>' -ForEach @(
        @{ Case = 'no MaxInFlight key'; Has = $false; Value = $null }
        @{ Case = 'a null'; Has = $true; Value = $null }
        @{ Case = 'zero'; Has = $true; Value = 0 }
        @{ Case = 'a negative number'; Has = $true; Value = -3 }
        @{ Case = '51'; Has = $true; Value = 51 }
        @{ Case = 'a huge number'; Has = $true; Value = 2147483647 }
        @{ Case = 'text that is not a number'; Has = $true; Value = 'many' }
        @{ Case = 'the text 5'; Has = $true; Value = '5' }
        @{ Case = 'a fraction'; Has = $true; Value = 2.5 }
        @{ Case = 'a double that is a whole number'; Has = $true; Value = 2.0 }
        @{ Case = 'a boolean'; Has = $true; Value = $true }
        @{ Case = 'a list'; Has = $true; Value = @(2) }
    ) {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 26
        if ($Has) { $h.MaxInFlight = $Value }
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'running' }
        Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn | Out-Null
        $script:fake.Posts | Should -Be 40; $script:fake.MaxOpen | Should -Be 40
    }
    It 'reads a MaxInFlight held as a long within the range as the integer it is' {
        $h = New-Handle @('flow') 5; $h.MaxInFlight = 3L
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'running' }
        Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn | Out-Null
        $script:fake.Posts | Should -Be 3
    }
    It 'counts the searches Start submitted among those in flight: a handle with two submitted slices and MaxInFlight 3 gets one more submission' {
        $h = New-Handle @('flow') 4; $h.MaxInFlight = 3
        foreach ($i in 2, 3) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[2], $h.Slices[3])
        $script:fake.DefaultQuery = @{ status = 'running' }
        Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn | Out-Null
        $script:fake.Posts | Should -Be 1; @($h.Slices | Where-Object Status -eq 'submitted').Count | Should -Be 3; @($h.Pending).Count | Should -Be 1
    }
    It 'submits the next pending slice as each search finishes: all 78 are read, never more than 40 are open, in the handle''s order' {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 26
        foreach ($s in $h.Slices) { $s.QueryId = ''; $s.Status = 'pending' }; $h.Pending = @($h.Slices)
        $script:fake.DefaultQuery = @{ status = 'succeeded'; isRecordCountLimitExceeded = $false }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.Posts | Should -Be 78; $script:fake.MaxOpen | Should -BeLessOrEqual 40; $script:fake.MaxOpen | Should -BeGreaterThan 1
        $inHandleOrder = @($h.Slices | ForEach-Object { 'LOA {0} {1}' -f $_.Family, $_.StartUtc.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture) })
        @($script:fake.PostedBodies | ForEach-Object { $_.displayName }) | Should -Be $inHandleOrder
        $r.AuditLogComplete | Should -BeTrue; $r.AuditLogDaysRead | Should -Be 180; $r.AuditLogWindowDays | Should -Be 180
        foreach ($f in 'powerapps', 'flow', 'copilot') { $r.Families[$f].SliceCount | Should -Be 26; $r.Families[$f].SlicesDrained | Should -Be 26 }
    }
    It 'a throttled pending submission carries its not-before time: no new attempt before it, while the accepted searches are still read' {
        $h = New-Handle @('flow') 3; foreach ($i in 1, 2) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[1], $h.Slices[2])
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }) * 8 + @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        foreach ($q in 'posted-1', 'posted-2') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.PostScript = @(1..6 | ForEach-Object { @{ Status = 503; RetryAfter = 0 } })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 8 -Because 'six attempts that fail with 503, which is the wrapper''s limit, then the two slices'
        @($global:LoaAuditTestSleeps | Select-Object -First 5) | Should -Be @(2, 4, 8, 16, 32) -Because 'the wrapper''s own back-off between its six attempts'
        $lastFailure = $script:fake.PostTimes[5]; $carried = $lastFailure.AddSeconds(64)
        $script:fake.PostTimes[6] | Should -BeGreaterOrEqual $carried -Because 'the wrapper handed back "try again after 64 s"; the drain carries it to the next submission and makes none before'
        @($script:fake.PollLog | Where-Object { $_.Id -eq 'flow-0' -and $_.At -gt $lastFailure -and $_.At -lt $carried }).Count | Should -BeGreaterThan 0 -Because 'the searches already accepted are read while the submission waits'
        $script:fake.Posts | Should -Be 2
        @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'submitted', 'submitted'); @($h.Slices | ForEach-Object QueryId) | Should -Be @('flow-0', 'posted-1', 'posted-2')
        $r.Families.flow.SlicesDrained | Should -Be 3; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'a throttle that points past the drain deadline closes submission: the rest stay pending, their family incomplete, and nothing sleeps for it' {
        $h = New-Handle @('flow') 3; foreach ($i in 1, 2) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[1], $h.Slices[2])
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 600 })
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 1 -Because 'one attempt, a 429 asking for 600 s inside a 60 s drain, and no second submission'
        @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'pending', 'pending')
        @($h.Pending).Count | Should -Be 2
        [object]::ReferenceEquals($h.Pending[0], $h.Slices[1]) | Should -BeTrue -Because 'Pending stays the very objects Slices lists'; [object]::ReferenceEquals($h.Pending[1], $h.Slices[2]) | Should -BeTrue
        $r.Families.flow.SliceCount | Should -Be 3; $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse
        $global:LoaAuditTestSleeps | Should -Not -Contain 600
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '2 not submitted'
    }
    It 'a pending submission that fails for good marks that slice not-submitted, and the next pending slice is still submitted' {
        $h = New-Handle @('flow') 3; foreach ($i in 1, 2) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[1], $h.Slices[2])
        foreach ($q in 'flow-0', 'posted-1') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.PostScript = @(@{ Status = 400; RetryAfter = 0 })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 2; $script:fake.Posts | Should -Be 1
        @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'not-submitted', 'submitted')
        $h.Slices[1].QueryId | Should -BeExactly ''; $h.Slices[2].QueryId | Should -BeExactly 'posted-1'
        @($h.Pending).Count | Should -Be 0
        $r.Families.flow.SliceCount | Should -Be 3; $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.Loaded | Should -BeTrue
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not submitted'
    }
    It 'keeps reading the accepted searches while a pending submission waits for the handle''s not-before time' {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = ''; $h.Slices[1].Status = 'pending'; $h.Pending = @($h.Slices[1]); $h.NotBeforeUtc = $script:now.AddSeconds(25)
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }, @{ status = 'running' }, @{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Queries['posted-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $global:LoaAuditTestSleeps | Should -Be @(10, 10, 5, 10) -Because 'two poll intervals while flow-0 runs, the last 5 s up to the not-before time, then one poll interval for the new search'
        $script:fake.PostTimes[0] | Should -Be $script:now.AddSeconds(25)
        @($script:fake.PollLog | Where-Object { $_.Id -eq 'flow-0' }).Count | Should -Be 3
        $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'submits the next pending slice as soon as a search ends, before the next running search is polled' {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 14
        foreach ($i in 40, 41) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[40], $h.Slices[41])
        $script:fake.DefaultQuery = @{ status = 'succeeded'; isRecordCountLimitExceeded = $false }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $log = @($script:fake.CallLog)
        $firstPost = $log.IndexOf('POST')
        $firstPost | Should -BeGreaterThan 0 -Because '40 searches are in flight, so nothing is submitted before one ends'
        $log[$firstPost - 1] | Should -Be 'page:powerapps-0' -Because 'the first search to end frees the place'
        $log[$firstPost + 1] | Should -Be 'poll:flow-0' -Because 'the submission comes before the second running search is polled'
        $script:fake.Posts | Should -Be 2; $r.AuditLogComplete | Should -BeTrue
    }
    It 'drains a real handle whose first submission was throttled: it waits for the not-before time, submits all three newest first and reads them' {
        $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 130 })
        $h = Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance
        $h.Submitted | Should -BeTrue; $h.SubmitThrottled | Should -BeTrue; $h.NotBeforeUtc | Should -Be $script:now.AddSeconds(130)
        @($h.Slices | ForEach-Object Status) | Should -Be @('pending', 'pending', 'pending'); @($h.Slices | ForEach-Object QueryId) | Should -Be @('', '', '')
        $warningsFromStart = $script:warn.Count
        foreach ($q in 'posted-1', 'posted-2', 'posted-3') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['posted-1'] = @(@{ value = @((New-AuditRecord 'launch-1' 'LaunchPowerApp' 'u@x' $script:now.AddDays(-2) @{ AppName = 'A' })) })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $global:LoaAuditTestSleeps | Should -Contain 130 -Because 'the wrapper waited for the handle''s not-before time before the first submission of the drain'
        $script:fake.PostTimes[1] | Should -Be $script:now.AddSeconds(130)
        @($h.Slices | ForEach-Object Status) | Should -Be @('submitted', 'submitted', 'submitted'); @($h.Slices | ForEach-Object QueryId) | Should -Be @('posted-1', 'posted-2', 'posted-3')
        @($h.Slices | ForEach-Object Family) | Should -Be @('powerapps', 'flow', 'copilot'); @($h.Pending).Count | Should -Be 0
        $r.AuditLogLoaded | Should -BeTrue; $r.AuditLogComplete | Should -BeTrue; $r.AuditLogDaysRead | Should -Be 7
        $r.AuditLogProfile['u@x'].AppLaunches | Should -Be 1
        $script:warn.Count | Should -Be $warningsFromStart -Because 'the drain read everything, so it adds no warning to the one Start wrote'
    }
}


# ---------------------------------------------------------------------------------------------------------------------
# Task 5, beyond the plan's Its: polling, paging and the deadline (brief decision 4: a throttled or failed poll or page is an
# outcome, never an exception). The rules chosen where the plan is silent are stated in the module's docstring and pinned here.
# ---------------------------------------------------------------------------------------------------------------------

Describe 'Complete-AuditLogQueries -- polling, paging and the deadline' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    # ---- Task 2a, the poll permission (owner decision 2026-10-18; wording revised in Task 6, plan revision 8a) -----------------------
    # Learn's "Get auditLogQuery" page names ThreatIntelligence.Read.All for the poll while the other three pages name the
    # AuditLogsQuery permissions. AuditLogsQuery.Read.All stays the sole added permission. A poll or a page is refused AFTER the search was
    # accepted, so that permission is evidently granted: the family's warning says so with a sentence of its own (once per family),
    # never with Start's "may be missing", and fails safe: the slice ends, the family is not fully read, nothing becomes zero. Any other
    # failure keeps the wording it had.
    It 'names the permission when a poll answers 403: once per family, the same text in the log and in SkippedWarnings, and for no other failure of a poll: <Case>' -ForEach @(
        @{ Case = 'a 403 on both polls of a family'; Answers = @(@{ HttpStatus = 403 }, @{ HttpStatus = 403 }); Hint = $true }
        @{ Case = 'a 403 on one poll and a 404 on the other'; Answers = @(@{ HttpStatus = 404 }, @{ HttpStatus = 403 }); Hint = $true }
        @{ Case = 'a 401 on both polls'; Answers = @(@{ HttpStatus = 401 }, @{ HttpStatus = 401 }); Hint = $false }
        @{ Case = 'a 404 on both polls'; Answers = @(@{ HttpStatus = 404 }, @{ HttpStatus = 404 }); Hint = $false }
        @{ Case = 'a 400 on both polls'; Answers = @(@{ HttpStatus = 400 }, @{ HttpStatus = 400 }); Hint = $false }
        @{ Case = 'a 500 on both polls that outlasts the wrapper''s attempts'; Answers = @(@{ HttpStatus = 500 }, @{ HttpStatus = 500 }); Hint = $false }
        @{ Case = 'a 429 on both polls whose Retry-After points past the deadline'; Answers = @(@{ HttpStatus = 429; RetryAfter = 5000 }, @{ HttpStatus = 429; RetryAfter = 5000 }); Hint = $false }
    ) {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @($Answers[0]); $script:fake.Queries['flow-1'] = @($Answers[1])
        Complete-AuditLogQueries -Handle $h -WaitMinutes 2 -SkippedWarnings $script:warn | Out-Null
        $script:warn.Count | Should -Be 1 -Because 'one warning per family, however many of its slices were refused'
        $script:warn[0] | Should -Match '^Audit log - the flow searches were not read completely: 0 of 2 slice\(s\) fully read'
        $mentions = [regex]::Matches($script:warn[0], [regex]::Escape($script:drainPermissionSentence)).Count
        $mentions | Should -Be $(if ($Hint) { 1 } else { 0 })
        $script:warn[0] | Should -Not -Match 'may be missing' -Because 'the search was accepted before the poll was refused, so the permission is not missing'
        $logged = @(Get-LoggedMessages 'WARN'); $logged.Count | Should -Be 1; $logged[0] | Should -BeExactly $script:warn[0]
    }
    It 'names the permission when a page answers 403: once per family, and for no other failure of a page: <Case>' -ForEach @(
        @{ Case = 'a 403 on the first page'; Pages = @(@{ HttpStatus = 403 }); Hint = $true }
        @{ Case = 'a 403 on a later page, after a page that was read'; Pages = @('FIRST', @{ HttpStatus = 403 }); Hint = $true }
        @{ Case = 'a 401 on the first page'; Pages = @(@{ HttpStatus = 401 }); Hint = $false }
        @{ Case = 'a 500 on the first page that outlasts the wrapper''s attempts'; Pages = @(@{ HttpStatus = 500 }); Hint = $false }
        @{ Case = 'a 500 on a later page'; Pages = @('FIRST', 'FAIL'); Hint = $false }
        @{ Case = 'a 429 on the first page whose Retry-After points past the deadline'; Pages = @(@{ HttpStatus = 429; RetryAfter = 5000 }); Hint = $false }
        @{ Case = 'an answer that is not a page'; Pages = @($null); Hint = $false }
    ) {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $first = @{ value = @((New-AuditRecord 'pg1' 'CreateFlow' 'u@x' $script:now.AddDays(-1))); '@odata.nextLink' = 'next' }
        $script:fake.Records['flow-0'] = @($Pages | ForEach-Object { if ($_ -is [string] -and $_ -ceq 'FIRST') { $first } else { $_ } })
        if ($Pages.Count -eq 1 -and $null -eq $Pages[0]) { $script:fake.Records['flow-0'] = @($null) }
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null
        $script:warn.Count | Should -Be 1
        $script:warn[0] | Should -Match '^Audit log - the flow searches were not read completely: 0 of 1 slice\(s\) fully read \(1 only partly read\);'
        ([regex]::Matches($script:warn[0], [regex]::Escape($script:drainPermissionSentence)).Count) | Should -Be $(if ($Hint) { 1 } else { 0 })
        $script:warn[0] | Should -Not -Match 'may be missing' -Because 'the search was accepted before the page was refused, so the permission is not missing'
        $logged = @(Get-LoggedMessages 'WARN'); $logged.Count | Should -Be 1; $logged[0] | Should -BeExactly $script:warn[0]
    }
    It 'words the drain''s 403 sentence after the causes and before the lower-bound sentence, and keeps it apart from Start''s first-submission sentence' {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @(@{ HttpStatus = 403 }); $script:fake.Queries['flow-1'] = @(@{ HttpStatus = 403 })
        Complete-AuditLogQueries -Handle $h -WaitMinutes 2 -SkippedWarnings $script:warn | Out-Null
        $script:warn[0] | Should -BeExactly 'Audit log - the flow searches were not read completely: 0 of 2 slice(s) fully read (2 search(es) failed); refused with status 403 after the search was accepted, so AuditLogsQuery.Read.All is granted (Microsoft''s page for reading a search''s status names ThreatIntelligence.Read.All, which this audit does not request); counts already read are kept as lower bounds and a missing count is not read as zero.'
        $script:warn[0] | Should -Not -Match 'may be missing' -Because 'Start''s sentence belongs to a refusal before any search was accepted'
        $global:LoaAuditTestCounter.logs.Clear(); $script:warn.Clear()
        Install-ScriptedGraphMock @(@{ Status = 403; RetryAfter = 0 })
        Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance | Out-Null
        $script:warn[0] | Should -Match "; $([regex]::Escape($script:startPermissionSentence)), so no search was submitted" -Because 'Start''s first-submission 403 keeps its own sentence'
        $script:warn[0] | Should -Not -Match 'is granted|ThreatIntelligence' -Because 'nothing was accepted yet, so the drain''s sentence would be false here'
    }
    It 'gives the hint to the family whose search was refused and to no other: a poll 403 on one family, a page 403 on another, a 500 on a third' {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 2
        $script:fake.Queries['powerapps-0'] = @(@{ HttpStatus = 403 }); $script:fake.Queries['powerapps-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Queries['flow-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'mx1' 'CreateFlow' 'u@x' $script:now)); '@odata.nextLink' = 'next' }, @{ HttpStatus = 403 })
        $script:fake.Queries['copilot-0'] = @(@{ HttpStatus = 500 }); $script:fake.Queries['copilot-1'] = @(@{ HttpStatus = 500 })
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 2 -SkippedWarnings $script:warn
        $script:warn.Count | Should -Be 3
        $script:warn[0] | Should -Match '^Audit log - the powerapps searches'; $script:warn[0] | Should -Match ([regex]::Escape($script:drainPermissionSentence))
        $script:warn[1] | Should -Match '^Audit log - the flow searches'; $script:warn[1] | Should -Match ([regex]::Escape($script:drainPermissionSentence))
        $script:warn[2] | Should -Match '^Audit log - the copilot searches'; $script:warn[2] | Should -Not -Match 'AuditLogsQuery'
        foreach ($line in $script:warn) { ([regex]::Matches($line, 'AuditLogsQuery').Count) | Should -BeLessOrEqual 1 }
        $r.Families.powerapps.Complete | Should -BeFalse; $r.Families.flow.Complete | Should -BeFalse; $r.Families.copilot.Complete | Should -BeFalse
        $r.Families.flow.Loaded | Should -BeTrue -Because 'a 403 on a later page keeps what the earlier page held'
        $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 1 -Because 'a refused page is a lower bound, never a zero'
    }
    It 'writes the drain''s 403 sentence to the log even when no SkippedWarnings list is given, and nothing else of the refused request' {
        $script:fake.Queries['flow-0'] = @(@{ HttpStatus = 403 })
        { Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) | Out-Null } | Should -Not -Throw
        $logged = @(Get-LoggedMessages 'WARN'); $logged.Count | Should -Be 1
        $logged[0] | Should -BeExactly "Audit log - the flow searches were not read completely: 0 of 1 slice(s) fully read (1 search(es) failed); $($script:drainPermissionSentence); counts already read are kept as lower bounds and a missing count is not read as zero."
        $logged[0] | Should -Not -Match 'https?:|graph\.microsoft|auditLog/|flow-0|Forbidden' -Because 'the sentence names the status by design; nothing else of the refused request may reach the log'
    }
    It 'a poll that is throttled is not repeated before its not-before time; the slice is then read' {
        $script:fake.Queries['flow-0'] = @(1..6 | ForEach-Object { @{ HttpStatus = 503 } }) + @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now.AddDays(-1))) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $script:fake.PollLog.Count | Should -Be 7 -Because 'six attempts that fail with 503 (the wrapper''s limit), then one poll after the not-before time'
        $carried = $script:fake.PollLog[5].At.AddSeconds(64)
        $script:fake.PollLog[6].At | Should -BeGreaterOrEqual $carried -Because 'the wrapper handed back "try again after 64 s" and the slice is not polled before it'
        $global:LoaAuditTestSleeps | Should -Be @(2, 4, 8, 16, 32, 64) -Because 'after the throttled poll the only slice is gated, so the drain sleeps straight to its not-before time'
        $r.Families.flow.Complete | Should -BeTrue; $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 1
    }
    It 'a slice whose poll is throttled past the deadline reads as not finished, and the drain does not sleep for it' {
        $script:fake.Queries['flow-0'] = @(@{ HttpStatus = 429; RetryAfter = 5000 })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $script:fake.PollLog.Count | Should -Be 1
        $global:LoaAuditTestSleeps.Count | Should -Be 0
        $r.Families.flow.Loaded | Should -BeFalse; $r.Families.flow.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not finished in time'
    }
    It 'a poll that fails for good ends that slice as failed, without a retry, and the other slices go on' {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @(@{ HttpStatus = 404 })
        $script:fake.Queries['flow-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PollCounts['flow-0'] | Should -Be 1; $global:LoaAuditTestSleeps.Count | Should -Be 0
        $r.Families.flow.SliceCount | Should -Be 2; $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.Loaded | Should -BeTrue
        $script:warn[0] | Should -Match '1 search\(es\) failed'
    }
    It 'reads a search that ended <Status> as failed at once, without waiting for the deadline' -ForEach @(
        @{ Status = 'failed' }, @{ Status = 'cancelled' }, @{ Status = 'FAILED' }
    ) {
        $script:fake.Queries['flow-0'] = @(@{ status = $Status })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $script:fake.PollCounts['flow-0'] | Should -Be 1; $global:LoaAuditTestSleeps.Count | Should -Be 0
        $r.Families.flow.Loaded | Should -BeFalse; $r.Families.flow.Complete | Should -BeFalse
        $script:warn[0] | Should -Match '1 search\(es\) failed'
    }
    It 'keeps a slice in flight until the deadline when its answer is <Case>, then reads it as not finished' -ForEach @(
        @{ Case = 'a status the service may add later'; Answer = @{ status = 'unknownFutureValue' } }
        @{ Case = 'a status this code does not know'; Answer = @{ status = 'queued' } }
        @{ Case = 'an answer without a status'; Answer = @{ id = 'flow-0' } }
        @{ Case = 'a status that is not text'; Answer = @{ status = 7 } }
        @{ Case = 'notStarted'; Answer = @{ status = 'notStarted' } }
    ) {
        $script:fake.Queries['flow-0'] = @($Answer)
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -WaitMinutes 1 -SkippedWarnings $script:warn
        $script:fake.PollCounts['flow-0'] | Should -BeGreaterThan 2
        $r.Families.flow.Loaded | Should -BeFalse; $r.Families.flow.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not finished in time'
    }
    It 'reads a poll answer that is <Case>' -ForEach @(
        @{ Case = 'an object with the status as a property'; Answer = ([pscustomobject]@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); Drained = 1; Complete = $true }
        @{ Case = 'an object that hit the record limit'; Answer = ([pscustomobject]@{ status = 'succeeded'; isRecordCountLimitExceeded = $true }); Drained = 0; Complete = $false }
        @{ Case = 'a generic dictionary with no record-limit key'; Answer = (& { $answerDictionary = [System.Collections.Generic.Dictionary[string, object]]::new(); $answerDictionary['status'] = 'succeeded'; $answerDictionary }); Drained = 1; Complete = $true }
        @{ Case = 'a generic dictionary with a failed status'; Answer = (& { $answerDictionary = [System.Collections.Generic.Dictionary[string, object]]::new(); $answerDictionary['status'] = 'failed'; $answerDictionary }); Drained = 0; Complete = $false }
    ) {
        $script:fake.Queries['flow-0'] = @($Answer)
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $r.Families.flow.SlicesDrained | Should -Be $Drained; $r.Families.flow.Complete | Should -Be $Complete
        $script:warn.Count | Should -Be $(if ($Complete) { 0 } else { 1 }) -Because 'the answer is read, never an exception'
        @($script:warn | Where-Object { $_ -match 'unexpected error' }).Count | Should -Be 0
    }
    It 'reads the status and the record-limit flag from an answer wrapped in a value member, as the Learn sample shows it' {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @(@{ value = @{ status = 'succeeded'; isRecordCountLimitExceeded = $false } })
        $script:fake.Queries['flow-1'] = @(@{ value = @{ status = 'succeeded'; isRecordCountLimitExceeded = $true } })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse
        $script:warn[0] | Should -Match '1 hit the record limit'
    }
    It 'reads only a boolean true as the record-limit flag: <Case> is not a capped slice' -ForEach @(
        @{ Case = 'the text false'; Flag = 'false' }, @{ Case = 'the text no'; Flag = 'no' }, @{ Case = 'the number 0'; Flag = 0 }, @{ Case = 'null'; Flag = $null }, @{ Case = 'a missing flag'; Flag = 'MISSING' }
    ) {
        $answer = @{ status = 'succeeded' }; if ($Flag -ne 'MISSING') { $answer.isRecordCountLimitExceeded = $Flag }
        $script:fake.Queries['flow-0'] = @($answer)
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $r.Families.flow.Complete | Should -BeTrue; $r.Families.flow.DaysRead | Should -Be 7
    }
    It 'a page that cannot be read ends that slice and keeps the pages before it: <Case>' -ForEach @(
        @{ Case = 'a 503 that outlasts the wrapper''s attempts'; Page = @{ HttpStatus = 503 } }
        @{ Case = 'a 403'; Page = @{ HttpStatus = 403 } }
        @{ Case = 'a 429 whose Retry-After points past the deadline'; Page = @{ HttpStatus = 429; RetryAfter = 5000 } }
        @{ Case = 'an answer that is null'; Page = $null }
        @{ Case = 'an answer that is text'; Page = 'not-a-page' }
    ) {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $first = @{ value = @((New-AuditRecord 'c' 'CopilotInteraction' 'u@x' $script:now.AddDays(-1) @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Teams' } })); '@odata.nextLink' = 'next' }
        $script:fake.Records['copilot-0'] = @($first, $Page)
        $r = Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn
        $r.Families.copilot.Loaded | Should -BeTrue; $r.Families.copilot.PipelineObserved | Should -BeTrue
        $r.Families.copilot.Complete | Should -BeFalse; $r.Families.copilot.SlicesDrained | Should -Be 0; $r.Families.copilot.DaysRead | Should -Be 0
        $r.Families.copilot.ReturnedCount | Should -Be 1; $r.Families.copilot.RecordCount | Should -Be 1
        $r.AuditLogProfile['u@x'].CopilotInteractions | Should -Be 1
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 only partly read'
    }
    It 'skips a slice whose poll is gated while it polls the others, and polls it again at its not-before time' {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @(1..6 | ForEach-Object { @{ HttpStatus = 503 } }) + @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Queries['flow-1'] = @(@{ status = 'running' }) * 20 + @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $gated = @($script:fake.PollLog | Where-Object { $_.Id -eq 'flow-0' })
        $gated.Count | Should -Be 7
        $carried = $gated[5].At.AddSeconds(64)
        $gated[6].At | Should -BeGreaterOrEqual $carried -Because 'no poll of the gated slice before its not-before time'
        @($script:fake.PollLog | Where-Object { $_.Id -eq 'flow-1' -and $_.At -gt $gated[5].At -and $_.At -lt $carried }).Count | Should -BeGreaterOrEqual 5 -Because 'the other slice is polled every round meanwhile'
        $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'a slice that hit the record limit and also lost a page reads as partly read, not as capped' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $true })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now)); '@odata.nextLink' = 'next' }, @{ HttpStatus = 403 })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null
        $script:warn[0] | Should -Match '\(1 only partly read\);'
        $script:warn[0] | Should -Not -Match 'record limit'
    }
    It 'escapes the search id in the URIs it requests: an id with a slash, a question mark and a space is read like any other' {
        $odd = 'id with/slash?and space'
        $h = New-Handle @('flow') 1; $h.Slices[0].QueryId = $odd
        $script:fake.Queries[$odd] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records[$odd] = @(@{ value = @((New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now)) })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PollCounts[$odd] | Should -Be 1
        $r.Families.flow.Complete | Should -BeTrue; $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 1
    }
    Context 'A0 records pages' {
        It 'retains a verified prompt and withholds an unrelated zero after <Case>' -ForEach @(
            @{ Case = 'a missing collection'; Damage = 'missing' }
            @{ Case = 'a malformed link'; Damage = 'link' }
            @{ Case = 'a clean read'; Damage = 'none' }
        ) {
            $data = @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{
                AppHost = 'Teams'; Messages = @(@{ isPrompt = $true }); ThreadId = 'private-ZZ'
            } }
            $record = New-AuditRecord 'one' 'CopilotInteraction' 'active' $script:now $data
            $page = @{value = @($record)}
            if ($Damage -eq 'link') { $page['@odata.nextLink'] = 7 }
            $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded' })
            $script:fake.Queries['copilot-1'] = @(@{ status = 'succeeded' })
            $script:fake.Records['copilot-0'] = @($page)
            if ($Damage -eq 'missing') { $script:fake.Records['copilot-1'] = @(@{}) }
            $r = Complete-AuditLogQueries -Handle (New-Handle @('copilot') 2) -SkippedWarnings $script:warn
            $tenant = @{
                AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                AuditLogLoaded = $r.AuditLogLoaded; AuditLogProfile = $r.AuditLogProfile
                AuditLogFamilies = $r.Families; AuditLogConfirmedFamilies = [string[]]@(Get-AuditLogConfirmedFamilies)
                AuditLogWindowDays = $r.AuditLogWindowDays
            }
            $active = [UserContext]::new()
            $quiet = [UserContext]::new()
            Set-AuditLogContextFields -Ctx $active -Upn 'active' -Tenant $tenant
            Set-AuditLogContextFields -Ctx $quiet -Upn 'quiet' -Tenant $tenant
            $active.CopilotInteractions | Should -Be 1
            $active.CopilotPrompts | Should -Be 1
            Test-AuditLogCopilotPromptVerified -Ctx $active -Tenant $tenant | Should -BeTrue
            (Get-LoaCopilotPlanEvidence -Ctx $active -Tenant $tenant) | Should -BeExactly 'Verified prompt in the audit log'
            ($r.AuditLogProfile | ConvertTo-Json -Depth 8) | Should -Not -Match 'private-ZZ'
            $script:warn.Count | Should -Be ([int]($Damage -ne 'none'))
            ($script:warn -join '') | Should -Not -Match '403|private-ZZ'
            $view = Get-AuditLogCopilotSummaryState -Tenant $tenant
            if ($Damage -eq 'none') {
                $quiet.CopilotInteractions | Should -BeOfType ([int])
                $quiet.CopilotInteractions | Should -Be 0
                $view.State | Should -Be 'Measured'
            } else {
                $quiet.CopilotInteractions | Should -BeExactly ''
                $view.State | Should -Be 'Observed'
                $view.Reason | Should -Be 'period incomplete'
                $r.Families.copilot.DaysRead | Should -Be 7
            }
        }

        It 'keeps one request and the first positive for the <Case> link' -ForEach @(
            @{ Case = 'blank'; Link = '   '; Complete = $true }
            @{ Case = 'empty'; Link = ''; Complete = $true }
            @{ Case = 'null'; Link = $null; Complete = $true }
            @{ Case = 'numeric'; Link = 7; Complete = $false }
            @{ Case = 'boolean'; Link = $false; Complete = $false }
            @{ Case = 'map'; Link = @{ secret = 'link-ZZ' }; Complete = $false }
            @{ Case = 'array'; Link = @('link-ZZ'); Complete = $false }
        ) {
            $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded' })
            $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'a' 'CreateFlow' 'actor' $script:now)); '@odata.nextLink' = $Link })
            $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
            $script:fake.PageRequests | Should -Be 1
            $r.Families.flow.ReturnedCount | Should -Be 1
            $r.AuditLogProfile['actor'].FlowAuthoringEvents | Should -Be 1
            $r.Families.flow.Complete | Should -Be $Complete
            $script:warn.Count | Should -Be ([int](-not $Complete))
            ($script:warn -join '') | Should -Not -Match 'link-ZZ|403'
        }

        It 'does not certify a <Case> page as a quiet week' -ForEach @(
            @{ Case = 'missing collection'; Page = @{} }
            @{ Case = 'null collection'; Page = @{value = $null} }
            @{ Case = 'map collection'; Page = @{value = @{}} }
            @{ Case = 'empty string'; Page = @{value = ''} }
            @{ Case = 'scalar'; Page = @{value = 7} }
            @{ Case = 'null response'; Page = $null }
            @{ Case = 'wrong response type'; Page = 'body-ZZ' }
            @{ Case = 'malformed terminal'; Page = @{value = @(); '@odata.nextLink' = 0} }
        ) {
            $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded' })
            $script:fake.Records['flow-0'] = ,$Page
            $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
            $r.AuditLogComplete | Should -BeFalse
            $r.AuditLogLoaded | Should -BeFalse
            $r.Families.flow.PipelineObserved | Should -BeFalse
            $r.Families.flow.SlicesDrained | Should -Be 0
            $r.Families.flow.DaysRead | Should -Be 0
            $script:warn.Count | Should -Be 1
            $script:warn[0] | Should -Match '1 only partly read'
            $script:warn[0] | Should -Not -Match '403|body-ZZ'
            if ($Case -eq 'scalar') {
                # Preserve the existing unreadable-record counter on a non-binding value.
                $script:warn[0] | Should -BeLike '*1 record(s) could not be read*'
            }
        }

        It 'keeps the positives around <Case> and never counts a duplicate' -ForEach @(
            @{ Case = 'a singleton map'; Shape = 'map' }
            @{ Case = 'a missing first collection'; Shape = 'first' }
            @{ Case = 'a missing middle collection'; Shape = 'middle' }
            @{ Case = 'a missing final collection'; Shape = 'last' }
            @{ Case = 'a capped malformed page'; Shape = 'cap' }
            @{ Case = 'two faults'; Shape = 'two' }
            @{ Case = 'an unreadable item'; Shape = 'mixed' }
            @{ Case = 'a clean empty SDK list'; Shape = 'clean' }
        ) {
            $a = New-AuditRecord 'a' 'CreateFlow' 'actor' $script:now
            $b = New-AuditRecord 'b' 'CreateFlow' 'actor' $script:now
            $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = ($Shape -eq 'cap') })
            $first = @{ value = @($a); '@odata.nextLink' = 'page-two' }
            $middle = @{ value = [Collections.Generic.List[object]]::new(); '@odata.nextLink' = 'page-three' }
            $last = @{ value = [Collections.Generic.List[object]]@($b,$b) }
            switch ($Shape) {
                'map'    { $first.value = $a }
                'first'  { $first.Remove('value'); $middle.value.Add($a) }
                'middle' { $middle.Remove('value') }
                'last'   { $middle.value.Add($b); $last.Remove('value') }
                'cap'    { $middle.value = $null }
                'two'    { $middle.value = $null; $last['@odata.nextLink'] = 1 }
                'mixed'  { $first.value = @($a,$null,$b); $last.value = @() }
            }
            $script:fake.Records['flow-0'] = @($first,$middle,$last)
            $seen = [Collections.Generic.List[object]]::new()
            $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn -Observe { $seen.Add(@($args)) }
            $script:fake.PageRequests | Should -Be 3
            $seen.Count | Should -Be 2
            $r.AuditLogProfile['actor'].FlowAuthoringEvents | Should -Be 2
            $r.Families.flow.ReturnedCount | Should -Be 2
            $r.Families.flow.RecordCount | Should -Be 2
            $r.Families.flow.PipelineObserved | Should -BeTrue
            $r.AuditLogLoaded | Should -BeTrue
            $r.AuditLogComplete | Should -Be ($Shape -eq 'clean')
            if ($Shape -eq 'clean') {
                $r.Families.flow.DaysRead | Should -Be 7
                $script:warn.Count | Should -Be 0
            } else {
                $r.Families.flow.DaysRead | Should -Be 0
                $script:warn.Count | Should -Be 1
                $script:warn[0] | Should -Match '1 only partly read'
                $script:warn[0] | Should -Not -Match '403|record limit'
            }
        }
    }
    It 'reads a drained slice once: the later rounds neither poll it nor read its pages again' {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now)) })
        $script:fake.Queries['flow-1'] = @(@{ status = 'running' }, @{ status = 'running' }, @{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:fake.PollCounts['flow-0'] | Should -Be 1; $script:fake.PollCounts['flow-1'] | Should -Be 3
        @($script:fake.CallLog | Where-Object { $_ -eq 'page:flow-0' }).Count | Should -Be 1
        $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 1; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'contains an exception thrown by the request wrapper itself: the poll reads as failed, no fault is raised and the message is never written' {
        # The other slice's requests run the real wrapper. Pester 6 no longer falls back to the real command when no filter matches.
        $realRequest = InModuleScope AuditLogCollection { Get-Command Invoke-AuditLogRequest -CommandType Function }
        Mock Invoke-AuditLogRequest { & $realRequest @PesterBoundParameters } -ModuleName AuditLogCollection
        Mock Invoke-AuditLogRequest { throw [System.InvalidOperationException]::new('boom-ZZ https://zz.example/secret') } -ParameterFilter { $Uri -match 'search-ZZ' } -ModuleName AuditLogCollection
        $h = New-Handle @('flow') 2; $h.Slices[0].QueryId = 'search-ZZ-0'
        $script:fake.Queries['flow-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.Families.flow.SlicesDrained | Should -Be 1 -Because 'the other slice is read'; $r.Families.flow.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 search\(es\) failed'
        foreach ($line in @($script:warn) + @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message })) { $line | Should -Not -Match 'ZZ|boom|secret|zz\.example|unexpected error' }
    }
    It 'counts a slice whose bounds are not both dates as covering no day' {
        $h = New-Handle @('flow') 2; $h.Slices[1].Remove('StartUtc')
        foreach ($q in 'flow-0', 'flow-1') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.DaysRead | Should -Be 7 -Because 'the slice with a missing bound covers no day, the other covers seven'
    }
    It 'drains a submitted handle that has no slice at all to an empty result, with one full progress update and no fault' {
        $h = New-Handle @('flow') 1; $h.Slices = @()
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.AuditLogLoaded | Should -BeFalse; $r.AuditLogComplete | Should -BeTrue; $r.AuditLogDaysRead | Should -Be 0; $r.SkipReason | Should -BeExactly ''
        $script:warn.Count | Should -Be 0
        $updates = @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed })
        $updates.Count | Should -Be 1; $updates[0].Status | Should -BeExactly '0 of 0 slice(s) finished, 0 running, 0 waiting to be submitted'; $updates[0].Percent | Should -Be 100
    }
    It 'makes no submission when under a whole second of the drain is left, and closes submission instead of trying again' {
        $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = ''; $h.Slices[1].Status = 'pending'; $h.Pending = @($h.Slices[1]); $h.NotBeforeUtc = $script:now.AddSeconds(30)
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.PageCostSeconds = 59.5
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        $script:fake.PostCalls | Should -Be 0
        $h.Slices[1].Status | Should -BeExactly 'pending'; @($h.Pending).Count | Should -Be 1
        $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not submitted'
    }
    It 'a page failure on one slice does not stop the next slice' {
        $h = New-Handle @('flow') 2
        foreach ($q in 'flow-0', 'flow-1') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f0' 'CreateFlow' 'u@x' $script:now)); '@odata.nextLink' = 'next' }, @{ HttpStatus = 403 })
        $script:fake.Records['flow-1'] = @(@{ value = @((New-AuditRecord 'f1' 'EditFlow' 'u@x' $script:now.AddDays(-8))) })
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.DaysRead | Should -Be 7
        $r.Families.flow.ReturnedCount | Should -Be 2; $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 2
    }
    It 'stops paging when the drain deadline is reached: the pages already read are kept and the slice reads as partly read' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $pages = @(1..10 | ForEach-Object { @{ value = @((New-AuditRecord "p$_" 'CreateFlow' 'u@x' $script:now)); '@odata.nextLink' = 'next' } })
        $script:fake.Records['flow-0'] = $pages; $script:fake.PageCostSeconds = 25
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -WaitMinutes 1 -SkippedWarnings $script:warn
        $script:fake.PageRequests | Should -Be 3 -Because 'pages at 0 s, 25 s and 50 s of a 60 s drain; the fourth would start with no whole second left'
        $r.Families.flow.ReturnedCount | Should -Be 3; $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 3
        $r.Families.flow.Loaded | Should -BeTrue; $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.DaysRead | Should -Be 0
        $script:warn[0] | Should -Match '1 only partly read'
    }
    It 'never sleeps past its deadline: a poll interval longer than the time left ends the drain without that sleep' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -WaitMinutes 1 -PollSeconds 45 -SkippedWarnings $script:warn
        $global:LoaAuditTestSleeps | Should -Be @(45)
        $script:fake.PollCounts['flow-0'] | Should -Be 2
        $global:LoaAuditTestClock.T | Should -BeLessOrEqual $script:now.AddMinutes(1)
        $r.Families.flow.Complete | Should -BeFalse
    }
    It 'sleeps the poll interval between rounds while a slice is running, whatever the interval is: <Seconds> s' -ForEach @(@{ Seconds = 1 }, @{ Seconds = 30 }, @{ Seconds = 300 }) {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }, @{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -PollSeconds $Seconds -SkippedWarnings $script:warn
        $global:LoaAuditTestSleeps | Should -Be @($Seconds); $r.Families.flow.Complete | Should -BeTrue
    }
    It 'DaysRead adds up the days of the fully drained slices only: D30 (2, 7, 7, 7 and 7 days) with <Case>' -ForEach @(
        @{ Case = 'every slice drained'; Failed = @(); Days = 30 }
        @{ Case = 'the 2-day newest slice failed'; Failed = @(0); Days = 28 }
        @{ Case = 'the oldest 7-day slice failed'; Failed = @(4); Days = 23 }
        @{ Case = 'two slices failed'; Failed = @(1, 3); Days = 16 }
        @{ Case = 'every slice failed'; Failed = @(0, 1, 2, 3, 4); Days = 0 }
    ) {
        $h = New-Handle @('flow') 5 30
        foreach ($i in 0..4) { $script:fake.Queries["flow-$i"] = @(@{ status = $(if ($Failed -contains $i) { 'failed' } else { 'succeeded' }); isRecordCountLimitExceeded = $false }) }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.Families.flow.DaysRead | Should -Be $Days; $r.Families.flow.DaysRead | Should -BeOfType [int]
        $r.Families.flow.SlicesDrained | Should -Be (5 - $Failed.Count); $r.Families.flow.SliceCount | Should -Be 5
        $r.AuditLogWindowDays | Should -Be 30
    }
    It 'reads a mixed run family by family: one drained, one failed, one never submitted' {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 1; $h.Slices[2].QueryId = ''; $h.Slices[2].Status = 'pending'; $h.Pending = @($h.Slices[2])
        $script:fake.Queries['powerapps-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now)) })
        $script:fake.Queries['flow-0'] = @(@{ status = 'failed' })
        $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 5000 })
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        $r.Families.powerapps.Loaded | Should -BeTrue; $r.Families.powerapps.Complete | Should -BeTrue; $r.Families.powerapps.DaysRead | Should -Be 7
        $r.Families.flow.Loaded | Should -BeFalse; $r.Families.flow.Complete | Should -BeFalse
        $r.Families.copilot.Loaded | Should -BeFalse; $r.Families.copilot.Complete | Should -BeFalse; $r.Families.copilot.SliceCount | Should -Be 1; $r.Families.copilot.SlicesDrained | Should -Be 0
        $r.AuditLogLoaded | Should -BeTrue -Because 'one family was read'; $r.AuditLogComplete | Should -BeFalse; $r.AuditLogDaysRead | Should -Be 0 -Because 'the minimum over the families'
        $script:warn.Count | Should -Be 2
        $script:warn[0] | Should -Match 'flow searches'; $script:warn[1] | Should -Match 'copilot searches'
    }
}


# ---------------------------------------------------------------------------------------------------------------------
# Task 5, beyond the plan's Its: the records, the privacy rules and the shape of the result (brief decisions 5 to 9)
# ---------------------------------------------------------------------------------------------------------------------

Describe 'Complete-AuditLogQueries -- records, privacy and the shape of the result' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'builds the fixture the way the SDK returns it: case-insensitive hashtables, a UTC datetime, object[] collections, boolean flags' {
        $local = [datetime]::new(2026, 10, 17, 12, 0, 0, [DateTimeKind]::Local)
        $r = New-AuditRecord 'x' 'CopilotInteraction' 'u@x' $local @{ CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id = '1'; isPrompt = $true }) } }
        ($r -is [hashtable]) | Should -BeTrue; $r.ContainsKey('ID') | Should -BeTrue -Because 'Invoke-MgGraphRequest hands back case-insensitive hashtables'
        ($r.createdDateTime -is [datetime]) | Should -BeTrue; $r.createdDateTime.Kind | Should -Be ([DateTimeKind]::Utc)
        $eventData = $r.auditData.CopilotEventData
        ($eventData -is [hashtable]) | Should -BeTrue; $eventData.ContainsKey('apphost') | Should -BeTrue
        ($eventData.Messages -is [object[]]) | Should -BeTrue; ($eventData.Messages[0].isPrompt -is [bool]) | Should -BeTrue
        $page = @{ value = @($r) }; ($page.value -is [object[]]) | Should -BeTrue
        $handle = New-Handle @('powerapps', 'flow') 2
        $handle.Slices[0].EndUtc | Should -Be $script:now -Because 'Index 0 is the newest slice and ends at the report window''s end'
        @($handle.Slices | ForEach-Object { "$($_.Family)-$($_.Index)" }) | Should -Be @('powerapps-0', 'flow-0', 'powerapps-1', 'flow-1')
        $handle.Slices[2].EndUtc | Should -Be $handle.Slices[0].StartUtc
    }
    It 'counts every unique returned record once in ReturnedCount, counted or not, across pages and slices, and never a record without an id' {
        $h = New-Handle @('flow') 2
        foreach ($q in 'flow-0', 'flow-1') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['flow-0'] = @(
            @{ value = @((New-AuditRecord 'r1' 'CreateFlow' 'u@x' $script:now), (New-AuditRecord 'r2' 'DeleteFlow' 'u@x' $script:now), (New-AuditRecord 's1' 'CreateFlow' 'u@x' $script:now @{} 'system'), (New-AuditRecord '' 'CreateFlow' 'u@x' $script:now), @{ operation = 'CreateFlow'; userPrincipalName = 'u@x'; userType = 'regular' }); '@odata.nextLink' = 'next' }
            @{ value = @((New-AuditRecord 'r1' 'CreateFlow' 'u@x' $script:now), (New-AuditRecord 'r3' 'EditFlow' 'u@x' $script:now)) }
        )
        $script:fake.Records['flow-1'] = @(@{ value = @((New-AuditRecord 'r3' 'EditFlow' 'u@x' $script:now), (New-AuditRecord 'r4' 'CreateFlow' 'u@x' $script:now.AddDays(-9))) })
        $seen = [System.Collections.Generic.List[object]]::new()
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn -Observe { param($f, $o, $hostName, $m) $seen.Add(@($f, $o, $hostName, $m)) }
        $r.Families.flow.ReturnedCount | Should -Be 5 -Because 'r1, r2, s1, r3 and r4: r1 and r3 came back twice, two records had no id'
        $r.Families.flow.RecordCount | Should -Be 3 -Because 'r2 is a delete and s1 a system actor: returned, not counted'
        $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 3
        $seen.Count | Should -Be 5
        @($seen | ForEach-Object { $_[1] }) | Should -Be @('CreateFlow', 'DeleteFlow', 'CreateFlow', 'EditFlow', 'CreateFlow')
        $r.Families.flow.SlicesDrained | Should -Be 2; $r.Families.flow.Complete | Should -BeTrue
    }
    It 'a returned record the tables do not classify proves the pipeline even when its slice is not fully drained' {
        $script:fake.Queries['powerapps-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'o1' 'AppLaunched' 'u@x' $script:now)); '@odata.nextLink' = 'next' }, @{ HttpStatus = 403 })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('powerapps') 1) -SkippedWarnings $script:warn
        $r.Families.powerapps.ReturnedCount | Should -Be 1; $r.Families.powerapps.RecordCount | Should -Be 0
        $r.Families.powerapps.Loaded | Should -BeTrue -Because 'Loaded reads what the service returned, not what contributed to a metric'
        $r.Families.powerapps.PipelineObserved | Should -BeTrue
        $r.Families.powerapps.Complete | Should -BeFalse; $r.Families.powerapps.DaysRead | Should -Be 0
        $r.AuditLogProfile.Count | Should -Be 0
    }
    It 'folds the records of one user from all three families into one profile entry' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        # One record id in all three families: the sets of ids are per family, so each family still counts its record once.
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'shared-id' 'LaunchPowerApp' 'User@Example.test' $script:now @{ AppName = 'A' })) })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'shared-id' 'CreateFlow' 'user@example.TEST' $script:now)) })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'shared-id' 'CopilotInteraction' 'USER@example.test' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } })) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('powerapps', 'flow', 'copilot') 1) -SkippedWarnings $script:warn
        $r.AuditLogProfile.Count | Should -Be 1
        $e = $r.AuditLogProfile['user@example.test']
        $e.AppLaunches | Should -Be 1; $e.FlowAuthoringEvents | Should -Be 1; $e.CopilotInteractions | Should -Be 1
        foreach ($f in 'powerapps', 'flow', 'copilot') { $r.Families[$f].ReturnedCount | Should -Be 1 -Because "$f keeps its own set of ids"; $r.Families[$f].RecordCount | Should -Be 1 }
    }
    It 'a record that cannot be read marks its slice not fully drained, costs no other record and names nothing' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'g1' 'CreateFlow' 'u@x' $script:now), 'text-record-ZZ', $null, (New-AuditRecord 'g2' 'EditFlow' 'u@x' $script:now)) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $r.Families.flow.ReturnedCount | Should -Be 2; $r.Families.flow.RecordCount | Should -Be 2
        $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.SlicesDrained | Should -Be 0; $r.Families.flow.DaysRead | Should -Be 0; $r.Families.flow.Loaded | Should -BeTrue
        $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 2
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '2 record\(s\) could not be read'
        foreach ($line in @($script:warn) + @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message }) + @($global:LoaAuditTestCounter.console)) { $line | Should -Not -Match 'ZZ|text-record|Cannot|convert|argument' }
    }
    It 'a page whose only record cannot be read still marks its slice partly read: <Case>' -ForEach @(
        @{ Case = 'a lone null'; Records = @($null) }, @{ Case = 'a lone text'; Records = @('text-record') }, @{ Case = 'a lone number'; Records = @(7) }
    ) {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = $Records })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.ReturnedCount | Should -Be 0; $r.Families.flow.SlicesDrained | Should -Be 0
        $script:warn[0] | Should -Match '1 record\(s\) could not be read'
    }
    It 'contains an exception thrown while a record is aggregated: that record is unread, the rest of the slice is counted, the message is never written' {
        # The other records run the real classifier. Pester 6 no longer falls back to the real command when no filter matches.
        $realClassify = InModuleScope AuditLogCollection { Get-Command Get-AuditLogRecordClass -CommandType Function }
        Mock Get-AuditLogRecordClass { & $realClassify @PesterBoundParameters } -ModuleName AuditLogCollection
        Mock Get-AuditLogRecordClass { throw 'boom-ZZ leak-ZZ@x https://zz.example/x' } -ParameterFilter { $Record['id'] -eq 'bad' } -ModuleName AuditLogCollection
        $script:fake.Queries['powerapps-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now), (New-AuditRecord 'bad' 'LaunchPowerApp' 'leak-ZZ@x' $script:now), (New-AuditRecord 'c' 'LaunchPowerApp' 'u@x' $script:now)) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('powerapps') 1) -SkippedWarnings $script:warn
        $r.Families.powerapps.ReturnedCount | Should -Be 3 -Because 'its id was recorded before the failure'; $r.Families.powerapps.RecordCount | Should -Be 2
        $r.AuditLogProfile['u@x'].AppLaunches | Should -Be 2; $r.AuditLogProfile.ContainsKey('leak-ZZ@x') | Should -BeFalse
        $r.Families.powerapps.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 record\(s\) could not be read'
        foreach ($line in @($script:warn) + @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message }) + @($global:LoaAuditTestCounter.console)) { $line | Should -Not -Match 'ZZ|boom|leak|zz\.example' }
    }
    It 'contains an exception thrown by the observer like any other unreadable record' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f1' 'CreateFlow' 'u@x' $script:now), (New-AuditRecord 'f2' 'CreateFlow' 'u@x' $script:now)) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn -Observe { param($f, $o, $hostName, $m) throw 'observer-ZZ' }
        $r.Families.flow.RecordCount | Should -Be 2; $r.Families.flow.ReturnedCount | Should -Be 2; $r.Families.flow.Complete | Should -BeFalse
        $script:warn[0] | Should -Match '2 record\(s\) could not be read'; $script:warn[0] | Should -Not -Match 'ZZ'
    }
    It 'writes nothing anywhere that identifies a record, a user, a search or a link: every captured line, progress update and stream item' {
        $script:fake.Queries['search-ZZ-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Queries['search-ZZ-1'] = @(@{ HttpStatus = 404 })
        $payload = @{ AppIdentity = 'Copilot.MicrosoftCopilot.identity-ZZ'; CopilotEventData = @{ AppHost = 'Teams'; ThreadId = 'thread-ZZ'; Messages = @(@{ Id = 'msg-ZZ'; isPrompt = $true }); AccessedResources = @(@{ Name = 'secret-ZZ.docx'; SiteUrl = 'https://zz.example/x' }) } }
        $script:fake.Records['search-ZZ-0'] = @(@{ value = @((New-AuditRecord 'rec-ZZ-1' 'CopilotInteraction' 'leak-ZZ@example.test' $script:now $payload), 'text-record-ZZ', $null); '@odata.nextLink' = 'https://graph.example/next?token=ZZ' }, 'FAIL')
        $h = New-Handle @('copilot') 2; $h.Slices[0].QueryId = 'search-ZZ-0'; $h.Slices[1].QueryId = 'search-ZZ-1'
        $VerbosePreference = 'Continue'; $InformationPreference = 'Continue'; $DebugPreference = 'Continue'; $WarningPreference = 'Continue'
        $emitted = @(Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn *>&1)
        $emitted.Count | Should -Be 1 -Because 'the result and no information, verbose, warning, debug or error record'
        ($emitted[0] -is [hashtable]) | Should -BeTrue
        $r = $emitted[0]
        $r.Families.copilot.ReturnedCount | Should -Be 1; $r.AuditLogProfile['leak-ZZ@example.test'].CopilotInteractions | Should -Be 1 -Because 'the canary record must really be read, or the scan below proves nothing'
        $r.Families.copilot.Complete | Should -BeFalse
        $logged = @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message })
        $progress = @($global:LoaAuditTestCounter.progress | ForEach-Object { "$($_.Activity) $($_.Status)" })
        $everyLine = @($script:warn) + $logged + @($global:LoaAuditTestCounter.console) + $progress
        $everyLine.Count | Should -BeGreaterThan 4 -Because 'a scan over a few lines proves little'
        foreach ($line in $everyLine) { $line | Should -Not -Match 'ZZ|leak|secret|thread|msg-|zz\.example|graph\.example|token|rec-|text-record|\.docx' }
        $script:warn.Count | Should -BeGreaterThan 0
    }
    It 'hands out a result made of hashtables, integers, text and booleans alone: no store, no set, no list' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now @{ AppName = 'A' })) })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f' 'CreateFlow' 'u@x' $script:now)) })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'c' 'CopilotInteraction' 'u@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id = '1'; isPrompt = $true }); AISystemPlugin = @(@{ Id = 'p1'; Name = 'Plugin' }) } })) })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('powerapps', 'flow', 'copilot') 1) -SkippedWarnings $script:warn
        $types = Get-ObjectGraphTypes $r
        $allowed = 'System.Boolean', 'System.Collections.Hashtable', 'System.Int32', 'System.String'
        $offenders = @($types | Where-Object { $allowed -notcontains $_ })
        $offenders.Count | Should -Be 0 -Because "the result may hold only hashtables, integers, text and booleans; found: $($offenders -join ', ')"
        $types | Should -Contain 'System.Collections.Hashtable'; $types | Should -Contain 'System.Int32'
        ($r.AuditLogProfile -is [hashtable]) | Should -BeTrue; ($r.Families -is [hashtable]) | Should -BeTrue
    }
    It 'returns the same keys, at the same types, as the default result: top level and every family' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn
        $d = Get-AuditLogDefaultResult
        @($r.Keys | Sort-Object) | Should -Be @($d.Keys | Sort-Object)
        foreach ($k in $d.Keys) { if ($null -ne $d[$k]) { $r[$k].GetType() | Should -Be $d[$k].GetType() -Because "type of $k" } }
        @($r.Families.Keys | Sort-Object) | Should -Be @('copilot', 'flow', 'powerapps')
        foreach ($f in 'powerapps', 'flow', 'copilot') {
            @($r.Families[$f].Keys | Sort-Object) | Should -Be @('Complete', 'DaysRead', 'Loaded', 'PipelineObserved', 'RecordCount', 'ReturnedCount', 'SliceCount', 'SlicesDrained')
            @($r.Families[$f].Keys | Sort-Object) | Should -Be @($d.Families[$f].Keys | Sort-Object)
            foreach ($k in $d.Families[$f].Keys) { $r.Families[$f][$k].GetType() | Should -Be $d.Families[$f][$k].GetType() -Because "type of $f.$k" }
        }
        $r.AuditLogWindowDays | Should -Be 7; $r.SkipReason | Should -BeExactly ''
    }
    It 'tells the observer a record carries message metadata exactly when the prompt figure counts it: <Case>' -ForEach @(
        @{ Case = 'no Messages member'; EventData = @{ AppHost = 'Word' }; Expected = $false }
        @{ Case = 'an empty Messages array'; EventData = @{ AppHost = 'Word'; Messages = @() }; Expected = $false }
        @{ Case = 'a Messages array of text'; EventData = @{ AppHost = 'Word'; Messages = @('text only') }; Expected = $false }
        @{ Case = 'a message without the flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm' }) }; Expected = $false }
        @{ Case = 'the text yes as the flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = 'yes' }) }; Expected = $false }
        @{ Case = 'the text false as the flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = 'false' }) }; Expected = $false }
        @{ Case = 'the number 0 as the flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = 0 }) }; Expected = $false }
        @{ Case = 'a null flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = $null }) }; Expected = $false }
        @{ Case = 'a boolean true flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = $true }) }; Expected = $true }
        @{ Case = 'a boolean false flag'; EventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm'; isPrompt = $false }) }; Expected = $true }
        @{ Case = 'text beside one flagged message'; EventData = @{ AppHost = 'Word'; Messages = @('text', @{ Id = 'm'; isPrompt = $false }) }; Expected = $true }
    ) {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'm1' 'CopilotInteraction' 'm@x' $script:now @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = $EventData })) })
        $seen = [System.Collections.Generic.List[object]]::new()
        $r = Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn -Observe { $seen.Add(@($args)) }
        $seen.Count | Should -Be 1; $seen[0][2] | Should -Be 'Word'
        $seen[0][3] | Should -BeOfType [bool]; $seen[0][3] | Should -Be $Expected
        $seen[0].Count | Should -Be 9; $seen[0][4] | Should -BeExactly 'microsoftCopilot'; $seen[0][5] | Should -BeExactly 'auditData'
        $seen[0][6] | Should -BeExactly 'Copilot.MicrosoftCopilot.Microsoft365Copilot'; $seen[0][7] | Should -BeExactly 'missing'; $seen[0][8] | Should -BeExactly 'eligible human actor'
        $r.AuditLogProfile['m@x'].CopilotPromptsVerified | Should -Be $Expected -Because 'the observer''s flag and the prompt figure must follow one rule'
    }
    It 'hands the observer exactly nine arguments, family, operation, host, hasMessages, identityFamily, identitySource, identityForm, licenceCategory and actorCategory, and nothing else: no id, user, time, resource, payload or identity text' {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $payload = @{ AppIdentity = 'Copilot.MicrosoftCopilot.identity-ZZ'; CopilotEventData = @{ AppHost = 'Teams'; ThreadId = 'thread-ZZ'; Messages = @(@{ Id = 'msg-ZZ'; isPrompt = $true }); AccessedResources = @(@{ Name = 'secret-ZZ.docx'; SiteUrl = 'https://zz.example/x' }) } }
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'rec-ZZ' 'CopilotInteraction' 'leak-ZZ@example.test' $script:now $payload)) })
        $received = [System.Collections.Generic.List[object]]::new()
        Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn -Observe { $received.Add(@($args)) } | Out-Null
        $received.Count | Should -Be 1
        $received[0].Count | Should -Be 9 -Because 'an observer that names nine parameters would never see a tenth argument, so this one reads $args'
        (@($received[0] | ForEach-Object { [string]$_ }) -join '|') | Should -BeExactly 'copilot|CopilotInteraction|Teams|True|microsoftCopilot|auditData|Copilot.MicrosoftCopilot.<masked>|missing|eligible human actor' -Because 'the form carries the listed words and <masked> in place of the app component of the canary identity'
        (@($received[0] | ForEach-Object { [string]$_ }) -join '|') | Should -Not -Match 'ZZ|leak|thread|msg|secret|zz\.example'
    }
    It 'tells the observer an empty host, no messages and no identity for a copilot record that carries no CopilotEventData' {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['copilot-0'] = @(@{ value = @((New-AuditRecord 'b1' 'BotCreate' 'u@x' $script:now @{})) })
        $seen = [System.Collections.Generic.List[object]]::new()
        Complete-AuditLogQueries -Handle (New-Handle @('copilot') 1) -SkippedWarnings $script:warn -Observe { $seen.Add(@($args)) } | Out-Null
        $seen.Count | Should -Be 1
        $seen[0] | Should -Be @('copilot', 'BotCreate', '', $false, 'absent', '', '', 'missing', 'eligible human actor')
    }
    It 'tells the observer no host, no messages and no identity for a record of the powerapps and flow families, whatever its payload carries' {
        foreach ($q in 'powerapps-0', 'flow-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now @{ AppName = 'A'; AppIdentity = 'Copilot.Studio.x'; CopilotEventData = @{ AppHost = 'Teams'; AppIdentity = 'Copilot.Studio.x'; Messages = @(@{ isPrompt = $true }) } })) })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f' 'CreateFlow' 'u@x' $script:now)) })
        $seen = [System.Collections.Generic.List[object]]::new()
        Complete-AuditLogQueries -Handle (New-Handle @('powerapps', 'flow') 1) -SkippedWarnings $script:warn -Observe { $seen.Add(@($args)) } | Out-Null
        $seen.Count | Should -Be 2
        $seen[0] | Should -Be @('powerapps', 'LaunchPowerApp', '', $false, '', '', '', '', 'eligible human actor'); $seen[1] | Should -Be @('flow', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor')
    }
    It 'a handle that was never submitted returns the default shape with its own skip reason and makes no request: <Case>' -ForEach @(
        @{ Case = 'scope'; Reason = 'scope'; Expected = 'scope' }, @{ Case = 'auditing-off'; Reason = 'auditing-off'; Expected = 'auditing-off' }, @{ Case = 'no reason given'; Reason = ''; Expected = 'not-submitted' }
    ) {
        $h = @{ Submitted = $false; SubmitThrottled = $false; NotBeforeUtc = $null; WindowDays = 90; WindowStartUtc = $script:now.AddDays(-90); WindowEndUtc = $script:now; IngestionEnabled = $true; Slices = @(); Pending = @(); SkipReason = $Reason }
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.SkipReason | Should -BeExactly $Expected; $r.AuditLogLoaded | Should -BeFalse; $r.AuditLogComplete | Should -BeTrue
        $r.AuditLogWindowDays | Should -Be 90; $r.AuditLogDaysRead | Should -Be 0; $r.AuditLogProfile.Count | Should -Be 0
        $script:fake.PostCalls | Should -Be 0; $script:fake.PollLog.Count | Should -Be 0; $script:fake.PageRequests | Should -Be 0
        $global:LoaAuditTestCounter.progress.Count | Should -Be 0; $global:LoaAuditTestCounter.logs.Count | Should -Be 0; $global:LoaAuditTestCounter.console.Count | Should -Be 0; $script:warn.Count | Should -Be 0
    }
    It 'contains an unexpected exception: the result is still returned with what was read before it, and the warning names the exception type only' {
        $h = New-Handle @('flow') 2
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f0' 'CreateFlow' 'u@x' $script:now)) })
        # The other slice runs the real reader. Pester 6 no longer falls back to the real command when no filter matches.
        $realRead = InModuleScope AuditLogCollection { Get-Command Read-AuditLogSlice -CommandType Function }
        Mock Read-AuditLogSlice { & $realRead @PesterBoundParameters } -ModuleName AuditLogCollection
        Mock Read-AuditLogSlice { throw [System.InvalidOperationException]::new('boom-ZZ leak-ZZ@x https://zz.example') } -ParameterFilter { $Item.QueryId -eq 'flow-1' } -ModuleName AuditLogCollection
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.ReturnedCount | Should -Be 1
        $r.AuditLogProfile['u@x'].FlowAuthoringEvents | Should -Be 1
        $fault = @($script:warn | Where-Object { $_ -match 'unexpected error' })
        $fault.Count | Should -Be 1
        $fault[0] | Should -BeExactly 'Audit log - the drain stopped on an unexpected error (InvalidOperationException); the counts read so far are kept.'
        foreach ($line in @($script:warn) + @($global:LoaAuditTestCounter.logs | ForEach-Object { $_.Message })) { $line | Should -Not -Match 'ZZ|boom|leak|zz\.example' }
    }
}


# ---------------------------------------------------------------------------------------------------------------------
# Task 5, beyond the plan's Its: progress, the summary line and the warnings (brief decisions 11 and 12)
# ---------------------------------------------------------------------------------------------------------------------

Describe 'Complete-AuditLogQueries -- progress, the summary line and the warnings' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'writes one progress update per poll round and completes the bar once, last, on a normal exit' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }, @{ status = 'running' }, @{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null
        $calls = @($global:LoaAuditTestCounter.progress)
        $updates = @($calls | Where-Object { -not $_.Completed }); $completions = @($calls | Where-Object { $_.Completed })
        $updates.Count | Should -Be 3 -Because 'one per poll round: running, running, succeeded'; $completions.Count | Should -Be 1
        $calls[-1].Completed | Should -BeTrue -Because 'the bar is cleared last'
        @($calls | ForEach-Object { $_.Activity } | Select-Object -Unique).Count | Should -Be 1
        $calls[0].Activity | Should -Not -BeNullOrEmpty
        foreach ($update in $updates) { $update.Status | Should -Match '^\d+ of \d+ slice\(s\) finished, \d+ running, \d+ waiting to be submitted$' }
        $updates[0].Status | Should -BeExactly '0 of 1 slice(s) finished, 1 running, 0 waiting to be submitted'
        $updates[-1].Status | Should -BeExactly '1 of 1 slice(s) finished, 0 running, 0 waiting to be submitted'
        $updates[0].Percent | Should -Be 0; $updates[-1].Percent | Should -Be 100
    }
    It 'counts the slices still waiting to be submitted in the progress text, and the share finished in its percentage' {
        $h = New-Handle @('flow') 3; foreach ($i in 1, 2) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[1], $h.Slices[2])
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 5000 })
        Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -PollSeconds 30 -SkippedWarnings $script:warn | Out-Null
        $updates = @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed })
        $updates.Count | Should -Be 2
        $updates[0].Status | Should -BeExactly '0 of 3 slice(s) finished, 1 running, 2 waiting to be submitted'
        $updates[0].Percent | Should -Be 0
        $h2 = New-Handle @('flow') 3
        $global:LoaAuditTestCounter.progress.Clear()
        $script:fake.Queries['flow-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Queries['flow-2'] = @(@{ status = 'running' })
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        Complete-AuditLogQueries -Handle $h2 -WaitMinutes 1 -PollSeconds 30 -SkippedWarnings $script:warn | Out-Null
        $updates = @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed })
        $updates[0].Status | Should -BeExactly '1 of 3 slice(s) finished, 2 running, 0 waiting to be submitted'
        $updates[0].Percent | Should -Be 33
    }
    It 'completes the progress bar when the drain ends at its deadline' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -WaitMinutes 1 -PollSeconds 20 -SkippedWarnings $script:warn | Out-Null
        $calls = @($global:LoaAuditTestCounter.progress)
        @($calls | Where-Object { -not $_.Completed }).Count | Should -Be 3; @($calls | Where-Object { $_.Completed }).Count | Should -Be 1
        $calls[-1].Completed | Should -BeTrue
    }
    It 'completes the progress bar when the drain stops on an unexpected exception' {
        Mock Read-AuditLogSlice { throw 'boom' } -ModuleName AuditLogCollection
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        { Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null } | Should -Not -Throw
        $calls = @($global:LoaAuditTestCounter.progress)
        @($calls | Where-Object { $_.Completed }).Count | Should -Be 1; $calls[-1].Completed | Should -BeTrue
    }
    It 'shows its own bar: Write-Progress runs under ProgressPreference Continue although the run silenced progress globally, as the orchestrator does' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }, @{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $previousPreference = $global:ProgressPreference
        $global:ProgressPreference = 'SilentlyContinue'
        try { Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null }
        finally { $global:ProgressPreference = $previousPreference }
        $calls = @($global:LoaAuditTestCounter.progress)
        $calls.Count | Should -BeGreaterThan 1
        foreach ($call in $calls) { $call.Preference | Should -Be 'Continue' }
    }
    It 'writes the summary line exactly once, last: one DarkGreen console line and the same text as one INFO line: <Case>' -ForEach @(
        @{ Case = 'two records, two of three slices drained, a failed search'; Line = 'Audit log: 2 record(s), 2 of 3 slice(s) drained, 2 family(ies) complete, 7-day window; nothing left to read'; Setup = 'mixed' }
        @{ Case = 'a quiet tenant with ingestion confirmed'; Line = 'Audit log: 0 record(s), 3 of 3 slice(s) drained, 3 family(ies) complete, 7-day window; nothing left to read'; Setup = 'quiet' }
        @{ Case = 'the no-records rule'; Line = 'Audit log: 0 record(s), 3 of 3 slice(s) drained, 3 family(ies) complete, 7-day window; nothing left to read'; Setup = 'unverified' }
        @{ Case = 'a 30-day window of one family'; Line = 'Audit log: 0 record(s), 5 of 5 slice(s) drained, 3 family(ies) complete, 30-day window; nothing left to read'; Setup = 'd30' }
    ) {
        $h = New-Handle @('powerapps', 'flow', 'copilot') 1
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        if ($Setup -eq 'd30') {
            $h = New-Handle @('flow') 5 30
            foreach ($i in 0..4) { $script:fake.Queries["flow-$i"] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        }
        if ($Setup -eq 'mixed') {
            $script:fake.Queries['copilot-0'] = @(@{ status = 'failed' })
            $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'a' 'LaunchPowerApp' 'u@x' $script:now), (New-AuditRecord 'b' 'LaunchPowerApp' 'u@x' $script:now)) })
        }
        if ($Setup -eq 'unverified') { $h.IngestionEnabled = $null }
        Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn | Out-Null
        # Two console lines and two INFO lines: the drain's first line ('Reading the audit log: ...', pinned in the Describe on the drain's
        # console lines) and this summary, last. No round sleeps here, so no line while waiting is written.
        @($global:LoaAuditTestCounter.console).Count | Should -Be 2
        $global:LoaAuditTestCounter.console[-1] | Should -BeExactly "    $Line"
        Should -Invoke Write-Host -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $Object -like '    Audit log: *' -and $ForegroundColor -eq 'DarkGreen' }
        $info = @(Get-LoggedMessages 'INFO'); $info.Count | Should -Be 2; $info[-1] | Should -BeExactly $Line
        @($info | Where-Object { $_ -like 'Audit log: *' }).Count | Should -Be 1
    }
    It 'counts the records the service returned, not only the ones that fed a metric, in the summary line' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'a' 'CreateFlow' 'u@x' $script:now), (New-AuditRecord 'b' 'DeleteFlow' 'u@x' $script:now), (New-AuditRecord 'c' 'CreateFlow' 'u@x' $script:now @{} 'system')) })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null
        @(Get-LoggedMessages 'INFO')[-1] | Should -Match '^Audit log: 3 record\(s\), '
    }
    It 'warns once for a family that was not read completely, naming the counts and the causes in a fixed order and nothing else' {
        $h = New-Handle @('flow') 6 42; $h.Slices[5].QueryId = ''; $h.Slices[5].Status = 'pending'; $h.Pending = @($h.Slices[5])
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Queries['flow-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $true })
        $script:fake.Queries['flow-2'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Records['flow-2'] = @(@{ value = @((New-AuditRecord 'k' 'CreateFlow' 'u@x' $script:now), 'text-record-ZZ'); '@odata.nextLink' = 'next' }, @{ HttpStatus = 404 })
        $script:fake.Queries['flow-3'] = @(@{ status = 'failed' })
        $script:fake.Queries['flow-4'] = @(@{ status = 'running' })
        $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 5000 })
        Complete-AuditLogQueries -Handle $h -WaitMinutes 5 -PollSeconds 60 -SkippedWarnings $script:warn | Out-Null
        $script:warn.Count | Should -Be 1
        $script:warn[0] | Should -BeExactly 'Audit log - the flow searches were not read completely: 1 of 6 slice(s) fully read (1 hit the record limit, 1 only partly read, 1 search(es) failed, 1 not finished in time, 1 not submitted, 1 record(s) could not be read); counts already read are kept as lower bounds and a missing count is not read as zero.'
    }
    It 'writes the same text to the log as a WARN line and to SkippedWarnings, once per incomplete family and none for a complete one' {
        $script:fake.Queries['powerapps-0'] = @(@{ status = 'failed' })
        $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $true })
        Complete-AuditLogQueries -Handle (New-Handle @('powerapps', 'flow', 'copilot') 1) -SkippedWarnings $script:warn | Out-Null
        $script:warn.Count | Should -Be 2
        $script:warn[0] | Should -Match '^Audit log - the powerapps searches were not read completely: 0 of 1 slice\(s\) fully read \(1 search\(es\) failed\);'
        $script:warn[1] | Should -Match '^Audit log - the copilot searches were not read completely: 0 of 1 slice\(s\) fully read \(1 hit the record limit\);'
        $logged = @(Get-LoggedMessages 'WARN'); $logged.Count | Should -Be 2
        $logged[0] | Should -BeExactly $script:warn[0]; $logged[1] | Should -BeExactly $script:warn[1]
    }
    It 'logs the warnings and does not throw when no SkippedWarnings list is given' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'failed' })
        { Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) | Out-Null } | Should -Not -Throw
        @(Get-LoggedMessages 'WARN').Count | Should -Be 1
    }
    It 'adds its warnings at the end of a list that already holds lines, and changes nothing else in it' {
        $script:warn.Add('an earlier warning')
        $script:fake.Queries['flow-0'] = @(@{ status = 'failed' })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null
        $script:warn.Count | Should -Be 2; $script:warn[0] | Should -BeExactly 'an earlier warning'; $script:warn[1] | Should -Match 'flow searches'
    }
    It 'writes no warning for a run that read everything' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f' 'CreateFlow' 'u@x' $script:now)) })
        Complete-AuditLogQueries -Handle (New-Handle @('powerapps', 'flow', 'copilot') 1) -SkippedWarnings $script:warn | Out-Null
        $script:warn.Count | Should -Be 0; @(Get-LoggedMessages 'WARN').Count | Should -Be 0
    }
    It 'says why a run with no record at all and no confirmed ingestion reads as unread, once, and nothing else' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $h = New-Handle @('powerapps', 'flow', 'copilot') 1; $h.IngestionEnabled = $null
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $script:warn.Count | Should -Be 1
        $script:warn[0] | Should -BeExactly 'Audit log - no record was returned by any search and unified audit log ingestion could not be confirmed, so the audit log is treated as unread rather than as quiet.'
        $r.AuditLogLoaded | Should -BeFalse; $r.SkipReason | Should -BeExactly 'no-records-unverified'
        $r.AuditLogComplete | Should -BeTrue; $r.AuditLogDaysRead | Should -Be 7
        $r.Families.flow.Loaded | Should -BeTrue -Because 'the families keep the facts: their slices were read; only the collection reads as unread'
    }
    It 'does not call a run that read nothing at all "no records": the skip reason stays empty and the failures are named' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'failed' }) }
        $h = New-Handle @('powerapps', 'flow', 'copilot') 1; $h.IngestionEnabled = $null
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.AuditLogLoaded | Should -BeFalse; $r.SkipReason | Should -BeExactly ''
        $script:warn.Count | Should -Be 3; ($script:warn -join "`n") | Should -Not -Match 'no record was returned'
    }
    It 'applies the no-records rule when ingestion is not a boolean true, whatever it is: <Case>' -ForEach @(
        @{ Case = 'null'; Value = $null }, @{ Case = 'the text True'; Value = 'True' }, @{ Case = 'the number 1'; Value = 1 }
    ) {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $h = New-Handle @('powerapps', 'flow', 'copilot') 1; $h.IngestionEnabled = $Value
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.AuditLogLoaded | Should -BeFalse; $r.SkipReason | Should -BeExactly 'no-records-unverified'
    }
    It 'does not apply the no-records rule once any family returned a record, even an unclassified one' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $script:fake.Records['powerapps-0'] = @(@{ value = @((New-AuditRecord 'o1' 'AppLaunched' 'u@x' $script:now)) })
        $h = New-Handle @('powerapps', 'flow', 'copilot') 1; $h.IngestionEnabled = $null
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $r.AuditLogLoaded | Should -BeTrue; $r.SkipReason | Should -BeExactly ''; $script:warn.Count | Should -Be 0
    }
}


# ---------------------------------------------------------------------------------------------------------------------
# The drain on the console (2026-10-31): a line when it starts, at most one a minute while it waits, and why it ended
# ---------------------------------------------------------------------------------------------------------------------
# The drain may wait up to -WaitMinutes (15 by default) and its progress bar was its only sign of life while it did: many hosts do not
# show a bar and no transcript carries one, so a live run that waited its full 15 minutes looked hung. Write-Host is recorded here with
# the fake clock, its colour and the number of progress calls made so far, so a test can tell WHEN a line was written and which progress
# update it sat beside. The recorder reads and writes globals only (harness H1, H2) and is declared inside InModuleScope, as
# Initialize-DrainTest declares its own, which it replaces: the same mock declared from the test with -ModuleName does run, but its body
# sees an empty $Object (Pester 5.7.1, measured 2026-10-31 with a two-mock spike).

Describe 'Complete-AuditLogQueries -- the console lines while the drain waits' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
        $global:LoaAuditConsoleAt = [System.Collections.Generic.List[hashtable]]::new()
        InModuleScope AuditLogCollection {
            Mock Write-Host {
                $global:LoaAuditTestCounter.console.Add([string]$Object)
                $global:LoaAuditTestFake.CallLog.Add('host')
                $global:LoaAuditConsoleAt.Add(@{ Text = [string]$Object; Color = [string]$ForegroundColor; At = $global:LoaAuditTestClock.T; Updates = $global:LoaAuditTestCounter.progress.Count })
            }
        }
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams; Remove-Variable -Name LoaAuditConsoleAt -Scope Global -ErrorAction SilentlyContinue } }

    It 'says what it reads and the longest it can take, before its first request: <Case>' -ForEach @(
        @{ Case = 'one search submitted, two waiting, a 7-minute bound'; Pending = 2; Wait = 7; Line = 'Reading the audit log: 1 search(es) submitted, 2 waiting to be submitted; this waits up to 7 minute(s) ...' }
        @{ Case = 'three searches submitted, none waiting, the default bound'; Pending = 0; Wait = 0; Line = 'Reading the audit log: 3 search(es) submitted, 0 waiting to be submitted; this waits up to 15 minute(s) ...' }
    ) {
        $h = New-Handle @('flow') 3
        for ($i = 3 - $Pending; $i -lt 3; $i++) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }
        $h.Pending = @($h.Slices | Where-Object { $_.Status -eq 'pending' })
        $script:fake.DefaultQuery = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $arguments = @{ Handle = $h; SkippedWarnings = $script:warn }
        if ($Wait -gt 0) { $arguments.WaitMinutes = $Wait }
        Complete-AuditLogQueries @arguments | Out-Null
        $script:fake.CallLog[0] | Should -BeExactly 'host' -Because 'the line is written before the first submission, poll or page'
        @($script:fake.CallLog | Where-Object { $_ -ne 'host' }).Count | Should -BeGreaterThan 0 -Because 'the drain went on to make requests, or the order above proves nothing'
        $global:LoaAuditConsoleAt[0].Text | Should -BeExactly "  $Line"
        $global:LoaAuditConsoleAt[0].Color | Should -Be 'DarkGreen'
        @(Get-LoggedMessages 'INFO')[0] | Should -BeExactly $Line -Because 'the log carries the same text, so it shows when the drain began'
        @($global:LoaAuditConsoleAt | Where-Object { $_.Text -clike '  Reading the audit log: *' }).Count | Should -Be 1
    }
    It 'writes a line while it waits about once a minute, not on every poll, with the counts of the progress update beside it' {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }) * 15 + @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -PollSeconds 10 -SkippedWarnings $script:warn | Out-Null
        $updates = @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed })
        $updates.Count | Should -Be 16 -Because 'one progress update per round: fifteen polls that find the search running and the one that finds it done, ten seconds apart'
        $waiting = @($global:LoaAuditConsoleAt | Where-Object { $_.Text -clike '    Still reading the audit log after *' })
        $waiting.Count | Should -Be 2 -Because 'the rounds span 150 seconds of the drain''s clock: a line at 60 and at 120 seconds, not one per poll'
        @($waiting | ForEach-Object { ($_.At - $script:now).TotalSeconds }) | Should -Be @(60, 120)
        $waiting[0].Text | Should -BeExactly '    Still reading the audit log after 1 of up to 15 minute(s): 0 of 1 slice(s) finished, 1 running, 0 waiting to be submitted'
        $waiting[1].Text | Should -BeExactly '    Still reading the audit log after 2 of up to 15 minute(s): 0 of 1 slice(s) finished, 1 running, 0 waiting to be submitted'
        foreach ($line in $waiting) {
            $line.Text.EndsWith(': ' + $updates[$line.Updates - 1].Status) | Should -BeTrue -Because 'the line shows the counts of the progress update written just before it'
            $line.Color | Should -Be 'DarkGreen'
        }
        @(Get-LoggedMessages 'INFO' | Where-Object { $_ -clike '*Still reading*' }).Count | Should -Be 0 -Because 'the line while waiting is for the console; the log has the first and the last line'
    }
    It 'never writes two lines while waiting less than a minute apart, nor leaves much more than a minute between them, polling every <Poll> seconds' -ForEach @(
        @{ Poll = 7 }, @{ Poll = 25 }, @{ Poll = 60 }
    ) {
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -WaitMinutes 5 -PollSeconds $Poll -SkippedWarnings $script:warn | Out-Null
        $rounds = @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed }).Count
        $waiting = @($global:LoaAuditConsoleAt | Where-Object { $_.Text -clike '    Still reading the audit log after *' })
        foreach ($line in $waiting) {
            $minutes = [int][math]::Floor(($line.At - $script:now).TotalMinutes)
            $line.Text | Should -BeExactly "    Still reading the audit log after $minutes of up to 5 minute(s): 0 of 1 slice(s) finished, 1 running, 0 waiting to be submitted" -Because 'the line names the whole minutes spent and the drain''s own bound'
        }
        $times = @($waiting | ForEach-Object { ($_.At - $script:now).TotalSeconds })
        $times.Count | Should -BeGreaterOrEqual 3 -Because 'a drain that waits five minutes writes a line in each of its later minutes'
        $times.Count | Should -BeLessThan $rounds -Because 'not one per poll'
        $previous = 0
        foreach ($at in $times) {
            ($at - $previous) | Should -BeGreaterOrEqual 60 -Because 'at most one line a minute'
            ($at - $previous) | Should -BeLessThan (60 + $Poll + 1) -Because 'the first round that starts a minute after the last line writes the next'
            $previous = $at
        }
    }
    It 'ends with one line that says why it stopped, the same text as the summary in the log: <Case>' -ForEach @(
        @{ Case = 'nothing left to read'; Setup = 'done'; Color = 'DarkGreen'; Line = 'Audit log: 0 record(s), 1 of 1 slice(s) drained, 3 family(ies) complete, 7-day window; nothing left to read' }
        @{ Case = 'the time limit with a search still running'; Setup = 'deadline'; Color = 'Yellow'; Line = 'Audit log: 0 record(s), 1 of 2 slice(s) drained, 2 family(ies) complete, 7-day window; stopped at the 1-minute limit with 1 search(es) still running' }
        @{ Case = 'the time limit with a search running and slices never submitted'; Setup = 'deadline-queued'; Color = 'Yellow'; Line = 'Audit log: 0 record(s), 0 of 3 slice(s) drained, 2 family(ies) complete, 21-day window; stopped at the 1-minute limit with 1 search(es) still running and 2 not submitted' }
        @{ Case = 'submitting stopped with nothing running'; Setup = 'closed'; Color = 'Yellow'; Line = 'Audit log: 0 record(s), 1 of 2 slice(s) drained, 2 family(ies) complete, 14-day window; submitting stopped with 1 slice(s) not submitted' }
        @{ Case = 'an unexpected error'; Setup = 'fault'; Color = 'Yellow'; Line = 'Audit log: 0 record(s), 0 of 1 slice(s) drained, 2 family(ies) complete, 7-day window; stopped on an unexpected error' }
    ) {
        $arguments = @{ SkippedWarnings = $script:warn }
        switch ($Setup) {
            'done' {
                $arguments.Handle = New-Handle @('flow') 1
                $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
            }
            'deadline' {
                $arguments.Handle = New-Handle @('flow', 'copilot') 1; $arguments.WaitMinutes = 1; $arguments.PollSeconds = 20
                $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.Queries['copilot-0'] = @(@{ status = 'running' })
            }
            'deadline-queued' {
                $h = New-Handle @('flow') 3; foreach ($i in 1, 2) { $h.Slices[$i].QueryId = ''; $h.Slices[$i].Status = 'pending' }; $h.Pending = @($h.Slices[1], $h.Slices[2])
                $arguments.Handle = $h; $arguments.WaitMinutes = 1; $arguments.PollSeconds = 30
                $script:fake.Queries['flow-0'] = @(@{ status = 'running' }); $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 5000 })
            }
            'closed' {
                $h = New-Handle @('flow') 2; $h.Slices[1].QueryId = ''; $h.Slices[1].Status = 'pending'; $h.Pending = @($h.Slices[1])
                $arguments.Handle = $h
                $script:fake.Queries['flow-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }); $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 5000 })
            }
            'fault' {
                $arguments.Handle = New-Handle @('flow') 1
                $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
                Mock Read-AuditLogSlice { throw 'boom' } -ModuleName AuditLogCollection
            }
        }
        Complete-AuditLogQueries @arguments | Out-Null
        $closing = @($global:LoaAuditConsoleAt | Where-Object { $_.Text -clike '    Audit log: *' })
        $closing.Count | Should -Be 1
        $global:LoaAuditConsoleAt[-1].Text | Should -BeExactly $closing[0].Text -Because 'it is the last console line of the drain'
        $closing[0].Text | Should -BeExactly "    $Line"
        $closing[0].Color | Should -Be $Color
        $summary = @(Get-LoggedMessages 'INFO' | Where-Object { $_ -clike 'Audit log: *' })
        $summary.Count | Should -Be 1
        $summary[0] | Should -BeExactly $Line
        $closing[0].Text | Should -BeExactly ('    ' + $summary[0]) -Because 'the console and the log carry one text, so they cannot disagree'
    }
}


# ---------------------------------------------------------------------------------------------------------------------
# Task 5: the module surface, the parameters and the reworded submit warning (brief decision 10)
# ---------------------------------------------------------------------------------------------------------------------

Describe 'Complete-AuditLogQueries -- parameters and the module surface' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'exports Complete-AuditLogQueries and Get-AuditLogDefaultResult' {
        $exported = (Get-Module AuditLogCollection).ExportedCommands
        $exported.ContainsKey('Complete-AuditLogQueries') | Should -BeTrue; $exported.ContainsKey('Get-AuditLogDefaultResult') | Should -BeTrue
    }
    It 'keeps <Helper> private, defined in the module' -ForEach (@(
        'Get-AuditLogFamilyResult', 'Initialize-AuditLogDrainState', 'Invoke-AuditLogDrainLoop', 'Invoke-AuditLogDrainRequest', 'Submit-AuditLogPendingSlice', 'Read-AuditLogRunningSlice',
        'Read-AuditLogSlice', 'Read-AuditLogSliceRecord', 'Add-AuditLogDrainedRecord', 'Wait-AuditLogDrain', 'Write-AuditLogDrainProgress', 'Get-AuditLogDrainResult',
        'Get-AuditLogFamilyTally', 'Write-AuditLogDrainWarning', 'Write-AuditLogDrainSummary', 'Get-AuditLogObservation', 'Test-AuditLogPromptFlag', 'Get-AuditLogQueryUri',
        'Get-AuditLogMember', 'Get-AuditLogQueryProgress', 'Get-AuditLogNextLink', 'Close-AuditLogDrainSlice', 'Get-AuditLogDrainNow',
        'Get-AuditLogCopilotIdentity', 'Get-AuditLogCopilotEventData', 'Get-AuditLogCopilotHostLabel', 'Measure-AuditLogWait',
        'Get-AuditLogAllowedLabel', 'Get-AuditLogIdentityForm', 'Get-AuditLogLicenceTypeCategory', 'Get-AuditLogActorCategory',
        'Get-AuditLogDrainStatus', 'Write-AuditLogDrainStart', 'Write-AuditLogDrainHeartbeat', 'Get-AuditLogDrainStopReason'
    ) | ForEach-Object { @{ Helper = $_ } }) {
        (Get-Module AuditLogCollection).ExportedCommands.ContainsKey($Helper) | Should -BeFalse -Because "$Helper is a private helper"
        InModuleScope AuditLogCollection -Parameters @{ name = $Helper } { param($name) [bool](Get-Command $name -ErrorAction SilentlyContinue) } | Should -BeTrue -Because "the pin must see $Helper, which the module is expected to define"
    }
    It 'takes the plan''s parameters, Handle mandatory' {
        $command = Get-Command Complete-AuditLogQueries
        foreach ($name in 'Handle', 'WaitMinutes', 'SkippedWarnings', 'Clock', 'Sleep', 'PollSeconds', 'Observe') { $command.Parameters.ContainsKey($name) | Should -BeTrue -Because $name }
        @($command.Parameters['Handle'].Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] })[0].Mandatory | Should -BeTrue
        $command.Parameters['Handle'].ParameterType | Should -Be ([hashtable])
        $command.Parameters['SkippedWarnings'].ParameterType | Should -Be ([System.Collections.Generic.List[string]])
        $command.Parameters['Observe'].ParameterType | Should -Be ([scriptblock])
    }
    It 'rejects <Case> before any request' -ForEach @(
        @{ Case = 'a WaitMinutes of 0'; Arguments = @{ WaitMinutes = 0 } }, @{ Case = 'a WaitMinutes of 181'; Arguments = @{ WaitMinutes = 181 } },
        @{ Case = 'a PollSeconds of 0'; Arguments = @{ PollSeconds = 0 } }, @{ Case = 'a PollSeconds of 301'; Arguments = @{ PollSeconds = 301 } }
    ) {
        { Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) @Arguments } | Should -Throw -ExpectedMessage '*Cannot validate argument on parameter*'
        $script:fake.PollLog.Count | Should -Be 0; $script:fake.PostCalls | Should -Be 0
    }
    It 'stops a drain that loops without ever sleeping: its default fake clock throws past 5000 reads, so a runaway fails a test instead of hanging the suite' {
        (& $global:LoaAuditDrainClock) | Should -Be $global:LoaAuditTestClock.T
        $global:LoaAuditDrainClockReads | Should -Be 1
        $global:LoaAuditDrainClockReads = $global:LoaAuditDrainCap
        { & $global:LoaAuditDrainClock } | Should -Throw -ExpectedMessage 'runaway*'
        $global:LoaAuditDrainClockReads = 0
        Complete-AuditLogQueries -Handle (New-Handle @('flow') 1) -SkippedWarnings $script:warn | Out-Null
        $global:LoaAuditDrainClockReads | Should -BeGreaterThan 0 -Because 'the drain reads the default clock this guard wraps, so every read it makes is counted'
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 2a, the Task 5 review items A to D: a wait the request wrapper refuses is not spun on (A), the runaway guards (B and C), and
# the drain's deadline counts from the drain's start (D). Item E (the budget warning) is pinned in the Start-AuditLogQueries Describes.
# ---------------------------------------------------------------------------------------------------------------------

Describe 'Measure-AuditLogWait -- the one rule for a wait the request wrapper and the drain share (Task 5 review item A)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
    }
    It 'answers a wait with the whole seconds it takes, rounded up, or -1 when it leaves under one whole second of the deadline: <Case>' -ForEach @(
        @{ Case = 'exactly one whole second left'; Now = 0; NotBefore = 30; Deadline = 31; Expected = 30 }
        @{ Case = 'a fraction under one whole second left'; Now = 0; NotBefore = 30; Deadline = 30.9; Expected = -1 }
        @{ Case = 'a fractional wait rounds up'; Now = 0; NotBefore = 44.3; Deadline = 300; Expected = 45 }
        @{ Case = 'the rounding up eats the last whole second'; Now = 0.002; NotBefore = 58.5; Deadline = 60.001; Expected = -1 }
        @{ Case = 'the same wait one alignment later'; Now = 0.6; NotBefore = 58.5; Deadline = 60.001; Expected = 58 }
        @{ Case = 'no second to spare at all'; Now = 0; NotBefore = 59.5; Deadline = 60; Expected = -1 }
    ) {
        $answer = InModuleScope AuditLogCollection -Parameters @{ at = $script:now.AddSeconds($Now); until = $script:now.AddSeconds($NotBefore); by = $script:now.AddSeconds($Deadline) } {
            param($at, $until, $by)
            Measure-AuditLogWait -Now $at -NotBefore $until -Deadline $by
        }
        $answer | Should -BeOfType [int]
        $answer | Should -Be $Expected
    }
    It 'is the rule the request wrapper applies: it waits exactly when the answer is not -1, and refuses without sleeping when it is: <Case>' -ForEach @(
        @{ Case = 'exactly one whole second left'; Now = 0; NotBefore = 30; Deadline = 31; Expected = 30 }
        @{ Case = 'a fraction under one whole second left'; Now = 0; NotBefore = 30; Deadline = 30.9; Expected = -1 }
        @{ Case = 'a fractional wait rounds up'; Now = 0; NotBefore = 44.3; Deadline = 300; Expected = 45 }
        @{ Case = 'the rounding up eats the last whole second'; Now = 0.002; NotBefore = 58.5; Deadline = 60.001; Expected = -1 }
        @{ Case = 'the same wait one alignment later'; Now = 0.6; NotBefore = 58.5; Deadline = 60.001; Expected = 58 }
        @{ Case = 'no second to spare at all'; Now = 0; NotBefore = 59.5; Deadline = 60; Expected = -1 }
    ) {
        Mock Invoke-GraphWithRetry { @{ ok = 1 } } -ModuleName AuditLogCollection
        $global:LoaAuditTestClock.T = $script:now.AddSeconds($Now)
        $outcome = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds($Deadline); NotBeforeUtc = $script:now.AddSeconds($NotBefore) }
        if ($Expected -ge 0) {
            $outcome.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @($Expected)
        }
        else {
            $outcome.Ok | Should -BeFalse; $outcome.Throttled | Should -BeTrue; $global:LoaAuditTestSleeps.Count | Should -Be 0
            $outcome.NotBeforeUtc | Should -Be $script:now.AddSeconds($NotBefore)
            Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 0
        }
    }
}

Describe 'Complete-AuditLogQueries -- a submission that waits for a not-before time does not spin (Task 5 review item A)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    # The request wrapper refuses a wait that leaves under one whole second of the deadline AFTER rounding it up to whole seconds, and
    # the drain used to close submission only when the not-before time was within the last second of the deadline. In between, with
    # nothing in flight, every round called the wrapper, was refused without a sleep and went round again until the clock (here a
    # real-looking one, a little later on every read) happened to realign: 500 to 10,001 rounds, and as many progress updates, before
    # the first sleep (the reviewer's probe, 2026-10-18). A fixed fake clock hides this, because it never moves without a sleep.
    It 'closes submission at once, without a spin, when the wait would leave under a whole second of the drain: <Case>' -ForEach @(
        @{ Case = 'a not-before time 58.5 s into a 60 s drain, the clock moving 1 ms per read'; NotBefore = 58.5; StepTicks = 10000 }
        @{ Case = 'a not-before time 59.0005 s into a 60 s drain, the clock moving 1 ms per read'; NotBefore = 59.0005; StepTicks = 10000 }
        @{ Case = 'a not-before time 58.5 s into a 60 s drain, the clock moving 0.1 ms per read'; NotBefore = 58.5; StepTicks = 1000 }
    ) {
        $global:LoaAuditDrainStepTicks = $StepTicks
        $h = New-WaitingHandle $NotBefore
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        $updates = @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed })
        $updates.Count | Should -BeLessOrEqual 3 -Because "a wait the request wrapper refuses is no round to repeat: the drain wrote $($updates.Count) progress updates and read the clock $($global:LoaAuditDrainClockReads) times"
        $global:LoaAuditDrainClockReads | Should -BeLessOrEqual 40
        $script:fake.PostCalls | Should -Be 0
        $global:LoaAuditTestSleeps.Count | Should -Be 0 -Because 'a wait that leaves under a whole second of the deadline is a wait for nothing'
        $h.Slices[0].Status | Should -BeExactly 'pending'; @($h.Pending).Count | Should -Be 1
        $r.Families.flow.SliceCount | Should -Be 1; $r.Families.flow.SlicesDrained | Should -Be 0; $r.Families.flow.Complete | Should -BeFalse
        $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not submitted'
    }
    It 'still waits out a not-before time that fits, once, and then submits and reads the search: <Case>' -ForEach @(
        @{ Case = '30 s into a 15-minute drain, the clock moving 1 ms per read'; NotBefore = 30; StepTicks = 10000; Sleeps = @(30) }
        @{ Case = '30.4 s into a 15-minute drain, the clock moving 1 ms per read (the wait rounds up)'; NotBefore = 30.4; StepTicks = 10000; Sleeps = @(31) }
        @{ Case = '30 s into a 15-minute drain, the clock fixed'; NotBefore = 30; StepTicks = 0; Sleeps = @(30) }
    ) {
        $global:LoaAuditDrainStepTicks = $StepTicks
        $script:fake.Queries['posted-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $h = New-WaitingHandle $NotBefore
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $global:LoaAuditTestSleeps | Should -Be $Sleeps
        $script:fake.Posts | Should -Be 1; $script:fake.PostTimes[0] | Should -BeGreaterOrEqual $h.NotBeforeUtc -Because 'no submission before the not-before time'
        $h.Slices[0].Status | Should -BeExactly 'submitted'; $h.Slices[0].QueryId | Should -BeExactly 'posted-1'
        $r.Families.flow.SlicesDrained | Should -Be 1; $r.Families.flow.Complete | Should -BeTrue
        @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed }).Count | Should -BeLessOrEqual 3
        $script:warn.Count | Should -Be 0
    }
    # The clock moves between the wrapper's refusal and the drain's own check. Here it crosses a whole-second boundary in between: at 0.1 s
    # the wrapper rounds a wait for 58.5 s up to 59 s, which leaves 0.9 s of the 60 s drain, and refuses; at 0.6 s the same wait rounds up
    # to 58 s and leaves 1.4 s, so the check finds that the wait fits and does not close submission. The next round's wrapper call waits
    # and submits. The loop costs one more round and does not spin.
    It 'costs one more round, not a spin, when the clock crosses a whole-second boundary between the wrapper''s refusal and the drain''s check' {
        $global:LoaAuditDrainStepTicks = 10000
        $global:LoaAuditDrainScriptedTimes = [System.Collections.Generic.Queue[datetime]]::new([datetime[]]@($script:now, $script:now.AddSeconds(0.1), $script:now.AddSeconds(0.6)))
        $script:fake.Queries['posted-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $h = New-WaitingHandle 58.5
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed }).Count | Should -Be 2 -Because 'the refused round and the round that waits and submits'
        $global:LoaAuditTestSleeps | Should -Be @(58)
        $script:fake.Posts | Should -Be 1; $script:fake.PostTimes[0] | Should -BeGreaterOrEqual $h.NotBeforeUtc
        $h.Slices[0].Status | Should -BeExactly 'submitted'; $r.Families.flow.Complete | Should -BeTrue
        $script:warn.Count | Should -Be 0
    }
    It 'waits out the not-before time of a submission that was throttled with nothing in flight, and submits after it, in two rounds' {
        $script:fake.PostScript = @(1..6 | ForEach-Object { @{ Status = 503; RetryAfter = 0 } })
        $script:fake.Queries['posted-1'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $h = New-Handle @('flow') 1; $h.Slices[0].QueryId = ''; $h.Slices[0].Status = 'pending'; $h.Pending = @($h.Slices[0])
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn
        $global:LoaAuditTestSleeps | Should -Be @(2, 4, 8, 16, 32, 64) -Because 'the wrapper backs off between its six attempts, then the 64 s it handed back is waited out before the seventh'
        $script:fake.PostCalls | Should -Be 7; $script:fake.Posts | Should -Be 1
        @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed }).Count | Should -Be 2 -Because 'one round for the throttle, one for the submission that follows the wait'
        $r.Families.flow.Complete | Should -BeTrue; $script:warn.Count | Should -Be 0
    }
    It 'closes submission when a throttled submission''s not-before time cannot be waited out inside the drain, and leaves the slice pending' {
        $script:fake.PostScript = @(1..6 | ForEach-Object { @{ Status = 503; RetryAfter = 0 } })
        $h = New-Handle @('flow') 1; $h.Slices[0].QueryId = ''; $h.Slices[0].Status = 'pending'; $h.Pending = @($h.Slices[0])
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 1 -SkippedWarnings $script:warn
        $h.Slices[0].Status | Should -BeExactly 'pending'
        $r.Families.flow.Complete | Should -BeFalse; $script:warn.Count | Should -Be 1; $script:warn[0] | Should -Match '1 not submitted'
        @($global:LoaAuditTestCounter.progress | Where-Object { -not $_.Completed }).Count | Should -BeLessOrEqual 3
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 6, Task 2a review residual: Submit-AuditLogPendingSlice is bounded by the queue it was given
# ---------------------------------------------------------------------------------------------------------------------
# The Task 2a reviewer's mutant R28 turned the in-flight limit's `return` into `continue`: a pass that settles nothing and does not end the
# call, so the loop went round with no request, no clock read and no progress update, and the container hung until its timeout. A call
# now makes at most as many passes as it has queued slices, plus one; a pass beyond that closes submission and says so. The first two
# tests below call the loop with the in-flight limit or the not-before gate in the way: on that mutant they FAIL (submission closed, one
# WARN) instead of hanging.

Describe 'Submit-AuditLogPendingSlice -- a call is bounded by the queue it was given' {
    BeforeAll {
        # The drain state of a flow handle with $Running submitted searches and $Queued pending slices (newest first) and the in-flight limit
        # $Limit, built by the module's own Initialize-AuditLogDrainState with the drain's guarded fake clock.
        function script:New-PassState([int]$Running, [int]$Queued, [int]$Limit) {
            $handle = New-Handle @('flow') ($Running + $Queued)
            for ($index = $Running; $index -lt ($Running + $Queued); $index++) { $handle.Slices[$index].QueryId = ''; $handle.Slices[$index].Status = 'pending' }
            $handle.Pending = @($handle.Slices | Where-Object { $_.Status -eq 'pending' })
            $handle.MaxInFlight = $Limit
            InModuleScope AuditLogCollection -Parameters @{ handle = $handle; deadline = $script:now.AddMinutes(15); tick = $global:LoaAuditDrainClock; sleepBlock = $global:LoaAuditTestAdvance } {
                param($handle, $deadline, $tick, $sleepBlock)
                Initialize-AuditLogDrainState -Handle $handle -Deadline $deadline -WaitMinutes 15 -Clock $tick -Sleep $sleepBlock -PollSeconds 10
            }
        }
        # One call of the submission loop on a state from New-PassState.
        function script:Invoke-PendingPass($State) {
            InModuleScope AuditLogCollection -Parameters @{ state = $State } { param($state) Submit-AuditLogPendingSlice -State $state }
        }
    }
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'ends the call at the first pass when the in-flight limit is reached: the queue is untouched, submission stays open and nothing is written' {
        $state = New-PassState 2 3 2
        Invoke-PendingPass $state
        $state.Queue.Count | Should -Be 3 -Because 'the limit leaves the queue for a later round'
        $state.SubmitClosed | Should -BeFalse -Because 'a full house is no reason to stop submitting for good'
        $script:fake.PostCalls | Should -Be 0
        @(Get-LoggedMessages 'WARN').Count | Should -Be 0
    }
    It 'ends the call at the first pass when a not-before time is still ahead and searches are in flight: the queue is untouched and submission stays open' {
        $state = New-PassState 1 3 40
        $state.NotBefore = $script:now.AddSeconds(30)
        Invoke-PendingPass $state
        $state.Queue.Count | Should -Be 3; $state.SubmitClosed | Should -BeFalse
        $script:fake.PostCalls | Should -Be 0
        @(Get-LoggedMessages 'WARN').Count | Should -Be 0
    }
    It 'makes one pass per slice that fits and no more, and never trips its bound on a sound queue: <Case>' -ForEach @(
        @{ Case = 'three slices, room for all'; Running = 0; Queued = 3; Limit = 40; Posts = 3; Left = 0; PostScript = @() }
        @{ Case = 'six slices, room for four'; Running = 0; Queued = 6; Limit = 4; Posts = 4; Left = 2; PostScript = @() }
        @{ Case = 'one slice, none left to submit'; Running = 0; Queued = 1; Limit = 40; Posts = 1; Left = 0; PostScript = @() }
        @{ Case = 'three slices, the second refused for good'; Running = 0; Queued = 3; Limit = 40; Posts = 3; Left = 0; PostScript = @($null, @{ Status = 400; RetryAfter = 0 }, $null) }
        @{ Case = 'twenty-six slices (the longest window), room for twenty'; Running = 0; Queued = 26; Limit = 20; Posts = 20; Left = 6; PostScript = @() }
    ) {
        $script:fake.PostScript = $PostScript
        $state = New-PassState $Running $Queued $Limit
        Invoke-PendingPass $state
        $script:fake.PostCalls | Should -Be $Posts
        $state.Queue.Count | Should -Be $Left
        $state.SubmitClosed | Should -BeFalse
        @(Get-LoggedMessages 'WARN').Count | Should -Be 0
    }
    It 'ends a call whose queue never gets shorter after at most the queued slices plus one passes: it closes submission and says so once' {
        $state = New-PassState 0 3 40
        $global:LoaAuditTestCounter.state = $state
        InModuleScope AuditLogCollection {
            Mock Submit-AuditLogSlice {
                # Answers "accepted" and puts a slice back on the queue before the loop takes one off, so the queue never gets shorter: the
                # state a loop that settles nothing would be in. Past 50 calls the mock throws, so a loop without a bound fails the test
                # instead of hanging it.
                $global:LoaAuditTestCounter.v++
                if ($global:LoaAuditTestCounter.v -gt 50) { throw 'runaway: the submission loop made more than 50 passes' }
                $global:LoaAuditTestCounter.state.Queue.Add(@{ Slice = @{ Family = 'flow'; Index = 99; QueryId = ''; Status = 'pending' }; Family = 'flow'; Ticks = [long]0; QueryId = ''; Phase = 'queued'; Outcome = ''; NextPollUtc = $null })
                @{ Kind = 'accepted'; QueryId = 'q'; Status = 0; NotBeforeUtc = $null; Detail = '' }
            }
        }
        { Invoke-PendingPass $state } | Should -Not -Throw
        $global:LoaAuditTestCounter.v | Should -Be 4 -Because 'three queued slices allow three passes and one more'
        $state.SubmitClosed | Should -BeTrue -Because 'a loop that cannot settle its queue stops submitting for good'
        $state.Queue.Count | Should -Be 3
        $logged = @(Get-LoggedMessages 'WARN'); $logged.Count | Should -Be 1
        $logged[0] | Should -BeExactly 'Audit log - submission stopped: the submission loop settled no queued search within the passes it could need, so the searches not yet submitted are left pending.'
    }
}

Describe 'The drain test guards (Task 5 review items B and C)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'counts every Write-Progress call of the drain and throws past the cap, so a drain that loops without reading the clock fails a test' {
        $cap = $global:LoaAuditDrainCap
        $cap | Should -Be 5000
        InModuleScope AuditLogCollection { Write-Progress -Activity 'a' -Status 's' -PercentComplete 1 }
        $global:LoaAuditDrainProgressCalls | Should -Be 1
        $global:LoaAuditDrainProgressCalls = $cap
        { InModuleScope AuditLogCollection { Write-Progress -Activity 'a' } } | Should -Throw -ExpectedMessage '*runaway*'
        $global:LoaAuditDrainProgressCalls | Should -Be ($cap + 1)
        $global:LoaAuditDrainProgressCalls = 0
    }
    It 'stops a loop that never reads the clock within the cap, instead of hanging: every round writes one progress update' {
        # Mutant V03 of the Task 5 review (Wait ignores a closed submission when nothing runs) is this shape: no slice is running, so no
        # request and no clock read in the round, only the progress update. The clock guard alone never tripped and the container hung.
        Mock Wait-AuditLogDrain { $true } -ModuleName AuditLogCollection
        $h = New-Handle @('flow') 1; $h.Slices = @(); $h.Pending = @()
        { Complete-AuditLogQueries -Handle $h -SkippedWarnings $script:warn | Out-Null } | Should -Throw -ExpectedMessage '*runaway*Write-Progress*'
        $global:LoaAuditDrainClockReads | Should -BeLessOrEqual 5 -Because 'the loop read the clock only to start the drain, so only the progress cap could stop it'
        $global:LoaAuditDrainProgressCalls | Should -BeGreaterThan $global:LoaAuditDrainCap
        $global:LoaAuditDrainProgressCalls = 0
    }
    It 'fails a test whose drain tripped a cap, even when the test''s own assertions passed: <Case>' -ForEach @(
        @{ Case = 'the clock was read past the cap'; Variable = 'LoaAuditDrainClockReads' }
        @{ Case = 'Write-Progress was called past the cap'; Variable = 'LoaAuditDrainProgressCalls' }
    ) {
        Assert-DrainStayedUnderCaps
        Set-Variable -Name $Variable -Scope Global -Value ($global:LoaAuditDrainCap + 1)
        { Assert-DrainStayedUnderCaps } | Should -Throw
        Set-Variable -Name $Variable -Scope Global -Value $global:LoaAuditDrainCap
        Assert-DrainStayedUnderCaps
        Set-Variable -Name $Variable -Scope Global -Value 0
    }
}

Describe 'Complete-AuditLogQueries -- the deadline counts from the drain''s start (Task 5 review item D)' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    # Mutant V16 of the Task 5 review counted the deadline from Handle.WindowEndUtc: every existing test starts its drain at the
    # window's end, so that mutant read the same deadline and survived. A run drains at the END of stage 3, minutes after the
    # window closed, and a tenant with a slow collection before it could be hours after.
    It 'gives the drain its full WaitMinutes from the moment it starts, however long after the handle''s window ended: a search that succeeds at minute 14 is drained' {
        $h = New-Handle @('flow') 1
        $global:LoaAuditTestClock.T = $script:now.AddHours(3)
        $startedAt = $global:LoaAuditTestClock.T
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' }) * 84 + @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 15 -PollSeconds 10 -SkippedWarnings $script:warn
        $r.Families.flow.Complete | Should -BeTrue; $r.Families.flow.SlicesDrained | Should -Be 1
        $script:fake.PollCounts['flow-0'] | Should -Be 85
        ($global:LoaAuditTestClock.T - $startedAt).TotalSeconds | Should -Be 840
        $script:warn.Count | Should -Be 0
    }
    It 'stops at WaitMinutes after its own start, no sooner: a search that never finishes is polled until the last poll interval that fits' {
        $h = New-Handle @('flow') 1
        $global:LoaAuditTestClock.T = $script:now.AddHours(3)
        $startedAt = $global:LoaAuditTestClock.T
        $script:fake.Queries['flow-0'] = @(@{ status = 'running' })
        $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 2 -PollSeconds 10 -SkippedWarnings $script:warn
        $elapsed = ($global:LoaAuditTestClock.T - $startedAt).TotalSeconds
        $elapsed | Should -BeGreaterOrEqual 110 -Because 'the drain polls on until the next poll would not fit before the last whole second of its 120 s'
        $elapsed | Should -BeLessOrEqual 120
        $script:fake.PollCounts['flow-0'] | Should -Be 12
        $r.Families.flow.Complete | Should -BeFalse; $r.Families.flow.Loaded | Should -BeFalse
    }
}

Describe 'Start-AuditLogQueries -- the throttle warning is true when the submit budget ran out too' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'says "submission stopped: throttled, or the submit time budget ran out" for a 429 and for a spent budget alike, and repeats the budget only where a 429 adds its own detail' {
        $script:fake.PostScript = @(@{ Status = 429; RetryAfter = 900 })
        Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance | Out-Null
        $global:LoaAuditTestClock.T = $script:now.AddSeconds(500); $script:fake.PostScript = @()
        Start-AuditLogQueries -ReportPeriod D7 -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn -Clock $global:LoaAuditTestTick -Sleep $global:LoaAuditTestAdvance | Out-Null
        $script:warn.Count | Should -Be 2
        $script:warn[0] | Should -BeExactly 'Audit log - submission stopped at the powerapps search for slice 0: throttled, or the submit time budget ran out (HttpResponseException, status 429); the searches not yet submitted are left for the drain.'
        $script:warn[1] | Should -BeExactly 'Audit log - submission stopped at the powerapps search for slice 0: throttled, or the submit time budget ran out; the searches not yet submitted are left for the drain.' -Because 'a spent budget has no detail of its own to add to the lead'
        foreach ($line in $script:warn) { $line | Should -Not -Match 'submission was throttled' }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 6: the Exchange preflight, Get-UnifiedAuditLogIngestionState (modules/ExoCollection.psm1)
# ---------------------------------------------------------------------------------------------------------------------
# The first three Its are the plan's, verbatim. Their Should -BeTrue and -BeFalse are truthiness checks (Pester 5.7.1 passes -BeFalse for
# $null and for an empty string too, measured 2026-10-19), so the Its after them state the same facts strictly: a real [bool], a real $null.
# The global stub exists because Mock needs a command to replace; the Mock accepts the -ErrorAction Stop the module calls it with.

Describe 'Get-UnifiedAuditLogIngestionState' {
    BeforeAll { Import-Module "$PSScriptRoot\..\modules\ExoCollection.psm1" -Force -DisableNameChecking; function global:Get-AdminAuditLogConfig { } }
    AfterAll { Remove-Item Function:\Get-AdminAuditLogConfig -ErrorAction SilentlyContinue }
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
        $global:LoaAuditTestCounter.logs = [System.Collections.Generic.List[object]]::new()
        Mock Write-Log { $global:LoaAuditTestCounter.logs.Add(@{ Level = $Level; Message = $Message }) } -ModuleName ExoCollection
    }
    It 'no Exchange session returns null and calls nothing' {
        Mock Get-AdminAuditLogConfig { throw 'no' } -ModuleName ExoCollection
        Get-UnifiedAuditLogIngestionState -ExoConnected $false | Should -BeNullOrEmpty
        Should -Invoke Get-AdminAuditLogConfig -ModuleName ExoCollection -Times 0
    }
    It 'returns true for the text True and false for $false' {
        Mock Get-AdminAuditLogConfig { [pscustomobject]@{ UnifiedAuditLogIngestionEnabled = 'True' } } -ModuleName ExoCollection
        Get-UnifiedAuditLogIngestionState -ExoConnected $true | Should -BeTrue
        Mock Get-AdminAuditLogConfig { [pscustomobject]@{ UnifiedAuditLogIngestionEnabled = $false } } -ModuleName ExoCollection
        Get-UnifiedAuditLogIngestionState -ExoConnected $true | Should -BeFalse
    }
    It 'a thrown cmdlet returns null with one SkippedWarnings line' {
        Mock Get-AdminAuditLogConfig { throw 'denied' } -ModuleName ExoCollection
        $w = [System.Collections.Generic.List[string]]::new()
        Get-UnifiedAuditLogIngestionState -ExoConnected $true -SkippedWarnings $w | Should -BeNullOrEmpty; $w.Count | Should -Be 1
    }

    It 'returns a real boolean for <Kind> <Value>: the text is compared, never cast' -ForEach @(
        @{ Kind = 'the text'; Value = 'True'; Expected = $true }, @{ Kind = 'the text'; Value = 'true'; Expected = $true }, @{ Kind = 'the text'; Value = 'TRUE'; Expected = $true }, @{ Kind = 'the boolean'; Value = $true; Expected = $true }
        @{ Kind = 'the text'; Value = 'False'; Expected = $false }, @{ Kind = 'the text'; Value = 'false'; Expected = $false }, @{ Kind = 'the text'; Value = 'FALSE'; Expected = $false }, @{ Kind = 'the boolean'; Value = $false; Expected = $false }
    ) {
        $global:LoaAuditTestCounter.value = $Value
        Mock Get-AdminAuditLogConfig { [pscustomobject]@{ UnifiedAuditLogIngestionEnabled = $global:LoaAuditTestCounter.value } } -ModuleName ExoCollection
        $state = Get-UnifiedAuditLogIngestionState -ExoConnected $true
        $state | Should -BeOfType [bool]
        $state | Should -Be $Expected -Because 'a [bool] cast reads the non-empty text False as true; the text has to be compared'
        $global:LoaAuditTestCounter.logs.Count | Should -Be 0 -Because 'a state that was read writes no warning'
        Should -Invoke Get-AdminAuditLogConfig -ModuleName ExoCollection -Times 1 -Exactly
    }
    It 'reads <Case> as unread (null), never as off: one WARN and one SkippedWarnings line, the same text' -ForEach @(
        @{ Case = 'no object at all'; Mode = 'none'; Value = $null }
        @{ Case = 'an object without the property'; Mode = 'noproperty'; Value = $null }
        @{ Case = 'a null value'; Mode = 'value'; Value = $null }
        @{ Case = 'a blank value'; Mode = 'value'; Value = '' }
        @{ Case = 'a value that is neither True nor False'; Mode = 'value'; Value = 'maybe-ZZ' }
        @{ Case = 'a number'; Mode = 'value'; Value = 1 }
    ) {
        $global:LoaAuditTestCounter.mode = $Mode; $global:LoaAuditTestCounter.value = $Value
        Mock Get-AdminAuditLogConfig {
            if ($global:LoaAuditTestCounter.mode -eq 'none') { return }
            if ($global:LoaAuditTestCounter.mode -eq 'noproperty') { return [pscustomobject]@{ SomethingElse = 'ZZ' } }
            [pscustomobject]@{ UnifiedAuditLogIngestionEnabled = $global:LoaAuditTestCounter.value }
        } -ModuleName ExoCollection
        $warnings = [System.Collections.Generic.List[string]]::new()
        $state = Get-UnifiedAuditLogIngestionState -ExoConnected $true -SkippedWarnings $warnings
        ($null -eq $state) | Should -BeTrue -Because 'an answer that says neither True nor False says nothing about auditing; reading it as off would stop the lane on a claim nobody measured'
        $warnings.Count | Should -Be 1
        $global:LoaAuditTestCounter.logs.Count | Should -Be 1
        $global:LoaAuditTestCounter.logs[0].Level | Should -BeExactly 'WARN'
        $global:LoaAuditTestCounter.logs[0].Message | Should -BeExactly $warnings[0]
        $warnings[0] | Should -Not -Match 'ZZ'
    }
    It 'words its three warnings exactly, and names nothing of a failure but the exception type' {
        $warnings = [System.Collections.Generic.List[string]]::new()
        $state = Get-UnifiedAuditLogIngestionState -ExoConnected $false -SkippedWarnings $warnings
        ($null -eq $state) | Should -BeTrue
        $global:LoaAuditTestCounter.logs.Count | Should -Be 1
        $global:LoaAuditTestCounter.logs[0].Level | Should -BeExactly 'WARN'
        $global:LoaAuditTestCounter.logs[0].Message | Should -BeExactly 'Audit log - the unified audit log ingestion state was not read because Exchange Online is not connected; it is treated as unread.'
        $warnings.Count | Should -Be 0 -Because 'an absent Exchange session (-SkipEXO, or a connection that the connection stage already reported as failed) is no failure of this read, so SkippedWarnings stays empty; the run log carries the WARN'

        $global:LoaAuditTestCounter.logs.Clear()
        Mock Get-AdminAuditLogConfig { throw 'denied ZZ user@example.test https://zz.example/secret' } -ModuleName ExoCollection
        $state = Get-UnifiedAuditLogIngestionState -ExoConnected $true -SkippedWarnings $warnings
        ($null -eq $state) | Should -BeTrue
        $failed = 'Audit log - the unified audit log ingestion state could not be read (RuntimeException); it is treated as unread.'
        $warnings.Count | Should -Be 1; $warnings[0] | Should -BeExactly $failed
        $global:LoaAuditTestCounter.logs.Count | Should -Be 1; $global:LoaAuditTestCounter.logs[0].Message | Should -BeExactly $failed; $global:LoaAuditTestCounter.logs[0].Level | Should -BeExactly 'WARN'

        $global:LoaAuditTestCounter.logs.Clear(); $warnings.Clear()
        Mock Get-AdminAuditLogConfig { [pscustomobject]@{ UnifiedAuditLogIngestionEnabled = 'maybe' } } -ModuleName ExoCollection
        $state = Get-UnifiedAuditLogIngestionState -ExoConnected $true -SkippedWarnings $warnings
        ($null -eq $state) | Should -BeTrue
        $unusable = 'Audit log - the unified audit log ingestion state could not be read (the answer carried no True or False value); it is treated as unread.'
        $warnings.Count | Should -Be 1; $warnings[0] | Should -BeExactly $unusable
        $global:LoaAuditTestCounter.logs.Count | Should -Be 1; $global:LoaAuditTestCounter.logs[0].Message | Should -BeExactly $unusable
    }
    It 'does not throw and still writes its WARN when no SkippedWarnings list is given: <Case>' -ForEach @(
        @{ Case = 'the list is omitted'; Arguments = @{} }, @{ Case = 'the list is null'; Arguments = @{ SkippedWarnings = $null } }
    ) {
        Mock Get-AdminAuditLogConfig { throw 'denied' } -ModuleName ExoCollection
        $threw = $false; $state = 'unset'
        try { $state = Get-UnifiedAuditLogIngestionState -ExoConnected $true @Arguments } catch { $threw = $true }
        $threw | Should -BeFalse -Because 'an absent list is the optional-parameter contract, never an error'
        ($null -eq $state) | Should -BeTrue
        $global:LoaAuditTestCounter.logs.Count | Should -Be 1
    }
    It 'asks the cmdlet for a terminating error and handles the failure itself: a non-terminating error never reaches the error stream' {
        # A Pester mock cannot show this: the common parameter -ErrorAction Stop sets the preference inside the mocked function, but the
        # mock's body runs in a scope that does not see it (measured 2026-10-19), and an ambient Stop (this repo's suite worker sets one)
        # makes every error terminating anyway. So this test swaps in a REAL advanced function for the global stub and sets the global
        # preference to Continue for the call; both are put back in the finally block. A module that dropped its own -ErrorAction Stop
        # would let the stub's Write-Error through to the error stream.
        $warnings = [System.Collections.Generic.List[string]]::new()
        $savedPreference = $global:ErrorActionPreference
        try {
            $global:ErrorActionPreference = 'Continue'
            function global:Get-AdminAuditLogConfig { [CmdletBinding()] param() Write-Error 'not terminating ZZ' }
            $emitted = @(Get-UnifiedAuditLogIngestionState -ExoConnected $true -SkippedWarnings $warnings 2>&1)
        }
        finally {
            $global:ErrorActionPreference = $savedPreference
            function global:Get-AdminAuditLogConfig { }
        }
        @($emitted | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] }).Count | Should -Be 0 -Because 'the module calls the cmdlet with -ErrorAction Stop and handles the failure itself'
        $warnings.Count | Should -Be 1; $warnings[0] | Should -Not -Match 'ZZ'
        $global:LoaAuditTestCounter.logs.Count | Should -Be 1
    }
    It 'treats an omitted -ExoConnected as no Exchange session: null, and the cmdlet is not called' {
        Mock Get-AdminAuditLogConfig { throw 'must not be called' } -ModuleName ExoCollection
        $state = Get-UnifiedAuditLogIngestionState
        ($null -eq $state) | Should -BeTrue
        Should -Invoke Get-AdminAuditLogConfig -ModuleName ExoCollection -Times 0
    }
}

Describe 'ExoCollection.psm1 -- the export statement' {
    BeforeAll {
        $script:exoModulePath = (Resolve-Path "$PSScriptRoot\..\modules\ExoCollection.psm1").Path
        Import-Module $script:exoModulePath -Force -DisableNameChecking
        $tokens = $null
        $parseErrors = $null
        $script:exoAst = [System.Management.Automation.Language.Parser]::ParseFile($script:exoModulePath, [ref]$tokens, [ref]$parseErrors)
        $script:exoParseErrors = @($parseErrors)
    }
    It 'writes its function list to Export-ModuleMember positionally, with no named parameter, and exports exactly Get-ExoData and Get-UnifiedAuditLogIngestionState' {
        # PSScriptAnalyzer 1.25.0 resolves a named Export-ModuleMember parameter (CommandInfo.ResolveParameter) from two rules that run in
        # parallel, and one of them can throw a NullReferenceException: a named -Function there made ExoCollection.psm1 fail 4 of 20 cold
        # single-file analyses (measured 2026-10-18). The positional form exports the same functions.
        $script:exoParseErrors.Count | Should -Be 0
        $exportCalls = @($script:exoAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Export-ModuleMember' }, $true))
        $exportCalls.Count | Should -Be 1 -Because 'one export statement ends the module'
        $namedParameters = @($exportCalls[0].CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] })
        $namedParameters.Count | Should -Be 0 -Because "Export-ModuleMember carries a named parameter (-$($namedParameters.ParameterName -join ', -')); write the function list positionally"
        $listed = @($exportCalls[0].CommandElements | Select-Object -Skip 1 | ForEach-Object { if ($_ -is [System.Management.Automation.Language.ArrayLiteralAst]) { $_.Elements } else { $_ } } | ForEach-Object { $_.Value })
        $expected = @('Get-ExoData', 'Get-UnifiedAuditLogIngestionState')
        @($listed | Sort-Object) | Should -Be $expected -Because 'the statement lists the two functions of the module and no other'
        $module = Get-Module ExoCollection
        @($module.ExportedFunctions.Keys | Sort-Object) | Should -Be $expected -Because 'the imported module exports exactly those functions'
        @(Get-Command -Module ExoCollection | ForEach-Object Name | Sort-Object) | Should -Be $expected
        $module.ExportedCmdlets.Count | Should -Be 0; $module.ExportedAliases.Count | Should -Be 0; $module.ExportedVariables.Count | Should -Be 0
    }
    It 'carries the three-line positional-export comment of the audit module, word for word' {
        $commentAbove = {
            param([string]$Path)
            $lines = @(Get-Content -LiteralPath $Path)
            for ($index = 0; $index -lt $lines.Count; $index++) {
                if ($lines[$index] -match '^Export-ModuleMember') { return (($lines[($index - 3)..($index - 1)]) -join "`n") }
            }
            return $null
        }
        $fromExo = & $commentAbove $script:exoModulePath
        $fromAudit = & $commentAbove $script:auditLogModulePath
        $fromAudit | Should -Match '^# The function list is positional on purpose\.' -Because 'the reference comment is where this test expects it'
        $fromExo | Should -BeExactly $fromAudit
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------
# Task 7: the fifteen UserContext fields (fourteen when this Describe was written, fifteen since the Copilot identity fix of 2026-10-24) and Helpers' Set-AuditLogContextFields (the per-metric stamping table, spec section 5)
#
# Two Pester facts shape the assertions below (measured on Pester 5.7.1, 2026-10-19): Should -Be compares "Expected -eq Actual", so
# 0 | Should -Be '' FAILS but '' | Should -Be 0 PASSES (0 -eq '' is true in PowerShell). A blank field therefore cannot hide behind
# -Be 0 unless the type is pinned as well, which Assert-StampedZero and Assert-StampedBlank do. And Should -BeFalse accepts any falsy
# value, $null included, so a boolean answer is pinned with -BeOfType as well.
# ---------------------------------------------------------------------------------------------------------------------------------
Describe 'Set-AuditLogContextFields -- the per-metric stamping table' {
    BeforeAll {
        # Condition 5 of the absence predicate (PR 2): a measured zero needs the family on the collector's confirmation list, so this fixture confirms all three families;
        # tests/Helpers.Tests.ps1 pins the unconfirmed case.
        function script:New-StampTenant([object]$Profile, [hashtable]$Fam, [bool]$Cov = $true) { @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $Cov; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot'); AuditLogWindowDays = 90; AuditLogProfile = $Profile; AuditLogFamilies = $Fam } }
        function script:New-Fam([bool]$Complete, [bool]$Observed, [int]$DaysRead = 90) { @{ Loaded = $true; Complete = $Complete; PipelineObserved = $Observed; DaysRead = $DaysRead; RecordCount = [int]$Observed } }
        function script:New-Entry { @{ AppLaunches=0; AppsDistinct=0; AppLastLaunchUtc=''; FlowAuthoringEvents=0; CopilotInteractions=0; CopilotPrompts=''; CopilotDaysActive=0; CopilotLastInteractionUtc=''; CopilotHosts=''; CopilotGroundedInteractions=0; CopilotPluginsEnabled=0; AgentInteractions=0; AgentAuthoringEvents=0; CopilotOtherInteractions=0 } }
        # --- fixtures of the strengthening tests -----------------------------------------------------------------------------------
        # The fifteen fields (the plan's fourteen and the Copilot identity fix's MicrosoftAgentInteractions), and the three that hold text (a UTC date or a host list); the other twelve hold a count.
        $script:auditFieldNames = @('PpAppLaunches', 'PpAppsDistinct', 'PpAppLastLaunchUtc', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotPrompts', 'CopilotDaysActive', 'CopilotLastInteractionUtc', 'CopilotHosts', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions')
        $script:auditTextFields = @('PpAppLastLaunchUtc', 'CopilotLastInteractionUtc', 'CopilotHosts')
        # Every count and text of an entry at a distinct positive value, so a field read from the wrong key shows.
        function script:New-FullEntry { @{ AppLaunches = 4; AppsDistinct = 2; AppLastLaunchUtc = '2026-10-10T08:30:15Z'; FlowAuthoringEvents = 3; CopilotInteractions = 12; CopilotPrompts = 5; CopilotPromptsVerified = $false; CopilotDaysActive = 6; CopilotDaysVerified = $true; CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'; CopilotHosts = 'Chat 4; Teams 8'; CopilotGroundedInteractions = 7; CopilotPluginsEnabled = 2; AgentInteractions = 9; AgentAuthoringEvents = 1; CopilotOtherInteractions = 11 } }
        # The three family states the tests mix: read to the end and observed (absence measurable), observed but cut short, never observed.
        function script:Get-FamilyState([string]$Name) { switch ($Name) { 'measurable' { New-Fam $true $true } 'partial' { New-Fam $false $true 14 } 'dead' { New-Fam $false $false 0 } default { throw "unknown family state $Name" } } }
        function script:Get-StampedValues($Ctx) { $values = [ordered]@{}; foreach ($name in $script:auditFieldNames) { $values[$name] = $Ctx.$name }; $values }
        function script:Assert-StampedBlank($Value, [string]$What) {
            $Value | Should -BeOfType ([string]) -Because "$What is unread and must be the empty text, not a number"
            ([string]$Value).Length | Should -Be 0 -Because "$What is unread"
        }
        function script:Assert-StampedZero($Value, [string]$What) {
            $Value | Should -BeOfType ([int]) -Because "$What is a measured zero and must be the number 0, not blank text"
            $Value | Should -Be 0 -Because "$What is a measured zero"
        }
    }
    It 'leaves every field blank when the collection is not loaded' {
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant @{ AuditLogLoaded = $false }
        $ctx.PpAppLaunches | Should -Be ''; $ctx.CopilotInteractions | Should -Be ''
    }
    It 'stamps measured zeros only for families whose absence is measurable, blanks for the others' {
        $t = New-StampTenant @{} @{ powerapps = (New-Fam $true $true); flow = (New-Fam $false $true); copilot = (New-Fam $true $false) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $ctx.PpAppLaunches | Should -Be 0; $ctx.PpFlowAuthoringEvents | Should -Be ''; $ctx.CopilotInteractions | Should -Be ''; $ctx.PpAgentInteractions | Should -Be ''
    }
    It 'a launch beside an unread Copilot family leaves the Copilot fields blank; a zero-valued field in an entry is not copied as measured' {
        $e = New-Entry; $e.AppLaunches = 4; $e.AppsDistinct = 2; $e.AppLastLaunchUtc = '2026-10-10T00:00:00Z'
        $t = New-StampTenant @{ 'u@x' = $e } @{ powerapps = (New-Fam $false $true); flow = (New-Fam $false $true); copilot = (New-Fam $false $true) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $ctx.PpAppLaunches | Should -Be 4; $ctx.PpAppsDistinct | Should -Be 2; $ctx.PpAppLastLaunchUtc | Should -Be '2026-10-10T00:00:00Z'
        $ctx.PpFlowAuthoringEvents | Should -Be ''; $ctx.CopilotInteractions | Should -Be ''; $ctx.CopilotPrompts | Should -Be ''
    }
    It 'a partial-read positive is stamped: family Loaded with DaysRead 0 and no completeness still carries the prompt' {
        $e = New-Entry; $e.CopilotInteractions = 1; $e.CopilotPrompts = 1; $e.CopilotDaysActive = 1
        $t = New-StampTenant @{ 'u@x' = $e } @{ powerapps = (New-Fam $false $false 0); flow = (New-Fam $false $false 0); copilot = (New-Fam $false $true 0) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $ctx.CopilotPrompts | Should -Be 1; $ctx.CopilotInteractions | Should -Be 1; $ctx.PpAppLaunches | Should -Be ''
    }
    It 'copies positives even without the coverage switch and without a Copilot licence (positives never depend on either)' {
        $e = New-Entry; $e.CopilotInteractions = 7; $e.CopilotPrompts = 9; $e.CopilotHosts = 'Teams 7'
        $t = New-StampTenant @{ 'u@x' = $e } @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) } $false
        $ctx = [UserContext]::new(); $ctx.SkuList = @('SPE_E3'); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $ctx.CopilotInteractions | Should -Be 7; $ctx.CopilotPrompts | Should -Be 9; $ctx.CopilotHosts | Should -Be 'Teams 7'; $ctx.PpAppLaunches | Should -Be ''
    }
    It 'prompts stay blank when the entry carries no prompt figure even with interactions and a measurable family' {
        $e = New-Entry; $e.CopilotInteractions = 3; $e.CopilotPrompts = ''
        $t = New-StampTenant @{ 'u@x' = $e } @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $ctx.CopilotInteractions | Should -Be 3; $ctx.CopilotPrompts | Should -Be ''
    }
    It 'a metadata-backed zero prompt figure is stamped 0 only through the absence predicate: measurable family -> 0; partial read, no coverage switch or unverified metadata -> blank' {
        $e = New-Entry; $e.CopilotInteractions = 3; $e.CopilotPrompts = 0; $e.CopilotPromptsVerified = $true
        $measurable = @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } $measurable)
        $ctx.CopilotPrompts | Should -Be 0; $ctx.CopilotInteractions | Should -Be 3
        $partial = @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $false $true 0) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } $partial)
        $ctx.CopilotPrompts | Should -Be '' -Because 'a response-only page one followed by a failed page two is not a measured zero'; $ctx.CopilotInteractions | Should -Be 3
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } $measurable $false)
        $ctx.CopilotPrompts | Should -Be '' -Because 'no coverage switch, no measured zero'; $ctx.CopilotInteractions | Should -Be 3
        $e2 = New-Entry; $e2.CopilotInteractions = 3; $e2.CopilotPrompts = 0; $e2.CopilotPromptsVerified = $false
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e2 } $measurable)
        $ctx.CopilotPrompts | Should -Be '' -Because 'a zero that is not metadata-verified on every record is no figure'
    }
    It 'stamping finds an entry whose UPN differs in case' {
        $e = New-Entry; $e.FlowAuthoringEvents = 2
        $p = [System.Collections.Generic.Dictionary[string,hashtable]]::new([StringComparer]::OrdinalIgnoreCase); $p['U@X'] = $e
        $t = New-StampTenant $p @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $ctx.PpFlowAuthoringEvents | Should -Be 2
    }

    # ---- strengthening: what the plan's assertions above cannot see --------------------------------------------------------------
    It 'a measured zero is a real [int] 0 and an unread value a real empty [string]' {
        $t = New-StampTenant @{} @{ powerapps = (New-Fam $true $true); flow = (New-Fam $false $true); copilot = (New-Fam $true $false) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        Assert-StampedZero $ctx.PpAppLaunches 'PpAppLaunches (powerapps measurable)'
        Assert-StampedZero $ctx.PpAppsDistinct 'PpAppsDistinct (powerapps measurable)'
        Assert-StampedBlank $ctx.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (flow cut short)'
        Assert-StampedBlank $ctx.CopilotInteractions 'CopilotInteractions (copilot never observed)'
        Assert-StampedBlank $ctx.PpAgentInteractions 'PpAgentInteractions (copilot never observed)'
    }
    It 'with every family measurable and no entry, the eleven counts are measured zeros and the prompt figure, the dates and the host list stay blank' {
        $t = New-StampTenant @{} @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'nobody@x' -Tenant $t
        foreach ($name in $script:auditFieldNames) {
            if ($name -in $script:auditTextFields -or $name -eq 'CopilotPrompts') { Assert-StampedBlank $ctx.$name $name } else { Assert-StampedZero $ctx.$name $name }
        }
    }
    It 'with no family measurable, a user without an entry has all fifteen fields blank' {
        $t = New-StampTenant @{} @{ powerapps = (New-Fam $false $true); flow = (New-Fam $true $false); copilot = (New-Fam $false $false 0) }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'nobody@x' -Tenant $t
        foreach ($name in $script:auditFieldNames) { Assert-StampedBlank $ctx.$name $name }
    }
    It 'with the coverage switch off, no family is measurable whatever it read, so nothing is a zero' {
        $t = New-StampTenant @{} @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) } $false
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'nobody@x' -Tenant $t
        foreach ($name in $script:auditFieldNames) { Assert-StampedBlank $ctx.$name $name }
    }
    It 'copies every positive of a full entry, with the type it has, under every state of the collection: <State>' -ForEach @(
        @{ State = 'every family read to its end, switch on'; Fams = 'measurable'; Cov = $true }
        @{ State = 'every family cut short, switch off'; Fams = 'partial'; Cov = $false }
        @{ State = 'no family observed, switch off'; Fams = 'dead'; Cov = $false }
    ) {
        $family = Get-FamilyState $Fams
        $t = New-StampTenant @{ 'u@x' = (New-FullEntry) } @{ powerapps = $family; flow = $family; copilot = $family } $Cov
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        $expected = [ordered]@{ PpAppLaunches = 4; PpAppsDistinct = 2; PpAppLastLaunchUtc = '2026-10-10T08:30:15Z'; PpFlowAuthoringEvents = 3; PpAgentInteractions = 9; PpAgentAuthoringEvents = 1; CopilotInteractions = 12; CopilotPrompts = 5; CopilotDaysActive = 6; CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'; CopilotHosts = 'Chat 4; Teams 8'; CopilotGroundedInteractions = 7; CopilotPluginsEnabled = 2; CopilotOtherInteractions = 11 }
        foreach ($name in $expected.Keys) {
            $ctx.$name | Should -BeOfType $expected[$name].GetType() -Because "$name keeps the type of its value"
            $ctx.$name | Should -BeExactly $expected[$name] -Because "$name is an observed positive and is copied"
        }
    }
    It 'reads each metric against the predicate of its OWN family: only <Only> measurable' -ForEach @(
        @{ Only = 'powerapps'; Zeros = @('PpAppLaunches', 'PpAppsDistinct') }
        @{ Only = 'flow'; Zeros = @('PpFlowAuthoringEvents') }
        @{ Only = 'copilot'; Zeros = @('PpAgentInteractions', 'PpAgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotDaysActive', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions') }
    ) {
        $families = @{ powerapps = (New-Fam $false $false 0); flow = (New-Fam $false $false 0); copilot = (New-Fam $false $false 0) }
        $families[$Only] = New-Fam $true $true
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'nobody@x' -Tenant (New-StampTenant @{} $families)
        foreach ($name in $script:auditFieldNames) {
            if ($name -in $Zeros) { Assert-StampedZero $ctx.$name $name } else { Assert-StampedBlank $ctx.$name $name }
        }
    }
    It 'reads a zero-valued, empty or missing count as no observed activity, and a numeric text as its number' -ForEach @(
        # A NEGATIVE count is not in this table: counts are never negative, so a negative figure is an unknown and is unread whatever the family says (the Its below say
        # what it is), and neither is an UNREADABLE count.
        @{ Raw = 0; Measurable = 'measurable'; Expect = 0 }, @{ Raw = 0; Measurable = 'partial'; Expect = '' }
        @{ Raw = ''; Measurable = 'measurable'; Expect = 0 }, @{ Raw = ''; Measurable = 'partial'; Expect = '' }
        @{ Raw = '   '; Measurable = 'measurable'; Expect = 0 }, @{ Raw = '   '; Measurable = 'partial'; Expect = '' }
        @{ Raw = $null; Measurable = 'measurable'; Expect = 0 }, @{ Raw = $null; Measurable = 'partial'; Expect = '' }
        @{ Raw = '7'; Measurable = 'measurable'; Expect = 7 }, @{ Raw = '7'; Measurable = 'partial'; Expect = 7 }
        @{ Raw = ' 7 '; Measurable = 'measurable'; Expect = 7 }
    ) {
        $family = Get-FamilyState $Measurable
        $e = New-Entry; $e.AppLaunches = $Raw; $e.FlowAuthoringEvents = $Raw
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        if ($Expect -is [string]) { Assert-StampedBlank $ctx.PpAppLaunches 'PpAppLaunches'; Assert-StampedBlank $ctx.PpFlowAuthoringEvents 'PpFlowAuthoringEvents' }
        elseif ($Expect -eq 0) { Assert-StampedZero $ctx.PpAppLaunches 'PpAppLaunches'; Assert-StampedZero $ctx.PpFlowAuthoringEvents 'PpFlowAuthoringEvents' }
        else { $ctx.PpAppLaunches | Should -BeOfType ([int]); $ctx.PpAppLaunches | Should -Be $Expect; $ctx.PpFlowAuthoringEvents | Should -Be $Expect }
    }
    It 'reads a count that is there but unreadable as unread, never as a measured zero, even in a family whose absence IS measurable: <Name>' -ForEach @(
        @{ Name = 'text'; Raw = 'abc' }
        @{ Name = 'a fraction'; Raw = 3.5 }
        @{ Name = 'a fraction as text'; Raw = '3.5' }
        @{ Name = 'a number with a thousands separator'; Raw = '1,234' }
        @{ Name = 'a number beyond Int32'; Raw = [long]3000000000 }
        @{ Name = 'a number beyond Int32, as text'; Raw = '2147483648' }
        @{ Name = 'the boolean true'; Raw = $true }
        @{ Name = 'the boolean false'; Raw = $false }
        @{ Name = 'a list'; Raw = @(1, 2) }
        @{ Name = 'an empty list'; Raw = @() }
        @{ Name = 'a negative number'; Raw = -3 }
        @{ Name = 'a negative number as text'; Raw = '-3' }
        @{ Name = 'a table'; Raw = @{ Count = 1 } }
        @{ Name = 'an object'; Raw = [pscustomobject]@{ Count = 1 } }
    ) {
        # Every count field of the entry holds the same unreadable value. The predicate says absence is measurable, and still none of them may become 0:
        # the entry says something is there that the stamping cannot read, which is not the same fact as "nothing was seen".
        $family = Get-FamilyState 'measurable'
        $e = New-Entry
        foreach ($key in 'AppLaunches', 'AppsDistinct', 'FlowAuthoringEvents', 'AgentInteractions', 'AgentAuthoringEvents', 'MicrosoftAgentInteractions', 'CopilotInteractions', 'CopilotDaysActive', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions', 'CopilotPrompts') { $e[$key] = $Raw }
        $e.CopilotPromptsVerified = $true
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        foreach ($fieldName in $script:auditFieldNames) { Assert-StampedBlank $ctx.$fieldName "$fieldName (every count unreadable)" }
    }
    It 'reads each metric on its own when a neighbour is unreadable: a zero beside it is still a measured zero, a positive beside it is still copied, and a partial family stays blank' {
        $family = Get-FamilyState 'measurable'
        $e = New-Entry; $e.AppLaunches = 'abc'; $e.AppsDistinct = 3; $e.FlowAuthoringEvents = 0; $e.CopilotInteractions = 2.5; $e.CopilotDaysActive = 4; $e.CopilotDaysVerified = $true; $e.AgentInteractions = '1,000'
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedBlank $ctx.PpAppLaunches 'PpAppLaunches (unreadable)'
        $ctx.PpAppsDistinct | Should -BeOfType ([int]); $ctx.PpAppsDistinct | Should -Be 3 -Because 'a positive beside an unreadable launch count is still copied'
        Assert-StampedZero $ctx.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (a real zero in a measurable family)'
        Assert-StampedBlank $ctx.CopilotInteractions 'CopilotInteractions (unreadable)'
        $ctx.CopilotDaysActive | Should -BeOfType ([int]); $ctx.CopilotDaysActive | Should -Be 4 -Because 'a verified positive day count is a count, whatever the interaction count says'
        Assert-StampedBlank $ctx.PpAgentInteractions 'PpAgentInteractions (unreadable)'
        Assert-StampedZero $ctx.PpAgentAuthoringEvents 'PpAgentAuthoringEvents (a real zero beside unreadable neighbours)'
        $partial = Get-FamilyState 'partial'
        $ctx2 = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx2 -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $partial; flow = $partial; copilot = $partial })
        Assert-StampedBlank $ctx2.PpAppLaunches 'PpAppLaunches (unreadable, partial)'; Assert-StampedBlank $ctx2.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (zero, partial)'
        $ctx2.PpAppsDistinct | Should -Be 3
    }
    It 'a negative count is an unknown, because counts are never negative: unread in a family whose absence IS measurable, with its neighbours read on their own' {
        $family = Get-FamilyState 'measurable'
        $e = New-Entry; $e.AppLaunches = -3; $e.AppsDistinct = 2; $e.AppLastLaunchUtc = '2026-10-10T08:30:15Z'; $e.FlowAuthoringEvents = '-1'
        $e.CopilotInteractions = -7; $e.CopilotDaysActive = 4; $e.CopilotDaysVerified = $true; $e.CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'; $e.CopilotHosts = 'Teams 3'; $e.AgentInteractions = -2
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedBlank $ctx.PpAppLaunches 'PpAppLaunches (-3)'
        Assert-StampedBlank $ctx.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (the text -1)'
        Assert-StampedBlank $ctx.CopilotInteractions 'CopilotInteractions (-7)'
        Assert-StampedBlank $ctx.PpAgentInteractions 'PpAgentInteractions (-2)'
        $ctx.PpAppsDistinct | Should -BeOfType ([int]); $ctx.PpAppsDistinct | Should -Be 2 -Because 'a positive beside an unknown count is still copied'
        $ctx.CopilotDaysActive | Should -BeOfType ([int]); $ctx.CopilotDaysActive | Should -Be 4 -Because 'a verified positive day count is a count, whatever the interaction count says'
        # A date and the host list are copied only beside a positive count, and an unknown count is none.
        Assert-StampedBlank $ctx.PpAppLastLaunchUtc 'PpAppLastLaunchUtc (beside a negative launch count)'
        Assert-StampedBlank $ctx.CopilotLastInteractionUtc 'CopilotLastInteractionUtc (beside a negative interaction count)'
        Assert-StampedBlank $ctx.CopilotHosts 'CopilotHosts (beside a negative interaction count)'
        # CONTROL: the same entry with zeros instead of the negatives is a measured zero in this family, so the blanks above come from the negative and not from the family.
        $zeros = New-Entry
        $ctxZero = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctxZero -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $zeros } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedZero $ctxZero.PpAppLaunches 'PpAppLaunches (control: 0)'
        Assert-StampedZero $ctxZero.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (control: 0)'
        Assert-StampedZero $ctxZero.CopilotInteractions 'CopilotInteractions (control: 0)'
        Assert-StampedZero $ctxZero.PpAgentInteractions 'PpAgentInteractions (control: 0)'
    }
    It 'an empty list is a value that is there and cannot be read: unread, and never a missing key read as a measured zero (the pipeline used to unroll @() into nothing)' {
        $family = Get-FamilyState 'measurable'
        $e = New-Entry; $e.AppLaunches = @(); $e.FlowAuthoringEvents = @(); $e.CopilotInteractions = @(); $e.AgentInteractions = @(); $e.AppsDistinct = 3
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedBlank $ctx.PpAppLaunches 'PpAppLaunches (an empty list)'
        Assert-StampedBlank $ctx.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (an empty list)'
        Assert-StampedBlank $ctx.CopilotInteractions 'CopilotInteractions (an empty list)'
        Assert-StampedBlank $ctx.PpAgentInteractions 'PpAgentInteractions (an empty list)'
        $ctx.PpAppsDistinct | Should -BeOfType ([int]); $ctx.PpAppsDistinct | Should -Be 3 -Because 'a positive beside an unreadable count is still copied'
        Assert-StampedZero $ctx.PpAgentAuthoringEvents 'PpAgentAuthoringEvents (a real zero beside unreadable neighbours)'
        # CONTROL: a key that is NOT THERE is a different fact from a key that holds an empty list. It is no observed activity, a measured zero in this family.
        $missing = New-Entry; foreach ($key in 'AppLaunches', 'FlowAuthoringEvents', 'CopilotInteractions', 'AgentInteractions') { $missing.Remove($key) }
        $ctxMissing = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctxMissing -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $missing } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedZero $ctxMissing.PpAppLaunches 'PpAppLaunches (control: the key is missing)'
        Assert-StampedZero $ctxMissing.PpFlowAuthoringEvents 'PpFlowAuthoringEvents (control: the key is missing)'
        Assert-StampedZero $ctxMissing.CopilotInteractions 'CopilotInteractions (control: the key is missing)'
        Assert-StampedZero $ctxMissing.PpAgentInteractions 'PpAgentInteractions (control: the key is missing)'
    }
    It 'copies a date and the host list only beside a positive count, never beside a zero or an unread one' -ForEach @(@{ Measurable = 'measurable' }, @{ Measurable = 'partial' }) {
        $family = Get-FamilyState $Measurable
        $e = New-Entry; $e.AppLastLaunchUtc = '2026-10-10T08:30:15Z'; $e.CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'; $e.CopilotHosts = 'Teams 3'
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedBlank $ctx.PpAppLastLaunchUtc 'PpAppLastLaunchUtc beside AppLaunches 0'
        Assert-StampedBlank $ctx.CopilotLastInteractionUtc 'CopilotLastInteractionUtc beside CopilotInteractions 0'
        Assert-StampedBlank $ctx.CopilotHosts 'CopilotHosts beside CopilotInteractions 0'
        $e2 = New-Entry; $e2.AppLaunches = 1; $e2.AppsDistinct = 1; $e2.AppLastLaunchUtc = '2026-10-10T08:30:15Z'; $e2.CopilotInteractions = 2; $e2.CopilotDaysActive = 1; $e2.CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'; $e2.CopilotHosts = 'Teams 2'
        $ctx2 = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx2 -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e2 } @{ powerapps = $family; flow = $family; copilot = $family })
        $ctx2.PpAppLastLaunchUtc | Should -BeExactly '2026-10-10T08:30:15Z'
        $ctx2.CopilotLastInteractionUtc | Should -BeExactly '2026-10-17T09:15:00Z'
        $ctx2.CopilotHosts | Should -BeExactly 'Teams 2'
    }
    It 'rewrites a date it re-read as UTC ISO text: <Name>' -ForEach @(
        @{ Name = 'already ISO UTC'; Raw = '2026-10-10T08:30:15Z'; Expect = '2026-10-10T08:30:15Z' }
        @{ Name = 'an offset is converted to UTC'; Raw = '2026-10-10T02:00:00+02:00'; Expect = '2026-10-10T00:00:00Z' }
        @{ Name = 'a date alone is read as UTC midnight'; Raw = '2026-10-10'; Expect = '2026-10-10T00:00:00Z' }
        @{ Name = 'a DateTime of Kind Utc'; Raw = [datetime]::new(2026, 10, 10, 8, 30, 15, [System.DateTimeKind]::Utc); Expect = '2026-10-10T08:30:15Z' }
        @{ Name = 'a DateTime of Kind Unspecified is taken as UTC'; Raw = [datetime]::new(2026, 10, 10, 8, 30, 15, [System.DateTimeKind]::Unspecified); Expect = '2026-10-10T08:30:15Z' }
        @{ Name = 'text that is not a date is dropped'; Raw = 'not a date'; Expect = '' }
        @{ Name = 'an empty value stays empty'; Raw = ''; Expect = '' }
        @{ Name = 'a number is not a date'; Raw = 42; Expect = '' }
    ) {
        $e = New-Entry; $e.AppLaunches = 1; $e.AppsDistinct = 1; $e.AppLastLaunchUtc = $Raw; $e.CopilotInteractions = 1; $e.CopilotDaysActive = 1; $e.CopilotLastInteractionUtc = $Raw
        $family = New-Fam $true $true
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        $ctx.PpAppLastLaunchUtc | Should -BeOfType ([string])
        $ctx.PpAppLastLaunchUtc | Should -BeExactly $Expect
        $ctx.CopilotLastInteractionUtc | Should -BeExactly $Expect
    }
    It 'reads and writes dates and counts the same under another culture' {
        $saved = [System.Threading.Thread]::CurrentThread.CurrentCulture
        try {
            foreach ($cultureName in 'fa-IR', 'nl-NL', 'ar-SA') {
                [System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::new($cultureName)
                # The second date is not ISO text: InvariantCulture reads 10/11/2026 month first (11 October), whereas nl-NL reads it day first.
                $e = New-FullEntry; $e.AppLastLaunchUtc = '2026-10-10T02:00:00+02:00'; $e.AppLaunches = '1234'; $e.CopilotLastInteractionUtc = '10/11/2026'
                $family = New-Fam $true $true
                $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
                $ctx.PpAppLastLaunchUtc | Should -BeExactly '2026-10-10T00:00:00Z' -Because $cultureName
                $ctx.CopilotLastInteractionUtc | Should -BeExactly '2026-10-11T00:00:00Z' -Because "$cultureName, a date that is not ISO text is read with InvariantCulture"
                $ctx.PpAppLaunches | Should -BeExactly 1234 -Because $cultureName
            }
        } finally { [System.Threading.Thread]::CurrentThread.CurrentCulture = $saved }
    }
    It 'reads a day count or a distinct-app count of 0 beside a positive base count as unread, because it is a count the records could not name, not a measured zero' {
        $family = New-Fam $true $true
        $e = New-Entry; $e.CopilotInteractions = 3; $e.CopilotDaysActive = 0; $e.AppLaunches = 2; $e.AppsDistinct = 0
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedBlank $ctx.CopilotDaysActive 'CopilotDaysActive 0 beside 3 interactions'
        Assert-StampedBlank $ctx.PpAppsDistinct 'PpAppsDistinct 0 beside 2 launches'
        $ctx.CopilotInteractions | Should -Be 3; $ctx.PpAppLaunches | Should -Be 2
        $e = New-Entry; $e.CopilotInteractions = 3; $e.CopilotDaysActive = 2; $e.CopilotDaysVerified = $true; $e.AppLaunches = 2; $e.AppsDistinct = 1
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        $ctx.CopilotDaysActive | Should -BeOfType ([int]); $ctx.CopilotDaysActive | Should -Be 2
        $ctx.PpAppsDistinct | Should -BeOfType ([int]); $ctx.PpAppsDistinct | Should -Be 1
        $e = New-Entry
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedZero $ctx.CopilotDaysActive 'CopilotDaysActive 0 beside 0 interactions'
        Assert-StampedZero $ctx.PpAppsDistinct 'PpAppsDistinct 0 beside 0 launches'
    }
    It 'the prompt figure: <Name>' -ForEach @(
        @{ Name = 'blank stays blank, measurable'; Prompts = ''; Verified = 'absent'; Measurable = 'measurable'; Expect = '' }
        @{ Name = 'a positive is kept with no Verified key'; Prompts = 4; Verified = 'absent'; Measurable = 'partial'; Expect = 4 }
        @{ Name = 'a positive is kept when Verified is false'; Prompts = 4; Verified = $false; Measurable = 'dead'; Expect = 4 }
        @{ Name = 'a positive is kept when Verified is true'; Prompts = 4; Verified = $true; Measurable = 'measurable'; Expect = 4 }
        @{ Name = 'a numeric text is read as its number'; Prompts = '4'; Verified = $false; Measurable = 'partial'; Expect = 4 }
        @{ Name = 'a verified zero in a measurable family is 0'; Prompts = 0; Verified = $true; Measurable = 'measurable'; Expect = 0 }
        @{ Name = 'a verified zero in a family cut short is blank'; Prompts = 0; Verified = $true; Measurable = 'partial'; Expect = '' }
        @{ Name = 'a verified zero in a family never observed is blank'; Prompts = 0; Verified = $true; Measurable = 'dead'; Expect = '' }
        @{ Name = 'an unverified zero is blank'; Prompts = 0; Verified = $false; Measurable = 'measurable'; Expect = '' }
        @{ Name = 'a zero with no Verified key is blank'; Prompts = 0; Verified = 'absent'; Measurable = 'measurable'; Expect = '' }
        @{ Name = 'a zero with a Verified text is blank'; Prompts = 0; Verified = 'True'; Measurable = 'measurable'; Expect = '' }
        @{ Name = 'a negative figure is blank'; Prompts = -1; Verified = $true; Measurable = 'measurable'; Expect = '' }
        @{ Name = 'an unreadable figure is blank'; Prompts = 'many'; Verified = $true; Measurable = 'measurable'; Expect = '' }
    ) {
        $family = Get-FamilyState $Measurable
        $e = New-Entry; $e.CopilotInteractions = 3; $e.CopilotDaysActive = 1; $e.CopilotPrompts = $Prompts
        if ($Verified -isnot [string] -or $Verified -ne 'absent') { $e.CopilotPromptsVerified = $Verified }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant @{ 'u@x' = $e } @{ powerapps = $family; flow = $family; copilot = $family })
        if ($Expect -is [string]) { Assert-StampedBlank $ctx.CopilotPrompts 'CopilotPrompts' }
        elseif ($Expect -eq 0) { Assert-StampedZero $ctx.CopilotPrompts 'CopilotPrompts' }
        else { $ctx.CopilotPrompts | Should -BeOfType ([int]); $ctx.CopilotPrompts | Should -Be $Expect }
        $ctx.CopilotInteractions | Should -Be 3 -Because 'the prompt rule never touches the interaction count'
    }
    It 'a collection that is not loaded stamps nothing, whatever else the tenant carries' {
        $family = New-Fam $true $true
        $t = New-StampTenant @{ 'u@x' = (New-FullEntry) } @{ powerapps = $family; flow = $family; copilot = $family }
        foreach ($loaded in @($false, $null, 'True')) {
            $t['AuditLogLoaded'] = $loaded
            $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
            foreach ($name in $script:auditFieldNames) { Assert-StampedBlank $ctx.$name "$name (AuditLogLoaded = '$loaded')" }
        }
        $t.Remove('AuditLogLoaded')
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $t
        foreach ($name in $script:auditFieldNames) { Assert-StampedBlank $ctx.$name "$name (no AuditLogLoaded key)" }
    }
    It 'finds the entry whatever the case of the UPN or the kind of dictionary the profile is' -ForEach @(
        @{ Kind = 'a plain hashtable' }, @{ Kind = 'a case-insensitive hashtable' }, @{ Kind = 'a case-insensitive dictionary' }
    ) {
        $e = New-Entry; $e.AppLaunches = 5
        $profileMap = switch ($Kind) {
            'a plain hashtable' { @{ 'Mixed.Case@Example.TEST' = $e } }
            'a case-insensitive hashtable' { $h = [hashtable]::new([StringComparer]::OrdinalIgnoreCase); $h['MIXED.CASE@EXAMPLE.TEST'] = $e; $h }
            'a case-insensitive dictionary' { $dict = [System.Collections.Generic.Dictionary[string, hashtable]]::new([StringComparer]::OrdinalIgnoreCase); $dict['mixed.case@example.test'] = $e; $dict }
        }
        $family = New-Fam $true $true
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'Mixed.Case@Example.Test' -Tenant (New-StampTenant $profileMap @{ powerapps = $family; flow = $family; copilot = $family })
        $ctx.PpAppLaunches | Should -Be 5 -Because $Kind
    }
    It 'reads a user with no entry, a blank UPN and an entry that is not a dictionary alike: no observed activity' {
        $family = New-Fam $true $true
        $families = @{ powerapps = $family; flow = $family; copilot = $family }
        foreach ($tenant in @(
                (New-StampTenant @{ 'someone.else@x' = (New-FullEntry) } $families),
                (New-StampTenant @{ 'u@x' = 'not an entry' } $families),
                (New-StampTenant @{ 'u@x' = $null } $families),
                (New-StampTenant @{} $families))) {
            $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $tenant
            Assert-StampedZero $ctx.PpAppLaunches 'PpAppLaunches'; Assert-StampedBlank $ctx.CopilotPrompts 'CopilotPrompts'
        }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn '' -Tenant (New-StampTenant @{ '' = (New-FullEntry) } $families)
        Assert-StampedZero $ctx.PpAppLaunches 'PpAppLaunches for a blank UPN'
    }
    It 'reads a profile that is not a dictionary as a collection that is not loaded, every field blank, never a measured zero for every user: <Name>' -ForEach @(
        @{ Name = 'null'; ProfileValue = $null }
        @{ Name = 'text'; ProfileValue = 'not a profile' }
        @{ Name = 'an array'; ProfileValue = @('u@x', 'v@x') }
        @{ Name = 'an empty array'; ProfileValue = @() }
        @{ Name = 'a PSCustomObject'; ProfileValue = [pscustomobject]@{ 'u@x' = @{ AppLaunches = 4 } } }
        @{ Name = 'a number'; ProfileValue = 0 }
        @{ Name = 'a boolean'; ProfileValue = $true }
    ) {
        # The collection says it is loaded and every family is measurable, so a profile the stamping cannot read would, if it were taken for "nobody did
        # anything", stamp a measured 0 on every user of the tenant. A profile nobody can read is a collection nobody can read.
        $family = New-Fam $true $true
        $families = @{ powerapps = $family; flow = $family; copilot = $family }
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant $ProfileValue $families)
        foreach ($fieldName in $script:auditFieldNames) { Assert-StampedBlank $ctx.$fieldName "$fieldName (profile is $Name)" }
        # The control: a real, empty profile (a quiet tenant) beside the same families is the measured zero this must not be mistaken for.
        $control = [UserContext]::new(); Set-AuditLogContextFields -Ctx $control -Upn 'u@x' -Tenant (New-StampTenant @{} $families)
        Assert-StampedZero $control.PpAppLaunches 'PpAppLaunches (an empty dictionary is a quiet tenant)'
    }
    It 'reads a loaded collection whose tenant carries no profile key at all as not loaded: every field blank' {
        $family = New-Fam $true $true
        $tenant = New-StampTenant @{} @{ powerapps = $family; flow = $family; copilot = $family }
        $tenant.Remove('AuditLogProfile')
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $tenant
        foreach ($fieldName in $script:auditFieldNames) { Assert-StampedBlank $ctx.$fieldName "$fieldName (no AuditLogProfile key)" }
    }
    It 'reads the profile as a dictionary of any kind: a hashtable, an ordered dictionary and a typed dictionary all stamp the measured zero of a quiet tenant' -ForEach @(
        @{ Kind = 'a hashtable'; Make = { @{} } }
        @{ Kind = 'an ordered dictionary'; Make = { [ordered]@{} } }
        @{ Kind = 'a typed dictionary'; Make = { [System.Collections.Generic.Dictionary[string, hashtable]]::new([StringComparer]::OrdinalIgnoreCase) } }
    ) {
        $family = New-Fam $true $true
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant (New-StampTenant (& $Make) @{ powerapps = $family; flow = $family; copilot = $family })
        Assert-StampedZero $ctx.PpAppLaunches "PpAppLaunches ($Kind)"
    }
}

Describe 'UserContext -- the fifteen audit-log fields' {
    BeforeAll {
        # Name -> declared .NET type: a count is [object] holding an [int] or '' (tested with IsNullOrWhiteSpace, never -ne ''), a date or a
        # host list is a [string].
        $script:auditFieldTypes = [ordered]@{
            PpAppLaunches = 'Object'; PpAppsDistinct = 'Object'; PpAppLastLaunchUtc = 'String'; PpFlowAuthoringEvents = 'Object'
            PpAgentInteractions = 'Object'; PpAgentAuthoringEvents = 'Object'; MicrosoftAgentInteractions = 'Object'; CopilotInteractions = 'Object'; CopilotPrompts = 'Object'
            CopilotDaysActive = 'Object'; CopilotLastInteractionUtc = 'String'; CopilotHosts = 'String'; CopilotGroundedInteractions = 'Object'
            CopilotPluginsEnabled = 'Object'; CopilotOtherInteractions = 'Object'
        }
    }
    It 'declares all fifteen with the declared type' {
        $script:auditFieldTypes.Count | Should -Be 15
        foreach ($name in $script:auditFieldTypes.Keys) {
            $property = [UserContext].GetProperty($name)
            $property | Should -Not -BeNullOrEmpty -Because "UserContext declares $name"
            $property.PropertyType.Name | Should -Be $script:auditFieldTypes[$name] -Because "$name is declared $($script:auditFieldTypes[$name])"
        }
    }
    It 'starts every one of them as the empty TEXT, so a context nobody stamped reads as unread and never as a measured zero' {
        $ctx = [UserContext]::new()
        foreach ($name in $script:auditFieldTypes.Keys) {
            $ctx.$name | Should -BeOfType ([string]) -Because "$name defaults to the empty text, not `$null and not 0"
            ([string]$ctx.$name).Length | Should -Be 0
            [string]::IsNullOrWhiteSpace([string]$ctx.$name) | Should -BeTrue
        }
    }
    It 'holds an [int] in a count field, 0 included, and the empty text again after being reset' {
        $ctx = [UserContext]::new()
        $ctx.PpAppLaunches = 0; $ctx.CopilotPrompts = 3
        $ctx.PpAppLaunches | Should -BeOfType ([int]); $ctx.PpAppLaunches | Should -Be 0
        $ctx.CopilotPrompts | Should -BeOfType ([int]); $ctx.CopilotPrompts | Should -Be 3
        [string]::IsNullOrWhiteSpace([string]$ctx.PpAppLaunches) | Should -BeFalse -Because 'a measured zero is not blank'
        $ctx.PpAppLaunches = ''
        [string]::IsNullOrWhiteSpace([string]$ctx.PpAppLaunches) | Should -BeTrue
    }
    It 'leaves every field that existed before them where it was' {
        $ctx = [UserContext]::new()
        $ctx.PbiRole | Should -Be 'Unmeasured'; $ctx.PbiEventCount | Should -Be ''; $ctx.PbiEntitlement | Should -Be 'Unknown'; $ctx.MailboxLocation | Should -Be 'Unknown'
        $ctx.IsLicensed | Should -BeFalse; $ctx.AnnualCost | Should -Be 0
    }
}

Describe 'Set-AuditLogContextFields -- against the profile Complete-AuditLogProfile really returns (the contract between the two)' {
    BeforeAll {
        function script:New-Fam([bool]$Complete, [bool]$Observed, [int]$DaysRead = 90) { @{ Loaded = $true; Complete = $Complete; PipelineObserved = $Observed; DaysRead = $DaysRead; RecordCount = [int]$Observed } }
        function script:New-RpTenant([hashtable]$Families) { @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot'); AuditLogWindowDays = 90; AuditLogProfile = $script:rpProfile; AuditLogFamilies = $Families } }
        $script:rpUpn = 'Real.User@Example.test'
        $store = New-AuditLogProfileStore
        $seen = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        $day1 = $script:now.AddDays(-3)
        $day2 = $script:now.AddDays(-1)
        $rows = @(
            @{ Family = 'powerapps'; Record = (New-AuditRecord 'rp-l1' 'LaunchPowerApp' $script:rpUpn $day1 @{ AppName = 'AppOne' }) }
            @{ Family = 'powerapps'; Record = (New-AuditRecord 'rp-l2' 'LaunchPowerApp' $script:rpUpn $day2 @{ AppName = 'AppTwo' }) }
            @{ Family = 'flow'; Record = (New-AuditRecord 'rp-f1' 'CreateFlow' $script:rpUpn $day1) }
            @{ Family = 'flow'; Record = (New-AuditRecord 'rp-f2' 'EditFlow' $script:rpUpn $day2) }
            @{ Family = 'copilot'; Record = (New-AuditRecord 'rp-c1' 'CopilotInteraction' $script:rpUpn $day1 @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm1'; isPrompt = $true }, @{ Id = 'm2'; isPrompt = $false }); AccessedResources = @(@{ Name = 'x'; SiteUrl = 'y' }); AISystemPlugin = @(@{ Id = 'plugin-1'; Name = 'Plugin' }) } })}
            @{ Family = 'copilot'; Record = (New-AuditRecord 'rp-c2' 'CopilotInteraction' $script:rpUpn $day2 @{ AppIdentity = $script:confirmedIdentity; CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id = 'm3'; isPrompt = $true }) } }) }
            @{ Family = 'copilot'; Record = (New-AuditRecord 'rp-c3' 'CopilotInteraction' $script:rpUpn $day2 @{ AppIdentity = $script:studioIdentity; CopilotEventData = @{ AppHost = 'Teams' } }) }
            @{ Family = 'copilot'; Record = (New-AuditRecord 'rp-c4' 'BotCreate' $script:rpUpn $day2 @{}) }
            @{ Family = 'copilot'; Record = (New-AuditRecord 'rp-c5' 'CopilotInteraction' $script:rpUpn $day2 @{ AppIdentity = 'Copilot.Security.SecurityCopilot'; CopilotEventData = @{ AppHost = 'Teams' } }) }
        )
        foreach ($row in $rows) { [void](Add-AuditLogRecord -Store $store -Family $row.Family -Record $row.Record -SeenIds $seen) }
        # A user whose only Copilot record is a confirmed interaction with metadata and no prompt (a verified zero), one whose only record is host-only
        # with a prompt in it (never counted), and one with a single confirmed prompt.
        foreach ($record in @(New-ClassRecords 'confirmedNoPrompt' -Upn 'verified.zero@example.test') + @(New-ClassRecords 'hostOnlyPrompt' -Upn 'host.only@example.test')) { [void](Add-AuditLogRecord -Store $store -Family copilot -Record $record -SeenIds $seen) }
        $script:rpProfile = Complete-AuditLogProfile -Store $store
        $script:rpLastLaunch = $day2.ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
        $script:rpMeasurable = @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $true $true) }
    }
    It 'finds every key the stamping table reads in a real entry' {
        $entry = $script:rpProfile[$script:rpUpn]
        $keys = 'AppLaunches', 'AppsDistinct', 'AppLastLaunchUtc', 'FlowAuthoringEvents', 'CopilotInteractions', 'CopilotPrompts', 'CopilotPromptsVerified', 'CopilotDaysActive', 'CopilotDaysVerified', 'CopilotLastInteractionUtc', 'CopilotHosts', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'AgentInteractions', 'AgentAuthoringEvents', 'CopilotOtherInteractions', 'MicrosoftAgentInteractions'
        $keys.Count | Should -Be 17 -Because 'the entry has seventeen keys since the identity fix (ID-8)'
        foreach ($key in $keys) {
            $entry.ContainsKey($key) | Should -BeTrue -Because "Complete-AuditLogProfile writes $key"
        }
        $entry.Count | Should -Be 17 -Because 'and no key the table does not read'
    }
    It 'stamps all fourteen fields from a real entry, keyed by a UPN that differs in case' {
        $family = $script:rpMeasurable
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'REAL.USER@EXAMPLE.TEST' -Tenant (New-RpTenant $family)
        $ctx.PpAppLaunches | Should -BeOfType ([int]); $ctx.PpAppLaunches | Should -Be 2
        $ctx.PpAppsDistinct | Should -Be 2
        $ctx.PpAppLastLaunchUtc | Should -BeExactly $script:rpLastLaunch
        $ctx.PpFlowAuthoringEvents | Should -Be 2
        $ctx.PpAgentInteractions | Should -Be 1
        $ctx.PpAgentAuthoringEvents | Should -Be 1
        $ctx.CopilotInteractions | Should -Be 2
        $ctx.CopilotPrompts | Should -BeOfType ([int]); $ctx.CopilotPrompts | Should -Be 2
        $ctx.CopilotDaysActive | Should -Be 2
        $ctx.CopilotLastInteractionUtc | Should -BeExactly $script:rpLastLaunch
        $ctx.CopilotHosts | Should -BeExactly 'Teams 1; Word 1'
        $ctx.CopilotGroundedInteractions | Should -Be 1
        $ctx.CopilotPluginsEnabled | Should -Be 1
        $ctx.CopilotOtherInteractions | Should -Be 1
    }
    It 'stamps the same positives when nothing about the collection is measurable' {
        $dead = @{ powerapps = (New-Fam $false $false 0); flow = (New-Fam $false $false 0); copilot = (New-Fam $false $false 0) }
        $tenant = New-RpTenant $dead; $tenant.AuditLogCoverageConfirmed = $false; $tenant.AuditLogIngestionEnabled = $null
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn $script:rpUpn -Tenant $tenant
        $ctx.PpAppLaunches | Should -Be 2; $ctx.PpFlowAuthoringEvents | Should -Be 2; $ctx.CopilotInteractions | Should -Be 2; $ctx.CopilotPrompts | Should -Be 2
        $ctx.PpAgentInteractions | Should -Be 1; $ctx.CopilotHosts | Should -BeExactly 'Teams 1; Word 1'
    }
    It 'a user the profile does not hold is a measured zero in a measurable collection and unread otherwise' {
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'not.in.the.log@example.test' -Tenant (New-RpTenant $script:rpMeasurable)
        foreach ($name in 'PpAppLaunches', 'PpAppsDistinct', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents', 'CopilotInteractions', 'CopilotDaysActive', 'CopilotGroundedInteractions', 'CopilotPluginsEnabled', 'CopilotOtherInteractions') { $ctx.$name | Should -BeOfType ([int]) -Because $name; $ctx.$name | Should -Be 0 -Because $name }
        $ctx.CopilotPrompts | Should -BeOfType ([string]); $ctx.CopilotHosts | Should -BeOfType ([string]); $ctx.PpAppLastLaunchUtc | Should -BeOfType ([string])
        $ctx2 = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx2 -Upn 'not.in.the.log@example.test' -Tenant (New-RpTenant @{ powerapps = (New-Fam $false $true); flow = (New-Fam $false $true); copilot = (New-Fam $false $true) })
        foreach ($name in 'PpAppLaunches', 'PpFlowAuthoringEvents', 'CopilotInteractions', 'PpAgentInteractions') { $ctx2.$name | Should -BeOfType ([string]) -Because $name; ([string]$ctx2.$name).Length | Should -Be 0 }
    }
    It 'a confirmed interaction with metadata and no prompt is a verified zero only while the copilot family is measurable' {
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'verified.zero@example.test' -Tenant (New-RpTenant $script:rpMeasurable)
        $ctx.CopilotInteractions | Should -Be 1; $ctx.CopilotPrompts | Should -BeOfType ([int]); $ctx.CopilotPrompts | Should -Be 0
        $cut = @{ powerapps = (New-Fam $true $true); flow = (New-Fam $true $true); copilot = (New-Fam $false $true 14) }
        $ctx2 = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx2 -Upn 'verified.zero@example.test' -Tenant (New-RpTenant $cut)
        $ctx2.CopilotInteractions | Should -Be 1; $ctx2.CopilotPrompts | Should -BeOfType ([string]); ([string]$ctx2.CopilotPrompts).Length | Should -Be 0
    }
    It 'a host-only record with a prompt in it is an interaction and never a prompt, so the prompt figure is blank even in a measurable collection' {
        $ctx = [UserContext]::new(); Set-AuditLogContextFields -Ctx $ctx -Upn 'host.only@example.test' -Tenant (New-RpTenant $script:rpMeasurable)
        $ctx.CopilotInteractions | Should -Be 1; $ctx.CopilotPrompts | Should -BeOfType ([string]); ([string]$ctx.CopilotPrompts).Length | Should -Be 0
        $ctx.CopilotHosts | Should -BeExactly 'Word 1'
    }
}

Describe 'Set-AuditLogContextFields -- what it must not do' {
    BeforeAll {
        function script:New-HygieneTenant { $f = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90; RecordCount = 1 }; @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogWindowDays = 90; AuditLogProfile = @{ 'leak-ZZ@example.test' = @{ AppLaunches = 2; AppsDistinct = 1; AppLastLaunchUtc = '2026-10-10T08:30:15Z'; CopilotInteractions = 1; CopilotDaysActive = 1; CopilotHosts = 'Teams 1' } }; AuditLogFamilies = @{ powerapps = $f; flow = $f; copilot = $f } } }
    }
    It 'returns nothing, writes to no stream and never logs, and never names the UPN anywhere' {
        Mock Write-Log {} -ModuleName Helpers
        $ctx = [UserContext]::new()
        $output = & { Set-AuditLogContextFields -Ctx $ctx -Upn 'leak-ZZ@example.test' -Tenant (New-HygieneTenant) } *>&1
        @($output).Count | Should -Be 0 -Because 'a stray pipeline object would reach the orchestrator loop'
        Should -Invoke Write-Log -ModuleName Helpers -Times 0 -Exactly
        $ctx.PpAppLaunches | Should -Be 2 -Because 'the control: the call did stamp'
    }
    It 'does not throw, and leaves the context at its defaults, for a tenant that lacks every audit key' -ForEach @(
        @{ Name = 'an empty tenant'; Tenant = @{} }
        @{ Name = 'loaded and nothing else'; Tenant = @{ AuditLogLoaded = $true } }
        @{ Name = 'loaded, null profile and families'; Tenant = @{ AuditLogLoaded = $true; AuditLogProfile = $null; AuditLogFamilies = $null } }
        @{ Name = 'loaded, a profile and families of the wrong kind'; Tenant = @{ AuditLogLoaded = $true; AuditLogProfile = 'text'; AuditLogFamilies = 'text'; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true } }
        @{ Name = 'a null tenant'; Tenant = $null }
    ) {
        $ctx = [UserContext]::new()
        { Set-AuditLogContextFields -Ctx $ctx -Upn 'u@x' -Tenant $Tenant } | Should -Not -Throw
        foreach ($name in 'PpAppLaunches', 'PpAppLastLaunchUtc', 'CopilotInteractions', 'CopilotPrompts', 'CopilotHosts') {
            $ctx.$name | Should -BeOfType ([string]) -Because "$name stays unread"
            ([string]$ctx.$name).Length | Should -Be 0
        }
    }
    It 'does not throw on a null context' {
        { Set-AuditLogContextFields -Ctx $null -Upn 'u@x' -Tenant (New-HygieneTenant) } | Should -Not -Throw
    }
    It 'runs clean under Set-StrictMode -Version Latest, which turns a read of a missing key into an error' {
        $ctx = [UserContext]::new()
        $sparseCtx = [UserContext]::new()
        $unreadableCtx = [UserContext]::new()
        $badProfileCtx = [UserContext]::new()
        $oneFamily = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90; RecordCount = 1 }
        $unreadableTenant = @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogConfirmedFamilies = [string[]]@('powerapps', 'flow', 'copilot'); AuditLogWindowDays = 90; AuditLogProfile = @{ 'u@x' = @{ AppLaunches = 'abc'; CopilotInteractions = 3.5; CopilotPrompts = 'many' } }; AuditLogFamilies = @{ powerapps = $oneFamily; flow = $oneFamily; copilot = $oneFamily } }
        $badProfileTenant = @{ AuditLogLoaded = $true; AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogWindowDays = 90; AuditLogProfile = 'not a profile'; AuditLogFamilies = @{ powerapps = $oneFamily; flow = $oneFamily; copilot = $oneFamily } }
        $result = InModuleScope Helpers -Parameters @{ context = $ctx; sparseContext = $sparseCtx; tenant = (New-HygieneTenant); sparse = @{ AuditLogLoaded = $true }; unreadableContext = $unreadableCtx; unreadable = $unreadableTenant; badProfileContext = $badProfileCtx; badProfile = $badProfileTenant } {
            param($context, $sparseContext, $tenant, $sparse, $unreadableContext, $unreadable, $badProfileContext, $badProfile)
            # Before Initialize-SkuData has run the module-scope variable does not exist at all, and a bare read of it throws under strict
            # mode. Put the module back as it was afterwards.
            $hadCatalogue = [bool](Get-Variable -Name SkuData -Scope Script -ErrorAction Ignore)
            $savedCatalogue = Get-Variable -Name SkuData -Scope Script -ValueOnly -ErrorAction Ignore
            Remove-Variable -Name SkuData -Scope Script -ErrorAction Ignore
            try {
                Set-StrictMode -Version Latest
                Set-AuditLogContextFields -Ctx $context -Upn 'leak-ZZ@example.test' -Tenant $tenant
                Set-AuditLogContextFields -Ctx $sparseContext -Upn 'nobody@example.test' -Tenant $sparse
                Test-AuditLogAbsenceMeasurable -Family flow -Tenant $sparse
                Get-AuditLogWindowPhrase -Family flow -Tenant $sparse
                Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot') -SkuData @{}
                Test-HoldsCopilotLicence -SkuList @('Microsoft_365_Copilot')
                Test-HoldsCopilotLicence -SkuList @('SPE_E3') -SkuData @{}
                Set-AuditLogContextFields -Ctx $unreadableContext -Upn 'u@x' -Tenant $unreadable
                Set-AuditLogContextFields -Ctx $badProfileContext -Upn 'u@x' -Tenant $badProfile
            }
            finally {
                Set-StrictMode -Off
                if ($hadCatalogue) { Set-Variable -Name SkuData -Scope Script -Value $savedCatalogue }
            }
        }
        $ctx.PpAppLaunches | Should -Be 2 -Because 'the strict-mode call stamped'
        ([string]$sparseCtx.PpAppLaunches).Length | Should -Be 0 -Because 'a sparse tenant reads as unread'
        ([string]$unreadableCtx.PpAppLaunches).Length | Should -Be 0 -Because 'an unreadable count reads as unread under strict mode too'
        ([string]$unreadableCtx.CopilotInteractions).Length | Should -Be 0
        $unreadableCtx.PpFlowAuthoringEvents | Should -BeOfType ([int]); $unreadableCtx.PpFlowAuthoringEvents | Should -Be 0 -Because 'a missing count in a measurable family is still the measured zero'
        ([string]$badProfileCtx.PpAppLaunches).Length | Should -Be 0 -Because 'a profile that is not a dictionary reads as not loaded under strict mode too'
        @($result).Count | Should -Be 5
        $result[0] | Should -BeOfType ([bool]); $result[0] | Should -BeFalse
        $result[1] | Should -BeExactly 'in the collected audit log window'
        $result[2] | Should -BeOfType ([bool]); $result[2] | Should -BeTrue -Because 'a Copilot-named assessable part number is a holder by scenario 100''s residual, whatever the catalogue lists'
        $result[3] | Should -BeOfType ([bool]); $result[3] | Should -BeFalse -Because 'no catalogue given and none loaded: not a holder, and no error'
        $result[4] | Should -BeOfType ([bool]); $result[4] | Should -BeFalse -Because 'SPE_E3 is no Copilot licence under any catalogue'
    }
    It 'is exported by Helpers together with the other three audit-log functions' {
        $exported = (Get-Module Helpers).ExportedFunctions.Keys
        foreach ($name in 'Set-AuditLogContextFields', 'Test-AuditLogAbsenceMeasurable', 'Get-AuditLogWindowPhrase', 'Test-HoldsCopilotLicence') { $exported | Should -Contain $name }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# Task 11: the probe's summary (Get-AuditLogProbeSummary) and the probe tool (tools/Invoke-AuditLogProbe.ps1)
# ---------------------------------------------------------------------------------------------------------------------
# The summary is built inside the module from the handle, the drain's result and the observations of the drain's -Observe seam. The tool runs
# the whole collection through five INJECTED boundaries (connect, preflight, submit, drain, and the disconnect that ends the run) whose defaults are
# the real functions, so these tests execute it with doubles for all five: nothing here connects to a tenant or calls Graph. Canary values contain
# 'ZZ' and appear in the doubles'
# payloads (a tenant name, a user, a search id, an identity); the printed output must never carry one.

Describe 'Get-AuditLogProbeSummary' {
    # Get-ProbeText (the summary's text for the given inputs) and New-Observations (a list of observation tuples, the type the drain's observer
    # fills) are defined in the file's top-level BeforeAll, because the Describes of the identity fix use them too and a Describe run alone
    # (the mutation runner's targeted stage) must find them.

    It 'summarises operations, hosts and metadata counts without any payload value, even when a value travels through locals' {
        $leakUpn = 'leak-ZZ@x'; $leakHost = 'Teams'; $obs = [System.Collections.Generic.List[object]]::new()
        $obs.Add(@('copilot','CopilotInteraction',$leakHost,$true,'microsoftCopilot','auditData','Copilot.MicrosoftCopilot.BizChat','Premium','eligible human actor')); $obs.Add(@('copilot','CopilotInteraction','StudioChan',$false,'absent','','','missing','eligible human actor')); $obs.Add(@('powerapps','LaunchPowerApp','',$false,'','','','','eligible human actor'))
        $h = New-Handle @('powerapps','flow','copilot') 1; $h.IngestionEnabled = $true
        $r = Get-AuditLogDefaultResult; $r.Families.copilot.RecordCount = 2; $r.Families.powerapps.RecordCount = 1
        $r.AuditLogProfile = @{ $leakUpn = @{ CopilotInteractions = 2 } }
        $lines = Get-AuditLogProbeSummary -IngestionEnabled $true -Handle $h -Result $r -Observations $obs -Elapsed ([timespan]::FromSeconds(42))
        ($lines -join "`n") | Should -Match 'copilot.*CopilotInteraction.*2'; ($lines -join "`n") | Should -Match 'microsoftCopilot.*1'; ($lines -join "`n") | Should -Match 'auditData.*1'; ($lines -join "`n") | Should -Match 'Teams.*microsoftCopilot.*outside the fallback table'; ($lines -join "`n") | Should -Match 'StudioChan.*absent.*outside the fallback table'
        ($lines -join "`n") | Should -Match 'with message metadata: 1'; ($lines -join "`n") | Should -Match 'without message metadata: 1'; ($lines -join "`n") | Should -Match 'LaunchPowerApp.*1'
        ($lines -join "`n") | Should -Not -Match 'ZZ'
    }

    It 'is exported, takes the plan''s parameters, and keeps its helpers private' {
        $command = Get-Command Get-AuditLogProbeSummary
        $command.Module.Name | Should -Be 'AuditLogCollection'
        foreach ($name in 'IngestionEnabled', 'Handle', 'Result', 'Observations', 'Elapsed', 'Warnings') { $command.Parameters.ContainsKey($name) | Should -BeTrue -Because $name }
        foreach ($name in 'IngestionEnabled', 'Handle', 'Result', 'Observations', 'Elapsed') {
            @($command.Parameters[$name].Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] })[0].Mandatory | Should -BeTrue -Because "$name is mandatory"
        }
        @($command.Parameters['Warnings'].Attributes | Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] })[0].Mandatory | Should -BeFalse
        $command.Parameters['Handle'].ParameterType | Should -Be ([hashtable]); $command.Parameters['Result'].ParameterType | Should -Be ([hashtable])
        $command.Parameters['Observations'].ParameterType | Should -Be ([System.Collections.Generic.List[object]])
        $command.Parameters['Elapsed'].ParameterType | Should -Be ([timespan]); $command.Parameters['Warnings'].ParameterType | Should -Be ([string[]])
        $private = 'Format-AuditLogProbeText', 'Format-AuditLogProbeNumber', 'Format-AuditLogProbeFlag', 'Get-AuditLogProbeMember', 'Add-AuditLogProbeCount', 'Get-AuditLogProbeSortedKey', 'Get-AuditLogProbeOperationNote', 'Add-AuditLogProbeNestedCount', 'Add-AuditLogProbeCopilotObservation', 'Get-AuditLogProbeTally', 'Get-AuditLogProbeSliceCount', 'Get-AuditLogProbeSubmissionLine', 'Get-AuditLogProbeCollectionLine', 'Get-AuditLogProbeWarningLine', 'Get-AuditLogProbeFamilyLine', 'Get-AuditLogProbeCopilotLine'
        foreach ($name in $private) {
            (Get-Module AuditLogCollection).ExportedCommands.ContainsKey($name) | Should -BeFalse -Because "$name is a private helper"
            InModuleScope AuditLogCollection -Parameters @{ name = $name } { param($name) [bool](Get-Command $name -ErrorAction SilentlyContinue) } | Should -BeTrue -Because "the pin must see $name, which the module is expected to define"
        }
    }

    It 'prints the ingestion state in words: <Expected>' -ForEach @(
        @{ Value = $true; Expected = 'on' }, @{ Value = $false; Expected = 'off' },
        @{ Value = $null; Expected = 'unread (the preflight could not read it)' }, @{ Value = 'True'; Expected = 'unread (the preflight could not read it)' }
    ) {
        $text = Get-ProbeText -Ingestion $Value
        $text | Should -Match ('(?m)^Unified audit log ingestion \(preflight\): ' + [regex]::Escape($Expected) + '$')
        @($text -split "`n")[0] | Should -BeExactly 'Audit log probe summary'
        @($text -split "`n")[-1] | Should -BeExactly 'End of the audit log probe summary'
    }

    It 'prints the run''s warnings verbatim, one per line, and says none when there were none; a line break in one cannot forge a line' {
        (Get-ProbeText) | Should -Match '(?m)^Warnings from the run: none$'
        $warnings = @(('Audit log - the copilot searches were not read completely: 0 of 1 slice(s) fully read (1 search(es) failed); ' + $script:drainPermissionSentence + '; counts already read are kept as lower bounds and a missing count is not read as zero.'),
            'Audit log - the unified audit log ingestion state could not be read (HttpResponseException); it is treated as unread.')
        $text = Get-ProbeText -Warnings $warnings
        $text | Should -Match '(?m)^Warnings from the run: 2$'
        foreach ($warning in $warnings) { $text.Contains('  ' + $warning) | Should -BeTrue -Because 'verbatim, indented by two blanks' }
        $text.Contains($script:drainPermissionSentence) | Should -BeTrue -Because 'the poll 403 sentence is how the first live run settles the permission route'
        $forged = Get-ProbeText -Warnings @("first`nUnified audit log ingestion (preflight): off")
        @($forged -split "`n" | Where-Object { $_ -like 'Unified audit log ingestion*' }).Count | Should -Be 1
        $forged | Should -Match '(?m)^  first\?Unified audit log ingestion \(preflight\): off$'
        (Get-ProbeText -Warnings @('', '   ', $null)) | Should -Match '(?m)^Warnings from the run: none$'
    }

    It 'counts the searches the service accepted against the ones planned, from the handle, in all and per family' {
        $handle = New-Handle @('powerapps', 'flow', 'copilot') 3
        $handle.SkipReason = 'x-skip'; $handle.SubmitThrottled = $true
        ($handle.Slices | Where-Object { $_.Family -eq 'flow' -and $_.Index -eq 1 }).Status = 'pending'
        ($handle.Slices | Where-Object { $_.Family -eq 'copilot' -and $_.Index -eq 2 }).Status = 'not-submitted'
        $text = Get-ProbeText -Handle $handle
        $text | Should -Match '(?m)^Submission: submitted yes, throttled yes, skip reason x-skip$'
        $text | Should -Match '(?m)^Searches: 9 planned, 7 accepted by the service, 1 left pending, 1 not submitted$'
        $text | Should -Match '(?m)^powerapps searches: 3 of 3 accepted by the service, 0 pending, 0 not submitted$'
        $text | Should -Match '(?m)^flow searches: 2 of 3 accepted by the service, 1 pending, 0 not submitted$'
        $text | Should -Match '(?m)^copilot searches: 2 of 3 accepted by the service, 0 pending, 1 not submitted$'
        $skipped = Get-ProbeText -Handle (@{ Submitted = $false; SubmitThrottled = $false; SkipReason = 'scope'; Slices = @(); Pending = @() })
        $skipped | Should -Match '(?m)^Submission: submitted no, throttled no, skip reason scope$'
        $skipped | Should -Match '(?m)^Searches: 0 planned, 0 accepted by the service, 0 left pending, 0 not submitted$'
        (Get-ProbeText) | Should -Match '(?m)^Submission: submitted yes, throttled no, skip reason none$'
    }

    It 'prints the result''s figures per family and for the collection, and says that the drain counts no pages' {
        $result = Get-AuditLogDefaultResult
        $result.AuditLogLoaded = $true; $result.AuditLogComplete = $false; $result.AuditLogWindowDays = 21; $result.AuditLogDaysRead = 14; $result.SkipReason = 'no-records-unverified'
        $result.Families.copilot = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 14; SlicesDrained = 2; SliceCount = 3; RecordCount = 35; ReturnedCount = 40 }
        $result.Families.flow = @{ Loaded = $false; Complete = $true; PipelineObserved = $false; DaysRead = 0; SlicesDrained = 0; SliceCount = 0; RecordCount = 0; ReturnedCount = 0 }
        $text = Get-ProbeText -Result $result
        $text | Should -Match '(?m)^Collection: loaded yes, complete no, 14 of 21 day\(s\) read, result skip reason no-records-unverified$'
        $text | Should -Match '(?m)^copilot slices: 2 of 3 read to the end, 14 day\(s\) read; loaded yes, complete no, pipeline observed yes$'
        $text | Should -Match '(?m)^copilot records: 40 returned, 35 counted$'
        $text | Should -Match '(?m)^flow slices: 0 of 0 read to the end, 0 day\(s\) read; loaded no, complete yes, pipeline observed no$'
        $text | Should -Match '(?m)^Note: the drain counts searches, slices and records; it does not count pages\.$'
        (Get-ProbeText) | Should -Match '(?m)^Collection: loaded no, complete yes, 0 of 0 day\(s\) read$'
        (Get-ProbeText) | Should -Not -Match 'result skip reason'
    }

    It 'prints the distinct operation strings with counts, most frequent first, and what the module does with each' {
        $obs = New-Observations @(
            @('powerapps', 'AppLaunched', '', $false, '', '', '', '', 'eligible human actor'), @('powerapps', 'LaunchPowerApp', '', $false, '', '', '', '', 'eligible human actor'), @('powerapps', 'LaunchPowerApp', '', $false, '', '', '', '', 'eligible human actor'),
            @('flow', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor'), @('flow', 'DeleteFlow', '', $false, '', '', '', '', 'eligible human actor'), @('flow', 'DeleteFlow', '', $false, '', '', '', '', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'Word', $false, 'absent', '', '', 'missing', 'eligible human actor'), @('copilot', 'BotUpdateOperation-BotPublish', '', $false, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), @('copilot', 'FooBar', '', $false, 'other', 'auditData', '<masked>', 'missing', 'eligible human actor')
        )
        $text = Get-ProbeText -Observations $obs
        $lines = $text -split "`n"
        $lines | Should -Contain "powerapps operation 'LaunchPowerApp': 2 record(s) (counted as a canvas-app launch)"
        $lines | Should -Contain "powerapps operation 'AppLaunched': 1 record(s) (unclassified: not in the module's operation tables)"
        [array]::IndexOf($lines, "powerapps operation 'LaunchPowerApp': 2 record(s) (counted as a canvas-app launch)") | Should -BeLessThan ([array]::IndexOf($lines, "powerapps operation 'AppLaunched': 1 record(s) (unclassified: not in the module's operation tables)"))
        $lines | Should -Contain "flow operation 'DeleteFlow': 2 record(s) (unclassified: not in the module's operation tables)"
        $lines | Should -Contain "flow operation 'CreateFlow': 1 record(s) (counted as flow authoring)"
        $lines | Should -Contain "copilot operation 'CopilotInteraction': 1 record(s) (an interaction, classified by its identity and then its host)"
        $lines | Should -Contain "copilot operation 'BotUpdateOperation-BotPublish': 1 record(s) (counted as agent authoring)"
        $lines | Should -Contain "copilot operation 'FooBar': 1 record(s) (unclassified: not in the module's operation tables)"
        $lines | Should -Contain 'powerapps launch records returned (canvas-app launches): 2'
        $none = (Get-ProbeText) -split "`n"
        $none | Should -Contain 'powerapps operations: none returned'
        $none | Should -Contain 'powerapps launch records returned (canvas-app launches): 0'
    }

    It 'counts the identity families, where the identity was found, and each AppHost per identity family against the fallback table' {
        $obs = New-Observations @(
            @('copilot', 'CopilotInteraction', 'Word', $false, 'absent', '', '', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'word', $false, 'absent', '', '', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Word', $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'Teams', $true, 'studio', 'eventData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Teams', $false, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Teams', $false, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', '', $false, 'other', 'auditData', '<masked>', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'BizChat', $true, 'microsoftCopilot', 'eventData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Excel', $true, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor')
        )
        $lines = (Get-ProbeText -Observations $obs) -split "`n"
        $lines | Should -Contain 'copilot identity family absent: 3 record(s)'
        $lines | Should -Contain 'copilot identity family studio: 3 record(s)'
        $lines | Should -Contain 'copilot identity family microsoftCopilot: 2 record(s)'
        $lines | Should -Contain 'copilot identity family other: 1 record(s)'
        $lines | Should -Contain 'copilot identity found in auditData: 4 record(s)'
        $lines | Should -Contain 'copilot identity found in eventData: 2 record(s)'
        @($lines | Where-Object { $_ -like 'copilot identity found in *' }).Count | Should -Be 2 -Because 'an absent identity was found nowhere'
        $lines | Should -Contain "copilot AppHost 'Word', identity absent: 2 record(s), in the fallback table"
        $lines | Should -Contain "copilot AppHost 'word', identity absent: 1 record(s), in the fallback table"
        $lines | Should -Contain "copilot AppHost 'Teams', identity studio: 3 record(s), outside the fallback table"
        $lines | Should -Contain 'copilot AppHost (blank), identity other: 1 record(s), outside the fallback table'
        $lines | Should -Contain "copilot AppHost 'BizChat', identity microsoftCopilot: 1 record(s), outside the fallback table"
        $lines | Should -Contain "copilot AppHost 'Excel', identity microsoftCopilot: 1 record(s), in the fallback table"
        [array]::IndexOf($lines, 'copilot identity family absent: 3 record(s)') | Should -BeLessThan ([array]::IndexOf($lines, 'copilot identity family studio: 3 record(s)')) -Because 'equal counts are ordered by name'
        [array]::IndexOf($lines, 'copilot identity family studio: 3 record(s)') | Should -BeLessThan ([array]::IndexOf($lines, 'copilot identity family microsoftCopilot: 2 record(s)'))
        ((Get-ProbeText) -split "`n") | Should -Contain 'copilot identity families: none observed'
    }

    It 'counts the records with and without message metadata, in all, among CopilotInteraction records and per identity family' {
        $obs = New-Observations @(
            @('copilot', 'CopilotInteraction', 'Word', $true, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Word', $true, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Word', $false, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'Teams', $false, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), @('copilot', 'BotCreate', '', $false, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Word', $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('powerapps', 'LaunchPowerApp', '', $true, '', '', '', '', 'eligible human actor')
        )
        $lines = (Get-ProbeText -Observations $obs) -split "`n"
        $lines | Should -Contain 'copilot records with message metadata: 2'
        $lines | Should -Contain 'copilot records without message metadata: 4'
        $lines | Should -Contain 'copilot CopilotInteraction records with message metadata: 2 of 5'
        $lines | Should -Contain 'copilot message metadata, identity microsoftCopilot: 2 with, 1 without'
        $lines | Should -Contain 'copilot message metadata, identity studio: 0 with, 2 without'
        $lines | Should -Contain 'copilot message metadata, identity absent: 0 with, 1 without'
        $metadata = Get-ProbeText -Observations (New-Observations @(@('copilot', 'CopilotInteraction', 'Word', 'false', 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor'), @('copilot', 'CopilotInteraction', 'Word', 1, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor')))
        $metadata | Should -Match '(?m)^copilot records with message metadata: 0$' -Because 'a flag that is not a boolean is no metadata (the text false and the number 1 included)'
    }

    It 'cuts a value down to printable ASCII and 64 characters, so that it can neither start a line of its own nor run on' {
        $long = 'A' * 200
        $obs = New-Observations @(
            @('copilot', 'CopilotInteraction', "Teams`nUnified audit log ingestion (preflight): off", $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', $long, $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('copilot', ('Op' + [char]0x00E9 + 'ration'), ('Host' + [char]0x2603), $false, 'absent', '', '', 'missing', 'eligible human actor')
        )
        $text = Get-ProbeText -Observations $obs
        $lines = $text -split "`n"
        @($lines | Where-Object { $_ -like 'Unified audit log ingestion*' }).Count | Should -Be 1 -Because 'a host value with a line break cannot forge a line'
        $lines | Should -Contain "copilot AppHost 'Teams?Unified audit log ingestion (preflight): off', identity absent: 1 record(s), outside the fallback table"
        $lines | Should -Contain ("copilot AppHost '" + ('A' * 61) + "...', identity absent: 1 record(s), outside the fallback table")
        $lines | Should -Contain "copilot AppHost 'Host?', identity absent: 1 record(s), outside the fallback table"
        $lines | Should -Contain "copilot operation 'Op?ration': 1 record(s) (unclassified: not in the module's operation tables)"
        [regex]::IsMatch($text, '[^\x20-\x7E\n]') | Should -BeFalse -Because 'every character of the summary is printable ASCII'
    }

    It 'withholds an operation or an AppHost that is not a label (an @, a / or a \ in it), prints a fixed placeholder, and counts it like any other value' {
        $obs = New-Observations @(
            @('copilot', 'CopilotInteraction', 'alice@contoso.example', $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'https://x.example/a', $true, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'C:\Users\alice\notes.docx', $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'Teams/Chat', $false, 'other', 'eventData', '<masked>', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'Office.com', $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('copilot', 'CopilotInteraction', 'Microsoft Teams (preview)', $false, 'absent', '', '', 'missing', 'eligible human actor'),
            @('powerapps', 'bob@contoso.example', '', $false, '', '', '', '', 'eligible human actor'),
            @('flow', 'https://x.example/flow/1', '', $false, '', '', '', '', 'eligible human actor'),
            @('flow', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor')
        )
        $text = Get-ProbeText -Observations $obs
        $text | Should -Not -Match 'alice|bob|contoso|x\.example|https|Users|notes|Teams/Chat|/flow' -Because 'a value that is not a label never prints, whole or in part'
        $lines = $text -split "`n"
        $lines | Should -Contain 'copilot AppHost (not a label), identity studio: 1 record(s), outside the fallback table'
        $lines | Should -Contain 'copilot AppHost (not a label), identity other: 1 record(s), outside the fallback table'
        @($lines | Where-Object { $_ -eq 'copilot AppHost (not a label), identity absent: 1 record(s), outside the fallback table' }).Count | Should -Be 2 -Because 'each distinct value is still an entry of its own, counted like any other'
        $lines | Should -Contain 'copilot identity family absent: 4 record(s)'
        $lines | Should -Contain 'copilot identity family studio: 1 record(s)'
        $lines | Should -Contain 'copilot records with message metadata: 1' -Because 'the record of a withheld value is still a record'
        $lines | Should -Contain "powerapps operation (not a label): 1 record(s) (unclassified: not in the module's operation tables)"
        $lines | Should -Contain 'powerapps launch records returned (canvas-app launches): 0'
        $lines | Should -Contain "flow operation (not a label): 1 record(s) (unclassified: not in the module's operation tables)"
        $lines | Should -Contain "flow operation 'CreateFlow': 1 record(s) (counted as flow authoring)"
        $lines | Should -Contain "copilot AppHost 'Office.com', identity absent: 1 record(s), outside the fallback table" -Because 'control: a dot is no reason to withhold a label'
        $lines | Should -Contain "copilot AppHost 'Microsoft Teams (preview)', identity absent: 1 record(s), outside the fallback table" -Because 'control: nor are a blank and parentheses'
        # The check looks at the whole value, before any cut: a long value with the offending character far to the right is withheld, not shortened.
        $far = Get-ProbeText -Observations (New-Observations @(@('copilot', 'CopilotInteraction', (('B' * 80) + '/path'), $false, 'absent', '', '', 'missing', 'eligible human actor'), @('flow', (('C' * 100) + '@x'), '', $false, '', '', '', '', 'eligible human actor')))
        $far | Should -Not -Match 'BBBB|CCCC|path'
        ($far -split "`n") | Should -Contain 'copilot AppHost (not a label), identity absent: 1 record(s), outside the fallback table'
        ($far -split "`n") | Should -Contain "flow operation (not a label): 1 record(s) (unclassified: not in the module's operation tables)"
    }

    It 'withholds labels only: the run''s warnings, which are the module''s own texts, still print as they are' {
        $text = Get-ProbeText -Warnings @('Audit log - a fixed text with a / and an @ and a \ in it.')
        $text.Contains('  Audit log - a fixed text with a / and an @ and a \ in it.') | Should -BeTrue
        $text | Should -Not -Match 'not a label'
        (Get-ProbeText -Observations (New-Observations @(, @('copilot', 'CopilotInteraction', 'Word', $false, 'absent', '', '', 'missing', 'eligible human actor')))) | Should -Not -Match 'not a label' -Because 'a plain label is never withheld'
    }

    It 'reads an observation that is not nine values of a known family as ignored, and counts it in one line (the six values of the first version included)' {
        $obs = New-Observations @(
            @('copilot', 'CopilotInteraction', 'Teams', $true, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), 'text', @('only', 'two'), @('flow', 'CreateFlow', '', $false, ''), @('nonsense', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor'),
            @('flow', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor'), @('flow', 'CreateFlow', '', $false, '', ''),
            @('copilot', 'CopilotInteraction', 'Word', $false, 'absent', '', '', 'missing', 'eligible human actor', 'a tenth value')
        )
        $text = Get-ProbeText -Observations $obs
        $text | Should -Match '(?m)^Observations ignored \(not nine values of a known family\): 6$' -Because 'text, two values, five values, an unknown family, the six values of the first version and ten values are all ignored'
        $text | Should -Match "(?m)^flow operation 'CreateFlow': 1 record\(s\)" -Because 'and the one well-formed flow observation is read'
        (Get-ProbeText -Observations (New-Observations @(, @('flow', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor')))) | Should -Not -Match 'Observations ignored'
        (Get-ProbeText -Observations (New-Observations @())) | Should -Match '(?m)^powerapps operations: none returned$'
    }

    It 'prints the elapsed time as hours, minutes and seconds: <Expected>' -ForEach @(
        @{ Span = ([timespan]::FromSeconds(42)); Expected = '0:00:42' }, @{ Span = ([timespan]::FromSeconds(3725)); Expected = '1:02:05' },
        @{ Span = ([timespan]::FromMilliseconds(59999)); Expected = '0:00:59' }, @{ Span = ([timespan]::Zero); Expected = '0:00:00' }, @{ Span = ([timespan]::FromSeconds(-5)); Expected = '0:00:00' }
    ) {
        (Get-ProbeText -Elapsed $Span) | Should -Match ('(?m)^Elapsed \(submitting and reading\): ' + [regex]::Escape($Expected) + '$')
    }

    It 'never prints a user, a search id, a date or time, a link or any other value of the handle or the result' {
        $handle = New-Handle @('powerapps', 'flow', 'copilot') 2
        foreach ($slice in $handle.Slices) { $slice.QueryId = "search-ZZ-$($slice.Family)-$($slice.Index)" }
        $handle.NotBeforeUtc = $script:now.AddMinutes(5); $handle.SkipReason = ''
        $result = Get-AuditLogDefaultResult
        $result.AuditLogProfile = @{ 'leak-ZZ@example.test' = @{ CopilotHosts = 'Teams 3'; CopilotInteractions = 3; AppLastLaunchUtc = '2026-10-10T08:30:15Z' }; 'other-ZZ@example.test' = @{ AppLaunches = 1 } }
        $result.Families.copilot.Leak = 'ZZ-extra-key'; $result.Leak = 'ZZ-extra-key'
        $text = Get-ProbeText -Handle $handle -Result $result -Warnings @('Audit log - fixed text')
        $text | Should -Not -Match 'ZZ|example\.test|leak|other-|search-'
        $text | Should -Not -Match '\d{4}-\d{2}-\d{2}' -Because 'no date, so no date range'
        $text | Should -Not -Match '\d{2}:\d{2}:\d{2}Z|T\d{2}:\d{2}' -Because 'no time of day'
        $text | Should -Not -Match 'https?:|graph\.microsoft|@' -Because 'no link and no user principal name'
    }

    It 'returns strings only, writes to no other stream, and changes nothing it was given' {
        $handle = New-Handle @('powerapps', 'flow', 'copilot') 1
        $result = Get-AuditLogDefaultResult -SkipReason ''
        $result.AuditLogProfile = @{ 'leak-ZZ@example.test' = @{ CopilotInteractions = 1 } }
        $observations = New-Observations @(@('copilot', 'CopilotInteraction', 'Word', $true, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'missing', 'eligible human actor'), @('flow', 'CreateFlow', '', $false, '', '', '', '', 'eligible human actor'))
        $warnings = [string[]]@('Audit log - fixed text')
        $handleBefore = $handle | ConvertTo-Json -Depth 6 -Compress
        $resultBefore = $result | ConvertTo-Json -Depth 6 -Compress
        $VerbosePreference = 'Continue'; $InformationPreference = 'Continue'; $DebugPreference = 'Continue'; $WarningPreference = 'Continue'
        $emitted = @(Get-AuditLogProbeSummary -IngestionEnabled $true -Handle $handle -Result $result -Observations $observations -Elapsed ([timespan]::FromSeconds(3)) -Warnings $warnings *>&1)
        $emitted.Count | Should -BeGreaterThan 20
        foreach ($item in $emitted) { $item | Should -BeOfType ([string]) }
        ($handle | ConvertTo-Json -Depth 6 -Compress) | Should -BeExactly $handleBefore
        ($result | ConvertTo-Json -Depth 6 -Compress) | Should -BeExactly $resultBefore
        $observations.Count | Should -Be 2
        $warnings.Count | Should -Be 1
    }

    It 'never throws on a handle or a result of the wrong shape, and reads each figure it cannot read as unknown' {
        $odd = New-Observations @(@('copilot', 'CopilotInteraction', 'Teams', $true, 'studio', 'auditData', 'Copilot.Studio.<masked>', 'missing', 'eligible human actor'), 'text', @('only', 'two'))
        { Get-AuditLogProbeSummary -IngestionEnabled $null -Handle @{} -Result @{} -Observations $odd -Elapsed ([timespan]::Zero) -Warnings $null } | Should -Not -Throw
        $text = Get-ProbeText -Ingestion $null -Handle @{ Slices = @('text', $null, @{ Family = 'nonsense'; Status = 'submitted' }); Submitted = 'maybe' } -Result @{ Families = 'text'; AuditLogLoaded = 'maybe'; AuditLogDaysRead = 'many' } -Observations $odd
        $text | Should -Match '(?m)^Submission: submitted unknown, throttled unknown, skip reason none$'
        $text | Should -Match '(?m)^Searches: 0 planned'
        $text | Should -Match '(?m)^Collection: loaded unknown, complete unknown, unknown of unknown day\(s\) read$'
        $text | Should -Match '(?m)^powerapps slices: unknown of unknown read to the end, unknown day\(s\) read; loaded unknown, complete unknown, pipeline observed unknown$'
        $text | Should -Match '(?m)^powerapps records: unknown returned, unknown counted$'
        # Under strict mode a read of a missing key is an error, so the same calls run with it on.
        $strict = InModuleScope AuditLogCollection -Parameters @{ odd = $odd } {
            param($odd)
            Set-StrictMode -Version Latest
            try { @(Get-AuditLogProbeSummary -IngestionEnabled $null -Handle @{} -Result @{} -Observations $odd -Elapsed ([timespan]::Zero) -Warnings $null).Count }
            finally { Set-StrictMode -Off }
        }
        $strict | Should -BeGreaterThan 20
    }
}

Describe 'Get-AuditLogProbeSummary -- against what a real drain returns' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; Initialize-DrainTest
        $script:warn = [System.Collections.Generic.List[string]]::new(); $script:fake = $global:LoaAuditTestFake
    }
    AfterEach { try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams } }

    It 'reads the keys and types the drain returns, counts each unique record once, and carries no raw identity, user or search id' {
        foreach ($q in 'powerapps-0', 'flow-0', 'copilot-0') { $script:fake.Queries[$q] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false }) }
        $upn = 'leak-ZZ@example.test'
        $script:fake.Records['powerapps-0'] = @(@{ value = @(
            (New-AuditRecord 'p1' 'LaunchPowerApp' $upn $script:now @{ AppName = 'app-ZZ' }), (New-AuditRecord 'p2' 'LaunchPowerApp' $upn $script:now @{ AppName = 'app-ZZ' }),
            (New-AuditRecord 'p3' 'AppLaunched' $upn $script:now), (New-AuditRecord 'p4' 'LaunchPowerApp' 'svc@example.test' $script:now @{} 'system'), (New-AuditRecord 'p1' 'LaunchPowerApp' $upn $script:now)
        ) })
        $script:fake.Records['flow-0'] = @(@{ value = @((New-AuditRecord 'f1' 'CreateFlow' $upn $script:now), (New-AuditRecord 'f2' 'DeleteFlow' $upn $script:now)) })
        $script:fake.Records['copilot-0'] = @(@{ value = @(
            (New-AuditRecord 'c1' 'CopilotInteraction' $upn $script:now @{ AppIdentity = 'Copilot.MicrosoftCopilot.Microsoft365Copilot-ZZ'; CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id = 'm-ZZ'; isPrompt = $true }) } }),
            (New-AuditRecord 'c2' 'CopilotInteraction' $upn $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }),
            (New-AuditRecord 'c3' 'CopilotInteraction' $upn $script:now @{ CopilotEventData = @{ AppHost = 'Teams'; AppIdentity = 'Copilot.Studio.00000000-ZZ' } }),
            (New-AuditRecord 'c4' 'BotCreate' $upn $script:now @{ AppIdentity = 'Copilot.Studio.00000000-ZZ' })
        ) })
        $handle = New-Handle @('powerapps', 'flow', 'copilot') 1
        $observed = [System.Collections.Generic.List[object]]::new()
        $result = Complete-AuditLogQueries -Handle $handle -SkippedWarnings $script:warn -Observe { $observed.Add(@($args)) }
        $result.Families.copilot.ReturnedCount | Should -Be 4 -Because 'the fixture must really be read, or the checks below prove nothing'
        $text = Get-ProbeText -Handle $handle -Result $result -Observations $observed -Warnings @($script:warn) -Elapsed ([timespan]::FromSeconds(90))
        $lines = $text -split "`n"
        $lines | Should -Contain 'Unified audit log ingestion (preflight): on'
        $lines | Should -Contain 'Searches: 3 planned, 3 accepted by the service, 0 left pending, 0 not submitted'
        $lines | Should -Contain 'Collection: loaded yes, complete yes, 7 of 7 day(s) read'
        $lines | Should -Contain 'powerapps records: 4 returned, 2 counted'
        $lines | Should -Contain 'powerapps launch records returned (canvas-app launches): 3'
        $lines | Should -Contain "powerapps operation 'LaunchPowerApp': 3 record(s) (counted as a canvas-app launch)"
        $lines | Should -Contain "powerapps operation 'AppLaunched': 1 record(s) (unclassified: not in the module's operation tables)"
        $lines | Should -Contain 'flow records: 2 returned, 1 counted'
        $lines | Should -Contain 'copilot records: 4 returned, 4 counted'
        $lines | Should -Contain 'copilot slices: 1 of 1 read to the end, 7 day(s) read; loaded yes, complete yes, pipeline observed yes'
        $lines | Should -Contain 'copilot identity family studio: 2 record(s)'
        $lines | Should -Contain 'copilot identity family microsoftCopilot: 1 record(s)'
        $lines | Should -Contain 'copilot identity family absent: 1 record(s)'
        $lines | Should -Contain 'copilot identity found in auditData: 2 record(s)'
        $lines | Should -Contain 'copilot identity found in eventData: 1 record(s)'
        $lines | Should -Contain "copilot AppHost 'Word', identity microsoftCopilot: 1 record(s), in the fallback table"
        $lines | Should -Contain "copilot AppHost 'Word', identity absent: 1 record(s), in the fallback table"
        $lines | Should -Contain "copilot AppHost 'Teams', identity studio: 1 record(s), outside the fallback table"
        $lines | Should -Contain 'copilot AppHost (blank), identity studio: 1 record(s), outside the fallback table'
        $lines | Should -Contain 'copilot records with message metadata: 1'
        $lines | Should -Contain 'copilot records without message metadata: 3'
        $lines | Should -Contain 'copilot CopilotInteraction records with message metadata: 1 of 3'
        $lines | Should -Contain 'Elapsed (submitting and reading): 0:01:30'
        # Since the identity fix the summary prints the identity FORM, a constant of the module: the listed words and <masked> in place of every other
        # component, so the words Copilot.Studio and Copilot.MicrosoftCopilot are printed by design. What must never appear is what the canaries carry.
        $lines | Should -Contain "copilot identity form 'Copilot.Studio.<masked>', identity studio: 2 record(s)"
        $lines | Should -Contain "copilot identity form 'Copilot.MicrosoftCopilot.<masked>', identity microsoftCopilot: 1 record(s)" -Because 'Microsoft365Copilot-ZZ is not a listed surface, so it is masked whole'
        $lines | Should -Contain 'copilot identity form (blank), identity absent: 1 record(s)'
        $lines | Should -Contain "copilot licence type missing, identity form 'Copilot.Studio.<masked>': 2 record(s)"
        $lines | Should -Contain "copilot operation 'CopilotInteraction', actor eligible human actor: 3 record(s)"
        $lines | Should -Contain "copilot operation 'BotCreate', actor eligible human actor: 1 record(s)"
        $lines | Should -Contain "powerapps operation 'LaunchPowerApp', actor eligible human actor: 2 record(s)"
        $lines | Should -Contain "powerapps operation 'LaunchPowerApp', actor explicit non-human actor: 1 record(s)" -Because 'the system actor is counted, named by its category and by nothing else'
        $text | Should -Not -Match 'ZZ|00000000|example\.test|svc@|search-|powerapps-0|flow-0|copilot-0' -Because 'no raw identity, no user, no search id'
    }

    It 'never prints an agent component, whatever it looks like, through the real drain, builder, tally and summary: the alphabetic BuiltIn name the first draft''s pattern would have printed is masked, beside a control whose listed labels print (review finding IF-R1, mutant ID-M6b)' {
        $script:fake.Queries['copilot-0'] = @(@{ status = 'succeeded'; isRecordCountLimitExceeded = $false })
        $marker = 'BuiltIn_ConfidentialCustomerAgent'
        $script:fake.Records['copilot-0'] = @(@{ value = @(
            (New-IdRecord 'if-1' "MicrosoftAgent.Word.$marker" -AppHost 'Word'),
            (New-IdRecord 'if-2' 'Copilot.M365Copilot.Apps' -AppHost 'Word')
        ) })
        $handle = New-Handle @('copilot') 1
        $observed = [System.Collections.Generic.List[object]]::new()
        $result = Complete-AuditLogQueries -Handle $handle -SkippedWarnings $script:warn -Observe { $observed.Add(@($args)) }
        $result.Families.copilot.ReturnedCount | Should -Be 2 -Because 'the fixture must really be read, or the scans below prove nothing'
        $observed.Count | Should -Be 2
        $tupleText = @($observed | ForEach-Object { ($_ | ForEach-Object { [string]$_ }) -join '|' }) -join "`n"
        $tupleText | Should -Not -Match 'ConfidentialCustomer|BuiltIn_' -Because 'the tuple the observer receives holds the masked form and nothing of the agent component'
        $text = Get-ProbeText -Handle $handle -Result $result -Observations $observed -Warnings @($script:warn)
        $text | Should -Not -Match 'ConfidentialCustomer|BuiltIn_' -Because 'a pattern is not an allowlist: no agent component is ever printed'
        $lines = $text -split "`n"
        $lines | Should -Contain "copilot identity form 'MicrosoftAgent.Word.<masked>', identity microsoftAgent: 1 record(s)" -Because 'control: the listed app label prints'
        $lines | Should -Contain "copilot identity form 'Copilot.M365Copilot.Apps', identity microsoftCopilot: 1 record(s)" -Because 'control: the listed family and surface labels print'
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# The identity fix, Task 1: the probe's identity forms, licence-type categories and actor categories (owner decisions ID-4 and ID-5, review finding IF-R1)
# ---------------------------------------------------------------------------------------------------------------------
# The probe prints the FORM of each copilot record's identity (finite lists of Microsoft's own labels compared exactly without regard to case, each
# match printed as the list's own spelling, <masked> in place of every other component; the agent component of a MicrosoftAgent identity and a Studio
# remainder always masked), the licence-type CATEGORY (Premium, Starter, missing or unrecognised) and the ACTOR category (eligible human actor,
# explicit non-human actor, missing or unresolved actor). Every test below runs RAW records through the module's own observation builder, tally and
# summary, so a spelling that leaks is caught wherever in the chain it leaks.

Describe 'The probe''s identity forms, licence-type categories and actor categories (identity fix, ID-4, ID-5, IF-R1)' {
    Context 'the identity form' {
        It 'prints the identity <Identity> as the form <Form> of the identity family <Family>, and nothing of the components it masks' -ForEach @(
            # Learn's form and the observed alias: the listed surface prints in the list's own spelling, any other component is masked.
            @{ Identity = 'Copilot.MicrosoftCopilot.Microsoft365Copilot'; Form = 'Copilot.MicrosoftCopilot.Microsoft365Copilot'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'Copilot.MicrosoftCopilot.BizChat'; Form = 'Copilot.MicrosoftCopilot.BizChat'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'Copilot.M365Copilot.Apps'; Form = 'Copilot.M365Copilot.Apps'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'Copilot.M365Copilot.Bizchat'; Form = 'Copilot.M365Copilot.BizChat'; Family = 'microsoftCopilot'; Hidden = 'Bizchat' }
            @{ Identity = 'Copilot.M365Copilot.WebChat'; Form = 'Copilot.M365Copilot.WebChat'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'Copilot.M365Copilot.CoworkChat'; Form = 'Copilot.M365Copilot.CoworkChat'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'Copilot.M365Copilot.Microsoft365Copilot'; Form = 'Copilot.M365Copilot.Microsoft365Copilot'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'COPILOT.M365COPILOT.COWORKCHAT'; Form = 'Copilot.M365Copilot.CoworkChat'; Family = 'microsoftCopilot'; Hidden = 'COWORKCHAT|COPILOT\.M365COPILOT' }
            @{ Identity = 'copilot.microsoftcopilot.bizchat'; Form = 'Copilot.MicrosoftCopilot.BizChat'; Family = 'microsoftCopilot'; Hidden = 'bizchat|copilot\.microsoftcopilot' }
            @{ Identity = '  Copilot.M365Copilot.Apps  '; Form = 'Copilot.M365Copilot.Apps'; Family = 'microsoftCopilot'; Hidden = $null }
            @{ Identity = 'Copilot.M365Copilot.NewSurfaceZZ'; Form = 'Copilot.M365Copilot.<masked>'; Family = 'microsoftCopilot'; Hidden = 'NewSurfaceZZ' }
            @{ Identity = 'Copilot.MicrosoftCopilot.SurfaceZZ'; Form = 'Copilot.MicrosoftCopilot.<masked>'; Family = 'microsoftCopilot'; Hidden = 'SurfaceZZ' }
            @{ Identity = 'Copilot.M365Copilot.Apps.ExtraZZ'; Form = 'Copilot.M365Copilot.Apps.<masked>'; Family = 'microsoftCopilot'; Hidden = 'ExtraZZ' }
            @{ Identity = 'Copilot.M365Copilot.Apps.ExtraZZ.MoreZZ'; Form = 'Copilot.M365Copilot.Apps.<masked>.<masked>'; Family = 'microsoftCopilot'; Hidden = 'ExtraZZ|MoreZZ' }
            @{ Identity = 'Copilot.MicrosoftCopilot.NewZZ.ExtraZZ'; Form = 'Copilot.MicrosoftCopilot.<masked>.<masked>'; Family = 'microsoftCopilot'; Hidden = 'NewZZ|ExtraZZ' }
            @{ Identity = 'Copilot.M365Copilot.Apps.'; Form = 'Copilot.M365Copilot.Apps.<masked>'; Family = 'microsoftCopilot'; Hidden = $null }
            # A Studio identity carries an application id: always masked whole, however many components follow the prefix.
            @{ Identity = 'Copilot.Studio.f4d97b45-1deb-40ce-9004-b473b79eab85'; Form = 'Copilot.Studio.<masked>'; Family = 'studio'; Hidden = 'f4d97b45|b473b79eab85' }
            @{ Identity = 'copilot.studio.appZZ.moreZZ'; Form = 'Copilot.Studio.<masked>'; Family = 'studio'; Hidden = 'appZZ|moreZZ' }
            # A first-party agent: the listed app prints, the AGENT component never does, an unlisted app is masked.
            @{ Identity = 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent'; Form = 'MicrosoftAgent.OutlookDraftsChatSteering.<masked>'; Family = 'microsoftAgent'; Hidden = 'BuiltIn_|ChatSteeringAgent' }
            @{ Identity = 'MicrosoftAgent.Word.BuiltIn_WordAgent'; Form = 'MicrosoftAgent.Word.<masked>'; Family = 'microsoftAgent'; Hidden = 'BuiltIn_|WordAgent' }
            @{ Identity = 'MicrosoftAgent.Excel.AgentZZ'; Form = 'MicrosoftAgent.Excel.<masked>'; Family = 'microsoftAgent'; Hidden = 'AgentZZ' }
            @{ Identity = 'MicrosoftAgent.PowerPoint.AgentZZ'; Form = 'MicrosoftAgent.PowerPoint.<masked>'; Family = 'microsoftAgent'; Hidden = 'AgentZZ' }
            @{ Identity = 'MicrosoftAgent.Outlook.AgentZZ'; Form = 'MicrosoftAgent.Outlook.<masked>'; Family = 'microsoftAgent'; Hidden = 'AgentZZ' }
            @{ Identity = 'microsoftagent.WORD.AgentZZ'; Form = 'MicrosoftAgent.Word.<masked>'; Family = 'microsoftAgent'; Hidden = 'AgentZZ|WORD|microsoftagent' }
            @{ Identity = 'MicrosoftAgent.Word.BuiltIn_WordAgent.ExtraZZ'; Form = 'MicrosoftAgent.Word.<masked>.<masked>'; Family = 'microsoftAgent'; Hidden = 'BuiltIn_|ExtraZZ' }
            @{ Identity = 'MicrosoftAgent.Word'; Form = 'MicrosoftAgent.Word'; Family = 'microsoftAgent'; Hidden = $null }
            @{ Identity = 'MicrosoftAgent.0123abcd-0000-0000-0000-00000000ZZ00.SomeAgentZZ'; Form = 'MicrosoftAgent.<masked>.<masked>'; Family = 'microsoftAgent'; Hidden = '0123abcd|00000000ZZ00|SomeAgentZZ' }
            @{ Identity = 'MicrosoftAgent.NewAppZZ.SomeAgentZZ'; Form = 'MicrosoftAgent.<masked>.<masked>'; Family = 'microsoftAgent'; Hidden = 'NewAppZZ|SomeAgentZZ' }
            @{ Identity = 'MicrosoftAgent.Word.'; Form = 'MicrosoftAgent.Word.<masked>'; Family = 'microsoftAgent'; Hidden = $null }
            @{ Identity = 'MicrosoftAgent.Word.Excel'; Form = 'MicrosoftAgent.Word.<masked>'; Family = 'microsoftAgent'; Hidden = 'Excel' }
            # Any other value, present: masked as a whole, and counted under the family other.
            @{ Identity = 'Copilot.NewGroupZZ.Apps'; Form = '<masked>'; Family = 'other'; Hidden = 'NewGroupZZ' }
            @{ Identity = 'Copilot.Security.SecurityCopilotZZ'; Form = '<masked>'; Family = 'other'; Hidden = 'SecurityCopilotZZ|Copilot\.Security' }
            @{ Identity = 'Foo.Bar.BazZZ'; Form = '<masked>'; Family = 'other'; Hidden = 'BazZZ|Foo\.Bar' }
            @{ Identity = 'X.Copilot.M365Copilot.AppsZZ'; Form = '<masked>'; Family = 'other'; Hidden = 'AppsZZ' }
            @{ Identity = 'Copilot.M365Copilot.'; Form = '<masked>'; Family = 'other'; Hidden = $null }
            @{ Identity = 'Copilot.Studio.'; Form = '<masked>'; Family = 'other'; Hidden = $null }
            @{ Identity = 'MicrosoftAgent.   '; Form = '<masked>'; Family = 'other'; Hidden = $null }
            @{ Identity = 'Copilot.M365CopilotX.AppsZZ'; Form = '<masked>'; Family = 'other'; Hidden = 'M365CopilotX|AppsZZ' }
            @{ Identity = 12345; Form = '<masked>'; Family = 'other'; Hidden = '12345' }
        ) {
            $lines = Get-ProbeLinesOfRecords @(@{ Family = 'copilot'; Record = (New-IdRecord 'fm1' $Identity) })
            $shown = "'" + $Form + "'"
            $lines | Should -Contain ('copilot identity form ' + $shown + ', identity ' + $Family + ': 1 record(s)')
            $lines | Should -Contain ('copilot identity family ' + $Family + ': 1 record(s)')
            if ($null -ne $Hidden) { ($lines -join "`n") | Should -Not -MatchExactly $Hidden -Because 'the form is built from the lists of the module: no other component, spelling or case of the record reaches the output' }
        }
        It 'prints an identity found only in CopilotEventData by the same form, and lets the auditData identity decide when both are present' {
            $eventOnly = New-AuditRecord 'ev1' 'CopilotInteraction' 'testuser@contoso.com' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; AppIdentity = 'Copilot.M365Copilot.WebChat' } }
            $both = New-AuditRecord 'ev2' 'CopilotInteraction' 'testuser@contoso.com' $script:now @{ AppIdentity = 'MicrosoftAgent.Word.AgentZZ'; CopilotEventData = @{ AppHost = 'Word'; AppIdentity = 'Copilot.M365Copilot.Apps' } }
            $lines = Get-ProbeLinesOfRecords @(@{ Family = 'copilot'; Record = $eventOnly }, @{ Family = 'copilot'; Record = $both })
            $lines | Should -Contain "copilot identity form 'Copilot.M365Copilot.WebChat', identity microsoftCopilot: 1 record(s)"
            $lines | Should -Contain "copilot identity form 'MicrosoftAgent.Word.<masked>', identity microsoftAgent: 1 record(s)" -Because 'the identity that decided the family is the one the form is made of'
            ($lines -join "`n") | Should -Not -Match 'AgentZZ'
            @($lines | Where-Object { $_ -like 'copilot identity form *' }).Count | Should -Be 2
        }
        It 'prints a record with no identity, or a blank one, as a blank form of the identity family absent' {
            $none = New-IdRecord 'nf1' $null -AppHost 'Word'
            $blank = New-IdRecord 'nf2' '   ' -AppHost 'Word'
            $lines = Get-ProbeLinesOfRecords @(@{ Family = 'copilot'; Record = $none }, @{ Family = 'copilot'; Record = $blank })
            $lines | Should -Contain 'copilot identity form (blank), identity absent: 2 record(s)'
        }
        It 'orders the forms of one identity family most frequent first, and the licence-type lines of a form the same way (the shape of the first probe''s table at a tenth of its size)' {
            $rows = [System.Collections.Generic.List[object]]::new()
            $add = {
                param([string]$Identity, [int]$Count, $Licence)
                for ($i = 0; $i -lt $Count; $i++) { $rows.Add(@{ Family = 'copilot'; Record = (New-IdRecord "tb-$($rows.Count)" $Identity -Licence $Licence) }) }
            }
            & $add 'Copilot.M365Copilot.Apps' 72 $null
            & $add 'Copilot.M365Copilot.Apps' 1 'Premium'
            & $add 'Copilot.M365Copilot.Bizchat' 35 'Premium'
            & $add 'Copilot.M365Copilot.Bizchat' 1 $null
            & $add 'Copilot.M365Copilot.WebChat' 13 'Starter'
            & $add 'Copilot.M365Copilot.WebChat' 5 'Premium'
            & $add 'Copilot.M365Copilot.CoworkChat' 5 $null
            & $add 'MicrosoftAgent.OutlookDraftsChatSteering.BuiltIn_OutlookDraftsChatSteeringAgent' 6 'Premium'
            $lines = Get-ProbeLinesOfRecords $rows
            $expected = @(
                "copilot identity form 'Copilot.M365Copilot.Apps', identity microsoftCopilot: 73 record(s)"
                "copilot licence type missing, identity form 'Copilot.M365Copilot.Apps': 72 record(s)"
                "copilot licence type Premium, identity form 'Copilot.M365Copilot.Apps': 1 record(s)"
                "copilot identity form 'Copilot.M365Copilot.BizChat', identity microsoftCopilot: 36 record(s)"
                "copilot licence type Premium, identity form 'Copilot.M365Copilot.BizChat': 35 record(s)"
                "copilot licence type missing, identity form 'Copilot.M365Copilot.BizChat': 1 record(s)"
                "copilot identity form 'Copilot.M365Copilot.WebChat', identity microsoftCopilot: 18 record(s)"
                "copilot licence type Starter, identity form 'Copilot.M365Copilot.WebChat': 13 record(s)"
                "copilot licence type Premium, identity form 'Copilot.M365Copilot.WebChat': 5 record(s)"
                "copilot identity form 'Copilot.M365Copilot.CoworkChat', identity microsoftCopilot: 5 record(s)"
                "copilot licence type missing, identity form 'Copilot.M365Copilot.CoworkChat': 5 record(s)"
                "copilot identity form 'MicrosoftAgent.OutlookDraftsChatSteering.<masked>', identity microsoftAgent: 6 record(s)"
                "copilot licence type Premium, identity form 'MicrosoftAgent.OutlookDraftsChatSteering.<masked>': 6 record(s)"
            )
            $found = @($lines | Where-Object { $_ -like 'copilot identity form *' -or $_ -like 'copilot licence type *' })
            $found | Should -Be $expected -Because 'the lines, their counts and their order: forms by identity family (the larger family first), each followed by its licence-type categories, most frequent first'
        }
    }

    Context 'the licence-type category' {
        It 'reads the licence type <Value> as <Category>, in the module and in the printed line (ID-4)' -ForEach @(
            @{ Value = 'Premium'; Category = 'Premium' }, @{ Value = 'premium'; Category = 'Premium' }, @{ Value = 'PREMIUM'; Category = 'Premium' }, @{ Value = '  Premium  '; Category = 'Premium' }
            @{ Value = 'Starter'; Category = 'Starter' }, @{ Value = 'starter'; Category = 'Starter' }, @{ Value = ' Starter '; Category = 'Starter' }
            @{ Value = $null; Category = 'missing' }, @{ Value = ''; Category = 'missing' }, @{ Value = '   '; Category = 'missing' }, @{ Value = "`t"; Category = 'missing' }
            @{ Value = 'Gold'; Category = 'unrecognised' }, @{ Value = 'Premium2'; Category = 'unrecognised' }, @{ Value = 'Premium Starter'; Category = 'unrecognised' }, @{ Value = 'PremiumZZ'; Category = 'unrecognised' }
            @{ Value = 42; Category = 'unrecognised' }, @{ Value = $true; Category = 'unrecognised' }, @{ Value = @{ Name = 'Premium' }; Category = 'unrecognised' }
        ) {
            # NOT $category for the answer: variable names are case-insensitive, so it would overwrite the expected $Category of the row (the first draft of
            # this test did, and the two mutants that break the normaliser survived it).
            $record = New-IdRecord 'lc1' 'Copilot.M365Copilot.Apps' -Licence $Value
            $answer = InModuleScope AuditLogCollection -Parameters @{ record = $record } { param($record) Get-AuditLogLicenceTypeCategory -Record $record }
            $answer | Should -BeExactly $Category
            (Get-ObservationOf 'copilot' $record)[7] | Should -BeExactly $Category -Because 'the observation carries the category, never the raw value'
            $lines = Get-ProbeLinesOfRecords @(@{ Family = 'copilot'; Record = $record })
            $lines | Should -Contain ('copilot licence type ' + $Category + ", identity form 'Copilot.M365Copilot.Apps': 1 record(s)")
            ($lines -join "`n") | Should -Not -Match 'PremiumZZ|Premium2|Gold|Premium Starter' -Because 'the raw value of a licence type is never printed'
        }
        It 'reads the licence type from CopilotEventData first and from auditData second, and the first value that is not blank decides' -ForEach @(
            @{ Case = 'only in CopilotEventData'; EventValue = 'Starter'; AuditValue = $null; Category = 'Starter' }
            @{ Case = 'only in auditData'; EventValue = $null; AuditValue = 'Premium'; Category = 'Premium' }
            @{ Case = 'in both, CopilotEventData first'; EventValue = 'Starter'; AuditValue = 'Premium'; Category = 'Starter' }
            @{ Case = 'blank in CopilotEventData, auditData decides'; EventValue = '  '; AuditValue = 'Premium'; Category = 'Premium' }
            @{ Case = 'unrecognised in CopilotEventData, which decides, not auditData'; EventValue = 'Gold'; AuditValue = 'Premium'; Category = 'unrecognised' }
            @{ Case = 'blank in both'; EventValue = ''; AuditValue = ' '; Category = 'missing' }
            @{ Case = 'in neither'; EventValue = $null; AuditValue = $null; Category = 'missing' }
        ) {
            $eventData = @{ AppHost = 'Word' }
            if ($null -ne $EventValue) { $eventData['LicenseType'] = $EventValue }
            $data = @{ AppIdentity = 'Copilot.M365Copilot.Apps'; CopilotEventData = $eventData }
            if ($null -ne $AuditValue) { $data['LicenseType'] = $AuditValue }
            $record = New-AuditRecord 'lc2' 'CopilotInteraction' 'testuser@contoso.com' $script:now $data
            (Get-ObservationOf 'copilot' $record)[7] | Should -BeExactly $Category -Because $Case
        }
        It 'reads a record with no CopilotEventData, a payload that is not an object and a non-copilot family without throwing, as missing or blank' {
            (Get-ObservationOf 'copilot' (New-AuditRecord 'lc3' 'BotCreate' 'testuser@contoso.com' $script:now @{}))[7] | Should -BeExactly 'missing'
            (Get-ObservationOf 'copilot' @{ id = 'lc4'; operation = 'CopilotInteraction'; userPrincipalName = 'testuser@contoso.com'; userType = 'regular'; auditData = 'text' })[7] | Should -BeExactly 'missing'
            (Get-ObservationOf 'copilot' @{ id = 'lc5'; operation = 'CopilotInteraction'; userPrincipalName = 'testuser@contoso.com'; userType = 'regular' })[7] | Should -BeExactly 'missing'
            (Get-ObservationOf 'powerapps' (New-AuditRecord 'lc6' 'LaunchPowerApp' 'testuser@contoso.com' $script:now @{ LicenseType = 'Premium'; CopilotEventData = @{ LicenseType = 'Premium' } }))[7] | Should -BeExactly '' -Because 'the licence type is a copilot-family fact: the other families carry a blank'
        }
    }

    Context 'the actor category' {
        It 'puts a record whose user type is <UserType> and whose principal name is <Upn> in the category <Category>' -ForEach @(
            @{ UserType = 'regular'; Upn = 'testuser@contoso.com'; Category = 'eligible human actor' }
            @{ UserType = 'Regular'; Upn = 'testuser@contoso.com'; Category = 'eligible human actor' }
            @{ UserType = 'admin'; Upn = 'testuser@contoso.com'; Category = 'eligible human actor' }
            @{ UserType = 'guest'; Upn = 'guest_contoso.com#EXT#@fabrikam.example'; Category = 'eligible human actor' }
            @{ UserType = 'system'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'System'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'application'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'servicePrincipal'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'SERVICEPRINCIPAL'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'customPolicy'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'systemPolicy'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'agent'; Upn = 'testuser@contoso.com'; Category = 'explicit non-human actor' }
            @{ UserType = 'system'; Upn = ''; Category = 'explicit non-human actor' }
            @{ UserType = 'regular'; Upn = ''; Category = 'missing or unresolved actor' }
            @{ UserType = 'regular'; Upn = '   '; Category = 'missing or unresolved actor' }
            @{ UserType = 'admin'; Upn = ''; Category = 'missing or unresolved actor' }
            @{ UserType = 'guest'; Upn = ''; Category = 'missing or unresolved actor' }
            @{ UserType = 'reserved'; Upn = 'testuser@contoso.com'; Category = 'missing or unresolved actor' }
            @{ UserType = 'dcAdmin'; Upn = 'testuser@contoso.com'; Category = 'missing or unresolved actor' }
            @{ UserType = 'partnerTechnician'; Upn = 'testuser@contoso.com'; Category = 'missing or unresolved actor' }
            @{ UserType = 'unknownFutureValue'; Upn = 'testuser@contoso.com'; Category = 'missing or unresolved actor' }
            @{ UserType = 'somethingNew'; Upn = 'testuser@contoso.com'; Category = 'missing or unresolved actor' }
            @{ UserType = ''; Upn = 'testuser@contoso.com'; Category = 'missing or unresolved actor' }
        ) {
            $record = New-IdRecord 'ac1' 'Copilot.M365Copilot.Apps' -Upn $Upn -UserType $UserType
            (Get-ObservationOf 'copilot' $record)[8] | Should -BeExactly $Category
            $lines = Get-ProbeLinesOfRecords @(@{ Family = 'copilot'; Record = $record })
            $lines | Should -Contain ("copilot operation 'CopilotInteraction', actor " + $Category + ': 1 record(s)')
            ($lines -join "`n") | Should -Not -Match 'testuser|contoso|fabrikam|EXT#' -Because 'the category names no user'
        }
        It 'puts a record with a missing or non-text user type, or no principal name key at all, in missing or unresolved actor' {
            $noType = New-IdRecord 'ac2' 'Copilot.M365Copilot.Apps'; $noType.Remove('userType')
            $numeric = New-IdRecord 'ac3' 'Copilot.M365Copilot.Apps'; $numeric['userType'] = 0
            $nullType = New-IdRecord 'ac4' 'Copilot.M365Copilot.Apps'; $nullType['userType'] = $null
            $noUpn = New-IdRecord 'ac5' 'Copilot.M365Copilot.Apps'; $noUpn.Remove('userPrincipalName')
            $numericUpn = New-IdRecord 'ac6' 'Copilot.M365Copilot.Apps'; $numericUpn['userPrincipalName'] = 42
            foreach ($record in $noType, $numeric, $nullType, $noUpn, $numericUpn) { (Get-ObservationOf 'copilot' $record)[8] | Should -BeExactly 'missing or unresolved actor' }
            $systemNoUpn = New-IdRecord 'ac7' 'Copilot.M365Copilot.Apps' -UserType 'system'; $systemNoUpn.Remove('userPrincipalName')
            (Get-ObservationOf 'copilot' $systemNoUpn)[8] | Should -BeExactly 'explicit non-human actor' -Because 'a user type that names a non-person is explicit whether or not a principal name is there'
        }
        It 'reads the actor of a powerapps and a flow record too, and prints the categories per operation, most frequent first' {
            $rows = @(
                @{ Family = 'powerapps'; Record = (New-AuditRecord 'ap1' 'LaunchPowerApp' 'testuser@contoso.com' $script:now @{ AppName = 'A' }) }
                @{ Family = 'powerapps'; Record = (New-AuditRecord 'ap2' 'LaunchPowerApp' 'testuser@contoso.com' $script:now @{ AppName = 'A' }) }
                @{ Family = 'powerapps'; Record = (New-AuditRecord 'ap3' 'LaunchPowerApp' 'svc@contoso.com' $script:now @{} 'servicePrincipal') }
                @{ Family = 'powerapps'; Record = (New-AuditRecord 'ap4' 'LaunchPowerApp' '' $script:now @{} 'regular') }
                @{ Family = 'flow'; Record = (New-AuditRecord 'fl1' 'CreateFlow' 'testuser@contoso.com' $script:now) }
                @{ Family = 'copilot'; Record = (New-IdRecord 'cp1' 'Copilot.M365Copilot.Apps') }
                @{ Family = 'copilot'; Record = (New-IdRecord 'cp2' 'MicrosoftAgent.Word.x' -Upn '' -Op 'BotCreate') }
                @{ Family = 'copilot'; Record = (New-IdRecord 'cp3' 'MicrosoftAgent.Word.x' -Upn '' -Op 'BotCreate') }
            )
            $lines = Get-ProbeLinesOfRecords $rows
            $actorLines = @($lines | Where-Object { $_ -match ', actor ' })
            $actorLines | Should -Be @(
                "powerapps operation 'LaunchPowerApp', actor eligible human actor: 2 record(s)"
                "powerapps operation 'LaunchPowerApp', actor explicit non-human actor: 1 record(s)"
                "powerapps operation 'LaunchPowerApp', actor missing or unresolved actor: 1 record(s)"
                "flow operation 'CreateFlow', actor eligible human actor: 1 record(s)"
                "copilot operation 'BotCreate', actor missing or unresolved actor: 2 record(s)"
                "copilot operation 'CopilotInteraction', actor eligible human actor: 1 record(s)"
            ) -Because 'per family and per operation (the more frequent operation first), the categories most frequent first and equal counts in ordinal order'
            ($lines -join "`n") | Should -Not -Match 'testuser|contoso|svc@'
        }
    }

    Context 'the nine values and what they hold'  {
        It 'hands the observer nine values of the right types for a copilot record, and the blank diagnostics for a powerapps record' {
            $copilot = Get-ObservationOf 'copilot' (New-IdRecord 'nv1' 'Copilot.M365Copilot.WebChat' -AppHost 'Office' -Prompt $true -Licence 'Starter')
            $copilot.Count | Should -Be 9
            $copilot[0] | Should -BeExactly 'copilot'; $copilot[1] | Should -BeExactly 'CopilotInteraction'; $copilot[2] | Should -BeExactly 'Office'
            $copilot[3] | Should -BeOfType [bool]; $copilot[3] | Should -BeTrue
            $copilot[4] | Should -BeExactly 'microsoftCopilot'; $copilot[5] | Should -BeExactly 'auditData'
            $copilot[6] | Should -BeExactly 'Copilot.M365Copilot.WebChat'; $copilot[7] | Should -BeExactly 'Starter'; $copilot[8] | Should -BeExactly 'eligible human actor'
            foreach ($index in 0, 1, 2, 4, 5, 6, 7, 8) { $copilot[$index] | Should -BeOfType [string] -Because "value $index is text" }
            $agent = Get-ObservationOf 'copilot' (New-IdRecord 'nv2' 'MicrosoftAgent.Word.BuiltIn_WordAgent' -AppHost 'Word' -Prompt $false -Licence 'Premium')
            $agent[4] | Should -BeExactly 'microsoftAgent'; $agent[6] | Should -BeExactly 'MicrosoftAgent.Word.<masked>'; $agent[7] | Should -BeExactly 'Premium'
            $apps = Get-ObservationOf 'powerapps' (New-AuditRecord 'nv3' 'LaunchPowerApp' 'testuser@contoso.com' $script:now @{ AppIdentity = 'Copilot.M365Copilot.Apps'; CopilotEventData = @{ AppHost = 'Word'; LicenseType = 'Premium' } })
            $apps.Count | Should -Be 9
            @($apps[2], $apps[4], $apps[5], $apps[6], $apps[7]) | Should -Be @('', '', '', '', '')
            $apps[3] | Should -BeFalse; $apps[8] | Should -BeExactly 'eligible human actor'
        }
        It 'reads a summary observation that holds a null member as a blank member, never throwing (a mandatory array parameter refuses a null member)' {
            $obs = New-Observations @(
                , @('copilot', 'CopilotInteraction', 'Word', $true, 'microsoftCopilot', 'auditData', $null, $null, $null)
                , @('powerapps', 'AppLaunched', '', $false, '', '', $null, $null, $null)
            )
            $obs.Count | Should -Be 2 -Because 'two tuples, each holding three null members'
            { Get-ProbeText -Observations $obs } | Should -Not -Throw
            $lines = (Get-ProbeText -Observations $obs) -split "`n"
            $lines | Should -Contain 'copilot identity form (blank), identity microsoftCopilot: 1 record(s)'
            $lines | Should -Contain 'copilot licence type (blank), identity form (blank): 1 record(s)'
            $lines | Should -Contain "copilot operation 'CopilotInteraction', actor (blank): 1 record(s)"
            $lines | Should -Contain "powerapps operation 'AppLaunched', actor (blank): 1 record(s)"
        }
        It 'prints nothing a record carries beyond the module''s own words: a marker in every identity component, principal name, message, resource, thread, licence type and user type never appears' {
            $marker = 'ZZ-canary'
            $messages = @(@{ Id = "msg-$marker"; isPrompt = $true })
            $extra = @{ Messages = $messages; ThreadId = "thread-$marker"; AccessedResources = @(@{ Name = "secret-$marker.docx"; SiteUrl = "https://zz.example/$marker" }) }
            $rows = @(
                @{ Family = 'copilot'; Record = (New-IdRecord 'pv1' "Copilot.M365Copilot.Surface$marker" -Upn "leak-$marker@contoso.com" -Licence "Premium-$marker" -Extra $extra) }
                @{ Family = 'copilot'; Record = (New-IdRecord 'pv2' "MicrosoftAgent.App$marker.Agent$marker" -Upn "leak-$marker@contoso.com" -Licence "Gold-$marker" -Extra $extra) }
                @{ Family = 'copilot'; Record = (New-IdRecord 'pv3' "Copilot.Studio.$marker-0000" -Upn "leak-$marker@contoso.com" -UserType "type-$marker" -Extra $extra) }
                @{ Family = 'copilot'; Record = (New-IdRecord 'pv4' "Foo.$marker.Bar" -Upn "leak-$marker@contoso.com" -Extra $extra) }
                @{ Family = 'copilot'; Record = (New-IdRecord 'pv5' "Copilot.M365Copilot.Apps.$marker" -Upn "leak-$marker@contoso.com" -Licence "Starter" -Extra $extra) }
                @{ Family = 'powerapps'; Record = (New-AuditRecord 'pv6' 'LaunchPowerApp' "leak-$marker@contoso.com" $script:now @{ AppName = "app-$marker" }) }
            )
            $tupleText = @($rows | ForEach-Object { ((Get-ObservationOf $_.Family $_.Record) | ForEach-Object { [string]$_ }) -join '|' }) -join "`n"
            $lines = Get-ProbeLinesOfRecords $rows
            $text = $lines -join "`n"
            $text | Should -Not -Match 'ZZ|canary|leak|secret|thread|msg-|zz\.example|contoso|docx' -Because 'only the module''s own words print'
            $tupleText | Should -Not -Match 'ZZ|canary|leak|secret|thread|msg-|zz\.example|contoso|docx' -Because 'and the observation the drain hands over holds the same words and no more'
            $lines | Should -Contain "copilot identity form 'Copilot.M365Copilot.<masked>', identity microsoftCopilot: 1 record(s)" -Because 'control: the masked forms and the categories are printed'
            $lines | Should -Contain "copilot identity form 'MicrosoftAgent.<masked>.<masked>', identity microsoftAgent: 1 record(s)"
            $lines | Should -Contain "copilot identity form 'Copilot.M365Copilot.Apps.<masked>', identity microsoftCopilot: 1 record(s)"
            $lines | Should -Contain "copilot licence type unrecognised, identity form 'Copilot.M365Copilot.<masked>': 1 record(s)"
            $lines | Should -Contain "copilot operation 'CopilotInteraction', actor missing or unresolved actor: 1 record(s)" -Because 'the unrecognised user type reads as unresolved'
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------
# The identity fix, Task 1: the raw LicenseType is read in ONE place (owner decision ID-4, review clarification C6 and note IF2-N2)
# ---------------------------------------------------------------------------------------------------------------------
# The licence type is undocumented and its entitlement meaning unverified, so it must change no class, count, stamp or reader. The module reads the raw
# field in one private normaliser, Get-AuditLogLicenceTypeCategory, whose only caller is the probe's observation builder; the tuple, the tally and the
# summary see the category alone. The pins read the module through the parser, so a comment that mentions the field never counts and a read does.

Describe 'The raw LicenseType is read only by the diagnostic normaliser, which only the observation builder calls (identity fix, ID-4, C6)' {
    BeforeAll {
        $script:ltTokens = $null
        $script:ltParseErrors = $null
        $script:ltAst = [System.Management.Automation.Language.Parser]::ParseFile($script:auditLogModulePath, [ref]$script:ltTokens, [ref]$script:ltParseErrors)
        # The name of the innermost function of $Ast that holds $Offset, '' when none does.
        $script:ltOwner = {
            param($Ast, [int]$Offset)
            $holders = @($Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Extent.StartOffset -le $Offset -and $Offset -lt $node.Extent.EndOffset }, $true))
            if ($holders.Count -eq 0) { return '' }
            @($holders | Sort-Object { $_.Extent.StartOffset } -Descending)[0].Name
        }
        # The functions holding a token of $Tokens that is not a comment and whose text matches $Pattern.
        $script:ltOwnersOf = {
            param($Ast, $Tokens, [string]$Pattern)
            @($Tokens | Where-Object { $_.Kind -ne [System.Management.Automation.Language.TokenKind]::Comment -and $_.Text -match $Pattern } | ForEach-Object { & $script:ltOwner $Ast $_.Extent.StartOffset } | Sort-Object -Unique)
        }
    }

    It 'parses the module and finds the field name in its code, so the pins below read something' {
        @($script:ltParseErrors).Count | Should -Be 0
        @(& ($script:ltOwnersOf) $script:ltAst $script:ltTokens 'LicenseType').Count | Should -BeGreaterThan 0 -Because 'a pin over no occurrence proves nothing'
    }
    It 'names the raw LicenseType field in code only inside Get-AuditLogLicenceTypeCategory (comments are not code)' {
        $owners = @(& $script:ltOwnersOf $script:ltAst $script:ltTokens 'LicenseType')
        $owners | Should -Be @('Get-AuditLogLicenceTypeCategory') -Because "the raw field is read in one place; it appears in code in: $($owners -join ', ')"
    }
    It 'calls the normaliser once, from Get-AuditLogObservation, and names it in no other function but its own' {
        $calls = @($script:ltAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogLicenceTypeCategory' }, $true))
        $calls.Count | Should -Be 1 -Because 'one call site'
        (& $script:ltOwner $script:ltAst $calls[0].Extent.StartOffset) | Should -BeExactly 'Get-AuditLogObservation'
        $namers = @(& $script:ltOwnersOf $script:ltAst $script:ltTokens 'Get-AuditLogLicenceTypeCategory')
        $namers | Should -Be @('Get-AuditLogLicenceTypeCategory', 'Get-AuditLogObservation') -Because "no other function names it, however it is called; found in: $($namers -join ', ')"
        (Get-Module AuditLogCollection).ExportedCommands.ContainsKey('Get-AuditLogLicenceTypeCategory') | Should -BeFalse -Because 'the normaliser is private'
    }
    It 'hands the observation builder''s result to nothing but the tuple: the licence category is assigned once and read once, in the returned array' {
        $builder = $script:ltAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Get-AuditLogObservation' }, $true)
        ($null -ne $builder) | Should -BeTrue
        $uses = @($builder.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -eq 'licenceCategory' }, $true))
        $uses.Count | Should -Be 3 -Because 'declared blank, assigned the normaliser''s answer for a copilot record, and put into the returned tuple; a fourth use would be a decision'
        $returns = @($builder.FindAll({ param($node) $node -is [System.Management.Automation.Language.ReturnStatementAst] }, $true))
        $returns.Count | Should -Be 1
        @($returns[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -eq 'licenceCategory' }, $true)).Count | Should -Be 1
    }
    It 'finds neither the raw field nor the normaliser in any other production PowerShell file: classification, aggregation, the stamper and every scenario are blind to it' {
        $root = $script:auditLogRepoRoot
        $files = @(Get-ProductionPowerShellFile -Root $root | Where-Object { $_ -ne 'modules/AuditLogCollection.psm1' })
        $files.Count | Should -BeGreaterThan 50 -Because 'a scan over a few files proves little'
        $found = [System.Collections.Generic.List[string]]::new()
        foreach ($relative in $files) {
            $fileTokens = $null; $fileErrors = $null
            [void][System.Management.Automation.Language.Parser]::ParseFile((Join-Path $root $relative), [ref]$fileTokens, [ref]$fileErrors)
            foreach ($token in @($fileTokens)) {
                if ($token.Kind -ne [System.Management.Automation.Language.TokenKind]::Comment -and $token.Text -match 'LicenseType|Get-AuditLogLicenceTypeCategory') { $found.Add("${relative}:$($token.Extent.StartLineNumber)") }
            }
        }
        @($found) | Should -BeNullOrEmpty -Because "no other production file reads the licence type; found at: $($found -join ', ')"
    }
    It 'control: the scan can fail: a read of the field in another function, in a string, in a member name and in a here-string is found with its function, and a comment is not' {
        $planted = @'
function Elsewhere { $x = $record['LicenseType'] }
function Member { $record.LicenseType }
function Quoted { 'the LicenseType field' }
function Heredoc { @"
LicenseType
"@ }
# LicenseType in a comment
function Get-AuditLogLicenceTypeCategory { $record['LicenseType'] }
'@
        $plantedTokens = $null; $plantedErrors = $null
        $plantedAst = [System.Management.Automation.Language.Parser]::ParseInput($planted, [ref]$plantedTokens, [ref]$plantedErrors)
        @($plantedErrors).Count | Should -Be 0 -Because 'a control source that does not parse proves nothing'
        $owners = @(& $script:ltOwnersOf $plantedAst $plantedTokens 'LicenseType')
        $owners | Should -Be @('Elsewhere', 'Get-AuditLogLicenceTypeCategory', 'Heredoc', 'Member', 'Quoted') -Because 'every code occurrence is attributed to its function and the comment line is not one'
    }
}

Describe 'The module''s Graph surface is a POST of audit-log searches and GETs of one search and its records (Task 11 pin)' {
    BeforeAll {
        $tokens = $null
        $parseErrors = $null
        $script:graphAst = [System.Management.Automation.Language.Parser]::ParseFile($script:auditLogModulePath, [ref]$tokens, [ref]$parseErrors)
        $script:graphCalls = {
            param($Name)
            @($script:graphAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq $Name }, $true))
        }
        $script:argumentOf = {
            param($Call, [string]$Name)
            $elements = $Call.CommandElements
            for ($i = 0; $i -lt $elements.Count; $i++) {
                if ($elements[$i] -isnot [System.Management.Automation.Language.CommandParameterAst] -or $elements[$i].ParameterName -ne $Name) { continue }
                if ($null -ne $elements[$i].Argument) { return $elements[$i].Argument }
                if (($i + 1) -lt $elements.Count) { return $elements[$i + 1] }
            }
            return $null
        }
        $script:functionOf = {
            param($Node)
            while ($null -ne $Node -and $Node -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $Node = $Node.Parent }
            if ($null -eq $Node) { return '' }
            return $Node.Name
        }
    }

    It 'asks the request wrapper for a literal GET or POST and nothing else: a PATCH, PUT or DELETE cannot be sent' {
        $calls = @(& $script:graphCalls 'Invoke-AuditLogRequest')
        $calls.Count | Should -Be 3 -Because 'one submission, one read of a search by the drain and the one read of a search that does not exist by the probe''s error-handling check; a fourth call site is a new kind of request'
        $methods = @($calls | ForEach-Object {
            $argument = & $script:argumentOf $_ 'Method'
            ($argument -is [System.Management.Automation.Language.StringConstantExpressionAst]) | Should -BeTrue -Because 'the method is a literal, so no variable can carry a write verb in'
            $argument.Value
        })
        @($methods | Sort-Object) | Should -Be @('GET', 'GET', 'POST')
        (Get-Content -LiteralPath $script:auditLogModulePath -Raw) | Should -Not -MatchExactly '\b(PATCH|PUT|DELETE)\b' -Because 'the module names no write verb anywhere'
    }

    It 'sends its one POST to the audit-log searches collection, from the submission function only' {
        $post = @(& $script:graphCalls 'Invoke-AuditLogRequest' | Where-Object { (& $script:argumentOf $_ 'Method').Value -eq 'POST' })
        $post.Count | Should -Be 1
        (& $script:functionOf $post[0]) | Should -Be 'Submit-AuditLogSlice'
        (& $script:argumentOf $post[0] 'Uri').Extent.Text | Should -Be '$script:AuditLogQueriesUri'
        InModuleScope AuditLogCollection { $script:AuditLogQueriesUri } | Should -Be 'https://graph.microsoft.com/v1.0/security/auditLog/queries'
    }

    It 'sends its GETs from the drain''s request function and from the error-handling check, and reaches Graph through one call site of the retry helper' {
        $get = @(& $script:graphCalls 'Invoke-AuditLogRequest' | Where-Object { (& $script:argumentOf $_ 'Method').Value -eq 'GET' })
        $get.Count | Should -Be 2
        @($get | ForEach-Object { & $script:functionOf $_ } | Sort-Object) | Should -Be @('Invoke-AuditLogDrainRequest', 'Test-AuditLogErrorHandling')
        $helper = @(& $script:graphCalls 'Invoke-GraphWithRetry')
        $helper.Count | Should -Be 1
        (& $script:functionOf $helper[0]) | Should -Be 'Invoke-AuditLogGraphAttempt'
        (& $script:argumentOf $helper[0] 'Method').Extent.Text | Should -Be '$Method' -Because 'the helper is handed the wrapper''s method, which the literal call sites above bound to GET and POST'
    }

    It 'builds the error-handling check''s URI from the searches collection and a fresh GUID, and sends it as a literal GET through the wrapper with its own deadline and its counting sleep' {
        $check = @(& $script:graphCalls 'Invoke-AuditLogRequest' | Where-Object { (& $script:functionOf $_) -eq 'Test-AuditLogErrorHandling' })
        $check.Count | Should -Be 1
        (& $script:argumentOf $check[0] 'Method').Value | Should -BeExactly 'GET'
        (& $script:argumentOf $check[0] 'Uri').Extent.Text | Should -BeExactly '$uri'
        (& $script:argumentOf $check[0] 'Deadline').Extent.Text | Should -BeExactly '$deadline'
        (& $script:argumentOf $check[0] 'Sleep').Extent.Text | Should -BeExactly '$countingSleep'
        $function = $script:graphAst.Find({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Test-AuditLogErrorHandling' }, $true)
        ($null -ne $function) | Should -BeTrue
        $queryUri = @($function.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogQueryUri' }, $true))
        $queryUri.Count | Should -Be 1 -Because 'the URI is composed by the one function that escapes an id and appends it to the collection'
        $function.Extent.Text | Should -Match '\[guid\]::NewGuid\(\)' -Because 'a search that cannot exist: a GUID made for this call'
    }
}

Describe 'tools/Invoke-AuditLogProbe.ps1' {
    BeforeAll {
        $script:probePath = Join-Path $PSScriptRoot '..\tools\Invoke-AuditLogProbe.ps1'
        $script:orchestratorPath = Join-Path $PSScriptRoot '..\Invoke-M365LOA.ps1'
        $script:probeRepoRoot = [System.IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
        # The script the Connect-LOA check below runs in a CHILD process: the repository's real Helpers and Connection modules, with every cmdlet
        # Connect-LOA reaches for (the Graph and Exchange connections, the module lookups, the Graph request, the installers) replaced by a global
        # function that only records its name. Connect-LOA is then called with the table the tool built; what the stubs recorded is printed.
        $script:connectChildScript = @'
param([string]$Root, [string]$TableFile, [string]$ConfigRoot)
$ErrorActionPreference = 'Stop'
Import-Module (Join-Path $Root 'modules\Helpers.psm1') -Force -DisableNameChecking
Import-Module (Join-Path $Root 'modules\Connection.psm1') -Force -DisableNameChecking
$global:ProbeCalls = [System.Collections.Generic.List[string]]::new()
function global:Get-Module { param([switch]$ListAvailable, [string]$Name) [pscustomobject]@{ Name = $Name; Version = [version]'3.7.2'; Path = ('C:\stub\' + $Name) } }
function global:Import-Module { }
function global:Connect-MgGraph { $global:ProbeCalls.Add('Connect-MgGraph') }
function global:Get-MgContext { [pscustomobject]@{ TenantId = 'stub-tenant' } }
function global:Get-MgOrganization { [pscustomobject]@{ DisplayName = 'Stub Org'; VerifiedDomains = @([pscustomobject]@{ IsInitial = $true; Name = 'stub.example' }) } }
function global:Connect-ExchangeOnline { $global:ProbeCalls.Add('Connect-ExchangeOnline') }
function global:Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ContentType) $global:ProbeCalls.Add("Invoke-MgGraphRequest $Method"); if ($Method -eq 'GET') { @{ displayConcealedNames = $true } } }
function global:Install-Module { $global:ProbeCalls.Add('Install-Module') }
function global:Import-PfxCertificate { $global:ProbeCalls.Add('Import-PfxCertificate') }
function global:Read-Host { $global:ProbeCalls.Add('Read-Host') }
function global:Start-Sleep { }
$table = Get-Content -LiteralPath $TableFile -Raw | ConvertFrom-Json -AsHashtable
$table['ScriptRoot'] = $ConfigRoot
$null = Connect-LOA -Params $table -Confirm:$false 6>$null 3>$null
$global:ProbeCalls | ForEach-Object { $_ }
'@
        $script:parseErrors = $null; $script:probeTokens = $null
        $script:probeAst = [System.Management.Automation.Language.Parser]::ParseFile($script:probePath, [ref]$script:probeTokens, [ref]$script:parseErrors)
        $script:probeSource = Get-Content -LiteralPath $script:probePath -Raw

        # The doubles record into GLOBAL variables on purpose. They run while the probe script is on the call stack, and then `$script:` in a
        # double means the PROBE's script scope, not this file's (measured on Pester 5.7.1, pwsh 7.6.4: `$script:calls` read in a double fails
        # with "The variable '$script:calls' cannot be retrieved because it has not been set" under the script's strict mode). For the same reason
        # a double builds nothing with a helper that reads `$script:now` (New-Handle): the handle is built here, before the script runs.
        $script:probeDoubles = @{
            Connect   = {
                param($Params)
                $global:LoaAuditProbeCalls.Add(@('connect', $Params.ScriptRoot)); $global:LoaAuditProbeParams = $Params
                if ($global:LoaAuditProbeChatty) { Write-Host 'Tenant: tenant-ZZ  App: app-ZZ'; Write-Warning 'Could not connect to Exchange Online: tenant-ZZ'; Write-Error 'Get-MgOrganization failed for tenant-ZZ' -ErrorAction Continue }
                if ($global:LoaAuditProbeThrowAt -eq 'connect') { throw 'connect failure for tenant-ZZ leak-ZZ@x' }
                @{ ExoConnected = $global:LoaAuditProbeExo; ExoAvailable = $true; ImportExcelAvailable = $false; PrivacyChanged = $false; TenantDisplayName = 'tenant-ZZ'; ClientId = 'client-ZZ'; TenantId = 'tenantid-ZZ'; CertificateThumbprint = 'thumb-ZZ' }
            }
            Preflight = {
                param($ExoConnected, $Warn)
                $global:LoaAuditProbeCalls.Add(@('preflight', $ExoConnected)); $global:LoaAuditProbeWarnRefs.Add($Warn)
                if ($global:LoaAuditProbeThrowAt -eq 'preflight') { throw 'preflight failure for tenant-ZZ' }
                $global:LoaAuditProbeIngestion
            }
            ErrorCheck = {
                $global:LoaAuditProbeCalls.Add(@('errorcheck'))
                if ($global:LoaAuditProbeThrowAt -eq 'errorcheck') { throw 'errorcheck failure for tenant-ZZ leak-ZZ@x' }
                if ($global:LoaAuditProbeCheckLeaks) { Write-Error 'leaked-record-marker' -ErrorAction Continue }
                $global:LoaAuditProbeCheck
            }
            Submit    = {
                param($Period, $Now, $Ingestion, $Warn)
                $global:LoaAuditProbeCalls.Add(@('submit', $Period, $Ingestion)); $global:LoaAuditProbeWarnRefs.Add($Warn); $global:LoaAuditProbeSubmitNow = $Now
                if ($global:LoaAuditProbeThrowAt -eq 'submit') { throw 'submit failure for tenant-ZZ' }
                $Warn.Add('Audit log - a fixed warning text from the submission.')
                $global:LoaAuditProbeHandle
            }
            Drain     = {
                param($Handle, $Wait, $Warn, $Observe)
                $global:LoaAuditProbeCalls.Add(@('drain', $Wait, @($Handle.Slices).Count)); $global:LoaAuditProbeWarnRefs.Add($Warn); $global:LoaAuditProbeObserveBlock = $Observe
                if ($global:LoaAuditProbeDrainSleepMs -gt 0) { Start-Sleep -Milliseconds $global:LoaAuditProbeDrainSleepMs }
                if ($global:LoaAuditProbeThrowAt -eq 'drain') { throw 'drain failure for tenant-ZZ leak-ZZ@x' }
                foreach ($tuple in $global:LoaAuditProbeObservations) { & $Observe @tuple }
                $global:LoaAuditProbeResult
            }
            Disconnect = {
                $global:LoaAuditProbeCalls.Add(@('disconnect'))
                if ($global:LoaAuditProbeChattyDisconnect) {
                    # What Disconnect-MgGraph can write: the ended context names the tenant and the application. One item to every stream.
                    'ended context for tenant-ZZ and app-ZZ'; Write-Host 'Disconnected tenant-ZZ'; Write-Warning 'ZZ warning'; Write-Verbose 'ZZ verbose' -Verbose; Write-Error 'ZZ error' -ErrorAction Continue
                    $global:LoaAuditProbeDisconnectWrote = $true
                }
                if ($global:LoaAuditProbeDisconnectThrows) { throw 'disconnect failure for tenant-ZZ leak-ZZ@x' }
            }
        }
        # Everything a double reads or writes, back to its starting state. The handle and the result are built here, in this file's scope.
        function script:Reset-ProbeDoubles {
            $global:LoaAuditProbeCalls = [System.Collections.Generic.List[object]]::new()
            $global:LoaAuditProbeWarnRefs = [System.Collections.Generic.List[object]]::new()
            $global:LoaAuditProbeParams = $null; $global:LoaAuditProbeSubmitNow = $null; $global:LoaAuditProbeObserveBlock = $null
            $global:LoaAuditProbeChatty = $false; $global:LoaAuditProbeThrowAt = ''; $global:LoaAuditProbeExo = $true; $global:LoaAuditProbeIngestion = $true
            $global:LoaAuditProbeChattyDisconnect = $false; $global:LoaAuditProbeDisconnectThrows = $false; $global:LoaAuditProbeDisconnectWrote = $false; $global:LoaAuditProbeDrainSleepMs = 0
            $global:LoaAuditProbeCheck = @{ Status = 404; Ok = $false; Waits = 0; HiddenRecords = 1; Verdict = 'not-found' }; $global:LoaAuditProbeCheckLeaks = $false
            $handle = New-Handle @('copilot') 1; $handle.IngestionEnabled = $true
            $global:LoaAuditProbeHandle = $handle
            $result = Get-AuditLogDefaultResult
            $result.AuditLogProfile = @{ 'leak-ZZ@x' = @{ CopilotInteractions = 1 } }; $result.Families.copilot.RecordCount = 1; $result.Families.copilot.ReturnedCount = 1; $result.Families.powerapps.ReturnedCount = 1
            $global:LoaAuditProbeResult = $result
            $global:LoaAuditProbeObservations = @(
                , @('copilot', 'CopilotInteraction', 'Teams', $true, 'microsoftCopilot', 'auditData', 'Copilot.MicrosoftCopilot.BizChat', 'Premium', 'eligible human actor')
                , @('powerapps', 'AppLaunched', '', $false, '', '', '', '', 'eligible human actor')
            )
        }
        # Runs the tool in this process with the five doubles and the given arguments. Returns the streams (every record, in order), the text
        # they render to and the exit code the tool set ($null when it ended without an exit statement).
        function script:Invoke-ProbeTool {
            param([hashtable]$Arguments = @{})
            $global:LASTEXITCODE = $null
            $doubles = $script:probeDoubles
            $streams = @(& $script:probePath @Arguments @doubles *>&1)
            @{ Streams = $streams; Text = ($streams | Out-String); ExitCode = $global:LASTEXITCODE }
        }
    }
    BeforeEach { Reset-ProbeDoubles }
    AfterAll {
        foreach ($name in 'LoaAuditProbeCalls', 'LoaAuditProbeWarnRefs', 'LoaAuditProbeParams', 'LoaAuditProbeSubmitNow', 'LoaAuditProbeObserveBlock', 'LoaAuditProbeChatty', 'LoaAuditProbeThrowAt', 'LoaAuditProbeExo', 'LoaAuditProbeIngestion', 'LoaAuditProbeHandle', 'LoaAuditProbeResult', 'LoaAuditProbeObservations', 'LoaAuditProbeChattyDisconnect', 'LoaAuditProbeDisconnectThrows', 'LoaAuditProbeDisconnectWrote', 'LoaAuditProbeDrainSleepMs', 'LoaAuditProbeCheck', 'LoaAuditProbeCheckLeaks', 'LoaDisconnectStubCalls') {
            Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue
        }
    }

    It 'parses without errors and requires PowerShell 7.7' { $script:parseErrors.Count | Should -Be 0; $text = Get-Content $script:probePath -Raw; $text | Should -Match '#Requires -PSEdition Core'; $text.Contains("if (`$PSVersionTable.PSVersion -lt [version]'7.7') {") | Should -BeTrue }
    It 'calls each injected boundary with the expected arguments, in order, and prints the summary and no payload value' {
        $out = (Invoke-ProbeTool @{ Days = 7; WaitMinutes = 1 }).Text
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect','preflight','errorcheck','submit','drain','disconnect')
        $calls = $global:LoaAuditProbeCalls
        $calls[1][1] | Should -BeTrue; $calls[3][1] | Should -Be 'D7'; $calls[3][2] | Should -BeTrue; $calls[4][1] | Should -Be 1; $calls[4][2] | Should -Be 1
        $out | Should -Match "(?m)^copilot operation 'CopilotInteraction': 1 record\(s\)" -Because 'the operation LINE, which only a summary of the observations prints (the fixed metadata line holds the word too)'
        $out | Should -Match "(?m)^copilot AppHost 'Teams', identity microsoftCopilot: 1 record\(s\)"
        $out | Should -Match "(?m)^powerapps operation 'AppLaunched': 1 record\(s\) \(unclassified"
        $out | Should -Not -Match 'ZZ'
    }
    It 'defaults its boundaries to the real functions once the modules are imported' {
        (Get-Content $script:probePath -Raw) | Should -Match '\[scriptblock\]\$Connect\s*=\s*\{[^}]*Connect-LOA'
        (Get-Content $script:probePath -Raw) | Should -Match '\[scriptblock\]\$Drain\s*=\s*\{[^}]*Complete-AuditLogQueries'
    }
    It 'defaults each of the six boundaries to exactly its real function, called with the arguments the script hands it' {
        $defaults = @{}
        foreach ($parameter in $script:probeAst.ParamBlock.Parameters) { if ($null -ne $parameter.DefaultValue) { $defaults[$parameter.Name.VariablePath.UserPath] = $parameter.DefaultValue.Extent.Text } }
        $defaults['Connect'] | Should -Match '^\{\s*param\(\$Params\)\s*Connect-LOA\s+-Params\s+\$Params\s*\}$'
        $defaults['Preflight'] | Should -Match '^\{\s*param\(\$ExoConnected,\s*\$Warn\)\s*Get-UnifiedAuditLogIngestionState\s+-ExoConnected\s+\$ExoConnected\s+-SkippedWarnings\s+\$Warn\s*\}$'
        $defaults['ErrorCheck'] | Should -Match '^\{\s*Test-AuditLogErrorHandling\s*\}$'
        $defaults['Submit'] | Should -Match '^\{\s*param\(\$Period,\s*\$Now,\s*\$Ingestion,\s*\$Warn\)\s*Start-AuditLogQueries\s+-ReportPeriod\s+\$Period\s+-Now\s+\$Now\s+-IngestionEnabled\s+\$Ingestion\s+-SkippedWarnings\s+\$Warn\s*\}$'
        $defaults['Drain'] | Should -Match '^\{\s*param\(\$Handle,\s*\$Wait,\s*\$Warn,\s*\$Observe\)\s*Complete-AuditLogQueries\s+-Handle\s+\$Handle\s+-WaitMinutes\s+\$Wait\s+-SkippedWarnings\s+\$Warn\s+-Observe\s+\$Observe\s*\}$'
        $defaults['Disconnect'] | Should -Match '^\{\s*if \(Get-Command Disconnect-MgGraph -ErrorAction SilentlyContinue\) \{ Disconnect-MgGraph -ErrorAction SilentlyContinue \*>\$null \}\s*if \(Get-Command Disconnect-ExchangeOnline -ErrorAction SilentlyContinue\) \{ Disconnect-ExchangeOnline -Confirm:\$false -ErrorAction SilentlyContinue \*>\$null \}\s*\}$' -Because 'each session is ended only when its command exists, with every stream of the call discarded, as the orchestrator does at the end of a run'
        foreach ($name in 'Connect', 'Preflight', 'ErrorCheck', 'Submit', 'Drain', 'Disconnect') {
            $parameter = $script:probeAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq $name }
            $parameter.StaticType.Name | Should -Be 'ScriptBlock' -Because "$name is an injectable boundary"
        }
    }
    It 'runs the connect step only through the injected scriptblock, never as a direct call of the real function' {
        $direct = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in @('Connect-LOA', 'Get-UnifiedAuditLogIngestionState', 'Test-AuditLogErrorHandling', 'Start-AuditLogQueries', 'Complete-AuditLogQueries', 'Disconnect-MgGraph', 'Disconnect-ExchangeOnline') }, $true))
        $direct.Count | Should -Be 7 -Because 'each real function is named once, inside the default of its own boundary (the sixth default names the two disconnect cmdlets)'
        foreach ($call in $direct) {
            $node = $call
            while ($null -ne $node -and $node -isnot [System.Management.Automation.Language.ParameterAst]) { $node = $node.Parent }
            ($node -is [System.Management.Automation.Language.ParameterAst]) | Should -BeTrue -Because "$($call.GetCommandName()) is called only from a parameter default"
        }
        $ran = Invoke-ProbeTool @{}
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect', 'preflight', 'errorcheck', 'submit', 'drain', 'disconnect') -Because 'a mutant that calls the real drain beside or instead of the injected one leaves no drain record'
    }

    It 'uses the defaults 7 days and 10 minutes, and passes the days as the collector''s own period token' {
        Invoke-ProbeTool @{} | Out-Null
        $global:LoaAuditProbeCalls[3][1] | Should -Be 'D7'
        $global:LoaAuditProbeCalls[4][1] | Should -Be 10
    }
    It 'accepts -Days <Days> and hands the submission the period D<Days>' -ForEach @(@{ Days = 7 }, @{ Days = 30 }, @{ Days = 90 }, @{ Days = 180 }) {
        Invoke-ProbeTool @{ Days = $Days } | Out-Null
        $global:LoaAuditProbeCalls[3][1] | Should -Be "D$Days"
    }
    It 'rejects -Days <Days> before any boundary is called' -ForEach @(@{ Days = 14 }, @{ Days = 0 }, @{ Days = 365 }, @{ Days = 1 }, @{ Days = -7 }) {
        { Invoke-ProbeTool @{ Days = $Days } } | Should -Throw -ExpectedMessage '*does not belong to the set*'
        $global:LoaAuditProbeCalls.Count | Should -Be 0 -Because 'a rejected parameter ends the run before it connects'
    }
    It 'accepts -WaitMinutes <Minutes> and hands it to the drain' -ForEach @(@{ Minutes = 1 }, @{ Minutes = 45 }, @{ Minutes = 180 }) {
        Invoke-ProbeTool @{ WaitMinutes = $Minutes } | Out-Null
        $global:LoaAuditProbeCalls[4][1] | Should -Be $Minutes
    }
    It 'rejects -WaitMinutes <Minutes> before any boundary is called' -ForEach @(@{ Minutes = 0 }, @{ Minutes = 181 }, @{ Minutes = -1 }) {
        { Invoke-ProbeTool @{ WaitMinutes = $Minutes } } | Should -Throw -ExpectedMessage '*Cannot validate argument*'
        $global:LoaAuditProbeCalls.Count | Should -Be 0
    }

    It 'connects with the full parameter table the orchestrator builds, and with KeepHashedUPNs $true so that no report privacy setting is ever read or changed' {
        Invoke-ProbeTool @{} | Out-Null
        $params = $global:LoaAuditProbeParams
        $params | Should -BeOfType ([hashtable])
        @($params.Keys | Sort-Object) | Should -Be @('AutoInstallModules', 'CertificatePassword', 'CertificatePath', 'CertificateThumbprint', 'ClientId', 'KeepHashedUPNs', 'NoExcel', 'ScriptRoot', 'SkipEXO', 'TenantId')
        $params['KeepHashedUPNs'] | Should -BeOfType ([bool]); $params['KeepHashedUPNs'] | Should -BeTrue -Because 'Connect-LOA lowers the tenant''s displayConcealedNames setting unless this is true'
        $params['NoExcel'] | Should -BeOfType ([bool]); $params['NoExcel'] | Should -BeTrue
        $params['AutoInstallModules'] | Should -BeOfType ([bool]); $params['AutoInstallModules'] | Should -BeFalse -Because 'the probe installs nothing'
        $params['SkipEXO'] | Should -BeOfType ([bool]); $params['SkipEXO'] | Should -BeFalse -Because 'the preflight needs Exchange Online'
        foreach ($name in 'ClientId', 'TenantId', 'CertificateThumbprint', 'CertificatePath', 'CertificatePassword') { $params[$name] | Should -BeNullOrEmpty -Because "$name is read from LOA-Connection.json by Connect-LOA, as in the orchestrator" }
        $params['ScriptRoot'] | Should -Be $script:probeRepoRoot -Because 'LOA-Connection.json sits next to the orchestrator, one level above tools'
        (Test-Path -LiteralPath (Join-Path $params['ScriptRoot'] 'Invoke-M365LOA.ps1')) | Should -BeTrue
    }
    It 'builds that table with the same keys as the orchestrator''s Connect-LOA call, so that a key Connect-LOA starts to require cannot be missed' {
        $orchestratorAst = [System.Management.Automation.Language.Parser]::ParseFile($script:orchestratorPath, [ref]$null, [ref]$null)
        $connectCall = @($orchestratorAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Connect-LOA' }, $true))
        $connectCall.Count | Should -Be 1
        $orchestratorTable = @($connectCall[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] }, $true))[0]
        $orchestratorKeys = @($orchestratorTable.KeyValuePairs | ForEach-Object { $_.Item1.Value } | Sort-Object)
        $orchestratorKeys.Count | Should -Be 10
        $tables = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] -and (@($node.KeyValuePairs | ForEach-Object { $_.Item1.Value }) -contains 'KeepHashedUPNs') }, $true))
        $tables.Count | Should -Be 1 -Because 'the tool builds the connection table once'
        @($tables[0].KeyValuePairs | ForEach-Object { $_.Item1.Value } | Sort-Object) | Should -Be $orchestratorKeys
    }
    It 'pins the safety values in the source: KeepHashedUPNs, NoExcel $true, AutoInstallModules and SkipEXO $false, the credentials $null' {
        $table = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] -and (@($node.KeyValuePairs | ForEach-Object { $_.Item1.Value }) -contains 'KeepHashedUPNs') }, $true))[0]
        $values = @{}
        foreach ($pair in $table.KeyValuePairs) { $values[[string]$pair.Item1.Value] = $pair.Item2.Extent.Text }
        $values['KeepHashedUPNs'] | Should -BeExactly '$true'
        $values['NoExcel'] | Should -BeExactly '$true'
        $values['AutoInstallModules'] | Should -BeExactly '$false'
        $values['SkipEXO'] | Should -BeExactly '$false'
        foreach ($name in 'ClientId', 'TenantId', 'CertificateThumbprint', 'CertificatePath', 'CertificatePassword') { $values[$name] | Should -BeExactly '$null' }
    }
    It 'sets no preference variable (a script started with -File shares the global scope with the audit''s module code) and stops on a module that fails to import' {
        $assignments = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $node.Left.VariablePath.UserPath -match '(?i)Preference$' }, $true))
        $assignments.Count | Should -Be 0 -Because 'a preference set at script level reaches Connect-LOA and the collector when the tool runs under -File, where the orchestrator leaves them at their defaults'
        $imports = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Import-Module' }, $true))
        $imports.Count | Should -BeGreaterThan 0
        foreach ($import in $imports) {
            $elements = @($import.CommandElements)
            $index = -1
            for ($i = 0; $i -lt $elements.Count; $i++) { if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$i].ParameterName -eq 'ErrorAction') { $index = $i } }
            $index | Should -BeGreaterThan 0 -Because 'every import states its error action'
            $elements[$index + 1].Extent.Text | Should -BeExactly 'Stop'
        }
    }
    It 'hands the real Connect-LOA a table under which it reads no report setting, changes nothing and installs nothing; the same run with KeepHashedUPNs $false does, so the check can fail' {
        Invoke-ProbeTool @{} | Out-Null
        $table = @{}
        foreach ($key in $global:LoaAuditProbeParams.Keys) { $table[$key] = $global:LoaAuditProbeParams[$key] }
        $childRoot = Join-Path $TestDrive 'connect-child'
        New-Item -ItemType Directory -Path $childRoot -Force | Out-Null
        # A made-up connection file in a made-up folder: nothing of the real package is read.
        Set-Content -LiteralPath (Join-Path $childRoot 'LOA-Connection.json') -Value '{ "ClientId": "00000000-0000-0000-0000-000000000000", "TenantId": "contoso.example", "CertificateThumbprint": "0000000000000000000000000000000000000000" }' -Encoding ascii
        $child = Join-Path $childRoot 'child.ps1'
        Set-Content -LiteralPath $child -Value $script:connectChildScript -Encoding ascii
        $runChild = {
            param([hashtable]$Table, [string]$Name)
            $tableFile = Join-Path $childRoot "$Name.json"
            ($Table | ConvertTo-Json -Compress) | Set-Content -LiteralPath $tableFile -Encoding ascii
            $outFile = Join-Path $childRoot "$Name.out.txt"; $errFile = Join-Path $childRoot "$Name.err.txt"
            $arguments = @('-NoProfile', '-NonInteractive', '-File', ('"' + $child + '"'), '-Root', ('"' + $script:probeRepoRoot + '"'), '-TableFile', ('"' + $tableFile + '"'), '-ConfigRoot', ('"' + $childRoot + '"'))
            $process = Start-Process -FilePath 'pwsh' -ArgumentList $arguments -PassThru -NoNewWindow -RedirectStandardOutput $outFile -RedirectStandardError $errFile
            if (-not $process.WaitForExit(120000)) { Stop-Process -Id $process.Id -Force; throw 'the child process timed out' }
            if ($process.ExitCode -ne 0) { throw ('the child process failed: ' + (Get-Content -LiteralPath $errFile -Raw)) }
            , @(Get-Content -LiteralPath $outFile | Where-Object { $_ })
        }
        $safe = & $runChild $table 'safe'
        $safe | Should -Contain 'Connect-MgGraph' -Because 'non-vacuity: the real Connect-LOA ran as far as its connections'
        $safe | Should -Contain 'Connect-ExchangeOnline'
        @($safe | Where-Object { $_ -like 'Invoke-MgGraphRequest*' -or $_ -like 'Install-Module*' -or $_ -like 'Import-PfxCertificate*' -or $_ -like 'Read-Host*' }) | Should -BeNullOrEmpty -Because 'no report-settings read, no PATCH, no install, no certificate import and no prompt'
        $table['KeepHashedUPNs'] = $false
        $control = & $runChild $table 'control'
        $control | Should -Contain 'Invoke-MgGraphRequest GET'
        $control | Should -Contain 'Invoke-MgGraphRequest PATCH' -Because 'control: without KeepHashedUPNs the same Connect-LOA lowers displayConcealedNames'
    }
    It 'can only write to the console: a closed list of commands, no file or network command, no redirection to anything but $null' {
        $allowed = @('Set-StrictMode', 'Split-Path', 'Join-Path', 'Import-Module', 'Import-LoaMemoryModule', 'Write-Host', 'Get-AuditLogProbeSummary', 'Connect-LOA', 'Get-UnifiedAuditLogIngestionState', 'Test-AuditLogErrorHandling', 'Start-AuditLogQueries', 'Complete-AuditLogQueries', 'Get-Command', 'Disconnect-MgGraph', 'Disconnect-ExchangeOnline')
        $names = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        $names.Count | Should -BeGreaterThan 8 -Because 'a closed list over no commands proves nothing'
        @($names | Where-Object { $allowed -notcontains $_ } | Sort-Object -Unique) | Should -BeNullOrEmpty -Because 'every other command is a new way for the probe to write or to call out'
        $dynamic = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $null -eq $node.GetCommandName() }, $true) | Where-Object { $_.InvocationOperator -ne [System.Management.Automation.Language.TokenKind]::Ampersand })
        $dynamic | Should -BeNullOrEmpty -Because 'a command named by a variable or an expression would escape the list; only the & calls of the six boundaries are allowed'
        $calledByAmpersand = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand }, $true) | ForEach-Object { $_.CommandElements[0].Extent.Text })
        @($calledByAmpersand | Sort-Object) | Should -Be @('$Connect', '$Disconnect', '$Drain', '$ErrorCheck', '$Preflight', '$Submit') -Because 'the only calls through a variable are the six boundaries'
        $redirections = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.FileRedirectionAst] }, $true))
        foreach ($redirection in $redirections) { $redirection.Location.Extent.Text | Should -BeExactly '$null' -Because 'a redirection may only discard' }
        $script:probeSource | Should -Not -Match '\b(Out-File|Set-Content|Add-Content|Export-|Tee-Object|New-Item|Remove-Item|Invoke-RestMethod|Invoke-WebRequest|Invoke-MgGraphRequest|Invoke-GraphWithRetry|Start-Process|Install-Module)\b'
    }
    It 'imports exactly Helpers, Connection, ExoCollection and AuditLogCollection from the modules folder' {
        $imports = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Import-Module' }, $true))
        $imports.Count | Should -BeGreaterThan 0
        $script:probeSource | Should -Match "'Helpers', 'Connection', 'ExoCollection', 'AuditLogCollection'"
        $script:probeSource | Should -Match "'modules'"
        # The memory provider is an alternative loader for the same fixed inventory,
        # available only to the explicitly registered host; it adds no file/network command.
        $memoryImports = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Import-LoaMemoryModule' }, $true))
        $memoryImports.Count | Should -Be 1
        $memoryImports[0].CommandElements.Count | Should -Be 2
        $memoryImports[0].CommandElements[1].Extent.Text | Should -BeExactly '"modules/$moduleName.psm1"'
        $guard = $memoryImports[0].Parent
        while ($guard -and $guard -isnot [System.Management.Automation.Language.IfStatementAst]) { $guard = $guard.Parent }
        $guard | Should -Not -BeNullOrEmpty
        $guard.Clauses.Count | Should -Be 1
        $guard.Clauses[0].Item1.Extent.Text | Should -BeExactly '$env:LOA_RUNTIME_HOST -eq ''MemoryV1'''
        $guard.ElseClause.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Import-Module' }, $true).Count | Should -Be 1
        $loop = $guard.Parent
        while ($loop -and $loop -isnot [System.Management.Automation.Language.ForEachStatementAst]) { $loop = $loop.Parent }
        $loop | Should -Not -BeNullOrEmpty
        $loop.Variable.VariablePath.UserPath | Should -BeExactly 'moduleName'
        $loop.Condition.Extent.Text | Should -BeExactly "'Helpers', 'Connection', 'ExoCollection', 'AuditLogCollection'"
    }

    It 'prints with Write-Host only: every stream record is an information record, and a tenant-naming console line or warning from the connect step is dropped' {
        $global:LoaAuditProbeChatty = $true
        $ran = Invoke-ProbeTool @{}
        $ran.Streams.Count | Should -BeGreaterThan 20
        foreach ($record in $ran.Streams) { $record | Should -BeOfType ([System.Management.Automation.InformationRecord]) -Because 'no pipeline object, warning, error, verbose or debug record' }
        $ran.Text | Should -Not -Match 'ZZ|Tenant:|App:|Could not connect' -Because 'what the connect step prints or warns is not shown'
        $ran.Text | Should -Match 'Audit log probe summary'
        $ran.ExitCode | Should -BeNullOrEmpty
    }
    It 'prints its own progress lines, the summary the module builds from the handle, the result and the observations, and the elapsed time' {
        $global:LoaAuditProbeThrowAt = ''
        $global:LoaAuditProbeHandle.SkipReason = ''
        $ran = Invoke-ProbeTool @{ WaitMinutes = 3 }
        $lines = @($ran.Streams | ForEach-Object { "$_" })
        $lines | Should -Contain 'Audit log probe: connecting to Microsoft Graph and Exchange Online (the connection''s own output is not shown).'
        $lines | Should -Contain 'Audit log probe: connected; Exchange Online is connected.'
        $lines | Should -Contain 'Audit log probe: submitting the searches and reading them back (no new request starts after 3 minute(s); a request already running can end later).'
        $lines | Should -Contain 'Audit log probe: error-handling check: the read of a search that does not exist was answered not found, as expected, with no retry (status 404, 0 wait(s), 1 SDK error record(s) kept off the console).'
        $observations = [System.Collections.Generic.List[object]]::new(); foreach ($tuple in $global:LoaAuditProbeObservations) { $observations.Add($tuple) }
        $warnings = [string[]]@('Audit log - a fixed warning text from the submission.')
        $expected = @(InModuleScope AuditLogCollection -Parameters @{ handle = $global:LoaAuditProbeHandle; result = $global:LoaAuditProbeResult; observations = $observations; warnings = $warnings } {
            param($handle, $result, $observations, $warnings)
            Get-AuditLogProbeSummary -IngestionEnabled $true -Handle $handle -Result $result -Observations $observations -Elapsed ([timespan]::Zero) -Warnings $warnings
        })
        $printed = @($lines | Where-Object { $_ -notlike 'Audit log probe: *' })
        @($printed | Where-Object { $_ -notlike 'Elapsed (submitting and reading): *' }) | Should -Be @($expected | Where-Object { $_ -notlike 'Elapsed (submitting and reading): *' })
        @($printed | Where-Object { $_ -like 'Elapsed (submitting and reading): *' }).Count | Should -Be 1
    }
    It 'hands the same warnings list to the preflight, the submission and the drain, and a line the submission adds is printed verbatim' {
        $ran = Invoke-ProbeTool @{}
        $global:LoaAuditProbeWarnRefs.Count | Should -Be 3
        ($global:LoaAuditProbeWarnRefs[0] -is [System.Collections.Generic.List[string]]) | Should -BeTrue -Because 'a list, which a pipeline would unroll: it is not piped here'
        [object]::ReferenceEquals($global:LoaAuditProbeWarnRefs[0], $global:LoaAuditProbeWarnRefs[1]) | Should -BeTrue
        [object]::ReferenceEquals($global:LoaAuditProbeWarnRefs[1], $global:LoaAuditProbeWarnRefs[2]) | Should -BeTrue
        $ran.Text | Should -Match '(?m)^\s*Warnings from the run: 1\s*$'
        $ran.Text.Contains('  Audit log - a fixed warning text from the submission.') | Should -BeTrue
    }
    It 'gives the drain an observer that collects the nine-value tuples, and the submission a UTC now' {
        Invoke-ProbeTool @{} | Out-Null
        $global:LoaAuditProbeObserveBlock | Should -BeOfType ([scriptblock])
        $global:LoaAuditProbeSubmitNow | Should -BeOfType ([datetime])
        ([datetime]$global:LoaAuditProbeSubmitNow).Kind | Should -Be ([DateTimeKind]::Utc)
        [math]::Abs(([datetime]::UtcNow - [datetime]$global:LoaAuditProbeSubmitNow).TotalSeconds) | Should -BeLessThan 120
    }
    It 'names the nine observation values in its observer, in the order the collector hands them over, and stores them as one nine-value tuple in that order (ID-5)' {
        $assignments = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$observe' }, $true))
        $assignments.Count | Should -Be 1 -Because 'the observer is made once'
        $block = $assignments[0].Right.Expression.ScriptBlock
        $names = @('Family', 'Operation', 'AppHost', 'HasMessages', 'IdentityFamily', 'IdentitySource', 'IdentityForm', 'LicenceCategory', 'ActorCategory')
        @($block.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath }) | Should -Be $names -Because 'an observer that names fewer parameters drops the values the diagnostic lines are made of'
        $arrays = @($block.FindAll({ param($node) $node -is [System.Management.Automation.Language.ArrayExpressionAst] }, $true))
        $arrays.Count | Should -Be 1
        @($arrays[0].SubExpression.Statements[0].PipelineElements[0].Expression.Elements | ForEach-Object { $_.VariablePath.UserPath }) | Should -Be $names -Because 'and stores them in the order the summary reads them'
    }
    It 'carries the identity form, the licence-type category and the actor category from the collector to the printed summary' {
        $global:LoaAuditProbeObservations = @(
            , @('copilot', 'CopilotInteraction', 'Word', $true, 'microsoftCopilot', 'auditData', 'Copilot.M365Copilot.Apps', 'Starter', 'eligible human actor')
            , @('copilot', 'BotCreate', '', $false, 'absent', '', '', 'missing', 'missing or unresolved actor')
        )
        $ran = Invoke-ProbeTool @{}
        $lines = @($ran.Streams | ForEach-Object { "$_" })
        $lines | Should -Contain "copilot identity form 'Copilot.M365Copilot.Apps', identity microsoftCopilot: 1 record(s)"
        $lines | Should -Contain "copilot licence type Starter, identity form 'Copilot.M365Copilot.Apps': 1 record(s)"
        $lines | Should -Contain "copilot operation 'CopilotInteraction', actor eligible human actor: 1 record(s)"
        $lines | Should -Contain "copilot operation 'BotCreate', actor missing or unresolved actor: 1 record(s)"
        $ran.ExitCode | Should -BeNullOrEmpty
    }
    It 'passes the preflight''s answer to the submission as it is: <Answer> reads as <Seen>' -ForEach @(
        @{ Answer = $true; Seen = $true }, @{ Answer = $false; Seen = $false }, @{ Answer = $null; Seen = $null }, @{ Answer = 'True'; Seen = $null }
    ) {
        $global:LoaAuditProbeIngestion = $Answer
        $ran = Invoke-ProbeTool @{}
        $global:LoaAuditProbeCalls[3][2] | Should -Be $Seen
        if ($null -eq $Seen) { $ran.Text | Should -Match 'Unified audit log ingestion \(preflight\): unread' } else { $ran.Text | Should -Match ('Unified audit log ingestion \(preflight\): ' + $(if ($Seen) { 'on' } else { 'off' })) }
    }
    It 'tells the preflight that Exchange Online is not connected when the connection says so' {
        $global:LoaAuditProbeExo = $false
        $ran = Invoke-ProbeTool @{}
        $global:LoaAuditProbeCalls[1][1] | Should -BeFalse
        $ran.Text | Should -Match 'Exchange Online is not connected'
    }
    It 'writes no file: the working folder, the repository root and the folders the tool reads from hold the same files after a run' {
        $folder = Join-Path $TestDrive 'probe-cwd'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        # A listing of a folder: the name of each entry and, for a file, its size and last write time. The repository root and its tools and modules
        # folders are listed one level deep (the root holds other folders whose files other work may touch). The system temp folder is NOT listed:
        # every other process writes there, so a listing could fail for a file this run did not write. The closed lists of the next test are the
        # check that holds for every place, the temp folder included: the tool names no command and no .NET type or member that could write a file.
        $list = {
            param([string]$Path, [bool]$Recurse)
            $items = @(Get-ChildItem -LiteralPath $Path -Force -Recurse:$Recurse)
            (@($items | ForEach-Object { if ($_.PSIsContainer) { 'D:' + $_.FullName } else { 'F:' + $_.FullName + ':' + $_.Length + ':' + $_.LastWriteTimeUtc.Ticks } } | Sort-Object) -join "`n")
        }
        $watched = @(
            @{ Path = $folder; Recurse = $true }, @{ Path = $script:probeRepoRoot; Recurse = $false },
            @{ Path = (Join-Path $script:probeRepoRoot 'tools'); Recurse = $false }, @{ Path = (Join-Path $script:probeRepoRoot 'modules'); Recurse = $false }
        )
        $before = @($watched | ForEach-Object { & $list $_.Path $_.Recurse })
        Push-Location -LiteralPath $folder
        try { Invoke-ProbeTool @{} | Out-Null } finally { Pop-Location }
        $before[0] | Should -BeExactly '' -Because 'non-vacuity: the working folder started empty'
        $before[1].Length | Should -BeGreaterThan 100 -Because 'non-vacuity: the repository root listing holds its files'
        for ($i = 0; $i -lt $watched.Count; $i++) { (& $list $watched[$i].Path $watched[$i].Recurse) | Should -BeExactly $before[$i] -Because "nothing was created, changed or removed in $($watched[$i].Path)" }
    }
    It 'names no .NET type and calls no .NET member beyond a short closed list, none of which reaches the file system (a closed list of commands does not see [System.IO.File]::WriteAllText)' {
        $typeNodes = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.TypeExpressionAst] -or $node -is [System.Management.Automation.Language.TypeConstraintAst] }, $true))
        $typeNames = @($typeNodes | ForEach-Object { $_.TypeName.FullName } | Sort-Object -Unique)
        # version: the PowerShell 7.7 check's [version]'7.7', a value that reaches nothing.
        $allowedTypes = @('bool', 'datetime', 'int', 'scriptblock', 'System.Collections.Generic.List[object]', 'System.Collections.Generic.List[string]', 'System.Collections.IDictionary', 'System.Diagnostics.Stopwatch', 'version')
        $typeNames.Count | Should -BeGreaterThan 5 -Because 'a closed list over no types proves nothing'
        @($typeNames | Where-Object { $allowedTypes -notcontains $_ }) | Should -BeNullOrEmpty -Because 'every other type is a new way to reach the file system, the network or a process'
        @($typeNames | Where-Object { $_ -match '^(System\.)?IO\.' }) | Should -BeNullOrEmpty -Because 'no System.IO type at all: File, Directory, StreamWriter and FileStream write, and Path is out too (GetTempFileName creates a file); the tool joins and splits paths with Join-Path and Split-Path'
        $attributeNames = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AttributeAst] }, $true) | ForEach-Object { $_.TypeName.FullName } | Sort-Object -Unique)
        @($attributeNames | Where-Object { @('CmdletBinding', 'ValidateSet', 'ValidateRange') -notcontains $_ }) | Should -BeNullOrEmpty
        $memberCalls = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] }, $true))
        $memberNames = @($memberCalls | ForEach-Object { $_.Member.Extent.Text } | Sort-Object -Unique)
        $allowedMembers = @('Add', 'GetType', 'new', 'StartNew', 'Stop', 'ToArray')
        $memberNames.Count | Should -BeGreaterThan 3 -Because 'a closed list over no calls proves nothing'
        @($memberNames | Where-Object { $allowedMembers -notcontains $_ }) | Should -BeNullOrEmpty -Because 'WriteAllText, InvokeScript, Start and every other member call is a new way to write or to call out'
    }

    It 'discards the error, warning and information streams of the connect step, and only those (what Connect-LOA prints and warns names the tenant and the app)' {
        $connectCalls = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and $node.CommandElements[0].Extent.Text -eq '$Connect' }, $true))
        $connectCalls.Count | Should -Be 1
        @($connectCalls[0].Redirections | ForEach-Object { "$($_.FromStream)" } | Sort-Object) | Should -Be @('Error', 'Information', 'Warning') -Because 'a non-terminating error from the organization read carries its message, which can name the tenant; the output stream stays, it is the connection state'
        foreach ($redirection in $connectCalls[0].Redirections) { $redirection.Location.Extent.Text | Should -BeExactly '$null' }
    }

    It 'prints the time the submission and the reading took: a reading of about a second shows as at least one second' {
        $global:LoaAuditProbeDrainSleepMs = 1200
        $ran = Invoke-ProbeTool @{}
        $line = @($ran.Streams | ForEach-Object { "$_" } | Where-Object { $_ -like 'Elapsed (submitting and reading): *' })
        $line.Count | Should -Be 1
        $found = [regex]::Match($line[0], '^Elapsed \(submitting and reading\): (\d+):(\d{2}):(\d{2})$')
        $found.Success | Should -BeTrue -Because "the line reads: $($line[0])"
        $seconds = 3600 * [int]$found.Groups[1].Value + 60 * [int]$found.Groups[2].Value + [int]$found.Groups[3].Value
        $seconds | Should -BeGreaterOrEqual 1 -Because 'the drain took about 1.2 seconds, so the printed time comes from the timer and is not a fixed value'
        $seconds | Should -BeLessThan 120 -Because 'and it is the time of the submission and the reading, not of something much longer'
    }
    It 'starts its timer after the preflight and before the submission, stops it after the drain, and hands the summary the timer''s own elapsed time' {
        $boundary = {
            param([string]$Name)
            $found = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and $node.CommandElements[0].Extent.Text -eq $Name }, $true))
            $found.Count | Should -Be 1 -Because "$Name is called once"
            $found[0]
        }
        $preflight = & $boundary '$Preflight'; $errorCheck = & $boundary '$ErrorCheck'; $submit = & $boundary '$Submit'; $drain = & $boundary '$Drain'
        $member = {
            param([string]$Name)
            $found = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and $node.Member.Extent.Text -eq $Name }, $true))
            $found.Count | Should -Be 1 -Because "$Name is called once"
            $found[0]
        }
        $start = & $member 'StartNew'; $stop = & $member 'Stop'
        $start.Extent.StartOffset | Should -BeGreaterThan $preflight.Extent.EndOffset -Because 'the connection and the preflight are not part of the time the label says is counted'
        $start.Extent.StartOffset | Should -BeGreaterThan $errorCheck.Extent.EndOffset -Because 'nor is the error-handling check'
        $start.Extent.EndOffset | Should -BeLessThan $submit.Extent.StartOffset -Because 'the submission is'
        $stop.Extent.StartOffset | Should -BeGreaterThan $drain.Extent.EndOffset -Because 'and so is the reading'
        $summary = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-AuditLogProbeSummary' }, $true))
        $summary.Count | Should -Be 1
        $elements = @($summary[0].CommandElements)
        $index = -1
        for ($i = 0; $i -lt $elements.Count; $i++) { if ($elements[$i] -is [System.Management.Automation.Language.CommandParameterAst] -and $elements[$i].ParameterName -eq 'Elapsed') { $index = $i } }
        $index | Should -BeGreaterThan 0
        $elements[$index + 1].Extent.Text | Should -BeExactly '$timer.Elapsed'
    }

    It 'ends the Graph and Exchange Online sessions last: after a run that finished and after a step that failed (<Name>)' -ForEach @(
        @{ Name = 'finished'; Step = '' }, @{ Name = 'connect failed'; Step = 'connect' }, @{ Name = 'preflight failed'; Step = 'preflight' }, @{ Name = 'submit failed'; Step = 'submit' }, @{ Name = 'drain failed'; Step = 'drain' }
    ) {
        $global:LoaAuditProbeThrowAt = $Step
        $ran = Invoke-ProbeTool @{}
        $names = @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] })
        @($names | Where-Object { $_ -eq 'disconnect' }).Count | Should -Be 1 -Because 'the sessions are ended once, whatever happened'
        $names[-1] | Should -Be 'disconnect' -Because 'after every step that ran'
        if ($Step -eq '') { $ran.ExitCode | Should -BeNullOrEmpty } else { $ran.ExitCode | Should -Be 1 }
    }
    It 'lets nothing the disconnect step writes reach the console: not its output, its host text, its warnings, its errors or its verbose lines' {
        $global:LoaAuditProbeChattyDisconnect = $true
        $ran = Invoke-ProbeTool @{}
        $global:LoaAuditProbeDisconnectWrote | Should -BeTrue -Because 'non-vacuity: the double wrote to every stream'
        foreach ($record in $ran.Streams) { $record | Should -BeOfType ([System.Management.Automation.InformationRecord]) -Because 'no pipeline object, warning, error or verbose record' }
        $ran.Text | Should -Not -Match 'ZZ|ended context|Disconnected'
        $ran.Text | Should -Match 'End of the audit log probe summary'
    }
    It 'ignores a disconnect that throws: the exit code stays the run''s own and its message is never printed (<Name>)' -ForEach @(
        @{ Name = 'a run that finished'; Step = ''; Exit = $null }, @{ Name = 'a run whose connect step failed'; Step = 'connect'; Exit = 1 }
    ) {
        $global:LoaAuditProbeDisconnectThrows = $true
        $global:LoaAuditProbeThrowAt = $Step
        $ran = Invoke-ProbeTool @{}
        if ($null -eq $Exit) { $ran.ExitCode | Should -BeNullOrEmpty } else { $ran.ExitCode | Should -Be $Exit }
        $ran.Text | Should -Not -Match 'ZZ|leak|disconnect failure'
        if ($Step -eq '') { $ran.Text | Should -Match 'End of the audit log probe summary' } else { $ran.Text | Should -Match "Audit log probe stopped at the $Step step" }
        $ran.Text | Should -Not -Match 'stopped at the disconnect'
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] })[-1] | Should -Be 'disconnect'
    }
    It 'calls the disconnect boundary from a finally block, with every stream discarded' {
        $calls = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and $node.CommandElements[0].Extent.Text -eq '$Disconnect' }, $true))
        $calls.Count | Should -Be 1
        @($calls[0].Redirections | ForEach-Object { "$($_.FromStream)" }) | Should -Be @('All')
        $tries = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.TryStatementAst] }, $true))
        $inFinally = @($tries | Where-Object { $null -ne $_.Finally -and $_.Finally.Extent.StartOffset -le $calls[0].Extent.StartOffset -and $_.Finally.Extent.EndOffset -ge $calls[0].Extent.EndOffset })
        $inFinally.Count | Should -Be 1 -Because 'a call at the end of the try block would be skipped by the first step that throws'
        $guard = @($tries | Where-Object { $_.Body.Extent.StartOffset -le $calls[0].Extent.StartOffset -and $_.Body.Extent.EndOffset -ge $calls[0].Extent.EndOffset -and $_.CatchClauses.Count -gt 0 })
        $guard.Count | Should -BeGreaterThan 0 -Because 'a disconnect that throws is caught where it is called'
        foreach ($clause in $guard[0].CatchClauses) { $clause.Body.Statements.Count | Should -BeGreaterThan 0 -Because 'the catch block is not empty' }
    }
    It 'the default disconnect ends both sessions with every stream of both calls discarded, and skips a session whose command does not exist' {
        $parameter = @($script:probeAst.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'Disconnect' })[0]
        $default = $parameter.DefaultValue.ScriptBlock.GetScriptBlock()
        $global:LoaDisconnectStubCalls = [System.Collections.Generic.List[string]]::new()
        try {
            # Stand-ins for the two cmdlets, in the global scope so that the default finds them; each writes something to every stream.
            function global:Disconnect-MgGraph { [CmdletBinding()] param() $global:LoaDisconnectStubCalls.Add('graph'); 'ended context for tenant-ZZ'; Write-Host 'ZZ host'; Write-Warning 'ZZ warning'; Write-Error 'ZZ error' -ErrorAction Continue }
            function global:Disconnect-ExchangeOnline { [CmdletBinding(SupportsShouldProcess)] param() $global:LoaDisconnectStubCalls.Add('exchange confirm=' + $ConfirmPreference); 'ZZ session'; Write-Host 'ZZ host'; Write-Warning 'ZZ warning' }
            $leaked = @(& $default *>&1)
            $leaked.Count | Should -Be 0 -Because 'nothing the two calls write reaches the pipeline or a stream'
            @($global:LoaDisconnectStubCalls) | Should -Be @('graph', 'exchange confirm=None') -Because 'both sessions are ended, the Exchange one without a confirmation prompt'
            # The same body with the two names changed to commands that do not exist: a bare call would throw CommandNotFound before -ErrorAction applies.
            $text = $default.ToString().Replace('Disconnect-MgGraph', 'Disconnect-NoSuchGraphCommandZZ').Replace('Disconnect-ExchangeOnline', 'Disconnect-NoSuchExchangeCommandZZ')
            $text | Should -Not -BeExactly $default.ToString() -Because 'non-vacuity: the names were replaced'
            $absent = [scriptblock]::Create($text)
            { & $absent } | Should -Not -Throw -Because 'each session is looked up first and skipped when its command does not exist'
            @(& $absent *>&1).Count | Should -Be 0
        }
        finally { Remove-Item Function:\Disconnect-MgGraph, Function:\Disconnect-ExchangeOnline -ErrorAction SilentlyContinue }
    }

    It 'stops at the <Step> step with one fixed line that names the step and the exception type and nothing of its message, and exits with 1' -ForEach @(
        @{ Step = 'connect'; After = @() }, @{ Step = 'preflight'; After = @('connect') }, @{ Step = 'submit'; After = @('connect', 'preflight', 'errorcheck') }, @{ Step = 'drain'; After = @('connect', 'preflight', 'errorcheck', 'submit') }
    ) {
        $global:LoaAuditProbeThrowAt = $Step
        $ran = Invoke-ProbeTool @{}
        $ran.ExitCode | Should -Be 1
        $ran.Text | Should -Not -Match 'ZZ|leak|tenant' -Because 'the exception message carries the canaries and is never printed'
        $ran.Text | Should -Match ("Audit log probe stopped at the $Step step \(RuntimeException\)\. Nothing more was run\.")
        $ran.Text | Should -Match 'The error message is not printed, because a message can name the environment or a person'
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @($After + $Step + 'disconnect') -Because 'no step after the failed one runs, and the sessions are ended last, whatever failed'
        $ran.Text | Should -Not -Match 'Audit log probe summary' -Because 'no summary is printed for a run that did not finish'
    }

    It 'prints nothing of a record beyond its operation and host, and nothing at all of a user, tenant or search: no canary survives a full run' {
        $global:LoaAuditProbeChatty = $true
        $global:LoaAuditProbeResult.AuditLogProfile = @{ 'leak-ZZ@x' = @{ CopilotInteractions = 1; CopilotHosts = 'ZZ 1' }; 'tenant-ZZ' = @{} }
        foreach ($slice in $global:LoaAuditProbeHandle.Slices) { $slice.QueryId = 'query-ZZ-1' }
        $ran = Invoke-ProbeTool @{}
        $ran.Text | Should -Not -Match 'ZZ'
        $ran.Text | Should -Match "(?m)^copilot operation 'CopilotInteraction': 1 record\(s\)" -Because 'non-vacuity: the operation LINE is printed (the fixed metadata line holds the word too)'
    }

    # ---- Revision 8d: the error-handling check, the sixth boundary --------------------------------------------------------------------------
    # One read of a search that cannot exist, run after the preflight and before the submission (so the submission is the successful request that
    # follows a failed one) and printed as ONE line. It never stops the run and never changes the exit code. Only the verdict's fixed words and
    # three whole numbers can be printed. Its streams are not discarded: an error record that reached the console would be the proof that the
    # collector missed it.
    It 'runs the error-handling check after the preflight and before the submission, called with no argument' {
        Invoke-ProbeTool @{} | Out-Null
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect', 'preflight', 'errorcheck', 'submit', 'drain', 'disconnect')
        $global:LoaAuditProbeCalls[2].Count | Should -Be 1 -Because 'the check is called with no argument'
    }
    It 'calls the check once, through &, with no argument and no redirection, between the preflight call and the submission call, inside a try block whose catch does not end the run' {
        $find = {
            param([string]$Name)
            $found = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.InvocationOperator -eq [System.Management.Automation.Language.TokenKind]::Ampersand -and $node.CommandElements[0].Extent.Text -eq $Name }, $true))
            $found.Count | Should -Be 1 -Because "$Name is called once"
            $found[0]
        }
        $preflight = & $find '$Preflight'; $check = & $find '$ErrorCheck'; $submit = & $find '$Submit'
        $check.Extent.StartOffset | Should -BeGreaterThan $preflight.Extent.EndOffset -Because 'after the preflight'
        $check.Extent.EndOffset | Should -BeLessThan $submit.Extent.StartOffset -Because 'before the submission'
        $check.CommandElements.Count | Should -Be 1 -Because 'no argument'
        $check.Redirections.Count | Should -Be 0 -Because 'an error record that leaked to the console would be the proof that the collector missed one, so nothing is redirected away'
        $holding = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.TryStatementAst] -and $node.Body.Extent.StartOffset -le $check.Extent.StartOffset -and $node.Body.Extent.EndOffset -ge $check.Extent.EndOffset }, $true) | Sort-Object { $_.Extent.StartOffset })
        $holding.Count | Should -Be 2 -Because 'the check sits in its own try block inside the run''s one try block'
        $own = $holding[-1]
        $own.CatchClauses.Count | Should -Be 1
        @($own.CatchClauses[0].Body.FindAll({ param($node) $node -is [System.Management.Automation.Language.ThrowStatementAst] -or $node -is [System.Management.Automation.Language.ExitStatementAst] }, $true)).Count | Should -Be 0 -Because 'a check that throws is reported and the run goes on'
        $stepSet = @($script:probeAst.FindAll({ param($node) $node -is [System.Management.Automation.Language.AssignmentStatementAst] -and $node.Left.Extent.Text -eq '$exitCode' }, $true))
        @($stepSet | Where-Object { $_.Extent.StartOffset -ge $own.CatchClauses[0].Body.Extent.StartOffset -and $_.Extent.EndOffset -le $own.CatchClauses[0].Body.Extent.EndOffset }).Count | Should -Be 0 -Because 'and the exit code is not touched by it'
    }
    It 'prints one line for the verdict <Verdict> with <Waits> wait(s), with these words and numbers, before the submission is announced, and neither stops the run nor changes the exit code' -ForEach @(
        @{ Verdict = 'not-found'; Status = 404; Waits = 0; Hidden = 1; Line = 'Audit log probe: error-handling check: the read of a search that does not exist was answered not found, as expected, with no retry (status 404, 0 wait(s), 1 SDK error record(s) kept off the console).' }
        @{ Verdict = 'not-found'; Status = 404; Waits = 2; Hidden = 3; Line = 'Audit log probe: error-handling check: the read of a search that does not exist was answered not found, as expected (status 404, 2 wait(s), 3 SDK error record(s) kept off the console). It was retried.' }
        @{ Verdict = 'refused'; Status = 403; Waits = 0; Hidden = 1; Line = "Audit log probe: error-handling check: reading a search's status is refused with AuditLogsQuery.Read.All alone (status 403, 0 wait(s), 1 SDK error record(s) kept off the console). Microsoft's page for reading a search's status names ThreatIntelligence.Read.All, which this audit does not request; this answers the open permission question." }
        @{ Verdict = 'refused'; Status = 403; Waits = 1; Hidden = 0; Line = "Audit log probe: error-handling check: reading a search's status is refused with AuditLogsQuery.Read.All alone (status 403, 1 wait(s), 0 SDK error record(s) kept off the console). Microsoft's page for reading a search's status names ThreatIntelligence.Read.All, which this audit does not request; this answers the open permission question. It was retried." }
        @{ Verdict = 'other-status'; Status = 400; Waits = 0; Hidden = 1; Line = 'Audit log probe: error-handling check: it did not behave as expected: the read of a search that does not exist was answered with an HTTP status other than 404 or 403 (status 400, 0 wait(s), 1 SDK error record(s) kept off the console).' }
        @{ Verdict = 'other-status'; Status = 503; Waits = 4; Hidden = 0; Line = 'Audit log probe: error-handling check: it did not behave as expected: the read of a search that does not exist was answered with an HTTP status other than 404 or 403 (status 503, 4 wait(s), 0 SDK error record(s) kept off the console). It was retried.' }
        @{ Verdict = 'no-status'; Status = 0; Waits = 4; Hidden = 5; Line = 'Audit log probe: error-handling check: it did not behave as expected: the read failed without an HTTP status (status 0, 4 wait(s), 5 SDK error record(s) kept off the console). It was retried.' }
        @{ Verdict = 'succeeded'; Status = 200; Waits = 0; Hidden = 0; Line = 'Audit log probe: error-handling check: it did not behave as expected: the read of a search that does not exist succeeded (status 200, 0 wait(s), 0 SDK error record(s) kept off the console).' }
    ) {
        $global:LoaAuditProbeCheck = @{ Status = $Status; Ok = ($Verdict -eq 'succeeded'); Waits = $Waits; HiddenRecords = $Hidden; Verdict = $Verdict }
        $ran = Invoke-ProbeTool @{}
        $lines = @($ran.Streams | ForEach-Object { "$_" })
        $found = @($lines | Where-Object { $_ -like 'Audit log probe: error-handling check: *' })
        $found | Should -Be @($Line) -Because 'exactly one line for the check, with exactly these words and numbers'
        foreach ($record in $ran.Streams) { $record | Should -BeOfType ([System.Management.Automation.InformationRecord]) -Because 'the check prints with Write-Host only' }
        $ran.ExitCode | Should -BeNullOrEmpty -Because 'no verdict changes the exit code'
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect', 'preflight', 'errorcheck', 'submit', 'drain', 'disconnect') -Because 'and none stops the run'
        $submitting = 'Audit log probe: submitting the searches and reading them back (no new request starts after 10 minute(s); a request already running can end later).'
        $lines | Should -Contain $submitting
        $lines.IndexOf($found[0]) | Should -BeLessThan $lines.IndexOf($submitting) -Because 'the check is printed before the submission is announced'
        $ran.Text | Should -Match 'Audit log probe summary' -Because 'the summary still follows'
        if ($Waits -gt 0) { $found[0] | Should -Match 'It was retried\.$' } else { $found[0] | Should -Not -Match 'retried' }
    }
    It 'prints only the verdict''s fixed words and three numbers: a GUID, a URI, an error text or any other value the check returns is dropped' {
        $global:LoaAuditProbeCheck = @{
            Status = 404; Ok = $false; Waits = 0; HiddenRecords = 1; Verdict = 'not-found'
            Uri = 'https://graph.microsoft.com/v1.0/security/auditLog/queries/00000000-ZZ00-0000-0000-000000000000'; Guid = '00000000-ZZ00-0000-0000-000000000000'; Error = 'HttpResponseException, status 404 ZZ'
        }
        $ran = Invoke-ProbeTool @{}
        $ran.Text | Should -Not -Match 'ZZ|graph\.microsoft|00000000|HttpResponseException'
        @($ran.Streams | ForEach-Object { "$_" } | Where-Object { $_ -like 'Audit log probe: error-handling check: *' }).Count | Should -Be 1 -Because 'non-vacuity: the check line is printed'
    }
    It 'shows nothing of a check result it does not understand: <Case>' -ForEach @(
        @{ Case = 'no result at all'; Check = $null; Line = 'Audit log probe: error-handling check: it returned something this tool does not read, so nothing of it is shown.' }
        @{ Case = 'a string'; Check = 'ZZ text'; Line = 'Audit log probe: error-handling check: it returned something this tool does not read, so nothing of it is shown.' }
        @{ Case = 'an unknown verdict'; Check = @{ Status = 200; Waits = 0; HiddenRecords = 0; Verdict = 'ZZ-verdict' }; Line = 'Audit log probe: error-handling check: it returned a verdict this tool does not read, so only its numbers are shown (status 200, 0 wait(s), 0 SDK error record(s) kept off the console).' }
        @{ Case = 'a verdict in the wrong case'; Check = @{ Status = 404; Waits = 0; HiddenRecords = 1; Verdict = 'Not-Found' }; Line = 'Audit log probe: error-handling check: it returned a verdict this tool does not read, so only its numbers are shown (status 404, 0 wait(s), 1 SDK error record(s) kept off the console).' }
        @{ Case = 'a verdict that is not text'; Check = @{ Status = 404; Waits = 0; HiddenRecords = 1; Verdict = 404 }; Line = 'Audit log probe: error-handling check: it returned a verdict this tool does not read, so only its numbers are shown (status 404, 0 wait(s), 1 SDK error record(s) kept off the console).' }
    ) {
        $global:LoaAuditProbeCheck = $Check
        $ran = Invoke-ProbeTool @{}
        $ran.Text | Should -Not -Match 'ZZ'
        @($ran.Streams | ForEach-Object { "$_" } | Where-Object { $_ -like 'Audit log probe: error-handling check: *' }) | Should -Be @($Line)
        $ran.ExitCode | Should -BeNullOrEmpty
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect', 'preflight', 'errorcheck', 'submit', 'drain', 'disconnect')
    }
    It 'catches a check that throws: one line naming the step and the exception type and nothing of its message, the run goes on to the submission and the summary, and the exit code stays' {
        $global:LoaAuditProbeThrowAt = 'errorcheck'
        $ran = Invoke-ProbeTool @{}
        $ran.ExitCode | Should -BeNullOrEmpty
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect', 'preflight', 'errorcheck', 'submit', 'drain', 'disconnect')
        $ran.Text | Should -Not -Match 'ZZ|leak|tenant' -Because 'the exception message carries the canaries and is never printed'
        $ran.Text | Should -Match 'Audit log probe: the errorcheck step failed \(RuntimeException\); the run goes on\. The error message is not printed, because a message can name the environment or a person\.'
        $ran.Text | Should -Not -Match 'Nothing more was run|stopped at the' -Because 'the run did not stop'
        $ran.Text | Should -Not -Match 'error-handling check:' -Because 'no verdict line without a result'
        $ran.Text | Should -Match 'Audit log probe summary'
        foreach ($record in $ran.Streams) { $record | Should -BeOfType ([System.Management.Automation.InformationRecord]) }
    }
    It 'catches a check whose result has a number that is not one: the step-type line, no value of it printed, the run goes on' {
        $global:LoaAuditProbeCheck = @{ Status = 'ZZ'; Waits = 0; HiddenRecords = 1; Verdict = 'not-found' }
        $ran = Invoke-ProbeTool @{}
        $ran.ExitCode | Should -BeNullOrEmpty
        $ran.Text | Should -Not -Match 'ZZ'
        $ran.Text | Should -Match 'Audit log probe: the errorcheck step failed \(\w+\); the run goes on\.'
        @($global:LoaAuditProbeCalls | ForEach-Object { $_[0] }) | Should -Be @('connect', 'preflight', 'errorcheck', 'submit', 'drain', 'disconnect')
    }
    It 'leaves the check''s own streams alone: an error record that reached the console in the check would show, so a record the check let through would show on the console' {
        $global:LoaAuditProbeCheckLeaks = $true
        $ran = Invoke-ProbeTool @{}
        $records = @($ran.Streams | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] })
        $records.Count | Should -Be 1 -Because 'non-vacuity: the double leaked one record, and the tool did not hide it'
        $records[0].Exception.Message | Should -Match 'leaked-record-marker'
        $ran.ExitCode | Should -BeNullOrEmpty
    }
}

AfterAll {
    Remove-LoaAuditTestFixtures
}

Describe 'Audit collection outcome' {
    BeforeAll {
        $source = Get-Content "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
        $start = $source.IndexOf('# 3-0. Purview')
        $end = $source.IndexOf('# 3a. Graph reports', $start)
        $submit = [scriptblock]::Create($source.Substring($start, $end - $start).Replace('[datetime]::UtcNow', '$script:now'))
        $start = $source.IndexOf('# 3h. Purview')
        $end = $source.IndexOf('# STAGE 4:', $start)
        $drain = [scriptblock]::Create($source.Substring($start, $end - $start))
    }
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
        Initialize-DrainTest
        $PSDefaultParameterValues['Start-AuditLogQueries:Clock'] = { $global:LoaAuditTestTick }
        $PSDefaultParameterValues['Start-AuditLogQueries:Sleep'] = { $global:LoaAuditTestAdvance }
        $fake = $global:LoaAuditTestFake
        $fake.DefaultQuery = @{ status = 'succeeded'; isRecordCountLimitExceeded = $false }
        $SkippedWarnings = [Collections.Generic.List[string]]::new()
        $original = $SkippedWarnings
        $verified = $true
        $OutputProfile = 'Standard'
        $SkipAuditLog = $PowerPlatformAuditCoverageConfirmed = $false
        $ConnectionState = @{ ExoConnected = $true }
        $ReportPeriod = 'D90'
        $AuditLogMaxInFlight = 40
        $AuditLogWaitMinutes = 90
        $AuditLogOutcome = $null
        function Get-UnifiedAuditLogIngestionState { $verified }
        function Write-Log { param($Message, $Level='INFO') $global:LoaAuditTestCounter.logs.Add(@{Message=$Message;Level=$Level}) }
    }
    AfterEach {
        $PSDefaultParameterValues.Remove('Start-AuditLogQueries:Clock')
        $PSDefaultParameterValues.Remove('Start-AuditLogQueries:Sleep')
        try { Assert-DrainStayedUnderCaps } finally { Remove-DrainSeams }
    }

    It 'reconciles delayed <accepted> + <deferred> with <case> and preserves the history' -ForEach @(
        @{ accepted=0; deferred=39; case='initial refusal'; state='Recovered'; done=39; issues=0; families=3 }
        @{ accepted=10; deferred=29; case='later delay'; state='Recovered'; done=39; issues=0; families=3 }
        @{ accepted=10; deferred=29; case='timeout'; state='Partial'; done=18; issues=3; families=0 }
        @{ accepted=10; deferred=29; case='malformed'; state='Partial'; done=38; issues=1; families=2 }
        @{ accepted=10; deferred=29; case='capped'; state='Partial'; done=38; issues=1; families=2 }
        @{ accepted=10; deferred=29; case='unverified'; state='Unverified'; done=39; issues=1; families=3 }
    ) {
        $fake.PostScript = [object[]]::new($accepted + 1)
        $fake.PostScript[$accepted] = @{Status=429;RetryAfter=130}
        switch ($case) {
            'timeout' { $fake.PageCostSeconds = 300 }
            'malformed' { $fake.Records['posted-1'] = @(@{ value = @{} }) }
            'capped' { $fake.Queries['posted-1'] = @(@{ status='succeeded'; isRecordCountLimitExceeded=$true }) }
            'unverified' { $verified = $null }
        }
        . $submit
        $AuditLogHandle.Pending.Count | Should -Be $deferred
        $SkippedWarnings.Count | Should -Be 1
        $temporary = $SkippedWarnings[0]
        . $drain
        [object]::ReferenceEquals($original,$SkippedWarnings) | Should -BeTrue
        $SkippedWarnings.Count | Should -Be $issues
        $SkippedWarnings | Should -Not -Contain $temporary
        $AuditLogOutcome.State | Should -BeExactly $state
        $AuditLogOutcome.RecoveredSubmission | Should -Be ($state -eq 'Recovered')
        $AuditLogOutcome.Planned | Should -Be 39
        $AuditLogOutcome.Drained | Should -Be $done
        $AuditLogOutcome.CompleteFamilies | Should -Be $families
        $logs = $global:LoaAuditTestCounter.logs
        @($logs | Where-Object { $_.Level -eq 'WARN' -and $_.Message -ceq $temporary }).Count | Should -Be 1
        @($logs | Where-Object { $_.Level -eq 'INFO' -and $_.Message -match 'initial submission delay' }).Count | Should -Be ([int]($state -eq 'Recovered'))
        if ($case -eq 'timeout') {
            foreach ($name in Get-AuditLogFamilies) { ($SkippedWarnings -join ' ') | Should -Match "the $name searches.*not finished in time" }
        }
        if ($case -eq 'malformed') { $SkippedWarnings[0] | Should -Match 'powerapps searches.*partly read' }
        if ($case -eq 'capped') { $SkippedWarnings[0] | Should -Match 'hit the record limit' }
        if ($case -eq 'unverified') { $SkippedWarnings[0] | Should -Match 'could not be confirmed'; $AuditLogData.AuditLogLoaded | Should -BeFalse }
    }

    It 'preserves a late drain exception after the last successful read' {
        $ReportPeriod = 'D7'
        $fake.PostScript = @(@{Status=429;RetryAfter=130})
        $loop = InModuleScope AuditLogCollection { Get-Command Invoke-AuditLogDrainLoop -CommandType Function }
        Mock Invoke-AuditLogDrainLoop {
            & $loop @PesterBoundParameters
            throw [InvalidOperationException]::new('synthetic')
        } -ModuleName AuditLogCollection
        . $submit
        . $drain
        $AuditLogData.AuditLogComplete | Should -BeTrue
        $AuditLogOutcome.Drained | Should -Be 3
        $AuditLogOutcome.State | Should -Be 'Fault'
        $SkippedWarnings.Count | Should -Be 1
        $SkippedWarnings[0] | Should -Match 'unexpected error'
        @($global:LoaAuditTestCounter.logs | Where-Object { $_.Level -eq 'INFO' -and $_.Message -match 'drain reported an error' }).Count | Should -Be 1
        @($global:LoaAuditTestCounter.logs | Where-Object { $_.Message -match 'initial submission delay' }).Count | Should -Be 0
    }

    It 'does not invent a recovery for <case>' -ForEach @(
        @{ case='quiet'; expected='Complete'; reason='' }
        @{ case='disabled'; expected='Unavailable'; reason='auditing-off' }
        @{ case='refused'; expected='Unavailable'; reason='scope' }
        @{ case='error'; expected='Unavailable'; reason='error' }
        @{ case='skip'; expected='NotRequested'; reason='SkipAuditLog' }
    ) {
        $ReportPeriod = 'D7'
        switch ($case) {
            'disabled' { $verified = $false }
            'refused' { $fake.PostScript = @(@{Status=403;RetryAfter=0}) }
            'error' { $fake.PostScript = @(@{Status=400;RetryAfter=0}) }
            'skip' { $SkipAuditLog = $true }
        }
        . $submit
        . $drain
        if ($SkipAuditLog) {
            $fake.PostCalls | Should -Be 0
            $SkippedWarnings.Count | Should -Be 0
            $AuditLogOutcome = Get-LoaAuditCollectionOutcome -Handle $AuditLogHandle -Result $AuditLogData -Requested $false -DrainWarned $false
        }
        $AuditLogOutcome.State | Should -Be $expected
        $AuditLogOutcome.SkipReason | Should -BeExactly $reason
        $AuditLogOutcome.RecoveredSubmission | Should -BeFalse
    }

    It 'rejects a recovery claim despite complete counters for <_>' -ForEach @(
        'drain warning','missing family','missing table','zero planned','pending','slice status','incomplete family','unloaded family','skip reason','handle reason','not loaded','not complete','unverified zero','inconsistent count'
    ) {
        $h = New-Handle @('powerapps','flow','copilot') 1
        $h.SubmitThrottled = $true
        $r = Complete-AuditLogQueries -Handle $h -SkippedWarnings $SkippedWarnings
        $r.AuditLogComplete | Should -BeTrue
        $fault = $_ -eq 'drain warning'
        switch ($_) {
            'missing family' { $r.Families.Remove('flow') }
            'missing table' { $r.Remove('Families') }
            'zero planned' { $r.Families.flow.SliceCount = $r.Families.flow.SlicesDrained = 0 }
            'pending' { $h.Pending = @($h.Slices[0]) }
            'slice status' { $h.Slices[0].Status = 'pending' }
            'incomplete family' { $r.Families.flow.Complete = $false }
            'unloaded family' { $r.Families.flow.Loaded = $false }
            'skip reason' { $r.SkipReason = 'unread' }
            'handle reason' { $h.SkipReason = 'error' }
            'not loaded' { $r.AuditLogLoaded = $false }
            'not complete' { $r.AuditLogComplete = $false }
            'unverified zero' { $h.IngestionEnabled = $null }
            'inconsistent count' { $r.Families.flow.SliceCount = $r.Families.flow.SlicesDrained = 2 }
        }
        $outcome = Get-LoaAuditCollectionOutcome -Handle $h -Result $r -Requested $true -DrainWarned $fault
        $outcome.RecoveredSubmission | Should -BeFalse
        $outcome.State | Should -Not -BeIn 'Complete','Recovered'
        if ($fault) { $outcome.State | Should -Be 'Fault' }
    }
}
