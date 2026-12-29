BeforeAll {
    $repo=Split-Path -Parent $PSScriptRoot
    $exporter=Join-Path $repo 'tools/Export-LoaRuntime.ps1'
    function New-RuntimeFixture([string]$Name) {
        $root=Join-Path $TestDrive $Name
        $contract=@{
            schemaVersion=1;memorySourceVersion=1;profiles=@('Standard','Secure')
            entryPoints=@{audit='Invoke-M365LOA.ps1';auditLogProbe='tools/Invoke-AuditLogProbe.ps1'}
            classSource='modules/Classes.psm1';moduleDirectory='modules';scenarioDirectory='scenarios'
            moduleFiles=@('modules/Classes.psm1','modules/Consumer.psm1');scenarioFiles=@('scenarios/010-Fake.ps1')
            memoryTestFiles=@('tests/Classes.Tests.ps1','tests/Scenarios.Tests.ps1','tests/ScenarioEngine.Tests.ps1')
            reportScripts=@('postprocess/M365-Heatmap.ps1','postprocess/M365-SummaryXLS.ps1','postprocess/M365-RemediationPlan.ps1')
            dataFiles=@('data/LOA_RulePack_M365.json')
            testModules=@{Pester='5.7.1';'Microsoft.Graph.Authentication'='2.36.1';'Microsoft.Graph.Identity.DirectoryManagement'='2.36.1';ImportExcel='7.8.10'}
        }
        foreach($name in @($contract.entryPoints.Values)+$contract.reportScripts+$contract.dataFiles+$contract.memoryTestFiles+@('modules/Classes.psm1','modules/Consumer.psm1','scenarios/010-Fake.ps1')){
            $target=Join-Path $root $name;[void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
            [IO.File]::WriteAllText($target,"# fixture $name")
        }
        [IO.File]::WriteAllText((Join-Path $root 'modules/Classes.psm1'),'class RuntimeContractFixture { [string]$Name = "shared" }')
        [IO.File]::WriteAllText((Join-Path $root 'modules/Consumer.psm1'),@'
using module ./Classes.psm1
# $PSScriptRoot in comments must remain untouched.
function Get-RootFixture {
    [pscustomobject]@{Root=$PSScriptRoot;Expanded="${PSScriptRoot}suffix";Literal='$PSScriptRoot';Shared=[RuntimeContractFixture]::new().Name}
}
Export-ModuleMember -Function Get-RootFixture
'@)
        [IO.File]::WriteAllText((Join-Path $root 'Invoke-M365LOA.ps1'),("using module ./modules/Classes.psm1","param()","'normal source'" -join [Environment]::NewLine))
        $manifest=Join-Path $root 'packaging/loa-runtime-contract.json'
        [void][IO.Directory]::CreateDirectory((Split-Path -Parent $manifest))
        $contract | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $manifest -Encoding utf8
        @{Root=$root;Contract=$contract;Manifest=$manifest}
    }
    function Save-RuntimeContract($Fixture) {$Fixture.Contract | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $Fixture.Manifest -Encoding utf8}
}
Describe 'Source-owned runtime packaging contract' {
    It 'exports disk bytes exactly and ignores unrelated developer tools' {
        $f=New-RuntimeFixture 'disk';$dest=Join-Path $TestDrive 'disk-export'
        [IO.File]::WriteAllText((Join-Path $f.Root 'tools/NewDeveloperProbe.ps1'),'throw "must not ship"')
        $row=(& $exporter -SourceRoot $f.Root -OutputDirectory $dest -Mode Disk) | ConvertFrom-Json -AsHashtable
        $row.schemaVersion | Should -Be 1;$row.mode | Should -Be 'Disk';$row.scenarioCount | Should -Be 1
        $row.files.ContainsKey('tools/NewDeveloperProbe.ps1') | Should -BeFalse
        $row.files.ContainsKey('packaging/loa-runtime-contract.json') | Should -BeFalse
        foreach($name in $row.files.Keys){(Get-FileHash -LiteralPath (Join-Path $f.Root $name)).Hash | Should -Be (Get-FileHash -LiteralPath (Join-Path $dest $name)).Hash}
    }
    It 'loads memory code with shared classes and stable roots inside nested module functions' {
        $f=New-RuntimeFixture 'memory';$dest=Join-Path $TestDrive 'memory-export'
        $null=& $exporter -SourceRoot $f.Root -OutputDirectory $dest -Mode Memory
        (Get-Content -LiteralPath (Join-Path $dest 'modules/Consumer.psm1') -Raw) | Should -Match '\# \$PSScriptRoot in comments'
        $probe=Join-Path $TestDrive 'memory-probe.ps1'
        @'
param($Root)
$global:LoaMemoryModuleRoot='C:\synthetic runtime\modules'
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Root 'modules/Classes.psm1'))))
$module=New-Module -Name RuntimeConsumer -ScriptBlock ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $Root 'modules/Consumer.psm1'))))
$module | Import-Module
Get-RootFixture | ConvertTo-Json -Compress
'@ | Set-Content -LiteralPath $probe -Encoding utf8
        $actual=(& pwsh -NoProfile -File $probe $dest) | ConvertFrom-Json
        $LASTEXITCODE | Should -Be 0
        $actual.Root | Should -Be 'C:\synthetic runtime\modules'
        $actual.Expanded | Should -Be 'C:\synthetic runtime\modulessuffix'
        $actual.Literal | Should -Be '$PSScriptRoot';$actual.Shared | Should -Be 'shared'
    }
    It 'accepts an external contract for a runtime-only snapshot' {
        $f=New-RuntimeFixture 'external';$manifest=Join-Path $TestDrive 'external.json'
        Move-Item -LiteralPath $f.Manifest -Destination $manifest
        $row=(& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'external-export') -Mode Disk -ContractPath $manifest) | ConvertFrom-Json
        $row.scenarioCount | Should -Be 1
    }
    It 'rejects unsupported schema before writing' {
        $f=New-RuntimeFixture 'schema';$f.Contract.schemaVersion=3;Save-RuntimeContract $f
        $dest=Join-Path $TestDrive 'schema-export'
        {& $exporter -SourceRoot $f.Root -OutputDirectory $dest -Mode Disk} | Should -Throw '*contract*'
        Test-Path $dest | Should -BeFalse
    }
    It 'rejects parent traversal in assets' {
        $f=New-RuntimeFixture 'traversal';$f.Contract.dataFiles=@('../private.json');Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'traversal-export') -Mode Disk} | Should -Throw '*path*'
    }
    It 'rejects scripts disguised as data' {
        $f=New-RuntimeFixture 'data';$f.Contract.dataFiles=@('data/unapproved.ps1');Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'data-export') -Mode Disk} | Should -Throw '*data*'
    }
    It 'rejects duplicate paths regardless of case' {
        $f=New-RuntimeFixture 'collision';$f.Contract.reportScripts+=@('POSTPROCESS/M365-Heatmap.ps1');Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'collision-export') -Mode Disk} | Should -Throw '*duplicate*'
    }
    It 'rejects unexpected file types inside module directories' {
        $f=New-RuntimeFixture 'extra';[IO.File]::WriteAllText((Join-Path $f.Root 'modules/unreviewed.json'),'{}')
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'extra-export') -Mode Disk} | Should -Throw '*runtime directory*'
    }
    It 'rejects unsupported using module rather than stripping it' {
        $f=New-RuntimeFixture 'using'
        [IO.File]::WriteAllText((Join-Path $f.Root 'modules/Consumer.psm1'),('using module ./Other.psm1',"'bad'" -join [Environment]::NewLine))
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'using-export') -Mode Memory} | Should -Throw '*using module*'
    }
    It 'exports the real runtime with current test pins' {
        $manifest=Get-Content (Join-Path $repo 'packaging/loa-runtime-contract.json') -Raw | ConvertFrom-Json
        $manifest.testModules.Pester | Should -Be '5.7.1';$manifest.testModules.ImportExcel | Should -Be '7.8.10'
        $row=(& $exporter -SourceRoot $repo -OutputDirectory (Join-Path $TestDrive 'actual-export') -Mode Memory) | ConvertFrom-Json -AsHashtable
        $row.files.ContainsKey('modules/SecureReports.psm1') | Should -BeTrue
        $relative='modules/CaConsultantDiagnostics.psm1'
        $row.files.ContainsKey($relative) | Should -BeTrue
        $dest=Join-Path $TestDrive 'actual-export'
        $entry=Get-Content (Join-Path $dest 'Invoke-M365LOA.ps1') -Raw
        $entry | Should -Match "Import-LoaMemoryModule 'modules/CaConsultantDiagnostics.psm1'"
        $entry | Should -Match 'Import-Module .*CaConsultantDiagnostics\.psm1.*-DisableNameChecking'
        $memory=New-Module -Name DiagnosticProbe -ScriptBlock ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $dest $relative))))
        $disk=Import-Module (Join-Path $repo $relative) -PassThru -Force
        foreach ($module in $memory,$disk) {
            $module.ExportedFunctions.Keys | Should -Contain 'Get-LoaCaDiagnosticIssue'
            $module.ExportedFunctions.Keys | Should -Contain 'Get-LoaCaDiagnosticCandidate'
            $module.ExportedFunctions.Keys | Should -Contain 'Format-LoaCaConsultantNotice'
            $module.ExportedFunctions.Keys | Should -Contain 'Get-LoaCaDiagnosticReviewInput'
            (& $module { Format-LoaCaConsultantNotice @(Get-LoaCaDiagnosticIssue @{CaPolicyListComplete=$false}) }) |
                Should -BeExactly 'The list of Conditional Access policies was incomplete.'
            (& $module { Get-LoaCaDiagnosticIssue @{CaPolicyListComplete=$false} }).Operation | Should -BeExactly PolicyList
        }
        $row.files.ContainsKey('postprocess/M365-AssessmentDoc.ps1') | Should -BeFalse
        $row.scenarioCount | Should -Be @(Get-ChildItem (Join-Path $repo 'scenarios') -Filter '*.ps1' -File).Count
    }
}

Describe 'Runtime contract input hardening' {
    It 'rejects missing declared non-class modules' {
        $f=New-RuntimeFixture 'missing-module'
        Remove-Item -LiteralPath (Join-Path $f.Root 'modules/Consumer.psm1')
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'missing-module-export') -Mode Disk} | Should -Throw '*runtime*'
    }
    It 'rejects a missing declared scenario' {
        $f=New-RuntimeFixture 'missing-scenario'
        $f.Contract.scenarioFiles+=@('scenarios/020-Missing.ps1');Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'missing-scenario-export') -Mode Disk} | Should -Throw '*runtime*'
    }
    It 'rejects an undeclared module rather than silently shipping it' {
        $f=New-RuntimeFixture 'unlisted-module'
        [IO.File]::WriteAllText((Join-Path $f.Root 'modules/Unlisted.psm1'),'# unreviewed')
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'unlisted-module-export') -Mode Disk} | Should -Throw '*runtime*'
    }
    It 'rejects undeclared data instead of omitting a dependency' {
        $f=New-RuntimeFixture 'unlisted-data'
        [IO.File]::WriteAllText((Join-Path $f.Root 'data/Unlisted.json'),'{}')
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'unlisted-data-export') -Mode Disk} | Should -Throw '*data*'
    }
    It 'rejects coercible schema values' -ForEach @(@{Value=$true},@{Value='1'}) {
        $f=New-RuntimeFixture ('schema-'+[guid]::NewGuid().ToString('N'));$f.Contract.schemaVersion=$Value;Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))) -Mode Disk} | Should -Throw '*contract*'
    }
    It 'rejects duplicate JSON properties' {
        $f=New-RuntimeFixture 'duplicate-json'
        $text=Get-Content -LiteralPath $f.Manifest -Raw
        $text=$text.Replace('"schemaVersion": 1','"schemaVersion": 1, "schemaVersion": 1')
        [IO.File]::WriteAllText($f.Manifest,$text)
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'duplicate-json-export') -Mode Disk} | Should -Throw '*Duplicate*'
    }
    It 'rejects a reserved Windows device name in a declared path' {
        $f=New-RuntimeFixture 'device';$f.Contract.dataFiles=@('data/CON.json');Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory (Join-Path $TestDrive 'device-export') -Mode Disk} | Should -Throw '*Invalid*path*'
    }
    It 'keeps contract test pins equal to source CI pins' {
        $contract=Get-Content (Join-Path $repo 'packaging/loa-runtime-contract.json') -Raw | ConvertFrom-Json -AsHashtable
        $workflow=Get-Content (Join-Path $repo '.github/workflows/pester.yml') -Raw
        $pinBlock=[regex]::Match($workflow,'(?s)\$pins\s*=\s*\[ordered\]@\{(.*?)\n\s*\}').Groups[1].Value
        $actual=@{}
        foreach($match in [regex]::Matches($pinBlock,"'([A-Za-z0-9.]+)'\s*=\s*'(\d+\.\d+\.\d+)'")){
            $actual[$match.Groups[1].Value]=$match.Groups[2].Value
        }
        @($contract.testModules.Keys).Count | Should -Be 4
        @($contract.nodeTestDependencies.Keys).Count | Should -Be 1
        $workflow | Should -Match ('(?m)^\s*run: npm install[^\r\n]+docx@'+[regex]::Escape($contract.nodeTestDependencies.docx)+'\s*$')
        foreach($name in $contract.testModules.Keys){$contract.testModules[$name] | Should -Be $actual[$name]}
    }
}


Describe 'Source-owned memory tests' {
    It 'exports only declared verification tests with the shared reference root' {
        $f=New-RuntimeFixture 'memory-tests'
        [IO.File]::WriteAllText((Join-Path $f.Root 'tests/Scenarios.Tests.ps1'),'$PSScriptRoot')
        $dest=Join-Path $TestDrive 'memory-tests-export'
        $row=(& $exporter -SourceRoot $f.Root -OutputDirectory $dest -Mode MemoryTests) | ConvertFrom-Json -AsHashtable
        $row.files.Count | Should -Be 3
        $row.scenarioCount | Should -Be 0
        $row.files.ContainsKey('tests/Classes.Tests.ps1') | Should -BeTrue
        $global:LoaReferenceTestsRoot='C:\synthetic reference\tests'
        try {
            & ([scriptblock]::Create((Get-Content (Join-Path $dest 'tests/Scenarios.Tests.ps1') -Raw))) | Should -Be 'C:\synthetic reference\tests'
        } finally {Remove-Variable LoaReferenceTestsRoot -Scope Global -ErrorAction SilentlyContinue}
    }
}


Describe 'Memory assembly dependency boundary' {
    It 'rejects undeclared assembly directives in <Mode> before writing' -ForEach @(
        @{Mode='Memory';File='modules/Consumer.psm1'},
        @{Mode='MemoryTests';File='tests/Scenarios.Tests.ps1'}
    ) {
        $f=New-RuntimeFixture ('assembly-'+$Mode)
        $assembly=Join-Path $f.Root 'tools/undeclared.dll'
        Copy-Item -LiteralPath ([Text.Json.JsonDocument].Assembly.Location) -Destination $assembly
        $source='using assembly '''+$assembly.Replace("'","''")+''''+[Environment]::NewLine+"'fixture'"
        [IO.File]::WriteAllText((Join-Path $f.Root $File),$source)
        if ($Mode -eq 'Memory') {
            $disk=Join-Path $TestDrive 'assembly-disk'
            $null=& $exporter -SourceRoot $f.Root -OutputDirectory $disk -Mode Disk
            [IO.File]::ReadAllText((Join-Path $disk $File)) | Should -BeExactly $source
        }
        $destination=Join-Path $TestDrive ('assembly-export-'+$Mode)
        {& $exporter -SourceRoot $f.Root -OutputDirectory $destination -Mode $Mode} | Should -Throw '*Unsupported using assembly*'
        Test-Path -LiteralPath $destination | Should -BeFalse
    }
    It 'retains namespace directives in <Mode>' -ForEach @(
        @{Mode='Memory';File='modules/Consumer.psm1'},
        @{Mode='MemoryTests';File='tests/Scenarios.Tests.ps1'}
    ) {
        $f=New-RuntimeFixture ('namespace-'+$Mode)
        $source='using namespace System.Text'+[Environment]::NewLine+'[StringBuilder]::new().GetType().FullName'
        [IO.File]::WriteAllText((Join-Path $f.Root $File),$source)
        $destination=Join-Path $TestDrive ('namespace-export-'+$Mode)
        $null=& $exporter -SourceRoot $f.Root -OutputDirectory $destination -Mode $Mode
        $exported=[IO.File]::ReadAllText((Join-Path $destination $File))
        $exported | Should -BeExactly $source
        & ([scriptblock]::Create($exported)) | Should -BeExactly 'System.Text.StringBuilder'
    }
}



Describe 'Memory automatic path variables' {
    It 'preserves script-scoped roots inside nested module functions in <Mode>' -ForEach @(
        @{Mode='Memory';File='modules/Consumer.psm1';Root='LoaMemoryModuleRoot'},
        @{Mode='MemoryTests';File='tests/Scenarios.Tests.ps1';Root='LoaReferenceTestsRoot'}
    ) {
        $f=New-RuntimeFixture ('scoped-root-'+$Mode)
        [IO.File]::WriteAllText((Join-Path $f.Root $File),'function Get-FixtureRoot { $script:PSScriptRoot }; Export-ModuleMember -Function Get-FixtureRoot')
        $destination=Join-Path $TestDrive ('scoped-root-export-'+$Mode)
        $null=& $exporter -SourceRoot $f.Root -OutputDirectory $destination -Mode $Mode
        $prior=Get-Variable -Name $Root -Scope Global -ErrorAction SilentlyContinue
        try {
            Set-Variable -Name $Root -Scope Global -Value 'C:\synthetic\runtime'
            $module=New-Module -ScriptBlock ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $destination $File))))
            & $module { Get-FixtureRoot } | Should -BeExactly 'C:\synthetic\runtime'
        } finally {
            if ($prior) { Set-Variable -Name $Root -Scope Global -Value $prior.Value }
            else { Remove-Variable -Name $Root -Scope Global -ErrorAction SilentlyContinue }
        }
    }
    It 'rejects unsupported automatic path variables in <Mode> before writing' -ForEach @(
        @{Mode='Memory';File='modules/Consumer.psm1'},
        @{Mode='MemoryTests';File='tests/Scenarios.Tests.ps1'}
    ) {
        foreach ($name in @('PSCommandPath','script:PSCommandPath','global:PSCommandPath','local:PSCommandPath','global:PSScriptRoot','local:PSScriptRoot','private:PSScriptRoot')) {
            $id=($Mode+'-'+$name.Replace(':','-'))
            $f=New-RuntimeFixture $id
            [IO.File]::WriteAllText((Join-Path $f.Root $File),('function Get-FixturePath { $'+$name+' }'))
            $destination=Join-Path $TestDrive ($id+'-export')
            {& $exporter -SourceRoot $f.Root -OutputDirectory $destination -Mode $Mode} | Should -Throw '*Unsupported*path variable*'
            Test-Path -LiteralPath $destination | Should -BeFalse
        }
    }
}


Describe 'Source-owned report verification regions' {
    It 'exports a complete independently parseable <Start> region' -ForEach @(
        @{Start='# Distribution output setup:';End='# End distribution output setup.'},
        @{Start='# XLSX workbook';End='# End XLSX workbook.'},
        @{Start='# Customer deliverables.';End='# End customer deliverables.'}
    ) {
        $source=Get-Content (Join-Path $repo 'Invoke-M365LOA.ps1') -Raw
        $begin=$source.IndexOf($Start,[StringComparison]::Ordinal)
        $finish=$source.IndexOf($End,[StringComparison]::Ordinal)
        $begin | Should -BeGreaterThan -1
        $finish | Should -BeGreaterThan $begin
        $region=$source.Substring($begin,$finish-$begin)
        $tokens=$null;$errors=$null
        $null=[Management.Automation.Language.Parser]::ParseInput($region,[ref]$tokens,[ref]$errors)
        @($errors) | Should -BeNullOrEmpty
        $region.Trim().Length | Should -BeGreaterThan 80
    }
}

Describe 'Consultant review runtime boundary' -Tag ReviewContract {
    It 'rejects v1 claiming a review capability' {
        $f=New-RuntimeFixture 'v1-claim'
        $f.Contract.capabilities=@{consultantReview=@{version=1;privateSchema=1;module='modules/ConsultantReview.psm1'}}
        Save-RuntimeContract $f
        {& $exporter -SourceRoot $f.Root -OutputDirectory "$TestDrive/claim" -Mode Disk}|Should -Throw '*contract*'
        Test-Path "$TestDrive/claim"|Should -BeFalse
    }
    It 'exports the pinned v2 review commands and dependencies in MemoryV1' {
        $text=[IO.File]::ReadAllText("$PSScriptRoot/ConsultantReview/SecureContract.json").Replace("`r",'')
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($text))) |
            Should -BeExactly '9CBD97862DA40F413CC7AA3A23A6E31D4BC3AE33C3219917A7E8DE4CA67F5564'
        $future=$text|ConvertFrom-Json -AsHashtable
        $now=Get-Content "$repo/packaging/loa-runtime-contract.json" -Raw|ConvertFrom-Json -AsHashtable
        $now.schemaVersion | Should -Be 2
        $now.memorySourceVersion | Should -Be 1
        foreach ($key in $future.capabilities.consultantReview.Keys) {
            $now.capabilities.consultantReview[$key] | Should -BeExactly $future.capabilities.consultantReview[$key]
        }
        $now.moduleFiles | Should -Contain $future.capabilities.consultantReview.module
        $now.moduleFiles | Should -Contain 'modules/ConsultantReviewWorkbook.psm1'
        foreach($key in $future.entryPoints.Keys){$now.entryPoints[$key]|Should -BeExactly $future.entryPoints[$key]}
        $now.entryPoints.Count|Should -Be 2
        Compare-Object $now.moduleFiles $future.moduleFiles | Should -BeNullOrEmpty
        $out=Join-Path $TestDrive 'v2-review'
        $receipt=& $exporter -SourceRoot $repo -OutputDirectory $out -Mode Memory | ConvertFrom-Json -AsHashtable
        $receipt.schemaVersion | Should -Be $future.receipt
        foreach ($path in $receipt.files.Keys) {
            $receipt.files[$path] | Should -Be (Get-FileHash -LiteralPath "$out/$path").Hash
        }
        foreach ($path in $future.moduleFiles + $now.dataFiles + $now.reportScripts) {
            $receipt.files.ContainsKey($path) | Should -BeTrue -Because $path
        }
        $receipt.files.Keys | Where-Object { $_ -match '^(Invoke-LOAReportRegeneration|report/|postprocess/M365-(Assessment|Remediation)Doc)' } | Should -BeNullOrEmpty
        # Load the review dependencies from adapted bytes. A command in another
        # module is callable only when that module exports it to the host.
        . ([scriptblock]::Create([IO.File]::ReadAllText("$out/modules/Classes.psm1")))
        $loaded=@{}
        $definitions=@{}
        $scripts=@{}
        try {
            foreach ($name in 'Helpers','TagDisplay','TargetLicense','AssessmentText','RemediationText','RemediationEngine',
                              'ExcelWriter','ReportSnapshot','SecureReports','ReportReproduce','ConsultantReviewWorkbook','ConsultantReview') {
                $path="modules/$name.psm1"
                $scriptBody=[scriptblock]::Create([IO.File]::ReadAllText("$out/$path"))
                $scripts[$path]=$scriptBody.Ast
                $loaded[$path]=New-Module -Name $name -ScriptBlock $scriptBody
                $loaded[$path] | Import-Module -Scope Local -DisableNameChecking
                foreach ($fn in $scriptBody.Ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst]},$true)) {
                    if (!$definitions.ContainsKey($fn.Name)) { $definitions[$fn.Name]=@() }
                    $definitions[$fn.Name]+=$path
                }
            }
            $external=@('Get-LoaMemoryInventory','Get-LoaMemoryReviewCapability','Get-LoaMemoryScript',
                        'Test-LoaMemoryFile','Open-ExcelPackage','node')
            foreach ($path in @($future.exports.Keys)+'modules/ConsultantReviewWorkbook.psm1') {
                foreach ($call in $scripts[$path].FindAll({param($n) $n -is [Management.Automation.Language.CommandAst]},$true)) {
                    $command=$call.GetCommandName()
                    if (!$command -or $definitions[$command] -contains $path) { continue }
                    if ($definitions.ContainsKey($command)) {
                        $owners=@($definitions[$command] | Where-Object { $_ -and $loaded[$_].ExportedFunctions.ContainsKey($command) })
                        $owners | Should -Not -BeNullOrEmpty -Because "$path calls $command"
                    } elseif ($command -eq 'Import-LoaMemoryModule') {
                        $loaded.Keys | Should -Contain $call.CommandElements[1].Value
                    } elseif ($command -notin $external) {
                        Get-Command $command -CommandType Cmdlet -ErrorAction Stop | Out-Null
                    }
                }
            }
            foreach ($path in $future.exports.Keys) {
                $module=$loaded[$path]
                foreach ($command in $future.exports[$path].Keys) {
                    $module.ExportedFunctions.Keys | Should -Contain $command
                    foreach ($parameter in $future.exports[$path][$command]) {
                        $module.ExportedFunctions[$command].Parameters.Keys | Should -Contain $parameter
                    }
                }
            }
        } finally {
            # Scope Local still registers dynamic modules in the shared Pester runspace.
            # Remove only instances created from this export, even on a failed assertion.
            foreach ($instance in $loaded.Values) {
                Remove-Module -ModuleInfo $instance -Force -ErrorAction Stop
            }
        }
        $remaining=@(Get-Module -All | Where-Object { $loaded.Values -contains $_ })
        $remaining.Count | Should -Be 0
    }
    It 'rejects malformed v2 <Case> before writing' -ForEach @(
        @{Case='missing'; Change={param($c) $c.Remove('capabilities')}}
        @{Case='version'; Change={param($c) $c.capabilities.consultantReview.version=2}}
        @{Case='absent-version'; Change={param($c) $c.capabilities.consultantReview.Remove('version')}}
        @{Case='boolean'; Change={param($c) $c.capabilities.consultantReview.privateSchema=$true}}
        @{Case='module'; Change={param($c) $c.capabilities.consultantReview.module='modules/Helpers.psm1'}}
        @{Case='function'; Change={param($c) $c.capabilities.consultantReview.function='Invoke-Test'}}
        @{Case='count'; Change={param($c) $c.capabilities.consultantReview['Count']=3}}
        @{Case='entry'; Change={param($c) $c.entryPoints.apply='Apply.ps1'}}
        @{Case='dependency'; Change={param($c) $c.moduleFiles=@($c.moduleFiles -ne 'modules/ReportReproduce.psm1')}}
        @{Case='word'; Change={param($c) $c.reportScripts[0]='postprocess/M365-AssessmentDoc.ps1'}}
    ) {
        $doc=Get-Content "$repo/packaging/loa-runtime-contract.json" -Raw | ConvertFrom-Json -AsHashtable
        & $Change $doc
        $doc | ConvertTo-Json -Depth 10 | Set-Content "$TestDrive/$Case.json"
        $dest="$TestDrive/reject-$Case"
        { & $exporter -SourceRoot $repo -OutputDirectory $dest -Mode Memory -ContractPath "$TestDrive/$Case.json" } | Should -Throw '*contract*'
        Test-Path $dest | Should -BeFalse
    }
}
