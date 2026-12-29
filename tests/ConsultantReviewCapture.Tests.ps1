using module ../modules/Classes.psm1
BeforeAll {
    $repo=Split-Path $PSScriptRoot
    foreach($name in 'Helpers','ScenarioEngine','OutputWriter'){
        Import-Module "$repo/modules/$name.psm1" -Force -DisableNameChecking
    }
    function New-CapturePair {
        $script:seat=[UserContext]::new()
        $seat.CaScopeEvidence=@{General='Unknown'}
        $script:sources=[Collections.Generic.List[object]]::new()
        $defs=foreach($name in '101-One.ps1','102-Two.ps1'){
            @{Tag='MAIN';Category='Control';Confidence='High';Tier=2;Priority=8;_SourceFile=$name
              Evaluate={ $r=[Recommendation]::new();$r.Tag='SECOND';$r.Text='Same';$r.Metadata.Secret='private-canary';$r }}
        }
        $defs[1].Evaluate={ $r=[Recommendation]::new();$r.Tag='SECOND';$r.Text='Same';$r.Metadata.CaScopeNote='Scope unknown.';$r }
        $script:items=@(Invoke-Scenarios $defs $seat -ReviewTrace $sources)
    }
}
Describe 'Independent producer trace' {
    It 'keeps secondary occurrences and the real tie winner distinct' {
        New-CapturePair
        $sources.Count|Should -Be 2
        $sources.Producer -join ','|Should -BeExactly '101-One.ps1,102-Two.ps1'
        $sources.Position -join ','|Should -Be '1,2'
        [object]::ReferenceEquals((Get-WinningRecommendation $items),$sources[0].Card)|Should -BeTrue
        [object]::ReferenceEquals($items[1],$sources[1].Card)|Should -BeTrue
    }
    It 'retains a late scope recheck through the same object' {
        New-CapturePair
        $sources[0].Card.Confidence|Should -Be High
        $sources[1].Card.Confidence|Should -Be Review
        $sources[1].Card.Text|Should -Match 'Scope unknown'
    }
}

Describe 'Private capture' {
    BeforeAll {
        Import-Module "$repo/modules/ConsultantReview.psm1" -Force -DisableNameChecking -ErrorAction Stop
        Import-Module ImportExcel -DisableNameChecking -ErrorAction Stop
        $inventory=@(Import-Scenarios "$repo/scenarios")
        $stamp='20261220_100000'
        function New-TestRun {
            New-LoaReviewRun -ScriptRoot $repo -RunStamp $stamp -Settings @{OutputProfile='Standard';Period='D90';WordStyle='Classic';Secret='private-canary'}
        }
        function Add-TestRow($Name,$Status='Reviewed'){
            $row=[pscustomobject]@{'User Principal Name'=$Name;'All Tags'='SECOND; SECOND';'Assessment Summary'='Final';'Assessment Details'='First | Second'}
            Add-LoaReviewOccurrence $run $row $items $sources $Status
            $row
        }
        function Save-TestRun {
            Complete-LoaReviewRun -Run $run -Root $privateRoot -Archive $archive -Rows $rows -Scenarios $defs @counts
        }
    }
    BeforeEach {
        New-CapturePair
        $run=New-TestRun
        $defs=$inventory.Clone()
        $sources[0].Producer=$defs[0]._SourceFile
        $sources[1].Producer=$defs[1]._SourceFile
        $archive=Join-Path $TestDrive ('archive-'+$run.RunKey)
        $privateRoot=Join-Path $TestDrive ('private-'+$run.RunKey)
        $null=New-Item $archive -ItemType Directory
        $z=Add-TestRow 'z-private-canary'
        $a=Add-TestRow 'a-private-canary'
        $rows=@($a,$z)
        $counts=@{Attempted=4;Skipped=1;Failed=1;ScenarioErrors=0;DisplayMode='Reviewed'}
        $csv=Export-LicenseOptimizationCsv $rows $archive $stamp 6>$null
        foreach($type in 'SkuInventory.csv','ExecutiveSummary.csv','OptimizationSummary.txt','OptimizationHeatmap.html','RemediationPlan.html','LicenseAssessment.xlsx','AssessmentReport.docx','RemediationProposal.docx'){
            $kind,$ext=$type.Split('.')
            Set-Content "$archive/M365_${kind}_$stamp.$ext" 'fixture'
        }
    }
    It 'classifies Secure deliverables during finalization (<case>)' -ForEach @(
        @{case='missing';expected='MissingReport'}
        @{case='missing folder';expected='MissingReport'}
        @{case='missing with extras';expected='MissingReport'}
        @{case='wrong stamp';expected='DifferentStamp'}
        @{case='extra';expected=''}
    ) {
        $run.Profile='Secure'
        $reports=Join-Path $TestDrive ('reports-'+$run.RunKey)
        $null=New-Item $reports -ItemType Directory
        Copy-Item "$archive/*.html" -Destination $reports
        if ($case -eq 'wrong stamp') {
            Set-Content "$reports/M365_LicenseAssessment_20261221_000001.xlsx" 'fixture'
        } elseif ($case -eq 'extra') {
            Copy-Item "$archive/*.xlsx" -Destination $reports
            Set-Content "$reports/private-canary.txt" 'fixture'
        }
        if ($case -eq 'missing folder') {
            $reports=Join-Path $reports 'private-canary'
        } elseif ($case -eq 'missing with extras') {
            Set-Content "$reports/private-canary.txt" 'fixture'
            Set-Content "$reports/other.txt" 'fixture'
        }
        $failure=try {
            Complete-LoaReviewRun -Run $run -Root $privateRoot -Archive $archive -Rows $rows -Scenarios $defs @counts `
                -Snapshot @{Present=$true} -Deliverables $reports
        } catch { $_.Exception }
        if ($expected) {
            $failure.Data['ReviewFailure'] | Should -BeExactly $expected
        } else {
            $failure.Message | Should -BeExactly 'Incomplete Secure audit.'
        }
        $failure.Message | Should -Not -Match 'private-canary|M365_|[\\/]'
        Test-Path -LiteralPath $privateRoot | Should -BeFalse
    }
    It 'refuses invalid workbook input (<case>) and distinguishes an absent file from a different stamp' -ForEach @(
        @{case='missing';expected='MissingReport'}
        @{case='other-run';expected='MissingReport'}
        @{case='different-stamp';expected='DifferentStamp'}
        @{case='unrelated';expected='MissingReport'}
        @{case='renamed';expected='MissingReport'}
    ) {
        $path=Join-Path $archive "M365_LicenseAssessment_$stamp.xlsx"
        Remove-Item -LiteralPath $path
        if ($case -eq 'different-stamp') { Set-Content "$archive/M365_LicenseAssessment_20261221_000001.xlsx" 'private-canary' }
        if ($case -eq 'renamed') { Set-Content "$archive/M365_LicenseAssessment_private-canary.xlsx" 'private-canary' }
        if ($case -eq 'other-run') { Set-Content "$archive/M365_LicenseAssessment_20261219_120000.xlsx" 'older' }
        if ($case -eq 'unrelated') { Set-Content "$archive/M365_LicenseAssessment_copy_20261221_000001.xlsx" 'copy' }
        $failure=try {
            if ($case -eq 'other-run') { Save-TestRun }
            else {
                & (Get-Module ConsultantReview) { param($path,$ts)
                    Get-ReviewArchiveInventory $path $ts -Secure -Deliverables $path
                } $archive $stamp
            }
        } catch { $_.Exception }
        $failure.Data['ReviewFailure'] | Should -BeExactly $expected
        $failure.Message | Should -Not -Match 'private-canary|M365_|[\\/]'
        Test-Path -LiteralPath $privateRoot | Should -BeFalse
    }
    It 'maps sorted rows by identity, covers gaps, and saves only allowed facts privately' {
        $saved=Save-TestRun
        $m=Get-Content "$saved/manifest.json" -Raw | ConvertFrom-Json
        $m.Schema|Should -Be 1
        $m.Profile|Should -BeExactly Standard
        $m.RunKey|Should -BeExactly $run.RunKey
        $m.Code.'modules/ScenarioEngine.psm1'|Should -Be (Get-FileHash "$repo/modules/ScenarioEngine.psm1").Hash
        $m.Failed|Should -Be 1
        $m.Skipped|Should -Be 1
        $m.PopulationComplete|Should -BeFalse
        $m.Accounts.Count|Should -Be 2
        $first=$m.Accounts[0]
        $first.Row|Should -Be 1
        $first.RowHash|Should -Match '^[A-F0-9]{64}$'
        $first.AccountKey|Should -Not -Be $m.Accounts[1].AccountKey
        $first.Findings.Position -join ','|Should -Be '1,2'
        $first.Findings.DisplayOrdinal -join ','|Should -Be '1,2'
        $first.Findings.Winner -join ','|Should -Be 'True,False'
        $first.Findings.Confidence -join ','|Should -Be 'High,Review'
        $first.Findings[0].OccurrenceKey|Should -Not -Be $first.Findings[1].OccurrenceKey
        $first.Findings[1].DetailHash|Should -BeExactly ([Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes('Second'))))
        (Get-Content "$saved/manifest.json" -Raw)|Should -Not -Match 'private-canary|User Principal Name|Metadata'
        if($IsWindows){(Get-Acl $saved).AreAccessRulesProtected|Should -BeTrue}
        Test-Path "$archive/manifest.json"|Should -BeFalse
    }
    It 'classifies only verified report exclusions for <CaseName>' -ForEach @(
        'mixed','deleted','apps','unknown','restored','duplicate','missingCount','missingFeed','unread','concealed',
        'outsideApps','outsideActive','disjoint','padded','mismatch','unknownSkip','failed','emptyApps','badFlag','otherDirectory','missingColumn','partialLookup','missingRaw'
    ).ForEach({@{CaseName=$_}}) {
        $keys=@('a-private-canary','z-private-canary')
        $dir=@{AllUPNs=$keys;TotalUserCount=2;LkpUserObj=@{}}
        foreach($key in $keys){$dir.LkpUserObj[$key]=[pscustomobject]@{}}
        $active=@{'A-private-canary'=[pscustomobject]@{};'old@sample'=[pscustomobject]@{'Is Deleted'='Yes'}}
        $apps=@{'z-private-canary'=[pscustomobject]@{};'OLD@sample'=[pscustomobject]@{};'other@sample'=[pscustomobject]@{}}
        $load=@{activeUserDetail=$true;m365AppDetail=$true}
        $counts.Failed=0
        $counts.Skipped=2
        $counts.Inventory=$dir
        $counts.TenantContext=@{Lookups=@{ActiveUser=$active;M365App=$apps}}
        switch($CaseName){
            deleted { $apps.Remove('other@sample');$active['old@sample'].'Is Deleted'='True';$counts.Skipped=1 }
            apps { $active.Remove('old@sample');$apps.Remove('OLD@sample');$counts.Skipped=1 }
            unknown { $counts.Remove('Inventory') }
            restored { $dir.AllUPNs+='old@sample';$dir.TotalUserCount++;$dir.LkpUserObj['old@sample']=[pscustomobject]@{} }
            duplicate { $dir.TotalUserCount++ }
            missingCount { $dir.Remove('TotalUserCount') }
            missingFeed { $load.Remove('activeUserDetail') }
            unread { $load.m365AppDetail=$false }
            concealed { $apps.Remove('other@sample');$apps['masked']=[pscustomobject]@{} }
            outsideApps { $apps.Remove('z-private-canary') }
            outsideActive { $active.Remove('A-private-canary') }
            disjoint { $apps.Remove('z-private-canary');$active.Remove('A-private-canary') }
            padded { $apps.Remove('other@sample');$apps[' z-private-canary ']=[pscustomobject]@{} }
            mismatch { $dir.AllUPNs=@($keys[0],$keys[0]) }
            unknownSkip { $counts.Skipped++ }
            failed { $counts.Failed=1 }
            emptyApps { $apps.Clear();$counts.Skipped=1 }
            badFlag { $load.activeUserDetail='False' }
            otherDirectory { $dir.LkpUserObj.Remove($keys[0]);$dir.LkpUserObj['other@sample']=[pscustomobject]@{};$dir.AllUPNs=@($keys[1],'other@sample') }
        }
        $counts.UsageReports=@{ReportLoadStatus=$load}
        foreach($source in 'activeUser','m365App'){
            $feed=$counts.TenantContext.Lookups[$source]
            $counts.UsageReports[$source+'Detail']=@($feed.Keys | ForEach-Object { [pscustomobject]@{'User Principal Name'=$_} })
        }
        switch($CaseName){
            missingColumn { $apps.Clear();$counts.Skipped=1;$counts.UsageReports.m365AppDetail=@([pscustomobject]@{Other='private-canary'}) }
            partialLookup { $counts.UsageReports.activeUserDetail+=@([pscustomobject]@{'User Principal Name'='lost@sample'}) }
            missingRaw { $counts.UsageReports.Remove('activeUserDetail') }
        }
        $counts.Attempted=2+$counts.Skipped+$counts.Failed
        $saved=Save-TestRun
        $raw=Get-Content "$saved/manifest.json" -Raw
        $raw|Should -Not -Match 'private-canary|@sample|masked'
        $m=$raw|ConvertFrom-Json -AsHashtable
        $ok=$CaseName -in 'mixed','deleted','apps','emptyApps','outsideApps','outsideActive'
        $m.PopulationComplete|Should -Be $ok
        $m.Contains('Exclusions')|Should -Be $ok
        if($ok){
            $m.Exclusions.Deleted|Should -Be ([int]($CaseName -ne 'apps'))
            $m.Exclusions.ReportOnly|Should -Be ([int]($CaseName -in 'mixed','apps','outsideApps','outsideActive'))
            $m.Exclusions.Directory|Should -Be 2
        }
    }
    It 'never merges two runs with identical timestamps' {
        $first=Save-TestRun
        $key=$run.RunKey
        $run=New-TestRun
        $rows=@((Add-TestRow 'a-private-canary'),(Add-TestRow 'z-private-canary'))
        $second=Save-TestRun
        $one=Get-Content "$first/manifest.json" -Raw | ConvertFrom-Json
        $two=Get-Content "$second/manifest.json" -Raw | ConvertFrom-Json
        $two.RunKey | Should -Not -Be $one.RunKey
        foreach ($id in $two.Accounts.AccountKey) { $one.Accounts.AccountKey | Should -Not -Contain $id }
        $second|Should -Not -Be $first
        {Assert-LoaReviewArchive $second $archive $key}|Should -Throw
        Assert-LoaReviewArchive $first $archive $key
    }
    It 'rejects drift in <_>' -ForEach @('LicenseOptimization','SkuInventory','ExecutiveSummary','OptimizationSummary','RemediationPlan','OptimizationHeatmap','AssessmentReport','RemediationProposal','LicenseAssessment','LicenseGroups','ServicePlanDetail','CopilotTrend'){
        $kind=$_
        $saved=Save-TestRun
        Assert-LoaReviewArchive $saved $archive $run.RunKey
        $path=(Get-ChildItem "$archive/M365_${kind}_*").FullName
        if(!$path){ $path="$archive/M365_${kind}_$stamp.csv" }
        Add-Content $path 'drift'
        {Assert-LoaReviewArchive $saved $archive $run.RunKey}|Should -Throw
    }
    It 'withholds a record on <_>' -ForEach @('empty','legacy','missing','population','scenario','wrongrow','producer','trace','duplicate','header','missing archive'){
        switch($_){
            empty { $rows=@() }
            legacy { $counts.DisplayMode='Legacy' }
            missing { $defs=$defs[1..($defs.Count-1)] }
            population { $counts.Attempted++ }
            scenario { $counts.ScenarioErrors=1 }
            wrongrow { [array]::Reverse($rows) }
            producer { $defs[0]=$defs[1] }
            trace { $run.Invalid=$true }
            duplicate { $rows=@($z,$z) }
            header { Add-Content $csv 'surplus' }
            'missing archive' { Remove-Item -LiteralPath $csv }
        }
        {Save-TestRun}|Should -Throw
        Test-Path $privateRoot|Should -BeFalse
    }
    It 'marks an unsupported <_> row ineligible' -ForEach @('Legacy','Failed','Partial') {
        $run=New-TestRun
        $rows=@((Add-TestRow 'a-private-canary' $_),(Add-TestRow 'z-private-canary'))
        $saved=Save-TestRun
        $m=Get-Content "$saved/manifest.json" -Raw|ConvertFrom-Json
        $m.Accounts[0].DisplayReady|Should -BeFalse
        $m.Accounts[1].DisplayReady|Should -BeTrue
    }
    It 'disallows a single blank display slot' -Tag Regression {
        $row=[pscustomobject]@{'User Principal Name'='blank';'All Tags'='SECOND; SECOND';'Assessment Summary'='Final';'Assessment Details'='First | '}
        Add-LoaReviewOccurrence $run $row $items $sources Reviewed
        $run.Index.blank.Record.DisplayReady | Should -BeFalse
    }
    It 'rejects a Secure profile even on direct initialization' -Tag Regression {
        { New-LoaReviewRun $repo $stamp @{OutputProfile='Secure'} } | Should -Throw '*Standard*'
    }
    It 'refuses a mismatched recommendation reference' {
        [array]::Reverse($items)
        {Add-TestRow 'new'}|Should -Throw
    }
    It 'preserves empty findings and a multiline export without inventing a question' {
        $run=New-TestRun
        $blank=[pscustomobject]@{'User Principal Name'='b';'All Tags'='';'Assessment Summary'=[string]::Join([Environment]::NewLine,'one','two');'Assessment Details'=''}
        Add-LoaReviewOccurrence $run $blank $null @() NoFinding
        $rows=@($blank,(Add-TestRow 'z'))
        $null=Export-LicenseOptimizationCsv $rows $archive $stamp
        $saved=Save-TestRun
        $m=Get-Content "$saved/manifest.json" -Raw |ConvertFrom-Json
        $m.Accounts[0].Findings.Count|Should -Be 0
        $m.Accounts[0].DisplayReady|Should -BeFalse
    }
    It 'rejects a producer that emits the identical object twice' {
        $items[1]=$items[0]
        $sources[1].Card=$items[0]
        { Add-TestRow 'ambiguous' }|Should -Throw
    }
    It 'detects display edits after capture even if the CSV subsequently matches them' {
        $z.'Assessment Summary'='Later'
        $null=Export-LicenseOptimizationCsv $rows $archive $stamp
        { Save-TestRun } | Should -Throw
    }
    It 'rejects reuse and changes to a private record' {
        $saved=Save-TestRun
        {Save-TestRun}|Should -Throw
        Add-Content "$saved/manifest.json" ' '
        { Assert-LoaReviewArchive $saved $archive $run.RunKey } | Should -Throw
    }
    It 'refuses a stale file before a second capture' {
        {New-LoaReviewRun -ScriptRoot $repo -RunStamp $stamp -Settings @{OutputProfile='Standard'} -Archive $archive}|Should -Throw '*predates*'
    }
    It 'detects removal of a present optional file' -ForEach @('LicenseGroups','ServicePlanDetail','CopilotTrend') {
        $path="$archive/M365_$($_)_$stamp.csv"
        Set-Content $path 'present'
        $saved=Save-TestRun
        Assert-LoaReviewArchive $saved $archive $run.RunKey
        Remove-Item -LiteralPath $path
        {Assert-LoaReviewArchive $saved $archive $run.RunKey}|Should -Throw
    }
    It 'refuses an alias to the public directory' {
        $junction=Join-Path $TestDrive ('redirect-'+$run.RunKey)
        $null=New-Item $junction -ItemType Junction -Target $archive -ErrorAction Stop
        try { {Assert-LoaReviewRoot "$junction/other" $archive}|Should -Throw }
        finally { [IO.Directory]::Delete($junction) }
    }
    It 'captures pay-as-you-go as presence without retaining its SKU' -Tag PayGo {
        $null=Initialize-SkuData -ScriptRoot $repo
        $seat.IsLicensed=$true
        $seat.IsAccountEnabled=$true
        $seat.SkuList=@('MCOEV','PAYG_TEST')
        $tenant=@{SkuData=@{TeamsPhoneSkus=@('MCOEV');CallingPlanSkus=@('PAYG_TEST')
            CallingPlanZeroMinuteSkus=@('PAYG_TEST'); CallingPlanConsumptionSkus=@()}
            AvailableData=@('ActivityData');IncludeAssessmentText=$true;PstnWindowDays=90}
        $sources.Clear()
        $items=@(Invoke-Scenarios @($inventory|Where-Object Priority -eq 105) $seat $tenant -ReviewTrace $sources)
        $items.Count |Should -Be 1
        $items[0].Metadata.Presentation.ZeroMinute|Should -BeExactly PAYG_TEST
        $row=[pscustomobject]@{'User Principal Name'='one';'All Tags'='TEAMS_PHONE';'Assessment Summary'='Sample';'Assessment Details'='Details'}
        Add-LoaReviewOccurrence $run $row $items $sources Reviewed $seat $tenant.AvailableData
        $f=$run.Index.one.Record.Findings[0]
        $f.Facts.ZeroMinute|Should -BeOfType bool
        $f.Facts.ZeroMinute|Should -BeTrue
        $f|ConvertTo-Json -Depth 10 |Should -Not -Match 'PAYG_TEST'
    }
    It 'keeps references to real duplicate-person wording without retaining its identities' {
        $seat.IsLicensed=$true
        $seat.DuplicateCandidateUpns='private-canary'
        $sources.Clear()
        $items=@(Invoke-Scenarios @($inventory|Where-Object Priority -eq 273) $seat -ReviewTrace $sources)
        $items.Count|Should -Be 1
        $items[0].Text|Should -Match 'private-canary'
        $row=[pscustomobject]@{'User Principal Name'='one';'All Tags'='DUPLICATE_PERSON';'Assessment Summary'=$items[0].Text;'Assessment Details'=$items[0].Text}
        Add-LoaReviewOccurrence $run $row $items $sources Reviewed
        $run.Index.one.Record|ConvertTo-Json -Depth 10|Should -Not -Match 'private-canary'
    }
    It 'rejects an incompatible manifest before creating a review root' -Tag CheckSchema {
        $checkout=Join-Path $TestDrive ('source-'+$run.RunKey)
        $null=[IO.Directory]::CreateDirectory("$checkout/packaging")
        Set-Content "$checkout/packaging/loa-runtime-contract.json" '{"schemaVersion":2,"memorySourceVersion":1}'
        {Assert-LoaReviewRoot $privateRoot $archive -ScriptRoot $checkout}|Should -Throw '*schema*'
        Test-Path $privateRoot|Should -BeFalse
    }
    It 'records only confirmed audit families and drops blank placeholders' -Tag Families {
        $counts.TenantContext=@{AuditLogConfirmedFamilies=[string[]]@('','flow','copilot');Other='private-canary'}
        $saved=Save-TestRun
        $text=Get-Content "$saved/manifest.json" -Raw
        $text|Should -Not -Match 'private-canary'
        ($text|ConvertFrom-Json).Settings.AuditLogConfirmedFamilies -join ','|Should -BeExactly 'flow,copilot'
    }
    It 'does not infer a family when the list is empty' -Tag Families {
        $counts.TenantContext=@{AuditLogConfirmedFamilies=[string[]]@('')}
        $saved=Save-TestRun
        (Get-Content "$saved/manifest.json" -Raw|ConvertFrom-Json).Settings.AuditLogConfirmedFamilies.Count|Should -Be 0
    }
    It 'rejects nonblank unknown family text' -Tag Families {
        $counts.TenantContext=@{AuditLogConfirmedFamilies=[string[]]@('private-canary')}
        {Save-TestRun}|Should -Throw '*Unknown audit evidence family*'
    }
    It 'requires an explicit host profile' -Tag Boundary {
        { New-LoaReviewRun $repo $stamp @{} } | Should -Throw '*Standard*'
    }
    It 'rejects noncanonical or collection-valued internal profiles' -Tag StrictProfile {
        { New-LoaReviewRun $repo $stamp @{OutputProfile='standard'} } | Should -Throw '*Standard*'
        { New-LoaReviewRun $repo $stamp @{OutputProfile=@('Standard','Standard')} } | Should -Throw '*Standard*'
    }
    It 'preserves a staging creation error without warning about nonexistent files' -Tag StrictProfile {
        & (Get-Module ConsultantReview) { param($path) New-LoaPrivateDirectory $path } $privateRoot
        Mock New-LoaPrivateDirectory { throw 'Synthetic staging failure' } -ModuleName ConsultantReview
        Mock Write-Warning {} -ModuleName ConsultantReview
        { Save-TestRun } | Should -Throw '*Synthetic staging failure*'
        Should -Invoke Write-Warning -ModuleName ConsultantReview -Times 0 -Exactly
    }
    It 'withholds capture when engine identity is unknown' -Tag Boundary {
        Mock Get-LoaReviewEngine { @{Docx=$null} } -ModuleName ConsultantReview
        { Save-TestRun } | Should -Throw '*engine*'
        Test-Path $privateRoot | Should -BeFalse
    }
    It 'rejects a widened <_> ACL' -Tag Boundary -ForEach @('archive','copy','manifest.json','manifest.sha256') {
        $saved=Save-TestRun
        $item=if ($_ -eq 'copy') { Get-ChildItem "$saved/archive" -File | Select-Object -First 1 } else { Get-Item "$saved/$_" }
        $acl=[IO.FileSystemAclExtensions]::GetAccessControl($item)
        $world=[Security.Principal.SecurityIdentifier]::new('S-1-1-0')
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($world,'Read','Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl($item,$acl)
        { Assert-LoaReviewArchive $saved $archive $run.RunKey } | Should -Throw '*restricted*'
    }
    It 'rejects a root inside a Git working tree' {
        {Assert-LoaReviewRoot "$repo/private" $archive}|Should -Throw
    }
    It 'rejects a loosened private directory on reuse' {
        $saved=Save-TestRun
        $dir=[IO.DirectoryInfo]::new($saved)
        $acl=[IO.FileSystemAclExtensions]::GetAccessControl($dir,[Security.AccessControl.AccessControlSections]::Access)
        $acl.SetAccessRuleProtection($false,$true)
        [IO.FileSystemAclExtensions]::SetAccessControl($dir,$acl)
        (Get-Acl $saved).AreAccessRulesProtected|Should -BeFalse
        {Assert-LoaReviewArchive $saved $archive $run.RunKey}|Should -Throw
    }
    It 'checks the restricted replay copy independently of original output' -Tag Integrated {
        $saved=Save-TestRun
        $m=Get-Content "$saved/manifest.json" -Raw | ConvertFrom-Json -AsHashtable
        foreach ($field in 'Docx','ImportExcel','DocxPackageHash','DocxEntryHash','EPPlusHash','ImportExcelHash') {
            $m.Engines[$field] | Should -Not -BeNullOrEmpty
        }
        $m.Engines.PowerShell | Should -BeExactly $PSVersionTable.PSVersion.ToString()
        $copies=Get-ChildItem "$saved/archive" -File
        $copies.Count | Should -Be 9
        foreach($file in $copies){
            $file.IsReadOnly | Should -BeTrue
            (Get-FileHash $file.FullName).Hash | Should -BeExactly $m.Files[$file.Name]
        }
        $copies[0].IsReadOnly=$false
        Add-Content -LiteralPath $copies[0].FullName 'tampered'
        { Assert-LoaReviewArchive $saved $archive $run.RunKey } | Should -Throw '*drift*'
    }
    It 'will not publish a partial private archive after a copy error' -Tag Integrated {
        Mock Copy-Item { throw 'Synthetic copy failure' } -ModuleName ConsultantReview
        { Save-TestRun } | Should -Throw '*Synthetic copy failure*'
        @(Get-ChildItem $privateRoot -Force).Count | Should -Be 0
        @(Get-ChildItem $archive -File).Count | Should -Be 9
    }
    It 'rejects a root with inherited or explicit read access for everyone' -Tag Integrated {
        & (Get-Module ConsultantReview) { param($path) New-LoaPrivateDirectory $path } $privateRoot
        $dir=[IO.DirectoryInfo]::new($privateRoot)
        $acl=[IO.FileSystemAclExtensions]::GetAccessControl($dir)
        Assert-LoaReviewRoot $privateRoot $archive
        $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new([Security.Principal.SecurityIdentifier]::new('S-1-1-0'),'Read','Allow'))
        [IO.FileSystemAclExtensions]::SetAccessControl($dir,$acl)
        { Assert-LoaReviewRoot $privateRoot $archive } | Should -Throw '*restricted*'
    }
    It 'binds nested styles and engine inputs but excludes installed packages' -Tag Integrated {
        $null=New-Item "$archive/assets/nested","$archive/report/node_modules/example" -ItemType Directory -Force
        Set-Content "$archive/assets/nested/style.css" 'synthetic'
        Set-Content "$archive/assets/nested/icon.svg" 'synthetic'
        Set-Content "$archive/Invoke-LOAReportRegeneration.ps1" 'synthetic'
        Set-Content "$archive/report/node_modules/example/index.js" 'synthetic'
        Set-Content "$archive/LOA-Engagement.json" '{}'
        $map=& (Get-Module ConsultantReview) { param($src) Get-LoaReviewInput $src } $archive
        $map['assets/nested/style.css'] | Should -Not -BeNullOrEmpty
        $map['assets/nested/icon.svg'] | Should -Not -BeNullOrEmpty
        $map['Invoke-LOAReportRegeneration.ps1'] | Should -Not -BeNullOrEmpty
        $map['LOA-Engagement.json'] | Should -Not -BeNullOrEmpty
        $map.Contains('report/node_modules/example/index.js') | Should -BeFalse
    }
    It 'withholds evidence on mid-run template drift' -Tag Integrated {
        $run.Inputs['LOA-Engagement.json']='changed'
        {Save-TestRun} | Should -Throw '*source changed*'
        Test-Path $privateRoot | Should -BeFalse
    }
    It 'requires account-level numeric activity and successful SharePoint collection' -Tag Integrated {
        $sources[0].Producer='245-SharePointMismatch.ps1'
        $items[0].Tag='SPO_PLAN_MISMATCH'
        $seat.SharePoint=@{'Viewed Or Edited File Count'='0';'Shared Internally File Count'='0';'Shared Externally File Count'='0';'Visited Page Count'='0'}
        foreach($id in 'positive','failed','blank'){
            if ($id -eq 'blank') { $seat.SharePoint['Visited Page Count']='' }
            $row=[pscustomobject]@{'User Principal Name'=$id;'All Tags'='SPO_PLAN_MISMATCH; SECOND';'Assessment Summary'='Sample';'Assessment Details'='First | Second'}
            Add-LoaReviewOccurrence $run $row $items $sources Reviewed $seat @('ActivityData') -SharePointLoaded ($id -ne 'failed')
            $run.Index[$id].Record.Findings[0].SourceComplete | Should -Be ($id -eq 'positive')
        }
    }
    It 'rejects unsafe roots before writes' {
        foreach($path in $archive,"$archive/child",$TestDrive,"$TestDrive/../other","$TestDrive/OneDrive/x",'relative','\\invalid\example'){
            {Assert-LoaReviewRoot $path $archive}|Should -Throw
        }
        Test-Path "$archive/child"|Should -BeFalse
    }
}
