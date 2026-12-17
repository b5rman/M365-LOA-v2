# DocxBrand.Tests.ps1 -- the two Word deliverables (generate-report.js, remediation-doc.js)
# render in the EASI document template: page geometry, fonts, colours, numbered headings,
# the three brand artwork pieces, the page/date footer, a Table of Contents page and the
# cover composition, all shared through docx-brand.js so the two documents cannot drift.
#
# These assertions run against the RENDERED .docx (the ZIP's XML parts), never against
# generator source text. That departs from the "keep node out of Pester" convention in
# AssessmentDoc.Tests.ps1 deliberately: a style that is computed but never emitted is
# exactly the PR #116 blind spot (2999 green tests around a dead script), and only the
# produced document can show that a font, an anchored image or a numbering definition
# actually reached the customer. node and the docx package are OPTIONAL dependencies,
# so the whole file self-skips without them (HeatmapHtml.Tests.ps1's node idiom).
#
# Source-of-truth values below are the EASI template's own (styles.xml, theme1.xml,
# numbering.xml, the header/footer parts and the section properties of the reference
# document), read once during the design pass, not invented.

$script:hasNode    = [bool](Get-Command node -ErrorAction SilentlyContinue)
$script:hasDocxLib = Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\node_modules\docx')
$script:canRender  = $script:hasNode -and $script:hasDocxLib

BeforeAll {
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    # File-level $script: variables feed the -Skip switches at DISCOVERY; they are not
    # reliably visible in the RUN phase, so the render gate is recomputed here.
    $script:canRender = [bool](Get-Command node -ErrorAction SilentlyContinue) -and
                        (Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\node_modules\docx'))

    $script:root       = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
    $script:reportJs   = Join-Path $script:root 'report\generate-report.js'
    $script:remJs      = Join-Path $script:root 'report\remediation-doc.js'
    $script:work       = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-docxbrand-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:work -Force | Out-Null

    # Three small JPEGs. The header and footer fixtures carry the TEMPLATE'S proportions
    # (168x20 ~ 8.4:1 for the two header strips, 168x67 ~ 2.5:1 for the watermark) so the
    # slot geometry applies unchanged; the 2x2 square is the "wrong shape" override that
    # must be fitted, never stretched.
    $script:headerJpegB64 = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06kbl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKT/wAARCAAUAKgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDKooortGFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAf/2Q=='
    $script:footerJpegB64 = '/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABsSFBcUERsXFhceHBsgKEIrKCUlKFE6PTBCYFVlZF9VXVtqeJmBanGQc1tdhbWGkJ6jq62rZ4C8ybqmx5moq6T/2wBDARweHigjKE4rK06kbl1upKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKSkpKT/wAARCABDAKgDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwC7RRRW5wBRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFABRRRQAUUUUAFFFFAH/2Q=='
    # The 2x2 square JPEG (632 bytes).
    $script:tinyJpegB64 ='/9j/4AAQSkZJRgABAQAAAQABAAD/2wBDABALDA4MChAODQ4SERATGCgaGBYWGDEjJR0oOjM9PDkzODdASFxOQERXRTc4UG1RV19iZ2hnPk1xeXBkeFxlZ2P/2wBDARESEhgVGC8aGi9jQjhCY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2NjY2P/wAARCAACAAIDASIAAhEBAxEB/8QAHwAAAQUBAQEBAQEAAAAAAAAAAAECAwQFBgcICQoL/8QAtRAAAgEDAwIEAwUFBAQAAAF9AQIDAAQRBRIhMUEGE1FhByJxFDKBkaEII0KxwRVS0fAkM2JyggkKFhcYGRolJicoKSo0NTY3ODk6Q0RFRkdISUpTVFVWV1hZWmNkZWZnaGlqc3R1dnd4eXqDhIWGh4iJipKTlJWWl5iZmqKjpKWmp6ipqrKztLW2t7i5usLDxMXGx8jJytLT1NXW19jZ2uHi4+Tl5ufo6erx8vP09fb3+Pn6/8QAHwEAAwEBAQEBAQEBAQAAAAAAAAECAwQFBgcICQoL/8QAtREAAgECBAQDBAcFBAQAAQJ3AAECAxEEBSExBhJBUQdhcRMiMoEIFEKRobHBCSMzUvAVYnLRChYkNOEl8RcYGRomJygpKjU2Nzg5OkNERUZHSElKU1RVVldYWVpjZGVmZ2hpanN0dXZ3eHl6goOEhYaHiImKkpOUlZaXmJmaoqOkpaanqKmqsrO0tba3uLm6wsPExcbHyMnK0tPU1dbX2Nna4uPk5ebn6Onq8vP09fb3+Pn6/9oADAMBAAIRAxEAPwDnKKKK9Uo//9k='

    # The three file names the source template itself uses for its pictures.
    $script:assetNames = @('header-allpages.jpg', 'header-frontpage.jpg', 'footer-frontpage.jpg')

    function script:New-AssetDir {
        param([string[]]$Names = $script:assetNames)
        $dir = Join-Path $script:work ('assets-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        foreach ($n in $Names) {
            $b64 = if ($n -eq 'footer-frontpage.jpg') { $script:footerJpegB64 } else { $script:headerJpegB64 }
            [IO.File]::WriteAllBytes((Join-Path $dir $n), [Convert]::FromBase64String($b64))
        }
        return $dir
    }

    function script:Read-DocxPart {
        param([string]$Docx, [string]$Entry)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
        try {
            $e = $zip.GetEntry($Entry)
            if ($null -eq $e) { return $null }
            $sr = New-Object System.IO.StreamReader($e.Open(), [System.Text.Encoding]::UTF8)
            try { return $sr.ReadToEnd() } finally { $sr.Dispose() }
        } finally { $zip.Dispose() }
    }

    function script:Get-DocxEntryNames {
        param([string]$Docx)
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
        try { return @($zip.Entries | ForEach-Object { $_.FullName }) } finally { $zip.Dispose() }
    }

    # Resolves the header/footer part behind a sectPr reference of the given type
    # (default | first | even) through the document's relationship file.
    function script:Get-SectionPart {
        param([string]$Docx, [ValidateSet('header','footer')][string]$Kind, [string]$Type)
        $doc  = Read-DocxPart $Docx 'word/document.xml'
        $rels = Read-DocxPart $Docx 'word/_rels/document.xml.rels'
        $m = [regex]::Match($doc, ('<w:{0}Reference w:type="{1}" r:id="([^"]+)"' -f $Kind, $Type))
        if (-not $m.Success) { return $null }
        $rid = $m.Groups[1].Value
        $t = [regex]::Match($rels, ('Id="{0}"[^>]*Target="([^"]+)"' -f [regex]::Escape($rid)))
        if (-not $t.Success) { $t = [regex]::Match($rels, ('Target="([^"]+)"[^>]*Id="{0}"' -f [regex]::Escape($rid))) }
        if (-not $t.Success) { return $null }
        return Read-DocxPart $Docx ('word/' + $t.Groups[1].Value.TrimStart('/').Replace('word/', ''))
    }

    function script:Get-StyleBlock {
        param([string]$StylesXml, [string]$StyleId)
        $m = [regex]::Match($StylesXml, ('<w:style\b[^>]*w:styleId="{0}"[^>]*>.*?</w:style>' -f [regex]::Escape($StyleId)), 'Singleline')
        if ($m.Success) { return $m.Value } else { return '' }
    }

    function script:Invoke-Generator {
        param([string]$Script, [hashtable]$Payload, [string[]]$ExtraArgs = @())
        $stamp = [guid]::NewGuid().ToString('N')
        $json  = Join-Path $script:work "payload-$stamp.json"
        $docx  = Join-Path $script:work "out-$stamp.docx"
        $Payload | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath $json -Encoding UTF8
        $out = & node $Script $json $docx @ExtraArgs 2>&1
        $exit = $LASTEXITCODE
        $stderr = @($out | Where-Object { $_ -is [System.Management.Automation.ErrorRecord] } | ForEach-Object { $_.ToString() }) -join "`n"
        $stdout = @($out | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { $_.ToString() }) -join "`n"
        return @{ Docx = $docx; ExitCode = $exit; StdErr = $stderr; StdOut = $stdout; Exists = (Test-Path -LiteralPath $docx) }
    }

    $script:reportDate = 'FIXTURE-DATE-2026'
    $script:assessmentPayload = @{
        wordStyle = 'Current'
        customerName             = 'Fixture Customer'
        reportDate               = $script:reportDate
        totalAnnualSpend         = 'EUR 100.000,00'
        optimizationPotential    = 'EUR 12.345'
        optimizationPct          = '12% of spend'
        complianceCost           = 'EUR 1.000,00'
        otherSavings             = 'EUR 50,00'
        optimizationPotentialExact = 'EUR 12.345,67'
        tier1 = @{ items = @(@{ category = 'Dormant'; amount = 'EUR 1.000,00'; count = 3 }); subtotal = 'EUR 1.000,00/yr' }
        tier2 = @{ items = @(@{ category = 'Right-size'; amount = 'EUR 200,00'; count = 2 }); subtotal = 'EUR 200,00/yr' }
        poolWaste = @{ items = @(@{ sku = 'FIXTURE_SKU'; seats = '2 / 10'; amount = 'EUR 300,00' }); total = 'EUR 300,00' }
        accountFlags  = @(, @('Admin accounts', '3'))
        activityFlags = @(, @('Dormant accounts', '4'))
        compliance    = @(, @('Conditional Access (Entra ID P1)', '4 users'))
        copilot = @{ totalHolders = 5; activeCount = 3; watchlistCount = 1; reclaimCount = 1; annualInvestment = 1560; items = @(, @('Copilot Active', '3')) }
        skuInventory  = @(@{ sku = 'FIXTURE_SKU'; consumed = '8 / 10'; available = 2; cost = 'EUR 1.000,00'; status = 'Enabled' })
        recDistribution = @(@{ category = 'Dormant'; count = 3 })
    }
    $script:remediationPayload = @{
        wordStyle = 'Current'
        reportDate  = $script:reportDate
        generatedOn = $script:reportDate
        runStamp    = '20260101_000000'
        plan = @{
            Phases = @(@{ Number = 1; Packages = @(@{ Action = 'Fixture action'; UserCount = 2; SavingsEUR = 100; Steps = 'Fixture steps.'; Prerequisites = @('Fixture prerequisite one'); VerificationQuestion = 'Fixture question?'; Tags = @('DORMANT'); DeadlineDate = '' }) })
            ComplianceLane = @()
            Unplanned      = @()
            TargetLicense  = @{}
            Totals         = @{ SavingsEUR = 100; UserCount = 2; ComplianceCostEUR = 0 }
        }
    }

    $script:engagementPath = Join-Path $script:work 'LOA-Engagement.fixture.json'
    @{ HourlyRateEUR = 125; ConsultantName = 'Fixture Consultant'; ConsultantRole = 'Fixture Role' } | ConvertTo-Json | Set-Content -LiteralPath $script:engagementPath -Encoding UTF8

    if ($script:canRender) {
        $script:assets = New-AssetDir
        $script:rep = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--engagement', $script:engagementPath)
        $script:rem = Invoke-Generator $script:remJs    $script:remediationPayload @('--assets', $script:assets, '--engagement', $script:engagementPath)
    }
}

AfterAll {
    if ($script:work -and (Test-Path -LiteralPath $script:work)) { Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Default Word design' -Skip:(-not $script:canRender) {
    It 'formats archived notices and monthly prices consistently in both Word documents' {
        foreach ($type in 'assessment','remediation') {
            $inputData=if ($type -eq 'assessment') { $script:assessmentPayload.Clone() } else { $script:remediationPayload.Clone() }
            $program=if ($type -eq 'assessment') { $script:reportJs } else { $script:remJs }
            $inputData.Remove('wordStyle')
            $inputData.reportView=@{ Label='Archive';Heading='Billing'; Notes=@(@{Notice='Included €3,490 a year. Monthly price is €12.74.'}) }
            $file=Invoke-Generator $program $inputData @('--assets', $script:assets)
            $body=Read-DocxPart $file.Docx 'word/document.xml'
            $body | Should -Match 'Included €3\.490 a year\. Monthly price is €12,74\.'
        }
    }

    It 'uses the house author in both default documents without a configured consultant' {
        foreach ($type in 'assessment','remediation') {
            $inputData=if ($type -eq 'assessment') { $script:assessmentPayload.Clone() } else { $script:remediationPayload.Clone() }
            $program=if ($type -eq 'assessment') { $script:reportJs } else { $script:remJs }
            $inputData.Remove('wordStyle')
            $file=Invoke-Generator $program $inputData @('--engagement', "$TestDrive/absent.json")
            $core=Read-DocxPart $file.Docx 'docProps/core.xml'
            $core | Should -Match '<dc:creator>EASI</dc:creator>'
            $core | Should -Match '<cp:lastModifiedBy>EASI</cp:lastModifiedBy>'
        }
    }
    It 'uses the original July page geometry, typography, table fills and cover for both documents' {
        foreach ($type in 'assessment','remediation') {
            $inputData=if ($type -eq 'assessment') { $script:assessmentPayload.Clone() } else { $script:remediationPayload.Clone() }
            $program=if ($type -eq 'assessment') { $script:reportJs } else { $script:remJs }
            $inputData.Remove('wordStyle')
            $inputData.reportView=@{ Label='Assessment evidence'; Notes=@() }
            $file=Invoke-Generator $program $inputData @('--assets', $script:assets, '--engagement', $script:engagementPath)
            $file.ExitCode | Should -Be 0 -Because $file.StdErr
            $body=Read-DocxPart $file.Docx 'word/document.xml'
            $body | Should -Match 'w:ascii="Axiforma"'
            $body | Should -Match 'w:left="1260"'
            $body | Should -Match 'w:fill="(F3F0FA|E8E0F5)"'
            $body | Should -Match 'Assessment evidence'
            $body | Should -Not -Match 'Generated:|this tool'
            $core=Read-DocxPart $file.Docx 'docProps/core.xml'
            $core | Should -Match '<dc:creator>Fixture Consultant</dc:creator>'
            $core | Should -Match '<cp:lastModifiedBy>Fixture Consultant</cp:lastModifiedBy>'
            $body | Should -Not -Match 'w:drawing|TOC \\'
        }
    }
}

Describe 'docx brand -- both generators render cleanly with the brand assets present' -Skip:(-not $script:canRender) {
    It 'generate-report.js exits 0 and writes the document' {
        $script:rep.ExitCode | Should -Be 0 -Because $script:rep.StdErr
        $script:rep.Exists | Should -BeTrue
    }
    It 'remediation-doc.js exits 0 and writes the document' {
        $script:rem.ExitCode | Should -Be 0 -Because $script:rem.StdErr
        $script:rem.Exists | Should -BeTrue
    }
    It 'prints no brand-image warning when all three assets are present' {
        $script:rep.StdErr | Should -Not -Match 'brand image not found'
        $script:rem.StdErr | Should -Not -Match 'brand image not found'
    }
}

Describe 'docx brand -- page geometry matches the EASI template' -Skip:(-not $script:canRender) {
    It 'is A4 with the template margins (1417 twips all round, header and footer at 708) and a distinct first page (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        $doc | Should -Match '<w:pgSz w:w="11906" w:h="16838"'
        $doc | Should -Match '<w:pgMar w:top="1417" w:right="1417" w:bottom="1417" w:left="1417" w:header="708" w:footer="708"'
        $doc | Should -Match '<w:titlePg/>'
        $doc | Should -Match '<w:headerReference w:type="default"'
        $doc | Should -Match '<w:headerReference w:type="first"'
        $doc | Should -Match '<w:footerReference w:type="default"'
        $doc | Should -Match '<w:footerReference w:type="first"'
    }
}

Describe 'docx brand -- typography matches the EASI template styles' -Skip:(-not $script:canRender) {
    BeforeAll { $script:styles = Read-DocxPart $script:rep.Docx 'word/styles.xml' }

    It 'document defaults: Axiforma 10pt in the template text colour, spacing after 160 / line 259 auto' {
        $dd = [regex]::Match($script:styles, '<w:docDefaults>.*?</w:docDefaults>', 'Singleline').Value
        $dd | Should -Match 'w:ascii="Axiforma"'
        $dd | Should -Match '<w:sz w:val="20"/>'
        $dd | Should -Match '<w:color w:val="120C3A"/>'
        $dd | Should -Match '<w:spacing w:after="160" w:line="259" w:lineRule="auto"/>'
    }

    It 'headings use Axiforma SemiBold, bold, 16/13/12pt, in the body colour -- never accent purple (<Id>)' -ForEach @(
        @{ Id = 'Heading1'; Sz = 32 }, @{ Id = 'Heading2'; Sz = 26 }, @{ Id = 'Heading3'; Sz = 24 }
    ) {
        $b = Get-StyleBlock $script:styles $Id
        $b | Should -Not -BeNullOrEmpty
        $b | Should -Match 'w:ascii="Axiforma SemiBold"'
        $b | Should -Match '<w:b/>'
        $b | Should -Match ('<w:sz w:val="{0}"/>' -f $Sz)
        $b | Should -Not -Match '412888'
        $b | Should -Match '<w:keepNext/>'
        $b | Should -Match '<w:keepLines/>'
    }

    It 'every heading paragraph carries the decimal ladder at its outline level, all on one numbering instance (<Id> at level <Lvl>)' -ForEach @(
        @{ Id = 'Heading1'; Lvl = 0 }, @{ Id = 'Heading2'; Lvl = 1 }
    ) {
        # The numbering rides on the heading PARAGRAPHS (see docx-brand.js headingStyle()):
        # a reference inside the style makes docx-js emit a stray <w:pStyle> into the
        # style definition. Rendered result is the template's: 1 / 1.1 / 1.1.1.
        $doc = Read-DocxPart $script:rep.Docx 'word/document.xml'
        $heads = [regex]::Matches($doc, ('<w:p\b(?:(?!</w:p>).)*<w:pStyle w:val="{0}"/>(?:(?!</w:p>).)*</w:p>' -f $Id), 'Singleline')
        $heads.Count | Should -BeGreaterThan 0
        $numIds = @()
        foreach ($h in $heads) {
            $h.Value | Should -Match '<w:numPr>'
            $h.Value | Should -Match ('<w:ilvl w:val="{0}"/>' -f $Lvl)
            $m = [regex]::Match($h.Value, '<w:numId w:val="(\d+)"/>')
            $m.Success | Should -BeTrue
            $m.Groups[1].Value | Should -Not -Be '0'
            $numIds += $m.Groups[1].Value
        }
        @($numIds | Select-Object -Unique).Count | Should -Be 1
    }

    It 'no style definition carries a paragraph-style reference of its own (the stray `<w:pStyle> the library emits for style-level numbering)' {
        $blocks = [regex]::Matches($script:styles, '<w:style\b[^>]*>.*?</w:style>', 'Singleline')
        $blocks.Count | Should -BeGreaterThan 10
        foreach ($b in $blocks) { $b.Value | Should -Not -Match '<w:pStyle ' }
    }

    It 'Title is 28pt bold, centered, single-spaced with no space after, in Axiforma SemiBold' {
        $b = Get-StyleBlock $script:styles 'Title'
        $b | Should -Match '<w:sz w:val="56"/>'
        $b | Should -Match '<w:b/>'
        $b | Should -Match '<w:jc w:val="center"/>'
        $b | Should -Match 'w:ascii="Axiforma SemiBold"'
        $b | Should -Match '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/>'
    }

    It 'TOC Heading is based on Heading 1 but unnumbered and outside the outline' {
        $b = Get-StyleBlock $script:styles 'TOCHeading'
        $b | Should -Match '<w:basedOn w:val="Heading1"/>'
        $b | Should -Match '<w:numId w:val="0"/>'
        $b | Should -Match '<w:outlineLvl w:val="9"/>'
    }

    It 'TOC entry styles carry the template indents (<Id> indent <Ind>)' -ForEach @(
        @{ Id = 'TOC1'; Ind = $null }, @{ Id = 'TOC2'; Ind = 220 }, @{ Id = 'TOC3'; Ind = 400 }
    ) {
        $b = Get-StyleBlock $script:styles $Id
        $b | Should -Not -BeNullOrEmpty
        $b | Should -Match '<w:spacing w:after="100"/>'
        if ($null -ne $Ind) { $b | Should -Match ('<w:ind w:left="{0}"/>' -f $Ind) }
    }

    It 'List Paragraph indents 720 with contextual spacing' {
        $b = Get-StyleBlock $script:styles 'ListParagraph'
        $b | Should -Match '<w:ind w:left="720"/>'
        $b | Should -Match '<w:contextualSpacing/>'
    }

    It 'Hyperlink character style is the template hyperlink colour, underlined' {
        $b = Get-StyleBlock $script:styles 'Hyperlink'
        $b | Should -Match '<w:color w:val="FFA086"/>'
        $b | Should -Match '<w:u w:val="single"/>'
    }

    It 'Header and Footer styles are single-spaced with no space after and the template right tab at 9072 (<Id>)' -ForEach @(
        @{ Id = 'Header' }, @{ Id = 'Footer' }
    ) {
        # The template also carries a centre tab at 4536 in these styles; the typed style
        # API cannot express it, so it sits on the footer paragraph itself (asserted with
        # the footer artwork below) and renders identically.
        $b = Get-StyleBlock $script:styles $Id
        $b | Should -Match '<w:basedOn w:val="Normal"/>'
        $b | Should -Match '<w:tab w:val="right" w:pos="9072"/>'
        $b | Should -Match '<w:spacing w:after="0" w:line="240" w:lineRule="auto"/>'
    }

    It 'the old generator palette is gone from the style set (grey prose, purple tints, pink cost colour)' {
        foreach ($hex in @('6A6A8E', 'F3F0FA', 'E8E0F5', 'FFF0EB', 'D94070')) {
            $script:styles | Should -Not -Match $hex
        }
    }

    It 'fonts are named, not embedded (parity with the source, which does not embed Axiforma either)' {
        @(Get-DocxEntryNames $script:rep.Docx | Where-Object { $_ -like 'word/fonts/*' }).Count | Should -Be 0
    }
}

Describe 'docx brand -- numbering definitions match the template' -Skip:(-not $script:canRender) {
    BeforeAll { $script:numbering = Read-DocxPart $script:rep.Docx 'word/numbering.xml' }

    It 'defines the decimal heading ladder 1 / 1.1 / 1.1.1 with the template indents' {
        $script:numbering | Should -Match '<w:lvlText w:val="%1"/>'
        $script:numbering | Should -Match '<w:lvlText w:val="%1\.%2"/>'
        $script:numbering | Should -Match '<w:lvlText w:val="%1\.%2\.%3"/>'
        $script:numbering | Should -Match '<w:ind w:left="432" w:hanging="432"/>'
        $script:numbering | Should -Match '<w:ind w:left="576" w:hanging="576"/>'
        $script:numbering | Should -Match '<w:ind w:left="720" w:hanging="720"/>'
    }

    It 'defines the dash bullet in Axiforma with the template indent' {
        # docx-js always ships its own default bullet level (a filled circle) ahead of ours,
        # so the dash level is located by its text, not by position.
        $lvl = [regex]::Match($script:numbering, '<w:lvl w:ilvl="0"[^>]*>(?:(?!</w:lvl>).)*<w:lvlText w:val="-"/>(?:(?!</w:lvl>).)*</w:lvl>', 'Singleline').Value
        $lvl | Should -Not -BeNullOrEmpty
        $lvl | Should -Match '<w:numFmt w:val="bullet"/>'
        $lvl | Should -Match 'w:ascii="Axiforma"'
        $lvl | Should -Match '<w:ind w:left="720" w:hanging="360"/>'
    }

    It 'bullet paragraphs in the body use the dash level, not the library default' {
        $doc = Read-DocxPart $script:rep.Docx 'word/document.xml'
        $bulletParas = [regex]::Matches($doc, '<w:p\b(?:(?!</w:p>).)*<w:pStyle w:val="ListParagraph"/>(?:(?!</w:p>).)*</w:p>', 'Singleline')
        $bulletParas.Count | Should -BeGreaterThan 0
        $numId = [regex]::Match($bulletParas[0].Value, '<w:numId w:val="(\d+)"/>').Groups[1].Value
        $abstractId = [regex]::Match($script:numbering, ('<w:num w:numId="{0}"[^>]*>\s*<w:abstractNumId w:val="(\d+)"/>' -f $numId)).Groups[1].Value
        $abstractId | Should -Not -BeNullOrEmpty
        $abstract = [regex]::Match($script:numbering, ('<w:abstractNum w:abstractNumId="{0}"[^>]*>.*?</w:abstractNum>' -f $abstractId), 'Singleline').Value
        $abstract | Should -Match '<w:lvlText w:val="-"/>'
    }
}

Describe 'docx brand -- header and footer artwork is anchored exactly as in the template (<Name>)' -Skip:(-not $script:canRender) -ForEach @(
    @{ Name = 'assessment' }, @{ Name = 'remediation' }
) {
    BeforeAll {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $script:hdrDefault = Get-SectionPart $docx 'header' 'default'
        $script:hdrFirst   = Get-SectionPart $docx 'header' 'first'
        $script:ftrDefault = Get-SectionPart $docx 'footer' 'default'
        $script:ftrFirst   = Get-SectionPart $docx 'footer' 'first'
        function script:Get-Extent([string]$Part) {
            $m = [regex]::Match($Part, '<wp:extent cx="(\d+)" cy="(\d+)"/>')
            if (-not $m.Success) { return $null }
            return @{ Cx = [long]$m.Groups[1].Value; Cy = [long]$m.Groups[2].Value }
        }
    }

    It 'the all-pages header carries the logo strip: full page width, aligned to the page left edge, 449580 EMU above the header paragraph, template stacking order' {
        $script:hdrDefault | Should -Not -BeNullOrEmpty
        $script:hdrDefault | Should -Match '<wp:anchor'
        $e = Get-Extent $script:hdrDefault
        [math]::Abs($e.Cx - 7574999) | Should -BeLessOrEqual 10
        [math]::Abs($e.Cy - 899999)  | Should -BeLessOrEqual 10
        $script:hdrDefault | Should -Match '<wp:positionH relativeFrom="page">\s*<wp:align>left</wp:align>'
        $script:hdrDefault | Should -Match '<wp:positionV relativeFrom="paragraph">\s*<wp:posOffset>-449580</wp:posOffset>'
        $script:hdrDefault | Should -Match '<wp:wrapNone/>'
        $script:hdrDefault | Should -Match 'relativeHeight="251660288"'
    }

    It 'the first-page header carries the colour bar: same extent, offset -880745 EMU from the column, -449580 EMU from the paragraph' {
        $script:hdrFirst | Should -Not -BeNullOrEmpty
        $e = Get-Extent $script:hdrFirst
        [math]::Abs($e.Cx - 7574999) | Should -BeLessOrEqual 10
        [math]::Abs($e.Cy - 899999)  | Should -BeLessOrEqual 10
        $script:hdrFirst | Should -Match '<wp:positionH relativeFrom="column">\s*<wp:posOffset>-880745</wp:posOffset>'
        $script:hdrFirst | Should -Match '<wp:positionV relativeFrom="paragraph">\s*<wp:posOffset>-449580</wp:posOffset>'
        $script:hdrFirst | Should -Match '<wp:wrapNone/>'
        $script:hdrFirst | Should -Match 'relativeHeight="251658240"'
    }

    It 'the first-page footer carries the easi watermark: 7581600 x 3045508 EMU, page-left, 2411730 EMU above the footer paragraph' {
        $script:ftrFirst | Should -Not -BeNullOrEmpty
        $e = Get-Extent $script:ftrFirst
        [math]::Abs($e.Cx - 7581600) | Should -BeLessOrEqual 10
        [math]::Abs($e.Cy - 3045508) | Should -BeLessOrEqual 10
        $script:ftrFirst | Should -Match '<wp:positionH relativeFrom="page">\s*<wp:align>left</wp:align>'
        $script:ftrFirst | Should -Match '<wp:positionV relativeFrom="paragraph">\s*<wp:posOffset>-2411730</wp:posOffset>'
        $script:ftrFirst | Should -Match '<wp:wrapNone/>'
        $script:ftrFirst | Should -Match 'relativeHeight="251659264"'
    }

    It 'the all-pages footer reads "page / total" then the document date at the centre tab, no artwork' {
        $script:ftrDefault | Should -Not -BeNullOrEmpty
        $script:ftrDefault | Should -Not -Match '<wp:anchor'
        $script:ftrDefault | Should -Match '<w:instrText[^>]*>\s*PAGE\s*</w:instrText>'
        $script:ftrDefault | Should -Match '<w:instrText[^>]*>\s*NUMPAGES\s*</w:instrText>'
        $script:ftrDefault | Should -Match '<w:t[^>]*>/ </w:t>'
        $script:ftrDefault | Should -Match '<w:tab/>'
        $script:ftrDefault | Should -Match '<w:tab w:val="center" w:pos="4536"/>'
        $script:ftrDefault | Should -Match '<w:tab w:val="right" w:pos="9072"/>'
        $script:ftrDefault | Should -Match '<w:pStyle w:val="Footer"/>'
        $script:ftrDefault | Should -Match ([regex]::Escape($script:reportDate))
        # The page fields come first, the date after the tab.
        $script:ftrDefault.IndexOf('NUMPAGES') | Should -BeLessThan $script:ftrDefault.IndexOf($script:reportDate)
        # Static document date, not a live DATE field (a deliverable's date must not change on every open).
        $script:ftrDefault | Should -Not -Match 'DATE \\@'
    }
}

Describe 'docx brand -- cover composition and Table of Contents' -Skip:(-not $script:canRender) {
    It 'the cover opens with the document name in the Title style (<Name>)' -ForEach @(
        @{ Name = 'assessment';  Title = 'M365 License Optimization Assessment' },
        @{ Name = 'remediation'; Title = 'M365 License Remediation Proposal' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        $titlePara = [regex]::Match($doc, '<w:p\b(?:(?!</w:p>).)*<w:pStyle w:val="Title"/>(?:(?!</w:p>).)*</w:p>', 'Singleline').Value
        $titlePara | Should -Not -BeNullOrEmpty
        $titlePara | Should -Match ([regex]::Escape($Title))
    }

    It 'the cover carries the identity block (EASI, consultant name and role from the engagement file) and the classification line' {
        $doc = Read-DocxPart $script:rep.Docx 'word/document.xml'
        $tocIdx = $doc.IndexOf('Table of Contents')
        $tocIdx | Should -BeGreaterThan 0
        $cover = $doc.Substring(0, $tocIdx)
        $cover | Should -Match '<w:tbl>'
        $cover | Should -Match '>EASI<'
        $cover | Should -Match 'Fixture Consultant'
        $cover | Should -Match 'Fixture Role'
        $cover | Should -Match 'Classification: Confidential\.'
        $cover | Should -Match 'Fixture Customer'
    }

    It 'falls back to EASI alone when no engagement file is available' {
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--engagement', (Join-Path $script:work 'does-not-exist.json'))
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $doc = Read-DocxPart $r.Docx 'word/document.xml'
        $doc | Should -Match '>EASI<'
        $doc | Should -Not -Match 'Fixture Consultant'
    }

    It 'a role without a name never prints alone: the cover names EASI only' {
        $eng = Join-Path $script:work 'role-only.json'
        @{ ConsultantRole = 'Fixture Role Only' } | ConvertTo-Json | Set-Content -LiteralPath $eng -Encoding UTF8
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--engagement', $eng)
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $doc = Read-DocxPart $r.Docx 'word/document.xml'
        $doc | Should -Match '>EASI<'
        $doc | Should -Not -Match 'Fixture Role Only'
    }

    It 'a name without a role prints the name beneath EASI' {
        $eng = Join-Path $script:work 'name-only.json'
        @{ ConsultantName = 'Fixture Name Only' } | ConvertTo-Json | Set-Content -LiteralPath $eng -Encoding UTF8
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--engagement', $eng)
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        (Read-DocxPart $r.Docx 'word/document.xml') | Should -Match 'Fixture Name Only'
    }

    It 'the proposal cover carries the proposal date as a plain line, with no "Generated" label' {
        $doc = Read-DocxPart $script:rem.Docx 'word/document.xml'
        $doc | Should -Match ([regex]::Escape($script:reportDate))
        $doc | Should -Not -Match 'Generated:'
    }

    It 'a Table of Contents block follows the cover, headed in the TOC Heading style, and Word is asked to fill it on open (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        # docx-js marks the block with the sdt alias (Word adds its own gallery marker on
        # first save); the field asks for heading levels 1-3 with hyperlinks.
        $doc | Should -Match '<w:sdtPr>\s*<w:alias w:val="Table of Contents"/>'
        $doc | Should -Match '<w:instrText[^>]*>\s*TOC [^<]*\\o &quot;1-3&quot;'
        $doc | Should -Match '<w:instrText[^>]*>\s*TOC [^<]*\\h'
        $doc | Should -Match '<w:pStyle w:val="TOCHeading"/>'
        $headIdx = $doc.IndexOf('<w:pStyle w:val="TOCHeading"/>')
        $galleryIdx = $doc.IndexOf('<w:alias w:val="Table of Contents"/>')
        $headIdx | Should -BeLessThan $galleryIdx
        # <w:updateFields/> with no attribute means true in OOXML (docx-js's on/off form).
        (Read-DocxPart $docx 'word/settings.xml') | Should -Match '<w:updateFields( w:val="(true|1|on)")?/>'
    }
}

Describe 'docx brand -- body content goes through the template styles' -Skip:(-not $script:canRender) {
    It 'every heading paragraph relies on its style: no inline colour or size overrides (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        $heads = [regex]::Matches($doc, '<w:p\b(?:(?!</w:p>).)*<w:pStyle w:val="Heading[123]"/>(?:(?!</w:p>).)*</w:p>', 'Singleline')
        $heads.Count | Should -BeGreaterThan 3
        foreach ($h in $heads) {
            $h.Value | Should -Not -Match '<w:color '
            $h.Value | Should -Not -Match '<w:sz '
        }
    }

    It 'bullets are real list paragraphs, never a typed bullet glyph (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        $doc.Contains([string][char]0x2022) | Should -BeFalse
        $doc | Should -Match '<w:pStyle w:val="ListParagraph"/>'
        $doc | Should -Match '<w:numPr>'
    }

    It 'prose renders at the template body size: the old 7/8/9/11/12pt run sizes are gone (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        foreach ($sz in @(14, 16, 18, 22, 24)) {
            $doc | Should -Not -Match ('<w:sz w:val="{0}"/>' -f $sz)
        }
    }

    It 'the old generator palette is gone from the body (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        foreach ($hex in @('6A6A8E', 'F3F0FA', 'E8E0F5', 'FFF0EB', 'D94070', 'CCCCCC')) {
            $doc | Should -Not -Match $hex
        }
    }

    It 'tables are the template grid: 0.5pt single borders in the automatic colour, no shading (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        # docx-js writes border attributes as val, color, sz, space.
        $borders = [regex]::Matches($doc, '<w:(top|bottom|left|right|insideH|insideV) w:val="single" w:color="([^"]+)" w:sz="(\d+)" w:space="(\d+)"/>')
        $borders.Count | Should -BeGreaterThan 8
        foreach ($b in $borders) {
            $b.Groups[2].Value | Should -Be 'auto'
            $b.Groups[3].Value | Should -Be '4'
            $b.Groups[4].Value | Should -Be '0'
        }
        # Every table-level border set is the grid or (the cover identity block) none.
        $sets = [regex]::Matches($doc, '<w:tblBorders>.*?</w:tblBorders>', 'Singleline')
        $sets.Count | Should -BeGreaterThan 2
        foreach ($s in $sets) { $s.Value | Should -Match 'w:val="(single|none)"' ; $s.Value | Should -Not -Match 'w:sz="1"' }
        $doc | Should -Not -Match '<w:shd '
    }

    It 'the document properties name the consultant as author and last editor when the engagement file names one -- never a library placeholder (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $core = Read-DocxPart $docx 'docProps/core.xml'
        $core | Should -Match '<dc:creator>Fixture Consultant</dc:creator>'
        $core | Should -Match '<cp:lastModifiedBy>Fixture Consultant</cp:lastModifiedBy>'
        $core | Should -Not -Match 'Un-named'
    }

    It 'the document properties name EASI as author and last editor when no consultant is configured' {
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--engagement', (Join-Path $script:work 'does-not-exist.json'))
        $core = Read-DocxPart $r.Docx 'docProps/core.xml'
        $core | Should -Match '<dc:creator>EASI</dc:creator>'
        $core | Should -Match '<cp:lastModifiedBy>EASI</cp:lastModifiedBy>'
    }

    It 'the wording carries no generation tell (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $docx = if ($Name -eq 'assessment') { $script:rep.Docx } else { $script:rem.Docx }
        $doc = Read-DocxPart $docx 'word/document.xml'
        $doc | Should -Not -Match 'this tool'
        $doc | Should -Not -Match 'Generated:'
        $doc | Should -Not -Match '(?i)generated by'
    }

    It 'a compliance figure is reported even when the spend figures are absent' {
        $payload = @{ wordStyle = 'Current'; customerName = 'Fixture Customer'; reportDate = $script:reportDate; complianceCost = 'EUR 1.000,00' }
        $r = Invoke-Generator $script:reportJs $payload @('--assets', $script:assets)
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $doc = Read-DocxPart $r.Docx 'word/document.xml'
        $doc | Should -Match 'Potential Compliance Costs'
        $doc | Should -Not -Match 'Total Annual Spend'
    }
}

Describe 'docx brand -- building blocks (node)' -Skip:(-not $script:canRender) {
    BeforeAll {
        # A probe that uses the module directly: heading() at all three levels, the width
        # fitter on degenerate input, and the header-only image reader.
        $probe = Join-Path $script:work 'probe.js'
        $png = Join-Path $script:work 'probe.png'
        [IO.File]::WriteAllBytes($png, [Convert]::FromBase64String('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAADElEQVQI12NgYGAAAAAEAAHI6uv5AAAAAElFTkSuQmCC'))
        $out = Join-Path $script:work 'probe.docx'
        @'
const path = require('path');
const [root, outPath, pngPath] = process.argv.slice(2);
const brand = require(path.join(root, 'report', 'docx-brand.js'));
const { Packer, HeadingLevel } = require(path.join(root, 'node_modules', 'docx'));
const fs = require('fs');
const doc = brand.createDocument({
  children: [brand.heading('One'), brand.heading('Two', HeadingLevel.HEADING_2), brand.heading('Three', HeadingLevel.HEADING_3)],
  assets: { headerAllPages: null, headerFrontPage: null, footerFrontPage: null },
  footerDate: ''
});
Packer.toBuffer(doc).then(b => {
  fs.writeFileSync(outPath, b);
  console.log(JSON.stringify({
    empty: brand.fitWidths([]), zeros: brand.fitWidths([0, 0]), three: brand.fitWidths([1, 1, 1]),
    png: brand.imageDimensions(fs.readFileSync(pngPath)), none: brand.imageDimensions(Buffer.from('not an image'))
  }));
});
'@ | Set-Content -LiteralPath $probe -Encoding UTF8
        $raw = & node $probe $script:root $out $png 2>&1
        $script:probeJson = ($raw | Where-Object { $_ -isnot [System.Management.Automation.ErrorRecord] } | ForEach-Object { $_.ToString() }) -join ''
        $script:probeDocx = $out
    }

    It 'heading() numbers all three levels (1 / 1.1 / 1.1.1) on the paragraph, on one instance' {
        $doc = Read-DocxPart $script:probeDocx 'word/document.xml'
        foreach ($pair in @(@('Heading1', 0), @('Heading2', 1), @('Heading3', 2))) {
            $p = [regex]::Match($doc, ('<w:p\b(?:(?!</w:p>).)*<w:pStyle w:val="{0}"/>(?:(?!</w:p>).)*</w:p>' -f $pair[0]), 'Singleline').Value
            $p | Should -Not -BeNullOrEmpty
            $p | Should -Match ('<w:ilvl w:val="{0}"/>' -f $pair[1])
        }
        @([regex]::Matches($doc, '<w:numId w:val="(\d+)"/>') | ForEach-Object { $_.Groups[1].Value } | Select-Object -Unique).Count | Should -Be 1
    }

    It 'fitWidths() never yields NaN: empty and all-zero inputs fall back to equal columns spanning the content width' {
        $j = $script:probeJson | ConvertFrom-Json
        @($j.empty) | Should -Be @(9072)
        @($j.zeros) | Should -Be @(4536, 4536)
        (@($j.three) | Measure-Object -Sum).Sum | Should -Be 9072
    }

    It 'imageDimensions() reads PNG headers and returns null for a non-image' {
        $j = $script:probeJson | ConvertFrom-Json
        $j.png.width  | Should -Be 2
        $j.png.height | Should -Be 2
        $j.none | Should -BeNullOrEmpty
    }
}

Describe 'docx brand -- the two generators share one style set (lockstep)' -Skip:(-not $script:canRender) {
    It 'styles.xml is byte-identical between the assessment and the proposal' {
        (Read-DocxPart $script:rep.Docx 'word/styles.xml') | Should -BeExactly (Read-DocxPart $script:rem.Docx 'word/styles.xml')
    }
    It 'numbering.xml is byte-identical between the assessment and the proposal' {
        (Read-DocxPart $script:rep.Docx 'word/numbering.xml') | Should -BeExactly (Read-DocxPart $script:rem.Docx 'word/numbering.xml')
    }
}

Describe 'docx brand -- missing artwork warns loudly and never blocks the document' -Skip:(-not $script:canRender) {
    BeforeAll {
        $script:emptyAssets = Join-Path $script:work 'assets-empty'
        New-Item -ItemType Directory -Path $script:emptyAssets -Force | Out-Null
        $script:noArt = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:emptyAssets)
    }

    It 'still exits 0 and writes the document' {
        $script:noArt.ExitCode | Should -Be 0 -Because $script:noArt.StdErr
        $script:noArt.Exists | Should -BeTrue
    }

    It 'names every missing file by its expected path on stderr' {
        foreach ($n in $script:assetNames) {
            $script:noArt.StdErr | Should -Match ('brand image not found.*' + [regex]::Escape($n))
        }
    }

    It 'renders the header and footer parts without artwork' {
        foreach ($ref in @(@('header', 'default'), @('header', 'first'), @('footer', 'first'))) {
            $part = Get-SectionPart $script:noArt.Docx $ref[0] $ref[1]
            $part | Should -Not -BeNullOrEmpty -Because ('the ' + $ref[1] + ' ' + $ref[0] + ' part must still exist')
            $part | Should -Not -Match '<wp:anchor'
        }
    }

    It '--cover still overrides the first-page watermark (the PowerShell -LogoPath path)' {
        $onlyCover = Join-Path $script:work 'cover-override.jpg'
        [IO.File]::WriteAllBytes($onlyCover, [Convert]::FromBase64String($script:footerJpegB64))
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:emptyAssets, '--cover', $onlyCover)
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        (Get-SectionPart $r.Docx 'footer' 'first') | Should -Match '<wp:posOffset>-2411730</wp:posOffset>'
        $r.StdErr | Should -Not -Match 'footer-frontpage\.jpg'
        $r.StdErr | Should -Match 'header-allpages\.jpg'
    }

    It 'an override of another shape is fitted to the slot width at its own aspect ratio, bottom edge kept, and the fit is reported -- never stretched' {
        $square = Join-Path $script:work 'square-override.jpg'
        [IO.File]::WriteAllBytes($square, [Convert]::FromBase64String($script:tinyJpegB64))
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--cover', $square)
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $part = Get-SectionPart $r.Docx 'footer' 'first'
        $m = [regex]::Match($part, '<wp:extent cx="(\d+)" cy="(\d+)"/>')
        $m.Success | Should -BeTrue
        $cx = [long]$m.Groups[1].Value; $cy = [long]$m.Groups[2].Value
        [math]::Abs($cx - 7581600) | Should -BeLessOrEqual 10   # slot width kept
        [math]::Abs($cy - $cx)     | Should -BeLessOrEqual 10   # square image -> square extent
        $off = [long]([regex]::Match($part, '<wp:posOffset>(-?\d+)</wp:posOffset>').Groups[1].Value)
        # Bottom edge where the template's picture ends: offset + height is invariant.
        [math]::Abs(($off + $cy) - (-2411730 + 3045508)) | Should -BeLessOrEqual 10
        $r.StdErr | Should -Match 'fitted to the slot width'
    }

    It 'an override that exists but cannot be read warns and the document still renders' {
        $dirAsImage = Join-Path $script:work 'not-a-file-dir'
        New-Item -ItemType Directory -Path $dirAsImage -Force | Out-Null
        $r = Invoke-Generator $script:reportJs $script:assessmentPayload @('--assets', $script:assets, '--cover', $dirAsImage)
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $r.Exists | Should -BeTrue
        $r.StdErr | Should -Match 'brand image not readable'
        (Get-SectionPart $r.Docx 'footer' 'first') | Should -Not -Match '<wp:anchor'
    }
}

Describe 'docx brand -- both generators find their default artwork and engagement file at the repository root, one level above report/' -Skip:(-not $script:canRender) {
    # The two CLIs live in report/ and hand docx-brand.js's parseCli the REPOSITORY ROOT (path.resolve(__dirname, '..')); parseCli defaults to
    # <dir>/assets and <dir>/LOA-Engagement.json. Every test above passes --assets and --engagement, so none of them proves the DEFAULTS -- and the
    # defaults are exactly what living in report/ can break. A test that gives parseCli a correct root cannot show that the callers hand it one, so
    # this runs the two CLIs themselves, copied into a repository root of their own, from a working directory unrelated to it.
    #
    # THE FIXTURE is a NEW temp directory, never inside $script:work (whose AfterAll removes recursively):
    #   <fixture>\report\generate-report.js, remediation-doc.js, docx-brand.js   copies of the repository under test, taken here, so a change to a real file reaches the copy
    #   <fixture>\assets\                                                          synthetic artwork under the template's file names
    #   <fixture>\LOA-Engagement.json                                              a synthetic identity with distinctive values
    #   <fixture>\node_modules                                                     a JUNCTION to the install the repository uses (the CLIs require('docx'))
    # The junction is the one dangerous thing in here: a recursive delete that followed it would empty the shared install. AfterAll verifies that it is
    # still the junction this file created, unlinks it WITHOUT recursion, asserts it is gone, and only then removes the fixture directory.
    BeforeAll {
        $script:r5 = @{ Fixture = $null; Target = $null }

        # Nothing below is skipped. The render gate that let this Describe run says node and the docx install are present, so a fixture that cannot be
        # built is a FAILURE (this BeforeAll throws and every It here fails), never a skip.
        if ($null -eq (Get-Command node -ErrorAction SilentlyContinue)) { throw 'the fixture needs node, which the render gate found' }
        $install = Join-Path $script:root 'node_modules'
        if (-not (Test-Path -LiteralPath (Join-Path $install 'docx'))) { throw "the fixture needs the docx package at $install" }
        # The install the repository uses, resolved to the directory itself (a worktree's node_modules is a junction to the shared install).
        $linked = [System.IO.Directory]::ResolveLinkTarget($install, $true)
        $script:r5.Target = if ($null -ne $linked) { $linked.FullName } else { (Get-Item -LiteralPath $install -Force).FullName }
        if (-not (Test-Path -LiteralPath (Join-Path $script:r5.Target 'docx'))) { throw "the install resolves to $($script:r5.Target), which holds no docx package" }

        function script:Get-R5Sha256 {
            param([string]$Path)
            return [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData([System.IO.File]::ReadAllBytes($Path)))
        }
        function script:New-R5AssetDir {
            # The file's New-AssetDir idiom (the template's three file names, JPEG fixtures) with bytes that differ per FILE and per SET: a JPEG reader
            # stops at the end-of-image marker, so a trailer after it changes the bytes and nothing the generators read. Returns file name -> SHA-256.
            param([string]$Dir, [string]$Tag)
            New-Item -ItemType Directory -Path $Dir -Force -ErrorAction Stop | Out-Null
            $hashes = @{}
            foreach ($n in $script:assetNames) {
                $b64 = if ($n -eq 'footer-frontpage.jpg') { $script:footerJpegB64 } else { $script:headerJpegB64 }
                $bytes = [byte[]]([Convert]::FromBase64String($b64) + [System.Text.Encoding]::ASCII.GetBytes("`n$Tag/$n"))
                [System.IO.File]::WriteAllBytes((Join-Path $Dir $n), $bytes)
                $hashes[$n] = [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes))
            }
            return $hashes
        }
        function script:Get-R5MediaHash {
            # SHA-256 of every picture part of a rendered document; the caller assigns the result before it pipes it.
            param([string]$Docx)
            $zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
            try {
                $found = @()
                foreach ($entry in @($zip.Entries | Where-Object { $_.FullName -like 'word/media/*' -and $_.Name })) {
                    $buffer = [System.IO.MemoryStream]::new()
                    $stream = $entry.Open()
                    try { $stream.CopyTo($buffer) } finally { $stream.Dispose() }
                    $found += [Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($buffer.ToArray()))
                }
                return , @($found)
            } finally { $zip.Dispose() }
        }
        function script:Get-R5RepoConfigSnapshot {
            # What the owner keeps in the repository root: the file LIST of assets/ (names, sizes, times -- never the contents) and the engagement file's
            # size and time, or the fact that either is absent. Nothing here reads a file.
            $assetsDir = Join-Path $script:root 'assets'
            $lines = @()
            if (Test-Path -LiteralPath $assetsDir) {
                $lines += @(Get-ChildItem -LiteralPath $assetsDir -Recurse -Force | Sort-Object FullName | ForEach-Object {
                    '{0}|{1}|{2}|{3}' -f $_.FullName.Substring($assetsDir.Length), $_.PSIsContainer, $(if ($_.PSIsContainer) { 0 } else { $_.Length }), $_.LastWriteTimeUtc.Ticks
                })
            } else { $lines += '<no assets directory>' }
            $engagement = Join-Path $script:root 'LOA-Engagement.json'
            if (Test-Path -LiteralPath $engagement) {
                $item = Get-Item -LiteralPath $engagement -Force
                $lines += ('LOA-Engagement.json|{0}|{1}' -f $item.Length, $item.LastWriteTimeUtc.Ticks)
            } else { $lines += '<no LOA-Engagement.json>' }
            return ($lines -join "`n")
        }

        $script:r5SnapshotBefore = Get-R5RepoConfigSnapshot

        $fixture = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-docxbrand-root-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $fixture -ErrorAction Stop | Out-Null
        $script:r5.Fixture = $fixture
        $reportDir = Join-Path $fixture 'report'
        New-Item -ItemType Directory -Path $reportDir -ErrorAction Stop | Out-Null
        foreach ($n in @('generate-report.js', 'remediation-doc.js', 'docx-brand.js')) {
            Copy-Item -LiteralPath (Join-Path $script:root "report\$n") -Destination $reportDir -ErrorAction Stop
        }
        $script:r5DefaultArt = New-R5AssetDir -Dir (Join-Path $fixture 'assets') -Tag 'ROOT-DEFAULT'
        $script:r5OverrideArt = New-R5AssetDir -Dir (Join-Path $fixture 'override\assets') -Tag 'OVERRIDE'
        @{ ConsultantName = 'Rootdefault Consultant Alpha'; ConsultantRole = 'Rootdefault Role Alpha' } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $fixture 'LOA-Engagement.json') -Encoding UTF8
        @{ ConsultantName = 'Override Consultant Beta'; ConsultantRole = 'Override Role Beta' } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $fixture 'override\engagement.json') -Encoding UTF8

        # The junction last, so a failure above leaves nothing dangerous behind. It is VERIFIED at once and again before it is unlinked.
        $junction = Join-Path $fixture 'node_modules'
        New-Item -ItemType Junction -Path $junction -Target $script:r5.Target -ErrorAction Stop | Out-Null
        $link = Get-Item -LiteralPath $junction -Force
        if ($link.LinkType -ne 'Junction' -or -not [string]::Equals(([string]@($link.Target)[0]).TrimEnd('\'), $script:r5.Target.TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) {
            throw "the fixture's node_modules is not the junction to $($script:r5.Target) that was asked for"
        }

        # A working directory unrelated to everything: empty, and neither the fixture nor the repository.
        $script:r5Cwd = Join-Path $script:work ('cwd-' + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $script:r5Cwd -ErrorAction Stop | Out-Null
        $generate = Join-Path $reportDir 'generate-report.js'
        $remediate = Join-Path $reportDir 'remediation-doc.js'
        $overrideArgs = @('--assets', (Join-Path $fixture 'override\assets'), '--engagement', (Join-Path $fixture 'override\engagement.json'))
        Push-Location -LiteralPath $script:r5Cwd
        try {
            $script:r5DefaultRep = Invoke-Generator $generate $script:assessmentPayload @()
            $script:r5DefaultRem = Invoke-Generator $remediate $script:remediationPayload @()
            $script:r5OverrideRep = Invoke-Generator $generate $script:assessmentPayload $overrideArgs
            $script:r5OverrideRem = Invoke-Generator $remediate $script:remediationPayload $overrideArgs
        } finally { Pop-Location }
    }

    AfterAll {
        $fixture = if ($script:r5) { $script:r5.Fixture } else { $null }
        if ($fixture -and (Test-Path -LiteralPath $fixture)) {
            $junction = Join-Path $fixture 'node_modules'
            try {
                $link = Get-Item -LiteralPath $junction -Force -ErrorAction SilentlyContinue
                if ($null -ne $link) {
                    # Only the junction this file created, and only as a link: a real directory here is refused by the non-recursive delete below.
                    if ($link.LinkType -ne 'Junction' -or -not [string]::Equals(([string]@($link.Target)[0]).TrimEnd('\'), $script:r5.Target.TrimEnd('\'), [System.StringComparison]::OrdinalIgnoreCase)) {
                        throw "refusing to clean up: $junction is not the junction to $($script:r5.Target) that this file created"
                    }
                    [System.IO.Directory]::Delete($junction)
                }
                if ($null -ne (Get-Item -LiteralPath $junction -Force -ErrorAction SilentlyContinue)) { throw "the junction $junction is still there after it was unlinked" }
            } finally {
                # Recursion only once no junction is left under the fixture.
                if ($null -eq (Get-Item -LiteralPath $junction -Force -ErrorAction SilentlyContinue)) {
                    Remove-Item -LiteralPath $fixture -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }

    It 'is a repository root of its own: outside the repository under test, copies of the three report/ files, the artwork and identity in the root, nothing beside the scripts, a verified junction to the install' {
        $fixture = $script:r5.Fixture
        $fixture | Should -Not -BeNullOrEmpty
        ($fixture.TrimEnd('\') + '\').StartsWith(($script:root.TrimEnd('\') + '\'), [System.StringComparison]::OrdinalIgnoreCase) | Should -BeFalse -Because 'the fixture lies outside the repository under test'
        ($fixture.TrimEnd('\') + '\').StartsWith(($script:work.TrimEnd('\') + '\'), [System.StringComparison]::OrdinalIgnoreCase) | Should -BeFalse -Because 'the fixture lies outside the folder this file removes recursively'
        foreach ($n in @('generate-report.js', 'remediation-doc.js', 'docx-brand.js')) {
            (Get-R5Sha256 (Join-Path $fixture "report\$n")) | Should -Be (Get-R5Sha256 (Join-Path $script:root "report\$n")) -Because "report/$n is a copy of the repository's file"
        }
        Test-Path -LiteralPath (Join-Path $fixture 'assets') | Should -BeTrue
        Test-Path -LiteralPath (Join-Path $fixture 'LOA-Engagement.json') | Should -BeTrue
        # A default that was looked up beside the scripts would find nothing: the only answer is the root.
        Test-Path -LiteralPath (Join-Path $fixture 'report\assets') | Should -BeFalse
        Test-Path -LiteralPath (Join-Path $fixture 'report\LOA-Engagement.json') | Should -BeFalse
        $link = Get-Item -LiteralPath (Join-Path $fixture 'node_modules') -Force
        $link.LinkType | Should -Be 'Junction'
        ([string]@($link.Target)[0]).TrimEnd('\') | Should -Be $script:r5.Target.TrimEnd('\')
        Test-Path -LiteralPath (Join-Path $fixture 'node_modules\docx') | Should -BeTrue
        # The working directory is unrelated and was left untouched.
        ($script:r5Cwd.TrimEnd('\') + '\').StartsWith(($fixture.TrimEnd('\') + '\'), [System.StringComparison]::OrdinalIgnoreCase) | Should -BeFalse
        ($script:r5Cwd.TrimEnd('\') + '\').StartsWith(($script:root.TrimEnd('\') + '\'), [System.StringComparison]::OrdinalIgnoreCase) | Should -BeFalse
        @(Get-ChildItem -LiteralPath $script:r5Cwd -Force).Count | Should -Be 0
    }

    It 'exits 0 and writes the document with no --assets and no --engagement, run from an unrelated working directory (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $r = if ($Name -eq 'assessment') { $script:r5DefaultRep } else { $script:r5DefaultRem }
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $r.Exists | Should -BeTrue
    }

    It 'prints no [docx-brand] warning: the default assets directory and engagement file are found at the repository root (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $r = if ($Name -eq 'assessment') { $script:r5DefaultRep } else { $script:r5DefaultRem }
        $r.StdErr | Should -Not -Match '\[docx-brand\] WARNING' -Because $r.StdErr
    }

    It 'embeds all three pieces of the default artwork, byte for byte: the document carries the fixture''s pictures (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $r = if ($Name -eq 'assessment') { $script:r5DefaultRep } else { $script:r5DefaultRem }
        $media = Get-R5MediaHash $r.Docx
        $media.Count | Should -BeGreaterThan 0 -Because 'the document should carry pictures at all'
        foreach ($n in $script:assetNames) {
            $media | Should -Contain $script:r5DefaultArt[$n] -Because "the fixture's assets/$n"
        }
    }

    It 'names the default engagement file''s consultant as author and last editor and on the cover (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $r = if ($Name -eq 'assessment') { $script:r5DefaultRep } else { $script:r5DefaultRem }
        $core = Read-DocxPart $r.Docx 'docProps/core.xml'
        $core | Should -Match '<dc:creator>Rootdefault Consultant Alpha</dc:creator>'
        $core | Should -Match '<cp:lastModifiedBy>Rootdefault Consultant Alpha</cp:lastModifiedBy>'
        $doc = Read-DocxPart $r.Docx 'word/document.xml'
        $tocIdx = $doc.IndexOf('Table of Contents')
        $tocIdx | Should -BeGreaterThan 0
        $cover = $doc.Substring(0, $tocIdx)
        $cover | Should -Match 'Rootdefault Consultant Alpha'
        $cover | Should -Match 'Rootdefault Role Alpha'
    }

    It 'lets an explicit --assets and --engagement win over the root defaults: the override''s pictures and identity appear and the defaults'' do not (<Name>)' -ForEach @(
        @{ Name = 'assessment' }, @{ Name = 'remediation' }
    ) {
        $r = if ($Name -eq 'assessment') { $script:r5OverrideRep } else { $script:r5OverrideRem }
        $r.ExitCode | Should -Be 0 -Because $r.StdErr
        $r.StdErr | Should -Not -Match '\[docx-brand\] WARNING' -Because $r.StdErr
        $media = Get-R5MediaHash $r.Docx
        foreach ($n in $script:assetNames) {
            $media | Should -Contain $script:r5OverrideArt[$n] -Because "the override's $n"
            $media | Should -Not -Contain $script:r5DefaultArt[$n] -Because "the root default's $n must not appear beside an override"
        }
        $core = Read-DocxPart $r.Docx 'docProps/core.xml'
        $core | Should -Match '<dc:creator>Override Consultant Beta</dc:creator>'
        $core | Should -Not -Match 'Rootdefault'
        $doc = Read-DocxPart $r.Docx 'word/document.xml'
        $cover = $doc.Substring(0, $doc.IndexOf('Table of Contents'))
        $cover | Should -Match 'Override Consultant Beta'
        $cover | Should -Match 'Override Role Beta'
        $doc | Should -Not -Match 'Rootdefault'
    }

    It 'resolves the docx package from the fixture root: upward resolution from report/ reaches the root install through the junction' {
        $report = Join-Path $script:r5.Fixture 'report'
        $js = "console.log(require.resolve('docx', { paths: [process.argv[1]] }))"
        # --preserve-symlinks keeps the path the resolution walked, which shows WHICH node_modules answered; without it Node reports the real path behind the junction.
        $walked = [string](& node --preserve-symlinks -e $js $report | Select-Object -First 1)
        $real = [string](& node -e $js $report | Select-Object -First 1)
        $walked | Should -Not -BeNullOrEmpty
        $walked.StartsWith((Join-Path $script:r5.Fixture 'node_modules\docx') + '\', [System.StringComparison]::OrdinalIgnoreCase) | Should -BeTrue -Because "the resolution walked to $walked"
        $real | Should -Not -BeNullOrEmpty
        $real.StartsWith((Join-Path $script:r5.Target 'docx') + '\', [System.StringComparison]::OrdinalIgnoreCase) | Should -BeTrue -Because "the real path behind the junction is $real"
    }

    It 'leaves the owner''s configuration alone: the repository''s assets/ file list and its LOA-Engagement.json are exactly as they were before the generators ran' {
        # The fixture lies outside the repository (first It), the generators were handed no path into it, and the documents above carry the fixture's
        # pictures and identity; this is the evidence that nothing was written there either.
        Get-R5RepoConfigSnapshot | Should -BeExactly $script:r5SnapshotBefore
    }
}
