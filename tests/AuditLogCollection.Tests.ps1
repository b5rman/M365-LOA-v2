using module ..\modules\Classes.psm1
# AuditLogCollection.Tests.ps1 -- Pester tests for modules/AuditLogCollection.psm1 (the audit-log collector).
# Each Describe covers one function of the module.
#
# Fixture protocol shared by every audit-log container: dot-source tests/AuditLogTestFixtures.ps1 in BeforeAll, call
# Reset-LoaAuditTestFixtures in the BeforeEach of any Describe that touches a mock, and call Remove-LoaAuditTestFixtures
# in the last AfterAll.
#
# ONE top-level BeforeAll and ONE top-level AfterAll, deliberately: Pester 5.7.1 keeps only the LAST top-level BeforeAll
# and only the LAST top-level AfterAll of a container (measured 2026-10-18 with a two-block spike: the first BeforeAll's
# variables were not visible and the first AfterAll never ran). Whatever several Describes share therefore belongs INSIDE
# the two blocks of this file, or in a Describe-level block.

BeforeAll {
    . "$PSScriptRoot\AuditLogTestFixtures.ps1"
    Import-Module Microsoft.Graph.Authentication -ErrorAction Stop
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:now = [datetime]::new(2026, 10, 18, 12, 0, 0, [DateTimeKind]::Utc)
}

Describe 'Get-AuditLogWindow' {
    It 'maps <Period> to <Days> days ending now' -ForEach @(
        @{ Period = 'D7'; Days = 7 }, @{ Period = 'D30'; Days = 30 }, @{ Period = 'D90'; Days = 90 }, @{ Period = 'D180'; Days = 180 }
    ) {
        $w = Get-AuditLogWindow -ReportPeriod $Period -Now $script:now
        $w.WindowDays | Should -Be $Days; $w.EndUtc | Should -Be $script:now; $w.StartUtc | Should -Be $script:now.AddDays(-$Days)
    }
    It 'caps an unknown or longer token at 180 days and defaults a blank one to 90' {
        (Get-AuditLogWindow -ReportPeriod 'D365' -Now $script:now).WindowDays | Should -Be 180
        (Get-AuditLogWindow -ReportPeriod '' -Now $script:now).WindowDays | Should -Be 90
    }
}
Describe 'Get-AuditLogSlices' {
    It 'cuts <Days> days into <Count> disjoint 7-day slices that tile the window' -ForEach @(
        @{ Days = 7; Count = 1 }, @{ Days = 30; Count = 5 }, @{ Days = 90; Count = 13 }, @{ Days = 180; Count = 26 }
    ) {
        $w = Get-AuditLogWindow -ReportPeriod "D$Days" -Now $script:now
        $s = @(Get-AuditLogSlices -Window $w)
        $s.Count | Should -Be $Count; $s[0].StartUtc | Should -Be $w.StartUtc; $s[-1].EndUtc | Should -Be $w.EndUtc
        for ($i = 1; $i -lt $s.Count; $i++) { $s[$i].StartUtc | Should -Be $s[$i-1].EndUtc }
        ($s | ForEach-Object { ($_.EndUtc - $_.StartUtc).TotalDays } | Measure-Object -Sum).Sum | Should -Be $Days
    }
}
Describe 'Get-AuditLogQueryBody' {
    BeforeAll { $script:slice = @{ Index = 0; StartUtc = $script:now.AddDays(-7); EndUtc = $script:now } }
    It 'filters the powerapps family by record type powerAppsApp with ISO UTC bounds' {
        $b = Get-AuditLogQueryBody -Family 'powerapps' -Slice $script:slice
        $b.recordTypeFilters | Should -Be @('powerAppsApp'); $b.ContainsKey('operationFilters') | Should -BeFalse
        $b.filterStartDateTime | Should -Be '2026-10-11T12:00:00Z'; $b.filterEndDateTime | Should -Be '2026-10-18T12:00:00Z'
    }
    It 'filters the flow family by record type microsoftFlow' { (Get-AuditLogQueryBody -Family 'flow' -Slice $script:slice).recordTypeFilters | Should -Be @('microsoftFlow') }
    It 'filters the copilot family by the six operations and no record type' {
        $b = Get-AuditLogQueryBody -Family 'copilot' -Slice $script:slice
        $b.operationFilters | Should -Be @('CopilotInteraction','BotCreate','BotUpdateOperation-BotPublish','BotUpdateOperation-BotShare','BotComponentCreate','BotComponentUpdate')
        $b.ContainsKey('recordTypeFilters') | Should -BeFalse
    }
    It 'rejects an unknown family' { { Get-AuditLogQueryBody -Family 'x' -Slice $script:slice } | Should -Throw }
    It 'names the query without any tenant or user value' { (Get-AuditLogQueryBody -Family 'flow' -Slice $script:slice).displayName | Should -Be 'LOA flow 2026-10-11' }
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

AfterAll {
    Remove-LoaAuditTestFixtures
}
