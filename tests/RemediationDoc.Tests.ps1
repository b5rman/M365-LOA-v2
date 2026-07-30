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
        # ORDER IS LOAD-BEARING, same as M365-RemediationDoc.ps1:122 -- Initialize-SkuData must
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
        $tl2.CurrentBaseAnnualEUR | Should -Be $eng2.TargetLicense.CurrentBaseAnnualEUR
        $tl2.TargetBaseAnnualEUR  | Should -Be $eng2.TargetLicense.TargetBaseAnnualEUR
        $tl2.OpportunityAnnualEUR | Should -Be $eng2.TargetLicense.OpportunityAnnualEUR
        $tl2.CommittedAnnualEUR   | Should -Be $eng2.TargetLicense.CommittedAnnualEUR
        $tl2.AdditionalAnnualEUR  | Should -Be $eng2.TargetLicense.AdditionalAnnualEUR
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

Describe 'remediation-doc.js payload validation (TargetLicense required)' {
    BeforeAll {
        $script:jsText = (Get-Content "$PSScriptRoot\..\remediation-doc.js") -join "`n"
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
        $script:jsAll   = Get-Content "$PSScriptRoot\..\remediation-doc.js"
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

    It 'Cohort table carries the base-license column headers (full parity with the shipped HTML)' {
        # Mirrors the SHIPPED HTML mix table (M365-RemediationPlan.ps1 :1465) LABELS INCLUDED:
        # a Candidates column beside Users, NO raw ladder-tier column ('BusinessStandard'/
        # 'ExoOnly' are internal vocabulary and the friendly name plus Family already carry
        # the meaning), and 'Base license'/'Base cost EUR/yr' rather than 'Target ...'.
        # The label choice is load-bearing per :1457-1464: a rung the model was BLOCKED from
        # moving off is identical in shape to a validated one, so under a *target* heading it
        # reads as a model-endorsed target -- an endorsement of exactly the license the model
        # was not allowed to move. Same honesty family as the bridge sentence below.
        $script:jsText | Should -Match ([regex]::Escape("['Base license', 'Teams', 'Family', 'Users', 'Candidates', 'Base cost EUR/yr']"))
        # Discriminating: BOTH retired header forms must be gone, not merely joined.
        $script:jsText | Should -Not -Match ([regex]::Escape("'Target base', 'Tier', 'Teams'"))
        $script:jsText | Should -Not -Match ([regex]::Escape("'Target base', 'Teams'"))
    }

    It 'Candidates cell is the row OWN MoverCount, never derived from UserCount' {
        # The engine field is the only honest candidate count for a rung: UserCount
        # counts everyone whose target is that rung, movers and stayers alike.
        $script:jsText | Should -Match ([regex]::Escape('num(m.UserCount), num(m.MoverCount)'))
    }

    It 'Teams cell goes through a TOTAL prose mapper -- an unknown position renders empty, never the token' {
        # KEEP IN SYNC with M365-RemediationPlan.ps1 rsTeamsProse (:1266).
        $script:jsText | Should -Match ([regex]::Escape('function tlTeamsProse(t)'))
        $script:jsText | Should -Match ([regex]::Escape("if (t === 'NoTeams') { return 'without Teams'; }"))
        $script:jsText | Should -Match ([regex]::Escape("if (t === 'WithTeams') { return 'with Teams'; }"))
        # The TOTAL fallback: anything else yields '' so no internal token can reach a cell.
        $script:jsText | Should -Match "function tlTeamsProse\(t\)[\s\S]{0,400}?return '';"
        $script:jsText | Should -Match ([regex]::Escape('tlTeamsProse(m.TeamsPosition)'))
        # Discriminating: the raw-token cell form the mapper replaces must be gone.
        $script:jsText | Should -Not -Match ([regex]::Escape("m.TeamsPosition || ''"))
    }

    It 'A rung nobody is moving onto is marked held at current (a held row must never read as validated)' {
        # Mirrors M365-RemediationPlan.ps1 :1470. Without it, a held row is IDENTICAL in
        # shape to a validated one (target == current, Candidates 0) under a heading that
        # reads as a model-endorsed target.
        $script:jsText | Should -Match ([regex]::Escape('(held at current)'))
        $script:jsText | Should -Match ([regex]::Escape('num(m.MoverCount) === 0'))
    }

    It 'Bridge prose explains both column meanings -- it may not name validated as the only stayer' {
        $script:jsText | Should -Match ([regex]::Escape('including users validated as correctly licensed there and users held at the base they hold today'))
        $script:jsText | Should -Match ([regex]::Escape('while the Candidates column counts only proposed moves'))
        # Discriminating: the retired sentence attributed EVERY non-mover rung occupant to
        # the only category it named, when the held cohort is the majority of them.
        $script:jsText | Should -Not -Match ([regex]::Escape('so a rung can also include users the model validated as already correctly licensed at it'))
    }

    It 'Blocked line ties the held cohort back to the table -- pointing BELOW, the docx order' {
        # M365-RemediationPlan.ps1 :1556 -- the count alone leaves the reader unable to
        # tell WHICH rows are the held ones. The direction is the part that does NOT port
        # verbatim from the HTML: the docx pushes the cohort lines BEFORE the mix table
        # (source order in remediation-doc.js), the inverse of the dashboard, so 'above'
        # sent the reader to a table that has not been rendered yet.
        $script:jsText | Should -Match ([regex]::Escape('They stay on their current license in the table below;'))
        # Discriminating: the ported-verbatim direction must be gone, not merely joined.
        $script:jsText | Should -Not -Match ([regex]::Escape('in the table above'))
    }

    It 'DependencyHeld line carries the same evidence pointer as the Blocked line' {
        $script:jsText | Should -Match "held by a licensing dependency[\s\S]{0,600}?per-user view carries the evidence"
    }

    It 'PriceGuarded prose uses the HTML two-sentence form' {
        $script:jsText | Should -Match ([regex]::Escape('could not be confirmed. Their rung is marked price unconfirmed'))
    }

    It 'A price-unconfirmed row is marked ON THE ROW and names the euro cell as the RETAINED CURRENT cost' {
        # Binding render contract: a PriceUnconfirmed mix row MUST show 'price unconfirmed',
        # and its euro cell holds the user's RETAINED CURRENT base cost -- not a price for the
        # unpriced target. Adopts the shipped HTML's per-row marker (M365-RemediationPlan.ps1
        # :1468) so the row states its own meaning without depending on a footnote being read.
        $script:jsText | Should -Match ([regex]::Escape('(price unconfirmed -- shows the retained current base cost)'))
        # It must be attached to the row, not merely present as prose somewhere in the file.
        $script:jsText | Should -Match ([regex]::Escape("friendly += ' (price unconfirmed -- shows the retained current base cost)'"))
    }

    It 'The unconfirmed line never calls the retained current cost a planning-only figure' {
        # The euro cell is a REAL cost the customer is paying today, so 'shown for planning
        # only' both understated it and implied it was the unpriced target's price. The
        # replacement line states what the figure is; a leading footnote symbol would now
        # dangle, since the marking moved onto the row.
        $script:jsText | Should -Not -Match ([regex]::Escape('shown for planning only'))
        $script:jsText | Should -Match ([regex]::Escape('so the figure shown is the retained current base cost and no unpriced move is booked as an opportunity'))
        # Discriminating: the retired euro-cell footnote mark must be gone too, or the marks
        # and the explanatory line would disagree about how a row is flagged.
        $script:jsText | Should -Not -Match ([regex]::Escape("PriceUnconfirmed ? ' *' :"))
    }

    It 'Renders the section-3.4 disclaimer from the payload (single source of truth)' {
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.Disclaimer'))
    }

    It 'Disclaimer sits adjacent to the money it qualifies -- BEFORE the cohort table' {
        # The HTML documents the rule at M365-RemediationPlan.ps1 :1352-1355: the sentence
        # forbidding these euros from being added to Optimization Potential is worthless
        # several tables below the euros it qualifies. Source-ORDER pin so it cannot drift
        # back to closing the section.
        $iDisc = $script:jsText.IndexOf('targetLicense.Disclaimer')
        $iMix  = $script:jsText.IndexOf('asArray(targetLicense.MixRows)')
        $iDisc | Should -BeGreaterThan 0
        $iMix  | Should -BeGreaterThan 0
        $iDisc | Should -BeLessThan $iMix
    }

    It 'Narrative lines follow the HTML order: consolidation before family' {
        $iCons = $script:jsText.IndexOf('targetLicense.ConsolidationLine')
        $iFam  = $script:jsText.IndexOf('targetLicense.FamilyLine')
        $iCons | Should -BeGreaterThan 0
        $iFam  | Should -BeGreaterThan 0
        $iCons | Should -BeLessThan $iFam
    }

    It 'Names the Blocked and DependencyHeld partition states (they cannot silently drop out)' {
        # The engine's assessed population partitions FIVE ways -- movers (sum of
        # MixRows[].MoverCount) + CorrectlySized + DependencyHeld + Blocked +
        # OffsetByCompliance == AssessedCount (pinned in tests/TargetLicense.Tests.ps1,
        # 'T3-26 ... five states partition AssessedCount exactly'). Blocked is the LARGEST
        # cohort on the reference run, so a section reading only CorrectlySized /
        # PriceGuarded / Excluded / NotAssessed would leave most assessed users
        # unaccounted for on the page while the arithmetic silently failed to close.
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.DependencyHeldCount'))
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.BlockedCount'))
    }

    It 'Names the on-premises mailbox cause on the Blocked paragraph, from the aggregate count' {
        # The docx has no Users[] (Task 28 strips it), so it cannot break the held cohort down by
        # cause -- but this one cause is an AGGREGATE fact and travels as an int, so the document
        # can state it without guessing. It matters because on a hybrid tenant the held rows are
        # held permanently: Graph's usage reports cannot see an on-premises mailbox, so the reader
        # must not be left expecting a re-run to resolve them.
        $script:jsText | Should -Match ([regex]::Escape('targetLicense.BlockedOnPremMailboxCount'))
        # KEEP IN SYNC with tests/RemediationPlanHtml.Tests.ps1's twin pin -- same sentence, both
        # surfaces, byte for byte.
        $script:jsText | Should -Match ([regex]::Escape('of these account(s) hold their mailbox on-premises, where Microsoft 365 usage reports cannot see email activity -- a re-run will not change that.'))
        # GATED on the count, and ADDITIVE to the existing paragraph rather than replacing it.
        $script:jsText | Should -Match 'tlOnPrem > 0'
        $script:jsText | Should -Match ([regex]::Escape('were held at the base they hold today rather than moved to a lower rung'))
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
