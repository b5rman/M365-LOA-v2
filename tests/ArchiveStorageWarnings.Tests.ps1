using module ..\modules\Classes.psm1

$script:aswHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force
    $script:aswSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:aswAllScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:aswScenario = ($script:aswAllScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' })

    function script:New-AswTenant {
        return @{
            SkuData = $script:aswSkuData
            AvailableData = @('ActivityData')
            UserDisabledPlansMap = @{ 'archive-warning@contoso.com' = @() }
            # Audit finding 37: the test tenant read every DLP policy and found none, so no Exchange DLP right is at stake.
            ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $false; SensitivityLabelsLoaded = $false; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{} }
        }
    }

    function script:New-AswContext {
        param([string[]]$Skus, [decimal]$ArchiveSizeMB)
        $ctx = [UserContext]::new()
        $ctx.UPN = 'archive-warning@contoso.com'
        $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = [string[]]$Skus
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Skus) { [void]$ctx.EffectiveSkuSet.Add($sku) }
        $ctx.MailboxSizeMB = [decimal]100
        $ctx.ArchiveSizeMB = $ArchiveSizeMB
        $ctx.EmailTotal = 1; $ctx.EmailSend = 1; $ctx.EmailReceive = 0
        $ctx.EmailRead = 0; $ctx.TeamsTotal = 0; $ctx.ODTotal = 0; $ctx.SPTotal = 0
        $ctx.HasAnyActivity = $true
        return $ctx
    }

    function script:Get-AswArchiveRec {
        param($Ctx, $PriorResults = @{})
        return @(& $script:aswScenario.Evaluate $Ctx $PriorResults (New-AswTenant) | Where-Object { $_.Tag -eq 'ARCHIVE_STORAGE' })
    }

    function script:Set-AswEffectiveSkuSet {
        param([UserContext]$Ctx, [string[]]$DisabledPlans = @())
        $Ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Ctx.SkuList) {
            [void]$Ctx.EffectiveSkuSet.Add($sku)
            if ($script:aswSkuData.SuiteIncludes.ContainsKey($sku)) {
                foreach ($included in $script:aswSkuData.SuiteIncludes[$sku]) {
                    if ($included -notin $DisabledPlans) { [void]$Ctx.EffectiveSkuSet.Add($included) }
                }
            }
        }
    }

    function script:New-AswPipelineContext {
        param([string[]]$Skus, [decimal]$ArchiveSizeMB = 92160)
        $ctx = New-AswContext -Skus $Skus -ArchiveSizeMB $ArchiveSizeMB
        $ctx.AnnualCost = [decimal]200; $ctx.MonthlyCost = [decimal]([math]::Round(200 / 12, 2))
        $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2026-09-01'; $ctx.DaysSinceSignIn = 9
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.MailboxSizeMB = [decimal]50000; $ctx.HasExchangeEntitlement = $true
        $ctx.EmailApp = [PSCustomObject]@{ 'Outlook For Windows' = 'true'; 'POP3 App' = 'False'; 'IMAP4 App' = 'False'; 'SMTP App' = 'False' }
        Set-AswEffectiveSkuSet -Ctx $ctx
        return $ctx
    }

    function script:New-AswPipelineTenant {
        $t = New-AswTenant
        $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        $t.Lookups = @{ Activations = @{} }
        $t.ReportPeriod = 'D90'; $t.InactiveSignInDays = 30; $t.MdoCoverageChecked = $true
        return $t
    }

    function script:Invoke-AswPipeline {
        param([UserContext]$Ctx, [hashtable]$Tenant = (New-AswPipelineTenant))
        return @(Invoke-Scenarios -Scenarios $script:aswAllScenarios -Context $Ctx -TenantContext $Tenant)
    }

    function script:New-AswHeatmapRow {
        param([string]$Recommendation, [string]$Tags = 'ARCHIVE_STORAGE')
        return [PSCustomObject][ordered]@{
            'User Principal Name' = 'archive-warning@contoso.com'; 'Display Name' = 'Archive Warning'
            'Department' = 'IT'; 'Assessment Category' = 'Archive Storage Warning'; 'Assessment Confidence' = 'Review'
            'Assessment' = $Recommendation; 'Assessment Tier' = '2'; 'All Tags' = $Tags
            'Annual License Cost (EUR)' = '100'; 'Estimated Annual Savings (EUR)' = '0'; 'Estimated Compliance Cost (EUR)' = '0'
            'License Friendly Names' = 'Exchange Online Plan 2'; 'Assigned Licenses' = 'EXCHANGEENTERPRISE'
            'Admin Privilege Level' = ''; 'Copilot Active Apps' = ''; 'Has Exchange License' = 'True'; 'Exchange Intensity' = 'Low'
            'Has Teams License' = 'False'; 'Teams Intensity' = ''; 'No Desktop Apps' = 'True'; 'Uses Desktop Apps' = 'False'
            'Has OneDrive License' = 'False'; 'OneDrive Intensity' = ''; 'Has SharePoint License' = 'False'; 'SharePoint Intensity' = ''
            'Mailbox Location' = 'Cloud'; 'Power BI Role' = 'Unmeasured'; 'Power BI Events' = ''; 'Power BI Last Activity' = ''
            'Power BI Clients' = ''; 'Power BI Entitlement' = 'Unknown'
        }
    }

    function script:Get-AswJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start)
        $to = $Html.IndexOf($End, $from)
        if ($from -lt 0 -or $to -lt $from) { throw "Rendered heatmap did not contain $Start" }
        return $Html.Substring($from, $to - $from)
    }

    function script:Invoke-AswRenderedFormat {
        param([string]$Recommendation)
        $folder = Join-Path $TestDrive ('archive-render-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $csv = Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv'
        (New-AswHeatmapRow -Recommendation $Recommendation) | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding UTF8
        & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $js = @(
            Get-AswJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-AswJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-AswJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-AswJsBlock $html 'function cleanBody(s)' '// ── Subscription Alerts'
            Get-AswJsBlock $html 'function extractAmount(body)' '// Label → border'
            Get-AswJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-AswJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-AswJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-AswJsBlock $html 'function formatRec(raw, tags, category)' '// ── Dashboard rendering'
            "require('fs').writeFileSync(" + ((Join-Path $folder 'rendered.json') | ConvertTo-Json -Compress) + ", JSON.stringify(formatRec(" + ($Recommendation | ConvertTo-Json -Compress) + ", ['ARCHIVE_STORAGE'], 'Archive Storage Warning')), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $folder 'format-card.js'
        [IO.File]::WriteAllText($scriptPath, $js, (New-Object Text.UTF8Encoding $false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "Actual emitted formatRec failed: $raw" }
        $resultPath = Join-Path $folder 'rendered.json'
        if (-not (Test-Path -LiteralPath $resultPath)) { throw "Actual emitted formatRec wrote no result: $raw" }
        return [IO.File]::ReadAllText($resultPath, [Text.Encoding]::UTF8) | ConvertFrom-Json
    }

    function script:Invoke-AswHeatmapHtml {
        param([array]$Rows)
        $folder = Join-Path $TestDrive ('archive-heatmap-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $Rows | Export-Csv -LiteralPath (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        return Get-Content -Raw -LiteralPath $htmlPath
    }

    function script:Get-AswEmittedRoute {
        param([string]$Html, [string[]]$Tags)
        $routeMap = Get-AswJsBlock $Html 'const TAG_ROUTE_MAP =' 'const TAG_NEVER_PRIMARY_WITH_PEERS ='
        $neverMap = Get-AswJsBlock $Html 'const TAG_NEVER_PRIMARY_WITH_PEERS =' 'const TAG_LABEL_STYLE_MAP ='
        $routeOf = Get-AswJsBlock $Html 'const TAG_ROUTE_MAP_UC = {};' 'let tileCents = 0'
        $path = Join-Path $TestDrive ('archive-route-' + [guid]::NewGuid().ToString('N') + '.js')
        $result = "$path.json"
        $js = @($routeMap, $neverMap, $routeOf,
            "require('fs').writeFileSync(" + ($result | ConvertTo-Json -Compress) + ", JSON.stringify(routeOf({ RawTags: " + ($Tags | ConvertTo-Json -Compress) + " })), 'utf8');") -join "`n"
        try {
            [IO.File]::WriteAllText($path, $js, (New-Object Text.UTF8Encoding $false))
            $raw = (& node $path 2>&1 | Out-String)
            if ($LASTEXITCODE -ne 0) { throw "Actual emitted routeOf failed: $raw" }
            return [IO.File]::ReadAllText($result, [Text.Encoding]::UTF8) | ConvertFrom-Json
        } finally {
            Remove-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
            Remove-Item -LiteralPath $result -Force -ErrorAction SilentlyContinue
        }
    }

    function script:Assert-AswRenderedCard {
        param([string]$Text)
        $card = Invoke-AswRenderedFormat $Text
        $card | Should -Match 'Archive Storage Warning'
        $card | Should -Match '<ul'
        $card | Should -Match '#ef6ea7'
        $card | Should -Not -Match '&euro;'
        # Inspect emitted, non-callout body bullets rather than source text: formatRec can
        # split, merge, reorder, or escape the source before the customer sees it.
        $bullets = @([regex]::Matches($card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>'))
        $bullets.Count | Should -BeGreaterThan 0
        foreach ($bulletMatch in $bullets) {
            $bullet = [System.Net.WebUtility]::HtmlDecode($bulletMatch.Groups['text'].Value)
            $bullet | Should -Match '^[A-Z0-9]'
            $bullet | Should -Match '[.!?]$'
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 `
                -Because "rendered body bullet exceeds 40 words: $bullet"
        }
        return $card
    }
}

Describe 'Scenario 170 measured archive capacity warnings' {
    It 'warns at the native 50 GB reference threshold, but not one MB below' {
        $below = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46079)
        $at = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080)
        $over = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 51200)

        $below | Should -BeNullOrEmpty
        $at | Should -HaveCount 1
        $at[0].Savings | Should -Be ([decimal]0)
        $at[0].Tier | Should -Be 2
        $at[0].Confidence | Should -Be 'Review'
        $at[0].Text | Should -Match '50 GB native archive reference for the current assignment'
        $at[0].Text | Should -Not -Match 'assigned today' -Because 'nothing is removed, so the current assignment is what gives 50 GB'
        $at[0].Text | Should -Not -Match '%'
        $over[0].Text | Should -Match 'at or above the 50 GB native archive reference'
    }

    It 'uses the expanded initial-allocation reference at 90 GB without calling it a total cap' {
        $below = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92159)
        $at = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92160)
        $over = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 102400)

        $below | Should -BeNullOrEmpty
        $at | Should -HaveCount 1
        $at[0].Text | Should -Match 'initial 100 GB archive allocation'
        $at[0].Text | Should -Match 'not its total entitlement ceiling'
        $at[0].Text | Should -Not -Match '%'
        $over[0].Text | Should -Match 'at or above the initial 100 GB archive allocation'
    }

    It 'describes current archive capability and conditions future license changes in both measured reference arms' {
        $native = (Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080))[0]
        $expanded = (Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92160))[0]

        foreach ($rec in @($native, $expanded)) {
            $rec.Text | Should -Match 'current.*assign'
            $rec.Text | Should -Match 'Other assessments may change the supporting license'
            $rec.Text | Should -Match 'Confirm archive capacity before applying those changes'
            $rec.Text | Should -Not -Match 'retained license supports'
            $rec.Text | Should -Not -Match 'Any licensing changes on this account should preserve'
            $rec.Savings | Should -Be ([decimal]0)
            $rec.Confidence | Should -Be 'Review'
        }
    }


    It 'keeps only the measured-size Review when a positive EXO right-sizing claim removes the expanded provider' {
        $claim = [Recommendation]::new()
        $claim.Tag = 'EXO_RIGHTSIZE'; $claim.Savings = [decimal]24
        $claim.Metadata['FlaggedSkus'] = [string[]]@('EXCHANGEENTERPRISE')
        $rec = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92160) @{ EXO_RIGHTSIZE = @($claim) }

        $rec | Should -HaveCount 1
        $rec[0].Text | Should -Match 'Another assessment proposes changing a license that supplies its archive entitlement'
        $rec[0].Text | Should -Not -Match 'initial 100 GB archive allocation'
        $rec[0].Savings | Should -Be ([decimal]0)
    }

    It 'keeps zero and unmeasured archive values silent while retaining a valid reading after a stage-shaped failure' {
        $zero = Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 0)
        $unmeasuredCtx = New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080
        $unmeasuredCtx.ArchiveSizeMB = $null
        $unmeasured = Get-AswArchiveRec $unmeasuredCtx
        $retainedCtx = New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080
        $retainedCtx | Add-Member -NotePropertyName ArchiveSizeLoaded -NotePropertyValue $false
        $retained = Get-AswArchiveRec $retainedCtx

        $zero | Should -BeNullOrEmpty
        $unmeasured | Should -BeNullOrEmpty
        $retained | Should -HaveCount 1
    }

    It 'does not invent an archive reference when the archive component is disabled' {
        $tenant = New-AswTenant
        $tenant.UserDisabledPlansMap['archive-warning@contoso.com'] = @('EXCHANGE_ARCHIVE')
        $ctx = New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92160
        $rec = @(& $script:aswScenario.Evaluate $ctx @{} $tenant | Where-Object { $_.Tag -eq 'ARCHIVE_STORAGE' })

        $rec | Should -BeNullOrEmpty
    }

    It 'does not bypass scenario data-dependency gating for a measured archive reading' {
        $ctx = New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080
        $tenant = New-AswTenant; $tenant.AvailableData = @()
        $all = @(Invoke-Scenarios -Scenarios @($script:aswScenario) -Context $ctx -TenantContext $tenant)

        $all | Should -BeNullOrEmpty
    }

    It 'keeps independently proved expanded archive evidence when an unrelated catalogue item makes aggregate state unknown' {
        $ctx = New-AswContext -Skus @('EXCHANGEENTERPRISE','ZZ_UNKNOWN_RETAINED') -ArchiveSizeMB 92160
        $rec = Get-AswArchiveRec $ctx

        $rec | Should -HaveCount 1
        $rec[0].Text | Should -Match 'initial 100 GB archive allocation'
    }

    It 'emits the primary, archive, and OneDrive warnings once each without adding savings' {
        $ctx = New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080
        $ctx.HasExchangeEntitlement = $true; $ctx.MailboxSizeMB = 46080; $ctx.ODStorageMB = 972800
        $all = @(& $script:aswScenario.Evaluate $ctx @{} (New-AswTenant))

        @($all | Where-Object Tag -eq 'MAILBOX_STORAGE').Count | Should -Be 1
        @($all | Where-Object Tag -eq 'ARCHIVE_STORAGE').Count | Should -Be 1
        @($all | Where-Object Tag -eq 'ONEDRIVE_STORAGE').Count | Should -Be 1
        @($all | Measure-Object -Property Savings -Sum).Sum | Should -Be 0
    }

    It 'retains the expanded reference when real 070 removes an unrelated entitlement amid aggregate-unknown catalogue evidence' {
        $ctx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE', 'EMS', 'AAD_PREMIUM')
        $componentEvidence = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant (New-AswPipelineTenant) -RetainedSkus $ctx.SkuList -SkuData $script:aswSkuData
        $results = Invoke-AswPipeline $ctx
        $duplicate = @($results | Where-Object Tag -eq 'DUPLICATE')
        $archive = @($results | Where-Object Tag -eq 'ARCHIVE_STORAGE')

        $duplicate | Should -HaveCount 1
        $duplicate[0].Savings | Should -BeGreaterThan 0
        $duplicate[0].Metadata.FlaggedSkus | Should -Contain 'AAD_PREMIUM'
        $componentEvidence.State | Should -Be 'Unknown'
        $componentEvidence.HasExpandedArchive | Should -BeTrue
        $archive | Should -HaveCount 1
        $archive[0].Text | Should -Match 'initial 100 GB archive allocation'
        $archive[0].Savings | Should -Be ([decimal]0)
    }

    It 'stands down beside a real legacy whole-stack proposal, but retains the reference when measured other activity zeroes that proposal' {
        $bookedCtx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE', 'AAD_PREMIUM')
        $bookedCtx.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'true'; 'IMAP4 App' = 'False'; 'SMTP App' = 'False' }
        $booked = Invoke-AswPipeline $bookedCtx
        $bookedLegacy = @($booked | Where-Object Tag -eq 'LEGACY_SERVICE')
        $bookedArchive = @($booked | Where-Object Tag -eq 'ARCHIVE_STORAGE')

        $bookedLegacy | Should -HaveCount 1
        $bookedLegacy[0].Savings | Should -BeGreaterThan 0
        $bookedLegacy[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $bookedArchive | Should -HaveCount 0 -Because 'a booked legacy-protocol replacement removes the stack this warning advises on (2026-10-09 route ruling)'

        $reviewCtx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE', 'AAD_PREMIUM')
        $reviewCtx.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'true'; 'IMAP4 App' = 'False'; 'SMTP App' = 'False' }
        $reviewCtx.ODTotal = 1
        $review = Invoke-AswPipeline $reviewCtx
        $reviewLegacy = @($review | Where-Object Tag -eq 'LEGACY_SERVICE')
        $reviewArchive = @($review | Where-Object Tag -eq 'ARCHIVE_STORAGE')

        $reviewLegacy | Should -HaveCount 1
        $reviewLegacy[0].Savings | Should -Be ([decimal]0)
        $reviewArchive | Should -HaveCount 1
        $reviewArchive[0].Text | Should -Match 'initial 100 GB archive allocation'
    }

    It 'stands down beside a real Guest Review that flags only the paid Entra source, and keeps the free expanded archive provider without it' {
        $prices = $script:aswSkuData.MonthlyPrices
        $freeSkus = $script:aswSkuData.FreeSkuSet
        try {
            $script:aswSkuData.MonthlyPrices = $prices.Clone()
            $script:aswSkuData.FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($freeSkus), [StringComparer]::OrdinalIgnoreCase)
            $script:aswSkuData.MonthlyPrices['EXCHANGEENTERPRISE'] = [decimal]0
            [void]$script:aswSkuData.FreeSkuSet.Add('EXCHANGEENTERPRISE')
            $build = {
                $ctx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE','AAD_PREMIUM')
                $ctx.IsGuest = $true; $ctx.IsGuestWithLicense = $true; $ctx.UserType = 'Guest'
                $ctx.MonthlyCost = 6.41d; $ctx.AnnualCost = 76.92d
                $ctx.Mailbox = [PSCustomObject]@{ 'Has Archive' = 'True'; 'Storage Used (Byte)' = 52428800000 }
                $ctx.Email = [PSCustomObject]@{ 'Send Count' = 1 }; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'
                $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxType = 'UserMailbox'; $ctx.MissingDataSources = @()
                return $ctx
            }
            $results = Invoke-AswPipeline (& $build)
            $guest = @($results | Where-Object Tag -eq 'GUEST_REVIEW')
            $archive = @($results | Where-Object Tag -eq 'ARCHIVE_STORAGE')

            $guest | Should -HaveCount 1
            $guest[0].Savings | Should -Be (76.92d)
            $guest[0].Metadata.FlaggedSkus | Should -Be @('AAD_PREMIUM')
            $archive | Should -HaveCount 0 -Because 'a booked guest review removes the stack this warning advises on (2026-10-09 route ruling)'

            # The control: the same seat without the guest review keeps the free expanded provider and the warning.
            $withoutRoute = @(Invoke-Scenarios -Scenarios @($script:aswAllScenarios | Where-Object { $_.Tag -ne 'GUEST_REVIEW' }) -Context (& $build) -TenantContext (New-AswPipelineTenant))
            $control = @($withoutRoute | Where-Object Tag -eq 'ARCHIVE_STORAGE')
            $control | Should -HaveCount 1
            $control[0].Text | Should -Match 'initial 100 GB archive allocation'
            $control[0].Text | Should -Not -Match 'Another assessment proposes'
        } finally {
            $script:aswSkuData.MonthlyPrices = $prices
            $script:aswSkuData.FreeSkuSet = $freeSkus
        }
    }

    It 'stands down beside a real Non-Human Premium that flags only the paid suite, and keeps the free expanded archive provider without it' {
        $prices = $script:aswSkuData.MonthlyPrices
        $freeSkus = $script:aswSkuData.FreeSkuSet
        try {
            $script:aswSkuData.MonthlyPrices = $prices.Clone()
            $script:aswSkuData.FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($freeSkus), [StringComparer]::OrdinalIgnoreCase)
            $script:aswSkuData.MonthlyPrices['EXCHANGE_S_ENTERPRISE'] = [decimal]0
            [void]$script:aswSkuData.FreeSkuSet.Add('EXCHANGE_S_ENTERPRISE')
            $build = {
                $ctx = New-AswPipelineContext -Skus @('SPB','EXCHANGE_S_ENTERPRISE')
                $ctx.IsSharedMailbox = $true; $ctx.MailboxType = 'SharedMailbox'; $ctx.MailboxSizeMB = [decimal]20000
                $ctx.MonthlyCost = Get-SkuMonthlyPrice 'SPB'; $ctx.AnnualCost = $ctx.MonthlyCost * 12
                $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'; $ctx.Mailbox = [PSCustomObject]@{ 'Has Archive' = 'True'; 'Storage Used (Byte)' = 20971520000 }
                $ctx.Email = [PSCustomObject]@{ 'Send Count' = 1 }; $ctx.MailboxLocation = 'Cloud'; $ctx.MissingDataSources = @()
                return $ctx
            }
            $results = Invoke-AswPipeline (& $build)
            $retain = @($results | Where-Object Tag -eq 'SHARED_MAILBOX_RETAIN')
            $premium = @($results | Where-Object Tag -eq 'NON_HUMAN_PREMIUM')
            $archive = @($results | Where-Object Tag -eq 'ARCHIVE_STORAGE')

            $retain | Should -HaveCount 1
            $retain[0].Savings | Should -Be ([decimal]0)
            $premium | Should -HaveCount 1
            $premium[0].Savings | Should -Be (146.4d)
            $premium[0].Metadata.FlaggedSkus | Should -Be @('SPB')
            $archive | Should -HaveCount 0 -Because 'a booked non-human removal takes the stack this warning advises on (2026-10-09 route ruling)'

            # The control: the same seat without the non-human removal keeps the free expanded provider and the warning.
            $withoutRoute = @(Invoke-Scenarios -Scenarios @($script:aswAllScenarios | Where-Object { $_.Tag -ne 'NON_HUMAN_PREMIUM' }) -Context (& $build) -TenantContext (New-AswPipelineTenant))
            $control = @($withoutRoute | Where-Object Tag -eq 'ARCHIVE_STORAGE')
            $control | Should -HaveCount 1
            $control[0].Text | Should -Match 'initial 100 GB archive allocation'
            $control[0].Text | Should -Not -Match 'Another assessment proposes'
        } finally {
            $script:aswSkuData.MonthlyPrices = $prices
            $script:aswSkuData.FreeSkuSet = $freeSkus
        }
    }

    It 'uses the verified retained native reference after real EXO right-sizing removes the current Plan 2 provider' {
        $prices = $script:aswSkuData.MonthlyPrices
        $freeSkus = $script:aswSkuData.FreeSkuSet
        try {
            $script:aswSkuData.MonthlyPrices = $prices.Clone()
            $script:aswSkuData.FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([string[]]@($freeSkus), [StringComparer]::OrdinalIgnoreCase)
            $script:aswSkuData.MonthlyPrices['EXCHANGESTANDARD'] = [decimal]0
            [void]$script:aswSkuData.FreeSkuSet.Add('EXCHANGESTANDARD')
            $ctx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE','EXCHANGESTANDARD') -ArchiveSizeMB 46080
            $ctx.MonthlyCost = 6.9d; $ctx.AnnualCost = 82.8d; $ctx.MailboxSizeMB = [decimal]100
            $ctx.Mailbox = [PSCustomObject]@{ 'Has Archive' = 'True'; 'Storage Used (Byte)' = 104857600 }
            $ctx.Email = [PSCustomObject]@{ 'Send Count' = 1 }; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'
            $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxType = 'UserMailbox'; $ctx.MissingDataSources = @()
            $results = Invoke-AswPipeline $ctx
            $rightsize = @($results | Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $archive = @($results | Where-Object Tag -eq 'ARCHIVE_STORAGE')

            $rightsize | Should -HaveCount 1
            $rightsize[0].Savings | Should -Be (82.8d)
            $rightsize[0].Metadata.FlaggedSkus | Should -Be @('EXCHANGEENTERPRISE')
            $archive | Should -HaveCount 1
            $archive[0].Text | Should -Match '50 GB native archive reference that applies once the license changes other assessments propose are made\. The licenses assigned today provide the expanded archive \(100 GB initial allocation\)\.'
            $archive[0].Text | Should -Not -Match 'for the current assignment' -Because 'Plan 2, assigned today, gives the expanded archive until the right-sizing is applied'
        } finally {
            $script:aswSkuData.MonthlyPrices = $prices
            $script:aswSkuData.FreeSkuSet = $freeSkus
        }
    }

    It 'uses size-only Review only for a real positive Plan 2 right-sizing claim whose retained EOA cannot prove a numeric reference' {
        $prices = $script:aswSkuData.MonthlyPrices
        try {
            $script:aswSkuData.MonthlyPrices = $prices.Clone()
            $script:aswSkuData.MonthlyPrices['EXCHANGEARCHIVE_ADDON'] = [decimal]0
            $ctx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE_ADDON') -ArchiveSizeMB 92160
            $ctx.MonthlyCost = 6.9d; $ctx.AnnualCost = 82.8d; $ctx.MailboxSizeMB = [decimal]100
            $ctx.Mailbox = [PSCustomObject]@{ 'Has Archive' = 'True'; 'Storage Used (Byte)' = 104857600 }
            $ctx.Email = [PSCustomObject]@{ 'Send Count' = 1 }; $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'
            $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxType = 'UserMailbox'; $ctx.MissingDataSources = @()
            $positive = Invoke-AswPipeline $ctx
            $rightsize = @($positive | Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $archive = @($positive | Where-Object Tag -eq 'ARCHIVE_STORAGE')

            @($positive | Where-Object Tag -eq 'DUPLICATE') | Should -BeNullOrEmpty
            $rightsize | Should -HaveCount 1
            $rightsize[0].Savings | Should -Be (40.8d)
            $rightsize[0].Metadata.FlaggedSkus | Should -Be @('EXCHANGEENTERPRISE')
            $archive | Should -HaveCount 1
            $archive[0].Text | Should -Match 'Another assessment proposes changing a license that supplies its archive entitlement'

            [void]$script:aswSkuData.MonthlyPrices.Remove('EXCHANGESTANDARD')
            $review = Invoke-AswPipeline $ctx
            $reviewRightsize = @($review | Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $reviewArchive = @($review | Where-Object Tag -eq 'ARCHIVE_STORAGE')
            $reviewRightsize | Should -HaveCount 1
            $reviewRightsize[0].Savings | Should -Be ([decimal]0)
            $reviewArchive | Should -HaveCount 1
            $reviewArchive[0].Text | Should -Match 'initial 100 GB archive allocation'
        } finally {
            $script:aswSkuData.MonthlyPrices = $prices
        }
    }
}

Describe 'Archive storage warning reporting surfaces' {
    It 'counts ARCHIVE_STORAGE independently in the executive summary and text summary' {
        $row = [PSCustomObject]@{
            'User Principal Name' = 'archive-warning@contoso.com'; 'Assessment Category' = 'Archive Storage Warning'
            'Annual License Cost (EUR)' = [decimal]100; 'Estimated Annual Savings (EUR)' = [decimal]0
            'Assigned Licenses' = 'Exchange Online Plan 1'; 'Assessment' = ''; 'Security Coverage' = 'Basic'
            'Compliance Coverage' = 'Basic'; 'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'
            'Admin Roles' = ''; 'Litigation Hold' = ''; 'Department' = ''; 'Missing Data Sources' = ''
            'All Tags' = 'ARCHIVE_STORAGE'
        }
        $summary = Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{}
        $archiveRow = @($summary | Where-Object { $_.Category -eq 'Archive Storage Warning' })
        $archiveRow | Should -HaveCount 1
        $archiveRow[0].Users | Should -Be 1

        $path = Export-OptimizationSummaryText -UserRows @($row) -SummaryRows $summary -OutputFolder $TestDrive -TenantDisplayName 'Contoso' -Timestamp '20260910_000000'
        (Get-Content -Raw -LiteralPath $path) | Should -Match 'Archive storage warnings\s+: 1'
    }

    It 'declares a distinct archive-warning heatmap tile and neutral action guidance' {
        $heatmap = Get-Content -Raw -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1"
        $heatmap | Should -Match "Label='Archive Storage Warning'.*TagKey=@\('ARCHIVE_STORAGE'\)"
        $heatmap | Should -Match "'Archive Storage Warning':'Measured archive capacity and entitlement"
    }

    It 'renders native, expanded, and entitlement-uncertain archive cards through emitted formatRec' -Skip:(-not $script:aswHasNode) {
        $native = (Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGESTANDARD') -ArchiveSizeMB 46080))[0]
        $expanded = (Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92160))[0]
        $claim = [Recommendation]::new(); $claim.Tag = 'EXO_RIGHTSIZE'; $claim.Savings = [decimal]24
        $claim.Metadata.FlaggedSkus = [string[]]@('EXCHANGEENTERPRISE')
        $uncertain = (Get-AswArchiveRec (New-AswContext -Skus @('EXCHANGEENTERPRISE') -ArchiveSizeMB 92160) @{ EXO_RIGHTSIZE = @($claim) })[0]

        foreach ($rec in @($native, $expanded, $uncertain)) {
            Assert-AswRenderedCard $rec.Text
        }
        (Invoke-AswRenderedFormat $native.Text) | Should -Match '50 GB native archive reference for the current assignment'
        (Invoke-AswRenderedFormat $expanded.Text) | Should -Match 'initial 100 GB archive allocation'
        (Invoke-AswRenderedFormat $native.Text) | Should -Match 'Other assessments may change the supporting license'
        (Invoke-AswRenderedFormat $expanded.Text) | Should -Match 'Confirm archive capacity before applying those changes'
        (Invoke-AswRenderedFormat $uncertain.Text) | Should -Match 'Another assessment proposes changing a license'
    }
}

Describe 'Archive storage warning presentation priority' {
    It 'yields a co-fired Entra saving to the true primary in Build-UserRow and the emitted heatmap' -Skip:(-not $script:aswHasNode) {
        $ctx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE','AAD_PREMIUM_P2')
        $ctx.MonthlyCost = [decimal]((Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE') + (Get-SkuMonthlyPrice 'AAD_PREMIUM_P2'))
        $ctx.AnnualCost = $ctx.MonthlyCost * 12; $ctx.EmailSend = 60; $ctx.EmailTotal = 60
        $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'; $ctx.MailboxSizeMB = [decimal]100
        $ctx.EmailIntensity = 'High'; $ctx.Mailbox = [PSCustomObject]@{ 'Has Archive' = 'True'; 'Storage Used (Byte)' = 104857600 }
        $ctx.Email = [PSCustomObject]@{ 'Send Count' = 60 }; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxType = 'UserMailbox'; $ctx.MissingDataSources = @()
        $results = Invoke-AswPipeline $ctx
        $archive = @($results | Where-Object Tag -eq 'ARCHIVE_STORAGE')
        $entra = @($results | Where-Object Tag -eq 'ENTRA_P2_DOWNGRADE')
        $primary = Get-PrimaryCategory -Results $results
        $row = Build-UserRow -Context $ctx -Recommendations $results -PrimaryCategory $primary
        $html = Invoke-AswHeatmapHtml -Rows @($row)
        $tiles = ([regex]::Match($html, '(?m)^const TILES\s*=\s*(.*);\s*$').Groups[1].Value | ConvertFrom-Json)
        $archiveTile = @($tiles | Where-Object label -eq 'Archive Storage Warning')
        $entraTile = @($tiles | Where-Object label -eq 'Entra P2 Downgrade')
        $modalRoute = Get-AswEmittedRoute -Html $html -Tags @('ARCHIVE_STORAGE','ENTRA_P2_DOWNGRADE')

        $archive | Should -HaveCount 1
        $entra | Should -HaveCount 1
        $entra[0].Savings | Should -Be (32.76d)
        $primary | Should -Be 'Entra P2 Downgrade'
        $row.'Assessment Category' | Should -Be 'Entra P2 Downgrade'
        $row.'Estimated Annual Savings (EUR)' | Should -Be (32.76d)
        $row.'All Tags' | Should -Be 'ARCHIVE_STORAGE; ENTRA_P2_DOWNGRADE'
        $archiveTile | Should -HaveCount 1
        $archiveTile[0].users | Should -Be 1
        $archiveTile[0].savings | Should -Be 0
        $entraTile | Should -HaveCount 1
        $entraTile[0].users | Should -Be 1
        $entraTile[0].savings | Should -Be 33
        $modalRoute.firstTag | Should -Be 'ENTRA_P2_DOWNGRADE'
        $modalRoute.route | Should -Be 'savings'
    }
}
