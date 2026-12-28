# Compare all fields. No text allowances in the pre-change baseline.
function Read-AdvisoryPin([string]$Path) {
    # The reference predates this fixture. Freeze the case order across runs and
    # bind the entire file (including editable decision text) within each run.
    $bytes=[IO.File]::ReadAllBytes($Path)
    $data=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff) | ConvertFrom-Json -AsHashtable -ErrorAction Stop
    $wire=ConvertTo-Json -InputObject ([ordered]@{Grid=$data.Grid;Examples=$data.Examples}) -Compress -Depth 5
    $sequence=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($wire)))
    if ($sequence -cne '79973A8759F6F3988805B4860D0391B095BD32AF4D70C9726E4DB12FC34B0FB9') {
        throw 'Changed reference cases'
    }
    @{Data=$data;Hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes))}
}

function Assert-AdvisoryArms($Reference,$Candidate,[switch]$Repeat) {
    $expected=if ($Repeat) {'Repeat'} else {'Candidate'}
    foreach ($arm in $Reference,$Candidate) {
        foreach ($key in 'Root','Role','Mode','Date','Nonce','InputHash','PinHash') {
            if ($arm[$key] -isnot [string] -or [string]::IsNullOrWhiteSpace($arm[$key])) {throw 'Invalid candidate identity'}
        }
        if ($arm.Nonce -cnotmatch '\A[0-9a-f]{32}\z' -or $arm.Mode -cnotin 'Reviewed','Legacy' -or
            $arm.Date -cnotmatch '\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z' -or
            $arm.InputHash -cnotmatch '\A[0-9A-F]{64}\z' -or $arm.PinHash -cnotmatch '\A[0-9A-F]{64}\z') {
            throw 'Invalid candidate identity'
        }
    }
    if ($Reference.Role -cne 'Frozen' -or $Candidate.Role -cne $expected -or
        ($Repeat.IsPresent -ne ($Reference.Root -eq $Candidate.Root)) -or $Reference.PinHash -cne $Candidate.PinHash -or
        $Candidate.Nonce -eq $Reference.Nonce -or $Reference.Mode -cne $Candidate.Mode -or
        $Reference.Date -cne $Candidate.Date -or $Reference.InputHash -cne $Candidate.InputHash) {
        throw 'Invalid candidate identity'
    }
}

function Assert-AdvisoryCapture($Identity,$Folder,$Nonces) {
    if ($Identity -isnot [Collections.IDictionary] -or
        $Identity.Role -isnot [string] -or $Identity.Role -cnotin 'Frozen','Repeat','Candidate' -or
        $Identity.Mode -isnot [string] -or $Identity.Mode -cnotin 'Reviewed','Legacy' -or
        $Identity.Nonce -isnot [string] -or $Identity.Nonce -cnotmatch '\A[0-9a-f]{32}\z') {
        throw 'Invalid capture identity'
    }
    # This grid exercises 36 of the 72 registered producers. JSON integers
    # arrive as Int64. Never let a collection turn a scalar check into a filter.
    if (($Identity.Findings -isnot [int] -and $Identity.Findings -isnot [long]) -or
        ($Identity.Sources -isnot [int] -and $Identity.Sources -isnot [long]) -or
        $Identity.Findings -ne 723 -or $Identity.Sources -ne 36) {
        throw 'Invalid capture population'
    }
    $name="$($Identity.Role)-$($Identity.Mode)"
    $files=@{Json="$Folder/$name.jsonl";Csv="$Folder/M365_LicenseOptimization_$name.csv"}
    if ($Identity.Mode -eq 'Reviewed') { $files.ExampleHash="$Folder/$name.examples" }
    foreach ($key in $files.Keys) {
        $hash=(Get-FileHash -LiteralPath $files[$key] -ErrorAction Stop).Hash
        if ($Identity[$key] -isnot [string] -or $Identity[$key] -cnotmatch '\A[0-9A-F]{64}\z' -or
            $Identity[$key] -cne $hash) { throw "Invalid capture content for $name $key" }
    }
    if (!$Nonces.Add($Identity.Nonce)) { throw 'Invalid capture with reused nonce' }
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
