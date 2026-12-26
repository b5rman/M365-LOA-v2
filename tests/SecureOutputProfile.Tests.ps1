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

Describe 'Unsupported review capture fails before imports and output' -Tag ReviewContract {
    It 'refuses <_> without creating either directory' -ForEach @('Secure','Environment','Conflict','Memory','Both','Legacy','NoHeatmap','Demo') {
        $mode=$_
        $out="$TestDrive/public"
        $privateRoot="$TestDrive/private"
        $argsForRun=@{OutputFolder=$out;ConsultantReviewRoot=$privateRoot}
        $prior=$env:LOA_OUTPUT_PROFILE,$env:LOA_RUNTIME_HOST
        try {
            $env:LOA_OUTPUT_PROFILE=$null
            $env:LOA_RUNTIME_HOST=$null
            if ($mode -in 'Secure','Both'){ $argsForRun.OutputProfile='Secure' }
            if ($mode -in 'Environment','Both','Conflict'){ $env:LOA_OUTPUT_PROFILE='Secure' }
            if ($mode -eq 'Conflict'){ $argsForRun.OutputProfile='Standard' }
            if ($mode -eq 'Memory'){ $env:LOA_RUNTIME_HOST='MemoryV1' }
            if ($mode -eq 'Demo'){ $env:LOA_RUNTIME_HOST='Demo' }
            if ($mode -eq 'Legacy'){ $argsForRun.AssessmentTextMode='Legacy' }
            if ($mode -eq 'NoHeatmap'){ $argsForRun.NoHeatmap=$true }
            # Isolated entry with no connection module or config, even on regression.
            $null=[IO.Directory]::CreateDirectory("$TestDrive/modules")
            Copy-Item "$repo/modules/Classes.psm1" "$TestDrive/modules"
            Copy-Item "$repo/Invoke-M365LOA.ps1" $TestDrive
            { & "$TestDrive/Invoke-M365LOA.ps1" @argsForRun }|Should -Throw '*Consultant review requires*'
            [string]$env:LOA_OUTPUT_PROFILE | Should -BeExactly $(if($mode -in 'Environment','Both','Conflict'){'Secure'}else{''})
            Test-Path $out | Should -BeFalse
            Test-Path $privateRoot | Should -BeFalse
        } finally { $env:LOA_OUTPUT_PROFILE,$env:LOA_RUNTIME_HOST=$prior }
    }
}

Describe 'Secure review replay after the working files have gone' -Tag SecureReplay {
    BeforeAll {
        . "$PSScriptRoot/ConsultantReview/Fixtures.ps1"
        . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
        Import-Module ImportExcel -RequiredVersion 7.8.10
    }
    AfterEach {
        # File-mode replay loads global renderer dependencies from the disposable
        # product. Unload only these instances, including nested TargetLicense.
        $prefix=[IO.Path]::GetFullPath($TestDrive).TrimEnd('\','/')+[IO.Path]::DirectorySeparatorChar
        $localModules={ Get-Module -All | Where-Object { $_.Path -and $_.Path.StartsWith($prefix,[StringComparison]::OrdinalIgnoreCase) } }
        foreach ($module in @(& $localModules)) {
            Remove-Module -ModuleInfo $module -Force -ErrorAction SilentlyContinue
        }
        @(& $localModules).Count | Should -Be 0
    }
    It 'returns Restricted and exit 2 without a durable dispute on a legacy Secure dependency' {
        $tree=Join-Path $TestDrive 'Earlier'
        $x=Invoke-ReviewCapture $tree -Selector Secure -OptIn
        $folder=$x.Private
        $book=Join-Path $folder 'ConsultantReview.xlsx'
        Test-Path $book|Should -BeFalse
        Import-Module "$tree/product/modules/ConsultantReview.psm1" -DisableNameChecking -Force
        Import-Module "$tree/product/modules/ConsultantReviewWorkbook.psm1" -DisableNameChecking -Force
        # Recreate an earlier unversioned receipt in this disposable fixture.
        $m=Get-Content "$folder/manifest.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String -Depth 40
        $m.Remove('QueueVersion')
        $m|ConvertTo-Json -Depth 40 -Compress|Set-Content "$folder/manifest.json"
        [IO.File]::WriteAllText("$folder/manifest.sha256",(Get-FileHash "$folder/manifest.json").Hash)
        $binding=@{Folder=$folder;Archive=(Join-Path $folder 'archive');RunKey=$m.RunKey}
        $null=Export-LoaReviewWorkbook $binding 0
        Edit-WitnessBook $book {param($sheet)
            Set-WitnessAnswer $sheet 3 Yes
            $sheet.Cells[3,7].Value='2026-12-23'
        }
        $dest=Join-Path $TestDrive 'blocked'
        $blocked=Invoke-LoaConsultantReview Apply $folder -Destination $dest
        $blocked.ExitCode|Should -Be 2
        $blocked.Outcome|Should -BeExactly Restricted
        Test-Path "$folder/disputes"|Should -BeFalse
        Test-Path $dest|Should -BeFalse
        $blocked.Confirmed|Should -Be 0
        $blocked.Open|Should -Be 2
    }
    It 'captures and applies the synthetic three-report set from <_> selection' -ForEach 'Secure','Environment','Both' {
        $tree=Join-Path $TestDrive $_
        $withExclusions=$_ -eq 'Both'
        $x=Invoke-ReviewCapture $tree -Selector $_ -OptIn -Eligible -Exclusions:$withExclusions
        $folder=$x.Private
        Split-Path (Split-Path $folder -Parent) -Parent | Should -Be $tree
        $dest=Join-Path $TestDrive ("Reviewed "+$_)
        $book=Join-Path $folder 'ConsultantReview.xlsx'
        $m=Get-Content "$folder/manifest.json" -Raw|ConvertFrom-Json -AsHashtable
        $m.Profile|Should -BeExactly Secure
        if ($withExclusions) {
            $m.Attempted|Should -Be 10
            $m.Skipped|Should -Be 2
            $m.Exclusions.Deleted|Should -Be 1
            $m.Exclusions.ReportOnly|Should -Be 1
            $m.Exclusions.Directory|Should -Be 8
        }
        @(Get-ChildItem "$folder/archive" -File).Count|Should -Be @($m.Files.Values|Where-Object {$_}).Count
        @(Get-ChildItem "$folder/archive/*.docx").Count|Should -Be 0
        $before=(Get-FileHash "$($x.Reports)/*").Hash
        [IO.Directory]::Move($x.Working,"$($x.Working)-isolated")
        Import-Module "$tree/product/modules/ConsultantReview.psm1" -DisableNameChecking -Force
        foreach ($name in $m.Files.Keys) {
            $inputFile="$folder/archive/$name"
            if ($m.Files[$name]) {
                [IO.File]::Move($inputFile,"$inputFile.absent")
                try { (Invoke-LoaConsultantReview Validate $folder).ExitCode|Should -Be 1 }
                finally { [IO.File]::Move("$inputFile.absent",$inputFile) }
            } else {
                [IO.File]::WriteAllText($inputFile,'unexpected')
                try { (Invoke-LoaConsultantReview Validate $folder).ExitCode|Should -Be 1 }
                finally { [IO.File]::Delete($inputFile) }
            }
        }
        $queue=Get-LoaReviewQuestions $m
        $queue.Questions.Count|Should -Be 1
        $queue.Questions[0].Rule|Should -BeExactly Plan2Need
        # One unissued dependency and one pending question both remain open on a rejected preview.
        Edit-WitnessBook $book {param($sheet) $sheet.Cells[3,12].Value='Changed circumstances'}
        $blocked=Invoke-LoaConsultantReview Validate $folder
        $blocked.Outcome|Should -BeExactly Reconcile
        $blocked.Open|Should -Be 2
        Test-Path "$folder/disputes"|Should -BeFalse
        Edit-WitnessBook $book {param($q)
            $q.Cells[3,16].Value|Should -BeExactly $queue.Questions[0].QuestionKey
            Set-WitnessAnswer $q 3 'No'
            $q.Cells[3,7].Value='2026-12-23'
            $q.Cells[3,11].Value='private-canary'
        }
        (Invoke-LoaConsultantReview Validate $folder).Outcome|Should -BeExactly Validated
        Test-Path $dest|Should -BeFalse
        $result=Invoke-LoaConsultantReview Apply $folder -Destination $dest
        $result.Outcome|Should -BeExactly Published
        Split-Path $result.Target -Leaf|Should -BeExactly deliverables
        $files=@(Get-ChildItem -LiteralPath $result.Target -Force)
        $files.Name|Sort-Object|Should -Be @(Get-ChildItem $x.Reports -Name|Sort-Object)
        (Get-Content "$($result.Target)/*Heatmap*.html" -Raw)|Should -Match 'SharePoint Plan 2 features are no longer needed'
        (Invoke-LoaConsultantReview Apply $folder -Destination $dest).Outcome|Should -BeExactly Unchanged
        Edit-WitnessBook $book {param($q)
            foreach ($col in 5,7,9,10,11,12) { $q.Cells[3,$col].Value='' }
            $q.Cells[3,6].Value='Pending'
        }
        (Invoke-LoaConsultantReview Validate $folder).Outcome|Should -BeExactly Validated
        (Invoke-LoaConsultantReview Apply $folder -Destination $dest).ExitCode|Should -Be 1
        (Get-FileHash "$($x.Reports)/*").Hash|Should -Be $before
        @(Get-ChildItem $dest -Directory).Count|Should -Be 1
    }
}
