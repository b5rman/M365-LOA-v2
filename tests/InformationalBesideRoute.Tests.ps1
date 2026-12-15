# InformationalBesideRoute.Tests.ps1 -- ONE rule for a Savings-0 card beside a booked whole-account route (owner ruling
# 2026-10-09: "advice about using or changing a licence the route removes is void and stands down; a caveat that is a
# risk OF the route stays, reworded as a caveat on the route").
#
# A whole-account ROUTE is a card that puts the account's whole licence stack forward for removal or replacement and
# BOOKS it: 125's guest review, 130's legacy-protocol replacement, 135's forward-only conversion, 020's shared-mailbox
# removal, 025's non-human removal, and the dormancy removals (030/040, a booked shared-mailbox conversion, 050's flat
# card). Beside one, the money cards already stood down (PRs #341, #343, #346); the informational cards did not, and
# kept advising on the use or fit of a licence the route removes. Now:
#   - the twelve Savings-0 scenarios after 020 that advise on a licence's use or fit (142, 170, 225, 235, 245, 270, 271,
#     274, 279, 280, 283, 285) read ONE predicate, Helpers' Test-WholeAccountRouteBooked: savings-aware (a route at 0 leaves
#     the card live) and with no hold-safe reading (a removal that waits on a litigation hold is still a route here);
#   - 215-WindowsLicenseWaste keeps ONE card beside a route: a VDA-channel licence or Windows Enterprise E5 with no
#     Windows activation may be serving an on-premises virtual desktop that no report collects, which the route would take
#     away. That is a risk OF the route, so the hedge is reworded as a caveat on it (Savings 0, Review, no figure,
#     claims nothing); its money arms and its Cloud PC hedges stand down exactly as before.
# Nothing here moves a booked figure: every card involved books 0, and the rows are asserted to say so.
#
# Grid seats are built the way tools/SeatSweep.Worker.ps1 builds them, from tools/SeatSweep.Grid.psd1, and run through
# every scenario and Build-UserRow. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeDiscovery {
    # The forward the controls use: an internal one, so 135 books 0 and nothing else on the seat changes.
    $ibInternalFwd = @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' }
    $ibDonation = @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'ATP_ENTERPRISE')

    # One row per (card, route) pair the grid reaches. Card is the REC tag, Def the scenario's own tag (170 emits two
    # storage cards, 274 two unattended cards, 280 several observations), Via the route that has to be booked on the
    # Route seat, Route and Control the New-IbSeat parameters of the seat as the grid ships it and of the same seat with
    # the route switched off: an internal forward, the member twin of a guest, a seat without the legacy protocol. Every
    # row was run on master (342a456) first: the card fires beside the route there (the orchestrator's census over
    # 172,044 seats) and on the Control seat here.
    $script:ibSeatRows = @(
        # --- the forward-only conversion (135) ---
        @{ Card = 'SPO_PLAN_MISMATCH';    Def = 'SPO_PLAN_MISMATCH';    Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3') };                                 Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3'); Override = $ibInternalFwd } }
        @{ Card = 'STALE_ACTIVATION';     Def = 'STALE_ACTIVATION';     Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3') };                                 Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3'); Override = $ibInternalFwd } }
        @{ Card = 'INTUNE_SHELFWARE';     Def = 'INTUNE_SHELFWARE';     Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardEmailOnlyInbound'; Skus = @('EMS') };                             Control = @{ Shape = 'exForwardEmailOnlyInbound'; Skus = @('EMS'); Override = $ibInternalFwd } }
        @{ Card = 'ARCHIVE_STORAGE';      Def = 'STORAGE_WARNING';      Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardArchiveWarningInbound'; Skus = @('STANDARDPACK') };               Control = @{ Shape = 'exForwardArchiveWarningInbound'; Skus = @('STANDARDPACK'); Override = $ibInternalFwd } }
        @{ Card = 'LOW_EXCHANGE';         Def = 'USAGE_OBSERVATION';    Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardMacInbound'; Skus = @('LITEPACK') };                               Control = @{ Shape = 'exForwardMacInbound'; Skus = @('LITEPACK'); Override = $ibInternalFwd } }
        @{ Card = 'NO_APP_CLIENT';        Def = 'USAGE_OBSERVATION';    Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardCpcIdleInbound'; Skus = @('LITEPACK') };                           Control = @{ Shape = 'exForwardCpcIdleInbound'; Skus = @('LITEPACK'); Override = $ibInternalFwd } }
        @{ Card = 'UNATTENDED_COHOLD';    Def = 'UNATTENDED_COHOLD';    Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3_RPA1', 'WIN10_PRO_ENT_SUB') };       Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3_RPA1', 'WIN10_PRO_ENT_SUB'); Override = $ibInternalFwd } }
        @{ Card = 'UNATTENDED_HUMAN_USE'; Def = 'UNATTENDED_COHOLD';    Via = 'FORWARDING_MAILBOX'; Route = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3_RPA1') };                            Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3_RPA1'); Override = $ibInternalFwd } }
        # --- the guest review (125): the control is the member twin ---
        @{ Card = 'COMPLIANCE_COVERAGE';  Def = 'COMPLIANCE_COVERAGE';  Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gNoMbx'; Skus = $ibDonation };                                      Control = @{ Shape = 'nonGuestActive'; Skus = $ibDonation } }
        @{ Card = 'MAILBOX_STORAGE';      Def = 'STORAGE_WARNING';      Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gMbxBig'; Skus = @('SPE_F1') };                                     Control = @{ Traits = @('bigMbx'); Skus = @('SPE_F1') } }
        @{ Card = 'ARCHIVE_STORAGE';      Def = 'STORAGE_WARNING';      Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gMbxArchiveBelow'; Skus = @('STANDARDPACK') };                      Control = @{ Traits = @('archiveMeasuredBelow'); Skus = @('STANDARDPACK') } }
        @{ Card = 'INTUNE_SHELFWARE';     Def = 'INTUNE_SHELFWARE';     Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gActive'; Skus = @('EMS') };                                        Control = @{ Shape = 'nonGuestActive'; Skus = @('EMS') } }
        @{ Card = 'OD_KIOSK_WASTE';       Def = 'OD_KIOSK_WASTE';       Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gBigData'; Skus = @('SPE_F1') };                                    Control = @{ Traits = @('active', 'bigData'); Skus = @('SPE_F1') } }
        @{ Card = 'SPO_PLAN_MISMATCH';    Def = 'SPO_PLAN_MISMATCH';    Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gEmailOnly'; Skus = @('SPE_E3') };                                  Control = @{ Shape = 'nonGuestEmailOnly'; Skus = @('SPE_E3') } }
        @{ Card = 'STANDALONE_APPS';      Def = 'STANDALONE_APPS';      Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gWebOnly'; Skus = @('O365_BUSINESS') };                             Control = @{ Traits = @('webOnly'); Skus = @('O365_BUSINESS') } }
        @{ Card = 'LOW_EXCHANGE';         Def = 'USAGE_OBSERVATION';    Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gLegacy'; Skus = @('LITEPACK') };                                   Control = @{ Traits = @('exchangeRows', 'emailOnly', 'legacyPop'); Skus = @('LITEPACK') } }
        @{ Card = 'NO_APP_CLIENT';        Def = 'USAGE_OBSERVATION';    Via = 'GUEST_REVIEW';       Route = @{ Shape = 'gEmailOnly'; Skus = @('LITEPACK') };                                Control = @{ Shape = 'nonGuestEmailOnly'; Skus = @('LITEPACK') } }
        # --- the legacy-protocol replacement (130): the control is the same seat without the protocol ---
        @{ Card = 'NEVER_ACTIVATED';      Def = 'NEVER_ACTIVATED';      Via = 'LEGACY_SERVICE';     Route = @{ Shape = 'exLegacyHold'; Skus = @('SPE_E3') };                                Control = @{ Traits = @('exchangeRows', 'emailOnly', 'hold'); Skus = @('SPE_E3') } }
        @{ Card = 'UNATTENDED_COHOLD';    Def = 'UNATTENDED_COHOLD';    Via = 'LEGACY_SERVICE';     Route = @{ Shape = 'exLegacyLarge'; Skus = @('SPE_E3_RPA1', 'WIN10_PRO_ENT_SUB') };     Control = @{ Traits = @('exchangeRows', 'emailOnly', 'bigMbx'); Skus = @('SPE_E3_RPA1', 'WIN10_PRO_ENT_SUB') } }
        # --- a dormancy removal (040): 225 is the one card with no dormancy presence term at all ---
        @{ Card = 'INTUNE_SHELFWARE';     Def = 'INTUNE_SHELFWARE';     Via = 'DORMANT';            Route = @{ Shape = 'nonGuestDormant'; Skus = @('EMS') };                                Control = @{ Shape = 'nonGuestActive'; Skus = @('EMS') } }
    )

    foreach ($row in $script:ibSeatRows) {
        $row.Label = "$(if ($row.Route.Shape) { $row.Route.Shape } else { $row.Route.Traits -join '+' }) / $($row.Route.Skus -join '+')"
    }

    # The seats the hand-built-prior Its run on: the Control seat of the row, with the route's card handed in by the
    # test. 285 needs a tenant that holds compliance data, which no grid seat carries (the row says so).
    $ibCards = @(
        @{ Card = 'COMPLIANCE_COVERAGE';  Def = 'COMPLIANCE_COVERAGE';  Control = @{ Shape = 'nonGuestActive'; Skus = $ibDonation } }
        @{ Card = 'MAILBOX_STORAGE';      Def = 'STORAGE_WARNING';      Control = @{ Traits = @('bigMbx'); Skus = @('SPE_F1') } }
        @{ Card = 'ARCHIVE_STORAGE';      Def = 'STORAGE_WARNING';      Control = @{ Shape = 'exForwardArchiveWarningInbound'; Skus = @('STANDARDPACK'); Override = $ibInternalFwd } }
        @{ Card = 'INTUNE_SHELFWARE';     Def = 'INTUNE_SHELFWARE';     Control = @{ Shape = 'nonGuestActive'; Skus = @('EMS') } }
        @{ Card = 'OD_KIOSK_WASTE';       Def = 'OD_KIOSK_WASTE';       Control = @{ Traits = @('active', 'bigData'); Skus = @('SPE_F1') } }
        @{ Card = 'SPO_PLAN_MISMATCH';    Def = 'SPO_PLAN_MISMATCH';    Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3'); Override = $ibInternalFwd } }
        @{ Card = 'STALE_ACTIVATION';     Def = 'STALE_ACTIVATION';     Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3'); Override = $ibInternalFwd } }
        @{ Card = 'NEVER_ACTIVATED';      Def = 'NEVER_ACTIVATED';      Control = @{ Traits = @('exchangeRows', 'emailOnly', 'hold'); Skus = @('SPE_E3') } }
        @{ Card = 'UNATTENDED_COHOLD';    Def = 'UNATTENDED_COHOLD';    Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3_RPA1', 'WIN10_PRO_ENT_SUB'); Override = $ibInternalFwd } }
        @{ Card = 'UNATTENDED_HUMAN_USE'; Def = 'UNATTENDED_COHOLD';    Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3_RPA1'); Override = $ibInternalFwd } }
        @{ Card = 'STANDALONE_APPS';      Def = 'STANDALONE_APPS';      Control = @{ Traits = @('webOnly'); Skus = @('O365_BUSINESS') } }
        @{ Card = 'LOW_EXCHANGE';         Def = 'USAGE_OBSERVATION';    Control = @{ Shape = 'exForwardMacInbound'; Skus = @('LITEPACK'); Override = $ibInternalFwd } }
        @{ Card = 'NO_APP_CLIENT';        Def = 'USAGE_OBSERVATION';    Control = @{ Shape = 'exForwardCpcIdleInbound'; Skus = @('LITEPACK'); Override = $ibInternalFwd } }
        @{ Card = 'PURVIEW_UNDERUTILIZED'; Def = 'PURVIEW_UNDERUTILIZED'; Control = @{ Shape = 'nonGuestActive'; Skus = @('SPE_E5') }; Compliance = $true }
    )
    # The five routes that have no presence tag on the cards' own gates, crossed with every card: the route at 1.00 stands
    # the card down, the same route at 0 does not.
    $script:ibPriorRows = @(foreach ($card in $ibCards) { foreach ($routeTag in 'GUEST_REVIEW', 'LEGACY_SERVICE', 'FORWARDING_MAILBOX', 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM') {
        @{ Card = $card.Card; Def = $card.Def; Control = $card.Control; Compliance = [bool]$card.Compliance; RouteTag = $routeTag } } })
}

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    # The audit (and the seat-sweep worker) imports the Power BI collector before any scenario runs: 176-178 call its
    # helpers, and without it every Power BI verdict past "no events" throws.
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    $script:ibSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:ibGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:ibScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")

    # One grid value as the seat's own copy (the worker's Copy-SweepTenantValue): a map of maps must not be shared
    # between seats.
    function script:Copy-IbValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-IbValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-IbValue -Value $_ }) }
        return $Value
    }
    # A seat of the grid: the Base, the shape's (or the given) traits, the stack, its prices, EffectiveSkuSet and
    # Capabilities as the worker derives them. None of the seats used here switches a plan off, so no per-licence map
    # entry is needed. -Override sets [UserContext] properties after the traits and before the pricing (an internal
    # forward, for the controls); -Traits builds a seat from grid TRAITS in place of -Shape; -WindowsActivation adds a
    # Windows count to the Mac activation row, for 215's activation control.
    function script:New-IbSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string[]]$Traits, [string]$Family = 'Enterprise',
              [switch]$Pstn, [switch]$WindowsActivation)
        $traitList = if ($Traits) { $Traits } else {
            if (-not $script:ibGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
            @($script:ibGrid.Shapes[$Shape])
        }
        foreach ($tn in $traitList) { if (-not $script:ibGrid.Traits.ContainsKey($tn)) { throw "no grid trait '$tn'" } }
        $ctx = [UserContext]::new()
        $mac = $false
        $tenantData = @{}
        $tenantTokens = [System.Collections.Generic.List[string]]::new()
        foreach ($k in $script:ibGrid.Base.Keys) { $ctx.$k = $script:ibGrid.Base[$k] }
        foreach ($tn in $traitList) {
            $bag = $script:ibGrid.Traits[$tn]
            foreach ($k in $bag.Keys) {
                if ($k -eq '_MacActivation') { $mac = [bool]$bag[$k]; continue }
                if ($k -eq '_Tenant') { foreach ($tk in $bag[$k].Keys) { $tenantData[$tk] = $bag[$k][$tk] }; continue }
                if ($k -eq '_TenantData') { foreach ($tok in @($bag[$k])) { $tenantTokens.Add([string]$tok) }; continue }
                if ($k.StartsWith('_')) { throw "the harness does not model $k ($tn)" }
                $ctx.$k = $bag[$k]
            }
        }
        foreach ($k in $Override.Keys) { $ctx.$k = $Override[$k] }
        $ctx.SkuList = [string[]]$Skus
        $ctx.HasCpcEnterprise = @($Skus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0
        $monthly = [decimal]0
        foreach ($s in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $s) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:ibSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{}
        foreach ($k in $script:ibGrid.Tenant.Keys) { $tenant[$k] = Copy-IbValue -Value $script:ibGrid.Tenant[$k] }
        $tenant.SkuData = $script:ibSkuData; $tenant.TenantFamily = $Family
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        if ($mac) {
            $winCount = if ($WindowsActivation) { 1 } else { 0 }
            $tenant.Lookups = @{ Activations = @{ ($ctx.UPN) = @([PSCustomObject]@{
                'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = $winCount; Mac = 1; iOS = 1; Android = 0 }) } }
        }
        if ($Pstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            foreach ($k in $script:ibGrid.TenantWithPstn.Keys) { $tenant[$k] = Copy-IbValue -Value $script:ibGrid.TenantWithPstn[$k] }
        }
        # The shape's own tenant data (the worker's _Tenant / _TenantData ops), deep-copied for this seat.
        foreach ($tk in $tenantData.Keys) { $tenant[$tk] = Copy-IbValue -Value $tenantData[$tk] }
        foreach ($tok in $tenantTokens) { if (@($tenant.AvailableData) -notcontains $tok) { $tenant.AvailableData = @($tenant.AvailableData) + $tok } }
        # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    # Every scenario on the seat, and the row Build-UserRow books from what they return. Invoke-Scenarios swallows an
    # Evaluate that throws, which reads as "the card did not fire": count the errors and fail loudly instead, so no
    # absence assertion here can pass that way.
    function script:Invoke-IbSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [string[]]$Traits, [string]$Family = 'Enterprise',
              [switch]$Pstn, [switch]$WindowsActivation)
        $s = New-IbSeat -Shape $Shape -Skus $Skus -Override $Override -Traits $Traits -Family $Family -Pstn:$Pstn -WindowsActivation:$WindowsActivation
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $script:ibScenarios -Context $s.Ctx -TenantContext $s.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape$($Traits -join '+') / $($Skus -join '+')" }
        $row = Build-UserRow -Context $s.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        return @{ Recs = $recs; Row = $row; Annual = [decimal]$s.Ctx.AnnualCost; Seat = $s }
    }
    function script:Get-IbRecs { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-IbBooked { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }) }
    function script:Get-IbRowSavings { param($Row) return [decimal]$Row.'Estimated Annual Savings (EUR)' }
    # The row Build-UserRow writes for the same seat with every card of one tag taken off the list.
    function script:Get-IbRowWithout {
        param($Seat, $Recs, [string]$Tag)
        $kept = @($Recs | Where-Object { $_.Tag -ne $Tag })
        return Build-UserRow -Context $Seat.Ctx -Recommendations $kept -PrimaryCategory (Get-PrimaryCategory -Results $kept)
    }
    # One scenario's Evaluate alone on a seat, with the earlier cards the caller hands it; a card that leaves its Tag
    # empty takes the definition's, the way Invoke-Scenarios tags it.
    function script:Invoke-IbDef {
        param([string]$DefTag, $Seat, [hashtable]$Prior = @{})
        $def = @($script:ibScenarios | Where-Object { $_.Tag -eq $DefTag })[0]
        if (-not $def) { throw "no scenario with tag $DefTag" }
        $out = @(& $def.Evaluate $Seat.Ctx $Prior $Seat.Tenant | Where-Object { $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $def.Tag } }
        return $out
    }
    function script:New-IbPrior {
        param([string]$Tag, [decimal]$Savings, [int]$Tier = 2, [string[]]$Flagged)
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Medium'; $r.Priority = 80
        $r.Text = 'Synthetic earlier card.'
        if ($Flagged) { $r.Metadata['FlaggedSkus'] = [string[]]$Flagged }
        return $r
    }
    $script:ibScenarioDir = "$PSScriptRoot\..\scenarios"
    # Compliance data for 285, fully measured, with no Purview configuration at all (the shape its own tests use).
    $script:ibComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $false; DlpPolicyCount = 0; DlpHasE5Coverage = $false; DlpHasE3Coverage = $false
                                  DlpHasE5Any = $false; DlpHasE3Any = $false; DlpE3Workloads = ''; DlpE5ScopedWorkloads = ''; DlpE3ScopedWorkloads = ''
                                  DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
    # The seat of a Control spec, with 285's compliance data on its tenant when the row asks for it.
    function script:New-IbControlSeat {
        param([hashtable]$Control, [bool]$Compliance = $false)
        $seat = New-IbSeat @Control
        if ($Compliance) { $seat.Tenant.ComplianceData = $script:ibComplianceData }
        return $seat
    }
    # The routes and dormancy tags a Control seat must NOT carry as a booked card, or it would prove nothing about the
    # route being off.
    $script:ibRouteTags = @('GUEST_REVIEW', 'LEGACY_SERVICE', 'FORWARDING_MAILBOX', 'SHARED_MAILBOX', 'NON_HUMAN_PREMIUM', 'DORMANT', 'DORMANT_ADMIN',
                            'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN', 'NO_ACTIVITY', 'BACKGROUND_SYNC', 'SHARED_MBX_CANDIDATE')
    # The rendered card text's bullets, by the dashboards' sentence boundary.
    function script:Get-IbBullets { param([string]$Text) return @($Text -csplit '(?<=[.!?])\s+(?=[A-Z0-9])') }
    # 215's caveat as it must read, built from the friendly name the seat's licence resolves to.
    function script:Get-IbCaveat {
        param([string]$Name, [string]$Rights, [string]$Platforms = 'Mac, iOS')
        return "A separate assessment puts this account's licenses forward for removal or replacement, which would also remove $Name. The license $Rights, and this account shows no Windows activation (user only active on: $Platforms). No report this assessment collects can see an on-premises virtual desktop (RDS, Citrix or VMware), so the license may be serving one. Verify that no virtual desktop depends on it before acting on that route."
    }
}

Describe 'Test-WholeAccountRouteBooked is the one predicate the twelve informational cards read -- the closed class, read from the sources' {
    BeforeAll {
        # The scenarios that call the predicate, found with the PowerShell parser (a comment or a string never counts).
        $script:ibCallers = @(Get-ChildItem -LiteralPath $script:ibScenarioDir -Filter '*.ps1' | ForEach-Object {
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($_.FullName, [ref]$tokens, [ref]$errors)
            if (@($errors).Count -gt 0) { throw "$($_.Name) does not parse" }
            $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Test-WholeAccountRouteBooked' }, $true))
            if ($calls.Count -gt 0) { [PSCustomObject]@{ Name = $_.Name; Calls = $calls } }
        })
    }

    It 'is read by exactly the thirteen scenarios of the closed class (the ruling''s twelve and 283, the Power Apps review card) and by 200''s governance caveat (Lane C), and by no other' {
        $expected = @('142-ComplianceCoverageReview.ps1', '200-EntraP2Downgrade.ps1', '170-StorageWarnings.ps1', '215-WindowsLicenseWaste.ps1', '225-IntuneShelfware.ps1',
                      '235-OneDriveKioskWaste.ps1', '245-SharePointMismatch.ps1', '270-StaleActivation.ps1', '271-NeverActivated.ps1',
                      '274-UnattendedRpaReview.ps1', '279-StandaloneAppsReview.ps1', '280-UsageObservations.ps1', '283-PowerAppsActivityReview.ps1', '285-PurviewUnderutilized.ps1')
        @($script:ibCallers.Name | Sort-Object) | Should -Be @($expected | Sort-Object) -Because 'a new Savings-0 card that advises on a licence the route removes has to join the class on purpose, and a scenario outside it has to stay outside on purpose'
    }

    It 'each of the twelve informational scenarios makes the call exactly once, as a stand-down that returns nothing' {
        foreach ($caller in @($script:ibCallers | Where-Object { $_.Name -notlike '215-*' -and $_.Name -notlike '200-*' })) {
            $caller.Calls.Count | Should -Be 1 -Because "$($caller.Name) reads the predicate once"
            $stmt = $caller.Calls[0].Parent
            while ($stmt -and $stmt -isnot [System.Management.Automation.Language.IfStatementAst]) { $stmt = $stmt.Parent }
            $stmt | Should -Not -BeNullOrEmpty -Because "$($caller.Name) puts the call in an if"
            $stmt.Clauses[0].Item2.Extent.Text | Should -Match 'return \$null' -Because "$($caller.Name) stands down"
        }
    }

    It '200 (Lane C) reads it once, as the gate of the governance RISK caveat beside a booked route, never as a silent stand-down' {
        $caller = @($script:ibCallers | Where-Object { $_.Name -eq '200-EntraP2Downgrade.ps1' })
        $caller.Count | Should -Be 1
        $caller[0].Calls.Count | Should -Be 1
        $stmt = $caller[0].Calls[0].Parent
        while ($stmt -and $stmt -isnot [System.Management.Automation.Language.IfStatementAst]) { $stmt = $stmt.Parent }
        $stmt.Clauses[0].Item1.Extent.Text | Should -Match '^\$govOpen200 -and ' -Because 'only an established or unresolved governance dependency keeps a card beside the route'
        $stmt.Clauses[0].Item2.Extent.Text | Should -Match 'return \$caveat200'
    }

    It 'no caller passes a switch to it: the predicate has no hold-safe reading' {
        foreach ($caller in $script:ibCallers) {
            foreach ($call in $caller.Calls) {
                @($call.CommandElements | Where-Object { $_ -is [System.Management.Automation.Language.CommandParameterAst] }).Count | Should -Be 0 -Because "$($caller.Name): $($call.Extent.Text)"
            }
        }
        (Get-Command Test-WholeAccountRouteBooked).Parameters.Keys | Should -Not -Contain 'HoldSafe'
    }
}

Describe 'The informational cards stand down beside a booked whole-account route -- grid seats through every scenario' {
    It '<Card> is absent beside a booked <Via> (<Label>) and the row is the route alone' -ForEach $script:ibSeatRows {
        $r = Invoke-IbSeat @Route
        @(Get-IbBooked $r.Recs $Via).Count | Should -BeGreaterThan 0 -Because 'the seat has to put the route forward for this to prove anything'
        @(Get-IbRecs $r.Recs $Card).Count | Should -Be 0
        (Get-IbRowSavings $r.Row) | Should -BeLessOrEqual $r.Annual
    }

    It 'CONTROL (the route is off): <Card> fires on the same seat, books nothing, and leaves the row where it was (<Label>)' -ForEach $script:ibSeatRows {
        $c = Invoke-IbSeat @Control
        $cards = @(Get-IbRecs $c.Recs $Card)
        $cards.Count | Should -BeGreaterThan 0 -Because 'a seat shaped like this fires the card when no route is booked'
        @($cards | Where-Object { $_.Savings -gt 0 }).Count | Should -Be 0
        foreach ($routeTag in $script:ibRouteTags) {
            @(Get-IbBooked $c.Recs $routeTag).Count | Should -Be 0 -Because "the control seat must not carry a booked $routeTag"
        }
        (Get-IbRowSavings $c.Row) | Should -Be (Get-IbRowSavings (Get-IbRowWithout $c.Seat $c.Recs $Card))
    }
}

Describe 'The stand-down is savings-aware -- the real Evaluate with hand-built earlier cards' {
    It '<Card> beside a <RouteTag> at 0.00 stays, beside one at 1.00 it goes, and with no route at all it fires' -ForEach $script:ibPriorRows {
        $seat = New-IbControlSeat -Control $Control -Compliance $Compliance
        @(Invoke-IbDef -DefTag $Def -Seat $seat -Prior @{} | Where-Object { $_.Tag -eq $Card }).Count | Should -BeGreaterThan 0 -Because 'the premise: the card fires with nothing booked before it'
        $atZero = @{ $RouteTag = @(New-IbPrior -Tag $RouteTag -Savings 0) }
        @(Invoke-IbDef -DefTag $Def -Seat $seat -Prior $atZero | Where-Object { $_.Tag -eq $Card }).Count | Should -BeGreaterThan 0 -Because "a $RouteTag that books nothing leaves the licence on the account, so the card is a live alternative there"
        $booked = @{ $RouteTag = @(New-IbPrior -Tag $RouteTag -Savings 1.00) }
        @(Invoke-IbDef -DefTag $Def -Seat $seat -Prior $booked | Where-Object { $_.Tag -eq $Card }).Count | Should -Be 0 -Because "a booked $RouteTag removes the licence this card advises on"
    }

    It 'a route stamped as waiting on a litigation hold is still a route here: <Card> stands down beside a hold-blocked forward-only conversion' -ForEach @(
        @{ Card = 'SPO_PLAN_MISMATCH'; Def = 'SPO_PLAN_MISMATCH'; Control = @{ Shape = 'exForwardMacInbound'; Skus = @('SPE_E3'); Override = @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' } } }
        @{ Card = 'INTUNE_SHELFWARE'; Def = 'INTUNE_SHELFWARE'; Control = @{ Shape = 'nonGuestActive'; Skus = @('EMS') } }
    ) {
        $seat = New-IbControlSeat -Control $Control
        $stamped = New-IbPrior -Tag 'FORWARDING_MAILBOX' -Savings 1.00
        $stamped.Metadata['HoldBlocked'] = $true
        @(Invoke-IbDef -DefTag $Def -Seat $seat -Prior @{ 'FORWARDING_MAILBOX' = @($stamped) } | Where-Object { $_.Tag -eq $Card }).Count | Should -Be 0 -Because 'an informational card about using a licence is void beside a removal that merely waits on a hold'
    }
}

Describe '225 is the one card with no dormancy presence term of its own: the predicate closes it (Test-AnyFullRemovalClaimed)' {
    BeforeAll { $script:ibSeat225 = New-IbControlSeat -Control @{ Shape = 'nonGuestActive'; Skus = @('EMS') } }

    It '225 stands down beside a booked <Tag> and stays beside the same card at 0.00' -ForEach @(
        @{ Tag = 'DORMANT' }, @{ Tag = 'DORMANT_ADMIN' }, @{ Tag = 'AUTOMATION_ACCOUNT' }, @{ Tag = 'NEVER_SIGNED_IN' }
    ) {
        $booked = @{ $Tag = @(New-IbPrior -Tag $Tag -Savings 100 -Tier 1) }
        @(Invoke-IbDef -DefTag 'INTUNE_SHELFWARE' -Seat $script:ibSeat225 -Prior $booked).Count | Should -Be 0
        $atZero = @{ $Tag = @(New-IbPrior -Tag $Tag -Savings 0) }
        @(Invoke-IbDef -DefTag 'INTUNE_SHELFWARE' -Seat $script:ibSeat225 -Prior $atZero).Count | Should -BeGreaterThan 0 -Because 'a Savings-0 dormancy card is not a booked route'
    }

    It '225 stands down beside 050''s flat removal and stays beside its right-size (the NoActRightsizeSave stamp)' -ForEach @(
        @{ Tag = 'NO_ACTIVITY' }, @{ Tag = 'BACKGROUND_SYNC' }
    ) {
        $flat = New-IbPrior -Tag $Tag -Savings 100 -Tier 1
        @(Invoke-IbDef -DefTag 'INTUNE_SHELFWARE' -Seat $script:ibSeat225 -Prior @{ $Tag = @($flat) }).Count | Should -Be 0
        $rightSize = New-IbPrior -Tag $Tag -Savings 100 -Tier 1
        $rightSize.Metadata['NoActRightsizeSave'] = $true
        @(Invoke-IbDef -DefTag 'INTUNE_SHELFWARE' -Seat $script:ibSeat225 -Prior @{ $Tag = @($rightSize) }).Count | Should -BeGreaterThan 0 -Because 'a right-size keeps a licence on the account'
    }

    It '225 stands down beside a booked shared-mailbox conversion and stays beside a blocked one' {
        $booked = New-IbPrior -Tag 'SHARED_MBX_CANDIDATE' -Savings 100 -Tier 1
        @(Invoke-IbDef -DefTag 'INTUNE_SHELFWARE' -Seat $script:ibSeat225 -Prior @{ 'SHARED_MBX_CANDIDATE' = @($booked) }).Count | Should -Be 0
        $blocked = New-IbPrior -Tag 'SHARED_MBX_CANDIDATE' -Savings 100 -Tier 1
        $blocked.Metadata['ConversionBlocked'] = $true
        @(Invoke-IbDef -DefTag 'INTUNE_SHELFWARE' -Seat $script:ibSeat225 -Prior @{ 'SHARED_MBX_CANDIDATE' = @($blocked) }).Count | Should -BeGreaterThan 0
    }
}

Describe '215 keeps one card beside a booked route: the virtual-desktop caveat, worded onto the route' {
    BeforeAll {
        $script:ibFwdOff = @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' }
        $script:ibVdaSkus = @('SPE_E3', 'WIN10_VDA_E3')
        $script:ibVdaName = Resolve-SkuFriendlyName 'WIN10_VDA_E3'
        $script:ibE5Name = Resolve-SkuFriendlyName 'WIN_ENT_E5'
        $script:ibVdaRights = 'is a VDA-channel license, designed for Windows access from a non-Windows endpoint'
        $script:ibE5Rights = 'carries Windows virtualization use rights'
    }

    It 'beside a booked forward-only conversion a VDA-channel licence with no Windows activation keeps ONE card: Savings 0, Review, claiming nothing' {
        $r = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus $script:ibVdaSkus
        @(Get-IbBooked $r.Recs 'FORWARDING_MAILBOX').Count | Should -Be 1 -Because 'the seat has to put the conversion forward for this to prove anything'
        $w = @(Get-IbRecs $r.Recs 'WINDOWS_WASTE')
        $w.Count | Should -Be 1 -Because 'the on-premises virtual desktop is a risk of the route, so the card is not withdrawn with the rest'
        $w[0].Savings | Should -Be 0
        $w[0].Confidence | Should -Be 'Review'
        $w[0].Tier | Should -Be 2
        $w[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the caveat claims nothing: the route books the money'
        [string]$w[0].Text | Should -Not -BeLike 'Standalone *' -Because 'it is the caveat on the route, not the ordinary hedge'
        (Get-IbRowSavings $r.Row) | Should -Be (Get-IbRowSavings (Get-IbRowWithout $r.Seat $r.Recs 'WINDOWS_WASTE')) -Because 'the caveat books nothing, so the row is the conversion alone'
    }

    It 'the caveat reads exactly: the route, the licence by its friendly name, the missing activation, the verify ask' {
        $r = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus $script:ibVdaSkus
        $w = @(Get-IbRecs $r.Recs 'WINDOWS_WASTE')
        $w.Count | Should -Be 1
        $script:ibVdaName | Should -Not -Be 'WIN10_VDA_E3' -Because 'the card names the licence by its friendly name'
        [string]$w[0].Text | Should -BeExactly (Get-IbCaveat -Name $script:ibVdaName -Rights $script:ibVdaRights)
    }

    It 'Windows Enterprise E5 gets the same caveat with its own rights sentence' {
        $r = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus @('SPE_E3', 'WIN_ENT_E5')
        @(Get-IbBooked $r.Recs 'FORWARDING_MAILBOX').Count | Should -Be 1
        $w = @(Get-IbRecs $r.Recs 'WINDOWS_WASTE')
        $w.Count | Should -Be 1
        [string]$w[0].Text | Should -BeExactly (Get-IbCaveat -Name $script:ibE5Name -Rights $script:ibE5Rights)
        $w[0].Savings | Should -Be 0
        $w[0].Confidence | Should -Be 'Review'
    }

    It 'the caveat is worded onto the route for each route that removes the stack: a booked guest review, legacy-protocol replacement, and shared-mailbox or non-human removal' -ForEach @(
        @{ RouteTag = 'GUEST_REVIEW' }, @{ RouteTag = 'LEGACY_SERVICE' }, @{ RouteTag = 'FORWARDING_MAILBOX' }, @{ RouteTag = 'SHARED_MAILBOX' }, @{ RouteTag = 'NON_HUMAN_PREMIUM' }
    ) {
        $seat = New-IbSeat -Shape 'exForwardMacInbound' -Skus $script:ibVdaSkus -Override $script:ibFwdOff
        $booked = @{ $RouteTag = @(New-IbPrior -Tag $RouteTag -Savings 1.00) }
        $recs = @(Invoke-IbDef -DefTag 'WINDOWS_WASTE' -Seat $seat -Prior $booked)
        if ($RouteTag -eq 'NON_HUMAN_PREMIUM') {
            # 025 stamps every priced licence it books against, the pick included, and 215's SKU-precise defer to that stamp
            # is unchanged: without the stamp the caveat is worded onto the removal, with it the card stands down whole.
            $recs.Count | Should -Be 1
            $stamped = New-IbPrior -Tag 'NON_HUMAN_PREMIUM' -Savings 1.00 -Flagged @('WIN10_VDA_E3')
            @(Invoke-IbDef -DefTag 'WINDOWS_WASTE' -Seat $seat -Prior @{ 'NON_HUMAN_PREMIUM' = @($stamped) }).Count | Should -Be 0 -Because '215''s SKU-precise defer to 025''s stamp is unchanged'
        } else {
            $recs.Count | Should -Be 1
        }
        [string]$recs[0].Text | Should -BeExactly (Get-IbCaveat -Name $script:ibVdaName -Rights $script:ibVdaRights)
        $atZero = @{ $RouteTag = @(New-IbPrior -Tag $RouteTag -Savings 0) }
        $hedge = @(Invoke-IbDef -DefTag 'WINDOWS_WASTE' -Seat $seat -Prior $atZero)
        $hedge.Count | Should -Be 1 -Because "a $RouteTag that books nothing is no route"
        [string]$hedge[0].Text | Should -BeLike 'Standalone *' -Because 'the ordinary VDA hedge is kept, not the caveat'
    }

    It 'the caveat is four whole sentences on either arm: four bullets of at most 40 words, none opening on a pronoun, no figure, no booking voice' {
        foreach ($arm in @(@{ Name = 'VDA-channel'; Skus = $script:ibVdaSkus }, @{ Name = 'Windows Enterprise E5'; Skus = @('SPE_E3', 'WIN_ENT_E5') })) {
            $r = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus $arm.Skus
            $text = [string](@(Get-IbRecs $r.Recs 'WINDOWS_WASTE')[0]).Text
            $text | Should -Not -Match ' -- ' -Because "the dashboards turn ' -- ' into a comma, so the words counted below are the words rendered ($($arm.Name) arm)"
            $bullets = Get-IbBullets $text
            $bullets.Count | Should -Be 4 -Because "the $($arm.Name) arm: $text"
            foreach ($bullet in $bullets) {
                $bullet | Should -Match '^[A-Z0-9]' -Because 'a lowercase start glues onto the previous bullet'
                $bullet | Should -Match '[.!?]$'
                $bullet | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "the repo's pronoun rule ($($arm.Name) arm): $bullet"
                @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "the house bullet budget ($($arm.Name) arm): $bullet"
            }
            $text | Should -Not -Match ([regex]::Escape([string][char]0x20AC)) -Because 'the route books the money; a figure here would be lifted by the dashboards'' amount extractor'
            $text | Should -Not -Match '\d+[.,]\d{2}'
            $text | Should -Not -Match '(?i)would free|annual cost|/yr|/mo' -Because 'the booking voice is banned on a Savings-0 card'
            $text | Should -Match '^[\x20-\x7E]+$' -Because 'card text is ASCII'
        }
    }

    It 'CONTROL (not a virtualization licence): Windows 10/11 Enterprise E3 beside the route gets nothing, and books beside an internal forward' {
        $r = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus @('STANDARDPACK', 'WIN10_PRO_ENT_SUB')
        @(Get-IbBooked $r.Recs 'FORWARDING_MAILBOX').Count | Should -Be 1
        @(Get-IbRecs $r.Recs 'WINDOWS_WASTE').Count | Should -Be 0 -Because 'the confident reclaim is money, and the route books the whole stack'
        $c = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus @('STANDARDPACK', 'WIN10_PRO_ENT_SUB') -Override $script:ibFwdOff
        @(Get-IbBooked $c.Recs 'WINDOWS_WASTE').Count | Should -Be 1 -Because 'the premise: without the route the same seat books its reclaim'
    }

    It 'CONTROL (savings-aware): beside an internal forward the ordinary VDA hedge is kept, not the caveat' {
        $c = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus $script:ibVdaSkus -Override $script:ibFwdOff
        @(Get-IbBooked $c.Recs 'FORWARDING_MAILBOX').Count | Should -Be 0
        $w = @(Get-IbRecs $c.Recs 'WINDOWS_WASTE')
        $w.Count | Should -Be 1
        $w[0].Savings | Should -Be 0
        [string]$w[0].Text | Should -BeLike "Standalone $($script:ibVdaName) (*"
        [string]$w[0].Text | Should -BeLike "*$($script:ibVdaName) is a VDA-channel license, designed for Windows access from a non-Windows endpoint (Cloud PC, AVD, or an on-premises virtual desktop such as RDS/Citrix).*"
        [string]$w[0].Text | Should -Not -BeLike '*A separate assessment*'
    }

    It 'CONTROL (activations): a Windows activation keeps the card out, with the route and without it' {
        $r = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus $script:ibVdaSkus -WindowsActivation
        @(Get-IbBooked $r.Recs 'FORWARDING_MAILBOX').Count | Should -Be 1
        @(Get-IbRecs $r.Recs 'WINDOWS_WASTE').Count | Should -Be 0
        $c = Invoke-IbSeat -Shape 'exForwardMacInbound' -Skus $script:ibVdaSkus -Override $script:ibFwdOff -WindowsActivation
        @(Get-IbRecs $c.Recs 'WINDOWS_WASTE').Count | Should -Be 0
    }

    It 'CONTROL (Cloud PC): an active Cloud PC is 150''s to state, so its hedge stands down beside a route that claims the money and is kept otherwise' {
        # 135 books nothing on a seat with Cloud PC hours (activity beyond the forward), so the routes are handed in.
        $seat = New-IbSeat -Traits @('exchangeRows', 'emailOnly', 'cpcHours', 'mac') -Skus @('SPE_E3', 'CPC_E_2C_8GB_128GB', 'WIN10_VDA_E3')
        $none = @(Invoke-IbDef -DefTag 'WINDOWS_WASTE' -Seat $seat -Prior @{})
        $none.Count | Should -Be 1 -Because 'the premise: with no route the seat gets the ordinary Cloud PC hedge'
        [string]$none[0].Text | Should -BeLike '*Cloud PC shows recent use*'
        $none[0].Savings | Should -Be 0
        foreach ($routeTag in 'GUEST_REVIEW', 'LEGACY_SERVICE', 'FORWARDING_MAILBOX', 'SHARED_MAILBOX') {
            $booked = @{ $routeTag = @(New-IbPrior -Tag $routeTag -Savings 1.00) }
            @(Invoke-IbDef -DefTag 'WINDOWS_WASTE' -Seat $seat -Prior $booked).Count | Should -Be 0 -Because "the Cloud PC hedge is not a risk of the route; 150 keeps its own card beside a booked $routeTag"
        }
        $held = New-IbPrior -Tag 'FORWARDING_MAILBOX' -Savings 1.00
        $held.Metadata['HoldBlocked'] = $true
        @(Invoke-IbDef -DefTag 'WINDOWS_WASTE' -Seat $seat -Prior @{ 'FORWARDING_MAILBOX' = @($held) }).Count | Should -Be 1 -Because 'a conversion that waits on a litigation hold does not stand the money arms down'
    }

    It 'CONTROL (dormancy, UNSTAMPED): a booked dormancy removal that does not wait on a hold still stands the card down whole -- those cards carry their own notes' {
        $r = Invoke-IbSeat -Traits @('dormant', 'mac') -Skus $script:ibVdaSkus
        @(Get-IbBooked $r.Recs 'DORMANT').Count | Should -Be 1
        @(Get-IbRecs $r.Recs 'WINDOWS_WASTE').Count | Should -Be 0
        $c = Invoke-IbSeat -Traits @('active', 'mac') -Skus $script:ibVdaSkus
        @(Get-IbRecs $c.Recs 'WINDOWS_WASTE').Count | Should -Be 1 -Because 'the premise: without the dormancy removal the same licence gets its hedge'
    }

    # The twin of the control above. A dormancy removal that waits on a confirmed litigation hold (Metadata.HoldBlocked) passes the
    # dormancy gate (-HoldSafe) and is a ROUTE for the caveat (Test-WholeAccountRouteBooked has no hold-safe reading), exactly like the
    # hold-blocked conversion pinned below: the caveat is worded beside it, and the row stays the removal alone.
    It 'a dormancy removal that waits on a litigation hold is a route: the caveat is worded beside it (four bullets) and the row is the removal alone' {
        $r = Invoke-IbSeat -Traits @('dormant', 'hold', 'mac') -Skus $script:ibVdaSkus
        $removal = @(Get-IbBooked $r.Recs 'DORMANT')
        $removal.Count | Should -Be 1 -Because 'the seat has to put the removal forward for this to prove anything'
        $removal[0].Metadata['HoldBlocked'] | Should -BeTrue -Because 'the removal waits on the confirmed hold'
        $w = @(Get-IbRecs $r.Recs 'WINDOWS_WASTE')
        $w.Count | Should -Be 1 -Because 'the dormancy gate lets a removal that waits on a hold through, and the route predicate counts it'
        [string]$w[0].Text | Should -BeExactly (Get-IbCaveat -Name $script:ibVdaName -Rights $script:ibVdaRights) -Because 'the caveat reads the predicate with no hold-safe reading'
        @(Get-IbBullets ([string]$w[0].Text)).Count | Should -Be 4
        $w[0].Savings | Should -Be 0
        $w[0].Confidence | Should -Be 'Review'
        $w[0].Tier | Should -Be 2
        $w[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the caveat claims nothing: the removal books the money'
        (Get-IbRowSavings $r.Row) | Should -Be $r.Annual -Because 'the Tier-1 removal replaces the row sum: the licence stack once'
        (Get-IbRowSavings $r.Row) | Should -Be (657.48d)
        $c = Invoke-IbSeat -Traits @('dormant', 'mac') -Skus $script:ibVdaSkus
        @(Get-IbRecs $c.Recs 'WINDOWS_WASTE').Count | Should -Be 0 -Because 'the control: without the hold the unstamped removal stands the card down whole'
        (Get-IbRowSavings $c.Row) | Should -Be (Get-IbRowSavings $r.Row) -Because 'no row total moves'
    }

    It 'a conversion that waits on a litigation hold keeps the money arm live and is still worded onto: the two gates compose' {
        $holdTraits = @('exchangeRows', 'emailOnly', 'b2bFwd', 'hold', 'mac', 'fwdInbound')
        $money = Invoke-IbSeat -Traits $holdTraits -Skus @('STANDARDPACK', 'WIN10_PRO_ENT_SUB')
        $fwd = @(Get-IbBooked $money.Recs 'FORWARDING_MAILBOX')
        $fwd.Count | Should -Be 1
        $fwd[0].Metadata['HoldBlocked'] | Should -BeTrue -Because 'the conversion waits on the hold'
        @(Get-IbBooked $money.Recs 'WINDOWS_WASTE').Count | Should -Be 1 -Because 'the hold-safe money arm is unchanged by this ruling'
        $hedge = Invoke-IbSeat -Traits $holdTraits -Skus $script:ibVdaSkus
        $w = @(Get-IbRecs $hedge.Recs 'WINDOWS_WASTE')
        $w.Count | Should -Be 1
        [string]$w[0].Text | Should -BeExactly (Get-IbCaveat -Name $script:ibVdaName -Rights $script:ibVdaRights) -Because 'the caveat reads the predicate with no hold-safe reading'
    }
}
