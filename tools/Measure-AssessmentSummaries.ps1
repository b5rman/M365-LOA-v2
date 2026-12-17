#Requires -Version 7.0
<#
.SYNOPSIS
    Screen reviewed copy for editorial issues without returning any account text.
.DESCRIPTION
    Counts use whitespace tokens. Repeated amounts and missing warnings are
    review prompts. They cannot establish whether a financial decision is valid.
    Supply the corresponding snapshot coverage JSON for precise fallback counts.
#>
[CmdletBinding()]
param([Parameter(Mandatory)][string]$CsvPath, [string]$CoveragePath)
$ErrorActionPreference = 'Stop'
function New-SummaryCounter([int]$limit) {
    [ordered]@{ Count=0; Words=0; Sentences=0; LongestSentence=0; MaximumWords=0; AboveTarget=0; Target=$limit }
}
$stats = [ordered]@{
    Rows=0; Standalone=New-SummaryCounter 50; Combined=New-SummaryCounter 70; NoFinding=0
    Blank=0; RepeatedSentence=0; DuplicateAmounts=0; MissingWarnings=0; Unaligned=0
    UnknownVariants=$null; FallbackRows=$null; AboveTargetByTag=@{}
}
$coverage = if ($CoveragePath) { Get-Content -LiteralPath $CoveragePath -Raw | ConvertFrom-Json }
if ($CoveragePath) { $stats.UnknownVariants=0; $stats.FallbackRows=0 }
Import-Csv -LiteralPath $CsvPath | ForEach-Object {
    $row = $_
    if (!$stats.Rows) {
        foreach ($name in 'Assessment Summary','Assessment Details','All Tags') {
            if (!$row.PSObject.Properties[$name]) { throw "Missing $name in reviewed CSV." }
        }
    }
    $tags = @(($row.'All Tags' -split ';\s*').Where({ $_.Trim() }))
    $text = ([string]$row.'Assessment Summary').Trim()
    $detail = [string]$row.'Assessment Details'
    if ($CoveragePath) {
        $entry = $coverage[$stats.Rows]
        if (!$entry -or (@($entry.Findings | ForEach-Object Tag) -join '; ') -cne ($tags -join '; ')) { throw 'Coverage order differs from the CSV.' }
        if ($entry.Status -notin 'NoFinding','Reviewed') { $stats.FallbackRows++ }
        foreach ($finding in $entry.Findings) { if (!$finding.Supported) { $stats.UnknownVariants++ } }
    }
    $stats.Rows++
    if (!$text) { $stats.Blank++ }
    if ($tags.Count -eq 0) { $stats.NoFinding++; return }
    $segments = $detail -split ' \| '
    if ($segments.Count -ne $tags.Count -or $segments.Where({!$_.Trim()}).Count) { $stats.Unaligned++ }
    $group = if ($tags.Count -gt 1) { $stats.Combined } else { $stats.Standalone }
    $group.Count++
    if (!$text) { return }
    $words = ($text -split '\s+').Count
    $group.Words += $words
    $group.MaximumWords = [math]::Max($words, $group.MaximumWords)
    if ($words -gt $group.Target) {
        $group.AboveTarget++
        foreach ($tag in ($tags | Select-Object -Unique)) {
            if ($tag -cmatch '^[A-Z][A-Z_0-9]{0,60}$') { $stats.AboveTargetByTag[$tag]++ }
        }
    }
    $seen = @{}
    $repeat = $false
    foreach ($sentence in ($text -split '(?<=[.?!])\s+')) {
        $group.Sentences++
        $group.LongestSentence = [math]::Max(($sentence -split '\s+').Count, $group.LongestSentence)
        if ($seen[$sentence]) { $repeat = $true }
        $seen[$sentence] = $true
    }
    if ($repeat) { $stats.RepeatedSentence++ }
    $amounts = [regex]::Matches($text,'€\s*\d[\d,.]*\d')
    if ($amounts.Count -gt 1 -and @($amounts.Value | Select-Object -Unique).Count -lt $amounts.Count) { $stats.DuplicateAmounts++ }
    if (($row.'Mailbox Hold Evidence' -like 'Confirmed:*' -and $text -notmatch '\bhold\b') -or
        ($tags -contains 'GUEST_REVIEW' -and $tags -contains 'TEAMS_PHONE' -and $text -notmatch 'phone|calling') -or
        ($tags -contains 'UNLICENSED_DATA' -and $text -notmatch 'deletion|retention')) { $stats.MissingWarnings++ }
}
if (!$stats.Rows) { throw 'No reviewed rows found.' }
if ($CoveragePath -and @($coverage).Count -ne $stats.Rows) { throw 'Coverage row count differs from the CSV.' }
[pscustomobject]$stats
