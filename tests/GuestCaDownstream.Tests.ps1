# H3. A reader must not convert an unpriced guest review into an unrelated booking.
BeforeAll {
    $driver="$PSScriptRoot/B1Parity"
    . "$driver/GuestCaCases.ps1"
    . "$driver/GuestCaProof.ps1"
    $root=Split-Path $PSScriptRoot
}

Describe 'Guest replacements through the full ordered pipeline' {
    BeforeAll {
        $base=New-GuestCaReference $root $TestDrive
        $arms=@{}
        foreach ($label in 'Base','Current') {
            $work=(New-Item "$TestDrive/$label" -ItemType Directory).FullName
            $tree=if ($label -eq 'Base') { $base } else { $root }
            $log=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$driver/GuestCaMatrix.ps1" $tree $work 2>&1
            if ($LASTEXITCODE) { throw "$label failed. $(@($log | Select-Object -Last 10) -join [Environment]::NewLine)" }
            $arms[$label]=Get-Content "$work/Seats.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String
            if ($arms[$label].Count -ne 120) { throw "Incomplete $label" }
        }
        # Declared difference: card 080's package title on the frozen tree (the NoMail seats). Everything else of a package stays compared.
        $retitled=0
        foreach ($record in $arms.Base.Values) { $retitled+=Set-GuestCaPackageTitles $record }
        if (!$retitled) { throw 'No frozen package carried the old title' }
        # Declared difference: the renamed SharePoint row of the executive summary, once in every frozen record.
        . "$driver/SummaryLabel.ps1"
        foreach ($record in $arms.Base.Values) { Set-FrozenSummaryLabel $record }
        # Declared difference: the right-sizing view counts all of card 080's booked move to F1 (443.28) as captured. Card 080 does
        # not write on FirstOut. The function checks the old figures first.
        . "$driver/GuestCaDelta.ps1"
        foreach ($schedule in 'DirectOut','DirectIn','List') {
            foreach ($mode in 'On','Off') { Set-GuestCaBookedNoMail $arms.Base["$schedule/NoMail/$mode"].Estimate }
        }
    }

    It 'keeps the original and new bookings for <_> with both text settings' -ForEach @(
        'Kiosk','Limit','Hold','QuietSmall','QuietLarge','Legacy','BreakEven','NoMail',
        'Shared','Edge','AddOn','P2','Governance','Apps','Member'
    ) {
        $shape=$_
        foreach ($schedule in 'DirectOut','DirectIn','FirstOut','List') {
            $id="$schedule/$shape"
            foreach ($arm in $arms.Values) {
                @(Compare-GuestCaRecord $arm["$id/Off"] $arm["$id/On"]) | Should -BeNullOrEmpty -Because $id
            }
            foreach ($mode in 'On','Off') {
                Assert-GuestCaFlow $arms.Base $arms.Current "$id/$mode"
            }
        }
    }

    It 'rejects <Bad> even when the guest is at zero' -ForEach @(
        @{Bad='lost Kiosk guard';Change={param($v) $v.Cards=@($v.Cards[0])};Match='tags'}
        @{Bad='guest offset';Change={param($v) $v.Cards[0].Savings=76.92};Match='guest'}
        @{Bad='Kiosk claims P1';Change={param($v) ($v.Cards | Where-Object Tag -eq EXO_KIOSK).Claim+=@('AAD_PREMIUM')};Match='support'}
        @{Bad='guest claims P1';Change={param($v) ($v.Cards | Where-Object Tag -eq GUEST_REVIEW).Claim+=@('AAD_PREMIUM')};Match='guest'}
        @{Bad='unapproved package';Change={param($v) $v.Packages+=$v.Packages[0]};Match='package'}
        @{Bad='reassigned package';Change={param($v) $v.Packages[0].Members[0].Position='other'};Match='package'}
        @{Bad='unapproved rate';Change={param($v) $v.Row='21.25'};Match='amount'}
        @{Bad='suppressed Review';Change={param($v) $v.Cards[0].Confidence='High'};Match='guest'}
        @{Bad='altered cost';Change={param($v) $v.Cost=76.92};Match='cost'}
        @{Bad='altered commitment';Change={param($v) $v.Estimate.Committed=99};Match='estimate'}
    ) {
        $key='List/Kiosk/On'
        $copy=@{} + $arms.Current
        $copy[$key]=ConvertTo-Json -InputObject $copy[$key] -Depth 60 | ConvertFrom-Json -AsHashtable -DateKind String
        Assert-GuestCaFlow $arms.Base $copy $key
        & $Change $copy[$key]
        { Assert-GuestCaFlow $arms.Base $copy $key } | Should -Throw "*$Match*"
    }
}
