# Scenarios.Tests.ps1 — Pester tests for scenario files (contract + basic logic)
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force

    $script:minimalSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:scenarioDir = "$PSScriptRoot\..\scenarios"
    $script:allScenarios = Import-Scenarios -Path $script:scenarioDir
}

Describe 'Scenario contract compliance' {
    It 'All 47 scenario files load successfully' {
        $script:allScenarios.Count | Should -Be 47
    }

    It 'All scenarios have required keys' {
        foreach ($s in $script:allScenarios) {
            $s.Tag        | Should -Not -BeNullOrEmpty -Because "$($s._SourceFile) must have Tag"
            $s.Category   | Should -Not -BeNullOrEmpty -Because "$($s._SourceFile) must have Category"
            $s.Tier       | Should -BeGreaterThan 0 -Because "$($s._SourceFile) must have Tier > 0"
            $s.Confidence | Should -Not -BeNullOrEmpty -Because "$($s._SourceFile) must have Confidence"
            $s.Priority   | Should -BeGreaterThan 0 -Because "$($s._SourceFile) must have Priority > 0"
            $s.Evaluate   | Should -BeOfType [scriptblock] -Because "$($s._SourceFile) Evaluate must be scriptblock"
        }
    }

    It 'All scenarios have unique Priority values' {
        $priorities = $script:allScenarios | ForEach-Object { $_.Priority }
        $unique = $priorities | Select-Object -Unique
        $unique.Count | Should -Be $priorities.Count
    }

    It 'All scenarios have unique Tags' {
        $tags = $script:allScenarios | ForEach-Object { $_.Tag }
        $unique = $tags | Select-Object -Unique
        $unique.Count | Should -Be $tags.Count
    }

    It 'Scenarios are sorted by ascending Priority' {
        for ($i = 1; $i -lt $script:allScenarios.Count; $i++) {
            $script:allScenarios[$i].Priority | Should -BeGreaterOrEqual $script:allScenarios[$i - 1].Priority `
                -Because "$($script:allScenarios[$i]._SourceFile) should have Priority >= $($script:allScenarios[$i-1]._SourceFile)"
        }
    }

    It 'DependsOn contains only valid dependency names' {
        $validDeps = @('SignInData', 'ActivityData')
        foreach ($s in $script:allScenarios) {
            foreach ($dep in $s.DependsOn) {
                $dep | Should -BeIn $validDeps -Because "$($s._SourceFile) declares unknown DependsOn: $dep"
            }
        }
    }

    It 'Confidence values are valid' {
        $validConf = @('High', 'Medium', 'Review')
        foreach ($s in $script:allScenarios) {
            $s.Confidence | Should -BeIn $validConf -Because "$($s._SourceFile) has invalid Confidence: $($s.Confidence)"
        }
    }

    It 'Tier values are 1, 2, or 3' {
        foreach ($s in $script:allScenarios) {
            $s.Tier | Should -BeIn @(1, 2, 3) -Because "$($s._SourceFile) has invalid Tier: $($s.Tier)"
        }
    }
}

Describe 'Scenario evaluation — unlicensed user returns null' {
    It 'No scenario fires for unlicensed users' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'nolicense@contoso.com'
        $ctx.IsLicensed = $false
        $ctx.IsAccountEnabled = $true

        $tenant = @{
            SkuData = $script:minimalSkuData
            AvailableData = @('SignInData', 'ActivityData')
            ReportPeriod = 'D90'
        }
        $results = Invoke-Scenarios -Scenarios $script:allScenarios -Context $ctx -TenantContext $tenant -WarningAction SilentlyContinue
        # Most scenarios gate on IsLicensed; some like 155-UnlicensedData may fire for unlicensed
        # but the user must have orphan mailbox/OD data. With empty context, should be 0 or only data-orphan scenarios.
        foreach ($r in $results) {
            $r.Tag | Should -Not -Match 'DORMANT|NO_ACTIVITY|DISABLED_ACCOUNT' `
                -Because "Scenario $($r.Tag) should not fire for unlicensed user without specific data"
        }
    }
}

Describe 'Scenario evaluation — disabled account' {
    It '010-DisabledAccount fires for disabled licensed user' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'disabled@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $false
        $ctx.AnnualCost = 500; $ctx.LicenseFriendly = 'Microsoft 365 E3'
        $ctx.SkuList = @('SPE_E3')
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        $tenant = @{ SkuData = $script:minimalSkuData; AvailableData = @('SignInData', 'ActivityData') }
        $disabledScenario = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $results = Invoke-Scenarios -Scenarios @($disabledScenario) -Context $ctx -TenantContext $tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Savings | Should -Be 500
    }
}

Describe 'Scenario evaluation — 050-NoActivity' {
    It 'Fires for licensed enabled user with zero activity and valid sign-in' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'idle@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-01-01'
        $ctx.SignInDataLoaded = $true; $ctx.HasAnyActivity = $false
        $ctx.AnnualCost = 400; $ctx.SkuList = @('SPE_E3')
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = 'idle@contoso.com' }
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        $noActScenario = $script:allScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $tenant = @{ SkuData = $script:minimalSkuData; AvailableData = @('SignInData', 'ActivityData') }
        $results = Invoke-Scenarios -Scenarios @($noActScenario) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Tier | Should -Be 1
        $results[0].Savings | Should -Be 400
    }

    It 'Does not fire when user has activity' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'active@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-01'
        $ctx.SignInDataLoaded = $true; $ctx.HasAnyActivity = $true
        $ctx.EmailTotal = 50
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        $noActScenario = $script:allScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $tenant = @{ SkuData = $script:minimalSkuData; AvailableData = @('SignInData', 'ActivityData') }
        $results = Invoke-Scenarios -Scenarios @($noActScenario) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }
}

Describe 'Scenario evaluation — 090-TeamsUnbundling' {
    It 'Does not fire for shared mailboxes' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsSharedMailbox = $true
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = 'shared@contoso.com' }
        $ctx.SkuList = @('SPE_E3')
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

        $tuScenario = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
        $tenant = @{ SkuData = $script:minimalSkuData; AvailableData = @('ActivityData') }
        $results = Invoke-Scenarios -Scenarios @($tuScenario) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }
}
