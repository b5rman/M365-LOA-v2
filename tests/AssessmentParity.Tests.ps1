using module ../modules/Classes.psm1

Describe 'Assessment parity' {
    BeforeAll {
        . "$PSScriptRoot/../tools/AssessmentParity.ps1"
        function New-ParitySample {
            foreach ($value in 10d,20d,30d) {
                [pscustomobject]@{
                    CaseId = 'Repeated'
                    Row = [pscustomobject]@{
                        'User Principal Name' = if ($value -eq 10d) { '' } else { 'same@example.test' }
                        'Estimated Annual Savings (EUR)' = $value
                        'All Tags' = 'A;B;A'
                        Assessment = 'Exchange Online mailbox data is not available for this account'
                    }
                    Recommendations = @([pscustomobject]@{ Metadata = @{ Claim = 'A' } })
                    Plan = @{ Phases = @(@{ Packages = @(@{ Tags = @('A'); Steps = 'Verify access' }) }) }
                }
            }
        }
        function Compare-Samples($left, $right) {
            Compare-AssessmentSnapshot -Baseline @($left | ConvertTo-AssessmentRecord) -Candidate @($right | ConvertTo-AssessmentRecord)
        }
    }

    BeforeEach {
        $baseline = @(New-ParitySample)
        $candidate = @(New-ParitySample)
    }
    It 'AcceptsIdenticalInputs' {
        @(Compare-Samples $baseline $candidate).Count | Should -Be 0
    }
    It 'applies only the approved evidence string on the baseline and still detects a cent or a text change' {
        $fixture=Get-Content "$PSScriptRoot/fixtures/ApprovedAssessmentWording.json" -Raw | ConvertFrom-Json -AsHashtable
        $old=@($fixture.Evidence.Keys)[0]
        $baseline[0] | Add-Member NoteProperty Target ([pscustomobject]@{Evidence=$old})
        $candidate[0] | Add-Member NoteProperty Target ([pscustomobject]@{Evidence=$fixture.Evidence[$old]})
        $expected=@(ConvertTo-ApprovedAssessmentBaseline @($baseline | ConvertTo-AssessmentRecord) $fixture)
        @(Compare-AssessmentSnapshot $expected @($candidate | ConvertTo-AssessmentRecord)).Count | Should -Be 0
        $candidate[0].Row.'Estimated Annual Savings (EUR)' += 0.01d
        @(Compare-AssessmentSnapshot $expected @($candidate | ConvertTo-AssessmentRecord)).Count | Should -Be 1
        $candidate[0].Row.'Estimated Annual Savings (EUR)' -= 0.01d
        $candidate[0].Target.Evidence += ' changed'
        @(Compare-AssessmentSnapshot $expected @($candidate | ConvertTo-AssessmentRecord)).Count | Should -Be 1
    }
    It 'DetectsOneCentDrift' {
        $candidate[1].Row.'Estimated Annual Savings (EUR)' += 0.01d
        $candidate[2].Row.'Estimated Annual Savings (EUR)' -= 0.01d
        @(Compare-Samples $baseline $candidate).Count | Should -Be 2
    }
    It 'RejectsChangedTagOrder' {
        $candidate[0].Row.'All Tags' = 'A;A;B'
        @(Compare-Samples $baseline $candidate).Count | Should -Be 1
    }
    It 'RejectsMissingRow' {
        @(Compare-Samples $baseline $candidate[0..1]).Count | Should -Be 1
    }
    It 'RejectsChangedRemediationOwner' {
        $candidate[2].Plan.Phases[0].Packages[0].Tags[0] = 'B'
        @(Compare-Samples $baseline $candidate).Count | Should -Be 1
    }
    It 'RejectsChangedMarker' {
        $candidate[0].Row.Assessment = 'Exchange Online mailbox data is unavailable for this account'
        @(Compare-Samples $baseline $candidate).Count | Should -Be 1
    }
    It 'Rejects numeric strings in place of typed amounts and changes to existing metadata' {
        $candidate[0].Row.'Estimated Annual Savings (EUR)' = '10'
        $candidate[1].Recommendations[0].Metadata.Claim = 'a'
        @(Compare-Samples $baseline $candidate).Count | Should -Be 2
    }
    It 'Ignores display columns and only the reserved recommendation metadata entry' {
        $candidate[0].Row | Add-Member -NotePropertyMembers @{ 'Assessment Summary' = 'Check'; 'Assessment Details' = 'Detail' }
        $candidate[0].Recommendations[0].Metadata.Presentation = @{ Variant = 'A' }
        @(Compare-Samples $baseline $candidate).Count | Should -Be 0
        $candidate[0].Plan.Presentation = 'unexpected'
        @(Compare-Samples $baseline $candidate).Count | Should -Be 1
    }
    It 'Ignores only package and member presentation transport in both lanes' {
        foreach ($sample in $baseline[0],$candidate[0]) {
            $sample.Plan.Phases[0].Packages = @([pscustomobject]@{ Users = @(@{ Rec = 'raw' }); Steps = 'Verify access' })
            $sample.Plan.ComplianceLane = @([pscustomobject]@{ Users = @(@{ Rec = 'raw' }); Steps = 'Verify coverage' })
        }
        foreach ($package in $candidate[0].Plan.Phases[0].Packages[0],$candidate[0].Plan.ComplianceLane[0]) {
            $package | Add-Member -NotePropertyName DisplayEvidence -NotePropertyValue @{ ExchangeVerified = $true }
            $package.Users[0].AssessmentSummary = 'Review'
            $package.Users[0].AssessmentDetails = 'Detail'
        }
        @(Compare-Samples $baseline $candidate).Count | Should -Be 0
        $candidate[0].Plan.ComplianceLane[0].Steps = 'Propose coverage'
        $candidate[1].Plan.Phases[0].Packages[0].Steps = 'Approve access'
        @(Compare-Samples $baseline $candidate).Count | Should -Be 2
    }

    It 'Preserves a single null array element and the order of dictionary entries in an ordered map' {
        $baseline[0].Recommendations[0].Metadata.X = @(,$null)
        $candidate[0].Recommendations[0].Metadata.X = @()
        $baseline[1].Recommendations[0].Metadata.X = [ordered]@{ a = 1; b = 2 }
        $candidate[1].Recommendations[0].Metadata.X = [ordered]@{ b = 2; a = 1 }
        @(Compare-Samples $baseline $candidate).Count | Should -Be 2
    }

    It 'Compares serialized CSV fields and order even with repeated identifiers and multiline display text' {
        $candidate[0].Row | Add-Member -NotePropertyMembers @{ 'Assessment Summary' = "Review`n`naccess"; 'Assessment Details' = 'Check, "verify"' }
        $candidate[1].Row.'All Tags' = 'A;B'
        $baseline.Row | Export-Csv "$TestDrive/baseline.csv"
        $candidate.Row | Export-Csv "$TestDrive/candidate.csv"
        $before = @(Import-AssessmentCsvRecord "$TestDrive/baseline.csv")
        $after = @(Import-AssessmentCsvRecord "$TestDrive/candidate.csv")
        $after.Count | Should -Be 3
        $changes = @(Compare-AssessmentSnapshot $before $after)
        $changes.Count | Should -Be 1
        $changes[0].Occurrence | Should -Be 2
    }
}

Describe 'Synthetic assessment cases' {
    BeforeAll {
        . "$PSScriptRoot/AssessmentCases.ps1"
        Import-Module "$PSScriptRoot/../modules/RemediationEngine.psm1" -DisableNameChecking
        $actions = Import-RemediationActions -Path "$PSScriptRoot/../remediation/RemediationActions.json"
    }
    It 'Evaluates the 300 combinations and six focused overrides without dropping any account' {
        $grid = @(Invoke-AssessmentGrid)
        $grid.Count | Should -Be 306
        @($grid.CaseId | Sort-Object -Unique).Count | Should -Be 306
        @($grid | Where-Object { @($_.Row.psobject.Properties).Count -ne 124 }).Count | Should -Be 0
        $grid[0].Row.'Assigned Licenses' | Should -Be 'SPE_E3'
        $grid[7].Row.'Assigned Licenses' | Should -Be 'SPE_E3; MCOEV'
        $grid[0].Row.'License Friendly Names' | Should -BeExactly 'Microsoft 365 E3'
        $grid[7].Row.'License Friendly Names' | Should -BeExactly 'Microsoft 365 E3; Microsoft Teams Phone Standard'
        $grid[8].Row.'Assigned Licenses' | Should -BeExactly 'SPE_E5; POWER_BI_PRO'
        $grid[8].Row.'License Friendly Names' | Should -BeExactly 'Microsoft 365 E5; Power BI Pro'
        $grid[304].Row.'All Tags' | Should -Match 'UNLICENSED_DATA'
        $grid[304].Context.MailboxSizeMB | Should -Be 44
        $grid[304].Context.SkuList.Count | Should -Be 0
        $grid[304].Row.'License Friendly Names' | Should -BeExactly '[UNLICENSED]'
    }
    It 'Routes the incremental Teams Phone claim by raw marker and keeps a separate contributor' {
        $row = [pscustomobject]@{
            'User Principal Name' = 'sample@example.test'
            'All Tags' = 'SUITE_INVERSION;TEAMS_PHONE_RIGHTSIZE;ENTRA_P2_DOWNGRADE'
            'Savings Breakdown' = 'SUITE_INVERSION=27.36;TEAMS_PHONE_RIGHTSIZE=47.04;ENTRA_P2_DOWNGRADE=32.76'
            'Estimated Annual Savings (EUR)' = 107.16d; 'Estimated Compliance Cost (EUR)' = 0d
            Assessment = 'Options | These are alternative uses of the same Teams Phone license | Separate option'
            'Assessment Summary' = 'Review the account'
            'Assessment Details' = 'Option A | Option B | Option C'
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $actions
        $pkg = @($plan.Phases.Packages)
        $pkg.Count | Should -Be 1
        $pkg[0].Action | Should -BeExactly $actions.Actions.TEAMS_PHONE_RIGHTSIZE.Action
        $pkg[0].Steps | Should -Match '107\.16.*74\.40.*32\.76'
        $row.'Assessment Details' = $row.Assessment
        $row.Assessment = 'A | B | C'
        $other = Build-RemediationPlan -UserRows @($row) -ActionData $actions
        @($other.Phases.Packages)[0].Action | Should -BeExactly $actions.Actions.SUITE_INVERSION.Action
    }

    It 'Counts DLP, hold, free and paid disabled accounts separately from their display copy' {
        Import-Module "$PSScriptRoot/../modules/SummaryEngine.psm1" -DisableNameChecking
        $sample = Invoke-AssessmentGrid -CaseId disabledPlain/SPE_E3
        $rows = foreach ($index in 1..4) {
            $row = $sample.Row | Select-Object *
            $row.'User Principal Name' = "sample$index@example.test"
            $row | Add-Member -NotePropertyName 'Assessment Summary' -NotePropertyValue 'Review access'
            $row
        }
        $rows[0].Assessment = 'Removal is not proposed while this is open. Verify the remaining Exchange DLP licence.'
        $rows[0].'Remediation Ineligible Tags' = 'DISABLED_ACCOUNT_REVIEW'
        $rows[1].'Remediation Ineligible Tags' = 'DISABLED_ACCOUNT_REVIEW'
        $rows[2].'Assigned Licenses' = 'FREE'
        $rows[3].'Assigned Licenses' = 'SPE_E3'
        $rows[3].'Assessment Summary' = $rows[0].Assessment
        $free = [System.Collections.Generic.HashSet[string]]::new()
        $null = $free.Add('FREE')
        $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{}
        $file = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp '20261215_000000' -SkuInventoryData @{ FreeSkuSet = $free } 6>$null
        $text = Get-Content -LiteralPath $file -Raw
        foreach ($kind in 'DLP review','hold review','free SKU','paid SKU') {
            $text | Should -Match "Disabled accounts \($kind\)\s+: 1 "
        }
    }

    It 'Uses the raw Exchange verification state when reviewed fields disagree (<Reason>)' -ForEach @(
        @{ Reason = 'missing mailbox'; Marker = 'Exchange Online mailbox data is not available for this account' }
        @{ Reason = 'remote hold'; Marker = 'its hold state cannot be read from Microsoft 365' }
        @{ Reason = 'remote primary'; Marker = 'Exchange Online primary-mailbox data is not available for this account' }
        @{ Reason = 'no connection'; Marker = ''; Missing = 'EXOConfig' }
        @{ Reason = 'verified'; Marker = '' }
    ) {
        $row = [pscustomobject]@{
            'User Principal Name' = 'test@example.test'; 'All Tags' = 'DISABLED_ACCOUNT'
            'Estimated Annual Savings (EUR)' = 12d; 'Estimated Compliance Cost (EUR)' = 0d
            Assessment = $Marker; 'Missing Data Sources' = $Missing
            'Assessment Summary' = 'Review the account'
            'Assessment Details' = if ($Reason -eq 'verified') { 'its hold state cannot be read from Microsoft 365' } else { '' }
        }
        $plan = Build-RemediationPlan -UserRows @($row) -ActionData $actions
        $checks = $plan.Phases[0].Packages[0].Prerequisites -join ' '
        if ($Reason -eq 'verified') { $checks | Should -Match 'already verified by the audit' }
        else { $checks | Should -Match 'could not be verified by the audit' }
    }
}
