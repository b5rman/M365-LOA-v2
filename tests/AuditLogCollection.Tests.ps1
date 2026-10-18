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

BeforeAll {
    . "$PSScriptRoot\AuditLogTestFixtures.ps1"
    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:now = [datetime]::new(2026, 10, 18, 12, 0, 0, [DateTimeKind]::Utc)
    # A Graph auditLogRecord shaped as Invoke-MgGraphRequest returns it (checked against Microsoft.Graph.Authentication
    # 2.36.1): a case-insensitive Hashtable whose createdDateTime is a [datetime] of Kind Utc and whose auditData is a nested
    # Hashtable. Called from test code only, so a script-scope function is enough (no module-scope mock reads it).
    function script:New-AuditRecord([string]$Id, [string]$Op, [string]$Upn, [datetime]$At, [hashtable]$Data = @{}, [string]$UserType = 'regular') {
        @{ id = $Id; createdDateTime = $At.ToUniversalTime(); operation = $Op; userPrincipalName = $Upn; userType = $UserType; service = 'Test'; auditData = $Data }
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
    It 'reads createdDateTime as a UTC or zone-less datetime or as ISO text, always as UTC, and an unreadable one only costs the date' {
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

AfterAll {
    Remove-LoaAuditTestFixtures
}
