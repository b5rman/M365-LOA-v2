BeforeDiscovery {
    $cases = Get-Content "$PSScriptRoot/fixtures/AssessmentExamples.json" -Raw | ConvertFrom-Json -AsHashtable
}
BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentPresentationFixtures.ps1"
}
Describe 'Standalone assessment review' {
    It '<Id> keeps the facts needed for the decision' -ForEach @($cases | Where-Object Id -Like 'S*') {
        Test-WordingExample $_
    }
}
