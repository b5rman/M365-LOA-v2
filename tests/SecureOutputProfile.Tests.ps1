BeforeAll {
    $repo=Split-Path -Parent $PSScriptRoot
    Import-Module (Join-Path $repo 'modules/Helpers.psm1') -Force
    Import-Module (Join-Path $repo 'modules/SecureReports.psm1') -Force
    function New-SecureReportFixture([string]$Name) {
        $source=Join-Path $TestDrive ($Name+'-source')
        [void][IO.Directory]::CreateDirectory((Join-Path $source 'postprocess'))
        @'
param($OutputFolder,$ReportCsv,$SummaryCsv,$HtmlOutput,$ReportPeriod)
[IO.File]::WriteAllText($HtmlOutput,'heatmap')
'@ | Set-Content (Join-Path $source 'postprocess/M365-Heatmap.ps1')
        @'
param($OutputFolder,$SourceXlsx)
if($SourceXlsx -ne (Join-Path $OutputFolder 'M365_LicenseOptimization_fixture.xlsx')){throw "unexpected source workbook '$SourceXlsx'"}
[IO.File]::WriteAllText((Join-Path $OutputFolder 'M365_LicenseAssessment_fixture.xlsx'),'workbook')
'@ | Set-Content (Join-Path $source 'postprocess/M365-SummaryXLS.ps1')
        @'
param($OutputFolder,$ReportCsv,$TenantName)
[IO.File]::WriteAllText((Join-Path $OutputFolder 'M365_RemediationPlan_fixture.html'),'remediation')
'@ | Set-Content (Join-Path $source 'postprocess/M365-RemediationPlan.ps1')
        $context=New-LoaSecureOutputContext -OutputFolder (Join-Path $TestDrive ($Name+'-output')) -ScriptRoot $source
        [IO.File]::WriteAllText((Join-Path $context.OutputFolder 'M365_LicenseOptimization_fixture.xlsx'),'working workbook')
        [IO.File]::WriteAllText((Join-Path $context.OutputFolder 'M365_LicenseOptimization_fixture.csv'),'UPN')
        @{Source=$source;Context=$context}
    }
    function Invoke-FixtureReports($Fixture,[switch]$NoHeatmap) {
        Invoke-LoaSecureReports -Context $Fixture.Context -ScriptRoot $Fixture.Source -Timestamp 'fixture' -MainCsvPath (Join-Path $Fixture.Context.OutputFolder 'M365_LicenseOptimization_fixture.csv') -TenantDisplayName 'Fixture' -ReportPeriod D90 -NoHeatmap:$NoHeatmap
    }
}
Describe 'Secure output profile' {
    It 'keeps working data separate and promotes exactly three completed reports by default' {
        $f=New-SecureReportFixture 'success'
        Invoke-FixtureReports $f
        $f.Context.Errors.Count | Should -Be 0
        @(Get-ChildItem $f.Context.DeliverablesFolder -File).Count | Should -Be 3
        Test-Path (Join-Path $f.Context.OutputFolder 'M365_LicenseOptimization_fixture.csv') | Should -BeTrue
        Test-Path (Join-Path $f.Context.DeliverablesFolder 'M365_LicenseOptimization_fixture.csv') | Should -BeFalse
    }
    It 'honors NoHeatmap without calling the renderer' {
        $f=New-SecureReportFixture 'no-heatmap'
        'throw "heatmap must not execute"' | Set-Content (Join-Path $f.Source 'postprocess/M365-Heatmap.ps1')
        Invoke-FixtureReports $f -NoHeatmap
        $f.Context.Errors.Count | Should -Be 0
        @(Get-ChildItem $f.Context.DeliverablesFolder -File).Count | Should -Be 2
    }
    It 'retains other reports and records an empty failed render without promoting it' {
        $f=New-SecureReportFixture 'partial'
        'param($OutputFolder,$ReportCsv,$SummaryCsv,$HtmlOutput,$ReportPeriod); [IO.File]::WriteAllText($HtmlOutput,"")' | Set-Content (Join-Path $f.Source 'postprocess/M365-Heatmap.ps1')
        Invoke-FixtureReports $f -WarningAction SilentlyContinue
        $f.Context.Errors.Count | Should -Be 1
        $f.Context.Errors[0] | Should -Match 'Heatmap'
        @(Get-ChildItem $f.Context.DeliverablesFolder -File).Count | Should -Be 2
        Test-Path (Join-Path $f.Context.DeliverablesFolder 'M365_OptimizationHeatmap_fixture.html') | Should -BeFalse
    }
    It 'uses a unique run directory for repeated assessments' {
        $f=New-SecureReportFixture 'unique'
        $again=New-LoaSecureOutputContext -OutputFolder (Split-Path (Split-Path $f.Context.OutputFolder -Parent) -Parent) -ScriptRoot $f.Source
        $again.OutputFolder | Should -Not -Be $f.Context.OutputFolder
    }
    It 'checks all renderers before creating output directories' {
        $source=Join-Path $TestDrive 'incomplete-source';[void][IO.Directory]::CreateDirectory($source)
        $output=Join-Path $TestDrive 'incomplete-output'
        {New-LoaSecureOutputContext -OutputFolder $output -ScriptRoot $source} | Should -Throw '*incomplete*'
        Test-Path $output | Should -BeFalse
    }
}

Describe 'Memory host resource hooks' {
    BeforeAll {
        Import-Module (Join-Path $repo 'modules/ScenarioEngine.psm1') -Force -DisableNameChecking
        $savedRuntimeHost=$env:LOA_RUNTIME_HOST
        function global:Get-LoaMemoryScenarioFiles {
            [pscustomobject]@{Name='010-Embedded.ps1';FullName='scenarios/010-Embedded.ps1'}
        }
        function global:Get-LoaMemoryScript {
            param($Name)
            if($Name -ne 'scenarios/010-Embedded.ps1'){throw 'Unexpected logical path'}
            [scriptblock]::Create("@{Tag='EMBEDDED';Category='Embedded';Tier=1;Confidence='High';Priority=10;Evaluate={param("+'$ctx'+")}}")
        }
    }
    AfterAll {
        $env:LOA_RUNTIME_HOST=$savedRuntimeHost
        Remove-Item Function:\Get-LoaMemoryScenarioFiles,Function:\Get-LoaMemoryScript -ErrorAction SilentlyContinue
    }
    It 'loads scenarios from the host without requiring a physical script directory' {
        $env:LOA_RUNTIME_HOST='MemoryV1'
        $rows=@(Import-Scenarios -Path (Join-Path $TestDrive 'no-script-files'))
        $rows.Count | Should -Be 1
        $rows[0].Tag | Should -Be 'EMBEDDED'
        $rows[0]._SourceFile | Should -Be '010-Embedded.ps1'
    }
    It 'retains filesystem failure outside the registered memory host mode' {
        $env:LOA_RUNTIME_HOST=$null
        {Import-Scenarios -Path (Join-Path $TestDrive 'no-script-files')} | Should -Throw '*directory*'
    }
}

Describe 'Entry profile defaults and lifetime' {
    BeforeAll {
        $probe=Join-Path $TestDrive 'entry-profile-probe.ps1'
        @'
param($Entry,$Profile,$Wait)
$env:LOA_OUTPUT_PROFILE='prior-value'
$env:LOA_DISTRIBUTION_ROOT='C:\distribution path'
$global:captured=$null
function global:Import-Module {
    param($Name,[switch]$Force,[switch]$DisableNameChecking)
    $global:captured=@{
        Profile=$env:LOA_OUTPUT_PROFILE
        Wait=(Get-Variable AuditLogWaitMinutes -Scope 1 -ValueOnly)
        Output=(Get-Variable OutputFolder -Scope 1 -ValueOnly)
    }
    throw 'Synthetic stop before authentication'
}
$argsForEntry=@{}
if($Profile){$argsForEntry.OutputProfile=$Profile}
if($Wait){$argsForEntry.AuditLogWaitMinutes=[int]$Wait}
try { & $Entry @argsForEntry } catch {}
@{Captured=$global:captured;Restored=$env:LOA_OUTPUT_PROFILE} | ConvertTo-Json -Depth 5 -Compress
'@ | Set-Content -LiteralPath $probe -Encoding utf8
    }
    It 'keeps Standard as default and restores an inherited environment value after failure' {
        $result=(& pwsh -NoProfile -File $probe (Join-Path $repo 'Invoke-M365LOA.ps1') '' '') | ConvertFrom-Json
        $result.Captured.Profile | Should -Be 'Standard'
        $result.Captured.Wait | Should -Be 90
        $result.Restored | Should -Be 'prior-value'
        $explicit=(& pwsh -NoProfile -File $probe (Join-Path $repo 'Invoke-M365LOA.ps1') 'Standard' '30') | ConvertFrom-Json
        $explicit.Captured.Wait | Should -Be 30
    }
    It 'uses Secure defaults without overriding explicit wait minutes' {
        $result=(& pwsh -NoProfile -File $probe (Join-Path $repo 'Invoke-M365LOA.ps1') 'Secure' '') | ConvertFrom-Json
        $result.Captured.Profile | Should -Be 'Secure'
        $result.Captured.Wait | Should -Be 90
        $result.Captured.Output | Should -Be 'C:\distribution path\output'
        $result.Restored | Should -Be 'prior-value'
        $explicit=(& pwsh -NoProfile -File $probe (Join-Path $repo 'Invoke-M365LOA.ps1') 'Secure' '30') | ConvertFrom-Json
        $explicit.Captured.Wait | Should -Be 30
    }
}



Describe 'Secure narrative suppression' {
    It 'does not create the unused Word narrative in Secure mode' {
        $saved=$env:LOA_OUTPUT_PROFILE
        try {
            $env:LOA_OUTPUT_PROFILE='Secure'
            Import-Module (Join-Path $repo 'modules/SummaryEngine.psm1') -Force
            $folder=Join-Path $TestDrive 'unused-narrative'
            Export-OptimizationSummaryText -UserRows @([pscustomobject]@{UPN='fixture'}) -SummaryRows @([pscustomobject]@{Category='fixture'}) -OutputFolder $folder
            Test-Path -LiteralPath $folder | Should -BeFalse
        } finally {$env:LOA_OUTPUT_PROFILE=$saved}
    }
}
