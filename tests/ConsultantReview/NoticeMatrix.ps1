# Child-only synthetic inputs. The eighth account is the R0 pilot. No public text is injected.
. "$PSScriptRoot/SharePointDisplay.ps1"
. "$PSScriptRoot/Plan2Projection.ps1"
function Set-NoticeFixture($Fixture,[string]$Case) {
    if ($Case -cnotin 'Neither','Trial','Sizing','Both','Mixed','Unrelated','Held') { throw 'Unknown disclosure' }
    $inv=$Fixture.Inventory
    function global:Get-SyntheticDlp {
        $facts=@{Loaded=$true;DlpPoliciesLoaded=$true;DlpPolicies=@();DlpPolicyCount=0}
        if ($global:CaTest.PilotLabel) {
            $facts.HasAnyPurviewConfig=$true
            $facts.SensitivityLabelsLoaded=$true
            $facts.SensitivityLabels=@('Synthetic')
            $facts.SensitivityLabelCount=1
        }
        $facts
    }
    Set-Alias Get-CompliancePosture Get-SyntheticDlp -Scope Global
    if ($Case -eq 'Held') {
        # The same pilot, with an additional paid entitlement that prevents a stable single-product target.
        $inv.UserLicenseMap[$Fixture.Users[7]]+='; POWER_BI_PRO'
        $inv.SubscribedSkus[0].ConsumedUnits++
        $inv.SubscribedSkus[0].PrepaidUnits.Enabled++
    }
    $inv.LkpSubscription=@{}
    foreach ($sku in $inv.SubscribedSkus) {
        $count=$sku.PrepaidUnits.Enabled
        $trial=0
        if ($sku.SkuPartNumber -eq 'POWER_BI_PRO') {
            if ($Case -in 'Trial','Both') { $trial=$count }
            if ($Case -eq 'Mixed') { $trial=1 }
        }
        if ($Case -eq 'Unrelated' -and $sku.SkuPartNumber -eq 'MCOEV') { $trial=1 }
        $inv.LkpSubscription[$sku.SkuPartNumber]=@{
            ListComplete=$true;UnclassifiedSubscriptions=0;PaidLicenses=$count-$trial
            TrialLicenses=$trial;Status='Enabled';IsTrial=($trial -eq $count)
        }
    }
    # Keep report availability identical across the matrix, including the pilot's missing sources.
    $person=$Fixture.Users[6]
    $inv.LkpMailboxType[$person]='UserMailbox'
    $Fixture.Lookups.OneDrive[$person]=[pscustomobject]@{'Viewed Or Edited File Count'=0}
    $Fixture.Lookups.SharePoint[$person]=[pscustomobject]@{'Viewed Or Edited File Count'=0}
    if ($Case -notin 'Sizing','Both') {
        $Fixture.Lookups.Mailbox[$person].'Storage Used (Byte)'=65GB
    } else {
        # An assessed web-only base with a possible recovery. Position six remains disabled.
        $inv.LkpSignIn.Remove($person)
        $inv.LkpUserObj[$person].CreatedDateTime='2024-01-15T00:00:00Z'
        $Fixture.Policies[0].conditions.users.excludeUsers+=@($inv.LkpUserObj[$person].Id)
        foreach ($kind in 'Teams','Email','M365App') { $Fixture.Lookups[$kind][$person]=[pscustomobject]@{} }
    }
}

function Watch-NoticeSnapshot($Tree) {
    $global:noticeTrace=[Collections.Generic.List[object]]::new()
    function global:Save-NoticePoint($Point,$Value) {
        if ($Point -eq 'Ledger' -and 'Ledger' -in $global:noticeTrace.Point) {return}
        if ($null -eq $Value) { throw "Missing $Point snapshot" }
        $wire=ConvertTo-Json -InputObject @{Plan=$Value.Plan;Public=$Value.Public;Facts=$Value.Facts} -Depth 85 -Compress -WarningAction Stop
        $hash=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($wire)))
        if ($Point -eq 'Start') { $global:noticeSource=$Value }
        $global:noticeTrace.Add(@{Point=$Point;Hash=$hash;Same=[object]::ReferenceEquals($Value,$global:noticeSource)})
    }
    foreach ($probe in @(
        @('Invoke-M365LOA.ps1','$_reportArgs=@{ReportSnapshot=',{Save-NoticePoint Start $_reportView}),
        @('modules/SecureReports.psm1',"Invoke-LoaSecureRenderer -Name 'M365-RemediationPlan'",{Save-NoticePoint Secure $planArgs.ReportSnapshot}),
        @('postprocess/M365-RemediationPlan.ps1','$plan = $ReportSnapshot.Plan.Clone()',{Save-NoticePoint Renderer $ReportSnapshot}),
        @('modules/ConsultantReview.psm1','$record.Safety=New-ReviewSafetyLedger',{$global:noticeRows=$Rows;Save-NoticePoint Capture $Snapshot}),
        @('modules/ConsultantReview.psm1','$plan=$Snapshot.Plan',{Save-NoticePoint Ledger $Snapshot})
    )) {
        $scriptPath=Join-Path $Tree $probe[0]
        $site=@(Select-String -LiteralPath $scriptPath -SimpleMatch $probe[1])
        if ($site.Count -ne 1) {throw "Ambiguous probe $($probe[1])"}
        $null=Set-PSBreakpoint -Script $scriptPath -Line $site[0].LineNumber -Action ([scriptblock]::Create($probe[2].ToString()))
    }
}

function Get-NoticeCapture($Folder,$Private,$Profile,$Stamp) {
    $file="M365_RemediationPlan_$Stamp.html"
    $published=Join-Path $Folder $file
    if ((Get-FileHash $published).Hash -cne (Get-FileHash "$Private/archive/$file").Hash) {throw 'Substituted report'}
    $manifest=Get-Content "$Private/manifest.json" -Raw | ConvertFrom-Json -AsHashtable -Depth 60 -DateKind String
    $q=Get-LoaReviewQuestions $manifest
    $reports=Read-ReviewReports $Folder -Secure:($Profile -eq 'Secure')
    $plan=& (Get-Module ConsultantReview) {param($p) Read-ReviewPlan $p} $published
    $safety=$manifest.Safety
    $audit=@(Import-Csv "$Private/archive/M365_LicenseOptimization_$Stamp.csv")
    $cards=@($global:r0Cards|ForEach-Object {$_|ConvertFrom-Json -AsHashtable -DateKind String -Depth 60})
    $pilot=@(for($i=0;$i -lt $audit.Count;$i++){if($audit[$i].'User Principal Name' -ceq $global:CaTest.Users[7]){$i+1}})
    if ($pilot.Count -ne 1){throw 'Missing unique pilot'}
    $identity=foreach ($account in $manifest.Accounts) {
        $proof=$safety.Proof[$account.Row-1]
        $id=$audit[$account.Row-1].'User Principal Name'
        $found=@($cards|Where-Object Account -CEQ $id)
        if ($found.Count -ne 1){throw 'Ambiguous row'}
        $card=$found[0]
        if ($card.Producers.Count -ne $card.Items.Count -or $card.Producers -contains '' -or
            ($card.Producers -join ',') -cne ($account.Findings.Producer -join ',') -or
            ($card.Items.Tag -join ',') -cne ($account.Findings.Tag -join ',')) {throw 'Producer or occurrence mismatch'}
        if ($account.AccountKey -cne $proof.AccountKey -or $account.RowHash -cne $proof.RowHash) {throw 'Proof identity'}
        $account.AccountKey
    }
    if (@($identity|Sort-Object -Unique).Count -ne $manifest.Accounts.Count) {throw 'Duplicate account'}
    $projection=Get-Plan2Projection $manifest $global:noticeSource $global:noticeRows $plan $pilot[0]
    $result=& (Get-Module ConsultantReview) {
        param($snapshot,$m,$path,$publishedPlan)
        $rows=@(Import-Csv $path)
        $replay=Get-ReviewReplayDigest $m.Accounts $publishedPlan $m.Safety.Facts
        if ($replay -cne $m.Safety.Digest -or (Get-ReviewCanonicalHash @($m.Safety.Digest,$m.Safety.SourceDigest,$m.Safety.Proof)) -cne $m.Safety.ProofHash) {throw 'Invalid evidence'}
        $original=New-ReviewSafetyLedger $snapshot $m.Accounts $rows $publishedPlan
        $canonical=Get-ReviewCanonicalHash $publishedPlan
        $publishedPlan.Totals.SavingsEUR=[decimal]$publishedPlan.Totals.SavingsEUR+0.01d
        if ((Get-ReviewReplayDigest $m.Accounts $publishedPlan $m.Safety.Facts) -ceq $m.Safety.Digest) {throw 'Undetected replay change'}
        $bad=New-ReviewSafetyLedger $snapshot $m.Accounts $rows $publishedPlan
        @{Original=$canonical; Readback=@($original.Proof.PlanMatches);CentFault=@($bad.Proof.PlanMatches)}
    } $global:noticeSource $manifest "$Private/archive/M365_LicenseOptimization_$Stamp.csv" $plan
    @{
        Private=$Private;Reports=$Folder;Stamp=$Stamp;Profile=$Profile
        Trace=$global:noticeTrace.ToArray(); Public=$global:noticeSource.Public
        Counts=$q.Counts;Held=@($q.HeldRows);Rules=@($q.Questions.Rule)
        Ledger=$safety; Recheck=$result; Findings=@($manifest.Accounts|ForEach-Object {,@($_.Findings.Tag)})
        Cards=$cards;PilotRow=$pilot[0];Plan2Projection=$projection
        Rendered=$reports
    }
}
