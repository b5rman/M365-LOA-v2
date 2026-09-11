# ArchiveDisplayBoundaries.Tests.ps1 -- #292 archive measurement presentation regressions
using module ..\modules\Classes.psm1

BeforeDiscovery {
    $script:archiveDisplayCases = @(
        @{ Mb = [decimal]0;         Dot = '0 MB';                Comma = '0 MB';                Native = $true },
        @{ Mb = [decimal]0.001;     Dot = '<0.01 MB';            Comma = '<0.01 MB';            Native = $true },
        @{ Mb = [decimal]0.01;      Dot = '0.01 MB';             Comma = '0,01 MB';             Native = $true },
        @{ Mb = [decimal]100;       Dot = '100 MB';              Comma = '100 MB';              Native = $true },
        @{ Mb = [decimal]51199.4;   Dot = 'below 51200 MB';      Comma = 'below 51200 MB';      Native = $true },
        @{ Mb = [decimal]51199.5;   Dot = 'below 51200 MB';      Comma = 'below 51200 MB';      Native = $true },
        @{ Mb = [decimal]51199.6;   Dot = 'below 51200 MB';      Comma = 'below 51200 MB';      Native = $true },
        @{ Mb = [decimal]51199.999; Dot = 'below 51200 MB';      Comma = 'below 51200 MB';      Native = $true },
        @{ Mb = [decimal]51200;     Dot = '50 GB';               Comma = '50 GB';               Native = $false },
        @{ Mb = [decimal]51200.001; Dot = 'above 51200 MB';      Comma = 'above 51200 MB';      Native = $false }
    )
}

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force

    $script:skuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:scenario120 = Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object Tag -eq 'EXO_RIGHTSIZE'
    $script:scenario130 = Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object Tag -eq 'LEGACY_SERVICE'

    function script:New-ArchiveDisplayTenant {
        @{ SkuData = $script:skuData; AvailableData = @('ActivityData', 'EmailAppUsageData'); MdoCoverageChecked = $true; UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }; ExoConnected = $true }
    }
    function script:New-ArchiveDisplayContext {
        param([string]$Scenario, $ArchiveSizeMB, $MailboxSizeMB = 5000)
        $ctx = [UserContext]::new()
        $ctx.UPN = 'archive-boundary@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = @('EXCHANGEENTERPRISE')
        $ctx.LicenseFriendly = 'Exchange Online Plan 2'
        $ctx.MonthlyCost = [decimal]33.33; $ctx.AnnualCost = [decimal]400
        $ctx.Mailbox = $true; $ctx.Email = $true; $ctx.MailboxType = 'UserMailbox'
        $ctx.MailboxSizeMB = $MailboxSizeMB; $ctx.EmailIntensity = 'Low'
        $ctx.EmailTotal = 50; $ctx.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'True' }
        $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'; $ctx.ArchiveSizeMB = $ArchiveSizeMB
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$ctx.EffectiveSkuSet.Add('EXCHANGEENTERPRISE')
        return $ctx
    }
    function script:New-ArchiveDisplayInventory { @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} } }
}

Describe 'Archive capacity display boundary (#292)' {
    It 'renders <Mb> MB on the correct side of the strict 50 GB gate in dot- and comma-decimal cultures' -ForEach $script:archiveDisplayCases {
        param($Mb, $Dot, $Comma, $Native)
        # Mutant caught: integer Math::Round at either display site changes 51199.999 MB
        # into 51200 MB while the real card still calls it below the strict threshold.
        $savedCulture = [Globalization.CultureInfo]::CurrentCulture
        $savedUiCulture = [Globalization.CultureInfo]::CurrentUICulture
        try {
            foreach ($cultureName in @('en-US', 'fr-BE')) {
                [Globalization.CultureInfo]::CurrentCulture = [Globalization.CultureInfo]::GetCultureInfo($cultureName)
                [Globalization.CultureInfo]::CurrentUICulture = [Globalization.CultureInfo]::GetCultureInfo($cultureName)
                    $tenant = New-ArchiveDisplayTenant
                    $rec120 = @(Invoke-Scenarios -Scenarios @($script:scenario120) -Context (New-ArchiveDisplayContext '120' $Mb) -TenantContext $tenant | Where-Object Tag -eq 'EXO_RIGHTSIZE')
                    $rec130 = @(Invoke-Scenarios -Scenarios @($script:scenario130) -Context (New-ArchiveDisplayContext '130' $Mb) -TenantContext $tenant | Where-Object Tag -eq 'LEGACY_SERVICE')
                    $rec120.Count | Should -Be 1 -Because 'every fixture reaches the actual 120 assessment'
                    $rec130.Count | Should -Be 1 -Because 'every fixture reaches the actual 130 assessment'
                    $display = if ($cultureName -eq 'en-US') { $Dot } else { $Comma }
                    if ($Native) {
                        $rec120[0].Text | Should -Match ([regex]::Escape($display))
                        $rec130[0].Text | Should -Match ([regex]::Escape($display))
                        $rec120[0].Text | Should -Match 'within the under-50-GB Plan 1 downgrade gate'
                        $rec130[0].Text | Should -Match 'within the under-50-GB Plan 1 downgrade gate'
                        $rec120[0].Confidence | Should -Be 'Medium'
                        $rec130[0].Confidence | Should -Be 'Medium'
                    } else {
                        $rec120[0].Text | Should -Match 'does not meet|does not fit'
                        $rec130[0].Text | Should -Match 'does not meet|does not fit'
                        $rec120[0].Text | Should -Not -Match 'within the under-50-GB Plan 1 downgrade gate'
                        $rec130[0].Text | Should -Not -Match 'within the under-50-GB Plan 1 downgrade gate'
                        $rec120[0].Confidence | Should -Be 'Review'
                        $rec130[0].Confidence | Should -Be 'Review'
                        if ($Mb -ne [decimal]51200) {
                            $rec120[0].Text | Should -Match ([regex]::Escape($display))
                            $rec130[0].Text | Should -Match ([regex]::Escape($display))
                        }
                    }
            }
        } finally {
            [Globalization.CultureInfo]::CurrentCulture = $savedCulture
            [Globalization.CultureInfo]::CurrentUICulture = $savedUiCulture
        }
    }

    It 'keeps unknown archive capacity distinct from measured zero in both assessments' {
        foreach ($scenario in @(@{ Definition = $script:scenario120; Tag = 'EXO_RIGHTSIZE' }, @{ Definition = $script:scenario130; Tag = 'LEGACY_SERVICE' })) {
            $rec = @(Invoke-Scenarios -Scenarios @($scenario.Definition) -Context (New-ArchiveDisplayContext $scenario.Tag $null) -TenantContext (New-ArchiveDisplayTenant) | Where-Object Tag -eq $scenario.Tag)
            $rec.Count | Should -Be 1
            $rec[0].Text | Should -Match 'was not measured'
            $rec[0].Text | Should -Not -Match '0 MB'
            $rec[0].Savings | Should -Be 0
            $rec[0].Confidence | Should -Be 'Review'
        }
    }

    It 'preserves every exact archive reading in Build-UserRow and the representative CSV' {
        $values = @([decimal]0, [decimal]0.001, [decimal]0.01, [decimal]100, [decimal]51199.4, [decimal]51199.5, [decimal]51199.6, [decimal]51199.999, [decimal]51200, [decimal]51200.001)
        $contexts = @($values | ForEach-Object { New-ArchiveDisplayContext '120' $_ })
        $rows = @($contexts | ForEach-Object { Build-UserRow -Context $_ -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-ArchiveDisplayInventory) })
        for ($index = 0; $index -lt $values.Count; $index++) { $rows[$index].'Archive Size (MB)' | Should -Be $values[$index] }
        $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $TestDrive -Timestamp '20260911_292'
        $csv = @(Import-Csv $path)
        for ($index = 0; $index -lt $values.Count; $index++) { [decimal]$csv[$index].'Archive Size (MB)' | Should -Be $values[$index] }
    }

    It 'never prints the 45 GB limit as the mailbox size on a card that calls it under 45 GB' {
        # Round(x/1024,1) reaches 45.0 from 46028.8 while the gate admits up to 46079.999,
        # so the figure read as the very limit the same clause says the mailbox is under.
        foreach ($case in @(
            @{ Mb = [decimal]46028.8; Expect = 'below 46080 MB' },
            @{ Mb = [decimal]46079.9; Expect = 'below 46080 MB' },
            @{ Mb = [decimal]46000;   Expect = '44.9 GB' })) {
            $ctx = New-ArchiveDisplayContext '120' ([decimal]100) $case.Mb
            $rec = @(Invoke-Scenarios -Scenarios @($script:scenario120) -Context $ctx -TenantContext (New-ArchiveDisplayTenant) | Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $rec.Count | Should -Be 1 -Because 'the fixture must reach the real 120 assessment'
            $rec[0].Text | Should -Match ([regex]::Escape("mailbox is $($case.Expect) (under 45 GB)"))
            $rec[0].Text | Should -Not -Match 'mailbox is 45 GB \(under 45 GB\)'
            $rec[0].Text | Should -Not -Match 'mailbox is 45\.0 GB \(under 45 GB\)'
        }
    }

    It 'never prints the 50 GB quota as the mailbox size in the legacy-service blocker' {
        # Both sides of the exceeds/approaches split round to 50.0 GB near the boundary.
        foreach ($case in @(
            @{ Mb = [decimal]51199.9; Expect = 'below 51200 MB'; Verb = 'approaches' },
            @{ Mb = [decimal]51251.2; Expect = 'above 51200 MB'; Verb = 'exceeds' },
            @{ Mb = [decimal]51148.7; Expect = '49.9 GB';        Verb = 'approaches' })) {
            $ctx = New-ArchiveDisplayContext '130' ([decimal]100) $case.Mb
            $rec = @(Invoke-Scenarios -Scenarios @($script:scenario130) -Context $ctx -TenantContext (New-ArchiveDisplayTenant) | Where-Object Tag -eq 'LEGACY_SERVICE')
            $rec.Count | Should -Be 1 -Because 'the fixture must reach the real 130 assessment'
            $rec[0].Text | Should -Match ([regex]::Escape("the mailbox ($($case.Expect)) $($case.Verb)"))
            $rec[0].Text | Should -Not -Match 'the mailbox \(50 GB\)'
            $rec[0].Text | Should -Not -Match 'the mailbox \(50\.0 GB\)'
        }
    }
}
