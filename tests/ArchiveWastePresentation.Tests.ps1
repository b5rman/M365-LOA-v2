using module ..\modules\Classes.psm1

$script:awrHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    $script:awrSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:awrScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object { $_.Tag -in @('DUPLICATE','EXO_RIGHTSIZE','LEGACY_SERVICE','ARCHIVE_WASTE') })

    function script:New-AwrContext {
        param([string[]]$Skus = @('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON'), [decimal]$ArchiveSizeMB = 0, [switch]$Legacy)
        $ctx = [UserContext]::new()
        $ctx.UPN = 'archive-render@contoso.com'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = [string[]]$Skus
        $ctx.EffectiveSkuSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [decimal]$monthly = 0
        foreach ($sku in $ctx.SkuList) {
            [void]$ctx.EffectiveSkuSet.Add($sku)
            foreach ($plan in @($script:awrSkuData.SuiteIncludes[$sku])) { [void]$ctx.EffectiveSkuSet.Add($plan) }
            $monthly += [decimal](Get-SkuMonthlyPrice $sku)
        }
        $ctx.MonthlyCost = $monthly; $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.HasExchangeEntitlement = $true; $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = [decimal]100
        $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'; $ctx.ArchiveSizeMB = $ArchiveSizeMB
        $ctx.MailboxHasArchive = 'True'; $ctx.AutoExpandingArchive = $false; $ctx.IsLitigationHold = $false
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MissingDataSources = @()
        $ctx.EmailTotal = 100; $ctx.EmailSend = 50; $ctx.EmailReceive = 50; $ctx.EmailRead = 0
        $ctx.ODTotal = 0; $ctx.SPTotal = 0; $ctx.TeamsTotal = 0; $ctx.TeamsMeetingsOrganized = 0
        $ctx.EmailApp = if ($Legacy) { [PSCustomObject]@{ 'POP3 App' = 'True' } } else { [PSCustomObject]@{ 'Outlook For Web' = 'True' } }
        $ctx.EmailClientsStr = if ($Legacy) { 'POP3' } else { 'Outlook for Web' }
        return $ctx
    }

    function script:New-AwrTenant {
        param([string[]]$Disabled = @())
        @{ SkuData=$script:awrSkuData; UserDisabledPlansMap=@{'archive-render@contoso.com'=[string[]]$Disabled}; ExoConnected=$true; ExoDataPopulated=$true; AvailableData=@('ActivityData'); Lookups=@{ Activations=@{} } }
    }

    function script:Invoke-AwrRow {
        param([UserContext]$Context, [hashtable]$Tenant)
        $results = @(Invoke-Scenarios -Scenarios $script:awrScenarios -Context $Context -TenantContext $Tenant)
        $row = Build-UserRow -Context $Context -Recommendations $results -PrimaryCategory (Get-PrimaryCategory -Results $results) -SkuInventoryData @{}
        [PSCustomObject]@{ Results=$results; Row=$row }
    }

    function script:Invoke-AwrFormat {
        param([psobject]$Row)
        $folder = Join-Path $TestDrive ('archive-waste-render-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $Row | Export-Csv -LiteralPath (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        function Get-AwrBlock([string]$Start,[string]$End) { $from=$html.IndexOf($Start);$to=$html.IndexOf($End,$from);if($from -lt 0 -or $to -lt $from){throw "Missing JS block: $Start"};$html.Substring($from,$to-$from) }
        $output = Join-Path $folder 'rendered.json'
        $tags = @($Row.'All Tags' -split ';\s*' | Where-Object { $_ })
        $js = @(
            Get-AwrBlock 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-AwrBlock 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-AwrBlock 'function escHtml(s)' '// ---- Universal sortable'
            Get-AwrBlock 'function confChip(conf)' 'function renderCatBadge'
            Get-AwrBlock 'function cleanBody(s)' '// ── Subscription Alerts'
            Get-AwrBlock 'function extractAmount(body)' '// Label → border'
            Get-AwrBlock 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-AwrBlock 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-AwrBlock 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-AwrBlock 'function formatRec(raw, tags, category)' '// ── Dashboard rendering'
            "require('fs').writeFileSync(" + ($output | ConvertTo-Json -Compress) + ", JSON.stringify({ card: formatRec(" + ($Row.Assessment | ConvertTo-Json -Compress) + ', ' + ($tags | ConvertTo-Json -Compress) + ', ' + ($Row.'Assessment Category' | ConvertTo-Json -Compress) + '), confidenceChip: confChip(' + ($Row.'Assessment Confidence' | ConvertTo-Json -Compress) + ") }), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $folder 'format-card.js'; [IO.File]::WriteAllText($scriptPath,$js,[Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String); if($LASTEXITCODE -ne 0){throw "formatRec failed: $raw"}
        return [IO.File]::ReadAllText($output,[Text.Encoding]::UTF8) | ConvertFrom-Json
    }

    function script:Assert-AwrReadableBullet([string]$Card, [string]$Needle = '') {
        $bullets=@([regex]::Matches($Card,'<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
        if ($Needle) { $bullets = @($bullets | Where-Object { $_ -match [regex]::Escape($Needle) }) }
        $bullets.Count | Should -BeGreaterThan 0 -Because 'actual formatRec output must contain the relevant non-callout card bullet'
        foreach($body in $bullets){
            $body | Should -MatchExactly '^[A-Z0-9]'
            $body | Should -Match '[.!?]$'
            @($body -split '\s+' | Where-Object {$_}).Count | Should -BeLessOrEqual 40
        }
    }
}

Describe 'Issue 277 rendered archive add-on assessments' {
    It 'carries a real measured-empty archive reclaim through engine, CSV row, and emitted tagged card' -Skip:(-not $script:awrHasNode) {
        $run = Invoke-AwrRow -Context (New-AwrContext) -Tenant (New-AwrTenant)
        $rec = @($run.Results | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE')[0]
        $rec.Savings | Should -Be ([decimal]31.20); $rec.Confidence | Should -BeExactly 'High'
        $run.Row.'All Tags' | Should -BeExactly 'OVER_LICENSED_ARCHIVE'
        $run.Row.'Assessment Category' | Should -BeExactly 'Archive Waste'
        $run.Row.'Assessment Confidence' | Should -BeExactly 'High'
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be ([decimal]31.20)
        $rendered = Invoke-AwrFormat $run.Row; $card = $rendered.card
        $card | Should -Match '<ul'; $card | Should -Match 'Over-Licensed Archive'; $card | Should -Match 'measured at 0 MB'; $card | Should -Match 'retained Exchange Plan 1 entitlement'
        $rendered.confidenceChip | Should -Match 'conf-high'
        Assert-AwrReadableBullet $card
    }

    It 'keeps the legacy whole-stack owner in the row while rendering the retained-provider archive Review card' -Skip:(-not $script:awrHasNode) {
        $run = Invoke-AwrRow -Context (New-AwrContext -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -ArchiveSizeMB 51200 -Legacy) -Tenant (New-AwrTenant)
        $legacy = @($run.Results | Where-Object Tag -eq 'LEGACY_SERVICE')[0]
        $archive = @($run.Results | Where-Object Tag -eq 'REDUNDANT_ARCHIVE')[0]
        $legacy.Savings | Should -Be ([decimal]31.20)
        $archive.Savings | Should -Be 0; $archive.Confidence | Should -BeExactly 'Review'
        $archive.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $run.Row.'All Tags' | Should -BeExactly 'EXO_RIGHTSIZE; LEGACY_SERVICE; REDUNDANT_ARCHIVE'
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be ([decimal]31.20)
        $run.Row.'Savings Breakdown' | Should -BeExactly 'LEGACY_SERVICE=31.20'
        $rendered = Invoke-AwrFormat $run.Row; $card = $rendered.card
        $card | Should -Match 'Redundant Archive'; $card | Should -Match 'whole-stack legacy-service assessment'
        $rendered.confidenceChip | Should -Match 'conf-review'
        Assert-AwrReadableBullet $card -Needle 'whole-stack legacy-service'
    }

    It 'renders the disabled Plan 2 provider as an unbooked retained-proof Review' -Skip:(-not $script:awrHasNode) {
        $run = Invoke-AwrRow -Context (New-AwrContext -Skus @('EXCHANGEENTERPRISE','EXCHANGEARCHIVE') -ArchiveSizeMB 51200) -Tenant (New-AwrTenant -Disabled @('EXCHANGEENTERPRISE'))
        $archive = @($run.Results | Where-Object Tag -eq 'REDUNDANT_ARCHIVE')[0]

        $archive.Savings | Should -Be 0; $archive.Confidence | Should -BeExactly 'Review'
        $archive.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $run.Row.'All Tags' | Should -BeExactly 'EXO_RIGHTSIZE; REDUNDANT_ARCHIVE'
        $run.Row.'Assessment Category' | Should -BeExactly 'EXO Right-Sizing'
        $run.Row.'Assessment Confidence' | Should -BeExactly 'Review'
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $run.Row.'Savings Breakdown' | Should -BeNullOrEmpty
        $rendered = Invoke-AwrFormat $run.Row; $card = $rendered.card
        $card | Should -Match 'retained enabled archive entitlement could not be verified'
        $rendered.confidenceChip | Should -Match 'conf-review'
        Assert-AwrReadableBullet $card -Needle 'retained enabled archive entitlement'
    }
}
