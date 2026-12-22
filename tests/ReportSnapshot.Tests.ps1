Describe 'LOA report snapshots and archived evidence' {
    BeforeAll {
        $root=Split-Path $PSScriptRoot
        foreach ($module in 'Helpers','TagDisplay','AssessmentText','RemediationText','RemediationEngine','ReportSnapshot') {
            Import-Module "$root/modules/$module.psm1" -DisableNameChecking
        }
        $null=Initialize-SkuData -ScriptRoot $root -WarningAction SilentlyContinue
        function New-SampleInventory([hashtable]$Overrides=@{}) {
            $values=@{SkuPartNumber='CPC_E_8C_32GB_512GB';Total=2;ConsumedUnits=0;Available=2;CapabilityStatus='Enabled'
                'Monthly Unit Price (EUR)'='145,40';'Pricing Known'='True';'Is Trial'='False';'Subscription Status'='';AppliesTo='User'}
            foreach ($k in $Overrides.Keys) { $values[$k]=$Overrides[$k] }
            [pscustomobject]$values
        }
        function New-SamplePlan([switch]$Original) {
            $p=@{Tags=@('DISABLED_ACCOUNT');Users=@([pscustomobject]@{UPN='test@example.invalid';SavingsEUR=152.88d});UserCount=1
                 SavingsEUR=152.88d;ComplianceCostEUR=0;EffortHours=1;Phase=1}
            $pkg=@($p)
            if ($Original) {
                $pkg+=@{Tags=@('UNASSIGNED_POOL');Users=@([pscustomobject]@{UPN='CPC_E_8C_32GB_512GB';Dept='2 seats';SavingsEUR=3489.60d})
                    UserCount=1;SavingsEUR=3489.60d;ComplianceCostEUR=0;EffortHours=1;Phase=1}
            }
            @{Phases=@([pscustomobject]@{Number=1;Packages=$pkg});ComplianceLane=@();Unplanned=@()
              Totals=@{UserCount=1;SavingsEUR=$(if ($Original) {3642.48d} else {152.88d});ComplianceCostEUR=0;EffortHours=$pkg.Count}}
        }
        function New-SampleArchive([string]$Path,[string]$Stamp) {
            $dir=(New-Item -ItemType Directory -Path $Path).FullName
            $account=[pscustomobject]@{
                'User Principal Name'='test@example.invalid';'Display Name'='Test';Department='IT'
                'Annual License Cost (EUR)'=152.88d;'Monthly License Cost (EUR)'=12.74d
                'Assessment Confidence'='High';'Uses Desktop Apps'='False';'No Desktop Apps'='True'
                'Assigned Licenses'='SPE_E3';'License Friendly Names'='Microsoft 365 E3'
                'Estimated Annual Savings (EUR)'=152.88d;'Estimated Compliance Cost (EUR)'=0
                'Admin Privilege Level'='';'Copilot Active Apps'='';'Has Exchange License'='True';'Has Teams License'='True'
                'Has OneDrive License'='True';'Has SharePoint License'='True';'Savings Breakdown'='DISABLED_ACCOUNT=152.88'
                'Assessment Category'='Disabled Account';'Assessment Tier'=1;'All Tags'='DISABLED_ACCOUNT'
                'Assessment'='Sign-in is blocked.';'Assessment Summary'='Sign-in is blocked.';'Assessment Details'='Sign-in is blocked.'
                'Exchange Intensity'='Low';'Teams Intensity'='Low';'OneDrive Intensity'='Low';'SharePoint Intensity'='Low'
            }
            $account | Export-Csv "$dir/M365_LicenseOptimization_$stamp.csv"
            New-SampleInventory @{SkuPartNumber='SPE_E3';Total=1;ConsumedUnits=1;Available=0;'Monthly Unit Price (EUR)'=12.74d
                'Friendly Name'='Microsoft 365 E3';'Annual Total Cost (EUR)'=152.88d;'Next Lifecycle Date'=''} |
                Export-Csv "$dir/M365_SkuInventory_$stamp.csv"
            @(
                [pscustomobject]@{Tier='Overview';Category='Tenant';Users='Synthetic';'Annual Amount (EUR)'='';'Pct of Spend'=''}
                [pscustomobject]@{Tier='Overview';Category='Total Annual M365 Spend';Users=1;'Annual Amount (EUR)'='152.88';'Pct of Spend'='100'}
                [pscustomobject]@{Tier='Overview';Category='Estimated Optimization Potential';Users=1;'Annual Amount (EUR)'='152.88';'Pct of Spend'='100'}
            ) | Export-Csv "$dir/M365_ExecutiveSummary_$stamp.csv"
            "Tenant: Synthetic`nReport Period: D90" | Set-Content "$dir/M365_OptimizationSummary_$stamp.txt"
            $dir
        }
    }
    BeforeEach {
        $row=[pscustomobject]@{'User Principal Name'='test@example.invalid';'Estimated Annual Savings (EUR)'='152,88';'Estimated Compliance Cost (EUR)'='0'}
        $inv=New-SampleInventory
        $summary=@(
            [pscustomobject]@{Tier='Overview';Category='Total Annual M365 Spend';Users=1;'Annual Amount (EUR)'='4.000,00'}
            [pscustomobject]@{Tier='Overview';Category='Estimated Optimization Potential';'Annual Amount (EUR)'='3642,48'}
            [pscustomobject]@{Tier='Pool';Category='Subscription';'Annual Amount (EUR)'='3489.60'}
        )
        $opts=@{Stamp='20260721_124546';Period='D90';Rows=@($row);Inventory=@($inv);Summary=$summary}
    }
    AfterAll { Remove-Variable LoaHoldTest -Scope Global -ErrorAction SilentlyContinue }
    It 'limits the trial notice to positive savings on the relevant assignment in <_> mode' -ForEach @('Live','Reproduce','Reassess') {
        $mode=$_
        $plan=New-SamplePlan -Original
        $trial=New-SampleInventory @{SkuPartNumber='SPE_E5';ConsumedUnits=2;Available=0;'Seat Split'='Verified';'Paid Seats'=0;'Trial Seats'=2}
        $opts.Inventory=@($inv,$trial)
        $row | Add-Member NoteProperty 'Assigned Licenses' 'POWER_BI_PRO'
        $other=$row.PSObject.Copy()
        $other.'User Principal Name'='other'
        $other.'Estimated Annual Savings (EUR)'='0,00'
        $other.'Assigned Licenses'='SPE_E5'
        $opts.Rows=@($row,$other)
        $summary[0].Users=2
        $paid=New-LoaReportSnapshot @opts -Mode $mode -Plan $plan
        $paid.Public.TrialNotice | Should -BeNullOrEmpty
        $paid.Public.HasTrialValue | Should -BeTrue
        $row.'Assigned Licenses'='SPE_E5; POWER_BI_PRO'
        (New-LoaReportSnapshot @opts -Mode $mode -Plan $plan).Public.TrialNotice | Should -BeNullOrEmpty
        $row.'Assigned Licenses'='SPE_E5'
        $qualified=New-LoaReportSnapshot @opts -Mode $mode -Plan $plan
        $qualified.Public.TrialNotice | Should -Match 'trial.*list price'
        $qualified.Facts.Potential | Should -Be $paid.Facts.Potential
        $qualified.Signature | Should -BeExactly $paid.Signature
        $free=New-SampleInventory @{SkuPartNumber='POWER_BI_STANDARD';ConsumedUnits=2;Available=0;'Monthly Unit Price (EUR)'='0,00';'Pricing Known'='False'}
        $opts.Inventory+=@($free)
        $row.'Assigned Licenses'='SPE_E5; POWER_BI_STANDARD'
        (New-LoaReportSnapshot @opts -Mode $mode -Plan $plan).Public.TrialNotice | Should -Match 'trial.*list price'
        $trial.'Paid Seats'=1
        $trial.'Trial Seats'=1
        (New-LoaReportSnapshot @opts -Mode $mode -Plan $plan).Public.TrialNotice | Should -Match 'paid and trial'
    }

    It 'requires all eligible accounts and rejects invalid profile data even for a zero-value finding' {
        $r=[pscustomobject]@{'User Principal Name'='security@example.invalid';'Assessment Category'='Security Gap'
            'All Tags'='SECURITY_GAP';'Estimated Annual Savings (EUR)'=0;'Estimated Compliance Cost (EUR)'=0}
        $active=$r.PSObject.Copy()
        $active.'User Principal Name'='active@example.invalid'
        $active.'Assessment Category'='Copilot Active'
        $active.'All Tags'='COPILOT_ACTIVE'
        $hidden=$r.PSObject.Copy()
        $hidden.'User Principal Name'='none@example.invalid'
        $hidden.'Assessment Category'='No Findings'
        $index=Get-LoaReportAccountIndex @($r,$active,$hidden)
        $index.DisplayIds.Count | Should -Be 1
        $u=@{UPN=$r.'User Principal Name';RawTags=@('SECURITY_GAP');Category='Security Gap';Savings=0;CompCost=0}
        $legacy=@{UPN=$active.'User Principal Name';RawTags=@('COPILOT_ACTIVE');Category='Copilot Active';Savings=0;CompCost=0}
        (Get-LoaVerifiedHeatmapIndex @($u) $index).Count | Should -Be 1
        { Get-LoaVerifiedHeatmapIndex @($u,$legacy) $index } | Should -Throw '*unexpected*'
        $index.DisplayIds=Get-LoaVerifiedHeatmapIndex @($legacy,$u) $index -OriginalArchive
        foreach ($only in $u,$legacy) {
            { Get-LoaVerifiedHeatmapIndex @($only) $index } | Should -Throw '*missing*'
        }
        foreach ($invalid in @{UPN=''},@{UPN='other@example.invalid'},@{UPN=$legacy.UPN},
            @{Savings=0.01},@{CompCost=0.01},@{RawTags=@('OTHER')},@{Category='Other'}) {
            $bad=$u.Clone()
            foreach ($key in $invalid.Keys) { $bad[$key]=$invalid[$key] }
            { Get-LoaVerifiedHeatmapIndex @($legacy,$bad) $index } | Should -Throw
        }
    }

    It 'rejects a matching package total with changed individual amounts or findings' {
        $p=New-SamplePlan
        $signature=Get-LoaPlanSignature $p
        $p.Phases[0].Packages[0].Users[0].SavingsEUR=152.89d
        (Get-LoaPlanSignature $p) | Should -Not -Be $signature
        { New-LoaReportSnapshot @opts -Mode Reassess -Plan $p } | Should -Throw '*member*'
        $p=New-SamplePlan
        $p.Phases[0].Packages[0].Users[0] | Add-Member NoteProperty AllTags 'DORMANT'
        { New-LoaReportSnapshot @opts -Mode Reassess -Plan $p } | Should -Throw '*member*'
    }

    It 'checks workbook accounts and exact amounts even when row counts and totals agree' {
        Import-Module ImportExcel -DisableNameChecking
        $rows=foreach ($n in 1,2) {
            [pscustomobject]@{'User Principal Name'="user$n@example.invalid";'Assessment Category'='Disabled'
                'All Tags'='DISABLED_ACCOUNT';'Estimated Annual Savings (EUR)'=$n;'Estimated Compliance Cost (EUR)'=0}
        }
        $accounts=(Get-LoaReportAccountIndex $rows).Accounts
        $book=Open-ExcelPackage -Path "$TestDrive/accounts.xlsx" -Create
        try {
            $sheet=$book.Workbook.Worksheets.Add('User Report')
            $i=0
            foreach ($header in 'User Principal Name','Potential Annual Savings (€)','Potential Annual Compliance Cost (€)','All Tags','Assessment Category') {
                $i++
                $sheet.Cells[1,$i].Value=$header
            }
            foreach ($n in 1,2) {
                $i=4-$n
                $sheet.Cells[$i,1].Value="user$n@example.invalid"
                $sheet.Cells[$i,2].Value=$n
                $sheet.Cells[$i,3].Value=0
                $sheet.Cells[$i,4].Value='DISABLED_ACCOUNT'
                $sheet.Cells[$i,5].Value='Disabled'
            }
            Assert-LoaWorkbookPopulation $sheet $accounts
            foreach ($id in 'user1@example.invalid','extra@example.invalid','') {
                $sheet.Cells[2,1].Value=$id
                { Assert-LoaWorkbookPopulation $sheet $accounts } | Should -Throw '*account*'
            }
            $sheet.Cells[2,1].Value='user2@example.invalid'
            $sheet.Cells[2,2].Value=1.99
            $sheet.Cells[3,2].Value=1.01
            { Assert-LoaWorkbookPopulation $sheet $accounts } | Should -Throw '*amounts*'
        } finally { $book.Dispose() }
    }

    It 'validates remaining reports and blocks financial drift when an optional renderer failed' {
        $s=New-LoaReportSnapshot @opts -Mode Reproduce -Plan (New-SamplePlan -Original)
        $s.Html=Get-LoaReportNotice $s.Public
        $out=(New-Item -ItemType Directory -Path "$TestDrive/readback").FullName
        $file="$out/M365_RemediationPlan_$($opts.Stamp).html"
        $data=ConvertTo-Json $s.Plan -Depth 20 -Compress
        "$($s.Html)`nconst REMPLAN = $data;" | Set-Content $file
        'partial' | Set-Content "$out/M365_LicenseAssessment_failed.xlsx"
        $argsForCheck=@{Snapshot=$s;Folder=$out;NoHeatmap=$true;FailedReports=@('LicenseAssessment','AssessmentReport','RemediationProposal')}
        $files=Assert-LoaReportSet @argsForCheck
        $files.Count | Should -Be 1
        $files.RemediationPlan | Should -Be $file.Replace('/',[IO.Path]::DirectorySeparatorChar)
        { Assert-LoaReportSet -Snapshot $s -Folder $out } | Should -Throw '*deliverable*'
        $s.Facts.Planned+=0.01d
        { Assert-LoaReportSet @argsForCheck } | Should -Throw '*reconciliation*'
    }

    It 'publishes a validated Secure dashboard when Excel fails and withholds it on reconciliation failure' {
        Import-Module "$root/modules/SecureReports.psm1" -DisableNameChecking
        $s=New-LoaReportSnapshot @opts -Mode Reproduce -Plan (New-SamplePlan -Original)
        $s.Html=Get-LoaReportNotice $s.Public
        $app="$TestDrive/app"
        New-Item -ItemType Directory -Path "$app/postprocess" -Force | Out-Null
        'param($OutputFolder,$ReportCsv,$TenantName,$ReportSnapshot)
        $data=ConvertTo-Json $ReportSnapshot.Plan -Depth 20 -Compress
        "$($ReportSnapshot.Html)`nconst REMPLAN = $data;" | Set-Content "$OutputFolder/M365_RemediationPlan_$($ReportSnapshot.Facts.Run).html"
        ' | Set-Content "$app/postprocess/M365-RemediationPlan.ps1"
        'param($OutputFolder,$SourceXlsx,$ReportSnapshot)
        "partial" | Set-Content "$OutputFolder/M365_LicenseAssessment_bad.xlsx"
        throw "Excel failed"' | Set-Content "$app/postprocess/M365-SummaryXLS.ps1"
        foreach ($drift in $false,$true) {
            $working=(New-Item -ItemType Directory "$TestDrive/working-$drift").FullName
            $target=(New-Item -ItemType Directory "$TestDrive/target-$drift").FullName
            $ctx=@{OutputFolder=$working;DeliverablesFolder=$target;Errors=[Collections.Generic.List[string]]::new();ReportSnapshot=$s}
            'stub' | Set-Content "$working/M365_LicenseOptimization_$($opts.Stamp).xlsx"
            if ($drift) { $s.Facts.Planned+=0.01d }
            Invoke-LoaSecureReports -Context $ctx -ScriptRoot $app -Timestamp $opts.Stamp -MainCsvPath "$working/fixture.csv" -NoHeatmap -WarningAction SilentlyContinue
            $ctx.Errors[0] | Should -Match 'Excel failed'
            if ($drift) {
                $ctx.Errors[1] | Should -Match 'reconciliation'
                @(Get-ChildItem $target).Count | Should -Be 0
            } else {
                $ctx.Errors.Count | Should -Be 1
                @(Get-ChildItem $target).Name | Should -Be "M365_RemediationPlan_$($opts.Stamp).html"
            }
        }
    }

    It 'distinguishes included historical seats from excluded additional seats in both workbook summaries' {
        Import-Module ImportExcel -DisableNameChecking
        $opts.Inventory+=New-SampleInventory @{SkuPartNumber='SPE_E3'}
        $s=New-LoaReportSnapshot @opts -Mode Reproduce -Plan (New-SamplePlan -Original)
        foreach ($detailed in $true,$false) {
            $book=Open-ExcelPackage -Path "$TestDrive/mixed-$detailed.xlsx" -Create
            try {
                $name=if ($detailed) {'Executive Summary'} else {'Assessments'}
                $sheet=$book.Workbook.Worksheets.Add($name)
                $sheet.Cells[1,1].Value='Summary'
                Add-LoaReportWorkbookView $book $s -Detailed:$detailed
                $sheet.Cells[4,2].Text | Should -Match 'included.*excluded|excluded.*included'
                $tab=$book.Workbook.Worksheets['Subscription Evidence']
                @($tab.Cells['F2:F3'] | ForEach-Object Text) | Should -Contain 'Yes, original result'
                @($tab.Cells['F2:F3'] | ForEach-Object Text) | Should -Contain 'No'
            } finally { $book.Dispose() }
        }
    }

    It 'shows billing uncertainty without an estimate or a reference price in <_> disclosures' -ForEach 'Live','Reproduce','Reassess' {
        Import-Module ImportExcel -DisableNameChecking
        $summary[1].'Annual Amount (EUR)'='152.88'
        $opts.Summary=$summary[0..1]
        $s=New-LoaReportSnapshot @opts -Mode $_ -Plan (New-SamplePlan)
        $html=Get-LoaReportNotice $s.Public
        $html | Should -Match '2 unassigned.*status unavailable.*confirm billing'
        $html | Should -Not -Match '€|&#8364;|up to|reference price'
        $book=Open-ExcelPackage -Path "$TestDrive/evidence-$_.xlsx" -Create
        try {
            $ws=$book.Workbook.Worksheets.Add('License Inventory')
            $ws.Cells[1,1].Value='Product'
            $ws.Cells[2,1].Value=$s.Inventory[0].License
            Add-LoaReportWorkbookView $book $s
            $tab=$book.Workbook.Worksheets['Subscription Evidence']
            $tab.Cells[2,2].Value | Should -Be 2
            $tab.Cells[2,5].Text | Should -Match 'confirm billing'
            foreach ($sheet in $ws,$tab) {
                ($sheet.Cells | ForEach-Object Text) -join ' ' | Should -Not -Match '€|indicative|reference price|up to'
            }
        } finally { $book.Dispose() }
    }

    It 'keeps original scope and discloses historical inclusion only once' {
        $s=New-LoaReportSnapshot @opts -Mode Reproduce -Plan (New-SamplePlan -Original)
        $s.Public.Notes[0].Notice | Should -Match 'original assessment included.*€'
        $s.Facts.Potential | Should -Be 3642.48d
        $s.Facts.ActionAccounts | Should -Be 1
        $s.Public.Notes[0].Kind | Should -Be 'Historical'
        $s.Public.Label | Should -Match '21 Jul 2026'
    }
    It 'reports both unknown price and unverified quantities on a historically included product' {
        $inv.'Pricing Known'='False'
        $s=New-LoaReportSnapshot @opts -Mode Reproduce -Plan (New-SamplePlan -Original)
        $s.Public.Notes.Count | Should -Be 1
        $s.Public.Notes[0].Notice | Should -Match '2 unassigned.*Reference price unavailable.*Paid and trial quantities unverified'
        $s.Public.Notes[0].Notice | Should -Match 'original assessment included.*€3,490'
        $s.Facts.Potential | Should -Be 3642.48d
        (New-LoaReportSnapshot @opts -Mode Reassess -Plan (New-SamplePlan)).Public.Notes.Count | Should -Be 0
    }
    It 'changes only the selected pool term and reports unverified seats without a value' {
        $s=New-LoaReportSnapshot @opts -Mode Reassess -Plan (New-SamplePlan)
        $s.Facts.Keys | Should -Not -Contain 'Indicative'
        $s.Public | ConvertTo-Json -Depth 6 | Should -Not -Match 'up to|€|Indicative|Monthly|Upper'
        $s.Public.Notes[0].Notice | Should -Match '2 unassigned.*status unavailable.*confirm billing'
        $s.Facts.Spend | Should -Be 510.40d
        $s.Facts.Potential | Should -Be 152.88d
        $s.Facts.Assigned | Should -Be 152.88d
        $s.Facts.Packages | Should -Be 1
        $s.Facts.Effort | Should -Be 1
        $s.Facts.Percent | Should -Be 30
        $row.'Estimated Annual Savings (EUR)' | Should -BeExactly '152,88'
        $summary[1].'Annual Amount (EUR)' | Should -BeExactly '3642,48'
    }
    It 'rejects a reproduction with a different pool' {
        { New-LoaReportSnapshot @opts -Mode Reproduce -Plan (New-SamplePlan) } | Should -Throw '*pool disagree*'
    }
    It 'fails closed on a duplicate, a different account or an inconsistent plan total' {
        $plan=New-SamplePlan
        $opts.Rows=@($row,$row)
        { New-LoaReportSnapshot @opts -Mode Reassess -Plan $plan } | Should -Throw '*unique*'
        $opts.Rows=@($row)
        $plan.Phases[0].Packages[0].Users[0].UPN='different@example.invalid'
        { New-LoaReportSnapshot @opts -Mode Reassess -Plan $plan } | Should -Throw '*Unmatched*'
        $plan=New-SamplePlan
        $plan.Totals.SavingsEUR=154
        { New-LoaReportSnapshot @opts -Mode Reassess -Plan $plan } | Should -Throw '*reconcile*'
    }
    It 'keeps unplanned amounts separate and accounts for them exactly once' {
        $plan=New-SamplePlan
        $plan.Unplanned=@(@{SavingsEUR=10;ComplianceCostEUR=0})
        $plan.Totals.SavingsEUR=142.88d
        $plan.Phases[0].Packages[0].SavingsEUR=142.88d
        $s=New-LoaReportSnapshot @opts -Mode Reassess -Plan $plan
        $s.Facts.Planned | Should -Be 142.88d
        $s.Facts.Unplanned | Should -Be 10
        $s.Facts.Potential | Should -Be 152.88d
    }
    It 'reports the correct billing evidence and notice for <why>' -ForEach @(
        @{why='known trial';expectedKind='Information';cells=@{'Is Trial'='True'}}
        @{why='free product';expectedKind='Information';cells=@{'Monthly Unit Price (EUR)'='0'}}
        @{why='missing price';expectedKind='Information';cells=@{'Monthly Unit Price (EUR)'=''}}
        @{why='unknown price';expectedKind='Information';cells=@{'Pricing Known'='False'}}
        @{why='locked';expectedKind='Information';cells=@{'Subscription Status'='LockedOut'}}
        @{why='suspended';expectedKind='Information';cells=@{CapabilityStatus='Suspended'}}
        @{why='invalid quantity';expectedKind='Information';cells=@{Total=1}}
        @{why='mixed verified subscription';expectedKind='Information';cells=@{'Seat Split'='Verified';'Paid Seats'=1;'Trial Seats'=1}}
        @{why='contradictory split';expectedKind='Information';cells=@{'Seat Split'='Verified';'Paid Seats'=5;'Trial Seats'=1}}
        @{why='live subscription without renewal date';expectedKind='Paid';cells=@{'Subscription Status'='Enabled'}}
        @{why='tenant';expectedKind=$null;cells=@{AppliesTo='Company'}}
    ) {
        $observations=@(Get-LoaBillingEvidence @((New-SampleInventory $cells)) @{} Reassess)
        if (!$expectedKind) {
            $observations.Count | Should -Be 0
            return
        }
        $observations.Count | Should -Be 1
        $observations[0].Kind | Should -BeExactly $expectedKind
        $observations[0].Notice | Should -BeExactly ''
        $observations | ConvertTo-Json | Should -Not -Match 'Indicative|Upper|Monthly|€|up to'
    }
    It 'rejects a repeated inventory product' {
        { Get-LoaBillingEvidence @($inv,$inv) @{} Live } | Should -Throw '*Duplicate license product*'
    }
    It 'escapes embedded markup and never evaluates HTML input' {
        $s=New-LoaReportSnapshot @opts -Mode Reassess -Plan (New-SamplePlan)
        $s.Public.Notes[0].Notice='<img src=x>'
        (Get-LoaReportNotice $s.Public) | Should -Not -Match '<img'
        { Read-LoaEmbeddedData 'const USERS = (function(){})();' USERS } | Should -Throw
        { Read-LoaEmbeddedData "const USERS = [];`nconst USERS = [];" USERS } | Should -Throw
    }
    It 'parses localized archived prices and distinguishes missing from zero' {
        foreach ($v in '1,234.56','1.234,56','1234,56','1234.56') { (ConvertTo-LoaReportMoney $v) | Should -Be 1234.56d }
        (ConvertTo-LoaReportMoney '0') | Should -Be 0
        (ConvertTo-LoaReportMoney '') | Should -BeNullOrEmpty
        { ConvertTo-LoaReportMoney 'bad' } | Should -Throw
    }
    It 'does not make age or billing inferences in customer supporting text' {
        $r=[pscustomobject]@{'Assessment Summary'='Review the role.';'All Tags'='DORMANT_ADMIN; BACKGROUND_SYNC'
            'Assessment Details'='This represents both unused license spend (€0,00/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license. | This usually indicates an abandoned, powered-on device.'}
        Set-LoaReviewedEvidence $r D90
        $r.'Assessment Details' | Should -Not -Match 'unused license spend|abandoned'
        ($r.'Assessment Details' -split ' \| ').Count | Should -Be 2
    }
    It 'keeps historical app dates and limits current activity to the original period' {
        $r=[pscustomobject]@{'Assessment Summary'='Copilot activity was recorded in Teams; Word.';'All Tags'='COPILOT_ACTIVE'
            'Assessment Details'='M365 Copilot license assigned, active in: Teams (5d ago), Word (284d ago).'}
        Set-LoaReviewedEvidence $r D90
        $r.'Assessment Summary' | Should -Match '90 days included Teams\.'
        $r.'Assessment Summary' | Should -Not -Match 'Word'
        $r.'Assessment Details' | Should -Match 'Word \(284d ago\)'
    }
    It 'validates the live engine plan with empty savings phases and <count> compliance package(s)' -ForEach @(
        @{tag='';category='No Findings';count=0}
        @{tag='RISK_CA_COMPLIANCE';category='Compliance Gap';count=1}
    ) {
        $csv="$TestDrive/M365_LicenseOptimization_20260721_124546.csv"
        $inventory="$TestDrive/M365_SkuInventory_20260721_124546.csv"
        [pscustomobject]@{'User Principal Name'='test@example.invalid';'Assessment Category'=$category;'All Tags'=$tag
            'Assessment Details'='Evidence.';'Assigned Licenses'='SPE_E3';'Estimated Annual Savings (EUR)'=0
            'Estimated Compliance Cost (EUR)'=0} | Export-Csv $csv
        $inv | Export-Csv $inventory
        $summary[1].'Annual Amount (EUR)'='0'
        $catalogue=Initialize-SkuData -ScriptRoot $root -WarningAction SilentlyContinue
        $s=New-LoaLiveSnapshot $root $opts.Stamp D90 $csv $inventory $summary[0..1] $catalogue $true
        $s.Facts.Packages | Should -Be $count
        $s.Facts.ActionAccounts | Should -Be $count
        $s.Facts.Potential | Should -Be 0
        $s.Public.Notes[0].Notice | Should -Match 'confirm billing'
        $summary[1].'Annual Amount (EUR)'='0.01'
        { New-LoaLiveSnapshot $root $opts.Stamp D90 $csv $inventory $summary[0..1] $catalogue $true } |
            Should -Throw '*planned and unplanned*'
    }
    It 'publishes a validated archived report set with the original account and amount' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $stamp=$opts.Stamp
        $dir=New-SampleArchive "$TestDrive/archive" $stamp
        @(foreach ($count in -1,0) {
            [pscustomobject]@{'Group Name'="Group $count";'Member Count'=$count;'Assigned Licenses'='SPE_E3';'Also Direct'=0;'Membership Type'='Assigned';'License Count'=1}
        }) | Export-Csv "$dir/M365_LicenseGroups_$stamp.csv"
        $dest=Join-Path $TestDrive 'regenerated'
        & "$root/Invoke-LOAReportRegeneration.ps1" -RunStamp $stamp -SourceFolder $dir -Destination $dest -Mode Reassess -OutputProfile Secure *> $null
        $out=Join-Path $dest 'Reassessed'
        @(Get-ChildItem $out -File).Count | Should -Be 3
        $users=Read-LoaEmbeddedData (Get-Content "$out/M365_OptimizationHeatmap_$stamp.html" -Raw) USERS
        $users.UPN | Should -Be 'test@example.invalid'
        $users.Savings | Should -Be 152.88
        $plan=Read-LoaEmbeddedData (Get-Content "$out/M365_RemediationPlan_$stamp.html" -Raw) REMPLAN
        $plan.Totals.SavingsEUR | Should -Be 152.88
        $plan.Totals.UserCount | Should -Be 1
        Test-Path "$out/M365_LicenseAssessment_$stamp.xlsx" | Should -BeTrue

        Copy-Item "$out/*.html" -Destination $dir
        & "$root/Invoke-LOAReportRegeneration.ps1" -RunStamp $stamp -SourceFolder $dir -Destination $dest -Mode Reproduce -OutputProfile Secure *> $null
        $original=Join-Path $dest 'Reproduced'
        @(Get-ChildItem $original -File).Count | Should -Be 3
        (Read-LoaEmbeddedData (Get-Content "$original/M365_OptimizationHeatmap_$stamp.html" -Raw) USERS).UPN | Should -Be 'test@example.invalid'
        (Read-LoaEmbeddedData (Get-Content "$original/M365_RemediationPlan_$stamp.html" -Raw) REMPLAN).Totals.SavingsEUR | Should -Be 152.88
        Test-Path "$original/M365_LicenseAssessment_$stamp.xlsx" | Should -BeTrue
        foreach ($folder in $out,$original) {
            $groups=Import-Excel -Path "$folder/M365_LicenseAssessment_$stamp.xlsx" -WorksheetName 'Group Licensing'
            $groups.'Member Count' | Should -Be @('Unknown',0)
        }
    }

    It 'publishes the set when Windows holds a report, the finished folder and the workspace for a moment' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $dir=New-SampleArchive "$TestDrive/brief" $opts.Stamp
        $dest=Join-Path $TestDrive 'brief-out'
        # Global: the pause is mocked inside the module, where this file's variables are out of reach.
        $global:LoaHoldTest=@{Holds=[Collections.Generic.Queue[IO.FileStream]]::new();Held=[Collections.Generic.List[string]]::new();Released=0
            HashFile=Get-Command Microsoft.PowerShell.Utility\Get-FileHash}
        Mock Get-FileHash {
            & $global:LoaHoldTest.HashFile -LiteralPath $LiteralPath
            $working=@(Get-ChildItem -LiteralPath $dest -Directory -Filter '.working-*' -ErrorAction SilentlyContinue)
            if (!$working) { return }
            $inReports=(Split-Path (Split-Path "$LiteralPath") -Leaf) -eq 'reports'
            # First a rendered report that is about to be moved; then a published file (its folder cannot be moved) and a workspace file.
            $targets=if (!$inReports -and $global:LoaHoldTest.Held.Count -eq 0) { (Get-ChildItem -LiteralPath $working[0].FullName -File -Filter '*Heatmap*.html').FullName }
                elseif ($inReports -and $global:LoaHoldTest.Held.Count -eq 1 -and @(Get-ChildItem -LiteralPath (Split-Path "$LiteralPath") -File).Count -eq 3) {
                    "$LiteralPath"; (Get-ChildItem -LiteralPath $working[0].FullName -File -Filter '*.csv')[0].FullName
                }
            foreach ($target in $targets) {
                $global:LoaHoldTest.Holds.Enqueue([IO.File]::Open($target,'Open','Read','Read'))
                $global:LoaHoldTest.Held.Add($target)
            }
        }
        # Each pause ends one of these holds. With none left, Windows itself holds a file: then the pause is a real one.
        Mock Start-Sleep {
            if ($global:LoaHoldTest.Holds.Count) { $global:LoaHoldTest.Holds.Dequeue().Dispose(); $global:LoaHoldTest.Released++ }
            else { [Threading.Thread]::Sleep($Milliseconds) }
        } -ModuleName ReportSnapshot
        try {
            & "$root/Invoke-LOAReportRegeneration.ps1" -RunStamp $opts.Stamp -SourceFolder $dir -Destination $dest -Mode Reassess -OutputProfile Secure *> $null
        } finally { while ($global:LoaHoldTest.Holds.Count) { $global:LoaHoldTest.Holds.Dequeue().Dispose() } }
        $global:LoaHoldTest.Held.Count | Should -Be 3
        $global:LoaHoldTest.Released | Should -Be 3
        @(Get-ChildItem -LiteralPath $dest -Force).Name | Should -Be 'Reassessed'
        @(Get-ChildItem -LiteralPath "$dest/Reassessed" -File).Count | Should -Be 3
    }

    It 'reports the failed move, not the cleanup, and publishes nothing when a file stays held' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $dir=New-SampleArchive "$TestDrive/lasting" $opts.Stamp
        $dest=Join-Path $TestDrive 'lasting-out'
        $global:LoaHoldTest=@{Hold=$null;HashFile=Get-Command Microsoft.PowerShell.Utility\Get-FileHash}
        Mock Get-FileHash {
            & $global:LoaHoldTest.HashFile -LiteralPath $LiteralPath
            if (!$global:LoaHoldTest.Hold -and (Split-Path (Split-Path "$LiteralPath") -Leaf) -eq 'reports') {
                $global:LoaHoldTest.Hold=[IO.File]::Open("$LiteralPath",'Open','Read','Read')
            }
        }
        Mock Start-Sleep { [Threading.Thread]::Sleep($Milliseconds) } -ModuleName ReportSnapshot
        $attemptLimit=& (Get-Module ReportSnapshot) { $script:FileRetryAttempts }
        $failure=$null
        $warnings=@()
        try {
            & "$root/Invoke-LOAReportRegeneration.ps1" -RunStamp $opts.Stamp -SourceFolder $dir -Destination $dest -Mode Reassess -OutputProfile Secure -WarningVariable warnings *> $null
        } catch { $failure=$_ } finally { if ($global:LoaHoldTest.Hold) { $global:LoaHoldTest.Hold.Dispose() } }
        $global:LoaHoldTest.Hold | Should -Not -BeNullOrEmpty
        $failure.Exception.Message | Should -BeLike '*"Move"*denied*'
        @($warnings | Where-Object { "$_" -like 'Could not delete the working folder*' }).Count | Should -Be 1
        # Every attempt of the move, then every attempt of the cleanup; more when Windows itself held another file for a moment.
        Should -Invoke Start-Sleep -ModuleName ReportSnapshot -Times (2*($attemptLimit-1))
        @(Get-ChildItem -LiteralPath $dest -Directory -Force).Name | Should -BeLike '.working-*'
    }

    It 'still fails when the set is published but the working folder cannot be deleted' -Skip:(-not (Get-Module -ListAvailable ImportExcel)) {
        $dir=New-SampleArchive "$TestDrive/cleanup" $opts.Stamp
        $dest=Join-Path $TestDrive 'cleanup-out'
        $global:LoaHoldTest=@{Hold=$null;HashFile=Get-Command Microsoft.PowerShell.Utility\Get-FileHash}
        Mock Get-FileHash {
            & $global:LoaHoldTest.HashFile -LiteralPath $LiteralPath
            $folder=Split-Path "$LiteralPath"
            if (!$global:LoaHoldTest.Hold -and (Split-Path $folder -Leaf) -eq 'reports') {
                $spare=(Get-ChildItem -LiteralPath (Split-Path $folder) -File -Filter '*.csv')[0].FullName
                $global:LoaHoldTest.Hold=[IO.File]::Open($spare,'Open','Read','Read')
            }
        }
        $failure=$null
        try {
            & "$root/Invoke-LOAReportRegeneration.ps1" -RunStamp $opts.Stamp -SourceFolder $dir -Destination $dest -Mode Reassess -OutputProfile Secure *> $null
        } catch { $failure=$_ } finally { if ($global:LoaHoldTest.Hold) { $global:LoaHoldTest.Hold.Dispose() } }
        $failure.Exception.Message | Should -BeLike '*being used by another process*'
        @(Get-ChildItem -LiteralPath "$dest/Reassessed" -File).Count | Should -Be 3
    }

    It 'does not silently use a newer or partial run' {
        { & "$root/Invoke-LOAReportRegeneration.ps1" -RunStamp 20260721_124546 -SourceFolder $TestDrive } | Should -Throw '*Missing matching*'
    }
}

Describe 'A file Windows holds for a moment during report regeneration' {
    BeforeAll {
        $root=Split-Path $PSScriptRoot
        Import-Module "$root/modules/ReportSnapshot.psm1" -DisableNameChecking
        $script:attemptLimit=& (Get-Module ReportSnapshot) { $script:FileRetryAttempts }
        $script:retryDelay=& (Get-Module ReportSnapshot) { $script:FileRetryDelayMilliseconds }
    }
    BeforeEach {
        $script:tries=0
        Mock Start-Sleep {} -ModuleName ReportSnapshot
    }
    It 'tries a sharing violation and a denied access again, with a pause before each new attempt' {
        Invoke-LoaFileRetry {
            $script:tries++
            if ($script:tries -eq 1) { throw [IO.IOException]::new('simulated: sharing violation') }
            if ($script:tries -eq 2) { throw [UnauthorizedAccessException]::new('simulated: access denied') }
        }
        $script:tries | Should -Be 3
        Should -Invoke Start-Sleep -ModuleName ReportSnapshot -Times 2 -Exactly -ParameterFilter { $Milliseconds -eq $retryDelay }
    }
    It 'stops after the last attempt and reports its error' {
        $script:attemptLimit | Should -Be 5
        $script:retryDelay | Should -Be 100
        { Invoke-LoaFileRetry { $script:tries++; throw [IO.IOException]::new("simulated: attempt $($script:tries)") } } |
            Should -Throw "simulated: attempt $attemptLimit"
        $script:tries | Should -Be $attemptLimit
        Should -Invoke Start-Sleep -ModuleName ReportSnapshot -Times ($attemptLimit-1) -Exactly
    }
    It 'does not try a missing <what> again' -ForEach @(
        @{what='file';move={ param($from,$to) [IO.File]::Move($from,$to) };type=[IO.FileNotFoundException]}
        @{what='folder';move={ param($from,$to) [IO.Directory]::Move($from,$to) };type=[IO.DirectoryNotFoundException]}
    ) {
        $caught=$null
        try { Invoke-LoaFileRetry $move "$TestDrive/absent" "$TestDrive/target" } catch { $caught=$_.Exception.GetBaseException() }
        $caught | Should -BeOfType $type
        Should -Invoke Start-Sleep -ModuleName ReportSnapshot -Times 0 -Exactly
    }
    It 'does not try any other kind of error again' {
        { Invoke-LoaFileRetry { $script:tries++; throw [ArgumentException]::new('simulated: bad argument') } } | Should -Throw 'simulated: bad argument'
        $script:tries | Should -Be 1
        Should -Invoke Start-Sleep -ModuleName ReportSnapshot -Times 0 -Exactly
    }
    It 'runs every move and the workspace cleanup of the regeneration script through the retry' {
        # The Supporting files are moved in the Standard profile only, which needs the Word generators; the parsed script covers that move too.
        $errors=$null
        $ast=[Management.Automation.Language.Parser]::ParseFile("$root/Invoke-LOAReportRegeneration.ps1",[ref]$null,[ref]$errors)
        @($errors).Count | Should -Be 0
        $sites=@($ast.FindAll({ param($node)
            ($node -is [Management.Automation.Language.InvokeMemberExpressionAst] -and "$($node.Member)" -eq 'Move') -or
            ($node -is [Management.Automation.Language.CommandAst] -and $node.GetCommandName() -in 'Move-Item','Remove-Item')
        },$true))
        $sites.Count | Should -Be 4
        foreach ($site in $sites) {
            $parent=$site.Parent
            while ($parent -and $parent -isnot [Management.Automation.Language.ScriptBlockExpressionAst]) { $parent=$parent.Parent }
            $parent | Should -Not -BeNullOrEmpty -Because "line $($site.Extent.StartLineNumber) must not move or delete a file without the retry"
            $parent.Parent.GetCommandName() | Should -Be 'Invoke-LoaFileRetry'
        }
    }
}

Describe 'Stable presentation order' {
    BeforeAll {
        Import-Module "$PSScriptRoot/../modules/TagDisplay.psm1" -DisableNameChecking
        function New-RankedFixture {
            param($Action, $Title, $Tag, [decimal]$Savings, [decimal]$Cost)
            [pscustomobject]@{
                Action=$Action; Display=@{Title=$Title}; Tags=@($Tag)
                SavingsEUR=$Savings; ComplianceCostEUR=$Cost
                Users=@([pscustomobject]@{ UPN="$Tag@example.invalid" })
            }
        }
        $items=@(
            (New-RankedFixture 'First'  'Review seat'  'Z' 1.21 12)
            (New-RankedFixture 'First'  'Review seat'  'B' 1.21 12)
            (New-RankedFixture 'Last'   'Check owner'  'C' 1.21 12)
            (New-RankedFixture 'Middle' 'Verify usage' 'D' 1.22 1)
        )
        $source=@{
            Phases=@([pscustomobject]@{Number=1;Packages=$items},[pscustomobject]@{Number=2;Packages=@()})
            ComplianceLane=$items
            Unplanned=@([pscustomobject]@{Tag='Z';SavingsEUR=0},[pscustomobject]@{Tag='A';SavingsEUR=0})
        }
    }
    It 'keeps precise rank ahead of titles, breaks duplicate titles by stable keys and leaves the engine plan intact' {
        $before=ConvertTo-Json $source -Depth 10
        $view=Get-LoaOrderedReportPlan $source
        ($view.Phases[0].Packages.Tags -join ',') | Should -BeExactly 'D,C,B,Z'
        ($view.ComplianceLane.Tags -join ',') | Should -BeExactly 'C,B,Z,D'
        ($view.Unplanned.Tag -join ',') | Should -BeExactly 'A,Z'
        $view.Phases[1].Packages.Count | Should -Be 0
        (ConvertTo-Json $source -Depth 10) | Should -BeExactly $before
        (Get-LoaOrderedReportPlan $view).Phases[0].Packages.Users.UPN -join ',' | Should -BeExactly ($view.Phases[0].Packages.Users.UPN -join ',')
    }
    It 'aligns original and reviewed records by underlying action before transferring wording' {
        $a=Get-LoaOrderedReportPlan $source -ForMatching
        $b=Get-LoaOrderedReportPlan (Get-LoaOrderedReportPlan $source) -ForMatching
        ($a.Phases[0].Packages.Tags -join ',') | Should -BeExactly 'D,B,Z,C'
        ($b.Phases[0].Packages.Tags -join ',') | Should -BeExactly ($a.Phases[0].Packages.Tags -join ',')
    }
    It 'uses the same order with shuffled input under a different system culture' {
        $saved=[cultureinfo]::CurrentCulture
        try {
            $other=$source.Clone()
            $other.Phases=@([pscustomobject]@{Number=1;Packages=$items[2,1,3,0]})
            $other.ComplianceLane=$items[3,1,2,0]
            [cultureinfo]::CurrentCulture=[cultureinfo]'tr-TR'
            $view=Get-LoaOrderedReportPlan $other
            ($view.Phases[0].Packages.Tags -join ',') | Should -BeExactly 'D,C,B,Z'
            ($view.ComplianceLane.Tags -join ',') | Should -BeExactly 'C,B,Z,D'
        } finally { [cultureinfo]::CurrentCulture=$saved }
    }
}
