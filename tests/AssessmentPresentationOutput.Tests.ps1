using module ../modules/Classes.psm1
BeforeAll {
    Import-Module "$PSScriptRoot/../modules/AssessmentText.psm1" -Force
    . "$PSScriptRoot/AssessmentCases.ps1"
    $seats = @(Invoke-AssessmentGrid -CaseId 'gMbxCaMdo/SPE_E3+MCOEV','nonGuestEmailOnly/SPE_E3','nonGuestSharedMbxHold/SPE_E5','nonGuestDormantAdminHold/O365_BUSINESS_PREMIUM')
}
Describe 'Final account export' {
    It 'defaults new audits to Reviewed and keeps an explicit Legacy rollback in both output profiles' {
        # Exercise the shipped parameter binder without running collection or connecting to a tenant.
        $scriptPath=Join-Path $PSScriptRoot '../Invoke-M365LOA.ps1'
        $ast=[Management.Automation.Language.Parser]::ParseFile($scriptPath,[ref]$null,[ref]$null)
        $bind=[scriptblock]::Create($ast.ParamBlock.Extent.Text + [Environment]::NewLine + '$AssessmentTextMode')
        foreach ($profileName in 'Standard','Secure') {
            (& $bind -OutputFolder $TestDrive -OutputProfile $profileName) | Should -BeExactly 'Reviewed'
            (& $bind -OutputFolder $TestDrive -OutputProfile $profileName -AssessmentTextMode Legacy) | Should -BeExactly 'Legacy'
        }
    }
    It 'reports an unavailable Copilot report from the actual watchlist scenario' {
        $case=Invoke-AssessmentGrid -CaseId 'nonGuestActive/SPE_E3+Microsoft_365_Copilot' -WithoutCopilotReport
        $case.Row.'All Tags' | Should -Match COPILOT_WATCHLIST
        $case.Row.Assessment | Should -Match 'Copilot usage report was unavailable'
        $text=New-LoaAssessmentPresentation -Context $case.Context -Recommendations $case.Recommendations -Row $case.Row
        $text.Summary | Should -Match 'Copilot usage report was unavailable'
        $text.Summary | Should -Not -Match 'No Copilot activity'
    }
    It 'keeps C02 through C05 financials, field order and warnings in a CSV round trip' {
        $seats.Count | Should -Be 4
        $expected = @{
            # Telephone safeguards defer guest replacement. The E1 change keeps phone service.
            gMbxCaMdo=@(273.96d,'Office 365 E1','Defer the guest license replacement until phone coverage')
            nonGuestEmailOnly=@(371.64d,'E1','unknown')
            nonGuestSharedMbxHold=@(0,'hold','77.28')
            nonGuestDormantAdminHold=@(152.88d,'hold','22.92')
        }
        foreach ($seat in $seats) {
            $r=$seat.Row
            @($r.PSObject.Properties).Count | Should -Be 127
            if ($seat.Shape -eq 'gMbxCaMdo') {
                $r.'Savings Breakdown' | Should -BeExactly 'E3_TO_E1=273.96'
                $r.'Remediation Ineligible Tags' | Should -Match 'GUEST_REVIEW'
            }
            $snapshot=ConvertTo-Json $r -Depth 4 -Compress
            $result=Add-LoaAssessmentPresentation -Context $seat.Context -Recommendations $seat.Recommendations -Row $r -ReportPeriod D90
            $result | Should -Be 'Reviewed'
            $r.'Estimated Annual Savings (EUR)' | Should -Be $expected[$seat.Shape][0]
            $r.'Assessment Summary' | Should -Match $expected[$seat.Shape][1]
            $r.'Assessment Summary' | Should -Match $expected[$seat.Shape][2]
            @($r.PSObject.Properties).Count | Should -Be 129
            ($r | Select-Object -Property * -ExcludeProperty 'Assessment Summary','Assessment Details' | ConvertTo-Json -Depth 4 -Compress) | Should -BeExactly $snapshot
        }
        $export = Export-LicenseOptimizationCsv -Rows $seats.Row -OutputFolder $TestDrive
        $rows = @(Import-Csv $export)
        $rows.Count | Should -Be 4
        for ($i=0; $i -lt 4; $i++) {
            $rows[$i].'All Tags' | Should -BeExactly $seats[$i].Row.'All Tags'
            $rows[$i].'Assessment Details' | Should -BeExactly $seats[$i].Row.'Assessment Details'
        }
    }
    It 'keeps both headers and subsequent rows when the first formatter fails' {
        Mock New-LoaAssessmentPresentation -ModuleName AssessmentText { throw 'Synthetic failure' }
        $row=[pscustomobject]@{Assessment='kept'}
        Add-LoaAssessmentPresentation -Context ([UserContext]::new()) -Recommendations @() -Row $row -ReportPeriod D30 | Should -Be 'Failed'
        ($row.PSObject.Properties.Name -join ',') | Should -BeExactly 'Assessment,Assessment Summary,Assessment Details'
        $row.Assessment | Should -Be 'kept'
        $row.'Assessment Summary' | Should -BeNullOrEmpty
    }
}
