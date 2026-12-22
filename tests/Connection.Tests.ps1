# Connection.Tests.ps1 -- the Graph report-settings PATCH has no response body, and every report-settings request
# (the unhide GET and PATCH in Connect-LOA, the close-out reads and restore PATCH) goes through Invoke-GraphWithRetry, never the
# raw SDK cmdlet. Restore-LOAPrivacySetting answers $true only after a read showed displayConcealedNames = true.

BeforeAll {
    $script:connectionModulePath = Join-Path $PSScriptRoot '..\modules\Connection.psm1'
    $script:reportSettingsUri = 'https://graph.microsoft.com/v1.0/admin/reportSettings'
    Import-Module (Join-Path $PSScriptRoot '..\modules\Helpers.psm1') -Force -DisableNameChecking
    Import-Module $script:connectionModulePath -Force
    $script:connectionModule = Get-Module Connection
    # CI may have no Graph SDK installed. Keep fail-closed stand-ins private to the
    # module under test so Pester can replace them without adding global functions.
    & $script:connectionModule {
        $script:task16GraphStubCommands = [System.Collections.Generic.List[string]]::new()
        $script:task16GraphRequestCalls = [System.Collections.Generic.List[string]]::new()
        $script:task16GraphConcealed = $false
        $script:task16GraphPatchMode = 'Unexpected'
        foreach ($command in 'Connect-MgGraph', 'Get-MgContext', 'Get-MgOrganization', 'Invoke-MgGraphRequest') {
            if (-not (Get-Command -Name $command -ErrorAction SilentlyContinue)) {
                $stub = switch ($command) {
                    'Connect-MgGraph' { {} }
                    'Get-MgContext' { { [pscustomobject]@{ TenantId = 'contoso-tenant' } } }
                    'Get-MgOrganization' { { [pscustomobject]@{ DisplayName = 'Contoso' } } }
                    'Invoke-MgGraphRequest' {
                        {
                            # Declares every parameter a production call passes, so a Pester mock of this stand-in can read $Uri in a -ParameterFilter.
                            param([string]$Method, [string]$Uri, [string]$Body, [string]$ContentType)
                            [void]$script:task16GraphRequestCalls.Add($Method)
                            if ($Method -eq 'GET') { return @{ displayConcealedNames = $script:task16GraphConcealed } }
                            if ($Method -eq 'PATCH' -and $script:task16GraphPatchMode -eq 'Null') { return ,$null }
                            if ($Method -eq 'PATCH' -and $script:task16GraphPatchMode -eq 'Throw') { throw 'simulated PATCH failure' }
                            throw "Unexpected Graph SDK stub invocation: $Method"
                        }
                    }
                }
                Set-Item -Path "Function:script:$command" -Value $stub
                [void]$script:task16GraphStubCommands.Add($command)
            }
        }
    }
    $script:usingGraphStubs = [bool](& $script:connectionModule { $script:task16GraphStubCommands.Contains('Invoke-MgGraphRequest') })

    function script:Set-ConnectionGraphStubResponse {
        param([Parameter(Mandatory)][bool]$Concealed, [Parameter(Mandatory)][ValidateSet('Null', 'Throw', 'Unexpected')][string]$PatchMode)
        & $script:connectionModule {
            param($Concealed, $PatchMode)
            $script:task16GraphRequestCalls.Clear()
            $script:task16GraphConcealed = $Concealed
            $script:task16GraphPatchMode = $PatchMode
        } $Concealed $PatchMode
    }

    function script:Assert-ConnectionGraphCallCount {
        param([Parameter(Mandatory)][string]$Method, [Parameter(Mandatory)][int]$Expected)
        if ($script:usingGraphStubs) {
            $calls = @(& $script:connectionModule { $script:task16GraphRequestCalls.ToArray() })
            @($calls | Where-Object { $_ -eq $Method }).Count | Should -Be $Expected
        } else {
            $expectedMethod = $Method
            Should -Invoke -ModuleName Connection -CommandName Invoke-MgGraphRequest -ParameterFilter { $Method -eq $expectedMethod } -Times $Expected -Exactly
        }
    }

    # The PATCH body as the tenant reads it: a JSON object whose only member is displayConcealedNames, a real boolean of the wanted value.
    function script:Test-ReportSettingsBody {
        param([string]$Body, [bool]$Concealed)
        try { $parsed = $Body | ConvertFrom-Json -ErrorAction Stop } catch { return $false }
        $members = @($parsed.PSObject.Properties.Name)
        return ($members.Count -eq 1 -and $members[0] -ceq 'displayConcealedNames' -and $parsed.displayConcealedNames -is [bool] -and $parsed.displayConcealedNames -eq $Concealed)
    }

    # Connect-LOA's result once it reached the privacy check: ONE hashtable (no null item rode ahead of it) holding a real Boolean.
    function script:Assert-ConnectionResult {
        param($Result, [bool]$PrivacyChanged, [bool]$UnhideSent)
        @($Result).Count | Should -Be 1 -Because 'a null pipeline item must not ride ahead of the connection hashtable'
        $Result[0].ContainsKey('PrivacyUnhideSent') | Should -BeTrue
        $Result[0]['PrivacyUnhideSent'] | Should -BeOfType [bool]
        $Result[0]['PrivacyUnhideSent'] | Should -Be $UnhideSent
        $Result[0] | Should -BeOfType [hashtable]
        $Result[0].ContainsKey('PrivacyChanged') | Should -BeTrue
        $Result[0]['PrivacyChanged'] | Should -BeOfType [bool]
        $Result[0]['PrivacyChanged'] | Should -Be $PrivacyChanged
    }

    # Restore-LOAPrivacySetting's result: exactly ONE value, a real Boolean.
    function script:Assert-RestoreResult {
        param($Result, [bool]$Expected)
        @($Result).Count | Should -Be 1 -Because 'the function returns the Boolean and nothing else'
        $Result[0] | Should -BeOfType [bool]
        $Result[0] | Should -Be $Expected
    }

    # What went through Invoke-GraphWithRetry and what did not: the GET and PATCH counts, the PATCH's URI, content type and body, every call accounted for,
    # and no raw SDK request for report settings from the Connection module.
    function script:Assert-ReportSettingsRequests {
        param([Parameter(Mandatory)][int]$Get, [Parameter(Mandatory)][int]$Patch, [bool]$PatchConcealed = $false)
        $expectedUri = $script:reportSettingsUri
        $expectedConcealed = $PatchConcealed
        Should -Invoke -ModuleName Connection -CommandName Invoke-GraphWithRetry -ParameterFilter { $Method -eq 'GET' -and $Uri -eq $expectedUri } -Times $Get -Exactly
        Should -Invoke -ModuleName Connection -CommandName Invoke-GraphWithRetry -ParameterFilter { $Method -eq 'PATCH' -and $Uri -eq $expectedUri -and $ContentType -eq 'application/json' -and (Test-ReportSettingsBody -Body $Body -Concealed $expectedConcealed) } -Times $Patch -Exactly
        Should -Invoke -ModuleName Connection -CommandName Invoke-GraphWithRetry -Times ($Get + $Patch) -Exactly
        Should -Invoke -ModuleName Connection -CommandName Invoke-MgGraphRequest -ParameterFilter { $Uri -like '*reportSettings*' } -Times 0 -Exactly
    }

    # The commands of one name (a module-qualified spelling counts as that name) that carry an argument naming reportSettings.
    function script:Get-ReportSettingsCommands {
        param(
            [Parameter(Mandatory)][System.Management.Automation.Language.Ast]$Ast,
            [Parameter(Mandatory)][string]$CommandName
        )
        $isString = { param($node) $node -is [System.Management.Automation.Language.StringConstantExpressionAst] -or $node -is [System.Management.Automation.Language.ExpandableStringExpressionAst] }
        foreach ($command in $Ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)) {
            $name = $command.GetCommandName()
            if (-not $name -or $name.Substring($name.LastIndexOf('\') + 1) -ne $CommandName) { continue }
            $named = $false
            foreach ($element in @($command.CommandElements | Select-Object -Skip 1)) {
                foreach ($literal in $element.FindAll($isString, $true)) { if ($literal.Value -match 'reportSettings') { $named = $true } }
            }
            if ($named) { $command }
        }
    }
}

AfterAll {
    & $script:connectionModule {
        foreach ($command in @($script:task16GraphStubCommands)) {
            Remove-Item -Path "Function:script:$command" -Force -ErrorAction SilentlyContinue
        }
        Remove-Variable -Name task16GraphStubCommands -Scope Script -ErrorAction SilentlyContinue
        Remove-Variable -Name task16GraphRequestCalls, task16GraphConcealed, task16GraphPatchMode -Scope Script -ErrorAction SilentlyContinue
    }
    Remove-Module Connection -ErrorAction SilentlyContinue
    Remove-Module Helpers -ErrorAction SilentlyContinue
}

Describe 'Connect-LOA report privacy update' {
    BeforeEach {
        InModuleScope Connection {
            Mock Write-Log {}
            Mock Get-Module { [pscustomobject]@{ Name = $Name; Version = [version]'2.36.1' } }
            Mock Import-Module {}
            Mock Start-Sleep {}
            # Connect-LOA reaches Graph through Invoke-GraphWithRetry, which calls the SDK from Helpers' own scope, where the SDK stand-ins of these
            # three tests are not visible. Forward the helper to them, so each test still drives the SDK-level outcome it names. That the requests
            # DO go through the helper is pinned by the next Describe and by the AST Describe, not here.
            Mock Invoke-GraphWithRetry { Invoke-MgGraphRequest @PesterBoundParameters }
        }
        if (-not $script:usingGraphStubs) {
            InModuleScope Connection {
                Mock Connect-MgGraph {}
                Mock Get-MgContext { [pscustomobject]@{ TenantId = 'contoso-tenant' } }
                Mock Get-MgOrganization { [pscustomobject]@{ DisplayName = 'Contoso' } }
            }
        }

        $script:connectionParams = @{
            SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $false
            ClientId = 'app-id'; TenantId = 'contoso-tenant'; CertificateThumbprint = 'thumbprint'
            CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
        }
    }

    It 'hidden membership consent status is nonfatal and session-specific for <Case>' -ForEach @(
        @{Case='application'; State='Granted'}
        @{Case='delegated'; State='Unverified'}
        @{Case='missing'; State='Missing'}
        @{Case='lookalike'; State='Missing'}
        @{Case='unavailable'; State='Unverified'}
        @{Case='failed'; State='Unverified'}
    ) {
        $script:connectionParams.KeepHashedUPNs=$true
        $expectedContext=switch ($Case) {
            'application' { @{AuthType='AppOnly';Scopes=@('Member.Read.Hidden')} }
            'delegated' { @{AuthType='Delegated';Scopes=@('Member.Read.Hidden')} }
            'missing' { @{AuthType='AppOnly';Scopes=@('Group.Read.All')} }
            'lookalike' { @{AuthType='AppOnly';Scopes=@('Member.Read.Hidden.More')} }
            'unavailable' { @{AuthType='AppOnly'} }
            'failed' { $null }
        }
        InModuleScope Connection -Parameters @{ SessionContext=$expectedContext; Settings=$script:connectionParams; Outcome=$State } {
            param($SessionContext,$Settings,$Outcome)
            Mock Get-MgContext { if ($null -eq $SessionContext) {throw 'unavailable'}; $SessionContext }
            $result=Connect-LOA -Params $Settings -Confirm:$false
            $result.HiddenMembershipAccess | Should -Be $Outcome
            $result.ContainsKey('Scopes') | Should -BeFalse
        }
    }

    It 'does not PATCH an already-visible report setting' {
        if ($script:usingGraphStubs) {
            Set-ConnectionGraphStubResponse -Concealed:$false -PatchMode Unexpected
        } else {
            InModuleScope Connection {
                Mock Invoke-MgGraphRequest {
                    param($Method)
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $false } }
                    throw "unexpected Graph method: $Method"
                }
            }
        }

        $connection = @(Connect-LOA -Params $script:connectionParams -Confirm:$false)

        $connection.Count | Should -Be 1
        $connection[0] | Should -BeOfType [hashtable]
        $connection[0].PrivacyChanged | Should -BeFalse
        Assert-ConnectionGraphCallCount -Method GET -Expected 1
        Assert-ConnectionGraphCallCount -Method PATCH -Expected 0
    }

    It 'returns one stable connection hashtable when the concealed-setting PATCH emits HTTP-204 null output' {
        if ($script:usingGraphStubs) {
            Set-ConnectionGraphStubResponse -Concealed:$true -PatchMode Null
        } else {
            InModuleScope Connection {
                Mock Invoke-MgGraphRequest {
                    param($Method)
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
                    if ($Method -eq 'PATCH') { return ,$null }
                    throw "unexpected Graph method: $Method"
                }
            }
        }

        $connection = @(Connect-LOA -Params $script:connectionParams -Confirm:$false)

        $connection.Count | Should -Be 1
        $connection[0] | Should -BeOfType [hashtable]
        $connection[0].PrivacyChanged | Should -BeTrue
        Assert-ConnectionGraphCallCount -Method GET -Expected 1
        Assert-ConnectionGraphCallCount -Method PATCH -Expected 1
    }

    It 'keeps its connection result and reports an unsuccessful privacy update when PATCH throws' {
        if ($script:usingGraphStubs) {
            Set-ConnectionGraphStubResponse -Concealed:$true -PatchMode Throw
        } else {
            InModuleScope Connection {
                Mock Invoke-MgGraphRequest {
                    param($Method)
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
                    if ($Method -eq 'PATCH') { throw 'simulated PATCH failure' }
                    throw "unexpected Graph method: $Method"
                }
            }
        }

        $connection = @(Connect-LOA -Params $script:connectionParams -Confirm:$false -WarningAction SilentlyContinue)

        $connection.Count | Should -Be 1
        $connection[0] | Should -BeOfType [hashtable]
        $connection[0].PrivacyChanged | Should -BeFalse
        Assert-ConnectionGraphCallCount -Method GET -Expected 1
        Assert-ConnectionGraphCallCount -Method PATCH -Expected 1
    }
}

Describe 'Report-settings requests go through Invoke-GraphWithRetry' {
    BeforeEach {
        InModuleScope Connection {
            Mock Write-Log {}
            Mock Write-Host {}
            Mock Get-Module { [pscustomobject]@{ Name = $Name; Version = [version]'2.36.1' } }
            Mock Import-Module {}
            Mock Start-Sleep {}
            Mock Connect-MgGraph {}
            Mock Get-MgContext { [pscustomobject]@{ TenantId = 'contoso-tenant' } }
            Mock Get-MgOrganization { [pscustomobject]@{ DisplayName = 'Contoso' } }
            # The raw SDK request cmdlet is a tripwire. The mock takes every call, so none can reach the SDK, a stand-in or a connected
            # session; each test asserts that the module never asked it for report settings.
            Mock Invoke-MgGraphRequest {}
        }
        $script:privacyParams = @{
            SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $false
            ClientId = 'app-id'; TenantId = 'contoso-tenant'; CertificateThumbprint = 'thumbprint'
            CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
        }
    }

    Context 'Connect-LOA' {
        It 'sends the unhide GET and PATCH through the helper, never through the raw SDK cmdlet' {
            InModuleScope Connection {
                Mock Invoke-GraphWithRetry {
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
                    if ($Method -eq 'PATCH') { return ,$null }
                    throw "unexpected Graph method: $Method"
                }
            }

            $connection = @(Connect-LOA -Params $script:privacyParams -Confirm:$false)

            Assert-ConnectionResult $connection -PrivacyChanged $true -UnhideSent $true
            Assert-ReportSettingsRequests -Get 1 -Patch 1 -PatchConcealed $false
            Should -Invoke -ModuleName Connection -CommandName Start-Sleep -ParameterFilter { $Seconds -eq 5 } -Times 1 -Exactly
        }

        It 'sends only the GET when the report setting is already visible' {
            InModuleScope Connection {
                Mock Invoke-GraphWithRetry {
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $false } }
                    throw "unexpected Graph method: $Method"
                }
            }

            $connection = @(Connect-LOA -Params $script:privacyParams -Confirm:$false)

            Assert-ConnectionResult $connection -PrivacyChanged $false -UnhideSent $false
            Assert-ReportSettingsRequests -Get 1 -Patch 0
        }

        It 'keeps its result and reports no privacy change when the helper fails on the GET' {
            InModuleScope Connection {
                Mock Invoke-GraphWithRetry { throw 'simulated GET failure' }
            }

            $connection = @(Connect-LOA -Params $script:privacyParams -Confirm:$false -WarningVariable warned -WarningAction SilentlyContinue)

            Assert-ConnectionResult $connection -PrivacyChanged $false -UnhideSent $false
            Assert-ReportSettingsRequests -Get 1 -Patch 0
            @($warned).Count | Should -Be 1
            [string]$warned[0] | Should -Match 'Could not update privacy setting: simulated GET failure' -Because 'the failure that reached the catch is the helper''s'
        }

        It 'keeps its result and reports no privacy change when the helper fails on the PATCH' {
            InModuleScope Connection {
                Mock Invoke-GraphWithRetry {
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
                    if ($Method -eq 'PATCH') { throw 'simulated PATCH failure' }
                    throw "unexpected Graph method: $Method"
                }
            }

            $connection = @(Connect-LOA -Params $script:privacyParams -Confirm:$false -WarningVariable warned -WarningAction SilentlyContinue)

            Assert-ConnectionResult $connection -PrivacyChanged $false -UnhideSent $true
            Assert-ReportSettingsRequests -Get 1 -Patch 1 -PatchConcealed $false
            @($warned).Count | Should -Be 1
            [string]$warned[0] | Should -Match 'Could not update privacy setting: simulated PATCH failure' -Because 'the failure that reached the catch is the helper''s'
        }

        It 'reads the setting through the helper and sends no PATCH under -WhatIf' {
            InModuleScope Connection {
                Mock Invoke-GraphWithRetry {
                    if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
                    throw "unexpected Graph method: $Method"
                }
            }

            $connection = @(Connect-LOA -Params $script:privacyParams -WhatIf)

            Assert-ConnectionResult $connection -PrivacyChanged $false -UnhideSent $false
            Assert-ReportSettingsRequests -Get 1 -Patch 0
        }

        It 'neither reads nor changes the report setting when KeepHashedUPNs is set' {
            InModuleScope Connection {
                Mock Invoke-GraphWithRetry { throw 'unexpected Graph request' }
            }
            $keepParams = $script:privacyParams.Clone()
            $keepParams.KeepHashedUPNs = $true

            $connection = @(Connect-LOA -Params $keepParams -Confirm:$false)

            Assert-ConnectionResult $connection -PrivacyChanged $false -UnhideSent $false
            Assert-ReportSettingsRequests -Get 0 -Patch 0
        }
    }

    Context 'Restore-LOAPrivacySetting' {
        BeforeEach {
            InModuleScope Connection {
                # The tenant as a script of answers: each GET takes the next one ('throw' fails that read), a PATCH answers or fails as set.
                $script:closeOutReads = [System.Collections.Generic.Queue[object]]::new()
                $script:closeOutPatch = 'Null'
                Mock Invoke-GraphWithRetry {
                    if ($Method -eq 'PATCH') {
                        if ($script:closeOutPatch -eq 'Throw') { throw 'simulated PATCH failure' }
                        if ($script:closeOutPatch -eq 'Object') { return @{ displayConcealedNames = $true } }
                        return , $null
                    }
                    if ($Method -ne 'GET') { throw "unexpected Graph method: $Method" }
                    if ($script:closeOutReads.Count -eq 0) { throw 'unexpected extra read' }
                    $answer = $script:closeOutReads.Dequeue()
                    if ($answer -is [string] -and $answer -eq 'throw') { throw 'simulated GET failure' }
                    return $answer
                }
            }

            function script:Set-CloseOutTenant {
                param([object[]]$Reads, [ValidateSet('Null', 'Object', 'Throw')][string]$Patch = 'Null')
                InModuleScope Connection -Parameters @{ Reads = $Reads; Patch = $Patch } {
                    foreach ($read in $Reads) { $script:closeOutReads.Enqueue($read) }
                    $script:closeOutPatch = $Patch
                }
            }

            function script:Invoke-CloseOut {
                param([switch]$UnhideSentByThisRun)
                $warned = $null
                $result = @(Restore-LOAPrivacySetting -UnhideSentByThisRun:$UnhideSentByThisRun -WarningVariable warned -WarningAction SilentlyContinue)
                [pscustomobject]@{ Result = $result; Warnings = @($warned | ForEach-Object { [string]$_ }) }
            }

            function script:Assert-Waits {
                param([int[]]$Seconds)
                foreach ($wait in $Seconds) {
                    $expectedWait = $wait
                    Should -Invoke -ModuleName Connection -CommandName Start-Sleep -ParameterFilter { $Seconds -eq $expectedWait } -Times 1 -Exactly
                }
                Should -Invoke -ModuleName Connection -CommandName Start-Sleep -Times $Seconds.Count -Exactly
            }

            $script:visible = @{ displayConcealedNames = $false }
            $script:concealed = @{ displayConcealedNames = $true }
        }

        It 'only reads a setting that is already concealed, and returns true' {
            Set-CloseOutTenant -Reads @($script:concealed)

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 1 -Patch 0
            Assert-RestoreResult $closeOut.Result -Expected $true
            $closeOut.Warnings.Count | Should -Be 0
        }

        It 'sends the change without a first read when this run asked to unhide the names, since such a read may be old' {
            Set-CloseOutTenant -Reads @($script:concealed)

            $closeOut = Invoke-CloseOut -UnhideSentByThisRun

            Assert-ReportSettingsRequests -Get 1 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $true
            Assert-Waits -Seconds @()
        }

        It 'reads back after that change like any other, and returns false when it never shows' {
            Set-CloseOutTenant -Reads @($script:visible, $script:visible, $script:visible, $script:visible, $script:visible)

            $closeOut = Invoke-CloseOut -UnhideSentByThisRun

            Assert-ReportSettingsRequests -Get 5 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $false
            Assert-Waits -Seconds 5, 10, 15, 30
            $closeOut.Warnings.Count | Should -Be 1
        }

        It 'returns false, naming the change, when the change this run owes is refused' {
            Set-CloseOutTenant -Reads @() -Patch 'Throw'

            $closeOut = Invoke-CloseOut -UnhideSentByThisRun

            Assert-ReportSettingsRequests -Get 0 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $false
            $closeOut.Warnings[0] | Should -Match '^Privacy close-out unverified: changing the setting failed: simulated PATCH failure'
        }

        It 'changes a visible setting and returns true after the read back shows true (PATCH answers <Patch>)' -ForEach @(
            @{ Patch = 'Null' }
            @{ Patch = 'Object' }
        ) {
            Set-CloseOutTenant -Reads @($script:visible, $script:concealed) -Patch $Patch

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 2 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $true
            Assert-Waits -Seconds @()
        }

        It 'waits longer between reads until the new value is served' {
            Set-CloseOutTenant -Reads @($script:visible, $script:visible, $script:visible, $script:concealed)

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 4 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $true
            Assert-Waits -Seconds 5, 10
        }

        It 'returns false when an accepted change never shows in a read back' {
            Set-CloseOutTenant -Reads @($script:visible, $script:visible, $script:visible, $script:visible, $script:visible, $script:visible)

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 6 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $false
            Assert-Waits -Seconds 5, 10, 15, 30
            $closeOut.Warnings.Count | Should -Be 1
            $closeOut.Warnings[0] | Should -Match '^Privacy close-out unverified: the change was accepted, but the last read did not show the names as concealed\.'
            $closeOut.Warnings[0] | Should -Match 'may still be visible' -Because 'the state of the tenant is not inferred'
            $closeOut.Warnings[0] | Should -Match 'Settings > Org settings > Reports'
            Should -Invoke -ModuleName Connection -CommandName Write-Log -ParameterFilter { $Level -eq 'ERROR' -and $Message -like 'Privacy close-out unverified:*' } -Times 1 -Exactly
        }

        It 'keeps reading after a read back that fails' {
            Set-CloseOutTenant -Reads @($script:visible, 'throw', $script:concealed)

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 3 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $true
            $closeOut.Warnings.Count | Should -Be 0
        }

        It 'returns false when no read back succeeds, and says why' {
            Set-CloseOutTenant -Reads @($script:visible, 'throw', 'throw', 'throw', 'throw', 'throw')

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 6 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $false
            $closeOut.Warnings.Count | Should -Be 1
            $closeOut.Warnings[0] | Should -Match 'could not be read back: simulated GET failure'
        }

        It 'accepts only a real Boolean as a read back: <Case>' -ForEach @(
            @{ Case = 'the text True'; Answer = @{ displayConcealedNames = 'True' } }
            @{ Case = 'no property'; Answer = @{} }
        ) {
            Set-CloseOutTenant -Reads @($script:visible, $Answer, $Answer, $Answer, $Answer, $Answer)

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 6 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $false
        }

        It 'changes nothing and returns false when the first read does not say true or false: <Case>' -ForEach @(
            @{ Case = 'no property'; Answer = @{} }
            @{ Case = 'the text False'; Answer = @{ displayConcealedNames = 'False' } }
            @{ Case = 'a number'; Answer = @{ displayConcealedNames = 0 } }
            @{ Case = 'a null value'; Answer = @{ displayConcealedNames = $null } }
            @{ Case = 'no body'; Answer = $null }
        ) {
            Set-CloseOutTenant -Reads @(, $Answer)

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 1 -Patch 0
            Assert-RestoreResult $closeOut.Result -Expected $false
            $closeOut.Warnings.Count | Should -Be 1
            $closeOut.Warnings[0] | Should -Match 'without a true or false value'
        }

        It 'changes nothing and returns false, without throwing, when the first read fails' {
            Set-CloseOutTenant -Reads @('throw')

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 1 -Patch 0
            Assert-RestoreResult $closeOut.Result -Expected $false
            $closeOut.Warnings.Count | Should -Be 1
            $closeOut.Warnings[0] | Should -Match '^Privacy close-out unverified: reading the setting failed: simulated GET failure'
            Should -Invoke -ModuleName Connection -CommandName Write-Log -ParameterFilter { $Level -eq 'ERROR' -and $ErrorRecord.Exception.Message -eq 'simulated GET failure' } -Times 1 -Exactly
        }

        It 'returns false without reading back, and without throwing, when the change is refused' {
            Set-CloseOutTenant -Reads @($script:visible) -Patch 'Throw'

            $closeOut = Invoke-CloseOut

            Assert-ReportSettingsRequests -Get 1 -Patch 1 -PatchConcealed $true
            Assert-RestoreResult $closeOut.Result -Expected $false
            $closeOut.Warnings.Count | Should -Be 1
            $closeOut.Warnings[0] | Should -Match '^Privacy close-out unverified: changing the setting failed: simulated PATCH failure'
        }
    }
}

Describe 'Connection.psm1 sends every report-settings request through Invoke-GraphWithRetry' {
    # The scan reads the arguments written in each command. A URI built in a variable first is outside its reach; on the paths the tests above
    # drive, the raw-cmdlet tripwire (never called with a reportSettings URI) sees that spelling at run time.
    It 'has no Invoke-MgGraphRequest command naming reportSettings and exactly four Invoke-GraphWithRetry commands that do' {
        Test-Path -LiteralPath $script:connectionModulePath | Should -BeTrue -Because 'the control: the module file was found'
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:connectionModulePath, [ref]$null, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty
        $commandNames = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() } | Where-Object { $_ })
        $commandNames | Should -Contain 'Connect-MgGraph' -Because 'the control: the scan read the commands of the file'
        $commandNames.Count | Should -BeGreaterThan 10
        @(Get-ReportSettingsCommands -Ast $ast -CommandName 'Invoke-MgGraphRequest').Count | Should -Be 0 -Because 'a raw SDK request skips the retry on throttling and server errors that Invoke-GraphWithRetry gives every Graph call'
        @(Get-ReportSettingsCommands -Ast $ast -CommandName 'Invoke-GraphWithRetry').Count | Should -Be 4 -Because 'the unhide GET and PATCH in Connect-LOA, the close-out read and its restore PATCH'
    }

    It 'control: the scan flags a raw reportSettings request however it is spelled and counts a helper call as a helper call' {
        $source = @(
            'function Raw { Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings" }'
            'function Qualified { Microsoft.Graph.Authentication\Invoke-MgGraphRequest -Method PATCH -Uri ''https://graph.microsoft.com/v1.0/admin/reportSettings'' -Body $body }'
            'function Interpolated { Invoke-MgGraphRequest -Method GET -Uri "$base/admin/reportSettings" }'
            'function Unrelated { Invoke-MgGraphRequest -Method GET -Uri "https://graph.microsoft.com/v1.0/users" }'
            'function Helper { Invoke-GraphWithRetry -Method GET -Uri "https://graph.microsoft.com/v1.0/admin/reportSettings" }'
        ) -join "`n"
        $errors = $null
        $control = [System.Management.Automation.Language.Parser]::ParseInput($source, [ref]$null, [ref]$errors)
        $errors | Should -BeNullOrEmpty -Because 'the control source parses'
        @(Get-ReportSettingsCommands -Ast $control -CommandName 'Invoke-MgGraphRequest').Count | Should -Be 3 -Because 'the plain, the module-qualified and the interpolated spellings are flagged; the request for another resource is not'
        @(Get-ReportSettingsCommands -Ast $control -CommandName 'Invoke-GraphWithRetry').Count | Should -Be 1
    }
}

Describe 'Connect-LOA missing-module message' {
    BeforeEach {
        InModuleScope Connection {
            Mock Write-Log {}
            Mock Import-Module {}
            Mock Write-Host {}
            # Two of the four required Graph modules are missing; the other two are installed.
            Mock Get-Module {
                if ($Name -in 'Microsoft.Graph.Users', 'Microsoft.Graph.Reports') { return }
                [pscustomobject]@{ Name = $Name; Version = [version]'2.36.1' }
            }
        }
        $script:missingModuleParams = @{
            SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $false
            ClientId = 'app-id'; TenantId = 'contoso-tenant'; CertificateThumbprint = 'thumbprint'
            CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
        }
    }

    It 'names the missing modules and their Install-Module commands, and no parameter the orchestrator lacks' {
        $err = { Connect-LOA -Params $script:missingModuleParams -Confirm:$false } | Should -Throw -PassThru
        $message = $err.Exception.Message
        $message | Should -Match 'Microsoft\.Graph\.Users, Microsoft\.Graph\.Reports'
        $message | Should -Not -Match 'Microsoft\.Graph\.Authentication' -Because 'the control: the Get-Module mock answered, not the machine'
        $message | Should -Match 'Install-Module Microsoft\.Graph\.Users -Scope CurrentUser'
        $message | Should -Match 'Install-Module Microsoft\.Graph\.Reports -Scope CurrentUser'
        $message | Should -Not -Match 'AutoInstallModules'

        $hostText = @(InModuleScope Connection {
            $script:capturedHost = [System.Collections.Generic.List[string]]::new()
            Mock Write-Host { [void]$script:capturedHost.Add([string]$Object) }
            try { Connect-LOA -Params $args[0] -Confirm:$false } catch { }
            $script:capturedHost.ToArray()
        } -ArgumentList $script:missingModuleParams) -join "`n"
        $hostText | Should -Match 'Install-Module Microsoft\.Graph\.Users -Scope CurrentUser'
        $hostText | Should -Match 'run again'
        $hostText | Should -Not -Match 'AutoInstallModules'
    }
}

Describe 'Production code names -AutoInstallModules only when the orchestrator declares it' {
    It 'finds no -AutoInstallModules in production PowerShell unless Invoke-M365LOA.ps1 has that parameter' {
        $repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
        $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $repoRoot 'Invoke-M365LOA.ps1'), [ref]$null, [ref]$parseErrors)
        $parseErrors | Should -BeNullOrEmpty
        $ast.ParamBlock | Should -Not -BeNullOrEmpty
        $declared = @($ast.ParamBlock.Parameters | ForEach-Object { $_.Name.VariablePath.UserPath })
        $declared | Should -Contain 'SkipEXO' -Because 'the control: the param block was read'

        $production = @(Get-ChildItem -Path $repoRoot -Recurse -File -Include '*.ps1', '*.psm1' |
            Where-Object { $_.FullName.Substring($repoRoot.Length) -notmatch '^[\\/](tests|tools|\.claude|output)[\\/]' })
        $production.Count | Should -BeGreaterThan 10
        $production.FullName | Should -Contain (Join-Path $repoRoot 'modules\Connection.psm1')
        $hits = @($production | Select-String -Pattern '-AutoInstallModules\b' |
            ForEach-Object { '{0}:{1}' -f $_.Path.Substring($repoRoot.Length + 1), $_.LineNumber })

        if ($declared -notcontains 'AutoInstallModules') {
            $hits | Should -BeNullOrEmpty -Because 'a message must not tell the user to pass a parameter Invoke-M365LOA.ps1 does not have'
        }
    }
}
