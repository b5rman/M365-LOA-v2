# Explicit offline evidence run. Fresh trees and processes for every mode.
#Requires -Version 7.7
param([Parameter(Mandatory)][string]$Destination,
    [ValidatePattern('^[0-9a-f]{40}$')][string]$Reference='de739f3cb7f3c8bdf3fc9c3cce2012cd6b6f96e2')
$ErrorActionPreference='Stop'
$root=(Resolve-Path "$PSScriptRoot/../..").Path
. "$PSScriptRoot/../ConsultantReview/Compare.ps1"
. "$PSScriptRoot/Compare.ps1"
$dest=(New-Item $Destination -ItemType Directory).FullName
$pinPath=Join-Path $dest 'AdvisoryDecisions.json'
Copy-Item -LiteralPath "$root/tests/fixtures/AdvisoryDecisions.json" -Destination $pinPath
$pinHash=(Read-AdvisoryPin $pinPath).Hash
$zip="$dest/frozen.zip"
$baseline="$dest/reference"
git -C $root archive --format=zip -o $zip $Reference modules scenarios data remediation tests/AssessmentCases.ps1 tests/AssessmentPresentationFixtures.ps1 tests/fixtures/AssessmentExamples.json tools/SeatSweep.Grid.psd1 tools/AssessmentParity.ps1
if ($LASTEXITCODE){throw 'Reference unavailable'}
[IO.Compression.ZipFile]::ExtractToDirectory($zip,$baseline)
$day=[datetime]::UtcNow.ToString('yyyy-MM-dd')
foreach($file in 'tests/AssessmentCases.ps1','tests/AssessmentPresentationFixtures.ps1','tests/fixtures/AssessmentExamples.json','tools/SeatSweep.Grid.psd1','tools/AssessmentParity.ps1'){
    $a=[IO.File]::ReadAllText("$root/$file").ReplaceLineEndings()
    $b=[IO.File]::ReadAllText("$baseline/$file").ReplaceLineEndings()
    if ($a -cne $b){throw "Changed inputs $file"}
}
$nonces=[Collections.Generic.HashSet[string]]::new()
foreach($mode in 'Reviewed','Legacy'){
    foreach($role in 'Frozen','Repeat','Candidate'){
        $tree=if ($role -eq 'Candidate'){$root}else{$baseline}
        $path="$dest/$role-$mode"
        & "$PSHOME/pwsh.exe" -NoProfile -File "$PSScriptRoot/Cases.ps1" -Root $tree -OutputPath $dest -PinPath $pinPath -Day $day -Mode $mode -Role $role
        if($LASTEXITCODE){throw "Capture failed $role $mode"}
        $identity=Get-Content "$path.identity" -Raw|ConvertFrom-Json -AsHashtable
        if ($identity.PinHash -cne $pinHash -or $identity.Date -cne $day) {throw 'Changed worker inputs'}
        if ($identity.Root -cne (Resolve-Path $tree).Path -or $identity.Role -cne $role -or $identity.Mode -cne $mode){throw 'Wrong worker'}
        Assert-AdvisoryCapture $identity $dest $nonces
        if ($role -eq 'Frozen') { $frozen=$identity;continue }
        Assert-AdvisoryArms $frozen $identity -Repeat:($role -eq 'Repeat')
        $changes=@(
            Compare-AdvisoryFile "$dest/Frozen-$mode.jsonl" "$path.jsonl"
            if ($identity.Csv -cne $frozen.Csv) {'/csv'}
            if ($mode -eq 'Reviewed' -and $identity.ExampleHash -cne $frozen.ExampleHash){'/examples'}
        )
        ConvertTo-Json -InputObject $changes|Set-Content "$path.changes"
        if ($changes.Count){throw "$role $mode differences: $($changes.Count)"}
    }
}
