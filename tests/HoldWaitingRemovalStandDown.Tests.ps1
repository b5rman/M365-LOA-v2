# HoldWaitingRemovalStandDown.Tests.ps1 -- a whole-licence removal that waits on a litigation hold is stamped blocked, and
# the later cards that stay actionable under the hold read the stamp and stay live (owner ruling 2026-10-09).
#
# On a mailbox under a CONFIRMED litigation hold the whole-licence removal cards keep their full figure at Review, because
# the removal waits on the hold: 030's NEVER_SIGNED_IN and AUTOMATION_ACCOUNT cards, 040's DORMANT, DORMANT_ADMIN and
# AUTOMATION_ACCOUNT cards and 135's Mail Contact conversion. Because they book, every later card on the same seat stood
# down beside them, including the ones whose remedy leaves every Exchange plan and archive add-on on the account untouched
# -- a Defender, Entra, Intune, Windows, Visio, Power BI, Copilot, Cloud PC, phone or Teams licence, a duplicate, a
# suite consolidation onto the same Exchange plan. Now:
#   - the producers stamp Metadata.HoldBlocked on a card that books its figure while the hold is CONFIRMED (read from
#     Exchange Online for this mailbox); an unverified hold, a card that books nothing and a card the PSTN hedge zeroed
#     never carry it;
#   - the 25 cards that opted in read the stamp through Helpers' claim helpers (-HoldSafe) and
#     Test-DormancyRemovalPresent -HoldSafe, so a stamped removal is not a claim against them;
#   - a card that changes the mailbox plan or removes an archive add-on (E3 to E1, Business Standard to Basic, Kiosk,
#     a standalone Exchange removal, the arbitrage and bundle cards) did not opt in and still stands down;
#   - no row total moves: the Tier-1 removal REPLACES the row's Tier<=2 sum, and 135's Tier-2 figure plus the earlier cards
#     already equals the licence cost, so the cap absorbs the rest. The Savings Breakdown column does sum past the cost on
#     those seats, which the ruling accepts; these tests assert ROW totals, never the breakdown.
#
# The last two Describes hold a second reason not to stand down (owner decision 2026-12-30, register item 14): 030's EUR 0
# card for an account that is in use keeps the account, so it is no removal either. It carries Metadata.AccountInUse, which
# Test-DormancyRemovalPresent -HoldSafe reads beside the hold stamp.
#
# Grid seats are built the way tools/SeatSweep.Worker.ps1 builds them, from tools/SeatSweep.Grid.psd1, and run through
# every scenario and Build-UserRow. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    # The audit (and the seat-sweep worker) imports the Power BI collector before any scenario runs: 176-178 call its
    # helpers, and without it every Power BI verdict past "no events" throws.
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    $script:hbSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."
    $script:hbGrid = Import-PowerShellDataFile -Path "$PSScriptRoot\..\tools\SeatSweep.Grid.psd1" -SkipLimitCheck
    $script:hbScenarioDir = "$PSScriptRoot\..\scenarios"
    $script:hbScenarios = @(Import-Scenarios -Path $script:hbScenarioDir)
    $script:hbClaimTags = @('DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NEVER_SIGNED_IN')
    # 195's F-series arm (fix round 2). Two seats in the Business family with a seat count under the 250 cap (the grid's tenant carries no
    # CombinedArbitrageSeats, so the arm is out of its reach and the seat sets the count): an F3 with O365_BUSINESS on top, where the F-series
    # card fires alone, and an F3 with Business Standard, Entra ID P1 and Intune on top, where BIZ_PREMIUM_INVERSION fires beside it.
    $script:hbFTenant = @{ CombinedArbitrageSeats = [int]100 }
    $script:hbFStacks = @(
        @{ Name = 'F3 + O365_BUSINESS (the F-series card alone)'; Skus = @('SPE_F1', 'O365_BUSINESS'); BizCard = $false }
        @{ Name = 'F3 + Business Standard + Entra ID P1 + Intune (the F-series card and BIZ_PREMIUM_INVERSION)'; Skus = @('SPE_F1', 'O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); BizCard = $true }
    )

    # One grid value as the seat's own copy (the worker's Copy-SweepTenantValue): a map of maps must not be shared
    # between seats.
    function script:Copy-HbValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-HbValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-HbValue -Value $_ }) }
        return $Value
    }
    # A seat of the grid: the Base, the shape's (or the given) traits, the stack, its prices, EffectiveSkuSet and
    # Capabilities as the worker derives them. None of the seats used here switches a plan off, so no per-licence map
    # entry is needed. -Override sets [UserContext] properties after the traits and before the pricing; -Post sets them
    # after it (a zero-cost seat); -TenantOverride sets tenant keys last. -Traits builds a seat from grid TRAITS in place
    # of -Shape (a hold variant of a shape the grid ships without one). -DomesticCalls gives the seat a domestic-only
    # PSTN call profile (106's input).
    function script:New-HbSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$Post = @{}, [hashtable]$TenantOverride = @{},
              [string[]]$Traits, [string]$Family = 'Enterprise', [switch]$Pstn, [switch]$DomesticCalls)
        $traitList = if ($Traits) { $Traits } else {
            if (-not $script:hbGrid.Shapes.ContainsKey($Shape)) { throw "no grid shape '$Shape'" }
            @($script:hbGrid.Shapes[$Shape])
        }
        foreach ($tn in $traitList) { if (-not $script:hbGrid.Traits.ContainsKey($tn)) { throw "no grid trait '$tn'" } }
        $ctx = [UserContext]::new()
        $mac = $false
        $tenantData = @{}
        $tenantTokens = [System.Collections.Generic.List[string]]::new()
        foreach ($k in $script:hbGrid.Base.Keys) { $ctx.$k = $script:hbGrid.Base[$k] }
        foreach ($tn in $traitList) {
            $bag = $script:hbGrid.Traits[$tn]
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
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:hbSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        foreach ($k in $Post.Keys) { $ctx.$k = $Post[$k] }
        $tenant = @{}
        foreach ($k in $script:hbGrid.Tenant.Keys) { $tenant[$k] = Copy-HbValue -Value $script:hbGrid.Tenant[$k] }
        $tenant.SkuData = $script:hbSkuData; $tenant.TenantFamily = $Family
        # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        if ($mac) {
            $tenant.Lookups = @{ Activations = @{ ($ctx.UPN) = @([PSCustomObject]@{
                'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = 0; Mac = 1; iOS = 1; Android = 0 }) } }
        }
        if ($Pstn) {
            $tenant.AvailableData = @($tenant.AvailableData) + 'PstnData'
            foreach ($k in $script:hbGrid.TenantWithPstn.Keys) { $tenant[$k] = Copy-HbValue -Value $script:hbGrid.TenantWithPstn[$k] }
        }
        if ($DomesticCalls) {
            $tenant.PstnCallProfile = @{ ($ctx.UPN) = @{ Domestic = 12; International = 0; Unknown = 0; Total = 12; Conference = 0; DirectRouting = 0 } }
        }
        # The shape's own tenant data (the worker's _Tenant / _TenantData ops), deep-copied for this seat.
        foreach ($tk in $tenantData.Keys) { $tenant[$tk] = Copy-HbValue -Value $tenantData[$tk] }
        foreach ($tok in $tenantTokens) { if (@($tenant.AvailableData) -notcontains $tok) { $tenant.AvailableData = @($tenant.AvailableData) + $tok } }
        foreach ($tk in $TenantOverride.Keys) { $tenant[$tk] = $TenantOverride[$tk] }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }
    # Every scenario on the seat, and the row Build-UserRow books from what they return. Invoke-Scenarios swallows an
    # Evaluate that throws, which reads as "the card did not fire": count the errors and fail loudly instead, so no absence
    # assertion here can pass that way.
    function script:Invoke-HbSeat {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Override = @{}, [hashtable]$Post = @{}, [hashtable]$TenantOverride = @{},
              [string[]]$Traits, [string]$Family = 'Enterprise', [switch]$Pstn, [switch]$DomesticCalls, [string]$Without)
        $s = New-HbSeat -Shape $Shape -Skus $Skus -Override $Override -Post $Post -TenantOverride $TenantOverride -Traits $Traits -Family $Family -Pstn:$Pstn -DomesticCalls:$DomesticCalls
        Reset-ScenarioErrorTotal
        # -Without leaves one scenario out, by its definition's tag: what the other cards book when that card is not there.
        $set = @($script:hbScenarios | Where-Object { -not $Without -or $_.Tag -ne $Without })
        if ($Without -and $set.Count -ne $script:hbScenarios.Count - 1) { throw "no single scenario tagged '$Without'" }
        $recs = @(Invoke-Scenarios -Scenarios $set -Context $s.Ctx -TenantContext $s.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $Shape$($Traits -join '+') / $($Skus -join '+')" }
        $row = Build-UserRow -Context $s.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        return @{ Recs = $recs; Row = $row; Annual = [decimal]$s.Ctx.AnnualCost; Seat = $s }
    }
    function script:Get-HbRecs { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-HbBooked { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }) }
    function script:Get-HbTagSum { param($Recs, [string]$Tag) $sum = [decimal]0; foreach ($r in @(Get-HbBooked $Recs $Tag)) { $sum += [decimal]$r.Savings }; return $sum }
    function script:Get-HbRowSavings { param($Row) return [decimal]$Row.'Estimated Annual Savings (EUR)' }
    function script:Test-HbStamped { param($Rec) return [bool]($Rec.Metadata -and $Rec.Metadata.ContainsKey('HoldBlocked') -and $Rec.Metadata['HoldBlocked'] -eq $true) }
    # The hold shape's traits, and the same seat without the hold (the stand-down control).
    function script:Get-HbTraits { param([string]$Shape) return @($script:hbGrid.Shapes[$Shape]) }
    function script:Remove-HbHold { param([string[]]$Traits) return @($Traits | Where-Object { $_ -ne 'hold' }) }
    # One scenario's Evaluate alone on a FRESH seat (a scenario may touch its context), its cards tagged the way
    # Invoke-Scenarios tags them (a card that leaves its Tag empty takes the definition's); returns the BOOKED cards of $Tags.
    function script:Get-HbCard {
        param([string]$Def, [string[]]$Tags, [hashtable]$SeatArgs, [hashtable]$Prior = @{}, [switch]$IncludeUnbooked)
        $definition = @($script:hbScenarios | Where-Object { $_.Tag -eq $Def })[0]
        if (-not $definition) { throw "no scenario definition tagged '$Def'" }
        $seat = New-HbSeat @SeatArgs
        $out = @(& $definition.Evaluate $seat.Ctx $Prior $seat.Tenant | Where-Object { $_ })
        foreach ($rec in $out) { if (-not $rec.Tag) { $rec.Tag = $definition.Tag } }
        return @($out | Where-Object { $_.Tag -in $Tags -and ($IncludeUnbooked -or $_.Savings -gt 0) })
    }
    # An earlier card, as a scenario that ran before the one under test would have left it.
    function script:New-HbPrior {
        param([string]$Tag, [decimal]$Savings = 100, [int]$Tier = 1, [switch]$Stamped, [string[]]$Flagged)
        $r = [Recommendation]::new()
        $r.Tag = $Tag; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Review'; $r.Priority = 40
        $r.Text = 'Synthetic earlier card.'
        # 030 and 040 stamp the paid stack on a removal that books (the FlaggedSkus convention); the hold stamp sits BESIDE it.
        if ($Flagged) { $r.Metadata['FlaggedSkus'] = [string[]]$Flagged }
        if ($Stamped) { $r.Metadata['HoldBlocked'] = $true }
        return $r
    }
    # 135's Evaluate alone on a grid seat, with the earlier cards the caller hands it.
    function script:Invoke-Hb135 {
        param([string]$Shape, [string[]]$Skus, [hashtable]$Prior = @{}, [hashtable]$Override = @{})
        $def = @($script:hbScenarios | Where-Object { $_.Tag -eq 'FORWARDING_MAILBOX' })[0]
        $s = New-HbSeat -Shape $Shape -Skus $Skus -Override $Override
        return @(& $def.Evaluate $s.Ctx $Prior $s.Tenant | Where-Object { $_ })
    }
}

BeforeDiscovery {
    # ---- the producers, by the grid shape that holds the hold and the shape it is the twin of ----
    $script:hbShapeProducers = @(
        @{ Name = '040 base DORMANT';          Tag = 'DORMANT';            Hold = 'nonGuestDormantHold';      Twin = 'nonGuestDormant';      Sentence = '*CAUTION*litigation hold*' }
        @{ Name = '040 DORMANT_ADMIN';         Tag = 'DORMANT_ADMIN';      Hold = 'nonGuestDormantAdminHold'; Twin = 'nonGuestDormantAdmin'; Sentence = '*CAUTION*litigation hold*' }
        @{ Name = '030 flat NEVER_SIGNED_IN';  Tag = 'NEVER_SIGNED_IN';    Hold = 'nonGuestNeverHold';        Twin = 'nonGuestNever';        Sentence = '*CAUTION*litigation hold*' }
        @{ Name = '135 low-mail arm';          Tag = 'FORWARDING_MAILBOX'; Hold = 'exForwardEmailOnlyHoldInbound';   Twin = 'exForwardEmailOnlyInbound';   Sentence = '*is on litigation hold*' }
    )
    # ---- the other stamp sites of 030 and 040, on the grid's own traits (+ the hold) ----
    $niAutomation = @{ NiSignatureVerdict = 'Automation'; NiEvidence = ' 5 events, 0 device-bound, 1 app.'; HasRecentNonInteractive = $true; DaysSinceNonInteractive = 2; LastNonInteractiveSignIn = '2025-08-01' }
    $verdict040 = $niAutomation.Clone(); $verdict040.TeamsTotal = 5; $verdict040.HasAnyActivity = $true
    $script:hbSites = @(
        @{ Name = '040 NI-recency AUTOMATION_ACCOUNT';              Tag = 'AUTOMATION_ACCOUNT'; Traits = @('dormant', 'hold', 'recentNi'); Override = @{} }
        @{ Name = '040 service-account-pattern AUTOMATION_ACCOUNT'; Tag = 'AUTOMATION_ACCOUNT'; Traits = @('dormant', 'hold');             Override = @{ UPN = 'svc_app@contoso.com' } }
        @{ Name = '040 verdict AUTOMATION_ACCOUNT (non-admin reclaim)'; Tag = 'AUTOMATION_ACCOUNT'; Traits = @('dormant', 'hold');       Override = $verdict040 }
        @{ Name = '030 verdict AUTOMATION_ACCOUNT';                 Tag = 'AUTOMATION_ACCOUNT'; Traits = @('never', 'hold');               Override = $niAutomation }
        @{ Name = '030 service-account-pattern AUTOMATION_ACCOUNT'; Tag = 'AUTOMATION_ACCOUNT'; Traits = @('never', 'hold');               Override = @{ UPN = 'svc_app@contoso.com' } }
    )
    # The 030/040 producers, for the controls that only they have (the unverified hold, the PSTN hedge).
    $script:hbRemovals = @($script:hbShapeProducers | Where-Object { $_.Tag -ne 'FORWARDING_MAILBOX' }) + @($script:hbSites)
    $script:hbRemovalsShapes = @($script:hbShapeProducers | Where-Object { $_.Tag -ne 'FORWARDING_MAILBOX' })

    # ---- the cards that book beside a stamped removal, through every scenario ----
    # Dormancy side (040 and 030). Hold is a grid SHAPE where the grid ships one that books the card, otherwise the
    # hold variant of the dormant member with the trait that carries the card's data. Claim is the removal that stamps.
    $script:hbChainDormancy = @(
        @{ Card = 'DEFENDER_REVIEW';            Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'); Pstn = $false }
        @{ Card = 'ENTRA_P2_DOWNGRADE';         Claim = 'NEVER_SIGNED_IN'; HoldShape = 'nonGuestNeverHold';        Stack = @('SPE_E3', 'AAD_PREMIUM_P2'); Pstn = $false }
        @{ Card = 'DUPLICATE';                  Claim = 'DORMANT_ADMIN';   HoldShape = 'nonGuestDormantAdminHold'; Stack = @('SPE_E3', 'EMS'); Pstn = $false }
        @{ Card = 'ENTRA_BUNDLE';               Claim = 'DORMANT_ADMIN';   HoldShape = 'nonGuestDormantAdminHold'; Stack = @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'); Pstn = $false }
        @{ Card = 'REDUNDANT_ARCHIVE';          Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Pstn = $false }
        @{ Card = 'REDUNDANT_ARCHIVE';          Claim = 'DORMANT_ADMIN';   HoldShape = 'nonGuestDormantAdminHold'; Stack = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Pstn = $false }
        @{ Card = 'REDUNDANT_ARCHIVE';          Claim = 'NEVER_SIGNED_IN'; HoldShape = 'nonGuestNeverHold';        Stack = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Pstn = $false }
        @{ Card = 'COPILOT_RECLAIM';            Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS'); Pstn = $false }
        @{ Card = 'INACTIVE_ADDON';             Claim = 'NEVER_SIGNED_IN'; HoldShape = 'nonGuestNeverHold';        Stack = @('SPE_E3', 'VISIOCLIENT'); Pstn = $false }
        @{ Card = 'TEAMS_STANDALONE_SHELFWARE'; Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('Microsoft_Teams_EEA_New'); Pstn = $false }
        @{ Card = 'TEAMS_UNBUNDLING';           Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('SPE_E3'); Pstn = $false }
        @{ Card = 'FRANKENSTEIN_BUNDLE';        Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Pstn = $false }
        @{ Card = 'INTUNE_SUITE_OVERLAP';       Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('SPE_E5', 'INTUNE_SUITE'); Pstn = $true }
        @{ Card = 'CALLING_PLAN_SHELFWARE';     Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold';      Stack = @('SPE_E3', 'MCOPSTN2'); Pstn = $true }
        @{ Card = 'CPC_DORMANT';                Claim = 'DORMANT';         HoldTraits = @('dormant', 'hold', 'cpcIdle');       Stack = @('SPE_E3', 'CPC_E_2C_8GB_128GB'); Pstn = $false }
        @{ Card = 'PBI_SHELFWARE';              Claim = 'DORMANT';         HoldTraits = @('dormant', 'hold', 'pbiNoEvents');   Stack = @('SPE_E3', 'POWER_BI_PRO'); Pstn = $false }
        @{ Card = 'PBI_PPU_SHELFWARE';          Claim = 'DORMANT';         HoldTraits = @('dormant', 'hold', 'pbiNoEvents');   Stack = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Pstn = $false }
        @{ Card = 'WINDOWS_WASTE';              Claim = 'DORMANT';         HoldTraits = @('dormant', 'hold', 'mac');           Stack = @('STANDARDPACK', 'WIN10_PRO_ENT_SUB'); Pstn = $false }
        @{ Card = 'INTUNE_DEVICE_STALE';        Claim = 'DORMANT';         HoldTraits = @('dormant', 'hold', 'staleDevice');   Stack = @('SPE_E3', 'INTUNE_A_D'); Pstn = $false }
    )
    # Forward-only side (135): the consumer table of ForwardingReclaimStandDown.Tests.ps1, each seat with the hold added. The
    # cards that did NOT opt in are in the next table and still stand down.
    $fwdOnTop = @{ ForwardingTarget = 'ext@partner.example'; ForwardingIsExternal = $true; DeliverAndForward = $false; EmailIntensity = 'Low'
        Email = @{ 'Send Count' = 0; 'Receive Count' = 7; 'Read Count' = 0 }; EmailSend = 0; EmailReceive = 7; EmailTotal = 7 }
    $script:hbChainForward = @(
        @{ Card = 'DEFENDER_REVIEW';        Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'); Pstn = $false }
        @{ Card = 'PBI_OVERLAP';            Shape = 'exForwardMobileInbound';         Stack = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER'); Pstn = $false }
        @{ Card = 'E5_VOICE';               Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E5'); Pstn = $true }
        @{ Card = 'BUNDLE';                 Shape = 'exForwardArchiveWarningInbound'; Stack = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB'); Pstn = $false }
        @{ Card = 'BIZ_PREMIUM_INVERSION';  Shape = 'exForwardArchiveWarningInbound'; Stack = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); Pstn = $false }
        @{ Card = 'FRANKENSTEIN_BUNDLE';    Shape = 'exForwardArchiveWarningInbound'; Stack = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Pstn = $false }
        @{ Card = 'ENTRA_P2_DOWNGRADE';     Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E3', 'AAD_PREMIUM_P2'); Pstn = $false }
        @{ Card = 'REDUNDANT_ARCHIVE';      Shape = 'nonGuestEmailOnly';       Stack = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Pstn = $true; Override = $fwdOnTop }
        @{ Card = 'WINDOWS_WASTE';          Shape = 'exForwardMacInbound';            Stack = @('STANDARDPACK', 'WIN10_PRO_ENT_SUB'); Pstn = $false }
        @{ Card = 'CPC_DORMANT';            Shape = 'exForwardCpcIdleInbound';        Stack = @('SPE_E3', 'CPC_E_2C_8GB_128GB'); Pstn = $false }
        @{ Card = 'PBI_SHELFWARE';          Shape = 'exForwardPbiNoEventsInbound';    Stack = @('SPE_E3', 'POWER_BI_PRO'); Pstn = $false }
        @{ Card = 'PBI_PPU_SHELFWARE';      Shape = 'exForwardPbiNoEventsInbound';    Stack = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Pstn = $false }
        @{ Card = 'INTUNE_DEVICE_STALE';    Shape = 'exForwardStaleDeviceInbound';    Stack = @('SPE_E3', 'INTUNE_A_D'); Pstn = $false }
        @{ Card = 'VISIO_SEEDED';           Shape = 'exForwardMobileInbound';         Stack = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1'); Pstn = $false }
        @{ Card = 'INTUNE_SUITE_OVERLAP';   Shape = 'exForwardArchiveWarningInbound'; Stack = @('SPE_E5', 'INTUNE_SUITE'); Pstn = $true }
        @{ Card = 'REDUNDANT_ARCHIVE';      Shape = 'exForwardEmailOnlyHoldInbound';  Stack = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'); Pstn = $false; GridHold = $true }
    )

    # ---- every card that opted in, ALONE on a fresh seat with the earlier cards handed to it (the per-site proof) ----
    # Def is the scenario definition's own Tag, Tags the booked cards that count, Fwd whether the scenario runs after 135 and
    # reads FORWARDING_MAILBOX (the 15 cards of Helpers' Test-ForwardingReclaimBooked -HoldSafe). The seat is the plain dormant
    # member (so 090's no-Teams swap and 091's Teams reclaim have no Teams use to contradict) plus the trait that carries the
    # card's data.
    $script:hbFamily = @(
        @{ Label = '070 DUPLICATE';                   Def = 'DUPLICATE';                  Tags = @('DUPLICATE');                          Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'EMS') } }
        @{ Label = '085 SUITE_INVERSION';             Def = 'SUITE_INVERSION';            Tags = @('SUITE_INVERSION');                    Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'THREAT_INTELLIGENCE', 'MCOEV', 'MCOMEETADV', 'AAD_PREMIUM_P2') } }
        @{ Label = '090 TEAMS_UNBUNDLING';            Def = 'TEAMS_UNBUNDLING';           Tags = @('TEAMS_UNBUNDLING');                   Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3') } }
        @{ Label = '091 TEAMS_STANDALONE_SHELFWARE';  Def = 'TEAMS_STANDALONE_SHELFWARE'; Tags = @('TEAMS_STANDALONE_SHELFWARE');        Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('Microsoft_Teams_EEA_New') } }
        @{ Label = '095 INACTIVE_ADDON';              Def = 'INACTIVE_ADDON';             Tags = @('INACTIVE_ADDON');                     Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'VISIOCLIENT') } }
        @{ Label = '100 COPILOT_RECLAIM';             Def = 'COPILOT';                    Tags = @('COPILOT_RECLAIM');                    Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') } }
        @{ Label = '105 CALLING_PLAN_SHELFWARE';      Def = 'TEAMS_PHONE';                Tags = @('CALLING_PLAN_SHELFWARE');             Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E5_CALLINGMINUTES', 'MCOEV', 'MCOPSTN2'); Pstn = $true } }
        @{ Label = '106 PSTN_RIGHTSIZE';              Def = 'PSTN_RIGHTSIZE';             Tags = @('PSTN_RIGHTSIZE');                     Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'MCOEV', 'MCOPSTN2'); Pstn = $true; DomesticCalls = $true } }
        @{ Label = '140 DEFENDER_REVIEW';             Def = 'SECURITY_GAP';               Tags = @('DEFENDER_REVIEW');                    Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE') } }
        @{ Label = '150 CPC_DORMANT';                 Def = 'CLOUD_PC';                   Tags = @('CPC_DORMANT');                        Fwd = $true;  Seat = @{ Traits = @('dormant', 'cpcIdle'); Skus = @('SPE_E3', 'CPC_E_2C_8GB_128GB') } }
        @{ Label = '175 PBI_OVERLAP';                 Def = 'PBI_REVIEW';                 Tags = @('PBI_OVERLAP');                        Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER') } }
        @{ Label = '176 PBI_SHELFWARE';               Def = 'PBI_SHELFWARE';              Tags = @('PBI_SHELFWARE');                      Fwd = $true;  Seat = @{ Traits = @('dormant', 'pbiNoEvents'); Skus = @('SPE_E3', 'POWER_BI_PRO') } }
        @{ Label = '178 PBI_PPU_SHELFWARE';           Def = 'PBI_PPU_SHELFWARE';          Tags = @('PBI_PPU_SHELFWARE');                  Fwd = $true;  Seat = @{ Traits = @('dormant', 'pbiNoEvents'); Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER') } }
        @{ Label = '180 E5_VOICE';                    Def = 'E5_VOICE';                   Tags = @('E5_VOICE');                           Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('SPE_E5'); Pstn = $true } }
        @{ Label = '185 BUNDLE';                      Def = 'BUNDLE';                     Tags = @('BUNDLE');                             Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB') } }
        @{ Label = '195 BIZ_PREMIUM_INVERSION';       Def = 'FRANKENSTEIN';               Tags = @('BIZ_PREMIUM_INVERSION');              Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A') } }
        @{ Label = '195 FRANKENSTEIN_BUNDLE';         Def = 'FRANKENSTEIN';               Tags = @('FRANKENSTEIN_BUNDLE');                Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS') } }
        @{ Label = '200 ENTRA_P2_DOWNGRADE';          Def = 'ENTRA_P2_DOWNGRADE';         Tags = @('ENTRA_P2_DOWNGRADE');                 Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('SPE_E3', 'AAD_PREMIUM_P2') } }
        @{ Label = '210 REDUNDANT_ARCHIVE';           Def = 'ARCHIVE_WASTE';              Tags = @('REDUNDANT_ARCHIVE');                  Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON') } }
        @{ Label = '215 WINDOWS_WASTE';               Def = 'WINDOWS_WASTE';              Tags = @('WINDOWS_WASTE');                      Fwd = $true;  Seat = @{ Traits = @('dormant', 'mac'); Skus = @('STANDARDPACK', 'WIN10_PRO_ENT_SUB') } }
        @{ Label = '220 VISIO_SEEDED';                Def = 'VISIO_SEEDED';               Tags = @('VISIO_SEEDED');                       Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1') } }
        @{ Label = '226 INTUNE_DEVICE_STALE';         Def = 'INTUNE_DEVICE_STALE';        Tags = @('INTUNE_DEVICE_STALE');                Fwd = $true;  Seat = @{ Traits = @('dormant', 'staleDevice'); Skus = @('SPE_E3', 'INTUNE_A_D') } }
        @{ Label = '230 DEFENDER_OVERLAP';            Def = 'DEFENDER_OVERLAP';           Tags = @('DEFENDER_OVERLAP');                   Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E5', 'MDATP_XPLAT') } }
        @{ Label = '232 INTUNE_SUITE_OVERLAP';        Def = 'ENTRA_SUITE_OVERLAP';        Tags = @('INTUNE_SUITE_OVERLAP');               Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('SPE_E5', 'INTUNE_SUITE') } }
        @{ Label = '240 PBI_PRO_WASTE';               Def = 'PBI_PRO_WASTE';              Tags = @('PBI_PRO_WASTE');                      Fwd = $false; Seat = @{ Traits = @('dormant'); Skus = @('SPE_E5', 'POWER_BI_PRO') } }
        @{ Label = '250 AUDIO_CONF_SHELFWARE';        Def = 'AUDIO_CONF_SHELFWARE';       Tags = @('AUDIO_CONF_SHELFWARE');               Fwd = $true;  Seat = @{ Traits = @('dormant'); Skus = @('SPE_E5'); Pstn = $true } }
    )

    # ---- the cards that did NOT opt in: they change the mailbox plan or drop an archive add-on ----
    # AloneOnHold is whether the card books ALONE on the hold seat (measured, and pinned below): the four that do are the
    # discriminating controls, because nothing but the claim gate stands them down beside a stamped removal.
    $script:hbFamilyCoverage = @(@{
        Files = @($script:hbFamily | ForEach-Object { $_.Label.Substring(0, 3) } | Sort-Object -Unique)
        Defs  = @($script:hbFamily | ForEach-Object { $_.Def } | Sort-Object -Unique)
    })
    # ---- 030's EUR 0 card for an account in use (register item 14) ----
    $received = @{ EmailReceive = 30; EmailTotal = 30; EmailSend = 0; HasAnyActivity = $true }
    $script:hbInUse = @(
        @{ Reason = 'mail sent';                                   Seat = @{ Traits = @('never', 'fwdOneSend') } }
        @{ Reason = 'mail received, with an active archive';       Seat = @{ Traits = @('never', 'receiveOnly', 'archive') } }
        @{ Reason = 'OneDrive use';                                Seat = @{ Traits = @('never'); Override = @{ ODTotal = 5; HasAnyActivity = $true } } }
        @{ Reason = 'SharePoint use';                              Seat = @{ Traits = @('never'); Override = @{ SPTotal = 5; HasAnyActivity = $true } } }
        @{ Reason = 'desktop apps';                                Seat = @{ Traits = @('never'); Override = @{ UsesDesktop = $true; HasAnyActivity = $true } } }
        @{ Reason = 'Power BI authoring';                          Seat = @{ Traits = @('never', 'pbiLogAuthor') } }
        @{ Reason = 'calendar use, no mail';                       Seat = @{ Traits = @('never', 'calCreated') } }
        @{ Reason = 'a service name with calendar use, no mail';   Seat = @{ Traits = @('never', 'calCreated', 'svcName') } }
        @{ Reason = 'a service name with mail sent';               Seat = @{ Traits = @('never', 'fwdOneSend', 'svcName') } }
        @{ Reason = 'an automation reading, calendar use, mail received'; Seat = @{ Traits = @('never', 'niAutomation', 'calCreated'); Override = $received } }
        @{ Reason = 'mail sent under a litigation hold';           Seat = @{ Traits = @('never', 'hold', 'fwdOneSend') } }
    )
    # The other cards that read the tag's presence, each on its own licences beside a use that leaves 090 out of the way (Teams use)
    # or beside 090. Amounts at list price. Books = every tag that books, Row = the row total: both are the same without card 030.
    # On Business Basic + Apps for Business 090 and 195 both claim the Business Basic, on an account that signs in too: that overlap is
    # older than card 030's marker and is a question of card 195.
    $script:hbInUseCards = @(
        @{ Card = 'TEAMS_STANDALONE_SHELFWARE'; Amount = 88.80d; Row = 88.80d; Books = @('TEAMS_STANDALONE_SHELFWARE'); Skus = @('Microsoft_Teams_EEA_New'); Seat = @{ Traits = @('never'); Override = @{ UsesDesktop = $true; HasAnyActivity = $true } } }
        @{ Card = 'BUNDLE';                     Amount = 69.12d; Row = 69.12d; Books = @('BUNDLE'); Skus = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB'); Seat = @{ Traits = @('never', 'teamsLowUse') } }
        @{ Card = 'BIZ_PREMIUM_INVERSION';      Amount = 83.40d; Row = 83.40d; Books = @('BIZ_PREMIUM_INVERSION'); Skus = @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'); Seat = @{ Traits = @('never', 'teamsLowUse') } }
        @{ Card = 'FRANKENSTEIN_BUNDLE';        Amount = 62.16d; Row = 79.80d; Books = @('FRANKENSTEIN_BUNDLE', 'TEAMS_UNBUNDLING'); Skus = @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'); Seat = @{ Traits = @('never', 'fwdOneSend') } }
        @{ Card = 'VISIO_SEEDED';               Amount = 51.60d; Row = 74.52d; Books = @('TEAMS_UNBUNDLING', 'VISIO_SEEDED'); Skus = @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1'); Seat = @{ Traits = @('never'); Override = @{ SPTotal = 5; HasAnyActivity = $true } } }
        @{ Card = 'CALLING_PLAN_SHELFWARE';     Amount = 124.80d; Row = 124.80d; Books = @('CALLING_PLAN_SHELFWARE'); Skus = @('ENTERPRISEPACK', 'MCOPSTN1'); Seat = @{ Traits = @('never', 'teamsLowUse'); Pstn = $true }; OtherWithout030 = @('E3_TO_E1') }
    )
    # The accounts whose card is NOT marked. Offer = the card itself suggests converting the mailbox to a shared one.
    $script:hbInUseKept = @(
        @{ Why = 'the card suggests a shared mailbox (mail received)';                 Offer = $true;  Seat = @{ Traits = @('never', 'receiveOnly') } }
        @{ Why = 'the card suggests a shared mailbox (mail read and received)';        Offer = $true;  Seat = @{ Traits = @('never', 'fwdOneRead') } }
        @{ Why = 'the card suggests a shared mailbox (calendar use, mail received)';   Offer = $true;  Seat = @{ Traits = @('never', 'calCreated'); Override = $received } }
        @{ Why = 'the card suggests a shared mailbox (service name, calendar, mail)';  Offer = $true;  Seat = @{ Traits = @('never', 'calCreated', 'svcName'); Override = $received } }
        @{ Why = 'calls were recorded';                                                Offer = $false; Seat = @{ Traits = @('never'); Pstn = $true; DomesticCalls = $true } }
        @{ Why = 'calls were recorded, beside sent mail';                              Offer = $false; Seat = @{ Traits = @('never', 'fwdOneSend'); Pstn = $true; DomesticCalls = $true } }
    )
    $script:hbBoundary = @(
        @{ Label = '145 BIZ_DOWNGRADE (Business Standard to Basic)'; Def = 'BIZ_DOWNGRADE';      Tags = @('BIZ_DOWNGRADE');      Seat = @{ Shape = 'exForwardMobileInbound'; Skus = @('O365_BUSINESS_PREMIUM'); Override = @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' } } }
        @{ Label = '190 E1_TO_BASIC (Office 365 E1 to Business Basic)'; Def = 'ARBITRAGE';       Tags = @('E1_TO_BASIC');        Seat = @{ Traits = @('dormant'); Skus = @('STANDARDPACK'); Family = 'Business' } }
        @{ Label = '190 APPS_ARBITRAGE (Apps for enterprise to business)'; Def = 'ARBITRAGE';    Tags = @('APPS_ARBITRAGE');     Seat = @{ Traits = @('dormant'); Skus = @('OFFICESUBSCRIPTION'); Family = 'Business' } }
        @{ Label = '256 EXO_ONLY_DOWNGRADE (to a standalone Exchange plan)'; Def = 'EXO_ONLY_DOWNGRADE'; Tags = @('EXO_ONLY_DOWNGRADE'); Seat = @{ Shape = 'exForwardEmailOnlyInbound'; Skus = @('SPE_E3'); Override = @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' } } }
        @{ Label = '278 BUNDLE_OPPORTUNITY (onto a Business plan)'; Def = 'BUNDLE_OPPORTUNITY'; Tags = @('BUNDLE_OPPORTUNITY'); Seat = @{ Traits = @('dormant'); Skus = @('EXCHANGESTANDARD', 'O365_BUSINESS'); Family = 'Business' } }
    )
}

Describe 'The removal that waits on a confirmed litigation hold books at Review and is stamped -- grid seats through every scenario' {
    It '<Name> books its figure at Review with the hold stamp and the hold sentence on <Hold>' -ForEach $script:hbShapeProducers {
        $r = Invoke-HbSeat -Shape $Hold -Skus @('SPE_E3')
        $cards = @(Get-HbBooked $r.Recs $Tag)
        $cards.Count | Should -Be 1 -Because 'the seat has to put the removal forward for this to prove anything'
        $cards[0].Confidence | Should -Be 'Review' -Because 'the removal waits on the hold'
        (Test-HbStamped $cards[0]) | Should -BeTrue -Because 'a card that books its figure while the hold is confirmed is stamped'
        [string]$cards[0].Text | Should -BeLike $Sentence
        if ($Tag -ne 'FORWARDING_MAILBOX') {
            $cards[0].Savings | Should -Be $r.Annual -Because 'a dormancy or never-signed-in removal books the whole licence'
            $cards[0].Tier | Should -Be 1
        }
        (Get-HbRowSavings $r.Row) | Should -Be $r.Annual
    }

    It 'CONTROL (the non-hold twin): <Name> on <Twin> books the same card with no stamp and no demotion' -ForEach $script:hbShapeProducers {
        $r = Invoke-HbSeat -Shape $Twin -Skus @('SPE_E3')
        $cards = @(Get-HbBooked $r.Recs $Tag)
        $cards.Count | Should -Be 1
        $cards[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse -Because 'no hold, nothing waits'
        $cards[0].Confidence | Should -Not -Be 'Review'
        [string]$cards[0].Text | Should -Not -BeLike $Sentence
    }

    It '<Name> carries the stamp too: the other 030 and 040 removal cards (<Traits>)' -ForEach $script:hbSites {
        $r = Invoke-HbSeat -Traits $Traits -Skus @('SPE_E3') -Override $Override
        $cards = @(Get-HbBooked $r.Recs $Tag)
        $cards.Count | Should -Be 1 -Because 'the seat has to reach this arm for this to prove anything'
        $cards[0].Tier | Should -Be 1
        $cards[0].Savings | Should -Be $r.Annual
        $cards[0].Confidence | Should -Be 'Review'
        (Test-HbStamped $cards[0]) | Should -BeTrue
        [string]$cards[0].Text | Should -BeLike '*CAUTION*litigation hold*'
        $twin = Invoke-HbSeat -Traits (Remove-HbHold $Traits) -Skus @('SPE_E3') -Override $Override
        $twinCards = @(Get-HbBooked $twin.Recs $Tag)
        $twinCards.Count | Should -Be 1
        $twinCards[0].Savings | Should -Be $r.Annual -Because 'the same arm books on the seat without the hold'
        $twinCards[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
    }

    It 'CONTROL (the hold is UNVERIFIED, not confirmed): <Name> demotes to Review with the NOTE but is NOT stamped' -ForEach $script:hbRemovals {
        # exoMissed: the per-user leg of Test-ExoDataVerified fails, so Get-HoldDisclosure takes the unverified NOTE
        # (Demote, not Confirmed). Stamping this would release the later cards on every dormant seat of a -SkipEXO run.
        $ov = if ($Override) { $Override.Clone() } else { @{} }
        $ov['MailboxType'] = ''
        $r = if ($Traits) { Invoke-HbSeat -Traits $Traits -Skus @('SPE_E3') -Override $ov } else { Invoke-HbSeat -Shape $Hold -Skus @('SPE_E3') -Override $ov }
        $cards = @(Get-HbBooked $r.Recs $Tag)
        $cards.Count | Should -Be 1 -Because 'the removal still books: an unverified hold is a check to make, not a reason to withhold'
        $cards[0].Confidence | Should -Be 'Review'
        [string]$cards[0].Text | Should -BeLike '*could not be verified*'
        $cards[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse -Because 'an unverified hold never stamps'
    }

    It 'CONTROL (a -SkipEXO run): the removal is demoted and unstamped, and the cards beside it STAY stood down' {
        # Exchange Online never connected: every mailbox account's removal is hold-unverified (and a hold flag read off a run that
        # never asked Exchange is a default, not a reading). A stamp on those would release 140's consolidation on every dormant
        # seat of such a run, far beyond the ruling.
        $stack = @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE')
        $r = Invoke-HbSeat -Shape 'nonGuestDormantHold' -Skus $stack -TenantOverride @{ ExoConnected = $false }
        $removal = @(Get-HbBooked $r.Recs 'DORMANT')
        $removal.Count | Should -Be 1
        $removal[0].Confidence | Should -Be 'Review'
        [string]$removal[0].Text | Should -BeLike '*could not be verified*'
        $removal[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
        @(Get-HbBooked $r.Recs 'DEFENDER_REVIEW').Count | Should -Be 0 -Because 'the consolidation is released only by a CONFIRMED hold'
    }

    It 'CONTROL (a telephony licence without PSTN data): <Name> is hedged to Tier 2 at 0 and carries NEITHER stamp' -ForEach $script:hbRemovals {
        # The card is held over the telephone service (finding 32; before it, the PSTN hedge did this): Tier 2, Savings 0, Review, no FlaggedSkus; a zeroed card claims nothing and
        # waits on nothing, so it must not keep the hold stamp either.
        $r = if ($Traits) { Invoke-HbSeat -Traits $Traits -Skus @('SPE_E5') -Override $Override } else { Invoke-HbSeat -Shape $Hold -Skus @('SPE_E5') }
        $cards = @(Get-HbRecs $r.Recs $Tag)
        $cards.Count | Should -BeGreaterThan 0 -Because 'the hedged card stays visible'
        $card = $cards[0]
        $card.Savings | Should -Be ([decimal]0)
        $card.Confidence | Should -Be 'Review'
        $card.Tier | Should -Be 2
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $card.Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
        [string]$card.Text | Should -BeLike '*Verify the telephone service of this account first.*'
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
    }

    It 'CONTROL (a removal that books nothing): <Name> on a zero-cost licence is not stamped' -ForEach $script:hbRemovalsShapes {
        $r = Invoke-HbSeat -Shape $Hold -Skus @('SPE_E3') -Post @{ AnnualCost = [decimal]0; MonthlyCost = [decimal]0 }
        $cards = @(Get-HbRecs $r.Recs $Tag)
        $cards.Count | Should -BeGreaterThan 0
        $cards[0].Savings | Should -Be ([decimal]0)
        $cards[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse -Because 'a stamp implies a booked figure'
    }

    It '040''s base DORMANT card for an admin books nothing and is unstamped; the DORMANT_ADMIN card beside it elsewhere is the stamped one' {
        # An admin whose recent non-interactive sign-ins read as a user's device keeps the base card (Savings 0, Tier 2): the admin's
        # money path is DORMANT_ADMIN, which an admin with no recent sign-in at all takes (the first It of this Describe).
        $ni = @{ HasRecentNonInteractive = $true; NiSignatureVerdict = 'UserDevice'; DaysSinceNonInteractive = 2; LastNonInteractiveSignIn = '2025-08-01' }
        $r = Invoke-HbSeat -Shape 'nonGuestDormantAdminHold' -Skus @('SPE_E3') -Override $ni
        $base = @(Get-HbRecs $r.Recs 'DORMANT')
        $base.Count | Should -Be 1
        $base[0].Savings | Should -Be ([decimal]0)
        $base[0].Tier | Should -Be 2
        $base[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
        @(Get-HbRecs $r.Recs 'DORMANT_ADMIN').Count | Should -Be 0 -Because 'this admin takes the base card, not the money path'
        $money = Invoke-HbSeat -Shape 'nonGuestDormantAdminHold' -Skus @('SPE_E3')
        (Test-HbStamped @(Get-HbBooked $money.Recs 'DORMANT_ADMIN')[0]) | Should -BeTrue
    }

    It '135''s dormant arm books and is stamped on a hold; beside the stamped DORMANT it nets to 0 and carries no stamp' {
        # Alone, with no earlier card, the dormant arm books the whole licence and stamps. Through every scenario the dormancy
        # removal (stamped, Tier 1, the whole licence) comes first and 135 counts nothing further, so it books 0 and stamps nothing.
        $alone = @(Invoke-Hb135 -Shape 'exForwardDormantHold' -Skus @('SPE_E3'))
        $alone.Count | Should -Be 1
        [string]$alone[0].Text | Should -BeLike '*with no interactive sign-in*'
        $alone[0].Savings | Should -BeGreaterThan 0
        (Test-HbStamped $alone[0]) | Should -BeTrue
        $r = Invoke-HbSeat -Shape 'exForwardDormantHold' -Skus @('SPE_E3')
        $dormant = @(Get-HbBooked $r.Recs 'DORMANT')
        $dormant.Count | Should -Be 1
        (Test-HbStamped $dormant[0]) | Should -BeTrue
        $fwd = @(Get-HbRecs $r.Recs 'FORWARDING_MAILBOX')
        $fwd.Count | Should -Be 1
        $fwd[0].Savings | Should -Be ([decimal]0)
        [string]$fwd[0].Text | Should -BeLike '*so nothing further is counted here*'
        $fwd[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse -Because 'a card netted to 0 books nothing'
    }

    It '135''s low-mail arm alone books the whole licence and stamps; an internal forward books 0 and does not' {
        $alone = @(Invoke-Hb135 -Shape 'exForwardEmailOnlyHoldInbound' -Skus @('SPE_E3'))
        $alone.Count | Should -Be 1
        $alone[0].Savings | Should -Be (476.04d)
        (Test-HbStamped $alone[0]) | Should -BeTrue
        $internal = @(Invoke-Hb135 -Shape 'exForwardEmailOnlyHoldInbound' -Skus @('SPE_E3') -Override @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' })
        $internal.Count | Should -Be 1
        $internal[0].Savings | Should -Be ([decimal]0)
        (Test-HbStamped $internal[0]) | Should -BeFalse
    }
}

Describe 'The cards that stay actionable under the hold book beside the stamped removal -- grid seats through every scenario' {
    It '<Card> books beside the stamped <Claim> on <HoldShape>, stands down on the seat without the hold, and the row is the licence once' -ForEach $script:hbChainDormancy {
        $traits = if ($HoldShape) { Get-HbTraits $HoldShape } else { $HoldTraits }
        $hold = Invoke-HbSeat -Traits $traits -Skus $Stack -Pstn:$Pstn
        $removal = @(Get-HbBooked $hold.Recs $Claim)
        $removal.Count | Should -Be 1 -Because 'the seat has to put the stamped removal forward for this to prove anything'
        (Test-HbStamped $removal[0]) | Should -BeTrue
        $removal[0].Confidence | Should -Be 'Review'
        @(Get-HbBooked $hold.Recs $Card).Count | Should -BeGreaterThan 0 -Because "$Card stays actionable under the hold"
        $twin = Invoke-HbSeat -Traits (Remove-HbHold $traits) -Skus $Stack -Pstn:$Pstn
        @(Get-HbBooked $twin.Recs $Claim).Count | Should -Be 1
        (Test-HbStamped @(Get-HbBooked $twin.Recs $Claim)[0]) | Should -BeFalse
        @(Get-HbBooked $twin.Recs $Card).Count | Should -Be 0 -Because "without the hold the removal is an ordinary claim and $Card stands down beside it (the control)"
        (Get-HbRowSavings $hold.Row) | Should -Be $hold.Annual -Because 'the Tier-1 removal replaces the row sum: the licence once'
        (Get-HbRowSavings $hold.Row) | Should -Be (Get-HbRowSavings $twin.Row) -Because 'no row total moves'
    }

    # The ruling's own example. The hold-waiting 030 / 040 removal stamps the whole paid stack as claimed, and 210 nets claimed licences
    # out of its own figure: the stack is not a claim for a hold-safe card, so the standalone Archiving add-on (31.20 a year) is
    # reclaimed beside the Exchange Online Plan 2 that keeps the archive and the hold entitlement, and the row stays at the licence cost.
    It 'the ruling''s own example: 210 REDUNDANT_ARCHIVE books EUR 31.20 at High beside the stamped <Claim> on <HoldShape>, and the row is the licence once' -ForEach @(
        @{ Claim = 'DORMANT';         HoldShape = 'nonGuestDormantHold' }
        @{ Claim = 'DORMANT_ADMIN';   HoldShape = 'nonGuestDormantAdminHold' }
        @{ Claim = 'NEVER_SIGNED_IN'; HoldShape = 'nonGuestNeverHold' }
    ) {
        $hold = Invoke-HbSeat -Traits (Get-HbTraits $HoldShape) -Skus @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE')
        $removal = @(Get-HbBooked $hold.Recs $Claim)
        $removal.Count | Should -Be 1
        (Test-HbStamped $removal[0]) | Should -BeTrue
        $card = @(Get-HbBooked $hold.Recs 'REDUNDANT_ARCHIVE')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be (31.2d)
        $card[0].Confidence | Should -Be 'High'
        (Get-HbRowSavings $hold.Row) | Should -Be $hold.Annual -Because 'the Tier-1 removal replaces the row sum: the licence once'
    }

    It '<Card> books beside the stamped conversion on the forward-only seat with the hold, stands down without it, and the row is the licence once' -ForEach $script:hbChainForward {
        $ov = if ($Override) { $Override } else { @{} }
        $traits = Get-HbTraits $Shape
        if (-not $GridHold) { $traits = @($traits) + 'hold' }
        $hold = Invoke-HbSeat -Traits $traits -Skus $Stack -Pstn:$Pstn -Override $ov
        $fwd = @(Get-HbBooked $hold.Recs 'FORWARDING_MAILBOX')
        $fwd.Count | Should -Be 1 -Because 'the seat has to put the conversion forward for this to prove anything'
        (Test-HbStamped $fwd[0]) | Should -BeTrue
        $fwd[0].Confidence | Should -Be 'Review'
        @(Get-HbBooked $hold.Recs $Card).Count | Should -BeGreaterThan 0 -Because "$Card stays actionable under the hold"
        $twin = Invoke-HbSeat -Traits (Remove-HbHold $traits) -Skus $Stack -Pstn:$Pstn -Override $ov
        @(Get-HbBooked $twin.Recs 'FORWARDING_MAILBOX').Count | Should -Be 1
        (Test-HbStamped @(Get-HbBooked $twin.Recs 'FORWARDING_MAILBOX')[0]) | Should -BeFalse
        @(Get-HbBooked $twin.Recs $Card).Count | Should -Be 0 -Because "without the hold the conversion is an ordinary claim and $Card stands down beside it (the control)"
        (Get-HbRowSavings $hold.Row) | Should -Be $hold.Annual -Because 'the conversion frees the whole licence, once'
        (Get-HbRowSavings $hold.Row) | Should -Be (Get-HbRowSavings $twin.Row) -Because 'no row total moves'
    }
}

Describe 'Every card that opted in reads the stamp -- the real Evaluate with hand-built earlier cards' {
    # The earlier card here is the removal as 030 and 040 leave it: its tag, its figure, its tier, the whole paid stack in
    # Metadata.FlaggedSkus and, on a confirmed hold, the stamp beside it. The stack is not a claim for a hold-safe card either
    # (Get-PriorClaimedSkus / Test-SkuClaimedByPrior -HoldSafe), so the card books what it books alone.
    It '<Label>: books alone, stands down beside an unstamped removal and stays live beside a hold-blocked one' -ForEach $script:hbFamily {
        $alone = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat)
        $alone.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the card has to book on this seat with nothing before it'
        $figure = ($alone | Measure-Object -Property Savings -Sum).Sum
        foreach ($claim in $script:hbClaimTags) {
            $plain = @{ $claim = @(New-HbPrior -Tag $claim -Tier 1 -Flagged $Seat.Skus) }
            $stamped = @{ $claim = @(New-HbPrior -Tag $claim -Tier 1 -Flagged $Seat.Skus -Stamped) }
            @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $plain).Count | Should -Be 0 -Because "an ordinary $claim removal is a claim against $Label"
            $beside = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $stamped)
            $beside.Count | Should -BeGreaterThan 0 -Because "a $claim removal that waits on the hold is no claim against $Label"
            ($beside | Measure-Object -Property Savings -Sum).Sum | Should -Be $figure -Because 'and the card books what it books alone'
        }
        if ($Fwd) {
            $plain = @{ 'FORWARDING_MAILBOX' = @(New-HbPrior -Tag 'FORWARDING_MAILBOX' -Tier 2) }
            $stamped = @{ 'FORWARDING_MAILBOX' = @(New-HbPrior -Tag 'FORWARDING_MAILBOX' -Tier 2 -Stamped) }
            @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $plain).Count | Should -Be 0 -Because "an ordinary Mail Contact conversion is a claim against $Label"
            $beside = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $stamped)
            $beside.Count | Should -BeGreaterThan 0 -Because "a conversion that waits on the hold is no claim against $Label"
            ($beside | Measure-Object -Property Savings -Sum).Sum | Should -Be $figure
        }
    }

    It 'the table covers every scenario file that passes -HoldSafe, and only those' -ForEach $script:hbFamilyCoverage {
        # $Files is the file numbers of the table's rows (handed over at discovery); the scenarios that opted in are read off
        # the sources: a CODE line that calls one of the claim helpers with -HoldSafe (a comment that merely names it does not count).
        $optedIn = [System.Collections.Generic.SortedSet[string]]::new()
        foreach ($file in (Get-ChildItem $script:hbScenarioDir -Filter '*.ps1')) {
            $hits = @(Get-Content $file.FullName | Where-Object {
                $_.TrimStart() -notlike '#*' -and $_ -match '\b(Test-FullCostRemovalClaimed|Test-AnyFullRemovalClaimed|Test-ForwardingReclaimBooked|Test-DormancyRemovalPresent)\b[^#]*-HoldSafe' })
            if ($hits.Count -gt 0) { [void]$optedIn.Add($file.BaseName.Substring(0, 3)) }
        }
        $optedIn.Count | Should -Be 25 -Because 'the ruling names 25 cards'
        ($Files -join ' ') | Should -Be (@($optedIn) -join ' ') -Because 'a scenario that opts in needs a row in the table above (and a card outside it must not carry the switch)'
        foreach ($definitionTag in $Defs) { @($script:hbScenarios | Where-Object { $_.Tag -eq $definitionTag }).Count | Should -Be 1 -Because "$definitionTag must be exactly one scenario definition" }
    }

    # The whole-stack Metadata.FlaggedSkus that a hold-waiting 030 / 040 removal stamps beside the hold stamp is not a claim for a
    # hold-safe card either. 185 and 210 net the licences an earlier card CLAIMED out of their own figure (Get-PriorClaimedSkus), so
    # they are the two cards that book what they book alone beside a stamped dormancy removal only because of -HoldSafe there;
    # beside the same removal unstamped they are withdrawn altogether.
    It 'NETTING: <Label> books what it books alone beside a stamped dormancy removal that carries the whole-stack FlaggedSkus' -ForEach @(
        @{ Label = '185 BUNDLE';            Def = 'BUNDLE';        Tags = @('BUNDLE');            Seat = @{ Traits = @('dormant'); Skus = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB') } }
        @{ Label = '210 REDUNDANT_ARCHIVE'; Def = 'ARCHIVE_WASTE'; Tags = @('REDUNDANT_ARCHIVE'); Seat = @{ Traits = @('dormant'); Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON') } }
    ) {
        $alone = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat)
        $alone.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the card books on this seat with nothing before it'
        $figure = ($alone | Measure-Object -Property Savings -Sum).Sum
        $stamped = @{ 'DORMANT' = @(New-HbPrior -Tag 'DORMANT' -Tier 1 -Stamped -Flagged $Seat.Skus) }
        $beside = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $stamped)
        $beside.Count | Should -Be $alone.Count
        ($beside | Measure-Object -Property Savings -Sum).Sum | Should -Be $figure -Because 'its own SKU netting does not read the stack of a removal that waits on the hold'
        $beside[0].Confidence | Should -Be $alone[0].Confidence
        $unstamped = @{ 'DORMANT' = @(New-HbPrior -Tag 'DORMANT' -Tier 1 -Flagged $Seat.Skus) }
        @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $unstamped -IncludeUnbooked).Count | Should -Be 0 -Because 'an ordinary removal withdraws the card altogether'
    }

    # Only the stamped rec drops out: an UNSTAMPED claim beside the stamped removal holds the card down exactly as it does without the
    # stamped removal (185 nets the claimed stack member out of its figure, 210 stands down on a claim of its own add-on), and that
    # outcome differs from the card alone, so the claim is not a no-op.
    It 'NETTING: an unstamped claim on <Label>''s own licence beside the stamped removal holds it down exactly as without the stamped removal' -ForEach @(
        @{ Label = '185 BUNDLE';            Def = 'BUNDLE';        Tags = @('BUNDLE');            OtherTag = 'DUPLICATE'; OtherSku = 'EMS';                 Seat = @{ Traits = @('dormant'); Skus = @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB') } }
        @{ Label = '210 REDUNDANT_ARCHIVE'; Def = 'ARCHIVE_WASTE'; Tags = @('REDUNDANT_ARCHIVE'); OtherTag = 'DUPLICATE'; OtherSku = 'EXCHANGEARCHIVE_ADDON'; Seat = @{ Traits = @('dormant'); Skus = @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON') } }
    ) {
        $other = @{ $OtherTag = @(New-HbPrior -Tag $OtherTag -Tier 2 -Flagged @($OtherSku)) }
        $stampedAndOther = @{ 'DORMANT' = @(New-HbPrior -Tag 'DORMANT' -Tier 1 -Stamped -Flagged $Seat.Skus); $OtherTag = $other[$OtherTag] }
        $alone = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat)
        $withoutRemoval = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $other -IncludeUnbooked)
        $withRemoval = @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $Seat -Prior $stampedAndOther -IncludeUnbooked)
        $withRemoval.Count | Should -Be $withoutRemoval.Count
        [decimal]($withRemoval | Measure-Object -Property Savings -Sum).Sum | Should -Be ([decimal]($withoutRemoval | Measure-Object -Property Savings -Sum).Sum)
        $figureAlone = [decimal]($alone | Measure-Object -Property Savings -Sum).Sum
        $figureWith = [decimal]($withRemoval | Measure-Object -Property Savings -Sum).Sum
        (($withRemoval.Count -ne $alone.Count) -or ($figureWith -ne $figureAlone)) | Should -BeTrue -Because 'non-vacuity: the unstamped claim changes the card, so holding it down is a real outcome'
    }

    # THE ONE DOCUMENTED EXCEPTION to the closed class: 210's measured-empty-archive route (OVER_LICENSED_ARCHIVE, a Plan 1 mailbox
    # that holds the Archiving add-on). Its remedy removes the add-on that authorises the hold on a Plan 1-tier mailbox, so it is NOT
    # hold-safe and keeps the bare Get-PriorClaimedSkus, which reads a hold-waiting removal's stack as a claim: the card stays
    # withdrawn beside it. (Measured on this seat: with -HoldSafe there the retained Plan 1 would count, the route would turn eligible
    # and the card would reappear at Savings 0 with the hold caution beside the stamped removal -- mutant HB-24. Since fix round 1 the
    # whole Plan 1 branch also stands down at its entry, so the bare read is belt-and-braces; the next two Its pin the entry.)
    It 'EXCEPTION: 210 OVER_LICENSED_ARCHIVE (the Plan 1 empty-archive route) stays withdrawn beside a stamped removal, and alone on the same hold seat it shows its caution' {
        $archiveState = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = [decimal]0; MailboxHasArchive = 'True'; AutoExpandingArchive = $false; MailboxSizeMB = [decimal]100 }
        $seat = @{ Traits = @('dormant', 'hold'); Skus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'); Override = $archiveState }
        $alone = @(Get-HbCard -Def 'ARCHIVE_WASTE' -Tags @('OVER_LICENSED_ARCHIVE') -SeatArgs $seat -IncludeUnbooked)
        $alone.Count | Should -Be 1 -Because 'non-vacuity: on the hold seat with nothing before it the route shows its caution card'
        $alone[0].Savings | Should -Be ([decimal]0)
        $stamped = @{ 'DORMANT' = @(New-HbPrior -Tag 'DORMANT' -Tier 1 -Stamped -Flagged $seat.Skus) }
        @(Get-HbCard -Def 'ARCHIVE_WASTE' -Tags @('OVER_LICENSED_ARCHIVE') -SeatArgs $seat -Prior $stamped -IncludeUnbooked).Count | Should -Be 0 -Because 'a card whose remedy drops the hold entitlement must not be revived by the release'
    }

    # FIX ROUND 1, F2. The two top gates of 210 read a removal that waits on a hold as no claim (-HoldSafe), because its
    # REDUNDANT_ARCHIVE route is hold-safe. The Plan 1 branch is not -- its remedy drops the add-on that maintains the hold -- and its
    # archive-ABSENT route reads no prior claim of its own, so without the entry gate (the DEFAULT readings of Test-AnyFullRemovalClaimed
    # and Test-ForwardingReclaimBooked) the card reappeared at Savings 0 beside every hold-stamped producer. The seat is the reviewer's:
    # the hold shape's traits plus confirmed-absent archive facts and Exchange rows, an Office 365 E1 with the Archiving add-on,
    # a 5,000 MB mailbox. The control without the hold has the unstamped removal alone, as on master.
    It 'EXCEPTION (the archive-absent route): 210 OVER_LICENSED_ARCHIVE is absent beside the stamped <Claim> on <Shape>, and the same seat without the hold has the unstamped removal alone' -ForEach @(
        @{ Claim = 'DORMANT';            Shape = 'nonGuestDormantHold' }
        @{ Claim = 'DORMANT_ADMIN';      Shape = 'nonGuestDormantAdminHold' }
        @{ Claim = 'NEVER_SIGNED_IN';    Shape = 'nonGuestNeverHold' }
        @{ Claim = 'FORWARDING_MAILBOX'; Shape = 'exForwardEmailOnlyHoldInbound' }
    ) {
        $skus = @('STANDARDPACK', 'EXCHANGEARCHIVE_ADDON')
        $absent = @{ MailboxSizeMB = [decimal]5000 }
        $traits = @((Get-HbTraits $Shape) + 'exchangeRows' + 'archiveConfirmedAbsent' | Select-Object -Unique)
        $hold = Invoke-HbSeat -Traits $traits -Skus $skus -Override $absent
        $removal = @(Get-HbBooked $hold.Recs $Claim)
        $removal.Count | Should -Be 1 -Because 'non-vacuity: the seat has to put the stamped removal forward for this to prove anything'
        (Test-HbStamped $removal[0]) | Should -BeTrue
        @(Get-HbRecs $hold.Recs 'OVER_LICENSED_ARCHIVE').Count | Should -Be 0 -Because 'the Plan 1 routes drop the add-on that maintains the hold: a removal that waits on the hold stands the branch down, as before the ruling'
        (Get-HbRowSavings $hold.Row) | Should -Be $hold.Annual -Because 'the removal is the row: the licence once'
        $twin = Invoke-HbSeat -Traits (Remove-HbHold $traits) -Skus $skus -Override $absent
        $plain = @(Get-HbBooked $twin.Recs $Claim)
        $plain.Count | Should -Be 1
        (Test-HbStamped $plain[0]) | Should -BeFalse
        @(Get-HbRecs $twin.Recs 'OVER_LICENSED_ARCHIVE').Count | Should -Be 0 -Because 'the control: an ordinary removal stands the card down, as on master'
        (Get-HbRowSavings $twin.Row) | Should -Be (Get-HbRowSavings $hold.Row) -Because 'no row total moves'
    }

    # The control that makes the absences above mean something: the same facts on an ACTIVE mailbox, where nothing claims the seat,
    # reach the archive-absent route. With the hold it shows its caution (Savings 0, Review); without it, the ordinary reclaim.
    It 'CONTROL (the archive-absent route is reachable): on an active mailbox with the hold 210 OVER_LICENSED_ARCHIVE shows its caution alone, and without the hold it books the add-on' {
        $skus = @('STANDARDPACK', 'EXCHANGEARCHIVE_ADDON')
        $absent = @{ MailboxSizeMB = [decimal]5000 }
        $traits = @('active', 'hold', 'exchangeRows', 'archiveConfirmedAbsent')
        $hold = Invoke-HbSeat -Traits $traits -Skus $skus -Override $absent
        $card = @(Get-HbRecs $hold.Recs 'OVER_LICENSED_ARCHIVE')
        $card.Count | Should -Be 1 -Because 'nothing before it: the route shows its hold caution'
        $card[0].Savings | Should -Be ([decimal]0)
        $card[0].Confidence | Should -Be 'Review'
        $free = Invoke-HbSeat -Traits (Remove-HbHold $traits) -Skus $skus -Override $absent
        $booked = @(Get-HbBooked $free.Recs 'OVER_LICENSED_ARCHIVE')
        $booked.Count | Should -Be 1 -Because 'without the hold the same facts book the add-on'
        $booked[0].Savings | Should -Be (31.2d)
    }

    # FIX ROUND 2. 195 opted in for its two Business-family branches (BIZ_PREMIUM_INVERSION, FRANKENSTEIN_BUNDLE), which keep the Exchange plan.
    # Its F-series branch (FRANKENSTEIN_FRONTLINE) folds the stack into E3 or Business Premium and so replaces the Kiosk or calendar-only
    # mailbox plan: it is not hold-safe, reads the DEFAULT readings of both claim predicates and stands down beside a removal that waits on the
    # hold. (Both -HoldSafe early returns sit before the branch choice, so the card came back at Savings 0 beside every stamped producer.) The
    # card books 0, so it is read off the recs of the whole scenario set. The second stack fires both arms alone, which makes the control
    # discriminate per BRANCH: beside the stamped removal the F-series card is gone and the Business-family card stays.
    It 'F-SERIES (<Name>): 195 FRANKENSTEIN_FRONTLINE is absent beside the stamped removal on <Hold>, BIZ_PREMIUM_INVERSION stays where it fires, and the twin without the hold has the unstamped removal alone' -ForEach $script:hbShapeProducers {
        foreach ($stack in $script:hbFStacks) {
            $seatArgs = @{ Shape = $Hold; Skus = $stack.Skus; Family = 'Business'; TenantOverride = $script:hbFTenant }
            $alone = @(Get-HbCard -Def 'FRANKENSTEIN' -Tags @('FRANKENSTEIN_FRONTLINE', 'BIZ_PREMIUM_INVERSION') -SeatArgs $seatArgs -IncludeUnbooked)
            @($alone | Where-Object { $_.Tag -eq 'FRANKENSTEIN_FRONTLINE' }).Count | Should -Be 1 -Because "non-vacuity: the F-series card fires alone on $($stack.Name) with nothing before it"
            @($alone | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_INVERSION' }).Count | Should -Be ([int]$stack.BizCard) -Because "non-vacuity: the Business-family card fires alone on $($stack.Name) exactly where the stack has it"
            $heldRun = Invoke-HbSeat -Shape $Hold -Skus $stack.Skus -Family 'Business' -TenantOverride $script:hbFTenant
            $removal = @(Get-HbBooked $heldRun.Recs $Tag)
            $removal.Count | Should -Be 1 -Because 'non-vacuity: the seat has to put the stamped removal forward for this to prove anything'
            (Test-HbStamped $removal[0]) | Should -BeTrue
            @(Get-HbRecs $heldRun.Recs 'FRANKENSTEIN_FRONTLINE').Count | Should -Be 0 -Because "the F-series arm moves $($stack.Name) onto a plan that replaces the Kiosk or calendar-only mailbox plan: a removal that waits on the hold stands it down, as before the ruling"
            @(Get-HbBooked $heldRun.Recs 'BIZ_PREMIUM_INVERSION').Count | Should -Be ([int]$stack.BizCard) -Because 'the Business-family arm keeps the Exchange plan: beside the stamped removal it books where it fires alone'
            (Get-HbRowSavings $heldRun.Row) | Should -Be $heldRun.Annual -Because 'the removal is the row: the licence once'
            $twinRun = Invoke-HbSeat -Shape $Twin -Skus $stack.Skus -Family 'Business' -TenantOverride $script:hbFTenant
            @(Get-HbRecs $twinRun.Recs 'FRANKENSTEIN_FRONTLINE').Count | Should -Be 0 -Because 'the control: an ordinary removal stands the card down, as on master'
            @(Get-HbRecs $twinRun.Recs 'BIZ_PREMIUM_INVERSION').Count | Should -Be 0 -Because 'and the whole scenario with it'
            (Get-HbRowSavings $twinRun.Row) | Should -Be (Get-HbRowSavings $heldRun.Row) -Because 'no row total moves'
        }
    }

    # The same, with the earlier cards handed over by hand: every kind of removal the producers stamp (AUTOMATION_ACCOUNT included, which the
    # grid shapes above do not reach), and the Mail Contact conversion. An unstamped one stands the whole scenario down.
    It 'F-SERIES, hand-built earlier cards: 195 FRANKENSTEIN_FRONTLINE is absent beside a stamped <Claim> as beside an unstamped one, and BIZ_PREMIUM_INVERSION stays beside the stamped one only' -ForEach @(
        @{ Claim = 'DORMANT';            Tier = 1 }
        @{ Claim = 'DORMANT_ADMIN';      Tier = 1 }
        @{ Claim = 'AUTOMATION_ACCOUNT'; Tier = 1 }
        @{ Claim = 'NEVER_SIGNED_IN';    Tier = 1 }
        @{ Claim = 'FORWARDING_MAILBOX'; Tier = 2 }
    ) {
        $seatArgs = @{ Traits = @('active'); Skus = $script:hbFStacks[1].Skus; Family = 'Business'; TenantOverride = $script:hbFTenant }
        $cardTags = @('FRANKENSTEIN_FRONTLINE', 'BIZ_PREMIUM_INVERSION')
        $alone = @(Get-HbCard -Def 'FRANKENSTEIN' -Tags $cardTags -SeatArgs $seatArgs -IncludeUnbooked)
        (($alone | ForEach-Object { $_.Tag } | Sort-Object) -join ' ') | Should -Be 'BIZ_PREMIUM_INVERSION FRANKENSTEIN_FRONTLINE' -Because 'non-vacuity: both arms fire on the seat with nothing before it'
        $plain = @{ $Claim = @(New-HbPrior -Tag $Claim -Tier $Tier) }
        $stamped = @{ $Claim = @(New-HbPrior -Tag $Claim -Tier $Tier -Stamped) }
        @(Get-HbCard -Def 'FRANKENSTEIN' -Tags $cardTags -SeatArgs $seatArgs -Prior $plain -IncludeUnbooked).Count | Should -Be 0 -Because "an ordinary $Claim is a claim against the whole scenario"
        $beside = @(Get-HbCard -Def 'FRANKENSTEIN' -Tags $cardTags -SeatArgs $seatArgs -Prior $stamped -IncludeUnbooked)
        (($beside | ForEach-Object { $_.Tag }) -join ' ') | Should -Be 'BIZ_PREMIUM_INVERSION' -Because "a $Claim that waits on the hold is no claim against the Business-family arm, and still a claim against the F-series arm"
    }

    # The control that makes the absences above mean something: on an active member nothing claims the seat, so the F-series card shows
    # (Savings 0, Tier 2) -- beside the Business-family card on the stack that has one.
    It 'CONTROL (the F-series arm is reachable): on an active member 195 FRANKENSTEIN_FRONTLINE shows at Savings 0, beside BIZ_PREMIUM_INVERSION where the stack has it' {
        foreach ($stack in $script:hbFStacks) {
            $r = Invoke-HbSeat -Shape 'nonGuestActive' -Skus $stack.Skus -Family 'Business' -TenantOverride $script:hbFTenant
            $card = @(Get-HbRecs $r.Recs 'FRANKENSTEIN_FRONTLINE')
            $card.Count | Should -Be 1 -Because "nothing before it: the F-series arm shows on $($stack.Name)"
            $card[0].Savings | Should -Be ([decimal]0)
            $card[0].Tier | Should -Be 2
            @(Get-HbBooked $r.Recs 'BIZ_PREMIUM_INVERSION').Count | Should -Be ([int]$stack.BizCard) -Because "the Business-family arm books beside it exactly where $($stack.Name) has one"
        }
    }

    # The closed class, read off the sources with the PowerShell parser (a comment that merely names a helper is not a call, and a
    # call that continues over a backtick line is one command): every CALL of Get-PriorClaimedSkus or Test-SkuClaimedByPrior in a
    # file that passes -HoldSafe to a claim helper or to Test-DormancyRemovalPresent carries -HoldSafe too -- bar the one exception
    # above -- and no file outside the 25 passes it to them.
    It 'CLOSED CLASS: every call of Get-PriorClaimedSkus / Test-SkuClaimedByPrior in a file that opted in carries -HoldSafe (one documented exception), and no other file passes it to them' {
        $claimHelpers = @('Test-FullCostRemovalClaimed', 'Test-AnyFullRemovalClaimed', 'Test-ForwardingReclaimBooked', 'Test-DormancyRemovalPresent')
        $nettingHelpers = @('Get-PriorClaimedSkus', 'Test-SkuClaimedByPrior')
        $optedIn = [System.Collections.Generic.SortedSet[string]]::new()
        $calls = [System.Collections.Generic.List[object]]::new()
        foreach ($file in (Get-ChildItem $script:hbScenarioDir -Filter '*.ps1')) {
            $parseErrors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$parseErrors)
            @($parseErrors).Count | Should -Be 0 -Because "$($file.Name) must parse for the scan to mean anything"
            $fileKey = $file.BaseName.Substring(0, 3)
            $commandNodes = $ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] }, $true)
            foreach ($command in $commandNodes) {
                $commandName = $command.GetCommandName()
                if (-not $commandName) { continue }
                $passesSwitch = @($command.CommandElements | Where-Object {
                    $_ -is [System.Management.Automation.Language.CommandParameterAst] -and $_.ParameterName -eq 'HoldSafe' }).Count -gt 0
                if ($commandName -in $claimHelpers -and $passesSwitch) { [void]$optedIn.Add($fileKey) }
                if ($commandName -in $nettingHelpers) {
                    $statement = $command.Parent
                    while ($statement -and $statement -isnot [System.Management.Automation.Language.AssignmentStatementAst]) { $statement = $statement.Parent }
                    $target = if ($statement) { $statement.Left.Extent.Text } else { '' }
                    $calls.Add([pscustomobject]@{ File = $fileKey; Name = $commandName; HoldSafe = $passesSwitch; Target = $target })
                }
            }
        }
        $optedIn.Count | Should -Be 25 -Because 'the ruling names 25 cards'
        $inClass = @($calls | Where-Object { $_.File -in $optedIn })
        $outside = @($calls | Where-Object { $_.File -notin $optedIn })
        @($inClass | Where-Object { $_.Name -eq 'Get-PriorClaimedSkus' }).Count | Should -Be 5 -Because 'non-vacuity: 185 (two calls: the stack netting, and since audit finding 35 the Teams Rooms licence an earlier card already claims), 210 (two) and 178 (one: the licences that stay under a held-back Premium Per User add-on) are the cards that net claimed SKUs out of their own figure'
        @($inClass | Where-Object { $_.Name -eq 'Test-SkuClaimedByPrior' }).Count | Should -BeGreaterThan 20 -Because 'non-vacuity: the single-claimant defers are the bulk of the class'
        $bare = @($inClass | Where-Object { -not $_.HoldSafe } | ForEach-Object { "$($_.File) $($_.Name) -> $($_.Target)" })
        ($bare -join '; ') | Should -Be '210 Get-PriorClaimedSkus -> $emptyPriorClaimed210' -Because 'every call in an opted-in file passes -HoldSafe except 210''s Plan 1 empty-archive route (its remedy is not hold-safe)'
        @($outside | Where-Object { $_.HoldSafe }).Count | Should -Be 0 -Because 'a card outside the 25 must keep the default: a stamped removal is a claim against it'
    }
}

Describe 'The class boundary: a card that changes the mailbox plan or drops an archive add-on did NOT opt in and still stands down' {
    # These five book on the hold seat ALONE (the first It pins that), so nothing but the claim gate stands them down beside a
    # stamped removal -- which is what makes them real controls. The rest of the cards outside the ruling are held down by
    # their own handling of a litigation hold, read in the source and measured on the hold seat alone:
    #   255 E3_TO_E1 and 275 EXO_SHELFWARE return on ctx.IsLitigationHold before they read a prior; 205 EXO_KIOSK,
    #   260 BIZ_PREMIUM_WASTE, 265 F3_TO_F1 and 080/081 (the Frontline downgrades) book nothing alone on the hold seat either.
    It '<Label> books alone on the hold seat' -ForEach $script:hbBoundary {
        $seatArgs = $Seat.Clone(); if ($seatArgs.ContainsKey('Shape')) { $seatArgs.Traits = @((Get-HbTraits $seatArgs.Shape) + 'hold'); $seatArgs.Remove('Shape') } else { $seatArgs.Traits = @($seatArgs.Traits) + 'hold' }
        @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $seatArgs).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: otherwise the controls below prove nothing'
    }

    It '<Label> stands down beside a stamped removal of every kind' -ForEach $script:hbBoundary {
        $seatArgs = $Seat.Clone(); if ($seatArgs.ContainsKey('Shape')) { $seatArgs.Traits = @((Get-HbTraits $seatArgs.Shape) + 'hold'); $seatArgs.Remove('Shape') } else { $seatArgs.Traits = @($seatArgs.Traits) + 'hold' }
        foreach ($claim in $script:hbClaimTags) {
            @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $seatArgs -Prior @{ $claim = @(New-HbPrior -Tag $claim -Tier 1 -Stamped) }).Count | Should -Be 0 -Because "$Label did not opt in, so a stamped $claim is a claim against it"
        }
        @(Get-HbCard -Def $Def -Tags $Tags -SeatArgs $seatArgs -Prior @{ 'FORWARDING_MAILBOX' = @(New-HbPrior -Tag 'FORWARDING_MAILBOX' -Tier 2 -Stamped) }).Count | Should -Be 0 -Because "and so is a stamped conversion"
    }

    It 'through every scenario: the stamped DORMANT stands 190, 255, 275 and 278 down, and the row is the licence once' -ForEach @(
        @{ Card = 'E1_TO_BASIC';         Stack = @('STANDARDPACK');                       Family = 'Business' }
        @{ Card = 'APPS_ARBITRAGE';      Stack = @('OFFICESUBSCRIPTION');                 Family = 'Business' }
        @{ Card = 'BUNDLE_OPPORTUNITY';  Stack = @('EXCHANGESTANDARD', 'O365_BUSINESS');  Family = 'Business' }
        @{ Card = 'E3_TO_E1';            Stack = @('SPE_E3');                             Family = 'Enterprise' }
        @{ Card = 'EXO_SHELFWARE';       Stack = @('EXCHANGESTANDARD');                   Family = 'Enterprise' }
    ) {
        $hold = Invoke-HbSeat -Shape 'nonGuestDormantHold' -Skus $Stack -Family $Family
        $removal = @(Get-HbBooked $hold.Recs 'DORMANT')
        $removal.Count | Should -Be 1
        (Test-HbStamped $removal[0]) | Should -BeTrue -Because 'the seat has to carry the stamped removal for this to prove anything'
        @(Get-HbBooked $hold.Recs $Card).Count | Should -Be 0 -Because "$Card changes the mailbox plan or drops an archive add-on: not hold-safe"
        (Get-HbRowSavings $hold.Row) | Should -Be $hold.Annual
    }

    It '255 and 275 are held down by their own litigation-hold exit: alone on the hold seat they book nothing, on its twin they book' {
        $seat255 = @{ Shape = 'nonGuestDormantHold'; Skus = @('SPE_E3') }
        $twin255 = @{ Shape = 'nonGuestDormant'; Skus = @('SPE_E3') }
        @(Get-HbCard -Def 'E3_TO_E1' -Tags @('E3_TO_E1') -SeatArgs $seat255).Count | Should -Be 0
        @(Get-HbCard -Def 'E3_TO_E1' -Tags @('E3_TO_E1') -SeatArgs $twin255).Count | Should -BeGreaterThan 0
        $seat275 = @{ Shape = 'nonGuestDormantHold'; Skus = @('EXCHANGESTANDARD') }
        $twin275 = @{ Shape = 'nonGuestDormant'; Skus = @('EXCHANGESTANDARD') }
        @(Get-HbCard -Def 'EXO_SHELFWARE' -Tags @('EXO_SHELFWARE') -SeatArgs $seat275).Count | Should -Be 0
        @(Get-HbCard -Def 'EXO_SHELFWARE' -Tags @('EXO_SHELFWARE') -SeatArgs $twin275).Count | Should -BeGreaterThan 0
    }
}

Describe 'Card 030 at EUR 0 for an account in use keeps the account, so the smaller savings book beside it -- through every scenario' {
    # Before this change ten cards stood down on the card's tag alone, although it books nothing and keeps every licence.
    BeforeAll {
        function script:Get-HbInUseCard {
            param($Run)
            $card = @(Get-HbRecs $Run.Recs 'NEVER_SIGNED_IN')
            $card.Count | Should -Be 1 -Because 'the seat has to carry card 030 for this to prove anything'
            [decimal]$card[0].Savings | Should -Be 0
            $card[0].Tier | Should -Be 2 -Because 'a Tier-1 zero is filled with the whole annual cost by the row builder'
            $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
            return $card[0]
        }
    }

    It '<Reason>: the Teams-free suite books 93.48 on Office 365 E3, and with the Entra ID step 71.64 on Microsoft 365 E3 + Entra ID P2' -ForEach $script:hbInUse {
        $o365 = Invoke-HbSeat @Seat -Skus @('ENTERPRISEPACK')
        (Get-HbInUseCard $o365).Metadata['AccountInUse'] | Should -BeTrue
        (Get-HbTagSum $o365.Recs 'TEAMS_UNBUNDLING') | Should -Be 93.48d
        (Get-HbRowSavings $o365.Row) | Should -Be 93.48d

        $m365 = Invoke-HbSeat @Seat -Skus @('SPE_E3', 'AAD_PREMIUM_P2')
        (Get-HbInUseCard $m365).Metadata['AccountInUse'] | Should -BeTrue
        (Get-HbTagSum $m365.Recs 'TEAMS_UNBUNDLING') | Should -Be 38.88d
        (Get-HbTagSum $m365.Recs 'ENTRA_P2_DOWNGRADE') | Should -Be 32.76d
        (Get-HbRowSavings $m365.Row) | Should -Be 71.64d
    }

    It 'the marker is not the hold stamp: an account in use carries HoldBlocked neither with nor without a litigation hold' {
        foreach ($traits in @('never', 'fwdOneSend'), @('never', 'hold', 'fwdOneSend')) {
            (Test-HbStamped (Get-HbInUseCard (Invoke-HbSeat -Traits $traits -Skus @('ENTERPRISEPACK')))) | Should -BeFalse
        }
    }

    It 'Teams use: no Teams-free move, the Entra ID step books 32.76 and the E5 voice card 77.28 on a complete call log' {
        $m365 = Invoke-HbSeat -Traits @('never', 'teamsLowUse') -Skus @('SPE_E3', 'AAD_PREMIUM_P2')
        (Get-HbInUseCard $m365).Metadata['AccountInUse'] | Should -BeTrue
        @(Get-HbBooked $m365.Recs 'TEAMS_UNBUNDLING').Count | Should -Be 0
        (Get-HbRowSavings $m365.Row) | Should -Be 32.76d
        $e5 = Invoke-HbSeat -Traits @('never', 'teamsLowUse') -Skus @('SPE_E5') -Pstn
        (Get-HbTagSum $e5.Recs 'E5_VOICE') | Should -Be 77.28d
        (Get-HbRowSavings $e5.Row) | Should -Be 77.28d
    }

    It '<Card> books <Amount> beside it' -ForEach $script:hbInUseCards {
        $run = Invoke-HbSeat @Seat -Skus $Skus
        $null = Get-HbInUseCard $run
        (Get-HbTagSum $run.Recs $Card) | Should -Be $Amount
        # Exactly these tags book, and the row is their sum: a card that newly books beside them fails here.
        $booking = { param($Recs) (@($Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag } | Sort-Object -Unique)) -join ',' }
        (& $booking $run.Recs) | Should -Be ($Books -join ',')
        (Get-HbRowSavings $run.Row) | Should -Be $Row
        $without = Invoke-HbSeat @Seat -Skus $Skus -Without 'NEVER_SIGNED_IN'
        (& $booking $without.Recs) | Should -Be (@(@($Books) + @($OtherWithout030) | Where-Object { $_ } | Sort-Object -Unique) -join ',') -Because 'control: card 030 takes away only what changes the mailbox plan'
    }

    It '250 speaks beside it: Office 365 E5 with little Teams use and a complete call log gets the Audio Conferencing review' {
        $run = Invoke-HbSeat -Traits @('never', 'teamsLowUse') -Skus @('ENTERPRISEPREMIUM') -Pstn
        (Get-HbInUseCard $run).Metadata['AccountInUse'] | Should -BeTrue
        $card = @(Get-HbRecs $run.Recs 'AUDIO_CONF_SHELFWARE')
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0 -Because 'the edition without Audio Conferencing has the same price in the price list'
    }

    It 'a card that changes the mailbox plan still stands down: E3 to E1 and Office 365 E1 to Business Basic book only without 030' -ForEach @(
        @{ Card = 'E3_TO_E1';    Skus = @('SPE_E3');       Family = 'Enterprise' }
        @{ Card = 'E1_TO_BASIC'; Skus = @('STANDARDPACK'); Family = 'Business' }
    ) {
        $seat = @{ Traits = @('never', 'teamsLowUse'); Skus = $Skus; Family = $Family }
        $run = Invoke-HbSeat @seat
        (Get-HbInUseCard $run).Metadata['AccountInUse'] | Should -BeTrue
        @(Get-HbBooked $run.Recs $Card).Count | Should -Be 0
        @(Get-HbBooked (Invoke-HbSeat @seat -Without 'NEVER_SIGNED_IN').Recs $Card).Count | Should -Be 1 -Because 'control: only card 030 holds it down'
    }

    It '091 stays down beside it where the calendar <Why>: its card says the bundled mailbox has no use' -ForEach @(
        @{ Why = 'was used';          Seat = @{ Traits = @('never', 'calCreated') } }
        @{ Why = 'could not be read'; Seat = @{ Traits = @('never', 'calBlank'); Override = @{ UsesDesktop = $true; HasAnyActivity = $true } } }
    ) {
        $run = Invoke-HbSeat @Seat -Skus @('Microsoft_Teams_EEA_New')
        (Get-HbInUseCard $run).Metadata['AccountInUse'] | Should -BeTrue
        @(Get-HbRecs $run.Recs 'TEAMS_STANDALONE_SHELFWARE').Count | Should -Be 0
        (Get-HbRowSavings $run.Row) | Should -Be 0
    }

    It 'CONTROL (no use at all): the booked removal without a hold keeps the cards down, the one that waits on a hold does not' {
        $booked = Invoke-HbSeat -Traits @('never') -Skus @('ENTERPRISEPACK')
        $held = Invoke-HbSeat -Traits @('never', 'hold') -Skus @('ENTERPRISEPACK')
        foreach ($run in $booked, $held) {
            $card = @(Get-HbBooked $run.Recs 'NEVER_SIGNED_IN')
            $card.Count | Should -Be 1
            $card[0].Metadata.ContainsKey('AccountInUse') | Should -BeFalse -Because 'an account without use is a removal'
            (Get-HbRowSavings $run.Row) | Should -Be $run.Annual
        }
        @(Get-HbBooked $booked.Recs 'TEAMS_UNBUNDLING').Count | Should -Be 0
        @(Get-HbBooked $held.Recs 'TEAMS_UNBUNDLING').Count | Should -Be 1
    }
}

Describe 'Card 030 at EUR 0 stays in the way where the smaller saving would contradict it (owner decision 2026-12-30)' {
    It 'not marked, nothing books: <Why>' -ForEach $script:hbInUseKept {
        foreach ($stack in @('ENTERPRISEPACK'), @('SPE_E3', 'AAD_PREMIUM_P2')) {
            $run = Invoke-HbSeat @Seat -Skus $stack
            $card = @(Get-HbRecs $run.Recs 'NEVER_SIGNED_IN')
            $card.Count | Should -Be 1
            $card[0].Metadata.ContainsKey('AccountInUse') | Should -BeFalse
            ($card[0].Text -match 'Consider whether conversion to a shared mailbox') | Should -Be $Offer
            (Get-HbRowSavings $run.Row) | Should -Be 0
        }
        # The Entra ID step is the control on every row: whether 090 books beside recorded calls is that card's own question.
        $alone = Invoke-HbSeat @Seat -Skus @('SPE_E3', 'AAD_PREMIUM_P2') -Without 'NEVER_SIGNED_IN'
        (Get-HbTagSum $alone.Recs 'ENTRA_P2_DOWNGRADE') | Should -Be 32.76d -Because 'control: only card 030 holds it down'
    }

    It 'CONTROL: without card 030 the Teams-free suite would book 93.48 beside it: <Why>' -ForEach @($script:hbInUseKept | Where-Object { $_.Offer }) {
        (Get-HbTagSum (Invoke-HbSeat @Seat -Skus @('ENTERPRISEPACK') -Without 'NEVER_SIGNED_IN').Recs 'TEAMS_UNBUNDLING') | Should -Be 93.48d
    }

    It 'the onboarding window: the card is the onboarding watch, unmarked, and nothing books at 45 days; at 90 days it does' {
        $run = Invoke-HbSeat -Traits @('never', 'fwdOneSend') -Skus @('ENTERPRISEPACK') -Override @{ DaysSinceAccountCreated = 45 }
        $watch = @(Get-HbRecs $run.Recs 'ONBOARDING_WATCH')
        $watch.Count | Should -Be 1
        $watch[0].Metadata.ContainsKey('AccountInUse') | Should -BeFalse
        (Get-HbRowSavings $run.Row) | Should -Be 0
        (Get-HbRowSavings (Invoke-HbSeat -Traits @('never', 'fwdOneSend') -Skus @('ENTERPRISEPACK') -Override @{ DaysSinceAccountCreated = 90 }).Row) | Should -Be 93.48d
    }

    It 'recent Copilot use holds the card and takes the marker off it' {
        $run = Invoke-HbSeat -Traits @('never', 'fwdOneSend', 'copWord') -Skus @('ENTERPRISEPACK')
        $card = @(Get-HbRecs $run.Recs 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Metadata['CopilotUseHeld'] | Should -BeTrue
        $card[0].Metadata.ContainsKey('AccountInUse') | Should -BeFalse
        (Get-HbRowSavings $run.Row) | Should -Be 0
    }

    It 'an open telephone question holds the card and takes the marker off it: Office 365 E3 with Teams Phone, call log read, no calls' {
        $seat = @{ Traits = @('never', 'fwdOneSend'); Skus = @('ENTERPRISEPACK', 'MCOEV', 'AAD_PREMIUM_P2'); Pstn = $true }
        $run = Invoke-HbSeat @seat
        $card = @(Get-HbRecs $run.Recs 'NEVER_SIGNED_IN')
        $card.Count | Should -Be 1
        $card[0].Metadata.ContainsKey('TeamsPhoneBlockedSkus') | Should -BeTrue
        $card[0].Metadata.ContainsKey('AccountInUse') | Should -BeFalse
        @(Get-HbBooked $run.Recs 'ENTRA_P2_DOWNGRADE').Count | Should -Be 0
        @(Get-HbBooked (Invoke-HbSeat @seat -Without 'NEVER_SIGNED_IN').Recs 'ENTRA_P2_DOWNGRADE').Count | Should -Be 1 -Because 'control: only card 030 holds it down'
    }

    It 'a calling plan without a call log: calls cannot be ruled out, so the card is not marked; with a complete log and no calls it is' {
        $seat = @{ Traits = @('never', 'fwdOneSend'); Skus = @('ENTERPRISEPACK', 'MCOPSTN2') }
        $unread = @(Get-HbRecs (Invoke-HbSeat @seat).Recs 'NEVER_SIGNED_IN')
        $unread.Count | Should -Be 1
        $unread[0].Metadata.ContainsKey('AccountInUse') | Should -BeFalse
        $read = @(Get-HbRecs (Invoke-HbSeat @seat -Pstn).Recs 'NEVER_SIGNED_IN')
        $read.Count | Should -Be 1
        $read[0].Metadata['AccountInUse'] | Should -BeTrue
    }

    It 'the presence test reads the marker only under -HoldSafe, only at EUR 0, and only when every card under the tag has it' {
        $inUse = New-HbPrior -Tag 'NEVER_SIGNED_IN' -Savings 0 -Tier 2; $inUse.Metadata['AccountInUse'] = $true
        $plain = New-HbPrior -Tag 'NEVER_SIGNED_IN' -Savings 0 -Tier 2
        $books = New-HbPrior -Tag 'NEVER_SIGNED_IN' -Savings 100; $books.Metadata['AccountInUse'] = $true
        $off = New-HbPrior -Tag 'NEVER_SIGNED_IN' -Savings 0 -Tier 2; $off.Metadata['AccountInUse'] = $false
        Test-DormancyRemovalPresent @{ NEVER_SIGNED_IN = @($inUse) } -HoldSafe | Should -BeFalse
        Test-DormancyRemovalPresent @{ NEVER_SIGNED_IN = @($inUse) } | Should -BeTrue -Because 'a caller that did not opt in reads as before'
        Test-DormancyRemovalPresent @{ NEVER_SIGNED_IN = @($inUse, $plain) } -HoldSafe | Should -BeTrue
        Test-DormancyRemovalPresent @{ NEVER_SIGNED_IN = @($plain) } -HoldSafe | Should -BeTrue
        Test-DormancyRemovalPresent @{ NEVER_SIGNED_IN = @($off) } -HoldSafe | Should -BeTrue
        Test-DormancyRemovalPresent @{ NEVER_SIGNED_IN = @($books) } -HoldSafe | Should -BeTrue -Because 'a card that books the account away is a removal whatever it is marked'
    }
}
