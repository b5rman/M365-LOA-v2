# KioskClientWording.Tests.ps1 -- 205-ExchangeKiosk names the mail clients the email app report observed
# (2026-10-05).
#
# 205's gates rule out Outlook desktop, Outlook or other mobile clients and IMAP, but not POP3 or SMTP
# -- Exchange Kiosk supports both -- so its card said "uses OWA only ... web-only access" on a mailbox
# read only through POP3, beside 130's card on the same account saying no OWA was used, and on a mailbox
# the report observed no client for at all. The OWA sentence now renders only where the report saw OWA
# alone; elsewhere the card names what it saw, or that it saw no Outlook desktop client. Text only: no
# figure moves.
#
# Grid seats are built the way tools/SeatSweep.Worker.ps1 builds them, from tools/SeatSweep.Grid.psd1.
# Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:kcSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:kcGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:kcScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:kc205 = @($script:kcScenarios | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0]
    $script:kc130 = @($script:kcScenarios | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' })[0]

    function script:Get-KcEur([decimal]$Value) { return "$([char]0x20AC)$($Value.ToString('N2', [cultureinfo]::InvariantCulture))" }
    $script:kcNoDesktop = '-- no Outlook desktop client observed in the report period.'
    $script:kcPopNote = 'Exchange Kiosk supports POP, though not IMAP.'

    # A seat of the grid (the Base, the shape's traits, the stack, its prices, EffectiveSkuSet and
    # Capabilities as the worker derives them), Enterprise family, no PSTN data. -Override sets
    # [UserContext] properties after the traits; -DropToken removes a data token from the tenant.
    function script:New-KcSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string[]]$DropToken = @())
        if (-not $script:kcGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
        $ctx = [UserContext]::new()
        foreach ($k in $script:kcGrid.Base.Keys) { $ctx.$k = $script:kcGrid.Base[$k] }
        foreach ($tn in @($script:kcGrid.Shapes[$Shape])) {
            $bag = $script:kcGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        foreach ($k in $Override.Keys) { $ctx.$k = $Override[$k] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:kcSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:kcGrid.Tenant.Keys) {
            $v = $script:kcGrid.Tenant[$k]
            if ($v -is [System.Collections.IDictionary]) { $v = $v.Clone() } elseif ($v -is [array]) { $v = @($v) }
            $tenant[$k] = $v
        }
        $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -notin $DropToken })
        $tenant.SkuData = $script:kcSkuData; $tenant.TenantFamily = 'Enterprise'
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    # The scenarios given, in priority order, through the real engine; the Kiosk card returned.
    function script:Invoke-KcKiosk {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string[]]$DropToken = @(), $Scenarios = @($script:kc205))
        $s = New-KcSeat -Shape $Shape -Skus $Skus -Override $Override -DropToken $DropToken
        $recs = @(Invoke-Scenarios -Scenarios $Scenarios -Context $s.Ctx -TenantContext $s.Tenant)
        return @{ Kiosk = @($recs | Where-Object { $_.Tag -eq 'EXO_KIOSK' }); All = $recs }
    }
    # Clients as the email app report gives them: the per-client flags and the joined list UserContext builds.
    function script:Get-KcClients([string[]]$Names) {
        $row = [ordered]@{}
        foreach ($n in $Names) {
            switch ($n) { 'OWA' { $row['Outlook For Web'] = 'True' } 'POP3' { $row['POP3 App'] = 'True' } 'SMTP' { $row['SMTP App'] = 'True' } }
        }
        return @{ EmailApp = [PSCustomObject]$row; EmailClientsStr = (($Names | Sort-Object) -join '; '); UsesOutlookWeb = ($Names -contains 'OWA') }
    }
}

Describe '205 names the mail clients the email app report observed (2026-10-05)' {
    It 'a POP3-only mailbox: the card says POP3, says Kiosk supports POP, and no longer claims OWA or web-only access' {
        $r = Invoke-KcKiosk -Shape 'exMeasuredLegacy' -Skus @('EXCHANGESTANDARD')
        $r.Kiosk.Count | Should -Be 1
        $r.Kiosk[0].Savings | Should -Be ([decimal]21.24) -Because 'text only: the Kiosk step books what it booked before'
        $text = [string]$r.Kiosk[0].Text
        $text | Should -BeLike "Has Exchange Plan 1 ($(Get-KcEur 3.50)/mo) but uses POP3 only, *150 emails (50 sent, 100 received) $($script:kcNoDesktop) $($script:kcPopNote) *"
        $text | Should -Not -BeLike '*uses OWA only*'
        $text | Should -Not -BeLike '*web-only access*'
    }

    It 'beside 130 on the same POP3-only account the two cards agree: neither says OWA was used' {
        # Beside Apps for business: a bare Plan 1 (42.00/yr) is under 130's 50/yr floor, so 130 needs a stack above it.
        $r = Invoke-KcKiosk -Shape 'exMeasuredLegacy' -Skus @('EXCHANGESTANDARD', 'O365_BUSINESS') -Scenarios @($script:kc130, $script:kc205)
        $legacy = @($r.All | Where-Object { $_.Tag -eq 'LEGACY_SERVICE' })
        $legacy.Count | Should -Be 1
        [string]$legacy[0].Text | Should -BeLike '*no Outlook Desktop, OWA, or Mobile used*'
        [string]$r.Kiosk[0].Text | Should -BeLike '*uses POP3 only*'
        [string]$r.Kiosk[0].Text | Should -Not -BeLike '*OWA*'
    }

    It 'OWA alone: the existing sentence, unchanged' {
        $r = Invoke-KcKiosk -Shape 'exMeasuredWeb' -Skus @('EXCHANGESTANDARD') -Override (Get-KcClients @('OWA'))
        $r.Kiosk[0].Savings | Should -Be ([decimal]21.24)
        [string]$r.Kiosk[0].Text | Should -BeLike "Has Exchange Plan 1 ($(Get-KcEur 3.50)/mo) but uses OWA only, *, web-only access $($script:kcNoDesktop) *"
        [string]$r.Kiosk[0].Text | Should -Not -BeLike "*$($script:kcPopNote)*"
    }

    It 'two clients: <Case>' -ForEach @(
        @{ Case = 'POP3 and SMTP'; Names = @('POP3', 'SMTP'); Phrase = 'uses POP3 and SMTP only'; Pop = $true }
        @{ Case = 'OWA and POP3';  Names = @('OWA', 'POP3');  Phrase = 'uses OWA and POP3 only';  Pop = $true }
        @{ Case = 'SMTP alone';    Names = @('SMTP');         Phrase = 'uses SMTP only';          Pop = $false }
    ) {
        $r = Invoke-KcKiosk -Shape 'exMeasuredWeb' -Skus @('EXCHANGESTANDARD') -Override (Get-KcClients $Names)
        $text = [string]$r.Kiosk[0].Text
        $text | Should -BeLike "Has Exchange Plan 1 ($(Get-KcEur 3.50)/mo) but $Phrase, * $($script:kcNoDesktop)*"
        $text | Should -Not -BeLike '*web-only access*' -Because 'POP3 and SMTP are not web access'
        if ($Pop) { $text | Should -BeLike "*$($script:kcPopNote)*" } else { $text | Should -Not -BeLike "*$($script:kcPopNote)*" }
    }

    It 'no client observed: the card lists the mailbox facts and claims no client at all' {
        $r = Invoke-KcKiosk -Shape 'exMeasuredWeb' -Skus @('EXCHANGESTANDARD')
        $r.Kiosk[0].Savings | Should -Be ([decimal]21.24)
        $text = [string]$r.Kiosk[0].Text
        $text | Should -BeLike "Has Exchange Plan 1 ($(Get-KcEur 3.50)/mo), *(< 2 GB), 100 emails (20 sent, 80 received) $($script:kcNoDesktop) *"
        $text | Should -Not -BeLike '*uses OWA only*'
        $text | Should -Not -BeLike '*web-only access*'
        $text | Should -Not -BeLike '* but uses *'
    }

    It 'the arm that books nothing beside an archive names the client the same way (<Case>)' -ForEach @(
        @{ Case = 'POP3'; Shape = 'exMeasuredLegacyArchive'; Override = @{}; Lead = 'and uses POP3 only, ' }
        @{ Case = 'no client'; Shape = 'exMeasuredArchiveWeb'; Override = @{}; Lead = 'and has ' }
    ) {
        $r = Invoke-KcKiosk -Shape $Shape -Skus @('EXCHANGESTANDARD') -Override $Override
        $r.Kiosk.Count | Should -Be 1
        $r.Kiosk[0].Savings | Should -Be ([decimal]0)
        $text = [string]$r.Kiosk[0].Text
        $text | Should -BeLike "Has Exchange Plan 1 ($(Get-KcEur 3.50)/mo) $Lead*$($script:kcNoDesktop)*"
        $text | Should -BeLike '*produces no positive saving at current pricing*'
        $text | Should -Not -BeLike '*uses OWA only*'
    }

    It 'CONTROL (the report not collected): the hedge stays, and no client is named' {
        $r = Invoke-KcKiosk -Shape 'exMeasuredLegacy' -Skus @('EXCHANGESTANDARD') -DropToken @('EmailAppUsageData')
        $text = [string]$r.Kiosk[0].Text
        $text | Should -BeLike '*Desktop/mobile client usage could not be measured this run*'
        $text | Should -Not -BeLike '*uses POP3 only*'
        $text | Should -Not -BeLike '*uses OWA only*'
    }
}
