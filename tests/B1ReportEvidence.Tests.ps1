BeforeAll {
    $root=Split-Path $PSScriptRoot
    foreach ($m in 'Helpers','EntraCollection','ExoCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay','SummaryEngine','TargetLicense','RemediationEngine','AssessmentText','ReportSnapshot') {
        Import-Module "$root/modules/$m.psm1" -DisableNameChecking -Force
    }
    . "$PSScriptRoot/B1Parity/B1CardRoutes.ps1"
    . "$PSScriptRoot/B1Parity/Shortfall.ps1"
    $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
    $script:catalog=Initialize-SkuData -ScriptRoot $root
    $script:actions=Import-RemediationActions -Path "$root/remediation/RemediationActions.json"
    $script:rules=@(Import-Scenarios "$root/scenarios")
    function Get-ReviewedCase($Seat,$Rules=$script:rules) {
        $Seat.Tenant.IncludeAssessmentText=$true
        $result=Invoke-B1CardSeat $Seat $Rules
        $row=$result.Row
        $result.Status=Add-LoaAssessmentPresentation $Seat.Ctx $result.Cards $row D90 @{}
        $path=Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder $TestDrive -Timestamp ([guid]::NewGuid().ToString('N'))
        $result.Csv=Import-Csv -LiteralPath $path
        if ($result.Csv.'Estimated Annual Savings (EUR)' -isnot [string]) { throw 'Expected an imported CSV row' }
        $result.Plan=Build-RemediationPlan -UserRows @($result.Csv) -ActionData $script:actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog -IncludePresentation
        $result
    }
}
Describe 'C5 activity and policy evidence stay separate' {
    It 'rejects orphan scoped <_> evidence at the mapped export boundary' -ForEach 'General','Risk' {
        $seat=New-B1CardSeat -Mode Inclusion -Risk:($_ -eq 'Risk')
        $seat.Ctx.MissingDataSources=@("EntraCAScoped$_")
        $seat.Ctx.MissingDataSourcesStr=$seat.Ctx.MissingDataSources[0]
        { Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'No findings' -SkuInventoryData $seat.Inventory } | Should -Throw '*scoped*'
    }
    It 'distinguishes actual missing activity from a technical or similarly named source in archived copy' {
        foreach ($marker in 'EntraCA','EntraCAGeneral; AdminRoles','EmailActivityOther','EXOConfig','ComplianceDLP','CloudLicensing','ArchiveSize','EmailActivity') {
            $r=[pscustomobject]@{'All Tags'='';'Assessment Summary'="No findings. Unavailable data includes $marker."}
            Set-LoaReviewedEvidence $r
            ($r.'Assessment Summary' -match 'usage or storage') | Should -Be ($marker -in 'ArchiveSize','EmailActivity')
            $r.'Assessment Summary' | Should -Not -Match 'Unavailable data includes'
        }
    }
    It 'avoids a workload warning for policy markers without a missing workload' {
        $seat=New-B1CardSeat -Mode Inclusion
        $copy=New-LoaAssessmentPresentation $seat.Ctx @() ([pscustomobject]@{'All Tags'=''})
        $copy.Summary | Should -Not -Match 'usage or storage records'
    }
    It 'excludes <_> from absent usage rows but counts real workload gaps once' -ForEach @(
        'AdminRoles','AdminRolesHighPriv','EntraCA','EntraCARoles','EntraRiskCARoles',
        'EntraCAGeneral','EntraCAScopedGeneral','EntraCARisk','EntraCAScopedRisk',
        ' EntraCA ; EntraCAGeneral; AdminRoles ; EntraCARoles; EntraCAGeneral '
    ) {
        $marker=$_
        $seat=New-B1CardSeat Clear
        $rows=foreach ($extra in '','; EmailActivity; TeamsActivity; TeamsDeviceUsage') {
            $seat.Ctx.CaScopeEvidence=$null # isolated legacy filter input, including invalid marker sets
            $seat.Ctx.MissingDataSourcesStr=$marker+$extra
            $seat.Ctx.MissingDataSources=$seat.Ctx.MissingDataSourcesStr -split ';'
            $r=Build-UserRow -Context $seat.Ctx -Recommendations @() -PrimaryCategory 'No findings' -SkuInventoryData $seat.Inventory
            $r.'User Principal Name'='sample'+$extra.Length
            $copy=New-LoaAssessmentPresentation $seat.Ctx @() $r
            $copy.Status | Should -Be NoFinding
            $r | Add-Member NoteProperty CopySummary $copy.Summary
            $r.'Missing Data Sources'+='; ArchiveSize'
            $r
        }
        $summary=Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $seat.Inventory
        $txt=Get-Content (Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $TestDrive -Timestamp 'markers') -Raw
        $txt | Should -Match 'Users with missing sources\s*:\s*1\b'
        ($txt -match 'Conditional Access collection gaps') | Should -Be ($marker -match 'Entra')
        if ($marker -match 'EntraCAGeneral') { $txt | Should -Match 'Scope unresolved\s*:\s*2\b' }
        $rows[0].CopySummary | Should -Not -Match 'usage or storage records|Conditional Access'
        ([regex]::Matches($rows[1].CopySummary,'usage or storage records')).Count | Should -Be 1
    }
}
Describe 'C5 confidence follows each finding' {
    It 'shows the supporting shared mailbox review once with the high primary for <_>' -ForEach 'Inclusion','Exclusion' {
        $seat=New-B1CardSeat -Mode $_ -Shared
        $r=Get-ReviewedCase $seat
        $r.Status | Should -Be Reviewed
        $r.Csv.'Assessment Confidence' | Should -Be High
        $r.Csv.'Estimated Annual Savings (EUR)' | Should -Be '316.32'
        $r.Csv.'Assessment Summary' | Should -Match 'supporting finding.*review'
        $segments=$r.Csv.'Assessment Details' -split ' \| '
        $segments.Count | Should -Be 2
        $segments[0] | Should -Not -Match 'For review\.'
        $segments[1] | Should -Not -Match '(?:^|[.?!] )For review\.'
        ([regex]::Matches($segments[1],'(?i)\b(?:for|subject to) review\b')).Count | Should -Be 1
        $direction=if ($_ -eq 'Inclusion') { 'belongs to the group targeted by Conditional Access. The estimate remains subject to review' }
                   else { 'is excluded from Conditional Access. The estimate retains the replacement cost for review' }
        $segments[1] | Should -Match $direction
        $r.Csv.'Assessment Summary' | Should -Match $direction
        ([regex]::Matches($r.Csv.'Assessment Summary','could not confirm whether')).Count | Should -Be 1
        $r.Csv.'CA Policy Scope' | Should -BeNullOrEmpty
        $r.Csv.'Missing Data Sources' | Should -Match 'EntraCAGeneral'
        $r.Csv.'Missing Data Sources' | Should -Match 'EntraCAScopedGeneral'
        $r.Csv.PSObject.Properties.Name.Count | Should -Be 129
        $r.Plan.Phases.Packages.Users.AssessmentDetails | Should -Contain $r.Csv.'Assessment Details'
    }
    It 'keeps the reviewed 110 charge and exclusion when it is <_>' -ForEach 'primary','supporting' {
        $seat=New-B1CardSeat -Mode Exclusion -Skus ENTERPRISEPACK -Size 46000
        $seat.Tenant.IncludeAssessmentText=$true
        $result=Invoke-B1CardSeat $seat $script:rules
        $cards=@($result.Cards | Where-Object Priority -eq 110)
        $cards.Count | Should -Be 1
        $cards[0].Text | Should -Not -Match 'all users'
        if ($_ -eq 'supporting') {
            $control=New-B1CardSeat -Mode Clear -Shared
            $primary=(Invoke-B1CardSeat $control $script:rules).Cards | Where-Object Priority -eq 20
            $cards=@($primary)+$cards
        }
        $r=Build-UserRow -Context $seat.Ctx -Recommendations $cards -PrimaryCategory $cards[0].Category -SkuInventoryData $seat.Inventory
        Add-LoaAssessmentPresentation $seat.Ctx $cards $r D90 @{} | Should -Be Reviewed
        $r.'Assessment Confidence' | Should -Be $(if ($_ -eq 'primary') {'Review'} else {'High'})
        $r.'Estimated Compliance Cost (EUR)' | Should -Be 76.92d
        $r.'Assessment Summary' | Should -Not -Match 'all users'
        $r.'Assessment Summary' | Should -Match 'could not confirm.*exclud'
        $r.'Assessment Details' | Should -Match 'could not confirm.*exclud'
        ($r.'Assessment Details' -match '(?:^| \| )For review ') | Should -Be ($_ -eq 'supporting')
        $r.'Assessment Details' | Should -Not -Match ' For review\.'
    }
    It 'preserves advice for an unlicensed account with an uncertain exclusion, protected <_>' -ForEach $false,$true {
        $seat=New-B1CardSeat -Mode Exclusion -Skus ENTERPRISEPACK
        $seat.Ctx.IsLicensed=$false
        $seat.Ctx.IsAdmin=$_
        $seat.Ctx.IsLowPrivAdmin=$false
        $r=Get-ReviewedCase $seat @($script:rules | Where-Object Priority -eq 110)
        $card=$r.Cards | Where-Object Tag -eq CA_COMPLIANCE
        $card.ComplianceCost | Should -Be 0
        $card.Confidence | Should -Be Review
        $card.Text | Should -Match 'could not confirm.*exclud'
        $card.Text | Should -Not -Match 'all users|is in scope'
        if ($_) {
            $card.Text | Should -Match 'sign-in protection'
            $card.Text | Should -Not -Match 'excluding'
        } else {
            # The original scenario evidence is retained. The published advice
            # keeps protection in place while the exclusion is unresolved.
            $card.Text | Should -Match 'excluding.*licensing|licensing.*excluding'
            foreach ($advice in $r.Csv.'Assessment Summary',$r.Csv.'Assessment Details') {
                $advice | Should -Match 'unlicensed\. If the policy applies, consider how to cover it while preserving protection\.'
                $advice | Should -Not -Match 'excluding|exclude (?:this|the) account'
            }
        }
    }
    It 'keeps the mailbox entitlement warning on an uncertain combined compliance finding' {
        $seat=New-B1CardSeat -Mode Exclusion -Skus SMB_BUSINESS
        $seat.Ctx.MailboxType='UserMailbox'
        $seat.Ctx.MdoCoverageNonBuiltIn=$true
        $seat.Ctx.MdoSharedDomainOk=$true
        $seat.Ctx.MdoPolicyCoverage='Target'
        $r=Get-ReviewedCase $seat @($script:rules | Where-Object Priority -eq 110)
        $card=$r.Cards | Where-Object Tag -eq CA_MDO_COMBINED
        $card.ComplianceCost | Should -Be 0
        $card.Text | Should -Match 'could not confirm.*exclud'
        $card.Text | Should -Match 'mailbox.*unlicensed'
        $r.Csv.'Assessment Details' | Should -Match 'mailbox.*unlicensed'
    }
    It 'explains the zero cost after a full removal even without presentation metadata' {
        $seat=New-B1CardSeat -Mode Exclusion -Skus ENTERPRISEPACK
        $seat.Tenant.IncludeAssessmentText=$false
        $rule=$script:rules | Where-Object Priority -eq 110
        $card=& $rule.Evaluate $seat.Ctx @{DORMANT=@(@{Tag='DORMANT';Tier=1;Savings=100d})} $seat.Tenant | Where-Object Tag -eq CA_COMPLIANCE
        $card.ComplianceCost | Should -Be 0
        $card.Text | Should -Match 'could not confirm.*exclud'
        $card.Text | Should -Match 'license removal'
    }
    It 'keeps the role explanation on dormant admin automation with a mapped general gap' {
        $seat=New-B1CardSeat -Mode Inclusion
        $c=$seat.Ctx
        $c.MissingDataSources+='EntraCARoles'
        $c.MissingDataSourcesStr=$c.MissingDataSources -join '; '
        $c.CaScopeEvidence.General.Causes=@('RoleInclusion')
        $c.IsDormant=$true
        $c.DaysSinceSignIn=1924
        $c.EmailRead=$c.TeamsCalls=$c.TeamsPrivateMsg=$c.TeamsMeetingsOrganized=0
        $c.EmailSend=173
        $c.EmailReceive=11
        $c.HasAnyActivity=$true
        $c.NiSignatureVerdict='Automation'
        $c.NiEvidence=' NI evidence.'
        $c.IsAdmin=$true
        $c.AdminRolesDisplay='Global Administrator'
        $card=Invoke-B1CardSeat $seat @($script:rules | Where-Object Priority -eq 40)
        $card.Cards.Text | Should -Match 'admin role whose membership was not read completely'
    }
    It 'explains the general cost on 260 even when another scoped policy has a different gap' {
        $seat=New-B1RouteControl '260' Blanket
        $view=$seat.Ctx.CaScopeEvidence
        $view.ScopedGeneral.Note='A separate scoped inclusion could not be confirmed.'
        # Ensure a positive residual after P1 even where the catalogue spread is smaller.
        $prices=$script:catalog.MonthlyPrices
        $old=$prices.SPB
        try {
            $prices.SPB=$old+10d
            $r=Get-ReviewedCase $seat @($script:rules | Where-Object Priority -eq 260)
        } finally { $prices.SPB=$old }
        $card=$r.Cards | Where-Object Priority -eq 260
        $card.Savings | Should -BeGreaterThan 0
        $card.Metadata.CaReplacement | Should -BeTrue
        $card.Metadata.CaScopeNote | Should -BeExactly $view.General.Note
        $r.Csv.'Assessment Details' | Should -Match 'retains the replacement cost'
    }
    It 'describes a netted replacement on the priced exclusion for <_>' -ForEach '255','256','125' {
        $r=Get-ReviewedCase (New-B1RouteControl $_ Exclusion)
        $card=$r.Cards | Where-Object Priority -eq ([int]$_)
        $card.Savings | Should -BeGreaterThan 0
        $card.Metadata.CaReplacement | Should -BeTrue
        $r.Csv.'Assessment Summary' | Should -Match 'retains the replacement cost'
        $r.Csv.'Assessment Details' | Should -Match 'retains the replacement cost'
    }
    It 'does not describe an unpriced P1 dependency as a retained cost on <_>' -ForEach '025','080','256' {
        $key=$_
        $seat=if ($key -eq '025') { New-B1CardSeat -Mode Exclusion -Shared } else { New-B1RouteControl $key Exclusion }
        $prices=$script:catalog.MonthlyPrices
        $old=$prices.AAD_PREMIUM
        $old | Should -BeGreaterThan 0
        try {
            $prices.AAD_PREMIUM=0d
            Get-SkuMonthlyPrice AAD_PREMIUM | Should -Be 0
            $r=Get-ReviewedCase $seat
            $card=$r.Cards | Where-Object Priority -eq ([int]$key)
            $card.Savings | Should -Be (@{'025'=393.24d;'080'=371.64d;'256'=354.36d}[$key])
            $card.Metadata.CaReplacement | Should -BeFalse
            foreach ($text in $r.Csv.'Assessment Summary',$r.Csv.'Assessment Details') {
                $text | Should -Match 'could not confirm.*exclud'
                $text | Should -Not -Match 'retains the replacement cost'
            }
        } finally { $prices.AAD_PREMIUM=$old }
    }
    It 'names only the priced Defender leg when P2 has no price on 256' {
        $seat=New-B1CardSeat -Skus 'Microsoft_365_E5_(no_Teams)' -Mode Exclusion -MailOnly
        $seat.Ctx.MdoCoverageNonBuiltIn=$true
        $prices=$script:catalog.MonthlyPrices
        $old=$prices.AAD_PREMIUM_P2
        $old | Should -BeGreaterThan 0
        try {
            $prices.AAD_PREMIUM_P2=0d
            $r=Get-ReviewedCase $seat @($script:rules | Where-Object Priority -eq 256)
            $card=$r.Cards | Where-Object Priority -eq 256
            $card.Savings | Should -Be 535.44d
            $card.Metadata.CaReplacement | Should -BeFalse
            $card.Text | Should -Match 'add-ons \(Defender for Office 365 coverage\)'
            $r.Csv.'Assessment Details' | Should -Not -Match 'retains the replacement cost'
        } finally { $prices.AAD_PREMIUM_P2=$old }
    }
    It 'names the priced guest P1 allowance in the exclusion caveat' {
        $r=Get-ReviewedCase (New-B1RouteControl '125' Exclusion)
        foreach ($text in $r.Csv.'Assessment Summary',$r.Csv.'Assessment Details') {
            $text | Should -Match 'retains the replacement cost for Entra ID P1 pending review'
            $text | Should -Not -Match 'for Entra ID P1 for review'
        }
    }
    It 'describes the actual allowance with two unread groups on <Key>' -ForEach @(
        @{Key='255';Amount=371.64d}
        @{Key='256';Amount=354.36d}
        @{Key='025';Amount=316.32d}
    ) {
        $seat=if ($Key -eq '025') { New-B1CardSeat -Mode Inclusion -Shared } else { New-B1RouteControl $Key Inclusion }
        $empty=[Collections.Generic.HashSet[string]]::new()
        $all=[Collections.Generic.HashSet[string]]::new([string[]]@('sample'))
        $data=@{AdminRolesLoaded=$true;AdminRolesComplete=$true;CaDataLoaded=$true
            GroupReadEvidence=@{first=@{Complete=$false;Members=$empty};second=@{Complete=$false;Members=$empty}}
            CaPoliciesScoped=@(@{Name='Measured';PolicyKey='scope';IncludedUpns=$empty;ExcludedUpns=$empty
                IncludeGroups=@('first');ExcludeGroups=@('second');ScopedTarget=$true})}
        $map=Get-LoaCaScopeEvidence $data $all $empty
        $map.General.sample | Should -BeNullOrEmpty
        $seat.Ctx.CaScopeEvidence=$map.Evidence.sample
        $seat.Ctx.CaScopeEvidence.General.Causes | Should -Contain DirectInclusion
        $seat.Ctx.CaScopeEvidence.General.Causes | Should -Contain DirectExclusion
        $r=Get-ReviewedCase $seat
        $card=$r.Cards | Where-Object Priority -eq ([int]$Key)
        $card.Savings | Should -Be $Amount
        foreach ($text in $r.Csv.'Assessment Summary',$r.Csv.'Assessment Details') {
            ($text -match 'retains the replacement cost') | Should -Be ($Key -eq '025')
            if ($Key -ne '025') { $text | Should -Match 'belongs to the group targeted by Conditional Access' }
        }
    }
    It 'does not attribute a guest P1 dependency to a direct risk-only <_>' -ForEach 'Inclusion','Exclusion' {
        $r=Get-ReviewedCase (New-B1CardSeat -Mode $_ -Risk -Guest -Size 46000)
        $card=$r.Cards | Where-Object Priority -eq 125
        $card | Should -Not -BeNullOrEmpty
        $card.Metadata.CaScopeNote | Should -BeNullOrEmpty
        $card.Text | Should -Not -Match 'risk-based Conditional Access'
    }
    It 'distinguishes a Tier 1 guest removal without an allowance from a net saving' {
        $seat=New-B1CardSeat -Mode Exclusion -Skus AAD_PREMIUM -Guest -Size 0
        $seat.Ctx.MailboxType='None'
        $seat.Tenant.B2bGuestsCovered=$true
        $r=Get-ReviewedCase $seat
        ($r.Cards | Where-Object Priority -eq 125).Tier | Should -Be 1
        $r.Csv.'Estimated Annual Savings (EUR)' | Should -Be '76.92'
        foreach ($text in $r.Csv.'Assessment Summary',$r.Csv.'Assessment Details') {
            $text | Should -Match 'no replacement cost for Entra ID P1'
        }
    }
    It 'never implies the guest replacement was charged when it was not supplied by the license' {
        $seat=New-B1CardSeat -Mode Exclusion -Skus EXCHANGESTANDARD -Guest -Size 46000
        $r=Get-ReviewedCase $seat
        $r.Csv.'All Tags' | Should -Match 'GUEST_REVIEW'
        $r.Csv.'Assessment Summary' | Should -Not -Match 'retains the replacement cost'
        $r.Csv.'Assessment Details' | Should -Not -Match 'retains the replacement cost'
    }
    It 'does not label a confirmed shared mailbox finding as a review' {
        $r=Get-ReviewedCase (New-B1CardSeat -Mode Confirmed -Shared)
        $r.Csv.'Assessment Details' | Should -Not -Match 'For review\.'
        $r.Csv.'Assessment Summary' | Should -Not -Match 'supporting finding'
    }
    It 'retains the booked consolidation reason in reviewed copy and the exported exclusion' {
        $spec=Get-B1Stack 9 Core
        $r=Get-ReviewedCase (New-B1Seat -Upn sample @spec)
        $card=$r.Cards | Where-Object Priority -eq 271
        $card.Text | Should -Match 'a separate observation'
        $r.Csv.'Remediation Ineligible Tags' | Should -Match 'NEVER_ACTIVATED'
        $r.Csv.'Estimated Annual Savings (EUR)' | Should -Be '33.60'
        $r.Csv.'Assessment Summary' | Should -Match 'E5 consolidation is assessed separately'
        $r.Csv.'Assessment Summary' | Should -Not -Match 'Verify policy and calling dependencies'
        $parts=$r.Csv.'Assessment Details' -split ' \| '
        $parts[[array]::IndexOf(($r.Csv.'All Tags' -split ';\s*'),'NEVER_ACTIVATED')] | Should -Match 'separate observation'
        $packages=@($r.Plan.Phases.Packages | Where-Object UserCount)
        $packages.Tags | Should -Contain SUITE_INVERSION
        $packages.Tags | Should -Not -Contain NEVER_ACTIVATED
    }
}
Describe 'C5 exported right-sizing evidence' {
    It 'handles exact legacy tokens without inferring broader scope from <Token>' -ForEach @(
        @{Token=' EntraCA ';Monthly=6.41d}
        @{Token=' EntraCARoles ; EntraCARoles ';Monthly=6.41d}
        @{Token=' EntraCAGeneral ; EntraCAGeneral ';Monthly=6.41d}
        @{Token='EntraCAGeneralOther';Monthly=0d}
        @{Token='EntraCAScopedGeneral';Monthly=0d}
        @{Token='EntraCAScopedRisk';Monthly=0d}
        @{Token='EntraCARiskExtra';Monthly=0d}
        @{Token='';Monthly=0d}
    ) {
        $seat=New-B1RouteControl '255' Clear
        $seat.Ctx.CaScopeEvidence=$null # old CSV, no mapped evidence
        $seat.Ctx.MissingDataSourcesStr=$Token
        $t=(Get-ReviewedCase $seat).Plan.TargetLicense.Users[0]
        $t.Population | Should -Be Assessed
        $t.ComplianceAddOnMonthlyEUR | Should -Be $Monthly
        $t.BlockCodes | Should -Not -Contain RISK_CA_P2
        if ($Monthly) { $t.Confidence | Should -Be Review }
    }
    It 'does not promote an unresolved administrator to an assessed opportunity' {
        $seat=New-B1RouteControl '255' Inclusion
        $seat.Ctx.MissingDataSourcesStr+='; AdminRoles'
        $t=(Get-ReviewedCase $seat).Plan.TargetLicense.Users[0]
        $t.Population | Should -Be NotAssessed
        $t.NotAssessedReason | Should -Match 'admin role'
    }
    It 'uses one P1 allowance and the best explanation in <Mode> beside <Gap>' -ForEach @(
        @{Mode='Inclusion';Gap='';Text='scope could not be fully confirmed'}
        @{Mode='Exclusion';Gap='';Text='scope could not be fully confirmed'}
        @{Mode='Inclusion';Gap='EntraCA';Text='audit could not confirm Conditional Access coverage'}
        @{Mode='Exclusion';Gap='EntraCARoles';Text='scope could not be fully confirmed'}
        @{Mode='Confirmed';Gap='EntraCA';Text=''}
    ) {
        $seat=New-B1RouteControl '255' $Mode
        if ($Gap) { $seat.Ctx.MissingDataSourcesStr+="; $Gap" }
        $r=Get-ReviewedCase $seat
        $r.Csv.'User Principal Name' | Should -Not -BeNullOrEmpty
        $t=$r.Plan.TargetLicense.Users[0]
        $t.ComplianceAddOnMonthlyEUR | Should -Be 6.41d
        if ($Text) {
            $t.Confidence | Should -Be Review
            $t.Evidence | Should -Match $Text
            ([regex]::Matches($t.Evidence,'retains the Entra ID P1 cost')).Count | Should -Be 1
        } else { $t.Evidence | Should -Not -Match 'not measured|could not confirm|retains the Entra ID P1 cost' }
    }
    It 'retains exactly one unpriced P2 note with outer whitespace and <Mode>' -ForEach @(
        @{Mode='Clear';Confirmed=$false},@{Mode='Confirmed';Confirmed=$true},@{Mode='Exclusion';Confirmed=$false}
    ) {
        $seat=New-B1CardSeat -Mode $Mode -Risk -Skus SPE_E5 -Size 46000
        $seat.Ctx.TelephoneActivityEvidence="No calls recorded $([char]0x2014) complete"
        $seat.Ctx.MissingDataSourcesStr=if($Mode -eq 'Clear'){' EntraCARisk  '}else{'EntraRiskCARoles; EntraCARisk; EntraRiskCARoles'}
        $t=(Get-ReviewedCase $seat).Plan.TargetLicense.Users[0]
        @($t.BlockCodes | Where-Object { $_ -eq 'RISK_CA_P2' }).Count | Should -Be 1
        $t.ComplianceAddOnMonthlyEUR | Should -Be 0
        ([regex]::Matches($t.Evidence,'P2 coverage is not priced')).Count | Should -Be 1
        $t.Confidence | Should -Be Review
        ($t.Evidence -match 'could not be confirmed') | Should -Be (!$Confirmed) -Because $t.Evidence
    }
    It 'shows the actual app protection gap on <_> without inventing a package' -ForEach '260','256' {
        $seat=New-B1RouteControl $_ Clear
        $seat.Tenant.IntuneAppProtection=@{Loaded=$true;Complete=$true;FailureReason='';PolicyCount=1;ScopeComplete=$false}
        $r=Get-ReviewedCase $seat
        $r.Csv.Assessment | Should -Match 'assignments or group members were only partly read'
        $r.Csv.'Assessment Summary' | Should -Match 'Intune app protection could not be confirmed'
        $r.Csv.'Assessment Details' | Should -Match 'assignments or group members were only partly read'
        $tag=if ($_ -eq '260') { 'BIZ_PREMIUM_WASTE' } else { 'EXO_ONLY_DOWNGRADE' }
        $card=$r.Cards | Where-Object Tag -eq $tag
        $card.Savings | Should -Be 0
        $card.Confidence | Should -Be Review
        $t=$r.Plan.TargetLicense.Users[0]
        if ($t.Realization -eq 'Additional') { $t.Evidence | Should -Match 'Intune app protection could not be confirmed' }
    }
    It 'does not infer an Intune gap from a zero, an unrelated finding or a confirmed negative' {
        $seat=New-B1RouteControl '255' Clear
        $seat.Tenant.IntuneAppProtection=@{Loaded=$true;Complete=$true;FailureReason='';PolicyCount=1;ScopeComplete=$false}
        $r=Get-ReviewedCase $seat
        $sentence=(Get-IntuneAppProtectionSentence -Leg @{Kind='UnknownReach'}).Trim()
        $r.Csv.Assessment.Contains($sentence) | Should -BeTrue
        $negative=$r.Csv.Assessment.Replace($sentence,'Intune app protection policies exist in this tenant, but none apply to this account.')
        $r.Csv.Assessment=$negative
        $control=Build-RemediationPlan -UserRows @($r.Csv) -ActionData $script:actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog -IncludePresentation
        $control.TargetLicense.Users[0].Realization | Should -Be Additional
        $control.TargetLicense.Users[0].Evidence | Should -Not -Match 'app protection could not'
        Get-LoaRightSizingNote $control.TargetLicense @{} | Should -Not -Match 'app protection could not'
        $r.Csv.'All Tags'+='; OTHER'
        $r.Csv.Assessment+=" | $sentence"
        $other=Build-RemediationPlan -UserRows @($r.Csv) -ActionData $script:actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog
        $other.TargetLicense.Users[0].Evidence | Should -Not -Match 'app protection could not'
        $empty=[Collections.Generic.HashSet[string]]::new()
        $seat.Tenant.IntuneAppProtection=@{Loaded=$true;Complete=$true;FailureReason='';PolicyCount=1;ScopeComplete=$true
            CoveredUpns=$empty;PossiblyCoveredUpns=$empty;UnresolvedUpns=$empty;UnresolvedAllExcept=@();AllUsersPolicyExclusions=@()}
        $clear=Get-ReviewedCase $seat
        $clear.Csv.'Assessment Summary' | Should -Not -Match 'Intune app protection could not'
        $clear.Plan.TargetLicense.Users[0].Evidence | Should -Not -Match 'app protection could not'
    }
    It 'links the unresolved Intune assessment to the additional alternative' {
        $seat=New-B1RouteControl '255' Clear
        $seat.Tenant.IntuneAppProtection=@{Loaded=$true;Complete=$true;FailureReason='';PolicyCount=1;ScopeComplete=$false}
        $r=Get-ReviewedCase $seat
        $r.Csv.Assessment | Should -Match 'assignments or group members were only partly read'
        $t=$r.Plan.TargetLicense.Users[0]
        $t.Realization | Should -Be Additional
        Get-LoaRightSizingNote $r.Plan.TargetLicense @{} | Should -Match 'Intune app protection could not be confirmed'
        $t.Evidence | Should -Match 'Intune app protection.*could not be confirmed'
        $r.Csv.'Assessment Summary' | Should -Match 'Intune app protection'
    }
}
