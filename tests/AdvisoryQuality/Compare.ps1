# Compare all fields. No text allowances in the pre-change baseline.
function Assert-AdvisoryArms($Reference,$Candidate,[switch]$Repeat) {
    $expected=if ($Repeat) {'Repeat'} else {'Candidate'}
    if ($Reference.Role -cne 'Frozen' -or $Candidate.Role -cne $expected -or
        !$Candidate.Root -or !$Reference.Root -or (!$Repeat -and $Reference.Root -eq $Candidate.Root) -or
        $Candidate.Nonce -eq $Reference.Nonce -or $Reference.Mode -cne $Candidate.Mode -or
        $Reference.Date -cne $Candidate.Date -or $Reference.InputHash -cne $Candidate.InputHash) {
        throw 'Invalid candidate identity'
    }
}

function Compare-AdvisoryFile($Before,$After) {
    $old=[IO.File]::ReadAllLines($Before)
    $new=[IO.File]::ReadAllLines($After)
    if ($old.Length -ne 306 -or $new.Length -ne 306) {throw 'Incomplete comparison population'}
    for($i=0;$i -lt $old.Length;$i++){
        if ($old[$i] -ceq $new[$i]) {continue}
        $a=$old[$i]|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String
        $b=$new[$i]|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String
        $changed=@(Compare-LoaReviewEvidence $a $b)
        if (!$changed.Count) {throw "Unexplained serialisation change at $i"}
        foreach($key in $changed){ "$i$key" }
    }
}

function Test-AdvisoryNoticePosition([string]$Text,[string]$Note){
    $offset=$Text.IndexOf($Note,[StringComparison]::Ordinal)
    if($offset -lt 1 -or $offset -ne $Text.LastIndexOf($Note,[StringComparison]::Ordinal)){return $false}
    $without=$Text.Remove($offset,$Note.Length)
    $mark=[regex]::Match($without,' (IMPORTANT: |CAUTION: |NOTE: |Potential (annual )?savings: )')
    $expected=if($mark.Success){$mark.Index}else{$without.TrimEnd().Length}
    $offset -eq $expected
}
