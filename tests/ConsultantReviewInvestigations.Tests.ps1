BeforeAll {
    $root=Split-Path $PSScriptRoot
    Import-Module "$root/modules/Helpers.psm1" -DisableNameChecking -Force
    $review=Import-Module "$root/modules/ConsultantReview.psm1" -DisableNameChecking -Force -PassThru
    function New-MembershipRun {
        $key=[guid]::NewGuid().ToString('N')
        $run=@{RunKey=$key;QueueVersion=3;Schema=1;Stamp='20261101_105000';Profile='Standard'
            SourceGaps=@();PopulationComplete=$true;Attempted=3;Skipped=0;Failed=0;Settings=@{AssessmentTextMode='Reviewed';Period='D90'}
            Accounts=@();Safety=@{Version=1;Digest='A'*64;SourceDigest='B'*64;Proof=@()}}
        $subject=[guid]::NewGuid().ToString('N')
        foreach ($i in 1..3) {
            $id=[guid]::NewGuid().ToString('N')
            $f=@{RunKey=$key;AccountKey=$id;OccurrenceKey=[guid]::NewGuid().ToString('N');Position=1
                Producer='110-ComplianceGaps.ps1';Tag='CA_COMPLIANCE';Branch='CA_COMPLIANCE'
                DisplayOrdinal=1;DetailHash='D'*64;Confidence='Review';Winner=$true;CardHash='E'*64
                Reason='CaMembership';Dimension='General';SourceComplete=$false;Facts=@{}
                Financial=@{AccountKey=$id;Savings=0;ComplianceCost=76.92d;Tier=3;Priority=110}}
            $f.CaEvidence=@{Run=$key;AccountRef=$id;SubjectRef=$subject;Policy='P001';Alias='C001'
                SubjectType='Group';Operation='Membership';EvidenceState='Unverified';Direction='Exclude'
                Reason='DirectExclusion';Dimension='General';Scope='All';Path='Direct';RoleRef='Direct'
                Producer=$f.Producer;Tag=$f.Tag;Occurrence=1;Dependency='Coverage'}
            $run.Accounts+=@(@{AccountKey=$id;Row=$i;Findings=@($f);DisplayReady=$true;Status='Reviewed'
                SummaryHash='A'*64;RowHash='B'*64;ScopeGaps=@('EntraCAGeneral')})
            $run.Safety.Proof+=@(@{AccountKey=$id;RowHash='B'*64;PlanMatches=$true;StableTarget=$true
                PackageTags=@();ComplianceTags=@('CA_COMPLIANCE');Savings=0;Compliance=76.92d})
        }
        Protect-MembershipRun $run
        $run
    }
    function Protect-MembershipRun($Run) {
        & $review {param($m)
            $m.Safety.ProofHash=Get-ReviewProofHash $m.Safety
            $m.CaBinding=Get-ReviewCaBinding $m
        } $Run
    }
}

Describe 'R8 frozen investigations' {
    BeforeEach { $run=New-MembershipRun }
    It 'issues one read-only investigation with three individually bound questions' {
        $q=Get-LoaReviewQuestions $run
        $q.Investigations.Count | Should -Be 1
        $q.Investigations[0].Rows | Should -Be @(1,2,3)
        $q.Questions.Count | Should -Be 3
        @($q.Questions.QuestionKey|Sort-Object -Unique).Count | Should -Be 3
        $q.Questions.Rule | Should -Be @('CaMembership','CaMembership','CaMembership')
        $q.Questions.Row | Should -Be @(1,2,3)
        $q.Links.Count | Should -Be 3
        $q.Counts.Unlinked | Should -Be 0
        $q.Questions.QuestionKey | Should -Not -Contain $q.Investigations[0].Key
        foreach ($child in $q.Questions) {
            $child.Investigation | Should -BeExactly $q.Investigations[0].Key
            $child.Links.Count | Should -Be 1
            $child.Yes | Should -BeExactly 'Reconcile'
            $child.No | Should -BeExactly 'CheckDependencies'
        }
    }

    It 'rejects a private <_> copied into a report even when the investigation is held' -ForEach 'group','investigation','binding' {
        foreach ($a in $run.Accounts) { $a.DisplayIssue='NoLayout' }
        $group=(Get-LoaReviewQuestions $run).Investigations[0]
        $value=switch ($_) {
            group { $group.Code }
            investigation { $group.Key }
            binding { $run.CaBinding }
        }
        $file=Join-Path $TestDrive 'snippet.html'
        Set-Content -LiteralPath $file -Value "<strong>$value</strong>"
        $markers=@(& $review {param($m) Get-ReviewInvestigationMarker $m} $run)
        $markers | Should -Contain $value
        { & $review {param($p,$list) Assert-ReviewCleanFile $p $list} $file $markers } | Should -Throw '*Private marker*'
    }

    It 'blocks <_> at issue without relying on the comparison harness' -ForEach 'lost charge','offset charges','changed route' {
        $proof=$run.Safety.Proof
        switch ($_) {
            'lost charge' { $proof[0].Compliance=0 }
            'offset charges' { $proof[0].Compliance=0; $proof[1].Compliance=153.84d }
            'changed route' { $proof[0].ComplianceTags=@('RISK_CA_COMPLIANCE') }
        }
        { Get-LoaReviewQuestions $run } | Should -Throw '*safety evidence*'
        Protect-MembershipRun $run
        $queue=Get-LoaReviewQuestions $run
        $queue.Questions.Row | Should -Not -Contain 1
        if ($_ -eq 'offset charges') { $queue.Questions.Row | Should -Not -Contain 2 }
        $queue.Questions.Row | Should -Contain 3
    }

    It 'links both markers only for the same proven scoped exclusion' {
        foreach ($a in $run.Accounts) {
            $a.Findings[0].CaEvidence.Scope='Scoped'
            $a.ScopeGaps+='EntraCAScopedGeneral'
        }
        Protect-MembershipRun $run
        $q=Get-LoaReviewQuestions $run
        $q.Investigations.Count | Should -Be 1
        $q.Questions.Row | Should -Be @(1,2,3)
        $q.Unlinked.Count | Should -Be 0
        $q.Gaps.Count | Should -Be 0
        $run.Accounts[1].ScopeGaps=@('EntraCAGeneral')
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Row | Should -Be @(1,3)
        $q.Investigations[0].Held | Should -Be @(2)
        $q.Unlinked.Row | Should -Be 2
    }

    It 'retains a read-only investigation privately even when no question can be issued' {
        foreach ($a in $run.Accounts) { $a.DisplayIssue='NoLayout' }
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Count | Should -Be 0
        $q.Investigations.Count | Should -Be 1
        $q.Investigations[0].Held | Should -Be @(1,2,3)
        $q.Investigations[0].Children.Count | Should -Be 0
    }

    It 'rejects changes to the frozen <_>' -ForEach 'subject','policy','scope','account','occurrence','run','reason','version','card','position','direction','path','alias','state','operation','dimension' {
        $f=$run.Accounts[1].Findings[0]
        $p=$f.CaEvidence
        switch ($_) {
            subject {$p.SubjectRef=[guid]::NewGuid().ToString('N')}
            policy {$p.Policy='P002'}
            scope {$p.Scope='Scoped'}
            account {$p.AccountRef=$run.Accounts[2].AccountKey}
            occurrence {$f.OccurrenceKey=[guid]::NewGuid().ToString('N')}
            run {$p.Run=[guid]::NewGuid().ToString('N')}
            reason {$p.Dependency='GuestAccess'}
            version {$run.QueueVersion=2}
            card {$f.CardHash='0'*64}
            position {$p.Occurrence=2}
            direction {$p.Direction='Include'}
            path {$p.Path='Role'}
            alias {$p.Alias='C002'}
            state {$p.EvidenceState='Recovered'}
            operation {$p.Operation='Access'}
            dimension {$p.Dimension='Risk'}
        }
        { Get-LoaReviewQuestions $run } | Should -Throw
    }

    It 'keeps <_> out of the editable queue without affecting unrelated siblings' -ForEach 'unstable target','different plan','saving','unpriced','package','second uncertainty','other scoped','display missing','charge mismatch','unknown charge','unrelated finding' {
        $a=$run.Accounts[1]
        $f=$a.Findings[0]
        $proof=$run.Safety.Proof[1]
        switch ($_) {
            'unstable target' {$proof.StableTarget=$false}
            'different plan' {$proof.PlanMatches=$false}
            saving {$proof.Savings=1}
            unpriced {$f.Financial.ComplianceCost=$proof.Compliance=0;$proof.ComplianceTags=@()}
            package {$proof.PackageTags=@('other')}
            'second uncertainty' {$a.ScopeGaps+='EntraCARoles'}
            'other scoped' {$a.ScopeGaps+='EntraCAScopedGeneral'}
            'display missing' {$a.DisplayIssue='NoLayout'}
            'charge mismatch' {$proof.Compliance=0.01}
            'unknown charge' {$proof.ComplianceTags=@('other')}
            'unrelated finding' {
                $second=$f.Clone()
                $second.Remove('CaEvidence')
                $second.Reason='Unclassified'
                $second.Position=$second.DisplayOrdinal=2
                $second.OccurrenceKey=[guid]::NewGuid().ToString('N')
                $a.Findings+=@($second)
            }
        }
        Protect-MembershipRun $run
        $q=Get-LoaReviewQuestions $run
        $q.Questions.Row | Should -Be @(1,3)
        $q.Investigations[0].Rows | Should -Be @(1,2,3)
        $q.Investigations[0].Held | Should -Be @(2)
        $q.Investigations[0].Children | Should -Be $q.Questions.QuestionKey
        $q.Unlinked.Row | Should -Contain 2
    }
}

Describe 'R8 diagnostic disclosure' {
    BeforeAll {
        . "$PSScriptRoot/ConsultantReview/IndividualFixture.ps1"
        $notice='One enabled Conditional Access policy has an exclusion whose group membership could not be verified.'
        $log=Join-Path $TestDrive 'diagnostic.log'
        New-MembershipRun | ConvertTo-Json -Depth 20 | Set-Content "$TestDrive/manifest.json"
    }
    BeforeEach { Set-Content $log 'No private details.' }
    It 'detects a standalone <Token> in the <Channel>' -ForEach @(
        @{Token='P001';Channel='console'}
        @{Token='C003';Channel='console'}
        @{Token='P001-C001';Channel='console'}
        @{Token='P1234';Channel='log'}
        @{Token='C001';Channel='log'}
    ) {
        $messages=@($notice)
        if ($Channel -eq 'log') {Add-Content $log "Record ($Token)."}
        else { $messages+="Record ($Token)." }
        { Assert-IndividualDisclosure Membership Standard $messages $log $TestDrive } | Should -Throw '*disclosure*'
    }
    It 'accepts a lowercase Standard selector and ignores identifier fragments' {
        { Assert-IndividualDisclosure Membership standard @($notice,'prefix-C123-other','PC001') $log $TestDrive } | Should -Not -Throw
    }
    It 'still checks a lowercase membership request in Secure' {
        { Assert-IndividualDisclosure membership Secure $notice $log $TestDrive } | Should -Throw '*disclosure*'
    }
}

Describe 'R8 separate workbook decisions' {
    BeforeAll {
        Import-Module ImportExcel -RequiredVersion 7.8.10 -ErrorAction Stop
        Import-Module "$root/modules/ConsultantReviewWorkbook.psm1" -Force -ErrorAction Stop
        . "$PSScriptRoot/ConsultantReview/WorkbookFixture.ps1"
        # Change only the defined name text. Re-saving through the writer would
        # put the quotes back and conceal the spelling emitted by desktop Excel.
        function Set-TestFilter($File,$Tab,$Filter) {
            $zip=[IO.Compression.ZipFile]::Open($File,'Update')
            try {
                $part=$zip.GetEntry('xl/workbook.xml')
                $stream=$part.Open()
                try {
                    $xml=[xml]::new()
                    $xml.Load($stream)
                    $nodes=@($xml.SelectNodes("//*[local-name()='definedName']") |
                        Where-Object { $_.InnerText.StartsWith("'$Tab'!",[StringComparison]::Ordinal) })
                    $nodes.Count | Should -Be 1
                    $node=$nodes[0]
                    $node.InnerText=$Filter
                    $stream.SetLength(0)
                    $stream.Position=0
                    $xml.Save($stream)
                } finally { $stream.Dispose() }
            } finally { $zip.Dispose() }
        }

        function New-InvestigationBook([switch]$Hold,[switch]$HoldAll) {
            $r=New-MembershipRun
            if ($Hold) { $r.Accounts[1].DisplayIssue='NoLayout' }
            if ($HoldAll) { foreach ($a in $r.Accounts) { $a.DisplayIssue='NoLayout' } }
            $path=Join-Path $TestDrive ([guid]::NewGuid().ToString('N'))
            $archive=Join-Path $path 'public'
            $folder=Join-Path $path $r.RunKey
            $null=New-Item $archive -ItemType Directory
            & $review {param($p) New-LoaPrivateDirectory $p} $folder
            foreach($pair in (& $review { $script:required }).GetEnumerator()){
                Set-Content "$archive/M365_$($pair.Key)_$($r.Stamp).$($pair.Value)" 'Synthetic'
            }
            $rows=foreach($a in $r.Accounts){
                $a.Findings[0].DetailHash=Get-FixtureHash 'Unresolved group.'
                [pscustomobject]@{'Display Name'='Private canary';'User Principal Name'="sample$($a.Row)";'Assessment Details'='Unresolved group.'}
            }
            $rows|Export-Csv "$archive/M365_LicenseOptimization_$($r.Stamp).csv"
            Copy-Item $archive "$folder/archive" -Recurse
            $r.Files=& $review {param($p,$s) Get-ReviewArchiveInventory $p $s} $archive $r.Stamp
            $json=$r|ConvertTo-Json -Depth 20
            [IO.File]::WriteAllText("$folder/manifest.json",$json)
            [IO.File]::WriteAllText("$folder/manifest.sha256",(Get-FixtureHash $json))
            $binding=@{Folder=$folder;Archive=$archive;RunKey=$r.RunKey}
            $file=Export-LoaReviewWorkbook $binding 0 -WarningVariable notices -WarningAction SilentlyContinue
            @{Run=$binding;File=$file;Warnings=@($notices)}
        }
    }

    Context 'workbook filters at revision <Revision>' -ForEach @(@{Revision=0},@{Revision=1}) {
        BeforeAll {
            # Filter validation precedes the revision check. Read the pristine
            # workbook first so a bad filter cannot hide a stale revision.
            function Read-TestRevision($File,$Run,$Revision) {
                if ($Revision) {
                    [IO.File]::WriteAllBytes($File,(Export-LoaReviewWorkbook $Run $Revision -AsBytes))
                }
                Read-LoaReviewDecisions $File $Run $Revision
            }
        }

        It 'accepts the exact Investigations filter with and without quotes' {
            $b=New-InvestigationBook
            $original=Read-TestRevision $b.File $b.Run $Revision
            $original.Decisions.Count | Should -Be 3
            Set-TestFilter $b.File Investigations 'Investigations!$A$2:$G$3'
            $saved=Read-LoaReviewDecisions $b.File $b.Run $Revision
            $saved.Decisions.QuestionKey | Should -BeExactly $original.Decisions.QuestionKey
            $saved.Progress.Pending | Should -Be 3
        }

        It 'rejects a changed filter on <Tab> (<Filter>)' -ForEach @(
            @{Tab='Review queue';Filter='Review queue!$A$2:$R$5'}
            @{Tab='Affected findings';Filter='Affected findings!$A$2:$G$5'}
            @{Tab='Wording preview';Filter='Wording preview!$A$2:$F$5'}
            @{Tab='Collection gaps';Filter='Collection gaps!$A$2:$B$3'}
            # Try both the Investigations range and the host tab's own range.
            @{Tab='Affected findings';Filter='Investigations!$A$2:$G$3'}
            @{Tab='Affected findings';Filter='Investigations!$A$2:$G$5'}
            @{Tab='Investigations';Filter='Investigations!$A$2:$G$4'}
            @{Tab='Investigations';Filter='Investigations!$A$2:$H$3'}
            @{Tab='Investigations';Filter='Investigations!A2:G3'}
            @{Tab='Investigations';Filter='investigations!$A$2:$G$3'}
            @{Tab='Investigations';Filter=' Investigations!$A$2:$G$3'}
            @{Tab='Investigations';Filter='[1]Investigations!$A$2:$G$3'}
        ) {
            $held=$Tab -eq 'Collection gaps'
            $b=New-InvestigationBook -Hold:$held
            $original=Read-TestRevision $b.File $b.Run $Revision
            $original.Decisions.Count | Should -Be ($held ? 2 : 3)
            Set-TestFilter $b.File $Tab $Filter
            { Read-LoaReviewDecisions $b.File $b.Run $Revision } | Should -Throw '*Invalid filter reference*'
        }

        It 'rejects <Filter> when there is no Investigations sheet' -ForEach @(
            @{Filter='Investigations!$A$2:$G$3'}, @{Filter='Investigations!$A$2:$G$5'}
        ) {
            $run=New-WorkbookWitness $TestDrive
            $file=Export-LoaReviewWorkbook $run 0
            (Read-TestRevision $file $run $Revision).ParentRevision | Should -Be $Revision
            Set-TestFilter $file 'Affected findings' $Filter
            { Read-LoaReviewDecisions $file $run $Revision } | Should -Throw '*Invalid filter reference*'
        }
    }

    It 'retains a held-only investigation without issuing an empty workbook' {
        $b=New-InvestigationBook -HoldAll
        $b.File | Should -BeNullOrEmpty
        Test-Path "$($b.Run.Folder)/ConsultantReview.xlsx" | Should -BeFalse
        $b.Warnings.Count | Should -Be 1
        $b.Warnings[0].Message | Should -Match 'withheld.*remain open'
    }

    It 'shows the frozen total, opaque group code and held CSV row in the five-sheet workbook' {
        $b=New-InvestigationBook -Hold
        $b.Warnings.Count | Should -Be 1
        $b.Warnings[0].Message | Should -Match 'withheld.*remain open'
        Edit-WitnessBook $b.File {
            param($q,$links,$book)
            $book.Workbook.Worksheets.Count | Should -Be 5
            $group=$book.Workbook.Worksheets['Investigations']
            $group.Cells['D3'].Text | Should -BeExactly '3'
            $group.Cells['F3'].Text | Should -Match '^[0-9a-f]{32}$'
            $group.Cells['G4'].Text | Should -Match 'CSV 2'
            $q.Dimension.End.Row | Should -Be 4
        }
        (Read-LoaReviewDecisions $b.File $b.Run 0).Decisions.Count | Should -Be 2
        Edit-WitnessBook $b.File {param($q,$links,$book) $book.Workbook.Worksheets['Investigations'].Cells['G4'].Value='CSV 1'}
        { Read-LoaReviewDecisions $b.File $b.Run 0 } | Should -Throw
    }

    It 'records a conflict, an independent confirmation and a pending account without a parent answer' {
        $b=New-InvestigationBook
        Edit-WitnessBook $b.File {
            param($q,$links,$book)
            $group=$book.Workbook.Worksheets['Investigations']
            $group.Dimension.End.Row | Should -Be 3
            $group.Cells['B3'].Text | Should -Match 'P001'
            $group.Cells['C3'].Text | Should -Match 'C001'
            $group.Cells['D3'].Text | Should -BeExactly '3'
            $q.Cells['C3'].Text | Should -Match 'P001'
            $q.Cells['D4'].Text | Should -Match 'member'
            $q.Cells['C5'].Text | Should -Match 'C001'
            Set-WitnessAnswer $q 3 Yes
            Set-WitnessAnswer $q 4 No
            foreach($i in 3,4) { $q.Cells[$i,9].Value='Service record' }
        }
        $data=Read-LoaReviewDecisions $b.File $b.Run 0
        $data.Decisions.Count | Should -Be 3
        $data.Decisions.Effect | Should -Be @('Reconcile','CheckDependencies','Open')
        $data.Progress.Confirmed | Should -Be 2
        $data.Progress.Pending | Should -Be 1
        $data.Reconcile | Should -BeTrue
    }

    It 'rejects a <_> without accepting a change of scope' -ForEach 'parent verdict','new member','swapped key','parent key','different run','opinion','incomplete evidence' {
        $b=New-InvestigationBook
        $mode=$_
        $other=if ($mode -eq 'different run') { New-InvestigationBook }
        Edit-WitnessBook $b.File {
            param($q,$links,$book)
            $parent=$book.Workbook.Worksheets['Investigations']
            Set-WitnessAnswer $q 3 No
            $q.Cells['I3'].Value='Administrator'
            switch ($mode) {
                'parent verdict' {$parent.Cells['D3'].Value='No'}
                'new member' {$q.Cells['A6'].Value='Acct 4'}
                'parent key' {$q.Cells['P3'].Value=$parent.Cells['A3'].Text}
                'swapped key' {
                    $left=$q.Cells['P3'].Text
                    $q.Cells['P3'].Value=$q.Cells['P4'].Text
                    $q.Cells['P4'].Value=$left
                }
                opinion {$q.Cells['I3'].Value='Account owner'}
                'incomplete evidence' {$q.Cells['J3'].Value=''}
            }
        }
        $binding=if($other){$other.Run}else{$b.Run}
        { Read-LoaReviewDecisions $b.File $binding 0 } | Should -Throw
    }
}

Describe 'R8 capture boundary' {
    BeforeEach {
        $id=[guid]::NewGuid().ToString('N')
        $p=(New-MembershipRun).Accounts[0].Findings[0].CaEvidence
        $p.Run=$id
        $run=@{RunKey=$id;Index=@{};Producers=@($p.Producer)}
        $row=[pscustomobject]@{'User Principal Name'='seat';'Assessment Summary'='Review';'Assessment Details'='Original detail';'All Tags'='CA_COMPLIANCE'}
        $card=@{Tag='CA_COMPLIANCE';Confidence='Review';Priority=110;Tier=3;ComplianceCost=76.92d;Savings=0;Metadata=@{}}
        $source=@{Card=$card;Position=1;Producer=$p.Producer;CaDependency=$p;CaAccountRef=$p.AccountRef}
        $ctx=@{MissingDataSources=@('EntraCAGeneral')}
    }

    It 'persists a bounded exclusion witness even when no presentation slot can be used' {
        Add-LoaReviewOccurrence $run $row @($card) @($source) Reviewed $ctx @() $false
        $a=$run.Index.seat.Record
        $a.DisplayIssue | Should -BeExactly 'NoLayout'
        $f=$a.Findings[0]
        $f.Reason | Should -BeExactly 'CaMembership'
        $f.CaEvidence.SubjectRef | Should -BeExactly $p.SubjectRef
        $f.CaEvidence.AccountRef | Should -BeExactly $a.AccountKey
        $f.CaEvidence.Run | Should -BeExactly $id
    }

    It 'rejects a guest producer even if all other evidence impersonates the permitted coverage finding' {
        $p.Producer=$source.Producer='125-GuestReview.ps1'
        $run.Producers=@($p.Producer)
        Add-LoaReviewOccurrence $run $row @($card) @($source) Reviewed $ctx @() $false
        $f=$run.Index.seat.Record.Findings[0]
        $f.Producer | Should -BeExactly $p.Producer
        $f.Tag | Should -BeExactly 'CA_COMPLIANCE'
        $f.Reason | Should -BeExactly 'Unclassified'
        $f.CaEvidence | Should -BeNullOrEmpty
    }

    It 'keeps a fully matched guest <_> witness out of membership decisions' -ForEach 'DirectInclusion','DirectExclusion','RoleExclusion' {
        $p.Producer=$source.Producer='125-GuestReview.ps1'
        $run.Producers=@($p.Producer)
        $p.Tag=$card.Tag=$row.'All Tags'='GUEST_REVIEW'
        $p.Dependency='GuestAccess'
        $card.Priority=125
        $p.Reason=$_
        if ($_ -eq 'DirectInclusion') { $p.Direction='Include' }
        if ($_ -eq 'RoleExclusion') {
            $p.Path='Role'
            $p.RoleRef=[guid]::NewGuid().ToString('N')
        }
        # Challenge the eligibility rule even with a positive charge and no saving.
        Add-LoaReviewOccurrence $run $row @($card) @($source) Reviewed $ctx @() $false
        $f=$run.Index.seat.Record.Findings[0]
        $f.Producer | Should -BeExactly $p.Producer
        $f.Tag | Should -BeExactly 'GUEST_REVIEW'
        $f.Reason | Should -BeExactly 'Unclassified'
        $f.CaEvidence | Should -BeNullOrEmpty
    }

    It 'never offers a <_> as an editable membership decision' -ForEach 'risk','role','combined','guest','premium','unpriced','inclusion','access check','untraceable source','other account','other run' {
        switch ($_) {
            risk {$p.Dimension='ScopedRisk'}
            role {$p.Path='Role'}
            combined {$p.Tag='CA_MDO_COMBINED'}
            guest {$p.Producer='125-GuestReview.ps1'}
            premium {$p.Producer='025-NonHumanPremium.ps1'}
            unpriced {$card.ComplianceCost=0}
            inclusion {$p.Direction='Include'}
            'access check' {$p.Operation='Access'}
            'untraceable source' {$source.Remove('CaDependency')}
            'other account' {$p.AccountRef=[guid]::NewGuid().ToString('N')}
            'other run' {$p.Run=[guid]::NewGuid().ToString('N')}
        }
        Add-LoaReviewOccurrence $run $row @($card) @($source) Reviewed $ctx @() $false
        $a=$run.Index.seat.Record
        $a.Findings[0].Reason | Should -BeExactly 'Unclassified'
        $a.Findings[0].CaEvidence | Should -BeNullOrEmpty
    }
}

Describe 'R8 publication boundary' {
    BeforeEach { $run=New-MembershipRun }
    It 'qualifies only the verified membership in both customer text fields' {
        $base='The audit could not confirm whether a group excludes this account from Conditional Access. The estimated cost is provisional. The policy owner can confirm scope while keeping protection in place.'
        foreach ($text in $base,("Conditional Access may require Entra ID P1. "+$base+' Estimated annual coverage cost is provisional.')) {
            $line=& $review {param($f,$s) Format-ReviewClause $f No $s} $run.Accounts[0].Findings[0] $text
            $line | Should -Match 'not a member of the excluded group'
            $line | Should -Match 'keeping protection in place'
            $line | Should -Match 'estimated cost is provisional'
            $line | Should -Not -Match 'could not confirm|policy applies|P001|C001'
        }
    }
    It 'withholds a malformed <_> before issuing an answer' -ForEach 'detail','summary','missing instruction','repeated instruction','owner' {
        $action='The policy owner can confirm scope while keeping protection in place.'
        $text="The audit could not confirm whether a group excludes this account from Conditional Access. The estimated cost is provisional. $action"
        $detail=$summary=$text
        $owners=@{0=1}
        switch ($_) {
            detail {$detail='Unknown.'}
            summary {$summary='Unknown.'}
            'missing instruction' {$summary=$text.Replace($action,'')}
            'repeated instruction' {$detail+=" $action"}
            owner {$owners=@{}}
        }
        $layout=@{Parts=@($summary);Owners=$owners;Supporting=-1}
        $row=@{'Assessment Summary'=$summary;'Assessment Details'=$detail}
        { & $review {param($a,$r,$l) New-ReviewSlots $a $r $l} $run.Accounts[0] $row $layout } | Should -Throw
    }
    It 'rejects a conflicting answer, missing clause or duplicated clause' {
        $f=$run.Accounts[0].Findings[0]
        $clause='The audit could not confirm whether a group excludes this account from Conditional Access.'
        { & $review {param($f,$s) Format-ReviewClause $f Yes $s} $f $clause } | Should -Throw
        { & $review {param($f) Format-ReviewClause $f No 'Unrelated.'} $f } | Should -Throw
        { & $review {param($f,$s) Format-ReviewClause $f No $s} $f "$clause $clause" } | Should -Throw
    }
}
