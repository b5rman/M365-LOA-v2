BeforeAll {
    $root=Split-Path $PSScriptRoot
    . "$PSScriptRoot/ConsultantReview/Inventory.ps1"
    . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
    . "$PSScriptRoot/ConsultantReview/DisplayFixture.ps1"
    Import-Module "$root/modules/ConsultantReview.psm1" -DisableNameChecking -Force
    $module=Get-Module ConsultantReview
    . "$PSScriptRoot/AdvisoryQuality/Compare.ps1"
}
Describe 'Independent advisory inventory' {
    It 'detects an altered <_> without relying on counts' -ForEach 'dynamic','shared' {
        $pin=Get-Content "$PSScriptRoot/fixtures/AdvisoryDecisions.json" -Raw|ConvertFrom-Json -AsHashtable
        $expected=Get-Content "$PSScriptRoot/ConsultantReview/ReasonInventory.json" -Raw|ConvertFrom-Json -AsHashtable
        $copy=Get-ReviewSourceInventory $root
        if ($_ -eq 'dynamic') {
            $name='150-CloudPcUtilization.ps1'
            $p=$copy.Producers[$name]
            $p.Assignments=@($p.Assignments -replace '^CPC_DORMANT$','CPC_MISSING')
        } else {
            $name='190-Arbitrage.ps1'
            $copy.Producers[$name]=$copy.Producers['255-E3ToE1Downgrade.ps1']
        }
        @(Compare-ReviewSourceInventory $expected $copy)|Should -BeExactly @($name)
        $p=$copy.Producers[$name]
        (@($p.Default)+$p.Assignments|Sort-Object -Unique) -join '/'|Should -Not -BeExactly ($pin.Producers[$name].Tags -join '/')
    }
    It 'has an explicit decision for each real producer and all dynamic assignments' {
        $pin=Get-Content "$PSScriptRoot/fixtures/AdvisoryDecisions.json" -Raw -ErrorAction Stop|ConvertFrom-Json -AsHashtable
        $seen=Get-ReviewSourceInventory $root
        $guard=Get-Content "$PSScriptRoot/ConsultantReview/ReasonInventory.json" -Raw|ConvertFrom-Json -AsHashtable
        @(Compare-ReviewSourceInventory $guard $seen)|Should -BeNullOrEmpty
        $examples=Get-Content "$PSScriptRoot/fixtures/AssessmentExamples.json" -Raw|ConvertFrom-Json -AsHashtable
        @($examples|ForEach-Object {"$($_.Id)=$($_.Tags -join ',')"})|Should -BeExactly $pin.Examples
        $seen.Producers.Count|Should -Be 72
        $labels=@(foreach($name in $seen.Producers.Keys) {
            $p=$seen.Producers[$name]
            $actual=@((@($p.Default)+$p.Assignments)|Sort-Object -Unique)
            ($actual -join '/')|Should -BeExactly (($pin.Producers[$name].Tags|Sort-Object) -join '/') -Because $name
            $pin.Producers[$name].Decision|Should -Not -BeNullOrEmpty
            foreach($label in $actual){
                if($label -cin $pin.OutsideRichSets) {
                    $pin.Dispositions[$label]|Should -BeExactly "Source only. $($pin.Producers[$name].Decision)"
                }
            }
            $actual
        })
        $cases=@($pin.Grid)+@($pin.Examples)
        $pin.Grid.Count|Should -Be 306
        $pin.Examples.Count|Should -Be 90
        @($cases|Where-Object {$_ -match ','}).Count|Should -Be 211
        $reached=@($cases|ForEach-Object {($_ -split '=',2)[1] -split ','}|Where-Object {$_}|Sort-Object -Unique)
        ($labels|Where-Object {$_ -cnotin $reached}|Sort-Object -Unique) -join '/'|Should -BeExactly ($pin.OutsideRichSets -join '/')
        $pin.Producers.Count|Should -Be 72
        $labels.Count|Should -Be 150
        @($labels|Sort-Object -Unique).Count|Should -Be 146
        $pin.Dispositions.Count|Should -Be 74
        $pin.OutsideRichSets.Count|Should -Be 74
        $actions=(Get-Content "$root/remediation/RemediationActions.json" -Raw|ConvertFrom-Json -AsHashtable).Actions
        $actions.Count|Should -Be 97
        ($actions.Keys|Sort-Object) -join '/'|Should -BeExactly ($pin.Actions -join '/')
    }
}
Describe 'Original answer language' {
    It 'protects literal anchors and rejects a one-character change in every supported clause' {
        $normal=New-DisplayFixture $TestDrive
        $premium=New-DisplayFixture $TestDrive -Premium
        $details=$normal.Rows[0].'Assessment Details' -split ' \| '
        $leads=@(
            'Teams Phone SKU assigned but no Microsoft Calling Plan detected.'
            'Teams Phone SKU assigned with Sample but no Communications Credits detected. That plan grants a phone number and no calling minutes, so without Communications Credits this account has no outbound calling route on it.'
        )
        $tails=@(
            ''
            ' PSTN route check: 0 PSTN call records and 0 Direct Routing call records for this user in the last 30 days.'
            foreach($status in 'The Direct Routing log was collected but truncated this run','Direct Routing calls are not captured by this log'){
                " PSTN route check: 0 PSTN call records for this user in the last 30 days (Calling Plan / Operator Connect / Teams Phone Mobile). $status -- if Direct Routing is in use, confirm with the Teams administrator; otherwise there is no evidence a PSTN route is in use."
            }
        )
        $prompt='Consider checking whether continued access is needed and what entitlement covers it.'
        $variants=@(
            foreach($desktop in '',' Desktop app use could not be verified.'){
                @{Rule='Plan2Need';Text="No SharePoint file activity was recorded in 30 days.$desktop A smaller plan depends on whether SharePoint Plan 2 features are needed.";Error='Unsupported SharePoint clause.'}
            }
            @{Rule='Plan2Need';Detail=$true;Text=$details[0];Error='Unsupported SharePoint detail.'}
            foreach($text in 'Teams Phone is a separate service. Ask the administrator whether another provider handles calls.','Check whether another provider handles calls.','Verify Teams Phone routing.'){
                @{Rule='PhoneRoute';Text=$text;Error='Unsupported phone clause.'}
            }
            foreach($lead in $leads){foreach($tail in $tails){
                $extra=if ($lead -like '*Credits*') {'other PSTN route is configured, review with the Teams administrator whether Communications Credits are needed.'}else{'PSTN route is configured, review with the Teams administrator.'}
                $hedge=" If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no $extra"
                @{Rule='PhoneRoute';Text=$lead+$hedge+$tail;Detail=$true;Zero=$lead -like '*Credits*';Error='Unsupported phone detail.'}
                @{Rule='PhoneRoute';Text=$lead+$tail;Detail=$true;Zero=$lead -like '*Credits*';Error='Unsupported phone detail.'}
            }}
            foreach($detail in $true,$false){@{Rule='PremiumAccess';Text=$prompt;Detail=$detail;Error='Ambiguous access clause.'}}
        )
        foreach($v in $variants){
            $finding=@{Reason=$v.Rule;SourceComplete=$true;Facts=@{ZeroMinute=$v.Zero}}
            $format={param($f,$t,$d) Format-ReviewClause $f Yes $t -Detail:$d}
            & $module $format $finding $v.Text $v.Detail|Should -Match 'consultant confirmed'
            & $module $format $finding ("For review — "+$v.Text) $v.Detail|Should -Match 'consultant confirmed'
            $positions=@(0,$($v.Text.Length-1))
            foreach($anchor in ' Desktop app',' PSTN route check',' If using',' A smaller plan',' -- if Direct Routing'){
                if($v.Text.Contains($anchor)){
                    $positions+=$v.Text.IndexOf($anchor)
                    $positions+=$v.Text.IndexOf($anchor)+1
                }
            }
            foreach($pos in $positions) {
                $bad=$v.Text.Remove($pos,1).Insert($pos,'X')
                {& $module $format $finding $bad $v.Detail}|Should -Throw $v.Error
            }
        }
        foreach($detail in $true,$false){
            {& $module $format $finding "$prompt $prompt" $detail}|Should -Throw '*Ambiguous access clause*'
            {& $module $format $finding 'Coverage unverified.' $detail}|Should -Throw '*Ambiguous access clause*'
            $wrapped=& $module $format $finding "Before. $prompt After." $detail
            $wrapped|Should -BeExactly 'The consultant confirmed that continued access to this Power BI content is needed. Before. Licence coverage still needs checking. After.'
        }
        foreach($x in $normal,$premium){
            $a=$x.Run.Accounts[0]
            $slots=$a.Slots
            for($i=0;$i -lt 3;$i++){
                $slots.Clauses[$i+1].Dependencies[0]|Should -BeExactly $a.Findings[$i].OccurrenceKey
                $slots.Details[$i].Owner|Should -BeExactly $a.Findings[$i].OccurrenceKey
                $slot=$slots.Clauses[$i+1]
                Get-FixtureHash $x.Rows[0].'Assessment Summary'.Substring($slot.Start,$slot.Length)|Should -BeExactly $slot.Hash
            }
        }
        foreach($file in 'AssessmentText','ConsultantReview'){
            $source=Get-Content "$root/modules/$file.psm1" -Raw
            $source.Contains('Check whether the user needs SharePoint Plan 2 features.')|Should -BeTrue
            $source.Contains('A smaller plan depends on whether SharePoint Plan 2 features are needed.')|Should -BeTrue
        }
    }
    It 'rejects an invalid position during a real consultant projection' {
        $x=New-DisplayFixture $TestDrive
        $x.Run.Accounts[0].Slots.Clauses[1].Start++
        {Show-DisplayFixture $x (New-DisplayResolution $x @{Plan2Need='Yes'})}|Should -Throw '*Overlapping summary slots*'
    }
    It 'distinguishes historical and current phone boundaries including the leading space' {
        $current=' No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
        $previous=' No PSTN or Direct Routing calls were recorded during the period checked. Before switching, verify that no assigned telephone number or operational phone service depends on Teams.'
        (Get-Content "$root/modules/Helpers.psm1" -Raw).Contains($current)|Should -BeTrue
        Import-Module "$root/modules/Helpers.psm1" -DisableNameChecking
        $helpers=Get-Module Helpers
        $historic=git -C $root show 9007cf9:modules/Helpers.psm1 2>$null
        if($LASTEXITCODE -eq 0){ ($historic -join "`n").Contains($previous)|Should -BeTrue }
        elseif($env:LOA_AQ_MATRIX){throw 'Historical evidence unavailable'}
        foreach($note in $current,$previous){
            foreach($tail in '',' IMPORTANT: condition',' CAUTION: condition',' NOTE: condition',' Potential annual savings: 12'){
                $card=@{Text="Body$tail";Savings=10;Confidence='High'}
                & $helpers {param($c,$n) Add-LoaTeamsPhoneVerifyNote $c @{State='Quiet';Note=$n}} $card $note
                $card.Text|Should -BeExactly "Body$note$tail"
                Test-AdvisoryNoticePosition $card.Text $note|Should -BeTrue
                Test-AdvisoryNoticePosition "Body$($note.Trim())$tail" $note|Should -BeFalse
                Test-AdvisoryNoticePosition "Body$note stray$tail" $note|Should -BeFalse
            }
        }
    }
}
