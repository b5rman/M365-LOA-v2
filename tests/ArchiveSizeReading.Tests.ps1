BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
}

Describe 'Get-ArchiveSizeReading' {
    It 'is exported and reads a measured archive size independently of the stage-wide flag' {
        (Get-Command Get-ArchiveSizeReading -Module Helpers) | Should -Not -BeNullOrEmpty

        $reading = Get-ArchiveSizeReading -Ctx ([PSCustomObject]@{
            ArchiveSizeMB    = [decimal]1234
            ArchiveSizeLoaded = $false
        })

        $reading.Measured | Should -BeTrue
        $reading.Unmeasured | Should -BeFalse
        $reading.Absent | Should -BeFalse
        $reading.Malformed | Should -BeFalse
        $reading.Mb | Should -Be ([decimal]1234)
    }

    It 'treats a known zero as a measured reading rather than absence' {
        $reading = Get-ArchiveSizeReading -Ctx ([PSCustomObject]@{ ArchiveSizeMB = [decimal]0 })
        $reading.Measured | Should -BeTrue
        $reading.Absent | Should -BeFalse
        $reading.Mb | Should -Be ([decimal]0)
    }

    It 'never turns null, blank, or a missing property into a measured zero' {
        foreach ($ctx in @(
            [PSCustomObject]@{ ArchiveSizeMB = $null },
            [PSCustomObject]@{ ArchiveSizeMB = '' },
            [PSCustomObject]@{ ArchiveSizeMB = '   ' },
            [PSCustomObject]@{ Nothing = 1 }
        )) {
            $reading = Get-ArchiveSizeReading -Ctx $ctx
            $reading.Measured | Should -BeFalse
            $reading.Unmeasured | Should -BeTrue
            $reading.Absent | Should -BeTrue
            $reading.Malformed | Should -BeFalse
            $reading.Mb | Should -Be ([decimal]0)
        }
    }

    It 'rejects malformed and negative values without exposing them as capacity' {
        foreach ($raw in @('not a number', -1, -0.5)) {
            $reading = Get-ArchiveSizeReading -Ctx ([PSCustomObject]@{ ArchiveSizeMB = $raw })
            $reading.Measured | Should -BeFalse
            $reading.Unmeasured | Should -BeTrue
            $reading.Absent | Should -BeFalse
            $reading.Malformed | Should -BeTrue
            $reading.Mb | Should -Be ([decimal]0)
        }
    }

    It 'accepts numeric strings and does not require archive collection metadata' {
        $reading = Get-ArchiveSizeReading -Ctx ([PSCustomObject]@{ ArchiveSizeMB = '51199.5' })
        $reading.Measured | Should -BeTrue
        $reading.Mb | Should -Be ([decimal]51199.5)
    }

    It 'requires a non-null context at parameter binding' {
        { Get-ArchiveSizeReading -Ctx $null } | Should -Throw
        (Get-Command Get-ArchiveSizeReading -Module Helpers).Parameters['Ctx'].Attributes |
            Where-Object { $_ -is [System.Management.Automation.ParameterAttribute] -and $_.Mandatory } |
            Should -Not -BeNullOrEmpty
    }
}
