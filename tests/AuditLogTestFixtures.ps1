# AuditLogTestFixtures.ps1 -- shared test fixtures for the audit-log collector's containers.
# Dot-source it from a container's BeforeAll:   . "$PSScriptRoot\AuditLogTestFixtures.ps1"
# Not a container (the suite runner collects *.Tests.ps1 only). Every function a MODULE-SCOPE mock may call is
# declared GLOBAL, because a test-script function is not visible to a mock body evaluated in module scope
# (tests/AuditLogHarness.Tests.ps1, H2). Every fixture a module-scope mock READS is a $global: for the same reason
# (H1). Call Remove-LoaAuditTestFixtures from the container's last AfterAll.

# The error shape Helpers' Invoke-GraphWithRetry reads: $_.Exception.Response.StatusCode (cast to int) and
# $_.Exception.Response.Headers as Key/Value pairs (H3).
function global:New-LoaAuditTestGraphError {
    param([int]$Status, [int]$RetryAfter = 0)
    $resp = [System.Net.Http.HttpResponseMessage]::new([System.Net.HttpStatusCode]$Status)
    if ($RetryAfter -gt 0) { [void]$resp.Headers.TryAddWithoutValidation('Retry-After', "$RetryAfter") }
    [Microsoft.PowerShell.Commands.HttpResponseException]::new("HTTP $Status (test)", $resp)
}

# A stateful double with the real Microsoft.Graph.Authentication RequestContext's members and types (H4, H5).
function global:New-LoaAuditTestRequestContext {
    [pscustomobject]@{ MaxRetry = 3; RetryDelay = 3; RetriesTimeLimit = [timespan]::FromMinutes(3); ClientTimeout = [timespan]::FromMinutes(5) }
}

# The fixtures module-scope mocks read, reset by Reset-LoaAuditTestFixtures in each Describe's BeforeEach.
function global:Reset-LoaAuditTestFixtures {
    param([datetime]$Now)
    $global:LoaAuditTestCtx = New-LoaAuditTestRequestContext
    $global:LoaAuditTestCounter = @{ v = 0 }
    $global:LoaAuditTestClock = @{ T = $Now }
    $global:LoaAuditTestSleeps = [System.Collections.Generic.List[int]]::new()
    $global:LoaAuditTestFake = @{ Queries = @{}; Records = @{}; Posts = 0; PostedBodies = [System.Collections.Generic.List[object]]::new() }
}

# The fake clock and the advancing sleep, as scriptblocks that read the globals (usable anywhere).
$global:LoaAuditTestTick = { $global:LoaAuditTestClock.T }
$global:LoaAuditTestAdvance = { param($s) $global:LoaAuditTestSleeps.Add([int]$s); $global:LoaAuditTestClock.T = $global:LoaAuditTestClock.T.AddSeconds($s) }

function global:Remove-LoaAuditTestFixtures {
    foreach ($f in 'New-LoaAuditTestGraphError', 'New-LoaAuditTestRequestContext', 'Reset-LoaAuditTestFixtures', 'Remove-LoaAuditTestFixtures') {
        # The plain Function:\<name> path is the form that removes a global function; Function:\global:<name> removes nothing (measured 2026-10-18).
        Remove-Item "Function:\$f" -ErrorAction SilentlyContinue
    }
    foreach ($v in 'LoaAuditTestCtx', 'LoaAuditTestCounter', 'LoaAuditTestClock', 'LoaAuditTestSleeps', 'LoaAuditTestFake', 'LoaAuditTestTick', 'LoaAuditTestAdvance') {
        Remove-Variable -Name $v -Scope Global -ErrorAction SilentlyContinue
    }
}
