BeforeAll {
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -DisableNameChecking -Force
}
Describe 'R6 private report boundary' {
    It 'rejects private markers in <_>' -ForEach 'word/header1.xml','customXml/item1.xml','xl/comments1.xml','docProps/custom.xml','_rels/.rels' {
        $path="$TestDrive/test.docx"
        $z=[IO.Compression.ZipFile]::Open($path,'Create')
        try {
            $s=[IO.StreamWriter]::new($z.CreateEntry($_).Open())
            try {$s.Write('<item>private&#45;canary</item>')}finally{$s.Dispose()}
        }finally{$z.Dispose()}
        try {
            { & (Get-Module ConsultantReview) {param($p) Assert-ReviewCleanFile $p @('private-canary')} $path }|Should -Throw '*Private marker*'
        }finally{ [IO.File]::Delete($path) }
    }
    It 'rejects an escaped private note in an embedded payload' {
        $path="$TestDrive/example.html"
        Set-Content $path '<script>const text="private\u002dcanary";</script>'
        { & (Get-Module ConsultantReview) {param($p) Assert-ReviewCleanFile $p @('private-canary')} $path }|Should -Throw '*Private marker*'
    }
}
Describe 'Desktop Word refresh' {
    It 'ignores fresh editing identities, retaining text and list semantics' {
        & (Get-Module ConsultantReview) {
            $header='<w:p w14:paraId="AE29FE42"><w:t>Warning</w:t></w:p>'
            $other=$header.Replace('AE29FE42','00000001')
            $expected=ConvertTo-ReviewWordPart word/header1.xml $header
            ConvertTo-ReviewWordPart word/header1.xml $other|Should -BeExactly $expected
            ConvertTo-ReviewWordPart word/header1.xml ($other.Replace('Warning','Edited'))|Should -Not -BeExactly $expected
            $list='<w:abstractNum w:abstractNumId="2"><w:tmpl w:val="555AAABB"/><w:lvlText w:val="%1"/></w:abstractNum><w:abstractNumId w:val="2"/>'
            $other=$list.Replace('555AAABB','12345678').Replace('"2"','"3"')
            $expected=ConvertTo-ReviewWordPart word/numbering.xml $list
            ConvertTo-ReviewWordPart word/numbering.xml $other|Should -BeExactly $expected
            ConvertTo-ReviewWordPart word/numbering.xml ($other.Replace('%1','%2'))|Should -Not -BeExactly $expected
        }
    }
}
