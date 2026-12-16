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
    It 'checks all actions with measured member evidence in the reviewed plan' {
        foreach ($tag in $catalog.Actions.Keys) {
            $plan=New-PackagePlan (New-MemberRow $tag -Reviewed)
            $source=@($plan.Phases | ForEach-Object { $_.Packages })+@($plan.ComplianceLane)
            $source[0].DisplayEvidence.Counts.Total | Should -Be 1 -Because $tag
            $view=ConvertTo-LoaRemediationDisplayPlan $plan
            $package=(@($view.Phases | ForEach-Object { $_.Packages })+@($view.ComplianceLane))[0]
            $package.Display.Status | Should -Be Reviewed -Because $tag
            $package.Display.Checks | Should -Not -BeNullOrEmpty -Because $tag
            $package.Prerequisites | Should -Be $package.Display.Checks -Because $tag
            $package.Display.Actions | Should -Not -BeNullOrEmpty -Because $tag
            $package.Display.Verify | Should -Not -BeNullOrEmpty -Because $tag
            if ($tag -eq 'SHARED_MAILBOX') {
                $package.Display.Lead | Should -Match '123 MB'
                $package.Prerequisites -join ' ' | Should -Match 'archive and hold'
            }
        }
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
