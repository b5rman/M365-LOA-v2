# RemediationDoc.Tests.ps1 -- PS-side tests for the remediation proposal generator.
# -PayloadOnly keeps node out of the test path; the docx step is covered by the
# real-data smoke in the plan's final task.
BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\M365-RemediationDoc.ps1"

    function script:New-DocFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'a@contoso.com'; 'Display Name' = 'Alice'; 'Department' = 'Sales'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'
                'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'
                'Annual License Cost (EUR)' = '500'
                'Assessment' = 'Account sign-in is blocked -- review whether the license can be removed.'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'b@contoso.com'; 'Display Name' = 'Bob'; 'Department' = 'IT'
                'All Tags' = 'CA_COMPLIANCE'
                'Estimated Annual Savings (EUR)' = '0'
                'Estimated Compliance Cost (EUR)' = '74'
                'Assigned Licenses' = 'Office 365 E1'
                'Annual License Cost (EUR)' = '300'
                'Assessment' = 'Covered by a Conditional Access policy requiring Entra ID P1.'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_SkuInventory_$Ts.csv") -NoTypeInformation -Encoding UTF8
        return $Folder
    }
}

Describe 'M365-RemediationDoc.ps1 -- payload generation' {
    BeforeAll {
        $script:folder = New-DocFixtureRun -Folder (Join-Path $TestDrive 'doc1')
        & $script:scriptPath -OutputFolder $script:folder -CustomerName 'Contoso' -PayloadOnly *> $null
        $script:payloadPath = Join-Path $script:folder 'M365_RemediationProposal_20990101_000000.json'
    }

    It 'Writes the payload JSON named with the run timestamp' {
        Test-Path $script:payloadPath | Should -BeTrue
    }

    It 'Payload carries plan, customer, run metadata -- and never the hourly rate' {
        $raw = Get-Content $script:payloadPath -Raw
        $p = $raw | ConvertFrom-Json
        $p.customerName | Should -Be 'Contoso'
        $p.reportDate | Should -Be '01/01/2099'
        $p.runStamp | Should -Be '20990101_000000'
        @($p.plan.Phases).Count | Should -Be 3
        $p.plan.Totals.SavingsEUR | Should -BeGreaterThan 0
        $raw | Should -Not -BeLike '*HourlyRate*'
    }

    It 'Payload pool package carries the deadline string' {
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $pool = $p.plan.Phases[0].Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool.DeadlineDate | Should -Be '27/06/2099'
    }

    It 'Payload Totals.UserCount is a distinct real-people count (excludes pool, includes compliance-only)' {
        # Fixture: Alice (savings only) + Bob (compliance only, zero savings) = 2 real
        # people, plus 1 pool SKU row (SPE_E3) that must NOT be counted as a user --
        # this feeds the docx "recoverable license spend across N users" headline.
        # Bob has NO mapped savings tag, so this genuinely discriminates "includes
        # compliance-only members" from mere cross-lane dedup.
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $p.plan.Totals.UserCount | Should -Be 2
    }

    It 'Strips the per-user detail arrays from the payload (docx tables are package-level)' {
        # Users[] bloats the payload and the proposal does not print user lists --
        # only UserCount matters. The engine output keeps them; the payload drops them.
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $pkg = $p.plan.Phases[0].Packages | Select-Object -First 1
        $pkg.PSObject.Properties['Users'] | Should -BeNullOrEmpty
        $pkg.UserCount | Should -BeGreaterThan 0
    }

    It 'Payload carries the TargetLicense aggregate as the 5th plan key' {
        # $strippedPlan is a 4-key literal, so a 5th key must be added explicitly or the
        # whole License Right-Sizing section silently vanishes from the docx.
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $p.plan.PSObject.Properties['TargetLicense'] | Should -Not -BeNullOrEmpty
        $p.plan.TargetLicense | Should -Not -BeNullOrEmpty
    }

    It 'TargetLicense drops the per-user drill-down array (docx renders the cohort rollup only)' {
        # Users[] carries Name/UPN/Dept; the proposal is package/cohort level, so it is
        # stripped exactly like each package's Users[] -- this also keeps per-user
        # identifiers out of the docx payload entirely.
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $p.plan.TargetLicense.PSObject.Properties['Users'] | Should -BeNullOrEmpty
    }

    It 'TargetLicense carries the aggregate rollup fields the docx section reads' {
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $tl = $p.plan.TargetLicense
        $tl.PSObject.Properties['MixRows']              | Should -Not -BeNullOrEmpty
        $tl.PSObject.Properties['CurrentBaseAnnualEUR'] | Should -Not -BeNullOrEmpty
        $tl.PSObject.Properties['TargetBaseAnnualEUR']  | Should -Not -BeNullOrEmpty
        $tl.PSObject.Properties['OpportunityAnnualEUR'] | Should -Not -BeNullOrEmpty
        $tl.PSObject.Properties['CommittedAnnualEUR']   | Should -Not -BeNullOrEmpty
        $tl.PSObject.Properties['AdditionalAnnualEUR']  | Should -Not -BeNullOrEmpty
        $tl.PSObject.Properties['AssessedCount']        | Should -Not -BeNullOrEmpty
    }

    It 'TargetLicense marks the base-license-only money basis' {
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $p.plan.TargetLicense.MoneyBasis | Should -Be 'BaseLicenseOnly'
    }

    It 'TargetLicense carries the locked section-3.4 base-license disclaimer verbatim' {
        # The docx renders TargetLicense.Disclaimer directly (single source of truth =
        # T2a's $script:TargetLicenseDisclaimer). Pinning it end-to-end here locks the
        # locked copy across both PRs. ASCII only: "--" for dashes, plain apostrophes.
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $expected = "Base-license view only. Figures on this tab are the cost of each user's primary base suite (or base Exchange), not the full license stack. Do not add these totals to the plan's Optimization Potential -- that total already includes add-on reclaims, account removals, pool waste, and many of the same base moves under Committed. Committed = base moves this plan already packages; Additional = usage-based base candidates not yet in a package (review before acting)."
        $p.plan.TargetLicense.Disclaimer | Should -Be $expected
    }

    It 'Fails with a clear error when no LicenseOptimization CSV exists' {
        $empty = Join-Path $TestDrive 'empty'; New-Item -ItemType Directory $empty -Force | Out-Null
        { & $script:scriptPath -OutputFolder $empty -CustomerName 'X' -PayloadOnly *> $null } | Should -Throw '*LicenseOptimization*'
    }
}

Describe 'remediation-doc.js customer wording (Bruno 2026-07-20)' {
    It 'No customer-facing string mentions fixed-price (comments may document the internal model)' {
        # Effort/pricing is scoped separately; the deliverable must not pre-commit the
        # commercial model in customer text. Only CODE lines are checked -- the two
        # engineering comments explaining the no-hours design decision may stay.
        $codeLines = Get-Content "$PSScriptRoot\..\remediation-doc.js" |
            Where-Object { $_.TrimStart() -notlike '//*' }
        ($codeLines -join "`n") | Should -Not -Match 'fixed-price'
    }

    It 'Never leaks the internal account-manager placeholder into the delivered docx' {
        # [Account manager: adapt this section to the customer] is an internal stage
        # direction that was rendered as literal bold pink italic text on the closing
        # page -- must never reach a customer deliverable.
        $codeLines = Get-Content "$PSScriptRoot\..\remediation-doc.js" |
            Where-Object { $_.TrimStart() -notlike '//*' }
        ($codeLines -join "`n") | Should -Not -Match ([regex]::Escape('[Account manager:'))
    }

    It 'No customer-facing txt() carries "We recommend" (advisory tone / terminology rule)' {
        # "We recommend" is directive tone and pre-empts the customer's own decision --
        # banned the same way "recommendation" is banned elsewhere in this deliverable.
        $codeLines = Get-Content "$PSScriptRoot\..\remediation-doc.js" |
            Where-Object { $_.TrimStart() -notlike '//*' }
        ($codeLines -join "`n") | Should -Not -Match 'We recommend'
    }

    It 'Closing page points readers at the interactive dashboard without directive tone' {
        $codeLines = Get-Content "$PSScriptRoot\..\remediation-doc.js"
        ($codeLines -join "`n") | Should -Match ([regex]::Escape('For per-user detail, see the interactive remediation dashboard, which provides drill-down for every work package.'))
    }
}
