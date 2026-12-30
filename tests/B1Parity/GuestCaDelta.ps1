# H3 starts from an already validated H0 booking. Only text fields use
# fingerprints. Monetary changes below are written out in cents or euros.
function Set-GuestCaWording($Expected,$Actual,$Name,$Variant) {
    $pin=@(Import-Csv "$PSScriptRoot/GuestCaWording.csv" | Where-Object { $_.Case -ceq $Name -and $_.Variant -ceq $Variant })
    if ($pin.Count -ne 1) { throw "Missing guest wording reference $Name/$Variant" }
    $source=@($Actual.Cards | Where-Object Tag -eq GUEST_REVIEW)
    $target=@($Expected.Cards | Where-Object Tag -eq GUEST_REVIEW)
    if ($source.Count -ne 1 -or $target.Count -ne 1) { throw "Guest count $Name/$Variant" }
    foreach ($key in 'Text','Assessment','Assessment Summary','Assessment Details') {
        $value=if ($key -eq 'Text') { $source[0].Text } else { $Actual.Export[0][$key] }
        if (!$value) { throw "Missing $Name/$Variant $key" }
        $bytes=[Text.Encoding]::UTF8.GetBytes($value.Replace("`r`n","`n"))
        if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $pin[0].$key) {
            throw "Unexpected wording $Name/$Variant $key"
        }
        # These three controls have no raw wording delta since H0. Keep
        # the frozen values for direct comparison as well as the hashes.
        if ("$Name/$Variant" -in 'DirectOut/AddOn','DirectOut/Covered','List/Covered' -and $key -in 'Text','Assessment') { continue }
        if ($key -eq 'Text') { $target[0].Text=$value } else { $Expected.Export[0][$key]=$value }
    }
}

function Get-GuestCaExpected($Baseline,$Actual,$Case,$ZeroControl) {
    $name=$Case.Name
    if ($name -eq 'DirectOut') {
        # All six controls now include the sponsor and license value wording.
        $e=ConvertTo-Json -InputObject $Baseline -Depth 80 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
        # The archive rescue of position 10 and the NoMail variant are filed under card 080's two retitled packages.
        if ((Set-GuestCaPackageTitles $e) -ne 2) { throw 'Unexpected retitled packages DirectOut' }
        foreach ($variant in 'Shared','NoMail','BreakEven','Small','Covered','AddOn') {
            Set-GuestCaWording $e.GuestVariants[$variant] $Actual.GuestVariants[$variant] $name $variant
        }
        # Position 10 is the archive rescue. Its card books 294.72, less than the base move to F3 (366.96):
        # the view counts what the card booked as captured and shows the rest, 72.24, as additional.
        $alt=$e.Alternatives[9]
        if ($e.Export[9].'Savings Breakdown' -cne 'FRONTLINE_RESCUE=294.72' -or $alt.Slices.Count -ne 1 -or
            $alt.Slices[0].Bucket -cne 'Committed' -or (ConvertTo-GuestCaCents $alt.Slices[0].MonthlyEUR) -ne 3058 -or
            (ConvertTo-GuestCaCents $alt.DeltaBaseAnnualEUR) -ne 36696) { throw 'Unexpected archive rescue DirectOut' }
        $rest=ConvertTo-Json -InputObject $alt.Slices[0] -Depth 20 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
        $alt.Slices[0].MonthlyEUR=24.56d
        $rest.MonthlyEUR=6.02d
        $rest.Realized=$false
        $rest.Bucket='Additional'
        $alt.Slices=@($alt.Slices[0],$rest)
        $alt.Evidence+=' The package the plan files this account under booked less than this base move and may name another plan -- only what it booked counts as captured; review which plan applies.'
        $e.Committed=((ConvertTo-GuestCaCents $e.Committed)-7224)/100d
        $e.Additional=((ConvertTo-GuestCaCents $e.Additional)+7224)/100d
        return $e
    }
    if ($Case.Current -eq $Case.Future) { return $Baseline }
    if ($name -notin 'FirstOut','SecondOut','FirstIn','ShortIn','DirectIn','List' -or
        $Case.Current -ne '43404' -or $Case.Future -ne '35712') { throw "Unknown guest change $name" }
    $e=ConvertTo-Json -InputObject $Baseline -Depth 80 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
    $retitled=Set-GuestCaPackageTitles $e
    $row=$e.Rows[3]
    $card=$row.Cards[0]
    $export=$e.Export[3]
    $package=$e.Packages[0]
    if ($card.Tag -cne 'GUEST_REVIEW' -or $export.Assessment -cne $card.Text -or
        $package.Tags.Count -ne 1 -or $package.Tags[0] -cne 'GUEST_REVIEW' -or
        $package.Members.Count -ne 1 -or (ConvertTo-GuestCaCents $package.Amount) -ne 43404) {
        throw "Unexpected guest ownership $name"
    }
    $card.Savings=$row.Savings=$package.Amount=$package.Members[0].Savings=357.12
    $export.'Estimated Annual Savings (EUR)'='357.12'
    $export.'Savings Breakdown'=$row.Breakdown='GUEST_REVIEW=357.12'
    $reason=switch ($name) {
        {$_ -in 'FirstOut','SecondOut'} { 'The audit could not confirm whether this account is excluded through its role.' }
        {$_ -in 'FirstIn','ShortIn'} { 'The audit could not confirm whether a role brings this account into Conditional Access scope.' }
        DirectIn { 'The audit could not confirm whether a group includes this account in Conditional Access.' }
        List { 'The audit could not read the Conditional Access policy list.' }
    }
    $export.Assessment=$card.Text="This guest account costs €476.04/yr. Note: this guest has a mailbox (46000 MB); shows recent M365 workload activity. B2B guests can access shared Teams and SharePoint resources via their home tenant license. Consider whether the guest can use a lower-cost license. The estimate includes Exchange Online Plan 1 (€3.50/mo). Power Apps and Power Automate use is not visible in usage reports and may require the current license. $reason The estimate includes €6.41/mo for a possible Entra ID P1 replacement. Potential annual savings: €357.12/yr."

    $headline,$pct,$subtotal,$tierPct=switch ($name) {
        DirectIn { 2602.20,'68.7%',2154.12,'56.9%' }
        List { 1215.48,'25.9%',1139.04,'24.3%' }
        default { 508.08,'10.8%',508.08,'10.8%' }
    }
    # The guest category also occurs in Tier 1. Only the Tier 2 row changes.
    $affected=@($e.Summary | Where-Object {
        $_.Category -eq 'Estimated Optimization Potential' -or
            ($_.Tier -eq 'Tier 2' -and $_.Category -in 'Guest Users with Paid Licenses','TIER 2 SUBTOTAL')
    })
    if ($affected.Count -ne 3) { throw "Missing summary rows $name" }
    foreach ($line in $affected) {
        $old=ConvertTo-GuestCaCents $line.'Annual Amount (EUR)'
        switch ($line.Category) {
            'Estimated Optimization Potential' { $line.'Annual Amount (EUR)'=$headline; $line.'Pct of Spend'=$pct }
            'TIER 2 SUBTOTAL' { $line.'Annual Amount (EUR)'=$subtotal; $line.'Pct of Spend'=$tierPct }
            'Guest Users with Paid Licenses' { $line.'Annual Amount (EUR)'=357.12 }
        }
        if ($old - (ConvertTo-GuestCaCents $line.'Annual Amount (EUR)') -ne 7692) { throw "Wrong summary delta $name" }
    }
    # DirectIn: the archive rescue of position 10 and the NoMail variant. List: the NoMail variant alone. The role schedules: none.
    $wanted=switch ($name) { DirectIn { 2 } List { 1 } default { 0 } }
    if ($retitled -ne $wanted) { throw "Unexpected retitled packages $name ($retitled)" }
    if ($name -notin 'DirectIn','List') { return $e }
    foreach ($variant in Get-GuestCaVariantLedger) {
        $key=$variant.Name
        $amount=if ($name -eq 'List') { [int]$variant.FutureList } else { [int]$variant.FutureIn }
        if ($amount -eq [int]$variant.Open) {
            Set-GuestCaWording $e.GuestVariants[$key] $Actual.GuestVariants[$key] $name $key
            continue
        }
        $v=$e.GuestVariants[$key]
        $c=$v.Cards | Where-Object Tag -eq GUEST_REVIEW
        $csv=$v.Export[0]
        if ($v.Packages.Count -ne 1 -or $v.Packages[0].Members.Count -ne 1) { throw "Unexpected package $key" }
        $v.Packages[0].Amount=$v.Packages[0].Members[0].Savings=$amount/100.0
        $csv.'Estimated Annual Savings (EUR)'=if ($amount) {
            ($amount/100.0).ToString('F2',[cultureinfo]::InvariantCulture)
        } else { '0' }
        $c.Savings=0.0
        $c.Allowance=$null
        switch ($key) {
            Shared { $csv.'Savings Breakdown'='NON_HUMAN_PREMIUM=316.32' }
            AddOn {
                $c.Savings=613.56
                $c.Allowance=$true
                $csv.'Savings Breakdown'='DUPLICATE=52.20;GUEST_REVIEW=613.56'
            }
            NoMail {
                $c.Tier=2
                $c.Claim=@()
                $csv.'Savings Breakdown'='FRONTLINE=443.28'
            }
            BreakEven {
                $c.Tier=2
                $c.Claim=@()
                $csv.'Assessment Tier'='2'
                $csv.'Savings Breakdown'=''
            }
            Small {
                # Observed in the first H2 list replay. With no paid guest
                # removal, 170 warns about the retained kiosk mailbox.
                $warning=@($ZeroControl.GuestVariants.Small.Cards | Where-Object Tag -eq MAILBOX_STORAGE)
                if ($warning.Count -ne 1 -or $warning[0].Confidence -ne 'High' -or
                    $warning[0].Savings -ne 0 -or $warning[0].Cost -ne 0 -or $warning[0].Claim.Count) {
                    throw 'Missing zero-value guest storage control'
                }
                $v.Cards+=$warning[0]
                $csv.'All Tags'='GUEST_REVIEW; MAILBOX_STORAGE'
                $csv.'Savings Breakdown'=''
            }
            default { throw "Undeclared variant $key" }
        }
        Set-GuestCaWording $v $Actual.GuestVariants[$key] $name $key
    }
    $e
}
