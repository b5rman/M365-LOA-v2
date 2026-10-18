using module ..\modules\Classes.psm1
# AuditLogCollection.Tests.ps1 -- Pester tests for modules/AuditLogCollection.psm1 (the audit-log collector).
# Each Describe covers one function of the module.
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
    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:now = [datetime]::new(2026, 10, 18, 12, 0, 0, [DateTimeKind]::Utc)
    # The module's own source, for the source pins (a $PSScriptRoot path does not resolve inside an It).
    $script:auditLogModulePath = (Resolve-Path "$PSScriptRoot\..\modules\AuditLogCollection.psm1").Path
    # The mutating Set-MgRequestContext mock: it applies the seconds it is given to the shared request-context double as
    # TimeSpans, exactly as the real setter does to the real object, so the double's final state shows what a wrapper
    # restored (harness H4 and H5 prove the real object and the double behave alike). It reads only the GLOBAL double, so
    # it keeps working after the InModuleScope block returns (harness H1). Called from test code, so a script-scope
    # function is enough.
    function script:Install-MutatingSetMock {
        InModuleScope AuditLogCollection {
            Mock Set-MgRequestContext {
                param([int]$MaxRetry, [int]$RetryDelay, [int]$RetriesTimeLimit, [int]$ClientTimeout)
                $c = $global:LoaAuditTestCtx
                if ($PSBoundParameters.ContainsKey('MaxRetry')) { $c.MaxRetry = $MaxRetry }
                if ($PSBoundParameters.ContainsKey('RetryDelay')) { $c.RetryDelay = $RetryDelay }
                if ($PSBoundParameters.ContainsKey('RetriesTimeLimit')) { $c.RetriesTimeLimit = [timespan]::FromSeconds($RetriesTimeLimit) }
                if ($PSBoundParameters.ContainsKey('ClientTimeout')) { $c.ClientTimeout = [timespan]::FromSeconds($ClientTimeout) }
            }
        }
    }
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
    # names the call: @{ id = '<text><call number>'; status = 'notStarted' }). Every call records what it saw: the SDK request
    # context at that moment and the parameters it was given, in $global:LoaAuditTestCounter.seen. The mock reads only
    # globals (harness H1, H2).
    function script:Install-ScriptedGraphMock([object[]]$Steps) {
        $global:LoaAuditTestCounter.steps = $Steps
        $global:LoaAuditTestCounter.seen = [System.Collections.Generic.List[object]]::new()
        InModuleScope AuditLogCollection {
            Mock Invoke-GraphWithRetry {
                $state = $global:LoaAuditTestCounter
                $state.v++
                $liveContext = $global:LoaAuditTestCtx
                $state.seen.Add(@{
                    MaxRetry = $liveContext.MaxRetry; RetriesTimeLimit = $liveContext.RetriesTimeLimit.TotalSeconds; ClientTimeout = $liveContext.ClientTimeout.TotalSeconds
                    Method = $Method; Uri = $Uri; Body = $Body; MaxRetries = $MaxRetries; ContentType = $ContentType
                })
                $step = $state.steps[[math]::Min($state.v, $state.steps.Count) - 1]
                if ($step.ContainsKey('Status')) { throw (New-LoaAuditTestGraphError $step.Status $step.RetryAfter) }
                if ($step.ContainsKey('IdPrefix')) { return @{ id = "$($step.IdPrefix)$($state.v)"; status = 'notStarted' } }
                $step.Response
            }
        }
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
    It 'lists the 21 documented Microsoft 365 Copilot hosts in the documented order' {
        @(Get-AuditLogCopilotHosts) | Should -Be @('Bing','Teams','Outlook','Office','Word','Excel','PowerPoint','OneNote','SharePoint','Loop','Whiteboard','M365App','M365AdminCenter','Planner','VivaEngage','VivaCopilot','Stream','Assist365','VivaGoals','DevUI','BashTool')
    }
    It 'classifies every documented host as a Microsoft 365 Copilot interaction' {
        foreach ($documentedHost in @(Get-AuditLogCopilotHosts)) {
            Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'h' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = $documentedHost } }) | Should -Be 'copilot' -Because $documentedHost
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
    It 'classifies copilot-family records in spec order: Bot* first, documented host second, studio third, other last' {
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'f' 'BotCreate' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Teams' } }) | Should -Be 'agentAuthoring'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'g' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'word' } }) | Should -Be 'copilot'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 'h' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'SomeNewHost' } }) | Should -Be 'other'
        @(Get-AuditLogStudioHosts).Count | Should -Be 0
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
    It 'classifies a host of the Copilot Studio table as agent, with the documented table winning when a host is in both' {
        Mock Get-AuditLogStudioHosts { 'StudioChannelX'; 'Teams' } -ModuleName AuditLogCollection
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 's1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'studiochannelx' } }) | Should -Be 'agent'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 's2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Teams' } }) | Should -Be 'copilot'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 's3' 'BotCreate' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'StudioChannelX' } }) | Should -Be 'agentAuthoring'
        Get-AuditLogRecordClass -Family copilot -Record (New-AuditRecord 's4' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Unlisted' } }) | Should -Be 'other'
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
        $d = @{ CopilotEventData = @{ AppHost = 'Teams'; Messages = @(@{ Id='1'; isPrompt=$true }, @{ Id='2'; isPrompt=$false }, @{ Id='3'; isPrompt=$true }); AccessedResources = @(@{ Name='secret.docx'; SiteUrl='https://x/s' }); AISystemPlugin = @(@{ Id='BingWebSearch'; Name='BuiltIn' }, @{ Id='p1'; Name='Plugin' }) } }
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'c1' 'CopilotInteraction' 'u@x' $script:now.AddDays(-1) $d) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'c2' 'CopilotInteraction' 'u@x' $script:now.AddDays(-1).AddHours(-2) @{ CopilotEventData = @{ AppHost = 'Bing'; Messages = @(@{ Id='4'; isPrompt=$true }) } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotInteractions | Should -Be 2; $e.CopilotPrompts | Should -Be 3; $e.CopilotDaysActive | Should -Be 1
        $e.CopilotHosts | Should -Be 'Chat 1; Teams 1'; $e.CopilotGroundedInteractions | Should -Be 1; $e.CopilotPluginsEnabled | Should -Be 1
        $e.CopilotLastInteractionUtc | Should -Be $script:now.AddDays(-1).ToString('yyyy-MM-ddTHH:mm:ssZ', [cultureinfo]::InvariantCulture)
        $e.CopilotPrompts | Should -BeOfType [int]; $e.CopilotPromptsVerified | Should -BeTrue
    }
    It 'absent or empty message metadata is no prompt figure; metadata on every record with zero prompts is a verified zero; a mix is no figure' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @() } }) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.CopilotInteractions | Should -Be 2; $e.CopilotPrompts | Should -Be ''; $e.CopilotPromptsVerified | Should -BeFalse
        $e.CopilotPrompts | Should -BeOfType [string] -Because "0 -eq '' is true in PowerShell, so the type is what tells a blank from a zero"
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n3' 'CopilotInteraction' 'v@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id='9'; isPrompt=$false }) } }) -SeenIds $script:seen
        $v = (Complete-AuditLogProfile -Store $script:store)['v@x']; $v.CopilotPrompts | Should -Be 0; $v.CopilotPromptsVerified | Should -BeTrue
        $v.CopilotPrompts | Should -BeOfType [int]
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n4' 'CopilotInteraction' 'w@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id='9'; isPrompt=$false }) } }) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'n5' 'CopilotInteraction' 'w@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen
        $w = (Complete-AuditLogProfile -Store $script:store)['w@x']; $w.CopilotPrompts | Should -Be ''; $w.CopilotPromptsVerified | Should -BeFalse
        $w.CopilotPrompts | Should -BeOfType [string]
    }
    It 'an empty Messages array alone, and an absent key alone, each give no prompt figure' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'e1' 'CopilotInteraction' 'empty@example.test' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @() } }) -SeenIds $script:seen | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'a1' 'CopilotInteraction' 'absent@example.test' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen | Should -BeTrue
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
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'q1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @(@{ Id='1'; isPrompt=$true }) } }) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'q2' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word' } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']; $e.CopilotPrompts | Should -Be 1; $e.CopilotPromptsVerified | Should -BeFalse
    }
    It 'routes agent authoring, agent interactions and unclassified hosts to their own counters, never to interactions' {
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'b1' 'BotCreate' 'u@x' $script:now @{}) -SeenIds $script:seen
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'o1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Unknown9' } }) -SeenIds $script:seen
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.AgentAuthoringEvents | Should -Be 1; $e.CopilotOtherInteractions | Should -Be 1; $e.CopilotInteractions | Should -Be 0; $e.AgentInteractions | Should -Be 0
    }
    It 'keeps no resource name, URL, thread, message id, app name or UPN fragment anywhere in the finalized profile values' {
        $d = @{ CopilotEventData = @{ AppHost = 'Teams'; ThreadId = 'thread-ZZ'; Messages = @(@{ Id='msg-ZZ'; isPrompt=$true }); AccessedResources = @(@{ Name='secret-ZZ.docx'; SiteUrl='https://zz.example/x' }) } }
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
    It 'matches Copilot hosts case-insensitively, labels Bing and M365App as Chat and counts each interaction once' {
        $i = 0
        foreach ($appHost in 'word', 'WORD', 'Word', 'Bing', 'bing', 'M365App') {
            $i++
            Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord "h$i" 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = $appHost } }) -SeenIds $script:seen | Should -BeTrue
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
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'ip1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = $messages } }) -SeenIds $script:seen | Should -BeTrue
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
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'fl1' 'CopilotInteraction' 'flag@example.test' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = $Messages } }) -SeenIds $script:seen | Should -BeTrue
        $entry = (Complete-AuditLogProfile -Store $script:store)['flag@example.test']
        $entry.CopilotInteractions | Should -Be 1
        $entry.CopilotPrompts | Should -BeOfType [string] -Because $Case
        $entry.CopilotPrompts | Should -BeExactly '' -Because $Case
        $entry.CopilotPromptsVerified | Should -BeFalse -Because $Case
    }
    It 'reads the isPrompt flag of a message held in a generic Dictionary like one held in a Hashtable' {
        $flagged = [System.Collections.Generic.Dictionary[string, object]]::new(); $flagged['isPrompt'] = $true
        $unflagged = [System.Collections.Generic.Dictionary[string, object]]::new(); $unflagged['Id'] = 'm9'
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'gd1' 'CopilotInteraction' 'flagged@example.test' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @($flagged) } }) -SeenIds $script:seen | Should -BeTrue
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'gd2' 'CopilotInteraction' 'unflagged@example.test' $script:now @{ CopilotEventData = @{ AppHost = 'Word'; Messages = @($unflagged) } }) -SeenIds $script:seen | Should -BeTrue
        $profileByUser = Complete-AuditLogProfile -Store $script:store
        $profileByUser['flagged@example.test'].CopilotPrompts | Should -Be 1
        $profileByUser['flagged@example.test'].CopilotPrompts | Should -BeOfType [int]
        $profileByUser['unflagged@example.test'].CopilotPrompts | Should -BeOfType [string]
        $profileByUser['unflagged@example.test'].CopilotPrompts | Should -BeExactly ''
        $profileByUser['unflagged@example.test'].CopilotPromptsVerified | Should -BeFalse
    }
    It 'counts a Copilot Studio channel interaction only in AgentInteractions' {
        Mock Get-AuditLogStudioHosts { 'StudioChannelX' } -ModuleName AuditLogCollection
        $payload = @{ AppHost = 'StudioChannelX'; Messages = @(@{ Id = '1'; isPrompt = $true }); AccessedResources = @(@{ Name = 'a' }) }
        Add-AuditLogRecord -Store $script:store -Family copilot -Record (New-AuditRecord 'ag1' 'CopilotInteraction' 'u@x' $script:now @{ CopilotEventData = $payload }) -SeenIds $script:seen | Should -BeTrue
        $e = (Complete-AuditLogProfile -Store $script:store)['u@x']
        $e.AgentInteractions | Should -Be 1
        $e.CopilotInteractions | Should -Be 0; $e.CopilotOtherInteractions | Should -Be 0; $e.CopilotGroundedInteractions | Should -Be 0
        $e.CopilotPrompts | Should -BeOfType [string]; $e.CopilotHosts | Should -BeOfType [string]; $e.CopilotHosts | Should -Be ''
        $e.CopilotLastInteractionUtc | Should -Be ''; $e.CopilotDaysActive | Should -Be 0; $e.CopilotPromptsVerified | Should -BeFalse
    }
    It 'finalizes every user to the same fifteen keys, counts as integers and unread text as empty strings' {
        Add-AuditLogRecord -Store $script:store -Family flow -Record (New-AuditRecord 'f1' 'CreateFlow' 'f@x' $script:now) -SeenIds $script:seen | Should -BeTrue
        $e = (Complete-AuditLogProfile -Store $script:store)['f@x']
        $expectedKeys = 'AgentAuthoringEvents','AgentInteractions','AppLastLaunchUtc','AppLaunches','AppsDistinct','CopilotDaysActive','CopilotGroundedInteractions','CopilotHosts','CopilotInteractions','CopilotLastInteractionUtc','CopilotOtherInteractions','CopilotPluginsEnabled','CopilotPrompts','CopilotPromptsVerified','FlowAuthoringEvents'
        @($e.Keys | Sort-Object) | Should -Be @($expectedKeys | Sort-Object)
        $e.FlowAuthoringEvents | Should -Be 1
        foreach ($k in 'AgentAuthoringEvents','AgentInteractions','AppLaunches','AppsDistinct','CopilotDaysActive','CopilotGroundedInteractions','CopilotInteractions','CopilotOtherInteractions','CopilotPluginsEnabled','FlowAuthoringEvents') { $e[$k] | Should -BeOfType [int] -Because $k }
        foreach ($k in 'AppLastLaunchUtc','CopilotHosts','CopilotLastInteractionUtc','CopilotPrompts') { $e[$k] | Should -BeOfType [string] -Because $k; $e[$k] | Should -BeExactly '' -Because $k }
        $e.CopilotPromptsVerified | Should -BeOfType [bool]; $e.CopilotPromptsVerified | Should -BeFalse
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
        $d = @{ CopilotEventData = @{ AppHost = 'Teams'; ThreadId = 'thread-ZZ'; Messages = @(@{ Id = 'msg-ZZ'; isPrompt = $true }); AccessedResources = @(@{ Name = 'secret-ZZ.docx'; SiteUrl = 'https://zz.example/x' }) } }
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
# Task 3: the deadline-aware request wrapper that owns the SDK's retries too
# ---------------------------------------------------------------------------------------------------------------------
# Every module-scope mock below reads GLOBAL fixtures only (harness H1, H2). The real Microsoft.Graph.Authentication is
# imported by the container, and Get-MgRequestContext / Set-MgRequestContext are mocked in MODULE scope in every BeforeEach,
# so no test of this Describe can touch the real request context (the final-state checks read the shared double).

Describe 'Invoke-AuditLogRequest' {
    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now
        InModuleScope AuditLogCollection { Mock Get-MgRequestContext { $global:LoaAuditTestCtx }; Mock Set-MgRequestContext {} }
    }
    It 'returns Ok on the first attempt, lowers the SDK context for the call and leaves it exactly as it found it' {
        Install-MutatingSetMock
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $c = $global:LoaAuditTestCtx; if ($c.MaxRetry -ne 0 -or $c.ClientTimeout.TotalSeconds -ne 120) { throw "context not lowered during the call: MaxRetry=$($c.MaxRetry) ClientTimeout=$($c.ClientTimeout)" }; @{ id = 'q1' } } }
        $r = Invoke-AuditRequest @{ Method = 'POST'; Uri = 'u'; Body = '{}'; Deadline = $script:now.AddMinutes(2) }
        $r.Ok | Should -BeTrue; $r.Response.id | Should -Be 'q1'
        $global:LoaAuditTestCtx.MaxRetry | Should -Be 3; $global:LoaAuditTestCtx.RetryDelay | Should -Be 3; $global:LoaAuditTestCtx.RetriesTimeLimit | Should -Be ([timespan]::FromMinutes(3)); $global:LoaAuditTestCtx.ClientTimeout | Should -Be ([timespan]::FromMinutes(5))
    }
    It 'passes -MaxRetries 0 on every helper call (the lane owns retries)' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { @{} } }
        Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) } | Out-Null
        Should -Invoke Invoke-GraphWithRetry -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $MaxRetries -eq 0 }
    }
    It 'restores the SDK context from its snapshot even when the call throws, and never from the live object' {
        Install-MutatingSetMock
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { throw (New-LoaAuditTestGraphError 403 0) } }
        Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) } | Out-Null
        $global:LoaAuditTestCtx.MaxRetry | Should -Be 3; $global:LoaAuditTestCtx.RetryDelay | Should -Be 3; $global:LoaAuditTestCtx.RetriesTimeLimit | Should -Be ([timespan]::FromMinutes(3)); $global:LoaAuditTestCtx.ClientTimeout | Should -Be ([timespan]::FromMinutes(5))
    }
    It 'waits Retry-After on a 429 inside the deadline and then succeeds' {
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; if ($global:LoaAuditTestCounter.v -eq 1) { throw (New-LoaAuditTestGraphError 429 30) }; @{ ok = 1 } } }
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) }
        $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(30); $global:LoaAuditTestCounter.v | Should -Be 2
    }
    It 'rounds the timeout down to whole remaining seconds, capped at 300, and makes no attempt under one second' {
        Install-MutatingSetMock
        InModuleScope AuditLogCollection { Mock Invoke-GraphWithRetry { $global:LoaAuditTestCounter.v++; @{ seen = $global:LoaAuditTestCtx.ClientTimeout.TotalSeconds } } }
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(7.9) }
        $r.Response.seen | Should -Be 7 -Because '7.9 s remaining is floored to 7, never raised to 8'
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(900) }
        $r.Response.seen | Should -Be 300
        $global:LoaAuditTestCounter.v = 0
        $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(0.2) }
        $r.Throttled | Should -BeTrue; $global:LoaAuditTestCounter.v | Should -Be 0 -Because 'under one whole second no request may start'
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
        Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 0 -Because 'no attempt, so no snapshot'
        Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 0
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

    Context 'the SDK request context around each attempt' {
        It 'lowers MaxRetry, RetriesTimeLimit and ClientTimeout together for each attempt and restores all four saved values after it' {
            Install-ScriptedGraphMock @(@{ Status = 503; RetryAfter = 0 }, @{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) }
            $r.Ok | Should -BeTrue
            Should -Invoke Get-MgRequestContext -ModuleName AuditLogCollection -Times 2 -Exactly -Because 'one snapshot per attempt'
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 4 -Exactly -Because 'a lowering and a restore per attempt, nothing else'
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $MaxRetry -eq 0 -and $RetriesTimeLimit -eq 0 -and $ClientTimeout -eq 120 }
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $MaxRetry -eq 0 -and $RetriesTimeLimit -eq 0 -and $ClientTimeout -eq 118 } -Because 'the second attempt starts after the 2 s back-off'
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 2 -Exactly -ParameterFilter { $MaxRetry -eq 3 -and $RetryDelay -eq 3 -and $RetriesTimeLimit -eq 180 -and $ClientTimeout -eq 300 }
        }
        It 'is back at the original context while it waits between attempts, and lowered again for the next one' {
            Install-MutatingSetMock
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 30 }, @{ Response = @{ ok = 1 } })
            $watchingSleep = { param($s) $global:LoaAuditTestCounter.waitSaw = @{ MaxRetry = $global:LoaAuditTestCtx.MaxRetry; ClientTimeout = $global:LoaAuditTestCtx.ClientTimeout.TotalSeconds }; $global:LoaAuditTestSleeps.Add([int]$s); $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds($s) }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) } $watchingSleep
            $r.Ok | Should -BeTrue
            $seen = $global:LoaAuditTestCounter.seen
            $seen.Count | Should -Be 2
            $seen[0].MaxRetry | Should -Be 0; $seen[0].RetriesTimeLimit | Should -Be 0; $seen[0].ClientTimeout | Should -Be 120
            $global:LoaAuditTestCounter.waitSaw.MaxRetry | Should -Be 3 -Because 'the context is restored before the wrapper waits'
            $global:LoaAuditTestCounter.waitSaw.ClientTimeout | Should -Be 300
            $seen[1].MaxRetry | Should -Be 0; $seen[1].RetriesTimeLimit | Should -Be 0; $seen[1].ClientTimeout | Should -Be 90 -Because '30 of the 120 seconds are gone'
            $global:LoaAuditTestCtx.MaxRetry | Should -Be 3; $global:LoaAuditTestCtx.ClientTimeout | Should -Be ([timespan]::FromMinutes(5))
        }
        It 'takes its snapshot before EVERY attempt: what the context holds at that moment is what comes back' {
            Install-MutatingSetMock
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 5 }, @{ Response = @{ ok = 1 } })
            $changingSleep = { param($s) $global:LoaAuditTestSleeps.Add([int]$s); $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds($s); $global:LoaAuditTestCtx.MaxRetry = 7 }
            Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) } $changingSleep | Out-Null
            $global:LoaAuditTestCtx.MaxRetry | Should -Be 7 -Because 'the second attempt saw 7 and put 7 back; a snapshot taken once would put back the 3 the first attempt found'
        }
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
    }

    Context 'the deadline and the not-before time' {
        It 'takes a wait that leaves exactly one whole second of the deadline' {
            Install-MutatingSetMock
            Install-ScriptedGraphMock @(@{ Status = 429; RetryAfter = 30 }, @{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddSeconds(31) }
            $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(30)
            $global:LoaAuditTestCounter.seen[1].ClientTimeout | Should -Be 1 -Because 'one whole second is left, so the request may start'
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
            Install-MutatingSetMock
            Install-ScriptedGraphMock @(@{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2).ToLocalTime(); NotBeforeUtc = $script:now.AddSeconds(45).ToLocalTime() }
            $r.Ok | Should -BeTrue; $global:LoaAuditTestSleeps | Should -Be @(45)
            $global:LoaAuditTestCounter.seen[0].ClientTimeout | Should -Be 75 -Because '120 s of deadline minus the 45 s wait'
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

    Context 'when the SDK request context cannot be read, set or restored' {
        It 'makes no request and fails closed when the context cannot be read: <Case>' -ForEach @(
            @{ Case = 'Get-MgRequestContext throws'; Mode = 'throw' }, @{ Case = 'Get-MgRequestContext returns nothing'; Mode = 'null' }
        ) {
            $global:LoaAuditTestCounter.mode = $Mode
            InModuleScope AuditLogCollection { Mock Get-MgRequestContext { if ($global:LoaAuditTestCounter.mode -eq 'throw') { throw 'the SDK is not loaded ZZ' }; $null } }
            Install-ScriptedGraphMock @(@{ Response = @{ ok = 1 } })
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeFalse; $r.Status | Should -Be 0
            $global:LoaAuditTestCounter.v | Should -Be 0 -Because 'a request that cannot run under the lowered context must not run at all'
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 0
            $global:LoaAuditTestSleeps.Count | Should -Be 0
            $r.Error | Should -Match '^[A-Za-z]+, status 0$' -Because 'even here Error is an exception type name and a status, nothing from the failure'
            $r.Error | Should -Not -Match 'ZZ'
        }
        It 'makes no request when lowering the context fails, and still puts back what it found' {
            Install-ScriptedGraphMock @(@{ Response = @{ ok = 1 } })
            $global:LoaAuditTestCounter.sets = 0
            InModuleScope AuditLogCollection { Mock Set-MgRequestContext { $global:LoaAuditTestCounter.sets++; if ($global:LoaAuditTestCounter.sets -eq 1) { throw 'cannot set ZZ' } } }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'u'; Deadline = $script:now.AddMinutes(2) }
            $r.Ok | Should -BeFalse; $r.Throttled | Should -BeFalse
            $global:LoaAuditTestCounter.v | Should -Be 0
            Should -Invoke Set-MgRequestContext -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $MaxRetry -eq 3 -and $RetryDelay -eq 3 -and $RetriesTimeLimit -eq 180 -and $ClientTimeout -eq 300 }
            $r.Error | Should -Not -Match 'ZZ'
        }
        It 'keeps the outcome and does not throw when the context cannot be restored, and logs one warning that names nothing' {
            Install-ScriptedGraphMock @(@{ Response = @{ ok = 1 } })
            Mock Write-Log {} -ModuleName AuditLogCollection
            $global:LoaAuditTestCounter.sets = 0
            InModuleScope AuditLogCollection { Mock Set-MgRequestContext { $global:LoaAuditTestCounter.sets++; if ($global:LoaAuditTestCounter.sets -eq 2) { throw 'cannot restore ZZ' } } }
            $r = Invoke-AuditRequest @{ Method = 'GET'; Uri = 'https://graph.example/secret-ZZ'; Deadline = $script:now.AddMinutes(2) }
            $r.Ok | Should -BeTrue; $r.Response.ok | Should -Be 1
            Should -Invoke Write-Log -ModuleName AuditLogCollection -Times 1 -Exactly -ParameterFilter { $Level -eq 'WARN' -and $Message -notmatch 'ZZ|graph\.example' }
        }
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
    It 'makes every Invoke-GraphWithRetry call from a function that also reads and sets the SDK request context' {
        $script:helperCalls.Count | Should -BeGreaterThan 0 -Because 'a pin over no call proves nothing'
        foreach ($call in $script:helperCalls) {
            $function = $call.Parent
            while ($null -ne $function -and $function -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $function = $function.Parent }
            ($null -ne $function) | Should -BeTrue -Because "the call on line $($call.Extent.StartLineNumber) must sit inside a function"
            @(& $script:commandsNamed $function 'Get-MgRequestContext').Count | Should -BeGreaterThan 0 -Because "$($function.Name) must snapshot the SDK request context"
            @(& $script:commandsNamed $function 'Set-MgRequestContext').Count | Should -BeGreaterThan 0 -Because "$($function.Name) must lower the SDK request context for the call"
        }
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
    It 'keeps Invoke-AuditLogRequest private' {
        (Get-Module AuditLogCollection).ExportedCommands.ContainsKey('Invoke-AuditLogRequest') | Should -BeFalse
        InModuleScope AuditLogCollection { [bool](Get-Command Invoke-AuditLogRequest -ErrorAction SilentlyContinue) } | Should -BeTrue -Because 'the pin must see the function it keeps private'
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
        @{ Path = 'a 429 on the first submission'; Ingestion = $true; Steps = @(@{ Status = 429; RetryAfter = 900 }); Names = @('throttled', 'powerapps', 'slice 0', 'status 429'); Submitted = $true; SkipReason = ''; Throttled = $true }
        @{ Path = 'a 503 on the first submission, retried to the wrapper''s limit'; Ingestion = $true; Steps = @(@{ Status = 503; RetryAfter = 0 }); Names = @('throttled', 'powerapps', 'slice 0', 'status 503'); Submitted = $true; SkipReason = ''; Throttled = $true }
        @{ Path = 'a 400 after the first acceptance'; Ingestion = $true; Steps = @(@{ IdPrefix = 'queryZZ-' }, @{ Status = 400; RetryAfter = 0 }); Names = @('flow', 'slice 0', 'status 400'); Submitted = $true; SkipReason = ''; Throttled = $false }
        @{ Path = 'an answer without a search id after the first acceptance'; Ingestion = $true; Steps = @(@{ IdPrefix = 'queryZZ-' }, @{ Response = @{ status = 'notStarted' } }); Names = @('flow', 'slice 0', 'no search id'); Submitted = $true; SkipReason = ''; Throttled = $false }
        @{ Path = 'a 429 after the first acceptance'; Ingestion = $true; Steps = @(@{ IdPrefix = 'queryZZ-' }, @{ Status = 429; RetryAfter = 900 }); Names = @('throttled', 'flow', 'slice 0', 'status 429'); Submitted = $true; SkipReason = ''; Throttled = $true }
    )

    BeforeEach {
        Reset-LoaAuditTestFixtures -Now $script:now; $script:warn = [System.Collections.Generic.List[string]]::new()
        $global:LoaAuditTestCounter.logs = [System.Collections.Generic.List[object]]::new()
        $global:LoaAuditTestCounter.console = [System.Collections.Generic.List[string]]::new()
        InModuleScope AuditLogCollection {
            Mock Get-MgRequestContext { $global:LoaAuditTestCtx }; Mock Set-MgRequestContext {}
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
        It 'returns the handle for <Period>: the window, the ingestion state and <Count> six-key slices, each holding the id its search was accepted with' -ForEach @(
            @{ Period = 'D7'; Days = 7; Count = 3 }, @{ Period = 'D30'; Days = 30; Count = 15 }, @{ Period = 'D90'; Days = 90; Count = 39 }
        ) {
            Install-ScriptedGraphMock @(@{ IdPrefix = 'query-' })
            $h = Start-AuditLogQueries -ReportPeriod $Period -Now $script:now -IngestionEnabled $true -SkippedWarnings $script:warn
            @($h.Keys | Sort-Object) | Should -Be @('IngestionEnabled', 'NotBeforeUtc', 'Pending', 'SkipReason', 'Slices', 'SubmitThrottled', 'Submitted', 'WindowDays', 'WindowEndUtc', 'WindowStartUtc' | Sort-Object)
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
            $script:warn[0] | Should -Match 'submit time budget'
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

AfterAll {
    Remove-LoaAuditTestFixtures
}
