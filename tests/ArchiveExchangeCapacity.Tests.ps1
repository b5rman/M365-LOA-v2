using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force

    $script:aecSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:aecScenarios = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:aec070 = $script:aecScenarios | Where-Object { $_._SourceFile -like '*070-DuplicateDetection.ps1' }
    $script:aec120 = $script:aecScenarios | Where-Object { $_._SourceFile -like '*120-ExoRightSizing.ps1' }
    $script:aec130 = $script:aecScenarios | Where-Object { $_._SourceFile -like '*130-LegacyServiceAccount.ps1' }
    $script:aec210 = $script:aecScenarios | Where-Object { $_._SourceFile -like '*210-ArchiveWaste.ps1' }
    $script:aec275 = $script:aecScenarios | Where-Object { $_._SourceFile -like '*275-StandaloneExoShelfware.ps1' }
    $script:aec278 = $script:aecScenarios | Where-Object { $_._SourceFile -like '*278-BundleOpportunity.ps1' }

    function script:New-AecTenant {
        param([string[]]$Disabled = @(), [switch]$NoDisabledMap)
        $tenant = @{
            SkuData = $script:aecSkuData
            AvailableData = @('SignInData','ActivityData','ActivationsData','M365AppUsageData','EmailAppUsageData')
            ExoConnected = $true
            ExoDataPopulated = $true
            Lookups = @{ Activations = @{} }
            ArchiveSizeLoaded = $true
            # Audit finding 37: the test tenant read every DLP policy and found none, so no Exchange DLP right is at stake.
            ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $false; SensitivityLabelsLoaded = $false; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{} }
        }
        if (-not $NoDisabledMap) { $tenant.UserDisabledPlansMap = @{ 'archive@example.com' = [string[]]$Disabled } }
        return $tenant
    }

    function script:Set-AecEffective {
        param([UserContext]$Ctx, [string[]]$Disabled = @())
        $Ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Ctx.SkuList) {
            [void]$Ctx.EffectiveSkuSet.Add($sku)
            if ($script:aecSkuData.SuiteIncludes.ContainsKey($sku)) {
                foreach ($plan in $script:aecSkuData.SuiteIncludes[$sku]) {
                    if ($Disabled -notcontains $plan) { [void]$Ctx.EffectiveSkuSet.Add($plan) }
                }
            }
        }
        return $Ctx
    }

    function script:New-AecCtx {
        param(
            [string[]]$Skus = @('EXCHANGEENTERPRISE'),
            [AllowNull()]$ArchiveSizeMB = $null,
            [decimal]$MailboxSizeMB = 1000,
            [switch]$Archive,
            [switch]$AutoExp,
            [switch]$Hold,
            [switch]$Legacy,
            [string[]]$Disabled = @()
        )
        $ctx = [UserContext]::new()
        $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $ctx.UPN = 'archive@example.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = [string[]]$Skus
        [decimal]$monthly = 0
        foreach ($sku in $ctx.SkuList) { $monthly += [decimal](Get-SkuMonthlyPrice -Sku $sku) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($ctx.SkuList -join '+')
        $ctx.Mailbox = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.Email = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = $MailboxSizeMB
        $ctx.EmailIntensity = 'Low'; $ctx.EmailTotal = 10; $ctx.EmailSend = 5; $ctx.EmailReceive = 5
        $ctx.EmailApp = if ($Legacy) {
            [PSCustomObject]@{ 'Outlook For Windows'=''; 'Outlook For Mac'=''; 'Outlook For Web'=''; 'Outlook For Mobile'=''; 'Other For Mobile'=''; 'POP3 App'='True'; 'IMAP4 App'=''; 'SMTP App'='' }
        } else { [PSCustomObject]@{ 'Outlook For Web'='True' } }
        $ctx.HasArchiveMailbox = [bool]$Archive; $ctx.ArchiveStatus = if ($Archive) { 'Active' } else { 'None' }
        $ctx.ArchiveSizeMB = $ArchiveSizeMB; $ctx.AutoExpandingArchive = [bool]$AutoExp; $ctx.IsLitigationHold = [bool]$Hold
        $ctx.ForwardingTarget = ''; $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.TeamsTotal = 0; $ctx.TeamsMeetingsOrganized = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.HasExchangeEntitlement = $true; $ctx.MissingDataSources = @()
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        return (Set-AecEffective -Ctx $ctx -Disabled $Disabled)
    }

    function script:Get-AecRec {
        param($Scenario, [UserContext]$Ctx, $Tenant = $null, $Prior = @{})
        if ($null -eq $Tenant) { $Tenant = New-AecTenant }
        return @(& $Scenario.Evaluate $Ctx $Prior $Tenant)[0]
    }
}

Describe 'Issue 274 measured archive gate -- Exchange Online Plan 2 right-sizing' {
    It 'pins the remediation contract for measured capacity and retained archive providers' {
        $actions = Get-Content -LiteralPath "$PSScriptRoot\..\remediation\RemediationActions.json" -Raw | ConvertFrom-Json
        $action = $actions.Actions.EXO_RIGHTSIZE
        @($action.Prerequisites) | Should -Contain 'Primary mailbox under 45 GB'
        @($action.Prerequisites) | Should -Contain 'Verified target archive capacity and preservation of every required archive provider'
        $action.VerificationQuestion | Should -Match 'measured archive fit the target'
        $action.Steps | Should -Match 'preserve any required Archiving add-on'
    }

    It 'books Plan 1 only for measured archive values strictly below 50 GB' {
        foreach ($case in @(
            @{ Mb = [decimal]0; Want = 40.8d; Confidence = 'Medium' },
            @{ Mb = [decimal]51199; Want = 40.8d; Confidence = 'Medium' },
            @{ Mb = [decimal]51200; Want = [decimal]0; Confidence = 'Review' },
            @{ Mb = [decimal]51201; Want = [decimal]0; Confidence = 'Review' }
        )) {
            $rec = Get-AecRec $script:aec120 (New-AecCtx -Archive -ArchiveSizeMB $case.Mb)
            $rec.Savings | Should -Be $case.Want -Because "archive $($case.Mb) MB"
            $rec.Confidence | Should -BeExactly $case.Confidence
            if ($case.Want -gt 0) {
                $rec.Metadata.FlaggedSkus | Should -Contain 'EXCHANGEENTERPRISE'
                $rec.Text | Should -Match 'measured at'
                if ($case.Mb -eq 51199) { $rec.Text | Should -Match '51199 MB' }
            } else {
                $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
                $rec.Text | Should -Match 'retain.*Plan 2'
            }
        }
    }

    It 'treats null blank malformed and negative active archive readings as Review zero' {
        foreach ($value in @($null, '', 'not-a-size', -1)) {
            $ctx = New-AecCtx -Archive
            $ctx.ArchiveSizeMB = $value
            $rec = Get-AecRec $script:aec120 $ctx
            $rec.Savings | Should -Be 0
            $rec.Confidence | Should -BeExactly 'Review'
            $rec.Text | Should -Match 'archive size.*not measured|archive size.*could not be measured'
            $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        }
    }

    It 'uses a retained valid reading even when the stage-wide archive flag is false' {
        $tenant = New-AecTenant; $tenant.ArchiveSizeLoaded = $false
        $rec = Get-AecRec $script:aec120 (New-AecCtx -Archive -ArchiveSizeMB 100) $tenant
        $rec.Savings | Should -Be (40.8d)
        $rec.Metadata.FlaggedSkus | Should -Contain 'EXCHANGEENTERPRISE'
    }

    It 'treats measured zero as archive evidence even when both historical presence flags are stale' {
        $ctx = New-AecCtx -ArchiveSizeMB 0
        $ctx.HasArchiveMailbox | Should -BeFalse; $ctx.ArchiveStatus | Should -BeExactly 'None'
        $rec = Get-AecRec $script:aec120 $ctx
        $rec.Savings | Should -Be (40.8d)
        $rec.Text | Should -Match 'archive mailbox active and measured at 0 MB'

        $legacy = New-AecCtx -ArchiveSizeMB 0 -Legacy
        $legacyRec = Get-AecRec $script:aec130 $legacy
        $legacyRec.Text | Should -Match 'active archive is measured at 0 MB'
        $legacyRec.Text | Should -Not -Match 'Exchange Kiosk'
    }

    It 'keeps the 45 GB primary boundary and existing hold and auto-expansion hard exits' {
        (Get-AecRec $script:aec120 (New-AecCtx -Archive -ArchiveSizeMB 0 -MailboxSizeMB 46079)).Savings | Should -Be (40.8d)
        (Get-AecRec $script:aec120 (New-AecCtx -Archive -ArchiveSizeMB 0 -MailboxSizeMB 46080)) | Should -BeNullOrEmpty
        (Get-AecRec $script:aec120 (New-AecCtx -Archive -ArchiveSizeMB 0 -Hold)) | Should -BeNullOrEmpty
        (Get-AecRec $script:aec120 (New-AecCtx -Archive -ArchiveSizeMB 0 -AutoExp)) | Should -BeNullOrEmpty
    }

    It 'keeps missing source and target prices distinct across measured-fit and unknown-capacity paths' {
        $prices = $script:aecSkuData.MonthlyPrices
        $saved = @{ EXCHANGEENTERPRISE = $prices['EXCHANGEENTERPRISE']; EXCHANGESTANDARD = $prices['EXCHANGESTANDARD'] }
        $fitCtx = New-AecCtx -Archive -ArchiveSizeMB 100
        $unknownCtx = New-AecCtx -Archive
        try {
            foreach ($case in @(
                @{ Source=$true; Target=$true; WantFit=40.8d; Missing='' },
                @{ Source=$false; Target=$true; WantFit=[decimal]0; Missing='held Plan 2 price' },
                @{ Source=$true; Target=$false; WantFit=[decimal]0; Missing='Plan 1 target price' },
                @{ Source=$false; Target=$false; WantFit=[decimal]0; Missing='Prices for the held Plan 2 and the Plan 1 target' }
            )) {
                if ($case.Source) { $prices['EXCHANGEENTERPRISE'] = $saved.EXCHANGEENTERPRISE } else { [void]$prices.Remove('EXCHANGEENTERPRISE') }
                if ($case.Target) { $prices['EXCHANGESTANDARD'] = $saved.EXCHANGESTANDARD } else { [void]$prices.Remove('EXCHANGESTANDARD') }
                $fit = Get-AecRec $script:aec120 $fitCtx (New-AecTenant)
                $fit.Savings | Should -Be $case.WantFit
                if ($case.Missing) { $fit.Text | Should -Match $case.Missing; $fit.Text | Should -Not -Match 'Plan (1|2).*0[.,]00/mo' }
                $unknown = Get-AecRec $script:aec120 $unknownCtx (New-AecTenant)
                $unknown.Savings | Should -Be 0
                $unknown.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            }
        } finally {
            $prices['EXCHANGEENTERPRISE'] = $saved.EXCHANGEENTERPRISE
            $prices['EXCHANGESTANDARD'] = $saved.EXCHANGESTANDARD
        }
    }

    It 'treats authored zero as known without letting zero price bypass archive fit' {
        $prices = $script:aecSkuData.MonthlyPrices
        $saved = @{ EXCHANGEENTERPRISE = $prices['EXCHANGEENTERPRISE']; EXCHANGESTANDARD = $prices['EXCHANGESTANDARD'] }
        $fitCtx = New-AecCtx -Archive -ArchiveSizeMB 100
        $unknownCtx = New-AecCtx -Archive
        try {
            $prices['EXCHANGEENTERPRISE'] = $saved.EXCHANGEENTERPRISE; $prices['EXCHANGESTANDARD'] = [decimal]0
            (Get-AecRec $script:aec120 $fitCtx (New-AecTenant)).Savings | Should -Be (82.8d)
            (Get-AecRec $script:aec120 $unknownCtx (New-AecTenant)).Savings | Should -Be 0

            $prices['EXCHANGEENTERPRISE'] = [decimal]0; $prices['EXCHANGESTANDARD'] = [decimal]0
            (Get-AecRec $script:aec120 $fitCtx (New-AecTenant)) | Should -BeNullOrEmpty
            $prices['EXCHANGESTANDARD'] = [decimal]3.50
            (Get-AecRec $script:aec120 $fitCtx (New-AecTenant)) | Should -BeNullOrEmpty
        } finally {
            $prices['EXCHANGEENTERPRISE'] = $saved.EXCHANGEENTERPRISE
            $prices['EXCHANGESTANDARD'] = $saved.EXCHANGESTANDARD
        }
    }
}

Describe 'Issue 274 retained modern EOA proof and real 070 provenance' {
    It 'does not retain a normally priced EOA that real duplicate detection positively claims' {
        foreach ($case in @(
            @{ Mb=[decimal]100; Want120=40.8d },
            @{ Mb=$null; Want120=[decimal]0 },
            @{ Mb=[decimal]60000; Want120=[decimal]0 }
        )) {
            $ctx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB $case.Mb
            $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120,$script:aec210) -Context $ctx -TenantContext (New-AecTenant))
            $dup = @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Metadata.FlaggedSkus -contains 'EXCHANGEARCHIVE_ADDON' })
            $dup.Count | Should -BeGreaterThan 0
            $dup[0].Savings | Should -Be (31.2d)
            $rightsize = @($results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' })[0]
            $rightsize.Savings | Should -Be $case.Want120
            if ($case.Want120 -eq 0) { $rightsize.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse }
            @($results | Where-Object Tag -eq 'REDUNDANT_ARCHIVE').Count | Should -Be 0 -Because '210 defers to the exact positive 070 EOA claim'
        }
    }

    It 'retains an enabled authored-zero EOA that real duplicate detection does not claim' {
        $prices = $script:aecSkuData.MonthlyPrices
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $ctx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB 60000
            $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120) -Context $ctx -TenantContext (New-AecTenant))
            @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') -and $_.Metadata.FlaggedSkus -contains 'EXCHANGEARCHIVE_ADDON' }).Count | Should -Be 0
            $rightsize = @($results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' })[0]
            $rightsize.Savings | Should -Be (40.8d)
            $rightsize.Text | Should -Match 'Exchange Online Archiving add-on retained'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
        $prices['EXCHANGEARCHIVE_ADDON'] | Should -Be $saved
    }

    It 'withdraws retained EOA proof when its archive plan is disabled or disabled-map provenance is absent' {
        $disabledCtx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB 60000 -Disabled @('EXCHANGE_ARCHIVE')
        (Get-AecRec $script:aec120 $disabledCtx (New-AecTenant -Disabled @('EXCHANGE_ARCHIVE'))).Savings | Should -Be 0
        $unknownCtx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB 60000
        (Get-AecRec $script:aec120 $unknownCtx (New-AecTenant -NoDisabledMap)).Savings | Should -Be 0
    }

    It 'does not claim a retention-licensing gap when the surviving EOA supplies that right' {
        $prices = $script:aecSkuData.MonthlyPrices
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $ctx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive
            $tenant = New-AecTenant
            $tenant.ComplianceData = @{
                Loaded = $true; RetentionPoliciesLoaded = $true; DlpPoliciesLoaded = $true; DlpPolicies = @()
                RetentionPolicies = @([PSCustomObject]@{ Name='Keep mail'; Mode='Enforce'; Enabled=$true; Workload='Exchange' })
            }
            $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120) -Context $ctx -TenantContext $tenant)
            $rightsize = @($results | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]
            $rightsize.Savings | Should -Be (40.8d)
            $rightsize.Text | Should -Not -Match "Plan 1 is not on Microsoft's license list"
            $rightsize.Text | Should -Match 'Archiving add-on retained.*preserves expanded archive rights'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }
}

Describe 'Issue 274 measured archive gate -- legacy service target' {
    It 'uses Plan 1 below 50 GB, Plan 2 at and above, and retains the source stack when unknown' {
        foreach ($case in @(
            @{ Mb = [decimal]0; Want = 40.8d; Target = 'Exchange Plan 1'; Confidence = 'Medium' },
            @{ Mb = [decimal]51199; Want = 40.8d; Target = 'Exchange Plan 1'; Confidence = 'Medium' },
            @{ Mb = [decimal]51200; Want = [decimal]0; Target = 'Exchange Plan 2'; Confidence = 'Review' },
            @{ Mb = [decimal]51201; Want = [decimal]0; Target = 'Exchange Plan 2'; Confidence = 'Review' }
        )) {
            $rec = Get-AecRec $script:aec130 (New-AecCtx -Archive -ArchiveSizeMB $case.Mb -Legacy)
            $rec.Savings | Should -Be $case.Want -Because "archive $($case.Mb) MB"
            $rec.Confidence | Should -BeExactly $case.Confidence
            $rec.Text | Should -Match $case.Target
            if ($case.Mb -eq 51199) { $rec.Text | Should -Match '51199 MB' }
        }
        foreach ($badReading in @($null, '', 'not-a-size', -1)) {
            $ctx = New-AecCtx -Archive -Legacy; $ctx.ArchiveSizeMB = $badReading
            $unknown = Get-AecRec $script:aec130 $ctx
            $unknown.Savings | Should -Be 0 -Because "archive reading '$badReading' is not usable evidence"
            $unknown.Confidence | Should -BeExactly 'Review'
            $unknown.Text | Should -Match 'retain the current licensing stack'
        }
    }

    It 'defensively keeps a synthetic determined no-cloud archive state out of the Plan 2 blocker path' {
        # This context deliberately bypasses Build-UserContext: 130 requires EmailTotal > 0,
        # which currently classifies a production context as Cloud before recipient location.
        # It is a branch-consistency contract, not a production reachability claim.
        $ctx = New-AecCtx -Archive -ArchiveSizeMB 51200 -Legacy
        $ctx.MailboxLocation = 'OnPremises'; $ctx.HasCrossPremisesArchive = $false
        (Test-HoldQuestionAnswered -Ctx $ctx) | Should -BeTrue

        $rec = Get-AecRec $script:aec130 $ctx
        $rec.Text | Should -Match 'Exchange Plan 1'
        $rec.Text | Should -Not -Match 'Exchange Plan 1 is not a fit here because ;'
        $rec.Savings | Should -Be (40.8d)
        $rec.Confidence | Should -BeExactly 'Medium'
    }
    It 'preserves the separate 45 GB primary, hold, and auto-expansion Plan 2 routes' {
        foreach ($ctx in @(
            (New-AecCtx -Archive -ArchiveSizeMB 0 -MailboxSizeMB 46080 -Legacy),
            (New-AecCtx -Archive -ArchiveSizeMB 0 -Hold -Legacy),
            (New-AecCtx -Archive -ArchiveSizeMB 0 -AutoExp -Legacy)
        )) {
            $rec = Get-AecRec $script:aec130 $ctx
            $rec.Text | Should -Match 'Exchange Plan 2'
            $rec.Confidence | Should -BeExactly 'Review'
        }
        (Get-AecRec $script:aec130 (New-AecCtx -Archive -ArchiveSizeMB 0 -MailboxSizeMB 46079 -Legacy)).Text | Should -Match 'Exchange Plan 1'
    }

    It 'keeps Plan 1 and Plan 2 target-price absence distinct and accepts authored zero as known' {
        $prices = $script:aecSkuData.MonthlyPrices
        $saved = @{ EXCHANGEENTERPRISE = $prices['EXCHANGEENTERPRISE']; EXCHANGESTANDARD = $prices['EXCHANGESTANDARD'] }
        $fitCtx = New-AecCtx -Archive -ArchiveSizeMB 100 -Legacy
        $largeCtx = New-AecCtx -Archive -ArchiveSizeMB 51200 -Legacy
        try {
            [void]$prices.Remove('EXCHANGESTANDARD')
            $missingP1 = Get-AecRec $script:aec130 $fitCtx (New-AecTenant)
            $missingP1.Savings | Should -Be 0; $missingP1.Text | Should -Match 'Plan 1.*price is not in the current price list'
            $missingP1.Text | Should -Not -Match 'Plan 1.*0[.,]00/mo'

            $prices['EXCHANGESTANDARD'] = [decimal]0
            (Get-AecRec $script:aec130 $fitCtx (New-AecTenant)).Savings | Should -Be (82.8d)

            [void]$prices.Remove('EXCHANGEENTERPRISE')
            $missingP2 = Get-AecRec $script:aec130 $largeCtx (New-AecTenant)
            $missingP2.Savings | Should -Be 0; $missingP2.Text | Should -Match "Plan 2's price is not in the current price list"
            $missingP2.Text | Should -Not -Match 'Plan 2.*0[.,]00/mo'

            $prices['EXCHANGEENTERPRISE'] = [decimal]0
            (Get-AecRec $script:aec130 $largeCtx (New-AecTenant)).Savings | Should -Be (82.8d)
        } finally {
            $prices['EXCHANGEENTERPRISE'] = $saved.EXCHANGEENTERPRISE
            $prices['EXCHANGESTANDARD'] = $saved.EXCHANGESTANDARD
        }
    }
}

Describe 'Issue 274 real downstream ownership controls' {
    It 'does not let 210 reclaim a legacy archive add-on already removed by a positive Plan 2 whole-stack legacy target' {
        foreach ($case in @(
            @{ Mb=[decimal]100; Want120=40.8d; Want130=31.2d; Want210=[decimal]0; WantSum=[decimal]72.00 },
            @{ Mb=[decimal]51200; Want120=[decimal]0; Want130=31.2d; Want210=[decimal]0; WantSum=31.2d },
            @{ Mb=[decimal]51201; Want120=[decimal]0; Want130=31.2d; Want210=[decimal]0; WantSum=31.2d },
            @{ Mb=$null; Want120=[decimal]0; Want130=[decimal]0; Want210=31.2d; WantSum=31.2d }
        )) {
            $ctx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -Archive -ArchiveSizeMB $case.Mb -Legacy
            $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120,$script:aec130,$script:aec210) -Context $ctx -TenantContext (New-AecTenant))
            @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') }).Count | Should -Be 0 -Because 'legacy EXCHANGEARCHIVE is not a modern 070 overlap'
            $r120 = @($results | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]
            $r130 = @($results | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
            $r210 = @($results | Where-Object Tag -eq 'REDUNDANT_ARCHIVE')[0]
            $r120.Savings | Should -Be $case.Want120 -Because "120 at archive $($case.Mb)"
            $r130.Savings | Should -Be $case.Want130 -Because "130 at archive $($case.Mb)"
            $r210.Savings | Should -Be $case.Want210 -Because "210 must not rebook a component already removed by 130 at archive $($case.Mb)"
            if ($case.Want210 -gt 0) {
                @($r210.Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE') -Because 'a positive 210 recommendation owns the exact legacy archive add-on'
            } else {
                $r210.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'comparison-only 210 cards do not claim a removal'
            }
            if ($case.Want130 -gt 0 -and $case.Mb -ge 51200) {
                @($r130.Metadata.WholeStackRemovedSkus) | Should -Contain 'EXCHANGEARCHIVE'
                @($r130.Metadata.ExchangeTargetSkus) | Should -Contain 'EXCHANGEENTERPRISE'
                $r210.Confidence | Should -BeExactly 'Review'
                $r210.Text | Should -Match 'whole-stack legacy-service assessment'
            }
            ($r120.Savings + $r130.Savings + $r210.Savings) | Should -Be $case.WantSum
        }
    }

    It 'lets 275 claim Plan 2 only when the new archive gate leaves 120 at zero' {
        $fit = New-AecCtx -Archive -ArchiveSizeMB 100
        $fit.EmailTotal = 0; $fit.EmailSend = 0; $fit.EmailReceive = 0
        $fitResults = @(Invoke-Scenarios -Scenarios @($script:aec120,$script:aec275) -Context $fit -TenantContext (New-AecTenant))
        @($fitResults | Where-Object Tag -eq 'EXO_RIGHTSIZE').Count | Should -Be 1
        @($fitResults | Where-Object Tag -eq 'EXO_SHELFWARE').Count | Should -Be 0

        $unknown = New-AecCtx -Archive
        $unknown.EmailTotal = 0; $unknown.EmailSend = 0; $unknown.EmailReceive = 0
        $unknownResults = @(Invoke-Scenarios -Scenarios @($script:aec120,$script:aec275) -Context $unknown -TenantContext (New-AecTenant))
        $r120 = @($unknownResults | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]
        $r275 = @($unknownResults | Where-Object Tag -eq 'EXO_SHELFWARE')[0]
        $r120.Savings | Should -Be 0; $r120.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r275.Savings | Should -Be 0 -Because '275 reaches its own active-archive retention guard after the zero 120 observation'
        $r275.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r275.Text | Should -Match 'archive.*requires continued licensed archive coverage'

        $prices = $script:aecSkuData.MonthlyPrices
        $savedPlan1 = $prices['EXCHANGESTANDARD']
        try {
            [void]$prices.Remove('EXCHANGESTANDARD')
            $noArchive = New-AecCtx
            $noArchive.EmailTotal = 0; $noArchive.EmailSend = 0; $noArchive.EmailReceive = 0
            $released = @(Invoke-Scenarios -Scenarios @($script:aec120,$script:aec275) -Context $noArchive -TenantContext (New-AecTenant))
            (@($released | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]).Savings | Should -Be 0
            $positive275 = @($released | Where-Object Tag -eq 'EXO_SHELFWARE')[0]
            $positive275.Savings | Should -Be (82.8d)
            $positive275.Metadata.FlaggedSkus | Should -Contain 'EXCHANGEENTERPRISE'
        } finally { $prices['EXCHANGESTANDARD'] = $savedPlan1 }
    }

    It 'keeps the legacy EOA 120-to-210 positive and zero ownership forks observable' {
        $fit = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -Archive -ArchiveSizeMB 100
        $fitResults = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120,$script:aec210) -Context $fit -TenantContext (New-AecTenant))
        @($fitResults | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') }).Count | Should -Be 0
        (@($fitResults | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]).Savings | Should -Be (40.8d)
        $fit210 = @($fitResults | Where-Object Tag -eq 'REDUNDANT_ARCHIVE')[0]
        $fit210.Savings | Should -Be 0; $fit210.Confidence | Should -BeExactly 'Review'

        $unknown = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -Archive
        $unknownResults = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120,$script:aec210) -Context $unknown -TenantContext (New-AecTenant))
        (@($unknownResults | Where-Object Tag -eq 'EXO_RIGHTSIZE')[0]).Savings | Should -Be 0
        $unknown210 = @($unknownResults | Where-Object Tag -eq 'REDUNDANT_ARCHIVE')[0]
        $unknown210.Savings | Should -Be (31.2d); $unknown210.Confidence | Should -BeExactly 'High'
    }

    It 'demotes missing and authored-zero archive prices on both absence and Plan 2 routes' {
        $prices = $script:aecSkuData.MonthlyPrices
        $hadPrice = $prices.ContainsKey('EXCHANGEARCHIVE_ADDON')
        $savedPrice = if ($hadPrice) { $prices['EXCHANGEARCHIVE_ADDON'] } else { $null }
        try {
            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')

            $absence = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
            $absence.ArchiveSizeMB = $null; $absence.MailboxHasArchive = 'False'
            $absence.ArchiveStatus = 'None'; $absence.HasArchiveMailbox = $false
            $absence.HasCrossPremisesArchive = $false; $absence.MissingDataSources = @()
            $absenceRec = Get-AecRec $script:aec210 $absence (New-AecTenant)
            $absenceRec.Savings | Should -Be 0
            $absenceRec.Confidence | Should -BeExactly 'Review'
            $absenceRec.Text | Should -Match 'price is not in the current price list'
            $absenceRec.Text | Should -Not -Match 'Annual savings:.*0[.,]00'

            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $zeroAbsenceRec = Get-AecRec $script:aec210 $absence (New-AecTenant)
            $zeroAbsenceRec.Savings | Should -Be 0
            $zeroAbsenceRec.Confidence | Should -BeExactly 'Review'
            $zeroAbsenceRec.Text | Should -Match 'known zero price'

            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $plan2 = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB 100
            $missingPlan2Rec = Get-AecRec $script:aec210 $plan2 (New-AecTenant)
            $missingPlan2Rec.Savings | Should -Be 0
            $missingPlan2Rec.Confidence | Should -BeExactly 'Review'
            $missingPlan2Rec.Text | Should -Match 'price not in the current price list'

            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $zeroPlan2Rec = Get-AecRec $script:aec210 $plan2 (New-AecTenant)
            $zeroPlan2Rec.Savings | Should -Be 0
            $zeroPlan2Rec.Confidence | Should -BeExactly 'Review'
            $zeroPlan2Rec.Text | Should -Match 'known zero price'
        } finally {
            if ($hadPrice) { $prices['EXCHANGEARCHIVE_ADDON'] = $savedPrice } else { [void]$prices.Remove('EXCHANGEARCHIVE_ADDON') }
        }
    }

    It 'allows the valid same-tier 278 consolidation after an unknown-archive 130 review and preserves the co-held EOA' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','O365_BUSINESS','EXCHANGEARCHIVE_ADDON') -Archive -Legacy
        # IMAP avoids 205's POP-only Kiosk path and mirrors the real chain reviewed for this scope.
        $ctx.EmailApp.'POP3 App' = ''; $ctx.EmailApp.'IMAP4 App' = 'True'
        $tenant = New-AecTenant
        $tenant.TenantFamily = 'Business'; $tenant.BusinessFamilyConsumed = 0; $tenant.BusinessFamilyProvisioned = 0
        $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec130,$script:aec278) -Context $ctx -TenantContext $tenant)
        @($results | Where-Object { $_.Tag -in @('DUPLICATE','DUPLICATE_REVIEW') }).Count | Should -Be 0
        $legacy = @($results | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
        $bundle = @($results | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY')[0]
        $legacy.Savings | Should -Be 0; $legacy.Text | Should -Match 'retain the current licensing stack'
        $bundle.Savings | Should -Be (27.72d)
        $bundle.Text | Should -Match 'Exchange Plan 1.*M365 Business Standard'
        $bundle.Metadata.FlaggedSkus | Should -Not -Contain 'EXCHANGEARCHIVE_ADDON'

        $ctx.ArchiveSizeMB = [decimal]51200
        $blocked = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec130,$script:aec278) -Context $ctx -TenantContext $tenant)
        (@($blocked | Where-Object Tag -eq 'LEGACY_SERVICE')[0]).Savings | Should -BeGreaterThan 0
        @($blocked | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY').Count | Should -Be 0
    }
}

Describe 'Issue 274 real 120 to 130 target equivalence' {
    It 'keeps the ordinary measured-native residual but zeroes divergent unknown and expanded-target comparisons' {
        $prices = $script:aecSkuData.MonthlyPrices
        $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            # ONE CARD, ONE REASON, BUT NEVER ONE CARD, NO DISCLOSURE (owner ruling, 2026-09-21).
            # Every case here books 0 or a residual for exactly one stated cause: Absent pins the
            # sentence that would make it two, and Disclosure pins which form of the divergence
            # note the card carries -- the LONG one (fact plus the cause) where the card still has
            # a figure of its own, the SHORT one (fact only) where it does not, and neither where
            # the prior does not diverge. Pinning the long form's own opening matters as much as
            # the absence pins: without it the reason could be moved into the arm's sentence and
            # deleted from the tail with every other assertion still green.
            $aecLong = 'A separate Exchange right-sizing assessment preserves the enabled Exchange Online Archiving add-on beside Plan 1'
            $aecShort = 'A separate assessment on this account already proposes Exchange Plan 1 while keeping the Exchange Online Archiving add-on'
            foreach ($case in @(
                @{ Mb = [decimal]100; Want130 = 76.92d; Basis = 'MeasuredNative'; Phrase = 'other licensing'; Absent = ''; Disclosure = 'none' },
                @{ Mb = [decimal]51200; Want130 = [decimal]0; Basis = 'RetainedEoa'; Phrase = 'does not establish the same retained archive coverage'
                   Absent = 'no savings are booked because this target differs'; Disclosure = 'long' },
                @{ Mb = $null; Want130 = [decimal]0; Basis = 'RetainedEoa'; Phrase = 'archive size was not measured, so native Plan 1 capacity is not established'
                   Absent = 'does not establish the same retained archive coverage'; Disclosure = 'short' }
            )) {
                $ctx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON','AAD_PREMIUM') -Archive -ArchiveSizeMB $case.Mb -Legacy
                $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec120,$script:aec130) -Context $ctx -TenantContext (New-AecTenant))
                $r120 = @($results | Where-Object { $_.Tag -eq 'EXO_RIGHTSIZE' })
                $r130 = @($results | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' })
                $r120.Count | Should -Be 1; $r120[0].Savings | Should -Be (40.8d)
                $r120[0].Metadata['ArchiveCapacityBasis'] | Should -BeExactly $case.Basis -Because 'vacuity guard: only a RetainedEoa prior puts a tail sentence at stake'
                $r130.Count | Should -Be 1; $r130[0].Savings | Should -Be $case.Want130
                $r130[0].Text | Should -Match $case.Phrase
                if ($case.Absent) {
                    $r130[0].Text | Should -Not -Match $case.Absent -Because 'one card states one reason for one figure'
                }
                switch ($case.Disclosure) {
                    'long'  { $r130[0].Text | Should -BeLike "*$aecLong*"; $r130[0].Text | Should -Not -BeLike "*$aecShort*" }
                    'short' { $r130[0].Text | Should -BeLike "*$aecShort*"; $r130[0].Text | Should -Not -BeLike "*$aecLong*" }
                    default { $r130[0].Text | Should -Not -BeLike "*$aecLong*"; $r130[0].Text | Should -Not -BeLike "*$aecShort*" }
                }
                if ($case.Want130 -eq 0) {
                    $r130[0].Text | Should -Not -Match 'Potential savings:' -Because 'zero target-divergence cards must not use booking voice'
                    $r130[0].Text | Should -Match 'shown for comparison only|conditional comparison'
                }
            }
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }

    It 'renders the Plan 1 arm comparison-only when a diverging right-sizing claim zeroes it' {
        # The BF-065 divergence tail zeroes the card AFTER $rec.Text is built, so the Plan-1
        # arm's own $savingsNote has to read $lsaArchiveTargetDiverges: without that fork the
        # card states "Potential savings: EUR 72,00/yr" above a booked 0, which is the
        # zero-and-demote rule's booking-voice defect.
        #
        # The prior is built here rather than run through 120 on purpose. 120 classifies a
        # measured sub-50-GB archive as MeasuredNative and reports RetainedEoa only for an
        # unmeasured or 50-GB-and-over one, and both of those send 130 down its unknown or
        # blocked arm instead -- so no seat reaches this arm with a diverging claim today.
        # That is an ordering in ANOTHER file, which this guard must not depend on.
        $prior = [Recommendation]::new()
        $prior.Tag = 'EXO_RIGHTSIZE'; $prior.Savings = 40.8d; $prior.Confidence = 'Medium'; $prior.Tier = 2
        $prior.Text = 'right-sizing prior'
        $prior.Metadata['ArchiveCapacityBasis'] = 'RetainedEoa'
        $prior.Metadata['ExchangeTargetSkus'] = [string[]]@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        # 120 stamps the Plan 2 it replaces (120:301); the prior carries it so the claim read
        # here is the one a real RetainedEoa rec would present.
        $prior.Metadata['FlaggedSkus'] = [string[]]@('EXCHANGEENTERPRISE')
        $ctx = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]100) -Legacy

        # Non-vacuity: the same seat with no prior takes the SAME Plan-1 arm and does state
        # the figure in the booking voice, so the assertions below are about the fork rather
        # than about a card that never had a figure to state.
        $control = Get-AecRec $script:aec130 $ctx (New-AecTenant)
        $control.Savings | Should -Be ([decimal]72.00)
        $control.Text | Should -Match 'Exchange Plan 1 \(.*/mo\) may be a better fit\. Potential savings:'

        $diverging = Get-AecRec $script:aec130 $ctx (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($prior) }
        $diverging.Savings | Should -Be 0
        $diverging.Confidence | Should -BeExactly 'Review'
        $diverging.Text | Should -Match 'Exchange Plan 1 \(.*/mo\) may be a better fit\.'
        $diverging.Text | Should -Not -Match 'is not a fit here' -Because 'this pins the Plan 1 arm, not the blocked Plan 2 arm'
        $diverging.Text | Should -Not -Match 'Potential savings:' -Because 'a card that books 0 never speaks in the booking voice'
        $diverging.Text | Should -Match '72[.,]00/yr whole-stack difference is shown for comparison only and is not booked here'
        $diverging.Text | Should -Match 'does not establish the same retained archive coverage'

        # The arm must read the DIVERGENCE flag and not the claim flag. Both are true together
        # on every seat above ($lsaArchiveTargetDiverges is only ever set inside the claimed
        # branch), so nothing above notices the swap: keyed on $lsaExoRightsizeClaimed instead,
        # the whole suite still passes while THIS seat -- a prior claiming the same move, which
        # nets to a positive residual and is reachable today -- says "is not booked here" over a
        # booked 31.20 (measured: mutant passes 37/37 without this control).
        $sameMovePrior = [Recommendation]::new()
        $sameMovePrior.Tag = 'EXO_RIGHTSIZE'; $sameMovePrior.Savings = 40.8d; $sameMovePrior.Confidence = 'Medium'; $sameMovePrior.Tier = 2
        $sameMovePrior.Text = 'right-sizing prior'
        $sameMovePrior.Metadata['ArchiveCapacityBasis'] = 'MeasuredNative'
        $sameMovePrior.Metadata['ExchangeTargetSkus'] = [string[]]@('EXCHANGESTANDARD')
        $sameMovePrior.Metadata['FlaggedSkus'] = [string[]]@('EXCHANGEENTERPRISE')
        $residual = Get-AecRec $script:aec130 $ctx (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($sameMovePrior) }
        $residual.Savings | Should -Be (31.2d)
        $residual.Text | Should -Match 'Potential savings: .*31[.,]20/yr'
        $residual.Text | Should -Not -Match 'shown for comparison only' -Because 'a claim that does not diverge still books its residual and keeps the booking voice'

        # A contradiction on the same seat keeps its own cause and its own wording: it zeroes
        # first and the divergence stays quiet, matching the tail's own order.
        $both = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]100) -Legacy
        $both.TeamsTotal = 12
        $contradicting = Get-AecRec $script:aec130 $both (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($prior) }
        $contradicting.Savings | Should -Be 0
        $contradicting.Text | Should -Not -Match 'Potential savings:'
        $contradicting.Text | Should -Match 'would otherwise save about'
        $contradicting.Text | Should -Not -Match 'whole-stack difference is shown for comparison only'
        # The tail stands down on this card too, and nothing pinned that: dropping its
        # `-not $lsaActivityContradicts` term is invisible to 4,491 tests and leaves the card
        # asserting TWO causes for one zero -- the true contradiction and a false divergence.
        $contradicting.Text | Should -Not -Match 'does not establish the same retained archive coverage' -Because 'a contradicted card states one cause for its zero, not a second false one'
    }

    It 'discloses the diverging target on a card an unrelated prior claim netted to zero' {
        # THE FOURTH ZERO-QUOTE ARM, and the one that nearly shipped undisclosed (review round 1,
        # both local passes). $lsaQuoted130 reads 0 on the three Plan-1 hedge arms -- and ALSO
        # here, on the confident arm, when an unrelated prior claim covers the whole difference.
        # This card's zero has a cause of its own (the claim note), so the tail's cause sentence
        # must stay down, but the divergence is the only reason its Confidence is demoted, so the
        # short factual form has to be there. Nothing else in the suite builds this seat: without
        # it, moving $rec.Confidence = 'Review' inside the gate is invisible.
        #
        # Plan 1 + Entra P1 rather than Plan 2: the gross must be exactly what the unrelated claim
        # covers ((3.50 + 6.41 - 3.50) * 12 = 76.92 = the Entra P1 annual), which is what drives
        # $lsaSavings to 0 before the capture. The EXO_RIGHTSIZE prior is injected, as the Plan-1
        # arm's own diverging fork requires -- 120 cannot stamp RetainedEoa beside a measured
        # sub-50-GB archive, which is the file's documented "not reachable today" note.
        #
        # THE SEAT HOLDS THE ADD-ON, at an authored zero price (review round 2, second-model
        # pass). 130 reads the divergence off the PRIOR and never checks the seat holds
        # EXCHANGEARCHIVE_ADDON, so the first draft of this fixture pinned "would remove that
        # add-on" on a seat that did not have one -- true of no real seat, because 120 cannot
        # stamp RetainedEoa without a surviving add-on. The zero price keeps the arithmetic
        # above exactly as written AND is what lets the add-on survive 070 in the real chain.
        $prices = $script:aecSkuData.MonthlyPrices
        $savedEoa = $prices['EXCHANGEARCHIVE_ADDON']
        try {
        $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
        $div = [Recommendation]::new()
        $div.Tag = 'EXO_RIGHTSIZE'; $div.Savings = 40.8d; $div.Confidence = 'Medium'; $div.Tier = 2
        $div.Text = 'right-sizing prior'
        $div.Metadata['ArchiveCapacityBasis'] = 'RetainedEoa'
        $div.Metadata['ExchangeTargetSkus'] = [string[]]@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $div.Metadata['FlaggedSkus'] = [string[]]@('EXCHANGESTANDARD')
        $claim = [Recommendation]::new()
        $claim.Tag = 'DUPLICATE'; $claim.Savings = 76.92d; $claim.Confidence = 'High'; $claim.Tier = 2
        $claim.Text = 'unrelated claim'
        $claim.Metadata['FlaggedSkus'] = [string[]]@('AAD_PREMIUM')

        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON','AAD_PREMIUM') -Legacy
        # NO `$ctx.SkuList | Should -Contain 'EXCHANGEARCHIVE_ADDON'` HERE (review round 3):
        # New-AecCtx assigns SkuList straight from -Skus, so that assertion re-checks the literal
        # on the line above and cannot fail. The seat's realism is a property of how the fixture
        # is built, and the assertion below is the one that can actually break -- it fails the
        # moment the authored-zero price stops holding and the add-on moves the gross.
        ([decimal]$ctx.AnnualCost) | Should -Be (118.92d) -Because 'the authored-zero add-on must not move the gross this case depends on (42.00 Plan 1 + 76.92 Entra P1)'
        # Non-vacuity, both halves: with the diverging prior ALONE the card keeps a figure and
        # takes the LONG form, so the assertions below are about the netting, not about a seat
        # that never had a figure; and the claim alone must really consume the whole difference.
        $quoted = Get-AecRec $script:aec130 $ctx (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($div) }
        $quoted.Text | Should -BeLike '*A separate Exchange right-sizing assessment preserves*'
        $netted = Get-AecRec $script:aec130 $ctx (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($div); 'DUPLICATE' = @($claim) }
        $netted.Text | Should -Match 'covers the whole difference, so no savings are counted here' -Because 'vacuity guard: the claim must net the whole figure away'

        $netted.Savings | Should -Be 0
        $netted.Confidence | Should -BeExactly 'Review' -Because 'the divergence demotes the card, and this seat is the only one where that demotion changes the outcome'
        $netted.Text | Should -BeLike '*A separate assessment on this account already proposes Exchange Plan 1 while keeping the Exchange Online Archiving add-on.*'
        $netted.Text | Should -BeLike "*Replacing this account's whole licensing stack with a single Exchange plan would remove that add-on*" -Because 'the disclosure names the route this scenario itself proposes, never a pointer at an option the arm may have withheld'
        $netted.Text | Should -Not -BeLike '*single-plan option above*' -Because 'the unmeasured arm presents no option above, so the sentence cannot point at one'
        $netted.Text | Should -BeLike '*so the two are alternatives rather than additions.*'
        $netted.Text | Should -Not -BeLike '*so no additional savings are booked here*' -Because 'the claim note already owns the cause of this zero'
        $netted.Text | Should -Not -Match 'Potential savings:'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $savedEoa }
    }

    It 'renders one divergence voice: the blocked and Plan 1 arms say the same thing, and the reason is said once' {
        # The two arms' comparison-only sentences are BYTE-IDENTICAL apart from their amounts,
        # and the reason lives once, in the tail. Both halves are guarded here because the
        # defect they replaced was invisible to every figure: the blocked arm used to state the
        # divergence reason itself, and the tail then stated it again four bullets later.
        # Rendered, never source text -- a comment saying "edit them together" cannot fail.
        $prior = [Recommendation]::new()
        $prior.Tag = 'EXO_RIGHTSIZE'; $prior.Savings = 40.8d; $prior.Confidence = 'Medium'; $prior.Tier = 2
        $prior.Text = 'right-sizing prior'
        $prior.Metadata['ArchiveCapacityBasis'] = 'RetainedEoa'
        $prior.Metadata['ExchangeTargetSkus'] = [string[]]@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $prior.Metadata['FlaggedSkus'] = [string[]]@('EXCHANGEENTERPRISE')

        # The dashboards' own splitter, and a mask over every figure: the two arms quote
        # different amounts (the Plan 1 and Plan 2 targets are priced apart), and a character
        # class over the amount itself is the comma-decimal trap, so the digits go first.
        $aecSentence = {
            param([string]$Text, [string]$Needle)
            $hits = @([regex]::Split($Text, '(?<=[.!?])\s+(?=[A-Z0-9])') | Where-Object { $_ -like "*$Needle*" })
            $hits.Count | Should -Be 1 -Because "exactly one sentence carries '$Needle'"
            return ($hits[0] -replace '[0-9][0-9.,\u00A0\u202F]*', 'N')
        }

        $plan1 = Get-AecRec $script:aec130 (New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]100) -Legacy) (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($prior) }
        $blocked = Get-AecRec $script:aec130 (New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]51200) -Legacy) (New-AecTenant) @{ 'EXO_RIGHTSIZE' = @($prior) }
        # Vacuity guards: the two seats must really be on the two different arms.
        $plan1.Text | Should -Match 'Exchange Plan 1 \(.*/mo\) may be a better fit\.'
        $blocked.Text | Should -Match 'Exchange Plan 1 is not a fit here because'
        $plan1.Savings | Should -Be 0; $blocked.Savings | Should -Be 0

        $plan1Voice = & $aecSentence $plan1.Text 'whole-stack difference'
        $blockedVoice = & $aecSentence $blocked.Text 'whole-stack difference'
        $blockedVoice | Should -BeExactly $plan1Voice -Because 'the two arms state the same voice; only the amount differs'
        $plan1Voice | Should -Match 'not booked here'

        # ... and the reason exactly once on each card, from the tail that names the add-on.
        foreach ($card in @($plan1, $blocked)) {
            @([regex]::Matches($card.Text, 'does not establish the same retained archive coverage')).Count |
                Should -Be 1 -Because 'one card, one reason'
        }
    }
}

Describe 'Issue 277 measured empty modern archive add-on ownership' {
    It 'books only a verified modern add-on on a measured-empty provisioned Plan 1 archive' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0)
        $rec = Get-AecRec $script:aec210 $ctx (New-AecTenant)
        $rec | Should -Not -BeNullOrEmpty
        $rec.Tag | Should -BeExactly 'OVER_LICENSED_ARCHIVE'
        $rec.Savings | Should -Be (31.2d)
        $rec.Metadata.FlaggedSkus | Should -Contain 'EXCHANGEARCHIVE_ADDON'
        $rec.Text | Should -Match 'measured at 0 MB'
    }

    It 'does not turn a nonempty modern archive into the new empty-archive reclaim' {
        foreach ($mb in @([decimal]1, [decimal]51199, [decimal]51200, [decimal]51201)) {
            $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB $mb
            $rec = Get-AecRec $script:aec210 $ctx (New-AecTenant)
            $rec | Should -BeNullOrEmpty -Because "only a measured zero is the bounded empty-archive opportunity ($mb MB)"
        }
    }
}

Describe 'Issue 277 real legacy-service ownership of a measured-empty add-on' {
    It 'defers the new add-on reclaim to a positive whole-stack legacy-service assessment' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0) -Legacy
        $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec130,$script:aec210) -Context $ctx -TenantContext (New-AecTenant))
        $legacy = @($results | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
        $legacy | Should -Not -BeNullOrEmpty
        $legacy.Savings | Should -Be (31.2d)
        @($results | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE').Count | Should -Be 0
    }

    It 'releases the independently verified empty-archive reclaim when legacy service is Review zero' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0) -Legacy
        $ctx.ODTotal = 1
        $results = @(Invoke-Scenarios -Scenarios @($script:aec070,$script:aec130,$script:aec210) -Context $ctx -TenantContext (New-AecTenant))
        $legacy = @($results | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
        $legacy.Savings | Should -Be 0
        $archive = @($results | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE')[0]
        $archive.Savings | Should -Be (31.2d)
    }
}

Describe 'Issue 277 measured-empty evidence boundaries' {
    It 'requires enabled retained Plan 1, verified hold-clear evidence, and no auto-expansion' {
        $baseline = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0)
        (Get-AecRec $script:aec210 $baseline (New-AecTenant)).Savings | Should -Be (31.2d)

        $disabled = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0) -Disabled @('EXCHANGESTANDARD')
        (Get-AecRec $script:aec210 $disabled (New-AecTenant -Disabled @('EXCHANGESTANDARD'))) | Should -BeNullOrEmpty
        (Get-AecRec $script:aec210 (New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0) -AutoExp) (New-AecTenant)) | Should -BeNullOrEmpty

        $hold = Get-AecRec $script:aec210 (New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0) -Hold) (New-AecTenant)
        $hold.Savings | Should -Be 0; $hold.Confidence | Should -BeExactly 'Review'
    }

    It 'does not invent empty-archive savings when the held add-on price is missing' {
        $prices = $script:aecSkuData.MonthlyPrices; $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $rec = Get-AecRec $script:aec210 (New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0)) (New-AecTenant)
            $rec.Savings | Should -Be 0; $rec.Confidence | Should -BeExactly 'Review'
            $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $rec.Text | Should -Match 'price is not in the current price list'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }
}

Describe 'Issue 277 retained-proof and true-absence boundaries' {
    It 'keeps existing redundancy only with an independently enabled retained expanded provider' {
        $positive = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -Archive -ArchiveSizeMB ([decimal]100)
        $positiveRec = Get-AecRec $script:aec210 $positive (New-AecTenant)
        $positiveRec.Savings | Should -Be (31.2d)
        $positiveRec.Metadata.FlaggedSkus | Should -Contain 'EXCHANGEARCHIVE'

        $disabled = New-AecCtx -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -Archive -ArchiveSizeMB ([decimal]100) -Disabled @('EXCHANGE_ARCHIVE')
        $review = Get-AecRec $script:aec210 $disabled (New-AecTenant -Disabled @('EXCHANGE_ARCHIVE'))
        $review.Savings | Should -Be 0; $review.Confidence | Should -BeExactly 'Review'
        $review.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $review.Text | Should -Match 'could not be verified'
    }

    It 'distinguishes a production-shaped confirmed absence from an unmeasured or stale-zero archive' {
        $absent = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $absent.MailboxHasArchive = 'False'; $absent.MissingDataSources = @()
        $absenceRec = Get-AecRec $script:aec210 $absent (New-AecTenant)
        $absenceRec.Savings | Should -Be (31.2d)

        $unmeasured = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $unmeasured.MailboxHasArchive = 'False'; $unmeasured.MissingDataSources = @('ArchiveSize')
        (Get-AecRec $script:aec210 $unmeasured (New-AecTenant)) | Should -BeNullOrEmpty

        $staleZero = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB ([decimal]0)
        $staleZero.MailboxHasArchive = 'False'; $staleZero.MissingDataSources = @()
        $staleRec = Get-AecRec $script:aec210 $staleZero (New-AecTenant)
        $staleRec.Savings | Should -Be (31.2d)
        $staleRec.Text | Should -Match 'measured at 0 MB'

        $staleDisabled = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB ([decimal]0) -Disabled @('EXCHANGESTANDARD')
        $staleDisabled.MailboxHasArchive = 'False'; $staleDisabled.MissingDataSources = @()
        (Get-AecRec $script:aec210 $staleDisabled (New-AecTenant -Disabled @('EXCHANGESTANDARD'))) | Should -BeNullOrEmpty
    }
}

Describe 'Issue 277 component proof remains usable under aggregate unknown' {
    It 'keeps a directly proved Plan 1 component for the measured-empty modern route' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON','SPE_F1') -Archive -ArchiveSizeMB ([decimal]0)
        $entitlement = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant (New-AecTenant) -RetainedSkus @('EXCHANGESTANDARD','SPE_F1')
        $entitlement.State | Should -BeExactly 'Unknown'
        $entitlement.HasPlan1 | Should -BeTrue
        $rec = Get-AecRec $script:aec210 $ctx (New-AecTenant)
        $rec.Savings | Should -Be (31.2d)
    }

    It 'keeps an authored-zero held add-on distinct from a missing price and never claims financial savings' {
        $prices = $script:aecSkuData.MonthlyPrices; $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            $prices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $rec = Get-AecRec $script:aec210 (New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0)) (New-AecTenant)
            $rec.Savings | Should -Be 0; $rec.Confidence | Should -BeExactly 'Review'
            $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $rec.Text | Should -Match 'known zero price'
            $rec.Text | Should -Not -Match 'Annual savings:'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }
}

Describe 'Issue 277 absence and hold evidence remains independent of pricing' {
    It 'does not book a confirmed absence when the retained Plan 1 base is disabled' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Disabled @('EXCHANGESTANDARD')
        $ctx.MailboxHasArchive = 'False'; $ctx.MissingDataSources = @()
        (Get-AecRec $script:aec210 $ctx (New-AecTenant -Disabled @('EXCHANGESTANDARD'))) | Should -BeNullOrEmpty
    }

    It 'keeps the explicit hold warning when the measured-empty add-on price is missing' {
        $prices = $script:aecSkuData.MonthlyPrices; $saved = $prices['EXCHANGEARCHIVE_ADDON']
        try {
            [void]$prices.Remove('EXCHANGEARCHIVE_ADDON')
            $rec = Get-AecRec $script:aec210 (New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') -Archive -ArchiveSizeMB ([decimal]0) -Hold) (New-AecTenant)
            $rec.Savings | Should -Be 0; $rec.Confidence | Should -BeExactly 'Review'
            $rec.Text | Should -Match 'litigation/in-place hold'
            $rec.Text | Should -Not -Match 'price is not in the current price list'
        } finally { $prices['EXCHANGEARCHIVE_ADDON'] = $saved }
    }
}

Describe 'Issue 277 confirmed absence rejects malformed and hybrid-positive evidence' {
    It 'does not turn malformed or negative archive readings into a confirmed absence' {
        foreach ($value in @('bad', -1)) {
            $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
            $ctx.ArchiveSizeMB = $value; $ctx.MailboxHasArchive = 'False'; $ctx.MissingDataSources = @()
            (Get-AecRec $script:aec210 $ctx (New-AecTenant)) | Should -BeNullOrEmpty
        }
    }

    It 'does not let a cross-premises archive signal pass the confirmed-absence route' {
        $ctx = New-AecCtx -Skus @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $ctx.MailboxHasArchive = 'False'; $ctx.MissingDataSources = @(); $ctx.HasCrossPremisesArchive = $true
        (Get-AecRec $script:aec210 $ctx (New-AecTenant)) | Should -BeNullOrEmpty
    }
}
