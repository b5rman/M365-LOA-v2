BeforeAll {
    $root=Split-Path $PSScriptRoot
    foreach ($m in 'Helpers','EntraCollection','ScenarioEngine','UserContext','OutputWriter','TagDisplay','AssessmentText') {
        Import-Module "$root/modules/$m.psm1" -DisableNameChecking -Force
    }
    . "$PSScriptRoot/B1Parity/B1CardRoutes.ps1"
    $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
    $script:catalog=Initialize-SkuData -ScriptRoot $root
    $script:rules=@(Import-Scenarios "$root/scenarios")
    $guest=@($script:rules | Where-Object Priority -eq 125)
    function Get-GuestCopy($Seat,$Rules=$guest,[switch]$Legacy) {
        $Seat.Tenant.IncludeAssessmentText=!$Legacy
        $result=Invoke-B1CardSeat $Seat $Rules
        if (!$Legacy) {
            Add-LoaAssessmentPresentation $Seat.Ctx $result.Cards $result.Row D90 @{} | Should -Be Reviewed
        }
        $result.Row
    }
    $allowance=' The estimate includes €6.41/mo for a possible Entra ID P1 replacement.'
}
Describe 'Guest coverage and the selected estimate' {
    It 'keeps the Exchange price on the actual swap and the allowance separately' {
        $row=Get-GuestCopy (New-B1CardSeat -Guest -Mode Inclusion -Size 46000)
        $row.Assessment | Should -Match 'Exchange Online Plan 1 .?€3\.50/mo'
        $row.Assessment | Should -Not -Match 'UserMailbox|  '
    }
    It 'states what is released and how the earlier amount relates to a residual win' {
        $seat=New-B1CardSeat -Guest -Mode Inclusion -Size 53000 -Skus SPE_E3,EMS
        $p=@{FRONTLINE=@(@{Tag='FRONTLINE';Tier=2;Savings=430d;Metadata=@{FlaggedSkus=@('SPE_E3')}})}
        $card=& $guest[0].Evaluate $seat.Ctx $p $seat.Tenant
        $card.Savings | Should -Be 54.12d
        $card.Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'EMS')))
        $card.Text | Should -Match 'The guest estimate excludes the €430\.00/yr'
        $card.Text | Should -Not -Match 'figure above'
        $card.Text | Should -Match '€484\.12/yr'
        $card.Text | Should -Match '€54\.12/yr'
        $card.Text | Should -Not -Match 'Exchange Online Plan 2'
    }
    It 'does not turn a mixed list and exclusion into a second charge' {
        $seat=New-B1CardSeat -Guest -Mode Unavailable -Size 46000
        $seat.Ctx.CaScopeEvidence.General.Causes=@('DirectExclusion','PolicyList')
        $seat.Ctx.CaScopeEvidence.General.Note='The audit could not confirm whether a group excludes this account from Conditional Access.'
        $row=Get-GuestCopy $seat
        foreach($text in $row.'Assessment Summary',$row.'Assessment Details'){
            $text | Should -Match 'policy list'
            $text | Should -Match 'group excludes'
            [regex]::Matches($text,'€6\.41/mo').Count | Should -Be 1
            $text | Should -Not -Match 'retains the replacement cost'
        }
    }
    It 'keeps the protected decision and equality in display-disabled output' {
        foreach($mode in 'Inclusion','Unavailable'){
            $s=New-B1CardSeat -Guest -Mode $mode -Skus EXCHANGESTANDARD,AAD_PREMIUM -Size 100
            $copy=(Get-GuestCopy $s -Legacy).Assessment
            if($mode -eq 'Inclusion'){ $copy | Should -Match 'includes no replacement cost' }
            else { $copy | Should -Match 'would cost the same' }
        }
    }
    It 'formats the exact shared sentence under a decimal comma culture' {
        $old=[cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture='fr-FR'
            Get-LoaP1AllowanceSentence -MonthlyPrice 6.41d | Should -BeExactly $allowance
            Get-LoaP1AllowanceSentence -MonthlyPrice 5.126d | Should -BeExactly $allowance.Replace('6.41','5.13')
        } finally { [cultureinfo]::CurrentCulture=$old }
    }

    It 'keeps one allowance and the actual cause for <Gap>' -ForEach @(
        @{Gap='Inclusion';Reason='group'}
        @{Gap='Unavailable';Reason='could not read the Conditional Access policy list'}
        @{Gap='Partial';Reason='policy list was incomplete'}
        @{Gap='Role';Reason='role'}
        @{Gap='Legacy';Reason='group'}
        @{Gap='Mixed';Reason='role'}
    ) {
        $mode=if ($Gap -in 'Unavailable','Partial','Mixed') {'Unavailable'} else {'Inclusion'}
        $seat=New-B1CardSeat -Guest -Mode $mode -Size 46000
        $c=$seat.Ctx
        if ($Gap -eq 'Partial') { $c.CaScopeEvidence.General.Note='The policy list was incomplete, so Conditional Access coverage is uncertain.' }
        if ($Gap -in 'Role','Legacy','Mixed') { $c.CaScopeEvidence=$null }
        if ($Gap -eq 'Role') { $c.MissingDataSources=@('EntraCARoles') }
        if ($Gap -eq 'Mixed') { $c.MissingDataSources+='EntraCARoles' }
        $c.MissingDataSourcesStr=$c.MissingDataSources -join '; '
        $row=Get-GuestCopy $seat
        $legacy=Get-GuestCopy $seat -Legacy
        foreach ($text in $row.Assessment,$row.'Assessment Summary',$row.'Assessment Details',$legacy.Assessment) {
            $text | Should -Match $Reason
            $text.Contains($allowance) | Should -BeTrue -Because $text
            [regex]::Matches($text,'€6\.41/mo').Count | Should -Be 1
            $text | Should -Not -Match 'Conditional Access coverage was not measured|targeted by \d+|no replacement cost'
            if ($Gap -eq 'Mixed') { $text | Should -Match 'policy list' }
        }
        $row.Assessment | Should -Match 'Potential annual savings: €357\.12/yr\.$'
    }
    It 'badges the annual saving separately from the monthly allowance' {
        $seat=New-B1CardSeat -Guest -Mode Inclusion -Size 46000
        $row=Get-GuestCopy $seat
        $html=Get-Content "$root/postprocess/M365-Heatmap.ps1" -Raw
        $extract=[regex]::Match($html,'(?s)function extractAmount\(body\).*?(?=const REC_LABEL_COLORS)').Value
        $extract | Should -Not -BeNullOrEmpty
        $js="$TestDrive/guest-badge.js"
        ($extract + 'console.log(JSON.stringify(extractAmount(process.argv[2])));') | Set-Content $js
        foreach ($text in $row.Assessment,$row.'Assessment Details') {
            $result=(& node $js $text) | ConvertFrom-Json
            $LASTEXITCODE | Should -Be 0
            $result.amount | Should -BeExactly 'Potential annual savings: €357.12/yr'
            $result.body.Contains($allowance) | Should -BeTrue
            $result.body | Should -Not -Match '€357\.12'
        }
    }

    It 'keeps the existing inclusion booking explicit without a P1 charge' {
        $s=New-B1CardSeat -Guest -Mode Inclusion -Skus EXCHANGESTANDARD,AAD_PREMIUM -Size 100
        $r=Get-GuestCopy $s
        foreach($text in $r.Assessment,$r.'Assessment Summary',$r.'Assessment Details'){
            $text | Should -Match 'The estimate includes no replacement cost for Entra ID P1\.'
            $text | Should -Not -Match '€6\.41/mo|through its role'
        }
    }

    It 'leaves one allowance with the shared mailbox assessment' {
        $s=New-B1CardSeat -Guest -Mode Inclusion -Shared
        $r=Get-GuestCopy $s $script:rules
        foreach($text in $r.Assessment,$r.'Assessment Details'){
            $text | Should -Match 'The guest review adds no further saving to the shared mailbox estimate\.'
            [regex]::Matches($text,'€6\.41/mo').Count | Should -Be 1
            $text | Should -Not -Match 'Removing every license on this account'
        }
        [regex]::Matches($r.'Assessment Summary','group (includes|targeted)').Count | Should -Be 1
    }

    It 'names the selected mailbox plan at break-even for <Plan>' -ForEach @(
        @{ Plan='Exchange Online Plan 1'; Sku='EXCHANGESTANDARD'; Size=100 }
        @{ Plan='Exchange Online Plan 2'; Sku='EXCHANGEENTERPRISE'; Size=53000 }
    ) {
        $s=New-B1CardSeat -Guest -Mode Unavailable -Skus $Sku,AAD_PREMIUM -Size $Size
        $c=& $guest[0].Evaluate $s.Ctx @{} $s.Tenant
        $c.Savings | Should -Be 0
        $c.Tier | Should -Be 2
        $c.Text | Should -Match ([regex]::Escape("$Plan with a possible Entra ID P1 requirement would cost the same as the current licenses."))
        $c.Text | Should -Not -Match 'costs more|estimate includes €'
    }
    It 'names only the priced replacements at break-even when Exchange coverage stays' {
        $s=New-B1CardSeat -Guest -Mode Unavailable -Skus SPB,EXCHANGESTANDARD -Size 100
        # Model a discounted suite and a free retained mailbox without changing the shared catalogue.
        $data=$s.Tenant.SkuData.Clone()
        $data.MonthlyPrices=$data.MonthlyPrices.Clone()
        $data.MonthlyPrices.EXCHANGESTANDARD=0d
        $data.MonthlyPrices.SPB=$data.MonthlyPrices.AAD_PREMIUM + $data.MonthlyPrices.ATP_ENTERPRISE
        $data.FreeSkuSet=[Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGESTANDARD'))
        $s.Tenant.SkuData=$data
        $s.Ctx.AnnualCost=12d*$data.MonthlyPrices.SPB
        $s.Ctx.MdoCoverageNonBuiltIn=$true
        (Get-PaidSkuStack $s.Ctx $s.Tenant) | Should -Be @('SPB')
        $c=& $guest[0].Evaluate $s.Ctx @{} $s.Tenant
        $c.Savings | Should -Be 0
        $c.Tier | Should -Be 2
        $c.Text | Should -Match 'MDO P1 and a possible Entra ID P1 replacement would cost the same'
        $c.Text | Should -Not -Match 'with a possible Entra ID P1 requirement'
    }

    It 'shows the independent Kiosk saving and a break-even guest comparison' {
        $s=New-B1CardSeat -Guest -Mode Unavailable -Skus EXCHANGESTANDARD,AAD_PREMIUM -Size 100
        $r=Get-GuestCopy $s $script:rules
        $r.'Assessment Summary' | Should -Match 'The €21\.24 annual estimate applies only to the move to Exchange Online Kiosk\.'
        foreach($text in $r.Assessment,$r.'Assessment Details'){
            $text | Should -Match 'possible Entra ID P1 requirement would cost the same'
            $text | Should -Not -Match 'Keeping Exchange Online|costs more|estimate includes €6\.41'
        }
    }

    It 'describes the unbooked no-mailbox option separately from the prior saving' {
        $seat=New-B1CardSeat -Mode Unavailable -Guest -Size 0
        $seat.Ctx.MailboxType='None'
        $prior=@{FRONTLINE=@(@{Tag='FRONTLINE';Tier=2;Savings=443.28d;Metadata=@{FlaggedSkus=@('SPE_E3')}})}
        $card=& $guest[0].Evaluate $seat.Ctx $prior $seat.Tenant
        $card.Savings | Should -Be 0
        $card.Text | Should -Match 'a possible Entra ID P1 replacement'
        $card.Text | Should -Match '€399\.12/yr'
        $card.Text | Should -Match '€443\.28/yr'
        $card.Text | Should -Not -Match 'The estimate includes €|with possible Entra ID P1'
    }
    It 'does not confirm policy scope beside an unread exclusion and <Scenario>' -ForEach @(@{Scenario="B2B"},@{Scenario="Unsupplied"}) {
        $s=New-B1CardSeat -Mode Exclusion -Skus $(if($Scenario -eq 'B2B'){'AAD_PREMIUM'}else{'POWER_BI_PRO'}) -Guest -Size 0
        $s.Ctx.MailboxType='None'
        $s.Tenant.B2bGuestsCovered=$Scenario -eq 'B2B'
        $r=Get-GuestCopy $s
        $r.Assessment | Should -Not -Match 'dependencies detected on this account \(Conditional Access|targeted by|detected policy dependencies|estimate includes €'
    }
    It 'preserves an independent confirmed match' {
        $s=New-B1CardSeat -Guest -Mode Independent
        $r=Get-GuestCopy $s
        $r.'Assessment Details' | Should -Match 'targeted by 1 Conditional Access policy'
        $r.Assessment | Should -Not -Match 'possible Entra ID P1'
    }
    It 'keeps other missing services separate from the P1 allowance' {
        $s=New-B1CardSeat -Guest -Mode Unavailable
        $s.Tenant.MdoCoverageChecked=$false
        $r=Get-GuestCopy $s
        $r.Assessment | Should -Match 'Defender for Office 365 coverage was not measured'
        $r.Assessment | Should -Not -Match 'Conditional Access and Defender'
    }
    It 'explains a prior removal on the large mailbox even without earlier metadata' {
        $s=New-B1CardSeat -Guest -Mode Inclusion -Size 53000
        $card=& $guest[0].Evaluate $s.Ctx @{Prior=@(@{Tier=1;Savings=1d})} $s.Tenant
        $card.Savings | Should -Be 0
        $card.Text | Should -Match 'separate assessment'
        $card.Text | Should -Not -Match 'costs more|The estimate includes €'
    }
    It 'never states a booked allowance on a <_> route' -ForEach 'Blocked','Unpriced','Earlier','B2B' {
        $s=New-B1CardSeat -Guest -Mode Inclusion -Size 46000
        $price=$script:catalog.MonthlyPrices.AAD_PREMIUM
        $prior=@{}
        try {
            switch($_){
                Blocked { $s.Tenant.Remove('ComplianceData') }
                Unpriced { $script:catalog.MonthlyPrices.AAD_PREMIUM=0d }
                Earlier { $prior.Prior=@(@{Tag='Prior';Tier=1;Savings=1d;Metadata=@{}}) }
                B2B { $s.Tenant.B2bGuestsCovered=$true }
            }
            $card=& $guest[0].Evaluate $s.Ctx $prior $s.Tenant
            $card.Text | Should -Not -BeNullOrEmpty
            $card.Text | Should -Not -Match 'The estimate includes €|retains the replacement cost'
            switch($_){
                Blocked { $card.Metadata.RemediationIneligible | Should -BeTrue }
                Unpriced { $card.Text | Should -Match 'no pricing|could not be priced' }
                Earlier {
                    $card.Savings | Should -Be 0
                    $card.Text | Should -Match 'separate assessment'
                    $card.Text | Should -Not -Match 'costs more'
                }
                B2B { $card.Savings | Should -Be 434.04d }
            }
        } finally { $script:catalog.MonthlyPrices.AAD_PREMIUM=$price }
    }
}
