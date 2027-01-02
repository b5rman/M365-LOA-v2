# The frozen worker has no mapped records. Verify their semantics independently
# before comparing every pre-existing field. Inclusion retains the CSV estimate
# correction at positions one and three, plus the 025 allowance at position four.
. "$PSScriptRoot/SummaryLabel.ps1"

function Compare-B1ScopeResults($Reference,$Observed,$Shape) {
    $expected=ConvertTo-Json -InputObject $Reference -Depth 60 -Compress | ConvertFrom-Json -AsHashtable -DateKind String
    Set-FrozenSummaryLabel $expected
    # Account four still has a positive remainder. Account eight keeps
    # its original 70.08 booking and all claims under the O3 boundary.
    if ($Shape -eq 'Inclusion') {
        $r=$expected.Rows[3]
        if ($r.Breakdown -cne 'NON_HUMAN_PREMIUM=393.24' -or $r.Cards[1].Tag -cne 'NON_HUMAN_PREMIUM' -or
            $expected.Rows[7].Breakdown -cne 'NON_HUMAN_PREMIUM=70.08') { throw 'Unexpected shared mailbox reference' }
        $r.Cards[1].Savings=316.32d
        $r.Savings=316.32d
        $r.Breakdown='NON_HUMAN_PREMIUM=316.32'
        $expected.Export[3]['Savings Breakdown']=$r.Breakdown
        $expected.Export[3]['Estimated Annual Savings (EUR)']='316.32'
        $package=@($expected.Packages | Where-Object { $_.Tags -contains 'NON_HUMAN_PREMIUM' })
        if ($package.Count -ne 1 -or (ConvertTo-B1Money $package[0].Amount) -ne 463.32d -or (ConvertTo-B1Money $package[0].Members[0].Savings) -ne 393.24d) {
            throw 'Unexpected shared mailbox package'
        }
        $package[0].Members[0].Savings=316.32d
        $package[0].Amount=386.4d
        foreach ($item in $expected.Summary) {
            switch -Wildcard ($item.Category) {
                'Estimated Optimization Potential' { $item['Annual Amount (EUR)']=(ConvertTo-B1Money $item['Annual Amount (EUR)'])-76.92d; $item['Pct of Spend']='60.3%' }
                'TIER 2 SUBTOTAL' { $item['Annual Amount (EUR)']=(ConvertTo-B1Money $item['Annual Amount (EUR)'])-76.92d; $item['Pct of Spend']='57.7%' }
                'Savings from other findings on review-only accounts*' { $item['Annual Amount (EUR)']=(ConvertTo-B1Money $item['Annual Amount (EUR)'])-76.92d }
            }
        }
    }
    $candidate=$Observed.Clone()
    if ($candidate.Views.Count -ne 10) { throw 'Missing mapped positions' }
    $candidate.Remove('Views')
    # The three export columns added after the frozen baseline. Their values are checked, then they are set aside.
    $added='Azure Virtual Desktop Evidence','Booked Move Plans','Shared Computer Activation Evidence'
    $candidate.Export=@(foreach ($exported in $Observed.Export) {
        if ($exported['Azure Virtual Desktop Evidence'] -cne 'Not set up') { throw 'Unexpected Azure Virtual Desktop evidence' }
        if (!$exported.Contains('Booked Move Plans') -or !$exported.Contains('Shared Computer Activation Evidence')) { throw 'Missing booked plan or shared activation column' }
        if ($exported['Shared Computer Activation Evidence'] -cnotin '','Used','Not used','Unreadable') { throw 'Unexpected shared computer activation evidence' }
        foreach ($entry in @("$($exported['Booked Move Plans'])" -split ';' | Where-Object { $_ })) {
            if ($entry -cnotmatch '^([A-Z0-9_]+)=[A-Za-z0-9_()/ ]+$' -or "$($exported['Savings Breakdown'])" -cnotmatch "(^|;)$($Matches[1])=") { throw "Unexpected booked plan $entry" }
        }
        $copy=[ordered]@{}
        foreach ($name in $exported.psbase.Keys) { if ($name -notin $added) { $copy[$name]=$exported[$name] } }
        $copy
    })
    $changes=[Collections.Generic.List[string]]::new()
    $states=@{
        Inclusion='UUNN'; Unverified='UUNN'; Unavailable='UUUU'
        Exclusion='UNNN UNNN UNNN UNNN UNNN UNNN UNUU UNNN UNNN UNNN'
        Roles='CCNN UUUN CCNN CCUN CCUN UUUN UUUN UUUN UUUN UUUN'
        RoleFailure='CCUN UUUN UUUN CCUN CCUN UUUN UUUN UUUN UUUN UUUN'
        Matrix='CCUU CCUU CCUU CCUU CCUU CUUU CUUU CUUU CUUU CUUU'
    }
    foreach ($i in 0..9) {
        $v=$Observed.Views[$i]
        $stamp=$expected.Stamps[$i]
        $row=$expected.Export[$i]
        if ($v.Source -cne 'Mapped') { throw 'Legacy candidate record' }
        $markers=@()
        $signature=''
        foreach ($dim in 'General','ScopedGeneral','Risk','ScopedRisk') {
            $entry=$v[$dim]
            if ($entry.State -cnotin 'Covered','NotCovered','Unknown') { throw "Missing $dim" }
            $signature+=$entry.State[0]
            if ($entry.State -eq 'Unknown' -and $Shape -ne 'Unavailable') { $markers+="EntraCA$dim" }
            if ($entry.State -eq 'Unknown' -and (!$entry.Causes.Count -or !$entry.Note)) { throw "Missing cause $dim" }
            $labels=@($entry.Labels -split '; ' | Where-Object { $_.Trim() })
            if ($labels.Count -ne $entry.Count -or ($entry.State -eq 'Covered') -ne [bool]$labels.Count) { throw "Wrong $dim coverage" }
        }
        if ($states.ContainsKey($Shape)) {
            $values=$states[$Shape].Split(' ')
            if ($signature -cne $values[$i % $values.Count]) { throw "Unexpected scope $Shape $i $signature" }
        } elseif ($signature.Contains('U') -or ($v.ScopedGeneral.State -eq 'Covered') -ne $stamp.MatchedScopedCaPolicy -or
                  ($v.ScopedRisk.State -eq 'Covered') -ne $stamp.MatchedScopedRiskPolicy) { throw 'Clean scoped coverage changed' }
        if (($markers -join '; ') -cne ($v.Markers -join '; ')) { throw 'Wrong scope tokens' }
        if ($markers.Count) {
            $stamp.MissingDataSources+=$markers
            $stamp.MissingDataSourcesStr=$stamp.MissingDataSources -join '; '
            $row['Missing Data Sources']=$stamp.MissingDataSourcesStr
        }
        if ($Shape -in 'Exclusion','Unverified') { $row['CA Policy Scope']=''; $row['Risk-based CA Policies']='' }
        if ($Shape -eq 'Matrix') {
            $row['CA Policy Scope']=@($stamp.CaPolicies -split '; ' | Where-Object { $_ -notin 'C09','C10','C11','C12b' }) -join '; '
        }
        if ($v.General.Labels -cne $row['CA Policy Scope'] -or $v.Risk.Labels -cne $row['Risk-based CA Policies']) { throw 'Unconfirmed policy labels' }
        # Record precisely the changed prose and confidence, including exported text.
        # Neither the master nor candidate can silently change a golden pair.
        $before=$expected.Rows[$i].Cards
        $after=$candidate.Rows[$i].Cards
        if ($before.Count -ne $after.Count) { throw 'Card count changed' }
        for ($c=0;$c -lt $before.Count;$c++) {
            foreach ($field in 'Text','Confidence') {
                if ($before[$c][$field] -ceq $after[$c][$field]) { continue }
                if ($field -eq 'Confidence' -and $after[$c][$field] -ne 'Review') { throw 'Unexpected confidence' }
                $changes.Add("$i/$c/$field/$($before[$c][$field])/$($after[$c][$field])")
                $before[$c][$field]=$after[$c][$field]
            }
        }
        foreach ($field in 'Assessment','Assessment Confidence') {
            $value=$candidate.Export[$i][$field]
            if ($row[$field] -cne $value) {
                $changes.Add("$i/$field/$($row[$field])/$value")
                $row[$field]=$value
            }
        }
        $alt=$expected.Alternatives[$i]
        if ($Shape -eq 'Inclusion' -and $i -in 0,2) {
            $alt.ComplianceAddOnParts=@('Conditional Access (Entra ID P1)') + $alt.ComplianceAddOnParts
            $alt.ComplianceAddOnMonthlyEUR=(ConvertTo-B1Money $alt.ComplianceAddOnMonthlyEUR) + 6.41d
            $alt.TargetBaseMonthlyEUR=(ConvertTo-B1Money $alt.TargetBaseMonthlyEUR) + 6.41d
            $alt.DeltaBaseMonthlyEUR=(ConvertTo-B1Money $alt.DeltaBaseMonthlyEUR) - 6.41d
            $alt.DeltaBaseAnnualEUR=(ConvertTo-B1Money $alt.DeltaBaseAnnualEUR) - 76.92d
            $alt.Slices[0].MonthlyEUR=$alt.DeltaBaseMonthlyEUR
            $expected.Committed=(ConvertTo-B1Money $expected.Committed) - 76.92d
        }
        if ($alt.Evidence -cne $candidate.Alternatives[$i].Evidence) {
            $changes.Add("$i/estimate/$($alt.Evidence)/$($candidate.Alternatives[$i].Evidence)")
            $alt.Evidence=$candidate.Alternatives[$i].Evidence
        }
    }
    $prose=@{
        # Position 6 retains the unlicensed account options on the card and in the CSV.
        Exclusion='1B6776ADB0BD6BF782A29C111000DC8FCBB0F0EC6BD4866205E39330359C937A'
        Inclusion='8A330F14090C5C5BAFCEFAF3C97D95AB17CE6890E74C978B60D1AFBB7BC5C10E'
        Matrix='2218F3629A06DE3A20E9E2D25F6BE920B2A659DF1E788A1537947733D478C069'
        RoleFailure='60B57E1833D4624374A7DC7B14A97577A3361AAF614B127C9D18221501C4EFE6'
        Roles='54D6BA40742AAD4AE7972B9C2AF4D09D78651FD1B98A487D3E387B9C5D785CDE'
        Unavailable='672BCBEA3690D9101493009F2B2FB0838ADC6600AFA41C2AF62E9C6819B48A91'
        Unverified='B44908116F9ED6D4E477CF375360C9F599AF3651EC71320501F0AFB38C585D1C'
    }
    if ($changes.Count -or $prose[$Shape]) {
        $digest=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($changes -join "`n").Replace("`r`n","`n"))))
        if ($digest -cne $prose[$Shape]) { "Presentation $Shape $digest" }
    }
    Compare-B1Results $expected $candidate
}
