# H0. Amounts in cents. Future is the H forecast and never the acceptance
# criterion for either unchanged arm. The fixture inputs are separate below.
function Get-GuestCaLedger {
    $cases = Import-Csv "$PSScriptRoot/GuestCaLedger.csv"
    # List is new. All non-guest figures must agree across the independent
    # runs. No archived absolute total exists for this exact input.
    $ledger = [ordered]@{}
    foreach ($case in $cases) { $ledger.Add($case.Name,$case) }
    $ledger
}

function Set-GuestCaDirectory($Directory,$Name) {
    if ($Name -in 'DirectIn','DirectOut') { return } # Unmodified B1 RoutesFail pair.
    . "$PSScriptRoot/Shortfall.ps1"
    $schedule = if ($Name -eq 'RiskOut') { 'RoleRiskOut' }
                elseif ($Name.EndsWith('In')) { 'RoleGeneralIn' }
                else { 'RoleGeneralOut' }
    Set-B1ShortfallDirectory $Directory $schedule
    $group = $Directory.Groups.roleMembers
    $Directory.AdminRolesComplete = $false
    switch ($Name) {
        { $_ -in 'FirstIn','FirstOut','RiskOut' } { $group.Mode='Fail' }
        SecondOut { $group.Mode='Partial'; $group.Members=@(1,2) }
        { $_ -in 'ShortIn','ShortOut' } { $group.Mode='Shortfall' }
        HiddenOut { $group.Visibility='HiddenMembership'; $Directory.Consent=$false }
        { $_ -in 'HolderOut','HolderIn' } {
            $group.Members=@(1..10)
            $Directory.AdminRolesComplete=$true
        }
        { $_ -in 'CompleteOut','CompleteIn','List' } {
            $Directory.AdminRolesComplete=$true
            $Directory.FailPolicyList=($Name -eq 'List')
        }
        default { throw "Unknown guest schedule $Name" }
    }
}

function Get-GuestCaReadProof($Directory,$Entra) {
    $group=if ($Directory.Shape -like 'Routes*') { $Directory.Groups.unread } else { $Directory.Groups.roleMembers }
    $read=$Entra.GroupReadEvidence[$group.Key]
    if (!$read) { throw 'Missing real collection evidence' }
    [ordered]@{
        Group=$group.Name; Observed=$read.Members.Count; FirstCount=$read.FirstCount
        Cause=$read.Cause; Complete=$read.Complete; AccessGap=$read.AccessGap
        Grant=$read.Grant; Visibility=$read.Visibility; Recovery=$read.Recovery
    }
}

# JSON object key order may vary between worker processes. Preserve value
# types, every key (including nulls), array order, spelling and multiplicity.
function ConvertTo-GuestCaCanonical($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $sorted=[ordered]@{}
        [string[]]$names=@($Value.psbase.Keys)
        [array]::Sort($names,[StringComparer]::Ordinal)
        foreach ($name in $names) { $sorted.Add($name,(ConvertTo-GuestCaCanonical $Value[$name])) }
        return $sorted
    }
    if ($Value -is [array]) {
        $items=[object[]]::new($Value.Length)
        for ($i=0; $i -lt $items.Length; $i++) { $items[$i]=ConvertTo-GuestCaCanonical $Value[$i] }
        return ,$items
    }
    return $Value
}

function Compare-GuestCaRecord($Left,$Right) {
    foreach ($key in (@($Left.psbase.Keys)+@($Right.psbase.Keys) | Sort-Object -Unique -CaseSensitive)) {
        if ($key -cnotin $Left.psbase.Keys -or $key -cnotin $Right.psbase.Keys) { $key; continue }
        $a=ConvertTo-Json -InputObject (ConvertTo-GuestCaCanonical $Left[$key]) -Depth 80 -Compress -WarningAction Stop
        $b=ConvertTo-Json -InputObject (ConvertTo-GuestCaCanonical $Right[$key]) -Depth 80 -Compress -WarningAction Stop
        if ($a -cne $b) { $key }
    }
}

# Additional accounts reuse the real guest's stamps. They are separate from
# the ten-seat totals. Both arms build the same seats from scratch.
function Invoke-GuestCaVariants($Map,$Rules,$Actions,$Work) {
    $variants = [ordered]@{}
    $specs = [ordered]@{
        Shared = @{Skus=@('SPE_E3'); Shared=$true; MailboxMb=53000}
        NoMail = @{Skus=@('SPE_E3'); MailboxMb=0}
        BreakEven = @{Skus=@('AAD_PREMIUM'); MailboxMb=0}
        Small = @{Skus=@('SPE_F1'); MailboxMb=46000}
        Covered = @{Skus=@('SPE_E3'); MailboxMb=46000}
        AddOn = @{Skus=@('SPE_E5','MDATP_XPLAT'); MailboxMb=46000}
    }
    foreach ($name in $specs.Keys) {
        $spec = $specs[$name]
        $seat = New-B1Seat -Upn "variant$name@fixture.invalid" @spec
        Set-B1Stamp $seat $Map.Stamps[3]
        $ctx = $seat.Ctx
        if (!$ctx.IsGuest) { throw 'Variant did not inherit the guest stamp' }
        $ctx.UserType='Guest'
        $ctx.IsGuestWithLicense=$ctx.IsLicensed
        $ctx.CaScopeEvidence=$Map.Views[3]
        $seat.Tenant.IncludeAssessmentText=$true
        $seat.Tenant.B2bGuestsCovered=($name -eq 'Covered')
        if (!$spec.MailboxMb) {
            $ctx.MailboxType='None'
            $ctx.EmailSend=$ctx.EmailRead=$ctx.EmailReceive=$ctx.EmailTotal=0
            $ctx.Email=[pscustomobject]@{'Send Count'=0;'Receive Count'=0;'Read Count'=0;'Meeting Created Count'=0;'Meeting Interacted Count'=0}
        }
        $result=Invoke-B1CardSeat $seat $Rules
        $status=Add-LoaAssessmentPresentation $ctx $result.Cards $result.Row D90 @{}
        if ($status -ne 'Reviewed') { throw "Guest presentation failed for $name" }
        $file=Export-LicenseOptimizationCsv -Rows @($result.Row) -OutputFolder $Work -Timestamp $name
        $csv=@(Import-Csv -LiteralPath $file)
        $plan=Build-RemediationPlan -UserRows $csv -ActionData $Actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog -IncludePresentation
        $variants[$name]=[ordered]@{
            Cards=@(foreach ($card in $result.Cards) {
                [ordered]@{Tag=$card.Tag; Tier=$card.Tier; Confidence=$card.Confidence; Savings=$card.Savings
                    Cost=$card.ComplianceCost; Claim=@($card.Metadata.FlaggedSkus | Where-Object { $_ })
                    Allowance=$card.Metadata.CaReplacement; Text=$card.Text}
            })
            Export=$csv
            Packages=@(foreach ($phase in $plan.Phases) { Get-B1Package $phase.Packages $phase.Number SavingsEUR })
            ComplianceLane=@(Get-B1Package $plan.ComplianceLane 'Compliance' ComplianceCostEUR)
            Alternatives=$plan.TargetLicense.Users
            Committed=$plan.TargetLicense.CommittedAnnualEUR
            Additional=$plan.TargetLicense.AdditionalAnnualEUR
        }
    }
    $variants
}

# The frozen tree carries the titles card 080's two packages had before the
# package wording change (register item 10). Only the title is declared, and
# only on a package filed under that tag alone with the frozen title: tags,
# members and amounts stay under comparison. A list with a new title is put
# back in the order Get-B1Package gives it (per phase: amount, then title).
# Returns the number of titles set.
function Set-GuestCaPackageTitles($Record) {
    $titles=@{
        FRONTLINE=@('Downgrade web/mobile-only to F-series','Right-size web/mobile-only users')
        FRONTLINE_RESCUE=@('Downgrade archive-holders to E1/Basic','Right-size web/mobile-only archive holders')
    }
    $owners=@($Record)
    if ($Record.GuestVariants) { $owners+=@($Record.GuestVariants.Values) }
    $set=0
    foreach ($owner in $owners) {
        $changed=0
        foreach ($package in @($owner.Packages)) {
            $tag=@($package.Tags | Where-Object { $titles.ContainsKey("$_") })
            if (!$tag.Count) { continue }
            if ($tag.Count -ne 1 -or @($package.Tags).Count -ne 1 -or $package.Action -cne $titles[$tag[0]][0]) {
                throw "Unexpected frozen package title for $($package.Tags -join ',')"
            }
            $package.Action=$titles[$tag[0]][1]
            $changed++
        }
        if ($changed) {
            $owner.Packages=@(foreach ($phase in @($owner.Packages | ForEach-Object { $_.Phase } | Select-Object -Unique)) {
                $owner.Packages | Where-Object { $_.Phase -eq $phase } |
                    Sort-Object -Stable -Property @{Expression={$_.Amount};Descending=$true},@{Expression={$_.Action}}
            })
        }
        $set+=$changed
    }
    $set
}

function New-GuestCaReference($Root,$Work) {
    $pin='68bfe9b4d44dbe8ffdd3c51df8e29c573cd71412'
    $parts='modules','scenarios','data','remediation','postprocess','Invoke-M365LOA.ps1'
    $zip="$Work/master.zip"
    git -C $Root archive --format=zip -o $zip $pin -- @parts
    if ($LASTEXITCODE) { throw "Missing guest reference $pin" }
    [IO.Compression.ZipFile]::ExtractToDirectory($zip,"$Work/master")
    "$Work/master"
}

function Invoke-GuestCaArm($Tree,$Work,$Name) {
    $shape=switch ($Name) {
        DirectIn { 'RoutesFailIn' }
        DirectOut { 'RoutesFailOut' }
        default { 'Roles' }
    }
    [void](New-Item $Work -ItemType Directory)
    $log=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$PSScriptRoot/Map.ps1" $Tree $Work $shape '' "Guest-$Name" 2>&1
    if ($LASTEXITCODE -or !(Test-Path "$Work/Map.json")) {
        throw "$Name map failed. $(@($log | Select-Object -Last 10) -join [Environment]::NewLine)"
    }
    $digest=(Get-FileHash "$Work/Map.json").Hash
    $mapped=Get-Content "$Work/Map.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String
    if ($mapped.GuestCase -cne $Name) { throw "Wrong guest schedule $Name" }
    $book=Invoke-B1Worker $Tree $Work Book $shape $digest
    foreach ($key in $book.Keys) { $mapped.Add($key,$book[$key]) }
    $mapped
}

function ConvertTo-GuestCaCents($Value) {
    if ($null -eq $Value -or $Value -is [bool] -or [string]::IsNullOrWhiteSpace([string]$Value)) { throw 'Missing amount' }
    # Preserve the JSON decimal spelling (as in ConvertTo-B1Money). A cast
    # from Double on 7.7 exposes binary noise even for exact CSV cents.
    $culture=[cultureinfo]::InvariantCulture
    $literal=if ($Value -is [double]) { $Value.ToString('R',$culture) } else { [string]$Value }
    $cents=[decimal]::Parse($literal,[Globalization.NumberStyles]::Float,$culture) * 100
    if ($cents -ne [math]::Round($cents,0)) { throw 'Fractional cent' }
    [long]$cents
}

# Guest wording from the archived master runs only. Normalize CRLF for
# cross-platform checkouts, keeping all other characters significant.
function Assert-GuestCaText($Name,$Variant,$Text) {
    $pin=@(Import-Csv "$PSScriptRoot/GuestCaText.csv" | Where-Object { $_.Case -ceq $Name -and $_.Variant -ceq $Variant })
    if (!$Text -or $pin.Count -ne 1) { throw "Missing guest text or pin for $Name $Variant" }
    $bytes=[Text.Encoding]::UTF8.GetBytes($Text.Replace("`r`n","`n"))
    if ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) -cne $pin[0].Sha256) {
        throw "$Name $Variant guest text"
    }
}

function Assert-GuestCaBaseline($Record,$Case) {
    $name=$Case.Name
    foreach ($key in 'Stamps','Views','Rows','Export','Positions') {
        if ($Record[$key].Count -ne 10) { throw "$name incomplete $key" }
    }
    $pages=@($Record.Requests -like "page:$($Record.ReadProof.Group):*" -replace '^page:[^:]+:([12])\|.*$','$1') -join ''
    if ($pages -cne $Case.Pages -or $Record.ReadProof.Observed -ne [int]$Case.Observed) { throw "$name page sequence or member count" }
    $admins=@(foreach ($i in 0..9) { if ($Record.Stamps[$i].IsAdmin) { $i+1 } }) -join ''
    $expected=switch ($Case.Admin) { All {'12345678910'} None {''} default {$Case.Admin} }
    if ($admins -cne $expected) { throw "$name holder set $admins" }
    $stamp=$Record.Stamps[3]
    $general=$Record.Views[3].General
    if (!$stamp.IsGuest -or $general.State -cne $Case.General -or
        ($Case.Cause -and $Case.Cause -cnotin $general.Causes)) { throw "$name scope or guest" }
    if (($name -eq 'List') -ne ('EntraCA' -in $stamp.MissingDataSources) -or
        $stamp.CaDataLoaded -ne ($name -ne 'List')) { throw "$name list evidence" }
    if ($name -eq 'RiskOut' -and 'RoleExclusion' -notin $Record.Views[3].Risk.Causes) { throw 'Risk control missing' }
    $unknownAdmin=$name -match '^(First|Second|Short|Hidden|Risk)'
    if (($stamp.MissingDataSources -contains 'AdminRolesHighPriv') -ne $unknownAdmin -or
        $Record.RolesComplete -ne (!$unknownAdmin)) { throw "$name role completeness" }
    if ($name -like 'Short*' -and ($Record.ReadProof.Cause -ne 'CountShortfall' -or
        $Record.ReadProof.FirstCount -ne 2)) { throw "$name shortfall" }
    if ($name -eq 'HiddenOut' -and (!$Record.ReadProof.AccessGap -or $Record.ReadProof.Grant -ne 'Missing' -or
        $Record.ReadProof.Visibility -ne 'Hidden' -or $Record.ReadProof.Cause -ne 'MembershipAccess')) { throw 'Hidden read' }

    $guest=@($Record.Rows[3].Cards | Where-Object Tag -eq 'GUEST_REVIEW')
    if ($guest.Count -ne 1 -or $guest[0].Tier -ne 2 -or $guest[0].Confidence -ne 'Review' -or
        (ConvertTo-GuestCaCents $guest[0].Savings) -ne [int]$Case.Current -or
        (ConvertTo-GuestCaCents $Record.Rows[3].Savings) -ne [int]$Case.Current) { throw "$name guest booking" }
    Assert-GuestCaText $name Main $guest[0].Text
    $saving=0L
    $cost=0L
    foreach ($i in 0..9) {
        $row=$Record.Rows[$i]
        $csv=$Record.Export[$i]
        $amount=ConvertTo-GuestCaCents $row.Savings
        $charge=ConvertTo-GuestCaCents $row.Compliance
        if ($amount -ne (ConvertTo-GuestCaCents $csv.'Estimated Annual Savings (EUR)') -or
            $charge -ne (ConvertTo-GuestCaCents $csv.'Estimated Compliance Cost (EUR)') -or
            $row.Breakdown -cne $csv.'Savings Breakdown') { throw "$name CSV at position $($i+1)" }
        if ($unknownAdmin -and $i -ne 3) {
            $other=@(0,0,0,0,0,5868,0,5868,3360,0)
            if ($amount -ne $other[$i]) { throw "$name earlier claims at position $($i+1)" }
        }
        if ($Case.Cost -eq '30768') {
            $expectedCharge=if ($i -in 4,5,6,8) {7692} else {0}
            if ($charge -ne $expectedCharge) { throw "$name compliance attribution" }
        }
        $saving+=$amount
        $cost+=$charge
    }
    if ($Case.Total -and ($saving -ne [int]$Case.Total -or $cost -ne [int]$Case.Cost)) { throw "$name totals $saving/$cost" }
    if ($name -in 'FirstOut','SecondOut','FirstIn','ShortOut','HiddenOut') {
        $package=@($Record.Packages | Where-Object { 'GUEST_REVIEW' -in $_.Tags })
        if ($package.Count -ne 1 -or $package[0].Phase -ne 1 -or $package[0].Count -ne 1 -or
            (ConvertTo-GuestCaCents $package[0].Amount) -ne [int]$Case.Current) { throw "$name guest package" }
        $overview=@($Record.Summary | Where-Object Category -eq 'Estimated Optimization Potential')
        if ($overview.Count -ne 1 -or (ConvertTo-GuestCaCents $overview[0].'Annual Amount (EUR)') -ne $saving) { throw "$name headline" }
    }
}

# Control amounts in cents. DirectIn and List have the same prices on
# master. H will retain a direct boundary but allow a list failure to exhaust it.
function Get-GuestCaVariantLedger {
    Import-Csv "$PSScriptRoot/GuestCaVariants.csv"
}

function Assert-GuestCaVariants($Record) {
    $out=$Record.GuestCase -eq 'DirectOut'
    $cases=@(Get-GuestCaVariantLedger)
    if ($Record.GuestVariants.psbase.Count -ne $cases.Count) { throw 'Variant count' }
    foreach ($case in $cases) {
        $v=$Record.GuestVariants[$case.Name]
        $expected=if ($out) { [int]$case.Out } else { [int]$case.Open }
        if ($v.Export.Count -ne 1 -or (ConvertTo-GuestCaCents $v.Export[0].'Estimated Annual Savings (EUR)') -ne $expected) {
            throw "$($Record.GuestCase) $($case.Name) expected $expected cents, got $($v.Export[0].'Estimated Annual Savings (EUR)')"
        }
        $guest=@($v.Cards | Where-Object Tag -eq 'GUEST_REVIEW')
        if ($guest.Count -ne 1 -or $guest[0].Confidence -ne 'Review' -or !$v.Export[0].'Assessment Summary') { throw "Guest variant $($case.Name)" }
        Assert-GuestCaText $Record.GuestCase $case.Name $guest[0].Text
        $fullRemoval=(!$out -and $case.Name -in 'NoMail','BreakEven')
        $tier=if ($fullRemoval) { 1 } else { 2 }
        $claims=@(foreach ($card in $v.Cards) { foreach ($sku in $card.Claim) { "$($card.Tag)=$sku" } })
        $wanted=@(switch ($case.Name) {
            Shared { 'NON_HUMAN_PREMIUM=SPE_E3' }
            NoMail { 'FRONTLINE=SPE_E3'; if ($fullRemoval) { 'GUEST_REVIEW=SPE_E3' } }
            BreakEven { if ($fullRemoval) { 'GUEST_REVIEW=AAD_PREMIUM' } }
            AddOn { 'DUPLICATE=MDATP_XPLAT' }
        })
        if ($guest[0].Tier -ne $tier -or $claims.Count -ne $wanted.Count -or
            ($claims -join '|') -cne ($wanted -join '|')) { throw "$($case.Name) tier or claim" }
        if ($case.Name -eq 'AddOn') {
            $prior=@($v.Cards | Where-Object Tag -eq 'DUPLICATE')
            if ($prior.Count -ne 1 -or (ConvertTo-GuestCaCents $prior[0].Savings) -ne 5220 -or
                (ConvertTo-GuestCaCents $guest[0].Savings) -ne ($expected-5220)) { throw 'Add-on allocation' }
        }
        if ($case.Name -eq 'Shared') {
            $prior=@($v.Cards | Where-Object Tag -eq 'NON_HUMAN_PREMIUM')
            if ($prior.Count -ne 1 -or (ConvertTo-GuestCaCents $prior[0].Savings) -ne 31632 -or $prior[0].Allowance -ne $true -or
                'SPE_E3' -notin $prior[0].Claim -or (ConvertTo-GuestCaCents $guest[0].Savings) -ne ($expected-31632) -or
                $v.Packages.Count -ne 1 -or $v.Packages[0].Phase -ne 2 -or
                ($v.Packages[0].Tags -join ',') -ne 'NON_HUMAN_PREMIUM' -or
                (ConvertTo-GuestCaCents $v.Packages[0].Amount) -ne $expected) { throw 'Shared allocation' }
        }
        if ($case.Name -eq 'NoMail') {
            $prior=@($v.Cards | Where-Object Tag -eq 'FRONTLINE')
            if ($prior.Count -ne 1 -or (ConvertTo-GuestCaCents $prior[0].Savings) -ne 44328 -or
                (ConvertTo-GuestCaCents $guest[0].Savings) -ne $(if ($out) {0} else {47604})) { throw 'Frontline allocation' }
        }
    }
}
