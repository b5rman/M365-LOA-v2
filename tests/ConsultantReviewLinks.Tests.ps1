using module ../modules/Classes.psm1
BeforeAll {
    $root=Split-Path $PSScriptRoot
    foreach($module in 'Helpers','ScenarioEngine','PbiActivityCollection','PstnCollection','ConsultantReview'){
        Import-Module "$root/modules/$module.psm1" -Force -DisableNameChecking -ErrorAction Stop
    }
    $catalog=Initialize-SkuData -ScriptRoot $root
    $defs=@(Import-Scenarios "$root/scenarios")
    function New-Witness([int]$Id,[string]$Mode='Normal',[string]$Prior='') {
        $seat=[UserContext]::new()
        $seat.UPN='private-canary'+[char]64+'invalid'
        $seat.IsAccountEnabled=$seat.IsLicensed=$true
        $seat.SkuList=@('ENTERPRISEPACK')
        $seat.EffectiveSkuSet=[Collections.Generic.HashSet[string]]::new()
        $null=$seat.EffectiveSkuSet.Add('SHAREPOINTENTERPRISE')
        $seat.MissingDataSources=@('EntraCAGeneral','EntraCAGeneral','private-canary')
        $tenant=@{AvailableData=@('ActivityData','PbiActivityData');SkuData=$catalog;IncludeAssessmentText=$true;ReportPeriod='D30'}
        if ($Id -eq 105){
            $seat.SkuList=@('MCOEV')
            $tenant.SkuData=@{TeamsPhoneSkus=@('MCOEV');CallingPlanSkus=@();CallingPlanZeroMinuteSkus=@();CallingPlanConsumptionSkus=@()}
            if ($Mode -ne 'Normal'){
                $tenant.AvailableData+='PstnData'
                $tenant.PstnWindowDays=(Get-PstnCallWindow -ReportPeriod D180).Days
                $tenant.PstnDataComplete=$tenant.PstnDirectRoutingComplete=$tenant.PstnDirectRoutingLoaded=$true
                $tenant.PstnCallProfile=@{}
                if ($Mode -eq 'Truncated') { $tenant.PstnDirectRoutingComplete=$false }
                if ($Mode -eq 'Conference'){$tenant.PstnCallProfile[$seat.UPN]=@{Total=1;Conference=1;DirectRouting=0}}
                if ($Mode -eq 'Live'){$tenant.PstnCallProfile[$seat.UPN]=@{Total=1;Conference=0;DirectRouting=0}}
                if ($Mode -eq 'Direct'){$tenant.PstnCallProfile[$seat.UPN]=@{Total=0;Conference=0;DirectRouting=1}}
            }
        } elseif ($Id -eq 174){
            $seat.SkuList=@('POWER_BI_PRO')
            $event=[pscustomobject]@{UserId=$seat.UPN;Activity='ViewReport';IsSuccess=$true;WorkspaceId='fixture'
                DatasetId='';CreationTime='2026-12-01T10:00:00Z'}
            $tenant.PbiActivityProfile=ConvertTo-PbiUserProfile -Rows @($event)
            $tenant.PbiWorkspaceMap=@{fixture=@{Name='private-canary';IsShared=$true;Type='Workspace';IsPpu=$true;Sku='PPU'
                CapacityState='Active';CapacityId='fixture';AllowsFreeViewers=$false;IsTrial=$false;IsUnresolvedCapacity=$false}}
            $tenant.PbiDatasetMap=@{}
            $tenant.PbiActivityComplete=$Mode -ne 'Partial'
            $tenant.PbiActivityWindowDays=27
        } elseif ($Mode -ne 'Missing'){
            $seat.SharePoint=@{'Viewed Or Edited File Count'='0';'Shared Internally File Count'='0'
                'Shared Externally File Count'='0';'Visited Page Count'='0'}
            if ($Mode -eq 'Blank'){$seat.SharePoint.'Visited Page Count'=''}
            if ($Mode -eq 'Recovered'){$tenant.AvailableData+='M365AppUsageData'}
            if ($Mode -eq 'Active'){$seat.SPTotal=3}
        }
        $trace=[Collections.Generic.List[object]]::new()
        $selected=@($defs|Where-Object Priority -eq $Id)
        if ($Prior) {
            # Isolate the 105 predicate with an explicit synthetic phone entitlement.
            # Today's standalone catalogue also triggers the earlier service hold,
            # so test that held twin separately. Do not claim live co-occurrence.
            if ($Prior -in 'Hedged','SHARED_MBX_CANDIDATE') {
                $seat.SkuList=@('FIXTURE_LINE')
                $tenant.SkuData.TeamsPhoneSkus=$seat.SkuList
            }
            $priorTag=if ($Prior -in 'Hedged','ServiceHold') {'SHARED_MBX_CANDIDATE'}else{$Prior}
            $selected=@(@{Tag=$priorTag;Priority=40;Tier=2;Confidence='Review';_SourceFile='040-Dormant.ps1'
                Category='Control';Evaluate={
                    $r=[Recommendation]::new()
                    if ($Prior -ne 'Hedged') { $r.Savings=1 }
                    $r.Text='fixture'
                    $r
                }.GetNewClosure()})+$selected
        }
        $cards=@(Invoke-Scenarios $selected $seat $tenant -ReviewTrace $trace)
        if (!$Prior -and $Mode -in 'Active','Direct','Live'){return $cards}
        if ($cards.Count -ne $selected.Count){throw "Missing $Id witness"}
        $row=[pscustomobject]@{'User Principal Name'=$seat.UPN;'All Tags'=($cards.Tag -join '; ');'Assessment Summary'='private-canary'
            'Assessment Details'=(($cards|ForEach-Object {'private-canary'}) -join ' | ')}
        $capture=@{RunKey=$run.RunKey;Index=@{};Producers=$defs._SourceFile}
        Add-LoaReviewOccurrence $capture $row $cards $trace Reviewed $seat $tenant.AvailableData -SharePointLoaded ($Mode -ne 'FailedLoad')
        $account=$capture.Index[$seat.UPN].Record
        $account.Row=$run.Accounts.Count+1
        $account.RowHash=[string]::new([char]'F',64)
        $run.Accounts+=@($account)
        $account
    }
    function Copy-Finding($Account){
        $copy=($Account.Findings[0]|ConvertTo-Json -Depth 10|ConvertFrom-Json -AsHashtable)
        $copy.Winner=$false
        $copy.Position=$copy.DisplayOrdinal=$Account.Findings.Count+1
        $copy.OccurrenceKey=[guid]::NewGuid().ToString('N')
        $Account.Findings+=@($copy)
        $copy
    }
}
Describe 'Individual question boundaries' {
    BeforeEach {
        $run=@{RunKey=[guid]::NewGuid().ToString('N');Schema=1;Stamp='20261220_100000';Profile='Standard'
            Accounts=@();Settings=@{Period='D30';AssessmentTextMode='Reviewed'};Failed=0;PopulationComplete=$true;SourceGaps=@()}
    }
    It 'keeps three distinct facts and four independent links, with equal names, repeated outputs and one shared source gap' {
        $a=New-Witness 245
        $null=Copy-Finding $a
        $null=New-Witness 105
        $null=New-Witness 174 Partial
        $null=New-Witness 245
        $before=$run|ConvertTo-Json -Depth 20
        $q=Get-LoaReviewQuestions -Run $run
        $q.Questions.Rule -join ','|Should -BeExactly 'PremiumAccess,PhoneRoute,Plan2Need,Plan2Need'
        $q.Questions.Row -join ','|Should -Be '3,2,1,4'
        $q.Counts.Questions|Should -Be 4
        $q.Counts.Links|Should -Be 5
        $q.Counts.Accounts|Should -Be 4
        $q.Counts.Considered|Should -Be 5
        $q.Counts.AdditionalLinks|Should -Be 1
        $q.Questions[2].LinkCount|Should -Be 2
        $q.Links[0].OccurrenceKey|Should -BeExactly $run.Accounts[2].Findings[0].OccurrenceKey
        $q.Questions[2].Known|Should -Match '30 days'
        $q.Questions[0].Known|Should -Match 'in the last 27 days'
        $q.Questions[0].No|Should -BeExactly Reconcile
        $q.Unsupported.Reason|Should -Contain 'EntitlementUnverified'
        $q.Gaps.Source|Should -Contain 'PbiActivityData'
        $q.Gaps.Source|Should -Contain 'PstnData'
        @($q.Gaps|Where-Object Source -eq 'M365AppUsageData').Count|Should -Be 1
        $q.Unlinked.Count|Should -Be 4
        $q|ConvertTo-Json -Depth 20|Should -Not -Match 'private-canary|Estimated Savings|savings at risk'
        Get-LoaReviewQuestions $run|ConvertTo-Json -Depth 20|Should -BeExactly ($q|ConvertTo-Json -Depth 20)
        $run|ConvertTo-Json -Depth 20|Should -BeExactly $before
    }
    It 'keeps the business fact independent of <_> activity evidence without inventing zero' -ForEach 'Missing','Blank','FailedLoad' {
        $a=New-Witness 245 $_
        $a.Findings[0].SourceComplete | Should -BeFalse
        $a.Findings[0].Facts.FileActivity|Should -BeNullOrEmpty
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Count|Should -Be 1
        $q.Questions[0].Known|Should -Not -Match 'zero|no .+activity|0 files'
        $q.Gaps.Source|Should -Contain 'SharePointActivity'
        $expected=@{Missing='account row is missing';Blank='counters are incomplete';FailedLoad='report was not loaded'}
        $q.Questions[0].Known | Should -Match $expected[$_]
        if ($_ -ne 'FailedLoad') {
            ($q.Gaps | Where-Object Source -eq SharePointActivity).Message | Should -Not -Match 'fresh measurement'
        }
    }
    It 'refuses a numeric zero without a verified download' {
        $a=New-Witness 245 FailedLoad
        $a.Findings[0].Facts.FileActivity=0
        (Get-LoaReviewQuestions $run).Counts.Questions | Should -Be 0
    }
    It 'suppresses recollection when application data recovered' {
        $null=New-Witness 245 Recovered
        (Get-LoaReviewQuestions $run).Gaps.Source|Should -Not -Contain 'M365AppUsageData'
    }
    It 'does not ask about already observed usage on <_>' -ForEach 'Active','Direct','Live' {
        $id=if($_ -eq 'Active'){245}else{105}
        @(New-Witness $id $_).Count|Should -Be 0
        (Get-LoaReviewQuestions $run).Questions.Count|Should -Be 0
    }
    It 'does not turn a conference record into a provider question' {
        $null=New-Witness 105 Conference
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Count|Should -Be 0
        $q.Unsupported.Reason|Should -Contain 'CallType'
    }
    It 'separates measured inactivity from provider status' {
        $null=New-Witness 105 Measured
        $q=Get-LoaReviewQuestions $run
        $q.Questions[0].Known|Should -Match 'in the last 90 days'
        $q.Gaps.Source|Should -Not -Contain PstnData
    }
    It 'preserves an unmeasured window, a number check and withheld cost without upgrading coverage' {
        $a=New-Witness 105
        $a.Findings[0].Facts.ZeroMinute=$true
        $b=New-Witness 174
        $b.Findings[0].Financial.ComplianceCost=0
        $q=Get-LoaReviewQuestions $run
        $q.Questions[0].Consequence|Should -Match 'withheld'
        $q.Questions[1].Known|Should -Match 'unmeasured'
        $q.Questions[1].Known|Should -Match 'pay-as-you-go'
        $q.Questions[1].Known|Should -Not -Match 'no calls|0 calls'
    }
    It 'includes a Medium finding with an unresolved requirement' {
        $a=New-Witness 174
        $a.Findings[0].Confidence|Should -Be Medium
        $q=Get-LoaReviewQuestions $run
        $q.Questions[0].Known|Should -Match 'in the last 27 days'
        $q.Links[0].Confidence|Should -Be Medium
        $q.Questions[0].Consequence|Should -Match 'estimate'
    }
    It 'withholds the question if the producer has no proof of number protection' {
        $a=New-Witness 105
        $a.Findings[0].Facts.Remove('NumberProtection')
        (Get-LoaReviewQuestions $run).Counts.Questions|Should -Be 0
    }
    It 'withholds a question for <_>' -ForEach 'wrong producer','wrong tag','wrong dimension','wrong branch','failed display','no slot','no locator','missing flag','bad period','no source','text number','unmeasured sign-in','positive call','wrong confidence' {
        $a=New-Witness 105
        $f=$a.Findings[0]
        $case=$_
        switch($case){
            'wrong producer' {$f.Producer='245-SharePointMismatch.ps1'}
            'wrong tag' {$f.Tag='TEAMS_PHONE_RIGHTSIZE'}
            'wrong dimension' {$f.Dimension='SharePoint'}
            'wrong branch' {$f.Branch='other'}
            'failed display' {$a.Status='Fallback'}
            'no slot' {$f.DetailHash=$null}
            'no locator' {$a.Row=0}
            'missing flag' {$f.Facts.Remove('Live')}
            'bad period' {$run.Settings.Period=''}
            'no source' {$f.SourceComplete=$null}
            'text number' {$f.Facts.Direct='0'}
            'unmeasured sign-in' {$x=Copy-Finding $a;$x.Tag='NEVER_SIGNED_IN';$x.Reason='Unclassified'}
            'positive call' {$f.Facts.Direct=1}
            'wrong confidence' {$f.Confidence='High'}
        }
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Count|Should -Be 0
        switch ($case) {
            'positive call' { $q.Excluded.Reason | Should -Contain ObservedRouting }
            'unmeasured sign-in' { $q.Unsupported.Reason | Should -Contain NumberProtection }
            {$_ -in 'wrong producer','wrong dimension'} { $q.Unsupported.Reason | Should -Contain NoApprovedRule }
            default { $q.Unsupported.Reason | Should -Contain IncompleteEvidence }
        }
    }
    It 'retains a number safeguard even with observed routing' {
        $null=New-Witness 105 Live DORMANT
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Count | Should -Be 0
        $q.Unsupported.Reason | Should -Contain NumberProtection
    }
    It 'does not assert zero when direct routing is truncated' {
        $null=New-Witness 105 Truncated
        $q=Get-LoaReviewQuestions $run
        $q.Questions[0].Known | Should -Match 'incomplete'
        $q.Questions[0].Known | Should -Not -Match 'No calls'
        $q.Gaps.Source | Should -Contain PstnData
    }
    It 'counts distinct unsupported findings separately from reasons' {
        $a=New-Witness 174
        $copy=Copy-Finding $a
        $copy.Facts.Days=1
        $q=Get-LoaReviewQuestions $run
        $q.Counts.Questions | Should -Be 0
        $q.Counts.UnsupportedFindings | Should -Be 2
        $q.Counts.Unsupported | Should -Be 4
    }
    It 'honors legacy completeness flags only when direct routing was loaded' {
        $t=@{AvailableData=@('PstnData');PstnDirectRoutingLoaded=$true}
        $mod=Get-Module ConsultantReview
        (& $mod {param($t) Get-ReviewSourceGap $t @{}} $t) | Should -Not -Contain PstnData
        $t.Remove('PstnDirectRoutingLoaded')
        (& $mod {param($t) Get-ReviewSourceGap $t @{}} $t) | Should -Contain PstnData
    }
    It 'does not accept inconsistent evidence on one account' {
        $a=New-Witness 105
        $copy=Copy-Finding $a
        $copy.Facts.Live=$true
        (Get-LoaReviewQuestions $run).Questions.Count|Should -Be 0
    }
    It 'rejects <_> instead of crossing run or identity boundaries' -ForEach 'mixed run','moved finding','duplicate key','same row','reordered','foreign amount','foreign profile' {
        $a=New-Witness 105
        $b=New-Witness 245
        switch($_){
            'mixed run' {$a.Findings[0].RunKey=$b.AccountKey}
            'moved finding' {$b.Findings[0].AccountKey=$a.AccountKey}
            'duplicate key' {$b.Findings[0].OccurrenceKey=$a.Findings[0].OccurrenceKey}
            'same row' {$b.Row=$a.Row}
            'reordered' {$a.Findings[0].Position=2}
            'foreign amount' {$a.Findings[0].Financial.AccountKey=$b.AccountKey}
            'foreign profile' {$run.Profile='Secure'}
        }
        { Get-LoaReviewQuestions $run }|Should -Throw '*review binding*'
    }
    It 'protects the line for <_> without offering a provider answer' -ForEach 'DORMANT','DORMANT_ADMIN','NO_ACTIVITY','NEVER_SIGNED_IN','BACKGROUND_SYNC','AUTOMATION_ACCOUNT','ONBOARDING_WATCH','SHARED_MBX_CANDIDATE' {
        $a=New-Witness 105 Measured $_
        $q=Get-LoaReviewQuestions $run
        $q.Counts.Questions|Should -Be 0
        $q.Unsupported.Reason|Should -Contain NumberProtection
        if ($_ -eq 'SHARED_MBX_CANDIDATE') { $a.Findings[0].Financial.Savings|Should -BeGreaterThan 0 }
        $a.Findings[1].Facts.NumberProtection|Should -BeTrue
    }
    It 'distinguishes the standalone service hold from a booked conversion' {
        $a=New-Witness 105 Measured ServiceHold
        $a.Findings[0].Financial.Savings|Should -Be 0
        $a.Findings[1].Facts.NumberProtection|Should -BeOfType bool
        $a.Findings[1].Facts.NumberProtection|Should -BeFalse
    }
    It 'allows the ordinary provider question for an unbooked conversion' {
        $a=New-Witness 105 Measured Hedged
        $a.Findings[0].Financial.Savings|Should -Be 0
        $a.Findings[1].Facts.NumberProtection|Should -BeOfType bool
        $a.Findings[1].Facts.NumberProtection|Should -BeFalse
        $a.Findings[1].Facts.Days|Should -BeOfType int
        (Get-LoaReviewQuestions $run).Counts.Questions|Should -Be 1
    }
    It 'does not prompt for irrelevant report gaps or lose their audit coverage' {
        $run.SourceGaps=@('TeamsDeviceData','CopilotData','SignInLogDetail')
        $null=New-Witness 245 Recovered
        $q=Get-LoaReviewQuestions $run
        $q.CoverageOnly.Count|Should -Be 3
        $q.Gaps.Source|Should -Not -Contain TeamsDeviceData
        $q.Gaps.Source|Should -Not -Contain CopilotData
        $q.Gaps.Source|Should -Not -Contain SignInLogDetail
    }
    It 'groups failed collection once per source and keeps analysis failures visible with an empty queue' {
        $run.SourceGaps=@('ActivityData','ActivityData','PbiActivityData')
        $run.Failed=2
        $run.PopulationComplete=$false
        $q=Get-LoaReviewQuestions $run
        $q.Gaps.Source -join ','|Should -BeExactly 'AccountAnalysis,ActivityData,PbiActivityData'
        $q.Counts.Questions|Should -Be 0
        $q.Counts.FailedAccounts|Should -Be 2
    }
}

Describe 'Closed boundaries for unlinked diagnostics' {
    BeforeEach {
        $run=@{RunKey=[guid]::NewGuid().ToString('N');Schema=1;Stamp='20261220_100000';Profile='Standard'
            Accounts=@();Settings=@{Period='D30';AssessmentTextMode='Reviewed'};Failed=0;PopulationComplete=$true;SourceGaps=@()}
    }
    It 'keeps one read-only diagnostic for multiple affected accounts and no attributed CA findings' {
        $a=New-Witness 245
        $b=New-Witness 245
        $a.ScopeGaps='EntraCARoles','EntraCAGeneral','EntraCAScopedGeneral','EntraCA','EntraCARoles'
        $b.ScopeGaps='EntraCARisk','EntraRiskCARoles','EntraCAScopedRisk','EntraCA'
        foreach ($item in $a,$b){
            $f=Copy-Finding $item
            $f.Tag=$f.Branch='CA_COMPLIANCE'
            $f.Reason='Unclassified'
            $f.Producer='110-ComplianceGaps.ps1'
            $f.CaDependency=@{Direction='Exclude';Path='Direct';Cause='private-canary'}
        }
        $q=Get-LoaReviewQuestions $run
        @($q.Gaps|Where-Object Source -eq 'ConditionalAccess').Count|Should -Be 1
        $q.Counts.Unlinked|Should -Be 8
        $q.Counts.Links|Should -Be 2
        $q.Unsupported.Count|Should -Be 2
        $q.Unlinked|ConvertTo-Json|Should -Not -Match 'Occurrence|Cause|Policy|private-canary'
        $q.Links.OccurrenceKey|Should -Not -Contain $a.Findings[1].OccurrenceKey
    }
    It 'never infers an assignment from an external orphan or a recovered read' {
        $a=New-Witness 105
        $a.ScopeGaps=@()
        $a.Diagnostic=@{Group='private-canary';Status='LikelyOrphan'}
        $q=Get-LoaReviewQuestions $run
        $q.Counts.Unlinked|Should -Be 0
        $q.Gaps.Source|Should -Not -Contain ConditionalAccess
    }
    It 'keeps an unrelated secondary Review distinct from the same label and a confident primary' {
        $a=New-Witness 245
        $same=Copy-Finding $a
        $same.Producer='110-ComplianceGaps.ps1'
        $head=Copy-Finding $a
        $head.Reason='Unclassified'
        $head.Confidence='High'
        $head.Tag='USAGE_OBSERVATION'
        $head.Producer='280-UsageObservations.ps1'
        $head.Winner=$true
        $a.Findings[0].Winner=$false
        $q=Get-LoaReviewQuestions $run
        $q.Counts.Questions|Should -Be 1
        $q.Counts.Excluded|Should -Be 1
        $q.Unsupported[0].Reason|Should -BeExactly NoApprovedRule
        $q.Links.Count|Should -Be 1
        $q.Links[0].Primary|Should -BeFalse
    }
    It 'separates deliberate skips from a missing data gate, partial logs and a recovered source' {
        $tenant=@{AvailableData=@('SignInData','ActivationsData','M365AppUsageData','PstnData','EmailAppUsageData',
            'TeamsDeviceData','CopilotData','SignInLogDetail');PstnDataComplete=$true;PstnDirectRoutingLoaded=$true
            PstnDirectRoutingComplete=$false}
        $settings=@{SkipPbiActivity='True';SkipAuditLog='True'}
        $mod=Get-Module ConsultantReview
        (& $mod {param($t,$s) Get-ReviewSourceGap $t $s} $tenant $settings) -join ','|Should -BeExactly 'ActivityData,PstnData'
        $tenant.AvailableData+='ActivityData'
        $tenant.PstnDirectRoutingComplete=$true
        @(& $mod {param($t,$s) Get-ReviewSourceGap $t $s} $tenant $settings).Count|Should -Be 0
    }
    It 'does not promote missing or malformed <_> as evidence' -ForEach 'financial','coverage','non-numeric locator','unknown result','blank key','bad period','unknown occurrence' {
        $a=New-Witness 174
        $f=$a.Findings[0]
        switch($_) {
            'financial' {$f.Financial.Remove('ComplianceCost')}
            'coverage' {$f.SourceComplete='false'}
            'non-numeric locator' {$a.Row='4'}
            'unknown result' {$f.Financial.ComplianceCost=-1}
            'blank key' {$a.AccountKey='';$f.AccountKey='';$f.Financial.AccountKey=''}
            'bad period' {$f.Facts.Days=0}
            'unknown occurrence' {$f.Position='1'}
        }
        try { $q=Get-LoaReviewQuestions $run } catch { $_.Exception.Message|Should -Match 'review binding';return }
        $q.Counts.Questions|Should -Be 0
    }
}
