BeforeAll {
    Import-Module "$PSScriptRoot/../modules/ConsultantReview.psm1" -DisableNameChecking -Force
    $module=Get-Module ConsultantReview
    . "$PSScriptRoot/AdvisoryQuality/Population.ps1"
    function Copy-PlanData($Object) {
        ConvertTo-Json -InputObject $Object -Depth 60 -Compress -WarningAction Stop |
            ConvertFrom-Json -AsHashtable -DateKind String -Depth 70
    }
    function Read-TestLedger($Case,$Report) {
        & $module { param($c,$p) New-ReviewSafetyLedger $c.Snapshot $c.Run.Accounts $c.Rows $p } $Case $Report
    }
    function New-DisclosureWitness([string]$State='Eligible') {
        $case=New-AdvisoryPopulation $State
        $case.Snapshot.Public=@{TrialNotice='Trial value.';RightSizingNote='Alternative only.'}
        $case.Published=Copy-PlanData $case.Plan
        $case.Published.TrialNotice=$case.Snapshot.Public.TrialNotice
        $case.Published.TargetLicense.ReviewNote=$case.Snapshot.Public.RightSizingNote
        $case
    }
}
Describe 'Trusted disclosures in the capture projection' {
    It 'projects a single <_> notice for one target without inventing the other' -ForEach 'Trial','Sizing' {
        $c=New-DisclosureWitness
        foreach ($p in $c.Plan,$c.Published) { $p.TargetLicense.Users=@($p.TargetLicense.Users[18]) }
        if ($_ -eq 'Trial') {
            $c.Snapshot.Public.Remove('RightSizingNote')
            $c.Published.TargetLicense.Remove('ReviewNote')
        } else {
            $c.Snapshot.Public.Remove('TrialNotice')
            $c.Published.Remove('TrialNotice')
        }
        $result=Read-TestLedger $c $c.Published
        $result.Proof.PlanMatches|Should -Not -Contain $false
        $result.Proof[18].StableTarget|Should -BeTrue
    }
    It 'retains the independent <_> hold when both disclosures match' -ForEach 'package','population','alternative','savings','charge','target' {
        $c=New-DisclosureWitness
        $a=$c.Run.Accounts[18]
        switch ($_) {
            package { foreach($p in $c.Plan,$c.Published) { $p.Phases[0].Packages[0].Users+=@(@{UPN='person19'}) } }
            population { $c.Run.PopulationComplete=$false }
            alternative {
                $other=Copy-PlanData $a.Findings[0]
                $other.Tag=$other.Branch='OTHER'
                $other.Reason='Unclassified'
                $other.Producer='Synthetic'
                $other.OccurrenceKey='f'*32
                $other.DisplayOrdinal=$other.Position=2
                $other.Winner=$false
                $a.Findings+=@($other)
            }
            savings { $c.Rows[18].'Estimated Annual Savings (EUR)'=1 }
            charge { $c.Rows[18].'Estimated Compliance Cost (EUR)'=1 }
            target { foreach($p in $c.Plan,$c.Published) { $p.TargetLicense.Users[18].TargetBaseSku='E1' } }
        }
        $c.Run.Safety=Read-TestLedger $c $c.Published
        $c.Run.Safety.Proof[18].PlanMatches|Should -BeTrue
        $q=Get-LoaReviewQuestions $c.Run
        $q.HeldRows|Should -Contain 19
        $q.Counts.Questions|Should -Be 0
    }
    It 'allows only the eligible question with both disclosures and a <_> target' -ForEach 'Held','Eligible' {
        $c=New-DisclosureWitness $_
        $old=Read-TestLedger $c $c.Published
        $old.Proof.Count|Should -Be 20
        $old.Proof.PlanMatches|Should -Not -Contain $false
        $old.SourceDigest|Should -BeExactly $c.Run.Safety.SourceDigest
        $c.Plan.Contains('TrialNotice')|Should -BeFalse
        $c.Plan.TargetLicense.Contains('ReviewNote')|Should -BeFalse
        $c.Run.Safety=$old
        $q=Get-LoaReviewQuestions $c.Run
        $q.Counts.Questions|Should -Be ([int]($_ -eq 'Eligible'))
        $q.Counts.UnsupportedFindings|Should -Be (28-$q.Counts.Questions)
        $q.HeldRows.Count|Should -Be ([int]($_ -eq 'Held'))
        # Same published bytes and same synthetic identities. Withhold the public evidence only.
        $c.Snapshot.Public=@{}
        $held=Read-TestLedger $c $c.Published
        $held.Proof.PlanMatches|Should -Not -Contain $true
        $held.SourceDigest|Should -BeExactly $old.SourceDigest
        $held.Digest|Should -BeExactly $old.Digest
        $held.ProofHash|Should -Not -BeExactly $old.ProofHash
        foreach($ledger in $old,$held) {
            $check=& $module {param($x) Get-ReviewCanonicalHash @($x.Digest,$x.SourceDigest,$x.Proof)} $ledger
            $ledger.ProofHash|Should -BeExactly $check
        }
        $c.Run.Safety=$held
        (Get-LoaReviewQuestions $c.Run).Counts.Questions|Should -Be 0
        [array]::Reverse($held.Proof)
        { Get-LoaReviewQuestions $c.Run }|Should -Throw '*safety evidence*'
    }
    It 'keeps <_> visible to the comparison' -ForEach @(
        'cent','offset','member','route','prerequisite','extra','missing trial','missing sizing','moved','swapped',
        'changed','wrong report type','wrong public type','false public','injected trial','injected sizing',
        'contradictory trial','contradictory sizing','untrusted source','altered assessed identity'
    ) {
        $fault=$_
        $c=New-DisclosureWitness
        $p=$c.Published
        $pkg=$p.Phases[0].Packages
        switch ($fault) {
            cent { $p.Totals.SavingsEUR+=0.01 }
            offset { $pkg[0].SavingsEUR+=0.01; $pkg[1].SavingsEUR-=0.01 }
            member { $pkg[0].Users[0].UPN='other' }
            route { $pkg[0].Tags[0]='OTHER' }
            prerequisite { $pkg[0].Prerequisites=@('new dependency') }
            extra { $p.Untrusted='extra' }
            'missing trial' { $p.Remove('TrialNotice') }
            'missing sizing' { $p.TargetLicense.Remove('ReviewNote') }
            moved { $pkg[0].TrialNotice=$p.TrialNotice; $p.Remove('TrialNotice') }
            swapped { $p.TrialNotice,$p.TargetLicense.ReviewNote=$p.TargetLicense.ReviewNote,$p.TrialNotice }
            changed { $p.TargetLicense.ReviewNote+=' changed' }
            'wrong report type' { $p.TrialNotice=@($p.TrialNotice) }
            'wrong public type' { $p.TrialNotice=$c.Snapshot.Public.TrialNotice=42 }
            'false public' { $c.Snapshot.Public.RightSizingNote=$false; $p.TargetLicense.Remove('ReviewNote') }
            'injected trial' { $c.Snapshot.Public.TrialNotice='' }
            'injected sizing' { $c.Snapshot.Public.RightSizingNote='' }
            'contradictory trial' { $c.Plan.TrialNotice='Different' }
            'contradictory sizing' { $c.Plan.TargetLicense.ReviewNote='Different' }
            'untrusted source' { $c.Plan.TrialNotice=$p.TrialNotice; $c.Snapshot.Public.Remove('TrialNotice') }
            'altered assessed identity' { $p.TargetLicense.Users[0].UPN='' }
        }
        $bad=Read-TestLedger $c $p
        $bad.Proof.Count|Should -Be 20
        $bad.Proof.PlanMatches|Should -Not -Contain $true
    }
    It 'omits a sizing note without applicable users in <_>' -ForEach 'missing','empty' {
        $c=New-DisclosureWitness
        foreach($p in $c.Plan,$c.Published) {
            if ($_ -eq 'missing') { $p.TargetLicense.Remove('Users') }
            else { $p.TargetLicense.Users=@() }
        }
        (Read-TestLedger $c $c.Published).Proof.PlanMatches|Should -Not -Contain $true
        $c.Published.TargetLicense.Remove('ReviewNote')
        $r=Read-TestLedger $c $c.Published
        $r.Proof.PlanMatches|Should -Not -Contain $false
        $r.Proof.StableTarget|Should -Not -Contain $true
    }
    It 'preserves empty notices, display names and the original non-assessed identity mask' {
        $c=New-DisclosureWitness
        $c.Snapshot.Public=@{TrialNotice='';RightSizingNote=''}
        $c.Plan.TargetLicense.Users[0].Population='Excluded'
        $p=Copy-PlanData $c.Plan
        $p.TargetLicense.LicenseNames=@{E3='Example edition'}
        $p.TargetLicense.Users[0].UPN=''
        (Read-TestLedger $c $p).Proof.PlanMatches|Should -Not -Contain $false
        $p.TargetLicense.Users[0].UPN='visible'
        (Read-TestLedger $c $p).Proof.PlanMatches|Should -Not -Contain $true
    }
}
