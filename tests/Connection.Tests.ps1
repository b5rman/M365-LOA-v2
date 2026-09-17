# Connection.Tests.ps1 -- the Graph report-settings PATCH has no response body.

BeforeAll {
    $script:connectionModulePath = Join-Path $PSScriptRoot '..\modules\Connection.psm1'
    Import-Module (Join-Path $PSScriptRoot '..\modules\Helpers.psm1') -Force -DisableNameChecking
    Import-Module $script:connectionModulePath -Force
}

AfterAll {
    Remove-Module Connection -ErrorAction SilentlyContinue
    Remove-Module Helpers -ErrorAction SilentlyContinue
}

Describe 'Connect-LOA report privacy update' {
    BeforeEach {
        Mock -ModuleName Connection Write-Log {}
        Mock -ModuleName Connection Get-Module { [pscustomobject]@{ Name = $Name; Version = [version]'2.36.1' } }
        Mock -ModuleName Connection Import-Module {}
        Mock -ModuleName Connection Connect-MgGraph {}
        Mock -ModuleName Connection Get-MgContext { [pscustomobject]@{ TenantId = 'contoso-tenant' } }
        Mock -ModuleName Connection Get-MgOrganization { [pscustomobject]@{ DisplayName = 'Contoso' } }
        Mock -ModuleName Connection Start-Sleep {}

        $script:connectionParams = @{
            SkipEXO = $true; NoExcel = $true; AutoInstallModules = $false; KeepHashedUPNs = $false
            ClientId = 'app-id'; TenantId = 'contoso-tenant'; CertificateThumbprint = 'thumbprint'
            CertificatePath = $null; CertificatePassword = $null; ScriptRoot = $TestDrive
        }
    }

    It 'does not PATCH an already-visible report setting' {
        Mock -ModuleName Connection Invoke-MgGraphRequest {
            param($Method)
            if ($Method -eq 'GET') { return @{ displayConcealedNames = $false } }
            throw "unexpected Graph method: $Method"
        }

        $connection = Connect-LOA -Params $script:connectionParams -Confirm:$false

        $connection | Should -BeOfType [hashtable]
        $connection.PrivacyChanged | Should -BeFalse
        Assert-MockCalled -ModuleName Connection Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'GET' } -Times 1 -Exactly
        Assert-MockCalled -ModuleName Connection Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'PATCH' } -Times 0 -Exactly
    }

    It 'returns one stable connection hashtable when the concealed-setting PATCH emits HTTP-204 null output' {
        Mock -ModuleName Connection Invoke-MgGraphRequest {
            param($Method)
            if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
            if ($Method -eq 'PATCH') { return ,$null }
            throw "unexpected Graph method: $Method"
        }

        $connection = Connect-LOA -Params $script:connectionParams -Confirm:$false

        $connection | Should -BeOfType [hashtable]
        $connection.PrivacyChanged | Should -BeTrue
        Assert-MockCalled -ModuleName Connection Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'GET' } -Times 1 -Exactly
        Assert-MockCalled -ModuleName Connection Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'PATCH' } -Times 1 -Exactly
    }

    It 'keeps its connection result and reports an unsuccessful privacy update when PATCH throws' {
        Mock -ModuleName Connection Invoke-MgGraphRequest {
            param($Method)
            if ($Method -eq 'GET') { return @{ displayConcealedNames = $true } }
            if ($Method -eq 'PATCH') { throw 'simulated PATCH failure' }
            throw "unexpected Graph method: $Method"
        }

        $connection = Connect-LOA -Params $script:connectionParams -Confirm:$false -WarningAction SilentlyContinue

        $connection | Should -BeOfType [hashtable]
        $connection.PrivacyChanged | Should -BeFalse
        Assert-MockCalled -ModuleName Connection Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'GET' } -Times 1 -Exactly
        Assert-MockCalled -ModuleName Connection Invoke-MgGraphRequest -ParameterFilter { $Method -eq 'PATCH' } -Times 1 -Exactly
    }
}
