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

# Two columns close the export since the view follows the plan a booked card names. The reference has neither.
# Only the cards of the callers below name a plan, and no account of any schedule uses shared computer activation.
function Add-GuestCaColumns($Exports,$Actual,$Plans) {
    if ($Exports.Count -ne $Actual.Count) { throw 'Export count' }
    for ($i=0;$i -lt $Exports.Count;$i++) {
        $plan=if ($Plans.ContainsKey($i)) { $Plans[$i] } else { '' }
        if ($Actual[$i]['Booked Move Plans'] -cne $plan) { throw "Unexpected booked plan at $($i+1)" }
        if ($Actual[$i]['Shared Computer Activation Evidence'] -cne 'Not used') { throw "Unexpected shared activation at $($i+1)" }
        $Exports[$i]['Booked Move Plans']=$plan
        $Exports[$i]['Shared Computer Activation Evidence']='Not used'
    }
}

# The view shows the plan the card names, at what the card booked. Positions 6 (no activity) and 10 (archive rescue)
# go to Office 365 E1 with the Entra ID P1 cost, 294.72. Before, both showed Microsoft 365 F3 at 366.96.
function Set-GuestCaBookedPlans($Record) {
    foreach ($i in 5,9) {
        $alt=$Record.Alternatives[$i]
        if ($alt.TargetBaseSku -cne 'SPE_F1' -or (ConvertTo-GuestCaCents $alt.DeltaBaseAnnualEUR) -ne 36696 -or $alt.Slices.Count -ne 1) {
            throw "Unexpected plan at position $($i+1)"
        }
        $alt.TargetBaseSku='STANDARDPACK'
        $alt.TargetTier='E1'
        $alt.TargetStack=@('STANDARDPACK')
        $alt.TargetBaseListMonthlyEUR=8.7d
        $alt.ComplianceAddOnMonthlyEUR=6.41d
        $alt.ComplianceAddOnParts=@('Conditional Access (Entra ID P1)')
        $alt.TargetBaseMonthlyEUR=15.11d
        $alt.DeltaBaseMonthlyEUR=24.56d
        $alt.DeltaBaseAnnualEUR=294.72d
        $alt.BlockCodes=@('INTUNE_ENTITLEMENT')
        $alt.Realization='Committed'
        $alt.Confidence='Review'
        $alt.Divergence=$false
        $alt.DivergenceNote=''
        $slice=$alt.Slices[0]
        $slice.ToSku='STANDARDPACK'
        $slice.MonthlyEUR=24.56d
        $slice.Realized=$true
        $slice.Bucket='Committed'
        if ($i -eq 5) { $slice.RealizingTags=@($slice.RealizingTags)+'NO_ACTIVITY' }
        $alt.Evidence='Current base Microsoft 365 E3 (E3, WithTeams) at EUR 39.67/mo -- usage alone indicates F3 (WithTeams), and the assessment booked a move to Office 365 E1 for this account, so this view follows it. Target Office 365 E1 at EUR 15.11/mo -- base delta EUR 24.56/mo (EUR 294.72/yr). Conditional Access scope could not be fully confirmed. The estimate retains the Entra ID P1 cost. Note: the identified target does not carry the Intune device management the current base provides -- enrollment coverage is not priced into this view.'
    }
    # Position 6 was additional (366.96) and is captured now, 294.72. Position 10 was captured at 366.96, 72.24 too much.
    $Record.Committed=((ConvertTo-GuestCaCents $Record.Committed)+29472-7224)/100d
    $Record.Additional=((ConvertTo-GuestCaCents $Record.Additional)-36696)/100d
}

# The guest without a mailbox: card 080 books Microsoft 365 F1 at 443.28. The view showed that plan already, but took the
# card for a move to F3, counted 366.96 as captured and reported two different plans.
function Set-GuestCaBookedNoMail($Variant) {
    $alt=$Variant.Alternatives[0]
    if ($alt.TargetBaseSku -cne 'M365_F1' -or $alt.Slices.Count -ne 2 -or (ConvertTo-GuestCaCents $Variant.Committed) -ne 36696 -or
        (ConvertTo-GuestCaCents $Variant.Additional) -ne 7632) { throw 'Unexpected NoMail plan' }
    $alt.Slices=@($alt.Slices[0])
    $alt.Slices[0].MonthlyEUR=36.94d
    $alt.Divergence=$false
    $alt.DivergenceNote=''
    $alt.Confidence='Medium'
    $Variant.Committed=443.28d
    $Variant.Additional=0d
}

function Get-GuestCaExpected($Baseline,$Actual,$Case,$ZeroControl) {
    $name=$Case.Name
    Add-GuestCaColumns $Baseline.Export $Actual.Export $(if ($name -in 'DirectIn','DirectOut') { @{5='NO_ACTIVITY=STANDARDPACK';9='FRONTLINE_RESCUE=STANDARDPACK'} } else { @{} })
    # The role schedules have no variants.
    foreach ($variant in @(if ($Baseline.GuestVariants) { $Baseline.GuestVariants.psbase.Keys })) {
        Add-GuestCaColumns $Baseline.GuestVariants[$variant].Export $Actual.GuestVariants[$variant].Export $(
            if ($variant -eq 'NoMail') { @{0='FRONTLINE=M365_F1'} } else { @{} })
        if ($variant -eq 'NoMail') { Set-GuestCaBookedNoMail $Baseline.GuestVariants[$variant] }
    }
    if ($name -eq 'DirectOut') {
        # All six controls now include the sponsor and license value wording.
        $e=ConvertTo-Json -InputObject $Baseline -Depth 80 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
        # The archive rescue of position 10 and the NoMail variant are filed under card 080's two retitled packages.
        if ((Set-GuestCaPackageTitles $e) -ne 2) { throw 'Unexpected retitled packages DirectOut' }
        foreach ($variant in 'Shared','NoMail','BreakEven','Small','Covered','AddOn') {
            Set-GuestCaWording $e.GuestVariants[$variant] $Actual.GuestVariants[$variant] $name $variant
        }
        Set-GuestCaBookedPlans $e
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
    if ($name -eq 'DirectIn') { Set-GuestCaBookedPlans $e }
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
