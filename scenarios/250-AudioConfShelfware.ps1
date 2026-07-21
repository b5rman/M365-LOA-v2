# 250-AudioConfShelfware.ps1 - E5 Audio Conferencing entitlement unused
# Matrix: E5 includes full Teams Audio Conferencing (PSTN dial-in); E3 does not
# PSTN authority (review 2026-07 M1): when CallRecords.Read.All is granted,
# modules/PstnCollection.psm1 exposes $tenant.PstnCallProfile (getPstnCalls) and the
# orchestrator advertises the 'PstnData' AvailableData token -- the same source 105/106
# key on. getPstnCalls includes Audio Conferencing dial-in/dial-out rows (callType
# conf_in/conf_out) alongside calling-plan calls, so zero profile rows = zero PSTN
# usage of any kind. Without PstnData the Teams meeting/call proxy remains as fallback
# (it over-suppresses: VoIP-only meeting organizers never touch PSTN dial-in).
@{
    Tag = 'AUDIO_CONF_SHELFWARE'; Category = 'Inactive Audio Conferencing'; Tier = 2; Confidence = 'Medium'; Priority = 250
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Only E5 suites with Audio Conferencing included. DR-010 (PR-2 Task 18): the three
        # no-Teams/EEA E5 spellings that still bundle MCOMEETADV added -- the
        # "without_Audio_Conferencing" variants stay excluded (nothing to right-size).
        $e5Suites = @('SPE_E5','MICROSOFT365_E5','ENTERPRISEPREMIUM',
                      'Microsoft_365_E5_(no_Teams)','O365_w/o_Teams_Bundle_M5',
                      'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes')
        # DR-010: no-Teams bases map to their own no-Teams without-AC twin (RC4 class --
        # SPE_E5_NOPSTNCONF would silently re-bundle Teams). The with-Calling-Minutes
        # spelling has NO entry on purpose: no no-Teams-with-Calling-Minutes-without-AC
        # variant exists, so it takes the informational savings-0 branch below.
        # (Hoisted above the SKU pick for the cubic P2 mapped-preferred selection.)
        $noAudioMap = @{ 'ENTERPRISEPREMIUM' = 'ENTERPRISEPREMIUM_NOPSTNCONF'; 'SPE_E5' = 'SPE_E5_NOPSTNCONF'; 'MICROSOFT365_E5' = 'SPE_E5_NOPSTNCONF'
                         'Microsoft_365_E5_(no_Teams)' = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
                         'O365_w/o_Teams_Bundle_M5'    = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing' }
        # cubic PR #95 P2: on a multi-E5 co-hold, prefer a candidate with a downgrade
        # target -- a bare first-match could pick the unmapped with-Calling-Minutes
        # spelling and degrade a real savings finding to the informational branch.
        $e5Candidates = @($ctx.SkuList | Where-Object { $_ -in $e5Suites })
        $userE5 = $e5Candidates | Where-Object { $noAudioMap.ContainsKey($_) } | Select-Object -First 1
        if (-not $userE5) { $userE5 = $e5Candidates | Select-Object -First 1 }
        if (-not $userE5) { return $null }

        # PSTN authority: PstnCallProfile (getPstnCalls) covers calling-plan calls AND
        # Audio Conferencing dial-in/dial-out rows, so any per-user PSTN activity means
        # the entitlement is in use. Absent/zero profile = confirmed-zero PSTN usage,
        # regardless of how many VoIP-only Teams meetings the user organizes.
        $pstnAvailable = ($tenant -and $tenant.ContainsKey('AvailableData') -and
                          @($tenant.AvailableData) -contains 'PstnData' -and
                          $tenant.ContainsKey('PstnCallProfile'))
        if ($pstnAvailable) {
            $pstnProfile = $null
            if ($tenant.PstnCallProfile.ContainsKey($ctx.UPN)) { $pstnProfile = $tenant.PstnCallProfile[$ctx.UPN] }
            # T1 (PR8): 250 keeps its own inline PSTN check (not the shared Test-HasPstnEvidence
            # helper) to avoid touching its pinned tests, so the Direct Routing count is folded
            # in HERE as well. getPstnCalls Total covers calling-plan + Audio Conferencing
            # dial-in; getDirectRoutingCalls (DirectRouting count) covers bring-your-own-SBC
            # calling. 250 already bails on ANY getPstnCalls activity (including calling-plan
            # calls that don't touch Audio Conferencing), so extending that conservative stance
            # to a demonstrably phone-active Direct Routing user is consistent -- do not
            # recommend dropping E5 telephony-adjacent entitlements from a user placing real
            # PSTN calls. An absent DirectRouting key reads as 0 (legacy/DR-not-collected).
            $pstnTotal = if ($pstnProfile) { [int]$pstnProfile.Total } else { 0 }
            $pstnDr    = if ($pstnProfile) { [int]$pstnProfile.DirectRouting } else { 0 }
            if (($pstnTotal + $pstnDr) -gt 0) { return $null }
            # Paging-truncation / DR-completeness guard (PR #84 cubic finding, extended by
            # Finding 1, cubic PR #108 round 2): a zero COMBINED count proves PSTN absence
            # only when the FULL PSTN picture was collected -- the calling-plan log complete
            # (Test-PstnDataComplete, CP-only) AND the Direct Routing log both loaded and
            # complete. A truncated DR log (this user's DR calls could sit in unread pages)
            # with a complete CP log leaves PstnDataComplete=$true, so gating on CP alone
            # would recommend the Audio Conferencing swap on UNMEASURED DR evidence. Mirror
            # the shared Test-HasPstnEvidence absence gate exactly (key-absent = legacy =
            # loaded+complete, the back-compat idiom) and, when any piece is missing, fall
            # back to the Teams proxy below exactly as the existing incomplete-CP branch does.
            $pstnComplete = Test-PstnDataComplete -Tenant $tenant
            $drLoaded     = (-not $tenant.ContainsKey('PstnDirectRoutingLoaded'))   -or ($tenant.PstnDirectRoutingLoaded   -eq $true)
            $drComplete   = (-not $tenant.ContainsKey('PstnDirectRoutingComplete')) -or ($tenant.PstnDirectRoutingComplete -ne $false)
            if (-not ($pstnComplete -and $drLoaded -and $drComplete)) { $pstnAvailable = $false }
        }
        if (-not $pstnAvailable) {
            # No PSTN data - use Teams calls + meetings organized as conservative proxy
            if ($ctx.TeamsCalls -gt 0 -or $ctx.TeamsMeetingsOrganized -gt 0) { return $null }
        }

        # Suppress when contradictory scenarios already fired (mirrors 180-E5VoiceShelfware --
        # TEAMS_UNBUNDLING swaps to a Teams-less E5 variant, NON_HUMAN_PREMIUM targets a
        # non-suite mailbox license; both are mutually exclusive SKU-swap targets for the
        # same license as the Audio Conferencing no-PSTN swap below).
        if ($priorResults.ContainsKey('NON_HUMAN_PREMIUM')) { return $null }
        if ($priorResults.ContainsKey('TEAMS_UNBUNDLING')) { return $null }

        # Suppress if already flagged for Tier 1 removal or E5 Voice already covers this
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('E5_VOICE') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }

        $e5Name = Resolve-SkuFriendlyName $userE5
        $e5Price = Get-SkuMonthlyPrice $userE5
        $rpDays = if ($tenant -and $tenant.ContainsKey('ReportPeriod')) { $tenant.ReportPeriod -replace '\D','' } else { '90' }
        # RC6 ord 81: getPstnCalls is hard-capped at 90 days regardless of -ReportPeriod
        # (PstnCollection.psm1 Get-PstnCallWindow) -- on a D180 run the PSTN-basis sentence
        # falsely claimed a 180-day zero-usage window when the real evidence only covers 90.
        # Use the REAL queried window (threaded via Get-PstnData -> orchestrator), not the
        # raw ReportPeriod token. The ActivityData-based fallback genuinely follows
        # -ReportPeriod, so it keeps using $rpDays unchanged.
        $pstnWindowDays = if ($tenant -and $tenant.ContainsKey('PstnWindowDays')) { $tenant.PstnWindowDays } else { 90 }
        # State the actual evidence basis: on the PSTN log the user may legitimately have
        # organized VoIP meetings -- the claim is zero PSTN usage, not zero meetings.
        $usageCtx = if ($pstnAvailable) {
            "no PSTN usage (no calling-plan calls and no Audio Conferencing dial-in) was recorded in the last $pstnWindowDays days"
        } else {
            "organized 0 meetings and made 0 Teams calls in the last $rpDays days"
        }
        # Map each E5 family to its no-PSTN-conferencing variant (SPE_E5 was previously
        # unmapped, zeroing out real savings).
        # ($noAudioMap hoisted above the SKU pick -- see the cubic P2 comment there.)
        $noAudioSku = if ($noAudioMap.ContainsKey($userE5)) { $noAudioMap[$userE5] } else { $null }
        $noAudioPrice = if ($noAudioSku) { Get-SkuMonthlyPrice $noAudioSku } else { [decimal]0 }
        $annualSave = if ($noAudioSku) { [math]::Round(($e5Price - $noAudioPrice) * 12, 2) } else { [decimal]0 }
        # Only emit the savings-bearing variant when there is a real positive delta --
        # identically-priced variants (e.g. ENTERPRISEPREMIUM vs its NOPSTN twin) would
        # otherwise produce "savings: EUR 0.00" text.
        # Adversarial-review MEDIUM: an unpriced held SKU (e.g. the with-Calling-Minutes
        # spelling, no pricing row) must not render a factually false "(EUR 0.00/mo)" --
        # omit the price parenthetical entirely (232's price-guard convention).
        $e5PriceLabel = if ($e5Price -gt 0) { " ($([char]0x20AC)$($e5Price.ToString('N2'))/mo)" } else { "" }
        if ($noAudioSku -and $noAudioPrice -gt 0 -and $annualSave -gt 0) {
            $noAudioName = Resolve-SkuFriendlyName $noAudioSku
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $e5Name$e5PriceLabel but $usageCtx. If PSTN dial-in capability is not required, $noAudioName ($([char]0x20AC)$($noAudioPrice.ToString('N2'))/mo) may be a better fit. Potential annual savings: $([char]0x20AC)$($annualSave.ToString('N2'))"
            $rec.Savings = $annualSave
        } else {
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $e5Name$e5PriceLabel which includes Teams Audio Conferencing (PSTN dial-in), but $usageCtx. If Audio Conferencing is not required, a license without this entitlement may be worth considering."
            $rec.Savings = 0
        }
        $rec.Confidence = 'Medium'; $rec.Tier = 2
        return $rec
    }
}
