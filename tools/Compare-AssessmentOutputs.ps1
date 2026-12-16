<#
.SYNOPSIS
    Compare synthetic audit outputs from a trusted Git commit and the working tree.
.EXAMPLE
    ./tools/Compare-AssessmentOutputs.ps1 -BaselineRef 6c0c96d86f1bc850acf9593edb58e3f84395f600 -OutputDirectory ./output/parity-01
.DESCRIPTION
    Requires a fresh output directory. Compare every original field and typed finding,
    target-license result and full raw remediation plan including both lanes.
    -BaselineOnly repeats the same commit in a second process to test determinism.
    For the reviewed starting commit, the reference includes exact approved strings from tests/fixtures/ApprovedAssessmentWording.json.
    Captures contain synthetic data only. Keep the output directory out of Git.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidatePattern('^[0-9a-fA-F]{40}$')][string]$BaselineRef,
    [Parameter(Mandatory)][string]$OutputDirectory,
    [switch]$BaselineOnly
)

$ErrorActionPreference = 'Stop'
. "$PSScriptRoot/AssessmentParity.ps1"
$root = Split-Path $PSScriptRoot -Parent
$referenceDate = [datetime]::UtcNow.ToString('yyyy-MM-dd', [cultureinfo]::InvariantCulture)
$destination = (New-Item -ItemType Directory -Path $OutputDirectory).FullName
$archive = Join-Path $destination 'baseline.zip'
$baselineRoot = Join-Path $destination 'baseline'
git -C $root archive --format=zip -o $archive $BaselineRef modules scenarios data remediation
if ($LASTEXITCODE -ne 0) { throw "Could not archive $BaselineRef" }
[IO.Compression.ZipFile]::ExtractToDirectory($archive, $baselineRoot)
foreach ($file in 'tests/AssessmentCases.ps1','tools/SeatSweep.Grid.psd1') {
    $folder = Join-Path $baselineRoot (Split-Path $file -Parent)
    $null = New-Item -ItemType Directory -Path $folder
    Copy-Item -LiteralPath "$root/$file" -Destination $folder
}

function Invoke-AssessmentCapture($Tree, $Name, $Mode) {
    $path = Join-Path $destination "$Name.jsonl"
    & "$PSHOME/pwsh" -NoProfile -NonInteractive -File "$PSScriptRoot/Export-AssessmentSnapshot.ps1" -Root $Tree -Destination $path -ReferenceDate $referenceDate -Mode $Mode | Out-Host
    if ($LASTEXITCODE -ne 0) { throw "$Name capture failed" }
    return [IO.File]::ReadAllLines($path)
}

$before = @(Invoke-AssessmentCapture $baselineRoot 'baseline' 'Legacy')
$beforeCsv = @(Import-AssessmentCsvRecord "$destination/baseline.csv")
if ($before.Count -ne 306 -or $beforeCsv.Count -ne 306) { throw 'Incomplete baseline capture' }
$fixture = Get-Content -LiteralPath "$root/tests/fixtures/ApprovedAssessmentWording.json" -Raw | ConvertFrom-Json -AsHashtable
$applyWording = !$BaselineOnly -and $BaselineRef -eq $fixture.baseline
if ($applyWording) {
    $before = @(ConvertTo-ApprovedAssessmentBaseline $before $fixture)
    $beforeCsv = @(ConvertTo-ApprovedAssessmentBaseline $beforeCsv $fixture -Csv)
}
$tree = if ($BaselineOnly) { $baselineRoot } else { $root }
$modes = @('Legacy')
if (-not $BaselineOnly -and (Test-Path -LiteralPath "$tree/modules/AssessmentText.psm1")) { $modes += 'Reviewed' }
$differences = foreach ($mode in $modes) {
    $after = @(Invoke-AssessmentCapture $tree $mode $mode)
    Compare-AssessmentSnapshot -Baseline $before -Candidate $after | Select-Object @{n='Mode';e={$mode}}, *
    $afterCsv = @(Import-AssessmentCsvRecord "$destination/$mode.csv")
    Compare-AssessmentSnapshot -Baseline $beforeCsv -Candidate $afterCsv | Select-Object @{n='Mode';e={$mode}}, *
}
$report = [ordered]@{
    BaselineRef = $BaselineRef; BaselineOnly = [bool]$BaselineOnly; ApprovedWordingApplied = $applyWording
    PowerShell = $PSVersionTable.PSVersion.ToString(); Culture = 'en-US'; ReferenceDateUtc = $referenceDate
    Period = 'D90'; Cases = $before.Count; Modes = $modes
    DifferenceCount = @($differences).Count; Differences = @($differences)
}
$report | ConvertTo-Json -Depth 10 | Set-Content -LiteralPath "$destination/report.json"
if ($report.DifferenceCount) { throw "$($report.DifferenceCount) changed cases. See $destination/report.json" }
if ('Reviewed' -in $modes) { Copy-Item -LiteralPath "$destination/Reviewed.csv" -Destination "$destination/preview.csv" }
[pscustomobject]$report
