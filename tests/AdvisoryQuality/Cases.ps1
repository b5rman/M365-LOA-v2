# Fresh process per arm. The fixture and production files come from the selected tree.
#Requires -Version 7.7
param([Parameter(Mandatory)][string]$Root,[Parameter(Mandatory)][string]$OutputPath,
    [ValidateSet('Legacy','Reviewed')][string]$Mode,
    [ValidateSet('Frozen','Repeat','Candidate')][string]$Role,[string]$Day)
$ErrorActionPreference='Stop'
[CultureInfo]::CurrentCulture=[cultureinfo]'en-US'
[CultureInfo]::CurrentUICulture=[cultureinfo]'en-US'
if ([datetime]::UtcNow.ToString('yyyy-MM-dd') -ne $Day) { throw 'Fixture date drift' }
$Root=(Resolve-Path $Root).Path
Set-Location $Root
. "$Root/tests/AssessmentCases.ps1"
. "$Root/tests/AssessmentPresentationFixtures.ps1"
. "$Root/tools/AssessmentParity.ps1"
$pin=Get-Content "$PSScriptRoot/../fixtures/AdvisoryDecisions.json" -Raw|ConvertFrom-Json -AsHashtable
foreach($name in 'Helpers','TargetLicense','RemediationEngine','OutputWriter','AssessmentText'){
    Import-Module "$Root/modules/$name.psm1" -DisableNameChecking
}
$actions=Import-RemediationActions -Path "$Root/remediation/RemediationActions.json"
$catalogue=Initialize-SkuData -ScriptRoot $Root
$seen=[Collections.Generic.List[object]]::new()
$global:advisoryProducers=[Collections.Generic.List[object]]::new()
$engine="$Root/modules/ScenarioEngine.psm1"
$location=@(Select-String -LiteralPath $engine -SimpleMatch '$allResults.Add($rec)')
if ($location.Count -ne 1){throw 'Ambiguous producer location'}
$null=Set-PSBreakpoint -Script $engine -Line $location[0].LineNumber -Action ([scriptblock]::Create(
    '$global:advisoryProducers.Add(@{Producer=$scenario._SourceFile;Object=$rec})'))
$reviewed=$Mode -eq 'Reviewed'
$rows=[Collections.Generic.List[object]]::new()
$path=Join-Path $OutputPath "$Role-$Mode"
$index=0
Invoke-AssessmentGrid -IncludeAssessmentText:$reviewed | ForEach-Object {
    $c=$_
    $refs=$global:advisoryProducers.ToArray()
    $global:advisoryProducers.Clear()
    if($refs.Count -ne $c.Recommendations.Count) { throw "Missing producers at $($c.CaseId)" }
    $tags=@($c.Recommendations | ForEach-Object Tag)
    $pinKey="$($c.CaseId)=$($tags -join ',')"
    if($pinKey -cne $pin.Grid[$index]){throw "Unknown sequence $pinKey"}
    $index++
    $winner=Get-WinningRecommendation -Recommendations $c.Recommendations
    $before=ConvertTo-AssessmentValue $c.Recommendations 'Before'
    $raw=ConvertTo-AssessmentValue $c.Row 'Audit'
    $state='Legacy'
    if ($reviewed) {
        $state=Add-LoaAssessmentPresentation -Context $c.Context -Recommendations $c.Recommendations -Row $c.Row -ReportPeriod $c.ReportPeriod
        if($state -notin 'NoFinding','Reviewed','Partial'){throw "Unexpected $state at $($c.CaseId)"}
    }
    $owners=@(for($i=0;$i -lt $refs.Count;$i++){
        $rec=$c.Recommendations[$i]
        $source=$refs[$i].Producer
        if (!$pin.Producers.Contains($source) -or ![object]::ReferenceEquals($rec,$refs[$i].Object)){throw "Detached finding $source"}
        $finding=if($reviewed){ Get-LoaFindingText -Context $c.Context -Recommendation $rec -Row $c.Row -ReportPeriod $c.ReportPeriod -Ordinal $i }
        [ordered]@{File=$source;Ordinal=$i;Primary=[object]::ReferenceEquals($rec,$winner)
            Tag=$rec.Tag;Decision=$pin.Producers[$source].Decision;Variant=ConvertTo-AssessmentValue $finding.Variant 'Variant';Supported=$finding.Supported}
    })
    $plan=Build-RemediationPlan -UserRows @($c.Row) -ActionData $actions -SkuData $catalogue -WarningAction Stop -IncludePresentation:$reviewed
    $target=Build-TargetLicenseModel -UserRow $c.Row -SkuData $catalogue
    $rows.Add($c.Row)
    $seen.Add($pinKey)
    # Use a distinct path so the existing Legacy comparator's display-field exclusions do not apply.
    $all=[ordered]@{Case=$c.CaseId;Owners=$owners;Before=$before;Raw=$raw
        Result=ConvertTo-AssessmentValue ([ordered]@{Status=$state;Cards=$c.Recommendations;Row=$c.Row;Plan=$plan;Target=$target}) 'Full'}
    $all|ConvertTo-Json -Depth 94 -Compress -WarningAction Stop
} | Set-Content "$path.jsonl" -Encoding utf8NoBOM
if ($index -ne 306) {throw 'Incomplete reference'}
$csv=Export-LicenseOptimizationCsv -Rows $rows.ToArray() -OutputFolder $OutputPath -Timestamp "$Role-$Mode"
$roundtrip=@(Import-Csv $csv)
if ($roundtrip.Count -ne $index) {throw 'CSV population changed'}
$examples=Get-Content "$Root/tests/fixtures/AssessmentExamples.json" -Raw|ConvertFrom-Json -AsHashtable
$exampleIndex=0
foreach ($example in $examples) {
    $key="$($example.Id)=$($example.Tags -join ',')"
    if ($key -cne $pin.Examples[$exampleIndex++]) {throw "Unknown wording example $key"}
    if($reviewed) {
        $params=New-WordingExample $example
        $result=New-LoaAssessmentPresentation @params
        if($result.Status -notin 'Reviewed','NoFinding') {throw "Missing review $key"}
        [ordered]@{Id=$key;Result=ConvertTo-AssessmentValue $result 'Example'}|ConvertTo-Json -Compress -Depth 65 -WarningAction Stop|Add-Content "$path.examples"
    }
}
if($exampleIndex -ne 90 -or [datetime]::UtcNow.ToString('yyyy-MM-dd') -ne $Day){throw 'Incomplete examples or clock drift'}
@{Root=$Root;Role=$Role;Mode=$Mode;Date=$Day;Nonce=[guid]::NewGuid().ToString('N')
    InputHash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes([IO.File]::ReadAllText("$Root/tests/AssessmentCases.ps1").ReplaceLineEndings())));Cases=$index;Examples=$exampleIndex
    Csv=(Get-FileHash $csv).Hash;Process=$PID}|ConvertTo-Json|Set-Content "$path.identity"
