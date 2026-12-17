using module ../modules/Classes.psm1
function New-WordingExample {
    param($Case)
    $ctx = [UserContext]@{ IsLicensed=$true; IsAccountEnabled=$true; SkuList=@('SPE_E3') }
    foreach ($key in $Case.Context.Keys) { $ctx.$key = $Case.Context[$key] }
    $records = @(foreach ($tag in $Case.Tags) {
        $facts = $Case.Facts[$tag] ?? @{}
        $item = [Recommendation]@{Tag=$tag; Text="Supporting evidence for $tag."; Metadata=@{Presentation=$facts}}
        if ($facts.Savings) { $item.Savings = $facts.Savings }
        $item
    })
    $row = [pscustomobject]@{
        'Estimated Annual Savings (EUR)'=[decimal]$Case.Savings
        'Estimated Compliance Cost (EUR)'=[decimal]$Case.Cost
        'Assessment'=($records | ForEach-Object Text) -join ' | '
        'All Tags'=$Case.Tags -join '; '
    }
    if ($records.Count -eq 1) { $records[0].Savings = $row.'Estimated Annual Savings (EUR)' }
    @{Context=$ctx; Row=$row; Recommendations=$records; ReportPeriod='D90'}
}
function Test-WordingExample {
    param($Case)
    $params = New-WordingExample $Case
    $result = New-LoaAssessmentPresentation @params
    $result.Status | Should -BeIn 'Reviewed','NoFinding'
    foreach ($fact in $Case.Required) {
        $result.Summary | Should -Match ([regex]::Escape($fact)) -Because "$($Case.Id) needs '$fact'"
    }
    if ($Case.Tags.Count) {
        ($result.Details -split ' \| ').Count | Should -Be $Case.Tags.Count
    }
    $result.Summary | Should -Not -Match ' \| |policy/policies|UserMailbox mailbox| and \.|, \.|for and |  +'
    if ($Case.Id -eq 'S11') { $result.Details | Should -Not -Match 'before removing the license' }
    if ($Case.Id -eq 'C04') {
        ([regex]::Matches($result.Summary, '77\.28')).Count | Should -Be 1
        foreach ($part in ($result.Details -split ' \| ')) { $part | Should -Match 'hold' }
    }
    if ($Case.Id -eq 'C02') { ($result.Details -split ' \| ')[-1] | Should -Match 'phone' }
    if ($Case.Id -eq 'C22') { $result.Summary | Should -BeExactly $Case.Expected }
}
