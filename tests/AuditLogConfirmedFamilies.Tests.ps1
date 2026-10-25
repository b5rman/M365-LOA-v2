using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# AuditLogConfirmedFamilies.Tests.ps1 -- the confirming commit of the audit-log lane (owner go-ahead 2026-10-25: "Confirm the evidence we can use while keeping
# the unresolved parts unread").
#   * The collector's list confirms flow and copilot (the owner's probe runs of 2026-10-24 and 2026-10-25); powerapps stays off. The list's own pins live in
#     tests/AuditLogKeepSignals.Tests.ps1 and tests/OrchestratorGuards.Tests.ps1; here the SHIPPED list is threaded the way the orchestrator threads it.
#   * THE GUEST RULE (ledger T7): no probe has shown which key a guest's records carry, so a guest's ZERO is never read, in any family -- the stamper writes no
#     measured 0 for a guest and the two state helpers answer Unread -- while a guest's POSITIVE still counts.
#   * THE STUDIO HOLD (ledger OQ2): no probe has shown whose identity an autonomous Copilot Studio agent's run carries, so a positive agent-interaction count is
#     never read as use although copilot is confirmed, and the Power Platform clause answers Unread beside one. Its zero is not in doubt (no record names the
#     account, whichever identity an autonomous run carries) and is read as any zero. Agent authoring, Copilot and first-party agent interactions are not held.
#
# Every value that matters is pinned BY TYPE: a measured zero with -BeOfType [int], a blank as a [string] of length 0 (`'' | Should -Be 0` passes).
# Every fixture is synthetic (contoso.com). Mutants: ~/.claude/tools/mutants/AuditLogConfirmedFamilies.mutants.ps1.

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    $script:acUpn = 'testuser@contoso.com'

    function script:New-AcFamily {
        param([bool]$Complete = $true)
        return @{ Loaded = $true; Complete = $Complete; PipelineObserved = $true; DaysRead = 90; RecordCount = 1 }
    }

    # A TenantContext as the orchestrator threads it. -Confirmed 'shipped' threads the collector's real list ([string[]]@(Get-AuditLogConfirmedFamilies)).
    function script:New-AcTenant {
        param([hashtable]$Entry = @{}, $Confirmed = @('powerapps', 'flow', 'copilot'), [bool]$Coverage = $true)
        # Statement form on purpose: an if-EXPRESSION would enumerate the [string[]] into an [object[]].
        [string[]]$list = @($Confirmed)
        if ($Confirmed -is [string] -and $Confirmed -eq 'shipped') { [string[]]$list = @(Get-AuditLogConfirmedFamilies) }
        return @{
            AuditLogLoaded            = $true
            AuditLogComplete          = $true
            AuditLogWindowDays        = 90
            AuditLogDaysRead          = 90
            AuditLogProfile           = @{ $script:acUpn = $Entry }
            AuditLogFamilies          = @{ powerapps = (New-AcFamily); flow = (New-AcFamily); copilot = (New-AcFamily) }
            AuditLogIngestionEnabled  = $true
            AuditLogCoverageConfirmed = $Coverage
            AuditLogConfirmedFamilies = $list
        }
    }

    # A fresh context, guest or member, stamped ONCE through the real stamper (IsGuest is set first, as Build-UserContext sets it before the stamping).
    function script:New-AcContext {
        param($Tenant, [bool]$Guest = $false)
        $context = [UserContext]::new()
        $context.UPN = $script:acUpn
        $context.IsGuest = $Guest
        Set-AuditLogContextFields -Ctx $context -Upn $script:acUpn -Tenant $Tenant
        return $context
    }

    function script:Assert-AcBlank {
        param($Value, [string]$What)
        $Value | Should -BeOfType ([string]) -Because "$What is unread and must be the empty text, not a number"
        ([string]$Value).Length | Should -Be 0 -Because "$What is unread"
    }

    function script:Assert-AcInt {
        param($Value, [int]$Expected, [string]$What)
        $Value | Should -BeOfType ([int]) -Because "$What must be the number $Expected, not text"
        $Value | Should -Be $Expected -Because $What
    }
}

Describe 'The shipped list, threaded as the orchestrator threads it' {
    It 'confirms flow and copilot and not powerapps' {
        $tenant = New-AcTenant -Confirmed 'shipped'
        $tenant.AuditLogConfirmedFamilies.GetType().FullName | Should -Be 'System.String[]'
        Test-AuditLogFamilyConfirmed -Family flow -Tenant $tenant | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family copilot -Tenant $tenant | Should -BeTrue
        Test-AuditLogFamilyConfirmed -Family powerapps -Tenant $tenant | Should -BeFalse
    }
    It 'reads a member''s flow authoring, Copilot interaction, agent authoring and first-party agent interaction as a person at work' -ForEach @(
        @{ Name = 'flow authoring'; Entry = @{ FlowAuthoringEvents = 2 }; Phrase = '2 flow authoring events' }
        @{ Name = 'a Copilot interaction'; Entry = @{ CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true }; Phrase = '5 Copilot interactions' }
        @{ Name = 'agent authoring'; Entry = @{ AgentAuthoringEvents = 1 }; Phrase = '1 agent authoring event' }
        @{ Name = 'a first-party agent interaction'; Entry = @{ MicrosoftAgentInteractions = 6 }; Phrase = '6 interactions with Microsoft first-party agents' }
    ) {
        $tenant = New-AcTenant -Entry $Entry -Confirmed 'shipped' -Coverage $false
        $ctx = New-AcContext -Tenant $tenant
        $use = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
        $use | Should -BeOfType ([bool])
        $use | Should -BeTrue -Because "$Name of a confirmed family is a person at work"
        Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant | Should -Match ([regex]::Escape($Phrase))
    }
    It 'reads a Power Apps launch and a Copilot Studio agent interaction as nothing: powerapps is not confirmed and the agent interaction is held' -ForEach @(
        @{ Name = 'a Power Apps launch'; Entry = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2099-01-01T00:00:00Z' } }
        @{ Name = 'a Copilot Studio agent interaction'; Entry = @{ AgentInteractions = 4 } }
    ) {
        $tenant = New-AcTenant -Entry $Entry -Confirmed 'shipped' -Coverage $false
        $ctx = New-AcContext -Tenant $tenant
        $use = Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant
        $use | Should -BeOfType ([bool])
        $use | Should -BeFalse -Because "$Name changes no assessment"
        (Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant).Length | Should -Be 0
    }
}

Describe 'The guest rule -- a guest''s zero is never read, in any family; a guest''s positive still counts' {
    Context 'the stamper' {
        It 'writes a measured 0 for a member and the empty text for a guest, in every family (<Field>)' -ForEach @(
            @{ Field = 'PpAppLaunches' }
            @{ Field = 'PpAppsDistinct' }
            @{ Field = 'PpFlowAuthoringEvents' }
            @{ Field = 'PpAgentInteractions' }
            @{ Field = 'PpAgentAuthoringEvents' }
            @{ Field = 'CopilotInteractions' }
            @{ Field = 'MicrosoftAgentInteractions' }
            @{ Field = 'CopilotGroundedInteractions' }
            @{ Field = 'CopilotDaysActive' }
        ) {
            $tenant = New-AcTenant
            Assert-AcInt -Value (New-AcContext -Tenant $tenant).$Field -Expected 0 -What "CONTROL: the member's $Field"
            Assert-AcBlank -Value (New-AcContext -Tenant $tenant -Guest $true).$Field -What "the guest's $Field"
        }
        It 'writes no measured 0 prompt count for a guest whose interactions were all verified' {
            # A profile the collector can produce: interactions, every one identity-confirmed with message metadata, none of them a prompt.
            $tenant = New-AcTenant -Entry @{ CopilotInteractions = 2; CopilotPrompts = 0; CopilotPromptsVerified = $true }
            Assert-AcInt -Value (New-AcContext -Tenant $tenant).CopilotPrompts -Expected 0 -What 'CONTROL: the member''s prompt count'
            Assert-AcBlank -Value (New-AcContext -Tenant $tenant -Guest $true).CopilotPrompts -What 'the guest''s prompt count'
        }
        It 'keeps a guest''s positive counts' {
            $tenant = New-AcTenant -Entry @{ FlowAuthoringEvents = 2; CopilotInteractions = 5; AgentAuthoringEvents = 1 }
            $guest = New-AcContext -Tenant $tenant -Guest $true
            Assert-AcInt -Value $guest.PpFlowAuthoringEvents -Expected 2 -What 'the guest''s flow authoring'
            Assert-AcInt -Value $guest.CopilotInteractions -Expected 5 -What 'the guest''s Copilot interactions'
            Assert-AcInt -Value $guest.PpAgentAuthoringEvents -Expected 1 -What 'the guest''s agent authoring'
            Assert-AcBlank -Value $guest.PpAppLaunches -What 'the guest''s launch count beside them'
        }
    }
    Context 'the Power Platform clause' {
        It 'answers MeasuredZero for a member and Unread for a guest on a measurable tenant' {
            $tenant = New-AcTenant
            (Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant) -Tenant $tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'MeasuredZero' -Because 'CONTROL: the member'
            $answer = Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant -Guest $true) -Tenant $tenant -Families @('powerapps', 'flow') -Subject guest
            $answer.State | Should -BeExactly 'Unread'
            $answer.Absence.Length | Should -Be 0 -Because 'no absence is stated about a guest'
            $answer.Window.Length | Should -Be 0
        }
        It 'answers ObservedZero for a member and Unread for a guest without the coverage statement' {
            $tenant = New-AcTenant -Coverage $false
            (Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant) -Tenant $tenant -Families @('flow')).State | Should -BeExactly 'ObservedZero' -Because 'CONTROL: the member'
            (Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant -Guest $true) -Tenant $tenant -Families @('flow') -Subject guest).State | Should -BeExactly 'Unread'
        }
        It 'answers Positive for a guest the log shows authoring a flow' {
            $tenant = New-AcTenant -Entry @{ FlowAuthoringEvents = 2 }
            $answer = Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant -Guest $true) -Tenant $tenant -Families @('powerapps', 'flow') -Subject guest
            $answer.State | Should -BeExactly 'Positive'
            $answer.Use | Should -BeExactly '2 flow authoring events observed in the last 90 days'
        }
    }
    Context 'the Copilot use reader' {
        It 'answers MeasuredZero for a member and Unread for a guest on a measurable tenant' {
            $tenant = New-AcTenant
            (Get-AuditLogCopilotUse -Ctx (New-AcContext -Tenant $tenant) -Tenant $tenant).State | Should -BeExactly 'MeasuredZero' -Because 'CONTROL: the member'
            $answer = Get-AuditLogCopilotUse -Ctx (New-AcContext -Tenant $tenant -Guest $true) -Tenant $tenant
            $answer.State | Should -BeExactly 'Unread'
            ([string]$answer.Interactions).Length | Should -Be 0
        }
        It 'answers ObservedZero for a member and Unread for a guest without the coverage statement' {
            $tenant = New-AcTenant -Coverage $false
            (Get-AuditLogCopilotUse -Ctx (New-AcContext -Tenant $tenant) -Tenant $tenant).State | Should -BeExactly 'ObservedZero' -Because 'CONTROL: the member'
            (Get-AuditLogCopilotUse -Ctx (New-AcContext -Tenant $tenant -Guest $true) -Tenant $tenant).State | Should -BeExactly 'Unread'
        }
        It 'answers Positive for a guest the log shows using Copilot' {
            $tenant = New-AcTenant -Entry @{ CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true }
            $answer = Get-AuditLogCopilotUse -Ctx (New-AcContext -Tenant $tenant -Guest $true) -Tenant $tenant
            $answer.State | Should -BeExactly 'Positive'
            Assert-AcInt -Value $answer.Interactions -Expected 5 -What 'the guest''s interactions'
        }
    }
    Context 'who is a guest' {
        It 'is a real $true IsGuest and nothing else' -ForEach @(
            @{ Name = 'a guest [UserContext]'; Make = { $c = [UserContext]::new(); $c.IsGuest = $true; $c }; Expected = $true }
            @{ Name = 'a member [UserContext]'; Make = { [UserContext]::new() }; Expected = $false }
            @{ Name = 'an object without the property'; Make = { [pscustomobject]@{ UPN = 'a@contoso.com' } }; Expected = $false }
            @{ Name = 'the text True'; Make = { [pscustomobject]@{ IsGuest = 'True' } }; Expected = $false }
            @{ Name = 'the number 1'; Make = { [pscustomobject]@{ IsGuest = 1 } }; Expected = $false }
            @{ Name = '$null'; Make = { $null }; Expected = $false }
        ) {
            $subject = & $Make
            $verdict = InModuleScope Helpers -Parameters @{ Subject = $subject } { param($Subject) Test-AuditLogGuestAccount -Ctx $Subject }
            $verdict | Should -BeOfType ([bool])
            $verdict | Should -Be $Expected -Because $Name
        }
    }
}

Describe 'The Studio hold -- a Copilot Studio agent interaction is never read as use while copilot is confirmed; its zero is read as any zero' {
    It 'is the one held row of the metric table, and every row states its hold as a real [bool]' {
        $rows = @(InModuleScope Helpers { $script:AuditLogUseMetrics })
        $rows.Count | Should -Be 6 -Because 'non-vacuity: the six metrics'
        foreach ($row in $rows) { $row.Held | Should -BeOfType ([bool]) -Because "$($row.Name) states its hold as a real [bool]" }
        @($rows | Where-Object { $_.Held } | ForEach-Object { $_.Name }) | Should -Be @('PpAgentInteractions')
    }
    It 'keeps a positive count on the context but never reads it: no eligible positive, no human use, no item' {
        $tenant = New-AcTenant -Entry @{ AgentInteractions = 4 }
        $ctx = New-AcContext -Tenant $tenant
        Assert-AcInt -Value $ctx.PpAgentInteractions -Expected 4 -What 'the retained agent-interaction count'
        @(InModuleScope Helpers -Parameters @{ Ctx = $ctx; Tenant = $tenant } { param($Ctx, $Tenant) Get-AuditLogEligiblePositives -Ctx $Ctx -Tenant $Tenant }).Count | Should -Be 0
        Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant | Should -BeFalse
        (Get-AuditLogUseItem -Ctx $ctx -Tenant $tenant).Length | Should -Be 0
    }
    It 'CONTROL: an agent authoring event of the same family is read' {
        $tenant = New-AcTenant -Entry @{ AgentAuthoringEvents = 1 }
        $ctx = New-AcContext -Tenant $tenant
        @(InModuleScope Helpers -Parameters @{ Ctx = $ctx; Tenant = $tenant } { param($Ctx, $Tenant) Get-AuditLogEligiblePositives -Ctx $Ctx -Tenant $Tenant } | ForEach-Object Metric) | Should -Be @('PpAgentAuthoringEvents')
        Test-AuditLogHumanUse -Ctx $ctx -Tenant $tenant | Should -BeTrue
    }
    It 'stamps its zero as a measured 0, like its family''s other counts: a zero is not in doubt' {
        $ctx = New-AcContext -Tenant (New-AcTenant)
        Assert-AcInt -Value $ctx.PpAgentInteractions -Expected 0 -What 'the held agent-interaction count'
        Assert-AcInt -Value $ctx.PpAgentAuthoringEvents -Expected 0 -What 'CONTROL: agent authoring'
    }
    It 'leaves the clause Unread beside a held positive wherever copilot is requested (<Name>), and MeasuredZero where every count is zero' -ForEach @(
        @{ Name = 'copilot alone'; Families = @('copilot') }
        @{ Name = 'the three families (050''s note, 283''s card)'; Families = @('powerapps', 'flow', 'copilot') }
    ) {
        $held = New-AcTenant -Entry @{ AgentInteractions = 4 }
        $answer = Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $held) -Tenant $held -Families $Families
        $answer.State | Should -BeExactly 'Unread'
        $answer.Absence.Length | Should -Be 0 -Because 'no absence of agent events is stated beside an agent interaction that is not read'
        $answer.Use.Length | Should -Be 0 -Because 'and no use is named either'
        $quiet = New-AcTenant
        (Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $quiet) -Tenant $quiet -Families $Families).State | Should -BeExactly 'MeasuredZero' -Because 'CONTROL: every count zero on a measurable tenant'
    }
    It 'CONTROL: the clause over powerapps and flow alone answers MeasuredZero beside a held positive (the held metric is not requested)' {
        $tenant = New-AcTenant -Entry @{ AgentInteractions = 4 }
        (Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant) -Tenant $tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'MeasuredZero'
    }
    It 'answers Positive on an agent authoring event and names only it, beside a held agent interaction' {
        $tenant = New-AcTenant -Entry @{ AgentAuthoringEvents = 1; AgentInteractions = 4 }
        $answer = Get-PowerPlatformUseClause -Ctx (New-AcContext -Tenant $tenant) -Tenant $tenant -Families @('copilot')
        $answer.State | Should -BeExactly 'Positive'
        $answer.Use | Should -BeExactly '1 agent authoring event observed in the last 90 days'
    }
}
