using module ..\modules\Classes.psm1

$script:archiveConsumerHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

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
        $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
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

    if (Get-Command node -ErrorAction SilentlyContinue) {
    function script:New-ArchiveConsumerHeatmapRow {
        [PSCustomObject][ordered]@{
            'User Principal Name' = 'archive-render@contoso.com'; 'Display Name' = 'Archive Render'; 'Department' = 'IT'
            'Assessment Category' = 'Dormant'; 'Assessment Confidence' = 'High'; 'Assessment' = 'Review whether the license is still needed.'
            'Assessment Tier' = '1'; 'All Tags' = 'DORMANT'; 'Annual License Cost (EUR)' = '400'; 'Estimated Annual Savings (EUR)' = '400'
            'Estimated Compliance Cost (EUR)' = '0'; 'License Friendly Names' = 'Microsoft 365 E3'; 'Assigned Licenses' = 'Microsoft 365 E3'
            'Admin Privilege Level' = ''; 'Copilot Active Apps' = ''; 'Has Exchange License' = 'False'; 'Exchange Intensity' = ''
            'Has Teams License' = 'False'; 'Teams Intensity' = ''; 'No Desktop Apps' = 'True'; 'Uses Desktop Apps' = 'False'
            'Has OneDrive License' = 'False'; 'OneDrive Intensity' = ''; 'Has SharePoint License' = 'False'; 'SharePoint Intensity' = ''
            'Mailbox Location' = ''; 'Power BI Role' = 'Unmeasured'; 'Power BI Events' = ''; 'Power BI Last Activity' = ''
            'Power BI Clients' = ''; 'Power BI Entitlement' = 'Unknown'
        }
    }

    $renderFolder = Join-Path $TestDrive 'archive-consumer-renderer'
    New-Item -ItemType Directory -Path $renderFolder -Force | Out-Null
    (New-ArchiveConsumerHeatmapRow) | Export-Csv -Path (Join-Path $renderFolder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
    & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $renderFolder *> $null
    $renderedHeatmap = Get-ChildItem $renderFolder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
    if (-not $renderedHeatmap) { throw 'the heatmap fixture produced no rendered HTML' }
    $renderedHtml = Get-Content $renderedHeatmap.FullName -Raw
    # Lift the actual emitted functions, rather than reproducing a sentence splitter. The
    # complete surrounding region also runs dashboard event wiring, so select only formatRec
    # and its direct helpers from the generated customer page.
    $formatterPatterns = @(
        'function escHtml\(s\) \{[\s\S]*?\r?\n\}',
        'function cleanBody\(s\) \{[\s\S]*?\r?\n\}',
        'function extractAmount\(body\) \{[\s\S]*?\r?\n\}',
        'function styleNotes\(html\) \{[\s\S]*?\r?\n\}',
        'function formatRecBody\(body\) \{[\s\S]*?\r?\n\}',
        'function formatRec\(raw, tags, category\) \{[\s\S]*?\r?\n\}'
    )
    $formatterJs = @(
        foreach ($pattern in $formatterPatterns) {
            $match = [regex]::Match($renderedHtml, $pattern)
            if (-not $match.Success) { throw "the emitted heatmap formatter did not contain '$pattern'" }
            $match.Value
        }
    ) -join "`n"
    [System.IO.File]::WriteAllText((Join-Path $renderFolder 'archive-consumer-formatRec.js'), $formatterJs, (New-Object System.Text.UTF8Encoding $false))
    }

    function script:Invoke-ArchiveConsumerFormatRec {
        param([string]$Text)
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-archive-render-$([guid]::NewGuid().ToString('N')).js")
        $result = "$tmp.html"
        $probe = @(
            'const TAG_DISPLAY_LABELS = { CA_COMPLIANCE: "Licensing Compliance Gap" };'
            'const TAG_LABEL_STYLE_MAP = {};'
            "const card = formatRec($($Text | ConvertTo-Json -Compress), [], 'Dormant');"
            "require('fs').writeFileSync($($result | ConvertTo-Json -Compress), card, 'utf8');"
        ) -join "`n"
        try {
            $formatterFile = Get-ChildItem -Path $TestDrive -Filter 'archive-consumer-formatRec.js' -Recurse | Select-Object -First 1
            if (-not $formatterFile) { throw 'the Node renderer fixture did not produce an emitted formatRec file' }
            $formatterJs = [System.IO.File]::ReadAllText($formatterFile.FullName, [System.Text.Encoding]::UTF8)
            [System.IO.File]::WriteAllText($tmp, ($formatterJs + "`n" + $probe), (New-Object System.Text.UTF8Encoding $false))
            $output = (& node $tmp 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "emitted formatRec failed (exit $LASTEXITCODE):`n$output" }
            if (-not (Test-Path $result)) { throw "emitted formatRec wrote no result:`n$output" }
            return [System.IO.File]::ReadAllText($result, [System.Text.Encoding]::UTF8)
        } finally {
            Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue
        }
    }

    function script:Assert-ArchiveConsumerRenderedCard {
        param([string]$Text)
        $card = Invoke-ArchiveConsumerFormatRec -Text $Text
        $card | Should -Match '<ul style="list-style:none'
        $card | Should -Match '<span style="color:var\(--text-secondary\)'
        $bullets = @([regex]::Matches($card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>'))
        $bullets.Count | Should -BeGreaterThan 0
        foreach ($bulletMatch in $bullets) {
            $bullet = [System.Net.WebUtility]::HtmlDecode($bulletMatch.Groups['text'].Value)
            $bullet | Should -Match '^[A-Z0-9]'
            $bullet | Should -Match '[.!?]$'
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 `
                -Because "rendered body bullet exceeds 40 words: $bullet"
        }
        return $card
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
    }

    It 'keeps one measured-zero archive fact beside each primary and OneDrive content shape' -ForEach @(
        foreach ($scenario in @('010', '030', '040')) {
            @{ Scenario = $scenario; Store = 'primary'; MailboxMb = 2048; OneDriveMb = 0 }
            @{ Scenario = $scenario; Store = 'OneDrive'; MailboxMb = 0; OneDriveMb = 1024 }
            @{ Scenario = $scenario; Store = 'both'; MailboxMb = 2048; OneDriveMb = 1024 }
        }
    ) {
        param($Scenario, $Store, $MailboxMb, $OneDriveMb)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.MailboxSizeMB = $MailboxMb; $ctx.ODStorageMB = $OneDriveMb; $ctx.ArchiveSizeMB = [decimal]0
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        ([regex]::Matches($rec.Text, [regex]::Escape('Archive: 0 MB (provisioned).'))).Count | Should -Be 1 `
            -Because "$Scenario $Store must retain one measured-zero archive fact beside other stores"
        $rec.Text | Should -Not -Match 'archive.*(?:absent|redundant|remove)'
        $rec.Text | Should -Not -Match 'has data \([^)]*archive: 0 MB'
    }

    It 'reports an archive-only measured zero as provisioned and never as absent or removable' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.MailboxSizeMB = 0; $ctx.ODStorageMB = 0; $ctx.ArchiveSizeMB = [decimal]0
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        $rec.Text | Should -Match 'archive measured at 0 MB \(provisioned\)'
        $rec.Text | Should -Not -Match 'archive.*(?:absent|redundant|remove)'
        $rec.Text | Should -Not -Match 'has data \(archive: 0 MB|back up or migrate this content'
    }

    It 'emits the unmeasured archive-only warning exactly once' -ForEach @(@{ Scenario = '010' }, @{ Scenario = '030' }, @{ Scenario = '040' }) {
        param($Scenario)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.MailboxSizeMB = 0; $ctx.ODStorageMB = 0; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'; $ctx.ArchiveSizeMB = $null
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx

        ([regex]::Matches($rec.Text, [regex]::Escape('a provisioned archive was detected, but its used size was not measured'))).Count | Should -Be 1
        $rec.Text | Should -Not -Match 'has data \('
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
        ([regex]::Matches($rec.Text, [regex]::Escape('a provisioned archive was detected, but its used size was not measured'))).Count | Should -Be 1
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
    }

    It 'passes representative all-store, zero, unknown, and hold cards through emitted formatRec' -ForEach @(
        @{ Shape = 'all stores'; Scenario = '010'; ArchiveMb = [decimal]1536; Hold = $false; ArchiveOnly = $false; Expected = 'archive: 1.5 GB' }
        @{ Shape = 'zero'; Scenario = '030'; ArchiveMb = [decimal]0; Hold = $false; ArchiveOnly = $false; Expected = 'Archive: 0 MB (provisioned).' }
        @{ Shape = 'unknown'; Scenario = '040'; ArchiveMb = $null; Hold = $false; ArchiveOnly = $true; Expected = 'a provisioned archive was detected, but its used size was not measured' }
        @{ Shape = 'hold'; Scenario = '010'; ArchiveMb = [decimal]1536; Hold = $true; ArchiveOnly = $false; Expected = 'Archive: 1.5 GB.' }
    ) -Skip:(-not $script:archiveConsumerHasNode) {
        param($Shape, $Scenario, $ArchiveMb, $Hold, $ArchiveOnly, $Expected)
        $ctx = New-ArchiveConsumerContext -Scenario $Scenario
        $ctx.ArchiveSizeMB = $ArchiveMb; $ctx.IsLitigationHold = $Hold
        if ($ArchiveOnly) {
            $ctx.MailboxSizeMB = 0; $ctx.ODStorageMB = 0; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'
        } else {
            $ctx.ODStorageMB = 1024
        }
        $rec = Get-ArchiveConsumerCard -Scenario $Scenario -Ctx $ctx
        $card = Assert-ArchiveConsumerRenderedCard -Text $rec.Text

        ([regex]::Matches($card, [regex]::Escape($Expected))).Count | Should -Be 1 -Because "$Shape fact must render once in the emitted card"
    }
}
