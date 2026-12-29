# Run against retained synthetic captures only, with a new destination per run.
#Requires -Version 7.7
param([Parameter(Mandatory)][string]$Matrix,[Parameter(Mandatory)][string]$Destination)
$ErrorActionPreference='Stop'
. "$PSScriptRoot/../ConsultantReview/Compare.ps1"
$dir=New-Item $Destination -ItemType Directory
foreach($profile in 'Standard','Secure'){
    $control="$Matrix/$profile-Both-Candidate.json"
    $original=Get-Content $control -Raw|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String
    $sum=(Get-FileHash $control).Hash
    $expected=[ordered]@{
        cent='/Cards/5/Items/0/Savings'
        offset='/Cards/5/Items/0/Savings,/Cards/6/Items/0/Savings'
        claim='/Cards/3/Items/1/Metadata/FlaggedSkus/0,/Cards/5/Items/0/Metadata/FlaggedSkus/0'
        zero='/Cards/7/Items/0'
        title='/Rendered/RemediationPlan.REMPLAN/Phases/0/Packages/0/Display/Title'
        style='/Rendered/OptimizationHeatmap'
        warning='/Rendered/RemediationPlan.REMPLAN/TrialNotice'
        row='/Ledger/Proof/7'
        position='/Findings/0/0,/Findings/0/1'
        owner='/Ledger/Proof/0/RowHash,/Ledger/Proof/1/RowHash'
    }
    foreach($fault in $expected.Keys){
        $test=New-Item "$dir/$profile-$fault" -ItemType Directory
        Copy-Item $control "$test/copy.json"
        $copy=Get-Content "$test/copy.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String
        $cards=$copy.Cards
        $plan=$copy.Rendered['RemediationPlan.REMPLAN']
        switch($fault){
            cent { $cards[5].Items[0].Savings+=0.01 }
            offset { $cards[5].Items[0].Savings-=0.01; $cards[6].Items[0].Savings+=0.01 }
            claim {
                $one=$cards[3].Items[1].Metadata
                $two=$cards[5].Items[0].Metadata
                $one.FlaggedSkus,$two.FlaggedSkus=$two.FlaggedSkus,$one.FlaggedSkus
            }
            zero { if($cards[7].Items[0].Savings -ne 0){throw 'Expected zero'}; $cards[7].Items=@() }
            title { $plan.Phases[0].Packages[0].Display.Title+='?' }
            style { $copy.Rendered.OptimizationHeatmap=$copy.Rendered.OptimizationHeatmap.Replace('<style>','<style>body{margin:1px}') }
            warning { $plan.Remove('TrialNotice') }
            row { $copy.Ledger.Proof=$copy.Ledger.Proof[0..6] }
            position { $copy.Findings[0]=$copy.Findings[0][1,0,2] }
            owner {
                $a,$b=$copy.Ledger.Proof[0,1]
                $a.RowHash,$b.RowHash=$b.RowHash,$a.RowHash
            }
        }
        $copy|ConvertTo-Json -Compress -Depth 94 -WarningAction Stop|Set-Content "$test/copy.json"
        $changed=Get-Content "$test/copy.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String
        $keys=@(Compare-LoaReviewEvidence $original $changed)
        $keys|Set-Content "$test/keys.txt"
        if (($keys -join ',') -cne $expected[$fault]){ throw "Unexpected $profile $fault paths $keys" }
        [IO.File]::Copy($control,"$test/copy.json",$true)
        $fresh=Get-Content "$test/copy.json" -Raw|ConvertFrom-Json -AsHashtable -Depth 95 -DateKind String
        if ((Get-FileHash $control).Hash -cne $sum -or @(Compare-LoaReviewEvidence $original $fresh).Count){throw 'Restore failed'}
        "$profile $fault rejected and restored"
    }
}
