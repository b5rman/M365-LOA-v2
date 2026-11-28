# RemediationDoc.Tests.ps1 -- PS-side tests for the remediation proposal generator.
# -PayloadOnly keeps node out of the test path; the docx step is covered by the
# real-data smoke in the plan's final task.
BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\postprocess\M365-RemediationDoc.ps1"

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

    It 'TargetLicense money fields are the engine aggregate passed through untouched' {
        # The presence checks above assert on a PSPropertyInfo OBJECT, which is non-empty
        # whatever the value is -- so they would stay green if the payload zeroed, rounded or
        # string-ified every figure. This pins pass-through equality against the engine's own
        # aggregate built from the same inputs.
        #
        # TWO passes on purpose. The Describe fixture's 'Assigned Licenses' cells carry FRIENDLY
        # NAMES, while the real column carries PARTNUMBERS ($ctx.AssignedSkus in
        # OutputWriter.psm1) -- so no fixture row resolves a base suite, AssessedCount is 0 and
        # the whole rollup is zero. Equality on that alone is 0 -eq 0, i.e. vacuous. Pass 2 runs
        # the script again over a realistic partnumber shape where all five figures are
        # non-zero, so any divergence between payload and engine fails here. The Describe
        # fixture rows are deliberately left untouched (Totals.UserCount = 2 is pinned above).
        $repoRoot = Join-Path $PSScriptRoot '..'
        Import-Module (Join-Path $repoRoot 'modules\Helpers.psm1') -Force
        Import-Module (Join-Path $repoRoot 'modules\RemediationEngine.psm1') -Force
        $actionData = Import-RemediationActions -Path (Join-Path $repoRoot 'remediation\RemediationActions.json')
        $config     = Get-EngagementConfig -ScriptRoot $repoRoot
        # ORDER IS LOAD-BEARING, same as M365-RemediationDoc.ps1's Initialize-SkuData call -- it must
        # populate Helpers' price state before Build-RemediationPlan or every price reads 0.
        $skuData    = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue 6> $null

        # -- Pass 1: the Describe's own fixture, same call shape the script uses --
        $eng = Build-RemediationPlan `
            -UserRows @(Import-Csv -Path (Join-Path $script:folder 'M365_LicenseOptimization_20990101_000000.csv') -Encoding UTF8) `
            -SkuRows  @(Import-Csv -Path (Join-Path $script:folder 'M365_SkuInventory_20990101_000000.csv') -Encoding UTF8) `
            -ActionData $actionData -Config $config -SkuData $skuData
        $tl = ((Get-Content $script:payloadPath -Raw) | ConvertFrom-Json).plan.TargetLicense
        $tl.CurrentBaseAnnualEUR  | Should -Be $eng.TargetLicense.CurrentBaseAnnualEUR
        $tl.TargetBaseAnnualEUR   | Should -Be $eng.TargetLicense.TargetBaseAnnualEUR
        $tl.OpportunityAnnualEUR  | Should -Be $eng.TargetLicense.OpportunityAnnualEUR
        $tl.CommittedAnnualEUR    | Should -Be $eng.TargetLicense.CommittedAnnualEUR
        $tl.AdditionalAnnualEUR   | Should -Be $eng.TargetLicense.AdditionalAnnualEUR

        # -- Pass 2: realistic partnumber rows -> every money field non-zero --
        # E3_TO_E1 is a savings-lane realizer tag, so this row also books a non-zero Committed
        # slice; the untagged ENTERPRISEPACK row lands in Additional. No SkuInventory CSV is
        # written, so both the script and the call below see -SkuRows @().
        $folder2 = Join-Path $TestDrive 'doc-tlmoney'
        New-Item -ItemType Directory -Path $folder2 -Force | Out-Null
        $rows2 = @(
            [PSCustomObject]@{
                'User Principal Name' = 'c@contoso.com'; 'Display Name' = 'Carol'; 'Department' = 'Ops'
                'All Tags' = 'E3_TO_E1'
                'Estimated Annual Savings (EUR)' = '150'
                'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = '476'
                'Assessment' = 'Web and mobile only -- review whether Office 365 E1 covers the need.'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'd@contoso.com'; 'Display Name' = 'Dave'; 'Department' = 'Ops'
                'All Tags' = ''
                'Estimated Annual Savings (EUR)' = '0'
                'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'ENTERPRISEPACK'
                'Annual License Cost (EUR)' = '331'
                'Assessment' = 'No finding.'
            }
        )
        $rows2 | Export-Csv -Path (Join-Path $folder2 'M365_LicenseOptimization_20990202_000000.csv') -NoTypeInformation -Encoding UTF8
        & $script:scriptPath -OutputFolder $folder2 -CustomerName 'Contoso' -PayloadOnly *> $null
        $tl2 = ((Get-Content (Join-Path $folder2 'M365_RemediationProposal_20990202_000000.json') -Raw) | ConvertFrom-Json).plan.TargetLicense
        $eng2 = Build-RemediationPlan -UserRows @($rows2) -SkuRows @() `
            -ActionData $actionData -Config $config -SkuData $skuData

        # Guards against the assertions below silently going vacuous again if the model's
        # target picks ever change: every compared figure must actually be non-zero here.
        $eng2.TargetLicense.AssessedCount | Should -Be 2
        foreach ($f in 'CurrentBaseAnnualEUR','TargetBaseAnnualEUR','OpportunityAnnualEUR','CommittedAnnualEUR','AdditionalAnnualEUR') {
            $eng2.TargetLicense.$f | Should -BeGreaterThan 0
            # A string-ified payload cell would still satisfy -Be (PowerShell coerces the right
            # operand to the left operand's type), so pin the JSON type too.
            $tl2.$f | Should -BeOfType [double]
        }
        # The payload number is a [double] and the engine's figure a [decimal]: compare them as .NET 10 did, on every runtime.
        (ConvertTo-StableDecimal $tl2.CurrentBaseAnnualEUR) | Should -Be $eng2.TargetLicense.CurrentBaseAnnualEUR
        (ConvertTo-StableDecimal $tl2.TargetBaseAnnualEUR) | Should -Be $eng2.TargetLicense.TargetBaseAnnualEUR
        (ConvertTo-StableDecimal $tl2.OpportunityAnnualEUR) | Should -Be $eng2.TargetLicense.OpportunityAnnualEUR
        (ConvertTo-StableDecimal $tl2.CommittedAnnualEUR) | Should -Be $eng2.TargetLicense.CommittedAnnualEUR
        (ConvertTo-StableDecimal $tl2.AdditionalAnnualEUR) | Should -Be $eng2.TargetLicense.AdditionalAnnualEUR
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
        $expected = "Base-license view only. Figures in this view are the cost of each user's primary base suite (or base Exchange), not the full license stack. Do not add these totals to the plan's Optimization Potential -- that total already includes add-on reclaims, account removals, pool waste, and many of the same base moves under Committed. Committed = base moves this plan already packages; Additional = usage-based base candidates not yet in a package (review before acting)."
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
        $codeLines = Get-Content "$PSScriptRoot\..\report\remediation-doc.js" |
            Where-Object { $_.TrimStart() -notlike '//*' }
        ($codeLines -join "`n") | Should -Not -Match 'fixed-price'
    }

    It 'Never leaks the internal account-manager placeholder into the delivered docx' {
        # [Account manager: adapt this section to the customer] is an internal stage
        # direction that was rendered as literal bold pink italic text on the closing
        # page -- must never reach a customer deliverable.
        $codeLines = Get-Content "$PSScriptRoot\..\report\remediation-doc.js" |
            Where-Object { $_.TrimStart() -notlike '//*' }
        ($codeLines -join "`n") | Should -Not -Match ([regex]::Escape('[Account manager:'))
    }

    It 'No customer-facing txt() carries "We recommend" (advisory tone / terminology rule)' {
        # "We recommend" is directive tone and pre-empts the customer's own decision --
        # banned the same way "recommendation" is banned elsewhere in this deliverable.
        $codeLines = Get-Content "$PSScriptRoot\..\report\remediation-doc.js" |
            Where-Object { $_.TrimStart() -notlike '//*' }
        ($codeLines -join "`n") | Should -Not -Match 'We recommend'
    }

    It 'Closing page points readers at the interactive dashboard without directive tone' {
        $codeLines = Get-Content "$PSScriptRoot\..\report\remediation-doc.js"
        ($codeLines -join "`n") | Should -Match ([regex]::Escape('For per-user detail, see the interactive remediation dashboard, which provides drill-down for every work package.'))
    }
}

Describe 'remediation-doc.js payload validation (TargetLicense required)' {
    BeforeAll {
        $script:jsText = (Get-Content "$PSScriptRoot\..\report\remediation-doc.js") -join "`n"
    }

    It 'Requires plan.TargetLicense in the shape validator (a dropped section fails loud, never silent)' {
        # The validated-keys loop is the tripwire: if M365-RemediationDoc.ps1 ever
        # stops attaching the 5th key, node refuses to render rather than quietly
        # producing a proposal missing the License Right-Sizing section.
        $script:jsText | Should -Match ([regex]::Escape("['Phases', 'ComplianceLane', 'Unplanned', 'TargetLicense']"))
    }

    It 'Rejects an array-shaped plan.TargetLicense (cubic PR #139: an array passed the loop, then the renderer silently skipped the section)' {
        # The shared loop accepts array-or-object because the three list keys
        # legitimately collapse either way under ConvertTo-Json -- but TargetLicense
        # is a single aggregate object, and an array would sail through validation
        # only to read as AssessedCount undefined -> section absent with exit 0.
        $script:jsText | Should -Match ([regex]::Escape("key === 'TargetLicense' && Array.isArray(val)"))
    }
}

Describe 'remediation-doc.js License Right-Sizing section' {
    BeforeAll {
        $script:jsAll   = Get-Content "$PSScriptRoot\..\report\remediation-doc.js"
        $script:jsText  = ($script:jsAll -join "`n")
        # Code lines only (top-of-file '// ...' comment carries the sole em-dash and
        # is excluded), matching the file's existing customer-wording test idiom.
        $script:codeText = (($script:jsAll | Where-Object { $_.TrimStart() -notlike '//*' }) -join "`n")
    }

    It 'Parses the TargetLicense aggregate from the payload' {
        $script:jsText | Should -Match ([regex]::Escape('const targetLicense = plan.TargetLicense || {};'))
    }

    It 'Renders a License Right-Sizing heading' {
        $script:jsText | Should -Match ([regex]::Escape("heading('License Right-Sizing')"))
    }

    It 'Guards the whole section on assessed-user count (conditional-section idiom)' {
        $script:jsText | Should -Match ([regex]::Escape('num(targetLicense.AssessedCount) > 0'))
    }

    It 'Sources the cohort/mix rollup from MixRows (never per-user)' {
        $script:jsText | Should -Match ([regex]::Escape('asArray(targetLicense.MixRows)'))
    }

    It 'Sums the candidate count from the rows OWN MoverCount, never from UserCount' {
        # The engine field is the only honest candidate count: UserCount counts everyone whose
        # target is that rung, movers and stayers alike. The sum is the engine invariant the
        # dashboard's shortlist reproduces per-user, so the two surfaces state one number.
        $script:jsText | Should -Match ([regex]::Escape('a + num(m && m.MoverCount)'))
        # Discriminating: the retired mix-table cell form, which paired the two counts, is gone.
        $script:jsText | Should -Not -Match ([regex]::Escape('num(m.UserCount), num(m.MoverCount)'))
    }

    It 'Shrinks to ONE paragraph: no mix table, no per-cohort narrative, no population list' {
        # The owner withdrew the tab this section mirrored, and the section shrinks with it. On
        # the reference run its table listed ten rungs, eight of which nobody was moving onto,
        # under five explanatory paragraphs -- for 19 candidate changes worth 1.3% of the report.
        # A proposal document states the finding; the dashboard carries the detail.
        $script:jsText | Should -Not -Match ([regex]::Escape("['Base license', 'Teams', 'Family', 'Users', 'Candidates', 'Base cost EUR/yr']"))
        $script:jsText | Should -Not -Match ([regex]::Escape('(held at current)'))
        $script:jsText | Should -Not -Match ([regex]::Escape('(price unconfirmed -- shows the retained current base cost)'))
        $script:jsText | Should -Not -Match 'function tlTeamsProse'
        $script:jsText | Should -Not -Match ([regex]::Escape('targetLicense.ConsolidationLine'))
        $script:jsText | Should -Not -Match ([regex]::Escape('targetLicense.FamilyLine'))
        $script:jsText | Should -Not -Match ([regex]::Escape('targetLicense.ExcludedCount'))
        $script:jsText | Should -Not -Match ([regex]::Escape('targetLicense.PriceGuardedCount'))
        $script:jsText | Should -Not -Match 'Outside the assessed population'
        # ... and the one table the section could still be tempted to keep is gone too: with no
        # Users[] in this payload there is nothing per-user to render, and that contract stands.
        # Section bounds stop at the COMPLIANCE banner comment, NOT at heading('Compliance'):
        # that section opens with its own page-break children.push(), which sits BEFORE its
        # heading and would otherwise be counted as trailing content of this one.
        $iSect = $script:jsText.IndexOf("heading('License Right-Sizing')")
        $iComp = $script:jsText.IndexOf('COMPLIANCE (conditional)')
        $iSect | Should -BeGreaterThan 0
        $iComp | Should -BeGreaterThan $iSect
        $section = $script:jsText.Substring($iSect, $iComp - $iSect)
        $section | Should -Not -Match 'dataTable\('
    }

    It 'States the candidates, the already-packaged share, and everyone else in one paragraph' {
        # Counts and money all come off the aggregate. The committed clause is GATED: "of which
        # EUR 0/yr is already captured" is noise on a plan that packages none of these moves.
        $script:jsText | Should -Match ([regex]::Escape("' candidate base-license change(s)'"))
        $script:jsText | Should -Match ([regex]::Escape("' were identified worth '"))
        $script:jsText | Should -Match ([regex]::Escape("' is already captured by the remediation packages in this plan'"))
        $script:jsText | Should -Match 'if \(tlC > 0\)'
        $script:jsText | Should -Match ([regex]::Escape('fmtEur(tlOpp)'))
        $script:jsText | Should -Match ([regex]::Escape('fmtEur(tlC)'))
    }

    It 'Sums the three stay states into ONE held number, and never calls a held rung validated' {
        # Blocked, dependency-held and compliance-offset are three reasons for the same outcome.
        # Summing them keeps the sentence true on a tenant where the rarer two are non-zero;
        # enumerating them is the machinery the fold removed. "Validated" belongs to
        # CorrectlySized alone and the sentence keeps them either side of its "and".
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.BlockedCount'))
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.DependencyHeldCount'))
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.OffsetByComplianceCount'))
        $script:jsText | Should -Match ([regex]::Escape("' user(s) are validated correctly licensed and '"))
        $script:jsText | Should -Match ([regex]::Escape("' were held at their current base'"))
        $script:jsText | Should -Not -Match '(?i)held[^.]{0,40}validated correctly'
    }

    It 'Says so plainly when no candidate change was identified' {
        # The zero-mover posture, matching the card: the section still renders (the population
        # sentence and the disclaimer are findings in their own right) and states the finding
        # rather than printing "0 candidate base-license change(s) ... worth EUR 0/yr".
        $script:jsText | Should -Match ([regex]::Escape('no candidate base-license change was identified'))
        $script:jsText | Should -Match 'tlMovers > 0'
    }

    It 'Renders the section-3.4 disclaimer from the payload (single source of truth)' {
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.Disclaimer'))
    }

    It 'Keeps the disclaimer adjacent to the money it qualifies, and closes the section with it' {
        # The HTML documents the rule at the card's own disclaimer splice: the sentence
        # forbidding these euros from being added to Optimization Potential is worthless
        # anywhere but next to the euros. With the section down to one paragraph there is
        # nowhere else for it to go -- which is why the ORDER pin stays: it is the guarantee
        # that a future addition cannot push itself between the two.
        # Section bounds stop at the COMPLIANCE banner comment, NOT at heading('Compliance'):
        # that section opens with its own page-break children.push(), which sits BEFORE its
        # heading and would otherwise be counted as trailing content of this one.
        $iSect = $script:jsText.IndexOf("heading('License Right-Sizing')")
        $iComp = $script:jsText.IndexOf('COMPLIANCE (conditional)')
        $section = $script:jsText.Substring($iSect, $iComp - $iSect)
        $iMoney = $section.IndexOf('tlRuns')
        $iDisc  = $section.IndexOf('targetLicense.Disclaimer')
        $iMoney | Should -BeGreaterThan 0
        $iDisc  | Should -BeGreaterThan $iMoney
        # NO children.push after the disclaimer's own -- i.e. it is last in the section. The
        # substring starts AT 'targetLicense.Disclaimer', which sits INSIDE the disclaimer's own
        # push call and AFTER its 'children.push(' literal, so that push is not in the count.
        ([regex]::Matches($section.Substring($iDisc), 'children\.push\(')).Count | Should -Be 0
    }

    It 'Names the on-premises mailbox cause on the population sentence, from the aggregate count' {
        # The docx has no Users[] (Task 28 strips it), so it cannot break the held cohort down by
        # cause -- but this one cause is an AGGREGATE fact and travels as an int, so the document
        # can state it without guessing. It matters because on a hybrid tenant the held rows are
        # held permanently: Graph's usage reports cannot see an on-premises mailbox, so the reader
        # must not be left expecting a re-run to resolve them.
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.BlockedOnPremMailboxCount'))
        # KEEP IN SYNC with tests/RemediationPlanHtml.Tests.ps1's twin pin -- same sentence, both
        # surfaces, byte for byte, and ONE unbroken literal on each so a grep can prove it.
        $script:jsText | Should -Match ([regex]::Escape('of these user(s) hold their mailbox on-premises, where Microsoft 365 usage reports cannot see email activity -- a re-run will not change that.'))
        # GATED on the count, and ADDITIVE to the sentence rather than replacing it.
        $script:jsText | Should -Match 'tlOnPrem > 0'
    }

    It 'Uses "target" terminology -- never "recommend" in any code string (Global Constraint 2)' {
        # PS -Match is case-insensitive, so this also bans Recommend/Recommendation/
        # recommended. Whole-file code-line scan (comments excluded); currently zero hits.
        $script:codeText | Should -Not -Match 'recommend'
    }

    It 'New section strings are ASCII: no em-dash (U+2014) in any code line (Global Constraint 3)' {
        # The only em-dash in the file is the top-of-file '//' comment (excluded here);
        # every rendered dash in this section must be "--".
        $script:codeText | Should -Not -Match ([char]0x2014)
    }
}

Describe 'M365-RemediationDoc.ps1 -- Teams Rooms Pro to Basic package in the payload (2026-10-11)' {
    BeforeAll {
        # The default fixture plus a SkuInventory CSV that also holds three Teams Rooms Pro rooms (fully assigned, 34.70 a month).
        $script:rmFolder = New-DocFixtureRun -Folder (Join-Path $TestDrive 'doc-rooms')
        $sku = {
            param($Part, $Friendly, $Total, $Consumed, $Price)
            [PSCustomObject]@{
                'SkuPartNumber' = $Part; 'Friendly Name' = $Friendly; 'AppliesTo' = 'User'; 'CapabilityStatus' = 'Enabled'
                'Total' = $Total; 'ConsumedUnits' = $Consumed; 'Available' = ($Total - $Consumed)
                'Monthly Unit Price (EUR)' = $Price
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        }
        @(
            (& $sku 'SPE_E3' 'Microsoft 365 E3' 100 95 '33.10'),
            (& $sku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 3 '34.70')
        ) | Export-Csv -Path (Join-Path $script:rmFolder 'M365_SkuInventory_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & $script:scriptPath -OutputFolder $script:rmFolder -CustomerName 'Contoso' -PayloadOnly *> $null
        $script:rmPayload = (Get-Content (Join-Path $script:rmFolder 'M365_RemediationProposal_20990101_000000.json') -Raw) | ConvertFrom-Json
    }

    It 'carries the Rooms package in Phase 2 with its amount and licence count, and no Users array (the proposal is package-level)' {
        $pkg = @($script:rmPayload.plan.Phases[1].Packages | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' })
        $pkg.Count | Should -Be 1
        (ConvertTo-StableDecimal $pkg[0].SavingsEUR) | Should -Be (1249.2d)
        $pkg[0].UserCount | Should -Be 1 -Because 'one Pro spelling, not three rooms'
        $pkg[0].PSObject.Properties['Users'] | Should -BeNullOrEmpty
        $pkg[0].Action | Should -Be 'Move Teams Rooms Pro devices to the free Basic licence'
    }

    It 'the proposal total includes the package and the people count does not: 500 + the pool + 1249.20, two people' {
        (ConvertTo-StableDecimal $script:rmPayload.plan.Totals.SavingsEUR) | Should -Be ((ConvertTo-StableDecimal (500 + 5 * 33.10 * 12 + 3 * 34.70 * 12)))
        $script:rmPayload.plan.Totals.UserCount | Should -Be 2 -Because 'Alice (savings) and Bob (compliance only); a licence row is not a person'
    }
}
