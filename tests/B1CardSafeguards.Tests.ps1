BeforeAll {
    $root=Split-Path $PSScriptRoot
    foreach ($m in 'Helpers','EntraCollection','ExoCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay','SummaryEngine','TargetLicense','RemediationEngine') {
        Import-Module "$root/modules/$m.psm1" -DisableNameChecking -Force
    }
    . "$PSScriptRoot/B1Parity/B1CardRoutes.ps1"
    $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
    $script:catalog=Initialize-SkuData -ScriptRoot $root
    $script:actions=Import-RemediationActions -Path "$root/remediation/RemediationActions.json"
    $script:rules=@(Import-Scenarios "$root/scenarios")
}
Describe 'C4 shared mailbox precaution' {
    It 'keeps the role explanation when the policy list also failed for <Profile>' -ForEach @(
        @{Profile='Standard';IncludeText=$true},@{Profile='Secure';IncludeText=$false}
    ) {
        $seat=New-B1CardSeat -Shared -Mode Unavailable
        $seat.Tenant.OutputProfile=$Profile
        $seat.Tenant.IncludeAssessmentText=$IncludeText
        $seat.Ctx.MissingDataSources+='EntraCARoles'
        $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25
        $card.Savings | Should -Be 316.32d
        $card.Metadata.CaReplacement | Should -BeTrue
        $card.Metadata.FlaggedSkus | Should -Be @('SPE_E3')
        $card.Confidence | Should -Be Review
        if ($IncludeText) { $card.Text | Should -Match 'Conditional Access scope of this account' }
    }
    It 'keeps the positive route at <Gross> and books <Net> on an unread inclusion' -ForEach @(
        @{Gross=26.88d;Net=26.88d},@{Gross=70.08d;Net=70.08d},@{Gross=76.92d;Net=76.92d},
        @{Gross=76.93d;Net=0.01d},@{Gross=80d;Net=3.08d},@{Gross=393.24d;Net=316.32d}
    ) {
        $seat=New-B1CardSeat -Shared
        $seat.Ctx.MonthlyCost=6.90d+$Gross/12d
        $seat.Ctx.AnnualCost=82.80d+$Gross
        $seat.Ctx.MissingDataSourcesStr=''
        $result=Invoke-B1CardSeat $seat
        $rec=$result.Cards | Where-Object Tag -eq NON_HUMAN_PREMIUM
        $rec.Savings | Should -Be $Net
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -Be Review
        $rec.Metadata.FlaggedSkus | Should -Contain SPE_E3
        (Test-WholeAccountRouteBooked @{NON_HUMAN_PREMIUM=@($rec)}) | Should -BeTrue
        $rec.Text | Should -Match 'could not confirm whether a group includes'
        $rec.Text.Contains('P1 replacement') | Should -Be ($Net -lt $Gross)
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be $Net
        $result.Row.'Savings Breakdown' | Should -BeExactly ('NON_HUMAN_PREMIUM='+$Net.ToString('F2',[cultureinfo]::InvariantCulture))
    }
    It 'does not use the display string or raw view for pricing' {
        $seat=New-B1CardSeat -Shared
        $seat.Ctx.MissingDataSources=@('EntraCAScopedGeneral','EntraCAGeneralOther')
        $seat.Ctx.MissingDataSourcesStr='EntraCAGeneral'
        ((Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25).Savings | Should -Be 393.24d
    }
    It 'preserves existing netting for <Mode>' -ForEach @(
        @{Mode='Unavailable';Confidence='Review'},@{Mode='Confirmed';Confidence='High'},
        @{Mode='Independent';Confidence='High'},@{Mode='Exclusion';Confidence='Review'}
    ) {
        $card=(Invoke-B1CardSeat (New-B1CardSeat -Mode $Mode -Shared)).Cards | Where-Object Priority -eq 25
        $card.Savings | Should -Be 316.32d
        $card.Confidence | Should -Be $Confidence
        $card.Text | Should -Not -Match 'P1 replacement'
    }
    It 'respects an independent litigation hold' {
        (Invoke-B1CardSeat (New-B1CardSeat -Shared -Hold)).Cards.Priority | Should -Not -Contain 25
    }
    It 'leaves an unpriced source unclaimed beside standalone P2' {
        $r=Invoke-B1CardSeat (New-B1CardSeat -Shared -Skus SPE_E5_CALLINGMINUTES,AAD_PREMIUM_P2)
        $card=$r.Cards | Where-Object Priority -eq 25
        $card.Savings | Should -Be 0
        $card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
        $card.Text | Should -Not -Match 'P1 replacement'
    }
    It 'requires a priced source even without a separate telephone hold' {
        $old=$script:catalog.MonthlyPrices.SPE_E3
        try {
            $script:catalog.MonthlyPrices.SPE_E3=0d
            $seat=New-B1CardSeat -Shared -Skus SPE_E3,AAD_PREMIUM_P2
            $seat.Ctx.MonthlyCost | Should -Be 9.14d
            $result=Invoke-B1CardSeat $seat
            $card=$result.Cards | Where-Object Priority -eq 25
            $card.Text | Should -Match 'No price is listed'
            $card.Savings | Should -Be 0
            $card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
        } finally { $script:catalog.MonthlyPrices.SPE_E3=$old }
    }
    It 'deducts a separate Defender allowance first on <Gross>' -ForEach @(
        @{Gross=97.68d;Net=76.92d},@{Gross=97.80d;Net=0.12d}
    ) {
        $seat=New-B1CardSeat -Shared
        $seat.Tenant.MdoCoverageChecked=$false
        $seat.Ctx.MonthlyCost=6.90d+$Gross/12d
        $seat.Ctx.AnnualCost=82.80d+$Gross
        $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25
        $card.Savings | Should -Be $Net
        $card.Text | Should -Match 'Defender for Office 365'
    }
}

Describe 'C4 prior bookings and dependency controls' {
    It 'keeps one positive 025 beside the 125 increment on <Stack> in <Mode>' -ForEach @(
        foreach ($mode in 'Inclusion','Unavailable','Exclusion','Clear') {
            foreach ($stack in @('SPE_E3','SPE_E5','SPE_E5;MDATP_XPLAT','SPB')) {
                @{Mode=$mode;Stack=$stack}
            }
        }
    ) {
        $seat=New-B1CardSeat -Shared -Guest -Mode $Mode -Skus ($Stack.Split(';'))
        $result=Invoke-B1CardSeat $seat
        $total=$seat.Ctx.AnnualCost-82.80d
        if ($Mode -ne 'Clear') { $total-=76.92d }
        $first=$result.Cards | Where-Object Priority -eq 25
        $second=$result.Cards | Where-Object Priority -eq 125
        $first.Savings | Should -Be $total
        if ($Mode -in 'Inclusion','Unavailable') { $first.Metadata.CaReplacement | Should -BeTrue }
        $first.Metadata.FlaggedSkus | Should -Be ($Stack.Split(';'))
        $second.Savings | Should -Be 0
        $second.Confidence | Should -Be Review
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be $total
        $result.Row.'Estimated Compliance Cost (EUR)' | Should -Be 0
        $result.Row.'Savings Breakdown' | Should -Not -Match 'GUEST_REVIEW'
        $first.Tier | Should -Be 2
        $second.Tier | Should -Be 2
        $csv=@($result.Row | ConvertTo-Csv | ConvertFrom-Csv)
        $plan=Build-RemediationPlan -UserRows $csv -ActionData $script:actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog
        $packages=@(foreach ($phase in $plan.Phases) {
            foreach ($package in $phase.Packages) {
                $phase.Number | Should -Be 2
                $package
            }
        })
        $packages.Count | Should -Be 1
        $packages[0].UserCount | Should -Be 1
        $packages[0].SavingsEUR | Should -Be $total
        ($packages[0].Tags -join ';') | Should -BeExactly 'NON_HUMAN_PREMIUM'
        $solo=Invoke-B1CardSeat $seat @($script:rules | Where-Object Priority -eq 125)
        $solo.Cards[0].Savings | Should -Be $total
    }
    It 'charges P1 once beside <_>' -ForEach 'EntraCARoles','EntraCA' {
        $seat=New-B1CardSeat -Shared
        $seat.Ctx.MissingDataSources+=$_
        $seat.Tenant.CaDataLoaded=$_ -ne 'EntraCA'
        $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25
        $card.Savings | Should -Be 316.32d
        $card.Text | Should -Not -Match 'P1 replacement'
    }
    It 'does not charge a right retained on an unpriced independent add-on' {
        $price=$script:catalog.MonthlyPrices['EMS']
        try {
            $script:catalog.MonthlyPrices['EMS']=0d
            $seat=New-B1CardSeat -Shared -Skus SPE_E3,EMS
            $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25
            $card.Savings | Should -Be 393.24d
            $card.Metadata.FlaggedSkus | Should -Be @('SPE_E3')
            $card.Text | Should -Not -Match 'P1 replacement|group includes'
        } finally { $script:catalog.MonthlyPrices['EMS']=$price }
    }
    It 'uses the actual remaining price after currency rounding for a priced suite' {
        $old=$script:catalog.MonthlyPrices.SPE_E3
        try {
            $script:catalog.MonthlyPrices.SPE_E3=9.14d
            $seat=New-B1CardSeat -Shared
            $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25
            $card.Savings | Should -Be 26.88d
            $card.Confidence | Should -Be Review
            $card.Metadata.FlaggedSkus | Should -Contain SPE_E3
        } finally { $script:catalog.MonthlyPrices.SPE_E3=$old }
    }
    It 'leaves a measured zero at zero' {
        $seat=New-B1CardSeat -Shared -Mode Exclusion
        $seat.Ctx.MonthlyCost=13.31d
        $seat.Ctx.AnnualCost=159.72d
        $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 25
        $card.Savings | Should -Be 0
        $card.Metadata.FlaggedSkus | Should -BeNullOrEmpty
        $card.Text | Should -Not -Match 'P1 replacement|Potential savings'
    }
    It 'distinguishes scoped suppression from the zero-value 260 add-on on <_>' -ForEach 'Blanket','Confirmed','Exclusion' {
        $mode=$_
        $seat=New-B1CardSeat -Mode $mode -Skus SPB,M365_DEFENDER_SUITE_BUSINESS -Size 10
        $seat.Ctx.TeamsUsesDesktop=$true
        $seat.Tenant.UserLicenseOffTokensMap=@{sample=@{M365_DEFENDER_SUITE_BUSINESS=@('AAD_PREMIUM','AAD_PREMIUM_P2')}}
        $r=Invoke-B1CardSeat $seat
        $cards=@($r.Cards | Where-Object Priority -eq 260)
        if ($mode -eq 'Blanket') {
            $seat.Ctx.MatchedScopedCaPolicy | Should -BeFalse
            $cards.Count | Should -Be 1
            $cards[0].Savings | Should -Be 0
            $cards[0].Text | Should -Match 'Defender Suite'
        } else {
            $seat.Ctx.MatchedScopedCaPolicy | Should -BeTrue
            $cards.Count | Should -Be 0
        }
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
    }
    It 'does not demote 200 for a general-only gap' {
        $seat=New-B1CardSeat -Skus AAD_PREMIUM_P2
        $card=(Invoke-B1CardSeat $seat).Cards | Where-Object Priority -eq 200
        $card.Savings | Should -Be 32.76d
        $card.Confidence | Should -Be Medium
    }
}
Describe 'C4 material policy directions' {
    It 'preserves the <Mode> amount and final confidence on <Key>' -ForEach @(
        foreach ($mode in 'Inclusion','Exclusion','Unavailable','Clear','Confirmed','Independent','Blanket') {
            foreach ($key in '050','080','110','125','200','255','256','260') { @{Key=$key;Mode=$mode} }
        }
    ) {
        $seat=New-B1RouteControl $Key $Mode
        $credit=$Mode -in 'Confirmed','Independent','Exclusion','Blanket'
        $gap=$Mode -in 'Inclusion','Exclusion','Unavailable','Blanket'
        $hidden=$credit -and $Key -in '200','260'
        $amount=@{'050'=371.64d;'080'=371.64d;'125'=434.04d;'200'=32.76d;'255'=371.64d;'256'=354.36d;'260'=76.32d}[$Key]
        if (($credit -or ($Key -eq '125' -and $gap)) -and $amount -and !$hidden) { $amount-=76.92d }
        $ordered=Invoke-B1CardSeat $seat
        $single=Invoke-B1CardSeat $seat @($script:rules | Where-Object Priority -eq ([int]$Key))
        foreach ($r in $single,$ordered) {
            $found=@($r.Cards | Where-Object Priority -eq ([int]$Key))
            if ($hidden) {
                $found.Count | Should -Be 0
                $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
                continue
            }
            $found.Count | Should -Be 1
            $card=$found[0]
            if ($Key -eq '110') {
                $card.Tag | Should -Be $(if ($credit) { 'CA_MDO_COMBINED' } else { 'MDO_COMPLIANCE' })
                $card.Confidence | Should -Be $(if ($gap -and $credit) { 'Review' } else { 'High' })
                $card.ComplianceCost | Should -Be $(if ($credit) {97.68d} else {20.76d})
                $r.Row.'Estimated Compliance Cost (EUR)' | Should -Be $card.ComplianceCost
            } else {
                $card.Savings | Should -Be $amount
                $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $amount
                $review=$gap -or $Key -eq '125' -or ($Key -eq '255' -and $credit)
                $card.Confidence | Should -Be $(if ($review) {'Review'} else {'Medium'})
            }
            if ($gap -and ($Key -ne '110' -or $credit)) {
                $card.Text | Should -Match 'could not|not checked|not evaluated|not measured|unchecked|unverified'
            }
        }
    }
}

Describe 'C4 competing claims' {
    It 'keeps the governance outcome for <Status> with <State> evidence' -ForEach @(
        foreach ($status in 'Member','High','Low','UnknownHigh','UnknownLow') {
            foreach ($state in 'Absent','Unknown','Present') { @{Status=$status;State=$state} }
        }
    ) {
        $seat=New-B1CardSeat -Mode Clear -Skus SPE_E3,AAD_PREMIUM_P2,ENTRA_ID_GOVERNANCE
        $c=$seat.Ctx
        $c.IsAdmin=$Status -in 'High','Low'
        $c.IsLowPrivAdmin=$Status -eq 'Low'
        if ($Status -like 'Unknown*') { $c.MissingDataSources=@('AdminRoles') }
        if ($Status -eq 'UnknownHigh') { $c.MissingDataSources+='AdminRolesHighPriv' }
        $c.MissingDataSourcesStr=$c.MissingDataSources -join '; '
        $ev=@{Loaded=$true;Complete=$State -ne 'Unknown';DependentUpns=@{};UnresolvedUpns=@{}
            FeatureReasons=@{};UnresolvedAllExcept=[Collections.Generic.List[hashtable]]::new()}
        foreach ($feature in 'PimGroups','Approvers','AccessReviews','AccessPackages') {
            $ev.FeatureReasons[$feature]=''
            $ev.DependentUpns[$feature]=[Collections.Generic.HashSet[string]]::new()
            $ev.UnresolvedUpns[$feature]=[Collections.Generic.HashSet[string]]::new()
        }
        if ($State -eq 'Present') { [void]$ev.DependentUpns.PimGroups.Add($c.UPN) }
        if ($State -eq 'Unknown') { [void]$ev.UnresolvedUpns.PimGroups.Add($c.UPN) }
        $seat.Tenant.EntraGovernance=$ev
        (Get-EntraGovernanceState -Ctx $c -Tenant $seat.Tenant).State | Should -Be $State
        $result=Invoke-B1CardSeat $seat @($script:rules | Where-Object Priority -in 200,232)
        $target=58.08d
        if ($Status -eq 'Member') {
            if ($State -eq 'Absent') { $target=32.76d }
            if ($State -eq 'Unknown') { $target=0d }
        } else {
            $result.Cards.Priority | Should -Not -Contain 200
            $later=$result.Cards | Where-Object Priority -eq 232
            $later.Confidence | Should -Be High
            $later.Savings | Should -Be 58.08d
        }
        $result.Row.'Estimated Annual Savings (EUR)' | Should -Be $target
    }
    It 'requires both measured seat limits on 278 for <Condition>' -ForEach @(
        foreach ($condition in 'Below','ConsumedMissing','ProvisionedMissing','ConsumedFull','ProvisionedFull') {
            @{Condition=$condition}
        }
    ) {
        $seat=New-B1CardSeat -Mode Clear -Skus EXCHANGESTANDARD,O365_BUSINESS -Size 10
        $seat.Tenant.TenantFamily='Business'
        $seat.Tenant.BusinessFamilyConsumed=10
        $seat.Tenant.BusinessFamilyProvisioned=10
        switch ($Condition) {
            ConsumedMissing { $seat.Tenant.Remove('BusinessFamilyConsumed') }
            ProvisionedMissing { $seat.Tenant.Remove('BusinessFamilyProvisioned') }
            ConsumedFull { $seat.Tenant.BusinessFamilyConsumed=300 }
            ProvisionedFull { $seat.Tenant.BusinessFamilyProvisioned=300 }
        }
        $r=Invoke-B1CardSeat $seat @($script:rules | Where-Object Priority -eq 278)
        if ($Condition -eq 'Below') { $r.Cards[0].Savings | Should -Be 27.72d }
        else { $r.Cards.Count | Should -Be 0 }
    }
}
