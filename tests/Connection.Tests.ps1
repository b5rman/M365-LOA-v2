BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\Connection.psm1" -Force
}

Describe 'Connect-LOA output contract' {
    It 'returns one mutable state hashtable when a successful privacy PATCH emits a response' {
        InModuleScope Connection {
            function Connect-MgGraph {
                param([string]$ClientId, [string]$TenantId, [string]$CertificateThumbprint, [switch]$NoWelcome)
                throw 'Connect-MgGraph must be mocked'
            }
            function Get-MgContext { throw 'Get-MgContext must be mocked' }
            function Get-MgOrganization { throw 'Get-MgOrganization must be mocked' }
            function Invoke-MgGraphRequest {
                param([string]$Method, [string]$Uri, [object]$Body, [string]$ContentType)
                throw 'Invoke-MgGraphRequest must be mocked'
            }
            Mock Write-Log {}
            Mock Write-Host {}
            Mock Get-Module {
                param([switch]$ListAvailable, [string]$Name)
                [pscustomobject]@{ Name = $Name; Path = 'synthetic'; Version = [version]'1.0.0' }
            }
            Mock Import-Module {}
            Mock Connect-MgGraph {}
            Mock Get-MgContext { [pscustomobject]@{ TenantId = 'tenant.example.invalid' } }
            Mock Get-MgOrganization { [pscustomobject]@{ DisplayName = 'synthetic'; VerifiedDomains = @() } }
            Mock Invoke-MgGraphRequest {
                param([string]$Method, [string]$Uri)
                if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
                return [pscustomobject]@{ SyntheticPatchResponse = $true }
            }
            Mock Start-Sleep {}

            $params = @{
                SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $false
                ClientId = 'app.example.invalid'; TenantId = 'tenant.example.invalid'; CertificateThumbprint = 'synthetic-thumbprint'
                CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
            }

            $states = @(Connect-LOA -Params $params)

            $states.Count | Should -Be 1
            $states[0] | Should -BeOfType [hashtable]
            $states[0].PrivacyChanged | Should -BeTrue
            Should -Invoke Invoke-MgGraphRequest -ParameterFilter {
                $Method -eq 'PATCH' -and $Uri -eq 'https://graph.microsoft.com/v1.0/admin/reportSettings'
            } -Times 1 -Exactly
            & { param([hashtable]$ConnectionState) $ConnectionState.PrivacyChanged = $false } -ConnectionState $states[0]
            $states[0].PrivacyChanged | Should -BeFalse
        }
    }

    It 'returns one unchanged state hashtable when -KeepHashedUPNs skips privacy requests' {
        InModuleScope Connection {
            function Connect-MgGraph {
                param([string]$ClientId, [string]$TenantId, [string]$CertificateThumbprint, [switch]$NoWelcome)
                throw 'Connect-MgGraph must be mocked'
            }
            function Get-MgContext { throw 'Get-MgContext must be mocked' }
            function Get-MgOrganization { throw 'Get-MgOrganization must be mocked' }
            function Invoke-MgGraphRequest {
                param([string]$Method, [string]$Uri, [object]$Body, [string]$ContentType)
                throw 'Invoke-MgGraphRequest must be mocked'
            }
            Mock Write-Log {}
            Mock Write-Host {}
            Mock Get-Module {
                param([switch]$ListAvailable, [string]$Name)
                [pscustomobject]@{ Name = $Name; Path = 'synthetic'; Version = [version]'1.0.0' }
            }
            Mock Import-Module {}
            Mock Connect-MgGraph {}
            Mock Get-MgContext { [pscustomobject]@{ TenantId = 'tenant.example.invalid' } }
            Mock Get-MgOrganization { [pscustomobject]@{ DisplayName = 'synthetic'; VerifiedDomains = @() } }
            Mock Invoke-MgGraphRequest { throw 'Privacy requests must be skipped' }

            $params = @{
                SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $true
                ClientId = 'app.example.invalid'; TenantId = 'tenant.example.invalid'; CertificateThumbprint = 'synthetic-thumbprint'
                CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
            }

            $states = @(Connect-LOA -Params $params)

            $states.Count | Should -Be 1
            $states[0] | Should -BeOfType [hashtable]
            $states[0].PrivacyChanged | Should -BeFalse
            Should -Invoke Invoke-MgGraphRequest -Times 0 -Exactly
        }
    }

    It 'returns one unchanged state hashtable when report names are already visible' {
        InModuleScope Connection {
            function Connect-MgGraph {
                param([string]$ClientId, [string]$TenantId, [string]$CertificateThumbprint, [switch]$NoWelcome)
                throw 'Connect-MgGraph must be mocked'
            }
            function Get-MgContext { throw 'Get-MgContext must be mocked' }
            function Get-MgOrganization { throw 'Get-MgOrganization must be mocked' }
            function Invoke-MgGraphRequest {
                param([string]$Method, [string]$Uri, [object]$Body, [string]$ContentType)
                throw 'Invoke-MgGraphRequest must be mocked'
            }
            Mock Write-Log {}
            Mock Write-Host {}
            Mock Get-Module {
                param([switch]$ListAvailable, [string]$Name)
                [pscustomobject]@{ Name = $Name; Path = 'synthetic'; Version = [version]'1.0.0' }
            }
            Mock Import-Module {}
            Mock Connect-MgGraph {}
            Mock Get-MgContext { [pscustomobject]@{ TenantId = 'tenant.example.invalid' } }
            Mock Get-MgOrganization { [pscustomobject]@{ DisplayName = 'synthetic'; VerifiedDomains = @() } }
            Mock Invoke-MgGraphRequest { @{ displayConcealedNames = $false } }

            $params = @{
                SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $false
                ClientId = 'app.example.invalid'; TenantId = 'tenant.example.invalid'; CertificateThumbprint = 'synthetic-thumbprint'
                CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
            }

            $states = @(Connect-LOA -Params $params)

            $states.Count | Should -Be 1
            $states[0] | Should -BeOfType [hashtable]
            $states[0].PrivacyChanged | Should -BeFalse
            Should -Invoke Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'PATCH' } -Times 0 -Exactly
        }
    }

    It 'returns one Boolean when a successful privacy restore PATCH emits a response' {
        InModuleScope Connection {
            function Invoke-MgGraphRequest {
                param([string]$Method, [string]$Uri, [object]$Body, [string]$ContentType)
                throw 'Invoke-MgGraphRequest must be mocked'
            }
            Mock Write-Log {}
            Mock Write-Host {}
            Mock Invoke-MgGraphRequest { [pscustomobject]@{ SyntheticPatchResponse = $true } }

            $result = @(Restore-LOAPrivacySetting)

            $result.Count | Should -Be 1
            $result[0] | Should -BeTrue
        }
    }
}
