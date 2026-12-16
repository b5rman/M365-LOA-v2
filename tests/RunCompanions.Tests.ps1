# RunCompanions.Tests.ps1 -- audit finding 02: every report artifact belongs to the selected audit run.
# One synthetic output folder holds two runs. Run A is the run the operator selects. Run B is another run, with different
# names and figures, usually the NEWEST on disk and the only one that has groups, an SKU inventory or a Copilot trend.
# A selects its companions by run identity (the stamp in the file name), never by file time; the mtime order is reversed
# in a second pass to prove it. Same-stamp "_DEMO" decoys (always the newest file) show that an exact name is required.
# Everything here is synthetic: no tenant data.
using module ..\modules\Classes.psm1

# Pester DISCOVERY time, so -Skip can see them.
$script:hasImportExcel = [bool](Get-Module -ListAvailable ImportExcel)

BeforeAll {
    $script:repo = Split-Path -Parent $PSScriptRoot
    $script:heatmapPath = Join-Path $script:repo 'postprocess\M365-Heatmap.ps1'
    $script:docPath = Join-Path $script:repo 'postprocess\M365-AssessmentDoc.ps1'
    $script:planPath = Join-Path $script:repo 'postprocess\M365-RemediationPlan.ps1'
    $script:proposalPath = Join-Path $script:repo 'postprocess\M365-RemediationDoc.ps1'
    $script:xlsPath = Join-Path $script:repo 'postprocess\M365-SummaryXLS.ps1'
    Import-Module (Join-Path $script:repo 'modules\Helpers.psm1') -Force -DisableNameChecking

    $script:stampA = '20990101_000000'
    $script:stampB = '20990202_000000'
    $script:euro = [string][char]0x20AC

    function script:New-RunUserRow {
        param([string]$Name, [string]$Upn, [string]$Savings)
        [PSCustomObject][ordered]@{
            'User Principal Name' = $Upn; 'Display Name' = $Name; 'Department' = 'IT'; 'Assessment Category' = 'Disabled Account'
            'Assessment Confidence' = 'High'; 'Assessment' = 'Account sign-in is blocked -- review whether the license can be removed.'
            'Assessment Tier' = '1'; 'All Tags' = 'DISABLED_ACCOUNT'; 'Annual License Cost (EUR)' = $Savings
            'Estimated Annual Savings (EUR)' = $Savings; 'Estimated Compliance Cost (EUR)' = '0'
            'License Friendly Names' = 'Microsoft 365 E3'; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Admin Privilege Level' = ''
            'Copilot Active Apps' = ''; 'Has Exchange License' = 'False'; 'Exchange Intensity' = ''; 'Has Teams License' = 'False'
            'Teams Intensity' = ''; 'No Desktop Apps' = 'True'; 'Uses Desktop Apps' = 'False'; 'Has OneDrive License' = 'False'
            'OneDrive Intensity' = ''; 'Has SharePoint License' = 'False'; 'SharePoint Intensity' = ''; 'Mailbox Location' = ''
            'Power BI Role' = 'Unmeasured'; 'Power BI Events' = ''; 'Power BI Last Activity' = ''; 'Power BI Clients' = ''
            'Power BI Entitlement' = 'Unknown'
        }
    }

    function script:Write-RunCsv {
        param([string]$Path, [array]$Rows)
        $Rows | Export-Csv -LiteralPath $Path -NoTypeInformation -Encoding UTF8
    }

    function script:Write-RunSummaryCsv {
        param([string]$Path, [string]$Tenant, [string]$Spend)
        Write-RunCsv -Path $Path -Rows @(
            [PSCustomObject]@{ 'Tier' = 'Overview'; 'Category' = 'Tenant'; 'Users' = $Tenant; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
            [PSCustomObject]@{ 'Tier' = 'Overview'; 'Category' = 'Total Annual M365 Spend'; 'Users' = '1'; 'Annual Amount (EUR)' = $Spend; 'Pct of Spend' = '' }
        )
    }

    function script:Write-RunSkuCsv {
        param([string]$Path, [string]$Friendly, [int]$Available, [string]$Monthly)
        Write-RunCsv -Path $Path -Rows @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = $Friendly; 'AppliesTo' = 'User'; 'CapabilityStatus' = 'Enabled'
                'Total' = 100; 'ConsumedUnits' = (100 - $Available); 'Available' = $Available; 'Monthly Unit Price (EUR)' = $Monthly
                'Annual Total Cost (EUR)' = '1200'; 'Subscription Status' = 'Enabled'; 'Next Lifecycle Date' = '27/06/2099'; 'Is Trial' = 'False'
            }
        )
    }

    function script:Write-RunTxt {
        param([string]$Path, [string]$Tenant, [string]$Spend)
        Set-Content -LiteralPath $Path -Encoding UTF8 -Value @(
            'M365 LICENSE ASSESSMENT SUMMARY'
            '2099-01-01'
            'Report Period: D90'
            "Tenant: $Tenant"
            '================================================================'
            'EXECUTIVE FINANCIAL SUMMARY'
            "  Total Annual M365 Spend      : $($script:euro)$Spend"
        )
    }

    function script:Write-RunHeatmapStub {
        param([string]$Path, [string]$Spend)
        Set-Content -LiteralPath $Path -Encoding UTF8 -Value @(
            '<html><body>'
            "<div class=""label"">Total Annual Spend</div><div class=""value"">&euro;$Spend</div>"
            '</body></html>'
        )
    }

    function script:Write-RunPlanCsv {
        param([string]$Path, [string]$Name, [string]$Upn)
        Write-RunCsv -Path $Path -Rows @([PSCustomObject]@{ 'UserPrincipalName' = $Upn; 'DisplayName' = $Name; 'Department' = 'IT'; 'SkuPartNumber' = 'SPE_E3'; 'ProvisioningStatus' = 'Success'; 'ServicePlanName' = 'EXCHANGE_S_ENTERPRISE' })
    }

    # The two-run folder. -AParts names which OPTIONAL artifacts run A has (the primary CSV is always written); run B has
    # every one. -Newest decides which run's files carry the later time; the _DEMO decoys (A's stamp) are newest always.
    function script:New-TwoRunFolder {
        param(
            [Parameter(Mandatory)][string]$Root,
            [ValidateSet('A', 'B')][string]$Newest = 'B',
            [string[]]$AParts = @('Summary', 'Txt', 'Heatmap')
        )
        New-Item -ItemType Directory -Path $Root -Force | Out-Null
        $a = $script:stampA; $b = $script:stampB
        $base = [datetime]::new(2026, 1, 1, 12, 0, 0, [System.DateTimeKind]::Utc)
        $older = $base.AddHours(-2); $newer = $base.AddHours(2); $decoy = $base.AddHours(3)
        $timeA = if ($Newest -eq 'A') { $newer } else { $older }
        $timeB = if ($Newest -eq 'B') { $newer } else { $older }
        $p = @{ Root = $Root; AFiles = [System.Collections.Generic.List[string]]::new(); BFiles = [System.Collections.Generic.List[string]]::new() }
        function script:Join-Run([string]$Kind, [string]$Stamp, [string]$Ext) { Join-Path $Root "M365_${Kind}_$Stamp.$Ext" }

        $p.ReportA = Join-Run 'LicenseOptimization' $a 'csv'
        Write-RunCsv -Path $p.ReportA -Rows @(New-RunUserRow -Name 'Alice Alpha' -Upn 'alice@runa.invalid' -Savings '600')
        $p.AFiles.Add($p.ReportA)
        if ($AParts -contains 'Summary') { $p.SummaryA = Join-Run 'ExecutiveSummary' $a 'csv'; Write-RunSummaryCsv -Path $p.SummaryA -Tenant 'Alpha Tenant' -Spend '1234567'; $p.AFiles.Add($p.SummaryA) }
        if ($AParts -contains 'Txt') { $p.TxtA = Join-Run 'OptimizationSummary' $a 'txt'; Write-RunTxt -Path $p.TxtA -Tenant 'Alpha Tenant' -Spend '1.111,00'; $p.AFiles.Add($p.TxtA) }
        if ($AParts -contains 'Heatmap') { $p.HeatmapA = Join-Run 'OptimizationHeatmap' $a 'html'; Write-RunHeatmapStub -Path $p.HeatmapA -Spend '1,234,567'; $p.AFiles.Add($p.HeatmapA) }
        if ($AParts -contains 'Sku') { $p.SkuA = Join-Run 'SkuInventory' $a 'csv'; Write-RunSkuCsv -Path $p.SkuA -Friendly 'Alpha Suite' -Available 3 -Monthly '10.00'; $p.AFiles.Add($p.SkuA) }
        if ($AParts -contains 'Plans') { $p.PlansA = Join-Run 'ServicePlanDetail' $a 'csv'; Write-RunPlanCsv -Path $p.PlansA -Name 'Alice Alpha' -Upn 'alice@runa.invalid'; $p.AFiles.Add($p.PlansA) }
        if ($AParts -contains 'Groups') {
            $p.GroupsA = Join-Run 'LicenseGroups' $a 'csv'
            Write-RunCsv -Path $p.GroupsA -Rows @([PSCustomObject]@{ 'Group Name' = 'Alpha Only Group'; 'Membership Type' = 'Assigned'; 'Member Count' = '2'; 'Also Direct' = '0'; 'Assigned Licenses' = 'SPE_E3'; 'License Count' = '1' })
            $p.AFiles.Add($p.GroupsA)
        }
        if ($AParts -contains 'Trend') {
            $p.TrendA = Join-Run 'CopilotTrend' $a 'csv'
            Write-RunCsv -Path $p.TrendA -Rows @([PSCustomObject]@{ 'Report Date' = '2099-01-01'; 'Any App Enabled Users' = '1111111'; 'Any App Active Users' = '1111111' })
            $p.AFiles.Add($p.TrendA)
        }

        $p.ReportB = Join-Run 'LicenseOptimization' $b 'csv'
        Write-RunCsv -Path $p.ReportB -Rows @(New-RunUserRow -Name 'Bianca Bravo' -Upn 'bianca@runb.invalid' -Savings '5555555')
        $p.SummaryB = Join-Run 'ExecutiveSummary' $b 'csv'; Write-RunSummaryCsv -Path $p.SummaryB -Tenant 'Bravo Tenant' -Spend '7654321'
        $p.TxtB = Join-Run 'OptimizationSummary' $b 'txt'; Write-RunTxt -Path $p.TxtB -Tenant 'Bravo Tenant' -Spend '7.654.321,00'
        $p.HeatmapB = Join-Run 'OptimizationHeatmap' $b 'html'; Write-RunHeatmapStub -Path $p.HeatmapB -Spend '7,654,321'
        $p.SkuB = Join-Run 'SkuInventory' $b 'csv'; Write-RunSkuCsv -Path $p.SkuB -Friendly 'Bravo Only Suite' -Available 7 -Monthly '8765.43'
        $p.GroupsB = Join-Run 'LicenseGroups' $b 'csv'
        Write-RunCsv -Path $p.GroupsB -Rows @([PSCustomObject]@{ 'Group Name' = 'Bravo Only Group'; 'Membership Type' = 'Assigned'; 'Member Count' = '5'; 'Also Direct' = '0'; 'Assigned Licenses' = 'SPE_E3'; 'License Count' = '1' })
        $p.TrendB = Join-Run 'CopilotTrend' $b 'csv'
        Write-RunCsv -Path $p.TrendB -Rows @([PSCustomObject]@{ 'Report Date' = '2099-02-01'; 'Any App Enabled Users' = '4444444'; 'Any App Active Users' = '4444444' })
        $p.PlansB = Join-Run 'ServicePlanDetail' $b 'csv'; Write-RunPlanCsv -Path $p.PlansB -Name 'Bianca Bravo' -Upn 'bianca@runb.invalid'
        foreach ($f in @($p.ReportB, $p.SummaryB, $p.TxtB, $p.HeatmapB, $p.SkuB, $p.GroupsB, $p.TrendB, $p.PlansB)) { $p.BFiles.Add($f) }

        $decoySummary = Join-Path $Root "M365_ExecutiveSummary_${a}_DEMO.csv"
        Write-RunSummaryCsv -Path $decoySummary -Tenant 'Decoy Tenant' -Spend '3333333'
        $decoyHeatmap = Join-Path $Root "M365_OptimizationHeatmap_${a}_DEMO.html"
        Write-RunHeatmapStub -Path $decoyHeatmap -Spend '2,222,222'

        foreach ($f in $p.AFiles) { (Get-Item -LiteralPath $f).LastWriteTimeUtc = $timeA }
        foreach ($f in $p.BFiles) { (Get-Item -LiteralPath $f).LastWriteTimeUtc = $timeB }
        foreach ($f in @($decoySummary, $decoyHeatmap)) { (Get-Item -LiteralPath $f).LastWriteTimeUtc = $decoy }
        return $p
    }

    # A folder holding files that carry RUN A's exact names and run B's contents: a copy of another folder, or the output
    # folder of a re-render. Only a script that looks anywhere but beside the chosen primary can read them.
    function script:New-SameStampForeignFolder {
        param([Parameter(Mandatory)][string]$Root)
        New-Item -ItemType Directory -Path $Root -Force | Out-Null
        $a = $script:stampA
        Write-RunSummaryCsv -Path (Join-Path $Root "M365_ExecutiveSummary_$a.csv") -Tenant 'Bravo Tenant' -Spend '7654321'
        Write-RunHeatmapStub -Path (Join-Path $Root "M365_OptimizationHeatmap_$a.html") -Spend '7,654,321'
        Write-RunSkuCsv -Path (Join-Path $Root "M365_SkuInventory_$a.csv") -Friendly 'Bravo Only Suite' -Available 7 -Monthly '8765.43'
        Write-RunCsv -Path (Join-Path $Root "M365_LicenseGroups_$a.csv") -Rows @([PSCustomObject]@{ 'Group Name' = 'Bravo Only Group'; 'Membership Type' = 'Assigned'; 'Member Count' = '5'; 'Also Direct' = '0'; 'Assigned Licenses' = 'SPE_E3'; 'License Count' = '1' })
        Write-RunCsv -Path (Join-Path $Root "M365_CopilotTrend_$a.csv") -Rows @([PSCustomObject]@{ 'Report Date' = '2099-02-01'; 'Any App Enabled Users' = '4444444'; 'Any App Active Users' = '4444444' })
        return $Root
    }

    # Every marker of run B and of the decoys, names and figures. A figure is looked for as written and with its digit groups
    # joined, so it is found in any number format. Returns what was found; an empty result is the pass.
    function script:Get-ForeignMarker {
        param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
        $found = [System.Collections.Generic.List[string]]::new()
        foreach ($word in @('Bravo', 'Bianca', 'runb.invalid', 'Decoy')) {
            if ($Text.IndexOf($word, [System.StringComparison]::OrdinalIgnoreCase) -ge 0) { $found.Add($word) }
        }
        $joined = [regex]::Replace($Text, "(?<=\d)[.,$([char]0x00A0)$([char]0x202F)$([char]0x2019)'](?=\d)", '')
        foreach ($figure in @('7654321', '5555555', '3333333', '2222222', '4444444', '736296')) {
            if ($Text -match "(?<!\d)$figure(?!\d)" -or $joined -match "(?<!\d)$figure(?!\d)") { $found.Add($figure) }
        }
        return , @($found)
    }

    # The unassigned-seat package(s) of a remediation payload.
    function script:Get-PoolPackage {
        param($Payload)
        return @($Payload.plan.Phases | ForEach-Object { $_.Packages } | Where-Object { $_ -and ($_.Tags -contains 'UNASSIGNED_POOL') })
    }

    function script:Invoke-RunHeatmap {
        param([hashtable]$Parameters)
        & $script:heatmapPath @Parameters *> $null
        return (Get-Content -LiteralPath $Parameters.HtmlOutput -Raw -Encoding UTF8)
    }

    # The Word generator runs from a fixture repository: the shipped script, a stub DocxFinalize (no npm, no Word), and an
    # in-session node stub that fails, so the payload (the Word input) stays on disk. Helpers is the repository's, loaded
    # above, so the script loads none and the session never holds two modules named Helpers.
    function script:New-DocFixtureRepo {
        param([string]$Name)
        $root = Join-Path $TestDrive $Name
        foreach ($folder in @('postprocess', 'modules')) { New-Item -ItemType Directory -Path (Join-Path $root $folder) -Force | Out-Null }
        Copy-Item -LiteralPath $script:docPath -Destination (Join-Path $root 'postprocess')
        Set-Content -LiteralPath (Join-Path $root 'modules\DocxFinalize.psm1') -Value @(
            'function Install-LoaDocxPackage { param($RepositoryRoot) [pscustomobject]@{ Available = $true; Reason = '''' } }'
            'function Complete-LoaWordDocument { param($Path) [pscustomobject]@{ Finalized = $false; Reason = ''test stub'' } }'
            'Export-ModuleMember -Function Install-LoaDocxPackage, Complete-LoaWordDocument'
        )
        return (Join-Path $root 'postprocess\M365-AssessmentDoc.ps1')
    }

    function script:Invoke-RunDoc {
        param([string]$Script, [hashtable]$Parameters)
        function node { $global:LASTEXITCODE = 1 }
        $savedExit = Get-Variable -Name LASTEXITCODE -Scope Global -ValueOnly -ErrorAction SilentlyContinue
        $failure = $null
        try { & $Script @Parameters *> $null }
        catch { $failure = $_ }
        finally {
            if ($null -ne $savedExit) { $global:LASTEXITCODE = $savedExit }
            Remove-Module -Name DocxFinalize -Force -ErrorAction SilentlyContinue
        }
        $payload = @(Get-ChildItem -LiteralPath $Parameters.OutputFolder -Filter 'report_data_*.json' -File)
        $text = if ($payload.Count -eq 1) { Get-Content -LiteralPath $payload[0].FullName -Raw -Encoding UTF8 } else { '' }
        return @{ Error = $failure; Count = $payload.Count; Text = $text }
    }
}

Describe 'Run companions -- Resolve-LoaRunCompanion' {
    BeforeAll {
        $script:r = New-TwoRunFolder -Root (Join-Path $TestDrive 'resolver') -AParts @('Summary')
    }

    It 'returns the exact same-run sibling of a canonical primary, not a newer run or a decoy' {
        Resolve-LoaRunCompanion -AnchorPath $script:r.ReportA -Prefix 'M365_ExecutiveSummary' -Extension 'csv' | Should -BeExactly $script:r.SummaryA
    }

    It 'returns nothing when the selected run has no such file, however many other runs do' {
        foreach ($companion in @(@('M365_SkuInventory', 'csv'), @('M365_LicenseGroups', 'csv'), @('M365_CopilotTrend', 'csv'), @('M365_OptimizationHeatmap', 'html'))) {
            Resolve-LoaRunCompanion -AnchorPath $script:r.ReportA -Prefix $companion[0] -Extension $companion[1] | Should -BeNullOrEmpty -Because "$($companion[0]) exists only for run B (or as a decoy)"
        }
    }

    It 'gives a primary without a recognizable run stamp no implicit companion: <Name>' -ForEach @(
        @{ Name = 'custom.csv' }
        @{ Name = 'M365_LicenseOptimization_20990101_000000_DEMO.csv' }
        @{ Name = 'copy-of-M365_LicenseOptimization_20990101_000000.csv' }
        @{ Name = 'M365_LicenseOptimization_20990101.csv' }
    ) {
        $anchor = Join-Path $script:r.Root $Name
        Set-Content -LiteralPath $anchor -Value 'x'
        Get-LoaRunStamp -Path $anchor | Should -BeNullOrEmpty
        Resolve-LoaRunCompanion -AnchorPath $anchor -Prefix 'M365_ExecutiveSummary' -Extension 'csv' | Should -BeNullOrEmpty
    }

    It 'reads the stamp of a canonical name' {
        Get-LoaRunStamp -Path $script:r.ReportA | Should -BeExactly $script:stampA
    }

    It 'resolves a relative primary against the current location' {
        Push-Location -LiteralPath $script:r.Root
        try { Resolve-LoaRunCompanion -AnchorPath (Split-Path $script:r.ReportA -Leaf) -Prefix 'M365_ExecutiveSummary' -Extension 'csv' | Should -BeExactly $script:r.SummaryA }
        finally { Pop-Location }
    }

    It 'reads a folder name with brackets literally, never the folder the brackets would match as a wildcard' {
        $real = Join-Path $TestDrive 'brackets\run[1]'
        $other = Join-Path $TestDrive 'brackets\run1'
        foreach ($d in $real, $other) { [void][System.IO.Directory]::CreateDirectory($d) }
        [System.IO.File]::WriteAllText((Join-Path $other "M365_ExecutiveSummary_$($script:stampA).csv"), 'other folder')
        $anchor = Join-Path $real "M365_LicenseOptimization_$($script:stampA).csv"
        [System.IO.File]::WriteAllText($anchor, 'x')
        Resolve-LoaRunCompanion -AnchorPath $anchor -Prefix 'M365_ExecutiveSummary' -Extension 'csv' | Should -BeNullOrEmpty
        $own = Join-Path $real "M365_ExecutiveSummary_$($script:stampA).csv"
        [System.IO.File]::WriteAllText($own, 'own folder')
        Resolve-LoaRunCompanion -AnchorPath $anchor -Prefix 'M365_ExecutiveSummary' -Extension 'csv' | Should -BeExactly $own
    }
}

Describe 'Run companions -- the dashboard of a selected run (newest files: run <Newest>)' -ForEach @(@{ Newest = 'B' }, @{ Newest = 'A' }) {
    It 'reads the selected run''s executive summary and nothing of another run or a decoy' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "hm-summary-$Newest") -Newest $Newest
        $html = Invoke-RunHeatmap -Parameters @{ ReportCsv = $run.ReportA; HtmlOutput = (Join-Path $run.Root 'a.html') }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty -Because 'run A was selected explicitly: groups, trend and inventory exist only for run B, and the decoys carry the same stamp'
        $html | Should -BeLike '*Alpha Tenant*'
        $html | Should -BeLike '*Alice Alpha*'
        $html | Should -Match '1.234.567|1,234,567' -Because 'run A''s own total spend is the headline'
    }

    It 'reads the selected run''s own licensing groups, Copilot trend and SKU inventory' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "hm-own-$Newest") -Newest $Newest -AParts @('Summary', 'Groups', 'Trend', 'Sku')
        $html = Invoke-RunHeatmap -Parameters @{ ReportCsv = $run.ReportA; HtmlOutput = (Join-Path $run.Root 'a.html') }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty
        $html | Should -BeLike '*Alpha Only Group*' -Because 'run A''s licensing groups belong in its dashboard'
        $html | Should -BeLike '*1111111*' -Because 'run A''s Copilot trend belongs in its dashboard'
        $html | Should -BeLike '*Alpha Suite*' -Because 'run A''s SKU inventory belongs in its dashboard'
    }

    It 'omits every section the selected run lacks, with no executive summary either' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "hm-bare-$Newest") -Newest $Newest -AParts @()
        $html = Invoke-RunHeatmap -Parameters @{ ReportCsv = $run.ReportA; HtmlOutput = (Join-Path $run.Root 'a.html') }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty -Because 'a missing optional companion is omitted, never borrowed'
        $html | Should -BeLike '*Alice Alpha*'
    }
}

Describe 'Run companions -- dashboard selection rules' {
    It 'resolves companions in the primary''s folder, not in the output or working folder holding same-named files' {
        $own = Join-Path $TestDrive 'elsewhere\primary'
        $run = New-TwoRunFolder -Root $own -Newest 'B'
        foreach ($f in $run.BFiles) { Remove-Item -LiteralPath $f }
        $other = New-SameStampForeignFolder -Root (Join-Path $TestDrive 'elsewhere\other')
        Push-Location -LiteralPath $other
        try { $html = Invoke-RunHeatmap -Parameters @{ OutputFolder = $other; ReportCsv = $run.ReportA; HtmlOutput = (Join-Path $own 'a.html') } }
        finally { Pop-Location }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty
        $html | Should -BeLike '*Alpha Tenant*'
    }

    It 'reads a bracketed folder literally' {
        $real = Join-Path $TestDrive 'hm-lit\run[1]'
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'hm-lit\source') -Newest 'B' -AParts @()
        [void][System.IO.Directory]::CreateDirectory($real)
        $other = Join-Path $TestDrive 'hm-lit\run1'
        [void][System.IO.Directory]::CreateDirectory($other)
        foreach ($f in $run.BFiles) { [System.IO.File]::Copy($f, (Join-Path $other ((Split-Path $f -Leaf) -replace $script:stampB, $script:stampA))) }
        $report = Join-Path $real (Split-Path $run.ReportA -Leaf)
        [System.IO.File]::Copy($run.ReportA, $report)
        $html = Invoke-RunHeatmap -Parameters @{ ReportCsv = $report; HtmlOutput = (Join-Path $TestDrive 'hm-lit\a.html') }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty -Because 'run1 is what run[1] would match as a wildcard'
        $html | Should -BeLike '*Alice Alpha*'
    }

    It 'rejects an explicit summary of another run, naming both run stamps' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'hm-mismatch')
        $failure = $null
        try { & $script:heatmapPath -ReportCsv $run.ReportA -SummaryCsv $run.SummaryB -HtmlOutput (Join-Path $run.Root 'a.html') *> $null }
        catch { $failure = $_ }
        $failure | Should -Not -BeNullOrEmpty -Because 'two canonical inputs of different runs must not be combined'
        $failure.Exception.Message | Should -BeLike "*$($script:stampA)*"
        $failure.Exception.Message | Should -BeLike "*$($script:stampB)*"
        Test-Path -LiteralPath (Join-Path $run.Root 'a.html') | Should -BeFalse
    }

    It 'names the missing file when an explicit summary does not exist' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'hm-missing')
        $missing = Join-Path $run.Root "M365_ExecutiveSummary_$($script:stampA)_gone.csv"
        { & $script:heatmapPath -ReportCsv $run.ReportA -SummaryCsv $missing -HtmlOutput (Join-Path $run.Root 'a.html') *> $null } | Should -Throw "Summary CSV not found: *$(Split-Path $missing -Leaf)*"
    }

    It 'honors an intentional custom pair' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'hm-custom') -AParts @()
        $report = Join-Path $run.Root 'customer-report.csv'
        $summary = Join-Path $run.Root 'customer-summary.csv'
        Copy-Item -LiteralPath $run.ReportA -Destination $report
        Write-RunSummaryCsv -Path $summary -Tenant 'Alpha Tenant' -Spend '1234567'
        $html = Invoke-RunHeatmap -Parameters @{ ReportCsv = $report; SummaryCsv = $summary; HtmlOutput = (Join-Path $run.Root 'a.html') }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty
        $html | Should -BeLike '*Alpha Tenant*'
    }

    It 'gives a custom primary without a stamp only what was explicitly supplied' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'hm-custom-bare') -AParts @('Summary', 'Sku')
        $report = Join-Path $run.Root 'customer-report.csv'
        Copy-Item -LiteralPath $run.ReportA -Destination $report
        $html = Invoke-RunHeatmap -Parameters @{ ReportCsv = $report; HtmlOutput = (Join-Path $run.Root 'a.html') }
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty
        $html | Should -Not -BeLike '*Alpha Tenant*' -Because 'run A''s summary was not supplied'
        $html | Should -Not -BeLike '*Alpha Suite*'
    }

    It 'still picks the newest primary and that run''s own companions when nothing is explicit' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'hm-discover') -Newest 'B' -AParts @('Summary')
        $html = Invoke-RunHeatmap -Parameters @{ OutputFolder = $run.Root; HtmlOutput = (Join-Path $run.Root 'x.html') }
        $html | Should -BeLike '*Bianca Bravo*'
        $html | Should -BeLike '*Bravo Tenant*'
        $html | Should -BeLike '*Bravo Only Group*'
        $html | Should -Not -BeLike '*Alpha Tenant*'
    }
}

Describe 'Run companions -- the Word report input of a selected run (newest files: run <Newest>)' -ForEach @(@{ Newest = 'B' }, @{ Newest = 'A' }) {
    It 'omits the heatmap and the SKU inventory the selected run lacks' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "doc-bare-$Newest") -Newest $Newest -AParts @('Txt')
        $result = Invoke-RunDoc -Script (New-DocFixtureRepo "doc-repo-bare-$Newest") -Parameters @{ OutputFolder = $run.Root; CustomerName = 'Contoso'; SummaryFile = $run.TxtA }
        $result.Count | Should -Be 1 -Because "the payload must be written: $($result.Error)"
        (Get-ForeignMarker -Text $result.Text) | Should -BeNullOrEmpty -Because 'run B and the same-stamp decoys must not enter the Word input'
        $payload = $result.Text | ConvertFrom-Json
        $payload.totalAnnualSpend | Should -Match '1.111,00' -Because 'the spend comes from run A''s own summary text'
        @($payload.skuInventory).Where({ $_ }).Count | Should -Be 0
    }

    It 'reads the selected run''s own heatmap and SKU inventory' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "doc-own-$Newest") -Newest $Newest -AParts @('Txt', 'Heatmap', 'Sku')
        $result = Invoke-RunDoc -Script (New-DocFixtureRepo "doc-repo-own-$Newest") -Parameters @{ OutputFolder = $run.Root; CustomerName = 'Contoso'; SummaryFile = $run.TxtA }
        $result.Count | Should -Be 1 -Because "the payload must be written: $($result.Error)"
        (Get-ForeignMarker -Text $result.Text) | Should -BeNullOrEmpty
        $payload = $result.Text | ConvertFrom-Json
        $payload.totalAnnualSpend | Should -Match '1,234,567' -Because 'run A''s heatmap is the source of the headline'
        @($payload.skuInventory).sku | Should -Contain 'Alpha Suite'
    }
}

Describe 'Run companions -- Word report selection rules' {
    It 'resolves companions beside the selected summary, not in the output folder holding same-named files' {
        $own = New-TwoRunFolder -Root (Join-Path $TestDrive 'doc-else\primary') -AParts @('Txt', 'Heatmap', 'Sku')
        foreach ($f in $own.BFiles) { Remove-Item -LiteralPath $f }
        $other = New-SameStampForeignFolder -Root (Join-Path $TestDrive 'doc-else\other')
        $result = Invoke-RunDoc -Script (New-DocFixtureRepo 'doc-repo-else') -Parameters @{ OutputFolder = $other; CustomerName = 'Contoso'; SummaryFile = $own.TxtA }
        $result.Count | Should -Be 1 -Because "the payload must be written: $($result.Error)"
        (Get-ForeignMarker -Text $result.Text) | Should -BeNullOrEmpty
        $payload = $result.Text | ConvertFrom-Json
        $payload.totalAnnualSpend | Should -Match '1,234,567'
        @($payload.skuInventory).sku | Should -Contain 'Alpha Suite'
    }

    It 'names the missing file when the explicit summary does not exist' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'doc-missing') -AParts @()
        $missing = Join-Path $run.Root "M365_OptimizationSummary_$($script:stampA).txt"
        $result = Invoke-RunDoc -Script (New-DocFixtureRepo 'doc-repo-missing') -Parameters @{ OutputFolder = $run.Root; CustomerName = 'Contoso'; SummaryFile = $missing }
        $result.Count | Should -Be 0
        "$($result.Error)" | Should -BeLike "*Summary file not found: *$(Split-Path $missing -Leaf)*"
    }

    It 'loads Helpers itself and binds the run in a fresh session that has none' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'doc-fresh') -Newest 'B' -AParts @('Txt')
        $script = New-DocFixtureRepo 'doc-repo-fresh'
        Copy-Item -LiteralPath (Join-Path $script:repo 'modules\Helpers.psm1') -Destination (Join-Path (Split-Path -Parent (Split-Path -Parent $script)) 'modules')
        $probe = Join-Path $TestDrive 'doc-fresh-probe.ps1'
        Set-Content -LiteralPath $probe -Value @(
            'param($Script, $Folder, $Summary)'
            'function node { $global:LASTEXITCODE = 1 }'
            '"helpers-before=$(@(Get-Module Helpers).Count)"'
            'try { & $Script -OutputFolder $Folder -CustomerName ''Contoso'' -SummaryFile $Summary *> $null } catch { "stopped=$($_.Exception.Message)" }'
        )
        $log = (& pwsh -NoProfile -NonInteractive -File $probe $script $run.Root $run.TxtA 2>&1) -join "`n"
        $log | Should -Match 'helpers-before=0' -Because $log
        $log | Should -Match 'stopped=generate-report.js failed' -Because "the node stub fails after the payload is written: $log"
        $payload = @(Get-ChildItem -LiteralPath $run.Root -Filter 'report_data_*.json' -File)
        $payload.Count | Should -Be 1 -Because $log
        (Get-ForeignMarker -Text (Get-Content -LiteralPath $payload[0].FullName -Raw -Encoding UTF8)) | Should -BeNullOrEmpty
    }

    It 'still picks the newest summary and that run''s own companions when nothing is explicit' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'doc-discover') -Newest 'B' -AParts @('Txt', 'Heatmap')
        $result = Invoke-RunDoc -Script (New-DocFixtureRepo 'doc-repo-discover') -Parameters @{ OutputFolder = $run.Root; CustomerName = 'Contoso' }
        $result.Count | Should -Be 1 -Because "the payload must be written: $($result.Error)"
        $payload = $result.Text | ConvertFrom-Json
        $payload.totalAnnualSpend | Should -Match '7,654,321'
        @($payload.skuInventory).sku | Should -Contain 'Bravo Only Suite'
    }
}

Describe 'Run companions -- remediation outputs of a selected run (newest files: run <Newest>)' -ForEach @(@{ Newest = 'B' }, @{ Newest = 'A' }) {
    BeforeAll {
        $script:remBare = New-TwoRunFolder -Root (Join-Path $TestDrive "rem-bare-$Newest") -Newest $Newest -AParts @()
        $script:remOwn = New-TwoRunFolder -Root (Join-Path $TestDrive "rem-own-$Newest") -Newest $Newest -AParts @('Summary', 'Sku')
    }

    It 'dashboard: takes the selected run''s tenant name and inventory only' {
        $out = Join-Path $TestDrive "rem-plan-own-$Newest"
        & $script:planPath -OutputFolder $out -ReportCsv $script:remOwn.ReportA *> $null
        $html = Get-Content -LiteralPath (Join-Path $out "M365_RemediationPlan_$($script:stampA).html") -Raw -Encoding UTF8
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty
        $html | Should -BeLike '*Alpha Tenant*'
        $html | Should -BeLike '*Alpha Suite*' -Because 'run A''s unassigned seats are still offered'
    }

    It 'dashboard: omits the inventory and the tenant name the selected run lacks' {
        $out = Join-Path $TestDrive "rem-plan-bare-$Newest"
        & $script:planPath -OutputFolder $out -ReportCsv $script:remBare.ReportA *> $null
        $html = Get-Content -LiteralPath (Join-Path $out "M365_RemediationPlan_$($script:stampA).html") -Raw -Encoding UTF8
        (Get-ForeignMarker -Text $html) | Should -BeNullOrEmpty -Because 'another run''s inventory or tenant name must never fill a gap'
        $html | Should -BeLike '*Alice Alpha*'
        $html | Should -BeLike '*M365 Tenant*'
    }

    It 'proposal payload: takes the selected run''s tenant name and inventory only' {
        $out = Join-Path $TestDrive "rem-doc-own-$Newest"
        & $script:proposalPath -OutputFolder $out -ReportCsv $script:remOwn.ReportA -PayloadOnly *> $null
        $text = Get-Content -LiteralPath (Join-Path $out "M365_RemediationProposal_$($script:stampA).json") -Raw -Encoding UTF8
        (Get-ForeignMarker -Text $text) | Should -BeNullOrEmpty
        $payload = $text | ConvertFrom-Json
        $payload.customerName | Should -BeExactly 'Alpha Tenant'
        # The payload carries no user or SKU rows, so the pool package's money is what proves the inventory used: 3 seats x 10.00 x 12.
        $pool = @(Get-PoolPackage -Payload $payload)
        $pool.Count | Should -Be 1 -Because 'run A''s own unassigned seats are still offered'
        $pool[0].SavingsEUR | Should -Be 360
        $payload.plan.Totals.SavingsEUR | Should -Be 960
    }

    It 'proposal payload: omits the inventory and the tenant name the selected run lacks' {
        $out = Join-Path $TestDrive "rem-doc-bare-$Newest"
        & $script:proposalPath -OutputFolder $out -ReportCsv $script:remBare.ReportA -PayloadOnly *> $null
        $text = Get-Content -LiteralPath (Join-Path $out "M365_RemediationProposal_$($script:stampA).json") -Raw -Encoding UTF8
        (Get-ForeignMarker -Text $text) | Should -BeNullOrEmpty
        $payload = $text | ConvertFrom-Json
        $payload.customerName | Should -BeExactly 'M365 Tenant'
        @(Get-PoolPackage -Payload $payload).Count | Should -Be 0 -Because 'no inventory of this run means no unassigned-seat package'
        $payload.plan.Totals.SavingsEUR | Should -Be 600 -Because 'run A''s own user row is still planned'
    }
}

Describe 'Run companions -- remediation selection rules' {
    It '<Script>: resolves companions beside the report, not in the output or working folder holding same-named files' -ForEach @(@{ Script = 'plan' }, @{ Script = 'proposal' }) {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "rem-else-$Script\primary") -AParts @('Summary', 'Sku')
        foreach ($f in $run.BFiles) { Remove-Item -LiteralPath $f }
        $other = New-SameStampForeignFolder -Root (Join-Path $TestDrive "rem-else-$Script\other")
        Push-Location -LiteralPath $other
        try {
            if ($Script -eq 'plan') { & $script:planPath -OutputFolder $other -ReportCsv $run.ReportA *> $null }
            else { & $script:proposalPath -OutputFolder $other -ReportCsv $run.ReportA -PayloadOnly *> $null }
        }
        finally { Pop-Location }
        $name = if ($Script -eq 'plan') { "M365_RemediationPlan_$($script:stampA).html" } else { "M365_RemediationProposal_$($script:stampA).json" }
        $text = Get-Content -LiteralPath (Join-Path $other $name) -Raw -Encoding UTF8
        (Get-ForeignMarker -Text $text) | Should -BeNullOrEmpty
        $text | Should -BeLike '*Alpha Tenant*'
    }

    It '<Script>: gives a custom primary without a stamp no companion' -ForEach @(@{ Script = 'plan' }, @{ Script = 'proposal' }) {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive "rem-custom-$Script") -AParts @('Summary', 'Sku')
        $report = Join-Path $run.Root 'customer-report.csv'
        Copy-Item -LiteralPath $run.ReportA -Destination $report
        $out = Join-Path $TestDrive "rem-custom-out-$Script"
        if ($Script -eq 'plan') { & $script:planPath -OutputFolder $out -ReportCsv $report *> $null }
        else { & $script:proposalPath -OutputFolder $out -ReportCsv $report -PayloadOnly *> $null }
        $file = @(Get-ChildItem -LiteralPath $out -File)
        $file.Count | Should -Be 1
        $text = Get-Content -LiteralPath $file[0].FullName -Raw -Encoding UTF8
        (Get-ForeignMarker -Text $text) | Should -BeNullOrEmpty
        $text | Should -Not -BeLike '*Alpha Tenant*' -Because 'run A''s summary was not supplied'
        if ($Script -eq 'plan') { $text | Should -Not -BeLike '*Alpha Suite*' }
        else { @(Get-PoolPackage -Payload ($text | ConvertFrom-Json)).Count | Should -Be 0 -Because 'run A''s inventory was not supplied' }
    }
}

Describe 'Run companions -- the customer workbook of a selected run' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        Import-Module ImportExcel -DisableNameChecking -Force
        function script:New-RunWorkbook {
            param([string]$Path, [string]$Name)
            @([PSCustomObject]@{ 'User Principal Name' = "$Name@example.invalid"; 'Display Name' = $Name; 'Assessment Category' = 'Disabled Account'; 'All Tags' = 'DISABLED_ACCOUNT'; 'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = 400 }) |
                Export-Excel -Path $Path -WorksheetName 'User Report'
        }
        function script:Get-RunWorkbookName {
            param([string]$Folder)
            $out = @(Get-ChildItem -LiteralPath $Folder -Filter 'M365_LicenseAssessment_*.xlsx' -File)
            if ($out.Count -ne 1) { throw "expected one customer workbook in $Folder, found $($out.Count)" }
            return @(Import-Excel -Path $out[0].FullName -WorksheetName 'User Report').'Display Name'
        }
    }

    It 'copies the workbook it is given, although another run''s workbook is newer' {
        $source = Join-Path $TestDrive 'xls-source'
        $out = Join-Path $TestDrive 'xls-out'
        foreach ($d in $source, $out) { New-Item -ItemType Directory -Path $d -Force | Out-Null }
        $mine = Join-Path $source "M365_LicenseOptimization_$($script:stampA).xlsx"
        $newer = Join-Path $out "M365_LicenseOptimization_$($script:stampB).xlsx"
        New-RunWorkbook -Path $mine -Name 'Alice Alpha'
        New-RunWorkbook -Path $newer -Name 'Bianca Bravo'
        (Get-Item -LiteralPath $mine).LastWriteTimeUtc = [datetime]::new(2026, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
        & $script:xlsPath -OutputFolder $out -SourceXlsx $mine *> $null
        Get-RunWorkbookName -Folder $out | Should -BeExactly 'Alice Alpha'
    }

    It 'still takes the newest workbook of the output folder when none is given' {
        $out = Join-Path $TestDrive 'xls-discover'
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        $old = Join-Path $out "M365_LicenseOptimization_$($script:stampA).xlsx"
        $new = Join-Path $out "M365_LicenseOptimization_$($script:stampB).xlsx"
        New-RunWorkbook -Path $old -Name 'Alice Alpha'
        New-RunWorkbook -Path $new -Name 'Bianca Bravo'
        (Get-Item -LiteralPath $old).LastWriteTimeUtc = [datetime]::new(2026, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
        & $script:xlsPath -OutputFolder $out *> $null
        Get-RunWorkbookName -Folder $out | Should -BeExactly 'Bianca Bravo'
    }

    It 'stops and names the expected file when the given workbook does not exist, and writes nothing' {
        $out = Join-Path $TestDrive 'xls-missing'
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        New-RunWorkbook -Path (Join-Path $out "M365_LicenseOptimization_$($script:stampB).xlsx") -Name 'Bianca Bravo'
        $missing = Join-Path $out "M365_LicenseOptimization_$($script:stampA).xlsx"
        { & $script:xlsPath -OutputFolder $out -SourceXlsx $missing *> $null } | Should -Throw "*$(Split-Path $missing -Leaf)*"
        @(Get-ChildItem -LiteralPath $out -Filter '*LicenseAssessment*').Count | Should -Be 0
    }

    It 'refuses an empty workbook path instead of falling back to the newest' {
        $out = Join-Path $TestDrive 'xls-empty'
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        New-RunWorkbook -Path (Join-Path $out "M365_LicenseOptimization_$($script:stampB).xlsx") -Name 'Bianca Bravo'
        { & $script:xlsPath -OutputFolder $out -SourceXlsx '' *> $null } | Should -Throw
        @(Get-ChildItem -LiteralPath $out -Filter '*LicenseAssessment*').Count | Should -Be 0
    }
}

Describe 'Run companions -- the workbook rebuilt by hand (MakeXLS)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        Import-Module ImportExcel -DisableNameChecking -Force
        $script:makeXlsPath = Join-Path $script:repo 'postprocess\M365-MakeXLS.ps1'
        # Every cell of every sheet as text, and the sheet names.
        function script:Read-RunWorkbook {
            param([string]$Path)
            # Open-ExcelPackage on a missing file only warns and then aborts the whole run: fail the one test instead.
            if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "no workbook was written at $Path" }
            $package = Open-ExcelPackage -Path $Path
            try {
                $sheets = @($package.Workbook.Worksheets | ForEach-Object { $_.Name })
                $cells = foreach ($sheet in $package.Workbook.Worksheets) {
                    if (-not $sheet.Dimension) { continue }
                    for ($r = 1; $r -le $sheet.Dimension.End.Row; $r++) {
                        for ($c = 1; $c -le $sheet.Dimension.End.Column; $c++) { "$($sheet.Cells[$r, $c].Value)" }
                    }
                }
                return @{ Sheets = $sheets; Text = (@($cells) -join ' | ') }
            }
            finally { Close-ExcelPackage $package -NoSave }
        }
    }

    It 'reads the newest report''s own run: no groups, summary, inventory or service plans of another run or a decoy' {
        # Run A is newest and has no group licensing; only the older run B wrote groups, inventory and service-plan CSVs.
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'make-own') -Newest 'A' -AParts @('Summary')
        & $script:makeXlsPath -OutputFolder $run.Root *> $null
        $book = Read-RunWorkbook -Path (Join-Path $run.Root "M365_LicenseOptimization_$($script:stampA).xlsx")
        (Get-ForeignMarker -Text $book.Text) | Should -BeNullOrEmpty -Because 'the workbook belongs to run A'
        $book.Text | Should -BeLike '*Alice Alpha*'
        $book.Sheets | Should -Not -Contain 'Group Licensing' -Because 'run A wrote no groups CSV'
        $book.Sheets | Should -Not -Contain 'SKU Inventory' -Because 'run A wrote no inventory CSV'
        $book.Sheets | Should -Not -Contain 'Service Plans' -Because 'run A wrote no service-plan CSV'
    }

    It 'includes the inventory, groups and service plans the selected run did write' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'make-sku') -Newest 'A' -AParts @('Summary', 'Sku', 'Plans', 'Groups')
        & $script:makeXlsPath -OutputFolder $run.Root *> $null
        $book = Read-RunWorkbook -Path (Join-Path $run.Root "M365_LicenseOptimization_$($script:stampA).xlsx")
        (Get-ForeignMarker -Text $book.Text) | Should -BeNullOrEmpty
        $book.Sheets | Should -Contain 'SKU Inventory'
        $book.Sheets | Should -Contain 'Group Licensing'
        $book.Sheets | Should -Contain 'Service Plans'
        $book.Text | Should -BeLike '*Alpha Suite*'
        $book.Text | Should -BeLike '*Alpha Only Group*'
    }

    It 'stops and names the expected executive summary instead of borrowing another run''s' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'make-no-summary') -Newest 'A' -AParts @()
        { & $script:makeXlsPath -OutputFolder $run.Root *> $null } | Should -Throw "*M365_ExecutiveSummary_$($script:stampA).csv*"
        @(Get-ChildItem -LiteralPath $run.Root -Filter '*.xlsx' -File).Count | Should -Be 0
    }

    It 'does not take a newer renamed copy as the report' {
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'make-demo') -Newest 'A' -AParts @('Summary')
        $copy = Join-Path $run.Root "M365_LicenseOptimization_$($script:stampB)_DEMO.csv"
        Copy-Item -LiteralPath $run.ReportB -Destination $copy
        (Get-Item -LiteralPath $copy).LastWriteTimeUtc = [datetime]::new(2026, 6, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
        & $script:makeXlsPath -OutputFolder $run.Root *> $null
        $book = Read-RunWorkbook -Path (Join-Path $run.Root "M365_LicenseOptimization_$($script:stampA).xlsx")
        (Get-ForeignMarker -Text $book.Text) | Should -BeNullOrEmpty
    }
}

Describe 'Run companions -- the Secure profile publishes the selected run only' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        Import-Module (Join-Path $script:repo 'modules\SecureReports.psm1') -Force
        Import-Module ImportExcel -DisableNameChecking -Force
        $savedProfile = $env:LOA_OUTPUT_PROFILE
        $env:LOA_OUTPUT_PROFILE = 'Secure'
        try {
            $context = New-LoaSecureOutputContext -OutputFolder (Join-Path $TestDrive 'secure') -ScriptRoot $script:repo
            # Run B's files, all newer, in the same private working folder.
            $run = New-TwoRunFolder -Root $context.OutputFolder -Newest 'B' -AParts @('Summary')
            foreach ($pair in @(@($script:stampA, 'Alice Alpha'), @($script:stampB, 'Bianca Bravo'))) {
                @([PSCustomObject]@{ 'User Principal Name' = "$($pair[0])@example.invalid"; 'Display Name' = $pair[1]; 'Assessment Category' = 'Disabled Account'; 'All Tags' = 'DISABLED_ACCOUNT'; 'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = 400 }) |
                    Export-Excel -Path (Join-Path $context.OutputFolder "M365_LicenseOptimization_$($pair[0]).xlsx") -WorksheetName 'User Report'
            }
            (Get-Item -LiteralPath (Join-Path $context.OutputFolder "M365_LicenseOptimization_$($script:stampA).xlsx")).LastWriteTimeUtc = [datetime]::new(2026, 1, 1, 0, 0, 0, [System.DateTimeKind]::Utc)
            Invoke-LoaSecureReports -Context $context -ScriptRoot $script:repo -Timestamp $script:stampA -MainCsvPath $run.ReportA -TenantDisplayName 'Alpha Tenant' *> $null
            $script:secureErrors = @($context.Errors)
            $script:secureFiles = @(Get-ChildItem -LiteralPath $context.DeliverablesFolder -File)
            $script:secureText = @{}
            foreach ($file in $script:secureFiles) {
                $script:secureText[$file.Name] = if ($file.Extension -eq '.xlsx') { (Import-Excel -Path $file.FullName -WorksheetName 'User Report' | ConvertTo-Csv) -join "`n" } else { Get-Content -LiteralPath $file.FullName -Raw -Encoding UTF8 }
            }
        }
        finally { $env:LOA_OUTPUT_PROFILE = $savedProfile }
    }

    It 'delivers all three reports without an error' {
        $script:secureErrors | Should -BeNullOrEmpty
        $script:secureFiles.Count | Should -Be 3
    }

    It 'carries nothing of the other run in any deliverable' {
        foreach ($name in $script:secureText.Keys) {
            (Get-ForeignMarker -Text $script:secureText[$name]) | Should -BeNullOrEmpty -Because "$name belongs to run A"
            $script:secureText[$name] | Should -BeLike '*Alice Alpha*' -Because "$name was built from run A"
        }
    }
}

Describe 'Run companions -- MemoryV1 runtime resolves the same way' {
    BeforeAll {
        $runtime = Join-Path $TestDrive 'memory-runtime'
        $null = & (Join-Path $script:repo 'tools\Export-LoaRuntime.ps1') -SourceRoot $script:repo -OutputDirectory $runtime -Mode Memory
        $run = New-TwoRunFolder -Root (Join-Path $TestDrive 'memory-run') -Newest 'B' -AParts @('Summary')
        $script:memOut = Join-Path $TestDrive 'memory-out'
        New-Item -ItemType Directory -Path $script:memOut -Force | Out-Null
        $probe = Join-Path $TestDrive 'memory-probe.ps1'
        @'
param($Runtime, $Report, $Out)
$ErrorActionPreference = 'Stop'
$env:LOA_RUNTIME_HOST = 'MemoryV1'
$global:LoaMemoryRoot = $Runtime
$global:LoaMemoryModuleRoot = Join-Path $Runtime 'modules'
$global:LoaMemoryPostprocessRoot = Join-Path $Runtime 'postprocess'
$global:LoaMemoryToolsRoot = Join-Path $Runtime 'tools'
$global:LoaMemoryScenarioRoot = Join-Path $Runtime 'scenarios'
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Runtime 'modules/Classes.psm1'))))
$global:LoaMemoryImports = [System.Collections.Generic.List[string]]::new()
function global:Import-LoaMemoryModule {
    param($Name)
    $leaf = [IO.Path]::GetFileNameWithoutExtension($Name)
    $global:LoaMemoryImports.Add($leaf)
    if (Get-Module -Name $leaf) { return }
    New-Module -Name $leaf -ScriptBlock ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $global:LoaMemoryRoot $Name)))) | Import-Module -Global -DisableNameChecking
}
$heatmap = [scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Runtime 'postprocess/M365-Heatmap.ps1')))
& $heatmap -ReportCsv $Report -HtmlOutput (Join-Path $Out 'heatmap.html') *> $null
$plan = [scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Runtime 'postprocess/M365-RemediationPlan.ps1')))
& $plan -ReportCsv $Report -OutputFolder $Out *> $null
'imports=' + ($global:LoaMemoryImports -join ';')
'@ | Set-Content -LiteralPath $probe -Encoding utf8
        $script:memLog = (& pwsh -NoProfile -NonInteractive -File $probe $runtime $run.ReportA $script:memOut 2>&1) -join "`n"
        $script:memExit = $LASTEXITCODE
    }

    It 'runs both renderers from the memory host' {
        $script:memExit | Should -Be 0 -Because $script:memLog
        $script:memLog | Should -Match 'imports=[^\n]*Helpers'
        Test-Path -LiteralPath (Join-Path $script:memOut 'heatmap.html') | Should -BeTrue -Because $script:memLog
        Test-Path -LiteralPath (Join-Path $script:memOut "M365_RemediationPlan_$($script:stampA).html") | Should -BeTrue -Because $script:memLog
    }

    It 'binds both reports to the selected run' {
        foreach ($name in @('heatmap.html', "M365_RemediationPlan_$($script:stampA).html")) {
            $text = Get-Content -LiteralPath (Join-Path $script:memOut $name) -Raw -Encoding UTF8
            (Get-ForeignMarker -Text $text) | Should -BeNullOrEmpty -Because "$name belongs to run A"
            $text | Should -BeLike '*Alpha Tenant*'
        }
    }
}

Describe 'Run companions -- the Standard orchestration passes the selected run to every post-processor' {
    BeforeAll {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:repo 'Invoke-M365LOA.ps1'), [ref]$null, [ref]$errors)
        @($errors).Count | Should -Be 0
        $dispatch = @($ast.FindAll({
                    param($n)
                    $n -is [System.Management.Automation.Language.IfStatementAst] -and
                    $n.Clauses[0].Item1.Extent.Text -eq '$OutputProfile -eq ''Secure''' -and
                    $n.Clauses[0].Item2.Extent.Text -match 'Invoke-LoaSecureReports' }, $true))
        $dispatch.Count | Should -Be 1
        $styleParameter=($ast.ParamBlock.Parameters | Where-Object { $_.Name.VariablePath.UserPath -eq 'WordStyle' }).Extent.Text
        $styleAssignment=$ast.Find({ param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$_reportView.Public.WordStyle'
        },$true).Extent.Text
        $body = $dispatch[0].ElseClause.Extent.Text
        $block = $body.Substring(1, $body.Length - 2)

        # Each stub declares the SHIPPED script's own parameters, so an argument the real script would refuse fails here too.
        function script:Invoke-StandardDispatch {
            param([string]$Name, [switch]$NoSummaryCsv, [switch]$NoWorkbook, [switch]$FailWord)
            $root = Join-Path $TestDrive $Name
            $out = Join-Path $root 'out'
            New-Item -ItemType Directory -Path (Join-Path $root 'postprocess'), $out -Force | Out-Null
            foreach ($leaf in 'M365-Heatmap', 'M365-SummaryXLS', 'M365-AssessmentDoc', 'M365-RemediationPlan', 'M365-RemediationDoc') {
                $parseErrors = $null
                $real = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:repo "postprocess\$leaf.ps1"), [ref]$null, [ref]$parseErrors)
                if (@($parseErrors).Count) { throw "$leaf does not parse" }
                Set-Content -LiteralPath (Join-Path $root "postprocess\$leaf.ps1") -Value @(
                    '[CmdletBinding()]'
                    $real.ParamBlock.Extent.Text
                    '$name = [IO.Path]::GetFileNameWithoutExtension($PSCommandPath)'
                    'Set-Content -LiteralPath (Join-Path $OutputFolder "$name.marker") -Value "test"'
                    'if ($FailWord -and $name -eq "M365-AssessmentDoc") { throw "fixture Word failure" }'
                    '$PSBoundParameters | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $PSScriptRoot ([IO.Path]::GetFileNameWithoutExtension($PSCommandPath) + ''.bound.json''))'
                )
            }
            $mainCsv = Join-Path $out "M365_LicenseOptimization_$($script:stampA).csv"
            Set-Content -LiteralPath $mainCsv -Value 'x'
            if (!$NoWorkbook) {
                Set-Content -LiteralPath (Join-Path $out "M365_LicenseOptimization_$($script:stampA).xlsx") -Value 'fixture'
            }
            if (-not $NoSummaryCsv) { Set-Content -LiteralPath (Join-Path $out "M365_ExecutiveSummary_$($script:stampA).csv") -Value 'x' }
            $harness = Join-Path $root 'harness.ps1'
            Set-Content -LiteralPath $harness -Value @(
                "param(`$OutputFolder, `$ts, `$mainCsvPath, $styleParameter)"
                '$ReportPeriod = ''D90''; $NoHeatmap = $false; $tenantDisplayName = ''Alpha Tenant'''
                '$AssessmentTextMode = ''Reviewed'''
                '$standardWordErrors = [System.Collections.Generic.List[string]]::new()'
                'function Write-Log { param($Message, $Level, $ErrorRecord) }'
                '$_reportView=@{Facts=@{Run=$ts};Public=@{}}'
                $styleAssignment
                '$_reportArgs=@{ReportSnapshot=$_reportView}'
                '$publicationErrors = [System.Collections.Generic.List[string]]::new()'
                'if ($NoWorkbook) { function Import-Module { throw "Unexpected Excel dependency" } }'
                'function Assert-LoaReportSet {'
                '    param($Folder,$FailedReports)'
                '    $files=@{}'
                '    foreach ($f in Get-ChildItem -LiteralPath $Folder -Filter "*.marker") {'
                '        if ($f.BaseName -eq "M365-AssessmentDoc" -and "AssessmentReport" -in $FailedReports) { continue }'
                '        $files[$f.Name]=$f.FullName'
                '    }'
                '    $files'
                '}'
                'function Add-LoaReportWorkbookView {}'
                'function Open-ExcelPackage { $book=[pscustomobject]@{}; $book | Add-Member ScriptMethod Save {}; $book | Add-Member ScriptMethod Dispose {}; $book }'
                $block
                '$standardWordErrors'
            )
            $wordErrors = @(& $harness -OutputFolder $out -ts $script:stampA -mainCsvPath $mainCsv 6>$null 3>$null)
            $bound = @{}
            foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root 'postprocess') -Filter '*.bound.json') {
                $bound[($file.Name -replace '\.bound\.json$', '')] = Get-Content -LiteralPath $file.FullName -Raw | ConvertFrom-Json -AsHashtable
            }
            $stage=$bound['M365-Heatmap'].OutputFolder
            (Split-Path -Parent $stage) | Should -BeExactly $out
            (Split-Path -Leaf $stage) | Should -Match '^\.reports-[0-9a-f]{32}$'
            Test-Path -LiteralPath $stage | Should -BeFalse
            foreach ($binding in $bound.Values) {
                $binding.OutputFolder | Should -BeExactly $stage
                $binding.ReportSnapshot.Facts.Run | Should -BeExactly $script:stampA
            }
            return @{ Out = $stage; MainCsv = (Join-Path $stage (Split-Path -Leaf $mainCsv)); Bound = $bound; WordErrors = $wordErrors; Published = @(Get-ChildItem $out -Filter "*.marker").BaseName }
        }
        $script:full = Invoke-StandardDispatch -Name 'dispatch-full'
        $script:failedWord = Invoke-StandardDispatch -Name 'dispatch-word' -FailWord
        $script:missingExcel = Invoke-StandardDispatch -Name 'dispatch-excel' -NoWorkbook
        $script:noSummary = Invoke-StandardDispatch -Name 'dispatch-no-summary' -NoSummaryCsv
    }

    It 'keeps the other four reports after a Word failure, excluding the partial file' {
        $script:failedWord.WordErrors | Should -Match 'fixture Word failure'
        $script:failedWord.Published.Count | Should -Be 4
        $script:failedWord.Published | Should -Not -Contain 'M365-AssessmentDoc'
    }

    It 'does not require ImportExcel to publish the four non-Excel reports' {
        $script:missingExcel.WordErrors | Should -BeNullOrEmpty
        $script:missingExcel.Published.Count | Should -Be 4
        $script:missingExcel.Published | Should -Not -Contain 'M365-SummaryXLS'
    }

    It 'dispatches all five post-processors without an error' {
        $script:full.Published.Count | Should -Be 5
        $script:full.Bound.Count | Should -Be 5
        foreach ($scriptName in 'M365-AssessmentDoc','M365-RemediationDoc') {
            $script:full.Bound[$scriptName].ReportSnapshot.Public.WordStyle | Should -BeExactly 'Classic'
        }
        $script:full.Bound['M365-RemediationPlan'].AssessmentTextMode | Should -BeExactly 'Reviewed'
        $script:full.Bound['M365-RemediationDoc'].AssessmentTextMode | Should -BeExactly 'Reviewed'
        $script:full.WordErrors | Should -BeNullOrEmpty
    }

    It 'hands <Script> the selected <Parameter>' -ForEach @(
        @{ Script = 'M365-Heatmap'; Parameter = 'ReportCsv'; Kind = 'LicenseOptimization'; Extension = 'csv' }
        @{ Script = 'M365-Heatmap'; Parameter = 'SummaryCsv'; Kind = 'ExecutiveSummary'; Extension = 'csv' }
        @{ Script = 'M365-SummaryXLS'; Parameter = 'SourceXlsx'; Kind = 'LicenseOptimization'; Extension = 'xlsx' }
        @{ Script = 'M365-AssessmentDoc'; Parameter = 'SummaryFile'; Kind = 'OptimizationSummary'; Extension = 'txt' }
        @{ Script = 'M365-RemediationPlan'; Parameter = 'ReportCsv'; Kind = 'LicenseOptimization'; Extension = 'csv' }
        @{ Script = 'M365-RemediationDoc'; Parameter = 'ReportCsv'; Kind = 'LicenseOptimization'; Extension = 'csv' }
    ) {
        $script:full.Bound[$Script][$Parameter] | Should -BeExactly (Join-Path $script:full.Out "M365_${Kind}_$($script:stampA).$Extension")
    }

    It 'passes no summary to the dashboard when the run wrote none' {
        $script:noSummary.Bound['M365-Heatmap'].ContainsKey('SummaryCsv') | Should -BeFalse
        $script:noSummary.Bound['M365-Heatmap']['ReportCsv'] | Should -BeExactly $script:noSummary.MainCsv
    }
}
