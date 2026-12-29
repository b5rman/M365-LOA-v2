BeforeAll {
    Import-Module "$PSScriptRoot/../modules/RemediationEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/RemediationText.psm1" -Force -ErrorAction Stop
    $catalog = Import-RemediationActions "$PSScriptRoot/../remediation/RemediationActions.json"
    function New-AdvisoryMember($Tag, $Index = 1) {
        [pscustomobject]@{
            'All Tags' = $Tag
            'User Principal Name' = "position$Index"
            'Display Name' = "Position $Index"
            'Savings Breakdown' = ''
            'Estimated Annual Savings (EUR)' = '0'
            'Estimated Compliance Cost (EUR)' = '0'
            Assessment = 'Original assessment.'
            'Assessment Details' = 'Reviewed evidence.'
            'Mailbox Size (MB)' = '123'
            'Exchange: Received' = '0'
        }
    }
    function New-AdvisoryPlan($Rows) {
        Build-RemediationPlan -UserRows $Rows -ActionData $catalog -IncludePresentation
    }
    function Get-AdvisoryPackages($Plan) {
        @($Plan.Phases | ForEach-Object { $_.Packages }) + @($Plan.ComplianceLane)
    }
}

Describe 'Advisory remediation outcomes' {
    It 'keeps device protections in place without prescribing an exception or adding cost' {
        $raw=New-AdvisoryPlan @((New-AdvisoryMember DEVICE_ACCOUNT))
        $original=$raw | ConvertTo-Json -Depth 50
        $packages=@(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan $raw))
        $packages.Count | Should -Be 1
        $package=$packages[0]
        $package.SavingsEUR | Should -Be 0
        $package.Display.Status | Should -BeExactly Reviewed
        $package.Display.Title | Should -BeExactly 'Review policies for device accounts'
        $package.Display.Lead | Should -Match 'sign-in.*mail protection'
        $package.Display.Actions -join ' ' | Should -Match 'where a policy applies.*consider.*licensing'
        $package.Display.Actions -join ' ' | Should -Not -Match 'exclu|rescope'
        $package.Display.Verify | Should -Match 'loss of protection.*approval from the policy owner'
        ($raw | ConvertTo-Json -Depth 50) | Should -BeExactly $original
    }
    It 'offers the outcome and its condition for <Tag> on <Size> accounts' -ForEach @(
        @{ Tag='DISABLED_ACCOUNT'; Size=2; Title='recover'; Outcome='consider.*recover'; Condition='preserv.*data and services' }
        @{ Tag='NEVER_SIGNED_IN'; Size=1; Title='release.*sign-in record'; Outcome='consider.*releas'; Condition='history alone.*start was cancel' }
        @{ Tag='DORMANT'; Size=6; Title='recover'; Outcome='consider.*recover'; Condition='seasonal work' }
        @{ Tag='DORMANT_ADMIN'; Size=2; Title='privileged'; Outcome='consider.*recover'; Condition='separate approval' }
        @{ Tag='ONBOARDING_WATCH'; Size=3; Title='keep'; Outcome='keep.*access'; Condition='representative working period' }
        @{ Tag='CA_COMPLIANCE'; Size=1; Title='Conditional Access'; Outcome='consider.*Entra ID P1'; Condition='where.*applies.*coverage.*missing' }
        @{ Tag='RISK_CA_COMPLIANCE'; Size=1; Title='risk'; Outcome='consider.*Entra ID P2'; Condition='where.*applies.*coverage.*missing' }
        @{ Tag='CA_MDO_COMBINED'; Size=1; Title='sign-in and mail'; Outcome='separately'; Condition='preserve.*protection' }
        @{ Tag='GUEST_REVIEW'; Size=1; Title='sponsor'; Outcome='consider.*releas'; Condition='sponsor' }
        @{ Tag='STALE_SIGNIN'; Size=1; Title='access'; Outcome='keep.*access'; Condition='activity' }
    ) {
        $raw = New-AdvisoryPlan @(foreach ($i in 1..$Size) { New-AdvisoryMember $Tag $i })
        $packages = @(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan $raw))
        $packages.Count | Should -Be 1
        $packages[0].UserCount | Should -Be $Size
        $display = $packages[0].Display
        $display.Status | Should -Be Reviewed
        $display.Title | Should -Match $Title
        $display.Lead | Should -Match $Outcome
        $display.Lead | Should -Match $Condition
    }

    It 'keeps held members out of the recovery instruction without guessing a count' {
        $one=New-AdvisoryMember DORMANT
        $one.Assessment='Exchange Online mailbox data is not available for this account, so hold status could not be verified.'
        $plan=New-AdvisoryPlan @($one,(New-AdvisoryMember DORMANT 2))
        $lead=@(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan $plan))[0].Display.Lead
        $lead | Should -Match 'until the records owner'
        $lead | Should -Match 'only.*retention.*services'
    }
    It 'keeps retention protection beside the sponsor decision when Exchange was unavailable' {
        $member=New-AdvisoryMember GUEST_REVIEW
        $member.Assessment='Exchange Online mailbox data is not available for this account, so hold status could not be verified.'
        $plan=New-AdvisoryPlan @($member)
        $lead=@(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan $plan))[0].Display.Lead
        $lead|Should -Match 'sponsor.*hold and retention'
    }
    It 'preserves replacement as a separate outcome for a guest' {
        $member=New-AdvisoryMember GUEST_REVIEW
        $member.'Assessment Details'='The guest may need a replacement plan.'
        $plan=New-AdvisoryPlan @($member)
        $lead=@(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan $plan))[0].Display.Lead
        $lead|Should -Match 'replac'
        $lead|Should -Match 'sponsor'
    }
    It 'limits the incoming mail observation to measured members and retains the hold warning' {
        $first = New-AdvisoryMember DISABLED_ACCOUNT
        $first.'Exchange: Received' = '3'
        $other = New-AdvisoryMember DISABLED_ACCOUNT 2
        $other.'Exchange: Received' = ''
        $other.Assessment = 'Exchange Online mailbox data is not available for this account, so hold status could not be verified.'
        $raw = New-AdvisoryPlan @($first,$other)
        $display = @(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan $raw))[0].Display
        $display.Lead | Should -Match '^The audit could not verify hold or retention'
        $display.Lead | Should -Match 'Incoming mail was recorded for 1 of 2 accounts'
        $display.Lead | Should -Not -Match 'no incoming mail'
    }

    It 'retains the original instructions on missing or mismatched member evidence' {
        $source = @(Get-AdvisoryPackages (New-AdvisoryPlan (New-AdvisoryMember DISABLED_ACCOUNT)))[0]
        $source.DisplayEvidence.Counts.Total = 3
        $mismatch = Get-LoaRemediationText -Package $source -Track Savings
        $mismatch.Title | Should -Not -Match 'recover'
        $source.PSObject.Properties.Remove('DisplayEvidence')
        $fallback = Get-LoaRemediationText -Package $source -Track Savings
        $fallback.Status | Should -Be Fallback
        $fallback.Title | Should -BeExactly $source.Action
        ($fallback.Actions -join '|') | Should -BeExactly ($source.Steps -join '|')
    }

    It 'retains both members and the same reviewed outcome for <First> and <Second> in either order' -ForEach @(
        @{ First='ARCHIVE_WASTE'; Second='REDUNDANT_ARCHIVE' }
        @{ First='ENTRA_SUITE_OVERLAP'; Second='ENTRA_BUNDLE' }
        @{ First='BIZ_BASIC_REVIEW'; Second='BIZ_DOWNGRADE' }
        @{ First='FRANKENSTEIN'; Second='FRANKENSTEIN_FRONTLINE' }
    ) {
        $one = New-AdvisoryMember $First
        $two = New-AdvisoryMember $Second 2
        $left = @(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan (New-AdvisoryPlan @($one,$two))))
        $right = @(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan (New-AdvisoryPlan @($two,$one))))
        foreach ($packages in $left,$right) {
            $packages.Count | Should -Be 1
            $packages[0].UserCount | Should -Be 2
            $packages[0].Display.Status | Should -Be Reviewed
        }
        $left[0].Display.Title | Should -BeExactly $right[0].Display.Title
        $left[0].Display.Lead | Should -BeExactly $right[0].Display.Lead
    }

    It 'retains <Unit> scope and custom prerequisites for <Tag>' -ForEach @(
        @{ Tag='UNASSIGNED_POOL'; Unit='license product' }
        @{ Tag='TEAMS_ROOMS_BASIC'; Unit='room license' }
    ) {
        $package = [pscustomobject]@{
            Tags=@($Tag); Prerequisites=@('Preserve local approval.'); VerificationQuestion='Is approval recorded?'
        }
        $display = Get-LoaRemediationText -Package $package -Track Savings
        $display.Status | Should -Be Reviewed
        $display.ScopeUnit | Should -BeExactly $Unit
        $display.Checks | Should -Contain 'Preserve local approval.'
        $display.Question | Should -BeExactly 'Is approval recorded?'
    }

    It 'keeps the security owner approval and custom instructions for a combined coverage decision' {
        $row = New-AdvisoryMember CA_MDO_COMBINED
        $row.'Estimated Compliance Cost (EUR)' = '45'
        $plan = New-AdvisoryPlan $row
        $plan.ComplianceLane[0].Prerequisites += 'Preserve local approval.'
        $plan.ComplianceLane[0].VerificationQuestion = 'Is approval recorded?'
        $pkg = (ConvertTo-LoaRemediationDisplayPlan $plan).ComplianceLane[0]
        $pkg.Display.Checks | Should -Contain 'Preserve local approval.'
        $pkg.Display.Question | Should -BeExactly 'Is approval recorded?'
        ($pkg.Display.Checks -join ' ') | Should -Match 'security owner approval'
        $pkg.ComplianceCostEUR | Should -Be 45
        $pkg.SavingsEUR | Should -Be 0
    }

    It 'does not promote a deferred member or attribute a booked amount to a protected member' {
        $held = New-AdvisoryMember BUNDLE_OPPORTUNITY
        $held | Add-Member NoteProperty 'Admin Privilege Level' 'High'
        $booked = New-AdvisoryMember BUNDLE_OPPORTUNITY 2
        $booked.'Estimated Annual Savings (EUR)' = '27.72'
        $booked.'Savings Breakdown' = 'BUNDLE_OPPORTUNITY=27.72'
        $rows = @($held,$booked) + @(foreach ($i in 3..5) {
            $deferred = New-AdvisoryMember DORMANT $i
            $deferred | Add-Member NoteProperty 'Remediation Ineligible Tags' 'DORMANT'
            $deferred
        })
        $packages = @(Get-AdvisoryPackages (ConvertTo-LoaRemediationDisplayPlan (New-AdvisoryPlan $rows)))
        $packages.Count | Should -Be 1
        $packages[0].Tags | Should -Contain BUNDLE_OPPORTUNITY
        $packages[0].UserCount | Should -Be 2
        $packages[0].SavingsEUR | Should -Be 27.72d
        $packages[0].Display.Lead | Should -Match '1 account contributes savings.*1 account remains under review with no savings included'
        $packages[0].Display.Actions | Should -Match 'high-privilege'
    }

    It 'keeps all 97 raw plans, lanes, members and verified instructions intact' {
        $catalog.Actions.Count | Should -Be 97
        foreach ($tag in $catalog.Actions.Keys) {
            $raw = New-AdvisoryPlan (New-AdvisoryMember $tag)
            $before = ConvertTo-Json $raw -Depth 50 -Compress
            $view = ConvertTo-LoaRemediationDisplayPlan $raw
            (ConvertTo-Json $raw -Depth 50 -Compress) | Should -BeExactly $before -Because $tag
            @($view.ComplianceLane).Count | Should -Be @($raw.ComplianceLane).Count -Because $tag
            $source = @(Get-AdvisoryPackages $raw)
            $copy = @(Get-AdvisoryPackages $view)
            $source.Count | Should -Be 1 -Because $tag
            $copy.Count | Should -Be 1 -Because $tag
            $display = $copy[0].Display
            $display.Status | Should -Be Reviewed -Because $tag
            $display.Title | Should -Not -BeNullOrEmpty -Because $tag
            $display.Lead | Should -Not -BeNullOrEmpty -Because $tag
            ($display.Checks -join '|') | Should -BeExactly ($copy[0].Prerequisites -join '|') -Because $tag
            [string]$display.Question | Should -BeExactly ([string]$copy[0].VerificationQuestion) -Because $tag
            foreach ($key in 'Action','Tags','Users','UserCount','Steps','SavingsEUR','ComplianceCostEUR','RiskClass','Phase','EffortHours','Band') {
                (ConvertTo-Json -InputObject $copy[0].$key -Depth 25 -Compress) | Should -BeExactly (ConvertTo-Json -InputObject $source[0].$key -Depth 25 -Compress) -Because "$tag $key"
            }
        }
    }
}
