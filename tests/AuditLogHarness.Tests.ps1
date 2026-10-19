# Executable harness for the audit-log lane's test mechanics (PR 1, Task 1).
# Proves, on the installed Pester and Graph SDK, every mechanic the later tasks' tests rely on, so a version change
# that breaks one fails HERE with a named cause instead of as a confusing failure in a collector test.
# Self-contained: an in-memory module for the scope checks, the repo's Helpers for the error-shape check.

BeforeAll {
    $script:repoRoot = if ($env:LOA_HARNESS_ROOT) { $env:LOA_HARNESS_ROOT } else { (Resolve-Path "$PSScriptRoot\..").Path }
    Import-Module (Join-Path $script:repoRoot 'modules\Helpers.psm1') -Force -DisableNameChecking

    # A throwaway module with one internal function and one exported caller: the smallest shape that shows how a
    # module-scope mock resolves the names in its body.
    $script:harnessModule = New-Module -Name LoaAuditHarnessMod -ScriptBlock {
        function Get-HarnessThing { 'real' }
        function Use-HarnessThing { Get-HarnessThing }
        Export-ModuleMember -Function Use-HarnessThing
    } | Import-Module -Force -PassThru

    function script:Get-ScriptScopeValue { 'script-scope' }

    # The shared fixtures: the GLOBAL error factory and request-context double (proven below).
    . "$PSScriptRoot\AuditLogTestFixtures.ps1"

    $script:hasGraphAuth = [bool](Get-Module -ListAvailable -Name Microsoft.Graph.Authentication)
    if (-not (Get-Command Invoke-MgGraphRequest -ErrorAction SilentlyContinue)) {
        # Pinned like pester.yml and the suite runner: a by-name import loads a newer installed SDK beside the pin.
        if ($script:hasGraphAuth) { Import-Module Microsoft.Graph.Authentication -RequiredVersion 2.36.1 -ErrorAction Stop }
        else { function global:Invoke-MgGraphRequest { param($Method, $Uri, $Body, $ContentType, $OutputFilePath, $OutputType, $Headers) } }
    }
}

AfterAll {
    Remove-Module LoaAuditHarnessMod -ErrorAction SilentlyContinue
    Remove-LoaAuditTestFixtures
    Remove-Variable -Name LoaAuditHarnessValue -Scope Global -ErrorAction SilentlyContinue
}

Describe 'Harness H1: mock lifetime under InModuleScope (Pester 5.7.1)' {
    It 'a mock that reads a block PARAMETER returns null once the InModuleScope block has returned' {
        InModuleScope LoaAuditHarnessMod -Parameters @{ v = 'from-param' } { param($v) Mock Get-HarnessThing { $v } }
        Use-HarnessThing | Should -BeNullOrEmpty
    }
    It 'the same mock answers when it is used inside the same block' {
        $r = InModuleScope LoaAuditHarnessMod -Parameters @{ v = 'from-param' } { param($v) Mock Get-HarnessThing { $v }; Use-HarnessThing }
        $r | Should -Be 'from-param'
    }
    It 'a mock that reads a GLOBAL survives the block and sees later changes to it' {
        $global:LoaAuditHarnessValue = 'from-global'
        InModuleScope LoaAuditHarnessMod { Mock Get-HarnessThing { $global:LoaAuditHarnessValue } }
        Use-HarnessThing | Should -Be 'from-global'
        $global:LoaAuditHarnessValue = 'changed'
        Use-HarnessThing | Should -Be 'changed'
    }
    Context 'installed from BeforeEach' {
        BeforeEach { $global:LoaAuditHarnessValue = 'before-each'; InModuleScope LoaAuditHarnessMod { Mock Get-HarnessThing { $global:LoaAuditHarnessValue } } }
        It 'the It sees the BeforeEach mock' { Use-HarnessThing | Should -Be 'before-each' }
    }
    It '$script: inside InModuleScope is the module''s scope, not the test script''s' {
        $script:harnessMarker = 'test-script'
        InModuleScope LoaAuditHarnessMod { $script:harnessMarker } | Should -BeNullOrEmpty
    }
}

Describe 'Harness H2: function visibility from a module-scope mock' {
    It 'a test-script function is NOT visible to a module-scope mock' {
        InModuleScope LoaAuditHarnessMod { Mock Get-HarnessThing { Get-ScriptScopeValue } }
        { Use-HarnessThing } | Should -Throw -ExpectedMessage '*Get-ScriptScopeValue*'
    }
    It 'a global function IS visible to a module-scope mock' {
        InModuleScope LoaAuditHarnessMod { Mock Get-HarnessThing { (New-LoaAuditTestGraphError 503).GetType().Name } }
        Use-HarnessThing | Should -Be 'HttpResponseException'
    }
}

Describe 'Harness H3: the error factory produces the shape Invoke-GraphWithRetry reads' {
    BeforeEach { Mock Write-Log {} -ModuleName Helpers; Mock Write-Host {} -ModuleName Helpers; Mock Start-Sleep {} -ModuleName Helpers }
    It 'carries the status code and the Retry-After header as Key/Value pairs' {
        $e = New-LoaAuditTestGraphError 429 30
        [int]$e.Response.StatusCode | Should -Be 429
        $h = $e.Response.Headers | Where-Object { $_.Key -eq 'Retry-After' }
        [int]($h.Value | Select-Object -First 1) | Should -Be 30
    }
    It 'Invoke-GraphWithRetry waits the factory''s Retry-After and then succeeds' {
        $global:LoaAuditHarnessValue = 0
        Mock Invoke-MgGraphRequest { $global:LoaAuditHarnessValue++; if ($global:LoaAuditHarnessValue -eq 1) { throw (New-LoaAuditTestGraphError 429 30) }; @{ ok = 1 } } -ModuleName Helpers
        (Invoke-GraphWithRetry -Method GET -Uri 'https://graph.example/x' -MaxRetries 1).ok | Should -Be 1
        Should -Invoke Start-Sleep -ModuleName Helpers -Times 1 -Exactly -ParameterFilter { $Seconds -eq 30 }
    }
    It 'Invoke-GraphWithRetry -MaxRetries 0 makes one attempt and rethrows a retryable error' {
        $global:LoaAuditHarnessValue = 0
        Mock Invoke-MgGraphRequest { $global:LoaAuditHarnessValue++; throw (New-LoaAuditTestGraphError 503) } -ModuleName Helpers
        { Invoke-GraphWithRetry -Method GET -Uri 'https://graph.example/x' -MaxRetries 0 } | Should -Throw
        $global:LoaAuditHarnessValue | Should -Be 1
        Should -Invoke Start-Sleep -ModuleName Helpers -Times 0
    }
    It 'a 403 is rethrown at once whatever MaxRetries is' {
        Mock Invoke-MgGraphRequest { throw (New-LoaAuditTestGraphError 403) } -ModuleName Helpers
        { Invoke-GraphWithRetry -Method GET -Uri 'https://graph.example/x' -MaxRetries 5 } | Should -Throw
        Should -Invoke Start-Sleep -ModuleName Helpers -Times 0
    }
}

Describe 'Harness H4: the real Graph SDK request context (Microsoft.Graph.Authentication)' {
    # NO skip path: -Skip:() is evaluated at DISCOVERY, before BeforeAll runs, so a run-time flag would skip these
    # checks silently on every host. The SDK is required (CI installs 2.36.1, pester.yml); a missing module fails the
    # container with a named cause.
    BeforeAll {
        # Pinned like pester.yml and the suite runner: a by-name import loads a newer installed SDK beside the pin.
        Import-Module Microsoft.Graph.Authentication -RequiredVersion 2.36.1 -ErrorAction Stop
        $c = Get-MgRequestContext
        $script:origSdk = @{ MaxRetry = [int]$c.MaxRetry; RetryDelay = [int]$c.RetryDelay; RetriesTimeLimit = [int]$c.RetriesTimeLimit.TotalSeconds; ClientTimeout = [int]$c.ClientTimeout.TotalSeconds }
    }
    AfterAll {
        Set-MgRequestContext -MaxRetry $script:origSdk.MaxRetry -RetryDelay $script:origSdk.RetryDelay -RetriesTimeLimit $script:origSdk.RetriesTimeLimit -ClientTimeout $script:origSdk.ClientTimeout | Out-Null
    }
    It 'runs against the Graph Authentication version this evidence was verified on (2.36.1)' {
        (Get-Module Microsoft.Graph.Authentication).Version.ToString() | Should -Be '2.36.1' -Because 'the SDK facts below are version-sensitive: a new version must be re-verified before this pin moves'
    }
    It 'Get-MgRequestContext returns the one mutable object Set-MgRequestContext changes' {
        $c = Get-MgRequestContext
        Set-MgRequestContext -ClientTimeout 42 | Out-Null
        $c.ClientTimeout.TotalSeconds | Should -Be 42
        [object]::ReferenceEquals($c, (Get-MgRequestContext)) | Should -BeTrue
    }
    It 'durations are TimeSpan on the object and Int32 on the setter; a TimeSpan passed back fails to bind' {
        $c = Get-MgRequestContext
        $c.ClientTimeout | Should -BeOfType [timespan]; $c.RetriesTimeLimit | Should -BeOfType [timespan]
        $p = (Get-Command Set-MgRequestContext).Parameters
        foreach ($n in 'MaxRetry', 'RetryDelay', 'RetriesTimeLimit', 'ClientTimeout') { $p[$n].ParameterType | Should -Be ([int]) }
        { Set-MgRequestContext -ClientTimeout $c.ClientTimeout } | Should -Throw -ExceptionType ([System.Management.Automation.ParameterBindingException])
    }
    It 'a scalar snapshot taken BEFORE lowering restores the exact original values' {
        $c = Get-MgRequestContext
        $snap = @{ MaxRetry = [int]$c.MaxRetry; RetryDelay = [int]$c.RetryDelay; RetriesTimeLimit = [int]$c.RetriesTimeLimit.TotalSeconds; ClientTimeout = [int]$c.ClientTimeout.TotalSeconds }
        try { Set-MgRequestContext -MaxRetry 0 -RetriesTimeLimit 0 -ClientTimeout 7 | Out-Null; $c.MaxRetry | Should -Be 0 }
        finally { Set-MgRequestContext -MaxRetry $snap.MaxRetry -RetryDelay $snap.RetryDelay -RetriesTimeLimit $snap.RetriesTimeLimit -ClientTimeout $snap.ClientTimeout | Out-Null }
        $c.MaxRetry | Should -Be $snap.MaxRetry; [int]$c.ClientTimeout.TotalSeconds | Should -Be $snap.ClientTimeout; [int]$c.RetriesTimeLimit.TotalSeconds | Should -Be $snap.RetriesTimeLimit
    }
}

Describe 'Harness H5: the request-context double is faithful to the real object' {
    It 'has the real object''s four members with the real types' {
        $d = New-LoaAuditTestRequestContext
        $d.MaxRetry | Should -BeOfType [int]; $d.RetryDelay | Should -BeOfType [int]
        $d.ClientTimeout | Should -BeOfType [timespan]; $d.RetriesTimeLimit | Should -BeOfType [timespan]
    }
}
