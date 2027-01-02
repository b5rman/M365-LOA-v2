# RemediationPlanHtml.Tests.ps1 -- smoke tests for the M365-RemediationPlan.ps1 renderer.
# Fixture-driven: tiny CSVs in TestDrive (must NOT depend on the gitignored output/ folder).

# node is an OPTIONAL dependency, needed only for the emitted-JavaScript syntax guard
# (task B6) near the bottom of this file -- evaluated at Pester DISCOVERY time (file
# scope, not inside BeforeAll) so the -Skip parameter on that Describe block can
# actually see it. Mirrors SummaryXLS.Tests.ps1's ImportExcel self-skip idiom.
$script:hasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1"

    function script:New-FixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $userCsv = Join-Path $Folder "M365_LicenseOptimization_$Ts.csv"
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'a@contoso.com'; 'Display Name' = 'Alice <Sales>'; 'Department' = 'Sales'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'
                'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'
                'Annual License Cost (EUR)' = '500'
                'Assessment' = 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed.'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'b@contoso.com'; 'Display Name' = 'Bob'; 'Department' = 'IT'
                'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Estimated Annual Savings (EUR)' = '300'
                'Estimated Compliance Cost (EUR)' = '74'
                'Assigned Licenses' = 'Office 365 E1'
                'Annual License Cost (EUR)' = '300'
                'Assessment' = 'No interactive sign-in for 95 days. Review whether the license is still needed.'
            }
        ) | Export-Csv -Path $userCsv -NoTypeInformation -Encoding UTF8
        $skuCsv = Join-Path $Folder "M365_SkuInventory_$Ts.csv"
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path $skuCsv -NoTypeInformation -Encoding UTF8
        return $Folder
    }

    function script:Invoke-Renderer {
        param([string]$Folder, [string]$TenantName = 'Contoso & Co')
        & $script:scriptPath -OutputFolder $Folder -TenantName $TenantName *> $null
        # Excludes the -DemoOutput file so a folder containing both never confuses
        # this "just give me the real file" helper.
        $html = Get-ChildItem $Folder -Filter 'M365_RemediationPlan_*.html' |
            Where-Object { $_.Name -notlike '*_DEMO.html' } | Select-Object -First 1
        if (-not $html) { throw 'renderer produced no HTML file' }
        return (Get-Content $html.FullName -Raw)
    }

    # -- DR-012 (Task 20) fixtures/helpers --------------------------------------------
    function script:Invoke-RendererDemo {
        param([string]$Folder, [string]$TenantName = 'Contoso & Co', [string]$Ts = '20990101_000000')
        & $script:scriptPath -OutputFolder $Folder -TenantName $TenantName -DemoOutput *> $null
        $realPath = Join-Path $Folder "M365_RemediationPlan_$Ts.html"
        $demoPath = Join-Path $Folder "M365_RemediationPlan_${Ts}_DEMO.html"
        return @{ Real = (Get-Content $realPath -Raw); Demo = (Get-Content $demoPath -Raw); DemoPath = $demoPath; RealPath = $realPath }
    }

    # Distinctive, obviously-planted strings so a grep-negative assertion cannot
    # accidentally pass against innocuous fixture data reused elsewhere in this file.
    function script:New-DemoPiiFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'zzyzx.quibblewocket@planted-domain-example.test'
                'Display Name' = 'Zzyzx Quibblewocket'; 'Department' = 'Uranium Enrichment Skunkworks'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'; 'Annual License Cost (EUR)' = '500'
                'Assessment' = 'PLANTED-ASSESSMENT-MARKER-7f3a9c: account sign-in is blocked, no litigation hold detected. Review whether the license can be removed.'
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

    # Real-data catch (2026-07-19): a live run's CSV had users with an EMPTY
    # Department (very common on shared/room mailboxes) and, separately, an empty
    # Display Name -- the synthetic fixtures above never populate an empty field,
    # so the 12 pre-existing demo tests never exercised this. AllTags is left
    # DISTINCT per row (never anonymized) so a test can identify "the row with
    # empty Dept" vs "the row with empty Name" after anonymization scrambles
    # Name/UPN/Dept.
    function script:New-DemoEmptyFieldsFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'nodept@contoso.com'; 'Display Name' = 'No Department User'; 'Department' = ''
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'; 'Annual License Cost (EUR)' = '500'
                'Assessment' = 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed.'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'noname@contoso.com'; 'Display Name' = ''; 'Department' = 'Facilities'
                'All Tags' = 'DORMANT'
                'Estimated Annual Savings (EUR)' = '300'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Office 365 E1'; 'Annual License Cost (EUR)' = '300'
                'Assessment' = 'No interactive sign-in for 95 days. Review whether the license is still needed.'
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

    # 41 distinct users under one package -- one more than the 40-name character
    # pool, mirroring the JS-side wrap-suffix regression fixture (PR #76).
    function script:New-DemoWrapFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000', [int]$Count = 41)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $rows = 1..$Count | ForEach-Object {
            [PSCustomObject]@{
                'User Principal Name' = "user$_@contoso.com"; 'Display Name' = "User Number $_"; 'Department' = "Dept$_"
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '10'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'; 'Annual License Cost (EUR)' = '10'
                'Assessment' = "Assessment text for user $_."
            }
        }
        $rows | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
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

    # T2b: the second row is deliberately TARGET-LICENCE-ONLY -- it carries a real base
    # partnumber (so Build-TargetLicenseModel emits a record for it) but no mapped savings
    # tag, no compliance tag and zero money, so the engine puts it in NO package and NO
    # Unplanned entry. Its identity can therefore reach the rendered HTML through exactly
    # one route -- plan.TargetLicense.Users -- which is what makes BOTH halves of the Task 27
    # contract testable by grep (present on the real file, anonymized on the demo file; it
    # was the strip test's fixture before that). The first row is an ordinary packaged
    # user, present only so the plan still renders a populated dashboard (and as the
    # positive control that the fixture really flowed through the pipeline).
    function script:New-TargetLicenseOnlyFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'a@contoso.com'; 'Display Name' = 'Alice'; 'Department' = 'Sales'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'SPE_E3'; 'Annual License Cost (EUR)' = '500'
                'Assessment' = 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed.'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'tlonly.quixotebadger@planted-tl-example.test'
                'Display Name' = 'Tlonly Quixotebadger'; 'Department' = 'Antarctic Mango Cultivation'
                'All Tags' = ''
                'Estimated Annual Savings (EUR)' = '0'; 'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'STANDARDPACK'; 'Annual License Cost (EUR)' = '104.40'
                'Assessment' = 'No findings.'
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

    # -- T3 Task 25: License Right-Sizing AGGREGATE fixtures --------------------------
    # The 'Assigned Licenses' cell MUST carry a raw PARTNUMBER (SPE_E3), never a friendly
    # name: the target-licence model isolates the current base by partnumber
    # (Resolve-SkuCanonical / Get-TlBaseClassification key on SPE_E3 / STANDARDPACK /
    # PlanCapabilityAliases), so a friendly-name cell classifies as NoBase -> the user lands
    # in NotAssessed -> AssessedCount = 0 and the tab has nothing to sell. 'License Friendly
    # Names' keeps the friendly string. Every other fixture in this file predates the
    # target-licence engine and deliberately keeps its friendly-name cells.
    $script:RsFixtureBase = @{
        'Account Enabled' = 'True'; 'Mailbox Type' = 'UserMailbox'
        'Litigation Hold' = 'False'; 'Has Archive Mailbox' = 'False'
        'Archive Status' = ''; 'Auto-Expanding Archive' = 'False'
        'Uses Desktop Apps' = 'False'; 'No Desktop Apps' = 'True'; 'Uses Mobile Only' = 'False'
        'Mailbox Size (MB)' = '1200'
        'Teams: Team Chat' = '0'; 'Teams: Private Chat' = '0'; 'Teams: Calls' = '0'; 'Teams: Meetings' = '0'
        'Exchange: Sent' = '3'; 'Exchange: Received' = '20'; 'Exchange: Read' = '10'
        'CA Policy Scope' = ''; 'DLP User Scope' = ''; 'Missing Data Sources' = ''
        'Estimated Compliance Cost (EUR)' = '0'
        'Assigned Licenses' = 'SPE_E3'; 'License Friendly Names' = 'Microsoft 365 E3'
        'Annual License Cost (EUR)' = '397'
    }
    # Clone-then-overlay: `$base + @{...}` THROWS on any key the overlay repeats
    # ("Item has already been added"), which every row that varies a base column would.
    function script:New-RsRow {
        param([hashtable]$Over)
        $h = $script:RsFixtureBase.Clone()
        foreach ($k in $Over.Keys) { $h[$k] = $Over[$k] }
        [PSCustomObject]$h
    }
    function script:New-RsSkuCsv {
        param([string]$Folder, [string]$Ts)
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_SkuInventory_$Ts.csv") -NoTypeInformation -Encoding UTF8
    }

    # Pure ASSESSED cohort: two web/mobile-only M365 E3 holders, one packaged (E3_TO_E1 ->
    # Committed) and one not (USAGE_OBSERVATION -> Additional), so X - Y = C + A has a
    # non-zero term on BOTH sides instead of reconciling trivially.
    function script:New-RightsizingFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            (New-RsRow @{
                'User Principal Name' = 'shrink@contoso.com'; 'Display Name' = 'Shrinker One'; 'Department' = 'Sales'
                'All Tags' = 'E3_TO_E1'; 'Estimated Annual Savings (EUR)' = '200'
                'Assessment' = 'Web/mobile-only usage on Microsoft 365 E3. Review whether a lower base tier fits.'
            })
            (New-RsRow @{
                'User Principal Name' = 'extra@contoso.com'; 'Display Name' = 'Extra Two'; 'Department' = 'Support'
                'All Tags' = 'USAGE_OBSERVATION'; 'Estimated Annual Savings (EUR)' = '0'
                'Assessment' = 'Web/mobile-only usage on Microsoft 365 E3, not yet packaged.'
            })
        ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
        New-RsSkuCsv -Folder $Folder -Ts $Ts
        return $Folder
    }

    # Same shape PLUS the three cohorts the aggregate reports but the pure-assessed fixture
    # cannot produce, so the prose contracts are exercised against REAL payload values
    # rather than asserted source-invariantly:
    #   * a disabled row      -> ExcludedBuckets   [{ Disabled, 1 }]
    #   * a no-usage-data row -> NotAssessedBuckets[{ 'insufficient data: ActiveUserDetail,M365AppPlatform', 1 }]
    #                            (INTERNAL report names -- the raw token must never render)
    #   * a bottom-rung row   -> CorrectlySizedCount 1, and a mix rung whose target cost IS
    #                            that user's current cost (delta 0), which is exactly why a
    #                            per-rung euro figure must not be labelled a delta.
    #   * a litigation-hold row -> BlockedCount 1: a lower rung its usage supports, WITHHELD by a
    #                            safety floor. Its mix rung is pixel-identical to the validated one
    #                            above (target == current, MoverCount 0, delta 0), which is the whole
    #                            reason the tab has to name the blocked cohort and qualify the rung.
    # It is also the MULTI-RUNG fixture (3 rungs), so a sum-across-rungs invariant asserted against
    # it cannot pass on a single term.
    function script:New-RightsizingCohortFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            (New-RsRow @{
                'User Principal Name' = 'shrink@contoso.com'; 'Display Name' = 'Shrinker One'; 'Department' = 'Sales'
                'All Tags' = 'E3_TO_E1'; 'Estimated Annual Savings (EUR)' = '200'
                'Assessment' = 'Web/mobile-only usage on Microsoft 365 E3.'
            })
            (New-RsRow @{
                'User Principal Name' = 'off@contoso.com'; 'Display Name' = 'Off Boarded'; 'Department' = 'Sales'
                'Account Enabled' = 'False'
                'All Tags' = 'DISABLED_ACCOUNT'; 'Estimated Annual Savings (EUR)' = '397'
                'Assessment' = 'Account sign-in is blocked.'
            })
            (New-RsRow @{
                'User Principal Name' = 'nodata@contoso.com'; 'Display Name' = 'No Data'; 'Department' = 'Ops'
                'Missing Data Sources' = 'ActiveUserDetail;M365AppPlatform'
                'All Tags' = 'USAGE_OBSERVATION'; 'Estimated Annual Savings (EUR)' = '0'
                'Assessment' = 'Usage reports did not cover this account.'
            })
            (New-RsRow @{
                'User Principal Name' = 'held@contoso.com'; 'Display Name' = 'Held Back'; 'Department' = 'Legal'
                'Litigation Hold' = 'True'
                'All Tags' = 'USAGE_OBSERVATION'; 'Estimated Annual Savings (EUR)' = '0'
                'Assessment' = 'A lower rung fits the usage but the hold withholds it.'
            })
            (New-RsRow @{
                'User Principal Name' = 'lowest@contoso.com'; 'Display Name' = 'Lowest Rung'; 'Department' = 'Retail'
                'Assigned Licenses' = 'M365_F1'; 'License Friendly Names' = 'Microsoft 365 F1'
                'Annual License Cost (EUR)' = '32'; 'Mailbox Size (MB)' = '5'
                'All Tags' = 'USAGE_OBSERVATION'; 'Estimated Annual Savings (EUR)' = '0'
                'Assessment' = 'Already on the lowest rung its usage supports.'
            })
        ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
        New-RsSkuCsv -Folder $Folder -Ts $Ts
        return $Folder
    }

    # Planted-PII fixture whose PII row is BOTH ASSESSED AND PACKAGED, plus a second planted row
    # that is deliberately EXCLUDED and carries its OWN distinct sentinels.
    #
    # It exists because New-RemediationPlanScriptHead now blanks Name/UPN/Dept on every NON-Assessed
    # TargetLicense.Users record (nothing renders them). That silently turned the leak sweep vacuous:
    # the old PII fixture's only user is DISABLED_ACCOUNT -> Excluded, so after the trim its cohort
    # record has no identity left to leak, and "the demo file does not contain the planted name"
    # became true of a record that no longer contains anything at all. The assessed row restores a
    # real subject for that sweep -- it carries the full RS usage columns, so its record is a genuine
    # assessed one with multi-clause Evidence and populated Slices -- and being packaged as well
    # makes it the subject of the one-identity-per-person pin too. The excluded row, with its own
    # sentinels, is what proves the trim.
    function script:New-RsPlantedPiiFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            (New-RsRow @{
                'User Principal Name' = 'zzyzx.quibblewocket@planted-domain-example.test'
                'Display Name' = 'Zzyzx Quibblewocket'; 'Department' = 'Uranium Enrichment Skunkworks'
                'All Tags' = 'E3_TO_E1'; 'Estimated Annual Savings (EUR)' = '200'
                'Assessment' = 'PLANTED-ASSESSMENT-MARKER-7f3a9c: web/mobile-only usage on Microsoft 365 E3.'
            })
            # DISABLED (-> Excluded) and deliberately UNPACKAGED -- no mapped tag, no money -- so
            # TargetLicense.Users is the ONLY route by which its identity could reach either file.
            # Tagging it DISABLED_ACCOUNT would put it in a remediation package, where its name
            # belongs on screen and always has, and the trim assertion would fail on a legitimate
            # rendering rather than on a leak.
            (New-RsRow @{
                'User Principal Name' = 'vorpal.snicklefritz@planted-excluded-example.test'
                'Display Name' = 'Vorpal Snicklefritz'; 'Department' = 'Deep Sea Yodelling Faculty'
                'Account Enabled' = 'False'
                'All Tags' = ''; 'Estimated Annual Savings (EUR)' = '0'
                'Assessment' = 'No findings.'
            })
        ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
        New-RsSkuCsv -Folder $Folder -Ts $Ts
        return $Folder
    }
}

Describe 'M365-RemediationPlan.ps1 -- scaffold' {
    It 'Generates M365_RemediationPlan_`<ts>.html with the run timestamp from the user CSV' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run1')
        & $script:scriptPath -OutputFolder $folder -TenantName 'Contoso' *> $null
        Test-Path (Join-Path $folder 'M365_RemediationPlan_20990101_000000.html') | Should -BeTrue
    }

    It 'Injects the plan as a single-line REMPLAN JS const that round-trips through ConvertFrom-Json' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run2')
        $html = Invoke-Renderer -Folder $folder
        $m = [regex]::Match($html, 'const REMPLAN\s*=\s*(\{.*\});')
        $m.Success | Should -BeTrue
        $plan = $m.Groups[1].Value | ConvertFrom-Json
        $plan.Totals.SavingsEUR | Should -BeGreaterThan 0
        @($plan.Phases).Count | Should -Be 3
    }

    It 'HTML-escapes the PS-interpolated tenant display name (S1 contract)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run3')
        $html = Invoke-Renderer -Folder $folder -TenantName '<script>alert(1)</script>'
        $html | Should -Not -BeLike '*<script>alert(1)</script>*'
        $html | Should -BeLike '*&lt;script&gt;alert(1)&lt;/script&gt;*'
    }

    It 'Carries the defense-in-depth CSP meta tag' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run4')
        $html = Invoke-Renderer -Folder $folder
        $html | Should -BeLike '*http-equiv="Content-Security-Policy"*'
        $html | Should -BeLike "*object-src 'none'*"
    }

    It 'Fails with a clear error when no LicenseOptimization CSV exists' {
        $empty = Join-Path $TestDrive 'empty'; New-Item -ItemType Directory $empty -Force | Out-Null
        { & $script:scriptPath -OutputFolder $empty -TenantName 'X' *> $null } | Should -Throw '*LicenseOptimization*'
    }

    It 'classifies renewal dates against the run date while preserving the original deadline' -ForEach @(
        @{ Stamp='20990626_000000'; Label='Request seat reductions before 27 Jun 2099' }
        @{ Stamp='20990627_000000'; Label='Deadline on audit date · 27 Jun 2099' }
        @{ Stamp='20990628_000000'; Label='Recorded deadline passed · 27 Jun 2099' }
    ) {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive "renew-$Stamp") -Ts $Stamp
        $html = Invoke-Renderer -Folder $folder
        $embedded = [regex]::Match($html, 'const REMPLAN = (.+);').Groups[1].Value | ConvertFrom-Json
        $pool = $embedded.Phases.Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool.DeadlineDate | Should -BeExactly '27/06/2099'
        $pool.DeadlineLabel | Should -BeExactly $Label
        $html | Should -Match 'June 2099'
    }

    It 'Header date shows month + year only, no day-of-month (Bruno, 2026-07-16: "15 Jul 2026" -> "July 2026")' {
        # Default fixture run-stamp is 20990101_000000 -- deterministic exact match.
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run5')
        $html = Invoke-Renderer -Folder $folder
        $html | Should -BeLike '*January 2099*'
        ([regex]::Match($html,'(?s)<header>.*?</header>').Value) | Should -Not -Match '\b\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4}\b'
    }
}

Describe 'M365-RemediationPlan.ps1 -- dashboard rendering' {
    BeforeAll {
        $script:folder = New-FixtureRun -Folder (Join-Path $TestDrive 'render')
        $script:html = Invoke-Renderer -Folder $script:folder
    }
    It 'Renders three phase sections with their titles' {
        $script:html | Should -BeLike "*'Phase 1'*"
        $script:html | Should -BeLike "*'Phase 2'*"
        $script:html | Should -BeLike "*'Phase 3'*"
    }
    It 'Renders package cards without any effort hours or payback figures (fixed-price model)' {
        # Real package cards still render -- assert via the pkg-card markup and amount/risk
        $script:html | Should -BeLike '*pkg-card*'
        $script:html | Should -BeLike '*chip-risk*'
        # No rendered time estimates: assert absence of the RENDERED artifacts (the
        # band-badge CSS class, the payback label literal, and the two removed KPI
        # labels). Source-level function-name greps would false-match the explanatory
        # comments that document the removal, so target rendered output instead.
        $script:html | Should -Not -BeLike '*band-badge*'
        $script:html | Should -Not -BeLike '*payback &lt;*'
        $script:html | Should -Not -BeLike '*payback &gt;*'
        $script:html | Should -Not -BeLike '*Estimated effort*'
        $script:html | Should -Not -BeLike '*Combined payback*'
        # The internal rate must still never appear anywhere in the page
        $script:html | Should -Not -BeLike '*HourlyRate*'
    }
    It 'Rounds all euro amounts to whole numbers (no cents precision)' {
        # fmtEur used to render 2-decimal cents (e.g. 49.269,08) everywhere except the
        # two headline KPI tiles, which used a separate rounding fmtEur0 helper --
        # inconsistent with the heatmap's fmtEur and remediation-doc.js's fmtEur, which
        # both round every euro figure on the customer-facing deliverables. Consolidated
        # onto one rounding fmtEur; fmtEur0 must not exist as a separate function.
        $script:html | Should -BeLike '*function fmtEur(n)*'
        $script:html | Should -Not -BeLike '*function fmtEur0*'
        $script:html | Should -Not -BeLike '*minimumFractionDigits: 2*'
        $script:html | Should -BeLike "*Math.round(v)*toLocaleString('en-GB'*"
    }
    It 'Has a compliance lane framed as de-risk (not savings)' {
        $script:html | Should -BeLike '*comp-col*'
        # Lane column header + modal label carry the de-risk framing (the KPI
        # subtitle now reads "annual cost to close gaps").
        $script:html | Should -BeLike '*Estimated coverage cost*'
    }
    It 'Guide modal explains BOTH money figures: savings (single-claimant attribution) and compliance (Bruno 2026-07-20)' {
        # Task B2 (2026-07-25): section retitled "Figures" as part of the one-legend-
        # language rewrite; the single-claimant framing moved to "counts in exactly one".
        # (m-label div matched exactly, not just the bare word -- "figures" already
        # appears in unrelated inline-JS comments elsewhere in the rendered page.)
        $script:html | Should -BeLike '*<div class="m-label">Figures</div>*'
        $script:html | Should -BeLike '*at most one savings package*'
        # Cost and savings remain distinct in both the lane and the guide.
        $script:html | Should -BeLike '*Estimated coverage cost*'
    }
    It 'Good-to-know pricing line no longer names a fixed-price quotation (Bruno 2026-07-20)' {
        $script:html | Should -BeLike '*Remediation effort and pricing are scoped <strong>separately</strong>.*'
        $script:html | Should -Not -BeLike '*separately</strong> as a fixed-price quotation*'
    }
    It 'Ships a "How it works" guide button + orientation modal that auto-opens once' {
        $script:html | Should -BeLike '*id="howitworks-btn"*'
        $script:html | Should -BeLike '*function showHowItWorks*'
        $script:html | Should -BeLike '*How this remediation plan works*'
        $script:html | Should -BeLike '*The three phases*'
        # auto-open once per browser (localStorage flag), like the heatmap welcome
        $script:html | Should -BeLike '*loa_remplan_guide_seen*'
        # Task B2 (2026-07-25): "Tracking your progress" and "Cross-track status" were
        # merged into one "Tracking" legend section (one visual language, one screen);
        # the merged done/open row still names the lane-named column, never the retired
        # "Other track" wording.
        $script:html | Should -BeLike '*<div class="m-label">Tracking</div>*'
        $script:html | Should -Not -BeLike '*The "Other track" column*'
    }
    It 'Guide modal explains risk chips (verified against RemediationActions.json RiskClass semantics)' {
        # RiskClass audit (2026-07-20): 8 of 9 High-risk actions are Compliance-lane
        # gap-closing actions (CA/MDO/PIM/Intune enrollment); the one Savings-lane
        # High action is INACTIVE_HOLD (mailbox hold conversion). Every telephony
        # action (E5_VOICE, AUDIO_CONF_SHELFWARE, TEAMS_PHONE_RIGHTSIZE,
        # CALLING_PLAN_SHELFWARE, PSTN_RIGHTSIZE) is Low -- so "High" must not claim
        # telephony as a consequence; it never is one.
        $script:html | Should -BeLike '*Risk chips*'
        $script:html | Should -BeLike '*Low*'
        $script:html | Should -BeLike '*Medium*'
        $script:html | Should -BeLike '*High*'
        # Task B2 (2026-07-25): tightened to one line per row; "compliance or security
        # gap" reworded to "compliance/security gap" (same claim, terser).
        $script:html | Should -BeLike '*security control, compliance requirement or mailbox hold*'
        $script:html | Should -Not -BeLike '*telephony*'
        # Task-7 review finding: "redundant or zero-activity license" is not the
        # cause of ALL 37 Low actions (APPS_ARBITRAGE is a cost-arbitrage swap on
        # an actively-used license; ROOM_EQUIPMENT / TEAMS_PHONE_RIGHTSIZE are
        # entitlement-mismatch fixes; EXO_RIGHTSIZE / EXO_KIOSK are downgrades).
        # The Low description must claim only the shared consequence, no cause.
        $script:html | Should -Not -BeLike '*Low</strong> -- a redundant or zero-activity license*'
    }
    It 'Guide legend sections render as scannable lists anchored by the REAL chip styles, not paragraph walls (Bruno 2026-07-20)' {
        $script:html | Should -BeLike '*guide-legend*'
        # The risk legend shows the actual card chips it explains
        $script:html | Should -BeLike '*class="chip chip-risk-low">risk: Low</span>*'
        $script:html | Should -BeLike '*class="chip chip-risk-high">risk: High</span>*'
        # The deadline legend shows a sample of the real deadline chip
        $script:html | Should -BeLike '*class="chip chip-deadline">Renewal date*'
    }
    It 'Guide modal explains deadline chips as pool-package-only, sourced from renewal dates' {
        # Build-RemediationPlan (RemediationEngine.psm1): DeadlineDate is populated
        # ONLY on the unassigned-license pool package (earliest Enabled subscription's
        # Next Lifecycle Date); every per-user package hardcodes DeadlineDate = $null.
        # Task B2 (2026-07-25): heading tightened to singular "Deadline chip" (there is
        # only one deadline chip variant, unlike the three risk chips); row wording
        # tightened to "Pool package only" (same fact, terser).
        $script:html | Should -BeLike '*<div class="m-label">Deadline chip</div>*'
        $script:html | Should -BeLike '*unused license package*'
        $script:html | Should -BeLike '*renewal*'
    }
    It 'Guide modal defines "package" where the reader first meets the term (fix wave 1, review finding 1)' {
        # Task B2's rewrite used "package" throughout without ever defining it. The
        # lead paragraph is the reader's first encounter with the word, so the
        # definition belongs there, not as a separate new block.
        $script:html | Should -BeLike '*Every package groups accounts or products for one <strong>advisory</strong>*'
    }
    It 'Guide modal scopes the risk chip to the action class, not the individual user (fix wave 1, review finding 2)' {
        # Without this, a High chip reads as a judgement of a specific person
        # rather than a property of the action class shared by the package.
        $script:html | Should -BeLike '*Reflects the action class, not the individual*'
    }
    It 'Guide modal explains an ABSENT deadline chip, not just a present one (fix wave 1, review finding 3)' {
        # A package with no deadline chip has no recorded renewal date --
        # absence is information, not an oversight in the deliverable.
        $script:html | Should -BeLike '*No chip means no date was recorded*'
    }
    It 'Guide modal keeps the policy-scope-exclusion alternative to licensing a compliance gap (fix wave 1, review finding 4)' {
        # The product's own assessments (e.g. 110-ComplianceGaps) present policy-scope
        # exclusion as a real alternative to buying a license -- the guide must not
        # imply licensing is the only path to closing a compliance gap.
        $script:html | Should -BeLike '*Policy owners can approve a scope exception*'
    }
    It 'Guide modal copy stays within the ~250-word restoration budget (fix wave 1)' {
        # Same extraction method as the Task B2 report's word count: the JS string
        # literal concatenation building `var h`, tags stripped, whitespace-split.
        $match = [regex]::Match(
            $script:html,
            "function showHowItWorks\(\)[\s\S]*?var h = (?<lit>[\s\S]*?);\s*\r?\n\s*document\.getElementById\('modal-content'\)\.innerHTML = h;"
        )
        $match.Success | Should -BeTrue
        $literal = $match.Groups['lit'].Value
        # Concatenated single-quoted JS string literal -> decode to plain text:
        # drop the `+` joiners and surrounding quotes on each line, then strip HTML tags.
        $decoded = ($literal -split "(?:'\s*\+\s*\r?\n?\s*')") -join ''
        $decoded = $decoded.Trim() -replace "^'", '' -replace "'$", ''
        $plain = [regex]::Replace($decoded, '<[^>]+>', ' ')
        $words = $plain -split '\s+' | Where-Object { $_ -ne '' }
        $words.Count | Should -BeLessOrEqual 250
    }
    It 'Renders the unplanned appendix section markup with a customer-facing heading' {
        $script:html | Should -BeLike '*unplanned*'
        $script:html | Should -BeLike '*Additional findings*'
        # old dev-voiced heading ("without a remediation mapping yet") must be gone
        $script:html | Should -Not -BeLike '*without a remediation mapping yet*'
    }
    It 'KPI cards carry title tooltips explaining the Totals computation' {
        $script:html | Should -BeLike '*<div class="kpi good" title="*'
        $script:html | Should -BeLike '*<div class="kpi" title="*review packages*Remediation Packages*'
        $script:html | Should -BeLike '*<div class="kpi comp" title="*'
        # UserCount = distinct real people (RemediationEngine.psm1 $distinctUsers),
        # never a sum of package UserCount -- must not claim otherwise.
        $script:html | Should -BeLike '*distinct*'
    }
    It 'Spells the savings KPI subtitle "license", matching every other label on both tabs (M3)' {
        # One word, and it was the only British spelling left in this file's rendered output --
        # next to a Right-Sizing tab whose own label, disclaimer and cohort lines all say
        # "license". Mixed spelling in one customer deliverable reads as carelessness.
        $script:html | Should -BeLike '*Potential Annual Savings*across all savings packages*'
        $script:html | Should -Not -BeLike '*annual licence savings*'
    }
    It 'formatRec skips a COPILOT_ACTIVE segment only when it is NOT the primary one (parity with the heatmap)' {
        # REBASELINED 2026-07-28: non-primary COPILOT_ACTIVE segments now render on the Copilot
        # Adoption tab instead of the assessment card. The primary position (i === 0) still
        # renders -- sole-tag pure rows never reach a card at all (heatmap: filtered from USERS;
        # remediation: no package membership without money), so the historical blank-pane
        # regression this test guarded cannot recur.
        # The compliance-modal onlyTags filter remains the only other segment filter here.
        $script:html | Should -Not -BeLike "*if (tag === 'COPILOT_ACTIVE') return*"
        $script:html | Should -BeLike "*if (tag === 'COPILOT_ACTIVE' && i > 0 && parts.length > 1) return null;*"
    }
    It 'Renders empty phases as already-optimized rather than hiding them' {
        $script:html | Should -BeLike '*already optimized*'
    }
    It 'Phase subtotal excludes the pool package''s unassigned-SKU rows from the "N user(s)" count' {
        # UNASSIGNED_POOL rows are SKUs, not people -- summing them into the phase's
        # "N user(s)" subtotal inflated the headcount (the pkg-card unit label already
        # correctly distinguishes 'SKU(s)' vs 'user(s)' per-card; this is the rollup fix).
        # Since the Teams Rooms package (2026-10-11) the test is the ONE shared predicate isTenantPkg, which names
        # both tenant-level tags: the subtotal asks it, and the predicate still names the pool tag.
        $script:html | Should -BeLike '*if (!isTenantPkg(p)) { usr += Number(p.UserCount) || 0; }*'
        $script:html | Should -BeLike "*function isTenantPkg(p) { var t = asArray(p.Tags); return t.indexOf('UNASSIGNED_POOL') >= 0 || t.indexOf('TEAMS_ROOMS_BASIC') >= 0; }*"
    }
    It 'REMPLAN Totals.UserCount is a distinct real-people count (excludes pool, includes compliance-only)' {
        # Dedicated fixture (not the shared 2-user one, whose Bob carries BOTH a
        # savings and a compliance tag -- that combination only proves cross-lane
        # dedup, not that a genuinely compliance-only member is counted at all).
        # Carol here has ONLY a compliance tag and zero savings, so this test
        # actually discriminates "includes compliance-only" from "no double-count".
        $folder = Join-Path $TestDrive 'usercount-compliance-only'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'a@contoso.com'; 'Display Name' = 'Alice'; 'Department' = 'Sales'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'; 'Estimated Compliance Cost (EUR)' = '0'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'c@contoso.com'; 'Display Name' = 'Carol'; 'Department' = 'IT'
                'All Tags' = 'CA_COMPLIANCE'
                'Estimated Annual Savings (EUR)' = '0'; 'Estimated Compliance Cost (EUR)' = '74'
            }
        ) | Export-Csv -Path (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path (Join-Path $folder 'M365_SkuInventory_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        $html = Invoke-Renderer -Folder $folder
        $m = [regex]::Match($html, 'const REMPLAN\s*=\s*(\{.*\});')
        $plan = $m.Groups[1].Value | ConvertFrom-Json
        # Alice (savings only) + Carol (compliance only) = 2 real people, plus the
        # 1 pool SKU row (SPE_E3) that must NOT be counted as a user.
        $plan.Totals.UserCount | Should -Be 2
    }
}

Describe 'M365-RemediationPlan.ps1 -- viewport-capped scrollable phase columns' {
    # WHAT THIS GUARDS: the structural pieces of the cap, not its measurements. On the
    # reference run Phase 1 and Phase 2 run ~2500px against a ~1270px viewport, so the
    # bottom tiles -- including the License Right-Sizing tile in Phase 2 -- could only be
    # reached by scrolling the whole page past the grid. The cap, the sticky column header
    # and the narrow-screen escape hatch are each a single rule that a later refactor could
    # silently drop; these tests pin their EXISTENCE and their WIRING.
    # DELIBERATELY NOT PINNED: any pixel value (cap offset, floor, fade height). Those are
    # taste, they will be tuned, and a test on them would only ever fail for the wrong reason.
    BeforeAll {
        $script:scrollHtml = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'phase-scroll'))
        $script:scrollPhaseFn = [regex]::Match($script:scrollHtml, 'function renderPhases\(\)[\s\S]*?\n\}').Value
    }

    It 'Wraps every column -- savings phases AND the compliance lane -- in a capped scroll box' {
        # The cap is viewport-relative with a floor, so it follows the window instead of a
        # fixed guess, and a short window gets a usable column rather than a slit. The
        # technique is pinned; the two numbers inside it are not.
        # The cap sits on .phase-col (the lane), the scrolling on .phase-scroll (its
        # contents) -- see the equal-height test below for why they cannot share an element.
        $script:scrollHtml | Should -Match '\.phase-col\{[^}]*max-height:max\('
        $script:scrollHtml | Should -Match '\.phase-col\{[^}]*calc\(100vh'
        $script:scrollHtml | Should -Match '\.phase-scroll\{[^}]*overflow-y:auto'
        # Both emitters open the box. The compliance lane behaving differently from its three
        # neighbours in the same grid row is exactly the inconsistency this pins against.
        ([regex]::Matches($script:scrollPhaseFn, 'class="phase-scroll"')).Count | Should -BeGreaterOrEqual 2
        $script:scrollPhaseFn | Should -Match 'class="phase-col"><div class="phase-scroll"'
        $script:scrollPhaseFn | Should -Match 'class="phase-col comp-col"><div class="phase-scroll"'
    }

    It 'Pins the phase title row inside the scroll box, opaque, above the tiles' {
        # position:sticky resolves against the element's OWN scroll container, so a header left
        # as a sibling of .phase-scroll would compile fine and simply never stick. The markup
        # order below is the load-bearing part: .phase-head must open INSIDE .phase-scroll.
        $script:scrollHtml | Should -Match '\.phase-head\{[^}]*position:sticky'
        $script:scrollHtml | Should -Match '\.phase-head\{[^}]*top:0'
        # Opaque, and the same surface token the column uses -- a transparent or mismatched
        # header lets the tiles ghost through it as they pass under.
        $script:scrollHtml | Should -Match '\.phase-head\{[^}]*background:var\(--navy-surface\)'
        $script:scrollHtml | Should -Match '\.phase-head\{[^}]*z-index:'
        $script:scrollPhaseFn | Should -Match 'class="phase-scroll"><div class="phase-head"'
    }

    It 'Shows the fade cue only where a column genuinely overflows, and clears it at the bottom' {
        # The cue must be evidence-gated, not decorative: an unconditional `.phase-col::after`
        # would put a "there is more below" fade on a three-tile Phase 3 that has nothing below.
        $script:scrollHtml | Should -Match '\.phase-col\.is-overflowing::after\{'
        $script:scrollHtml | Should -Match '\.phase-col\.is-overflowing\.is-at-end::after\{'
        $script:scrollHtml | Should -Match '\.phase-col\.is-overflowing::after\{[^}]*pointer-events:none'
        # ...and the class comes from measured geometry re-checked on resize, not from a
        # render-time guess about how tall the tenant's phases happen to be.
        $script:scrollHtml | Should -Match 'function syncPhaseScrollCues\(\)'
        $script:scrollHtml | Should -Match "classList\.toggle\('is-overflowing'"
        $script:scrollHtml | Should -Match 'scrollHeight - .*clientHeight'
        $script:scrollHtml | Should -Match "addEventListener\('resize'"
        # Re-wired by every renderPhases() (innerHTML replacement drops the old listeners),
        # so the demo repaint and the progress repaints do not lose the cue.
        $script:scrollPhaseFn | Should -Match 'wirePhaseScroll\(\)'
    }

    It 'Removes the cap entirely at the stacked single-column breakpoint' {
        # Nested scroll surfaces on a narrow screen are hostile: the reader gets an inner
        # scrollbar with no visible column edge to anchor it. Below the stacking breakpoint the
        # columns flow again -- cap lifted, header unpinned, cue suppressed.
        $script:scrollHtml | Should -Match '@media\(max-width:820px\)\{[\s\S]{0,400}?\.phase-col\{[^}]*max-height:none'
        $script:scrollHtml | Should -Match '@media\(max-width:820px\)\{[\s\S]{0,400}?\.phase-scroll\{[^}]*overflow:visible'
        $script:scrollHtml | Should -Match '@media\(max-width:820px\)\{[\s\S]{0,400}?\.phase-head\{position:static\}'
    }

    It 'Renders every lane in a grid row at the same height (kanban equal-height rule)' {
        # Capping each column independently gave four ragged bottoms in one row -- Phase 1
        # ending at its content, Phase 2 at its cap, Phase 3 and Compliance far short. The fix
        # is pure CSS and it is a RULE PAIR, either half of which is silently droppable by a
        # later refactor while the page still renders:
        #   .phase-col   flex column, so the lane can hand its leftover space to one child;
        #   .phase-scroll  flex:1 1 auto + min-height:0, so that child takes the leftover AND
        #                  is allowed to shrink below its own content instead of forcing the
        #                  lane taller (a flex item's automatic minimum size is its content).
        # Drop min-height:0 and the columns silently go back to scrolling the whole page.
        # The row height itself comes from the grid default align-items:stretch, so an
        # explicit align-items:start on .phase-grid would undo the whole thing.
        # NOT PINNED: any height, cap offset or floor -- those are taste and will be tuned.
        $script:scrollHtml | Should -Match '\.phase-col\{[^}]*display:flex'
        $script:scrollHtml | Should -Match '\.phase-col\{[^}]*flex-direction:column'
        $script:scrollHtml | Should -Match '\.phase-scroll\{[^}]*flex:1 1 auto'
        $script:scrollHtml | Should -Match '\.phase-scroll\{[^}]*min-height:0'
        $script:scrollHtml | Should -Not -Match '\.phase-grid\{[^}]*align-items:start'
    }
}

Describe 'M365-RemediationPlan.ps1 -- modal and anonymization' {
    BeforeAll {
        $script:html3 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'modal'))
    }
    It 'Ships a modal renderer that escapes user-derived strings' {
        $script:html3 | Should -BeLike '*showPackageModal*'
        # fixture display name contains <Sales> -- must never appear unescaped
        $script:html3 | Should -Not -BeLike '*Alice <Sales>*'
    }
    It 'Modal content covers steps, prerequisites and verification question' {
        $script:html3 | Should -BeLike '*Prerequisites*'
        $script:html3 | Should -BeLike '*Verification*'
    }
    It 'Pool SKU modal table drops the Part number column; "Unassigned" lives on the header once' {
        # 2026-07-13, Bruno ask: the per-row "N unassigned seat(s)" text repeated the
        # word on every row and the partnumber column added noise for this audience.
        $script:html3 | Should -Not -BeLike '*<th>Part number</th>*'
        # The header cell is a variable since the Rooms package shares this table ('Rooms' there); the pool keeps its wording.
        $script:html3 | Should -BeLike "*var seatsHead = isRooms ? 'Rooms' : 'Unassigned seats';*"
        $script:html3 | Should -BeLike "*<th>Name</th><th>' + seatsHead + '</th>*"
    }
    It 'Ships the demo anonymization toggle' {
        $script:html3 | Should -BeLike '*DEMO_Anonymize*'
    }
    It 'Compliance-modal user drill-down does not claim savings booked in a different package' {
        # A user's savings live in exactly one savings package (single-claimant rule);
        # the compliance lane is independent. A compliance package member must not show
        # "Savings attributed to this package" for money that belongs to their savings
        # package (or to Unplanned) -- the modal must gate that block on !_modalIsComp.
        $script:html3 | Should -BeLike '*!_modalIsComp && Number(u.SavingsEUR)*'
    }
}

Describe 'M365-RemediationPlan.ps1 -- per-user drill-down' {
    BeforeAll {
        $script:html4 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'userdetail'))
    }
    It 'Ships the user-detail modal renderer with back navigation' {
        $script:html4 | Should -BeLike '*showUserModal*'
        $script:html4 | Should -BeLike '*Back to package*'
        $script:html4 | Should -BeLike '*data-back*'
    }
    It 'User rows are wired via data-u indices (no user data in handlers)' {
        $script:html4 | Should -BeLike '*data-u=*'
        $script:html4 | Should -BeLike '*u-row*'
    }
    It 'Carries the enrichment fields in the REMPLAN payload' {
        $m = [regex]::Match($script:html4, 'const REMPLAN\s*=\s*(\{.*\});')
        $plan = $m.Groups[1].Value | ConvertFrom-Json
        $u = $plan.Phases[0].Packages | ForEach-Object { $_.Users } | Where-Object { $_.UPN -eq 'a@contoso.com' } | Select-Object -First 1
        $u.Licenses | Should -Be 'Microsoft 365 E3'
        $u.Rec | Should -BeLike '*sign-in is blocked*'
        (ConvertTo-StableDecimal $u.AnnualCostEUR) | Should -Be 500
    }
    It 'Hides the assessment text in demo mode (may contain real identifiers)' {
        $script:html4 | Should -BeLike '*Hidden in demo mode*'
    }
    It 'Ships the heatmap-format assessment renderer with tag bubbles' {
        $script:html4 | Should -BeLike '*function formatRec*'
        $script:html4 | Should -BeLike '*TAG_DISPLAY_LABELS*'
        $script:html4 | Should -BeLike '*TAG_LABEL_STYLE_MAP*'
    }
}

Describe 'M365-RemediationPlan.ps1 -- progress tracking' {
    BeforeAll {
        $script:html5 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'progress')) -TenantName 'Contoso & Co'
    }
    It 'Injects a per-report PROGRESS_KEY namespaced by tenant and run stamp' {
        $m = [regex]::Match($script:html5, 'const PROGRESS_KEY = "([^"]*)";')
        $m.Success | Should -BeTrue
        # ConvertTo-Json may \u-escape the ampersand in the tenant; wildcard the middle.
        $m.Groups[1].Value | Should -BeLike 'loa-remplan::*::20990101_000000'
    }
    It 'Ships the auto-save progress module (localStorage, no Save button)' {
        $script:html5 | Should -BeLike '*function progSave*'
        $script:html5 | Should -BeLike '*localStorage.setItem*'
        $script:html5 | Should -BeLike '*function progToggle*'
    }
    It 'Renders the progress toolbar with export/import/reset controls' {
        $script:html5 | Should -BeLike '*id="progresstoolbar"*'
        $script:html5 | Should -BeLike '*Export progress*'
        $script:html5 | Should -BeLike '*Import progress*'
        $script:html5 | Should -BeLike '*data-prog="reset"*'
    }
    It 'Renders per-row checkmarks via index-only data attributes (XSS posture)' {
        $script:html5 | Should -BeLike '*class="row-chk*'
        $script:html5 | Should -BeLike '*data-chk="1"*'
        # toggle resolves the user object by index then derives the key in JS --
        # no UPN is ever embedded in a data- attribute.
        $script:html5 | Should -BeLike '*rowKey(_modalPkg*'
    }
    It 'Disables persistence in demo mode (throwaway, not saved under fake names)' {
        $script:html5 | Should -BeLike '*demo: not saved*'
        $script:html5 | Should -BeLike '*if (DEMO_applied) return;*'
    }
    It 'Reset/Import only refresh the modal when it is open (no phantom re-open)' {
        $script:html5 | Should -BeLike '*function isModalOpen*'
        # the unguarded refresh (which re-opened a closed modal on Reset) must be gone
        $script:html5 | Should -Not -BeLike '*if (_modalPkg) renderPackageModal*'
        $script:html5 | Should -BeLike '*if (_modalPkg && isModalOpen()) renderPackageModal*'
    }
    It 'Ships the cross-tile indicator (worded bubble, column named after the other track)' {
        # Fixture user b@contoso.com carries DORMANT (savings) + CA_COMPLIANCE
        # (compliance) -- the multi-tile case the indicator is built for.
        $script:html5 | Should -BeLike '*function crossTileHint*'
        $script:html5 | Should -BeLike '*USER_OCCUR*'
        $script:html5 | Should -BeLike '*xt-bub*'
        # column header is the opposite lane: Savings in a compliance modal,
        # Compliance in a savings modal.
        $script:html5 | Should -BeLike "*'Savings' : 'Compliance'*"
        # colour-coded word; full meaning carried by tooltip + aria-label
        $script:html5 | Should -BeLike '*Also in *'
        $script:html5 | Should -BeLike '*aria-label=*'
    }
}

Describe 'M365-RemediationPlan.ps1 -- demo-mode PROGRESS_KEY privacy fix (Batch 5)' {
    BeforeAll {
        $script:html6 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'demoprivacy')) -TenantName 'Contoso & Co'
    }
    It 'Declares a mutable ACTIVE_PROGRESS_KEY seeded from the real-tenant PROGRESS_KEY const' {
        $script:html6 | Should -BeLike '*var ACTIVE_PROGRESS_KEY = PROGRESS_KEY;*'
    }
    It 'DEMO_Anonymize() repoints ACTIVE_PROGRESS_KEY to a demo-tenant key (real tenant name stripped, run stamp kept)' {
        $script:html6 | Should -BeLike '*ACTIVE_PROGRESS_KEY = *'
        $script:html6 | Should -BeLike '*demo-tenant*'
        # the real tenant name must not appear inside the demo key literal itself
        $m = [regex]::Match($script:html6, "function DEMO_Anonymize\(\)[\s\S]*?ACTIVE_PROGRESS_KEY\s*=\s*'([^']*)'")
        if ($m.Success) {
            $m.Groups[1].Value | Should -BeLike '*demo-tenant*'
            $m.Groups[1].Value | Should -Not -BeLike '*Contoso*'
        }
    }
    It 'progExport() carries the same DEMO_applied no-op guard as progLoad/progSave/progImportFile' {
        $m = [regex]::Match($script:html6, 'function progExport\(\)\s*\{\s*if \(DEMO_applied\) return;')
        $m.Success | Should -BeTrue -Because 'progExport must no-op in demo mode immediately after its signature, mirroring progLoad/progSave/progImportFile'
    }
    It 'Demo-detection block runs before the first progLoad() call (ordering fix)' {
        # Match the CALL SITE ('DEMO_Anonymize();' with trailing semicolon), not the function
        # declaration ('function DEMO_Anonymize() {') or comment mentions -- the declaration is
        # always textually first regardless of invocation order, so a bare IndexOf('DEMO_Anonymize()')
        # would pass even on the pre-fix ordering bug.
        $demoCallIdx = $script:html6.IndexOf('DEMO_Anonymize();')
        $progLoadCallIdx = $script:html6.IndexOf('progLoad();')
        $demoCallIdx | Should -BeGreaterThan -1
        $progLoadCallIdx | Should -BeGreaterThan -1
        $demoCallIdx | Should -BeLessThan $progLoadCallIdx -Because 'a demo view''s first paint must not read real localStorage progress under the real key'
    }
    It 'progLoad/progSave/progImportFile read/write via ACTIVE_PROGRESS_KEY, not the raw PROGRESS_KEY const' {
        $script:html6 | Should -BeLike '*localStorage.getItem(ACTIVE_PROGRESS_KEY)*'
        $script:html6 | Should -BeLike '*localStorage.setItem(ACTIVE_PROGRESS_KEY*'
    }
}

Describe 'M365-RemediationPlan.ps1 -- per-tile CSV export' {
    BeforeAll {
        $script:html7 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'csvexport'))
    }
    It 'Ships the CSV export module: semicolon delimiter + UTF-8 BOM (European Excel double-click convention)' {
        $script:html7 | Should -BeLike '*function pkgCsvExport*'
        $script:html7 | Should -BeLike '*function csvDownload*'
        $script:html7 | Should -BeLike "*join(';')*"
        # BOM built via the ASCII-safe fromCharCode idiom (repo convention: no raw
        # Unicode in PS sources; matches the file's own String.fromCodePoint usage)
        $script:html7 | Should -BeLike '*String.fromCharCode(0xFEFF)*'
        $script:html7 | Should -BeLike '*text/csv;charset=utf-8*'
    }
    It 'Renders the Export CSV button in the package modal via a data- attribute (no inline handler, no user data)' {
        $script:html7 | Should -BeLike '*data-csv="1"*'
        $script:html7 | Should -BeLike '*Export CSV*'
    }
    It 'Places the Export CSV button in the meta row, next to the risk chip (Bruno ask, 2026-07-16)' {
        # Was originally on the "Affected users (N)..." label line, further down the
        # modal; moved up into .modal-meta right after riskChip() so it sits beside
        # the risk chip instead of buried by the affected-users table.
        $fn = [regex]::Match($script:html7, 'function renderPackageModal\([\s\S]*?\n\}').Value
        $metaIdx = $fn.IndexOf('modal-meta')
        $riskIdx = $fn.IndexOf('riskChip(p.RiskClass)')
        $csvIdx = $fn.IndexOf('data-csv="1"')
        $labelIdx = $fn.IndexOf("'License products') : 'Affected accounts'")
        $metaIdx | Should -BeGreaterThan -1
        $riskIdx | Should -BeGreaterThan -1
        $csvIdx | Should -BeGreaterThan -1
        $labelIdx | Should -BeGreaterThan -1
        # order: modal-meta opens -> risk chip -> CSV button -> (later) affected-users label
        $riskIdx | Should -BeGreaterThan $metaIdx
        $csvIdx | Should -BeGreaterThan $riskIdx
        $csvIdx | Should -BeLessThan $labelIdx
        # the affected-users label line itself no longer builds/embeds the button
        $labelLine = [regex]::Match($fn, "h \+= '<div class=.modal-section.>.*Affected users.*'[\s\S]{0,120}").Value
        $labelLine | Should -Not -BeLike '*csv*'
    }
    It 'Guards CSV cells against formula injection with ConvertTo-CsvSafeValue parity (numeric +/- exemption)' {
        # Leading = @ or a control char is always neutralized; a leading + or - only
        # when the value does NOT parse as a number -- mirrors Helpers.psm1 semantics
        # so a negative money figure survives as a number but '=HYPERLINK(...)' cannot
        # execute when the client opens the export in Excel.
        $script:html7 | Should -BeLike '*function csvCell*'
        $script:html7 | Should -BeLike '*!isFinite(Number(*'
        # embedded double quotes are doubled inside the always-quoted cell
        $script:html7 | Should -BeLike '*replace(/"/g*'
    }
    It 'pkgCsvExport no-ops in demo mode (anonymized data must not leave the page as a file)' {
        $m = [regex]::Match($script:html7, 'function pkgCsvExport\(\)\s*\{\s*if \(DEMO_applied\) return;')
        $m.Success | Should -BeTrue -Because 'the demo guard must sit immediately after the signature, mirroring progExport'
    }
    It 'Compliance-lane CSV omits the attributed-savings column (single-claimant rule, PR #59 parity)' {
        # A compliance package must not export a user''s savings booked in a different
        # (savings) package -- same rule the modal drill-down already enforces.
        $fn = [regex]::Match($script:html7, 'function pkgCsvExport\(\)\s*\{[\s\S]*?\n\}').Value
        $fn | Should -BeLike "*if (!isComp)*Attributed savings (EUR)*"
    }
    It 'Exports whole-euro plain integers (no locale grouping in the file, no cents)' {
        $fn = [regex]::Match($script:html7, 'function pkgCsvExport\(\)\s*\{[\s\S]*?\n\}').Value
        $fn | Should -BeLike '*Math.round(Number(u.SavingsEUR)*'
        $fn | Should -Not -BeLike "*toLocaleString*"
    }
}

Describe 'M365-RemediationPlan.ps1 -- per-package filter' {
    BeforeAll {
        $script:html8 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'usersearch'))
    }
    It 'Does NOT ship a main-page search box (Bruno, 2026-07-16: "not on the main page")' {
        $script:html8 | Should -Not -BeLike '*id="usersearch"*'
        $script:html8 | Should -Not -BeLike '*function renderUserSearch*'
        $script:html8 | Should -Not -BeLike '*id="user-search-input"*'
        # the whole cross-package index machinery is gone with it
        $script:html8 | Should -Not -BeLike '*function buildSearchIndex*'
        $script:html8 | Should -Not -BeLike '*SEARCH_INDEX*'
    }
    It 'Ships a filter input inside the package modal, gated on affected rows existing' {
        $script:html8 | Should -BeLike '*data-modal-filter="1"*'
        $script:html8 | Should -BeLike '*class="modal-filter-input"*'
        $fn = [regex]::Match($script:html8, 'function renderPackageModal\([\s\S]*?\n\}').Value
        $fn | Should -BeLike '*if (users.length > 0) {*data-modal-filter*'
    }
    It 'Filters by matching each row''s visible text via a delegated input listener (no re-render, checkbox state untouched)' {
        $script:html8 | Should -BeLike '*function filterModalRows*'
        $fn = [regex]::Match($script:html8, 'function filterModalRows\([\s\S]*?\n\}').Value
        $fn | Should -BeLike '*tr.textContent.toLowerCase()*'
        $fn | Should -BeLike "*tr.style.display*"
        # delegated from the stable #modal-content parent, not the (re-rendered) input itself
        $script:html8 | Should -BeLike "*getElementById('modal-content').addEventListener('input'*"
    }
    It 'Works on both the affected-users table and the pool''s affected-SKUs table (same .modal-table selector)' {
        $fn = [regex]::Match($script:html8, 'function filterModalRows\([\s\S]*?\n\}').Value
        $fn | Should -BeLike '*.modal-table*'
        $fn | Should -Not -BeLike '*isPool*' -Because 'the filter selector is table-class-based, not branched per package type'
    }
    It 'DEMO_GetCharacterName stays unique once the 40-name pool wraps (cubic P2, PR #76 review -- unaffected by the search removal)' {
        # Flat modulo cycling (DEMO_CHARACTER_NAMES[DEMO_nameIndex % length]) hands the
        # 41st distinct user the SAME name+UPN as the 1st. A tenant with 40+ distinct
        # remediation-package members is not an edge case (the real reference tenant
        # clears this in a single package). The fix must vary the returned identity
        # itself (both Name and the derived UPN are lowercased from it) once the pool
        # has cycled through more than once.
        $fn = [regex]::Match($script:html8, 'function DEMO_GetCharacterName\([\s\S]*?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -BeLike '*Math.floor(DEMO_nameIndex*'
    }
    It 'No orphaned refreshUserSearch calls remain at the three PROGRESS-mutation sites' {
        # The per-tile filter is a pure DOM show/hide with no PROGRESS-derived state
        # (unlike the old cross-package search badges), so it needs no refresh call --
        # a leftover refreshUserSearch() reference would throw ReferenceError at runtime.
        $script:html8 | Should -Not -BeLike '*refreshUserSearch*'
    }
    It 'Filter input is horizontally centered, not left-aligned (Bruno, 2026-07-16: "center the upn search field")' {
        $rule = [regex]::Match($script:html8, '\.modal-filter-input\{[^}]*\}').Value
        $rule | Should -Not -BeNullOrEmpty
        $rule | Should -BeLike '*display:block*' -Because 'margin:auto only centers a block-level element'
        $rule | Should -BeLike '*margin:8px auto 2px*'
    }
}

Describe 'M365-RemediationPlan.ps1 -- select all (per-package)' {
    BeforeAll {
        $script:html9 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'selectall'))
    }
    It 'Renders a select-all checkbox in the table header, left of the Name column, same widget as per-row checkboxes' {
        $script:html9 | Should -BeLike '*data-chk-all="1"*'
        $script:html9 | Should -BeLike '*id="modal-select-all"*'
        $script:html9 | Should -BeLike '*class="row-chk" id="modal-select-all"*' -Because 'reuses the existing per-row checkbox widget/style, not a native <input>'
        # Present in BOTH table-header builds (pool + user), immediately before <th>Name</th>
        $fn = [regex]::Match($script:html9, 'function renderPackageModal\([\s\S]*?\n\}').Value
        ([regex]::Matches($fn, [regex]::Escape('selectAllTh') + "[^;]*Name")).Count | Should -Be 2 -Because 'both the pool and user table headers must place it before the Name column'
    }
    It 'toggleAllVisible only affects VISIBLE (unfiltered) rows and bulk-saves once via progSetMany' {
        $script:html9 | Should -BeLike '*function toggleAllVisible*'
        $script:html9 | Should -BeLike '*function progSetMany*'
        $fn = [regex]::Match($script:html9, 'function toggleAllVisible\([\s\S]*?\n\}').Value
        $fn | Should -BeLike '*visibleModalRows()*' -Because 'a row hidden by the filter must not be silently toggled along with it'
        $fn | Should -BeLike '*progSetMany(*'
        $fn | Should -Not -BeLike '*progToggle(*' -Because 'bulk-set must drive every row to ONE target state, not flip each independently'
        # progSetMany itself must save exactly once (outside any loop), not once per key
        $psFn = [regex]::Match($script:html9, 'function progSetMany\([\s\S]*?\n\}').Value
        ([regex]::Matches($psFn, 'progSave\(\)')).Count | Should -Be 1
    }
    It 'Header checkbox reflects whether all VISIBLE rows are done, refreshed on filter/toggle' {
        $script:html9 | Should -BeLike '*function updateSelectAllState*'
        $fn = [regex]::Match($script:html9, 'function updateSelectAllState\([\s\S]*?\n\}').Value
        $fn | Should -BeLike '*visibleModalRows()*'
        # Called after filtering (so it stays meaningful under an active filter)...
        $filterFn = [regex]::Match($script:html9, 'function filterModalRows\([\s\S]*?\n\}').Value
        $filterFn | Should -BeLike '*updateSelectAllState();*'
        # ...after a single-row toggle...
        $toggleSite = [regex]::Match($script:html9, "progToggle\(k\);[\s\S]{0,400}").Value
        $toggleSite | Should -BeLike '*updateSelectAllState();*'
        # ...and once on initial modal open (existing PROGRESS state, not just fresh ticks)
        $renderFn = [regex]::Match($script:html9, 'function renderPackageModal\([\s\S]*?\n\}').Value
        $renderFn | Should -BeLike '*updateSelectAllState();*'
    }
    It 'Select-all click is handled before the generic per-row [data-chk] handler (both share the row-chk shape)' {
        # Anchor to the SPECIFIC #modal-content listener -- the file has several
        # "addEventListener('click', function(e) {" sites (overlay, toolbar, phases
        # grid); an unanchored match would grab the wrong one.
        $anchor = "getElementById('modal-content').addEventListener('click', function(e) {"
        $start = $script:html9.IndexOf($anchor)
        $start | Should -BeGreaterThan -1
        # Window widened when the right-sizing candidate rows joined this listener ahead of both
        # branches (their own [data-rs-chk] attribute, since they have no _modalPkg behind them):
        # it is the ORDER of these two that this test is about, not their distance from the top.
        $handler = $script:html9.Substring($start, 1800)
        $allIdx = $handler.IndexOf('data-chk-all')
        $rowIdx = $handler.IndexOf("closest('[data-chk]')")
        $allIdx | Should -BeGreaterThan -1
        $rowIdx | Should -BeGreaterThan -1
        $allIdx | Should -BeLessThan $rowIdx -Because 'data-chk-all must be checked first, or its click would also match the looser [data-chk] selector'
    }
}

Describe 'M365-RemediationPlan.ps1 -- share-safe demo export (DR-012, decision D4)' {
    BeforeAll {
        $script:htmlSharedJsBase = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-base'))
    }

    It 'Rewrites Dept using a generic department pool in the client-side quick fix (JS source pin)' {
        $script:htmlSharedJsBase | Should -BeLike '*function DEMO_GetDeptName(key)*'
        $script:htmlSharedJsBase | Should -BeLike "*user.Dept = DEMO_GetDeptName(user.Dept || '');*"
    }

    It 'Client-side DEMO_Anonymize never fabricates a Name/UPN/Dept for a field that was genuinely blank (parity with the -DemoOutput server-side anonymizer, cubic P3 2026-07-19)' {
        # DEMO_GetCharacterName/DEMO_GetDeptName must short-circuit on an empty key
        # (mirrors Get-DemoAnonValue's `if (-not $Key) { return '' }`) instead of
        # handing a blank field the first pool value ('Tony Stark'/'Operations').
        $fnChar = [regex]::Match($script:htmlSharedJsBase, 'function DEMO_GetCharacterName\([\s\S]*?\n\}').Value
        $fnChar | Should -BeLike "*if (!key) return '';*"
        $fnDept = [regex]::Match($script:htmlSharedJsBase, 'function DEMO_GetDeptName\([\s\S]*?\n\}').Value
        $fnDept | Should -BeLike "*if (!key) return '';*"

        # anonPackageUsers must only rewrite Name/UPN when the ORIGINAL field was
        # non-empty -- an unconditional `user.Name = charName;` (the pre-fix shape)
        # would fabricate a Name for a user whose Display Name was genuinely blank.
        $fnAnon = [regex]::Match($script:htmlSharedJsBase, 'function anonPackageUsers\(p\)[\s\S]*?\n  \}').Value
        $fnAnon | Should -Not -BeLike '*user.Name = charName;*' -Because 'an unconditional assignment fabricates a Name for a genuinely blank Display Name'
        $fnAnon | Should -Not -BeLike "*user.UPN  = charName.toLowerCase().replace(/\s+/g, '.') + '@redacted.local';*" -Because 'an unconditional assignment fabricates a UPN for a genuinely blank UPN'
        $fnAnon | Should -BeLike '*origName ? charName : *'
        $fnAnon | Should -BeLike '*origUpn*charName*'
    }

    It 'Ships the visible "not share-safe" banner for the client-side quick-fix view' {
        $script:htmlSharedJsBase | Should -BeLike '*id="demo-banner"*'
        $script:htmlSharedJsBase | Should -BeLike '*function renderDemoBanner*'
        $script:htmlSharedJsBase | Should -BeLike '*NOT share-safe*'
        $script:htmlSharedJsBase | Should -BeLike '*Use the demo export for sharing.*'
    }

    It 'Does not write a _DEMO.html file when -DemoOutput is not supplied (real file unaffected)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-noswitch')
        & $script:scriptPath -OutputFolder $folder -TenantName 'Contoso' *> $null
        Get-ChildItem $folder -Filter '*_DEMO.html' | Should -BeNullOrEmpty
        Test-Path (Join-Path $folder 'M365_RemediationPlan_20990101_000000.html') | Should -BeTrue
    }

    It '-DemoOutput writes a second M365_RemediationPlan_`<ts>_DEMO.html file alongside the real one' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-writes')
        $r = Invoke-RendererDemo -Folder $folder
        Test-Path $r.RealPath | Should -BeTrue
        Test-Path $r.DemoPath | Should -BeTrue
    }

    It 'IS_DEMO_OUTPUT is false in the real file and true in the demo file' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-flag')
        $r = Invoke-RendererDemo -Folder $folder
        $r.Real | Should -BeLike '*const IS_DEMO_OUTPUT = false;*'
        $r.Demo | Should -BeLike '*const IS_DEMO_OUTPUT = true;*'
    }

    It 'The demo file is grep-negative for the planted real display name, UPN, department, and assessment text' {
        $folder = New-DemoPiiFixtureRun -Folder (Join-Path $TestDrive 'demosafety-pii')
        $r = Invoke-RendererDemo -Folder $folder -TenantName 'Contoso & Co'
        $r.Demo | Should -Not -BeLike '*Zzyzx Quibblewocket*'
        $r.Demo | Should -Not -BeLike '*zzyzx.quibblewocket*'
        $r.Demo | Should -Not -BeLike '*planted-domain-example.test*'
        $r.Demo | Should -Not -BeLike '*Uranium Enrichment Skunkworks*'
        $r.Demo | Should -Not -BeLike '*PLANTED-ASSESSMENT-MARKER-7f3a9c*'
        # positive control: the real file DOES carry all of it (proves the fixture
        # actually flows through the plan/JSON pipeline rather than the assertions
        # above passing vacuously on a broken renderer)
        $r.Real | Should -BeLike '*Zzyzx Quibblewocket*'
        $r.Real | Should -BeLike '*PLANTED-ASSESSMENT-MARKER-7f3a9c*'
    }

    It 'Ships plan.TargetLicense.Users on the real file and an ANONYMIZED copy on the demo file (T3 Task 27)' {
        # T3 Task 27 TURNED THIS GUARD AROUND, deliberately and with the rigour it had as a strip
        # test. Until now New-RemediationPlanScriptHead removed TargetLicense.Users from BOTH
        # outputs, because ConvertTo-DemoAnonymizedPlan rewrote package Users only and an
        # un-stripped cohort would have put real identities into the file that exists precisely to
        # be shareable. The anonymizer now walks that cohort too, so the strip is gone and the
        # contract splits the way every other per-user surface in this dashboard already does:
        #   * the REAL file CARRIES the identities. It never was share-safe -- its package tables
        #     have always listed real people -- and the drill-down needs those rows;
        #   * the DEMO file carries the SAME NUMBER of records with every identity rewritten.
        # "The demo file has no planted strings" would pass on a renderer that silently dropped
        # the cohort, so the record count and the @redacted.local shape are pinned beside the
        # greps. Both code paths in New-RemediationPlanScriptHead are still covered: the real file
        # passes the engine's hashtable, the demo file the ConvertFrom-Json clone.
        $folder = New-TargetLicenseOnlyFixtureRun -Folder (Join-Path $TestDrive 'tl-strip')
        $r = Invoke-RendererDemo -Folder $folder

        # This fixture's second user reaches the HTML through exactly ONE route -- TargetLicense.Users
        # (no package, no Unplanned entry) -- which is what makes both halves testable by grep.
        $r.Real | Should -BeLike '*Tlonly Quixotebadger*'
        $r.Real | Should -BeLike '*planted-tl-example.test*'
        $r.Demo | Should -Not -BeLike '*Tlonly Quixotebadger*'
        $r.Demo | Should -Not -BeLike '*tlonly.quixotebadger*'
        $r.Demo | Should -Not -BeLike '*planted-tl-example.test*'
        $r.Demo | Should -Not -BeLike '*Antarctic Mango Cultivation*'

        # ALLOW-LIST. A Users-only strip used to block exactly one property name; nothing blocks
        # anything now, so these sweeps ARE the guard: every emitted field must be a name someone
        # deliberately reviewed for identity. Keep in lockstep with Get-TargetLicenseAggregate.
        $tlAllowed = @(
            'AdditionalAnnualEUR','AssessedCount','BlockedCount','BlockedOnPremMailboxCount',
            'CommittedAnnualEUR','ConsolidationLine','CorrectlySizedCount','CurrentBaseAnnualEUR',
            'DependencyHeldCount','Disclaimer','ExcludedBuckets','ExcludedCount','FamilyLine',
            'LicenseNames','MixRows','MoneyBasis','NotAssessedBuckets','NotAssessedCount','OffsetByComplianceCount',
            'OpportunityAnnualEUR','PriceGuardedCount','TargetBaseAnnualEUR','Users'
        )
        # NESTED allow-list #1 (T3 Task 25): MixRows, the per-rung table. Identity-free by design.
        $mixAllowed = @(
            'DeltaAnnualEUR','Family','MoverCount','PriceUnconfirmed','TargetAnnualEUR',
            'TargetSku','TargetSkuFriendly','TeamsPosition','Tier','UserCount'
        )
        # NESTED allow-list #2 (T3 Task 27): the Users records themselves -- now the ONLY
        # identity-bearing array in this payload, and the one the demo anonymizer has to keep up
        # with. THREE of these names are rewritten there (UPN / Name / Dept) and every other one
        # must be identity-free BY AUTHORSHIP: Evidence and the two Reason fields are prose the
        # model composes from SKU / tier / EUR tokens only. A new field that carried a person
        # (Manager, SampleColleague, an interpolated sentence naming the user) would ship into the
        # share-safe demo untouched, because a walk that rewrites three named fields cannot rewrite
        # a fourth it has never heard of. Adding a name here is the deliberate review of exactly
        # that question -- and the leak Describe below scans the whole record, not just this list.
        $userAllowed = @(
            'BlockCodes','Blocked','ClampReason','Clamped','ComplianceAddOnMonthlyEUR',
            'ComplianceAddOnParts','Confidence','CorrectlySized','CurrentBaseCanonical',
            'CurrentBaseMonthlyEUR','CurrentBaseSku','CurrentTeams','CurrentTier',
            'DeltaBaseAnnualEUR','DeltaBaseMonthlyEUR','DependencyHeld','Dept','Divergence',
            'DivergenceNote','Evidence','ExclusionReason','Family','FloorTier','IsD2Consolidation',
            'Name','NotAssessedReason','Population','PriceGuarded','Realization','RetainedAddOns',
            'SecondaryBaseSku','Slices','TargetBaseListMonthlyEUR','TargetBaseMonthlyEUR',
            'TargetBaseSku','TargetStack','TargetTeams','TargetTier','UPN'
        )
        # NESTED allow-list #3: Slices, the only nested OBJECT array inside a Users record (its
        # other collection fields are plain string arrays, which the leak sweep reads directly).
        $sliceAllowed = @('Bucket','FromSku','Kind','MonthlyEUR','RealizingTags','Realized','ToSku')

        $payloads = @{}
        foreach ($which in @('Real', 'Demo')) {
            $m = [regex]::Match($r[$which], 'const REMPLAN\s*=\s*(\{.*\});')
            $m.Success | Should -BeTrue
            $payload = $m.Groups[1].Value | ConvertFrom-Json
            $payloads[$which] = $payload

            $keys = @($payload.PSObject.Properties.Name)
            $keys | Should -Contain 'TargetLicense'
            $tlNames = @($payload.TargetLicense.PSObject.Properties.Name)
            $tlNames | Should -Contain 'Users' -Because 'the per-user drill-down is dead without it, on BOTH files -- the demo one shows the same cohort under fake names'
            # NON-VACUITY CONTROLS. Without these the whole loop body passes on a NULL
            # TargetLicense: -Contain would fail, but a trimmed-to-nothing aggregate would leave
            # every sweep below with no names to check. Measured on this fixture: AssessedCount 1,
            # ExcludedCount 1, a 463-char disclaimer, 2 Users records, on BOTH files.
            $payload.TargetLicense.Disclaimer | Should -Not -BeNullOrEmpty
            # The real and anonymized lookup must only contain catalogue labels.
            $catalogue = (Get-Content "$PSScriptRoot/../data/M365SkuData.json" -Raw | ConvertFrom-Json).skuFriendlyNames
            foreach ($pair in $payload.TargetLicense.LicenseNames.PSObject.Properties) {
                $pair.Value | Should -BeExactly $catalogue.($pair.Name)
            }
            [int]$payload.TargetLicense.AssessedCount | Should -BeGreaterOrEqual 1
            foreach ($n in $tlNames) {
                $tlAllowed | Should -Contain $n -Because "TargetLicense.$n is emitted into BOTH the real and the share-safe demo file; if it can carry identity the demo anonymizer must rewrite it, and if it cannot, add it to this allow-list"
            }
            # UNION ACROSS EVERY RECORD, not [0] alone. Records are not uniform in practice -- the
            # model returns early down several branches, and a JSON round-trip drops nothing but
            # also adds nothing -- so a field that only ever appears on, say, a price-guarded or a
            # not-assessed record was invisible to a sweep that read the first record and stopped.
            # That is the exact shape of the leak this allow-list exists to catch: a new field
            # nobody told this file about, on a row type the fixture happens not to sort first.
            $mixRows = @($payload.TargetLicense.MixRows)
            @($mixRows).Count | Should -BeGreaterThan 0 -Because 'a payload with no mix rows would make the nested sweep vacuous'
            foreach ($mn in @($mixRows | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)) {
                $mixAllowed | Should -Contain $mn -Because "TargetLicense.MixRows[].$mn ships into the share-safe demo file and the top-level allow-list cannot see it"
            }
            $tlUsers = @($payload.TargetLicense.Users)
            @($tlUsers).Count | Should -BeGreaterThan 0 -Because 'an empty cohort would make the per-record sweeps vacuous on both files'
            # Non-vacuity for the union itself: this fixture really does carry more than one
            # population, so the sweep really is reading more than one record shape.
            @($tlUsers | Select-Object -ExpandProperty Population | Sort-Object -Unique).Count |
                Should -BeGreaterThan 1 -Because 'a single-population cohort would make the union sweep no better than reading record [0]'
            foreach ($un in @($tlUsers | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)) {
                $userAllowed | Should -Contain $un -Because "TargetLicense.Users[].$un ships into the share-safe demo file; the anonymizer rewrites UPN/Name/Dept and nothing else, so a new identity-bearing field would leak"
            }
            $allSlices = @($tlUsers | ForEach-Object { $_.Slices } | Where-Object { $_ })
            @($allSlices).Count | Should -BeGreaterThan 0 -Because 'a cohort with no slices would make the slice sweep vacuous'
            foreach ($sn in @($allSlices | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)) {
                $sliceAllowed | Should -Contain $sn -Because "TargetLicense.Users[].Slices[].$sn ships into the share-safe demo file and neither outer allow-list can see it"
            }
            # ... and the four legacy keys the renderer DOES consume are still all there, so a
            # future trim cannot pass this test by emitting an empty payload.
            foreach ($k in @('Phases','ComplianceLane','Unplanned','Totals')) { $keys | Should -Contain $k }
        }

        # ANONYMIZED, NOT DROPPED. The grep-negatives above are equally happy with a demo file
        # whose cohort vanished, which would be a silent regression of the whole tab in the one
        # file a consultant actually shows people.
        $realUsers = @($payloads['Real'].TargetLicense.Users)
        $demoUsers = @($payloads['Demo'].TargetLicense.Users)
        @($demoUsers).Count | Should -Be @($realUsers).Count
        @($demoUsers | Where-Object { $_.Population -eq 'Assessed' }).Count |
            Should -Be @($realUsers | Where-Object { $_.Population -eq 'Assessed' }).Count -Because 'the assessed cohort is what the drill-down renders'
        # SPLIT BY POPULATION, because the two halves now make DIFFERENT promises. The assessed
        # records are the ones the drill-down paints, so they must carry a rewritten identity;
        # every other record is identity-trimmed at the serialization choke point, so the stronger
        # guarantee there is that there is no identity present to rewrite in the first place.
        foreach ($u in @($demoUsers | Where-Object { $_.Population -eq 'Assessed' })) {
            "$($u.UPN)"  | Should -BeLike '*@redacted.local' -Because 'every fixture user has a real UPN, so every rendered demo record must carry a rewritten one'
            "$($u.Name)" | Should -Not -BeNullOrEmpty -Because 'a blanked-out name would hide the row rather than anonymize it'
        }
        $nonAssessed = @($demoUsers | Where-Object { $_.Population -ne 'Assessed' })
        @($nonAssessed).Count | Should -BeGreaterThan 0 -Because 'this fixture carries an excluded row -- without one the trim assertions below are vacuous'
        foreach ($u in $nonAssessed) {
            "$($u.UPN)"  | Should -BeNullOrEmpty -Because 'nothing renders a non-assessed cohort record, so its identity is trimmed at the choke point rather than shipped'
            "$($u.Name)" | Should -BeNullOrEmpty
            "$($u.Dept)" | Should -BeNullOrEmpty
            # ... and what the record is FOR is untouched: the counts and reason buckets above are
            # derived from these fields, so trimming identity must not cost the cohort its meaning.
            "$($u.Population)" | Should -Not -BeNullOrEmpty
        }

        # Positive control: the fixture really did flow through the plan/JSON pipeline (the
        # PACKAGED user of the same fixture is rendered), so nothing above passes vacuously on a
        # renderer that produced nothing.
        $r.Real | Should -BeLike '*Alice*'
    }

    It 'The demo file never renders the real tenant name anywhere in its content, including the visible header (DR-012 CRITICAL)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-tenantname')
        $r = Invoke-RendererDemo -Folder $folder -TenantName 'Zzyzx Tenant Corp BV'
        $r.Demo | Should -Not -BeLike '*Zzyzx Tenant Corp BV*'
        # positive control: the real file DOES carry it (proves the planted name
        # actually flows through -TenantName rather than the assertion above
        # passing vacuously on a broken renderer)
        $r.Real | Should -BeLike '*Zzyzx Tenant Corp BV*'
    }

    It 'Demo file header renders the generic "Demo Tenant (anonymized)" label instead of the real tenant name' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-tenantlabel')
        $r = Invoke-RendererDemo -Folder $folder -TenantName 'Zzyzx Tenant Corp BV'
        $r.Demo | Should -BeLike '*Demo Tenant (anonymized)*'
        $r.Real | Should -Not -BeLike '*Demo Tenant (anonymized)*'
    }

    It 'Replaces Rec (assessment text) with a fixed hidden-in-demo placeholder in the demo file REMPLAN payload' {
        $folder = New-DemoPiiFixtureRun -Folder (Join-Path $TestDrive 'demosafety-recplaceholder')
        $r = Invoke-RendererDemo -Folder $folder
        $m = [regex]::Match($r.Demo, 'const REMPLAN\s*=\s*(\{.*\});')
        $m.Success | Should -BeTrue
        $demoPlan = $m.Groups[1].Value | ConvertFrom-Json
        # Exclude the pool package (SKU pseudo-rows, no Rec field, sorts first here
        # since its seat-truedown savings exceed the single fixture user's).
        $u = $demoPlan.Phases | ForEach-Object { $_.Packages } |
            Where-Object { @($_.Tags) -notcontains 'UNASSIGNED_POOL' } |
            ForEach-Object { $_.Users } | Select-Object -First 1
        $u.Rec | Should -Be '[assessment hidden in demo]'
    }

    It 'Derives the demo file PROGRESS_KEY from a SHA256 hash of the tenant name, not the raw tenant name' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'demosafety-progresskey')
        $r = Invoke-RendererDemo -Folder $folder -TenantName 'Contoso & Co'
        $mReal = [regex]::Match($r.Real, 'const PROGRESS_KEY = "([^"]*)";')
        $mDemo = [regex]::Match($r.Demo, 'const PROGRESS_KEY = "([^"]*)";')
        $mReal.Success | Should -BeTrue
        $mDemo.Success | Should -BeTrue
        $mReal.Groups[1].Value | Should -BeLike 'loa-remplan::*::20990101_000000'
        # 64 lowercase hex chars = SHA256 digest, prefixed 'demo-' so it can never be
        # mistaken for a real tenant-name-based key at a glance
        $mDemo.Groups[1].Value | Should -Match '^loa-remplan::demo-[0-9a-f]{64}::20990101_000000$'
        $mDemo.Groups[1].Value | Should -Not -BeLike '*Contoso*'
        $mDemo.Groups[1].Value | Should -Not -Be $mReal.Groups[1].Value
    }

    It 'Disables the progress Export/Import/Reset controls in the demo file (source-pinned conditional)' {
        $fn = [regex]::Match($script:htmlSharedJsBase, 'function renderProgressToolbar\(\)\s*\{[\s\S]*?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -BeLike "*IS_DEMO_OUTPUT !== 'undefined' && IS_DEMO_OUTPUT) ? '' :*"
    }

    It 'Forces demo state on load for a -DemoOutput file without needing ?demo=1 (source-pinned)' {
        $script:htmlSharedJsBase | Should -BeLike '*_isDemoOutputFile = (typeof IS_DEMO_OUTPUT*'
        $script:htmlSharedJsBase | Should -BeLike '*if (_isDemoOutputFile) {*DEMO_applied = true;*'
    }

    It 'Anonymizes more than 40 distinct users without collision (PR #76 wrap-suffix parity, PS-side port)' {
        $folder = New-DemoWrapFixtureRun -Folder (Join-Path $TestDrive 'demosafety-wrap') -Count 41
        $r = Invoke-RendererDemo -Folder $folder
        $m = [regex]::Match($r.Demo, 'const REMPLAN\s*=\s*(\{.*\});')
        $demoPlan = $m.Groups[1].Value | ConvertFrom-Json
        # Exclude the pool package -- its SKU pseudo-row is not one of the 41 people.
        $upns = @($demoPlan.Phases | ForEach-Object { $_.Packages } |
            Where-Object { @($_.Tags) -notcontains 'UNASSIGNED_POOL' } |
            ForEach-Object { $_.Users } | ForEach-Object { $_.UPN })
        $upns.Count | Should -Be 41
        ($upns | Select-Object -Unique).Count | Should -Be 41 -Because 'a bare modulo over the 40-name pool would collide the 41st user with the 1st'
        $upns | Should -Not -Contain 'user1@contoso.com'
    }

    It 'Fixes the stale comment claiming anonymize_heatmap.py still matches this file''s demo-machinery contract' {
        $script:htmlSharedJsBase | Should -Not -BeLike '*Mirrors the heatmap demo-machinery contract*'
        $script:htmlSharedJsBase | Should -BeLike '*anonymize_heatmap.py is unrelated and stale*'
    }

    It 'Tolerates an empty Department without throwing (real-data catch, 2026-07-19) and never invents a fake department' {
        $folder = New-DemoEmptyFieldsFixtureRun -Folder (Join-Path $TestDrive 'demosafety-emptydept')
        { Invoke-RendererDemo -Folder $folder } | Should -Not -Throw
        $r = Invoke-RendererDemo -Folder $folder
        $m = [regex]::Match($r.Demo, 'const REMPLAN\s*=\s*(\{.*\});')
        $m.Success | Should -BeTrue
        $demoPlan = $m.Groups[1].Value | ConvertFrom-Json
        $users = @($demoPlan.Phases | ForEach-Object { $_.Packages } |
            Where-Object { @($_.Tags) -notcontains 'UNASSIGNED_POOL' } |
            ForEach-Object { $_.Users })
        $users.Count | Should -Be 2

        # AllTags is never anonymized, so it is a stable way to re-identify each
        # fixture row after Name/UPN/Dept have been scrambled.
        $noDeptUser = $users | Where-Object { $_.AllTags -eq 'DISABLED_ACCOUNT' }
        $noDeptUser | Should -Not -BeNullOrEmpty
        $noDeptUser.Dept | Should -Be '' -Because 'an empty Department is already anonymous -- must stay empty, not get a fake pool value'
        # This row's Name/UPN WERE populated in the real data, so they still go
        # through the existing deterministic pool rewrite.
        $noDeptUser.Name | Should -Not -BeNullOrEmpty
        $noDeptUser.Name | Should -Not -Be 'No Department User'
        $noDeptUser.UPN | Should -Not -Be 'nodept@contoso.com'
    }

    It 'Tolerates an empty Display Name without throwing and never invents a fake name for a field that was genuinely blank' {
        $folder = New-DemoEmptyFieldsFixtureRun -Folder (Join-Path $TestDrive 'demosafety-emptyname')
        $r = Invoke-RendererDemo -Folder $folder
        $m = [regex]::Match($r.Demo, 'const REMPLAN\s*=\s*(\{.*\});')
        $demoPlan = $m.Groups[1].Value | ConvertFrom-Json
        $users = @($demoPlan.Phases | ForEach-Object { $_.Packages } |
            Where-Object { @($_.Tags) -notcontains 'UNASSIGNED_POOL' } |
            ForEach-Object { $_.Users })

        $noNameUser = $users | Where-Object { $_.AllTags -eq 'DORMANT' }
        $noNameUser | Should -Not -BeNullOrEmpty
        $noNameUser.Name | Should -Be '' -Because 'the real Display Name was empty -- must stay empty, not get a fake pool value'
        # This row's UPN and Department WERE populated in the real data, so they
        # still go through the existing deterministic pool rewrite.
        $noNameUser.UPN | Should -Not -Be 'noname@contoso.com'
        $noNameUser.UPN | Should -Not -BeNullOrEmpty
        $noNameUser.Dept | Should -Not -Be 'Facilities'
        $noNameUser.Dept | Should -Not -BeNullOrEmpty
    }
}

# ---- T3 Task 27: the License Right-Sizing cohort is share-safe in BOTH demo paths ------
# The tab put a SECOND identity-bearing array into this dashboard, and the demo machinery
# had exactly one walk (packages). Two independent paths have to cover it or the tab is a
# hole in a feature whose entire purpose is being shareable:
#   * the PS-side ConvertTo-DemoAnonymizedPlan, which rewrites the plan BEFORE the
#     -DemoOutput file is written (the genuinely share-safe export), and
#   * the JS-side DEMO_Anonymize, the ?demo=1 quick fix that rewrites the REAL file's
#     payload in memory (never share-safe as a file, but it is what lands in a screen
#     share, so a real name left on the right-sizing tab is a live leak).
# Both reuse the SAME name/dept maps as the package walk, so a user who appears in a
# package AND in the cohort gets ONE fake identity rather than two.
Describe 'M365-RemediationPlan.ps1 -- License Right-Sizing card share-safe demo (mandatory leak test)' {
    It 'Wires TargetLicense.Users into BOTH demo paths (source pins)' {
        $folder = New-RightsizingFixtureRun -Folder (Join-Path $TestDrive 'rs-demowire')
        $r = Invoke-RendererDemo -Folder $folder
        # JS client-side path walks TargetLicense.Users and re-renders. On the SHIPPED boot order
        # the re-render is parity and defence rather than a live-leak fix -- the demo branch runs
        # before the first paint, so nothing has displayed a real name by then -- but it is pinned
        # for the same reason its sibling renderers are: this function's contract is "the page now
        # shows anonymized data", and any call that is not the boot one leaves stale real names
        # over a rewritten payload. It also keeps the cohort walk VISIBLE (the PR #134
        # computed-but-never-rendered class, inverted).
        $demoFn = [regex]::Match($r.Real, 'function DEMO_Anonymize\(\)[\s\S]*?\n\}').Value
        $demoFn | Should -Not -BeNullOrEmpty
        $demoFn | Should -BeLike '*TargetLicense*'
        # Since the tile fold, renderPhases() is what repaints the right-sizing surface (the tile
        # lives in the phase grid; its candidates table is a modal, and the line below closes any
        # open one). The two together are the whole re-render contract for this cohort.
        $demoFn | Should -BeLike '*renderPhases();*'
        $demoFn | Should -Match "getElementById\('modal-root'\)\.classList\.remove\('open'\)"
        # ... and the retired standalone mount must not linger as a dead call.
        $demoFn | Should -Not -BeLike '*renderRightsizing();*'
        # PS-side -DemoOutput anonymizer walks TargetLicense.Users
        $src = Get-Content $script:scriptPath -Raw
        $psFn = [regex]::Match($src, 'function ConvertTo-DemoAnonymizedPlan[\s\S]*?\n\}').Value
        $psFn | Should -Not -BeNullOrEmpty
        $psFn | Should -BeLike '*TargetLicense*'
        $psFn | Should -BeLike '*$u.UPN*'
    }

    It 'The demo file scrubs every ASSESSED TargetLicense.Users Name/UPN/Dept and Evidence -- share-safe (contract 1.11)' {
        # AIMED AT AN ASSESSED RECORD, and that is the whole point of the fixture swap. The
        # identity trim at the serialization choke point blanks Name/UPN/Dept on every NON-assessed
        # record, so this sweep pointed at the old PII fixture's Excluded row would now be scanning
        # a record with no identity in it -- passing for the wrong reason, which is worse than
        # failing. The assessed row is the one the anonymizer is actually responsible for.
        $folder = New-RsPlantedPiiFixtureRun -Folder (Join-Path $TestDrive 'rs-leak')
        $r = Invoke-RendererDemo -Folder $folder -TenantName 'Contoso & Co'

        # Positive control: the REAL file's TargetLicense cohort carries the planted PII on an
        # ASSESSED record, so the negative assertions below cannot pass vacuously.
        $realPlan = ([regex]::Match($r.Real, 'const REMPLAN\s*=\s*(\{.*\});').Groups[1].Value | ConvertFrom-Json)
        $realAssessed = @($realPlan.TargetLicense.Users | Where-Object { $_.Population -eq 'Assessed' })
        @($realAssessed).Count | Should -BeGreaterThan 0 -Because 'the PII fixture must produce an ASSESSED TargetLicense record for this leak test to mean anything'
        @($realAssessed | Where-Object { $_.Name -eq 'Zzyzx Quibblewocket' }).Count | Should -BeGreaterThan 0
        # ... and the record it sweeps is a FULL one: the assessed Evidence sentence is the
        # five-fragment one (current base, usage, target, delta, notes) and the slice decomposition
        # ran. A stub record would make the whole-record blob sweep below nearly empty.
        $piiRow = @($realAssessed | Where-Object { $_.Name -eq 'Zzyzx Quibblewocket' })[0]
        "$($piiRow.Evidence)" | Should -BeLike '*Current base*'
        "$($piiRow.Evidence)" | Should -BeLike '*base delta*'
        @($piiRow.Slices).Count | Should -BeGreaterThan 0 -Because 'the blob sweep must cover a populated Slices array, not an empty one'

        # Full-page grep-negative, TargetLicense included.
        $r.Demo | Should -Not -BeLike '*Zzyzx Quibblewocket*'
        $r.Demo | Should -Not -BeLike '*zzyzx.quibblewocket*'
        $r.Demo | Should -Not -BeLike '*planted-domain-example.test*'
        $r.Demo | Should -Not -BeLike '*Uranium Enrichment Skunkworks*'

        # And specifically inside the anonymized TargetLicense.Users payload, Evidence scanned.
        $demoPlan = ([regex]::Match($r.Demo, 'const REMPLAN\s*=\s*(\{.*\});').Groups[1].Value | ConvertFrom-Json)
        $demoAssessed = @($demoPlan.TargetLicense.Users | Where-Object { $_.Population -eq 'Assessed' })
        @($demoAssessed).Count | Should -Be @($realAssessed).Count -Because 'anonymized, never dropped'
        foreach ($u in $demoAssessed) {
            $u.Name              | Should -Not -Be 'Zzyzx Quibblewocket'
            "$($u.UPN)"          | Should -Not -BeLike '*zzyzx.quibblewocket*'
            "$($u.UPN)"          | Should -BeLike '*@redacted.local'
            "$($u.Dept)"         | Should -Not -Be 'Uranium Enrichment Skunkworks'
            "$($u.Evidence)"     | Should -Not -BeLike '*Zzyzx*'
            "$($u.Evidence)"     | Should -Not -BeLike '*Quibblewocket*'

            # WHOLE-RECORD sweep, not just the five fields above. The anonymizer rewrites three
            # named fields; every OTHER field is identity-free by authorship, and this is where
            # that claim is actually tested -- Evidence, ExclusionReason, NotAssessedReason,
            # ClampReason, DivergenceNote, BlockCodes, RetainedAddOns, TargetStack, the Slices
            # objects, and anything a future task adds without telling this file about it.
            $blob = ($u | ConvertTo-Json -Depth 8 -Compress)
            foreach ($sentinel in @('Zzyzx', 'Quibblewocket', 'planted-domain-example', 'Uranium Enrichment Skunkworks')) {
                $blob | Should -Not -BeLike "*$sentinel*" -Because "no field of an anonymized right-sizing record may carry '$sentinel'"
            }
        }
    }

    It 'Never ships the identity of a cohort record nothing renders -- on EITHER file' {
        # The trim's own guard, and the reason the sweep above had to move to an assessed row.
        # rsModel filters on Population === 'Assessed' before it builds a row, and no
        # other surface reads the cohort, so the Excluded/NotAssessed records' Name/UPN/Dept have no
        # consumer anywhere. They are removed at the serialization choke point -- which makes the
        # REAL file's guarantee here STRONGER than the demo file's: the demo one rewrites identity,
        # this one never emits it. Distinct sentinels from the assessed row, so a fixture mix-up
        # cannot make this pass by accident.
        $folder = New-RsPlantedPiiFixtureRun -Folder (Join-Path $TestDrive 'rs-trim')
        $r = Invoke-RendererDemo -Folder $folder -TenantName 'Contoso & Co'
        foreach ($which in @('Real', 'Demo')) {
            $r[$which] | Should -Not -BeLike '*Vorpal Snicklefritz*' -Because "the excluded row's identity must not reach the $which file at all"
            $r[$which] | Should -Not -BeLike '*vorpal.snicklefritz*'
            $r[$which] | Should -Not -BeLike '*planted-excluded-example.test*'
            $r[$which] | Should -Not -BeLike '*Deep Sea Yodelling Faculty*'

            $plan = ([regex]::Match($r[$which], 'const REMPLAN\s*=\s*(\{.*\});').Groups[1].Value | ConvertFrom-Json)
            $nonAssessed = @($plan.TargetLicense.Users | Where-Object { $_.Population -ne 'Assessed' })
            @($nonAssessed).Count | Should -BeGreaterThan 0 -Because "the fixture's disabled row must reach the $which cohort as a record, or this test proves nothing"
            foreach ($u in $nonAssessed) {
                "$($u.Name)" | Should -BeNullOrEmpty
                "$($u.UPN)"  | Should -BeNullOrEmpty
                "$($u.Dept)" | Should -BeNullOrEmpty
                # BLANKED, NOT REMOVED: the record still carries what the cohort counts and the
                # reason buckets are built from, and the field NAMES still exist for the allow-list
                # sweep above to see. Dropping the record would trade one blind spot for another.
                $u.PSObject.Properties.Name | Should -Contain 'Name'
                $u.PSObject.Properties.Name | Should -Contain 'UPN'
                "$($u.Population)"      | Should -Not -BeNullOrEmpty
                "$($u.ExclusionReason)" | Should -Not -BeNullOrEmpty
            }
            # ... and the aggregate the excluded row feeds is untouched by the trim.
            [int]$plan.TargetLicense.ExcludedCount | Should -BeGreaterThan 0
        }
        # Positive control on the SAME run: the assessed row's identity is still on the real file,
        # so the negatives above are about the trim and not about a renderer that emitted nothing.
        $r.Real | Should -BeLike '*Zzyzx Quibblewocket*'
    }

    It 'Gives a user appearing in both a package and the right-sizing tab ONE consistent fake identity' {
        # KEYED ON AN ASSESSED RECORD: a non-assessed one carries no identity to be consistent
        # about after the trim, so this pin has to be about the population that keeps one. The
        # fixture's assessed row is packaged (E3_TO_E1) as well as present in TargetLicense.Users,
        # so the shared name/dept maps must map it to the same fake name in both places. Two
        # identities for one person would double them in any demo walkthrough reading both surfaces.
        $folder = New-RsPlantedPiiFixtureRun -Folder (Join-Path $TestDrive 'rs-consistent')
        $r = Invoke-RendererDemo -Folder $folder
        $demoPlan = ([regex]::Match($r.Demo, 'const REMPLAN\s*=\s*(\{.*\});').Groups[1].Value | ConvertFrom-Json)
        $pkgUsers = @($demoPlan.Phases | ForEach-Object { $_.Packages } |
            Where-Object { @($_.Tags) -notcontains 'UNASSIGNED_POOL' } |
            ForEach-Object { $_.Users })
        $tlAssessed = @($demoPlan.TargetLicense.Users | Where-Object { $_.Population -eq 'Assessed' })
        @($tlAssessed).Count | Should -BeGreaterThan 0
        $tlUser = $tlAssessed[0]
        $tlUser.Name | Should -Not -BeNullOrEmpty
        # The SAME person on the package side -- matched by the anonymized UPN, because the two
        # surfaces sort independently and a positional [0] on both would be a coincidence, not a
        # contract. Its existence is the assertion: a second character for the same human would
        # leave the cohort's UPN with no package counterpart at all.
        $pkgUser = @($pkgUsers | Where-Object { "$($_.UPN)" -eq "$($tlUser.UPN)" })
        @($pkgUser).Count | Should -Be 1 -Because 'the packaged assessed user shares ONE fake identity across both surfaces'
        $pkgUser[0].Name | Should -Be $tlUser.Name
    }
}

Describe 'Shared formatRec render helpers stay byte-identical across heatmap + remediation dashboard' {
    BeforeAll {
        # Extract a JS function body by name via brace-counting, skipping braces inside
        # strings / regex literals / comments. These helpers contain no division, so a bare
        # '/' is always a regex-literal start.
        function script:Get-JsFunction {
            param([string]$Text, [string]$Name)
            $start = $Text.IndexOf("function $Name(")
            if ($start -lt 0) { return $null }
            $i = $Text.IndexOf('{', $start); if ($i -lt 0) { return $null }
            $depth = 0; $inS = $null; $inLine = $false; $inBlock = $false; $inRegex = $false
            for ($j = $i; $j -lt $Text.Length; $j++) {
                $c = $Text[$j]; $n = if ($j + 1 -lt $Text.Length) { $Text[$j + 1] } else { '' }
                if ($inLine)  { if ($c -eq "`n") { $inLine = $false }; continue }
                if ($inBlock) { if ($c -eq '*' -and $n -eq '/') { $inBlock = $false; $j++ }; continue }
                if ($inRegex) { if ($c -eq '\') { $j++ } elseif ($c -eq '/') { $inRegex = $false }; continue }
                if ($inS)     { if ($c -eq '\') { $j++ } elseif ($c -eq $inS) { $inS = $null }; continue }
                if ($c -eq "'" -or $c -eq '"' -or $c -eq '`') { $inS = $c; continue }
                if ($c -eq '/' -and $n -eq '/') { $inLine = $true; $j++; continue }
                if ($c -eq '/' -and $n -eq '*') { $inBlock = $true; $j++; continue }
                if ($c -eq '/') { $inRegex = $true; continue }
                if ($c -eq '{') { $depth++ }
                elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { return $Text.Substring($start, $j - $start + 1) } }
            }
            return $null
        }
        $script:hmText = Get-Content -Raw "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1"
        $script:rpText = Get-Content -Raw "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1"
    }

    # CLAUDE.md documents cleanBody/extractAmount/styleNotes/getTagLabelStyle/formatRecBody as
    # "byte-identical KEEP-IN-SYNC copies" across both post-processors, but the suite only ever
    # checked substring presence -- a one-sided edit could silently diverge the two renderers.
    # This guard fails the moment they drift. formatRec (the wrapper) is deliberately excluded:
    # its signature legitimately differs -- heatmap formatRec(raw,tags,category) vs remediation
    # formatRec(raw,tags,onlyTags,category).

    It 'formatRec relabels Licensing Compliance Gap recs on Unlicensed CA Scope / Shared Mailbox Compliance' {
        $script:rpText | Should -Match 'formatRec\(formatAssessmentAmounts\(u\.Rec\), recTags, onlyTags, u\.Category\)'
        $fn = Get-JsFunction $script:rpText 'formatRec'
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -Match "const label = \(scopeCats\[category\] && mapped === gapLabel\) \? category : mapped;"
        $fn | Should -Match "'Unlicensed CA Scope':1, 'Shared Mailbox Compliance':1"
    }

    It 'formatRec gap-heading assignment is byte-identical in heatmap and remplan' {
        $pat = 'const label = \(scopeCats\[category\] && mapped === gapLabel\) \? category : mapped;'
        $a = [regex]::Match($script:hmText, $pat).Value
        $b = [regex]::Match($script:rpText, $pat).Value
        $a | Should -Not -BeNullOrEmpty
        $a | Should -BeExactly $b
    }
    It '<fn> is byte-identical in M365-Heatmap.ps1 and M365-RemediationPlan.ps1' -ForEach @(
        @{ fn = 'cleanBody' }, @{ fn = 'extractAmount' }, @{ fn = 'styleNotes' }
        @{ fn = 'getTagLabelStyle' }, @{ fn = 'formatRecBody' }
    ) {
        $a = Get-JsFunction $script:hmText $fn
        $b = Get-JsFunction $script:rpText $fn
        $a | Should -Not -BeNullOrEmpty -Because "$fn must be extractable from M365-Heatmap.ps1"
        $b | Should -Not -BeNullOrEmpty -Because "$fn must be extractable from M365-RemediationPlan.ps1"
        $a | Should -BeExactly $b -Because "$fn is a documented byte-identical KEEP-IN-SYNC copy and has drifted between the two renderers"
    }
}

Describe 'M365-RemediationPlan.ps1 -- formatRecBody advisory sentences render last (run-review item G)' {
    BeforeAll {
        $script:remPlanSource = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1" -Raw
    }

    It 'formatRecBody floats advisory-lead sentences to the end of the bullet list (run-review item G)' {
        # KEEP-IN-SYNC copy: the same conservative advisory-lead partition must ship here.
        # Task C6 (2026-07-25) widened this from the original Consider/Review pair to also
        # recognize the report's own "may be a candidate" vocabulary (the 51-card class from
        # run 20260724_215811) -- still a closed set, deliberately not a broad "contains" heuristic.
        # Fix wave 1 (2026-07-25) added the seventh alternative for 150's "The Cloud PC license
        # may be a candidate..." variant.
        $script:remPlanSource | Should -Match ([regex]::Escape("/^(Consider |Review |The license may be a candidate|The current license may|May be a candidate|Desktop app access may|The Cloud PC license may be a candidate)/"))
        $script:remPlanSource | Should -Match 'advisory'   # the partition comment ships with the code
    }

    It 'partitions normals, advice, then callouts (order bullets -> advice -> callout blocks)' {
        $script:remPlanSource | Should -Match 'var isAdvisory = function'
        $script:remPlanSource | Should -Match 'var isCallout  = function'
        $script:remPlanSource | Should -Match 'normals\.concat\(advice\)\.forEach'
    }
}

Describe 'M365-RemediationPlan.ps1 -- Task C6: advisory-lead vocabulary widened (51-card "may be a candidate" class)' {
    BeforeAll {
        $script:remPlanSrcC6 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1" -Raw
        # Extract the ACTUAL shipped isAdvisory regex source (KEEP-IN-SYNC copy) so these tests
        # exercise the real pattern, not an assumption about it.
        if ($script:remPlanSrcC6 -notmatch 'var isAdvisory = function\(s\)\{ return /(.+?)/\.test\(s\); \};') {
            throw 'Could not locate the isAdvisory regex literal in M365-RemediationPlan.ps1 -- Task C6 tests cannot run'
        }
        $script:isAdvisoryRegexRp = [regex]::new($Matches[1])
    }

    It 'the shipped regex literal is exactly the widened seven-alternative vocabulary' {
        $expected = '/^(Consider |Review |The license may be a candidate|The current license may|May be a candidate|Desktop app access may|The Cloud PC license may be a candidate)/'
        $script:remPlanSrcC6 | Should -Match ([regex]::Escape($expected))
    }

    It '<label>' -ForEach @(
        @{ label = '040/050 "The license may be a candidate for removal or reassignment." floats'; s = 'The license may be a candidate for removal or reassignment.' }
        @{ label = '125/215 "The license may be a candidate for removal." (short form) floats'; s = 'The license may be a candidate for removal.' }
        @{ label = '050 "The current license may warrant further review." floats'; s = 'The current license may warrant further review.' }
        @{ label = '030/040 "May be a candidate for conversion to a shared mailbox..." floats'; s = 'May be a candidate for conversion to a shared mailbox (free under 50 GB, primary SMTP and aliases preserved).' }
        @{ label = '270 "Desktop app access may be worth reviewing for this user." floats'; s = 'Desktop app access may be worth reviewing for this user.' }
        @{ label = '150 exact-match variant "The license may be a candidate for removal or reassignment." (no "Cloud PC" insert) floats'; s = 'The license may be a candidate for removal or reassignment.' }
        @{ label = '150 "The Cloud PC license may be a candidate for removal or reassignment." floats (fix wave 1 -- new seventh alternative)'; s = 'The Cloud PC license may be a candidate for removal or reassignment.' }
        @{ label = 'pre-existing "Consider whether..." still recognized (regression guard)'; s = 'Consider whether this mailbox serves a purpose before acting.' }
        @{ label = 'pre-existing "Review whether..." still recognized (regression guard)'; s = 'Review whether the license can be removed to reduce costs.' }
    ) {
        $script:isAdvisoryRegexRp.IsMatch($s) | Should -BeTrue -Because "'$s' is the report's own suggested-action sentence and must float to the end of the bullet list"
    }

    It '<label>' -ForEach @(
        @{ label = '095 Audio Conferencing -- "may be a candidate" appears mid-sentence, already ends on its own advice, does NOT float'; s = 'Audio Conferencing lets participants join Teams meetings by phone -- with no dial-in usage, this add-on may be a candidate for reclaim.' }
        @{ label = '273 conditional "If this represents the same person..." is a finding/condition, not an advisory lead, does NOT float'; s = 'If this represents the same person (for example a rehire, name change, or a leftover account from a role transition), consolidating to a single account may be worth reviewing.' }
        @{ label = '273 conditional "If the other account is inactive..." same reasoning, does NOT float'; s = 'If the other account is inactive, its license cost may already be flagged separately.' }
        @{ label = 'Near-miss lead "Desktop app access and Plan 2 features may not be needed..." -- different phrase (words inserted before "may"), does NOT float (255 emitted this until PR S4 dropped it as a restatement; kept here as the near-miss the closed isAdvisory set must keep rejecting)'; s = 'Desktop app access and Plan 2 features may not be needed for this user.' }
        @{ label = '050 "The current license (X/mo) may be oversized..." -- parenthetical breaks the literal lead, compound sentence already ends on its own advice, does NOT float'; s = 'The current license (X/mo) may be oversized -- consider replacing with Office 365 E1 (Y/mo) for basic web/mobile access.' }
    ) {
        $script:isAdvisoryRegexRp.IsMatch($s) | Should -BeFalse -Because "'$s' is a finding/explanatory sentence, not a suggested-action lead -- wrongly floating it would tear it out of context"
    }
}

Describe 'M365-RemediationPlan.ps1 -- self-hosted font embedding (task B5: mechanism + CDN fallback)' {
    BeforeAll {
        # $PSScriptRoot inside the INVOKED M365-RemediationPlan.ps1 resolves to the script's own
        # directory (postprocess/) -- not this test file's directory -- since the generator
        # is dot-run via `& $script:scriptPath`, and it takes the repo root from the parent of
        # that directory: modules, data, remediation\RemediationActions.json and assets/fonts all
        # come from there. The fallback test reads the shipped state of the repository's own
        # assets/fonts (absent) and writes nothing.
        $script:repoRoot    = Split-Path (Split-Path $script:scriptPath -Parent) -Parent
        $script:repoFontDir = Join-Path $script:repoRoot 'assets' 'fonts'
        # The embed test needs font files in assets/fonts. It used to create them in the REPOSITORY's
        # assets/fonts and remove them in a `finally`; while that directory existed, a test running in
        # another shard process that lists assets/ (DocxBrand's "leaves the owner's configuration
        # alone" snapshot) saw it and failed, and on a checkout without assets/ the test left an
        # empty assets/ behind. So it runs a copy of the generator from a repository root of its own
        # under $TestDrive -- the script, the modules, the data and the actions file it loads, copied
        # from the tree under test -- and writes its font files there (HeatmapHtml's font test does the same).
        # The copy runs in a CHILD pwsh: in this process its modules would load a second TargetLicense
        # (RemediationEngine imports it from its own folder) beside the repository's, and any later test
        # file in the same shard process that enters the module's scope fails on the duplicate name.
        $script:fontRoot = Join-Path $TestDrive 'font-root'
        New-Item -ItemType Directory -Path (Join-Path $script:fontRoot 'postprocess') -Force | Out-Null
        New-Item -ItemType Directory -Path (Join-Path $script:fontRoot 'remediation') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:fontRoot 'modules') -Recurse -ErrorAction Stop
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'data') -Destination (Join-Path $script:fontRoot 'data') -Recurse -ErrorAction Stop
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'remediation\RemediationActions.json') -Destination (Join-Path $script:fontRoot 'remediation') -ErrorAction Stop
        Copy-Item -LiteralPath $script:scriptPath -Destination (Join-Path $script:fontRoot 'postprocess') -ErrorAction Stop
        $script:fontRootScript  = Join-Path $script:fontRoot 'postprocess\M365-RemediationPlan.ps1'
        $script:fontRootFontDir = Join-Path $script:fontRoot 'assets' 'fonts'
    }

    It 'Ships today''s CDN fallback -- Google Fonts `<link> + permissive CSP -- when assets/fonts is absent (the shipped state on this branch)' {
        Test-Path $script:repoFontDir | Should -BeFalse -Because 'assets/fonts must not exist on this branch (PR B ships the mechanism, not font binaries); if this fails, the fallback premise no longer holds'
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'font-fallback')
        $html = Invoke-Renderer -Folder $folder
        $html | Should -Match ([regex]::Escape('<link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;600;700&family=Sora:wght@400;600;700;800&display=swap" rel="stylesheet">'))
        $html | Should -Match ([regex]::Escape("style-src 'unsafe-inline' https://fonts.googleapis.com data:"))
        $html | Should -Match ([regex]::Escape("font-src 'self' data: https://fonts.gstatic.com"))
        $html | Should -Not -Match '@font-face'
    }

    It 'Embeds @font-face data: URIs and tightens the CSP once matching files exist in assets/fonts (dormant mechanism activating)' {
        # The copy is the generator under test, byte for byte, and its root is the scratch one.
        (Get-FileHash -LiteralPath $script:fontRootScript -Algorithm SHA256).Hash | Should -BeExactly (Get-FileHash -LiteralPath $script:scriptPath -Algorithm SHA256).Hash
        $script:fontRootFontDir.StartsWith($TestDrive, [System.StringComparison]::OrdinalIgnoreCase) | Should -BeTrue -Because 'the font files go under $TestDrive, never into the repository'
        New-Item -ItemType Directory -Path $script:fontRootFontDir -Force | Out-Null
        try {
            $bytesA = [byte[]](1..16)
            $bytesB = [byte[]](200..215)
            # Two candidates for the SAME slot (Sora weight 400) prove the -First 1 pick is
            # deterministic (alphabetically-first "v13" wins over "v27"), not filesystem-order
            # dependent.
            [IO.File]::WriteAllBytes((Join-Path $script:fontRootFontDir 'sora-v27-latin-regular.woff2'), $bytesA)
            [IO.File]::WriteAllBytes((Join-Path $script:fontRootFontDir 'sora-v13-latin-regular.woff2'), $bytesB)
            foreach ($f in @(
                'sora-v27-latin-600.woff2', 'sora-v27-latin-700.woff2', 'sora-v27-latin-800.woff2',
                'jetbrains-mono-v13-latin-regular.woff2', 'jetbrains-mono-v13-latin-500.woff2',
                'jetbrains-mono-v13-latin-600.woff2', 'jetbrains-mono-v13-latin-700.woff2'
            )) {
                [IO.File]::WriteAllBytes((Join-Path $script:fontRootFontDir $f), $bytesA)
            }

            $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'font-embed')
            & pwsh -NoProfile -NonInteractive -File $script:fontRootScript -OutputFolder $folder -TenantName 'Contoso & Co' *> $null
            $LASTEXITCODE | Should -Be 0 -Because 'the generator copy ran to the end in its child process'
            @(Get-Module | Where-Object { $_.Path -and $_.Path.StartsWith($script:fontRoot, [System.StringComparison]::OrdinalIgnoreCase) }).Count | Should -Be 0 -Because 'no module of the scratch root is loaded in this test session'
            $htmlFile = Get-ChildItem $folder -Filter 'M365_RemediationPlan_*.html' | Where-Object { $_.Name -notlike '*_DEMO.html' } | Select-Object -First 1
            $htmlFile | Should -Not -BeNullOrEmpty -Because 'the generator copy wrote its HTML'
            $html = Get-Content $htmlFile.FullName -Raw

            $html | Should -Not -Match 'fonts\.googleapis\.com' -Because 'the CDN link must be replaced entirely once fonts are embedded'
            $html | Should -Not -Match 'fonts\.gstatic\.com'     -Because 'the font-src CDN origin must be dropped once fonts are embedded'

            $expectedSora400 = "@font-face{font-family:'Sora';font-style:normal;font-weight:400;font-display:swap;src:url(data:font/woff2;base64,$([Convert]::ToBase64String($bytesB))) format('woff2')}"
            $html | Should -Match ([regex]::Escape($expectedSora400)) -Because 'the alphabetically-first matching file (v13) must win deterministically over v27'

            $expectedJbm700Prefix = "@font-face{font-family:'JetBrains Mono';font-style:normal;font-weight:700;font-display:swap;src:url(data:font/woff2;base64,"
            $html | Should -Match ([regex]::Escape($expectedJbm700Prefix))

            $html | Should -Match ([regex]::Escape("style-src 'unsafe-inline' data:"))
            $html | Should -Match ([regex]::Escape("font-src 'self' data:"))
        } finally {
            Remove-Item -LiteralPath $script:fontRootFontDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        Test-Path $script:repoFontDir | Should -BeFalse -Because 'the repository''s assets/fonts is never created: the font files lived in the scratch root'
    }
}

Describe 'M365-RemediationPlan.ps1 -- License Right-Sizing card, aggregate wiring' {
    BeforeAll {
        $script:htmlRs = Invoke-Renderer -Folder (New-RightsizingFixtureRun -Folder (Join-Path $TestDrive 'rs-agg'))
        $m = [regex]::Match($script:htmlRs, 'const REMPLAN\s*=\s*(\{.*\});')
        $script:tlPlan = ($m.Groups[1].Value | ConvertFrom-Json).TargetLicense
        # The right-sizing renderers' OWN source -- the shared model builder, the tile face and
        # the modal that carries the candidates. Every "does the page say X" assertion below is a
        # source assertion by necessity: both surfaces are built client-side (the tile into the
        # phase grid, the table into the modal), so the shipped file contains the renderers and
        # never their output. Isolating the functions is what stops those assertions passing on a
        # literal that happens to sit elsewhere in the page (the payload carries the disclaimer
        # verbatim).
        $script:rsFn = @(
            [regex]::Match($script:htmlRs, 'function rsModel\(\)[\s\S]*?\n\}').Value
            [regex]::Match($script:htmlRs, 'function renderRightsizingModal\(\)[\s\S]*?\n\}').Value
        ) -join "`n"
        $script:rsTileFn = [regex]::Match($script:htmlRs, 'function rsTileHtml\([\s\S]*?\n\}').Value
        # Second fixture: supplies the excluded / not-assessed / correctly-sized cohorts the
        # pure-assessed one cannot, so the prose-mapping pins below are provably non-vacuous
        # (the internal tokens they must never render really are in the payload).
        $htmlCo = Invoke-Renderer -Folder (New-RightsizingCohortFixtureRun -Folder (Join-Path $TestDrive 'rs-cohort'))
        $mc = [regex]::Match($htmlCo, 'const REMPLAN\s*=\s*(\{.*\});')
        $script:tlCohort = ($mc.Groups[1].Value | ConvertFrom-Json).TargetLicense
    }

    It 'Carries a populated TargetLicense aggregate in the REMPLAN payload' {
        $script:tlPlan | Should -Not -BeNullOrEmpty
        $script:tlPlan.MoneyBasis | Should -Be 'BaseLicenseOnly'
        [int]$script:tlPlan.AssessedCount | Should -BeGreaterThan 0 -Because 'the fixture must produce assessed users or the tab has nothing to sell'
        @($script:tlPlan.MixRows).Count | Should -BeGreaterThan 0
    }

    It 'Reconciles X - Y = C + A to the cent with every term >= 0 (contract invariant)' {
        $diff = [math]::Abs([double]$script:tlPlan.OpportunityAnnualEUR - ([double]$script:tlPlan.CommittedAnnualEUR + [double]$script:tlPlan.AdditionalAnnualEUR))
        $diff | Should -BeLessThan 0.01
        [double]$script:tlPlan.CurrentBaseAnnualEUR | Should -BeGreaterOrEqual 0
        [double]$script:tlPlan.TargetBaseAnnualEUR  | Should -BeGreaterOrEqual 0
        [double]$script:tlPlan.CommittedAnnualEUR   | Should -BeGreaterOrEqual 0
        [double]$script:tlPlan.AdditionalAnnualEUR  | Should -BeGreaterOrEqual 0
        # non-vacuity: both sides of the split carry money, so a renderer that dropped one
        # term would change the sentence rather than silently reconcile 0 = 0 + 0.
        [double]$script:tlPlan.CommittedAnnualEUR  | Should -BeGreaterThan 0
        [double]$script:tlPlan.AdditionalAnnualEUR | Should -BeGreaterThan 0
    }

    It 'Reads every figure the tile and its modal state off the aggregate, never re-derived client-side' {
        # The five numbers -- headline opportunity, already-packaged total, validated count, held
        # count, and the tile face's Additional -- all come from the engine. Re-deriving any of
        # them in the browser is how two surfaces of the same run start disagreeing (and Committed
        # in particular is a SLICE-level total that a per-user sum would overstate).
        $script:rsFn | Should -BeLike '*OpportunityAnnualEUR*'
        $script:rsFn | Should -BeLike '*CommittedAnnualEUR*'
        $script:rsFn | Should -BeLike '*AdditionalAnnualEUR*'
        $script:rsFn | Should -BeLike '*CorrectlySizedCount*'
        $script:rsFn | Should -BeLike '*BlockedCount*'
        $script:rsFn | Should -BeLike '*DependencyHeldCount*'
        $script:rsFn | Should -BeLike '*OffsetByComplianceCount*'
        $script:rsFn | Should -BeLike '*MixRows*'
        # ... and the withdrawn tab's aggregate machinery is gone with it: no X->Y KPI pair,
        # no mix table, no per-cohort narrative fields.
        $script:rsFn | Should -Not -BeLike '*CurrentBaseAnnualEUR*'
        $script:rsFn | Should -Not -BeLike '*TargetBaseAnnualEUR*'
        $script:rsFn | Should -Not -BeLike '*ExcludedBuckets*'
        $script:rsFn | Should -Not -BeLike '*NotAssessedBuckets*'
        $script:rsFn | Should -Not -BeLike '*PriceUnconfirmed*'
        # The tile face reads ONE aggregate field and derives nothing: it takes the model's
        # already-read `additional`, so it cannot start quoting a different total than the
        # modal's footnote reconciles against.
        $script:rsTileFn | Should -Match 'fmtEur\(m\.additional\)'
        $script:rsTileFn | Should -Not -Match 'REMPLAN|tl\.'
    }

    It 'Keeps the five-state partition true of the cohort the card summarises' {
        # The card states two numbers -- validated, and held -- and "held" is the sum of the three
        # non-validated stay states. That is only a complete account of the non-movers because the
        # engine partitions the assessed population five ways. Asserted against the MULTI-COHORT
        # fixture, through the SHIPPED payload rather than trusted from the module's own tests: if
        # a sixth state ever appears, this card silently stops adding up and this pin says so.
        [int]$script:tlCohort.BlockedCount        | Should -BeGreaterThan 0
        [int]$script:tlCohort.CorrectlySizedCount | Should -BeGreaterThan 0
        $movers = 0; foreach ($r in @($script:tlCohort.MixRows)) { $movers += [int]$r.MoverCount }
        ($movers + [int]$script:tlCohort.CorrectlySizedCount + [int]$script:tlCohort.BlockedCount +
            [int]$script:tlCohort.DependencyHeldCount +
            [int]$script:tlCohort.OffsetByComplianceCount) | Should -Be ([int]$script:tlCohort.AssessedCount)
    }

    It 'Counts the movers the same way the engine does (per-user axes == MixRows MoverCount)' {
        # THE ARITHMETIC THE CARD RESTS ON. Its shortlist is built per-user from the three target
        # axes; its fallback count is the engine's own MoverCount sum. The two must agree, or the
        # heading and the table disagree about how many candidates there are. Verified on the
        # reference run (19 == 19) and pinned here through the shipped payload.
        $rsMoved = @($script:tlCohort.Users | Where-Object {
            $_.Population -eq 'Assessed' -and (
                "$($_.TargetBaseSku)" -ne "$($_.CurrentBaseSku)" -or
                "$($_.TargetTier)"    -ne "$($_.CurrentTier)"    -or
                "$($_.TargetTeams)"   -ne "$($_.CurrentTeams)")
        })
        $mixMovers = 0; foreach ($r in @($script:tlCohort.MixRows)) { $mixMovers += [int]$r.MoverCount }
        @($rsMoved).Count | Should -Be $mixMovers
        $mixMovers | Should -BeGreaterThan 0 -Because 'a zero-mover fixture makes this pin vacuous'
    }

    It 'Never lets a blocked row into the shortlist: no axis moves, no delta booked' {
        # THE UNSTATED ASSUMPTION behind the card's two-number summary. Movers and held are
        # presented as disjoint populations, and they are read independently -- movers from the
        # three axes, held from the Blocked/DependencyHeld/Offset flags. A blocked row that moved
        # an axis would be counted in BOTH and would book a delta for a change the model refused
        # to make. It holds BY CONSTRUCTION today (the Blocked branch returns before touching any
        # of those fields), which is exactly why a later edit could break it silently.
        $blocked = @($script:tlCohort.Users | Where-Object { $_.Blocked })
        @($blocked).Count | Should -BeGreaterThan 0 -Because 'the cohort fixture carries a litigation-hold row -- without one this pin is vacuous'
        foreach ($u in $blocked) {
            "$($u.TargetBaseSku)" | Should -Be "$($u.CurrentBaseSku)"
            "$($u.TargetTier)"    | Should -Be "$($u.CurrentTier)"
            "$($u.TargetTeams)"   | Should -Be "$($u.CurrentTeams)"
            [double]$u.DeltaBaseAnnualEUR | Should -Be 0
        }
    }

    It 'Keeps the friendly-name lookup honest: payload-sourced, total, never a second SKU table' {
        # Non-vacuity: MixRows really is where the friendly names live, and the per-user records
        # really do carry bare partnumbers -- which is why the card needs the lookup at all.
        @($script:tlPlan.MixRows)[0].TargetSkuFriendly | Should -Not -BeNullOrEmpty
        @($script:tlPlan.MixRows)[0].TargetSku         | Should -Not -BeNullOrEmpty
        # The lookup itself is file-scope (the per-user modal renders the same two stacks and
        # shares it); rsModel owns the BUILD, off MixRows and nothing else.
        $script:rsFn   | Should -Match '_rsFriendly\[k\] = String\(r\.TargetSkuFriendly\)'
        $script:rsFn   | Should -Match 'asArray\(tl\.MixRows\)'
        $script:htmlRs | Should -Match 'hasOwnProperty\.call\(_rsFriendly, k\)'
        # TOTAL: an unlisted rung returns its own partnumber -- vaguer, never wrong, and never
        # the literal "undefined" in a customer cell.
        $script:htmlRs | Should -Match '_rsFriendly\[k\] : k'
    }
}

# ---- The per-user EVIDENCE view (the one thing that survived the withdrawn tab) -------
# SOURCE-INVARIANT by necessity, exactly like the Describe above: every right-sizing surface is
# built client-side (the tile into the phase grid, the candidates table into the modal), so the
# shipped file carries the renderers and never their output.
# The RUNTIME behaviour of the same code -- against a payload that actually carries
# TargetLicense.Users -- is proved separately by the node harness Describe below, over states a
# small fixture cannot produce.
Describe 'M365-RemediationPlan.ps1 -- License Right-Sizing per-user evidence view' {
    BeforeAll {
        $script:htmlDd = Invoke-Renderer -Folder (New-RightsizingFixtureRun -Folder (Join-Path $TestDrive 'rs-drill'))
        $script:rsFnDd    = [regex]::Match($script:htmlDd, 'function renderRightsizingModal\(\)[\s\S]*?\n\}').Value
        $script:modalFnDd = [regex]::Match($script:htmlDd, 'function showRightsizingUserModal\([\s\S]*?\n\}').Value
        $script:chipFnDd  = [regex]::Match($script:htmlDd, 'function rsBucketChip\([\s\S]*?\n\}').Value
        $script:moveFnDd  = [regex]::Match($script:htmlDd, 'function rsIsTargetMove\([\s\S]*?\n\}').Value
        $script:teamsFnDd = [regex]::Match($script:htmlDd, 'function rsTeamsProse\([\s\S]*?\n\}').Value
        $script:tierFnDd  = [regex]::Match($script:htmlDd, 'function rsTierProse\([\s\S]*?\n\}').Value
        $script:codeFnDd  = [regex]::Match($script:htmlDd, 'function rsBlockCodeProse\([\s\S]*?\n\}').Value
        $md = [regex]::Match($script:htmlDd, 'const REMPLAN\s*=\s*(\{.*\});')
        $script:tlDd = ($md.Groups[1].Value | ConvertFrom-Json).TargetLicense
    }

    It 'Ships the evidence modal: current stack -> target stack -> delta -> evidence -> status chip' {
        $script:htmlDd | Should -BeLike '*function showRightsizingUserModal*'
        $script:htmlDd | Should -BeLike '*function rsBucketChip*'
        # current + target STACK (base + retained add-ons), never "recommended stack"
        $script:modalFnDd | Should -BeLike '*TargetStack*'
        $script:modalFnDd | Should -BeLike '*RetainedAddOns*'
        $script:modalFnDd | Should -BeLike '*Evidence*'
        $script:modalFnDd | Should -BeLike '*DeltaBaseAnnualEUR*'
        # both innerHTML splice sites -- a modal that builds a string and never mounts it is
        # invisible, and one that never opens the overlay renders behind a closed dialog
        $script:modalFnDd | Should -Match "getElementById\('modal-content'\)\.innerHTML = h"
        $script:modalFnDd | Should -Match "getElementById\('modal-root'\)\.classList\.add\('open'\)"
        # Committed / Additional / validated / blocked / neutral chips
        foreach ($c in @('chip-committed', 'chip-additional', 'chip-validated', 'chip-blocked', 'chip-neutral')) {
            $script:chipFnDd | Should -BeLike "*$c*" -Because "$c is one of the five drill-down status chips"
            $script:htmlDd   | Should -BeLike "*.$c{*" -Because "$c needs a style rule or the chip renders unstyled"
        }
    }

    It 'Delegates candidate-row clicks on the stable #modal-content parent by index only' {
        # Since the tile fold the candidates table lives INSIDE the modal, so its rows are routed
        # by the existing #modal-content listener rather than by a mount of their own. Both tables
        # in there mark their rows .u-row, so the discriminator is the index ATTRIBUTE -- and the
        # right-sizing branch has to be reached BEFORE the package one, or a candidate row would
        # fall through to showUserModal and open nothing.
        $script:htmlDd | Should -Match "getElementById\('modal-content'\)\.addEventListener\('click'"
        $script:htmlDd | Should -BeLike '*_rsUsers*'
        $script:htmlDd | Should -Match "closest\('tr\[data-tl\]'\)"
        $script:htmlDd | Should -Match "showRightsizingUserModal\(parseInt\(rsRow\.getAttribute\('data-tl'\), 10\)\)"
        $script:htmlDd | Should -Match "closest\('tr\[data-tl\]'\)[\s\S]{0,260}?closest\('tr\.u-row'\)"
        # The retired standalone mount and its listener are gone.
        $script:htmlDd | Should -Not -Match "getElementById\('rightsizing'\)"
        $script:htmlDd | Should -Not -Match 'id="rightsizing"'
    }

    It 'Gives the evidence view a way back to the candidates list' {
        # It is reached from inside a modal now, not from a mounted card, so without a Back link
        # the only exit was closing the dialog outright -- and the package user-detail view it
        # sits beside has had one all along. Same [data-back] hook, routed by _rsModalActive.
        $script:modalFnDd | Should -Match 'data-back="1"'
        $script:modalFnDd | Should -Match 'Back to License Right-Sizing'
        $script:htmlDd    | Should -Match '_rsModalActive && isModalOpen\(\)'
        $script:htmlDd    | Should -Match '_rsModalActive[\s\S]{0,80}?renderRightsizingModal\(\)'
    }

    It 'Surfaces the accuracy-fold blocked state: chip + every firing code + the lowest supported target' {
        $script:htmlDd    | Should -BeLike '*chip-blocked*'
        $script:chipFnDd  | Should -BeLike '*held for review*'
        $script:modalFnDd | Should -BeLike '*BlockCodes*'
        $script:modalFnDd | Should -BeLike '*FloorTier*'
        # EVERY code, not just the first/last one (E2) -- the join is the pin. The joined values are
        # rsBlockCodeProse OUTPUT, not the raw tokens: the fold used to print "HOLD_OR_ARCHIVE,
        # MAILBOX_QUOTA" verbatim at a customer, and a model-internal token is not a finding anyone
        # can act on. De-duplicated because two unrecognised codes share the generic clause.
        $script:modalFnDd | Should -Match 'rsCodeProse\.join'
        $script:modalFnDd | Should -Match 'rsBlockCodeProse\(c\)'
        $script:modalFnDd | Should -Not -Match "escHtml\(codes\.join"
        $script:modalFnDd | Should -Match 'asArray\(u\.BlockCodes\)'
        # ... and an EMPTY code list is never turned into a clean bill. "Reason can be non-empty
        # on a no-change row" is the T2b contract's other half: the block simply does not render.
        $script:modalFnDd | Should -Not -Match '(?i)no (known )?(risks|blockers|issues)'
        $script:modalFnDd | Should -Not -Match '(?i)nothing (is )?blocking'
        # The non-blocked arm states ONLY that codes were recorded and points at the evidence. Its
        # first draft added "the base above still stands" -- an all-clear the codes cannot support:
        # a TEAMS_ADDON_DEPENDENCY row is one whose base was PINNED, not one that was cleared.
        $script:modalFnDd | Should -Not -Match '(?i)still stands'
        $script:modalFnDd | Should -Match '(?i)recorded'
    }

    It 'Chips a dependency-forced stay as its own state, never as validated (T3-26 ruling)' {
        # The engine now separates them; the chip must not put them back together. Order matters:
        # the DependencyHeld arm sits ABOVE CorrectlySized, so a row carrying both (a model
        # regression) can only ever fall to the more cautious label.
        $script:chipFnDd | Should -Match 'u\.DependencyHeld'
        $script:chipFnDd | Should -Match 'held by dependency'
        $script:chipFnDd | Should -Not -Match "DependencyHeld[^\n]*chip-validated"
        # ordering pinned on the CODE, not on bare names (the surrounding comment names both)
        $script:chipFnDd.IndexOf('u.DependencyHeld') | Should -BeGreaterThan -1
        $script:chipFnDd.IndexOf('u.DependencyHeld') | Should -BeLessThan $script:chipFnDd.IndexOf('u.CorrectlySized')
    }

    It 'Renders the Review confidence marker ONLY where the target actually differs (T2b hard contract)' {
        # A same-tier entitlement disclosure (A2 class, 105-TeamsPhone population) sets
        # Review = true BY DESIGN on a row that is not moving at all. Printing "Review" there
        # asks the reader to review a change nobody proposed.
        $script:moveFnDd | Should -Not -BeNullOrEmpty
        # all THREE axes -- partnumber OR ladder tier OR Teams position
        $script:moveFnDd | Should -Match 'TargetBaseSku'
        $script:moveFnDd | Should -Match 'CurrentBaseSku'
        $script:moveFnDd | Should -Match 'TargetTier'
        $script:moveFnDd | Should -Match 'CurrentTier'
        $script:moveFnDd | Should -Match 'TargetTeams'
        $script:moveFnDd | Should -Match 'CurrentTeams'
        # the gate itself, at the confidence splice
        $script:modalFnDd | Should -Match "conf !== 'Review' \|\| isMove"
        $script:modalFnDd | Should -Match 'showConf \?'
    }

    It 'Reuses the tab vocabulary mappers rather than duplicating them (Teams + tier tokens)' {
        # ONE declaration each in the whole file -- a second copy is the duplication the
        # contract bans, and two copies drift.
        ([regex]::Matches($script:htmlDd, 'function rsTeamsProse\(')).Count | Should -Be 1
        ([regex]::Matches($script:htmlDd, 'function rsTierProse\(')).Count  | Should -Be 1
        # the modal speaks prose, never the raw token -- escaped OR bare
        $script:modalFnDd | Should -Match 'rsTierProse\(u\.CurrentTier\)'
        $script:modalFnDd | Should -Match 'rsTierProse\(u\.TargetTier\)'
        $script:modalFnDd | Should -Match 'rsTeamsProse\(u\.CurrentTeams\)'
        $script:modalFnDd | Should -Match 'rsTeamsProse\(u\.TargetTeams\)'
        $script:modalFnDd | Should -Not -Match 'escHtml\(\s*u\.(Current|Target)(Tier|Teams)'
        $script:modalFnDd | Should -Not -Match '\+\s*u\.(Current|Target)(Tier|Teams)'
        # FloorTier is a ladder token too, so it goes through the same mapper
        $script:modalFnDd | Should -Match 'rsTierProse\(u\.FloorTier\)'
        $script:modalFnDd | Should -Not -Match 'escHtml\(\s*u\.FloorTier'
    }

    It 'Speaks the same friendly SKU names the card does, on BOTH stacks (never raw partnumbers)' {
        # The card's table resolves rungs through rsSkuName; this modal opens FROM that table and
        # used to print the partnumbers underneath -- "ENTERPRISEPACK -> Office_365_F3_EEA_(no_Teams)"
        # against a row that had just said "Office 365 E3 -> Office 365 F3 EEA (no Teams)". Learn's
        # friendly names are the only customer-visible SKU naming in this repo, and one surface
        # keeping the internal spelling is the drift a single mapper exists to prevent.
        $script:modalFnDd | Should -Match 'rsSkuName\(u\.CurrentBaseSku\)'
        $script:modalFnDd | Should -Match 'asArray\(u\.TargetStack\)\.map\(rsSkuName\)'
        $script:modalFnDd | Should -Match 'asArray\(u\.RetainedAddOns\)\.map\(rsSkuName\)'
        # the raw-partnumber splices this replaced must not come back on either side
        $script:modalFnDd | Should -Not -Match 'asArray\(u\.TargetStack\)\.map\(String\)'
        $script:modalFnDd | Should -Not -Match 'asArray\(u\.RetainedAddOns\)\.map\(String\)'
        $script:modalFnDd | Should -Not -Match ([regex]::Escape("String(u.CurrentBaseSku || '')"))
        # ONE declaration in the whole file, shared by the table and this modal -- the same
        # contract the three prose mappers above are held to.
        ([regex]::Matches($script:htmlDd, 'function rsSkuName\(')).Count | Should -Be 1
        # ... and it is still escaped here: friendly names come from the payload like any other field
        $script:modalFnDd | Should -Match 'escHtml\('
    }

    It 'Carries the per-user cohort in the payload, and keeps the honest branch for one that does not' {
        # The strip that kept Users[] out of both emitted files went at T3 Task 27 (both demo
        # paths now anonymize the cohort), so the shipped payload DOES carry per-user rows --
        # which is what makes every assertion in this Describe about live output rather than
        # dormant code.
        $script:tlDd | Should -Not -BeNullOrEmpty
        [int]$script:tlDd.AssessedCount | Should -BeGreaterThan 0
        $script:tlDd.PSObject.Properties.Name | Should -Contain 'Users'
        @($script:tlDd.Users | Where-Object { $_.Population -eq 'Assessed' }).Count |
            Should -BeGreaterThan 0 -Because 'the card shortlists the assessed cohort, so an empty one would leave this view dormant in practice'
        # The renderer still refuses to fall silent on a payload that carries no cohort at all:
        # silence reads as "there is no detail behind these figures", a different claim.
        $script:rsFnDd | Should -Match 'not carried in the report payload'
    }

    It 'Describes Committed / Additional as package status, never as the user total' {
        # The modal states it in full, because it is a standalone view where a bare "Committed"
        # invites exactly the reading the contract forbids. Keyed off the CHIP so the note can
        # never describe a status another arm won.
        $script:modalFnDd | Should -Match 'base move this plan already packages'
        $script:modalFnDd | Should -Match 'beyond the plan packages'
        $script:modalFnDd | Should -Match "chip\.indexOf\('chip-committed'\)"
        $script:modalFnDd | Should -Match "chip\.indexOf\('chip-additional'\)"
        $script:modalFnDd | Should -Not -Match '(?i)all (of the )?(euros|savings) (the|this) plan'
        $script:modalFnDd | Should -Not -Match '(?i)total savings for this user'
    }

    It 'Escapes every payload-derived string the evidence view splices (XSS contract)' {
        $script:modalFnDd | Should -Match 'escHtml\(u\.Evidence\)'
        # Confidence is normalised into `conf` first (the Review gate reads it), then escaped
        $script:modalFnDd | Should -Match 'conf = String\(u\.Confidence'
        $script:modalFnDd | Should -Match 'escHtml\(conf\)'
        # the two stack strings are escaped where they are BUILT (they are joins of many fields)
        $script:modalFnDd | Should -Match 'var cur = escHtml\('
        $script:modalFnDd | Should -Match 'var tgt = escHtml\('
    }

    It 'Uses target terminology only in the evidence modal (source-invariant, contract 1.2)' {
        $script:modalFnDd | Should -BeLike '*target stack*'
        # ASCII + advisory sweep over EVERY function the right-sizing surface added, the
        # vocabulary mappers included -- they emit customer prose and were outside the earlier
        # sweep entirely.
        $script:teamsFnDd | Should -Not -BeNullOrEmpty
        $script:tierFnDd  | Should -Not -BeNullOrEmpty
        $script:codeFnDd  | Should -Not -BeNullOrEmpty
        foreach ($fn in @($script:modalFnDd, $script:chipFnDd, $script:moveFnDd, $script:teamsFnDd, $script:tierFnDd, $script:codeFnDd)) {
            $fn | Should -Not -Match '[^\x00-\x7F]'
            $fn | Should -Not -Match '(?i)recommend'
            $fn | Should -Not -Match '(?i)licence'
            $fn | Should -Not -Match '(?i)\bdowngrade to\b'
            $fn | Should -Not -Match '(?i)\byou should\b'
        }
    }

    It 'Turns every accuracy-fold code into customer prose through ONE total mapper (item 8)' {
        # Same contract as rsTeamsProse / rsTierProse: a model-internal token is not a finding
        # anyone can act on, and one mapper is what stops a second copy of the vocabulary drifting.
        ([regex]::Matches($script:htmlDd, 'function rsBlockCodeProse\(')).Count | Should -Be 1
        # TOTAL: an unrecognised code returns a generic CLAUSE, never the token. Pinned as the
        # fallback EXPRESSION -- a literal grep for the phrase would pass with no fallback wired.
        $script:codeFnDd | Should -Match "hasOwnProperty\.call\(m, k\) \? m\[k\] : 'a condition was recorded"
        # Every code the model can emit has an entry: a code that falls through to the generic
        # clause is a code whose real cause the reader never learns. Kept in lockstep with
        # Get-TargetLicenseBlockers' own $codes.Add sites in modules/TargetLicense.psm1.
        foreach ($code in @('UNMEASURED_SOURCE', 'LITIGATION_HOLD', 'EDISCOVERY_HOLD', 'RETENTION_HOLD',
                            'HOLD_EXCLUSION_ONLY', 'HOLD_UNESTABLISHED', 'ARCHIVE_PRESENT', 'MAILBOX_QUOTA',
                            'TEAMS_ADDON_DEPENDENCY', 'VDI_OR_CLOUD_PC', 'TEAMS_DESKTOP_CLIENT',
                            'INTUNE_ENTITLEMENT', 'RISK_CA_P2', 'AVD_RIGHTS', 'FRONTLINE_HELD', 'SHARED_ACTIVATION')) {
            $script:codeFnDd | Should -Match "'$code':" -Because "$code is emitted by modules/TargetLicense.psm1 and would otherwise reach the reader as the generic clause"
        }
        # The returns are CLAUSES, so a caller can write "N held because " + prose and get a
        # sentence -- and they are literals, which is why both call sites splice them unescaped.
        $script:codeFnDd | Should -Not -Match '(?i)\breturn c\b|return String\(c'
    }

    It 'Guards missing fields so a trimmed row can never read as a move (no literal "undefined")' {
        # The modal coerces every field it reads (String(x || ''), asArray, escHtml's null guard).
        # The same guard keeps rsIsTargetMove from reading absent-vs-present as a move:
        # String(undefined || '') === String('') on both sides is equality, not a change -- which
        # matters more since the card fold, because that predicate now decides membership of the
        # shortlist itself rather than just a "(held at current)" qualifier.
        $script:moveFnDd | Should -Match "String\(u\.TargetBaseSku \|\| ''\)"
        $script:moveFnDd | Should -Match "String\(u\.CurrentTeams \|\| ''\)"
    }

    It 'Falls back to prose, never to a blank, when a blocked row FloorTier is unrecognised (m1)' {
        # rsTierProse is TOTAL and returns '' on an unknown rung, which on a blocked row would print
        # "lowest base still supported:" followed by nothing. The floor of a held row is at worst
        # the base it already holds, so that is what the fallback says. Pinned as the FALLBACK
        # EXPRESSION -- the phrase alone also occurs in the unchanged-stack sentence above, so a
        # bare literal grep would pass with no fallback in place at all.
        $script:modalFnDd | Should -Match "rsTierProse\(u\.FloorTier\) \|\| 'the base it holds today'"
    }

    It 'Resets _rsUsers at the top of the shared model builder (m6)' {
        # Everything re-renders (the ?demo=1 switch repaints the grid); a stale array from a
        # previous payload would leave data-tl indices addressing rows that are no longer on
        # screen. The reset lives in rsModel because BOTH surfaces go through it -- the tile face
        # and the modal -- so the indices the modal hands out can never predate the tile's count.
        $modelFn = [regex]::Match($script:htmlDd, 'function rsModel\(\)[\s\S]*?\n\}').Value
        $modelFn | Should -Match '_rsUsers = \[\];'
        # ... and it is the FIRST thing it does, before the gate that can return null.
        $modelFn | Should -Match '_rsUsers = \[\];[\s\S]{0,200}?if \(!tl \|\|'
    }
}

# ---- The License Right-Sizing TILE (owner call, 2026-08-02) ---------------------------
# Two reductions got here. The second tab shipped in T3/PR #137 was withdrawn first: on the
# reference run it spent a page of cohort machinery (X->Y KPIs, candidate tiles, a ten-rung mix
# table, five cohort paragraphs and a 720-row browse list) on 19 candidate changes worth
# EUR 1,361/yr -- 1.3% of a EUR 108k report -- and the owner's verdict was that it "adds
# complexity and confusion". The full-width card that replaced it inverted that ratio but kept
# the wrong ADDRESS, below the phase grid, where it "sits all the way at the bottom, the customer
# will never see it". So the card's content is now the click-modal of an ACTION TILE in the
# Phase 2 column, built to be indistinguishable from the packages beside it.
#
# SOURCE-INVARIANT by necessity (both surfaces are built client-side -- the tile into the phase
# grid, the candidates table into the modal -- so the shipped file carries the renderers and never
# their output). Runtime proof over payload shapes a CSV fixture cannot produce lives in the node
# harness Describe further down.
Describe 'M365-RemediationPlan.ps1 -- License Right-Sizing tile' {
    BeforeAll {
        $script:htmlCard = Invoke-Renderer -Folder (New-RightsizingFixtureRun -Folder (Join-Path $TestDrive 'rs-card'))
        # The model builder and the modal together carry everything the withdrawn card said; the
        # tile face is its own function so the money assertions on it cannot be satisfied by a
        # literal living in the modal.
        $script:rsCardFn = @(
            [regex]::Match($script:htmlCard, 'function rsModel\(\)[\s\S]*?\n\}').Value
            [regex]::Match($script:htmlCard, 'function renderRightsizingModal\(\)[\s\S]*?\n\}').Value
        ) -join "`n"
        $script:rsTile    = [regex]::Match($script:htmlCard, 'function rsTileHtml\([\s\S]*?\n\}').Value
        $script:rsPhaseFn = [regex]::Match($script:htmlCard, 'function renderPhases\(\)[\s\S]*?\n\}').Value
        $mc = [regex]::Match($script:htmlCard, 'const REMPLAN\s*=\s*(\{.*\});')
        $script:tlCard = ($mc.Groups[1].Value | ConvertFrom-Json).TargetLicense
    }

    It 'Drops the two-tab bar AND the standalone bottom section, and emits the tile into the grid' {
        # The tab bar, its panels and the showTab machinery are GONE -- the plan view is one page.
        $script:htmlCard | Should -Not -Match 'id="tab-bar"'
        $script:htmlCard | Should -Not -Match 'data-tab='
        $script:htmlCard | Should -Not -Match 'function showTab'
        $script:htmlCard | Should -Not -Match 'id="panel-rightsizing"'
        $script:htmlCard | Should -Not -Match 'class="tab-panel"'
        # ... and so is the full-width mount under the grid, with its renderer and its listener:
        # a surviving <div id="rightsizing"> would leave the customer the same unread section.
        $script:htmlCard | Should -Not -Match 'id="rightsizing"'
        $script:htmlCard | Should -Not -Match 'function renderRightsizing\(\)'
        $script:htmlCard | Should -Not -Match '\.rs-card\{'
        # The tile is emitted by renderPhases, into the phase grid the customer actually reads.
        $script:rsPhaseFn | Should -Match 'rsTileHtml\(rsm\)'
        $script:rsTile    | Should -Match 'class="pkg-card rs-tile" data-rs="1"'
        # the plan view's own mounts are untouched
        foreach ($id in @('id="progresstoolbar"', 'id="phases"', 'id="unplanned"')) {
            $script:htmlCard | Should -BeLike "*$id*"
        }
    }

    It 'Puts the tile in the PHASE 2 column, the verify-first one' {
        # Right-sizing candidates are Review confidence by construction, which is exactly what
        # Phase 2 is for ("confirm per user first" -- the guide's own words). Index 1, clamped so
        # a payload with fewer phases than this script emits still has somewhere to put it.
        $script:rsPhaseFn | Should -Match 'Math\.min\(1, phases\.length - 1\)'
        $script:rsPhaseFn | Should -Match '\(pi === rsPhaseIdx\) \? rsTile'
        # ... and an empty Phases array leaves it nowhere to attach rather than throwing.
        $script:rsPhaseFn | Should -Match 'phases\.length \? rsModel\(\) : null'
    }

    It 'Keeps the tile out of every phase subtotal and every header KPI (money integrity)' {
        # THE CONSTRAINT THE WHOLE TILE IS BUILT AROUND. The column subtotal is computed from
        # `pkgs` alone, before the tile is emitted, and the tile is never pushed into that array.
        # The header KPIs read the engine's own Totals, which the base-license view never enters.
        $script:rsPhaseFn | Should -Match 'pkgs\.forEach\(function\(p\) \{\s*\n\s*sav \+= Number\(p\.SavingsEUR\)'
        $script:rsPhaseFn | Should -Not -Match 'sav \+= [^;]*additional'
        $script:rsPhaseFn | Should -Not -Match 'usr \+= [^;]*(rsm|movers)'
        $script:rsPhaseFn | Should -Not -Match 'pkgs\.push|Packages\.push'
        # the subtotal splice is emitted BEFORE the tile can be placed, which is what makes the
        # exclusion structural rather than a matter of the tile happening to be added later
        $script:rsPhaseFn | Should -Match 'class="phase-sub"[\s\S]{0,900}?rsPhaseIdx'
        $kpiFn = [regex]::Match($script:htmlCard, 'function renderKpis\(\)[\s\S]*?\n\}').Value
        $kpiFn | Should -Not -Match 'TargetLicense|rsModel|rsTile|rsProgKeys'
        $kpiFn | Should -Match 'asArray\(ph\.Packages\)\.length'
    }

    It 'States AdditionalAnnualEUR on the face and never the whole opportunity' {
        # MONEY INTEGRITY. Opportunity (EUR 1,361 on the reference run) minus Committed
        # (EUR 824) is what no package in these same columns already books. Every neighbouring
        # tile obeys the single-claimant rule, so a face stating the whole opportunity would sit
        # in a grid a reader adds up -- and double-count the committed part of it. The full
        # figure is still stated once, inside the modal, next to the footnote that explains it.
        $script:rsTile | Should -Match 'fmtEur\(m\.additional\)'
        $script:rsTile | Should -Match ([regex]::Escape('beyond the packaged actions'))
        $script:rsTile | Should -Not -Match 'opp|Opportunity'
        # and the model really does read Additional off the aggregate, not from a row sum
        $script:rsCardFn | Should -Match 'additional: Number\(tl\.AdditionalAnnualEUR \|\| 0\)'
        # non-vacuity: on this fixture the two figures genuinely differ, so a face that quoted
        # the opportunity would be visibly wrong rather than accidentally equal
        [double]$script:tlCard.AdditionalAnnualEUR | Should -BeLessThan ([double]$script:tlCard.OpportunityAnnualEUR)
    }

    It 'Wears the same face as its neighbours: title, amount, chips, progress bar' {
        # Visually indistinguishable from a package card by construction -- SAME classes, SAME
        # order, and the progress bar from the SAME shared builder rather than a look-alike copy.
        foreach ($cls in @('pkg-title', 'pkg-amount', 'pkg-chips', 'chip chip-users')) {
            $script:rsTile | Should -BeLike "*$cls*"
        }
        $script:rsTile | Should -Match ([regex]::Escape("m.count === 1 ? ' candidate change' : ' candidate changes'"))
        # 'confidence: Review' is a constant, not a field read: every candidate here is Review by
        # construction. Styled with the risk-chip class because it carries the same instruction.
        $script:rsTile | Should -Match 'chip chip-risk-medium">confidence: Review'
        $script:rsTile | Should -Match 'progressBarHtml\(progCount\(keys\), keys\.length\)'
        ([regex]::Matches($script:htmlCard, 'function progressBarHtml\(')).Count | Should -Be 1
        $script:htmlCard | Should -Match 'function pkgProgressHtml\(p, isComp\) \{\s*\n\s*var keys = pkgKeys\(p, isComp\);\s*\n\s*return progressBarHtml\('
    }

    It 'Tracks candidate rows in the shared PROGRESS store under their own RS key namespace' {
        # Going through the shared store is what gives the tile the same "X / Y done" bar, and
        # gets demo-mode disable, Export/Import and Reset applied to these rows for free.
        # Collision-free: every package row key is 'P<phase>|<Action>||<upn>' or 'C|<Action>||<upn>',
        # so nothing pkgKeyOf builds can start 'RS|'.
        $script:htmlCard | Should -Match "function rsRowKey\(u\) \{ return 'RS\|' \+ userKeyOf\(u\); \}"
        $script:htmlCard | Should -Match "function pkgKeyOf\(p, isComp\) \{ return \(isComp \? 'C' : 'P'"
        $script:htmlCard | Should -Match 'function rsProgKeys\(\)'
        # the rows really are tickable, under their own attribute (the package path needs a
        # _modalPkg this view deliberately has none of)
        $script:rsCardFn | Should -Match 'data-rs-chk="1"'
        $script:rsCardFn | Should -Match 'progIsDone\(rsRowKey\(u\)\)'
        $script:htmlCard | Should -Match "closest\('\[data-rs-chk\]'\)"
        # ... and the header worklist counts them, so ticking a row moves the overall bar
        $overall = [regex]::Match($script:htmlCard, 'function overallCounts\(\)[\s\S]*?\n\}').Value
        $overall | Should -Match 'rsProgKeys\(\)'
        # money is never touched here -- this is a ROW count
        $overall | Should -Not -Match 'EUR|Savings'
    }

    It 'Routes the tile click before the package branch, and opens the modal' {
        # The tile IS a .pkg-card, so the package branch would match it first and read its absent
        # data-phase as NaN -- opening nothing at all, silently.
        $script:htmlCard | Should -Match "closest\('\[data-rs\]'\)[\s\S]{0,200}?closest\('\.pkg-card'\)"
        $script:htmlCard | Should -Match 'if \(rs\) \{ renderRightsizingModal\(\); return; \}'
        $script:rsCardFn | Should -Match "getElementById\('modal-content'\)\.innerHTML = h"
        $script:rsCardFn | Should -Match "getElementById\('modal-root'\)\.classList\.add\('open'\)"
        # It is NOT a package view: Reset/Import must not try to re-render it as one, and the
        # repaint helper has to answer both views or a bulk change leaves stale ticks on screen.
        $script:rsCardFn | Should -Match '_modalPkg = null; _modalIsComp = false; _rsModalActive = true;'
        $script:htmlCard | Should -Match 'function refreshOpenModal\(\)'
        $script:htmlCard | Should -Match 'if \(_rsModalActive\) \{ renderRightsizingModal\(\); return; \}'
    }

    It 'Gates the whole surface on a present aggregate with AssessedCount > 0' {
        # An old CSV pair produces no aggregate at all. Nothing must then render -- and, RC2
        # class, it must never turn "nothing was assessed" into the cheerful claim that the
        # estate is already right-sized. One gate, in the shared model, so the tile, its progress
        # rows and its modal can never disagree about whether there is anything to say.
        $script:rsCardFn | Should -Match 'Number\(tl\.AssessedCount \|\| 0\)'
        $script:rsCardFn | Should -Match 'if \(!tl \|\| Number\(tl\.AssessedCount \|\| 0\) <= 0\) \{ return null; \}'
        $script:rsTile   | Should -Match 'if \(!m\) return'
        $script:rsCardFn | Should -Not -Match '(?i)already (at or below|right-sized)'
        $script:rsCardFn | Should -Not -Match '(?i)estate is already'
    }

    It 'Draws NO tile at all when nobody is moving' {
        # SHIP POSTURE CHANGE (owner call): the withdrawn card still rendered on a zero-mover run,
        # stating its summary sentence. A tile saying "nothing to do" in a column of actions is
        # noise, so there is no tile -- and the counts still reach the reader through the proposal
        # document, which states them in prose. Gated on BOTH counters, so the mirror case (an
        # aggregate reporting candidates the cohort was trimmed of) still draws one.
        $script:rsCardFn | Should -Match 'if \(rsCount <= 0 && rsMovers\.length === 0\) \{ return null; \}'
    }

    It 'Builds the movers table from the three-axis predicate over the ASSESSED cohort only' {
        # The mover population is the one MixRows' MoverCount sums to (19 on the reference run).
        # It is derived here from the SAME three axes the engine moves independently -- partnumber,
        # ladder tier, Teams position -- via the shared rsIsTargetMove, never from a single flag.
        $script:rsCardFn | Should -Match 'rsIsTargetMove\(u\)'
        $script:rsCardFn | Should -BeLike "*Population === 'Assessed'*"
        $script:rsCardFn | Should -Match 'asArray\(tl\.Users\)'
        ([regex]::Matches($script:htmlCard, 'function rsIsTargetMove\(')).Count | Should -Be 1
        # sorted by delta DESCENDING -- biggest candidate first, the opposite of the withdrawn
        # tab's A->Z browse list, because this table is a shortlist and not a directory
        $script:rsCardFn | Should -Match 'DeltaBaseAnnualEUR \|\| 0\) - Number\(a\.DeltaBaseAnnualEUR'
        # index-only row addressing (no user string in an attribute or a handler)
        $script:rsCardFn | Should -BeLike '*data-tl="'' + i + ''"*'
        $script:rsCardFn | Should -Match 'class="u-row'
        # SPLICE PIN (PR #134 class): a table built and never concatenated satisfies every
        # literal assertion above while rendering nothing at all.
        $script:rsCardFn | Should -Match "h \+= '</tbody></table></div>'"
    }

    It 'Heads the movers table as candidate/delta, never as an endorsed target or a rung cost' {
        $script:rsCardFn | Should -Match '<th>Current base</th>'
        $script:rsCardFn | Should -Match '<th>Candidate base</th>'
        $script:rsCardFn | Should -Match '<th class="num">Base delta &#8364;/yr</th>'
        $script:rsCardFn | Should -Not -Match '<th>Target base</th>'
        $script:rsCardFn | Should -Not -Match 'Base cost'
        # the euro cell is the DELTA the move saves, never the rung's cost
        $script:rsCardFn | Should -Match 'fmtEur\(u\.DeltaBaseAnnualEUR\)'
        $script:rsCardFn | Should -Not -Match 'TargetAnnualEUR'
    }

    It 'Chips a row already packaged as "in plan", from Realization -- the field the old chips used' {
        # Committed = a base move this plan already packages. The chip has to come off the SAME
        # engine field the withdrawn tab's status chip read, or the card and the footnote below it
        # would be telling different stories about which rows the plan already covers.
        $script:rsCardFn | Should -Match "String\(u\.Realization \|\| ''\) === 'Committed'"
        $script:rsCardFn | Should -Match 'chip-committed'
        $script:rsCardFn | Should -Match 'in plan'
        # SPLICE PIN: the chip is concatenated into the row, not merely computed.
        $script:rsCardFn | Should -Match '\+ rsInPlan \+'
        # ... and it is NEVER summed client-side into money: Committed is a SLICE-level total in
        # the aggregate, so a per-user sum of the chipped rows is a different (wrong) number.
        $script:rsCardFn | Should -Not -Match 'DeltaBaseAnnualEUR;|\+= Number\(u\.DeltaBaseAnnualEUR'
    }

    It 'Renders friendly license names through a payload-derived lookup, never a hardcoded map' {
        # The per-user records carry partnumbers (O365_BUSINESS_PREMIUM); MixRows already carry the
        # friendly name for every rung the aggregate priced. A rung held only by movers is not in
        # MixRows, so the lookup is TOTAL and falls back to the partnumber -- vaguer, never wrong.
        $script:rsCardFn | Should -Match 'TargetSkuFriendly'
        $script:rsCardFn | Should -Match 'rsSkuName\(u\.CurrentBaseSku\)'
        $script:rsCardFn | Should -Match 'rsSkuName\(u\.TargetBaseSku\)'
        $script:rsCardFn | Should -Match 'escHtml\(rsSkuName\('
        # non-vacuity: the payload really carries the friendly name on its mix rows
        @($script:tlCard.MixRows)[0].PSObject.Properties.Name | Should -Contain 'TargetSkuFriendly'
    }

    It 'Marks a price-unconfirmed candidate and shows no euro figure for it' {
        # A PriceGuarded mover is a real candidate whose TARGET rung carries no price row, so the
        # engine books a delta of zero. Rendered as the bare "0 EUR" every other row uses, that
        # reads as "this change saves nothing" -- a finding the audit never made. The row states
        # the move (it is still worth acting on) and says plainly that the money is unknown.
        # PriceGuardedCount is 0 on the reference run, so this pin -- and its runtime twin in the
        # node harness -- are the only things standing between the marker and silent rot.
        $script:rsCardFn | Should -Match 'u\.PriceGuarded'
        $script:rsCardFn | Should -Match ([regex]::Escape('(price unconfirmed -- no saving booked)'))
        $script:rsCardFn | Should -Match 'text-muted'
        # SPLICE PINS (PR #134 class): both halves must be CONCATENATED into the row, not merely
        # computed -- a marker built into a variable nothing appends renders nothing at all.
        $script:rsCardFn | Should -Match '\+ rsUnpriced \+'
        $script:rsCardFn | Should -Match '\+ rsDeltaCell \+'
        # ... and the money it replaces is a DASH, never an invented figure of any kind
        $script:rsCardFn | Should -Match ([regex]::Escape("'--'"))
        $script:rsCardFn | Should -Not -Match '(?i)saves nothing|no saving available'
    }

    It 'Never calls the correctly-licensed cohort a price inversion' {
        # A genuine no-change row reaches the clamp with ClampReason 'inversion' BY CONSTRUCTION,
        # which is a modelling term and not a finding: telling a customer their correctly-licensed
        # accounts are "price inversions" describes the engine, not their estate. Re-added here
        # after the fold moved the rendered vocabulary from the tab into this card.
        $script:rsCardFn | Should -Not -Match '(?i)inversion'
    }

    It 'States ONE sentence for everyone else, counts read off the aggregate' {
        # Everything the withdrawn tab spent five paragraphs on -- validated, blocked, dependency-held,
        # compliance-offset -- collapses into one line. "Held" sums the three non-validated stay
        # states so the sentence stays true on a tenant where the rarer two are non-zero, and the
        # states are deliberately NOT enumerated: naming a state with nobody in it is noise, and
        # naming a held rung "validated" is the misread this wording exists to prevent.
        $script:rsCardFn | Should -Match 'tl\.CorrectlySizedCount'
        $script:rsCardFn | Should -Match 'tl\.BlockedCount'
        $script:rsCardFn | Should -Match 'tl\.DependencyHeldCount'
        $script:rsCardFn | Should -Match 'tl\.OffsetByComplianceCount'
        # The DENOMINATOR leads the sentence: "193 validated and 507 held" reads as the whole
        # picture until the reader notices it is 700 of 719. Naming the assessed population first
        # makes the shortlist above it proportionate instead of alarming.
        $script:rsCardFn | Should -Match 'tl\.AssessedCount'
        $script:rsCardFn | Should -Match ([regex]::Escape("Assessed accounts: ' + rsAssessed"))
        $script:rsCardFn | Should -Match ([regex]::Escape("Correctly licensed: ' + rsValidated"))
        $script:rsCardFn | Should -Match ([regex]::Escape("Kept on the current base license pending review: ' + rsHeld"))
        # a held rung is never described as one the model validated
        $script:rsCardFn | Should -Not -Match '(?i)held[^.]{0,40}validated correctly'
        # SPLICE PIN on the sentence itself
        $script:rsCardFn | Should -Match '\+ rsHeldNote \+'
    }

    It 'Keeps the on-premises mailbox clause consistent with the docx explanation, gated on its count' {
        # HYBRID. "Held" invites the reader to expect a better re-run; where the mailbox is
        # on-premises Microsoft 365's usage reports can never see it. Read off the AGGREGATE, never
        # recounted per-user in the browser, so the dashboard and the proposal print one number.
        $script:rsCardFn | Should -Match 'tl\.BlockedOnPremMailboxCount'
        $script:rsCardFn | Should -Not -Match 'MailboxOnPrem'
        # Retain the coverage limitation and check both word forms.
        $script:rsCardFn | Should -Match ([regex]::Escape("rsOnPrem === 1 ? ' mailbox is' : ' mailboxes are'"))
        $script:rsCardFn | Should -Match ([regex]::Escape('Microsoft 365 usage reports cannot show on-premises email activity.'))
        $script:rsCardFn | Should -Match 'rsOnPrem > 0'
        # non-vacuity from the payload
        $script:tlCard.PSObject.Properties.Name | Should -Contain 'BlockedOnPremMailboxCount'
    }

    It 'Prints the do-not-double-count footnote only when the plan already packages some of it' {
        # The card's headline figure is the WHOLE base opportunity, part of which the remediation
        # packages above it already book. Without this line a reader adds the two together.
        # fmtEur on the aggregate's own CommittedAnnualEUR -- never a client-side sum of the
        # chipped rows, which is a slice-level figure and would disagree.
        $script:rsCardFn | Should -Match 'tl\.CommittedAnnualEUR'
        $script:rsCardFn | Should -Match 'fmtEur\(rsCommitted\)'
        $script:rsCardFn | Should -Match 'if \(rsCommitted > 0\)'
        $script:rsCardFn | Should -Match ([regex]::Escape('already captured by packages in this plan. Avoid counting it twice.'))
        # It qualifies the HEADLINE opportunity, not the chip column. "of the changes above" put it
        # next to a table whose "in plan" chips are slice-level membership: adding those rows up
        # gives a different (larger) number than this aggregate figure, and both are correct. The
        # wording must not invite that subtraction.
        $script:rsCardFn | Should -Match ([regex]::Escape('of the opportunity above is already captured'))
        $script:rsCardFn | Should -Not -Match ([regex]::Escape('of the changes above'))
    }

    It 'Carries the headline count and figure on the heading line' {
        $script:rsCardFn | Should -Match ([regex]::Escape("rsCount === 1 ? ' candidate change, ' : ' candidate changes, '"))
        $script:rsCardFn | Should -Match 'fmtEur\(rsOpp\)'
        $script:rsCardFn | Should -Match 'tl\.OpportunityAnnualEUR'
        $script:rsCardFn | Should -Match '(?i)identified'
    }

    It 'Renders the locked section-3.4 disclaimer verbatim from the payload, adjacent to the money' {
        # The sentence forbidding these euros from being added to the plan's Optimization Potential
        # is worthless anywhere but next to the euros. On a card there is nowhere else to put it,
        # which is half the point of the fold -- but the pin stays, because "adjacent" is a contract.
        $script:rsCardFn | Should -Match 'escHtml\(tl\.Disclaimer\)'
        # The window is SOURCE text, so the engineering comments between the two splices count
        # toward it -- widen it when a comment grows, never when a render block moves in between.
        # What it is actually pinning is that nothing is EMITTED between the summary sentence, the
        # footnote and the disclaimer; the two `h +=` sites below are what enforce the order.
        $script:rsCardFn | Should -Match 'rsHeldNote[\s\S]{0,1400}?tl\.Disclaimer'
        # authored ONCE, in TargetLicense.psm1 -- never re-declared here
        $script:rsCardFn | Should -Not -BeLike '*Base-license view only*'
        # ... and it really is in the payload, verbatim
        $script:tlCard.Disclaimer | Should -BeLike 'Base-license view only*'
        # exactly one splice site: a card that printed the paragraph twice reads as a template bug
        ([regex]::Matches($script:rsCardFn, 'escHtml\(tl\.Disclaimer\)')).Count | Should -Be 1
    }

    It 'Says so plainly rather than heading an empty table, on the one shape that still opens' {
        # The zero-mover run no longer draws a tile at all, so this lead is reached only by the
        # mirror shape -- an aggregate reporting candidates over a cohort that carries none. The
        # line stays because that shape can still open the modal, and an empty table under a
        # candidates heading is exactly the confusion this wording exists to prevent.
        $script:rsCardFn | Should -Match 'No base-license changes identified\.'
        $script:rsCardFn | Should -Match 'rsMovers\.length'
    }

    It 'Never claims a per-user shortlist the payload does not carry' {
        # RC2 class, and the one way this fold could invert a finding: with Users[] absent the
        # mover ROWS cannot be built, but MixRows still reports candidates. Printing "no changes
        # identified" there would report a payload gap as a clean bill.
        $script:rsCardFn | Should -Match 'MoverCount'
        $script:rsCardFn | Should -Match 'rsMixMovers'
        $script:rsCardFn | Should -Match 'not carried in the report payload'
    }

    It 'Heads the modal with the ENGINE mover count whenever the per-user cohort disagrees with it' {
        # The old line was `rsMovers.length ? rsMovers.length : rsMixMovers` -- a truthiness test,
        # so ANY non-empty cohort won, including a partial one. Users[] is already trimmed by
        # population at the payload choke point and could be trimmed further; MixRows' MoverCount
        # sum is tenant-level and cannot be. Preferring the cohort's length therefore let a trimmed
        # payload quietly UNDERSTATE the tenant's candidate count in the heading. The table still
        # renders whatever rows it has -- it is a shortlist, not a directory.
        $script:rsCardFn | Should -Match 'rsMovers\.length === rsMixMovers'
        $script:rsCardFn | Should -Not -Match 'rsMovers\.length \? rsMovers\.length :'
    }

    It 'Leaves the withdrawn tab machinery behind (cohort tiles, mix table, cohort paragraphs, KPI split)' {
        # Each of these was a distinct block on the old tab. A survivor would put the complexity
        # the owner rejected straight back on the page. (The tab's per-cohort "candidate tiles"
        # are not the Phase 2 action tile that replaced the card -- that one is rsTileHtml, and
        # it is asserted above.)
        $script:rsCardFn | Should -Not -Match 'Ideal target mix'
        $script:rsCardFn | Should -Not -Match 'Outside the base view'
        $script:rsCardFn | Should -Not -Match 'rs-flow'
        $script:rsCardFn | Should -Not -Match 'class="kpi'
        $script:rsCardFn | Should -Not -Match 'ExcludedBuckets|NotAssessedBuckets'
        $script:rsCardFn | Should -Not -Match 'ConsolidationLine|FamilyLine'
        $script:rsCardFn | Should -Not -Match 'rsBlockCodeProse'
        $script:htmlCard | Should -Not -Match 'function rsNotAssessedProse'
        # the per-user evidence view is the ONE thing that survives from the tab, so its mappers
        # must still be there -- exactly one declaration each, still shared with nothing else
        foreach ($fn in @('rsTeamsProse', 'rsTierProse', 'rsBlockCodeProse', 'rsBucketChip')) {
            ([regex]::Matches($script:htmlCard, "function $fn\(")).Count | Should -Be 1 -Because "$fn is still consumed by the per-user evidence modal"
        }
    }

    It 'Keeps ship-posture advisory language and stays ASCII (contracts 1.2 / 1.3)' {
        $script:rsCardFn | Should -Match '(?i)candidate'
        $script:rsCardFn | Should -Match '(?i)verify'
        $script:rsCardFn | Should -Match '(?i)Review confidence'
        $script:rsCardFn | Should -Not -Match '(?i)recommend'
        $script:rsCardFn | Should -Not -Match '(?i)licence'
        $script:rsCardFn | Should -Not -Match '(?i)\bdowngrade to\b'
        $script:rsCardFn | Should -Not -Match '(?i)\byou should\b'
        $script:rsCardFn | Should -Not -Match '[^\x00-\x7F]'
    }

    It 'Escapes every payload-derived string these surfaces splice (XSS contract)' {
        $script:rsCardFn | Should -Match "escHtml\(u\.Name \|\| u\.UPN \|\| ''\)"
        $script:rsCardFn | Should -Match 'escHtml\(tl\.Disclaimer\)'
        $script:rsCardFn | Should -Match 'escHtml\(rsSkuName\('
        # The tile face splices NUMBERS and literals only -- no payload string reaches it, which
        # is why it carries no escHtml call. Pinned so a later "just add the top SKU name here"
        # cannot land unescaped in a card that never needed the guard before.
        $script:rsTile | Should -Not -Match 'Name|UPN|Sku|Disclaimer'
    }
}

# ---- T3 Task 26: RUNTIME proof of the drill-down against a populated Users[] ----------
# `node --check` (the Describe below) is syntax-only, and every other assertion in this
# file is a source grep. Neither can answer the question that actually matters here:
# does the drill-down RENDER correctly for every state a user can be in? A fixture cannot
# produce most of them, and the panel is built client-side so the rendered file never
# carries its own output.
#
# So this harness lifts the SHIPPED functions out of the rendered HTML (never a copy
# maintained here), stubs the three DOM calls they make, and runs them in node against a
# synthetic payload that carries Users -- covering the states the aggregate cannot
# produce on a fixture: a Committed mover, an Additional mover, a blocked row with two
# codes and a floor, a validated row, and the A2-class row that carries Review = true
# while nothing moves. It also runs the same code with Users ABSENT -- a payload shape
# this script no longer emits (Task 27), but one the renderer must still answer honestly.
Describe 'M365-RemediationPlan.ps1 -- License Right-Sizing drill-down runtime (node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $html = Invoke-Renderer -Folder (New-RightsizingFixtureRun -Folder (Join-Path $TestDrive 'rs-drill-rt'))

        # Lift the shipped implementations. Each is declared at column 0 in the emitted JS,
        # so the non-greedy match to a line-initial '}' captures exactly one function.
        function script:Get-JsFn {
            param([string]$Html, [string]$Pattern, [string]$Name)
            $m = [regex]::Match($Html, $Pattern)
            if (-not $m.Success) { throw "could not lift $Name out of the rendered HTML" }
            return $m.Value
        }
        $fns = @(
            (Get-JsFn $html 'function escHtml\(s\) \{[\s\S]*?\n\}' 'escHtml'),
            (Get-JsFn $html 'function asArray\(x\)[^\n]*' 'asArray'),
            (Get-JsFn $html 'function fmtEur\(n\) \{[\s\S]*?\n\}' 'fmtEur'),
            (Get-JsFn $html 'function rsTeamsProse\([\s\S]*?\n\}' 'rsTeamsProse'),
            (Get-JsFn $html 'function rsTierProse\([\s\S]*?\n\}' 'rsTierProse'),
            (Get-JsFn $html 'function rsBlockCodeProse\([\s\S]*?\n\}' 'rsBlockCodeProse'),
            (Get-JsFn $html 'function rsIsTargetMove\([\s\S]*?\n\}' 'rsIsTargetMove'),
            (Get-JsFn $html 'function rsSkuName\([\s\S]*?\n\}' 'rsSkuName'),
            (Get-JsFn $html 'function rsBucketChip\([\s\S]*?\n\}' 'rsBucketChip'),
            (Get-JsFn $html 'function showRightsizingUserModal\([\s\S]*?\n\}' 'showRightsizingUserModal'),
            (Get-JsFn $html 'function progIsDone\([^\n]*' 'progIsDone'),
            (Get-JsFn $html 'function userKeyOf\([^\n]*' 'userKeyOf'),
            (Get-JsFn $html 'function rsRowKey\([^\n]*' 'rsRowKey'),
            (Get-JsFn $html 'function rsProgKeys\(\)[\s\S]*?\n\}' 'rsProgKeys'),
            (Get-JsFn $html 'function rsUpdateModalProgress\(\)[\s\S]*?\n\}' 'rsUpdateModalProgress'),
            (Get-JsFn $html 'function rsModel\(\)[\s\S]*?\n\}' 'rsModel'),
            (Get-JsFn $html 'function rsTileHtml\([\s\S]*?\n\}' 'rsTileHtml'),
            (Get-JsFn $html 'function progressBarHtml\([\s\S]*?\n\}' 'progressBarHtml'),
            (Get-JsFn $html 'function progCount\([^\n]*' 'progCount'),
            (Get-JsFn $html 'function renderRightsizingModal\(\)[\s\S]*?\n\}' 'renderRightsizingModal')
        ) -join "`n`n"

        function script:New-TlUser {
            param([hashtable]$Over)
            $u = @{
                Population = 'Assessed'; Name = 'X'; UPN = 'x@contoso.com'
                CurrentBaseSku = 'SPE_E3'; CurrentTier = 'E3'; CurrentTeams = 'WithTeams'
                TargetBaseSku = 'SPE_E3'; TargetTier = 'E3'; TargetTeams = 'WithTeams'
                DeltaBaseAnnualEUR = 0
                RetainedAddOns = @('VISIOCLIENT'); TargetStack = @('SPE_E3', 'VISIOCLIENT')
                Evidence = 'Evidence sentence one -- clause two.'
                Realization = 'None'; CorrectlySized = $false; PriceGuarded = $false; Clamped = $false
                DependencyHeld = $false
                Blocked = $false; BlockCodes = @(); FloorTier = ''; Confidence = 'High'
            }
            foreach ($k in $Over.Keys) { $u[$k] = $Over[$k] }
            return $u
        }

        # Declaration order matters twice over. The CARD renders movers only, sorted by delta
        # DESCENDING, so its data-tl indices are Aaa(290.4), Bbb(24), then the three zero-delta
        # axis probes in declaration order. The MODAL harness below overrides _rsUsers with the
        # whole assessed cohort in THIS order, so modal indices 0..4 are Aaa/Bbb/Ccc/Ddd/Eee --
        # which is how the chip vocabulary stays proved over states the card itself never routes
        # to (blocked, validated, dependency-held all stand still on all three axes by
        # construction, so they are not candidates and do not appear in the shortlist).
        $script:tlUsers = @(
            (New-TlUser @{ Name = 'Aaa Committed'; UPN = 'aaa@contoso.com'
                           TargetBaseSku = 'STANDARDPACK'; TargetTier = 'E1'
                           TargetStack = @('STANDARDPACK', 'VISIOCLIENT')
                           DeltaBaseAnnualEUR = 290.4; Realization = 'Committed'; Confidence = 'Medium' })
            (New-TlUser @{ Name = 'Bbb Additional'; UPN = 'bbb@contoso.com'
                           TargetBaseSku = 'Microsoft_365_E3_(no_Teams)'; TargetTeams = 'NoTeams'
                           TargetStack = @('Microsoft_365_E3_(no_Teams)', 'VISIOCLIENT')
                           DeltaBaseAnnualEUR = 24; Realization = 'Additional'; Confidence = 'Medium' })
            (New-TlUser @{ Name = 'Ccc Held'; UPN = 'ccc@contoso.com'; Blocked = $true
                           BlockCodes = @('LITIGATION_HOLD', 'MAILBOX_QUOTA'); FloorTier = 'E3'
                           Confidence = 'Review'
                           Evidence = 'Usage-based downgrade withheld -- litigation hold present.' })
            (New-TlUser @{ Name = 'Ddd Validated'; UPN = 'ddd@contoso.com'; CorrectlySized = $true })
            # THE TRUE A2 SHAPE, exactly as Build-TargetLicenseModel now emits it: an inversion clamp
            # the Teams-dependency force caused. DependencyHeld, NOT CorrectlySized; Review; codes
            # present; nothing moves. This row is the gate for the whole T3-26 wave -- it must chip
            # as held-by-dependency, must NOT show a Review marker (no move), and must not borrow
            # either money note.
            (New-TlUser @{ Name = 'Eee Disclosed'; UPN = 'eee@contoso.com'
                           DependencyHeld = $true; Clamped = $true
                           BlockCodes = @('TEAMS_ADDON_DEPENDENCY'); Confidence = 'Review'
                           Evidence = 'Current base SPE_E3 at EUR 39.67/mo -- measured Teams activity would support a no-Teams base, but a held Teams-dependent add-on requires the Teams entitlement.' })
            # AXIS PROBES, deliberately not model-realistic shapes: the model resolves the
            # partnumber and the tier together, so a real row rarely moves on one axis alone.
            # These two exist so a rsIsTargetMove() narrowed to a partnumber comparison fails at
            # RUNTIME (both would silently become "held at current"), not only at the source pin.
            (New-TlUser @{ Name = 'Fff TeamsAxis'; UPN = 'fff@contoso.com'
                           TargetTeams = 'NoTeams'; Realization = 'Additional'; Confidence = 'Medium' })
            (New-TlUser @{ Name = 'Ggg TierAxis'; UPN = 'ggg@contoso.com'
                           TargetTier = 'E1'; Realization = 'Additional'; Confidence = 'Medium' })
            (New-TlUser @{ Name = 'Hhh SkuAxis'; UPN = 'hhh@contoso.com'
                           TargetBaseSku = 'MICROSOFT365_E3'; TargetStack = @('MICROSOFT365_E3', 'VISIOCLIENT')
                           Realization = 'Additional'; Confidence = 'Medium' })
            (New-TlUser @{ Name = 'Zzz NotAssessed'; UPN = 'zzz@contoso.com'; Population = 'NotAssessed' })
        )

        # PriceGuarded is the one non-moving-money state that IS a reachable mover: the target rung
        # is real, its price row is not, so the engine books a delta of zero on a row that genuinely
        # changes. It is added under its own switch rather than to the cohort above, because every
        # count in the Describe's other tests is pinned against that cohort's exact shape.
        $script:tlUserPriceGuarded = (New-TlUser @{
            Name = 'Iii PriceGuarded'; UPN = 'iii@contoso.com'
            TargetBaseSku = 'Office_365_E1_EEA_(no_Teams)'; TargetTier = 'E1'; TargetTeams = 'NoTeams'
            TargetStack = @('Office_365_E1_EEA_(no_Teams)', 'VISIOCLIENT')
            DeltaBaseAnnualEUR = 0; PriceGuarded = $true; Realization = 'Additional'; Confidence = 'Review'
            Evidence = 'A lower base fits the measured usage -- the target rung carries no price row, so no saving is booked.' })

        # -EmptyUsers produces the shape this surface must not misreport: Users PRESENT and empty
        # while MixRows still says candidates exist. -NoAssessed drives the shared gate (an
        # aggregate with nothing assessed draws nothing at all). -NoMovers drives the OTHER
        # no-draw case, the one the tile fold introduced: a real assessed population in which
        # nobody is a candidate. All three are payloads the CSV fixtures cannot produce, which is
        # why they are built here.
        function script:New-TlPayload {
            param([bool]$WithUsers, [switch]$EmptyUsers, [switch]$NoAssessed, [switch]$NoOnPrem,
                  [switch]$NoCommitted, [switch]$PriceGuardedMover, [switch]$PartialCohort, [switch]$NoMovers)
            $tl = [ordered]@{
                MoneyBasis = 'BaseLicenseOnly'; AssessedCount = 8; ExcludedCount = 0; NotAssessedCount = 1
                CurrentBaseAnnualEUR = 1000; TargetBaseAnnualEUR = 686; OpportunityAnnualEUR = 314
                CommittedAnnualEUR = 290; AdditionalAnnualEUR = 24
                CorrectlySizedCount = 1; PriceGuardedCount = 0; BlockedCount = 1; OffsetByComplianceCount = 0
                DependencyHeldCount = 1; BlockedOnPremMailboxCount = 1
                MixRows = @(@{ TargetSku = 'STANDARDPACK'; TargetSkuFriendly = 'Office 365 E1'
                               TeamsPosition = 'WithTeams'; Tier = 'E1'; Family = 'Enterprise'
                               UserCount = 1; MoverCount = 5; TargetAnnualEUR = 104; DeltaAnnualEUR = 314
                               PriceUnconfirmed = $false })
                ExcludedBuckets = @(); NotAssessedBuckets = @()
                ConsolidationLine = ''; FamilyLine = ''; Disclaimer = 'Base license only.'
            }
            if ($NoAssessed)  { $tl['AssessedCount'] = 0 }
            if ($NoOnPrem)    { $tl['BlockedOnPremMailboxCount'] = 0 }
            if ($NoCommitted) { $tl['CommittedAnnualEUR'] = 0 }
            # A SIXTH mover, so the engine's own MoverCount agrees with the cohort and the heading
            # count is not what this shape is testing.
            if ($PriceGuardedMover) {
                $tl['AssessedCount'] = 9; $tl['PriceGuardedCount'] = 1
                @($tl['MixRows'])[0]['MoverCount'] = 6
            }
            # The DISAGREEMENT shape: the aggregate reports nine candidates, the cohort carries the
            # five it was trimmed to. Nothing else changes.
            if ($PartialCohort) { @($tl['MixRows'])[0]['MoverCount'] = 9 }
            # ZERO CANDIDATES on both counters -- a genuinely assessed population where the model
            # moved nobody. Money and the validated/held counts stay real, so this is not the
            # empty-aggregate gate wearing a different hat.
            if ($NoMovers) { @($tl['MixRows'])[0]['MoverCount'] = 0 }
            if ($WithUsers) {
                if ($EmptyUsers) { $tl['Users'] = @() }
                elseif ($PriceGuardedMover) { $tl['Users'] = @($script:tlUsers) + @($script:tlUserPriceGuarded) }
                else { $tl['Users'] = $script:tlUsers }
            }
            return (ConvertTo-Json @{ TargetLicense = $tl } -Depth 8 -Compress)
        }

        # Runs the lifted functions in node with a stub DOM; returns the mounted innerHTML of
        # the card plus one modal per requested index, split on unmistakable markers.
        #
        # -ModalOverAllStates replaces _rsUsers with the WHOLE assessed cohort before opening the
        # modals. That is deliberate and it is documented rather than hidden: since the card fold
        # the shortlist carries movers only, so the blocked / validated / dependency-held arms of
        # rsBucketChip are no longer reachable from a click. The blocked, validated, dependency-held
        # AND 'not cost-effective' (compliance-offset) arms all describe rows that stand still on
        # all three axes by construction, so none of them can be on a movers-only shortlist. They
        # are still exercised here because the chip is TOTAL by contract, and a total function whose
        # arms are never run is one that rots -- the price-unconfirmed arm IS reachable (its row
        # moves; only its price is unknown), and the ordering guarantee (a refusal to advise must
        # never surface as 'validated') has to keep working if the model ever routes one of the
        # click-unreachable states into a candidate.
        function script:Invoke-RsHarness {
            param([bool]$WithUsers, [int[]]$ModalIndexes = @(), [switch]$EmptyUsers,
                  [switch]$NoAssessed, [switch]$NoOnPrem, [switch]$NoCommitted, [switch]$ModalOverAllStates,
                  [switch]$PriceGuardedMover, [switch]$PartialCohort, [switch]$NoMovers, [string]$ReviewNote)
            $payloadJson = New-TlPayload -WithUsers $WithUsers -EmptyUsers:$EmptyUsers `
                                         -NoAssessed:$NoAssessed -NoOnPrem:$NoOnPrem -NoCommitted:$NoCommitted `
                                         -PriceGuardedMover:$PriceGuardedMover -PartialCohort:$PartialCohort `
                                         -NoMovers:$NoMovers
            # The 'PANEL' marker still names the candidates surface -- since the tile fold that
            # surface is the modal the tile opens, so the harness renders it and reads
            # #modal-content. The TILE face is captured alongside it under its own marker: it is
            # the only place the money-integrity contract (Additional on the face, never the
            # opportunity) can be checked against real numbers.
            $js = @"
var __el = {};
function __get(id) { if (!__el[id]) { __el[id] = { innerHTML: '', className: '', classList: { add: function(){}, remove: function(){} } }; } return __el[id]; }
var document = { getElementById: __get };
var _rsUsers = [];
var _rsFriendly = {};
var _rsModalActive = false, _modalPkg = null, _modalIsComp = false;
var PROGRESS = {};
$fns
var REMPLAN = $payloadJson;
REMPLAN.TargetLicense.ReviewNote = $(ConvertTo-Json -InputObject $ReviewNote -Compress);
console.log('%%TILE%%');
console.log(rsTileHtml(rsModel()) || '');
renderRightsizingModal();
console.log('%%PANEL%%');
console.log(__get('modal-content').innerHTML);
"@
            if ($ModalOverAllStates) {
                $js += "_rsUsers = REMPLAN.TargetLicense.Users.filter(function(u) { return u && u.Population === 'Assessed'; });`n"
            }
            foreach ($i in $ModalIndexes) {
                $js += "console.log('%%MODAL$i%%');`nshowRightsizingUserModal($i);`nconsole.log(__get('modal-content').innerHTML);`n"
            }
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-rsharness-$([guid]::NewGuid().ToString('N')).js")
            try {
                [System.IO.File]::WriteAllText($tmp, $js, [System.Text.Encoding]::UTF8)
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "harness failed (exit $LASTEXITCODE):`n$raw" }
            } finally {
                Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
            }
            $out = @{}
            $parts = [regex]::Split($raw, '%%(TILE|PANEL|MODAL\d+)%%')
            for ($i = 1; $i -lt $parts.Count; $i += 2) { $out[$parts[$i]] = $parts[$i + 1] }
            return $out
        }

        # The card as it ships: movers only, delta-descending, modals opened from its own rows.
        $script:rsRt = Invoke-RsHarness -WithUsers $true -ModalIndexes @(0, 1, 2)
        # Same payload, modals opened over EVERY assessed state (see the switch's comment).
        $script:rsRtAll = Invoke-RsHarness -WithUsers $true -ModalIndexes @(0, 1, 2, 3, 4) -ModalOverAllStates
        # Users ABSENT and Users PRESENT-but-empty: both leave the shortlist unbuildable while the
        # aggregate still reports candidates, and the card must state the count either way rather
        # than report a payload gap as "no changes identified".
        $script:rsRtEmpty = Invoke-RsHarness -WithUsers $false
        $script:rsRtEmptyCohort = Invoke-RsHarness -WithUsers $true -EmptyUsers
        # The gate: nothing assessed -> nothing at all.
        $script:rsRtNoAssessed = Invoke-RsHarness -WithUsers $true -NoAssessed
        # An assessed population in which NOBODY moves -> no tile either (the fold's ship-posture
        # change: a "nothing to do" tile in a column of actions is noise).
        $script:rsRtNoMovers = Invoke-RsHarness -WithUsers $false -NoMovers
        # The two gated clauses, switched off: no on-premises mailboxes, nothing already packaged.
        $script:rsRtPlain = Invoke-RsHarness -WithUsers $true -NoOnPrem -NoCommitted
        # A sixth mover whose TARGET rung has no price row: a real change, an unknown amount.
        # PriceGuardedCount is 0 on the reference run, so this synthetic shape is the only place
        # the marker is ever rendered -- and it opens its own modal, since the row is clickable.
        $script:rsRtPriceGuarded = Invoke-RsHarness -WithUsers $true -PriceGuardedMover -ModalIndexes @(5)
        # Cohort SMALLER than the aggregate's own candidate count: the heading must report the
        # engine's figure, the table the rows it actually has.
        $script:rsRtPartial = Invoke-RsHarness -WithUsers $true -PartialCohort
    }

    It 'Shortlists the MOVERS only, biggest delta first, and drops every stayer and every other population' {
        $panel = $script:rsRt['PANEL']
        # Five movers of eight assessed rows: one per axis in isolation (Teams-only, tier-only,
        # partnumber-only) plus the two multi-axis ones. A rsIsTargetMove() narrowed to any SUBSET
        # of the three axes moves this count, which is the whole reason the axis probes exist.
        ([regex]::Matches($panel, 'data-tl="')).Count | Should -Be 5
        $panel | Should -BeLike '*Aaa Committed*'
        $panel | Should -BeLike '*Bbb Additional*'
        $panel | Should -BeLike '*Fff TeamsAxis*'
        $panel | Should -BeLike '*Ggg TierAxis*'
        $panel | Should -BeLike '*Hhh SkuAxis*'
        # The three stayers are NOT on the shortlist -- they are covered by the summary sentence.
        # The withdrawn tab listed them under a "(held at current)" qualifier; a shortlist of
        # candidate changes that includes rows making no change is exactly the confusion the fold
        # was called for.
        $panel | Should -Not -BeLike '*Ccc Held*'
        $panel | Should -Not -BeLike '*Ddd Validated*'
        $panel | Should -Not -BeLike '*Eee Disclosed*'
        $panel | Should -Not -BeLike '*Zzz NotAssessed*'
        $panel | Should -Not -BeLike '*held at current*'
        # DELTA-DESCENDING: 290.4 then 24 then the zero-delta probes. Sorted ascending (or left
        # in payload order) this assertion inverts.
        $panel | Should -Match 'data-tl="0"[\s\S]{0,400}Aaa Committed'
        $panel.IndexOf('Aaa Committed') | Should -BeLessThan $panel.IndexOf('Bbb Additional')
        $panel.IndexOf('Bbb Additional') | Should -BeLessThan $panel.IndexOf('Fff TeamsAxis')
    }

    It 'Chips only the already-packaged rows as in plan, and never sums their euros' {
        $panel = $script:rsRt['PANEL']
        # ONE Committed row in the fixture, so exactly one chip. Every other mover is Additional
        # (or None) and carries a blank cell -- an "in plan" chip on an unpackaged candidate would
        # tell a reader the plan already books euros it does not.
        ([regex]::Matches($panel, 'chip-committed')).Count | Should -Be 1
        $panel | Should -Match 'Aaa Committed[\s\S]{0,400}?in plan'
        $panel | Should -Not -Match 'Bbb Additional[\s\S]{0,300}?in plan'
        # The footnote's figure is the AGGREGATE's Committed total (290), not a sum over the
        # chipped rows -- which on this fixture would also be 290, so the real discriminator is
        # the reference-run case where the two genuinely differ (slice-level vs user-level).
        $panel | Should -Match 'already captured by packages in this plan. Avoid counting it twice\.'
        $panel | Should -Match '290[\s\S]{0,80}?already captured by packages'
    }

    It 'States the headline count and figure, and the one sentence for everyone else' {
        $panel = $script:rsRt['PANEL']
        $panel | Should -Match '5 candidate changes, €314/yr identified'
        $panel | Should -Match 'Base-license fit check -- candidate changes at Review confidence'
        # validated = 1, held = Blocked 1 + DependencyHeld 1 + Offset 0 = 2. The three stay states
        # are summed, never enumerated, and a held row is never called validated.
        $panel | Should -Match 'Assessed accounts: 8\. Correctly licensed: 1\. Kept on the current base license pending review: 2'
        # the on-premises clause, gated on its own aggregate count
        $panel | Should -Match '1 mailbox is on-premises\. Microsoft 365 usage reports cannot show on-premises email activity\.'
        # the locked disclaimer closes the card
        $panel | Should -BeLike '*Base license only.*'
        # ... and none of the withdrawn tab's machinery came back
        $panel | Should -Not -BeLike '*Ideal target mix*'
        $panel | Should -Not -BeLike '*Outside the base view*'
        $panel | Should -Not -BeLike '*Per-user targets*'
        $panel | Should -Not -BeLike '*Base cost*'
    }

    It 'Drops the on-premises clause and the footnote when their counts are zero' {
        # Both are GATED, and a gate that never closes is not a gate. A cohort with no
        # on-premises mailbox must not read a sentence about one, and a plan that packages none
        # of these changes must not be told not to count them twice.
        $plain = $script:rsRtPlain['PANEL']
        $plain | Should -Match 'Assessed accounts: 8\. Correctly licensed: 1\. Kept on the current base license pending review: 2\.'
        $plain | Should -Not -Match '(?i)on-premises'
        $plain | Should -Not -Match '(?i)avoid counting it twice'
        # positive control: the same renderer DID print both on the default payload
        $script:rsRt['PANEL'] | Should -Match '(?i)on-premises'
        $script:rsRt['PANEL'] | Should -Match '(?i)avoid counting it twice'
    }

    It 'Renders no tile and no modal at all when nothing was assessed' {
        # The gate. An empty aggregate is a measurement fact, not a clean bill -- so nothing is
        # said rather than something cheerful, and it must not throw on the way. Both surfaces
        # are checked: the tile is what a reader would see, the modal what a stale click opens.
        $script:rsRtNoAssessed['TILE'].Trim()  | Should -BeNullOrEmpty
        $script:rsRtNoAssessed['PANEL'].Trim() | Should -BeNullOrEmpty
    }

    It 'Draws no tile when a real assessed population produces no candidate' {
        # SHIP-POSTURE CHANGE the tile fold introduced, and the one state that separates it from
        # the empty-aggregate gate: 8 assessed users, real money on the aggregate, and nobody
        # moving. The withdrawn card still rendered here, stating "No base-license changes
        # identified"; a tile saying that in a column of actions is noise, so there is none. The
        # counts still reach the reader through the proposal document.
        $script:rsRtNoMovers['TILE'].Trim()  | Should -BeNullOrEmpty
        $script:rsRtNoMovers['PANEL'].Trim() | Should -BeNullOrEmpty
    }

    It 'keeps the additional amount neutral for the note "<_>"' -ForEach @(
        '1 account is still in the onboarding period.'
        'For 1 account, a downgrade is an alternative to license recovery if access is still needed.'
    ) {
        $view=Invoke-RsHarness -WithUsers $true -ReviewNote $_
        $view.TILE | Should -Match '<div class="pkg-amount">€24/yr</div>'
        $view.TILE | Should -Match 'beyond the packaged actions'
        $view.TILE | Should -Not -Match 'alternative options'
        $view.PANEL | Should -Match ([regex]::Escape($_))
    }

    It 'States Additional on the tile face and never the whole opportunity (money integrity)' {
        # THE CONTRACT THE TILE EXISTS UNDER, checked against real numbers rather than source.
        # This payload's Opportunity is 314 and its Committed 290, so a face quoting the
        # opportunity would show 314 where the honest figure is 24 -- and it would sit in a
        # column whose packages already book the 290.
        $tile = $script:rsRt['TILE']
        $tile | Should -Match 'class="pkg-card rs-tile"'
        $tile | Should -Match '<div class="pkg-amount">€24/yr</div>'
        $tile | Should -Match 'beyond the packaged actions'
        $tile | Should -Not -Match '>314 |>290 '
        # face chips + the shared progress bar, all from the same numbers the modal uses
        $tile | Should -Match '5 candidate changes'
        $tile | Should -Match 'confidence: Review'
        $tile | Should -Match '0 of 5 complete'
        # ... and the modal is where the FULL opportunity is stated, beside its footnote
        $script:rsRt['PANEL'] | Should -Match '€314/yr identified'
    }

    It 'Opens a per-user modal with the current stack, target stack, delta and prose ladder move' {
        $m0 = $script:rsRt['MODAL0']
        $m0 | Should -BeLike '*Aaa Committed*'
        $m0 | Should -BeLike '*SPE_E3 + VISIOCLIENT*'
        # the target rung resolves to its friendly name (STANDARDPACK is in this fixture's MixRows);
        # SPE_E3 and VISIOCLIENT are not, so the TOTAL lookup returns them unchanged
        $m0 | Should -BeLike '*Office 365 E1 + VISIOCLIENT*'
        $m0 | Should -BeLike '*290*'
        $m0 | Should -BeLike '*E3 to E1*'
        $m0 | Should -BeLike '*confidence: Medium*'
        $m0 | Should -BeLike '*base move this plan already packages*'
        # raw ladder / Teams tokens never reach the page
        $m0 | Should -Not -Match 'WithTeams|NoTeams'
        # a Teams-axis move renders as prose on the row that has one
        $script:rsRt['MODAL1'] | Should -BeLike '*without Teams*'
        $script:rsRt['MODAL1'] | Should -Not -Match 'WithTeams|NoTeams'
        # ... and the modal really is reachable from the CARD's own indices, not only from the
        # all-states override below: index 2 here is the first zero-delta axis probe.
        $script:rsRt['MODAL2'] | Should -BeLike '*Fff TeamsAxis*'
    }

    It 'Holds a blocked row visibly: chip, EVERY firing code as prose, and the lowest supported base' {
        $m2 = $script:rsRtAll['MODAL2']
        $m2 | Should -BeLike '*held for review*'
        $m2 | Should -BeLike '*Held by*'
        # EVERY firing code, each rendered through rsBlockCodeProse. This row carries two, so the
        # join is exercised as well as the mapping.
        $m2 | Should -BeLike '*a litigation hold is set on the mailbox*'
        $m2 | Should -BeLike '*the mailbox is larger than the lower base can hold*'
        # ... and the model's own tokens do not reach the customer. This modal printed them
        # verbatim before item 8: "LITIGATION_HOLD, MAILBOX_QUOTA" is not a finding anyone can act on.
        $m2 | Should -Not -Match 'LITIGATION_HOLD|MAILBOX_QUOTA|UNMEASURED_SOURCE'
        $m2 | Should -BeLike '*lowest base still supported: E3*'
        $m2 | Should -BeLike '*litigation hold present*'
    }

    It 'Suppresses the Review marker where nothing moves, and never calls an empty code list a clean bill' {
        # THE T3-26 GATE. True A2 shape: DependencyHeld, Review = true, codes non-empty, target ==
        # current on all three axes. It must read as its own state -- not validated, not a to-do.
        $m4 = $script:rsRtAll['MODAL4']
        $m4 | Should -BeLike '*held by dependency*'
        $m4 | Should -Not -BeLike '*validated*'
        $m4 | Should -Not -BeLike '*confidence: Review*'
        # The disclosure code is STATED (an empty fold would be the real regression here) -- as
        # prose, never as the token, same contract as the blocked row above.
        $m4 | Should -BeLike '*a held Teams-dependent add-on requires the Teams entitlement*'
        $m4 | Should -Not -Match 'TEAMS_ADDON_DEPENDENCY'
        # CASE-SENSITIVE and markup-anchored: -BeLike/-Match are case-insensitive here, and the
        # chip text "held by dependency" would satisfy a loose '*Held by*' ban on the very row
        # whose chip it is.
        $m4 | Should -Not -Match '(?-i)>Held by<' -Because 'the row is not blocked -- the code is a disclosure'
        $m4 | Should -Match '(?-i)>Noted<'
        $m4 | Should -Not -BeLike '*still stands*' -Because 'its base was PINNED, not cleared'
        $m4 | Should -Not -BeLike '*already packages*'
        $m4 | Should -Not -BeLike '*beyond the plan packages*'
        # the validated row has NO codes: the section is absent, never "no risks"
        $m3 = $script:rsRtAll['MODAL3']
        $m3 | Should -BeLike '*validated*'
        $m3 | Should -BeLike '*confidence: High*'
        $m3 | Should -Not -BeLike '*Held by*'
        $m3 | Should -Not -BeLike '*Noted*'
        $m3 | Should -Not -Match '(?i)no (known )?(risks|blockers|issues)'
        # ... and the blocked row's Review marker IS suppressed too (its chip already says held)
        $script:rsRtAll['MODAL2'] | Should -Not -BeLike '*confidence: Review*'
        # the held row states its own status and borrows neither money note
        $script:rsRtAll['MODAL2'] | Should -Not -BeLike '*already packages*'
        $script:rsRtAll['MODAL2'] | Should -Not -BeLike '*beyond the plan packages*'
    }

    It 'Never reports an unbuildable shortlist as "no changes identified" (RC2 inversion)' {
        # THE ONE WAY THIS FOLD COULD INVERT A FINDING. With Users[] absent -- or present and
        # empty -- the per-user rows cannot be built, but the aggregate's MixRows still reports
        # five candidates. A card that fell through to its zero-mover lead would tell the customer
        # their estate needs no base change, on the strength of a payload gap.
        foreach ($panel in @($script:rsRtEmpty['PANEL'], $script:rsRtEmptyCohort['PANEL'])) {
            $panel | Should -Match '5 candidate changes, €314/yr identified'
            $panel | Should -BeLike '*not carried in the report payload*'
            $panel | Should -Not -BeLike '*No base-license changes identified*'
            $panel | Should -Not -BeLike '*data-tl=*'
            # the rest of the card still renders -- a table-less card is not a dead one
            $panel | Should -Match 'Assessed accounts: 8\. Correctly licensed: 1\. Kept on the current base license pending review: 2'
            $panel | Should -BeLike '*Base license only.*'
        }
    }

    It 'Marks a price-unconfirmed mover and renders a dash where its euro figure would go' {
        # THE LATENT ROW. The engine books DeltaBaseAnnualEUR = 0 when the target rung carries no
        # price row -- the move is real, the amount is unknown. Rendered through the same fmtEur
        # every other row uses, that arrives as "0 EUR": a confident statement that this change is
        # worth nothing, which is the opposite of what the model recorded.
        $panel = $script:rsRtPriceGuarded['PANEL']
        # Bounded at BOTH ends. The price-guarded row is last in delta order, so a segment left
        # open at the tail runs on into the summary sentence and the footnote -- whose "290
        # &#8364;/yr" contains the very substring this test bans.
        $row = @([regex]::Split($panel, '<tr ') |
                 Where-Object { $_ -like '*Iii PriceGuarded*' } |
                 ForEach-Object { ($_ -split '</tr>')[0] })
        $row.Count | Should -Be 1 -Because 'the price-guarded candidate is on the shortlist like any other mover'
        $row[0] | Should -Match ([regex]::Escape('(price unconfirmed -- no saving booked)'))
        $row[0] | Should -Match '<td class="num">--</td>'
        # the money claim this replaces, scoped to THIS row (the zero-delta axis probes legitimately
        # print "0 &#8364;" -- their targets ARE priced, and zero is what the engine measured)
        $row[0] | Should -Not -Match '€0'
        # positive control: an ordinary mover on the same render still carries its euro figure
        $panel | Should -Match '€290'
        ([regex]::Matches($panel, ([regex]::Escape('(price unconfirmed')))).Count | Should -Be 1
        # ... and the drill-down agrees with the row: its chip is the price-unconfirmed one
        $script:rsRtPriceGuarded['MODAL5'] | Should -BeLike '*Iii PriceGuarded*'
        $script:rsRtPriceGuarded['MODAL5'] | Should -BeLike '*price unconfirmed*'
    }

    It 'Heads the card with the ENGINE count when the per-user cohort is only part of it' {
        # Users[] is trimmed by population at the payload choke point, and could be trimmed further;
        # MixRows is tenant-level and cannot be. The heading therefore reports the engine figure
        # whenever the two disagree -- the old truthiness test took the cohort's length and quietly
        # understated the count. The table is unchanged: a shortlist showing the five rows it has,
        # under a heading that admits there are nine.
        $panel = $script:rsRtPartial['PANEL']
        $panel | Should -Match '9 candidate changes, €314/yr identified'
        ([regex]::Matches($panel, 'data-tl="')).Count | Should -Be 5
        # positive control: with the two in agreement the heading still reports the real five
        $script:rsRt['PANEL'] | Should -Match '5 candidate changes'
    }

    It 'Prints friendly license names in the drill-down, not the partnumbers behind them' {
        # The card's table resolves rungs through rsSkuName; the modal it opens used to print the
        # raw partnumber underneath. STANDARDPACK is in the fixture's MixRows (so it resolves);
        # SPE_E3 and VISIOCLIENT are not (so they fall back unchanged) -- which is the TOTAL
        # contract, and why the assertion is on the resolved one.
        $m0 = $script:rsRt['MODAL0']
        $m0 | Should -BeLike '*Office 365 E1*'
        $m0 | Should -Not -Match 'STANDARDPACK'
        # the card's own row for the same user says exactly the same thing
        $script:rsRt['PANEL'] | Should -BeLike '*Office 365 E1*'
        $script:rsRt['PANEL'] | Should -Not -Match 'STANDARDPACK'
    }
}

# ---- T3 Task 27: RUNTIME proof of the ?demo=1 client path over the new tab -------------
# The PS-side -DemoOutput anonymizer is proved against real rendered files (the share-safe
# Describes above grep the emitted HTML). The CLIENT-side quick fix cannot be: it rewrites
# the payload in the browser, so nothing about its effect exists in any file on disk. A
# source pin can show the walk is written; only running it can show the tab actually stops
# displaying the real names -- which is the failure that matters, because ?demo=1 is what a
# consultant switches on mid-screen-share. Same lifting discipline as the drill-down
# harness above: the SHIPPED functions, never a copy maintained here.
Describe 'M365-RemediationPlan.ps1 -- License Right-Sizing under the ?demo=1 client path (node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $htmlDemoRt = Invoke-Renderer -Folder (New-RightsizingFixtureRun -Folder (Join-Path $TestDrive 'rs-demo-rt'))
        function script:Get-DemoJsFn {
            param([string]$Html, [string]$Pattern, [string]$Name)
            $m = [regex]::Match($Html, $Pattern)
            if (-not $m.Success) { throw "could not lift $Name out of the rendered HTML" }
            return $m.Value
        }
        $demoFns = @(
            (Get-DemoJsFn $htmlDemoRt 'function escHtml\(s\) \{[\s\S]*?\n\}' 'escHtml'),
            (Get-DemoJsFn $htmlDemoRt 'function asArray\(x\)[^\n]*' 'asArray'),
            (Get-DemoJsFn $htmlDemoRt 'function isTenantPkg\(p\)[^\n]*' 'isTenantPkg'),
            (Get-DemoJsFn $htmlDemoRt 'function fmtEur\(n\) \{[\s\S]*?\n\}' 'fmtEur'),
            (Get-DemoJsFn $htmlDemoRt 'function rsTeamsProse\([\s\S]*?\n\}' 'rsTeamsProse'),
            (Get-DemoJsFn $htmlDemoRt 'function rsTierProse\([\s\S]*?\n\}' 'rsTierProse'),
            (Get-DemoJsFn $htmlDemoRt 'function rsBlockCodeProse\([\s\S]*?\n\}' 'rsBlockCodeProse'),
            (Get-DemoJsFn $htmlDemoRt 'function rsIsTargetMove\([\s\S]*?\n\}' 'rsIsTargetMove'),
            (Get-DemoJsFn $htmlDemoRt 'function rsSkuName\([\s\S]*?\n\}' 'rsSkuName'),
            (Get-DemoJsFn $htmlDemoRt 'function rsBucketChip\([\s\S]*?\n\}' 'rsBucketChip'),
            (Get-DemoJsFn $htmlDemoRt 'function progIsDone\([^\n]*' 'progIsDone'),
            (Get-DemoJsFn $htmlDemoRt 'function progCount\([^\n]*' 'progCount'),
            (Get-DemoJsFn $htmlDemoRt 'function userKeyOf\([^\n]*' 'userKeyOf'),
            (Get-DemoJsFn $htmlDemoRt 'function rsRowKey\([^\n]*' 'rsRowKey'),
            (Get-DemoJsFn $htmlDemoRt 'function rsProgKeys\(\)[\s\S]*?\n\}' 'rsProgKeys'),
            (Get-DemoJsFn $htmlDemoRt 'function rsUpdateModalProgress\(\)[\s\S]*?\n\}' 'rsUpdateModalProgress'),
            (Get-DemoJsFn $htmlDemoRt 'function rsModel\(\)[\s\S]*?\n\}' 'rsModel'),
            (Get-DemoJsFn $htmlDemoRt 'function renderRightsizingModal\(\)[\s\S]*?\n\}' 'renderRightsizingModal'),
            # the character/department POOLS are lifted too, so a pool edit is exercised here
            (Get-DemoJsFn $htmlDemoRt 'var DEMO_CHARACTER_NAMES = \[[^\n]*\];' 'DEMO_CHARACTER_NAMES'),
            (Get-DemoJsFn $htmlDemoRt 'var DEMO_DEPT_NAMES = \[[^\n]*\];' 'DEMO_DEPT_NAMES'),
            (Get-DemoJsFn $htmlDemoRt 'function DEMO_GetCharacterName\([\s\S]*?\n\}' 'DEMO_GetCharacterName'),
            (Get-DemoJsFn $htmlDemoRt 'function DEMO_GetDeptName\([\s\S]*?\n\}' 'DEMO_GetDeptName'),
            (Get-DemoJsFn $htmlDemoRt 'function DEMO_Anonymize\(\)[\s\S]*?\n\}' 'DEMO_Anonymize')
        ) -join "`n`n"

        # One person in BOTH surfaces (package + cohort) and one cohort-only user, so the
        # single-identity assertion has something to be wrong about.
        # Beside the person's package sit the two tenant-level packages, whose rows are LICENCES (UPN = the part number):
        # the Teams Rooms Pro-to-Basic package and the unassigned-seat pool. The client-side anonymiser must leave both alone.
        $payload = ConvertTo-Json -Depth 8 -Compress @{
            Phases = @(@{ Packages = @(
                @{
                    Action = 'Remove license'; Tags = @('DISABLED_ACCOUNT')
                    Users = @(@{ UPN = 'both.sentinelov@planted-rt-example.test'; Name = 'Bothways Sentinelov'
                                 Dept = 'Sentinel Cartography'; Rec = 'Assessment prose.'; SavingsEUR = 500 })
                },
                @{
                    Action = 'Move Teams Rooms Pro devices to the free Basic licence'; Tags = @('TEAMS_ROOMS_BASIC')
                    Users = @(@{ UPN = 'MEETING_ROOM'; Name = 'Microsoft Teams Rooms Standard'; Dept = '2 room(s)'; Rec = ''; SavingsEUR = 100 })
                },
                @{
                    Action = 'True-down unassigned licenses'; Tags = @('UNASSIGNED_POOL')
                    Users = @(@{ UPN = 'SPE_E3'; Name = 'Microsoft 365 E3'; Dept = '5 seat(s)'; Rec = ''; SavingsEUR = 200 })
                }
            ) })
            ComplianceLane = @()
            TargetLicense = @{
                MoneyBasis = 'BaseLicenseOnly'; AssessedCount = 2; ExcludedCount = 0; NotAssessedCount = 0
                CurrentBaseAnnualEUR = 800; TargetBaseAnnualEUR = 500; OpportunityAnnualEUR = 300
                CommittedAnnualEUR = 300; AdditionalAnnualEUR = 0
                CorrectlySizedCount = 0; PriceGuardedCount = 0; BlockedCount = 0
                OffsetByComplianceCount = 0; DependencyHeldCount = 0
                MixRows = @(@{ TargetSku = 'STANDARDPACK'; TargetSkuFriendly = 'Office 365 E1'
                               TeamsPosition = 'WithTeams'; Tier = 'E1'; Family = 'Enterprise'
                               UserCount = 2; MoverCount = 2; TargetAnnualEUR = 209; DeltaAnnualEUR = 300
                               PriceUnconfirmed = $false })
                ExcludedBuckets = @(); NotAssessedBuckets = @()
                ConsolidationLine = ''; FamilyLine = ''; Disclaimer = 'Base license only.'
                Users = @(
                    @{ Population = 'Assessed'; UPN = 'both.sentinelov@planted-rt-example.test'
                       Name = 'Bothways Sentinelov'; Dept = 'Sentinel Cartography'
                       CurrentBaseSku = 'SPE_E3'; CurrentTier = 'E3'; CurrentTeams = 'WithTeams'
                       TargetBaseSku = 'STANDARDPACK'; TargetTier = 'E1'; TargetTeams = 'WithTeams'
                       DeltaBaseAnnualEUR = 290.4; Realization = 'Committed'; Confidence = 'Medium'
                       RetainedAddOns = @(); TargetStack = @('STANDARDPACK')
                       BlockCodes = @(); Evidence = 'Base delta EUR 24.20/mo.' }
                    @{ Population = 'Assessed'; UPN = 'cohortonly.sentinelov@planted-rt-example.test'
                       Name = 'Cohortonly Sentinelov'; Dept = 'Sentinel Cartography'
                       CurrentBaseSku = 'SPE_E3'; CurrentTier = 'E3'; CurrentTeams = 'WithTeams'
                       TargetBaseSku = 'STANDARDPACK'; TargetTier = 'E1'; TargetTeams = 'WithTeams'
                       DeltaBaseAnnualEUR = 9.6; Realization = 'Additional'; Confidence = 'Medium'
                       RetainedAddOns = @(); TargetStack = @('STANDARDPACK')
                       BlockCodes = @(); Evidence = 'Base delta EUR 0.80/mo.' }
                )
            }
        }

        # Since the tile fold the candidates table is a MODAL, so BEFORE/AFTER open it rather than
        # reading a mount. That is also the honest shape of the claim: DEMO_Anonymize closes any
        # open modal and repaints the grid, so what has to be proved is that RE-OPENING the
        # candidates after the switch shows fake names -- which is exactly what a consultant does
        # mid-screen-share.
        $js = @"
var __el = {};
function __get(id) { if (!__el[id]) { __el[id] = { innerHTML: '', className: '', classList: { add: function(){}, remove: function(){} } }; } return __el[id]; }
var document = { getElementById: __get };
var _rsUsers = [];
var _rsFriendly = {};
var _rsModalActive = false, _modalPkg = null, _modalIsComp = false;
var DEMO_nameMap = {}, DEMO_nameIndex = 0, DEMO_deptMap = {}, DEMO_deptIndex = 0, DEMO_applied = false;
var PROGRESS = {}, USER_OCCUR = null;
var PROGRESS_KEY = 'loa-remplan::Real Tenant Name::20990101_000000';
var ACTIVE_PROGRESS_KEY = PROGRESS_KEY;
function renderKpis() {}
function renderPhases() {}
function renderUnplanned() {}
function renderProgressToolbar() {}
function renderDemoBanner() {}
$demoFns
var REMPLAN = $payload;
renderRightsizingModal();
console.log('%%BEFORE%%');
console.log(__get('modal-content').innerHTML);
DEMO_Anonymize();
renderRightsizingModal();
console.log('%%AFTER%%');
console.log(__get('modal-content').innerHTML);
console.log('%%STATE%%');
console.log(JSON.stringify({ pkg: REMPLAN.Phases[0].Packages[0].Users[0], tl: REMPLAN.TargetLicense.Users, key: ACTIVE_PROGRESS_KEY, rooms: REMPLAN.Phases[0].Packages[1].Users[0], pool: REMPLAN.Phases[0].Packages[2].Users[0] }));
"@
        $tmpJs = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-demoharness-$([guid]::NewGuid().ToString('N')).js")
        try {
            [System.IO.File]::WriteAllText($tmpJs, $js, [System.Text.Encoding]::UTF8)
            $raw = (& node $tmpJs 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "demo harness failed (exit $LASTEXITCODE):`n$raw" }
        } finally {
            Remove-Item -Path $tmpJs -Force -ErrorAction SilentlyContinue
        }
        $parts = [regex]::Split($raw, '%%(BEFORE|AFTER|STATE)%%')
        $script:demoRt = @{}
        for ($i = 1; $i -lt $parts.Count; $i += 2) { $script:demoRt[$parts[$i]] = $parts[$i + 1] }
        $script:demoState = $script:demoRt['STATE'] | ConvertFrom-Json
    }

    It 'Repaints the right-sizing card so no real name survives the ?demo=1 switch' {
        # Positive control FIRST: the card really did display the real names before the switch.
        # Without it, a renderer that produced an empty card would pass the negative below.
        $script:demoRt['BEFORE'] | Should -BeLike '*Bothways Sentinelov*'
        $script:demoRt['BEFORE'] | Should -BeLike '*Cohortonly Sentinelov*'
        # ... and after it, neither name is on screen anywhere in the card.
        $script:demoRt['AFTER'] | Should -Not -BeLike '*Bothways Sentinelov*'
        $script:demoRt['AFTER'] | Should -Not -BeLike '*Cohortonly Sentinelov*'
        $script:demoRt['AFTER'] | Should -Not -BeLike '*planted-rt-example.test*'
        # The candidates table is still THERE -- two rows, repainted under fake names, not
        # blanked out. Both fixture users move SPE_E3 -> STANDARDPACK, so both are candidates.
        ([regex]::Matches($script:demoRt['AFTER'], 'data-tl="')).Count | Should -Be 2
        $script:demoRt['AFTER'] | Should -BeLike '*License Right-Sizing*'
        $script:demoRt['AFTER'] | Should -BeLike '*candidate changes*'
    }

    It 'Rewrites every cohort identity in the in-memory payload, keeping one identity per person' {
        $tl = @($script:demoState.tl)
        @($tl).Count | Should -Be 2
        foreach ($u in $tl) {
            "$($u.Name)" | Should -Not -BeLike '*Sentinelov*'
            "$($u.UPN)"  | Should -BeLike '*@redacted.local'
            "$($u.Dept)" | Should -Not -Be 'Sentinel Cartography'
        }
        # The person in BOTH surfaces keeps ONE identity: the package walk and the cohort walk
        # share DEMO_nameMap, so the second encounter reuses the first's character rather than
        # handing the same human a second name.
        $script:demoState.pkg.Name | Should -Not -BeLike '*Sentinelov*'
        $tl[0].Name | Should -Be $script:demoState.pkg.Name
        $tl[0].UPN  | Should -Be $script:demoState.pkg.UPN
        # ... and the cohort-only user is a DIFFERENT person, not collapsed into the same one.
        $tl[1].Name | Should -Not -Be $tl[0].Name
        # the pre-existing tenant-name protection still holds on this path
        $script:demoState.key | Should -Not -BeLike '*Real Tenant Name*'
    }

    It 'leaves the tenant-level packages'' licence rows untouched while it rewrites the person (Teams Rooms and the pool, client-side path)' {
        # CONTROL first: the same call rewrote the person in the package beside them.
        $script:demoState.pkg.UPN | Should -BeLike '*@redacted.local'
        $script:demoState.pkg.Name | Should -Not -BeLike '*Sentinelov*'
        $rooms = $script:demoState.rooms
        $rooms.UPN | Should -Be 'MEETING_ROOM' -Because 'a part number is not personal data and must not become a fake e-mail address'
        $rooms.Name | Should -Be 'Microsoft Teams Rooms Standard'
        $rooms.Dept | Should -Be '2 room(s)' -Because 'a room count must not be replaced by a department name'
        $pool = $script:demoState.pool
        $pool.UPN | Should -Be 'SPE_E3'
        $pool.Name | Should -Be 'Microsoft 365 E3'
        $pool.Dept | Should -Be '5 seat(s)'
    }
}

# ---- Post-processor UTF-8 BOM guard ---------------------------------------------------
# All FIVE post-processors carry `#Requires -PSEdition Core` AND em-dash/euro characters in
# their customer-facing strings. Without a BOM, Windows PowerShell 5.1 reads those bytes as
# ANSI, and a cp1252 quote byte inside an em-dash shatters parsing BEFORE the #Requires line
# can produce its clear "needs the Core edition" message -- the user gets a parser error instead.
# The BOM is therefore load-bearing, invisible in every diff, and trivially lost to any tool
# that rewrites a file as UTF-8-without-BOM (which most editors and scripts default to).
#
# M365-RemediationDoc.ps1 was missing from this list while carrying the identical exposure
# (verified: it has the #Requires line, non-ASCII string bytes, and the BOM). A guard that
# covers four of the five files leaves the fifth exactly as unprotected as if no guard existed.
Describe 'Post-processors keep their UTF-8 BOM (PowerShell 5.1 fails fast, not cryptically)' {
    It 'Starts <Name> with the EF BB BF byte-order mark' -ForEach @(
        @{ Name = 'M365-Heatmap.ps1' }
        @{ Name = 'M365-SummaryXLS.ps1' }
        @{ Name = 'M365-AssessmentDoc.ps1' }
        @{ Name = 'M365-RemediationPlan.ps1' }
        @{ Name = 'M365-RemediationDoc.ps1' }
    ) {
        $path = Join-Path (Split-Path -Parent $PSCommandPath) "..\postprocess\$Name"
        Test-Path -LiteralPath $path | Should -BeTrue -Because "$Name must exist to be guarded"
        $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path -LiteralPath $path))
        @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF) -Because "$Name mixes #Requires -PSEdition Core with non-ASCII string bytes -- without the BOM a 5.1 launch dies on a parser error instead of the edition message"
    }
}

# Task B6 (2026-07-25) -- same defect class + guard as M365-Heatmap.ps1's
# "emitted JavaScript syntax guard" Describe block in HeatmapHtml.Tests.ps1 (read
# that block's header comment for the full story: a PowerShell '' escape, valid
# only inside a REGULAR quoted string, does not collapse inside a here-string and
# silently corrupted a JS string literal, killing all client-side JS on the page).
# This dashboard emits its script the same way (interpolated @"..."@ head +
# appended literal @'...'@ body, concatenated at generation time inside
# New-RemediationPlanScriptHead + $literalJsBlock), so it carries the identical
# exposure and gets the identical guard.
#
# WHAT THIS GUARDS: every inline <script>...</script> block in the ACTUAL rendered
# (non-demo) HTML, parsed with `node --check`.
#
# WHAT THIS DOES NOT GUARD: `node --check` is SYNTAX-ONLY -- it never executes the
# script, so it cannot catch wrong variable/function names, runtime errors, or any
# logic bug that is grammatically valid JavaScript. It also does not cover inline
# HTML event-handler attributes (onclick="...") outside a <script> tag, and it is
# only run against the real (non -DemoOutput) file -- the demo file shares the same
# $literalJsBlock verbatim, so it is not independently exercised here.
Describe 'M365-RemediationPlan.ps1 -- emitted JavaScript syntax guard (node --check)' -Skip:(-not $script:hasNode) {

    BeforeAll {
        function script:Get-InlineScriptBlocks {
            param([string]$Html)
            # Matches <script> AND an attributed opening tag (e.g. <script type="module">,
            # <script defer>) so a future block using either never silently escapes this
            # guard's count/syntax check. Empty bodies are skipped explicitly -- an
            # external <script src="..."></script> reference would otherwise match with
            # a blank capture, trivially pass `node --check` (an empty file is valid JS),
            # and inflate $blocks.Count past the pinned "exactly 2 blocks" invariant.
            [regex]::Matches($Html, '(?s)<script[^>]*>(.*?)</script>') |
                ForEach-Object { $_.Groups[1].Value } |
                Where-Object { $_.Trim().Length -gt 0 }
        }

        # Real temp file OUTSIDE of TestDrive -- the finally block's explicit
        # Remove-Item is what proves no temp file can leak into the repo, not
        # Pester's TestDrive auto-cleanup.
        function script:Test-NodeScriptSyntax {
            param([string]$JsSource)
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-jscheck-$([guid]::NewGuid().ToString('N')).js")
            try {
                [System.IO.File]::WriteAllText($tmp, $JsSource, [System.Text.Encoding]::UTF8)
                $out = & node --check $tmp 2>&1
                return @{ ExitCode = $LASTEXITCODE; Output = ($out | Out-String) }
            } finally {
                Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'Emits exactly the two expected inline `<script> blocks (pre-paint theme boot + main dashboard script)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'jsguard-count')
        $html = Invoke-Renderer -Folder $folder
        $blocks = @(Get-InlineScriptBlocks -Html $html)
        $blocks.Count | Should -Be 2 -Because 'the pre-paint theme boot script and the main dashboard script are the only two inline <script> blocks this file emits'
    }

    It 'Every inline `<script> block is syntactically valid JavaScript (node --check)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'jsguard-syntax')
        $html = Invoke-Renderer -Folder $folder
        $blocks = @(Get-InlineScriptBlocks -Html $html)
        $blocks.Count | Should -BeGreaterThan 0 -Because 'the extraction regex must actually find the inline script blocks or this test proves nothing'

        foreach ($js in $blocks) {
            $result = Test-NodeScriptSyntax -JsSource $js
            $result.ExitCode | Should -Be 0 -Because "node --check reported a syntax error -- this only checks parseability, not runtime behavior:`n$($result.Output)"
        }
    }

    It 'Stays syntactically valid JavaScript with a Teams Rooms Pro to Basic package in the payload and the tenant predicate emitted (node --check)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'jsguard-rooms')
        [PSCustomObject]@{
            'SkuPartNumber' = 'Microsoft_Teams_Rooms_Pro'; 'Friendly Name' = 'Microsoft Teams Rooms Pro'; 'AppliesTo' = 'User'; 'CapabilityStatus' = 'Enabled'
            'Total' = 3; 'ConsumedUnits' = 3; 'Available' = 0; 'Monthly Unit Price (EUR)' = '34.70'
            'Next Lifecycle Date' = ''; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
        } | Export-Csv -Path (Join-Path $folder 'M365_SkuInventory_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        $html = Invoke-Renderer -Folder $folder
        $html | Should -Match '"TEAMS_ROOMS_BASIC"' -Because 'non-vacuity: the Rooms package is in the page being checked'
        $blocks = @(Get-InlineScriptBlocks -Html $html)
        $blocks.Count | Should -Be 2
        foreach ($js in $blocks) {
            $result = Test-NodeScriptSyntax -JsSource $js
            $result.ExitCode | Should -Be 0 -Because "node --check reported a syntax error -- this only checks parseability, not runtime behavior:`n$($result.Output)"
        }
    }
}

# Task K -- every column header in this dashboard's three tables is click-sortable. None of
# them was before: the affected-users table, the pool package's SKU pseudo-rows and the
# right-sizing candidates all rendered in a fixed order with no way to re-order them.
#
# The binding constraint here is row identity. Progress is stored per rowKey (package key +
# user key) and read back through an index attribute on the row, with the click handlers
# delegated onto #modal-content rather than bound per row. A sort that rebuilt rows -- or
# that re-numbered them -- would silently re-point every checkbox at a different user. The
# implementation therefore moves row NODES, and the runtime Describe below proves it on the
# markup the shipped renderer actually emits.
Describe 'M365-RemediationPlan.ps1 -- universal sortable table headers (task K)' {
    BeforeAll {
        $script:kRoot = Split-Path $PSCommandPath -Parent | Split-Path -Parent
        $script:kSrc  = Get-Content (Join-Path $script:kRoot 'postprocess\M365-RemediationPlan.ps1') -Raw
        $script:kHeat = Get-Content (Join-Path $script:kRoot 'postprocess\M365-Heatmap.ps1') -Raw
    }

    It 'Marks all three tables sortable' {
        # Every table this dashboard renders, pinned by its own header row so a dropped marker
        # names the table it was dropped from. There is no fourth table -- the per-user
        # drill-down renders its licences and its evidence stack as lists, not tables.
        $pins = @(
            '<table class="modal-table lsort"><thead><tr><th class="chk-cell"></th><th>User</th><th>Current base</th><th>Candidate base</th>'
            "<table class=`"modal-table lsort`"><thead><tr>' + selectAllTh + '<th>Name</th><th>' + seatsHead + '</th>"
            "<table class=`"modal-table lsort`"><thead><tr>' + selectAllTh + '<th>Name</th><th>UPN</th>"
        )
        foreach ($p in $pins) { $script:kSrc.Contains($p) | Should -BeTrue -Because "this table must be sortable: $p" }
        ([regex]::Matches($script:kSrc, 'class="modal-table lsort"')).Count | Should -Be 3 `
            -Because 'the right-sizing candidates, the pool SKU rows and the affected-users table -- and nothing else renders a table'
        ([regex]::Matches($script:kSrc, '<table class="modal-table">')).Count | Should -Be 0 `
            -Because 'an unmarked modal table would be the one table a reader cannot re-order'
    }

    It 'Ships the sort helpers byte-identical to the heatmap copy' {
        # These two files deliberately duplicate shared helpers (cleanBody, extractAmount,
        # formatRecBody already do) instead of sharing a source file. A KEEP-IN-SYNC comment
        # alone is a weaker guarantee than a test, so the whole block is compared.
        $rx = '// ---- Universal sortable table headers[\s\S]*?\r?\n\}\);\r?\n'
        $a = [regex]::Match($script:kSrc, $rx).Value
        $b = [regex]::Match($script:kHeat, $rx).Value
        $a | Should -Not -BeNullOrEmpty -Because 'the remediation dashboard must carry the block'
        $b | Should -Not -BeNullOrEmpty -Because 'the heatmap must carry the block'
        $a.Length | Should -BeGreaterThan 3000 -Because 'a truncated capture would make the comparison meaningless'
        $a | Should -BeExactly $b -Because 'the two copies must not drift'
    }

    It 'Keeps the header hover on tokens both themes define' {
        # These th are not position:sticky (unlike the heatmap's), so the hover can use one of
        # the shared translucent overlay tokens -- and it has to be a token, or the hover keeps
        # its dark value while the page is light. The class guard in HeatmapHtml.Tests.ps1
        # sweeps this rule too; this pins the specific choice.
        $script:kSrc.Contains('.modal-table.lsort th:hover{background:var(--overlay-2)}') | Should -BeTrue
        $script:kSrc.Contains('.modal-table.lsort th{cursor:pointer;user-select:none}') | Should -BeTrue
        $script:kSrc.Contains('.modal-table.lsort th.lsort-active::after{opacity:1}') | Should -BeTrue
        $script:kSrc.Contains('.modal-table.lsort th.lsort-asc::after{transform:rotate(180deg)}') | Should -BeTrue
        $script:kSrc.Contains(".modal-table.lsort th::after{content:'" + [char]0x5C + "25BC'") | Should -BeTrue
        # The progress column's header now carries that caret next to its select-all box, on
        # one line -- without the nowrap the caret dropped under the box and pushed the whole
        # header row from 30px to 48px (measured in a browser).
        $script:kSrc.Contains('.modal-table th.chk-cell,.modal-table td.chk-cell{width:48px') | Should -BeTrue
        $script:kSrc.Contains('.modal-table th.chk-cell{white-space:nowrap}') | Should -BeTrue
        # Every OTHER header carries its caret out of the flow. These headers wrap (the
        # heatmap's are nowrap), and in flow the caret pushed the right-sizing modal's header
        # block from 65px to 83px; reserving its width in the padding keeps all three tables
        # at exactly the header height they had before the columns became sortable.
        $script:kSrc.Contains('.modal-table.lsort th:not(.chk-cell){position:relative;padding-right:16px}') | Should -BeTrue
        $script:kSrc.Contains('.modal-table.lsort th:not(.chk-cell)::after{position:absolute;right:4px;top:8px;margin-left:0}') | Should -BeTrue
    }

    It 'keeps the existing primary rankings and resolves equal values by name and identifier' {
        $script:kSrc | Should -Match "return String\(a\.Name \|\| a\.UPN \|\| ''\)\.localeCompare\(String\(b\.Name \|\| b\.UPN \|\| ''\), 'en-US'\)"
        $script:kSrc | Should -Match "\|\| String\(a\.UPN \|\| ''\)\.localeCompare\(String\(b\.UPN \|\| ''\), 'en-US'\)"
        $script:kSrc | Should -Match 'return \(Number\(b\.SavingsEUR\) \|\| 0\) - \(Number\(a\.SavingsEUR\) \|\| 0\) \|\| compareNames\(a, b\);'
        $script:kSrc | Should -Match ': compareNames\);'
        # Operand order, not just the two operands: '.*-.*' matches a - b as readily as b - a,
        # so it passed whether the shortlist ran biggest-first or smallest-first. Pinned the way
        # the card's own comparator assertion above already does it.
        $script:kSrc | Should -Match 'DeltaBaseAnnualEUR \|\| 0\) - Number\(a\.DeltaBaseAnnualEUR' `
            -Because 'the right-sizing shortlist stays delta-descending'
        ([regex]::Matches($script:kSrc, 'lsortApply\(')).Count | Should -Be 3 `
            -Because 'the definition plus exactly two callers -- lsortReapply and lsortHeaderClick -- so nothing sorts on its own'
    }

    It 'Lets the select-all control keep its own click' {
        # The progress column's header holds a real widget. The column is still sortable, but
        # ticking select-all must never also re-order the table under the reader's hand.
        $script:kSrc.Contains("if (t.closest('[data-chk-all],a,button,input,select,label')) { return; }") | Should -BeTrue
        $script:kSrc.Contains('data-chk-all="1"') | Should -BeTrue -Because 'the widget this carve-out names must actually exist'
    }

    It 'Keeps row identity in the markup a sort re-orders' {
        # The sort moves row nodes, so everything that identifies a row has to live ON the row:
        # its index attribute and its own checkbox. Both are pinned here because the runtime
        # Describe below reads them back out of the rendered markup.
        $script:kSrc.Contains("'<tr class=`"u-row' + (done ? ' done' : '') + '`" data-u=`"' + ui + '`">'") | Should -BeTrue
        $script:kSrc.Contains("'<td class=`"chk-cell`"><span class=`"row-chk' + (done ? ' done' : '') + '`" data-chk=`"1`" data-u=`"' + ui + '`"") | Should -BeTrue
        $script:kSrc.Contains("var row = e.target.closest('tr.u-row');") | Should -BeTrue `
            -Because 'the row drill-down is delegated onto a stable parent, which is why re-ordering rows is safe'
    }
}

Describe 'M365-RemediationPlan.ps1 -- .chip-users follows the theme (task K review-round cosmetic)' {
    # The nit: .chip-users was the ONE chip with a hardcoded text colour (#d0d0e8) and a
    # background token (--purple-dim) the light block never restates -- the PR #216
    # header-hover class of half-applied theme. In the light theme the "N user(s)" chip
    # painted the page's single opaque dark-purple pill, with pale lavender text, inside
    # white cards while every sibling chip (risk/deadline) followed the theme. Pure CSS fix:
    # the rule resolves through its own token pair, defined in BOTH theme blocks.
    BeforeAll {
        $script:cuSrc = Get-Content (Join-Path (Split-Path $PSCommandPath -Parent | Split-Path -Parent) 'postprocess\M365-RemediationPlan.ps1') -Raw
    }

    It 'Resolves both chip colours through tokens BOTH theme blocks define -- no literal colour left in the rule' {
        $rule = [regex]::Match($script:cuSrc, '\.chip-users\{[^}]*\}').Value
        $rule | Should -Not -BeNullOrEmpty -Because 'the chip rule must exist'
        $rule | Should -Be '.chip-users{background:var(--chip-users-bg);color:var(--chip-users-fg)}'
        $rule | Should -Not -Match '--purple-dim' -Because 'that token is declared only in the dark block, so it paints the dark fill in light mode (the PR #216 lesson)'
        $rule | Should -Not -Match '#[0-9a-fA-F]{3,6}' -Because 'a literal colour cannot follow the theme'

        $dark  = [regex]::Match($script:cuSrc, '(?s):root\{(.*?)\}').Groups[1].Value
        $light = [regex]::Match($script:cuSrc, '(?s):root\[data-theme="light"\]\{(.*?)\}').Groups[1].Value
        $dark  | Should -Not -BeNullOrEmpty
        $light | Should -Not -BeNullOrEmpty
        foreach ($t in @('--chip-users-bg', '--chip-users-fg')) {
            $dark  | Should -Match ([regex]::Escape($t) + '\s*:') -Because "the dark theme must define $t"
            $light | Should -Match ([regex]::Escape($t) + '\s*:') -Because "the light theme must restate $t, or the chip keeps its dark colours while the page is light"
        }
    }

    It 'Dark keeps the shipped look byte-for-byte; light matches the sibling chip idiom' {
        # PR #216 precedent: dark is pinned to the values this chip has always painted, so the
        # fix provably changed nothing for dark-theme viewers.
        $dark = [regex]::Match($script:cuSrc, '(?s):root\{(.*?)\}').Groups[1].Value
        # CodeRabbit PR #220: a LATER duplicate declaration wins in CSS while Should -Match
        # still finds the pinned one -- so pin exactly ONE declaration per token per block.
        foreach ($cuTok in @('--chip-users-bg', '--chip-users-fg')) {
            ([regex]::Matches($dark, [regex]::Escape($cuTok) + '\s*:')).Count | Should -Be 1 -Because "a second $cuTok declaration in the dark block would silently override the pinned value"
        }
        $dark | Should -Match '--chip-users-bg:#362878' -Because 'the dark background is --purple-dim''s dark value, unchanged'
        $dark | Should -Match '--chip-users-fg:#d0d0e8' -Because 'the dark text is the previously hardcoded lavender, unchanged'
        # Light: translucent purple dim (the light --purple-glow value) + the report purple as
        # text -- the same translucent-dim + saturated-tone idiom as chip-risk-* / chip-deadline.
        $light = [regex]::Match($script:cuSrc, '(?s):root\[data-theme="light"\]\{(.*?)\}').Groups[1].Value
        foreach ($cuTok in @('--chip-users-bg', '--chip-users-fg')) {
            ([regex]::Matches($light, [regex]::Escape($cuTok) + '\s*:')).Count | Should -Be 1 -Because "a second $cuTok declaration in the light block would silently override the pinned value"
        }
        $light | Should -Match '--chip-users-bg:rgba\(72,52,154,\.12\)' -Because 'light background follows the sibling chips'' translucent-dim idiom'
        $light | Should -Match '--chip-users-fg:#48349a' -Because 'light text is the report purple (--p-purple''s value): 7.7:1 on the dimmed card fill, vs the lavender''s unreadable pale-on-pale'
    }
}

# Runs the SHIPPED renderer and the SHIPPED sort helpers -- both lifted out of a rendered
# fixture report, never copies kept here -- so the row-identity claim is tested on the exact
# markup a customer's dashboard emits rather than on a hand-written imitation of it.
Describe 'M365-RemediationPlan.ps1 -- sorting keeps progress bound to its own row (node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        # Five users behind one action, so the affected-users table has enough rows for an
        # ordering to be unambiguous. Names are deliberately out of alphabetical order in the
        # CSV so "renders A->Z" is a real claim about the renderer, not about the fixture.
        $folder = Join-Path $TestDrive 'lsort-rows'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $names = 'Delta Person', 'Alpha Person', 'Echo Person', 'Bravo Person', 'Charlie Person'
        $i = 0
        $rows = foreach ($n in $names) {
            $i++
            [PSCustomObject]@{
                'User Principal Name' = "u$i@contoso.com"; 'Display Name' = $n; 'Department' = 'IT'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = "$($i * 100)"
                'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'
                'Annual License Cost (EUR)' = "$($i * 100)"
                'Assessment' = 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed.'
            }
        }
        $rows | Export-Csv -Path (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        # Three unassigned-seat SKUs, deliberately shaped so both pool columns discriminate:
        # the seat counts straddle a decade boundary (2 / 12 / 5) where a text compare puts 12
        # first, and the euro amounts straddle a thousands separator (de-DE '1.986' vs '794')
        # where a text compare puts 1.986 last.
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
            [PSCustomObject]@{
                'SkuPartNumber' = 'ENTERPRISEPACK'; 'Friendly Name' = 'Office 365 E3'; 'AppliesTo' = 'User'
                'Total' = 50; 'ConsumedUnits' = 38; 'Available' = 12
                'Monthly Unit Price (EUR)' = '13.79'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
            [PSCustomObject]@{
                'SkuPartNumber' = 'STANDARDPACK'; 'Friendly Name' = 'Office 365 E1'; 'AppliesTo' = 'User'
                'Total' = 20; 'ConsumedUnits' = 18; 'Available' = 2
                'Monthly Unit Price (EUR)' = '8.20'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path (Join-Path $folder 'M365_SkuInventory_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        $script:kRowsHtml = Invoke-Renderer -Folder $folder

        function script:Get-KJs {
            param([string]$Html, [string[]]$Patterns)
            $out = foreach ($p in $Patterns) {
                $m = [regex]::Match($Html, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered HTML" }
                $m.Value
            }
            return ($out -join "`n")
        }

        $script:kLift = Get-KJs -Html $script:kRowsHtml -Patterns @(
            '(?:const|var) REMPLAN += [\s\S]*?;\r?\n',
            'var LSORT_NOVALUE = [^\r\n]*',
            'var LSORT_ISO  = [^\r\n]*',
            'var LSORT_DMY  = [^\r\n]*',
            'function lsortCellText\(td\) \{[\s\S]*?\r?\n\}',
            'function lsortNum\(s\) \{[\s\S]*?\r?\n\}',
            'function lsortDate\(s\) \{[\s\S]*?\r?\n\}',
            'function lsortOrder\(vals, dir\) \{[\s\S]*?\r?\n\}',
            'function lsortApply\(table, col, dir\) \{[\s\S]*?\r?\n\}',
            'function lsortHeaderClick\(th, table\) \{[\s\S]*?\r?\n\}',
            'function escHtml\(s\) \{[\s\S]*?\r?\n\}',
            'function asArray\(x\)[^\r\n]*',
            'function isTenantPkg\(p\)[^\r\n]*',
            'function fmtEur\(n\) \{[\s\S]*?\r?\n\}',
            'function riskChip\([\s\S]*?\r?\n\}',
            'function progressBarHtml\([\s\S]*?\r?\n\}',
            'function userKeyOf\([^\r\n]*',
            'function pkgKeyOf\([^\r\n]*',
            'function rowKey\([^\r\n]*',
            'function pkgKeys\([^\r\n]*',
            'function progCount\([^\r\n]*',
            'function progIsDone\([^\r\n]*',
            'function crossTileHint\([\s\S]*?\r?\n\}',
            'function renderPackageModal\(p, isCompliance\) \{[\s\S]*?\r?\n\}'
        )

        # Everything renderPackageModal reaches for that is pure page chrome, plus a DOM stub
        # and a reader that turns its emitted markup back into the row objects lsortApply works
        # on. The reader is deliberately dumb: it only records what identifies a row (its index
        # attribute) and what a sort must preserve (each cell's text and the checkbox state).
        $script:kPre = @'
var PROGRESS = {}, USER_OCCUR = {}, DEMO_applied = false;
var _rsModalActive = false, _modalPkg = null, _modalIsComp = false, _modalUsers = [];
function updateModalProgress(){} function updateSelectAllState(){}
function renderPhases(){} function renderProgressToolbar(){}
function CL(s){this._s=(s||'').split(/\s+/).filter(Boolean);}
CL.prototype.contains=function(c){return this._s.indexOf(c)>=0;};
CL.prototype.add=function(c){if(!this.contains(c))this._s.push(c);};
CL.prototype.remove=function(c){var i=this._s.indexOf(c);if(i>=0){this._s.splice(i,1);}};
var __els={};
var document={
  getElementById:function(id){ if(!__els[id]){__els[id]={innerHTML:'',classList:new CL('')};} return __els[id]; },
  createDocumentFragment:function(){return {__frag:true,children:[],appendChild:function(n){this.children.push(n);}};},
  addEventListener:function(){}
};
function txt(h){return h.replace(/<[^>]*>/g,'').replace(/&amp;/g,'&').replace(/&#39;/g,"'").trim();}
function Cell(inner,attrs){this._i=inner;this._a=attrs||'';this.textContent=txt(inner);}
Cell.prototype.getAttribute=function(n){
  var m=new RegExp(n+'="([^"]*)"').exec(this._a);return m?m[1]:null;};
// Honours the selector it is handed: it answers only when the cell's own span really
// carries one of the requested attributes. Ignoring the argument made the progress-column
// assertion unfailable -- a lsortCellText selector that matches nothing in a real browser
// still got a span back here. Attribute names are read out of the selector rather than
// listed, so [data-chk] and [data-rs-chk] are both discriminated without an allow-list.
Cell.prototype.querySelector=function(sel){
  var m=/<span ([^>]*)>/.exec(this._i);
  if(!m){return null;}
  var tag=m[1];
  var hit=String(sel||'').split(',').some(function(one){
    var a=/^\s*\[([A-Za-z-]+)\]\s*$/.exec(one);
    return a ? tag.indexOf(a[1]+'=')>=0 : false;});
  if(!hit){return null;}
  var c=/class="([^"]*)"/.exec(tag);
  return {classList:new CL(c?c[1]:'')};};
function Row(u,cells){this.u=u;this.cells=cells;this.parentNode=null;}
function Body(rows){var self=this;this.rows=rows;rows.forEach(function(r){r.parentNode=self;});}
Body.prototype.appendChild=function(n){var self=this;var list=(n&&n.__frag)?n.children:[n];
  list.forEach(function(r){if(r.parentNode){var i=r.parentNode.rows.indexOf(r);if(i>=0){r.parentNode.rows.splice(i,1);}}
  r.parentNode=self;self.rows.push(r);});};
function Th(i){this.cellIndex=i;this.classList=new CL('');}
function Table(rows,ncols){this.tBodies=[new Body(rows)];this._a={};var hdr={cells:[]};
  for(var i=0;i<ncols;i++){var t=new Th(i);t.parentNode=hdr;hdr.cells.push(t);}
  this.tHead={rows:[hdr]};}
Table.prototype.getAttribute=function(n){return Object.prototype.hasOwnProperty.call(this._a,n)?this._a[n]:null;};
Table.prototype.setAttribute=function(n,v){this._a[n]=v;};
function readTable(html){
  var t=/<table class="modal-table lsort">[\s\S]*?<\/table>/.exec(html)[0];
  var body=/<tbody>([\s\S]*?)<\/tbody>/.exec(t)[1];
  var rows=[], rx=/<tr([^>]*)>([\s\S]*?)<\/tr>/g, m;
  while((m=rx.exec(body))){
    var cells=[], crx=/<td([^>]*)>([\s\S]*?)<\/td>/g, c;
    while((c=crx.exec(m[2]))){cells.push(new Cell(c[2],c[1]));}
    // Pool rows carry no data-u on the <tr> (they are SKUs, not users); fall back to the
    // rendered position so the same reader serves both tables.
    var du=/data-u="(\d+)"/.exec(m[1]);
    rows.push(new Row(du?du[1]:String(rows.length), cells));
  }
  return new Table(rows, rows[0].cells.length);
}
function names(t){return t.tBodies[0].rows.map(function(r){return r.cells[1].textContent;});}
function idxs(t){return t.tBodies[0].rows.map(function(r){return r.u;});}
function doneNames(t){return t.tBodies[0].rows.filter(function(r){
  var c=r.cells[0].querySelector('[data-chk]'); return c&&c.classList.contains('done');})
  .map(function(r){return r.cells[1].textContent;}).sort();}
'@

        function script:Invoke-KRemNode {
            param([string]$Body)
            $js = $script:kPre + "`n" + $script:kLift + "`n" + $Body
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-rmlsort-$([guid]::NewGuid().ToString('N')).js")
            try {
                [System.IO.File]::WriteAllText($tmp, $js, [System.Text.Encoding]::UTF8)
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                return $raw.Trim()
            } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
        }

        $script:kFind = @'
function findPool(){
  var phs = asArray(REMPLAN.Phases);
  for (var i=0;i<phs.length;i++){
    var pks = asArray(phs[i].Packages);
    for (var j=0;j<pks.length;j++){
      if (asArray(pks[j].Tags).indexOf('UNASSIGNED_POOL') >= 0) { return pks[j]; }
    }
  }
  throw new Error('no unassigned-pool package in the fixture plan');
}
function findPkg(){
  var phs = asArray(REMPLAN.Phases);
  for (var i=0;i<phs.length;i++){
    var pks = asArray(phs[i].Packages);
    for (var j=0;j<pks.length;j++){
      if (asArray(pks[j].Users).length >= 5 && asArray(pks[j].Tags).indexOf('UNASSIGNED_POOL') < 0) { return pks[j]; }
    }
  }
  throw new Error('no five-user package in the fixture plan');
}
'@
    }

    It 'Renders the affected-users table A->Z and only re-orders it on a click' {
        $out = Invoke-KRemNode -Body ($script:kFind + @'
var p = findPkg();
renderPackageModal(p, false);
var t = readTable(document.getElementById('modal-content').innerHTML);
console.log(JSON.stringify(names(t)));
'@)
        $out | Should -Be '["Alpha Person","Bravo Person","Charlie Person","Delta Person","Echo Person"]' `
            -Because 'the CSV order is Delta/Alpha/Echo/Bravo/Charlie, so this is the renderer sorting, not the fixture'
    }

    It 'Keeps every checkbox attached to its own user through a sort' {
        # Two users are marked addressed BEFORE the render, so their state is in the markup.
        # After sorting by Name descending and then by the progress column, the SAME two users
        # must still be ticked -- and each row must still carry the index attribute it was
        # rendered with, because that index is what the delegated click handler resolves back
        # to a user and a rowKey.
        $out = Invoke-KRemNode -Body ($script:kFind + @'
var p = findPkg(), us = asArray(p.Users);
var picked = us.filter(function(u){ return u.Name === 'Bravo Person' || u.Name === 'Echo Person'; });
picked.forEach(function(u){ PROGRESS[rowKey(p, false, u)] = true; });
renderPackageModal(p, false);
var t = readTable(document.getElementById('modal-content').innerHTML);
var before = { names: names(t), idxs: idxs(t), done: doneNames(t) };
var th = t.tHead.rows[0].cells;
lsortHeaderClick(th[1], t);            // Name, ascending -- already the rendered order
lsortHeaderClick(th[1], t);            // Name, descending
var desc = { names: names(t), idxs: idxs(t), done: doneNames(t) };
lsortHeaderClick(th[0], t);            // progress column: done first
var chk = { names: names(t), done: doneNames(t) };
console.log(JSON.stringify([before, desc, chk]));
'@)
        $expected = '[' +
            '{"names":["Alpha Person","Bravo Person","Charlie Person","Delta Person","Echo Person"],"idxs":["0","1","2","3","4"],"done":["Bravo Person","Echo Person"]},' +
            '{"names":["Echo Person","Delta Person","Charlie Person","Bravo Person","Alpha Person"],"idxs":["4","3","2","1","0"],"done":["Bravo Person","Echo Person"]},' +
            '{"names":["Echo Person","Bravo Person","Delta Person","Charlie Person","Alpha Person"],"done":["Bravo Person","Echo Person"]}]'
        $out | Should -Be $expected -Because 'reversing the table must reverse the index attributes with it, and the two ticked users must stay ticked'
    }

    It 'Sorts a RENDERED pool table by seats and by euros, both by value' {
        # Driven off the markup renderPackageModal actually emits for the unassigned-seat
        # package, not off hand-written literals: a change to the euro format, to the seat
        # wording, or to either column's position has to be able to fail this.
        #
        # The seat cell reads "N seat(s)" -- a number with its unit beside it, which no numeric
        # parser can read, so the column fell back to a text compare and put 12 above 5. The cell
        # keeps its wording and hands the sorter the bare count in data-sort.
        #
        # Both orderings are asserted against the NUMERIC sort of the values actually rendered,
        # and each carries its own non-vacuity check: the lexical order of those same values has
        # to differ, or the assertion could not tell the two apart.
        $out = Invoke-KRemNode -Body ($script:kFind + @'
var p = findPool();
renderPackageModal(p, false);
var html = document.getElementById('modal-content').innerHTML;
var t = readTable(html);
function col(i){ return t.tBodies[0].rows.map(function(r){ return r.cells[i].textContent; }); }
// The reference ordering is computed with the SHIPPED helpers over the REAL rendered cells,
// so it reads each column exactly the way the sorter does -- the seat column through its
// data-sort key, the euro column through its text.
function keyed(i){ return t.tBodies[0].rows.map(function(r){
  return { text: r.cells[i].textContent, key: lsortCellText(r.cells[i]) }; }); }
var seatsK = keyed(2), eurosK = keyed(3);
function byNum(k){ return k.slice().sort(function(x,y){ return lsortNum(x.key)-lsortNum(y.key); })
  .map(function(o){ return o.text; }); }
function byText(k){ return k.map(function(o){ return o.text; }).sort(); }
var seats = col(2), euros = col(3);
// Every seat cell keeps its unit AND carries its own bare count.
var seatCells = html.match(/<td data-sort="[^"]*">[^<]*<\/td>/g) || [];
var stamped = seatCells.map(function(c){
  var m = /<td data-sort="([^"]*)">([^<]*)<\/td>/.exec(c);
  return { sort: m[1], text: m[2], agrees: m[1] === m[2].replace(/[^0-9-]/g, '') };
});
var th = t.tHead.rows[0].cells;
lsortHeaderClick(th[2], t); var seatsAsc = col(2);
lsortHeaderClick(th[3], t); var eurosAsc = col(3);
lsortHeaderClick(th[3], t); var eurosDesc = col(3);
console.log(JSON.stringify({
  rows: seats.length,
  stamped: stamped,
  unitKept: seats.every(function(v){ return /\bseats?$/.test(v); }),
  seatsAscIsNumeric: JSON.stringify(seatsAsc) === JSON.stringify(byNum(seatsK)),
  seatsLexicalDiffers: JSON.stringify(byNum(seatsK)) !== JSON.stringify(byText(seatsK)),
  eurosAscIsNumeric: JSON.stringify(eurosAsc) === JSON.stringify(byNum(eurosK)),
  eurosLexicalDiffers: JSON.stringify(byNum(eurosK)) !== JSON.stringify(byText(eurosK)),
  eurosReverses: JSON.stringify(eurosDesc) === JSON.stringify(byNum(eurosK).reverse()),
  seatsAsc: seatsAsc, eurosAsc: eurosAsc
}));
'@)
        $r = $out | ConvertFrom-Json
        $r.rows | Should -BeGreaterThan 2 -Because 'a one-row table has no order to get wrong'
        $r.unitKept | Should -BeTrue -Because 'the unit remains visible and uses a natural singular or plural'
        @($r.stamped).Count | Should -Be $r.rows -Because 'every seat cell carries a sort key'
        @($r.stamped | Where-Object { -not $_.agrees }) | Should -BeNullOrEmpty `
            -Because 'the sort key and the rendered wording both come from the same value'
        $r.seatsLexicalDiffers | Should -BeTrue `
            -Because 'if these rendered seat counts sorted the same either way the assertion below would be vacuous'
        $r.seatsAscIsNumeric | Should -BeTrue -Because 'a text compare would lead with 12 seat(s)'
        $r.eurosLexicalDiffers | Should -BeTrue `
            -Because 'if these rendered amounts sorted the same either way the assertion below would be vacuous'
        $r.eurosAscIsNumeric | Should -BeTrue `
            -Because 'pool amounts print en-GB, where the comma is a thousands separator and a text compare misreads it'
        $r.eurosReverses | Should -BeTrue -Because 'the second click reverses the column'
    }

    It 'Renders the Teams Rooms package as LICENCE rows: a Rooms column, biggest saving first, licence wording (CONTROL: the pool keeps its own)' {
        $out = Invoke-KRemNode -Body ($script:kFind + @'
var rooms = { Action: 'Move Teams Rooms Pro devices to the free Basic licence', Tags: ['TEAMS_ROOMS_BASIC'], RiskClass: 'Low',
  SavingsEUR: 9790, UserCount: 3, Prerequisites: [], Steps: '', VerificationQuestion: '',
  Users: [
    { UPN: 'MTR_PREM', Name: 'Microsoft Teams Rooms Premium', Dept: '2 room(s)', SavingsEUR: 0 },
    { UPN: 'MEETING_ROOM', Name: 'Microsoft Teams Rooms Standard', Dept: '10 room(s)', SavingsEUR: 2850 },
    { UPN: 'Microsoft_Teams_Rooms_Pro', Name: 'Microsoft Teams Rooms Pro', Dept: '20 room(s)', SavingsEUR: 6940 } ] };
function heads(html) {
  var out = [], rx = /<th>([^<]*)<\/th>|<th class="num">([^<]*)<\/th>/g, m;
  while ((m = rx.exec(html))) { out.push(m[1] !== undefined ? m[1] : m[2]); }
  return out;
}
function summarize(p) {
  renderPackageModal(p, false);
  var html = document.getElementById('modal-content').innerHTML;
  var t = readTable(html);
  var label = /<div class="m-label">((?:License products|Room licenses|Affected accounts) \(\d+\)[^<]*)<\/div>/.exec(html);
  var ph = /placeholder="([^"]*)"/.exec(html);
  return { heads: heads(html), names: names(t), label: label ? label[1] : null, placeholder: ph ? ph[1] : null };
}
console.log(JSON.stringify({ rooms: summarize(rooms), pool: summarize(findPool()) }));
'@)
        $r = $out | ConvertFrom-Json
        @($r.rooms.heads) | Should -Contain 'Rooms'
        @($r.rooms.heads) | Should -Not -Contain 'Unassigned seats' -Because 'a room count is not an unassigned-seat count'
        @($r.rooms.names) | Should -Be @('Microsoft Teams Rooms Pro', 'Microsoft Teams Rooms Standard', 'Microsoft Teams Rooms Premium') -Because 'largest saving first, as the pool lists its SKUs'
        $r.rooms.label | Should -Be 'Room licenses (3)'
        $r.rooms.placeholder | Should -Be 'Filter by license name…'
        # CONTROL: the pool package beside it is unchanged.
        @($r.pool.heads) | Should -Contain 'Unassigned seats'
        @($r.pool.heads) | Should -Not -Contain 'Rooms'
        $r.pool.label | Should -BeLike 'License products (*)'
        $r.pool.placeholder | Should -Be 'Filter by product name…'
    }
}

# Power BI activity evidence in the per-user detail view (PR A task 3). Same three-state
# contract as the heatmap's user modal, and it is the whole point of these tests: '' (a
# pre-PR-A or trimmed CSV) and 'Unmeasured' (the activity log was never collected) must
# render NOTHING, because the only other reading -- "no activity recorded", or an events
# count of 0 -- states a measured absence on data nobody collected, and that verdict is
# exactly what 176 books a real card on.
Describe 'M365-RemediationPlan.ps1 -- Power BI activity in the per-user detail view (PR A)' {
    BeforeAll {
        # Both rows keep a MAPPED savings tag (DISABLED_ACCOUNT / DORMANT) so each lands in a
        # real package with a drill-down behind it; the Power BI columns are evidence carried
        # alongside, independent of which action claims the seat.
        function script:New-PbiFixtureRun {
            param([string]$Folder, [string]$Ts = '20990101_000000')
            New-Item -ItemType Directory -Path $Folder -Force | Out-Null
            @(
                [PSCustomObject]@{
                    'User Principal Name' = 'pbimeasured@contoso.com'; 'Display Name' = 'Pbi Measured'; 'Department' = 'Finance'
                    'All Tags' = 'DISABLED_ACCOUNT'
                    'Estimated Annual Savings (EUR)' = '500'; 'Estimated Compliance Cost (EUR)' = '0'
                    'Assigned Licenses' = 'Power BI Pro'; 'Annual License Cost (EUR)' = '500'
                    'Assessment' = 'Account sign-in is blocked. Review whether the license can be removed.'
                    'Power BI Role' = 'Viewer'; 'Power BI Events' = '12'
                    'Power BI Last Activity' = '2026-08-20T10:00:00Z'; 'Power BI Clients' = 'Power BI Web; Teams'
                    # CSV column 104 (spec D item D3). 'Yes' here: this row holds Power BI Pro,
                    # which is what makes its activity evidence evidence.
                    'Power BI Entitlement' = 'Yes'
                }
                [PSCustomObject]@{
                    'User Principal Name' = 'pbiunmeasured@contoso.com'; 'Display Name' = 'Pbi Unmeasured'; 'Department' = 'IT'
                    'All Tags' = 'DORMANT'
                    'Estimated Annual Savings (EUR)' = '300'; 'Estimated Compliance Cost (EUR)' = '0'
                    'Assigned Licenses' = 'Office 365 E1'; 'Annual License Cost (EUR)' = '300'
                    'Assessment' = 'No interactive sign-in for 95 days. Review whether the license is still needed.'
                    'Power BI Role' = 'Unmeasured'; 'Power BI Events' = ''
                    'Power BI Last Activity' = ''; 'Power BI Clients' = ''
                    # Office 365 E1 bundles no Power BI Pro, so this row is a determined
                    # non-holder -- but its ROLE is 'Unmeasured', so the activity axis hides it
                    # first and the entitlement gate is never what decides this one.
                    'Power BI Entitlement' = 'No'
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

        # REMPLAN is emitted as ONE line, so the outermost braces on that line are the whole
        # payload -- and reading it this way keeps these tests free of the escaped-regex class
        # that silently turns a guard vacuous.
        function script:Get-RemplanPayload {
            param([string]$Html)
            $line = @($Html -split "`n" | Where-Object { $_ -like 'const REMPLAN =*' })[0]
            if (-not $line) { throw 'no const REMPLAN line in the rendered file' }
            $i = $line.IndexOf('{'); $j = $line.LastIndexOf('}')
            return ($line.Substring($i, $j - $i + 1) | ConvertFrom-Json)
        }

        function script:Get-PbiPkgUsers {
            param($Payload)
            return @($Payload.Phases | ForEach-Object { $_.Packages } |
                Where-Object { @($_.Tags) -notcontains 'UNASSIGNED_POOL' } |
                ForEach-Object { $_.Users })
        }

        # CodeRabbit PR #244: the assertions in this Describe read literals out of the WHOLE
        # emitted page, so they cannot tell whether a literal sits inside pbiActivitySection or
        # anywhere else in ~4,000 lines of JS. If the renderer read `u.Role` instead of
        # `u.PbiRole`, every one of them still passed while the measured fixture rendered no
        # Power BI section at all. Slicing the function body out first scopes the reads to the
        # function that has to perform them.
        #
        # The body ends at the first newline-then-closing-brace after the declaration: the
        # emitted JS indents every body line by two and puts the function's own `}` at column
        # zero. The `\n}` form matches CRLF too (the emitted text carries the here-string's
        # own \r\n), so this does not depend on the checkout's line endings.
        function script:Get-PbiSectionBody {
            param([string]$Html)
            $marker = 'function pbiActivitySection(u) {'
            $s = $Html.IndexOf($marker)
            if ($s -lt 0) { throw 'pbiActivitySection is not in the rendered page' }
            $e = $Html.IndexOf("`n}", $s)
            if ($e -le $s) { throw 'pbiActivitySection has no closing brace at column zero' }
            return $Html.Substring($s, $e - $s)
        }

        $script:pbiHtml    = Invoke-Renderer -Folder (New-PbiFixtureRun -Folder (Join-Path $TestDrive 'pbi-detail'))
        $script:pbiPayload = Get-RemplanPayload -Html $script:pbiHtml
        $script:pbiUsers   = Get-PbiPkgUsers -Payload $script:pbiPayload
        $script:pbiBody    = Get-PbiSectionBody -Html $script:pbiHtml
    }

    It 'Ships the four engine fields onto the package user entries in the payload' {
        @($script:pbiUsers).Count | Should -BeGreaterThan 1 -Because 'both fixture users must reach a package, or the two states below are not both exercised'
        $measured = @($script:pbiUsers | Where-Object { "$($_.UPN)" -eq 'pbimeasured@contoso.com' })
        @($measured).Count | Should -Be 1
        $measured[0].PbiRole    | Should -Be 'Viewer'
        $measured[0].PbiEvents  | Should -Be '12'
        $measured[0].PbiClients | Should -Be 'Power BI Web; Teams'
        # ConvertFrom-Json TRAP: PowerShell re-types an ISO-8601-looking JSON *string* into a
        # [datetime], whose own ToString() then follows the HOST CULTURE ('08/20/2026 ...' on
        # this box) even though the file carries the CSV's own text. Hence the explicit cast +
        # format, and hence the date is asserted twice: the parsed value on its calendar date
        # (all the renderer ever slices out), and the raw file on the exact string, which is
        # the actual engine contract.
        ([datetime]$measured[0].PbiLast).ToUniversalTime().ToString('yyyy-MM-dd') | Should -Be '2026-08-20'
        $script:pbiHtml.Contains('"PbiLast":"2026-08-20T10:00:00Z"') | Should -BeTrue -Because 'the engine passes the export string through verbatim -- no re-formatting, no re-typing'

        # The sentinel travels VERBATIM: the measured/unmeasured decision lives in ONE place
        # (the renderer's early return), so the payload stays an honest copy of the export
        # rather than a second, silently diverging interpretation of it.
        $unmeasured = @($script:pbiUsers | Where-Object { "$($_.UPN)" -eq 'pbiunmeasured@contoso.com' })
        @($unmeasured).Count | Should -Be 1
        $unmeasured[0].PbiRole    | Should -Be 'Unmeasured'
        $unmeasured[0].PbiEvents  | Should -Be ''
        $unmeasured[0].PbiLast    | Should -Be ''
        $unmeasured[0].PbiClients | Should -Be ''

        # Column 104 (spec D item D3) rides the same path, and the two fixture rows carry the
        # two determinations -- so a projection that dropped or collapsed the field would be
        # visible here rather than only in the rendered gate.
        $measured[0].PbiEntitlement   | Should -Be 'Yes'
        $unmeasured[0].PbiEntitlement | Should -Be 'No'
    }

    It 'Hides the whole section unless the row is measured, and escapes every value it prints' {
        $script:pbiHtml | Should -BeLike '*function pbiActivitySection(u)*'
        $script:pbiHtml | Should -BeLike '*Power BI activity*'
        # The early return IS the guard, so it is pinned positively: with it deleted, an
        # 'Unmeasured' row would print "Role: Unmeasured" beside an empty count.
        $script:pbiHtml | Should -BeLike "*if (!role || role === 'Unmeasured') return '';*"
        # Role prose (customer wording), and an unrecognised value falling through verbatim.
        $script:pbiHtml | Should -BeLike "*if (role === 'None')    return 'no activity recorded';*"
        $script:pbiHtml | Should -BeLike "*if (role === 'Viewer')  return 'view-only';*"
        $script:pbiHtml | Should -BeLike "*if (role === 'Author')  return 'author';*"
        $script:pbiHtml | Should -BeLike "*if (role === 'Unknown') return 'activity recorded (role not classified)';*"
        # XSS posture (PR #51): all four values are CSV data, so all four go through escHtml
        # -- including the role, which falls through unmapped.
        $script:pbiHtml | Should -BeLike '*escHtml(pbiRoleLabel(role))*'
        $script:pbiHtml | Should -BeLike "*'<li>Events recorded: ' + escHtml(ev)*"
        $script:pbiHtml | Should -BeLike "*'<li>Clients: ' + escHtml(clients)*"
        # .Contains, not -BeLike: '[1]' is a WILDCARD character class to -BeLike, so the
        # pattern would quietly require 'dm1)' and pass on markup that never existed.
        $script:pbiHtml.Contains("'<li>Last activity: ' + escHtml(dm[1])") | Should -BeTrue -Because 'the sliced date must be escaped like every other CSV-sourced value'
        # No day arithmetic: the date is sliced out of the ISO string the export already
        # carries, so the page can never re-derive an age from the reader's own clock.
        $script:pbiHtml.Contains('/^(\d{4}-\d{2}-\d{2})/.exec(iso)') | Should -BeTrue
    }

    It 'pbiActivitySection reads all four Pbi* payload properties, inside its own body' {
        <#
        CodeRabbit PR #244. The whole-page literal assertions above prove the section's SHAPE;
        this proves it is wired to the four fields the engine actually ships. Renaming any one
        read (u.PbiRole -> u.Role) reds exactly this test and nothing else in the file, which
        is the gap the finding named: that rename leaves the measured fixture rendering no
        Power BI section while every other assertion here stays green.

        Scoped to the extracted body, so a read that happens to appear elsewhere in the page
        (the heatmap's own mirrored section, another modal, a comment) cannot satisfy it.
        .Contains throughout, never -BeLike: '[1]' is a WILDCARD character class to -BeLike, so
        a pattern containing it would quietly assert something else and pass.
        #>
        $script:pbiBody | Should -Not -BeNullOrEmpty -Because 'the extraction must have produced a body, or every assertion here is vacuous'
        $script:pbiBody.Length | Should -BeLessThan 2000 -Because 'a runaway slice would re-admit the whole page this test exists to exclude'

        # Each row: the payload property, the local it binds to, and the expression that puts
        # that local on the page. Both ends are pinned, so neither an unbound read nor an
        # unrendered binding passes.
        $reads = @(
            @{ Prop = 'PbiRole';    Bind = "var role = (u && u.PbiRole != null) ? String(u.PbiRole) : '';";       Render = 'escHtml(pbiRoleLabel(role))' }
            @{ Prop = 'PbiEvents';  Bind = "(u && u.PbiEvents != null) ? String(u.PbiEvents) : '';";              Render = "escHtml(ev)" }
            @{ Prop = 'PbiLast';    Bind = "(u && u.PbiLast != null) ? String(u.PbiLast) : '';";                  Render = 'exec(iso)' }
            @{ Prop = 'PbiClients'; Bind = "(u && u.PbiClients != null) ? String(u.PbiClients) : '';";            Render = 'escHtml(clients)' }
            # Spec D item D3. PbiEntitlement does not PRINT anything -- it decides whether the
            # section paints at all -- so its "Render" end is the gate expression itself. A
            # shortened read would leave `ent` permanently '' and the gate silently inert,
            # which is exactly the class this whole Describe was rewritten to catch.
            @{ Prop = 'PbiEntitlement'; Bind = "(u && u.PbiEntitlement != null) ? String(u.PbiEntitlement) : '';";        Render = "role === 'None' && ev === '0' && ent === 'No'" }
        )
        foreach ($r in $reads) {
            $script:pbiBody.Contains('u.' + $r.Prop) | Should -BeTrue -Because "the body must read u.$($r.Prop)"
            $script:pbiBody.Contains($r.Bind)        | Should -BeTrue -Because "u.$($r.Prop) must be bound with the null-guarded String() form"
            $script:pbiBody.Contains($r.Render)      | Should -BeTrue -Because "u.$($r.Prop)'s local must reach the rendered markup"
        }
        # PbiLast's chain has one more hop than the others -- iso -> dm -> dm[1] -- so the
        # printed end of it is pinned separately rather than assumed from the binding.
        $script:pbiBody.Contains("escHtml(dm[1])") | Should -BeTrue -Because 'the sliced date is what actually prints'

        # The rename this test exists to catch, stated as a negative too: 'u.PbiRole' does not
        # contain the substring 'u.Role', so this fails the moment the read is shortened.
        $script:pbiBody.Contains('u.Role')     | Should -BeFalse
        $script:pbiBody.Contains('u.Events')   | Should -BeFalse
        $script:pbiBody.Contains('u.Last')     | Should -BeFalse
        $script:pbiBody.Contains('u.Clients')  | Should -BeFalse
        $script:pbiBody.Contains('u.Entitlement') | Should -BeFalse
    }

    It 'The section is actually SPLICED into the detail view (computed-but-unused guard)' {
        # Every assertion above reads static literals out of the emitted source, so all of
        # them would still pass if pbiActivitySection were declared and never called -- the
        # function would sit in the page as dead code and nothing would render. This is the
        # only assertion that the section reaches the DOM. Mutation-verified: replacing the
        # concatenation with a bare local reds exactly this test.
        $script:pbiHtml | Should -BeLike '*h += pbiActivitySection(u);*'
        # Position: after the licence/cost/savings facts and before the assessment prose, so
        # it reads as evidence about the licence rather than as part of the assessment.
        $fnStart = $script:pbiHtml.IndexOf('function renderUserModal(u)')
        $fnStart | Should -BeGreaterThan -1
        $fnEnd   = $script:pbiHtml.IndexOf('function showUserModal(ui)', $fnStart)
        $fnEnd   | Should -BeGreaterThan $fnStart
        $fn = $script:pbiHtml.Substring($fnStart, $fnEnd - $fnStart)
        $iCost = $fn.IndexOf('Annual License Cost')
        $iPbi  = $fn.IndexOf('h += pbiActivitySection(u);')
        $iRec  = $fn.IndexOf('formatAssessmentField(body)')
        $iCost | Should -BeGreaterThan -1
        $iPbi  | Should -BeGreaterThan $iCost
        $iRec  | Should -BeGreaterThan $iPbi
    }

    It 'ALLOW-LIST: every field on a package user entry is a name someone reviewed for identity' {
        # The package Users[] records are the identity-bearing half of this payload, and the
        # demo anonymizer rewrites exactly four of their fields (Name / UPN / Dept / Rec).
        # Every OTHER name here must be identity-free BY AUTHORSHIP -- a new field carrying a
        # person (a manager, a mailbox owner, an interpolated sentence naming the user) would
        # ship into the share-safe demo file untouched, because a walk that rewrites four
        # named fields cannot rewrite a fifth it has never heard of. Adding a name to this
        # list is the deliberate review of exactly that question, and the four Power BI names
        # were reviewed on it: role / count / date / client-app names, never a person.
        # PbiEntitlement joined in spec D item D3 and was reviewed on the same question: it holds
        # 'Yes' / 'No' / 'Unknown' -- a verdict about a LICENCE STACK, never about a person.
        $pkgAllowed = @(
            'AllTags','AnnualCostEUR','Category','Dept','Licenses','Name','PbiClients',
            'PbiEntitlement','PbiEvents','PbiLast','PbiRole','Rec','SavingsEUR','UPN'
        )
        # UNION ACROSS EVERY RECORD, never [0] alone: the pool package's SKU pseudo-rows carry
        # a deliberately smaller shape, so a sweep that read one record could miss a field
        # that only exists on the other kind.
        $allUsers = @(@($script:pbiPayload.Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Users }) +
                      @($script:pbiPayload.ComplianceLane | ForEach-Object { $_.Users }) | Where-Object { $_ })
        @($allUsers).Count | Should -BeGreaterThan 1 -Because 'an empty or single-record cohort would make this sweep vacuous'
        $union = @($allUsers | ForEach-Object { $_.PSObject.Properties.Name } | Sort-Object -Unique)
        foreach ($n in $union) {
            $pkgAllowed | Should -Contain $n -Because "Users[].$n ships into BOTH the real and the share-safe demo file; if it can carry identity the anonymizer must rewrite it, and if it cannot, add it to this allow-list"
        }
        # Non-vacuity: the five Power BI names really are in that union, so the sweep is
        # reading the enriched shape and not a trimmed one.
        foreach ($n in @('PbiRole','PbiEvents','PbiLast','PbiClients','PbiEntitlement')) { $union | Should -Contain $n }
    }

    It 'Demo mode is unaffected: the evidence survives verbatim while identity is rewritten' {
        # Role / count / date / client names carry no identity, which is why the anonymizer
        # needs no knowledge of them -- it mutates the records in place and passes everything
        # it does not name straight through. Dropping them in the demo file would silently
        # gut the section in the one file a consultant actually shows people.
        $r = Invoke-RendererDemo -Folder (New-PbiFixtureRun -Folder (Join-Path $TestDrive 'pbi-demo'))
        $demoUsers = Get-PbiPkgUsers -Payload (Get-RemplanPayload -Html $r.Demo)
        $demoMeasured = @($demoUsers | Where-Object { "$($_.PbiRole)" -eq 'Viewer' })
        @($demoMeasured).Count | Should -Be 1
        $demoMeasured[0].PbiEvents  | Should -Be '12'
        $demoMeasured[0].PbiClients | Should -Be 'Power BI Web; Teams'
        # Same ConvertFrom-Json re-typing as above, plus a raw-file pin: the anonymizer's own
        # JSON round-trip (its deep-clone step) must not re-format the date either.
        ([datetime]$demoMeasured[0].PbiLast).ToUniversalTime().ToString('yyyy-MM-dd') | Should -Be '2026-08-20'
        $r.Demo.Contains('"PbiLast":"2026-08-20T10:00:00Z"') | Should -BeTrue -Because 'the demo clone must carry the same date text as the real file, not a re-serialized [datetime]'
        # ... and that same record's identity IS rewritten, so the pass-through above is not
        # just a demo file that failed to anonymize anything.
        "$($demoMeasured[0].UPN)"  | Should -BeLike '*@redacted.local'
        "$($demoMeasured[0].Name)" | Should -Not -Be 'Pbi Measured'
        $r.Demo | Should -Not -BeLike '*pbimeasured@contoso.com*'
        # Column 104 rides through the anonymizer for the same reason -- a licence verdict is
        # not identity -- and dropping it in the demo file would leave the gate inert there.
        $demoMeasured[0].PbiEntitlement | Should -Be 'Yes'
    }
}

# ============================================================
# Spec D item D3 (2026-09-03) -- the plan's ES5 twin of the entitlement gate, RUN.
#
# The Describe above pins the gate's SOURCE (the binding, the expression, the negatives). It
# cannot answer "does this row paint a section", because every one of its assertions reads
# static literals out of the emitted page and would pass on a gate that was written and
# never reached. That is the PR #116 class -- a here-string emitting broken JS while every
# source assertion stayed green -- and it is why this Describe executes the shipped function
# instead of reading it.
#
# Same five states as the heatmap's twin, because the two copies are hand-mirrored and a
# gate that works on one dashboard and not the other is exactly the drift worth catching.
# ============================================================
Describe 'M365-RemediationPlan.ps1 -- Power BI block hides on a determined non-holder (spec D / D3, node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        # Rendered here from the FILE-LEVEL fixture helpers, not borrowed from the Describe
        # above: a $script: variable set in a sibling Describe's BeforeAll is $null when Pester
        # runs this Describe alone under -FullNameFilter, which is exactly how the mutation
        # harness exercises it (this file's own recorded trap). The gate function is emitted
        # regardless of the fixture's data, so a plain run is all this needs.
        $script:d3PlanHtml = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'd3-plan-gate'))

        function script:Get-D3PlanJs {
            param([string]$Html)
            $out = foreach ($p in @('function escHtml\(s\) \{[\s\S]*?\r?\n\}',
                                    'function pbiRoleLabel\(role\) \{[\s\S]*?\r?\n\}',
                                    'function pbiActivitySection\(u\) \{[\s\S]*?\r?\n\}')) {
                $m = [regex]::Match($Html, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered plan" }
                $m.Value
            }
            return ($out -join "`n")
        }
        function script:Invoke-D3PlanSection {
            param([string]$Role, [string]$Events, [string]$Entitled, [string]$Js = '')
            $src = if ($Js) { $Js } else { Get-D3PlanJs -Html $script:d3PlanHtml }
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-d3p-$([guid]::NewGuid().ToString('N')).js")
            $res = "$tmp.json"
            $u = @{ PbiRole = $Role; PbiEvents = $Events; PbiLast = ''; PbiClients = ''; PbiEntitlement = $Entitled }
            $probe = @(
                "var u = $($u | ConvertTo-Json -Compress);",
                'var html = pbiActivitySection(u);',
                ("require('fs').writeFileSync(" + ($res | ConvertTo-Json) + ", JSON.stringify(html), 'utf8');")
            ) -join "`n"
            try {
                [System.IO.File]::WriteAllText($tmp, ($src + "`n" + $probe), (New-Object System.Text.UTF8Encoding $false))
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $res)) { throw "node harness wrote no result:`n$raw" }
                return ([System.IO.File]::ReadAllText($res, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
                Remove-Item -Path $res -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'NON-VACUITY: the harness lifted a real function that really paints a section' {
        $h = Invoke-D3PlanSection -Role 'Viewer' -Events '12' -Entitled 'Yes'
        $h | Should -Not -BeNullOrEmpty
        $h | Should -BeLike '*Power BI activity*'
        $h | Should -BeLike '*view-only*'
    }

    It 'HIDES on the owner-reported shape: measured absence AND a determined non-holder' {
        (Invoke-D3PlanSection -Role 'None' -Events '0' -Entitled 'No') | Should -BeExactly ''
    }

    It 'RENDERS for a HOLDER with the same measured absence (176 shelfware evidence)' {
        (Invoke-D3PlanSection -Role 'None' -Events '0' -Entitled 'Yes') | Should -BeLike '*Events recorded: 0*'
    }

    It 'RENDERS on an UNDETERMINED entitlement, and on a pre-column-104 export' {
        (Invoke-D3PlanSection -Role 'None' -Events '0' -Entitled 'Unknown') | Should -BeLike '*Power BI activity*'
        (Invoke-D3PlanSection -Role 'None' -Events '0' -Entitled '')        | Should -BeLike '*Power BI activity*'
    }

    It 'RENDERS whenever an event was recorded, even on a determined non-holder (177 population)' {
        $h = Invoke-D3PlanSection -Role 'Viewer' -Events '3' -Entitled 'No'
        $h | Should -BeLike '*view-only*'
        $h | Should -BeLike '*Events recorded: 3*'
    }

    It 'MUTATION: without the entitlement term the owner-reported shape paints again' {
        $js = Get-D3PlanJs -Html $script:d3PlanHtml
        $broken = $js.Replace("if (role === 'None' && ev === '0' && ent === 'No') { return ''; }", '')
        $broken | Should -Not -Be $js -Because 'the mutation must actually change the lifted source'
        (Invoke-D3PlanSection -Role 'None' -Events '0' -Entitled 'No' -Js $broken) |
            Should -BeLike '*no activity recorded*' -Because 'the pre-D3 behaviour must be reproducible, or the gate proves nothing'
    }

    It 'MUTATION: inverting the term to !== No hides the HOLDER instead' {
        $js = Get-D3PlanJs -Html $script:d3PlanHtml
        $broken = $js.Replace("ent === 'No'", "ent !== 'No'")
        $broken | Should -Not -Be $js
        (Invoke-D3PlanSection -Role 'None' -Events '0' -Entitled 'Yes' -Js $broken) | Should -BeExactly ''
    }

    It 'The two dashboards carry the SAME gate expression -- hand-mirrored, so pin the mirror' {
        # These two copies are deliberately NOT byte-identical (different markup builders), so
        # the shared contract is the GATE, and it is the half a hand-mirror gets wrong.
        $hm = Get-Content "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $rp = Get-Content "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1" -Raw
        $gate = "role === 'None' && ev === '0' && ent === 'No'"
        $hm.Contains($gate) | Should -BeTrue -Because 'the heatmap must carry the gate'
        $rp.Contains($gate) | Should -BeTrue -Because 'the remediation plan must carry the identical gate'
        $bind = "String(u.PbiEntitlement)"
        $hm.Contains($bind) | Should -BeTrue
        $rp.Contains($bind) | Should -BeTrue
    }
}

# ================================================================
# Teams Rooms Pro to Basic: the tenant-level package (owner decision 2026-10-11)
# ================================================================
# RemediationEngine builds a Phase 2 package tagged TEAMS_ROOMS_BASIC whose rows are LICENCES (UPN = the part number).
# The dashboard has ONE predicate (isTenantPkg / Test-TenantPackage) for "this package lists licences, not people", so the
# Rooms package adds no "users", is never anonymised and is labelled in licences, exactly like the unassigned-seat pool.
Describe 'M365-RemediationPlan.ps1 -- Teams Rooms Pro to Basic tenant package (2026-10-11)' {
    BeforeAll {
        # Three Teams Rooms Pro rooms and two Standard rooms (all priced), no Basic room, plus a pool SKU and one planted person.
        function script:New-RmFixtureRun {
            param([string]$Folder, [string]$Ts = '20990101_000000')
            New-Item -ItemType Directory -Path $Folder -Force | Out-Null
            @(
                [PSCustomObject]@{
                    'User Principal Name' = 'zzyzx.quibblewocket@planted-domain-example.test'
                    'Display Name' = 'Zzyzx Quibblewocket'; 'Department' = 'Uranium Enrichment Skunkworks'
                    'All Tags' = 'DISABLED_ACCOUNT'
                    'Estimated Annual Savings (EUR)' = '500'; 'Estimated Compliance Cost (EUR)' = '0'
                    'Assigned Licenses' = 'Microsoft 365 E3'; 'Annual License Cost (EUR)' = '500'
                    'Assessment' = 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed.'
                }
            ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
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
                (& $sku 'Microsoft_Teams_Rooms_Pro' 'Microsoft Teams Rooms Pro' 3 3 '34.70'),
                (& $sku 'MEETING_ROOM' 'Microsoft Teams Rooms Standard' 2 2 '28.50')
            ) | Export-Csv -Path (Join-Path $Folder "M365_SkuInventory_$Ts.csv") -NoTypeInformation -Encoding UTF8
            return $Folder
        }
        # (3 x 34.70 + 2 x 28.50) = 161.10 a month over five rooms, all five movable: 161.10 x 12 = 1933.20 a year.
        $script:rmRoomsAmount = 1933.2d
        $script:rmPoolAmount  = (ConvertTo-StableDecimal (5 * 33.10 * 12))
        $script:rmRun = Invoke-RendererDemo -Folder (New-RmFixtureRun -Folder (Join-Path $TestDrive 'rooms-pkg'))
        function script:Get-RmPlanFromHtml {
            param([string]$Html)
            [regex]::Match($Html, 'const REMPLAN\s*=\s*(\{.*\});').Groups[1].Value | ConvertFrom-Json
        }
    }

    It 'the page payload carries the package in Phase 2, and Totals.SavingsEUR is user + pool + Rooms with one person counted' {
        $plan = Get-RmPlanFromHtml $script:rmRun.Real
        $pkg = @($plan.Phases[1].Packages | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' })
        $pkg.Count | Should -Be 1 -Because 'Phase 2 is the right-sizing phase'
        (ConvertTo-StableDecimal $pkg[0].SavingsEUR) | Should -Be $script:rmRoomsAmount
        $pkg[0].UserCount | Should -Be 2 -Because 'two Pro spellings, not five rooms and not people'
        @($pkg[0].Users | ForEach-Object { $_.UPN } | Sort-Object) | Should -Be @('MEETING_ROOM', 'Microsoft_Teams_Rooms_Pro')
        (ConvertTo-StableDecimal $plan.Totals.SavingsEUR) | Should -Be (500 + $script:rmPoolAmount + $script:rmRoomsAmount)
        $plan.Totals.UserCount | Should -Be 1
    }

    It 'the -DemoOutput anonymiser leaves the Rooms licence rows alone and still scrubs the person (CONTROL: the person is rewritten)' {
        $real = Get-RmPlanFromHtml $script:rmRun.Real
        $demo = Get-RmPlanFromHtml $script:rmRun.Demo
        $demoPkg = @($demo.Phases[1].Packages | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' })[0]
        $realPkg = @($real.Phases[1].Packages | Where-Object { @($_.Tags) -contains 'TEAMS_ROOMS_BASIC' })[0]
        $demoPkg | Should -Not -BeNullOrEmpty
        (ConvertTo-Json $demoPkg.Users -Depth 5 -Compress) | Should -Be (ConvertTo-Json $realPkg.Users -Depth 5 -Compress) -Because 'licence names and room counts are not personal data'
        $demoPkg.Users[0].UPN | Should -Not -BeLike '*@redacted.local'
        # CONTROL: the anonymiser did run -- the person in the user package is rewritten.
        $demoPerson = @($demo.Phases | ForEach-Object { $_.Packages } | ForEach-Object { $_.Users } | Where-Object { $_.Name -like 'Zzyzx*' -or $_.UPN -like '*quibblewocket*' })
        $demoPerson.Count | Should -Be 0
        $script:rmRun.Demo | Should -Not -BeLike '*Zzyzx Quibblewocket*'
        $script:rmRun.Demo | Should -BeLike '*@redacted.local*'
    }

    It 'every page site that must not read a licence row as a user asks the one predicate, and no site tests the pool tag alone' {
        $html = $script:rmRun.Real
        ([regex]::Matches($html, [regex]::Escape("indexOf('UNASSIGNED_POOL')"))).Count | Should -Be 1 -Because 'only isTenantPkg names the pool tag'
        ([regex]::Matches($html, [regex]::Escape("indexOf('TEAMS_ROOMS_BASIC')"))).Count | Should -BeGreaterOrEqual 4 -Because 'the predicate plus the three label sites that tell Rooms from the pool'
        # The six sites: cross-tile index, CSV export, package card, phase subtotal, package modal, client-side anonymiser.
        foreach ($site in @(
            @{ Fn = 'buildUserOccur';  Needle = 'if (isTenantPkg(p)) return;' },
            @{ Fn = 'pkgCsvExport';    Needle = 'var isTenant = isTenantPkg(p);' },
            @{ Fn = 'pkgCard';         Needle = 'isTenantPkg(p) ? (isRooms' },
            @{ Fn = 'renderPhases';    Needle = 'if (!isTenantPkg(p)) { usr +=' },
            @{ Fn = 'renderPackageModal'; Needle = 'var isTenant = isTenantPkg(p);' },
            @{ Fn = 'DEMO_Anonymize';  Needle = 'if (isTenantPkg(p)) return;' })) {
            $body = [regex]::Match($html, "function $($site.Fn)\([^)]*\) \{[\s\S]*?\r?\n\}").Value
            $body | Should -Not -BeNullOrEmpty -Because "$($site.Fn) must be liftable for this pin to mean anything"
            $body.Contains($site.Needle) | Should -BeTrue -Because "$($site.Fn) must ask isTenantPkg"
        }
    }

    It 'the CSV export names a Rooms package''s columns Licence / Rooms, and the pool keeps SKU / Unassigned seats' {
        $fn = [regex]::Match($script:rmRun.Real, 'function pkgCsvExport\(\)\s*\{[\s\S]*?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn.Contains("['Licence', 'Rooms', 'Annual savings (EUR)', 'Addressed']") | Should -BeTrue
        $fn.Contains("['SKU', 'Unassigned seats', 'Annual savings (EUR)', 'Addressed']") | Should -BeTrue -Because 'the pool header is still there'
    }

    # The source pin above finds both header literals even when a flipped condition never picks the Rooms one (measured: the
    # ternary's test replaced by a constant false passed it), so the page's own function is lifted and RUN, with csvDownload
    # stubbed to capture the table it would have written.
    It 'the CSV export WRITES the Rooms package under Licence / Rooms and the pool under SKU / Unassigned seats, and a person''s package under the user columns (node)' -Skip:(-not $script:hasNode) {
        $lift = foreach ($pattern in @(
            'function asArray\(x\)[^\r\n]*',
            'function isTenantPkg\(p\)[^\r\n]*',
            'function pkgKeyOf\([^\r\n]*',
            'function userKeyOf\([^\r\n]*',
            'function rowKey\([^\r\n]*',
            'function progIsDone\([^\r\n]*',
            'function pkgCsvExport\(\)\s*\{[\s\S]*?\r?\n\}')) {
            $m = [regex]::Match($script:rmRun.Real, $pattern)
            if (-not $m.Success) { throw "could not lift '$pattern' out of the rendered HTML" }
            $m.Value
        }
        $pre = @'
var DEMO_applied = false, PROGRESS = {}, PROGRESS_KEY = 'loa-remplan::tenant::20990101_000000';
var _modalPkg = null, _modalIsComp = false, _modalUsers = [], captured = null;
function csvDownload(name, rows) { captured = { name: name, rows: rows }; }
function crossTileText() { return ''; }
'@
        $post = @'
function run(p, users) { _modalPkg = p; _modalIsComp = false; _modalUsers = users; captured = null; pkgCsvExport(); return captured; }
var roomsPkg = { Action: 'Move Teams Rooms Pro devices to the free Basic licence', Phase: 2, Tags: ['TEAMS_ROOMS_BASIC'] };
var roomsUsers = [
  { UPN: 'Microsoft_Teams_Rooms_Pro', Name: 'Microsoft Teams Rooms Pro', Dept: '3 room(s)', SavingsEUR: 1249.2 },
  { UPN: 'MEETING_ROOM', Name: 'Microsoft Teams Rooms Standard', Dept: '2 room(s)', SavingsEUR: 684 }
];
PROGRESS[rowKey(roomsPkg, false, roomsUsers[1])] = true;
var rooms = run(roomsPkg, roomsUsers);
var pool = run({ Action: 'True-down unassigned licenses', Phase: 2, Tags: ['UNASSIGNED_POOL'] },
  [{ UPN: 'SPE_E3', Name: 'Microsoft 365 E3', Dept: '5', SavingsEUR: 1986 }]);
var person = run({ Action: 'Remove license', Phase: 1, Tags: ['DISABLED_ACCOUNT'] },
  [{ UPN: 'a@contoso.com', Name: 'A', Dept: 'X', Licenses: 'E3', AnnualCostEUR: 500, SavingsEUR: 400 }]);
console.log(JSON.stringify({ rooms: rooms, pool: pool, person: person }));
'@
        $js = $pre + "`n" + ($lift -join "`n") + "`n" + $post
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-rm-csv-$([guid]::NewGuid().ToString('N')).js")
        try {
            [System.IO.File]::WriteAllText($tmp, $js, (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node $tmp 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
        } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
        $r = $raw.Trim() | ConvertFrom-Json

        @($r.rooms.rows[0]) | Should -Be @('Licence', 'Rooms', 'Annual savings (EUR)', 'Addressed')
        @($r.rooms.rows).Count | Should -Be 3 -Because 'a header and one line per Pro spelling'
        @($r.rooms.rows[1]) | Should -Be @('Microsoft Teams Rooms Pro', '3 room(s)', 1249, 'no')
        @($r.rooms.rows[2]) | Should -Be @('Microsoft Teams Rooms Standard', '2 room(s)', 684, 'yes') -Because 'the Addressed column reads the row''s own progress key'
        $r.rooms.name | Should -Be 'M365_Remediation_Move_Teams_Rooms_Pro_devices_to_the_free_Basic_licence_20990101_000000.csv'
        # CONTROLS: the pool keeps its header, and a person's package keeps the user columns (non-vacuity of the three-way split).
        @($r.pool.rows[0]) | Should -Be @('SKU', 'Unassigned seats', 'Annual savings (EUR)', 'Addressed')
        @($r.person.rows[0]) | Should -Be @('Name', 'UPN', 'Department', 'Assigned licenses', 'Annual license cost (EUR)', 'Attributed savings (EUR)', 'Addressed', 'Compliance track')
    }

    It 'the package card counts licences, not users: products and accounts have their own units' {
        $fn = [regex]::Match($script:rmRun.Real, 'function pkgCard\([^)]*\) \{[\s\S]*?\r?\n\}').Value
        $fn.Contains("isTenantPkg(p) ? (isRooms ? 'room license' : 'license product') : 'account'") | Should -BeTrue
    }

    It 'the PowerShell side asks the one Test-TenantPackage, which names both tags, and the anonymiser no longer tests the pool tag alone' {
        $src = Get-Content $script:scriptPath -Raw
        $fn = [regex]::Match($src, 'function Test-TenantPackage \{[\s\S]*?\r?\n\}').Value
        $fn | Should -BeLike "*-contains 'UNASSIGNED_POOL'*"
        $fn | Should -BeLike "*-contains 'TEAMS_ROOMS_BASIC'*"
        $src | Should -BeLike '*if (Test-TenantPackage $pkg) { continue }*'
        $src | Should -Not -BeLike "*-contains 'UNASSIGNED_POOL') { continue }*"
    }
}

# Register item 59, owner decisions 85 and 91 (2027-01-02): the account popup of the remediation plan carries the same sentence as the
# dashboard's, on the same condition, and not in a compliance package (only the compliance segments are listed there).
Describe 'M365-RemediationPlan.ps1 -- the overlap sentence under an account''s findings (node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'overlap-note')
        $script:ovRemHtml = Invoke-Renderer -Folder $folder
        $script:ovRemSentence = 'Savings of these findings can overlap. The account total counts each license once.'
        $script:ovFnPattern = 'function accountOverlapNote\(findingCount, savings\) \{[\s\S]*?\r?\n\}'

        function script:Invoke-OvRemNode {
            param([string]$Html, [string]$Call)
            $m = [regex]::Match($Html, $script:ovFnPattern)
            if (-not $m.Success) { throw 'could not lift accountOverlapNote out of the rendered HTML' }
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-overlap-rem-$([guid]::NewGuid().ToString('N')).js")
            try {
                [System.IO.File]::WriteAllText($tmp, ($m.Value + "`nconsole.log(JSON.stringify($Call));"), [System.Text.Encoding]::UTF8)
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                return ($raw.Trim() | ConvertFrom-Json)
            } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'findings <Count>, saving <Savings>: the sentence shows = <Shown>' -ForEach @(
        @{ Count = '2'; Savings = "'300'"; Shown = $true }
        @{ Count = '3'; Savings = '0.5'; Shown = $true }
        @{ Count = '2'; Savings = '1234.56'; Shown = $true }
        @{ Count = '1'; Savings = "'300'"; Shown = $false }
        @{ Count = '0'; Savings = '300'; Shown = $false }
        @{ Count = '2'; Savings = '0'; Shown = $false }
        @{ Count = '2'; Savings = "''"; Shown = $false }
        @{ Count = '2'; Savings = 'undefined'; Shown = $false }
        @{ Count = 'undefined'; Savings = '300'; Shown = $false }
    ) {
        $out = Invoke-OvRemNode -Html $script:ovRemHtml -Call "accountOverlapNote($Count, $Savings)"
        if ($Shown) {
            $out.Contains($script:ovRemSentence) | Should -BeTrue -Because 'the approved sentence, word for word'
        } else {
            $out | Should -BeExactly '' -Because 'one finding, or no saving, cannot overlap'
        }
    }

    It 'the account popup adds it after the assessment, and not in a compliance package' {
        $fn = [regex]::Match($script:ovRemHtml, 'function renderUserModal\(u\) \{[\s\S]*?\r?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $at = $fn.IndexOf('h += formatAssessmentField(body);')
        $at | Should -BeGreaterThan 0
        $after = $fn.Substring($at)
        $after.Contains('if (!onlyTags) { h += accountOverlapNote(recTags.length, u.SavingsEUR); }') |
            Should -BeTrue -Because 'the sentence follows the findings, reads this account''s tags and saving, and stays out of a compliance package'
        $fn.Substring(0, $at).Contains('accountOverlapNote(') | Should -BeFalse -Because 'never above the findings, and never in the demo branch that hides them'
    }

    It 'the function has the same text in both dashboards' {
        $heat = [System.IO.File]::ReadAllText("$PSScriptRoot\..\postprocess\M365-Heatmap.ps1")
        $rem = [System.IO.File]::ReadAllText("$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1")
        $a = [regex]::Match($heat, $script:ovFnPattern)
        $b = [regex]::Match($rem, $script:ovFnPattern)
        $a.Success | Should -BeTrue
        $b.Success | Should -BeTrue
        $b.Value | Should -BeExactly $a.Value
    }

    Context 'the popup itself, run in node' {
        BeforeAll {
            # The page's own function and popup; only what the popup calls to format a value is a stand-in.
            $lift = foreach ($p in @('function asArray\(x\)[^\r\n]*', $script:ovFnPattern, 'function renderUserModal\(u\) \{[\s\S]*?\r?\n\}')) {
                $m = [regex]::Match($script:ovRemHtml, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered HTML" }
                $m.Value
            }
            $script:ovRemPopJs = @'
var DEMO_applied = false, _modalIsComp = false, _modalPkg = null;
var __els = {};
var document = { getElementById: function (id) { if (!__els[id]) { __els[id] = { innerHTML: '' }; } return __els[id]; } };
function escHtml(s) { return String(s == null ? '' : s); }
function fmtEur(n) { return String(n); }
function pbiActivitySection() { return ''; }
function formatAssessmentAmounts(s) { return s; }
function formatRec() { return 'FINDINGS'; }
function formatSupportingFindings(summary, tags, body) { return body; }
function formatAssessmentField(x) { return '<div id="assessment">' + x + '</div>'; }
'@ + "`n" + ($lift -join "`n") + "`n" + @'
var S = 'Savings of these findings can overlap. The account total counts each license once.';
function account(change) {
  return Object.assign({ Name: 'Two Findings', UPN: 'two@c.com', Licenses: 'Microsoft 365 E3', AnnualCostEUR: 400, SavingsEUR: 300,
    AllTags: 'DORMANT;GUEST_REVIEW', Rec: 'First finding. | Second finding.' }, change || {});
}
function popup(u, mode) {
  DEMO_applied = mode === 'demo';
  _modalIsComp = mode === 'compliance'; _modalPkg = _modalIsComp ? { Tags: ['GUEST_REVIEW'] } : null;
  renderUserModal(u);
  var html = document.getElementById('modal-content').innerHTML;
  var at = html.indexOf('<div id="assessment">FINDINGS</div>');
  return { shown: html.split(S).length - 1, assessment: at >= 0, after: at >= 0 && html.indexOf(S) > at,
    complete: html.indexOf('Back to package') > 0, demoNotice: html.indexOf('Hidden in demo mode') > 0 };
}
'@
            function script:Invoke-OvRemPopup {
                param([string]$Call)
                $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-overlap-rem-popup-$([guid]::NewGuid().ToString('N')).js")
                try {
                    [System.IO.File]::WriteAllText($tmp, ($script:ovRemPopJs + "`nconsole.log(JSON.stringify($Call));"), [System.Text.Encoding]::UTF8)
                    $raw = (& node $tmp 2>&1 | Out-String)
                    if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                    return ($raw.Trim() | ConvertFrom-Json)
                } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
            }
        }

        It 'the popup of an account with two findings and a saving ends its findings with the sentence, once' {
            $out = Invoke-OvRemPopup -Call 'popup(account())'
            $out.assessment | Should -BeTrue -Because 'the stand-in assessment is in the popup, so the popup rendered'
            $out.shown | Should -Be 1
            $out.after | Should -BeTrue -Because 'the sentence follows the findings'
            $out.complete | Should -BeTrue
        }

        It 'the popup of <Case> renders its findings without the sentence' -ForEach @(
            @{ Case = 'one finding'; Call = "popup(account({ AllTags: 'DORMANT', Rec: 'First finding.' }))" }
            @{ Case = 'one finding and a trailing semicolon in the tags'; Call = "popup(account({ AllTags: 'DORMANT;', Rec: 'First finding.' }))" }
            @{ Case = 'two findings and a saving of 0'; Call = 'popup(account({ SavingsEUR: 0 }))' }
            @{ Case = 'two findings, opened from a compliance package'; Call = "popup(account(), 'compliance')" }
        ) {
            $out = Invoke-OvRemPopup -Call $Call
            $out.assessment | Should -BeTrue -Because 'the popup still renders its findings'
            $out.complete | Should -BeTrue
            $out.shown | Should -Be 0
        }

        It 'the popup still renders to its end in demo mode, which hides the findings, and says nothing about them' {
            $out = Invoke-OvRemPopup -Call "popup(account(), 'demo')"
            $out.demoNotice | Should -BeTrue
            $out.complete | Should -BeTrue -Because 'the sentence reads a value that exists only where the findings are shown'
            $out.shown | Should -Be 0
        }

        It 'the popup still renders to its end for an account without assessment text' {
            $out = Invoke-OvRemPopup -Call "popup(account({ Rec: '' }))"
            $out.complete | Should -BeTrue
            $out.assessment | Should -BeFalse
            $out.shown | Should -Be 0
        }
    }
}
