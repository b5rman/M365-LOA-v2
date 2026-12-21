using module ../modules/Classes.psm1

# Audit finding 07, card by card: what each assessment does on an account whose admin status, or role-based Conditional Access scope, this
# run could not confirm (owner rulings of 2026-12-18). tests/AdminRoleEvidence.Tests.ps1 proves how the collector and the context produce the
# four stamps; this file proves what every card that reads them does, through the real Evaluate of the whole scenario set in order.
#
# HOW. The seat sweep builds a seat from the grid's traits, so a copy of the real grid gets five twins of each base shape, one per evidence state:
#   All       the account may hold a high-privilege role, and a policy names that role  (the real trait roleAllOpen)
#   Low       the open role is a low-privilege one, and a policy names it               (the real trait roleLowOpen)
#   AdminOnly the account may hold a high-privilege role; no policy names it
#   LowOnly   the open role is a low-privilege one; no policy names it
#   CaOnly    only the policy scope is open (a confirmed holder of the open role, or the mechanism seen alone)
# The base shape is the control of every row: the card is there, with its money, when nothing is open.

BeforeDiscovery {
    $donation = 'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)+ATP_ENTERPRISE'
    # Card: the scenario file. Gone: the states in which the card is not written. Every other state keeps it with the base figure.
    $script:arcStandDowns = @(
        @{ Card = '130'; Tag = 'LEGACY_SERVICE'; Shape = 'exMeasuredLegacy'; Stack = 'SPB'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'Low', 'AdminOnly', 'LowOnly') }
        @{ Card = '142'; Tag = 'COMPLIANCE_COVERAGE'; Shape = 'nonGuestMac'; Stack = $donation; Family = 'Enterprise'; Money = $false; Gone = @('All', 'Low', 'AdminOnly', 'LowOnly') }
        @{ Card = '205'; Tag = 'EXO_KIOSK'; Shape = 'nonGuestMac'; Stack = 'EXCHANGESTANDARD'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'Low', 'AdminOnly', 'LowOnly') }
        @{ Card = '280'; Tag = 'LOW_TEAMS'; Shape = 'nonGuestLowTeams'; Stack = 'LITEPACK'; Family = 'Enterprise'; Money = $false; Gone = @('All', 'Low', 'AdminOnly', 'LowOnly') }
        @{ Card = '200'; Tag = 'ENTRA_P2_DOWNGRADE'; Shape = 'nonGuestMac'; Stack = 'SPE_E3+AAD_PREMIUM_P2'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'Low', 'AdminOnly', 'LowOnly', 'CaOnly') }
        @{ Card = '080'; Tag = 'FRONTLINE'; Shape = 'nonGuestF1Fit'; Stack = 'SPB'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '081'; Tag = 'FRONTLINE_DOWNGRADE'; Shape = 'nonGuestF1Fit'; Stack = 'STANDARDPACK'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '145'; Tag = 'BIZ_DOWNGRADE'; Shape = 'nonGuestLowTeams'; Stack = 'O365_BUSINESS_PREMIUM'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '190'; Tag = 'E3_TO_BP'; Shape = 'nonGuestActive'; Stack = 'SPE_E3'; Family = 'Business'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '190'; Tag = 'E1_TO_BASIC'; Shape = 'nonGuestActive'; Stack = 'STANDARDPACK'; Family = 'Business'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '190'; Tag = 'APPS_ARBITRAGE'; Shape = 'nonGuestActive'; Stack = 'OFFICESUBSCRIPTION'; Family = 'Business'; Money = $true; Gone = @('All', 'AdminOnly') }
        # The plan change takes away the suite's Entra ID P1 and nothing else on the account keeps it: an open policy scope withholds the card too.
        @{ Card = '255'; Tag = 'E3_TO_E1'; Shape = 'nonGuestEmailOnly'; Stack = 'SPE_E3'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'Low', 'AdminOnly', 'CaOnly') }
        @{ Card = '256'; Tag = 'EXO_ONLY_DOWNGRADE'; Shape = 'nonGuestEmailOnly'; Stack = 'SPB'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'Low', 'AdminOnly', 'CaOnly') }
        @{ Card = '260'; Tag = 'BIZ_PREMIUM_WASTE'; Shape = 'nonGuestMac'; Stack = 'SPB'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'Low', 'CaOnly') }
        # A standalone license keeps the Entra ID plan, so the open policy scope takes nothing away: only the admin question withholds the card.
        @{ Card = '255'; Tag = 'E3_TO_E1'; Shape = 'nonGuestEmailOnly'; Stack = 'SPE_E3+AAD_PREMIUM_P2'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '256'; Tag = 'EXO_ONLY_DOWNGRADE'; Shape = 'nonGuestEmailOnly'; Stack = 'SPB+EMS'; Family = 'Enterprise'; Money = $true; Gone = @('All', 'AdminOnly') }
        @{ Card = '260'; Tag = 'BIZ_PREMIUM_WASTE'; Shape = 'nonGuestMac'; Stack = 'SPB+EMS'; Family = 'Enterprise'; Money = $true; Gone = @() }
    )
}

BeforeAll {
    $script:arcRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:arcOut = Join-Path $TestDrive 'role-evidence'
    $null = New-Item -ItemType Directory -Path $script:arcOut -Force
    $script:arcStates = [ordered]@{ All = 'roleAllOpen'; Low = 'roleLowOpen'; AdminOnly = 'f07AdminOnly'; LowOnly = 'f07LowOnly'; CaOnly = 'f07CaOnly' }
    $gridPath = Join-Path $script:arcRoot 'tools\SeatSweep.Grid.psd1'
    $grid = Import-PowerShellDataFile -Path $gridPath -SkipLimitCheck
    # The two real traits carry exactly the stamps the context writes: a change to either changes what the twins below prove.
    (@($grid.Traits.roleAllOpen.MissingDataSources) -join ',') | Should -Be 'AdminRoles,AdminRolesHighPriv,EntraCARoles,EntraRiskCARoles'
    (@($grid.Traits.roleLowOpen.MissingDataSources) -join ',') | Should -Be 'AdminRoles,EntraCARoles,EntraRiskCARoles'
    $text = [System.IO.File]::ReadAllText($gridPath)
    $traitLines = "        f07AdminOnly = @{ MissingDataSources = @('AdminRoles', 'AdminRolesHighPriv') }`r`n" +
        "        f07LowOnly = @{ MissingDataSources = @('AdminRoles') }`r`n" +
        "        f07CaOnly = @{ MissingDataSources = @('EntraCARoles', 'EntraRiskCARoles') }`r`n"
    $script:arcBases = @('nonGuestMac', 'nonGuestEmailOnly', 'nonGuestF1Fit', 'nonGuestLowTeams', 'nonGuestNoAct', 'nonGuestDormant', 'exMeasuredLegacy', 'nonGuestSharedMbxBig', 'nonGuestActive')
    $shapeLines = ''
    $script:arcShapes = [System.Collections.Generic.List[string]]::new()
    foreach ($base in $script:arcBases) {
        if (-not $grid.Shapes.ContainsKey($base)) { throw "the grid has no shape '$base'" }
        $script:arcShapes.Add($base)
        foreach ($state in $script:arcStates.Keys) {
            $name = "${base}F07$state"
            $script:arcShapes.Add($name)
            $shapeLines += "        $name = @(" + ((@($grid.Shapes[$base]) + $script:arcStates[$state] | ForEach-Object { "'$_'" }) -join ', ') + ")`r`n"
        }
    }
    $traitAnchor = $text.IndexOf('        roleLowOpen   = @{')
    if ($traitAnchor -lt 0) { throw 'the trait anchor is gone from the grid' }
    $text = $text.Insert($traitAnchor, $traitLines)
    $shapeAnchor = $text.IndexOf('        nonGuestActiveLowRoleOpen        = @(')
    if ($shapeAnchor -lt 0) { throw 'the shape anchor is gone from the grid' }
    $text = $text.Insert($shapeAnchor, $shapeLines)
    $script:arcGrid = Join-Path $script:arcOut 'grid.psd1'
    [System.IO.File]::WriteAllText($script:arcGrid, $text)

    $sweep = Join-Path $script:arcRoot 'tools\Invoke-SeatSweep.ps1'
    $entShapes = @($script:arcShapes | Where-Object { $_ -notlike 'nonGuestActive*' })
    $entStacks = @('SPB', 'SPB+EMS', 'SPE_E3', 'SPE_E3+AAD_PREMIUM_P2', 'SPE_E5', 'EXCHANGESTANDARD', 'STANDARDPACK', 'O365_BUSINESS_PREMIUM', 'LITEPACK', 'ENTERPRISEPACK',
        'Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)+ATP_ENTERPRISE')
    $script:arcEntDiff = & $sweep -BaselinePath $script:arcRoot -CandidatePath $script:arcRoot -GridPath $script:arcGrid -Families 'Enterprise' -PstnData $true `
        -Shapes $entShapes -Stacks $entStacks -OutputDirectory (Join-Path $script:arcOut 'ent') -PassThru
    $bizShapes = @($script:arcShapes | Where-Object { $_ -like 'nonGuestActive*' })
    $script:arcBizDiff = & $sweep -BaselinePath $script:arcRoot -CandidatePath $script:arcRoot -GridPath $script:arcGrid -Families 'Business' -PstnData $true `
        -Shapes $bizShapes -Stacks @('SPE_E3', 'STANDARDPACK', 'OFFICESUBSCRIPTION') -OutputDirectory (Join-Path $script:arcOut 'biz') -PassThru
    $script:arcEntRun = Get-Content (Join-Path $script:arcOut 'ent\run-candidate.json') -Raw | ConvertFrom-Json
    $script:arcBizRun = Get-Content (Join-Path $script:arcOut 'biz\run-candidate.json') -Raw | ConvertFrom-Json
    $script:arcSeats = @{}
    foreach ($seat in @($script:arcEntRun.seats) + @($script:arcBizRun.seats)) { $script:arcSeats["$($seat.family)|$($seat.shape)|$($seat.stack)"] = $seat }

    function script:Get-ArcSeat {
        param([string]$Family, [string]$Shape, [string]$Stack, [string]$State = '')
        $name = if ($State) { "${Shape}F07$State" } else { $Shape }
        $seat = $script:arcSeats["$Family|$name|$Stack"]
        if ($null -eq $seat) { throw "no swept seat $Family | $name | $Stack" }
        return $seat
    }
    function script:Get-ArcRec { param($Seat, [string]$Tag) return @($Seat.recs | Where-Object { $_.tag -eq $Tag }) }
    function script:Get-ArcMoney { param($Value) return [decimal]::Parse(([string]$Value), [System.Globalization.CultureInfo]::InvariantCulture) }
}

Describe 'Finding 07 cards: the sweep behind this file' {
    It 'sweeps every twin without a scenario error' {
        $script:arcEntDiff.invariants.verdict | Should -Be 'PASS'
        $script:arcBizDiff.invariants.verdict | Should -Be 'PASS'
        $script:arcEntRun.scenarioErrors | Should -Be 0
        $script:arcBizRun.scenarioErrors | Should -Be 0
        @($script:arcEntRun.seats).Count | Should -Be (8 * 6 * 11)
        @($script:arcBizRun.seats).Count | Should -Be (1 * 6 * 3)
    }
    It 'calls no account of unknown status an admin: no twin gains an admin review card' {
        $checked = 0
        foreach ($seat in $script:arcSeats.Values) {
            if ($seat.shape -notlike '*F07*') { continue }
            (Get-ArcRec $seat 'ADMIN_REVIEW').Count | Should -Be 0 -Because "$($seat.shape) on $($seat.stack)"
            $checked++
        }
        $checked | Should -Be ((8 * 5 * 11) + (1 * 5 * 3))
    }
}

Describe 'Finding 07 cards: a card that needs a confirmed non-admin account or a definite policy scope stands down' {
    It 'card <Card> writes <Tag> on <Shape> with <Stack> when nothing is open (control)' -ForEach $script:arcStandDowns {
        $rec = Get-ArcRec (Get-ArcSeat $Family $Shape $Stack) $Tag
        $rec.Count | Should -Be 1
        if ($Money) { (Get-ArcMoney $rec[0].savings) | Should -BeGreaterThan 0 }
    }
    It 'card <Card> writes no <Tag> on <Shape> with <Stack> in the states that leave its question open, and the same card in the others' -ForEach $script:arcStandDowns {
        $base = (Get-ArcRec (Get-ArcSeat $Family $Shape $Stack) $Tag)[0]
        foreach ($state in $script:arcStates.Keys) {
            $rec = Get-ArcRec (Get-ArcSeat $Family $Shape $Stack $state) $Tag
            if ($state -in $Gone) {
                $rec.Count | Should -Be 0 -Because "state $state leaves the question of card $Card open"
            } else {
                $rec.Count | Should -Be 1 -Because "state $state does not touch what card $Card asks"
                (Get-ArcMoney $rec[0].savings) | Should -Be (Get-ArcMoney $base.savings) -Because "state $state"
                $rec[0].tier | Should -Be $base.tier -Because "state $state"
            }
        }
    }
}

Describe 'Finding 07 cards: 040 holds the dormant-account removal at EUR 0 while the admin status is open' {
    It 'books the whole seat when nothing is open, and with only the policy scope open (control)' {
        foreach ($state in '', 'CaOnly') {
            $seat = Get-ArcSeat 'Enterprise' 'nonGuestDormant' 'ENTERPRISEPACK' $state
            $rec = Get-ArcRec $seat 'DORMANT'
            $rec.Count | Should -Be 1
            $rec[0].tier | Should -Be 1 -Because "state '$state'"
            (Get-ArcMoney $rec[0].savings) | Should -Be (Get-ArcMoney $seat.annual) -Because "state '$state'"
            (Get-ArcMoney $seat.rowSav) | Should -Be (Get-ArcMoney $seat.annual) -Because "state '$state'"
        }
    }
    It 'keeps the card as a Tier 2 review at EUR 0 with no license claim in state <_>' -ForEach @('All', 'Low', 'AdminOnly', 'LowOnly') {
        $seat = Get-ArcSeat 'Enterprise' 'nonGuestDormant' 'ENTERPRISEPACK' $_
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestDormant' 'ENTERPRISEPACK') 'DORMANT')[0]
        $rec = Get-ArcRec $seat 'DORMANT'
        $rec.Count | Should -Be 1
        $rec[0].tier | Should -Be 2
        $rec[0].confidence | Should -Be 'Review'
        (Get-ArcMoney $rec[0].savings) | Should -Be 0
        ([string]$rec[0].flaggedSkus) | Should -BeExactly ''
        ([string]$rec[0].claimsUnassessed) | Should -BeExactly ''
        $rec[0].textHash | Should -Not -Be $base.textHash
        (Get-ArcMoney $seat.rowSav) | Should -Be 0 -Because 'a Tier 1 card at zero would book the whole seat'
    }
}

Describe 'Finding 07 cards: an open policy scope never raises a figure by dropping the Entra ID P1 question' {
    It '050 blocks the move to a suite without Entra ID P1 in state <_>: the card stays at EUR 0' -ForEach @('All', 'Low', 'CaOnly') {
        $base = Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPB'
        (Get-ArcMoney (Get-ArcRec $base 'NO_ACTIVITY')[0].savings) | Should -BeGreaterThan 0
        $seat = Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPB' $_
        $rec = Get-ArcRec $seat 'NO_ACTIVITY'
        $rec.Count | Should -Be 1
        (Get-ArcMoney $rec[0].savings) | Should -Be 0
        $rec[0].confidence | Should -Be 'Review'
        (Get-ArcMoney $seat.rowSav) | Should -Be 0
    }
    It '050 keeps its figure in state <_>, where no policy scope is open (control)' -ForEach @('AdminOnly', 'LowOnly') {
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPB') 'NO_ACTIVITY')[0]
        $rec = Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPB' $_) 'NO_ACTIVITY'
        (Get-ArcMoney $rec[0].savings) | Should -Be (Get-ArcMoney $base.savings)
        $rec[0].textHash | Should -Be $base.textHash
    }
    It '050 keeps its figure on a suite without Entra ID P1 in every state, and says the scope is unknown where it is' {
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'ENTERPRISEPACK') 'NO_ACTIVITY')[0]
        (Get-ArcMoney $base.savings) | Should -BeGreaterThan 0
        foreach ($state in $script:arcStates.Keys) {
            $rec = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'ENTERPRISEPACK' $state) 'NO_ACTIVITY')[0]
            (Get-ArcMoney $rec.savings) | Should -Be (Get-ArcMoney $base.savings) -Because "state $state"
            if ($state -in 'All', 'Low', 'CaOnly') { $rec.textHash | Should -Not -Be $base.textHash -Because "state $state" } else { $rec.textHash | Should -Be $base.textHash -Because "state $state" }
        }
    }
    It '025 nets the Entra ID P1 as a precaution in state <_>: the figure goes down, never up' -ForEach @('All', 'Low', 'CaOnly') {
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestSharedMbxBig' 'SPB') 'NON_HUMAN_PREMIUM')[0]
        $rec = Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestSharedMbxBig' 'SPB' $_) 'NON_HUMAN_PREMIUM'
        $rec.Count | Should -Be 1
        (Get-ArcMoney $rec[0].savings) | Should -BeGreaterThan 0
        (Get-ArcMoney $rec[0].savings) | Should -BeLessThan (Get-ArcMoney $base.savings)
        $rec[0].confidence | Should -Be 'Review'
    }
    It '025 keeps its figure in state <_> (control)' -ForEach @('AdminOnly', 'LowOnly') {
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestSharedMbxBig' 'SPB') 'NON_HUMAN_PREMIUM')[0]
        $rec = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestSharedMbxBig' 'SPB' $_) 'NON_HUMAN_PREMIUM')[0]
        (Get-ArcMoney $rec.savings) | Should -Be (Get-ArcMoney $base.savings)
        $rec.textHash | Should -Be $base.textHash
    }
    It '255, 256 and 260 keep the figure and change the wording beside a license that keeps the Entra ID plan' -ForEach @(
        @{ Tag = 'E3_TO_E1'; Shape = 'nonGuestEmailOnly'; Stack = 'SPE_E3+AAD_PREMIUM_P2' }
        @{ Tag = 'EXO_ONLY_DOWNGRADE'; Shape = 'nonGuestEmailOnly'; Stack = 'SPB+EMS' }
        @{ Tag = 'BIZ_PREMIUM_WASTE'; Shape = 'nonGuestMac'; Stack = 'SPB+EMS' }
    ) {
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' $Shape $Stack) $Tag)[0]
        foreach ($state in 'Low', 'CaOnly') {
            $rec = (Get-ArcRec (Get-ArcSeat 'Enterprise' $Shape $Stack $state) $Tag)[0]
            (Get-ArcMoney $rec.savings) | Should -Be (Get-ArcMoney $base.savings) -Because "state $state"
            $rec.textHash | Should -Not -Be $base.textHash -Because "state ${state}: an unknown scope is not written as no policy scope"
        }
        $rec = (Get-ArcRec (Get-ArcSeat 'Enterprise' $Shape $Stack 'LowOnly') $Tag)[0]
        $rec.textHash | Should -Be $base.textHash
    }
}

Describe 'Finding 07 cards: 285 does not call an account of unknown admin status a low-activity user' {
    It 'changes the wording in the states with an open admin question and in no other' {
        $base = (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPE_E5') 'PURVIEW_UNDERUTILIZED')[0]
        $base | Should -Not -BeNullOrEmpty
        foreach ($state in 'All', 'Low', 'AdminOnly', 'LowOnly') {
            (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPE_E5' $state) 'PURVIEW_UNDERUTILIZED')[0].textHash | Should -Not -Be $base.textHash -Because "state $state"
        }
        (Get-ArcRec (Get-ArcSeat 'Enterprise' 'nonGuestNoAct' 'SPE_E5' 'CaOnly') 'PURVIEW_UNDERUTILIZED')[0].textHash | Should -Be $base.textHash
    }
}

Describe 'Finding 07 cards: no state books more on a seat than either answer to the open question would' {
    # An account of unknown status is a non-admin or an admin. The grid has a confirmed-admin twin of the active seat (the trait admin), so the row of
    # every open state is compared with both answers on the same licenses.
    It 'stays at or below the larger of the non-admin row and the admin row on <_>' -ForEach @('SPE_E3', 'STANDARDPACK', 'OFFICESUBSCRIPTION') {
        $plain = Get-ArcMoney (Get-ArcSeat 'Business' 'nonGuestActive' $_).rowSav
        foreach ($state in $script:arcStates.Keys) {
            (Get-ArcMoney (Get-ArcSeat 'Business' 'nonGuestActive' $_ $state).rowSav) | Should -BeLessOrEqual $plain -Because "state $state"
        }
    }
}

Describe '278 privilege guard after the Apps and Exchange decisions' {
    BeforeAll {
        Import-Module "$script:arcRoot/modules/Helpers.psm1" -DisableNameChecking -Force
        Import-Module "$script:arcRoot/modules/ScenarioEngine.psm1" -DisableNameChecking -Force
        $script:bundleData = Initialize-SkuData -ScriptRoot $script:arcRoot
        $script:bundleCards = @(Import-Scenarios -Path "$script:arcRoot/scenarios" |
            Where-Object { $_.Priority -in 190, 205, 278 })
        $script:bundleCards.Count | Should -Be 3
    }

    It 'keeps only <Expected> at EUR <Amount> for <Role> and <Apps>' -ForEach @(
        foreach ($role in 'High', 'OpenHigh', 'Low', 'OpenLow') {
            @{ Role = $role; Apps = 'O365_BUSINESS'; Expected = 'BUNDLE_OPPORTUNITY'; Amount = 27.72d }
            if ($role -in 'Low', 'OpenLow') {
                @{ Role = $role; Apps = 'OFFICESUBSCRIPTION'; Expected = 'APPS_ARBITRAGE'; Amount = 55.44d }
            } else {
                @{ Role = $role; Apps = 'OFFICESUBSCRIPTION'; Expected = 'BUNDLE_OPPORTUNITY'; Amount = 0 }
            }
        }
    ) {
        $ctx = [UserContext]::new()
        $ctx.IsAccountEnabled = $true
        $ctx.IsLicensed = $true
        $ctx.SkuList = @($Apps, 'EXCHANGESTANDARD')
        $ctx.IsAdmin = $Role -in 'High', 'Low'
        $ctx.IsLowPrivAdmin = $Role -eq 'Low'
        $ctx.MissingDataSources = switch ($Role) {
            'OpenHigh' { 'AdminRoles'; 'AdminRolesHighPriv' }
            'OpenLow' { 'AdminRoles' }
        }
        $tenant = @{
            TenantFamily = 'Business'; AppsEntToBizEligible = $true; SkuData = $script:bundleData
            BusinessFamilyConsumed = 10; BusinessFamilyProvisioned = 10
            AvailableData = @('ActivityData', 'SignInData', 'M365AppUsageData')
        }
        Reset-ScenarioErrorTotal
        $cards = @(Invoke-Scenarios -Scenarios $script:bundleCards -Context $ctx -TenantContext $tenant)
        Get-ScenarioErrorTotal | Should -Be 0
        $cards.Count | Should -Be 1
        $cards[0].Savings | Should -Be $Amount
        if ($Amount -eq 0) { $cards[0].Confidence | Should -Be 'Review' }
        ($cards.Tag -join ',') | Should -Be $Expected
    }
}
