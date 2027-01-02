# JSON pointers preserve array positions, empty strings, key spelling and missing properties.
function Compare-LoaReviewEvidence {
    param([Collections.IDictionary]$Reference,[Collections.IDictionary]$Candidate,
          [Collections.IDictionary]$AllowedText=@{})
    $pending=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($path in $AllowedText.psbase.Keys) {
        $pair=$AllowedText[$path]
        if ($path -cnotmatch '^/USERS/[0-9]+/Assessment(Summary|Details)$' -or
            $pair.Count -ne 2 -or $pair[0] -isnot [string] -or $pair[1] -isnot [string] -or
            $pair[0] -ceq $pair[1]) { throw "Invalid text approval $path" }
        [void]$pending.Add($path)
    }
    function Read-ReviewNode($value) {
        $wire=ConvertTo-Json -InputObject $value -Depth 90 -WarningAction Stop -Compress
        return ,([System.Text.Json.Nodes.JsonNode]::Parse($wire))
    }
    function Find-ReviewChange($x,$y,[string]$path) {
        if ([System.Text.Json.Nodes.JsonNode]::DeepEquals($x,$y)) { return }
        if ($x -is [System.Text.Json.Nodes.JsonObject] -and $y -is [System.Text.Json.Nodes.JsonObject]) {
            $keys=[Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
            foreach ($item in $x.GetEnumerator()) { [void]$keys.Add($item.Key) }
            foreach ($item in $y.GetEnumerator()) { [void]$keys.Add($item.Key) }
            foreach ($key in $keys) {
                $next=$path+'/'+$key.Replace('~','~0').Replace('/','~1')
                if (!$x.ContainsKey($key) -or !$y.ContainsKey($key)) { $next }
                else { Find-ReviewChange $x[$key] $y[$key] $next }
            }
        } elseif ($x -is [System.Text.Json.Nodes.JsonArray] -and $y -is [System.Text.Json.Nodes.JsonArray]) {
            for ($i=0; $i -lt [Math]::Max($x.Count,$y.Count); $i++) {
                if ($i -ge $x.Count -or $i -ge $y.Count) { "$path/$i" }
                else { Find-ReviewChange $x[$i] $y[$i] "$path/$i" }
            }
        } else {
            if ($pending.Remove($path)) {
                $pair=$AllowedText[$path]
                if ([System.Text.Json.Nodes.JsonNode]::DeepEquals($x,(Read-ReviewNode $pair[0])) -and
                    [System.Text.Json.Nodes.JsonNode]::DeepEquals($y,(Read-ReviewNode $pair[1]))) { return }
            }
            $path
        }
    }
    Find-ReviewChange (Read-ReviewNode $Reference) (Read-ReviewNode $Candidate) ''
    if ($pending.Count) { throw "Unused text approval $pending" }
}

function Assert-ReviewReference($Record,$Pin) {
    $expectedAccounts=(New-ReviewFixture).Users
    foreach ($section in 'Facts','ArchiveFacts') {
        $facts=$Pin.Facts | ConvertTo-Json | ConvertFrom-Json -AsHashtable
        if ($section -eq 'ArchiveFacts') { $facts.Mode='Reproduce' }
        $diff=@(Compare-LoaReviewEvidence $facts $Record[$section])
        if ($diff.Count) { throw "Frozen $section mismatch $diff" }
    }
    $target=$Record.Plan.TargetLicense
    foreach ($name in $Pin.Target.Keys) {
        if (!$target.Contains($name) -or $null -eq $target[$name] -or $target[$name] -ne $Pin.Target[$name]) {
            throw "Frozen target mismatch $name"
        }
    }
    foreach ($area in 'Cards','Rows','RawRows') {
        if ($Record[$area].Count -ne $expectedAccounts.Count) { throw "Missing $area" }
    }
    for ($i=0; $i -lt $expectedAccounts.Count; $i++) {
        $expected=$Pin.Rows[$i]
        $row=$Record.Rows[$i]
        $card=$Record.Cards[$expected.Position-1]
        if ($row.'User Principal Name' -cne $expectedAccounts[$expected.Position-1] -or
            $row.'Estimated Annual Savings (EUR)' -cne $expected.Savings -or
            $row.'Estimated Compliance Cost (EUR)' -cne $expected.Compliance -or
            $row.'Assessment Confidence' -cne $expected.Confidence -or $row.'All Tags' -cne $expected.Tags -or
            $card.Account -cne $row.'User Principal Name' -or ($card.Items.Tag -join '; ') -cne $expected.Tags -or
            ($card.Producers -join ',') -cne $Pin.Producers[$expected.Position-1] -or
            $Record.RawRows[$expected.Position-1].'User Principal Name' -cne $card.Account) {
            throw "Frozen row mismatch $i"
        }
    }
    if ($Record.Cards[0].Items[2].ComplianceCost -ne 102) { throw 'Missing 174 estimate' }
    Assert-ReviewReproduction $Record.Live $Record.Reproduce $Pin
}

function Assert-ReviewReproduction($Live,$Archive,$Pin) {
    # Construct the exact allowed output from a copy. No column-wide or file-wide exemption.
    $expected=$Live | ConvertTo-Json -Depth 90 -WarningAction Stop -Compress | ConvertFrom-Json -AsHashtable -DateKind String -Depth 90
    foreach ($kind in $Pin.Html.Keys) {
        foreach ($edit in $Pin.Html[$kind]) {
            if ($expected[$kind].Split($edit.Before,[StringSplitOptions]::None).Count -ne 2) {
                throw "Missing or ambiguous display fragment in $kind"
            }
            $expected[$kind]=$expected[$kind].Replace($edit.Before,$edit.After)
        }
    }
    foreach ($key in $Pin.Excel.Keys) {
        foreach ($locator in $Pin.Excel[$key].Split(' ')) {
            $sheet,$address=$locator.Split('.')
            $cells=$expected.LicenseAssessment[[int]$sheet].Cells
            if ($key -eq 'Absent') {
                if ($cells.Contains($address)) { throw "Unexpected source value $locator" }
                $cells[$address]=@('','',$null)
            } else {
                $value=$cells[$address][0]
                if ($value -isnot [bool] -or $value -ne ($key -eq 'TrueValue')) { throw "Unexpected Boolean $locator" }
                $cells[$address][0]=$value.ToString()
            }
        }
    }
    # Register item 59 added a fourth note to the Savings view, above the report label. A tree that writes that note on
    # row 22 prints the label on row 24; the frozen tree prints it on row 23. The label itself is checked below either way.
    $savingsCells=$expected.LicenseAssessment[4].Cells
    # The address is chosen, not the cell: an if expression would hand back a copy of the cell and the label below would not be changed in place.
    $labelAddress=if ($savingsCells.A22 -and $savingsCells.A22[0] -ceq 'Savings of the findings on one account can overlap. The account total counts each license once.') { 'A24' } else { 'A23' }
    foreach ($slot in @(
        @{Text=$expected.AssessmentReport['word/document.xml'];Index=29}
        @{Text=$expected.RemediationProposal['word/document.xml'];Index=15}
        @{Text=$savingsCells[$labelAddress];Index=0}
    )) {
        if ($slot.Text[$slot.Index] -cne $Pin.Label) { throw 'Unexpected report label' }
        $slot.Text[$slot.Index]+=$Pin.Suffix
    }
    $diff=@(Compare-LoaReviewEvidence $expected $Archive)
    if ($diff.Count) { throw "Unexpected archive changes $diff" }
}
