#Requires -PSEdition Core
<#
.SYNOPSIS
Exports runtime files unchanged for disk or with semantic AST adaptations for memory loading.
.DESCRIPTION
Memory mode edits only approved Classes using-statements and actual PSScriptRoot variable nodes.
Runtime imports and resource enumeration are source hooks, never generated text replacements.
The output directory must be absent or empty. Existing build artifacts are never deleted.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SourceRoot,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [ValidateSet('Disk','Memory','MemoryTests')][string]$Mode = 'Disk',
    [string]$ContractPath
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "Export-LoaRuntime.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

$ErrorActionPreference = 'Stop'
function Assert-LoaExportPathChain {
    param([string]$Path)
    $cursor = [IO.Path]::GetFullPath($Path)
    while ($cursor) {
        if (Test-Path -LiteralPath $cursor) {
            $item = Get-Item -LiteralPath $cursor -Force
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Linked runtime path is not supported: $cursor" }
        }
        $parent = [IO.Path]::GetDirectoryName($cursor)
        if ($parent -eq $cursor) { break }
        $cursor = $parent
    }
}
function Assert-LoaLogicalPath {
    param([object]$Name)
    if ($Name -isnot [string] -or $Name -notmatch '^[A-Za-z0-9][A-Za-z0-9._/-]*$' -or
        @($Name.Split('/') | Where-Object { $_ -in @('','.','..') -or $_.EndsWith('.') -or $_ -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)' }).Count -gt 0) {
        throw "Invalid runtime logical path: $Name"
    }
}
$source = [IO.Path]::GetFullPath($SourceRoot).TrimEnd('\','/')
$destination = [IO.Path]::GetFullPath($OutputDirectory).TrimEnd('\','/')
Assert-LoaExportPathChain $source
Assert-LoaExportPathChain $destination
if (-not (Test-Path -LiteralPath $source -PathType Container)) { throw 'SourceRoot is not a directory.' }
if ($destination -eq $source -or $destination.StartsWith($source + [IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)) {
    throw 'Output path must be outside SourceRoot.'
}
if (Test-Path -LiteralPath $destination) {
    if (-not (Test-Path -LiteralPath $destination -PathType Container) -or @(Get-ChildItem -LiteralPath $destination -Force).Count) {
        throw 'Output directory must be absent or empty.'
    }
}
if (-not $ContractPath) { $ContractPath = Join-Path $source 'packaging/loa-runtime-contract.json' }
Assert-LoaExportPathChain $ContractPath
function Assert-LoaUniqueJsonProperties {
    param([Text.Json.JsonElement]$Element)
    if ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
        $properties = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($property in $Element.EnumerateObject()) {
            if (-not $properties.Add($property.Name)) { throw "Duplicate runtime contract property: $($property.Name)" }
            Assert-LoaUniqueJsonProperties $property.Value
        }
    } elseif ($Element.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
        foreach ($elementValue in $Element.EnumerateArray()) { Assert-LoaUniqueJsonProperties $elementValue }
    }
}
$contractText = Get-Content -LiteralPath $ContractPath -Raw
$jsonDocument = [Text.Json.JsonDocument]::Parse($contractText)
try { Assert-LoaUniqueJsonProperties $jsonDocument.RootElement } finally { $jsonDocument.Dispose() }
$contract = $contractText | ConvertFrom-Json -AsHashtable
if ($contract -isnot [hashtable] -or $contract.schemaVersion -isnot [long] -or $contract.schemaVersion -notin 1,2 -or $contract.memorySourceVersion -isnot [long] -or $contract.memorySourceVersion -ne 1) {
    throw 'Unsupported LOA runtime contract version.'
}
if ($contract.schemaVersion -eq 1 -and $contract.psbase.Keys -contains 'capabilities') {
    throw 'Runtime contract v1 cannot declare capabilities.'
}
if ($contract.schemaVersion -eq 2) {
    $caps = $contract['capabilities']
    if ($caps -isnot [hashtable] -or $caps.psbase.Count -ne 1 -or $caps['consultantReview'] -isnot [hashtable]) {
        throw 'Missing runtime contract review capability.'
    }
    $review = $caps['consultantReview']
    if ($review.psbase.Count -ne 3 -or $review['version'] -isnot [long] -or $review['version'] -ne 1 -or
        $review['privateSchema'] -isnot [long] -or $review['privateSchema'] -ne 1 -or
        $review['module'] -isnot [string] -or $review['module'] -cne 'modules/ConsultantReview.psm1') {
        throw 'Unsupported runtime contract review capability.'
    }
    $modules = @(
        'AssessmentText','AuditLogCollection','CaConsultantDiagnostics','Classes'
        'ComplianceCollection','Connection','ConsultantReview','ConsultantReviewWorkbook'
        'DocxFinalize','EntraCollection','ExcelWriter','ExoCollection'
        'GraphCollection','Helpers','OutputWriter','PbiActivityCollection'
        'PstnCollection','RemediationEngine','RemediationText','ReportReproduce'
        'ReportSnapshot','ScenarioEngine','SecureReports','SignInLogCollection'
        'SkuInventory','SummaryEngine','TagDisplay','TargetLicense'
        'UserContext'
    ) | ForEach-Object { "modules/$_.psm1" }
    $expected = @{
        moduleFiles = $modules
        reportScripts = @('postprocess/M365-Heatmap.ps1','postprocess/M365-SummaryXLS.ps1','postprocess/M365-RemediationPlan.ps1')
        dataFiles = @('data/LOA_RulePack_M365.json','data/M365SkuData.json','data/M365SkuPricing.csv','remediation/RemediationActions.json')
    }
    foreach ($field in $expected.Keys) {
        if ($contract[$field] -isnot [array] -or $contract[$field].Count -ne $expected[$field].Count -or
            (Compare-Object -ReferenceObject $expected[$field] -DifferenceObject $contract[$field] -CaseSensitive)) {
            throw "Unsupported runtime contract inventory: $field"
        }
    }
}
if ($contract.moduleDirectory -cne 'modules' -or $contract.scenarioDirectory -cne 'scenarios' -or
    $contract.classSource -cne 'modules/Classes.psm1' -or
    $contract.entryPoints -isnot [hashtable] -or $contract.entryPoints.psbase.Count -ne 2 -or
    $contract.entryPoints['audit'] -isnot [string] -or $contract.entryPoints['audit'] -cne 'Invoke-M365LOA.ps1' -or
    $contract.entryPoints['auditLogProbe'] -isnot [string] -or $contract.entryPoints['auditLogProbe'] -cne 'tools/Invoke-AuditLogProbe.ps1') {
    throw 'Unsupported LOA runtime contract layout.'
}
$names = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
foreach ($name in @($contract.entryPoints.Values) + @($contract.reportScripts) + @($contract.dataFiles)) {
    Assert-LoaLogicalPath $name
    if (-not $names.Add($name)) { throw "Duplicate runtime path: $name" }
}
foreach ($name in @($contract.reportScripts)) {
    if ($name -notmatch '^postprocess/[^/]+\.ps1$') { throw "Unsupported report script path: $name" }
}
foreach ($name in @($contract.dataFiles)) {
    if ($name -notmatch '^(data|remediation)/[^/]+\.(json|csv)$') { throw "Unsupported runtime data path: $name" }
}
foreach ($inventory in @(
    @{Directory='modules';Extension='.psm1';Files=$contract.moduleFiles},
    @{Directory='scenarios';Extension='.ps1';Files=$contract.scenarioFiles}
)) {
    $directory = $inventory.Directory
    if ($inventory.Files -isnot [array] -or $inventory.Files.Count -eq 0) { throw "Missing runtime inventory: $directory" }
    $declared = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($name in $inventory.Files) {
        Assert-LoaLogicalPath $name
        if ($name -cnotmatch ('^'+$directory+'/[^/]+\'+$inventory.Extension+'$')) { throw "Invalid runtime inventory path: $name" }
        if (-not $names.Add($name) -or -not $declared.Add($name)) { throw "Duplicate runtime path: $name" }
    }
    $folder = Join-Path $source $directory
    Assert-LoaExportPathChain $folder
    if (-not (Test-Path -LiteralPath $folder -PathType Container)) { throw "Missing runtime directory: $directory" }
    $actual = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($file in Get-ChildItem -LiteralPath $folder -Force) {
        Assert-LoaExportPathChain $file.FullName
        $name = $directory+'/'+$file.Name
        if ($file.PSIsContainer -or $file.Extension -cne $inventory.Extension -or -not $declared.Contains($name)) {
            throw "Unexpected file in runtime directory: $name"
        }
        [void]$actual.Add($name)
    }
    if (-not $actual.SetEquals($declared)) { throw "Missing declared runtime files in $directory" }
}
$dataNames = [Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
foreach ($name in @($contract.dataFiles)) { [void]$dataNames.Add($name) }
foreach ($directory in @('data','remediation')) {
    $folder = Join-Path $source $directory
    Assert-LoaExportPathChain $folder
    if (-not (Test-Path -LiteralPath $folder)) { continue }
    foreach ($file in Get-ChildItem -LiteralPath $folder -Force) {
        Assert-LoaExportPathChain $file.FullName
        if ($file.PSIsContainer -or -not $dataNames.Contains($directory+'/'+$file.Name)) {
            throw "Unexpected runtime data dependency: $($file.Name)"
        }
    }
}
if (-not $names.Contains($contract.classSource)) { throw 'The runtime class source is missing.' }
$scenarioCount = @($names | Where-Object { $_.StartsWith('scenarios/',[StringComparison]::Ordinal) }).Count
if ($scenarioCount -eq 0) { throw 'The runtime contract has no scenarios.' }
if ($Mode -eq 'MemoryTests') {
    $tests = $contract.memoryTestFiles
    if ($tests -isnot [array] -or $tests.Count -eq 0) { throw 'Missing memory test contract.' }
    $names.Clear()
    $scenarioCount = 0
    foreach ($name in $tests) {
        Assert-LoaLogicalPath $name
        if ($name -cnotmatch '^tests/[^/]+\.Tests\.ps1$') { throw "Invalid memory test path: $name" }
        if (-not $names.Add($name)) { throw "Duplicate memory test path: $name" }
    }
}
$buffers = @{}
foreach ($name in @($names | Sort-Object)) {
    $path = Join-Path $source $name
    Assert-LoaExportPathChain $path
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing runtime file: $name" }
    $bytes = [IO.File]::ReadAllBytes($path)
    if ($Mode -in @('Memory','MemoryTests') -and [IO.Path]::GetExtension($name) -in @('.ps1','.psm1')) {
        $text = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
        $tokens = $null; $parseErrors = $null
        $ast = [Management.Automation.Language.Parser]::ParseInput($text,$path,[ref]$tokens,[ref]$parseErrors)
        $edits = [Collections.Generic.List[object]]::new()
        foreach ($statement in $ast.FindAll({param($node) $node -is [Management.Automation.Language.UsingStatementAst]},$true)) {
            if ($statement.UsingStatementKind -eq 'Assembly') {
                throw "Unsupported using assembly in ${name}: memory runtimes cannot depend on undeclared assemblies."
            }
            if ($statement.UsingStatementKind -ne 'Module') { continue }
            $reference = $statement.Name.Value
            if (-not $reference -or [IO.Path]::IsPathRooted($reference)) { throw "Unsupported using module in $name" }
            $resolved = [IO.Path]::GetFullPath((Join-Path (Split-Path -Parent $path) $reference))
            if (-not [string]::Equals($resolved,(Join-Path $source $contract.classSource),[StringComparison]::OrdinalIgnoreCase)) {
                throw "Unsupported using module in ${name}: $reference"
            }
            $edits.Add(@{Start=$statement.Extent.StartOffset;Length=$statement.Extent.EndOffset-$statement.Extent.StartOffset;Text=''})
        }
        # Classes are dot-sourced by the host before dependent scriptblocks are compiled.
        $syntaxErrors = @($parseErrors)
        if ($syntaxErrors.Count) { throw "Invalid runtime script ${name}: $($syntaxErrors[0].Message)" }
        $rootVariable = switch (($name -split '/')[0]) {
            'modules' { 'LoaMemoryModuleRoot' }
            'postprocess' { 'LoaMemoryPostprocessRoot' }
            'tools' { 'LoaMemoryToolsRoot' }
            'scenarios' { 'LoaMemoryScenarioRoot' }
            'tests' { 'LoaReferenceTestsRoot' }
            default { 'LoaMemoryRoot' }
        }
        foreach ($variable in $ast.FindAll({param($node)
            $node -is [Management.Automation.Language.VariableExpressionAst] -and $node.VariablePath.UserPath -imatch '(^|:)(PSScriptRoot|PSCommandPath)$'
        },$true)) {
            if ($variable.VariablePath.UserPath -notin @('PSScriptRoot','script:PSScriptRoot')) {
                throw "Unsupported automatic path variable in ${name}: $($variable.VariablePath.UserPath)"
            }
            $edits.Add(@{Start=$variable.Extent.StartOffset;Length=$variable.Extent.EndOffset-$variable.Extent.StartOffset;Text=('${global:'+$rootVariable+'}')})
        }
        foreach ($edit in $edits | Sort-Object Start -Descending) {
            $text = $text.Remove($edit.Start,$edit.Length).Insert($edit.Start,$edit.Text)
        }
        $bytes = [Text.UTF8Encoding]::new($false).GetBytes($text)
    }
    $buffers[$name] = $bytes
}
# Validate all inputs before writing any output.
[void][IO.Directory]::CreateDirectory($destination)
$hashes = [ordered]@{}
foreach ($name in @($buffers.Keys | Sort-Object)) {
    $target = Join-Path $destination $name
    [void][IO.Directory]::CreateDirectory((Split-Path -Parent $target))
    [IO.File]::WriteAllBytes($target,$buffers[$name])
    $hashes[$name] = (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash.ToLowerInvariant()
}
[ordered]@{schemaVersion=1;mode=$Mode;files=$hashes;scenarioCount=$scenarioCount} | ConvertTo-Json -Depth 6 -Compress
