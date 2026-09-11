#Requires -Version 7.0
<#
.SYNOPSIS
    Run the pinned PowerShell static-analysis gate locally or in CI.
.DESCRIPTION
    The default scan uses Git-visible PowerShell files, including untracked additions. It
    excludes tests, ignored content, deleted files, and the frozen M365-LOA.ps1 legacy baseline.
    Explicit paths support focused validation without following junctions or symbolic links.
    When the output location is safe, every run replaces its JSON and Markdown reports;
    setup, discovery, and analyzer failures produce a failed report instead of leaving a
    stale success result. Unsafe output paths are rejected before existing reports are touched.
.PARAMETER Path
    Optional PowerShell files or directories. Directories are traversed without following
    reparse points. An empty scan fails.
.PARAMETER OutputDirectory
    Report destination. Defaults to output/script-analysis below the repository root.
.PARAMETER FailOnWarning
    Treat warning diagnostics as a failed gate. Warnings are reported but do not fail by default.
#>
[CmdletBinding()]
param(
    [string[]]$Path,
    [string]$OutputDirectory = (Join-Path (Split-Path -Parent $PSScriptRoot) 'output/script-analysis'),
    [switch]$FailOnWarning
)

$ErrorActionPreference = 'Stop'
$repoRoot = [IO.Path]::GetFullPath((Split-Path -Parent $PSScriptRoot))
$settingsPath = Join-Path $repoRoot 'PSScriptAnalyzerSettings.psd1'
$extensions = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
@('.ps1', '.psm1', '.psd1') | ForEach-Object { [void]$extensions.Add($_) }
$outputProvider = $null
$outputDrive = $null
try {
    $outputRoot = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath(
        $OutputDirectory,
        [ref]$outputProvider,
        [ref]$outputDrive
    )
} catch {
    throw "Cannot resolve output path '$OutputDirectory': $($_.Exception.Message)"
}
if ($outputProvider.Name -ne 'FileSystem') { throw "OutputDirectory must use the FileSystem provider: $OutputDirectory" }
$outputRoot = [IO.Path]::GetFullPath($outputRoot)
$jsonPath = Join-Path $outputRoot 'script-analysis.json'
$markdownPath = Join-Path $outputRoot 'script-analysis.md'

function Test-ReparsePoint {
    param([Parameter(Mandatory)][IO.FileSystemInfo]$Item)
    return [bool]($Item.Attributes -band [IO.FileAttributes]::ReparsePoint)
}

function Assert-NotReparsePoint {
    param([Parameter(Mandatory)][IO.FileSystemInfo]$Item)
    if (Test-ReparsePoint -Item $Item) { throw "Refusing reparse-point item: $($Item.FullName)" }
}

function Assert-SafePathChain {
    param(
        [Parameter(Mandatory)][string]$FullName,
        [Parameter(Mandatory)][string]$Boundary
    )
    $boundaryPath = [IO.Path]::GetFullPath($Boundary).TrimEnd('\', '/')
    $cursor = if (Test-Path -LiteralPath $FullName -PathType Container) {
        Get-Item -LiteralPath $FullName
    } else {
        Get-Item -LiteralPath (Split-Path -Parent $FullName)
    }
    while ($null -ne $cursor) {
        if (Test-ReparsePoint -Item $cursor) { throw "Refusing reparse-point path: $($cursor.FullName)" }
        if ($cursor.FullName.TrimEnd('\', '/') -eq $boundaryPath) { return }
        $cursor = $cursor.Parent
    }
    throw "Path is outside the expected boundary: $FullName"
}

function Get-SafePowerShellFile {
    param([Parameter(Mandatory)][IO.DirectoryInfo]$Directory)
    Assert-SafePathChain -FullName $Directory.FullName -Boundary ([IO.Path]::GetPathRoot($Directory.FullName))
    $pending = [Collections.Generic.Stack[IO.DirectoryInfo]]::new()
    $pending.Push($Directory)
    while ($pending.Count -gt 0) {
        $current = $pending.Pop()
        foreach ($child in @(Get-ChildItem -LiteralPath $current.FullName -Force)) {
            if ($child.PSIsContainer) {
                if (Test-ReparsePoint -Item $child) { throw "Refusing reparse-point directory: $($child.FullName)" }
                $pending.Push([IO.DirectoryInfo]$child)
            } elseif ($extensions.Contains($child.Extension)) {
                Assert-NotReparsePoint -Item $child
                $child
            }
        }
    }
}

function Assert-SafeOutputPath {
    param([Parameter(Mandatory)][string]$FullName)
    $cursorPath = $FullName
    while (-not (Test-Path -LiteralPath $cursorPath)) {
        $parent = Split-Path -Parent $cursorPath
        if (-not $parent -or $parent -eq $cursorPath) { throw "No existing output ancestor: $FullName" }
        $cursorPath = $parent
    }
    $existing = Get-Item -LiteralPath $cursorPath -Force
    if (-not $existing.PSIsContainer) { throw "Output ancestor is not a directory: $cursorPath" }
    Assert-SafePathChain -FullName $existing.FullName -Boundary ([IO.Path]::GetPathRoot($existing.FullName))
}

function ConvertTo-ReportPath {
    param([Parameter(Mandatory)][string]$FullName)
    $relative = [IO.Path]::GetRelativePath($repoRoot, $FullName).Replace('\', '/')
    if ($relative -eq '..' -or $relative.StartsWith('../', [StringComparison]::Ordinal)) {
        return [IO.Path]::GetFullPath($FullName).Replace('\', '/')
    }
    return $relative
}

function Get-GitVisiblePowerShellPath {
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = (Get-Command git -ErrorAction Stop).Source
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [Text.Encoding]::UTF8
    foreach ($argument in @('-C', $repoRoot, '-c', 'core.quotepath=false', 'ls-files', '-z', '--cached', '--others', '--exclude-standard', '--', '*.ps1', '*.psm1', '*.psd1')) {
        [void]$start.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    [void]$process.Start()
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(30000)) {
        $process.Kill($true)
        $process.WaitForExit()
        throw 'Git file discovery timed out after 30 seconds.'
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    if ($process.ExitCode -ne 0) { throw "Git file discovery failed: $($stderr.Trim())" }
    return @($stdout.Split([char]0, [StringSplitOptions]::RemoveEmptyEntries))
}

function Write-AnalysisReport {
    param(
        [Parameter(Mandatory)][string]$Status,
        [Parameter(Mandatory)][string]$AnalyzerVersion,
        [Parameter(Mandatory)][int]$FilesAnalyzed,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Findings,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Failures
    )
    $errors = @($Findings | Where-Object Severity -in @('Error', 'ParseError')).Count
    $warnings = @($Findings | Where-Object Severity -eq 'Warning').Count
    $report = [ordered]@{
        Status = $Status
        AnalyzerVersion = $AnalyzerVersion
        FilesAnalyzed = $FilesAnalyzed
        ErrorCount = $errors
        WarningCount = $warnings
        FailOnWarning = [bool]$FailOnWarning
        Findings = @($Findings)
        Failures = @($Failures)
    }
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $jsonPath -Encoding utf8NoBOM
    $summary = @(
        '# PowerShell static analysis'
        ''
        "Status: **$Status**"
        ''
        "PSScriptAnalyzer ${AnalyzerVersion}: $FilesAnalyzed files, $errors errors, $warnings warnings."
        ''
        'Errors and parse errors fail. Warnings fail only with `-FailOnWarning`.'
        ''
        '| Severity | Rule | Count |'
        '| --- | --- | ---: |'
        foreach ($group in @($Findings | Group-Object Severity, Rule | Sort-Object Name)) {
            "| $($group.Group[0].Severity) | $($group.Group[0].Rule) | $($group.Count) |"
        }
        if ($Failures.Count -gt 0) {
            ''
            '## Runner failures'
            ''
            foreach ($failure in $Failures) { "- $failure" }
        }
    )
    $summary | Set-Content -LiteralPath $markdownPath -Encoding utf8NoBOM
}

Assert-SafeOutputPath -FullName $outputRoot
[void](New-Item -ItemType Directory -Path $outputRoot -Force)
Assert-SafePathChain -FullName $outputRoot -Boundary ([IO.Path]::GetPathRoot($outputRoot))
Remove-Item -LiteralPath $jsonPath, $markdownPath -Force -ErrorAction SilentlyContinue

$analyzerVersion = 'unavailable'
$files = @()
$findings = @()
$completedFiles = 0
$findingList = [Collections.Generic.List[object]]::new()
try {
    if (-not (Test-Path -LiteralPath $settingsPath -PathType Leaf)) { throw "Settings file not found: $settingsPath" }
    $settings = Import-PowerShellDataFile -LiteralPath $settingsPath
    if ($settings.ContainsKey('Severity')) {
        throw "Settings must not restrict Severity; the gate must always receive parser and error diagnostics."
    }
    $module = Import-Module PSScriptAnalyzer -RequiredVersion 1.25.0 -PassThru -ErrorAction Stop
    $analyzerVersion = [string]$module.Version

    if ($Path) {
        $discovered = foreach ($item in $Path) {
            $resolved = Get-Item -LiteralPath $item -Force -ErrorAction Stop
            if ($resolved.PSIsContainer) {
                Get-SafePowerShellFile -Directory ([IO.DirectoryInfo]$resolved)
            } elseif (-not $extensions.Contains($resolved.Extension)) {
                throw "Not a PowerShell file: $item"
            } else {
                Assert-NotReparsePoint -Item $resolved
                Assert-SafePathChain -FullName $resolved.FullName -Boundary ([IO.Path]::GetPathRoot($resolved.FullName))
                $resolved
            }
        }
    } else {
        $gitFiles = @(Get-GitVisiblePowerShellPath)
        $discovered = foreach ($relative in $gitFiles) {
            $normalized = $relative.Replace('\', '/')
            if ($normalized.StartsWith('tests/', [StringComparison]::OrdinalIgnoreCase)) { continue }
            if ($normalized -eq 'M365-LOA.ps1') { continue }
            $fullPath = Join-Path $repoRoot $relative
            if (Test-Path -LiteralPath $fullPath -PathType Leaf) {
                $gitItem = Get-Item -LiteralPath $fullPath -Force
                Assert-NotReparsePoint -Item $gitItem
                Assert-SafePathChain -FullName $fullPath -Boundary ([IO.Path]::GetPathRoot($fullPath))
                $gitItem
            }
        }
    }

    $byPath = [Collections.Generic.SortedDictionary[string, IO.FileInfo]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($file in @($discovered)) { $byPath[[IO.Path]::GetFullPath($file.FullName)] = [IO.FileInfo]$file }
    $files = @($byPath.Values)
    if ($files.Count -eq 0) { throw 'No PowerShell files found; refusing an empty analysis.' }

    foreach ($file in $files) {
        $fileDiagnostics = @(Invoke-ScriptAnalyzer -Path $file.FullName -Settings $settingsPath -ErrorAction Stop)
        foreach ($diagnostic in $fileDiagnostics) {
            $findingList.Add([pscustomobject][ordered]@{
                File = ConvertTo-ReportPath -FullName $file.FullName
                Line = [int]$diagnostic.Line
                Column = [int]$diagnostic.Column
                Severity = [string]$diagnostic.Severity
                Rule = [string]$diagnostic.RuleName
                Message = [string]$diagnostic.Message
            })
        }
        $completedFiles++
    }
    $findings = @($findingList | Sort-Object File, Line, Column, Rule, Message)
    $errorCount = @($findings | Where-Object Severity -in @('Error', 'ParseError')).Count
    $warningCount = @($findings | Where-Object Severity -eq 'Warning').Count
    $failed = $errorCount -gt 0 -or ($FailOnWarning -and $warningCount -gt 0)
    Write-AnalysisReport -Status $(if ($failed) { 'Failed' } else { 'Passed' }) -AnalyzerVersion $analyzerVersion -FilesAnalyzed $completedFiles -Findings $findings -Failures @()
    Write-Host "PSScriptAnalyzer: $completedFiles files; $errorCount errors; $warningCount warnings. Report: $jsonPath"
    if ($failed) {
        Write-Error "Static analysis failed: $errorCount errors, $warningCount warnings (FailOnWarning=$([bool]$FailOnWarning))." -ErrorAction Continue
        exit 1
    }
} catch {
    $failure = $_.Exception.Message
    $findings = @($findingList | Sort-Object File, Line, Column, Rule, Message)
    Write-AnalysisReport -Status 'Failed' -AnalyzerVersion $analyzerVersion -FilesAnalyzed $completedFiles -Findings $findings -Failures @($failure)
    Write-Error $failure -ErrorAction Continue
    exit 1
}
