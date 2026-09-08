using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $all = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:s120 = $all | Where-Object Tag -eq 'EXO_RIGHTSIZE'
    $script:s130 = $all | Where-Object Tag -eq 'LEGACY_SERVICE'
    $script:s205 = $all | Where-Object Tag -eq 'EXO_KIOSK'
    $script:s275 = $all | Where-Object Tag -eq 'EXO_SHELFWARE'
    $script:s278 = $all | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY'

    function New-EtpTenant {
        @{ SkuData=$script:sku; AvailableData=@('ActivityData','EmailAppUsageData'); Lookups=@{Activations=@{}}; BusinessFamilyProvisioned=0; ExoConnected=$true }
    }
    function New-EtpCtx([ValidateSet('120','205')][string]$Kind, [switch]$WithApps) {
        $c=[UserContext]::new(); $c.UPN='price@test.invalid'; $c.IsLicensed=$true; $c.IsAccountEnabled=$true
        $c.CaPolicies=''; $c.RiskPolicies=''; $c.MdoPolicyCoverage=''; $c.MailboxType='UserMailbox'; $c.MailboxLocation='Cloud'
        $c.MailboxSizeMB=500; $c.HasArchiveMailbox=$false; $c.AutoExpandingArchive=$false; $c.IsLitigationHold=$false
        $c.IsSharedMailbox=$false; $c.IsRoomOrEquipment=$false; $c.IsDormant=$false; $c.IsAdmin=$false
        if($Kind -eq '120') {
            $c.SkuList=@('EXCHANGEENTERPRISE'); $c.MonthlyCost=6.90; $c.AnnualCost=82.80
            $c.Mailbox=[pscustomobject]@{x=1}; $c.Email=[pscustomobject]@{x=1}; $c.EmailIntensity='Low'
            $c.EmailTotal=12; $c.EmailSend=5; $c.EmailReceive=7
        } else {
            $c.SkuList=if($WithApps){@('EXCHANGESTANDARD','OFFICESUBSCRIPTION')}else{@('EXCHANGESTANDARD')}
            $c.MonthlyCost=if($WithApps){[decimal](Get-SkuMonthlyPrice 'EXCHANGESTANDARD')+[decimal](Get-SkuMonthlyPrice 'OFFICESUBSCRIPTION')}else{3.50}
            $c.AnnualCost=[math]::Round($c.MonthlyCost*12,2)
            $c.UsesOutlookDesktop=$false; $c.EmailClientsStr='OWA'; $c.EmailRead=12; $c.EmailTotal=12
            $c.EmailApp=[pscustomobject]@{'User Principal Name'=$c.UPN}
        }
        $c
    }
    function Get-EtpRow($Ctx,$Recs) {
        Build-UserRow -Context $Ctx -Recommendations $Recs -PrimaryCategory (Get-PrimaryCategory $Recs) -SkuInventoryData @{}
    }
    function New-Etp130Ctx {
        $c=New-EtpCtx 120; $c.EmailTotal=12; $c.EmailSend=5; $c.EmailReceive=7
        $c.EmailApp=[pscustomobject]@{'POP3 App'='True'}; $c.TeamsTotal=0; $c.ODTotal=0; $c.SPTotal=0
        $c
    }
}

Describe 'Exchange downgrade target prices' {
    It '120 missing Plan 1 price emits an unclaimed zero Review and row savings zero' {
        $p=$script:sku.MonthlyPrices; $had=$p.ContainsKey('EXCHANGESTANDARD'); $old=if($had){$p['EXCHANGESTANDARD']}else{$null}
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); $ctx=New-EtpCtx 120
            $recs=@(Invoke-Scenarios @($script:s120) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r.Count|Should -Be 1; $r[0].Tier|Should -Be 2; $r[0].Confidence|Should -Be Review; $r[0].Savings|Should -Be 0
            $r[0].Text|Should -Match 'Plan 1'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match '0[.,]00/mo|82[.,]80|potential savings|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            [decimal](Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)'|Should -Be 0
        } finally { if($had){$p['EXCHANGESTANDARD']=$old}else{[void]$p.Remove('EXCHANGESTANDARD')} }
    }
    It '120 authored-zero Plan 1 is known and preserves the full delta and claim' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGESTANDARD']
        try { $p['EXCHANGESTANDARD']=[decimal]0; $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) (New-EtpTenant)|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 82.80; $r[0].Confidence|Should -Be Medium
            @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGEENTERPRISE'
        } finally { $p['EXCHANGESTANDARD']=$old }
    }
    It '120 normal prices preserve the 40.80 annual delta and claim' {
        $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) (New-EtpTenant)|Where-Object Tag -eq 'EXO_RIGHTSIZE')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 40.80; $r[0].Confidence|Should -Be Medium
        @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGEENTERPRISE'
    }
    It '120 missing price retains the EXO-unverified hold/archive disclosure without a conditional euro claim' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGESTANDARD']
        try { [void]$p.Remove('EXCHANGESTANDARD'); $t=New-EtpTenant; $t.ExoConnected=$false
            $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) $t|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r[0].Savings|Should -Be 0; $r[0].Text|Should -Match 'hold and archive state could not be verified'
            $r[0].Text|Should -Not -Match 'would free approximately|potential savings|0[.,]00/mo'
        } finally { $p['EXCHANGESTANDARD']=$old }
    }
    It '120 known-price EXO-unverified hedge books zero and stamps no Plan 2 claim' {
        $t=New-EtpTenant; $t.ExoConnected=$false
        $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) $t|Where-Object Tag -eq 'EXO_RIGHTSIZE')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
        $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
    }
    It 'real 120 to 275 chain releases shelfware only for the missing-target zero review' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGESTANDARD']; $ctx=New-EtpCtx 120
        $ctx.EmailTotal=0; $ctx.EmailSend=0; $ctx.EmailReceive=0; $ctx.EmailRead=0
        try { [void]$p.Remove('EXCHANGESTANDARD'); $x=@(Invoke-Scenarios @($script:s120,$script:s275) $ctx (New-EtpTenant))
            $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $b=@($x|Where-Object Tag -eq 'EXO_SHELFWARE')
            $a.Count|Should -Be 1; $a[0].Savings|Should -Be 0; $b.Count|Should -Be 1; $b[0].Savings|Should -Be 82.80
            [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 82.80
        } finally { $p['EXCHANGESTANDARD']=$old }
        $x=@(Invoke-Scenarios @($script:s120,$script:s275) $ctx (New-EtpTenant))
        $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $a.Count|Should -Be 1; $a[0].Savings|Should -Be 40.80
        @($x|Where-Object Tag -eq 'EXO_SHELFWARE').Count|Should -Be 0
        [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 40.80
    }
    It 'real 120 to 130 chain cannot transfer a missing Plan 1 price into a full-source legacy-service claim' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGESTANDARD']
        try { [void]$p.Remove('EXCHANGESTANDARD'); $ctx=New-Etp130Ctx
            $x=@(Invoke-Scenarios @($script:s120,$script:s130) $ctx (New-EtpTenant)); $r120=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $r130=@($x|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r120.Count|Should -Be 1; $r120[0].Savings|Should -Be 0
            $r130.Count|Should -Be 1; $r130[0].Savings|Should -Be 0; $r130[0].Confidence|Should -Be Review
            $r130[0].Text|Should -Match 'Plan 1'; $r130[0].Text|Should -Match 'not in the current price list'
            $r130[0].Text|Should -Match 'POP3'; $r130[0].Text|Should -Match 'OAuth'
            $r130[0].Text|Should -Not -Match '0[.,]00/mo|82[.,]80|Potential savings|would free approximately'
            $r130[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 0
        } finally { $p['EXCHANGESTANDARD']=$old }
    }
    It 'real 120 to 130 normal-price chain keeps the 40.80 claim solely on 120' {
        $ctx=New-Etp130Ctx; $x=@(Invoke-Scenarios @($script:s120,$script:s130) $ctx (New-EtpTenant))
        $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $b=@($x|Where-Object Tag -eq 'LEGACY_SERVICE')
        $a.Count|Should -Be 1; $a[0].Savings|Should -Be 40.80
        $b.Count|Should -Be 1; $b[0].Savings|Should -Be 0; $b[0].Confidence|Should -Be Review
        [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 40.80
    }
    It 'real 120 to 130 authored-zero Plan 1 chain keeps the 82.80 known-price claim solely on 120' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGESTANDARD']
        try { $p['EXCHANGESTANDARD']=[decimal]0; $ctx=New-Etp130Ctx
            $x=@(Invoke-Scenarios @($script:s120,$script:s130) $ctx (New-EtpTenant)); $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $b=@($x|Where-Object Tag -eq 'LEGACY_SERVICE')
            $a.Count|Should -Be 1; $a[0].Savings|Should -Be 82.80
            $b.Count|Should -Be 1; $b[0].Savings|Should -Be 0; $b[0].Confidence|Should -Be Review
            [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 82.80
        } finally { $p['EXCHANGESTANDARD']=$old }
    }
    It '130 keeps known Plan 1 savings while disclosing that an optional Kiosk quote is unavailable' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGEDESKLESS']
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-Etp130Ctx
            $r=@(Invoke-Scenarios @($script:s130) $ctx (New-EtpTenant)|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 40.80
            $r[0].Text|Should -Match 'Exchange Kiosk'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match 'Kiosk[^.]*0[.,]00'
        } finally { $p['EXCHANGEDESKLESS']=$old }
    }
    It '205 missing Kiosk price emits an unclaimed zero Review and row savings zero' {
        $p=$script:sku.MonthlyPrices; $had=$p.ContainsKey('EXCHANGEDESKLESS'); $old=if($had){$p['EXCHANGEDESKLESS']}else{$null}
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-EtpCtx 205
            $recs=@(Invoke-Scenarios @($script:s205) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'EXO_KIOSK')
            $r.Count|Should -Be 1; $r[0].Tier|Should -Be 2; $r[0].Confidence|Should -Be Review; $r[0].Savings|Should -Be 0
            $r[0].Text|Should -Match 'Exchange Kiosk'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match '0[.,]00/mo|42[.,]00|Savings:|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            [decimal](Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)'|Should -Be 0
        } finally { if($had){$p['EXCHANGEDESKLESS']=$old}else{[void]$p.Remove('EXCHANGEDESKLESS')} }
    }
    It '205 authored-zero Kiosk is known and preserves the full delta and claim' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGEDESKLESS']
        try { $p['EXCHANGEDESKLESS']=[decimal]0; $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) (New-EtpTenant)|Where-Object Tag -eq 'EXO_KIOSK')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 42.00; $r[0].Confidence|Should -Be Medium
            @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGESTANDARD'
        } finally { $p['EXCHANGEDESKLESS']=$old }
    }
    It '205 normal prices preserve the 21.24 annual delta and claim' {
        $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) (New-EtpTenant)|Where-Object Tag -eq 'EXO_KIOSK')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 21.24; $r[0].Confidence|Should -Be Medium
        @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGESTANDARD'
    }
    It '205 missing price retains the unmeasured-client and EXO hold/archive disclosures without a euro claim' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGEDESKLESS']
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $t=New-EtpTenant; $t.AvailableData=@('ActivityData'); $t.ExoConnected=$false
            $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) $t|Where-Object Tag -eq 'EXO_KIOSK')
            $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'client usage could not be measured'; $r[0].Text|Should -Match 'hold'
            ([regex]::Matches($r[0].Text,'litigation hold status could not be verified')).Count|Should -Be 1
            $r[0].Text|Should -Not -Match 'would free approximately|Savings:|0[.,]00/mo'
        } finally { $p['EXCHANGEDESKLESS']=$old }
    }
    It '205 known-price EXO-unverified hedge books zero and stamps no Plan 1 claim' {
        $t=New-EtpTenant; $t.ExoConnected=$false
        $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) $t|Where-Object Tag -eq 'EXO_KIOSK')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
        $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
    }
    It 'real 205 to 278 chain releases consolidation only for the missing-target zero review' {
        $p=$script:sku.MonthlyPrices; $old=$p['EXCHANGEDESKLESS']; $ctx=New-EtpCtx 205 -WithApps
        $t=New-EtpTenant; $t.TenantFamily='SMB'; $t.BusinessFamilyConsumed=0
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $x=@(Invoke-Scenarios @($script:s205,$script:s278) $ctx $t)
            $a=@($x|Where-Object Tag -eq 'EXO_KIOSK'); $b=@($x|Where-Object Tag -eq 'BUNDLE_OPPORTUNITY')
            $a.Count|Should -Be 1; $a[0].Savings|Should -Be 0; $b.Count|Should -Be 1; $b[0].Savings|Should -Be 83.16
            [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 83.16
        } finally { $p['EXCHANGEDESKLESS']=$old }
        $x=@(Invoke-Scenarios @($script:s205,$script:s278) $ctx $t)
        $a=@($x|Where-Object Tag -eq 'EXO_KIOSK'); $a.Count|Should -Be 1; $a[0].Savings|Should -Be 21.24
        @($x|Where-Object Tag -eq 'BUNDLE_OPPORTUNITY').Count|Should -Be 0
        [decimal](Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)'|Should -Be 21.24
    }
}
