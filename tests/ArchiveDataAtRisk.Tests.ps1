using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force

    $script:archiveConsumerSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $all = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:archiveConsumerScenarios = @{
        '010' = @($all | Where-Object { $_.Tag -eq 'DISABLED_ACCOUNT' })
        '030' = @($all | Where-Object { $_.Tag -eq 'NEVER_SIGNED_IN' })
        '040' = @($all | Where-Object { $_.Tag -eq 'DORMANT' })
    }

    function script:New-ArchiveConsumerTenant {
        return @{
            SkuData = $script:archiveConsumerSkuData
            AvailableData = @('SignInData', 'ActivityData')
            ReportPeriod = 'D90'
            InactiveSignInDays = 30
            ExoConnected = $true
            ExoDataPopulated = $true
            MdoCoverageChecked = $true
            UserDisabledPlansMap = @{}
            Lookups = @{ Activations = @{} }
        }
    }

    function script:New-ArchiveConsumerContext {
        param([ValidateSet('010','030','040')][string]$Scenario)

        $ctx = [UserContext]::new()
        $ctx.UPN = "archive-$Scenario@contoso.com"
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.SignInDataLoaded = $true
        $ctx.AnnualCost = 400
        $ctx.MonthlyCost = [decimal](400 / 12)
        $ctx.SkuList = @('SPE_E3')
        $ctx.LicenseFriendly = 'Microsoft 365 E3'
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$ctx.EffectiveSkuSet.Add('SPE_E3')
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'
        $ctx.HasExchangeEntitlement = $true
        $ctx.MailboxSizeMB = 2048
        $ctx.ArchiveStatus = 'None'; $ctx.HasArchiveMailbox = $false
        $ctx.HasCrossPremisesArchive = $false
        $ctx.HasAnyActivity = $false
        $ctx.EmailSend = 0; $ctx.EmailReceive = 0; $ctx.EmailRead = 0; $ctx.EmailTotal = 0
        $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0

        switch ($Scenario) {
            '010' { $ctx.IsAccountEnabled = $false }
            '030' {
                $ctx.LastSignIn = ''; $ctx.DaysSinceSignIn = ''
                $ctx.AccountCreatedDate = '2024-01-01'; $ctx.DaysSinceAccountCreated = 600
                $ctx.IsDormant = $false
            }
            '040' {
                $ctx.LastSignIn = '2025-01-01'; $ctx.DaysSinceSignIn = 200
                $ctx.IsDormant = $true
            }
        }
        return $ctx
    }

    function script:Get-ArchiveConsumerCard {
        param([string]$Scenario, [UserContext]$Ctx)
        $result = @(Invoke-Scenarios -Scenarios $script:archiveConsumerScenarios[$Scenario] -Context $Ctx -TenantContext (New-ArchiveConsumerTenant))
        $result.Count | Should -BeGreaterThan 0 -Because "the $Scenario fixture must reach a real scenario return"
        return $result[0]
    }

    function script:Assert-ArchiveConsumerFieldsUnchanged {
        param($Baseline, $Enriched)
        $Enriched.Tag | Should -Be $Baseline.Tag
        $Enriched.Category | Should -Be $Baseline.Category
        $Enriched.Savings | Should -Be $Baseline.Savings
        $Enriched.Tier | Should -Be $Baseline.Tier
        $Enriched.Confidence | Should -Be $Baseline.Confidence
        $Enriched.Metadata.Keys.Count | Should -Be $Baseline.Metadata.Keys.Count
    }

    # Mirrors the dashboard sentence splitting order so these cards remain readable after
    # their text is cleaned and split for the rendered assessment surfaces.
    function script:Get-ArchiveConsumerRenderedSentences {
        param([string]$Text)
        $body = $Text.Trim() -replace '\s*--\s*', ', ' -replace ';\s*', ', ' -replace ',\s*,', ','
        return @($body -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
    }

    function script:Assert-ArchiveConsumerRenderedCard {
        param([string]$Text)
        foreach ($sentence in @(Get-ArchiveConsumerRenderedSentences -Text $Text)) {
            $sentence | Should -Match '^[A-Z0-9]'
            if ($sentence -notmatch '\b(NOTE|SECURITY|CAUTION|IMPORTANT):') {
                @($sentence -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 `
                    -Because "rendered body bullet exceeds 40 words: $sentence"
            }
        }
    }
}

Describe 'Archive data-at-risk disclosures -- 010, 030, and 040' {
    It 'adds a retained archive measurement from a stage-failure-shaped context without changing the assessment decision' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $baseline = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx (New-ArchiveConsumerContext -Scenario $Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.ArchiveSizeMB = [decimal]1536
        # A retained per-user reading remains usable even when another archive read made the
        # stage incomplete. The scenario must trust the reading, not gate on this marker.
        $ctx.MissingDataSources = @('ArchiveSize')
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $rec.Text | Should -Match 'archive: 1.5 GB'
        Assert-ArchiveConsumerFieldsUnchanged -Baseline $baseline -Enriched $rec
        Assert-ArchiveConsumerRenderedCard -Text $rec.Text
    }

    It 'reports a measured zero archive as provisioned and never as absent or removable' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.MailboxSizeMB = 0; $ctx.ArchiveSizeMB = [decimal]0
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $rec.Text | Should -Match 'archive measured at 0 MB \(provisioned\)'
        $rec.Text | Should -Not -Match 'archive.*(?:absent|redundant|remove)'
        $rec.Text | Should -Not -Match 'has data \(archive: 0 MB|back up or migrate this content'
        Assert-ArchiveConsumerRenderedCard -Text $rec.Text
    }

    It 'makes an active hybrid archive with no reading explicit instead of inventing zero' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.MailboxLocation = 'OnPremises'; $ctx.HasCrossPremisesArchive = $true
        $ctx.ArchiveStatus = 'Active'; $ctx.ArchiveSizeMB = $null
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $rec.Text | Should -Match 'archive.*used size was not measured'
        $rec.Text | Should -Match 'mailbox: 2 GB'
        $rec.Text | Should -Not -Match 'archive: 0 MB'
        Assert-ArchiveConsumerRenderedCard -Text $rec.Text
    }

    It 'keeps no-archive controls free of archive-size disclosure text' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx (New-ArchiveConsumerContext -Scenario $Scenario)

        $rec.Text | Should -Not -Match 'archive:|used size was not measured'
    }

    It 'preserves the existing hold decision while exposing a measured archive fact' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.IsLitigationHold = $true; $ctx.ArchiveSizeMB = [decimal]1536
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $rec.Text | Should -Match 'archive: 1.5 GB'
        if ($Scenario -eq '010') { $rec.Tag | Should -Be 'INACTIVE_HOLD' }
        else { $rec.Confidence | Should -Be 'Review' }
    }

    It 'adds the measured archive fact to each archive-blocked retained-mailbox card' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.ArchiveStatus = 'Active'; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveSizeMB = [decimal]1536
        $ctx.MailboxSizeMB = 3000
        if ($Scenario -in @('030','040')) {
            $ctx.EmailReceive = 250; $ctx.EmailTotal = 250; $ctx.HasAnyActivity = $true
        } else {
            $ctx.IsSharedMailbox = $true; $ctx.MailboxType = 'SharedMailbox'
        }
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $expectedTag = if ($Scenario -eq '010') { 'DISABLED_SHARED_MAILBOX' } else { 'SHARED_MBX_CANDIDATE' }
        $rec.Tag | Should -Be $expectedTag
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $expectedConfidence = if ($Scenario -eq '010') { 'High' } else { 'Review' }
        $rec.Confidence | Should -Be $expectedConfidence
        $rec.Text | Should -Match 'archive: 1.5 GB'
        @(Get-ArchiveConsumerRenderedSentences -Text $rec.Text).Count | Should -BeGreaterThan 1
        Assert-ArchiveConsumerRenderedCard -Text $rec.Text
    }

    It 'adds an explicit unmeasured archive fact to each archive-blocked retained-mailbox card' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.ArchiveStatus = 'Active'; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveSizeMB = $null
        $ctx.MailboxSizeMB = 3000
        if ($Scenario -in @('030','040')) {
            $ctx.EmailReceive = 250; $ctx.EmailTotal = 250; $ctx.HasAnyActivity = $true
        } else {
            $ctx.IsSharedMailbox = $true; $ctx.MailboxType = 'SharedMailbox'
        }
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $rec.Text | Should -Match 'archive.*used size was not measured'
        $rec.Savings | Should -Be 0
        Assert-ArchiveConsumerRenderedCard -Text $rec.Text
    }
}
