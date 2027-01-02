# HeatmapHtml.Tests.ps1 -- fixture-driven KPI reconciliation tests for M365-Heatmap.ps1.
# Fixture-driven: tiny CSVs in TestDrive (must NOT depend on the gitignored output/ folder).
# Covers audit #4 (Copilot-Active rows with secondary savings must count in the headline
# savings KPI) and crit gap 6 (the same rows' Tier-3 compliance cost must count too), so
# the heatmap reconciles with the exec summary and remediation plan.

# node is an OPTIONAL dependency, needed only for the emitted-JavaScript syntax guard
# (task B6) near the bottom of this file -- evaluated at Pester DISCOVERY time (file
# scope, not inside BeforeAll) so the -Skip parameter on that Describe block can
# actually see it. Mirrors SummaryXLS.Tests.ps1's ImportExcel self-skip idiom.
$script:hasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1"

    # The heatmap runs under Set-StrictMode -Version 2, so a fixture row must carry EVERY
    # column the script reads off the user CSV -- a missing property would throw.
    function script:New-HeatmapUserRow {
        param(
            [string]$Upn, [string]$Name, [string]$Category, [string]$AllTags,
            [string]$Savings = '0', [string]$CompCost = '0', [string]$Cost = '0',
            [string]$Recommendation = 'Review whether the license is still needed.',
            [string]$Licenses = 'Microsoft 365 E3',
            # 'Assessment Tier' (CSV column 95, the winning card's tier). Since PR 2 of the display rows (owner decision
            # 2026-11-09) the tiles allocate each account by this cell and a money-bearing row without a valid tier is a
            # validation failure, exactly as SummaryEngine's subtotals have refused it since 2026-11-08. A fixture that
            # does not pass -Tier gets the tier its card conventionally writes (the rule of SummaryEngine.Tests.ps1's
            # New-MockUserRow, plus the heatmap's own Tier-3 review categories); a test ABOUT the tier rule passes it.
            [object]$Tier,
            [string]$Confidence = '',
            [string]$CopilotApps = '',
            [string]$MailboxLocation = '',
            # Defaults are the UNMEASURED shape, so every pre-existing caller keeps the row
            # it had; only a test that is about the Power BI section passes measured values.
            [string]$PbiRole = 'Unmeasured',
            [string]$PbiEvents = '',
            [string]$PbiLast = '',
            [string]$PbiClients = '',
            # Spec D item D3, CSV column 104. Defaults to 'Unknown' -- the class default and
            # the value that changes nothing: only a determined 'No' beside a measured zero
            # hides the activity block, so every pre-existing caller keeps the row it had.
            [string]$PbiEntitlement = 'Unknown'
        )
        if (-not $PSBoundParameters.ContainsKey('Tier')) {
            $Tier = if ($Category -in @('Dormant', 'Dormant Admin Review', 'Disabled Account', 'No Activity', 'Background Sync Only', 'Shared Mailbox', 'Shared Mailbox Candidate', 'Automation Account', 'Never Signed In', 'Exchange Shelfware', 'Guest Account Review', 'Teams Standalone Shelfware')) { '1' }
                    elseif ($Category -in @('Compliance Gap', 'Security Gap', 'Licensing Compliance Gap', 'Unlicensed CA Scope', 'Shared Mailbox Compliance', 'Compliance Posture Review', 'Data Gap', 'Mailbox Storage Warning', 'Archive Storage Warning', 'Unlicensed Data Risk', 'Inactive Mailbox', 'Viral Cleanup', 'Windows License Waste', 'External Sharing Review', 'Power BI Unlicensed Consumer', 'Unattended License Compliance')) { '3' }
                    elseif ($Category -in @('No Findings', 'Unlicensed', '')) { '' }
                    else { '2' }
        }
        [PSCustomObject][ordered]@{
            'User Principal Name'              = $Upn
            'Display Name'                     = $Name
            'Department'                       = 'IT'
            'Assessment Category'              = $Category
            'Assessment Confidence'            = $Confidence
            'Assessment'                       = $Recommendation
            'Assessment Tier'                  = $Tier
            'All Tags'                         = $AllTags
            'Annual License Cost (EUR)'        = $Cost
            'Estimated Annual Savings (EUR)'   = $Savings
            'Estimated Compliance Cost (EUR)'  = $CompCost
            'License Friendly Names'           = $Licenses
            'Assigned Licenses'                = $Licenses
            'Admin Privilege Level'            = ''
            'Copilot Active Apps'              = $CopilotApps
            'Has Exchange License'             = 'False'
            'Exchange Intensity'               = ''
            'Has Teams License'                = 'False'
            'Teams Intensity'                  = ''
            'No Desktop Apps'                  = 'True'
            'Uses Desktop Apps'                = 'False'
            'Has OneDrive License'             = 'False'
            'OneDrive Intensity'               = ''
            'Has SharePoint License'           = 'False'
            'SharePoint Intensity'             = ''
            # Real CSV column 99 (PR #126), deliberately LAST to mirror the shipped column
            # order. Values: Cloud / OnPremises / None / Unknown.
            'Mailbox Location'                 = $MailboxLocation
            # Real CSV columns 100-103 (PR A/A2), appended AFTER 'Mailbox Location' for the
            # same reason -- this fixture mirrors the shipped order so a reader that keys off
            # position cannot pass here and fail on a real CSV. Held at their unmeasured
            # defaults: 'Unmeasured' / '' is "the Power BI activity log was never collected",
            # which is NOT the same fact as 'None' / 0 ("it was read and this account is not
            # in it"), and the dashboards must never render the first as the second.
            'Power BI Role'                    = $PbiRole
            'Power BI Events'                  = $PbiEvents
            'Power BI Last Activity'           = $PbiLast
            'Power BI Clients'                 = $PbiClients
            # Real CSV column 104 (spec D item D3), last in the shipped order. A LICENCE fact,
            # not an activity one: 'Yes' | 'No' | 'Unknown'.
            'Power BI Entitlement'             = $PbiEntitlement
        }
    }

    function script:Invoke-Heatmap {
        param([array]$Rows, [string]$Folder, [string]$Ts = '20990101_000000', [array]$SummaryRows, [array]$TrendRows, [array]$SkuInvRows, [string]$ReportPeriod)
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $csv = Join-Path $Folder "M365_LicenseOptimization_$Ts.csv"
        $Rows | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
        if ($SummaryRows) {
            $sumCsv = Join-Path $Folder "M365_ExecutiveSummary_$Ts.csv"
            $SummaryRows | Export-Csv -Path $sumCsv -NoTypeInformation -Encoding UTF8
        }
        if ($TrendRows) {
            $trendCsv = Join-Path $Folder "M365_CopilotTrend_$Ts.csv"
            $TrendRows | Export-Csv -Path $trendCsv -NoTypeInformation -Encoding UTF8
        }
        if ($SkuInvRows) {
            $skuCsv = Join-Path $Folder "M365_SkuInventory_$Ts.csv"
            $SkuInvRows | Export-Csv -Path $skuCsv -NoTypeInformation -Encoding UTF8
        }
        if ($ReportPeriod) {
            & $script:scriptPath -OutputFolder $Folder -ReportPeriod $ReportPeriod *> $null
        } else {
            & $script:scriptPath -OutputFolder $Folder *> $null
        }
        $html = Get-ChildItem $Folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        if (-not $html) { throw 'heatmap produced no HTML file' }
        return (Get-Content $html.FullName -Raw)
    }

    # Mirrors Export-SkuInventoryCsv's column contract (OutputWriter.psm1) -- the
    # heatmap runs under StrictMode, so fixture rows carry every column it reads.
    function script:New-SkuInventoryRow {
        param(
            [string]$Sku, [string]$Name, [int]$Total = 10, [int]$Consumed = 5,
            [string]$Price = '0', [string]$Annual = '0', [string]$Status = 'Enabled',
            [string]$Renew = '', [string]$IsTrial = 'False', [string]$CapabilityStatus = 'Enabled',
            # 'User' unless the subscription belongs to the tenant as a whole ('Company'): the column the License Inventory reads.
            [string]$AppliesTo = 'User',
            # The catalogue date (yyyy-MM-dd) of a licence Microsoft no longer sells, or empty: the Retired column Export-SkuInventoryCsv writes.
            [string]$Retired = ''
        )
        [PSCustomObject][ordered]@{
            'SkuPartNumber'            = $Sku
            'Friendly Name'            = $Name
            'SkuId'                    = '00000000-0000-0000-0000-000000000000'
            'AppliesTo'                = $AppliesTo
            'CapabilityStatus'         = $CapabilityStatus
            'Total'                    = $Total
            'Warning'                  = 0
            'Suspended'                = 0
            'ConsumedUnits'            = $Consumed
            'Available'                = ($Total - $Consumed)
            'Monthly Unit Price (EUR)' = $Price
            'Annual Total Cost (EUR)'  = $Annual
            'Subscription Status'      = $Status
            'Next Lifecycle Date'      = $Renew
            'Days Until Expiry'        = ''
            'Is Trial'                 = $IsTrial
            'Cloud State'              = ''
            'Capacity Utilization %'   = if ($Total -gt 0) { [math]::Round(($Consumed / $Total) * 100, 1) } else { '' }
            'Pricing Known'            = ((ConvertTo-StableDecimal ($Price -replace ',', '.')) -gt 0)
            'Retired'                  = $Retired
        }
    }

    # The SKU_INVENTORY literal the page embeds, as text and as the objects the browser would read.
    function script:Get-EmbeddedSkuInventoryLiteral {
        param([string]$Html)
        $found = [regex]::Match($Html, '(?m)^const SKU_INVENTORY = (.*);\s*$')
        if (-not $found.Success) { throw 'no "const SKU_INVENTORY" line in the page' }
        return $found.Groups[1].Value
    }
    function script:Get-EmbeddedSkuInventory {
        param([string]$Html)
        return @(Get-EmbeddedSkuInventoryLiteral -Html $Html | ConvertFrom-Json)
    }

    function script:New-CopilotTrendRow {
        param([string]$Date, [int]$Enabled, [int]$Active,
              [int]$Teams = 0, [int]$Chat = 0, [int]$Outlook = 0, [int]$Loop = 0,
              [int]$Word = 0, [int]$Excel = 0, [int]$PowerPoint = 0, [int]$OneNote = 0)
        [PSCustomObject][ordered]@{
            'Report Date'                = $Date
            'Any App Enabled Users'      = $Enabled
            'Any App Active Users'       = $Active
            'Teams Enabled Users'        = $Enabled
            'Teams Active Users'         = $Teams
            'Word Enabled Users'         = $Enabled
            'Word Active Users'          = $Word
            'Excel Enabled Users'        = $Enabled
            'Excel Active Users'         = $Excel
            'PowerPoint Enabled Users'   = $Enabled
            'PowerPoint Active Users'    = $PowerPoint
            'Outlook Enabled Users'      = $Enabled
            'Outlook Active Users'       = $Outlook
            'OneNote Enabled Users'      = $Enabled
            'OneNote Active Users'       = $OneNote
            'Loop Enabled Users'         = $Enabled
            'Loop Active Users'          = $Loop
            'Copilot Chat Enabled Users' = $Enabled
            'Copilot Chat Active Users'  = $Chat
        }
    }
}

Describe 'M365-Heatmap.ps1 -- KPI reconciliation (audit #4 / crit gap 6)' {
    It 'Includes a Copilot-Active row''s secondary savings in the headline savings KPI' {
        # Row A: ordinary finding, 500. Row B: primary category Copilot Active (savings=0
        # itself) but carrying 234 of secondary right-sizing savings. Headline must be 734,
        # not 500 -- the Copilot-Active row was previously skipped from the KPI aggregation.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-sav')
        $html | Should -BeLike '*&euro;734/yr*'
    }

    It 'Includes a Copilot-Active row''s Tier-3 compliance cost in the compliance KPI' {
        # The compliance KPI block only renders when the total compliance cost > 0. If the
        # ONLY compliance cost sits on a Copilot-Active row, the block must still appear.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;CA_COMPLIANCE' -Savings '0' -CompCost '88' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-comp')
        $html | Should -BeLike '*&euro;88/yr*'
    }

    It 'A Copilot-Active row''s secondary savings are NOT booked onto the tile''s own badge (task A3 route gate) -- still traceable via the per-user drill-down' {
        # REBASELINED for task A3 (route gate, items 19a/23): this test previously asserted
        # that a Copilot-Active row's co-fired secondary savings must sum INTO the "Copilot
        # Active" tile badge. That is precisely the Stale-Sign-In-EUR414 class of bug task A3
        # closes -- 100-CopilotAdoption.ps1's COPILOT_ACTIVE branch is unconditionally
        # Savings=0 (an informational signal, same shape as STALE_SIGNIN/COPILOT_WATCHLIST), so
        # the 234 here is DEFENDER_OVERLAP's money riding on this user's per-user CSV total, not
        # Copilot Active's own. COPILOT_ACTIVE routes 'info' in TagDisplay's RouteMap (same as
        # STALE_SIGNIN/SECURITY_GAP/COMPLIANCE_GAP -- it has no COPILOT_WATCHLIST-style advisory
        # carve-out), so the tile is now countOnly and books no money of its own. The user is
        # still counted (users=1) and their real Savings=234 remains in the USERS drill-down
        # data the tile modal reads from -- traceable by clicking in, just no longer falsely
        # attributed to Copilot Active itself. The KPI-inclusion test above (audit #4/gap6) is
        # untouched: the headline still counts the 234 via the whole-CSV sum, independent of
        # tile-level attribution.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Tier '2' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-trace')
        $m = [regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $tiles = $m.Groups[1].Value | ConvertFrom-Json
        $cpTile = $tiles | Where-Object { $_.label -eq 'Copilot Active' } | Select-Object -First 1
        $cpTile | Should -Not -BeNullOrEmpty -Because 'Copilot-Active rows must still surface as a tile'
        $cpTile.users | Should -Be 1 -Because 'the user is still counted, only the tile-level money badge is suppressed'
        (ConvertTo-StableDecimal $cpTile.savings) | Should -Be 0 -Because 'COPILOT_ACTIVE routes info in RouteMap -- this money belongs to the co-fired DEFENDER_OVERLAP finding, not to Copilot Active'
        $cpTile.countOnly | Should -Be $true

        $um = [regex]::Match($html, 'const USERS\s*=\s*(\[.*?\]);')
        $um.Success | Should -BeTrue
        $users = $um.Groups[1].Value | ConvertFrom-Json
        $bob = $users | Where-Object { $_.UPN -eq 'b@c.com' } | Select-Object -First 1
        $bob | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $bob.Savings) | Should -Be 234 -Because 'traceability is preserved at the per-user drill-down level even though the tile badge no longer shows it'
    }

    Context 'Copilot-Active presentation move (2026-07-28): pure rows live on the Copilot tab only' {
        # The KPI assertions match the LABEL and the VALUE together: the page renders several
        # <div class="value"> elements (Users in Scope, spend, savings), so a bare value match
        # could pass off the wrong counter.
        It 'Excludes a PURE Copilot-Active row (savings 0, compliance 0) from the USERS embed and the KPI' {
            $rows = @(
                (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
                (New-HeatmapUserRow -Upn 'pure@c.com' -Name 'Pure' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-pure-excluded')
            $html | Should -Not -Match 'pure@c\.com"?,"Name"' -Because 'a pure Copilot-Active row must not reach the USERS embed'
            $usersLine = ($html -split "`n" | Where-Object { $_ -match '^const USERS' } | Select-Object -First 1)
            $usersLine | Should -Not -Match 'pure@c\.com'
            $html | Should -Match '<div class="label">With Actionable Findings</div>\s*<div class="value">1</div>' -Because 'the actionable-findings KPI counts only Alice'
        }

        It 'KEEPS a Copilot-Active row that carries secondary money (audit #4/gap6 traceability)' {
            $rows = @(
                (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
                (New-HeatmapUserRow -Upn 'mixed@c.com' -Name 'Mixed' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-mixed-kept')
            $usersLine = ($html -split "`n" | Where-Object { $_ -match '^const USERS' } | Select-Object -First 1)
            $usersLine | Should -Match 'mixed@c\.com'
            $html | Should -Match '<div class="label">With Actionable Findings</div>\s*<div class="value">2</div>' -Because 'the money-carrying Copilot-Active row still counts as actionable'
        }

        It 'Counts the Copilot Active TILE off the same assessable-row set, so its badge cannot exceed its drill-down' {
            # The tile badge is computed PS-side over the row set; the drill-down (showTileModal)
            # filters the USERS embed. If the two read different populations the tile can advertise
            # N users and list fewer on click -- the PR #118 class of defect, one layer down.
            # A pure Copilot-Active row must be absent from BOTH.
            $rows = @(
                (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
                (New-HeatmapUserRow -Upn 'pure@c.com' -Name 'Pure' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot')
                (New-HeatmapUserRow -Upn 'mixed@c.com' -Name 'Mixed' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-tile-shared-set')
            $m = [regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')
            $m.Success | Should -BeTrue
            $tiles = $m.Groups[1].Value | ConvertFrom-Json
            $cpTile = $tiles | Where-Object { $_.label -eq 'Copilot Active' } | Select-Object -First 1
            $cpTile | Should -Not -BeNullOrEmpty
            $cpTile.users | Should -Be 1 -Because 'only the money-carrying Copilot-Active row is assessable; the pure row lives on the Copilot Adoption tab'

            # The drill-down side of the same claim: USERS carries mixed, never pure.
            $um = [regex]::Match($html, 'const USERS\s*=\s*(\[.*?\]);')
            $users = $um.Groups[1].Value | ConvertFrom-Json
            @($users | Where-Object { $_.Category -eq 'Copilot Active' }).Count | Should -Be 1 -Because 'badge and drill-down must read the same population'
            @($users | Where-Object { $_.UPN -eq 'pure@c.com' }).Count | Should -Be 0
        }

        It 'Renames the by-user tab heading to match the now-identical KPI count' {
            $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-tab-heading')
            $html | Should -Match 'Users with Actionable Findings'
            $html | Should -Not -Match 'All Users with Assessments' -Because 'the wider-count heading is retired now both counts converge'
        }

        It 'Drops a SECONDARY Copilot Active chip from the card bubble list (PS-side secondaryCats)' {
            $rows = @(
                (New-HeatmapUserRow -Upn 'sec@c.com' -Name 'Sec' -Category 'Suite Inversion' -AllTags 'SUITE_INVERSION;COPILOT_ACTIVE' -Savings '50' -Licenses 'Office 365 E3; Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-sec-chip')
            $usersLine = ($html -split "`n" | Where-Object { $_ -match '^const USERS' } | Select-Object -First 1)
            # Tags = secondary display categories; 'Copilot Active' must not appear there.
            $usersLine | Should -Not -Match '"Tags":\[[^\]]*Copilot Active'
            # RawTags keeps the raw tag (1:1 with rec segments) -- the JS skip needs it.
            $usersLine | Should -Match 'COPILOT_ACTIVE'
        }

        It 'Copilot Active TILE counts PRIMARY carriers only -- badge, drill-down and SKU view agree' {
            # Third surface of the same presentation decision: the tile's only remaining job is
            # being the traceability home for money-carrying Copilot-Active-PRIMARY rows
            # (audit #4/gap6). A secondary carrier's Copilot signal belongs on the Copilot
            # Adoption tab, and it is already counted under its OWN primary tile -- counting it
            # here too made the tile disagree with both the chip list and the SKU-modal view.
            $rows = @(
                (New-HeatmapUserRow -Upn 'mixed@c.com' -Name 'Mixed' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
                (New-HeatmapUserRow -Upn 'sec@c.com'   -Name 'Sec'   -Category 'Suite Inversion' -AllTags 'SUITE_INVERSION;COPILOT_ACTIVE' -Savings '50'  -Licenses 'Office 365 E3; Microsoft 365 Copilot')
                (New-HeatmapUserRow -Upn 'pure@c.com'  -Name 'Pure'  -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-tile-primary-only')
            $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json
            $cpTile = $tiles | Where-Object { $_.label -eq 'Copilot Active' } | Select-Object -First 1
            $cpTile | Should -Not -BeNullOrEmpty
            $cpTile.users | Should -Be 1 -Because 'only the Copilot-Active-PRIMARY money carrier belongs to this tile'

            # The mechanism: an empty tags array makes showTileModal's tag leg fall away
            # (tileTags = (t.tags && t.tags.length) ? t.tags : null), so the drill-down is
            # primary-only too and structurally cannot exceed the badge.
            @($cpTile.tags).Count | Should -Be 0 -Because 'the tile must carry no TagKey, or the tag-tile loop re-attached COPILOT_ACTIVE'

            # Drill-down parity: USERS rows this tile can list == the badge.
            $users = ([regex]::Match($html, 'const USERS\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json
            @($users | Where-Object { $_.Category -eq 'Copilot Active' }).Count | Should -Be 1

            # The secondary carrier is not lost -- it counts under its own primary tile.
            $siTile = $tiles | Where-Object { $_.label -eq 'Suite Inversion' } | Select-Object -First 1
            $siTile | Should -Not -BeNullOrEmpty
            $siTile.users | Should -Be 1 -Because 'the secondary Copilot carrier is counted where its primary finding lives'
        }

        It 'A tenant whose only Copilot signal is SECONDARY produces no Copilot Active tile' {
            # Boundary introduced by pre-claiming COPILOT_ACTIVE: with no primary carrier there is
            # no auto-tile (liveCategories is primary-only) AND no secondary-carrier tag-tile.
            # That population is not lost -- it is counted under its own primary tile and shown on
            # the Copilot Adoption tab. Pinned because it exercises the tile-generation path where
            # the tag is claimed but no tile ever claims it.
            $rows = @(
                (New-HeatmapUserRow -Upn 'sec@c.com' -Name 'Sec' -Category 'Suite Inversion' -AllTags 'SUITE_INVERSION;COPILOT_ACTIVE' -Savings '50' -Licenses 'Office 365 E3; Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-tile-secondary-only')
            $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json
            @($tiles | Where-Object { $_.label -eq 'Copilot Active' }).Count | Should -Be 0
            $siTile = $tiles | Where-Object { $_.label -eq 'Suite Inversion' } | Select-Object -First 1
            $siTile.users | Should -Be 1 -Because 'the carrier is counted under its own primary finding'
        }

        It 'A tenant whose Copilot-Active rows are ALL PURE produces no Copilot Active tile' {
            # Sibling of the secondary-only case above, on the PRIMARY side: every
            # Copilot-Active row here is pure (savings 0, compliance 0), so none of them is
            # assessable. $liveCategories must therefore be derived from $assessableRows --
            # deriving it from the raw rows lets 'Copilot Active' into the category list and
            # renders an inert "Copilot Active -- 0 users" auto-tile in the assessment grid,
            # directly contradicting the Copilot Adoption tab that owns this population.
            $rows = @(
                (New-HeatmapUserRow -Upn 'a@c.com'     -Name 'Alice' -Category 'Dormant'        -AllTags 'DORMANT' -Savings '10')
                (New-HeatmapUserRow -Upn 'pure1@c.com' -Name 'Pure1' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot')
                (New-HeatmapUserRow -Upn 'pure2@c.com' -Name 'Pure2' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-tile-all-pure')
            $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json
            @($tiles | Where-Object { $_.label -eq 'Copilot Active' }).Count | Should -Be 0 -Because 'no assessable Copilot-Active row exists, so the category must not enter the tile grid at all'

            # The rest of the grid is untouched: for every non-Copilot category the two row
            # sets are equivalent, so no other tile moves. ('Dormant' has a PREDEFINED tile
            # labelled 'Dormant Accounts' -- it is matched by CatKey, never auto-generated.)
            $dormantTile = $tiles | Where-Object { $_.label -eq 'Dormant Accounts' } | Select-Object -First 1
            $dormantTile | Should -Not -BeNullOrEmpty -Because 'the ordinary finding still renders its tile'
            $dormantTile.users | Should -Be 1
        }

        It 'formatRec skips a NON-PRIMARY COPILOT_ACTIVE segment but keeps the primary position (both renderers)' {
            foreach ($src in @("$PSScriptRoot\..\postprocess\M365-Heatmap.ps1", "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1")) {
                $raw = Get-Content $src -Raw
                $raw | Should -Match "tag === 'COPILOT_ACTIVE' && i > 0 && parts\.length > 1" -Because "$src must carry the mirrored skip rule"
            }
        }
    }

    It 'Count-only tile modals carry a top-of-table disclosure (Stale Sign-In modal fix)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-countonly-note')
        # Display rows PR 2: a review-only primary's money is booked once, on its tier's residual tile, so the note names
        # that tile (it used to say "shown in the per-user detail" while that money was booked nowhere).
        $html | Should -Match 'books no savings of its own -- the amounts in the Savings/yr column come from each account''s other findings and are counted once, on the ''Savings from other findings on review-only accounts'' tile of the account''s tier'
        # The note must be gated on t.countOnly, not unconditional:
        $html | Should -Match 't\.countOnly\s*\?'

        # The destination must be the one the sibling disclosures name: the tile-card dash tooltip names the same
        # residual tile, and "already shown under those categories" would be a false pointer.
        $html | Should -Not -Match 'already shown under those categories'

        # RENDER-SITE PIN: the assertions above all pass if the interpolation is deleted and the
        # const is left orphaned, so pin the site itself AND its position inside the modal
        # template -- the note is only useful ABOVE the figures it explains.
        $html | Should -Match '\$\{countOnlyNote\}'
        $fn   = [regex]::Match($html, 'function showTileModal[\s\S]*?modal-overlay').Value
        $tmpl = $fn.Substring($fn.IndexOf('modal-content'))
        $pH2  = $tmpl.IndexOf('<h2')
        $pNote= $tmpl.IndexOf('${countOnlyNote}')
        $pTbl = $tmpl.IndexOf('<table')
        $pH2  | Should -BeGreaterThan -1 -Because 'the modal title anchors the ordering check'
        $pNote| Should -BeGreaterThan $pH2 -Because 'the note renders after the modal title'
        $pTbl | Should -BeGreaterThan $pNote -Because 'the note must render ABOVE the table, not after the rows it explains'

        # FOOTER COLLAPSE: the top note now carries this fact for count-only tiles, so the
        # bottom footer must not restate it in the same modal (PR #111/#118 precedent).
        $html | Should -Match 'hasUnattributedSavings && !t\.countOnly'
        # ...but the footer itself stays alive for the non-countOnly route-gated case.
        $html | Should -Match 'Some users listed above have savings not counted in the total shown here'
    }

    It 'Header date shows month + year only, no day-of-month (Bruno, 2026-07-16: "15 Jul 2026" -> "July 2026")' {
        $rows = @((New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500'))
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'header-date')
        $monthNames = 'January|February|March|April|May|June|July|August|September|October|November|December'
        $html | Should -Match "(?:$monthNames) \d{4}" -Because 'the header must render a full "Month yyyy" string'
        # Must NOT still carry a leading day number (the old "dd MMM yyyy" shape) anywhere
        # near a month abbreviation -- e.g. "15 Jul 2026" or "5 Jul 2026".
        $html | Should -Not -Match '\b\d{1,2} (?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d{4}\b'
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot annual investment (real cost, not a hardcoded per-seat guess)' {
    It 'Computes annualInvestment from actual M365SkuPricing.csv price, not a placeholder' {
        # 'Assigned Licenses' carries raw skuPartNumbers ("; "-joined), matching real
        # production data (UserContext.psm1's AssignedSkus / SkuInventory.psm1's
        # userLicenseMap), not the space-separated friendly-name format.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPE_E5; Microsoft_365_Copilot')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPE_E5; Microsoft_365_Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'copilot-invest')
        $m = [regex]::Match($html, 'const COPILOT_ROI\s*=\s*(\{.*\});')
        $m.Success | Should -BeTrue
        $roi = $m.Groups[1].Value | ConvertFrom-Json
        $roi.total | Should -Be 2
        $priceRow = Import-Csv "$PSScriptRoot\..\data\M365SkuPricing.csv" | Where-Object { $_.SkuPartNumber -eq 'Microsoft_365_Copilot' }
        (ConvertTo-StableDecimal $priceRow.MonthlyPriceEUR) | Should -BeGreaterThan 0 -Because 'this test is meaningless if the reference SKU has no price'
        $expected = ([math]::Round((ConvertTo-StableDecimal $priceRow.MonthlyPriceEUR) * 12, 2)) * 2
        (ConvertTo-StableDecimal $roi.annualInvestment) | Should -Be $expected -Because 'must equal real per-seat price x 12 x holder count, computed from the CSV, not hardcoded'
    }

    It 'Prices a Copilot Business holder as Business tier, not double-counted via the Enterprise-tier substring' {
        # "Microsoft_365_Copilot" is a literal prefix of "Microsoft_365_Copilot_Business" --
        # a substring/-match lookup would misattribute this holder to the wrong SKU's price.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'O365_BUSINESS_PREMIUM; Microsoft_365_Copilot_Business')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'copilot-nodup')
        $m = [regex]::Match($html, 'const COPILOT_ROI\s*=\s*(\{.*\});')
        $roi = $m.Groups[1].Value | ConvertFrom-Json
        $bizPriceRow = Import-Csv "$PSScriptRoot\..\data\M365SkuPricing.csv" | Where-Object { $_.SkuPartNumber -eq 'Microsoft_365_Copilot_Business' }
        $expected = [math]::Round((ConvertTo-StableDecimal $bizPriceRow.MonthlyPriceEUR) * 12, 2)
        (ConvertTo-StableDecimal $roi.annualInvestment) | Should -Be $expected -Because 'one holder, one Copilot SKU price -- not summed across both the Business SKU and its Enterprise-tier substring'
    }

    It 'Prices a holder of the tenant spelling MICROSOFT_365_COPILOT_FOR_BUSINESS at its CSV row and shows the Copilot tab (2026-10-01)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPB; MICROSOFT_365_COPILOT_FOR_BUSINESS')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'copilot-biz-tenant-spelling')
        $m = [regex]::Match($html, 'const COPILOT_ROI\s*=\s*(\{.*\});')
        $m.Success | Should -BeTrue
        $roi = $m.Groups[1].Value | ConvertFrom-Json
        $csvLine = (Get-Content (Join-Path (Split-Path (Split-Path $script:scriptPath)) 'data\M365SkuPricing.csv')) | Where-Object { $_ -like 'MICROSOFT_365_COPILOT_FOR_BUSINESS,*' } | Select-Object -First 1
        $csvLine | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the row must exist'
        $monthly = (ConvertTo-StableDecimal (($csvLine -split ',')[1]))
        $monthly | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $roi.annualInvestment) | Should -Be ([math]::Round($monthly * 12, 2))
        $html | Should -Match 'id="copilot-tab-btn"' -Because 'the licence-derived tab gate reads the same spelling list'
    }

    It 'Does not price a non-canonical SKU token that merely contains "Microsoft_365_Copilot" as a substring' {
        # Since the 2026-08 Copilot price correction the two real spellings are priced differently (Microsoft_365_Copilot
        # 27.30, Microsoft_365_Copilot_Business 19.11), so the test above DOES now distinguish
        # "correctly matched as Business" from "misattributed to Enterprise". This test is kept
        # as the price-independent belt-and-braces: it must hold even if the two rows ever
        # coincide again, which is when the test above would stop discriminating.
        # This fixture uses a SYNTHETIC token that is not a real Graph partnumber and not in
        # the canonical Copilot SKU list, but DOES contain "Microsoft_365_Copilot" as a literal
        # prefix. The pre-existing holder filter's loose -match still counts it toward `total`
        # (it contains "Copilot"). Under correct exact-token matching (-in against the
        # "; "-split list) it must price at EUR0 -- a reintroduced substring/-match price lookup
        # would incorrectly find "Microsoft_365_Copilot" inside this junk token and price it at
        # the Enterprise row's price, which this assertion would catch regardless of CSV pricing.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft_365_Copilot_Business_Preview_NotARealSku')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'copilot-junk-token')
        $m = [regex]::Match($html, 'const COPILOT_ROI\s*=\s*(\{.*\});')
        $roi = $m.Groups[1].Value | ConvertFrom-Json
        $roi.total | Should -Be 1 -Because 'the loose holder filter still counts it (contains "Copilot")'
        (ConvertTo-StableDecimal $roi.annualInvestment) | Should -Be 0 -Because 'the junk token is not an exact match for any canonical Copilot SKU'
    }

    It 'Prices a holder of the M365_Copilot spelling at the CSV row (27.30 x 12) -- the positive path of the guard (v0.9.137; Optibot PR #177)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'M365_Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'copilot-m365-priced')
        $m = [regex]::Match($html, 'const COPILOT_ROI\s*=\s*(\{.*\});')
        $roi = $m.Groups[1].Value | ConvertFrom-Json
        $roi.total | Should -Be 1
        $csvLine = (Get-Content (Join-Path (Split-Path (Split-Path $script:scriptPath)) 'data\M365SkuPricing.csv')) | Where-Object { $_ -like 'M365_Copilot,*' } | Select-Object -First 1
        $csvLine | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the row must exist'
        $monthly = (ConvertTo-StableDecimal (($csvLine -split ',')[1]))
        $monthly | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $roi.annualInvestment) | Should -Be ([math]::Round($monthly * 12, 2)) -Because 'the exact-token lookup must price the second String ID exactly like the first'
    }

    It 'Skips a listed Copilot SKU with no CSV price row instead of treating $0 as a real price (source pin -- every listed spelling is priced since v0.9.137, so the branch is not reachable with the real CSV)' {
        # Until v0.9.137 M365_Copilot was the listed-but-unpriced spelling this test exercised
        # behaviourally; it now has a 27.30 row (same product as Microsoft_365_Copilot). The
        # guard still matters the day a row goes missing or reads 0.00 (MCOMEETADV once did),
        # so pin the two halves of the guard in the source: the exact-token price lookup must
        # require BOTH a CSV row AND a positive price before the SKU contributes to the
        # investment figure.
        $src = Get-Content -Raw $script:scriptPath
        $src | Should -Match "\`$copilotPriceSkus = @\('Microsoft_365_Copilot', 'M365_Copilot', 'Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS'\)"
        $src | Should -Match "copilotPrices\.ContainsKey\([^)]+\) -and \`$copilotPrices\[[^\]]+\] -gt 0"
        # And the real CSV prices every listed spelling (so the behavioural variant of this test
        # would now be vacuous -- which is WHY it became a source pin).
        foreach ($sku in @('Microsoft_365_Copilot', 'M365_Copilot', 'Microsoft_365_Copilot_Business', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')) {
            $line = (Get-Content (Join-Path (Split-Path (Split-Path $script:scriptPath)) 'data\M365SkuPricing.csv')) | Where-Object { $_ -like "$sku,*" } | Select-Object -First 1
            $line | Should -Not -BeNullOrEmpty -Because "$sku must have a CSV row"
            (ConvertTo-StableDecimal ($line -split ',')[1]) | Should -BeGreaterThan 0
        }
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot adoption trend chart (auto-discovered M365_CopilotTrend CSV)' {
    It 'Auto-discovers the CopilotTrend CSV and embeds it as COPILOT_TREND, ascending by date' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(
            (New-CopilotTrendRow -Date '21/07/2026' -Enabled 100 -Active 50)
            (New-CopilotTrendRow -Date '20/07/2026' -Enabled 100 -Active 40)
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-discover') -TrendRows $trend
        $m = [regex]::Match($html, 'const COPILOT_TREND\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue -Because 'the heatmap must define a COPILOT_TREND const even when the CSV is out of date order'
        $parsed = $m.Groups[1].Value | ConvertFrom-Json
        $parsed.Count | Should -Be 2
        # Import-Csv does not itself sort -- verifying the parsed dates land in insertion
        # order confirms the heatmap's own JS-side data is exactly what the CSV rows carry
        # (sorting responsibility lives in GraphCollection's Get-CopilotAdoptionTrend).
        $parsed[0].Date | Should -Be '21/07/2026'
        $parsed[0].Enabled | Should -Be 100
        $parsed[0].Active | Should -Be 50
        $parsed[1].Date | Should -Be '20/07/2026'
    }

    It 'Renders an empty COPILOT_TREND array when no M365_CopilotTrend CSV exists (older run / failed collection)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-absent')
        $m = [regex]::Match($html, 'const COPILOT_TREND\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $parsed = $m.Groups[1].Value | ConvertFrom-Json
        @($parsed).Count | Should -Be 0
    }

    It 'Defines dedicated containers for all three Copilot Adoption zones, matrix above trend' {
        # -Licenses carries a canonical Copilot SKU partnumber: the tab's markup is emitted only
        # for a tenant that actually HOLDS Copilot (owner rule 2026-08-28), and holding is read
        # off this column with the lockstep exact-token spelling list ($copilotPriceSkus).
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPE_E5; Microsoft_365_Copilot')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-container')
        $html | Should -BeLike '*id="copilot-hero-section"*'
        $html | Should -BeLike '*id="copilot-trend-section"*'
        $html | Should -BeLike '*id="copilot-matrix-section"*'
        $html | Should -BeLike '*function renderCopilotTrendChart()*'
        # Tab refinements (2026-07-15): App Penetration & Daily Depth sits ABOVE the
        # 90-day trend chart -- pin the container order (hero -> matrix -> trend).
        $heroIdx   = $html.IndexOf('id="copilot-hero-section"')
        $matrixIdx = $html.IndexOf('id="copilot-matrix-section"')
        $trendIdx  = $html.IndexOf('id="copilot-trend-section"')
        $heroIdx   | Should -BeLessThan $matrixIdx
        $matrixIdx | Should -BeLessThan $trendIdx
    }

    It 'Matrix no longer renders the "tried once, not sticky" subtitle' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-container2')
        $html | Should -Not -BeLike '*tried once, not sticky*'
    }

    It 'No longer claims Copilot adoption uses a beta endpoint (migrated to v1.0)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-disclaimer')
        $html | Should -Not -BeLike '*Copilot adoption and Cloud PC analytics use Microsoft Graph beta endpoints*'
        $html | Should -BeLike '*Cloud PC analytics use a Microsoft Graph beta endpoint*'
    }

    It 'REBASELINED (owner rule 2026-08-28): trend history alone no longer surfaces the Copilot tab on a zero-holder tenant' {
        # SUPERSEDES the earlier CodeRabbit position ("trend data can exist with zero current
        # holders, so renderCopilotTrendChart() must unhide the tab on its own"). That reveal
        # is TREND-derived -- tenant-wide adoption telemetry that survives every Copilot
        # license being removed -- and it is exactly what put a Copilot tab full of zeros on
        # the reference run. The owner's three-state rule makes tab visibility LICENSE-derived:
        # zero Copilot-bearing SKUs held => no tab, whatever the trend CSV still carries.
        # The trend renderer's own getElementById('copilot-tab-btn') line is untouched; with
        # the button omitted from the markup its existing `if (tabBtn)` guard makes it a no-op.
        # ACCEPTED CONSEQUENCE: a leftover trend history is not rendered on a zero-holder tenant.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT')
        $trend = @(
            (New-CopilotTrendRow -Date '20/07/2026' -Enabled 100 -Active 40)
            (New-CopilotTrendRow -Date '21/07/2026' -Enabled 100 -Active 50)
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-tab-visibility') -TrendRows $trend

        $roiMatch = [regex]::Match($html, 'const COPILOT_ROI\s*=\s*(\{.*\});')
        ($roiMatch.Groups[1].Value | ConvertFrom-Json).total | Should -Be 0 -Because 'this fixture has zero current Copilot holders'
        $trendMatch = [regex]::Match($html, 'const COPILOT_TREND\s*=\s*(\[.*?\]);')
        @($trendMatch.Groups[1].Value | ConvertFrom-Json).Count | Should -Be 2 -Because 'trend history exists despite zero current holders -- the data is embedded, only the UI is gated'

        $html | Should -Not -Match 'id="copilot-tab-btn"' -Because 'trend telemetry is not a license: it must not resurface the tab on a tenant that holds no Copilot'
        $html | Should -Not -Match 'id="panel-7"'
    }

    It 'Embeds per-app active series (Teams/Chat/Outlook/etc.) in COPILOT_TREND rows' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        # Every app gets a DISTINCT non-zero value so a transposed column mapping
        # cannot pass by coincidentally matching a 0 default.
        $trend = @(
            (New-CopilotTrendRow -Date '20/07/2026' -Enabled 100 -Active 40 -Teams 12 -Chat 20 -Outlook 5 -Word 1 -Loop 3 -Excel 7 -PowerPoint 2 -OneNote 9)
            (New-CopilotTrendRow -Date '21/07/2026' -Enabled 100 -Active 50 -Teams 15 -Chat 25 -Outlook 6 -Word 2 -Excel 4 -Loop 8 -PowerPoint 11 -OneNote 13)
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-perapp') -TrendRows $trend
        $m = [regex]::Match($html, 'const COPILOT_TREND\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $parsed = $m.Groups[1].Value | ConvertFrom-Json
        $parsed[0].Teams      | Should -Be 12
        $parsed[0].Chat       | Should -Be 20 -Because "the 'Copilot Chat Active Users' column maps to the compact Chat key"
        $parsed[0].Outlook    | Should -Be 5
        $parsed[0].Loop       | Should -Be 3
        $parsed[0].Word       | Should -Be 1
        $parsed[0].Excel      | Should -Be 7
        $parsed[0].PowerPoint | Should -Be 2
        $parsed[0].OneNote    | Should -Be 9
        $parsed[1].Excel      | Should -Be 4
        $parsed[1].PowerPoint | Should -Be 11
        $parsed[1].OneNote    | Should -Be 13
    }

    It 'Omits per-app keys entirely when the trend CSV lacks per-app columns (unmeasured, not zero)' {
        # An older-schema CSV without per-app columns must not embed per-app zeros --
        # the JS per-app section hides instead of claiming confirmed-zero usage.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(
            [PSCustomObject][ordered]@{ 'Report Date' = '20/07/2026'; 'Any App Enabled Users' = 100; 'Any App Active Users' = 40 }
            [PSCustomObject][ordered]@{ 'Report Date' = '21/07/2026'; 'Any App Enabled Users' = 100; 'Any App Active Users' = 50 }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-oldschema') -TrendRows $trend
        $m = [regex]::Match($html, 'const COPILOT_TREND\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $parsed = $m.Groups[1].Value | ConvertFrom-Json
        $parsed.Count | Should -Be 2
        $parsed[0].Enabled | Should -Be 100
        $parsed[0].Active  | Should -Be 40
        @($parsed[0].PSObject.Properties.Name) | Should -Not -Contain 'Teams'
        @($parsed[0].PSObject.Properties.Name) | Should -Not -Contain 'Chat'
    }

    It 'Promotes the 90-day trend line inline on the page (D3: reverses the PR #69 modal-only behavior)' {
        # NOTE: this Pester suite has no JS execution harness (documented convention), so
        # these are source-presence assertions on the embedded JS. The -TrendRows fixture
        # (8 days, > the rolling window) at least ensures the runtime path consumes real
        # embedded data rather than an empty COPILOT_TREND array.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..8 | ForEach-Object {
            New-CopilotTrendRow -Date ('{0:d2}/07/2026' -f $_) -Enabled 50 -Active (10 + $_) -Teams $_ -Chat (2 * $_)
        })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-detail') -TrendRows $trend
        $html | Should -BeLike '*function trendRolling7*' -Because 'the sawtooth needs a 7-day rolling average'
        # Scoped to the inline renderer's own body -- a whole-document check would be
        # trivially satisfied by the untouched deep-dive modal (review fix).
        $fnBody = [regex]::Match($html, 'function renderCopilotTrendChart\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match '7-day average' -Because 'the inline chart carries its own bold-line legend text'
        $fnBody | Should -Match 'cp-trend-inline-tip' -Because 'hover tooltip with exact per-day values, namespaced away from the modal''s own cp-trend-tip'
        $fnBody | Should -Match 'cp-trend-inline-svg' -Because 'D3/W3: the chart is inline on the page again, not hidden behind a click'
        $fnBody | Should -Not -Match "'cp-trend-svg'" -Because 'the inline chart must not reuse the modal''s element ids -- both can coexist in the DOM once the modal has been opened'
        $fnBody | Should -Not -Match 'Latest:' -Because 'a single-day headline was the original bug this tab exists to fix'
    }

    It 'Computes the peak-day percentage against the peak day''s own enabled count (review fix: denominator swap)' {
        # On a tenant whose seat count changed across the window, peak/enabledNow
        # silently mis-states the figure shown in the hero KPI AND the chart label.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-peakpct')
        $statsBody = [regex]::Match($html, 'function copilotTrendStats\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $statsBody | Should -Match 'enabled\[peakIdx\]' -Because 'the percentage must use the peak day''s own enabled count'
        $statsBody | Should -Not -Match 'peak / enabledNow' -Because 'the last day''s seat count is the wrong denominator when seats changed over the window'
    }

    It 'Defines every shared trend helper exactly once (splice-regression guard)' {
        # A text-splice during this branch''s development once deleted this exact block;
        # pin each symbol''s presence AND uniqueness so a repeat cannot pass silently.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-helpers')
        foreach ($sym in @('function trendRolling7', 'function trendAvg', 'function trendParseDate',
                           'function trendFmt1', 'function trendDirBadge', 'const TREND_APPS',
                           'function trendSeriesFor', 'function copilotTrendStats')) {
            ([regex]::Matches($html, [regex]::Escape($sym))).Count | Should -Be 1 -Because "$sym must exist exactly once -- neither deleted nor duplicated"
        }
    }

    It 'Scales the promoted chart to the active-data max with no enabled-seat ceiling line (D3)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..8 | ForEach-Object { New-CopilotTrendRow -Date ('{0:d2}/07/2026' -f $_) -Enabled 55 -Active (10 + $_) })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-noceiling') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotTrendChart\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'Math\.max\(1, \.\.\.active\)' -Because 'y-axis scales to the active series only, not the enabled ceiling'
        $fnBody | Should -Not -Match 'stroke-dasharray' -Because 'no dashed enabled-ceiling line on the inline chart (D3: it moves to the idle-seats callout + the deep-dive modal)'
    }

    It 'Shades weekend day-columns so the sawtooth reads as explained, not random noise' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..8 | ForEach-Object { New-CopilotTrendRow -Date ('{0:d2}/07/2026' -f $_) -Enabled 55 -Active (10 + $_) })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-weekend') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotTrendChart\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'getDay\(\) === 0 \|\| .*getDay\(\) === 6' -Because 'weekend columns must be identified to shade them'
        $fnBody | Should -Match 'overlay-soft' -Because 'weekend shading reuses the existing overlay token, no new color'
    }

    It 'Renders the idle-seats callout with a link into the deep-dive modal (D3)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..20 | ForEach-Object { New-CopilotTrendRow -Date ('{0:d2}/07/2026' -f $_) -Enabled 55 -Active 13 })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-idle') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotTrendChart\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'cp-idle-callout' -Because 'D3: the owned-vs-used gap is a callout, not a chart line'
        $fnBody | Should -Match "showCopilotTrendModal\(\\'ALL\\'\)" -Because 'the callout links into the retained deep-dive modal (quotes escaped -- nested inside an outer single-quoted JS string)'
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot tab is conditional on HELD Copilot licenses (owner rule 2026-08-28)' {
    # THE RULE (three owner-agreed states):
    #   1. zero Copilot-bearing SKUs held tenant-wide -> HIDE the tab (nav button + panel);
    #   2. holders exist but the Copilot usage report failed -> SHOW (hiding masks a data gap);
    #   3. holders exist with zero usage -> SHOW (that is the reclaim/watchlist story).
    # The discriminator is LICENSE data ($copilotHolders, filtered off 'Assigned Licenses'),
    # never usage data -- see the state-2 control below, which proves an unmeasured usage
    # report leaves the tab up. States 2 and 3 are indistinguishable at this layer BY DESIGN
    # (both have holders) and both resolve to "show": HOLDERS => tab visible.
    BeforeAll {
        # Uses M365-AssessmentDoc.ps1's COPILOT_ROI regex VERBATIM -- the docx pipeline re-ingests
        # COPILOT_ROI from the rendered HTML, so the const must survive in EVERY state.
        # AssessmentDoc matches it against the whole -Raw file with no (?s), so its greedy
        # '.*' is already bounded to the const's own line; iterating lines here is equivalent.
        function script:Get-AssessmentDocCopilotRoi {
            param([string]$Html)
            foreach ($line in ($Html -split "`r?`n")) {
                if ($line -match 'const COPILOT_ROI\s*=\s*(\{.*\});') { return ($Matches[1] | ConvertFrom-Json) }
            }
            return $null
        }
    }

    It 'STATE 1 -- a tenant holding no Copilot gets no nav button and no panel' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Dormant' -AllTags 'DORMANT' -Savings '250' -Licenses 'Office 365 E1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-state1')

        $html | Should -Not -Match 'id="copilot-tab-btn"' -Because 'state 1 hides the nav button'
        $html | Should -Not -Match 'id="panel-7"'          -Because 'state 1 hides the panel too -- @media print forces every .panel visible, so a nav-only gate would still print it'
        $html | Should -Not -Match 'id="copilot-hero-section"'
        $html | Should -Not -Match 'id="copilot-matrix-section"'
        $html | Should -Not -Match 'id="copilot-trend-section"'
        $html | Should -Not -Match 'showTab\(7\)'
    }

    It 'STATE 1 -- COPILOT_ROI is STILL emitted and still extractable by AssessmentDoc''s own regex' {
        # BINDING CONTRACT: hiding the tab hides UI, never the data constants. If this const
        # disappears the Word report loses its Copilot figures and reports nothing, not zero.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
        $summary = @(
            [PSCustomObject]@{ Tier = 'Copilot'; Category = 'Total Copilot Holders'; Users = '0'; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Copilot'; Category = 'Active Users (Copilot use confirmed)'; Users = '0'; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-state1-const') -SummaryRows $summary

        $html | Should -Not -Match 'id="copilot-tab-btn"' -Because 'this fixture must really be in the hidden state, or the const assertion below proves nothing'

        $roi = Get-AssessmentDocCopilotRoi -Html $html
        $roi | Should -Not -BeNullOrEmpty -Because 'the COPILOT_ROI regex in M365-AssessmentDoc.ps1 must still find const COPILOT_ROI on one line in the hidden state'
        [int]$roi.total | Should -Be 0
        # The sibling constants AssessmentDoc extracts the same way must survive too.
        $html | Should -Match 'const TILES\s*=\s*\['
        $html | Should -Match 'const POOL_SKUS\s*=\s*\['
        $html | Should -Match 'const SUB_ALERTS\s*=\s*\['
        $html | Should -Match 'const CP_HOLDERS\s*=\s*\[' -Because 'CP_HOLDERS membership is pinned (PR #134) and is not gated either'
    }

    It 'STATE 1 -- the remaining tabs and panels stay index-aligned for showTab()' {
        # showTab() pairs .panel and .tab-btn BY INDEX. Both Copilot elements are the LAST of
        # their kind, so omitting them must leave a contiguous 0..6 pairing on both sides.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-state1-idx')

        $panelIds = @([regex]::Matches($html, 'class="panel[^"]*" id="panel-(\d+)"') | ForEach-Object { [int]$_.Groups[1].Value })
        $tabIdx   = @([regex]::Matches($html, 'onclick="showTab\((\d+)\)"')          | ForEach-Object { [int]$_.Groups[1].Value })
        ($panelIds -join ',') | Should -Be '0,1,2,3,4,5,6' -Because 'panel-7 is gone and the rest stay contiguous in DOM order'
        ($tabIdx -join ',')   | Should -Be '0,1,2,3,4,5,6' -Because 'the copilot button is gone and the rest stay contiguous in DOM order'
    }

    It 'STATE 3 (control) -- a Copilot holder with zero usage keeps the tab' {
        # The discriminating control: identical shape to state 1 except the holder's
        # 'Assigned Licenses' carries a canonical Copilot SKU partnumber (the gate is an
        # exact-token match against the lockstep spelling list). No Copilot activity anywhere.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'cp@c.com' -Name 'Cara' -Category 'Copilot Reclaim' -AllTags 'COPILOT_RECLAIM' -Savings '312' -Licenses 'SPE_E5; Microsoft_365_Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-state3')

        $html | Should -Match 'id="copilot-tab-btn"' -Because 'holders exist, so the reclaim story must stay reachable'
        $html | Should -Match 'id="panel-7"'
        $html | Should -Match 'showTab\(7\)'
        $roi = Get-AssessmentDocCopilotRoi -Html $html
        [int]$roi.total | Should -Be 1 -Because 'the holder is counted off the license column, not off usage'
    }

    It 'COLUMN DISCRIMINATOR (CodeRabbit PR #217) -- the gate reads Assigned Licenses, not License Friendly Names' {
        # New-HeatmapUserRow fills BOTH columns from -Licenses, so every other visibility
        # fixture is blind to which column drives the gate: a mutation rebuilding the
        # holder list from the friendly-names column would pass them all. Split the two
        # columns in BOTH directions so exactly one column can satisfy each assertion.
        $holder = New-HeatmapUserRow -Upn 'cp@c.com' -Name 'Cara' -Category 'Copilot Reclaim' -AllTags 'COPILOT_RECLAIM' -Savings '312' -Licenses 'Microsoft 365 E5'
        $holder.'Assigned Licenses' = 'SPE_E5; Microsoft_365_Copilot'   # partnumbers only; friendly names carry NO Copilot
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            $holder
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-colA')
        $html | Should -Match 'id="copilot-tab-btn"' -Because 'Assigned Licenses carries Copilot, so the tab must show even though the friendly names do not'

        # Mirror: friendly names claim Copilot, the license-assignment column does not.
        $decoy = New-HeatmapUserRow -Upn 'fn@c.com' -Name 'Finn' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '10' -Licenses 'Microsoft 365 Copilot'
        $decoy.'Assigned Licenses' = 'SPE_E5'
        $rows2 = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            $decoy
        )
        $html2 = Invoke-Heatmap -Rows $rows2 -Folder (Join-Path $TestDrive 'cptab-colB')
        $html2 | Should -Not -Match 'id="copilot-tab-btn"' -Because 'a friendly-name mention without a Copilot license assignment must not surface the tab'
        $html2 | Should -Match 'const COPILOT_ROI' -Because 'the docx extraction contract holds in the hidden state here too'
    }

    It 'STATE 2 (control) -- an UNMEASURED Copilot usage report still keeps the tab (the discriminator is license data, not usage data)' {
        # A failed beta usage report empties per-user USAGE, never the license assignment
        # column, so it can never turn state 2 into state 1. This fixture carries the exact
        # tenant-wide fallback wording 100-CopilotAdoption.ps1 emits when the report was
        # unavailable -- COPILOT_ROI.measured goes false while the tab stays up.
        $unmeasured = 'Copilot usage report was unavailable this run -- verify before reclaiming.'
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'cp@c.com' -Name 'Cara' -Category 'Copilot Reclaim' -AllTags 'COPILOT_RECLAIM' -Savings '0' -Recommendation $unmeasured -Licenses 'SPE_E5; Microsoft_365_Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-state2')

        $roi = Get-AssessmentDocCopilotRoi -Html $html
        $roi.measured | Should -Be $false -Because 'this fixture must really be the unmeasured state, or the assertion below proves nothing'
        [int]$roi.total | Should -Be 1
        $html | Should -Match 'id="copilot-tab-btn"' -Because 'hiding the tab here would mask a data gap -- state 2 shows with its hedged content'
        $html | Should -Match 'id="panel-7"'
    }

    It 'SPLICE-SITE PIN -- the nav button and the panel reach the page ONLY through the holder-gated variables' {
        # PR #134 lesson: a static-literal assertion passes even when a feature is computed
        # but never concatenated. Pin the actual splice, and pin that the gate is derived
        # from LICENSE data (the lockstep spelling scan) rather than from usage/trend data.
        $src = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw

        # The gate block runs from its $false seed to the first gated consumer. Everything the
        # gate reads must sit inside it, so extract it once and interrogate the block itself.
        $gateIdx  = $src.IndexOf('$copilotHasHolders = $false')
        $gateIdx  | Should -BeGreaterThan -1 -Because 'the lockstep gate must seed $false and scan for canonical spellings'
        $btnIdx   = $src.IndexOf('$copilotTabBtnHtml = if ($copilotHasHolders)')
        $btnIdx   | Should -BeGreaterThan $gateIdx
        $gateBlock = $src.Substring($gateIdx, $btnIdx - $gateIdx)

        $gateBlock | Should -Match '\$copilotPriceSkus'      -Because 'the gate must derive from the LOCKSTEP spelling list -- the same single source of truth that prices the tab (spec N item 1)'
        $gateBlock | Should -Match "'Assigned Licenses'"     -Because 'the gate reads license ASSIGNMENTS, never friendly names or usage'
        $gateBlock | Should -Match "-split '; '"             -Because 'exact-token match, same idiom as the price lookup -- a substring gate misattributes prefix spellings'
        $gateBlock | Should -Not -Match '-match'             -Because 'a re-inlined substring regex is a second spelling source that can drift from the pricing set'
        $gateBlock | Should -Not -Match 'copilotHolders'     -Because "CP_HOLDERS' pinned substring filter is the tab CONTENT source, not the gate source"
        $gateBlock | Should -Not -Match 'License Friendly Names' -Because 'the CodeRabbit PR #217 column discriminator: friendly names must not drive the gate'
        $src | Should -Not -Match '\$copilotHasHolders\s*=.*\$copilotUsageMeasured' -Because 'a usage-derived gate would hide the tab on a failed report -- state 2 must stay visible'
        $src | Should -Not -Match '\$copilotHasHolders\s*=.*copilotTrend'            -Because 'a trend-derived gate is what put a zeros-only tab on the reference run'

        # The markup is spliced from the gated variables, not written literally in the here-string.
        $src | Should -Match '(?m)^\$copilotTabBtnHtml\s*$' -Because 'the nav-button splice site must be the variable'
        $src | Should -Match '(?m)^\$copilotPanelHtml\s*$'  -Because 'the panel splice site must be the variable'
        $navLiterals = [regex]::Matches($src, 'id="copilot-tab-btn"')
        $navLiterals.Count | Should -Be 1 -Because 'the nav button markup must exist exactly once -- inside the holder-gated $copilotTabBtnHtml assignment'
        $panelLiterals = [regex]::Matches($src, 'id="panel-7"')
        $panelLiterals.Count | Should -Be 1 -Because 'the panel markup must exist exactly once -- inside the holder-gated $copilotPanelHtml assignment'

        # And both literals must sit inside the $copilotHasHolders branch, not loose in the here-string.
        $navIdx   = $src.IndexOf('id="copilot-tab-btn"')
        $panelIdx = $src.IndexOf('id="panel-7"')
        $navIdx   | Should -BeGreaterThan $gateIdx -Because 'the only nav-button literal lives in the gated assignment that follows the gate'
        $panelIdx | Should -BeGreaterThan $gateIdx -Because 'the only panel literal lives in the gated assignment that follows the gate'
    }

    It 'LOCKSTEP DRIFT GUARD -- the gate/pricing spelling list equals Helpers'' productivity + business canonical lists' {
        # The gate and the investment figure both read $copilotPriceSkus, so they cannot
        # diverge from EACH OTHER by construction (the splice-site pin above proves the gate
        # reads it). This guard closes the remaining leg: $copilotPriceSkus itself is a
        # KEEP-IN-SYNC copy of Helpers.psm1's canonical lists (the heatmap is a standalone
        # CSV post-processor and cannot import Helpers), and a spelling added to one file
        # but not the other is exactly the silent divergence spec N item 1 exists to stop --
        # scenario 100 would price/flag the new spelling while the tab gate missed it.
        $heatSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $helpSrc = Get-Content -LiteralPath "$PSScriptRoot\..\modules\Helpers.psm1" -Raw

        $parseList = {
            param($src, $varName)
            $m = [regex]::Match($src, [regex]::Escape($varName) + '\s*=\s*@\(([^)]*)\)')
            $m.Success | Should -BeTrue -Because "$varName must exist as a literal list"
            @([regex]::Matches($m.Groups[1].Value, "['`"]([^'`"]+)['`"]") | ForEach-Object { $_.Groups[1].Value })
        }
        $heatSet = & $parseList $heatSrc '$copilotPriceSkus'
        $prodSet = & $parseList $helpSrc '$copilotProductivitySkus'
        $bizSet  = & $parseList $helpSrc '$copilotBusinessSkus'

        # Non-vacuity: a regex that stops matching must fail loudly, not compare empty sets.
        $heatSet.Count | Should -BeGreaterThan 1
        $prodSet.Count | Should -BeGreaterThan 0
        $bizSet.Count  | Should -BeGreaterThan 0

        $canonical = @($prodSet + $bizSet | Sort-Object -Unique)
        @($heatSet | Sort-Object -Unique) | Should -Be $canonical -Because 'the heatmap gate/pricing set and Helpers'' canonical Copilot spelling lists must stay in lockstep (PR #171 / spec N item 1)'
    }

    It 'LOCKSTEP DISCRIMINATOR -- a Copilot-substring holder OUTSIDE the canonical set stays in CP_HOLDERS but does not surface the tab' {
        # THE mutation target for the gate source: revert the gate to CP_HOLDERS'' pinned
        # '-match Copilot' substring filter (or any holder-count form) and this fails.
        # COPILOT_STUDIO is a real String ID that contains the substring but sits on its own
        # canonical list (CopilotStudioSkus) -- an admin/developer tool the adoption matrix,
        # hero and investment figure structurally cannot say anything about. ACCEPTED
        # CONSEQUENCE of the lockstep source (documented at the gate): such a tenant no
        # longer gets an all-zero adoption tab, while CP_HOLDERS / COPILOT_ROI still count
        # the holder (PR #134 membership pin + the const emission contract).
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'st@c.com' -Name 'Stu' -Category 'Copilot Studio' -AllTags 'COPILOT_STUDIO' -Licenses 'SPE_E3; COPILOT_STUDIO')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cptab-lockstep-studio')

        $roi = Get-AssessmentDocCopilotRoi -Html $html
        [int]$roi.total | Should -Be 1 -Because 'CP_HOLDERS membership is PINNED (PR #134): the substring filter still counts the Studio holder'
        $html | Should -Match 'const CP_HOLDERS\s*=\s*\[' -Because 'the const emission contract holds in the hidden state'
        $html | Should -Match 'st@c\.com' -Because 'the Studio holder must still reach CP_HOLDERS -- only the tab is gated'

        $html | Should -Not -Match 'id="copilot-tab-btn"' -Because 'the GATE reads the lockstep canonical set, not the substring filter -- Studio is not on it'
        $html | Should -Not -Match 'id="panel-7"'
    }

    It 'SPLICE-SITE PIN -- the const emission carries the do-not-gate contract for the docx pipeline' {
        $src = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $contractIdx = $src.IndexOf('CONTRACT (do not gate these on tenant state)')
        $contractIdx | Should -BeGreaterThan -1 -Because 'the emission site must state the AssessmentDoc re-ingestion contract'
        $roiIdx = $src.IndexOf('const COPILOT_ROI = $jsCopilotRoi;')
        $roiIdx | Should -BeGreaterThan $contractIdx -Because 'the contract comment must sit at the const emission site it governs'
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot Adoption Hero Zone (Zone 1)' {
    It 'Defines a dedicated hero container and renderer, called from the bootstrap IIFE' {
        # -Licenses carries a canonical Copilot partnumber -- the tab markup is holder-gated
        # (owner rule 2026-08-28) off the lockstep exact-token spelling list.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPE_E5; Microsoft_365_Copilot')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-container')
        $html | Should -BeLike '*id="copilot-hero-section"*'
        $html | Should -BeLike '*function renderCopilotHero()*'
        $html | Should -BeLike '*renderCopilotHero();*' -Because 'the bootstrap IIFE must call the new renderer'
    }

    It 'Leads with the honest typical-day utilization KPI beside the softer ever-used figure' {
        # 55 enabled, 13 active on average over the trailing window -> ~24% typical-day,
        # deliberately adjacent to the 96%-style "ever used" figure so neither reads alone.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..20 | ForEach-Object {
            New-CopilotTrendRow -Date ('{0:d2}/07/2026' -f $_) -Enabled 55 -Active 13
        })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-kpi') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'Active on a typical day' -Because 'the honest daily-utilization number must be the focal KPI'
        $fnBody | Should -Match "(?s)kpi\('Active on a typical day'.*?'good'\)" -Because 'D4: the focal number renders in the report''s teal "good" treatment'
        $fnBody | Should -Match "Ever used \(' \+ COPILOT_PERIOD_LABEL \+ '\)" -Because 'the softer breadth figure stays visible, just demoted, labeled with the real -ReportPeriod not a hardcoded 90d'
        $fnBody | Should -Match 'Peak week' -Because 'weekday/weekend collapse was replaced with the tenant''s own best 7-day stretch (irrelevant/misleading for shift-work tenants, per Bruno)'
        $fnBody | Should -Match "(?s)kpi\('Peak week'.*?'good'\)" -Because 'Peak week is an aspirational ceiling stat, not a warning -- it uses .kpi.good like the typical-day KPI, not .kpi.alert'
    }

    It 'Falls back to neutral verdict wording on thin trend history (D6 guard: n < 14)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..5 | ForEach-Object { New-CopilotTrendRow -Date ('0{0}/07/2026' -f $_) -Enabled 55 -Active 45 })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-thin') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'Copilot adoption at a glance' -Because 'a 5-day window must not assert a confident verdict even though 45/55=82% would otherwise trip the wide-reach threshold'
    }

    It 'Guards the euro idle-spend line on a real priced investment, not a typeof-unsafe truthy check (D5)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPE_E5; Microsoft_365_Copilot')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-euro')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        # Both clauses required: typeof alone lets an all-unpriced tenant's
        # annualInvestment=0 render as a fake "EUR0" price (Codex catch, PR #72).
        $fnBody | Should -Match "typeof d\.annualInvestment === 'number' && d\.annualInvestment > 0" -Because 'D5: EUR0 from an unpriced tenant must hide the line, not render as a measured price'
    }

    It 'Guards divide-by-zero when the peak week has zero enabled seats' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-peakweek-guard')
        $statsBody = [regex]::Match($html, 'function copilotTrendStats\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $statsBody | Should -Match 'peakWeekEnabledAvg > 0' -Because 'a zero enabled-seat average across the peak week must not produce Infinity/NaN'
    }

    It 'Hides the Peak week KPI unless a true 7-day window exists (n < 7 must not fabricate a "week")' {
        # RC2 discipline: a 2-6 day trend window has no genuine full week in it --
        # the KPI must stay absent (unmeasured), not show a partial-window average
        # dressed up as a week.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..5 | ForEach-Object { New-CopilotTrendRow -Date ('0{0}/07/2026' -f $_) -Enabled 55 -Active 20 })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-peakweek-short') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'peakWeekIdx !== -1' -Because 'the KPI must be gated on a real 7-day window existing (n>=7), not the retired weekday/weekend day-count gate'
        $statsBody = [regex]::Match($html, 'function copilotTrendStats\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $statsBody | Should -Match 'peakWeekIdx, peakWeekStartIdx, peakWeekAvg, peakWeekEnabledAvg, peakWeekPct' -Because 'the stats helper must expose the peak-week fields for the gate'
        $statsBody | Should -Not -Match 'wdCount|weCount|wdAvg|weAvg' -Because 'the retired weekday/weekend day-bucketing fields must be fully removed, not left dead'
    }

    It 'Computes the peak-week percentage against that week''s own average enabled seats (same denominator discipline as peak day)' {
        # Mirrors the peak-day denominator-swap fix above: dividing by enabledNow
        # (the LAST day's seat count) instead of the peak week's own average would
        # silently mis-state the figure on a tenant whose seat count drifted.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-peakweek-denominator')
        $statsBody = [regex]::Match($html, 'function copilotTrendStats\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $statsBody | Should -Match 'trendAvg\(enabled\.slice\(peakWeekStartIdx, peakWeekIdx \+ 1\)\)' -Because 'peakWeekPct must divide by the peak week''s own enabled-seat average, not enabledNow'
    }

    It 'Skips zero-enabled-seat windows when selecting the peak week (cubic PR #73 follow-up)' {
        # A tenant that enabled Copilot mid-window has a genuine "not yet provisioned"
        # stretch at the start of the trend (Enabled=0). Every 7-day window is tied at
        # roll7=0 when the tenant has zero activity throughout, so without a seat-count
        # floor the FIRST eligible window wins by default -- landing the "Peak week" KPI
        # on the pre-provisioning period and rendering an honest-looking but misleading
        # "0% of seats" for a week that had no seats to measure at all. The candidate
        # loop must skip any window whose own average enabled-seat count is <= 0.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-peakweek-zeroseat')
        $statsBody = [regex]::Match($html, 'function copilotTrendStats\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $statsBody | Should -Match 'trendAvg\(enabled\.slice\(i - 6, i \+ 1\)\)' -Because 'each candidate window''s own enabled-seat average must be checked before it can win'
        $statsBody | Should -Match '(?s)trendAvg\(enabled\.slice\(i - 6, i \+ 1\)\)[^;]*<= 0' -Because 'a window with zero enabled seats (not yet provisioned) must never be selected as the peak week'
    }

    It 'Pins the D6 verdict-confidence thresholds literally' {
        # The "Wide reach, shallow daily depth" verdict fires only past ALL four
        # guards; this Pester suite has no JS harness (documented convention), so the
        # thresholds are pinned as source literals -- a changed/inverted comparison
        # fails here even though the runtime branch can't be executed in tests.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'hero-thresholds')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'stats\.n >= 14' -Because 'D6: no confident verdict on fewer than 14 trend days'
        $fnBody | Should -Match 'd\.total >= 5' -Because 'D6: no confident verdict on fewer than 5 holders'
        $fnBody | Should -Match 'everPct >= 80' -Because 'D6: wide-reach threshold'
        $fnBody | Should -Match 'typicalPct !== null && typicalPct < 30' -Because 'D6: shallow-depth threshold, null-guarded'
        $fnBody | Should -Match 'Wide reach' -Because 'the positive verdict branch must exist'
        $fnBody | Should -Match 'Copilot adoption at a glance' -Because 'the neutral fallback branch must exist'
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot App Penetration & Daily Depth matrix (Zone 3)' {
    It 'Keeps all 8 App Penetration bars, with reach bar width matching the /total label (D2/W5 fix)' {
        # -Licenses carries a canonical Copilot partnumber -- the tab markup is holder-gated
        # (owner rule 2026-08-28) off the lockstep exact-token spelling list.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'SPE_E5; Microsoft_365_Copilot')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'matrix-bars')
        $html | Should -BeLike '*id="copilot-matrix-section"*'
        $html | Should -BeLike '*function renderCopilotMatrix()*'
        $html | Should -BeLike '*renderCopilotMatrix();*' -Because 'the bootstrap IIFE must call the new renderer'
        $fnBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'TREND_APPS\.map' -Because 'TREND_APPS is the single source of truth for the 8-app list -- no separate/duplicated app list'
        $fnBody | Should -Match 'r\.reach / d\.total \* 100' -Because 'W5 fix: bar width must equal holders/total, not holders/maxApp'
        $fnBody | Should -Not -Match 'Math\.max\(\.\.\.appList\.map' -Because 'the old top-app-scaled bar width is gone'
    }

    It 'Uses CSS variables for the reach bar gradient, not the pre-existing hardcoded hex (light-theme fix)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'matrix-theming')
        $fnBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'var\(--p-purple\),var\(--p-teal\)' -Because 'hardcoded #48349a/#3ddad7 does not adapt in light theme'
        $fnBody | Should -Not -Match '#48349a'
    }

    It 'Shows a micro-sparkline only for apps carrying real daily signal, "not measured" when depth is unmeasured (W4/RC2 discipline)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'matrix-signal')
        $fnBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'SIGNAL_MIN' -Because 'a fixed avg/day floor decides whether a sparkline carries real signal'
        $fnBody | Should -Match 'not measured' -Because 'RC2 discipline: unmeasured depth must not render as a confirmed zero'
        $fnBody | Should -Match 'no daily signal'
        $fnBody | Should -Match 'apps\[a\.key\]' -Because 'reach reads through the guarded apps binding, not raw d.apps (review fix)'
        $fnBody | Should -Match 'd\.apps \|\| \{\}' -Because 'parity with the retired renderer''s own defensive guard'
    }

    It 'Renders every matrix sparkline on one shared y-scale, not per-row autoscale (review fix)' {
        # Per-row autoscale would make a 3/day app look as busy as the 8/day leader --
        # the exact misleading-comparison problem the retired tile grid documented
        # and solved with a shared max.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'matrix-sharedscale')
        $fnBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'sharedSparkMax' -Because 'all rendered sparklines must share one maximum'
        $fnBody | Should -Not -Match 'const mx = Math\.max\(1, \.\.\.s7\)' -Because 'the per-row autoscale is the misleading pattern being replaced'
    }

    It 'Wires each row to the who-is-not-using drill-down, and signal rows to the per-app trend modal' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'matrix-wiring')
        $fnBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'showCopilotAppGap' -Because 'row click still reaches the existing who-is-not-using drill-down'
        $fnBody | Should -Match 'showCopilotTrendModal' -Because 'the sparkline is the new entry point into the per-app deep-dive (old tiles are gone)'
        $fnBody | Should -Match 'stopPropagation' -Because 'the sparkline click must not also fire the row-level showCopilotAppGap'
    }

    It 'Does not render depth-only apps with a false zero when the trend embed lacks per-app columns' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(
            [PSCustomObject][ordered]@{ 'Report Date' = '20/07/2026'; 'Any App Enabled Users' = 55; 'Any App Active Users' = 13 }
            [PSCustomObject][ordered]@{ 'Report Date' = '21/07/2026'; 'Any App Enabled Users' = 55; 'Any App Active Users' = 14 }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'matrix-oldschema') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'hasDepth' -Because 'the reach column must still render (from COPILOT_ROI.apps) even when depth is unavailable'
    }

    It 'Leaves the deep-dive modal''s per-app-vs-ALL scaling logic untouched (D3: modal keeps the full ceiling view)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..8 | ForEach-Object { New-CopilotTrendRow -Date ('{0:d2}/07/2026' -f $_) -Enabled 50 -Active (10 + $_) -Teams $_ -Chat (2 * $_) })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'modal-untouched') -TrendRows $trend
        $html | Should -BeLike '*function showCopilotTrendModal*'
        $html | Should -BeLike '*All Copilot apps*'
        $modalBody = [regex]::Match($html, 'function showCopilotTrendModal\(appKey\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $modalBody | Should -Match 'isAll \? Math\.max\(1, \.\.\.enabled, \.\.\.series\) : Math\.max\(1, \.\.\.series\)' -Because 'the ALL view keeps the enabled ceiling to scale; per-app views scale to their own series'
    }

    Context 'Copilot tab no-cloud-mailbox signal (PR #129 note moves with the presentation)' {
        # The Copilot-Active assessment cards no longer carry scenario 100's PR #129 note, so the
        # one actionable fact in it -- an account with no Exchange Online mailbox cannot use
        # Copilot in Outlook and cannot ground on mail/calendar -- has to surface here instead.
        It 'CP_HOLDERS rows carry MbxLoc and the aggregate note carries the PR #129 wording' {
            $rows = @(
                (New-HeatmapUserRow -Upn 'cp1@c.com' -Name 'Cp One' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams; Word' -MailboxLocation 'OnPremises')
                (New-HeatmapUserRow -Upn 'cp2@c.com' -Name 'Cp Two' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams' -MailboxLocation 'Cloud')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-mbx-note')
            $html | Should -Match '"MbxLoc":"OnPremises"'
            $html | Should -Match 'no Exchange Online mailbox -- Copilot in Outlook and mail/calendar grounding'
            $html | Should -Match 'provisioned or migrated to Exchange Online'
        }

        It 'Both no-mailbox features are actually SPLICED into their render sites (computed-but-unused guard)' {
            # Every other test in this Context matches static literals in the emitted source, so
            # all of them would still pass if noMbxNote/mbxBadge were computed and then never
            # concatenated -- the strings would sit in the page as dead code and nothing would
            # render. These two pins are the only assertions that the values reach the DOM.
            # Both were mutation-verified: deleting the '+ noMbxNote' / '+ mbxBadge' token reds
            # exactly this test and nothing else.
            $rows = @(
                (New-HeatmapUserRow -Upn 'cp5@c.com' -Name 'Cp Five' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams' -MailboxLocation 'OnPremises')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-mbx-splice')
            $html | Should -Match '\+ rowsHtml\s*\r?\n\s*\+ noMbxNote' -Because 'the aggregate note must be concatenated into the App Penetration card, not merely computed'
            $html | Should -Match 'admBadge\(u\.AdminPriv\) \+ mbxBadge' -Because 'the badge must be spliced into the gap-modal name cell, not merely computed'
        }

        It 'The badge tooltip carries the same counterweight as the aggregate note, escHtml-wrapped' {
            # PR #129 is explicit that the licence is NOT wasted, so neither surface may state the
            # limitation without the "Copilot still works on other cloud content" counterweight.
            # escHtml matches the adjacent admBadge idiom (zero functional change on a static
            # literal, but the next editor who parameterises this text inherits the guard).
            $rows = @(
                (New-HeatmapUserRow -Upn 'cp6@c.com' -Name 'Cp Six' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams' -MailboxLocation 'None')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-mbx-tooltip')
            $html | Should -Match "data-tip=\`"' \+ escHtml\('No Exchange Online mailbox" -Because 'the badge tooltip must go through escHtml like admBadge does'
            $html | Should -Match 'Copilot still works on other cloud content for this user\.'   -Because 'the badge must not state the limitation without the counterweight'
            $html | Should -Match 'Copilot still works on other cloud content for these users\.' -Because 'the aggregate note keeps its own plural counterweight'
        }

        It 'Unknown mailbox location does NOT trigger the note (unmeasured is not a finding)' {
            $rows = @(
                (New-HeatmapUserRow -Upn 'cp3@c.com' -Name 'Cp Three' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams' -MailboxLocation 'Unknown')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-mbx-unknown')
            $html | Should -Match '"MbxLoc":"Unknown"'
            # The JS gate must name exactly the two no-mailbox states:
            $html | Should -Match "MbxLoc === 'OnPremises' \|\| u\.MbxLoc === 'None'"
        }

        It 'A CSV without the Mailbox Location column still renders (property-guard back-compat)' {
            $rows = @(
                (New-HeatmapUserRow -Upn 'cp4@c.com' -Name 'Cp Four' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams')
            ) | Select-Object -Property * -ExcludeProperty 'Mailbox Location'
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-mbx-legacy')
            $html | Should -Match '"MbxLoc":""'
        }

        It 'A PURE Copilot-Active holder is absent from USERS but STILL present in CP_HOLDERS' {
            # Regression pin for the presentation move: $assessableRows drops pure Copilot-Active
            # rows from USERS on purpose, while $copilotHolders/$cpHolderJs must keep iterating
            # raw $rows. A future "make these two consistent" edit would silently erase this
            # population from the entire Copilot Adoption tab -- reach counts, app-gap lists and
            # the new no-mailbox note all read CP_HOLDERS.
            $rows = @(
                (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
                (New-HeatmapUserRow -Upn 'pure@c.com' -Name 'Pure' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot' -CopilotApps 'Teams' -MailboxLocation 'None')
            )
            $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-holders-keep-pure')
            $usersLine     = ($html -split "`n" | Where-Object { $_ -match '^const USERS' } | Select-Object -First 1)
            $cpHoldersLine = ($html -split "`n" | Where-Object { $_ -match '^const CP_HOLDERS' } | Select-Object -First 1)
            $usersLine     | Should -Not -BeNullOrEmpty
            $cpHoldersLine | Should -Not -BeNullOrEmpty
            $usersLine     | Should -Not -Match 'pure@c\.com' -Because 'a pure Copilot-Active row stays out of the assessment views'
            $cpHoldersLine | Should -Match 'pure@c\.com'      -Because 'CP_HOLDERS must keep iterating raw $rows, or the Copilot tab loses this holder entirely'
            $cpHoldersLine | Should -Match '"MbxLoc":"None"'  -Because 'the no-mailbox signal has to survive for exactly the rows the assessment views dropped'
        }
    }
}

Describe 'M365-Heatmap.ps1 -- Parse-Decimal negative-European handling (audit #10)' {
    It 'Parses a negative European amount correctly (no 100x error) in the headline KPI' {
        # -114,96 must parse as -114.96, not -11496. With a +500 row the headline nets to 385.
        # Latent today (savings floor at 0) but locks the KEEP-IN-SYNC contract with ConvertTo-RemDecimal.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'EXO Right-Sizing' -AllTags 'EXO_RIGHTSIZE' -Savings '-114,96')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'neg-eur')
        $html | Should -BeLike '*&euro;385/yr*'
        $html | Should -Not -BeLike '*-10,996*'   # the 100x-error total (500 - 11496)
    }
}

Describe 'Heatmap descriptions respect the evidence and preserve protection' -Tag HeatmapAdvice {
    BeforeAll {
        $row = New-HeatmapUserRow -Upn 'fixture' -Name 'Fixture' -Category 'SharePoint Underutilization' -AllTags 'SPO_PLAN_MISMATCH' -Confidence 'Review'
        $device = New-HeatmapUserRow -Upn 'device' -Name 'Device' -Category 'Device Account Review' -AllTags 'DEVICE_ACCOUNT' -Licenses 'Microsoft Intune Device' -Tier 2 -Confidence 'Review'
        $shared = New-HeatmapUserRow -Upn 'shared' -Name 'Shared' -Category 'Shared Mailbox Compliance' -AllTags 'PIM_COMPLIANCE' -Licenses '[UNLICENSED]' -Tier 3
        $html = Invoke-Heatmap -Rows @($row,$device,$shared) -Folder (Join-Path $TestDrive 'guide-advice')
        $tiles = [regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);').Groups[1].Value | ConvertFrom-Json
        $guide = [regex]::Match($html, 'function showTileGuide\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        if (!$tiles -or !$guide) { throw 'Missing heatmap tiles or guide' }
    }

    It 'keeps the fixed and automatic shared mailbox subtitles consistent' {
        $source = Get-Content -LiteralPath $script:scriptPath -Raw
        [regex]::Matches($source, 'No license assigned to mailbox').Count | Should -Be 2
        $source | Should -Not -Match 'Unlicensed mailbox in policy scope'
    }

    It 'covers a shared mailbox with only a privileged role gap' {
        $tile = @($tiles | Where-Object base -CEQ 'Shared Mailbox Gap')
        $tile.Count | Should -Be 1
        $tile[0].users | Should -Be 1
        $guide | Should -Match "'Shared Mailbox Gap':'[^']*Privileged Identity Management[^']*preserving existing protections"
    }

    It 'shows the device advice for an actual device tile' {
        $tile = @($tiles | Where-Object base -CEQ 'Device Account Review')
        $tile.Count | Should -Be 1
        $tile[0].users | Should -Be 1
    }

    It 'describes the SharePoint decision without assuming measured inactivity or a particular suite' {
        $tile = @($tiles | Where-Object base -CEQ 'SharePoint Underutilization')
        $tile.Count | Should -Be 1
        $tile[0].desc | Should -BeExactly 'SharePoint activity zero or unknown'
    }

    It 'describes <Label> without assuming policy scope or a specific purchase' -ForEach @(
        @{ Label='Licensing Compliance'; Subtitle='Possible licensing gap' }
        @{ Label='Unlicensed CA Scope'; Subtitle='No license assigned' }
        @{ Label='Shared Mailbox Gap'; Subtitle='No license assigned to mailbox' }
    ) {
        $tile = @($tiles | Where-Object base -CEQ $Label)
        $tile.Count | Should -Be 1
        $tile[0].desc | Should -BeExactly $Subtitle
    }

    It 'gives conditional advice in the <Label> guide' -ForEach @(
        @{ Label='Shared Mailbox Gap'; Advice='This shared mailbox has no assigned license. If Conditional Access, Defender for Office 365 or Privileged Identity Management applies, consider adding any missing coverage while preserving existing protections.' }
        @{ Label='Device Account Review'; Advice='Only device licenses are assigned. If the device has been retired, consider releasing unused licenses. Otherwise, consider closing any licensing gaps while keeping the device protected.' }
        @{ Label='SharePoint Underutilization'; Advice='If SharePoint Plan 2 features are unnecessary, consider a smaller plan that covers the other services in use.' }
        @{ Label='Licensing Compliance'; Advice='A license required by a security policy may be missing. Consider closing any confirmed gap while keeping existing protections in place.' }
        @{ Label='Unlicensed CA Scope'; Advice='No license is assigned. If Conditional Access applies, consider how to meet its licensing requirements while preserving sign-in protection.' }
    ) {
        $matchesForLabel = [regex]::Matches($guide, "'$Label'\s*:\s*'([^']*)'")
        $matchesForLabel.Count | Should -Be 1
        $matchesForLabel[0].Groups[1].Value | Should -BeExactly $Advice
    }
}

Describe 'M365-Heatmap.ps1 -- auto-tile Tier derivation (audit crit gap 2)' {
    function script:Get-TileTier {
        param([string]$Html, [string]$Label)
        $m = [regex]::Match($Html, 'const TILES\s*=\s*(\[.*?\]);')
        if (-not $m.Success) { throw 'TILES const not found' }
        $tiles = $m.Groups[1].Value | ConvertFrom-Json
        ($tiles | Where-Object { $_.label -eq $Label } | Select-Object -First 1).tier
    }
    It 'Renders an uncovered Tier-3 category (External Sharing Review) at tier 3, not the hardcoded 2' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'External Sharing Review' -AllTags 'EXTERNAL_SHARING' -Savings '0' -CompCost '0' -Tier '3')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'External Sharing Review' -AllTags 'EXTERNAL_SHARING' -Savings '0' -CompCost '0' -Tier '3')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'auto-t3')
        (Get-TileTier -Html $html -Label 'External Sharing Review') | Should -Be 3
    }
    It 'Renders an uncovered Tier-1 category (Exchange Shelfware) at tier 1' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'c@c.com' -Name 'Carol' -Category 'Exchange Shelfware' -AllTags 'EXO_SHELFWARE' -Savings '120' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'auto-t1')
        (Get-TileTier -Html $html -Label 'Exchange Shelfware') | Should -Be 1
    }
}

Describe 'M365-Heatmap.ps1 -- License Groups table skuSeats escHtml defense-in-depth' {
    It 'Wraps g.skuSeats in escHtml() in the generated License Groups table renderer' {
        # Batch 5 fix: skuSeats previously rendered as +(g.skuSeats||'')+'</td>' -- a bare,
        # unescaped splice -- while its sibling fields (g.name, sku.trim()) already went
        # through escHtml(). This asserts the generated page's JS source now escapes it too,
        # closing the defense-in-depth gap even though skuSeats is PS-side built from two
        # int-cast operands today and cannot currently carry HTML metacharacters.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'skuseats-esc')
        $html | Should -BeLike '*escHtml(g.skuSeats*'
        $html | Should -Not -BeLike "*+(g.skuSeats||'')+'</td>'*"
    }
}

Describe 'M365-Heatmap.ps1 -- subscription alerts (no fabricated day counts, LockedOut handling)' {
    It 'Encodes a LockedOut sub with assigned seats as days:null and carries the consumed count -- no fabricated 999' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Sub'; Category = 'Microsoft 365 E3'; Users = '22/0'; 'Annual Amount (EUR)' = 'LockedOut'; 'Pct of Spend' = 'N/A' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'sub-locked') -SummaryRows $summaryRows
        $html | Should -BeLike '*"status":"LockedOut"*'
        $html | Should -BeLike '*"consumed":22*'
        $html | Should -BeLike '*"days":null*'
        $html | Should -Not -BeLike '*"days":999*'
    }

    It 'Still renders a real day count for a known-date Enabled sub (regression: known-date path unaffected)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Sub'; Category = 'Microsoft 365 Business Standard'; Users = '207/228'; 'Annual Amount (EUR)' = 'Enabled'; 'Pct of Spend' = '18d' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'sub-known') -SummaryRows $summaryRows
        $html | Should -BeLike '*"days":18*'
    }

    It 'Renders a "Locked Out" badge (not the "Expiring" fallback) for a LockedOut subscription' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Sub'; Category = 'Microsoft 365 E3'; Users = '22/0'; 'Annual Amount (EUR)' = 'LockedOut'; 'Pct of Spend' = 'N/A' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'sub-badge') -SummaryRows $summaryRows
        $html | Should -BeLike "*isLocked ? 'Locked Out'*"
    }

    It 'Sorts an unknown-date row ahead of a genuinely-expired dated row (a -1 sentinel would get this backwards)' {
        # A -1 sentinel for "unknown date" breaks once a real dated row goes more negative
        # than -1 (e.g. a Warning-status sub whose date lapsed 5 days ago) -- it would sort
        # BEFORE the unknown-date row despite the unknown-date row being equally/more urgent.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Sub'; Category = 'Expired Warning Sub'; Users = '3/10'; 'Annual Amount (EUR)' = 'Warning'; 'Pct of Spend' = '-5d' }
            [PSCustomObject]@{ Tier = 'Sub'; Category = 'Locked Out Sub'; Users = '22/0'; 'Annual Amount (EUR)' = 'LockedOut'; 'Pct of Spend' = 'N/A' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'sub-sort') -SummaryRows $summaryRows
        $m = [regex]::Match($html, 'const SUB_ALERTS\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $alerts = $m.Groups[1].Value | ConvertFrom-Json
        $alerts[0].sku | Should -Be 'Locked Out Sub' -Because 'the unknown-date row must sort first regardless of how negative a real day value goes'
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot Active assessment card (primary renders, secondary moves to the Copilot tab)' {
    # The render layer used to special-case COPILOT_ACTIVE segments away in formatRec
    # ("informational, no card needed"), which left a PURE Copilot-Active user with a
    # blank assessment pane: the raw rec text is non-empty, so the 'No assessment text
    # available' fallback never fired either -- the pane just rendered an empty list.
    # The scenario text ("active in: Teams, Word") is exactly what a consultant wants
    # visible on that user, so the segment must render as a normal tag card.
    It 'formatRec skips a COPILOT_ACTIVE segment only when it is NOT the primary one' {
        # REBASELINED 2026-07-28: non-primary COPILOT_ACTIVE segments now render on the Copilot
        # Adoption tab instead of the assessment card. The primary position (i === 0) still
        # renders -- sole-tag pure rows never reach a card at all (heatmap: filtered from USERS;
        # remediation: no package membership without money), so the historical blank-pane
        # regression this test guarded cannot recur.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' `
                -Recommendation 'Microsoft 365 Copilot license assigned, active in: Teams, Word. Monitor adoption depth for ROI.' `
                -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-card')
        # The skip must be CONDITIONAL: the old unconditional form blanked the primary card too.
        $html | Should -Not -BeLike "*if (tag === 'COPILOT_ACTIVE') return*"
        $html | Should -BeLike "*if (tag === 'COPILOT_ACTIVE' && i > 0 && parts.length > 1) return null;*"
    }

    It 'Carries the Copilot Active rec text and tag label so the rendered card has content' {
        # REBASELINED 2026-07-28 (Copilot-Active presentation move): the fixture row now carries
        # secondary money. A PURE Copilot-Active row (savings 0, compliance 0) no longer reaches
        # the assessment views at all -- it renders on the Copilot Adoption tab -- so pinning the
        # blank-pane fix on a pure row would pin a card that is deliberately absent. The invariant
        # under test is unchanged and still load-bearing: whenever a COPILOT_ACTIVE segment DOES
        # render, it must carry its text and tag label rather than be special-cased into an empty
        # pane. The pure-row exclusion itself is pinned in the KPI Describe's presentation-move
        # Context; the sibling source-level assertion above still guards formatRec directly.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' `
                -Recommendation 'Microsoft 365 Copilot license assigned, active in: Teams, Word. Monitor adoption depth for ROI.' `
                -Savings '234' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'cp-card-body')
        $html | Should -BeLike '*Monitor adoption depth for ROI*'
        $html | Should -BeLike '*COPILOT_ACTIVE*'
    }
}

# ================================================================
# Tag-based tile counting sweep (2026-07-13): tiles counted users by
# primary category + a RecKey prose regex; 9 of 10 RecKeys matched
# nothing after the advisory-tone rewrite, so a finding whose primary
# slot went to a higher-priority scenario vanished from its tile (the
# Guest tile read 0 while 2 licensed guests existed on a real run).
# ================================================================

Describe 'M365-Heatmap.ps1 -- tag-based tile membership' {

    function script:Get-Tiles([string]$Html) {
        $m = [regex]::Match($Html, 'const TILES\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        return ($m.Groups[1].Value | ConvertFrom-Json)
    }

    It 'Guest tile counts a demoted GUEST_REVIEW carrier; savings stay with the primary tile' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'guest@ext.com' -Name 'Guest' -Category 'Dormant' -AllTags 'DORMANT; GUEST_REVIEW' -Savings '104' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-guest')
        $tiles = Get-Tiles $html
        $guestTile = $tiles | Where-Object { $_.label -eq 'Guest w/ Paid Licenses' }
        $guestTile.users | Should -Be 1
        (ConvertTo-StableDecimal $guestTile.savings) | Should -Be 0 -Because 'the euros are booked once, under the Dormant primary tile'
        $dormantTile = $tiles | Where-Object { $_.label -eq 'Dormant Accounts' }
        (ConvertTo-StableDecimal $dormantTile.savings) | Should -Be 104
    }

    It 'Creates a tag tile for a finding class that never wins the primary slot (40-user Business Downgrade class)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'bd1@c.com' -Name 'One' -Category 'Security Gap' -AllTags 'SECURITY_GAP; BIZ_DOWNGRADE' -Savings '70' -Tier '3')
            (New-HeatmapUserRow -Upn 'bd2@c.com' -Name 'Two' -Category 'Security Gap' -AllTags 'SECURITY_GAP; BIZ_DOWNGRADE' -Savings '70' -Tier '3')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-tagtile')
        $tiles = Get-Tiles $html
        # 'Business Downgrade' never appears as a primary category, so no category
        # auto-tile exists -- the tag pass must still surface the finding class.
        $bdTile = $tiles | Where-Object { $_.label -eq 'Business Downgrade' }
        $bdTile | Should -Not -BeNullOrEmpty -Because 'a demoted-only finding class must not vanish from the grid'
        $bdTile.users | Should -Be 2
        (ConvertTo-StableDecimal $bdTile.savings) | Should -Be 0
    }

    It 'A demoted tag attaches to an existing tile via its TagDisplay label instead of duplicating it' {
        # DUPLICATE_NOTE has TagDisplay label 'Duplicate Review' -- it must join the
        # predefined 'Duplicate Review' tile, not spawn a second tile with the same name.
        $rows = @(
            (New-HeatmapUserRow -Upn 'dn@c.com' -Name 'Dup' -Category 'Duplicate Coverage' -AllTags 'DUPLICATE; DUPLICATE_NOTE' -Savings '20' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-attach')
        $tiles = Get-Tiles $html
        @($tiles | Where-Object { $_.label -eq 'Duplicate Review' }).Count | Should -Be 1
    }

    It 'Fixed stale CatKey: a Copilot At Risk primary row lands on the predefined tile, no duplicate auto-tile' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'w@c.com' -Name 'Watch' -Category 'Copilot At Risk' -AllTags 'COPILOT_WATCHLIST' -Savings '0' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-watchlist')
        $tiles = Get-Tiles $html
        $carTiles = @($tiles | Where-Object { $_.label -eq 'Copilot At Risk' })
        $carTiles.Count | Should -Be 1 -Because 'the old copilot.watchlist CatKey matched nothing, spawning an auto-tile duplicate'
        $carTiles[0].users | Should -Be 1
    }

    It 'The Copilot At Risk tile of the rendered page carries the subtitle "Copilot adoption to review", not the old zero-usage one (owner decision 2026-10-24)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'w@c.com' -Name 'Watch' -Category 'Copilot At Risk' -AllTags 'COPILOT_WATCHLIST' -Savings '0' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-watchlist-desc')
        $carTiles = @(Get-Tiles $html | Where-Object { $_.label -eq 'Copilot At Risk' })
        $carTiles.Count | Should -Be 1
        $carTiles[0].desc | Should -BeExactly 'Copilot adoption to review'
        $html | Should -Not -Match 'Zero usage, active in M365'
        $html | Should -Not -Match 'Zero Copilot usage'
    }

    It 'Tile JSON carries tags[] and no recKey; the modal matches on RawTags' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-schema')
        $tiles = Get-Tiles $html
        $dormantTile = $tiles | Where-Object { $_.label -eq 'Dormant Accounts' }
        @($dormantTile.tags) | Should -Contain 'DORMANT'
        $dormantTile.PSObject.Properties.Name | Should -Not -Contain 'recKey'
        $html | Should -BeLike '*u.RawTags*'
        # The dead ALL-CAPS prose regexes are gone from the tile pipeline
        $html | Should -Not -BeLike "*RecKey='NO ACTIVITY detected'*"
    }

    It 'Removed dead tiles do not render (no scenario emits their categories, no tag maps to them)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tile-dead')
        $tiles = Get-Tiles $html
        @($tiles | Where-Object { $_.label -eq 'Add-On Usage Review' }).Count | Should -Be 0
        @($tiles | Where-Object { $_.label -eq 'Right-Sizing Opportunities' }).Count | Should -Be 0
    }
}

Describe 'M365-Heatmap.ps1 -- License Inventory (Licenses & Subscriptions tab)' {
    It 'Embeds SKU_INVENTORY from the SkuInventory CSV and renders it on the relabeled tab' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT' -Savings '100')
        $inv = @(
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00'),
            (New-SkuInventoryRow -Sku 'FLOW_FREE' -Name 'Microsoft Power Automate Free' -Total 10000 -Consumed 42)
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'inv-embed') -SkuInvRows $inv
        # Const embedded with parsed numerics (Parse-Decimal on the European price string)
        $html | Should -BeLike '*const SKU_INVENTORY =*'
        $html | Should -BeLike '*"sku":"SPE_E3"*'
        $html | Should -BeLike '*"total":100*'
        $html | Should -BeLike '*"consumed":80*'
        $html | Should -BeLike '*"price":33.2*'
        $html | Should -BeLike '*"annual":31872*'
        # Render function exists, is invoked, and targets its own container
        $html | Should -BeLike '*function renderSkuInventory()*'
        $html | Should -BeLike '*renderSkuInventory();*'
        $html | Should -BeLike '*id="sku-inventory-section"*'
        # Tab relabeled: complete estate + alerts now share the surface
        $html | Should -BeLike '*Licenses &amp; Subscriptions*'
        $html | Should -Not -BeLike '*>&#9888;</span> Subscription Alerts</button>*'
    }

    It 'Splits paid SKUs (annual-cost sorted) from free/unpriced SKUs in the render logic' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT')
        $inv = @((New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Price '33,20' -Annual '1000,00'))
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'inv-split') -SkuInvRows $inv
        # Source-presence pins (this suite has no JS harness by convention): the paid
        # filter, the annual-cost sort, and the free-section subheading must all exist
        # inside renderSkuInventory's body.
        $fnBody = [regex]::Match($html, 'function renderSkuInventory\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Not -BeNullOrEmpty
        $fnBody | Should -BeLike '*s.price > 0*'
        $fnBody | Should -BeLike '*b.annual - a.annual*'
        $fnBody | Should -BeLike '*Free &amp; unpriced*'
        # XSS: names/statuses flow through escHtml before hitting innerHTML
        $fnBody | Should -BeLike '*escHtml(*'
    }

    It 'Excludes trial SKUs from the "paid seats in use" headline and paid bucket (cubic PR #73 catch)' {
        # A trial subscription (e.g. an E5 trial) can carry a real catalog price in
        # M365SkuPricing.csv even though Microsoft isn't billing it yet -- price>0 is
        # a list-price lookup, not evidence of real spend. Counting it as "paid" would
        # overstate both the paid-seat headline and the hypothetical annual-cost sum.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT')
        $inv = @((New-SkuInventoryRow -Sku 'SPE_E5' -Name 'Microsoft 365 E5' -Total 10 -Consumed 5 -Price '48,50' -Annual '2910,00' -IsTrial 'True'))
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'inv-trial') -SkuInvRows $inv
        $fnBody = [regex]::Match($html, 'function renderSkuInventory\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Not -BeNullOrEmpty
        # The paid-bucket filter must exclude trial rows, not just check price>0
        $fnBody | Should -BeLike '*s.price > 0 && !s.trial*'
        $fnBody | Should -Not -BeLike '*Free &amp; unpriced (1)*' -Because 'a priced trial SKU is neither ordinary paid nor free -- it needs its own bucket, not silent misclassification'
        $fnBody | Should -BeLike '*Trial*'
    }

    It 'Unhides the tab when inventory rows exist even with zero subscription alerts' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT')
        $inv = @((New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Price '33,20' -Annual '1000,00'))
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'inv-tab') -SkuInvRows $inv
        # renderSkuInventory must unhide sub-alerts-tab-btn itself (renderSubAlerts
        # early-returns when SUB_ALERTS is empty, so it can no longer be the only unhider)
        $fnBody = [regex]::Match($html, 'function renderSkuInventory\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -BeLike '*sub-alerts-tab-btn*'
    }

    It 'Stays graceful when no SkuInventory CSV exists (empty const, no crash)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'inv-absent')
        # [] is a wildcard character class, so pin via literal Contains instead of -BeLike
        $html.Contains('const SKU_INVENTORY = []') | Should -BeTrue
    }
}

Describe 'M365-Heatmap.ps1 -- spend counted, not assessed (owner decision 2026-10-12)' {
    # Total Annual M365 Spend (the executive summary's Overview row, which the KPI reads) now carries two terms no user row's
    # 'Annual License Cost (EUR)' holds: the Dynamics 365 app licences (column 'Unassessed Licence Cost (EUR)') and the tenant-level
    # subscriptions. Neither is a saving, so the savings KPI does not move; the spend KPI's tooltip names the two terms so that
    # "per-user assigned" does not quietly absorb them.
    BeforeAll {
        function script:Get-SpendKpi {
            param([string]$Html, [string]$Label)
            $m = [regex]::Match($Html, '(?s)<div class="kpi[^"]*" title="([^"]*)">\s*<div class="label">' + [regex]::Escape($Label) + '</div>\s*<div class="value">([^<]*)</div>')
            if (-not $m.Success) { throw "no KPI tile labelled '$Label'" }
            [pscustomobject]@{ Title = $m.Groups[1].Value; Value = $m.Groups[2].Value }
        }
        function script:Format-N0 { param([decimal]$Value) $Value.ToString('N0', [cultureinfo]::InvariantCulture) }
        $script:hsRows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500' -Cost '500' -Licenses 'Microsoft 365 E3')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'No Findings' -AllTags '' -Cost '1372.08' -Licenses 'Microsoft 365 E3; Dynamics 365 for Sales Enterprise Edition')
        )
        $script:hsOverview = [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = '2'; 'Annual Amount (EUR)' = '24064.88'; 'Pct of Spend' = '100.0%' }
        $script:hsPool = [PSCustomObject]@{ Tier = 'Pool'; Category = 'Microsoft 365 E3 (20/100 unassigned)'; Users = '20'; 'Annual Amount (EUR)' = '9520.80'; 'Pct of Spend' = '39.6%' }
        # The part of the Dynamics amount a whole-account removal resting on sign-in evidence alone BOOKS (the second owner decision of 2026-10-12): the exec
        # summary's own row for it, which the tooltip reads by its label.
        $script:hsClaimed = [PSCustomObject]@{ Tier = 'Spend'; Category = 'Dynamics 365 app licences booked for removal: 1 account(s)'; Users = '1'; 'Annual Amount (EUR)' = '1092.00'; 'Pct of Spend' = '4.5%' }
        $script:hsSpend = @(
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'Tenant-level subscription: Dataverse Database Capacity'; Users = '20'; 'Annual Amount (EUR)' = '8328.00'; 'Pct of Spend' = '34.6%' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'Tenant-level subscription: Office 365 Extra File Storage'; Users = '1000'; 'Annual Amount (EUR)' = '2160.00'; 'Pct of Spend' = '9.0%' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'TENANT-LEVEL SUBSCRIPTIONS TOTAL'; Users = ''; 'Annual Amount (EUR)' = '10488.00'; 'Pct of Spend' = '43.6%' }
            [PSCustomObject]@{ Tier = 'Spend'; Category = 'Unassessed app licences (Dynamics 365): 2 account(s)'; Users = '2'; 'Annual Amount (EUR)' = '2184.00'; 'Pct of Spend' = '9.1%' }
        )
    }

    It 'the Total Annual Spend KPI shows the Overview row''s figure, and its tooltip names the Dynamics licences and the tenant-level subscriptions beside the pool' {
        $html = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-kpi') -SummaryRows (@($script:hsOverview, $script:hsPool) + $script:hsSpend)
        $kpi = Get-SpendKpi -Html $html -Label 'Total Annual Spend'
        $kpi.Value | Should -Be "&euro;$(Format-N0 24064.88)/yr"
        $assigned = Format-N0 (24064.88 - 9520.80 - 2184.00 - 10488.00)
        $kpi.Title | Should -BeLike "Per-user assigned: &euro;$assigned + Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 2184) + Tenant-level subscriptions: &euro;$(Format-N0 10488) + Unassigned pool: &euro;$(Format-N0 9520.80)*"
    }

    It 'CONTROL: without the Spend rows the tooltip is the two-term sentence it always was' {
        $html = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-kpi-none') -SummaryRows @($script:hsOverview, $script:hsPool)
        $kpi = Get-SpendKpi -Html $html -Label 'Total Annual Spend'
        $kpi.Title | Should -BeLike "Per-user assigned: &euro;$(Format-N0 (24064.88 - 9520.80)) + Unassigned pool: &euro;$(Format-N0 9520.80)&#10;*"
        $kpi.Title | Should -Not -BeLike '*Dynamics 365 licences*'
        $kpi.Title | Should -Not -BeLike '*Tenant-level subscriptions*'
    }

    It 'only the terms that exist are named: the Dynamics licences alone, then the tenant-level subscriptions alone' {
        $dynOnly = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-kpi-dyn') -SummaryRows @($script:hsOverview, $script:hsPool, $script:hsSpend[3])
        (Get-SpendKpi -Html $dynOnly -Label 'Total Annual Spend').Title | Should -BeLike '*Dynamics 365 licences (counted, not assessed): &euro;*'
        (Get-SpendKpi -Html $dynOnly -Label 'Total Annual Spend').Title | Should -Not -BeLike '*Tenant-level subscriptions*'
        $tlOnly = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-kpi-tl') -SummaryRows @($script:hsOverview, $script:hsPool, $script:hsSpend[2])
        (Get-SpendKpi -Html $tlOnly -Label 'Total Annual Spend').Title | Should -BeLike '*Tenant-level subscriptions: &euro;*'
        (Get-SpendKpi -Html $tlOnly -Label 'Total Annual Spend').Title | Should -Not -BeLike '*Dynamics 365 licences*'
    }

    It 'the savings KPI does not move with the Spend rows: nothing counted-but-not-assessed is a saving' {
        $with = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-sav-with') -SummaryRows (@($script:hsOverview, $script:hsPool) + $script:hsSpend)
        $without = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-sav-without') -SummaryRows @($script:hsOverview, $script:hsPool)
        (Get-SpendKpi -Html $with -Label 'Potential Annual Savings').Value | Should -Be (Get-SpendKpi -Html $without -Label 'Potential Annual Savings').Value
        (Get-SpendKpi -Html $with -Label 'Potential Annual Savings').Value | Should -Be "&euro;$(Format-N0 (500 + 9520.80))/yr" -Because 'non-vacuity: user savings 500 + the pool'
    }

    It 'without an executive summary the spend KPI is the sum of the user rows PLUS the Dynamics column (property-guarded); an older CSV without the column reads its cost alone' {
        $withColumn = @(
            ($script:hsRows[0] | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { '0' } })
            ($script:hsRows[1] | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { '1092.00' } })
        )
        $html = Invoke-Heatmap -Rows $withColumn -Folder (Join-Path $TestDrive 'spend-fallback')
        (Get-SpendKpi -Html $html -Label 'Total Annual Spend').Value | Should -Be "&euro;$(Format-N0 (500 + 1372.08 + 1092.00))/yr"
        # CONTROL: the same rows from an older CSV (no column) read the assessable cost alone.
        $old = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-fallback-old')
        (Get-SpendKpi -Html $old -Label 'Total Annual Spend').Value | Should -Be "&euro;$(Format-N0 (500 + 1372.08))/yr"
    }

    It 'without an executive summary the KPI tooltip names the Dynamics term the fallback summed and the per-user figure leaves it out; an older CSV keeps the two-term sentence (2026-10-12)' {
        $withColumn = @(
            ($script:hsRows[0] | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { '0' } })
            ($script:hsRows[1] | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { '1092.00' } })
        )
        $html = Invoke-Heatmap -Rows $withColumn -Folder (Join-Path $TestDrive 'spend-fallback-tip')
        $kpi = Get-SpendKpi -Html $html -Label 'Total Annual Spend'
        $kpi.Value | Should -Be "&euro;$(Format-N0 (500 + 1372.08 + 1092.00))/yr" -Because 'non-vacuity: the fallback sums the column into the headline'
        # The assessable cost alone is "per-user assigned"; the Dynamics column is its own term; the tenant-level term has no source here.
        $kpi.Title | Should -BeLike "Per-user assigned: &euro;$(Format-N0 (500 + 1372.08)) + Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 1092) + Unassigned pool: &euro;0&#10;*"
        $kpi.Title | Should -Not -BeLike '*Tenant-level subscriptions*'
        # CONTROL: the same rows from an older CSV (no column) have no Dynamics term to name.
        $old = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-fallback-tip-old')
        $oldKpi = Get-SpendKpi -Html $old -Label 'Total Annual Spend'
        $oldKpi.Title | Should -BeLike "Per-user assigned: &euro;$(Format-N0 (500 + 1372.08)) + Unassigned pool: &euro;0&#10;*"
        $oldKpi.Title | Should -Not -BeLike '*Dynamics 365 licences*'
        # CONTROL: with an executive summary the Spend row stays the source (the fallback does not run, the tooltip is the one the rows give).
        $withSummary = Invoke-Heatmap -Rows $withColumn -Folder (Join-Path $TestDrive 'spend-fallback-tip-summary') -SummaryRows (@($script:hsOverview, $script:hsPool) + $script:hsSpend[3])
        (Get-SpendKpi -Html $withSummary -Label 'Total Annual Spend').Title | Should -BeLike "*Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 2184)*"
    }

    It 'when a sign-in route BOOKS part of the Dynamics amount, the tooltip says the term is counted and how much of it is booked for removal; the spend KPI value, the savings KPI and the per-user figure are the same with and without the new row (the first fix round)' {
        $with = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-claimed-with') -SummaryRows (@($script:hsOverview, $script:hsPool) + $script:hsSpend + $script:hsClaimed)
        $without = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-claimed-without') -SummaryRows (@($script:hsOverview, $script:hsPool) + $script:hsSpend)
        $kpiWith = Get-SpendKpi -Html $with -Label 'Total Annual Spend'
        $kpiWithout = Get-SpendKpi -Html $without -Label 'Total Annual Spend'
        $kpiWith.Value | Should -Be "&euro;$(Format-N0 24064.88)/yr" -Because 'non-vacuity: the KPI shows the Overview row''s figure'
        $kpiWith.Value | Should -Be $kpiWithout.Value -Because 'the claim is already inside the headline through the user rows; the new row changes what the tooltip SAYS, not the spend'
        $assigned = Format-N0 (24064.88 - 9520.80 - 2184.00 - 10488.00)
        $kpiWith.Title | Should -BeLike "Per-user assigned: &euro;$assigned + Dynamics 365 licences (counted): &euro;$(Format-N0 2184), of which &euro;$(Format-N0 1092) is booked for removal + Tenant-level subscriptions: &euro;$(Format-N0 10488) + Unassigned pool: &euro;$(Format-N0 9520.80)*"
        $kpiWith.Title | Should -Not -BeLike '*counted, not assessed*' -Because 'part of it IS assessed now: a sign-in route books it'
        # CONTROL: without the new row the Dynamics term is the sentence it always was
        $kpiWithout.Title | Should -BeLike "*Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 2184) + Tenant-level subscriptions*"
        $kpiWithout.Title | Should -Not -BeLike '*booked for removal*'
        (Get-SpendKpi -Html $with -Label 'Potential Annual Savings').Value | Should -Be (Get-SpendKpi -Html $without -Label 'Potential Annual Savings').Value
    }

    It 'the booked row is read only beside the Dynamics row it is a part of: with no Dynamics term the tooltip names none, and a booked amount of 0 changes nothing' {
        $alone = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-claimed-alone') -SummaryRows @($script:hsOverview, $script:hsPool, $script:hsClaimed)
        (Get-SpendKpi -Html $alone -Label 'Total Annual Spend').Title | Should -Not -BeLike '*Dynamics 365 licences*' -Because 'the term that exists is the Dynamics row; a booked part with no counted amount names nothing'
        $zero = $script:hsClaimed | Select-Object *
        $zero.'Annual Amount (EUR)' = '0'
        $withZero = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-claimed-zero') -SummaryRows (@($script:hsOverview, $script:hsPool) + $script:hsSpend + $zero)
        (Get-SpendKpi -Html $withZero -Label 'Total Annual Spend').Title | Should -BeLike "*Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 2184)*"
    }

    It 'without an executive summary the tooltip reads the booked part from the Unassessed Licence Claimed column (property-guarded): booked says "counted ... of which ... is booked for removal", nothing booked and an older CSV keep "counted, not assessed" (the first fix round)' {
        $col = { param($row, $cost, $claimed) $row | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { $cost } }, @{ Name = 'Unassessed Licence Claimed (EUR)'; Expression = { $claimed } } }
        $booked = @((& $col $script:hsRows[0] '0' '0'), (& $col $script:hsRows[1] '1092.00' '1092.00'))
        $kpi = Get-SpendKpi -Html (Invoke-Heatmap -Rows $booked -Folder (Join-Path $TestDrive 'spend-fallback-claimed')) -Label 'Total Annual Spend'
        $kpi.Value | Should -Be "&euro;$(Format-N0 (500 + 1372.08 + 1092.00))/yr" -Because 'non-vacuity: the fallback sums the cost column into the headline'
        $kpi.Title | Should -BeLike "Per-user assigned: &euro;$(Format-N0 (500 + 1372.08)) + Dynamics 365 licences (counted): &euro;$(Format-N0 1092), of which &euro;$(Format-N0 1092) is booked for removal + Unassigned pool: &euro;0&#10;*"
        # CONTROL: the column present and 0 (nothing booked) keeps the old term
        $none = @((& $col $script:hsRows[0] '0' '0'), (& $col $script:hsRows[1] '1092.00' '0'))
        (Get-SpendKpi -Html (Invoke-Heatmap -Rows $none -Folder (Join-Path $TestDrive 'spend-fallback-unclaimed')) -Label 'Total Annual Spend').Title |
            Should -BeLike "*Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 1092) + Unassigned pool*"
        # CONTROL: an older CSV (no claimed column at all) reads the same
        $older = @(($script:hsRows[0] | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { '0' } }), ($script:hsRows[1] | Select-Object *, @{ Name = 'Unassessed Licence Cost (EUR)'; Expression = { '1092.00' } }))
        (Get-SpendKpi -Html (Invoke-Heatmap -Rows $older -Folder (Join-Path $TestDrive 'spend-fallback-older')) -Label 'Total Annual Spend').Title |
            Should -BeLike "*Dynamics 365 licences (counted, not assessed): &euro;$(Format-N0 1092) + Unassigned pool*"
    }

    It 'the licence inventory carries a tenant-level subscription''s cost and a priced Dynamics licence''s price, which the render''s own rules (price > 0, annual > 0) read' {
        $tenant = New-SkuInventoryRow -Sku 'SHAREPOINTSTORAGE' -Name 'Office 365 Extra File Storage' -Total 1000 -Consumed 0 -Price '0,18' -Annual '2160,00'
        $tenant.AppliesTo = 'Company'
        $dyn = New-SkuInventoryRow -Sku 'DYN365_ENTERPRISE_SALES' -Name 'Dynamics 365 for Sales Enterprise Edition' -Total 5 -Consumed 2 -Price '91,00' -Annual '2184,00'
        $html = Invoke-Heatmap -Rows $script:hsRows -Folder (Join-Path $TestDrive 'spend-inv') -SkuInvRows @($tenant, $dyn)
        $html | Should -BeLike '*"sku":"SHAREPOINTSTORAGE"*'
        $html | Should -BeLike '*"annual":2160*'
        $html | Should -BeLike '*"sku":"DYN365_ENTERPRISE_SALES"*'
        $html | Should -BeLike '*"price":91*'
        $fnBody = [regex]::Match($html, 'function renderSkuInventory\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -BeLike '*const paid = SKU_INVENTORY.filter(s => s.price > 0 && !s.trial)*' -Because 'a priced Dynamics licence is in the paid bucket by the existing rule, so it leaves Free & unpriced'
        $fnBody | Should -BeLike "*(s.annual > 0 ? fmtEur(s.annual) : '-')*" -Because 'and a tenant-level subscription shows its cost, not a dash'
    }
}

# ================================================================
# Licenses & Subscriptions tab: a tenant subscription is named as what it is (owner decision 2026-10-12)
# ================================================================
# A tenant-level subscription (storage per GB, a Dataverse capacity, a plan bought for the whole tenant, a pool of shared Cloud PCs) is
# priced by the inventory CSV on the units BOUGHT, and the tab used to render it as seats: "0 / 1600" under Assigned, 1600 under Available,
# a 0% bar and the whole bill under "per year assigned" -- a subscription nobody uses that still costs money, the opposite of the truth.
# Two Describes. The first reads the PowerShell side: the flag the page embeds, its lockstep with Helpers' Test-SkuIsTenantLevel (the
# reading the inventory CSV was priced with), and the sentences on the Unassigned Licenses modal and in the guide. The second RUNS the
# page's own renderSkuInventory in node -- lifted out of the rendered HTML by signature, never a copy kept here -- and reads the markup.
Describe 'M365-Heatmap.ps1 -- tenant subscriptions in the licence inventory: the flag and the sentences (owner decision 2026-10-12)' {
    BeforeAll {
        $script:tsRoot = (Resolve-Path (Join-Path (Split-Path -Parent $script:scriptPath) '..')).Path
        $script:tsUserRows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT' -Savings '100')

        # Test-SkuIsTenantLevel's answer for each { Sku; AppliesTo } pair, asked in a clean child session the way Export-SkuInventoryCsv asks
        # it (the part number, and the one subscription object that carries its AppliesTo), so no module state reaches the Pester session.
        function script:Get-TsHelperReading {
            param([object[]]$Pairs)
            $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-ts-helper-$([guid]::NewGuid().ToString('N')).ps1")
            $inFile = "$child.in.json"
            $outFile = "$child.out.json"
            $body = @'
$ErrorActionPreference = 'Stop'
Import-Module "__REPO__\modules\Helpers.psm1" -Force -DisableNameChecking
$sd = Initialize-SkuData -ScriptRoot '__REPO__' -WarningAction SilentlyContinue 6> $null
$pairs = @([System.IO.File]::ReadAllText('__IN__', [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
$answers = @($pairs | ForEach-Object {
    [bool](Test-SkuIsTenantLevel -Sku $_.Sku -SubscribedSkus @([pscustomobject]@{ SkuPartNumber = $_.Sku; AppliesTo = $_.AppliesTo }) -SkuData $sd)
})
[System.IO.File]::WriteAllText('__OUT__', (ConvertTo-Json -InputObject $answers -Compress), (New-Object System.Text.UTF8Encoding $false))
'@
            $body = $body.Replace('__REPO__', $script:tsRoot).Replace('__IN__', $inFile).Replace('__OUT__', $outFile)
            try {
                [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
                [System.IO.File]::WriteAllText($inFile, (ConvertTo-Json -InputObject @($Pairs) -Compress), (New-Object System.Text.UTF8Encoding $false))
                $raw = (& pwsh -NoProfile -File $child 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "helper child failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $outFile)) { throw "helper child wrote no answers:`n$raw" }
                return @([System.IO.File]::ReadAllText($outFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -LiteralPath $child, $inFile, $outFile -Force -ErrorAction SilentlyContinue
            }
        }

        # The Unassigned Licenses tile and its modal exist only with a pool row, so the page that carries the sentences has one.
        $script:tsSummary = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = '1'; 'Annual Amount (EUR)' = '5000.00'; 'Pct of Spend' = '100.0%' }
            [PSCustomObject]@{ Tier = 'Pool'; Category = 'Microsoft 365 E3 (5/100 unassigned)'; Users = '5'; 'Annual Amount (EUR)' = '1986.00'; 'Pct of Spend' = '' }
        )
        $script:tsSentence = 'Tenant subscriptions (storage, capacity, plans bought for the whole tenant) have no assignable seats and are never listed here; they are counted in Total Annual M365 Spend.'
        $script:tsPageHtml = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'ts-sentences') -SummaryRows $script:tsSummary `
            -SkuInvRows @((New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00'))
    }

    It 'embeds tenant:true for a Company row and tenant:false for a User row' {
        $inv = @(
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00'),
            (New-SkuInventoryRow -Sku 'ZZ_TENANT_PLAN' -Name 'A plan bought for the tenant' -Total 3 -Consumed 0 -Price '10,00' -Annual '360,00' -AppliesTo 'Company')
        )
        $html = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'ts-embed') -SkuInvRows $inv
        $html | Should -Match '"sku":"ZZ_TENANT_PLAN"[^}]*"tenant":true\}'
        $html | Should -Match '"sku":"SPE_E3"[^}]*"tenant":false\}'
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        $embedded.Count | Should -Be 2
        @($embedded | Where-Object { $_.sku -eq 'ZZ_TENANT_PLAN' })[0].tenant | Should -BeTrue
        @($embedded | Where-Object { $_.sku -eq 'SPE_E3' })[0].tenant | Should -BeFalse
    }

    It 'embeds tenant:true for a part number in the catalogue''s tenantLevelSkus list even when the row says User; the same row on a part number outside the list is false' {
        $catalogue = [System.IO.File]::ReadAllText((Join-Path $script:tsRoot 'data\M365SkuData.json')) | ConvertFrom-Json
        @($catalogue.tenantLevelSkus) | Should -Contain 'SHAREPOINTSTORAGE' -Because 'non-vacuity: the list this test reads through the page is really in the catalogue'
        $inv = @(
            (New-SkuInventoryRow -Sku 'SHAREPOINTSTORAGE' -Name 'Office 365 Extra File Storage' -Total 1000 -Consumed 0 -Price '0,18' -Annual '2160,00' -AppliesTo 'User'),
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00' -AppliesTo 'User')
        )
        $html = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'ts-listed') -SkuInvRows $inv
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        @($embedded | Where-Object { $_.sku -eq 'SHAREPOINTSTORAGE' })[0].tenant | Should -BeTrue
        @($embedded | Where-Object { $_.sku -eq 'SPE_E3' })[0].tenant | Should -BeFalse
    }

    It 'an inventory CSV from an older run (no AppliesTo column) keeps every row and reads tenant:false for one outside the list; a listed part number still reads true' {
        $inv = @(
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00'),
            (New-SkuInventoryRow -Sku 'ZZ_TENANT_PLAN' -Name 'A plan bought for the tenant' -Total 3 -Consumed 0 -Price '10,00' -Annual '360,00' -AppliesTo 'Company'),
            (New-SkuInventoryRow -Sku 'SHAREPOINTSTORAGE' -Name 'Office 365 Extra File Storage' -Total 1000 -Consumed 0 -Price '0,18' -Annual '2160,00')
        ) | Select-Object -Property * -ExcludeProperty AppliesTo
        $inv[0].PSObject.Properties['AppliesTo'] | Should -BeNullOrEmpty -Because 'non-vacuity: the CSV really has no AppliesTo column'
        $html = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'ts-old-csv') -SkuInvRows $inv
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        $embedded.Count | Should -Be 3 -Because 'a missing column must not drop a row (the heatmap runs under StrictMode)'
        @($embedded | Where-Object { $_.sku -eq 'SPE_E3' })[0].tenant | Should -BeFalse
        @($embedded | Where-Object { $_.sku -eq 'ZZ_TENANT_PLAN' })[0].tenant | Should -BeFalse -Because 'the flag is the only fact that names this part number, and the old CSV does not carry it'
        @($embedded | Where-Object { $_.sku -eq 'SHAREPOINTSTORAGE' })[0].tenant | Should -BeTrue
    }

    It 'reads a row exactly as Helpers'' Test-SkuIsTenantLevel does: the flag, the catalogue list, a plain row and the spellings the helper normalises' {
        # LOCKSTEP. The heatmap is a standalone CSV post-processor and keeps its own copy of the reading the inventory CSV was priced with;
        # this compares the two on the same rows, through the page the script really writes and a child session that really imports Helpers.
        $cases = @(
            @{ Why = 'Company flag, part number in no list'; Sku = 'ZZ_COMPANY_FLAGGED'; AppliesTo = 'Company'; Expected = $true }
            @{ Why = 'User flag, part number in the list'; Sku = 'SHAREPOINTSTORAGE'; AppliesTo = 'User'; Expected = $true }
            @{ Why = 'User flag, part number in no list'; Sku = 'SPE_E3'; AppliesTo = 'User'; Expected = $false }
            @{ Why = 'listed part number with a zero-width space'; Sku = ('SHAREPOINTSTORAGE' + [char]0x200B); AppliesTo = 'User'; Expected = $true }
            @{ Why = 'listed part number, lower case and padded'; Sku = ' sharepointstorage '; AppliesTo = 'User'; Expected = $true }
            @{ Why = 'Company flag in lower case'; Sku = 'ZZ_COMPANY_FLAGGED_LOWER'; AppliesTo = 'company'; Expected = $true }
        )
        $inv = @($cases | ForEach-Object { New-SkuInventoryRow -Sku $_.Sku -Name "lockstep: $($_.Why)" -AppliesTo $_.AppliesTo })
        $html = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'ts-lockstep') -SkuInvRows $inv
        $page = @(Get-EmbeddedSkuInventory -Html $html)
        $helper = @(Get-TsHelperReading -Pairs ($cases | ForEach-Object { @{ Sku = $_.Sku; AppliesTo = $_.AppliesTo } }))
        $page.Count | Should -Be $cases.Count -Because 'no row may be dropped'
        $helper.Count | Should -Be $cases.Count
        for ($index = 0; $index -lt $cases.Count; $index++) {
            $helper[$index] | Should -Be $cases[$index].Expected -Because "non-vacuity, Helpers' own answer for: $($cases[$index].Why)"
            $page[$index].tenant | Should -Be $helper[$index] -Because "the heatmap and Test-SkuIsTenantLevel must name the same rows: $($cases[$index].Why)"
        }
    }

    It 'the Unassigned Licenses modal subtitle says tenant subscriptions are never listed there and are counted in Total Annual M365 Spend' {
        $subtitle = [regex]::Match($script:tsPageHtml, 'margin-bottom:16px">(Paid licenses in the tenant pool[^<]*)</div>')
        $subtitle.Success | Should -BeTrue -Because 'the pool modal subtitle must be found in the page'
        $subtitle.Groups[1].Value | Should -BeExactly ('Paid licenses in the tenant pool with unassigned seats generating waste. ' + $script:tsSentence)
        ([regex]::Matches($script:tsPageHtml, [regex]::Escape($script:tsSentence))).Count | Should -Be 2 -Because 'once in the modal subtitle and once in the Assessment Guide entry'
    }

    It 'the Assessment Guide entry for Unassigned Licenses ends with the same sentence, and the tile''s one-line description is unchanged' {
        $entry = [regex]::Match($script:tsPageHtml, "(?m)^\s*'Unassigned Licenses':'([^\r\n]*)',\s*$")
        $entry.Success | Should -BeTrue -Because 'the guide entry must be found in the page'
        $entry.Groups[1].Value.EndsWith(' ' + $script:tsSentence, [StringComparison]::Ordinal) | Should -BeTrue
        $entry.Groups[1].Value | Should -BeLike 'Purchased seats not assigned to any user. Review whether they cover planned onboarding*' -Because 'the existing guidance stays, ahead of the new sentence'
        $tile = [regex]::Match($script:tsPageHtml, '"label":"Unassigned Licenses","desc":"([^"]*)"')
        $tile.Success | Should -BeTrue -Because 'non-vacuity: the tile is in the page'
        $tile.Groups[1].Value | Should -BeExactly 'Licenses not assigned to any user' -Because 'the tile has room for one line; the sentence lives in its modal and its guide entry'
    }
}

# ============================================================
# Retired licences on the License Inventory (owner decision 2026-10-12), PowerShell side. Export-SkuInventoryCsv writes the catalogue date of a
# licence Microsoft no longer sells into the column Retired (yyyy-MM-dd, blank when the catalogue does not name it). The heatmap reads
# that cell, property-guarded (a CSV from an older run has no such column), and embeds the month as MM/yyyy in each SKU_INVENTORY row.
# ============================================================
Describe 'M365-Heatmap.ps1 -- a retired licence on the License Inventory: the CSV Retired cell becomes the embedded month (2026-10-13)' {
    BeforeAll {
        $script:rcRoot = (Resolve-Path (Join-Path (Split-Path -Parent $script:scriptPath) '..')).Path
        $script:rcUserRows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT' -Savings '100')

        # Get-SkuRetiredDate's and Get-SkuRetiredMonth's answers for each part number, asked in a clean child session that really imports
        # Helpers (no module state reaches the Pester session): the date the CSV would carry and the month the page must show for it.
        function script:Get-RcHelperReading {
            param([string[]]$Skus)
            $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-rc-helper-$([guid]::NewGuid().ToString('N')).ps1")
            $inFile = "$child.in.json"
            $outFile = "$child.out.json"
            $body = @'
$ErrorActionPreference = 'Stop'
Import-Module "__REPO__\modules\Helpers.psm1" -Force -DisableNameChecking
$sd = Initialize-SkuData -ScriptRoot '__REPO__' -WarningAction SilentlyContinue 6> $null
$skus = @([System.IO.File]::ReadAllText('__IN__', [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
$answers = @($skus | ForEach-Object {
    $date = Get-SkuRetiredDate -Sku $_ -SkuData $sd
    [pscustomobject]@{ Sku = $_; Date = $(if ($null -eq $date) { '' } else { $date.ToString('yyyy-MM-dd', [System.Globalization.CultureInfo]::InvariantCulture) }); Month = [string](Get-SkuRetiredMonth -Sku $_ -SkuData $sd) }
})
[System.IO.File]::WriteAllText('__OUT__', (ConvertTo-Json -InputObject $answers -Compress), (New-Object System.Text.UTF8Encoding $false))
'@
            $body = $body.Replace('__REPO__', $script:rcRoot).Replace('__IN__', $inFile).Replace('__OUT__', $outFile)
            try {
                [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
                [System.IO.File]::WriteAllText($inFile, (ConvertTo-Json -InputObject @($Skus) -Compress), (New-Object System.Text.UTF8Encoding $false))
                $raw = (& pwsh -NoProfile -File $child 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "helper child failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $outFile)) { throw "helper child wrote no answers:`n$raw" }
                return @([System.IO.File]::ReadAllText($outFile, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -LiteralPath $child, $inFile, $outFile -Force -ErrorAction SilentlyContinue
            }
        }
    }

    It 'embeds the month as MM/yyyy for a CSV date, trimmed, with its leading zero; the literal the page carries reads "retired":"09/2023"' {
        $inv = @(
            (New-SkuInventoryRow -Sku 'D365_MARKETING_USER' -Name 'Dynamics 365 for Marketing USL' -Total 20 -Consumed 6 -Retired '2023-09-01'),
            (New-SkuInventoryRow -Sku 'MEETING_ROOM' -Name 'Microsoft Teams Rooms Standard' -Total 4 -Consumed 3 -Price '28,50' -Annual '1026,00' -Retired '2022-09-06'),
            (New-SkuInventoryRow -Sku 'ZZ_PADDED' -Name 'A padded date' -Retired ' 2021-01-09 '),
            (New-SkuInventoryRow -Sku 'ZZ_DECEMBER' -Name 'A December date' -Retired '2023-12-31')
        )
        $html = Invoke-Heatmap -Rows $script:rcUserRows -Folder (Join-Path $TestDrive 'rc-embed') -SkuInvRows $inv
        $literal = Get-EmbeddedSkuInventoryLiteral -Html $html
        $literal.Contains('"sku":"D365_MARKETING_USER"') | Should -BeTrue -Because 'non-vacuity: the row is in the page'
        $literal | Should -Match '"sku":"D365_MARKETING_USER"[^}]*"retired":"09/2023"'
        $literal | Should -Match '"sku":"MEETING_ROOM"[^}]*"retired":"09/2022"'
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        $embedded.Count | Should -Be 4
        @($embedded | Where-Object { $_.sku -eq 'D365_MARKETING_USER' })[0].retired | Should -BeExactly '09/2023'
        @($embedded | Where-Object { $_.sku -eq 'MEETING_ROOM' })[0].retired | Should -BeExactly '09/2022'
        @($embedded | Where-Object { $_.sku -eq 'ZZ_PADDED' })[0].retired | Should -BeExactly '01/2021'
        @($embedded | Where-Object { $_.sku -eq 'ZZ_DECEMBER' })[0].retired | Should -BeExactly '12/2023'
    }

    It 'embeds an empty month for a blank cell and for a cell that is not a yyyy-MM-dd date, and keeps every row' {
        $inv = @(
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00' -Retired ''),
            (New-SkuInventoryRow -Sku 'ZZ_TEXT' -Name 'A date written as text' -Retired 'September 2023'),
            (New-SkuInventoryRow -Sku 'ZZ_SHORT' -Name 'A short month' -Retired '2023-9-1'),
            (New-SkuInventoryRow -Sku 'ZZ_MONTH_FIRST' -Name 'A month-first date' -Retired '09/01/2023'),
            (New-SkuInventoryRow -Sku 'ZZ_DATE_TIME' -Name 'A date with a time' -Retired '2023-09-01T00:00:00'),
            (New-SkuInventoryRow -Sku 'ZZ_IMPOSSIBLE' -Name 'A day that does not exist' -Retired '2023-02-30'),
            (New-SkuInventoryRow -Sku 'D365_MARKETING_USER' -Name 'Dynamics 365 for Marketing USL' -Retired '2023-09-01')
        )
        $html = Invoke-Heatmap -Rows $script:rcUserRows -Folder (Join-Path $TestDrive 'rc-blank') -SkuInvRows $inv
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        $embedded.Count | Should -Be 7 -Because 'an unreadable cell must not drop a row'
        foreach ($sku in @('SPE_E3', 'ZZ_TEXT', 'ZZ_SHORT', 'ZZ_MONTH_FIRST', 'ZZ_DATE_TIME', 'ZZ_IMPOSSIBLE')) {
            @($embedded | Where-Object { $_.sku -eq $sku })[0].retired | Should -BeExactly '' -Because $sku
        }
        (Get-EmbeddedSkuInventoryLiteral -Html $html) | Should -Match '"sku":"SPE_E3"[^}]*"retired":""'
        @($embedded | Where-Object { $_.sku -eq 'D365_MARKETING_USER' })[0].retired | Should -BeExactly '09/2023' -Because 'CONTROL: the one readable cell in the same file'
    }

    It 'an inventory CSV from an older run (no Retired column) keeps every row and embeds an empty month for each, even for a part number the catalogue now names' {
        # Built by hand with the columns an older Export-SkuInventoryCsv wrote, not with New-SkuInventoryRow.
        $older = @(
            ([PSCustomObject][ordered]@{
                'SkuPartNumber' = 'MEETING_ROOM'; 'Friendly Name' = 'Microsoft Teams Rooms Standard'; 'SkuId' = '00000000-0000-0000-0000-000000000000'; 'AppliesTo' = 'User'
                'CapabilityStatus' = 'Enabled'; 'Total' = 4; 'Warning' = 0; 'Suspended' = 0; 'ConsumedUnits' = 3; 'Available' = 1; 'Monthly Unit Price (EUR)' = '28,50'
                'Annual Total Cost (EUR)' = '1026,00'; 'Subscription Status' = 'Enabled'; 'Next Lifecycle Date' = ''; 'Days Until Expiry' = ''; 'Is Trial' = 'False'
                'Cloud State' = ''; 'Capacity Utilization %' = 75; 'Pricing Known' = $true }),
            ([PSCustomObject][ordered]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'SkuId' = '00000000-0000-0000-0000-000000000000'; 'AppliesTo' = 'User'
                'CapabilityStatus' = 'Enabled'; 'Total' = 100; 'Warning' = 0; 'Suspended' = 0; 'ConsumedUnits' = 80; 'Available' = 20; 'Monthly Unit Price (EUR)' = '33,20'
                'Annual Total Cost (EUR)' = '31872,00'; 'Subscription Status' = 'Enabled'; 'Next Lifecycle Date' = ''; 'Days Until Expiry' = ''; 'Is Trial' = 'False'
                'Cloud State' = ''; 'Capacity Utilization %' = 80; 'Pricing Known' = $true })
        )
        $older[0].PSObject.Properties['Retired'] | Should -BeNullOrEmpty -Because 'non-vacuity: this CSV has no Retired column'
        $html = Invoke-Heatmap -Rows $script:rcUserRows -Folder (Join-Path $TestDrive 'rc-older') -SkuInvRows $older
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        $embedded.Count | Should -Be 2 -Because 'a missing column must not drop a row (the heatmap runs under StrictMode)'
        @($embedded | Where-Object { $_.sku -eq 'MEETING_ROOM' })[0].retired | Should -BeExactly '' -Because 'the heatmap reads the CSV cell, not the catalogue: an older run says nothing about retirement'
        @($embedded | Where-Object { $_.sku -eq 'SPE_E3' })[0].retired | Should -BeExactly ''
        (Get-EmbeddedSkuInventoryLiteral -Html $html) | Should -Match '"sku":"MEETING_ROOM"[^}]*"retired":""'
    }

    It 'LOCKSTEP: the month the page embeds for the date Get-SkuRetiredDate gives equals Get-SkuRetiredMonth, asked in a clean child session, for the three retired licences and a live one' {
        $skus = @('D365_MARKETING_USER', 'MEETING_ROOM', 'MTR_PREM', 'SPE_E3')
        $helper = @(Get-RcHelperReading -Skus $skus)
        $helper.Count | Should -Be 4
        ($helper | Where-Object { $_.Sku -eq 'D365_MARKETING_USER' }).Month | Should -BeExactly '09/2023' -Because 'non-vacuity: Helpers names the licence'
        ($helper | Where-Object { $_.Sku -eq 'SPE_E3' }).Month | Should -BeExactly '' -Because 'non-vacuity: and does not name a live one'
        $inv = @($helper | ForEach-Object { New-SkuInventoryRow -Sku $_.Sku -Name "lockstep: $($_.Sku)" -Retired $_.Date })
        $html = Invoke-Heatmap -Rows $script:rcUserRows -Folder (Join-Path $TestDrive 'rc-lockstep') -SkuInvRows $inv
        $embedded = @(Get-EmbeddedSkuInventory -Html $html)
        $embedded.Count | Should -Be 4
        foreach ($answer in $helper) {
            @($embedded | Where-Object { $_.sku -eq $answer.Sku })[0].retired | Should -BeExactly $answer.Month -Because "the heatmap and Get-SkuRetiredMonth must print the same month for $($answer.Sku)"
        }
    }
}

Describe 'M365-Heatmap.ps1 -- the License Inventory renders a tenant subscription as units bought (the page''s own renderSkuInventory, node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $script:tsEur = [string][char]0x20AC
        $script:tsUserRows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT' -Savings '100')
        $script:tsSentenceOne = 'A tenant subscription (storage, capacity or a plan bought for the whole tenant) has no assignable seats: its cost is the units bought at list price, it is counted in Total Annual M365 Spend and it is never listed in the Unassigned Licenses tile.'

        # Lifts source out of the RENDERED page by signature, so a rename fails here loudly instead of checking a stale copy.
        function script:Get-TsLifted {
            param([string]$Html, [string[]]$Patterns)
            $lifted = foreach ($pattern in $Patterns) {
                $found = [regex]::Match($Html, $pattern)
                if (-not $found.Success) { throw "could not lift '$pattern' out of the rendered page" }
                $found.Value
            }
            return ($lifted -join "`n")
        }

        # Runs JavaScript in node and returns the JSON the last statement wrote to a file, read back as UTF-8 (a euro sign never crosses a pipe).
        function script:Invoke-TsNode {
            param([string]$Prelude, [string]$Expression)
            $result = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-ts-render-$([guid]::NewGuid().ToString('N')).json")
            $jsFile = [System.IO.Path]::ChangeExtension($result, '.js')
            $js = $Prelude + "`n" + "require('fs').writeFileSync(" + ($result | ConvertTo-Json) + ', JSON.stringify(' + $Expression + "), 'utf8');"
            try {
                [System.IO.File]::WriteAllText($jsFile, $js, (New-Object System.Text.UTF8Encoding $false))
                $raw = (& node $jsFile 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $result)) { throw "node harness wrote no result:`n$raw" }
                return ([System.IO.File]::ReadAllText($result, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -LiteralPath $jsFile, $result -Force -ErrorAction SilentlyContinue
            }
        }

        # renderSkuInventory over an inventory: the page's own embedded rows when none is given, else the rows handed in. fmtEur and escHtml are
        # the page's own; the only stub is the DOM, one box the function writes its markup to.
        function script:Invoke-TsRender {
            param([string]$Html, [object[]]$Inventory)
            $literal = if ($PSBoundParameters.ContainsKey('Inventory')) { ConvertTo-Json -InputObject @($Inventory) -Depth 4 -Compress } else { Get-EmbeddedSkuInventoryLiteral -Html $Html }
            $lifted = Get-TsLifted -Html $Html -Patterns @(
                'function fmtEur\(v\) \{[^\r\n]*\}',
                'function escHtml\(s\) \{[\s\S]*?\r?\n\}',
                'function renderSkuInventory\(\)\s*\{[\s\S]*?\r?\n\}')
            $prelude = @(
                "const SKU_INVENTORY = $literal;",
                $lifted,
                'const tsBox = { innerHTML: "", style: {} };',
                'const document = { getElementById: function () { return tsBox; } };',
                'renderSkuInventory();') -join "`n"
            return (Invoke-TsNode -Prelude $prelude -Expression '{ html: tsBox.innerHTML }').html
        }

        # One row of the rendered table: its markup and its seven cells (attributes, markup, text).
        function script:Get-TsRow {
            param([string]$Markup, [string]$Sku)
            $row = @([regex]::Matches($Markup, '<tr>.*?</tr>', 'Singleline') | Where-Object { $_.Value.Contains('data-sku="' + $Sku + '"') })
            if ($row.Count -ne 1) { throw "expected exactly one row for $Sku, found $($row.Count)" }
            $cells = @([regex]::Matches($row[0].Value, '<td([^>]*)>(.*?)</td>', 'Singleline') | ForEach-Object {
                [pscustomobject]@{ Attrs = $_.Groups[1].Value; Html = $_.Groups[2].Value; Text = ($_.Groups[2].Value -replace '<[^>]+>', '').Trim() }
            })
            return [pscustomobject]@{ Html = $row[0].Value; Cells = $cells }
        }

        # An inventory row as the page embeds it (the fields renderSkuInventory reads).
        function script:New-TsStubRow {
            param([string]$Sku, [string]$Name, [int]$Total, [int]$Consumed, [decimal]$Price, [decimal]$Annual, [bool]$Tenant, [bool]$Trial = $false, [string]$Retired = '')
            [pscustomobject]@{ sku = $Sku; name = $Name; total = $Total; consumed = $Consumed; available = ($Total - $Consumed); price = $Price; annual = $Annual
                               status = 'Enabled'; renew = ''; trial = $Trial; capState = 'Enabled'; retired = $Retired; tenant = $Tenant }
        }

        # Two rows through the whole chain: the CSV, the script's embedding, then the page's own function.
        $inv = @(
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00'),
            (New-SkuInventoryRow -Sku 'SHAREPOINTSTORAGE' -Name 'Office 365 Extra File Storage' -Total 1600 -Consumed 0 -Price '0,18' -Annual '3456,00' -AppliesTo 'Company')
        )
        $script:tsHtml = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'ts-render') -SkuInvRows $inv
        $script:tsMarkup = Invoke-TsRender -Html $script:tsHtml
        $script:tsSeat = Get-TsRow -Markup $script:tsMarkup -Sku 'SPE_E3'
        $script:tsTenant = Get-TsRow -Markup $script:tsMarkup -Sku 'SHAREPOINTSTORAGE'
    }

    It 'runs the page''s own function over the page''s own two rows: one seat row and one tenant subscription' {
        @([regex]::Matches($script:tsMarkup, '<tr><td')).Count | Should -Be 2 -Because 'two body rows (the header row opens with <tr><th)'
        $script:tsSeat.Cells.Count | Should -Be 7
        $script:tsTenant.Cells.Count | Should -Be 7
    }

    It 'a tenant subscription reads as units bought: no assigned count, no availability, no bar, and the annual cost the inventory priced on those units' {
        $cells = $script:tsTenant.Cells
        $cells[1].Text | Should -Be '1600 units'
        $script:tsTenant.Html | Should -Not -BeLike '*0 / 1600*' -Because 'a subscription nobody uses that still costs money is the opposite of the truth'
        $cells[2].Text | Should -Be '-'
        $cells[2].Attrs | Should -BeLike '*color:var(--text-dim)*'
        $cells[3].Text | Should -Be '-'
        $cells[3].Attrs | Should -BeLike '*color:var(--text-dim)*'
        $cells[3].Html | Should -Not -BeLike '*bd-fill*' -Because 'no utilisation bar'
        $cells[3].Html | Should -Not -BeLike '*%*'
        $cells[4].Text | Should -Be "$($script:tsEur)0.18"
        $cells[5].Text | Should -Be "$($script:tsEur)3,456" -Because 'the inventory CSV already priced the row on the units bought: 0.18 x 12 x 1600'
    }

    It 'the status cell of a tenant subscription carries the Tenant subscription chip; a seat row carries no chip' {
        $script:tsTenant.Cells[6].Text | Should -Be 'Tenant subscription'
        $script:tsTenant.Cells[6].Html | Should -BeLike '*var(--p-teal)*'
        $script:tsSeat.Cells[6].Text | Should -BeNullOrEmpty
        $script:tsSeat.Html | Should -Not -BeLike '*Tenant subscription*'
    }

    It 'a seat row renders as it always did: assigned / total, availability, a utilisation bar, the price and the annual cost on the seats assigned' {
        $cells = $script:tsSeat.Cells
        $cells[0].Text | Should -BeExactly 'Microsoft 365 E3'
        $cells[1].Text | Should -Be '80 / 100'
        $cells[1].Attrs | Should -Not -BeLike '*data-sort*' -Because 'only the tenant cell opts out of the numeric sort'
        $cells[2].Text | Should -Be '20'
        $cells[2].Attrs | Should -BeLike '*font-weight:600*'
        $cells[3].Html | Should -BeLike '*bd-fill" style="width:80%*'
        $cells[3].Text | Should -Be '80%'
        $cells[4].Text | Should -Be "$($script:tsEur)33.20"
        $cells[5].Text | Should -Be "$($script:tsEur)31,872"
    }

    It 'the paid-seat headline counts seats: the 1600 units of the tenant subscription are not in it' {
        $script:tsMarkup | Should -BeLike '*2 license type(s) -- 80 of 100 paid seats in use</span>*'
        $script:tsMarkup | Should -Not -BeLike '*80 of 1700*'
    }

    It 'the footnote opens with the tenant-subscription sentence, once, ahead of the assigned-seat sentence' {
        $note = [regex]::Match($script:tsMarkup, '<p style="font-size:11px[^>]*>(.*?)</p>', 'Singleline')
        $note.Success | Should -BeTrue
        $note.Groups[1].Value.StartsWith($script:tsSentenceOne + ' Assigned-seat annual cost at list price.', [StringComparison]::Ordinal) | Should -BeTrue
        ([regex]::Matches($script:tsMarkup, [regex]::Escape($script:tsSentenceOne))).Count | Should -Be 1
    }

    It 'one header serves both row kinds: the annual column reads per year, not per year assigned' {
        $script:tsMarkup | Should -BeLike '*<th>&euro;/yr</th>*'
        $script:tsMarkup | Should -Not -BeLike '*&euro;/yr assigned*'
    }

    It 'a tenant subscription in the free and trial buckets keeps the chip (first among the chips), counts its units in the singular for one, and stays out of the seat headline even when a seat of it is assigned' {
        $stub = @(
            (New-TsStubRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 20 -Consumed 10 -Price 33.2 -Annual 3984 -Tenant $false),
            (New-TsStubRow -Sku 'CDS_FILE_CAPACITY' -Name 'Dataverse File Capacity' -Total 1 -Consumed 1 -Price 3 -Annual 36 -Tenant $true),
            (New-TsStubRow -Sku 'CDS_DB_CAPACITY' -Name 'Dataverse Database Capacity' -Total 2 -Consumed 0 -Price 40 -Annual 960 -Tenant $true -Trial $true),
            (New-TsStubRow -Sku 'WINDOWS_STORE' -Name 'Windows Store for Business' -Total 5 -Consumed 0 -Price 0 -Annual 0 -Tenant $true)
        )
        $markup = Invoke-TsRender -Html $script:tsHtml -Inventory $stub
        $paid = Get-TsRow -Markup $markup -Sku 'CDS_FILE_CAPACITY'
        $trial = Get-TsRow -Markup $markup -Sku 'CDS_DB_CAPACITY'
        $free = Get-TsRow -Markup $markup -Sku 'WINDOWS_STORE'
        $paid.Cells[1].Text | Should -Be '1 unit' -Because 'one unit, singular, and the units bought rather than "1 / 1" assigned of total'
        $paid.Cells[6].Text | Should -Be 'Tenant subscription'
        $trial.Cells[1].Text | Should -Be '2 units'
        $trial.Cells[6].Text | Should -Be 'Tenant subscription Trial' -Because 'the chip comes before the Trial chip'
        $free.Cells[1].Text | Should -Be '5 units'
        $free.Cells[6].Text | Should -Be 'Tenant subscription'
        $free.Cells[2].Text | Should -Be '-'
        $free.Cells[5].Text | Should -Be '-' -Because 'a tenant subscription with no price keeps the dash, like any unpriced row'
        $markup | Should -BeLike '*Free &amp; unpriced (1)*' -Because 'the unpriced tenant subscription stays in the free bucket'
        $markup | Should -BeLike '*4 license type(s) -- 10 of 20 paid seats in use</span>*' -Because 'the only paid SEAT row is the suite; the priced tenant subscription is in the paid bucket but not in the seat headline'
    }

    It 'the Assigned / Total column keeps sorting the seat rows as numbers beside a tenant subscription, which has no assigned count and sorts last in both directions' {
        $stub = @(
            (New-TsStubRow -Sku 'SEATS_NINE' -Name 'Nine of fifty' -Total 50 -Consumed 9 -Price 10 -Annual 1080 -Tenant $false),
            (New-TsStubRow -Sku 'SEATS_EIGHTY' -Name 'Eighty of one hundred' -Total 100 -Consumed 80 -Price 10 -Annual 9600 -Tenant $false),
            (New-TsStubRow -Sku 'TENANT_UNITS' -Name 'Units bought' -Total 1600 -Consumed 0 -Price 0.18 -Annual 3456 -Tenant $true)
        )
        $markup = Invoke-TsRender -Html $script:tsHtml -Inventory $stub
        $cells = @('SEATS_NINE', 'SEATS_EIGHTY', 'TENANT_UNITS' | ForEach-Object { (Get-TsRow -Markup $markup -Sku $_).Cells[1] } | ForEach-Object { @{ attrs = $_.Attrs; text = $_.Text } })
        $lifted = Get-TsLifted -Html $script:tsHtml -Patterns @(
            'var LSORT_NOVALUE = [^\r\n]*',
            'var LSORT_ISO  = [^\r\n]*',
            'var LSORT_DMY  = [^\r\n]*',
            'function lsortCellText\(td\) \{[\s\S]*?\r?\n\}',
            'function lsortNum\(s\) \{[\s\S]*?\r?\n\}',
            'function lsortDate\(s\) \{[\s\S]*?\r?\n\}',
            'function lsortOrder\(vals, dir\) \{[\s\S]*?\r?\n\}')
        # A cell object built from the rendered cell: its attributes and its text, which is all lsortCellText reads off it.
        $prelude = @(
            $lifted,
            "const cells = $(ConvertTo-Json -InputObject $cells -Compress);",
            'function cellObject(c) {',
            '  return { textContent: c.text, querySelector: function () { return null; },',
            '           getAttribute: function (n) { const m = new RegExp("(?:^|\\s)" + n + "=\"([^\"]*)\"").exec(c.attrs); return m ? m[1] : null; } };',
            '}',
            'const values = cells.map(function (c) { return lsortCellText(cellObject(c)); });',
            'function labels(dir) { return lsortOrder(values, dir).map(function (i) { return cells[i].text; }); }') -join "`n"
        $order = Invoke-TsNode -Prelude $prelude -Expression '{ asc: labels(1), desc: labels(-1) }'
        @($order.asc) | Should -Be @('9 / 50', '80 / 100', '1600 units')
        @($order.desc) | Should -Be @('80 / 100', '9 / 50', '1600 units')
    }

    It 'a retired seat row reads exactly "Retired 09/2022" in the dim, small, uppercase chip style; a live row and the page''s own two rows carry no Retired (2026-10-13)' {
        $stub = @(
            (New-TsStubRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 20 -Consumed 10 -Price 33.2 -Annual 3984 -Tenant $false),
            (New-TsStubRow -Sku 'MEETING_ROOM' -Name 'Microsoft Teams Rooms Standard' -Total 4 -Consumed 3 -Price 28.5 -Annual 1026 -Tenant $false -Retired '09/2022')
        )
        $markup = Invoke-TsRender -Html $script:tsHtml -Inventory $stub
        $retired = Get-TsRow -Markup $markup -Sku 'MEETING_ROOM'
        $live = Get-TsRow -Markup $markup -Sku 'SPE_E3'
        $retired.Cells[6].Text | Should -Be 'Retired 09/2022'
        $retired.Cells[6].Html | Should -BeLike '*color:var(--text-dim);font-weight:600;font-size:10px;text-transform:uppercase*'
        $retired.Cells[1].Text | Should -Be '3 / 4' -Because 'a retired seat row keeps its seat cells'
        $live.Cells[6].Text | Should -BeNullOrEmpty
        $live.Html | Should -Not -BeLike '*Retired*'
        # CONTROL: the page's own two rows go through the CSV and the embedding with no Retired cell.
        $script:tsMarkup | Should -Not -BeLike '*Retired*'
    }

    It 'a row that is a tenant subscription, retired and a trial renders the chips in the order Tenant subscription, Retired, Trial; a retired trial seat reads Retired, Trial' {
        $stub = @(
            (New-TsStubRow -Sku 'CDS_RETIRED_TRIAL' -Name 'A retired capacity on trial' -Total 2 -Consumed 0 -Price 40 -Annual 960 -Tenant $true -Trial $true -Retired '09/2023'),
            (New-TsStubRow -Sku 'SEAT_RETIRED_TRIAL' -Name 'A retired seat on trial' -Total 5 -Consumed 1 -Price 10 -Annual 120 -Tenant $false -Trial $true -Retired '09/2022')
        )
        $markup = Invoke-TsRender -Html $script:tsHtml -Inventory $stub
        (Get-TsRow -Markup $markup -Sku 'CDS_RETIRED_TRIAL').Cells[6].Text | Should -Be 'Tenant subscription Retired 09/2023 Trial'
        (Get-TsRow -Markup $markup -Sku 'SEAT_RETIRED_TRIAL').Cells[6].Text | Should -Be 'Retired 09/2022 Trial' -Because 'the chip leads Trial for a seat row too'
    }

    It 'the footnote carries the Retired sentence exactly once when a retired row is on the page, and not at all otherwise; its opening pin holds in both renders' {
        $sentence = ' Retired: a licence Microsoft stopped selling in the month shown.'
        $base = $script:tsSentenceOne + ' Assigned-seat annual cost at list price. Unassigned paid seats also appear in the Pool Waste tile on the Overview tab -- except a licence counted per onboarded server, whose seats are not unassigned.'
        $liveRow = New-TsStubRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 20 -Consumed 10 -Price 33.2 -Annual 3984 -Tenant $false
        $with = Invoke-TsRender -Html $script:tsHtml -Inventory @(
            $liveRow,
            (New-TsStubRow -Sku 'MEETING_ROOM' -Name 'Microsoft Teams Rooms Standard' -Total 4 -Consumed 3 -Price 28.5 -Annual 1026 -Tenant $false -Retired '09/2022'),
            (New-TsStubRow -Sku 'MTR_PREM' -Name 'Teams Rooms Premium' -Total 2 -Consumed 1 -Price 0 -Annual 0 -Tenant $false -Retired '09/2022'))
        $without = Invoke-TsRender -Html $script:tsHtml -Inventory @($liveRow)
        $noteOf = { param($markup) [regex]::Match($markup, '<p style="font-size:11px[^>]*>(.*?)</p>', 'Singleline').Groups[1].Value }
        foreach ($markup in @($with, $without)) {
            (& $noteOf $markup).StartsWith($script:tsSentenceOne + ' Assigned-seat annual cost at list price.', [StringComparison]::Ordinal) | Should -BeTrue
        }
        ([regex]::Matches($with, [regex]::Escape($sentence.Trim()))).Count | Should -Be 1 -Because 'one sentence for the page, not one per retired row'
        (& $noteOf $with) | Should -BeExactly ($base + $sentence)
        ([regex]::Matches($without, 'Retired')).Count | Should -Be 0
        (& $noteOf $without) | Should -BeExactly $base -Because 'with no retired row the footnote is the text it was before the chip existed'
    }

    It 'the month is escaped like every other chip text' {
        $stub = @((New-TsStubRow -Sku 'ZZ_HOSTILE' -Name 'A hostile month' -Total 1 -Consumed 0 -Price 1 -Annual 12 -Tenant $false -Retired '<img src=x onerror=alert(1)>'))
        $markup = Invoke-TsRender -Html $script:tsHtml -Inventory $stub
        $row = Get-TsRow -Markup $markup -Sku 'ZZ_HOSTILE'
        $row.Html | Should -Not -BeLike '*<img*'
        $row.Html | Should -BeLike '*Retired &lt;img src=x onerror=alert(1)&gt;*'
    }

    It 'end to end: a CSV row with a Retired date renders the chip through the script''s own embedding and the page''s own function; a row without one does not' {
        $inv = @(
            (New-SkuInventoryRow -Sku 'SPE_E3' -Name 'Microsoft 365 E3' -Total 100 -Consumed 80 -Price '33,20' -Annual '31872,00'),
            (New-SkuInventoryRow -Sku 'MEETING_ROOM' -Name 'Microsoft Teams Rooms Standard' -Total 4 -Consumed 3 -Price '28,50' -Annual '1026,00' -Retired '2022-09-06'),
            (New-SkuInventoryRow -Sku 'D365_MARKETING_USER' -Name 'Dynamics 365 for Marketing USL' -Total 20 -Consumed 6 -Retired '2023-09-01')
        )
        $html = Invoke-Heatmap -Rows $script:tsUserRows -Folder (Join-Path $TestDrive 'rc-render') -SkuInvRows $inv
        $markup = Invoke-TsRender -Html $html
        (Get-TsRow -Markup $markup -Sku 'MEETING_ROOM').Cells[6].Text | Should -Be 'Retired 09/2022'
        (Get-TsRow -Markup $markup -Sku 'D365_MARKETING_USER').Cells[6].Text | Should -Be 'Retired 09/2023'
        (Get-TsRow -Markup $markup -Sku 'SPE_E3').Cells[6].Text | Should -BeNullOrEmpty
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot period labels follow the real -ReportPeriod (not hardcoded 90d/D90)' {
    It 'Renders "90d"/"D90" for the default D90 period across all three window-labeled sites' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'period-default')
        $heroBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $heroBody | Should -Match "Ever used \(' \+ COPILOT_PERIOD_LABEL \+ '\)" -Because 'the hero KPI label must be built from the real period, not the literal string 90d'
        $matrixBody = [regex]::Match($html, 'function renderCopilotMatrix\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $matrixBody | Should -Match 'ever used, ''\s*\+\s*COPILOT_PERIOD_LABEL' -Because 'the matrix header must use the real period'
        $html | Should -BeLike "*const COPILOT_PERIOD_LABEL = '90d';*"
    }

    It 'Renders "30d" (not 90d) throughout when the audit ran with -ReportPeriod D30' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'period-d30') -ReportPeriod 'D30'
        $html | Should -BeLike "*const COPILOT_PERIOD_LABEL = '30d';*"
        $html | Should -Not -BeLike '*const COPILOT_PERIOD_LABEL = ''90d'';*'
    }

    It 'Falls back to "90d" for an unrecognized -ReportPeriod value (never a garbage label)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'period-garbage') -ReportPeriod 'lifetime'
        $html | Should -BeLike "*const COPILOT_PERIOD_LABEL = '90d';*"
    }

    It 'The app-gap modal uses the real period label, not a hardcoded D90 token' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'period-modal') -ReportPeriod 'D30'
        $html | Should -Not -BeLike '*activity in D90*' -Because 'the literal D90 token must not survive on a D30 run'
        $fnBody = [regex]::Match($html, 'function showCopilotAppGap\([^)]*\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'COPILOT_PERIOD_LABEL' -Because 'the modal must reference the real period, not a literal token'
    }
}

Describe 'M365-Heatmap.ps1 -- expanded hero verdict (beyond the single wide-shallow pattern)' {
    It 'Defines all four new verdict branches with their exact copy' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-branches')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match "Strong, <span class=.cp-em.>everyday adoption</span>" -Because 'Healthy branch headline'
        $fnBody | Should -Match "Fewer than half have <span class=.cp-em.>ever used it</span>" -Because 'Low-reach branch headline'
        $fnBody | Should -Match "Adoption is <span class=.cp-em.>trending up</span>" -Because 'Growing branch headline'
        $fnBody | Should -Match "Adoption is <span class=.cp-em.>trending down</span>" -Because 'Declining branch headline'
        # Original wide-shallow branch preserved unchanged in name/gate
        $fnBody | Should -Match 'isWideShallow = canVerdict && everPct >= 80 && typicalPct !== null && typicalPct < 30'
    }

    It 'Removes the unverified per-app concentration claim from the wide-shallow branch' {
        # The original copy asserted "concentrated in a few apps" -- data this function
        # never inspects (per-app breakdown only exists in Zone 3/renderCopilotMatrix).
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-noapp')
        $html | Should -Not -BeLike '*concentrated in a few apps*'
    }

    It 'Uses round, principled thresholds (50% Healthy floor, 50% Low-reach ceiling, 25% trend change)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-thresholds')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'isHealthy = canVerdict && typicalPct !== null && typicalPct >= 50'
        $fnBody | Should -Match 'isLowReach = canVerdictReach && d\.measured && everPct < 50' -Because 'also requires the usage report to have been measured (cubic PR #74 follow-up)'
        $fnBody | Should -Match 'trendChange >= 0\.25'
        $fnBody | Should -Match 'trendChange <= -0\.25'
    }

    It 'Low-reach is decoupled from the trend-history floor (fires even when trend data is thin/absent)' {
        # everPct/d.total/d.active come entirely from the per-user usage snapshot, a
        # DIFFERENT report from the one backing typicalPct/canVerdict -- the trend
        # collector has its own independent failure history (PR #67: silently 400ing
        # for weeks). Gating the single most actionable Copilot finding (majority-
        # unused licenses) behind trend-report history would suppress it on exactly
        # the runs most likely to lack that history, like a tenant's first-ever audit.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-lowreach-decoupled')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'canVerdictReach = d\.total >= 5' -Because 'Low-reach must use its own gate, independent of stats/trend availability'
        $fnBody | Should -Not -Match 'isLowReach = canVerdict &&' -Because 'Low-reach must NOT require the full trend-history-dependent canVerdict floor'
    }

    It 'Low-reach names the real -ReportPeriod window, not a hardcoded 90 days' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-lowreach-period')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match "in the last ' \+ COPILOT_PERIOD_LABEL" -Because 'the low-reach copy must not hardcode 90 days like the field it was designed to avoid repeating'
        $fnBody | Should -Not -Match 'show no recorded use at all in the last 90 days' -Because 'no hardcoded 90-day literal'
    }

    It 'Guards trend branches with an absolute-magnitude floor (a 1-2 user blip must not read as a meaningful trend)' {
        # Mirrors renderCopilotMatrix's own SIGNAL_MIN=2.0 convention for the identical
        # problem class: a purely RELATIVE change (e.g. 1 -> 2 users = +100%) must not
        # alone qualify as a "meaningful" trend worth a headline claim.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-trend-magnitude')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'HERO_SIGNAL_MIN = 2\.0'
        $fnBody | Should -Match 'trendMagnitudeOk = !!stats && Math\.max\(trendBase, stats\.avgLast\) >= HERO_SIGNAL_MIN'
        $fnBody | Should -Match 'isGrowing = canVerdict && trendMagnitudeOk && trendChange >= 0\.25'
        $fnBody | Should -Match 'isDeclining = canVerdict && trendMagnitudeOk && trendBase > 0 && trendChange <= -0\.25'
    }

    It 'Guards trend calculation against divide-by-zero (a zero first-window base must not throw or produce NaN)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-trend-divzero')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'trendBase > 0 \? \(stats\.avgLast - trendBase\) / trendBase : \(stats\.avgLast > 0 \? Infinity : 0\)' -Because 'a zero base with zero avgLast must resolve to 0 (no real trend), not NaN'
    }

    It 'Preserves the neutral fallback and the existing n>=14/total>=5 confidence floor for the level branches' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $trend = @(1..5 | ForEach-Object { New-CopilotTrendRow -Date ('0{0}/07/2026' -f $_) -Enabled 55 -Active 45 })
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'verdict-neutral-floor') -TrendRows $trend
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'Copilot adoption at a glance' -Because 'a 5-day window must still fall back to neutral even though 45/55=82% would trip isHealthy''s 50% floor'
    }
}

Describe 'M365-Heatmap.ps1 -- Copilot verdict correctness (cubic PR #74 follow-up)' {
    It 'typicalPct divides by the enabled-seat average over the SAME trailing window, not the last day''s count' {
        # Same denominator-discipline bug class as the earlier peakPct/peakWeekPct fixes:
        # avgLast is a WINDOWED average of active users; dividing it by enabledNow (a
        # single day's count) silently mis-states the percentage whenever seat count
        # changed across the window -- which can incorrectly trip/miss the new 50%
        # Healthy threshold (cubic catch).
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'typicalpct-denominator')
        $statsBody = [regex]::Match($html, 'function copilotTrendStats\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $statsBody | Should -Match 'enabledAvgLast\s*=\s*trendAvg\(enabled\.slice\(-win\)\)' -Because 'the stats helper must expose the SAME-window enabled-seat average'
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'stats\.avgLast / stats\.enabledAvgLast' -Because 'typicalPct must divide by the windowed enabled average, not enabledNow'
        $fnBody | Should -Not -Match 'stats\.avgLast / stats\.enabledNow' -Because 'the old mismatched-window denominator must be gone'
    }

    It 'The "Active on a typical day" KPI displays the same windowed seat average it computed the percentage from' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'typicalpct-display')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match "Math\.round\(stats\.enabledAvgLast\) \+ ' seats" -Because 'the displayed "X of Y seats" ratio must match the percentage it visually sits next to, not silently disagree with it'
    }

    It 'Low-reach is suppressed when the Copilot usage report was unmeasured this run (RC2 discipline: unmeasured must not read as confirmed non-adoption)' {
        # A failed Copilot usage download makes every holder's $copilotActive false --
        # indistinguishable from genuine non-use -- which without a guard would make
        # everPct read near-0% and confidently assert "Fewer than half have ever used
        # it" on data that was never actually measured (cubic P1 catch, the exact RC2
        # bug class 100-CopilotAdoption.ps1 already guards against for its OWN text).
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Reclaim' -AllTags 'COPILOT_RECLAIM' -Licenses 'Microsoft_365_Copilot' `
                -Recommendation 'Microsoft 365 Copilot (27,30 EUR/mo) assigned and zero M365 workload activity, but the Copilot usage report was unavailable this run -- Copilot activity could not be measured. Verify Copilot usage before reclaiming. Annual cost: 327,60 EUR')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'lowreach-unmeasured')
        $fnBody = [regex]::Match($html, 'function renderCopilotHero\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'isLowReach = canVerdictReach && d\.measured && everPct < 50' -Because 'Low-reach must require the tenant-wide Copilot usage report to have actually been measured'
        $html | Should -BeLike '*"measured":false*' -Because 'the PS side must detect the unmeasured-usage signature text and embed it as false'
    }

    It 'Low-reach still fires normally when Copilot usage genuinely was measured (no false suppression)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Reclaim' -AllTags 'COPILOT_RECLAIM' -Licenses 'Microsoft_365_Copilot' `
                -Recommendation 'Microsoft 365 Copilot (27,30 EUR/mo) assigned but zero Copilot activity AND zero M365 workload activity. User shows no readiness for AI-assisted productivity. Savings: 27,30 EUR/mo (327,60 EUR/yr).')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'lowreach-measured')
        $html | Should -BeLike '*"measured":true*'
    }
}

Describe 'Route-choice badge (savings-vs-compliance fork indicator)' {
    BeforeAll {
        $script:heatmapSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'Injects TAG_ROUTE_MAP as a JS const, following the TAG_DISPLAY_LABELS injection pattern' {
        $script:heatmapSrc | Should -Match 'const TAG_ROUTE_MAP\s*='
    }

    It 'Defines routeBadge() mirroring the admBadge() precedent' {
        $script:heatmapSrc | Should -Match 'function routeBadge\(rawTags,\s*savings\)'
        $script:heatmapSrc | Should -Match "Savings route AND compliance route assessed"
    }

    It 'Wires routeBadge into the main user table row and the user detail modal header' {
        # renderUserTable's row template
        $script:heatmapSrc | Should -Match '\$\{admBadge\(u\.AdminPriv\)\}\$\{routeBadge\(u\.RawTags,\s*u\.Savings\)\}|\$\{routeBadge\(u\.RawTags,\s*u\.Savings\)\}\$\{admBadge\(u\.AdminPriv\)\}'
    }

    It 'Every admBadge(u.AdminPriv) call site on a RawTags-bearing row also calls routeBadge(u.RawTags, u.Savings), except the two documented exclusions' {
        # Count admBadge(u.AdminPriv) call sites minus the two deliberately-excluded ones
        # (CP_HOLDERS-based showCopilotAppGap table, and the short-key duplicate-names table)
        $allAdmBadgeCalls = [regex]::Matches($script:heatmapSrc, 'admBadge\(u\.AdminPriv\)').Count
        $allAdmBadgeCalls | Should -BeGreaterOrEqual 5 -Because 'sanity check: the 5 in-scope call sites must still exist'
        $routeBadgeCalls = [regex]::Matches($script:heatmapSrc, 'routeBadge\(u\.RawTags,\s*u\.Savings\)').Count
        $routeBadgeCalls | Should -Be ($allAdmBadgeCalls - 1) -Because 'exactly one admBadge(u.AdminPriv) site (the CP_HOLDERS-based showCopilotAppGap table) is deliberately excluded; the short-key duplicate-names table calls admBadge(u.adm), a different literal, so it is not counted by this regex at all'
    }

    It 'Derives the savings-route half of the badge from the user''s actual attributed savings, not merely tag presence (cubic round-2: zero-savings users must not show a false route badge)' {
        $script:heatmapSrc | Should -Match '\(Number\(savings\)\s*\|\|\s*0\)\s*>\s*0'
    }
}

Describe 'M365-Heatmap.ps1 -- tile modal savings attribution (DR-006)' {
    BeforeAll {
        $script:heatmapSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'showTileModal sums totalSav from primary-category matches only, not every tile-matched row' {
        # Display rows PR 2: a primary is an account of the tile's category AT THE TILE'S TIER (the split), so the
        # predicate is the category match AND the tier check.
        $script:heatmapSrc | Should -Match 'const catMatch\s*=\s*u\s*=>\s*!!\(tileRx\s*&&\s*tileRx\.test\(u\.Category\)\)'
        $script:heatmapSrc | Should -Match 'const isPrimaryMatch\s*=\s*u\s*=>\s*catMatch\(u\)\s*&&\s*tierOk\(u\)'
        $script:heatmapSrc | Should -Match 'const primaryMatched\s*=\s*matched\.filter\(isPrimaryMatch\)'
    }

    It 'No longer sums every tile-matched row (primary + tag-only carriers) into the tile total -- the DR-006 double-count bug' {
        $script:heatmapSrc | Should -Not -Match 'const totalSav\s*=\s*matched\.reduce\(\(s,\s*u\)\s*=>\s*s\s*\+\s*u\.Savings,\s*0\)'
    }

    It 'Fix wave 1: totalSav is ALSO route-gated (not a raw primaryMatched.reduce over every primary row) -- the modal must not contradict the countOnly card it was opened from' {
        # Pre-fix-wave-1, this file summed EVERY primary row's raw Savings unconditionally
        # (const totalSav = primaryMatched.reduce((s,u) => s + u.Savings, 0)), which double-
        # counted a route-gated row's money (already suppressed on the card) into the modal
        # total. The route gate must now run before the sum.
        $script:heatmapSrc | Should -Not -Match 'const totalSav\s*=\s*primaryMatched\.reduce\(\(s,\s*u\)\s*=>\s*s\s*\+\s*u\.Savings,\s*0\)'
        # Display rows PR 2: the gate keeps savings- and compliance-route primaries (the money the tile books) and leaves
        # an info-route primary's money to its tier's residual tile; the sum is integer cents; no review is carved out.
        $script:heatmapSrc | Should -Match "if \(routeOf\(u\)\.route !== 'info'\) tileCents \+= Math\.round\(\(Number\(u\.Savings\) \|\| 0\) \* 100\)"
        $script:heatmapSrc | Should -Match 'const totalSav\s*=\s*tileCents\s*/\s*100'
        $script:heatmapSrc | Should -Not -Match "firstTag\s*===\s*'COPILOT_WATCHLIST'" -Because 'COPILOT_WATCHLIST has no monetary exception any more'
    }

    It 'Renders an unattributed marker in the Savings cell for a tag-only carrier row instead of double-booking their euros' {
        $script:heatmapSrc | Should -Match "data-tip=`"Savings attributed under this user's primary category tile`""
        $script:heatmapSrc | Should -Match '\\u2014</span>'
    }

    It 'Fix wave 1: the footer no longer claims a listed user''s missing savings appear in "another tile" -- true for tag-only carriers but false for a route-gated primary row (its own tile IS the primary tile)' {
        $script:heatmapSrc | Should -Not -Match 'Users marked \\u2014 have their savings attributed under their primary category tile\.'
        $script:heatmapSrc | Should -Match "Some users listed above have savings not counted in the total shown here"
        $script:heatmapSrc | Should -Match 'hasUnattributedSavings'
    }

    It 'Adversarial-review LOW: the unattributed-savings footer is not gated on a zero tile total -- any tag-only carrier with savings triggers the disclosure' {
        # The em-dash placeholder renders for every tag-only carrier row regardless of the
        # tile total, so the explanatory footer must accompany it whenever such rows exist,
        # not only when the primary-summed total happens to be exactly zero.
        $script:heatmapSrc | Should -Not -Match 'hasUnattributedSavings\s*=\s*totalSav\s*===\s*0'
    }

    It 'Both SKU modals relabel their total as a combined, possibly-overlapping figure rather than implying it is the SKU''s own savings' {
        $relabelCount = [regex]::Matches($script:heatmapSrc, [regex]::Escape('Combined savings across these holders (all findings, may overlap other views)')).Count
        $relabelCount | Should -Be 2 -Because 'showSkuCatModal and showSkuModal both sum every holder unconditionally, which can double-count a user''s savings against another view'
    }

    It 'showTileModal keeps its own "Total potential savings" label untouched (only the SKU modals get relabeled)' {
        $tileLabelCount = [regex]::Matches($script:heatmapSrc, [regex]::Escape('Total potential savings:')).Count
        $tileLabelCount | Should -Be 1 -Because 'the two SKU modals switch to the combined-figure relabel; only showTileModal keeps this exact label'
    }
}

Describe 'M365-Heatmap.ps1 -- tile route gate: countOnly/advisory flags (task A3, items 19a/23)' {

    function script:Get-TilesA3([string]$Html) {
        $m = [regex]::Match($Html, 'const TILES\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        return ($m.Groups[1].Value | ConvertFrom-Json)
    }

    function script:Get-UsersA3([string]$Html) {
        $m = [regex]::Match($Html, 'const USERS\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        return ($m.Groups[1].Value | ConvertFrom-Json)
    }

    # Fix wave 1 helper: mirrors showTileModal's JS route gate against the SAME embedded USERS data and the SAME
    # RouteMap the real JS receives as TAG_ROUTE_MAP. Display rows PR 2: the route is read off u.Primary (the primary
    # the PS side resolved against the account's own category), an info-route primary's money is its tier's residual
    # tile's, a compliance-route primary books on the tile, and no review is carved out. (The node Describe of the
    # display rows PR 2 runs the page's own showTileModal; this mirror stays as the quick behavioural check.)
    function script:Get-ModalTotalA3([array]$Users, [string]$CategoryRegex, [hashtable]$RouteMap) {
        $primary = @($Users | Where-Object { $_.Category -match $CategoryRegex })
        [decimal]$tileAmount = 0
        foreach ($u in $primary) {
            $firstTag = [string]$u.Primary
            $route = if ($firstTag -and $RouteMap.ContainsKey($firstTag)) { $RouteMap[$firstTag] } else { 'savings' }
            if ($route -ne 'info') { $tileAmount += (ConvertTo-StableDecimal $u.Savings) }
        }
        return $tileAmount
    }

    It 'Fix wave 1: the modal total (mirroring showTileModal''s route gate against real generated data) is 0 for Stale Sign-In and unchanged for Dormant -- the modal can no longer contradict the card it opened from' {
        Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force
        $routeMap = (Get-LoaTagDisplay).RouteMap
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Stale Sign-In' -AllTags 'STALE_SIGNIN' -Savings '414' -Tier '2'),
            (New-HeatmapUserRow -Upn 'e@c.com' -Name 'Eve' -Category 'Dormant' -AllTags 'DORMANT' -Savings '500' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'modal-gate-mirror')
        $users = Get-UsersA3 $html

        (Get-ModalTotalA3 -Users $users -CategoryRegex '^Stale Sign-In$' -RouteMap $routeMap) | Should -Be 0 -Because 'STALE_SIGNIN routes info -- the modal must match the card, which shows a bare dash'
        (Get-ModalTotalA3 -Users $users -CategoryRegex '^Dormant$' -RouteMap $routeMap) | Should -Be 500 -Because 'DORMANT routes savings -- unaffected by the gate, matches the card'
    }

    It 'A Stale Sign-In primary row with nonzero total savings (money earned by a co-fired finding) is stripped from the tile -- countOnly true, savings 0' {
        # The Stale Sign-In EUR414 class: a user whose PRIMARY category is Stale Sign-In
        # (STALE_SIGNIN wins on priority) can still carry a nonzero per-user total savings
        # figure attributed from a DIFFERENT co-fired finding. STALE_SIGNIN's own rec is
        # unconditionally Savings=0 -- the money is not this tile's to show.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Stale Sign-In' -AllTags 'STALE_SIGNIN' -Savings '414' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-stale')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Stale Sign-In' }
        $tile | Should -Not -BeNullOrEmpty
        $tile.users | Should -Be 1 -Because 'the user is still counted, only the money is suppressed'
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 0
        $tile.countOnly | Should -Be $true
        # Display rows PR 2: the money is not dropped -- it is the Tier 2 residual tile's, counted there once.
        (ConvertTo-StableDecimal $tile.residual) | Should -Be 414
        $res = @($tiles | Where-Object { $_.kind -eq 'residual' -and $_.tier -eq 2 })
        $res.Count | Should -Be 1
        (ConvertTo-StableDecimal $res[0].savingsExact) | Should -Be 414
    }

    It 'cubic PR #114 P1: a row led by ONBOARDING_WATCH still books the money its real primary finding earned' {
        # 'All Tags'[0] is only a PROXY for the primary tag. 030-NeverSignedIn emits
        # ONBOARDING_WATCH at Priority 9999 from FILE position 030, so it leads 'All Tags'
        # while a later, LOWER-Priority finding (here DUPLICATE at 70) owns the row's real
        # primary category -- proven end-to-end through the live scenario chain. Gating on
        # the leading tag applied ONBOARDING_WATCH's 'info' route and hid EUR 271.80 of real
        # savings. Get-LoaPrimaryTag skips tags that cannot be primary alongside a peer.
        $rows = @(
            (New-HeatmapUserRow -Upn 'new@c.com' -Name 'New Hire' -Category 'Duplicate Coverage' -AllTags 'ONBOARDING_WATCH;DUPLICATE' -Savings '271.80' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-onboarding-peer')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Duplicate Coverage' }
        $tile | Should -Not -BeNullOrEmpty
        $tile.users | Should -Be 1
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 272 -Because 'DUPLICATE is the row''s primary finding and genuinely earned this money (tile savings round to whole euros)'
        $tile.countOnly | Should -Be $false -Because 'nothing was route-suppressed on this row'
    }

    It 'cubic PR #114 P1: a LONE ONBOARDING_WATCH row still classifies under its own info route' {
        # The fallback half of the same fix -- when every tag is never-primary-with-peers the
        # row genuinely IS that finding, so it must keep the info route (money suppressed),
        # not fall through to the 'savings' default and show a figure it did not earn.
        $rows = @(
            (New-HeatmapUserRow -Upn 'lone@c.com' -Name 'Lone Watch' -Category 'Onboarding Watch' -AllTags 'ONBOARDING_WATCH' -Savings '400' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-onboarding-lone')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Onboarding Watch' }
        $tile | Should -Not -BeNullOrEmpty
        $tile.users | Should -Be 1
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 0
        $tile.countOnly | Should -Be $true
    }

    It 'A Security Gap primary row books its co-fired money on its own compliance tile at its tier (display rows PR 2), captioned, not count-only' {
        # Since the display rows PR 2 a compliance-route primary books its row's money on its category row, exactly as
        # the executive summary's Other section books it (owner decision 2026-11-09); the page captions it "Savings from
        # other findings on these accounts" so the card never implies the compliance finding generated the saving.
        $rows = @(
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Security Gap' -AllTags 'SECURITY_GAP' -Savings '200' -Tier '3')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-secgap')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Security Gap' }
        $tile | Should -Not -BeNullOrEmpty
        $tile.users | Should -Be 1
        [int]$tile.tier | Should -Be 3
        (ConvertTo-StableDecimal $tile.complianceSavings) | Should -Be 200
        (ConvertTo-StableDecimal $tile.savingsExact) | Should -Be 0
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 200 -Because 'the display figure is the visible category money'
        $tile.countOnly | Should -Be $false
        @($tiles | Where-Object { $_.kind -eq 'residual' }).Count | Should -Be 0 -Because 'compliance money is category money, not residual money'
    }

    It 'A Compliance Gap primary row books its co-fired money on the Licensing Compliance tile as compliance-route money (display rows PR 2)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'c@c.com' -Name 'Cara' -Category 'Compliance Gap' -AllTags 'COMPLIANCE_GAP' -Savings '300' -Tier '3')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-compgap')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Licensing Compliance' }
        $tile | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $tile.complianceSavings) | Should -Be 300
        (ConvertTo-StableDecimal $tile.savingsExact) | Should -Be 0
        $tile.countOnly | Should -Be $false
    }

    It 'Licensing Compliance tile does not count unlicensed CA primaries (the reference tenant 149 split)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'lic@c.com' -Name 'Lic' -Category 'Compliance Gap' -AllTags 'CA_COMPLIANCE' -Savings '0' -Tier '3' -Licenses 'SPE_E3')
            (New-HeatmapUserRow -Upn 'u@c.com' -Name 'Unlic' -Category 'Unlicensed CA Scope' -AllTags 'CA_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'ca-split-tile')
        $tiles = Get-TilesA3 $html
        $users = Get-UsersA3 $html
        $licTile = $tiles | Where-Object { $_.label -eq 'Licensing Compliance' }
        $unlicTile = $tiles | Where-Object { $_.label -eq 'Unlicensed CA Scope' }
        $licTile.users | Should -Be 1
        $unlicTile.users | Should -Be 1
        $licTile.licFilter | Should -Be 'licensed'
        @($users | Where-Object { $_.UPN -eq 'u@c.com' }).Unlicensed | Should -Be $true
        @($users | Where-Object { $_.UPN -eq 'lic@c.com' }).Unlicensed | Should -Be $false
    }

    It 'Unlicensed MDO Compliance Gap still lands on Licensing Compliance' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'mdo@c.com' -Name 'Mdo' -Category 'Compliance Gap' -AllTags 'MDO_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'ca-split-mdo')
        $tiles = Get-TilesA3 $html
        $licTile = $tiles | Where-Object { $_.label -eq 'Licensing Compliance' }
        $unlicTile = $tiles | Where-Object { $_.label -eq 'Unlicensed CA Scope' }
        $licTile.users | Should -Be 1
        $unlicTile.users | Should -Be 0
    }

    It 'Unlicensed CA as a secondary tag does not pad the Licensing Compliance tile' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'd@c.com' -Name 'Dorm' -Category 'Dormant' -AllTags 'DORMANT;CA_COMPLIANCE' -Savings '400' -Tier '1' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 'c@c.com' -Name 'Comb' -Category 'Dormant' -AllTags 'DORMANT;CA_MDO_COMBINED' -Savings '400' -Tier '1' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 'r@c.com' -Name 'Risk' -Category 'Dormant' -AllTags 'DORMANT;RISK_CA_COMPLIANCE' -Savings '400' -Tier '1' -Licenses '[UNLICENSED]')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'ca-split-secondary')
        $tiles = Get-TilesA3 $html
        $licTile = $tiles | Where-Object { $_.label -eq 'Licensing Compliance' }
        $dormTile = $tiles | Where-Object { $_.label -eq 'Dormant Accounts' }
        $licTile.users | Should -Be 0
        $dormTile.users | Should -Be 3
    }

    It 'Unlicensed PIM secondary on an Unlicensed CA Scope primary still lands on Licensing Compliance' {
        # LicenseFilter='licensed' used to skip every TagKey, so PIM_COMPLIANCE on an
        # unlicensed CA-primary row vanished from the tile while SummaryEngine still
        # counted the user in PIM (no P2).
        $rows = @(
            (New-HeatmapUserRow -Upn 'p@c.com' -Name 'PimCa' -Category 'Unlicensed CA Scope' -AllTags 'PIM_COMPLIANCE;CA_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'ca-split-pim-secondary')
        $tiles = Get-TilesA3 $html
        $licTile = $tiles | Where-Object { $_.label -eq 'Licensing Compliance' }
        $unlicTile = $tiles | Where-Object { $_.label -eq 'Unlicensed CA Scope' }
        $unlicTile.users | Should -Be 1
        $licTile.users | Should -Be 1 -Because 'PIM_COMPLIANCE is not a CA-family filter tag'
        $filterTags = @($licTile.licFilterTags)
        $filterTags.Count | Should -Be 3
        $filterTags | Should -Contain 'CA_COMPLIANCE'
        $filterTags | Should -Contain 'CA_MDO_COMBINED'
        $filterTags | Should -Contain 'RISK_CA_COMPLIANCE'
        $filterTags | Should -Not -Contain 'PIM_COMPLIANCE'
        $filterTags | Should -Not -Contain 'MDO_COMPLIANCE'
    }

    It 'Unlicensed MDO secondary still lands on Licensing Compliance' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'm@c.com' -Name 'MdoDorm' -Category 'Dormant' -AllTags 'DORMANT;MDO_COMPLIANCE' -Savings '400' -Tier '1' -Licenses '[UNLICENSED]')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'ca-split-mdo-secondary')
        $tiles = Get-TilesA3 $html
        $licTile = $tiles | Where-Object { $_.label -eq 'Licensing Compliance' }
        $dormTile = $tiles | Where-Object { $_.label -eq 'Dormant Accounts' }
        $licTile.users | Should -Be 1 -Because 'unlicensed MDO still belongs on Licensing Compliance -- mail still flows'
        $dormTile.users | Should -Be 1
    }

    It 'Unlicensed CA Scope does not chip Licensing Compliance Gap (CA rec stays in RawTags)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'u@c.com' -Name 'Unlic' -Category 'Unlicensed CA Scope' -AllTags 'CA_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 'm@c.com' -Name 'Combo' -Category 'Unlicensed CA Scope' -AllTags 'CA_MDO_COMBINED' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 'r@c.com' -Name 'Risk' -Category 'Unlicensed CA Scope' -AllTags 'RISK_CA_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 'p@c.com' -Name 'Pim' -Category 'Unlicensed CA Scope' -AllTags 'CA_COMPLIANCE;PIM_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 's@c.com' -Name 'Shared' -Category 'Shared Mailbox Compliance' -AllTags 'CA_COMPLIANCE' -Savings '0' -Tier '3' -Licenses '[UNLICENSED]')
            (New-HeatmapUserRow -Upn 'd@c.com' -Name 'Dorm' -Category 'Dormant' -AllTags 'DORMANT;CA_COMPLIANCE' -Savings '400' -Tier '1' -Licenses 'SPE_E3')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'ca-scope-chip')
        $users = Get-UsersA3 $html
        foreach ($upn in @('u@c.com','m@c.com','r@c.com','p@c.com','s@c.com')) {
            $u = @($users | Where-Object { $_.UPN -eq $upn })[0]
            @($u.Tags) | Should -Not -Contain 'Licensing Compliance Gap' -Because "$upn primary already names the scope finding; a P1-buy chip restates it wrongly"
        }
        @((@($users | Where-Object { $_.UPN -eq 'u@c.com' })[0].RawTags)) | Should -Contain 'CA_COMPLIANCE'
        @((@($users | Where-Object { $_.UPN -eq 'm@c.com' })[0].RawTags)) | Should -Contain 'CA_MDO_COMBINED'
        @((@($users | Where-Object { $_.UPN -eq 'r@c.com' })[0].RawTags)) | Should -Contain 'RISK_CA_COMPLIANCE'
        @((@($users | Where-Object { $_.UPN -eq 'p@c.com' })[0].RawTags)) | Should -Contain 'PIM_COMPLIANCE'
        @((@($users | Where-Object { $_.UPN -eq 's@c.com' })[0].RawTags)) | Should -Contain 'CA_COMPLIANCE'
        @((@($users | Where-Object { $_.UPN -eq 'd@c.com' })[0].Tags)) | Should -Contain 'Licensing Compliance Gap' -Because 'licensed CA as a secondary on another primary still chips'
    }

    It 'formatRec labels gap-map recs with the primary scope category' {
        $src = Get-Content -LiteralPath $script:scriptPath -Raw
        $src | Should -Match 'formatRec\(formatAssessmentAmounts\(u\.Rec \|\| ''''\), u\.RawTags, u\.Category\)'
        $start = $src.IndexOf('function formatRec(')
        $start | Should -BeGreaterThan -1
        $i = $src.IndexOf('{', $start)
        $depth = 0; $inS = $null; $end = -1
        for ($j = $i; $j -lt $src.Length; $j++) {
            $c = $src[$j]
            if ($inS) { if ($c -eq '\' ) { $j++ } elseif ($c -eq $inS) { $inS = $null }; continue }
            if ($c -eq "'" -or $c -eq '"' -or $c -eq '`') { $inS = $c; continue }
            if ($c -eq '{') { $depth++ }
            elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { $end = $j; break } }
        }
        $fn = $src.Substring($start, $end - $start + 1)
        $fn | Should -Match ([regex]::Escape('const label = (scopeCats[category] && mapped === gapLabel) ? category : mapped;'))
        $fn | Should -Match "'Unlicensed CA Scope':1, 'Shared Mailbox Compliance':1"
    }

    It 'showTileModal applies licFilter to CA-family tag matches only, not primary category' {
        $src = Get-Content -LiteralPath $script:scriptPath -Raw
        $xls = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-SummaryXLS.ps1" -Raw
        # Display rows PR 2: the category leg decides primaries (tier-checked) before the tag leg runs, so the license
        # filter still touches CA-family tag matches only.
        $src | Should -Match '(?s)if \(catMatch\(u\)\) return tierOk\(u\);'
        $src | Should -Match 'licFilterTags'
        $src | Should -Match 'tagLicOk\(u, tag\)'
        $src | Should -Not -Match '(?s)const matched = USERS\.filter\(u => \{\s*if \(!licOk\(u\)\) return false;\s*if \(isPrimaryMatch'
        $src | Should -Not -Match '(?s)if \(isPrimaryMatch\(u\)\) return true;\s*if \(!licOk\(u\)\) return false;\s*if \(!tileTags\)'
        $src | Should -Not -Match '(?s)if \(!tileTags\) return false;\s*if \(!licOk\(u\)\) return false;'
        $src | Should -Match "LicenseFilterTags=@\('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE'\)"
        $xls | Should -Match "@\('CA_COMPLIANCE', 'CA_MDO_COMBINED', 'RISK_CA_COMPLIANCE'\)"
    }

    It 'A Copilot At Risk primary row has no monetary exception: count-only tile, its money on the Tier 2 residual tile (display rows PR 2; the PR #31/#113 advisory carve-out is retired)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'd@c.com' -Name 'Dana' -Category 'Copilot At Risk' -AllTags 'COPILOT_WATCHLIST' -Savings '150' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-copilotwatch')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Copilot At Risk' }
        $tile | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 0
        $tile.countOnly | Should -Be $true
        $tile.PSObject.Properties['advisory'] | Should -BeNullOrEmpty -Because 'no advisory money bucket exists'
        $tile.desc | Should -Be 'Copilot adoption to review' -Because 'the review wording survives'
        (ConvertTo-StableDecimal (@($tiles | Where-Object { $_.kind -eq 'residual' -and $_.tier -eq 2 })[0].savingsExact)) | Should -Be 150
    }

    It 'A Dormant primary row is unaffected -- a savings-route tag keeps its full money, neither flag set' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'e@c.com' -Name 'Eve' -Category 'Dormant' -AllTags 'DORMANT' -Savings '500' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-dormant')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Dormant Accounts' }
        $tile | Should -Not -BeNullOrEmpty
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 500
        (ConvertTo-StableDecimal $tile.savingsExact) | Should -Be 500
        $tile.PSObject.Properties['advisory'] | Should -BeNullOrEmpty
        $tile.countOnly | Should -Be $false
    }

    It 'The pool tile is a tenant tile: kind tenant, countOnly=false, no advisory flag (display rows PR 2)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-pool')
        $tiles = Get-TilesA3 $html
        $poolTile = $tiles | Where-Object { $_.label -eq 'Unassigned Licenses' }
        $poolTile | Should -Not -BeNullOrEmpty
        $poolTile.kind | Should -Be 'tenant' -Because 'the Word report keeps a tenant amount out of its tier tables by this kind, not by its label'
        $poolTile.PSObject.Properties['advisory'] | Should -BeNullOrEmpty
        $poolTile.countOnly | Should -Be $false
    }

    It 'A tag-driven tile (no primary rows by construction) carries countOnly=false, not true' {
        # CatKey='' tag-tiles never have primaryMatched rows, so countOnly must evaluate
        # false by construction (resolution #5) rather than true from an empty-primary edge case.
        $rows = @(
            (New-HeatmapUserRow -Upn 'bd1@c.com' -Name 'One' -Category 'Security Gap' -AllTags 'SECURITY_GAP; BIZ_DOWNGRADE' -Savings '70' -Tier '3')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-tagtile')
        $tiles = Get-TilesA3 $html
        $bdTile = $tiles | Where-Object { $_.label -eq 'Business Downgrade' }
        $bdTile | Should -Not -BeNullOrEmpty
        $bdTile.countOnly | Should -Be $false
        $bdTile.kind | Should -Be 'category'
        $bdTile.home | Should -Be $true -Because 'a tile of carriers only is its own home split, at its definition''s tier'
        (ConvertTo-StableDecimal $bdTile.savingsExact) | Should -Be 0 -Because 'carriers add no money'
    }

    It 'Fix wave 1: a genuinely-zero savings-route tile (Frontline Downgrade netting to 0 this run) stays countOnly=false, not mislabeled as a route-suppressed tile' {
        # The old formula (primaryMatched.Count -gt 0 -and tileAmount -eq 0 -and advAmount
        # -eq 0) could not distinguish "the route gate withheld money" from "there was
        # never any money" -- on real data this misfired on Frontline Downgrade, a genuine
        # savings-route category (FRONTLINE_DOWNGRADE routes 'savings' in RouteMap) that
        # simply netted to 0 on a given run, mislabeling it with the false
        # "Hygiene/compliance review" tooltip. countOnly must now come from what the route
        # gate actually suppressed (suppressedAmount), not from tileAmount/advAmount alone.
        $rows = @(
            (New-HeatmapUserRow -Upn 'f1@c.com' -Name 'Finn' -Category 'Frontline Downgrade' -AllTags 'FRONTLINE_DOWNGRADE' -Savings '0' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'route-frontline-zero')
        $tiles = Get-TilesA3 $html
        $tile = $tiles | Where-Object { $_.label -eq 'Frontline Downgrade' }
        $tile | Should -Not -BeNullOrEmpty
        $tile.users | Should -Be 1
        (ConvertTo-StableDecimal $tile.savings) | Should -Be 0
        $tile.countOnly | Should -Be $false -Because 'FRONTLINE_DOWNGRADE routes savings -- this is a genuinely-zero tile, not a route-gated one'
        (ConvertTo-StableDecimal $tile.residual) | Should -Be 0
    }

    It 'Source: the route gate binds the RouteMap next to the existing DisplayMap binding, ahead of the tile-build loop (not the later $_td binding)' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapSrcA3 | Should -Match '\(Get-LoaTagDisplay\)\.RouteMap'
        $bindIdx = $script:heatmapSrcA3.IndexOf('(Get-LoaTagDisplay).RouteMap')
        $loopIdx = $script:heatmapSrcA3.IndexOf('$tileData = @($tileDefs | ForEach-Object')
        $bindIdx | Should -BeGreaterThan 0
        $loopIdx | Should -BeGreaterThan 0
        $bindIdx | Should -BeLessThan $loopIdx -Because 'the RouteMap must be bound before the tile-build loop that consumes it, near the existing $_tagDisplayMap binding'
    }

    It 'Source: the COPILOT_WATCHLIST carve-out is retired from the route-gate code (display rows PR 2: no monetary exception)' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapSrcA3 | Should -Not -Match 'firstTag -eq .COPILOT_WATCHLIST.'
        $script:heatmapSrcA3 | Should -Not -Match 'advAmount'
        $script:heatmapSrcA3 | Should -Match 'COPILOT_WATCHLIST has no monetary exception'
    }

    It 'Source: the JS tile card branches on countOnly with an explanatory tooltip instead of a bare dash' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapSrcA3 | Should -Match 't\.countOnly' -Because 'the JS tile-card renderer must branch on the countOnly flag'
        # Display rows PR 2: the tooltip names where a review-only account's money is counted.
        $script:heatmapSrcA3 | Should -Match 'Review -- this category books no savings of its own; any savings these accounts carry come from their other findings and are on the &#39;Savings from other findings on review-only accounts&#39; tile of their tier'
        $script:heatmapSrcA3 | Should -Not -Match 'Hygiene/compliance review'
    }

    It 'Source: no "(advisory)" money marker is left on the tile card or anywhere in the page (display rows PR 2 retired the advisory bucket)' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapSrcA3 | Should -Not -Match 't\.advisory'
        $script:heatmapSrcA3 | Should -Not -Match 'not booked into subtotals'
    }

    It 'Source: the opportunity bar chart (dash-breakdown) marks an advisory tile''s bar consistently with its card (FIX 5, whole-branch review)' {
        # TILES.filter(t => t.savings > 0) in renderDashboard's bar chart also matches an
        # advisory-only tile (e.g. Copilot At Risk -- advAmount is rolled into t.savings by
        # the tile-build loop), so without its own marker the bar was indistinguishable from
        # a genuine booked-savings bar. Scoped to the dash-breakdown block specifically (not
        # a whole-file match) so this cannot pass merely because the tile card above it
        # already carries the marker.
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $breakdownStart = $script:heatmapSrcA3.IndexOf("const breakdown = document.getElementById('dash-breakdown')")
        $breakdownEnd   = $script:heatmapSrcA3.IndexOf('breakdown.innerHTML = bars;')
        $breakdownStart | Should -BeGreaterThan 0
        $breakdownEnd   | Should -BeGreaterThan $breakdownStart
        $breakdownBlock = $script:heatmapSrcA3.Substring($breakdownStart, $breakdownEnd - $breakdownStart)
        # Display rows PR 2: no tile carries advisory money any more (Copilot At Risk is count-only and its accounts'
        # money is its tier's residual tile), so every bar is booked money and the marker is gone with the bucket.
        $breakdownBlock | Should -Not -Match 't\.advisory'
        $breakdownBlock | Should -Not -Match '\(advisory\)'
        $breakdownBlock | Should -Match 'TILES\.filter\(t => t\.savings > 0\)' -Because 'non-vacuity: the block is the bar chart'
    }

    It 'Source: no literal em-dash or curly apostrophe was introduced -- JS keeps the escape-text convention' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapSrcA3 | Should -Match '&#39;' -Because 'the countOnly tooltip apostrophe must be the HTML entity, not a curly glyph'
        # FIX 4 (whole-branch review): the title claimed both em-dash AND curly-apostrophe
        # coverage, but only the apostrophe half was ever asserted here. The em-dash half is
        # genuinely covered by the separate whole-file U+2014 ban Describe block below (task
        # A4) -- this line closes the other half so the title matches what actually runs.
        # Probe character built at runtime, never pasted as a literal glyph into this file.
        $curlyApostrophe = [string][char]0x2019
        $script:heatmapSrcA3 | Should -Not -Match ([regex]::Escape($curlyApostrophe)) -Because 'a literal curly apostrophe (U+2019) must never appear in this file'
    }

    It 'The KPI counting only actionable findings is labelled as such, so it cannot be read against the user tab''s wider count' {
        # Two visible counters both said "assessments" while measuring different populations:
        # this KPI excludes Copilot Active rows carrying no savings and no compliance cost,
        # the "All Users with Assessments" tab does not, so a real run showed 494 vs 529 and
        # read as a contradiction. Both figures were correct; only the label was wrong.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-actionable-label')
        $html | Should -Match '<div class="label">With Actionable Findings</div>'
        $html | Should -Not -Match '<div class="label">With Assessments</div>' -Because 'the ambiguous label must not come back'
        # REBASELINED 2026-07-28 (Copilot-Active presentation move): pure Copilot-Active rows
        # now leave the by-user view entirely, so the tab count EQUALS the KPI and the
        # deliberately-wider heading is retired. The label assertion above is unchanged.
        $html | Should -Match 'Users with Actionable Findings'
        $html | Should -Not -Match 'All Users with Assessments'
    }

    It 'The Assessment Guide explains the confidence chips, using the same CSS classes the user table renders' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'guide-confidence')
        $html | Should -Match 'Primary finding confidence</h3>'
        # Real chip classes, not hand-styled swatches -- a legend that restyled its own chips
        # could drift from the thing it claims to explain.
        foreach ($cls in @('conf-chip conf-high', 'conf-chip conf-medium', 'conf-chip conf-review')) {
            $html | Should -Match ([regex]::Escape($cls))
        }
        # Review is the hedged tier: the guide must say figures are conditional, matching the
        # chip's own hover text and the scenarios that demote to Review on an unverified premise.
        $html | Should -Match 'conditional'
        $html | Should -Match 'verify before acting'
        # Advisory tone: the guide must not tell the reader what to do (repo-wide rule).
        $html | Should -Not -Match 'Primary finding confidence[\s\S]{0,1200}should be removed'
    }

    It 'The Potential Annual Savings KPI shows ONLY the percentage sub-line; the breakdown lives in its tooltip, not duplicated on the tile' {
        # 2026-07-26 (Bruno): the breakdown rendered as a SECOND visible sub-line saying the
        # same thing as the tooltip the tile already carries, so the tile read as a wall of
        # text. The sub-line went; the tooltip stayed. Both halves are pinned here -- the
        # negative assertions stop the duplication creeping back, and the tooltip assertions
        # stop the breakdown being lost altogether (it is the only place the two parts are
        # shown, and the reconciliation test below depends on it).
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-subline')
        $html | Should -Match '% of annual spend' -Because 'the percentage sub-line is the one line this tile keeps'
        $html | Should -Not -Match 'per-user savings \+ &euro;' -Because 'the breakdown must not render as a visible sub-line again'
        $html | Should -Not -Match 'tiles overlap by design; this headline never double-counts' -Because 'the overlap caveat is the tooltip''s job'
        # The tooltip still carries both the breakdown and the overlap caveat.
        $html | Should -Match 'Per-user savings: &euro;[\d,]+ \+ Unassigned licenses: &euro;[\d,]+'
        $html | Should -Match 'Individual tiles may overlap'
    }

    It 'The KPI tooltip''s two printed parts sum EXACTLY to the printed headline (independent N0-rounding of each part previously drifted by 1)' {
        # Chosen to reproduce the real-run class of bug: per-user savings 0.6 + unassigned
        # pool 0.6 = 1.2, which rounds to a headline of 1 -- but rounding EACH part on its
        # own (round(0.6)=1, round(0.6)=1) printed "= 1 + 1" against a headline of 1, an
        # off-by-one the reader could see with their own eyes. Deriving the per-user part
        # from the rounded whole minus the rounded pool must make the parts sum exactly.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '0.6')
        $summaryRows = @(
            [PSCustomObject]@{ Tier = 'Pool'; Category = 'Microsoft 365 E3'; Users = '1'; 'Annual Amount (EUR)' = '0.6' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-subline-arithmetic') -SummaryRows $summaryRows

        $headlineMatch = [regex]::Match($html, 'Potential Annual Savings</div>\s*<div class="value">&euro;([\d,]+)/yr</div>')
        $headlineMatch.Success | Should -BeTrue -Because 'the headline value must be present right after its label'
        $headline = [int]($headlineMatch.Groups[1].Value -replace ',','')

        # Retargeted 2026-07-26 from the removed visible sub-line to the tile's tooltip,
        # which is now the only surface printing the two parts. The invariant is unchanged
        # and still worth pinning: it caught a real run printing "= 1 + 1" under a headline
        # of 1.
        $sublineMatch = [regex]::Match($html, 'Per-user savings: &euro;([\d,]+) \+ Unassigned licenses: &euro;([\d,]+)')
        $sublineMatch.Success | Should -BeTrue -Because 'the tooltip breakdown must be present'
        $perUser = [int]($sublineMatch.Groups[1].Value -replace ',','')
        $pool    = [int]($sublineMatch.Groups[2].Value -replace ',','')

        ($perUser + $pool) | Should -Be $headline -Because 'the two printed parts must sum exactly to the printed headline, never off by a rounding unit'
        $headline | Should -Be 1
        $pool | Should -Be 1
        $perUser | Should -Be 0
    }

    It 'Fix wave 2 FIX 1: Source -- the JS route lookup builds a case-insensitive (upper-cased) copy of TAG_ROUTE_MAP instead of indexing the raw case-sensitive object directly' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapSrcA3 | Should -Match 'const TAG_ROUTE_MAP_UC\s*=\s*\{\}' -Because 'a derived upper-cased map must exist so lookups no longer depend on the CSV''s tag casing matching the RouteMap keys exactly'
        $script:heatmapSrcA3 | Should -Match 'TAG_ROUTE_MAP_UC\[k\.toUpperCase\(\)\]\s*=\s*TAG_ROUTE_MAP\[k\]'
    }

    It 'Fix wave 2 FIX 1: Source -- firstTag is normalized with .toUpperCase() before the map lookup, on both the embedded-Primary path and the older-embed tag-order path' {
        $script:heatmapSrcA3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        # Rebaselined for cubic PR #114 P1: firstTag is no longer uTags[0] verbatim -- it now
        # skips tags that provably cannot be the row's primary (TAG_NEVER_PRIMARY_WITH_PEERS,
        # mirroring TagDisplay's Get-LoaPrimaryTag on the PS side). The ASSERTED INTENT is
        # unchanged and still fully pinned: every tag is trimmed and upper-cased BEFORE
        # firstTag is chosen from it, so the literal COPILOT_WATCHLIST comparisons below stay
        # case-insensitive without rewording. Both halves are asserted separately so a future
        # edit cannot drop the normalization while keeping the skip (or vice versa).
        $script:heatmapSrcA3 | Should -Match "const norm\s*=\s*uTags\.map\(t\s*=>\s*String\(t\)\.trim\(\)\.toUpperCase\(\)\)\.filter\(t\s*=>\s*t\)" -Because 'every tag must be trimmed and upper-cased (and empty segments dropped) before firstTag is chosen from the normalized list'
        $script:heatmapSrcA3 | Should -Match "firstTag\s*=\s*norm\.find\(" -Because 'firstTag must be derived from the already-normalized list, so it is upper-cased by construction'
        $script:heatmapSrcA3 | Should -Match "\(norm\.length\s*\?\s*norm\[0\]\s*:\s*''\)" -Because 'the fallback (every tag is never-primary, e.g. a lone ONBOARDING_WATCH row) must also come from the normalized list, never the raw uTags'
        # Display rows PR 2: a modern embed's Primary (resolved on the PS side against the account's own category) is
        # upper-cased the same way before the lookup; the COPILOT_WATCHLIST comparisons are gone with its carve-out.
        $script:heatmapSrcA3 | Should -Match "firstTag\s*=\s*u\.Primary\.trim\(\)\.toUpperCase\(\)"
        $script:heatmapSrcA3 | Should -Not -Match "firstTag\s*[!=]==\s*'COPILOT_WATCHLIST'"
    }

    It 'Fix wave 2 FIX 2: a row whose "All Tags" starts with a stray "; " segment before the real first tag produces the identical tile amount as a clean row (mirrors the $rawTagArr filtered-split idiom)' {
        # Pre-fix, ($m.'All Tags' -split ';')[0] on '; STALE_SIGNIN' yields the leading empty
        # segment '' (unfiltered), which fell through to the 'savings' default route and
        # wrongly counted the row's money -- exactly the divergence class FIX 1 closes for
        # casing, applied here to tag-array derivation instead.
        $cleanRows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Stale Sign-In' -AllTags 'STALE_SIGNIN' -Savings '414' -Tier '2')
        )
        $strayRows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Stale Sign-In' -AllTags '; STALE_SIGNIN' -Savings '414' -Tier '2')
        )
        $htmlClean = Invoke-Heatmap -Rows $cleanRows -Folder (Join-Path $TestDrive 'firsttag-clean')
        $htmlStray = Invoke-Heatmap -Rows $strayRows -Folder (Join-Path $TestDrive 'firsttag-stray')

        $tileClean = (Get-TilesA3 $htmlClean) | Where-Object { $_.label -eq 'Stale Sign-In' }
        $tileStray = (Get-TilesA3 $htmlStray) | Where-Object { $_.label -eq 'Stale Sign-In' }
        $tileClean | Should -Not -BeNullOrEmpty
        $tileStray | Should -Not -BeNullOrEmpty

        (ConvertTo-StableDecimal $tileStray.savings) | Should -Be ((ConvertTo-StableDecimal $tileClean.savings)) -Because 'a stray leading empty tag segment must not change the route-gate outcome'
        $tileStray.countOnly | Should -Be $tileClean.countOnly
        $tileStray.users | Should -Be $tileClean.users
        (ConvertTo-StableDecimal $tileStray.savings) | Should -Be 0 -Because 'STALE_SIGNIN routes info -- both rows must suppress the money'
        $tileStray.countOnly | Should -Be $true
    }

    It 'Source: the KPI good tile''s tooltip formats the SHARED reconciled figures, never re-deriving them at the call site' {
        # This started life as a cross-surface test: the tooltip and a visible sub-line each
        # printed the breakdown, and pre-fix the tooltip re-derived it independently
        # ([decimal]($kpiSavingsPot - $unassignedWaste) and $unassignedWaste, round(0.6)=1
        # each => "1 + 1") while the sub-line used the pre-reconciled pair (=> "0 + 1") --
        # same headline, two different-looking breakdowns on one card. The sub-line was
        # removed 2026-07-26, so there is no longer a second surface to compare against and
        # the behavioural half of this test now lives in the reconciliation test above.
        #
        # What remains worth guarding is the MECHANISM: with only one surface left, an
        # independent re-derivation would no longer contradict a sibling on screen, so
        # nothing visible would give it away -- it would silently reintroduce the off-by-one
        # against the headline. Assert the tooltip interpolates the shared variables.
        $src = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $tipLine = @($src -split "`n" | Where-Object { $_ -match 'Per-user savings: &euro;' })
        $tipLine.Count | Should -Be 1 -Because 'exactly one line should build the savings tooltip'
        $tipLine[0] | Should -Match '\$_kpiPerUserR' -Because 'the tooltip must print the shared reconciled per-user figure'
        $tipLine[0] | Should -Match '\$_kpiPoolR'    -Because 'the tooltip must print the shared reconciled pool figure'
        $tipLine[0] | Should -Not -Match 'kpiSavingsPot\s*-\s*\$unassignedWaste' -Because 'the tooltip must not re-derive the per-user figure with its own subtraction'
    }
}

Describe 'M365-Heatmap.ps1 -- Assessment Guide modal chrome (guide-refresh Task 1: advisory tone + real report window)' {
    BeforeAll {
        $script:heatmapSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        function script:Get-ShowTileGuideBody([string]$Source) {
            [regex]::Match($Source, 'function showTileGuide\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        }
    }

    It 'tierAction uses the locked advisory-tone copy for all three tiers' {
        $fnBody = Get-ShowTileGuideBody $script:heatmapSrc
        $fnBody | Should -Match ([regex]::Escape("1:'Review whether the license is still needed -- the full annual cost may be reclaimable'"))
        $fnBody | Should -Match ([regex]::Escape("2:'Consider a downgrade, swap, or consolidation -- partial savings may apply'"))
        $fnBody | Should -Match ([regex]::Escape("3:'Consider how to meet any outstanding licensing requirements without reducing protection'"))
    }

    It 'Removes the old directive-tone tierAction copy' {
        $fnBody = Get-ShowTileGuideBody $script:heatmapSrc
        $fnBody | Should -Not -Match 'Review for license removal or reassignment' -Because 'old Tier 1 directive-tone copy'
        $fnBody | Should -Not -Match 'Downgrade, swap, or consolidate' -Because 'old Tier 2 directive-tone copy'
        $fnBody | Should -Not -Match 'Add entitlement or consider excluding from policies' -Because 'old Tier 3 directive-tone copy'
    }

    It 'The modal never uses "recommendation" terminology in its rendered copy (assessment terminology only)' {
        $fnBody = Get-ShowTileGuideBody $script:heatmapSrc
        # Strip single-line JS comments first -- the internal [Recommendation] class name is
        # deliberately unchanged (CLAUDE.md), and one source comment references it by name;
        # that comment is not customer-facing copy and must not fail this pin.
        $fnBodyNoComments = $fnBody -replace '(?m)//.*$', ''
        $fnBodyNoComments | Should -Not -Match '(?i)\brecommendation'
    }

    It 'The Workload Usage Matrix legend no longer hardcodes "in the last 90 days"' {
        $fnBody = Get-ShowTileGuideBody $script:heatmapSrc
        $fnBody | Should -Not -Match 'in the last 90 days'
        $fnBody | Should -Match 'USAGE_PERIOD_TEXT' -Because 'the legend must reference the real -ReportPeriod window, not a literal token'
    }

    It 'Defines USAGE_PERIOD_TEXT as a JS const derived from -ReportPeriod, alongside COPILOT_PERIOD_LABEL' {
        # Raw PS source (unexecuted), so the literal PS variable-interpolation token must
        # still be present verbatim -- mirrors the $copilotPeriodLabel -> COPILOT_PERIOD_LABEL idiom.
        $script:heatmapSrc | Should -Match ([regex]::Escape('const USAGE_PERIOD_TEXT = ''$usagePeriodText'';'))
    }

    It 'Renders "within the reporting window (90 days)" for the default D90 period' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'guide-window-default') -ReportPeriod 'D90'
        $html | Should -BeLike "*const USAGE_PERIOD_TEXT = 'within the reporting window (90 days)';*"
        $fnBody = Get-ShowTileGuideBody $html
        $fnBody | Should -Match 'USAGE_PERIOD_TEXT'
    }

    It 'Renders "within the reporting window (30 days)" (not 90) when the audit ran with -ReportPeriod D30' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'guide-window-d30') -ReportPeriod 'D30'
        $html | Should -BeLike "*const USAGE_PERIOD_TEXT = 'within the reporting window (30 days)';*"
        $html | Should -Not -BeLike "*const USAGE_PERIOD_TEXT = 'within the reporting window (90 days)';*"
    }

    It 'Falls back to 90 days for an unrecognized -ReportPeriod value (never a garbage window)' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'guide-window-garbage') -ReportPeriod 'lifetime'
        $html | Should -BeLike "*const USAGE_PERIOD_TEXT = 'within the reporting window (90 days)';*"
    }
}

Describe 'M365-Heatmap.ps1 -- Assessment Guide actionMap (guide-refresh Task 2: locked new entries + Viral Cleanup rewrite)' {
    BeforeAll {
        $script:heatmapSrc2 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        function script:Get-ShowTileGuideBody2([string]$Source) {
            [regex]::Match($Source, 'function showTileGuide\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        }
        $script:actionMapBody = Get-ShowTileGuideBody2 $script:heatmapSrc2
    }

    It 'Carries the "Stale Intune Device" entry verbatim (locked copy corrected for 226''s mixed-fleet allUnhealthy branch)' {
        # Review-authorized correction to the plan's locked copy: INTUNE_DEVICE_STALE also
        # fires from 226-IntuneDeviceStale.ps1's mixed-fleet branch (never-synced + stale,
        # none actively syncing), so "Every ... last synced more than 90 days ago" was not
        # true of every firing -- some devices may never have synced at all.
        # "within the past 90 days" (not "in the last 90 days") -- Task 1's chrome pin scans
        # the whole showTileGuide body for that exact literal and must stay green.
        $script:actionMapBody | Should -Match ([regex]::Escape("'Stale Intune Device':'No enrolled Intune device on this account has synced within the past 90 days -- some may never have connected at all. Consider whether the devices are still in service -- retiring stale enrollments can free per-device Intune licenses and keeps the compliance picture accurate. Verify with the device owner before retiring anything.'"))
    }

    It 'Carries the locked "E5 Consolidation" entry verbatim' {
        $script:actionMapBody | Should -Match ([regex]::Escape("'E5 Consolidation':'Either the add-on stack was confirmed not to exceed the E5 price, or pricing for one side of the comparison was unavailable and the delta could not be computed. No savings are booked -- consider whether consolidating to a single E5 SKU is worth it for simpler assignment and reduced duplicate-coverage risk.'"))
    }

    It 'Carries an Unlicensed CA Scope actionMap entry' {
        $entry = [regex]::Match($script:actionMapBody, "'Unlicensed CA Scope':'((?:[^'\\]|\\.)*)'")
        $entry.Success | Should -BeTrue
        $entry.Groups[1].Value | Should -Not -BeNullOrEmpty
    }

    It 'Carries the locked "Intune Compliance Gap" entry verbatim' {
        $script:actionMapBody | Should -Match ([regex]::Escape("'Intune Compliance Gap':'Devices are enrolled in Intune for this user, but no assigned license carries an Intune entitlement. Consider adding an Intune-bearing license, or review whether the enrollment is still needed -- enrolled devices without entitlement are a licensing compliance exposure, not a savings opportunity.'"))
    }

    It 'Carries the locked "Viral Cleanup" advisory-tone rewrite (no more directive "should be removed")' {
        $script:actionMapBody | Should -Match ([regex]::Escape("'Viral Cleanup':'Self-service or exploratory SKU (Teams Exploratory, Power Apps Viral, Flow Viral) assigned alongside a paid suite. These free SKUs can conflict with the paid service plans during provisioning -- consider whether removing the viral assignment is appropriate. There is no cost impact either way.'"))
        $script:actionMapBody | Should -Not -Match 'should be removed'
    }

    It 'Adds a "Shared Mailbox (Retain)" entry for SHARED_MAILBOX_RETAIN' {
        $script:actionMapBody | Should -Match "'Shared Mailbox \(Retain\)':'"
    }

    It 'Softens the "Inactive Audio Conferencing" entry to "typically lower cost" (task A3: 250''s price-guarded informational branch can render a zero/negative delta)' {
        $script:actionMapBody | Should -Match ([regex]::Escape('''Inactive Audio Conferencing'':''No calling or conferencing usage detected. The "No Audio Conferencing" variant is typically lower cost.'''))
        $script:actionMapBody | Should -Not -Match ([regex]::Escape('The "No Audio Conferencing" variant is lower cost.''')) -Because 'the old flat claim is false when 250''s price guard finds a zero/negative delta'
    }

    It 'Every one of the 43 previously-missing coverage-gap labels now has a real actionMap entry' {
        $expectedNewLabels = @(
            'AI Add-On Overlap','App Arbitrage','Bundle Consolidation','Business Downgrade',
            'Business Premium Inversion','Calling Plan Review','Cloud PC Prerequisite',
            'Compliance Coverage Review','Copilot Active','Copilot Prerequisite','Copilot Security',
            'Defender Coverage Review','E1 to Business Basic','E3 to Business Premium','E5 Consolidation',
            'Entra P2 Downgrade','Entra Suite Overlap','EXO Plan 2 Review','External Sharing Review',
            'Frontline Add-On Stacking','Frontline Compliance','Frontline Review','Inactive Hold',
            'Intune Compliance Gap','Intune Review','Legacy Service Account','Never-Synced Intune Device',
            'OneDrive Kiosk Warning','Over-Licensed Archive','PBI PPU Overlap','Power BI Pro Overlap',
            'Power BI Pro Review','Purview Add-On Review','Redundant Archive','Room/Equipment Review',
            'Security Gap','Seeded Visio Overlap','Stale Activation','Stale Intune Device','Storage Warning',
            'Teams Phone Review','Teams Phone Right-Sizing','Visio Overlap'
        )
        $missing = @($expectedNewLabels | Where-Object { $script:actionMapBody -notmatch [regex]::Escape("'$_':'") })
        $missing | Should -BeNullOrEmpty -Because "these labels must have a real actionMap entry: $($missing -join ', ')"
    }

    It 'No actionMap value contains a literal em-dash or en-dash glyph (regression pin, guide-refresh Task 2)' {
        $offenders = @('Defender Overlap','Intune Suite Overlap','Power BI Review','Usage Observation','Teams Standalone Shelfware','Duplicate Person Review') |
            Where-Object { $script:actionMapBody -match ("(?s)'" + [regex]::Escape($_) + "':'((?:[^'\\]|\\.)*)'") -and $Matches[1] -match "[$([char]0x2014)$([char]0x2013)]" }
        $offenders | Should -BeNullOrEmpty -Because "these entries previously carried a literal em/en-dash glyph instead of ASCII '--': $($offenders -join ', ')"
    }
}

Describe 'M365-Heatmap.ps1 -- $_autoTileDesc / tileDefs subtitles (guide-refresh Task 3: stale fixes + coverage completion)' {
    BeforeAll {
        $script:heatmapSrc3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $script:heatmapLines3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1"
        # Scope $_autoTileDesc assertions to the map's own block -- the file also has an
        # unrelated $categorySkuPattern map using the same 'Label' = 'value'
        # shape (e.g. 'Cloud PC Review' = '(?i)Windows 365|Cloud PC'), which a whole-file
        # regex with \s* (matches across newlines) can false-positive-match against.
        $startIdx = ($script:heatmapLines3 | Select-String -Pattern '^\$_autoTileDesc = @\{').LineNumber[0]
        $endIdx = -1
        for ($i = $startIdx; $i -lt $script:heatmapLines3.Count; $i++) {
            if ($script:heatmapLines3[$i].Trim() -eq '}') { $endIdx = $i; break }
        }
        $script:autoTileDescBody = ($script:heatmapLines3[($startIdx - 1)..$endIdx]) -join "`n"
    }

    It "The 'Copilot Watchlist' and 'Copilot At Risk' subtitles say adoption to review -- never zero usage, never decline (owner decision 2026-10-24, ledger I3-5)" {
        # The watchlist population holds holders whose usage report never downloaded and holders the confirmed audit log shows using Copilot, so it establishes no zero usage.
        $script:autoTileDescBody | Should -Not -Match "'Copilot Watchlist'\s*=\s*'Copilot usage declining'"
        $script:autoTileDescBody | Should -Match "'Copilot Watchlist'\s*=\s*'Copilot adoption to review'"
        $script:autoTileDescBody | Should -Match "'Copilot At Risk'\s*=\s*'Copilot adoption to review'"
        $script:autoTileDescBody | Should -Not -Match "(?i)'Copilot (Watchlist|At Risk)'\s*=\s*'[^']*zero"
    }

    It "The predefined 'Copilot At Risk' tile's Desc says adoption to review, never zero usage (owner decision 2026-10-24)" {
        $script:heatmapSrc3 | Should -Match "Label='Copilot At Risk';\s+Desc='Copilot adoption to review';"
        $script:heatmapSrc3 | Should -Not -Match "Label='Copilot At Risk';\s+Desc='Zero"
    }

    It "The 'Copilot At Risk' guide entry names the three cases -- no activity recorded in the usage report, usage that could not be measured from it, confirmed audit-log activity -- and claims no zero use (owner decision 2026-10-24)" {
        $entry = [regex]::Match($script:heatmapSrc3, "'Copilot At Risk':'((?:[^'\\]|\\.)*)'")
        $entry.Success | Should -BeTrue -Because 'the guide (actionMap) must carry exactly this entry'
        $text = $entry.Groups[1].Value
        $text | Should -Match '^Copilot adoption to review\. For a user who is active in M365 workloads, either '
        $text | Should -Match 'no Copilot activity was recorded in the usage report,' -Because 'case 1: the report was read and holds no activity'
        $text | Should -Match 'Copilot usage could not be measured from the usage report,' -Because 'case 2: the report was not available'
        $text | Should -Match 'or the confirmed audit log shows Copilot activity the card describes\.' -Because 'case 3: the confirmed log shows activity, which the card describes'
        $text | Should -Match 'Enablement or training may drive adoption\.$'
        $text | Should -Not -Match '(?i)\bzero\b'
        @([regex]::Matches($script:heatmapSrc3, "'Copilot At Risk':'")).Count | Should -Be 1 -Because 'one guide entry for the category'
    }

    It "Cloud PC tileDefs Desc strings drop the false 'in 90 days' window claim (TotalUsageInHour has no date-range parameter)" {
        $script:heatmapSrc3 | Should -Not -Match ([regex]::Escape("Desc='0 hours connected in 90 days'"))
        $script:heatmapSrc3 | Should -Not -Match ([regex]::Escape("Desc='< 10 hrs connected in 90 days'"))
        $script:heatmapSrc3 | Should -Match ([regex]::Escape("Desc='No connection hours recorded'"))
        # Shortened for tile alignment (it was the longest of the 36 descriptions at 39
        # chars and wrapped to two lines beside its neighbours). The BAN is what matters
        # and is unchanged: no Cloud PC subtitle may claim a time window, because
        # TotalUsageInHour takes no date-range parameter. Assert the property, not just
        # the two historical spellings above.
        $cpcDescs = [regex]::Matches($script:heatmapSrc3, "Desc='([^']*(?:connect|Cloud PC)[^']*)'") | ForEach-Object { $_.Groups[1].Value }
        $cpcDescs.Count | Should -BeGreaterThan 0 -Because 'the Cloud PC subtitles must be found, or this guard checks nothing'
        foreach ($cd in $cpcDescs) {
            $cd | Should -Not -Match '\d+\s*(day|d)\b' -Because "no Cloud PC subtitle may claim a day window -- got: $cd"
            $cd | Should -Not -Match '(?i)\b(last|past)\b' -Because "no Cloud PC subtitle may imply a period -- got: $cd"
        }
        $script:heatmapSrc3 | Should -Match ([regex]::Escape("Desc='Under 10 connected hours recorded'"))
    }

    It "Adds the locked 'Cloud PC Prerequisite' subtitle verbatim" {
        $script:autoTileDescBody | Should -Match "'Cloud PC Prerequisite'\s*=\s*'Cloud PC missing base license'"
    }

    It "Adds the locked 'Purview Add-On Review' subtitle verbatim" {
        $script:autoTileDescBody | Should -Match "'Purview Add-On Review'\s*=\s*'Purview add-on, features unused'"
    }

    It "Adds the locked 'Stale Intune Device' subtitle verbatim" {
        $script:autoTileDescBody | Should -Match "'Stale Intune Device'\s*=\s*'All enrolled devices stopped syncing'"
    }

    It 'Adds all 16 previously-missing $_autoTileDesc subtitle labels' {
        $expectedNewLabels = @(
            'Cloud PC Prerequisite','Cloud PC Review','Copilot Security','E5 Consolidation',
            'Frontline Compliance','Inactive Audio Conferencing','Intune Compliance Gap',
            'Never-Synced Intune Device','OneDrive Kiosk Warning','Power BI Pro Overlap',
            'Purview Add-On Review','Room/Equipment Review','Stale Activation',
            'Stale Intune Device','Storage Warning','Visio Overlap'
        )
        $missing = @($expectedNewLabels | Where-Object { $script:autoTileDescBody -notmatch ("'" + [regex]::Escape($_) + "'\s*=\s*'") })
        $missing | Should -BeNullOrEmpty -Because "these labels must have a real `$_autoTileDesc entry: $($missing -join ', ')"
    }

    It 'tests/GuideCoverage.Tests.ps1 is fully green after this task (both $_autoTileDesc assertions pass)' {
        $result = Invoke-Pester -Path "$PSScriptRoot\GuideCoverage.Tests.ps1" -PassThru -Output None
        $result.FailedCount | Should -Be 0 -Because "GuideCoverage.Tests.ps1 must be fully green -- this is the last coverage task"
    }
}

Describe 'M365-Heatmap.ps1 -- Welcome overlay (guide-refresh Task 4: live pricing, softened overclaim, KPI tooltip button name)' {
    BeforeAll {
        function script:Get-PricingCsvRow([string]$Sku) {
            Import-Csv "$PSScriptRoot\..\data\M365SkuPricing.csv" | Where-Object { $_.SkuPartNumber -eq $Sku } | Select-Object -First 1
        }
    }

    It 'Computes the worked-example Exchange Online Plan 1 annual figure live from M365SkuPricing.csv' {
        $exoRow = Get-PricingCsvRow 'EXCHANGESTANDARD'
        (ConvertTo-StableDecimal $exoRow.MonthlyPriceEUR) | Should -BeGreaterThan 0 -Because 'this test is meaningless if the reference SKU has no price'
        $expectedAnnual = [int][math]::Round((ConvertTo-StableDecimal $exoRow.MonthlyPriceEUR) * 12, 0)
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'welcome-price-exo')
        $html | Should -Match ([regex]::Escape("Exchange Online Plan 1 (&euro;$expectedAnnual/yr)"))
        $html | Should -Match ([regex]::Escape("&rarr; &minus;&euro;$expectedAnnual/yr saved"))
    }

    It 'Computes the worked-example Entra ID P1 / MDO P1 figures live, not the stale hardcoded 5.40/1.80/86' {
        $entraRow = Get-PricingCsvRow 'AAD_PREMIUM'
        $mdoRow   = Get-PricingCsvRow 'ATP_ENTERPRISE'
        (ConvertTo-StableDecimal $entraRow.MonthlyPriceEUR) | Should -BeGreaterThan 0
        (ConvertTo-StableDecimal $mdoRow.MonthlyPriceEUR) | Should -BeGreaterThan 0
        $ic = [System.Globalization.CultureInfo]::InvariantCulture
        $expectedEntraMonthly = ((ConvertTo-StableDecimal $entraRow.MonthlyPriceEUR)).ToString('0.00', $ic)
        $expectedMdoMonthly   = ((ConvertTo-StableDecimal $mdoRow.MonthlyPriceEUR)).ToString('0.00', $ic)
        $expectedAddAnnual    = [int][math]::Round(((ConvertTo-StableDecimal $entraRow.MonthlyPriceEUR) + (ConvertTo-StableDecimal $mdoRow.MonthlyPriceEUR)) * 12, 0)
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'welcome-price-addon')
        $html | Should -Match ([regex]::Escape("Add Entra ID P1 (&euro;$expectedEntraMonthly/mo) for CA"))
        $html | Should -Match ([regex]::Escape("Add MDO P1 (&euro;$expectedMdoMonthly/mo) for Defender"))
        $html | Should -Match ([regex]::Escape("&rarr; +&euro;$expectedAddAnnual/yr additional cost"))
        $html | Should -Not -Match ([regex]::Escape('&euro;5.40/mo')) -Because 'the historically stale hardcoded Entra ID P1 figure must not survive'
        $html | Should -Not -Match ([regex]::Escape('&euro;1.80/mo')) -Because 'the historically stale hardcoded MDO P1 figure must not survive'
    }

    It 'Softens the "every user" overclaim and names the informational third path' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'welcome-overclaim')
        $html | Should -Not -Match 'Every user flagged in the analysis'
        $html | Should -Match 'purely informational' -Because 'a third RouteMap result type (informational, savings-0) must be acknowledged'
    }

    It 'References the actual How It Works button, not the old "Decision Framework guide" name' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Compliance Gap' -AllTags 'COMPLIANCE_GAP' -CompCost '120')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'welcome-guide-name')
        $html | Should -Not -Match 'Decision Framework guide'
        $html | Should -Match 'the How It Works guide' -Because 'must name the real button label shown in the header'
    }
}

Describe 'M365-Heatmap.ps1 -- Welcome overlay (Task B1: numbered manual-steps restructure)' {
    BeforeAll {
        $script:heatmapSrcB1 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $rowsB1 = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $script:htmlB1 = Invoke-Heatmap -Rows $rowsB1 -Folder (Join-Path $TestDrive 'welcome-b1-steps')
    }

    It 'Contains the three numbered step headings' {
        $script:heatmapSrcB1 | Should -Match ([regex]::Escape('Every finding is an option, not a decision.'))
        $script:heatmapSrcB1 | Should -Match ([regex]::Escape('The two headline figures are not additive.'))
        $script:heatmapSrcB1 | Should -Match ([regex]::Escape('Most organizations land in between.'))
    }

    It 'Does NOT contain the closing-homily sentence' {
        $script:heatmapSrcB1 | Should -Not -Match ([regex]::Escape('Every finding in this report carries this duality'))
    }

    It 'Renders all three step markers (ws-n) in the generated HTML' {
        $script:htmlB1 | Should -Match ([regex]::Escape('<span class="ws-n">1</span>'))
        $script:htmlB1 | Should -Match ([regex]::Escape('<span class="ws-n">2</span>'))
        $script:htmlB1 | Should -Match ([regex]::Escape('<span class="ws-n">3</span>'))
    }

    It 'Retitles the worked-example heading using the mdash entity, not a literal glyph' {
        $script:htmlB1 | Should -Match ([regex]::Escape('<h4>Worked example &mdash; one user, two outcomes</h4>'))
    }

    It 'Keeps the path cards and worked-example structure intact (not deleted by the rewrite)' {
        $script:htmlB1 | Should -Match ([regex]::Escape('PATH A &mdash; Optimize &amp; Save'))
        $script:htmlB1 | Should -Match ([regex]::Escape('PATH B &mdash; Remediate &amp; Comply'))
        $script:htmlB1 | Should -Match ([regex]::Escape('Option A &mdash; Optimize &amp; Save'))
        $script:htmlB1 | Should -Match ([regex]::Escape('Option B &mdash; Remediate &amp; Comply'))
    }

    It 'Still renders the live worked-example price (never a false EUR 0.00, no leaked $welcome... literal)' {
        $exoRow = Import-Csv "$PSScriptRoot\..\data\M365SkuPricing.csv" | Where-Object { $_.SkuPartNumber -eq 'EXCHANGESTANDARD' } | Select-Object -First 1
        $expectedAnnual = [int][math]::Round((ConvertTo-StableDecimal $exoRow.MonthlyPriceEUR) * 12, 0)
        $script:htmlB1 | Should -Match ([regex]::Escape("Exchange Online Plan 1 (&euro;$expectedAnnual/yr)"))
        $script:htmlB1 | Should -Not -Match '\$welcome[A-Za-z]+' -Because 'an unexpanded PowerShell variable must never leak into rendered HTML'
    }

    It 'Adds the .welcome-step CSS rule' {
        $script:heatmapSrcB1 | Should -Match ([regex]::Escape('.welcome-step{display:flex'))
        $script:heatmapSrcB1 | Should -Match ([regex]::Escape('.welcome-step .ws-n{'))
        $script:heatmapSrcB1 | Should -Match ([regex]::Escape('.welcome-step .ws-cap{'))
    }
}

Describe 'M365-Heatmap.ps1 -- disclaimer4 usage window (guide-refresh Task 4: reuse $usagePeriodDays, no third derivation)' {
    BeforeAll {
        $script:heatmapSrc4b = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'disclaimer4 source reuses $usagePeriodDays rather than a hardcoded 90 or a new derivation' {
        $script:heatmapSrc4b | Should -Match ([regex]::Escape('$disclaimer4 = "Usage data is based on the last $usagePeriodDays days'))
    }

    It 'Renders "last 90 days" for the default D90 period' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'disclaimer4-d90') -ReportPeriod 'D90'
        $html | Should -Match 'last 90 days of Microsoft 365 activity reports'
    }

    It 'Renders "last 180 days" (not 90) when the audit ran with -ReportPeriod D180' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'disclaimer4-d180') -ReportPeriod 'D180'
        $html | Should -Match 'last 180 days of Microsoft 365 activity reports'
        $html | Should -Not -Match 'last 90 days of Microsoft 365 activity reports'
    }

    It 'Falls back to "last 90 days" for an unrecognized -ReportPeriod value' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant Accounts' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'disclaimer4-garbage') -ReportPeriod 'lifetime'
        $html | Should -Match 'last 90 days of Microsoft 365 activity reports'
    }
}

Describe 'M365-Heatmap.ps1 -- tab/section intro copy sweep (guide-refresh Task 5: trend-window accuracy + advisory tone)' {
    It 'Copilot trend heading and idle-callout tooltip use the real -ReportPeriod label, not a hardcoded "90-day" claim' {
        # Get-CopilotAdoptionTrend (GraphCollection.psm1) genuinely threads -ReportPeriod into
        # the Graph call (period='$ReportPeriod'), so this is NOT the hard-D90 exception the
        # plan flagged as a possible reason to leave the heading alone -- it must follow the
        # real window like every other Copilot period label in this file (COPILOT_PERIOD_LABEL).
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'trend-heading-period') -ReportPeriod 'D30'
        $html | Should -Not -BeLike '*90-day trend*'
        $html | Should -Not -BeLike '*full 90-day history*'
        $fnBody = [regex]::Match($html, 'function renderCopilotTrendChart\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match "Daily Active Users &mdash; ' \+ COPILOT_PERIOD_LABEL \+ ' trend" -Because 'the h3 must be built from the real period, matching the hero/matrix convention'
        $fnBody | Should -Match "See the full ' \+ COPILOT_PERIOD_LABEL \+ ' history" -Because 'the idle-callout deep-dive tooltip must name the real window too'
    }

    It 'Subscription Alerts auto-renewal note reads advisory ("consider planning"), not a bare imperative' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'sub-alert-tone')
        $fnBody = [regex]::Match($html, 'function renderSubAlerts\(\)\s*\{(.*?)\n\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Match 'consider planning seat reductions before these dates' -Because 'the auto-renewal line must match the "Consider reducing..." advisory convention already used by the pool-SKU modal'
        $fnBody | Should -Not -BeLike '*-- plan seat reductions before these dates*' -Because 'the bare-imperative wording it replaces must not survive'
    }

    It 'Tile subtitles keep one house form -- no semicolons, ampersands, or slashes meaning or' {
        # The subtitles had drifted into four different grammars. The house form is the
        # comma contrast already used 32 times ('Phone license, no calling activity') --
        # what they have, then what is missing. This bans the forms that broke it, over
        # BOTH maps. Real abbreviations (E3/E5, CA/MDO, web/mobile) are not slashes
        # standing in for 'or' and stay allowed.
        $src = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $tileDescs = [regex]::Matches($src, "Label='[^']+';\s*Desc='([^']+)'") | ForEach-Object { $_.Groups[1].Value }
        $autoStart = $src.IndexOf('$_autoTileDesc')
        $autoBlock = $src.Substring($autoStart, $src.IndexOf("`n}", $autoStart) - $autoStart)
        $autoDescs = [regex]::Matches($autoBlock, "(?m)^\s*'[^']+'\s*=\s*'([^']+)'") | ForEach-Object { $_.Groups[1].Value }
        $all = @($tileDescs) + @($autoDescs)
        $all.Count | Should -BeGreaterThan 140 -Because 'both subtitle maps must be found, or this guard checks nothing'

        foreach ($t in $all) {
            $t | Should -Not -Match ';'      -Because "a semicolon joining two fragments breaks the house form -- got: $t"
            $t | Should -Not -Match '&'      -Because "use 'and', not an ampersand -- got: $t"
            $t | Should -Not -Match 'licence' -Because "this codebase spells it 'license' (Assigned Licenses, Annual License Cost) -- got: $t"
            # STRIP the approved abbreviations, then check. Skipping the whole subtitle
            # when one appears let a genuine slash-as-or ride along beside it -- e.g.
            # 'Web/mobile access, licence/service mismatch' passed the earlier form.
            $slashChecked = $t -replace 'E3/E5|CA/MDO|P1/P2|web/mobile|F1/F3|E1/E3', ''
            $slashChecked | Should -Not -Match '[a-z]/[a-z]' -Because "a slash standing in for 'or' breaks the house form -- got: $t"
        }
    }

    It 'Tab buttons and panels stay positionally aligned -- showTab keys on DOM position' {
        # showTab(idx) does: querySelectorAll('.panel')[i].toggle(i===idx) and the same for
        # '.tab-btn'. Both are keyed on DOM POSITION, not on the onclick value or the id.
        # So reordering tabs means moving the buttons AND the panels together -- move one
        # alone and the right panel opens under the wrong highlighted tab, which looks like
        # a rendering glitch rather than a wiring bug.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '120')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'tab-align')
        $btns   = [regex]::Matches($html, '<button class="tab-btn[^"]*"\s*onclick="showTab\((\d+)\)"') | ForEach-Object { [int]$_.Groups[1].Value }
        $panels = [regex]::Matches($html, '<div class="panel[^"]*" id="panel-(\d+)"')          | ForEach-Object { [int]$_.Groups[1].Value }
        $btns.Count   | Should -BeGreaterThan 4 -Because 'the tab buttons must be found, or this guard checks nothing'
        $panels.Count | Should -Be $btns.Count  -Because 'every tab needs exactly one panel'
        for ($i = 0; $i -lt $btns.Count; $i++) {
            $btns[$i]   | Should -Be $i -Because "the button at DOM position $i must call showTab($i)"
            $panels[$i] | Should -Be $i -Because "the panel at DOM position $i must be panel-$i"
        }
    }

    It 'Every tile subtitle stays inside the two-line reservation that keeps tiles aligned' {
        # .dt-desc reserves min-height:2.8em == 2 lines. A subtitle that wraps to THREE
        # lines makes its tile taller than its neighbours and reopens the misalignment the
        # reservation exists to close. Rendered measurement (headless Chromium, 220px grid
        # floor, the declared font stack) puts the 2-to-3 line break at ~68 characters;
        # 55 leaves a margin for a narrower font or a longer word.
        #
        # BOTH maps, deliberately: the manual '36 characters' rule was only ever applied to
        # $tileDefs (36 entries), but $_autoTileDesc (117 and growing) feeds the SAME
        # .dt-desc element for any category without a predefined tile.
        $src = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $tileDescs = [regex]::Matches($src, "Label='[^']+';\s*Desc='([^']+)'") | ForEach-Object { $_.Groups[1].Value }
        $autoStart = $src.IndexOf('$_autoTileDesc')
        $autoEnd   = $src.IndexOf("`n}", $autoStart)
        $autoBlock = $src.Substring($autoStart, $autoEnd - $autoStart)
        $autoDescs = [regex]::Matches($autoBlock, "(?m)^\s*'[^']+'\s*=\s*'([^']+)'") | ForEach-Object { $_.Groups[1].Value }

        $tileDescs.Count | Should -BeGreaterThan 30 -Because 'the tileDefs subtitles must be found, or this guard checks nothing'
        $autoDescs.Count | Should -BeGreaterThan 90 -Because 'the autoTileDesc subtitles must be found too -- they were missed by the original 36-string survey'

        foreach ($t in (@($tileDescs) + @($autoDescs))) {
            $t.Length | Should -BeLessOrEqual 55 -Because "a subtitle over ~68 chars wraps to a third line and breaks tile alignment -- got $($t.Length): $t"
        }
    }

    It 'Auto-renewal badges carry an urgency colour from the EXISTING palette, and never a fault colour' {
        # Bruno's ask: keep the word 'Renewal', colour it by how soon it renews. The bands
        # must come off the palette already in this file -- peach = act, gold = plan, dim =
        # note -- and must NOT reuse #e63946 (Locked Out) or #ef6ea7 (Expired): a healthy
        # auto-renewing subscription is a DEADLINE, not a fault, and must never render as
        # broken. On the reference tenant this lights 2 rows peach and leaves 8 gold.
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'sub-alert-urgency')
        $fnBody = [regex]::Match($html, 'function renderSubAlerts\(\)\s*\{(.*?)
\}', 'Singleline').Groups[1].Value
        $fnBody | Should -Not -BeNullOrEmpty

        # The three bands, keyed off days, in the order they are evaluated.
        $fnBody | Should -Match "s\.days <= 7 \? 'now' : s\.days <= 30 \? 'soon' : 'later'" -Because 'inside a week there is no planning room left; inside a month there is'
        $fnBody | Should -Match "infoUrg === 'now' \? 'var\(--renew-now\)'"  -Because '--p-peach is a DECLARED palette token, unlike #ffd166'
        $fnBody | Should -Match "infoUrg === 'soon' \? 'var\(--renew-soon\)'" -Because '--p-steel is the declared review/planning token'
        $fnBody | Should -Match "'var\(--text-dim\)'"            -Because 'beyond 30 days keeps the existing dim grey'

        # THE RESERVATION: the renewal branch must not reach for a fault colour. Both
        # hexes still appear in this function for the genuine LockedOut/Expired rows, so
        # assert on the infoCol ASSIGNMENT specifically, not on the whole body.
        $infoColLine = [regex]::Match($fnBody, 'const infoCol[^
]*').Value
        $infoColLine | Should -Not -BeNullOrEmpty
        $infoColLine | Should -Not -Match '#e63946' -Because 'a renewal must never render in the Locked Out colour'
        $infoColLine | Should -Not -Match '#ef6ea7' -Because 'a renewal must never render in the Expired colour'

        # The badge word is unchanged -- only the colour carries the urgency.
        $fnBody | Should -Match "isInfo \? 'Renewal'"
    }

    It 'Pool-SKU modal intro stays advisory ("Consider reducing...") -- unchanged, verified not rewritten' {
        $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Unassigned' -AllTags 'DISABLED_ACCOUNT' -Savings '0')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pool-sku-intro-unchanged')
        $html | Should -BeLike '*Consider reducing the subscription quantity at renewal or assigning them to users who need them.*'
    }
}

Describe 'M365-Heatmap.ps1 -- source invariant: no literal em-dash glyph anywhere (task A4)' {
    BeforeAll {
        $script:heatmapSrcRaw = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'Contains zero literal U+2014 (em-dash) characters anywhere in the file' {
        # Probe char is built at runtime, never pasted as a literal glyph into this test file.
        $emDash = [string][char]0x2014
        $hitCount = ([regex]::Matches($script:heatmapSrcRaw, [regex]::Escape($emDash))).Count
        $hitCount | Should -Be 0 -Because 'all literal em-dash glyphs must be normalized to ASCII "--" (or a bare "-" for a single-character empty-value placeholder); the JS backslash-u2014 escape-text sequences are unaffected since they are not the real codepoint'
    }
}

Describe 'M365-Heatmap.ps1 -- ReportPeriod-days derivation dedup (task A5)' {
    BeforeAll {
        $script:heatmapSrcRaw = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'The ReportPeriod day-count regex literal appears exactly once in the file' {
        $regexLiteral = "'\^\[Dd\]\(\\d\+\)\$'"
        $hitCount = ([regex]::Matches($script:heatmapSrcRaw, $regexLiteral)).Count
        $hitCount | Should -Be 1 -Because 'copilotPeriodLabel and usagePeriodDays must derive from one shared $reportPeriodDays computation, not two independent -match calls'
    }

    It 'copilotPeriodLabel and usagePeriodDays both derive from the single $reportPeriodDays variable' {
        $script:heatmapSrcRaw | Should -Match '\$reportPeriodDays\s*=\s*if\s*\(\$ReportPeriod\s*-match'
        $script:heatmapSrcRaw | Should -Match '\$copilotPeriodLabel\s*=\s*"\$\{reportPeriodDays\}d"'
        $script:heatmapSrcRaw | Should -Match '\$usagePeriodDays\s*=\s*\$reportPeriodDays'
    }
}

Describe 'M365-Heatmap.ps1 -- formatRecBody advisory sentences render last (run-review item G)' {
    BeforeAll {
        $script:heatmapSource = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'formatRecBody floats advisory-lead sentences to the end of the bullet list (run-review item G)' {
        # The conservative advisory-lead partition matcher must ship in formatRecBody: only a
        # sentence STARTING with one of the recognized action-leading phrases floats to the
        # end of the list. Task C6 (2026-07-25) widened this from the original Consider/Review
        # pair to also recognize the report's own "may be a candidate" vocabulary (the 51-card
        # class from run 20260724_215811) -- still a closed set, deliberately not a broad
        # "contains" heuristic. Fix wave 1 (2026-07-25) added the seventh alternative for 150's
        # "The Cloud PC license may be a candidate..." variant.
        $script:heatmapSource | Should -Match ([regex]::Escape("/^(Consider |Review |The license may be a candidate|The current license may|May be a candidate|Desktop app access may|The Cloud PC license may be a candidate)/"))
        $script:heatmapSource | Should -Match 'advisory'   # the partition comment ships with the code
    }

    It 'partitions normals, advice, then callouts (order bullets -> advice -> callout blocks)' {
        $script:heatmapSource | Should -Match 'var isAdvisory = function'
        $script:heatmapSource | Should -Match 'var isCallout  = function'
        $script:heatmapSource | Should -Match 'normals\.concat\(advice\)\.forEach'
    }
}

Describe 'M365-Heatmap.ps1 -- Task C6: advisory-lead vocabulary widened (51-card "may be a candidate" class)' {
    BeforeAll {
        $script:heatmapSrcC6 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        # Extract the ACTUAL shipped isAdvisory regex source (not a hand-typed copy elsewhere
        # in this file) so these tests exercise the real pattern and catch drift. The JS regex
        # literal has no JS-specific syntax here (plain anchored alternation), so it is valid
        # .NET regex as-is -- no translation needed.
        if ($script:heatmapSrcC6 -notmatch 'var isAdvisory = function\(s\)\{ return /(.+?)/\.test\(s\); \};') {
            throw 'Could not locate the isAdvisory regex literal in M365-Heatmap.ps1 -- Task C6 tests cannot run'
        }
        $script:isAdvisoryRegexHm = [regex]::new($Matches[1])
    }

    It 'the shipped regex literal is exactly the widened seven-alternative vocabulary' {
        $expected = '/^(Consider |Review |The license may be a candidate|The current license may|May be a candidate|Desktop app access may|The Cloud PC license may be a candidate)/'
        $script:heatmapSrcC6 | Should -Match ([regex]::Escape($expected))
    }

    # Positive: real sentences from the scenarios that fired this class of finding, verified
    # via grep against scenarios/ before writing this test (040/050/125/150/215/030/270).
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
        $script:isAdvisoryRegexHm.IsMatch($s) | Should -BeTrue -Because "'$s' is the report's own suggested-action sentence and must float to the end of the bullet list"
    }

    # Negative / false-positive guard: sentences that merely CONTAIN one of the new words, or
    # a near-miss variant of one of the new phrases, but are findings/explanations rather than
    # a suggested-action LEAD -- these must stay put (not be torn out of context).
    It '<label>' -ForEach @(
        @{ label = '095 Audio Conferencing -- "may be a candidate" appears mid-sentence, already ends on its own advice, does NOT float'; s = 'Audio Conferencing lets participants join Teams meetings by phone -- with no dial-in usage, this add-on may be a candidate for reclaim.' }
        @{ label = '273 conditional "If this represents the same person..." is a finding/condition, not an advisory lead, does NOT float'; s = 'If this represents the same person (for example a rehire, name change, or a leftover account from a role transition), consolidating to a single account may be worth reviewing.' }
        @{ label = '273 conditional "If the other account is inactive..." same reasoning, does NOT float'; s = 'If the other account is inactive, its license cost may already be flagged separately.' }
        @{ label = 'Near-miss lead "Desktop app access and Plan 2 features may not be needed..." -- different phrase (words inserted before "may"), does NOT float (255 emitted this until PR S4 dropped it as a restatement; kept here as the near-miss the closed isAdvisory set must keep rejecting)'; s = 'Desktop app access and Plan 2 features may not be needed for this user.' }
        @{ label = '050 "The current license (X/mo) may be oversized..." -- parenthetical breaks the literal lead, compound sentence already ends on its own advice, does NOT float'; s = 'The current license (X/mo) may be oversized -- consider replacing with Office 365 E1 (Y/mo) for basic web/mobile access.' }
    ) {
        $script:isAdvisoryRegexHm.IsMatch($s) | Should -BeFalse -Because "'$s' is a finding/explanatory sentence, not a suggested-action lead -- wrongly floating it would tear it out of context"
    }
}

Describe 'M365-Heatmap.ps1 -- Confidence chip on the user card (task B3)' {
    BeforeAll {
        $script:heatmapSrcB3 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    function script:Get-UsersB3([string]$Html) {
        $m = [regex]::Match($Html, 'const USERS\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        return ($m.Groups[1].Value | ConvertFrom-Json)
    }

    It 'Defines a confChip() render helper alongside admBadge()/routeBadge()' {
        $script:heatmapSrcB3 | Should -Match 'function confChip\(conf\)'
    }

    It 'confChip() returns an empty string for a falsy conf -- an absent value renders no chip, not "undefined"' {
        $script:heatmapSrcB3 | Should -Match 'if\s*\(!conf\)\s*return\s*'''';'
    }

    It 'Declares the conf-chip CSS class and one variant per confidence value' {
        $script:heatmapSrcB3 | Should -Match '\.conf-chip\{'
        $script:heatmapSrcB3 | Should -Match '\.conf-high\{'
        $script:heatmapSrcB3 | Should -Match '\.conf-medium\{'
        $script:heatmapSrcB3 | Should -Match '\.conf-review\{'
    }

    It 'Builds the chip''s CSS class from the lower-cased confidence value, so it can only ever match a declared conf-* class' {
        $script:heatmapSrcB3 | Should -Match "conf-'\s*\+\s*escHtml\(conf\.toLowerCase\(\)\)"
    }

    It 'Review carries a distinct hedge tooltip -- visually and semantically demoted vs High/Medium' {
        $script:heatmapSrcB3 | Should -Match 'verify before acting; figures are conditional'
        $script:heatmapSrcB3 | Should -Match "conf\s*===\s*'Review'"
    }

    It 'The user detail gives Confidence its OWN labelled field, not one shared with Category' {
        # 2026-07-26 (Bruno): the confidence chip used to sit inside the Category field,
        # so the modal rendered 'CATEGORY  [Disabled Account] [HIGH]' -- two different
        # things under one label. Category keeps its badges; Confidence gets its own.
        $script:heatmapSrcB3 | Should -Match '\$\{renderCatBadge\(u\.Category\)\}\$\{renderTags\(u\.Tags,\s*99\)\}'
        $script:heatmapSrcB3 | Should -Not -Match '\$\{renderTags\(u\.Tags,\s*99\)\}\$\{confChip\(u\.Conf\)\}'
        $script:heatmapSrcB3 | Should -Match "mf-label""\>Primary finding confidence\<"
        # Only rendered when a confidence value exists, so a No Findings / Unlicensed row
        # never shows an empty labelled field.
        $script:heatmapSrcB3 | Should -Match '\$\{u\.Conf \?'
    }

    It 'The topUsers Select-Object projection carries the new Conf field through to the USERS payload' {
        $script:heatmapSrcB3 | Should -Match 'Select-Object[^\r\n]*\bConf\b'
    }

    It 'The USERS payload carries the row''s Confidence value under Conf, for each of the three confidence levels' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'high@c.com'   -Name 'Hi'  -Category 'Dormant Account'      -AllTags 'DORMANT'              -Savings '100' -Confidence 'High'),
            (New-HeatmapUserRow -Upn 'medium@c.com' -Name 'Med' -Category 'Dormant Account'       -AllTags 'DORMANT'              -Savings '50'  -Confidence 'Medium'),
            (New-HeatmapUserRow -Upn 'review@c.com' -Name 'Rev' -Category 'Frontline Downgrade'    -AllTags 'FRONTLINE_DOWNGRADE'  -Savings '0'   -Confidence 'Review')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'conf-chip-values')
        $users = Get-UsersB3 $html
        ($users | Where-Object { $_.UPN -eq 'high@c.com' }).Conf   | Should -Be 'High'
        ($users | Where-Object { $_.UPN -eq 'medium@c.com' }).Conf | Should -Be 'Medium'
        ($users | Where-Object { $_.UPN -eq 'review@c.com' }).Conf | Should -Be 'Review'
    }

    It 'A row with no Confidence value carries an empty Conf rather than a fabricated one' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'noconf@c.com' -Name 'NoConf' -Category 'Dormant Account' -AllTags 'DORMANT' -Savings '20' -Confidence '')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'conf-chip-absent')
        $users = Get-UsersB3 $html
        ($users | Where-Object { $_.UPN -eq 'noconf@c.com' }).Conf | Should -BeNullOrEmpty
    }
}

Describe 'M365-Heatmap.ps1 -- Confidence chip reads as an outline, never a tag bubble (fix wave 1)' {
    BeforeAll {
        $script:heatmapSrcB3Fix = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw

        function script:Get-CssRuleBody([string]$Selector) {
            $m = [regex]::Match($script:heatmapSrcB3Fix, [regex]::Escape($Selector) + '\{([^}]*)\}')
            $m.Success | Should -BeTrue -Because "the CSS selector '$Selector' must exist as its own rule"
            return $m.Groups[1].Value
        }
    }

    It 'Tag bubbles (renderTags) are a fully-rounded, solid-filled pill with no border -- the shape confidence chips must never match' {
        # This pins the actual tag-bubble treatment so the divergence asserted below is
        # measured against reality, not an assumption.
        $script:heatmapSrcB3Fix | Should -Match "renderTags\._colorCache\[t\][\s\S]{0,400}border-radius:20px"
    }

    It 'The conf-chip base rule uses a small, non-pill border-radius distinct from the tag bubble''s 20px full round' {
        $body = Get-CssRuleBody '.conf-chip'
        $body | Should -Not -Match 'border-radius:\s*20px'
        $body | Should -Match 'border-radius:\s*4px'
    }

    It 'The conf-chip base rule defaults to a transparent fill, so only an explicit border can ever read as the chip' {
        $body = Get-CssRuleBody '.conf-chip'
        $body | Should -Match 'background:\s*transparent'
    }

    It 'conf-high is outline-only -- a visible border and no solid tinted background fill' {
        $body = Get-CssRuleBody '.conf-high'
        $body | Should -Match 'border:\s*\S*\s*solid'
        $body | Should -Not -Match 'background:\s*rgba\('
    }

    It 'conf-medium is outline-only -- a visible border and no solid tinted background fill' {
        $body = Get-CssRuleBody '.conf-medium'
        $body | Should -Match 'border:\s*\S*\s*solid'
        $body | Should -Not -Match 'background:\s*rgba\('
    }

    It 'Neither conf-high nor conf-medium reuses a tag bubble''s exact fill colour as a background (teal/steel palette entries)' {
        $high = Get-CssRuleBody '.conf-high'
        $medium = Get-CssRuleBody '.conf-medium'
        foreach ($body in @($high, $medium)) {
            $body | Should -Not -Match 'background:\s*rgba\(61,\s*218,\s*215'
            $body | Should -Not -Match 'background:\s*rgba\(91,\s*137,\s*182'
        }
    }

    It 'Prominence ordering is visible structurally: High''s border is thicker (heavier) than Medium''s' {
        $high = Get-CssRuleBody '.conf-high'
        $medium = Get-CssRuleBody '.conf-medium'
        $highMatch = [regex]::Match($high, 'border:\s*(\d+(?:\.\d+)?)px\s+solid')
        $medMatch = [regex]::Match($medium, 'border:\s*(\d+(?:\.\d+)?)px\s+solid')
        $highMatch.Success | Should -BeTrue -Because 'conf-high must declare a solid border width'
        $medMatch.Success | Should -BeTrue -Because 'conf-medium must declare a solid border width'
        [double]$highMatch.Groups[1].Value | Should -BeGreaterThan ([double]$medMatch.Groups[1].Value)
    }

    It 'conf-review keeps its dashed, no-crisp-border treatment as the quietest of the three' {
        $body = Get-CssRuleBody '.conf-review'
        $body | Should -Match 'border:\s*1px\s+dashed\s+var\(--navy-border\)'
    }

    It 'conf-review''s original, already-approved fill token is preserved byte-for-byte (no regression to the dark-theme literal or the light-theme ink-tint fix)' {
        $script:heatmapSrcB3Fix | Should -Match ([regex]::Escape('background:var(--overlay-soft);color:var(--text-dim);border:1px dashed var(--navy-border)'))
    }
}

Describe 'M365-Heatmap.ps1 -- "only savings-bearing" toggle on the User Analysis table (task B4)' {
    BeforeAll {
        $script:heatmapSrcB4 = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
    }

    It 'Adds a savings-only checkbox to the filter bar, wired to the same re-render call the text/dept/category filters already use' {
        $script:heatmapSrcB4 | Should -Match '<label class="filter-toggle"><input type="checkbox" id="flt-savings-only" onchange="renderUserTable\(\)"> Only savings-bearing findings</label>'
    }

    It 'Reads the checkbox state defensively, mirroring the existing null-guarded dept-filter read' {
        $script:heatmapSrcB4 | Should -Match "const savOnly = document\.getElementById\('flt-savings-only'\) \? document\.getElementById\('flt-savings-only'\)\.checked : false;"
    }

    It 'The savings-only predicate lives inside the SAME USERS.filter(u => {...}) block as the name/category/department filters -- one single-pass composition, not a second filtering mechanism' {
        $m = [regex]::Match($script:heatmapSrcB4, 'let data = USERS\.filter\(u => \{([\s\S]*?)return true;\s*\}\);')
        $m.Success | Should -BeTrue -Because 'renderUserTable must still build its row set via one single-pass filter callback'
        $block = $m.Groups[1].Value
        $block | Should -Match 'if\s*\(q\s*&&'
        $block | Should -Match 'if\s*\(cat\s*&&'
        $block | Should -Match 'if\s*\(dept\s*&&'
        $block | Should -Match 'if\s*\(savOnly\s*&&\s*!\(u\.Savings\s*>\s*0\)\)\s*return false;'
    }

    It 'The predicate reads u.Savings -- the same numeric field already rendered in the Savings/yr cell and used for row-color scaling and default sort -- not a category-name heuristic' {
        # Guards against the naive-but-wrong alternative: inferring "savings-bearing" from
        # Category text (the exact per-primary-category undercount bug class this bundle's
        # tag-based-counting predecessors fixed elsewhere). The toggle must gate on the row's
        # own attributed money figure, which already accounts for co-fired/secondary tags.
        $script:heatmapSrcB4 | Should -Not -Match "savOnly\s*&&\s*.*u\.Category"
    }

    It 'Declares theme-safe CSS for the toggle label (resolves via existing --text-secondary/--p-teal tokens, defined in both the dark default and the light override)' {
        $script:heatmapSrcB4 | Should -Match '\.filter-toggle\{[^}]*color:var\(--text-secondary\)'
        $script:heatmapSrcB4 | Should -Match '\.filter-toggle\{[^}]*cursor:pointer'
    }

    It 'Resets the checkbox out of the generic ".filter-row input" text-box styling (padding/border/background), so it renders as a native checkbox, not a broken text field' {
        $script:heatmapSrcB4 | Should -Match '\.filter-row input\[type=checkbox\]\{[^}]*width:auto'
        $script:heatmapSrcB4 | Should -Match '\.filter-row input\[type=checkbox\]\{[^}]*accent-color:var\(--p-teal\)'
    }

    It 'Introduces no literal em-dash or curly apostrophe -- ASCII-only source (task B4 contributes zero new violations to the file-wide guard)' {
        $script:heatmapSrcB4 | Should -Not -Match [char]0x2014
        $script:heatmapSrcB4 | Should -Not -Match "Only savings-bearing findings[$([char]0x2018)$([char]0x2019)]"
    }

    It 'The USERS payload carries the true per-row Savings figure the predicate reads: zero for a savings-free finding, nonzero for a money-bearing one' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'zero@c.com'  -Name 'ZeroSav' -Category 'Sign-In Hygiene'  -AllTags 'STALE_SIGNIN' -Savings '0'),
            (New-HeatmapUserRow -Upn 'money@c.com'  -Name 'HasSav'  -Category 'Dormant Account'  -AllTags 'DORMANT'     -Savings '240')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'savings-only-filter')
        $m = [regex]::Match($html, 'const USERS\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $users = $m.Groups[1].Value | ConvertFrom-Json
        ($users | Where-Object { $_.UPN -eq 'zero@c.com' }).Savings  | Should -Be 0
        ($users | Where-Object { $_.UPN -eq 'money@c.com' }).Savings | Should -Be 240
    }
}

Describe 'M365-Heatmap.ps1 -- self-hosted font embedding (task B5: mechanism + CDN fallback)' {
    BeforeAll {
        # $PSScriptRoot inside the INVOKED M365-Heatmap.ps1 resolves to the script's own
        # directory (postprocess/) -- not this test file's directory -- since the generator
        # is dot-run via `& $script:scriptPath`, and it takes the repo root from the parent of
        # that directory: modules\TagDisplay.psm1, data and assets/fonts all come from there.
        # The fallback test reads the shipped state of the repository's own assets/fonts
        # (absent) and writes nothing.
        $script:repoRoot    = Split-Path (Split-Path $script:scriptPath -Parent) -Parent
        $script:repoFontDir = Join-Path $script:repoRoot 'assets' 'fonts'
        # The embed test needs font files in assets/fonts. It used to create them in the REPOSITORY's
        # assets/fonts and remove them in a `finally`; while that directory existed, a test running in
        # another shard process that lists assets/ (DocxBrand's "leaves the owner's configuration
        # alone" snapshot) saw it and failed, and on a checkout without assets/ the test left an
        # empty assets/ behind (RemediationPlanHtml's font test had the same shape). So it runs a
        # copy of the generator from a repository root of its own under $TestDrive -- the script,
        # the modules and the data it loads, copied from the tree under test -- and writes its font
        # files there. The copy runs in a CHILD pwsh, so its TagDisplay never replaces the
        # repository's in this test session.
        $script:fontRoot = Join-Path $TestDrive 'font-root'
        New-Item -ItemType Directory -Path (Join-Path $script:fontRoot 'postprocess') -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'modules') -Destination (Join-Path $script:fontRoot 'modules') -Recurse -ErrorAction Stop
        Copy-Item -LiteralPath (Join-Path $script:repoRoot 'data') -Destination (Join-Path $script:fontRoot 'data') -Recurse -ErrorAction Stop
        Copy-Item -LiteralPath $script:scriptPath -Destination (Join-Path $script:fontRoot 'postprocess') -ErrorAction Stop
        $script:fontRootScript  = Join-Path $script:fontRoot 'postprocess\M365-Heatmap.ps1'
        $script:fontRootFontDir = Join-Path $script:fontRoot 'assets' 'fonts'
    }

    It 'Ships today''s CDN fallback -- Google Fonts `<link> + permissive CSP -- when assets/fonts is absent (the shipped state on this branch)' {
        Test-Path $script:repoFontDir | Should -BeFalse -Because 'assets/fonts must not exist on this branch (PR B ships the mechanism, not font binaries); if this fails, the fallback premise no longer holds'
        $rows = @(New-HeatmapUserRow -Upn 'a@contoso.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'font-fallback')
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

            $folder = Join-Path $TestDrive 'font-embed'
            New-Item -ItemType Directory -Path $folder -Force | Out-Null
            @(New-HeatmapUserRow -Upn 'a@contoso.com' -Name 'Alice' -Category 'Dormant Account' -AllTags 'DORMANT') |
                Export-Csv -Path (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
            & pwsh -NoProfile -NonInteractive -File $script:fontRootScript -OutputFolder $folder *> $null
            $LASTEXITCODE | Should -Be 0 -Because 'the generator copy ran to the end in its child process'
            @(Get-Module | Where-Object { $_.Path -and $_.Path.StartsWith($script:fontRoot, [System.StringComparison]::OrdinalIgnoreCase) }).Count | Should -Be 0 -Because 'no module of the scratch root is loaded in this test session'
            $htmlFile = Get-ChildItem $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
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

# Task B6 (2026-07-25) -- REGRESSION GUARD for a real defect that shipped past every
# other test in this file. The whole client-side dashboard (tiles, filters, sorting,
# modals -- everything) is driven by inline <script> blocks built inside PowerShell
# here-strings. Someone wrote `Microsoft''s` in a JS string literal there, using
# PowerShell's doubled-single-quote escape convention -- which only collapses '' -> '
# inside a REGULAR quoted string ('...'), NOT inside a here-string (@'...'@ / @"..."@).
# The here-string passed the two literal apostrophes straight through into the
# generated HTML, which closed the JS string one character early and opened a second,
# unterminated one right after it -- a SyntaxError that killed ALL JavaScript on the
# page. Every test above this point asserts via regex against extracted TEXT and has
# no JavaScript-EXECUTION harness, so this shipped past 2999 green tests.
#
# WHAT THIS GUARDS: extracts every inline <script>...</script> block from the ACTUAL
# rendered HTML (i.e. post-concatenation of the interpolated @"..."@ head and the
# appended literal @'...'@ body that together make up the main dashboard script --
# so a bug sitting exactly at the seam between the two here-strings is caught too,
# not just a bug fully inside one or the other) and runs `node --check` against each
# extracted block as its own file.
#
# WHAT THIS DOES NOT GUARD: `node --check` is a SYNTAX-ONLY parse -- it never
# executes a single line of the script. It cannot catch wrong variable/function
# names, runtime TypeErrors, incorrect DOM references, off-by-one logic bugs, or
# anything that is grammatically valid JavaScript but wrong at runtime (the browser
# globals `document`/`window`/`localStorage` the boot script references are never
# resolved or even looked at by `--check`, which is exactly why a self-contained
# syntax check works at all here). It also does not cover inline HTML event-handler
# attributes (e.g. onclick="...") living outside a <script> tag -- a broken quote
# there is a different failure class (HTML-attribute-quoting, not JS-string-literal
# syntax) and is not exercised by this guard. A future maintainer should read a green
# run here as "the emitted script can be parsed", not as "the dashboard works".
Describe 'M365-Heatmap.ps1 -- emitted JavaScript syntax guard (node --check)' -Skip:(-not $script:hasNode) {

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

        # Writes the extracted JS to a real temp file (node needs a path, not stdin
        # piping semantics we want to rely on cross-platform) OUTSIDE of TestDrive, so
        # the finally block's explicit Remove-Item is the thing actually proving no
        # temp file can leak into the repo -- not Pester's TestDrive auto-cleanup.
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
        # If a third inline <script> is ever added, this guard must be extended to
        # cover it too -- this assertion makes that omission loud instead of silent.
        $rows = @((New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500'))
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'jsguard-count')
        $blocks = @(Get-InlineScriptBlocks -Html $html)
        $blocks.Count | Should -Be 2 -Because 'the pre-paint theme boot script and the main dashboard script are the only two inline <script> blocks this file emits'
    }

    It 'Every inline `<script> block is syntactically valid JavaScript (node --check)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE' -Savings '0' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'jsguard-syntax')
        $blocks = @(Get-InlineScriptBlocks -Html $html)
        $blocks.Count | Should -BeGreaterThan 0 -Because 'the extraction regex must actually find the inline script blocks or this test proves nothing'

        foreach ($js in $blocks) {
            $result = Test-NodeScriptSyntax -JsSource $js
            $result.ExitCode | Should -Be 0 -Because "node --check reported a syntax error -- this only checks parseability, not runtime behavior:`n$($result.Output)"
        }
    }

    It 'Stays syntactically valid JavaScript with the Teams Rooms Pro to Basic tile, its tooltip term and the click guard emitted (node --check)' {
        $rows = @((New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500'))
        $summary = @(
            [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = '1'; 'Annual Amount (EUR)' = '5000.00'; 'Pct of Spend' = '100.0%' }
            [PSCustomObject]@{ Tier = 'Tenant'; Category = 'Teams Rooms: 3 of 3 Pro can use free Basic (0/25 Basic slots used)'; Users = '3'; 'Annual Amount (EUR)' = '1249.20'; 'Pct of Spend' = '' }
            [PSCustomObject]@{ Tier = 'Tenant'; Category = 'TENANT RIGHT-SIZING TOTAL'; Users = ''; 'Annual Amount (EUR)' = '1249.20'; 'Pct of Spend' = '25.0%' }
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'jsguard-rooms') -SummaryRows $summary
        $html | Should -Match '"label":"Teams Rooms Pro to Basic"' -Because 'non-vacuity: the Rooms tile is in the page being checked'
        $html | Should -Match 'Teams Rooms Pro to Basic: &euro;' -Because 'non-vacuity: so is the tooltip term'
        $blocks = @(Get-InlineScriptBlocks -Html $html)
        $blocks.Count | Should -Be 2
        foreach ($js in $blocks) {
            $result = Test-NodeScriptSyntax -JsSource $js
            $result.ExitCode | Should -Be 0 -Because "node --check reported a syntax error -- this only checks parseability, not runtime behavior:`n$($result.Output)"
        }
    }

    It 'Stays syntactically valid JavaScript with the Copilot audit-log fields emitted in the Measured and both Observed states, a hostile host label included (node --check)' {
        $holder = New-HeatmapUserRow -Upn 'cp@contoso.com' -Name 'Cara' -Category 'Copilot At Risk' -AllTags 'COPILOT_WATCHLIST' -Licenses 'SPE_E3; Microsoft_365_Copilot'
        foreach ($pair in @(@('Copilot Interactions', '12'), @('Copilot Prompts', '3'), @('Copilot Days Active', '5'), @('Copilot Hosts', '</script><img src=x onerror=alert(1)>'), @('Copilot Grounded Interactions', '5'))) {
            $holder | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1]
        }
        $pageNo = 0
        foreach ($state in @('Copilot audit log: measured in the last 90 days', 'Copilot audit log: observed (period incomplete)', 'Copilot audit log: observed (coverage not confirmed)')) {
            $pageNo++
            $summary = @([PSCustomObject]@{ Tier = 'Copilot'; Category = $state; Users = ''; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' })
            $html = Invoke-Heatmap -Rows @($holder) -Folder (Join-Path $TestDrive "jsguard-audit-$pageNo") -SummaryRows $summary
            $html | Should -Match '"auditState":"(Measured|Observed)"' -Because 'non-vacuity: the page being checked carries the audit-log state'
            $html | Should -Match '"CpInteractions":12' -Because 'non-vacuity: and the holder field'
            $blocks = @(Get-InlineScriptBlocks -Html $html)
            $blocks.Count | Should -Be 2 -Because 'a host label cannot end a script block: the JSON embed escapes the angle brackets'
            foreach ($js in $blocks) {
                $result = Test-NodeScriptSyntax -JsSource $js
                $result.ExitCode | Should -Be 0 -Because "node --check reported a syntax error -- this only checks parseability, not runtime behavior:`n$($result.Output)"
            }
        }
    }
}

Describe 'Light theme: browser-painted colours and control contrast' {
    BeforeAll {
        $script:tcRoot  = Split-Path $PSCommandPath -Parent | Split-Path -Parent
        $script:tcFiles = @('postprocess\M365-Heatmap.ps1', 'postprocess\M365-RemediationPlan.ps1')
    }

    It 'color-scheme follows the selected theme, never a static "light dark"' {
        # color-scheme governs what the BROWSER paints rather than this stylesheet: the
        # text-selection highlight, scrollbars, and form controls. Declared statically as
        # "light dark" it means "use the OS preference" -- so a viewer on a dark OS who
        # toggles the page to light keeps dark-mode UA colours, most visibly a dark purple
        # selection block over light table rows (reported from a real run). The manual
        # data-theme toggle and color-scheme have to move together.
        foreach ($f in $script:tcFiles) {
            $src = Get-Content (Join-Path $script:tcRoot $f) -Raw
            $src | Should -Not -Match 'color-scheme\s*:\s*light\s+dark' `
                -Because "$f must not defer UA colours to the OS while offering a manual theme toggle"
            $src | Should -Match 'html\{color-scheme:dark\}' -Because "$f defaults to the dark theme"
            $src | Should -Match '(?s):root\[data-theme="light"\]\{[^}]*color-scheme:light' `
                -Because "$f must switch UA colours to light along with its own tokens"
        }
    }

    It 'Header control text uses a token that clears WCAG AA in both themes' {
        # 12px control text is normal-size text, so it needs 4.5:1. --text-dim is 3.60:1 on
        # the dark background and 2.84:1 on the light one; --text-secondary is 6.65:1 /
        # 6.15:1. Both dashboards must use the same token for the identical control -- the
        # heatmap's dimmer choice is what made its theme toggle easy to miss entirely.
        foreach ($f in $script:tcFiles) {
            $src = Get-Content (Join-Path $script:tcRoot $f) -Raw
            $m = [regex]::Match($src, '\.info-btn\{[^}]*\}')
            $m.Success | Should -BeTrue -Because "$f must define .info-btn"
            $m.Value | Should -Match 'color:var\(--text-secondary\)' -Because "$f header buttons need 4.5:1 or better"
            $m.Value | Should -Not -Match 'color:var\(--text-dim\)'
        }
    }

    It 'Both themes define every token the other does, so neither half-applies' {
        # A token present in the dark block but missing from the light one silently keeps its
        # dark value when the viewer switches -- the same class of half-applied theme as the
        # color-scheme bug above, just in this stylesheet rather than the browser's.
        foreach ($f in $script:tcFiles) {
            $src = Get-Content (Join-Path $script:tcRoot $f) -Raw
            $dark  = [regex]::Match($src, '(?s):root\{(.*?)\}').Groups[1].Value
            $light = [regex]::Match($src, '(?s):root\[data-theme="light"\]\{(.*?)\}').Groups[1].Value
            $dark  | Should -Not -BeNullOrEmpty -Because "$f must have a :root token block"
            $light | Should -Not -BeNullOrEmpty -Because "$f must have a light override block"

            $names = { param($css) @([regex]::Matches($css, '(--[a-z0-9-]+)\s*:') | ForEach-Object { $_.Groups[1].Value }) }
            $darkNames  = & $names $dark
            $lightNames = & $names $light
            $darkNames.Count | Should -BeGreaterThan 10 -Because 'a vacuous pass would hide the drift this guards'

            # Colour tokens the light theme MUST restate. Deliberately scoped to the
            # page-level surfaces and text: accent hues (teal/pink/peach) are intentionally
            # shared across themes, so requiring every dark token to be restated would be
            # noise rather than a guard.
            $mustOverride = @('--text-primary', '--text-secondary', '--text-dim')
            foreach ($t in $mustOverride) {
                if ($darkNames -contains $t) {
                    $lightNames | Should -Contain $t -Because "$f light theme must restate $t or it keeps its dark value"
                }
            }
        }
    }

    It 'A sortable header hover fill resolves through tokens BOTH theme blocks define' {
        # Reported from a real run: in the light theme the hovered "Category" header of a
        # tile drill-down modal painted a dark indigo with barely-readable text. The rule
        # resolved through a token the light block never restates, so the hover kept its
        # dark value while the rest of the page went light -- th text measured 1.73:1 on it
        # (WCAG AA wants 4.5:1). This is the class guard: whatever token a header hover
        # names, both themes have to define it. A dashboard with no such rule contributes
        # nothing here, so the sweep asserts it found at least one rule overall.
        $seen = 0
        foreach ($f in $script:tcFiles) {
            $src = Get-Content (Join-Path $script:tcRoot $f) -Raw
            $dark  = [regex]::Match($src, '(?s):root\{(.*?)\}').Groups[1].Value
            $light = [regex]::Match($src, '(?s):root\[data-theme="light"\]\{(.*?)\}').Groups[1].Value

            foreach ($rule in [regex]::Matches($src, '(?m)^[^\r\n{}]*\bth\b[^\r\n{}]*:hover[^\r\n{}]*\{[^}]*\}')) {
                if ($rule.Value -notmatch 'background') { continue }
                $seen++
                $tokens = @([regex]::Matches($rule.Value, 'var\((--[a-z0-9-]+)\)') | ForEach-Object { $_.Groups[1].Value })
                $tokens.Count | Should -BeGreaterThan 0 `
                    -Because "$f paints a header hover with a literal colour instead of a token, so it cannot follow the theme: $($rule.Value)"
                foreach ($t in $tokens) {
                    $dark  | Should -Match ([regex]::Escape($t) + '\s*:') -Because "$f dark theme must define $t"
                    $light | Should -Match ([regex]::Escape($t) + '\s*:') `
                        -Because "$f light theme must restate $t, or the header hover keeps its dark fill while the page is light"
                }
            }
        }
        $seen | Should -BeGreaterThan 0 -Because 'a vacuous sweep would hide exactly the rule this guards'
    }

    It 'The heatmap header hover keeps its dark fill and clears WCAG AA in the light theme' {
        # The value half of the guard above. Dark is pinned to the fill this rule has always
        # painted, so the fix provably changed nothing for dark-theme viewers; light is
        # checked by computing the real contrast of the header text token against it, so a
        # future edit cannot quietly drop a too-dark (or too-pale) colour in.
        $src = Get-Content (Join-Path $script:tcRoot 'postprocess\M365-Heatmap.ps1') -Raw
        $rule = [regex]::Match($src, '\bth:hover\{[^}]*\}')
        $rule.Success | Should -BeTrue -Because 'the heatmap must style its sortable header hover'
        $rule.Value | Should -Not -Match '--purple-dim' `
            -Because 'that token is declared only in the dark block, so it paints the dark fill in light mode'

        $token = [regex]::Match($rule.Value, 'background:var\((--[a-z0-9-]+)\)').Groups[1].Value
        $token | Should -Not -BeNullOrEmpty

        $dark  = [regex]::Match($src, '(?s):root\{(.*?)\}').Groups[1].Value
        $light = [regex]::Match($src, '(?s):root\[data-theme="light"\]\{(.*?)\}').Groups[1].Value
        $hexOf = { param($css, $name) [regex]::Match($css, [regex]::Escape($name) + '\s*:\s*(#[0-9a-fA-F]{6})').Groups[1].Value }

        $darkHover  = & $hexOf $dark  $token
        $lightHover = & $hexOf $light $token
        $lightText  = & $hexOf $light '--text-secondary'
        foreach ($v in @($darkHover, $lightHover, $lightText)) {
            $v | Should -Match '^#[0-9a-fA-F]{6}$' -Because 'every value this test reasons about must have been read out of the source'
        }

        $darkHover.ToLower() | Should -Be '#362878' `
            -Because 'the dark theme must keep the exact fill it painted before the light-theme fix'
        $lightHover.ToLower() | Should -Not -Be '#362878' `
            -Because 'the light theme must not reuse the dark fill -- that is the reported defect'

        # WCAG 2.x relative luminance, flat so no scriptblock calls another one.
        $contrastOf = {
            param([string]$hexA, [string]$hexB)
            $lums = foreach ($hex in @($hexA, $hexB)) {
                $lin = foreach ($i in 0, 2, 4) {
                    $c = [Convert]::ToInt32($hex.TrimStart('#').Substring($i, 2), 16) / 255.0
                    if ($c -le 0.03928) { $c / 12.92 } else { [math]::Pow((($c + 0.055) / 1.055), 2.4) }
                }
                0.2126 * $lin[0] + 0.7152 * $lin[1] + 0.0722 * $lin[2]
            }
            $hi = [math]::Max($lums[0], $lums[1]); $lo = [math]::Min($lums[0], $lums[1])
            [math]::Round((($hi + 0.05) / ($lo + 0.05)), 2)
        }
        # Self-check: the reported defect must score below the bar, or this maths proves nothing.
        (& $contrastOf '#54586e' '#362878') | Should -BeLessThan 4.5 `
            -Because 'the pre-fix light-theme pairing is the case this assertion has to be able to catch'

        (& $contrastOf $lightText $lightHover) | Should -BeGreaterOrEqual 4.5 `
            -Because "13px header text needs WCAG AA on the hover fill; $lightText on $lightHover does not reach it"
    }
}

Describe 'M365-Heatmap.ps1 -- tile membership + category/tile lens split (BF-141, BF-142)' {
    # BF-141: $_catToFirstTags handed each category auto-tile the RAW first entry of
    # 'All Tags'. OutputWriter emits tags in scenario FILE order, so 030's
    # ONBOARDING_WATCH (rec Priority 9999, file position 030) leads the cell while a
    # later, lower-Priority finding owns the row's primary category. The auto-tile for
    # that later category then claimed ONBOARDING_WATCH as one of its own tags, and
    # secondary matching pulled EVERY onboarding-watch user into its badge and
    # drill-down. Money stayed primary-only; the user counts were wrong.
    #
    # BF-142: 150's CPC_DORMANT / CPC_NEVER_SIGNED_IN and 050's BACKGROUND_SYNC changed
    # only rec.Tag, never rec.Category, so 'Cloud PC Review' / 'Zero M365 Usage' kept
    # primary-matching (and booking) rows whose finding was dormancy / background sync,
    # while the tag-driven sibling tile listed the same users with no money. The
    # scenarios now emit their own Category, and the sibling tiles regain a CatKey.

    It 'A row whose All Tags leads with ONBOARDING_WATCH does not hand that tag to its category auto-tile' {
        # Alice: a 30-59-day onboarding account that ALSO carries a real 232 finding. Her
        # primary category is Entra Suite Overlap; her All Tags cell still LEADS with
        # ONBOARDING_WATCH. Bob is a plain onboarding-watch user with no other finding --
        # he belongs to the Onboarding Watch tile and nowhere else.
        $rows = @(
            (New-HeatmapUserRow -Upn 'alice@c.com' -Name 'Alice' -Category 'Entra Suite Overlap' -AllTags 'ONBOARDING_WATCH;ENTRA_SUITE_OVERLAP' -Savings '120' -Tier '2')
            (New-HeatmapUserRow -Upn 'bob@c.com'   -Name 'Bob'   -Category 'Onboarding Watch'    -AllTags 'ONBOARDING_WATCH' -Savings '0' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'bf141-onboarding-leak')
        $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json

        $esoTile = $tiles | Where-Object { $_.label -eq 'Entra Suite Overlap' } | Select-Object -First 1
        $esoTile | Should -Not -BeNullOrEmpty -Because 'the money-bearing finding must still have its own tile'
        @($esoTile.tags) | Should -Not -Contain 'ONBOARDING_WATCH' -Because 'ONBOARDING_WATCH is provably never the primary tag while a peer remains -- Get-LoaPrimaryTag skips it'
        $esoTile.users | Should -Be 1 -Because 'only Alice belongs to this tile; Bob must not be dragged in by a leaked TagKey'
        (ConvertTo-StableDecimal $esoTile.savings) | Should -Be 120

        $owTile = $tiles | Where-Object { $_.label -eq 'Onboarding Watch' } | Select-Object -First 1
        $owTile | Should -Not -BeNullOrEmpty
        $owTile.users | Should -Be 2 -Because 'the dedicated tile legitimately carries both onboarding-watch carriers (Bob primary, Alice secondary)'
    }

    It 'A row excluded from the assessable set contributes no tag to any category auto-tile' {
        # $_catToFirstTags is the 5th consumer of $assessableRows. Off the raw $rows a PURE
        # Copilot-Active row (savings 0, compliance 0 -- it lives on the Copilot Adoption tab
        # only) still donated its primary tag to the 'Copilot Active' auto-tile TagKey, which
        # then secondary-matched carriers of that tag belonging to a different tile.
        $rows = @(
            (New-HeatmapUserRow -Upn 'mixed@c.com' -Name 'Mixed' -Category 'Copilot Active'   -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
            (New-HeatmapUserRow -Upn 'pure@c.com'  -Name 'Pure'  -Category 'Copilot Active'   -AllTags 'DEFENDER_OVERLAP;COPILOT_ACTIVE' -Savings '0' -CompCost '0' -Licenses 'Microsoft 365 Copilot')
            (New-HeatmapUserRow -Upn 'dov@c.com'   -Name 'Dov'   -Category 'Defender Overlap' -AllTags 'DEFENDER_OVERLAP' -Savings '100' -Tier '2')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'bf141-assessable-only')
        $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json

        $cpTile = $tiles | Where-Object { $_.label -eq 'Copilot Active' } | Select-Object -First 1
        $cpTile | Should -Not -BeNullOrEmpty
        @($cpTile.tags) | Should -Not -Contain 'DEFENDER_OVERLAP' -Because 'the pure row is not assessable, so nothing it carries may widen another tile TagKey'
        $cpTile.users | Should -Be 1 -Because 'only the money-carrying Copilot-Active-primary row belongs here'
    }

    It 'Dormant Cloud PC euros land on the Dormant Cloud PC tile, not on Cloud PC Review' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'dorm@c.com' -Name 'Dorm' -Category 'Dormant Cloud PC' -AllTags 'CPC_DORMANT' -Savings '300' -Cost '300' -Tier '2' -Licenses 'Windows 365 Enterprise')
            (New-HeatmapUserRow -Upn 'low@c.com'  -Name 'Low'  -Category 'Cloud PC Review'  -AllTags 'CPC_LOW_USAGE' -Savings '60' -Cost '300' -Tier '2' -Licenses 'Windows 365 Enterprise')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'bf142-cpc-split')
        $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json

        @($tiles | Where-Object { $_.label -eq 'Dormant Cloud PC' }).Count | Should -Be 1 -Because 'the predefined tile must OWN the category -- a missing CatKey spawns a second, duplicate auto-tile carrying the same label'
        $dormTile = $tiles | Where-Object { $_.label -eq 'Dormant Cloud PC' } | Select-Object -First 1
        $dormTile.users | Should -Be 1
        (ConvertTo-StableDecimal $dormTile.savings) | Should -Be 300 -Because 'the dormant Cloud PC reclaim belongs to the dormancy lens'

        $revTile = $tiles | Where-Object { $_.label -eq 'Cloud PC Review' } | Select-Object -First 1
        $revTile | Should -Not -BeNullOrEmpty
        $revTile.users | Should -Be 1 -Because 'only the genuine under-10-hours row belongs to the low-usage lens'
        (ConvertTo-StableDecimal $revTile.savings) | Should -Be 60 -Because 'Under 10 connected hours recorded must never carry a 0-hour dormant reclaim'
    }

    It 'Background-sync euros land on the Background Sync Only tile, not on Zero M365 Usage' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'sync@c.com'  -Name 'Sync'  -Category 'Background Sync Only' -AllTags 'BACKGROUND_SYNC' -Savings '200' -Cost '200' -Tier '1')
            (New-HeatmapUserRow -Upn 'noact@c.com' -Name 'NoAct' -Category 'No Activity'          -AllTags 'NO_ACTIVITY'    -Savings '150' -Cost '150' -Tier '1')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'bf142-bgsync-split')
        $tiles = ([regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')).Groups[1].Value | ConvertFrom-Json

        @($tiles | Where-Object { $_.label -eq 'Background Sync Only' }).Count | Should -Be 1 -Because 'the predefined tile must OWN the category, not sit beside a duplicate auto-tile'
        $bgTile = $tiles | Where-Object { $_.label -eq 'Background Sync Only' } | Select-Object -First 1
        $bgTile.users | Should -Be 1
        (ConvertTo-StableDecimal $bgTile.savings) | Should -Be 200

        $zeroTile = $tiles | Where-Object { $_.label -eq 'Zero M365 Usage' } | Select-Object -First 1
        $zeroTile | Should -Not -BeNullOrEmpty
        $zeroTile.users | Should -Be 1
        (ConvertTo-StableDecimal $zeroTile.savings) | Should -Be 150 -Because 'the abandoned-device reclaim has its own lens and must not inflate no app activity in period'
    }

    It 'Both newly-emitted categories resolve to a real CAT_COLORS entry, not the muted default' {
        # catColor() is a SUBSTRING lookup over ordered CAT_COLORS keys. A category with no
        # matching key silently falls through to the muted default, so introducing one is a
        # lockstep obligation: the rows that used to render as 'No Activity' (light peach)
        # would otherwise turn grey on every chip and chart segment.
        $src = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
        $keys = @([regex]::Matches($src, "(?m)^\s*'([a-z0-9 &/.,\-]+)':\s*'(?:#[0-9a-f]{6}|var\(--text-dim\))'") |
            ForEach-Object { $_.Groups[1].Value })
        $keys.Count | Should -BeGreaterThan 20 -Because 'a vacuous key scan would hide exactly the drift this guards'
        # EX-10 (274-UnattendedRpaReview, 2026-08-29) added two more emitted categories:
        # 'Unattended License Review' needed its own key, 'Unattended License Compliance'
        # rides the pre-existing 'compliance' key.
        foreach ($cat in @('Dormant Cloud PC', 'Background Sync Only', 'Unattended License Review', 'Unattended License Compliance', 'Unlicensed CA Scope')) {
            $lower = $cat.ToLowerInvariant()
            @($keys | Where-Object { $lower.Contains($_) -and $_ -ne 'default' }).Count |
                Should -BeGreaterThan 0 -Because "catColor('$cat') must find a key before falling through to 'default'"
        }
        # THE LOOP ABOVE IS SUBSTRING-BASED, exactly as catColor() is, which makes it blind to
        # the one thing it most needs to catch here: delete the dedicated
        # 'unattended license review' key and add any generic key that happens to be a substring
        # of the category name -- 'review' would do it -- and the loop still passes while the
        # tile silently takes a different colour. 'Unattended License Compliance' is DIFFERENT
        # and deliberately not pinned this way: it is designed to ride the shared 'compliance'
        # key, so requiring a dedicated one would pin a key that should not exist.
        $keys | Should -Contain 'unattended license review' -Because 'this category has its own colour and must not fall back to a generic key that merely shares a word with it'
        $keys | Should -Contain 'unlicensed ca' -Because 'Unlicensed CA Scope must not fall through to muted default or ride a generic unlicensed/compliance key'
        $keys.IndexOf('unlicensed ca') | Should -BeLessThan $keys.IndexOf('unlicensed with data')
        $keys.IndexOf('unlicensed ca') | Should -BeLessThan $keys.IndexOf('compliance')
    }
}

# Task K -- every column header in every data table is click-sortable. The heatmap already
# had two data-driven sortable tables (the User Analysis tab and the capability matrix, both
# re-rendering from their own arrays); everything else -- the drill-down modals, the License
# Inventory, the License Groups table -- rendered fixed-order rows with no way to re-order
# them. Those now carry an `lsort` marker and are sorted by moving DOM row nodes.
#
# Two things this Describe exists to protect. First the SPLICE SITES: a sort utility that is
# emitted but never attached to a table is invisible in every source-presence test, so each
# table's marker is pinned inside the function that renders it, and the one re-apply call is
# pinned on its own. Second the INITIAL-ORDER CONTRACTS: each of these tables renders in a
# deliberate order (pool waste biggest-first, paid SKUs by annual cost, the user table by
# savings) and a sort must only ever happen on a click, so those comparators are pinned too.
Describe 'M365-Heatmap.ps1 -- universal sortable table headers (task K)' {
    BeforeAll {
        $script:kRoot = Split-Path $PSCommandPath -Parent | Split-Path -Parent
        $script:kSrc  = Get-Content (Join-Path $script:kRoot 'postprocess\M365-Heatmap.ps1') -Raw
        function script:Get-KFn {
            param([string]$Src, [string]$Name)
            return [regex]::Match($Src, "function $Name\([^)]*\) \{[\s\S]*?\r?\n\}").Value
        }
    }

    It 'Marks the table inside every data-rendering function sortable' {
        # Per-function, so a dropped marker names the table it was dropped from instead of
        # moving a single count. This is the splice-site pin: the helpers existing is not the
        # same thing as a table being wired to them.
        foreach ($fn in 'showTileModal', 'showPoolModal', 'showSkuCatModal', 'showSkuModal',
                        'showCopilotAppGap', 'renderSkuInventory') {
            $body = Get-KFn $script:kSrc $fn
            $body | Should -Not -BeNullOrEmpty -Because "$fn must exist for this pin to mean anything"
            $body | Should -Match '<table class="lsort"' -Because "$fn renders a data table that has to be sortable"
        }
        # The License Groups table is static markup with a JS-rendered tbody, so its marker
        # lives on the tag rather than inside a function.
        $script:kSrc.Contains('<table id="group-table" class="lsort">') | Should -BeTrue
    }

    It 'Leaves the Assessment Guide legend tables alone, deliberately' {
        # Reference copy, not report data: the tier / confidence / admin-badge / usage-matrix
        # legends read in the order the explanation is written in, and three of the four carry
        # no header row at all. Sorting them would be meaningless, so they are not marked.
        $guide = Get-KFn $script:kSrc 'showTileGuide'
        $guide | Should -Not -BeNullOrEmpty
        $guide | Should -Not -Match 'lsort'
        $guide | Should -Match '<table style="width:100%;border-collapse:collapse;font-size:13px">' `
            -Because 'a vacuous pass would hide the fact that this function renders tables at all'
    }

    It 'Re-applies an active sort when a table rebuilds its own rows' {
        # renderGroupTable replaces #group-tbody on every keystroke in its filter box. Without
        # this call the rows silently revert to their rendered order while the header still
        # shows its arrow -- the sort would look applied and not be.
        $fn = Get-KFn $script:kSrc 'renderGroupTable'
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -Match "lsortReapply\(document\.getElementById\('group-table'\)\)"
    }

    It 'Splits the License Inventory into one tbody per bucket so a sort cannot merge them' {
        # Paid / trial / free are three separate populations with three separate orderings.
        # lsortApply sorts WITHIN each tbody, so giving each bucket its own tbody is what keeps
        # a click on the euro column from scattering them into one undifferentiated list.
        $fn = Get-KFn $script:kSrc 'renderSkuInventory'
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -Match 'const section = \(header, items\)'
        $fn | Should -Match "section\('', paid\) \+ section\(trialHeader, trialPriced\) \+ section\(freeHeader, free\)"
        # Initial order inside each bucket is untouched: paid and trial by annual cost, free by
        # seats consumed. Nothing sorts until a header is clicked.
        $fn | Should -Match 'b\.annual - a\.annual'
        $fn | Should -Match 'b\.consumed - a\.consumed'
    }

    It 'Wires the six workload columns into the capability matrix own sort machinery' {
        # Workload cells are labels with an ordinal meaning (High > Medium > ... > N/A), so they
        # sort by rank rather than alphabetically -- and they go through sortCapTable rather than
        # the generic DOM sorter, because that table re-renders from CAP_USERS on every keystroke
        # in its filter box and a DOM-level sort would be thrown away by the next one.
        foreach ($k in 'ex', 'tm', 'dt', 'od', 'sp', 'co') {
            $script:kSrc.Contains("onclick=`"sortCapTable('$k')`" data-capcol=`"$k`"") | Should -BeTrue `
                -Because "the $k workload column header must be clickable"
        }
        $script:kSrc.Contains("const CAP_RANK = { 'High': 6, 'Medium': 5, 'Active': 4, 'Low': 3, 'Review': 2.5, 'Unused': 2, 'No license': 1, 'N/A': 0 }") |
            Should -BeTrue -Because 'the ordering has to follow the legend printed above the table'
        # The rank reads the label capCellUser() produces, so a new cell state cannot drift away
        # from this ordering unnoticed.
        $script:kSrc | Should -Match 'capCellUser\(u\[ck\.k\], u\[ck\.kU\], ck\.kI'
        (Get-KFn $script:kSrc 'renderCapMatrix') | Should -Match 'CAP_KEYS\.some\(c => c\.k === capSortCol\)'
    }

    It 'Shows the sort direction on the two pre-existing sortable tables' {
        # Their caret is a literal glyph in the markup, so both directions used to render the
        # same down-arrow. The class is what CSS flips it with.
        $script:kSrc.Contains("th.classList.toggle('sort-asc', th.dataset.col === col && sortAsc)") | Should -BeTrue
        $script:kSrc.Contains("th.classList.toggle('sort-asc', th.dataset.capcol === col && capSortAsc)") | Should -BeTrue
        $script:kSrc.Contains('th.sorted.sort-asc .sort-icon{display:inline-block;transform:rotate(180deg)}') | Should -BeTrue
    }

    It 'Styles the sortable-header indicator so it reads as the same control in both themes' {
        $script:kSrc.Contains('table.lsort th{cursor:pointer;user-select:none}') | Should -BeTrue
        $script:kSrc.Contains('table.lsort th.lsort-active::after{opacity:1}') | Should -BeTrue
        $script:kSrc.Contains('table.lsort th.lsort-asc::after{transform:rotate(180deg)}') | Should -BeTrue
        # The caret glyph itself, as a CSS escape (this file is ASCII by invariant).
        $script:kSrc.Contains("table.lsort th::after{content:'" + [char]0x5C + "25BC'") | Should -BeTrue
    }

    It 'Leaves every initial-order contract exactly where it was' {
        $script:kSrc.Contains("let sortCol = 'Savings', sortAsc = false;") | Should -BeTrue `
            -Because 'the User Analysis tab still opens on savings, descending'
        $script:kSrc.Contains("let capSortCol = 'sav', capSortAsc = false;") | Should -BeTrue
        (Get-KFn $script:kSrc 'showPoolModal') | Should -Match 'POOL_SKUS\.filter\(s => s\.waste > 0\)'
        # And nothing sorts by itself: lsortApply is reached only from a header click or from a
        # re-render that had a sort active.
        ([regex]::Matches($script:kSrc, 'lsortApply\(')).Count | Should -Be 3 `
            -Because 'the definition plus exactly two callers -- lsortReapply and lsortHeaderClick'
    }

    It 'Attaches one delegated listener, and lets a real control in a header keep its click' {
        $script:kSrc.Contains("if (t.closest('[data-chk-all],a,button,input,select,label')) { return; }") |
            Should -BeTrue -Because 'ticking the select-all box must never also re-order the table'
        $script:kSrc.Contains("var table = th.closest('table.lsort');") | Should -BeTrue
        $script:kSrc.Contains('th.parentNode.parentNode !== table.tHead') | Should -BeTrue `
            -Because 'only a real header cell sorts -- a th used inside a body row must not'
    }
}

# The behaviour, not the source. `node --check` elsewhere in this file proves the emitted
# script parses; this Describe RUNS the shipped sort helpers -- lifted out of the rendered
# HTML, never a copy maintained here -- against the value shapes both dashboards print.
Describe 'M365-Heatmap.ps1 -- sortable header behaviour (node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
        )
        $script:kHtml = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'lsort-rt')

        function script:Get-KLsortJs {
            param([string]$Html)
            $pats = @(
                'var LSORT_NOVALUE = [^\r\n]*',
                'var LSORT_ISO  = [^\r\n]*',
                'var LSORT_DMY  = [^\r\n]*',
                'function lsortCellText\(td\) \{[\s\S]*?\r?\n\}',
                'function lsortNum\(s\) \{[\s\S]*?\r?\n\}',
                'function lsortDate\(s\) \{[\s\S]*?\r?\n\}',
                'function lsortOrder\(vals, dir\) \{[\s\S]*?\r?\n\}',
                'function lsortApply\(table, col, dir\) \{[\s\S]*?\r?\n\}',
                'function lsortHeaderClick\(th, table\) \{[\s\S]*?\r?\n\}'
            )
            $out = foreach ($p in $pats) {
                $m = [regex]::Match($Html, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered HTML" }
                $m.Value
            }
            return ($out -join "`n")
        }

        # A table object just rich enough for lsortApply: rows that own their cells, a checkbox
        # cell whose state has to travel with its own row, and an appendChild that moves nodes
        # the way a real tbody does (a node has one parent, so appending removes it first).
        $script:kShim = @'
function CL(s){this._s=(s||'').split(/\s+/).filter(Boolean);}
CL.prototype.contains=function(c){return this._s.indexOf(c)>=0;};
CL.prototype.add=function(c){if(!this.contains(c))this._s.push(c);};
CL.prototype.remove=function(c){var i=this._s.indexOf(c);if(i>=0)this._s.splice(i,1);};
function Cell(text, chkDone, sortKey){this.textContent=text;this._chk=chkDone;
  this._s=(sortKey===undefined?null:sortKey);}
Cell.prototype.getAttribute=function(n){return n==='data-sort'?this._s:null;};
// Honours the selector, so a lsortCellText that asked for something the markup does not
// carry gets null here too rather than a free match.
Cell.prototype.querySelector=function(sel){
  if(this._chk===null){return null;}
  var hit=String(sel||'').split(',').some(function(one){
    return /^\s*\[data-(rs-)?chk\]\s*$/.test(one);});
  return hit?{classList:new CL(this._chk?'row-chk done':'row-chk')}:null;};
function Row(id, cells){this.id=id;this.cells=cells;this.parentNode=null;}
function Body(rows){var self=this;this.rows=rows;rows.forEach(function(r){r.parentNode=self;});}
Body.prototype.appendChild=function(n){var self=this;var list=(n&&n.__frag)?n.children:[n];
  list.forEach(function(r){if(r.parentNode){var i=r.parentNode.rows.indexOf(r);if(i>=0){r.parentNode.rows.splice(i,1);}}
  r.parentNode=self;self.rows.push(r);});};
function Th(i){this.cellIndex=i;this.classList=new CL('');}
function Table(bodies, ncols){this.tBodies=bodies;this._a={};var hdr={cells:[]};
  for(var i=0;i<ncols;i++){var t=new Th(i);t.parentNode=hdr;hdr.cells.push(t);}
  this.tHead={rows:[hdr]};}
Table.prototype.getAttribute=function(n){return Object.prototype.hasOwnProperty.call(this._a,n)?this._a[n]:null;};
Table.prototype.setAttribute=function(n,v){this._a[n]=v;};
var document={createDocumentFragment:function(){return {__frag:true,children:[],appendChild:function(n){this.children.push(n);}};},
              addEventListener:function(){}};
function mkTable(spec){
  var rows=spec.map(function(r){return new Row(r.id, r.cells.map(function(c){
    return new Cell(c.t, c.d===undefined?null:c.d, c.s);}));});
  return new Table([new Body(rows)], spec[0].cells.length);
}
function ids(t){return t.tBodies[0].rows.map(function(r){return r.id;});}
function doneIds(t){return t.tBodies[0].rows.filter(function(r){
  var c=r.cells[0].querySelector('[data-chk]'); return c && c.classList.contains('done');}).map(function(r){return r.id;});}
'@

        function script:Invoke-KNode {
            param([string]$Body)
            $js = $script:kShim + "`n" + (Get-KLsortJs -Html $script:kHtml) + "`n" + $Body
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-lsort-$([guid]::NewGuid().ToString('N')).js")
            try {
                [System.IO.File]::WriteAllText($tmp, $js, [System.Text.Encoding]::UTF8)
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                return $raw.Trim()
            } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
        }
    }

    It 'Reads a euro amount in either of the two formats these dashboards print' {
        # The heatmap prints en-GB ("1,234.56" / euro-1,234); the remediation plan prints de-DE
        # ("1.234,56", and bare-thousands "1.234" when it rounds to whole euros). Mirrors
        # Parse-Decimal's own rule, including its negative-aware European branch (audit #10).
        $out = Invoke-KNode -Body @'
var E = '\u20AC';
var cases = ['1.234,56','1,234.56','1.234','452.40',E+'1,234','1.234 '+E,E+'1,234/yr','5 / 10','42%','-114,96','0.123'];
console.log(JSON.stringify(cases.map(lsortNum)));
'@
        $out | Should -Be '[1234.56,1234.56,1234,452.4,1234,1234,1234,5,42,-114.96,0.123]'
    }

    It 'Sorts a euro column by value, not by the look of the string' {
        # The case that makes this worth having: 1.234,56 is bigger than 999,00, and a string
        # compare says the opposite.
        $out = Invoke-KNode -Body @'
console.log(JSON.stringify(lsortOrder(['999,00','1.234,56'], -1)));
'@
        $out | Should -Be '[1,0]'
    }

    It 'Treats an unreadable group member count as no value, not as text' {
        # SkuInventory writes -1 when a group's member-count lookup fails, and the License
        # Groups table renders that as "?". A "?" is neither a number nor an empty cell, so
        # without this rule ONE failed lookup drags the whole Members column onto the text
        # compare -- where 12 sorts before 9 -- and puts the unknown row first. Reproduced
        # against the shipped helpers before it was fixed.
        $out = Invoke-KNode -Body @'
function cell(s){return {textContent:s, querySelector:function(){return null;}};}
var raw = ['12','9','?','30'];
var vals = raw.map(function(s){return lsortCellText(cell(s));});
console.log(JSON.stringify([lsortCellText(cell('?')),
                            lsortOrder(vals,1).map(function(i){return raw[i];}),
                            lsortOrder(vals,-1).map(function(i){return raw[i];})]));
'@
        $out | Should -Be '["",["9","12","30","?"],["30","12","9","?"]]' `
            -Because 'the three real counts must sort numerically and the unknown one must sit last in both directions'
    }

    It 'Sorts empty and dash-placeholder cells LAST in both directions' {
        # An absent value is not a small one. The dashes matter because this report renders "-"
        # for an unpriced SKU, "--" for a price-unconfirmed delta and a long dash where a user's
        # savings are booked under another tile -- all of them mean "no value here", so none of
        # them may float to the top when the arrow turns over.
        $out = Invoke-KNode -Body @'
function cell(s){return {textContent:s, querySelector:function(){return null;}};}
var vals = ['\u20AC30','','\u20AC10','--','-'].map(function(s){return lsortCellText(cell(s));});
console.log(JSON.stringify([lsortOrder(vals,1), lsortOrder(vals,-1)]));
'@
        $out | Should -Be '[[2,0,1,3,4],[0,2,1,3,4]]'
    }

    It 'Sorts a column whose cells print their unit, without rewording the cell' {
        # The pool table's seat column renders "N seat(s)" -- a number with its unit beside it,
        # which no numeric parser can read, so the column fell back to a text compare and put
        # "12 seat(s)" above "5 seat(s)". Rewording the cell to suit the sorter would change what
        # the reader sees, so the bare value travels in data-sort and the cell keeps its text.
        # This is the shared rule, pinned here beside the other no-value cases; the remediation
        # suite pins it again against really-rendered pool markup.
        $out = Invoke-KNode -Body @'
function cell(s, k){return {textContent:s, querySelector:function(){return null;},
                            getAttribute:function(n){return n==='data-sort'?(k===undefined?null:k):null;}};}
var withUnit = ['5 seat(s)','12 seat(s)','2 seat(s)'];
// Without a key the column is unreadable as numbers and falls back to text.
var bare = withUnit.map(function(s){return lsortCellText(cell(s));});
// With one, it sorts by value while the cell text is untouched.
var keyed = withUnit.map(function(s){return lsortCellText(cell(s, s.replace(/[^0-9-]/g,'')));});
var t = mkTable([{id:'a', cells:[{t:'5 seat(s)', s:'5'}]},
                 {id:'b', cells:[{t:'12 seat(s)', s:'12'}]},
                 {id:'c', cells:[{t:'2 seat(s)', s:'2'}]}]);
lsortHeaderClick(t.tHead.rows[0].cells[0], t);
console.log(JSON.stringify([lsortNum('5 seat(s)'), bare, lsortOrder(bare,1), keyed, lsortOrder(keyed,1),
                            ids(t), t.tBodies[0].rows.map(function(r){return r.cells[0].textContent;})]));
'@
        $out | Should -Be ('[null,["5 seat(s)","12 seat(s)","2 seat(s)"],[1,2,0],' +
                           '["5","12","2"],[2,0,1],["c","a","b"],["2 seat(s)","5 seat(s)","12 seat(s)"]]') `
            -Because 'the unit makes the cell unreadable as a number (12 leads on a text compare); the data-sort key restores the numeric order and the rendered text is unchanged'
    }

    It 'Toggles direction on a second click and leaves equal rows in their rendered order' {
        $out = Invoke-KNode -Body @'
var t = mkTable([
  {id:'a', cells:[{t:'\u20AC10'}]}, {id:'b', cells:[{t:'\u20AC30'}]},
  {id:'c', cells:[{t:'\u20AC20'}]}, {id:'d', cells:[{t:''}]}]);
var th = t.tHead.rows[0].cells[0];
lsortHeaderClick(th, t); var asc = ids(t);
var flags = [th.classList.contains('lsort-active'), th.classList.contains('lsort-asc')];
lsortHeaderClick(th, t); var desc = ids(t);
var tie = mkTable([{id:'x',cells:[{t:'same'}]},{id:'y',cells:[{t:'same'}]},{id:'z',cells:[{t:'same'}]}]);
lsortHeaderClick(tie.tHead.rows[0].cells[0], tie); var tieAsc = ids(tie);
lsortHeaderClick(tie.tHead.rows[0].cells[0], tie); var tieDesc = ids(tie);
console.log(JSON.stringify([asc, desc, flags, tieAsc, tieDesc]));
'@
        $out | Should -Be '[["a","c","b","d"],["b","c","a","d"],[true,true],["x","y","z"],["x","y","z"]]'
    }

    It 'Keeps a text column on a case-insensitive compare, and reads a date column as dates' {
        $out = Invoke-KNode -Body @'
console.log(JSON.stringify([
  lsortOrder(['beta','Alpha','gamma'], 1),
  lsortOrder(['10','9','n/a'], 1),
  lsortOrder(['10','9'], 1),
  lsortOrder(['02/01/2026','01/02/2026'], 1),
  lsortDate('01/02/2026'), lsortDate('2026-02-01')]));
'@
        $out | Should -Be '[[1,0,2],[0,1,2],[1,0],[0,1],20260201,20260201]' `
            -Because 'one non-numeric cell keeps the whole column on the text compare, and a date must not be read as its leading number'
    }

    It 'Moves whole rows, so a checkbox stays attached to the row it was rendered on' {
        # The binding contract the remediation plan depends on: progress is keyed by rowKey
        # (package + user), the checkbox lives inside its own row, and sorting re-orders row
        # NODES rather than re-rendering from an index. If it ever rebuilt rows positionally,
        # the two ticked users below would come back attached to whichever rows landed in
        # positions 1 and 3.
        $out = Invoke-KNode -Body @'
var t = mkTable([
  {id:'u0', cells:[{t:'', d:false}, {t:'Delta'}]},
  {id:'u1', cells:[{t:'', d:true },  {t:'Alpha'}]},
  {id:'u2', cells:[{t:'', d:false}, {t:'Charlie'}]},
  {id:'u3', cells:[{t:'', d:true },  {t:'Bravo'}]}]);
var byName = t.tHead.rows[0].cells[1], byChk = t.tHead.rows[0].cells[0];
lsortHeaderClick(byName, t);
var nameAsc = ids(t), doneAfterName = doneIds(t).sort();
// DESCENDING by name first, so the two done rows sit at the BOTTOM. Ascending by name
// already happens to group them first, which would leave the progress-column click below
// unable to move anything and unable to fail.
lsortHeaderClick(byName, t);
var nameDesc = ids(t);
lsortHeaderClick(byChk, t);
console.log(JSON.stringify([nameAsc, doneAfterName, nameDesc, ids(t), doneIds(t).sort()]));
'@
        $out | Should -Be '[["u1","u3","u2","u0"],["u1","u3"],["u0","u2","u3","u1"],["u3","u1","u0","u2"],["u1","u3"]]' `
            -Because 'the same two users stay ticked through every sort, and the progress column really moves the done rows up from the bottom'
    }
}

# Power BI activity evidence in the user modal (PR A task 3). The three-state contract is the
# whole point of these tests: 'Unmeasured' and a pre-PR-A CSV must render NOTHING, because the
# only alternative reading -- printing "no activity recorded" or a 0 -- states a measured
# absence on data nobody collected, and 176 books a real card on that exact verdict.
Describe 'M365-Heatmap.ps1 -- Power BI activity section in the user modal (PR A)' {
    It 'Renders role, event count, sliced date and clients on a MEASURED row' {
        $rows = @(New-HeatmapUserRow -Upn 'pbi1@c.com' -Name 'Pbi One' -Category 'Power BI Activity Review' `
            -AllTags 'PBI_VIEWER_FREE' -Savings '150' -Cost '150' -Licenses 'Power BI Pro' `
            -PbiRole 'Viewer' -PbiEvents '12' -PbiLast '2026-08-20T10:00:00Z' -PbiClients 'Power BI Web; Teams')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pbi-measured')

        # The projection carries all four (JSON), so a renderer change cannot pass by
        # dropping the data upstream of the modal.
        $html | Should -Match '"PbiRole":"Viewer"'
        $html | Should -Match '"PbiEvents":"12"'
        $html | Should -Match '"PbiLast":"2026-08-20T10:00:00Z"'
        $html | Should -Match '"PbiClients":"Power BI Web; Teams"'

        # ... and the modal renders each of them, through escHtml and via the role prose map.
        $fn = [regex]::Match($html, 'function pbiActivitySection\(u\)\s*\{(?s:.*?)\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn | Should -Match 'Power BI activity'
        $fn | Should -Match 'escHtml\(pbiRoleLabel\(role\)\)'
        $fn | Should -Match 'Events recorded: \$\{escHtml\(ev\)\}'
        $fn | Should -Match 'Last activity: \$\{escHtml\(dm\[1\]\)\}'
        $fn | Should -Match 'Clients: \$\{escHtml\(clients\)\}'

        # ... and each of those locals is bound to the payload property it is named for. The
        # five assertions above pin the RENDER side only, so renaming a read (u.PbiEvents ->
        # u.Events) left them all green while the section printed an empty value -- measured,
        # not assumed: the rename ran the whole file at 281 passed / 0 failed. Same finding
        # CodeRabbit PR #244 raised against the remediation plan's mirrored copy of this
        # function, so the twin is pinned the same way. MUTATION: shorten any one read below.
        # .Contains, not -Match: nothing here needs a pattern, and a literal cannot go vacuous
        # through an unescaped metacharacter.
        # PbiEntitlement joined this sweep in spec D item D3 -- it is read exactly like the four
        # above, and a shortened read would silently make the entitlement gate below always
        # compare '' and never hide anything.
        foreach ($prop in @('PbiRole', 'PbiEvents', 'PbiLast', 'PbiClients', 'PbiEntitlement')) {
            $fn.Contains('String(u.' + $prop + ')') |
                Should -BeTrue -Because "the section's own body must read u.$prop"
        }
        foreach ($short in @('u.Role', 'u.Events', 'u.Last', 'u.Clients', 'u.Entitlement')) {
            $fn.Contains($short) | Should -BeFalse -Because "$short is the rename this guard exists to catch"
        }
        $html | Should -Match "if \(role === 'Viewer'\)\s*return 'view-only';"
        $html | Should -Match "if \(role === 'None'\)\s*return 'no activity recorded';"
        $html | Should -Match "if \(role === 'Author'\)\s*return 'author';"
        $html | Should -Match "if \(role === 'Unknown'\) return 'activity recorded \(role not classified\)';"
    }

    It 'Slices the date out of the ISO string and never does day arithmetic in JS' {
        # A rendered "N days ago" would silently follow the READER's clock months after the
        # audit ran. The section must show the recorded calendar date and nothing else.
        $rows = @(New-HeatmapUserRow -Upn 'pbi2@c.com' -Name 'Pbi Two' -Category 'Power BI Activity Review' `
            -AllTags 'PBI_SHELFWARE' -Licenses 'Power BI Pro' -PbiRole 'Author' -PbiEvents '3' -PbiLast '2026-08-20T10:00:00Z')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pbi-date')
        $fn = [regex]::Match($html, 'function pbiActivitySection\(u\)\s*\{(?s:.*?)\n\}').Value
        # -BeLike, not -Match: the needle is itself a JS regex literal, and a PowerShell
        # regex for it would need every backslash doubled -- exactly the kind of escaping
        # that silently turns a guard vacuous.
        $fn | Should -BeLike '*/^(\d{4}-\d{2}-\d{2})/.exec(iso)*'
        $fn | Should -Not -Match 'Date\.now|new Date|getTime|86400'
    }

    It 'Renders NO section for an Unmeasured row (never a fabricated zero)' {
        $rows = @(New-HeatmapUserRow -Upn 'pbi3@c.com' -Name 'Pbi Three' -Category 'Dormant' `
            -AllTags 'DORMANT' -Savings '100' -Cost '100' -PbiRole 'Unmeasured')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pbi-unmeasured')
        # The sentinel is carried VERBATIM into the payload -- deliberately. The
        # measured/unmeasured decision lives in ONE place (the renderer's early return), so
        # the embed stays an honest copy of the CSV rather than a second, silently diverging
        # interpretation of it.
        $html | Should -Match '"PbiRole":"Unmeasured"'
        # ... and this is the line that makes it render nothing. It is the whole guard, so it
        # is pinned positively: a payload carrying 'Unmeasured' with this return deleted would
        # print "Role: Unmeasured" beside an events line, which is the false measured absence
        # the three-state contract exists to prevent.
        $html | Should -Match "if \(!role \|\| role === 'Unmeasured'\) return '';"
        # No measured companions to print either: the count/date/client cells are '' on an
        # unmeasured row, so even a broken early return would have nothing but the sentinel.
        # (The modal itself is rendered client-side, so "did this row paint a section" is a
        # question only the early return can answer -- which is why it is pinned above and
        # not greped for in the static page.)
        $html | Should -Match '"PbiEvents":""'
        $html | Should -Match '"PbiLast":""'
        $html | Should -Match '"PbiClients":""'
    }

    It 'Renders NO section and no error for a CSV that predates the Power BI columns' {
        # StrictMode 2: a bare $r.'Power BI Role' read would THROW here, which is what the
        # property guard exists for. The run completing at all is half the assertion.
        # Column 104 joined the exclusion in spec D item D3 -- a pre-PR-A CSV has none of the
        # five, and its guard is the same property-existence test as the other four.
        $bare = @(New-HeatmapUserRow -Upn 'pbi4@c.com' -Name 'Pbi Four' -Category 'Dormant' -AllTags 'DORMANT' -Savings '100' -Cost '100' |
            Select-Object -ExcludeProperty 'Power BI Role','Power BI Events','Power BI Last Activity','Power BI Clients','Power BI Entitlement')
        @($bare[0].PSObject.Properties.Name) | Should -Not -Contain 'Power BI Role' -Because 'the fixture must really be a pre-PR-A row for this test to mean anything'
        @($bare[0].PSObject.Properties.Name) | Should -Not -Contain 'Power BI Entitlement' -Because 'the same fixture must predate column 104 too'
        $html = Invoke-Heatmap -Rows $bare -Folder (Join-Path $TestDrive 'pbi-oldschema')
        $html | Should -Match '"PbiRole":""'
        $html | Should -Not -Match '"PbiRole":"Unmeasured"'
        $html | Should -Match '"PbiEntitlement":""'
        $html | Should -Match 'Pbi Four'
    }

    It 'The section is actually SPLICED into the modal (computed-but-unused guard)' {
        # Every other assertion above reads static literals out of the emitted source, so all
        # of them would still pass if pbiHtml were computed and never concatenated -- the
        # function would sit in the page as dead code. This pin is the only assertion that
        # the section reaches the DOM. Mutation-verified: removing the '${pbiHtml}' token
        # from showUserDetail's template reds exactly this test.
        $rows = @(New-HeatmapUserRow -Upn 'pbi5@c.com' -Name 'Pbi Five' -Category 'Power BI Activity Review' `
            -AllTags 'PBI_VIEWER_FREE' -Savings '150' -Cost '150' -Licenses 'Power BI Pro' -PbiRole 'Viewer' -PbiEvents '12')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pbi-splice')
        $html | Should -Match 'const pbiHtml = pbiActivitySection\(u\);' -Because 'the section must be computed inside showUserDetail'
        $html | Should -Match '\$\{pbiHtml\}' -Because 'the section must be concatenated into the modal template, not merely computed'
        # Position: between Assigned Licenses and Assessments, so it reads as evidence about
        # the licence rather than as part of the assessment prose.
        $tmpl = [regex]::Match($html, 'function showUserDetail\(u\)\s*\{(?s:.*?)\n\}').Value
        $iLic = $tmpl.IndexOf('Assigned Licenses')
        $iPbi = $tmpl.IndexOf('${pbiHtml}')
        $iRec = $tmpl.IndexOf('formatAssessmentField(formatAccountAssessment(u))')
        $iLic | Should -BeGreaterThan -1
        $iPbi | Should -BeGreaterThan $iLic
        $iRec | Should -BeGreaterThan $iPbi
    }
}

# ============================================================
# Spec D item D3 (owner read of a v0.9.207 card, 2026-09-03) -- the Power BI activity block
# is gated on an ENTITLEMENT fact, not on the activity axis alone.
#
# The card the owner read was a shared mailbox on Business Premium. Business Premium bundles
# no Power BI Pro, so the account holds no Power BI entitlement at all -- and the modal still
# printed "Role: no activity recorded / Events recorded: 0" under it. That pair is what EVERY
# non-holder in the tenant looks like; the block exists as evidence for the Power BI
# scenarios, all of which are about Pro/PPU holders, so on a non-holder it is noise.
#
# WHY THE CONJUNCTION AND NOT THE ENTITLEMENT ALONE: 177-PowerBiUnlicensedConsumer accuses
# exactly the population that holds no Power BI licence AND recorded events. Hiding on
# 'No' alone would delete the evidence behind that card. So the hide needs BOTH a measured
# absence and a determined 'No'.
#
# WHY 'Unknown' AND '' KEEP THE BLOCK: they are not determinations. 'Unknown' is the
# catalogue's own answer for a paid SKU it has no row for (the 274 rule -- unknown never
# lets a claim through, and here "hiding evidence" is the claim), and '' is a CSV predating
# column 104. This mirrors the 'Unmeasured' return one line above it on the activity axis.
#
# RUN UNDER NODE against the SHIPPED function lifted out of the RENDERED page, because
# "does this row paint a section" is a question only the executed early returns can answer:
# every static-literal assertion in the Describe above would pass on a gate that was written
# and never reached (the PR #116 class, and the reason the splice pins exist).
# ============================================================
Describe 'M365-Heatmap.ps1 -- Power BI block hides on a determined non-holder (spec D / D3, node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $script:d3Html = Invoke-Heatmap -Rows @(
            (New-HeatmapUserRow -Upn 'd3@c.com' -Name 'D Three' -Category 'Dormant' -AllTags 'DORMANT' -Savings '100' -Cost '100')
        ) -Folder (Join-Path $TestDrive 'd3-pbi-gate')

        # The three shipped functions the section needs, lifted by their own signatures so a
        # rename fails here loudly rather than silently exercising a stale copy.
        function script:Get-D3Js {
            param([string]$Html)
            $out = foreach ($p in @('function escHtml\(s\) \{[\s\S]*?\r?\n\}',
                                    'function pbiRoleLabel\(role\) \{[\s\S]*?\r?\n\}',
                                    'function pbiActivitySection\(u\) \{[\s\S]*?\r?\n\}')) {
                $m = [regex]::Match($Html, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered HTML" }
                $m.Value
            }
            return ($out -join "`n")
        }

        # Answers come back through a UTF-8 FILE, never a pipe: the section's markup carries
        # non-ASCII in other states and a console-code-page decode would corrupt it (the A8
        # harness's own lesson, recorded there).
        function script:Invoke-D3Section {
            param([hashtable]$User)
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-d3-$([guid]::NewGuid().ToString('N')).js")
            $res = "$tmp.json"
            $lit = ($User | ConvertTo-Json -Compress)
            $probe = @(
                "var u = $lit;",
                'var html = pbiActivitySection(u);',
                ("require('fs').writeFileSync(" + ($res | ConvertTo-Json) + ", JSON.stringify(html), 'utf8');")
            ) -join "`n"
            $js = (Get-D3Js -Html $script:d3Html) + "`n" + $probe
            try {
                [System.IO.File]::WriteAllText($tmp, $js, (New-Object System.Text.UTF8Encoding $false))
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $res)) { throw "node harness wrote no result:`n$raw" }
                return ([System.IO.File]::ReadAllText($res, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
                Remove-Item -Path $res -Force -ErrorAction SilentlyContinue
            }
        }
        function script:New-D3User {
            param([string]$Role, [string]$Events, [string]$Entitled)
            return @{ PbiRole = $Role; PbiEvents = $Events; PbiLast = ''; PbiClients = ''; PbiEntitlement = $Entitled }
        }
    }

    It 'NON-VACUITY: the harness lifted a real function that really paints a section' {
        # Without this every "returns ''" assertion below is indistinguishable from a harness
        # that silently produced nothing at all.
        $h = Invoke-D3Section -User (New-D3User -Role 'Viewer' -Events '12' -Entitled 'Yes')
        $h | Should -Not -BeNullOrEmpty
        $h | Should -BeLike '*Power BI activity*'
        $h | Should -BeLike '*view-only*'
    }

    It 'HIDES on the owner-reported shape: measured absence AND a determined non-holder' {
        (Invoke-D3Section -User (New-D3User -Role 'None' -Events '0' -Entitled 'No')) |
            Should -BeExactly '' -Because 'a measured absence on an account holding no Power BI is not evidence for anything'
    }

    It 'RENDERS for a HOLDER with the same measured absence -- that pair is 176 shelfware evidence' {
        $h = Invoke-D3Section -User (New-D3User -Role 'None' -Events '0' -Entitled 'Yes')
        $h | Should -BeLike '*no activity recorded*'
        $h | Should -BeLike '*Events recorded: 0*'
    }

    It 'RENDERS on an UNDETERMINED entitlement -- Unknown is not a reason to hide evidence' {
        # An uncatalogued paid SKU. Hiding here would suppress evidence on the strength of a
        # question nobody answered, which is the inverse of the rule this repo applies to
        # every accusing gate.
        (Invoke-D3Section -User (New-D3User -Role 'None' -Events '0' -Entitled 'Unknown')) |
            Should -BeLike '*Power BI activity*'
    }

    It 'RENDERS on a CSV that predates column 104 -- back-compat, same reasoning' {
        (Invoke-D3Section -User (New-D3User -Role 'None' -Events '0' -Entitled '')) |
            Should -BeLike '*Power BI activity*'
    }

    It 'RENDERS whenever an event was recorded, even on a determined non-holder (177 population)' {
        # This is the case that makes the gate a CONJUNCTION rather than an entitlement test:
        # 177 accuses exactly the accounts with no Power BI licence and real activity, and its
        # evidence must stay on the card.
        $h = Invoke-D3Section -User (New-D3User -Role 'Viewer' -Events '3' -Entitled 'No')
        $h | Should -BeLike '*view-only*'
        $h | Should -BeLike '*Events recorded: 3*'
    }

    It 'MUTATION: without the entitlement term the owner-reported shape paints again' {
        # Proves the added condition is load-bearing, through the same shipped chain -- and
        # that the fix is the fix rather than a coincidence of the other two returns.
        $js = Get-D3Js -Html $script:d3Html
        $broken = $js.Replace("if (role === 'None' && ev === '0' && ent === 'No') return '';", '')
        $broken | Should -Not -Be $js -Because 'the mutation must actually change the lifted source'
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-d3-mut-$([guid]::NewGuid().ToString('N')).js")
        $res = "$tmp.json"
        try {
            $probe = @(
                "var u = { PbiRole: 'None', PbiEvents: '0', PbiLast: '', PbiClients: '', PbiEntitlement: 'No' };",
                'var html = pbiActivitySection(u);',
                ("require('fs').writeFileSync(" + ($res | ConvertTo-Json) + ", JSON.stringify(html), 'utf8');")
            ) -join "`n"
            [System.IO.File]::WriteAllText($tmp, ($broken + "`n" + $probe), (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node $tmp 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "mutation harness failed (exit $LASTEXITCODE):`n$raw" }
            $h = ([System.IO.File]::ReadAllText($res, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            $h | Should -BeLike '*no activity recorded*' -Because 'the pre-D3 behaviour must be reproducible, or the gate proves nothing'
        } finally {
            Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
            Remove-Item -Path $res -Force -ErrorAction SilentlyContinue
        }
    }

    It 'MUTATION: inverting the term to !== No hides the HOLDER instead' {
        # The opposite error: a gate that hides exactly the population the block is for.
        $js = Get-D3Js -Html $script:d3Html
        $broken = $js.Replace("ent === 'No'", "ent !== 'No'")
        $broken | Should -Not -Be $js
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-d3-inv-$([guid]::NewGuid().ToString('N')).js")
        $res = "$tmp.json"
        try {
            $probe = @(
                "var u = { PbiRole: 'None', PbiEvents: '0', PbiLast: '', PbiClients: '', PbiEntitlement: 'Yes' };",
                'var html = pbiActivitySection(u);',
                ("require('fs').writeFileSync(" + ($res | ConvertTo-Json) + ", JSON.stringify(html), 'utf8');")
            ) -join "`n"
            [System.IO.File]::WriteAllText($tmp, ($broken + "`n" + $probe), (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node $tmp 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "mutation harness failed (exit $LASTEXITCODE):`n$raw" }
            $h = ([System.IO.File]::ReadAllText($res, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            $h | Should -BeExactly '' -Because 'the inverted gate must be observably wrong, which is what the Yes control above catches'
        } finally {
            Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue
            Remove-Item -Path $res -Force -ErrorAction SilentlyContinue
        }
    }

    It 'The entitlement verdict reaches the embed, and only through the explicit field list' {
        # SPLICE-PIN class: the gate can only work if the value is actually in the payload.
        # $topUsers is an EXPLICIT Select-Object list, so a projection field not named there
        # is silently dropped -- which would leave `ent` permanently '' and the gate inert.
        $rows = @(New-HeatmapUserRow -Upn 'd3b@c.com' -Name 'D Three B' -Category 'Dormant' -AllTags 'DORMANT' `
            -Savings '100' -Cost '100' -PbiRole 'None' -PbiEvents '0' -PbiEntitlement 'No')
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'd3-embed')
        $html | Should -Match '"PbiEntitlement":"No"' -Because 'the CSV value must survive the projection AND the explicit $topUsers list'
        $src = Get-Content -LiteralPath $script:scriptPath -Raw
        $src | Should -Match 'PbiRole, PbiEvents, PbiLast, PbiClients, PbiEntitlement\)' -Because 'the field must be named in the explicit embed list or it never reaches the modal'
    }
}

# ============================================================
# A8 finding 5 -- 177's compliance-cost sentence must reach the reader as a CHIP.
#
# Both dashboards pull a trailing money sentence out of the body and render it as a badge
# (extractAmount, pattern 4 for "Estimated compliance cost:"). The pattern anchors on the
# AMOUNT at the end of the body, so the card's original trailing " (Power BI Pro)" broke the
# match and the figure rendered as an ordinary bullet -- on the one card class whose whole
# point is a euro figure. A string pin in the scenario tests cannot see that: the defect
# lives in the interaction between the sentence and the shipped regex, which is exactly the
# "renderer is not inferable from source" rule.
#
# So this Describe runs the REAL chain: cleanBody and extractAmount are lifted out of the
# RENDERED page (never a copy maintained here, and never the source file -- the PR #116
# class was a here-string that emitted broken JS while every source assertion stayed green),
# and the card bodies come from the REAL scenario, invoked in a child pwsh because
# [UserContext] needs a `using module` statement this file does not carry.
Describe 'M365-Heatmap.ps1 -- 177 compliance cost renders as a chip (real JS chain, node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        $script:a8Html = Invoke-Heatmap -Rows @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Licensing Compliance Gap' -AllTags 'PBI_UNLICENSED_CONSUMER' -CompCost '145.20')
        ) -Folder (Join-Path $TestDrive 'a8-chip')

        # The two shipped functions, in the order formatRec calls them (cleanBody, then
        # extractAmount on its output). Lifted by their own signature so a rename fails here
        # loudly rather than silently checking a stale copy.
        function script:Get-A8ChipJs {
            param([string]$Html)
            $out = foreach ($p in @('function cleanBody\(s\) \{[\s\S]*?\r?\n\}',
                                    'function extractAmount\(body\) \{[\s\S]*?\r?\n\}')) {
                $m = [regex]::Match($Html, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered HTML" }
                $m.Value
            }
            return ($out -join "`n")
        }

        # 177's real Evaluate, in a clean child session: the module import order is the
        # production one (Helpers -Force + Initialize-SkuData before anything reads a price),
        # and the fixtures use the collector's own producers, so the text under test is the
        # text a run would print.
        # Every hand-off in this Describe goes through a FILE read back as UTF-8, never
        # through a pipe. Both card text and chip carry a euro sign, and a euro crossing a
        # process boundary via `| Out-String` is decoded with the console code page -- the
        # first draft of this harness turned it into '?' in the pwsh child and into three
        # mojibake characters coming back from node, which made the real cards look like they
        # had lost their chip. A harness that corrupts its own input reports a defect that
        # is not there, which is the mirror image of the vacuous guard.
        function script:Get-A8CardText {
            $repo = (Resolve-Path "$PSScriptRoot\..").Path
            $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-a8-card-$([guid]::NewGuid().ToString('N')).ps1")
            $childOut = "$child.json"
            # The `using module` path is QUOTED (CodeRabbit PR #244): __REPO__ is replaced with
            # an absolute path at runtime, so on a clone directory containing a space the bare
            # form is a PARSE error -- the child would exit non-zero and this whole Describe
            # would report a harness failure dressed up as a finding. The Import-Module lines
            # below were already quoted; this was the one exposed statement.
            $body = @'
using module '__REPO__\modules\Classes.psm1'
$ErrorActionPreference = 'Stop'
Import-Module "__REPO__\modules\Helpers.psm1" -Force -DisableNameChecking
Import-Module "__REPO__\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
Import-Module "__REPO__\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
Initialize-SkuData -ScriptRoot '__REPO__' | Out-Null
$s = @(Import-Scenarios -Path "__REPO__\scenarios" | Where-Object { $_.Tag -eq 'PBI_UNLICENSED_CONSUMER' })
$ctx = [UserContext]::new()
$ctx.UPN = 'a@c.com'; $ctx.SkuList = @('SPE_E3'); $ctx.IsLicensed = $true
$ctx.IsAccountEnabled = $true; $ctx.AnnualCost = 400; $ctx.LastLicenseChange = ''
$ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
function New-A8Ws { param($Name, [switch]$Ppu)
    @{ Name = $Name; CapacityId = 'cap-1'; Sku = $(if ($Ppu) { 'PPU' } else { 'Pro' }); CapacityState = 'Active'
       AllowsFreeViewers = $false; IsPpu = [bool]$Ppu; IsTrial = $false; IsUnresolvedCapacity = $false
       Type = 'Workspace'; IsShared = $true } }
function New-A8Row { param($W) [pscustomobject]@{ UserId = 'a@c.com'; Activity = 'ViewReport'; WorkspaceId = $W } }
$out = [ordered]@{}
foreach ($shape in @(@{ K = 'pro'; Id = 'ws-shared'; W = (New-A8Ws 'Finance Reporting') },
                     @{ K = 'ppu'; Id = 'ws-ppu';    W = (New-A8Ws 'Sales PPU' -Ppu) })) {
    $t = @{ AvailableData = @('PbiActivityData'); Lookups = @{}; ReportPeriod = 'D90'
            PbiActivityProfile = (ConvertTo-PbiUserProfile -Rows @((New-A8Row $shape.Id)))
            PbiWorkspaceMap = @{ $shape.Id = $shape.W }
            PbiActivityWindowDays = 27; PbiActivityLoaded = $true; PbiActivityComplete = $true
            HasQualifyingPbiCapacity = $false }
    $r = @(Invoke-Scenarios -Scenarios $s -Context $ctx -TenantContext $t)
    if ($r.Count -ne 1) { throw "shape $($shape.K) produced $($r.Count) recommendations" }
    $out[$shape.K] = @{ Text = $r[0].Text; Cost = [double]$r[0].ComplianceCost }
}
[System.IO.File]::WriteAllText('__OUT__', ($out | ConvertTo-Json -Compress -Depth 5), (New-Object System.Text.UTF8Encoding $false))
'@
            $body = $body.Replace('__REPO__', $repo).Replace('__OUT__', $childOut)
            try {
                [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
                $raw = (& pwsh -NoProfile -File $child 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "card-text child failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $childOut)) { throw "card-text child wrote no JSON:`n$raw" }
                return ([System.IO.File]::ReadAllText($childOut, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -Path $child -Force -ErrorAction SilentlyContinue
                Remove-Item -Path $childOut -Force -ErrorAction SilentlyContinue
            }
        }

        $script:a8Cards = Get-A8CardText

        # The card text reaches node as a JSON string literal and the answer comes back
        # through a UTF-8 file, so a euro sign and a comma decimal separator survive the
        # round trip byte for byte.
        function script:Get-A8Chip {
            param([string]$Text)
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-a8-chip-$([guid]::NewGuid().ToString('N')).js")
            $res = "$tmp.json"
            $lit = ($Text | ConvertTo-Json)
            $probe = @(
                "var t = $lit;",
                'var r = extractAmount(cleanBody(t));',
                ("require('fs').writeFileSync(" + ($res | ConvertTo-Json) + ", JSON.stringify([r.amount, r.body]), 'utf8');")
            ) -join "`n"
            $js = (Get-A8ChipJs -Html $script:a8Html) + "`n" + $probe
            try {
                [System.IO.File]::WriteAllText($tmp, $js, (New-Object System.Text.UTF8Encoding $false))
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

    It 'Lifts the two shipped functions and they really run' {
        # NON-VACUITY: the harness must be able to find a chip at all, or every assertion
        # below would pass on a silently broken lift.
        $eur = [char]0x20AC
        $probe = Get-A8Chip -Text "A fact. Estimated compliance cost: $eur$('145.20')/yr."
        $probe[0] | Should -BeExactly "Estimated compliance cost: $eur$('145.20')/yr"
    }

    It 'The Power BI Pro card chips its compliance cost, and the chip leaves the body' {
        $parsed = Get-A8Chip -Text $script:a8Cards.pro.Text
        $parsed[0] | Should -Not -BeNullOrEmpty -Because "the shipped extractAmount found no amount in: $($script:a8Cards.pro.Text)"
        $parsed[0] | Should -BeLike 'Estimated compliance cost: *'
        # The figure in the chip IS the booked ComplianceCost, not some other number.
        $parsed[0] | Should -BeLike "*$($script:a8Cards.pro.Cost.ToString('N2', [cultureinfo]::InvariantCulture))*"
        $parsed[1] | Should -Not -BeLike '*Estimated compliance cost*' -Because 'the money sentence must leave the body once it is chipped'
        # The licence being bought is still named -- by the remedy sentence, which stays.
        $parsed[1] | Should -BeLike '*Consider assigning a Power BI Pro license*'
    }

    It 'The Premium Per User card chips its compliance cost too, at the figure of the Premium Per User remedy' {
        $parsed = Get-A8Chip -Text $script:a8Cards.ppu.Text
        $parsed[0] | Should -Not -BeNullOrEmpty -Because "the shipped extractAmount found no amount in: $($script:a8Cards.ppu.Text)"
        $parsed[0] | Should -BeLike 'Estimated compliance cost: *'
        $parsed[0] | Should -BeLike "*$($script:a8Cards.ppu.Cost.ToString('N2', [cultureinfo]::InvariantCulture))*"
        $script:a8Cards.ppu.Cost | Should -BeGreaterThan $script:a8Cards.pro.Cost -Because 'PPU costs more than Pro, or this test is not about two different figures'
        $parsed[1] | Should -BeLike '*Consider assigning a Power BI Pro license and the Premium Per User add-on*'
    }

    It 'MUTATION: the trailing licence parenthetical this PR removed really did kill the chip' {
        # The defect, reproduced through the same shipped chain -- so the fix is proven to be
        # the fix rather than a coincidence.
        foreach ($shape in @($script:a8Cards.pro, $script:a8Cards.ppu)) {
            $broken = $shape.Text -replace '/yr\.$', '/yr (Power BI Pro).'
            $broken | Should -Not -Be $shape.Text -Because 'the mutation must actually change the text'
            $parsed = Get-A8Chip -Text $broken
            $parsed[0] | Should -BeNullOrEmpty -Because "a trailing parenthetical must break pattern 4: $broken"
        }
    }

    It 'The remediation dashboard carries the identical extractAmount pattern set' {
        # The two copies are KEEP-IN-SYNC by hand, and 177's card is rendered by both. Pinned
        # on the shipped SOURCE of the sibling script, since rendering it needs a full plan.
        $rp = Get-Content "$PSScriptRoot\..\postprocess\M365-RemediationPlan.ps1" -Raw
        $mine = [regex]::Match((Get-Content $script:scriptPath -Raw), 'function extractAmount\(body\) \{[\s\S]*?\r?\n\}').Value
        $theirs = [regex]::Match($rp, 'function extractAmount\(body\) \{[\s\S]*?\r?\n\}').Value
        $mine | Should -Not -BeNullOrEmpty
        $theirs | Should -BeExactly $mine -Because 'a chip that works on one dashboard and not the other is the drift this pin exists to catch'
    }
}

# ================================================================
# Teams Rooms Pro to Basic: the tile and the headline term (owner decision 2026-10-11)
# ================================================================
# The exec summary's TENANT RIGHT-SIZING TOTAL row is the one Tenant row the dashboard reads. Its amount is a term of the
# Potential Annual Savings KPI beside the unassigned pool (the exec summary, the remediation plan and this KPI must agree
# on the headline) and the amount of a Tier 2 tile. The descriptive "Teams Rooms: N of M Pro ..." row supplies only the
# room count: the two rows are given DIFFERENT amounts here, so a tile or KPI that read the wrong row cannot pass.
Describe 'M365-Heatmap.ps1 -- Teams Rooms Pro to Basic tile and headline term (2026-10-11)' {

    BeforeAll {
        function script:Get-RmTiles {
            param([string]$Html)
            $m = [regex]::Match($Html, 'const TILES\s*=\s*(\[.*?\]);')
            $m.Success | Should -BeTrue
            return @($m.Groups[1].Value | ConvertFrom-Json)
        }
        # The KPI headline as whole euros, whatever the host culture's grouping separator is.
        function script:Get-RmKpi {
            param([string]$Html)
            $m = [regex]::Match($Html, 'Potential Annual Savings</div>\s*<div class="value">&euro;([^/<]+)/yr</div>')
            $m.Success | Should -BeTrue
            return [int]($m.Groups[1].Value -replace '\D', '')
        }
        # The tooltip's printed parts: per-user, pool and (only when the tenant has one) Rooms.
        function script:Get-RmTooltip {
            param([string]$Html)
            $m = [regex]::Match($Html, 'Per-user savings: &euro;([^ ]+) \+ Unassigned licenses: &euro;([^ &]+)(?: \+ Teams Rooms Pro to Basic: &euro;([^&]+))?&#10;')
            $m.Success | Should -BeTrue
            return @{
                PerUser = [int]($m.Groups[1].Value -replace '\D', '')
                Pool    = [int]($m.Groups[2].Value -replace '\D', '')
                Rooms   = if ($m.Groups[3].Success) { [int]($m.Groups[3].Value -replace '\D', '') } else { $null }
            }
        }
        function script:Invoke-RmHeatmap {
            param([string]$Name, [array]$Extra = @())
            $rows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '400' -Cost '500')
            $summary = @(
                [PSCustomObject]@{ Tier = 'Overview'; Category = 'Total Annual M365 Spend'; Users = '1'; 'Annual Amount (EUR)' = '5000.00'; 'Pct of Spend' = '100.0%' }
                [PSCustomObject]@{ Tier = 'Pool'; Category = 'Microsoft 365 E3 (5/100 unassigned)'; Users = '5'; 'Annual Amount (EUR)' = '1986.00'; 'Pct of Spend' = '' }
            ) + $Extra
            return (Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive $Name) -SummaryRows $summary)
        }
        # The rows the REAL Build-ExecutiveSummary writes for a tenant with three Teams Rooms Pro rooms and 20 spare E3 seats,
        # produced in a clean child session (invariant culture, so every amount is one string) and read back as CSV text.
        # The two row names the heatmap keys on are the contract between the two files: this is the only place they meet.
        function script:Get-RmRealSummaryRows {
            $repo = (Resolve-Path "$PSScriptRoot\..").Path
            $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-rm-rows-$([guid]::NewGuid().ToString('N')).ps1")
            $csvOut = "$child.csv"
            $body = @'
$ErrorActionPreference = 'Stop'
[System.Threading.Thread]::CurrentThread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture
Import-Module "__REPO__\modules\Helpers.psm1" -Force -DisableNameChecking
Import-Module "__REPO__\modules\SummaryEngine.psm1" -Force -DisableNameChecking
$null = Initialize-SkuData -ScriptRoot '__REPO__' -WarningAction SilentlyContinue 6> $null
$row = [PSCustomObject]@{
    'User Principal Name' = 'dormant@contoso.com'; 'Assessment Category' = 'Dormant'; 'Annual License Cost (EUR)' = [decimal]420
    'Estimated Annual Savings (EUR)' = [decimal]420; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Assessment' = ''
    'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
    'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''; 'All Tags' = 'DORMANT'
    'Assessment Tier' = '1'  # the subtotals read the row's tier (2026-11-08); a money row without one is refused
}
function New-Sku($part, $enabled, $consumed) {
    [PSCustomObject]@{ SkuPartNumber = $part; ConsumedUnits = $consumed; CapabilityStatus = 'Enabled'; AppliesTo = 'User'
        PrepaidUnits = [PSCustomObject]@{ Enabled = $enabled; Warning = 0; Suspended = 0 } }
}
$e3Paid = @{ Status = 'Enabled'; IsTrial = $false; TotalLicenses = 100; TrialLicenses = 0; PaidLicenses = 100; UnclassifiedSubscriptions = 0; ListComplete = $true }
$sum = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{ LkpSubscription = @{ SPE_E3 = $e3Paid } } -SubscribedSkus @((New-Sku 'SPE_E3' 100 80), (New-Sku 'Microsoft_Teams_Rooms_Pro' 3 3))
(ConvertTo-CsvSafeRows -Rows $sum) | Export-Csv -Path '__OUT__' -NoTypeInformation -Encoding utf8BOM
'@
            $body = $body.Replace('__REPO__', $repo).Replace('__OUT__', $csvOut)
            try {
                [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
                $raw = (& pwsh -NoProfile -File $child 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "summary child failed (exit $LASTEXITCODE):`n$raw" }
                if (-not (Test-Path $csvOut)) { throw "summary child wrote no CSV:`n$raw" }
                return @(Import-Csv -Path $csvOut -Encoding UTF8)
            } finally {
                Remove-Item -Path $child -Force -ErrorAction SilentlyContinue
                Remove-Item -Path $csvOut -Force -ErrorAction SilentlyContinue
            }
        }
        function script:New-RmDescRow {
            param([string]$Amount = '999.99', [string]$Users = '3')
            [PSCustomObject]@{ Tier = 'Tenant'; Category = "Teams Rooms: $Users of $Users Pro can use free Basic (0/25 Basic slots used)"; Users = $Users; 'Annual Amount (EUR)' = $Amount; 'Pct of Spend' = '' }
        }
        function script:New-RmTotalRow {
            param([string]$Amount = '1249.20')
            [PSCustomObject]@{ Tier = 'Tenant'; Category = 'TENANT RIGHT-SIZING TOTAL'; Users = ''; 'Annual Amount (EUR)' = $Amount; 'Pct of Spend' = '25.0%' }
        }

        $script:rmWithHtml    = Invoke-RmHeatmap -Name 'rm-with' -Extra @((New-RmDescRow), (New-RmTotalRow))
        $script:rmWithoutHtml = Invoke-RmHeatmap -Name 'rm-without'
    }

    It 'adds a Tier 2 tile from the total row: the room count from the descriptive row, whole euros from the TOTAL row (the descriptive row says 999.99 here)' {
        $tile = @(Get-RmTiles $script:rmWithHtml | Where-Object { $_.label -eq 'Teams Rooms Pro to Basic' })
        $tile.Count | Should -Be 1
        $tile[0].desc | Should -Be 'Pro rooms that can use the free Basic licence'
        $tile[0].color | Should -Be '#ffd166'
        $tile[0].tier | Should -Be 2
        $tile[0].users | Should -Be 3 -Because 'the room count is the descriptive row''s Users cell'
        $tile[0].savings | Should -Be 1249 -Because 'the tile reads the TOTAL row (1249.20), never the descriptive row (999.99 here)'
        $tile[0].advisory | Should -BeFalse
        $tile[0].countOnly | Should -BeFalse
        $tile[0].key | Should -BeNullOrEmpty
        @($tile[0].tags).Count | Should -Be 0
    }

    It 'places the tile directly after the unassigned-licenses tile' {
        $tiles = Get-RmTiles $script:rmWithHtml
        $tiles[0].label | Should -Be 'Unassigned Licenses'
        $tiles[1].label | Should -Be 'Teams Rooms Pro to Basic'
    }

    It 'the Potential Annual Savings KPI is user rows + unassigned pool + Rooms, and its tooltip prints the three parts that sum to it' {
        # 400 + 1986.00 + 1249.20 = 3635.20, shown as 3635 whole euros.
        Get-RmKpi $script:rmWithHtml | Should -Be 3635
        $tip = Get-RmTooltip $script:rmWithHtml
        $tip.PerUser | Should -Be 400 -Because 'the per-user part is the headline minus the other two, so the Rooms term is never folded into it'
        $tip.Pool | Should -Be 1986
        $tip.Rooms | Should -Be 1249
        ($tip.PerUser + $tip.Pool + $tip.Rooms) | Should -Be (Get-RmKpi $script:rmWithHtml)
        $script:rmWithHtml | Should -Match '<div class="sub">72\.7% of annual spend</div>' -Because 'the percentage uses the Rooms-inclusive headline: 3635.20 / 5000.00'
    }

    It 'CONTROL: without the Tenant rows there is no tile, no tooltip term and the KPI is the user rows plus the pool' {
        @(Get-RmTiles $script:rmWithoutHtml | Where-Object { $_.label -eq 'Teams Rooms Pro to Basic' }).Count | Should -Be 0
        Get-RmKpi $script:rmWithoutHtml | Should -Be 2386 -Because '400 + 1986'
        $tip = Get-RmTooltip $script:rmWithoutHtml
        $tip.Rooms | Should -BeNullOrEmpty
        $tip.PerUser | Should -Be 400
        $script:rmWithoutHtml | Should -Not -Match '"label":"Teams Rooms Pro to Basic"' -Because 'no tile in the embedded data'
        $script:rmWithoutHtml | Should -Not -Match 'Teams Rooms Pro to Basic: &euro;' -Because 'no tooltip term'
    }

    It 'a descriptive row alone (a tenant whose Pro rooms have no price, blank amount) adds no tile and no KPI term' {
        $html = Invoke-RmHeatmap -Name 'rm-desc-only' -Extra @((New-RmDescRow -Amount ''))
        @(Get-RmTiles $html | Where-Object { $_.label -eq 'Teams Rooms Pro to Basic' }).Count | Should -Be 0
        Get-RmKpi $html | Should -Be 2386
    }

    It 'a total row of 0 adds no tile and no KPI term' {
        $html = Invoke-RmHeatmap -Name 'rm-zero-total' -Extra @((New-RmDescRow), (New-RmTotalRow -Amount '0.00'))
        @(Get-RmTiles $html | Where-Object { $_.label -eq 'Teams Rooms Pro to Basic' }).Count | Should -Be 0
        Get-RmKpi $html | Should -Be 2386
    }

    It 'a European-format amount is read as money, not as thousands (Parse-Decimal, never a bare cast)' {
        $html = Invoke-RmHeatmap -Name 'rm-eu' -Extra @((New-RmDescRow), (New-RmTotalRow -Amount '1.249,20'))
        (Get-RmTiles $html | Where-Object { $_.label -eq 'Teams Rooms Pro to Basic' }).savings | Should -Be 1249
        Get-RmKpi $html | Should -Be 3635
    }

    It 'clicking the Rooms tile opens nothing: only the pool tile opens the pool modal, and a tag tile still opens its modal (node)' -Skip:(-not $script:hasNode) {
        $m = [regex]::Match($script:rmWithHtml, 'function clickTile\(idx\) \{[\s\S]*?\r?\n\}')
        $m.Success | Should -BeTrue -Because 'the shipped function must be liftable out of the rendered page'
        $probe = @"
var calls = [];
function showPoolModal() { calls.push('pool'); }
function showTileModal(i) { calls.push('tile' + i); }
var activeTileIdx = 0;
var TILES = [
  { label: 'Unassigned Licenses', key: '', tags: [], users: 2, savings: 10 },
  { label: 'Teams Rooms Pro to Basic', key: '', tags: [], users: 3, savings: 1249 },
  { label: 'Dormant Accounts', key: 'Dormant', tags: ['DORMANT'], users: 1, savings: 400 }
];
$($m.Value)
clickTile(0); clickTile(1); clickTile(2);
console.log(JSON.stringify({ calls: calls, active: activeTileIdx }));
"@
        $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-rm-click-$([guid]::NewGuid().ToString('N')).js")
        try {
            [System.IO.File]::WriteAllText($tmp, $probe, (New-Object System.Text.UTF8Encoding $false))
            $raw = (& node $tmp 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
        } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
        $r = $raw.Trim() | ConvertFrom-Json
        @($r.calls) | Should -Be @('pool', 'tile2') -Because 'the pool tile opens the pool modal, the Rooms tile opens nothing, the Dormant tile opens its tile modal'
    }

    It 'agrees with the REAL executive summary: the rows Build-ExecutiveSummary writes for three Pro rooms give the tile and the KPI term' {
        $real = @(Get-RmRealSummaryRows)
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $total = @($real | Where-Object { $_.Tier -eq 'Tenant' -and $_.Category -eq 'TENANT RIGHT-SIZING TOTAL' })
        $total.Count | Should -Be 1 -Because 'non-vacuity: the real summary carries the total row this dashboard reads'
        $roomsAmount = [decimal]::Parse($total[0].'Annual Amount (EUR)', $inv)
        $roomsAmount | Should -Be (1249.2d)
        $poolAmount = (ConvertTo-StableDecimal (@($real | Where-Object { $_.Tier -eq 'Pool' -and $_.Category -notmatch 'TOTAL' } | ForEach-Object { [decimal]::Parse($_.'Annual Amount (EUR)', $inv) } | Measure-Object -Sum).Sum))
        $poolAmount | Should -BeGreaterThan 0 -Because 'non-vacuity: the real summary has a pool'
        $userRows = @(New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Dormant' -AllTags 'DORMANT' -Savings '400' -Cost '500')
        $html = Invoke-Heatmap -Rows $userRows -Folder (Join-Path $TestDrive 'rm-real') -SummaryRows $real
        $tile = @(Get-RmTiles $html | Where-Object { $_.label -eq 'Teams Rooms Pro to Basic' })
        $tile.Count | Should -Be 1 -Because 'the heatmap must find the total row the summary writes'
        $tile[0].users | Should -Be 3 -Because 'and the room count on the descriptive row the summary writes'
        $tile[0].savings | Should -Be 1249
        Get-RmKpi $html | Should -Be ([int][math]::Round(400 + $poolAmount + $roomsAmount, 0))
    }
}

# ================================================================
# The Copilot audit-log fields on the dashboard (audit-log PR 3, Task 6)
# ================================================================
# The dashboard follows ONE tenant-wide state, read from the executive summary's state row (Tier 'Copilot', Category 'Copilot audit log:
# measured <window>' / 'observed (period incomplete)' / 'observed (coverage not confirmed)'). SummaryEngine writes that row only OUTSIDE the
# Unread state, so an ABSENT row is the Unread case (an older run included) and so is a row the reader cannot parse (it fails closed). The rows
# here are built BY HAND with those exact strings; the pair through the real Build-ExecutiveSummary comes with the summary task.
#   * Unread (review finding R1): the user CSV keeps an unconfirmed family's positives (audit-log PR 1's contract), yet NOTHING of it reaches the
#     page: no field in CP_HOLDERS, no key in COPILOT_ROI, no column in a gap modal, no block in the holder detail, nothing in the hero.
#   * Observed: the five fields are embedded and shown under "Audit log", NO median is computed and the hero says why.
#   * Measured: the same, plus the median of interactions per active holder, over the executive summary's population (N1) and the verified
#     day counts (R4), computed in PowerShell.
#   * The gap modals scope their claim to the usage report and say "not reported" when that report never downloaded (R3, Q1), and the page's
#     availability flag recognises the unmeasured WATCHLIST card as well as the RECLAIM one (T1): those rows are built through the REAL scenario
#     100 and Build-UserRow in a child session, because a planted literal in a fabricated assessment proves nothing about the card a run writes.
# Every modal and the hero are RUN in node, lifted out of the rendered page by signature. A static literal passes when a value is computed and
# never spliced in (the PR #116 class), so the splice pins sit beside the executed proofs.
Describe 'M365-Heatmap.ps1 -- the Copilot audit-log state, the gated holder fields, the median, the gap modals and the availability flag (audit-log PR 3, Task 6)' {

    BeforeAll {
        $script:caHolderKeys = @('CpInteractions', 'CpDays', 'CpHosts', 'CpGrounded', 'CpPrompts')
        $script:caRoiKeys = @('auditState', 'auditReason', 'auditWindow', 'medianInteractions', 'medianExcluded')
        $script:caPageNo = 0

        # A Copilot holder: the standard fixture row plus (unless -NoColumns) the five audit columns audit-log PR 1 writes, as the text a CSV carries.
        function script:New-CaHolder {
            param(
                [string]$Upn, [string]$Name, [string]$AllTags = 'COPILOT_WATCHLIST', [string]$Category = 'Copilot At Risk',
                [string]$Interactions = '', [string]$Days = '', [string]$Hosts = '', [string]$Grounded = '', [string]$Prompts = '',
                [string]$Licenses = 'SPE_E3; Microsoft_365_Copilot', [string]$CopilotApps = '', [switch]$NoColumns
            )
            $row = New-HeatmapUserRow -Upn $Upn -Name $Name -Category $Category -AllTags $AllTags -Licenses $Licenses -CopilotApps $CopilotApps
            if (-not $NoColumns) {
                foreach ($pair in @(@('Copilot Interactions', $Interactions), @('Copilot Prompts', $Prompts), @('Copilot Days Active', $Days), @('Copilot Hosts', $Hosts), @('Copilot Grounded Interactions', $Grounded))) {
                    $row | Add-Member -NotePropertyName $pair[0] -NotePropertyValue $pair[1]
                }
            }
            return $row
        }
        function script:New-CaStateRow {
            param([string]$Category, [string]$Tier = 'Copilot')
            [PSCustomObject]@{ Tier = $Tier; Category = $Category; Users = ''; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
        }
        # The executive summary: a holders row, the state row when one is asked for, and any extra rows.
        function script:New-CaSummary {
            param([string]$StateCategory = '', [object[]]$Extra = @(), [string]$StateTier = 'Copilot')
            $summary = [System.Collections.Generic.List[object]]::new()
            $summary.Add([PSCustomObject]@{ Tier = 'Copilot'; Category = 'Total Copilot Holders'; Users = '3'; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' })
            if ($StateCategory) { $summary.Add((New-CaStateRow -Category $StateCategory -Tier $StateTier)) }
            foreach ($extraRow in $Extra) { $summary.Add($extraRow) }
            return , @($summary)
        }
        function script:Invoke-CaPage {
            param([array]$Rows, [string]$State = '', [object[]]$Extra = @(), [switch]$NoSummary, [string]$StateTier = 'Copilot')
            $script:caPageNo++
            $folder = Join-Path $TestDrive ("ca-page-$($script:caPageNo)")
            if ($NoSummary) { return (Invoke-Heatmap -Rows $Rows -Folder $folder) }
            return (Invoke-Heatmap -Rows $Rows -Folder $folder -SummaryRows (New-CaSummary -StateCategory $State -Extra $Extra -StateTier $StateTier))
        }
        # One const line of the page, as text and as the objects the browser would read.
        function script:Get-CaConst {
            param([string]$Html, [string]$Name)
            foreach ($line in ($Html -split "`r?`n")) {
                if ($line -match ('^const ' + $Name + '\s*=\s*(.*);\s*$')) { return $Matches[1] }
            }
            throw "no const $Name line in the page"
        }
        function script:Get-CaRoi { param([string]$Html) return (Get-CaConst -Html $Html -Name 'COPILOT_ROI') | ConvertFrom-Json }
        function script:Get-CaHolders { param([string]$Html) return @((Get-CaConst -Html $Html -Name 'CP_HOLDERS') | ConvertFrom-Json) }
        # The const as ONE comparable text: every property in its order, the nested per-app table with its keys SORTED (a hashtable's order is the
        # process's, so two runs of the same page differ there on master too).
        function script:Get-CaRoiKey {
            param($Roi)
            $parts = foreach ($property in $Roi.PSObject.Properties) {
                if ($property.Name -eq 'apps') { 'apps=' + (($property.Value.PSObject.Properties | Sort-Object Name | ForEach-Object { "$($_.Name):$($_.Value)" }) -join ',') }
                else { "$($property.Name)=$($property.Value)" }
            }
            return ($parts -join '|')
        }

        # ---- node ----
        function script:Get-CaLifted {
            param([string]$Html, [string[]]$Patterns)
            $lifted = foreach ($pattern in $Patterns) {
                $found = [regex]::Match($Html, $pattern)
                if (-not $found.Success) { throw "could not lift '$pattern' out of the rendered page" }
                $found.Value
            }
            return ($lifted -join "`n")
        }
        # Runs ONE child process under a HARD timeout (the file's older harnesses have none): stdout and stderr go to files, the whole process tree is
        # killed when the time is up, and the test then fails with a message that names what hung. Returns the exit code and the output text.
        function script:Invoke-CaProcess {
            param([string]$FilePath, [string[]]$Arguments, [int]$TimeoutSec, [string]$What)
            $stdout = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-ca-proc-$([guid]::NewGuid().ToString('N')).out")
            $stderr = "$stdout.err"
            try {
                $quoted = @($Arguments | ForEach-Object { if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ } })
                $proc = Start-Process -FilePath $FilePath -ArgumentList $quoted -PassThru -NoNewWindow -RedirectStandardOutput $stdout -RedirectStandardError $stderr
                if (-not $proc.WaitForExit($TimeoutSec * 1000)) {
                    & taskkill /PID $proc.Id /T /F 2>&1 | Out-Null
                    throw "$What timed out after $TimeoutSec seconds and was killed"
                }
                $text = ''
                foreach ($stream in @($stdout, $stderr)) { if (Test-Path -LiteralPath $stream) { $text += [System.IO.File]::ReadAllText($stream) } }
                return @{ ExitCode = $proc.ExitCode; Output = $text }
            } finally {
                Remove-Item -LiteralPath $stdout, $stderr -Force -ErrorAction SilentlyContinue
            }
        }
        function script:Invoke-CaNode {
            param([string]$Prelude, [string]$Expression)
            $result = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-ca-render-$([guid]::NewGuid().ToString('N')).json")
            $jsFile = [System.IO.Path]::ChangeExtension($result, '.js')
            $js = $Prelude + "`n" + "require('fs').writeFileSync(" + ($result | ConvertTo-Json) + ', JSON.stringify(' + $Expression + "), 'utf8');"
            try {
                [System.IO.File]::WriteAllText($jsFile, $js, (New-Object System.Text.UTF8Encoding $false))
                $run = Invoke-CaProcess -FilePath 'node' -Arguments @($jsFile) -TimeoutSec 60 -What 'the node harness'
                if ($run.ExitCode -ne 0) { throw "node harness failed (exit $($run.ExitCode)):`n$($run.Output)" }
                if (-not (Test-Path $result)) { throw "node harness wrote no result:`n$($run.Output)" }
                return ([System.IO.File]::ReadAllText($result, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally {
                Remove-Item -LiteralPath $jsFile, $result -Force -ErrorAction SilentlyContinue
            }
        }
        # The page's own holder gap modal and holder detail: every function and const lifted out of the rendered page; the only stubs are the DOM
        # (three boxes) and showUserDetail (the page's own is a long chain of renderers this file does not need: the stub draws the name only).
        # -Consts replaces the page's own COPILOT_ROI / CP_HOLDERS / USERS lines with hand-written ones (a holder whose values the page's embed could never carry).
        function script:Get-CaModalPrelude {
            param([string]$Html, [string]$Consts = '')
            $constPatterns = if ($Consts) { @() } else { @(
                    '(?m)^const COPILOT_ROI = .*;[ \t]*\r?$',
                    '(?m)^const CP_HOLDERS\s*=.*;[ \t]*\r?$',
                    '(?m)^const USERS\s*=.*;[ \t]*\r?$') }
            $lifted = Get-CaLifted -Html $Html -Patterns ($constPatterns + @(
                '(?m)^const COPILOT_PERIOD_LABEL = .*;[ \t]*\r?$',
                'function escHtml\(s\) \{[\s\S]*?\r?\n\}',
                'function admBadge\(level\) \{[\s\S]*?\r?\n\}',
                'function clearBackState\(\) \{[\s\S]*?\r?\n\}',
                'function copilotAuditShown\(\) \{[\s\S]*?\r?\n\}',
                'function copilotAuditCell\(v\) \{[\s\S]*?\r?\n\}',
                'function copilotAuditHostsView\(h\) \{[\s\S]*?\r?\n\}',
                'function copilotAuditHostsCell\(h\) \{[\s\S]*?\r?\n\}',
                'function copilotAuditDetailHtml\(h\) \{[\s\S]*?\r?\n\}',
                'function showCopilotAppGap\(appName\) \{[\s\S]*?\r?\n\}',
                'function showCopilotUserDetail\(upn\) \{[\s\S]*?\r?\n\}'))
            # insertAdjacentHTML is the one DOM method besides innerHTML the page's detail uses: the stub appends at 'beforeend' and refuses any other position.
            return @(
                $lifted,
                $Consts,
                'const modalBox = { style: {}, dataset: {} };',
                'const modalContent = { innerHTML: "", insertAdjacentHTML: function (position, markup) { if (position !== "beforeend") { throw new Error("unexpected position " + position); } this.innerHTML += markup; } };',
                'const modalOverlay = { classList: { add: function () {} } };',
                'const document = { getElementById: function (id) { return id === "modal-box" ? modalBox : (id === "modal-content" ? modalContent : modalOverlay); } };',
                'function showUserDetail(u) { modalContent.innerHTML = "<h2>" + escHtml(u.Name || u.UPN) + "</h2>"; }') -join "`n"
        }
        function script:Invoke-CaModal {
            param([string]$Html, [string]$App = 'Word', [string]$Consts = '')
            return (Invoke-CaNode -Prelude ((Get-CaModalPrelude -Html $Html -Consts $Consts) + "`n" + "showCopilotAppGap('$App');") -Expression '{ html: modalContent.innerHTML }').html
        }
        function script:Invoke-CaDetail {
            param([string]$Html, [string]$Upn, [string]$Consts = '')
            return (Invoke-CaNode -Prelude ((Get-CaModalPrelude -Html $Html -Consts $Consts) + "`n" + "showCopilotUserDetail('$Upn');") -Expression '{ html: modalContent.innerHTML }').html
        }
        # The page's own hero renderer over the page's own COPILOT_ROI; the trend is the page's too (empty without a trend CSV, so the trend KPIs are not drawn).
        function script:Invoke-CaHero {
            param([string]$Html)
            $lifted = Get-CaLifted -Html $Html -Patterns @(
                '(?m)^const COPILOT_ROI = .*;[ \t]*\r?$',
                '(?m)^const COPILOT_TREND = .*;[ \t]*\r?$',
                '(?m)^const COPILOT_PERIOD_LABEL = .*;[ \t]*\r?$',
                'function fmtEur\(v\) \{[^\r\n]*\}',
                'function escHtml\(s\) \{[\s\S]*?\r?\n\}',
                'function trendAvg\(vals\) \{[\s\S]*?\r?\n\}',
                'function trendRolling7\(vals\) \{[\s\S]*?\r?\n\}',
                'function trendFmt1\(v\) \{[\s\S]*?\r?\n\}',
                'function copilotTrendStats\(\) \{[\s\S]*?\r?\n\}',
                'function renderCopilotHero\(\) \{[\s\S]*?\r?\n\}')
            $prelude = @(
                $lifted,
                'const heroBox = { innerHTML: "" };',
                'const document = { getElementById: function (id) { return id === "copilot-hero-section" ? heroBox : null; } };',
                'renderCopilotHero();') -join "`n"
            return (Invoke-CaNode -Prelude $prelude -Expression '{ html: heroBox.innerHTML }').html
        }
        # The modal's pieces: heading, subtitle, header cells (text) and body rows (cells with their attributes, markup and text).
        function script:Get-CaModalParts {
            param([string]$Markup)
            $heading = [regex]::Match($Markup, '<h2[^>]*>(.*?)</h2>', 'Singleline').Groups[1].Value
            $subtitle = [regex]::Match($Markup, '<div style="color:var\(--text-secondary\);font-size:13px;margin-bottom:16px">(.*?)</div>', 'Singleline').Groups[1].Value
            $headers = @([regex]::Matches($Markup, '<th(?:\s[^>]*)?>(.*?)</th>', 'Singleline') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) })
            $bodyRows = @([regex]::Matches($Markup, '<tr style="border-bottom:1px solid var\(--overlay-row\);[^"]*"[^>]*>(.*?)</tr>', 'Singleline') | ForEach-Object {
                $cells = @([regex]::Matches($_.Groups[1].Value, '<td([^>]*)>(.*?)</td>', 'Singleline') | ForEach-Object {
                    [pscustomobject]@{ Attrs = $_.Groups[1].Value; Html = $_.Groups[2].Value; Text = ([System.Net.WebUtility]::HtmlDecode(($_.Groups[2].Value -replace '<[^>]+>', '').Trim())) }
                })
                , $cells
            })
            return [pscustomobject]@{ Heading = [System.Net.WebUtility]::HtmlDecode($heading); Subtitle = [System.Net.WebUtility]::HtmlDecode($subtitle); Headers = $headers; Rows = $bodyRows }
        }
        # The page's own Provisioned vs Used matrix: renderCapMatrix and everything it calls that decides a cell (capCellUser, CAP_KEYS, the rank and the
        # savings colours) lifted out of the rendered page and run over the page's own CAP_USERS. The only stubs are the DOM (two boxes) and the two
        # category renderers, which draw the last column and read no flag. Returns the table body's markup.
        function script:Invoke-CaMatrix {
            param([string]$Html)
            $lifted = Get-CaLifted -Html $Html -Patterns @(
                '(?m)^const CAP_USERS = .*;[ \t]*\r?$',
                'const CAP_KEYS = \[[\s\S]*?\r?\n\];',
                'const CAP_RANK = \{[^\r\n]*\};',
                'let capFilteredData = \[\];',
                "let capSortCol = 'sav', capSortAsc = false;",
                'function savingsColor\(val, max\) \{[\s\S]*?\r?\n\}',
                'function savingsTextColor\(val, max\) \{[\s\S]*?\r?\n\}',
                'function capCellUser\(prov, used, intensity\) \{[\s\S]*?\r?\n\}',
                'function capCellRank\(u, key\) \{[\s\S]*?\r?\n\}',
                'function fmtEur\(v\) \{[^\r\n]*\}',
                'function escHtml\(s\) \{[\s\S]*?\r?\n\}',
                'function admBadge\(level\) \{[\s\S]*?\r?\n\}',
                'function renderCapMatrix\(\) \{[\s\S]*?\r?\n\}')
            $prelude = @(
                $lifted,
                'function renderCatBadge(category) { return ""; }',
                'function renderTags(tags, maxTags) { return ""; }',
                'const capBody = { innerHTML: "" };',
                'const document = { getElementById: function (id) { return id === "cap-tbody" ? capBody : { value: "" }; } };',
                'renderCapMatrix();') -join "`n"
            return (Invoke-CaNode -Prelude $prelude -Expression '{ html: capBody.innerHTML }').html
        }
        # The matrix rows as the viewer reads them: user principal name -> the six workload labels (Exchange, Teams, Desktop, OneDrive, SharePoint, Copilot).
        function script:Get-CaMatrixLabels {
            param([string]$Markup)
            $labels = @{}
            foreach ($chunk in @($Markup -split '<tr class="clickable-row"' | Select-Object -Skip 1)) {
                $upn = [System.Net.WebUtility]::HtmlDecode([regex]::Match($chunk, '<div style="font-size:10px;[^"]*">([^<]*)</div>').Groups[1].Value)
                $labels[$upn] = @([regex]::Matches($chunk, '<span class="cap-cell" style="[^"]*">([^<]*)</span>') | ForEach-Object { $_.Groups[1].Value })
            }
            return $labels
        }

        # ---- the holders ----
        # Alice (measured zeros, RECLAIM card), Bob (4 interactions on 2 days, WATCHLIST), Cara (12 on 5 days, ACTIVE): the median of the two with a day is 8.
        # -Observed is the shape an Observed read can write: a positive is always written, a zero only where the absence is measurable, so Alice's
        # cells are blank (not read) rather than 0.
        function script:New-CaMedianHolders {
            param([switch]$Observed)
            $aliceZero = if ($Observed) { '' } else { '0' }
            @(
                (New-CaHolder -Upn 'alice@contoso.com' -Name 'Alice' -AllTags 'COPILOT_RECLAIM' -Category 'Copilot Reclaim' -Interactions $aliceZero -Days $aliceZero -Hosts '' -Grounded $aliceZero -Prompts $aliceZero),
                (New-CaHolder -Upn 'bob@contoso.com' -Name 'Bob' -AllTags 'COPILOT_WATCHLIST' -Interactions '4' -Days '2' -Hosts 'Teams 3; Word 1' -Grounded '1' -Prompts ''),
                (New-CaHolder -Upn 'cara@contoso.com' -Name 'Cara' -AllTags 'COPILOT_ACTIVE' -Category 'Copilot Active' -Interactions '12' -Days '5' -Hosts 'Teams 9; Word 3' -Grounded '5' -Prompts '3')
            )
        }
        # Two holders and no median: one has interactions on records the log could not date (days blank: counted as left out), the other a measured zero (day 0).
        function script:New-CaNoMedianHolders {
            @(
                (New-CaHolder -Upn 'n1@contoso.com' -Name 'N1' -Interactions '3' -Days ''),
                (New-CaHolder -Upn 'n2@contoso.com' -Name 'N2' -Interactions '0' -Days '0')
            )
        }
        # The same two holders with values that occur nowhere else in a page: a search for them in the whole page is a real test.
        $script:caMarker = @{ Interactions = '4817'; Days = '29'; Hosts = 'Teams 4817; Word 33'; Grounded = '3141'; Prompts = '2718' }
        function script:New-CaMarkedHolders {
            param([switch]$NoColumns)
            $m = $script:caMarker
            @(
                (New-CaHolder -Upn 'mark1@contoso.com' -Name 'Marked One' -Interactions $m.Interactions -Days $m.Days -Hosts $m.Hosts -Grounded $m.Grounded -Prompts $m.Prompts -NoColumns:$NoColumns),
                (New-CaHolder -Upn 'mark2@contoso.com' -Name 'Marked Two' -Interactions $m.Interactions -Days $m.Days -Hosts $m.Hosts -Grounded $m.Grounded -Prompts $m.Prompts -NoColumns:$NoColumns)
            )
        }
        $script:caMeasured = 'Copilot audit log: measured in the last 90 days'
        $script:caObservedPeriod = 'Copilot audit log: observed (period incomplete)'
        $script:caObservedCoverage = 'Copilot audit log: observed (coverage not confirmed)'

        # ---- pages built once ----
        $script:caPageMeasured = Invoke-CaPage -Rows (New-CaMedianHolders) -State $script:caMeasured
        $script:caPageObsPeriod = Invoke-CaPage -Rows (New-CaMedianHolders -Observed) -State $script:caObservedPeriod
        $script:caPageObsCoverage = Invoke-CaPage -Rows (New-CaMedianHolders -Observed) -State $script:caObservedCoverage
        $script:caPageUnreadNoSummary = Invoke-CaPage -Rows (New-CaMarkedHolders) -NoSummary
        $script:caPageUnreadNoRow = Invoke-CaPage -Rows (New-CaMarkedHolders)
        $script:caPageControl = Invoke-CaPage -Rows (New-CaMarkedHolders -NoColumns)
        $script:caPageMarkedMeasured = Invoke-CaPage -Rows (New-CaMarkedHolders) -State $script:caMeasured
    }

    Context 'the state row: read from the executive summary, fail closed to Unread' {
        It 'reads the Measured row: the state, the window (the text after "measured "), no reason, and embeds the five fields as typed values' {
            $roi = Get-CaRoi -Html $script:caPageMeasured
            $roi.auditState | Should -BeExactly 'Measured'
            $roi.auditWindow | Should -BeExactly 'in the last 90 days'
            $roi.auditReason | Should -BeExactly ''
            $holders = @(Get-CaHolders -Html $script:caPageMeasured)
            $holders.Count | Should -Be 3
            $alice = $holders | Where-Object { $_.UPN -eq 'alice@contoso.com' }
            $bob = $holders | Where-Object { $_.UPN -eq 'bob@contoso.com' }
            $cara = $holders | Where-Object { $_.UPN -eq 'cara@contoso.com' }
            # A measured zero is the NUMBER 0 and a blank is the empty text: the browser can tell "0" from "not read" only if they stay apart on the way.
            ($alice.CpInteractions -is [long]) | Should -BeTrue
            $alice.CpInteractions | Should -Be 0
            ($alice.CpPrompts -is [long]) | Should -BeTrue
            ($bob.CpPrompts -is [string]) | Should -BeTrue
            $bob.CpPrompts | Should -BeExactly ''
            ($bob.CpInteractions -is [long]) | Should -BeTrue
            $bob.CpInteractions | Should -Be 4
            $bob.CpDays | Should -Be 2
            $bob.CpHosts | Should -BeExactly 'Teams 3; Word 1'
            $bob.CpGrounded | Should -Be 1
            $cara.CpInteractions | Should -Be 12
            $cara.CpDays | Should -Be 5
            $cara.CpPrompts | Should -Be 3
            $cara.CpHosts | Should -BeExactly 'Teams 9; Word 3'
        }

        It 'reads the Observed row with its reason and no window: <Reason>' -ForEach @(
            @{ Reason = 'period incomplete'; Text = 'Copilot audit log: observed (period incomplete)' }
            @{ Reason = 'coverage not confirmed'; Text = 'Copilot audit log: observed (coverage not confirmed)' }
        ) {
            $html = if ($Reason -eq 'period incomplete') { $script:caPageObsPeriod } else { $script:caPageObsCoverage }
            $roi = Get-CaRoi -Html $html
            $roi.auditState | Should -BeExactly 'Observed'
            $roi.auditReason | Should -BeExactly $Reason
            $roi.auditWindow | Should -BeExactly ''
            @(Get-CaHolders -Html $html)[0].PSObject.Properties.Name | Should -Contain 'CpInteractions' -Because 'the fields are embedded in the Observed state'
        }

        It 'fails closed to Unread on a row it cannot parse -- <Why> -- although the CSV carries positive values' -ForEach @(
            @{ Why = 'a measured row with no window'; Tier = 'Copilot'; Category = 'Copilot audit log: measured' }
            @{ Why = 'an observed row with a reason the writer does not use'; Tier = 'Copilot'; Category = 'Copilot audit log: observed (some other reason)' }
            @{ Why = 'an observed row with no parentheses'; Tier = 'Copilot'; Category = 'Copilot audit log: observed period incomplete' }
            @{ Why = 'a lower-case first word'; Tier = 'Copilot'; Category = 'copilot audit log: measured in the last 90 days' }
            @{ Why = 'a capital M'; Tier = 'Copilot'; Category = 'Copilot audit log: Measured in the last 90 days' }
            @{ Why = 'a state word the writer never uses'; Tier = 'Copilot'; Category = 'Copilot audit log: unread' }
            @{ Why = 'the right text in the wrong Tier'; Tier = 'Product'; Category = 'Copilot audit log: measured in the last 90 days' }
        ) {
            $html = Invoke-CaPage -Rows (New-CaMarkedHolders) -State $Category -StateTier $Tier
            $roi = Get-CaRoi -Html $html
            foreach ($key in $script:caRoiKeys) { @($roi.PSObject.Properties.Name) | Should -Not -Contain $key }
            @(Get-CaHolders -Html $html).Count | Should -Be 2 -Because 'non-vacuity: both holders are embedded, so the loop below really runs'
            foreach ($holder in @(Get-CaHolders -Html $html)) {
                foreach ($key in $script:caHolderKeys) { @($holder.PSObject.Properties.Name) | Should -Not -Contain $key }
            }
            foreach ($needle in @('4817', '3141', '2718')) { $html.Contains($needle) | Should -BeFalse -Because "$needle is a value of the CSV and the Unread state shows none" }
        }

        It 'a CSV written before the audit-log columns, in the Measured state, embeds blanks (property-guarded reads) and asserts no median' {
            $html = Invoke-CaPage -Rows (New-CaMarkedHolders -NoColumns) -State $script:caMeasured
            $roi = Get-CaRoi -Html $html
            $roi.auditState | Should -BeExactly 'Measured'
            $null -eq $roi.medianInteractions | Should -BeTrue
            $roi.medianExcluded | Should -Be 0
            @(Get-CaHolders -Html $html).Count | Should -Be 2 -Because 'non-vacuity: both holders are embedded, so the loop below really runs'
            foreach ($holder in @(Get-CaHolders -Html $html)) {
                foreach ($key in $script:caHolderKeys) {
                    ($holder.$key -is [string]) | Should -BeTrue -Because "$key reads blank, never 0, from a CSV without the column"
                    $holder.$key | Should -BeExactly ''
                }
            }
        }
    }

    Context 'R1: the Unread state embeds and renders nothing, whatever the CSV carries' {
        It 'a CSV with positive audit values and NO state row (no summary at all, and a summary without the row) puts none of them anywhere in the page' {
            foreach ($html in @($script:caPageUnreadNoSummary, $script:caPageUnreadNoRow)) {
                foreach ($needle in @('4817', '3141', '2718', 'Word 33', 'Teams 4817')) { $html.Contains($needle) | Should -BeFalse -Because "$needle is a value of the CSV and the Unread state shows none" }
                $roi = Get-CaRoi -Html $html
                foreach ($key in $script:caRoiKeys) { @($roi.PSObject.Properties.Name) | Should -Not -Contain $key }
                $holders = @(Get-CaHolders -Html $html)
                $holders.Count | Should -Be 2
                foreach ($holder in $holders) { foreach ($key in $script:caHolderKeys) { @($holder.PSObject.Properties.Name) | Should -Not -Contain $key } }
            }
            # NON-VACUITY: the same rows beside a state row DO carry every value, so the search above can find them.
            foreach ($needle in @('4817', '3141', '2718', 'Teams 4817; Word 33')) { $script:caPageMarkedMeasured.Contains($needle) | Should -BeTrue -Because "$needle is in the CSV and the Measured page embeds it" }
        }

        It 'CP_HOLDERS is byte for byte what a CSV without the columns gives, and COPILOT_ROI has the same keys, values and order (the nested per-app table sorted: its order is the process''s)' {
            @(Get-CaHolders -Html $script:caPageControl).Count | Should -Be 2 -Because 'non-vacuity: the control page embeds both holders, so the comparison below is between two real consts'
            foreach ($html in @($script:caPageUnreadNoSummary, $script:caPageUnreadNoRow)) {
                (Get-CaConst -Html $html -Name 'CP_HOLDERS') | Should -BeExactly (Get-CaConst -Html $script:caPageControl -Name 'CP_HOLDERS')
                (Get-CaRoiKey -Roi (Get-CaRoi -Html $html)) | Should -BeExactly (Get-CaRoiKey -Roi (Get-CaRoi -Html $script:caPageControl))
            }
            (Get-CaRoiKey -Roi (Get-CaRoi -Html $script:caPageControl)) | Should -BeLike 'total=2|active=0|watchlist=0|reclaim=0|annualInvestment=*|apps=*|measured=True' -Because 'the Unread const is the const master emits: seven keys, in this order'
        }

        It 'the hero and every gap modal are the ones a page without the columns gives, and carry no audit column, cell or block (node)' -Skip:(-not $script:hasNode) {
            foreach ($html in @($script:caPageUnreadNoSummary, $script:caPageUnreadNoRow)) {
                $hero = Invoke-CaHero -Html $html
                $hero | Should -BeLike '*Ever used (90d)*' -Because 'non-vacuity: the hero really rendered'
                $hero | Should -BeExactly (Invoke-CaHero -Html $script:caPageControl)
                # The comparison above is RELATIVE: a gate that is wrong in the same way on both pages (the control is an Unread page too) would pass it.
                # These are the absolute facts: the Unread hero has no median KPI and no audit note of any kind.
                $hero | Should -Not -BeLike '*cp-nodata*' -Because 'the audit note is drawn outside the Unread state only'
                $hero | Should -Not -BeLike '*activity observed*'
                $hero | Should -Not -BeLike '*no median asserted*'
                $hero | Should -Not -BeLike '*Median interactions*'
                foreach ($app in @('Word', 'Chat', 'Teams')) {
                    $modal = Invoke-CaModal -Html $html -App $app
                    $modal | Should -BeExactly (Invoke-CaModal -Html $script:caPageControl -App $app)
                    $modal | Should -Not -BeLike '*Audit log*'
                    $modal | Should -Not -BeLike '*not read*'
                    $parts = Get-CaModalParts -Markup $modal
                    $parts.Headers.Count | Should -Be 3
                    $parts.Rows.Count | Should -Be 2 -Because 'non-vacuity: both holders are in the list, so the row loop below really runs'
                    foreach ($row in $parts.Rows) { $row.Count | Should -Be 3 }
                }
                (Invoke-CaDetail -Html $html -Upn 'mark1@contoso.com') | Should -BeExactly '<h2>Marked One</h2>' -Because 'the detail is the page''s own modal and nothing is appended in the Unread state'
            }
        }
    }

    Context 'Observed: the fields are embedded and shown, no median is computed, and the hero says why' {
        It 'computes no median (the key is there, null), whatever the holders carry' {
            foreach ($html in @($script:caPageObsPeriod, $script:caPageObsCoverage)) {
                $roi = Get-CaRoi -Html $html
                @($roi.PSObject.Properties.Name) | Should -Contain 'medianInteractions'
                $null -eq $roi.medianInteractions | Should -BeTrue -Because 'holders at 4 and 12 interactions on 2 and 5 days are there, and the Observed state still asserts no median'
                $roi.medianExcluded | Should -Be 0
            }
        }

        It 'the hero draws no median KPI and a note with the reason beside the blank: <Reason> (node)' -Skip:(-not $script:hasNode) -ForEach @(
            @{ Reason = 'period incomplete' }
            @{ Reason = 'coverage not confirmed' }
        ) {
            $html = if ($Reason -eq 'period incomplete') { $script:caPageObsPeriod } else { $script:caPageObsCoverage }
            $hero = Invoke-CaHero -Html $html
            $hero | Should -Not -BeLike '*Median interactions per active holder*'
            $hero | Should -BeLike "*<div class=`"cp-nodata`" style=`"margin-top:12px`">audit log: activity observed, $Reason -- no median asserted</div>*"
        }

        It 'a gap modal gains three columns under "Audit log" with the holders'' values, and a blank reads "not read" with an empty sort key (node)' -Skip:(-not $script:hasNode) {
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageObsPeriod -App 'Word')
            @($parts.Headers) | Should -Be @('Name', 'Department', 'Active in (usage report)', 'Audit log: Interactions', 'Audit log: Active days', 'Audit log: Hosts')
            $parts.Rows.Count | Should -Be 3
            foreach ($row in $parts.Rows) { $row.Count | Should -Be 6 -Because 'every body row has a cell under each of the six headers' }
            # Bob (4 interactions on 2 days, two hosts) and Cara (12 on 5): the values, escaped text.
            $bobRow = @($parts.Rows | Where-Object { $_[0].Text -like 'Bob*' })[0]
            @($bobRow[3].Text, $bobRow[4].Text, $bobRow[5].Text) | Should -Be @('4', '2', 'Teams 3; Word 1')
            $bobRow[3].Attrs | Should -Not -BeLike '*data-sort*' -Because 'a real value sorts as the number it is'
            $caraRow = @($parts.Rows | Where-Object { $_[0].Text -like 'Cara*' })[0]
            @($caraRow[3].Text, $caraRow[4].Text, $caraRow[5].Text) | Should -Be @('12', '5', 'Teams 9; Word 3')
            # Alice's cells are blank in the CSV (an Observed read writes no zero): all three read "not read", dim, with an empty sort key so a
            # numeric column keeps its numbers together and puts the unread cells last.
            $aliceRow = @($parts.Rows | Where-Object { $_[0].Text -like 'Alice*' })[0]
            foreach ($index in 3, 4, 5) {
                $aliceRow[$index].Text | Should -BeExactly 'not read'
                $aliceRow[$index].Attrs | Should -BeLike '*data-sort=""*'
                $aliceRow[$index].Html | Should -BeLike '*color:var(--text-dim)*'
            }
        }

        It 'the Interactions column sorts as numbers beside an unread cell, which sorts last in both directions (the page''s own sort helpers over the modal''s own cells, node)' -Skip:(-not $script:hasNode) {
            $rows = @(
                (New-CaHolder -Upn 's1@contoso.com' -Name 'S1' -Interactions '9' -Days '2'),
                (New-CaHolder -Upn 's2@contoso.com' -Name 'S2' -Interactions '12' -Days '3'),
                (New-CaHolder -Upn 's3@contoso.com' -Name 'S3' -Interactions '' -Days ''),
                (New-CaHolder -Upn 's4@contoso.com' -Name 'S4' -Interactions '100' -Days '4'),
                (New-CaHolder -Upn 's5@contoso.com' -Name 'S5' -Interactions '4' -Days '1')
            )
            $html = Invoke-CaPage -Rows $rows -State $script:caObservedPeriod
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html $html -App 'Word')
            $cells = @($parts.Rows | ForEach-Object { @{ attrs = $_[3].Attrs; text = $_[3].Text } })
            $cells.Count | Should -Be 5
            $lifted = Get-CaLifted -Html $html -Patterns @(
                'var LSORT_NOVALUE = [^\r\n]*',
                'var LSORT_ISO  = [^\r\n]*',
                'var LSORT_DMY  = [^\r\n]*',
                'function lsortCellText\(td\) \{[\s\S]*?\r?\n\}',
                'function lsortNum\(s\) \{[\s\S]*?\r?\n\}',
                'function lsortDate\(s\) \{[\s\S]*?\r?\n\}',
                'function lsortOrder\(vals, dir\) \{[\s\S]*?\r?\n\}')
            # A cell object built from the rendered cell: its attributes and its text, which is all lsortCellText reads off it.
            $prelude = @(
                $lifted,
                "const cells = $(ConvertTo-Json -InputObject $cells -Compress);",
                'function cellObject(c) {',
                '  return { textContent: c.text, querySelector: function () { return null; },',
                '           getAttribute: function (n) { const m = new RegExp("(?:^|\\s)" + n + "=\"([^\"]*)\"").exec(c.attrs); return m ? m[1] : null; } };',
                '}',
                'const values = cells.map(function (c) { return lsortCellText(cellObject(c)); });',
                'function labels(dir) { return lsortOrder(values, dir).map(function (i) { return cells[i].text; }); }') -join "`n"
            $order = Invoke-CaNode -Prelude $prelude -Expression '{ asc: labels(1), desc: labels(-1) }'
            @($order.asc) | Should -Be @('4', '9', '12', '100', 'not read') -Because 'a text sort would put 100 and 12 before 4 and 9'
            @($order.desc) | Should -Be @('100', '12', '9', '4', 'not read')
        }

        It 'the holder detail shows the five values under "Audit log" and the host list in FULL; a blank reads "not read" (node)' -Skip:(-not $script:hasNode) {
            $detail = Invoke-CaDetail -Html $script:caPageObsPeriod -Upn 'bob@contoso.com'
            $detail | Should -BeLike '<h2>Bob</h2><hr class="modal-divider">*<div class="mf-label">Audit log</div>*'
            $items = @([regex]::Matches($detail, '<li>(.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]+>', '')) })
            $items | Should -Be @('Interactions: 4', 'Active days: 2', 'Interactions with accessed resources: 1', 'Prompts: not read', 'Hosts: Teams 3; Word 1')
            $detail | Should -BeLike '*Prompts: <span style="color:var(--text-dim)">not read</span>*'
        }

        It 'a hostile host label is escaped in the gap modal and in the detail, and the page keeps its two script blocks (node)' -Skip:(-not $script:hasNode) {
            $hostile = '</script><img src=x onerror=alert(1)>'
            $rows = @(
                (New-CaHolder -Upn 'evil@contoso.com' -Name 'Eve' -Interactions '3' -Days '1' -Hosts $hostile -Grounded '0' -Prompts '1')
            )
            $html = Invoke-CaPage -Rows $rows -State $script:caMeasured
            @([regex]::Matches($html, '(?s)<script[^>]*>(.*?)</script>') | Where-Object { $_.Groups[1].Value.Trim().Length -gt 0 }).Count | Should -Be 2 -Because 'the JSON embed escapes the angle brackets, so a host label cannot end the script block'
            $modal = Invoke-CaModal -Html $html -App 'Word'
            $modal | Should -Not -BeLike '*<img*'
            $modal | Should -BeLike '*&lt;/script&gt;&lt;img src=x onerror=alert(1)&gt;*'
            $detail = Invoke-CaDetail -Html $html -Upn 'evil@contoso.com'
            $detail | Should -Not -BeLike '*<img*'
            $detail | Should -BeLike '*Hosts: &lt;/script&gt;&lt;img src=x onerror=alert(1)&gt;*'
        }

        It 'every audit value is escaped even where it is TEXT, which the page''s own embed never produces for a count: the count cells, the detail items and the hosts, in the modal and the detail (defence in depth, node)' -Skip:(-not $script:hasNode) {
            $evil = '<img src=x onerror=alert(1)>'
            $holder = [ordered]@{ Name = 'Eve'; UPN = 'eve@contoso.com'; Dept = 'IT'; CpApps = ''; AdminPriv = ''; MbxLoc = ''; CpInteractions = $evil; CpDays = $evil; CpHosts = $evil; CpGrounded = $evil; CpPrompts = $evil }
            $consts = @(
                'const COPILOT_ROI = { total: 1, measured: true, auditState: "Measured" };',
                ('const CP_HOLDERS = ' + (ConvertTo-Json -InputObject @($holder) -Compress -Depth 4) + ';'),
                'const USERS = [{ UPN: "eve@contoso.com", Name: "Eve" }];') -join "`n"
            $modal = Invoke-CaModal -Html $script:caPageMeasured -App 'Word' -Consts $consts
            $modal | Should -Not -BeLike '*<img*'
            @([regex]::Matches($modal, '&lt;img src=x onerror=alert\(1\)&gt;')).Count | Should -Be 3 -Because 'one per audit cell in the modal: interactions, days and hosts'
            $detail = Invoke-CaDetail -Html $script:caPageMeasured -Upn 'eve@contoso.com' -Consts $consts
            $detail | Should -Not -BeLike '*<img*'
            @([regex]::Matches($detail, '&lt;img src=x onerror=alert\(1\)&gt;')).Count | Should -Be 5 -Because 'one per audit line in the detail: four counts and the hosts'
        }
    }

    Context 'Measured: the median of interactions per active holder, over the summary''s population and the verified days' {
        It 'is 8 over the two holders with an active day (4 and 12); Alice, a measured zero on day 0, is not in it, and none is excluded (R4)' {
            $roi = Get-CaRoi -Html $script:caPageMeasured
            $roi.medianInteractions | Should -Be 8
            $roi.medianExcluded | Should -Be 0
        }

        It 'a holder with only a PREREQUISITE card and a holder with no Copilot card at all are not in the median (N1), whatever audit values their rows carry' {
            $rows = @(New-CaMedianHolders) + @(
                (New-CaHolder -Upn 'dan@contoso.com' -Name 'Dan' -AllTags 'COPILOT_PREREQUISITE' -Category 'Copilot Adoption' -Interactions '1000' -Days '9' -Hosts 'Teams 1000' -Grounded '1' -Prompts '1'),
                (New-CaHolder -Upn 'eve@contoso.com' -Name 'Eve' -AllTags 'COPILOT_STUDIO' -Category 'Copilot Studio' -Licenses 'SPE_E3; COPILOT_STUDIO' -Interactions '1000' -Days '9' -Hosts 'Teams 1000' -Grounded '1' -Prompts '1')
            )
            $html = Invoke-CaPage -Rows $rows -State $script:caMeasured
            @(Get-CaHolders -Html $html).Count | Should -Be 5 -Because 'non-vacuity: both extra holders are in CP_HOLDERS (the substring filter), so only the tag test keeps them out of the median'
            $roi = Get-CaRoi -Html $html
            $roi.medianInteractions | Should -Be 8
            $roi.medianExcluded | Should -Be 0
        }

        It 'a holder with interactions and a blank day count is left out of the median and COUNTED (R4); one with nothing read is not counted' {
            $rows = @(New-CaMedianHolders) + @(
                (New-CaHolder -Upn 'fay@contoso.com' -Name 'Fay' -AllTags 'COPILOT_WATCHLIST' -Interactions '3' -Days '' -Hosts 'Teams 1' -Grounded '' -Prompts ''),
                (New-CaHolder -Upn 'gus@contoso.com' -Name 'Gus' -AllTags 'COPILOT_WATCHLIST' -Interactions '' -Days '' -Hosts '' -Grounded '' -Prompts '')
            )
            $html = Invoke-CaPage -Rows $rows -State $script:caMeasured
            $roi = Get-CaRoi -Html $html
            $roi.medianInteractions | Should -Be 8 -Because 'Fay''s 3 interactions are on records the log could not date, so they are not in the median'
            $roi.medianExcluded | Should -Be 1 -Because 'Fay only: Gus has no interactions to count'
        }

        It 'is the middle value of an odd number of holders, and the mean of the middle two of an even number (a half)' {
            $odd = @(
                (New-CaHolder -Upn 'o1@contoso.com' -Name 'O1' -Interactions '4' -Days '2'),
                (New-CaHolder -Upn 'o2@contoso.com' -Name 'O2' -Interactions '12' -Days '5'),
                (New-CaHolder -Upn 'o3@contoso.com' -Name 'O3' -Interactions '7' -Days '3')
            )
            (Get-CaRoi -Html (Invoke-CaPage -Rows $odd -State $script:caMeasured)).medianInteractions | Should -Be 7
            $even = @(
                (New-CaHolder -Upn 'e1@contoso.com' -Name 'E1' -Interactions '4' -Days '2'),
                (New-CaHolder -Upn 'e2@contoso.com' -Name 'E2' -Interactions '5' -Days '3')
            )
            (Get-CaRoi -Html (Invoke-CaPage -Rows $even -State $script:caMeasured)).medianInteractions | Should -Be 4.5
        }

        It 'is null, never 0, when no holder qualifies: the key is there and the undated holder is counted' {
            $html = Invoke-CaPage -Rows (New-CaNoMedianHolders) -State $script:caMeasured
            $roi = Get-CaRoi -Html $html
            @($roi.PSObject.Properties.Name) | Should -Contain 'medianInteractions'
            $null -eq $roi.medianInteractions | Should -BeTrue
            $roi.medianExcluded | Should -Be 1
        }

        # A node assertion belongs in its own It with -Skip: $script:hasNode is set at DISCOVERY and is empty inside an It body at run time, so an
        # `if ($script:hasNode) { ... }` written in an It never runs (the first version of this check did exactly that, and a mutant survived it).
        It 'draws NOTHING in the hero when no holder qualifies: no KPI, and not the Observed note either (node)' -Skip:(-not $script:hasNode) {
            $hero = Invoke-CaHero -Html (Invoke-CaPage -Rows (New-CaNoMedianHolders) -State $script:caMeasured)
            $hero | Should -BeLike '*Ever used (90d)*' -Because 'non-vacuity: the hero really rendered'
            $hero | Should -Not -BeLike '*Median interactions per active holder*'
            # A Measured page with no qualifying holder draws NOTHING: the "activity observed ... no median asserted" note belongs to the Observed state alone.
            $hero | Should -Not -BeLike '*cp-nodata*'
            $hero | Should -Not -BeLike '*activity observed*'
            $hero | Should -Not -BeLike '*no median asserted*'
        }

        It 'the hero draws the KPI with the median, the population and the audit window in its note (node)' -Skip:(-not $script:hasNode) {
            $hero = Invoke-CaHero -Html $script:caPageMeasured
            $hero | Should -BeLike '*<div class="label">Median interactions per active holder</div><div class="value">8</div>*'
            $hero | Should -BeLike '*<div class="sub">Holders with a Copilot card whose interactions the log could date, in the last 90 days</div>*'
            $hero | Should -Not -BeLike '*not in the median*' -Because 'nobody is excluded on this page, so the note says nothing about it'
            $hero | Should -Not -BeLike '*no median asserted*'
        }

        It 'the KPI note ends in the window phrase as one clean clause, whichever form Get-AuditLogWindowPhrase wrote: <Form> (node)' -Skip:(-not $script:hasNode) -ForEach @(
            @{ Form = 'in the last 90 days' }
            @{ Form = 'in the 63 of the last 90 days the audit log covered' }
            @{ Form = 'in the 1 day of the last 90 days the audit log covered' }
            @{ Form = 'in the collected audit log window' }
        ) {
            $html = Invoke-CaPage -Rows (New-CaMedianHolders) -State "Copilot audit log: measured $Form"
            (Get-CaRoi -Html $html).auditWindow | Should -BeExactly $Form
            $sub = [regex]::Match((Invoke-CaHero -Html $html), '<div class="sub">(Holders with a Copilot card[^<]*)</div>').Groups[1].Value
            $sub | Should -BeExactly "Holders with a Copilot card whose interactions the log could date, $Form"
            ([regex]::Matches($sub, 'audit log')).Count | Should -BeLessOrEqual 1 -Because 'the note names the audit log once at most, never "Audit log in the collected audit log window"'
        }

        It 'the window text is data: a hostile one is escaped in the KPI note (node)' -Skip:(-not $script:hasNode) {
            $html = Invoke-CaPage -Rows (New-CaMedianHolders) -State 'Copilot audit log: measured <img src=x onerror=alert(1)>'
            (Get-CaRoi -Html $html).auditWindow | Should -BeExactly '<img src=x onerror=alert(1)>'
            $hero = Invoke-CaHero -Html $html
            $hero | Should -Not -BeLike '*<img*'
            $hero | Should -BeLike '*Holders with a Copilot card whose interactions the log could date, &lt;img src=x onerror=alert(1)&gt;*'
        }

        It 'the KPI note counts the holders left out of the median, and a half prints through the page''s one-decimal format (node)' -Skip:(-not $script:hasNode) {
            $rows = @(
                (New-CaHolder -Upn 'e1@contoso.com' -Name 'E1' -Interactions '4' -Days '2'),
                (New-CaHolder -Upn 'e2@contoso.com' -Name 'E2' -Interactions '5' -Days '3'),
                (New-CaHolder -Upn 'e3@contoso.com' -Name 'E3' -Interactions '3' -Days '')
            )
            $hero = Invoke-CaHero -Html (Invoke-CaPage -Rows $rows -State $script:caMeasured)
            $hero | Should -BeLike '*<div class="value">4,5</div>*'
            $hero | Should -BeLike '*1 holder(s) with activity on undated records are not in the median*'
        }

        It 'the holder detail shows a measured zero as 0 and its host list as "none": the log was read and recorded no interaction, so no host (node)' -Skip:(-not $script:hasNode) {
            $detail = Invoke-CaDetail -Html $script:caPageMeasured -Upn 'alice@contoso.com'
            $items = @([regex]::Matches($detail, '<li>(.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]+>', '')) })
            $items | Should -Be @('Interactions: 0', 'Active days: 0', 'Interactions with accessed resources: 0', 'Prompts: 0', 'Hosts: none')
        }

        It 'the Hosts value follows the interactions count: a list is shown in full, a measured 0 reads "none", a positive count with no label reads "none recorded", a blank count reads "not read" (gap modal and detail, node)' -Skip:(-not $script:hasNode) {
            $rows = @(
                (New-CaHolder -Upn 'alice@contoso.com' -Name 'Alice' -Interactions '0' -Days '0' -Hosts '' -Grounded '0' -Prompts '0'),
                (New-CaHolder -Upn 'bob@contoso.com' -Name 'Bob' -Interactions '4' -Days '2' -Hosts 'Teams 3; Word 1' -Grounded '1' -Prompts ''),
                (New-CaHolder -Upn 'pia@contoso.com' -Name 'Pia' -Interactions '3' -Days '1' -Hosts '' -Grounded '0' -Prompts '1'),
                (New-CaHolder -Upn 'quin@contoso.com' -Name 'Quin' -Interactions '' -Days '' -Hosts '' -Grounded '' -Prompts '')
            )
            $html = Invoke-CaPage -Rows $rows -State $script:caMeasured
            $hostsCell = @{}
            foreach ($row in (Get-CaModalParts -Markup (Invoke-CaModal -Html $html -App 'Word')).Rows) { $hostsCell[$row[0].Text] = $row[5] }
            $hostsCell['Bob'].Text | Should -BeExactly 'Teams 3; Word 1'
            $hostsCell['Alice'].Text | Should -BeExactly 'none' -Because 'a measured 0 has no host, and the log WAS read for this holder'
            $hostsCell['Pia'].Text | Should -BeExactly 'none recorded' -Because 'the log recorded interactions that carry no host label'
            $hostsCell['Quin'].Text | Should -BeExactly 'not read' -Because 'a blank count is the log not read, and is never turned into a 0'
            # Only the unread value carries the empty sort key; the other three are values and sort as text.
            foreach ($name in 'Bob', 'Alice', 'Pia') { $hostsCell[$name].Attrs | Should -Not -BeLike '*data-sort*' }
            $hostsCell['Quin'].Attrs | Should -BeLike '*data-sort=""*'
            # The holder detail says the same, line for line.
            foreach ($case in @(@('alice', 'none'), @('bob', 'Teams 3; Word 1'), @('pia', 'none recorded'), @('quin', 'not read'))) {
                $detail = Invoke-CaDetail -Html $html -Upn "$($case[0])@contoso.com"
                $items = @([regex]::Matches($detail, '<li>(.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode(($_.Groups[1].Value -replace '<[^>]+>', '')) })
                $items[4] | Should -BeExactly "Hosts: $($case[1])"
            }
        }

        It 'the holder detail and the Hosts cell carry the host list in FULL, all 36 labels, where a card names three (Review Focus 8, node)' -Skip:(-not $script:hasNode) {
            $hosts = (1..36 | ForEach-Object { 'Host{0:00} {1}' -f $_, $_ }) -join '; '
            $rows = @((New-CaHolder -Upn 'wide@contoso.com' -Name 'Wide' -Interactions '666' -Days '12' -Hosts $hosts -Grounded '7' -Prompts '5'))
            $html = Invoke-CaPage -Rows $rows -State $script:caMeasured
            $detail = Invoke-CaDetail -Html $html -Upn 'wide@contoso.com'
            $detail | Should -BeLike "*<li>Hosts: $hosts</li>*"
            $detail | Should -BeLike '*Host36 36*'
            $row = @((Get-CaModalParts -Markup (Invoke-CaModal -Html $html -App 'Word')).Rows)[0]
            $row[5].Text | Should -BeExactly $hosts
        }

        It 'the Active in cell still lists the apps a holder IS active in, a holder active in the app is not in its list, and a holder active in none reads None (the existing behaviour, node)' -Skip:(-not $script:hasNode) {
            $rows = @(
                (New-CaHolder -Upn 'tess@contoso.com' -Name 'Tess' -CopilotApps 'Teams' -Interactions '2' -Days '1'),
                (New-CaHolder -Upn 'walt@contoso.com' -Name 'Walt' -CopilotApps 'Word; Teams' -Interactions '3' -Days '2'),
                (New-CaHolder -Upn 'nia@contoso.com' -Name 'Nia' -Interactions '1' -Days '1')
            )
            $html = Invoke-CaPage -Rows $rows -State $script:caMeasured
            $word = Get-CaModalParts -Markup (Invoke-CaModal -Html $html -App 'Word')
            $word.Subtitle | Should -BeExactly '2 of 3 Copilot holder(s) have no Copilot Word activity in the usage report in 90d'
            @($word.Rows | ForEach-Object { "$($_[0].Text)=$($_[2].Text)" }) | Should -Be @('Nia=None', 'Tess=Teams')
            $teams = Get-CaModalParts -Markup (Invoke-CaModal -Html $html -App 'Teams')
            @($teams.Rows | ForEach-Object { $_[0].Text }) | Should -Be @('Nia')
        }

        It 'a gap modal shows the three audit columns in the Measured state too: a measured zero reads 0 and its Hosts cell "none", a holder with hosts shows the list (node)' -Skip:(-not $script:hasNode) {
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageMeasured -App 'Excel')
            @($parts.Headers)[3..5] | Should -Be @('Audit log: Interactions', 'Audit log: Active days', 'Audit log: Hosts')
            $aliceRow = @($parts.Rows | Where-Object { $_[0].Text -like 'Alice*' })[0]
            @($aliceRow[3].Text, $aliceRow[4].Text, $aliceRow[5].Text) | Should -Be @('0', '0', 'none') -Because 'the log was read for Alice and recorded nothing: "not read" would be false'
            $aliceRow[3].Attrs | Should -Not -BeLike '*data-sort*' -Because 'a measured 0 is a value, and sorts as one'
            $aliceRow[5].Attrs | Should -Not -BeLike '*data-sort*' -Because '"none" is a value too'
            $bobRow = @($parts.Rows | Where-Object { $_[0].Text -like 'Bob*' })[0]
            @($bobRow[3].Text, $bobRow[4].Text, $bobRow[5].Text) | Should -Be @('4', '2', 'Teams 3; Word 1')
        }
    }

    Context 'the low-reach verdict beside the audit log: a confirmed read never calls a holder the log shows at work unused (cubic, PR #367)' {
        BeforeAll {
            # Five holders, one counted active by the summary: the low-reach verdict fires (at least 5 holders, the usage report measured, fewer than
            # half active). Two of the four others carry audit interactions with no verified prompt, the watchlist shape that made "ever used it" and
            # "no recorded use at all" false outside the Unread state.
            function script:New-CaLowReachHolders {
                @(
                    (New-CaHolder -Upn 'lr1@contoso.com' -Name 'LR1' -AllTags 'COPILOT_ACTIVE' -Category 'Copilot Active' -Interactions '12' -Days '5' -Hosts 'Word 12' -Grounded '2' -Prompts '3'),
                    (New-CaHolder -Upn 'lr2@contoso.com' -Name 'LR2' -Interactions '4' -Days '2' -Hosts 'Teams 4' -Grounded '1' -Prompts ''),
                    (New-CaHolder -Upn 'lr3@contoso.com' -Name 'LR3' -Interactions '2' -Days '1' -Hosts 'Word 2' -Grounded '0' -Prompts ''),
                    (New-CaHolder -Upn 'lr4@contoso.com' -Name 'LR4'),
                    (New-CaHolder -Upn 'lr5@contoso.com' -Name 'LR5')
                )
            }
            $lowReachActive = [PSCustomObject]@{ Tier = 'Copilot'; Category = 'Active Users (Copilot use confirmed)'; Users = '1'; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' }
            $script:caLowReachObserved = Invoke-CaPage -Rows (New-CaLowReachHolders) -State $script:caObservedCoverage -Extra @($lowReachActive)
            $script:caLowReachMeasured = Invoke-CaPage -Rows (New-CaLowReachHolders) -State $script:caMeasured -Extra @($lowReachActive)
            $script:caLowReachUnread = Invoke-CaPage -Rows (New-CaLowReachHolders) -Extra @($lowReachActive)
        }

        It 'the three pages carry the low-reach inputs: 5 holders, 1 active, the usage report measured, and the state each is built for' {
            foreach ($case in @(@($script:caLowReachObserved, 'Observed'), @($script:caLowReachMeasured, 'Measured'), @($script:caLowReachUnread, ''))) {
                $roi = Get-CaRoi -Html $case[0]
                $roi.total | Should -Be 5
                $roi.active | Should -Be 1
                $roi.measured | Should -BeTrue
                if ($case[1]) { $roi.auditState | Should -Be $case[1] } else { @($roi.PSObject.Properties.Name) | Should -Not -Contain 'auditState' }
            }
        }

        It 'a <State> read: the verdict names the usage report and the audit log, and never says the holders did not use it (node)' -Skip:(-not $script:hasNode) -ForEach @(
            @{ State = 'Observed' }
            @{ State = 'Measured' }
        ) {
            $html = if ($State -eq 'Observed') { $script:caLowReachObserved } else { $script:caLowReachMeasured }
            $hero = Invoke-CaHero -Html $html
            $hero | Should -BeLike '*Fewer than half show <span class="cp-em">confirmed use</span>*'
            $hero | Should -BeLike '*<div class="cp-verdict-sub">Most Copilot licenses in this tenant show no Copilot activity in the usage report in the last * and no verified prompt in the audit log.</div>*'
            $hero | Should -Not -BeLike '*ever used it*'
            $hero | Should -Not -BeLike '*no recorded use at all*'
        }

        It 'an Unread page keeps the low-reach verdict it always had (node)' -Skip:(-not $script:hasNode) {
            $hero = Invoke-CaHero -Html $script:caLowReachUnread
            $hero | Should -BeLike '*Fewer than half have <span class="cp-em">ever used it</span>*'
            $hero | Should -BeLike '*<div class="cp-verdict-sub">Most Copilot licenses in this tenant show no recorded use at all in the last *.</div>*'
            $hero | Should -Not -BeLike '*confirmed use*'
            $hero | Should -Not -BeLike '*verified prompt*'
        }
    }

    Context 'the Watchlist category: the page reads the new key, else the old one an older executive summary carries' {
        It 'reads <Name>' -ForEach @(
            @{ Name = 'the new key'; Rows = @(@{ C = 'Watchlist (Copilot adoption to review)'; U = '3' }); Expected = 3 }
            @{ Name = 'the key before audit finding 31'; Rows = @(@{ C = 'Watchlist (Copilot adoption to review, active M365)'; U = '4' }); Expected = 4 }
            @{ Name = 'the old key (an older executive-summary CSV)'; Rows = @(@{ C = 'Watchlist (zero Copilot, active M365)'; U = '2' }); Expected = 2 }
            @{ Name = 'the new key when both are present'; Rows = @(@{ C = 'Watchlist (zero Copilot, active M365)'; U = '2' }, @{ C = 'Watchlist (Copilot adoption to review)'; U = '5' }); Expected = 5 }
            @{ Name = 'neither key as 0'; Rows = @(); Expected = 0 }
        ) {
            $extra = @($Rows | ForEach-Object { [PSCustomObject]@{ Tier = 'Copilot'; Category = $_.C; Users = $_.U; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' } })
            $html = Invoke-CaPage -Rows (New-CaMedianHolders) -Extra $extra
            (Get-CaRoi -Html $html).watchlist | Should -Be $Expected
        }

        It 'reads the active and the reclaim count under the name of audit finding 31 and under the one before it' {
            foreach ($names in @(@('Active Users (Copilot use confirmed)', 'Reclaim (no use in the report period)'), @('Active Users (Copilot usage detected)', 'Reclaim (zero Copilot, zero M365)'))) {
                $extra = @(foreach ($pair in @($names[0], '6'), @($names[1], '7')) { [PSCustomObject]@{ Tier = 'Copilot'; Category = $pair[0]; Users = $pair[1]; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' } })
                $roi = Get-CaRoi -Html (Invoke-CaPage -Rows (New-CaMedianHolders) -Extra $extra)
                ($roi.active, $roi.reclaim) | Should -Be @(6, 7) -Because ($names -join ' and ')
            }
        }
    }

    Context 'the Provisioned vs Used matrix reads Copilot as used when the row carries COPILOT_ACTIVE, whatever the usage report column says (the verified-prompt shape of audit-log PR 3, Task 3)' {
        BeforeAll {
            # HAND-BUILT rows: each CSV cell is chosen so that every case of the flag is present, the lookalike tags a real run never writes included.
            # The verified-prompt shape written by the REAL scenario 100 (COPILOT_ACTIVE beside a BLANK 'Copilot Active Apps', Task 3's veto) is pinned
            # in the real-row Context below. Every row holds a Copilot licence (the cell is then Active or Unused, never N/A) and is in the assessable set the matrix is built from:
            # a PURE Copilot Active row with no money is not in the matrix at all, so the Copilot Active rows here carry savings or a compliance cost.
            # Group 'master' = a row master writes (the tag only ever beside an app the usage report lists, the scenario and the column reading the
            # same list); 'new' = the verified-prompt shape; 'lookalike' = a tag that only CONTAINS the token.
            $script:caMxCases = @(
                @{ Group = 'master'; Upn = 'usage1@contoso.com'; Name = 'Usage One'; Category = 'Copilot Active'; Tags = 'COPILOT_ACTIVE; DEFENDER_OVERLAP'; Savings = '234'; Comp = '0'; Apps = 'Teams; Word'; Used = $true }
                @{ Group = 'master'; Upn = 'usage2@contoso.com'; Name = 'Usage Two'; Category = 'Dormant'; Tags = 'DORMANT; COPILOT_ACTIVE'; Savings = '0'; Comp = '0'; Apps = 'Chat'; Used = $true }
                @{ Group = 'master'; Upn = 'usage3@contoso.com'; Name = 'Usage Three'; Category = 'Copilot At Risk'; Tags = 'COPILOT_WATCHLIST'; Savings = '0'; Comp = '0'; Apps = 'Outlook'; Used = $true }
                @{ Group = 'master'; Upn = 'idle1@contoso.com'; Name = 'Idle One'; Category = 'Copilot At Risk'; Tags = 'COPILOT_WATCHLIST'; Savings = '0'; Comp = '0'; Apps = ''; Used = $false }
                @{ Group = 'master'; Upn = 'idle2@contoso.com'; Name = 'Idle Two'; Category = 'Copilot Reclaim'; Tags = 'COPILOT_RECLAIM'; Savings = '300'; Comp = '0'; Apps = ''; Used = $false }
                @{ Group = 'master'; Upn = 'idle3@contoso.com'; Name = 'Idle Three'; Category = 'Copilot Adoption'; Tags = 'COPILOT_PREREQUISITE'; Savings = '0'; Comp = '0'; Apps = ''; Used = $false }
                @{ Group = 'master'; Upn = 'idle4@contoso.com'; Name = 'Idle Four'; Category = 'Dormant'; Tags = 'DORMANT'; Savings = '0'; Comp = '0'; Apps = ''; Used = $false }
                @{ Group = 'new'; Upn = 'veto1@contoso.com'; Name = 'Veto One'; Category = 'Copilot Active'; Tags = 'COPILOT_ACTIVE; DEFENDER_OVERLAP'; Savings = '234'; Comp = '0'; Apps = ''; Used = $true }
                @{ Group = 'new'; Upn = 'veto2@contoso.com'; Name = 'Veto Two'; Category = 'Dormant'; Tags = 'DORMANT; COPILOT_ACTIVE'; Savings = '0'; Comp = '0'; Apps = ''; Used = $true }
                @{ Group = 'new'; Upn = 'veto3@contoso.com'; Name = 'Veto Three'; Category = 'Copilot Active'; Tags = 'COPILOT_ACTIVE;CA_COMPLIANCE'; Savings = '0'; Comp = '88'; Apps = ''; Used = $true }
                @{ Group = 'lookalike'; Upn = 'look1@contoso.com'; Name = 'Look One'; Category = 'Dormant'; Tags = 'DORMANT; COPILOT_ACTIVE_REVIEW'; Savings = '0'; Comp = '0'; Apps = ''; Used = $false }
                @{ Group = 'lookalike'; Upn = 'look2@contoso.com'; Name = 'Look Two'; Category = 'Dormant'; Tags = 'NOT_COPILOT_ACTIVE; DORMANT'; Savings = '0'; Comp = '0'; Apps = ''; Used = $false }
            )
            $script:caMxRows = @($script:caMxCases | ForEach-Object {
                    New-HeatmapUserRow -Upn $_.Upn -Name $_.Name -Category $_.Category -AllTags $_.Tags -Savings $_.Savings -CompCost $_.Comp `
                        -Licenses 'Microsoft 365 E3; Microsoft 365 Copilot' -CopilotApps $_.Apps
                })
            $script:caPageMatrix = Invoke-CaPage -Rows $script:caMxRows -NoSummary
        }

        It 'embeds coU as true when the usage report lists an app OR the row carries the exact token COPILOT_ACTIVE, and as false otherwise' {
            $users = @(Get-CaConst -Html $script:caPageMatrix -Name 'CAP_USERS' | ConvertFrom-Json)
            $users.Count | Should -Be $script:caMxCases.Count -Because 'non-vacuity: every fixture row is in the matrix, so the loop below really runs for each'
            foreach ($case in $script:caMxCases) {
                $user = @($users | Where-Object { $_.upn -eq $case.Upn })
                $user.Count | Should -Be 1 -Because "$($case.Upn) is in CAP_USERS"
                $user[0].co | Should -BeTrue -Because 'the fixture row holds a Copilot licence, so the cell is Active or Unused and never N/A'
                ($user[0].coU -is [bool]) | Should -BeTrue
                $user[0].coU | Should -Be $case.Used -Because "$($case.Upn) ($($case.Group)): tags '$($case.Tags)', apps '$($case.Apps)'"
            }
        }

        It 'is what the apps column alone gives on every row master writes (the tag only beside a listed app): the new term changes nothing there' {
            $users = @(Get-CaConst -Html $script:caPageMatrix -Name 'CAP_USERS' | ConvertFrom-Json)
            $masterCases = @($script:caMxCases | Where-Object { $_.Group -eq 'master' })
            $masterCases.Count | Should -Be 7 -Because 'non-vacuity: the control set is the seven master-shaped rows'
            @($masterCases | Where-Object { $_.Used }).Count | Should -Be 3 -Because 'the set holds used rows ...'
            @($masterCases | Where-Object { -not $_.Used }).Count | Should -Be 4 -Because '... and unused rows, so the control tells the two apart'
            @($masterCases | Where-Object { @($_.Tags -split ';\s*') -contains 'COPILOT_ACTIVE' }).Count | Should -Be 2 -Because 'two of them carry the tag, each beside a listed app'
            foreach ($case in $masterCases) {
                if (@($case.Tags -split ';\s*') -contains 'COPILOT_ACTIVE') { $case.Apps | Should -Not -BeNullOrEmpty -Because 'a row master writes carries the tag only beside a listed app' }
                $user = @($users | Where-Object { $_.upn -eq $case.Upn })[0]
                $user.coU | Should -Be ([bool]$case.Apps) -Because "$($case.Upn): the flag master gave this row is the apps column alone"
            }
        }

        It 'the page''s own matrix shows Copilot Active, never Unused, for a row that carries COPILOT_ACTIVE or lists an app, and Unused for a row that does neither (node)' -Skip:(-not $script:hasNode) {
            $labels = Get-CaMatrixLabels -Markup (Invoke-CaMatrix -Html $script:caPageMatrix)
            $labels.Count | Should -Be $script:caMxCases.Count -Because 'non-vacuity: the matrix drew a row for every fixture row'
            foreach ($case in $script:caMxCases) {
                $cells = @($labels[$case.Upn])
                $cells.Count | Should -Be 6 -Because "$($case.Upn) has the six workload cells, Copilot the last of them"
                @($cells[0..4]) | Should -Be @('N/A', 'N/A', 'N/A', 'N/A', 'N/A') -Because 'the fixture holds no other workload, and the Copilot flag must not move another cell'
                $expected = if ($case.Used) { 'Active' } else { 'Unused' }
                $cells[5] | Should -BeExactly $expected -Because "$($case.Upn) ($($case.Group)): tags '$($case.Tags)', apps '$($case.Apps)'"
            }
        }
    }

    Context 'the availability flag, the gap modal wording and the Provisioned vs Used matrix, on rows built by the REAL scenario 100 and Build-UserRow (T1, R3, Q1, and the verified-prompt shape of audit-log PR 3, Task 3)' {
        BeforeAll {
            # One child session (the real modules and scenario 100, a Copilot holder on Microsoft 365 E3 + Microsoft 365 Copilot per seat). The
            # tenant WITHOUT the CopilotData token is a run whose Copilot usage report never downloaded: its holders active in workloads take the
            # unmeasured WATCHLIST arm, its idle holders the unmeasured RECLAIM arm; the tenant WITH the token is the control. The fourth group
            # carries positive audit-log values stamped by the real Set-AuditLogContextFields on a tenant whose copilot family is NOT confirmed
            # (today's real state), so the CSV holds them and the Unread page must not show them. The confirmed-family groups (Task 3) are stamped
            # the same way on a tenant whose copilot family IS confirmed: the audit-only ACTIVE form (an idle holder with a verified prompt and no
            # app in the usage report, without and with the CopilotData token) and the three matrix rows (the same verified-prompt holder beside a
            # REAL 095 finding that gives the row money, an interaction-only WATCHLIST holder, a usage-report holder). The result goes through a
            # FILE read back as UTF-8, never a pipe: a euro sign in a card must reach this file unchanged.
            function script:Get-CaRealRows {
                $repo = (Resolve-Path "$PSScriptRoot\..").Path
                $child = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-ca-real-$([guid]::NewGuid().ToString('N')).ps1")
                $childOut = "$child.json"
                $body = @'
using module '__REPO__\modules\Classes.psm1'
$ErrorActionPreference = 'Stop'
Import-Module '__REPO__\modules\Helpers.psm1' -Force -DisableNameChecking
Import-Module '__REPO__\modules\ScenarioEngine.psm1' -Force -DisableNameChecking
Import-Module '__REPO__\modules\OutputWriter.psm1' -Force -DisableNameChecking
$skuData = Initialize-SkuData -ScriptRoot '__REPO__' -WarningAction SilentlyContinue
$s100 = @(Import-Scenarios -Path '__REPO__\scenarios' | Where-Object { $_._SourceFile -like '*100-CopilotAdoption.ps1' })
if ($s100.Count -ne 1) { throw "expected one scenario 100, found $($s100.Count)" }
# 095 (an idle Teams Premium add-on) is the REAL second finding that gives a Copilot holder's row money beside its Copilot card, so the row is in the
# assessable set the Provisioned vs Used matrix is built from (a pure Copilot Active row with no money is not).
$s095 = @(Import-Scenarios -Path '__REPO__\scenarios' | Where-Object { $_._SourceFile -like '*095-Shelfware.ps1' })
if ($s095.Count -ne 1) { throw "expected one scenario 095, found $($s095.Count)" }
$baseSkus = @('SPE_E3', 'Microsoft_365_Copilot')
function New-CaCtx {
    param([string]$Upn, [bool]$Active, [string[]]$Skus = $baseSkus, $CopilotUsage = $null)
    $ctx = [UserContext]::new()
    $ctx.UPN = $Upn; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
    [decimal]$monthly = 0
    $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($sku in $Skus) {
        [void]$ctx.EffectiveSkuSet.Add($sku)
        foreach ($token in @(@($skuData.SuiteIncludes[$sku]) | Where-Object { $_ })) { [void]$ctx.EffectiveSkuSet.Add($token) }
        $monthly += [decimal](Get-SkuMonthlyPrice $sku)
    }
    $ctx.SkuList = [string[]]$Skus
    $ctx.AssignedSkus = ($Skus -join '; ')
    $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
    $ctx.LicenseFriendly = ($Skus -join '+')
    $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $skuData)
    $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
    $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 10
    $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
    $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 10
    $ctx.HasExchangeEntitlement = $true
    $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $Upn }
    $ctx.MissingDataSources = [string[]]@()
    $ctx.CopilotUsage = $CopilotUsage
    if ($Active) {
        $ctx.HasAnyActivity = $true; $ctx.EmailSend = 5; $ctx.EmailReceive = 7; $ctx.EmailRead = 4; $ctx.EmailTotal = 12; $ctx.TeamsChatMsg = 3
    } else {
        $ctx.HasAnyActivity = $false; $ctx.EmailSend = 0; $ctx.EmailReceive = 0; $ctx.EmailRead = 0; $ctx.EmailTotal = 0; $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
    }
    return $ctx
}
function New-CaTenant {
    param([bool]$WithCopilotData)
    $available = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
    if ($WithCopilotData) { $available += 'CopilotData' }
    return @{ SkuData = $skuData; AvailableData = [string[]]$available; ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true
              BusinessFamilyProvisioned = 0; UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} } }
}
function New-CaRealRow {
    # One holder through the REAL Evaluate of the given scenarios (100 alone unless told otherwise) and the REAL Build-UserRow. An audit entry is stamped by the real
    # Set-AuditLogContextFields on a tenant whose copilot family is confirmed only when -ConfirmedFamilies says so (the default is today's real state: none).
    param([string]$Upn, [bool]$Active, [bool]$WithCopilotData, $AuditEntry = $null, [string[]]$ConfirmedFamilies = @(), [bool]$CoverageConfirmed = $false,
          [string[]]$Skus = $baseSkus, $CopilotUsage = $null, $Scenarios = $s100)
    $ctx = New-CaCtx -Upn $Upn -Active $Active -Skus $Skus -CopilotUsage $CopilotUsage
    $tenant = New-CaTenant -WithCopilotData $WithCopilotData
    if ($null -ne $AuditEntry) {
        $family = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
        $tenant.AuditLogLoaded = $true
        $tenant.AuditLogProfile = @{ $Upn = $AuditEntry }
        $tenant.AuditLogFamilies = @{ powerapps = $family; flow = $family; copilot = $family }
        $tenant.AuditLogWindowDays = 90
        $tenant.AuditLogIngestionEnabled = $true
        $tenant.AuditLogCoverageConfirmed = $CoverageConfirmed
        $tenant.AuditLogConfirmedFamilies = [string[]]$ConfirmedFamilies
        Set-AuditLogContextFields -Ctx $ctx -Upn $Upn -Tenant $tenant
    }
    $recs = @(Invoke-Scenarios -Scenarios $Scenarios -Context $ctx -TenantContext $tenant)
    if ($recs.Count -lt 1) { throw "the scenarios wrote nothing for $Upn" }
    return (Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{})
}
$entry = @{ CopilotInteractions = 4817; CopilotDaysActive = 29; CopilotDaysVerified = $true; CopilotHosts = 'Teams 4817; Word 33'
            CopilotGroundedInteractions = 3141; CopilotPrompts = 2718; CopilotPromptsVerified = $true }
# The two stamped entries of the confirmed-family groups (the shape of a finalized profile entry): a holder the log shows PROMPTING (a verified prompt, no app in the
# usage report), and a holder the log shows interacting with Copilot WITHOUT a verified prompt.
$promptEntry = @{ CopilotInteractions = 12; CopilotDaysActive = 4; CopilotDaysVerified = $true; CopilotHosts = 'Teams 9; Word 3'
                  CopilotGroundedInteractions = 7; CopilotPrompts = 5; CopilotPromptsVerified = $true }
$interactionEntry = @{ CopilotInteractions = 8; CopilotDaysActive = 3; CopilotDaysVerified = $true; CopilotHosts = 'Teams 8'
                       CopilotGroundedInteractions = 0; CopilotPrompts = ''; CopilotPromptsVerified = $false }
$confirmed = @('copilot')
$tpSkus = @('SPE_E3', 'Microsoft_365_Copilot', 'Microsoft_Teams_Premium')
$usageReport = [PSCustomObject]@{ 'Report Refresh Date' = (Get-Date).ToString('yyyy-MM-dd'); 'Report Period' = '90'; 'Microsoft Teams Copilot Last Activity Date' = (Get-Date).AddDays(-2).ToString('yyyy-MM-dd'); 'Word Copilot Last Activity Date' = (Get-Date).AddDays(-5).ToString('yyyy-MM-dd') }
$out = [ordered]@{}
$out.wlUnmeasured = @(1..2 | ForEach-Object { New-CaRealRow -Upn "wlu$_@contoso.com" -Active $true -WithCopilotData $false })
$out.reclaimUnmeasured = @(1..2 | ForEach-Object { New-CaRealRow -Upn "rcu$_@contoso.com" -Active $false -WithCopilotData $false })
$out.wlMeasured = @(1..2 | ForEach-Object { New-CaRealRow -Upn "wlm$_@contoso.com" -Active $true -WithCopilotData $true })
$out.real = @(1..2 | ForEach-Object { New-CaRealRow -Upn "real$_@contoso.com" -Active $true -WithCopilotData $true -AuditEntry $entry })
# The audit-only ACTIVE form (Task 3's verified-prompt veto): an IDLE holder, nothing in the usage report, a verified prompt in a confirmed copilot family. Without the
# CopilotData token the card says the usage report was unavailable; with it (the report downloaded and silent) it says the report showed no activity.
$out.activeUnmeasured = @(1..2 | ForEach-Object { New-CaRealRow -Upn "veu$_@contoso.com" -Active $false -WithCopilotData $false -AuditEntry $promptEntry -ConfirmedFamilies $confirmed -CoverageConfirmed $true })
$out.activeMeasured = @(1..2 | ForEach-Object { New-CaRealRow -Upn "vem$_@contoso.com" -Active $false -WithCopilotData $true -AuditEntry $promptEntry -ConfirmedFamilies $confirmed -CoverageConfirmed $true })
# The matrix rows: the same verified-prompt holder with an idle Teams Premium add-on (095 books it, so the row has money and is in the matrix), a holder with
# confirmed Copilot interactions and no verified prompt (WATCHLIST), and a holder the usage report lists apps for (the master-identity control, with the same add-on).
$out.mxVeto = @(New-CaRealRow -Upn 'mxveto1@contoso.com' -Active $false -WithCopilotData $true -AuditEntry $promptEntry -ConfirmedFamilies $confirmed -CoverageConfirmed $true -Skus $tpSkus -Scenarios @($s095 + $s100))
$out.mxWatch = @(New-CaRealRow -Upn 'mxwatch1@contoso.com' -Active $true -WithCopilotData $true -AuditEntry $interactionEntry -ConfirmedFamilies $confirmed -CoverageConfirmed $true)
# Audit finding 31: web Chat alone (the shared Chat column lists it as an app), Edge alone and a date that cannot be read, in a run of their own.
function New-CaUse { param([hashtable]$Cells) $Cells['Report Refresh Date'] = '2026-12-14'; $Cells['Report Period'] = '90'; [PSCustomObject]$Cells }
$webChat = New-CaUse @{ 'Copilot Chat Last Activity Date' = '2026-12-10'; 'Copilot Chat Web Last Activity Date' = '2026-12-10' }
$edgeUse = New-CaUse @{ 'Edge Last Activity Date' = '2026-12-10' }
$unplaced = New-CaUse @{ 'Word Copilot Last Activity Date' = 'soon' }
$wordUse = New-CaUse @{ 'Word Copilot Last Activity Date' = '2026-12-10' }
$out.reviewUse = @(
    (New-CaRealRow -Upn 'ruweb@contoso.com' -Active $true -WithCopilotData $true -CopilotUsage $webChat)
    (New-CaRealRow -Upn 'ruedge@contoso.com' -Active $false -WithCopilotData $true -CopilotUsage $edgeUse)
    (New-CaRealRow -Upn 'rudate@contoso.com' -Active $true -WithCopilotData $true -CopilotUsage $unplaced)
    (New-CaRealRow -Upn 'ruidle@contoso.com' -Active $true -WithCopilotData $true)
    (New-CaRealRow -Upn 'ruword@contoso.com' -Active $true -WithCopilotData $true -CopilotUsage $wordUse -Skus $tpSkus -Scenarios @($s095 + $s100))
)
$out.mxUsage = @(New-CaRealRow -Upn 'mxusage1@contoso.com' -Active $true -WithCopilotData $true -CopilotUsage $usageReport -Skus $tpSkus -Scenarios @($s095 + $s100))
[System.IO.File]::WriteAllText('__OUT__', ($out | ConvertTo-Json -Depth 4), (New-Object System.Text.UTF8Encoding $false))
'@
                $body = $body.Replace('__REPO__', $repo).Replace('__OUT__', $childOut)
                try {
                    [System.IO.File]::WriteAllText($child, $body, (New-Object System.Text.UTF8Encoding $false))
                    $run = Invoke-CaProcess -FilePath 'pwsh' -Arguments @('-NoProfile', '-NonInteractive', '-File', $child) -TimeoutSec 300 -What 'the real-row child session'
                    if ($run.ExitCode -ne 0) { throw "real-row child failed (exit $($run.ExitCode)):`n$($run.Output)" }
                    if (-not (Test-Path $childOut)) { throw "real-row child wrote no JSON:`n$($run.Output)" }
                    return ([System.IO.File]::ReadAllText($childOut, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
                } finally {
                    Remove-Item -Path $child -Force -ErrorAction SilentlyContinue
                    Remove-Item -Path $childOut -Force -ErrorAction SilentlyContinue
                }
            }

            $script:caReal = Get-CaRealRows
            $script:caPageActiveUnmeasured = Invoke-CaPage -Rows @($script:caReal.activeUnmeasured) -NoSummary
            $script:caPageActiveMeasured = Invoke-CaPage -Rows @($script:caReal.activeMeasured) -NoSummary
            $script:caPageMxReal = Invoke-CaPage -Rows @(@($script:caReal.mxVeto) + @($script:caReal.mxWatch) + @($script:caReal.mxUsage)) -NoSummary
            $script:caPageWlUnmeasured = Invoke-CaPage -Rows @($script:caReal.wlUnmeasured) -NoSummary
            $script:caPageReclaimUnmeasured = Invoke-CaPage -Rows @($script:caReal.reclaimUnmeasured) -NoSummary
            $script:caPageWlMeasured = Invoke-CaPage -Rows @($script:caReal.wlMeasured) -NoSummary
            $script:caPageRealUnread = Invoke-CaPage -Rows @($script:caReal.real) -NoSummary
            $script:caRealNoColumns = @($script:caReal.real | Select-Object -Property * -ExcludeProperty 'Copilot Interactions', 'Copilot Prompts', 'Copilot Days Active', 'Copilot Hosts', 'Copilot Grounded Interactions')
            $script:caPageRealControl = Invoke-CaPage -Rows $script:caRealNoColumns -NoSummary
            $script:caPageRealMeasured = Invoke-CaPage -Rows @($script:caReal.real) -State $script:caMeasured
        }

        It 'the rows are what the scenario writes: the unmeasured WATCHLIST card carries "(the Copilot usage report was unavailable)" and NOT "this run"; the RECLAIM card carries "this run"; the control carries neither' {
            foreach ($group in 'wlUnmeasured', 'reclaimUnmeasured', 'wlMeasured') {
                @($script:caReal.$group).Count | Should -Be 2 -Because "non-vacuity: the child session wrote two rows for $group, so the loops below really run"
            }
            foreach ($row in @($script:caReal.wlUnmeasured)) {
                $row.'All Tags' | Should -BeExactly 'COPILOT_WATCHLIST'
                $row.Assessment | Should -Match 'Copilot usage report was unavailable'
                $row.Assessment | Should -Not -Match 'Copilot usage report was unavailable this run' -Because 'this is the card the old literal never matched'
            }
            foreach ($row in @($script:caReal.reclaimUnmeasured)) {
                $row.'All Tags' | Should -BeExactly 'COPILOT_RECLAIM'
                $row.Assessment | Should -Match 'Copilot usage report was unavailable this run'
            }
            foreach ($row in @($script:caReal.wlMeasured)) {
                $row.'All Tags' | Should -BeExactly 'COPILOT_WATCHLIST'
                $row.Assessment | Should -Not -Match 'usage report was unavailable'
                $row.Assessment | Should -Match '(zero|no) Copilot activity' -Because 'non-vacuity: this is the WATCHLIST card of a run whose report was read (it says the holder shows no Copilot activity)'
            }
        }

        It 'T1: a run whose ONLY unmeasured cards are WATCHLIST cards reads as unmeasured (COPILOT_ROI.measured false)' {
            $roi = Get-CaRoi -Html $script:caPageWlUnmeasured
            $roi.total | Should -Be 2
            ($roi.measured -is [bool]) | Should -BeTrue
            $roi.measured | Should -BeFalse
        }

        It 'T1: the unmeasured RECLAIM form reads as unmeasured too, and the available-report WATCHLIST control reads as measured' {
            $reclaimFlag = (Get-CaRoi -Html $script:caPageReclaimUnmeasured).measured
            ($reclaimFlag -is [bool]) | Should -BeTrue -Because 'a missing key reads falsy: the flag must be there as a real [bool] before BeFalse means anything'
            $reclaimFlag | Should -BeFalse
            $control = (Get-CaRoi -Html $script:caPageWlMeasured).measured
            ($control -is [bool]) | Should -BeTrue
            $control | Should -BeTrue
        }

        It 'the availability flag is independent of the audit collection''s state: the unmeasured usage report reads unmeasured beside every audit state and the measured one measured' {
            foreach ($state in @($script:caMeasured, $script:caObservedPeriod, $script:caObservedCoverage)) {
                $unavailable = (Get-CaRoi -Html (Invoke-CaPage -Rows @($script:caReal.wlUnmeasured) -State $state)).measured
                ($unavailable -is [bool]) | Should -BeTrue -Because "a missing key reads falsy: the flag must be a real [bool] ($state)"
                $unavailable | Should -BeFalse -Because "an unavailable usage report is unavailable whatever the audit log says ($state)"
                (Get-CaRoi -Html (Invoke-CaPage -Rows @($script:caReal.wlMeasured) -State $state)).measured | Should -BeTrue -Because "a usage report that was read stays read ($state)"
            }
        }

        It 'an unmeasured usage report beside an Observed audit state: the modal says "not reported" AND shows the audit columns, each blank "not read" (node)' -Skip:(-not $script:hasNode) {
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html (Invoke-CaPage -Rows @($script:caReal.wlUnmeasured) -State $script:caObservedPeriod) -App 'Word')
            $parts.Heading | Should -BeExactly 'Copilot Word activity not reported'
            @($parts.Headers)[3..5] | Should -Be @('Audit log: Interactions', 'Audit log: Active days', 'Audit log: Hosts')
            $parts.Rows.Count | Should -Be 2
            foreach ($row in $parts.Rows) { @($row[3].Text, $row[4].Text, $row[5].Text) | Should -Be @('not read', 'not read', 'not read') -Because 'these holders carry no audit-log values: a blank count is not read, and so are the hosts beside it' }
        }

        It 'R3 / Q1: on the unmeasured page the gap modal says "not reported" and why, and claims no activity in the usage report (node)' -Skip:(-not $script:hasNode) {
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageWlUnmeasured -App 'Word')
            $parts.Heading | Should -BeExactly 'Copilot Word activity not reported'
            $parts.Subtitle | Should -BeExactly 'The Copilot usage report was unavailable this run, so no Word activity is reported for 2 of 2 holder(s)'
            @($parts.Headers) | Should -Be @('Name', 'Department', 'Active in (usage report)')
            $parts.Rows.Count | Should -Be 2
            foreach ($row in $parts.Rows) { $row[2].Text | Should -BeExactly 'not reported' }
            $modal = Invoke-CaModal -Html $script:caPageWlUnmeasured -App 'Word'
            $modal | Should -Not -BeLike '*in the usage report in*'
            $modal | Should -Not -BeLike '*No Copilot Word activity*'
            $modal | Should -Not -BeLike '*None*'
            # The Chat key already carries the product word: no "Copilot Copilot Chat".
            (Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageWlUnmeasured -App 'Chat')).Heading | Should -BeExactly 'Copilot Chat activity not reported'
            # The unmeasured RECLAIM page reads the same.
            (Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageReclaimUnmeasured -App 'Excel')).Heading | Should -BeExactly 'Copilot Excel activity not reported'
        }

        It 'R3: on the measured page the gap modal scopes its claim to the usage report, headed "Active in (usage report)", with "None" for a holder active in no app (node)' -Skip:(-not $script:hasNode) {
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageWlMeasured -App 'Word')
            $parts.Heading | Should -BeExactly 'No Copilot Word activity in the usage report'
            $parts.Subtitle | Should -BeExactly '2 of 2 Copilot holder(s) have no Copilot Word activity in the usage report in 90d'
            @($parts.Headers) | Should -Be @('Name', 'Department', 'Active in (usage report)')
            $parts.Rows.Count | Should -Be 2
            foreach ($row in $parts.Rows) { $row[2].Text | Should -BeExactly 'None' }
            (Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageWlMeasured -App 'Chat')).Heading | Should -BeExactly 'No Copilot Chat activity in the usage report'
        }

        It 'R1 on REAL rows: positive audit values stamped by the real stamper on an unconfirmed tenant are in the CSV and nowhere in the Unread page' {
            @($script:caReal.real).Count | Should -Be 2 -Because 'non-vacuity: the child session wrote two stamped rows, so the loop below really runs'
            foreach ($row in @($script:caReal.real)) {
                $row.'Copilot Interactions' | Should -Be 4817 -Because 'non-vacuity: the real row carries the positive value in its CSV column (an unconfirmed family keeps its positives)'
                $row.'Copilot Days Active' | Should -Be 29
                $row.'Copilot Hosts' | Should -BeExactly 'Teams 4817; Word 33'
                $row.'Copilot Grounded Interactions' | Should -Be 3141
                $row.'Copilot Prompts' | Should -Be 2718
            }
            foreach ($needle in @('4817', '3141', '2718', 'Word 33')) { $script:caPageRealUnread.Contains($needle) | Should -BeFalse -Because "$needle is in the CSV and the Unread page shows none" }
            $roi = Get-CaRoi -Html $script:caPageRealUnread
            foreach ($key in $script:caRoiKeys) { @($roi.PSObject.Properties.Name) | Should -Not -Contain $key }
            @(Get-CaHolders -Html $script:caPageRealUnread).Count | Should -Be 2 -Because 'non-vacuity: both real holders are embedded, so the loop below really runs'
            foreach ($holder in @(Get-CaHolders -Html $script:caPageRealUnread)) { foreach ($key in $script:caHolderKeys) { @($holder.PSObject.Properties.Name) | Should -Not -Contain $key } }
            (Get-CaConst -Html $script:caPageRealUnread -Name 'CP_HOLDERS') | Should -BeExactly (Get-CaConst -Html $script:caPageRealControl -Name 'CP_HOLDERS')
            (Get-CaRoiKey -Roi $roi) | Should -BeExactly (Get-CaRoiKey -Roi (Get-CaRoi -Html $script:caPageRealControl))
            # NON-VACUITY: the same real rows beside a state row carry the values.
            foreach ($needle in @('4817', '3141', '2718')) { $script:caPageRealMeasured.Contains($needle) | Should -BeTrue }
        }

        It 'R1 on REAL rows: the hero, the modal and the detail of the Unread page are those of the page without the columns, with no audit note, column or block (node)' -Skip:(-not $script:hasNode) {
            $hero = Invoke-CaHero -Html $script:caPageRealUnread
            $hero | Should -BeLike '*Ever used (90d)*' -Because 'non-vacuity: the hero really rendered'
            $hero | Should -BeExactly (Invoke-CaHero -Html $script:caPageRealControl)
            $hero | Should -Not -BeLike '*cp-nodata*'
            $hero | Should -Not -BeLike '*Median interactions*'
            $modal = Invoke-CaModal -Html $script:caPageRealUnread -App 'Word'
            $modal | Should -BeLike '*<table class="lsort"*' -Because 'non-vacuity: the modal really rendered'
            $modal | Should -BeExactly (Invoke-CaModal -Html $script:caPageRealControl -App 'Word')
            $detail = Invoke-CaDetail -Html $script:caPageRealUnread -Upn 'real1@contoso.com'
            $detail | Should -Match '^<h2>.+</h2>$' -Because 'non-vacuity: the holder is in USERS, so the detail drew its modal, and nothing is appended in the Unread state'
        }

        # ---- Task 3's audit-only ACTIVE form (the verified-prompt veto): T1 and the matrix, on rows the real scenario 100 wrote ----
        It 'T1 on the audit-only ACTIVE form, the rows are what the scenario writes: a verified prompt and no app in the usage report is COPILOT_ACTIVE, and its lead says "unavailable this run" without the CopilotData token and "showed no Copilot activity" with it' {
            foreach ($group in 'activeUnmeasured', 'activeMeasured') {
                @($script:caReal.$group).Count | Should -Be 2 -Because "non-vacuity: the child session wrote two rows for $group, so the loops below really run"
            }
            foreach ($row in @($script:caReal.activeUnmeasured)) {
                $row.'All Tags' | Should -BeExactly 'COPILOT_ACTIVE' -Because 'the veto alone made the idle holder active: no reclaim card, no watchlist card'
                $row.'Copilot Active Apps' | Should -BeExactly '' -Because 'that CSV column reports the usage report, and the report listed no app'
                $row.'Copilot Prompts' | Should -Be 5 -Because 'the real stamper wrote the verified prompt this card is built from'
                $row.Assessment | Should -BeLike 'M365 Copilot license assigned. The Copilot usage report was unavailable this run. The audit log shows 12 Copilot interactions *5 prompts.*Monitor adoption depth for ROI.'
                $row.Assessment | Should -Not -BeLike '*showed no Copilot activity*'
            }
            foreach ($row in @($script:caReal.activeMeasured)) {
                $row.'All Tags' | Should -BeExactly 'COPILOT_ACTIVE'
                $row.'Copilot Active Apps' | Should -BeExactly ''
                $row.'Copilot Prompts' | Should -Be 5
                $row.Assessment | Should -BeLike 'M365 Copilot license assigned. The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions *5 prompts.*Monitor adoption depth for ROI.'
                $row.Assessment | Should -Not -BeLike '*unavailable*'
            }
        }

        It 'T1 on the audit-only ACTIVE form: a run whose ACTIVE cards say the usage report was unavailable reads as unmeasured, and the same holders with the report downloaded read as measured (COPILOT_ROI.measured)' {
            $unavailable = Get-CaRoi -Html $script:caPageActiveUnmeasured
            $unavailable.total | Should -Be 2
            ($unavailable.measured -is [bool]) | Should -BeTrue -Because 'a missing key reads falsy: the flag must be a real [bool] before BeFalse means anything'
            $unavailable.measured | Should -BeFalse
            $twin = Get-CaRoi -Html $script:caPageActiveMeasured
            $twin.total | Should -Be 2
            ($twin.measured -is [bool]) | Should -BeTrue
            $twin.measured | Should -BeTrue
        }

        It 'the availability flag of the audit-only ACTIVE form is independent of the audit collection''s state too: unmeasured beside every audit state, and the downloaded twin measured' {
            foreach ($state in @($script:caMeasured, $script:caObservedPeriod, $script:caObservedCoverage)) {
                $unavailable = (Get-CaRoi -Html (Invoke-CaPage -Rows @($script:caReal.activeUnmeasured) -State $state)).measured
                ($unavailable -is [bool]) | Should -BeTrue -Because "a missing key reads falsy: the flag must be a real [bool] ($state)"
                $unavailable | Should -BeFalse -Because "an unavailable usage report is unavailable whatever the audit log says ($state)"
                $twin = (Get-CaRoi -Html (Invoke-CaPage -Rows @($script:caReal.activeMeasured) -State $state)).measured
                ($twin -is [bool]) | Should -BeTrue
                $twin | Should -BeTrue -Because "a usage report that was read stays read ($state)"
            }
        }

        It 'on the audit-only ACTIVE form the gap modal follows the flag: an unavailable report reads "not reported" and why (node)' -Skip:(-not $script:hasNode) {
            $parts = Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageActiveUnmeasured -App 'Word')
            $parts.Heading | Should -BeExactly 'Copilot Word activity not reported'
            $parts.Subtitle | Should -BeExactly 'The Copilot usage report was unavailable this run, so no Word activity is reported for 2 of 2 holder(s)'
            $parts.Rows.Count | Should -Be 2
            foreach ($row in $parts.Rows) { $row[2].Text | Should -BeExactly 'not reported' }
            $twin = Get-CaModalParts -Markup (Invoke-CaModal -Html $script:caPageActiveMeasured -App 'Word')
            $twin.Heading | Should -BeExactly 'No Copilot Word activity in the usage report' -Because 'the same holders with the report downloaded: the claim is scoped to the usage report'
        }

        It 'the matrix rows are what the scenario writes: the verified-prompt holder is COPILOT_ACTIVE with a blank apps column beside a money-bearing 095 finding, the interaction-only holder is WATCHLIST, the usage-report holder lists its apps' {
            foreach ($group in 'mxVeto', 'mxWatch', 'mxUsage') {
                @($script:caReal.$group).Count | Should -Be 1 -Because "non-vacuity: the child session wrote the one $group row, so the checks below really run"
            }
            $veto = @($script:caReal.mxVeto)[0]
            @($veto.'All Tags' -split ';\s*') | Should -Contain 'COPILOT_ACTIVE'
            @($veto.'All Tags' -split ';\s*') | Should -Contain 'INACTIVE_ADDON' -Because 'the real 095 finding is what gives the row money'
            $veto.'Copilot Active Apps' | Should -BeExactly '' -Because 'the veto alone made the holder active: the usage report listed no app'
            ((ConvertTo-StableDecimal $veto.'Estimated Annual Savings (EUR)')) | Should -BeGreaterThan 0
            $veto.'Assessment Category' | Should -Not -BeExactly 'Copilot Active' -Because 'the primary is the money-bearing finding, so the row is no pure Copilot Active row and is in the matrix'
            $veto.Assessment | Should -BeLike '*M365 Copilot license assigned. The usage report showed no Copilot activity. The audit log shows 12 Copilot interactions*5 prompts.*'
            $watch = @($script:caReal.mxWatch)[0]
            $watch.'All Tags' | Should -BeExactly 'COPILOT_WATCHLIST'
            $watch.'Copilot Active Apps' | Should -BeExactly ''
            $watch.'Copilot Interactions' | Should -Be 8 -Because 'the log saw Copilot interactions for this holder ...'
            $watch.'Copilot Prompts' | Should -BeExactly '' -Because '... and no verified prompt'
            $watch.Assessment | Should -BeLike '*The audit log shows 8 Copilot interactions observed in the last 90 days. None of the Copilot interactions is a verified prompt.*'
            $usage = @($script:caReal.mxUsage)[0]
            @($usage.'All Tags' -split ';\s*') | Should -Contain 'COPILOT_ACTIVE'
            @($usage.'All Tags' -split ';\s*') | Should -Contain 'INACTIVE_ADDON'
            $usage.'Copilot Active Apps' | Should -BeExactly 'Teams; Word' -Because 'the usage report listed these apps'
            $usage.Assessment | Should -BeLike '*M365 Copilot license assigned, active in: Teams (*), Word (*). Monitor adoption depth for ROI.'
        }

        It 'audit finding 31: use that does not establish the paid features is Review in the matrix and is not counted active, on rows the real scenario wrote' {
            $html = Invoke-CaPage -Rows @($script:caReal.reviewUse) -Extra @([PSCustomObject]@{ Tier = 'Copilot'; Category = 'Active Users (Copilot use confirmed)'; Users = '1'; 'Annual Amount (EUR)' = ''; 'Pct of Spend' = '' })
            @($script:caReal.reviewUse | Where-Object { $_.'User Principal Name' -eq 'ruweb@contoso.com' })[0].'Copilot Active Apps' | Should -BeExactly 'Chat' -Because 'the column keeps saying what the report lists'
            $users = @(Get-CaConst -Html $html -Name 'CAP_USERS' | ConvertFrom-Json)
            foreach ($case in @(@('ruweb', $false, 'Review'), @('ruedge', $false, 'Review'), @('rudate', $false, 'Review'), @('ruidle', $false, ''), @('ruword', $true, ''))) {
                $user = @($users | Where-Object { $_.upn -eq "$($case[0])@contoso.com" })
                $user.Count | Should -Be 1 -Because "$($case[0]) is in the matrix"
                $user[0].coU | Should -Be $case[1] -Because $case[0]
                $user[0].coI | Should -BeExactly $case[2] -Because $case[0]
            }
            $roi = Get-CaRoi -Html $html
            ($roi.total, $roi.active, $roi.reviewUse) | Should -Be @(5, 1, 3)
            @((Get-CaRoi -Html $script:caPageWlMeasured).PSObject.Properties.Name) | Should -Not -Contain 'reviewUse' -Because 'a run without such a holder keeps the page it had'
            if ($script:hasNode) {
                $labels = Get-CaMatrixLabels -Markup (Invoke-CaMatrix -Html $html)
                foreach ($case in @(@('ruweb', 'Review'), @('ruedge', 'Review'), @('rudate', 'Review'), @('ruidle', 'Unused'), @('ruword', 'Active'))) { @($labels["$($case[0])@contoso.com"])[5] | Should -BeExactly $case[1] -Because $case[0] }
                $hero = Invoke-CaHero -Html $html
                $hero | Should -BeLike '*Confirmed use (90d)*1 of 5 confirmed &middot; 3 more with other or uncertain use*'
                $hero | Should -BeLike '*Most Copilot licenses in this tenant show no confirmed use in the last 90d. 3 more holder(s) show other use*'
                $hero | Should -Not -BeLike '*ver used it*'
                $hero | Should -Not -BeLike '*no recorded use*'
            }
        }

        It 'the matrix flag on REAL rows: coU is true for the verified-prompt holder and for the usage-report holder, false for the confirmed WATCHLIST holder' {
            $users = @(Get-CaConst -Html $script:caPageMxReal -Name 'CAP_USERS' | ConvertFrom-Json)
            $users.Count | Should -Be 3 -Because 'non-vacuity: all three real rows are in the matrix, so the loop below really runs for each'
            foreach ($case in @(@('mxveto1@contoso.com', $true), @('mxwatch1@contoso.com', $false), @('mxusage1@contoso.com', $true))) {
                $user = @($users | Where-Object { $_.upn -eq $case[0] })
                $user.Count | Should -Be 1 -Because "$($case[0]) is in CAP_USERS"
                $user[0].co | Should -BeTrue -Because 'the row holds a Copilot licence, so the cell is Active or Unused and never N/A'
                ($user[0].coU -is [bool]) | Should -BeTrue
                $user[0].coU | Should -Be $case[1] -Because "$($case[0]) must read used = $($case[1])"
            }
        }

        It 'the page''s own matrix shows Copilot Active for the verified-prompt holder and the usage-report holder, and Unused for the confirmed WATCHLIST holder (Copilot interactions, no verified prompt) -- TODAY''S behaviour, pinned: the legend question for that holder waits for the owner (node)' -Skip:(-not $script:hasNode) {
            $labels = Get-CaMatrixLabels -Markup (Invoke-CaMatrix -Html $script:caPageMxReal)
            $labels.Count | Should -Be 3 -Because 'non-vacuity: the matrix drew a row for each real row'
            foreach ($case in @(@('mxveto1@contoso.com', 'Active'), @('mxwatch1@contoso.com', 'Unused'), @('mxusage1@contoso.com', 'Active'))) {
                $cells = @($labels[$case[0]])
                $cells.Count | Should -Be 6 -Because "$($case[0]) has the six workload cells, Copilot the last of them"
                $cells[5] | Should -BeExactly $case[1] -Because "$($case[0]): the Copilot cell"
            }
        }
    }

    Context 'the node harness has a hard timeout: a hung child process is killed and the test says what hung' {
        It 'kills a child process that outlives its time and fails with a message that names it (a timeout that cannot fire is no timeout) (node)' -Skip:(-not $script:hasNode) {
            $started = Get-Date
            { Invoke-CaProcess -FilePath 'node' -Arguments @('-e', 'setTimeout(function () {}, 120000)') -TimeoutSec 2 -What 'the hung probe' } |
                Should -Throw -ExpectedMessage '*the hung probe timed out after 2 seconds and was killed*'
            ((Get-Date) - $started).TotalSeconds | Should -BeLessThan 60
            if (Get-Command Get-CimInstance -ErrorAction SilentlyContinue) {
                $left = 1
                foreach ($attempt in 1..20) {
                    $left = @(Get-CimInstance Win32_Process -Filter "Name='node.exe'" | Where-Object { $_.CommandLine -like '*setTimeout(function () {}, 120000)*' }).Count
                    if ($left -eq 0) { break }
                    Start-Sleep -Milliseconds 250
                }
                $left | Should -Be 0 -Because 'the process tree is killed, not left sleeping for two minutes'
            }
        }

        It 'a child that finishes in time returns its exit code and its output (the harness is not just a timeout)' -Skip:(-not $script:hasNode) {
            $run = Invoke-CaProcess -FilePath 'node' -Arguments @('-e', 'console.log("out-" + (6 * 7)); console.error("err-line"); process.exit(3)') -TimeoutSec 30 -What 'the quick probe'
            $run.ExitCode | Should -Be 3
            $run.Output | Should -BeLike '*out-42*'
            $run.Output | Should -BeLike '*err-line*'
        }
    }

    Context 'splice pins: a value that is computed and never concatenated renders nothing (the PR #116 class)' {
        It 'the holder fields, the ROI keys, the KPI, its note and the audit columns and cells each reach the output' {
            $src = Get-Content -LiteralPath $script:scriptPath -Raw
            # PowerShell side: the five fields are assigned to the holder object that IS serialised, the median keys to the object that IS the const.
            $src | Should -Match '\$cpHolder\[''CpInteractions''\] = Get-CpAuditCount'
            $src | Should -Match '\[PSCustomObject\]\$cpHolder\r?\n\}\)\r?\n\$jsCpHolders = To-JsonString \$cpHolderJs'
            $src | Should -Match '\$copilotRoiFields\[''medianInteractions''\] = \$cpMedianInteractions'
            $src | Should -Match '\$copilotRoiFields\[''medianExcluded''\]\s+= \$cpMedianExcluded'
            $src | Should -Match '\$copilotRoiData = \[PSCustomObject\]\$copilotRoiFields'
            $src | Should -Match '\$jsCopilotRoi = To-JsonString \$copilotRoiData'
            # JavaScript side: each piece is read from its source AND spliced into the markup the browser gets.
            $src | Should -Match 'd\.medianInteractions'
            $src | Should -Match 'd\.medianExcluded'
            $src | Should -Match 'u\.CpInteractions'
            $src | Should -Match "kpiHtml \+ medianKpi \+ '</div>'"
            $src | Should -Match "\+ auditNote\r?\n\s+\+ '<div class=""cp-pipefoot"">'"
            $src | Should -Match "</th>' \+ auditHead \+ '</tr></thead><tbody>'"
            $src | Should -Match "\+ activeIn \+ '</td>'\r?\n\s+\+ auditCells\r?\n"
            $src | Should -Match "copilotAuditCell\(u\.CpDays\) \+ copilotAuditHostsCell\(u\)"
            $src | Should -Match "'<li>Hosts: ' \+ copilotAuditHostsView\(h\)\.html \+ '</li>'"
            $src | Should -Match "document\.getElementById\('modal-content'\)\.insertAdjacentHTML\('beforeend', auditHtml\)"
            $src | Should -Not -Match "modal-content'\)\.innerHTML \+=" -Because 'the detail appends its block without re-parsing the modal the page just drew'
        }

        It 'the availability flag matches the phrase every unavailable-report card shares, not the "this run" form' {
            $src = Get-Content -LiteralPath $script:scriptPath -Raw
            $src | Should -Match '\$copilotUsageMeasured = -not \(@\(\$copilotHolders\) \| Where-Object \{ \$_\.''Assessment'' -match ''Copilot usage report was unavailable'' \}'
            $src | Should -Not -Match 'Copilot usage report was unavailable this run'' \}'
        }
    }
}

# -- PR 2 of the display rows (owner decision 2026-11-09): the tiles follow each account's own tier and primary route --
# Owner, 2026-11-09: "Categories containing only one tier appear under that tier. Categories containing multiple tiers
# get separate rows under the relevant sections ... Each money-bearing account contributes exactly once: to its
# category-and-tier partition row when its primary route is savings or compliance, or to its tier's shared residual
# when its primary route is info." PR 1 made the executive summary and the .txt follow that rule; these tiles are the
# heatmap's and the Word report's side of it. The primary is resolved against the row's own category
# (Get-LoaPrimaryTag -Category), the route from TagDisplay's route map; a tile's exact money never passes through the
# whole-euro display figure.
Describe 'M365-Heatmap.ps1 -- tiles follow each account''s own tier and primary route (display rows PR 2)' {
    BeforeAll {
        function script:Get-Pr2Const {
            param([string]$Html, [string]$Name)
            $m = [regex]::Match($Html, "(?m)^const $Name\s*=\s*(.*);\s*$")
            if (-not $m.Success) { throw "const $Name not found" }
            return @($m.Groups[1].Value | ConvertFrom-Json -NoEnumerate)
        }
        function script:Get-Pr2Tile {
            param([array]$Tiles, [string]$Label)
            $hit = @($Tiles | Where-Object { $_.label -eq $Label })
            if ($hit.Count -ne 1) { throw "expected exactly one tile labelled '$Label', found $($hit.Count): $((@($Tiles | ForEach-Object { $_.label }) -join ' | '))" }
            return $hit[0]
        }
        # Category exact money = savings route + compliance route; never the rounded display figure.
        function script:Get-Pr2CategoryExact {
            param([array]$Tiles, [int]$Tier)
            [decimal]$sum = 0
            foreach ($t in $Tiles) { if ($t.PSObject.Properties['kind'] -and $t.kind -eq 'category' -and [int]$t.tier -eq $Tier) { $sum += (ConvertTo-StableDecimal $t.savingsExact) + (ConvertTo-StableDecimal $t.complianceSavings) } }
            return $sum
        }
        function script:Get-Pr2Residual {
            param([array]$Tiles, [int]$Tier)
            return @($Tiles | Where-Object { $_.PSObject.Properties['kind'] -and $_.kind -eq 'residual' -and [int]$_.tier -eq $Tier })
        }
        # Runs the page's own JavaScript in node against a stub DOM: clickTile(i) for the tiles named, returning what each
        # drill-down lists (rows, carrier rows marked with the dash) and the total it prints. -UsersOverride swaps the USERS
        # literal, to exercise an older embed without Tier and Primary. -Back opens the first listed account
        # (showTileUserDetail(0)) and then clicks the modal background, which returns to the tile: what is recorded is the
        # list shown after that return.
        function script:Invoke-Pr2Modal {
            param([string]$Html, [string[]]$Labels, [string]$UsersOverride, [switch]$Back)
            $blocks = [regex]::Matches($Html, '(?s)<script>(.*?)</script>')
            $js = @($blocks | Where-Object { $_.Groups[1].Value -match '(?m)^const USERS\s*=' })[0].Groups[1].Value
            if ($UsersOverride) { $js = [regex]::Replace($js, '(?m)^const USERS\s*=.*;\s*$', { param($m) "const USERS = $UsersOverride;" }) }
            $result = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-pr2-modal-$([guid]::NewGuid().ToString('N')).json")
            $jsFile = [System.IO.Path]::ChangeExtension($result, '.js')
            $stub = @'
const __boxes = {};
const __any = new Proxy(function () {}, { get: (t, p) => (p === Symbol.toPrimitive ? () => '' : __any), apply: () => __any, construct: () => __any, set: () => true });
function __box(id) {
  if (!__boxes[id]) {
    __boxes[id] = { id, innerHTML: '', textContent: '', value: '', style: {}, dataset: {}, __h: {},
      classList: { add() {}, remove() {}, toggle() {}, contains() { return false; } },
      setAttribute() {}, getAttribute() { return null; }, removeAttribute() {}, addEventListener(type, fn) { this.__h[type] = fn; }, appendChild() {}, insertAdjacentHTML() {},
      querySelector() { return __any; }, querySelectorAll() { return []; }, getBoundingClientRect() { return { left: 0, top: 0, right: 0, bottom: 0, width: 0, height: 0 }; } };
  }
  return __boxes[id];
}
var document = { getElementById: __box, querySelector: () => __any, querySelectorAll: () => [], addEventListener() {}, createElement: () => __box('__new' + Math.random()),
  documentElement: { getAttribute: () => 'dark', setAttribute() {}, style: {} }, body: __box('__body') };
var window = { innerWidth: 1200, innerHeight: 800, matchMedia: () => ({ matches: false }), addEventListener() {} };
var localStorage = { getItem: () => '1', setItem() {} };
var navigator = { clipboard: { writeText() {} } };
'@
            # -Back: showUserDetail arms the return with setTimeout(0), so the probe yields to the timer queue before it fires
            # the modal-box click handler the page registered (the stub records it), as a background click would.
            $backJs = if ($Back) {
                " showTileUserDetail(0); await new Promise(r => setTimeout(r, 5)); const mb = __box('modal-box');" +
                " if (!mb.__h.click) throw new Error('the page registered no modal-box click handler');" +
                " mb.__h.click.call(mb, { target: { closest: () => null }, stopPropagation() {} });"
            } else { '' }
            $probe = ";(async function(){ const want = $(ConvertTo-Json -InputObject @($Labels) -Compress); const out = {};" +
                " for (let i = 0; i < TILES.length; i++) { const t = TILES[i]; if (want.indexOf(t.label) < 0) continue; __box('modal-content').innerHTML = ''; clickTile(i);" +
                $backJs +
                " const h = __box('modal-content').innerHTML || ''; const body = (h.match(/<tbody>([\s\S]*?)<\/tbody>/) || ['', ''])[1];" +
                " const upns = (body.match(/font-size:11px;color:var\(--text-dim\)`">([^<]*)</g) || []).map(s => s.replace(/^.*`">/, '').replace(/<$/, ''));" +
                " out[t.label] = { rows: (body.match(/<tr /g) || []).length, carriers: (body.match(/Savings attributed under this user/g) || []).length," +
                " upns: upns, total: ((h.match(/Total (?:potential savings|savings from other findings): ([^<]*)/) || [null, null])[1]), html: h }; }" +
                " require('fs').writeFileSync($(ConvertTo-Json $result), JSON.stringify(out), 'utf8'); })().catch(e => { console.error(e); process.exit(1); });"
            try {
                [System.IO.File]::WriteAllText($jsFile, $stub + "`n" + $js + "`n" + $probe, [System.Text.UTF8Encoding]::new($false))
                $raw = (& node $jsFile 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0 -or -not (Test-Path $result)) { throw "node modal probe failed (exit $LASTEXITCODE):`n$raw" }
                return ([System.IO.File]::ReadAllText($result, [System.Text.Encoding]::UTF8) | ConvertFrom-Json)
            } finally { Remove-Item -LiteralPath $jsFile, $result -Force -ErrorAction SilentlyContinue }
        }

        # The owner's shape in miniature: Dormant at both tiers, a one-tier category whose definition says Tier 1, a group
        # holding savings-, compliance- and info-route primaries (the compliance one reached through the order-proxy
        # fallback both readers share), a category-aware primary behind a leading DATA_GAP, Copilot At Risk with money, a
        # zero-money review, a secondary carrier, and the plan's cents fixture at Tier 3.
        $script:pr2Rows = @(
            (New-HeatmapUserRow -Upn 'd1@c.com' -Name 'D1' -Category 'Dormant' -AllTags 'DORMANT' -Savings '300.10' -Tier '1')
            (New-HeatmapUserRow -Upn 'd2@c.com' -Name 'D2' -Category 'Dormant' -AllTags 'DORMANT' -Savings '40.25' -Tier '2')
            (New-HeatmapUserRow -Upn 's1@c.com' -Name 'S1' -Category 'Shelfware' -AllTags 'INACTIVE_ADDON' -Savings '60.00' -Tier '2')
            (New-HeatmapUserRow -Upn 'm1@c.com' -Name 'M1' -Category 'Shared Mailbox' -AllTags 'SHARED_MAILBOX' -Savings '100.00' -Tier '1')
            (New-HeatmapUserRow -Upn 'm2@c.com' -Name 'M2' -Category 'Shared Mailbox' -AllTags 'SHARED_MAILBOX_RETAIN; DUPLICATE' -Savings '30.00' -Tier '1')
            (New-HeatmapUserRow -Upn 'm3@c.com' -Name 'M3' -Category 'Shared Mailbox' -AllTags 'CA_COMPLIANCE; INACTIVE_ADDON' -Savings '7.50' -Tier '1')
            (New-HeatmapUserRow -Upn 'p1@c.com' -Name 'P1' -Category 'Power BI Activity Review' -AllTags 'DATA_GAP; PBI_SHELFWARE' -Savings '120.00' -Tier '2')
            (New-HeatmapUserRow -Upn 'c1@c.com' -Name 'C1' -Category 'Copilot At Risk' -AllTags 'COPILOT_WATCHLIST; DUPLICATE' -Savings '0.23' -Tier '2')
            (New-HeatmapUserRow -Upn 'a1@c.com' -Name 'A1' -Category 'Admin Review' -AllTags 'ADMIN_REVIEW' -Savings '0' -Tier '2')
            (New-HeatmapUserRow -Upn 'g1@c.com' -Name 'G1' -Category 'Never Signed In' -AllTags 'NEVER_SIGNED_IN; DORMANT' -Savings '55.00' -Tier '1')
            (New-HeatmapUserRow -Upn 'w1@c.com' -Name 'W1' -Category 'Windows License Waste' -AllTags 'WINDOWS_WASTE' -Savings '0.37' -Tier '3')
            (New-HeatmapUserRow -Upn 'k1@c.com' -Name 'K1' -Category 'Compliance Gap' -AllTags 'COMPLIANCE_GAP; INACTIVE_ADDON' -Savings '2.19' -Tier '3')
            (New-HeatmapUserRow -Upn 'k2@c.com' -Name 'K2' -Category 'Mailbox Storage Warning' -AllTags 'MAILBOX_STORAGE; DUPLICATE' -Savings '1.43' -Tier '3')
        )
        $script:pr2Html = Invoke-Heatmap -Rows $script:pr2Rows -Folder (Join-Path $TestDrive 'pr2-main')
        $script:pr2Tiles = Get-Pr2Const $script:pr2Html 'TILES'
        $script:pr2Users = Get-Pr2Const $script:pr2Html 'USERS'
    }

    It 'a category with accounts at two tiers gets one tile per tier, suffixed with its tier, each with that tier''s accounts and exact money' {
        $t1 = Get-Pr2Tile $script:pr2Tiles 'Dormant Accounts (Tier 1)'
        $t2 = Get-Pr2Tile $script:pr2Tiles 'Dormant Accounts (Tier 2)'
        $t1.base | Should -Be 'Dormant Accounts'
        $t2.base | Should -Be 'Dormant Accounts'
        [int]$t1.tier | Should -Be 1
        [int]$t2.tier | Should -Be 2
        (ConvertTo-StableDecimal $t1.savingsExact) | Should -Be 300.1d
        (ConvertTo-StableDecimal $t2.savingsExact) | Should -Be 40.25
        @($script:pr2Tiles | Where-Object { $_.label -eq 'Dormant Accounts' }).Count | Should -Be 0 -Because 'a split category has no unsuffixed tile'
    }

    It 'a category at one tier keeps its ordinary label and takes the ACCOUNTS'' tier, not its definition''s (Unused Add-Ons is defined at Tier 1; its cards are Tier 2)' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Unused Add-Ons'
        [int]$t.tier | Should -Be 2
        $t.kind | Should -Be 'category'
        (ConvertTo-StableDecimal $t.savingsExact) | Should -Be 60
    }

    It 'a truly empty predefined tile keeps its definition''s tier and ordinary label' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Automation Accounts'
        [int]$t.users | Should -Be 0
        [int]$t.tier | Should -Be 1
        $t.kind | Should -Be 'category'
    }

    It 'one category and tier holding savings-, compliance- and info-route primaries: each account''s money follows its OWN route (no group-wide shortcut)' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Shared Mailbox'
        [int]$t.tier | Should -Be 1
        (ConvertTo-StableDecimal $t.savingsExact) | Should -Be 100 -Because 'SHARED_MAILBOX books its own money'
        (ConvertTo-StableDecimal $t.complianceSavings) | Should -Be 7.50 -Because 'the compliance-route primary books on its category row'
        (ConvertTo-StableDecimal $t.residual) | Should -Be 30 -Because 'the retained mailbox is a review-only primary: its co-fired money is the residual''s'
        $t.countOnly | Should -BeFalse
        [int]$t.users | Should -Be 3
    }

    It 'the primary is resolved against the row''s own category: a leading DATA_GAP does not turn the Power BI saving into residual money' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Power BI Activity Review'
        (ConvertTo-StableDecimal $t.savingsExact) | Should -Be 120
        $u = @($script:pr2Users | Where-Object { $_.UPN -eq 'p1@c.com' })[0]
        $u.Primary | Should -Be 'PBI_SHELFWARE'
        "$($u.Tier)" | Should -Be '2'
    }

    It 'an auto tile claims only the tags its rows'' categories name: a leading DATA_GAP is not handed to the Power BI tile (category-aware primary, BF-141 class)' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Power BI Activity Review'
        @($t.tags) | Should -Contain 'PBI_SHELFWARE'
        @($t.tags) | Should -Not -Contain 'DATA_GAP' -Because 'with the tag-order proxy every DATA_GAP carrier would join this tile''s drill-down'
    }

    It 'Copilot At Risk has no monetary exception: its tile is count-only and its account''s EUR 0.23 is the Tier 2 residual''s' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Copilot At Risk'
        (ConvertTo-StableDecimal $t.savingsExact) | Should -Be 0
        (ConvertTo-StableDecimal $t.complianceSavings) | Should -Be 0
        (ConvertTo-StableDecimal $t.residual) | Should -Be 0.23d
        $t.countOnly | Should -BeTrue
        $t.PSObject.Properties['advisory'] | Should -BeNullOrEmpty -Because 'no advisory money bucket exists any more'
        $r = @(Get-Pr2Residual $script:pr2Tiles 2)
        $r.Count | Should -Be 1
        (ConvertTo-StableDecimal $r[0].savingsExact) | Should -Be 0.23d
    }

    It 'a zero-money review stays visible: Admin Review is a count-only tile with its account, and a zero residual does not hide it' {
        $t = Get-Pr2Tile $script:pr2Tiles 'Admin Review'
        [int]$t.users | Should -Be 1
        [int]$t.tier | Should -Be 2
        $t.countOnly | Should -BeTrue
        (ConvertTo-StableDecimal $t.savingsExact) | Should -Be 0
    }

    It 'the plan''s cents fixture at Tier 3: category exact EUR 2.56 (0.37 savings route + 2.19 compliance route), residual EUR 1.43, EUR 3.99 in all, each once' {
        (Get-Pr2CategoryExact $script:pr2Tiles 3) | Should -Be 2.56d
        $w = Get-Pr2Tile $script:pr2Tiles 'Windows License Review'
        (ConvertTo-StableDecimal $w.savingsExact) | Should -Be 0.37d
        [int]$w.savings | Should -Be 0 -Because 'the display figure rounds to whole euros; the exact field carries the cents'
        $k = Get-Pr2Tile $script:pr2Tiles 'Licensing Compliance'
        (ConvertTo-StableDecimal $k.complianceSavings) | Should -Be 2.19d
        (ConvertTo-StableDecimal $k.savingsExact) | Should -Be 0
        $r = @(Get-Pr2Residual $script:pr2Tiles 3)
        $r.Count | Should -Be 1
        (ConvertTo-StableDecimal $r[0].savingsExact) | Should -Be 1.43d
        ((Get-Pr2CategoryExact $script:pr2Tiles 3) + (ConvertTo-StableDecimal $r[0].savingsExact)) | Should -Be 3.99d
    }

    It 'each tier''s category exact money plus its residual tile equals the sum of that tier''s per-account savings, to the cent' {
        foreach ($tier in 1, 2, 3) {
            [decimal]$want = 0
            foreach ($row in $script:pr2Rows) { if ("$($row.'Assessment Tier')" -eq "$tier") { $want += [decimal]::Parse($row.'Estimated Annual Savings (EUR)', [System.Globalization.CultureInfo]::InvariantCulture) } }
            [decimal]$res = 0
            foreach ($r in (Get-Pr2Residual $script:pr2Tiles $tier)) { $res += (ConvertTo-StableDecimal $r.savingsExact) }
            ((Get-Pr2CategoryExact $script:pr2Tiles $tier) + $res) | Should -Be $want -Because "tier $tier"
        }
    }

    It 'a residual tile per tier with positive residual money: its own kind, tier, label and base, the money-bearing review-only accounts as its count, no further residual of its own' {
        $r1 = @(Get-Pr2Residual $script:pr2Tiles 1)[0]
        $r1.label | Should -Be 'Savings from other findings on review-only accounts (Tier 1)'
        $r1.base | Should -Be 'Savings from other findings on review-only accounts'
        (ConvertTo-StableDecimal $r1.savingsExact) | Should -Be 30
        (ConvertTo-StableDecimal $r1.complianceSavings) | Should -Be 0
        (ConvertTo-StableDecimal $r1.residual) | Should -Be 0
        [int]$r1.users | Should -Be 1
        $r1.key | Should -Be ''
        @($r1.tags).Count | Should -Be 0
        $r1.desc | Should -Match 'overlapping subset'
    }

    It 'no residual tile for a tier whose review-only accounts carry no money' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'x1@c.com' -Name 'X1' -Category 'Admin Review' -AllTags 'ADMIN_REVIEW' -Savings '0' -Tier '2')
            (New-HeatmapUserRow -Upn 'x2@c.com' -Name 'X2' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10' -Tier '1')
        )
        $tiles = Get-Pr2Const (Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pr2-nores')) 'TILES'
        @($tiles | Where-Object { $_.PSObject.Properties['kind'] -and $_.kind -eq 'residual' }).Count | Should -Be 0
        (Get-Pr2Tile $tiles 'Admin Review').countOnly | Should -BeTrue
    }

    It 'a money-bearing account with a missing or invalid tier is a validation failure (never the definition''s tier); the message names the count and category, never an account' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'secret.person@c.com' -Name 'Secret' -Category 'Dormant' -AllTags 'DORMANT' -Savings '50' -Tier '')
            (New-HeatmapUserRow -Upn 'y2@c.com' -Name 'Y2' -Category 'Dormant' -AllTags 'DORMANT' -Savings '10' -Tier '4')
        )
        $folder = Join-Path $TestDrive 'pr2-badtier'
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $rows | Export-Csv -Path (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        $err = $null
        try { & $script:scriptPath -OutputFolder $folder *> $null } catch { $err = $_ }
        $err | Should -Not -BeNullOrEmpty
        "$err" | Should -Match '2 money-bearing'
        "$err" | Should -Match 'Dormant'
        "$err" | Should -Not -Match 'secret\.person'
        @(Get-ChildItem $folder -Filter 'M365_OptimizationHeatmap_*.html').Count | Should -Be 0
    }

    It 'a zero-money account with a blank tier stays visible on its category''s home tile (counted, no money)' {
        $rows = @(
            (New-HeatmapUserRow -Upn 'z1@c.com' -Name 'Z1' -Category 'Admin Review' -AllTags 'ADMIN_REVIEW' -Savings '0' -Tier '')
        )
        $tiles = Get-Pr2Const (Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pr2-zerotier')) 'TILES'
        $t = Get-Pr2Tile $tiles 'Admin Review'
        [int]$t.users | Should -Be 1
        $t.home | Should -BeTrue
    }

    It 'secondary carriers sit on the home split only and add no money: a DORMANT carrier whose primary is Never Signed In is on Dormant Accounts (Tier 1), not Tier 2' {
        $t1 = Get-Pr2Tile $script:pr2Tiles 'Dormant Accounts (Tier 1)'
        $t2 = Get-Pr2Tile $script:pr2Tiles 'Dormant Accounts (Tier 2)'
        $t1.home | Should -BeTrue
        $t2.home | Should -BeFalse
        [int]$t1.users | Should -Be 2 -Because 'its Tier 1 primary and the carrier'
        [int]$t2.users | Should -Be 1 -Because 'its Tier 2 primary only'
        (ConvertTo-StableDecimal $t1.savingsExact) | Should -Be 300.1d -Because 'the carrier''s money is booked on Never Signed In'
    }

    It 'the tier suffix cannot create a duplicate tag tile: every tag is claimed through the base definition, one tile per tier' {
        @($script:pr2Tiles | Where-Object { $_.label -like 'Dormant Accounts*' }).Count | Should -Be 2
        @($script:pr2Tiles | Where-Object { $_.label -eq 'Dormant' -or $_.label -like 'Dormant (Tier*' }).Count | Should -Be 0
        @($script:pr2Tiles | Where-Object { @($_.tags) -contains 'DORMANT' -and $_.home }).Count | Should -Be 1 -Because 'the tag leg lives on the home split'
    }

    It 'an unclaimed tag whose label is a split auto tile''s attaches to that definition: no duplicate tile, its carrier on the home split only (Fable review: the label-attach path)' {
        # BIZ_BASIC_REVIEW's display label is 'Business Downgrade', the category of the auto tile its sibling BIZ_DOWNGRADE
        # rows open. It never wins a primary here, so the tag pass attaches it by label to the auto definition -- BEFORE the
        # split, so it must not reappear as a second 'Business Downgrade' tile, nor on both tiers.
        $rows = @(
            (New-HeatmapUserRow -Upn 'bd1@c.com' -Name 'BD1' -Category 'Business Downgrade' -AllTags 'BIZ_DOWNGRADE' -Savings '50' -Tier '2')
            (New-HeatmapUserRow -Upn 'bd2@c.com' -Name 'BD2' -Category 'Business Downgrade' -AllTags 'BIZ_DOWNGRADE' -Savings '70' -Tier '1')
            (New-HeatmapUserRow -Upn 'dc1@c.com' -Name 'DC1' -Category 'Dormant' -AllTags 'DORMANT; BIZ_BASIC_REVIEW' -Savings '30' -Tier '1')
        )
        $tiles = Get-Pr2Const (Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'pr2-labelattach')) 'TILES'
        @($tiles | Where-Object { $_.label -eq 'Business Downgrade' }).Count | Should -Be 0 -Because 'no unsuffixed duplicate tag tile'
        @($tiles | Where-Object { $_.label -like 'Business Downgrade (Tier *)' }).Count | Should -Be 2
        $carrying = @($tiles | Where-Object { @($_.tags) -contains 'BIZ_BASIC_REVIEW' })
        $carrying.Count | Should -Be 1
        $carrying[0].home | Should -BeTrue
        ([int](@($tiles | Where-Object { $_.label -like 'Business Downgrade (Tier *)' } | Measure-Object -Property users -Sum).Sum)) | Should -Be 3 -Because 'two primaries and one carrier, each counted once'
    }

    It 'USERS carries Tier and Primary for every embedded account' {
        foreach ($u in $script:pr2Users) {
            $u.PSObject.Properties['Tier'] | Should -Not -BeNullOrEmpty
            $u.PSObject.Properties['Primary'] | Should -Not -BeNullOrEmpty
        }
        (@($script:pr2Users | Where-Object { $_.UPN -eq 'm2@c.com' })[0]).Primary | Should -Be 'SHARED_MAILBOX_RETAIN'
    }

    It 'the Assessment Guide and tile descriptions look up the BASE label, so a split tile keeps its guide row' {
        $src = Get-Content -LiteralPath $script:scriptPath -Raw
        $src | Should -Match 'actionMap\[t\.base'
        $src | Should -Not -Match 'actionMap\[t\.label\]'
    }

    It 'a compliance tile with co-fired money carries the approved caption, and the residual tile its overlapping-count explanation' {
        $src = Get-Content -LiteralPath $script:scriptPath -Raw
        $src | Should -Match 'Savings from other findings on these accounts'
        $src | Should -Match 'overlapping subset'
    }

    Context 'the drill-down (the page''s own JavaScript in node)' -Skip:(-not $script:hasNode) {
        BeforeAll {
            $script:pr2Modal = Invoke-Pr2Modal -Html $script:pr2Html -Labels @('Dormant Accounts (Tier 1)', 'Dormant Accounts (Tier 2)', 'Savings from other findings on review-only accounts (Tier 1)', 'Savings from other findings on review-only accounts (Tier 2)', 'Shared Mailbox', 'Licensing Compliance', 'Power BI Activity Review')
        }
        It 'a split tile lists only its tier''s primaries (and, on the home split, the carriers marked with the dash)' {
            $m1 = $script:pr2Modal.'Dormant Accounts (Tier 1)'
            $m2 = $script:pr2Modal.'Dormant Accounts (Tier 2)'
            @($m1.upns) | Should -Contain 'd1@c.com'
            @($m1.upns) | Should -Contain 'g1@c.com'
            @($m1.upns) | Should -Not -Contain 'd2@c.com'
            [int]$m1.carriers | Should -Be 1
            @($m2.upns) | Should -Be @('d2@c.com')
            [int]$m2.carriers | Should -Be 0
            $m1.total | Should -Match '300'
            $m2.total | Should -Match '40'
        }
        It 'a residual tile lists only the money-bearing review-only primaries of its tier and totals their exact residual' {
            $r1 = $script:pr2Modal.'Savings from other findings on review-only accounts (Tier 1)'
            @($r1.upns) | Should -Be @('m2@c.com')
            $r1.total | Should -Match '30'
            $r2 = $script:pr2Modal.'Savings from other findings on review-only accounts (Tier 2)'
            @($r2.upns) | Should -Be @('c1@c.com') -Because 'the zero-money Admin Review account is not residual money'
        }
        It 'a mixed-route tile totals its savings- and compliance-route primaries and leaves the review-only one''s money to the residual' {
            $m = $script:pr2Modal.'Shared Mailbox'
            @($m.upns).Count | Should -Be 3
            $m.total | Should -Match '108' -Because '100.00 + 7.50, shown in whole euros'
        }
        It 'the drill-down reads the embedded Primary: the Power BI row behind a leading DATA_GAP totals its EUR 120 saving, as its tile does' {
            $m = $script:pr2Modal.'Power BI Activity Review'
            @($m.upns) | Should -Be @('p1@c.com')
            $m.total | Should -Match '120' -Because 'with the tag-order proxy the row would route info and the drill-down would contradict its tile'
        }
        It 'a compliance tile''s drill-down carries the approved caption' {
            $script:pr2Modal.'Licensing Compliance'.html | Should -Match 'Savings from other findings on these accounts'
        }
        It 'returning from an account opened in a residual tile''s list shows that list again, with its total (Codex on PR 2)' {
            $m = Invoke-Pr2Modal -Html $script:pr2Html -Back -Labels @('Savings from other findings on review-only accounts (Tier 1)', 'Dormant Accounts (Tier 2)')
            $r1 = $m.'Savings from other findings on review-only accounts (Tier 1)'
            @($r1.upns) | Should -Be @('m2@c.com') -Because 'the back navigation re-renders the residual tile, not a key/tag match that lists nobody'
            $r1.total | Should -Match '30'
            $r1.html | Should -Not -Match 'No matching users found'
            @($m.'Dormant Accounts (Tier 2)'.upns) | Should -Be @('d2@c.com') -Because 'a category tile still returns to its own list'
        }
        It 'an older embed without Tier and Primary still opens: the drill-down falls back to the tag-order route and every tier' {
            $old = @($script:pr2Users | ForEach-Object { $o = [ordered]@{}; foreach ($p in $_.PSObject.Properties) { if ($p.Name -notin 'Tier', 'Primary') { $o[$p.Name] = $p.Value } }; $o })
            $m = Invoke-Pr2Modal -Html $script:pr2Html -Labels @('Unused Add-Ons') -UsersOverride (ConvertTo-Json -InputObject $old -Depth 5 -Compress)
            @($m.'Unused Add-Ons'.upns) | Should -Contain 's1@c.com'
        }
    }
}

# Register item 59, owner decisions 85, 91, 102 and 107 (2027-01-02). Each finding of an account states its own saving, so the findings of ONE
# account can add up to more than the account's figure. The account popup says so where that can happen: two or more findings that BOOKED
# a saving, and a saving on the account. The page's own rows, function and popup are lifted out of the rendered page and RUN.
Describe 'M365-Heatmap.ps1 -- the overlap sentence under an account''s findings (node)' -Skip:(-not $script:hasNode) {
    BeforeAll {
        # 'Savings Breakdown' is the row's own record of what each finding booked (one TAG=amount pair for each finding that booked above
        # zero). The fixture helper does not write it, so these rows get it here. Export-Csv takes its header from the first row.
        function script:New-OvRow {
            param([string]$Upn, [string]$Name, [string]$AllTags, [string]$Savings, [string]$Breakdown)
            $row = New-HeatmapUserRow -Upn $Upn -Name $Name -Category 'Dormant' -AllTags $AllTags -Savings $Savings -Cost '400'
            $row | Add-Member -NotePropertyName 'Savings Breakdown' -NotePropertyValue $Breakdown
            return $row
        }
        $rows = @(
            (New-OvRow -Upn 'two@c.com' -Name 'Two Booked' -AllTags 'DORMANT;GUEST_REVIEW' -Savings '300' -Breakdown 'DORMANT=200.00;GUEST_REVIEW=100.00'),
            (New-OvRow -Upn 'note@c.com' -Name 'One Booked And A Note' -AllTags 'DORMANT;GUEST_REVIEW' -Savings '300' -Breakdown 'DORMANT=300.00'),
            (New-OvRow -Upn 'one@c.com' -Name 'One Finding' -AllTags 'DORMANT' -Savings '250' -Breakdown 'DORMANT=250.00'),
            (New-OvRow -Upn 'zero@c.com' -Name 'A Pair Of Zero' -AllTags 'DORMANT;GUEST_REVIEW' -Savings '200' -Breakdown 'DORMANT=200.00;GUEST_REVIEW=0.00'),
            (New-OvRow -Upn 'odd@c.com' -Name 'A Pair That Is No Amount' -AllTags 'DORMANT;GUEST_REVIEW' -Savings '200' -Breakdown 'DORMANT=200.00;GUEST_REVIEW=n/a; ;=5'),
            (New-OvRow -Upn 'empty@c.com' -Name 'An Empty Record' -AllTags 'DORMANT;GUEST_REVIEW' -Savings '200' -Breakdown '')
        )
        $script:ovHtml = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'overlap-note')
        $older = @(New-HeatmapUserRow -Upn 'old@c.com' -Name 'Older Export' -Category 'Dormant' -AllTags 'DORMANT;GUEST_REVIEW' -Savings '300' -Cost '400')
        $script:ovOlderHtml = Invoke-Heatmap -Rows $older -Folder (Join-Path $TestDrive 'overlap-note-older')
        $script:ovSentence = 'Savings of these findings can overlap. The account total counts each license once.'

        # The page's own rows, function and popup; only what the popup calls to format a value is a stand-in.
        function script:Get-OvPageJs {
            param([string]$Html)
            $lift = foreach ($p in @('const USERS\s+= [^\r\n]*',
                    'function accountOverlapNote\(findingCount, savings\) \{[\s\S]*?\r?\n\}',
                    'function showUserDetail\(u\) \{[\s\S]*?\r?\n\}')) {
                $m = [regex]::Match($Html, $p)
                if (-not $m.Success) { throw "could not lift '$p' out of the rendered HTML" }
                $m.Value
            }
            return @'
var __els = {};
var document = { getElementById: function (id) {
  if (!__els[id]) { __els[id] = { innerHTML: '', style: {}, dataset: {}, classList: { add: function () {}, remove: function () {} } }; }
  return __els[id];
} };
var activeTileIdx = -1;
function escHtml(s) { return String(s == null ? '' : s); }
function fmtEur(n) { return String(n); }
function pbiActivitySection() { return ''; } function admBadge() { return ''; } function routeBadge() { return ''; }
function renderCatBadge() { return ''; } function renderTags() { return ''; } function confChip() { return ''; }
function formatAccountAssessment() { return 'FINDINGS'; }
function formatAssessmentField(x) { return '<div id="assessment">' + x + '</div>'; }
'@ + "`n" + ($lift -join "`n") + "`n" + @'
var S = 'Savings of these findings can overlap. The account total counts each license once.';
function row(upn) { var u = USERS.filter(function (x) { return x.UPN === upn; })[0]; if (!u) { throw new Error('no row ' + upn); } return u; }
function popup(u) {
  showUserDetail(u);
  var html = document.getElementById('modal-content').innerHTML;
  var at = html.indexOf('<div id="assessment">FINDINGS</div>');
  return { shown: html.split(S).length - 1, assessment: at >= 0, after: at >= 0 && html.indexOf(S) > at };
}
'@
        }
        function script:Invoke-OvJs {
            param([string]$Js, [string]$Call)
            $tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-overlap-$([guid]::NewGuid().ToString('N')).js")
            try {
                [System.IO.File]::WriteAllText($tmp, ($Js + "`nconsole.log(JSON.stringify($Call));"), [System.Text.Encoding]::UTF8)
                $raw = (& node $tmp 2>&1 | Out-String)
                if ($LASTEXITCODE -ne 0) { throw "node harness failed (exit $LASTEXITCODE):`n$raw" }
                return ($raw.Trim() | ConvertFrom-Json)
            } finally { Remove-Item -Path $tmp -Force -ErrorAction SilentlyContinue }
        }
        $script:ovJs = Get-OvPageJs -Html $script:ovHtml
        $script:ovOlderJs = Get-OvPageJs -Html $script:ovOlderHtml
        $script:ovFnJs = [regex]::Match($script:ovHtml, 'function accountOverlapNote\(findingCount, savings\) \{[\s\S]*?\r?\n\}').Value
    }

    It 'the function: booked findings <Count>, saving <Savings>: the sentence shows = <Shown>' -ForEach @(
        @{ Count = '2'; Savings = "'300'"; Shown = $true }
        @{ Count = '3'; Savings = '0.5'; Shown = $true }
        @{ Count = '2'; Savings = '1234.56'; Shown = $true }
        @{ Count = '1'; Savings = "'300'"; Shown = $false }
        @{ Count = '0'; Savings = '300'; Shown = $false }
        @{ Count = '2'; Savings = '0'; Shown = $false }
        @{ Count = '2'; Savings = "''"; Shown = $false }
        @{ Count = '2'; Savings = 'undefined'; Shown = $false }
        @{ Count = 'undefined'; Savings = '300'; Shown = $false }
        @{ Count = 'null'; Savings = '300'; Shown = $false }
    ) {
        $script:ovFnJs | Should -Not -BeNullOrEmpty
        $out = Invoke-OvJs -Js $script:ovFnJs -Call "accountOverlapNote($Count, $Savings)"
        if ($Shown) {
            $out | Should -BeLike '<p *'
            $out.Contains($script:ovSentence) | Should -BeTrue -Because 'the approved sentence, word for word'
            ([regex]::Matches($out, [regex]::Escape($script:ovSentence))).Count | Should -Be 1
        } else {
            $out | Should -BeExactly '' -Because 'fewer than two booked findings, or no saving, cannot overlap'
        }
    }

    It 'the page''s row carries the number of findings that booked a saving: <Upn> = <Booked>' -ForEach @(
        @{ Upn = 'two@c.com'; Booked = 2 }
        @{ Upn = 'note@c.com'; Booked = 1 }
        @{ Upn = 'one@c.com'; Booked = 1 }
        @{ Upn = 'zero@c.com'; Booked = 1 }
        @{ Upn = 'odd@c.com'; Booked = 1 }
        # The column is there and the cell is empty: that is a count of zero, not an unknown count.
        @{ Upn = 'empty@c.com'; Booked = 0 }
    ) {
        $u = Invoke-OvJs -Js $script:ovJs -Call "(function () { var u = row('$Upn'); return { booked: u.SavingFindings, tags: Array.isArray(u.RawTags) ? u.RawTags.length : 1 }; })()"
        $u.booked | Should -Be $Booked -Because 'a pair counts when its amount is a number above zero; the number of tags does not decide it'
    }

    It 'the popup of the account with two booked findings ends its findings with the sentence, once' {
        $out = Invoke-OvJs -Js $script:ovJs -Call "popup(row('two@c.com'))"
        $out.assessment | Should -BeTrue -Because 'the stand-in assessment is in the popup, so the popup rendered'
        $out.shown | Should -Be 1
        $out.after | Should -BeTrue -Because 'the sentence follows the findings'
    }

    It 'the popup of <Case> renders without the sentence' -ForEach @(
        @{ Case = 'two findings of which one booked a saving'; Call = "popup(row('note@c.com'))" }
        @{ Case = 'one finding'; Call = "popup(row('one@c.com'))" }
        @{ Case = 'two findings of which one has a pair of zero'; Call = "popup(row('zero@c.com'))" }
        @{ Case = 'two findings of which one has a pair that is no amount'; Call = "popup(row('odd@c.com'))" }
        @{ Case = 'two findings and an empty record'; Call = "popup(row('empty@c.com'))" }
        @{ Case = 'two booked findings and a saving of 0'; Call = "popup(Object.assign({}, row('two@c.com'), { Savings: 0 }))" }
        @{ Case = 'two booked findings and no saving field'; Call = "popup(Object.assign({}, row('two@c.com'), { Savings: undefined }))" }
    ) {
        $out = Invoke-OvJs -Js $script:ovJs -Call $Call
        $out.assessment | Should -BeTrue -Because 'the popup still renders'
        $out.shown | Should -Be 0
    }

    It 'an older export without the record: the row says so with null, and the popup renders without the sentence' {
        $u = Invoke-OvJs -Js $script:ovOlderJs -Call "(function () { var u = row('old@c.com'); return { isNull: u.SavingFindings === null, tags: u.RawTags.length, saving: Number(u.Savings) }; })()"
        $u.isNull | Should -BeTrue -Because 'an unknown count must not read as a count'
        $u.tags | Should -Be 2
        $u.saving | Should -Be 300
        $out = Invoke-OvJs -Js $script:ovOlderJs -Call "popup(row('old@c.com'))"
        $out.assessment | Should -BeTrue
        $out.shown | Should -Be 0 -Because 'two findings and a saving are not enough: the sentence needs two BOOKED findings'
    }

    It 'the popup reads the row''s own count, after the assessment' {
        $fn = [regex]::Match($script:ovHtml, 'function showUserDetail\(u\) \{[\s\S]*?\r?\n\}').Value
        $fn | Should -Not -BeNullOrEmpty
        $fn.Contains('${formatAssessmentField(formatAccountAssessment(u))}${accountOverlapNote(u.SavingFindings, u.Savings)}') |
            Should -BeTrue -Because 'the sentence follows the findings and reads the booked findings and the saving of this account'
    }

    It 'the sentence is in the page once, inside the function, and never as static text' {
        ([regex]::Matches($script:ovHtml, [regex]::Escape($script:ovSentence))).Count | Should -Be 1
    }
}
