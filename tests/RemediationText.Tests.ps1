BeforeAll {
    Import-Module "$PSScriptRoot/../modules/RemediationEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot/../modules/RemediationText.psm1" -Force -ErrorAction Stop
    $catalog = Import-RemediationActions "$PSScriptRoot/../remediation/RemediationActions.json"
    $examples = Get-Content "$PSScriptRoot/fixtures/RemediationExamples.json" -Raw | ConvertFrom-Json -AsHashtable
    function New-MemberRow($tags,$amount='0',$breakdown='',$id='a',[switch]$Reviewed) {
        $row=[pscustomobject]@{
            'All Tags'=$tags; 'User Principal Name'="$id@example.invalid"; 'Display Name'=$id
            'Savings Breakdown'=$breakdown; 'Estimated Annual Savings (EUR)'=$amount
            'Estimated Compliance Cost (EUR)'='0'; Assessment='Raw text'
        }
        if ($Reviewed) {
            $row | Add-Member NoteProperty 'Assessment Details' 'Reviewed evidence.'
            $row | Add-Member NoteProperty 'Mailbox Size (MB)' '123'
        }
        $row
    }
    function New-PackagePlan($rows) {
        Build-RemediationPlan -UserRows $rows -ActionData $catalog -IncludePresentation
    }
    $phone = New-MemberRow 'TEAMS_PHONE_RIGHTSIZE;ENTRA_P2_DOWNGRADE' '107.16' 'TEAMS_PHONE_RIGHTSIZE=74.40;ENTRA_P2_DOWNGRADE=32.76'
    $single = New-MemberRow 'TEAMS_PHONE_RIGHTSIZE' '74.40' 'TEAMS_PHONE_RIGHTSIZE=74.40' b
    $room = New-MemberRow 'DUPLICATE;ROOM_EQUIPMENT' '15' 'DUPLICATE=12;ROOM_EQUIPMENT=3' r
    $regular = New-MemberRow 'DUPLICATE' '24' 'DUPLICATE=24' s
}
Describe 'Reviewed remediation packages' {
    It 'Defender-only advice separates protected and ordinary members in <Shape> packages' -ForEach @(
        @{Shape='confirmed'; High=$true; Open=$false; Others=0}
        @{Shape='unresolved'; High=$false; Open=$true; Others=0}
        @{Shape='mixed'; High=$true; Open=$true; Others=1}
        @{Shape='reversed'; High=$true; Open=$true; Others=1}
        @{Shape='ordinary'; High=$false; Open=$false; Others=1}
    ) {
        $rows = @(
            if ($High) {
                $member = New-MemberRow -tags 'MDO_COMPLIANCE' -id high -Reviewed
                $member | Add-Member NoteProperty 'Admin Privilege Level' 'High'
                $member
            }
            if ($Open) {
                $member = New-MemberRow -tags 'MDO_COMPLIANCE' -id open -Reviewed
                $member | Add-Member NoteProperty 'Missing Data Sources' 'AdminRoles; AdminRolesHighPriv'
                $member
            }
            if ($Others) { New-MemberRow -tags 'MDO_COMPLIANCE' -id other -Reviewed }
        )
        if ($Shape -eq 'reversed') { [array]::Reverse($rows) }
        foreach ($row in $rows) { $row.'Estimated Compliance Cost (EUR)' = 20.76d }
        $raw = New-PackagePlan $rows
        $view = ConvertTo-LoaRemediationDisplayPlan $raw
        foreach ($plan in $raw,$view) {
            $plan.ComplianceLane.Count | Should -Be 1
            $pkg = $plan.ComplianceLane[0]
            $pkg.UserCount | Should -Be $rows.Count
            $pkg.ComplianceCostEUR | Should -Be ($rows.Count * 20.76d)
            if ($Shape -eq 'ordinary') {
                $pkg.Steps | Should -Match 'exclu'
                continue
            }
            ($pkg.Prerequisites -join ' ') | Should -Match 'mail protection'
            ($pkg.Prerequisites -join ' ') | Should -Not -Match 'rescope|sign-in'
            $pkg.Steps | Should -Match 'Defender for Office 365 Plan 1'
            $pkg.Steps | Should -Not -Match 'exclu|sign-in|Entra ID'
            if ($Others) { $pkg.Steps | Should -Match 'other account.*policy scope' }
            else { $pkg.Steps | Should -Not -Match 'policy scope' }
        }
        if ($Shape -ne 'ordinary') { ($pkg.Display.Actions -join ' ') | Should -Be $pkg.Steps }
    }

    It '278 privilege guard keeps <_> reviews beside paid members without crediting them' -ForEach @('High','OpenHigh') {
        $review = New-MemberRow 'NEVER_ACTIVATED;BUNDLE_OPPORTUNITY;CA_COMPLIANCE' -Reviewed
        if ($_ -eq 'High') { $review | Add-Member NoteProperty 'Admin Privilege Level' 'High' }
        else { $review | Add-Member NoteProperty 'Missing Data Sources' 'AdminRoles; AdminRolesHighPriv' }
        $review.'Estimated Compliance Cost (EUR)' = '76.92'
        $paid = New-MemberRow -tags 'BUNDLE_OPPORTUNITY' -amount '27.72' -breakdown 'BUNDLE_OPPORTUNITY=27.72' -id b -Reviewed
        $paid | Add-Member NoteProperty 'Admin Privilege Level' 'High'
        $other = New-MemberRow -tags 'BUNDLE_OPPORTUNITY' -id c -Reviewed
        $plan = New-PackagePlan @($review,$paid,$other)
        $view = ConvertTo-LoaRemediationDisplayPlan $plan
        $pkg = $view.Phases.Packages | Where-Object { $_.Tags -contains 'BUNDLE_OPPORTUNITY' }
        $pkg.UserCount | Should -Be 2
        $pkg.Users.Name | Should -Contain 'a'
        $pkg.Users.Name | Should -Contain 'b'
        $pkg.SavingsEUR | Should -Be 27.72d
        $pkg.Steps | Should -Match 'Apps for enterprise.*high-privilege'
        $pkg.Display.Actions | Should -Match 'high-privilege'
        $pkg.Display.Lead | Should -Match '1 account.*savings.*1 account.*review'
        $pkg.Steps | Should -Match '1 account.*savings.*1 account.*review'
        $pkg.Steps | Should -Match 'before releasing'
        $view.ComplianceLane[0].ComplianceCostEUR | Should -Be 76.92d
        $view.ComplianceLane[0].Steps | Should -Not -Match 'exclud|rescope'
        ($view.ComplianceLane[0].Display | ConvertTo-Json) | Should -Not -Match 'exclud|exception|reduction in protection'
    }

    It '278 privilege guard uses a singular verb for one protected member among three' {
        $rows = foreach ($id in 'a','b','c') {
            $member = New-MemberRow -tags 'CA_COMPLIANCE' -id $id -Reviewed
            if ($id -eq 'a') { $member | Add-Member NoteProperty 'Admin Privilege Level' 'High' }
            $member.'Estimated Compliance Cost (EUR)' = 76.92d
            $member
        }
        $view = ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $rows)
        $view.ComplianceLane[0].Display.Lead | Should -Match '1 of 3 accounts has confirmed'
        $view.ComplianceLane[0].Steps | Should -Match 'other 2 accounts'
    }

    It '278 privilege guard scopes <Tag> advice to protected members in either order' -ForEach @(
        @{ Tag='CA_COMPLIANCE'; Cost=76.92d; License='P1' }
        @{ Tag='RISK_CA_COMPLIANCE'; Cost=109.68d; License='P2' }
        @{ Tag='CA_MDO_COMBINED'; Cost=97.68d; License='Defender' }
    ) {
        $high = New-MemberRow -tags $Tag -id high -Reviewed
        $high | Add-Member NoteProperty 'Admin Privilege Level' 'High'
        $open = New-MemberRow -tags $Tag -id open -Reviewed
        $open | Add-Member NoteProperty 'Missing Data Sources' 'AdminRoles; AdminRolesHighPriv'
        $ordinary = New-MemberRow -tags $Tag -id ordinary -Reviewed
        foreach ($member in $high,$open,$ordinary) { $member.'Estimated Compliance Cost (EUR)' = $Cost }
        foreach ($first in $true,$false) {
            $rows = if ($first) { $high,$open,$ordinary } else { $ordinary,$open,$high }
            $raw = New-PackagePlan $rows
            $view = ConvertTo-LoaRemediationDisplayPlan $raw
            foreach ($plan in $raw,$view) {
                $plan.ComplianceLane.Count | Should -Be 1
                $pkg = $plan.ComplianceLane[0]
                $pkg.UserCount | Should -Be 3
                $pkg.ComplianceCostEUR | Should -Be ($Cost * 3)
                $pkg.Steps | Should -Match '2 accounts.*high-privilege.*protection'
                $pkg.Steps | Should -Match 'other account.*policy scope'
                $pkg.Steps | Should -Match $License
            }
            $pkg.Display.Actions -join ' ' | Should -Be $pkg.Steps
            $pkg.Display.Lead | Should -Match '2 of 3 accounts have confirmed'
        }
    }

    It '278 privilege guard keeps the zero review ahead of every other routable zero tag' {
        $defs = (Get-Content "$PSScriptRoot/../remediation/RemediationActions.json" -Raw | ConvertFrom-Json -AsHashtable).Actions
        $rows = @(foreach ($tag in $defs.Keys) {
            if ($tag -eq 'BUNDLE_OPPORTUNITY' -or $defs[$tag].Lane -eq 'Compliance') { continue }
            $row = New-MemberRow -tags "$tag;BUNDLE_OPPORTUNITY" -id $tag -Reviewed
            $row | Add-Member NoteProperty 'Admin Privilege Level' 'High'
            $row
        })
        $rows.Count | Should -BeGreaterThan 50
        $pkg = (New-PackagePlan $rows).Phases.Packages | Where-Object { $_.Tags -contains 'BUNDLE_OPPORTUNITY' }
        $pkg.UserCount | Should -Be $rows.Count
        $pkg.SavingsEUR | Should -Be 0
    }

    It '278 privilege guard respects paid claims and explicit exclusions' {
        $paid = New-MemberRow -tags 'BUNDLE_OPPORTUNITY;DUPLICATE' -amount 12 -breakdown 'DUPLICATE=12' -Reviewed
        $blocked = New-MemberRow -tags 'NEVER_ACTIVATED;BUNDLE_OPPORTUNITY' -id blocked -Reviewed
        $blocked | Add-Member NoteProperty 'Remediation Ineligible Tags' 'BUNDLE_OPPORTUNITY'
        foreach ($item in $paid,$blocked) { $item | Add-Member NoteProperty 'Admin Privilege Level' 'High' }
        $plan = New-PackagePlan @($paid,$blocked)
        $plan.Phases.Packages.Tags | Should -Not -Contain 'BUNDLE_OPPORTUNITY'
        $plan.Phases.Packages.Tags | Should -Contain 'NEVER_ACTIVATED'
        ($plan.Phases.Packages | Where-Object { $_.Tags -contains 'DUPLICATE' }).SavingsEUR | Should -Be 12
    }

    It '278 privilege guard translates standard checks and preserves custom checks' {
        $review = New-MemberRow -tags 'BUNDLE_OPPORTUNITY' -Reviewed
        $review | Add-Member NoteProperty 'Admin Privilege Level' 'High'
        $raw = New-PackagePlan @($review)
        $p = $raw.Phases.Packages | Where-Object { $_.Tags -contains 'BUNDLE_OPPORTUNITY' }
        $p.Prerequisites += 'Local approval'
        $view = ConvertTo-LoaRemediationDisplayPlan $raw
        $pkg = $view.Phases.Packages | Where-Object { $_.Tags -contains 'BUNDLE_OPPORTUNITY' }
        $pkg.Display.Checks | Should -Contain 'Local approval'
        $pkg.Display.Checks -join ' ' | Should -Match '300.*Business Standard|Business Standard.*300'
        $pkg.Display.Checks -join ' ' | Should -Not -Match 'headroom'
        $pkg.Prerequisites | Should -Be $pkg.Display.Checks
        $p.Prerequisites -join ' ' | Should -Match 'headroom'
    }

    It 'checks all actions with measured member evidence in the reviewed plan' {
        # Expected substitutions for this measured fixture, independent of the display clone.
        # All other catalogue checks must survive verbatim. With-only entries supply
        # the check for an action whose catalogue has no prerequisites.
        $changes=@{
            ARCHIVE_WASTE=@{With=@('Confirm retained Plan 2 archive rights cover each archive and hold.')}
            AUTOMATION_ACCOUNT=@{
                Replace=@('No license removal where the mailbox carries a hold or retention marker (already verified by the audit -- accounts with a hold or retention marker are flagged Review-confidence in their assessment)')
                With=@('Keep the license if a hold or retention marker applies. The audit flags these accounts for review.')
            }
            BACKGROUND_SYNC=@{
                Replace=@('Zero interactive activity with only background OneDrive sync (likely an abandoned, powered-on device)')
                With=@('Preserve stored files and identify any service or device that still relies on the account.')
            }
            BIZ_DOWNGRADE=@{
                Replace=@('Web/mobile-only usage confirmed')
                With=@('Resolve unmeasured app use and confirm required protection and access immediately before a switch.')
            }
            BIZ_PREMIUM_WASTE=@{
                Replace=@('Business-family seat headroom for the Standard SKU')
                With=@('Allow for the proposed seats within the Business Standard limit.')
            }
            CA_MDO_COMBINED=@{
                Replace=@('Decision per population: license up or rescope')
                With=@('Consider licensing for sign-in and mail protection separately. A policy exception requires security owner approval for any loss of coverage.')
            }
            CA_COMPLIANCE=@{
                Replace=@('Decision: license up (Entra P1) or rescope the policy')
                With=@('Consider Microsoft Entra ID P1 coverage or a change to policy scope. Any reduction in protection requires explicit security owner approval.')
            }
            COPILOT_WATCHLIST=@{
                Replace=@('Adoption/training decision per user')
                With=@('Identify the work that depends on Copilot and any gaps in the usage evidence.')
            }
            CPC_NEVER_SIGNED_IN=@{With=@('Ask the user or manager about upcoming work.')}
            DEFENDER_OVERLAP=@{With=@('Check which Defender services remain enabled under E5.')}
            DEFENDER_REVIEW=@{
                Replace=@('Base SKU supports the Defender Suite (M365 E3 / Business Premium)')
                With=@('Confirm that the base license supports the Defender Suite (Microsoft 365 E3 or Business Premium).')
            }
            DISABLED_ACCOUNT=@{
                Replace=@('No hold or retention marker on the mailbox (already verified by the audit)')
                With=@('The audit found no hold or retention marker. Keep the license if a hold or retention requirement arises before release.', 'Assign an owner to preserve required content and any active phone or application service.')
            }
            DORMANT=@{
                Replace=@('Manager confirmation per user', 'Check leave/seasonal status with HR', 'No license removal where the mailbox carries a hold or retention marker (already verified by the audit -- users with a hold or retention marker in this package are flagged Review-confidence in their assessment and should retain the license)')
                With=@('Ask each manager whether the account is still needed.', 'Ask HR about leave or seasonal work.', 'Keep the license if a hold or retention marker applies. The audit flags these accounts for review.')
            }
            DORMANT_ADMIN=@{
                Replace=@('No license removal where the mailbox carries a hold or retention marker (already verified by the audit -- admins with a hold or retention marker are flagged Review-confidence in their assessment)')
                With=@('Keep the license if a hold or retention marker applies. The audit flags these accounts for review.')
            }
            DUPLICATE_REVIEW=@{
                Replace=@('Resolve unmapped SKU coverage manually first')
                With=@('Confirm which services the unidentified license covers.')
            }
            E3_TO_E1=@{
                Replace=@('Mailbox under 50 GB', 'User confirmation of no desktop need')
                With=@('Resolve unknown sizes and on-premises dependencies. Recheck the 50 GB limit, archive, retention and protection before switching.')
            }
            ENTRA_BUNDLE=@{With=@('Compare the assigned P2 and Governance licenses with Entra Suite.')}
            ENTRA_SUITE_OVERLAP=@{With=@('Verify Governance coverage and active Entra assignments.')}
            EXO_SHELFWARE=@{
                Replace=@('No hold or retention marker on the mailbox (already verified by the audit -- mailboxes with a hold or retention marker are excluded from this package)')
                With=@('Keep licenses for mailboxes with a hold or retention marker. Their assessments identify these separately.')
            }
            NEVER_ACTIVATED=@{
                Replace=@('Verify alternative Office routes (Cloud PC, Citrix)')
                With=@('Check whether Office is needed through a Cloud PC or Citrix.')
            }
            NEVER_SIGNED_IN=@{
                Replace=@('Confirm account is not pre-provisioned for planned onboarding', 'No license removal where the mailbox carries a hold or retention marker (already verified by the audit for accounts where Exchange Online data was collected; accounts with a hold or retention marker are demoted to Review)')
                With=@('Check whether the account is reserved for an upcoming start date.', 'Keep the license if a hold or retention marker applies. Check any mailbox without Exchange Online evidence before release.')
            }
            NO_ACTIVITY=@{
                Replace=@('Manager confirmation per user', 'Check Power Platform / Copilot web usage manually (invisible to reports)', 'No license removal or downgrade where the mailbox carries a hold or retention marker (already verified by the audit -- users with a hold or retention marker in this package are flagged Review-confidence in their assessment and should retain the license)')
                With=@('Ask each manager whether the account is still needed.', 'Check for Power Platform or Copilot web use outside the scope of the audit.', 'Keep the current license without downgrading if a hold or retention marker applies. The audit flags these accounts for review.')
            }
            OVERLAPPING=@{With=@('Compare the services enabled by the direct and group assignments.')}
            PBI_PRO_WASTE=@{With=@('Confirm the retained E5 assignment enables Power BI Pro.')}
            REDUNDANT_ARCHIVE=@{With=@('Confirm retained Plan 2 archive rights cover each archive and hold.')}
            RISK_CA_COMPLIANCE=@{
                Replace=@('Decision: license up (Entra P2) or remove risk conditions')
                With=@('Consider Microsoft Entra ID P2 coverage or, with security owner approval, removing risk conditions for specific exceptions. Preserve risk-based protection for everyone else.')
            }
            ROOM_EQUIPMENT=@{
                Replace=@('Resource account holds a non-room SKU alongside Teams Rooms')
                With=@('The resource account has another license alongside Teams Rooms.')
            }
            SHARED_MAILBOX=@{
                Replace=@('Mailbox under 50 GB', 'No hold or retention marker on the mailbox (already verified by the audit -- mailboxes with a hold or retention marker are reported separately in their per-user assessment and must retain the license)', 'No active archive in use')
                With=@('Keep licenses for mailboxes with a hold or retention marker. Their assessments identify these separately.', 'Recheck the 50 GB limit, archive and hold status immediately before release. Preserve required files separately.')
            }
            SHARED_MBX_CANDIDATE=@{
                Replace=@('No hold or retention marker on the mailbox (already verified by the audit)', 'Identify delegates/owners')
                With=@('The audit found no hold or retention marker. Keep the license if a hold or retention requirement arises before release.', 'Identify the mailbox owner and delegates.')
            }
            STALE_ACTIVATION=@{With=@('Ask the user which devices are still in use.')}
            STALE_SIGNIN=@{
                Replace=@('Workload activity exists -- verify the access route')
                With=@('The audit recorded activity. Identify how the account accesses these services.')
            }
            TEAMS_UNBUNDLING=@{
                Replace=@('EEA unbundled SKU availability for the suite')
                With=@('Confirm that the agreement offers the same suite without Teams in the EEA.')
            }
            VIRAL_CLEANUP=@{With=@('Compare each trial or self-service license with the paid suite.')}
            VISIO_SEEDED=@{With=@('Confirm the user needs only the included Visio web app.')}
        }
        $catalog.Actions.Count | Should -Be 96
        foreach ($tag in $catalog.Actions.Keys) {
            $raw=@($catalog.Actions[$tag].Prerequisites | Where-Object { $_ })
            $change=$changes[$tag]
            foreach ($original in $change.Replace) { $raw | Should -Contain $original -Because $tag }
            $expected=@($raw | Where-Object { $_ -cnotin $change.Replace })
            if ($change) { $expected+=$change.With }
            $plan=New-PackagePlan (New-MemberRow $tag -Reviewed)
            $source=@($plan.Phases | ForEach-Object { $_.Packages })+@($plan.ComplianceLane)
            $source[0].DisplayEvidence.Counts.Total | Should -Be 1 -Because $tag
            $view=ConvertTo-LoaRemediationDisplayPlan $plan
            $package=(@($view.Phases | ForEach-Object { $_.Packages })+@($view.ComplianceLane))[0]
            $package.Display.Status | Should -Be Reviewed -Because $tag
            $package.Display.Checks | Should -Not -BeNullOrEmpty -Because $tag
            $package.Display.Checks.Count | Should -Be $expected.Count -Because $tag
            $package.Prerequisites.Count | Should -Be $expected.Count -Because $tag
            foreach ($check in $expected) {
                $package.Display.Checks | Should -Contain $check -Because $tag
                $package.Prerequisites | Should -Contain $check -Because $tag
            }
            $package.Display.Actions | Should -Not -BeNullOrEmpty -Because $tag
            $package.Display.Verify | Should -Not -BeNullOrEmpty -Because $tag
            if ($tag -eq 'SHARED_MAILBOX') {
                $package.Display.Lead | Should -Match '123 MB'
                $package.Prerequisites -join ' ' | Should -Match 'archive and hold'
            }
        }
    }

    It 'retains the unverified hold check with member counts for <_>' -ForEach @('DISABLED_ACCOUNT','SHARED_MBX_CANDIDATE') {
        $row=New-MemberRow $_ -Reviewed
        $row.Assessment='Exchange Online mailbox data is not available for this account, so hold status could not be verified.'
        $plan=New-PackagePlan $row
        $source=@($plan.Phases | ForEach-Object { $_.Packages })[0]
        $source.DisplayEvidence.Counts.Total | Should -Be 1
        $package=@((ConvertTo-LoaRemediationDisplayPlan $plan).Phases | ForEach-Object { $_.Packages })[0]
        $package.Display.Status | Should -Be Reviewed
        $package.Display.Lead | Should -Match 'could not verify hold or retention'
        foreach ($checks in $package.Display.Checks,$package.Prerequisites) {
            $checks -join ' ' | Should -Match 'hold or retention marker.*could not be verified by the audit.*Exchange Online mailbox data is unavailable'
            $checks -join ' ' | Should -Not -Match 'already verified|audit found no hold'
        }
    }
    It 'keeps user confirmation of desktop Office needs in the E3 to E1 decision' {
        $plan=New-PackagePlan (New-MemberRow E3_TO_E1 -Reviewed)
        $package=@((ConvertTo-LoaRemediationDisplayPlan $plan).Phases | ForEach-Object { $_.Packages })[0]
        $package.Display.Question | Should -Match 'each user confirmed.*without desktop Office'
        $package.Display.Question | Should -Match 'mail, archive, security and SharePoint'
        $source=@($plan.Phases | ForEach-Object { $_.Packages })[0]
        $source.VerificationQuestion='Is project approval recorded?'
        $custom=@((ConvertTo-LoaRemediationDisplayPlan $plan).Phases | ForEach-Object { $_.Packages })[0]
        $custom.Display.Question | Should -BeExactly 'Is project approval recorded?'
        $custom.Display.Checks | Should -Contain 'User confirmation of no desktop need'
    }
    It 'keeps the <level> licensing and policy alternatives with approval for <tag>' -ForEach @(
        @{tag='RISK_CA_COMPLIANCE';level='P2';policy='risk conditions'}
        @{tag='CA_COMPLIANCE';level='P1';policy='policy scope'}
    ) {
        $row=New-MemberRow $tag -Reviewed
        $package=(ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $row)).ComplianceLane[0]
        $checks=$package.Prerequisites -join ' '
        $checks | Should -Match "$level.*(or|alternative).*$policy"
        $checks | Should -Match 'approv'
        $package.Display.Actions -join ' ' | Should -Not -Match '^Provide approved P2'
    }

    It 'preserves final questions and prerequisites for every action without reviewed details' {
        $examples.Count | Should -Be 70
        $defs = $catalog.Actions
        @($defs.Values | Group-Object Phase | Sort-Object Name | ForEach-Object Count) -join ',' | Should -Be '15,61,20'
        @($defs.Values | Where-Object { !$_.Prerequisites.Count }).Count | Should -Be 11
        foreach ($tag in $defs.Keys) {
            $plan = New-PackagePlan (New-MemberRow $tag)
            $view = ConvertTo-LoaRemediationDisplayPlan $plan
            $pkg = @($view.Phases | ForEach-Object { $_.Packages }) + @($view.ComplianceLane)
            $pkg.Count | Should -Be 1 -Because $tag
            $copy = $pkg[0].Display
            $copy.Status | Should -Be Reviewed -Because $tag
            $copy.Actions | Should -Not -BeNullOrEmpty
            $copy.Verify | Should -Not -BeNullOrEmpty
            $copy.Checks | Should -Not -BeNullOrEmpty -Because $tag
            foreach ($check in $pkg[0].Prerequisites) { $copy.Checks | Should -Contain $check }
            if ($pkg[0].VerificationQuestion) { $copy.Question | Should -BeExactly $pkg[0].VerificationQuestion }
            $copy | ConvertTo-Json | Should -Not -Match 'example.invalid'
        }
    }
    It 'leaves the deep plan intact, including raw instructions, members and unplanned entries' {
        $plan = New-PackagePlan @($phone,$single,$regular,$room,(New-MemberRow UNKNOWN 5))
        $before = $plan | ConvertTo-Json -Depth 40
        $view = ConvertTo-LoaRemediationDisplayPlan $plan
        $plan | ConvertTo-Json -Depth 40 | Should -BeExactly $before
        foreach ($change in @({ $p.Action = 'other' },{ [array]::Reverse($p.Users) },{ $p.RiskClass='new' },
                { $p.SavingsEUR+=0.01; $plan.Phases[1].Packages[0].SavingsEUR-=0.01 })) {
            $p = $plan.Phases[0].Packages[0]
            $baseline = $plan | ConvertTo-Json -Depth 40
            & $change
            $plan | ConvertTo-Json -Depth 40 | Should -Not -BeExactly $baseline
        }
    }
    It 'R13 and R20 require coverage before removal' {
        $pkg = (New-PackagePlan (New-MemberRow $examples.R13)).Phases.Packages
        $copy = Get-LoaRemediationText $pkg Savings
        $copy.Actions[0] | Should -Match 'only if.*group.*every required service'
        $copy.Lead | Should -Match 'direct'
        $pkg = (New-PackagePlan (New-MemberRow $examples.R20)).Phases.Packages
        (Get-LoaRemediationText $pkg Savings).Lead | Should -Match 'full estimate.*other paid'
    }
    It 'R62 and R63 use the engine attribution branch, never a package-wide second change on mixed members' {
        $both = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $phone)).Phases.Packages.Display
        $both.Lead | Should -Match '107.16.*74.40.*32.76'
        $mixed = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan @($phone,$single))).Phases.Packages
        $mixed.SavingsEUR | Should -Be 181.56d
        $mixed.Display.Lead | Should -Match 'Some'
        $mixed.Display.Actions -join ' ' | Should -Not -Match 'Entra'
        $cap = $phone.PSObject.Copy()
        $cap.'Estimated Annual Savings (EUR)'='90'
        $third = $phone.PSObject.Copy()
        $third.'Savings Breakdown'+=';INACTIVE_ADDON=5'
        $third.'Estimated Annual Savings (EUR)'='112.16'
        foreach ($row in @($cap,$third)) {
            (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $row)).Phases.Packages.Display.Lead | Should -Match 'more than'
        }
        $alt = New-MemberRow 'SUITE_INVERSION;TEAMS_PHONE_RIGHTSIZE' '74.40' 'SUITE_INVERSION=27.36;TEAMS_PHONE_RIGHTSIZE=47.04'
        $alt.Assessment='These are alternative uses of the same Teams Phone license'
        $folded = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $alt)).Phases.Packages
        $folded.Tags | Should -Contain 'TEAMS_PHONE_RIGHTSIZE'
        $folded.Display.Lead | Should -Not -Match 'more than|107.16'
    }
    It 'R64 and R65 put exceptions first' {
        foreach ($rows in @(@($room),@($room,$regular))) {
            (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $rows)).Phases.Packages.Display.Lead | Should -Match 'together'
        }
        (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $regular)).Phases.Packages.Display.Lead | Should -Not -Match 'room'
        $unverified = New-MemberRow $examples.R65
        $unverified.Assessment = 'its hold state cannot be read from Microsoft 365'
        $copy = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan $unverified)).Phases.Packages.Display
        $copy.Lead | Should -Match 'could not verify'
        $copy.Checks -join ' ' | Should -Not -Match 'already verified'
    }
    It 'retains final engine text where display evidence is absent or unsupported' {
        $legacy = Build-RemediationPlan -UserRows @($phone) -ActionData $catalog
        $pkg = $legacy.Phases[1].Packages[0]
        $copy = Get-LoaRemediationText $pkg Savings
        $copy.Status | Should -Be Fallback
        $copy.Actions[0] | Should -BeExactly $pkg.Steps
        $copy.Checks | Should -Be $pkg.Prerequisites
        $unknown = (New-PackagePlan $phone).Phases[1].Packages[0]
        $unknown.Tags = @('FUTURE_ACTION')
        (Get-LoaRemediationText $unknown Savings).Status | Should -Be Fallback
    }
    It 'preserves Defender and Audio Conferencing conditions at the point of action' {
        foreach ($tag in @('SHARED_MAILBOX','SHARED_MBX_CANDIDATE')) {
            $copy = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan (New-MemberRow $tag))).Phases.Packages.Display
            $copy.Lead | Should -Match 'Defender'
            $copy.Actions[0] | Should -Match 'replacement.*approval.*releas'
        }
        $voice = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan (New-MemberRow E5_VOICE))).Phases.Packages.Display
        $voice.Lead | Should -Match 'removes.*Audio Conferencing.*dial-in.*dial-out'
        $voice.Actions[0] | Should -Match 'incomplete or unavailable.*verify'
    }
    It 'keeps the blocking conditions and alternatives in the reviewed copy' {
        $phrases = @{
            R14='sponsor.*Power Platform.*calling'; R19='holds and retention.*delegat'; R21='holds.*archives.*calling'
            R25='sign-in history.*HR'; R26='60 days'; R27='leave.*seasonal'; R28='emergency access'
            R30='Power Platform.*Copilot.*retention'; R32='managed identity.*works without'
            R33='Cloud PC.*Citrix'; R36='sign-in history.*upcoming'; R38='no savings'
            R42='Intune.*Defender.*Conditional Access'; R45='below 2 GB.*retained license.*enable.*Otherwise.*Kiosk'
            R48='F3 first.*F1.*no mailbox'; R49='under 50 GB.*already includes'; R52='remove only.*retain'
            R55='paid license.*data models.*F64'; R56='Pro.*Premium Per User.*Fabric.*Remove access only'
            R59='sign-ins.*loss.*Defender.*baseline'; R66='Keep the license.*uncertain'
            R67='log.*unavailable.*zero Teams'; R68='Keep the current license.*IDs only'
            R69='legal approval.*immediately before deletion.*permanent data loss.*Purview or Exchange'
            R70='viewing only.*underlying data model.*F64.*before releasing Pro'
        }
        foreach ($id in $phrases.Keys) {
            $view = ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan (New-MemberRow $examples[$id]))
            $pkg = @($view.Phases | ForEach-Object { $_.Packages }) + @($view.ComplianceLane)
            $d = $pkg[0].Display
            (@($d.Lead)+$d.Checks+$d.Actions+@($d.Verify)) -join ' ' | Should -Match $phrases[$id] -Because $id
        }
    }
    It 'handles shared action names independently of tag order' {
        foreach ($pair in @('ARCHIVE_WASTE,REDUNDANT_ARCHIVE','ENTRA_SUITE_OVERLAP,ENTRA_BUNDLE','BIZ_BASIC_REVIEW,BIZ_DOWNGRADE','FRANKENSTEIN,FRANKENSTEIN_FRONTLINE')) {
            $a,$b = $pair.Split(',')
            $first = New-MemberRow $a
            $second = New-MemberRow $b 0 '' b
            $left = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan @($first,$second))).Phases.Packages.Display
            $right = (ConvertTo-LoaRemediationDisplayPlan (New-PackagePlan @($second,$first))).Phases.Packages.Display
            $left.Status | Should -Be Reviewed
            $left.Actions -join ' ' | Should -BeExactly ($right.Actions -join ' ')
        }
    }
}
