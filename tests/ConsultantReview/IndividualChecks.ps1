# Distinguish findings, independent coverage obligations, observations and report gaps.
# Synthetic report positions only. Never infer a common cause from the tag.
function Get-IndividualDisposition($Manifest,$Queue) {
    $reasons=@{
        NoApprovedRule='Excluded';NoIndependentQuestion='Excluded';ObservedRouting='Known'
        NumberProtection='Dependency-held';ReviewDependency='Dependency-held';CallType='Dependency-held'
        EntitlementUnverified='Dependency-held';IncompleteEvidence='Recollect'
        InconsistentActivity='Recollect';ConflictingEvidence='Recollect'
    }
    $entries=@($Queue.Unsupported)+@($Queue.Excluded)+@($Queue.Links)
    $findings=@($Manifest.Accounts|ForEach-Object {$_.Findings})
    $findings.Count|Should -Be $Queue.Counts.Considered
    @($entries.OccurrenceKey|Sort-Object -Unique).Count|Should -Be $findings.Count
    foreach($f in $findings) {
        $items=@($entries|Where-Object OccurrenceKey -CEQ $f.OccurrenceKey)
        @($items|Where-Object {$_['Reason'] -cne 'EntitlementUnverified'}).Count|Should -Be 1
        foreach($item in $items) {
            $item.AccountKey|Should -BeExactly $f.AccountKey
            $item.Position|Should -Be $f.Position
            if ($item['QuestionKey']) {
                $reason=$f.Reason
                $class='Human-answerable'
                $reason|Should -BeIn 'PhoneRoute','Plan2Need','PremiumAccess'
            } else {
                $reason=$item.Reason
                $class=$reasons[$reason]
                $class|Should -Not -BeNullOrEmpty
            }
            [ordered]@{Row=$item.Row;Position=$f.Position;Primary=$f.Winner;Producer=$f.Producer
                Tag=$f.Tag;Reason=$reason;Disposition=$class}
        }
    }
    foreach($marker in $Queue.Unlinked) {
        [ordered]@{Row=$marker.Row;Reason=$marker.Dimension;Disposition='Unlinked'}
    }
    foreach($gap in $Queue.Gaps) {
        [ordered]@{Reason=$gap.Source;Disposition='Recollect'}
    }
}

function Invoke-IndividualSubmission($Capture,$Tree,$Target,$Answers,[switch]$Preview,[switch]$Conflict) {
    $revision=if ($Preview){0}else{1}
    $confirmed=if ($Conflict) {0} else {$Answers.Count}
    $open=if ($Answers.Count -eq 2 -or $Answers.ContainsKey('PremiumAccess')) {2} else {3}
    $conflicts=[int][bool]$Conflict
    $folder=$Capture.Private
    $expected=if($Conflict){'Reconcile'}elseif($Preview){'Validated'}else{'Published'}
    if ($Capture.Profile -eq 'Secure') {
        $result=Invoke-IsolatedPlanReview $Tree {
            param($path,$dest,$check)
            if ($check) { Invoke-LoaConsultantReview Validate $path }
            else { Invoke-LoaConsultantReview Apply $path -Destination $dest }
        } @{path=$folder;dest=$Target;check=[bool]$Preview}
        $result.Outcome|Should -BeExactly $expected
        $result.Revision|Should -Be $revision
        $result.Confirmed|Should -Be $confirmed
        $result.Open|Should -Be $open
        $result.Conflicts|Should -Be $conflicts
    } else {
        $extra=@()
        if ($Preview) { $extra+='-ValidateReviewOnly' }
        $log=& "$PSHOME/pwsh.exe" -NoProfile -File "$Tree/Invoke-LOAReportRegeneration.ps1" -SourceFolder (Get-Item "$Tree/live").FullName -RunStamp $Capture.Stamp -ConsultantReviewFolder $folder -Destination $Target @extra 2>&1
        $LASTEXITCODE|Should -Be $(if($Conflict){2}else{0}) -Because ($log -join ' ')
        ($log -join ' ')|Should -Match "Review $expected\. Revision $revision\. Confirmed $confirmed\. Open $open\. Conflicts $conflicts\."
    }
    if ($Preview -or $Conflict) { Test-Path $Target|Should -BeFalse }
}

# Expected edits for these specific archived examples, independent of the product formatter.
# In particular the unconfirmed second finding must survive verbatim.
function Get-IndividualText($Original,$Answers,$Outcomes) {
    $expected=@{}
    if ($Answers.ContainsKey('PremiumAccess')) {
        $question='Consider checking whether continued access is needed and what entitlement covers it.'
        foreach ($field in 'AssessmentSummary','AssessmentDetails') {
            $Original[$field].Split($question,[StringSplitOptions]::None).Count|Should -Be 2
            $expected[$field]=$Outcomes.PremiumAccess.Yes+' '+$Original[$field].Replace($question,'Licence coverage still needs checking.')
        }
        return $expected
    }
    if ($Answers.ContainsKey('PhoneRoute')) {
        $phone=$Outcomes.PhoneRoute[$Answers.PhoneRoute]+' Number assignment, shared lines and service requirements still need checking.'
    }
    $details=$Original.AssessmentDetails -split ' \| '
    $details.Count|Should -Be 2
    if (!$Answers.ContainsKey('PhoneRoute')) {
        $lead='Teams Phone is a separate service. Ask the administrator whether another provider handles calls.'
        $Original.AssessmentSummary.StartsWith($lead,[StringComparison]::Ordinal)|Should -BeTrue
        $plan=$Outcomes.Plan2Need.No
        $history='SharePoint activity could not be verified for the last 90 days. A smaller plan still depends on other requirements.'
        $expected.AssessmentSummary="$lead $plan $history"
        $expected.AssessmentDetails="$($details[0]) | For review — $plan Holds Office 365 E1 which includes SharePoint Plan 2. $history"
    } elseif ($Answers.PhoneRoute -eq 'No') {
        $phone+=' Check whether a PSTN route is configured. Actual call activity remains uncertain.'
        $lead='Teams Phone is a separate service. Ask the administrator whether another provider handles calls.'
        $Original.AssessmentSummary.StartsWith($lead,[StringComparison]::Ordinal)|Should -BeTrue
        $expected.AssessmentSummary=$phone+$Original.AssessmentSummary.Substring($lead.Length)
        $expected.AssessmentDetails="$phone $($Original.AssessmentDetails)"
    } else {
        $history='No SharePoint file activity was recorded in 90 days. Any change must preserve these features.'
        $plan=$Outcomes.Plan2Need.Yes
        $expected.AssessmentSummary="$phone $plan $history"
        $expected.AssessmentDetails="$phone $($details[0]) | For review — $plan Holds Office 365 E1 which includes SharePoint Plan 2. $history"
    }
    $expected
}

function Assert-IndividualPublication($Capture,$Target,$Answers,$Outcomes,$Started) {
    $files=@(Get-ChildItem $Target -Recurse -File -Filter 'M365_*')
    $names=@('OptimizationHeatmap.html','RemediationPlan.html','LicenseAssessment.xlsx')
    if ($Capture.Profile -eq 'Standard') { $names+=@('AssessmentReport.docx','RemediationProposal.docx') }
    $expectedNames=foreach ($name in $names) {
        $base,$extension=$name.Split('.')
        "M365_${base}_$($Capture.Stamp).$extension"
    }
    @($files.Name|Sort-Object)|Should -BeExactly @($expectedNames|Sort-Object)
    @($files|Where-Object Length -eq 0)|Should -BeNullOrEmpty
    $pilot=(New-ReviewFixture).Users[7]
    $user=$Capture.Rendered.'OptimizationHeatmap.USERS'|Where-Object UPN -CEQ $pilot
    $approved=Get-IndividualText $user $Answers $Outcomes
    $folder=@($files.DirectoryName|Sort-Object -Unique)
    $folder.Count|Should -Be 1
    $after=Read-ReviewReports $folder[0] -Secure:($Capture.Profile -eq 'Secure')
    $dates=@($Started,[datetime]::Today)|ForEach-Object {$_.ToString('dd MMM yyyy',[cultureinfo]::InvariantCulture)}
    Assert-IndividualReports $Capture $after $pilot $approved $Answers @($dates)
}
