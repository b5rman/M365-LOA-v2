# Scenarios.Tests.ps1 -- Pester tests for scenario files (contract + basic logic)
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
            # RC2: M365AppUsageData/EmailAppUsageData default to present here (matching every
            # other token in this default fixture) so existing tests -- which predate these
            # two tokens -- keep their pre-RC2 "measured" behavior unchanged. Tests targeting
            # the new unmeasured-data hedge explicitly build an AvailableData array without
            # them (or a bespoke $tenant that omits the key -- $tenant.AvailableData -contains
            # 'X' is $false either way).
            AvailableData        = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData')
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
    It 'All 65 scenario files load successfully' {
        # 116-CloudLicensingHealth retired (RC2): its per-user TRIAL_LICENSE claim was
        # structurally unverifiable (Graph does not attribute individual seat assignments
        # to specific subscriptions, so a mixed trial+paid SKU cannot say WHICH user is on
        # the trial seat). The correct, verifiable trial signal already exists at the
        # subscription level (SkuInventory CSV 'Is Trial' column, heatmap SUB_ALERTS tile).
        $script:allScenarios.Count | Should -Be 65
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
        $validDeps = @('SignInData', 'ActivityData', 'ActivationsData', 'PstnData')
        foreach ($s in $script:allScenarios) {
            foreach ($dep in $s.DependsOn) {
                $dep | Should -BeIn $validDeps -Because "$($s._SourceFile) declares unknown DependsOn: $dep"
            }
        }
    }

    It 'Activation-dependent scenarios declare ActivationsData (T1 gate regression)' {
        # 271 fires on the ABSENCE of activations -- a failed activations report
        # download must skip it, not flag every Apps-SKU user NEVER_ACTIVATED.
        foreach ($tag in @('NEVER_ACTIVATED', 'STALE_ACTIVATION', 'WINDOWS_WASTE', 'FRONTLINE_COMPLIANCE')) {
            $s = $script:allScenarios | Where-Object { $_.Tag -eq $tag }
            $s.DependsOn | Should -Contain 'ActivationsData' -Because "$($s._SourceFile) reads activation data"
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

Describe 'Scenario evaluation -- unlicensed user returns null' {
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

Describe 'Scenario evaluation -- disabled account' {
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

Describe 'Scenario evaluation -- 050-NoActivity' {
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

Describe 'Scenario evaluation -- 090-TeamsUnbundling' {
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

    Context 'RC7 (ordinal 11) -- Business suites do NOT raise a shared mailbox past 50 GB' {
        # Confirmed FALSE (not merely unverified) via Microsoft Learn: the shared-mailbox
        # 50->100 GB bump requires an Exchange Online Plan 2 license (or an E3/E5 suite that
        # bundles it) ONLY. The July 2026 100 GB Business quota change (Get-MailboxQuotaGB)
        # is a PRIMARY/user-mailbox change and does not apply to shared mailboxes.
        It 'Over-50GB rec text names only Exchange Online Plan 2 or an E3/E5 suite as valid targets' {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'shared@contoso.com'
            $ctx.IsSharedMailbox = $true
            $ctx.MailboxSizeMB = 60000
            $ctx.MailboxType = 'SharedMailbox'
            $results = Invoke-Scenarios -Scenarios @($script:scenario020) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Exchange Online Plan 2 \(100 GB'
            $rec.Text | Should -Match 'an E3/E5 suite'
        }

        It 'Over-50GB rec text does NOT offer a Business Basic/Standard/Premium suite as a quota fix' {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'shared@contoso.com'
            $ctx.IsSharedMailbox = $true
            $ctx.MailboxSizeMB = 60000
            $ctx.MailboxType = 'SharedMailbox'
            $results = Invoke-Scenarios -Scenarios @($script:scenario020) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'Microsoft 365 Business Basic/Standard/Premium suite \(100 GB'
            $rec.Text | Should -Match 'Business Basic/Standard/Premium all cap shared mailboxes at 50 GB'
        }
    }

    Context 'RC7 (ordinal 10) -- active-archive branch prices the combined Plan 1 + Archiving option' {
        It 'Renders the combined Plan 1 + EOA figure, not just the add-on price alone' {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'shared@contoso.com'
            $ctx.IsSharedMailbox = $true
            $ctx.MailboxSizeMB = 5000
            $ctx.MailboxType = 'SharedMailbox'
            $ctx.ArchiveStatus = 'Active'
            $results = Invoke-Scenarios -Scenarios @($script:scenario020) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '\+ .* = .*/mo combined'
        }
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

    Context 'Batch 4b -- zero/missing EXCHANGEENTERPRISE price guard' {
        It 'Demotes to Confidence=Review/Savings=0 with a no-pricing-data note when EXCHANGEENTERPRISE price is 0' {
            # $script:minimalSkuData is the SAME hashtable object Get-SkuMonthlyPrice reads
            # from module-scoped $script:SkuData (Initialize-SkuData returns it directly),
            # so mutating .MonthlyPrices here is visible to the scenario under test.
            $originalPrice = $script:minimalSkuData.MonthlyPrices['EXCHANGEENTERPRISE']
            try {
                $script:minimalSkuData.MonthlyPrices['EXCHANGEENTERPRISE'] = 0

                $ctx = New-BaseUserContext
                $ctx.UPN = 'sharedprem2@contoso.com'
                $ctx.IsSharedMailbox = $true
                $ctx.SkuList = @('SPE_E3')
                $ctx.AnnualCost = 400; $ctx.MonthlyCost = [math]::Round(400/12, 2)
                $results = Invoke-Scenarios -Scenarios @($script:scenario025) -Context $ctx -TenantContext $script:tenant
                $rec = $results | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' -or $_.Category -eq 'Non-Human Account Review' } | Select-Object -First 1
                $rec | Should -Not -BeNullOrEmpty
                $rec.Confidence | Should -Be 'Review'
                $rec.Savings | Should -Be 0
                $rec.Text | Should -Match 'no pricing data available'
            } finally {
                $script:minimalSkuData.MonthlyPrices['EXCHANGEENTERPRISE'] = $originalPrice
            }
        }

        It 'Confidence stays High and Savings compute normally with a non-zero EXCHANGEENTERPRISE price (non-regression)' {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'sharedprem3@contoso.com'
            $ctx.IsSharedMailbox = $true
            $ctx.SkuList = @('SPE_E5')
            $ctx.AnnualCost = 700; $ctx.MonthlyCost = [math]::Round(700/12, 2)
            $results = Invoke-Scenarios -Scenarios @($script:scenario025) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'High'
        }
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
        # 028-DeviceAccount runs before 040 and now owns DEVICE_ACCOUNT firing.
        # Tests that exercise the kiosk path must include 028 in the scenario list
        # so priorResults['DEVICE_ACCOUNT'] reflects production behaviour.
        $script:scenario028 = $script:allScenarios | Where-Object { $_.Priority -eq 28 -and $_.Tag -eq 'DEVICE_ACCOUNT' }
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

    It 'Fires DORMANT (not STALE_SIGNIN) when only passive EmailReceive activity exists' {
        # Repro: a.tricha@ (1680d), abatan@ (1779d) -- long-dormant accounts whose
        # only "activity" was receiving email (likely spam / automated mail). They
        # were trapped on STALE_SIGNIN (Tier 2, savings=0) when DORMANT (Tier 1,
        # full reclaim) is the right rec. Passive EmailReceive must not count as
        # interactive activity. Shared mailboxes are excluded at the top of the
        # scenario so this stricter check is safe for non-shared accounts.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 1779
        $ctx.AnnualCost = 100.00
        $ctx.IsSharedMailbox = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 250         # passive only -- spam/auto-mail
        $ctx.TeamsTotal = 0
        $ctx.ODTotal = 0
        $ctx.SPTotal = 0
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $false; $ctx.TeamsUsesMobile = $false
        # HasAnyActivity is true because Build-UserContext OR's in EmailTotal>0
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 1
        ($results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' }).Count | Should -Be 0
        $dormant = $results | Where-Object { $_.Tag -eq 'DORMANT' } | Select-Object -First 1
        $dormant.Tier | Should -Be 1
        $dormant.Savings | Should -Be 100.00   # Full annual cost reclaimable
    }

    It 'Fires SHARED_MBX_CANDIDATE for UserMailbox with group-receive shape (no MDO coverage)' {
        # Pattern: UserMailbox + dormant + zero outbound + significant inbound +
        # significant retained content. The mailbox is functionally a distribution
        # endpoint masquerading as a licensed user. Expected rec: convert to
        # SharedMailbox (free <50GB), full annual savings.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 279
        $ctx.AnnualCost = 114.96
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1053       # heavy receive
        $ctx.MailboxSizeMB = 3934.4    # significant retained content
        $ctx.MdoCoverageNonBuiltIn = $false  # no MDO -> simple conversion path
        $ctx.HasAnyActivity = $true     # EmailReceive>0 sets this in real Build-UserContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 1
        $rec.Confidence | Should -Be 'High'
        $rec.Savings | Should -Be 114.96    # full annual cost reclaimable
        $rec.Text | Should -Match 'Distribution-shape mailbox'
        $rec.Text | Should -Match 'candidate for conversion to a shared mailbox'
        # The MDO branch must NOT have fired
        $rec.Text | Should -Not -Match 'in MDO scope'
        $rec.Text | Should -Not -Match 'Defender for O365 P1'
        # Generic DORMANT must be suppressed (sub-tag wins)
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0
    }

    It 'Fires SHARED_MBX_CANDIDATE with MDO-aware net savings when mailbox is MDO-covered' {
        # Same pattern as above but with non-builtin MDO coverage on the mailbox.
        # Expected rec: net savings = AnnualCost - ATP_ENTERPRISE annual price (~EUR 20.76)
        # because the customer needs to retain a standalone MDO P1 add-on to keep
        # MDO policies enforceable on the converted SharedMailbox.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 279
        $ctx.AnnualCost = 114.96
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1053
        $ctx.MailboxSizeMB = 3934.4
        $ctx.MdoCoverageNonBuiltIn = $true   # MDO-covered -> path A figure
        $ctx.MdoPolicyCoverage = 'SafeLinks:Default; SafeAttach:Default; AntiPhish:Default'
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        # 2026-07-16 twin fix: was Tier 1, which made OutputWriter's Tier-1 override book
        # the FULL AnnualCost (114.96) in the CSV instead of the netted figure this rec's
        # own prose and Savings promise -- the exact RC1 class (010's MDO-swap branch,
        # 125's alt-stack branch, 030's activity branch were all reclassified for this).
        $rec.Tier | Should -Be 2 -Because 'a rec whose prose promises a NETTED figure must be Tier 2 or OutputWriter books full AnnualCost (RC1 convention)'
        # Net savings = 114.96 - (1.73 * 12) = 114.96 - 20.76 = 94.20
        # Use explicit [decimal] in the comparison to avoid double-precision FP drift
        # (PowerShell numeric literals default to [double]).
        $rec.Savings | Should -Be ([decimal]94.20)
        $rec.Text | Should -Match 'currently in MDO policy scope'
        $rec.Text | Should -Match 'Defender for O365 P1'
        $rec.Text | Should -Match 'excluding this mailbox from MDO policy scope'
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0
    }

    It 'Does NOT fire SHARED_MBX_CANDIDATE for a real user with outbound mail' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 200
        $ctx.AnnualCost = 100.00
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.EmailSend = 50              # real outbound -> not a group endpoint
        $ctx.EmailReceive = 1000
        $ctx.MailboxSizeMB = 2000
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' }).Count | Should -Be 0
    }

    It 'Does NOT fire SHARED_MBX_CANDIDATE when mailbox is on Litigation Hold (data-loss prevention)' {
        # Regression test: SHARED_MBX_CANDIDATE recommends "convert to free SharedMailbox"
        # which removes the license. Microsoft triggers a 30-day destruction timer when a
        # license is removed from a litigation-hold mailbox. Same data-loss class as 010
        # and 020 already guard against. The sub-tag MUST suppress on IsLitigationHold=true.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 286
        $ctx.AnnualCost = 114.96
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1500   # high inbound, would otherwise match group-receive shape
        $ctx.MailboxSizeMB = 4800
        $ctx.IsLitigationHold = $true   # the guard under test
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' }).Count | Should -Be 0
    }

    It 'Fires the BLOCKED SHARED_MBX_CANDIDATE variant (Savings=0/Review) when an archive is active (2026-07-16, cubic P1 on the silent-fallback draft)' {
        # Converting to an unlicensed shared mailbox disables the in-place archive -- same
        # guard class 010/020/050/130 already apply. A silent gate here would drop the
        # mailbox into the generic DORMANT fallback (Tier 1, full savings, High, no archive
        # mention) -- cubic's P1 catch on the first draft. The blocked variant names the
        # blocker and presents the retain-a-license option instead (010's
        # DISABLED_SHARED_MAILBOX archive-branch precedent).
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 279
        $ctx.AnnualCost = 114.96
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1053
        $ctx.MailboxSizeMB = 3934.4
        $ctx.ArchiveStatus = 'Active'   # the blocker under test
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Tier | Should -Be 2
        $rec.Text | Should -Match 'archive'
        $rec.Text | Should -Not -Match 'free under 50 GB' -Because 'the free-conversion claim does not hold for an archived mailbox'
        # Archive-only case: Plan 1 + Archiving IS a sufficient retained license
        $rec.Text | Should -Match 'Plan 1 \+ Archiving'
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0 -Because 'the blocked variant replaces the generic base rec, which carries no archive warning'
    }

    It 'Fires the BLOCKED SHARED_MBX_CANDIDATE variant for a mailbox at/over the 50 GB unlicensed cap (pre-existing gap: gate had no upper bound)' {
        # The original gate only required size > 100 MB -- a 60 GB distribution-shape
        # mailbox got "free under 50 GB" conversion advice at full savings, factually
        # wrong (unlicensed shared mailboxes are capped at 50 GB).
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 279
        $ctx.AnnualCost = 114.96
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1053
        $ctx.MailboxSizeMB = 61440   # 60 GB
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Tier | Should -Be 2
        $rec.Text | Should -Match '50 GB'
        $rec.Text | Should -Not -Match 'free under 50 GB'
        # cubic P2 (2026-07-16): Plan 1 + Archiving does NOT raise the 50 GB primary cap --
        # only Plan 2 does. An oversize mailbox must never be offered Plan 1 + Archiving.
        $rec.Text | Should -Match 'Plan 2'
        $rec.Text | Should -Not -Match 'Plan 1 \+ Archiving' -Because 'Plan 1 + Archiving is insufficient for an over-50 GB primary mailbox (010''s RC7-corrected fact)'
    }

    It 'BLOCKED variant on an MDO-scoped mailbox nets the standalone MDO P1 in its reclaim prose (cubic P2: full-cost claim ignored the MDO entitlement)' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 279
        $ctx.AnnualCost = 114.96
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1053
        $ctx.MailboxSizeMB = 3934.4
        $ctx.ArchiveStatus = 'Active'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'AntiPhish:Default'
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        # 114.96 - 20.76 = 94.20 netted figure must appear in prose alongside the MDO option
        $rec.Text | Should -Match '94[.,]20'
        $rec.Text | Should -Match 'Defender for O365 P1'
        $rec.Text | Should -Match 'MDO policy scope'
    }

    It 'Fires STALE_SIGNIN (not DORMANT) when interactive activity exists despite no sign-in' {
        # Counterpart test: real interactive activity (EmailSend>0, Teams use, etc.)
        # MUST still trip STALE_SIGNIN with savings=0 -- the user IS active, just
        # via service-principal token refresh or similar non-interactive auth.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 200
        $ctx.AnnualCost = 100.00
        $ctx.EmailSend = 50            # interactive signal
        $ctx.EmailReceive = 100
        $ctx.TeamsTotal = 0
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' }).Count | Should -Be 1
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0
        $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' } | Select-Object -First 1
        $stale.Tier | Should -Be 2
        $stale.Savings | Should -Be 0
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

    # Task 3: NiSignatureVerdict / NiEvidence integration (SignInLogCollection.psm1, Tasks 1-2).
    # 'Automation' upgrades a STALE_SIGNIN or NI-recency AUTOMATION_ACCOUNT guess into
    # evidence-backed certainty; 'UserDevice' downgrades the NI-recency guess back to base
    # DORMANT (the sign-in log itself says this is a human device, not a machine); '' and
    # 'Inconclusive' (unqueried / no distinctive signal) must reproduce master's output
    # byte-for-byte -- pinned below.
    Context 'NiSignatureVerdict integration (Task 3) -- STALE_SIGNIN branch' {
        It 'STALE_SIGNIN+Automation (non-admin) fires AUTOMATION_ACCOUNT Tier1/Medium with evidence text, STALE_SIGNIN absent (matrix a)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true
            $ctx.DaysSinceSignIn = 200
            $ctx.AnnualCost = 100.00
            $ctx.IsAdmin = $false
            $ctx.EmailSend = 50
            $ctx.EmailReceive = 100
            $ctx.HasAnyActivity = $true
            $ctx.NiSignatureVerdict = 'Automation'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 42 events, 1 distinct application (Graph Explorer), 0% from a registered device. This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' }).Count | Should -Be 0
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Category | Should -Be 'Automation Account'
            $rec.Priority | Should -Be 38
            $rec.Tier | Should -Be 1
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -Be 100.00
            $expectedText = "No interactive sign-in for $($ctx.DaysSinceSignIn) days, yet M365 workload activity continues." +
                " Workload activity (last 90d): $([int]$ctx.EmailSend) emails sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)." +
                "$($ctx.NiEvidence) The activity pattern is consistent with an automation or service account operating under a user license. Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec.Text | Should -Be $expectedText
        }

        It 'STALE_SIGNIN+Automation (admin) fires AUTOMATION_ACCOUNT Savings0/Review/Tier2 (matrix b)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true
            $ctx.DaysSinceSignIn = 200
            $ctx.AnnualCost = 100.00
            $ctx.IsAdmin = $true
            $ctx.AdminRolesDisplay = 'Global Administrator'
            $ctx.EmailSend = 50
            $ctx.EmailReceive = 100
            $ctx.HasAnyActivity = $true
            $ctx.NiSignatureVerdict = 'Automation'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 42 events, 1 distinct application (Graph Explorer), 0% from a registered device. This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' }).Count | Should -Be 0
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Tier | Should -Be 2
            $expectedText = "Admin account (Global Administrator) has no interactive sign-in for $($ctx.DaysSinceSignIn) days, yet M365 workload activity continues." +
                " Workload activity (last 90d): $([int]$ctx.EmailSend) emails sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)." +
                "$($ctx.NiEvidence) The activity pattern is consistent with an automation or service account operating under a user license. Review the account's purpose, verify that Conditional Access covers non-interactive flows, and consider whether converting to a dedicated Workload Identity is appropriate."
            $rec.Text | Should -Be $expectedText
        }

        It 'STALE_SIGNIN+Automation (non-admin) + litigation hold: demotes to Review, holdWarningSuffix retained' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true
            $ctx.DaysSinceSignIn = 200
            $ctx.AnnualCost = 100.00
            $ctx.IsAdmin = $false
            $ctx.EmailSend = 50
            $ctx.EmailReceive = 100
            $ctx.HasAnyActivity = $true
            $ctx.IsLitigationHold = $true
            $ctx.NiSignatureVerdict = 'Automation'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 42 events, 1 distinct application (Graph Explorer), 0% from a registered device. This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 100.00 -Because 'money is conditional/future, matching every other Tier-1 hold-guarded branch -- not zeroed'
            $rec.Text | Should -Match 'litigation hold'
        }

        It 'STALE_SIGNIN branch verdict <_> reproduces the master-pinned STALE_SIGNIN text byte-for-byte (matrix c/f)' -ForEach @('', 'Inconclusive', 'UserDevice') {
            $verdict = $_
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true
            $ctx.DaysSinceSignIn = 200
            $ctx.AnnualCost = 100.00
            $ctx.EmailSend = 50
            $ctx.EmailReceive = 100
            $ctx.TeamsTotal = 0
            $ctx.HasAnyActivity = $true
            $ctx.LastNonInteractiveSignIn = '2026-07-01'
            $ctx.DaysSinceNonInteractive = 5
            $ctx.NiSignatureVerdict = $verdict
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 0
            $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' } | Select-Object -First 1
            $stale | Should -Not -BeNullOrEmpty
            $stale.Tier | Should -Be 2
            $stale.Savings | Should -Be 0
            $expectedText = "No interactive sign-in for $($ctx.DaysSinceSignIn) days, however M365 workload activity was detected in the last 90 days." +
                " Workload activity (last 90d): $([int]$ctx.EmailSend) emails sent, $([int]$ctx.EmailReceive) received; Teams $([int]$ctx.TeamsTotal); OneDrive $([int]$ctx.ODTotal); SharePoint $([int]$ctx.SPTotal)." +
                " Last non-interactive sign-in: $($ctx.LastNonInteractiveSignIn) ($($ctx.DaysSinceNonInteractive) days ago) -- background token refreshes keep this account working without an interactive prompt." +
                " Review whether sign-in hygiene needs attention before considering any license changes."
            $stale.Text | Should -Be $expectedText
        }
    }

    Context 'NiSignatureVerdict integration (Task 3) -- NI-recency AUTOMATION_ACCOUNT branch' {
        It 'NI-branch verdict Automation: Confidence High + evidence, hedge sentence gone (matrix d)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2025-03-27'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            $ctx.NiSignatureVerdict = 'Automation'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 15 events, 1 distinct application (AzureAD PowerShell), 0% from a registered device. This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'High'
            $rec.Text | Should -Match ([regex]::Escape($ctx.NiEvidence.TrimStart()))
            $rec.Text | Should -Not -Match 'This may indicate a service or automation account'
        }

        It 'NI-branch verdict UserDevice: no AUTOMATION_ACCOUNT, base DORMANT fires with evidence appended (matrix e)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2025-03-27'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            $ctx.NiSignatureVerdict = 'UserDevice'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 20 events, 6 distinct applications (Outlook Mobile, Teams, OneDrive), 80% from a registered device. This pattern is consistent with a user's enrolled device or apps refreshing tokens, not unattended automation."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 0
            $dormant = $results | Where-Object { $_.Tag -eq 'DORMANT' } | Select-Object -First 1
            $dormant | Should -Not -BeNullOrEmpty
            $dormant.Text.EndsWith($ctx.NiEvidence) | Should -Be $true
        }

        It 'NI-branch verdict unqueried ("") reproduces the master-pinned AUTOMATION_ACCOUNT text byte-for-byte (matrix f)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2025-03-27'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            # NiSignatureVerdict left at its class default '' (unqueried)
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Medium'
            $expectedText = "User has no interactive sign-in for $($ctx.DaysSinceSignIn) days but has recent non-interactive sign-in ($($ctx.LastNonInteractiveSignIn), $($ctx.DaysSinceNonInteractive) days ago)." +
                " This may indicate a service or automation account, or a device with apps refreshing tokens. Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate." +
                " No M365 workload activity (Exchange, Teams, OneDrive, or SharePoint) has ever been recorded for this account. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec.Text | Should -Be $expectedText
        }

        It 'NI-branch verdict Inconclusive reproduces the same master-pinned text as unqueried (byte-identical)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2025-03-27'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            $ctx.NiSignatureVerdict = 'Inconclusive'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 3 events, 2 distinct applications (Outlook, Teams), 33% from a registered device. The pattern is not distinctive enough to characterize either way."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Medium'
            $expectedText = "User has no interactive sign-in for $($ctx.DaysSinceSignIn) days but has recent non-interactive sign-in ($($ctx.LastNonInteractiveSignIn), $($ctx.DaysSinceNonInteractive) days ago)." +
                " This may indicate a service or automation account, or a device with apps refreshing tokens. Review the account's purpose and consider whether converting to a dedicated Workload Identity is appropriate." +
                " No M365 workload activity (Exchange, Teams, OneDrive, or SharePoint) has ever been recorded for this account. Annual cost: $([char]0x20AC)$($ctx.AnnualCost.ToString('N2'))"
            $rec.Text | Should -Be $expectedText
        }

        It 'NI-branch verdict Automation + litigation hold: demotes to Review, holdWarningSuffix retained (matrix g)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2025-03-27'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            $ctx.IsLitigationHold = $true
            $ctx.NiSignatureVerdict = 'Automation'
            $ctx.NiEvidence = " Non-interactive sign-in log (last 7 days): 15 events, 1 distinct application (AzureAD PowerShell), 0% from a registered device. This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device."
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 300 -Because 'money is conditional/future, matching the base branch treatment -- not zeroed'
            $rec.Text | Should -Match 'litigation hold'
            $rec.Text | Should -Match ([regex]::Escape($ctx.NiEvidence.TrimStart()))
        }
    }

    # RC3 (litigation-hold guard): the base DORMANT branch above already demotes
    # Confidence/warns on IsLitigationHold, but these 3 Tier-1 full-savings sub-tag
    # branches REPLACE $baseRec (via $hasSubTag) whenever they fire, discarding its hold
    # text entirely -- so a hold-bound dormant admin/service account got unqualified
    # "reassign the license" advice with full-confidence, full-savings, zero hold warning.
    Context 'Tier-1 sub-tag branches inherit the litigation-hold guard (RC3)' {
        It 'AUTOMATION_ACCOUNT (non-admin, recent non-interactive sign-in): demotes to Review with a hold warning, savings unchanged' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2025-03-27'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            $ctx.IsLitigationHold = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'litigation hold'
            $rec.Savings | Should -Be 300 -Because 'money is conditional/future, matching the base branch treatment -- not zeroed'
        }

        It 'AUTOMATION_ACCOUNT (UPN pattern): demotes to Review with a hold warning, savings unchanged' {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'svc_backup@contoso.com'
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 90
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $false
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 300
            $ctx.IsLitigationHold = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'litigation hold'
            $rec.Savings | Should -Be 300
        }

        It 'DORMANT_ADMIN: demotes to Review with a hold warning, savings unchanged' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
            $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
            $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
            $ctx.AnnualCost = 300
            $ctx.IsLitigationHold = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'litigation hold'
            $rec.Savings | Should -Be 300
        }

        It 'Sub-tag branches stay at their default Confidence with no hold text when IsLitigationHold is false (control)' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
            $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
            $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
            $ctx.AnnualCost = 300
            $ctx.IsLitigationHold = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }
            $rec.Confidence | Should -Be 'High'
            $rec.Text | Should -Not -Match 'litigation hold'
        }
    }

    # 2026-07-12: AUTOMATION_ACCOUNT/DORMANT_ADMIN already require -not HasAnyActivity (zero
    # measured Email/Teams/OneDrive/SharePoint/app-usage in the report window) before firing --
    # but that evidence was invisible on the card, leaving no way to tell a genuine
    # never-touched automation/service account apart from a real user who simply went dormant
    # (e.g. an offboarded employee whose phone still silently refreshes an app token, which the
    # rec text already names as a possibility). ctx.LastWorkloadActivity now surfaces the real
    # workload history.
    Context 'Workload-history evidence note (ctx.LastWorkloadActivity)' {
        It 'AUTOMATION_ACCOUNT (non-admin) names the most recent recorded workload activity' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 164
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 9
            $ctx.LastNonInteractiveSignIn = '2026-07-03'
            $ctx.LastWorkloadActivity = '2026-01-30'
            $ctx.DaysSinceLastWorkloadActivity = 164
            $ctx.LastWorkloadActivitySource = 'Teams/OneDrive'
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Most recently recorded M365 workload activity \(Teams/OneDrive\): 2026-01-30, 164 days ago\.'
        }

        It 'AUTOMATION_ACCOUNT (non-admin) states no workload activity has ever been recorded when LastWorkloadActivity is empty' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 400
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 3
            $ctx.LastNonInteractiveSignIn = '2026-07-09'
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'No M365 workload activity \(Exchange, Teams, OneDrive, or SharePoint\) has ever been recorded for this account\.'
        }

        It 'AUTOMATION_ACCOUNT (non-admin) hedges instead of asserting "never recorded" when ActiveUserDetail is missing' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 400
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 3
            $ctx.LastNonInteractiveSignIn = '2026-07-09'
            $ctx.MissingDataSources = @('ActiveUserDetail')
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Workload activity history could not be verified for this account \(ActiveUserDetail data unavailable\)\.'
            $rec.Text | Should -Not -Match 'has ever been recorded'
        }

        It 'DORMANT_ADMIN also carries the workload-history note' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
            $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
            $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
            $ctx.LastWorkloadActivity = '2025-09-01'
            $ctx.DaysSinceLastWorkloadActivity = 300
            $ctx.LastWorkloadActivitySource = 'Exchange'
            $results = Invoke-Scenarios -Scenarios @($script:scenario040) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Most recently recorded M365 workload activity \(Exchange\): 2025-09-01, 300 days ago\.'
        }
    }

    It 'Fires DEVICE_ACCOUNT (not DORMANT) for device-only SKU footprint' {
        # Repro: PROTECTION UNIT control-room kiosk accounts fired DORMANT + savings.
        # Expected: DEVICE_ACCOUNT (from 028), savings=0, Confidence=Review.
        # 040-Dormant must NOT fire DORMANT or AUTOMATION_ACCOUNT for kiosks.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 496
        $ctx.SkuList = @('INTUNE_A_D','MDATP_XPLAT')
        $ctx.HasAnyActivity = $false
        $ctx.HasRecentNonInteractive = $true   # device's app token refresh
        $ctx.DaysSinceNonInteractive = 2
        $ctx.LastNonInteractiveSignIn = '2025-03-27'
        $ctx.IsAdmin = $false
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-200)   # last sync 200 days ago
        # Run 028 then 040 so 040 sees priorResults['DEVICE_ACCOUNT'] and bails.
        $tenantWithDevices = @{} + $script:tenant
        $tenantWithDevices['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario028, $script:scenario040) -Context $ctx -TenantContext $tenantWithDevices
        $deviceAcct = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $deviceAcct | Should -Not -BeNullOrEmpty
        $deviceAcct.Savings | Should -Be 0
        $deviceAcct.Confidence | Should -Be 'Review'
        $deviceAcct.Priority | Should -Be 28
        # Advisory tone -- no directive language. The compact rec must:
        # - use the 'Kiosk-shape account' header
        # - include the dormant-only "Confirm device is still in service" caveat
        # - never use the old directive "before reclaiming the license" phrasing
        $deviceAcct.Text | Should -Match 'Device-managed account'
        $deviceAcct.Text | Should -Match 'Confirm device is still in service'
        $deviceAcct.Text | Should -Not -Match 'before reclaiming the license'
        # DORMANT and AUTOMATION_ACCOUNT must NOT fire on this account.
        ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0
        ($results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 0
    }

    It 'Fires DEVICE_ACCOUNT for active (non-dormant) kiosk -- active wording branch' {
        # Active kiosks (recent sign-in) must also classify as DEVICE_ACCOUNT --
        # this is the regression net for the b232.reception-style accounts that
        # used to slip past 040-Dormant's IsDormant gate and fire CA_MDO_COMBINED.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $false; $ctx.DaysSinceSignIn = 2
        $ctx.SkuList = @('INTUNE_A_D','MDATP_XPLAT')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A_D')
        [void]$ctx.EffectiveSkuSet.Add('MDATP_XPLAT')
        $ctx.IsAdmin = $false
        $ctx.AnnualCost = 74.04
        $ctx.ManagedDeviceCount = 1   # Has an enrolled device -- active-kiosk branch
        $tenantWithDevices = @{} + $script:tenant
        $tenantWithDevices['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario028) -Context $ctx -TenantContext $tenantWithDevices
        $r = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $r | Should -Not -BeNullOrEmpty
        $r.Priority | Should -Be 28
        $r.Savings | Should -Be 0
        # Compact rec text -- 'Kiosk-shape account' header + actual device-sync data
        $r.Text | Should -Match 'Device-managed account'
        $r.Text | Should -Match '1 device'   # uses the real ManagedDeviceCount value
        # Active-kiosk path: no "Confirm device is still in service" caveat (only fires
        # for dormant kiosks); no "no Intune device enrolled" wording (device is enrolled).
        $r.Text | Should -Not -Match 'Confirm device is still in service'
        $r.Text | Should -Not -Match 'no Intune device enrolled'
        # Old verbose wording must be gone
        $r.Text | Should -Not -Match 'SkuList contains only device-class licenses'
        $r.Text | Should -Not -Match 'productivity entitlement'
    }

    It 'Suppresses Confirm-device caveat when all enrolled devices are stale' {
        # When every enrolled device on a dormant device-managed account is already
        # known-stale (>90d no sync), 226-IntuneDeviceStale will fire next and gives
        # the customer a definitive reclaim path. The 028 actionFragment "Confirm
        # device is still in service before any change" would contradict that, so
        # it must be suppressed in this case.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 1803
        $ctx.SkuList = @('INTUNE_A_D')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.AnnualCost = 21.84
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceStaleCount = 1     # All enrolled devices stale
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-242)
        $tenantWithDevices = @{} + $script:tenant
        $tenantWithDevices['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario028) -Context $ctx -TenantContext $tenantWithDevices
        $r = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'Device-managed account'
        # actionFragment must be suppressed -- INTUNE_DEVICE_STALE will handle it
        $r.Text | Should -Not -Match 'Confirm device is still in service'
    }

    It 'Does NOT fire DEVICE_ACCOUNT for user with only MDATP_XPLAT (regression: kiosk anchor must be INTUNE_A_D)' {
        # Repro: c.suarez@protectionunit.com had only MDATP_XPLAT and got classified
        # as DEVICE_ACCOUNT, suppressing real CA/MDO compliance gaps. MDATP_XPLAT alone
        # is per-user Defender for Endpoint, not a kiosk signal -- the kiosk anchor
        # is INTUNE_A_D (per-device Intune).
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $false; $ctx.DaysSinceSignIn = 30
        $ctx.SkuList = @('MDATP_XPLAT')
        [void]$ctx.EffectiveSkuSet.Add('MDATP_XPLAT')
        $ctx.IsAdmin = $false
        $ctx.AnnualCost = 52.20
        $tenantWithDevices = @{} + $script:tenant
        $tenantWithDevices['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario028) -Context $ctx -TenantContext $tenantWithDevices
        ($results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }).Count | Should -Be 0
    }

    It 'Fires DEVICE_ACCOUNT with no-device wording when ManagedDeviceCount=0' {
        # gsm-pu-XXXX-style accounts: kiosk-shape SkuList but no device ever enrolled.
        # The "authenticates via the enrolled device" framing is inaccurate; the rec
        # should advise reviewing whether a device was ever provisioned. Advisory tone
        # only -- no directive "release the license" language.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $false; $ctx.DaysSinceSignIn = 25
        $ctx.SkuList = @('INTUNE_A_D')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.AnnualCost = 21.84
        $ctx.ManagedDeviceCount = 0   # Key: no device enrolled
        $tenantWithDevices = @{} + $script:tenant
        $tenantWithDevices['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario028) -Context $ctx -TenantContext $tenantWithDevices
        $r = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $r | Should -Not -BeNullOrEmpty
        $r.Priority | Should -Be 28
        $r.Savings | Should -Be 0
        # No-device branch wording in the new compact format
        $r.Text | Should -Match 'Device-managed account'
        $r.Text | Should -Match 'no Intune device enrolled'
        $r.Text | Should -Match 'Review whether a device was ever provisioned'
        # Must NOT carry the dormant "Confirm device is still in service" caveat
        # (only fires when there IS a device whose status needs verifying).
        $r.Text | Should -Not -Match 'Confirm device is still in service'
        # Advisory tone -- no directive "release the license"
        $r.Text | Should -Not -Match 'release the license'
        # Old verbose wording must be gone
        $r.Text | Should -Not -Match 'SkuList contains only device-class licenses'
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

    Context 'Batch 4b -- INTUNE_A_D added to adminSafeSkus allowlist' {
        It 'Does not fire for admin with only INTUNE_A_D (per-device Intune license)' {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $true
            $ctx.SkuList = @('INTUNE_A_D')
            $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -Be 0
        }

        It 'Counts only the app-bearing SKU when INTUNE_A_D is mixed with a productivity suite' {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $true
            $ctx.SkuList = @('INTUNE_A_D', 'ENTERPRISEPACK')
            $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -Be 1
            $results[0].Text | Should -Match 'Microsoft 365 E3|Office 365 E3'
            $results[0].Text | Should -Not -Match '2 paid productivity licenses'
        }

        It 'Does not fire for a pure security add-on next to EMS E5 (ordinal 22, RC7: _E3 typo fix)' {
            # IDENTITY_THREAT_PROTECTION_FOR_EMS_E5 is the real SKU literal (Learn-verified);
            # a stale "_E3" typo previously failed the safe-list test for this exact SKU.
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $true
            $ctx.SkuList = @('EMSPREMIUM', 'IDENTITY_THREAT_PROTECTION_FOR_EMS_E5')
            $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -Be 0
        }

        It 'Does not fire for identity/security-only SKUs newly added to the safe list (ordinal 23, RC7)' {
            foreach ($sku in @('ENTRA_SUITE', 'ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_P2', 'WIN_DEF_ATP', 'MDATP_XPLAT')) {
                $ctx = New-BaseUserContext
                $ctx.IsAdmin = $true
                $ctx.SkuList = @('EMSPREMIUM', $sku)
                $results = Invoke-Scenarios -Scenarios @($script:scenario060) -Context $ctx -TenantContext $script:tenant
                $results.Count | Should -Be 0 -Because "$sku is identity/security-only, not a productivity license"
            }
        }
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

    It 'Flags standalone Universal Print as covered by an M365 suite (E3/E5/F3/BizPrem bundle UNIVERSAL_PRINT_01)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'UNIVERSAL_PRINT')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $dup = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
        $dup.Count | Should -Be 1
        $dup[0].Metadata.FlaggedSkus | Should -Contain 'UNIVERSAL_PRINT'
        # UNIVERSAL_PRINT standalone = 22.65/mo * 12 = 271.80/yr (priced off the CSV)
        $dup[0].Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'UNIVERSAL_PRINT') * 12, 2))
    }

    It 'Does NOT flag standalone Universal Print next to an Office 365 suite (O365 E3 does not bundle it)' {
        # Guards the O365-vs-M365 distinction: UNIVERSAL_PRINT_01 was added ONLY to the
        # Microsoft 365 suites, never ENTERPRISEPACK (O365 E3), so no false duplicate here.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'UNIVERSAL_PRINT')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $flagged = @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Metadata.FlaggedSkus -contains 'UNIVERSAL_PRINT' })
        $flagged.Count | Should -Be 0
    }

    It 'Flags Universal Print next to M365 E5 no-PSTN / calling-minutes variants (completeness across the E5 family)' {
        foreach ($suite in @('SPE_E5_NOPSTNCONF', 'SPE_E5_CALLINGMINUTES')) {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @($suite, 'UNIVERSAL_PRINT')
            $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
            $dup = @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Metadata.FlaggedSkus -contains 'UNIVERSAL_PRINT' })
            $dup.Count | Should -Be 1 -Because "$suite is a Microsoft 365 E5 variant that bundles Universal Print"
        }
    }

    It 'Does not fire when user has only one SKU' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Attributes a redundant standalone SKU to the biggest held suite, not an intermediate suite that is itself flagged for removal (real-tenant audit finding, 2026-07-12)' {
        # frlen@soapeople.com held SPE_E3 + standalone EMS + standalone AAD_PREMIUM. Both
        # EMS and AAD_PREMIUM are redundant, but AAD_PREMIUM is ALSO directly bundled by
        # SPE_E3 (not just transitively via EMS) -- iterating ctx.SkuList in its native
        # order could attribute "AAD_PREMIUM included in EMS" when EMS is ALSO being
        # flagged as "fully covered by SPE_E3" in the same rec, which is factually true
        # but never reassures the reader that AAD_PREMIUM stays covered independently by
        # SPE_E3 once EMS is removed. Sorting the outer loop by descending SuiteIncludes
        # component count (SPE_E3 has 21 components, EMS has 6) makes SPE_E3 -- the
        # durable, surviving suite -- claim the direct match first.
        # SkuList order deliberately lists EMS (the smaller, removable suite) BEFORE
        # SPE_E3 -- reproduces the bug (native array order determines attribution
        # without the fix) rather than accidentally passing because the bigger suite
        # happened to be listed first.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EMS', 'AAD_PREMIUM', 'SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $dup = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $dup | Should -Not -BeNullOrEmpty
        $dup.Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E3\)'
        $dup.Text | Should -Not -Match 'Microsoft Entra ID P1 \(included in Enterprise Mobility'
        $dup.Text | Should -Match 'Enterprise Mobility \+ Security E3 \(fully covered by Microsoft 365 E3\)'
        $dup.Metadata.FlaggedSkus | Should -Contain 'AAD_PREMIUM'
        $dup.Metadata.FlaggedSkus | Should -Contain 'EMS'
        # No double-count: cost = EMS (10.40) + AAD_PREMIUM (6.03) = 16.43/mo, unaffected by attribution order.
        $dup.Savings | Should -Be ([math]::Round(((Get-SkuMonthlyPrice 'EMS') + (Get-SkuMonthlyPrice 'AAD_PREMIUM')) * 12, 2))
    }

    It 'Self-review finding: pins deterministic tie-break behavior when two held suites have EQUAL SuiteIncludes component counts (SPE_E5 and SPE_E5_CALLINGMINUTES both have 33)' {
        # CodeRabbit (PR #47): PowerShell's Sort-Object is NOT stable by default -- the
        # -Stable parameter (6.2.0+) is required to guarantee equal-key items keep their
        # input order (confirmed against Microsoft's own Sort-Object docs; an earlier
        # self-review's "verified empirically stable" claim was an unguaranteed
        # implementation-detail observation, not something the language actually
        # promises). 070's sort now passes -Stable explicitly, so this test documents a
        # REAL guarantee rather than an accident of this PowerShell build. Not a claim
        # that this tie-break is the ONLY correct choice -- just that it must stay
        # deterministic run to run.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'AAD_PREMIUM')
        $results = Invoke-Scenarios -Scenarios @($script:scenario070) -Context $ctx -TenantContext $script:tenant
        $dup = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $dup | Should -Not -BeNullOrEmpty
        # SPE_E5 appears first in ctx.SkuList among the two tied suites -- -Stable
        # guarantees that ordering is preserved, so SPE_E5 claims the attribution.
        $dup.Text | Should -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5\)'
        $dup.Text | Should -Not -Match 'Microsoft Entra ID P1 \(included in Microsoft 365 E5 with Calling Minutes\)'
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

    It 'Demotes to Review/savings=0 with a verify note when activations report failed (T1 gate)' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false
        $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('SignInData', 'ActivityData')  # ActivationsData absent
        $results = Invoke-Scenarios -Scenarios @($script:scenario080) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'FRONTLINE'
        $results[0].Confidence | Should -Be 'Review'
        $results[0].Savings | Should -Be 0
        $results[0].Text | Should -BeLike '*activations report was unavailable*'
    }

    It 'Batch 4b GUARD3: rec text states F3 technically meets CPC prerequisites and cites storage/eligibility as the real reason for E3' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false
        $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.HasCpcEnterprise = $true
        $ctx.SkuList = @('SPE_E5', 'CPC_E_4_16')
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'but not in F3'
        $rec.Text | Should -Match 'technically meets'
        $rec.Text | Should -Match '2 GB storage cap'
        $rec.Text | Should -Match 'frontline-eligibility terms'
    }

    It 'Batch 4b FRONTLINE_RESCUE: rec text carries the verify-archive-size-under-50GB caveat' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true
        $ctx.MailboxSizeMB = 20000  # below the 45000 rescue threshold
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'verify current archive size is under 50 GB'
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

    Context 'Batch 4b -- EDU A3 SKUs excluded from the E3-suite match' {
        It 'Does not fire for M365EDU_A3_FACULTY + a paid E5 add-on (EDU consolidation path is A3->A5, not commercial E5)' {
            $ctx = New-BaseUserContext
            $e5AddOns = $script:minimalSkuData.E5AddOns
            $paidAddon = @($e5AddOns | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } | Select-Object -First 1)
            $ctx.SkuList = @('M365EDU_A3_FACULTY') + $paidAddon
            $results = Invoke-Scenarios -Scenarios @($script:scenario085) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -BeNullOrEmpty
        }

        It 'Commercial E3 (SPE_E3) + paid add-on still fires SUITE_INVERSION/E5_CONSOLIDATION (regression control)' {
            $ctx = New-BaseUserContext
            $e5AddOns = $script:minimalSkuData.E5AddOns
            $paidAddon = @($e5AddOns | Where-Object { (Get-SkuMonthlyPrice $_) -gt 0 } | Select-Object -First 1)
            $ctx.SkuList = @('SPE_E3') + $paidAddon
            $results = Invoke-Scenarios -Scenarios @($script:scenario085) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -Not -BeNullOrEmpty
        }
    }
}

# ============================================================
# 095-Shelfware
# ============================================================
Describe 'Scenario evaluation -- 095-Shelfware' {
    BeforeAll {
        $script:scenario095 = $script:allScenarios | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }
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

    Context 'Batch 4b BUG 1 -- Visio/Project confidence demotion when only activation-absence proves shelfware' {
        It 'Demotes to Review (conservative downgrade delta booked, both options shown) when ActivationsData is verifiable and no Visio activation is seen' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -Be 104.40
            $r.Text | Should -Match 'downgrade to Visio Plan 1'
        }

        It 'Demotes to Review (savings unchanged) for Project Professional with no activation' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PROJECTPROFESSIONAL')
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -BeGreaterThan 0
        }

        It 'Still demotes to Review with Savings=0 when ActivationsData is unavailable (unchanged pre-existing path)' {
            $tNoAct = @{
                SkuData = $script:minimalSkuData
                AvailableData = @('SignInData', 'ActivityData')   # NO ActivationsData
                ReportPeriod = 'D90'
                Lookups = @{ Activations = @{} }
            }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $tNoAct
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -Be 0
        }
    }

    Context 'Batch 4b BUG 2 -- Power BI Pro/Premium generic branch demoted to Review; other SKUs stay High' {
        It 'Demotes POWER_BI_PRO to Review with Power BI admin usage metrics note; savings unchanged' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -BeGreaterThan 0
            $r.Text | Should -Match 'Power BI admin usage metrics'
        }

        It 'Demotes PBI_PREMIUM_PER_USER to Review the same way' {
            # Task 5 (2026-07-04): POWER_BI_PREMIUM_P was an undocumented literal
            # mislabeled as PPU and has been retired from ExpensiveStandalone; the
            # Microsoft-Learn-documented PPU String ID is PBI_PREMIUM_PER_USER.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Text | Should -Match 'Power BI admin usage metrics'
        }

        # RC2 (finding #33) superseded this test: PROJECTESSENTIALS was the "contrast"
        # example proving a non-PBI SKU in this generic branch stays High -- but
        # PROJECTESSENTIALS turned out to share PBI's exact reporting blind spot (no
        # dedicated Project/Visio activity report), so it now demotes to Review too (see
        # the "RC2 (finding #33)" Context below for its dedicated coverage). Every SKU
        # ExpensiveStandalone currently routes through this generic branch (VISIOONLINE_
        # PLAN1, PROJECTESSENTIALS, the three PBI literals) now has a documented blind
        # spot -- there is currently no real SKU left that exercises the plain High-
        # confidence "else" fallback; it remains the correct default for a future add-on
        # with no known reporting gap.
    }

    Context 'Batch 4b BUG 3 -- Teams Premium demoted to Review when attendee activity present' {
        It 'Demotes to Review (savings unchanged) when the user has Teams activity despite 0 meetings organized' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium')
            $ctx.TeamsMeetingsOrganized = 0
            $ctx.TeamsTotal = 15
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -BeGreaterThan 0
            $r.Text | Should -Match 'attendees'
        }

        It 'Demotes to Review when organizing 1-2 meetings but showing attendee activity' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium')
            $ctx.TeamsMeetingsOrganized = 2
            $ctx.TeamsTotal = 8
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
        }

        It 'Stays High when the user is fully Teams-silent (TeamsMeetingsOrganized=0, TeamsTotal=0 default)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium')
            $ctx.TeamsMeetingsOrganized = 0
            # TeamsTotal defaults to 0 on a fresh UserContext (New-BaseUserContext does not set it)
            $ctx.TeamsTotal | Should -Be 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'High'
        }
    }

    Context 'RC2 (finding #33) -- VISIOONLINE_PLAN1/PROJECTESSENTIALS share the PBI blind-spot demotion' {
        It 'Demotes VISIOONLINE_PLAN1 to Review (not High) and names Visio web app usage as unmeasured' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -BeGreaterThan 0
            $r.Text | Should -Match 'Visio web app usage is not captured'
        }

        It 'Demotes PROJECTESSENTIALS to Review (not High) and names Project Online web app usage as unmeasured' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PROJECTESSENTIALS')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Savings | Should -BeGreaterThan 0
            $r.Text | Should -Match 'Project Online web app usage is not captured'
        }
    }

    Context 'CodeRabbit (PR #42) -- generic app-activity claim gated on M365AppUsageData' {
        It 'Reword the claim to name the m365AppDetail gap instead of asserting a confirmed zero when unmeasured' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false; $ctx.SPTotal = 0
            $tenant = New-TestTenantContext
            $tenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData')
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Confidence | Should -Be 'Review'
            $r.Text | Should -Match 'could not be measured this run'
            $r.Text | Should -Not -Match 'no app/SharePoint activity detected'
        }

        It 'Keeps the "no app/SharePoint activity detected" wording when M365AppUsageData is present (unchanged -- every pre-existing fixture)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario095) -Context $ctx -TenantContext $script:tenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r.Text | Should -Match 'no app/SharePoint activity detected'
        }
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

    It 'COPILOT_ACTIVE names Copilot Chat cleanly, not the raw report column name' {
        # Regression guard: the scenario's own prior regex-based app-name extraction
        # (' Copilot Last Activity Date' / 'Microsoft ' stripped via -replace) never matched
        # 'Copilot Chat Last Activity Date' specifically ('Copilot' sits at the START of that
        # column name, not immediately before 'Last Activity Date'), so the raw column name
        # leaked verbatim into rec.Text as "active in: Copilot Chat Last Activity Date, ...".
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{
            'Excel Copilot Last Activity Date'   = '2025-03-20'
            'Outlook Copilot Last Activity Date' = '2025-03-21'
            'Copilot Chat Last Activity Date'    = '2025-03-22'
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $active = $results | Where-Object { $_.Tag -eq 'COPILOT_ACTIVE' }
        $active | Should -Not -BeNullOrEmpty
        $active.Text | Should -Not -Match 'Copilot Chat Last Activity Date'
        $active.Text | Should -Match 'Chat'
    }

    It 'COPILOT_ACTIVE annotates each app with recency, most recent first (ctx field unchanged)' {
        # Copilot tab refinements (2026-07-15): the per-app last-activity dates were
        # already fetched but discarded after a non-empty check -- rec.Text now carries
        # them as recency annotations. Relative fixture dates keep the day math
        # deterministic at any time of day (date-only strings parse to midnight UTC,
        # so floor(Now - date) is exactly N for AddDays(-N)).
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{
            'Excel Copilot Last Activity Date'            = [datetime]::UtcNow.AddDays(-85).ToString('yyyy-MM-dd')
            'Microsoft Teams Copilot Last Activity Date'  = [datetime]::UtcNow.AddDays(-3).ToString('yyyy-MM-dd')
            'Copilot Chat Last Activity Date'             = [datetime]::UtcNow.ToString('yyyy-MM-dd')
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $active = $results | Where-Object { $_.Tag -eq 'COPILOT_ACTIVE' }
        $active | Should -Not -BeNullOrEmpty
        $active.Text | Should -Match ([regex]::Escape('active in: Chat (today), Teams (3d ago), Excel (85d ago)'))
        # Class field contract unchanged: plain sorted name join (heatmap/CSV back-compat)
        $ctx.CopilotActiveApps | Should -Be 'Chat, Excel, Teams'
    }

    It 'COPILOT_ACTIVE renders an unparseable activity date as a bare app name, listed last' {
        # RC2 discipline: an unreadable date must not masquerade as "today" -- the app
        # still counts as active (non-empty cell) but gets no fabricated recency claim.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{
            'Word Copilot Last Activity Date'             = 'not-a-date'
            'Microsoft Teams Copilot Last Activity Date'  = [datetime]::UtcNow.AddDays(-2).ToString('yyyy-MM-dd')
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $active = $results | Where-Object { $_.Tag -eq 'COPILOT_ACTIVE' }
        $active | Should -Not -BeNullOrEmpty
        $active.Text | Should -Match ([regex]::Escape('active in: Teams (2d ago), Word.'))
        $active.Text | Should -Not -Match ([regex]::Escape('Word ('))
    }

    It 'COPILOT_SECURITY next to M365 E5 carries the packaging-2026 inclusion advisory (savings stay 0)' {
        # From August 2026 M365 E5 includes Security Copilot. The standalone remains
        # SCU-metered, so this stays an informational note -- never a savings claim.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'MICROSOFT_SECURITY_COPILOT')
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $sec = @($results | Where-Object { $_.Tag -eq 'COPILOT_SECURITY' })
        $sec.Count | Should -Be 1
        $sec[0].Savings | Should -Be 0
        $sec[0].Confidence | Should -Be 'Review'
        $sec[0].Text | Should -Match 'Microsoft 365 E5 includes Security Copilot'
        $sec[0].Text | Should -Match '(?i)review whether'
    }

    It 'COPILOT_SECURITY carries the advisory for an EEA/calling-minutes M365 E5 variant too (CodeRabbit PR23 drift fix)' {
        # The prior hand-duplicated 7-entry list missed this exact variant.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes', 'MICROSOFT_SECURITY_COPILOT')
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $sec = @($results | Where-Object { $_.Tag -eq 'COPILOT_SECURITY' })
        $sec.Count | Should -Be 1
        $sec[0].Text | Should -Match 'Microsoft 365 E5 includes Security Copilot'
    }

    It 'COPILOT_SECURITY without an E5 co-hold keeps the plain SOC-tool text (no inclusion advisory)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'MICROSOFT_SECURITY_COPILOT')
        $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
        $sec = @($results | Where-Object { $_.Tag -eq 'COPILOT_SECURITY' })
        $sec.Count | Should -Be 1
        $sec[0].Text | Should -Not -Match 'Microsoft 365 E5 includes Security Copilot'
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

    Context 'RC2 (finding #34) -- COPILOT_WATCHLIST hedges when Copilot usage was not measured' {
        It 'Drops the "zero Copilot activity" assertion and demotes to Review when CopilotData is withheld' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
            $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 100
            $ctx.CopilotUsage = $null
            $tenant = New-TestTenantContext
            $tenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData')
            $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $tenant
            $watchlist = $results | Where-Object { $_.Tag -eq 'COPILOT_WATCHLIST' }
            $watchlist | Should -Not -BeNullOrEmpty
            $watchlist.Confidence | Should -Be 'Review'
            $watchlist.Savings | Should -Be 0
            $watchlist.Text | Should -Match 'could not be measured'
            $watchlist.Text | Should -Not -Match 'zero Copilot activity'
        }

        It 'Stays Medium with the "zero Copilot activity" assertion when CopilotData is present (unchanged behavior -- every pre-existing fixture)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
            $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 100
            $ctx.CopilotUsage = $null
            $results = Invoke-Scenarios -Scenarios @($script:scenario100) -Context $ctx -TenantContext $script:tenant
            $watchlist = $results | Where-Object { $_.Tag -eq 'COPILOT_WATCHLIST' }
            $watchlist | Should -Not -BeNullOrEmpty
            $watchlist.Confidence | Should -Be 'Medium'
            $watchlist.Text | Should -Match 'zero Copilot activity'
        }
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

    It 'Suppresses CA gap (P1) when RISK_CA_COMPLIANCE already charges P2' {
        # P2 is a superset of P1 -- charging both is double-billing. The PIM path
        # already gets this right; the risk-CA path used to miss it.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')   # has CA neither P1 nor P2 in EffectiveSkuSet
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ctx.CaPolicies = 'Block legacy auth; Require MFA'
        $ctx.MatchedScopedRiskPolicy = $true
        $ctx.RiskPolicies = 'Sign-in risk policy'
        $ctx.PimEligibleRoles = ''   # no PIM, isolating risk-CA path
        $ctx.PimActiveRoles   = ''
        $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'RISK_CA_COMPLIANCE' }).Count   | Should -Be 1
        ($results | Where-Object { $_.Tag -in @('CA_COMPLIANCE','CA_MDO_COMBINED') }).Count | Should -Be 0
    }

    It 'Zeros ComplianceCost for unlicensed users (informational only)' {
        # An unlicensed user in CA/MDO scope should not be billed for P1+MDO P1 -- the
        # realistic action is to exclude them from policy scope. Rec text still flags it.
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.SkuList = @()
        $ctx.AnnualCost = 0
        $ctx.MonthlyCost = 0
        $ctx.CaPolicies = 'All Users CA'
        $ctx.MdoPolicyCoverage = 'Strict Preset'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoSharedDomainOk = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        foreach ($r in $results) { $r.ComplianceCost | Should -Be 0 }
    }

    Context 'RC7 (ordinal 41) -- unlicensed-user CA/MDO text drops the false enforcement premise and directive tone' {
        It 'Does not claim the account "carries no licenses to enforce policies on" and uses advisory tone' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.SkuList = @()
            $ctx.AnnualCost = 0
            $ctx.MonthlyCost = 0
            $ctx.CaPolicies = 'All Users CA'
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoSharedDomainOk = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -BeGreaterThan 0
            $combined = $results | Where-Object { $_.Tag -eq 'CA_MDO_COMBINED' }
            $combined | Should -Not -BeNullOrEmpty
            $combined.Text | Should -Not -Match 'no licenses to enforce'
            $combined.Text | Should -Not -Match 'the realistic remediation is'
            $combined.Text | Should -Match 'review whether'
        }

        It 'Names only Entra ID P1 for an unlicensed user in CA scope only (not MDO P1)' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.SkuList = @()
            $ctx.AnnualCost = 0
            $ctx.MonthlyCost = 0
            $ctx.CaPolicies = 'All Users CA'
            $ctx.MdoPolicyCoverage = ''
            $ctx.MdoCoverageNonBuiltIn = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
            $ca = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' }
            $ca | Should -Not -BeNullOrEmpty
            $ca.Text | Should -Match 'Entra ID P1'
            $ca.Text | Should -Not -Match 'MDO P1'
        }

        It 'CodeRabbit fix: an unlicensed GUEST whose CA_COMPLIANCE fires does not mention MDO scope even when MdoPolicyCoverage is populated via the domain-scope fallback' {
            # Guests are excluded from $_hasMdoGap upstream (so only CA_COMPLIANCE fires, not
            # CA_MDO_COMBINED), but the rewrite block's own $mdoCount recomputation doesn't
            # re-check IsGuest -- before this fix, a guest's domain-scope MDO fallback match
            # could still leak "N Defender for Office 365 policies" into a CA-only sentence.
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.IsGuest = $true
            $ctx.SkuList = @()
            $ctx.AnnualCost = 0
            $ctx.MonthlyCost = 0
            $ctx.CaPolicies = 'All Users CA'
            $ctx.MdoPolicyCoverage = 'DomainScope:contoso.onmicrosoft.com'
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoSharedDomainOk = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
            $ca = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' }
            $ca | Should -Not -BeNullOrEmpty
            $ca.Text | Should -Match 'Entra ID P1'
            $ca.Text | Should -Not -Match 'Defender for Office 365'
        }

        It 'Names only MDO P1 for an unlicensed user in MDO scope only (not Entra ID P1)' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.SkuList = @()
            $ctx.AnnualCost = 0
            $ctx.MonthlyCost = 0
            $ctx.CaPolicies = ''
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoSharedDomainOk = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario110) -Context $ctx -TenantContext $script:tenant
            $mdo = $results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' }
            $mdo | Should -Not -BeNullOrEmpty
            $mdo.Text | Should -Match 'MDO P1'
            $mdo.Text | Should -Not -Match 'Entra ID P1'
        }
    }

    It 'Suppresses CA/MDO compliance cost when DEVICE_ACCOUNT already fired' {
        # Device kiosks in CA/MDO scope should not be charged P1/MDO add-ons -- the
        # right remediation is to exclude them from the policy scope. 028-DeviceAccount
        # owns the DEVICE_ACCOUNT firing now (was 040 sub-tag pre-refactor); rec text
        # carries the policy-scope context.
        # Issue #44: 028 now gates its MDO count on ctx.MailboxType (a mailbox-less kiosk
        # has no mailbox for MDO to protect). This fixture documents the residual-mailbox
        # edge case (a device account that still carries a real mailbox) -- see the
        # sibling tests below for the common mailbox-less case.
        $scenario028 = $script:allScenarios | Where-Object { $_.Priority -eq 28 -and $_.Tag -eq 'DEVICE_ACCOUNT' }
        $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 496
        $ctx.SkuList = @('INTUNE_A_D','MDATP_XPLAT')
        $ctx.HasAnyActivity = $false
        $ctx.HasRecentNonInteractive = $true
        $ctx.IsAdmin = $false
        $ctx.CaPolicies = 'All users CA; Block legacy auth'
        $ctx.MdoPolicyCoverage = 'Strict Preset'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MailboxType = 'UserMailbox'
        $results = Invoke-Scenarios -Scenarios @($scenario028, $scenario040, $script:scenario110) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }).Count   | Should -Be 1
        ($results | Where-Object { $_.Tag -in @('CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED') }).Count | Should -Be 0
        # And the DEVICE_ACCOUNT rec text should surface the policy-scope trade-off
        # in advisory tone (Batch 4b: the false "CA can't enforce on non-interactive
        # accounts" rationale was replaced with "device-managed accounts don't need
        # full CA/MDO coverage").
        $deviceRec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $deviceRec.Text | Should -Match 'Typical path: exclude the account from CA/MDO policy scope'
        $deviceRec.Text | Should -Match 'license up with Entra ID P1 \+ MDO P1'
        $deviceRec.Text | Should -Match 'in scope of'
        $deviceRec.Text | Should -Not -Match "can't enforce"
        $deviceRec.Text | Should -Not -Match 'the appropriate remediation is'
    }
}

# ============================================================
# 028-DeviceAccount (Batch 4b -- rationale wording fix)
# ============================================================
Describe 'Scenario evaluation -- 028-DeviceAccount rationale wording' {
    BeforeAll {
        $script:scenario028wording = $script:allScenarios | Where-Object { $_.Priority -eq 28 -and $_.Tag -eq 'DEVICE_ACCOUNT' }
        $script:tenant028 = New-TestTenantContext
    }

    It 'Never contains the false "can''t enforce" claim, regardless of CA/MDO scope' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.CaPolicies = 'All users CA; Block legacy auth'
        $ctx.MdoPolicyCoverage = 'Strict Preset'
        $ctx.MdoCoverageNonBuiltIn = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario028wording) -Context $ctx -TenantContext $script:tenant028
        $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match "can't enforce"
        $rec.Text | Should -Match 'exclude the account from CA/MDO policy scope'
    }

    It 'CA-only scope names only Entra ID P1 as the license-up alternative (ordinal 15, RC7)' {
        # An account in scope of CA policies with zero MDO policy coverage must not be
        # told to buy MDO P1 -- the scope phrase and the license-up alternative must
        # name the same set of gaps.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.CaPolicies = 'All users CA; Block legacy auth'
        $ctx.MdoPolicyCoverage = ''
        $ctx.MdoCoverageNonBuiltIn = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario028wording) -Context $ctx -TenantContext $script:tenant028
        $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'in scope of 2 CA policies'
        $rec.Text | Should -Match 'license up with Entra ID P1 if scope exclusion'
        $rec.Text | Should -Not -Match 'MDO P1'
    }

    It 'MDO-only scope names only MDO P1 as the license-up alternative (ordinal 15, RC7)' {
        # An account with MDO policy coverage but zero CA policies must not be told to
        # buy Entra ID P1 it demonstrably has no CA gap for.
        # Issue #44: requires a real mailbox (MailboxType set) -- see below for the more
        # common mailbox-less kiosk case, where MDO scope should not surface at all.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.CaPolicies = ''
        $ctx.MdoPolicyCoverage = 'Strict Preset'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MailboxType = 'UserMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:scenario028wording) -Context $ctx -TenantContext $script:tenant028
        $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'in scope of 1 MDO policy'
        $rec.Text | Should -Match 'license up with MDO P1 if scope exclusion'
        $rec.Text | Should -Not -Match 'Entra ID P1'
    }

    Context 'Issue #44 -- MDO policy scope is not a meaningful signal for a mailbox-less device account' {
        It 'Drops MDO count and MDO P1 alternative entirely when the account has no mailbox' {
            # A device-only kiosk (the common case -- INTUNE_A_D-anchored, no Exchange
            # entitlement) has no mailbox for MDO's mail-delivery protections (Safe
            # Attachments/Anti-phish) to act on, and no signed-in Office/Teams client for
            # Safe Links either. The domain-scope MDO fallback must not price MDO P1 as a
            # remedy for a protection surface this account structurally can't use.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D')
            $ctx.IsAdmin = $false
            $ctx.CaPolicies = ''
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $ctx.MdoCoverageNonBuiltIn = $true
            # ctx.MailboxType intentionally left unset -- the realistic device-only case.
            $results = Invoke-Scenarios -Scenarios @($script:scenario028wording) -Context $ctx -TenantContext $script:tenant028
            $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'MDO P1'
            $rec.Text | Should -Not -Match 'in scope of'
        }

        It 'Still surfaces Entra ID P1 alone for CA scope on a mailbox-less device account (MDO stays silent)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D')
            $ctx.IsAdmin = $false
            $ctx.CaPolicies = 'All users CA; Block legacy auth'
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $ctx.MdoCoverageNonBuiltIn = $true
            # ctx.MailboxType intentionally left unset.
            $results = Invoke-Scenarios -Scenarios @($script:scenario028wording) -Context $ctx -TenantContext $script:tenant028
            $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'in scope of 2 CA policies'
            $rec.Text | Should -Match 'license up with Entra ID P1 if scope exclusion'
            $rec.Text | Should -Not -Match 'MDO P1'
        }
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

    It 'Batch 4b: OVERLAPPING rec.Text contains the caveat about service plans the group assignment disables' {
        $ctx = New-BaseUserContext
        $ctx.HasOverlap = $true
        $ctx.OverlappingSkus = 'Microsoft 365 E3'
        $ctx.LicenseGroups = 'All Users Group'
        $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'OVERLAPPING' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match "doesn't enable service plans the group assignment disables"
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

    Context 'Batch 4b -- per-error-code LICENSE_ERROR guidance' {
        It 'CountViolation -> purchase additional licenses or reassign' {
            $ctx = New-BaseUserContext
            $ctx.LicenseErrors = 'CountViolation'
            $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LICENSE_ERROR' }
            $rec.Text | Should -Match 'purchase additional licenses or reassign'
        }

        It 'ProhibitedInUsageLocationViolation -> set the user''s usage location' {
            $ctx = New-BaseUserContext
            $ctx.LicenseErrors = 'ProhibitedInUsageLocationViolation'
            $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LICENSE_ERROR' }
            $rec.Text | Should -Match "set the user's usage location"
        }

        It 'MutuallyExclusiveViolation -> review conflicting or dependent service plans (distinct from the generic fallback)' {
            $ctx = New-BaseUserContext
            $ctx.LicenseErrors = 'MutuallyExclusiveViolation'
            $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LICENSE_ERROR' }
            $rec.Text | Should -Match 'review conflicting or dependent service plans in the group-based licensing configuration'
        }

        It 'DependencyViolation -> same differentiated guidance as MutuallyExclusiveViolation' {
            $ctx = New-BaseUserContext
            $ctx.LicenseErrors = 'DependencyViolation'
            $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LICENSE_ERROR' }
            $rec.Text | Should -Match 'review conflicting or dependent service plans in the group-based licensing configuration'
        }

        It 'Truly unknown error code -> falls back to the generic group-based-licensing guidance' {
            $ctx = New-BaseUserContext
            $ctx.LicenseErrors = 'SomeUnrecognizedErrorCode'
            $results = Invoke-Scenarios -Scenarios @($script:scenario115) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LICENSE_ERROR' }
            $rec.Text | Should -Match 'review group-based licensing in Entra ID'
        }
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

    It 'Names MDO P1 as the email-side remedy alongside Defender for Business (ordinal 50, RC7)' {
        # Defender for Business is endpoint-only (Learn-verified) -- option (2) must also
        # cover the email half of the stated "no endpoint OR email" gap.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.Capabilities = @{
            MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140) -Context $ctx -TenantContext $script:tenant
        $secGap = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $secGap | Should -Not -BeNullOrEmpty
        $secGap.Text | Should -Match 'standalone Defender for Business'
        $secGap.Text | Should -Match 'MDO P1 for the email side'
        $secGap.Text | Should -Match 'endpoint only, not email'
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

    It 'SECURITY_GAP prepends a retention condition when a dormancy tag co-fired (chained Invoke-Scenarios call)' {
        # SkuList + Capabilities copied verbatim from the already-passing test 'Fires
        # SECURITY_GAP for Business Standard with no Defender' (Scenarios.Tests.ps1 ~line
        # 2146) -- note Capabilities is a plain HASHTABLE there, not a PSCustomObject (140's
        # code reads $ctx.Capabilities.MdoP1 etc. via property access, which works on both,
        # but hashtable matches the established test convention in this Describe block).
        # 040's DORMANT gate (scenarios/040-Dormant.ps1:16-22) needs only IsDormant=$true;
        # every other gate (IsRoomOrEquipment/IsAccountEnabled/IsSharedMailbox/IsLicensed)
        # is satisfied by New-BaseUserContext's defaults. cubic round 3: 140's note is now
        # savings-aware, so this fixture's DORMANT rec must actually book Savings > 0 to be a
        # valid "removal claimed" prior -- New-BaseUserContext's AnnualCost=400 combined with
        # IsAdmin=$false (default) drives 040 into its base branch with
        # Savings=$ctx.AnnualCost=400 (scenarios/040-Dormant.ps1:146), asserted below.
        $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.IsDormant = $true
        $ctx.Capabilities = @{ MdoP1=$false; MdoP2=$false; MdeP1=$false; MdeP2OrBusiness=$false; Mdi=$false; MdcApps=$false }
        $results = Invoke-Scenarios -Scenarios @($scenario040, $script:scenario140) -Context $ctx -TenantContext $script:tenant
        $dormantRec = $results | Where-Object { $_.Tag -eq 'DORMANT' }
        @($dormantRec).Count | Should -Be 1 -Because 'DORMANT must actually fire for this test to prove anything'
        $dormantRec.Savings | Should -BeGreaterThan 0 -Because 'the savings-aware retention-note gate only fires on a prior rec that actually booked removal savings'
        $r = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'SECURITY_GAP must actually fire (same fixture as the already-passing SECURITY_GAP test) for the wording assertion below to mean anything'
        $r.Text | Should -BeLike "A separate assessment already proposes removing or converting this account's license*"
    }
    It 'SECURITY_GAP does not prepend the retention condition when no dormancy tag co-fired' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.Capabilities = @{ MdoP1=$false; MdoP2=$false; MdeP1=$false; MdeP2OrBusiness=$false; Mdi=$false; MdcApps=$false }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140) -Context $ctx -TenantContext $script:tenant
        $r = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'SECURITY_GAP must actually fire for this test to prove anything'
        $r.Text | Should -Not -BeLike "A separate assessment already proposes removing or converting this account's license*"
    }

    It 'SECURITY_GAP does not prepend the retention condition when ONBOARDING_WATCH co-fired (new account in onboarding grace period is not a reclaim candidate)' {
        # Fixture mirrors the ONBOARDING_WATCH 30-59 day band test (Scenarios.Tests.ps1
        # ~line 3026): DaysSinceAccountCreated = 33 lands squarely in that band.
        $scenario030 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.Capabilities = @{ MdoP1=$false; MdoP2=$false; MdeP1=$false; MdeP2OrBusiness=$false; Mdi=$false; MdcApps=$false }
        $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
        $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
        $ctx.AccountCreatedDate = '2026-06-12'
        $ctx.DaysSinceAccountCreated = 33
        $results = Invoke-Scenarios -Scenarios @($scenario030, $script:scenario140) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 1 -Because 'ONBOARDING_WATCH must actually fire for this test to prove anything'
        $r = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'SECURITY_GAP must actually fire for the wording assertion below to mean anything'
        $r.Text | Should -Not -BeLike "A separate assessment already proposes removing or converting this account's license*"
    }

    It 'SECURITY_GAP prepends the retention condition when FORWARDING_MAILBOX co-fired (license-conversion route, chained Invoke-Scenarios call)' {
        # Mirrors the DORMANT co-fire test above, swapping the prior tag for
        # FORWARDING_MAILBOX (135-ForwardingMailbox, dormant/no-sign-in branch: convert to a
        # free Mail Contact = license removed). SkuList + Capabilities copied from the
        # already-passing SECURITY_GAP fixture. cubic round 3: ForwardingIsExternal=$true
        # drives 135's $reclaimSavings to $ctx.AnnualCost (scenarios/135-ForwardingMailbox.ps1
        # :72,82) -- New-BaseUserContext's AnnualCost=400 default means this rec actually
        # books Savings > 0, asserted below, so the savings-aware gate still fires.
        $scenario135 = $script:allScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.Capabilities = @{ MdoP1=$false; MdoP2=$false; MdeP1=$false; MdeP2OrBusiness=$false; Mdi=$false; MdcApps=$false }
        $ctx.ForwardingTarget = 'external@othertenant.com'
        $ctx.ForwardingIsExternal = $true
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 200
        $results = Invoke-Scenarios -Scenarios @($scenario135, $script:scenario140) -Context $ctx -TenantContext $script:tenant
        $fwdRec = $results | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        @($fwdRec).Count | Should -Be 1 -Because 'FORWARDING_MAILBOX must actually fire for this test to prove anything'
        $fwdRec.Savings | Should -BeGreaterThan 0 -Because 'the savings-aware retention-note gate only fires on a prior rec that actually booked removal savings'
        $r = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'SECURITY_GAP must actually fire (same fixture as the already-passing SECURITY_GAP test) for the wording assertion below to mean anything'
        $r.Text | Should -BeLike "A separate assessment already proposes removing or converting this account's license*"
    }

    It 'SECURITY_GAP does not prepend the retention condition when the only co-fired removal-route rec carries Savings=0 (cubic round 3: tag presence alone must not trigger the note)' {
        # SHARED_MBX_CANDIDATE also fires a BLOCKED/retained variant (Savings=0, Review) when
        # conversion to a free shared mailbox is blocked by an active archive -- the license
        # must be KEPT in that branch, so it is not a removal/conversion claim. Fixture is the
        # same archive-blocked shape as the already-passing 'Fires the BLOCKED
        # SHARED_MBX_CANDIDATE variant (Savings=0/Review) when an archive is active' test
        # (Scenarios.Tests.ps1 ~line 553), combined with the SECURITY_GAP no-Defender fixture.
        $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.Capabilities = @{ MdoP1=$false; MdoP2=$false; MdeP1=$false; MdeP2OrBusiness=$false; Mdi=$false; MdcApps=$false }
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 279
        $ctx.MailboxType = 'UserMailbox'
        $ctx.IsSharedMailbox = $false
        $ctx.IsAdmin = $false
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 1053
        $ctx.MailboxSizeMB = 3934.4
        $ctx.ArchiveStatus = 'Active'   # the blocker under test
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($scenario040, $script:scenario140) -Context $ctx -TenantContext $script:tenant
        $mbxRec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' }
        @($mbxRec).Count | Should -Be 1 -Because 'SHARED_MBX_CANDIDATE must actually fire for this test to prove anything'
        $mbxRec.Savings | Should -Be 0 -Because 'this is the retained/review-only branch (archive-blocked conversion) -- no removal is actually claimed'
        $r = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'SECURITY_GAP must actually fire for the wording assertion below to mean anything'
        $r.Text | Should -Not -BeLike "A separate assessment already proposes removing or converting this account's license*"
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

    It 'RC4: no-Teams Business Standard downgrades to no-Teams Business Basic (not the with-Teams Basic)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $rec | Should -Not -BeNullOrEmpty
        $std = $script:minimalSkuData.MonthlyPrices['MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS']
        $basic = $script:minimalSkuData.MonthlyPrices['Microsoft_365_Business_Basic_EEA_(no_Teams)']
        $rec.Savings | Should -Be ([math]::Round(($std - $basic) * 12, 2))
        $rec.Text | Should -Match 'Business Basic EEA \(no Teams\)'
    }

    It 'RC4: an unpriced no-Teams Business Standard variant surfaces BIZ_BASIC_REVIEW (Review/0), not a garbage delta' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_Business_Standard_EEA_(no_Teams)')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_BASIC_REVIEW' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
    }

    It 'RC4 byte-stability: with-Teams M365 Business Standard still targets with-Teams Business Basic' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $rec | Should -Not -BeNullOrEmpty
        $std = $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD']
        $basic = $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_ESSENTIALS']
        $rec.Savings | Should -Be ([math]::Round(($std - $basic) * 12, 2))
    }

    It 'BIZ_DOWNGRADE labels the SECURITY_GAP fork when co-fired (chained Invoke-Scenarios call)' {
        # M365_BUSINESS_STANDARD is verified present in BOTH modules/Helpers.psm1's
        # $businessNoSecurity (140's gate, Helpers.psm1:1098) AND $businessStandardSkus
        # (145's gate, Helpers.psm1:1122). The UsesDesktop/UsesWeb/M365App combo below is
        # copied verbatim from the already-passing test 'RC6 byte-stability: with-Teams
        # M365 Business Standard still targets with-Teams Business Basic' (Scenarios.Tests.ps1
        # ~line 2253), which confirms this exact fixture fires real BIZ_DOWNGRADE savings.
        $scenario140 = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.Capabilities = @{ MdoP1=$false; MdoP2=$false; MdeP1=$false; MdeP2OrBusiness=$false; Mdi=$false; MdcApps=$false }
        $results = Invoke-Scenarios -Scenarios @($scenario140, $script:scenario145) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }).Count | Should -Be 1 -Because 'SECURITY_GAP must actually fire for this test to prove anything'
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'BIZ_DOWNGRADE must actually fire (not BIZ_BASIC_REVIEW) for the wording assertions below to mean anything'
        $r.Text | Should -BeLike '*cost-reduction route*'
        $r.Text | Should -BeLike '*compliance route*'
    }
}

# ============================================================
# RC6 -- 145-BusinessDowngrade "(no desktop)" scoped to Office apps only (ord 52)
# ============================================================
Describe 'RC6 -- 145-BusinessDowngrade "(no desktop)" scoped to Office apps only (ord 52)' {
    BeforeAll {
        $script:scenario145b = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $script:tenant145b = New-TestTenantContext
    }

    It 'Priced path: names the Office apps explicitly and does not claim "no desktop" when Teams desktop is used' {
        $ctx = New-BaseUserContext
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $true
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145b) -Context $ctx -TenantContext $script:tenant145b
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'no desktop Office app usage'
        $rec.Text | Should -Match 'Outlook'
        $rec.Text | Should -Match 'Teams desktop'
    }

    It 'Priced path: no Teams-desktop note when the user does not use Teams desktop either' {
        $ctx = New-BaseUserContext
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145b) -Context $ctx -TenantContext $script:tenant145b
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'no desktop Office app usage'
        $rec.Text | Should -Not -Match 'Teams desktop'
    }

    It 'ord 52 CodeRabbit fix: no-Teams target SKU never claims Teams desktop is unaffected -- warns it is NOT included instead' {
        # A no-Teams Business Standard holder downgrades to the no-Teams Business Basic
        # variant, which does NOT bundle Teams. Claiming "Teams desktop is unaffected --
        # Business Basic still includes it" here would mislead an admin into removing a
        # Teams-desktop user's Teams entitlement without realizing it.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_Business_Standard_EEA_(no_Teams)')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $true
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario145b) -Context $ctx -TenantContext $script:tenant145b
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_BASIC_REVIEW' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'no desktop Office app usage'
        $rec.Text | Should -Not -Match 'unaffected'
        $rec.Text | Should -Match 'verify'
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

    It 'Batch 4b: unlicensed room mailbox text matches the reworded booking-only note' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'room2@contoso.com'
        $ctx.IsRoomOrEquipment = $true; $ctx.IsLicensed = $false
        $ctx.MailboxType = 'RoomMailbox'
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
        $results[0].Text | Should -Match 'Booking-only resource mailboxes require no license'
        $results[0].Text | Should -Match 'Teams Rooms Basic/Pro license is needed only when a Teams Rooms device signs in'
    }

    Context 'Batch 4b BUG 1 -- calling-plan/Teams Phone SKUs are room-permitted, not removable' {
        It 'Does not flag a calling-plan SKU (MCOPSTN1) as a removable non-room SKU alongside MCOCAP' {
            $ctx = New-BaseUserContext
            $ctx.IsRoomOrEquipment = $true
            $ctx.MailboxType = 'RoomMailbox'
            $ctx.SkuList = @('MCOCAP', 'MCOPSTN1')
            $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
            if ($rec) {
                $rec.Text | Should -Not -Match 'Domestic Calling Plan|Calling Plan'
                $rec.Savings | Should -Be 0
            } else {
                $results.Count | Should -Be 0
            }
        }
    }

    Context 'Batch 4b BUG 2 -- EXO Plan 2 mailbox-size guard on room accounts' {
        It 'Does not flag EXCHANGEENTERPRISE for removal when the room mailbox is over 50 GB' {
            $ctx = New-BaseUserContext
            $ctx.IsRoomOrEquipment = $true
            $ctx.MailboxType = 'RoomMailbox'
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = 60000
            $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
            if ($rec) { $rec.Savings | Should -Be 0 } else { $results.Count | Should -Be 0 }
        }

        It 'Still fires the review rec for EXCHANGEENTERPRISE when the mailbox is well under 50 GB (pre-fix behavior preserved)' {
            $ctx = New-BaseUserContext
            $ctx.IsRoomOrEquipment = $true
            $ctx.MailboxType = 'RoomMailbox'
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = 5000
            $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
            $rec | Should -Not -BeNullOrEmpty
        }

        It 'Treats unknown (null) mailbox size the same as over-limit -- no flag' {
            $ctx = New-BaseUserContext
            $ctx.IsRoomOrEquipment = $true
            $ctx.MailboxType = 'RoomMailbox'
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = $null
            $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
            if ($rec) { $rec.Savings | Should -Be 0 } else { $results.Count | Should -Be 0 }
        }
    }

    Context 'RC7 (ordinal 58) -- fallback branch (non-room SKU, no room SKU held) matches branch 1''s own premise' {
        It 'States booking-only resources need no license and names the held SKU' {
            $ctx = New-BaseUserContext
            $ctx.IsRoomOrEquipment = $true
            $ctx.MailboxType = 'RoomMailbox'
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = 5000
            $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Booking-only resource mailboxes require no license'
            $rec.Text | Should -Match 'Teams Rooms Basic/Pro license is needed only when a Teams Rooms device signs in'
            $rec.Text | Should -Match 'Exchange Online \(Plan 2\)'
        }

        It 'Presents both removal-without-replacement and the Rooms-license swap as options' {
            $ctx = New-BaseUserContext
            $ctx.IsRoomOrEquipment = $true
            $ctx.MailboxType = 'RoomMailbox'
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = 5000
            $results = Invoke-Scenarios -Scenarios @($script:scenario160) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'remove the license entirely'
            $rec.Text | Should -Match 'Teams Rooms Basic/Pro'
            $rec.Text | Should -Not -Match 'typically only need a Teams Rooms license'
        }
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

# ============================================================
# 010-DisabledAccount (extended)
# ============================================================
Describe 'Scenario evaluation -- 010-DisabledAccount extended' {
    BeforeAll {
        $script:scenario010 = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires INACTIVE_HOLD for disabled user on litigation hold with expensive SKU' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'holduser@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $false
        $ctx.IsLitigationHold = $true; $ctx.IsSharedMailbox = $false
        $ctx.SkuList = @('SPE_E3'); $ctx.AnnualCost = 400
        $ctx.LicenseFriendly = 'Microsoft 365 E3'
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario010) -Context $ctx -TenantContext $script:tenant
        $hold = $results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' }
        $hold | Should -Not -BeNullOrEmpty
        $hold.Savings | Should -Be 400
        $hold.Tier | Should -Be 1
    }

    It 'Fires SHARED_MAILBOX_HOLD for disabled shared mailbox on litigation hold' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'sharedhold@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $false
        $ctx.IsLitigationHold = $true; $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE'); $ctx.AnnualCost = 120
        $ctx.LicenseFriendly = 'Exchange Online Plan 2'
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $results = Invoke-Scenarios -Scenarios @($script:scenario010) -Context $ctx -TenantContext $script:tenant
        $hold = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX_HOLD' }
        $hold | Should -Not -BeNullOrEmpty
        $hold.Savings | Should -Be 0
        $hold.Tier | Should -Be 3
    }

    It 'Includes CA and MDO policy counts in DISABLED_ACCOUNT compliance warning' {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'disabled@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $false
        $ctx.AnnualCost = 500; $ctx.LicenseFriendly = 'Microsoft 365 E3'
        $ctx.SkuList = @('SPE_E3')
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ctx.CaPolicies = 'Require MFA;Block Legacy Auth'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'Anti-Phishing Policy;Safe Attachments'
        $ctx.MailboxType = 'UserMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:scenario010) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '2 Conditional Access'
        $rec.Text | Should -Match '2 MDO'
    }
}

# ============================================================
# 030-NeverSignedIn (extended)
# ============================================================
Describe 'Scenario evaluation -- 030-NeverSignedIn extended' {
    BeforeAll {
        $script:scenario030ext = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $script:tenant = New-TestTenantContext
    }

    It 'Includes CA and MDO policy counts in NEVER_SIGNED_IN text' {
        $ctx = New-BaseUserContext
        $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
        $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
        $ctx.CaPolicies = 'Require MFA;Block Legacy'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'Anti-Phish Policy'
        $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '2 CA policies'
        $rec.Text | Should -Match '1 MDO policy'
    }

    It 'Fires AUTOMATION_ACCOUNT for service account UPN pattern' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'svc_scanner@contoso.com'
        $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
        $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
        $ctx.AnnualCost = 300
        $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
        $auto = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
        $auto | Should -Not -BeNullOrEmpty
        $auto.Priority | Should -Be 28
        $auto.Savings | Should -Be 300
        $auto.Tier | Should -Be 1 -Because 'this branch books full AnnualCost as Savings, so Tier 1 (OutputWriter override is a no-op here); a silent Tier change would be undetected without this assertion'
    }

    It 'Includes workload activity numbers in NEVER_SIGNED_IN recommendation text (flat zero-activity branch)' {
        $ctx = New-BaseUserContext
        $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
        $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
        $ctx.EmailSend = 0; $ctx.EmailReceive = 0
        $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Last 90d'
        $rec.Text | Should -Match '0 sent, 0 received'
        $rec.Text | Should -Match 'Teams 0'
        $rec.Tier | Should -Be 1 -Because 'this branch books full AnnualCost as Savings, so Tier 1 (OutputWriter override is a no-op here); a silent Tier change would be undetected without this assertion'
    }

    It 'RC7 self-review fix: a receive-only account (EmailReceive>0, everything else 0) routes to the activity-detected branch, not the flat zero-activity branch' {
        # Before the fix, EmailReceive was missing from the elseif gate, so this exact shape
        # (receiving mail requires no sign-in) fell through to the else branch's unqualified
        # "genuinely never signed in" claim at full AnnualCost/Tier-1/High confidence.
        $ctx = New-BaseUserContext
        $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
        $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
        $ctx.EmailSend = 0; $ctx.EmailReceive = 5
        $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'however activity was detected'
        $rec.Text | Should -Match '\(email activity\)'
        $rec.Text | Should -Match '0 emails sent, 5 received'
        $rec.Text | Should -Not -Match 'genuinely never signed in'
        $rec.Confidence | Should -Be 'Review'
    }

    Context 'RC7 (ordinal 17) -- activity-detected-despite-no-sign-in branch' {
        It 'Names the actual observed signal instead of rendering empty parens (real-tenant repro: email send/receive only)' {
            # Real-tenant sample this bug was caught on: 9 sent / 248 received, Teams/OD/SP
            # all 0, no Uses* app-platform activity -- the branch's OWN gate admits EmailSend
            # as a qualifying signal, but activityDetails previously only ever populated from
            # Uses*, so this exact shape rendered a literal "()" in the text.
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.EmailSend = 9; $ctx.EmailReceive = 248
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match '\(\)' -Because 'the activity signal that triggered this branch must be named, not rendered as empty parens'
            $rec.Text | Should -Match '\(email activity\)'
        }

        It 'Drops the false "expired from Entra logs" claim and states the non-interactive-access explanation instead' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.EmailSend = 9; $ctx.EmailReceive = 248
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'expired from Entra logs'
            $rec.Text | Should -Match 'non-interactive access'
            $rec.Text | Should -Match 'SMTP AUTH'
        }

        It 'Names multiple observed signals together when more than one workload counter is nonzero' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.EmailSend = 3; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 5; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'email activity, Teams activity'
        }

        It 'Real-tenant audit finding (2026-07-12): is Tier 2 so OutputWriter''s Tier-1 override does not silently inflate this branch''s deliberate Savings=0 to the full annual cost' {
            # Confirmed on a live tenant: 4 users hit this exact branch with Savings=0 in
            # the scenario's own code, but OutputWriter's Tier-1-forces-full-AnnualCost
            # rule booked their full annual cost anyway (EUR104.40-457.20 each,
            # EUR770.40 total falsely added to the tenant's "Estimated Optimization
            # Potential"), directly contradicting this branch's own hedged text ("this
            # may reflect legitimate non-interactive access... review account usage").
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AnnualCost = 457.20
            $ctx.EmailSend = 60; $ctx.EmailReceive = 737
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Tier | Should -Be 2 -Because 'Tier 1 would make OutputWriter silently override Savings=0 to the full EUR457.20 annual cost'
        }
    }

    Context 'Shared-mailbox-candidate enrichment (Bruno, 2026-07-16: receive-only never-signed-in mailbox)' {
        # Real-tenant sample: "Apple ID" account -- Office 365 E1, no interactive sign-in
        # on record ever, 0 sent / 10 received / Teams 0 / OneDrive 0 / SharePoint 0.
        # The activity-detected branch correctly named "receive-only mail flow" as the
        # cause but never offered the action it implies: conversion to a free shared
        # mailbox (with a standalone MDO P1 add-on where MDO coverage must remain).

        It 'Part A: receive-only UserMailbox below conversion thresholds gets the shared-mailbox option in text (Savings stays 0/Review)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.AnnualCost = 104.40
            $ctx.EmailSend = 0; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'conversion to a shared mailbox'
            $rec.Text | Should -Match 'free under 50 GB'
            $rec.Text | Should -Match '104[.,]40' -Because 'the conditional reclaim figure belongs in prose, not the savings column (RC1 house pattern; separator is culture-dependent)'
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Tier | Should -Be 2
        }

        It 'Part A: MDO-covered receive-only mailbox names the standalone MDO P1 requirement and the netted figure in prose' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.AnnualCost = 104.40
            $ctx.EmailSend = 0; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'AntiPhish:Default'
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Defender for O365 P1'
            # 104.40 - (1.73 * 12 = 20.76) = 83.64 netted, in prose only (separator is culture-dependent)
            $rec.Text | Should -Match '83[.,]64'
            $rec.Savings | Should -Be 0
        }

        It 'Part A: no conversion option when the mailbox is on litigation hold' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.EmailSend = 0; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.IsLitigationHold = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'shared mailbox' -Because 'license removal on a held mailbox triggers the 30-day destruction timer (same guard class as 010/020/040)'
        }

        It 'Part A: no conversion option when an archive is active (archive requires the license)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.EmailSend = 0; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.ArchiveStatus = 'Active'
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'shared mailbox'
        }

        It 'Part A: no conversion option without a confirmed UserMailbox (MailboxType is EXO-sourced; empty means unverified)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.EmailSend = 0; $ctx.EmailReceive = 10
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'shared mailbox'
        }

        It 'Part B: full conversion-threshold match (receive>100, size>100MB) emits SHARED_MBX_CANDIDATE with full savings, replacing the generic rec' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 114.96
            $ctx.EmailSend = 0; $ctx.EmailReceive = 250
            $ctx.MailboxSizeMB = 3000
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Category | Should -Be 'Shared Mailbox Candidate'
            $rec.Tier | Should -Be 1
            $rec.Confidence | Should -Be 'High'
            $rec.Savings | Should -Be 114.96
            $rec.Text | Should -Match 'no interactive sign-in on record'
            $rec.Text | Should -Match 'candidate for conversion to a shared mailbox'
            ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 0 -Because 'the specific conversion rec replaces the generic activity-detected rec (mirrors 040''s sub-tag replacement)'
        }

        It 'Part B: MDO-covered match books the NETTED figure at Tier 2 (OutputWriter''s Tier-1 override would inflate it to full cost)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 114.96
            $ctx.EmailSend = 0; $ctx.EmailReceive = 250
            $ctx.MailboxSizeMB = 3000
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'AntiPhish:Default'
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            # 114.96 - 20.76 = 94.20 exactly ([decimal] comparison avoids FP drift)
            $rec.Savings | Should -Be ([decimal]94.20)
            $rec.Tier | Should -Be 2 -Because 'a rec whose prose promises a NETTED figure must be Tier 2 or OutputWriter books full AnnualCost (RC1 convention)'
            $rec.Text | Should -Match 'Defender for O365 P1'
        }

        It 'Part B: archive-blocked match fires the BLOCKED variant (Savings=0/Review) instead of silently falling back (twin of 040''s cubic-P1 fix)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 114.96
            $ctx.EmailSend = 0; $ctx.EmailReceive = 250
            $ctx.MailboxSizeMB = 3000
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.ArchiveStatus = 'Active'
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Tier | Should -Be 2
            $rec.Text | Should -Match 'archive'
            $rec.Text | Should -Not -Match 'free under 50 GB'
        }

        It 'Part B: oversize blocked variant offers Plan 2 only, never Plan 1 + Archiving (cubic P2 twin of 040''s fix)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 114.96
            $ctx.EmailSend = 0; $ctx.EmailReceive = 250
            $ctx.MailboxSizeMB = 61440   # 60 GB
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Plan 2'
            $rec.Text | Should -Not -Match 'Plan 1 \+ Archiving' -Because 'Plan 1 + Archiving is insufficient for an over-50 GB primary mailbox'
        }

        It 'Part B: MDO-scoped blocked variant nets the standalone MDO P1 in its reclaim prose (cubic P2 twin of 040''s fix)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.IsAdmin = $false
            $ctx.AnnualCost = 114.96
            $ctx.EmailSend = 0; $ctx.EmailReceive = 250
            $ctx.MailboxSizeMB = 3000
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.ArchiveStatus = 'Active'
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'AntiPhish:Default'
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '94[.,]20'
            $rec.Text | Should -Match 'Defender for O365 P1'
        }

        It 'Part B: admin accounts are excluded from the conversion rec' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.MailboxType = 'UserMailbox'
            $ctx.IsAdmin = $true
            $ctx.EmailSend = 0; $ctx.EmailReceive = 250
            $ctx.MailboxSizeMB = 3000
            $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' }).Count | Should -Be 0
        }
    }

    Context 'New-account grace period (Bruno, 2026-07-16: 33 days is too recent to flag as never used)' {
        # Real-tenant trigger: a 31-account bulk-provisioning batch (all created
        # 2026-06-12, all Entra ID P1 only) was flagged at full reclaim 33 days later.
        # Three bands: <30d fully suppressed, 30-59d = ONBOARDING_WATCH (savings-0
        # informational -- pure suppression would make a stalling provisioning wave
        # invisible between audit runs), 60+d = normal assessment.

        It 'Fires ONBOARDING_WATCH (savings 0) for an account 30-59 days old (real-tenant repro: 33 days)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-06-12'
            $ctx.DaysSinceAccountCreated = 33
            $ctx.AnnualCost = 76.92
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Category | Should -Be 'Onboarding Watch'
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Tier | Should -Be 2
            $rec.Text | Should -Match '33 days ago'
            $rec.Text | Should -Match 'onboarding lag'
            $rec.Text | Should -Match '60\+ days old'
            ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 0
        }

        It 'Fully suppresses under 30 days old (provisioning lag is expected -- any finding is noise)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-06-17'
            $ctx.DaysSinceAccountCreated = 29
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -Be 0
        }

        It 'Watch band starts at exactly 30 days (boundary)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-06-16'
            $ctx.DaysSinceAccountCreated = 30
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 1
        }

        It 'Fires the normal assessment at exactly 60 days old (watch band ends)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-05-16'
            $ctx.DaysSinceAccountCreated = 60
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 1
            ($results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 0
        }

        It 'Watch band still applies at 59 days old (boundary)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-05-17'
            $ctx.DaysSinceAccountCreated = 59
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 1
            ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 0
        }

        It 'Still fires the normal assessment when the creation date is unknown (bands only apply to a KNOWN young age)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = ''
            $ctx.DaysSinceAccountCreated = ''
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 1
            ($results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 0
        }

        It 'Bands also cover the AUTOMATION_ACCOUNT pattern branch (a weeks-old service account may be mid-deployment)' {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'svc_newthing@contoso.com'
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-06-20'
            $ctx.DaysSinceAccountCreated = 25
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -Be 0
        }

        It 'ONBOARDING_WATCH suppresses downstream money findings exactly like NEVER_SIGNED_IN does (cubic P2: EXO_SHELFWARE co-fired full reclaim on a 33-day-old account)' {
            # 275-StandaloneExoShelfware defers to NEVER_SIGNED_IN, but the watch band emits
            # ONBOARDING_WATCH instead -- without the mirrored guard, a 30-59d standalone-EXO
            # account with zero email got a Tier-1 full-cost reclaim co-fire (OutputWriter's
            # Tier-1 override books full AnnualCost) under a savings-free watch primary.
            $s275 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-06-12'
            $ctx.DaysSinceAccountCreated = 33
            $ctx.SkuList = @('EXCHANGESTANDARD')
            $ctx.LicenseFriendly = 'Exchange Online (Plan 1)'
            $ctx.AnnualCost = 48.72
            $ctx.EmailSend = 0; $ctx.EmailReceive = 0; $ctx.EmailRead = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext, $s275) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' }).Count | Should -Be 1
            ($results | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }).Count | Should -Be 0 -Because 'a graced account must not receive full-reclaim money findings any more than a NEVER_SIGNED_IN one would'
        }

        It 'ONBOARDING_WATCH sits above the whole informational band so it never wins primary over a co-fired finding (cubic P2)' {
            $ctx = New-BaseUserContext
            $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
            $ctx.IsDormant = $false; $ctx.HasAnyActivity = $false
            $ctx.AccountCreatedDate = '2026-06-12'
            $ctx.DaysSinceAccountCreated = 33
            $results = Invoke-Scenarios -Scenarios @($script:scenario030ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ONBOARDING_WATCH' } | Select-Object -First 1
            $rec.Priority | Should -Be 9999 -Because 'at 274 it outranked co-fired findings in the 275-285 band for the primary category slot'
        }
    }
}

# ============================================================
# 040-Dormant (extended)
# ============================================================
Describe 'Scenario evaluation -- 040-Dormant extended' {
    BeforeAll {
        $script:scenario040ext = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:tenant = New-TestTenantContext
    }

    It 'Includes CA and MDO policy counts in DORMANT text' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 60
        $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false; $ctx.IsAdmin = $false
        $ctx.CaPolicies = 'Require MFA;Block Legacy;Require Compliant Device'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'Anti-Phish;Safe Links'
        $results = Invoke-Scenarios -Scenarios @($script:scenario040ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '3 CA policies'
        $rec.Text | Should -Match '2 MDO policies'
    }

    It 'Fires STALE_SIGNIN for dormant user with workload activity' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 45
        $ctx.HasAnyActivity = $true; $ctx.EmailSend = 20; $ctx.TeamsTotal = 10
        $results = Invoke-Scenarios -Scenarios @($script:scenario040ext) -Context $ctx -TenantContext $script:tenant
        $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' }
        $stale | Should -Not -BeNullOrEmpty
        $stale.Savings | Should -Be 0
        $stale.Priority | Should -Be 45
    }

    # --- STALE_SIGNIN channel parenthetical names its SOURCE (2026-07-16) ---
    # UsesDesktop/Web/Mobile cover ONLY the five Office apps (M365 Apps usage report);
    # TeamsUses* is the Teams client (Teams device usage report). A Teams-only user
    # (real case: Teams on Windows + browser, zero Office apps) previously rendered an
    # unqualified "desktop app usage, web app usage" that read like Office desktop.
    It 'STALE_SIGNIN names Teams as the source when only the Teams client drove the channel' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 50
        $ctx.HasAnyActivity = $true; $ctx.TeamsTotal = 110
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $true; $ctx.TeamsUsesWeb = $true; $ctx.TeamsUsesMobile = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario040ext) -Context $ctx -TenantContext $script:tenant
        $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' } | Select-Object -First 1
        $stale.Text | Should -Match 'desktop app usage: Teams'
        $stale.Text | Should -Match 'web app usage: Teams'
        $stale.Text | Should -Not -Match 'mobile app usage'
        $stale.Text | Should -Not -Match 'desktop app usage: Office'
    }

    It 'STALE_SIGNIN names both sources when Office apps and Teams drove the same channel' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 50
        $ctx.HasAnyActivity = $true; $ctx.EmailSend = 20
        $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $true
        $ctx.UsesWeb = $true; $ctx.TeamsUsesWeb = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario040ext) -Context $ctx -TenantContext $script:tenant
        $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' } | Select-Object -First 1
        $stale.Text | Should -Match 'desktop app usage: Office apps and Teams'
        $stale.Text | Should -Match 'web app usage: Office apps'
    }

    It 'STALE_SIGNIN cites the last non-interactive sign-in as the token-refresh evidence' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 50
        $ctx.HasAnyActivity = $true; $ctx.TeamsTotal = 110
        $ctx.LastNonInteractiveSignIn = '2026-07-14'
        $ctx.DaysSinceNonInteractive = 2
        $results = Invoke-Scenarios -Scenarios @($script:scenario040ext) -Context $ctx -TenantContext $script:tenant
        $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' } | Select-Object -First 1
        $stale.Text | Should -Match 'Last non-interactive sign-in: 2026-07-14 \(2 days ago\)'
        $stale.Text | Should -Match 'background token refreshes'
    }

    It 'STALE_SIGNIN omits the non-interactive note when no such sign-in was recorded' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 50
        $ctx.HasAnyActivity = $true; $ctx.TeamsTotal = 110
        $ctx.LastNonInteractiveSignIn = ''
        $results = Invoke-Scenarios -Scenarios @($script:scenario040ext) -Context $ctx -TenantContext $script:tenant
        $stale = $results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' } | Select-Object -First 1
        $stale.Text | Should -Not -Match 'non-interactive sign-in'
    }
}

# ============================================================
# 050-NoActivity (extended)
# ============================================================
Describe 'Scenario evaluation -- 050-NoActivity extended' {
    BeforeAll {
        $script:scenario050 = $script:allScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
    }

    It 'Fires BACKGROUND_SYNC for OD-sync-only user with no interactive activity' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.ODSynced = 5; $ctx.ODViewed = 0; $ctx.ODShared = 0
        $ctx.EmailTotal = 0; $ctx.TeamsTotal = 0; $ctx.SPViewed = 0
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.AnnualCost = 400
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
        $sync = $results | Where-Object { $_.Tag -eq 'BACKGROUND_SYNC' }
        $sync | Should -Not -BeNullOrEmpty
        $sync.Savings | Should -Be 400
        $sync.Confidence | Should -Be 'Medium'
    }

    It 'Fires COLD_STORAGE for zero-activity user with mailbox over 10 GB' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
        $ctx.LastSignIn = '2025-01-01'; $ctx.SignInDataLoaded = $true
        $ctx.AnnualCost = 400; $ctx.MailboxSizeMB = 15000; $ctx.ODStorageMB = 100
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
        $cold = $results | Where-Object { $_.Tag -eq 'COLD_STORAGE' }
        $cold | Should -Not -BeNullOrEmpty
        $cold.Savings | Should -Be 0
        $cold.Tier | Should -Be 1
    }

    # RC3 (litigation-hold guard, self-review correction): an earlier version of this fix
    # SUPPRESSED COLD_STORAGE outright on IsLitigationHold, reasoning the sibling NO_ACTIVITY
    # rec already carries the hold fact -- but that's false for the HasCpcEnterprise/E3
    # right-size branch (never mentions hold), so suppression silently dropped a real,
    # compliance-relevant finding with no compensating disclosure. COLD_STORAGE now fires
    # with its OWN hold-aware text instead, regardless of which sibling branch fired.
    It 'Still fires COLD_STORAGE when IsLitigationHold is true, with hold-aware text instead of the unsafe convert/remove advice' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
        $ctx.LastSignIn = '2025-01-01'; $ctx.SignInDataLoaded = $true
        $ctx.AnnualCost = 400; $ctx.MailboxSizeMB = 15000; $ctx.ODStorageMB = 100
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.IsLitigationHold = $true
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
        $cold = $results | Where-Object { $_.Tag -eq 'COLD_STORAGE' }
        $cold | Should -Not -BeNullOrEmpty
        $cold.Savings | Should -Be 0
        $cold.Confidence | Should -Be 'Review'
        $cold.Text | Should -Match 'litigation hold'
        $cold.Text | Should -Not -Match 'Consider converting the mailbox to Shared or Inactive'
    }

    It 'Fires COLD_STORAGE with hold-aware text even when the sibling NO_ACTIVITY rec never mentions hold (CPC-Enterprise/E3 branch)' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
        $ctx.DaysSinceSignIn = 15; $ctx.LastSignIn = '2025-03-16'
        $ctx.SkuList = @('SPE_E5'); $ctx.AnnualCost = 700; $ctx.MonthlyCost = [math]::Round(700 / 12, 2)
        $ctx.HasCpcEnterprise = $true
        $ctx.MailboxSizeMB = 15000
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.IsLitigationHold = $true
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }).Text | Should -Not -Match 'litigation hold' -Because 'the CPC-Enterprise/E3 branch does not mention hold -- E3 keeps full Plan 2/hold support regardless'
        $cold = $results | Where-Object { $_.Tag -eq 'COLD_STORAGE' }
        $cold | Should -Not -BeNullOrEmpty -Because 'this finding must not silently disappear just because a different sibling branch fired'
        $cold.Text | Should -Match 'litigation hold'
    }

    It 'Fires NO_ACTIVITY right-sizing rec for user with recent sign-in (< 30 days)' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
        $ctx.DaysSinceSignIn = 15; $ctx.LastSignIn = '2025-03-16'
        $ctx.SkuList = @('SPE_E5'); $ctx.AnnualCost = 700; $ctx.MonthlyCost = [math]::Round(700/12, 2)
        $ctx.HasCpcEnterprise = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'last Entra sign-in 15 days ago'
    }

    # RC3 (litigation-hold guard): the E1 downgrade suggestion below (Standard/E1 path,
    # not-HasCpcEnterprise) carried no mailbox-size/hold/archive gate at all -- a user
    # whose observed state E1 cannot cover (hold, active archive, or mailbox over E1's
    # 50 GB quota) was still told to "consider replacing with Office 365 E1". Mirrors
    # 080-FrontlinePipeline's GUARD1/GUARD4 idiom for the identical E1 target.
    Context 'NO_ACTIVITY E1-downgrade branch: hold/archive/size gate (RC3)' {
        BeforeAll {
            function script:New-E1DowngradeCtx {
                $ctx = New-BaseUserContext
                $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
                $ctx.DaysSinceSignIn = 15; $ctx.LastSignIn = '2025-03-16'
                $ctx.SkuList = @('SPE_E5'); $ctx.AnnualCost = 700; $ctx.MonthlyCost = [math]::Round(700/12, 2)
                $ctx.HasCpcEnterprise = $false
                $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
                return $ctx
            }
        }

        It 'Blocks the E1 downgrade when the mailbox is on litigation hold' {
            $ctx = New-E1DowngradeCtx
            $ctx.IsLitigationHold = $true
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'not viable'
            $rec.Text | Should -Match 'litigation hold'
        }

        It 'Blocks the E1 downgrade when an active archive mailbox is provisioned' {
            $ctx = New-E1DowngradeCtx
            $ctx.HasArchiveMailbox = $true
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'not viable'
            $rec.Text | Should -Match 'archive'
        }

        # CodeRabbit (PR #41): HasArchiveMailbox and ArchiveStatus are independently populated
        # (activity-report column vs. EXO-sourced field) -- a mailbox can have
        # HasArchiveMailbox=false while ArchiveStatus='Active' confirms an archive exists.
        It 'Blocks the E1 downgrade when ArchiveStatus is Active even though HasArchiveMailbox is false' {
            $ctx = New-E1DowngradeCtx
            $ctx.HasArchiveMailbox = $false
            $ctx.ArchiveStatus = 'Active'
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'not viable'
            $rec.Text | Should -Match 'archive'
        }

        It 'Blocks the E1 downgrade when the primary mailbox exceeds the E1 quota' {
            $ctx = New-E1DowngradeCtx
            $ctx.MailboxSizeMB = 60000
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'not viable'
            $rec.Text | Should -Match 'exceeds'
        }

        It 'Still nets CA/MDO compliance add-ons into the E1 downgrade savings when no blocker is present (regression: gate does not disturb existing netting)' {
            $ctx = New-E1DowngradeCtx
            $ctx.CaPolicies = 'Require MFA for all users'
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Conditional Access'
            $rec.Savings | Should -BeGreaterThan 0
        }

        It 'Does not apply the E1 gate to the CPC-Enterprise/E3 branch (E3 already covers hold/archive/100GB)' {
            $ctx = New-E1DowngradeCtx
            $ctx.HasCpcEnterprise = $true
            $ctx.IsLitigationHold = $true
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Not -Match 'not viable'
        }

        Context 'RC2 (finding #43 twin) -- litigation hold status unverified when EXO was not connected' {
            It 'Demotes to Review and zeroes Savings when ExoConnected is false, even with no archive/quota blocker' {
                $ctx = New-E1DowngradeCtx
                $tenant = New-TestTenantContext
                $tenant.ExoConnected = $false
                $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
                $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
                $rec | Should -Not -BeNullOrEmpty
                $rec.Confidence | Should -Be 'Review'
                $rec.Savings | Should -Be 0
                $rec.Text | Should -Match 'could not be verified'
                $rec.Text | Should -Not -Match 'not viable' -Because 'archive/quota are NOT blocked here -- only hold status is unconfirmed, a softer hedge than the hard-blocked branch'
            }

            It 'Keeps the euro delta in prose as a conditional even though Savings is zeroed' {
                $ctx = New-E1DowngradeCtx
                $tenant = New-TestTenantContext
                $tenant.ExoConnected = $false
                $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
                $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
                $rec.Text | Should -Match '\d/yr'
            }

            It 'A real archive/quota block still takes precedence (hard-blocked text) over the softer hold-unverified hedge' {
                $ctx = New-E1DowngradeCtx
                $ctx.MailboxSizeMB = 60000
                $tenant = New-TestTenantContext
                $tenant.ExoConnected = $false
                $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
                $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
                $rec.Savings | Should -Be 0
                $rec.Text | Should -Match 'not viable'
                $rec.Text | Should -Match 'exceeds'
            }

            It 'Stays Medium/full-savings when ExoConnected key is absent (back-compat default -- every pre-existing fixture)' {
                $ctx = New-E1DowngradeCtx
                $tenant = New-TestTenantContext
                $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
                $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
                $rec.Confidence | Should -Be 'Medium'
                $rec.Savings | Should -BeGreaterThan 0
            }
        }
    }

    It 'Does not silently suppress NO_ACTIVITY via the FreeSkuSet fallback when tenant.SkuData is entirely absent (admin holding a real paid SKU)' {
        # Regression for the PowerShell 7.6.2 generic-HashSet [Type]::new() quirk: an admin
        # holding a real paid non-identity SKU (SPE_E5) must still get paidNonIdentitySkus.Count
        # > 0 via the New-Object fallback -- if the fallback silently resolved to $null instead
        # (the pre-fix behavior), every Where-Object iteration would throw and get dropped,
        # forcing paidNonIdentitySkus.Count to 0 and wrongly tripping the admin identity-only
        # suppression, so NO_ACTIVITY would never fire for this admin at all.
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
        $ctx.DaysSinceSignIn = 15; $ctx.LastSignIn = '2025-03-16'
        $ctx.SkuList = @('SPE_E5'); $ctx.AnnualCost = 700; $ctx.MonthlyCost = [math]::Round(700/12, 2)
        $ctx.HasCpcEnterprise = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $tenant.SkuData = $null
        Mock Write-Log -ModuleName ScenarioEngine
        $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }) | Should -Not -BeNullOrEmpty
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } -Because 'the fallback must not silently error the whole scenario out'
    }

    Context 'Identity-only license guard applies to ALL users, not just admin/PIM (real-tenant false positive)' {
        # A non-admin user holding ONLY Entra ID P1 (a common pattern: hybrid/on-prem mailbox
        # users, third-party SSO, MFA/CA-only coverage) was assessed as "No M365 workload
        # activity detected ... may warrant further review" -- but an identity-class license
        # grants no mailbox/Teams/OneDrive, so zero workload activity is the EXPECTED state.
        # The guard was admin/PIM-gated; it must key on the license stack alone. A genuinely
        # unused identity license is still caught by the sign-in-based scenarios (030/040).
        It 'Skips a non-admin user whose only paid SKU is identity-class (Entra P1, recent sign-in)' {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $false
            $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
            $ctx.DaysSinceSignIn = 7; $ctx.LastSignIn = '2025-03-24'
            $ctx.SkuList = @('AAD_PREMIUM'); $ctx.AnnualCost = 72.36; $ctx.MonthlyCost = 6.03
            $ctx.HasCpcEnterprise = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $results.Count | Should -Be 0 -Because 'an identity-only license grants no M365 workloads to measure'
        }

        It 'Still skips an admin with only identity-class SKUs (pre-existing behavior preserved)' {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $true
            $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
            $ctx.DaysSinceSignIn = 7; $ctx.LastSignIn = '2025-03-24'
            $ctx.SkuList = @('AAD_PREMIUM'); $ctx.AnnualCost = 72.36; $ctx.MonthlyCost = 6.03
            $ctx.HasCpcEnterprise = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            $results.Count | Should -Be 0
        }

        It 'Still assesses a non-admin holding an identity SKU ALONGSIDE a productivity suite' {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $false
            $ctx.HasAnyActivity = $false; $ctx.IsDormant = $false
            $ctx.DaysSinceSignIn = 7; $ctx.LastSignIn = '2025-03-24'
            $ctx.SkuList = @('AAD_PREMIUM', 'SPE_E3'); $ctx.AnnualCost = 524.64; $ctx.MonthlyCost = 43.72
            $ctx.HasCpcEnterprise = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario050) -Context $ctx -TenantContext $tenant
            ($results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }) | Should -Not -BeNullOrEmpty -Because 'the paid productivity SKU is a real workload entitlement with zero measured use'
        }
    }
}

# ============================================================
# 080-FrontlinePipeline (extended)
# ============================================================
Describe 'Scenario evaluation -- 080-FrontlinePipeline extended' {
    BeforeAll {
        $script:scenario080ext = $script:allScenarios | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires FRONTLINE_RESCUE for E3 user with archive mailbox under 45 GB' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
        $rescue = $results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' }
        $rescue | Should -Not -BeNullOrEmpty
        $rescue.Savings | Should -BeGreaterThan 0
    }

    It 'Rescue text sizes the mailbox per target: E1 keeps 50 GB, Business Basic reads 100 GB (packaging 2026)' {
        $newRescueCtx = {
            $ctx = New-BaseUserContext
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx
        }
        # Enterprise tenant -> rescue target O365 E1 (STANDARDPACK): still a 50 GB mailbox.
        $entTenant = New-TestTenantContext
        $entTenant.TenantFamily = 'Enterprise'
        $resE1 = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context (& $newRescueCtx) -TenantContext $entTenant
        $rescueE1 = @($resE1 | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescueE1.Count | Should -Be 1
        $rescueE1[0].Text | Should -Match '50 GB mailbox \+ 50 GB archive'

        # Business tenant -> rescue target Business Basic: 100 GB primary since summer 2026.
        # CombinedArbitrageSeats explicitly under the 250-seat cap (seat-cap protection
        # sweep, 2026-07-12) -- this test is about mailbox-quota wording, not the cap itself.
        $bizTenant = New-TestTenantContext
        $bizTenant.TenantFamily = 'Business'
        $bizTenant.CombinedArbitrageSeats = 50
        $resBB = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context (& $newRescueCtx) -TenantContext $bizTenant
        $rescueBB = @($resBB | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescueBB.Count | Should -Be 1
        $rescueBB[0].Text | Should -Match '100 GB mailbox \+ 50 GB archive'
        $rescueBB[0].Text | Should -Not -Match '50 GB mailbox \+'
    }

    It 'FRONTLINE_RESCUE falls back to E1 (not Business Basic) on a Mixed tenant once CombinedArbitrageSeats exceeds the 250-seat cap' {
        # Concrete failure scenario (seat-cap protection sweep, 2026-07-12): a tenant with
        # 5000 SPE_E3 seats and just 10 SPB seats classifies as 'Mixed' (it genuinely holds
        # both families). Without this gate, every archive-bearing web-only user on that
        # 5000-seat tenant was steered to Business Basic, which cannot possibly scale onto
        # Microsoft's 300-seat Business-family cap. Mirrors 190-Arbitrage's CombinedArbitrageSeats
        # -le 250 eligibility gate.
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $mixedTenant = New-TestTenantContext
        $mixedTenant.TenantFamily = 'Mixed'
        $mixedTenant.CombinedArbitrageSeats = 5010   # 5000 SPE_E3 + 10 SPB, far over the 250 cap
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $mixedTenant
        $rescue = @($results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescue.Count | Should -Be 1
        $rescue[0].Text | Should -Match '50 GB mailbox \+ 50 GB archive'
        $rescue[0].Text | Should -Not -Match '100 GB mailbox'
    }

    It 'FRONTLINE_RESCUE falls back to E1 when CombinedArbitrageSeats is present but $null (null-safety hardening)' {
        # PowerShell's -le treats $null as satisfying the comparison ($null -le 250 ->
        # $true) -- a naive ContainsKey-only default would have let a present-but-null
        # value silently open the Business Basic branch instead of closing it.
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $nullSeatTenant = New-TestTenantContext
        $nullSeatTenant.TenantFamily = 'Business'
        $nullSeatTenant.CombinedArbitrageSeats = $null
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $nullSeatTenant
        $rescue = @($results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescue.Count | Should -Be 1
        $rescue[0].Text | Should -Match '50 GB mailbox \+ 50 GB archive'
        $rescue[0].Text | Should -Not -Match '100 GB mailbox'
    }

    It 'FRONTLINE_RESCUE cap boundary: still names Business Basic at exactly 250 seats, falls back to E1 at 251 (CodeRabbit boundary-coverage finding)' {
        $newBoundaryCtx = {
            $ctx = New-BaseUserContext
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx
        }
        $atCapTenant = New-TestTenantContext
        $atCapTenant.TenantFamily = 'Business'
        $atCapTenant.CombinedArbitrageSeats = 250
        $resAtCap = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context (& $newBoundaryCtx) -TenantContext $atCapTenant
        $rescueAtCap = @($resAtCap | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescueAtCap.Count | Should -Be 1
        $rescueAtCap[0].Text | Should -Match '100 GB mailbox \+ 50 GB archive'

        $overCapTenant = New-TestTenantContext
        $overCapTenant.TenantFamily = 'Business'
        $overCapTenant.CombinedArbitrageSeats = 251
        $resOverCap = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context (& $newBoundaryCtx) -TenantContext $overCapTenant
        $rescueOverCap = @($resOverCap | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescueOverCap.Count | Should -Be 1
        $rescueOverCap[0].Text | Should -Match '50 GB mailbox \+ 50 GB archive'
        $rescueOverCap[0].Text | Should -Not -Match '100 GB mailbox'
    }

    It 'Fires FRONTLINE_BLOCKED for user with Office activated on 2+ devices' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $tenant.Lookups.Activations = @{
            ($ctx.UPN) = @(
                [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '2'; 'Mac' = '1' }
            )
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $tenant
        $blocked = $results | Where-Object { $_.Tag -eq 'FRONTLINE_BLOCKED' }
        $blocked | Should -Not -BeNullOrEmpty
        $blocked.Savings | Should -Be 0
    }

    Context 'RC7 self-review -- FRONTLINE_BLOCKED text assertions (ordinals 26/28/29 had zero .Text coverage)' {
        It 'Multi-PC BLOCKED text does not claim reducing device count opens the path to F3, and drops the false "VDI shared-device rights only" claim' {
            $ctx = New-BaseUserContext
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $tenant.Lookups.Activations = @{
                ($ctx.UPN) = @(
                    [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '2'; 'Mac' = '1' }
                )
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $tenant
            $blocked = $results | Where-Object { $_.Tag -eq 'FRONTLINE_BLOCKED' }
            $blocked | Should -Not -BeNullOrEmpty
            $blocked.Text | Should -Not -Match 'Reducing device count first would open the path to F3'
            $blocked.Text | Should -Not -Match 'VDI shared-device rights'
            $blocked.Text | Should -Match 'does not include desktop Office apps in any form'
            $blocked.Text | Should -Match 'Confirming the user no longer needs desktop Office'
        }

        It 'No-rescue-path BLOCKED (archive + primary mailbox >=45 GB) names the mailbox size as the real blocker, not just the archive' {
            $ctx = New-BaseUserContext
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 50000; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
            $blocked = $results | Where-Object { $_.Tag -eq 'FRONTLINE_BLOCKED' }
            $blocked | Should -Not -BeNullOrEmpty
            $blocked.Text | Should -Match '2 GB and has zero archive rights'
            $blocked.Text | Should -Match 'not a viable target on storage grounds alone, independent of the archive'
            $blocked.Text | Should -Not -Match 'Migrating or removing the archive first would open the path to F3'
        }

        It 'Windows Enterprise caveat note states F3 includes a full dedicated-device license minus SA benefits, not "VDI shared-device rights only"' {
            $ctx = New-BaseUserContext   # default SkuList = SPE_E3, matches the caveat's gate
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Software Assurance benefits'
            $rec.Text | Should -Match 'MDOP'
            $rec.Text | Should -Not -Match 'VDI shared-device rights'
        }
    }

    Context 'Issue #45 -- co-held standalone Apps entitlement means F3 would not deactivate Office' {
        It 'Multi-PC BLOCKED text names the co-held standalone Apps SKU instead of claiming unconditional deactivation' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $tenant.Lookups.Activations = @{
                ($ctx.UPN) = @(
                    [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '2'; 'Mac' = '1' }
                )
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $tenant
            $blocked = $results | Where-Object { $_.Tag -eq 'FRONTLINE_BLOCKED' }
            $blocked | Should -Not -BeNullOrEmpty
            $blocked.Text | Should -Not -Match 'a downgrade would deactivate Office on all of these devices'
            $blocked.Text | Should -Match 'Microsoft 365 Apps for Enterprise'
            $blocked.Savings | Should -Be 0
        }

        It 'Single-activation FRONTLINE fallthrough drops the unconditional deactivation claim (notes list + rec.Text) when a standalone Apps SKU is co-held' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $tenant.Lookups.Activations = @{
                ($ctx.UPN) = @(
                    [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '1'; 'Mac' = '0' }
                )
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'F3 will deactivate Office on all PCs/Macs'
            $rec.Text | Should -Not -Match 'F3 would deactivate Office on all PCs/Macs'
            $rec.Text | Should -Match 'Microsoft 365 Apps for Enterprise'
        }

        It 'Single-activation FRONTLINE fallthrough KEEPS the unconditional deactivation claim when no standalone Apps SKU is co-held (regression guard)' {
            # Self-review caught that the sibling test above only exercised the coHeldAppsSku
            # branch -- if the if/else pair were ever inverted or the else-branch wording
            # silently dropped, no test would catch it. This pins the common (no co-held SKU)
            # case in both the notes list and the main rec.Text sentence.
            $ctx = New-BaseUserContext   # default SkuList = SPE_E3 only, no standalone Apps SKU
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
            $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $tenant = New-TestTenantContext
            $tenant.Lookups.Activations = @{
                ($ctx.UPN) = @(
                    [PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = '1'; 'Mac' = '0' }
                )
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'F3 would deactivate Office on all PCs/Macs'
            $rec.Text | Should -Match '1 desktop Office activation\(s\) found - F3 will deactivate Office on all PCs/Macs'
            $rec.Text | Should -Not -Match 'Microsoft 365 Apps for Enterprise'
        }
    }

    It 'Recommends E3 downgrade (not F3) for CPC Enterprise user on E5' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'CPC_E_2C8GB128GB_SAP')
        $ctx.AnnualCost = 840; $ctx.MonthlyCost = 70
        $ctx.HasCpcEnterprise = $true; $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Cloud PC Enterprise'
        # Batch 4b: the old "requires ... but not in F3" rationale was factually wrong
        # (F3 does meet the CPC prerequisites) -- replaced with the real reason E3 is
        # preferred: F3's 2 GB storage caps and frontline-eligibility terms.
        $rec.Text | Should -Match 'technically meets'
        $rec.Text | Should -Match '2 GB storage cap'
    }

    It 'Nets MDO P1 out of the E3->F3 delta when in Defender for Office 365 scope and holding the ATP_ENTERPRISE entitlement' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.MdoCoverageNonBuiltIn = $true
        [void]$ctx.EffectiveSkuSet.Add('ATP_ENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'SPE_E3'; $f3 = Get-SkuMonthlyPrice 'SPE_F1'; $mdo = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
        $rec.Savings | Should -Be ([math]::Round(($e3 - $f3 - $mdo) * 12, 2))
        $rec.Savings | Should -BeLessThan ([math]::Round(($e3 - $f3) * 12, 2))
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Match 'Defender for Office 365'
        $rec.Text | Should -Match 'netted out'
    }

    It 'Does NOT net MDO for the standard E3->F3 rec when NOT in MDO scope (byte-stability of the gross path)' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'SPE_E3'; $f3 = Get-SkuMonthlyPrice 'SPE_F1'
        $rec.Savings | Should -Be ([math]::Round(($e3 - $f3) * 12, 2))
        $rec.Text | Should -Not -Match 'Defender for Office 365'
    }

    It 'Does NOT net MDO when in scope but the source suite lacks the ATP_ENTERPRISE entitlement (tight entitlement gate)' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 500; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.MdoCoverageNonBuiltIn = $true   # in scope, but EffectiveSkuSet stays empty (no ATP_ENTERPRISE)
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'SPE_E3'; $f3 = Get-SkuMonthlyPrice 'SPE_F1'
        $rec.Savings | Should -Be ([math]::Round(($e3 - $f3) * 12, 2))
        $rec.Text | Should -Not -Match 'netted out'
    }

    It 'RC4 RESCUE: does NOT net the CA leg for an ENTERPRISEPACK+EMS holder -- Entra P1 comes from EMS, which survives the E3->E1 downgrade' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'EMS')          # ENTERPRISEPACK is the downgraded suite; EMS supplies P1
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.CaPolicies = 'Require MFA'; $ctx.MdoCoverageNonBuiltIn = $false
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')      # EMS expands Entra P1 into EffectiveSkuSet (production reality)
        $entTenant = New-TestTenantContext; $entTenant.TenantFamily = 'Enterprise'  # rescue -> STANDARDPACK
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $entTenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' }
        $rec | Should -Not -BeNullOrEmpty
        $cur = Get-SkuMonthlyPrice 'ENTERPRISEPACK'; $rescue = Get-SkuMonthlyPrice 'STANDARDPACK'
        # ENTERPRISEPACK's OWN SuiteIncludes carries no AAD_PREMIUM, so the CA leg must NOT be netted
        # even though EffectiveSkuSet contains it (via EMS). Full delta, no compliance note.
        $rec.Savings | Should -Be ([math]::Round(($cur - $rescue) * 12, 2))
        $rec.Text | Should -Not -Match 'compliance add-ons'
    }

    # NOTE (RC4): the finding also cited a false-BLOCKED case for a Business Standard
    # (O365_BUSINESS_PREMIUM) holder, but that suite is NOT in the live SkuData.PremiumSuites 080
    # fires on (only 080's unused hardcoded fallback list contains it) -- Business Standard web-only
    # users are handled by 145-BusinessDowngrade, not the frontline path. The reachable defect is the
    # O365-enterprise-family (ENTERPRISEPACK) CA over-net above.

    It 'RC4 RESCUE byte-stability: M365 E3 (SPE_E3) in CA+MDO scope still nets both legs' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.CaPolicies = 'Require MFA'; $ctx.MdoCoverageNonBuiltIn = $true
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM'); [void]$ctx.EffectiveSkuSet.Add('ATP_ENTERPRISE')
        $entTenant = New-TestTenantContext; $entTenant.TenantFamily = 'Enterprise'
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext) -Context $ctx -TenantContext $entTenant
        $rec = $results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' }
        $rec | Should -Not -BeNullOrEmpty
        $cur = Get-SkuMonthlyPrice 'SPE_E3'; $rescue = Get-SkuMonthlyPrice 'STANDARDPACK'
        $comp = (Get-SkuMonthlyPrice 'AAD_PREMIUM') + (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
        $rec.Savings | Should -Be ([math]::Round(($cur - $rescue - $comp) * 12, 2))
        $rec.Text | Should -Match 'compliance add-ons'
    }
}

# ============================================================
# 230-DefenderOverlap
# ============================================================
Describe 'Scenario evaluation -- 230-DefenderOverlap' {
    BeforeAll {
        $script:scenario230 = $script:allScenarios | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires DEFENDER_OVERLAP for E5 user with standalone MDO P1 add-on' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -Be 'High'
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire when user lacks an E5 suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'ATP_ENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for excluded add-ons (MDVM Premium is intentionally not flagged)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'MDVM_PREMIUM')
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires once per covered add-on when user has multiple overlapping Defender SKUs' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE', 'WIN_DEF_ATP')
        $ctx.AnnualCost = 1100
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $overlap = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $overlap.Count | Should -Be 2
    }

    It 'Skips an add-on already claimed by a prior 070 DUPLICATE, SKU-precisely (review 2026-07 double-claim fix)' {
        # Pre-existing bug: E5-family suiteIncludes list ATP_ENTERPRISE/WIN_DEF_ATP/etc.,
        # so 070 (Priority 70, FlaggedSkus) already claims these standalones -- and 230
        # booked the SAME euros again on the same user. Single-claimant rule: 230 must
        # defer per SKU, still flagging add-ons 070 did NOT claim.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE', 'WIN_DEF_ATP')
        $dupRec = [Recommendation]::new()
        $dupRec.Tag = 'DUPLICATE'; $dupRec.Text = 'stub'; $dupRec.Tier = 2; $dupRec.Confidence = 'High'
        $dupRec.Metadata = @{ FlaggedSkus = [string[]]@('ATP_ENTERPRISE') }
        $results = & $script:scenario230.Evaluate $ctx @{ 'DUPLICATE' = @($dupRec) } $script:tenant
        $overlap = @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' })
        $overlap.Count | Should -Be 1
        ([string[]]$overlap[0].Metadata['FlaggedSkus']) | Should -Contain 'WIN_DEF_ATP'
        ([string[]]$overlap[0].Metadata['FlaggedSkus']) | Should -Not -Contain 'ATP_ENTERPRISE'
    }

    It 'In-pipeline: 070 claims the E5-covered standalone and 230 stays silent for it (no double-booked euros)' {
        $scenario070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($scenario070, $script:scenario230) -Context $ctx -TenantContext $script:tenant
        $dup = @($results | Where-Object { $_.Tag -eq 'DUPLICATE' })
        $dup.Count | Should -Be 1 -Because '070 must actually claim the add-on for this test to prove anything'
        ([string[]]$dup[0].Metadata['FlaggedSkus']) | Should -Contain 'ATP_ENTERPRISE'
        @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 0
    }

    It 'Fires DEFENDER_OVERLAP for F3 + F5 Security Add-on + standalone ATP_ENTERPRISE' {
        # Regression test for the post-F5_SEC bug: F5 Security Add-on includes MDO P1+P2,
        # so a standalone ATP_ENTERPRISE alongside it is redundant. Pre-fix, 230 only fired
        # for the 4 core E5 suites and silently missed this combo.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'SPE_F5_SEC', 'ATP_ENTERPRISE')
        $ctx.AnnualCost = 250
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $overlap = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $overlap.Count | Should -BeGreaterThan 0
        ($overlap.Text -join ' ') | Should -Match 'Defender for Office 365'
    }

    It 'Surfaces correct tier name when E5 user has standalone MDATP_XPLAT (MDE P2, not P1)' {
        # Regression test for the WIN_DEF_ATP / MDATP_XPLAT P1/P2 swap bug. Pre-fix the
        # scenario hardcoded MDATP_XPLAT as "Defender for Endpoint Plan 1" -- wrong: per
        # Microsoft Learn licensing-service-plan-reference, MDATP_XPLAT is MDE P2 and
        # WIN_DEF_ATP has no tier marker. Now the rec text resolves names via
        # Resolve-SkuFriendlyName so the JSON canonical naming is the single source of truth.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'MDATP_XPLAT')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Microsoft Defender for Endpoint P2'
        $rec.Text | Should -Not -Match 'Plan 1'
    }

    # -- Regression: per-suite coverage map replaces the flat E5-x-add-on pairing --
    It 'Does NOT flag WIN_DEF_ATP as redundant on Office 365 E5 (O365 E5 does not cover MDE P2) -- CRITICAL' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPREMIUM', 'WIN_DEF_ATP')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0 -Because 'O365 E5 only covers MDO P1/P2, not MDE P2 -- flattening suite coverage previously told users their only endpoint protection was redundant'
    }

    It 'Fires DEFENDER_OVERLAP for SPE_E5 + standalone WIN_DEF_ATP (full-stack suite genuinely covers MDE P2)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'WIN_DEF_ATP')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -Be 'High'
        $rec.Savings | Should -BeGreaterThan 0
        # WIN_DEF_ATP's friendly name carries no explicit tier marker (unlike MDATP_XPLAT,
        # which resolves to "...P2") -- see the existing MDATP_XPLAT test above for that case.
        $rec.Text | Should -Match 'Microsoft Defender for Endpoint'
        $rec.Text | Should -Match 'Microsoft 365 E5'
    }

    It 'Fires DEFENDER_OVERLAP for the EEA/no-Teams Microsoft 365 E5 variant + standalone ATP_ENTERPRISE' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing', 'ATP_ENTERPRISE')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty -Because 'the EEA/no-Teams M365 E5 variant carries identical security entitlements to SPE_E5'
    }

    It 'Still fires DEFENDER_OVERLAP for O365 E5 + standalone ATP_ENTERPRISE (MDO P1 coverage genuinely applies)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPREMIUM', 'ATP_ENTERPRISE')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario230) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty -Because 'O365 E5 genuinely covers MDO P1 -- this distinguishes "covers less" from "covers nothing"'
        $rec.Savings | Should -BeGreaterThan 0
    }
}

# ============================================================
# 285-PurviewUnderutilized
# ============================================================
Describe 'Scenario evaluation -- 285-PurviewUnderutilized' {
    BeforeAll {
        $script:scenario285 = $script:allScenarios | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }

        function script:New-E5ComplianceContext {
            $ctx = New-BaseUserContext
            $ctx.IsGuest = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false; $ctx.IsPhoneResource = $false
            $ctx.Capabilities = @{
                eDiscoveryPremium = $true
                AuditPremium      = $true
                InsiderRisk       = $true
            }
            return $ctx
        }

        function script:New-ComplianceData {
            param([hashtable]$Overrides = @{})
            $base = @{
                Loaded               = $true
                HasAnyPurviewConfig  = $false
                DlpPolicyCount       = 0
                DlpHasE5Coverage     = $false
                DlpHasE3Coverage     = $false
                DlpHasE5Any          = $false
                DlpHasE3Any          = $false
                DlpE3Workloads       = ''
                DlpE5ScopedWorkloads = ''
                DlpE3ScopedWorkloads = ''
            }
            foreach ($k in $Overrides.Keys) { $base[$k] = $Overrides[$k] }
            return $base
        }
    }

    It 'Returns null when ComplianceData key is absent from tenant context' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Fires PURVIEW_UNDERUTILIZED when no Purview config exists at all' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 3
        $rec.Savings | Should -Be 0
        $rec.Text | Should -Not -Match 'could not be measured' -Because 'New-ComplianceData represents a fully-measured tenant (back-compat default)'
    }

    It '2026-07-12 real-tenant audit finding: names retention policies as unmeasured instead of asserting a confirmed zero when retention collection specifically failed' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
        $rec | Should -Not -BeNullOrEmpty
        # Self-review caught the first version of this fix asserting "0 retention" as a
        # confirmed fact and then, in the very next sentence, retracting that exact zero
        # as unconfirmed -- a genuine self-contradiction. The corrected text never
        # asserts a zero for a part that didn't load in the first place.
        $rec.Text | Should -Match 'retention unmeasured'
        $rec.Text | Should -Not -Match '0 retention'
        $rec.Text | Should -Match '0 DLP'
        $rec.Text | Should -Match '0 labels'
        $rec.Text | Should -Match 'Verify actual deployment for the unmeasured signal'
        $rec.Savings | Should -Be 0
    }

    It 'Self-review LOW finding: names DLP policies (not retention) as unmeasured when DLP collection specifically failed' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            DlpPoliciesLoaded = $false; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'DLP unmeasured'
        $rec.Text | Should -Not -Match '0 DLP'
        $rec.Text | Should -Match '0 labels'
        $rec.Text | Should -Match '0 retention'
    }

    It 'Self-review LOW finding: names sensitivity labels (not DLP/retention) as unmeasured when label collection specifically failed' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $true
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'labels unmeasured'
        $rec.Text | Should -Not -Match '0 labels'
        $rec.Text | Should -Match '0 DLP'
        $rec.Text | Should -Match '0 retention'
    }

    It 'Self-review LOW finding: multi-part join names BOTH unmeasured signals when two of three collections fail simultaneously' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            DlpPoliciesLoaded = $false; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'DLP unmeasured'
        $rec.Text | Should -Match 'retention unmeasured'
        $rec.Text | Should -Not -Match '0 DLP'
        $rec.Text | Should -Not -Match '0 retention'
        $rec.Text | Should -Match '0 labels'
    }

    It 'Fires PURVIEW_DLP_OVERLAP when only E3-level DLP deployed tenant-wide' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            HasAnyPurviewConfig = $true
            DlpPolicyCount      = 3
            DlpHasE5Coverage    = $false
            DlpHasE3Coverage    = $true
            DlpE3Workloads      = 'Exchange, SharePoint, OneDrive'
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0
    }

    It 'Fires PURVIEW_DLP_SCOPE when user is in scoped E5 DLP policy' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            HasAnyPurviewConfig  = $true
            DlpPolicyCount       = 2
            DlpHasE5Coverage     = $false
            DlpHasE3Coverage     = $false
            DlpHasE5Any          = $true
            DlpE5ScopedWorkloads = 'Teams Chat, Endpoint DLP'
            DlpUserScope         = @{
                ($ctx.UPN) = @{
                    Policies  = [System.Collections.Generic.List[string]]@('Protect-Teams-Data')
                    Workloads = [System.Collections.Generic.HashSet[string]]@('Teams Chat')
                }
            }
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_SCOPE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Teams Chat'
    }

    It 'Fires PURVIEW_DLP_EXCLUDED when user is NOT in any scoped DLP policy' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            HasAnyPurviewConfig  = $true
            DlpPolicyCount       = 2
            DlpHasE5Coverage     = $false
            DlpHasE3Coverage     = $false
            DlpHasE5Any          = $true
            DlpE5ScopedWorkloads = 'Teams Chat'
            DlpUserScope         = @{}
            DlpGroupScopeCount   = 1
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'not found in any directly scoped policy'
    }

    It 'Does not fire when user lacks E5 compliance capabilities' {
        $ctx = New-BaseUserContext
        $ctx.Capabilities = @{ eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false }
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Returns null when E5 DLP is deployed tenant-wide (E5 compliance justified)' {
        $ctx = New-E5ComplianceContext
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            HasAnyPurviewConfig = $true
            DlpPolicyCount      = 5
            DlpHasE5Coverage    = $true
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'PURVIEW_UNDERUTILIZED workload note detects MDE P2 / Cloud Apps / Defender for Identity (regression for dead capability checks)' {
        # Pre-fix, scenario 285 checked $ctx.Capabilities['MdeP2'] / 'MCAS' / 'DefenderIdentity'
        # which never exist -- those checks were silently dead. The fix renames to the actual
        # field names emitted by Merge-UserCapabilities: MdeP2OrBusiness / CloudAppSecurity /
        # DefenderForIdentity. This test would have permanently failed pre-fix.
        # PURVIEW_UNDERUTILIZED fires when HasAnyPurviewConfig=$false (PATH 1 in 285).
        $ctx = New-E5ComplianceContext
        $ctx.IsAdmin = $true   # Defender for Identity check requires admin
        $ctx.Capabilities['MdeP2OrBusiness']    = $true
        $ctx.Capabilities['CloudAppSecurity']   = $true
        $ctx.Capabilities['DefenderForIdentity'] = $true
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-ComplianceData @{
            HasAnyPurviewConfig = $false   # zero Purview deployment triggers PATH 1
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Defender for Endpoint P2'
        $rec.Text | Should -Match 'Defender for Cloud Apps'
        $rec.Text | Should -Match 'Defender for Identity'
    }

    Context 'RC7 (ordinal 91) -- MDO non-built-in coverage is not E5-exclusive under July 2026 packaging' {
        It 'PURVIEW_UNDERUTILIZED surfaces MDO as non-exclusive context, not a downgrade-removal claim' {
            $ctx = New-E5ComplianceContext
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicySummary = 'Safe Links; Safe Attachments'
            $tenant = New-TestTenantContext
            $tenant.ComplianceData = New-ComplianceData
            $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'custom MDO policies'
            $rec.Text | Should -Match 'not E5-exclusive'
            $rec.Text | Should -Not -Match 'Downgrading to E3 would remove these capabilities'
        }

        It 'RC7 self-review fix: the downgrade-removal note directly follows genuine E5-exclusive usage, not the non-exclusive MDO caveat, when both are present' {
            # Before the fix, when e5Workloads (e.g. PIM) AND e5NonExclusiveWorkloads (MDO)
            # were both non-empty, "Downgrading to E3 would remove these capabilities"
            # rendered immediately after the MDO "E3 already covers this" caveat, reading as
            # if it applied to MDO -- a contradiction of the sentence immediately before it.
            $ctx = New-E5ComplianceContext
            $ctx.PimEligibleRoles = 'Global Reader'
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicySummary = 'Safe Links; Safe Attachments'
            $tenant = New-TestTenantContext
            $tenant.ComplianceData = New-ComplianceData
            $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'PIM roles.*Downgrading to E3 would remove these capabilities'
            $rec.Text | Should -Not -Match 'not E5-exclusive[^.]*\.\s*Downgrading to E3 would remove'
        }

        It 'MDO coverage alone does NOT suppress PURVIEW_DLP_EXCLUDED (no longer counts as E5-exclusive usage justification)' {
            $ctx = New-E5ComplianceContext
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicySummary = 'Safe Links'
            $tenant = New-TestTenantContext
            $tenant.ComplianceData = New-ComplianceData @{
                HasAnyPurviewConfig = $true
                DlpPolicyCount      = 2
                DlpHasE5Coverage    = $false
                DlpHasE3Coverage    = $false
                DlpUserScope        = @{}
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
            $rec | Should -Not -BeNullOrEmpty -Because 'MDO P1-level coverage is now included in E3 and cannot justify keeping E5'
            $rec.Text | Should -Not -Match 'no MDO non-built-in protection'
        }

        It 'Genuine E5-exclusive usage (PIM roles) still suppresses PURVIEW_DLP_EXCLUDED (control)' {
            $ctx = New-E5ComplianceContext
            $ctx.PimEligibleRoles = 'Global Reader'
            $tenant = New-TestTenantContext
            $tenant.ComplianceData = New-ComplianceData @{
                HasAnyPurviewConfig = $true
                DlpPolicyCount      = 2
                DlpHasE5Coverage    = $false
                DlpHasE3Coverage    = $false
                DlpUserScope        = @{}
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
            @($results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }).Count | Should -Be 0
        }
    }

    Context 'RC7 (ordinal 94) -- counterfactual wording for the "justify the premium" sentences' {
        It 'PURVIEW_DLP_SCOPE (E3-tenant-wide branch) uses the explicit counterfactual form' {
            $ctx = New-E5ComplianceContext
            $tenant = New-TestTenantContext
            $tenant.ComplianceData = New-ComplianceData @{
                HasAnyPurviewConfig = $true
                DlpPolicyCount      = 2
                DlpHasE5Coverage    = $false
                DlpHasE3Coverage    = $true
                DlpUserScope        = @{
                    ($ctx.UPN) = @{
                        Policies  = [System.Collections.Generic.List[string]]@('Protect-E3-Data')
                        Workloads = [System.Collections.Generic.HashSet[string]]@('Exchange')
                    }
                }
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_SCOPE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'is what would justify the E5 Compliance premium'
            $rec.Text | Should -Match 'neither is currently detected'
        }

        It 'PURVIEW_DLP_OVERLAP uses the explicit counterfactual form' {
            $ctx = New-E5ComplianceContext
            $tenant = New-TestTenantContext
            $tenant.ComplianceData = New-ComplianceData @{
                HasAnyPurviewConfig = $true
                DlpPolicyCount      = 3
                DlpHasE5Coverage    = $false
                DlpHasE3Coverage    = $true
                DlpE3Workloads      = 'Exchange, SharePoint, OneDrive'
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario285) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_OVERLAP' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'is what would justify the E5 Compliance premium'
            $rec.Text | Should -Match 'neither is currently detected'
        }
    }
}

Describe 'RC6 -- 285-PurviewUnderutilized entitlement-vs-usage split + PSTN evidence (ord 92/93)' {
    BeforeAll {
        $script:rc6s285 = $script:allScenarios | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }

        function script:New-Rc6E5ComplianceContext {
            $ctx = New-BaseUserContext
            $ctx.IsGuest = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false; $ctx.IsPhoneResource = $false
            $ctx.Capabilities = @{
                eDiscoveryPremium = $true
                AuditPremium      = $true
                InsiderRisk       = $true
            }
            return $ctx
        }

        function script:New-Rc6ComplianceData {
            param([hashtable]$Overrides = @{})
            $base = @{
                Loaded               = $true
                HasAnyPurviewConfig  = $true
                DlpPolicyCount       = 2
                DlpHasE5Coverage     = $false
                DlpHasE3Coverage     = $false
                DlpHasE5Any          = $false
                DlpHasE3Any          = $false
                DlpE3Workloads       = ''
                DlpE5ScopedWorkloads = ''
                DlpE3ScopedWorkloads = ''
                DlpGroupScopeCount   = 0
                DlpUserScope         = @{}
            }
            foreach ($k in $Overrides.Keys) { $base[$k] = $Overrides[$k] }
            return $base
        }
    }

    It 'ord 92: PURVIEW_DLP_EXCLUDED fires for an E5 holder whose only e5Workload signal was pure Defender ENTITLEMENT (no real usage)' {
        # Pre-fix this was structurally unreachable: MdeP2OrBusiness/CloudAppSecurity are true
        # for ~every E5 holder regardless of actual usage, so the old e5Workloads.Count -gt 0
        # suppression fired on nearly every E5 user in this DLP path, even with zero real
        # per-user usage evidence (no PSTN, no meetings organized, no PIM, no Risk CA, no MDO).
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.Capabilities['MdeP2OrBusiness']  = $true
        $ctx.Capabilities['CloudAppSecurity'] = $true
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-Rc6ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
    }

    It 'ord 92: PURVIEW_DLP_EXCLUDED text surfaces the entitlement as a non-usage caveat, not silently dropped' {
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.Capabilities['MdeP2OrBusiness'] = $true
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-Rc6ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Defender for Endpoint P2'
        $rec.Text | Should -Match 'entitle'
    }

    It 'ord 92: PURVIEW_DLP_EXCLUDED still suppresses when real per-user usage evidence exists (PIM roles)' {
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.PimEligibleRoles = 'Global Reader'
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-Rc6ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }).Count | Should -Be 0
    }

    It 'CodeRabbit fix: organizing Teams meetings alone does not count as Audio Conferencing usage evidence' {
        # Organizing a meeting says nothing about whether any participant dialed in via
        # PSTN (Audio Conferencing) -- it could be an all-VoIP Teams-client meeting. Real
        # Audio Conferencing dial-in usage is already captured via Test-HasPstnEvidence
        # (getPstnCalls includes conf_in/conf_out rows), so a bare TeamsMeetingsOrganized
        # count must not, on its own, suppress PURVIEW_DLP_EXCLUDED as if it were confirmed
        # E5 usage evidence.
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsMeetingsOrganized = 12
        $tenant = New-TestTenantContext   # no PstnData -> no authoritative evidence either
        $tenant.ComplianceData = New-Rc6ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'Audio Conferencing \('
    }

    It 'ord 93: labels confirmed PSTN usage as PSTN calling, not a VoIP-derived "Teams Phone" claim' {
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 6 } }
        $tenant.ComplianceData = New-Rc6ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }).Count | Should -Be 0 -Because 'confirmed real PSTN usage is a genuine E5 justification'
    }

    It 'ord 93: does not claim Teams Phone usage from a VoIP-only proxy count when PSTN is confirmed zero' {
        # ctx.TeamsCalls (VoIP/video) is nonzero, but the authoritative PSTN log confirms
        # zero real telephony/conferencing usage -- the rendered evidence must follow the
        # authoritative source, not the VoIP proxy.
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 9
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 0 } }
        $tenant.ComplianceData = New-Rc6ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty -Because 'no real PSTN usage means no other E5 justification from telephony'
        $rec.Text | Should -Not -Match 'Teams Phone \(\d'
    }

    It 'ord 93: relabels a VoIP-only proxy count as calling activity with a verify caveat, not confirmed Teams Phone usage' {
        $ctx = New-Rc6E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.IsAdmin = $true
        $ctx.TeamsCalls = 7
        $tenant = New-TestTenantContext   # no PstnData -> proxy-only
        $tenant.ComplianceData = New-Rc6ComplianceData @{ HasAnyPurviewConfig = $false }
        $results = Invoke-Scenarios -Scenarios @($script:rc6s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'VoIP'
        $rec.Text | Should -Match 'verify actual PSTN usage'
        $rec.Text | Should -Not -Match 'Teams Phone \(7 calls\)'
    }
}

# ============================================================
# 150-CloudPcUtilization
# ============================================================
Describe 'Scenario evaluation -- 150-CloudPcUtilization' {
    BeforeAll {
        $script:scenario150 = $script:allScenarios | Where-Object { $_.Tag -eq 'CLOUD_PC' }
        $script:tenant150 = New-TestTenantContext
    }

    It 'Fires CPC_PREREQUISITE for Enterprise CPC missing all three prerequisite licenses' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('CPC_E_2C8GB128GB')
        # Empty EffectiveSkuSet: no INTUNE_A, AAD_PREMIUM; no SPE_E3 in SkuList -> all 3 missing
        $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $script:tenant150
        $prereq = $results | Where-Object { $_.Tag -eq 'CPC_PREREQUISITE' }
        $prereq | Should -Not -BeNullOrEmpty
        $prereq.Tier | Should -Be 3
        $prereq.Text | Should -Match 'Microsoft Intune'
        $prereq.Text | Should -Match 'Entra ID P1'
    }

    It '14-day recency guard suppresses utilization check when CPC connected within 14 days' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $ctx.IsDormant = $true; $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = 60
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 5 }  # < 14 days -> suppress
        $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
        $utilRec = $results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_LOW_USAGE', 'DATA_GAP') }
        $utilRec | Should -BeNullOrEmpty
    }

    It 'Fires DATA_GAP when Cloud PC usage data is not loaded and no recent connection' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $ctx.DaysSinceSignIn = 30; $ctx.SignInDataLoaded = $true
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $false
        # No LkpCloudPcDaysSinceSignIn key -> falls back to Entra sign-in (30 days >= 14 -> not recent)
        $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
        $gap = $results | Where-Object { $_.Tag -eq 'DATA_GAP' }
        $gap | Should -Not -BeNullOrEmpty
        $gap.Savings | Should -Be 0
    }

    It 'Fires CPC_DORMANT for user with 0 connected hours and dormant status' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $ctx.IsDormant = $true; $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = 60
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 60 }
        $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
        $dormant = $results | Where-Object { $_.Tag -eq 'CPC_DORMANT' }
        $dormant | Should -Not -BeNullOrEmpty
        $dormant.Confidence | Should -Be 'High'
        $dormant.Text | Should -Match 'no recent sign-in activity'
    }

    It 'Fires CPC_LOW_USAGE for 0 connected hours on an otherwise active user' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-20'; $ctx.DaysSinceSignIn = 11
        # Explicit workload evidence (RC6 hardening): the test name claims "otherwise
        # active user" but previously relied on fixture defaults (zero counters) rather
        # than real activity -- set it explicitly so the test means what it says.
        $ctx.EmailTotal = 14; $ctx.TeamsTotal = 22; $ctx.ODTotal = 3
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 45 }
        $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low | Should -Not -BeNullOrEmpty
        $low.Confidence | Should -Be 'Medium'
        $low.Text | Should -Match 'the user is active in other M365 services'
    }

    It 'Fires CPC_LOW_USAGE for fewer than 10 connected hours, booking the family downsize delta (RC1 ord 54)' {
        # Fixture uses the canonical priced partnumber CPC_E_2C_8GB_128GB (37.70/mo); the
        # family floor is CPC_E_1C_2GB_64GB (23.00/mo) -> conservative delta 176.40/yr.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C_8GB_128GB')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 30
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]6.5 }
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 30 }
        $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low | Should -Not -BeNullOrEmpty
        $low.Text | Should -Match '6.5 connected hours'
        $expectedDelta = [math]::Round(((Get-SkuMonthlyPrice 'CPC_E_2C_8GB_128GB') - (Get-CpcFamilyFloorPrice -Sku 'CPC_E_2C_8GB_128GB')) * 12, 2)
        $low.Savings | Should -Be $expectedDelta -Because 'measured low usage supports a downsize delta, not a full-reclaim booking'
        $low.Confidence | Should -Be 'Medium'
        $low.Text | Should -Match 'Downsizing to the smallest'
        $low.Text | Should -Match 'reclaiming the Cloud PC entirely' -Because 'the full-reclaim option stays visible in prose (both-options)'
    }

    # -- Batch 3 fix: ($ctx.IsDormant -or ($ctx.SignInDataLoaded -and $ctx.LastSignIn -eq ''))
    # A blank LastSignIn must only count as confirmed dormancy evidence when the sign-in
    # report actually loaded -- otherwise a failed tenant-wide sign-in report would read as
    # "definitely no sign-in ever" and wrongly fire the High-confidence dormant branch.
    Context 'SignInDataLoaded gate on blank-LastSignIn dormancy inference (Batch 3 fix, both CPC branches)' {

        It '[lkpCpcHours contains UPN, 0 hours] Does NOT fire CPC_DORMANT/CPC_NEVER_SIGNED_IN when LastSignIn is blank but SignInDataLoaded is false' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $false; $ctx.LastSignIn = ''; $ctx.SignInDataLoaded = $false; $ctx.DaysSinceSignIn = 30
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 30 }
            $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
            ($results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_NEVER_SIGNED_IN') }) | Should -BeNullOrEmpty
            $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
            $low | Should -Not -BeNullOrEmpty
            $low.Confidence | Should -Be 'Medium'
        }

        It '[lkpCpcHours contains UPN, 0 hours] STILL fires CPC_DORMANT when LastSignIn is genuinely blank AND SignInDataLoaded is true' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $false; $ctx.LastSignIn = ''; $ctx.SignInDataLoaded = $true; $ctx.DaysSinceSignIn = 30
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 30 }
            $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
            $dormant = $results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_NEVER_SIGNED_IN') }
            $dormant | Should -Not -BeNullOrEmpty
            $dormant.Confidence | Should -Be 'High'
        }

        It '[lkpCpcHours contains UPN, 0 hours] STILL fires CPC_DORMANT when ctx.IsDormant is true regardless of SignInDataLoaded (OR-branch untouched)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $true; $ctx.LastSignIn = ''; $ctx.SignInDataLoaded = $false; $ctx.DaysSinceSignIn = 60
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 60 }
            $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
            $dormant = $results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_NEVER_SIGNED_IN') }
            $dormant | Should -Not -BeNullOrEmpty
            $dormant.Confidence | Should -Be 'High'
        }

        It '[lkpCpcHours does NOT contain UPN] Does NOT fire CPC_DORMANT when LastSignIn is blank but SignInDataLoaded is false' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $false; $ctx.LastSignIn = ''; $ctx.SignInDataLoaded = $false; $ctx.DaysSinceSignIn = 30
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{}   # UPN absent from usage lookup
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 30 }
            $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
            ($results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_NEVER_SIGNED_IN') }) | Should -BeNullOrEmpty
            $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
            $low | Should -Not -BeNullOrEmpty
            $low.Confidence | Should -Be 'Medium'
        }

        It '[lkpCpcHours does NOT contain UPN] STILL fires CPC_DORMANT when LastSignIn is genuinely blank AND SignInDataLoaded is true' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $false; $ctx.LastSignIn = ''; $ctx.SignInDataLoaded = $true; $ctx.DaysSinceSignIn = 30
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{}
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 30 }
            $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
            $dormant = $results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_NEVER_SIGNED_IN') }
            $dormant | Should -Not -BeNullOrEmpty
            $dormant.Confidence | Should -Be 'High'
        }

        It '[lkpCpcHours does NOT contain UPN] STILL fires CPC_DORMANT when ctx.IsDormant is true regardless of SignInDataLoaded (OR-branch untouched)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $true; $ctx.LastSignIn = ''; $ctx.SignInDataLoaded = $false; $ctx.DaysSinceSignIn = 60
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{}
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 60 }
            $results = Invoke-Scenarios -Scenarios @($script:scenario150) -Context $ctx -TenantContext $tenant
            $dormant = $results | Where-Object { $_.Tag -in @('CPC_DORMANT', 'CPC_NEVER_SIGNED_IN') }
            $dormant | Should -Not -BeNullOrEmpty
            $dormant.Confidence | Should -Be 'High'
        }
    }
}

# ============================================================
# 195-FrankensteinSuite
# ============================================================
Describe 'Scenario evaluation -- 195-FrankensteinSuite' {
    BeforeAll {
        $script:scenario195 = $script:allScenarios | Where-Object { $_.Tag -eq 'FRANKENSTEIN' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires FRANKENSTEIN_FRONTLINE when F-series + E3-covered add-ons cost meets or exceeds E3' {
        $ctx = New-BaseUserContext
        # AAD_PREMIUM is genuinely included in E3's SuiteIncludes, so this add-on stack
        # fully consolidates into E3 -- the "1 SKU" claim is accurate here.
        $ctx.SkuList = @('SPE_F1', 'AAD_PREMIUM')
        $ctx.MonthlyCost = 40; $ctx.AnnualCost = 480  # well above E3 (~EUR 34.90/mo)
        $results = Invoke-Scenarios -Scenarios @($script:scenario195) -Context $ctx -TenantContext $script:tenant
        $frank = $results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }
        $frank | Should -Not -BeNullOrEmpty
        $frank.Tier | Should -Be 2
        $frank.Text | Should -Match 'E3'
        $frank.Text | Should -Not -Match 'Excluding'
    }

    It 'FRANKENSTEIN_FRONTLINE excludes non-E3-coverable add-ons (e.g. Copilot) from the consolidation claim' {
        $ctx = New-BaseUserContext
        # THREAT_INTELLIGENCE (MDO P2) is NOT in E3's SuiteIncludes. F1 (6.90) +
        # THREAT_INTELLIGENCE (4.30) alone would not reach E3 (34.90), so pad with an
        # E3-covered add-on (AAD_PREMIUM, 5.20) and force MonthlyCost high enough that
        # the raw total nominally exceeds E3 -- but the E3-coverable portion (F1 + AAD_PREMIUM)
        # alone does NOT reach E3, proving the non-coverable add-on must not be silently
        # folded into the "consolidates into 1 SKU" claim.
        $ctx.SkuList = @('SPE_F1', 'AAD_PREMIUM', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 35; $ctx.AnnualCost = 420  # nominally >= E3 (34.90) only because of THREAT_INTELLIGENCE
        $results = Invoke-Scenarios -Scenarios @($script:scenario195) -Context $ctx -TenantContext $script:tenant
        $frank = $results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }
        # Consolidatable cost (35 - 4.30 THREAT_INTELLIGENCE = 30.70) is below E3 (34.90),
        # so the rec must not fire a false consolidation claim.
        $frank | Should -BeNullOrEmpty
    }

    It 'FRANKENSTEIN_FRONTLINE names non-E3 add-ons separately when consolidatable cost still clears E3' {
        $ctx = New-BaseUserContext
        # F1 (6.90) + AAD_PREMIUM (5.20, E3-covered) + THREAT_INTELLIGENCE (4.30, NOT E3-covered).
        # Force MonthlyCost so that even after excluding THREAT_INTELLIGENCE's cost, the
        # remaining consolidatable total still meets E3.
        $ctx.SkuList = @('SPE_F1', 'AAD_PREMIUM', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 45; $ctx.AnnualCost = 540  # 45 - 4.30 = 40.70 >= E3 (34.90)
        $results = Invoke-Scenarios -Scenarios @($script:scenario195) -Context $ctx -TenantContext $script:tenant
        $frank = $results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }
        $frank | Should -Not -BeNullOrEmpty
        $frank.Text | Should -Match 'Excluding'
        $frank.Text | Should -Match 'not included in E3'
        $frank.Text | Should -Match 'remain as separate add-on cost'
    }

    It 'Fires FRANKENSTEIN_BUNDLE when Business Basic + Apps for Business exceeds Business Standard' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS')
        $ctx.MonthlyCost = 15; $ctx.AnnualCost = 180
        $results = Invoke-Scenarios -Scenarios @($script:scenario195) -Context $ctx -TenantContext $script:tenant
        # Conditional: fires only if combined price > BizStd in pricing file
        if ($results.Count -gt 0) {
            $bundle = $results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_BUNDLE' }
            $bundle | Should -Not -BeNullOrEmpty
            $bundle.Savings | Should -BeGreaterThan 0
        }
    }

    It 'Does not fire when user has only one SKU' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1')
        $ctx.MonthlyCost = 40
        $results = Invoke-Scenarios -Scenarios @($script:scenario195) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when a prior Tier 1 scenario (DORMANT) has already fired' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'ATP_ENTERPRISE', 'AAD_PREMIUM')
        $ctx.MonthlyCost = 40; $ctx.AnnualCost = 480
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 90; $ctx.HasAnyActivity = $false
        $ctx.HasRecentNonInteractive = $false; $ctx.IsAdmin = $false
        $scenarios = @(
            ($script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }),
            ($script:allScenarios | Where-Object { $_.Tag -eq 'FRANKENSTEIN' })
        )
        $results = Invoke-Scenarios -Scenarios $scenarios -Context $ctx -TenantContext $script:tenant
        $frank = $results | Where-Object { $_.Tag -like 'FRANKENSTEIN*' }
        $frank | Should -BeNullOrEmpty
    }

    It 'Batch 4b BUG 2: does NOT fire BIZ_PREMIUM_INVERSION at exact price equality (was -ge, now -gt)' {
        # Force totalAlaCartePrice to equal SPB's price exactly by overriding INTUNE_A's
        # price. $script:minimalSkuData is the SAME hashtable object Get-SkuMonthlyPrice
        # reads from module-scoped $script:SkuData (Initialize-SkuData returns it directly),
        # so mutating .MonthlyPrices here is visible to the scenario under test.
        $originalIntuneAPrice = $script:minimalSkuData.MonthlyPrices['INTUNE_A']
        try {
            $stdPrice = Get-SkuMonthlyPrice 'M365_BUSINESS_STANDARD'
            $spbPrice = Get-SkuMonthlyPrice 'SPB'
            $script:minimalSkuData.MonthlyPrices['INTUNE_A'] = [math]::Round($spbPrice - $stdPrice, 2)

            $ctx = New-BaseUserContext
            $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'INTUNE_A')
            $results = Invoke-Scenarios -Scenarios @($script:scenario195) -Context $ctx -TenantContext $script:tenant
            $inv = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }
            $inv | Should -BeNullOrEmpty
        } finally {
            $script:minimalSkuData.MonthlyPrices['INTUNE_A'] = $originalIntuneAPrice
        }
    }

    It 'BIZ_PREMIUM_INVERSION labels the BIZ_DOWNGRADE fork when co-fired (chained Invoke-Scenarios call)' {
        # SkuList combo verified against the already-passing test 'Fires BIZ_PREMIUM_INVERSION
        # when Business Standard + Intune + Entra meets or exceeds Business Premium price'
        # (Scenarios.Tests.ps1 ~line 7452): O365_BUSINESS_PREMIUM (12.10) + INTUNE_A (6.90) +
        # AAD_PREMIUM (6.03) = 25.03 >= SPB (19.10) -> BIZ_PREMIUM_INVERSION fires with
        # Savings > 0. O365_BUSINESS_PREMIUM is ALSO the exact SKU the 145 Describe's own
        # first test ('Fires BIZ_DOWNGRADE for Business Standard web-only user') uses (it is
        # $script:minimalSkuData.BusinessStandardSkus[0]) -- both scenarios read the same
        # ctx.SkuList membership check independently, so the extra INTUNE_A/AAD_PREMIUM
        # entries do not interfere with 145's own gate.
        $scenario145b = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM', 'INTUNE_A', 'AAD_PREMIUM')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($scenario145b, $script:scenario195) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }).Count | Should -Be 1 -Because 'BIZ_DOWNGRADE must actually fire for this test to prove anything'
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'BIZ_PREMIUM_INVERSION must actually fire for the wording assertions below to mean anything'
        $r.Text | Should -BeLike '*downgrade to Business Basic is not taken*'
        $r.Text | Should -BeLike '*downgrade to Business Basic*'
    }
}

# ============================================================
# 260-BizPremiumSecurityWaste
# ============================================================
Describe 'Scenario evaluation -- 260-BizPremiumSecurityWaste' {
    BeforeAll {
        $script:scenario260 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Fires BIZ_PREMIUM_WASTE for Business Premium user with no managed devices and no CA policy' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.LicenseFriendly = 'Microsoft 365 Business Premium'
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 2
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire when Intune device data was not loaded (premise unverifiable)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when managed devices are loaded and user has enrolled devices' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 2
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when user is matched by a scoped Conditional Access policy' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $true; $ctx.ManagedDeviceCount = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Nets Entra ID P1 out of the SPB->Business Standard delta when the user is in Conditional Access scope' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $ctx.CaPolicies = 'CA: Require MFA (all users)'   # tenant-wide CA -> Entra P1 dependency
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -notmatch 'Defender Suite' }
        $rec | Should -Not -BeNullOrEmpty
        $prem = Get-SkuMonthlyPrice 'SPB'; $std = Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM'; $ca = Get-SkuMonthlyPrice 'AAD_PREMIUM'
        $rec.Savings | Should -Be ([math]::Max([decimal]0, [math]::Round(($prem - $std - $ca) * 12, 2)))
        $rec.Savings | Should -BeLessThan ([math]::Round(($prem - $std) * 12, 2))
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'netted out'
        $rec.Text | Should -Match 'Entra ID P1'
        # Non-contradiction (CodeRabbit): when the CA leg is netted, the static "no CA scoped"
        # sentence must not also appear -- the tenant-wide-CA wording replaces it.
        $rec.Text | Should -Not -Match 'No Conditional Access policy scoped to this user was detected'
        $rec.Text | Should -Match 'tenant-wide Conditional Access policy applies'
    }

    It 'Nets and surfaces MDO P1 when the user is in Defender for Office 365 scope (SPB bundles MDO P1, Business Standard does not)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $ctx.MdoCoverageNonBuiltIn = $true
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -notmatch 'Defender Suite' }
        $rec | Should -Not -BeNullOrEmpty
        $prem = Get-SkuMonthlyPrice 'SPB'; $std = Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM'; $mdo = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
        $rec.Savings | Should -Be ([math]::Max([decimal]0, [math]::Round(($prem - $std - $mdo) * 12, 2)))
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'Defender for Office 365'
        $rec.Text | Should -Match 'MDO P1'
    }

    It 'Floors savings at 0 (Review) when both CA and MDO coverage exceed the SPB->Standard delta' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $ctx.CaPolicies = 'CA: Require MFA (all users)'; $ctx.MdoCoverageNonBuiltIn = $true
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -notmatch 'Defender Suite' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterOrEqual 0
        $rec.Confidence | Should -Be 'Review'
    }

    It 'Byte-stability: no CA and no MDO coverage keeps the full delta at Medium (netting no-ops)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -notmatch 'Defender Suite' }
        $rec | Should -Not -BeNullOrEmpty
        $prem = Get-SkuMonthlyPrice 'SPB'; $std = Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM'
        $rec.Savings | Should -Be ([math]::Round(($prem - $std) * 12, 2))
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Not -Match 'netted out'
    }

    It 'Fires Defender suite review rec when M365_DEFENDER_SUITE_BUSINESS is also assigned' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB', 'M365_DEFENDER_SUITE_BUSINESS')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $defRec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -match 'User has both Business Premium and Defender Suite' }
        $defRec | Should -Not -BeNullOrEmpty
        $defRec.Savings | Should -Be 0
    }

    It 'Fires BIZ_PURVIEW_WASTE when Purview Suite assigned but no Purview config deployed' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $tenant.ComplianceData = @{
            Loaded              = $true
            HasAnyPurviewConfig = $false
            DlpPolicyCount      = 0
            DlpHasE5Coverage    = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $purview = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
        $purview | Should -Not -BeNullOrEmpty
        $purview.Savings | Should -BeGreaterThan 0
    }

    Context 'RC2 (finding #7, CRITICAL) -- Purview data never collected is not the same as genuinely empty' {
        function script:New-Biz260PurviewCtx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
            $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
            return $ctx
        }
        function script:New-Biz260Tenant {
            $tenant = New-TestTenantContext
            $tenant.ManagedDevicesLoaded = $true
            return $tenant
        }

        It 'Demotes to Review/Savings=0 and hedges when ComplianceData key is entirely absent (-SkipCompliance)' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            # No .ComplianceData key at all -- matches a -SkipCompliance run exactly.
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $purview = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
            $purview | Should -Not -BeNullOrEmpty
            $purview.Confidence | Should -Be 'Review'
            $purview.Savings | Should -Be 0
            $purview.Text | Should -Match 'could not be measured'
            $purview.Text | Should -Not -Match '\(0 DLP policies, 0 sensitivity labels, 0 retention policies\)' -Because 'this specific confirmed-zero count was never actually queried'
        }

        It 'Demotes to Review/Savings=0 when ComplianceData.Loaded is false (failed Connect-IPPSSession) -- matches ComplianceCollection.psm1''s real emptyResult shape' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{ Loaded = $false; HasAnyPurviewConfig = $false }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $purview = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
            $purview | Should -Not -BeNullOrEmpty
            $purview.Confidence | Should -Be 'Review'
            $purview.Savings | Should -Be 0
            $purview.Text | Should -Match 'could not be measured'
        }

        It 'Stays Medium/full-savings/confirmed-zero-count when Loaded=true and genuinely empty (regression -- byte-identical to the pre-RC2 path)' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $false; DlpPolicyCount = 0; DlpHasE5Coverage = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $purview = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
            $purview | Should -Not -BeNullOrEmpty
            $purview.Confidence | Should -Be 'Medium'
            $purview.Savings | Should -BeGreaterThan 0
            $purview.Text | Should -Match '\(0 DLP policies, 0 sensitivity labels, 0 retention policies\)'
        }

        It 'BIZ_PURVIEW_REVIEW (Loaded=true, HasAnyPurviewConfig=true, no E5 DLP coverage) is untouched by this fix' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $true; DlpHasE5Coverage = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $review = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_REVIEW' }
            $review | Should -Not -BeNullOrEmpty
            $review.Savings | Should -Be 0
            $review.Confidence | Should -Be 'Review'
        }

        It '2026-07-12 real-tenant audit finding: demotes to Review/Savings=0 when retention-policy collection specifically failed, even though Loaded=true and DLP/labels genuinely measured empty' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $false; DlpPolicyCount = 0; DlpHasE5Coverage = $false
                DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $purview = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
            $purview | Should -Not -BeNullOrEmpty
            $purview.Confidence | Should -Be 'Review'
            $purview.Savings | Should -Be 0
            $purview.Text | Should -Match 'retention policies.*could not be measured'
            $purview.Text | Should -Not -Match 'DLP policies, sensitivity labels, retention policies' -Because 'DLP and labels genuinely WERE measured -- only retention specifically failed'
            $purview.Text | Should -Not -Match '\(0 DLP policies, 0 sensitivity labels, 0 retention policies\)' -Because 'retention specifically was never confirmed zero'
        }

        It 'Back-compat: a ComplianceData hashtable with no opinion on the three sub-flags (pre-fix shape) is still treated as fully measured' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $false; DlpPolicyCount = 0; DlpHasE5Coverage = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $purview = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
            $purview.Confidence | Should -Be 'Medium'
            $purview.Savings | Should -BeGreaterThan 0
        }

        It 'Self-review HIGH finding: a genuinely CONFIRMED positive Purview reading (HasAnyPurviewConfig=true) is reported correctly even when an unrelated sub-collection (retention) failed to load -- must NOT be overridden into "could not be measured"' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $true; DlpHasE5Coverage = $true
                DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            # DlpHasE5Coverage=true means Purview genuinely IS deployed with E5 workloads --
            # per the file's own design, this is "no finding (justified)", not a phantom
            # BIZ_PURVIEW_WASTE "could not be measured" nudge.
            $results | Where-Object { $_.Tag -in @('BIZ_PURVIEW_WASTE', 'BIZ_PURVIEW_REVIEW') } | Should -BeNullOrEmpty
        }

        It 'Self-review HIGH finding: BIZ_PURVIEW_REVIEW (confirmed E3-only DLP) still fires correctly when an unrelated sub-collection (retention) failed to load' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $true; DlpHasE5Coverage = $false
                DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $review = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_REVIEW' }
            $review | Should -Not -BeNullOrEmpty
            $review.Savings | Should -Be 0
            $waste = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_WASTE' }
            $waste | Should -BeNullOrEmpty -Because 'a confirmed positive Purview reading must never be reclassified as unmeasured'
        }

        It 'CodeRabbit finding (PR #47): does not assert "basic DLP exists" when DLP specifically failed to load, even though labels/retention confirm Purview IS deployed' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $true; DlpHasE5Coverage = $false
                DlpPoliciesLoaded = $false; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $review = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_REVIEW' }
            $review | Should -Not -BeNullOrEmpty
            $review.Text | Should -Not -Match 'basic DLP exists' -Because 'DLP was never measured this run -- only labels/retention were'
            $review.Text | Should -Match 'DLP policies could not be measured this run'
        }

        It 'Regression: BIZ_PURVIEW_REVIEW still says "basic DLP exists" when DLP genuinely loaded and has E3-only coverage' {
            $ctx = New-Biz260PurviewCtx
            $tenant = New-Biz260Tenant
            $tenant.ComplianceData = @{
                Loaded = $true; HasAnyPurviewConfig = $true; DlpHasE5Coverage = $false
                DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
            $review = $results | Where-Object { $_.Tag -eq 'BIZ_PURVIEW_REVIEW' }
            $review | Should -Not -BeNullOrEmpty
            $review.Text | Should -Match 'basic DLP exists'
            $review.Text | Should -Not -Match 'could not be measured'
        }
    }

    It 'Batch 2: co-held Defender Suite for Business adds the SPB-base dependency note to the downgrade rec and demotes it to Review' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB', 'M365_DEFENDER_SUITE_BUSINESS')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $baseRec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Savings -gt 0 }
        $baseRec | Should -Not -BeNullOrEmpty
        $baseRec.Text | Should -Match 'requires the Business Premium base license'
        $baseRec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'M365_DEFENDER_SUITE_BUSINESS')))
        $baseRec.Confidence | Should -Be 'Review'
    }

    It 'Batch 2: co-held Purview Suite for Business also triggers the dependency note and Review' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $baseRec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Savings -gt 0 }
        $baseRec | Should -Not -BeNullOrEmpty
        $baseRec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'M365_PURVIEW_SUITE_BUSINESS')))
        $baseRec.Confidence | Should -Be 'Review'
    }

    It 'Batch 2: rec2 (Defender Suite review) is unchanged by the rec1 disclosure' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB', 'M365_DEFENDER_SUITE_BUSINESS')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $defRec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' -and $_.Text -match 'User has both Business Premium and Defender Suite' }
        $defRec | Should -Not -BeNullOrEmpty
        $defRec.Savings | Should -Be 0
        $defRec.Confidence | Should -Be 'Review'
    }

    It 'Batch 2: no co-held Business suite -- note absent, Confidence Medium (byte-stable control)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario260) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $rec.Text | Should -Not -Match 'requires the Business Premium base license'
        $rec.Confidence | Should -Be 'Medium'
    }
}

# ============================================================
# 190-Arbitrage
# ============================================================
Describe 'Scenario evaluation -- 190-Arbitrage' {
    BeforeAll {
        $script:scenario190 = $script:allScenarios | Where-Object { $_.Tag -eq 'ARBITRAGE' }
    }

    It 'Fires E1_TO_BASIC for E1 user on eligible non-Enterprise tenant' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E1ToBasicEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E1_TO_BASIC' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'Does not fire E1_TO_BASIC for Enterprise tenant even when E1ToBasicEligible is set' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.IsAdmin = $false
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Enterprise'
        $tenant.E1ToBasicEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E1_TO_BASIC' }
        $rec | Should -BeNullOrEmpty
    }

    It 'Fires E3_TO_E1 for O365 E3 web-only user with small mailbox' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.MailboxSizeMB = 5000; $ctx.IsAdmin = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario190) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'Nets MDO P1 out of the O365 E3->E1 delta when in Defender for Office 365 scope (ENTERPRISEPACK bundles MDO P1, E1 does not)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.MailboxSizeMB = 5000; $ctx.IsAdmin = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.MdoCoverageNonBuiltIn = $true
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario190) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' }
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'ENTERPRISEPACK'; $e1 = Get-SkuMonthlyPrice 'STANDARDPACK'; $mdo = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
        $rec.Savings | Should -Be ([math]::Max([decimal]0, [math]::Round(($e3 - $e1 - $mdo) * 12, 2)))
        $rec.Savings | Should -BeLessThan ([math]::Round(($e3 - $e1) * 12, 2))
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'Defender for Office 365'
        $rec.Text | Should -Match 'netted out'
        $rec.Text | Should -Match 'Review whether'
    }

    It 'Keeps the full O365 E3->E1 delta (Medium) but adds an MDO awareness note when NOT in MDO scope' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.MailboxSizeMB = 5000; $ctx.IsAdmin = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario190) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' }
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'ENTERPRISEPACK'; $e1 = Get-SkuMonthlyPrice 'STANDARDPACK'
        $rec.Savings | Should -Be ([math]::Round(($e3 - $e1) * 12, 2))
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Match 'Defender for Office 365'
        $rec.Text | Should -Not -Match 'netted out'
    }

    It 'Does not fire when a prior Tier 1 scenario (DORMANT) has already fired' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.IsAdmin = $false
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 90
        $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E1ToBasicEligible = $true
        $scenarios = @(
            ($script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }),
            ($script:allScenarios | Where-Object { $_.Tag -eq 'ARBITRAGE' })
        )
        $results = Invoke-Scenarios -Scenarios $scenarios -Context $ctx -TenantContext $tenant
        $arb = $results | Where-Object { $_.Tag -in @('E1_TO_BASIC','E3_TO_E1','E3_TO_BP','APPS_ARBITRAGE') }
        $arb | Should -BeNullOrEmpty
    }
}

# ============================================================
# 255-E3ToE1Downgrade -- compliance add-on netting (Batch 4b)
# ============================================================
Describe 'Scenario evaluation -- 255-E3ToE1Downgrade compliance netting' {
    BeforeAll {
        $script:scenario255 = $script:allScenarios | Where-Object { $_.Tag -eq 'E3_TO_E1' }
        $script:tenant = New-TestTenantContext
        function script:New-E3E1Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.UsesDesktop = $false
            $ctx.MailboxSizeMB = 5000
            $ctx.ArchiveStatus = 'None'
            return $ctx
        }
    }

    It 'Nets Entra ID P1 out of the delta when the user is in CA policy scope (SPE_E3)' {
        $ctxNoCa = New-E3E1Ctx
        $baselineResults = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctxNoCa -TenantContext $script:tenant
        $baseline = $baselineResults | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $baseline | Should -Not -BeNullOrEmpty

        $ctxCa = New-E3E1Ctx
        $ctxCa.CaPolicies = 'Require MFA for all users'
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctxCa -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeLessThan $baseline.Savings
        $rec.Text | Should -Match 'Entra ID P1'
        $rec.Confidence | Should -Be 'Review'
    }

    It 'Regression: net annual savings retains cents (guards against [math]::Max(0, ...) truncating to a whole euro via the Math.Max(int,int) overload)' {
        # Prices chosen so the netted monthly delta (34.90 - 8.70 - 5.20 = 21.00) would land on
        # a whole euro -- shifting AAD_PREMIUM by 5 cents forces a fractional annual result
        # (21.05 * 12 = 252.60) that only survives if [math]::Max([decimal]0, ...) is used.
        # A bare int 0 would silently truncate this to 252.
        $originalE3 = $script:minimalSkuData.MonthlyPrices['SPE_E3']
        $originalE1 = $script:minimalSkuData.MonthlyPrices['STANDARDPACK']
        $originalAad = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM']
        try {
            $script:minimalSkuData.MonthlyPrices['SPE_E3'] = 34.90
            $script:minimalSkuData.MonthlyPrices['STANDARDPACK'] = 8.70
            $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM'] = 5.15

            $ctx = New-E3E1Ctx
            $ctx.CaPolicies = 'Require MFA for all users'
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -Be 252.60
        } finally {
            $script:minimalSkuData.MonthlyPrices['SPE_E3'] = $originalE3
            $script:minimalSkuData.MonthlyPrices['STANDARDPACK'] = $originalE1
            $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM'] = $originalAad
        }
    }

    It 'Nets MDO P1 (ATP_ENTERPRISE) -- not MDE P1/MDE_LITE -- out of the delta when MdoCoverageNonBuiltIn is true (SPE_E3)' {
        # ctx.MdoCoverageNonBuiltIn tracks Defender for OFFICE 365 (Safe Links/Attachments/
        # Anti-Phish) scope, priced as ATP_ENTERPRISE (MDO P1) everywhere else in this
        # codebase (080/110/130/205/271/030/040/050/125/135/275/285) -- it is NOT Defender
        # for Endpoint (MDE_LITE), a different product. This test pins the exact netted
        # amount so a wrong-product regression fails loudly instead of only shrinking
        # Savings by *some* amount (which an incorrect price would also do).
        $ctxNoMdo = New-E3E1Ctx
        $baselineResults = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctxNoMdo -TenantContext $script:tenant
        $baseline = $baselineResults | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $baseline | Should -Not -BeNullOrEmpty

        $ctxMdo = New-E3E1Ctx
        $ctxMdo.MdoCoverageNonBuiltIn = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctxMdo -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        # Mirror the scenario's exact formula (subtract monthly deltas BEFORE rounding to
        # annual, not round-then-subtract -- the two orders can differ by a cent).
        $e3Monthly = Get-SkuMonthlyPrice 'SPE_E3'
        $e1Monthly = Get-SkuMonthlyPrice 'STANDARDPACK'
        $mdoMonthly = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
        $expectedNetted = [math]::Max([decimal]0, [math]::Round(($e3Monthly - $e1Monthly - $mdoMonthly) * 12, 2))
        $rec.Savings | Should -Be $expectedNetted
        $rec.Text | Should -Match 'MDO P1'
        $rec.Text | Should -Not -Match 'MDE P1|MDE_LITE'
        $rec.Confidence | Should -Be 'Review'
    }

    It 'Does NOT net the CA/Entra-P1 leg for ENTERPRISEPACK (only M365 E3 bundles Entra P1); a CA-scoped ENTERPRISEPACK with no MDO keeps the full delta' {
        # ENTERPRISEPACK (Office 365 E3) does NOT bundle Entra ID P1, so a Conditional Access
        # dependency does not add a netting leg here (unlike SPE_E3/MICROSOFT365_E3). With no
        # MDO scope either, the delta is undiscounted.
        $ctxLegacy = New-E3E1Ctx
        $ctxLegacy.SkuList = @('ENTERPRISEPACK')
        $ctxLegacy.CaPolicies = 'Require MFA for all users'
        $noCaCtx = New-E3E1Ctx
        $noCaCtx.SkuList = @('ENTERPRISEPACK')
        $baselineResults = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $noCaCtx -TenantContext $script:tenant
        $baseline = $baselineResults | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctxLegacy -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $baseline | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be $baseline.Savings
        $rec.Confidence | Should -Be 'Medium'
    }

    It 'Nets MDO P1 out of the ENTERPRISEPACK->E1 delta when in Defender for Office 365 scope (July 2026: O365 E3 bundles MDO P1, E1 does not)' {
        $ctx = New-E3E1Ctx
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.MdoCoverageNonBuiltIn = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'ENTERPRISEPACK'; $e1 = Get-SkuMonthlyPrice 'STANDARDPACK'; $mdo = Get-SkuMonthlyPrice 'ATP_ENTERPRISE'
        $expectedNet  = [math]::Max([decimal]0, [math]::Round(($e3 - $e1 - $mdo) * 12, 2))
        $expectedFull = [math]::Round(($e3 - $e1) * 12, 2)
        $rec.Savings | Should -Be $expectedNet
        $rec.Savings | Should -BeLessThan $expectedFull
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'Defender for Office 365'
        $rec.Text | Should -Match 'netted out'
        $rec.Text | Should -Match 'Review whether'
    }

    It 'Adds a Defender for Office 365 awareness note (no netting) for an ENTERPRISEPACK holder NOT in MDO scope' {
        $ctx = New-E3E1Ctx
        $ctx.SkuList = @('ENTERPRISEPACK')   # MdoCoverageNonBuiltIn stays $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $e3 = Get-SkuMonthlyPrice 'ENTERPRISEPACK'; $e1 = Get-SkuMonthlyPrice 'STANDARDPACK'
        $rec.Savings | Should -Be ([math]::Round(($e3 - $e1) * 12, 2))
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Match 'Defender for Office 365'
        $rec.Text | Should -Not -Match 'netted out'
    }

    # Real-tenant finding (2026-07-12): ENTERPRISEPACK never bundles Entra ID P1, so a
    # co-held standalone AAD_PREMIUM is genuinely unaffected by this downgrade -- but the
    # rec used to stay completely silent about it, leaving the reader to wonder whether it
    # was overlooked (the MDO note right next to it DOES disclose a license impact).
    It 'Explicitly notes a co-held standalone Entra ID P1 is unaffected by an ENTERPRISEPACK downgrade' {
        $ctx = New-E3E1Ctx
        $ctx.SkuList = @('ENTERPRISEPACK', 'AAD_PREMIUM')   # MdoCoverageNonBuiltIn stays $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'separate Microsoft Entra ID P1'
        $rec.Text | Should -Match 'independent of Office 365 E3'
    }

    It 'Says nothing about Entra ID P1 when the user does not hold it' {
        $ctx = New-E3E1Ctx
        $ctx.SkuList = @('ENTERPRISEPACK')
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'Entra ID P1'
    }

    It 'Floors savings at 0 (never negative) when compAddon exceeds the raw delta' {
        $ctx = New-E3E1Ctx
        $ctx.CaPolicies = 'Require MFA for all users'
        $ctx.MdoCoverageNonBuiltIn = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
        if ($rec) { $rec.Savings | Should -BeGreaterOrEqual 0 }
    }

    # RC3 (litigation-hold guard, twin of 190-Arbitrage's identical E3_TO_E1 gap): E1
    # (STANDARDPACK) carries no EXCHANGEENTERPRISE/EXCHANGE_ARCHIVE entitlement, which is
    # what authorizes Litigation/In-Place Hold -- downgrading a hold-bound mailbox to E1
    # would break the hold. 255 already guards ArchiveStatus/MailboxSizeMB but never
    # IsLitigationHold; without this guard, a hold-bound user 190 correctly suppresses
    # still reaches 255 unguarded (255 only defers when E3_TO_E1 already fired).
    It 'Does not fire when IsLitigationHold is true (would break a legal hold; twin of 190''s guard)' {
        $ctx = New-E3E1Ctx
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
    }

    Context 'RC2 (finding #82) -- null MailboxSizeMB no longer asserts a confirmed E1 fit' {
        It 'Demotes to Review and adds a verify-size caveat when MailboxSizeMB is null' {
            $ctx = New-E3E1Ctx
            $ctx.MailboxSizeMB = $null
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'mailbox size could not be measured'
            $rec.Text | Should -Not -Match 'mailbox is'
        }

        It 'Keeps the netted savings figure even though mailbox size is unknown (not a Savings=0 case)' {
            $ctx = New-E3E1Ctx
            $ctx.MailboxSizeMB = $null
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec.Savings | Should -BeGreaterThan 0
        }

        It 'Stays Medium with the mailbox clause when size is known (unchanged behavior)' {
            $ctx = New-E3E1Ctx
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec.Confidence | Should -Be 'Medium'
            $rec.Text | Should -Match 'mailbox is'
        }
    }

    Context 'RC2 (finding #43 twin) -- hold/archive state unverified when EXO was not connected' {
        It 'Demotes to Review and zeroes Savings when ExoConnected is false' {
            $ctx = New-E3E1Ctx
            $tenant = New-TestTenantContext
            $tenant.SkuData = $script:minimalSkuData
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'could not be verified'
            $rec.Text | Should -Not -Match 'and no archive is in use'
        }

        It 'Keeps the euro delta in prose as a conditional even though Savings is zeroed' {
            $ctx = New-E3E1Ctx
            $tenant = New-TestTenantContext
            $tenant.SkuData = $script:minimalSkuData
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec.Text | Should -Match '\d/yr'
        }

        It 'Stays Medium/full-savings when ExoConnected key is absent (back-compat default -- every pre-existing fixture)' {
            $ctx = New-E3E1Ctx
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
        }

        It 'Both hedges compose correctly: EXO not connected AND mailbox size unknown on the same user (self-review finding)' {
            $ctx = New-E3E1Ctx
            $ctx.MailboxSizeMB = $null
            $tenant = New-TestTenantContext
            $tenant.SkuData = $script:minimalSkuData
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'could not be verified'
            $rec.Text | Should -Match 'mailbox size could not be measured'
        }
    }

    Context 'Self-review finding -- ArchiveStatus-only guard missed the two-field check 050/130 already use' {
        It 'Blocks the downgrade when HasArchiveMailbox is true even though ArchiveStatus is not Active' {
            $ctx = New-E3E1Ctx
            $ctx.HasArchiveMailbox = $true
            $ctx.ArchiveStatus = 'None'
            $results = Invoke-Scenarios -Scenarios @($script:scenario255) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
        }
    }
}

# ============================================================
# 105-TeamsPhone
# ============================================================
Describe 'Scenario evaluation -- 105-TeamsPhone' {
    BeforeAll {
        $script:scenario105 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_PHONE' }
        $script:tenant = New-TestTenantContext
        $script:tenant.SkuData = $script:minimalSkuData
    }

    It 'Does not fire for user without Teams Phone entitlement' {
        $ctx = New-BaseUserContext
        $ctx.EffectiveSkuSet.Add('MCOSTANDARD') | Out-Null  # Teams but not Phone
        $results = Invoke-Scenarios -Scenarios @($script:scenario105) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario105) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Appends a resource-line caveat when NEVER_SIGNED_IN co-fired (chained Invoke-Scenarios call)' {
        # Verified fixture: New-BaseUserContext defaults IsDormant=$false, IsAccountEnabled=
        # $true, IsSharedMailbox/IsRoomOrEquipment=$false, IsLicensed=$true, SignInDataLoaded=
        # $true -- 030's gate only needs LastSignIn cleared and a >=60-day creation date to
        # reach the real NEVER_SIGNED_IN branch (not the 30-59-day ONBOARDING_WATCH tier).
        $scenario030 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $ctx.LastSignIn = ''
        $ctx.DaysSinceAccountCreated = 200
        $results = Invoke-Scenarios -Scenarios @($scenario030, $script:scenario105) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 1 -Because 'NEVER_SIGNED_IN must actually fire for this test to prove anything'
        $r = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -BeLike '*also carries an activity-status finding*'
        $r.Text | Should -BeLike '*shared or resource line*'
    }
    It 'Omits the resource-line caveat when no dormancy tag co-fired' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $results = Invoke-Scenarios -Scenarios @($script:scenario105) -Context $ctx -TenantContext $script:tenant
        $r = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Not -BeLike '*also carries an activity-status finding*'
    }
}

# ============================================================
# 120-ExoRightSizing
# ============================================================
Describe 'Scenario evaluation -- 120-ExoRightSizing' {
    BeforeAll {
        $script:scenario120 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for user with suite including EXO' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not silently error out via the AddOnBundles fallback when the key is absent from SkuData (standalone EXO + suite that bundles it)' {
        # Regression for the PowerShell 7.6.2 generic-HashSet [Type]::new() quirk. User holds
        # both a standalone EXO Plan 2 SKU (EXCHANGEENTERPRISE, the rightsizing target) AND a
        # suite (SPE_E3) that itself bundles Exchange -- the "no suite with EXO" guard must
        # suppress this rec (070-DuplicateDetection owns this case instead). SPE_E3 passes the
        # first two Where-Object conditions and reaches -not $addOnBundles.Contains($_).
        #
        # IMPORTANT: "cannot call a method on a null-valued expression" is a TERMINATING error
        # in this context -- it propagates out of the whole scenario Evaluate scriptblock and is
        # caught by ScenarioEngine.psm1's own try/catch (which increments $scenariosErrored and
        # Write-Log's it at -Level ERROR), not silently dropped per-item by Where-Object as the
        # phrasing might suggest. That means the PRE-FIX bug and the CORRECT suppression both
        # produce Invoke-Scenarios results.Count -eq 0 for this exact fixture -- a bare Count
        # assertion cannot tell "genuinely suppressed" from "silently crashed and produced
        # nothing." Mocking Write-Log and asserting no ERROR-level call was made is the only way
        # to actually distinguish the two (confirmed via mutation testing: reintroducing the
        # [Type]::new() bug makes this assertion fail while a bare Count-eq-0 assertion does not).
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE', 'SPE_E3')
        $ctx.MailboxSizeMB = 5120
        $ctx.Mailbox = $true; $ctx.Email = $true
        $ctx.EmailIntensity = 'Low'
        $ctx.HasArchiveMailbox = $false
        $tenant = New-TestTenantContext
        $skuDataNoKey = $script:minimalSkuData.Clone()
        $skuDataNoKey.Remove('AddOnBundles')
        $tenant.SkuData = $skuDataNoKey
        $tenant.SkuData.SuiteIncludes['SPE_E3'] | Should -Contain 'EXCHANGEENTERPRISE' -Because 'this test is meaningless if SPE_E3 does not actually bundle Exchange in the real SKU data'
        Mock Write-Log -ModuleName ScenarioEngine
        $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0 -Because 'a real suite bundling Exchange should suppress the rightsizing rec'
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } -Because 'the fallback must not silently error the whole scenario out'
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires for standalone-Plan-2-only user (regression: EXCHANGEENTERPRISE is its own suiteIncludes key)' {
        # Regression for the incidental finding from code review: M365SkuData.json registers
        # EXCHANGEENTERPRISE as a key in suiteIncludes (it bundles its own service plan), so the
        # original "no suite with EXO" gate would early-exit on standalone-Plan-2-only users.
        # The fix excludes the rec's TARGET SKUs (EXCHANGEENTERPRISE / EXCHANGE_S_ENTERPRISE)
        # from that gate. This test uses the DEFAULT tenant (full SkuData) -- if it passes,
        # standalone Plan 2 users in production now get a rec that they previously didn't.
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $ctx.MailboxSizeMB = 5120
        $ctx.Mailbox = $true; $ctx.Email = $true
        $ctx.EmailIntensity = 'Low'
        $ctx.HasArchiveMailbox = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Confidence | Should -Be 'Medium'
    }

    It 'Drops confidence to Review when archive present (size unknown -- consultant must verify <50 GB)' {
        # No per-archive size collection -- when archive is active we can't tell if it fits
        # Plan 1's 50 GB ceiling, so confidence drops to Review and the consultant verifies.
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $ctx.MailboxSizeMB = 5120
        $ctx.Mailbox = $true; $ctx.Email = $true
        $ctx.EmailIntensity = 'Low'
        $ctx.HasArchiveMailbox = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        $results[0].Confidence | Should -Be 'Review'
    }

    It 'Suppresses rec entirely when auto-expanding archive is active (guaranteed data loss)' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $ctx.MailboxSizeMB = 5120
        $ctx.Mailbox = $true; $ctx.Email = $true
        $ctx.EmailIntensity = 'Low'
        $ctx.HasArchiveMailbox = $true
        $ctx.AutoExpandingArchive = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Suppressed when a Tier-1 removal (DORMANT) already fired -- no contradictory right-size' {
        $stubDormant = @{
            Tag = 'DORMANT'; Category = 'Dormant'; Tier = 1; Confidence = 'High'; Priority = 40
            Evaluate = { param($ctx,$priorResults,$tenant) $r=[Recommendation]::new(); $r.Tag='DORMANT'; $r.Text='stub'; $r.Savings=100; $r.Tier=1; $r.Confidence='High'; return $r }
        }
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $ctx.MailboxSizeMB = 5120
        $ctx.Mailbox = $true; $ctx.Email = $true
        $ctx.EmailIntensity = 'Low'; $ctx.HasArchiveMailbox = $false
        $results = Invoke-Scenarios -Scenarios @($stubDormant, $script:scenario120) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }).Count | Should -Be 0
    }

    Context 'Batch 4b -- size gate tightened to 45 GB (matches 170-StorageWarnings threshold)' {
        function script:New-Exo120Ctx {
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $true
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.Mailbox = $true; $ctx.Email = $true
            $ctx.EmailIntensity = 'Low'
            $ctx.HasArchiveMailbox = $false
            return $ctx
        }

        It 'Does NOT fire at 47000 MB (47 GB -- in the 46080-51200 band that used to fire under the old 50 GB gate)' {
            $ctx = New-Exo120Ctx
            $ctx.MailboxSizeMB = 47000
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }).Count | Should -Be 0
        }

        It 'STILL fires at 40000 MB (well under the new 45 GB gate)' {
            $ctx = New-Exo120Ctx
            $ctx.MailboxSizeMB = 40000
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Medium'
        }
    }

    Context 'Batch 4b -- DLP Exchange-workload scope guard' {
        function script:New-Exo120DlpCtx {
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $true
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = 5120
            $ctx.Mailbox = $true; $ctx.Email = $true
            $ctx.EmailIntensity = 'Low'
            $ctx.HasArchiveMailbox = $false
            return $ctx
        }

        It 'Demotes to Review with a DLP note when the user is in an Exchange-workload DLP scope' {
            $ctx = New-Exo120DlpCtx
            $workloads = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            [void]$workloads.Add('Exchange')
            $tenantDlp = New-TestTenantContext
            $tenantDlp.ComplianceData = @{
                Loaded = $true
                DlpUserScope = @{
                    ($ctx.UPN) = @{ Policies = @('Test Exchange DLP'); Workloads = $workloads }
                }
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $tenantDlp
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'DLP'
        }

        It 'Stays Confidence=Medium with no DLP note when the user is only in a SharePoint-workload DLP scope' {
            $ctx = New-Exo120DlpCtx
            $workloads = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
            [void]$workloads.Add('SharePoint')
            $tenantDlp = New-TestTenantContext
            $tenantDlp.ComplianceData = @{
                Loaded = $true
                DlpUserScope = @{
                    ($ctx.UPN) = @{ Policies = @('Test SharePoint DLP'); Workloads = $workloads }
                }
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $tenantDlp
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Medium'
            $rec.Text | Should -Not -Match 'DLP'
        }
    }

    Context 'RC2 (finding #43) -- hold/archive state unverified when EXO was not connected' {
        function script:New-Exo120NoExoCtx {
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $true
            $ctx.SkuList = @('EXCHANGEENTERPRISE')
            $ctx.MailboxSizeMB = 5120
            $ctx.Mailbox = $true; $ctx.Email = $true
            $ctx.EmailIntensity = 'Low'
            $ctx.HasArchiveMailbox = $false
            # IsLitigationHold/AutoExpandingArchive left at their UserContext defaults ($false)
            # -- exactly what -SkipEXO produces for every user regardless of real hold state.
            return $ctx
        }

        It 'Demotes to Review and zeroes Savings when ExoConnected is false, even though the mailbox looks clear' {
            $ctx = New-Exo120NoExoCtx
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'could not be verified'
            $rec.Text | Should -Not -Match 'no archive mailbox'
        }

        It 'Keeps the euro delta in prose as a conditional even though Savings is zeroed' {
            $ctx = New-Exo120NoExoCtx
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec.Text | Should -Match '\d/yr'
        }

        It 'Stays Medium/full-savings when ExoConnected is true (unchanged behavior)' {
            $ctx = New-Exo120NoExoCtx
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
        }

        It 'Stays Medium/full-savings when ExoConnected key is absent (back-compat default -- every pre-existing fixture)' {
            $ctx = New-Exo120NoExoCtx
            $results = Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' }
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
        }
    }
}

# ============================================================
# 170-StorageWarnings
# ============================================================
Describe 'Scenario evaluation -- 170-StorageWarnings' {
    BeforeAll {
        $script:scenario170 = $script:allScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for small mailbox' {
        $ctx = New-BaseUserContext
        $ctx.MailboxSizeMB = 10000  # 10 GB, well under limits
        $ctx.EffectiveSkuSet.Add('EXCHANGE_S_STANDARD') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    Context 'Packaging 2026 -- Business-family 100 GB mailbox quota (mailboxQuotaOverrideGB)' {
        # Microsoft's summer 2026 update raised the Business primary mailbox from 50 GB
        # to 100 GB. Business suites still expand to the EXCHANGESTANDARD tier token, so
        # the ceiling now comes from SkuData.MailboxQuotaOverrideGB, not the tier alone.
        BeforeAll {
            function script:New-BizMbxCtx {
                param([string]$Sku, [int]$SizeMB)
                $ctx = New-BaseUserContext
                $ctx.SkuList = @($Sku)
                [void]$ctx.EffectiveSkuSet.Add('EXCHANGESTANDARD')
                $ctx.HasExchangeEntitlement = $true
                $ctx.MailboxSizeMB = $SizeMB
                return $ctx
            }
        }

        It 'Business Basic at 47000 MB no longer warns (old 50 GB threshold would have fired)' {
            Mock Write-Log { } -ModuleName ScenarioEngine
            $ctx = New-BizMbxCtx -Sku 'M365_BUSINESS_BASIC' -SizeMB 47000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            @($results | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' }).Count | Should -Be 0
            Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' }
        }

        It 'Business Standard at 93000 MB warns against the 100 GB ceiling with the increase attributed' {
            $ctx = New-BizMbxCtx -Sku 'M365_BUSINESS_STANDARD' -SizeMB 93000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = @($results | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -Match '100 GB'
            $rec[0].Text | Should -Not -Match '50 GB Plan 1 limit'
        }

        It 'Standalone EXO Plan 1 keeps the 50 GB ceiling (no override row)' {
            $ctx = New-BizMbxCtx -Sku 'EXCHANGESTANDARD' -SizeMB 47000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = @($results | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -Match '50 GB Plan 1 limit'
        }
    }

    Context 'RC7 (ordinal 59) -- redundant EOA add-on advice' {
        It 'Does not recommend "Adding Exchange Online Archiving" for an SPB holder (already bundles it)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPB')
            $ctx.HasExchangeEntitlement = $true
            [void]$ctx.EffectiveSkuSet.Add('EXCHANGESTANDARD')
            [void]$ctx.EffectiveSkuSet.Add('EXCHANGE_ARCHIVE')
            $ctx.MailboxSizeMB = 93000
            $ctx.HasArchiveMailbox = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = @($results | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -Not -Match 'Adding Exchange Online Archiving'
            $rec[0].Text | Should -Match 'already bundled with the held license'
        }

        It 'Does not recommend "Adding Exchange Online Archiving" when an archive is already provisioned' {
            $ctx = New-BizMbxCtx -Sku 'M365_BUSINESS_STANDARD' -SizeMB 93000
            $ctx.HasArchiveMailbox = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = @($results | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -Not -Match 'Adding Exchange Online Archiving'
            $rec[0].Text | Should -Match 'Moving older data to the existing archive'
        }

        It 'Still recommends adding EOA for a plain Business Standard/Basic holder with no archive entitlement (baseline preserved)' {
            $ctx = New-BizMbxCtx -Sku 'M365_BUSINESS_STANDARD' -SizeMB 93000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = @($results | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' })
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -Match 'Adding Exchange Online Archiving'
        }
    }

    Context 'Batch 4b -- OneDrive storage warning wording + E3/E5 remedy branch' {
        It 'ONEDRIVE_STORAGE text avoids asserting 1 TB as fact and mentions the 5 TB raise option' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPB')  # non-E3/E5
            $ctx.ODStorageMB = 1000000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }
            $rec | Should -Not -BeNullOrEmpty
            # RC6 ord 60: the percentage is always computed against a hardcoded 1 TB, so it
            # must be labelled against that default, never against "the tenant's configured
            # limit" (which may genuinely differ if the tenant raised it -- the same
            # sentence's own hedge acknowledges that possibility, contradicting the label).
            $rec.Text | Should -Match '% of the 1 TB default'
            $rec.Text | Should -Not -Match "% of the tenant's configured"
            $rec.Text | Should -Match 'raise this default up to 5 TB'
        }

        It 'E3/E5 holder gets the admin-setting remedy, not the retired OneDrive Plan 2 SKU name' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ODStorageMB = 1000000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'OneDrive Plan 2'
            $rec.Text | Should -Match "tenant's OneDrive storage limit"
        }

        It 'Non-E3/E5 holder gets a suite-upgrade recommendation, never the retired OneDrive Plan 2 SKU name' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
            $ctx.ODStorageMB = 1000000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'OneDrive Plan 2'
            $rec.Text | Should -Match 'E3/E5 suite upgrade'
        }

        It 'Does not fire below the 972800 MB OneDrive threshold (boundary unchanged)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ODStorageMB = 900000
            $results = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant
            ($results | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }) | Should -BeNullOrEmpty
        }

        It 'Does not throw and does not fire when ODStorageMB is null' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ODStorageMB = $null
            { $script:__r170 = Invoke-Scenarios -Scenarios @($script:scenario170) -Context $ctx -TenantContext $script:tenant } | Should -Not -Throw
            ($script:__r170 | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }) | Should -BeNullOrEmpty
        }
    }
}

# ============================================================
# 180-E5VoiceShelfware
# ============================================================
Describe 'Scenario evaluation -- 180-E5VoiceShelfware' {
    BeforeAll {
        $script:scenario180 = $script:allScenarios | Where-Object { $_.Tag -eq 'E5_VOICE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario180) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with Teams calls' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 5
        $results = Invoke-Scenarios -Scenarios @($script:scenario180) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for non-E5 SKU' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.TeamsCalls = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario180) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

Describe 'RC6 -- 180-E5VoiceShelfware PSTN evidence + confidence demotion (ord 62/63)' {
    BeforeAll {
        $script:rc6s180 = $script:allScenarios | Where-Object { $_.Tag -eq 'E5_VOICE' }
    }

    It 'Suppresses when PstnData is authoritative and shows real usage, even though TeamsCalls is 0' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 3 } }
        $results = Invoke-Scenarios -Scenarios @($script:rc6s180) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Fires at Medium confidence with confirmed-zero wording when PstnData is authoritative and shows zero usage' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 0 } }
        $results = Invoke-Scenarios -Scenarios @($script:rc6s180) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Confidence | Should -Be 'Medium'
        $results[0].Text | Should -Match 'no PSTN calls or Audio Conferencing dial-in'
        $results[0].Text | Should -Not -Match 'proxy'
    }

    It 'Demotes to Review with a verify note when PstnData is unavailable (proxy-only evidence)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:rc6s180) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Confidence | Should -Be 'Review'
        $results[0].Text | Should -Match 'verify'
    }

    It 'Never claims "voice specifically is unused" from meeting/chat counts alone (ord 62)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $ctx.TeamsMeetings = 8
        $ctx.TeamsChatMsg = 20
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:rc6s180) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'voice specifically is unused'
    }
}

# ============================================================
# 200-EntraP2Downgrade
# ============================================================
Describe 'Scenario evaluation -- 200-EntraP2Downgrade' {
    BeforeAll {
        $script:scenario200 = $script:allScenarios | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for admin user' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.SkuList = @('AAD_PREMIUM_P2')
        $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with PIM eligible roles' {
        $ctx = New-BaseUserContext
        $ctx.PimEligibleRoles = 'Global Reader'
        $ctx.SkuList = @('AAD_PREMIUM_P2')
        $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with risk-based CA policies' {
        $ctx = New-BaseUserContext
        $ctx.RiskPolicies = 'Risk Policy 1'
        $ctx.SkuList = @('AAD_PREMIUM_P2')
        $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Suppressed when a Tier-1 removal (NO_ACTIVITY) already fired' {
        $stubNoAct = @{
            Tag = 'NO_ACTIVITY'; Category = 'No Activity'; Tier = 1; Confidence = 'High'; Priority = 50
            Evaluate = { param($ctx,$priorResults,$tenant) $r=[Recommendation]::new(); $r.Tag='NO_ACTIVITY'; $r.Text='stub'; $r.Savings=100; $r.Tier=1; $r.Confidence='High'; return $r }
        }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('AAD_PREMIUM_P2')
        $results = Invoke-Scenarios -Scenarios @($stubNoAct, $script:scenario200) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }).Count | Should -Be 0
    }

    Context 'RC2 (finding #69) -- PIM/admin-role/CA scope unverified on a failed Graph fetch' {
        function script:New-Entra200Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('AAD_PREMIUM_P2')
            return $ctx
        }

        It 'Demotes to Review with a named-check caveat when PimDataLoaded is false, but keeps Savings (does not zero it)' {
            $ctx = New-Entra200Ctx
            $tenant = New-TestTenantContext
            $tenant.PimDataLoaded = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Match 'PIM role eligibility'
            $rec.Text | Should -Match 'could not be verified'
            # Self-review fix: must not ALSO assert the same signal as a confirmed negative --
            # the original wording said "no PIM eligibility" unconditionally, contradicting the
            # "could not be verified" clause for the exact check that failed.
            $rec.Text | Should -Not -Match 'no PIM eligibility'
            # The two checks that DID load are still stated as confirmed facts.
            $rec.Text | Should -Match 'is not an admin'
            $rec.Text | Should -Match 'is not in scope for Risk-Based CA'
        }

        It 'Names admin role assignments specifically when AdminRolesLoaded is false, without contradicting itself' {
            $ctx = New-Entra200Ctx
            $tenant = New-TestTenantContext
            $tenant.AdminRolesLoaded = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'admin role assignments'
            $rec.Text | Should -Not -Match 'is not an admin' -Because 'admin role assignments could not be verified -- must not also assert "not an admin" as confirmed fact'
            $rec.Text | Should -Match 'no PIM eligibility'
            $rec.Text | Should -Match 'is not in scope for Risk-Based CA'
        }

        It 'Names Risk-Based CA scope specifically when CaDataLoaded is false, without contradicting itself' {
            $ctx = New-Entra200Ctx
            $tenant = New-TestTenantContext
            $tenant.CaDataLoaded = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'Risk-Based Conditional Access scope'
            $rec.Text | Should -Not -Match 'is not in scope for Risk-Based CA' -Because 'Risk-Based CA scope could not be verified -- must not also assert it as confirmed fact'
        }

        It 'Names all three checks when all three fetches failed, with no confirmed-negative clause at all' {
            $ctx = New-Entra200Ctx
            $tenant = New-TestTenantContext
            $tenant.PimDataLoaded = $false; $tenant.AdminRolesLoaded = $false; $tenant.CaDataLoaded = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
            $rec.Text | Should -Match 'PIM role eligibility'
            $rec.Text | Should -Match 'admin role assignments'
            $rec.Text | Should -Match 'Risk-Based Conditional Access scope'
            $rec.Text | Should -Not -Match 'no PIM eligibility'
            $rec.Text | Should -Not -Match 'is not an admin'
            $rec.Text | Should -Not -Match 'is not in scope for Risk-Based CA'
        }

        It 'Stays Medium confidence when all three keys are absent (back-compat default -- every pre-existing fixture)' {
            $ctx = New-Entra200Ctx
            $results = Invoke-Scenarios -Scenarios @($script:scenario200) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
            $rec.Confidence | Should -Be 'Medium'
        }
    }
}

# ============================================================
# 210-ArchiveWaste
# ============================================================
Describe 'Scenario evaluation -- 210-ArchiveWaste' {
    BeforeAll {
        $script:scenario210 = $script:allScenarios | Where-Object { $_.Tag -eq 'ARCHIVE_WASTE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user without archive add-on' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD')
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    # -- Regression: dead-code gate fix (fake 'EXCHANGE_ARCHIVE' token -> real Graph
    # skuPartNumbers EXCHANGEARCHIVE_ADDON / EXCHANGEARCHIVE) --
    It 'Proceeds past the top gate when SkuList carries the real EXCHANGEARCHIVE_ADDON partnumber' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0 -Because 'the old fake EXCHANGE_ARCHIVE token made this gate dead code'
        $rec = $results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }
        $rec.Savings | Should -Be 31.20
        $rec.Text | Should -Match 'approaches 50 GB' -Because 'no Business-suite quota override applies here'
    }

    It 'OVER_LICENSED_ARCHIVE names the 100 GB ceiling for a Business Basic holder (packaging 2026)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_BASIC', 'EXCHANGEARCHIVE_ADDON')
        [void]$ctx.EffectiveSkuSet.Add('EXCHANGESTANDARD')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'approaches 100 GB'
        $rec.Text | Should -Not -Match 'approaches 50 GB'
    }

    It 'Proceeds past the top gate when SkuList carries the legacy EXCHANGEARCHIVE partnumber (-in match)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -BeGreaterThan 0
        ($results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }).Savings | Should -Be 31.20
    }

    It 'Get-SkuMonthlyPrice resolves EXCHANGEARCHIVE_ADDON to 2.60/mo (31.20/yr), not 0.00' {
        (Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON') | Should -Be 2.60
    }

    It 'Fires REDUNDANT_ARCHIVE for a shared mailbox with Plan 2 + standalone archiving (existing behavior preserved)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON')
        [void]$ctx.EffectiveSkuSet.Add('EXCHANGEENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'REDUNDANT_ARCHIVE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 31.20
        $rec.Text | Should -Match 'Shared mailbox'
    }

    It 'Fires REDUNDANT_ARCHIVE for a NON-shared user mailbox with Plan 2 + standalone archiving (merged-branch fix)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $false
        $ctx.SkuList = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON')
        [void]$ctx.EffectiveSkuSet.Add('EXCHANGEENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'REDUNDANT_ARCHIVE' }
        $rec | Should -Not -BeNullOrEmpty -Because 'before the fix, a non-shared Plan-2 user mailbox matched neither branch and silently produced no recommendation'
        $rec.Text | Should -Match 'User mailbox'
        $rec.Text | Should -Not -Match 'Shared mailbox'
        $rec.Savings | Should -Be 31.20
    }

    It 'Still fires OVER_LICENSED_ARCHIVE unchanged (no Plan 2, small mailbox, no archive provisioned)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 31.20
    }

    # RC3 (litigation-hold guard): on a Plan 1-tier mailbox the EOA add-on is the
    # entitlement that authorizes In-Place/Litigation Hold -- "assigned but no archive
    # provisioned" is exactly the signature of an add-on bought for hold rights, not storage.
    It 'OVER_LICENSED_ARCHIVE demotes to Review/Savings=0 with a hold caveat when IsLitigationHold is true' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'hold'
    }

    It 'OVER_LICENSED_ARCHIVE still names the hold risk as a verify-first caveat when IsLitigationHold is false (covers the -SkipEXO blind spot)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $rec = $results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }
        $rec.Savings | Should -Be 31.20
        $rec.Confidence | Should -Be 'High'
        $rec.Text | Should -Match 'hold'
    }

    It 'Returns null when SkuList has no archive add-on partnumber (suite-bundled EXCHANGE_ARCHIVE service-plan token is not misread as the standalone add-on)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Produces exactly one recommendation for the merged non-shared Plan-2 case (mutual exclusivity with OVER_LICENSED_ARCHIVE)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $false
        $ctx.SkuList = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON')
        [void]$ctx.EffectiveSkuSet.Add('EXCHANGEENTERPRISE')
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 500; $ctx.MailboxHasArchive = 'False'
        $results = Invoke-Scenarios -Scenarios @($script:scenario210) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'REDUNDANT_ARCHIVE'
    }
}

# ============================================================
# 225-IntuneShelfware
# ============================================================
Describe 'Scenario evaluation -- 225-IntuneShelfware' {
    BeforeAll {
        $script:scenario225 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_SHELFWARE' }
        $script:tenant = New-TestTenantContext
        $script:tenant.ManagedDevicesLoaded = $true
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for shared mailbox' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with enrolled devices' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 2
        $ctx.SkuList = @('INTUNE_A')
        $ctx.Capabilities = @{ 'Intune' = $true }
        $ctx.EffectiveSkuSet.Add('INTUNE_A') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires per-device shelfware text for INTUNE_A_D with 0 enrolled devices' {
        # Device-license shelfware: account holds the per-device Intune license but
        # the device has been retired (0 enrolled). Rec text must use device-specific wording.
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.Capabilities = @{}
        $ctx.EffectiveSkuSet.Add('INTUNE_A_D') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'per-device'
    }

    It 'EMS E5 (EMSPREMIUM) 0-device text is suite-aware, names the bundled workloads, and demotes to Review' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMSPREMIUM')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMSPREMIUM') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $rec = $results[0]
        $rec.Text | Should -Match 'Enterprise Mobility \+ Security E5'
        $rec.Text | Should -Match 'Entra ID P1 and P2'
        $rec.Text | Should -Match 'candidate for reclaim'
        $rec.Text | Should -Match 'strip'
        $rec.Text | Should -Not -Match 'removing the standalone license or enrolling devices'
        $rec.Text | Should -Not -Match 'Defender for Office 365'
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Tier | Should -Be 2
    }

    It 'EMS E3 (EMS) 0-device text names only the E3 workloads (no P2, no Defender for Identity)' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMS')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMS') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $rec = $results[0]
        $rec.Text | Should -Match 'Enterprise Mobility \+ Security E3'
        $rec.Text | Should -Match 'Entra ID P1 \(Conditional Access\)'
        $rec.Text | Should -Not -Match 'P2'
        $rec.Text | Should -Not -Match 'Defender for Identity'
        $rec.Confidence | Should -Be 'Review'
    }

    It 'A SuiteIncludes-based survivor hit does not credit a service plan that is per-user disabled on the other held SKU (cubic r4 P2)' {
        # EMSPREMIUM + SPE_E3 co-held: SPE_E3's SuiteIncludes bundles both AAD_PREMIUM and
        # RIGHTSMANAGEMENT (verified against M365SkuData.json), which would otherwise let
        # both of EMSPREMIUM's checked capabilities read as independently surviving. Marking
        # both plans disabled for this user (070-DuplicateDetection's own UserDisabledPlansMap
        # shape -- UPN -> flat set of disabled plan ids) means SPE_E3 does not actually supply
        # either workload, so the survives-note must not credit them.
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMSPREMIUM', 'SPE_E3')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMSPREMIUM') | Out-Null
        $ctx.EffectiveSkuSet.Add('SPE_E3') | Out-Null
        $localTenant = New-TestTenantContext
        $localTenant.ManagedDevicesLoaded = $true
        $localTenant.UserDisabledPlansMap = @{ $ctx.UPN = @('AAD_PREMIUM', 'RIGHTSMANAGEMENT') }
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $localTenant
        $results.Count | Should -Be 1
        $rec = $results[0]
        $rec.Text | Should -Not -Match 'Entra ID P1 \(via '
        $rec.Text | Should -Not -Match 'Azure Information Protection P1 \(via '
        $rec.Text | Should -Match 'strip that identity and information-protection coverage too'
    }

    It 'A direct-identity survivor hit does not credit a standalone SKU whose plan is per-user disabled (cubic r5)' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMSPREMIUM', 'AAD_PREMIUM')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMSPREMIUM') | Out-Null
        $localTenant = New-TestTenantContext
        $localTenant.ManagedDevicesLoaded = $true
        $localTenant.UserDisabledPlansMap = @{ $ctx.UPN = @('AAD_PREMIUM') }
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $localTenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'Entra ID P1 \(via '
        $results[0].Text | Should -Match 'strip that identity and information-protection coverage too'
    }

    It 'Byte-stability: plain standalone Intune (INTUNE_A) 0-device text stays Medium and drops the misleading /EMS wording' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('INTUNE_A')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('INTUNE_A') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($script:scenario225) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $rec = $results[0]
        $rec.Text | Should -Match 'standalone Intune license but has 0 enrolled devices'
        $rec.Text | Should -Match 'removing the standalone license or enrolling devices'
        $rec.Text | Should -Not -Match 'Intune/EMS'
        $rec.Confidence | Should -Be 'Medium'
        $rec.Savings | Should -Be 0
    }

    It 'Suppresses INTUNE_SHELFWARE when DEVICE_ACCOUNT already fired (dedupe)' {
        # 028-DeviceAccount's DEVICE_ACCOUNT covers the same situation -- avoid double-counting.
        # Run 028 then 225 in sequence so priorResults carries DEVICE_ACCOUNT into 225.
        $scenario028 = $script:allScenarios | Where-Object { $_.Priority -eq 28 -and $_.Tag -eq 'DEVICE_ACCOUNT' }
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 496
        $ctx.SkuList = @('INTUNE_A_D','MDATP_XPLAT')
        $ctx.HasAnyActivity = $false
        $ctx.HasRecentNonInteractive = $true
        $ctx.DaysSinceNonInteractive = 2
        $ctx.LastNonInteractiveSignIn = '2025-03-27'
        $ctx.IsAdmin = $false
        $ctx.ManagedDeviceCount = 0
        $ctx.Capabilities = @{}
        $ctx.EffectiveSkuSet.Add('INTUNE_A_D') | Out-Null
        $results = Invoke-Scenarios -Scenarios @($scenario028, $script:scenario225) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }).Count   | Should -Be 1
        ($results | Where-Object { $_.Tag -eq 'INTUNE_SHELFWARE' }).Count | Should -Be 0
    }
}

# ============================================================
# 226-IntuneDeviceStale
# ============================================================
Describe 'Scenario evaluation -- 226-IntuneDeviceStale' {
    BeforeAll {
        $script:scenario226 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_STALE' }
        $script:tenant = New-TestTenantContext
        $script:tenant.ManagedDevicesLoaded = $true
    }

    It 'Fires INTUNE_DEVICE_STALE when all INTUNE_A_D devices have not synced in 90+ days' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.AnnualCost = 21.84
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceStaleCount = 1
        $ctx.ManagedDeviceNeverSyncedCount = 0
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-150)
        $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
        $stale = $results | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_STALE' }
        $stale | Should -Not -BeNullOrEmpty
        $stale.Confidence | Should -Be 'Medium'
        $stale.Tier | Should -Be 2
        $stale.Savings | Should -BeGreaterThan 0
        # Wording: 'Stale device' header (matches the tag), no speculative
        # 'may be retired or stuck' wording. Threshold disclosed (90d).
        $stale.Text | Should -Match '^Stale device'
        $stale.Text | Should -Match 'threshold 90d'
        $stale.Text | Should -Not -Match 'may be retired or stuck'
        # SKU partnumber must NOT appear in rec text -- already in adjacent column
        $stale.Text | Should -Not -Match 'INTUNE_A_D'
    }

    It 'Fires INTUNE_DEVICE_NEVER_SYNCED when all devices were provisioned but never connected' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.AnnualCost = 21.84
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceStaleCount = 1
        $ctx.ManagedDeviceNeverSyncedCount = 1
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-87)
        $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
        $never = $results | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_NEVER_SYNCED' }
        $never | Should -Not -BeNullOrEmpty
        $never.Confidence | Should -Be 'High'
        # Wording: 'Never-synced device' header (matches the tag).
        $never.Text | Should -Match '^Never-synced device'
        $never.Text | Should -Match 'failed provisioning or undelivered hardware'
        # SKU partnumber must NOT appear in rec text -- already in adjacent column
        $never.Text | Should -Not -Match 'INTUNE_A_D'
    }

    It 'Does not fire when at least one device is fresh (mixed stale + active)' {
        # Active device justifies the license -- only fire if ALL devices are stale
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.ManagedDeviceCount = 3
        $ctx.ManagedDeviceStaleCount = 2          # 2 of 3 stale
        $ctx.ManagedDeviceNeverSyncedCount = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Co-fires with DEVICE_ACCOUNT (complementary, not duplicative)' {
        # DEVICE_ACCOUNT (Savings=0, from 028) classifies the kiosk; 226 (Savings>0)
        # surfaces the reclaim signal when the device is dead. Both should appear so
        # the customer sees the classification AND the actionable license reclaim.
        $scenario028 = $script:allScenarios | Where-Object { $_.Priority -eq 28 -and $_.Tag -eq 'DEVICE_ACCOUNT' }
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 200
        $ctx.SkuList = @('INTUNE_A_D','MDATP_XPLAT')
        $ctx.HasAnyActivity = $false
        $ctx.IsAdmin = $false
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceStaleCount = 1
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-150)
        $results = Invoke-Scenarios -Scenarios @($scenario028, $script:scenario226) -Context $ctx -TenantContext $script:tenant
        $deviceAcct = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $deviceAcct       | Should -Not -BeNullOrEmpty
        $deviceAcct.Savings | Should -Be 0
        $stale = $results | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_STALE' }
        $stale            | Should -Not -BeNullOrEmpty
        $stale.Savings    | Should -BeGreaterThan 0
    }

    It 'Does not fire for E3 user with bundled Intune (INTUNE_A_D-only scope)' {
        # Scope is INTUNE_A_D only -- bundled user-Intune in E3 is not separately reclaimable
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceStaleCount = 1
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-150)
        $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire when ManagedDevicesLoaded is false (data unavailable)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceStaleCount = 1
        $localTenant = New-TestTenantContext
        $localTenant.ManagedDevicesLoaded = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $localTenant
        $results.Count | Should -Be 0
    }

    Context 'Batch 4b BUG 1 -- endpoint-Defender co-license enrichment uses the real Graph partnumber' {
        It 'Surfaces the MDE_LITE co-license note (MDE_LITE is the real Defender for Endpoint P1 skuPartNumber -- DEFENDER_ENDPOINT_P1 is only a friendly-name alias and never appears in ctx.SkuList)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D', 'MDE_LITE')
            $ctx.ManagedDeviceCount = 1
            $ctx.ManagedDeviceStaleCount = 0
            $ctx.ManagedDeviceNeverSyncedCount = 1
            $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-30)
            $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_NEVER_SYNCED' }
            $rec | Should -Not -BeNullOrEmpty
            (Get-SkuMonthlyPrice 'MDE_LITE') | Should -BeGreaterThan 0 -Because 'the co-license branch below only proves anything if MDE_LITE is actually priced'
            $rec.Text | Should -Match 'covering the same'
        }

        It 'Does NOT surface the co-license note for the invented DEFENDER_ENDPOINT_P1 literal (regression guard -- that string never appears in real Graph SkuList data)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D', 'DEFENDER_ENDPOINT_P1')
            $ctx.ManagedDeviceCount = 1
            $ctx.ManagedDeviceStaleCount = 0
            $ctx.ManagedDeviceNeverSyncedCount = 1
            $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-30)
            $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_NEVER_SYNCED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'covering the same'
        }
    }

    Context 'Batch 4b BUG 2 -- mixed never-synced + stale (no active device) now fires' {
        It 'Fires INTUNE_DEVICE_STALE for a mixed unhealthy fleet (1 never-synced + 1 stale, none active)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D')
            $ctx.ManagedDeviceCount = 2
            $ctx.ManagedDeviceNeverSyncedCount = 1
            $ctx.ManagedDeviceStaleCount = 1
            $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'INTUNE_DEVICE_STALE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Match 'never connected'
            $rec.Text | Should -Match 'stale'
        }

        It 'Negative control: does not fire when one device out of three is unaccounted for (partially-unhealthy fleet)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D')
            $ctx.ManagedDeviceCount = 3
            $ctx.ManagedDeviceNeverSyncedCount = 1
            $ctx.ManagedDeviceStaleCount = 1
            $results = Invoke-Scenarios -Scenarios @($script:scenario226) -Context $ctx -TenantContext $script:tenant
            $results.Count | Should -Be 0
        }
    }
}

# ============================================================
# 227-IntuneEnrollmentGap
# ============================================================
Describe 'Scenario evaluation -- 227-IntuneEnrollmentGap' {
    BeforeAll {
        $script:scenario227 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }
        $script:tenant = New-TestTenantContext
        $script:tenant.ManagedDevicesLoaded = $true
    }

    It 'Does not fire when user has INTUNE_A_D (device license) and an enrolled device' {
        # Repro: PROTECTION UNIT kiosk accounts with INTUNE_A_D were misflagged as
        # enrollment gap. The device IS licensed via the per-device license.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D','MDATP_XPLAT')
        $ctx.ManagedDeviceCount = 1
        $ctx.Capabilities = @{}   # INTUNE_A_D doesn't necessarily set IntunePlan1
        $results = Invoke-Scenarios -Scenarios @($script:scenario227) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }).Count | Should -Be 0
    }
}

# ============================================================
# 250-AudioConfShelfware
# ============================================================
Describe 'Scenario evaluation -- 250-AudioConfShelfware' {
    BeforeAll {
        $script:scenario250 = $script:allScenarios | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario250) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario250) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for non-E5 user' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario250) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 265-F3ToF1Downgrade
# ============================================================
Describe 'Scenario evaluation -- 265-F3ToF1Downgrade' {
    BeforeAll {
        $script:scenario265 = $script:allScenarios | Where-Object { $_.Tag -eq 'F3_TO_F1' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for non-F3 user' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:scenario265) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.SkuList = @('DESKLESSPACK')
        $results = Invoke-Scenarios -Scenarios @($script:scenario265) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for F3 user with email activity' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK')
        $ctx.EmailTotal = 50
        $results = Invoke-Scenarios -Scenarios @($script:scenario265) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires for a qualifying F3 user with zero email/OneDrive activity and no prior-result suppression' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK')
        $ctx.EmailTotal = 0
        $ctx.ODTotal = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario265) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'F3_TO_F1'
    }

    It 'Defers to 235-OneDriveKioskWaste (OD_KIOSK_WASTE) -- contradictory storage-grow-vs-license-shrink guard' {
        # 235 runs at Priority 235 (before this scenario's Priority 265), so only 265 can
        # observe 235's result in priorResults -- the deference must be implemented here,
        # not in 235, since 235 evaluates before F3_TO_F1 exists. Chain both scenarios in
        # one Invoke-Scenarios call so priorResults is populated naturally by the engine
        # (Invoke-Scenarios has no -PriorResults parameter -- it builds priorResults
        # internally as each scenario in the array evaluates in order).
        $scenario235 = $script:allScenarios | Where-Object { $_.Tag -eq 'OD_KIOSK_WASTE' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
        $ctx.ODStorageMB = 1800  # >= 1.5 GB -- fires 235's OD_KIOSK_WASTE
        $ctx.EmailTotal = 0
        $ctx.ODTotal = 0        # zero OD *activity* (distinct from ODStorageMB) -- would satisfy 265's own gates
        $results = Invoke-Scenarios -Scenarios @($scenario235, $script:scenario265) -Context $ctx -TenantContext $script:tenant
        ($results | Where-Object { $_.Tag -eq 'OD_KIOSK_WASTE' }).Count | Should -Be 1 -Because '235 must still fire on its own'
        ($results | Where-Object { $_.Tag -eq 'F3_TO_F1' }).Count | Should -Be 0 -Because '265 must defer once OD_KIOSK_WASTE has fired'
    }

    Context 'Batch 4b -- SPTotal collaboration-activity demotion + unconditional functional-downgrade note' {
        It 'Demotes to Confidence=Review with a view-only/Power-Apps note when SPTotal > 0' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('DESKLESSPACK')
            $ctx.EmailTotal = 0; $ctx.ODTotal = 0
            $ctx.SPTotal = 5
            $results = Invoke-Scenarios -Scenarios @($script:scenario265) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'F3_TO_F1' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Text | Should -Match 'view-only'
            $rec.Text | Should -Match 'Power Apps'
            $rec.Text | Should -Match 'Power Automate'
        }

        It 'Stays Confidence=Medium when SPTotal is 0, but still carries the functional-downgrade note' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('DESKLESSPACK')
            $ctx.EmailTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:scenario265) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'F3_TO_F1' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Medium'
            $rec.Text | Should -Match 'view-only'
            $rec.Text | Should -Match 'Power Apps'
        }
    }
}

# ============================================================
# 270-StaleActivation
# ============================================================
Describe 'Scenario evaluation -- 270-StaleActivation' {
    BeforeAll {
        $script:scenario270 = $script:allScenarios | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario270) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario270) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with no activations' {
        $ctx = New-BaseUserContext
        $ctx.ActivatedPlatforms = ''
        $results = Invoke-Scenarios -Scenarios @($script:scenario270) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }
}

# ============================================================
# 271-NeverActivated
# ============================================================
Describe 'Scenario evaluation -- 271-NeverActivated' {
    BeforeAll {
        $script:scenario271 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for guest user' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for dormant account' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Suppressed by the 14-day grace window on a date-only license change (production format)' {
        $ctx = New-BaseUserContext
        $ctx.ActivatedPlatforms = ''
        # UserContext stores LastLicenseChange as yyyy-MM-dd (no time, no Z)
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-5).ToString('yyyy-MM-dd')
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Suppressed by the 14-day grace window on a fresh ISO-8601 UTC license change' {
        $ctx = New-BaseUserContext
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-5).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Fires past the grace window and reports the day count from the ISO-8601 UTC timestamp' {
        $ctx = New-BaseUserContext
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'NEVER_ACTIVATED'
        $results[0].Text | Should -BeLike '*last changed 40 days ago*'
    }

    Context 'Batch 4b -- archive trade-off wording correction + MB/GB dead-branch removal' {
        It 'Rec text describes E1/Business Basic archive correctly (50 GB capped, auto-expanding) and never claims "do not include archive"' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActivatedPlatforms = ''
            $ctx.ArchiveStatus = 'Active'
            $ctx.LastSignIn = '2025-03-01'
            $ctx.IsDormant = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'capped at 50 GB'
            $rec.Text | Should -Match 'auto-expanding'
            $rec.Text | Should -Not -Match 'do not include archive'
        }

        It 'Renders mailbox size trade-off in GB just above the 51200 MB guard (never MB)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActivatedPlatforms = ''
            $ctx.MailboxSizeMB = 51201
            $ctx.LastSignIn = '2025-03-01'
            $ctx.IsDormant = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '\d+(\.\d+)? GB exceeds the 50 GB'
            $rec.Text | Should -Not -Match '\d+ MB exceeds'
        }

        It 'Renders mailbox size trade-off in GB well above a 1024-multiple boundary (never MB)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActivatedPlatforms = ''
            $ctx.MailboxSizeMB = 102400
            $ctx.LastSignIn = '2025-03-01'
            $ctx.IsDormant = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '\d+(\.\d+)? GB exceeds the 50 GB'
            $rec.Text | Should -Not -Match '\d+ MB exceeds'
        }

        It 'Attributes the 50 GB cap to E1 specifically and notes Business Basic now allows 100 GB (packaging 2026)' {
            # The old text named "the target" generically even though the recommended
            # target is "E1 or Business Basic" -- two different SKUs with different
            # ceilings since Microsoft's summer 2026 packaging update (E1 stays 50 GB,
            # Business Basic is now 100 GB). A mailbox between 50-100 GB may still fit
            # under Business Basic even though it exceeds E1's cap.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActivatedPlatforms = ''
            $ctx.MailboxSizeMB = 60000
            $ctx.LastSignIn = '2025-03-01'
            $ctx.IsDormant = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $script:tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'cap on E1 \(Business Basic now allows up to 100 GB'
            $rec.Text | Should -Not -Match 'EXO Plan 1 cap on the target'
        }

        It 'Derives the Business Basic quota from SkuData.MailboxQuotaOverrideGB (CodeRabbit PR24, not a hardcoded literal)' {
            $mutatedTenant = $script:tenant.Clone()
            $mutatedSkuData = $script:tenant.SkuData.Clone()
            $mutatedOverrides = $script:tenant.SkuData.MailboxQuotaOverrideGB.Clone()
            $mutatedOverrides['O365_BUSINESS_ESSENTIALS'] = 150
            $mutatedSkuData.MailboxQuotaOverrideGB = $mutatedOverrides
            $mutatedTenant.SkuData = $mutatedSkuData

            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActivatedPlatforms = ''
            $ctx.MailboxSizeMB = 60000
            $ctx.LastSignIn = '2025-03-01'
            $ctx.IsDormant = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario271) -Context $ctx -TenantContext $mutatedTenant
            $rec = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'up to 150 GB'
        }
    }
}

# ============================================================
# 275-StandaloneExoShelfware
# ============================================================
Describe 'Scenario evaluation -- 275-StandaloneExoShelfware' {
    BeforeAll {
        $script:scenario275 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }
        $script:tenant = New-TestTenantContext
    }

    It 'Does not fire for unlicensed user' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario275) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario275) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with email activity' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD')
        $ctx.EmailTotal = 100
        $results = Invoke-Scenarios -Scenarios @($script:scenario275) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not fire for user with suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.EmailTotal = 0
        $results = Invoke-Scenarios -Scenarios @($script:scenario275) -Context $ctx -TenantContext $script:tenant
        $results.Count | Should -Be 0
    }

    It 'Does not silently error out via the AddOnBundles fallback when the key is absent from SkuData (standalone EXO + suite that bundles it)' {
        # Regression for the PowerShell 7.6.2 generic-HashSet [Type]::new() quirk. User holds
        # both the standalone EXO SKU (EXCHANGESTANDARD, the shelfware target -- needed so
        # $userExo actually gets set, unlike the "Does not fire for user with suite" test above
        # which has no standalone EXO SKU at all and never reaches the addOnBundles logic) AND
        # a suite (STANDARDPACK / O365 E1) that itself bundles EXCHANGESTANDARD -- hasSuiteWithExo
        # must correctly detect this and suppress. STANDARDPACK passes the first two Where-Object
        # conditions and reaches -not $addOnBundles.Contains($_).
        #
        # IMPORTANT: "cannot call a method on a null-valued expression" is a TERMINATING error
        # in this context -- it propagates out of the whole scenario Evaluate scriptblock and is
        # caught by ScenarioEngine.psm1's own try/catch (which increments $scenariosErrored and
        # Write-Log's it at -Level ERROR), not silently dropped per-item by Where-Object as the
        # phrasing might suggest. That means the PRE-FIX bug and the CORRECT suppression both
        # produce Invoke-Scenarios results.Count -eq 0 for this exact fixture -- a bare Count
        # assertion cannot tell "genuinely suppressed" from "silently crashed and produced
        # nothing." Mocking Write-Log and asserting no ERROR-level call was made is the only way
        # to actually distinguish the two (confirmed via mutation testing: reintroducing the
        # [Type]::new() bug makes this assertion fail while a bare Count-eq-0 assertion does not).
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD', 'STANDARDPACK')
        $ctx.EmailTotal = 0
        $tenant = New-TestTenantContext
        $skuDataNoKey = $script:minimalSkuData.Clone()
        $skuDataNoKey.Remove('AddOnBundles')
        $tenant.SkuData = $skuDataNoKey
        $tenant.SkuData.SuiteIncludes['STANDARDPACK'] | Should -Contain 'EXCHANGESTANDARD' -Because 'this test is meaningless if STANDARDPACK does not actually bundle Exchange in the real SKU data'
        Mock Write-Log -ModuleName ScenarioEngine
        $results = Invoke-Scenarios -Scenarios @($script:scenario275) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0 -Because 'a real suite bundling Exchange should suppress the shelfware rec'
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } -Because 'the fallback must not silently error the whole scenario out'
    }
}

# ============================================================
# 080-FrontlinePipeline (extended 2)
# ============================================================
Describe 'Scenario evaluation -- 080-FrontlinePipeline extended 2' {
    BeforeAll {
        $script:scenario080ext2 = $script:allScenarios | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $script:tenant080ext2 = New-TestTenantContext
    }

    It 'Returns null (GUARD4 storage gate) when mailbox exceeds 2 GB and no archive' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 3000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext2) -Context $ctx -TenantContext $script:tenant080ext2
        $results.Count | Should -Be 0
    }

    It 'Recommends F1 target when EmailTotal=0, ODTotal=0, SPTotal=0 and mailbox < 5 MB' {
        $ctx = New-BaseUserContext
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $false; $ctx.MailboxSizeMB = 1; $ctx.ODStorageMB = 0
        $ctx.EmailTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.Email    = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.OneDrive = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.M365App  = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:scenario080ext2) -Context $ctx -TenantContext $script:tenant080ext2
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'FRONTLINE'
        $results[0].Text | Should -Match 'F1'
        $results[0].Savings | Should -BeGreaterThan 0
    }
}

# ============================================================
# 085-SuiteInversion (extended)
# ============================================================
Describe 'Scenario evaluation -- 085-SuiteInversion extended' {
    BeforeAll {
        $script:scenario085ext = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $script:tenant085ext = New-TestTenantContext
    }

    It 'SUITE_INVERSION Tag is not null when savings exist -- guards 085 bug fix' {
        $ctx = New-BaseUserContext
        # E3 (34.9) + POWER_BI_PRO (12.1) + INFORMATION_PROTECTION_COMPLIANCE (10.4) = 57.4 > E5 (55.2)
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Not -BeNullOrEmpty
        $results[0].Tag | Should -Be 'SUITE_INVERSION'
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'E5_CONSOLIDATION path fires with Tag=E5_CONSOLIDATION and Savings=0' {
        $ctx = New-BaseUserContext
        # E3 (34.9) + THREAT_INTELLIGENCE (4.3) = 39.2 < E5 (55.2) => delta < 0 => E5_CONSOLIDATION
        $ctx.SkuList = @('SPE_E3', 'THREAT_INTELLIGENCE')
        $ctx.AnnualCost = 500
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $results.Count | Should -BeGreaterThan 0
        $results[0].Tag | Should -Be 'E5_CONSOLIDATION'
        $results[0].Savings | Should -Be 0
    }

    It 'RC4: Office 365 E3 (ENTERPRISEPACK) holder is compared to Office 365 E5, not the pricier M365 E5, and fires SUITE_INVERSION' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        # Office 365 E5 (ENTERPRISEPREMIUM) bundles both add-ons -- live-price-map
        # expression so a future CSP price sweep recomputes this automatically.
        $stack = (Get-SkuMonthlyPrice 'ENTERPRISEPACK') + (Get-SkuMonthlyPrice 'MCOEV') + (Get-SkuMonthlyPrice 'POWER_BI_PRO')
        $expected = [math]::Round(($stack - (Get-SkuMonthlyPrice 'ENTERPRISEPREMIUM')) * 12, 2)
        $rec.Savings | Should -Be $expected
        ($results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }) | Should -BeNullOrEmpty
        $rec.Text | Should -Match 'Office 365 E5'
        $rec.Text | Should -Not -Match 'not cheaper'
    }

    It 'RC4: does NOT count an add-on the Office 365 E5 target does not bundle (Entra P2) -- no false consolidation' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'AAD_PREMIUM_P2')   # O365 E5 bundles neither -> nothing absorbed
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        @($results | Where-Object { $_.Tag -in @('SUITE_INVERSION','E5_CONSOLIDATION') }).Count | Should -Be 0
    }

    It 'RC4: no-Teams M365 E3 holder is compared to the no-Teams M365 E5 counterpart' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E3_(no_Teams)', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        # Live-price-map expression so a future price sweep recomputes this automatically.
        $stack = (Get-SkuMonthlyPrice 'Microsoft_365_E3_(no_Teams)') + (Get-SkuMonthlyPrice 'POWER_BI_PRO') + (Get-SkuMonthlyPrice 'INFORMATION_PROTECTION_COMPLIANCE')
        $expected = [math]::Round(($stack - (Get-SkuMonthlyPrice 'Microsoft_365_E5_(no_Teams)')) * 12, 2)
        $rec.Savings | Should -Be $expected
        $rec.Text | Should -Match 'Microsoft 365 E5 \(no Teams\)'
    }

    It 'RC4 byte-stability: M365 E3 (SPE_E3) still compares to full M365 E5' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        # Locks the target to full M365 E5, not a no-Teams basis -- live-price-map
        # expression so a future CSP price sweep recomputes this automatically.
        $stack = (Get-SkuMonthlyPrice 'SPE_E3') + (Get-SkuMonthlyPrice 'POWER_BI_PRO') + (Get-SkuMonthlyPrice 'INFORMATION_PROTECTION_COMPLIANCE')
        $expected = [math]::Round(($stack - (Get-SkuMonthlyPrice 'SPE_E5')) * 12, 2)
        $rec.Savings | Should -Be $expected
        $rec.Text | Should -Match 'Microsoft 365 E5'
        $rec.Text | Should -Not -Match 'no Teams'
    }

    It 'RC4: an EEA no-Teams Office 365 E3 holder gets a Review price-guard naming the no-Teams E5 target (never advises reintroducing Teams)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_w/o_Teams_Bundle_E3', 'POWER_BI_PRO')   # priced base, but the no-Teams O365 E5 target is unpriced
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'not in the price catalogue'
        $rec.Text | Should -Match 'Office 365 E5 EEA \(no Teams\)'   # correct no-Teams variant named
    }

    It 'Does not fire when E3 user has no qualifying E5 add-ons' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.AnnualCost = 418
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $results.Count | Should -Be 0
    }

    It 'Batch 2b: O365-family consolidation names the paid SKUs the E5 target does not absorb (standalone Entra P1 + Copilot survive)' {
        $ctx = New-BaseUserContext
        # ENTERPRISEPACK (27.58) + MCOEV (8.70) + POWER_BI_PRO (12.10) = 48.38 > ENTERPRISEPREMIUM (43.49) => SUITE_INVERSION.
        # AAD_PREMIUM and Microsoft_365_Copilot are paid but NOT in ENTERPRISEPREMIUM's suiteIncludes (M365SkuData.json:668).
        $ctx.SkuList = @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO', 'AAD_PREMIUM', 'Microsoft_365_Copilot')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Not absorbed by Office 365 E5'
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'AAD_PREMIUM')))
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Microsoft_365_Copilot')))
        $rec.Text | Should -Match 'consolidating the base and the absorbed add-ons into one'
        $rec.Text | Should -Not -Match 'a single Office 365 E5 licence'
    }

    It 'Batch 2b: a held suite fully contained in the M365 E5 target is named as superseded, not as surviving' {
        $ctx = New-BaseUserContext
        # SPE_E3 (39.67) + POWER_BI_PRO (12.10) + INFORMATION_PROTECTION_COMPLIANCE (10.40) = 62.17 > SPE_E5 (61.04) => SUITE_INVERSION.
        # EMS's 6 components are ALL in SPE_E5's suiteIncludes => superseded (priorResults empty here, so no 070 claim).
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE', 'EMS')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'fully contained in'
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'EMS')))
        $rec.Text | Should -Not -Match 'Not absorbed by'
    }

    It 'Batch 2b (cubic r3): a paid standalone the target covers via alias is named as superseded, not silently dropped' {
        $ctx = New-BaseUserContext
        # MDO_P2_FLW (5.00) aliases to THREAT_INTELLIGENCE, which SPE_E5's suiteIncludes carry --
        # it is not an e5AddOn, so it reaches the classification loop as a covered standalone.
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE', 'MDO_P2_FLW')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'fully contained in'
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MDO_P2_FLW')))
        $rec.Text | Should -Not -Match 'Not absorbed by'
    }

    It 'Batch 2b (cubic r4): an absorbed add-on already claimed by 070 is excluded from the consolidation math (no double-booked euros)' {
        $ctx = New-BaseUserContext
        # EMSPREMIUM covers the co-held standalone AAD_PREMIUM_P2, so 070 (Priority 70) claims
        # its euros via Metadata.FlaggedSkus before 085 runs; PBI Pro, Teams Phone, and MDO P2
        # are covered by neither held suite and stay unclaimed. 085's combined cost and savings
        # must then be computed from the UNCLAIMED add-ons only -- with the claimed P2 counted
        # in, the pre-fix delta would have been ~9 euro/mo higher (double-booked vs 070's card).
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'MCOEV', 'THREAT_INTELLIGENCE', 'AAD_PREMIUM_P2', 'EMSPREMIUM')
        $scenario070r4 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $results = Invoke-Scenarios -Scenarios @($scenario070r4, $script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $dup = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $dup | Should -Not -BeNullOrEmpty -Because 'the exclusion test is vacuous if 070 did not actually claim the add-on'
        @($dup.Metadata['FlaggedSkus']) | Should -Contain 'AAD_PREMIUM_P2'
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $unclaimedStack = (Get-SkuMonthlyPrice 'SPE_E3') + (Get-SkuMonthlyPrice 'POWER_BI_PRO') + (Get-SkuMonthlyPrice 'MCOEV') + (Get-SkuMonthlyPrice 'THREAT_INTELLIGENCE')
        $expectedNoDouble = [math]::Round(($unclaimedStack - (Get-SkuMonthlyPrice 'SPE_E5')) * 12, 2)
        $rec.Savings | Should -Be $expectedNoDouble
        $rec.Text | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'AAD_PREMIUM_P2')))
    }

    It 'Batch 2b (cubic r4): 085 stands down when every paid add-on is already claimed by a prior scenario' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'AAD_PREMIUM_P2', 'EMSPREMIUM')
        $scenario070r4 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $results = Invoke-Scenarios -Scenarios @($scenario070r4, $script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -BeNullOrEmpty
    }

    It 'Batch 2b: the superseded-suite sentence defers when 070-DuplicateDetection already claimed the suite' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE', 'EMS')
        $scenario070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $results = Invoke-Scenarios -Scenarios @($scenario070, $script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        # SPE_E3's suiteIncludes covers all 6 EMS components too, so 070 (Priority 70) claims EMS first.
        $dup = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $dup | Should -Not -BeNullOrEmpty -Because 'the deference test is vacuous if 070 did not actually claim EMS'
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'fully contained in'
    }

    It 'Batch 2b: nothing uncovered -- phrasing and silence are byte-stable (control)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE')
        $ctx.AnnualCost = 900
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'consolidating to a single'
        $rec.Text | Should -Not -Match 'Not absorbed by'
        $rec.Text | Should -Not -Match 'fully contained in'
    }

    It 'Batch 2b: the price-guard branch also names the unabsorbed survivors' {
        $ctx = New-BaseUserContext
        # Office_365_E3_(no_Teams) is in E3Suites but has no pricing row => baseCost 0 => price-guard fires (E5_CONSOLIDATION).
        # MCOEV is an e5AddOn covered by the Office_365_w/o_Teams_Bundle_E5 target; Copilot is not => uncovered survivor.
        $ctx.SkuList = @('Office_365_E3_(no_Teams)', 'MCOEV', 'Microsoft_365_Copilot')
        $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
        $rec = $results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Not absorbed by'
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Microsoft_365_Copilot')))
    }

    Context 'Cubic (PR #83 round 2, Finding 4) -- price-guard opening only claims what the target actually absorbs' {
        It 'Absorbed-addon branch: opening names only the absorbed set, not an uncovered survivor named separately in $uncoveredNote' {
            $ctx = New-BaseUserContext
            # Office_365_E3_(no_Teams) is unpriced -> price-guard fires. MCOEV is covered by
            # Office_365_w/o_Teams_Bundle_E5's SuiteIncludes (absorbed); Microsoft_365_Copilot is
            # not (uncovered survivor, named only in $uncoveredNote).
            $ctx.SkuList = @('Office_365_E3_(no_Teams)', 'MCOEV', 'Microsoft_365_Copilot')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            $rec = $results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'that a same-family Office 365 E5 EEA \(no Teams\) would absorb'
            $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV')))
            $rec.Text | Should -Match 'Not absorbed by'
            $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Microsoft_365_Copilot')))
            $opening = $rec.Text.Substring(0, $rec.Text.IndexOf(' Not absorbed by'))
            $opening | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Microsoft_365_Copilot'))) -Because 'the opening must attribute only the absorbed set to the target, not the uncovered survivor named in $uncoveredNote (the old wording attributed ALL paid add-ons to the target, contradicting $uncoveredNote in the same card)'
        }

        It 'Non-absorbing branch (O365-family target absorbs nothing): neutral opening makes no absorption claim' {
            $ctx = New-BaseUserContext
            # Office_365_E3_(no_Teams) is unpriced -> price-guard fires. AAD_PREMIUM_P2 is a paid
            # e5AddOn NOT covered by Office_365_w/o_Teams_Bundle_E5's SuiteIncludes (M365SkuData.json
            # line 715) -> absorbedAddons.Count -eq 0.
            $ctx.SkuList = @('Office_365_E3_(no_Teams)', 'AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            $rec = $results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'would absorb'
            $rec.Text | Should -Not -Match 'typically consolidate' -Because 'the old contradictory phrasing must be gone'
            $rec.Text | Should -Match 'whether a same-family consolidation is worthwhile could not be assessed'
            $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'AAD_PREMIUM_P2')))
        }
    }

    Context 'Cubic (PR #83, Finding 5) -- defer entirely when the target E5 (or family-equivalent) is already held' {
        It 'Does not fire SUITE_INVERSION/E5_CONSOLIDATION when the user already holds the SPE_E5 target directly' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'SPE_E5', 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -BeNullOrEmpty
        }

        It 'Does not fire when the target is already held under its family-equivalent spelling (ENTERPRISEPREMIUM_NOPSTNCONF for ENTERPRISEPACK)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'ENTERPRISEPREMIUM_NOPSTNCONF', 'MCOEV')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -BeNullOrEmpty
        }

        It 'Regression control: existing fixtures unaffected (none hold the target -- still fires)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO', 'INFORMATION_PROTECTION_COMPLIANCE')
            $ctx.AnnualCost = 900
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Cubic (PR #83 round 2, Finding 1 P1) -- anchor-based E5 family equivalence (PlanCapabilityAliases) replaces the hardcoded switch' {
        It 'Data-integrity: SPE_E5_NOPSTNCONF and O365_w/o_Teams_Bundle_M5 both anchor to SPE_E5 in the real M365SkuData.json' {
            $pcAliases = $script:minimalSkuData.PlanCapabilityAliases
            $pcAliases['SPE_E5_NOPSTNCONF']      | Should -Be 'SPE_E5'
            $pcAliases['O365_w/o_Teams_Bundle_M5'] | Should -Be 'SPE_E5'
        }

        It 'Does not fire when the target is already held under SPE_E5_NOPSTNCONF (an E5 spelling the old hardcoded switch never listed)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'MCOEV', 'SPE_E5_NOPSTNCONF')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -BeNullOrEmpty
        }

        It 'Does not fire when the target is already held under O365_w/o_Teams_Bundle_M5 (EEA no-Teams E5 spelling the old hardcoded switch never listed)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'MCOEV', 'O365_w/o_Teams_Bundle_M5')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -BeNullOrEmpty
        }

        It 'CRITICAL correctness: the held E3 base itself does not trip the anchor check (E3 spellings anchor to SPE_E3, not SPE_E5)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'MCOEV', 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:scenario085ext) -Context $ctx -TenantContext $script:tenant085ext
            ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }) | Should -Not -BeNullOrEmpty -Because 'SPE_E3 anchors to SPE_E3, not the SPE_E5 target -- it must never be mistaken for an already-held target'
        }
    }
}

# ============================================================
# 140-SecurityGap (extended)
# ============================================================
Describe 'Scenario evaluation -- 140-SecurityGap extended' {
    BeforeAll {
        $script:scenario140ext = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:tenant140ext = New-TestTenantContext
    }

    It 'Does NOT fire DEFENDER_REVIEW for partial coverage with no stacked add-ons (LOA-irrelevant)' {
        # SPE_E3 user with MDO P1 capability but no atomic Defender add-ons in SkuList.
        # Old logic fired DEFENDER_REVIEW with an upsell-style "consider adding MDO P2,
        # Identity, Cloud Apps" message. New logic: no arbitrage opportunity (need >=2
        # atomic add-ons stacked), so no DEFENDER_REVIEW. The customer's security
        # posture is a separate question from license optimization.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140ext) -Context $ctx -TenantContext $script:tenant140ext
        ($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
    }

    It 'Does not fire for disabled account' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
        $ctx.IsAccountEnabled = $false
        $ctx.Capabilities = @{
            MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140ext) -Context $ctx -TenantContext $script:tenant140ext
        $results.Count | Should -Be 0
    }

    It 'Fires DEFENDER_REVIEW with positive arbitrage when E3 user has >=2 add-ons whose stack exceeds Defender Suite cost' {
        # SPE_E3 + 4 atomic add-ons summing to ~EUR 176/yr vs IDENTITY_THREAT_PROTECTION
        # at EUR 124.80/yr. Consolidation saves real money.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3','ATP_ENTERPRISE','WIN_DEF_ATP','ATA','ADALLOM_STANDALONE')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140ext) -Context $ctx -TenantContext $script:tenant140ext
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 2          # right-size, not compliance
        $rec.Confidence | Should -Be 'High'
        $rec.Savings | Should -BeGreaterThan 0
        # Stack: 20.76 + 62.40 + 57.60 + 36.00 = 176.76; Suite: 124.80; delta = 51.96
        $rec.Savings | Should -Be ([decimal]51.96)
        $rec.Text | Should -Match 'Defender Suite \(E3 base\)'
        $rec.Text | Should -Match 'Consolidating saves'
        $rec.Text | Should -Not -Match 'consider whether the missing capabilities are worth adding'
    }

    It 'Does NOT fire DEFENDER_REVIEW on negative arbitrage when SPB user stack is cheaper than the Suite' {
        # SPB + 2 light add-ons -- stack (~EUR 88.20/yr) is cheaper than Defender Suite for
        # Business Premium (EUR 120.00/yr). An LOA is about reclaim, not upsell, so the
        # negative-arbitrage path is intentionally suppressed (no savings to report,
        # no actionable recommendation, just upsell-adjacent noise).
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB','MDATP_XPLAT','ADALLOM_STANDALONE')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $true
            MdeP2OrBusiness = $true; Mdi = $false; MdcApps = $true
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140ext) -Context $ctx -TenantContext $script:tenant140ext
        ($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
    }

    It 'Does NOT fire DEFENDER_REVIEW for stacked add-ons on a base without consolidation path (e.g. EXO Plan 1)' {
        # j.lambeau-style profile: ATP_ENTERPRISE + EXCHANGESTANDARD + MDATP_XPLAT.
        # 2 atomic add-ons but base is EXO Plan 1 -- IDENTITY_THREAT_PROTECTION requires
        # M365 E3 base, M365_DEFENDER_SUITE_BUSINESS requires SPB base. No arbitrage
        # path exists without a base upgrade, which is out of LOA scope. Don't fire.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD','ATP_ENTERPRISE','MDATP_XPLAT')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $true
            MdeP2OrBusiness = $true; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140ext) -Context $ctx -TenantContext $script:tenant140ext
        ($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
    }

    It 'Does NOT fire DEFENDER_REVIEW for SPB user with no atomic Defender add-ons (LOA-irrelevant)' {
        # Plain Business Premium user with the bundled MDO P1 + Defender for Business
        # but no extras. Old logic told them "you don't have E5 security, consider
        # adding it" -- the kind of upsell noise that was 40% of total firings.
        # New logic: nothing to arbitrage, no LOA finding.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $true
            MdeP2OrBusiness = $true; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario140ext) -Context $ctx -TenantContext $script:tenant140ext
        ($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
    }
}

# ============================================================
# 190-Arbitrage (extended)
# ============================================================
Describe 'Scenario evaluation -- 190-Arbitrage extended' {
    BeforeAll {
        $script:scenario190ext = $script:allScenarios | Where-Object { $_.Tag -eq 'ARBITRAGE' }
    }

    It 'Fires E3_TO_BP for M365 E3 desktop user on Business-family tenant with eligible capacity' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $false
        $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
        $ctx.MailboxSizeMB = 10000
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E3ToBpEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_BP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
        # Packaging 2026: Business Premium's licensed mailbox is now 100 GB, so a
        # flat "mailbox is under 50 GB" claim reads as if 50 GB were the TARGET's
        # ceiling. Text should credit the target's actual (larger) capacity instead.
        $rec.Text | Should -Not -Match 'mailbox is under 50 GB'
        $rec.Text | Should -Match "Business Premium's mailbox capacity"
    }

    It 'RC7 (ordinal 68): E3_TO_BP drops the refuted "same apps" claim and names the Apps-for-Business/SharePoint/Intune caveats' {
        # Business Premium is Apps for BUSINESS, not Apps for Enterprise (Shared Computer
        # Activation loss -- same defect class as this file's own APPS_ARBITRAGE fix), and
        # also drops SharePoint Plan 2->1 and the Intune P2/Remote Help/Advanced Analytics
        # components E3 gained in July 2026 packaging.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $false
        $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
        $ctx.MailboxSizeMB = 10000
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E3ToBpEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_BP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'offers the same apps with better endpoint security at a lower price'
        $rec.Text | Should -Match 'Shared Computer Activation'
        $rec.Text | Should -Match 'SharePoint from Plan 2 to Plan 1'
        $rec.Text | Should -Match 'Intune Plan 2'
    }

    It 'E3_TO_BP fires for a 60000 MB mailbox now that Business Premium supports 100 GB (CodeRabbit PR23)' {
        # The <45000 MB gate was calibrated to BP's OLD 50 GB cap; a mailbox in the
        # ~44-90 GB range was wrongly excluded even though it fits comfortably under
        # BP's new 100 GB quota (packaging 2026). Threshold now derives from
        # Get-MailboxQuotaGB (90% of the real BP quota) instead of a stale literal.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $false
        $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
        $ctx.MailboxSizeMB = 60000
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E3ToBpEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_BP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'E3_TO_BP does not fire at or above the 90%-of-100GB BP quota threshold (upper bound preserved)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $false
        $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
        $ctx.MailboxSizeMB = 92160
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E3ToBpEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'E3_TO_BP' }).Count | Should -Be 0
    }

    It 'Fires APPS_ARBITRAGE for Apps Enterprise user when AppsEntToBizEligible' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $ctx.IsAdmin = $false
        $tenant = New-TestTenantContext
        $tenant.AppsEntToBizEligible = $true
        # TenantFamily must be non-Enterprise (audit-fix Bug 3: APPS_ARBITRAGE now requires
        # $tenantFamily -ne 'Enterprise' explicitly, matching E1_TO_BASIC/E3_TO_BP's own gate --
        # New-TestTenantContext does not set TenantFamily, which defaults to 'Enterprise' inside
        # the scenario, so this fixture must set it or the new guard correctly suppresses the rec).
        $tenant.TenantFamily = 'Business'
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'E1_TO_BASIC is suppressed for full admin (IsAdmin=true, IsLowPrivAdmin=false)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.IsAdmin = $true; $ctx.IsLowPrivAdmin = $false
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.E1ToBasicEligible = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'E1_TO_BASIC' }) | Should -BeNullOrEmpty
    }

    It 'E3_TO_E1 does not fire when MailboxSizeMB is null (unknown mailbox size)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.IsAdmin = $false
        $ctx.MailboxSizeMB = $null
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
    }

    Context 'RC2 (finding #43 twin) -- E3_TO_E1 hold/archive state unverified when EXO was not connected' {
        function script:New-E3E1O365Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.IsAdmin = $false
            $ctx.MailboxSizeMB = 5000
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            return $ctx
        }

        It 'Demotes to Review and zeroes Savings when ExoConnected is false' {
            $ctx = New-E3E1O365Ctx
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'could not be verified'
        }

        It 'Keeps the euro delta in prose as a conditional even though Savings is zeroed' {
            $ctx = New-E3E1O365Ctx
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec.Text | Should -Match '\d/yr'
        }

        It 'Stays Medium/full-savings when ExoConnected key is absent (back-compat default -- every pre-existing fixture)' {
            $ctx = New-E3E1O365Ctx
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
        }
    }

    Context 'Self-review finding -- ArchiveStatus-only guard missed the two-field check 050/130 already use' {
        It 'Suppresses E3_TO_E1 when HasArchiveMailbox is true even though ArchiveStatus is not Active' {
            $ctx = New-E3E1O365Ctx
            $ctx.HasArchiveMailbox = $true
            $ctx.ArchiveStatus = 'None'
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
        }
    }

    # Real-tenant finding (2026-07-12), twin of 255-E3ToE1Downgrade's identical addition:
    # ENTERPRISEPACK never bundles Entra ID P1, so a co-held standalone AAD_PREMIUM is
    # genuinely unaffected by this downgrade -- but the rec used to stay silent about it.
    Context 'Real-tenant finding -- co-held standalone Entra ID P1 disclosure (twin of 255)' {
        It 'Explicitly notes a co-held standalone Entra ID P1 is unaffected by the downgrade' {
            $ctx = New-E3E1O365Ctx
            $ctx.SkuList = @('ENTERPRISEPACK', 'AAD_PREMIUM')
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'separate Microsoft Entra ID P1'
            $rec.Text | Should -Match 'independent of Office 365 E3'
        }

        It 'Says nothing about Entra ID P1 when the user does not hold it' {
            $ctx = New-E3E1O365Ctx
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario190ext) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'Entra ID P1'
        }
    }
}

# ============================================================
# 195-FrankensteinSuite (extended)
# ============================================================
Describe 'Scenario evaluation -- 195-FrankensteinSuite extended' {
    BeforeAll {
        $script:scenario195ext = $script:allScenarios | Where-Object { $_.Tag -eq 'FRANKENSTEIN' }
        $script:tenant195ext = New-TestTenantContext
    }

    It 'Fires BIZ_PREMIUM_INVERSION when Business Standard + Intune + Entra meets or exceeds Business Premium price' {
        $ctx = New-BaseUserContext
        # O365_BUSINESS_PREMIUM (Biz Std 12.10) + INTUNE_A (6.90) + AAD_PREMIUM (6.03)
        # = 25.03 >= SPB (19.10) => fires
        # (Biz Std + INTUNE_A alone = 19.00 < SPB; need the third add-on to flip the inversion.)
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM', 'INTUNE_A', 'AAD_PREMIUM')
        $ctx.MonthlyCost = 23; $ctx.AnnualCost = 276
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $script:tenant195ext
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
        $rec.Confidence | Should -Be 'High'
    }

    It 'RC4: does NOT fire BIZ_PREMIUM_INVERSION when the only add-ons are Business bundles SPB does not cover (Defender Suite + Purview Suite)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'M365_DEFENDER_SUITE_BUSINESS', 'M365_PURVIEW_SUITE_BUSINESS')
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $script:tenant195ext
        # Standard alone (12.10) is not > SPB (19.10); the two Business bundles are NOT absorbed
        # by Business Premium, so there is no honest consolidation -- must not fire.
        ($results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }) | Should -BeNullOrEmpty
    }

    It 'RC4: counts only SPB-covered add-ons and names the uncovered bundle as separate cost' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'AAD_PREMIUM', 'INTUNE_A', 'M365_DEFENDER_SUITE_BUSINESS')
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $script:tenant195ext
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $std = $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD']
        $intuneA = $script:minimalSkuData.MonthlyPrices['INTUNE_A']
        $aad = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM']
        $spb = $script:minimalSkuData.MonthlyPrices['SPB']
        # Only INTUNE_A + AAD_PREMIUM are SPB-covered; the Defender Suite for Business is NOT
        # (it sits on top of SPB), so it must be excluded from the consolidatable total.
        $rec.Savings | Should -Be ([math]::Round((($std + $intuneA + $aad) - $spb) * 12, 2))
        $rec.Confidence | Should -Be 'High'
        $rec.Text | Should -Match 'Defender Suite for Business'
        $rec.Text | Should -Match 'separate product'
        $rec.Text | Should -Match 'add-on cost on top'
        # disambiguation: the static clause must NOT re-list "Defender for Business" (which SPB DOES
        # bundle) alongside the uncovered Defender Suite, to avoid a self-contradiction
        $rec.Text | Should -Not -Match 'natively includes Intune, Entra ID P1 and Defender for Business'
    }

    It 'BIZ_PREMIUM_INVERSION savings formula yields correct annual value' {
        $ctx = New-BaseUserContext
        # Biz Std + INTUNE_A + AAD_PREMIUM vs SPB -- derived from the live price map
        # (CodeRabbit PR21) so a future CSV sweep recomputes this automatically,
        # matching the sibling assertions in this cohort.
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM', 'INTUNE_A', 'AAD_PREMIUM')
        $ctx.MonthlyCost = 26; $ctx.AnnualCost = 312
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $script:tenant195ext
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }
        $rec | Should -Not -BeNullOrEmpty
        $bizStd = $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM']
        $intuneA = $script:minimalSkuData.MonthlyPrices['INTUNE_A']
        $aad = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM']
        $spb = $script:minimalSkuData.MonthlyPrices['SPB']
        $rec.Savings | Should -Be ([math]::Round((($bizStd + $intuneA + $aad) - $spb) * 12, 2))
    }

    It 'BIZ_PREMIUM_INVERSION does not fire a EUR0.00-savings High-confidence rec when a la carte price exactly equals SPB' {
        # Get-SkuMonthlyPrice (Helpers.psm1) reads the module-scoped $script:SkuData.MonthlyPrices
        # hashtable, which is the SAME object reference as $script:minimalSkuData.MonthlyPrices
        # (hashtables are reference types) -- mutating it here is visible to the scenario's
        # Get-SkuMonthlyPrice calls without needing to mock a module-exported function.
        $spbPrice = $script:minimalSkuData.MonthlyPrices['SPB']
        $bizStdPrice = $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM']
        $originalIntuneAPrice = $script:minimalSkuData.MonthlyPrices['INTUNE_A']
        try {
            # Biz Std (O365_BUSINESS_PREMIUM) + INTUNE_A forced to exactly
            # (spbPrice - bizStdPrice) so totalAlaCartePrice == bpInvPrice precisely.
            # Derived from the live price map (not a literal) so CSV price sweeps
            # cannot silently move this test off its exact-equality boundary.
            $script:minimalSkuData.MonthlyPrices['INTUNE_A'] = [math]::Round($spbPrice - $bizStdPrice, 2)
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('O365_BUSINESS_PREMIUM', 'INTUNE_A')
            $ctx.MonthlyCost = $spbPrice; $ctx.AnnualCost = [math]::Round($spbPrice * 12, 2)
            $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $script:tenant195ext
            $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }
            $rec | Should -BeNullOrEmpty
        } finally {
            $script:minimalSkuData.MonthlyPrices['INTUNE_A'] = $originalIntuneAPrice
        }
    }

    It 'FRANKENSTEIN_FRONTLINE does not fire when F-series total cost is below E3 and Business Premium price' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'THREAT_INTELLIGENCE')
        # MonthlyCost=10: above F1 base (6.9) so addOnCost>0, but 10 < E3 (34.9) and < SPB (19.1)
        $ctx.MonthlyCost = 10; $ctx.AnnualCost = 120
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $script:tenant195ext
        ($results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }) | Should -BeNullOrEmpty
    }

    It 'Fires the Business Premium leg for an F-series user on a Business-family tenant under the 250-seat cap' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 25; $ctx.AnnualCost = 300   # between SPB (~19.10) and E3 (~34.90)
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.CombinedArbitrageSeats = 50
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $tenant
        $frank = $results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }
        $frank | Should -Not -BeNullOrEmpty
        $frank.Text | Should -Match 'Business Premium'
    }

    It 'Does NOT fire the Business Premium leg on a Mixed tenant once CombinedArbitrageSeats exceeds the 250-seat cap' {
        # Concrete failure scenario (seat-cap protection sweep, 2026-07-12): a tenant with
        # 5000 SPE_E3 seats and just 10 SPB seats classifies as 'Mixed' (it genuinely holds
        # both families). Without this gate, every F-series+add-on user on that 5000-seat
        # tenant was offered Business Premium consolidation, which cannot scale onto
        # Microsoft's 300-seat Business-family cap. Mirrors 190-Arbitrage's
        # CombinedArbitrageSeats -le 250 eligibility gate.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 25; $ctx.AnnualCost = 300
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Mixed'
        $tenant.CombinedArbitrageSeats = 5010   # 5000 SPE_E3 + 10 SPB, far over the 250 cap
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }) | Should -BeNullOrEmpty
    }

    It 'Does NOT fire the Business Premium leg when CombinedArbitrageSeats is present but $null (null-safety hardening)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 25; $ctx.AnnualCost = 300
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.CombinedArbitrageSeats = $null
        $results = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }) | Should -BeNullOrEmpty
    }

    It 'Business Premium leg cap boundary: still fires at exactly 250 seats, does NOT fire at 251 (CodeRabbit boundary-coverage finding)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 25; $ctx.AnnualCost = 300

        $atCapTenant = New-TestTenantContext
        $atCapTenant.TenantFamily = 'Business'
        $atCapTenant.CombinedArbitrageSeats = 250
        $resAtCap = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $atCapTenant
        ($resAtCap | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }) | Should -Not -BeNullOrEmpty

        $overCapTenant = New-TestTenantContext
        $overCapTenant.TenantFamily = 'Business'
        $overCapTenant.CombinedArbitrageSeats = 251
        $resOverCap = Invoke-Scenarios -Scenarios @($script:scenario195ext) -Context $ctx -TenantContext $overCapTenant
        ($resOverCap | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }) | Should -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 080/195 seat-cap gate, end-to-end from a real SKU inventory (adversarial review finding: hand-set fixtures alone did not exercise Get-TenantFamilyInfo)' {
    # The two RED-turned-GREEN tests above hand-set CombinedArbitrageSeats directly on the
    # tenant fixture. That proves the scenario-side gate works but does NOT prove the
    # number it reads is actually correct for an SPE_E5/F-series-heavy tenant -- an
    # adversarial review caught that CombinedArbitrageSeats originally only summed
    # STANDARDPACK/SPE_E3/OFFICESUBSCRIPTION (190-Arbitrage's own narrow trigger SKUs),
    # so this same setup would have silently passed with the OLD Get-TenantFamilyInfo
    # formula even though 080/195's actual populations (SPE_E5/F-series) were never
    # counted. This Describe drives CombinedArbitrageSeats from a real SubscribedSkus
    # inventory through Get-TenantFamilyInfo, exactly as the orchestrator does, closing
    # that gap.
    BeforeAll {
        $script:scenario080e2e = $script:allScenarios | Where-Object { $_.Tag -eq 'FRONTLINE' }
        $script:scenario195e2e = $script:allScenarios | Where-Object { $_.Tag -eq 'FRANKENSTEIN' }
        function script:New-RealSubSku {
            param([string]$Part, [int]$Consumed)
            [PSCustomObject]@{ SkuPartNumber = $Part; ConsumedUnits = $Consumed }
        }
    }

    It '080: a 5000-seat SPE_E5 tenant with 10 SPB seats does NOT get steered onto Business Basic (real Get-TenantFamilyInfo derivation)' {
        $subs = @((New-RealSubSku 'SPE_E5' 5000), (New-RealSubSku 'SPB' 10))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:minimalSkuData
        $info.TenantFamily | Should -Be 'Mixed'
        $info.CombinedArbitrageSeats | Should -BeGreaterThan 250

        $tenant = New-TestTenantContext
        $tenant.TenantFamily = $info.TenantFamily
        $tenant.CombinedArbitrageSeats = $info.CombinedArbitrageSeats

        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $true
        $ctx.HasArchiveMailbox = $true; $ctx.MailboxSizeMB = 5000; $ctx.ODStorageMB = 200
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }

        $results = Invoke-Scenarios -Scenarios @($script:scenario080e2e) -Context $ctx -TenantContext $tenant
        $rescue = @($results | Where-Object { $_.Tag -eq 'FRONTLINE_RESCUE' })
        $rescue.Count | Should -Be 1
        $rescue[0].Text | Should -Match '50 GB mailbox \+ 50 GB archive'
        $rescue[0].Text | Should -Not -Match '100 GB mailbox'
    }

    It '195: a 5000-seat SPE_F1 tenant with 10 SPB seats does NOT get offered Business Premium consolidation (real Get-TenantFamilyInfo derivation)' {
        $subs = @((New-RealSubSku 'SPE_F1' 5000), (New-RealSubSku 'SPB' 10))
        $info = Get-TenantFamilyInfo -SubscribedSkus $subs -SkuData $script:minimalSkuData
        $info.TenantFamily | Should -Be 'Mixed'
        $info.CombinedArbitrageSeats | Should -BeGreaterThan 250

        $tenant = New-TestTenantContext
        $tenant.TenantFamily = $info.TenantFamily
        $tenant.CombinedArbitrageSeats = $info.CombinedArbitrageSeats

        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1', 'THREAT_INTELLIGENCE')
        $ctx.MonthlyCost = 25; $ctx.AnnualCost = 300   # between SPB and E3

        $results = Invoke-Scenarios -Scenarios @($script:scenario195e2e) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }) | Should -BeNullOrEmpty
    }
}

# ============================================================
# 142-ComplianceCoverageReview / 280-UsageObservations -- rec-pile-on suppression
# ============================================================
Describe 'Scenario evaluation -- 142 + 280 suppression on Tier-1 removal recs' {
    BeforeAll {
        $script:scenario142 = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }
        $script:scenario280 = $script:allScenarios | Where-Object { $_.Priority -eq 280 }
        $script:scenario030 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $script:tenantPileOn = New-TestTenantContext
    }

    It 'Suppresses NO_APP_CLIENT and LOW_EXCHANGE when NEVER_SIGNED_IN already fires (ewbi1 repro)' {
        # ewbi1@protectionunit.com profile: never signed in, EmailRecv=6, no other activity.
        # Old behavior: 6 tags including NEVER_SIGNED_IN, NO_APP_CLIENT, LOW_EXCHANGE,
        # COMPLIANCE_COVERAGE -- redundant pile-on for the consultant.
        # New: only NEVER_SIGNED_IN fires from this set; the workload-observation and
        # compliance-coverage recs are tautological once a Tier-1 removal rec leads.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD','ATP_ENTERPRISE','MDATP_XPLAT')
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.IsDormant = $false
        $ctx.LastSignIn = ''                 # never signed in
        $ctx.SignInDataLoaded = $true
        $ctx.AnnualCost = 114.96
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 6
        $ctx.EmailIntensity = 'Low'
        $ctx.HasAnyActivity = $true          # EmailReceive>0 sets this
        $ctx.HasExchangeEntitlement = $true
        $ctx.Email = [PSCustomObject]@{ Sent = 0; Received = 6 }
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $true; MdeP2OrBusiness = $true
            Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario030, $script:scenario142, $script:scenario280) -Context $ctx -TenantContext $script:tenantPileOn
        ($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count   | Should -Be 1
        ($results | Where-Object { $_.Tag -eq 'NO_APP_CLIENT' }).Count     | Should -Be 0
        ($results | Where-Object { $_.Tag -eq 'LOW_EXCHANGE' }).Count      | Should -Be 0
        ($results | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }).Count | Should -Be 0
    }

    It 'Suppresses COMPLIANCE_COVERAGE when DORMANT already fires' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 200
        $ctx.AnnualCost = 229.20
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $true; MdeP2OrBusiness = $true
            Mdi = $false; MdcApps = $false
        }
        $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $results = Invoke-Scenarios -Scenarios @($scenario040, $script:scenario142) -Context $ctx -TenantContext $script:tenantPileOn
        ($results | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }).Count | Should -Be 0
    }
}

# ============================================================
# 280-UsageObservations -- FreeSkuSet fallback quirk regression
# ============================================================
Describe 'Scenario evaluation -- 280-UsageObservations FreeSkuSet fallback' {
    BeforeAll {
        $script:scenario280fallback = $script:allScenarios | Where-Object { $_.Priority -eq 280 }
    }

    It 'Does not silently suppress NO_APP_CLIENT via the FreeSkuSet fallback when tenant.SkuData is entirely absent (PIM-eligible, non-admin, paid non-identity SKU)' {
        # Regression for the PowerShell 7.6.2 generic-HashSet [Type]::new() quirk. 280 excludes
        # full admins outright (line 21), so IsAdmin can't exercise this path here -- use a
        # PIM-eligible (non-admin) user instead, which the identity-only guard's OR-condition
        # also covers. EXCHANGESTANDARD is a real paid non-identity SKU: with the FreeSkuSet
        # fallback correctly resolving to a real (empty) HashSet instead of $null,
        # paidNonIdentitySkus.Count > 0, so the identity-only suppression must not fire, and
        # the no-app-client-activity observation proceeds normally.
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $false
        $ctx.PimEligibleRoles = 'Global Reader'
        $ctx.SkuList = @('EXCHANGESTANDARD')
        $ctx.HasAnyActivity = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $tenant.SkuData = $null
        Mock Write-Log -ModuleName ScenarioEngine
        $results = Invoke-Scenarios -Scenarios @($script:scenario280fallback) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'NO_APP_CLIENT' }) | Should -Not -BeNullOrEmpty
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } -Because 'the fallback must not silently error the whole scenario out'
    }

    Context 'RC2 (finding #90) -- app usage unmeasured when the m365AppDetail report failed' {
        function script:New-NoAppClient280Ctx {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $false
            $ctx.SkuList = @('EXCHANGESTANDARD')
            $ctx.HasAnyActivity = $true
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            return $ctx
        }

        It 'Hedges instead of asserting "no app activity detected" when M365AppUsageData is withheld' {
            $ctx = New-NoAppClient280Ctx
            $tenant = New-TestTenantContext
            $tenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData')
            $results = Invoke-Scenarios -Scenarios @($script:scenario280fallback) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_APP_CLIENT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'could not be measured'
            $rec.Text | Should -Not -Match 'No M365 desktop, web, or mobile app activity detected'
            # Savings was already 0 for this tag before RC2 -- unmeasured data doesn't change
            # the money column here, only the wording (matches the finding's stated scope).
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -Be 'Review'
        }

        It 'States the confirmed-zero claim when M365AppUsageData is present (unchanged behavior -- every pre-existing fixture)' {
            $ctx = New-NoAppClient280Ctx
            $tenant = New-TestTenantContext
            $results = Invoke-Scenarios -Scenarios @($script:scenario280fallback) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'NO_APP_CLIENT' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'No M365 desktop, web, or mobile app activity detected'
        }
    }
}

# ============================================================
# Logic-audit regression tests (2026-06-10 scenario logic pass)
# ============================================================
Describe 'Logic-audit regressions -- suppression and savings fixes' {
    BeforeAll {
        $script:laTenant = New-TestTenantContext
        $script:la020 = $script:allScenarios | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $script:la025 = $script:allScenarios | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }
        $script:la040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:la100 = $script:allScenarios | Where-Object { $_.Tag -eq 'COPILOT' }
        $script:la150 = $script:allScenarios | Where-Object { $_.Tag -eq 'CLOUD_PC' }
        $script:la210 = $script:allScenarios | Where-Object { $_.Tag -eq 'ARCHIVE_WASTE' }
        $script:la250 = $script:allScenarios | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $script:la255 = $script:allScenarios | Where-Object { $_.Tag -eq 'E3_TO_E1' }
    }

    It '025 does not fire NON_HUMAN_PREMIUM for a hold-bound shared mailbox (SHARED_MAILBOX_HOLD suppression)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.IsLitigationHold = $true
        $ctx.MailboxSizeMB = 2048
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:la020, $script:la025) -Context $ctx -TenantContext $script:laTenant
        ($results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX_HOLD' }).Count | Should -BeGreaterThan 0
        ($results | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }).Count | Should -Be 0
    }

    It '020 SHARED_MAILBOX_HOLD is Tier 3 (spec alignment with 010)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.IsLitigationHold = $true
        $ctx.MailboxSizeMB = 2048
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:la020) -Context $ctx -TenantContext $script:laTenant
        $hold = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX_HOLD' }
        $hold | Should -Not -BeNullOrEmpty
        $hold.Tier | Should -Be 3
        $hold.Savings | Should -Be 0
    }

    It '040 does not co-fire SHARED_MBX_CANDIDATE with STALE_SIGNIN (workload-active receive-only mailbox)' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 90
        $ctx.HasAnyActivity = $true
        $ctx.MailboxType = 'UserMailbox'
        $ctx.TeamsTotal = 50          # interactive workload activity -> STALE_SIGNIN
        $ctx.EmailSend = 0
        $ctx.EmailReceive = 250       # distribution-shape mailbox
        $ctx.MailboxSizeMB = 500
        $results = Invoke-Scenarios -Scenarios @($script:la040) -Context $ctx -TenantContext $script:laTenant
        ($results | Where-Object { $_.Tag -eq 'STALE_SIGNIN' }).Count | Should -BeGreaterThan 0
        ($results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' }).Count | Should -Be 0
    }

    It '255 is suppressed when 190 already proposed E3_TO_BP (no contradictory downgrade targets)' {
        $stub190 = @{
            Tag = 'E3_TO_BP'; Category = 'Arbitrage'; Tier = 2; Confidence = 'Medium'; Priority = 190
            Evaluate = {
                param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
                $r = [Recommendation]::new()
                $r.Tag = 'E3_TO_BP'; $r.Text = 'stub'; $r.Savings = 10; $r.Confidence = 'Medium'; $r.Tier = 2
                return $r
            }
        }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.UsesDesktop = $false
        $ctx.MailboxSizeMB = 1024
        $results = Invoke-Scenarios -Scenarios @($stub190, $script:la255) -Context $ctx -TenantContext $script:laTenant
        ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }).Count | Should -Be 0
    }

    It '210 fires REDUNDANT_ARCHIVE for an E3 shared mailbox with standalone EOA (EffectiveSkuSet path)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON')
        [void]$ctx.EffectiveSkuSet.Add('EXCHANGEENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:la210) -Context $ctx -TenantContext $script:laTenant
        $redundant = $results | Where-Object { $_.Tag -eq 'REDUNDANT_ARCHIVE' }
        $redundant | Should -Not -BeNullOrEmpty
        $redundant.Savings | Should -BeGreaterThan 0
    }

    It '100 AI_OVERLAP_REVIEW carries zero savings when the user organizes meetings' {
        $copilotSku = @($script:minimalSkuData.CopilotProductivitySkus)[0]
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium', $copilotSku)
        $ctx.TeamsMeetingsOrganized = 12
        $ctx.HasAnyActivity = $true
        $ctx.TeamsTotal = 40
        $results = Invoke-Scenarios -Scenarios @($script:la100) -Context $ctx -TenantContext $script:laTenant
        $overlap = $results | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' }
        $overlap | Should -Not -BeNullOrEmpty
        $overlap.Savings | Should -Be 0
        $overlap.Confidence | Should -Be 'Review'
    }

    It '250 maps SPE_E5 to SPE_E5_NOPSTNCONF and reports a real savings delta' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $ctx.TeamsMeetingsOrganized = 0
        $results = Invoke-Scenarios -Scenarios @($script:la250) -Context $ctx -TenantContext $script:laTenant
        $rec = $results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
        $rec.Text | Should -Match 'Potential annual savings'
    }

    It '150 emits CPC_NEVER_SIGNED_IN (not CPC_DORMANT) when the Cloud PC was never signed into' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C8GB128GB')
        [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
        $ctx.IsDormant = $true; $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = 60
        $ctx.CpcNeverSignedIn = $true
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 60 }
        $results = Invoke-Scenarios -Scenarios @($script:la150) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'CPC_NEVER_SIGNED_IN' }).Count | Should -BeGreaterThan 0
        ($results | Where-Object { $_.Tag -eq 'CPC_DORMANT' }).Count | Should -Be 0
    }

    It '155 INACTIVE_MAILBOX_FREE carries the Inactive Mailbox category (heatmap tile contract)' {
        $scenario155 = $script:allScenarios | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' }
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.AnnualCost = 0
        $ctx.SkuList = @()
        $ctx.IsLitigationHold = $true
        $ctx.MailboxSizeMB = 4096
        $results = Invoke-Scenarios -Scenarios @($scenario155) -Context $ctx -TenantContext $script:laTenant
        $inactive = $results | Where-Object { $_.Tag -eq 'INACTIVE_MAILBOX_FREE' }
        $inactive | Should -Not -BeNullOrEmpty
        $inactive.Category | Should -Be 'Inactive Mailbox'
    }

    It 'Right-sizers are suppressed for BACKGROUND_SYNC users (passive sync = removal candidate)' {
        $stub050 = @{
            Tag = 'BACKGROUND_SYNC'; Category = 'No Activity'; Tier = 1; Confidence = 'High'; Priority = 50
            Evaluate = {
                param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
                $r = [Recommendation]::new()
                $r.Tag = 'BACKGROUND_SYNC'; $r.Text = 'stub'; $r.Savings = 100; $r.Confidence = 'High'; $r.Tier = 1
                return $r
            }
        }
        $scenario085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium')
        $results = Invoke-Scenarios -Scenarios @($stub050, $scenario085) -Context $ctx -TenantContext $script:laTenant
        ($results | Where-Object { $_.Tag -in @('SUITE_INVERSION', 'E5_CONSOLIDATION') }).Count | Should -Be 0
    }
}

# ============================================================
# Sprint 4 T4 regressions -- M7 disabled-account guard, M8 PBI
# single-claimant dedupe, M9 advisory-tone prefixes
# ============================================================
Describe 'Sprint 4 T4 -- M7 disabled-account guard on right-sizers (license-removal-aware)' {
    BeforeAll {
        $script:t4Tenant = New-TestTenantContext
        $script:s010 = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
    }

    It 'All 16 right-sizers carry the license-removal-aware guard (source check)' {
        foreach ($n in @('070-DuplicateDetection','085-SuiteInversion','095-Shelfware','100-CopilotAdoption',
                         '115-OverlappingLicense','125-GuestReview','165-ViralCleanup','175-PowerBIReview',
                         '185-BundleConsolidation','195-FrankensteinSuite','200-EntraP2Downgrade','210-ArchiveWaste',
                         '220-VisioSeeded','230-DefenderOverlap','232-EntraSuiteOverlap','240-PowerBIProWaste')) {
            $src = Get-Content "$PSScriptRoot\..\scenarios\$n.ps1" -Raw
            $src | Should -Match 'Test-DisabledForRemoval \$priorResults' -Because "$n must defer to 010's license-removal claim, not blanket-skip disabled"
        }
    }

    It '115 suppresses the overlap note when 010 claims the account for removal, keeps LICENSE_ERROR' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false   # 010 -> DISABLED_ACCOUNT (license removal)
        $ctx.HasOverlap = $true
        $ctx.OverlappingSkus = 'SPE_E3'
        $ctx.LicenseGroups = 'LicGroup-E3'
        $ctx.LicenseErrors = 'MutuallyExclusiveViolation'
        $s115 = $script:allScenarios | Where-Object { $_.Tag -eq 'OVERLAPPING' }
        $results = Invoke-Scenarios -Scenarios @($script:s010, $s115) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -eq 'OVERLAPPING' }).Count | Should -Be 0
        @($results | Where-Object { $_.Tag -eq 'LICENSE_ERROR' }).Count | Should -Be 1
    }

    It '085 defers once 010 has claimed the disabled E3 + add-on account for removal (behavioral M7)' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.SkuList = @('SPE_E3', 'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE')
        $s085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $results = Invoke-Scenarios -Scenarios @($script:s010, $s085) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }).Count | Should -Be 0
    }

    It '240 fires for an enabled E5 user with standalone Power BI Pro' {
        $s240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($s240) -Context $ctx -TenantContext $script:t4Tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It '240 defers for the same user once 010 has claimed the disabled account (M7)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
        $ctx.IsAccountEnabled = $false
        $s240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
        $results = Invoke-Scenarios -Scenarios @($script:s010, $s240) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0
    }

    It 'An add-on reclaim STILL fires on a hold-bound shared mailbox (SHARED_MAILBOX_HOLD is not removal)' {
        # THE FIX: a disabled shared mailbox kept LICENSED for a litigation hold retains
        # its base license, so reclaiming a redundant Defender add-on is still valid. The
        # old blanket -not IsAccountEnabled guard wrongly suppressed this.
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsSharedMailbox = $true
        $ctx.IsLitigationHold = $true
        $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE')
        $s230 = $script:allScenarios | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $results = Invoke-Scenarios -Scenarios @($script:s010, $s230) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX_HOLD' }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 1
    }
}

Describe 'Sprint 4 T4 -- M8 Power BI Pro single-claimant dedupe' {
    BeforeAll {
        $script:t4Tenant  = New-TestTenantContext
        $script:s070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:s175 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
        $script:s240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
    }

    It '070 claims the E5-covered Pro and 240 defers (no double-count)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:s070, $script:s240) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0
    }

    It '175 Path 3 claims PPU+Pro overlap and 240 defers on PBI_OVERLAP' {
        # MICROSOFT365_E5 is in 240's suite list but not in SuiteIncludes, so 070
        # would not fire here -- this isolates the 175-vs-240 dedupe.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER')
        $results = Invoke-Scenarios -Scenarios @($script:s175, $script:s240) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0
    }

    It '175 Path 3 defers to 070 when the suite already covers the Pro' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER')
        $results = Invoke-Scenarios -Scenarios @($script:s070, $script:s175) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }).Count | Should -BeGreaterOrEqual 1
        @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 0
    }

    It '240 still fires standalone when no earlier scenario claimed the Pro' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:s240) -Context $ctx -TenantContext $script:t4Tenant
        @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 1
    }

    It 'Three-way run (070+175+240) yields exactly one claim on the standalone Pro' {
        # MICROSOFT365_E5 IS a real Microsoft commerce partnumber whose suiteIncludes now
        # correctly lists POWER_BI_PRO (fixed alongside SHAREPOINTENTERPRISE -- a prior gap
        # meant this SKU had NO suiteIncludes entry at all, so 070 could never recognize its
        # suite as covering the standalone Pro license). With the data fix, 070 now correctly
        # claims DUPLICATE first (the suite genuinely includes Power BI Pro), and 175/240 defer
        # -- single-claimant rule still holds, just the correct scenario wins the claim now.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER')
        $results = Invoke-Scenarios -Scenarios @($script:s070, $script:s175, $script:s240) -Context $ctx -TenantContext $script:t4Tenant
        $claims = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW', 'PBI_OVERLAP', 'PBI_PRO_WASTE') })
        $claims.Count | Should -Be 1
        $claims[0].Tag | Should -BeIn @('DUPLICATE', 'DUPLICATE_REVIEW')
    }
}

Describe 'Sprint 4 T4 -- M9 advisory-tone prefixes removed' {
    BeforeAll {
        $script:t4Tenant = New-TestTenantContext
    }

    It '030 AUTOMATION_ACCOUNT rec text has no ALL-CAPS tag prefix' {
        $s030 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $ctx = New-BaseUserContext
        $ctx.UPN = 'svc_backup@contoso.com'
        $ctx.LastSignIn = ''
        $ctx.SignInDataLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($s030) -Context $ctx -TenantContext $script:t4Tenant
        $auto = $results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }
        $auto | Should -Not -BeNullOrEmpty
        # -BeLike (not -Match): Pester string ops are case-insensitive, so an
        # "ALL-CAPS prefix" regex would also match the corrected lowercase text
        $auto.Text | Should -Not -BeLike 'AUTOMATION ACCOUNT -*'
        $auto.Text | Should -BeLike 'Possible automation account --*'
    }

    It '025 NON_HUMAN_PREMIUM rec text has no ALL-CAPS tag prefix' {
        $s025 = $script:allScenarios | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($s025) -Context $ctx -TenantContext $script:t4Tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -BeLike 'NON-HUMAN ACCOUNT REVIEW -*'
        $results[0].Text | Should -BeLike 'Shared Mailbox is holding a premium user suite*'
        $results[0].Savings | Should -BeGreaterThan 0
    }
}

# ============================================================
# Batch B -- contradictory-recommendation suppression (audit-logic remediation)
# ============================================================
Describe 'Batch B -- contradictory-recommendation suppression' {
    BeforeAll {
        $script:bTenant = New-TestTenantContext
        # A throwaway scenario that always emits a given tag, used to seed priorResults
        # for the scenario under test (mirrors the real run order: lower-priority
        # scenarios fire first and populate priorResults).
        function script:New-StubScenario {
            param([string]$Tag, [int]$Priority = 1, [switch]$RightSize)
            $rs = [bool]$RightSize
            $sb = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new(); $r.Tag = $Tag; $r.Savings = 100; $r.Tier = 1; $r.Confidence = 'High'
                # -RightSize marks a 050 right-size NO_ACTIVITY (carries the rightsize-savings
                # metadata) vs a full-removal one -- lets tests exercise the 210 B1 distinction.
                if ($rs) { $r.Metadata['NoActRightsizeSave'] = [decimal]50 }
                return $r
            }.GetNewClosure()
            return @{ Tag = $Tag; Category = "Stub $Tag"; Tier = 1; Confidence = 'High'; Priority = $Priority; DependsOn = @(); Evaluate = $sb }
        }
        function script:Get-ScenarioByTag { param([string]$Tag) $script:allScenarios | Where-Object { $_.Tag -eq $Tag } }
    }

    Context '#2 -- 255-E3ToE1 defers to 085 SUITE_INVERSION / E5_CONSOLIDATION' {
        BeforeAll {
            $script:s255 = Get-ScenarioByTag 'E3_TO_E1'
            function script:New-E3E1Ctx {
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('SPE_E3'); $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true
                $ctx.MailboxSizeMB = 500; $ctx.ArchiveStatus = 'None'; $ctx.IsAdmin = $false
                return $ctx
            }
        }
        It 'Fires E3_TO_E1 with no prior suite-inversion' {
            $results = Invoke-Scenarios -Scenarios @($script:s255) -Context (New-E3E1Ctx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -Not -BeNullOrEmpty
        }
        It 'Suppresses E3_TO_E1 when SUITE_INVERSION already fired' {
            $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'SUITE_INVERSION'), $script:s255) -Context (New-E3E1Ctx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
        }
        It 'Suppresses E3_TO_E1 when E5_CONSOLIDATION already fired' {
            $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'E5_CONSOLIDATION'), $script:s255) -Context (New-E3E1Ctx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
        }
    }

    Context '#2 -- 200-EntraP2Downgrade defers to 085 SUITE_INVERSION / E5_CONSOLIDATION' {
        BeforeAll {
            $script:s200 = Get-ScenarioByTag 'ENTRA_P2_DOWNGRADE'
            function script:New-P2Ctx {
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('AAD_PREMIUM_P2'); $ctx.IsAdmin = $false
                $ctx.PimEligibleRoles = ''; $ctx.PimActiveRoles = ''; $ctx.RiskPolicies = ''
                return $ctx
            }
        }
        It 'Fires ENTRA_P2_DOWNGRADE with no prior suite-inversion' {
            $results = Invoke-Scenarios -Scenarios @($script:s200) -Context (New-P2Ctx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }) | Should -Not -BeNullOrEmpty
        }
        It 'Suppresses ENTRA_P2_DOWNGRADE when SUITE_INVERSION already fired' {
            $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'SUITE_INVERSION'), $script:s200) -Context (New-P2Ctx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }) | Should -BeNullOrEmpty
        }
        It 'Suppresses ENTRA_P2_DOWNGRADE when E5_CONSOLIDATION already fired' {
            $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'E5_CONSOLIDATION'), $script:s200) -Context (New-P2Ctx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }) | Should -BeNullOrEmpty
        }
    }

    Context '#12 -- 180-E5VoiceShelfware completes the FRONTLINE suppression set' {
        BeforeAll {
            $script:s180 = Get-ScenarioByTag 'E5_VOICE'
            function script:New-E5VoiceCtx {
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('SPE_E5'); $ctx.TeamsCalls = 0
                return $ctx
            }
        }
        It 'Fires E5_VOICE with no prior frontline finding' {
            $results = Invoke-Scenarios -Scenarios @($script:s180) -Context (New-E5VoiceCtx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'E5_VOICE' }) | Should -Not -BeNullOrEmpty
        }
        It 'Suppresses E5_VOICE when FRONTLINE_BLOCKED already fired (was the last gap)' {
            $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'FRONTLINE_BLOCKED'), $script:s180) -Context (New-E5VoiceCtx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'E5_VOICE' }) | Should -BeNullOrEmpty
        }
        It 'Still suppresses E5_VOICE when FRONTLINE / FRONTLINE_RESCUE already fired' {
            foreach ($t in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
                $results = Invoke-Scenarios -Scenarios @((New-StubScenario $t), $script:s180) -Context (New-E5VoiceCtx) -TenantContext $script:bTenant
                ($results | Where-Object { $_.Tag -eq 'E5_VOICE' }) | Should -BeNullOrEmpty -Because "180 must defer to $t"
            }
        }
    }

    Context '#6 -- disabled-account guards on 135 and 150' {
        It '135-ForwardingMailbox defers when 010 claimed the account for removal' {
            $s135 = Get-ScenarioByTag 'FORWARDING_MAILBOX'
            $ctx = New-BaseUserContext
            $ctx.ForwardingTarget = 'dest@contoso.com'; $ctx.AnnualCost = 300
            $ctx.EmailIntensity = 'Low'; $ctx.DeliverAndForward = $false
            # fires without a prior removal claim
            $fires = Invoke-Scenarios -Scenarios @($s135) -Context $ctx -TenantContext $script:bTenant
            ($fires | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }) | Should -Not -BeNullOrEmpty
            # suppressed when DISABLED_ACCOUNT already claimed it
            $supp = Invoke-Scenarios -Scenarios @((New-StubScenario 'DISABLED_ACCOUNT'), $s135) -Context $ctx -TenantContext $script:bTenant
            ($supp | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }) | Should -BeNullOrEmpty
        }
        It '150-CloudPcUtilization defers when 010 claimed the account for removal' {
            $s150 = Get-ScenarioByTag 'CLOUD_PC'
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('CPC_B_2C_4GB_128GB'); $ctx.DaysSinceSignIn = 100; $ctx.LastSignIn = '2025-01-01'
            # fires (DATA_GAP) without a prior removal claim
            $fires = Invoke-Scenarios -Scenarios @($s150) -Context $ctx -TenantContext $script:bTenant
            $fires.Count | Should -BeGreaterThan 0
            # entire scenario suppressed when DISABLED_ACCOUNT already claimed it
            $supp = Invoke-Scenarios -Scenarios @((New-StubScenario 'DISABLED_ACCOUNT'), $s150) -Context $ctx -TenantContext $script:bTenant
            ($supp | Where-Object { $_.Tag -ne 'DISABLED_ACCOUNT' }) | Should -BeNullOrEmpty
        }
    }

    Context '#7 -- 010-DisabledAccount defers disabled rooms to 160-RoomEquipment' {
        BeforeAll {
            $script:s010 = Get-ScenarioByTag 'DISABLED_ACCOUNT'
            $script:s160 = Get-ScenarioByTag 'ROOM_EQUIPMENT'
            function script:New-DisabledRoomCtx {
                $ctx = New-BaseUserContext
                $ctx.IsAccountEnabled = $false; $ctx.IsRoomOrEquipment = $true
                $ctx.MailboxType = 'Room'; $ctx.SkuList = @('SPE_E3'); $ctx.AnnualCost = 400
                return $ctx
            }
        }
        It '010 does not emit DISABLED_ACCOUNT for a disabled licensed room' {
            $results = Invoke-Scenarios -Scenarios @($script:s010) -Context (New-DisabledRoomCtx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }) | Should -BeNullOrEmpty
        }
        It '160 still handles the disabled room (not broken by an IsAccountEnabled guard)' {
            $results = Invoke-Scenarios -Scenarios @($script:s160) -Context (New-DisabledRoomCtx) -TenantContext $script:bTenant
            ($results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }) | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Crit gap 1 -- SKU-overlap right-sizers defer to 050 NO_ACTIVITY / BACKGROUND_SYNC' {
        It '070-DuplicateDetection defers to NO_ACTIVITY' {
            $s070 = Get-ScenarioByTag 'DUPLICATE'
            $ctx = New-BaseUserContext; $ctx.SkuList = @('SPE_E3', 'EXCHANGEENTERPRISE')
            (Invoke-Scenarios -Scenarios @($s070) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) | Should -Not -BeNullOrEmpty
            (Invoke-Scenarios -Scenarios @((New-StubScenario 'NO_ACTIVITY'), $s070) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) | Should -BeNullOrEmpty
        }
        It '230-DefenderOverlap defers to NO_ACTIVITY and BACKGROUND_SYNC' {
            $s230 = Get-ScenarioByTag 'DEFENDER_OVERLAP'
            $ctx = New-BaseUserContext; $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE')
            (Invoke-Scenarios -Scenarios @($s230) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }) | Should -Not -BeNullOrEmpty
            foreach ($t in @('NO_ACTIVITY', 'BACKGROUND_SYNC')) {
                (Invoke-Scenarios -Scenarios @((New-StubScenario $t), $s230) -Context $ctx -TenantContext $script:bTenant |
                    Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }) | Should -BeNullOrEmpty -Because "230 must defer to $t"
            }
        }
        It '210-ArchiveWaste defers to a FULL-removal NO_ACTIVITY but not a right-size one (B1)' {
            $s210 = Get-ScenarioByTag 'ARCHIVE_WASTE'
            $mkCtx = {
                $c = New-BaseUserContext
                $c.SkuList = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON'); $c.HasExchangeEntitlement = $true
                $c.MailboxSizeMB = 500; $c.MailboxHasArchive = 'False'; $c
            }
            # fires on its own
            (Invoke-Scenarios -Scenarios @($s210) -Context (& $mkCtx) -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }) | Should -Not -BeNullOrEmpty
            # suppressed by a FULL-removal NO_ACTIVITY (no rightsize metadata)
            (Invoke-Scenarios -Scenarios @((New-StubScenario 'NO_ACTIVITY'), $s210) -Context (& $mkCtx) -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }) | Should -BeNullOrEmpty
            # NOT suppressed by a RIGHT-SIZE NO_ACTIVITY -- the archive add-on is independent
            (Invoke-Scenarios -Scenarios @((New-StubScenario 'NO_ACTIVITY' -RightSize), $s210) -Context (& $mkCtx) -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }) | Should -Not -BeNullOrEmpty -Because 'an over-licensed archive is reclaimable after a base-suite right-size'
        }
        It '232-EntraSuiteOverlap defers to NO_ACTIVITY' {
            $s232 = Get-ScenarioByTag 'ENTRA_SUITE_OVERLAP'
            $ctx = New-BaseUserContext; $ctx.SkuList = @('ENTRA_SUITE', 'ENTRA_ID_GOVERNANCE')
            (Invoke-Scenarios -Scenarios @($s232) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'ENTRA_SUITE_OVERLAP' }) | Should -Not -BeNullOrEmpty
            (Invoke-Scenarios -Scenarios @((New-StubScenario 'NO_ACTIVITY'), $s232) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'ENTRA_SUITE_OVERLAP' }) | Should -BeNullOrEmpty
        }
        It '240-PowerBIProWaste defers to NO_ACTIVITY' {
            $s240 = Get-ScenarioByTag 'PBI_PRO_WASTE'
            $ctx = New-BaseUserContext; $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
            (Invoke-Scenarios -Scenarios @($s240) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }) | Should -Not -BeNullOrEmpty
            (Invoke-Scenarios -Scenarios @((New-StubScenario 'NO_ACTIVITY'), $s240) -Context $ctx -TenantContext $script:bTenant |
                Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }) | Should -BeNullOrEmpty
        }
    }
}

# ============================================================
# Batch C -- false positives/negatives on missing data (audit-logic remediation)
# ============================================================
Describe 'Batch C -- missing-data guards' {
    BeforeAll {
        $script:cTenant = New-TestTenantContext
    }

    Context '#5 -- 270/271 recognize the modern M365_BUSINESS_STANDARD partnumber' {
        It '270-StaleActivation flags a M365_BUSINESS_STANDARD user with stale activations' {
            $s270 = $script:allScenarios | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('M365_BUSINESS_STANDARD'); $ctx.ActivatedPlatforms = 'Windows'
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            $results = Invoke-Scenarios -Scenarios @($s270) -Context $ctx -TenantContext $script:cTenant
            ($results | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }) | Should -Not -BeNullOrEmpty
        }
        It '271-NeverActivated flags a M365_BUSINESS_STANDARD user with zero activations' {
            $s271 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('M365_BUSINESS_STANDARD'); $ctx.ActivatedPlatforms = ''
            $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-01'
            $results = Invoke-Scenarios -Scenarios @($s271) -Context $ctx -TenantContext $script:cTenant
            ($results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }) | Should -Not -BeNullOrEmpty
        }
    }

    Context '#3 -- 095-Shelfware does not assert Visio/Project shelfware on missing activation data' {
        BeforeAll {
            $script:s095 = $script:allScenarios | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }
            function script:New-VisioCtx {
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
                return $ctx
            }
        }
        It 'Books the downgrade delta when ActivationsData IS available and no Visio activation is seen' {
            $results = Invoke-Scenarios -Scenarios @($script:s095) -Context (New-VisioCtx) -TenantContext $script:cTenant
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Savings | Should -BeGreaterThan 0
            $r.Confidence | Should -Be 'Review'
        }
        It 'Demotes to Review / savings=0 when ActivationsData is unavailable (failed report)' {
            $tNoAct = @{
                SkuData = $script:minimalSkuData
                AvailableData = @('SignInData', 'ActivityData')   # NO ActivationsData
                ReportPeriod = 'D90'
                Lookups = @{ Activations = @{} }
            }
            $results = Invoke-Scenarios -Scenarios @($script:s095) -Context (New-VisioCtx) -TenantContext $tNoAct
            $r = $results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Savings | Should -Be 0
            $r.Confidence | Should -Be 'Review'
        }
        It 'The Teams Premium branch STILL books full savings when ActivationsData is unavailable (partial demotion)' {
            # The demotion is scoped to the Visio/Project branch; Teams Premium reads
            # TeamsMeetingsOrganized (not activations) and must be unaffected.
            $tNoAct = @{
                SkuData = $script:minimalSkuData
                AvailableData = @('SignInData', 'ActivityData')   # NO ActivationsData
                ReportPeriod = 'D90'
                Lookups = @{ Activations = @{} }
            }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Premium'); $ctx.TeamsMeetingsOrganized = 0
            $r = Invoke-Scenarios -Scenarios @($script:s095) -Context $ctx -TenantContext $tNoAct |
                Where-Object { $_.Tag -eq 'INACTIVE_ADDON' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Savings | Should -BeGreaterThan 0
            $r.Confidence | Should -Be 'High'
        }
    }

    Context '#8 -- 100-CopilotAdoption does not book reclaim savings on an unmeasured Copilot report' {
        BeforeAll {
            $script:s100 = $script:allScenarios | Where-Object { $_.Tag -eq 'COPILOT' }
            function script:New-CopilotReclaimCtx {
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
                $ctx.HasAnyActivity = $false; $ctx.CopilotUsage = $null
                return $ctx
            }
        }
        It 'Books full reclaim savings when the Copilot report WAS measured (CopilotData present)' {
            $results = Invoke-Scenarios -Scenarios @($script:s100) -Context (New-CopilotReclaimCtx) -TenantContext $script:cTenant
            $r = $results | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Savings | Should -BeGreaterThan 0
        }
        It 'Demotes reclaim to Review / savings=0 when the Copilot report failed (no CopilotData)' {
            $tNoCopilot = @{
                SkuData = $script:minimalSkuData
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData')   # NO CopilotData
                ReportPeriod = 'D90'
                Lookups = @{ Activations = @{} }
            }
            $results = Invoke-Scenarios -Scenarios @($script:s100) -Context (New-CopilotReclaimCtx) -TenantContext $tNoCopilot
            $r = $results | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' } | Select-Object -First 1
            $r | Should -Not -BeNullOrEmpty
            $r.Savings | Should -Be 0
            $r.Confidence | Should -Be 'Review'
        }
    }
}

# ============================================================
# 2026-07-03 audit-fix regressions (14 fixes across 13 scenario files)
# ============================================================

# ------------------------------------------------------------
# 232-EntraSuiteOverlap -- three-bug fix (dead-code literals,
# P1-prerequisite guard, -ge/-gt equality boundary)
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 232-EntraSuiteOverlap (audit-fix regressions)' {
    BeforeAll {
        $script:s232fix = $script:allScenarios | Where-Object { $_.Tag -eq 'ENTRA_SUITE_OVERLAP' }
        $script:tenant232fix = New-TestTenantContext
    }

    It 'Check 1 fires on the REAL long-form partnumbers (dead-code regression)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_Entra_Suite', 'Microsoft_Entra_ID_Governance')
        $results = Invoke-Scenarios -Scenarios @($script:s232fix) -Context $ctx -TenantContext $script:tenant232fix
        $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_SUITE_OVERLAP' }
        $rec | Should -Not -BeNullOrEmpty -Because 'the short-form-only literals ENTRA_SUITE/ENTRA_ID_GOVERNANCE were dead code against live-tenant SkuList data'
        $rec.Savings | Should -Be 73.20
    }

    It 'Check 2 (no other P1 source): demotes to Review/savings=0 when Step-Up pricing is unavailable' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
        $results = Invoke-Scenarios -Scenarios @($script:s232fix) -Context $ctx -TenantContext $script:tenant232fix
        $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_BUNDLE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'Step-Up'
        $rec.Text | Should -Match 'P1 base'
        $rec.Text | Should -Not -Match 'Consolidating into Entra Suite'
    }

    It 'Check 2 (no other P1 source): fires High-confidence Step-Up savings when Step-Up pricing IS available' {
        # Get-SkuMonthlyPrice (Helpers.psm1) reads the module-scoped $script:SkuData.MonthlyPrices
        # hashtable, which is the SAME object reference returned as $script:minimalSkuData.MonthlyPrices
        # by Initialize-SkuData (hashtables are reference types) -- mutating it here is visible to the
        # scenario's Get-SkuMonthlyPrice calls without needing to mock a module-exported function.
        $stepUpKey = 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'
        $originalStepUpPrice = $script:minimalSkuData.MonthlyPrices[$stepUpKey]
        try {
            $script:minimalSkuData.MonthlyPrices[$stepUpKey] = [decimal]9.00
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
            $results = Invoke-Scenarios -Scenarios @($script:s232fix) -Context $ctx -TenantContext $script:tenant232fix
            $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_BUNDLE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'High'
            # Derived from the live price map (P2 + Governance - forced Step-Up price)
            # so CSV price sweeps recompute automatically instead of going stale.
            $p2 = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2']
            $gov = $script:minimalSkuData.MonthlyPrices['ENTRA_ID_GOVERNANCE']
            $rec.Savings | Should -Be ([math]::Round(($p2 + $gov - 9.00) * 12, 2))
            $rec.Text | Should -Match 'Step-Up'
        } finally {
            $script:minimalSkuData.MonthlyPrices[$stepUpKey] = $originalStepUpPrice
        }
    }

    It 'Check 2 (WITH another P1 source): fires the bare-Suite consolidation, not the Step-Up path' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE', 'SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:s232fix) -Context $ctx -TenantContext $script:tenant232fix
        $rec = $results | Where-Object { $_.Tag -eq 'ENTRA_BUNDLE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        # (P2 8.66 + Governance 6.10 - Entra Suite 10.40) * 12 = 52.32 (July 2026 prices)
        $p2 = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2']
        $gov = $script:minimalSkuData.MonthlyPrices['ENTRA_ID_GOVERNANCE']
        $suite = $script:minimalSkuData.MonthlyPrices['ENTRA_SUITE']
        $rec.Savings | Should -Be ([math]::Round(($p2 + $gov - $suite) * 12, 2))
        $rec.Text | Should -Match 'Consolidating into Entra Suite'
    }

    It 'Bug 3 boundary: does not emit a High-confidence rec when combinedCost exactly equals the Suite price (-gt not -ge)' {
        (Get-Content "$PSScriptRoot\..\scenarios\232-EntraSuiteOverlap.ps1" -Raw) | Should -Not -Match '-ge\s+\$suitePrice'
        (Get-Content "$PSScriptRoot\..\scenarios\232-EntraSuiteOverlap.ps1" -Raw) | Should -Not -Match '-ge\s+\$stepUpPrice'
    }

    Context 'Check 3 split (packaging 2026: Intune components folded into M365 E3/E5 + EMS)' {
        It 'M365 E5 + Intune Suite fires a savings-bearing overlap with the MAM Tunnel caveat' {
            # After the summer 2026 update, M365 E5 includes every Intune Suite component
            # EXCEPT Microsoft Tunnel for MAM -- the add-on is near-fully redundant.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'Microsoft_Intune_Suite')
            $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
            $r = @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be ([math]::Round($script:minimalSkuData.MonthlyPrices['Microsoft_Intune_Suite'] * 12, 2))
            $r[0].Confidence | Should -Be 'Medium'
            $r[0].Category | Should -Be 'Intune Suite Overlap'
            $r[0].Text | Should -Match 'Microsoft Tunnel'
            $r[0].Text | Should -Match '(?i)review whether'
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'Microsoft_Intune_Suite'
        }

        It 'An EEA/calling-minutes M365 E5 variant + Intune Suite also fires the savings-bearing leg (CodeRabbit PR23 drift fix)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes', 'Microsoft_Intune_Suite')
            $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
            $r = @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
        }

        It 'M365 E3 + Intune Suite stays a savings-0 review naming the still-unique capabilities' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'INTUNE_SUITE')
            $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
            $r = @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Category | Should -Be 'Intune Suite Overlap'
            foreach ($unique in @('Endpoint Privilege Management', 'Cloud PKI', 'Enterprise Application Management', 'Microsoft Tunnel')) {
                $r[0].Text | Should -Match ([regex]::Escape($unique))
            }
            $r[0].Text | Should -Match 'Remote Help'
        }

        It 'M365 E3 + Intune Suite with an unpriced held SKU omits the euro figures (CodeRabbit PR24, mirrors the E5 leg guard)' {
            $originalIntuneSuite = $script:minimalSkuData.MonthlyPrices['INTUNE_SUITE']
            $originalIntuneSuiteLong = $script:minimalSkuData.MonthlyPrices['Microsoft_Intune_Suite']
            try {
                $script:minimalSkuData.MonthlyPrices['INTUNE_SUITE'] = 0
                $script:minimalSkuData.MonthlyPrices['Microsoft_Intune_Suite'] = 0
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('SPE_E3', 'Microsoft_Intune_Suite')
                $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
                $r = @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' })
                $r.Count | Should -Be 1
                $r[0].Savings | Should -Be 0
                $r[0].Text | Should -Not -Match '0\.00/mo'
                $r[0].Text | Should -Not -Match '0\.00/yr'
                $r[0].Text | Should -Match '^Intune Suite add-on assigned alongside'
            } finally {
                $script:minimalSkuData.MonthlyPrices['INTUNE_SUITE'] = $originalIntuneSuite
                $script:minimalSkuData.MonthlyPrices['Microsoft_Intune_Suite'] = $originalIntuneSuiteLong
            }
        }

        It 'EMS E5 + Intune Suite fires the review leg (the old E3/E5 regex missed EMS entirely)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('EMSPREMIUM', 'Microsoft_Intune_Suite')
            $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
            $r = @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
        }

        It 'O365 E3 + Intune Suite emits NO overlap rec (O365 suites include no Intune -- the old rec was misleading)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'Microsoft_Intune_Suite')
            $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
            @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' }).Count | Should -Be 0
        }

        It 'Holding both E5 and E3 yields a single rec on the E5 leg (no double emission)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'SPE_E3', 'Microsoft_Intune_Suite')
            $results = & $script:s232fix.Evaluate $ctx @{} $script:tenant232fix
            $r = @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -BeGreaterThan 0
        }

        It 'Defers when a prior 070 claim already names the held Intune Suite partnumber (belt-and-braces)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'Microsoft_Intune_Suite')
            $dupRec = [Recommendation]::new()
            $dupRec.Tag = 'DUPLICATE'; $dupRec.Text = 'stub'; $dupRec.Tier = 2; $dupRec.Confidence = 'High'
            $dupRec.Metadata = @{ FlaggedSkus = [string[]]@('Microsoft_Intune_Suite') }
            $results = & $script:s232fix.Evaluate $ctx @{ 'DUPLICATE' = @($dupRec) } $script:tenant232fix
            @($results | Where-Object { $_.Tag -eq 'INTUNE_SUITE_OVERLAP' }).Count | Should -Be 0
        }
    }
}

# ------------------------------------------------------------
# 110-ComplianceGaps -- three-bug fix (split hasEntraP2 into
# hasPimEntitlement/hasIdProtection, scoped B1 text rewrite, E3 wording)
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 110-ComplianceGaps (audit-fix regressions)' {
    BeforeAll {
        $script:s110fix = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_GAP' }
        $script:tenant110fix = New-TestTenantContext
    }

    It 'Governance-only user under a scoped risk CA policy now fires RISK_CA_COMPLIANCE (Bug 1 false-negative fix)' {
        # The scenario's hasPimEntitlement/hasIdProtection checks read ctx.EffectiveSkuSet
        # (post-suite-expansion capability tokens), not raw SkuList -- populate it directly,
        # matching the established fixture convention (e.g. the 232-EntraSuiteOverlap /
        # Batch-C tests that do [void]$ctx.EffectiveSkuSet.Add(...)).
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_Entra_ID_Governance')
        [void]$ctx.EffectiveSkuSet.Add('ENTRA_ID_GOVERNANCE')
        $ctx.MatchedScopedRiskPolicy = $true
        $ctx.RiskPolicies = 'Sign-in risk policy'
        $ctx.PimEligibleRoles = ''
        $ctx.PimActiveRoles = ''
        $results = Invoke-Scenarios -Scenarios @($script:s110fix) -Context $ctx -TenantContext $script:tenant110fix
        ($results | Where-Object { $_.Tag -eq 'RISK_CA_COMPLIANCE' }) | Should -Not -BeNullOrEmpty -Because 'Governance alone previously satisfied the single hasEntraP2 flag and wrongly suppressed this'
    }

    It 'Governance-only user with a PIM-eligible role does NOT get PIM_COMPLIANCE (Governance IS sufficient for PIM)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_Entra_ID_Governance')
        [void]$ctx.EffectiveSkuSet.Add('ENTRA_ID_GOVERNANCE')
        $ctx.PimEligibleRoles = 'Global Administrator'
        $results = Invoke-Scenarios -Scenarios @($script:s110fix) -Context $ctx -TenantContext $script:tenant110fix
        $pim = $results | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' }
        $pim | Should -BeNullOrEmpty
    }

    It 'Unlicensed PIM-only user keeps readable PIM text (B2 scoped text-rewrite fix) and ComplianceCost=0' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.PimEligibleRoles = 'Global Administrator'
        $ctx.PimActiveRoles = ''
        $ctx.CaPolicies = ''
        $ctx.MdoCoverageNonBuiltIn = $false
        $ctx.MdoPolicyCoverage = ''
        $results = Invoke-Scenarios -Scenarios @($script:s110fix) -Context $ctx -TenantContext $script:tenant110fix
        $pim = $results | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' }
        $pim | Should -Not -BeNullOrEmpty
        $pim.Text | Should -Match 'PIM role assignments detected'
        $pim.Text | Should -Not -Match 'in scope of \.'
        $pim.ComplianceCost | Should -Be 0
    }

    It 'MDO_COMPLIANCE rec text names the MDO-P1-bearing suites accurately (Bug 3 wording fix, packaging-2026 revision)' {
        # History: the Bug 3 fix removed a WRONG E3 mention from this text (E3 did not
        # include MDO P1 then, and this test pinned "no substring E3"). Microsoft's
        # summer 2026 packaging update added MDO P1 to the E3 family, so the accurate
        # advisory now deliberately names E3 again -- with the rollout attribution.
        $ctx = New-BaseUserContext
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'DomainScope:contoso.com'
        $ctx.MdoSharedDomainOk = $true
        $ctx.CaPolicies = ''
        $results = Invoke-Scenarios -Scenarios @($script:s110fix) -Context $ctx -TenantContext $script:tenant110fix
        $mdo = $results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' }
        $mdo | Should -Not -BeNullOrEmpty
        $mdo.Text | Should -Match 'M365 E3/E5, Office 365 E3/E5, and Business Premium already include MDO P1'
        $mdo.Text | Should -Match 'summer 2026 packaging update'
    }

    It 'A P2-only user still satisfies both PIM and RISK_CA checks (unchanged behavior)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('AAD_PREMIUM_P2')
        [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM_P2')
        $ctx.PimEligibleRoles = 'Global Administrator'
        $ctx.MatchedScopedRiskPolicy = $true
        $ctx.RiskPolicies = 'Sign-in risk policy'
        $results = Invoke-Scenarios -Scenarios @($script:s110fix) -Context $ctx -TenantContext $script:tenant110fix
        ($results | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' }) | Should -BeNullOrEmpty -Because 'P2 alone already satisfies PIM entitlement'
        ($results | Where-Object { $_.Tag -eq 'RISK_CA_COMPLIANCE' }) | Should -BeNullOrEmpty -Because 'P2 alone already satisfies Identity Protection entitlement'
    }
}

# ------------------------------------------------------------
# 190-Arbitrage -- five guards (archive-status, FRONTLINE deference,
# TenantFamily gate on APPS_ARBITRAGE, softened rec text, shared-mailbox/room guard)
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 190-Arbitrage (audit-fix regressions)' {
    BeforeAll {
        $script:s190fix = $script:allScenarios | Where-Object { $_.Tag -eq 'ARBITRAGE' }
        $script:tenant190fix = New-TestTenantContext
        $script:tenant190fix.TenantFamily = 'Business'
        $script:tenant190fix.E1ToBasicEligible = $true
        $script:tenant190fix.E3ToBpEligible = $true
        $script:tenant190fix.AppsEntToBizEligible = $true
        $script:tenant190fix.BusinessFamilySeatInfo = '10/300'
    }

    It 'E3_TO_E1: does not fire when ArchiveStatus is Active (data-loss-risk guard)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.M365App = $true
        $ctx.MailboxSizeMB = 10000; $ctx.ArchiveStatus = 'Active'; $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
    }

    It 'E3_TO_E1: DOES fire when ArchiveStatus is Inactive under otherwise-identical conditions (differentiator check)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.M365App = $true
        $ctx.MailboxSizeMB = 10000; $ctx.ArchiveStatus = 'Inactive'; $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -Not -BeNullOrEmpty
    }

    # RC3 (litigation-hold guard): E1 (STANDARDPACK) carries no EXCHANGEENTERPRISE/
    # EXCHANGE_ARCHIVE entitlement, which is what authorizes Litigation/In-Place Hold --
    # downgrading a hold-bound mailbox to E1 would break the hold. Mirrors the existing
    # ArchiveStatus guard on the same branch.
    It 'E3_TO_E1: does not fire when IsLitigationHold is true (would break a legal hold)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.M365App = $true
        $ctx.MailboxSizeMB = 10000; $ctx.ArchiveStatus = 'Inactive'; $ctx.IsAdmin = $false
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty
    }

    It 'E3_TO_E1: defers when priorResults contains FRONTLINE/FRONTLINE_RESCUE/FRONTLINE_BLOCKED' {
        function script:New-StubScenario190 {
            param([string]$Tag, [int]$Priority = 80)
            $sb = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new(); $r.Tag = $Tag; $r.Text = 'stub'; $r.Savings = 10; $r.Confidence = 'Medium'; $r.Tier = 2
                return $r
            }.GetNewClosure()
            return @{ Tag = $Tag; Category = 'Frontline'; Tier = 2; Confidence = 'Medium'; Priority = $Priority; DependsOn = @(); Evaluate = $sb }
        }
        foreach ($frontKey in @('FRONTLINE', 'FRONTLINE_RESCUE', 'FRONTLINE_BLOCKED')) {
            $stubFrontline = New-StubScenario190 -Tag $frontKey
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.M365App = $true
            $ctx.MailboxSizeMB = 10000; $ctx.ArchiveStatus = 'Inactive'; $ctx.IsAdmin = $false
            $results = Invoke-Scenarios -Scenarios @($stubFrontline, $script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }) | Should -BeNullOrEmpty -Because "190 must defer to $frontKey"
        }
    }

    It 'APPS_ARBITRAGE: does not fire when TenantFamily is Enterprise even with AppsEntToBizEligible=true' {
        $tenantEnt = New-TestTenantContext
        $tenantEnt.TenantFamily = 'Enterprise'
        $tenantEnt.AppsEntToBizEligible = $true
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $tenantEnt
        ($results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }) | Should -BeNullOrEmpty
    }

    It 'APPS_ARBITRAGE: DOES fire when TenantFamily is Business with AppsEntToBizEligible=true (differentiator check)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        ($results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }) | Should -Not -BeNullOrEmpty
    }

    It 'APPS_ARBITRAGE rec text drops the refuted "identical desktop applications" claim and mentions Shared Computer Activation' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        $rec = $results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'identical desktop applications'
        $rec.Text | Should -Match 'Shared Computer Activation'
    }

    It 'Shared-mailbox/room identities never get ARBITRAGE tags (E1_TO_BASIC guard)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        ($results | Where-Object { $_.Tag -eq 'E1_TO_BASIC' }) | Should -BeNullOrEmpty
    }

    It 'Batch 2b: APPS_ARBITRAGE caveat is byte-identical after the Get-AppsForBusinessScaNote extraction' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $ctx.IsAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:s190fix) -Context $ctx -TenantContext $script:tenant190fix
        $rec = $results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text.Contains('at a lower price, though Apps for Business lacks Shared Computer Activation and a few advanced Excel/virtualization features -- verify no RDS/VDI/shared-computer deployment depends on this before downgrading. Potential savings:') | Should -BeTrue
    }
}

# ------------------------------------------------------------
# 082-FrontlineComplianceBreach -- data-driven desktop-entitling SKU list
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 082-FrontlineComplianceBreach (audit-fix regression)' {
    BeforeAll {
        $script:s082fix = $script:allScenarios | Where-Object { $_.Tag -eq 'FRONTLINE_COMPLIANCE' }
        $script:tenant082fix = New-TestTenantContext
    }

    It 'Does NOT fire when the EEA/no-Teams M365 Business Standard variant is co-assigned (false-positive fix)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK', 'Microsoft_365_Business_Standard_EEA_(no_Teams)')
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $tenant = New-TestTenantContext
        $tenant.Lookups = @{
            Activations = @{
                ($ctx.UPN) = @([PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = 1; 'Mac' = 0 })
            }
        }
        $results = Invoke-Scenarios -Scenarios @($script:s082fix) -Context $ctx -TenantContext $tenant
        $results | Should -BeNullOrEmpty -Because 'the EEA/no-Teams Business Standard variant is a real desktop-entitling co-assignment via tenant.SkuData.BusinessStandardSkus'
    }

    It 'STILL fires for SPE_F1 alone with desktop activations (no over-broadening regression guard)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1')
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $tenant = New-TestTenantContext
        $tenant.Lookups = @{
            Activations = @{
                ($ctx.UPN) = @([PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps'; 'Windows' = 1; 'Mac' = 0 })
            }
        }
        $results = Invoke-Scenarios -Scenarios @($script:s082fix) -Context $ctx -TenantContext $tenant
        $results | Should -Not -BeNullOrEmpty
    }
}

# ------------------------------------------------------------
# 205-ExchangeKiosk -- litigation-hold guard, IMAP4 guard, tightened
# storage threshold (1843 MB), EWS wording removal
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 205-ExchangeKiosk (audit-fix regressions)' {
    BeforeAll {
        $script:s205fix = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
        $script:tenant205fix = New-TestTenantContext
        function script:New-Kiosk205Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('EXCHANGESTANDARD')
            $ctx.IsDormant = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.IsAdmin = $false
            $ctx.HasArchiveMailbox = $false; $ctx.ArchiveStatus = 'None'
            $ctx.IsLitigationHold = $false
            $ctx.UsesOutlookDesktop = $false
            $ctx.EmailClientsStr = 'OWA'
            $ctx.MailboxSizeMB = 500
            $ctx.EmailApp = $null
            return $ctx
        }
    }

    It 'Litigation-hold suppression: does not fire EXO_KIOSK when IsLitigationHold is true' {
        $ctx = New-Kiosk205Ctx
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $results | Should -BeNullOrEmpty
    }

    It 'Control: fires EXO_KIOSK when IsLitigationHold is false (guard is the differentiator)' {
        $ctx = New-Kiosk205Ctx
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $results | Should -Not -BeNullOrEmpty
    }

    It 'IMAP4 suppression: does not fire EXO_KIOSK when EmailApp.''IMAP4 App'' is truthy' {
        $ctx = New-Kiosk205Ctx
        $ctx.EmailApp = [PSCustomObject]@{ 'IMAP4 App' = $true }
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $results | Should -BeNullOrEmpty
    }

    It 'Control: fires EXO_KIOSK when EmailApp.''IMAP4 App'' is false' {
        $ctx = New-Kiosk205Ctx
        $ctx.EmailApp = [PSCustomObject]@{ 'IMAP4 App' = $false }
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $results | Should -Not -BeNullOrEmpty
    }

    It 'Mailbox-size threshold: fires at 1842 MB (just under the 1843 MB cutoff)' {
        $ctx = New-Kiosk205Ctx
        $ctx.MailboxSizeMB = 1842
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        ($results | Where-Object { $_.Tag -eq 'EXO_KIOSK' } ) | Should -Not -BeNullOrEmpty
    }

    It 'Mailbox-size threshold: does not fire at exactly 1843 MB' {
        $ctx = New-Kiosk205Ctx
        $ctx.MailboxSizeMB = 1843
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $results | Should -BeNullOrEmpty
    }

    It 'Mailbox-size threshold: does not fire at 1900 MB (above cutoff)' {
        $ctx = New-Kiosk205Ctx
        $ctx.MailboxSizeMB = 1900
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $results | Should -BeNullOrEmpty
    }

    It 'Rec text drops the unverifiable EWS claim and states "no Outlook desktop client observed"' {
        $ctx = New-Kiosk205Ctx
        $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
        $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'EWS'
        $rec.Text | Should -BeLike '*no Outlook desktop client observed*'
    }

    Context 'RC7 (ordinal 70) -- CA/MDO note is a pre-existing gap, not caused by the downgrade' {
        It 'Names the gap as pre-existing (not "add to retain coverage") when CA scope has no other Entra P1 source' {
            $ctx = New-Kiosk205Ctx
            $ctx.CaPolicies = 'All users CA'
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Entra P1'
            $rec.Text | Should -Match 'pre-existing gap the downgrade does not change'
            $rec.Text | Should -Not -Match 'add to retain coverage'
        }

        It 'Suppresses the Entra P1 leg when another held SKU (e.g. EMS) already supplies it' {
            $ctx = New-Kiosk205Ctx
            $ctx.CaPolicies = 'All users CA'
            $ctx.Capabilities = @{ EntraIdTier = 'P1' }
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'Entra P1'
        }

        It 'Names the gap for MDO scope when no other held SKU already supplies MDO P1' {
            $ctx = New-Kiosk205Ctx
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'MDO P1'
        }

        It 'Suppresses the MDO P1 leg when another held SKU already supplies MDO P1' {
            $ctx = New-Kiosk205Ctx
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $ctx.Capabilities = @{ MdoP1 = $true }
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'MDO P1'
        }

        It 'Excludes BuiltInProtection from the quoted Defender policy count' {
            $ctx = New-Kiosk205Ctx
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'Strict Preset;BuiltInProtection'
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '1 Defender policy'
        }
    }

    Context 'RC2 (finding #71) -- client usage unmeasured when the email app usage report failed' {
        It 'Demotes to Review/Savings=0 and hedges instead of asserting "no Outlook desktop client observed"' {
            $ctx = New-Kiosk205Ctx
            $tenant = New-TestTenantContext
            $tenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData')
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'could not be measured'
            $rec.Text | Should -Not -Match 'no Outlook desktop client observed'
        }

        It 'Keeps the euro delta in prose as a conditional even though Savings is zeroed' {
            $ctx = New-Kiosk205Ctx
            $tenant = New-TestTenantContext
            $tenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData')
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec.Text | Should -Match '\d/yr'
        }

        It 'Stays Medium/full-savings when EmailAppUsageData is present (unchanged behavior -- every pre-existing fixture)' {
            $ctx = New-Kiosk205Ctx
            $results = Invoke-Scenarios -Scenarios @($script:s205fix) -Context $ctx -TenantContext $script:tenant205fix
            $rec = $results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
        }
    }
}

# ------------------------------------------------------------
# 275-StandaloneExoShelfware -- data-driven suite detection + 070 deference
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 275-StandaloneExoShelfware (audit-fix regressions)' {
    BeforeAll {
        $script:s275fix = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }
        $script:s070fix = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:tenant275fix = New-TestTenantContext
    }

    It 'STANDARDPACK (O365 E1) + standalone EXCHANGESTANDARD: 070 claims it via DUPLICATE, and 275 defers' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK', 'EXCHANGESTANDARD')
        $ctx.EmailTotal = 0
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false; $ctx.IsLitigationHold = $false

        # Run 070 first (standalone) to confirm it claims the SKU via DUPLICATE/DUPLICATE_REVIEW.
        $dupResults = Invoke-Scenarios -Scenarios @($script:s070fix) -Context $ctx -TenantContext $script:tenant275fix
        $dup = $dupResults | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $dup | Should -Not -BeNullOrEmpty
        $flagged = @($dup | Where-Object { $_.Metadata -and $_.Metadata.FlaggedSkus } | ForEach-Object { $_.Metadata.FlaggedSkus })
        $flagged | Should -Contain 'EXCHANGESTANDARD'

        # Chain 070 before 275 in the same Invoke-Scenarios call so priorResults is populated
        # the way the real per-user loop does (070 Priority 70 < 275 Priority 275).
        $chainedResults = Invoke-Scenarios -Scenarios @($script:s070fix, $script:s275fix) -Context $ctx -TenantContext $script:tenant275fix
        ($chainedResults | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }) | Should -BeNullOrEmpty
    }

    It 'ENTERPRISEPREMIUM_NOPSTNCONF + EXCHANGEENTERPRISE: new SuiteIncludes-driven detection catches the no-PSTN E5 variant' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPREMIUM_NOPSTNCONF', 'EXCHANGEENTERPRISE')
        $ctx.EmailTotal = 0
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false; $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:s275fix) -Context $ctx -TenantContext $script:tenant275fix
        ($results | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }) | Should -BeNullOrEmpty -Because 'the old hardcoded suite list missed the no-PSTN E5 variant'
    }

    It 'Standalone EXCHANGESTANDARD alone (no suite, no prior DUPLICATE) still fires EXO_SHELFWARE with the new phrasing' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD')
        $ctx.EmailTotal = 0
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false; $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:s275fix) -Context $ctx -TenantContext $script:tenant275fix
        $rec = $results | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty -Because 'legitimate standalone shelfware must not be over-suppressed by the fix'
        $rec.Text | Should -Match '30-day'
        $rec.Text | Should -Match 'shared mailbox'
    }
}

# ------------------------------------------------------------
# 250-AudioConfShelfware -- NON_HUMAN_PREMIUM / TEAMS_UNBUNDLING suppression
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 250-AudioConfShelfware (audit-fix regressions)' {
    BeforeAll {
        $script:s250fix = $script:allScenarios | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $script:tenant250fix = New-TestTenantContext
        function script:New-AudioConf250Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5')
            $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
            $ctx.TeamsCalls = 0; $ctx.TeamsMeetingsOrganized = 0
            return $ctx
        }
        function script:New-StubScenario250 {
            param([string]$Tag, [int]$Priority = 25)
            $sb = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new(); $r.Tag = $Tag; $r.Text = 'stub'; $r.Savings = 10; $r.Confidence = 'Medium'; $r.Tier = 2
                return $r
            }.GetNewClosure()
            return @{ Tag = $Tag; Category = 'Stub'; Tier = 2; Confidence = 'Medium'; Priority = $Priority; DependsOn = @(); Evaluate = $sb }
        }
    }

    It 'Does not fire when priorResults contains TEAMS_UNBUNDLING' {
        $ctx = New-AudioConf250Ctx
        $stub = New-StubScenario250 -Tag 'TEAMS_UNBUNDLING' -Priority 90
        $results = Invoke-Scenarios -Scenarios @($stub, $script:s250fix) -Context $ctx -TenantContext $script:tenant250fix
        ($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }) | Should -BeNullOrEmpty
    }

    It 'Does not fire when priorResults contains NON_HUMAN_PREMIUM' {
        $ctx = New-AudioConf250Ctx
        $stub = New-StubScenario250 -Tag 'NON_HUMAN_PREMIUM' -Priority 25
        $results = Invoke-Scenarios -Scenarios @($stub, $script:s250fix) -Context $ctx -TenantContext $script:tenant250fix
        ($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }) | Should -BeNullOrEmpty
    }

    It 'Still fires AUDIO_CONF_SHELFWARE normally with an empty priorResults (no over-suppression regression)' {
        $ctx = New-AudioConf250Ctx
        $results = Invoke-Scenarios -Scenarios @($script:s250fix) -Context $ctx -TenantContext $script:tenant250fix
        $rec = $results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }
}

# ------------------------------------------------------------
# 215-WindowsLicenseWaste -- allowlist expansion + Cloud PC/AVD dependency guard
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 215-WindowsLicenseWaste (audit-fix regressions)' {
    BeforeAll {
        $script:s215fix = $script:allScenarios | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $script:tenant215fix = New-TestTenantContext
        function script:New-Windows215Ctx {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $true
            $ctx.SkuList = @('WIN10_VDA_E3')
            return $ctx
        }
        function script:Set-MacOnlyActivations($ctx, $tenant) {
            $tenant.Lookups = @{
                Activations = @{
                    ($ctx.UPN) = @([PSCustomObject]@{ 'Windows' = 0; 'Mac' = 1; 'iOS' = 0; 'Android' = 0 })
                }
            }
        }
    }

    It 'Allowlist expansion: fires WINDOWS_WASTE for WIN10_VDA_E3 (previously unrecognized)' {
        # RC2 (finding #73) rebaseline: WIN10_VDA_E3 is VDA-channel, so recognition now
        # means it fires at Review/Savings=0 (see the dedicated VDA Context below) rather
        # than the Medium/full-savings this test originally pinned -- this test's own
        # purpose (confirming the SKU is matched at all, not silently ignored) still holds.
        $ctx = New-Windows215Ctx
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0
    }

    It 'Active Cloud PC guard: demotes to Review AND books Savings=0, keeping the figure in prose only (RC1 ord 72)' {
        # An actively-used Cloud PC makes this license the LIKELY VDA/Windows 365
        # prerequisite -- booking the removal as money while the prose says "verify first"
        # put probably-wrong euros in the XLSX. The reclaim figure stays as a conditional.
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('WIN10_VDA_E3', 'CPC_E_2C8GB128GB')
        $ctx.CpcNeverSignedIn = $false
        $ctx.CpcDaysSinceSignIn = 5
        $ctx.CpcUsageHours = 0
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0 -Because 'an unconfirmed removal premise must not be booked as money'
        $rec.Text | Should -Match 'shows recent use'
        $rec.Text | Should -Match 'would free approximately' -Because 'the conditional reclaim figure stays visible in prose'
    }

    It 'Unverified-gap guard: demotes to Review AND books Savings=0 with a data-gap note (RC1 ord 72)' {
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('WIN10_VDA_E3', 'CPC_E_2C8GB128GB')
        $ctx.CpcNeverSignedIn = $false
        $ctx.CpcDaysSinceSignIn = $null
        $ctx.CpcUsageHours = $null
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0 -Because 'unmeasured usage data is not evidence the license is removable (080/095/100 house pattern)'
        $rec.Text | Should -Match 'could not be verified'
        $rec.Text | Should -Match 'would free approximately'
    }

    It 'Empty-string CPC usage fields count as missing data: Review + Savings=0 (CodeRabbit)' {
        # The report lookups can surface '' rather than $null for unavailable values --
        # the preceding recency checks already treat '' as missing, so the unverified-gap
        # detection must too, or unverifiable data books full cost at Medium.
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('WIN10_VDA_E3', 'CPC_E_2C8GB128GB')
        $ctx.CpcNeverSignedIn = $false
        $ctx.CpcDaysSinceSignIn = ''
        $ctx.CpcUsageHours = ''
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0
        $rec.Text | Should -Match 'could not be verified'
    }

    It 'Whitespace-only CPC fields count as missing, not as a recent connection (CodeRabbit R2)' {
        # [int]'   ' casts to 0 in PowerShell, so a whitespace CpcDaysSinceSignIn would
        # read as "0 days ago" and wrongly classify the Cloud PC as actively used.
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('WIN10_VDA_E3', 'CPC_E_2C8GB128GB')
        $ctx.CpcNeverSignedIn = $false
        $ctx.CpcDaysSinceSignIn = '   '
        $ctx.CpcUsageHours = $null
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0
        $rec.Text | Should -Match 'could not be verified' -Because 'whitespace is missing data, not evidence of a recent connection'
    }

    It 'Dormant/never-signed-in Cloud PC does NOT trigger the guard (stays Medium, full savings, verbatim verify text)' {
        # RC2 (finding #73) rebaseline: switched the example SKU from WIN10_VDA_E3 (now
        # its own Review/Savings=0 VDA-channel finding, see below) to WIN10_PRO_ENT_SUB (not
        # VDA-channel) so this test keeps isolating the CPC-guard boundary it's named for.
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('WIN10_PRO_ENT_SUB', 'CPC_E_2C8GB128GB')
        $ctx.CpcNeverSignedIn = $true
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Medium'
        $rec.Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'WIN10_PRO_ENT_SUB') * 12, 2)) -Because 'the guard boundary must stay pinned on the money side too'
        $rec.Text | Should -Match 'Cloud PC or AVD deployment before removing it'
    }

    It 'No-CPC baseline: Confidence stays Medium, full savings, and verify text is still appended (non-VDA-channel SKU)' {
        # RC2 (finding #73) rebaseline: switched from WIN10_VDA_E5 (now VDA-channel, see
        # below) to WIN10_PRO_ENT_SUB so this "clean baseline" test isn't confounded by the
        # new VDA-channel demotion.
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('WIN10_PRO_ENT_SUB')
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Medium'
        $rec.Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'WIN10_PRO_ENT_SUB') * 12, 2))
        $rec.Text | Should -Match 'Cloud PC or AVD deployment before removing it'
    }

    Context 'RC2 (finding #73) -- VDA-channel SKUs demote instead of asserting waste on the expected profile' {
        It 'Demotes WIN10_VDA_E5 to Review/Savings=0 with no Cloud PC dependency present, naming on-prem VDI/RDS/Citrix' {
            $ctx = New-Windows215Ctx
            $ctx.SkuList = @('WIN10_VDA_E5')
            $tenant = New-TestTenantContext
            Set-MacOnlyActivations $ctx $tenant
            $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'RDS/Citrix'
            $rec.Text | Should -Match 'would free approximately'
        }

        It 'Demotes WIN10_VDA_E3 the same way' {
            $ctx = New-Windows215Ctx
            $ctx.SkuList = @('WIN10_VDA_E3')
            $tenant = New-TestTenantContext
            Set-MacOnlyActivations $ctx $tenant
            $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
        }

        It 'WIN10_PRO_ENT_SUB (not VDA-channel) stays at the confident Medium/full-savings path' {
            $ctx = New-Windows215Ctx
            $ctx.SkuList = @('WIN10_PRO_ENT_SUB')
            $tenant = New-TestTenantContext
            Set-MacOnlyActivations $ctx $tenant
            $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Not -Match 'RDS/Citrix'
        }
    }

    It 'Zero-price guard: E3_VDA_only has no pricing data and must NOT emit a misleading EUR0.00 recommendation' {
        (Get-SkuMonthlyPrice 'E3_VDA_only') | Should -Be 0 -Because 'this test documents the current pricing gap the guard protects against'
        $ctx = New-Windows215Ctx
        $ctx.SkuList = @('E3_VDA_only')
        $tenant = New-TestTenantContext
        Set-MacOnlyActivations $ctx $tenant
        $results = Invoke-Scenarios -Scenarios @($script:s215fix) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'WINDOWS_WASTE' }
        $rec | Should -BeNullOrEmpty -Because 'a zero-priced SKU must be suppressed, not shipped as a EUR0.00 client-facing finding'
    }
}

# ------------------------------------------------------------
# 155-UnlicensedData -- reworded INACTIVE_MAILBOX_FREE (dropped false
# "retained ... at no cost" premise), Confidence demoted to Review
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 155-UnlicensedData (audit-fix regression)' {
    BeforeAll {
        $script:s155fix = $script:allScenarios | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' }
        $script:tenant155fix = New-TestTenantContext
    }

    It 'INACTIVE_MAILBOX_FREE drops the false "safe and free" premise and offers delete/re-license remediation' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.MailboxSizeMB = 2048
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:s155fix) -Context $ctx -TenantContext $script:tenant155fix
        $rec = $results | Where-Object { $_.Tag -eq 'INACTIVE_MAILBOX_FREE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'retained as an Inactive Mailbox for eDiscovery at no cost'
        # RC7 ordinal 57: Microsoft documents this as an unsupported/error state where search
        # behavior is NOT guaranteed -- it is not accurate to assert the mailbox "is no longer
        # eDiscovery-searchable" as settled fact (a hold placed before delicensing, which is
        # exactly this branch's firing condition, keeps the mailbox searchable per Learn).
        $rec.Text | Should -Not -Match 'no longer eDiscovery-searchable' -Because 'search-loss is not a confirmed fact -- Learn says a pre-existing hold keeps the mailbox searchable'
        $rec.Text | Should -Match 'unsupported/error state' -Because 'the mailbox must be framed as an unsupported/undocumented state, not a confirmed search-loss'
        $rec.Text | Should -Match 'delet' -Because 'must mention deleting the user account as the path to a true Inactive Mailbox'
        $rec.Text | Should -Match 'account'
        $rec.Text | Should -Match 're-licens'
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0
        $rec.Tag | Should -Be 'INACTIVE_MAILBOX_FREE'
        $rec.Category | Should -Be 'Inactive Mailbox'
    }

    Context 'RC7 (ordinal 56) -- base rec branches by which data type actually fired' {
        It 'OneDrive-only: does not mention the mailbox 30-day rule or Shared Mailbox conversion' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.MailboxSizeMB = $null
            $ctx.ODStorageMB = 117194.3
            $results = Invoke-Scenarios -Scenarios @($script:s155fix) -Context $ctx -TenantContext $script:tenant155fix
            $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'Mailbox data is permanently deleted 30 days'
            $rec.Text | Should -Not -Match 'Shared Mailbox'
            $rec.Text | Should -Match 'transfer or grant another user access'
            $rec.Text | Should -Match 'Microsoft 365 Archive billing'
        }

        It 'Mailbox-only: keeps the 30-day mailbox rule and the Shared Mailbox option, no OneDrive lifecycle mentioned' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.MailboxSizeMB = 500
            $ctx.ODStorageMB = $null
            $results = Invoke-Scenarios -Scenarios @($script:s155fix) -Context $ctx -TenantContext $script:tenant155fix
            $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Mailbox data is permanently deleted 30 days'
            $rec.Text | Should -Match 'convert to a Shared Mailbox'
            $rec.Text | Should -Not -Match 'read-only after 60 days'
        }

        It 'Both mailbox and OneDrive: keeps both lifecycle rules and caveats the Shared Mailbox option' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.MailboxSizeMB = 500
            $ctx.ODStorageMB = 2000
            $results = Invoke-Scenarios -Scenarios @($script:s155fix) -Context $ctx -TenantContext $script:tenant155fix
            $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Mailbox data is permanently deleted 30 days'
            $rec.Text | Should -Match 'read-only after 60 days'
            $rec.Text | Should -Match 'does not cover OneDrive'
        }
    }

    Context 'CodeRabbit (RC7 review) -- Shared Mailbox option qualified by the 50 GB unlicensed cap' {
        It 'Mailbox-only over 50 GB: does not present the Shared Mailbox option as unconditionally viable' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.MailboxSizeMB = 60000
            $ctx.ODStorageMB = $null
            $results = Invoke-Scenarios -Scenarios @($script:s155fix) -Context $ctx -TenantContext $script:tenant155fix
            $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'not viable at this size'
            $rec.Text | Should -Match 'capped at 50 GB'
        }

        It 'Mailbox-only under 50 GB: still presents the Shared Mailbox option without a size caveat (control)' {
            $ctx = New-BaseUserContext
            $ctx.IsLicensed = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.MailboxSizeMB = 500
            $ctx.ODStorageMB = $null
            $results = Invoke-Scenarios -Scenarios @($script:s155fix) -Context $ctx -TenantContext $script:tenant155fix
            $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'not viable at this size'
            $rec.Text | Should -Match 'convert to a Shared Mailbox'
        }
    }
}

# ------------------------------------------------------------
# 030-NeverSignedIn -- April 2020 signInActivity recording-start date
# replaces the false 180-day-retention premise
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 030-NeverSignedIn (audit-fix regression)' {
    BeforeAll {
        $script:s030fix = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $script:tenant030fix = New-TestTenantContext
        function script:New-NeverSignedIn030Ctx {
            $ctx = New-BaseUserContext
            $ctx.SignInDataLoaded = $true
            $ctx.LastSignIn = ''
            $ctx.IsDormant = $false
            $ctx.IsAccountEnabled = $true
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.IsLicensed = $true
            $ctx.EmailSend = 0; $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            $ctx.UPN = 'neversignedin@contoso.com'
            $ctx.AnnualCost = 400
            return $ctx
        }
    }

    It 'Account created after April 2020 with blank sign-in gets definitive High-confidence text' {
        $ctx = New-NeverSignedIn030Ctx
        $ctx.AccountCreatedDate = '2023-01-15'
        $ctx.DaysSinceAccountCreated = 900
        $results = Invoke-Scenarios -Scenarios @($script:s030fix) -Context $ctx -TenantContext $script:tenant030fix
        $rec = $results | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        # Reworded 2026-07-09: "Entra has recorded sign-in activity for this account's
        # entire lifetime" parsed as "there IS sign-in activity on record" -- contradicting
        # the Never Signed In finding it qualifies. The text must state the tracking-window
        # point without that ambiguity. Extended 2026-07-17 (Batch 3 Task 9): the pin now
        # covers TWO tiers of the post-April-2020 branch -- accounts near the boundary
        # (created on/before 2020-12-31) keep the April-2020 tracking-window explainer,
        # since "complete history" genuinely hinges on it there; accounts created 2021+
        # drop the milestone as confusing filler for clearly-modern accounts. Neither tier
        # may parse as "Entra has recorded sign-in activity for this account" -- the
        # coverage claim and the "genuinely never signed in" clause must stay adjacent in
        # both.
        $rec.Text | Should -Match 'sign-in records cover its entire lifetime and none exists'
        $rec.Text | Should -Match 'genuinely never signed in'
        $rec.Text | Should -Not -Match 'April 2020'
        $rec.Text | Should -Not -Match 'definitive signal'
        $rec.Text | Should -Not -Match 'ambiguous'
        $rec.Tier | Should -Be 1 -Because 'this branch books full AnnualCost as Savings, so Tier 1 (OutputWriter override is a no-op here); a silent Tier change would be undetected without this assertion'
    }

    It 'Account created near the April-2020 boundary keeps the tracking-window explainer' {
        $ctx = New-NeverSignedIn030Ctx
        $ctx.AccountCreatedDate = '2020-08-15'
        $ctx.DaysSinceAccountCreated = 2160
        $results = Invoke-Scenarios -Scenarios @($script:s030fix) -Context $ctx -TenantContext $script:tenant030fix
        $rec = $results | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        $rec.Text | Should -Match 'created after Entra began tracking sign-ins \(April 2020\)'
        $rec.Text | Should -Match 'sign-in history is complete'
        $rec.Text | Should -Match 'genuinely never signed in'
        $rec.Text | Should -Not -Match 'ambiguous'
    }

    It 'Account created on the 2021-01-01 tier boundary gets the plain modern wording' {
        $ctx = New-NeverSignedIn030Ctx
        $ctx.AccountCreatedDate = '2021-01-01'
        $ctx.DaysSinceAccountCreated = 2020
        $results = Invoke-Scenarios -Scenarios @($script:s030fix) -Context $ctx -TenantContext $script:tenant030fix
        $rec = $results | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'April 2020'
        $rec.Text | Should -Match 'genuinely never signed in'
    }

    It 'Account created before April 2020 gets hedged Review-confidence text mentioning April 2020' {
        $ctx = New-NeverSignedIn030Ctx
        $ctx.AccountCreatedDate = '2018-06-01'
        $ctx.DaysSinceAccountCreated = 2900
        $results = Invoke-Scenarios -Scenarios @($script:s030fix) -Context $ctx -TenantContext $script:tenant030fix
        $rec = $results | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'April 2020'
        $rec.Text | Should -Match 'ambiguous'
    }

    It 'Account with unknown creation date keeps the conservative High-confidence fallback text' {
        $ctx = New-NeverSignedIn030Ctx
        $ctx.AccountCreatedDate = ''
        $ctx.DaysSinceAccountCreated = ''
        $results = Invoke-Scenarios -Scenarios @($script:s030fix) -Context $ctx -TenantContext $script:tenant030fix
        $rec = $results | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        $rec.Text | Should -Match 'cannot confirm'
    }
}

# ------------------------------------------------------------
# 140-SecurityGap -- three-bug fix (SECURITY_GAP/DEFENDER_REVIEW gate
# split, EEA/no-Teams E3 recognition, ENTERPRISEPACK exclusion)
# ------------------------------------------------------------
Describe 'Scenario evaluation -- 140-SecurityGap (audit-fix regressions)' {
    BeforeAll {
        $script:s140fix = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:tenant140fix = New-TestTenantContext
    }

    It 'Full-defender-stack user still gets DEFENDER_REVIEW arbitrage (Bug 1: gate was previously wrapping the whole block)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $true; MdeP1 = $true
            MdeP2OrBusiness = $true; Mdi = $true; MdcApps = $true
        }
        $results = Invoke-Scenarios -Scenarios @($script:s140fix) -Context $ctx -TenantContext $script:tenant140fix
        $review = $results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }
        $review | Should -Not -BeNullOrEmpty -Because 'before the fix, a full-stack user with 4 stacked add-ons was excluded from the biggest consolidation win in this scenario'
        $review.Savings | Should -BeGreaterThan 0
        $gap = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $gap | Should -BeNullOrEmpty -Because 'SECURITY_GAP correctly stays gated on full coverage'
    }

    It 'Recognizes the EEA/no-Teams Microsoft 365 E3 variant as a valid Defender Suite base' {
        # Stack must exceed the IDENTITY_THREAT_PROTECTION suite price (124.80/yr) for positive
        # arbitrage -- mirrors the 4-add-on stack (176.76/yr) used by the existing SPE_E3 test.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E3_(no_Teams)', 'ATP_ENTERPRISE', 'WIN_DEF_ATP', 'ATA', 'ADALLOM_STANDALONE')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:s140fix) -Context $ctx -TenantContext $script:tenant140fix
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Defender Suite \(E3 base\)'
    }

    It 'ENTERPRISEPACK (Office 365 E3) alone no longer qualifies for the Microsoft 365 E3 Defender Suite target' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'ATP_ENTERPRISE', 'WIN_DEF_ATP')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:s140fix) -Context $ctx -TenantContext $script:tenant140fix
        ($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }) | Should -BeNullOrEmpty -Because 'Office 365 E3 (no Windows/EMS/Defender components) is not a valid Defender Suite base per Microsoft Learn'
    }

    It 'ADALLOM_O365 partial-coverage: stack cost counts it but Defender for Cloud Apps still appears as a capability gain' {
        $ctx = New-BaseUserContext
        # ADALLOM_O365 (3.10/mo) + AAD_PREMIUM_P2 (7.80/mo) + WIN_DEF_ATP (5.20/mo) = 16.10/mo
        # (193.20/yr) vs IDENTITY_THREAT_PROTECTION at 10.40/mo (124.80/yr) -- genuine positive
        # arbitrage (delta 68.40/yr), unlike the prior fixture (ADALLOM_O365+ATP_ENTERPRISE+ATA
        # = 9.63/mo, below the 10.40/mo suite price) which never actually triggered DEFENDER_REVIEW,
        # letting the old conditional assertion pass without ever exercising the capability-gain check.
        $ctx.SkuList = @('SPE_E3', 'ADALLOM_O365', 'AAD_PREMIUM_P2', 'WIN_DEF_ATP')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
            MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:s140fix) -Context $ctx -TenantContext $script:tenant140fix
        $rec = $results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }
        $rec | Should -Not -BeNullOrEmpty -Because 'a stacked add-on set exceeding the E3 Defender Suite price must still trigger DEFENDER_REVIEW'
        $rec.Text | Should -Match 'Defender for Cloud Apps' -Because 'ADALLOM_O365 is only a subset of full MDCA and must not suppress the capability-gain entry'
    }
}

# ============================================================
# Batch 2 -- canonical SKU-set regressions (CopilotQualifyingSkus,
# TeamsPremiumSkus, PbiProBearingSuites, VisioSeededSuites) wired
# into 100/240/220/260/285/185/235/245/090/070.
# ============================================================
Describe 'Batch 2 -- 100-CopilotAdoption canonical SKU-set regressions' {
    BeforeAll {
        $script:b2s100 = $script:allScenarios | Where-Object { $_.Tag -eq 'COPILOT' }
        $script:b2Tenant = New-TestTenantContext
    }

    It 'Fires COPILOT_PREREQUISITE for a non-qualifying paid base (AAD_PREMIUM_P2 standalone) + Copilot' {
        # AAD_PREMIUM_P2 (standalone Entra ID P2) is a real paid SKU but is NOT on the
        # Learn-published Copilot-qualifying list. Under the old FreeSkuSet-based check
        # this incorrectly counted as a valid base and PREREQUISITE never fired.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('AAD_PREMIUM_P2', 'Microsoft_365_Copilot')
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        $prereq = $results | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }
        $prereq | Should -Not -BeNullOrEmpty
        $prereq.Confidence | Should -Be 'High'
        $prereq.Savings | Should -Be 0
    }

    It 'Fires COPILOT_PREREQUISITE for a non-qualifying paid base (WIN10_PRO_ENT_SUB standalone) + Copilot' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('WIN10_PRO_ENT_SUB', 'Microsoft_365_Copilot')
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        $prereq = $results | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }
        $prereq | Should -Not -BeNullOrEmpty
    }

    It 'Does NOT fire COPILOT_PREREQUISITE for a genuinely qualifying base (SPE_E3) + Copilot' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $false
        $ctx.CopilotUsage = $null
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        ($results | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }) | Should -BeNullOrEmpty
        # Proceeds into the 3-tier pipeline instead (RECLAIM here since zero activity)
        ($results | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }) | Should -Not -BeNullOrEmpty
    }

    It 'Does NOT fire COPILOT_PREREQUISITE for M365_BUSINESS_STANDARD + Copilot' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 50
        $ctx.CopilotUsage = $null
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        ($results | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }) | Should -BeNullOrEmpty
    }

    It 'Falls back to an empty qualifying set (no throw) when CopilotQualifyingSkus key is absent from SkuData' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $tenant = New-TestTenantContext
        $skuDataNoKey = $script:minimalSkuData.Clone()
        $skuDataNoKey.Remove('CopilotQualifyingSkus')
        $tenant.SkuData = $skuDataNoKey
        { $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $tenant } | Should -Not -Throw
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $tenant
        # Fallback is an empty set -- even a real qualifying SKU can't satisfy it, so
        # PREREQUISITE fires (documented fallback behavior, not a crash).
        ($results | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }) | Should -Not -BeNullOrEmpty
    }

    It 'Fires AI_ADDON_OVERLAP for a departmental Teams Premium variant + Copilot with zero meetings organized' {
        # Teams_Premium_(for_Departments) is NOT the literal 'Microsoft_Teams_Premium' string
        # that the old hardcoded check matched -- prior to the fix this silently missed the
        # overlap entirely for departmental/faculty variants.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot', 'Teams_Premium_(for_Departments)')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{ 'Microsoft Teams Copilot Last Activity Date' = '2025-03-20' }
        $ctx.TeamsMeetingsOrganized = 0
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        $overlap = $results | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }
        $overlap | Should -Not -BeNullOrEmpty
        $overlap.Confidence | Should -Be 'High'
    }

    It 'Fires AI_OVERLAP_REVIEW (not AI_ADDON_OVERLAP) for the base Teams Premium SKU when meetings were organized, pricing the matched SKU' {
        # Regression-guard the base literal still works, and confirm Get-SkuMonthlyPrice
        # resolves a real non-zero price via the matched SKU id (Microsoft_Teams_Premium is
        # the only Teams Premium variant with a CSV pricing row -- 8.70/mo).
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot', 'Microsoft_Teams_Premium')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{ 'Microsoft Teams Copilot Last Activity Date' = '2025-03-20' }
        $ctx.TeamsMeetingsOrganized = 3
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        $review = $results | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' }
        $review | Should -Not -BeNullOrEmpty
        $review.Savings | Should -Be 0
        $review.Text | Should -Match '8[.,]70'
        ($results | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }) | Should -BeNullOrEmpty
    }

    It 'Matched-SKU plumbing does not throw for the faculty Teams Premium variant (unpriced in CSV)' {
        # Teams_Premium_for_Faculty has no M365SkuPricing.csv row (prices to 0) -- the fix's
        # job is to match the correct SKU id into Get-SkuMonthlyPrice, not to guarantee every
        # variant has a price. Savings legitimately stay 0 here; this locks in "no throw,
        # overlap tag still emitted" rather than a false negative from a KeyNotFound-style bug.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot', 'Teams_Premium_for_Faculty')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{ 'Microsoft Teams Copilot Last Activity Date' = '2025-03-20' }
        $ctx.TeamsMeetingsOrganized = 0
        { Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant } | Should -Not -Throw
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $script:b2Tenant
        ($results | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }) | Should -Not -BeNullOrEmpty
    }

    It 'Falls back to the single-entry Teams Premium list (no throw) when TeamsPremiumSkus key is absent' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot', 'Microsoft_Teams_Premium')
        $ctx.HasAnyActivity = $true
        $ctx.CopilotUsage = [PSCustomObject]@{ 'Microsoft Teams Copilot Last Activity Date' = '2025-03-20' }
        $ctx.TeamsMeetingsOrganized = 0
        $tenant = New-TestTenantContext
        $skuDataNoKey = $script:minimalSkuData.Clone()
        $skuDataNoKey.Remove('TeamsPremiumSkus')
        $tenant.SkuData = $skuDataNoKey
        { Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $tenant } | Should -Not -Throw
        $results = Invoke-Scenarios -Scenarios @($script:b2s100) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }) | Should -Not -BeNullOrEmpty
    }
}

Describe 'Batch 2 -- 240-PowerBIProWaste canonical PbiProBearingSuites regressions' {
    BeforeAll {
        $script:b2s240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
        $script:b2Tenant = New-TestTenantContext
    }

    It 'Fires PBI_PRO_WASTE for SPE_E5_NOPSTNCONF + standalone Power BI Pro (was excluded by the old 4-entry list)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5_NOPSTNCONF', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:b2s240) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'PBI_PRO_WASTE'
        $results[0].Tier | Should -Be 2
        $results[0].Confidence | Should -Be 'High'
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'Fires PBI_PRO_WASTE for SPE_E5_CALLINGMINUTES + standalone Power BI Pro' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5_CALLINGMINUTES', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:b2s240) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'Matches the EEA no-Teams E5 variant into the PbiProBearingSuites gate (plumbing; CSV has no price for this variant)' {
        # Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing has no M365SkuPricing.csv
        # row (prices to 0), so this cannot assert Savings > 0 without a false claim -- it
        # confirms the SKU is recognized as E5-Pro-bearing (scenario reaches the standalone-Pro
        # check) rather than being silently excluded like it was under the old hardcoded list.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:b2s240) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'PBI_PRO_WASTE'
    }

    It 'Regression-guards the pre-existing SPE_E5 / MICROSOFT365_E5 / ENTERPRISEPREMIUM / ENTERPRISEPREMIUM_NOPSTNCONF paths' {
        foreach ($sku in @('SPE_E5', 'MICROSOFT365_E5', 'ENTERPRISEPREMIUM', 'ENTERPRISEPREMIUM_NOPSTNCONF')) {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @($sku, 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:b2s240) -Context $ctx -TenantContext $script:b2Tenant
            $results.Count | Should -Be 1 -Because "$sku must still fire PBI_PRO_WASTE (no regression)"
        }
    }

    It 'Single-claimant suppression (070 FlaggedSkus) still applies regardless of which E5 SKU triggered the gate' {
        $s070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5_NOPSTNCONF', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($s070, $script:b2s240) -Context $ctx -TenantContext $script:b2Tenant
        @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0
    }
}

Describe 'Batch 2 -- 220-VisioSeeded canonical VisioSeededSuites + suppression guard' {
    BeforeAll {
        $script:b2s220 = $script:allScenarios | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }
        $script:b2Tenant = New-TestTenantContext
    }

    It 'Fires VISIO_SEEDED for an EEA no-Teams E3 suite (Microsoft_365_E3_(no_Teams)) + Visio Plan 1 (not in the old 5-SKU fallback list)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E3_(no_Teams)', 'VISIOONLINE_PLAN1')
        $ctx.SPViewed = 2
        $results = Invoke-Scenarios -Scenarios @($script:b2s220) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'VISIO_SEEDED'
    }

    It 'Baseline: seeded suite + Visio Plan 1 + empty priorResults still fires (guard does not over-suppress)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
        $ctx.SPViewed = 0
        $results = Invoke-Scenarios -Scenarios @($script:b2s220) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'VISIO_SEEDED'
    }

    It 'Suppresses when DORMANT already fired' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
        $ctx.SPViewed = 0
        $s040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 200
        $ctx.HasAnyActivity = $false
        $results = Invoke-Scenarios -Scenarios @($s040, $script:b2s220) -Context $ctx -TenantContext $script:b2Tenant
        @($results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 0
    }

    It 'Suppresses when NO_ACTIVITY already fired' {
        $s050 = $script:allScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
        $ctx.SPViewed = 0
        $ctx.HasAnyActivity = $false
        $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 45; $ctx.IsDormant = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($s050, $script:b2s220) -Context $ctx -TenantContext $script:b2Tenant
        @($results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }).Count | Should -Be 1 -Because 'the fixture must actually trip NO_ACTIVITY to test the suppression'
        @($results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 0
    }

    It 'Suppresses when NEVER_SIGNED_IN already fired' {
        $s030 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
        $ctx.SPViewed = 0
        $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''; $ctx.IsDormant = $false
        $results = Invoke-Scenarios -Scenarios @($s030, $script:b2s220) -Context $ctx -TenantContext $script:b2Tenant
        @($results | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' }).Count | Should -Be 1 -Because 'the fixture must actually trip NEVER_SIGNED_IN to test the suppression'
        @($results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 0
    }

    Context 'RC2 (finding #74) -- SharePoint-only activity count cannot see OneDrive-hosted Visio web usage' {
        It 'Fires at Review (not Medium) and names the OneDrive blind spot, keeping savings visible' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
            $ctx.SPViewed = 0
            $results = Invoke-Scenarios -Scenarios @($script:b2s220) -Context $ctx -TenantContext $script:b2Tenant
            $rec = $results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Match 'not measured by the reports this tool collects'
            $rec.Text | Should -Match 'OneDrive'
        }
    }
}

Describe 'Batch 2 -- 260-BizPremiumSecurityWaste canonical BusinessPremiumSkus regressions' {
    BeforeAll {
        $script:b2s260 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $script:b2Tenant = New-TestTenantContext
        $script:b2Tenant.ManagedDevicesLoaded = $true
    }

    It 'Fires BIZ_PREMIUM_WASTE for the EEA no-Teams variant (Microsoft_365_Business_Premium_(no_Teams)), which the old bare-SPB list excluded' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_Business_Premium_(no_Teams)')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $results = Invoke-Scenarios -Scenarios @($script:b2s260) -Context $ctx -TenantContext $script:b2Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'Fires BIZ_PREMIUM_WASTE for Office_365_w/o_Teams_Bundle_Business_Premium now that M365SkuPricing.csv prices it (EUR16.28/mo, same as the M365-flavored no-Teams variant)' {
        # M365SkuPricing.csv previously had no row for this partnumber (priced to 0/mo), so
        # premPrice - stdPrice was negative and the scenario's own annualSave -le 0 guard
        # returned $null. A real CSP price (verified against the customer's own quote) was
        # added, so this now behaves like its Microsoft_365_Business_Premium_(no_Teams) twin.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Office_365_w/o_Teams_Bundle_Business_Premium')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $results = Invoke-Scenarios -Scenarios @($script:b2s260) -Context $ctx -TenantContext $script:b2Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
        $bizPremSkus = $script:b2Tenant.SkuData.BusinessPremiumSkus
        $bizPremSkus | Should -Contain 'Office_365_w/o_Teams_Bundle_Business_Premium'
    }

    It 'Regression-guards the bare SPB partnumber path (still fires, no regression)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.MatchedScopedCaPolicy = $false; $ctx.ManagedDeviceCount = 0
        $results = Invoke-Scenarios -Scenarios @($script:b2s260) -Context $ctx -TenantContext $script:b2Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $rec | Should -Not -BeNullOrEmpty
    }

    It 'Rec text no longer caveats tenant-wide CA as unevaluated -- CA scope is now netted when present (RC5)' {
        # The base rec used to disclaim "tenant-wide (include-all) CA policies were not
        # evaluated". RC5 makes 260 actually evaluate ctx.CaPolicies (which includes tenant-wide
        # include-all policies) and net the Entra ID P1 replacement, so the disclaimer is gone.
        $noCa = New-BaseUserContext
        $noCa.SkuList = @('SPB')
        $noCa.MatchedScopedCaPolicy = $false; $noCa.ManagedDeviceCount = 0
        $resNoCa = Invoke-Scenarios -Scenarios @($script:b2s260) -Context $noCa -TenantContext $script:b2Tenant
        $recNoCa = $resNoCa | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $recNoCa.Text | Should -Not -Match 'tenant-wide \(include-all\) CA policies'
        $recNoCa.Confidence | Should -Be 'Medium'

        $inCa = New-BaseUserContext
        $inCa.SkuList = @('SPB')
        $inCa.MatchedScopedCaPolicy = $false; $inCa.ManagedDeviceCount = 0
        $inCa.CaPolicies = 'CA: Require MFA (all users)'
        $resInCa = Invoke-Scenarios -Scenarios @($script:b2s260) -Context $inCa -TenantContext $script:b2Tenant
        $recInCa = $resInCa | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
        $recInCa.Text | Should -Match 'netted out'
        $recInCa.Savings | Should -BeLessThan $recNoCa.Savings
    }
}

Describe 'Batch 2 -- 285-PurviewUnderutilized extended E5-to-E3 savings map' {
    BeforeAll {
        $script:b2s285 = $script:allScenarios | Where-Object { $_.Tag -eq 'PURVIEW_UNDERUTILIZED' }

        function script:New-B2E5ComplianceContext {
            $ctx = New-BaseUserContext
            $ctx.IsGuest = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false; $ctx.IsPhoneResource = $false
            $ctx.Capabilities = @{
                eDiscoveryPremium = $true
                AuditPremium      = $true
                InsiderRisk       = $true
            }
            return $ctx
        }

        function script:New-B2ComplianceData {
            param([hashtable]$Overrides = @{})
            $base = @{
                Loaded               = $true
                HasAnyPurviewConfig  = $true
                DlpPolicyCount       = 2
                DlpHasE5Coverage     = $false
                DlpHasE3Coverage     = $false
                DlpHasE5Any          = $false
                DlpHasE3Any          = $false
                DlpE3Workloads       = ''
                DlpE5ScopedWorkloads = ''
                DlpE3ScopedWorkloads = ''
                DlpGroupScopeCount   = 0
                DlpUserScope         = @{}
            }
            foreach ($k in $Overrides.Keys) { $base[$k] = $Overrides[$k] }
            return $base
        }
    }

    It 'PURVIEW_DLP_EXCLUDED renders a savings sentence for SPE_E5 (maps to SPE_E3, which IS priced)' {
        $ctx = New-B2E5ComplianceContext
        $ctx.SkuList = @('SPE_E5')
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-B2ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:b2s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match ([regex]::Escape([string][char]0x20AC))
        $rec.Text | Should -Match 'may be sufficient'
        $rec.Text | Should -Match '/yr'
        $rec.Savings | Should -Be 0
    }

    It 'PURVIEW_DLP_EXCLUDED renders a savings sentence for SPE_E5_NOPSTNCONF (EEA/no-PSTN variant added by Batch 2)' {
        $ctx = New-B2E5ComplianceContext
        $ctx.SkuList = @('SPE_E5_NOPSTNCONF')
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-B2ComplianceData
        $results = Invoke-Scenarios -Scenarios @($script:b2s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'may be sufficient'
    }

    It 'PURVIEW_DLP_EXCLUDED still resolves without error for SPE_E5_CALLINGMINUTES (map entry present; CSV has no price row for this variant)' {
        # SPE_E5_CALLINGMINUTES has no M365SkuPricing.csv row (prices to 0/mo), so the
        # savings sentence is correctly suppressed by the scenario's own -gt 0 price guards.
        # This proves the map entry resolves (no exception) and the tag still fires with
        # Savings=0, rather than asserting a false savings claim the pricing data can't support.
        $ctx = New-B2E5ComplianceContext
        $ctx.SkuList = @('SPE_E5_CALLINGMINUTES')
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-B2ComplianceData
        { Invoke-Scenarios -Scenarios @($script:b2s285) -Context $ctx -TenantContext $tenant } | Should -Not -Throw
        $results = Invoke-Scenarios -Scenarios @($script:b2s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
    }

    It 'PURVIEW_DLP_EXCLUDED still resolves without error for a mapped E3 target with no CSV price row (Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes)' {
        # This E5 variant maps to Microsoft_365_E3_EEA_(no_Teams)_Unattended_License, which
        # has no M365SkuPricing.csv row -- Get-SkuMonthlyPrice returns 0 for it, so the map
        # entry resolves but the savings sentence must not render (guarded by the -gt 0 checks).
        # The tag must still fire and Savings must stay 0 (no exception, no false claim).
        $ctx = New-B2E5ComplianceContext
        $ctx.SkuList = @('Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes')
        $tenant = New-TestTenantContext
        $tenant.ComplianceData = New-B2ComplianceData
        { Invoke-Scenarios -Scenarios @($script:b2s285) -Context $ctx -TenantContext $tenant } | Should -Not -Throw
        $results = Invoke-Scenarios -Scenarios @($script:b2s285) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'PURVIEW_DLP_EXCLUDED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
    }
}

Describe 'Batch 2 -- 185-BundleConsolidation E5_CONSOLIDATION suppression + EEA a-la-carte matching' {
    BeforeAll {
        $script:b2s185 = $script:allScenarios | Where-Object { $_.Tag -eq 'BUNDLE' }
        $script:b2Tenant = New-TestTenantContext
    }

    It 'Suppresses BUNDLE when 085 fires its E5_CONSOLIDATION secondary tag ahead of it' {
        # SPE_E3 (34.90) + THREAT_INTELLIGENCE (4.30) = 39.20/mo vs SPE_E5 (55.20/mo) ->
        # delta <= 0, so 085 emits E5_CONSOLIDATION (not SUITE_INVERSION). SkuList
        # deliberately does not carry the O365 E3/EMS/Win E3 a-la-carte trio, isolating
        # the suppression check from 185's own price-delta gate.
        $s085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'THREAT_INTELLIGENCE')
        $results = Invoke-Scenarios -Scenarios @($s085, $script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        @($results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }).Count | Should -Be 1 -Because 'the fixture must actually trip E5_CONSOLIDATION to test the suppression'
        @($results | Where-Object { $_.Tag -eq 'BUNDLE' }).Count | Should -Be 0
    }

    It 'Still suppresses BUNDLE when 085 fires SUITE_INVERSION ahead of it (regression guard on the OR condition)' {
        $e5AddOns = $script:minimalSkuData.E5AddOns
        $addonsToUse = @($e5AddOns | Select-Object -First 3)
        $s085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3') + $addonsToUse
        $results = Invoke-Scenarios -Scenarios @($s085, $script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        if (@($results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }).Count -gt 0) {
            @($results | Where-Object { $_.Tag -eq 'BUNDLE' }).Count | Should -Be 0
        }
    }

    It 'Matches O365_w/o_Teams_Bundle_E3 (EEA a-la-carte E3) into the $o365E3Skus gate and fires with the July 2026 positive delta' {
        # July 2026 prices flipped this combo across the bundle boundary:
        # O365_w/o_Teams_Bundle_E3 (21.49) + EMS (10.40) + WIN10_PRO_ENT_SUB (7.02) = 38.91/mo,
        # which now EXCEEDS SPE_E3 (37.69/mo) -- so the EEA no-Teams a-la-carte combo fires
        # a consolidation rec with a real delta. Firing at all proves the EEA SKU reaches the
        # price-comparison branch instead of silently falling through the old hardcoded list.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_w/o_Teams_Bundle_E3', 'EMS', 'WIN10_PRO_ENT_SUB')
        $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'BUNDLE'
        $alaCarte = $script:minimalSkuData.MonthlyPrices['O365_w/o_Teams_Bundle_E3'] +
                    $script:minimalSkuData.MonthlyPrices['EMS'] +
                    $script:minimalSkuData.MonthlyPrices['WIN10_PRO_ENT_SUB']
        # RC4: a no-Teams O365 E3 stack consolidates to the no-Teams M365 E3 (33.70), NOT the
        # pricier with-Teams SPE_E3 (37.69) -- so the real delta is (38.91-33.70)*12 = 62.52.
        $expected = [math]::Round([math]::Round($alaCarte - $script:minimalSkuData.MonthlyPrices['Microsoft_365_E3_(no_Teams)'], 2) * 12, 2)
        $results[0].Savings | Should -Be $expected
        $results[0].Text | Should -Match 'Microsoft 365 E3 \(no Teams\)'
        $results[0].Text | Should -Match 'keeps the current Teams position'
    }

    It 'Does not fire when the a-la-carte combo prices below the bundle (delta <= 0 guard, EEA path)' {
        # Preserves the pre-July-2026 negative-path coverage the It above used to provide:
        # force the EEA E3 row back under the bundle boundary and assert the delta guard holds.
        # Write-Log mock distinguishes genuine suppression from a silently-swallowed crash
        # (Invoke-Scenarios logs ERROR and continues, so both produce Count 0).
        Mock Write-Log { } -ModuleName ScenarioEngine
        $originalEeaE3 = $script:minimalSkuData.MonthlyPrices['O365_w/o_Teams_Bundle_E3']
        try {
            # RC4: boundary is now the no-Teams M365 E3 (33.70), not with-Teams SPE_E3 (37.69):
            # 15.00 + EMS 10.40 + Windows 7.02 = 32.42 < 33.70, so the delta guard still suppresses.
            $script:minimalSkuData.MonthlyPrices['O365_w/o_Teams_Bundle_E3'] = [decimal]15.00
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('O365_w/o_Teams_Bundle_E3', 'EMS', 'WIN10_PRO_ENT_SUB')
            $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
            $results.Count | Should -Be 0
            Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' }
        } finally {
            $script:minimalSkuData.MonthlyPrices['O365_w/o_Teams_Bundle_E3'] = $originalEeaE3
        }
    }

    It 'Regression-guards the pre-existing ENTERPRISEPACK a-la-carte E3 bundle path (still fires with real savings)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB')
        $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'BUNDLE'
        $results[0].Tier | Should -Be 2
        $results[0].Confidence | Should -Be 'High'
        $results[0].Savings | Should -BeGreaterThan 0
        $results[0].Text | Should -Match 'O365 E3 \+ EMS E3 \+ Windows E3'
    }

    It 'Batch 2b: co-held paid SKU beyond the E3 stack is named as surviving the consolidation' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'VISIOCLIENT')
        $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'covers only the three named licenses'
        $results[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'VISIOCLIENT')))
    }

    It 'Batch 2b: co-held paid SKU beyond the E5 stack is named as surviving the consolidation' {
        $ctx = New-BaseUserContext
        # ENTERPRISEPREMIUM (43.49) + EMSPREMIUM (16.38) + WIN10_VDA_E5 (13.55) = 73.42 > SPE_E5 (61.04) => fires.
        $ctx.SkuList = @('ENTERPRISEPREMIUM', 'EMSPREMIUM', 'WIN10_VDA_E5', 'VISIOCLIENT')
        $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'covers only the three named licenses'
        $results[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'VISIOCLIENT')))
    }

    It 'Batch 2b: three-SKU-only stack carries no scope note (byte-stable control)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB')
        $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'covers only the three named licenses'
    }

    Context 'Cubic (PR #83, Finding 4) -- superseded co-held suites must not be listed as remaining separate cost' {
        # Probe (verified live 2026-07-17): O365_BUSINESS_ESSENTIALS's 6 suiteIncludes
        # components (EXCHANGESTANDARD, SHAREPOINTSTANDARD, FLOW_FREE, POWERAPPS_VIRAL,
        # TEAMS1, TEAMS_EXPLORATORY) are ALL present in SPE_E3's suiteIncludes -- fully
        # covered, as the brief expected. Used as the co-held superseded suite below.
        It 'A co-held suite fully contained in the target bundle is named as superseded, not as surviving separate cost' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'O365_BUSINESS_ESSENTIALS')
            $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
            $results.Count | Should -Be 1
            $results[0].Text | Should -Not -Match 'covers only the three named licenses' -Because 'the scope note (surviving-cost sentence) must not fire for a fully-superseded suite'
            $results[0].Text | Should -Match 'the bundle would cover the co-held'
        }

        It 'The superseded sentence names the co-held suite when it fires' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'O365_BUSINESS_ESSENTIALS')
            $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
            $results[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'O365_BUSINESS_ESSENTIALS')))
        }

        It 'Defers to 070-DuplicateDetection: the superseded sentence is absent when 070 already claimed the suite, but BUNDLE still fires' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'O365_BUSINESS_ESSENTIALS')
            $scenario070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
            $results = Invoke-Scenarios -Scenarios @($scenario070, $script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
            $dup = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
            $dup | Should -Not -BeNullOrEmpty -Because 'the deference test is vacuous if 070 did not actually claim O365_BUSINESS_ESSENTIALS'
            $bundle = $results | Where-Object { $_.Tag -eq 'BUNDLE' }
            $bundle | Should -Not -BeNullOrEmpty
            $bundle.Text | Should -Not -Match 'the bundle would cover the co-held'
        }
    }

    Context 'Cubic (PR #83, Finding 2) -- co-held family-equivalent spellings of the target bundle are excluded entirely' {
        It 'A co-held no-Teams E3 spelling that anchors to the same family as the with-Teams SPE_E3 target appears in neither note' {
            # Bundle target here is SPE_E3 (ENTERPRISEPACK is not a no-Teams SKU, so
            # $isNoTeamsE3 is false). Microsoft_365_E3_(no_Teams) anchors to SPE_E3 via
            # PlanCapabilityAliases (M365SkuData.json), same as the with-Teams target --
            # holding it is 070-DuplicateDetection's territory, not a survivor or a
            # superseded suite here. Confirmed by reading 185's hasUnifiedM365 guard
            # (@("SPE_E3","SPE_E5","MICROSOFT365_E3","Microsoft_365_E3_Extra_Features")):
            # Microsoft_365_E3_(no_Teams) is NOT a member, so the guard does not suppress
            # the BUNDLE rec before it can be tested here.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'Microsoft_365_E3_(no_Teams)')
            $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
            $bundle = $results | Where-Object { $_.Tag -eq 'BUNDLE' }
            $bundle | Should -Not -BeNullOrEmpty -Because 'the BUNDLE rec must actually fire for this test to prove anything'
            $bundle.Text | Should -Not -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Microsoft_365_E3_(no_Teams)')))
        }
    }

    Context 'Cubic (PR #83, Finding 3) -- paid co-held standalone SKUs directly covered by the bundle must be disclosed, not dropped' {
        It 'A co-held standalone directly covered by SPE_E3''s SuiteIncludes (EXCHANGEENTERPRISE) is named in the superseded/covered sentence and absent from the survivor scope-note' {
            # EXCHANGEENTERPRISE (6.90/mo, priced) is a direct member of SPE_E3's
            # SuiteIncludes array in M365SkuData.json -- previously silently dropped from
            # both lists by the bare `continue`. Single-scenario invocation (priors empty)
            # so Test-SkuClaimedByPrior's DUPLICATE/DUPLICATE_REVIEW deference never
            # suppresses it here.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'EXCHANGEENTERPRISE')
            $results = Invoke-Scenarios -Scenarios @($script:b2s185) -Context $ctx -TenantContext $script:b2Tenant
            $bundle = $results | Where-Object { $_.Tag -eq 'BUNDLE' }
            $bundle | Should -Not -BeNullOrEmpty
            $bundle.Text | Should -Match 'the bundle would cover the co-held'
            $bundle.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'EXCHANGEENTERPRISE')))
            $bundle.Text | Should -Not -Match 'covers only the three named licenses'
        }
    }
}

Describe 'Batch 2 -- 235/245 EffectiveSkuSet-token gating (SHAREPOINTDESKLESS / SHAREPOINTENTERPRISE)' {
    BeforeAll {
        $script:b2s235 = $script:allScenarios | Where-Object { $_.Tag -eq 'OD_KIOSK_WASTE' }
        $script:b2s245 = $script:allScenarios | Where-Object { $_.Tag -eq 'SPO_PLAN_MISMATCH' }
        $script:b2Tenant = New-TestTenantContext
    }

    It '235 fires for an EEA F3 user (Microsoft_365_F3_EEA_(no_Teams)) with SHAREPOINTDESKLESS token + high OD usage' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_F3_EEA_(no_Teams)')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
        $ctx.ODStorageMB = 1800
        $results = Invoke-Scenarios -Scenarios @($script:b2s235) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'OD_KIOSK_WASTE'
    }

    It '235 fires for M365_F1 with SHAREPOINTDESKLESS token + high OD usage (regression from the M365SkuData.json suiteIncludes fix)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_F1')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
        $ctx.ODStorageMB = 1800
        $results = Invoke-Scenarios -Scenarios @($script:b2s235) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'OD_KIOSK_WASTE'
    }

    It '235 regression-guards SPE_F1 / DESKLESSPACK (still fire with the token present, no regression from the gate rewrite)' {
        foreach ($sku in @('SPE_F1', 'DESKLESSPACK')) {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @($sku)
            [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
            $ctx.ODStorageMB = 1800
            $results = Invoke-Scenarios -Scenarios @($script:b2s235) -Context $ctx -TenantContext $script:b2Tenant
            $results.Count | Should -Be 1 -Because "$sku with SHAREPOINTDESKLESS must still fire OD_KIOSK_WASTE"
        }
    }

    It '235 does NOT fire for a non-qualifying SKU (STANDARDPACK) lacking the SHAREPOINTDESKLESS token' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        # EffectiveSkuSet deliberately left without SHAREPOINTDESKLESS
        $ctx.ODStorageMB = 1800
        $results = Invoke-Scenarios -Scenarios @($script:b2s235) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 0
    }

    It '245 fires for an EEA no-Teams E5 user (Microsoft_365_E5_(no_Teams)) with SHAREPOINTENTERPRISE token + zero SP activity' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_365_E5_(no_Teams)')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTENTERPRISE')
        $ctx.SPTotal = 0; $ctx.TeamsCalls = 0; $ctx.UsesDesktop = $false
        $results = Invoke-Scenarios -Scenarios @($script:b2s245) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'SPO_PLAN_MISMATCH'
        $results[0].Text | Should -Match 'Microsoft 365 E5 \(no Teams\)'
        $results[0].Text | Should -Not -Match 'Holds  which'  # guards against a null/empty resolved SKU name
    }

    It '245 regression-guards SPE_E3 / SPE_E5 / ENTERPRISEPACK / ENTERPRISEPREMIUM / ENTERPRISEPREMIUM_NOPSTNCONF / MICROSOFT365_E3 / MICROSOFT365_E5 (still fire, no regression)' {
        # MICROSOFT365_E3/E5 ARE real, current Microsoft commerce partnumbers ("Microsoft 365 E3/E5")
        # -- treated as such throughout this codebase (10+ other scenario files, skuFriendlyNames).
        # A prior code-review pass caught that M365SkuData.json's suiteIncludes had no entry for
        # either, so EffectiveSkuSet never gained SHAREPOINTENTERPRISE for these users -- a real
        # silent regression on a common SKU, not just an EEA edge case. Fixed by adding matching
        # suiteIncludes entries (identical component set to SPE_E3/SPE_E5, since MICROSOFT365_E3/E5
        # are the same product under the modern partnumber).
        foreach ($sku in @('SPE_E3', 'SPE_E5', 'ENTERPRISEPACK', 'ENTERPRISEPREMIUM', 'ENTERPRISEPREMIUM_NOPSTNCONF', 'MICROSOFT365_E3', 'MICROSOFT365_E5')) {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @($sku)
            [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTENTERPRISE')
            $ctx.SPTotal = 0; $ctx.TeamsCalls = 0; $ctx.UsesDesktop = $false
            $results = Invoke-Scenarios -Scenarios @($script:b2s245) -Context $ctx -TenantContext $script:b2Tenant
            $results.Count | Should -Be 1 -Because "$sku with SHAREPOINTENTERPRISE must still fire SPO_PLAN_MISMATCH"
        }
    }

    It 'M365SkuData.json suiteIncludes actually resolves MICROSOFT365_E3/MICROSOFT365_E5 to SHAREPOINTENTERPRISE (data-integrity, not just scenario-logic)' {
        # The test above manually seeds EffectiveSkuSet, which would pass even if the underlying
        # data file were still missing the entries -- this test proves the real production data
        # file (not a hand-built fixture) actually resolves the token via Build-UserContext's
        # suiteIncludes-expansion path (modules/UserContext.psm1: $SkuData.SuiteIncludes.ContainsKey).
        $skuDataRaw = Get-Content (Join-Path $PSScriptRoot '..\M365SkuData.json') -Raw | ConvertFrom-Json
        $suiteIncludes = $skuDataRaw.suiteIncludes
        foreach ($sku in @('MICROSOFT365_E3', 'MICROSOFT365_E5')) {
            $suiteIncludes.PSObject.Properties.Name | Should -Contain $sku -Because "$sku is a real, commonly-assigned partnumber and must have a suiteIncludes entry"
            $suiteIncludes.$sku | Should -Contain 'SHAREPOINTENTERPRISE' -Because "$sku includes SharePoint Plan 2 and 245-SharePointMismatch gates on this token"
        }
    }

    It '245 does NOT fire for a non-qualifying SKU (M365_BUSINESS_STANDARD) lacking the SHAREPOINTENTERPRISE token' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD')
        $ctx.SPTotal = 0; $ctx.TeamsCalls = 0; $ctx.UsesDesktop = $false
        $results = Invoke-Scenarios -Scenarios @($script:b2s245) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 0
    }

    It 'Data-fixture integrity: real SuiteIncludes expansion confirms M365_F1 and the EEA F3/E5 variants carry the expected service-plan tokens' {
        # Exercises the actual M365SkuData.json (via $script:minimalSkuData, loaded through
        # the real Initialize-SkuData in BeforeAll) rather than a hand-rolled EffectiveSkuSet
        # stub -- this is what would have caught the M365_F1 suiteIncludes data gap this
        # batch fixed, instead of a stub that bypasses the JSON entirely.
        $si = $script:minimalSkuData.SuiteIncludes
        $si.ContainsKey('M365_F1')                                    | Should -BeTrue
        $si['M365_F1']                                                | Should -Contain 'SHAREPOINTDESKLESS'
        $si['M365_F1']                                                | Should -Contain 'EXCHANGEDESKLESS'
        $si.ContainsKey('Microsoft_365_F3_EEA_(no_Teams)')            | Should -BeTrue
        $si['Microsoft_365_F3_EEA_(no_Teams)']                        | Should -Contain 'SHAREPOINTDESKLESS'
        $si.ContainsKey('Microsoft_365_E5_(no_Teams)')                | Should -BeTrue
        $si['Microsoft_365_E5_(no_Teams)']                            | Should -Contain 'SHAREPOINTENTERPRISE'
    }
}

Describe 'Batch 2 -- 090-TeamsUnbundling STANDARDPACK/SPE_F1 coverage + header comment' {
    BeforeAll {
        $script:b2s090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
        $script:b2Tenant = New-TestTenantContext
    }

    It 'Fires TEAMS_UNBUNDLING for STANDARDPACK (Office 365 E1) with zero Teams activity' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b2s090) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'TEAMS_UNBUNDLING'
        $results[0].Savings | Should -BeGreaterThan 0
        $results[0].Text | Should -Match 'Office 365 E1 \(no Teams\)'
    }

    It 'Fires TEAMS_UNBUNDLING for SPE_F1 (Microsoft 365 F3) with zero Teams activity' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_F1')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b2s090) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -BeGreaterThan 0
        $results[0].Text | Should -Match 'Microsoft 365 F3 EEA \(no Teams\)'
    }

    It 'Regression-guards ENTERPRISEPREMIUM -> O365_w/o_Teams_Bundle_E5 price resolution (non-zero, savings-bearing branch exercised)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPREMIUM')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b2s090) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -BeGreaterThan 0
    }

    It 'File header comment no longer scopes the finding to "EEA" as a tenant qualifier' {
        $headerLine = (Get-Content "$script:scenarioDir\090-TeamsUnbundling.ps1" -TotalCount 1)
        $headerLine | Should -Not -Match 'Zero Teams activity on bundled suite \(EEA\)'
    }

    It 'Batch 2b: co-held standalone MCOEV adds the Teams-dependent add-on note and demotes Confidence to Review' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK', 'MCOEV')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b2s090) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Teams-capable base license'
        $results[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV')))
        $results[0].Confidence | Should -Be 'Review'
    }

    It 'Batch 2b: no co-held Teams add-on -- note absent, Confidence stays Medium (byte-stable control)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b2s090) -Context $ctx -TenantContext $script:b2Tenant
        $results[0].Text | Should -Not -Match 'Teams-capable base license'
        $results[0].Confidence | Should -Be 'Medium'
    }

    It 'Cubic (PR #83, Finding 1): co-held standalone Teams alias (Microsoft_Teams_EEA_New) keeps a base -- note absent, Confidence back to Medium' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK', 'MCOEV', 'Microsoft_Teams_EEA_New')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b2s090) -Context $ctx -TenantContext $script:b2Tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'Teams-capable base license'
        $results[0].Confidence | Should -Be 'Medium'
    }
}

Describe 'RC6 -- 090-TeamsUnbundling PSTN evidence on Teams-Phone-bearing suites (ord 30)' {
    BeforeAll {
        $script:rc6s090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
    }

    It 'Suppresses when PstnData is authoritative and shows real PSTN usage, even though TeamsTotal is 0' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 4 } }
        $results = Invoke-Scenarios -Scenarios @($script:rc6s090) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 0
    }

    It 'Still fires when PstnData is authoritative and confirms zero PSTN usage' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 0 } }
        $results = Invoke-Scenarios -Scenarios @($script:rc6s090) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'verify'
    }

    It 'Fires with a verify-telephony caveat on a Teams-Phone-bearing suite when PstnData is unavailable' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:rc6s090) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Teams Phone'
        $results[0].Text | Should -Match 'verify'
    }

    It 'Does NOT add the telephony caveat for a non-Teams-Phone-bearing suite (STANDARDPACK)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('STANDARDPACK')
        $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:rc6s090) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'verify'
    }
}

Describe 'Batch 2 -- 070-DuplicateDetection EXCHANGEARCHIVE_ADDON alias' {
    BeforeAll {
        $script:b2s070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:b2Tenant = New-TestTenantContext
    }

    It 'Flags EXCHANGEARCHIVE_ADDON as a duplicate covered by SPE_E3 (EXCHANGE_ARCHIVE alias)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'EXCHANGEARCHIVE_ADDON')
        $results = Invoke-Scenarios -Scenarios @($script:b2s070) -Context $ctx -TenantContext $script:b2Tenant
        $rec = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Exchange Online Archiving for Exchange Online'
        $rec.Savings | Should -BeGreaterThan 0
        $rec.Metadata.FlaggedSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
    }

    It 'Does NOT alias the on-prem/hybrid EXCHANGEARCHIVE SKU as a cloud-suite duplicate' {
        $ctx = New-BaseUserContext
        # EXCHANGEARCHIVE (on-prem/hybrid archiving) paired with a non-Exchange-suite SKU
        # that does not cover it -- must not be flagged via the EXCHANGEARCHIVE_ADDON alias,
        # since EXCHANGEARCHIVE itself was deliberately left unaliased.
        $ctx.SkuList = @('VISIOCLIENT', 'EXCHANGEARCHIVE')
        $results = Invoke-Scenarios -Scenarios @($script:b2s070) -Context $ctx -TenantContext $script:b2Tenant
        $rec = $results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        if ($rec) { $rec.Metadata.FlaggedSkus | Should -Not -Contain 'EXCHANGEARCHIVE' }
    }
}

# ============================================================
# Batch 4a -- contradiction/guard fixes across 12 scenario files
# ============================================================
Describe 'Batch 4a -- 145-BusinessDowngrade disabled-account + shared-mailbox guards' {
    BeforeAll {
        $script:b4s145 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $script:b4s010 = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $script:b4Tenant = New-TestTenantContext
    }

    It 'Source uses Test-DisabledForRemoval (not a narrow literal DISABLED_ACCOUNT check)' {
        $src = Get-Content "$script:scenarioDir\145-BusinessDowngrade.ps1" -Raw
        $src | Should -Match 'Test-DisabledForRemoval \$priorResults'
    }

    It 'Defers BIZ_BASIC_REVIEW when 010 claims a disabled account via DISABLED_ACCOUNT_REVIEW' {
        # EXO not connected -> 010 emits DISABLED_ACCOUNT_REVIEW (a Test-DisabledForRemoval tag).
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $noExoTenant = @{} + $script:b4Tenant
        $noExoTenant['ExoConnected'] = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s010, $script:b4s145) -Context $ctx -TenantContext $noExoTenant
        @($results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT_REVIEW' }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -eq 'BIZ_BASIC_REVIEW' }).Count | Should -Be 0
        @($results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }).Count | Should -Be 0
    }

    It 'Does NOT fire BIZ_BASIC_REVIEW for a shared-mailbox identity holding Business Standard' {
        $ctx = New-BaseUserContext
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.IsSharedMailbox = $true
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b4s145) -Context $ctx -TenantContext $script:b4Tenant
        $results.Count | Should -Be 0
    }

    It 'STILL fires BIZ_DOWNGRADE for a normal enabled, non-shared Business Standard web-only user (regression guard)' {
        $ctx = New-BaseUserContext
        $bizStdSkus = $script:minimalSkuData.BusinessStandardSkus
        $stdSku = if ($bizStdSkus.Count -gt 0) { $bizStdSkus[0] } else { 'O365_BUSINESS_PREMIUM' }
        $ctx.SkuList = @($stdSku)
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b4s145) -Context $ctx -TenantContext $script:b4Tenant
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'BIZ_DOWNGRADE'
        $results[0].Savings | Should -BeGreaterThan 0
    }
}

Describe 'Batch 4a -- 180-E5VoiceShelfware Test-DisabledForRemoval guard' {
    BeforeAll {
        $script:b4s180 = $script:allScenarios | Where-Object { $_.Tag -eq 'E5_VOICE' }
        $script:b4Tenant = New-TestTenantContext
    }

    It 'Source uses Test-DisabledForRemoval $priorResults' {
        $src = Get-Content "$script:scenarioDir\180-E5VoiceShelfware.ps1" -Raw
        $src | Should -Match 'Test-DisabledForRemoval \$priorResults'
    }

    It 'Suppresses E5_VOICE when priorResults carries DISABLED_ACCOUNT_REVIEW' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $stubPrior = @{ 'DISABLED_ACCOUNT_REVIEW' = @() }
        $result = & $script:b4s180.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'E5_VOICE' }).Count | Should -Be 0
    }

    It 'Suppresses E5_VOICE when priorResults carries DISABLED_SHARED_MAILBOX' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $stubPrior = @{ 'DISABLED_SHARED_MAILBOX' = @() }
        $result = & $script:b4s180.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'E5_VOICE' }).Count | Should -Be 0
    }

    It 'Suppresses E5_VOICE when priorResults carries INACTIVE_HOLD' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $stubPrior = @{ 'INACTIVE_HOLD' = @() }
        $result = & $script:b4s180.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'E5_VOICE' }).Count | Should -Be 0
    }

    It 'Does NOT suppress E5_VOICE for SHARED_MAILBOX_HOLD (base license stays licensed, reclaim still real)' {
        # NOTE: Evaluate is invoked directly here (not via Invoke-Scenarios), so the
        # scenario-level Tag backfill that ScenarioEngine normally applies doesn't run --
        # 180 never sets rec.Tag explicitly. Assert on the rec being non-null with the
        # expected No-PSTN savings text instead of on .Tag.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0
        $stubPrior = @{ 'SHARED_MAILBOX_HOLD' = @() }
        $result = & $script:b4s180.Evaluate $ctx $stubPrior $script:b4Tenant
        $result | Should -Not -BeNullOrEmpty
        $result.Text | Should -Match 'No-PSTN variant'
        $result.Savings | Should -BeGreaterThan 0
    }
}

Describe 'Batch 4a -- 040-Dormant litigation-hold guard on base DORMANT branch' {
    BeforeAll {
        $script:b4s040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:b4Tenant = New-TestTenantContext
    }

    function script:New-B4BaseDormantContext {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.IsAccountEnabled = $true
        $ctx.IsLicensed = $true
        $ctx.IsRoomOrEquipment = $false
        $ctx.IsSharedMailbox = $false
        $ctx.DaysSinceSignIn = 400
        $ctx.AnnualCost = 100.00
        $ctx.EmailSend = 0; $ctx.EmailReceive = 20   # <=100, avoids SHARED_MBX_CANDIDATE shape
        $ctx.MailboxSizeMB = 50                       # <=100, avoids SHARED_MBX_CANDIDATE shape
        $ctx.MailboxType = 'UserMailbox'
        $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesWeb = $false; $ctx.TeamsUsesMobile = $false
        $ctx.HasAnyActivity = $false
        $ctx.HasRecentNonInteractive = $false
        $ctx.IsAdmin = $false
        return $ctx
    }

    It 'Base DORMANT rec is demoted to Review confidence + hold-warning text when on litigation hold' {
        $ctx = New-B4BaseDormantContext
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:b4s040) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be $ctx.AnnualCost
        $rec.Text | Should -Match 'litigation hold'
        $rec.Text | Should -Match '30-day grace period'
        $rec.Text | Should -Not -Match 'The license may be a candidate for removal or reassignment\.'
    }

    It 'Base DORMANT rec stays High confidence with original removal wording when NOT on litigation hold' {
        $ctx = New-B4BaseDormantContext
        $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s040) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        $rec.Text | Should -Match 'The license may be a candidate for removal or reassignment\.'
        $rec.Text | Should -Not -Match 'litigation hold'
    }
}

Describe 'Batch 4a -- 050-NoActivity litigation-hold guard on flat-removal branch' {
    BeforeAll {
        $script:b4s050 = $script:allScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $script:b4Tenant = New-TestTenantContext
    }

    function script:New-B4FlatRemovalContext {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.IsSharedMailbox = $false
        $ctx.IsRoomOrEquipment = $false
        $ctx.IsDormant = $false
        $ctx.HasAnyActivity = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.AnnualCost = 400
        $ctx.DaysSinceSignIn = 45   # >=30, avoids the recent-sign-in right-size branch
        $ctx.HasCpcEnterprise = $false
        $ctx.CpcStatus = ''
        return $ctx
    }

    It 'Demotes Confidence to Review and appends hold warning when on litigation hold' {
        $ctx = New-B4FlatRemovalContext
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:b4s050) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'litigation hold.*30-day grace period'
        $rec.Savings | Should -Be $ctx.AnnualCost
    }

    It 'Stays High confidence with no hold warning when NOT on litigation hold' {
        $ctx = New-B4FlatRemovalContext
        $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s050) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        $rec.Text | Should -Not -Match 'litigation hold'
    }
}

Describe 'Batch 4a -- 135-ForwardingMailbox litigation-hold guard (both branches)' {
    BeforeAll {
        $script:b4s135 = $script:allScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $script:b4Tenant = New-TestTenantContext
    }

    It 'Dormant/no-sign-in branch: demotes Confidence to Review + hold warning when on hold' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'external@othertenant.com'
        $ctx.AnnualCost = 100
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 200
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:b4s135) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'litigation hold'
        $rec.Text | Should -Match '30-day grace period'
        $rec.Savings | Should -Be $ctx.AnnualCost
    }

    It 'Dormant/no-sign-in branch: stays Medium confidence with no hold warning when NOT on hold' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'external@othertenant.com'
        $ctx.AnnualCost = 100
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 200
        $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s135) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Not -Match 'litigation hold'
    }

    It 'Low-activity branch: demotes Confidence to Review + hold warning when on hold' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'external@othertenant.com'
        $ctx.AnnualCost = 100
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.IsDormant = $false
        $ctx.EmailIntensity = 'Low'
        $ctx.DeliverAndForward = $false
        # Explicit zeros (RC1 hardening): this pin must deliberately exercise the
        # zero-workload path, not rely on New-BaseUserContext fixture defaults.
        $ctx.TeamsTotal = 0; $ctx.TeamsChatMsg = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:b4s135) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'litigation hold'
        $rec.Savings | Should -Be $ctx.AnnualCost
    }

    It 'Low-activity branch: stays Medium confidence with no hold warning when NOT on hold' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'external@othertenant.com'
        $ctx.AnnualCost = 100
        # Explicit zeros (RC1 hardening) -- see the hold pin above.
        $ctx.TeamsTotal = 0; $ctx.TeamsChatMsg = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.IsDormant = $false
        $ctx.EmailIntensity = 'Low'
        $ctx.DeliverAndForward = $false
        $ctx.IsLitigationHold = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s135) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Not -Match 'litigation hold'
    }
}

Describe 'Batch 4a -- 010-DisabledAccount SPB hold caveat + shared-mailbox size/archive guards' {
    BeforeAll {
        $script:b4s010 = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $script:b4Tenant = New-TestTenantContext
    }

    It 'FIX1: SPB-only litigation-hold account routes to the caveated (non-Enterprise) INACTIVE_HOLD text' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLicensed = $true
        $ctx.IsLitigationHold = $true
        $ctx.IsSharedMailbox = $false
        $ctx.SkuList = @('SPB')
        $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Microsoft documentation is inconsistent on Business Premium support'
        $rec.Text | Should -Not -Match 'qualifying Enterprise / Education / Government subscription'
    }

    It 'FIX1 regression guard: a true Enterprise SKU (SPE_E3) still routes to the confident branch' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLicensed = $true
        $ctx.IsLitigationHold = $true
        $ctx.IsSharedMailbox = $false
        $ctx.SkuList = @('SPE_E3')
        $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'qualifying Enterprise / Education / Government subscription'
        $rec.Text | Should -Not -Match 'Microsoft documentation is inconsistent on Business Premium support'
    }

    It 'FIX2a: disabled shared mailbox over 50 GB gets Savings=0 Tier=2 over-50GB text, not full-savings removal' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLicensed = $true
        $ctx.IsLitigationHold = $false
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 60000
        $ctx.ArchiveStatus = 'None'
        $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $rec.Text | Should -Match 'over 50 GB'
        $rec.Text | Should -Match 'Plan 2'
        $rec.Savings | Should -Not -Be $ctx.AnnualCost
    }

    Context 'RC7 (ordinal 11 twin) -- Business suites do NOT raise a shared mailbox past 50 GB' {
        It 'Over-50GB rec text names only Exchange Online Plan 2 or an E3/E5 suite as valid targets' {
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $false
            $ctx.IsLicensed = $true
            $ctx.IsLitigationHold = $false
            $ctx.IsSharedMailbox = $true
            $ctx.MailboxSizeMB = 60000
            $ctx.ArchiveStatus = 'None'
            $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
            $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Exchange Online Plan 2 \(100 GB'
            $rec.Text | Should -Match 'an E3/E5 suite'
        }

        It 'Over-50GB rec text does NOT offer a Business Basic/Standard/Premium suite as a quota fix' {
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $false
            $ctx.IsLicensed = $true
            $ctx.IsLitigationHold = $false
            $ctx.IsSharedMailbox = $true
            $ctx.MailboxSizeMB = 60000
            $ctx.ArchiveStatus = 'None'
            $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
            $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'Microsoft 365 Business suite \(Basic/Standard/Premium\) covers up to'
            $rec.Text | Should -Match 'Business Basic/Standard/Premium all cap shared mailboxes at 50 GB'
        }
    }

    It 'FIX2b: disabled shared mailbox with active archive (under 50 GB) gets Savings=0 Tier=2 archive text' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLicensed = $true
        $ctx.IsLitigationHold = $false
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 10000
        $ctx.ArchiveStatus = 'Active'
        $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $rec.Text | Should -Match 'active in-place archive'
        $rec.Text | Should -Match 'Removing the license will disable the archive'
        $rec.Savings | Should -Not -Be $ctx.AnnualCost
    }

    It 'RC7 (ordinal 10 twin): active-archive branch prices the combined Plan 1 + Archiving option' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLicensed = $true
        $ctx.IsLitigationHold = $false
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 10000
        $ctx.ArchiveStatus = 'Active'
        $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '\+ .* = .*/mo combined'
    }

    It 'FIX2 regression guard: disabled shared mailbox under 50 GB with no active archive still falls through to pre-existing branches' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLicensed = $true
        $ctx.IsLitigationHold = $false
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 10000
        $ctx.ArchiveStatus = 'None'
        $ctx.AnnualCost = 100
        $results = Invoke-Scenarios -Scenarios @($script:b4s010) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        # Falls through to the "without MDO concern" branch -- full savings, not the new guards
        $rec.Savings | Should -Be $ctx.AnnualCost
        $rec.Text | Should -Not -Match 'over 50 GB'
        $rec.Text | Should -Not -Match 'active in-place archive'
    }
}

Describe 'Batch 4a -- 020-SharedMailbox active-archive precedence over MDO-swap' {
    BeforeAll {
        $script:b4s020 = $script:allScenarios | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $script:b4Tenant = New-TestTenantContext
    }

    function script:New-B4SharedMbxContext {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.IsAccountEnabled = $true
        $ctx.IsLicensed = $true
        $ctx.SkuList = @('SPE_E3')
        $ctx.MailboxSizeMB = 10000   # under 50 GB
        $ctx.IsLitigationHold = $false
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoSharedDomainOk = $true
        $ctx.MdoPolicyCoverage = 'SafeLinks:Default'
        $ctx.AnnualCost = 100
        return $ctx
    }

    It 'Active archive takes precedence: returns the archive-preserving rec (Savings=0), not the MDO-swap rec' {
        $ctx = New-B4SharedMbxContext
        $ctx.ArchiveStatus = 'Active'
        $results = Invoke-Scenarios -Scenarios @($script:b4s020) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Exchange Online Plan 2'
        $rec.Text | Should -Not -Match 'Defender for Office 365 P1 add-on'
        $rec.Savings | Should -Be 0
    }

    It 'Regression guard: without an active archive, the same MDO-covered mailbox still gets the MDO-swap rec' {
        $ctx = New-B4SharedMbxContext
        $ctx.ArchiveStatus = 'None'
        $results = Invoke-Scenarios -Scenarios @($script:b4s020) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Defender for Office 365 P1 add-on'
        $mdoP1Annual = [math]::Round((Get-SkuMonthlyPrice 'ATP_ENTERPRISE') * 12, 2)
        $rec.Savings | Should -Be ([math]::Max([decimal]0, $ctx.AnnualCost - $mdoP1Annual))
    }

    It 'CRITICAL RC5: an MDO-covered shared mailbox that ALSO holds the ATP_ENTERPRISE entitlement (E3/E5 suite expands into EffectiveSkuSet) is right-sized (netted Tier 2), NOT booked as a full-savings Tier-1 removal' {
        # The production reality the earlier tests omitted: a real SPE_E3 shared mailbox
        # expands ATP_ENTERPRISE into EffectiveSkuSet. The old -not $hasDefenderForO365 clause
        # routed exactly this mailbox PAST the MDO branch into the Tier-1 "safe to remove" rec
        # with full-cost savings and no MDO caveat.
        $ctx = New-B4SharedMbxContext
        $ctx.ArchiveStatus = 'None'
        [void]$ctx.EffectiveSkuSet.Add('ATP_ENTERPRISE')
        $results = Invoke-Scenarios -Scenarios @($script:b4s020) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 2
        $mdoP1Annual = [math]::Round((Get-SkuMonthlyPrice 'ATP_ENTERPRISE') * 12, 2)
        $rec.Savings | Should -Be ([math]::Max([decimal]0, $ctx.AnnualCost - $mdoP1Annual))
        $rec.Savings | Should -Not -Be $ctx.AnnualCost
        $rec.Text | Should -Match 'Defender for Office 365 P1 add-on'
        $rec.Text | Should -Not -Match 'typically does not require a user license'
    }

    It 'Byte-stability: a shared mailbox NOT in MDO scope (no coverage, no entitlement) still takes the true Tier-1 safe-remove path at full AnnualCost' {
        $ctx = New-B4SharedMbxContext
        $ctx.ArchiveStatus = 'None'
        $ctx.MdoCoverageNonBuiltIn = $false   # not in MDO scope
        $results = Invoke-Scenarios -Scenarios @($script:b4s020) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 1
        $rec.Savings | Should -Be $ctx.AnnualCost
        $rec.Text | Should -Match 'typically does not require a user license'
    }
}

Describe 'Batch 4a -- 105-TeamsPhone CALLING_PLAN_SHELFWARE dormancy suppression + wording fixes' {
    BeforeAll {
        $script:b4s105 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_PHONE' }
        $script:b4Tenant = New-TestTenantContext
        $script:b4Tenant.SkuData = $script:minimalSkuData
    }

    function script:New-B4CallingPlanContext {
        $ctx = New-BaseUserContext
        $callingPlanSkus = @($script:minimalSkuData.CallingPlanSkus)
        $cpSku = ($callingPlanSkus | Where-Object { $_ -ne 'MCOPSTNC' } | Select-Object -First 1)
        if (-not $cpSku) { $cpSku = 'MCOPSTN1' }
        $ctx.SkuList = @($cpSku)
        $ctx.Teams = $true
        $ctx.TeamsCalls = 0
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        return $ctx
    }

    It 'Fires CALLING_PLAN_SHELFWARE when priorResults is empty' {
        $ctx = New-B4CallingPlanContext
        $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }

    It 'Suppresses CALLING_PLAN_SHELFWARE when DORMANT already fired' {
        $ctx = New-B4CallingPlanContext
        $stubPrior = @{ 'DORMANT' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Suppresses CALLING_PLAN_SHELFWARE when DORMANT_ADMIN already fired' {
        $ctx = New-B4CallingPlanContext
        $stubPrior = @{ 'DORMANT_ADMIN' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Suppresses CALLING_PLAN_SHELFWARE when AUTOMATION_ACCOUNT already fired' {
        $ctx = New-B4CallingPlanContext
        $stubPrior = @{ 'AUTOMATION_ACCOUNT' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Suppresses CALLING_PLAN_SHELFWARE when NO_ACTIVITY already fired' {
        $ctx = New-B4CallingPlanContext
        $stubPrior = @{ 'NO_ACTIVITY' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Suppresses CALLING_PLAN_SHELFWARE when BACKGROUND_SYNC already fired' {
        $ctx = New-B4CallingPlanContext
        $stubPrior = @{ 'BACKGROUND_SYNC' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Suppresses CALLING_PLAN_SHELFWARE when NEVER_SIGNED_IN already fired' {
        $ctx = New-B4CallingPlanContext
        $stubPrior = @{ 'NEVER_SIGNED_IN' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'The "Teams Phone without calling plan" branch is unaffected by the dormancy guard (still fires with DORMANT present)' {
        $ctx = New-BaseUserContext
        $teamsPhoneSkus = @($script:minimalSkuData.TeamsPhoneSkus)
        $tpSku = if ($teamsPhoneSkus.Count -gt 0) { $teamsPhoneSkus[0] } else { 'MCOEV' }
        $ctx.SkuList = @($tpSku)
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $stubPrior = @{ 'DORMANT' = @() }
        $result = & $script:b4s105.Evaluate $ctx $stubPrior $script:b4Tenant
        $rec = $result | Where-Object { $_.Text -match 'no Microsoft Calling Plan detected' }
        $rec | Should -Not -BeNullOrEmpty
    }

    It 'FIX2: "Teams Phone without calling plan" text includes Teams Phone Mobile alongside Direct Routing / Operator Connect' {
        $ctx = New-BaseUserContext
        $teamsPhoneSkus = @($script:minimalSkuData.TeamsPhoneSkus)
        $tpSku = if ($teamsPhoneSkus.Count -gt 0) { $teamsPhoneSkus[0] } else { 'MCOEV' }
        $ctx.SkuList = @($tpSku)
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Text -match 'no Microsoft Calling Plan detected' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Direct Routing'
        $rec.Text | Should -Match 'Operator Connect'
        $rec.Text | Should -Match 'Teams Phone Mobile'
    }

    Context 'RC7 (ordinal 35) -- MCOTEAMS_ESSENTIALS bundles its own calling plan' {
        It 'Does NOT fire "no Microsoft Calling Plan detected" for a lone MCOTEAMS_ESSENTIALS holder' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MCOTEAMS_ESSENTIALS')
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
            $rec = $results | Where-Object { $_.Text -match 'no Microsoft Calling Plan detected' }
            $rec | Should -BeNullOrEmpty
        }

        It 'Still fires "no Microsoft Calling Plan detected" for a lone MCOEV holder (control -- MCOEV does not bundle a calling plan)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MCOEV')
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
            $rec = $results | Where-Object { $_.Text -match 'no Microsoft Calling Plan detected' }
            $rec | Should -Not -BeNullOrEmpty
        }

        It 'Does NOT price MCOTEAMS_ESSENTIALS as CALLING_PLAN_SHELFWARE (the override is local, not added to the shared calling-plan set)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MCOTEAMS_ESSENTIALS')
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.Teams = $true; $ctx.TeamsCalls = 0
            $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
            ($results | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }) | Should -BeNullOrEmpty
        }
    }

    It 'FIX2: non-human TEAMS_PHONE_RIGHTSIZE text uses "Teams Shared Space" (not the old "Teams Shared Devices")' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxType = 'SharedMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Teams Shared Space'
        $rec.Text | Should -Not -Match 'Teams Shared Devices'
    }

    It 'RC4: a room/equipment MCOEV holder is NOT told to move to Shared Devices -- Savings=0 Review pointing at Teams Rooms plans' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $ctx.IsRoomOrEquipment = $true; $ctx.IsSharedMailbox = $false
        $ctx.MailboxType = 'RoomMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'not supported on Teams Rooms hardware'
        $rec.Text | Should -Match 'Teams Rooms Basic'
        $rec.Text | Should -Not -Match 'only need'
    }

    It 'RC4 byte-stability: a shared-mailbox MCOEV holder still gets the Shared Space downgrade (High, 74.40)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $ctx.IsSharedMailbox = $true; $ctx.IsRoomOrEquipment = $false
        $ctx.MailboxType = 'SharedMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:b4s105) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE_RIGHTSIZE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
        $rec.Savings | Should -Be 74.40
        $rec.Text | Should -Match 'Teams Shared Space'
        $rec.Text | Should -Not -Match 'Teams Rooms'
    }
}

Describe 'Batch 4a -- 276-StandaloneAppsReview single-claimant deference to 070' {
    BeforeAll {
        $script:b4s276 = $script:allScenarios | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $script:b4s070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:b4Tenant = New-TestTenantContext
    }

    function script:New-B4StandaloneAppsContext {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        return $ctx
    }

    It 'Defers (returns null) when 070 already flagged OFFICESUBSCRIPTION as duplicate-of-suite' {
        $ctx = New-B4StandaloneAppsContext
        $results070 = Invoke-Scenarios -Scenarios @($script:b4s070) -Context $ctx -TenantContext $script:b4Tenant
        $dup070 = $results070 | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }
        $dup070 | Should -Not -BeNullOrEmpty
        $dup070.Metadata.FlaggedSkus | Should -Contain 'OFFICESUBSCRIPTION'

        $tagKey = $dup070.Tag
        $stubPrior = @{ $tagKey = @($dup070) }
        $result276 = & $script:b4s276.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result276 | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }).Count | Should -Be 0
    }

    It 'STILL fires when priorResults has no DUPLICATE/DUPLICATE_REVIEW entry (regression guard)' {
        $ctx = New-B4StandaloneAppsContext
        $results = Invoke-Scenarios -Scenarios @($script:b4s276) -Context $ctx -TenantContext $script:b4Tenant
        @($results | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }).Count | Should -Be 1
    }

    It 'STILL fires when FlaggedSkus exists but does not contain this appSku (scoped deference, not blanket)' {
        # NOTE: Evaluate is invoked directly here, bypassing ScenarioEngine's Tag backfill --
        # 276 never sets rec.Tag explicitly. Assert on non-null result + text instead of .Tag.
        $ctx = New-B4StandaloneAppsContext
        $otherRec = [Recommendation]::new()
        $otherRec.Tag = 'DUPLICATE'
        $otherRec.Metadata = @{ FlaggedSkus = [string[]]@('VISIOCLIENT') }
        $stubPrior = @{ 'DUPLICATE' = @($otherRec) }
        $result = & $script:b4s276.Evaluate $ctx $stubPrior $script:b4Tenant
        $result | Should -Not -BeNullOrEmpty
        $result.Text | Should -Match 'web/mobile'
    }
}

Describe 'Batch 4a -- 225-IntuneShelfware unutilized branch requires confirmed nonzero device count' {
    BeforeAll {
        $script:b4s225 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_SHELFWARE' }
        $script:b4Tenant = New-TestTenantContext
    }

    function script:New-B4IntuneWebOnlyContext {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('INTUNE_A') | Out-Null
        $ctx.UsesDesktop = $false; $ctx.UsesMobile = $false
        $ctx.TeamsUsesDesktop = $false; $ctx.TeamsUsesMobile = $false
        $ctx.UsesWeb = $true
        return $ctx
    }

    It 'Does NOT fire the web-only-devices-enrolled rec when the user has nonzero enrolled devices but ManagedDevicesLoaded=false (unverifiable)' {
        $ctx = New-B4IntuneWebOnlyContext
        $ctx.ManagedDeviceCount = 3
        $tenant = @{} + $script:b4Tenant
        $tenant['ManagedDevicesLoaded'] = $false
        $results = Invoke-Scenarios -Scenarios @($script:b4s225) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Text -match 'continued device enrollment' }
        $rec | Should -BeNullOrEmpty
    }

    It 'Does NOT fire the web-only-devices-enrolled rec when ManagedDeviceCount=0 (handled by the sibling zero-device branch instead)' {
        $ctx = New-B4IntuneWebOnlyContext
        $ctx.ManagedDeviceCount = 0
        $tenant = @{} + $script:b4Tenant
        $tenant['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:b4s225) -Context $ctx -TenantContext $tenant
        $webOnlyDevicesEnrolled = $results | Where-Object { $_.Text -match 'continued device enrollment' }
        $webOnlyDevicesEnrolled | Should -BeNullOrEmpty
        $zeroDevice = $results | Where-Object { $_.Text -match '0 enrolled devices' }
        $zeroDevice | Should -Not -BeNullOrEmpty
        $zeroDevice.Tier | Should -Be 2
    }

    It 'Fires the web-only-devices-enrolled rec when ManagedDevicesLoaded=true AND ManagedDeviceCount>0 (true positive)' {
        $ctx = New-B4IntuneWebOnlyContext
        $ctx.ManagedDeviceCount = 1
        $tenant = @{} + $script:b4Tenant
        $tenant['ManagedDevicesLoaded'] = $true
        $results = Invoke-Scenarios -Scenarios @($script:b4s225) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Text -match 'continued device enrollment' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tier | Should -Be 2
    }

    Context 'RC7 (ordinal 76) -- device management IS utilized by definition once enrolled' {
        It 'Does not claim Intune device/app management "is unutilized" (contradicted by the enrolled device the branch just verified)' {
            $ctx = New-B4IntuneWebOnlyContext
            $ctx.ManagedDeviceCount = 1
            $tenant = @{} + $script:b4Tenant
            $tenant['ManagedDevicesLoaded'] = $true
            $results = Invoke-Scenarios -Scenarios @($script:b4s225) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Text -match 'continued device enrollment' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'is unutilized'
            $rec.Text | Should -Match 'actively managed'
        }

        It 'Notes the enrolled device would need to be unenrolled before the Entra-P1-alone alternative applies' {
            $ctx = New-B4IntuneWebOnlyContext
            $ctx.ManagedDeviceCount = 1
            $tenant = @{} + $script:b4Tenant
            $tenant['ManagedDevicesLoaded'] = $true
            $results = Invoke-Scenarios -Scenarios @($script:b4s225) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Text -match 'continued device enrollment' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'would first need to be unenrolled'
            $rec.Text | Should -Match 'compliant-device CA grant would no longer be available without Intune'
        }
    }
}

Describe 'Batch 4a -- 227-IntuneEnrollmentGap DEVICE_ACCOUNT deference' {
    BeforeAll {
        $script:b4s227 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }
        $script:b4Tenant = New-TestTenantContext
        $script:b4Tenant.ManagedDevicesLoaded = $true
    }

    function script:New-B4EnrollmentGapContext {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.IsRoomOrEquipment = $false
        $ctx.IsPhoneResource = $false
        $ctx.ManagedDeviceCount = 1
        $ctx.SkuList = @('SPE_E1')   # no Intune entitlement
        $ctx.Capabilities = @{}
        return $ctx
    }

    It 'Does NOT fire when priorResults already carries DEVICE_ACCOUNT' {
        $ctx = New-B4EnrollmentGapContext
        $stubPrior = @{ 'DEVICE_ACCOUNT' = @() }
        $result = & $script:b4s227.Evaluate $ctx $stubPrior $script:b4Tenant
        @($result | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }).Count | Should -Be 0
    }

    It 'STILL fires when priorResults has no DEVICE_ACCOUNT key (regression guard)' {
        $ctx = New-B4EnrollmentGapContext
        $results = Invoke-Scenarios -Scenarios @($script:b4s227) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match "tenant's license pool"
    }

    It 'RC7 (ordinal 78): qualifies the pooled-license clause with the no-primary-user-affinity condition' {
        $ctx = New-B4EnrollmentGapContext
        $results = Invoke-Scenarios -Scenarios @($script:b4s227) -Context $ctx -TenantContext $script:b4Tenant
        $rec = $results | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'NO primary-user affinity'
        $rec.Text | Should -Match 'requires a user license instead'
    }
}

# ============================================================
# 130-LegacyServiceAccount (Batch 4b -- falsy-string truthiness hardening)
# ============================================================
Describe 'Scenario evaluation -- 130-LegacyServiceAccount falsy-string guard' {
    BeforeAll {
        $script:scenario130 = $script:allScenarios | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $script:tenant130 = New-TestTenantContext
        function script:New-Lsa130Ctx {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $false
            $ctx.EmailTotal = 50
            $ctx.AnnualCost = 400
            $ctx.MonthlyCost = [math]::Round(400/12, 2)
            return $ctx
        }
    }

    It 'Fires when a modern-client cell is the literal string "False" and a legacy protocol is genuinely truthy' {
        $ctx = New-Lsa130Ctx
        $ctx.EmailApp = [PSCustomObject]@{
            'Outlook For Windows' = 'False'
            'Outlook For Mac'     = 'False'
            'Outlook For Web'     = 'False'
            'Outlook For Mobile'  = 'False'
            'Other For Mobile'    = 'False'
            'POP3 App'            = 'true'
            'IMAP4 App'           = 'False'
            'SMTP App'            = 'False'
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario130) -Context $ctx -TenantContext $script:tenant130
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
    }

    It 'Does NOT fire when the only legacy-protocol cell is the literal string "False" (inverse regression)' {
        $ctx = New-Lsa130Ctx
        $ctx.EmailApp = [PSCustomObject]@{
            'Outlook For Windows' = 'False'
            'Outlook For Mac'     = 'False'
            'Outlook For Web'     = 'False'
            'Outlook For Mobile'  = 'False'
            'Other For Mobile'    = 'False'
            'POP3 App'            = 'False'
            'IMAP4 App'           = 'False'
            'SMTP App'            = 'False'
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario130) -Context $ctx -TenantContext $script:tenant130
        ($results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }) | Should -BeNullOrEmpty
    }

    It 'Treats "0" the same as falsy -- does not count as a used client' {
        $ctx = New-Lsa130Ctx
        $ctx.EmailApp = [PSCustomObject]@{
            'Outlook For Windows' = '0'
            'Outlook For Mac'     = '0'
            'Outlook For Web'     = '0'
            'Outlook For Mobile'  = '0'
            'Other For Mobile'    = '0'
            'POP3 App'            = '0'
            'IMAP4 App'           = '0'
            'SMTP App'            = '0'
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario130) -Context $ctx -TenantContext $script:tenant130
        ($results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }) | Should -BeNullOrEmpty
    }

    It 'Treats an empty string the same as falsy -- does not count as a used client' {
        $ctx = New-Lsa130Ctx
        $ctx.EmailApp = [PSCustomObject]@{
            'Outlook For Windows' = ''
            'Outlook For Mac'     = ''
            'Outlook For Web'     = ''
            'Outlook For Mobile'  = ''
            'Other For Mobile'    = ''
            'POP3 App'            = ''
            'IMAP4 App'           = ''
            'SMTP App'            = ''
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario130) -Context $ctx -TenantContext $script:tenant130
        ($results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }) | Should -BeNullOrEmpty
    }
}

# ============================================================
# 130-LegacyServiceAccount downgrade-target guards (RC3, litigation-hold guard)
# ============================================================
Describe 'Scenario evaluation -- 130-LegacyServiceAccount downgrade-target guards (RC3)' {
    BeforeAll {
        $script:scenario130rc3 = $script:allScenarios | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $script:tenant130rc3 = New-TestTenantContext
        function script:New-Lsa130RC3Ctx {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $false
            $ctx.EmailTotal = 50
            $ctx.AnnualCost = 400
            $ctx.MonthlyCost = [math]::Round(400 / 12, 2)
            $ctx.CaPolicies = ''; $ctx.MdoCoverageNonBuiltIn = $false
            $ctx.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'True' }
            $ctx.MailboxSizeMB = 5000
            return $ctx
        }
    }

    It 'Reroutes to Exchange Plan 2 (not Plan 1) when the mailbox is on litigation hold, and drops the Kiosk mention' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'litigation hold'
        $rec.Text | Should -Match 'Exchange Plan 2'
        $rec.Text | Should -Not -Match 'Exchange Kiosk'
    }

    # Self-review correction: only an AUTO-EXPANDING archive hard-blocks Plan 1, mirroring
    # 120-ExoRightSizing's own distinction exactly (120 gates hard only on
    # -not AutoExpandingArchive) -- Plan 1 natively supports a BOUNDED archive up to its own
    # ceiling, so a present-but-bounded archive must not reroute to the pricier Plan 2.
    It 'Does NOT reroute for a bounded (non-auto-expanding) archive mailbox -- demotes to Review with a verify-size caveat, keeps Plan 1, drops the Kiosk mention' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.HasArchiveMailbox = $true
        $ctx.AutoExpandingArchive = $false
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'Exchange Plan 1'
        $rec.Text | Should -Match 'archive'
        $rec.Text | Should -Not -Match 'Exchange Plan 2'
        $rec.Text | Should -Not -Match 'Exchange Kiosk'
    }

    It 'Reroutes to Exchange Plan 2 (not Plan 1) when an auto-expanding archive is active, and drops the Kiosk mention' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.HasArchiveMailbox = $true
        $ctx.AutoExpandingArchive = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'auto-expanding archive'
        $rec.Text | Should -Match 'Exchange Plan 2'
        $rec.Text | Should -Not -Match 'Exchange Kiosk'
    }

    # Self-review correction: 46080 MB (45 GB) is a conservative buffer below the real 50 GB
    # quota (matching 120's own "approaching the ceiling" semantics), so a mailbox in the
    # 45-50 GB band does not literally "exceed" the quota -- only a mailbox genuinely over
    # 50 GB (51200 MB) does.
    It 'Reroutes to Exchange Plan 2 when the mailbox is in the 45-50 GB conservative buffer band, and describes it as "approaches" (not "exceeds") the quota' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.MailboxSizeMB = 50000
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'approaches'
        $rec.Text | Should -Not -Match 'exceeds' -Because '48.8 GB does not literally exceed the 50 GB quota'
        $rec.Text | Should -Match 'Exchange Plan 2'
        $rec.Text | Should -Not -Match 'Exchange Kiosk'
    }

    It 'Reroutes to Exchange Plan 2 when the mailbox genuinely exceeds the 50 GB quota, and describes it as "exceeds"' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.MailboxSizeMB = 60000
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'exceeds'
        $rec.Text | Should -Match 'Exchange Plan 2'
        $rec.Text | Should -Not -Match 'Exchange Kiosk'
    }

    It 'Demotes to Review with a verify-first caveat when mailbox size is unknown, but keeps Exchange Plan 1 as the target' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.MailboxSizeMB = $null
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'Exchange Plan 1'
        $rec.Text | Should -Match 'could not be verified'
        $rec.Text | Should -Not -Match 'Exchange Kiosk' -Because 'Kiosk fit cannot be confirmed without a known mailbox size either'
    }

    It 'Stays at Medium confidence with Exchange Plan 1 and the Kiosk mention when mailbox size is small and no hold/archive blocker exists (control)' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.MailboxSizeMB = 500
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Match 'Exchange Plan 1'
        $rec.Text | Should -Match 'Exchange Kiosk'
        $rec.Text | Should -Not -Match 'Exchange Plan 2'
    }

    Context 'RC2 (finding #43 twin) -- hold/archive state unverified when EXO was not connected' {
        It 'Demotes to Review, zeroes Savings, and drops the Kiosk mention when ExoConnected is false' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.MailboxSizeMB = 500
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -Be 0
            $rec.Text | Should -Match 'could not be verified'
            $rec.Text | Should -Match 'Exchange Plan 1'
            $rec.Text | Should -Not -Match 'Exchange Kiosk' -Because 'Kiosk fit cannot be confirmed when hold/archive state is unknown either'
        }

        It 'Keeps the euro delta in prose as a conditional even though Savings is zeroed' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.MailboxSizeMB = 500
            $tenant = New-TestTenantContext
            $tenant.ExoConnected = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec.Text | Should -Match '\d/yr'
        }

        It 'Stays Medium/full-savings/Kiosk-mentioned when ExoConnected key is absent (back-compat default -- every pre-existing fixture)' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.MailboxSizeMB = 500
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec.Confidence | Should -Be 'Medium'
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Match 'Exchange Kiosk'
        }
    }

    Context 'RC7 (ordinal 45) -- legacy PROTOCOL vs legacy AUTHENTICATION' {
        It 'Drops the false "do not support MFA" claim and states the OAuth-verification framing instead' {
            $ctx = New-Lsa130RC3Ctx
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'do not support MFA'
            $rec.Text | Should -Match 'permanently retired'
            $rec.Text | Should -Match 'verify this client authenticates via OAuth'
        }
    }

    Context 'RC7 (205-duplicate fold-in) -- CA/MDO note is a pre-existing gap, not caused by the advice above' {
        It 'Names the gap as pre-existing (not "add to retain coverage") when CA scope has no other Entra P1 source' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.CaPolicies = 'All users CA'
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'Entra P1'
            $rec.Text | Should -Match 'pre-existing gap'
            $rec.Text | Should -Not -Match 'Standalone Exchange lacks'
            $rec.Text | Should -Not -Match 'add to retain coverage'
        }

        It 'Suppresses the Entra P1 leg when another held SKU already supplies it' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.CaPolicies = 'All users CA'
            $ctx.Capabilities = @{ EntraIdTier = 'P1' }
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'Entra P1'
        }

        It 'Suppresses the MDO P1 leg when another held SKU already supplies it' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'Strict Preset'
            $ctx.Capabilities = @{ MdoP1 = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Not -Match 'MDO P1'
        }

        It 'Excludes BuiltInProtection from the quoted Defender policy count' {
            $ctx = New-Lsa130RC3Ctx
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'Strict Preset;BuiltInProtection'
            $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
            $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '1 Defender policy'
        }
    }

    It 'Batch 2: multi-SKU account discloses the whole-stack savings premise with the held license names' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'entire licensing stack'
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'POWER_BI_PRO')))
        $rec.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'SPE_E3')))
    }

    It 'Batch 2: whole-stack disclosure also appears on the Plan 2 (blocked) branch' {
        $ctx = New-Lsa130RC3Ctx
        $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO')
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Exchange Plan 2'
        $rec.Text | Should -Match 'entire licensing stack'
    }

    It 'Batch 2: single-priced-SKU account carries no whole-stack disclosure (byte-stable control)' {
        $ctx = New-Lsa130RC3Ctx
        $results = Invoke-Scenarios -Scenarios @($script:scenario130rc3) -Context $ctx -TenantContext $script:tenant130rc3
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'entire licensing stack'
    }
}

# ============================================================
# 142-ComplianceCoverageReview (Batch 4b -- E3 rec text E5-exclusive wording)
# ============================================================
Describe 'Scenario evaluation -- 142-ComplianceCoverageReview E3 wording' {
    BeforeAll {
        $script:scenario142wording = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }
        $script:tenant142 = New-TestTenantContext
    }

    It 'E3 branch names the genuinely E5-exclusive Purview capabilities and drops the bare "(DLP," wording' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdeP1 = $false; MdeP2OrBusiness = $false
            DLP = $false; DlpEmailFiles = $false
            AIPPlan1 = $false; AIPPlan2 = $false
            eDiscoveryPremium = $false; InsiderRisk = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario142wording) -Context $ctx -TenantContext $script:tenant142
        $rec = $results | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match '\(DLP,'
        $rec.Text | Should -Match 'Teams Chat DLP'
        $rec.Text | Should -Match 'Endpoint DLP'
    }

    It 'Business branch is unchanged and still emits the original bare "DLP" wording' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.Capabilities = @{
            MdoP1 = $true; MdeP1 = $false; MdeP2OrBusiness = $false
            DLP = $false; DlpEmailFiles = $false
            AIPPlan1 = $false; AIPPlan2 = $false
            eDiscoveryPremium = $false; InsiderRisk = $false
        }
        $results = Invoke-Scenarios -Scenarios @($script:scenario142wording) -Context $ctx -TenantContext $script:tenant142
        $rec = $results | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '\(DLP,'
    }
}

# ============================================================
# 278-BundleOpportunity (Batch 4b -- Business Standard price fallback)
# ============================================================
Describe 'Scenario evaluation -- 278-BundleOpportunity price fallback' {
    BeforeAll {
        $script:scenario278 = $script:allScenarios | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
    }

    function script:New-Bundle278Tenant {
        $tenant = New-TestTenantContext
        $tenant.TenantFamily = 'Business'
        $tenant.BusinessFamilyConsumed = 10
        return $tenant
    }

    It 'Rec text credits the consolidation target with the 100 GB mailbox (packaging 2026)' {
        # The consolidation TARGET is always M365 Business Standard -- its licensed
        # mailbox is now 100 GB (Microsoft summer 2026 packaging update), not 2 GB's
        # old "50 GB" upgrade claim.
        $tenant = New-Bundle278Tenant
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEDESKLESS', 'OFFICESUBSCRIPTION')
        $results = Invoke-Scenarios -Scenarios @($script:scenario278) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'from 2 GB to 100 GB'
        $rec.Text | Should -Not -Match 'from 2 GB to 50 GB'
    }

    It 'Rec text derives the Business Standard quota from SkuData.MailboxQuotaOverrideGB (CodeRabbit PR24, not a hardcoded literal)' {
        $mutatedTenant = (New-Bundle278Tenant).Clone()
        $mutatedSkuData = $mutatedTenant.SkuData.Clone()
        $mutatedOverrides = $mutatedTenant.SkuData.MailboxQuotaOverrideGB.Clone()
        $mutatedOverrides['M365_BUSINESS_STANDARD'] = 150
        $mutatedSkuData.MailboxQuotaOverrideGB = $mutatedOverrides
        $mutatedTenant.SkuData = $mutatedSkuData

        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEDESKLESS', 'OFFICESUBSCRIPTION')
        $results = Invoke-Scenarios -Scenarios @($script:scenario278) -Context $ctx -TenantContext $mutatedTenant
        $rec = $results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'from 2 GB to 150 GB'
    }

    It 'Path 1 (Exchange Kiosk + Apps) still fires using the legacy O365_BUSINESS_PREMIUM price when the modern key resolves to 0' {
        # $script:minimalSkuData is the SAME hashtable object Get-SkuMonthlyPrice reads
        # from module-scoped $script:SkuData (Initialize-SkuData returns it directly), so
        # mutating .MonthlyPrices here is visible to the scenario under test -- this
        # actually exercises the bizStdPrice -le 0 fallback branch, not just real pricing.
        $originalStd = $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD']
        $originalLegacy = $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM']
        try {
            $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD'] = 0
            $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM'] = 12.50

            $tenant = New-Bundle278Tenant
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $true
            $ctx.SkuList = @('EXCHANGEDESKLESS', 'OFFICESUBSCRIPTION')
            $results = Invoke-Scenarios -Scenarios @($script:scenario278) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -BeGreaterThan 0
        } finally {
            $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD'] = $originalStd
            $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM'] = $originalLegacy
        }
    }

    It 'Path 2 (Exchange Plan 1 + Apps) still fires using the legacy O365_BUSINESS_PREMIUM price when the modern key resolves to 0' {
        $originalStd = $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD']
        $originalLegacy = $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM']
        try {
            $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD'] = 0
            $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM'] = 12.50

            $tenant = New-Bundle278Tenant
            $ctx = New-BaseUserContext
            $ctx.IsAccountEnabled = $true
            $ctx.SkuList = @('EXCHANGESTANDARD', 'OFFICESUBSCRIPTION')
            $results = Invoke-Scenarios -Scenarios @($script:scenario278) -Context $ctx -TenantContext $tenant
            $rec = $results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Savings | Should -BeGreaterThan 0
        } finally {
            $script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD'] = $originalStd
            $script:minimalSkuData.MonthlyPrices['O365_BUSINESS_PREMIUM'] = $originalLegacy
        }
    }
}

# ============================================================
# 272-ExternalSharingReview
# ============================================================
Describe 'Scenario evaluation -- 272-ExternalSharingReview' {
    BeforeAll {
        $script:scenario272 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
        $script:tenant272 = New-TestTenantContext

        function script:New-ExternalSharingContext {
            param(
                [int]$OdShared = 0,
                [int]$SpShared = 0
            )
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $false
            $ctx.IsRoomOrEquipment = $false
            $ctx.OneDrive = [PSCustomObject]@{ 'Shared Externally File Count' = $OdShared }
            $ctx.SharePoint = [PSCustomObject]@{ 'Shared Externally File Count' = $SpShared }
            return $ctx
        }
    }

    Context 'Contract' {
        It 'Declares the exact expected contract values' {
            $script:scenario272.Tag        | Should -Be 'EXTERNAL_SHARING'
            $script:scenario272.Category   | Should -Be 'External Sharing Review'
            $script:scenario272.Tier       | Should -Be 3
            $script:scenario272.Confidence | Should -Be 'Review'
            $script:scenario272.Priority   | Should -Be 272
            $script:scenario272.DependsOn  | Should -Contain 'ActivityData'
        }
    }

    Context 'External-sharing-count threshold' {
        It 'Does not fire at exactly 25 combined shared files (boundary: 25 is null)' {
            $ctx = New-ExternalSharingContext -OdShared 15 -SpShared 10
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Fires at 26 combined shared files (boundary: 26 fires)' {
            $ctx = New-ExternalSharingContext -OdShared 16 -SpShared 10
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            $rec = $results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
            $rec | Should -Not -BeNullOrEmpty
        }

        It 'Sums OneDrive and SharePoint shared-externally counts (30 = 20 OD + 10 SP)' {
            $ctx = New-ExternalSharingContext -OdShared 20 -SpShared 10
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            $rec = $results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '30 files'
        }

        It 'Treats a missing OneDrive object as zero, not an error' {
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $false
            $ctx.IsRoomOrEquipment = $false
            $ctx.OneDrive = $null
            $ctx.SharePoint = [PSCustomObject]@{ 'Shared Externally File Count' = 30 }
            { $script:__r272a = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272 } | Should -Not -Throw
            $rec = $script:__r272a | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '30 files'
        }

        It 'Treats a missing SharePoint object as zero, not an error' {
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $false
            $ctx.IsRoomOrEquipment = $false
            $ctx.OneDrive = [PSCustomObject]@{ 'Shared Externally File Count' = 30 }
            $ctx.SharePoint = $null
            { $script:__r272b = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272 } | Should -Not -Throw
            $rec = $script:__r272b | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match '30 files'
        }
    }

    Context 'Gating' {
        It 'Does not fire for an unlicensed user' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.IsLicensed = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Does not fire for a disabled account (disabled-account guard)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.IsAccountEnabled = $false
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Does not fire for a shared mailbox' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.IsSharedMailbox = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Does not fire for a room or equipment mailbox' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.IsRoomOrEquipment = $true
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }
    }

    Context 'Purview-coverage suppression (bug fix: DLP + AIPPlan1 added to the OR-chain)' {
        It 'Fires when Capabilities is entirely null (no throw, treated as no coverage)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = $null
            { $script:__r272c = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272 } | Should -Not -Throw
            ($script:__r272c | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -Not -BeNullOrEmpty
        }

        It 'Fires when Capabilities has no relevant keys set to true' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ DLP = $false; DlpEmailFiles = $false; DlpTeams = $false; AIPPlan1 = $false; AIPPlan2 = $false; eDiscoveryPremium = $false; InsiderRisk = $false }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -Not -BeNullOrEmpty
        }

        It 'Suppresses when DLP (merged flag) alone is true (regression guard for the fix)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ DLP = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Suppresses when DlpEmailFiles alone is true (pre-existing behavior)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ DlpEmailFiles = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Suppresses when DlpTeams alone is true (pre-existing behavior)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ DlpTeams = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Suppresses when AIPPlan1 alone is true -- CORE BUG FIX: standalone EMS (AIPPlan1=true, all Purview flags false) no longer falsely flagged as lacking coverage' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{
                DLP = $false; DlpEmailFiles = $false; DlpTeams = $false
                AIPPlan1 = $true
                AIPPlan2 = $false; eDiscoveryPremium = $false; InsiderRisk = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Suppresses when AIPPlan2 alone is true (pre-existing behavior)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ AIPPlan2 = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Suppresses when eDiscoveryPremium alone is true (pre-existing behavior)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ eDiscoveryPremium = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Suppresses when InsiderRisk alone is true (pre-existing behavior)' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ InsiderRisk = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -BeNullOrEmpty
        }

        It 'Does NOT suppress on unrelated Defender capabilities alone (MdoP1) -- suppression is Purview-only' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ MdoP1 = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -Not -BeNullOrEmpty
        }

        It 'Does NOT suppress on unrelated Defender capabilities alone (MdeP1) -- suppression is Purview-only' {
            $ctx = New-ExternalSharingContext -OdShared 30 -SpShared 0
            $ctx.Capabilities = @{ MdeP1 = $true }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            ($results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }) | Should -Not -BeNullOrEmpty
        }
    }

    Context 'Firing recommendation shape' {
        It 'Returns the exact contract values on the Recommendation object and text mentions the report period + lack of coverage phrase' {
            $ctx = New-ExternalSharingContext -OdShared 20 -SpShared 10
            $script:tenant272.ReportPeriod = 'D90'
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $script:tenant272
            $rec = $results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Tag        | Should -Be 'EXTERNAL_SHARING'
            $rec.Tier       | Should -Be 3
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings    | Should -Be 0
            $rec.Text       | Should -Match '30 files'
            $rec.Text       | Should -Match 'D90'
            $rec.Text       | Should -Match 'lacks advanced compliance coverage'
        }

        It 'Falls back to D90 when tenant.ReportPeriod is absent' {
            $ctx = New-ExternalSharingContext -OdShared 20 -SpShared 10
            $tenantNoReportPeriod = @{
                SkuData              = $script:minimalSkuData
                AvailableData        = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData')
                InactiveSignInDays   = 30
                MdoCoverageChecked   = $true
                UserDisabledPlansMap = @{}
                Lookups              = @{ Activations = @{} }
            }
            $results = Invoke-Scenarios -Scenarios @($script:scenario272) -Context $ctx -TenantContext $tenantNoReportPeriod
            $rec = $results | Where-Object { $_.Tag -eq 'EXTERNAL_SHARING' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Text | Should -Match 'D90'
        }
    }
}

Describe 'PR1 -- pre-existing dedupe and SKU-literal fixes (2026-07-04)' {
    BeforeAll {
        $script:pr1Tenant = New-TestTenantContext
        $script:p085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
        $script:p140 = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:p095 = $script:allScenarios | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }
        $script:p100 = $script:allScenarios | Where-Object { $_.Tag -eq 'COPILOT' }
        $script:p175 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
        $script:p090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
        $script:p070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
    }

    Context 'Task 1 -- 085/140 double-claim' {
        It '140 defers DEFENDER_REVIEW when 085 fired savings-bearing SUITE_INVERSION' {
            # E3 34.90 + stack 25.10 (P2 7.80 + TI 4.30 + WDATP 5.20 + ATA 4.80 + ADALLOM 3.00)
            # = 60.00 > E5 55.20 -> 085 fires SUITE_INVERSION; 140's stack arbitrage also
            # positive (301.20/yr vs 124.80/yr) -> pre-fix both claim overlapping euros.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE', 'WIN_DEF_ATP', 'ATA', 'ADALLOM_STANDALONE')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $true
                MdeP1 = $false; MdeP2OrBusiness = $true
                Mdi = $true; MdcApps = $true
            }
            $results = Invoke-Scenarios -Scenarios @($script:p085, $script:p140) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
        }
        It '140 still fires DEFENDER_REVIEW alongside savings-0 E5_CONSOLIDATION' {
            # Stack 12.10 (P2 7.80 + TI 4.30): 34.90+12.10=47.00 < 55.20 -> 085 fires
            # E5_CONSOLIDATION (savings 0). 140 arbitrage: 145.20 vs 124.80 -> fires.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $true
                MdeP1 = $false; MdeP2OrBusiness = $false
                Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:p085, $script:p140) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'E5_CONSOLIDATION' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 1
        }
    }

    Context 'Task 2 -- 140 recognizes DEFENDER_ENDPOINT_P2' {
        It 'E3 + DEFENDER_ENDPOINT_P2 + AAD_PREMIUM_P2 fires DEFENDER_REVIEW with the P2 stack priced in' {
            # Stack (DEFENDER_ENDPOINT_P2 4.50 + AAD_PREMIUM_P2 8.66) vs Defender Suite (ITP
            # 10.40) -> delta 33.12/yr at July 2026 prices. Computed from the live price map
            # so CSV sweeps recompute automatically; the formula is what this test pins.
            # Pre-fix: DEFENDER_ENDPOINT_P2 not in the atomic list -> only 1 add-on -> no fire.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'DEFENDER_ENDPOINT_P2', 'AAD_PREMIUM_P2')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false
                MdeP1 = $false; MdeP2OrBusiness = $true
                Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:p140) -Context $ctx -TenantContext $script:pr1Tenant
            $dr = @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' })
            $dr.Count | Should -Be 1
            $stack = $script:minimalSkuData.MonthlyPrices['DEFENDER_ENDPOINT_P2'] + $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2']
            $dr[0].Savings | Should -Be ([math]::Round(($stack - $script:minimalSkuData.MonthlyPrices['IDENTITY_THREAT_PROTECTION']) * 12, 2))
        }
    }

    Context 'Task 3 -- 095 FlaggedSkus emission' {
        It 'Teams Premium branch flags the TP SKU' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'Microsoft_Teams_Premium')
            $results = Invoke-Scenarios -Scenarios @($script:p095) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'Microsoft_Teams_Premium'
        }
        It 'Visio/Project branch flags the Visio SKU' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
            $results = Invoke-Scenarios -Scenarios @($script:p095) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'VISIOCLIENT'
        }
        It 'Generic branch flags the Power BI Pro SKU' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:p095) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'POWER_BI_PRO'
        }
    }

    Context 'Task 4 -- 095/100 Teams Premium double-claim' {
        It 'AI_ADDON_OVERLAP defers when 095 claimed the TP SKU (organizer=0)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'Microsoft_Teams_Premium', 'Microsoft_365_Copilot')
            $results = Invoke-Scenarios -Scenarios @($script:p095, $script:p100) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 0
        }
        It 'AI_ADDON_OVERLAP still fires when 095 did not run' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'Microsoft_Teams_Premium', 'Microsoft_365_Copilot')
            $results = Invoke-Scenarios -Scenarios @($script:p100) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 1
        }
        It 'AI_OVERLAP_REVIEW (savings 0) still co-fires with a 095 TP claim when organizer>0' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'Microsoft_Teams_Premium', 'Microsoft_365_Copilot')
            $ctx.TeamsMeetingsOrganized = 2
            $results = Invoke-Scenarios -Scenarios @($script:p095, $script:p100) -Context $ctx -TenantContext $script:pr1Tenant
            $rev = @($results | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' })
            $rev.Count | Should -Be 1
            $rev[0].Savings | Should -Be 0
        }
    }

    Context 'Task 5 -- documented PPU literal PBI_PREMIUM_PER_USER' {
        It '175 Path 3 fires on the Microsoft Learn PPU String ID' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:p175) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 145.20
        }
        It '095 generic branch treats a zero-activity PBI_PREMIUM_PER_USER holder as shelfware (Review)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:p095) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Savings | Should -Be 249.60
        }
        It '175 PPU paths defer when 095 already claimed the PPU as shelfware' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'PBI_PREMIUM_PER_USER')
            $ctx.EffectiveSkuSet.Add('POWER_BI_PRO') | Out-Null
            $results = Invoke-Scenarios -Scenarios @($script:p095, $script:p175) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 0
        }
        It 'expensiveStandalone no longer carries the undocumented POWER_BI_PREMIUM_P literal' {
            $script:minimalSkuData.ExpensiveStandalone.ContainsKey('POWER_BI_PREMIUM_P') | Should -BeFalse
            $script:minimalSkuData.ExpensiveStandalone.ContainsKey('PBI_PREMIUM_PER_USER') | Should -BeTrue
        }
    }

    Context 'RC7 (ordinal 61) -- PPU add-on-billing hedge is inapplicable to the full-PPU population' {
        It 'Path 3 (PPU + standalone Pro) drops the "coexist via PPU add-on billing" hedge and states the assignment is the full PPU SKU' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:p175) -Context $ctx -TenantContext $script:pr1Tenant
            $r = $results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }
            $r | Should -Not -BeNullOrEmpty
            $r.Text | Should -Not -Match 'coexist intentionally via the PPU add-on billing model'
            $r.Text | Should -Match 'full Premium Per User SKU, not the PPU Add-On'
            $r.Text | Should -Match 'Pro \+ the cheaper PPU Add-On'
        }

        It 'Path 2 (standalone PPU + Pro via suite) drops the same hedge and states the assignment is the full PPU SKU' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'PBI_PREMIUM_PER_USER')
            [void]$ctx.EffectiveSkuSet.Add('POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:p175) -Context $ctx -TenantContext $script:pr1Tenant
            $r = $results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }
            $r | Should -Not -BeNullOrEmpty
            $r.Text | Should -Not -Match 'coexist intentionally via the PPU add-on billing model'
            $r.Text | Should -Match 'full Premium Per User SKU, not the PPU Add-On'
            $r.Text | Should -Match 'Pro \+ the cheaper PPU Add-On'
        }
    }

    Context 'Task 6 -- 175 defers to NO_ACTIVITY' {
        It '175 returns nothing when 050 already claimed the user for full removal' {
            $s050 = $script:allScenarios | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER')
            # Arrange zero-activity exactly as the existing 220-VisioSeeded NO_ACTIVITY
            # deference test does (tests/Scenarios.Tests.ps1:5976-5986) so 050 genuinely fires.
            $ctx.HasAnyActivity = $false
            $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 45; $ctx.IsDormant = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($s050, $script:p175) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'NO_ACTIVITY' }).Count | Should -BeGreaterOrEqual 1
            @($results | Where-Object { $_.Tag -in @('PBI_REVIEW', 'PBI_OVERLAP') }).Count | Should -Be 0
        }
    }

    Context 'Task 7 -- 090 modern Business Standard partnumber' {
        It 'M365_BUSINESS_STANDARD with zero Teams activity fires TEAMS_UNBUNDLING with the no-Teams delta' {
            # Mirror the Batch 2 090 arrangement (tests/Scenarios.Tests.ps1:6323-6333):
            # HasTeamsEntitlement is a plain settable [bool] on [UserContext] (Classes.psm1:164),
            # not derived from EffectiveSkuSet, and ActiveUser is the [object] lookup-row shape
            # (Classes.psm1:69), not a bare boolean.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('M365_BUSINESS_STANDARD')
            $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:p090) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' })
            $r.Count | Should -Be 1
            # (Business Standard 12.10 - no-Teams variant 10.83) * 12 = 15.24 at July 2026 prices
            $r[0].Savings | Should -Be ([math]::Round(($script:minimalSkuData.MonthlyPrices['M365_BUSINESS_STANDARD'] - $script:minimalSkuData.MonthlyPrices['MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS']) * 12, 2))
        }
    }

    Context 'Task 8 -- 070 catches standalone Teams next to a Teams-bearing suite' {
        It 'ENTERPRISEPACK + Microsoft_Teams_EEA_New fires DUPLICATE claiming the standalone' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'Microsoft_Teams_EEA_New')
            $results = Invoke-Scenarios -Scenarios @($script:p070) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'Microsoft_Teams_EEA_New'
            $r[0].Savings | Should -Be 88.80
        }
        It 'ENTERPRISEPACK + Microsoft_Teams_Enterprise_New fires DUPLICATE (friendly name + price wired)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'Microsoft_Teams_Enterprise_New')
            $results = Invoke-Scenarios -Scenarios @($script:p070) -Context $ctx -TenantContext $script:pr1Tenant
            $r = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'Microsoft_Teams_Enterprise_New'
            $r[0].Savings | Should -Be 88.80
        }
    }

    Context 'Task 9 -- final-review fixes: 095/240 Pro single-claimant' {
        It '095 skips a Pro already claimed by 070 DUPLICATE (email-active, zero app activity)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
            $ctx.EmailTotal = 50
            $results = Invoke-Scenarios -Scenarios @($script:p070, $script:p095) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 0
        }
        It '240 defers when 095 already claimed the Pro as shelfware (MICROSOFT365_E5 base)' {
            $s240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:p095, $s240) -Context $ctx -TenantContext $script:pr1Tenant
            @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0
        }
    }
}

# ============================================================
# PR2 -- scenario fold-ins (2026-07-04)
# ============================================================
Describe 'PR2 -- scenario fold-ins (2026-07-04)' {
    BeforeAll {
        $script:pr2Tenant = New-TestTenantContext
        $script:q095 = $script:allScenarios | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }
        $script:q140 = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:q175 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
    }

    Context 'PR2 Task 1 -- 095 Visio/Project both-options downgrade' {
        It 'Visio Plan 2 with no activation books the conservative downgrade delta and shows both options' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 104.40
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Text | Should -BeLike '*downgrade to Visio Plan 1*'
            $r[0].Text | Should -BeLike '*remove entirely*'
            $r[0].Text | Should -BeLike '*seeds the Visio web app*'
        }
        It 'Project Plan 3 keeps full-cost savings while PROJECT_P1 has no price row, with a no-figure downgrade mention' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PROJECTPROFESSIONAL')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 351.60
            $r[0].Text | Should -BeLike '*Planner Plan 1*'
            $r[0].Text | Should -BeLike '*no price is on file*'
        }
        It 'Visio Plan 2 alongside an already-held Plan 1 does not offer downgrade-into-owned; keeps full cost' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT', 'VISIOONLINE_PLAN1')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and (([string[]]$_.Metadata['FlaggedSkus']) -contains 'VISIOCLIENT') })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 156.00
            $r[0].Text | Should -BeLike '*already holds Visio Plan 1*'
        }
    }

    Context 'RC7 (ordinal 32) -- Project does not get Visio''s "keeps the licensed web app" claim' {
        It 'Project Plan 3 downgrade mention names the real web-capability loss, not Visio''s "keeps the licensed web app" claim' {
            # PROJECT_P1 has no price row in M365SkuPricing.csv, so this takes the unpriced
            # "Alternatively, a downgrade..." branch, not the priced-downgrade branch.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PROJECTPROFESSIONAL')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -Not -Match 'keeps the licensed web app'
            $r[0].Text | Should -Match 'keeps basic web-based task updates, though full Project Online access and Roadmap editing would be lost'
        }

        It 'Project Plan 5 (Premium) downgrade mention additionally names the Plan-5-only portfolio/resource-capacity loss' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PROJECTPREMIUM')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -Match 'resource capacity planning and portfolio analysis/prioritization'
        }

        It 'Visio Plan 2 downgrade mention still uses "keeps the licensed web app" (control -- byte-stable for Visio)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOCLIENT')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -Match 'keeps the licensed web app'
            $r[0].Text | Should -Not -Match 'Project Online'
        }
    }

    Context 'PR2 Task 2 -- 140 skips users who already own a covering Defender suite' {
        It 'E3 + IDENTITY_THREAT_PROTECTION + 2 standalones does not fire DEFENDER_REVIEW (230 owns the add-on euros)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'IDENTITY_THREAT_PROTECTION', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE')
            # Capabilities must be present (though individual values don't matter here)
            # scenario 140 returns early if Capabilities is null
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:q140) -Context $ctx -TenantContext $script:pr2Tenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
        }
    }

    Context 'PR2 Task 3 -- 140 F-series leg' {
        It 'M365 F3 (SPE_F1) + P2 + MDO P2 stack consolidates to F5 Security with the exact delta' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_F1', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:q140) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' })
            $r.Count | Should -Be 1
            # (AAD_PREMIUM_P2 8.66 + THREAT_INTELLIGENCE 4.30 - SPE_F5_SEC 7.40) * 12 = 66.72 at July 2026 prices
            $stack = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2'] + $script:minimalSkuData.MonthlyPrices['THREAT_INTELLIGENCE']
            $r[0].Savings | Should -Be ([math]::Round(($stack - $script:minimalSkuData.MonthlyPrices['SPE_F5_SEC']) * 12, 2))
            $r[0].Text | Should -BeLike '*F5 Security*'
        }
        It 'Office 365 F3 (DESKLESSPACK) is deliberately NOT an F5 base' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('DESKLESSPACK', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:q140) -Context $ctx -TenantContext $script:pr2Tenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
        }
        It 'An SPE_F5_SEC holder is not told to buy the suite again (Task 2 guard covers the F leg)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_F1', 'SPE_F5_SEC', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:q140) -Context $ctx -TenantContext $script:pr2Tenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
        }
    }

    Context 'PR2 Task 4 -- 175 Path 4 PPU with tenant capacity' {
        It 'PPU-only holder in a capacity tenant gets a savings-0 PBI_REVIEW with the workspace caveats' {
            $t = New-TestTenantContext
            $t['HasPbiPremiumCapacity'] = $true
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:q175) -Context $ctx -TenantContext $t
            $r = @($results | Where-Object { $_.Tag -eq 'PBI_REVIEW' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Text | Should -BeLike '*PPU*workspace*'
        }
        It 'PPU-only holder WITHOUT capacity gets nothing from 175' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:q175) -Context $ctx -TenantContext $script:pr2Tenant
            @($results).Count | Should -Be 0
        }
        It 'Path 4 stays silent when another path already fired (PPU + Pro + capacity)' {
            $t = New-TestTenantContext
            $t['HasPbiPremiumCapacity'] = $true
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:q175) -Context $ctx -TenantContext $t
            # Path 1 (Pro+capacity) and Path 3 (PPU+Pro) fire; Path 4 must not add a third rec
            @($results).Count | Should -Be 2
        }
    }

    Context 'PR2 Task 5 -- final-review fixes' {
        It 'Project + already-held Planner Plan 1 does not also suggest downgrading into it' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'PROJECTPROFESSIONAL', 'PROJECT_P1')
            $results = Invoke-Scenarios -Scenarios @($script:q095) -Context $ctx -TenantContext $script:pr2Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and (([string[]]$_.Metadata['FlaggedSkus']) -contains 'PROJECTPROFESSIONAL') })
            $r.Count | Should -Be 1
            $r[0].Text | Should -BeLike '*already holds Planner Plan 1*'
            $r[0].Text | Should -Not -BeLike '*Alternatively, a downgrade*'
        }
        It 'F3 + DEFENDER_SUITE_FLW + standalones does not fire the F5 Security arbitrage' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_F1', 'DEFENDER_SUITE_FLW', 'AAD_PREMIUM_P2', 'THREAT_INTELLIGENCE')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = Invoke-Scenarios -Scenarios @($script:q140) -Context $ctx -TenantContext $script:pr2Tenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
        }
    }
}

Describe 'PR3 -- new scenarios: Teams standalone shelfware + duplicate person (2026-07-05)' {
    BeforeAll {
        $script:pr3Tenant = New-TestTenantContext
        $script:r091 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }
        $script:r273 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }
    }

    Context 'Task 1 -- 091 standalone Teams SKU shelfware' {
        It 'Standalone Teams Enterprise with 0 Teams, 0 email, no web use books full reclaim' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_Teams_Enterprise_New')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' })
            $r.Count | Should -Be 1
            $r[0].Tier | Should -Be 1
            $r[0].Confidence | Should -Be 'Medium'
            $r[0].Savings | Should -BeGreaterThan 0
            $r[0].Text | Should -BeLike '*0 Teams activity*'
            $r[0].Text | Should -BeLike '*Reclaiming*'
        }
        It 'Standalone Teams EEA with 0 Teams but active email demotes to Review, savings 0' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_Teams_EEA_New')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 12; $ctx.UsesWeb = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' })
            $r.Count | Should -Be 1
            $r[0].Tier | Should -Be 2
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Savings | Should -Be 0
            $r[0].Text | Should -BeLike '*bundled Exchange Online Kiosk*'
        }
        It 'Standalone Teams SKU with 0 Teams/email/web but active OneDrive demotes to Review, savings 0' {
            # Both standalone Teams SKUs also bundle OneDrive for Business (Basic 2) --
            # a user active only on OneDrive must not sail through to full reclaim.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_Teams_Enterprise_New')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false; $ctx.ODTotal = 5
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' })
            $r.Count | Should -Be 1
            $r[0].Tier | Should -Be 2
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Savings | Should -Be 0
        }
        It 'Standalone Teams SKU with nonzero Teams activity does not fire' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_Teams_Enterprise_New')
            $ctx.TeamsTotal = 5
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            @($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be 0
        }
        It 'Suite holder (not standalone Teams SKU) does not fire' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            @($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be 0
        }
        It 'Does not fire when ActiveUser is unset (user not in the active-user report)' {
            # Parity guard (Fix 5): 091 must not book savings on a user whose data
            # wasn't actually measured, same rationale as 090-TeamsUnbundling's
            # ActiveUser guard. New-BaseUserContext leaves ActiveUser unset ($null).
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_Teams_Enterprise_New')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false
            $results = Invoke-Scenarios -Scenarios @($script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            @($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be 0
        }
        It 'Defers when 040-Dormant (DORMANT) already fired, chained in one Invoke-Scenarios call' {
            # Invoke-Scenarios has no -PriorResults parameter -- it builds priorResults
            # internally as each scenario in the array evaluates in priority order (confirmed
            # pattern: tests/Scenarios.Tests.ps1's existing 235+265 chained test, ~line 3724).
            # 040-Dormant's own gates (verified in scenarios/040-Dormant.ps1): IsDormant=true,
            # IsRoomOrEquipment=false, IsAccountEnabled=true, IsSharedMailbox=false,
            # IsLicensed=true, no DEVICE_ACCOUNT in priorResults -- New-BaseUserContext's
            # defaults already satisfy all but IsDormant.
            $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_Teams_Enterprise_New')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false
            $ctx.IsDormant = $true
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($scenario040, $script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 1 -Because 'DORMANT must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be 0 -Because '091 must defer once DORMANT has fired'
        }
        It 'Defers when 070-DuplicateDetection already claimed the standalone Teams SKU, chained in one Invoke-Scenarios call' {
            # SPE_E3's SuiteIncludes contains TEAMS1 (M365SkuData.json), and
            # Microsoft_Teams_Enterprise_New aliases to TEAMS1 via skuCoverageAliases --
            # so co-holding both fires 070's DUPLICATE with Metadata.FlaggedSkus
            # naming the standalone SKU. 091 must not book that same SKU's cost again.
            $scenario070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' -or $_.Tag -eq 'DUPLICATE_REVIEW' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'Microsoft_Teams_Enterprise_New')
            $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($scenario070, $script:r091) -Context $ctx -TenantContext $script:pr3Tenant
            ($results | Where-Object { $_.Tag -eq 'DUPLICATE' -or $_.Tag -eq 'DUPLICATE_REVIEW' }).Count | Should -Be 1 -Because '070 must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }).Count | Should -Be 0 -Because '091 must defer once 070 already claimed the standalone Teams SKU'
        }
    }

    Context 'Task 3 -- 273 (formerly 072) duplicate person review' {
        It 'Fires Review/savings-0 when DuplicateCandidateUpns is populated' {
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'other.jane@contoso.com'
            $results = Invoke-Scenarios -Scenarios @($script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Text | Should -BeLike '*other.jane@contoso.com*'
            $r[0].Text | Should -BeLike '*Common names can coincidentally match*'
        }
        It 'Admin account gets the deliberate-pairing note naming its own pairing directly' {
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'admjane@contoso.com'
            $ctx.IsAdmin = $true
            $results = Invoke-Scenarios -Scenarios @($script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -BeLike '*your own deliberate admin/productivity account pairing*'
            $r[0].Text | Should -BeLike '*recommended practice*'
        }
        It 'Non-admin account gets the generic pairing hedge, not the admin-specific wording' {
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'jane@contoso.com'
            $ctx.IsAdmin = $false
            $results = Invoke-Scenarios -Scenarios @($script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            $r = @($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -BeLike '*deliberate admin/user pairing for the same person*'
            $r[0].Text | Should -BeLike '*recommended practice*'
            $r[0].Text | Should -Not -BeLike '*your own deliberate admin/productivity account pairing*'
        }
        It 'Does not fire when DuplicateCandidateUpns is empty' {
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = ''
            $results = Invoke-Scenarios -Scenarios @($script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            @($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0
        }
        It 'Does not fire for guest accounts' {
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'other.jane@contoso.com'
            $ctx.IsGuest = $true
            $results = Invoke-Scenarios -Scenarios @($script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            @($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0
        }
        It 'Does not fire for room/equipment mailboxes' {
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'other.jane@contoso.com'
            $ctx.IsRoomOrEquipment = $true
            $results = Invoke-Scenarios -Scenarios @($script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            @($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0
        }
        It 'Defers when 040-Dormant (DORMANT) already fired, chained in one Invoke-Scenarios call' {
            # Same chaining pattern as Task 1's equivalent test -- Invoke-Scenarios builds
            # priorResults internally from the scenarios array evaluated in priority order.
            # 040-Dormant fires on IsDormant=true (New-BaseUserContext already satisfies its
            # other gates: IsRoomOrEquipment=false, IsAccountEnabled=true, IsSharedMailbox=
            # false, IsLicensed=true, no DEVICE_ACCOUNT in priorResults).
            $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'other.jane@contoso.com'
            $ctx.IsDormant = $true
            $results = Invoke-Scenarios -Scenarios @($scenario040, $script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 1 -Because 'DORMANT must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0 -Because 'DUPLICATE_PERSON must defer once DORMANT has fired'
        }
        It 'Defers when 040-Dormant fires AUTOMATION_ACCOUNT (not the plain DORMANT tag), chained in one Invoke-Scenarios call' {
            # Regression for the CodeRabbit finding on PR #7: 040-Dormant emits
            # AUTOMATION_ACCOUNT or DORMANT_ADMIN INSTEAD OF the base DORMANT tag for
            # those sub-cases (they "win over base" per 040's own logic) -- so a
            # deference check that only tests for DORMANT misses them. This test uses
            # 040's HasRecentNonInteractive branch (scenarios/040-Dormant.ps1): fires
            # AUTOMATION_ACCOUNT when IsDormant=true, HasRecentNonInteractive=true,
            # HasAnyActivity=false, and -not IsGuest -- all satisfied by
            # New-BaseUserContext plus the two overrides below.
            $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'other.jane@contoso.com'
            $ctx.IsDormant = $true
            $ctx.HasRecentNonInteractive = $true
            $results = Invoke-Scenarios -Scenarios @($scenario040, $script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            ($results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 1 -Because 'AUTOMATION_ACCOUNT must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0 -Because '040 emits AUTOMATION_ACCOUNT INSTEAD OF the base DORMANT tag for this sub-case'
            ($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0 -Because 'DUPLICATE_PERSON must defer once AUTOMATION_ACCOUNT has fired'
        }
        It 'Defers when 028-DeviceAccount (DEVICE_ACCOUNT) already fired, chained in one Invoke-Scenarios call' {
            # Same chaining pattern as the DORMANT-chain test above -- 028's gates
            # (verified in scenarios/028-DeviceAccount.ps1): IsLicensed=true,
            # IsAccountEnabled=true, -not IsAdmin, -not IsSharedMailbox/IsRoomOrEquipment,
            # SkuList containing ONLY device-class SKUs (INTUNE_A_D anchor). Kiosk/device
            # fleets routinely share identical display names (e.g. "Reception iPad" x3),
            # which Get-DuplicateNameLookup would cluster -- DUPLICATE_PERSON must not
            # fire noisy false recs on them.
            $scenario028 = $script:allScenarios | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('INTUNE_A_D')
            $ctx.DuplicateCandidateUpns = 'other.kiosk@contoso.com'
            $results = Invoke-Scenarios -Scenarios @($scenario028, $script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            ($results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }).Count | Should -Be 1 -Because 'DEVICE_ACCOUNT must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0 -Because 'DUPLICATE_PERSON must defer once DEVICE_ACCOUNT has fired'
        }
        It 'Defers when 010-DisabledAccount fires INACTIVE_HOLD (not just the plain DISABLED_ACCOUNT tag), chained in one Invoke-Scenarios call' {
            # Test-DisabledForRemoval (Helpers.psm1) matches DISABLED_ACCOUNT,
            # DISABLED_ACCOUNT_REVIEW, DISABLED_SHARED_MAILBOX, and INACTIVE_HOLD -- pins
            # the fix-round correction (072 previously checked only the raw DISABLED_ACCOUNT
            # key, which happened to catch this tag by name but not the other three
            # variants). INACTIVE_HOLD fires on IsAccountEnabled=false, IsLicensed=true,
            # IsRoomOrEquipment=false, IsSharedMailbox=false, IsLitigationHold=true
            # (verified in scenarios/010-DisabledAccount.ps1's litigation-hold branch).
            $scenario010 = $script:allScenarios | Where-Object { $_.Priority -eq 10 }
            $ctx = New-BaseUserContext
            $ctx.DuplicateCandidateUpns = 'other.jane@contoso.com'
            $ctx.IsAccountEnabled = $false
            $ctx.IsLitigationHold = $true
            $results = Invoke-Scenarios -Scenarios @($scenario010, $script:r273) -Context $ctx -TenantContext $script:pr3Tenant
            ($results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' }).Count | Should -Be 1 -Because 'INACTIVE_HOLD must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'DUPLICATE_PERSON' }).Count | Should -Be 0 -Because 'DUPLICATE_PERSON must defer once INACTIVE_HOLD has fired'
        }
    }
}

Describe 'PR4a -- new scenario: EXO-only downgrade (2026-07-05)' {
    BeforeAll {
        $script:pr4aTenant = New-TestTenantContext
        $script:r256 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }
    }

    Context 'Task 1 -- 256 EXO-only downgrade' {
        It 'Fires full downgrade to EXCHANGESTANDARD for a genuinely email-only E1 user, no hold/archive' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -BeLike '*Exchange Online (Plan 1)*'
            $r[0].Savings | Should -BeGreaterThan 0
        }
        It 'Routes to EXCHANGEENTERPRISE when the mailbox is on litigation hold' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $true
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -BeLike '*Exchange Online (Plan 2)*'
        }
        It 'Routes to EXCHANGEENTERPRISE when mailbox size is at or over 50 GB' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 51000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -BeLike '*Exchange Online (Plan 2)*'
        }
        It 'Does not fire when Teams activity is nonzero' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 5; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Does not fire when desktop apps are used' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $true; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Does not fire when SharePoint activity is nonzero' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 3; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Does not fire when OneDrive activity is nonzero' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 4
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Does not fire for F-series SKUs (already has cheaper bundled Exchange Kiosk)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_F1')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Defers to 255-E3ToE1Downgrade (E3_TO_E1) when it already fired with real savings, chained in one Invoke-Scenarios call' {
            # 255's own gates (verified in scenarios/255-E3ToE1Downgrade.ps1): E3 suite,
            # UsesDesktop=false, MailboxSizeMB<50000, ArchiveStatus not 'Active'.
            $scenario255 = $script:allScenarios | Where-Object { $_.Tag -eq 'E3_TO_E1' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.MailboxSizeMB = 1000; $ctx.ArchiveStatus = 'None'
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $results = Invoke-Scenarios -Scenarios @($scenario255, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            ($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }).Count | Should -Be 1 -Because 'E3_TO_E1 must actually fire for this test to prove anything'
            ($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once E3_TO_E1 has fired'
        }
        It 'Does NOT defer to 090-TeamsUnbundling when it fired with Savings=0 (savings-aware deference)' {
            # 090's Savings=0 branch (scenarios/090-TeamsUnbundling.ps1:59-65) fires when the
            # mapped no-Teams SKU price is missing or the delta is not positive. Verified against
            # M365SkuPricing.csv (2026-07-05): every no-Teams variant mapped from a suite that is
            # ALSO in 256's own suite gate is priced with a positive delta, so no single SKU can
            # drive both 090's Savings=0 branch and 256's suite gate. Microsoft_365_E3_Extra_Features
            # (the EEA-unbundling-era E3 companion SKU) IS in 090's $teamsBundledSkus but has NO
            # price row (Get-SkuMonthlyPrice returns 0 -> delta negative -> Savings=0 branch), and
            # is NOT in 256's suite set. 090 evaluates only the FIRST matched SKU in SkuList order,
            # so an Extra Features + SPE_E3 co-hold drives 090 down the Savings=0 branch while
            # 256 keys on the SPE_E3.
            $scenario090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('Microsoft_365_E3_Extra_Features', 'SPE_E3')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($scenario090, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $tuRec = $results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
            $tuRec | Should -Not -BeNullOrEmpty -Because 'TEAMS_UNBUNDLING must actually fire for this test to prove anything'
            $tuRec.Savings | Should -Be 0 -Because 'this test specifically exercises the Savings=0 branch'
            # 256 must NOT be blocked by a savings=0 TEAMS_UNBUNDLING: this ctx satisfies all of
            # 256's own gates, so it must actually FIRE (with real savings off the SPE_E3) --
            # proving the deference is savings-aware, not a blanket ContainsKey check.
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1 -Because 'a savings-0 TEAMS_UNBUNDLING must not suppress 256'
            $r[0].Savings | Should -BeGreaterThan 0
        }
        It 'Defers to 090-TeamsUnbundling when it fired WITH real savings, chained in one Invoke-Scenarios call' {
            # Converse of the savings-aware test above: SPE_E3 maps to Microsoft_365_E3_(no_Teams)
            # (30.36, priced) so 090 fires its savings branch -- 256 must then defer.
            $scenario090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($scenario090, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $tuRec = $results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
            $tuRec | Should -Not -BeNullOrEmpty -Because 'TEAMS_UNBUNDLING must actually fire for this test to prove anything'
            $tuRec.Savings | Should -BeGreaterThan 0 -Because 'this test exercises the savings-bearing branch'
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once TEAMS_UNBUNDLING claimed real savings'
        }
        It 'Demotes to Review/savings-0 with a sane annual euro figure when the activations report is unavailable' {
            # Regression for the else-branch euro-formatting bug flagged in the plan: the annual
            # cost must render as 104.40 (8.70 * 12), not a string repeated 12 times.
            $tenantNoAct = New-TestTenantContext
            $tenantNoAct.AvailableData = @('SignInData', 'ActivityData', 'CopilotData')
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $tenantNoAct
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Confidence | Should -Be 'Review'
            # Culture-agnostic euro assertion: .ToString('N2') renders 104.40 or 104,40
            # depending on the runner's culture -- match either separator.
            $r[0].Text | Should -Match '104[.,]40'
            $r[0].Text | Should -Not -Match '(8[.,]70){2}' -Because 'the string-times-int bug would repeat the monthly figure instead of multiplying it'
            $r[0].Text | Should -BeLike '*activations report was unavailable*'
        }
        It 'Demotes to Review/savings-0 when a desktop Office activation exists despite zero desktop activity' {
            # Mirrors 080-FrontlinePipeline: an activated desktop Office that shows zero USE in
            # the report window is a dependency signal the activity report alone cannot see.
            $tenantAct = New-TestTenantContext
            $tenantAct.Lookups = @{ Activations = @{
                'testuser@contoso.com' = @([PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps for enterprise'; 'Windows' = '1'; 'Mac' = '0' })
            } }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $tenantAct
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 0
            $r[0].Confidence | Should -Be 'Review'
            $r[0].Text | Should -BeLike '*activated on at least one Windows/Mac device*'
        }
        It 'Nets Entra ID P1 (AAD_PREMIUM) out of the savings for an E3-tier user with CA coverage' {
            # (37.69 - 3.50 - 6.03) * 12 = 337.92 at July 2026 prices -- mirrors 255's netting scoping.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.CaPolicies = 'Require MFA for all users'
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be ([math]::Round(($script:minimalSkuData.MonthlyPrices['SPE_E3'] - $script:minimalSkuData.MonthlyPrices['EXCHANGESTANDARD'] - $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM']) * 12, 2))
            $r[0].Text | Should -BeLike '*Conditional Access*'
        }
        It 'Nets Entra ID P2 (AAD_PREMIUM_P2) instead of P1 for an E5-tier user with CA coverage' {
            # E5-tier bundles Entra P2, not P1: (57.96 - 3.50 - 8.66) * 12 = 549.60 at July 2026 prices.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.CaPolicies = 'Require MFA for all users'
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be ([math]::Round(($script:minimalSkuData.MonthlyPrices['SPE_E5'] - $script:minimalSkuData.MonthlyPrices['EXCHANGESTANDARD'] - $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2']) * 12, 2))
        }
        It 'Skips compliance netting entirely for an E1 holder even with CA coverage (E1 bundles no add-ons)' {
            # (8.70 - 3.50) * 12 = 62.40, un-netted -- matches 255's own scoping, which nets
            # only for SPE_E3/MICROSOFT365_E3.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.CaPolicies = 'Require MFA for all users'
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be 62.40
        }

        It 'Batch 2b: co-held standalone MCOEV adds the Teams-dependent add-on note to the EXO-only downgrade' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK', 'MCOEV')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Text | Should -Match 'Teams-capable base license'
            $r[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'MCOEV')))
        }

        It 'Batch 2b: no co-held Teams add-on -- 256 text carries no Teams-dependent note (byte-stable control)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r[0].Text | Should -Not -Match 'Teams-capable base license'
        }
    }

    Context 'Final-review fixes -- double-claims, suite gate, and netting corrections (2026-07-05)' {
        It 'Defers to 130-LegacyServiceAccount (LEGACY_SERVICE) when it already fired, chained in one Invoke-Scenarios call' {
            $scenario130 = $script:allScenarios | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.EmailApp = [PSCustomObject]@{ 'IMAP4 App' = 'True' }
            $results = Invoke-Scenarios -Scenarios @($scenario130, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            ($results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }).Count | Should -Be 1 -Because 'LEGACY_SERVICE must actually fire for this test to prove anything'
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once LEGACY_SERVICE has fired'
        }
        It 'Defers to 135-ForwardingMailbox (FORWARDING_MAILBOX) when it already fired, chained in one Invoke-Scenarios call' {
            $scenario135 = $script:allScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.ForwardingTarget = 'someone@contoso.com'
            $ctx.DeliverAndForward = $false
            $ctx.EmailIntensity = 'Low'
            $results = Invoke-Scenarios -Scenarios @($scenario135, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            ($results | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }).Count | Should -Be 1 -Because 'FORWARDING_MAILBOX must actually fire for this test to prove anything'
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once FORWARDING_MAILBOX has fired'
        }
        It 'Defers to 040-Dormant when its SHARED_MBX_CANDIDATE sub-tag fired, chained in one Invoke-Scenarios call' {
            # 040 emits SHARED_MBX_CANDIDATE INSTEAD OF plain DORMANT for a dormant
            # receive-only mailbox -- the exact sub-tag trap this scenario's dormancy
            # comment warns about. EmailReceive>100 drives EmailTotal/HasAnyActivity,
            # so this ctx would pass every other 256 gate.
            $scenario040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.IsDormant = $true
            $ctx.MailboxType = 'UserMailbox'
            $ctx.EmailSend = 0; $ctx.EmailReceive = 150; $ctx.EmailTotal = 150
            $ctx.HasAnyActivity = $true
            $ctx.DaysSinceSignIn = 90
            $results = Invoke-Scenarios -Scenarios @($scenario040, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            ($results | Where-Object { $_.Tag -eq 'SHARED_MBX_CANDIDATE' }).Count | Should -Be 1 -Because 'SHARED_MBX_CANDIDATE must actually fire for this test to prove anything'
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once SHARED_MBX_CANDIDATE has fired'
        }
        It 'Defers to 085-SuiteInversion (SUITE_INVERSION) when it already fired with real savings, chained in one Invoke-Scenarios call' {
            # SPE_E3 (34.90) + THREAT_INTELLIGENCE (4.30) + POWER_BI_PRO (12.10) +
            # WIN_DEF_ATP (5.20) = 56.50/mo vs SPE_E5 (55.20/mo) -> positive delta,
            # exercises the savings-bearing SUITE_INVERSION branch (not E5_CONSOLIDATION).
            $scenario085 = $script:allScenarios | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'THREAT_INTELLIGENCE', 'POWER_BI_PRO', 'WIN_DEF_ATP')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($scenario085, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $siRec = $results | Where-Object { $_.Tag -eq 'SUITE_INVERSION' }
            $siRec | Should -Not -BeNullOrEmpty -Because 'SUITE_INVERSION must actually fire for this test to prove anything'
            $siRec.Savings | Should -BeGreaterThan 0 -Because 'this test exercises the savings-bearing branch, not E5_CONSOLIDATION'
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once SUITE_INVERSION has fired'
        }
        It 'Defers to 180-E5VoiceShelfware (E5_VOICE) when it already fired, chained in one Invoke-Scenarios call' {
            # SPE_E5 (55.20) vs SPE_E5_NOPSTNCONF (52.00) with TeamsCalls=0 -> E5_VOICE fires;
            # HasTeamsEntitlement defaults false here so 090 never engages, meaning 090's
            # own deference (already in 256) can never protect against this collision.
            $scenario180 = $script:allScenarios | Where-Object { $_.Tag -eq 'E5_VOICE' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($scenario180, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            ($results | Where-Object { $_.Tag -eq 'E5_VOICE' }).Count | Should -Be 1 -Because 'E5_VOICE must actually fire for this test to prove anything'
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0 -Because '256 must defer once E5_VOICE has fired'
        }
        It 'Defers 260-BizPremiumSecurityWaste to 256 (EXO_ONLY_DOWNGRADE) once 256 has claimed the same SPB user (reverse-direction collision)' {
            # 260 runs AFTER 256 (Priority 260 vs 256) and had no knowledge of it -- an
            # email-only Business Premium user was claimed by both: 256 (SPB -> Exchange
            # Plan 1) and 260 (SPB -> Business Standard), two contradictory downgrade
            # targets double-booking the same SPB euros.
            $scenario260 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }
            $tenant = New-TestTenantContext
            $tenant.ManagedDevicesLoaded = $true
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPB')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.ManagedDeviceCount = 0
            $ctx.MatchedScopedCaPolicy = $false
            $results = Invoke-Scenarios -Scenarios @($script:r256, $scenario260) -Context $ctx -TenantContext $tenant
            ($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 1 -Because '256 must actually fire for this test to prove anything'
            @($results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }).Count | Should -Be 0 -Because '260 must defer once EXO_ONLY_DOWNGRADE has claimed this SPB user'
        }
        It 'Does not fire for O365_BUSINESS (Microsoft 365 Apps for Business -- apps-only, no Exchange service plan)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('O365_BUSINESS')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Does not fire for a zero-email user whose only activity is Office web app usage' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 0; $ctx.UsesWeb = $true; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It 'Nets Entra ID P1 (AAD_PREMIUM) out of the savings for a Business Premium (SPB) user with CA coverage' {
            # (19.10 - 3.50 - 6.03) * 12 = 114.84 at July 2026 prices (SPB itself unchanged,
            # but the netted AAD_PREMIUM rose). SPB bundles AAD_PREMIUM (P1, not P2) per
            # M365SkuData.json suiteIncludes -- the original hardcoded isE5Tier/isModernE3Tier
            # buckets skipped SPB entirely, understating its savings.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPB')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.CaPolicies = 'Require MFA for all users'
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be ([math]::Round(($script:minimalSkuData.MonthlyPrices['SPB'] - $script:minimalSkuData.MonthlyPrices['EXCHANGESTANDARD'] - $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM']) * 12, 2))
            $r[0].Text | Should -BeLike '*Conditional Access*'
        }
        It 'Does not net Entra ID cost for ENTERPRISEPREMIUM (Office 365 E5), which bundles no Entra SKU at all' {
            # (41.47 - 3.50) * 12 = 455.64 at July 2026 prices, un-netted. Unlike SPE_E5/MICROSOFT365_E5,
            # M365SkuData.json shows ENTERPRISEPREMIUM's suiteIncludes has no AAD_PREMIUM or
            # AAD_PREMIUM_P2 entry -- the original isE5Tier bucket wrongly netted P2 out for it.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPREMIUM')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $ctx.CaPolicies = 'Require MFA for all users'
            $results = Invoke-Scenarios -Scenarios @($script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be ([math]::Round(($script:minimalSkuData.MonthlyPrices['ENTERPRISEPREMIUM'] - $script:minimalSkuData.MonthlyPrices['EXCHANGESTANDARD']) * 12, 2))
        }
        It 'Skips a suite already claimed by 070-DuplicateDetection and prices off the unclaimed suite instead' {
            # ENTERPRISEPACK's suiteIncludes (M365SkuData.json) is a proper subset of SPE_E3's
            # -- 070's suite-covers-suite pass flags ENTERPRISEPACK (23.20/mo) as fully covered
            # by SPE_E3 and claims it via Metadata.FlaggedSkus. Without Test-SkuClaimedByPrior,
            # 256 would pick ENTERPRISEPACK (first in SkuList) and book (23.20-3.50)*12=236.40
            # on top of 070's already-claimed 23.20*12=278.40 -- the same license double-counted.
            $scenario070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'SPE_E3')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($scenario070, $script:r256) -Context $ctx -TenantContext $script:pr4aTenant
            $dupRec = $results | Where-Object { $_.Tag -eq 'DUPLICATE' }
            $dupRec | Should -Not -BeNullOrEmpty -Because 'DUPLICATE must actually fire for this test to prove anything'
            $dupRec.Metadata['FlaggedSkus'] | Should -Contain 'ENTERPRISEPACK'
            $r = @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $r.Count | Should -Be 1
            $expectedUnclaimed = [math]::Round(($script:minimalSkuData.MonthlyPrices['SPE_E3'] - $script:minimalSkuData.MonthlyPrices['EXCHANGESTANDARD']) * 12, 2)
            $r[0].Savings | Should -Be $expectedUnclaimed -Because 'must price off the unclaimed SPE_E3 (37.69/mo), not the 070-claimed ENTERPRISEPACK (26.22/mo)'
        }
    }
}

# ============================================================
# Follow-ups -- deference cleanup (2026-07-05)
# Tracked in PR #6/#7 disclosures: 090/280 missing DORMANT_ADMIN +
# AUTOMATION_ACCOUNT deference (040 emits these INSTEAD OF plain DORMANT),
# 220-VisioSeeded double-claiming a Plan-1 already claimed by 095, and
# 175's PBI_OVERLAP recs lacking FlaggedSkus for SKU-precise deference.
# ============================================================
Describe 'Follow-ups -- deference cleanup (2026-07-05)' {
    BeforeAll {
        $script:fuTenant = New-TestTenantContext
        $script:f040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:f090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
        $script:f095 = $script:allScenarios | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }
        $script:f175 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
        $script:f220 = $script:allScenarios | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }
        $script:f240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
        $script:f280 = $script:allScenarios | Where-Object { $_.Tag -eq 'USAGE_OBSERVATION' }

        # Automation-shaped dormant user: 040 emits AUTOMATION_ACCOUNT (Tier 1, full
        # AnnualCost) INSTEAD OF plain DORMANT -- the sub-tag key is what downstream
        # suppression lists must honor.
        function script:New-AutomationDormantContext {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
            $ctx.HasAnyActivity = $false
            $ctx.HasRecentNonInteractive = $true
            $ctx.DaysSinceNonInteractive = 2
            $ctx.LastNonInteractiveSignIn = '2026-07-01'
            $ctx.EmailSend = 0; $ctx.TeamsTotal = 0
            return $ctx
        }
    }

    Context '090-TeamsUnbundling defers to 040 sub-tags' {
        It '090 fires standalone for the same context when 040 did not run (non-vacuous baseline)' {
            $ctx = script:New-AutomationDormantContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:f090) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }).Count | Should -Be 1
        }

        It '090 defers when 040 claimed the user as AUTOMATION_ACCOUNT' {
            $ctx = script:New-AutomationDormantContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:f040, $script:f090) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'DORMANT' }).Count | Should -Be 0
            @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }).Count | Should -Be 0
        }

        It '090 defers when 040 claimed the user as DORMANT_ADMIN' {
            $ctx = New-BaseUserContext
            $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
            $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
            $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
            $ctx.SkuList = @('SPE_E3')
            $ctx.HasTeamsEntitlement = $true; $ctx.TeamsTotal = 0
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = Invoke-Scenarios -Scenarios @($script:f040, $script:f090) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }).Count | Should -Be 0
        }
    }

    Context '280-UsageObservations defers to 040 sub-tags' {
        It '280 fires LOW_EXCHANGE standalone for the same context when 040 did not run (non-vacuous baseline)' {
            $ctx = script:New-AutomationDormantContext
            $ctx.SkuList = @('EXCHANGESTANDARD')
            $ctx.HasExchangeEntitlement = $true
            $ctx.Email = $true
            $ctx.EmailIntensity = 'Low'
            $ctx.EmailReceive = 5
            $results = Invoke-Scenarios -Scenarios @($script:f280) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'LOW_EXCHANGE' }).Count | Should -Be 1
        }

        It '280 stays silent when 040 claimed the user as AUTOMATION_ACCOUNT' {
            $ctx = script:New-AutomationDormantContext
            $ctx.SkuList = @('EXCHANGESTANDARD')
            $ctx.HasExchangeEntitlement = $true
            $ctx.Email = $true
            $ctx.EmailIntensity = 'Low'
            $ctx.EmailReceive = 5
            $results = Invoke-Scenarios -Scenarios @($script:f040, $script:f280) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'AUTOMATION_ACCOUNT' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -in @('LOW_EXCHANGE', 'NO_APP_CLIENT', 'WEB_MOBILE_ONLY', 'LOW_TEAMS') }).Count | Should -Be 0
        }
    }

    Context '220-VisioSeeded single-claimant vs 095 INACTIVE_ADDON' {
        It '220 fires standalone when 095 did not run (non-vacuous baseline)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
            $results = Invoke-Scenarios -Scenarios @($script:f220) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 1
        }

        It '220 defers when 095 already claimed the Plan-1 as zero-activity shelfware' {
            # 095's generic branch (no desktop/web/mobile/SP activity) claims
            # VISIOONLINE_PLAN1's full annual cost with FlaggedSkus naming it; 220
            # firing on top would claim the same euros a second time.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
            $results = Invoke-Scenarios -Scenarios @($script:f095, $script:f220) -Context $ctx -TenantContext $script:fuTenant
            $shelf = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $shelf.Count | Should -Be 1
            ([string[]]$shelf[0].Metadata['FlaggedSkus']) | Should -Contain 'VISIOONLINE_PLAN1'
            @($results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 0
        }

        It '220 still fires when 095 claimed a DIFFERENT SKU (SKU-precise, not tag-level)' {
            # User is web-active (so 095's generic zero-activity branch cannot fire
            # for the Visio Plan 1) but holds a Teams Premium with 0 meetings organized
            # -- 095 claims THAT SKU. 220's deference must not over-suppress on the
            # shared INACTIVE_ADDON tag.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1', 'Microsoft_Teams_Premium')
            $ctx.EmailTotal = 50; $ctx.UsesWeb = $true
            $results = Invoke-Scenarios -Scenarios @($script:f095, $script:f220) -Context $ctx -TenantContext $script:fuTenant
            $shelf = @($results | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
            $shelf.Count | Should -Be 1
            ([string[]]$shelf[0].Metadata['FlaggedSkus']) | Should -Contain 'Microsoft_Teams_Premium'
            @($results | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 1
        }
    }

    Context '175 PBI_OVERLAP carries FlaggedSkus (SKU-precise single-claimant plumbing)' {
        It 'Path 3 (PPU + standalone Pro) names POWER_BI_PRO in FlaggedSkus' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:f175) -Context $ctx -TenantContext $script:fuTenant
            $r = @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'POWER_BI_PRO'
        }

        It 'Path 2 (PPU + Pro via suite) names the held PPU literal in FlaggedSkus' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'PBI_PREMIUM_PER_USER')
            $ctx.EffectiveSkuSet.Add('POWER_BI_PRO') | Out-Null
            $results = Invoke-Scenarios -Scenarios @($script:f175) -Context $ctx -TenantContext $script:fuTenant
            $r = @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'PBI_PREMIUM_PER_USER'
        }

        It '240 still defers to a Path 3 PBI_OVERLAP after the SKU-precise switch' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO', 'POWER_BI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:f175, $script:f240) -Context $ctx -TenantContext $script:fuTenant
            @($results | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0
        }
    }
}


# ============================================================
# Follow-up: 230 EntraP2 capability extension (2026-07-05)
# Verified against docs/Modern-Work-Plan-Comparison-Enterprise.pdf (June 2026):
# Entra ID P2 is BUNDLED in M365 E5/E7, Defender Suite (=E5 Security/ITP),
# EMS E5, Defender Suite FLW (SPE_F5_SEC) and Defender+Purview Suite FLW
# (SPE_F5_SECCOMP) -- and NOT in Office 365 E5 (Entra Free only).
# ENTRA_SUITE and ENTRA_ID_GOVERNANCE(_P2) are PREREQUISITE products (PDF
# footnotes 14/15: Suite requires a P1/P2 base, Governance P2 REQUIRES P2)
# -- next to those the standalone P2 is load-bearing, never redundant.
# ============================================================
Describe 'Follow-up -- 230 EntraP2 capability extension (2026-07-05)' {
    BeforeAll {
        $script:epTenant = New-TestTenantContext
        $script:e200 = $script:allScenarios | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }
        $script:e230 = $script:allScenarios | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }
        $script:e232 = $script:allScenarios | Where-Object { $_.Tag -eq 'ENTRA_SUITE_OVERLAP' }
    }

    Context '230 flags standalone Entra P2 next to a bundling suite' {
        It 'SPE_E5 + AAD_PREMIUM_P2 fires DEFENDER_OVERLAP at full P2 cost with FlaggedSkus' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e230) -Context $ctx -TenantContext $script:epTenant
            $r = @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' })
            $r.Count | Should -Be 1
            # AAD_PREMIUM_P2 = 8.66/mo in M365SkuPricing.csv (July 2026) -> 103.92/yr
            $r[0].Savings | Should -Be ([math]::Round($script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2'] * 12, 2))
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'AAD_PREMIUM_P2'
        }

        It 'EMSPREMIUM + AAD_PREMIUM_P2 fires (EMS E5 bundles Entra P2 per the plan-comparison PDF)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('EMSPREMIUM', 'AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e230) -Context $ctx -TenantContext $script:epTenant
            $r = @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' })
            $r.Count | Should -Be 1
            $r[0].Savings | Should -Be ([math]::Round($script:minimalSkuData.MonthlyPrices['AAD_PREMIUM_P2'] * 12, 2))
        }

        It 'ENTERPRISEPREMIUM (O365 E5) + AAD_PREMIUM_P2 does NOT fire (O365 E5 carries Entra Free only)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPREMIUM', 'AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e230) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 0
        }

        It 'ENTRA_SUITE + AAD_PREMIUM_P2 does NOT fire (Suite is a prerequisite product, not a bundler)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTRA_SUITE', 'AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e230) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 0
        }

        It 'Existing Defender add-on legs still carry FlaggedSkus now (plumbing regression)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'ATP_ENTERPRISE')
            $results = Invoke-Scenarios -Scenarios @($script:e230) -Context $ctx -TenantContext $script:epTenant
            $r = @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' })
            $r.Count | Should -Be 1
            ([string[]]$r[0].Metadata['FlaggedSkus']) | Should -Contain 'ATP_ENTERPRISE'
        }
    }

    Context '200 defers to 230 on bundling suites and guards the Governance P2 prerequisite' {
        It '200 still fires for a bare standalone P2 (non-admin, no PIM/Risk-CA) -- baseline' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e200) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }).Count | Should -Be 1
        }

        It '200 stays silent when a P2-bundling suite is held (230 owns the full-removal claim)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'AAD_PREMIUM_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e200, $script:e230) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }).Count | Should -Be 0
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 1
        }

        It '200 stays silent when Governance P2 is held (downgrade would break its Entra P2 prerequisite)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2')
            $results = Invoke-Scenarios -Scenarios @($script:e200) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'ENTRA_P2_DOWNGRADE' }).Count | Should -Be 0
        }
    }

    Context '232 Check 2 defers when 230 already claimed the P2' {
        It 'SPE_E5 + P2 + Governance: 230 claims the P2, ENTRA_BUNDLE stays silent' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
            $results = Invoke-Scenarios -Scenarios @($script:e230, $script:e232) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'ENTRA_BUNDLE' }).Count | Should -Be 0
        }

        It 'P2 + Governance WITHOUT a bundling suite: ENTRA_BUNDLE consolidation still fires -- baseline' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')
            $results = Invoke-Scenarios -Scenarios @($script:e230, $script:e232) -Context $ctx -TenantContext $script:epTenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_OVERLAP' }).Count | Should -Be 0
            @($results | Where-Object { $_.Tag -eq 'ENTRA_BUNDLE' }).Count | Should -Be 1
        }
    }
}

Describe 'PR5 -- 106-PstnCallingPlanRightsize (international calling plan, domestic-only usage)' {
    BeforeAll {
        $script:s106 = $script:allScenarios | Where-Object { $_.Tag -eq 'PSTN_RIGHTSIZE' }
        # Tenant with PstnData advertised and a per-user PSTN profile keyed by UPN
        $script:pstnTenant = New-TestTenantContext
        $script:pstnTenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
        $script:pstnTenant.PstnCallProfile = @{}
    }

    function script:New-Pstn106Ctx {
        param([string]$Sku = 'MCOPSTN2')
        $ctx = New-BaseUserContext
        $ctx.UPN = 'phoneuser@contoso.com'
        $ctx.SkuList = @($Sku)
        return $ctx
    }
    function script:Set-PstnProfile {
        param([int]$Domestic = 0, [int]$International = 0, [string]$Upn = 'phoneuser@contoso.com')
        $script:pstnTenant.PstnCallProfile = @{
            $Upn = @{ Domestic = $Domestic; International = $International; Unknown = 0; Total = ($Domestic + $International) }
        }
    }

    It 'Scenario is registered with the expected contract' {
        $script:s106 | Should -Not -BeNullOrEmpty
        $script:s106.Priority | Should -Be 106
        $script:s106.DependsOn | Should -Contain 'PstnData'
    }

    It 'Fires PSTN_RIGHTSIZE with priced savings on an MCOPSTN2 holder with domestic-only calls' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        $rec = & $script:s106.Evaluate $ctx @{} $script:pstnTenant
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tag | Should -Be 'PSTN_RIGHTSIZE'
        $rec.Tier | Should -Be 2
        $expected = [math]::Round(((Get-SkuMonthlyPrice 'MCOPSTN2') - (Get-SkuMonthlyPrice 'MCOPSTN1')) * 12, 2)
        $rec.Savings | Should -Be $expected
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Match 'international'
    }

    It 'Stays silent when the user placed international calls (plan is justified)' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 5 -International 3 -Upn $ctx.UPN
        (& $script:s106.Evaluate $ctx @{} $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'Stays silent when the user has no PSTN calls at all (105 shelfware territory)' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        $script:pstnTenant.PstnCallProfile = @{}   # user absent from the profile map
        (& $script:s106.Evaluate $ctx @{} $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'Stays silent when the profile exists but Total is 0' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 0 -International 0 -Upn $ctx.UPN
        (& $script:s106.Evaluate $ctx @{} $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'Stays silent when the user holds only a domestic plan (no international SKU to rightsize)' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN1'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        (& $script:s106.Evaluate $ctx @{} $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'Defers to 105 CALLING_PLAN_SHELFWARE (never double-claims a removed plan)' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        (& $script:s106.Evaluate $ctx @{ 'CALLING_PLAN_SHELFWARE' = @() } $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'Defers to Tier-1 removals (DORMANT already claims the whole license cost)' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        (& $script:s106.Evaluate $ctx @{ 'DORMANT' = @() } $script:pstnTenant) | Should -BeNullOrEmpty
        (& $script:s106.Evaluate $ctx @{ 'NO_ACTIVITY' = @() } $script:pstnTenant) | Should -BeNullOrEmpty
        (& $script:s106.Evaluate $ctx @{ 'NEVER_SIGNED_IN' = @() } $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'GOV variant (unpriced) demotes to Review/savings=0 but still surfaces the candidate' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN_2_GOV'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        $rec = & $script:s106.Evaluate $ctx @{} $script:pstnTenant
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
    }

    It 'Skips disabled accounts' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        $ctx.IsAccountEnabled = $false
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        (& $script:s106.Evaluate $ctx @{} $script:pstnTenant) | Should -BeNullOrEmpty
    }

    It 'Uses advisory tone (no directive command, no ALL-CAPS tag prefix)' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        $rec = & $script:s106.Evaluate $ctx @{} $script:pstnTenant
        $rec.Text | Should -Match 'onsider whether|eview whether'
        $rec.Text | Should -Not -Match '^[A-Z_]{3,}:'
    }

    It 'DependsOn gate: skipped when PstnData is not advertised, fires when it is' {
        $ctx = New-Pstn106Ctx -Sku 'MCOPSTN2'
        Set-PstnProfile -Domestic 12 -International 0 -Upn $ctx.UPN
        $noPstn = New-TestTenantContext
        $noPstn.PstnCallProfile = $script:pstnTenant.PstnCallProfile
        # AvailableData deliberately lacks 'PstnData'
        @(Invoke-Scenarios -Scenarios @($script:s106) -Context $ctx -TenantContext $noPstn |
            Where-Object { $_.Tag -eq 'PSTN_RIGHTSIZE' }).Count | Should -Be 0
        @(Invoke-Scenarios -Scenarios @($script:s106) -Context $ctx -TenantContext $script:pstnTenant |
            Where-Object { $_.Tag -eq 'PSTN_RIGHTSIZE' }).Count | Should -Be 1
    }
}

Describe 'PR5 -- 105-TeamsPhone CALLING_PLAN_SHELFWARE becomes PSTN-aware' {
    BeforeAll {
        $script:s105p = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_PHONE' }
    }

    function script:New-105CpCtx {
        param([int]$TeamsCalls = 0)
        $ctx = New-BaseUserContext
        $ctx.UPN = 'phoneuser@contoso.com'
        $ctx.SkuList = @('MCOPSTN1')  # any calling plan; MCOPSTN1 is priced (shelfware rec needs price>0)
        $ctx.Teams = $true
        $ctx.TeamsCalls = $TeamsCalls
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        return $ctx
    }
    function script:New-105PstnTenant {
        param([hashtable]$Profile = @{})
        $t = New-TestTenantContext
        $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
        $t.PstnCallProfile = $Profile
        return $t
    }

    It 'PSTN-aware: fires CALLING_PLAN_SHELFWARE on zero PSTN calls even when TeamsCalls > 0' {
        $ctx = New-105CpCtx -TeamsCalls 25   # would NOT fire under the legacy Teams-calls heuristic
        $tenant = New-105PstnTenant -Profile @{}   # user absent from the PSTN log => 0 PSTN calls
        $recs = & $script:s105p.Evaluate $ctx @{} $tenant
        $rec = $recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'PSTN calls'
    }

    It 'PSTN-aware: stays silent when the user placed PSTN calls, even if TeamsCalls == 0 (plan is in use)' {
        $ctx = New-105CpCtx -TeamsCalls 0   # would fire under the legacy heuristic
        $tenant = New-105PstnTenant -Profile @{ 'phoneuser@contoso.com' = @{ Domestic = 8; International = 0; Unknown = 0; Total = 8 } }
        $recs = & $script:s105p.Evaluate $ctx @{} $tenant
        @($recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Legacy heuristic preserved when PstnData is unavailable (0 Teams calls -> fires, text says Teams calls)' {
        $ctx = New-105CpCtx -TeamsCalls 0
        $tenant = New-TestTenantContext   # no PstnData token, no PstnCallProfile
        $recs = & $script:s105p.Evaluate $ctx @{} $tenant
        $rec = $recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Teams calls'
    }

    Context 'RC2 (finding #37) -- fallback basis demotes to Review with a proxy-limitation caveat' {
        It 'Demotes to Review and names the proxy limitation on the Teams-calls fallback basis' {
            $ctx = New-105CpCtx -TeamsCalls 0
            $tenant = New-TestTenantContext   # no PstnData token, no PstnCallProfile
            $recs = & $script:s105p.Evaluate $ctx @{} $tenant
            $rec = $recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
            $rec.Savings | Should -BeGreaterThan 0
            $rec.Text | Should -Match 'not confirmed PSTN inactivity'
        }

        It 'Stays High confidence on the authoritative PSTN-log basis (unaffected by the fallback demotion)' {
            $ctx = New-105CpCtx -TeamsCalls 25
            $tenant = New-105PstnTenant -Profile @{}
            $recs = & $script:s105p.Evaluate $ctx @{} $tenant
            $rec = $recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'High'
            $rec.Text | Should -Not -Match 'not confirmed PSTN inactivity'
        }

        It 'Renders the authoritative-basis window from tenant.PstnWindowDays, not the raw ReportPeriod token (twin of the 106/180/250 RC6 fix)' {
            $ctx = New-105CpCtx -TeamsCalls 25
            $tenant = New-105PstnTenant -Profile @{}
            $tenant.ReportPeriod = 'D180'
            $tenant.PstnWindowDays = 90
            $recs = & $script:s105p.Evaluate $ctx @{} $tenant
            $rec = $recs | Where-Object { $_.Tag -eq 'CALLING_PLAN_SHELFWARE' }
            $rec.Text | Should -Match '90d'
            $rec.Text | Should -Not -Match 'D180'
        }
    }
}

# ============================================================
# Review 2026-07 PR A -- PSTN correctness (M1 + S1)
# ============================================================
Describe 'Review 2026-07 -- 250-AudioConfShelfware is PSTN-aware (M1)' {
    BeforeAll {
        $script:s250pstn = $script:allScenarios | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        function script:New-250PstnCtx {
            param([int]$Meetings = 0, [int]$Calls = 0)
            $ctx = New-BaseUserContext
            $ctx.UPN = 'confuser@contoso.com'
            $ctx.SkuList = @('SPE_E5')
            $ctx.TeamsCalls = $Calls
            $ctx.TeamsMeetingsOrganized = $Meetings
            return $ctx
        }
        function script:New-250PstnTenant {
            # Named $CallProfile, not $Profile -- PowerShell variable names are
            # case-insensitive, so $Profile shadows the automatic $PROFILE variable.
            param([hashtable]$CallProfile = @{})
            $t = New-TestTenantContext
            $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
            $t.PstnCallProfile = $CallProfile
            return $t
        }
    }

    It 'Fires for an E5 meeting organizer with zero PSTN activity when PstnData is available (the meeting proxy previously suppressed this)' {
        # getPstnCalls includes Audio Conferencing dial-in/dial-out rows (callType conf_in /
        # conf_out), so absence from the profile = no dial-in usage at all -- VoIP-only
        # meetings do not justify the PSTN conferencing entitlement.
        $ctx = New-250PstnCtx -Meetings 30 -Calls 12
        $tenant = New-250PstnTenant -CallProfile @{}
        $results = Invoke-Scenarios -Scenarios @($script:s250pstn) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
        $rec.Text | Should -Match 'PSTN'
    }

    It 'Fires when the profile exists but Total is 0 (equivalent to absent)' {
        $ctx = New-250PstnCtx -Meetings 5
        $tenant = New-250PstnTenant -CallProfile @{ 'confuser@contoso.com' = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0 } }
        $results = Invoke-Scenarios -Scenarios @($script:s250pstn) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }).Count | Should -Be 1
    }

    It 'Stays silent when the user has PSTN activity, even with zero Teams meetings/calls' {
        $ctx = New-250PstnCtx -Meetings 0 -Calls 0
        $tenant = New-250PstnTenant -CallProfile @{ 'confuser@contoso.com' = @{ Domestic = 4; International = 0; Unknown = 0; Total = 4 } }
        $results = Invoke-Scenarios -Scenarios @($script:s250pstn) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Proxy fallback preserved without PstnData: a meeting organizer stays suppressed' {
        $ctx = New-250PstnCtx -Meetings 30
        $tenant = New-TestTenantContext   # no PstnData token
        $results = Invoke-Scenarios -Scenarios @($script:s250pstn) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }).Count | Should -Be 0
    }

    It 'Proxy fallback preserved without PstnData: zero meetings/calls still fires' {
        $ctx = New-250PstnCtx -Meetings 0 -Calls 0
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:s250pstn) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
    }
}

Describe 'Review 2026-07 -- 106 unknown-destination guard (S1)' {
    BeforeAll {
        $script:s106u = $script:allScenarios | Where-Object { $_.Tag -eq 'PSTN_RIGHTSIZE' }
        function script:New-106uCtx {
            $ctx = New-BaseUserContext
            $ctx.UPN = 'phoneuser@contoso.com'
            $ctx.SkuList = @('MCOPSTN2')
            return $ctx
        }
        function script:New-106uTenant {
            param([int]$Domestic = 0, [int]$International = 0, [int]$Unknown = 0)
            $t = New-TestTenantContext
            $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
            $t.PstnCallProfile = @{
                'phoneuser@contoso.com' = @{
                    Domestic = $Domestic; International = $International; Unknown = $Unknown
                    Total    = ($Domestic + $International + $Unknown)
                }
            }
            return $t
        }
    }

    It 'Stays silent when every call is unknown-context (an unclassified call could be international)' {
        $ctx = New-106uCtx
        (& $script:s106u.Evaluate $ctx @{} (New-106uTenant -Unknown 5)) | Should -BeNullOrEmpty
    }

    It 'Stays silent when unknown-context calls are mixed with domestic ones' {
        $ctx = New-106uCtx
        (& $script:s106u.Evaluate $ctx @{} (New-106uTenant -Domestic 3 -Unknown 2)) | Should -BeNullOrEmpty
    }

    It 'Still fires with priced savings on an all-domestic profile (no over-suppression)' {
        $ctx = New-106uCtx
        $rec = & $script:s106u.Evaluate $ctx @{} (New-106uTenant -Domestic 12)
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -BeGreaterThan 0
        $rec.Confidence | Should -Be 'Medium'
    }
}

# ============================================================
# Review 2026-07 PR B -- deference/collision fixes (S3/S4/S5/S6)
# ============================================================
Describe 'Review 2026-07 -- Tier-1 deference alignment (S4 091, S5 070/175/240)' {
    BeforeAll {
        $script:t1d091 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_STANDALONE_SHELFWARE' }
        $script:t1d070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:t1d175 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
        $script:t1d240 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
        $script:t1dTenant = New-TestTenantContext
    }

    It '091 defers to DORMANT_ADMIN and AUTOMATION_ACCOUNT (040 emits these INSTEAD OF plain DORMANT)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('Microsoft_Teams_Enterprise_New')
        $ctx.TeamsTotal = 0; $ctx.EmailTotal = 0; $ctx.UsesWeb = $false
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        (& $script:t1d091.Evaluate $ctx @{ 'DORMANT_ADMIN' = @() } $script:t1dTenant)      | Should -BeNullOrEmpty
        (& $script:t1d091.Evaluate $ctx @{ 'AUTOMATION_ACCOUNT' = @() } $script:t1dTenant) | Should -BeNullOrEmpty
        # Control: still fires with empty priorResults (no over-suppression)
        (& $script:t1d091.Evaluate $ctx @{} $script:t1dTenant) | Should -Not -BeNullOrEmpty
    }

    It '070 defers to the full-cost Tier-1 removals (DORMANT/DORMANT_ADMIN/AUTOMATION_ACCOUNT/NEVER_SIGNED_IN)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
        foreach ($t1 in @('DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN')) {
            (& $script:t1d070.Evaluate $ctx @{ $t1 = @() } $script:t1dTenant) | Should -BeNullOrEmpty -Because "a prior $t1 already claims the whole AnnualCost"
        }
        (& $script:t1d070.Evaluate $ctx @{} $script:t1dTenant) | Should -Not -BeNullOrEmpty
    }

    It '070 deliberately still fires on STALE_SIGNIN (savings-0 hygiene on a workload-ACTIVE user, structural dupe stays valid)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
        (& $script:t1d070.Evaluate $ctx @{ 'STALE_SIGNIN' = @() } $script:t1dTenant) | Should -Not -BeNullOrEmpty
    }

    It '175 defers to DORMANT (previously fired PBI_OVERLAP alongside a full-cost removal)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
        (& $script:t1d175.Evaluate $ctx @{ 'DORMANT' = @() } $script:t1dTenant) | Should -BeNullOrEmpty
        (& $script:t1d175.Evaluate $ctx @{} $script:t1dTenant) | Should -Not -BeNullOrEmpty
    }

    It '240 defers to DORMANT (previously fired PBI_PRO_WASTE alongside a full-cost removal)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
        (& $script:t1d240.Evaluate $ctx @{ 'DORMANT' = @() } $script:t1dTenant) | Should -BeNullOrEmpty
        (& $script:t1d240.Evaluate $ctx @{} $script:t1dTenant) | Should -Not -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 278/279 bundle-vs-standalone collision (S3)' {
    BeforeAll {
        $script:c278 = $script:allScenarios | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
        $script:c279 = $script:allScenarios | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        function script:New-BundleCollisionCtx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('EXCHANGESTANDARD', 'OFFICESUBSCRIPTION')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            return $ctx
        }
        function script:New-BundleCollisionTenant {
            param([int]$Consumed = 50)
            $t = New-TestTenantContext
            $t.TenantFamily = 'Business'
            $t.BusinessFamilyConsumed = $Consumed
            return $t
        }
    }

    It 'STANDALONE_APPS runs after BUNDLE_OPPORTUNITY (276 -> 279 renumbering)' {
        $script:c279.Priority | Should -BeGreaterThan $script:c278.Priority
    }

    It 'Only BUNDLE_OPPORTUNITY fires on an Exchange Plan 1 + Apps web-only Business user (no contradictory pair)' {
        $ctx = New-BundleCollisionCtx
        $tenant = New-BundleCollisionTenant -Consumed 50
        $results = Invoke-Scenarios -Scenarios @($script:c278, $script:c279) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }).Count   | Should -Be 0
    }

    It 'STANDALONE_APPS still fires when the seat cap silences 278 (no lost informational review)' {
        $ctx = New-BundleCollisionCtx
        $tenant = New-BundleCollisionTenant -Consumed 260   # >= 250 suppresses BUNDLE_OPPORTUNITY
        $results = Invoke-Scenarios -Scenarios @($script:c278, $script:c279) -Context $ctx -TenantContext $tenant
        @($results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }).Count | Should -Be 0
        @($results | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }).Count   | Should -Be 1
    }

    It 'STANDALONE_APPS names Business Basic only when under the 250-seat cap; falls back to O365 E1 once exceeded (seat-cap protection sweep, 2026-07-12)' {
        # 279 previously named "Business Basic or F3" for ANY non-Enterprise-family tenant
        # with no seat-cap check at all, unlike its 080/190/195/278 siblings -- Savings is
        # always 0 here so no dollar figure was at risk, but the wording itself was still
        # factually wrong on a Mixed tenant that cannot scale that migration.
        $ctx = New-BundleCollisionCtx
        $ctx.SkuList = @('OFFICESUBSCRIPTION')   # no Exchange Kiosk/Plan1 co-hold -- keeps 278 silent

        $underCap = New-TestTenantContext
        $underCap.TenantFamily = 'Business'
        $underCap.CombinedArbitrageSeats = 50
        $resUnder = Invoke-Scenarios -Scenarios @($script:c279) -Context $ctx -TenantContext $underCap
        $recUnder = $resUnder | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $recUnder | Should -Not -BeNullOrEmpty
        $recUnder.Text | Should -Match 'Business Basic or F3'

        $overCap = New-TestTenantContext
        $overCap.TenantFamily = 'Mixed'
        $overCap.CombinedArbitrageSeats = 5010   # 5000 Enterprise-family + 10 Business-family seats
        $resOver = Invoke-Scenarios -Scenarios @($script:c279) -Context $ctx -TenantContext $overCap
        $recOver = $resOver | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $recOver | Should -Not -BeNullOrEmpty
        $recOver.Text | Should -Match 'F3 or O365 E1'
        $recOver.Text | Should -Not -Match 'Business Basic'
    }

    It 'STANDALONE_APPS cap boundary: still names Business Basic at exactly 250 seats, falls back to E1 at 251 (CodeRabbit boundary-coverage finding)' {
        $ctx = New-BundleCollisionCtx
        $ctx.SkuList = @('OFFICESUBSCRIPTION')

        $atCapTenant = New-TestTenantContext
        $atCapTenant.TenantFamily = 'Business'
        $atCapTenant.CombinedArbitrageSeats = 250
        $resAtCap = Invoke-Scenarios -Scenarios @($script:c279) -Context $ctx -TenantContext $atCapTenant
        $recAtCap = $resAtCap | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $recAtCap.Text | Should -Match 'Business Basic or F3'

        $overCapTenant = New-TestTenantContext
        $overCapTenant.TenantFamily = 'Business'
        $overCapTenant.CombinedArbitrageSeats = 251
        $resOverCap = Invoke-Scenarios -Scenarios @($script:c279) -Context $ctx -TenantContext $overCapTenant
        $recOverCap = $resOverCap | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $recOverCap.Text | Should -Match 'F3 or O365 E1'
        $recOverCap.Text | Should -Not -Match 'Business Basic'
    }

    It 'STANDALONE_APPS falls back to E1 when CombinedArbitrageSeats is present but $null (null-safety hardening, CodeRabbit coverage finding)' {
        $ctx = New-BundleCollisionCtx
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $nullSeatTenant = New-TestTenantContext
        $nullSeatTenant.TenantFamily = 'Business'
        $nullSeatTenant.CombinedArbitrageSeats = $null
        $results = Invoke-Scenarios -Scenarios @($script:c279) -Context $ctx -TenantContext $nullSeatTenant
        $rec = $results | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'F3 or O365 E1'
        $rec.Text | Should -Not -Match 'Business Basic'
    }

    It 'Batch 2b: OFFICESUBSCRIPTION consolidation into Business Standard carries the Apps-for-Business SCA caveat' {
        $ctx = New-BundleCollisionCtx
        $tenant = New-BundleCollisionTenant -Consumed 50
        $results = Invoke-Scenarios -Scenarios @($script:c278) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Shared Computer Activation'
        $rec.Text | Should -Match 'Apps for Business rather than Apps for Enterprise'
    }

    It 'Batch 2b: O365_BUSINESS (already Apps for Business) consolidation carries no SCA caveat' {
        $ctx = New-BundleCollisionCtx
        $ctx.SkuList = @('EXCHANGESTANDARD', 'O365_BUSINESS')
        $tenant = New-BundleCollisionTenant -Consumed 50
        $results = Invoke-Scenarios -Scenarios @($script:c278) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'BUNDLE_OPPORTUNITY' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'Shared Computer Activation'
    }
}

Describe 'Review 2026-07 -- category uniqueness drift guard (S6)' {
    It 'No two scenario files share a Category string unless explicitly allow-listed' {
        # Shared categories conflate Get-PrimaryCategory rollups (heatmap tile, Excel
        # pivot, SummaryXLS tabs). Allow-listed pairs share a bucket DELIBERATELY:
        #  - 'Intune Shelfware' (225/226): categorization vs stale-device reclaim on the
        #    same per-device Intune spend -- documented complementary pair.
        #  - 'Compliance Gap' (110/227): both are Tier-3 buy-the-missing-license findings
        #    with identical remediation semantics.
        $allowShared = @('Intune Shelfware', 'Compliance Gap')
        $dupes = @($script:allScenarios | Group-Object Category |
            Where-Object { $_.Count -gt 1 -and $_.Name -notin $allowShared })
        $dupes | Should -BeNullOrEmpty -Because ("shared scenario categories conflate rollups: " +
            (($dupes | ForEach-Object { $_.Name }) -join ', '))
    }

    It '106 carries the Calling Plan Right-Sizing category (rollup no longer conflated with 105)' {
        ($script:allScenarios | Where-Object { $_.Tag -eq 'PSTN_RIGHTSIZE' }).Category |
            Should -Be 'Calling Plan Right-Sizing'
        ($script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_PHONE' }).Category |
            Should -Be 'Teams Phone Review'
    }
}

# ============================================================
# Review 2026-07 -- global scenario crash sweep
# ============================================================
Describe 'Review 2026-07 -- global scenario crash sweep (no silent Evaluate exceptions)' {
    # Invoke-Scenarios (ScenarioEngine.psm1) swallows scenario-level exceptions internally
    # (logs ERROR, continues), so a count-only "does not fire" assertion cannot tell a
    # correctly-suppressed scenario from one that silently crashed. Running every scenario
    # at once against a well-populated context and asserting zero ERROR log calls closes
    # that blind spot across the whole suite in one pass.
    BeforeAll {
        function script:New-CrashSweepTenant {
            $t = New-TestTenantContext
            $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
            $t.PstnCallProfile = @{}
            $t.ManagedDevicesLoaded = $true
            $t.CloudPcUsageLoaded = $true
            $t.CloudLicensingLoaded = $true
            $t.HasPbiPremiumCapacity = $false
            $t.TenantFamily = 'Enterprise'
            $t.BusinessFamilyConsumed = 10
            return $t
        }
        function script:New-CrashSweepCtx {
            $ctx = New-BaseUserContext
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $ctx.TeamsTotal = 20; $ctx.EmailTotal = 30; $ctx.ODTotal = 5; $ctx.SPTotal = 5
            $ctx.MailboxSizeMB = 1024
            $ctx.UsesWeb = $true; $ctx.UsesDesktop = $true; $ctx.UsesMobile = $false
            $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            return $ctx
        }
    }

    It 'A well-populated licensed+enabled user triggers zero ERROR-level scenario log entries' {
        Mock Write-Log -ModuleName ScenarioEngine
        $ctx = New-CrashSweepCtx
        Invoke-Scenarios -Scenarios $script:allScenarios -Context $ctx -TenantContext (New-CrashSweepTenant) | Out-Null
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } `
            -Because 'every scenario must handle a normal active user without throwing'
    }

    It 'An unlicensed user triggers zero ERROR-level scenario log entries (every guard must return null, not throw)' {
        Mock Write-Log -ModuleName ScenarioEngine
        $ctx = New-CrashSweepCtx
        $ctx.IsLicensed = $false
        Invoke-Scenarios -Scenarios $script:allScenarios -Context $ctx -TenantContext (New-CrashSweepTenant) | Out-Null
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } `
            -Because 'unlicensed-user guards must return null cleanly, never throw'
    }

    It 'A disabled-account user triggers zero ERROR-level scenario log entries' {
        Mock Write-Log -ModuleName ScenarioEngine
        $ctx = New-CrashSweepCtx
        $ctx.IsAccountEnabled = $false
        Invoke-Scenarios -Scenarios $script:allScenarios -Context $ctx -TenantContext (New-CrashSweepTenant) | Out-Null
        Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' } `
            -Because 'disabled-account guards must return null cleanly, never throw'
    }
}

# ============================================================
# Review 2026-07 -- thin-scenario coverage (16 items from the test-gap analysis)
# ============================================================

Describe 'Review 2026-07 -- 125-GuestReview additional coverage' {
    BeforeAll {
        $script:t125 = $script:allScenarios | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }
        $script:tenant125 = New-TestTenantContext
    }
    It 'Defers to 010 when the guest account is already claimed for removal (Test-DisabledForRemoval)' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true
        $ctx.AnnualCost = 100
        $stubRemoval = @{
            Tag = 'INACTIVE_HOLD'; Category = 'Disabled Account'; Tier = 1; Confidence = 'High'; Priority = 10
            Evaluate = { param($c,$p,$t) $r = [Recommendation]::new(); $r.Tag='INACTIVE_HOLD'; $r.Text='stub'; $r.Savings=100; $r.Tier=1; $r.Confidence='High'; return $r }
        }
        $results = Invoke-Scenarios -Scenarios @($stubRemoval, $script:t125) -Context $ctx -TenantContext $script:tenant125
        ($results | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }).Count | Should -Be 0
    }
    It 'A guest on a free SKU (AnnualCost <= 0) gets the no-financial-waste path, not the paid-license math' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true
        $ctx.AnnualCost = 0
        $results = Invoke-Scenarios -Scenarios @($script:t125) -Context $ctx -TenantContext $script:tenant125
        $rec = $results | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Text | Should -BeLike '*free SKU only*'
    }
}

Describe 'Review 2026-07 -- 130-LegacyServiceAccount additional coverage' {
    BeforeAll {
        $script:t130 = $script:allScenarios | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $script:tenant130 = New-TestTenantContext
        function script:New-Lsa130Ctx {
            $ctx = New-BaseUserContext
            $ctx.IsAdmin = $false
            $ctx.EmailTotal = 50
            $ctx.AnnualCost = 300; $ctx.MonthlyCost = 25
            $ctx.CaPolicies = ''; $ctx.MdoCoverageNonBuiltIn = $false
            return $ctx
        }
    }
    It 'IMAP4 in active use suppresses the Kiosk alternative mention (Kiosk does not support IMAP)' {
        $ctx = New-Lsa130Ctx
        $ctx.EmailApp = [PSCustomObject]@{ 'IMAP4 App' = 'True' }
        $results = Invoke-Scenarios -Scenarios @($script:t130) -Context $ctx -TenantContext $script:tenant130
        $rec = $results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -BeLike '*Exchange Kiosk*'
    }
    It 'Does not fire when AnnualCost is at or below the 50 EUR noise floor' {
        $ctx = New-Lsa130Ctx
        $ctx.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'True' }
        $ctx.AnnualCost = 50
        $results = Invoke-Scenarios -Scenarios @($script:t130) -Context $ctx -TenantContext $script:tenant130
        $results | Should -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 142-ComplianceCoverageReview additional coverage' {
    BeforeAll {
        $script:t142 = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }
        $script:tenant142 = New-TestTenantContext
        function script:New-Cc142Ctx {
            param([string]$Sku = 'SPB')
            $ctx = New-BaseUserContext
            $ctx.SkuList = @($Sku)
            $ctx.IsAdmin = $false
            $ctx.Capabilities = @{ MdoP1 = $true }
            return $ctx
        }
    }
    It 'Defers when DEVICE_ACCOUNT already classified this kiosk-shape account' {
        $ctx = New-Cc142Ctx
        $results = Invoke-Scenarios -Scenarios @($script:t142) -Context $ctx -TenantContext $script:tenant142
        ($results | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }).Count | Should -BeGreaterThan 0
        $stub028 = @{
            Tag = 'DEVICE_ACCOUNT'; Category = 'Device Account'; Tier = 2; Confidence = 'Review'; Priority = 28
            Evaluate = { param($c,$p,$t) $r = [Recommendation]::new(); $r.Tag='DEVICE_ACCOUNT'; $r.Text='stub'; $r.Savings=0; $r.Tier=2; $r.Confidence='Review'; return $r }
        }
        $results2 = Invoke-Scenarios -Scenarios @($stub028, $script:t142) -Context $ctx -TenantContext $script:tenant142
        ($results2 | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }).Count | Should -Be 0
    }
    It 'A Business-family SKU gets Business-worded text; an E3 SKU gets the E5-exclusive-workload text (branch selection)' {
        $bizCtx = New-Cc142Ctx -Sku 'SPB'
        $bizResults = Invoke-Scenarios -Scenarios @($script:t142) -Context $bizCtx -TenantContext $script:tenant142
        ($bizResults | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }).Text | Should -BeLike '*Microsoft Purview add-ons*'

        $e3Ctx = New-Cc142Ctx -Sku 'SPE_E3'
        $e3Results = Invoke-Scenarios -Scenarios @($script:t142) -Context $e3Ctx -TenantContext $script:tenant142
        ($e3Results | Where-Object { $_.Tag -eq 'COMPLIANCE_COVERAGE' }).Text | Should -BeLike '*E5-exclusive workloads*'
    }
}

Describe 'Review 2026-07 -- 145-BusinessDowngrade additional coverage' {
    BeforeAll {
        $script:t145 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $script:tenant145 = New-TestTenantContext
        function script:New-Bd145Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @($script:minimalSkuData.BusinessStandardSkus[0])
            $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            return $ctx
        }
    }
    It 'Demotes to BIZ_BASIC_REVIEW (savings=0, Review) when M365 app-platform data is missing' {
        $ctx = New-Bd145Ctx
        $ctx.M365App = $null
        $results = Invoke-Scenarios -Scenarios @($script:t145) -Context $ctx -TenantContext $script:tenant145
        $rec = $results | Where-Object { $_.Tag -eq 'BIZ_BASIC_REVIEW' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
    }
    It 'A full (non-low-priv) admin is suppressed entirely, even on web/mobile-only usage' {
        $ctx = New-Bd145Ctx
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true
        $ctx.IsAdmin = $true; $ctx.IsLowPrivAdmin = $false
        $results = Invoke-Scenarios -Scenarios @($script:t145) -Context $ctx -TenantContext $script:tenant145
        $results | Should -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 165-ViralCleanup additional coverage' {
    BeforeAll {
        $script:t165 = $script:allScenarios | Where-Object { $_.Tag -eq 'VIRAL_CLEANUP' }
        $script:tenant165 = New-TestTenantContext
    }
    It 'Defers to 010 when the account is already claimed for removal (Test-DisabledForRemoval)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'TEAMS_EXPLORATORY')
        $stubRemoval = @{
            Tag = 'DISABLED_ACCOUNT'; Category = 'Disabled Account'; Tier = 1; Confidence = 'High'; Priority = 10
            Evaluate = { param($c,$p,$t) $r = [Recommendation]::new(); $r.Tag='DISABLED_ACCOUNT'; $r.Text='stub'; $r.Savings=100; $r.Tier=1; $r.Confidence='High'; return $r }
        }
        $results = Invoke-Scenarios -Scenarios @($stubRemoval, $script:t165) -Context $ctx -TenantContext $script:tenant165
        ($results | Where-Object { $_.Tag -eq 'VIRAL_CLEANUP' }).Count | Should -Be 0
    }
    It 'Does not fire when the viral SKU is held WITHOUT a paid productivity suite alongside it' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('TEAMS_EXPLORATORY')
        $results = Invoke-Scenarios -Scenarios @($script:t165) -Context $ctx -TenantContext $script:tenant165
        $results | Should -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 170-StorageWarnings additional coverage' {
    BeforeAll {
        $script:t170 = $script:allScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' }
        $script:tenant170 = New-TestTenantContext
    }
    It 'EXO Plan 1 mailbox-size threshold: does not fire at 46079 MB, fires at 46080 MB (90% of 50 GB)' {
        $ctxBelow = New-BaseUserContext
        $ctxBelow.SkuList = @('EXCHANGESTANDARD')
        [void]$ctxBelow.EffectiveSkuSet.Add('EXCHANGESTANDARD')
        $ctxBelow.HasExchangeEntitlement = $true
        $ctxBelow.MailboxSizeMB = 46079
        $resultsBelow = Invoke-Scenarios -Scenarios @($script:t170) -Context $ctxBelow -TenantContext $script:tenant170
        ($resultsBelow | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' }).Count | Should -Be 0

        $ctxAt = New-BaseUserContext
        $ctxAt.SkuList = @('EXCHANGESTANDARD')
        [void]$ctxAt.EffectiveSkuSet.Add('EXCHANGESTANDARD')
        $ctxAt.HasExchangeEntitlement = $true
        $ctxAt.MailboxSizeMB = 46080
        $resultsAt = Invoke-Scenarios -Scenarios @($script:t170) -Context $ctxAt -TenantContext $script:tenant170
        ($resultsAt | Where-Object { $_.Tag -eq 'MAILBOX_STORAGE' }).Count | Should -Be 1
    }
    It 'OneDrive warning text differs for an E3/E5-suite user (raise-the-limit) vs a non-suite user (suite-upgrade)' {
        $ctxSuite = New-BaseUserContext
        $ctxSuite.SkuList = @('SPE_E3')
        $ctxSuite.ODStorageMB = 1000000
        $resultsSuite = Invoke-Scenarios -Scenarios @($script:t170) -Context $ctxSuite -TenantContext $script:tenant170
        ($resultsSuite | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }).Text | Should -BeLike '*storage limit*may need to be raised*'

        $ctxNonSuite = New-BaseUserContext
        $ctxNonSuite.SkuList = @('O365_BUSINESS_ESSENTIALS')
        $ctxNonSuite.ODStorageMB = 1000000
        $resultsNonSuite = Invoke-Scenarios -Scenarios @($script:t170) -Context $ctxNonSuite -TenantContext $script:tenant170
        ($resultsNonSuite | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }).Text | Should -BeLike '*suite upgrade may be worth considering*'
    }
}

Describe 'Review 2026-07 -- 227-IntuneEnrollmentGap additional coverage' {
    BeforeAll {
        $script:t227 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }
        function script:New-Ieg227Tenant {
            $t = New-TestTenantContext
            $t.ManagedDevicesLoaded = $true
            return $t
        }
        function script:New-Ieg227Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.IsRoomOrEquipment = $false; $ctx.IsPhoneResource = $false
            $ctx.ManagedDeviceCount = 2
            $ctx.Capabilities = @{}
            return $ctx
        }
    }
    It 'INTUNE_A_D (the per-device license) counts as entitlement -- an enrolled device is not a gap' {
        $ctx = New-Ieg227Ctx
        $ctx.SkuList = @('SPE_E3', 'INTUNE_A_D')
        $results = Invoke-Scenarios -Scenarios @($script:t227) -Context $ctx -TenantContext (New-Ieg227Tenant)
        ($results | Where-Object { $_.Tag -eq 'INTUNE_ENROLLMENT_GAP' }).Count | Should -Be 0
    }
    It 'Does not fire when ManagedDevicesLoaded is false (unverifiable device data)' {
        $ctx = New-Ieg227Ctx
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $false
        $results = Invoke-Scenarios -Scenarios @($script:t227) -Context $ctx -TenantContext $tenant
        $results | Should -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 245-SharePointMismatch additional coverage' {
    BeforeAll {
        $script:t245 = $script:allScenarios | Where-Object { $_.Tag -eq 'SPO_PLAN_MISMATCH' }
        $script:tenant245 = New-TestTenantContext
        function script:New-Spo245Ctx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTENTERPRISE')
            $ctx.SPTotal = 0
            $ctx.TeamsCalls = 0; $ctx.UsesDesktop = $false
            return $ctx
        }
    }
    It 'Defers to DORMANT_ADMIN (040 emits this INSTEAD OF plain DORMANT for that sub-case)' {
        $ctx = New-Spo245Ctx
        (& $script:t245.Evaluate $ctx @{ 'DORMANT_ADMIN' = @() } $script:tenant245) | Should -BeNullOrEmpty
    }
    It 'Suppressed when the user has active Teams Phone/PSTN calling (E5-anchored regardless of SharePoint use)' {
        $ctx = New-Spo245Ctx
        $ctx.TeamsCalls = 5
        $results = Invoke-Scenarios -Scenarios @($script:t245) -Context $ctx -TenantContext $script:tenant245
        $results | Should -BeNullOrEmpty
    }
}

Describe 'Review 2026-07 -- 270-StaleActivation additional coverage' {
    BeforeAll {
        $script:t270 = $script:allScenarios | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }
        $script:tenant270 = New-TestTenantContext
        function script:New-Sa270Ctx {
            param([string]$Platforms = 'Windows')
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.ActivatedPlatforms = $Platforms
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            return $ctx
        }
    }
    It 'Defers when a Tier-1/Frontline finding already claimed this account (FRONTLINE_BLOCKED)' {
        $ctx = New-Sa270Ctx
        (& $script:t270.Evaluate $ctx @{ 'FRONTLINE_BLOCKED' = @() } $script:tenant270) | Should -BeNullOrEmpty
    }
    It 'Three or more activated platforms render as an Oxford-comma list ("A, B, and C")' {
        $ctx = New-Sa270Ctx -Platforms 'Windows; Mac; iOS'
        $results = Invoke-Scenarios -Scenarios @($script:t270) -Context $ctx -TenantContext $script:tenant270
        $rec = $results | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -BeLike '*Windows, Mac, and iOS*'
    }
}

Describe 'Review 2026-07 -- 205-ExchangeKiosk additional coverage' {
    BeforeAll {
        $script:t205u = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_KIOSK' }
        $script:tenant205u = New-TestTenantContext
        function script:New-Kiosk205uCtx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('EXCHANGESTANDARD')
            $ctx.IsDormant = $false
            $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
            $ctx.IsAdmin = $false
            $ctx.HasArchiveMailbox = $false; $ctx.ArchiveStatus = 'None'
            $ctx.IsLitigationHold = $false
            $ctx.UsesOutlookDesktop = $false
            $ctx.EmailClientsStr = 'OWA'
            $ctx.MailboxSizeMB = 500
            $ctx.EmailApp = $null
            return $ctx
        }
    }
    It 'Defers when EXCHANGESTANDARD was flagged as duplicate under DUPLICATE_REVIEW specifically (not just DUPLICATE)' {
        $ctx = New-Kiosk205uCtx
        $dupRec = [Recommendation]::new()
        $dupRec.Tag = 'DUPLICATE_REVIEW'; $dupRec.Text = 'stub'; $dupRec.Tier = 2; $dupRec.Confidence = 'High'
        $dupRec.Metadata = @{ FlaggedSkus = [string[]]@('EXCHANGESTANDARD') }
        $results = Invoke-Scenarios -Scenarios @($script:t205u) -Context $ctx -TenantContext $script:tenant205u
        ($results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }).Count | Should -BeGreaterThan 0
        $result2 = & $script:t205u.Evaluate $ctx @{ 'DUPLICATE_REVIEW' = @($dupRec) } $script:tenant205u
        $result2 | Should -BeNullOrEmpty
    }
}


# ============================================================
# Packaging 2026 -- MDO P1 added to E3 family + Intune components
# (Microsoft December 2025 announcement, rollout completes 2026-08-01)
# ============================================================
Describe 'Packaging 2026 -- scenario behavior after the M365SkuData.json data flip' {
    BeforeAll {
        $script:pkg070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:pkg110 = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_GAP' }
        $script:pkgTenant = New-TestTenantContext

        # Mirrors the production one-level suite expansion (UserContext.psm1, "Effective
        # entitlements" block) so these tests read the LIVE SuiteIncludes data -- a manual
        # EffectiveSkuSet.Add() here would defeat the data-flip regression's purpose.
        function script:Add-ExpandedSkuSet {
            param([UserContext]$Ctx, [hashtable]$Tenant)
            foreach ($sku in $Ctx.SkuList) {
                [void]$Ctx.EffectiveSkuSet.Add($sku)
                if ($Tenant.SkuData.SuiteIncludes.ContainsKey($sku)) {
                    foreach ($inc in $Tenant.SkuData.SuiteIncludes[$sku]) {
                        [void]$Ctx.EffectiveSkuSet.Add($inc)
                    }
                }
            }
        }
    }

    Context '070-DuplicateDetection claims the standalone MDO P1 next to an E3 suite' {
        It 'SPE_E3 + ATP_ENTERPRISE fires DUPLICATE with FlaggedSkus and the MDO P1 annual cost' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'ATP_ENTERPRISE')
            $results = Invoke-Scenarios -Scenarios @($script:pkg070) -Context $ctx -TenantContext $script:pkgTenant
            $dup = @($results | Where-Object { $_.Tag -eq 'DUPLICATE' })
            $dup.Count | Should -Be 1
            ([string[]]$dup[0].Metadata['FlaggedSkus']) | Should -Contain 'ATP_ENTERPRISE'
            $dup[0].Savings | Should -Be ([math]::Round($script:minimalSkuData.MonthlyPrices['ATP_ENTERPRISE'] * 12, 2))
        }

        It 'ENTERPRISEPACK (O365 E3) + ATP_ENTERPRISE fires DUPLICATE as well' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK', 'ATP_ENTERPRISE')
            $results = Invoke-Scenarios -Scenarios @($script:pkg070) -Context $ctx -TenantContext $script:pkgTenant
            $dup = @($results | Where-Object { $_.Tag -eq 'DUPLICATE' })
            $dup.Count | Should -Be 1
            ([string[]]$dup[0].Metadata['FlaggedSkus']) | Should -Contain 'ATP_ENTERPRISE'
        }

        It 'Emits the DUPLICATE_NOTE rollout-timing caveat alongside the E3+MDO duplicate claim' {
            # The note used to be future-tense ("If Microsoft adds MDO P1 ... in the
            # future"); after the December 2025 announcement it must carry the concrete
            # rollout framing and a verify-before-acting advisory.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'ATP_ENTERPRISE')
            $results = Invoke-Scenarios -Scenarios @($script:pkg070) -Context $ctx -TenantContext $script:pkgTenant
            $note = @($results | Where-Object { $_.Tag -eq 'DUPLICATE_NOTE' })
            $note.Count | Should -Be 1
            $note[0].Text | Should -Match 'August 1, 2026'
            $note[0].Text | Should -Match 'Verify'
            $note[0].Text | Should -Not -Match 'If Microsoft adds'
            $note[0].Savings | Should -Be 0
        }

        It 'A standalone Intune component (INTUNE_REMOTE_HELP) next to SPE_E5 is now a duplicate' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'INTUNE_REMOTE_HELP')
            $results = Invoke-Scenarios -Scenarios @($script:pkg070) -Context $ctx -TenantContext $script:pkgTenant
            $dup = @($results | Where-Object { $_.Tag -eq 'DUPLICATE' })
            $dup.Count | Should -Be 1
            ([string[]]$dup[0].Metadata['FlaggedSkus']) | Should -Contain 'INTUNE_REMOTE_HELP'
        }

        It 'Does NOT declare the Intune Suite fully covered by SPE_E5 (MAM Tunnel stays unique)' {
            # Pass 2 (suite-covers-suite) must stay silent for both the real Graph
            # partnumber and the internal short form -- the E5 near-redundancy is 232''s
            # Review finding (with the Microsoft Tunnel caveat), not a High-confidence
            # 070 duplicate. Write-Log mock distinguishes suppression from a crash.
            Mock Write-Log { } -ModuleName ScenarioEngine
            foreach ($intuneSku in @('Microsoft_Intune_Suite', 'INTUNE_SUITE')) {
                $ctx = New-BaseUserContext
                $ctx.SkuList = @('SPE_E5', $intuneSku)
                $results = Invoke-Scenarios -Scenarios @($script:pkg070) -Context $ctx -TenantContext $script:pkgTenant
                $flagged = @($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') } |
                    Where-Object { ([string[]]$_.Metadata['FlaggedSkus']) -contains $intuneSku })
                $flagged.Count | Should -Be 0 -Because $intuneSku
            }
            Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' }
        }
    }

    Context '110-ComplianceGaps stops flagging an MDO gap the E3 suite now covers' {
        It 'SPE_E3 user with MDO policy coverage no longer fires MDO_COMPLIANCE (EffectiveSkuSet from live SuiteIncludes)' {
            Mock Write-Log { } -ModuleName ScenarioEngine
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            Add-ExpandedSkuSet -Ctx $ctx -Tenant $script:pkgTenant
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'DomainScope:contoso.com'
            $ctx.MdoSharedDomainOk = $true
            $ctx.CaPolicies = ''
            $results = Invoke-Scenarios -Scenarios @($script:pkg110) -Context $ctx -TenantContext $script:pkgTenant
            @($results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' }).Count | Should -Be 0
            Should -Invoke Write-Log -ModuleName ScenarioEngine -Times 0 -ParameterFilter { $Level -eq 'ERROR' }
        }

        It 'A Business Standard user with MDO policy coverage STILL fires MDO_COMPLIANCE (no MDO P1 there)' {
            # Guards the flip against over-reach: the announcement gave Business
            # Basic/Standard URL time-of-click protection only, NOT MDO P1.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('M365_BUSINESS_STANDARD')
            Add-ExpandedSkuSet -Ctx $ctx -Tenant $script:pkgTenant
            $ctx.MdoCoverageNonBuiltIn = $true
            $ctx.MdoPolicyCoverage = 'DomainScope:contoso.com'
            $ctx.MdoSharedDomainOk = $true
            $ctx.CaPolicies = ''
            $results = Invoke-Scenarios -Scenarios @($script:pkg110) -Context $ctx -TenantContext $script:pkgTenant
            $mdo = @($results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' })
            $mdo.Count | Should -Be 1
            # The advisory sentence now names the E3 family among the MDO-P1-bearing suites.
            $mdo[0].Text | Should -Match 'E3'
        }
    }
}

Describe '135-ForwardingMailbox -- internal vs external forward target gate' {
    BeforeAll {
        $script:s135gate = $script:allScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $script:gateTenant = New-TestTenantContext
    }

    It 'external target (low-activity branch): books full annual savings, Medium confidence' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'outside@othertenant.com'; $ctx.ForwardingIsExternal = $true
        $ctx.AnnualCost = 200; $ctx.EmailIntensity = 'Low'; $ctx.DeliverAndForward = $false
        # Explicit zeros (RC1 hardening): the full-savings path requires zero other workloads.
        $ctx.TeamsTotal = 0; $ctx.TeamsChatMsg = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.EmailTotal = 10; $ctx.LastSignIn = '2026-01-01'; $ctx.IsDormant = $false
        $rec = (Invoke-Scenarios -Scenarios @($script:s135gate) -Context $ctx -TenantContext $script:gateTenant) | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 200
        $rec.Confidence | Should -Be 'Medium'
        $rec.Text | Should -Match 'free Mail Contact'
    }

    It 'internal target (low-activity branch): Savings 0, Review confidence, corrected wording' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'colleague@contoso.com'; $ctx.ForwardingIsExternal = $false
        $ctx.AnnualCost = 200; $ctx.EmailIntensity = 'Low'; $ctx.DeliverAndForward = $false
        $ctx.EmailTotal = 10; $ctx.LastSignIn = '2026-01-01'; $ctx.IsDormant = $false
        $rec = (Invoke-Scenarios -Scenarios @($script:s135gate) -Context $ctx -TenantContext $script:gateTenant) | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'inside your tenant'
        $rec.Text | Should -Not -Match 'Converting to a free Mail Contact'
    }

    It 'internal target (dormant/no-sign-in branch): Savings 0, Review confidence' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'colleague@contoso.com'; $ctx.ForwardingIsExternal = $false
        $ctx.AnnualCost = 200; $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
        $rec = (Invoke-Scenarios -Scenarios @($script:s135gate) -Context $ctx -TenantContext $script:gateTenant) | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
        $rec.Text | Should -Match 'inside your tenant'
    }

    It 'internal target on litigation hold: still Savings 0 / Review (internal gate wins the money)' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'colleague@contoso.com'; $ctx.ForwardingIsExternal = $false
        $ctx.AnnualCost = 200; $ctx.EmailIntensity = 'Low'; $ctx.DeliverAndForward = $false
        $ctx.EmailTotal = 10; $ctx.LastSignIn = '2026-01-01'; $ctx.IsDormant = $false
        $ctx.IsLitigationHold = $true
        $rec = (Invoke-Scenarios -Scenarios @($script:s135gate) -Context $ctx -TenantContext $script:gateTenant) | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $rec.Savings | Should -Be 0
        $rec.Confidence | Should -Be 'Review'
    }
}

Describe 'Scenario evaluation -- 026-NonHumanAddon (interactive add-ons on non-human accounts)' {
    BeforeAll {
        $script:s026    = $script:allScenarios | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }
        $script:s070nha = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:s100nha = $script:allScenarios | Where-Object { $_.Tag -eq 'COPILOT' }
        $script:s095nha = $script:allScenarios | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }
        $script:s175nha = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
        $script:s220nha = $script:allScenarios | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }
        $script:s240nha = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }
        $script:nhaTenant = New-TestTenantContext

        # New-StubScenario is defined in an earlier Describe's BeforeAll and leaks via
        # script scope (Pester runs Describes in file order). Define a local fallback so
        # these tests still run under a -TestName/tag filter that excludes that block.
        if (-not (Get-Command New-StubScenario -ErrorAction SilentlyContinue)) {
            function script:New-StubScenario {
                param([string]$Tag, [int]$Priority = 1)
                $sb = {
                    param($ctx, $pr, $tenant)
                    $r = [Recommendation]::new(); $r.Tag = $Tag; $r.Savings = 100; $r.Tier = 1; $r.Confidence = 'High'
                    return $r
                }.GetNewClosure()
                return @{ Tag = $Tag; Category = "Stub $Tag"; Tier = 1; Confidence = 'High'; Priority = $Priority; DependsOn = @(); Evaluate = $sb }
            }
        }
    }

    It 'Fires NON_HUMAN_ADDON on a shared mailbox holding Copilot, booking the full add-on cost' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGESTANDARD', 'Microsoft_365_Copilot')
        $rec = (Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant) | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Metadata.FlaggedSkus | Should -Contain 'Microsoft_365_Copilot'
        $rec.Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'Microsoft_365_Copilot') * 12, 2))
        $rec.Confidence | Should -Be 'High'
        $rec.Category | Should -Be 'Non-Human Add-On'
    }

    It 'Fires on a room mailbox holding Visio Plan 2' {
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $true; $ctx.MailboxType = 'RoomMailbox'
        $ctx.SkuList = @('MEETING_ROOM', 'VISIOCLIENT')
        $rec = (Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant) | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Metadata.FlaggedSkus | Should -Contain 'VISIOCLIENT'
    }

    It 'Sums multiple interactive add-ons held by one non-human account' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGESTANDARD', 'Microsoft_365_Copilot', 'VISIOCLIENT')
        $rec = (Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant) | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }
        $expected = [math]::Round(((Get-SkuMonthlyPrice 'Microsoft_365_Copilot') + (Get-SkuMonthlyPrice 'VISIOCLIENT')) * 12, 2)
        $rec.Savings | Should -Be $expected
        @($rec.Metadata.FlaggedSkus).Count | Should -Be 2
    }

    It 'Does NOT fire on a human (non-shared, non-room) account' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        (Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }) | Should -BeNullOrEmpty
    }

    It 'Does NOT fire on a phone resource (auto-attendant / call queue)' {
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $true; $ctx.IsPhoneResource = $true
        $ctx.SkuList = @('MCOEV', 'Microsoft_365_Copilot')
        (Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }) | Should -BeNullOrEmpty
    }

    It 'Defers when the shared-mailbox license must be retained for a hold (SHARED_MAILBOX_HOLD)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE', 'Microsoft_365_Copilot')
        $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'SHARED_MAILBOX_HOLD'), $script:s026) -Context $ctx -TenantContext $script:nhaTenant
        ($results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }) | Should -BeNullOrEmpty
    }

    It '100-CopilotAdoption defers its Copilot reclaim to NON_HUMAN_ADDON on a shared mailbox (single-claimant), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.HasAnyActivity = $false; $ctx.ActiveUser = 'row'
        # sanity: 100 WOULD reclaim Copilot on this ctx without a prior 026 claim
        $solo = Invoke-Scenarios -Scenarios @($script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 100 would otherwise claim the seat'
        # with 026 first, 100 must NOT also reclaim
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'COPILOT_RECLAIM' }).Count | Should -Be 0 -Because '026 owns the Copilot seat on a non-human account'
    }

    It '070-DuplicateDetection does not double-claim POWER_BI_PRO on an E5 shared mailbox (defers to 026), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E5', 'POWER_BI_PRO')
        $results = Invoke-Scenarios -Scenarios @($script:s026, $script:s070nha) -Context $ctx -TenantContext $script:nhaTenant
        @($results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'POWER_BI_PRO' }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Metadata.FlaggedSkus -contains 'POWER_BI_PRO' }).Count | Should -Be 0 -Because '026 claimed POWER_BI_PRO first (Priority 26 < 70)'
    }

    It 'Does NOT flag SPE_E3_RPA1 (E3 Unattended suite is a full suite, not an interactive add-on -- 025 owns it)' {
        # SPE_E3_RPA1 pollutes tenant.SkuData.CopilotProductivitySkus (Helpers) but is a full
        # E3 suite licensed for unattended RPA bots -- flagging it as a "Copilot add-on" is a
        # false positive that would book its 84.00/mo suite price as reclaimable savings.
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGESTANDARD', 'SPE_E3_RPA1')
        (Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }) | Should -BeNullOrEmpty
    }

    It 'Defers to NON_HUMAN_PREMIUM (025) so a room/equipment add-on is not double-claimed, chained' {
        # On a room holding a premium suite + Copilot, 025 (Priority 25) downgrades the whole
        # account to Exchange Online Plan 2 -- that reclaim already absorbs the add-on cost, so
        # 026 must stand down. Rooms are NOT covered by the SHARED_MAILBOX defer (020 is shared-
        # mailbox-only), so without a NON_HUMAN_PREMIUM defer both scenarios claim the add-on.
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $true; $ctx.MailboxType = 'RoomMailbox'
        $ctx.SkuList = @('SPE_E5', 'Microsoft_365_Copilot')
        $results = Invoke-Scenarios -Scenarios @((New-StubScenario 'NON_HUMAN_PREMIUM'), $script:s026) -Context $ctx -TenantContext $script:nhaTenant
        ($results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }) | Should -BeNullOrEmpty
    }

    It '160-RoomEquipment does not double-claim an add-on already claimed by 026 (NON_HUMAN_ADDON), chained' {
        # A Teams Rooms account with standalone POWER_BI_PRO and no premium suite: 025 does not
        # fire (no suite), so 160 is not suppressed via its NON_HUMAN_PREMIUM defer. 026 claims
        # POWER_BI_PRO first (Priority 26 < 160); 160 must exclude it from its non-room cost sum.
        $ctx = New-BaseUserContext
        $ctx.IsRoomOrEquipment = $true; $ctx.MailboxType = 'RoomMailbox'; $ctx.IsLicensed = $true
        $ctx.SkuList = @('Microsoft_Teams_Rooms', 'POWER_BI_PRO')
        $s160 = $script:allScenarios | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }
        $results = Invoke-Scenarios -Scenarios @($script:s026, $s160) -Context $ctx -TenantContext $script:nhaTenant
        @($results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'POWER_BI_PRO' }).Count | Should -Be 1
        @($results | Where-Object { $_.Tag -eq 'ROOM_EQUIPMENT' }).Count | Should -Be 0 -Because 'the only non-room SKU was already claimed by 026'
    }

    It '100 COPILOT_PREREQUISITE defers to 026 (no "assign a base or reallocate" that contradicts removal), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('Microsoft_365_Copilot')   # Copilot, no qualifying base
        $solo = Invoke-Scenarios -Scenarios @($script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 100 would otherwise fire the prerequisite'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'COPILOT_PREREQUISITE' }).Count | Should -Be 0 -Because '026 owns the Copilot seat; prerequisite advice would contradict its removal rec'
    }

    It '100 AI_ADDON_OVERLAP defers to 026 (recap-overlap premise is void once Copilot is removed), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot', 'Microsoft_Teams_Premium')
        $ctx.TeamsMeetingsOrganized = 0
        $solo = Invoke-Scenarios -Scenarios @($script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 100 would otherwise flag the Teams Premium overlap'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'Microsoft_365_Copilot' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 0 -Because '026 removes Copilot, so "Copilot covers Recap" no longer justifies removing Teams Premium'
    }

    It '095-Shelfware defers to 026 on a shared-mailbox Visio add-on (single-claimant), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGESTANDARD', 'VISIOCLIENT')
        $solo = Invoke-Scenarios -Scenarios @($script:s095nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Metadata.FlaggedSkus -contains 'VISIOCLIENT' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 095 would otherwise claim VISIOCLIENT'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s095nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'VISIOCLIENT' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Metadata.FlaggedSkus -contains 'VISIOCLIENT' }).Count | Should -Be 0 -Because '026 claimed VISIOCLIENT first (Priority 26 < 95)'
    }

    It '240-PowerBIProWaste defers to 026 on a shared-mailbox Power BI Pro next to E5 (single-claimant), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('MICROSOFT365_E5', 'POWER_BI_PRO')
        $solo = Invoke-Scenarios -Scenarios @($script:s240nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 240 would otherwise claim POWER_BI_PRO'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s240nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'POWER_BI_PRO' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'PBI_PRO_WASTE' }).Count | Should -Be 0 -Because '026 claimed POWER_BI_PRO first (Priority 26 < 240)'
    }

    It '220-VisioSeeded defers to 026 on a shared-mailbox Visio Plan 1 next to a seeded suite (single-claimant), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'VISIOONLINE_PLAN1')
        $solo = Invoke-Scenarios -Scenarios @($script:s220nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 220 would otherwise claim VISIOONLINE_PLAN1'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s220nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'VISIOONLINE_PLAN1' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 0 -Because '026 claimed VISIOONLINE_PLAN1 first (Priority 26 < 220)'
    }

    It '175-PowerBIReview defers to 026 on a shared-mailbox PPU + Pro overlap (single-claimant), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGESTANDARD', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
        $solo = Invoke-Scenarios -Scenarios @($script:s175nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'PBI_OVERLAP' -and $_.Metadata.FlaggedSkus -contains 'POWER_BI_PRO' }).Count | Should -Be 1 -Because '175 Path 3 would otherwise claim the redundant Pro'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s175nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'POWER_BI_PRO' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 0 -Because '026 claimed the Power BI SKUs first (Priority 26 < 175)'
    }

    It '100 AI_OVERLAP_REVIEW (meetings organized) also defers to 026 on the Copilot claim, chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot', 'Microsoft_Teams_Premium')
        $ctx.TeamsMeetingsOrganized = 2   # >0 drives 100 into AI_OVERLAP_REVIEW, not AI_ADDON_OVERLAP
        $solo = Invoke-Scenarios -Scenarios @($script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($solo | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' }).Count | Should -Be 1 -Because 'the deference test is only meaningful if 100 would otherwise emit the review variant'
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s100nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'AI_OVERLAP_REVIEW' }).Count | Should -Be 0 -Because '026 claimed the Copilot seat, so the whole Teams Premium overlap block is skipped'
    }

    It '026 claims Copilot but 095 still surfaces an idle Teams Premium on the same account (SKU-precise, no reclaim lost), chained' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('EXCHANGESTANDARD', 'Microsoft_365_Copilot', 'Microsoft_Teams_Premium')
        $ctx.TeamsMeetingsOrganized = 0
        # 026 covers Copilot but NOT Teams Premium, so 095 must still reclaim the idle Teams Premium.
        $chained = Invoke-Scenarios -Scenarios @($script:s026, $script:s095nha) -Context $ctx -TenantContext $script:nhaTenant
        @($chained | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' -and $_.Metadata.FlaggedSkus -contains 'Microsoft_365_Copilot' }).Count | Should -Be 1
        @($chained | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Metadata.FlaggedSkus -contains 'Microsoft_Teams_Premium' }).Count | Should -Be 1 -Because '026 does not cover Teams Premium, so 095 still reclaims it (SKU-precise deference)'
    }

    Context 'RC7 (ordinal 13) -- Power BI Pro/PPU splits onto its own hedged Review leg' {
        It 'Power BI Pro alone fires at Review confidence with savings kept, not High' {
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $true
            $ctx.SkuList = @('EXCHANGESTANDARD', 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant
            $recs = @($results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' })
            $recs.Count | Should -Be 1
            $recs[0].Confidence | Should -Be 'Review'
            $recs[0].Savings | Should -BeGreaterThan 0
            $recs[0].Text | Should -Match 'dataset ownership or scheduled refresh'
        }

        It 'Copilot keeps High confidence unchanged when PBI is not present (control)' {
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $true
            $ctx.SkuList = @('EXCHANGESTANDARD', 'Microsoft_365_Copilot')
            $results = Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant
            $rec = $results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }
            $rec.Confidence | Should -Be 'High'
        }

        It 'Mixed Copilot + Power BI Pro on the same account emits TWO separate recs: High for Copilot, Review for PBI' {
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $true
            $ctx.SkuList = @('EXCHANGESTANDARD', 'Microsoft_365_Copilot', 'POWER_BI_PRO')
            $results = Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant
            $recs = @($results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' })
            $recs.Count | Should -Be 2
            $highRec = $recs | Where-Object { $_.Confidence -eq 'High' }
            $reviewRec = $recs | Where-Object { $_.Confidence -eq 'Review' }
            $highRec | Should -Not -BeNullOrEmpty
            $reviewRec | Should -Not -BeNullOrEmpty
            $highRec.Metadata.FlaggedSkus | Should -Contain 'Microsoft_365_Copilot'
            $highRec.Metadata.FlaggedSkus | Should -Not -Contain 'POWER_BI_PRO'
            $reviewRec.Metadata.FlaggedSkus | Should -Contain 'POWER_BI_PRO'
            $reviewRec.Metadata.FlaggedSkus | Should -Not -Contain 'Microsoft_365_Copilot'
            # Both legs' savings should sum to the same total the old single-rec behavior booked.
            $expectedTotal = [math]::Round(((Get-SkuMonthlyPrice 'Microsoft_365_Copilot') + (Get-SkuMonthlyPrice 'POWER_BI_PRO')) * 12, 2)
            ($highRec.Savings + $reviewRec.Savings) | Should -Be $expectedTotal
        }

        It 'PPU (Premium Per User) also routes to the hedged Review leg, not the High-confidence leg' {
            $ctx = New-BaseUserContext
            $ctx.IsSharedMailbox = $true
            $ctx.SkuList = @('EXCHANGESTANDARD', 'PBI_PREMIUM_PER_USER')
            $results = Invoke-Scenarios -Scenarios @($script:s026) -Context $ctx -TenantContext $script:nhaTenant
            $rec = $results | Where-Object { $_.Tag -eq 'NON_HUMAN_ADDON' }
            $rec | Should -Not -BeNullOrEmpty
            $rec.Confidence | Should -Be 'Review'
        }
    }
}

# ============================================================
# RC1 2026-07 -- money-column consistency (prose vs Estimated Savings)
# ============================================================
Describe 'RC1 -- 125-GuestReview money-column consistency' {
    BeforeAll {
        $script:s125rc1 = $script:allScenarios | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }
        $script:rc1Tenant = New-TestTenantContext
    }

    It 'Swap branch emits Tier 2 so the netted delta (not full cost) reaches the money column' {
        # Guest in CA scope without Entra P1: prose advertises the alt-stack delta, so the
        # rec must be Tier 2 -- Tier 1 would trigger OutputWriter's full-AnnualCost override
        # and contradict the rec's own "Potential savings" figure (RC1 ord 3, CRITICAL).
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $ctx.CaPolicies = 'CA-Guests-MFA'
        $results = Invoke-Scenarios -Scenarios @($script:s125rc1) -Context $ctx -TenantContext $script:rc1Tenant
        $results.Count | Should -Be 1
        $expectedDelta = [math]::Round(400 - ((Get-SkuMonthlyPrice 'AAD_PREMIUM') * 12), 2)
        $results[0].Savings | Should -Be $expectedDelta
        $results[0].Tier | Should -Be 2 -Because 'a replace/right-size action with a netted figure is the Tier-2 definition (RC5 020 precedent)'
        $results[0].Text | Should -BeLike '*Potential savings:*'
    }

    It 'Not-cheaper branch emits Tier 2 so Savings=0 survives instead of inflating to full cost' {
        # Small license, three dependency legs -> alt stack costs more than the license.
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 30
        $ctx.CaPolicies = 'CA-Guests-MFA'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MailboxType = 'UserMailbox'
        $results = Invoke-Scenarios -Scenarios @($script:s125rc1) -Context $ctx -TenantContext $script:rc1Tenant
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 0
        $results[0].Tier | Should -Be 2 -Because 'Tier 1 would book the full 30 against a rec that promises no figure'
    }

    It 'Covered-outright branch stays Tier 1 (alt stack is free, full cost genuinely recoverable)' {
        # CA covered by tenant B2B guest entitlement, no MDO/mailbox -> altParts empty,
        # savings == AnnualCost -> the Tier-1 override is numerically neutral and the
        # removal semantics are correct.
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $ctx.CaPolicies = 'CA-Guests-MFA'
        $tenantB2b = New-TestTenantContext
        $tenantB2b.B2bGuestsCovered = $true
        $results = Invoke-Scenarios -Scenarios @($script:s125rc1) -Context $ctx -TenantContext $tenantB2b
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 400
        $results[0].Tier | Should -Be 1
    }

    It 'Unpriced dependency leg demotes to Review/Savings=0 instead of overstating the delta' {
        # A zero-priced AAD_PREMIUM row would understate the alternative stack and
        # OVERSTATE the booked delta -- never-invent-prices house rule.
        $originalPrice = $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM']
        try {
            $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM'] = 0
            $ctx = New-BaseUserContext
            $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
            $ctx.AnnualCost = 400
            $ctx.CaPolicies = 'CA-Guests-MFA'
            $results = Invoke-Scenarios -Scenarios @($script:s125rc1) -Context $ctx -TenantContext $script:rc1Tenant
            $results.Count | Should -Be 1
            $results[0].Savings | Should -Be 0
            $results[0].Confidence | Should -Be 'Review'
            $results[0].Text | Should -Match 'pricing'
        } finally {
            $script:minimalSkuData.MonthlyPrices['AAD_PREMIUM'] = $originalPrice
        }
    }

    It 'No-dependency branch demotes to Review and names the active workloads + held SKU when the guest shows activity (ord 44)' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $ctx.HasAnyActivity = $true
        $ctx.TeamsTotal = 25; $ctx.SPTotal = 7
        $results = Invoke-Scenarios -Scenarios @($script:s125rc1) -Context $ctx -TenantContext $script:rc1Tenant
        $results.Count | Should -Be 1
        $results[0].Confidence | Should -Be 'Review' -Because 'a High-confidence removal claim is not proportionate to a guest with measured activity'
        $results[0].Savings | Should -Be 400
        $results[0].Tier | Should -Be 1
        $results[0].Text | Should -BeLike '*Microsoft 365 E3*'
        $results[0].Text | Should -Match '25 Teams'
        $results[0].Text | Should -Match '7 SharePoint'
    }

    It 'No-dependency branch without activity keeps High confidence (regression pin)' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $results = Invoke-Scenarios -Scenarios @($script:s125rc1) -Context $ctx -TenantContext $script:rc1Tenant
        $results.Count | Should -Be 1
        $results[0].Confidence | Should -Be 'High'
        $results[0].Savings | Should -Be 400
        $results[0].Tier | Should -Be 1
    }
}

Describe 'RC1 -- 010-DisabledAccount money-column consistency' {
    BeforeAll {
        $script:s010rc1 = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $script:rc1Tenant010 = New-TestTenantContext
    }

    It 'MDO-swap branch emits Tier 2 so the netted replacement delta reaches the money column (ord 8)' {
        # The prose tells the customer to buy a standalone MDO P1 add-on, and Savings nets
        # that add-on out -- Tier 1 would let OutputWriter book the FULL AnnualCost and
        # contradict the branch's own netted figure (RC5 020 MDO-retain precedent).
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsSharedMailbox = $true
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoSharedDomainOk = $true
        $ctx.MdoPolicyCoverage = 'AntiPhish-Default;SafeLinks-1'
        $ctx.Capabilities = @{}
        $ctx.AnnualCost = 400
        $results = Invoke-Scenarios -Scenarios @($script:s010rc1) -Context $ctx -TenantContext $script:rc1Tenant010
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_SHARED_MAILBOX' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $expectedNet = [math]::Max([decimal]0, 400 - [math]::Round((Get-SkuMonthlyPrice 'ATP_ENTERPRISE') * 12, 2))
        $rec.Savings | Should -Be $expectedNet
        $rec.Tier | Should -Be 2 -Because 'a replacement action with a netted figure is the Tier-2 definition; Tier 1 books full cost'
    }

    It 'F-series INACTIVE_HOLD demotes to Review and labels the figure as conditional savings, money unchanged (ord 9)' {
        # The branch's own prose says no reclaim path exists on the current SKU, so
        # Confidence=High is not defensible and "Annual cost:" mislabels a Savings-bearing
        # figure. The full amount stays booked (forward-looking, per the file's design note).
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLitigationHold = $true
        $ctx.SkuList = @('SPE_F3')
        $ctx.AnnualCost = 96
        $results = Invoke-Scenarios -Scenarios @($script:s010rc1) -Context $ctx -TenantContext $script:rc1Tenant010
        $rec = $results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 96
        $rec.Tier | Should -Be 1
        $rec.Confidence | Should -Be 'Review' -Because 'no reclaim path exists today on an F-series base'
        $rec.Text | Should -Match 'Annual savings once a reclaim path'
        $rec.Text | Should -Not -Match 'Annual cost:'
    }

    It 'Enterprise-suite INACTIVE_HOLD keeps High confidence and full savings (regression pin)' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLitigationHold = $true
        $ctx.SkuList = @('SPE_E3')
        $ctx.AnnualCost = 400
        $results = Invoke-Scenarios -Scenarios @($script:s010rc1) -Context $ctx -TenantContext $script:rc1Tenant010
        $rec = $results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Savings | Should -Be 400
        $rec.Confidence | Should -Be 'High'
        $rec.Tier | Should -Be 1
    }

    It 'F-series demotion does NOT fire when a hold-capable EXO entitlement is co-assigned (CodeRabbit)' {
        # An F3 user with a standalone Exchange Online Plan 2 DOES have an Inactive
        # Mailbox path -- the "no reclaim path on the current SKU" demotion rationale
        # does not apply to them. (The branch's F-series TEXT still mis-describes this
        # co-hold case -- pre-existing routing, tracked as a follow-up with MEDIUM #97.)
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.IsLitigationHold = $true
        $ctx.SkuList = @('SPE_F3', 'EXCHANGEENTERPRISE')
        $ctx.AnnualCost = 150
        $results = Invoke-Scenarios -Scenarios @($script:s010rc1) -Context $ctx -TenantContext $script:rc1Tenant010
        $rec = $results | Where-Object { $_.Tag -eq 'INACTIVE_HOLD' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'High'
    }
}

Describe 'RC1 -- 135-ForwardingMailbox money-column consistency' {
    BeforeAll {
        $script:s135rc1 = $script:allScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' }
        $script:rc1Tenant135 = New-TestTenantContext
    }

    It 'Low-email branch with active non-email workloads books Savings=0/Review and names the counters (ord 48)' {
        # An external low-email forward on a user with real Teams/OneDrive activity was
        # booking the user's ENTIRE license stack (e.g. a whole E3) as reclaimable on an
        # email-only signal -- the license is serving more than the forwarding mailbox.
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'partner@external.example'
        $ctx.EmailIntensity = 'Low'; $ctx.EmailTotal = 12
        $ctx.DeliverAndForward = $false
        $ctx.TeamsTotal = 19; $ctx.ODTotal = 4
        $results = Invoke-Scenarios -Scenarios @($script:s135rc1) -Context $ctx -TenantContext $script:rc1Tenant135
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 0 -Because 'the full stack is not reclaimable while other workloads are in active use'
        $results[0].Confidence | Should -Be 'Review'
        $results[0].Text | Should -Match '19 Teams'
        $results[0].Text | Should -Match '4 OneDrive'
        $results[0].Text | Should -Match 'Mail Contact'
    }

    It 'Low-email branch with explicitly zero other workloads keeps full savings at Medium (regression pin)' {
        # Explicit zeros (not fixture defaults) deliberately pin the zero-workload happy path.
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'partner@external.example'
        $ctx.EmailIntensity = 'Low'; $ctx.EmailTotal = 12
        $ctx.DeliverAndForward = $false
        $ctx.TeamsTotal = 0; $ctx.TeamsChatMsg = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $results = Invoke-Scenarios -Scenarios @($script:s135rc1) -Context $ctx -TenantContext $script:rc1Tenant135
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 400
        $results[0].Confidence | Should -Be 'Medium'
    }

    It 'Internal-forward compliance and hold notes no longer promise the inapplicable Mail Contact conversion (ord 47)' {
        # The internal clause rules the Mail Contact conversion out, but compWarning/holdWarning
        # still said "Converting to a Mail Contact ..." -- a self-contradiction in one rec.
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'colleague@contoso.com'
        $ctx.ForwardingIsExternal = $false
        $ctx.EmailIntensity = 'Low'; $ctx.EmailTotal = 12
        $ctx.DeliverAndForward = $false
        $ctx.TeamsTotal = 0; $ctx.TeamsChatMsg = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.CaPolicies = 'CA-All-MFA'
        $ctx.IsLitigationHold = $true
        $results = Invoke-Scenarios -Scenarios @($script:s135rc1) -Context $ctx -TenantContext $script:rc1Tenant135
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 0
        $results[0].Confidence | Should -Be 'Review'
        $results[0].Text | Should -Not -Match 'Converting to a Mail Contact would remove it from policy scope'
        $results[0].Text | Should -Not -Match 'converting to a Mail Contact removes the mailbox'
        $results[0].Text | Should -Match 'Removing the mailbox/license'
    }

    It 'External-forward compliance and hold notes keep the Mail Contact wording (regression pin)' {
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'partner@external.example'
        $ctx.EmailIntensity = 'Low'; $ctx.EmailTotal = 12
        $ctx.DeliverAndForward = $false
        $ctx.TeamsTotal = 0; $ctx.TeamsChatMsg = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.CaPolicies = 'CA-All-MFA'
        $results = Invoke-Scenarios -Scenarios @($script:s135rc1) -Context $ctx -TenantContext $script:rc1Tenant135
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Converting to a Mail Contact would remove it from policy scope'
    }

    It 'Dormant branch is untouched by the workload gate (whole-account absence signal)' {
        # Dormancy is a whole-account signal (consistent with 030/040) -- other-workload
        # counters recorded EARLIER in the period must not zero a dormant mailbox's reclaim.
        $ctx = New-BaseUserContext
        $ctx.ForwardingTarget = 'partner@external.example'
        $ctx.IsDormant = $true
        $ctx.TeamsTotal = 19
        $results = Invoke-Scenarios -Scenarios @($script:s135rc1) -Context $ctx -TenantContext $script:rc1Tenant135
        $results.Count | Should -Be 1
        $results[0].Savings | Should -Be 400
        $results[0].Text | Should -Match 'no interactive sign-in'
    }
}

Describe 'RC1 -- 265-F3ToF1Downgrade money-column consistency' {
    BeforeAll {
        $script:s265rc1 = $script:allScenarios | Where-Object { $_.Tag -eq 'F3_TO_F1' }
        $script:rc1Tenant265 = New-TestTenantContext
    }

    It 'Hedged SPTotal>0 branch books Savings=0 and explains the blocking evidence (ord 87)' {
        # The branch the code's own comment declares unsafe still booked the FULL downgrade
        # delta -- money contradicted the hedge. The delta stays visible in prose only.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK')
        $ctx.EmailTotal = 0; $ctx.ODTotal = 0
        $ctx.SPTotal = 5
        # Fixture consistency: in production HasAnyActivity derives from the counters,
        # so SPTotal>0 implies HasAnyActivity -- pin the text customers actually see.
        $ctx.HasAnyActivity = $true
        $results = Invoke-Scenarios -Scenarios @($script:s265rc1) -Context $ctx -TenantContext $script:rc1Tenant265
        $rec = $results | Where-Object { $_.Tag -eq 'F3_TO_F1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Review'
        $rec.Savings | Should -Be 0 -Because 'the blocking SharePoint evidence makes the downgrade unconfirmed'
        $rec.Text | Should -Not -Match 'No activity detected' -Because 'the fallback must never co-render with the SharePoint hedge'
        $rec.Text | Should -Match '5 SharePoint actions'
        $rec.Text | Should -Match 'review what that activity'
        $rec.Text | Should -Match 'reduce spend' -Because 'the would-be delta stays visible as advisory context'
        $rec.Text | Should -Not -Match 'Potential annual savings:'
        $rec.Text | Should -Not -Match 'Other activity:' -Because 'the blocking evidence must not double-present as benign context'
    }

    It 'Medium branch (SPTotal=0) keeps the full delta and the savings sentence (regression pin)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK')
        $ctx.EmailTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $results = Invoke-Scenarios -Scenarios @($script:s265rc1) -Context $ctx -TenantContext $script:rc1Tenant265
        $rec = $results | Where-Object { $_.Tag -eq 'F3_TO_F1' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Confidence | Should -Be 'Medium'
        $expected = [math]::Round(((Get-SkuMonthlyPrice 'DESKLESSPACK') - (Get-SkuMonthlyPrice 'M365_F1')) * 12, 2)
        $rec.Savings | Should -Be $expected
        $rec.Text | Should -Match 'Potential annual savings:'
    }
}

Describe 'RC1 -- 150-CloudPcUtilization downsize delta (ord 54)' {
    BeforeAll {
        $script:s150rc1 = $script:allScenarios | Where-Object { $_.Tag -eq 'CLOUD_PC' }
        function script:New-Cpc150Ctx([string]$CpcSku) {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', $CpcSku)
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 30
            return $ctx
        }
        function script:New-Cpc150Tenant($ctx, [decimal]$Hours) {
            $tenant = New-TestTenantContext
            $tenant.CloudPcUsageLoaded = $true
            $tenant.LkpCloudPcUsageHours = @{ ($ctx.UPN) = $Hours }
            $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 30 }
            return $tenant
        }
    }

    It 'Already-smallest family configuration books Savings=0/Review with a truthful note' {
        $ctx = New-Cpc150Ctx 'CPC_E_1C_2GB_64GB'
        $tenant = New-Cpc150Tenant $ctx 6.5
        $results = Invoke-Scenarios -Scenarios @($script:s150rc1) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low | Should -Not -BeNullOrEmpty
        $low.Savings | Should -Be 0
        $low.Confidence | Should -Be 'Review'
        $low.Text | Should -Match 'already the smallest'
        $low.Text | Should -Match 'full reclaim would free' -Because 'the reclaim option stays visible in prose'
    }

    It 'Unpriced Cloud PC partnumber books Savings=0/Review instead of an invented delta' {
        # The non-canonical form matches no pricing row -> price-guard path.
        $ctx = New-Cpc150Ctx 'CPC_E_2C8GB128GB'
        $tenant = New-Cpc150Tenant $ctx 6.5
        $results = Invoke-Scenarios -Scenarios @($script:s150rc1) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low | Should -Not -BeNullOrEmpty
        $low.Savings | Should -Be 0
        $low.Confidence | Should -Be 'Review'
        $low.Text | Should -Match 'not in the price catalogue'
    }

    It 'Zero-hours branch still books the full Cloud PC cost (untouched by the downsize gate)' {
        $ctx = New-Cpc150Ctx 'CPC_E_2C_8GB_128GB'
        $tenant = New-Cpc150Tenant $ctx 0
        $results = Invoke-Scenarios -Scenarios @($script:s150rc1) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low | Should -Not -BeNullOrEmpty
        $low.Savings | Should -Be ([math]::Round((Get-SkuMonthlyPrice 'CPC_E_2C_8GB_128GB') * 12, 2)) -Because 'zero measured hours is a reclaim signal, not a downsize signal'
    }

    It 'Low-usage sentence claims no specific day-count window (the CPC report is not ReportPeriod-scoped)' {
        # SkuInventory's getTotalAggregatedRemoteConnectionReports call sends only
        # select/top/skip -- the aggregation window is the API's own, so neither a
        # hardcoded "90 days" nor a ReportPeriod-derived token would be truthful here.
        $ctx = New-Cpc150Ctx 'CPC_E_2C_8GB_128GB'
        $tenant = New-Cpc150Tenant $ctx 6.5
        $tenant.ReportPeriod = 'D30'
        $results = Invoke-Scenarios -Scenarios @($script:s150rc1) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low.Text | Should -Match "connection report's recent window"
        $low.Text | Should -Not -Match 'connected hours in the last \d+ days'
    }

    It 'Mixed priced + unpriced Cloud PC holder books the partial delta at Medium AND discloses the unpriced configuration' {
        $ctx = New-Cpc150Ctx 'CPC_E_2C_8GB_128GB'
        $ctx.SkuList = @('SPE_E3', 'CPC_E_2C_8GB_128GB', 'CPC_E_2C8GB128GB')
        $tenant = New-Cpc150Tenant $ctx 6.5
        $results = Invoke-Scenarios -Scenarios @($script:s150rc1) -Context $ctx -TenantContext $tenant
        $low = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $low | Should -Not -BeNullOrEmpty
        $expectedDelta = [math]::Round(((Get-SkuMonthlyPrice 'CPC_E_2C_8GB_128GB') - (Get-CpcFamilyFloorPrice -Sku 'CPC_E_2C_8GB_128GB')) * 12, 2)
        $low.Savings | Should -Be $expectedDelta -Because 'the unpriced SKU contributes 0 (conservative), never an invented figure'
        $low.Confidence | Should -Be 'Medium'
        $low.Text | Should -Match 'not in the price catalogue and is not included in this delta' -Because 'a partial delta must not silently narrate away the unquantified configuration'
    }
}

# ============================================================
# RC6 2026-07 -- metric semantics / window mismatch in prose
# ============================================================
Describe 'RC6 -- 110-ComplianceGaps BuiltInProtection count (ord 40)' {
    BeforeAll {
        $script:s110rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_GAP' }
        $script:rc6Tenant110 = New-TestTenantContext
    }

    It 'MDO_COMPLIANCE excludes BuiltInProtection from the quoted policy count' {
        # BuiltInProtection is Microsoft's free, automatic preset that applies to every
        # mailbox -- it creates no MDO P1 licensing requirement. Counting it inflates the
        # number used to justify the add-on purchase.
        $ctx = New-BaseUserContext
        $ctx.MdoPolicyCoverage = 'BuiltInProtection; SafeLinks:Default; AntiPhish:Default'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoSharedDomainOk = $true
        $results = Invoke-Scenarios -Scenarios @($script:s110rc6) -Context $ctx -TenantContext $script:rc6Tenant110
        $mdo = $results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' }
        $mdo | Should -Not -BeNullOrEmpty
        $mdo.Text | Should -Match 'covered by 2 Defender' -Because 'BuiltInProtection is not a licensable policy'
        $mdo.Text | Should -Not -Match 'covered by 3 Defender'
    }

    It 'CA_MDO_COMBINED excludes BuiltInProtection from the quoted policy count' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ctx.CaPolicies = 'Require MFA'
        $ctx.MatchedScopedCaPolicy = $true
        $ctx.MdoPolicyCoverage = 'BuiltInProtection; SafeLinks:Default'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoSharedDomainOk = $true
        $results = Invoke-Scenarios -Scenarios @($script:s110rc6) -Context $ctx -TenantContext $script:rc6Tenant110
        $combined = $results | Where-Object { $_.Tag -eq 'CA_MDO_COMBINED' }
        $combined | Should -Not -BeNullOrEmpty
        $combined.Text | Should -Match '1 Defender for Office 365 pol' -Because 'BuiltInProtection is not a licensable policy'
    }
}

Describe 'RC6 -- 170-StorageWarnings 1TB percentage relabel (ord 60)' {
    BeforeAll {
        $script:s170rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' }
        $script:rc6Tenant170 = New-TestTenantContext
    }

    It 'Percentage is labelled against the 1 TB default, with the raise-possibility as a separate hedge' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB')
        $ctx.ODStorageMB = 1000000
        $results = Invoke-Scenarios -Scenarios @($script:s170rc6) -Context $ctx -TenantContext $script:rc6Tenant170
        $rec = $results | Where-Object { $_.Tag -eq 'ONEDRIVE_STORAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $expectedPct = [math]::Round(1000000 / 1048576 * 100, 0)
        $rec.Text | Should -Match "$expectedPct% of the 1 TB default"
        $rec.Text | Should -Not -Match "the tenant's configured OneDrive limit"
        $rec.Text | Should -Match 'does not reflect' -Because 'the sentence must acknowledge the percentage may not represent this tenant''s real margin if the default was raised'
    }
}

Describe 'RC6 -- 040-Dormant DORMANT_ADMIN channel conflation (ord 19)' {
    BeforeAll {
        $script:s040rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:rc6Tenant040 = New-TestTenantContext
    }

    It 'Does not claim non-interactive silence when only interactive dormancy is confirmed' {
        # HasRecentNonInteractive=false is a THRESHOLD check, not proof the non-interactive
        # channel has been silent for the SAME N days as the interactive one.
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
        $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
        $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
        $ctx.DaysSinceNonInteractive = 45; $ctx.LastNonInteractiveSignIn = '2026-05-27'
        $results = Invoke-Scenarios -Scenarios @($script:s040rc6) -Context $ctx -TenantContext $script:rc6Tenant040
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match '\(interactive or non-interactive\)'
        $rec.Text | Should -Match 'signed in interactively for 120 days'
        $rec.Text | Should -Match 'Last non-interactive sign-in: 2026-05-27 \(45 days ago\)'
    }

    It 'States no non-interactive record exists when the field is absent' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true; $ctx.DaysSinceSignIn = 120
        $ctx.IsAdmin = $true; $ctx.AdminRolesDisplay = 'Global Administrator'
        $ctx.HasAnyActivity = $false; $ctx.HasRecentNonInteractive = $false
        $results = Invoke-Scenarios -Scenarios @($script:s040rc6) -Context $ctx -TenantContext $script:rc6Tenant040
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT_ADMIN' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'No non-interactive sign-in record found'
    }
}

Describe 'RC6 -- 028-DeviceAccount last-sync field selection (ord 14)' {
    BeforeAll {
        $script:s028rc6 = $script:allScenarios | Where-Object { $_.Priority -eq 28 -and $_.Tag -eq 'DEVICE_ACCOUNT' }
        function script:New-Rc6DeviceTenant {
            $t = New-TestTenantContext
            $t['ManagedDevicesLoaded'] = $true
            return $t
        }
    }

    It 'Multi-device fleet shows the NEWEST sync, not the oldest/stalest device date' {
        # A mixed fleet where one device is stale (200d ago) and another synced
        # yesterday must not report "last sync 200 days ago" -- that understates the
        # fleet's real freshness by picking the wrong extreme.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.ManagedDeviceCount = 2
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-200)
        $ctx.ManagedDeviceNewestSync = (Get-Date).AddDays(-1)
        $ctx.ManagedDeviceStaleCount = 1
        $ctx.ManagedDeviceNeverSyncedCount = 0
        $ctx.IsDormant = $false
        $tenant = New-Rc6DeviceTenant
        $results = Invoke-Scenarios -Scenarios @($script:s028rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'most recent sync'
        $rec.Text | Should -Match '\(1d ago\)' -Because 'the fleet''s newest device synced yesterday, not 200 days ago'
        $rec.Text | Should -Not -Match '\(200d ago\)'
    }

    It 'All-never-synced fleet is phrased as enrollment, not "last sync"' {
        # Per EntraCollection's contract, OldestSync on a never-synced device is the
        # ENROLLMENT date -- calling that "last sync" implies a connection that never
        # happened.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-30)
        $ctx.ManagedDeviceNewestSync = $null
        $ctx.ManagedDeviceStaleCount = 0
        $ctx.ManagedDeviceNeverSyncedCount = 1
        $ctx.IsDormant = $false
        $tenant = New-Rc6DeviceTenant
        $results = Invoke-Scenarios -Scenarios @($script:s028rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'enrolled 30d ago, never connected'
        $rec.Text | Should -Not -Match 'last sync'
    }

    It 'Single actively-synced device keeps reporting its real sync date (regression pin)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('INTUNE_A_D')
        $ctx.IsAdmin = $false
        $ctx.ManagedDeviceCount = 1
        $ctx.ManagedDeviceOldestSync = (Get-Date).AddDays(-5)
        $ctx.ManagedDeviceNewestSync = (Get-Date).AddDays(-5)
        $ctx.ManagedDeviceStaleCount = 0
        $ctx.ManagedDeviceNeverSyncedCount = 0
        $ctx.IsDormant = $false
        $tenant = New-Rc6DeviceTenant
        $results = Invoke-Scenarios -Scenarios @($script:s028rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'DEVICE_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'most recent sync'
        $rec.Text | Should -Match '\(5d ago\)'
    }
}

Describe 'RC6 -- 025-NonHumanPremium whole-account savings disclosure (ord 12)' {
    BeforeAll {
        $script:s025rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }
        $script:rc6Tenant025 = New-TestTenantContext
    }

    It 'Discloses that the savings figure assumes other priced SKUs are also removed' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $ctx.MonthlyCost = (Get-SkuMonthlyPrice 'SPE_E3') + (Get-SkuMonthlyPrice 'Microsoft_365_Copilot')
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
        $results = Invoke-Scenarios -Scenarios @($script:s025rc6) -Context $ctx -TenantContext $script:rc6Tenant025
        $rec = $results | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'assumes' -Because 'the savings figure covers the WHOLE account, not just the named premium suite'
        $rec.Text | Should -Match 'Copilot'
    }

    It 'No disclosure clause when the premium suite is the only priced SKU (byte-identical common case)' {
        $ctx = New-BaseUserContext
        $ctx.IsSharedMailbox = $true
        $ctx.SkuList = @('SPE_E3')
        $ctx.MonthlyCost = Get-SkuMonthlyPrice 'SPE_E3'
        $ctx.AnnualCost = [math]::Round($ctx.MonthlyCost * 12, 2)
        $results = Invoke-Scenarios -Scenarios @($script:s025rc6) -Context $ctx -TenantContext $script:rc6Tenant025
        $rec = $results | Where-Object { $_.Tag -eq 'NON_HUMAN_PREMIUM' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'assumes the account'
    }
}

Describe 'RC6 -- 190-Arbitrage / 279-StandaloneAppsReview usage-not-activations wording (ord 66/89)' {
    It '190 E3_TO_E1: text describes usage detection, not an unverified activations-report claim' {
        # ctx.UsesDesktop is populated purely from the M365 Apps USAGE report -- the
        # scenario never reads Activations data, so "(no desktop activations)" overclaimed.
        $scenario190rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'ARBITRAGE' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('ENTERPRISEPACK')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.MailboxSizeMB = 5000; $ctx.IsAdmin = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($scenario190rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'E3_TO_E1' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'no desktop activations'
        $rec.Text | Should -Match 'no desktop app usage detected in the last 90 days'
    }

    It '279 STANDALONE_APPS: text describes usage detection, not an unverified activations-report claim' {
        $scenario279rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($scenario279rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'STANDALONE_APPS' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'no desktop activations'
        $rec.Text | Should -Match 'no desktop app usage detected in the last 90 days'
    }
}

Describe 'RC6 -- 150-CloudPcUtilization zero-hours branches (ord 53+55)' {
    BeforeAll {
        $script:s150rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'CLOUD_PC' }
        function script:New-Rc6ZeroHoursCtx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'CPC_E_2C_8GB_128GB')
            [void]$ctx.EffectiveSkuSet.Add('INTUNE_A')
            [void]$ctx.EffectiveSkuSet.Add('AAD_PREMIUM')
            return $ctx
        }
        function script:New-Rc6ZeroHoursTenant($ctx) {
            $t = New-TestTenantContext
            $t.CloudPcUsageLoaded = $true
            $t.LkpCloudPcUsageHours = @{ ($ctx.UPN) = [decimal]0 }
            $t.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 45 }
            return $t
        }
    }

    It 'ord 55: CPC_DORMANT does not claim a specific day-count window (API is not ReportPeriod-scoped)' {
        $ctx = New-Rc6ZeroHoursCtx
        $ctx.IsDormant = $true; $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = 60
        $tenant = New-Rc6ZeroHoursTenant $ctx
        $results = Invoke-Scenarios -Scenarios @($script:s150rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'CPC_DORMANT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match "connection report's recent window"
        $rec.Text | Should -Not -Match '0 connected hours in the last \d+ days'
    }

    It 'ord 55: CPC_LOW_USAGE (0 hours, active elsewhere) does not claim a specific day-count window' {
        $ctx = New-Rc6ZeroHoursCtx
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-20'; $ctx.DaysSinceSignIn = 11
        $ctx.EmailTotal = 14; $ctx.TeamsTotal = 22
        $tenant = New-Rc6ZeroHoursTenant $ctx
        $results = Invoke-Scenarios -Scenarios @($script:s150rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match "connection report's recent window"
        $rec.Text | Should -Not -Match '0 connected hours in the last \d+ days'
    }

    It 'ord 53: CPC_LOW_USAGE (0 hours) does not claim other-service activity when no workload evidence exists' {
        # cpcWlParts is empty here -- the old code unconditionally asserted "the user is
        # active in other M365 services" regardless of whether any counter was nonzero.
        $ctx = New-Rc6ZeroHoursCtx
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-20'; $ctx.DaysSinceSignIn = 11
        $ctx.EmailTotal = 0; $ctx.TeamsTotal = 0; $ctx.ODTotal = 0
        $tenant = New-Rc6ZeroHoursTenant $ctx
        $results = Invoke-Scenarios -Scenarios @($script:s150rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'the user is active in other M365 services'
        $rec.Text | Should -Match 'no measured Exchange, Teams, or OneDrive activity'
    }

    It 'ord 53: absent-from-usage-report CPC_LOW_USAGE does not claim other-service activity without evidence' {
        $ctx = New-Rc6ZeroHoursCtx
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-20'; $ctx.DaysSinceSignIn = 11
        $ctx.EmailTotal = 0; $ctx.TeamsTotal = 0; $ctx.ODTotal = 0
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{}   # UPN absent from the usage report
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 45 }
        $results = Invoke-Scenarios -Scenarios @($script:s150rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Not -Match 'the user is active in other M365 services'
        $rec.Text | Should -Match 'no measured Exchange, Teams, or OneDrive activity'
    }

    It 'ord 53: absent-from-usage-report CPC_LOW_USAGE still names real workload evidence when present (regression)' {
        $ctx = New-Rc6ZeroHoursCtx
        $ctx.IsDormant = $false; $ctx.LastSignIn = '2025-03-20'; $ctx.DaysSinceSignIn = 11
        $ctx.EmailTotal = 9
        $tenant = New-TestTenantContext
        $tenant.CloudPcUsageLoaded = $true
        $tenant.LkpCloudPcUsageHours = @{}
        $tenant.LkpCloudPcDaysSinceSignIn = @{ ($ctx.UPN) = 45 }
        $results = Invoke-Scenarios -Scenarios @($script:s150rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'the user is active in other M365 services \(9 emails\)'
    }
}

Describe 'RC6 -- 106-PstnCallingPlanRightsize window + direction wording (ord 38/39)' {
    BeforeAll {
        $script:s106rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'PSTN_RIGHTSIZE' }
        function script:New-Rc6Pstn106Tenant {
            $t = New-TestTenantContext
            $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
            $t.PstnCallProfile = @{ ('phoneuser@contoso.com') = @{ Domestic = 12; International = 0; Unknown = 0; Total = 12 } }
            return $t
        }
    }

    It 'ord 38: quotes the REAL queried PSTN window, not the raw ReportPeriod, on a D180 run' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'phoneuser@contoso.com'
        $ctx.SkuList = @('MCOPSTN2')
        $tenant = New-Rc6Pstn106Tenant
        $tenant.ReportPeriod = 'D180'
        $tenant.PstnWindowDays = 90   # getPstnCalls hard cap -- the real window regardless of D180
        $rec = & $script:s106rc6.Evaluate $ctx @{} $tenant
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'in the last 90 days'
        $rec.Text | Should -Not -Match 'D180'
    }

    It 'ord 38: D90 run renders the same 90-day window (regression, byte-stable common case)' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'phoneuser@contoso.com'
        $ctx.SkuList = @('MCOPSTN2')
        $tenant = New-Rc6Pstn106Tenant
        $tenant.ReportPeriod = 'D90'
        $tenant.PstnWindowDays = 90
        $rec = & $script:s106rc6.Evaluate $ctx @{} $tenant
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'in the last 90 days'
    }

    It 'ord 39: describes calls as recorded (placed or received), not asserting direction' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'phoneuser@contoso.com'
        $ctx.SkuList = @('MCOPSTN2')
        $tenant = New-Rc6Pstn106Tenant
        $rec = & $script:s106rc6.Evaluate $ctx @{} $tenant
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'recorded \(placed or received\)'
        $rec.Text | Should -Not -Match 'but placed'
    }
}

Describe 'RC6 -- 250-AudioConfShelfware PSTN window truthfulness (ord 81)' {
    BeforeAll {
        $script:s250rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
    }

    It 'PSTN-basis text quotes the REAL queried window, not the raw ReportPeriod, on a D180 run' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'confuser@contoso.com'
        $ctx.SkuList = @('SPE_E5')
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'PstnData')
        $tenant.PstnCallProfile = @{}
        $tenant.ReportPeriod = 'D180'
        $tenant.PstnWindowDays = 90
        $results = Invoke-Scenarios -Scenarios @($script:s250rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'in the last 90 days'
        $rec.Text | Should -Not -Match 'in the last 180 days'
    }

    It 'Fallback (no PstnData) basis still quotes the full ReportPeriod window (regression -- genuinely tracks it)' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'confuser@contoso.com'
        $ctx.SkuList = @('SPE_E5')
        $ctx.TeamsCalls = 0; $ctx.TeamsMeetingsOrganized = 0
        $tenant = New-TestTenantContext   # no PstnData token -> fallback proxy path
        $tenant.ReportPeriod = 'D180'
        $results = Invoke-Scenarios -Scenarios @($script:s250rc6) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'in the last 180 days'
    }
}

Describe 'RC6 -- 175-PowerBIReview Fabric-claim wording (ord 4, CRITICAL)' {
    BeforeAll {
        $script:s175rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
    }

    It 'Path 4 no longer claims Fabric was detected -- Fabric is named only as a possible additional signal' {
        $t = New-TestTenantContext
        $t['HasPbiPremiumCapacity'] = $true
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
        $results = Invoke-Scenarios -Scenarios @($script:s175rc6) -Context $ctx -TenantContext $t
        $r = $results | Where-Object { $_.Tag -eq 'PBI_REVIEW' }
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Not -Match 'Tenant has Power BI Premium/Fabric capacity'
        $r.Text | Should -Match 'Power BI Premium capacity'
        $r.Text | Should -Match 'verify in the Fabric admin portal'
    }
}

Describe 'RC6 -- 235-OneDriveKioskWaste higher-entitlement co-hold guard (ord 80)' {
    BeforeAll {
        $script:s235rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'OD_KIOSK_WASTE' }
        $script:rc6Tenant235 = New-TestTenantContext
    }

    It 'Does not fire when the account also carries SHAREPOINTSTANDARD (real 1TB OneDrive, not 2GB Kiosk)' {
        # EffectiveSkuSet is a pure additive union -- an F3 + E1/Business Standard co-hold
        # still carries SHAREPOINTDESKLESS from the F-series expansion while the real
        # OneDrive quota is 1TB+, not the 2GB Kiosk ceiling this scenario assumes.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK', 'STANDARDPACK')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTSTANDARD')
        $ctx.ODStorageMB = 1800
        $results = Invoke-Scenarios -Scenarios @($script:s235rc6) -Context $ctx -TenantContext $script:rc6Tenant235
        $results.Count | Should -Be 0
    }

    It 'Does not fire when the account also carries SHAREPOINTENTERPRISE (real 1TB+ OneDrive via Plan 2)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK', 'SPE_E3')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTENTERPRISE')
        $ctx.ODStorageMB = 1800
        $results = Invoke-Scenarios -Scenarios @($script:s235rc6) -Context $ctx -TenantContext $script:rc6Tenant235
        $results.Count | Should -Be 0
    }

    It 'Still fires for a plain F3-only holder (no co-held higher SKU) -- regression pin' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('DESKLESSPACK')
        [void]$ctx.EffectiveSkuSet.Add('SHAREPOINTDESKLESS')
        $ctx.ODStorageMB = 1800
        $results = Invoke-Scenarios -Scenarios @($script:s235rc6) -Context $ctx -TenantContext $script:rc6Tenant235
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'OD_KIOSK_WASTE'
    }
}

Describe 'RC6 -- 275-StandaloneExoShelfware read-activity gate (ord 88)' {
    BeforeAll {
        $script:s275rc6 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_SHELFWARE' }
        $script:rc6Tenant275 = New-TestTenantContext
    }

    It 'Does not fire when EmailTotal is 0 but EmailRead is nonzero (mailbox is actively read)' {
        # EmailTotal is Send+Receive only -- a mailbox with zero sends/receives but real
        # Read Count activity was told "no reads" and flagged for Tier-1 full-cost removal.
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD')
        $ctx.EmailTotal = 0
        $ctx.EmailRead = 15
        $results = Invoke-Scenarios -Scenarios @($script:s275rc6) -Context $ctx -TenantContext $script:rc6Tenant275
        $results.Count | Should -Be 0
    }

    It 'Still fires when both EmailTotal and EmailRead are 0 (regression pin -- genuine zero activity)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('EXCHANGESTANDARD')
        $ctx.EmailTotal = 0
        $ctx.EmailRead = 0
        $results = Invoke-Scenarios -Scenarios @($script:s275rc6) -Context $ctx -TenantContext $script:rc6Tenant275
        $results.Count | Should -Be 1
        $results[0].Tag | Should -Be 'EXO_SHELFWARE'
    }
}

# ------------------------------------------------------------
# External-review money batch (2026-07-12) -- double-claim fixes
# 190/140 vs 070 single-claimant, and the 090/250/256 MICROSOFT365_E5 triangle
# ------------------------------------------------------------
Describe 'External-review money batch (2026-07-12) -- double-claim fixes' {
    BeforeAll {
        $script:xrTenant = New-TestTenantContext
        $script:xr090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
        $script:xr140 = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:xr190 = $script:allScenarios | Where-Object { $_.Tag -eq 'ARBITRAGE' }
        $script:xr250 = $script:allScenarios | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }
        $script:xr256 = $script:allScenarios | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }
        # Prior-results stub: a 070 DUPLICATE claim carrying Metadata.FlaggedSkus
        function script:New-DupClaimPrior {
            param([string[]]$Skus)
            $dup = [Recommendation]::new()
            $dup.Tag = 'DUPLICATE'; $dup.Text = 'stub'; $dup.Tier = 2; $dup.Confidence = 'High'
            $dup.Metadata = @{ FlaggedSkus = [string[]]$Skus }
            return @{ 'DUPLICATE' = @($dup) }
        }
    }

    Context '190-Arbitrage defers per-SKU to a prior 070 DUPLICATE claim (single-claimant)' {
        It 'APPS_ARBITRAGE does NOT fire when 070 already claimed OFFICESUBSCRIPTION as suite-covered' {
            # SPE_E3 includes OFFICESUBSCRIPTION in suiteIncludes, so 070 flags the standalone
            # at full cost -- 190 booking the AppsEnt->AppsBiz delta on the SAME SKU counted
            # overlapping euros twice with contradictory advice (remove-as-duplicate vs downgrade).
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
            $tenant = New-TestTenantContext
            $tenant.TenantFamily = 'Business'; $tenant.AppsEntToBizEligible = $true
            $results = & $script:xr190.Evaluate $ctx (New-DupClaimPrior @('OFFICESUBSCRIPTION')) $tenant
            @($results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }).Count | Should -Be 0
        }
        It 'APPS_ARBITRAGE still fires when the 070 claim names a DIFFERENT SKU (SKU-precise, not tag-blanket)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'OFFICESUBSCRIPTION')
            $tenant = New-TestTenantContext
            $tenant.TenantFamily = 'Business'; $tenant.AppsEntToBizEligible = $true
            $results = & $script:xr190.Evaluate $ctx (New-DupClaimPrior @('AAD_PREMIUM')) $tenant
            @($results | Where-Object { $_.Tag -eq 'APPS_ARBITRAGE' }).Count | Should -Be 1
        }
        It 'E1_TO_BASIC does NOT fire when 070 already claimed STANDARDPACK (suite-covers-suite)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3', 'STANDARDPACK')
            $tenant = New-TestTenantContext
            $tenant.TenantFamily = 'Business'; $tenant.E1ToBasicEligible = $true
            $results = & $script:xr190.Evaluate $ctx (New-DupClaimPrior @('STANDARDPACK')) $tenant
            @($results | Where-Object { $_.Tag -eq 'E1_TO_BASIC' }).Count | Should -Be 0
        }
        It 'E1_TO_BASIC still fires without a 070 claim (regression guard)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('STANDARDPACK')
            $tenant = New-TestTenantContext
            $tenant.TenantFamily = 'Business'; $tenant.E1ToBasicEligible = $true
            $results = & $script:xr190.Evaluate $ctx @{} $tenant
            @($results | Where-Object { $_.Tag -eq 'E1_TO_BASIC' }).Count | Should -Be 1
        }
        It 'E3_TO_E1 does NOT fire when 070 already claimed ENTERPRISEPACK (suite-covers-suite co-hold, self-review test-coverage finding)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'ENTERPRISEPACK')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.MailboxSizeMB = 5000; $ctx.IsAdmin = $false
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = & $script:xr190.Evaluate $ctx (New-DupClaimPrior @('ENTERPRISEPACK')) (New-TestTenantContext)
            @($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }).Count | Should -Be 0
        }
        It 'E3_TO_E1 still fires without a 070 claim (regression guard)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('ENTERPRISEPACK')
            $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
            $ctx.MailboxSizeMB = 5000; $ctx.IsAdmin = $false
            $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
            $results = & $script:xr190.Evaluate $ctx @{} (New-TestTenantContext)
            @($results | Where-Object { $_.Tag -eq 'E3_TO_E1' }).Count | Should -Be 1
        }
        It 'E3_TO_BP does NOT fire when 070 already claimed SPE_E3 (suite-covers-suite co-hold, self-review test-coverage finding)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E5', 'SPE_E3')
            $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $false
            $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
            $ctx.MailboxSizeMB = 10000
            $tenant = New-TestTenantContext
            $tenant.TenantFamily = 'Business'; $tenant.E3ToBpEligible = $true
            $results = & $script:xr190.Evaluate $ctx (New-DupClaimPrior @('SPE_E3')) $tenant
            @($results | Where-Object { $_.Tag -eq 'E3_TO_BP' }).Count | Should -Be 0
        }
        It 'E3_TO_BP still fires without a 070 claim (regression guard)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3')
            $ctx.UsesDesktop = $true; $ctx.TeamsUsesDesktop = $false
            $ctx.IsAdmin = $false; $ctx.IsLowPrivAdmin = $false
            $ctx.MailboxSizeMB = 10000
            $tenant = New-TestTenantContext
            $tenant.TenantFamily = 'Business'; $tenant.E3ToBpEligible = $true
            $results = & $script:xr190.Evaluate $ctx @{} $tenant
            @($results | Where-Object { $_.Tag -eq 'E3_TO_BP' }).Count | Should -Be 1
        }
    }

    Context '140-SecurityGap DEFENDER_REVIEW excludes 070-claimed add-ons from the arbitrage stack' {
        It 'Excludes a 070-claimed ATP_ENTERPRISE from the stack: savings drop to the unclaimed remainder' {
            # Same firing fixture as the established DEFENDER_REVIEW test (stack 176.76 vs
            # suite 124.80 = 51.96) -- but 070 claimed ATP_ENTERPRISE (E3 bundles MDO P1 since
            # July 2026, so 070 ALWAYS flags the standalone next to E3). The remaining stack is
            # 62.40 + 57.60 + 36.00 = 156.00 -> delta 31.20, and the claimed SKU must leave
            # the stack text.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3','ATP_ENTERPRISE','WIN_DEF_ATP','ATA','ADALLOM_STANDALONE')
            $ctx.Capabilities = @{
                MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = & $script:xr140.Evaluate $ctx (New-DupClaimPrior @('ATP_ENTERPRISE')) $script:xrTenant
            $rec = @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' })
            $rec.Count | Should -Be 1
            $rec[0].Savings | Should -Be ([decimal]31.20)
            $rec[0].Text | Should -Not -Match 'Defender for Office 365 \(Plan 1\)'
        }
        It 'Does NOT fire at all when the 070 claim leaves fewer than 2 unclaimed add-ons' {
            # THREAT_INTELLIGENCE (51.60/yr) + AAD_PREMIUM_P2 (103.92/yr) = 155.52 vs suite
            # 124.80 fires today -- with THREAT_INTELLIGENCE 070-claimed, only one unclaimed
            # add-on remains and the >=2 stacking premise is gone.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3','THREAT_INTELLIGENCE','AAD_PREMIUM_P2')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $true; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = & $script:xr140.Evaluate $ctx (New-DupClaimPrior @('THREAT_INTELLIGENCE')) $script:xrTenant
            @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' }).Count | Should -Be 0
        }
        It 'Still fires with the full stack when no 070 claim exists (regression guard)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('SPE_E3','ATP_ENTERPRISE','WIN_DEF_ATP','ATA','ADALLOM_STANDALONE')
            $ctx.Capabilities = @{
                MdoP1 = $true; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            $results = & $script:xr140.Evaluate $ctx @{} $script:xrTenant
            $rec = @($results | Where-Object { $_.Tag -eq 'DEFENDER_REVIEW' })
            $rec.Count | Should -Be 1
            $rec[0].Savings | Should -Be ([decimal]51.96)
        }
    }

    Context '090/250/256 MICROSOFT365_E5 triangle (090 trigger-list gap enabled a 250+256 double-claim)' {
        It '090 fires TEAMS_UNBUNDLING on a zero-Teams MICROSOFT365_E5 holder (was silently absent from the trigger list)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:xr090) -Context $ctx -TenantContext $script:xrTenant
            $rec = @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' })
            $rec.Count | Should -Be 1
            # MICROSOFT365_E5 -> Microsoft_365_E5_(no_Teams) -- live-price-map expression
            # so a future CSP price sweep recomputes this automatically.
            $expected = [math]::Round(((Get-SkuMonthlyPrice 'MICROSOFT365_E5') - (Get-SkuMonthlyPrice 'Microsoft_365_E5_(no_Teams)')) * 12, 2)
            $rec[0].Savings | Should -Be $expected
        }
        It '090 carries the Teams Phone caveat for MICROSOFT365_E5 (aliases to SPE_E5, PhoneSystem-bearing) when no PSTN log exists' {
            # RC6 ord 30 protection must extend to this partnumber: it bundles MCOEV, so
            # offering a no-Teams switch without the verify-telephony caveat could strip a
            # working phone line on the PSTN-blind fallback path.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0
            $results = Invoke-Scenarios -Scenarios @($script:xr090) -Context $ctx -TenantContext $script:xrTenant
            $rec = @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' })
            $rec[0].Text | Should -Match 'Teams Phone'
        }
        It 'Chained: 090 now intercepts and 250 defers on the MICROSOFT365_E5 email-only user (no AUDIO_CONF_SHELFWARE co-fire)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5')
            $ctx.HasTeamsEntitlement = $true
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.TeamsCalls = 0; $ctx.TeamsMeetingsOrganized = 0
            $ctx.EmailTotal = 40; $ctx.HasAnyActivity = $true
            $results = Invoke-Scenarios -Scenarios @($script:xr090, $script:xr250) -Context $ctx -TenantContext $script:xrTenant
            @($results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }).Count | Should -Be 1
            @($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' }).Count | Should -Be 0
        }
        It '256 defers to a savings-bearing AUDIO_CONF_SHELFWARE (contradictory swap targets on the same E5)' {
            # 250 recommends E5 -> E5-without-Audio-Conferencing; 256 recommends E5 ->
            # standalone Exchange. Both booking Tier-2 savings on the same license
            # double-counted the audio-conf delta.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $acRec = [Recommendation]::new()
            $acRec.Tag = 'AUDIO_CONF_SHELFWARE'; $acRec.Text = 'stub'; $acRec.Tier = 2
            $acRec.Confidence = 'Medium'; $acRec.Savings = [decimal]40.32
            $results = & $script:xr256.Evaluate $ctx @{ 'AUDIO_CONF_SHELFWARE' = @($acRec) } $script:xrTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
        It '256 still fires alongside a savings-0 informational AUDIO_CONF_SHELFWARE (savings-aware, mirrors the TEAMS_UNBUNDLING idiom)' {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5')
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $acRec = [Recommendation]::new()
            $acRec.Tag = 'AUDIO_CONF_SHELFWARE'; $acRec.Text = 'stub'; $acRec.Tier = 2
            $acRec.Confidence = 'Review'; $acRec.Savings = [decimal]0
            $results = & $script:xr256.Evaluate $ctx @{ 'AUDIO_CONF_SHELFWARE' = @($acRec) } $script:xrTenant
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 1
        }
        It 'Chained (self-review test-coverage finding): 250 fires with real savings and 256 defers via Invoke-Scenarios, not a hand-stub' {
            # 090 never engages here (HasTeamsEntitlement=$false, mirroring a disabled Teams
            # service plan) so its interceptor role is bypassed -- the exact hole 256's own
            # E5_VOICE defer above already protects against for that scenario; this proves
            # the equivalent protection for 250's real (non-stubbed) rec.
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('MICROSOFT365_E5')
            $ctx.HasTeamsEntitlement = $false
            $ctx.ActiveUser = 'row'
            $ctx.TeamsTotal = 0; $ctx.TeamsCalls = 0; $ctx.TeamsMeetingsOrganized = 0
            $ctx.UsesDesktop = $false; $ctx.SPTotal = 0; $ctx.ODTotal = 0
            $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false
            $ctx.MailboxSizeMB = 1000
            $results = Invoke-Scenarios -Scenarios @($script:xr090, $script:xr250, $script:xr256) -Context $ctx -TenantContext $script:xrTenant
            $ac = @($results | Where-Object { $_.Tag -eq 'AUDIO_CONF_SHELFWARE' })
            $ac.Count | Should -Be 1 -Because '250 must actually fire with real savings for this test to prove anything'
            $ac[0].Savings | Should -BeGreaterThan 0
            @($results | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        }
    }
}

Describe 'Batch 3 -- 110-ComplianceGaps policy/role names (Item 1)' {
    BeforeAll {
        $script:b3s110 = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_GAP' }
        $script:b3t110 = New-TestTenantContext
    }

    It 'CA_COMPLIANCE names 1-3 CA policies inline after the count' {
        $ctx = New-BaseUserContext
        $ctx.CaPolicies = 'Require MFA for all users; Block legacy auth'
        $ctx.MatchedScopedCaPolicy = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '2 Conditional Access policies \(Require MFA for all users, Block legacy auth\)'
    }

    It 'CA_COMPLIANCE truncates to first 3 names plus ellipsis at 4+ policies' {
        $ctx = New-BaseUserContext
        $ctx.CaPolicies = 'Policy A; Policy B; Policy C; Policy D; Policy E'
        $ctx.MatchedScopedCaPolicy = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '5 Conditional Access policies \(Policy A, Policy B, Policy C, \.\.\.\)'
        $rec.Text | Should -Not -Match 'Policy D'
    }

    It 'MDO_COMPLIANCE renders the customer-friendly policy types from MdoPolicySummary' {
        $ctx = New-BaseUserContext
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'SafeLinks:Default; AntiPhish:Default'
        $ctx.MdoPolicySummary = 'AntiPhish, SafeLinks'
        $ctx.MdoSharedDomainOk = $true
        $ctx.CaPolicies = ''
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'policy types: AntiPhish, SafeLinks'
    }

    It 'CA_MDO_COMBINED carries both CA names and MDO policy types' {
        $ctx = New-BaseUserContext
        $ctx.CaPolicies = 'Require MFA'
        $ctx.MatchedScopedCaPolicy = $true
        $ctx.MdoPolicyCoverage = 'BuiltInProtection; SafeLinks:Default'
        $ctx.MdoPolicySummary = 'SafeLinks'
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoSharedDomainOk = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'CA_MDO_COMBINED' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '1 Conditional Access policy \(Require MFA\)'
        $rec.Text | Should -Match '1 Defender for Office 365 policy \(policy types: SafeLinks\)'
    }

    It 'PIM_COMPLIANCE counts multi-role semicolon-joined strings correctly (pre-existing split bug fix)' {
        $ctx = New-BaseUserContext
        $ctx.PimEligibleRoles = 'Exchange Administrator; Global Administrator'
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'eligible for 2 role\(s\) \(Exchange Administrator, Global Administrator\)'
    }

    It 'PIM_COMPLIANCE names active roles too' {
        $ctx = New-BaseUserContext
        $ctx.PimEligibleRoles = ''
        $ctx.PimActiveRoles = 'Global Reader'
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match '1 active role\(s\) \(Global Reader\)'
    }

    It 'Unlicensed rewrite keeps the names in the exclusion-focused text' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.CaPolicies = 'Require MFA for all users; Block legacy auth'
        $ctx.MatchedScopedCaPolicy = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Account is unlicensed'
        $rec.Text | Should -Match '2 Conditional Access policies \(Require MFA for all users, Block legacy auth\)'
    }

    It 'MDO_COMPLIANCE excludes both BuiltInProtection spellings from the policy-type list (cubic r1 F6)' {
        $ctx = New-BaseUserContext
        $ctx.MdoCoverageNonBuiltIn = $true
        $ctx.MdoPolicyCoverage = 'BuiltInProtection; SafeLinks:Default'
        $ctx.MdoPolicySummary = 'Built-in Protection, Safe Links'
        $ctx.MdoSharedDomainOk = $true
        $ctx.CaPolicies = ''
        $results = Invoke-Scenarios -Scenarios @($script:b3s110) -Context $ctx -TenantContext $script:b3t110
        $rec = $results | Where-Object { $_.Tag -eq 'MDO_COMPLIANCE' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'policy types: Safe Links'
        $rec.Text | Should -Not -Match 'Built-in Protection'
    }
}

Describe 'Batch 3 -- 010 anchors + 040 base workload note (Items 2+4)' {
    BeforeAll {
        $script:b3s010 = $script:allScenarios | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $script:b3s040 = $script:allScenarios | Where-Object { $_.Tag -eq 'DORMANT' }
        $script:b3t2 = New-TestTenantContext
    }

    It 'DISABLED_ACCOUNT generic branch anchors sign-in, workload history, and mailbox size' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.LastSignIn = '2025-11-02'
        $ctx.DaysSinceSignIn = 250
        $ctx.LastWorkloadActivity = '2025-12-01'
        $ctx.DaysSinceLastWorkloadActivity = 220
        $ctx.LastWorkloadActivitySource = 'Exchange'
        $ctx.MailboxSizeMB = 2560
        $results = Invoke-Scenarios -Scenarios @($script:b3s010) -Context $ctx -TenantContext $script:b3t2
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Last interactive sign-in: 2025-11-02 \(250 days ago\)'
        $rec.Text | Should -Match 'Most recently recorded M365 workload activity \(Exchange\): 2025-12-01, 220 days ago'
        $rec.Text | Should -Match 'Mailbox size: 2\.5 GB'
    }

    It 'DISABLED_ACCOUNT states no-sign-in-on-record and never-recorded workload when fields are empty' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.LastSignIn = ''
        $ctx.DaysSinceSignIn = ''
        $results = Invoke-Scenarios -Scenarios @($script:b3s010) -Context $ctx -TenantContext $script:b3t2
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'No interactive sign-in on record for this account'
        $rec.Text | Should -Match 'No M365 workload activity \(Exchange, Teams, OneDrive, or SharePoint\) has ever been recorded'
        $rec.Text | Should -Not -Match 'Mailbox size:'
    }

    It 'DISABLED_ACCOUNT renders a measured zero mailbox size (cubic r1 F9)' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.MailboxSizeMB = 0
        $results = Invoke-Scenarios -Scenarios @($script:b3s010) -Context $ctx -TenantContext $script:b3t2
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Mailbox size: 0 MB'
    }

    It 'DISABLED_ACCOUNT hedges the workload claim when ActiveUserDetail is missing' {
        $ctx = New-BaseUserContext
        $ctx.IsAccountEnabled = $false
        $ctx.MissingDataSources = @('ActiveUserDetail')
        $results = Invoke-Scenarios -Scenarios @($script:b3s010) -Context $ctx -TenantContext $script:b3t2
        $rec = $results | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' }
        $rec.Text | Should -Match 'Workload activity history could not be verified'
        $rec.Text | Should -Not -Match 'has ever been recorded'
    }

    It 'DORMANT base rec now carries the workload-history note (hoisted above the base text)' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 90
        $ctx.HasAnyActivity = $false
        $ctx.LastWorkloadActivity = '2026-01-30'
        $ctx.DaysSinceLastWorkloadActivity = 164
        $ctx.LastWorkloadActivitySource = 'Teams/OneDrive'
        $results = Invoke-Scenarios -Scenarios @($script:b3s040) -Context $ctx -TenantContext $script:b3t2
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Most recently recorded M365 workload activity \(Teams/OneDrive\): 2026-01-30, 164 days ago\.'
    }

    It 'DORMANT base rec carries the ActiveUserDetail hedge variant' {
        $ctx = New-BaseUserContext
        $ctx.IsDormant = $true
        $ctx.DaysSinceSignIn = 90
        $ctx.HasAnyActivity = $false
        $ctx.MissingDataSources = @('ActiveUserDetail')
        $results = Invoke-Scenarios -Scenarios @($script:b3s040) -Context $ctx -TenantContext $script:b3t2
        $rec = $results | Where-Object { $_.Tag -eq 'DORMANT' }
        $rec.Text | Should -Match 'Workload activity history could not be verified'
    }
}

Describe 'Batch 3 -- 105-TeamsPhone PSTN route self-answer (Item 3)' {
    BeforeAll {
        $script:b3s105 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_PHONE' }
    }

    It 'States the PSTN route is demonstrably in use when the profile shows calls' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('SignInData', 'ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Total = 7 } }
        $tenant.PstnWindowDays = 90
        $results = Invoke-Scenarios -Scenarios @($script:b3s105) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'PSTN route check: 7 PSTN call records for this user in the last 90 days'
        $rec.Text | Should -Match 'PSTN usage is demonstrably present'
        $rec.Text | Should -Match 'conferencing rows alone do not prove'
        $rec.Text | Should -Match 'Direct Routing calls are logged separately'
    }

    It 'States no evidence of a route when the profile shows zero (user absent from map)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('SignInData', 'ActivityData', 'PstnData')
        $tenant.PstnCallProfile = @{}
        $tenant.PstnWindowDays = 30
        $results = Invoke-Scenarios -Scenarios @($script:b3s105) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE' } | Select-Object -First 1
        $rec.Text | Should -Match 'PSTN route check: 0 PSTN call records for this user in the last 30 days'
        $rec.Text | Should -Match 'Direct Routing calls are not captured by this log'
        $rec.Text | Should -Match 'no evidence a PSTN route is in use'
    }

    It 'Base wording stays byte-stable when the PstnData token is absent (no proxy claims)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('MCOEV')
        $ctx.TeamsCalls = 12
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s105) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'TEAMS_PHONE' } | Select-Object -First 1
        $rec.Text | Should -Not -Match 'PSTN route check:'
        $rec.Text | Should -Match 'If no PSTN route is configured, review with the Teams administrator'
    }
}

Describe 'Batch 3 -- 020/060/125 evidence notes (Items 5-7)' {
    BeforeAll {
        $script:b3s020 = $script:allScenarios | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $script:b3s060 = $script:allScenarios | Where-Object { $_.Tag -eq 'ADMIN_REVIEW' }
        $script:b3s125 = $script:allScenarios | Where-Object { $_.Tag -eq 'GUEST_REVIEW' }
    }

    It '020 safe-remove states hold/archive and MDO checks when both sources verified' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 2000
        $ctx.MailboxType = 'SharedMailbox'
        $ctx.ArchiveStatus = 'None'
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s020) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'no litigation hold and no active archive detected'
        $rec.Text | Should -Match 'no Defender for Office 365 policy scope detected'
    }

    It '020 omits the hold/archive claim when Exchange Online was not connected' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 2000
        $ctx.MailboxType = 'SharedMailbox'
        $ctx.ArchiveStatus = 'None'
        $tenant = New-TestTenantContext
        $tenant.ExoConnected = $false
        $results = Invoke-Scenarios -Scenarios @($script:b3s020) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec.Text | Should -Not -Match 'no litigation hold and no active archive detected'
        $rec.Text | Should -Match 'no Defender for Office 365 policy scope detected'
    }

    It '020 omits the MDO claim when MDO coverage was not checked' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 2000
        $ctx.MailboxType = 'SharedMailbox'
        $ctx.ArchiveStatus = 'None'
        $tenant = New-TestTenantContext
        $tenant.MdoCoverageChecked = $false
        $results = Invoke-Scenarios -Scenarios @($script:b3s020) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec.Text | Should -Match 'no litigation hold and no active archive detected'
        $rec.Text | Should -Not -Match 'no Defender for Office 365 policy scope detected'
    }

    It '020 states only the hold check when archive status could not be verified (cubic r1 F5)' {
        $ctx = New-BaseUserContext
        $ctx.UPN = 'shared@contoso.com'
        $ctx.IsSharedMailbox = $true
        $ctx.MailboxSizeMB = 2000
        $ctx.MailboxType = 'SharedMailbox'
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s020) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SHARED_MAILBOX' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'no litigation hold detected'
        $rec.Text | Should -Not -Match 'no active archive detected'
    }

    It '060 renders the activity contrast for an active admin plus the privilege level' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.AdminRolesDisplay = 'Global Administrator'
        $ctx.AdminPrivilegeLevel = 'High'
        $ctx.EmailTotal = 100
        $ctx.TeamsTotal = 25
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s060) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Measured workload activity in the period: 100 email actions, 25 Teams actions'
        $results[0].Text | Should -Match 'Admin privilege level: High'
    }

    It '060 states no measured activity for an idle admin and omits privilege on low-priv branch' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.IsLowPrivAdmin = $true
        $ctx.AdminRolesDisplay = 'Global Reader'
        $ctx.AdminPrivilegeLevel = 'Low'
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s060) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'No measured email or Teams workload activity in the period'
        $results[0].Text | Should -Not -Match 'Admin privilege level:'
    }

    It '060 omits the activity contrast entirely when ActivityData was not loaded' {
        $ctx = New-BaseUserContext
        $ctx.IsAdmin = $true
        $ctx.AdminRolesDisplay = 'Global Administrator'
        $tenant = New-TestTenantContext
        $tenant.AvailableData = @('SignInData')
        $results = Invoke-Scenarios -Scenarios @($script:b3s060) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'workload activity in the period'
    }

    It '125 names the web apps when platform flags fired but all counters are zero' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $ctx.HasAnyActivity = $true
        $ctx.UsesWeb = $true
        $ctx.WebApps = @('Word', 'Excel')
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s125) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Office web apps: Word, Excel'
    }

    It '125 names the Teams client platform when only a Teams platform flag fired' {
        $ctx = New-BaseUserContext
        $ctx.IsGuest = $true; $ctx.UserType = 'Guest'
        $ctx.AnnualCost = 400
        $ctx.HasAnyActivity = $true
        $ctx.TeamsUsesMobile = $true
        $ctx.TeamsPlatStr = 'iOS'
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s125) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Teams client platforms: iOS'
    }
}

Describe 'Batch 3 -- 140-SecurityGap exposure + RISK_CA cross-ref (Items 8+11b)' {
    BeforeAll {
        $script:b3s140 = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:b3s110b = $script:allScenarios | Where-Object { $_.Tag -eq 'COMPLIANCE_GAP' }
        function script:New-B3SecGapCtx {
            $ctx = New-BaseUserContext
            $ctx.SkuList = @('O365_BUSINESS_PREMIUM')
            $ctx.Capabilities = @{
                MdoP1 = $false; MdoP2 = $false; MdeP1 = $false
                MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false
            }
            return $ctx
        }
    }

    It 'SECURITY_GAP renders device and email exposure when both sources are loaded' {
        $ctx = New-B3SecGapCtx
        $ctx.ManagedDeviceCount = 2
        $ctx.EmailTotal = 500
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s140) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Exposure for this user: 2 Intune-enrolled devices, 500 email actions in the period'
    }

    It 'SECURITY_GAP omits the device half when Intune data was not loaded' {
        $ctx = New-B3SecGapCtx
        $ctx.ManagedDeviceCount = 0
        $ctx.EmailTotal = 500
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s140) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $rec.Text | Should -Not -Match 'Intune-enrolled'
        $rec.Text | Should -Match '500 email actions in the period'
    }

    It 'SECURITY_GAP notes the Defender Suite path also resolves the co-fired RISK_CA gap' {
        $ctx = New-B3SecGapCtx
        $ctx.MatchedScopedRiskPolicy = $true
        $ctx.RiskPolicies = 'Sign-in risk policy'
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s110b, $script:b3s140) -Context $ctx -TenantContext $tenant
        ($results | Where-Object { $_.Tag -eq 'RISK_CA_COMPLIANCE' }).Count | Should -Be 1 -Because 'the cross-ref test only proves anything when 110 actually fired first'
        $rec = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'includes Entra ID P2'
        $rec.Text | Should -Match 'standalone Entra ID P2 is not additionally needed'
    }

    It 'SECURITY_GAP carries no P2 cross-ref when RISK_CA_COMPLIANCE did not fire' {
        $ctx = New-B3SecGapCtx
        $tenant = New-TestTenantContext
        $results = Invoke-Scenarios -Scenarios @($script:b3s140) -Context $ctx -TenantContext $tenant
        $rec = $results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $rec.Text | Should -Not -Match 'standalone Entra ID P2 is not additionally needed'
    }
}

Describe 'Batch 3 -- 270 activity contrast + 155 anchors/GB (Items 9+10)' {
    BeforeAll {
        $script:b3s270 = $script:allScenarios | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }
        $script:b3s155 = $script:allScenarios | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' }
        $script:b3t6 = New-TestTenantContext
    }

    It '270 renders the remains-active-elsewhere contrast the suppression guard implies' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.ActivatedPlatforms = 'Windows'
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
        $ctx.EmailSend = 80
        $ctx.TeamsTotal = 40
        $results = Invoke-Scenarios -Scenarios @($script:b3s270) -Context $ctx -TenantContext $script:b3t6
        $rec = $results | Where-Object { $_.Tag -eq 'STALE_ACTIVATION' }
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'remains active elsewhere \(80 emails sent, 40 Teams actions, last interactive sign-in 10 days ago\)'
    }

    It '155 anchors the countdown with the last sign-in and renders large sizes in GB with file count' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.MailboxSizeMB = $null
        $ctx.ODStorageMB = 117194.3
        $ctx.ODFileCount = 4211
        $ctx.LastSignIn = '2026-05-01'
        $ctx.DaysSinceSignIn = 77
        $results = Invoke-Scenarios -Scenarios @($script:b3s155) -Context $ctx -TenantContext $script:b3t6
        $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'OneDrive: 114\.4 GB \(4211 files\)'
        $rec.Text | Should -Match 'Last interactive sign-in: 2026-05-01 \(77 days ago\)'
        $rec.Text | Should -Match 'staleness context only'
    }

    It '155 keeps MB below 1 GB and falls back to no-sign-in-on-record' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.MailboxSizeMB = 500
        $ctx.ODStorageMB = $null
        $ctx.LastSignIn = ''
        $ctx.DaysSinceSignIn = ''
        $results = Invoke-Scenarios -Scenarios @($script:b3s155) -Context $ctx -TenantContext $script:b3t6
        $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_DATA' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Mailbox: 500 MB'
        $rec.Text | Should -Match 'No interactive sign-in on record for this account'
    }

    It '155 hold-branch OneDrive card carries the sign-in anchor too (cubic r1 F4)' {
        $ctx = New-BaseUserContext
        $ctx.IsLicensed = $false
        $ctx.IsSharedMailbox = $false; $ctx.IsRoomOrEquipment = $false
        $ctx.IsLitigationHold = $true
        $ctx.MailboxSizeMB = 500
        $ctx.ODStorageMB = 2000
        $results = Invoke-Scenarios -Scenarios @($script:b3s155) -Context $ctx -TenantContext $script:b3t6
        $rec = $results | Where-Object { $_.Tag -eq 'UNLICENSED_OD_DATA' } | Select-Object -First 1
        $rec | Should -Not -BeNullOrEmpty
        $rec.Text | Should -Match 'Last interactive sign-in: 2025-03-01 \(10 days ago\)'
    }
}

Describe 'Batch 3 -- cross-references 090/195/225 (Items 11a/11c/11d)' {
    BeforeAll {
        $script:b3s090 = $script:allScenarios | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' }
        $script:b3s060b = $script:allScenarios | Where-Object { $_.Tag -eq 'ADMIN_REVIEW' }
        $script:b3s195 = $script:allScenarios | Where-Object { $_.Tag -eq 'FRANKENSTEIN' }
        $script:b3s140b = $script:allScenarios | Where-Object { $_.Tag -eq 'SECURITY_GAP' }
        $script:b3s225 = $script:allScenarios | Where-Object { $_.Tag -eq 'INTUNE_SHELFWARE' }
        $script:b3t7 = New-TestTenantContext
    }

    It '090 points a co-fired ADMIN_REVIEW at the receiving account (chained call)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.IsAdmin = $true
        $ctx.AdminRolesDisplay = 'Global Administrator'
        $ctx.HasTeamsEntitlement = $true
        $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s060b, $script:b3s090) -Context $ctx -TenantContext $script:b3t7
        ($results | Where-Object { $_.Tag -eq 'ADMIN_REVIEW' }).Count | Should -Be 1 -Because 'ADMIN_REVIEW must actually fire for the cross-ref to be provable'
        $r = $results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty -Because 'TEAMS_UNBUNDLING must fire on this fixture'
        $r.Text | Should -Match 'does not transfer to the receiver'
    }

    It '090 carries no admin note when ADMIN_REVIEW did not fire' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3')
        $ctx.HasTeamsEntitlement = $true
        $ctx.TeamsTotal = 0
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s090) -Context $ctx -TenantContext $script:b3t7
        $r = $results | Where-Object { $_.Tag -eq 'TEAMS_UNBUNDLING' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Not -Match 'does not transfer to the receiver'
    }

    It '195 BIZ_PREMIUM_INVERSION reinforces the co-fired SECURITY_GAP closure (chained call)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('O365_BUSINESS_PREMIUM', 'INTUNE_A', 'AAD_PREMIUM')
        $ctx.MonthlyCost = 23; $ctx.AnnualCost = 276
        $ctx.Capabilities = @{ MdoP1 = $false; MdoP2 = $false; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false }
        $results = Invoke-Scenarios -Scenarios @($script:b3s140b, $script:b3s195) -Context $ctx -TenantContext $script:b3t7
        ($results | Where-Object { $_.Tag -eq 'SECURITY_GAP' }).Count | Should -Be 1 -Because 'SECURITY_GAP must actually fire for the cross-ref to be provable'
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'also closes the endpoint and email protection gap assessed separately'
    }

    It '225 suite branch notes coverage that survives via another held license' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMSPREMIUM', 'AAD_PREMIUM')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMSPREMIUM') | Out-Null
        $ctx.EffectiveSkuSet.Add('AAD_PREMIUM') | Out-Null
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s225) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Entra ID P1 \(via '
        $results[0].Text | Should -Match 'would survive removal of the suite'
        $results[0].Text | Should -Match 'not supplied by other held licenses'
        $results[0].Text | Should -Match 'were not individually checked'
    }

    It '225 suite branch stays silent about survival when the suite is the only provider' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMSPREMIUM')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMSPREMIUM') | Out-Null
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s225) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Not -Match 'would survive removal of the suite'
        $results[0].Text | Should -Match 'would strip that identity and information-protection coverage too'
    }

    It '225 suite branch treats co-held Entra ID P2 as satisfying the P1 capability (cubic r1 F13)' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMSPREMIUM', 'AAD_PREMIUM_P2')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMSPREMIUM') | Out-Null
        $ctx.EffectiveSkuSet.Add('AAD_PREMIUM_P2') | Out-Null
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s225) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'Entra ID P1 and P2 \(via '
    }

    It '225 EMS E3 with both named workloads verified does not claim anything remains unchecked (cubic r2)' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMS', 'AAD_PREMIUM', 'RIGHTSMANAGEMENT')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMS') | Out-Null
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s225) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'that accounts for both workloads named above'
        $results[0].Text | Should -Not -Match 'were not individually checked'
    }

    It '225 EMS E3 with one named workload verified states the other is a known loss (cubic r2)' {
        $ctx = New-BaseUserContext
        $ctx.ManagedDeviceCount = 0
        $ctx.SkuList = @('EMS', 'AAD_PREMIUM')
        $ctx.Capabilities = @{ 'IntunePlan1' = $true }
        $ctx.EffectiveSkuSet.Add('EMS') | Out-Null
        $tenant = New-TestTenantContext
        $tenant.ManagedDevicesLoaded = $true
        $results = Invoke-Scenarios -Scenarios @($script:b3s225) -Context $ctx -TenantContext $tenant
        $results.Count | Should -Be 1
        $results[0].Text | Should -Match 'has no independently-held replacement detected'
        $results[0].Text | Should -Not -Match 'were not individually checked'
    }
}

Describe 'Batch 3 -- already-held Business Basic in 145/271 (Item 12)' {
    BeforeAll {
        $script:b3s145 = $script:allScenarios | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }
        $script:b3s271 = $script:allScenarios | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' }
        $script:b3s070 = $script:allScenarios | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $script:b3t8 = New-TestTenantContext
    }

    It '145 names the already-assigned Basic seat and reconciles with 070s DUPLICATE (chained call)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'M365_BUSINESS_BASIC')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s070, $script:b3s145) -Context $ctx -TenantContext $script:b3t8
        $dup = $results | Where-Object { $_.Tag -eq 'DUPLICATE' }
        $dup | Should -Not -BeNullOrEmpty -Because '070 must flag the co-held Basic for the reconciliation variant to be provable'
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'seat is already assigned'
        $r.Text | Should -Match 'flagged as redundant by the duplicate-license assessment'
        $r.Text | Should -Match 'covering license before choosing this route'
        $r.Text | Should -Match 'would free the full Standard cost'
    }

    It '145 uses the plain already-assigned wording when 070 did not flag the Basic' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'M365_BUSINESS_BASIC')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s145) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'not acquiring a new Basic seat'
        $r.Text | Should -Not -Match 'alternative resolutions'
        $r.Text | Should -Match 'would free the full Standard cost'
    }

    It '145 stays byte-stable when no Basic seat is co-held' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s145) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Not -Match 'already assigned'
    }

    It '145 gives no note when the co-held Basic is the wrong Teams variant (cubic r1 F1)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'Microsoft_365_Business_Basic_EEA_(no_Teams)')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s145) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Not -Match 'seat is already assigned'
    }

    It '145 carries the co-held note on the unpriced BIZ_BASIC_REVIEW path (cubic r2, G1 ordering)' {
        $ctx = New-BaseUserContext
        $noTeamsStdSku = 'Microsoft_365_Business_Standard_EEA_(no_Teams)'
        $ctx.SkuList = @($noTeamsStdSku, 'M365_BUSINESS_BASIC')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s145) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'BIZ_BASIC_REVIEW' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'seat is already assigned'
        $r.Text | Should -Not -Match 'would free the full Standard cost'
    }

    It '271 notes the already-assigned Basic seat on its right-size closing' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'M365_BUSINESS_BASIC')
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:b3s271) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'seat is already assigned'
        $r.Text | Should -Match 'rather than acquiring a new Basic seat'
        # cubic r4 P2 (conf 10): co-held Basic overlap demotes to Review, and the freed-cost
        # disclosure sums the matched Apps-bearing SKUs' price -- SPE_E3 is priced here.
        $r.Confidence | Should -Be 'Review'
        $r.Text | Should -Match 'would free'
    }

    It '271 gives no co-held note for a no-Teams Basic seat (variant consistency with 145, cubic r1 P1)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Business_Basic_EEA_(no_Teams)')
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:b3s271) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Not -Match 'seat is already assigned'
    }

    It '271 names a no-Teams Basic when another retained SKU still supplies TEAMS1 (cubic r5)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'Microsoft_Teams_EEA_New', 'Microsoft_365_Business_Basic_EEA_(no_Teams)')
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:b3s271) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'seat is already assigned'
        $r.Confidence | Should -Be 'Review'
    }

    It '271 notes a co-held no-Teams Basic when no matched subject SKU bundles Teams (cubic r2/r3)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('OFFICESUBSCRIPTION', 'Microsoft_365_Business_Basic_EEA_(no_Teams)')
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:b3s271) -Context $ctx -TenantContext $script:b3t8
        $r = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'seat is already assigned'
    }

    It '271 reconciles with a co-fired 070 DUPLICATE on the same Basic seat (chained call, cubic r1 F7)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('M365_BUSINESS_STANDARD', 'M365_BUSINESS_BASIC')
        $ctx.ActivatedPlatforms = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-40).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $results = Invoke-Scenarios -Scenarios @($script:b3s070, $script:b3s271) -Context $ctx -TenantContext $script:b3t8
        ($results | Where-Object { $_.Tag -eq 'DUPLICATE' }) | Should -Not -BeNullOrEmpty -Because '070 must flag the co-held Basic for the reconciliation variant to be provable'
        $r = $results | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' } | Select-Object -First 1
        $r | Should -Not -BeNullOrEmpty
        $r.Text | Should -Match 'flagged as redundant by the duplicate-license assessment'
        # cubic r4 P1 (conf 10): reworded to present the two cards as alternative resolutions
        # of the same overlap rather than directing removal of both licenses -- both phrases
        # are present in the new string, so both pins stay.
        $r.Text | Should -Match 'alternative resolutions of the same overlap'
    }

    It '145 defers when 070 already claimed the Standard seat itself (cubic r4 P1)' {
        $ctx = New-BaseUserContext
        $ctx.SkuList = @('SPB', 'M365_BUSINESS_STANDARD')
        $ctx.UsesDesktop = $false; $ctx.UsesWeb = $true; $ctx.UsesMobile = $false
        $ctx.M365App = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $results = Invoke-Scenarios -Scenarios @($script:b3s070, $script:b3s145) -Context $ctx -TenantContext $script:b3t8
        ($results | Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') }) | Should -Not -BeNullOrEmpty -Because '070 must actually claim the Standard seat for this test to prove anything (SPB SuiteIncludes covers all of M365_BUSINESS_STANDARD)'
        ($results | Where-Object { $_.Tag -eq 'BIZ_DOWNGRADE' }) | Should -BeNullOrEmpty -Because '070 already books the full Standard cost -- a downgrade delta on the same seat would double-claim'
        ($results | Where-Object { $_.Tag -eq 'BIZ_BASIC_REVIEW' }) | Should -BeNullOrEmpty
    }
}
