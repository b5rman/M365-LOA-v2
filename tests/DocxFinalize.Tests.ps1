# DocxFinalize.Tests.ps1 -- Complete-LoaWordDocument (modules/DocxFinalize.psm1): after node
# writes a Word deliverable, Word itself refreshes and re-saves it so nothing in the file says
# "generated": the Table of Contents is filled (no update-fields prompt on first open), the
# application and author properties are Word's own, and the media parts carry Word's names.
#
# Word automation can hang (a leftover instance, a first-run dialog), so the refresh runs in
# a background job with a watchdog and the wrappers treat every failure as "skipped": the
# document node wrote is still the deliverable, and Word fills the contents on first open.
# The Word path itself runs only when LOA_TEST_WORD=1 (it needs Word and an interactive
# desktop); everything else here runs everywhere.

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\DocxFinalize.psm1" -Force -DisableNameChecking
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    $script:work = Join-Path ([System.IO.Path]::GetTempPath()) ('loa-docxfinalize-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $script:work -Force | Out-Null

    # A minimal but valid .docx: one paragraph, a Table of Contents field flagged dirty, and
    # the update-fields setting -- the shape docx-js hands over.
    function script:New-MinimalDocx {
        param([string]$Path)
        $ct = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/><Override PartName="/word/settings.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.settings+xml"/></Types>'
        $rels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/></Relationships>'
        $docRels = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/settings" Target="settings.xml"/></Relationships>'
        $doc = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p><w:r><w:fldChar w:fldCharType="begin" w:dirty="true"/><w:instrText xml:space="preserve">TOC \o "1-3" \h</w:instrText><w:fldChar w:fldCharType="separate"/><w:fldChar w:fldCharType="end"/></w:r></w:p><w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Fixture heading</w:t></w:r></w:p><w:sectPr/></w:body></w:document>'
        $settings = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:settings xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:updateFields/></w:settings>'
        $zip = [System.IO.Compression.ZipFile]::Open($Path, [System.IO.Compression.ZipArchiveMode]::Create)
        try {
            foreach ($pair in @(@('[Content_Types].xml', $ct), @('_rels/.rels', $rels), @('word/_rels/document.xml.rels', $docRels), @('word/document.xml', $doc), @('word/settings.xml', $settings))) {
                $entry = $zip.CreateEntry($pair[0])
                $sw = New-Object System.IO.StreamWriter($entry.Open(), (New-Object System.Text.UTF8Encoding($false)))
                try { $sw.Write($pair[1]) } finally { $sw.Dispose() }
            }
        } finally { $zip.Dispose() }
    }

    function script:Get-FileHashHex([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash }
}

AfterAll {
    if ($script:work -and (Test-Path -LiteralPath $script:work)) { Remove-Item -LiteralPath $script:work -Recurse -Force -ErrorAction SilentlyContinue }
}

Describe 'Complete-LoaWordDocument -- contract that never needs Word' {
    It 'is exported with the documented parameters' {
        $cmd = Get-Command Complete-LoaWordDocument -ErrorAction Stop
        $cmd.Parameters.Keys | Should -Contain 'Path'
        $cmd.Parameters.Keys | Should -Contain 'TimeoutSeconds'
        $cmd.Parameters.Keys | Should -Contain 'SkipWord'
    }

    It 'returns Finalized=$false with a reason, and never throws, for a file that does not exist' {
        $r = Complete-LoaWordDocument -Path (Join-Path $script:work 'missing.docx')
        $r.Finalized | Should -BeFalse
        $r.Reason | Should -Match 'not found'
    }

    It '-SkipWord leaves the file byte-identical and reports the skip' {
        $p = Join-Path $script:work 'skip.docx'
        New-MinimalDocx -Path $p
        $before = Get-FileHashHex $p
        $r = Complete-LoaWordDocument -Path $p -SkipWord
        $r.Finalized | Should -BeFalse
        $r.Reason | Should -Match 'skipped'
        (Get-FileHashHex $p) | Should -BeExactly $before
    }

    It 'rejects a non-positive timeout at the parameter boundary (a zero timeout would report every refresh as hung)' {
        $attr = (Get-Command Complete-LoaWordDocument).Parameters['TimeoutSeconds'].Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateRangeAttribute] }
        $attr | Should -Not -BeNullOrEmpty
        $attr.MinRange | Should -BeGreaterOrEqual 1
    }
}

Describe 'Complete-LoaWordDocument -- the Word refresh (LOA_TEST_WORD=1 only)' -Skip:($env:LOA_TEST_WORD -ne '1') {
    It 'fills the Table of Contents, clears the update-fields flag and the dirty marker, and stamps Word as the application' {
        $p = Join-Path $script:work 'word.docx'
        New-MinimalDocx -Path $p
        $r = Complete-LoaWordDocument -Path $p -TimeoutSeconds 120
        $r.Finalized | Should -BeTrue -Because $r.Reason
        $zip = [System.IO.Compression.ZipFile]::OpenRead($p)
        try {
            $read = { param($n) $e = $zip.GetEntry($n); if ($null -eq $e) { return '' }; $sr = New-Object System.IO.StreamReader($e.Open()); try { $sr.ReadToEnd() } finally { $sr.Dispose() } }
            (& $read 'word/settings.xml') | Should -Not -Match 'updateFields'
            (& $read 'word/document.xml') | Should -Not -Match 'w:dirty="true"'
            (& $read 'word/document.xml') | Should -Match 'Fixture heading'
            (& $read 'docProps/app.xml')  | Should -Match '<Application>Microsoft Office Word</Application>'
        } finally { $zip.Dispose() }
    }
}

Describe 'the two Word wrappers hand the document to Word after node succeeds (source pins)' {
    BeforeAll {
        $script:assess = Get-Content -LiteralPath "$PSScriptRoot\..\M365-AssessmentDoc.ps1" -Raw
        $script:remed  = Get-Content -LiteralPath "$PSScriptRoot\..\M365-RemediationDoc.ps1" -Raw
    }
    It 'M365-AssessmentDoc.ps1 imports the module and calls Complete-LoaWordDocument on the written docx' {
        $script:assess | Should -Match 'DocxFinalize\.psm1'
        $script:assess | Should -Match 'Complete-LoaWordDocument -Path \$docxPath'
    }
    It 'M365-RemediationDoc.ps1 imports the module and calls Complete-LoaWordDocument on the written docx' {
        $script:remed | Should -Match 'DocxFinalize\.psm1'
        $script:remed | Should -Match 'Complete-LoaWordDocument -Path \$docxPath'
    }
    It 'both wrappers call it only on the success branch, after the node exit code check' {
        foreach ($src in @($script:assess, $script:remed)) {
            $call = $src.IndexOf('Complete-LoaWordDocument -Path $docxPath')
            $exitCheck = $src.LastIndexOf('$LASTEXITCODE', $call)
            $exitCheck | Should -BeGreaterThan 0
            $call | Should -BeGreaterThan $exitCheck
        }
    }
}
