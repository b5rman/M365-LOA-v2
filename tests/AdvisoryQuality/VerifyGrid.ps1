# Exercise the exact typed file comparator on a copy of the complete synthetic run.
#Requires -Version 7.7
param([Parameter(Mandatory)][string]$Grid,[Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/../ConsultantReview/Compare.ps1"
. "$PSScriptRoot/Compare.ps1"
$dir=New-Item $Destination -ItemType Directory
foreach ($mode in 'Reviewed','Legacy'){
    $ref=(Resolve-Path "$Grid/Frozen-$mode.jsonl").Path
    $candidate=(Resolve-Path "$Grid/Candidate-$mode.jsonl").Path
    $checks=[ordered]@{
        cent='3/Before/Items/0/Value/Savings/Value'
        offset='3/Before/Items/0/Value/Savings/Value,6/Before/Items/0/Value/Savings/Value'
        zero='66/Before/Items/2'
        tie='66/Before/Items/1/Value/Tag,66/Before/Items/1/Value/Text,66/Before/Items/2/Value/Tag,66/Before/Items/2/Value/Text'
        owner='66/Owners/1/File'
        supporting='66/Before/Items/1/Value/Confidence'
        empty='66/Before/Items/2/Value/Savings/Value'
        reference='3/Owners/0/Decision'
    }
    foreach ($fault in $checks.Keys) {
        $test=New-Item "$dir/$mode-$fault" -ItemType Directory
        $file="$test/copy.jsonl"
        $data=[IO.File]::ReadAllLines($(if($fault -eq 'reference'){$ref}else{$candidate}))
        $cases=@{}
        foreach($i in 3,6,66){$cases[$i]=$data[$i]|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String}
        $items=$cases[66].Before.Items
        switch ($fault){
            cent { $cases[3].Before.Items[0].Value.Savings.Value='76.33' }
            offset {
                $cases[3].Before.Items[0].Value.Savings.Value='76.31'
                $cases[6].Before.Items[0].Value.Savings.Value='21.25'
            }
            zero { $cases[66].Before.Items=$items[0,1] }
            tie { $cases[66].Before.Items=$items[0,2,1] }
            owner { $cases[66].Owners[1].File=$cases[66].Owners[0].File }
            supporting { $items[1].Value.Confidence='High' }
            empty { $items[2].Value.Savings.Value='' }
            reference { $cases[3].Owners[0].Decision='Changed reference' }
        }
        foreach($i in 3,6,66){ $data[$i]=$cases[$i]|ConvertTo-Json -Depth 94 -Compress -WarningAction Stop }
        [IO.File]::WriteAllLines($file,$data)
        $paths=@(if($fault -eq 'reference'){Compare-AdvisoryFile $file $candidate}else{Compare-AdvisoryFile $ref $file})
        $paths|Set-Content "$test/keys.txt"
        if (($paths -join ',') -cne $checks[$fault]){throw "Unexpected $mode $fault paths $paths"}
        [IO.File]::Copy($candidate,$file,$true)
        if (@(Compare-AdvisoryFile $ref $file).Count){throw 'Restore failed'}
        "$mode $fault rejected and restored"
    }
}
