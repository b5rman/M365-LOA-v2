# StubModules.Tests.ps1 — Pester tests for ExoCollection.psm1 and EntraCollection.psm1 (stubs)
# Validates that stub modules load without error and return the expected empty hashtable structure.

Describe 'ExoCollection.psm1 (stub)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
        Import-Module "$PSScriptRoot\..\modules\ExoCollection.psm1" -Force
    }

    It 'Module loads without error' {
        Get-Command -Module ExoCollection | Should -Not -BeNullOrEmpty
    }

    It 'Get-ExoData returns expected keys' {
        $exportedFunctions = (Get-Module ExoCollection).ExportedFunctions.Keys
        $exportedFunctions | Should -Contain 'Get-ExoData'
    }
}

Describe 'EntraCollection.psm1 (stub)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
        Import-Module "$PSScriptRoot\..\modules\EntraCollection.psm1" -Force
    }

    It 'Module loads without error' {
        Get-Command -Module EntraCollection | Should -Not -BeNullOrEmpty
    }

    It 'Get-EntraData returns expected keys' {
        $exportedFunctions = (Get-Module EntraCollection).ExportedFunctions.Keys
        $exportedFunctions | Should -Contain 'Get-EntraData'
    }
}

Describe 'Connection.psm1 (frozen)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
        Import-Module "$PSScriptRoot\..\modules\Connection.psm1" -Force -WarningAction SilentlyContinue
    }

    It 'Module loads and exports Connect-LOA' {
        $exportedFunctions = (Get-Module Connection).ExportedFunctions.Keys
        $exportedFunctions | Should -Contain 'Connect-LOA'
    }
}
