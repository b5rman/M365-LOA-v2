# Deliberately synthetic queue-level analogue, separate from the renderer matrix.
# Vary the dependency at input and generate a new proof each time.
function New-AdvisoryPopulation([string]$Dependency) {
    $run=@{RunKey='a'*32;Schema=1;Stamp='20261223_120000';Profile='Standard';QueueVersion=2
        Settings=@{AssessmentTextMode='Reviewed';Period='D90'};SourceGaps=@();PopulationComplete=$true
        Failed=0;Skipped=0;Attempted=20;Accounts=@()}
    $rows=@()
    $targets=@()
    $types=@('DORMANT','GUEST_REVIEW','DISABLED_ACCOUNT','NEVER_SIGNED_IN','E3_TO_E1','NO_ACTIVITY','DORMANT_ADMIN')
    $groups=@(foreach($type in $types){@{Tags=@($type);Users=@();SavingsEUR=0}})
    foreach($n in 1..20) {
        $key=$n.ToString('x32')
        $id="person$n"
        $a=@{AccountKey=$key;Row=$n;DisplayReady=$true;Status='Reviewed';ScopeGaps=@()
            RowHash='B'*64;SummaryHash='C'*64;Findings=@()}
        $index=($n-1)%7
        $amount=if ($n -le 16) {12d} else {0d}
        if ($amount) {
            $groups[$index].Users+=@(@{UPN=$id})
            $groups[$index].SavingsEUR+=$amount
        }
        $count=if($n -le 11){2}elseif($n -eq 20){0}else{1}
        for($i=1;$i -le $count;$i++){
            $tag=if($i -eq 2){'NEVER_ACTIVATED'}else{$types[$index]}
            $f=@{RunKey=$run.RunKey;AccountKey=$key;OccurrenceKey=($n*100+$i).ToString('x32')
                Position=$i;DisplayOrdinal=$i;Tag=$tag;Branch=$tag;Reason='Unclassified'
                Producer='Synthetic';DetailHash='D'*64;CardHash='E'*64;Winner=($i -eq 1)
                Confidence=$(if($n -in 15,16){'High'}else{'Review'});SourceComplete=$true
                Financial=@{AccountKey=$key;Savings=$(if($i -eq 1){$amount}else{0d});ComplianceCost=0d;Tier=2}}
            if($n -eq 19){
                $f.Tag=$f.Branch='SPO_PLAN_MISMATCH'
                $f.Reason='Plan2Need'
                $f.Producer='245-SharePointMismatch.ps1'
                $f.Dimension='SharePoint'
                $f.Facts=@{ReportLoaded=$true;HasRow=$true;DesktopMeasured=$true;FileActivity=0}
            }
            $a.Findings+=@($f)
        }
        $run.Accounts+=@($a)
        $rows+=@{'User Principal Name'=$id;'Estimated Annual Savings (EUR)'=$amount;'Estimated Compliance Cost (EUR)'=0d}
        $targets+=@{UPN=$id;CurrentBaseSku='E3';TargetBaseSku='E3';CorrectlySized=$true;Population='Assessed'
            SecondaryBaseSku='';TargetStack=@('E3');RetainedAddOns=@();Slices=@()
            CurrentBaseMonthlyEUR=10;TargetBaseMonthlyEUR=10;DeltaBaseAnnualEUR=0;DependencyHeld=($n -eq 19 -and $Dependency -eq 'Held')
            Blocked=$false;Divergence=$false;PriceGuarded=$false;IsD2Consolidation=$false}
    }
    $plan=@{TargetLicense=@{Users=$targets};Phases=@(@{Number=1;Packages=$groups});ComplianceLane=@()
        Unplanned=@();Totals=@{SavingsEUR=192d}}
    $snapshot=@{Plan=$plan;Facts=@{Accounts=20;Potential=192d;Pool=0;Compliance=0}}
    $run.Safety=& (Get-Module ConsultantReview) {param($s,$a,$r,$p) New-ReviewSafetyLedger $s $a $r $p} $snapshot $run.Accounts $rows $plan
    @{Run=$run;Queue=Get-LoaReviewQuestions $run;Plan=$plan;Rows=$rows;Snapshot=$snapshot}
}
