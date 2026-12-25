# Amounts in cents. DirectOut already has the replacement on the frozen tree.
# The Member twin never receives a guest recommendation. Its admin status can
# be unknown on FirstOut, which also prevents 080 on the NoMail guest.
function Assert-GuestCaFlow($Base,$Current,$Key) {
    $schedule,$shape,$mode=$Key.Split('/')
    $old=$Base[$Key]
    $new=$Current[$Key]
    $twin=$Base["DirectOut/$shape/$mode"]
    $role=$schedule -eq 'FirstOut'
    $list=$schedule -eq 'List'
    $kiosk=$list -and $shape -eq 'Kiosk'
    $price=@{
        Kiosk=@(7692,2124); Limit=@(7692,0); Hold=@(4572,0); QuietSmall=@(8832,1140)
        QuietLarge=@(6708,0); Legacy=@(6708,1164); BreakEven=@(7692,0)
        NoMail=@(47604,44328); Shared=@(39324,31632); Edge=@(7692,0)
        AddOn=@(74268,66576); P2=@(10968,3276); Governance=@(18288,10596)
        Apps=@(27096,19404); Member=@(2124,2124)
    }
    $open,$priced=$price[$shape]
    $before=if ($schedule -eq 'DirectOut') { $priced } elseif ($role -and $shape -eq 'Member') { 0 } else { $open }
    $keep=$schedule -eq 'DirectIn' -and $shape -in 'Kiosk','Limit','Hold','QuietLarge','Legacy','BreakEven','NoMail','Edge'
    $after=if ($keep) { $open }
           elseif ($role -and $shape -in 'Kiosk','Member') { 0 }
           elseif ($role -and $shape -eq 'NoMail') { 39912 }
           else { $priced }
    if ((ConvertTo-GuestCaCents $old.Row) -ne $before -or (ConvertTo-GuestCaCents $new.Row) -ne $after -or
        $after -gt $before -or $after -gt (ConvertTo-GuestCaCents $new.Annual)) {
        throw "$Key amount $($old.Row) -> $($new.Row) expected $before -> $after cents"
    }
    if ($old.Annual -ne $new.Annual -or $old.Cost -ne $new.Cost -or $new.Cost -ne 0 -or $new.Lane.Count) { throw "$Key cost" }
    if (@(Compare-GuestCaRecord $old.Estimate $new.Estimate).Count) { throw "$Key estimate" }
    foreach ($number in '200','205','232','265','278') {
        if (($old.Controls[$number] -join ';') -cne ($new.Controls[$number] -join ';')) { throw "$Key isolated $number" }
    }
    if ($shape -eq 'Member' -or $schedule -eq 'DirectOut' -or $keep) {
        $diff=@(Compare-GuestCaRecord $old $new)
        # 080 protects the ordered route only. Taken alone, 125 can pay for P1.
        if ($keep -and $shape -eq 'NoMail') {
            if ($old.Isolated -cne 'GUEST_REVIEW=476.04' -or $new.Isolated -cne 'GUEST_REVIEW=399.12') { throw "$Key isolated" }
            $diff=@($diff|Where-Object {$_ -notin 'Isolated','Controls'})
        }
        if ($diff) { throw "$Key control $diff" }
        return
    }

    $reference=if ($role -and $shape -in 'Kiosk','NoMail') { $old } else { $twin }
    if (($new.Cards.Tag -join ';') -cne ($reference.Cards.Tag -join ';')) { throw "$Key tags" }
    $guests=@($new.Cards | Where-Object Tag -eq GUEST_REVIEW)
    $guestCents=switch ($shape) {
        {$_ -in 'Kiosk','Limit','Hold','QuietLarge','Legacy','BreakEven','Shared','Edge'} { 0 }
        NoMail { if ($role) { 39912 } else { 0 } }
        AddOn { 61356 }
        default { $after }
    }
    if ($guests.Count -ne 1 -or $guests[0].Confidence -ne 'Review' -or $guests[0].Tier -ne 2 -or
        $guests[0].Claim.Count -or (ConvertTo-GuestCaCents $guests[0].Savings) -ne $guestCents) { throw "$Key guest" }
    $support=@($new.Cards|Where-Object Tag -ne GUEST_REVIEW)
    $expected=@($reference.Cards|Where-Object Tag -ne GUEST_REVIEW)
    if (@(Compare-GuestCaRecord @{Cards=$support} @{Cards=$expected}).Count) { throw "$Key support" }
    if ($kiosk -and (($support.Claim -join ',') -cne 'EXCHANGESTANDARD' -or
        $new.Support.Count -ne 1 -or $new.Support[0] -cne $twin.Support[0] -or
        $new.Breakdown -cne 'EXO_KIOSK=21.24' -or $new.Primary -ne 'Guest Account Review' -or
        $new.Packages[0].Phase -ne 2)) { throw "$Key Kiosk terms" }
    $previous=@($old.Cards | Where-Object Savings -gt 0 | ForEach-Object Tag)
    foreach ($paid in $support | Where-Object Savings -gt 0) {
        if ($paid.Tag -notin $previous -and !($kiosk -and $paid.Tag -eq 'EXO_KIOSK')) { throw "$Key additional action" }
    }
    $sum=0
    foreach($card in $new.Cards){$sum+=ConvertTo-GuestCaCents $card.Savings}
    if($sum -ne $after){ throw "$Key split" }
    if ($new.Packages.Count -ne 1 -or $new.Packages[0].Members.Count -ne 1 -or
        (ConvertTo-GuestCaCents $new.Packages[0].Amount) -ne $after -or
        (ConvertTo-GuestCaCents $new.Packages[0].Members[0].Savings) -ne $after -or
        $new.Packages[0].Members[0].Position -cne "synthetic$shape") { throw "$Key package" }
    if ($reference -eq $twin) {
        foreach ($field in 'Breakdown','Tier','Primary','Packages') {
            if (@(Compare-GuestCaRecord @{Value=$new[$field]} @{Value=$twin[$field]}).Count) { throw "$Key package or row $field" }
        }
    }
    $headline=@($new.Summary|Where-Object Category -eq 'Estimated Optimization Potential')
    if ($headline.Count -ne 1 -or (ConvertTo-GuestCaCents $headline[0].'Annual Amount (EUR)') -ne $after) { throw "$Key summary" }
}
