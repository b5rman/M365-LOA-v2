# Connection.Tests.ps1 -- the Graph report-settings PATCH has no response body.

BeforeAll {
    $script:connectionModulePath = Join-Path $PSScriptRoot '..\modules\Connection.psm1'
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
                            param([string]$Method)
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
