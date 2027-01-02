# SummaryXLS.Tests.ps1 -- fixture-driven tests for M365-SummaryXLS.ps1's category-tab
# rebuild (2026-07-13 tag-based counting sweep). Tab membership was primary-category-only,
# so a finding whose primary slot went to a higher-priority scenario vanished from its
# tab -- a real run's Compliance Gap tab showed 36 of 46 compliance-gap holders.
# Follows ExcelWriter.Tests.ps1's ImportExcel self-skip idiom (optional dependency).
# The audit-log column Describes at the end build real Build-UserRow rows, which need the [UserContext] and [Recommendation] classes.
using module ..\modules\Classes.psm1

# Evaluated at Pester DISCOVERY time (file scope, not inside BeforeAll) so the -Skip
# parameter on the Describe block below can actually see it.
$script:hasImportExcel = [bool](Get-Module -ListAvailable ImportExcel)

BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1"
    if ($script:hasImportExcel) {
        Import-Module ImportExcel -DisableNameChecking -Force
    }

    # -CategoryHeader lets the legacy-workbook regression pin (below) reuse this exact
    # fixture shape with the pre-rename 'Recommendation Category' header -- the shim
    # (M365-SummaryXLS.ps1's $headerRenames + its pre-existing dual -eq catCol/urCatCol
    # detection) must produce byte-identical tab-membership behavior either way.
    function script:New-SummaryXlsFixture {
        param([string]$Folder, [string]$CategoryHeader = 'Assessment Category')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $src = Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $userRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'cg1@c.com'; 'Display Name' = 'Direct Member'
                $CategoryHeader = 'Compliance Gap'; 'All Tags' = 'RISK_CA_COMPLIANCE'
                'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'cg2@c.com'; 'Display Name' = 'Demoted Member'
                $CategoryHeader = 'Security Gap'; 'All Tags' = 'SECURITY_GAP; RISK_CA_COMPLIANCE'
                'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'ok@c.com'; 'Display Name' = 'Clean User'
                $CategoryHeader = 'No Findings'; 'All Tags' = ''
                'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
        )
        $userRows | Export-Excel -Path $src -WorksheetName 'User Report'
        # Pre-existing category tab holding only the old category-only membership (1 row):
        # the rebuild triggers when the recomputed member count differs.
        @($userRows[0]) | Export-Excel -Path $src -WorksheetName 'Compliance Gap'
        return $Folder
    }
}

Describe 'M365-SummaryXLS.ps1 -- tag-based tab membership' -Skip:(-not $script:hasImportExcel) {

    BeforeAll {
        $script:folder = New-SummaryXlsFixture -Folder (Join-Path $TestDrive 'sxls')
        & $script:scriptPath -OutputFolder $script:folder *> $null
        $script:outFile = (Get-ChildItem $script:folder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'rebuilds multiple category tabs in the same declared order regardless of source tab order' {
        $folder=Join-Path $TestDrive 'category-order'
        $null=New-Item -ItemType Directory -Path $folder
        $source=Join-Path $folder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $accounts=foreach ($i in 1,2) {
            [pscustomobject]@{
                'User Principal Name'="user$i@example.invalid"; 'Display Name'="User $i"
                'Assessment Category'='Admin Review'; 'All Tags'='ADMIN_REVIEW; RISK_CA_COMPLIANCE'
                'Assigned Licenses'='SPE_E3'; 'Annual License Cost (EUR)'=96
            }
        }
        $accounts | Export-Excel -Path $source -WorksheetName 'User Report'
        foreach ($name in 'Compliance Gap','Admin Review') {
            $accounts[0] | Export-Excel -Path $source -WorksheetName $name
        }
        & $script:scriptPath -OutputFolder $folder *> $null
        $book=Open-ExcelPackage (Get-ChildItem $folder -Filter 'M365_LicenseAssessment_*.xlsx').FullName
        try {
            $sheets=@($book.Workbook.Worksheets | Where-Object { $_.Name -in 'Admin Review','Compliance Gap' })
            ($sheets.Name -join '|') | Should -BeExactly 'Admin Review|Compliance Gap'
            foreach ($sheet in $sheets) { $sheet.Dimension.End.Row | Should -Be 3 }
        } finally { $book.Dispose() }
    }

    It 'Produces the customer-facing assessment copy' {
        $script:outFile | Should -Not -BeNullOrEmpty
    }

    It 'Compliance Gap tab includes a demoted RISK_CA_COMPLIANCE carrier (union of category + tags)' {
        $tab = @(Import-Excel -Path $script:outFile -WorksheetName 'Compliance Gap')
        $tab.Count | Should -Be 2
        @($tab | Where-Object { $_.'User Principal Name' -eq 'cg2@c.com' }).Count | Should -Be 1 -Because 'the Security-Gap-primary user carries a compliance-gap tag'
    }

    It 'Category-only members stay in the tab (union never drops the old membership)' {
        $tab = @(Import-Excel -Path $script:outFile -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'cg1@c.com' }).Count | Should -Be 1
    }

    It 'Users with no matching category or tag stay out' {
        $tab = @(Import-Excel -Path $script:outFile -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'ok@c.com' }).Count | Should -Be 0
    }
}

# Legacy-workbook regression pin (2026-07-18): a source workbook produced before the
# Recommendation->Assessment rename still carries a 'Recommendation Category' header.
# $headerRenames renames it to 'Assessment Category' in Pass 1, and the tab-rebuild
# pass's own urCatCol detection (which runs AFTER the rename, so it only ever looks
# for 'Assessment Category') picks it up from there -- both mechanisms pre-date this
# task and are exercised here, not modified by it.
# Shared Mailbox tab -- SHARED_MAILBOX_RETAIN tag membership (adversarial review item 4,
# 2026-07-19, defense-in-depth). 020-SharedMailbox.ps1's retain-only branches (mailbox size
# unknown / over 50 GB / active archive) emit SHARED_MAILBOX_RETAIN (DR-016/D3), a distinct
# tag from SHARED_MAILBOX/SHARED_MAILBOX_HOLD/SHARED_MBX_CANDIDATE -- $tabTagMap's 'Shared
# Mailbox' entry must include it too (PR #66's union invariant: a row joins a tab via its
# primary category OR any of the tab's structured tags) or a retain-only carrier whose
# primary category went elsewhere silently drops out of this tab.
Describe 'M365-SummaryXLS.ps1 -- Shared Mailbox tab honors SHARED_MAILBOX_RETAIN (deep-review 2026-07-19 item 4)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:smrFolder = Join-Path $TestDrive 'sxls-smr'
        New-Item -ItemType Directory -Path $script:smrFolder -Force | Out-Null
        $smrSrc = Join-Path $script:smrFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $smrUserRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'smr1@c.com'; 'Display Name' = 'Retain-Only Member'
                'Assessment Category' = 'Compliance Gap'; 'All Tags' = 'SHARED_MAILBOX_RETAIN; RISK_CA_COMPLIANCE'
                'Annual License Cost (EUR)' = 0
            }
            [PSCustomObject]@{
                'User Principal Name' = 'ok2@c.com'; 'Display Name' = 'Clean User'
                'Assessment Category' = 'No Findings'; 'All Tags' = ''
                'Annual License Cost (EUR)' = 400
            }
        )
        $smrUserRows | Export-Excel -Path $smrSrc -WorksheetName 'User Report'
        # Pre-existing 'Shared Mailbox' tab seeded with 2 placeholder rows unrelated to
        # either fixture user, guaranteeing the recomputed count (1, either before or after
        # the fix) always differs from the stale count -- the rebuild trigger fires
        # regardless of whether SHARED_MAILBOX_RETAIN is in the tag map yet.
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stale1@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale2@c.com' }
        ) | Export-Excel -Path $smrSrc -WorksheetName 'Shared Mailbox'
        & $script:scriptPath -OutputFolder $script:smrFolder *> $null
        $script:smrOutFile = (Get-ChildItem $script:smrFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Includes a SHARED_MAILBOX_RETAIN carrier whose primary category is something else (Compliance Gap)' {
        $tab = @(Import-Excel -Path $script:smrOutFile -WorksheetName 'Shared Mailbox')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'smr1@c.com' }).Count | Should -Be 1 -Because 'SHARED_MAILBOX_RETAIN (020 retain-only branches, DR-016) must be in the Shared Mailbox tag map, not only SHARED_MAILBOX/SHARED_MAILBOX_HOLD/SHARED_MBX_CANDIDATE'
    }

    It 'Users with no matching category or tag stay out' {
        $tab = @(Import-Excel -Path $script:smrOutFile -WorksheetName 'Shared Mailbox')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'ok2@c.com' }).Count | Should -Be 0
    }
}

Describe 'M365-SummaryXLS.ps1 -- rebuilt category tab neutralizes leading-= formula injection (DR-008)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:fiFolder = Join-Path $TestDrive 'sxls-formula-injection'
        New-Item -ItemType Directory -Path $script:fiFolder -Force | Out-Null
        $fiSrc = Join-Path $script:fiFolder 'M365_LicenseOptimization_20990101_000000.xlsx'

        # The 'User Report' sheet is built via raw EPPlus .Value assignment (NOT piped
        # through Export-Excel's row-object path) so the Display Name cell holds the plain
        # STRING "=2+2" with no live Formula at all -- this simulates a legacy/pre-fix or
        # externally-produced source workbook where the malicious payload is still a plain
        # text value by the time Pass 2 reads it back. It isolates the rebuild's OWN
        # Export-Excel call (below) as the independent formula-injection surface DR-008
        # targets here, separate from ExcelWriter.psm1's own already-covered write path.
        $pkg = Open-ExcelPackage -Path $fiSrc -Create
        $ws = $pkg.Workbook.Worksheets.Add('User Report')
        $headers = @('User Principal Name', 'Display Name', 'Assessment Category', 'All Tags', 'Annual License Cost (EUR)')
        for ($c = 1; $c -le $headers.Count; $c++) { $ws.Cells[1, $c].Value = $headers[$c - 1] }
        $ws.Cells[2, 1].Value = 'cg1@c.com'
        $ws.Cells[2, 2].Value = '=2+2'
        $ws.Cells[2, 3].Value = 'Compliance Gap'
        $ws.Cells[2, 4].Value = 'RISK_CA_COMPLIANCE'
        $ws.Cells[2, 5].Value = 96
        $pkg.Save()
        $pkg.Dispose()

        # Seed a stale placeholder tab with 2 rows unrelated to the fixture user, so the
        # recomputed count (1) always differs from the stale count (2) and the rebuild path
        # actually executes (mirrors the SHARED_MAILBOX_RETAIN fixture above -- a 1-row
        # placeholder here would coincidentally match the recomputed count and never trigger
        # the rebuild at all).
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stale1@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale2@c.com' }
        ) | Export-Excel -Path $fiSrc -WorksheetName 'Compliance Gap'
        & $script:scriptPath -OutputFolder $script:fiFolder *> $null
        $script:fiOutFile = (Get-ChildItem $script:fiFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Stores the crafted Display Name as literal text on the rebuilt tab, not an evaluated formula' {
        # Import-Excel would return the NUMBER 4 if '=2+2' had leaked into a live Excel
        # formula and been evaluated; it returns the literal quote-prefixed string when the
        # rebuild's own Export-Excel call was sanitized.
        $rows = @(Import-Excel -Path $script:fiOutFile -WorksheetName 'Compliance Gap')
        $rows | Should -Not -BeNullOrEmpty
        $rows[0].'Display Name' | Should -Be "'=2+2"
        $pkg = Open-ExcelPackage -Path $script:fiOutFile
        $ws = $pkg.Workbook.Worksheets['Compliance Gap']
        $colIdx = 1..$ws.Dimension.End.Column | Where-Object { $ws.Cells[1, $_].Text -eq 'Display Name' }
        $ws.Cells[2, $colIdx].Formula | Should -BeNullOrEmpty -Because 'the rebuild tab must carry no live Formula at all'
        $pkg.Dispose()
    }
}

# FIX 1 (whole-branch review): column 98 'Savings Breakdown' (OutputWriter.psm1) carries RAW
# per-assessment TAG=amount figures -- pre-cap, pre-Tier-1-supersede -- that do not reconcile
# with 'Estimated Annual Savings (EUR)' shown next to it. ExcelWriter.psm1 already excludes it
# from its own "User Report"/category-tab exports (its own test coverage), but this standalone
# post-processor never runs through ExcelWriter.psm1 -- it only ever sees a source workbook on
# disk -- so it needs its own independent guard against a legacy/externally-produced source
# workbook that still carries the raw column, same belt-and-braces reasoning as the DR-008
# formula-injection fixture above (which deliberately simulates a pre-fix/legacy source too).
Describe 'M365-SummaryXLS.ps1 -- Savings Breakdown excluded from the rebuilt tab (FIX 1)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:sbFolder = Join-Path $TestDrive 'sxls-savings-breakdown'
        New-Item -ItemType Directory -Path $script:sbFolder -Force | Out-Null
        $sbSrc = Join-Path $script:sbFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $sbUserRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'sb1@c.com'; 'Display Name' = 'Dual Finding User'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT;INACTIVE_ADDON'
                'Annual License Cost (EUR)' = 200
                'Estimated Annual Savings (EUR)' = 104.40
                'Savings Breakdown' = 'DORMANT=104.40;INACTIVE_ADDON=27.72'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'ok4@c.com'; 'Display Name' = 'Clean User'
                'Assessment Category' = 'No Findings'; 'All Tags' = ''
                'Annual License Cost (EUR)' = 400
                'Estimated Annual Savings (EUR)' = 0
                'Savings Breakdown' = ''
            }
        )
        $sbUserRows | Export-Excel -Path $sbSrc -WorksheetName 'User Report'
        # Stale placeholder tab (2 rows unrelated to either fixture user) so the recomputed
        # count (1) always differs and the rebuild path actually executes -- same idiom as the
        # SHARED_MAILBOX_RETAIN and Dormant fixtures above.
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stalep6@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stalep7@c.com' }
        ) | Export-Excel -Path $sbSrc -WorksheetName 'Dormant'
        & $script:scriptPath -OutputFolder $script:sbFolder *> $null
        $script:sbOutFile = (Get-ChildItem $script:sbFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Is absent from the rebuilt Dormant category tab' {
        $tab = @(Import-Excel -Path $script:sbOutFile -WorksheetName 'Dormant')
        $tab | Should -Not -BeNullOrEmpty
        $tab[0].PSObject.Properties.Name | Should -Not -Contain 'Savings Breakdown'
    }

    It '''Estimated Annual Savings (EUR)'' is unaffected -- no other column disturbed by the exclusion' {
        $tab = @(Import-Excel -Path $script:sbOutFile -WorksheetName 'Dormant')
        $row = $tab | Where-Object { $_.'User Principal Name' -eq 'sb1@c.com' }
        $row | Should -Not -BeNullOrEmpty
        [double]$row.'Potential Annual Savings (€)' | Should -Be 104.40
    }
}

# PR A (2026-07-24) item 25: stale-sign-in users are workload-ACTIVE by construction
# (040-Dormant.ps1's hasInteractiveActivity branch -- STALE_SIGNIN fires only on users WITH
# measured workload activity, just no recent sign-in RECORD) and already have their own
# 'Stale Sign-In' tab -- listing them under 'Dormant' too misstated 23 active users as
# dormant on the 20260724 run. Both $tabCategoryMap['Dormant'] and $tabTagMap['Dormant']
# must drop the Stale-Sign-In category/tag while the dedicated 'Stale Sign-In' tab (and a
# genuinely DORMANT-tagged row) stay unaffected.
Describe 'M365-SummaryXLS.ps1 -- Dormant tab drops stale-sign-in users (PR A)' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:dormFolder = Join-Path $TestDrive 'sxls-dormant'
        New-Item -ItemType Directory -Path $script:dormFolder -Force | Out-Null
        $dormSrc = Join-Path $script:dormFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $dormUserRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'stale1@c.com'; 'Display Name' = 'Stale Sign-In User'
                'Assessment Category' = 'Stale Sign-In'; 'All Tags' = 'STALE_SIGNIN'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'dorm1@c.com'; 'Display Name' = 'Real Dormant User'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'ok3@c.com'; 'Display Name' = 'Clean User'
                'Assessment Category' = 'No Findings'; 'All Tags' = ''
                'Annual License Cost (EUR)' = 400
            }
        )
        $dormUserRows | Export-Excel -Path $dormSrc -WorksheetName 'User Report'
        # Stale placeholder tabs seeded with counts that differ from the recomputed count
        # EITHER BEFORE OR AFTER the fix (Dormant: pre-fix recomputes 2 [dorm1+stale1],
        # post-fix recomputes 1 [dorm1 only] -- 3 placeholders differs from both, so the
        # rebuild always fires regardless of fix state, same idiom as the
        # SHARED_MAILBOX_RETAIN fixture above).
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stalep1@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stalep2@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stalep3@c.com' }
        ) | Export-Excel -Path $dormSrc -WorksheetName 'Dormant'
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stalep4@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stalep5@c.com' }
        ) | Export-Excel -Path $dormSrc -WorksheetName 'Stale Sign-In'
        & $script:scriptPath -OutputFolder $script:dormFolder *> $null
        $script:dormOutFile = (Get-ChildItem $script:dormFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'A STALE_SIGNIN-tagged/categorized row appears on the Stale Sign-In tab' {
        $tab = @(Import-Excel -Path $script:dormOutFile -WorksheetName 'Stale Sign-In')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'stale1@c.com' }).Count | Should -Be 1
    }

    It 'A STALE_SIGNIN-tagged/categorized row does NOT appear on the Dormant tab' {
        $tab = @(Import-Excel -Path $script:dormOutFile -WorksheetName 'Dormant')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'stale1@c.com' }).Count | Should -Be 0 -Because 'stale-sign-in users are workload-ACTIVE by construction, not dormant, and already have their own tab'
    }

    It 'A genuinely DORMANT-tagged row still appears on the Dormant tab (regression guard)' {
        $tab = @(Import-Excel -Path $script:dormOutFile -WorksheetName 'Dormant')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'dorm1@c.com' }).Count | Should -Be 1
    }

    It 'Users with no matching category or tag stay out of either tab' {
        $dormantTab = @(Import-Excel -Path $script:dormOutFile -WorksheetName 'Dormant')
        $staleTab   = @(Import-Excel -Path $script:dormOutFile -WorksheetName 'Stale Sign-In')
        @($dormantTab | Where-Object { $_.'User Principal Name' -eq 'ok3@c.com' }).Count | Should -Be 0
        @($staleTab   | Where-Object { $_.'User Principal Name' -eq 'ok3@c.com' }).Count | Should -Be 0
    }
}

Describe 'M365-SummaryXLS.ps1 -- legacy pre-rename workbook tolerance' -Skip:(-not $script:hasImportExcel) {

    BeforeAll {
        $script:legacyFolder = New-SummaryXlsFixture -Folder (Join-Path $TestDrive 'sxls-legacy') -CategoryHeader 'Recommendation Category'
        & $script:scriptPath -OutputFolder $script:legacyFolder *> $null
        $script:legacyOutFile = (Get-ChildItem $script:legacyFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Renames the legacy Recommendation Category header to Assessment Category' {
        $rows = @(Import-Excel -Path $script:legacyOutFile -WorksheetName 'User Report')
        $rows[0].PSObject.Properties.Name | Should -Contain 'Assessment Category'
        $rows[0].PSObject.Properties.Name | Should -Not -Contain 'Recommendation Category'
    }

    It 'Still rebuilds the Compliance Gap tab correctly from a legacy-header workbook (union of category + tags)' {
        $tab = @(Import-Excel -Path $script:legacyOutFile -WorksheetName 'Compliance Gap')
        $tab.Count | Should -Be 2
        @($tab | Where-Object { $_.'User Principal Name' -eq 'cg2@c.com' }).Count | Should -Be 1 -Because 'the Security-Gap-primary user carries a compliance-gap tag'
    }
}

Describe 'M365-SummaryXLS.ps1 -- BF-142 category-split lockstep (source invariant)' {
    # The customer XLSX was the ONE surface where the Dormant Cloud PC / Cloud PC Review split
    # could silently fold back together: $categoryRenames carried a v0.7-era
    # 'Dormant Cloud PC' -> 'Cloud PC Review' shim, and the merge pass sums same-named pivot
    # rows AFTER renames. Every other surface of the split is behaviour-pinned; this one is a
    # source scan because the rename table and colour map are static data the ImportExcel-
    # gated behavioural tests never exercise. No -Skip: reads source text only.
    BeforeAll {
        $script:sxlsSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1" -Raw
        $script:sxlsSrc.Length | Should -BeGreaterThan 10000 -Because 'non-vacuity: the script source must actually be read'
    }

    It 'categoryRenames carries exactly the OK -> No Findings entry and no Cloud PC shim' {
        $m = [regex]::Match($script:sxlsSrc, '\$categoryRenames\s*=\s*@\{(?<body>[^}]*)\}')
        $m.Success | Should -BeTrue -Because 'non-vacuity: the rename table must be found'
        $renameKeys = [regex]::Matches($m.Groups['body'].Value, "'([^']+)'\s*=") | ForEach-Object { $_.Groups[1].Value }
        @($renameKeys) | Should -Be @('OK') -Because "re-adding a 'Dormant Cloud PC' rename would re-merge the split in the customer workbook alone (BF-142)"
    }

    It 'both split categories have their own cell colour' {
        $script:sxlsSrc | Should -Match "'Dormant Cloud PC'\s*=\s*\[System\.Drawing\.Color\]"
        $script:sxlsSrc | Should -Match "'Background Sync Only'\s*=\s*\[System\.Drawing\.Color\]"
    }

    It 'Test-LoaTabRowMatch skips CA-family tags on Unlicensed CA Scope rather than rejecting the whole row' {
        $start = $script:sxlsSrc.IndexOf('function Test-LoaTabRowMatch')
        $end = $script:sxlsSrc.IndexOf('$tabColors', $start)
        $start | Should -BeGreaterThan -1
        $end | Should -BeGreaterThan $start
        $fn = $script:sxlsSrc.Substring($start, $end - $start)
        $fn | Should -Not -Match "if \(`\$Category -eq 'Unlicensed CA Scope'\) \{ return `$false \}"
        $fn | Should -Match 'CA_COMPLIANCE'
        $fn | Should -Match 'CA_MDO_COMBINED'
        $fn | Should -Match 'RISK_CA_COMPLIANCE'
        $skipIdx = $fn.IndexOf('CA_COMPLIANCE')
        $skipApplyIdx = $fn.IndexOf('$skipTags -contains')
        $unionIdx = $fn.IndexOf('$MatchTags -contains')
        $skipIdx | Should -BeGreaterThan -1
        $skipApplyIdx | Should -BeGreaterThan -1
        $unionIdx | Should -BeGreaterThan -1
        $skipIdx | Should -BeLessThan $unionIdx
        $skipApplyIdx | Should -BeLessThan $unionIdx -Because 'the CA-family continue must run before the tag-union contains check, or CA_COMPLIANCE on an Unlicensed CA Scope row rejoins the P1-buy tab'
        $fn | Should -Match 'AssignedLicenses'
        $fn | Should -Match '\[UNLICENSED\]'
        $fn | Should -Match '\[NOT IN DIRECTORY\]'
        $fn | Should -Match 'IsNullOrWhiteSpace\(\$AssignedLicenses\)'
        ([regex]::Matches($script:sxlsSrc, '-AssignedLicenses')).Count | Should -Be 2 -Because 'Pass 1 (cells) and Pass 2 (Import-Excel) must both pass license status, or a Dormant-primary unlicensed CA row rejoins Compliance Gap on one pass'
        $script:sxlsSrc | Should -Match "'Unlicensed CA Scope'\s*=\s*@\('Unlicensed CA Scope'\)"
    }
}

Describe 'M365-SummaryXLS.ps1 -- Unlicensed CA Scope stays off the Compliance Gap tab' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:caSplitFolder = Join-Path $TestDrive 'sxls-ca-split'
        New-Item -ItemType Directory -Path $script:caSplitFolder -Force | Out-Null
        $src = Join-Path $script:caSplitFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $userRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'lic@c.com'; 'Display Name' = 'Licensed CA'
                'Assessment Category' = 'Compliance Gap'; 'All Tags' = 'CA_COMPLIANCE'
                'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'u@c.com'; 'Display Name' = 'Unlicensed CA'
                'Assessment Category' = 'Unlicensed CA Scope'; 'All Tags' = 'CA_COMPLIANCE'
                'Assigned Licenses' = '[UNLICENSED]'
                'Annual License Cost (EUR)' = 0
            }
            [PSCustomObject]@{
                'User Principal Name' = 'pim@c.com'; 'Display Name' = 'Unlicensed PIM+CA'
                'Assessment Category' = 'Unlicensed CA Scope'; 'All Tags' = 'PIM_COMPLIANCE;CA_COMPLIANCE'
                'Assigned Licenses' = '[UNLICENSED]'
                'Annual License Cost (EUR)' = 0
            }
            [PSCustomObject]@{
                'User Principal Name' = 'd@c.com'; 'Display Name' = 'Unlicensed CA + Dormant tag'
                'Assessment Category' = 'Unlicensed CA Scope'; 'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Assigned Licenses' = '[UNLICENSED]'
                'Annual License Cost (EUR)' = 0
            }
            [PSCustomObject]@{
                'User Principal Name' = 'dormca@c.com'; 'Display Name' = 'Dormant primary unlicensed CA'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Assigned Licenses' = '[UNLICENSED]'
                'Annual License Cost (EUR)' = 0
            }
            [PSCustomObject]@{
                'User Principal Name' = 'nidca@c.com'; 'Display Name' = 'Dormant primary not-in-directory CA'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Assigned Licenses' = '[NOT IN DIRECTORY]'
                'Annual License Cost (EUR)' = 0
            }
            [PSCustomObject]@{
                'User Principal Name' = 'dormlic@c.com'; 'Display Name' = 'Dormant primary licensed CA'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'unkca@c.com'; 'Display Name' = 'Dormant primary unmeasured CA'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Assigned Licenses' = ''
                'Annual License Cost (EUR)' = 96
            }
        )
        $userRows | Export-Excel -Path $src -WorksheetName 'User Report'
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stale-cg@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale-cg2@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale-cg3@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale-cg4@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale-cg5@c.com' }
        ) | Export-Excel -Path $src -WorksheetName 'Compliance Gap'
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stale-ucs@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale-ucs2@c.com' }
        ) | Export-Excel -Path $src -WorksheetName 'Unlicensed CA Scope'
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stale-dorm@c.com' }
            [PSCustomObject]@{ 'User Principal Name' = 'stale-dorm2@c.com' }
        ) | Export-Excel -Path $src -WorksheetName 'Dormant'
        & $script:scriptPath -OutputFolder $script:caSplitFolder *> $null
        $script:caSplitOut = (Get-ChildItem $script:caSplitFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Produces the customer-facing assessment copy' {
        $script:caSplitOut | Should -Not -BeNullOrEmpty
    }

    It 'Compliance Gap tab is licensed CA only -- CA_COMPLIANCE on an Unlicensed CA Scope row does not land here' {
        $tab = @(Import-Excel -Path $script:caSplitOut -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'lic@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'u@c.com' }).Count | Should -Be 0
        @($tab | Where-Object { $_.'User Principal Name' -eq 'd@c.com' }).Count | Should -Be 0
    }

    It 'Unlicensed Dormant primary with CA_COMPLIANCE does not join the Compliance Gap tab' {
        $tab = @(Import-Excel -Path $script:caSplitOut -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'dormca@c.com' }).Count | Should -Be 0 -Because 'Dormant (38) beats Unlicensed CA (109), so the skip must key on license status, not only on category Unlicensed CA Scope'
        @($tab | Where-Object { $_.'User Principal Name' -eq 'nidca@c.com' }).Count | Should -Be 0
        @($tab | Where-Object { $_.'User Principal Name' -eq 'dormlic@c.com' }).Count | Should -Be 1 -Because 'licensed Dormant+CA must still union onto Compliance Gap'
        @($tab | Where-Object { $_.'User Principal Name' -eq 'unkca@c.com' }).Count | Should -Be 0 -Because 'an unmeasured Assigned Licenses cell must not be treated as licensed for CA-family tag union'
    }

    It 'PIM_COMPLIANCE on an Unlicensed CA Scope row still joins the Compliance Gap tab' {
        $tab = @(Import-Excel -Path $script:caSplitOut -WorksheetName 'Compliance Gap')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'pim@c.com' }).Count | Should -Be 1 -Because 'the CA-family skip must not drop non-CA tags from tag union'
    }

    It 'Unlicensed CA Scope tab is category-primary only' {
        $tab = @(Import-Excel -Path $script:caSplitOut -WorksheetName 'Unlicensed CA Scope')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'u@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'pim@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'd@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'lic@c.com' }).Count | Should -Be 0
    }

    It 'DORMANT on an Unlicensed CA Scope row still joins the Dormant tab' {
        $sheets = @(Get-ExcelSheetInfo -Path $script:caSplitOut)
        @($sheets | Where-Object { $_.Name -eq 'Dormant' }).Count | Should -Be 1 -Because 'a Dormant tab must be rebuilt when an Unlicensed CA Scope row carries DORMANT'
        $tab = @(Import-Excel -Path $script:caSplitOut -WorksheetName 'Dormant')
        @($tab | Where-Object { $_.'User Principal Name' -eq 'd@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'dormca@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'nidca@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'dormlic@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'unkca@c.com' }).Count | Should -Be 1
        @($tab | Where-Object { $_.'User Principal Name' -eq 'u@c.com' }).Count | Should -Be 0
    }
}

Describe 'M365-SummaryXLS.ps1 -- category colour map covers every scenario-emitted category (source invariant)' {
    # 170's 'Archive Storage Warning' (PR #284) shipped without a $catCellColors entry, so its
    # workbook rows took the default fill while both storage-warning siblings were coloured.
    # The category list is derived from scenario source (AST scan in ScenarioTagScanner.psm1,
    # shared with the tag guards) and the map keys from this script's AST, so a new category
    # fails here instead of silently going uncoloured. No -Skip: reads source only.
    #
    # $knownUncoloured is a RATCHET, not an allowlist to grow: the audit that added this guard
    # found these emitted categories already missing from the map (the heatmap's CAT_COLORS
    # gives most of them its muted default too, so neither surface can supply the family).
    # Colouring one means deleting it here -- the second It fails until you do.
    BeforeAll {
        Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force
        $script:scan = Get-AllEmittedScenarioCategories -ScenarioDir "$PSScriptRoot\..\scenarios"

        $sxParseErrors = $null
        $sxAst = [System.Management.Automation.Language.Parser]::ParseFile(
            (Resolve-Path "$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1").Path, [ref]$null, [ref]$sxParseErrors)
        @($sxParseErrors) | Should -BeNullOrEmpty -Because 'a partial AST of an unparseable script would still yield map keys'
        $mapAssign = @($sxAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$catCellColors'
        }, $true))
        $mapAssign.Count | Should -Be 1 -Because 'non-vacuity: exactly one $catCellColors assignment must be found'
        $ht = $mapAssign[0].Right.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        $script:colourByCat = @{}
        foreach ($kv in $ht.KeyValuePairs) { $script:colourByCat[$kv.Item1.Value] = $kv.Item2.Extent.Text }

        $script:knownUncoloured = @(
            'Archive Waste', 'Business Downgrade', 'Business Premium Review', 'Calling Plan Right-Sizing',
            'Compliance Coverage Review', 'Compliance Posture Review', 'Copilot Active', 'Copilot Adoption',
            'Copilot At Risk', 'Data Gap', 'Defender Coverage Review', 'Defender Overlap',
            'Device Account Review', 'Duplicate Person Review', 'E3 to E1 Review', 'E5 Voice Review',
            'EXO Right-Sizing', 'Entra P2 Downgrade', 'Entra Suite Overlap', 'Exchange Kiosk Candidate',
            'Exchange Shelfware', 'Exchange-Only Downgrade', 'External Sharing Review', 'F3 to F1 Review',
            'Forwarding Mailbox', 'Frankenstein Suite', 'Frontline Right-Sizing', 'Guest Account Review',
            'Intune Device Reclaim', 'Intune Shelfware', 'Intune Suite Overlap', 'License Arbitrage',
            'Never Activated', 'Non-Human Add-On', 'Onboarding Watch', 'OneDrive Kiosk Risk',
            'Overlapping License', 'Power BI Activity Review', 'Power BI PPU Activity Review', 'Power BI Pro Overlap',
            'Power BI Review', 'Security Gap', 'SharePoint Underutilization', 'Shared Mailbox Candidate',
            'Shelfware', 'Stale App Activation', 'Standalone Apps Review',
            'Teams Phone Review', 'Teams Standalone Shelfware', 'Teams Unbundling', 'Unattended License Compliance',
            'Unattended License Review', 'Unlicensed Data Risk', 'Usage Observation', 'Viral Cleanup',
            'Visio Overlap', 'Windows License Waste'
        )
    }

    It 'scans scenario categories completely (non-vacuity)' {
        @($script:scan.Unresolved) | Should -BeNullOrEmpty -Because 'a Category assignment the scanner cannot resolve would drop its categories from this guard -- teach Resolve-ScenarioCategoryValue the new form'
        $script:scan.Categories.Count | Should -BeGreaterThan 80
        # The dynamic helper path (110's `& $categoryFor 'TAG'`) must yield the helper's
        # returns, never its tag arguments.
        $script:scan.Categories | Should -Contain 'Shared Mailbox Compliance'
        $script:scan.Categories | Should -Contain 'Unlicensed CA Scope'
        $script:scan.Categories | Should -Not -Contain 'PIM_COMPLIANCE'
        $script:colourByCat.Count | Should -BeGreaterThan 50
    }

    It 'every emitted category has a cell colour, apart from the known-gap ratchet' {
        # An exact count, not a ceiling: with a ceiling, colouring a few entries would leave
        # room to list new ones later without touching this number. Every change to the list
        # is a deliberate edit here -- lower it when an entry is coloured, never raise it.
        $script:knownUncoloured.Count | Should -Be 57 -Because 'the ratchet only shrinks: colour a new category instead of listing it, and lower this count when you colour one'
        $missing = @($script:scan.Categories | Where-Object { -not $script:colourByCat.ContainsKey($_) })
        $newGaps = @($missing | Where-Object { $script:knownUncoloured -cnotcontains $_ })
        $newGaps | Should -BeNullOrEmpty -Because 'a scenario-emitted category needs a $catCellColors entry in M365-SummaryXLS.ps1, or its workbook rows take the default fill'
        $closed = @($script:knownUncoloured | Where-Object { $missing -cnotcontains $_ })
        $closed | Should -BeNullOrEmpty -Because 'a coloured (or no longer emitted) category must be removed from $knownUncoloured so the ratchet only shrinks'
    }

    It 'all four storage warnings share one family fill' {
        # 170's three quota arms plus its scenario-level fallback category. Presence alone is
        # not enough: the ratchet stops passing the moment a key exists, so without an equality
        # per entry one of them could drift to another colour and every test here would still
        # be green -- the split this guard exists to catch. Same shape as the heatmap's pin in
        # tests/GuideCoverage.Tests.ps1.
        $storageCats = @('Mailbox Storage Warning', 'Archive Storage Warning',
                         'OneDrive Storage Warning', 'Storage Warning')
        foreach ($cat in $storageCats) {
            $script:scan.Categories | Should -Contain $cat -Because "170-StorageWarnings.ps1 emits '$cat'"
            $script:colourByCat.ContainsKey($cat) | Should -BeTrue -Because "'$cat' needs a fill of its own"
        }
        # TEXTUAL equality, not evaluated colour: $colourByCat holds each value's source text
        # (the AST is parsed, never run). Today all four are the byte-identical FromArgb literal,
        # so text equality and colour equality coincide. They stop coinciding the moment these
        # entries share a non-literal expression -- one helper call, or a palette lookup, reads
        # as one string here while returning different colours per call site, and this It would
        # pass on a split family (adversarial review of 0e45710 proved that with a stateful
        # helper). If a later edit replaces these literals, re-verify by EVALUATING the map.
        $fills = @($storageCats | ForEach-Object { $script:colourByCat[$_] } | Sort-Object -Unique)
        $fills.Count | Should -Be 1 -Because 'one family of finding must not take several fills'
    }
}

Describe 'M365-SummaryXLS.ps1 -- Assessment Tier cell colours (behaviour)' -Skip:(-not $script:hasImportExcel) {
    # The category column says WHAT was found; this column says what to DO (1 remove,
    # 2 right-size, 3 compliance). Read back from the produced workbook rather than pinned in
    # source: a fill that is computed but never applied to the tier CELL is the failure mode a
    # source assertion cannot see, and an empty tier must stay unfilled.
    BeforeAll {
        $script:tierFolder = Join-Path $TestDrive 'sxls-tier'
        New-Item -ItemType Directory -Path $script:tierFolder -Force | Out-Null
        $tierSrc = Join-Path $script:tierFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        @(
            [PSCustomObject]@{
                'User Principal Name' = 't1@c.com'; 'Display Name' = 'Removal'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT'
                'Assessment Tier' = 1; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
            [PSCustomObject]@{
                'User Principal Name' = 't2@c.com'; 'Display Name' = 'Right-size'
                'Assessment Category' = 'Storage Warning'; 'All Tags' = 'STORAGE_WARNING'
                'Assessment Tier' = 2; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
            [PSCustomObject]@{
                'User Principal Name' = 't3@c.com'; 'Display Name' = 'Compliance'
                'Assessment Category' = 'Compliance Gap'; 'All Tags' = 'PIM_COMPLIANCE'
                'Assessment Tier' = 3; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
            [PSCustomObject]@{
                'User Principal Name' = 'none@c.com'; 'Display Name' = 'No Finding'
                'Assessment Category' = 'No Findings'; 'All Tags' = ''
                'Assessment Tier' = $null; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
        ) | Export-Excel -Path $tierSrc -WorksheetName 'User Report'
        & $script:scriptPath -OutputFolder $script:tierFolder *> $null
        $script:tierOut = (Get-ChildItem $script:tierFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName

        # EPPlus reports a solid fill's colour as an 8-digit ARGB string; an unfilled cell has
        # PatternType None and no colour at all.
        function script:Get-TierCellFill {
            param([string]$Upn)
            $pkg = Open-ExcelPackage -Path $script:tierOut
            try {
                $ws = $pkg.Workbook.Worksheets['User Report']
                $upnCol = -1; $tCol = -1
                for ($c = 1; $c -le $ws.Dimension.End.Column; $c++) {
                    $h = $ws.Cells[1, $c].Text
                    if ($h -eq 'User Principal Name') { $upnCol = $c }
                    if ($h -eq 'Assessment Tier')     { $tCol = $c }
                }
                if ($upnCol -lt 1 -or $tCol -lt 1) { throw "fixture broken: upn col $upnCol, tier col $tCol" }
                for ($r = 2; $r -le $ws.Dimension.End.Row; $r++) {
                    if ($ws.Cells[$r, $upnCol].Text -ne $Upn) { continue }
                    $fill = $ws.Cells[$r, $tCol].Style.Fill
                    $isSolid = $fill.PatternType -eq [OfficeOpenXml.Style.ExcelFillStyle]::Solid
                    return [PSCustomObject]@{
                        Tier    = $ws.Cells[$r, $tCol].Text
                        Pattern = [string]$fill.PatternType
                        Rgb     = if ($isSolid) { [string]$fill.BackgroundColor.Rgb } else { $null }
                    }
                }
                throw "fixture broken: no row for $Upn"
            } finally { Close-ExcelPackage $pkg -NoSave }
        }
    }

    It 'Produces the customer-facing assessment copy' {
        $script:tierOut | Should -Not -BeNullOrEmpty
    }

    It 'Fills each tier with its own colour' {
        $t1 = Get-TierCellFill -Upn 't1@c.com'
        $t2 = Get-TierCellFill -Upn 't2@c.com'
        $t3 = Get-TierCellFill -Upn 't3@c.com'
        # Non-vacuity: the fixture really carries the three tiers.
        @($t1.Tier, $t2.Tier, $t3.Tier) | Should -Be @('1', '2', '3')
        foreach ($t in @($t1, $t2, $t3)) {
            $t.Pattern | Should -BeExactly 'Solid' -Because "tier $($t.Tier) must be filled"
            $t.Rgb | Should -Not -BeNullOrEmpty
        }
        @(@($t1.Rgb, $t2.Rgb, $t3.Rgb) | Sort-Object -Unique).Count | Should -Be 3 -Because 'the three tiers must be told apart, not share one fill'
        # The exact colours as the workbook stores them, so a silent repaint fails here.
        $t1.Rgb | Should -BeLike '*FFE0D2'
        $t2.Rgb | Should -BeLike '*C8F5F3'
        $t3.Rgb | Should -BeLike '*F5CDDC'
    }

    It 'Leaves an empty tier unfilled' {
        $none = Get-TierCellFill -Upn 'none@c.com'
        $none.Tier | Should -BeNullOrEmpty -Because 'non-vacuity: this row really has no tier'
        $none.Pattern | Should -BeExactly 'None' -Because 'no finding means nothing to act on; a fill would read as a fourth tier'
    }
}

Describe 'M365-SummaryXLS.ps1 -- every emitted tier has a colour (source invariant)' {
    # Lockstep with scenarios/*.ps1: the map is keyed by the three values Classes.psm1 declares,
    # so a scenario introducing a fourth fails here instead of shipping an uncoloured cell --
    # the drift that left 57 categories without a fill. No -Skip: reads source only.
    BeforeAll {
        $script:tierParseErrors = $null
        $sxAstT = [System.Management.Automation.Language.Parser]::ParseFile(
            (Resolve-Path "$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1").Path, [ref]$null, [ref]$script:tierParseErrors)
        @($script:tierParseErrors) | Should -BeNullOrEmpty -Because 'a partial AST would still yield map keys'
        $tierAssign = @($sxAstT.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left.Extent.Text -eq '$tierCellColors'
        }, $true))
        $tierAssign.Count | Should -Be 1 -Because 'non-vacuity: exactly one $tierCellColors assignment must be found'
        $htT = $tierAssign[0].Right.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)
        $script:tierKeys = @($htT.KeyValuePairs | ForEach-Object { $_.Item1.Value })

        # Every Tier literal a fired Recommendation can carry: the scenario-level hashtable key
        # ScenarioEngine backfills onto a rec that leaves Tier unset, plus every rec-level
        # override.
        #
        # The right-hand side is RESOLVED to what it can yield, never mined for literals: an
        # earlier draft took every integer anywhere in the expression, so `$rec.Tier = $x + 1`
        # registered the 1 and reported nothing (adversarial review of 51a786a proved it), and
        # a non-integer constant such as `Tier = '4'` counted as resolved while contributing no
        # value at all (the panel's finding). Both shipped an uncoloured cell under a green
        # guard. Anything this cannot resolve is REPORTED, so the non-vacuity It fails instead.
        $script:emittedTiers = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        $script:tierScanErrors = [System.Collections.Generic.List[string]]::new()
        function script:Resolve-TierValue {
            param($Node, $FileAst, $Values, $Unresolved, $Where, [int]$Depth = 0)
            $L = 'System.Management.Automation.Language'
            if ($Depth -gt 12 -or $null -eq $Node) { $Unresolved.Add("$Where : too deep or empty: $($Node.Extent.Text)"); return }
            if ($Node -is "$L.ConstantExpressionAst" -and $Node -isnot "$L.StringConstantExpressionAst") {
                if ($Node.Value -is [int]) { [void]$Values.Add([string]$Node.Value) }
                else { $Unresolved.Add("$Where : tier is not an integer literal: $($Node.Extent.Text)") }
                return
            }
            if ($Node -is "$L.CommandExpressionAst") { Resolve-TierValue $Node.Expression $FileAst $Values $Unresolved $Where ($Depth + 1); return }
            if ($Node -is "$L.ParenExpressionAst")   { Resolve-TierValue $Node.Pipeline   $FileAst $Values $Unresolved $Where ($Depth + 1); return }
            if ($Node -is "$L.PipelineAst" -and $Node.PipelineElements.Count -eq 1) {
                Resolve-TierValue $Node.PipelineElements[0] $FileAst $Values $Unresolved $Where ($Depth + 1); return
            }
            if ($Node -is "$L.StatementBlockAst") {
                foreach ($st in $Node.Statements) { Resolve-TierValue $st $FileAst $Values $Unresolved $Where ($Depth + 1) }
                return
            }
            if ($Node -is "$L.IfStatementAst") {
                foreach ($clause in $Node.Clauses) { Resolve-TierValue $clause.Item2 $FileAst $Values $Unresolved $Where ($Depth + 1) }
                if ($Node.ElseClause) { Resolve-TierValue $Node.ElseClause $FileAst $Values $Unresolved $Where ($Depth + 1) }
                return
            }
            # A variable RHS (275's `$rec.Tier = $tier`) resolves to every value that variable is
            # assigned in the same file -- an over-approximation on purpose: this guard asks which
            # tiers can REACH the workbook, so covering a branch that cannot fire costs nothing,
            # while missing one leaves a cell unfilled.
            if ($Node -is "$L.VariableExpressionAst") {
                $varName = $Node.VariablePath.UserPath
                $assigns = @($FileAst.FindAll({
                    param($n)
                    $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                    $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $n.Left.VariablePath.UserPath -eq $varName
                }, $true))
                if (-not $assigns) { $Unresolved.Add("$Where : tier variable never assigned in this file: $($Node.Extent.Text)"); return }
                # Resolve into a FRESH set, not straight into $Values: a variable that yields
                # nothing must be reported, and counting $Values cannot tell "added nothing"
                # from "added a value another scenario already contributed".
                $viaVar = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
                foreach ($a in $assigns) {
                    # The same operator check the assignment site gets: `$tier += 3` yields 4, not
                    # the 3 its right-hand side shows, so walking it would register a value the
                    # code never produces -- the round-1 miner bug, one hop through a variable.
                    if ($a.Operator -ne 'Equals') {
                        $Unresolved.Add("$Where : non-plain assignment to a tier variable: $($a.Extent.Text)")
                        continue
                    }
                    Resolve-TierValue $a.Right $FileAst $viaVar $Unresolved $Where ($Depth + 1)
                }
                if ($viaVar.Count -eq 0) {
                    $Unresolved.Add("$Where : tier variable resolved to no value: $($Node.Extent.Text)")
                } else {
                    foreach ($v in $viaVar) { [void]$Values.Add($v) }
                }
                return
            }
            $Unresolved.Add("$Where : unresolved tier expression: $($Node.Extent.Text)")
        }
        foreach ($file in (Get-ChildItem "$PSScriptRoot\..\scenarios" -Filter '*.ps1')) {
            $fileErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$fileErrors)
            if (@($fileErrors).Count -gt 0) { $script:tierScanErrors.Add("$($file.Name): parse error"); continue }
            $sites = $ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.MemberExpressionAst] -and
                $n.Left.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $n.Left.Member.Value -eq 'Tier'
            }, $true)
            foreach ($s in $sites) {
                if ($s.Operator -ne 'Equals') { $script:tierScanErrors.Add("$($file.Name): non-plain tier assignment: $($s.Extent.Text)"); continue }
                Resolve-TierValue $s.Right $ast $script:emittedTiers $script:tierScanErrors $file.Name
            }
            foreach ($t in $ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)) {
                foreach ($kv in $t.KeyValuePairs) {
                    if ($kv.Item1 -isnot [System.Management.Automation.Language.StringConstantExpressionAst]) { continue }
                    if ($kv.Item1.Value -ne 'Tier') { continue }
                    Resolve-TierValue $kv.Item2 $ast $script:emittedTiers $script:tierScanErrors $file.Name
                }
            }
        }
    }

    It 'resolves a tier expression rather than mining it for literals' {
        # The live scan above cannot fail on the two shapes round 1 was about, because no
        # scenario uses them: on today's corpus the discarded literal-miner returns the same
        # {1,2,3} and the same zero errors, so reverting the resolver would leave that It green
        # (panel finding, round 2). These synthetic expressions pin the resolver itself, so the
        # class stays closed without depending on a scenario ever writing one.
        function script:Test-TierExpr {
            param([string]$Code)
            $a = [System.Management.Automation.Language.Parser]::ParseInput($Code, [ref]$null, [ref]$null)
            $vals = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
            $errs = [System.Collections.Generic.List[string]]::new()
            # Match the live scan's own predicate, including the member NAME: without it a
            # snippet carrying two member assignments would silently pin the wrong node.
            $site = $a.Find({
                param($n)
                $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.MemberExpressionAst] -and
                $n.Left.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $n.Left.Member.Value -eq 'Tier'
            }, $true)
            if ($site) {
                Resolve-TierValue $site.Right $a $vals $errs 'synthetic'
            } else {
                $kv = $a.Find({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true).KeyValuePairs |
                    Where-Object { $_.Item1.Value -eq 'Tier' } | Select-Object -First 1
                Resolve-TierValue $kv.Item2 $a $vals $errs 'synthetic'
            }
            [PSCustomObject]@{ Values = @($vals); Errors = @($errs) }
        }

        # Resolvable, and exactly what the expression yields.
        (Test-TierExpr '$rec.Tier = 2').Values | Should -Be @('2')
        (Test-TierExpr '$rec.Tier = 2').Errors | Should -BeNullOrEmpty
        $ifExpr = Test-TierExpr '$rec.Tier = if ($ctx.IsAdmin) { 2 } else { 3 }'
        $ifExpr.Values | Should -Be @('2', '3')
        $ifExpr.Errors | Should -BeNullOrEmpty
        # A condition is not a value: the 9 must not be harvested.
        (Test-TierExpr '$rec.Tier = if ($n -eq 9) { 1 } else { 2 }').Values | Should -Be @('1', '2')
        $viaVar = Test-TierExpr '$t = 1
$t = 2
$rec.Tier = $t'
        $viaVar.Values | Should -Be @('1', '2')
        $viaVar.Errors | Should -BeNullOrEmpty
        (Test-TierExpr '@{ Tag = ''X''; Tier = 3 }').Values | Should -Be @('3')
        $twoMembers = Test-TierExpr '$rec.Status = 9
$rec.Tier = 2'
        $twoMembers.Values | Should -Be @('2') -Because 'the Tier site is the one under test, not whatever member comes first'
        $twoMembers.Errors | Should -BeNullOrEmpty

        # Reported, contributing nothing -- the round-1 counterexamples and their neighbours.
        foreach ($code in @(
            '$x = 3
$rec.Tier = $x + 1',            # compound: the old miner registered the 1
            '@{ Tag = ''X''; Tier = ''4'' }',  # non-integer constant: coerced by [int]$Tier at runtime
            '$rec.Tier = (Get-Random)',        # unknown call
            '$rec.Tier = $undefinedHere',      # variable with no assignment in this file
            '$t = ''1''
$rec.Tier = $t',                   # variable that yields no integer
            '$rec.Tier = 2.5',                 # a number, but not an integer tier
            '$rec.Tier = $true'                # a constant, but not a number at all
        )) {
            $res = Test-TierExpr $code
            $res.Values | Should -BeNullOrEmpty -Because "no value may be claimed for: $code"
            $res.Errors | Should -Not -BeNullOrEmpty -Because "this must be reported, not passed over: $code"
        }

        # A compound assignment to the variable is reported rather than walked: `$t += 3` makes
        # the tier 4, not the 3 its right-hand side shows. The plain `$t = 1` before it is still
        # a value the variable really takes, so it is kept -- what matters is that the += is not
        # silently treated as if it yielded 3.
        $compound = Test-TierExpr '$t = 1
$t += 3
$rec.Tier = $t'
        $compound.Errors | Should -Not -BeNullOrEmpty -Because 'a compound assignment yields a value its right-hand side does not show'
        # Exact, not just "3 is absent": an implementation that abandons the whole variable on
        # the first compound assignment would also drop the legitimate 1 and still pass a
        # not-contains check, losing a real tier if that variable were its only source.
        $compound.Values | Should -Be @('1') -Because 'the plain assignment before it still yields a tier'
    }

    It 'scans scenario tiers completely (non-vacuity)' {
        @($script:tierScanErrors) | Should -BeNullOrEmpty -Because 'a Tier the scanner cannot resolve would drop out of this guard'
        @($script:emittedTiers) | Should -Contain '1'
        @($script:emittedTiers) | Should -Contain '2'
        @($script:emittedTiers) | Should -Contain '3'
        $script:tierKeys.Count | Should -Be 3
    }

    It 'every tier a scenario can emit has a fill' {
        $missing = @($script:emittedTiers | Where-Object { $script:tierKeys -notcontains $_ })
        $missing | Should -BeNullOrEmpty -Because 'a tier with no $tierCellColors entry leaves that cell unfilled in the customer workbook'
    }

    It 'the map colours nothing a scenario never emits' {
        $extra = @($script:tierKeys | Where-Object { @($script:emittedTiers) -notcontains $_ })
        $extra | Should -BeNullOrEmpty -Because 'a key for a tier nothing emits is dead weight and hides a rename'
    }
}

Describe 'M365-SummaryXLS.ps1 -- a rebuilt category tab keeps its fills' -Skip:(-not $script:hasImportExcel) {
    # Pass 2 rebuilds a category tab by deleting it and re-exporting the rows, and Export-Excel
    # writes fresh cells: every rebuilt topic tab used to ship with an uncoloured category cell,
    # and an uncoloured tier cell once that column was coloured too, while User Report showed
    # both. The fixture forces a rebuild (the seeded tab's row count differs from the recomputed
    # membership) and then reads the fills back out of the produced file, because a fill that is
    # re-applied to the wrong sheet, or dropped by the save, is invisible to a source assertion.
    BeforeAll {
        $script:rbFolder = Join-Path $TestDrive 'sxls-rebuild'
        New-Item -ItemType Directory -Path $script:rbFolder -Force | Out-Null
        $rbSrc = Join-Path $script:rbFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        $rbRows = @(
            [PSCustomObject]@{
                'User Principal Name' = 'rb1@c.com'; 'Display Name' = 'Direct Member'
                'Assessment Category' = 'Compliance Gap'; 'All Tags' = 'RISK_CA_COMPLIANCE'
                'Assessment Tier' = 3; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'rb2@c.com'; 'Display Name' = 'Demoted Member'
                'Assessment Category' = 'Security Gap'; 'All Tags' = 'SECURITY_GAP; RISK_CA_COMPLIANCE'
                'Assessment Tier' = 3; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 96
            }
            [PSCustomObject]@{
                'User Principal Name' = 'rb3@c.com'; 'Display Name' = 'Dormant Seat'
                'Assessment Category' = 'Dormant'; 'All Tags' = 'DORMANT'
                'Assessment Tier' = 1; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
            [PSCustomObject]@{
                'User Principal Name' = 'rb4@c.com'; 'Display Name' = 'Clean Seat'
                'Assessment Category' = 'OK'; 'All Tags' = ''
                'Assessment Tier' = $null; 'Assigned Licenses' = 'SPE_E3'
                'Annual License Cost (EUR)' = 400
            }
        )
        $rbRows | Export-Excel -Path $rbSrc -WorksheetName 'User Report'
        # Seeded with ONE row while the recomputed membership is two (the Security-Gap-primary
        # row joins by tag), so the count differs and Pass 2 rebuilds this tab.
        @($rbRows[0]) | Export-Excel -Path $rbSrc -WorksheetName 'Compliance Gap'
        & $script:scriptPath -OutputFolder $script:rbFolder *> $null
        $script:rbOut = (Get-ChildItem $script:rbFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName

        function script:Get-SheetFills {
            param([string]$Sheet)
            $pkg = Open-ExcelPackage -Path $script:rbOut
            try {
                $ws = $pkg.Workbook.Worksheets[$Sheet]
                if (-not $ws) { throw "fixture broken: no sheet '$Sheet'" }
                $catCol = -1; $tierCol = -1
                for ($c = 1; $c -le $ws.Dimension.End.Column; $c++) {
                    $h = $ws.Cells[1, $c].Text
                    if ($h -eq 'Assessment Category') { $catCol = $c }
                    if ($h -eq 'Assessment Tier')     { $tierCol = $c }
                }
                if ($catCol -lt 1 -or $tierCol -lt 1) { throw "fixture broken: cat $catCol, tier $tierCol on '$Sheet'" }
                $out = [System.Collections.Generic.List[object]]::new()
                for ($r = 2; $r -le $ws.Dimension.End.Row; $r++) {
                    $catFill  = $ws.Cells[$r, $catCol].Style.Fill
                    $tierFill = $ws.Cells[$r, $tierCol].Style.Fill
                    $out.Add([PSCustomObject]@{
                        Category     = $ws.Cells[$r, $catCol].Text
                        Tier         = $ws.Cells[$r, $tierCol].Text
                        CategoryFill = [string]$catFill.PatternType
                        TierFill     = [string]$tierFill.PatternType
                        CategoryRgb  = if ($catFill.PatternType -eq [OfficeOpenXml.Style.ExcelFillStyle]::Solid) { [string]$catFill.BackgroundColor.Rgb } else { $null }
                        TierRgb      = if ($tierFill.PatternType -eq [OfficeOpenXml.Style.ExcelFillStyle]::Solid) { [string]$tierFill.BackgroundColor.Rgb } else { $null }
                    })
                }
                return $out
            } finally { Close-ExcelPackage $pkg -NoSave }
        }
    }

    It 'Produces the customer-facing assessment copy' {
        # First, so a script that failed or wrote nothing fails HERE by name. Pester still runs
        # the later Its and they still throw 'cannot bind argument to parameter Path because it
        # is null' out of Open-ExcelPackage -- this adds a named failure that says what went
        # wrong, it does not suppress the cascade. Same guard the sibling tier-fill Describe
        # opens with.
        $script:rbOut | Should -Not -BeNullOrEmpty -Because 'the post-processor must have produced a workbook for anything below to mean anything'
    }

    It 'Rebuilds the tab (non-vacuity: the guard is pointless if no rebuild happened)' {
        $rows = @(Get-SheetFills -Sheet 'Compliance Gap')
        $rows.Count | Should -Be 2 -Because 'the seeded tab held 1 row and the recomputed membership is 2, which is what triggers the rebuild'
    }

    It 'Keeps the category fill on a rebuilt row whose category has one' {
        $row = @(Get-SheetFills -Sheet 'Compliance Gap') | Where-Object { $_.Category -eq 'Compliance Gap' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the rebuilt tab really holds this row'
        $row.CategoryFill | Should -BeExactly 'Solid' -Because 'Compliance Gap is in the colour map and must stay filled after the rebuild'
        $row.CategoryRgb | Should -Not -BeNullOrEmpty
    }

    It 'Still leaves an uncoloured category uncoloured after the rebuild' {
        # 'Security Gap' is one of the categories with no entry in the map (the shrink-only
        # ratchet above lists it). The rebuild must re-apply what Pass 1 would have painted --
        # not invent a colour for a category that deliberately has none.
        $row = @(Get-SheetFills -Sheet 'Compliance Gap') | Where-Object { $_.Category -eq 'Security Gap' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty -Because 'this row joins the tab by tag, which is what puts an uncoloured category on it'
        $row.CategoryFill | Should -BeExactly 'None'
        $row.TierFill | Should -BeExactly 'Solid' -Because 'its tier is still 3, and the tier column is coloured independently of the category'
    }

    It 'Keeps the tier fill on every rebuilt row' {
        foreach ($row in @(Get-SheetFills -Sheet 'Compliance Gap')) {
            $row.Tier | Should -Not -BeNullOrEmpty -Because 'non-vacuity: these fixture rows really carry a tier'
            $row.TierFill | Should -BeExactly 'Solid' -Because "tier $($row.Tier) must stay filled after the rebuild"
        }
    }

    It 'Fills a renamed category, so the fill runs after the rename not before' {
        # 'OK' becomes 'No Findings', which has its own colour. Pass 1 renames every row first
        # and paints afterwards; painting first would look up the pre-rename value, find no
        # entry, and leave these rows blank. Splitting the rename loop from the fill pass is
        # what made that order something a future edit could get wrong, so it is pinned here.
        $row = @(Get-SheetFills -Sheet 'User Report') | Where-Object { $_.Category -eq 'No Findings' } | Select-Object -First 1
        $row | Should -Not -BeNullOrEmpty -Because "the fixture's 'OK' row must have been renamed"
        $row.CategoryFill | Should -BeExactly 'Solid' -Because 'the renamed value is in the colour map'
        $row.CategoryRgb | Should -BeLike '*DCF5DC' -Because 'No Findings is the light green fill'
    }

    It 'Gives a rebuilt row the same fills the same row has on User Report' {
        $rebuilt = @(Get-SheetFills -Sheet 'Compliance Gap') | Where-Object { $_.Category -eq 'Compliance Gap' } | Select-Object -First 1
        $master  = @(Get-SheetFills -Sheet 'User Report')     | Where-Object { $_.Category -eq 'Compliance Gap' } | Select-Object -First 1
        $rebuilt | Should -Not -BeNullOrEmpty
        $master  | Should -Not -BeNullOrEmpty
        # Both sides must actually be filled before comparing: two nulls are equal, so a bare
        # equality would pass on a workbook where NEITHER sheet got a colour (panel, round 1).
        $rebuilt.CategoryRgb | Should -Not -BeNullOrEmpty -Because 'an unfilled pair would compare equal'
        $rebuilt.TierRgb     | Should -Not -BeNullOrEmpty
        $rebuilt.CategoryRgb | Should -BeExactly $master.CategoryRgb -Because 'the same finding must not read as two colours on two tabs'
        $rebuilt.TierRgb     | Should -BeExactly $master.TierRgb
    }
}

# The fourteen audit-log evidence columns (the thirteen of audit-log collector PR 1 and, since the Copilot identity fix of 2026-10-24, 'Microsoft First-Party Agent
# Interactions' as column 122) stay out of the CUSTOMER-FACING workbook.
# OutputWriter appends 'Power Apps Launches' ... 'Microsoft First-Party Agent Interactions' after column 108, and the INTERNAL workbook
# (modules/ExcelWriter.psm1) keeps them on 'User Report' and on every category tab it writes. The workbook this script produces
# leaves them out on every sheet (owner decision 2026-10-19, plan revision 8c), the way it leaves out 'Savings Breakdown', until a
# later PR explains them on a card. The fixture is the real pipeline up to this script: Build-UserRow rows -> Export-LicenseOptimizationXlsx
# -> M365-SummaryXLS.ps1, so the column order, the one table per sheet, the conditional formats and the category tabs are the ones a run
# produces. Three kinds of sheet carry the columns and each needs its own proof: 'User Report'; a category tab this script KEEPS as it is
# ('Dormant': the recomputed membership equals the old row count); and a tab it REBUILDS ('Compliance Gap': a tag-based member joins it).
# 'Guest Account Review' is a category tab ExcelWriter writes and this script does not manage at all.
Describe 'M365-SummaryXLS.ps1 -- the audit-log evidence columns stay out of the customer workbook' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\ExcelWriter.psm1" -Force -DisableNameChecking
        Import-Module ImportExcel -DisableNameChecking -Force

        # Listed here on purpose, not read from the script: the test states what the customer workbook must not show.
        $script:auditColumns = @(
            'Power Apps Launches', 'Power Apps Distinct', 'Power Apps Last Launch', 'Flow Authoring Events', 'Agent Interactions',
            'Agent Authoring Events', 'Copilot Interactions', 'Copilot Prompts', 'Copilot Days Active', 'Copilot Hosts',
            'Copilot Grounded Interactions', 'Copilot Plugins Enabled', 'Copilot Other Interactions', 'Microsoft First-Party Agent Interactions',
            # Not audit-log evidence: the routing marker of audit finding 01 (column 123), hidden on the same rule.
            'Remediation Ineligible Tags'
        )
        # Everything the customer must not see: those fifteen, which stand together, and columns 126 (audit finding 31) to 129 at the end of the row.
        $script:hiddenColumns = $script:auditColumns + 'Copilot Plan Evidence' + 'Azure Virtual Desktop Evidence' + 'Booked Move Plans' + 'Shared Computer Activation Evidence'
        function script:Get-ExpectedCustomerHeader([string]$Header) {
            switch ($Header) {
                'Estimated Annual Savings (EUR)' { 'Potential Annual Savings (€)' }
                'Estimated Compliance Cost (EUR)' { 'Potential Annual Compliance Cost (€)' }
                'Primary finding confidence' { 'Assessment Confidence' }
                'Assessment Summary' { 'Assessment' }
                'Assessment Details' { 'Supporting Findings' }
                default { $Header }
            }
        }
        $script:neighbourColumns = @('Annual License Cost (EUR)', 'Estimated Annual Savings (EUR)', 'Archive Size (MB)', 'Unassessed Licence Cost (EUR)', 'Unassessed Licence Claimed (EUR)')

        function script:New-AuditColumnsContext {
            param([string]$Upn, [string[]]$Skus, [string]$UserType = 'Member')
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Example User'; $ctx.Department = 'IT'; $ctx.UserType = $UserType
            $ctx.IsAccountEnabled = $true; $ctx.IsLicensed = $true
            $ctx.AssignedSkus = ($Skus -join ';'); $ctx.LicenseFriendly = 'Microsoft 365 E3'; $ctx.SkuList = $Skus
            $ctx.MonthlyCost = 36; $ctx.AnnualCost = 432
            $ctx.DesktopApps = @(); $ctx.WebApps = @(); $ctx.MobileApps = @(); $ctx.HasUnknownSku = $false
            $ctx.EmailIntensity = 'Medium'; $ctx.TeamsIntensity = 'Medium'
            # Every audit-log field carries a value, so a column that survives into the customer workbook shows data and not an empty cell.
            $ctx.PpAppLaunches = 41; $ctx.PpAppsDistinct = 3; $ctx.PpAppLastLaunchUtc = '2026-10-10T08:30:15Z'; $ctx.PpFlowAuthoringEvents = 5
            $ctx.PpAgentInteractions = 2; $ctx.PpAgentAuthoringEvents = 1
            $ctx.CopilotInteractions = 47; $ctx.CopilotPrompts = 12; $ctx.CopilotDaysActive = 9; $ctx.CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'
            $ctx.CopilotHosts = 'Teams 30; Word 17'; $ctx.CopilotGroundedInteractions = 8; $ctx.CopilotPluginsEnabled = 2; $ctx.CopilotOtherInteractions = 4
            $ctx.MicrosoftAgentInteractions = 6
            return $ctx
        }
        function script:New-AuditColumnsRec {
            param([string]$Tag, [string]$Category, [decimal]$Savings, [int]$Tier)
            $rec = [Recommendation]::new()
            $rec.Tag = $Tag; $rec.Text = "$Tag - fixture"; $rec.Category = $Category; $rec.Savings = $Savings; $rec.Tier = $Tier; $rec.Priority = 40; $rec.Confidence = 'High'
            return $rec
        }
        function script:Get-SheetHeaders {
            param([string]$Path, [string]$Sheet)
            $package = Open-ExcelPackage -Path $Path
            try {
                $ws = $package.Workbook.Worksheets[$Sheet]
                if ($null -eq $ws -or -not $ws.Dimension) { return $null }
                return , @(1..$ws.Dimension.End.Column | ForEach-Object { $ws.Cells[1, $_].Text })
            }
            finally { Close-ExcelPackage $package -NoSave }
        }

        $inventory = @{ LkpCloudPcType = @{}; LkpCloudPcLastActive = @{}; LkpCloudPcDeviceName = @{}; CloudLicensingData = $null; UserDisabledPlansMap = @{} }
        $dormant = { New-AuditColumnsRec -Tag 'DORMANT' -Category 'Dormant' -Savings 104.40 -Tier 1 }
        $caGap = { New-AuditColumnsRec -Tag 'RISK_CA_COMPLIANCE' -Category 'Compliance Gap' -Savings 0 -Tier 3 }
        $rows = @(
            (Build-UserRow -Context (New-AuditColumnsContext 'holder@example.test' @('SPE_E3', 'Microsoft_365_Copilot')) -Recommendations @(& $dormant) -PrimaryCategory 'Dormant' -SkuInventoryData $inventory)
            (Build-UserRow -Context (New-AuditColumnsContext 'plain@example.test' @('SPE_E3')) -Recommendations @(& $dormant) -PrimaryCategory 'Dormant' -SkuInventoryData $inventory)
            # Dormant first, and carrying a CA-family tag: it joins the Compliance Gap tab by tag, which is what makes that tab differ and be rebuilt.
            (Build-UserRow -Context (New-AuditColumnsContext 'dormca@example.test' @('SPE_E3')) -Recommendations @((& $dormant), (& $caGap)) -PrimaryCategory 'Dormant' -SkuInventoryData $inventory)
            (Build-UserRow -Context (New-AuditColumnsContext 'ca@example.test' @('SPE_E3')) -Recommendations @(& $caGap) -PrimaryCategory 'Compliance Gap' -SkuInventoryData $inventory)
            (Build-UserRow -Context (New-AuditColumnsContext 'guest@example.test' @('SPE_E3') -UserType 'Guest') -Recommendations @((New-AuditColumnsRec -Tag 'GUEST_REVIEW' -Category 'Guest Account Review' -Savings 432 -Tier 1)) -PrimaryCategory 'Guest Account Review' -SkuInventoryData $inventory)
            (Build-UserRow -Context (New-AuditColumnsContext 'clean@example.test' @('SPE_E3')) -Recommendations @() -PrimaryCategory '' -SkuInventoryData $inventory)
        )
        $summary = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = ''; 'Annual Amount (EUR)' = 2592; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Estimated Optimization Potential'; Users = ''; 'Annual Amount (EUR)' = 1210.8; 'Pct of Spend' = '' }
        )
        $script:folder = Join-Path $TestDrive 'sxls-audit-columns'
        New-Item -ItemType Directory -Path $script:folder -Force | Out-Null
        $script:internalFile = Export-LicenseOptimizationXlsx -UserRows $rows -SummaryRows $summary -OutputFolder $script:folder -Timestamp '20990101_000000' 6>$null
        $script:sxLog = (& $script:scriptPath -OutputFolder $script:folder *>&1 | Out-String)
        $script:customerFile = (Get-ChildItem $script:folder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Produces the customer-facing copy, and the fixture really exercises a KEPT tab and a REBUILT tab' {
        $script:internalFile | Should -Not -BeNullOrEmpty
        $script:customerFile | Should -Not -BeNullOrEmpty
        $script:sxLog | Should -Match "Tab 'Dormant': 3 rows\W+already matches" -Because 'the Dormant tab is the one this script keeps as ExcelWriter wrote it'
        $script:sxLog | Should -Match "Tab 'Compliance Gap': rebuilt 1\W+2 rows" -Because 'the Compliance Gap tab is the one this script deletes and re-exports'
    }

    It 'CONTROL: the internal workbook still carries all fourteen, together and in the CSV order, on every sheet that lists users' {
        $script:auditColumns.Count | Should -Be 15 -Because 'non-vacuity: the thirteen of audit-log PR 1, the first-party agent column and the routing marker'
        foreach ($sheet in @('User Report', 'Dormant', 'Compliance Gap', 'Guest Account Review')) {
            $headers = Get-SheetHeaders -Path $script:internalFile -Sheet $sheet
            $headers | Should -Not -BeNullOrEmpty -Because "non-vacuity: the internal workbook has a '$sheet' sheet"
            $first = [array]::IndexOf($headers, $script:auditColumns[0])
            $first | Should -BeGreaterThan 0 -Because "'$sheet' of the internal workbook must keep $($script:auditColumns[0])"
            @($headers[$first..($first + 14)]) | Should -Be $script:auditColumns -Because "'$sheet' of the internal workbook keeps the fourteen together, in the CSV order"
        }
    }

    It 'User Report has none of the fourteen and keeps every other column in its order' {
        $internal = Get-SheetHeaders -Path $script:internalFile -Sheet 'User Report'
        $customer = Get-SheetHeaders -Path $script:customerFile -Sheet 'User Report'
        @($customer | Where-Object { $script:hiddenColumns -contains $_ }) | Should -BeNullOrEmpty
        $internal[-4] | Should -BeExactly 'Copilot Plan Evidence' -Because 'non-vacuity: the internal workbook carries it'
        $customer.Count | Should -Be ($internal.Count - 19)
        $customer | Should -Be @($internal | Where-Object { $script:hiddenColumns -notcontains $_ } | ForEach-Object { Get-ExpectedCustomerHeader $_ })
    }

    It 'A category tab this script keeps (Dormant) has none of the fourteen and keeps every other column in its order' {
        $internal = Get-SheetHeaders -Path $script:internalFile -Sheet 'Dormant'
        $customer = Get-SheetHeaders -Path $script:customerFile -Sheet 'Dormant'
        $customer | Should -Not -BeNullOrEmpty
        @($customer | Where-Object { $script:hiddenColumns -contains $_ }) | Should -BeNullOrEmpty
        $customer | Should -Be @($internal | Where-Object { $script:hiddenColumns -notcontains $_ } | ForEach-Object { Get-ExpectedCustomerHeader $_ })
    }

    It 'A category tab this script rebuilds (Compliance Gap) has none of the fourteen and keeps every other column in its order' {
        $internal = Get-SheetHeaders -Path $script:internalFile -Sheet 'Compliance Gap'
        $customer = Get-SheetHeaders -Path $script:customerFile -Sheet 'Compliance Gap'
        $customer | Should -Not -BeNullOrEmpty
        @($customer | Where-Object { $script:hiddenColumns -contains $_ }) | Should -BeNullOrEmpty
        $customer | Should -Be @($internal | Where-Object { $script:hiddenColumns -notcontains $_ } | ForEach-Object { Get-ExpectedCustomerHeader $_ })
    }

    It 'A category tab this script does not manage (Guest Account Review) has none of the fourteen either' {
        $internal = Get-SheetHeaders -Path $script:internalFile -Sheet 'Guest Account Review'
        $customer = Get-SheetHeaders -Path $script:customerFile -Sheet 'Guest Account Review'
        $customer | Should -Not -BeNullOrEmpty
        @($customer | Where-Object { $script:hiddenColumns -contains $_ }) | Should -BeNullOrEmpty
        $customer | Should -Be @($internal | Where-Object { $script:hiddenColumns -notcontains $_ } | ForEach-Object { Get-ExpectedCustomerHeader $_ })
    }

    It 'Leaves the rows and the neighbouring columns intact on User Report and on the kept tab' {
        foreach ($sheet in @('User Report', 'Dormant')) {
            $internalRows = @(Import-Excel -Path $script:internalFile -WorksheetName $sheet)
            $customerRows = @(Import-Excel -Path $script:customerFile -WorksheetName $sheet)
            $customerRows.Count | Should -Be $internalRows.Count -Because "'$sheet' keeps every row"
            $differences = [System.Collections.Generic.List[string]]::new()
            foreach ($row in $customerRows) {
                $same = @($internalRows | Where-Object { $_.'User Principal Name' -eq $row.'User Principal Name' })
                $same.Count | Should -Be 1
                foreach ($column in $script:neighbourColumns) {
                    $customerColumn = Get-ExpectedCustomerHeader $column
                    if ("$($row.$customerColumn)" -ne "$($same[0].$column)") { $differences.Add("$sheet / $($row.'User Principal Name') / $column") }
                }
            }
            @($differences) | Should -BeNullOrEmpty -Because 'the columns next to the removed block hold the values they held'
        }
    }

    It 'Every table still matches its sheet: declared column count, column names and range all agree with the header row' {
        $package = Open-ExcelPackage -Path $script:customerFile
        try {
            $checked = 0
            foreach ($ws in $package.Workbook.Worksheets) {
                foreach ($table in $ws.Tables) {
                    $headers = @(1..$ws.Dimension.End.Column | ForEach-Object { $ws.Cells[1, $_].Text })
                    $namespaces = [System.Xml.XmlNamespaceManager]::new($table.TableXml.NameTable)
                    $namespaces.AddNamespace('d', 'http://schemas.openxmlformats.org/spreadsheetml/2006/main')
                    $columns = $table.TableXml.SelectSingleNode('/d:table/d:tableColumns', $namespaces)
                    $names = @($columns.SelectNodes('d:tableColumn', $namespaces) | ForEach-Object { $_.GetAttribute('name') })
                    [int]$columns.GetAttribute('count') | Should -Be $names.Count -Because "the declared column count of table $($table.Name) on '$($ws.Name)' must be the number of columns it lists"
                    ($table.Address.End.Column - $table.Address.Start.Column + 1) | Should -Be $names.Count -Because "the range of table $($table.Name) on '$($ws.Name)'"
                    $names | Should -Be $headers -Because "the column names of table $($table.Name) on '$($ws.Name)' must be its header cells, in order"
                    $checked++
                }
            }
            $checked | Should -BeGreaterThan 3 -Because 'non-vacuity: User Report, the category tabs and the summary tabs all carry a table'
        }
        finally { Close-ExcelPackage $package -NoSave }
    }
}

# One list of hidden columns: a column in the MIDDLE of a table. A legacy workbook still carries 'Savings Breakdown' (column 98 of a pre-fix
# workbook), and this script already leaves it out of a rebuilt category tab; the same list now takes it, and the audit-log columns, off
# 'User Report' too. Here both sit between retained columns of a real table, so the columns after them must move left, the table must shrink
# with them and every value must stay in its own column.
Describe 'M365-SummaryXLS.ps1 -- one list of hidden columns also works in the middle of a table' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        $script:midFolder = Join-Path $TestDrive 'sxls-hidden-middle'
        New-Item -ItemType Directory -Path $script:midFolder -Force | Out-Null
        $midSource = Join-Path $script:midFolder 'M365_LicenseOptimization_20990101_000000.xlsx'
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'mid1@c.com'; 'Savings Breakdown' = 'DORMANT=104.40;INACTIVE_ADDON=27.72'; 'Display Name' = 'Dormant One'
                'Power Apps Launches' = 41; 'Assessment Category' = 'Dormant'; 'Copilot Hosts' = 'Teams 30'; 'All Tags' = 'DORMANT'
                'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = 200; 'Estimated Annual Savings (EUR)' = 104.40
            }
            [PSCustomObject]@{
                'User Principal Name' = 'mid2@c.com'; 'Savings Breakdown' = ''; 'Display Name' = 'Clean Two'
                'Power Apps Launches' = ''; 'Assessment Category' = 'No Findings'; 'Copilot Hosts' = ''; 'All Tags' = ''
                'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = 400; 'Estimated Annual Savings (EUR)' = 0
            }
        ) | Export-Excel -Path $midSource -WorksheetName 'User Report' -TableName 'UserReport' -TableStyle Medium6 -FreezeTopRow -AutoFilter
        # A seeded tab with a different row count, so that the Dormant tab is rebuilt from the (still unstripped) User Report in Pass 2.
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'stale1@c.com'; 'Savings Breakdown' = 'x'; 'Power Apps Launches' = 1 }
            [PSCustomObject]@{ 'User Principal Name' = 'stale2@c.com'; 'Savings Breakdown' = 'x'; 'Power Apps Launches' = 1 }
        ) | Export-Excel -Path $midSource -WorksheetName 'Dormant' -TableName 'Dormant' -TableStyle Medium6
        # A plain sheet with no table at all, which the script neither keeps in its category map nor rebuilds: the removal must not depend on a table.
        @(
            [PSCustomObject]@{ 'User Principal Name' = 'plain1@c.com'; 'Power Apps Launches' = 7; 'Display Name' = 'Plain One' }
        ) | Export-Excel -Path $midSource -WorksheetName 'Guest Account Review'
        & $script:scriptPath -OutputFolder $script:midFolder *> $null
        $script:midOut = (Get-ChildItem $script:midFolder -Filter 'M365_LicenseAssessment_*.xlsx' | Select-Object -First 1).FullName
    }

    It 'Takes both the legacy and the audit-log column off User Report, keeps the others in order, and each value in its own column' {
        $script:midOut | Should -Not -BeNullOrEmpty
        $rows = @(Import-Excel -Path $script:midOut -WorksheetName 'User Report')
        $rows.Count | Should -Be 2
        $rows[0].PSObject.Properties.Name | Should -Be @('User Principal Name', 'Display Name', 'Assessment Category', 'All Tags', 'Assigned Licenses', 'Annual License Cost (EUR)', 'Potential Annual Savings (€)')
        $rows[0].'Display Name' | Should -Be 'Dormant One'
        $rows[0].'Assessment Category' | Should -Be 'Dormant'
        [double]$rows[0].'Annual License Cost (EUR)' | Should -Be 200
        [double]$rows[0].'Potential Annual Savings (€)' | Should -Be 104.40
        $rows[1].'Assessment Category' | Should -Be 'No Findings'
        [double]$rows[1].'Annual License Cost (EUR)' | Should -Be 400
    }

    It 'Shrinks the table of User Report with its columns, so the declared count, the range and the names agree' {
        $package = Open-ExcelPackage -Path $script:midOut
        try {
            $ws = $package.Workbook.Worksheets['User Report']
            $ws.Tables.Count | Should -Be 1
            $table = $ws.Tables[0]
            $headers = @(1..$ws.Dimension.End.Column | ForEach-Object { $ws.Cells[1, $_].Text })
            $namespaces = [System.Xml.XmlNamespaceManager]::new($table.TableXml.NameTable)
            $namespaces.AddNamespace('d', 'http://schemas.openxmlformats.org/spreadsheetml/2006/main')
            $columns = $table.TableXml.SelectSingleNode('/d:table/d:tableColumns', $namespaces)
            $names = @($columns.SelectNodes('d:tableColumn', $namespaces) | ForEach-Object { $_.GetAttribute('name') })
            $headers.Count | Should -Be 7
            [int]$columns.GetAttribute('count') | Should -Be 7
            $names | Should -Be $headers
            ($table.Address.End.Column - $table.Address.Start.Column + 1) | Should -Be 7
        }
        finally { Close-ExcelPackage $package -NoSave }
    }

    It 'Leaves both off the rebuilt Dormant tab as well' {
        $tab = @(Import-Excel -Path $script:midOut -WorksheetName 'Dormant')
        $tab | Should -Not -BeNullOrEmpty
        $tab[0].PSObject.Properties.Name | Should -Not -Contain 'Savings Breakdown'
        $tab[0].PSObject.Properties.Name | Should -Not -Contain 'Power Apps Launches'
        $tab[0].PSObject.Properties.Name | Should -Not -Contain 'Copilot Hosts'
        @($tab | Where-Object { $_.'User Principal Name' -eq 'mid1@c.com' }).Count | Should -Be 1
    }

    It 'Also takes the column off a sheet that has no table at all' {
        $rows = @(Import-Excel -Path $script:midOut -WorksheetName 'Guest Account Review')
        $rows.Count | Should -Be 1
        $rows[0].PSObject.Properties.Name | Should -Be @('User Principal Name', 'Display Name')
        $rows[0].'Display Name' | Should -Be 'Plain One'
    }
}

# A failed run leaves NO customer workbook under the finished name (audit-log collector PR 1, Task 10 review). The script used to copy the
# source workbook straight to its finished name, M365_LicenseAssessment_<ts>.xlsx, and to edit that copy in three passes, so a pass that threw
# left a half-finished workbook under the name a customer file carries: after Pass 3 failed the copy still held the thirteen audit-log columns,
# and the warning did not say the file remained. The copy is now worked on under another name and takes the finished name only through the
# rename that follows the last pass, so the finished name either does not exist or is a complete workbook.
#
# The failures are injected at the ImportExcel cmdlets the script itself calls (a mock in this scope is seen by the script, which runs in a
# child scope; a call a cmdlet makes inside the ImportExcel module is not intercepted): the save that ends Pass 1 (the first
# Close-ExcelPackage), the rebuild of a category tab in Pass 2 (Export-Excel), the save that ends Pass 3 (the second Close-ExcelPackage), the
# rename itself (Move-Item) and the copy of the source workbook, cut short after it wrote part of the file (Copy-Item). Every mock records
# the folder's file names at the moment it throws, so the test sees the run MID-WAY and not only after the cleanup.
#
# A mock that passes a call on must call the REAL cmdlet, and a module-qualified name in the mock body (ImportExcel\Close-ExcelPackage) does
# not: on Pester 5.7.1 it resolves back to the mock, so ONE call ran the mock body three times and the throw meant for the second save fired
# inside the first one (the Pass 3 case was Pass 1 again, and a copy that was renamed before Pass 3 went unnoticed). The real cmdlet is
# therefore captured once, before the mock exists, and called through that object: & $sxState.RealClose @PesterBoundParameters.
#
# Each case also PROVES where it failed, so that none can fall back to an earlier pass and still pass: the line of the script that was running
# when the error was thrown (the first frame of the error's script stack trace that belongs to the script) must be the call the case names,
# and the progress lines the script had printed by then must be those of the passes before it and none of the passes after it. The CONTROL
# below shows that a run without a failure prints every one of those lines, so a pattern that never matches cannot make a case vacuous.
#
# Mock state: a mock body runs while the script under test is on the call stack, so `$script:` in it means THAT script's scope and finds
# nothing of this file's (measured on Pester 5.7.1, pwsh 7.6.4: "The variable '$script:...' cannot be retrieved because it has not been
# set"). The state is one hashtable, `$sxState`, set in the It and read by the mock through the dynamic scope chain, which does work.
Describe 'M365-SummaryXLS.ps1 -- a pass that fails leaves no customer workbook under the finished name' -Skip:(-not $script:hasImportExcel) {
    BeforeAll {
        # A source workbook with two of the audit-log columns (Power Apps Launches, Copilot Hosts) and the older Savings Breakdown column in it, and a stale Dormant tab so that Pass 2 rebuilds it.
        function script:New-FailRunFixture {
            param([string]$Folder)
            New-Item -ItemType Directory -Path $Folder -Force | Out-Null
            $source = Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.xlsx'
            @(
                [PSCustomObject]@{
                    'User Principal Name' = 'fail1@c.com'; 'Savings Breakdown' = 'DORMANT=104.40'; 'Display Name' = 'Dormant One'
                    'Power Apps Launches' = 41; 'Assessment Category' = 'Dormant'; 'Copilot Hosts' = 'Teams 30'; 'All Tags' = 'DORMANT'
                    'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = 200
                }
                [PSCustomObject]@{
                    'User Principal Name' = 'fail2@c.com'; 'Savings Breakdown' = ''; 'Display Name' = 'Clean Two'
                    'Power Apps Launches' = ''; 'Assessment Category' = 'No Findings'; 'Copilot Hosts' = ''; 'All Tags' = ''
                    'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = 400
                }
            ) | Export-Excel -Path $source -WorksheetName 'User Report' -TableName 'UserReport' -TableStyle Medium6 -FreezeTopRow -AutoFilter
            @(
                [PSCustomObject]@{ 'User Principal Name' = 'stale1@c.com'; 'Power Apps Launches' = 1 }
                [PSCustomObject]@{ 'User Principal Name' = 'stale2@c.com'; 'Power Apps Launches' = 1 }
            ) | Export-Excel -Path $source -WorksheetName 'Dormant' -TableName 'Dormant' -TableStyle Medium6
            return $source
        }
        # The file names in the folder right now, sorted, one per output item. Called by the injected mocks (a function of this file's scope).
        function script:Get-FolderFileNames {
            param([string]$Folder)
            Get-ChildItem -LiteralPath $Folder -File | ForEach-Object { $_.Name } | Sort-Object
        }
        # The text of the line of the script under test that was running when an error was thrown: the first frame of the error's script stack
        # trace that belongs to the script (the frames above it are the mock and Pester). '' when the trace holds no frame of the script.
        function script:Get-ThrowSiteText {
            param($ErrorRecord, [string]$ScriptPath)
            $leaf = [regex]::Escape([System.IO.Path]::GetFileName($ScriptPath))
            foreach ($frame in @("$($ErrorRecord.ScriptStackTrace)" -split '\r?\n')) {
                $found = [regex]::Match($frame, $leaf + ': line (\d+)\s*$')
                if ($found.Success) { return ((Get-Content -LiteralPath $ScriptPath)[[int]$found.Groups[1].Value - 1]).Trim() }
            }
            return ''
        }
        # Runs the script on a folder with every stream merged into one list, as it goes, so that what the script printed BEFORE an error is kept.
        # Returns the error that ended the run ($null when none), the information lines and the warnings.
        function script:Invoke-SummaryXlsScript {
            param([string]$ScriptPath, [string]$Folder)
            $out = [System.Collections.Generic.List[object]]::new()
            $thrown = $null
            try { & $ScriptPath -OutputFolder $Folder *>&1 | ForEach-Object { $out.Add($_) } }
            catch { $thrown = $_ }
            @{
                Thrown   = $thrown
                Progress = @($out | Where-Object { $_ -is [System.Management.Automation.InformationRecord] } | ForEach-Object { "$_" })
                Warnings = @($out | Where-Object { $_ -is [System.Management.Automation.WarningRecord] } | ForEach-Object { "$($_.Message)" })
            }
        }
        # The progress lines of the passes, by name. The CONTROL below proves that a run without a failure prints each of them.
        $script:sxProgressPattern = @{
            copy    = '^\[INFO\] Working copy: partial-M365_LicenseAssessment_'
            rebuilt = 'rebuilt .* rows \(Export-Excel\)'
            removed = 'removed \d+ column\(s\) the customer workbook does not show'
            done    = '\[DONE\] Customer-facing XLSX created'
        }
    }

    It 'leaves only the source workbook when <Pass> fails, fails where it says, never has the finished name while a pass is running, and says that no workbook was written' -ForEach @(
        @{ Pass = 'Pass 1 (the save that ends it)'; Key = 'pass1'; Break = 'close'; On = 1
            Site = '^Close-ExcelPackage \$pkg$'; Reached = @('copy'); NotReached = @('rebuilt', 'removed', 'done') }
        @{ Pass = 'Pass 2 (a category-tab rebuild)'; Key = 'pass2'; Break = 'export'; On = 1
            Site = 'Export-Excel -Path \$workXlsx -WorksheetName \$tabName'; Reached = @('copy'); NotReached = @('rebuilt', 'removed', 'done') }
        @{ Pass = 'Pass 3 (the save that ends the hidden-column removal)'; Key = 'pass3'; Break = 'close'; On = 2
            Site = '^Close-ExcelPackage \$hidePkg$'; Reached = @('copy', 'rebuilt', 'removed'); NotReached = @('done') }
        @{ Pass = 'the rename that follows the last pass'; Key = 'rename'; Break = 'move'; On = 1
            Site = '^Move-Item -LiteralPath \$workXlsx -Destination \$customerXlsx -Force$'; Reached = @('copy', 'rebuilt', 'removed'); NotReached = @('done') }
        @{ Pass = 'the copy of the source workbook, cut short'; Key = 'copy'; Break = 'copy'; On = 1
            Site = '^Copy-Item -LiteralPath \$SourceXlsx -Destination \$workXlsx -Force$'; Reached = @(); NotReached = @('copy', 'rebuilt', 'removed', 'done') }
    ) {
        $folder = Join-Path $TestDrive ('sxls-fail-' + $Key)
        $source = New-FailRunFixture -Folder $folder
        $sourceName = Split-Path -Leaf $source
        $sourceHash = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash
        # RealClose is the real cmdlet, captured BEFORE the mock exists (see the comment above the Describe).
        $sxState = @{ Folder = $folder; Text = "injected failure in $Key"; On = $On; Calls = 0; Seen = $null; RealClose = (Get-Command -Name Close-ExcelPackage -Module ImportExcel) }
        switch ($Break) {
            'export' { Mock Export-Excel { $sxState.Seen = @(Get-FolderFileNames -Folder $sxState.Folder); throw $sxState.Text } }
            'move' { Mock Move-Item { $sxState.Seen = @(Get-FolderFileNames -Folder $sxState.Folder); throw $sxState.Text } }
            'copy' { Mock Copy-Item { [System.IO.File]::WriteAllBytes([string]$PesterBoundParameters.Destination, [byte[]]@(80, 75, 3, 4)); $sxState.Seen = @(Get-FolderFileNames -Folder $sxState.Folder); throw $sxState.Text } }
            'close' {
                Mock Close-ExcelPackage {
                    $sxState.Calls++
                    if ($sxState.Calls -eq $sxState.On) { $sxState.Seen = @(Get-FolderFileNames -Folder $sxState.Folder); throw $sxState.Text }
                    & $sxState.RealClose @PesterBoundParameters
                }
            }
        }

        $ran = Invoke-SummaryXlsScript -ScriptPath $script:scriptPath -Folder $folder
        $thrown = $ran.Thrown

        $thrown | Should -Not -BeNullOrEmpty -Because 'the failure still reaches the orchestrator, whose own catch logs it'
        "$($thrown.Exception.Message)" | Should -BeLike "*$($sxState.Text)*"
        $sxState.Seen | Should -Not -BeNullOrEmpty -Because 'the injected failure ran, so the pass was reached'
        if ($Break -eq 'close') { $sxState.Calls | Should -Be $On -Because 'the throw fired on the save this case names and not on an earlier one' }
        (Get-ThrowSiteText -ErrorRecord $thrown -ScriptPath $script:scriptPath) | Should -Match $Site -Because 'the failure was thrown at the call this case names'
        foreach ($name in $Reached) { @($ran.Progress | Where-Object { $_ -match $script:sxProgressPattern[$name] }).Count | Should -BeGreaterThan 0 -Because "the script had printed its '$name' line when the failure fired" }
        foreach ($name in $NotReached) { @($ran.Progress | Where-Object { $_ -match $script:sxProgressPattern[$name] }).Count | Should -Be 0 -Because "the script had not printed its '$name' line when the failure fired" }
        @($sxState.Seen | Where-Object { $_ -like 'M365_LicenseAssessment_*' }).Count | Should -Be 0 -Because 'the finished name does not exist while a pass is still running'
        @($sxState.Seen | Where-Object { $_ -ne $sourceName }).Count | Should -Be 1 -Because 'the copy being edited sits under another name, so there is something to edit'
        @(Get-FolderFileNames -Folder $folder) | Should -Be @($sourceName) -Because 'a failed run leaves no customer workbook and no working copy behind'
        (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash | Should -Be $sourceHash -Because 'the source workbook is never touched'
        @($ran.Warnings | Where-Object { $_ -like '*No customer workbook was written by this run*' }).Count | Should -Be 1 -Because 'the warning says that nothing was written'
        @($ran.Warnings | Where-Object { $_ -like '*because a step of this post-processor failed*' }).Count | Should -Be 1 -Because 'the warning names a step, not only a pass: the copy and the rename can fail too'
    }

    It 'says so when the working copy cannot be removed, keeps the error that ended the run, and still leaves nothing under the finished name' {
        $folder = Join-Path $TestDrive 'sxls-fail-locked'
        $source = New-FailRunFixture -Folder $folder
        $sourceName = Split-Path -Leaf $source
        $sxState = @{ Text = 'injected failure in pass 2' }
        Mock Export-Excel { throw $sxState.Text }
        Mock Remove-Item { throw 'the file is locked' }
        $ran = Invoke-SummaryXlsScript -ScriptPath $script:scriptPath -Folder $folder
        "$($ran.Thrown.Exception.Message)" | Should -BeLike '*injected failure in pass 2*' -Because 'a failed clean-up must not replace the error that ended the run'
        $names = @(Get-FolderFileNames -Folder $folder)
        @($names | Where-Object { $_ -like 'M365_LicenseAssessment_*' }).Count | Should -Be 0 -Because 'whatever happens to the working copy, the finished name does not exist'
        @($names | Where-Object { $_ -ne $sourceName }).Count | Should -Be 1 -Because 'the working copy that could not be removed is still there, under its own name'
        @($ran.Warnings | Where-Object { $_ -like '*No customer workbook was written by this run*' }).Count | Should -Be 1
        @($ran.Warnings | Where-Object { $_ -like '*could not be removed*' }).Count | Should -Be 1 -Because 'the leftover is named, so that it is deleted by hand'
    }

    It 'CONTROL: the same fixture without a failure ends with the finished workbook, complete, prints every progress line the cases above look for, and leaves nothing else beside the source' {
        $folder = Join-Path $TestDrive 'sxls-fail-control'
        $source = New-FailRunFixture -Folder $folder
        $sourceName = Split-Path -Leaf $source
        $ran = Invoke-SummaryXlsScript -ScriptPath $script:scriptPath -Folder $folder
        $ran.Thrown | Should -BeNullOrEmpty
        foreach ($name in 'copy', 'rebuilt', 'removed', 'done') { @($ran.Progress | Where-Object { $_ -match $script:sxProgressPattern[$name] }).Count | Should -BeGreaterThan 0 -Because "non-vacuity: a healthy run prints the '$name' line the cases above rely on" }
        @($ran.Warnings | Where-Object { $_ -like '*No customer workbook*' }).Count | Should -Be 0 -Because 'a healthy run does not warn that nothing was written'
        $names = @(Get-FolderFileNames -Folder $folder)
        $finished = @($names | Where-Object { $_ -like 'M365_LicenseAssessment_*.xlsx' })
        $finished.Count | Should -Be 1
        $names.Count | Should -Be 2 -Because 'the source and the finished workbook, no working copy'
        $names | Should -Contain $sourceName
        $columns = @(Import-Excel -Path (Join-Path $folder $finished[0]) -WorksheetName 'User Report')[0].PSObject.Properties.Name
        $columns | Should -Not -Contain 'Power Apps Launches' -Because 'non-vacuity: every pass ran to its end'
        $columns | Should -Not -Contain 'Savings Breakdown'
        $columns | Should -Contain 'Display Name'
    }
}

# Register item 59, owner decisions 85 and 91 (2027-01-02): the notes under the savings view of the customer workbook say that the findings
# of one account can overlap. A source invariant, read off the AST: the note list of Set-LoaSavingsView is a literal array.
Describe 'M365-SummaryXLS.ps1 -- the overlap sentence under an account''s findings (source invariant)' {
    BeforeAll {
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1", [ref]$null, [ref]$errors)
        $script:ovXlsErrors = @($errors)
        $fn = $ast.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Set-LoaSavingsView' }, $true)
        $script:ovXlsNotes = @()
        if ($fn) {
            $loop = $fn.FindAll({ param($n) $n -is [System.Management.Automation.Language.ForEachStatementAst] -and $n.Variable.VariablePath.UserPath -eq 'note' }, $true) | Select-Object -First 1
            if ($loop) {
                $script:ovXlsNotes = @($loop.Condition.FindAll({ param($n) $n -is [System.Management.Automation.Language.StringConstantExpressionAst] }, $true) | ForEach-Object { $_.Value })
            }
        }
    }

    It 'the script parses and the note list was found' {
        $script:ovXlsErrors.Count | Should -Be 0
        $script:ovXlsNotes.Count | Should -BeGreaterThan 2
    }

    It 'the note list holds the sentence once, after the three older notes' {
        $sentence = 'Savings of the findings on one account can overlap. The account total counts each license once.'
        @($script:ovXlsNotes | Where-Object { $_ -ceq $sentence }).Count | Should -Be 1
        $script:ovXlsNotes[0] | Should -BeExactly 'Accounts can appear in several categories. Each saving counts once.'
        $script:ovXlsNotes[-1] | Should -BeExactly $sentence
        $script:ovXlsNotes.Count | Should -Be 4
    }
}
