# Records are a sequence, never a dictionary keyed by UPN. Keep array order, duplicate
# occurrences, object property order (including the CSV schema), types and nulls.
# Hashtable enumeration varies across processes, so sort only unordered map keys.
function ConvertTo-AssessmentValue($Value, [string]$Path) {
    if ($null -eq $Value) { return $null }
    $type = $Value.GetType().FullName
    if ($Value -is [string] -or $Value -is [bool]) { return $Value }
    if ($Value -is [ValueType]) {
        $format = if ($Value -is [datetime] -or $Value -is [datetimeoffset]) { 'o' } else { $null }
        return [ordered]@{ Type = $type; Value = $Value.ToString($format, [cultureinfo]::InvariantCulture) }
    }
    if ($Value -is [System.Collections.IDictionary]) {
        $keys = [string[]]@($Value.Keys)
        if ($Value -isnot [System.Collections.Specialized.IOrderedDictionary]) {
            [array]::Sort($keys, [StringComparer]::Ordinal)
        }
        $map = [ordered]@{}
        foreach ($key in $keys) {
            if ($Path -ceq 'Recommendations[].Metadata' -and $key -ceq 'Presentation') { continue }
            if ($Path -cin 'Plan.Phases[].Packages[].Users[]','Plan.ComplianceLane[].Users[]' -and
                $key -cin 'AssessmentSummary','AssessmentDetails') { continue }
            $map[$key] = ConvertTo-AssessmentValue $Value[$key] "$Path.$key"
        }
        return [ordered]@{ Type = $type; Value = $map }
    }
    if ($Value -is [System.Collections.IEnumerable]) {
        $items = @(foreach ($item in $Value) { ConvertTo-AssessmentValue $item "$Path[]" })
        return [ordered]@{ Type = $type; Items = $items }
    }
    $fields = [ordered]@{}
    foreach ($property in $Value.PSObject.Properties) {
        if ($Path -ceq 'Row' -and $property.Name -cin 'Assessment Summary','Assessment Details') { continue }
        if ($Path -cin 'Plan.Phases[].Packages[]','Plan.ComplianceLane[]' -and $property.Name -ceq 'DisplayEvidence') { continue }
        $fields[$property.Name] = ConvertTo-AssessmentValue $property.Value "$Path.$($property.Name)"
    }
    return [ordered]@{ Type = $type; Value = $fields }
}

function ConvertTo-AssessmentRecord {
    [CmdletBinding()]
    param([Parameter(ValueFromPipeline, Mandatory)]$Case)
    process {
        $record = [ordered]@{ CaseId = $Case.CaseId }
        foreach ($name in 'Row','Recommendations','Target','Plan') {
            $record[$name] = ConvertTo-AssessmentValue $Case.$name $name
        }
        ConvertTo-Json -InputObject $record -Depth 80 -Compress -WarningAction Stop
    }
}

function Import-AssessmentCsvRecord([string]$Path) {
    $index = 0
    Import-Csv -LiteralPath $Path | ForEach-Object {
        $index++
        $_.PSObject.Properties.Remove('Assessment Summary')
        $_.PSObject.Properties.Remove('Assessment Details')
        ConvertTo-Json -InputObject ([ordered]@{ CaseId = "CSV-$index"; Row = $_ }) -Compress -Depth 4
    }
}

function Compare-AssessmentSnapshot {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Baseline,
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Candidate
    )
    for ($i = 0; $i -lt [math]::Max($Baseline.Count, $Candidate.Count); $i++) {
        if ([string]::Equals($Baseline[$i], $Candidate[$i], [StringComparison]::Ordinal)) { continue }
        $before = if ($i -lt $Baseline.Count) { ConvertFrom-Json $Baseline[$i] -AsHashtable -DateKind String }
        $after = if ($i -lt $Candidate.Count) { ConvertFrom-Json $Candidate[$i] -AsHashtable -DateKind String }
        $changed = foreach ($name in 'CaseId','Row','Recommendations','Target','Plan') {
            $a = ConvertTo-Json $before.$name -Compress -Depth 80
            $b = ConvertTo-Json $after.$name -Compress -Depth 80
            if (-not [string]::Equals($a, $b, [StringComparison]::Ordinal)) { $name }
        }
        [pscustomobject]@{
            Occurrence = $i + 1; BaselineCase = $before.CaseId; CandidateCase = $after.CaseId
            Changed = @($changed)
        }
    }
}
