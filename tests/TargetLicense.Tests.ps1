BeforeAll {
    $script:RepoRoot = Split-Path $PSScriptRoot -Parent
    # Production order: Helpers into the session + Initialize FIRST, then TargetLicense.
    # This makes TargetLicense's guard find Get-SkuMonthlyPrice already present (no nested
    # re-import), so its internal calls resolve to the SAME initialized Helpers instance.
    Import-Module "$script:RepoRoot\modules\Helpers.psm1" -Force -DisableNameChecking
    $script:Sku = Initialize-SkuData -ScriptRoot $script:RepoRoot -WarningAction SilentlyContinue
    Import-Module "$script:RepoRoot\modules\TargetLicense.psm1" -Force -DisableNameChecking
}

Describe 'TargetLicense module scaffold' {
    It 'imports and the Helpers dependency guard leaves Get-SkuMonthlyPrice resolvable with real prices' {
        (Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty
        (Get-SkuMonthlyPrice 'STANDARDPACK') | Should -Be ([decimal]8.70)
    }

    It 'exposes the section-3.4 locked disclaimer as an ASCII constant with no directive wording' {
        $d = InModuleScope TargetLicense { $script:TargetLicenseDisclaimer }
        $d | Should -BeLike 'Base-license view only.*'
        $d | Should -BeLike '*Do not add*Optimization Potential*'
        $d | Should -BeLike '*Committed = base moves this plan already packages*'
        $d | Should -Not -Match 'recommend'
        # ASCII-only: no byte above 0x7F (no em-dash, no EUR glyph, no smart quotes)
        (($d.ToCharArray() | Where-Object { [int][char]$_ -gt 127 }) | Measure-Object).Count | Should -Be 0
    }

    It 'dependency guard imports Helpers itself in a clean session (guard branch exercised)' {
        # Neither test above can fail if the guard block is deleted: BeforeAll imports Helpers
        # into THIS session BEFORE TargetLicense, so Get-SkuMonthlyPrice resolves from that
        # import no matter what the module does (the RED run passed test 1 with the module
        # absent entirely). A clean child pwsh holds no Helpers, so the guard's Import-Module
        # branch is the ONLY thing that can make the module's call sites resolve.
        #
        # Probe INSIDE TargetLicense's own session state, not the caller's: a nested import
        # without -Global is by design invisible to the caller, and that module scope is
        # exactly where the Get-SkuMonthlyPrice / Get-ComplianceNettingAddon call sites run.
        # Child-script idiom (not -Command) mirrors tests/ExcelWriter.Tests.ps1:749 and keeps
        # the interpolated path out of the shell's hands.
        $modPath = (Resolve-Path "$PSScriptRoot\..\modules\TargetLicense.psm1").Path
        $childPath = Join-Path ([System.IO.Path]::GetTempPath()) ("loa-tl-guard-{0}.ps1" -f [guid]::NewGuid().ToString('N').Substring(0, 8))
        $childBody = @'
# Precondition: prove the child session is genuinely clean before the import under test.
'PRE-HELPERS:' + [bool](Get-Module Helpers)
Import-Module '__MODPATH__' -DisableNameChecking -WarningAction SilentlyContinue
& (Get-Module TargetLicense) { 'GUARD-RESOLVES:' + [bool](Get-Command Get-SkuMonthlyPrice -ErrorAction SilentlyContinue) }
'@
        Set-Content -Path $childPath -Value $childBody.Replace('__MODPATH__', $modPath) -Encoding UTF8
        try {
            $probe = pwsh -NoProfile -NonInteractive -File $childPath
            $probe | Should -Contain 'PRE-HELPERS:False'
            $probe | Should -Contain 'GUARD-RESOLVES:True'
        } finally {
            Remove-Item $childPath -Force -ErrorAction SilentlyContinue
        }
    }
}

Describe 'Resolve-SkuCanonical' {
    It 'resolves a known alias to its canonical base' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            Resolve-SkuCanonical -Held 'MICROSOFT365_E3' -SkuData $Sku | Should -Be 'SPE_E3'
            Resolve-SkuCanonical -Held 'M365_F1_COMM'    -SkuData $Sku | Should -Be 'M365_F1'
            Resolve-SkuCanonical -Held 'Office_365_E3_(no_Teams)' -SkuData $Sku | Should -Be 'ENTERPRISEPACK'
        }
    }

    It 'returns the held partnumber unchanged when no alias exists' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            Resolve-SkuCanonical -Held 'SPE_E3' -SkuData $Sku | Should -Be 'SPE_E3'
            Resolve-SkuCanonical -Held 'NOT_A_REAL_SKU' -SkuData $Sku | Should -Be 'NOT_A_REAL_SKU'
        }
    }

    It 'is null-safe when SkuData or its alias map is absent' {
        InModuleScope TargetLicense {
            Resolve-SkuCanonical -Held 'SPE_E3' -SkuData $null | Should -Be 'SPE_E3'
            Resolve-SkuCanonical -Held 'SPE_E3' -SkuData @{} | Should -Be 'SPE_E3'
        }
    }
}

Describe 'Get-TlBaseClassification' {
    It 'classifies with-Teams enterprise + business + frontline bases with correct tier/teams/rank' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $std = Get-TlBaseClassification -Held 'STANDARDPACK' -Canonical 'STANDARDPACK' -SkuData $Sku
            $std.IsBase | Should -BeTrue; $std.Tier | Should -Be 'E1'; $std.Teams | Should -Be 'WithTeams'; $std.Rank | Should -Be 40

            $e5 = Get-TlBaseClassification -Held 'SPE_E5' -Canonical 'SPE_E5' -SkuData $Sku
            $e5.Tier | Should -Be 'E5'; $e5.Rank | Should -Be 60

            $f3 = Get-TlBaseClassification -Held 'SPE_F1' -Canonical 'SPE_F1' -SkuData $Sku
            $f3.Tier | Should -Be 'F3'; $f3.Teams | Should -Be 'WithTeams'

            $bs = Get-TlBaseClassification -Held 'O365_BUSINESS_PREMIUM' -Canonical 'O365_BUSINESS_PREMIUM' -SkuData $Sku
            $bs.Tier | Should -Be 'BusinessStandard'; $bs.Rank | Should -Be 40

            $exo = Get-TlBaseClassification -Held 'EXCHANGEENTERPRISE' -Canonical 'EXCHANGEENTERPRISE' -SkuData $Sku
            $exo.Tier | Should -Be 'ExoOnly'; $exo.Rank | Should -Be 5
        }
    }

    It 'detects no-Teams held spellings as NoTeams while tier comes from the canonical' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $e1nt = Get-TlBaseClassification -Held 'Office_365_E1_(no_Teams)' -Canonical 'STANDARDPACK' -SkuData $Sku
            $e1nt.Tier | Should -Be 'E1'; $e1nt.Teams | Should -Be 'NoTeams'

            $bsnt = Get-TlBaseClassification -Held 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' -Canonical 'O365_BUSINESS_PREMIUM' -SkuData $Sku
            $bsnt.Tier | Should -Be 'BusinessStandard'; $bsnt.Teams | Should -Be 'NoTeams'

            $e3nt = Get-TlBaseClassification -Held 'O365_w/o_Teams_Bundle_E3' -Canonical 'ENTERPRISEPACK' -SkuData $Sku
            $e3nt.Teams | Should -Be 'NoTeams'
        }
    }

    It 'classifies add-ons and identity suites as NOT base' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            (Get-TlBaseClassification -Held 'VISIOCLIENT' -Canonical 'VISIOCLIENT' -SkuData $Sku).IsBase | Should -BeFalse
            (Get-TlBaseClassification -Held 'Microsoft_365_Copilot' -Canonical 'Microsoft_365_Copilot' -SkuData $Sku).IsBase | Should -BeFalse
            (Get-TlBaseClassification -Held 'EMSPREMIUM' -Canonical 'EMSPREMIUM' -SkuData $Sku).IsBase | Should -BeFalse
        }
    }

    It 'design decision A: Unattended-License and Extra-Features spellings are NOT base class (never chosen as current_base)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Unattended-License is an RPA/automation E3 variant whose usage is invisible to activity
            # reports, and Extra-Features is an add-on with no Office/Exchange/Teams/Intune plan --
            # both are excluded from base classification even though the Unattended spelling alias-
            # resolves to an E3 base canonical (the classifier gates on the HELD spelling).
            (Get-TlBaseClassification -Held 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License' -Canonical 'SPE_E3' -SkuData $Sku).IsBase | Should -BeFalse
            (Get-TlBaseClassification -Held 'Microsoft_365_E3_Extra_Features' -Canonical 'Microsoft_365_E3_Extra_Features' -SkuData $Sku).IsBase | Should -BeFalse
        }
    }
}

Describe 'Resolve-CurrentBaseSku (section 2.0.1 pin tests)' {
    It 'a) drops add-ons: SPE_E3;VISIOCLIENT;Microsoft_365_Copilot -> base SPE_E3 only' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-CurrentBaseSku -AssignedSkus @('SPE_E3','VISIOCLIENT','Microsoft_365_Copilot') -SkuData $Sku
            $r.NoBase | Should -BeFalse
            $r.BaseSku | Should -Be 'SPE_E3'; $r.Tier | Should -Be 'E3'
            $r.MonthlyEUR | Should -Be ([decimal]39.67)
            $r.SecondaryBaseSku | Should -Be ''
        }
    }
    It 'b) suite beats EMS: ENTERPRISEPACK;EMSPREMIUM -> base ENTERPRISEPACK' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-CurrentBaseSku -AssignedSkus @('ENTERPRISEPACK','EMSPREMIUM') -SkuData $Sku
            $r.BaseSku | Should -Be 'ENTERPRISEPACK'; $r.Tier | Should -Be 'E3'; $r.SecondaryBaseSku | Should -Be ''
        }
    }
    It 'c) single base: STANDARDPACK -> STANDARDPACK / E1' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            (Resolve-CurrentBaseSku -AssignedSkus @('STANDARDPACK') -SkuData $Sku).Tier | Should -Be 'E1'
        }
    }
    It 'd) standalone EXO base: EXCHANGEENTERPRISE -> ExoOnly' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            (Resolve-CurrentBaseSku -AssignedSkus @('EXCHANGEENTERPRISE') -SkuData $Sku).Tier | Should -Be 'ExoOnly'
        }
    }
    It 'e) alias base priced on the held row: MICROSOFT365_E3 -> tier E3, price 39.67, canonical SPE_E3' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-CurrentBaseSku -AssignedSkus @('MICROSOFT365_E3') -SkuData $Sku
            $r.BaseSku | Should -Be 'MICROSOFT365_E3'; $r.Canonical | Should -Be 'SPE_E3'
            $r.Tier | Should -Be 'E3'; $r.MonthlyEUR | Should -Be ([decimal]39.67)
        }
    }
    It 'A6) multi-base picks the single highest tier and names the secondary, never sums' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-CurrentBaseSku -AssignedSkus @('STANDARDPACK','SPE_E5','VISIOCLIENT') -SkuData $Sku
            $r.BaseSku | Should -Be 'SPE_E5'; $r.MonthlyEUR | Should -Be ([decimal]61.04)
            $r.SecondaryBaseSku | Should -Be 'STANDARDPACK'
        }
    }
    It 'returns NoBase when only add-ons are held' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-CurrentBaseSku -AssignedSkus @('Microsoft_365_Copilot','VISIOCLIENT') -SkuData $Sku
            $r.NoBase | Should -BeTrue; $r.BaseSku | Should -Be ''
        }
    }
    It 'composed path: a DERIVED canonical still classifies the excluded E3 spellings as NOT base' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Drift guard. The design-decision-A test above hardcodes -Canonical, so a future
            # SkuData alias-map edit (e.g. adding SPE_E3_RPA1 -> SPE_E3) could silently re-base an
            # excluded spelling with no red test. Here the canonical is DERIVED via the resolver,
            # exactly as Resolve-CurrentBaseSku composes the two functions internally, so the
            # exclusion is pinned end to end for both named spellings: the Unattended one because
            # the classifier's HELD-spelling gate catches it, the Extra-Features one because it
            # alias-resolves to nothing and is absent from the tier map.
            foreach ($held in @('Microsoft_365_E3_EEA_(no_Teams)_Unattended_License','Microsoft_365_E3_Extra_Features')) {
                $canon = Resolve-SkuCanonical -Held $held -SkuData $Sku
                (Get-TlBaseClassification -Held $held -Canonical $canon -SkuData $Sku).IsBase | Should -BeFalse
                (Resolve-CurrentBaseSku -AssignedSkus @($held) -SkuData $Sku).NoBase | Should -BeTrue
            }
        }
    }
}

Describe 'Get-ResolvedSkuPrice' {
    It 'prices the held spelling when priced' {
        InModuleScope TargetLicense {
            $r = Get-ResolvedSkuPrice -Held 'MICROSOFT365_E3' -Canonical 'SPE_E3'
            $r.MonthlyEUR | Should -Be ([decimal]39.67); $r.Priced | Should -BeTrue
        }
    }
    It 'falls back to the canonical when the held spelling is unpriced' {
        InModuleScope TargetLicense {
            # The brief's original example ('Office_365_E3_(no_Teams)') is PRICED on master today
            # (19.79, added by PR #111), which would silently turn this into a held-first test.
            # Substituted per the brief's own drift note with a spelling that is genuinely unpriced:
            # the no-Audio-Conferencing E5 variant, which alias-resolves to a priced SPE_E5.
            # The precondition below is the drift guard -- if a future pricing sweep prices the held
            # row, this fails loudly here instead of quietly pinning the wrong branch.
            (Get-SkuMonthlyPrice 'Microsoft_365_E5_without_Audio_Conferencing') | Should -Be ([decimal]0) -Because 'the fallback branch is only exercised while the held spelling stays unpriced'
            $r = Get-ResolvedSkuPrice -Held 'Microsoft_365_E5_without_Audio_Conferencing' -Canonical 'SPE_E5'
            $r.MonthlyEUR | Should -Be ([decimal]61.04); $r.Priced | Should -BeTrue
        }
    }
    It 'reports Priced=$false and 0 when neither spelling is priced' {
        InModuleScope TargetLicense {
            $r = Get-ResolvedSkuPrice -Held 'NOT_A_REAL_SKU' -Canonical 'ALSO_NOT_REAL'
            $r.MonthlyEUR | Should -Be ([decimal]0); $r.Priced | Should -BeFalse
        }
    }
    It 'Resolve-CurrentBaseSku monthly equals Get-ResolvedSkuPrice for held/canonical pairs' {
        # Keep-in-sync pin (final-review F2). Resolve-CurrentBaseSku now CALLS this helper, so the
        # two pricing paths are one by construction; this pin is what keeps them one if anyone ever
        # re-inlines the logic. Asserts PATH AGREEMENT, not a specific number, across all three
        # shapes: priced held, unpriced held + priced canonical, and both unpriced.
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            foreach ($pair in @(
                @{ Held = 'MICROSOFT365_E3';                              Canonical = 'SPE_E3' }  # priced held
                @{ Held = 'Microsoft_365_E5_without_Audio_Conferencing';  Canonical = 'SPE_E5' }  # unpriced held + priced canonical
            )) {
                $viaResolved = (Get-ResolvedSkuPrice -Held $pair.Held -Canonical $pair.Canonical).MonthlyEUR
                $viaCurrent  = (Resolve-CurrentBaseSku -AssignedSkus @($pair.Held) -SkuData $Sku).MonthlyEUR
                $viaCurrent | Should -Be $viaResolved -Because "both pricing paths must agree for $($pair.Held)"
            }
            # both-unpriced shape: a NoBase held returns 0, matching Get-ResolvedSkuPrice's 0.
            (Resolve-CurrentBaseSku -AssignedSkus @('NOT_A_REAL_SKU') -SkuData $Sku).MonthlyEUR |
                Should -Be (Get-ResolvedSkuPrice -Held 'NOT_A_REAL_SKU' -Canonical 'ALSO_NOT_REAL').MonthlyEUR
        }
    }
}

Describe 'Get-UsageBaseTier (golden synthetic rows)' {
    It 'web-only + small mailbox + zero Teams -> F3 / NoTeams (right-sized under an E1 holder)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $row = [pscustomobject]@{ 'Uses Desktop Apps'=''; 'Mailbox Size (MB)'='1229'; 'Litigation Hold'='No'
                'Has Archive Mailbox'=''; 'Archive Status'=''; 'Teams: Team Chat'='0'; 'Teams: Private Chat'='0'
                'Teams: Calls'='0'; 'Teams: Meetings'='0'; 'Teams: Meetings Organized'='0'; 'Exchange: Sent'='4'; 'Exchange: Received'='30' }
            $u = Get-UsageBaseTier -UserRow $row -CurrentTier 'E1' -SkuData $Sku
            $u.Tier | Should -Be 'F3'; $u.Teams | Should -Be 'NoTeams'; $u.Blocked | Should -BeFalse
        }
    }
    It 'no mailbox + no email -> F1' {
        # TASK 13b REBASELINES THIS PIN (the one sanctioned rebaseline of the accuracy fold): the row
        # carries no OneDrive/SharePoint columns, so under R1 it cannot certify the zero-OD/zero-SP
        # conjuncts B1 requires -> it stops resolving to F1. Leave it as-is here; 13b rewrites it.
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $row = [pscustomobject]@{ 'Uses Desktop Apps'=''; 'Mailbox Size (MB)'='0'; 'Teams: Calls'='0'
                'Exchange: Sent'='0'; 'Exchange: Received'='0' }
            (Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku).Tier | Should -Be 'F1'
        }
    }
    It 'uses desktop Office -> floors at E3 (Enterprise)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $row = [pscustomobject]@{ 'Uses Desktop Apps'='Yes'; 'Mailbox Size (MB)'='500'; 'Teams: Calls'='9' }
            (Get-UsageBaseTier -UserRow $row -CurrentTier 'E5' -SkuData $Sku).Tier | Should -Be 'E5'  # E5 ceiling kept
            (Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku).Tier | Should -Be 'E3'
        }
    }
    It 'litigation hold blocks a sub-E3 downgrade and keeps current with a reason' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $row = [pscustomobject]@{ 'Uses Desktop Apps'=''; 'Mailbox Size (MB)'='500'; 'Litigation Hold'='Yes'
                'Teams: Calls'='0'; 'Exchange: Sent'='2'; 'Exchange: Received'='9' }
            $u = Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku
            $u.Tier | Should -Be 'E3'; $u.Blocked | Should -BeTrue; $u.BlockReason | Should -Match 'hold'
        }
    }
    It 'right-size-only: usage above current never upsells (heavy E1 user stays E1)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $row = [pscustomobject]@{ 'Uses Desktop Apps'='Yes'; 'Mailbox Size (MB)'='5000'; 'Teams: Calls'='40' }
            # desktop would imply E3 (rank 50) but current is E1 (rank 40) -> cap to E1
            (Get-UsageBaseTier -UserRow $row -CurrentTier 'E1' -SkuData $Sku).Tier | Should -Be 'E1'
        }
    }
    It 'infers Business family from CurrentTier and returns Business labels' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $row = [pscustomobject]@{ 'Uses Desktop Apps'=''; 'Mailbox Size (MB)'='4000'; 'Teams: Calls'='5' }
            (Get-UsageBaseTier -UserRow $row -CurrentTier 'BusinessStandard' -SkuData $Sku).Tier | Should -Be 'BusinessBasic'
        }
    }
    It 'never upsells a Business holder to Enterprise E5 (no Business E5 rung -- spec section 2.2 / testing list)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Heavy usage on a Business Premium/Standard holder must cap within the Business ladder
            # (or keep current) -- the ladder has no Business-E5 rung, so no Enterprise E5 upsell.
            $heavy = [pscustomobject]@{ 'Uses Desktop Apps'='Yes'; 'Mailbox Size (MB)'='90000'; 'Teams: Team Chat'='500'; 'Teams: Meetings'='200' }
            $bp = Get-UsageBaseTier -UserRow $heavy -CurrentTier 'BusinessPremium' -SkuData $Sku
            $bp.Tier | Should -Be 'BusinessPremium'          # capped at current (ceiling), never E5
            $bp.Tier | Should -Not -BeIn @('E5','SPE_E5','ENTERPRISEPREMIUM')
            $bs = Get-UsageBaseTier -UserRow $heavy -CurrentTier 'BusinessStandard' -SkuData $Sku
            $bs.Tier | Should -Not -BeIn @('E5','E3','SPE_E5','ENTERPRISEPREMIUM','ENTERPRISEPACK')  # stays within Business ladder
        }
    }
}
