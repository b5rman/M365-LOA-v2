# HeatmapHtml.Tests.ps1 -- fixture-driven KPI reconciliation tests for M365-Heatmap.ps1.
# Fixture-driven: tiny CSVs in TestDrive (must NOT depend on the gitignored output/ folder).
# Covers audit #4 (Copilot-Active rows with secondary savings must count in the headline
# savings KPI) and crit gap 6 (the same rows' Tier-3 compliance cost must count too), so
# the heatmap reconciles with the exec summary and remediation plan.
BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\M365-Heatmap.ps1"

    # The heatmap runs under Set-StrictMode -Version 2, so a fixture row must carry EVERY
    # column the script reads off the user CSV -- a missing property would throw.
    function script:New-HeatmapUserRow {
        param(
            [string]$Upn, [string]$Name, [string]$Category, [string]$AllTags,
            [string]$Savings = '0', [string]$CompCost = '0', [string]$Cost = '0',
            [string]$Recommendation = 'Review whether the license is still needed.',
            [string]$Licenses = 'Microsoft 365 E3',
            [string]$Tier = ''
        )
        [PSCustomObject][ordered]@{
            'User Principal Name'              = $Upn
            'Display Name'                     = $Name
            'Department'                       = 'IT'
            'Recommendation Category'          = $Category
            'Recommendation'                   = $Recommendation
            'Recommendation Tier'              = $Tier
            'All Tags'                         = $AllTags
            'Annual License Cost (EUR)'        = $Cost
            'Estimated Annual Savings (EUR)'   = $Savings
            'Estimated Compliance Cost (EUR)'  = $CompCost
            'License Friendly Names'           = $Licenses
            'Assigned Licenses'                = $Licenses
            'Admin Privilege Level'            = ''
            'Copilot Active Apps'              = ''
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
        }
    }

    function script:Invoke-Heatmap {
        param([array]$Rows, [string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $csv = Join-Path $Folder "M365_LicenseOptimization_$Ts.csv"
        $Rows | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
        & $script:scriptPath -OutputFolder $Folder *> $null
        $html = Get-ChildItem $Folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1
        if (-not $html) { throw 'heatmap produced no HTML file' }
        return (Get-Content $html.FullName -Raw)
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

    It 'A Copilot-Active row''s secondary savings are traceable in a tile (not just the KPI)' {
        # audit #4/gap6 completion: the KPI counts the 234, so a tile must account for it too --
        # otherwise the headline shows euros that no tile/drill-down can explain.
        $rows = @(
            (New-HeatmapUserRow -Upn 'a@c.com' -Name 'Alice' -Category 'Disabled Account' -AllTags 'DISABLED_ACCOUNT' -Savings '500')
            (New-HeatmapUserRow -Upn 'b@c.com' -Name 'Bob' -Category 'Copilot Active' -AllTags 'COPILOT_ACTIVE;DEFENDER_OVERLAP' -Savings '234' -Tier '2' -Licenses 'Microsoft 365 E5; Microsoft 365 Copilot')
        )
        $html = Invoke-Heatmap -Rows $rows -Folder (Join-Path $TestDrive 'kpi-trace')
        $m = [regex]::Match($html, 'const TILES\s*=\s*(\[.*?\]);')
        $m.Success | Should -BeTrue
        $tiles = $m.Groups[1].Value | ConvertFrom-Json
        $cpTile = $tiles | Where-Object { $_.label -eq 'Copilot Active' } | Select-Object -First 1
        $cpTile | Should -Not -BeNullOrEmpty -Because 'Copilot-Active rows must surface as a tile'
        [decimal]$cpTile.savings | Should -Be 234 -Because 'the secondary savings must be traceable in the tile'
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
