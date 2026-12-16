BeforeAll {
    $measure = "$PSScriptRoot/../tools/Measure-AssessmentSummaries.ps1"
}
Describe 'Aggregate assessment review' {
    It 'counts by finding, screens warnings and never outputs account copy' {
        $path = "$TestDrive/input.csv"
        @'
"All Tags","Assessment Summary","Assessment Details","Mailbox Hold Evidence"
"X","ExamplePrivate account. ExamplePrivate account.","One.",""
"A; B","Check usage. Compare €72.00. Separately compare €72.00.","Two.","Confirmed: litigation hold"
"UNKNOWN","","Legacy.",""
"","No license.","",""
'@ | Set-Content $path
        $result = & $measure -CsvPath $path
        $result.Standalone.Count | Should -Be 2
        $result.Standalone.LongestSentence | Should -Be 2
        $result.Combined.Count | Should -Be 1
        $result.Combined.Words | Should -Be 7
        $result.NoFinding | Should -Be 1
        $result.RepeatedSentence | Should -Be 1
        $result.DuplicateAmounts | Should -Be 1
        $result.Blank | Should -Be 1
        $result.MissingWarnings | Should -Be 1
        $result.Unaligned | Should -Be 1
        ($result | ConvertTo-Json -Depth 6) | Should -Not -Match 'ExamplePrivate'
    }
    It 'rejects a legacy file to avoid a misleading all-clear' {
        Set-Content "$TestDrive/legacy.csv" "Assessment,All Tags`nOld,X"
        { & $measure -CsvPath "$TestDrive/legacy.csv" } | Should -Throw '*Assessment Summary*'
    }
}
