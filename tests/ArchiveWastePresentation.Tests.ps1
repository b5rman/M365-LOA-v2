using module ..\modules\Classes.psm1

$script:awrHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    $script:awrSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:awr210 = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object { $_.Tag -eq 'ARCHIVE_WASTE' })[0]

    function script:New-AwrContext {
        $ctx = [UserContext]::new()
        $ctx.UPN = 'archive-render@contoso.com'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = [string[]]@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON')
        $ctx.EffectiveSkuSet = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $ctx.SkuList) { [void]$ctx.EffectiveSkuSet.Add($sku); foreach ($plan in @($script:awrSkuData.SuiteIncludes[$sku])) { [void]$ctx.EffectiveSkuSet.Add($plan) } }
        $ctx.HasExchangeEntitlement = $true; $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = [decimal]100
        $ctx.HasArchiveMailbox = $true; $ctx.ArchiveStatus = 'Active'; $ctx.ArchiveSizeMB = [decimal]0
        $ctx.MailboxHasArchive = 'True'; $ctx.AutoExpandingArchive = $false; $ctx.IsLitigationHold = $false
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.MissingDataSources = @()
        return $ctx
    }

    function script:Invoke-AwrFormat {
        param([string]$Text)
        $folder = Join-Path $TestDrive ('archive-waste-render-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $row = [PSCustomObject][ordered]@{
            'User Principal Name'='archive-render@contoso.com'; 'Display Name'='Archive render'; 'Department'='IT'
            'Assessment Category'='Archive Waste'; 'Assessment Confidence'='High'; 'Assessment'=$Text; 'Assessment Tier'='2'; 'All Tags'='OVER_LICENSED_ARCHIVE'
            'Annual License Cost (EUR)'='73.20'; 'Estimated Annual Savings (EUR)'='31.20'; 'Estimated Compliance Cost (EUR)'='0'
            'License Friendly Names'='Exchange Online Plan 1; Exchange Online Archiving'; 'Assigned Licenses'='EXCHANGESTANDARD; EXCHANGEARCHIVE_ADDON'
            'Admin Privilege Level'=''; 'Copilot Active Apps'=''; 'Has Exchange License'='True'; 'Exchange Intensity'='Low'; 'Has Teams License'='False'; 'Teams Intensity'=''; 'No Desktop Apps'='False'; 'Uses Desktop Apps'='True'; 'Has OneDrive License'='False'; 'OneDrive Intensity'=''; 'Has SharePoint License'='False'; 'SharePoint Intensity'=''; 'Mailbox Location'='Cloud'; 'Power BI Role'='Unmeasured'; 'Power BI Events'=''; 'Power BI Last Activity'=''; 'Power BI Clients'=''; 'Power BI Entitlement'='Unknown'
        }
        $row | Export-Csv -LiteralPath (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$PSScriptRoot\..\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        function Get-AwrBlock([string]$Start,[string]$End) { $from=$html.IndexOf($Start);$to=$html.IndexOf($End,$from);if($from -lt 0 -or $to -lt $from){throw "Missing JS block: $Start"};$html.Substring($from,$to-$from) }
        $output = Join-Path $folder 'rendered.json'
        $js = @(
            Get-AwrBlock 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-AwrBlock 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-AwrBlock 'function escHtml(s)' '// ---- Universal sortable'
            Get-AwrBlock 'function cleanBody(s)' '// ── Subscription Alerts'
            Get-AwrBlock 'function extractAmount(body)' '// Label → border'
            Get-AwrBlock 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-AwrBlock 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-AwrBlock 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-AwrBlock 'function formatRec(raw, tags, category)' '// ── Dashboard rendering'
            "require('fs').writeFileSync(" + ($output | ConvertTo-Json -Compress) + ", JSON.stringify(formatRec(" + ($Text | ConvertTo-Json -Compress) + ", ['OVER_LICENSED_ARCHIVE'], 'Archive Waste')), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $folder 'format-card.js'; [IO.File]::WriteAllText($scriptPath,$js,[Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String); if($LASTEXITCODE -ne 0){throw "formatRec failed: $raw"}
        return [IO.File]::ReadAllText($output,[Text.Encoding]::UTF8) | ConvertFrom-Json
    }
}

Describe 'Issue 277 rendered measured-empty archive assessment' {
    It 'renders the actual tagged card with its retained-right evidence and readable emitted bullets' -Skip:(-not $script:awrHasNode) {
        $tenant = @{ SkuData=$script:awrSkuData; UserDisabledPlansMap=@{'archive-render@contoso.com'=@()}; ExoConnected=$true; ExoDataPopulated=$true }
        $rec = @(& $script:awr210.Evaluate (New-AwrContext) @{} $tenant | Where-Object Tag -eq 'OVER_LICENSED_ARCHIVE')[0]
        $card = Invoke-AwrFormat $rec.Text
        $card | Should -Match '<ul'; $card | Should -Match 'Over-Licensed Archive'; $card | Should -Match 'measured at 0 MB'; $card | Should -Match 'retained Exchange Plan 1 entitlement'
        $bullets=@([regex]::Matches($card,'<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>'))
        $bullets.Count | Should -BeGreaterThan 0
        foreach($match in $bullets){$body=[Net.WebUtility]::HtmlDecode($match.Groups['text'].Value);$body | Should -Match '^[A-Z0-9]';$body | Should -Match '[.!?]$';@($body -split '\s+' | Where-Object {$_}).Count | Should -BeLessOrEqual 40}
    }
}
