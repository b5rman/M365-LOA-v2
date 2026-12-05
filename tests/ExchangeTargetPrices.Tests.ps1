using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force
    $script:sku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $all = Import-Scenarios -Path "$PSScriptRoot\..\scenarios"
    $script:s120 = $all | Where-Object Tag -eq 'EXO_RIGHTSIZE'
    $script:s130 = $all | Where-Object Tag -eq 'LEGACY_SERVICE'
    $script:s205 = $all | Where-Object Tag -eq 'EXO_KIOSK'
    $script:s275 = $all | Where-Object Tag -eq 'EXO_SHELFWARE'
    $script:s278 = $all | Where-Object Tag -eq 'BUNDLE_OPPORTUNITY'

    function New-EtpTenant {
        @{ SkuData=$script:sku; AvailableData=@('ActivityData','EmailAppUsageData'); Lookups=@{Activations=@{}}; BusinessFamilyProvisioned=0; ExoConnected=$true
           # Audit finding 37: the test tenant read every DLP policy and found none, so no Exchange DLP right is at stake.
           ComplianceData = @{ Loaded = $true; RetentionPoliciesLoaded = $false; SensitivityLabelsLoaded = $false; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{} } }
    }
    function Save-EtpPriceState([string]$Key) {
        $map=$script:sku.MonthlyPrices
        @{Present=$map.ContainsKey($Key);Value=if($map.ContainsKey($Key)){$map[$Key]}else{$null}}
    }
    function Restore-EtpPriceState([string]$Key,$State) {
        $map=$script:sku.MonthlyPrices
        if($State.Present){$map[$Key]=$State.Value}else{[void]$map.Remove($Key)}
    }
    function New-EtpCtx([ValidateSet('120','205')][string]$Kind, [switch]$WithApps) {
        $c=[UserContext]::new(); $c.UPN='price@test.invalid'; $c.IsLicensed=$true; $c.IsAccountEnabled=$true
        $c.HoldEvidenceState = 'Affirmative'; $c.HoldEvidenceKinds = [string[]]@('LitigationHold')   # a set hold flag means a measured litigation hold
        $c.CaPolicies=''; $c.RiskPolicies=''; $c.MdoPolicyCoverage=''; $c.MailboxType='UserMailbox'; $c.MailboxLocation='Cloud'
        $c.MailboxSizeMB=500; $c.HasArchiveMailbox=$false; $c.AutoExpandingArchive=$false; $c.IsLitigationHold=$false
        $c.IsSharedMailbox=$false; $c.IsRoomOrEquipment=$false; $c.IsDormant=$false; $c.IsAdmin=$false
        if($Kind -eq '120') {
            $c.SkuList=@('EXCHANGEENTERPRISE'); $c.MonthlyCost=(ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'EXCHANGEENTERPRISE')); $c.AnnualCost=[math]::Round($c.MonthlyCost*12,2)
            $c.Mailbox=[pscustomobject]@{x=1}; $c.Email=[pscustomobject]@{x=1}; $c.EmailIntensity='Low'
            $c.EmailTotal=12; $c.EmailSend=5; $c.EmailReceive=7
        } else {
            $c.SkuList=if($WithApps){@('EXCHANGESTANDARD','OFFICESUBSCRIPTION')}else{@('EXCHANGESTANDARD')}
            $c.MonthlyCost=(ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'EXCHANGESTANDARD'))
            if($WithApps){$c.MonthlyCost += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'OFFICESUBSCRIPTION'))}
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
    function New-EtpLegacyBundleCtx([ValidateSet('EXCHANGESTANDARD','EXCHANGEDESKLESS')][string]$ExchangeSku, [switch]$Contradicted) {
        $c=New-EtpCtx 205
        $c.SkuList=@($ExchangeSku,'O365_BUSINESS')
        $c.MonthlyCost=(ConvertTo-StableDecimal (Get-SkuMonthlyPrice $ExchangeSku))+(ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'O365_BUSINESS'))
        $c.AnnualCost=[math]::Round($c.MonthlyCost*12,2)
        $c.EmailApp=[pscustomobject]@{'User Principal Name'=$c.UPN;'POP3 App'='True'}
        $c.EmailTotal=12; $c.EmailRead=12; $c.EmailSend=0; $c.EmailReceive=0
        $c.TeamsTotal=if($Contradicted){1}else{0}; $c.ODTotal=0; $c.SPTotal=0
        $c
    }
}

Describe 'Exchange downgrade target prices' {
    It 'price-state rollback preserves absent, present value, and present null exactly' {
        $p=$script:sku.MonthlyPrices; $key='TEST_EXACT_ROLLBACK'; $original=Save-EtpPriceState $key
        try {
            [void]$p.Remove($key); $absent=Save-EtpPriceState $key; $p[$key]=99; Restore-EtpPriceState $key $absent
            $p.ContainsKey($key)|Should -BeFalse
            $p[$key]=$null; $presentNull=Save-EtpPriceState $key; $p[$key]=99; Restore-EtpPriceState $key $presentNull
            $p.ContainsKey($key)|Should -BeTrue; $null -eq $p[$key]|Should -BeTrue
        } finally { Restore-EtpPriceState $key $original }
    }
    It '120 missing Plan 1 price emits an unclaimed zero Review and row savings zero' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); $ctx=New-EtpCtx 120
            $recs=@(Invoke-Scenarios @($script:s120) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r.Count|Should -Be 1; $r[0].Tier|Should -Be 2; $r[0].Confidence|Should -Be Review; $r[0].Savings|Should -Be 0
            $r[0].Text|Should -Match 'Plan 1'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match '0[.,]00/mo|82[.,]80|potential savings|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)')|Should -Be 0
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
    }
    It '120 authored-zero Plan 1 is known and preserves the full delta and claim' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'
        try { $p['EXCHANGESTANDARD']=[decimal]0; $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) (New-EtpTenant)|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 82.80d; $r[0].Confidence|Should -Be Medium
            @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGEENTERPRISE'
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
    }
    It '120 normal prices preserve the 40.80 annual delta and claim' {
        $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) (New-EtpTenant)|Where-Object Tag -eq 'EXO_RIGHTSIZE')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 40.80d; $r[0].Confidence|Should -Be Medium
        @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGEENTERPRISE'
    }
    It '120 suppresses a known <Case> Plan 2 to Plan 1 delta before any savings card is emitted' -ForEach @(
        @{ Case='equal-price'; Source=[decimal]3.50; Target=[decimal]3.50 }
        @{ Case='inverted-price'; Source=3.49d; Target=[decimal]3.50 }
        @{ Case='authored-zero-source'; Source=[decimal]0; Target=[decimal]3.50 }
    ) {
        $p=$script:sku.MonthlyPrices
        $sourceState=Save-EtpPriceState 'EXCHANGEENTERPRISE'; $targetState=Save-EtpPriceState 'EXCHANGESTANDARD'
        try {
            $p['EXCHANGEENTERPRISE']=$Source; $p['EXCHANGESTANDARD']=$Target
            $ctx=New-EtpCtx 120
            @((Invoke-Scenarios @($script:s120) $ctx (New-EtpTenant))|Where-Object Tag -eq 'EXO_RIGHTSIZE').Count|Should -Be 0
        } finally {
            Restore-EtpPriceState 'EXCHANGEENTERPRISE' $sourceState
            Restore-EtpPriceState 'EXCHANGESTANDARD' $targetState
        }
    }
    It '120 missing held Plan 2 price emits a zero Review without negative raw, row, or summary money' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEENTERPRISE'
        try {
            [void]$p.Remove('EXCHANGEENTERPRISE'); $ctx=New-EtpCtx 120
            $recs=@(Invoke-Scenarios @($script:s120) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'held Plan 2'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match '-\d|0[.,]00/mo|potential savings|would free approximately'
            $row=Get-EtpRow $ctx $recs
            (ConvertTo-StableDecimal $row.'Estimated Annual Savings (EUR)')|Should -Be 0
            $summary=Build-ExecutiveSummary -UserRows @($row) -SkuInventoryData @{}
            @($summary|Where-Object {(ConvertTo-StableDecimal $_.'Annual Amount (EUR)') -lt 0}).Count|Should -Be 0
        } finally { Restore-EtpPriceState 'EXCHANGEENTERPRISE' $state }
    }
    It '120 missing price retains the EXO-unverified hold/archive disclosure without a conditional euro claim' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'
        try { [void]$p.Remove('EXCHANGESTANDARD'); $t=New-EtpTenant; $t.ExoConnected=$false
            $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) $t|Where-Object Tag -eq 'EXO_RIGHTSIZE')
            $r[0].Savings|Should -Be 0; $r[0].Text|Should -Match 'hold and archive state could not be verified'
            $r[0].Text|Should -Not -Match 'would free approximately|potential savings|0[.,]00/mo'
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
    }
    It '120 known-price EXO-unverified hedge books zero and stamps no Plan 2 claim' {
        $t=New-EtpTenant; $t.ExoConnected=$false
        $r=@(Invoke-Scenarios @($script:s120) (New-EtpCtx 120) $t|Where-Object Tag -eq 'EXO_RIGHTSIZE')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
        $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
    }
    It 'real 120 to 275 chain releases shelfware only for the missing-target zero review' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'; $ctx=New-EtpCtx 120
        $ctx.EmailTotal=0; $ctx.EmailSend=0; $ctx.EmailReceive=0; $ctx.EmailRead=0
        try { [void]$p.Remove('EXCHANGESTANDARD'); $x=@(Invoke-Scenarios @($script:s120,$script:s275) $ctx (New-EtpTenant))
            $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $b=@($x|Where-Object Tag -eq 'EXO_SHELFWARE')
            $a.Count|Should -Be 1; $a[0].Savings|Should -Be 0; $b.Count|Should -Be 1; $b[0].Savings|Should -Be 82.80d
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 82.80d
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
        $x=@(Invoke-Scenarios @($script:s120,$script:s275) $ctx (New-EtpTenant))
        $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $a.Count|Should -Be 1; $a[0].Savings|Should -Be 40.8d
        @($x|Where-Object Tag -eq 'EXO_SHELFWARE').Count|Should -Be 0
        (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 40.8d
    }
    It 'real 120 to 130 chain cannot transfer a missing Plan 1 price into a full-source legacy-service claim' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'
        try { [void]$p.Remove('EXCHANGESTANDARD'); $ctx=New-Etp130Ctx
            $x=@(Invoke-Scenarios @($script:s120,$script:s130) $ctx (New-EtpTenant)); $r120=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $r130=@($x|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r120.Count|Should -Be 1; $r120[0].Savings|Should -Be 0
            $r130.Count|Should -Be 1; $r130[0].Savings|Should -Be 0; $r130[0].Confidence|Should -Be Review
            $r130[0].Text|Should -Match 'Plan 1'; $r130[0].Text|Should -Match 'not in the current price list'
            $r130[0].Text|Should -Match 'POP3'; $r130[0].Text|Should -Match 'OAuth'
            $r130[0].Text|Should -Not -Match '0[.,]00/mo|82[.,]80|Potential savings|would free approximately'
            $r130[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 0
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
    }
    It 'real 120 to 130 normal-price chain keeps the 40.80 claim solely on 120' {
        $ctx=New-Etp130Ctx; $x=@(Invoke-Scenarios @($script:s120,$script:s130) $ctx (New-EtpTenant))
        $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $b=@($x|Where-Object Tag -eq 'LEGACY_SERVICE')
        $a.Count|Should -Be 1; $a[0].Savings|Should -Be 40.80d
        $b.Count|Should -Be 1; $b[0].Savings|Should -Be 0; $b[0].Confidence|Should -Be Review
        (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 40.80d
    }
    It 'real 120 to 130 authored-zero Plan 1 chain keeps the 82.80 known-price claim solely on 120' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'
        try { $p['EXCHANGESTANDARD']=[decimal]0; $ctx=New-Etp130Ctx
            $x=@(Invoke-Scenarios @($script:s120,$script:s130) $ctx (New-EtpTenant)); $a=@($x|Where-Object Tag -eq 'EXO_RIGHTSIZE'); $b=@($x|Where-Object Tag -eq 'LEGACY_SERVICE')
            $a.Count|Should -Be 1; $a[0].Savings|Should -Be 82.80d
            $b.Count|Should -Be 1; $b[0].Savings|Should -Be 0; $b[0].Confidence|Should -Be Review
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 82.80d
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
    }
    It '130 keeps known Plan 1 savings while disclosing that an optional Kiosk quote is unavailable' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-Etp130Ctx
            $r=@(Invoke-Scenarios @($script:s130) $ctx (New-EtpTenant)|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 40.80d
            $r[0].Text|Should -Match 'Exchange Kiosk'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match 'Kiosk[^.]*0[.,]00'
        } finally { Restore-EtpPriceState 'EXCHANGEDESKLESS' $state }
    }
    It '130 missing Plan 1 price retains its independently eligible <Case> Kiosk alternative' -ForEach @(
        @{Case='known-price'; KioskPrice=1.73d}
        @{Case='authored-zero'; KioskPrice=[decimal]0}
    ) {
        $p=$script:sku.MonthlyPrices
        $plan1State=Save-EtpPriceState 'EXCHANGESTANDARD'; $kioskState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); $p['EXCHANGEDESKLESS']=$KioskPrice; $ctx=New-Etp130Ctx
            $recs=@(Invoke-Scenarios @($script:s130) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'Exchange Plan 1 or Exchange Kiosk \(note: Kiosk supports POP but not IMAP\) may be a better fit'
            $r[0].Text|Should -Match 'Plan 1 may be a suitable target, but its price is not in the current price list'
            $r[0].Text|Should -Not -Match 'Kiosk[^.]*price is not|0[.,]00/mo|Potential savings|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)')|Should -Be 0
        } finally {
            Restore-EtpPriceState 'EXCHANGESTANDARD' $plan1State
            Restore-EtpPriceState 'EXCHANGEDESKLESS' $kioskState
        }
    }
    It '130 missing Plan 1 and Kiosk prices discloses both independent missing-price inputs' {
        $p=$script:sku.MonthlyPrices
        $plan1State=Save-EtpPriceState 'EXCHANGESTANDARD'; $kioskState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-Etp130Ctx
            $r=@(Invoke-Scenarios @($script:s130) $ctx (New-EtpTenant)|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'Exchange Plan 1 or Exchange Kiosk \(its price is not in the current price list; Kiosk supports POP but not IMAP\) may be a better fit'
            $r[0].Text|Should -Match 'Plan 1 may be a suitable target, but its price is not in the current price list'
            $r[0].Text|Should -Not -Match '0[.,]00/mo|Potential savings|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
        } finally {
            Restore-EtpPriceState 'EXCHANGESTANDARD' $plan1State
            Restore-EtpPriceState 'EXCHANGEDESKLESS' $kioskState
        }
    }
    It '130 missing Plan 1 price does not disclose Kiosk when IMAP makes that alternative ineligible' {
        $p=$script:sku.MonthlyPrices
        $plan1State=Save-EtpPriceState 'EXCHANGESTANDARD'; $kioskState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); $p['EXCHANGEDESKLESS']=1.73d; $ctx=New-Etp130Ctx
            $ctx.EmailApp=[pscustomobject]@{'IMAP4 App'='True'}
            $r=@(Invoke-Scenarios @($script:s130) $ctx (New-EtpTenant)|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'Exchange Plan 1 may be a better fit'
            $r[0].Text|Should -Not -Match 'Exchange Kiosk'
        } finally {
            Restore-EtpPriceState 'EXCHANGESTANDARD' $plan1State
            Restore-EtpPriceState 'EXCHANGEDESKLESS' $kioskState
        }
    }
    It '130 blocked <Blocker> with missing Plan 2 target preserves blockers and emits no false-free money' -ForEach @(
        @{Blocker='hold'}
        @{Blocker='auto-expanding archive'}
        @{Blocker='45 GB size'}
    ) {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEENTERPRISE'
        try {
            [void]$p.Remove('EXCHANGEENTERPRISE'); $ctx=New-Etp130Ctx
            $ctx.SkuList=@('OFFICESUBSCRIPTION'); $ctx.MonthlyCost=(ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'OFFICESUBSCRIPTION')); $ctx.AnnualCost=[math]::Round($ctx.MonthlyCost*12,2)
            if($Blocker -eq 'hold'){$ctx.IsLitigationHold=$true}
            elseif($Blocker -eq 'auto-expanding archive'){$ctx.AutoExpandingArchive=$true}
            else{$ctx.MailboxSizeMB=46080}
            $recs=@(Invoke-Scenarios @($script:s130) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'LEGACY_SERVICE')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'Exchange Plan 1 is not a fit'; $r[0].Text|Should -Match 'Plan 2.*price is not in the current price list'
            if($Blocker -eq 'hold'){$r[0].Text|Should -Match 'mailbox is on litigation hold'}
            elseif($Blocker -eq 'auto-expanding archive'){$r[0].Text|Should -Match 'auto-expanding archive is active'}
            else{$r[0].Text|Should -Match '45 GB.*approaches Exchange Plan 1'}
            $r[0].Text|Should -Match 'POP3'; $r[0].Text|Should -Match 'OAuth'
            $r[0].Text|Should -Not -Match 'Plan 2 \([^)]*0[.,]00|Potential savings:|No savings available'
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)')|Should -Be 0
        } finally { Restore-EtpPriceState 'EXCHANGEENTERPRISE' $state }
    }
    It '205 missing Kiosk price emits an unclaimed zero Review and row savings zero' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-EtpCtx 205
            $recs=@(Invoke-Scenarios @($script:s205) $ctx (New-EtpTenant)); $r=@($recs|Where-Object Tag -eq 'EXO_KIOSK')
            $r.Count|Should -Be 1; $r[0].Tier|Should -Be 2; $r[0].Confidence|Should -Be Review; $r[0].Savings|Should -Be 0
            $r[0].Text|Should -Match 'Exchange Kiosk'; $r[0].Text|Should -Match 'not in the current price list'
            $r[0].Text|Should -Not -Match '0[.,]00/mo|42[.,]00|Savings:|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)')|Should -Be 0
        } finally { Restore-EtpPriceState 'EXCHANGEDESKLESS' $state }
    }
    It '205 authored-zero Kiosk is known and preserves the full delta and claim' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try { $p['EXCHANGEDESKLESS']=[decimal]0; $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) (New-EtpTenant)|Where-Object Tag -eq 'EXO_KIOSK')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 42.00; $r[0].Confidence|Should -Be Medium
            @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGESTANDARD'
        } finally { Restore-EtpPriceState 'EXCHANGEDESKLESS' $state }
    }
    It '205 normal prices preserve the 21.24 annual delta and claim' {
        $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) (New-EtpTenant)|Where-Object Tag -eq 'EXO_KIOSK')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 21.24d; $r[0].Confidence|Should -Be Medium
        @($r[0].Metadata.FlaggedSkus)|Should -Contain 'EXCHANGESTANDARD'
    }
    It '205 suppresses a positive-source known <Case> delta through the both-known non-positive guard' -ForEach @(
        @{Case='equal-price'; Source=[decimal]3.50; Target=[decimal]3.50}
        @{Case='inverted-price'; Source=3.49d; Target=[decimal]3.50}
    ) {
        $p=$script:sku.MonthlyPrices
        $sourceState=Save-EtpPriceState 'EXCHANGESTANDARD'; $targetState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            $p['EXCHANGESTANDARD']=$Source; $p['EXCHANGEDESKLESS']=$Target; $ctx=New-EtpCtx 205
            $ctx.MonthlyCost|Should -BeGreaterThan 0
            @((Invoke-Scenarios @($script:s205) $ctx (New-EtpTenant))|Where-Object Tag -eq 'EXO_KIOSK').Count|Should -Be 0
        } finally {
            Restore-EtpPriceState 'EXCHANGESTANDARD' $sourceState
            Restore-EtpPriceState 'EXCHANGEDESKLESS' $targetState
        }
    }
    It '205 both missing prices names both inputs and books zero from a production-faithful zero-cost context' {
        $p=$script:sku.MonthlyPrices; $sourceState=Save-EtpPriceState 'EXCHANGESTANDARD'; $targetState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-EtpCtx 205
            $ctx.MonthlyCost|Should -Be 0; $ctx.AnnualCost|Should -Be 0
            $r=@(Invoke-Scenarios @($script:s205) $ctx (New-EtpTenant)|Where-Object Tag -eq 'EXO_KIOSK')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'held Exchange Plan 1 and the Exchange Kiosk target'; $r[0].Text|Should -Not -Match '0[.,]00/mo'
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $sourceState; Restore-EtpPriceState 'EXCHANGEDESKLESS' $targetState }
    }
    It '205 authored-zero source with missing target suppresses an impossible saving opportunity' {
        $p=$script:sku.MonthlyPrices; $sourceState=Save-EtpPriceState 'EXCHANGESTANDARD'; $targetState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            $p['EXCHANGESTANDARD']=[decimal]0; [void]$p.Remove('EXCHANGEDESKLESS'); $ctx=New-EtpCtx 205
            @((Invoke-Scenarios @($script:s205) $ctx (New-EtpTenant))|Where-Object Tag -eq 'EXO_KIOSK').Count|Should -Be 0
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $sourceState; Restore-EtpPriceState 'EXCHANGEDESKLESS' $targetState }
    }
    It '205 source absent with known target emits an unclaimed zero Review naming the held source' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGESTANDARD'
        try {
            [void]$p.Remove('EXCHANGESTANDARD'); $ctx=New-EtpCtx 205
            $r=@((Invoke-Scenarios @($script:s205) $ctx (New-EtpTenant))|Where-Object Tag -eq 'EXO_KIOSK')
            $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'held Exchange Plan 1 price is not in the current price list'
            $r[0].Text|Should -Not -Match '0[.,]00/mo|Savings:|would free approximately'
            $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
        } finally { Restore-EtpPriceState 'EXCHANGESTANDARD' $state }
    }
    It '205 missing MonthlyPrices metadata names both inputs without changing the global catalogue' {
        $ctx=New-EtpCtx 205; $tenant=New-EtpTenant; $tenant.SkuData=$script:sku.Clone(); $tenant.SkuData.MonthlyPrices=$null
        $r=@(Invoke-Scenarios @($script:s205) $ctx $tenant|Where-Object Tag -eq 'EXO_KIOSK')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Text|Should -Match 'held Exchange Plan 1 and the Exchange Kiosk target'
    }
    It '205 missing price retains the unmeasured-client and EXO hold/archive disclosures without a euro claim' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $t=New-EtpTenant; $t.AvailableData=@('ActivityData'); $t.ExoConnected=$false
            $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) $t|Where-Object Tag -eq 'EXO_KIOSK')
            $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
            $r[0].Text|Should -Match 'client usage could not be measured'; $r[0].Text|Should -Match 'hold'
            ([regex]::Matches($r[0].Text,'hold status could not be verified')).Count|Should -Be 1
            $r[0].Text|Should -Not -Match 'would free approximately|Savings:|0[.,]00/mo'
        } finally { Restore-EtpPriceState 'EXCHANGEDESKLESS' $state }
    }
    It '205 known-price EXO-unverified hedge books zero and stamps no Plan 1 claim' {
        $t=New-EtpTenant; $t.ExoConnected=$false
        $r=@(Invoke-Scenarios @($script:s205) (New-EtpCtx 205) $t|Where-Object Tag -eq 'EXO_KIOSK')
        $r.Count|Should -Be 1; $r[0].Savings|Should -Be 0; $r[0].Confidence|Should -Be Review
        $r[0].Metadata.ContainsKey('FlaggedSkus')|Should -BeFalse
    }
    It 'real 205 to 278 chain releases consolidation only for the missing-target zero review' {
        $p=$script:sku.MonthlyPrices; $state=Save-EtpPriceState 'EXCHANGEDESKLESS'; $ctx=New-EtpCtx 205 -WithApps
        $t=New-EtpTenant; $t.TenantFamily='SMB'; $t.BusinessFamilyConsumed=0
        try { [void]$p.Remove('EXCHANGEDESKLESS'); $x=@(Invoke-Scenarios @($script:s205,$script:s278) $ctx $t)
            $a=@($x|Where-Object Tag -eq 'EXO_KIOSK'); $b=@($x|Where-Object Tag -eq 'BUNDLE_OPPORTUNITY')
            $a.Count|Should -Be 1; $a[0].Savings|Should -Be 0; $b.Count|Should -Be 1; $b[0].Savings|Should -Be 83.16d
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 83.16d
        } finally { Restore-EtpPriceState 'EXCHANGEDESKLESS' $state }
        $x=@(Invoke-Scenarios @($script:s205,$script:s278) $ctx $t)
        $a=@($x|Where-Object Tag -eq 'EXO_KIOSK'); $a.Count|Should -Be 1; $a[0].Savings|Should -Be 21.24d
        @($x|Where-Object Tag -eq 'BUNDLE_OPPORTUNITY').Count|Should -Be 0
        (ConvertTo-StableDecimal (Get-EtpRow $ctx $x).'Estimated Annual Savings (EUR)')|Should -Be 21.24d
    }
    It 'real legacy chain gives 278 to the surviving positive owner for <ExchangeSku>, contradicted=<Contradicted>' -ForEach @(
        @{ ExchangeSku='EXCHANGESTANDARD'; Contradicted=$false; Expected130=138.6d; Expected278=27.72d }
        @{ ExchangeSku='EXCHANGESTANDARD'; Contradicted=$true;  Expected130=[decimal]0;      Expected278=27.72d }
        @{ ExchangeSku='EXCHANGEDESKLESS'; Contradicted=$false; Expected130=117.36d; Expected278=6.48d }
        @{ ExchangeSku='EXCHANGEDESKLESS'; Contradicted=$true;  Expected130=[decimal]0;      Expected278=6.48d }
    ) {
        $ctx=New-EtpLegacyBundleCtx $ExchangeSku -Contradicted:$Contradicted
        $tenant=New-EtpTenant; $tenant.TenantFamily='SMB'; $tenant.BusinessFamilyConsumed=0
        $scenarios=if($ExchangeSku -eq 'EXCHANGESTANDARD'){@($script:s130,$script:s205,$script:s278)}else{@($script:s130,$script:s278)}
        $kioskState=Save-EtpPriceState 'EXCHANGEDESKLESS'
        try {
            if($ExchangeSku -eq 'EXCHANGESTANDARD'){[void]$script:sku.MonthlyPrices.Remove('EXCHANGEDESKLESS')}
            $recs=@(Invoke-Scenarios $scenarios $ctx $tenant)
        } finally { Restore-EtpPriceState 'EXCHANGEDESKLESS' $kioskState }
        $legacy=@($recs|Where-Object Tag -eq 'LEGACY_SERVICE')
        $bundle=@($recs|Where-Object Tag -eq 'BUNDLE_OPPORTUNITY')
        $legacy.Count|Should -Be 1; $legacy[0].Savings|Should -Be $Expected130
        if($Contradicted) {
            $bundle.Count|Should -Be 1; $bundle[0].Savings|Should -Be $Expected278
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)')|Should -Be $Expected278
        } else {
            $bundle.Count|Should -Be 0
            (ConvertTo-StableDecimal (Get-EtpRow $ctx $recs).'Estimated Annual Savings (EUR)')|Should -Be $Expected130
        }
    }
}
