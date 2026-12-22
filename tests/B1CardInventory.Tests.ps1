BeforeAll {
    . "$PSScriptRoot/B1Parity/B1CardInventory.ps1"
    $script:records=@(Get-B1CardInventory (Split-Path $PSScriptRoot))
}
Describe 'C4 Conditional Access reader contract' {
    It 'pins legacy, mapped and downstream reads and writes by command' {
        $pins=Get-Content "$PSScriptRoot/B1Parity/B1CardInventory.txt"
        $actual=@(Get-B1CardPin $records)
        $diff=@(Compare-Object $pins $actual -CaseSensitive)
        if ($diff) {
            $changed=@($diff | ForEach-Object { $_.InputObject -replace '\|\d+\|[A-F0-9]+$','' })
            $records | Where-Object Group -in $changed | Format-List | Out-String | Write-Host
        }
        $diff | Should -BeNullOrEmpty
        @($records | Where-Object Group -like 'scenarios/*' | ForEach-Object { $_.Group.Split('|')[0] } | Sort-Object -Unique).Count | Should -Be 19
    }
    It 'prices only from the exact mapped array token on 025' {
        $source=@($records | Where-Object { $_.Group -like 'scenarios/025-*|operand|write' -and $_.Line.StartsWith('openInclusion025|') })
        $source.Count | Should -Be 1
        $source[0].Line | Should -Match ([regex]::Escape('$ctx.MissingDataSources -contains ''EntraCAGeneral'''))
        $source[0].Line | Should -Not -Match 'MissingDataSourcesStr|CaScopeEvidence|Get-LoaCaEvidenceView'
    }
}
