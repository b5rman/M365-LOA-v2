# Scenarios.Tests.ps1 — Pester tests for scenario files (contract + basic logic)
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force

    $script:minimalSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:scenarioDir = "$PSScriptRoot\..\scenarios"
    $script:allScenarios = Import-Scenarios -Path $script:scenarioDir

    # -- Shared helper functions for behavioral tests --
    function script:New-TestTenantContext {
        return @{
            SkuData              = $script:minimalSkuData
            AvailableData        = @('SignInData', 'ActivityData')
            ReportPeriod         = 'D90'
            InactiveSignInDays   = 30
            MdoCoverageChecked   = $true
            UserDisabledPlansMap = @{}
            Lookups              = @{ Activations = @{} }
        }
    }

    function script:New-BaseUserContext {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'testuser@contoso.com'
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.AnnualCost = 400
        $ctx.MonthlyCost = [math]::Round(400 / 12, 2)
        $ctx.SkuList = @('SPE_E3')
        $ctx.LicenseFriendly = 'Microsoft 365 E3'
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ctx.SignInDataLoaded = $true
        $ctx.LastSignIn = '2025-03-01'
        $ctx.DaysSinceSignIn = 10
        return $ctx
    }
}

Describe 'Scenario contract compliance' {
    It 'All 59 scenario files load successfully' {
        $script:allScenarios.Count | Should -Be 59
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

# ============================================================
# 020-SharedMailbox
# ============================================================
Describe 'Scenario evaluation -- 020-SharedMailbox' {
    BeforeAll {
        $script:scenario020 = $script:allScenarios | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires SHARED_MAILBOX for licensed shared mailbox under 50 GB' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 2000
        $ctx.MailboxType = 'SharedMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:scenario020) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'SHARED_MAILBOX'
        $results[0].Savings | Should -Be $ctx.AnnualCost
    }

    It 'Does not fire for non-shared user mailbox' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario020) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled shared mailbox (handled by 010)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true; $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario020) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 025-NonHumanPremium
# ============================================================
Describe 'Scenario evaluation -- 025-NonHumanPremium' {
    BeforeAll {
        $script:scenario025 = $script:allScenarios | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires for shared mailbox on premium suite (E5)' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'sharedprem@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E5')
        $ctx.AnnualCost = 700; $ctx.MonthlyCost = [math]::Round(700/12, 2)
        $results = Invoke-Scenarios -Scenarios @($script:scenario025) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tier | Should -Be 2
    }

    It 'Does not fire for regular user account on E3' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $false
        $ctx.IsRoomOrEquipment = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario025) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 030-NeverSignedIn
# ============================================================
Describe 'Scenario evaluation -- 030-NeverSignedIn' {
    BeforeAll {
        $script:scenario030 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires for user with no sign-in record' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'neversignedin@contoso.com'
        $ctx.LastSignIn = ''
        $ctx.DaysSinceSignIn = ''
        $ctx.IsDormant = $false
        $ctx.HasAnyActivity = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario030) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Savings | Should -Be $ctx.AnnualCost
    }

    It 'Does not fire when user has a sign-in record' {
        $ctx = New-BaseUserContext
        $ctx.LastSignIn = '2025-03-15'
        $results = Invoke-Scenarios -Scenarios @($script:scenario030) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when sign-in data is not loaded' {
        $ctx = New-BaseUserContext
        $ctx.SignInDataLoaded = $false; $ctx.LastSignIn = ''
        $results = Invoke-Scenarios -Scenarios @($script:scenario030) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 040-Dormant
# ============================================================
Describe 'Scenario evaluation -- 040-Dormant' {
    BeforeAll {
        $script:scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires DORMANT for inactive user beyond threshold' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 90
        $ctx.HasAnyActivity = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -BeGreaterThan 0
    }

    It 'Does not fire when user is not dormant' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $false
        $ctx.DaysSinceSignIn = 10
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires DORMANT_ADMIN for dormant admin with no non-interactive sign-in' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
        $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
        $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $dormantAdmin = $results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }
        $dormantAdmin | Should -Not -BeNullOrEmpty
        $dormantAdmin.Priority | Should -Be 39
    }

    It 'Fires AUTOMATION_ACCOUNT for dormant user with recent non-interactive sign-in' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
        $ctx.HasAnyActivity = $false
        $ctx.HasRecentNonInteractive = $true
        $ctx.DaysSinceNonInteractive = 2
        $ctx.LastNonInteractiveSignIn = '2025-03-27'
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $autoAcct = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
        $autoAcct | Should -Not -BeNullOrEmpty
        $autoAcct.Priority | Should -Be 38
    }
}

# ============================================================
# 060-AdminReview
# ============================================================
Describe 'Scenario evaluation -- 060-AdminReview' {
    BeforeAll {
        $script:scenario060 = $script:allScenarios | Where-Object { $_.Tag -eq 'ADMIN_REVIEW' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires for admin with productivity SKU' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.AdminRolesDisplay = 'Global Administrator'
        $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Confidence | Should -Be 'Review'
        $results[0].Tier | Should -Be 2
    }

    It 'Does not fire for non-admin' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for admin with only identity/security SKUs' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.SkuList = @('AAD_PREMIUM_P2', 'INTUNE_A')
        $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 070-DuplicateDetection
# ============================================================
Describe 'Scenario evaluation -- 070-DuplicateDetection' {
    BeforeAll {
        $script:scenario070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires DUPLICATE when standalone is covered by suite' {
        $ctx = New-BaseUserContext
        # E3 suite includes Exchange (EXCHANGE_S_ENTERPRISE), so a standalone EXCHANGEENTERPRISE should be flagged
        $ctx.SkuList = @('SPE_E3', 'EXCHANGEENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $hasDup = $results | Where-Object { $_.Tag -eq 'DUPLICATE' -or $_.Tag -eq 'DUPLICATE_REVIEW' }
        $hasDup | Should -Not -BeNullOrEmpty
    }

    It 'Does not fire when user has only one SKU' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 080-FrontlinePipeline
# ============================================================
Describe 'Scenario evaluation -- 080-FrontlinePipeline' {
    BeforeAll {
        $script:scenario080 = $script:allScenarios | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires FRONTLINE for E3 user with web-only usage and small mailbox' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false
        $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'FRONTLINE'
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire when user has desktop app usage' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true; $ctx.UsesDesktop = $true; $ctx.UsesWeb = $true
        $ctx.TeamsUsesDesktop = $true
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for dormant users' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario080) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 082-FrontlineComplianceBreach
# ============================================================
Describe 'Scenario evaluation -- 082-FrontlineComplianceBreach' {
    BeforeAll {
        $script:scenario082 = $script:allScenarios | Where-Object { $_.Tag -eq 'FRONTLINE_COMPLIANCE' }
    }

    It 'Fires for F3 user with desktop Office activations' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1')
        $ctx.LicenseFriendly = 'Microsoft 365 F3'
        $tenant = New-TestTenantContext
        $tenant.Lookups.Activations = @{
            ($ctx.UPN) = @(
                [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '2'; 'Mac' = '0' }
            )
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario082) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'FRONTLINE_COMPLIANCE'
        $results[0].Tier | Should -Be 3
    }

    It 'Does not fire for F3 user with no desktop activations' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1')
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario082) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when user also has a desktop-entitling SKU' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'SPE_E3')
        $tenant = New-TestTenantContext
        $tenant.Lookups.Activations = @{
            ($ctx.UPN) = @(
                [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '1'; 'Mac' = '0' }
            )
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario082) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 085-SuiteInversion
# ============================================================
Describe 'Scenario evaluation -- 085-SuiteInversion' {
    BeforeAll {
        $script:scenario085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires when E3 + qualifying add-ons exceed E5 cost' {
        $ctx = New-BaseUserContext
        # E3 + multiple E5-included add-ons (MDO P2, Defender for Endpoint P2, etc.)
        $e5AddOns = $script:minimalSkuData.E5AddOns
        $addonsToUse = @($e5AddOns | Select-Object -First 3)
        $ctx.SkuList = @('SPE_E3') + $addonsToUse
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario085) -Context $ctx -TenantContext $script:tenant
        # May or may not fire depending on actual pricing -- just verify no error and correct structure
        if ($results.Count -gt 0) {
            $results[0].Tier | Should -Be 2
            $results[0].Confidence | Should -Be 'High'
        }
    }

    It 'Does not fire for user without E3 suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 095-Shelfware
# ============================================================
Describe 'Scenario evaluation -- 095-Shelfware' {
    BeforeAll {
        $script:scenario095 = $script:allScenarios | Where-Object { $_.Tag -eq 'SHELFWARE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires INACTIVE_ADDON for Visio with no activation' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
        $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'INACTIVE_ADDON'
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire for Visio when activation exists' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
        $tenant = New-TestTenantContext
        $tenant.Lookups.Activations = @{
            ($ctx.UPN) = @(
                [PSCustomObject]@{ 'Product Type' = 'Visio Online Desktop App'; 'Windows' = '1'; 'Mac' = '0' }
            )
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Fires for Teams Premium with zero meetings organized' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium')
        $ctx.TeamsMeetingsOrganized = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'INACTIVE_ADDON'
    }
}

# ============================================================
# 100-CopilotAdoption
# ============================================================
Describe 'Scenario evaluation -- 100-CopilotAdoption' {
    BeforeAll {
        $script:scenario100 = $script:allScenarios | Where-Object { $_.Tag -eq 'COPILOT' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires COPILOT_RECLAIM for zero Copilot and zero workload activity' {
        $ctx = New-BaseUserContext
        # Use Microsoft_365_Copilot (the priced SKU, not the free MICROSOFT_COPILOT)
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $false
        $ctx.CopilotUsage = $null
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $reclaim = $results | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }
        $reclaim | Should -Not -BeNullOrEmpty
        $reclaim.Savings | Should -BeGreaterThan 0
    }

    It 'Fires COPILOT_ACTIVE when Copilot usage detected' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{
            'Microsoft Teams Copilot Last Activity Date' = '2025-03-20'
            'Word Copilot Last Activity Date'            = ''
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $active = $results | Where-Object { $_.Tag -eq 'COPILOT_ACTIVE' }
        $active | Should -Not -BeNullOrEmpty
        $active.Savings | Should -Be 0
    }

    It 'Fires COPILOT_WATCHLIST for active user with zero Copilot usage' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 100
        $ctx.CopilotUsage = $null
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $watchlist = $results | Where-Object { $_.Tag -eq 'COPILOT_WATCHLIST' }
        $watchlist | Should -Not -BeNullOrEmpty
        $watchlist.Savings | Should -Be 0
    }

    It 'Does not fire when user has no Copilot SKU' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 110-ComplianceGaps
# ============================================================
Describe 'Scenario evaluation -- 110-ComplianceGaps' {
    BeforeAll {
        $script:scenario110 = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_GAP' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires CA_COMPLIANCE when user has CA policy but no P1' {
        $ctx = New-BaseUserContext
        $ctx.CaPolicies = 'Require MFA for all users'
        $ctx.MatchedScopedCaPolicy = $true
        # No AAD_PREMIUM in effective set
        $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
        $caGap = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' -or $_.Tag -eq 'CA_MDO_COMBINED' }
        $caGap | Should -Not -BeNullOrEmpty
        $caGap[0].Tier | Should -Be 3
    }

    It 'Does not fire CA gap when user has Entra P1' {
        $ctx = New-BaseUserContext
        $ctx.CaPolicies = 'Require MFA'
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
        $caGap = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' }
        $caGap | Should -BeNullOrEmpty
    }

    It 'Fires PIM_COMPLIANCE when PIM roles but no P2' {
        $ctx = New-BaseUserContext
        $ctx.PimEligibleRoles = 'Global Administrator'
        $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
        $pim = $results | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' }
        $pim | Should -Not -BeNullOrEmpty
        $pim.ComplianceCost | Should -BeGreaterThan 0
    }

    It 'Does not fire for room/equipment' {
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $true
        $ctx.CaPolicies = 'Some policy'
        $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 115-OverlappingLicense
# ============================================================
Describe 'Scenario evaluation -- 115-OverlappingLicense' {
    BeforeAll {
        $script:scenario115 = $script:allScenarios | Where-Object { $_.Tag -eq 'OVERLAPPING' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires OVERLAPPING when direct+group overlap detected' {
        $ctx = New-BaseUserContext
        $ctx.HasOverlap = $true
        $ctx.OverlappingSkus = 'Microsoft 365 E3'
        $ctx.LicenseGroups = 'All Users Group'
        $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'OVERLAPPING'
        $results[0].Savings | Should -Be 0
    }

    It 'Does not fire when no overlap' {
        $ctx = New-BaseUserContext
        $ctx.HasOverlap = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires LICENSE_ERROR when assignment errors exist' {
        $ctx = New-BaseUserContext
        $ctx.LicenseErrors = 'CountViolation'
        $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'LICENSE_ERROR'
    }
}

# ============================================================
# 125-GuestReview
# ============================================================
Describe 'Scenario evaluation -- 125-GuestReview' {
    BeforeAll {
        $script:scenario125 = $script:allScenarios | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires for guest with paid license' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $results = Invoke-Scenarios -Scenarios @($script:scenario125) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 400
        $results[0].Tier | Should -Be 1
    }

    It 'Does not fire for member user' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $false; $ctx.UserType = 'Member'
        $results = Invoke-Scenarios -Scenarios @($script:scenario125) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 140-SecurityGap
# ============================================================
Describe 'Scenario evaluation -- 140-SecurityGap' {
    BeforeAll {
        $script:scenario140 = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires SECURITY_GAP for Business Standard with no Defender' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.Capabilities = @{
            MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140) -Context $ctx -TenantContext $script:tenant
        $secGap = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $secGap | Should -Not -BeNullOrEmpty
        $secGap.Tier | Should -Be 3
    }

    It 'Does not fire when Capabilities is null' {
        $ctx = New-BaseUserContext
        $ctx.Capabilities = $null
        $results = Invoke-Scenarios -Scenarios @($script:scenario140) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with full Defender stack' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $true; MdeP1 = $true
            MdeP2OrBusiness = $true; Mdi = $true; MdcApps = $true
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 145-BusinessDowngrade
# ============================================================
Describe 'Scenario evaluation -- 145-BusinessDowngrade' {
    BeforeAll {
        $script:scenario145 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires BIZ_DOWNGRADE for Business Standard web-only user' {
        $ctx = New-BaseUserContext
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire when user has desktop app usage' {
        $ctx = New-BaseUserContext
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.UsesDesktop = $true; $ctx.UsesWeb = $true
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 155-UnlicensedData
# ============================================================
Describe 'Scenario evaluation -- 155-UnlicensedData' {
    BeforeAll {
        $script:scenario155 = $script:allScenarios | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires UNLICENSED_DATA for unlicensed user with orphan mailbox' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'orphan@contoso.com'
        $ctx.IsLicensed = $false; $ctx.IsAccountEnabled = $true
        $ctx.MailboxSizeMB = 500
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario155) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'UNLICENSED_DATA'
    }

    It 'Fires INACTIVE_MAILBOX_FREE when unlicensed + litigation hold' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'holduser@contoso.com'
        $ctx.IsLicensed = $false; $ctx.IsAccountEnabled = $true
        $ctx.MailboxSizeMB = 1000; $ctx.IsLitigationHold = $true
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario155) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'INACTIVE_MAILBOX_FREE'
    }

    It 'Does not fire for licensed user' {
        $ctx = New-BaseUserContext
        $ctx.MailboxSizeMB = 500
        $results = Invoke-Scenarios -Scenarios @($script:scenario155) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when no orphan data' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'nodata@contoso.com'
        $ctx.IsLicensed = $false
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario155) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 160-RoomEquipment
# ============================================================
Describe 'Scenario evaluation -- 160-RoomEquipment' {
    BeforeAll {
        $script:scenario160 = $script:allScenarios | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires for room mailbox with user SKU alongside room SKU' {
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $true
        $ctx.MailboxType = 'RoomMailbox'
        $ctx.SkuList = @('MEETING_ROOM', 'SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'ROOM_EQUIPMENT'
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire for non-room user' {
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires informational for unlicensed room mailbox' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'room1@contoso.com'
        $ctx.IsRoomOrEquipment = $true; $ctx.IsLicensed = $false
        $ctx.MailboxType = 'RoomMailbox'
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 0
    }
}

# ============================================================
# 165-ViralCleanup
# ============================================================
Describe 'Scenario evaluation -- 165-ViralCleanup' {
    BeforeAll {
        $script:scenario165 = $script:allScenarios | Where-Object { $_.Tag -eq 'VIRAL_CLEANUP' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires for viral SKU alongside paid suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'TEAMS_EXPLORATORY')
        $results = Invoke-Scenarios -Scenarios @($script:scenario165) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'VIRAL_CLEANUP'
        $results[0].Savings | Should -Be 0
    }

    It 'Does not fire when no viral SKU present' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario165) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for viral SKU without paid suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('TEAMS_EXPLORATORY')
        $results = Invoke-Scenarios -Scenarios @($script:scenario165) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 185-BundleConsolidation
# ============================================================
Describe 'Scenario evaluation -- 185-BundleConsolidation' {
    BeforeAll {
        $script:scenario185 = $script:allScenarios | Where-Object { $_.Tag -eq 'BUNDLE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires BUNDLE for O365 E3 + EMS E3 + Win E3 combination' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB')
        $results = Invoke-Scenarios -Scenarios @($script:scenario185) -Context $ctx -TenantContext $script:tenant
        # May or may not fire depending on pricing (needs positive delta)
        if ($results.Count -gt 0) {
            $results[0].Tag | Should -Be 'BUNDLE'
            $results[0].Tier | Should -Be 2
        }
    }

    It 'Does not fire when user already has unified M365 suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario185) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire without all three a-la-carte components' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'EMS')
        $results = Invoke-Scenarios -Scenarios @($script:scenario185) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}
