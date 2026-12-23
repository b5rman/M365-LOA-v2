using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# PowerAppsReview.Tests.ps1 -- scenario 283-PowerAppsActivityReview.ps1, the Power Apps review card of the audit-log lane (PR 4): plan
# docs/superpowers/plans/2026-10-24-audit-log-collector-pr4-power-apps-review.md revision 2, owner decisions D1-D6 (ledger rows P4-D1 .. P4-D6, 2026-10-24), acceptance rows
# P4-R1 .. P4-R7 (P4-R8 is the lockstep tests' and P4-R9 the seat sweep's). The card points at a Power Apps Premium licence (POWERAPPS_PER_USER) held by an enabled, non-guest
# account that shows a MEASURED zero of the four Power Platform counts (canvas-app launches, flow authoring, Copilot Studio agent interactions, Copilot Studio agent authoring),
# and it BOOKS NOTHING: the collector reads no model-driven app use and no flow runs, so the figure is shown for comparison only (D1).
#
# Every case runs through the REAL code. A seat is built the way tools/SeatSweep.Worker.ps1 builds one: the grid's Base, the traits of tools/SeatSweep.Grid.psd1 (loaded with
# -SkipLimitCheck, PR #369) and the trait tenant data (the audit traits' _Tenant blocks, deep-copied for the seat), then STAMPED by the real Set-AuditLogContextFields. The card's
# Evaluate block is run directly where one gate or one earlier card is the question (an error inside it fails the test, where Invoke-Scenarios would swallow it as a skipped
# scenario) and through Invoke-Scenarios, with the scenario error total asserted, where the engine's ORDER or the real producers 030 / 040 / 050 / 130 / 135 matter.
#   * The trigger (P4-R2, P4-R7): the five clause states of the grid's audit traits on an active member holding SPE_E3 and Power Apps Premium -- only MeasuredZero fires -- plus the
#     measured-zero tenant carrying other profile entries (Copilot Studio agent authoring leaves it Positive; a Copilot Studio agent interaction leaves it Unread since 2026-10-25,
#     the Studio hold), each family confirmed alone, and the real confirmation list (Get-AuditLogConfirmedFamilies) threaded the way the orchestrator threads it.
#   * D4 (P4-R3): a Microsoft 365 Copilot interaction or an interaction with a Microsoft first-party agent does not stop the card (a person at work, not Power Apps use), and its lead
#     claims only the four counts it measured.
#   * The gates (P4-R1): each exclusion beside its firing control, the per app plan out (D2), the spelling read exactly (D3), admins NOT excluded (N3).
#   * The stand-downs (P4-R4): 280's presence list, Test-WholeAccountRouteBooked (no hold-safe reading) and a savings-aware prior claim on the licence, with hand-built earlier cards, and
#     the dormancy, no-activity, forward-only, legacy-protocol and hold-blocked legs through the real producers.
#   * The fields (P4-R5): Savings 0, Tier 2, Review, Priority 283, no FlaggedSkus; the money card primary beside it; the real Build-UserRow row.
#   * The text (P4-R6): the five sentences, the figure from the catalogue price (changed price, removed price, renamed licence, host culture), and the card rendered through the real
#     dashboard chain in node: five bullets of at most 40 words and no euro badge.
# Every value that matters is pinned BY TYPE where a coerced compare would pass (`'' | Should -Be 0` passes and `Should -BeFalse` accepts $null, measured on Pester 5.7.1).
# Every fixture is synthetic (contoso.com); the profile key is testuser@contoso.com. Mutants: ~/.claude/tools/mutants/PowerAppsReview.mutants.ps1 (P4-M1 .. P4-M11 of the plan and the extras
# P4-M12 .. P4-M31, 44 in all; P4-M15, the zero-width strip, is behaviourally equivalent on a culture-aware host and is killed by the source pin of the first Describe alone).
# The informational-band pin of tests/Scenarios.Tests.ps1 (every definition above 281 is on its allow-list) is the second guard of "Savings 0 on every arm" (mutant P4-M32).

# Top-level variables are discovery-phase only in Pester 5, so the run phase asks again (in the BeforeAll below).
$script:paHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

BeforeDiscovery {
    $script:paHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

    # The clause state of each audit trait of the grid on an active member holding Power Apps Premium, and whether the card fires (plan evidence E1).
    # 2026-10-25, the Studio hold (ledger OQ2): the metric PpAgentInteractions is HELD -- no probe has shown whose identity an autonomous Copilot Studio agent's run carries -- so a positive of
    # it is never eligible and the clause answers Unread beside it (its R1 rule: a raw positive with no eligible positive among the requested metrics is never an absence). The row of
    # alAgentChatC therefore reads Unread, like its unconfirmed twin, and the card emits nothing for the same reason as on the seat with no audit data; the row of alAgentAuthorC (agent
    # AUTHORING is not held) stays Positive, so the generic Positive path is still carried by a non-held metric of the same family.
    $script:paStateRows = @(
        @{ Trait = 'alZeroMeasured';     State = 'MeasuredZero'; Fires = $true;  Verdict = 'fires';         Why = 'every family confirmed, read whole and seen recording, coverage stated' }
        @{ Trait = 'alZeroObserved';     State = 'ObservedZero'; Fires = $false; Verdict = 'emits nothing'; Why = 'the same zeros without the coverage statement' }
        @{ Trait = 'alZeroPartial';      State = 'ObservedZero'; Fires = $false; Verdict = 'emits nothing'; Why = 'every family read 63 of 90 days' }
        @{ Trait = 'alZeroUnconfirmed';  State = 'Unread';       Fires = $false; Verdict = 'emits nothing'; Why = 'no family confirmed' }
        @{ Trait = 'alZeroDeadPipeline'; State = 'Unread';       Fires = $false; Verdict = 'emits nothing'; Why = 'no family returned a record' }
        @{ Trait = 'alLaunch';           State = 'Unread';       Fires = $false; Verdict = 'emits nothing'; Why = 'an unconfirmed launch' }
        @{ Trait = 'alLaunchC';          State = 'Positive';     Fires = $false; Verdict = 'emits nothing'; Why = 'a confirmed canvas-app launch' }
        @{ Trait = 'alFlowC';            State = 'Positive';     Fires = $false; Verdict = 'emits nothing'; Why = 'confirmed flow authoring' }
        @{ Trait = 'alAgentChatC';       State = 'Unread';       Fires = $false; Verdict = 'emits nothing'; Why = 'a confirmed Copilot Studio agent interaction, held since 2026-10-25: its positive is never read' }
        @{ Trait = 'alAgentAuthorC';     State = 'Positive';     Fires = $false; Verdict = 'emits nothing'; Why = 'confirmed Copilot Studio agent authoring' }
    )
    # The measured-zero tenant (alZeroMeasured) carrying another trait's real profile entry. The grid's own agent traits have the coverage statement OFF, so on them the clause cannot read
    # MeasuredZero with or without the copilot family; carried by the measured-zero tenant, an agent authoring entry is Positive with 'copilot' requested and reads MeasuredZero without it,
    # and an agent interaction entry reads Unread with 'copilot' requested (the Studio hold, 2026-10-25: a held positive with no eligible positive beside it is never an absence) and
    # MeasuredZero without it -- the rows that tell a card asking for powerapps and flow alone from the card (mutant P4-M2).
    $script:paProfileRows = @(
        @{ From = 'alAgentChatC';   State = 'Unread';       Fires = $false; Verdict = 'emits nothing'; Why = 'a Copilot Studio agent interaction beside measured zeros, held since 2026-10-25: the clause reads Unread, never MeasuredZero' }
        @{ From = 'alAgentAuthorC'; State = 'Positive';     Fires = $false; Verdict = 'emits nothing'; Why = 'Copilot Studio agent authoring beside measured zeros' }
        @{ From = 'alLaunchC';      State = 'Positive';     Fires = $false; Verdict = 'emits nothing'; Why = 'a canvas-app launch beside measured zeros' }
        @{ From = 'alFlowC';        State = 'Positive';     Fires = $false; Verdict = 'emits nothing'; Why = 'flow authoring beside measured zeros' }
        @{ From = 'alCopilotC';     State = 'MeasuredZero'; Fires = $true;  Verdict = 'fires';         Why = 'a Microsoft 365 Copilot interaction is a person at work, not Power Apps use' }
        @{ From = 'alMsAgentC';     State = 'MeasuredZero'; Fires = $true;  Verdict = 'fires';         Why = 'an interaction with a Microsoft first-party agent likewise' }
    )
    # Strict D1 needs all three families: any two of them are not enough, and a family that returned no record says nothing.
    $script:paConfirmRows = @(
        @{ Name = 'powerapps and flow (copilot left out)'; Confirmed = @('powerapps', 'flow') }
        @{ Name = 'flow and copilot (powerapps left out)'; Confirmed = @('flow', 'copilot') }
        @{ Name = 'powerapps and copilot (flow left out)'; Confirmed = @('powerapps', 'copilot') }
        @{ Name = 'the copilot family alone'; Confirmed = @('copilot') }
        @{ Name = 'no family at all'; Confirmed = @() }
    )

    # The gates: the seat's extra traits and field overrides that take one gate away from the base seat, the clause state the seat then reads and why. THE GUEST RULE (2026-10-25, ledger T7):
    # no audit-log zero is ever read for a guest, so the stamper writes no measured 0 for one and the clause answers Unread for a guest unless a positive answered; the guest row therefore reads
    # Unread, and the card's own guest gate stands behind that (pinned in the source test of the Describe below). When the rule is lifted this row flips back to MeasuredZero.
    $script:paGateRows = @(
        @{ Name = 'a disabled account';         Extra = @('disabled');  Override = @{}; State = 'MeasuredZero'; Why = 'the audit evidence is the same measured zero, so the exclusion alone decides' }
        @{ Name = 'a guest -- guest rule 2026-10-25: unread'; Extra = @('guest'); Override = @{}; State = 'Unread'; Why = 'guest rule 2026-10-25: no zero is read for a guest, so the clause is Unread for this guest, whose log shows no positive (the same seat as a member reads MeasuredZero)' }
        @{ Name = 'a shared mailbox';           Extra = @('sharedMbx'); Override = @{}; State = 'MeasuredZero'; Why = 'the audit evidence is the same measured zero, so the exclusion alone decides' }
        @{ Name = 'a room or equipment account'; Extra = @();            Override = @{ IsRoomOrEquipment = $true }; State = 'MeasuredZero'; Why = 'the audit evidence is the same measured zero, so the exclusion alone decides' }
    )
    # The held licences: which spellings are Power Apps Premium (D3: exactly POWERAPPS_PER_USER, zero-width-stripped, trimmed, case-insensitive) and which are not (D2: the per app plan is out).
    $script:paSpellingRows = @(
        @{ Name = 'Power Apps Premium';                                 Held = @('SPE_E3', 'POWERAPPS_PER_USER');                                   Fires = $true }
        @{ Name = 'Power Apps Premium beside the per app plan';         Held = @('SPE_E3', 'POWERAPPS_PER_USER', 'POWERAPPS_PER_APP');              Fires = $true }
        @{ Name = 'Power Apps Premium in lower case';                   Held = @('SPE_E3', 'powerapps_per_user');                                   Fires = $true }
        @{ Name = 'Power Apps Premium padded with spaces';              Held = @('SPE_E3', ' POWERAPPS_PER_USER ');                                 Fires = $true }
        @{ Name = 'Power Apps Premium with a zero-width space';         Held = @('SPE_E3', ('POWERAPPS_PER_USER' + [string][char]0x200B));          Fires = $true }
        @{ Name = 'Power Apps Premium with a byte-order mark';          Held = @('SPE_E3', ('POWERAPPS_PER_USER' + [string][char]0xFEFF));          Fires = $true }
        @{ Name = 'the per app plan alone';                             Held = @('SPE_E3', 'POWERAPPS_PER_APP');                                    Fires = $false }
        @{ Name = 'no Power Apps licence at all';                       Held = @('SPE_E3');                                                         Fires = $false }
        @{ Name = 'the government spelling';                            Held = @('SPE_E3', 'POWERAPPS_PER_USER_GCC');                               Fires = $false }
        @{ Name = 'the BD-only spelling';                               Held = @('SPE_E3', 'POWERAPPS_PER_USER_BD_ONLY');                           Fires = $false }
        @{ Name = 'the embedded ISV spelling';                          Held = @('SPE_E3', 'POWERAPPS_PER_USER_ISVEMB');                            Fires = $false }
        @{ Name = 'the individual-user spelling';                       Held = @('SPE_E3', 'POWERAPPS_INDIVIDUAL_USER');                            Fires = $false }
        @{ Name = 'a spelling that only starts like it';                Held = @('SPE_E3', 'POWERAPPS_PER_USERS');                                  Fires = $false }
    )

    # 280's presence list: a card that already classifies the account stands the card down at ANY Savings (presence, not savings-aware).
    $script:paPresenceTags = @('DEVICE_ACCOUNT', 'NEVER_SIGNED_IN', 'ONBOARDING_WATCH', 'DORMANT', 'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NO_ACTIVITY', 'BACKGROUND_SYNC', 'DISABLED_ACCOUNT', 'STALE_SIGNIN')
    $script:paPresenceRows = @(foreach ($presenceTag in $script:paPresenceTags) { foreach ($presenceSavings in 0, 100) { @{ Tag = $presenceTag; Savings = [decimal]$presenceSavings } } })
    # The whole-account routes Test-WholeAccountRouteBooked reads that are NOT in the presence list (savings-aware: a route that books nothing leaves the licence on the account).
    $script:paRouteRows = @(
        @{ Route = 'GUEST_REVIEW';         Tier = 2 }
        @{ Route = 'SHARED_MAILBOX';       Tier = 1 }
        @{ Route = 'NON_HUMAN_PREMIUM';    Tier = 1 }
        @{ Route = 'LEGACY_SERVICE';       Tier = 2 }
        @{ Route = 'FORWARDING_MAILBOX';   Tier = 2 }
        @{ Route = 'SHARED_MBX_CANDIDATE'; Tier = 1 }
    )
    # An earlier card that books Power Apps Premium (a FlaggedSkus stamp on a card that books money) has spoken for the licence.
    $script:paClaimRows = @(
        @{ Name = 'an earlier card that books Power Apps Premium';                                     Savings = 100; Flagged = @('POWERAPPS_PER_USER');          Fires = $false }
        @{ Name = 'the same claim written in lower case';                                              Savings = 100; Flagged = @('powerapps_per_user');          Fires = $false }
        @{ Name = 'a claim that names the licence among others';                                       Savings = 100; Flagged = @('SPE_E3', 'POWERAPPS_PER_USER'); Fires = $false }
        @{ Name = 'the same claim on a card that books nothing (a stamp at Savings 0 is no claim)';    Savings = 0;   Flagged = @('POWERAPPS_PER_USER');          Fires = $true }
        @{ Name = 'a claim on the other licence only';                                                 Savings = 100; Flagged = @('SPE_E3');                       Fires = $true }
        @{ Name = 'an earlier booked card with no stamp';                                              Savings = 100; Flagged = @();                               Fires = $true }
    )

    # The real producers, through Invoke-Scenarios on grid seats: the route seat books Via and the card is absent (the controls are in the Describe).
    $script:paProducerRows = @(
        @{ Name = '040 DORMANT (a dormant sign-in)';                    Via = 'DORMANT';            Hold = $false; Route = @{ Traits = @('dormant', 'alZeroMeasured') } }
        @{ Name = '040 DORMANT that waits on a litigation hold';        Via = 'DORMANT';            Hold = $true;  Route = @{ Traits = @('dormant', 'hold', 'alZeroMeasured') } }
        @{ Name = '050 NO_ACTIVITY (no activity at all)';               Via = 'NO_ACTIVITY';        Hold = $false; Route = @{ Traits = @('alZeroMeasured') } }
        @{ Name = '135 FORWARDING_MAILBOX (the forward-only conversion)'; Via = 'FORWARDING_MAILBOX'; Hold = $false; Route = @{ Traits = @('exchangeRows', 'emailOnly', 'mac', 'b2bFwd', 'fwdInbound', 'alZeroMeasured') } }
        @{ Name = '135 FORWARDING_MAILBOX that waits on a litigation hold'; Via = 'FORWARDING_MAILBOX'; Hold = $true; Route = @{ Traits = @('exchangeRows', 'emailOnly', 'b2bFwd', 'hold', 'fwdInbound', 'alZeroMeasured') } }
        @{ Name = '130 LEGACY_SERVICE (the legacy-protocol replacement)'; Via = 'LEGACY_SERVICE';   Hold = $false; Route = @{ Traits = @('exchangeRows', 'emailOnly', 'legacyPop', 'alZeroMeasured') } }
    )
}

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\AuditLogCollection.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    # The audit (and the seat-sweep worker) imports the Power BI collector before any scenario runs: 176-178 call its helpers.
    Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
    $script:paRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:paUpn = 'testuser@contoso.com'
    $script:paStack = [string[]]@('SPE_E3', 'POWERAPPS_PER_USER')
    $script:paFamilies = [string[]]@('powerapps', 'flow', 'copilot')
    $script:paBaseTraits = [string[]]@('active', 'mac', 'alZeroMeasured')
    # The forward the controls use: an internal one, so 135 books 0 and nothing else on the seat changes.
    $script:paInternalForward = @{ ForwardingIsExternal = $false; ForwardingTarget = 'colleague@contoso.com' }
    $script:paEur = [string][char]0x20AC
    $script:paHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)
    $script:paSkuData = Initialize-SkuData -ScriptRoot $script:paRoot -WarningAction SilentlyContinue
    $script:paGrid = Import-PowerShellDataFile -Path (Join-Path $script:paRoot 'tools\SeatSweep.Grid.psd1') -SkipLimitCheck
    $script:paScenarios = @(Import-Scenarios -Path (Join-Path $script:paRoot 'scenarios'))
    $script:paDef = @($script:paScenarios | Where-Object { $_.Tag -eq 'POWER_APPS_REVIEW' })
    if ($script:paDef.Count -ne 1) { throw "expected exactly one scenario with the tag POWER_APPS_REVIEW, found $($script:paDef.Count)" }

    # ---- seats ---------------------------------------------------------------------------------------------------------------------------------------------------------
    # One grid value as the seat's own copy (the worker's Copy-SweepTenantValue): a map of maps must not be shared between seats.
    function script:Copy-PaValue {
        param($Value)
        if ($Value -is [hashtable]) {
            $copy = $Value.Clone()
            foreach ($key in @($Value.Keys)) { $copy[$key] = Copy-PaValue -Value $Value[$key] }
            return $copy
        }
        if ($Value -is [array]) { return , @($Value | ForEach-Object { Copy-PaValue -Value $_ }) }
        return $Value
    }
    # A seat of the grid: the Base, the traits (their field values, their tenant data and tokens), the held licences with the price, EffectiveSkuSet and Capabilities the worker derives,
    # then the audit-log fields STAMPED by the real Set-AuditLogContextFields from the tenant the traits built, exactly as the orchestrator and the worker call it.
    #   -Override       [UserContext] fields set after the traits (an admin, a room);
    #   -ProfileFrom    the name of a grid trait whose AuditLogProfile entry replaces the seat's own (the measured-zero tenant carrying another trait's real entry);
    #   -Confirmed      replaces the tenant's confirmation list (an empty array is a real value); -NoConfirmedKey removes the key;
    #   -EditTenant     a scriptblock (param($tenant)) that edits the tenant before the stamping; -NoStamp leaves the audit-log fields at their unread default.
    function script:New-PaSeat {
        param(
            [string[]]$Traits = $script:paBaseTraits,
            [string[]]$Skus = $script:paStack,
            [hashtable]$Override = @{},
            [string]$ProfileFrom = '',
            [AllowEmptyCollection()] [string[]]$Confirmed = @(),
            [switch]$NoConfirmedKey,
            [scriptblock]$EditTenant = $null,
            [switch]$NoStamp
        )
        foreach ($name in $Traits) { if (-not $script:paGrid.Traits.ContainsKey($name)) { throw "no grid trait '$name'" } }
        $ctx = [UserContext]::new()
        $mac = $false
        $tenantData = @{}
        $tenantTokens = [System.Collections.Generic.List[string]]::new()
        foreach ($key in $script:paGrid.Base.Keys) { $ctx.$key = $script:paGrid.Base[$key] }
        foreach ($name in $Traits) {
            $bag = $script:paGrid.Traits[$name]
            foreach ($key in $bag.Keys) {
                if ($key -eq '_MacActivation') { $mac = [bool]$bag[$key]; continue }
                if ($key -eq '_Tenant') { foreach ($tenantKey in $bag[$key].Keys) { $tenantData[$tenantKey] = $bag[$key][$tenantKey] }; continue }
                if ($key -eq '_TenantData') { foreach ($token in @($bag[$key])) { $tenantTokens.Add([string]$token) }; continue }
                if ($key.StartsWith('_')) { throw "the fixture does not model $key ($name)" }
                $ctx.$key = $bag[$key]
            }
        }
        foreach ($key in $Override.Keys) { $ctx.$key = $Override[$key] }
        $ctx.SkuList = [string[]]$Skus
        $ctx.HasCpcEnterprise = @($Skus | Where-Object { Test-CpcEnterpriseSku $_ }).Count -gt 0
        [decimal]$monthly = 0
        foreach ($sku in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $sku) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:paSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false } }
        foreach ($key in $script:paGrid.Tenant.Keys) { $tenant[$key] = Copy-PaValue -Value $script:paGrid.Tenant[$key] }
        $tenant.SkuData = $script:paSkuData; $tenant.TenantFamily = 'Enterprise'
        # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
        $tenant.ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        $tenant.Lookups = @{ Activations = @{} }; $tenant.UserLicenseOffTokensMap = @{}
        if ($mac) {
            $tenant.Lookups = @{ Activations = @{ ($ctx.UPN) = @([PSCustomObject]@{ 'Product Type' = 'Microsoft 365 Apps for enterprise'; Windows = 0; Mac = 1; iOS = 1; Android = 0 }) } }
        }
        foreach ($key in $tenantData.Keys) { $tenant[$key] = Copy-PaValue -Value $tenantData[$key] }
        foreach ($token in $tenantTokens) { if (@($tenant.AvailableData) -notcontains $token) { $tenant.AvailableData = @($tenant.AvailableData) + $token } }
        if ($ProfileFrom) {
            $entry = $script:paGrid.Traits[$ProfileFrom]['_Tenant']['AuditLogProfile'][$script:paUpn]
            $tenant.AuditLogProfile = @{ $script:paUpn = (Copy-PaValue -Value $entry) }
        }
        if ($PSBoundParameters.ContainsKey('Confirmed')) { $tenant.AuditLogConfirmedFamilies = [string[]]@($Confirmed) }
        if ($NoConfirmedKey) { $tenant.Remove('AuditLogConfirmedFamilies') }
        if ($null -ne $EditTenant) { & $EditTenant $tenant }
        if (-not $NoStamp) { Set-AuditLogContextFields -Ctx $ctx -Upn $ctx.UPN -Tenant $tenant }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }

    # ---- running the card ----------------------------------------------------------------------------------------------------------------------------------------------
    # The card's REAL Evaluate block, once, with the seat and the earlier cards the caller hands it (a table of tag -> cards). An error inside it fails the test. Callers wrap the call in @().
    function script:Invoke-PaCard {
        param($Seat, [System.Collections.IDictionary]$Prior = @{})
        $definition = $script:paDef[0]
        $found = @(& $definition.Evaluate $Seat.Ctx $Prior $Seat.Tenant | Where-Object { $_ })
        return $found
    }
    # Every scenario (or the ones given, in priority order) through the engine, then the row Build-UserRow books from what they return. Invoke-Scenarios swallows an Evaluate that
    # throws, which reads as "the card did not fire": the error total is asserted instead, so no absence in this file can pass that way.
    function script:Invoke-PaAll {
        param($Seat, [object[]]$Scenarios = $script:paScenarios)
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $Scenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw on this seat (Invoke-Scenarios swallows that as a skipped scenario)' }
        $row = Build-UserRow -Context $Seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs)
        return @{ Recs = $recs; Row = $row }
    }
    # The card alone through the engine: its one recommendation, the row built from it and its text. Throws unless it fired exactly once.
    function script:Get-PaCardRow {
        param($Seat)
        $run = Invoke-PaAll -Seat $Seat -Scenarios @($script:paDef[0])
        if (@($run.Recs).Count -ne 1) { throw "the card should have fired once, it fired $(@($run.Recs).Count) time(s)" }
        return @{ Rec = $run.Recs[0]; Row = $run.Row; Text = [string]$run.Recs[0].Text }
    }
    function script:Get-PaRecs { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-PaBooked { param($Recs, [string]$Tag) return @($Recs | Where-Object { $_.Tag -eq $Tag -and $_.Savings -gt 0 }) }
    function script:Get-PaClause { param($Seat) return (Get-PowerPlatformUseClause -Ctx $Seat.Ctx -Tenant $Seat.Tenant -Families $script:paFamilies) }

    # An earlier card as a prior-results entry: -Savings above 0 books, -Flagged is the FlaggedSkus stamp, -HoldBlocked the litigation-hold stamp of 030 / 040 / 135.
    function script:New-PaPrior {
        param([string]$Tag, [decimal]$Savings = 100, [int]$Tier = 2, [string[]]$Flagged = @(), [switch]$HoldBlocked)
        $prior = [Recommendation]::new()
        $prior.Tag = $Tag; $prior.Category = 'Stub'; $prior.Savings = $Savings; $prior.Tier = $Tier; $prior.Confidence = 'Medium'; $prior.Priority = 80
        $prior.Text = 'Synthetic earlier card.'
        if ($Flagged.Count -gt 0) { $prior.Metadata['FlaggedSkus'] = [string[]]$Flagged }
        if ($HoldBlocked) { $prior.Metadata['HoldBlocked'] = $true }
        return $prior
    }
    # A scenario definition that books money, to run beside the card through the engine (Invoke-Scenarios does not sort: the caller lists the stub before the card).
    function script:New-PaStubScenario {
        param([string]$Tag, [int]$Priority, [decimal]$Savings, [int]$Tier = 2)
        return @{
            Tag = $Tag; Category = 'Stub money'; Tier = $Tier; Confidence = 'Medium'; Priority = $Priority; DependsOn = @(); _SourceFile = "stub-$Tag.ps1"
            Evaluate = {
                param($ctx, $priorResults, $tenant)
                $stub = [Recommendation]::new()
                $stub.Tag = $Tag; $stub.Text = 'Synthetic money card.'; $stub.Savings = $Savings; $stub.Tier = $Tier; $stub.Confidence = 'Medium'
                return $stub
            }.GetNewClosure()
        }
    }

    # ---- the catalogue and the culture the card reads ------------------------------------------------------------------------------------------------------------------
    # Runs the body with the module-scope catalogue's price for Power Apps Premium replaced by a COPY of the price map (a decimal, or $null for a removed row) and puts the original
    # map back afterwards, whatever the body does.
    function script:Invoke-PaWithPrice {
        param([AllowNull()] $Price, [Parameter(Mandatory)] [scriptblock]$Body)
        $helpers = Get-Module Helpers
        $original = & $helpers { $script:SkuData.MonthlyPrices }
        $copy = $original.Clone()
        if ($null -eq $Price) { $copy.Remove('POWERAPPS_PER_USER') } else { $copy['POWERAPPS_PER_USER'] = [decimal]$Price }
        & $helpers { param($map) $script:SkuData.MonthlyPrices = $map } $copy
        try { & $Body } finally { & $helpers { param($map) $script:SkuData.MonthlyPrices = $map } $original }
    }
    # The same for the licence's friendly name.
    function script:Invoke-PaWithName {
        param([string]$Name, [Parameter(Mandatory)] [scriptblock]$Body)
        $helpers = Get-Module Helpers
        $original = & $helpers { $script:SkuData.FriendlyNames }
        $copy = $original.Clone()
        $copy['POWERAPPS_PER_USER'] = $Name
        & $helpers { param($map) $script:SkuData.FriendlyNames = $map } $copy
        try { & $Body } finally { & $helpers { param($map) $script:SkuData.FriendlyNames = $map } $original }
    }
    # The body under a named culture ('Invariant' or a culture name): the card formats its figures with the invariant culture, the house idiom of the zero-fork cards, so the host culture must not
    # change a figure.
    function script:Invoke-PaWithCulture {
        param([string]$Name, [Parameter(Mandatory)] [scriptblock]$Body)
        $thread = [System.Threading.Thread]::CurrentThread
        $saved = $thread.CurrentCulture
        if ($Name -eq 'Invariant') { $thread.CurrentCulture = [System.Globalization.CultureInfo]::InvariantCulture } else { $thread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo($Name) }
        try { & $Body } finally { $thread.CurrentCulture = $saved }
    }

    # ---- the text -----------------------------------------------------------------------------------------------------------------------------------------------------
    # The dashboards' sentence boundary (the splitter both dashboards use), and the word count they budget (whitespace-delimited tokens, 40 at most per bullet).
    function script:Get-PaSentences { param([string]$Text) return @($Text -csplit '(?<=[.!?])\s+(?=[A-Z0-9])') }
    function script:Measure-PaWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
    # The card's lead as the plan writes it, with the window phrase of the run.
    function script:Get-PaExpectedLead {
        param([string]$Window = 'in the last 90 days')
        return "Power Apps Premium is assigned to this account, but the audit log shows no canvas-app launch, flow authoring or Copilot Studio agent interaction or authoring by this account $Window."
    }
    # The card's four middle sentences as the plan writes them (coverage, blind spots, follow-up) -- the lead is Get-PaExpectedLead, the figure the last.
    $script:paCoverage = 'The customer confirmed for this run that every relevant production environment logs to Purview.'
    $script:paBlindSpots = 'Model-driven app use and flow runs are not read by this audit, so the license may still be in use.'
    $script:paFollowUp = 'In the Power Platform admin center, download the Power Apps Active users and All licensed users reports, match this account, and check its model-driven apps and the flows that depend on the license before changing it.'
    function script:Get-PaExpectedPriced {
        param([string]$Monthly = '18.70', [string]$Annual = '224.40', [string]$Window = 'in the last 90 days')
        $e = $script:paEur
        return ((Get-PaExpectedLead -Window $Window) + ' ' + $script:paCoverage + ' ' + $script:paBlindSpots + ' ' + $script:paFollowUp +
                " Removing it would save about ${e}${Monthly}/mo (${e}${Annual}/yr) -- shown for comparison only and not booked, because this audit cannot see model-driven app use.")
    }
    function script:Get-PaExpectedUnpriced {
        return ((Get-PaExpectedLead) + ' ' + $script:paCoverage + ' ' + $script:paBlindSpots + ' ' + $script:paFollowUp + ' No list price is on file for Power Apps Premium, so no saving is counted for it.')
    }

    # ---- the dashboard's renderer (needs node) ------------------------------------------------------------------------------------------------------------------------
    # The text between two literal anchors of the emitted page (the lift CardWordingRender.Tests.ps1 does).
    function script:Get-PaJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }
    # Renders each case as the dashboard renders a card: a one-row CSV built by the real Build-UserRow feeds the real M365-Heatmap.ps1, and cleanBody / extractAmount / styleNotes /
    # formatRecBody / formatRec are lifted out of the EMITTED page and run in node (nothing of the renderer is written here). -Cases is an ordered table: name -> @{ Text; Tags; Category }.
    # -Folder is an existing empty folder. Returns name -> @{ Card (the card's HTML); Amount (what extractAmount lifts out of the cleaned body, $null when nothing) }.
    function script:Invoke-PaRender {
        param([Parameter(Mandatory)] [System.Collections.IDictionary]$Cases, [Parameter(Mandatory)] [string]$Folder)
        $context = [UserContext]::new()
        $context.UPN = 'render@contoso.com'; $context.DisplayName = 'Render'; $context.CaPolicies = ''; $context.RiskPolicies = ''; $context.MdoPolicyCoverage = ''
        $row = Build-UserRow -Context $context -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData @{}
        @($row) | Export-Csv -LiteralPath (Join-Path $Folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$script:paRoot\postprocess\M365-Heatmap.ps1" -OutputFolder $Folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $Folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = [System.Collections.Generic.List[object]]::new()
        foreach ($name in $Cases.Keys) { $jobs.Add([ordered]@{ name = $name; text = [string]$Cases[$name].Text; tags = @($Cases[$name].Tags); category = [string]$Cases[$name].Category }) }
        $inputPath = Join-Path $Folder 'cases.json'
        $outputPath = Join-Path $Folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-PaJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-PaJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-PaJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-PaJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-PaJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-PaJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-PaJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-PaJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-PaJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = { card: formatRec(j.text, j.tags, j.category), amount: extractAmount(cleanBody(j.text)).amount }; }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $Folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        $cards = @{}
        foreach ($card in $rendered.PSObject.Properties) { $cards[$card.Name] = @{ Card = [string]$card.Value.card; Amount = $card.Value.amount } }
        return $cards
    }
    # The bullets of a rendered card, decoded; the chip texts it carries (the euro badge is a chip).
    function script:Get-PaBullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    function script:Get-PaChips {
        param([string]$Card)
        return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
}

Describe 'Power Apps review card (283) -- the definition, the fixtures and the file that carries them' {
    It 'is scenario 283: tag POWER_APPS_REVIEW, category Power Apps Review, Tier 2, Review, Priority 283, gated on the audit-log token' {
        $definition = $script:paDef[0]
        $definition.Tag | Should -BeExactly 'POWER_APPS_REVIEW'
        $definition.Category | Should -BeExactly 'Power Apps Review'
        $definition.Tier | Should -BeOfType ([int])
        $definition.Tier | Should -Be 2
        $definition.Confidence | Should -BeExactly 'Review'
        $definition.Priority | Should -BeOfType ([int])
        $definition.Priority | Should -Be 283
        @($definition.DependsOn).Count | Should -Be 1
        @($definition.DependsOn)[0] | Should -BeExactly 'AuditLogData'
        $definition._SourceFile | Should -BeExactly '283-PowerAppsActivityReview.ps1'
        $definition.Evaluate | Should -BeOfType ([scriptblock])
    }

    It 'runs after the whole-account routes it must see (130, 135) and after the last scenario that books money (278), in the engine''s own order' {
        $priority = @{}
        $position = @{}
        for ($index = 0; $index -lt $script:paScenarios.Count; $index++) {
            $priority[$script:paScenarios[$index].Tag] = [int]$script:paScenarios[$index].Priority
            $position[$script:paScenarios[$index].Tag] = $index
        }
        foreach ($tag in 'LEGACY_SERVICE', 'FORWARDING_MAILBOX', 'BUNDLE_OPPORTUNITY') {
            $priority.ContainsKey($tag) | Should -BeTrue -Because "non-vacuity: the scenario that emits $tag is loaded"
            $priority[$tag] | Should -BeLessThan $priority['POWER_APPS_REVIEW'] -Because "$tag must run before the card"
            $position[$tag] | Should -BeLessThan $position['POWER_APPS_REVIEW'] -Because "Import-Scenarios orders by Priority, so $tag is evaluated first"
        }
    }

    It 'the fixtures are real: the base seat is stamped by the real stamper (four [int] zeros), and the same seat unstamped reads no measured zero and fires nothing' {
        $seat = New-PaSeat
        foreach ($field in 'PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents') {
            $seat.Ctx.$field | Should -BeOfType ([int]) -Because "$field is a stamped measured zero"
            $seat.Ctx.$field | Should -Be 0
        }
        (Get-PaClause $seat).State | Should -BeExactly 'MeasuredZero'
        @($seat.Tenant.AvailableData) | Should -Contain 'AuditLogData'
        $seat.Ctx.UPN | Should -BeExactly $script:paUpn
        $seat.Ctx.IsAccountEnabled | Should -BeTrue
        $seat.Ctx.IsGuest | Should -BeFalse
        @($seat.Ctx.SkuList) | Should -Be @('SPE_E3', 'POWERAPPS_PER_USER')
        $bare = New-PaSeat -NoStamp
        (Get-PaClause $bare).State | Should -Not -BeExactly 'MeasuredZero' -Because 'a count nobody stamped is not a measured zero'
        @(Invoke-PaCard $bare).Count | Should -Be 0
        @(Invoke-PaCard $seat).Count | Should -Be 1 -Because 'the premise: the stamped base seat fires'
    }

    It 'the scenario source is plain ASCII (the euro sign is written through [char]0x20AC) and strips the zero-width characters with the regex TEXT, never the characters themselves' {
        $bytes = [System.IO.File]::ReadAllBytes((Join-Path $script:paRoot 'scenarios\283-PowerAppsActivityReview.ps1'))
        @($bytes | Where-Object { $_ -gt 127 }).Count | Should -Be 0 -Because 'no invisible or non-ASCII character in a scenario'
        $text = [System.Text.Encoding]::ASCII.GetString($bytes)
        $backslash = [string][char]92
        $text.Contains('[' + $backslash + 'u200B' + $backslash + 'uFEFF]') | Should -BeTrue -Because 'the repo''s zero-width strip is the regex text, as 010 and 050 write it'
        $text.Contains('[char]0x20AC') | Should -BeTrue
    }
}

Describe 'Power Apps review card (283) -- the trigger: MeasuredZero of the four counts alone, through the real stamper (P4-R2, P4-R7)' {
    It '<Trait> (<Why>): the clause reads <State> and the card <Verdict>' -ForEach $script:paStateRows {
        $seat = New-PaSeat -Traits (@('active', 'mac') + $Trait)
        (Get-PaClause $seat).State | Should -BeExactly $State -Because "the fixture has to be the state it is named for ($Trait): $Why"
        if ($Trait -eq 'alAgentChatC') {
            $seat.Ctx.PpAgentInteractions | Should -BeOfType ([int]) -Because 'non-vacuity: the held count is on the context (retention is not eligibility), so the Unread above is the hold''s doing'
            $seat.Ctx.PpAgentInteractions | Should -Be 4
        }
        $cards = @(Invoke-PaCard $seat)
        if ($Fires) {
            $cards.Count | Should -Be 1
            $cards[0] | Should -BeOfType ([Recommendation])
            $cards[0].Tag | Should -BeExactly 'POWER_APPS_REVIEW'
        } else {
            $cards.Count | Should -Be 0
        }
    }

    It 'the measured-zero tenant carrying <From>''s real profile entry (<Why>): the clause reads <State> and the card <Verdict>' -ForEach $script:paProfileRows {
        $seat = New-PaSeat -ProfileFrom $From
        (Get-PaClause $seat).State | Should -BeExactly $State -Because "the measured-zero tenant carrying $From's entry: $Why"
        if ($From -eq 'alAgentChatC') {
            $seat.Ctx.PpAgentInteractions | Should -BeOfType ([int]) -Because 'non-vacuity: the held count is on the context beside the measured zeros (retention is not eligibility), so the Unread above is the hold''s doing'
            $seat.Ctx.PpAgentInteractions | Should -Be 4
            (Get-PowerPlatformUseClause -Ctx $seat.Ctx -Tenant $seat.Tenant -Families @('powerapps', 'flow')).State | Should -BeExactly 'MeasuredZero' -Because 'CONTROL: a card that asked for powerapps and flow alone would read the same seat as a measured zero, so the copilot family in the card''s request is what the hold answers'
        }
        $cards = @(Invoke-PaCard $seat)
        if ($Fires) { $cards.Count | Should -Be 1 } else { $cards.Count | Should -Be 0 }
    }

    It 'confirming <Name> leaves the clause Unread and the card emits nothing (strict D1 needs all three families)' -ForEach $script:paConfirmRows {
        $seat = New-PaSeat -Confirmed ([string[]]$Confirmed)
        (Get-PaClause $seat).State | Should -BeExactly 'Unread'
        @(Invoke-PaCard $seat).Count | Should -Be 0
    }

    It 'the copilot family alone returning no record (the other two measured) is Unread and the card emits nothing' {
        $seat = New-PaSeat -EditTenant { param($tenant) $tenant.AuditLogFamilies['copilot']['PipelineObserved'] = $false }
        (Get-PaClause $seat).State | Should -BeExactly 'Unread'
        @(Invoke-PaCard $seat).Count | Should -Be 0
    }

    It 'the tenant''s own confirmation list removed (the key absent) emits nothing, and the same tenant with the key present fires' {
        $seat = New-PaSeat -NoConfirmedKey
        $seat.Tenant.ContainsKey('AuditLogConfirmedFamilies') | Should -BeFalse -Because 'non-vacuity: the key really is gone'
        (Get-PaClause $seat).State | Should -BeExactly 'Unread'
        @(Invoke-PaCard $seat).Count | Should -Be 0
        @(Invoke-PaCard (New-PaSeat)).Count | Should -Be 1
    }

    It 'the real confirmation list, threaded the way the orchestrator threads it (a [string[]] copy of Get-AuditLogConfirmedFamilies), gives the card exactly when powerapps, flow and copilot are all on it' {
        $real = [string[]]@(Get-AuditLogConfirmedFamilies)
        $seat = New-PaSeat -Confirmed $real
        ($seat.Tenant.AuditLogConfirmedFamilies -is [string[]]) | Should -BeTrue -Because 'a typed string list, as Invoke-M365LOA.ps1 hands it to the scenarios'
        $allThree = @($script:paFamilies | Where-Object { $real -notcontains $_ }).Count -eq 0
        $cards = @(Invoke-PaCard $seat)
        if ($allThree) { $cards.Count | Should -Be 1 } else { $cards.Count | Should -Be 0 -Because "strict D1: the real list holds [$($real -join ',')], so the card is dormant on a real run" }
        (Get-PaClause $seat).State | Should -BeExactly $(if ($allThree) { 'MeasuredZero' } else { 'Unread' })
    }
}

Describe 'Power Apps review card (283) -- a Copilot or first-party-agent interaction does not stop it, and the lead claims only the four counts it measured (P4-R3)' {
    It 'the measured-zero tenant carrying <From>''s entry: the interaction is on the seat, the seat is a person at work, and the card fires with a lead that names only the four counts' -ForEach @(
        @{ From = 'alCopilotC'; Field = 'CopilotInteractions'; Count = 5 }
        @{ From = 'alMsAgentC'; Field = 'MicrosoftAgentInteractions'; Count = 6 }
    ) {
        $seat = New-PaSeat -ProfileFrom $From
        $seat.Ctx.$Field | Should -BeOfType ([int]) -Because 'the interaction really is stamped on the seat'
        $seat.Ctx.$Field | Should -Be $Count
        Test-AuditLogHumanUse -Ctx $seat.Ctx -Tenant $seat.Tenant | Should -BeTrue -Because 'the confirmed log shows a person at work'
        $clause = Get-PaClause $seat
        $clause.State | Should -BeExactly 'MeasuredZero'
        # the clause''s own Absence is the broader sentence the card must NOT quote: non-vacuity for the negative checks below
        $clause.Absence | Should -Match 'agent event'
        $clause.Absence | Should -Match 'Power Apps launch'
        $cards = @(Invoke-PaCard $seat)
        $cards.Count | Should -Be 1
        $lead = @(Get-PaSentences $cards[0].Text)[0]
        $lead | Should -BeExactly (Get-PaExpectedLead)
        foreach ($phrase in 'canvas-app launch', 'flow authoring', 'Copilot Studio agent interaction', 'authoring') { $lead | Should -Match ([regex]::Escape($phrase)) }
        foreach ($banned in 'agent event', 'Power Apps launch', 'no Power Apps use') {
            $cards[0].Text | Should -Not -Match ([regex]::Escape($banned)) -Because "the card claims only the four counts it measured, never '$banned'"
        }
    }

    It 'the lead follows the clause''s own window: a 30-day run says "in the last 30 days"' {
        $seat = New-PaSeat -EditTenant {
            param($tenant)
            $tenant.AuditLogWindowDays = 30; $tenant.AuditLogDaysRead = 30
            foreach ($family in 'powerapps', 'flow', 'copilot') { $tenant.AuditLogFamilies[$family]['DaysRead'] = 30 }
        }
        (Get-PaClause $seat).Window | Should -BeExactly 'in the last 30 days' -Because 'non-vacuity: the run really is a 30-day one'
        $cards = @(Invoke-PaCard $seat)
        $cards.Count | Should -Be 1
        @(Get-PaSentences $cards[0].Text)[0] | Should -BeExactly (Get-PaExpectedLead -Window 'in the last 30 days')
        $cards[0].Text | Should -Not -Match '90 days'
    }
}

Describe 'Power Apps review card (283) -- whose card it is: each exclusion beside its firing control (P4-R1, D2, D3, N3)' {
    It 'CONTROL: the base seat (an active member holding SPE_E3 and Power Apps Premium, measured zero) gets the card' {
        @(Invoke-PaCard (New-PaSeat)).Count | Should -Be 1
    }

    It 'emits nothing for <Name>, and the same seat with the gate met fires' -ForEach $script:paGateRows {
        $control = New-PaSeat
        @(Invoke-PaCard $control).Count | Should -Be 1 -Because 'the premise: the seat without the exclusion fires'
        $seat = New-PaSeat -Traits ($script:paBaseTraits + $Extra) -Override $Override
        (Get-PaClause $seat).State | Should -BeExactly $State -Because $Why
        if ($State -eq 'Unread') {
            foreach ($field in 'PpAppLaunches', 'PpFlowAuthoringEvents', 'PpAgentInteractions', 'PpAgentAuthoringEvents') {
                $seat.Ctx.$field | Should -BeOfType ([string]) -Because "guest rule 2026-10-25: the guest's $field is unread (the empty text), never a measured 0"
                ([string]$seat.Ctx.$field).Length | Should -Be 0
            }
        }
        @(Invoke-PaCard $seat).Count | Should -Be 0
    }

    It 'the card keeps its own guest gate, decided ahead of the evidence: since the guest rule (2026-10-25) the clause is never MeasuredZero for a guest, so only the source can show the gate (when the rule is lifted the guest row above flips back to MeasuredZero and the gate is decisive again)' {
        $tokens = $null
        $errors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:paRoot 'scenarios\283-PowerAppsActivityReview.ps1'), [ref]$tokens, [ref]$errors)
        @($errors).Count | Should -Be 0 -Because 'the scenario must parse for its gate to be read'
        $gates = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.IfStatementAst] -and ($node.Clauses[0].Item1.Extent.Text -replace '\s+', ' ') -ceq '$ctx.IsGuest' }, $true))
        $gates.Count | Should -Be 1 -Because 'one guest gate'
        $gates[0].Clauses.Count | Should -Be 1
        $gates[0].ElseClause | Should -BeNullOrEmpty
        $gates[0].Clauses[0].Item2.Statements.Count | Should -Be 1
        ($gates[0].Clauses[0].Item2.Statements[0].Extent.Text -replace '\s+', ' ') | Should -BeExactly 'return $null'
        $calls = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.CommandAst] -and $node.GetCommandName() -eq 'Get-PowerPlatformUseClause' }, $true))
        $calls.Count | Should -Be 1 -Because 'non-vacuity: the evidence is read once'
        $gates[0].Extent.EndOffset | Should -BeLessThan $calls[0].Extent.StartOffset -Because 'the gate is decided before the evidence is read'
    }

    It '<Name> (held: <Held>): the card <Fires>' -ForEach @($script:paSpellingRows | ForEach-Object { @{ Name = $_.Name; Held = (($_.Held | ForEach-Object { $_.Replace([string][char]0x200B, '<ZWSP>').Replace([string][char]0xFEFF, '<BOM>') }) -join ' + '); HeldList = $_.Held; ShouldFire = $_.Fires; Fires = $(if ($_.Fires) { 'fires' } else { 'emits nothing' }) } }) {
        $seat = New-PaSeat -Skus ([string[]]$HeldList)
        (Get-PaClause $seat).State | Should -BeExactly 'MeasuredZero'
        $cards = @(Invoke-PaCard $seat)
        if ($ShouldFire) {
            $cards.Count | Should -Be 1
            $cards[0].Text | Should -Match 'Power Apps Premium is assigned' -Because 'the licence is named from the catalogue, not from the spelling the account holds'
        } else {
            $cards.Count | Should -Be 0
        }
    }

    It 'an administrator is NOT excluded: an admin and a non-admin twin both get the card, alone and through the engine (N3)' {
        foreach ($isAdmin in $true, $false) {
            $seat = New-PaSeat -Override @{ IsAdmin = $isAdmin }
            $seat.Ctx.IsAdmin | Should -BeOfType ([bool])
            @(Invoke-PaCard $seat).Count | Should -Be 1 -Because "IsAdmin = $isAdmin"
            $run = Invoke-PaAll -Seat $seat
            @(Get-PaRecs $run.Recs 'POWER_APPS_REVIEW').Count | Should -Be 1 -Because "IsAdmin = $isAdmin, through the engine"
        }
    }

    It 'the token gate: with the AuditLogData token withheld the engine skips the card without an error, and with it the card fires' {
        $withheld = New-PaSeat -EditTenant { param($tenant) $tenant.AvailableData = @($tenant.AvailableData | Where-Object { $_ -ne 'AuditLogData' }) }
        @($withheld.Tenant.AvailableData) | Should -Not -Contain 'AuditLogData'
        (Get-PaClause $withheld).State | Should -BeExactly 'MeasuredZero' -Because 'the evidence alone would fire it, so the dependency gate is the only thing that stands it down'
        @(Get-PaRecs (Invoke-PaAll -Seat $withheld).Recs 'POWER_APPS_REVIEW').Count | Should -Be 0
        @(Get-PaRecs (Invoke-PaAll -Seat (New-PaSeat)).Recs 'POWER_APPS_REVIEW').Count | Should -Be 1
    }
}

Describe 'Power Apps review card (283) -- the stand-downs with hand-built earlier cards (P4-R4)' {
    It 'CONTROL: with no earlier card the card fires' {
        @(Invoke-PaCard (New-PaSeat) @{}).Count | Should -Be 1
    }

    It '<Tag> at Savings <Savings> stands the card down (280''s list is presence-based), and the same seat with no earlier card fires' -ForEach $script:paPresenceRows {
        $seat = New-PaSeat
        @(Invoke-PaCard $seat @{}).Count | Should -Be 1 -Because 'the premise'
        $prior = @{ $Tag = @(New-PaPrior -Tag $Tag -Savings $Savings -Tier 1) }
        @(Invoke-PaCard $seat $prior).Count | Should -Be 0
    }

    It 'a booked <Route> (a whole-account route) stands the card down, a <Route> that books nothing does not, and neither does a stamp of a litigation hold on a booked one' -ForEach $script:paRouteRows {
        $seat = New-PaSeat
        @(Invoke-PaCard $seat @{ $Route = @(New-PaPrior -Tag $Route -Savings 1.00 -Tier $Tier) }).Count | Should -Be 0 -Because "a booked $Route removes the licence this card would advise on"
        @(Invoke-PaCard $seat @{ $Route = @(New-PaPrior -Tag $Route -Savings 0 -Tier $Tier) }).Count | Should -Be 1 -Because "a $Route that books nothing leaves the licence on the account (savings-aware)"
        @(Invoke-PaCard $seat @{ $Route = @(New-PaPrior -Tag $Route -Savings 1.00 -Tier $Tier -HoldBlocked) }).Count | Should -Be 0 -Because 'the route predicate has no hold-safe reading: a removal that waits on a hold is still a route'
    }

    It '<Name>: the card <Verdict>' -ForEach @($script:paClaimRows | ForEach-Object { @{ Name = $_.Name; Savings = $_.Savings; Flagged = $_.Flagged; Fires = $_.Fires; Verdict = $(if ($_.Fires) { 'fires' } else { 'emits nothing' }) } }) {
        $seat = New-PaSeat
        $claim = New-PaPrior -Tag 'ZZ_CLAIM' -Savings $Savings -Flagged ([string[]]$Flagged)
        $cards = @(Invoke-PaCard $seat @{ ZZ_CLAIM = @($claim) })
        if ($Fires) { $cards.Count | Should -Be 1 } else { $cards.Count | Should -Be 0 }
    }
}

Describe 'Power Apps review card (283) -- the stand-downs through the real producers, run by the engine in priority order (P4-R4)' {
    It '<Name>: the producer books <Via>, the card is absent, and the audit evidence is still a measured zero' -ForEach $script:paProducerRows {
        $seat = New-PaSeat -Traits ([string[]]$Route.Traits)
        (Get-PaClause $seat).State | Should -BeExactly 'MeasuredZero' -Because 'the evidence alone would fire the card, so the stand-down is what removes it'
        $run = Invoke-PaAll -Seat $seat
        $booked = @(Get-PaBooked $run.Recs $Via)
        $booked.Count | Should -BeGreaterThan 0 -Because "the seat has to put $Via forward for this to prove anything"
        if ($Hold) {
            $booked[0].Metadata.ContainsKey('HoldBlocked') | Should -BeTrue -Because 'the removal waits on the confirmed litigation hold'
        } else {
            $booked[0].Metadata.ContainsKey('HoldBlocked') | Should -BeFalse
        }
        @(Get-PaRecs $run.Recs 'POWER_APPS_REVIEW').Count | Should -Be 0
    }

    It 'CONTROL: the same licences on an active member (no route) get the card through the engine, and an internal forward (135 books nothing) or no legacy protocol (130 books nothing) keep it too' {
        $active = Invoke-PaAll -Seat (New-PaSeat)
        @(Get-PaRecs $active.Recs 'POWER_APPS_REVIEW').Count | Should -Be 1
        $forward = Invoke-PaAll -Seat (New-PaSeat -Traits @('exchangeRows', 'emailOnly', 'mac', 'b2bFwd', 'fwdInbound', 'alZeroMeasured') -Override $script:paInternalForward)
        @(Get-PaBooked $forward.Recs 'FORWARDING_MAILBOX').Count | Should -Be 0 -Because 'an internal forward is no route'
        @(Get-PaRecs $forward.Recs 'FORWARDING_MAILBOX').Count | Should -BeGreaterThan 0 -Because 'non-vacuity: 135 still fired its Savings-0 card on the control'
        @(Get-PaRecs $forward.Recs 'POWER_APPS_REVIEW').Count | Should -Be 1
        $noLegacy = Invoke-PaAll -Seat (New-PaSeat -Traits @('exchangeRows', 'emailOnly', 'mac', 'alZeroMeasured'))
        @(Get-PaRecs $noLegacy.Recs 'LEGACY_SERVICE').Count | Should -Be 0
        @(Get-PaRecs $noLegacy.Recs 'POWER_APPS_REVIEW').Count | Should -Be 1
    }

    It 'the order is the reason for Priority 283: run BEFORE 130 and 135 the card cannot see their route and fires beside it' {
        $cardOnly = @($script:paDef[0])
        $routes = @($script:paScenarios | Where-Object { $_.Tag -in @('FORWARDING_MAILBOX', 'LEGACY_SERVICE') })
        $routes.Count | Should -Be 2
        $seat = New-PaSeat -Traits @('exchangeRows', 'emailOnly', 'mac', 'b2bFwd', 'fwdInbound', 'alZeroMeasured')
        $early = Invoke-PaAll -Seat $seat -Scenarios ($cardOnly + $routes)
        @(Get-PaBooked $early.Recs 'FORWARDING_MAILBOX').Count | Should -BeGreaterThan 0
        @(Get-PaRecs $early.Recs 'POWER_APPS_REVIEW').Count | Should -Be 1 -Because 'ahead of 135 the card sees no route: the very hazard a card numbered 102 would have'
        $late = Invoke-PaAll -Seat (New-PaSeat -Traits @('exchangeRows', 'emailOnly', 'mac', 'b2bFwd', 'fwdInbound', 'alZeroMeasured')) -Scenarios ($routes + $cardOnly)
        @(Get-PaBooked $late.Recs 'FORWARDING_MAILBOX').Count | Should -BeGreaterThan 0
        @(Get-PaRecs $late.Recs 'POWER_APPS_REVIEW').Count | Should -Be 0 -Because 'behind 135, as the engine runs it, the card stands down'
    }
}

Describe 'Power Apps review card (283) -- it books nothing, never leads over a money card, and the real row says so (P4-R5)' {
    BeforeAll {
        # A money column of the real row, read as it is: present, a [decimal], then its value. A cast before the assertion
        # (`[decimal]$row.$Column | Should -Be 0`) passes on the empty text, on $null and on a missing column.
        function Assert-PaRowMoney {
            param($Row, [string]$Column, [decimal]$Expected, [string]$What = 'the row')
            $Row.PSObject.Properties.Name | Should -Contain $Column -Because "$What has the column $Column"
            $Row.$Column | Should -BeOfType ([decimal]) -Because "$Column of $What is a number, never a blank"
            $Row.$Column | Should -Be $Expected -Because "$Column of $What"
        }
    }

    It 'every field of the card through the engine: tag, category, Tier 2, Review, Savings an exact decimal 0, compliance cost 0, Priority 283, no FlaggedSkus' {
        $card = (Get-PaCardRow (New-PaSeat)).Rec
        $card | Should -BeOfType ([Recommendation])
        $card.Tag | Should -BeExactly 'POWER_APPS_REVIEW'
        $card.Category | Should -BeExactly 'Power Apps Review'
        $card.Tier | Should -BeOfType ([int])
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Savings | Should -BeOfType ([decimal])
        ($card.Savings -eq [decimal]0) | Should -BeTrue
        ($card.ComplianceCost -eq [decimal]0) | Should -BeTrue
        $card.Priority | Should -BeOfType ([int])
        $card.Priority | Should -Be 283 -Because 'the engine stamps the definition''s Priority on a card that carries none'
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card that books nothing claims nothing'
        $card.Metadata.Count | Should -Be 0
    }

    It 'beside a money card of the last money band (278) the money card is primary, the row is the money card''s, and the card changes no figure of it' {
        $seat = New-PaSeat
        $stub = New-PaStubScenario -Tag 'ZZ_MONEY' -Priority 278 -Savings 100
        $run = Invoke-PaAll -Seat $seat -Scenarios @($stub, $script:paDef[0])
        @($run.Recs).Count | Should -Be 2
        (Get-WinningRecommendation -Recommendations $run.Recs).Tag | Should -BeExactly 'ZZ_MONEY'
        $run.Row.'Assessment Category' | Should -BeExactly 'Stub money'
        [string]$run.Row.'Savings Breakdown' | Should -Not -Match 'POWER_APPS_REVIEW'
        [string]$run.Row.'Savings Breakdown' | Should -Match 'ZZ_MONEY'
        $twin = Build-UserRow -Context $seat.Ctx -Recommendations @($run.Recs | Where-Object { $_.Tag -ne 'POWER_APPS_REVIEW' }) -PrimaryCategory 'Stub money'
        Assert-PaRowMoney $run.Row 'Estimated Annual Savings (EUR)' 100
        Assert-PaRowMoney $twin 'Estimated Annual Savings (EUR)' 100 'the twin row without the card'
        Assert-PaRowMoney $run.Row 'Estimated Compliance Cost (EUR)' 0
        Assert-PaRowMoney $twin 'Estimated Compliance Cost (EUR)' 0 'the twin row without the card'
        [string]$run.Row.'Savings Breakdown' | Should -BeExactly ([string]$twin.'Savings Breakdown')
    }

    It 'the real chain on a seat the F1 card offers a right-size to: the money card leads, and the row equals the same seat''s row without the review card' {
        $seat = New-PaSeat -Traits @('f1Fit', 'alZeroMeasured')
        $run = Invoke-PaAll -Seat $seat
        $cards = @(Get-PaRecs $run.Recs 'POWER_APPS_REVIEW')
        $cards.Count | Should -Be 1 -Because 'the premise: the review card stands beside the right-size, which is no route'
        $money = @($run.Recs | Where-Object { $_.Savings -gt 0 })
        $money.Count | Should -BeGreaterThan 0 -Because 'the premise: a money card fires on this seat'
        $winner = Get-WinningRecommendation -Recommendations $run.Recs
        $winner.Tag | Should -Not -BeExactly 'POWER_APPS_REVIEW'
        $winner.Savings | Should -BeGreaterThan 0
        $run.Row.'Assessment Category' | Should -BeExactly $winner.Category
        [string]$run.Row.'Savings Breakdown' | Should -Not -Match 'POWER_APPS_REVIEW'
        $withoutCard = @($run.Recs | Where-Object { $_.Tag -ne 'POWER_APPS_REVIEW' })
        $twin = Build-UserRow -Context $seat.Ctx -Recommendations $withoutCard -PrimaryCategory (Get-PrimaryCategory -Results $withoutCard)
        $twin.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because 'the twin row''s figure is a number'
        $twin.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0 -Because 'the premise: the twin row books the right-size'
        Assert-PaRowMoney $run.Row 'Estimated Annual Savings (EUR)' $twin.'Estimated Annual Savings (EUR)'
        $twin.'Estimated Compliance Cost (EUR)' | Should -BeOfType ([decimal]) -Because 'the twin row''s compliance cost is a number'
        Assert-PaRowMoney $run.Row 'Estimated Compliance Cost (EUR)' $twin.'Estimated Compliance Cost (EUR)'
        [string]$run.Row.'Savings Breakdown' | Should -BeExactly ([string]$twin.'Savings Breakdown')
        $run.Row.'Assessment Category' | Should -BeExactly $twin.'Assessment Category'
    }

    It 'the real row of the card alone: nothing booked, no Savings Breakdown entry, the card is the primary' {
        $row = (Get-PaCardRow (New-PaSeat)).Row
        Assert-PaRowMoney $row 'Estimated Annual Savings (EUR)' 0
        Assert-PaRowMoney $row 'Estimated Compliance Cost (EUR)' 0
        [string]$row.'Savings Breakdown' | Should -BeExactly ''
        $row.'Assessment Category' | Should -BeExactly 'Power Apps Review'
        $row.'All Tags' | Should -BeExactly 'POWER_APPS_REVIEW'
        [string]$row.'Assessment Tier' | Should -BeExactly '2'
        $row.'Assessment Confidence' | Should -BeExactly 'Review'
    }
}

Describe 'Power Apps review card (283) -- the text, priced and unpriced (P4-R6)' {
    It 'the priced card reads the plan''s five sentences, the figures from the catalogue price (EUR 18.70 a month, 224.40 a year), under a pinned culture' {
        $text = Invoke-PaWithCulture 'Invariant' { (Get-PaCardRow (New-PaSeat)).Text }
        $text | Should -BeExactly (Get-PaExpectedPriced)
        $sentences = @(Get-PaSentences $text)
        $sentences.Count | Should -Be 5
        $sentences[0] | Should -BeExactly (Get-PaExpectedLead)
        $sentences[1] | Should -BeExactly $script:paCoverage
        $sentences[2] | Should -BeExactly $script:paBlindSpots
        $sentences[3] | Should -BeExactly $script:paFollowUp
        $sentences[4] | Should -Match '^Removing it would save about '
        $sentences[4] | Should -Match ' -- shown for comparison only and not booked, because this audit cannot see model-driven app use\.$'
    }

    It 'the figure is the catalogue price and nothing else: the product name, the monthly figure and the yearly figure all follow a changed catalogue' {
        $text = Invoke-PaWithCulture 'Invariant' { Invoke-PaWithPrice 20.00 { Invoke-PaWithName 'Contoso App Plan' { (Get-PaCardRow (New-PaSeat)).Text } } }
        $expected = (Get-PaExpectedPriced -Monthly '20.00' -Annual '240.00').Replace('Power Apps Premium is assigned', 'Contoso App Plan is assigned')
        $text | Should -BeExactly $expected
        $text | Should -Not -Match '18\.70|224\.40'
        $odd = Invoke-PaWithCulture 'Invariant' { Invoke-PaWithPrice 19.99 { (Get-PaCardRow (New-PaSeat)).Text } }
        $odd | Should -BeExactly (Get-PaExpectedPriced -Monthly '19.99' -Annual '239.88') -Because 'the yearly figure is the monthly price x 12 rounded to the cent'
    }

    It 'the card is ASCII but for its two euro signs and holds no semicolon' {
        $text = Invoke-PaWithCulture 'Invariant' { (Get-PaCardRow (New-PaSeat)).Text }
        $text | Should -Match ('^[\x20-\x7E' + $script:paEur + ']+$')
        $text | Should -Not -Match ';' -Because 'the dashboards turn a semicolon into a comma, so the words counted are the words rendered'
        ([regex]::Matches($text, [regex]::Escape($script:paEur))).Count | Should -Be 2 -Because 'one euro sign beside each of the two figures'
    }

    It 'a removed price row gives the unpriced clause in place of the figure, and keeps the lead, the blind spots and the follow-up' {
        $text = Invoke-PaWithCulture 'Invariant' { Invoke-PaWithPrice $null { (Get-PaCardRow (New-PaSeat)).Text } }
        $text | Should -BeExactly (Get-PaExpectedUnpriced)
        $clause = (Get-UnpricedLicenseClause -Skus @('POWERAPPS_PER_USER') -NothingPriced $true)
        $clause | Should -BeLike ' No list price is on file for*' -Because 'non-vacuity: the expected clause is the real one, with its leading space'
        $text.EndsWith($clause, [StringComparison]::Ordinal) | Should -BeTrue
        $text | Should -Not -Match ([regex]::Escape($script:paEur)) -Because 'no figure when there is no price'
        $text | Should -Match 'Model-driven app use and flow runs are not read by this audit'
        $text | Should -Match 'download the Power Apps Active users and All licensed users reports'
        @(Get-PaSentences $text).Count | Should -Be 5
    }

    It 'a 0.00 price row reads as no price too: the unpriced clause, never a EUR 0.00 saving' {
        $text = Invoke-PaWithCulture 'Invariant' { Invoke-PaWithPrice 0.00 { (Get-PaCardRow (New-PaSeat)).Text } }
        $text | Should -BeExactly (Get-PaExpectedUnpriced)
    }

    It 'the figures keep the invariant separators on a comma-decimal host, as the zero-fork cards do (de-DE writes 18.70 and 224.40)' {
        $text = Invoke-PaWithCulture 'de-DE' { (Get-PaCardRow (New-PaSeat)).Text }
        $text | Should -BeExactly (Get-PaExpectedPriced -Monthly '18.70' -Annual '224.40')
    }
}

Describe 'Power Apps review card (283) -- rendered through the real dashboard chain (node): five bullets of at most 40 words and no euro badge (P4-R6)' {
    BeforeAll {
        $script:paRendered = @{}
        $script:paRenderTexts = @{}
        if ($script:paHasNode) {
            $collected = [ordered]@{}
            $collect = {
                param([string]$Name, $Seat)
                $card = Get-PaCardRow $Seat
                $collected[$Name] = @{ Text = $card.Text; Tags = @([string]$card.Row.'All Tags' -split ';\s*' | Where-Object { $_ }); Category = [string]$card.Row.'Assessment Category' }
            }
            Invoke-PaWithCulture 'Invariant' {
                & $collect 'priced' (New-PaSeat)
                Invoke-PaWithPrice 20.00 { & $collect 'priced-20' (New-PaSeat) }
                Invoke-PaWithPrice $null { & $collect 'unpriced' (New-PaSeat) }
            }
            # A comma-decimal host (the figures still read 18.70 and 224.40): the same five bullets and no badge.
            Invoke-PaWithCulture 'de-DE' { & $collect 'priced-de-DE' (New-PaSeat) }
            # Proof that the badge checks below can FAIL: the priced card with its last sentence swapped for the terminal money sentence the extractor lifts (the euro sign, not the letters EUR).
            $terminal = (Get-PaExpectedPriced).Replace(" Removing it would save about $($script:paEur)18.70/mo ($($script:paEur)224.40/yr) -- shown for comparison only and not booked, because this audit cannot see model-driven app use.",
                                                        " Potential savings: $($script:paEur)18.70/mo ($($script:paEur)224.40/yr).")
            $collected['syn-terminal'] = @{ Text = $terminal; Tags = $collected['priced'].Tags; Category = $collected['priced'].Category }
            $folder = Join-Path $TestDrive 'power-apps-render'
            New-Item -ItemType Directory -Force -Path $folder | Out-Null
            foreach ($name in $collected.Keys) { $script:paRenderTexts[$name] = $collected[$name].Text }
            $script:paRendered = Invoke-PaRender -Cases $collected -Folder $folder
        }
    }

    It 'the harness runs: every case rendered a card, and the badge check can FAIL (the terminal money sentence is lifted into an amount and a chip)' -Skip:(-not $script:paHasNode) {
        foreach ($name in 'priced', 'priced-20', 'unpriced', 'syn-terminal') { $script:paRendered[$name].Card | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        $script:paRendered['syn-terminal'].Amount | Should -Not -BeNullOrEmpty -Because 'the extractor lifts a terminal "Potential savings: <euro>x/mo (<euro>y/yr)." sentence'
        @(Get-PaChips $script:paRendered['syn-terminal'].Card).Count | Should -BeGreaterThan 0
    }

    It '<Case>: five whole bullets, each at most 40 words, none opening on a pronoun, and the first is the lead' -Skip:(-not $script:paHasNode) -ForEach @(@{ Case = 'priced' }, @{ Case = 'priced-20' }, @{ Case = 'priced-de-DE' }, @{ Case = 'unpriced' }) {
        $bullets = @(Get-PaBullets $script:paRendered[$Case].Card)
        $bullets.Count | Should -Be 5 -Because "$Case : $($script:paRenderTexts[$Case])"
        foreach ($bullet in $bullets) {
            $bullet | Should -MatchExactly '^[A-Z0-9]' -Because "a bullet opens on a capital: $bullet"
            $bullet | Should -Match '[.!?]$' -Because "a bullet is a whole sentence: $bullet"
            $bullet | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "a pronoun subject must not become its own bullet: $bullet"
            (Measure-PaWords $bullet) | Should -BeLessOrEqual 40 -Because "the house bullet budget: $bullet"
        }
        $bullets[0] | Should -BeExactly (Get-PaExpectedLead)
        $bullets[1] | Should -BeExactly $script:paCoverage
        $bullets[2] | Should -BeExactly $script:paBlindSpots
        $bullets[3] | Should -BeExactly $script:paFollowUp
    }

    It '<Case>: no euro badge -- extractAmount lifts nothing out of the cleaned body and the card carries no chip' -Skip:(-not $script:paHasNode) -ForEach @(@{ Case = 'priced' }, @{ Case = 'priced-20' }, @{ Case = 'priced-de-DE' }, @{ Case = 'unpriced' }) {
        $script:paRendered[$Case].Amount | Should -BeNullOrEmpty -Because 'the figure sits before its caveat, and the extractor anchors at the END of the body'
        @(Get-PaChips $script:paRendered[$Case].Card).Count | Should -Be 0
    }

    It 'the priced card''s last bullet carries the comparison figure and its caveat, and the unpriced card''s the unpriced clause' -Skip:(-not $script:paHasNode) {
        $pricedLast = @(Get-PaBullets $script:paRendered['priced'].Card)[4]
        $pricedLast | Should -BeLike 'Removing it would save about *shown for comparison only and not booked, because this audit cannot see model-driven app use.'
        $pricedLast | Should -Match ([regex]::Escape("$($script:paEur)18.70/mo ($($script:paEur)224.40/yr)"))
        $pricedLast | Should -Not -Match '--' -Because 'cleanBody turned the separator into a comma'
        $changedLast = @(Get-PaBullets $script:paRendered['priced-20'].Card)[4]
        $changedLast | Should -Match ([regex]::Escape("$($script:paEur)20.00/mo ($($script:paEur)240.00/yr)"))
        @(Get-PaBullets $script:paRendered['unpriced'].Card)[4] | Should -BeExactly 'No list price is on file for Power Apps Premium, so no saving is counted for it.'
    }
}

Describe 'Power Apps review card (283) -- beside a money card, the money reconciles through the row, the CSV, the executive summary and the rendered cards (test plan Task 3)' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\SummaryEngine.psm1" -Force -DisableNameChecking
        # Expected amounts are FROZEN from the fixture price, never computed with the code under test: a money card of EUR 10.29 a month books 10.29 x 12 = 123.48 a year.
        $script:rcMoney = [decimal]::Parse('123.48', [System.Globalization.CultureInfo]::InvariantCulture)
        $script:rcZero = [decimal]0
        # Row A: the review card alone. Row B: the same seat with a money card of the last money band (278) listed before it, as the engine orders them.
        $script:rcAlone = Invoke-PaAll -Seat (New-PaSeat) -Scenarios @($script:paDef[0])
        $script:rcBeside = Invoke-PaAll -Seat (New-PaSeat) -Scenarios @((New-PaStubScenario -Tag 'ZZ_MONEY' -Priority 278 -Savings $script:rcMoney), $script:paDef[0])
        $script:rcBeside.Row.'User Principal Name' = 'money@contoso.com'
        $script:rcTwin = Invoke-PaAll -Seat (New-PaSeat) -Scenarios @((New-PaStubScenario -Tag 'ZZ_MONEY' -Priority 278 -Savings $script:rcMoney))
        $script:rcTwin.Row.'User Principal Name' = 'money@contoso.com'
        function script:Get-RcSummaryAmount {
            param([object[]]$Summary, [string]$Category)
            $hits = @($Summary | Where-Object { $_.Category -eq $Category })
            $hits.Count | Should -Be 1 -Because "the summary has one '$Category' row (an empty summary fails here)"
            $hits[0].'Annual Amount (EUR)' | Should -BeOfType ([decimal]) -Because "'$Category' is a number"
            return $hits[0].'Annual Amount (EUR)'
        }
    }

    It 'the rows: the review card books nothing alone, and beside the money card the row books exactly the frozen 123.48 with no Power Apps slice' {
        @(Get-PaRecs $script:rcBeside.Recs 'POWER_APPS_REVIEW').Count | Should -Be 1 -Because 'non-vacuity: the review card fired beside the money card'
        $script:rcAlone.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $script:rcAlone.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:rcZero
        $script:rcBeside.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $script:rcBeside.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:rcMoney
        [string]$script:rcBeside.Row.'Savings Breakdown' | Should -Match 'ZZ_MONEY'
        [string]$script:rcBeside.Row.'Savings Breakdown' | Should -Not -Match 'POWER_APPS_REVIEW'
        $script:rcBeside.Row.'Assessment Category' | Should -BeExactly 'Stub money'
    }

    It 'the CSV: the zero row writes the text 0 and the money row 123.48, read back as text (never cast before the check)' {
        $folder = Join-Path $TestDrive 'rc-csv'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $path = Invoke-PaWithCulture 'de-DE' { Export-LicenseOptimizationCsv -Rows @($script:rcAlone.Row, $script:rcBeside.Row) -OutputFolder $folder -Timestamp '20261027_010000' }
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 2
        $back[0].'Estimated Annual Savings (EUR)' | Should -BeExactly '0'
        $back[1].'Estimated Annual Savings (EUR)' | Should -BeExactly '123.48'
        $back[0].'All Tags' | Should -BeExactly 'POWER_APPS_REVIEW'
    }

    It 'the executive summary: the headline and the Tier 2 subtotal are the row attribution, 123.48, and equal the summary of the money row without the review row' {
        $summary = @(Build-ExecutiveSummary -UserRows @($script:rcAlone.Row, $script:rcBeside.Row) -SkuInventoryData @{})
        $twin = @(Build-ExecutiveSummary -UserRows @($script:rcTwin.Row) -SkuInventoryData @{})
        (Get-RcSummaryAmount $summary 'Estimated Optimization Potential') | Should -Be $script:rcMoney
        (Get-RcSummaryAmount $summary 'TIER 2 SUBTOTAL') | Should -Be $script:rcMoney
        (Get-RcSummaryAmount $summary 'Estimated Optimization Potential') | Should -Be (Get-RcSummaryAmount $twin 'Estimated Optimization Potential')
        (Get-RcSummaryAmount $summary 'TIER 2 SUBTOTAL') | Should -Be (Get-RcSummaryAmount $twin 'TIER 2 SUBTOTAL')
        @($summary | Where-Object { $_.Category -like 'OTHER SAVINGS*' }).Count | Should -Be 0 -Because 'nothing is left outside the two tiers'
        foreach ($entry in @($summary | Where-Object { $_.Category -eq 'Power Apps Review' })) {
            [string]$entry.'Annual Amount (EUR)' | Should -BeIn @('', '0') -Because 'the review category carries no amount'
        }
    }

    It 'the rendered cards, side by side: the money card keeps its euro badge, the review card gets none' -Skip:(-not $script:paHasNode) {
        $cases = [ordered]@{
            review = @{ Text = [string](Get-PaRecs $script:rcBeside.Recs 'POWER_APPS_REVIEW')[0].Text; Tags = @('POWER_APPS_REVIEW'); Category = 'Power Apps Review' }
            money  = @{ Text = "Synthetic money card. Potential savings: $($script:paEur)10.29/mo ($($script:paEur)123.48/yr)."; Tags = @('ZZ_MONEY'); Category = 'Stub money' }
        }
        $folder = Join-Path $TestDrive 'rc-render'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $rendered = Invoke-PaRender -Cases $cases -Folder $folder
        $rendered['review'].Card | Should -Not -BeNullOrEmpty -Because 'the renderer emitted the review card'
        $rendered['money'].Card | Should -Not -BeNullOrEmpty -Because 'the renderer emitted the money card'
        [string]$rendered['money'].Amount | Should -Match '123\.48' -Because 'CONTROL: the money card''s terminal sentence is lifted into its badge'
        @(Get-PaChips $rendered['money'].Card).Count | Should -BeGreaterThan 0
        $rendered['review'].Amount | Should -BeNullOrEmpty -Because 'the review card''s figure is in the comparison voice, not a saving'
        @(Get-PaChips $rendered['review'].Card).Count | Should -Be 0
    }
}
