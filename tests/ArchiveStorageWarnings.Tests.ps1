using module ..\modules\Classes.psm1

$script:aswHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force
    $script:aswSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:aswAllScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:aswScenario = ($script:aswAllScenarios | Where-Object { $_.Tag -eq 'STORAGE_WARNING' })

    function script:New-AswTenant {
        return @{
            SkuData = $script:aswSkuData
            AvailableData = @('ActivityData')
            UserDisabledPlansMap = @{ 'archive-warning@contoso.com' = @() }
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
        & "$PSScriptRoot\..\M365-Heatmap.ps1" -OutputFolder $folder *> $null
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
        $at[0].Text | Should -Match '50 GB native archive allowance'
        $at[0].Text | Should -Not -Match '%'
        $over[0].Text | Should -Match 'at or above the 50 GB native archive allowance'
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

    It 'uses size-only Review after a real legacy whole-stack proposal, but retains the reference when measured other activity zeroes that proposal' {
        $bookedCtx = New-AswPipelineContext -Skus @('EXCHANGEENTERPRISE', 'AAD_PREMIUM')
        $bookedCtx.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'true'; 'IMAP4 App' = 'False'; 'SMTP App' = 'False' }
        $booked = Invoke-AswPipeline $bookedCtx
        $bookedLegacy = @($booked | Where-Object Tag -eq 'LEGACY_SERVICE')
        $bookedArchive = @($booked | Where-Object Tag -eq 'ARCHIVE_STORAGE')

        $bookedLegacy | Should -HaveCount 1
        $bookedLegacy[0].Savings | Should -BeGreaterThan 0
        $bookedLegacy[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $bookedArchive | Should -HaveCount 1
        $bookedArchive[0].Text | Should -Match 'Another assessment proposes changing a license'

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
        $heatmap = Get-Content -Raw -LiteralPath "$PSScriptRoot\..\M365-Heatmap.ps1"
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
            $card = Invoke-AswRenderedFormat $rec.Text
            $card | Should -Match 'Archive Storage Warning'
            $card | Should -Match '<ul'
            $card | Should -Match '#ef6ea7'
            $card | Should -Not -Match '&euro;'
        }
        (Invoke-AswRenderedFormat $native.Text) | Should -Match '50 GB native archive allowance'
        (Invoke-AswRenderedFormat $expanded.Text) | Should -Match 'initial 100 GB archive allocation'
        (Invoke-AswRenderedFormat $uncertain.Text) | Should -Match 'Another assessment proposes changing a license'
    }
}
