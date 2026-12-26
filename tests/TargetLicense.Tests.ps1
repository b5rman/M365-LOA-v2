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
        (Get-SkuMonthlyPrice 'STANDARDPACK') | Should -Be (8.7d)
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

    It 'both T2a files are ASCII-only with no BOM (repo encoding contract)' {
        # File-level guard, not string-level. The disclaimer test above scans ONE constant, so an
        # em-dash or EUR glyph anywhere else -- a code comment, a block note, a test title -- passes
        # it unseen. The repo has been bitten twice by exactly that class: the em-dash sweep
        # (commit 6583b8e) and the post-processor BOM/#Requires interaction, where a cp1252 quote
        # byte inside an em-dash shattered parsing under PowerShell 5.1.
        foreach ($rel in @('modules\TargetLicense.psm1', 'tests\TargetLicense.Tests.ps1')) {
            $path = Join-Path $script:RepoRoot $rel
            $bytes = [System.IO.File]::ReadAllBytes($path)
            $bytes.Length | Should -BeGreaterThan 0 -Because "$rel must exist and be readable"
            # A UTF-8/UTF-16 BOM is itself non-ASCII, so the sweep below subsumes it -- checked
            # separately anyway so the failure message names the real cause.
            $bom = ($bytes.Length -ge 3 -and $bytes[0] -eq 0xEF -and $bytes[1] -eq 0xBB -and $bytes[2] -eq 0xBF) -or
                   ($bytes.Length -ge 2 -and (($bytes[0] -eq 0xFF -and $bytes[1] -eq 0xFE) -or ($bytes[0] -eq 0xFE -and $bytes[1] -eq 0xFF)))
            $bom | Should -BeFalse -Because "$rel must not carry a byte-order mark"
            @($bytes | Where-Object { $_ -gt 0x7F }).Count | Should -Be 0 -Because "$rel must be ASCII-only (use '--' for dashes and the word EUR, never the glyphs)"
        }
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
        # Child-script idiom (not -Command) mirrors the 'A STALE TagDisplay' It in tests/ExcelWriter.Tests.ps1 and keeps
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
            $r.MonthlyEUR | Should -Be (39.67d)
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
            $r.Tier | Should -Be 'E3'; $r.MonthlyEUR | Should -Be (39.67d)
        }
    }
    It 'A6) multi-base picks the single highest tier and names the secondary, never sums' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-CurrentBaseSku -AssignedSkus @('STANDARDPACK','SPE_E5','VISIOCLIENT') -SkuData $Sku
            $r.BaseSku | Should -Be 'SPE_E5'; $r.MonthlyEUR | Should -Be (61.04d)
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
    It 'tolerates a blank/whitespace entry in AssignedSkus without disturbing the winner' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # No other test in this Describe passes a blank to this function, which is why a lost
            # blank-entry guard here went unseen through a full review. Defence-in-depth: today a
            # blank flows to Resolve-SkuCanonical '' -> IsBase=$false and is dropped by the next
            # guard, so this pin documents the SHAPE contract rather than catching that guard's
            # removal. It fails loudly if a future classifier change ever lets '' read as base-class,
            # or if a blank starts throwing.
            { Resolve-CurrentBaseSku -AssignedSkus @('SPE_E3','   ','VISIOCLIENT') -SkuData $Sku } | Should -Not -Throw
            $r = Resolve-CurrentBaseSku -AssignedSkus @('SPE_E3','   ','VISIOCLIENT') -SkuData $Sku
            $r.BaseSku | Should -Be 'SPE_E3'
            $r.NoBase | Should -BeFalse
            $r.SecondaryBaseSku | Should -Be '' -Because 'a blank must never be ranked as a second base'
        }
    }
}

Describe 'Get-ResolvedSkuPrice' {
    It 'prices the held spelling when priced' {
        InModuleScope TargetLicense {
            $r = Get-ResolvedSkuPrice -Held 'MICROSOFT365_E3' -Canonical 'SPE_E3'
            $r.MonthlyEUR | Should -Be (39.67d); $r.Priced | Should -BeTrue
        }
    }
    It 'falls back to the canonical when the held spelling is unpriced' {
        InModuleScope TargetLicense {
            # The brief's original example ('Office_365_E3_(no_Teams)') is PRICED on master today
            # (19.79, added by PR #111), which would silently turn this into a held-first test.
            # Its replacement ('Microsoft_365_E5_without_Audio_Conferencing') was priced in turn by
            # the 2026-08-28 catalogue-gap pass (54.60) -- the drift guard below caught it exactly as
            # designed. Substituted again with a spelling that is genuinely unpriced today:
            # the E5 calling-minutes variant, which alias-resolves to a priced SPE_E5.
            # The precondition below is the drift guard -- if a future pricing sweep prices the held
            # row, this fails loudly here instead of quietly pinning the wrong branch.
            (Get-SkuMonthlyPrice 'SPE_E5_CALLINGMINUTES') | Should -Be ([decimal]0) -Because 'the fallback branch is only exercised while the held spelling stays unpriced'
            $r = Get-ResolvedSkuPrice -Held 'SPE_E5_CALLINGMINUTES' -Canonical 'SPE_E5'
            $r.MonthlyEUR | Should -Be (61.04d); $r.Priced | Should -BeTrue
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
            # Same drift guard as the fallback test above, duplicated deliberately rather than
            # relied upon from there: if a CSP sweep ever prices this row, the second pair below
            # silently degrades into a THIRD priced-held case and this It stops covering the
            # unpriced-held shape it claims to cover -- with every assertion still green.
            (Get-SkuMonthlyPrice 'SPE_E5_CALLINGMINUTES') | Should -Be ([decimal]0) -Because 'the unpriced-held shape below is only exercised while this spelling stays unpriced'
            foreach ($pair in @(
                @{ Held = 'MICROSOFT365_E3';                              Canonical = 'SPE_E3' }  # priced held
                @{ Held = 'SPE_E5_CALLINGMINUTES';                       Canonical = 'SPE_E5' }  # unpriced held + priced canonical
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
    It 'sparse row (no OneDrive/SharePoint columns) can no longer certify F1 -- unmeasured, not zero (R1/B1 rebaseline)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Rebaselined by the accuracy fold: this row measures no OneDrive or SharePoint signal at
            # all, so it cannot satisfy 080:198's zero-OD/zero-SP conjuncts. Correct behaviour -- the
            # pre-fold gate read "column absent" as "activity zero".
            $row = [pscustomobject]@{ 'Uses Desktop Apps'=''; 'Mailbox Size (MB)'='0'; 'Teams: Calls'='0'
                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            (Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku).Tier | Should -Not -Be 'F1'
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

Describe 'Accuracy fold -- Get-TargetLicenseBlockers + measured gates (R1/B1/A1/A2/B4/A6/A5/A3/A4)' {
    # HARNESS NOTE. The brief wrapped this whole Describe body in a single block-level
    # `InModuleScope TargetLicense { ... }`. That form resolves the module during Pester's
    # DISCOVERY phase -- before the file's BeforeAll has imported it -- so it aborts the container
    # with "No modules named 'TargetLicense' are currently loaded" and contributes ZERO tests.
    # Restructured onto the per-It InModuleScope idiom the rest of this file already uses (module
    # resolution happens at RUN time, after the import): the two fixture helpers live in BeforeAll
    # in TEST scope, and Get-BlkTier marshals the row + SkuData across the boundary itself.
    BeforeAll {
        function New-BlkRow {
            # A FULLY MEASURED baseline: every tier-gate column present and numeric, no missing
            # sources. Tests override only the axis under test. This is the deliberate opposite of
            # Task 13's sparse golden rows -- that sparseness is exactly what R1 refuses to read as 0.
            param([hashtable]$Over = @{})
            $base = @{
                'Uses Desktop Apps'='No'; 'Mailbox Size (MB)'='1229'
                'Litigation Hold'='No'; 'Has Archive Mailbox'='No'; 'Archive Status'=''
                'Teams: Team Chat'='0'; 'Teams: Private Chat'='0'; 'Teams: Calls'='0'
                'Teams: Meetings'='0'; 'Teams: Meetings Organized'='0'; 'Teams Platforms'='Web'
                'Exchange: Sent'='4'; 'Exchange: Received'='30'
                'OneDrive: Files'='0'; 'OneDrive: Synced'='0'; 'OneDrive: Shared'='0'
                'SharePoint: Files'='0'; 'SharePoint: Shared'='0'; 'SharePoint: Pages'='0'
                'Assigned Licenses'='SPE_E3'; 'Risk-based CA Policies'=''; 'Missing Data Sources'=''
                # A tenant read without Azure Virtual Desktop: a base that carries its access rights is held at its tier otherwise.
                'Azure Virtual Desktop Evidence'='Not set up'
            }
            foreach ($k in $Over.Keys) { $base[$k] = $Over[$k] }
            [PSCustomObject]$base
        }
        function Get-BlkTier {
            param([hashtable]$Over = @{}, [string]$Cur = 'E3', [string]$Base = 'SPE_E3')
            InModuleScope TargetLicense -Parameters @{ R = (New-BlkRow $Over); C = $Cur; B = $Base; S = $script:Sku } {
                param($R, $C, $B, $S)
                Get-UsageBaseTier -UserRow $R -CurrentTier $C -SkuData $S -CurrentBaseSku $B
            }
        }
    }

    # -- R1: blank is unmeasured, not zero ------------------------------------------------
        It 'R1: Get-TlMeasuredNumber returns $null for blank and [decimal]0 for a real zero' {
            InModuleScope TargetLicense {
                Get-TlMeasuredNumber ''    | Should -BeNullOrEmpty    # repo idiom for "returns null" (EntraCollection.Tests.ps1:40)
                Get-TlMeasuredNumber '   ' | Should -BeNullOrEmpty
                Get-TlMeasuredNumber '0'   | Should -Be ([decimal]0)
                Get-TlMeasuredNumber '12'  | Should -Be ([decimal]12)
                Get-TlNumber ''            | Should -Be ([decimal]0)   # coalescing sibling UNCHANGED (Task 16)
            }
        }
        It 'R1: Get-TlMeasuredSum is $null when ANY component column is unmeasured' {
            InModuleScope TargetLicense -Parameters @{ Blank = (New-BlkRow @{ 'OneDrive: Synced'='' }); Full = (New-BlkRow) } {
                param($Blank, $Full)
                $names = @('OneDrive: Files','OneDrive: Synced','OneDrive: Shared')
                Get-TlMeasuredSum -Row $Blank -Names $names | Should -BeNullOrEmpty
                Get-TlMeasuredSum -Row $Full  -Names $names | Should -Be ([decimal]0)
            }
        }
        It 'R1 root cause: a blank Mailbox Size carrying the MailboxUsage token is unmeasured -- never F1, target keeps current' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'=''; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'
                                'Missing Data Sources'='MailboxUsage' }
            $u.Tier       | Should -Not -Be 'F1'
            $u.Tier       | Should -Be 'E3'
            $u.Blocked    | Should -BeTrue
            $u.BlockCodes | Should -Contain 'UNMEASURED_SOURCE'
        }

        # -- B1: 080:198 parity ---------------------------------------------------------------
        It 'B1: zero email but real OneDrive activity is NOT F1 (the conjunct the pre-fold gate lacked)' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'; 'OneDrive: Files'='140' }).Tier | Should -Be 'F3'
        }
        It 'B1: zero email but real SharePoint activity is NOT F1' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'; 'SharePoint: Files'='60' }).Tier | Should -Be 'F3'
        }
        It 'B1: a 30 MB mailbox is NOT F1 -- the threshold is 5 MB, not 50' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='30'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }).Tier | Should -Be 'F3'
        }
        It 'B1: full parity passes -- zero email, zero OneDrive, zero SharePoint, measured 2 MB mailbox -> F1' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.Tier    | Should -Be 'F1'
            $u.Blocked | Should -BeFalse
        }
        It 'B1: an unmeasured OneDrive column cannot certify the zero-OneDrive conjunct -> not F1' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'; 'OneDrive: Files'='' }).Tier | Should -Not -Be 'F1'
        }

        # -- A1: unmeasured-source honesty (widened past EXOConfig) ----------------------------
        It 'A1: a missing EmailActivity source blocks the downgrade and names the source' {
            $u = Get-BlkTier @{ 'Missing Data Sources'='EmailActivity' }
            $u.Blocked     | Should -BeTrue
            $u.Tier        | Should -Be 'E3'
            $u.BlockCodes  | Should -Contain 'UNMEASURED_SOURCE'
            $u.BlockReason | Should -Match 'EmailActivity'
        }
        It 'A1: a missing EXOConfig source blocks a hold-blocked rung -- "no hold, no archive" cannot be certified' {
            (Get-BlkTier @{ 'Missing Data Sources'='EXOConfig' }).Blocked | Should -BeTrue
        }
        It 'A1 negative control: a fully measured row is NOT blocked and carries no codes' {
            $u = Get-BlkTier
            $u.Blocked    | Should -BeFalse
            $u.FloorTier  | Should -Be ''
            @($u.BlockCodes).Count | Should -Be 0
        }

        # -- A2: Teams-dependent add-on ENTITLEMENT floor ---------------------------------------
        It 'A2: an E3 holder with a standalone Teams Phone add-on and zero Teams counters never targets a no-Teams base' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; MCOEV; MCOMEETADV' }
            $u.Teams      | Should -Be 'WithTeams'      # entitlement floor -- NOT a usage claim
            $u.BlockCodes | Should -Contain 'TEAMS_ADDON_DEPENDENCY'
            $u.Review     | Should -BeTrue
        }
        It 'A2: PHONESYSTEM_VIRTUALUSER is a resource account, not a user add-on -- no floor' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; PHONESYSTEM_VIRTUALUSER' }
            $u.Teams      | Should -Be 'NoTeams'
            $u.BlockCodes | Should -Not -Contain 'TEAMS_ADDON_DEPENDENCY'
        }
        It 'A2: a co-held standalone Teams license keeps the add-ons based -- no floor' {
            (Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; MCOEV; Microsoft_Teams_EEA_New' }).Teams | Should -Be 'NoTeams'
        }
        It 'A2 applies on a SAME-TIER Teams move, not only on a rung downgrade (hoisted above the rank early return)' {
            # The A2 pins above all propose a rung downgrade, so all of them reach the floor through
            # the normal path. This is the shape that did NOT: a desktop E3 user right-sizes to E3
            # (candidate rank == current rank), the blockers' "no downgrade proposed -- nothing to
            # refuse" early return fired first, and A2 never ran. The Teams position is a separate
            # axis from the ladder rank, so with measured-zero Teams counters the target flipped to
            # the no-Teams E3 twin -- a real booked delta that strips the MCOEV holder's Teams base,
            # under a note asserting exactly that this is not offered.
            $u = Get-BlkTier @{ 'Uses Desktop Apps'='Yes'; 'Assigned Licenses'='SPE_E3; MCOEV' }
            $u.Tier       | Should -Be 'E3'                          # same tier: the rank axis is unchanged
            $u.Teams      | Should -Be 'WithTeams'
            $u.BlockCodes | Should -Contain 'TEAMS_ADDON_DEPENDENCY'
            $u.Blocked    | Should -BeFalse -Because 'this is a Teams-axis force, not a ladder block'
            $u.FloorTier  | Should -Be ''   -Because 'no rung floor is implied by a same-tier Teams force'

            # The consequence a faithful consumer must never reach: composing the module's own
            # resolver on this answer has to land a with-Teams partnumber.
            InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku; T = $u.Tier; P = $u.Teams } {
                param($Sku, $T, $P)
                (Resolve-TargetBaseSku -Tier $T -Teams $P -Family 'Enterprise' -CurrentCanonical 'SPE_E3' -SkuData $Sku).TargetSku |
                    Should -Be 'SPE_E3' -Because 'a Teams-dependent add-on holder must never be landed on a no-Teams base'
            }
        }

        # -- B4: target mailbox-quota upper bound -----------------------------------------------
        It 'B4: a mailbox above the E1 rung quota x buffer blocks the E1 target' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'='47000'; 'Exchange: Sent'='800'; 'Exchange: Received'='2000' }
            $u.Tier       | Should -Be 'E3'
            $u.Blocked    | Should -BeTrue
            $u.BlockCodes | Should -Contain 'MAILBOX_QUOTA'
        }
        It 'B4: the Business rung reads its OWN 100 GB quota via Get-MailboxQuotaGB (fails if 50 is hardcoded)' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'='47000'; 'Assigned Licenses'='SPB' } -Cur 'BusinessPremium' -Base 'SPB'
            $u.Tier       | Should -Be 'BusinessBasic'
            $u.BlockCodes | Should -Not -Contain 'MAILBOX_QUOTA'
        }
        It 'B4: the F-series 2 GB kiosk cap holds -- a 2100 MB mailbox never lands on an F rung' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='2100'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }).Tier | Should -Not -BeIn @('F1','F3')
        }

        # -- A6: Teams desktop honesty (evidence half only) -------------------------------------
        It 'A6: a Teams desktop client demotes an F-rung target to Review and emits its code' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'; 'Teams Platforms'='Web; Windows' }
            $u.Review     | Should -BeTrue
            $u.BlockCodes | Should -Contain 'TEAMS_DESKTOP_CLIENT'
            $u.Blocked    | Should -BeFalse
        }
        It 'A6: an EMPTY Teams Platforms column is unmeasured -- assert nothing, emit no code' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'; 'Teams Platforms'='' }).BlockCodes | Should -Not -Contain 'TEAMS_DESKTOP_CLIENT'
        }
        It 'A6 REJECTED-RULE guard: a Teams desktop client does NOT floor the target at E1 (F1 and F3 both include the Teams desktop client)' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'; 'Teams Platforms'='Windows' }
            $u.Tier      | Should -Be 'F1'
            $u.FloorTier | Should -Not -Be 'E1'
        }

        # -- A5: Cloud PC prerequisite FLOOR ----------------------------------------------------
        # Register item 9: on Microsoft 365 E3 or E5 the view follows card 080 (its GUARD 3). A Cloud PC Enterprise keeps Microsoft 365 E3, as a
        # block and never as a validated plan; from E5 the plan shown is E3. tests/RightSizingCardAgreement.Tests.ps1 runs the cards beside it.
        It 'A5: a Windows 365 Enterprise holder on Microsoft 365 E3 keeps the plan -- E1/F1 carry none of Intune + Entra P1 + Windows Enterprise' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; CPC_E_2C_8GB_128GB'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.FloorTier  | Should -Be 'E3'
            $u.Tier       | Should -Be 'E3'
            $u.Blocked    | Should -BeTrue
            $u.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
            $u.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        }
        It 'A5: on the Business ladder the Cloud PC floor is Business Premium' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPB; CPC_E_2C_8GB_128GB'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' } -Cur 'BusinessPremium' -Base 'SPB'
            $u.FloorTier | Should -Be 'BusinessPremium'
        }
        # -- A5 (FU-18): the floor follows the PREREQUISITE question, not the edition ----------
        # Windows 365 Frontline / Shared Use (Windows 365 Flex since May 2026) requires the same
        # Windows Enterprise + Intune + Entra ID P1 that Enterprise does, so a target rung
        # carrying none of them breaks the Cloud PC assignment identically. A floor only ever
        # RAISES the rung, so widening its trigger set is conservative by construction.
        # SYNTHETIC: Flex licences are pooled at tenant level and never appear on a user row in
        # the reference data (PR #189's own note) -- every Windows_365_S_* case is constructed.
        It 'A5 (FU-18): a Windows 365 Frontline / Shared Use holder raises the same floor as an Enterprise one' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; Windows_365_S_2vCPU_4GB_64GB'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.FloorTier  | Should -Be 'F3'
            $u.Tier       | Should -Be 'F3'
            $u.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
        }
        It 'A5 (FU-18): Windows 365 BUSINESS still raises NO floor -- Learn states it has no licensing prerequisites' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; CPC_B_2C_4RAM_128GB'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.BlockCodes | Should -Not -Contain 'VDI_OR_CLOUD_PC'
            $u.Tier       | Should -Be 'F1' -Because 'a Business Cloud PC must not push this seat off the rung its usage supports'
        }
        It 'A5 is not a keep-current block from Microsoft 365 E5 where card 080 booked the move -- a Cloud PC holder is right-sized to Microsoft 365 E3' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E5; CPC_E_2C_8GB_128GB'; 'Mailbox Size (MB)'='9000'; 'Savings Breakdown'='FRONTLINE=256.44' } -Cur 'E5' -Base 'SPE_E5'
            $u.Tier      | Should -Be 'E3'
            $u.FloorTier | Should -Be 'E3'
            $u.Blocked   | Should -BeFalse
            $u.BlockCodes | Should -Contain 'CLOUD_PC_PLAN'
        }
        It 'A5 keeps Microsoft 365 E5 where the row does not show that card 080 booked the move to E3: <Code>' -ForEach @(
            @{ Code = 'CLOUD_PC_E3_NOT_BOOKED'; Extra = @{ 'Savings Breakdown' = '' } }
            @{ Code = 'CLOUD_PC_E3_UNKNOWN'; Extra = @{} }
        ) {
            $u = Get-BlkTier (@{ 'Assigned Licenses'='SPE_E5; CPC_E_2C_8GB_128GB'; 'Mailbox Size (MB)'='9000' } + $Extra) -Cur 'E5' -Base 'SPE_E5'
            $u.Tier      | Should -Be 'E5'
            $u.FloorTier | Should -Be 'E5'
            $u.Blocked   | Should -BeTrue
            $u.BlockCodes | Should -Contain $Code
            $u.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        }
        It 'A5 stays a FLOOR below Microsoft 365 E3 -- an Office 365 E1 holder with a Cloud PC is still right-sized to F3' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='STANDARDPACK; CPC_E_2C_8GB_128GB'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' } -Cur 'E1' -Base 'STANDARDPACK'
            $u.Tier      | Should -Be 'F3'
            $u.FloorTier | Should -Be 'F3'
            $u.Blocked   | Should -BeFalse
            $u.BlockCodes | Should -Not -Contain 'CLOUD_PC_PLAN'
        }

        # -- A3 / A4: disclosure only (money deferred to v1.1) -----------------------------------
        It 'A3 disclosure only: an Intune-stripping target discloses and demotes, but the tier and delta are untouched' {
            $u = Get-BlkTier @{ 'Mailbox Size (MB)'='9000' }
            $u.Tier       | Should -Be 'E1'
            $u.Blocked    | Should -BeFalse
            $u.Review     | Should -BeTrue
            $u.BlockCodes | Should -Contain 'INTUNE_ENTITLEMENT'
        }
        It 'A3: a surviving co-held Intune provider suppresses the disclosure (third conjunct)' {
            (Get-BlkTier @{ 'Mailbox Size (MB)'='9000'; 'Assigned Licenses'='SPE_E3; INTUNE_A' }).BlockCodes | Should -Not -Contain 'INTUNE_ENTITLEMENT'
        }
        It 'contract: -CurrentBaseSku is LOAD-BEARING -- omitting it silently drops the A3 disclosure' {
            # Identical facts, one differing argument. A3 derives $curCanon from -CurrentBaseSku, so
            # an empty value makes "the current base provides Intune" unprovable and the disclosure
            # vanishes -- no throw, no warning, no code. That failure direction is the dangerous one
            # (a stripped entitlement goes undisclosed), which is why the contract is pinned as
            # behaviour here and stated on the parameter itself, rather than left to a comment.
            $facts = @{ 'Mailbox Size (MB)'='9000' }
            (Get-BlkTier $facts).BlockCodes |
                Should -Contain 'INTUNE_ENTITLEMENT' -Because 'the held base spelling is what proves the current base provides Intune'
            (Get-BlkTier $facts -Base '').BlockCodes |
                Should -Not -Contain 'INTUNE_ENTITLEMENT' -Because 'omitting the held base spelling disables the disclosure silently -- callers must always pass it'
        }
        It 'A4 disclosure only: risk-based CA on a P2-bundling base discloses the P2 strip, tier untouched' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='9000'
                                'Risk-based CA Policies'='Risky sign-in policy' } -Cur 'E5' -Base 'SPE_E5'
            $u.Blocked    | Should -BeFalse
            $u.Review     | Should -BeTrue
            $u.BlockCodes | Should -Contain 'RISK_CA_P2'
        }
        It 'A4: no risk-based CA in scope -> no disclosure even on a P2-bundling SPE_E5 base (the gate is the policy, not the bundle)' {
            (Get-BlkTier @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='9000' } -Cur 'E5' -Base 'SPE_E5').BlockCodes | Should -Not -Contain 'RISK_CA_P2'
        }

        It 'C3 risk gap discloses an unpriced and unconfirmed P2 requirement' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='9000'; 'Missing Data Sources'='EntraCARisk' } -Cur 'E5' -Base 'SPE_E5'
            $u.Review | Should -BeTrue
            $u.BlockCodes | Should -Contain 'RISK_CA_P2'
            $u.BlockReason | Should -Match 'could not be confirmed'
        }
        It 'A4 (audit finding 07): a risk-based scope that could not be confirmed discloses the P2 strip, and says the scope is unconfirmed' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='9000'; 'Missing Data Sources'='EntraCARoles; EntraRiskCARoles' } -Cur 'E5' -Base 'SPE_E5'
            $u.Blocked    | Should -BeFalse
            $u.Review     | Should -BeTrue
            $u.BlockCodes | Should -Contain 'RISK_CA_P2'
            $u.BlockReason | Should -Match 'could not be confirmed this run'
            # The general policy-scope token alone says nothing about a risk-based policy.
            (Get-BlkTier @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='9000'; 'Missing Data Sources'='EntraCARoles' } -Cur 'E5' -Base 'SPE_E5').BlockCodes | Should -Not -Contain 'RISK_CA_P2'
        }

        # -- E2: emit EVERY firing blocker, not just the first ----------------------------------
        It 'E2: a held + Cloud PC + Teams-desktop user loses none of its three reasons' {
            $u = Get-BlkTier @{ 'Litigation Hold'='Yes'; 'Teams Platforms'='Windows'
                                'Assigned Licenses'='SPE_E3; CPC_E_2C_8GB_128GB'
                                'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.BlockCodes | Should -Contain 'HOLD_UNESTABLISHED'
            $u.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC'
            $u.BlockCodes | Should -Contain 'TEAMS_DESKTOP_CLIENT'
            @($u.BlockCodes).Count | Should -BeGreaterOrEqual 3
            $u.BlockReason | Should -Match 'hold'          # Task 13's original pin still holds
        }
        It 'every block reason is ASCII and advisory (contract 1.1-1.3) -- all 13 note shapes' {
            # Covers the FULL set of emitted codes, not the 4 the first draft reached: a note added or
            # reworded on the four disclosure/floor shapes below was previously unswept, and those are
            # exactly the ones whose wording is longest. Each case asserts its own code FIRES before
            # asserting the reason's tone -- without that, a fixture that quietly stopped triggering
            # would leave this sweeping an empty string and passing.
            foreach ($case in @(
                @{ Code='LITIGATION_HOLD';        Over=@{ 'Litigation Hold'='Yes'; 'Mailbox Hold Evidence'='Confirmed: litigation hold' } }
                @{ Code='EDISCOVERY_HOLD';        Over=@{ 'Litigation Hold'='Yes'; 'Mailbox Hold Evidence'='Confirmed: eDiscovery hold' } }
                @{ Code='RETENTION_HOLD';         Over=@{ 'Litigation Hold'='Yes'; 'Mailbox Hold Evidence'='Confirmed: retention policy hold' } }
                @{ Code='HOLD_EXCLUSION_ONLY';    Over=@{ 'Litigation Hold'='Yes'; 'Mailbox Hold Evidence'='Policy exclusion only' } }
                @{ Code='HOLD_UNESTABLISHED';     Over=@{ 'Litigation Hold'='Yes' } }
                @{ Code='ARCHIVE_PRESENT';        Over=@{ 'Has Archive Mailbox'='Yes' } }
                @{ Code='UNMEASURED_SOURCE';      Over=@{ 'Missing Data Sources'='MailboxUsage' } }
                @{ Code='MAILBOX_QUOTA';          Over=@{ 'Mailbox Size (MB)'='47000' } }
                @{ Code='TEAMS_ADDON_DEPENDENCY'; Over=@{ 'Assigned Licenses'='SPE_E3; MCOEV' } }
                @{ Code='VDI_OR_CLOUD_PC';        Over=@{ 'Assigned Licenses'='SPE_E3; CPC_E_2C_8GB_128GB' } }
                @{ Code='TEAMS_DESKTOP_CLIENT';   Over=@{ 'Mailbox Size (MB)'='2'; 'Exchange: Sent'='0'
                                                          'Exchange: Received'='0'; 'Teams Platforms'='Windows' } }
                @{ Code='INTUNE_ENTITLEMENT';     Over=@{ 'Mailbox Size (MB)'='9000' } }
                @{ Code='RISK_CA_P2';             Cur='E5'; Base='SPE_E5'
                   Over=@{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='9000'
                           'Risk-based CA Policies'='Risky sign-in policy' } }
            )) {
                $cur  = if ($case.ContainsKey('Cur'))  { $case.Cur }  else { 'E3' }
                $base = if ($case.ContainsKey('Base')) { $case.Base } else { 'SPE_E3' }
                $u = Get-BlkTier $case.Over -Cur $cur -Base $base
                $u.BlockCodes  | Should -Contain $case.Code -Because "the $($case.Code) fixture must actually fire, or its note is never swept"
                $u.BlockReason | Should -Not -Match '[^\x00-\x7F]'
                $u.BlockReason | Should -Not -Match '(?i)recommend'
            }
        }

        # -- Controller-assigned fold items (recorded in the task report) ------------------------
        # (1) Teams-POSITION R1 migration. Task 13 summed the Teams counters with the COALESCING
        # reader, so a row carrying no Teams columns at all read as a measured zero -> 'NoTeams' ->
        # a no-Teams target base, stripping a Teams entitlement the audit never looked at (the
        # 090/081 failure class). Silence must never produce NoTeams.
        It 'R1-Teams: a row with NO Teams columns is unmeasured -- keeps the current Teams position, never NoTeams from silence' {
            InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
                param($Sku)
                $row = [pscustomobject]@{ 'Uses Desktop Apps'='No'; 'Mailbox Size (MB)'='1229'
                    'Exchange: Sent'='4'; 'Exchange: Received'='30' }
                (Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku -CurrentBaseSku 'SPE_E3').Teams |
                    Should -Be 'WithTeams'
                # An unknown current base also keeps Teams -- the conservative direction.
                (Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku).Teams | Should -Be 'WithTeams'
            }
        }
        It 'R1-Teams: a PARTIALLY measured Teams row is still unmeasured (one blank counter is enough)' {
            (Get-BlkTier @{ 'Teams: Private Chat'='' }).Teams | Should -Be 'WithTeams'
        }
        It 'R1-Teams: an already no-Teams current base keeps its no-Teams position when unmeasured' {
            InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
                param($Sku)
                $row = [pscustomobject]@{ 'Uses Desktop Apps'='No'; 'Mailbox Size (MB)'='1229'
                    'Exchange: Sent'='4'; 'Exchange: Received'='30' }
                (Get-UsageBaseTier -UserRow $row -CurrentTier 'E3' -SkuData $Sku `
                    -CurrentBaseSku 'Office_365_E3_(no_Teams)').Teams | Should -Be 'NoTeams'
            }
        }
        It 'R1-Teams positive: a fully measured row with real Teams activity is WithTeams' {
            (Get-BlkTier @{ 'Teams: Private Chat'='73' }).Teams | Should -Be 'WithTeams'
        }

        # (2) Archive Status must be ANCHORED -- an unanchored '(?i)active' substring match also
        # matches 'Inactive'/'NotActive', which would block a downgrade on the opposite fact.
        It 'Archive anchor: an Inactive archive status does NOT block (an unanchored match would)' {
            $u = Get-BlkTier @{ 'Archive Status'='Inactive'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.Blocked    | Should -BeFalse
            $u.BlockCodes | Should -Not -Contain 'ARCHIVE_PRESENT'
        }
        It 'Archive anchor: a real Active archive status DOES block a hold-blocked rung' {
            $u = Get-BlkTier @{ 'Archive Status'='Active'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.Blocked    | Should -BeTrue
            $u.BlockCodes | Should -Contain 'ARCHIVE_PRESENT'
        }
        It 'Archive-only path: an archive mailbox with NO litigation hold still blocks a sub-E3 rung' {
            $u = Get-BlkTier @{ 'Has Archive Mailbox'='Yes'; 'Litigation Hold'='No'; 'Mailbox Size (MB)'='2'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.Blocked    | Should -BeTrue
            $u.Tier       | Should -Be 'E3'
            $u.BlockCodes | Should -Contain 'ARCHIVE_PRESENT'
        }

        # (3) Direct reader-contract pins. Get-TlNumber is the COALESCING sibling and must stay
        # coalescing (Task 16 arithmetic depends on it); Get-TlCell normalises an absent column and
        # a null row to the empty string rather than throwing under Set-StrictMode -Version Latest.
        It 'reader contract: Get-TlNumber coalesces blanks and junk to 0 and keeps sign/thousands' {
            InModuleScope TargetLicense {
                Get-TlNumber ''      | Should -Be ([decimal]0)
                Get-TlNumber '0'     | Should -Be ([decimal]0)
                Get-TlNumber '1,229' | Should -Be ([decimal]1229)
                Get-TlNumber 'abc'   | Should -Be ([decimal]0)
                Get-TlNumber '-3'    | Should -Be ([decimal]-3)
            }
        }
        It 'reader contract: Get-TlCell returns empty for an absent column and for a null row' {
            InModuleScope TargetLicense {
                # Contract note: the shipped reader normalises an absent column / null row to the
                # EMPTY STRING (not $null) so every downstream -match / .Trim() is safe under
                # Set-StrictMode -Version Latest. Both forms are pinned so neither can drift.
                $row = [pscustomobject]@{ 'Mailbox Size (MB)'='7' }
                Get-TlCell $row 'No Such Column'     | Should -BeNullOrEmpty
                Get-TlCell $row 'No Such Column'     | Should -Be ''
                Get-TlCell $null 'Mailbox Size (MB)' | Should -BeNullOrEmpty
                Get-TlCell $row 'Mailbox Size (MB)'  | Should -Be '7'
            }
        }
        It 'reader contract: Get-TlMeasuredNumber keeps sign/thousands but refuses junk' {
            InModuleScope TargetLicense {
                Get-TlMeasuredNumber '1,229' | Should -Be ([decimal]1229)
                Get-TlMeasuredNumber '-3'    | Should -Be ([decimal]-3)
                Get-TlMeasuredNumber 'abc'   | Should -BeNullOrEmpty
            }
        }

    # -- C2: safety-floor conflict with the shipped scenario layer --------------------------------
    # Deliberately NOT "golden set parity with scenarios" -- full parity is out of scope, and
    # distilling eight scenarios into fixtures risks encoding a wrong reading (PR #100 precedent:
    # two tests pinned the wrong product name). These six assert ONE invariant only:
    #
    #     for the same facts, the model must never target BELOW the safe floor the corresponding
    #     scenario enforces. It MAY be stricter.
    #
    # So each is a Should -Not (or a floor-rank comparison) against the scenario's floor -- never a
    # Should -Be mirroring the scenario's own chosen output, which would fossilise a second copy of
    # the scenario layer's answer inside this module's tests.
    Context 'C2 -- never target below a shipped scenario floor' {
        BeforeAll {
            $script:TlRank = InModuleScope TargetLicense { $script:TlTierRank }
            $script:TlHoldBlocked = InModuleScope TargetLicense { $script:TlHoldBlockedTiers }
            # Read the quota the model itself will apply to the E1 rung, rather than hardcoding 50 --
            # 190's own gate is Get-MailboxQuotaGB-derived and the Business family already moved to
            # 100 GB once (July 2026 packaging).
            $script:TlE1CapMB = InModuleScope TargetLicense -Parameters @{ S = $script:Sku } {
                param($S)
                ((ConvertTo-StableDecimal (Get-MailboxQuotaGB -SkuData $S -Skus @($script:TlTierQuotaSku['E1'])))) * 1024 * $script:TlQuotaBuffer
            }
        }

        It 'C2-1 (080:198 F1 gate): any OneDrive or SharePoint activity keeps the target off F1' {
            # 080 requires zero OD AND zero SP before it will call anyone F1. Columns deliberately
            # different from the B1 pins above so this is not the same fixture twice.
            $zeroMail = @{ 'Mailbox Size (MB)'='1'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            (Get-BlkTier ($zeroMail + @{ 'OneDrive: Shared'='3' })).Tier   | Should -Not -Be 'F1'
            (Get-BlkTier ($zeroMail + @{ 'SharePoint: Pages'='11' })).Tier | Should -Not -Be 'F1'
        }

        It 'C2-2 (080 GUARD 4 / spec 2.6 kiosk cap): a mailbox over 2048 MB never lands on an F rung' {
            # Mutation-verified defence in depth: this invariant is upheld INDEPENDENTLY by the
            # >= 2048 tier branch in Get-UsageBaseTier AND by the kiosk leg of B4's quota gate in
            # Get-TargetLicenseBlockers. Removing either one alone keeps this green; removing both
            # fails it. Do not "simplify" one away on the grounds that the other covers it.
            foreach ($mb in @('2049', '9000')) {
                (Get-BlkTier @{ 'Mailbox Size (MB)'=$mb; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }).Tier |
                    Should -Not -BeIn @('F1','F3')
            }
        }

        It 'C2-3 (150:42-57 Windows 365 prerequisites): a Cloud PC holder never targets below the F3 floor' {
            # 150 requires Intune + Entra ID P1 + Windows Enterprise. E1 / Business Basic / F1 carry
            # none of them; F3 (SPE_F1) does, and Business Premium does on the Business ladder.
            # The Business leg holds a CPC_LVL spelling on purpose (PR #135 M-1 lockstep): the
            # original fixture's Windows_365_E_2C_8GB_128GB was a partnumber no catalogue edition
            # ever shipped (M-2), so it pinned a dead alternation instead of the floor.
            $facts = @{ 'Assigned Licenses'='SPE_E3; CPC_E_2C_8GB_128GB'; 'Mailbox Size (MB)'='1'
                        'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $script:TlRank[(Get-BlkTier $facts).Tier] | Should -BeGreaterOrEqual $script:TlRank['F3']

            $bizFacts = @{ 'Assigned Licenses'='SPB; CPC_LVL_2'; 'Mailbox Size (MB)'='1'
                           'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $script:TlRank[(Get-BlkTier $bizFacts -Cur 'BusinessPremium' -Base 'SPB').Tier] |
                Should -BeGreaterOrEqual $script:TlRank['BusinessPremium']
        }

        It 'C2-3b (PR #135 M-1): the level-based CPC_LVL Enterprise (Preview) spelling raises VDI_OR_CLOUD_PC like its CPC_E_ twin' {
            $u = Get-BlkTier @{ 'Assigned Licenses'='SPE_E3; CPC_LVL_2'; 'Mailbox Size (MB)'='1'
                                'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            $u.BlockCodes | Should -Contain 'VDI_OR_CLOUD_PC' -Because 'CPC_LVL_2 carries the same Enterprise service plan (CPC_2) as CPC_E_2C_8GB_128GB and has the same prerequisite floor'
        }

        It 'C2-4 (190 E3_TO_BP mailbox gate): a mailbox over the target rung quota x 0.9 never targets that rung' {
            # The fixture is DERIVED from the module's own quota + buffer on purpose, so this pin can
            # never hardcode 50 GB and can never be broken by a legitimate quota change (the Business
            # family already moved 50 -> 100 once). It therefore pins the GATE, not the constants:
            # mutation-verified to fail when the quota gate is removed, and deliberately insensitive
            # to the buffer VALUE -- that constant is pinned by the sibling B4 pins above, which use
            # a fixed 47000 MB and fail if either 0.9 or Get-MailboxQuotaGB is tampered with.
            $over = [string]([int]$script:TlE1CapMB + 1)
            (Get-BlkTier @{ 'Mailbox Size (MB)'=$over; 'Exchange: Sent'='800'; 'Exchange: Received'='2000' }).Tier |
                Should -Not -Be 'E1'
            # Non-vacuity control (NOT a scenario mirror): with the same shape just UNDER the cap the
            # E1 rung is reachable, so the assertion above is testing the quota gate and not some
            # unrelated guard that suppresses E1 for every row of this shape.
            $under = [string]([int]$script:TlE1CapMB - 1)
            (Get-BlkTier @{ 'Mailbox Size (MB)'=$under; 'Exchange: Sent'='800'; 'Exchange: Received'='2000' }).Tier |
                Should -Be 'E1'
        }

        It 'C2-5 (090 / 256 Teams-dependent add-on): a held calling/conferencing add-on floors Teams at WithTeams' {
            # SKUs deliberately different from the A2 pins (MCOEV / MCOMEETADV) -- the floor is the
            # whole MCOEV* / MCOPSTN* / MCOMEETADV* family, not the two literals already pinned.
            foreach ($addon in @('MCOPSTN1', 'MCOEV_FACULTY', 'MCOMEETADV_GOV')) {
                (Get-BlkTier @{ 'Assigned Licenses' = "SPE_E3; $addon" }).Teams |
                    Should -Be 'WithTeams' -Because "a held $addon needs a Teams-capable base"
            }
        }

        It 'C2-6 (050 / 120 / 255 hold + archive floor): a hold or an active archive never targets a hold-blocked rung' {
            $shape = @{ 'Mailbox Size (MB)'='1'; 'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0' }
            (Get-BlkTier ($shape + @{ 'Litigation Hold'='Yes' })).Tier   | Should -Not -BeIn $script:TlHoldBlocked
            (Get-BlkTier ($shape + @{ 'Archive Status'='Active' })).Tier | Should -Not -BeIn $script:TlHoldBlocked
            (Get-BlkTier ($shape + @{ 'Has Archive Mailbox'='Yes' }) -Cur 'BusinessPremium' -Base 'SPB').Tier |
                Should -Not -BeIn $script:TlHoldBlocked
        }
    }
}

Describe 'Resolve-TargetBaseSku (deterministic partnumber + priced-spelling reconciliation)' {
    It 'E3 with Teams: M365 lineage -> SPE_E3 (39.67), O365 lineage -> ENTERPRISEPACK (27.58)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $m = Resolve-TargetBaseSku -Tier 'E3' -Teams 'WithTeams' -Family 'Enterprise' -CurrentCanonical 'SPE_E3' -SkuData $Sku
            $m.TargetSku | Should -Be 'SPE_E3'; $m.ListMonthlyEUR | Should -Be (39.67d); $m.Priced | Should -BeTrue
            $o = Resolve-TargetBaseSku -Tier 'E3' -Teams 'WithTeams' -Family 'Enterprise' -CurrentCanonical 'ENTERPRISEPACK' -SkuData $Sku
            $o.TargetSku | Should -Be 'ENTERPRISEPACK'; $o.ListMonthlyEUR | Should -Be (27.58d)
        }
    }
    It 'E3 no Teams O365 reconciles to the PRICED spelling O365_w/o_Teams_Bundle_E3 (19.79)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-TargetBaseSku -Tier 'E3' -Teams 'NoTeams' -Family 'Enterprise' -CurrentCanonical 'ENTERPRISEPACK' -SkuData $Sku
            $r.TargetSku | Should -Be 'O365_w/o_Teams_Bundle_E3'; $r.ListMonthlyEUR | Should -Be (19.79d); $r.Priced | Should -BeTrue
        }
    }
    It 'E1 is O365-only for both lineages; no-Teams -> Office_365_E1_(no_Teams) (5.88)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            (Resolve-TargetBaseSku -Tier 'E1' -Teams 'WithTeams' -Family 'Enterprise' -CurrentCanonical 'SPE_E3' -SkuData $Sku).TargetSku | Should -Be 'STANDARDPACK'
            $nt = Resolve-TargetBaseSku -Tier 'E1' -Teams 'NoTeams' -Family 'Enterprise' -CurrentCanonical 'STANDARDPACK' -SkuData $Sku
            $nt.TargetSku | Should -Be 'Office_365_E1_(no_Teams)'; $nt.ListMonthlyEUR | Should -Be (5.88d)
        }
    }
    It 'F3 no Teams: O365 -> Office_365_F3_EEA_(no_Teams) (6.00), M365 -> Microsoft_365_F3_EEA_(no_Teams) (8.12)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            (Resolve-TargetBaseSku -Tier 'F3' -Teams 'NoTeams' -Family 'Enterprise' -CurrentCanonical 'DESKLESSPACK' -SkuData $Sku).TargetSku | Should -Be 'Office_365_F3_EEA_(no_Teams)'
            (Resolve-TargetBaseSku -Tier 'F3' -Teams 'NoTeams' -Family 'Enterprise' -CurrentCanonical 'SPE_E3' -SkuData $Sku).TargetSku | Should -Be 'Microsoft_365_F3_EEA_(no_Teams)'
        }
    }
    It 'Business Standard no Teams -> MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS (10.83)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $r = Resolve-TargetBaseSku -Tier 'BusinessStandard' -Teams 'NoTeams' -Family 'Business' -CurrentCanonical 'O365_BUSINESS_PREMIUM' -SkuData $Sku
            $r.TargetSku | Should -Be 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'; $r.ListMonthlyEUR | Should -Be (10.83d)
        }
    }
    It 'ExoOnly and unknown tiers return the current canonical (no lower rung)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            (Resolve-TargetBaseSku -Tier 'ExoOnly' -Teams 'WithTeams' -Family 'Enterprise' -CurrentCanonical 'EXCHANGEENTERPRISE' -SkuData $Sku).TargetSku | Should -Be 'EXCHANGEENTERPRISE'
        }
    }

    It 'BF-159: the O365-lineage no-Teams E5 target is the real Learn String ID, not the O365_ typo' {
        # Resolve-SkuFriendlyName returns the RAW partnumber on a miss (Helpers.psm1), and
        # the dashboard's rsSkuName mapper is a TOTAL lookup that likewise returns its key
        # unchanged -- so an emitted spelling absent from the catalogue prints verbatim on
        # the movers table and in the per-user evidence modal, violating the render contract
        # that no raw model token may reach a rendered page. 'O365_w/o_Teams_Bundle_E5' is
        # in NO part of M365SkuData.json (its E3 sibling, which IS a real String ID, is in
        # all four sections -- which is what proves this was a typo rather than a naming
        # convention). 090-TeamsUnbundling fixed the identical typo already.
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $t = (Resolve-TargetBaseSku -Tier 'E5' -Teams 'NoTeams' -Family 'Enterprise' -CurrentCanonical 'ENTERPRISEPACK' -SkuData $Sku).TargetSku
            $t | Should -Be 'Office_365_w/o_Teams_Bundle_E5'
            (Resolve-SkuFriendlyName $t) | Should -Not -Be $t -Because 'a target the catalogue cannot name renders as a raw partnumber on the remediation dashboard'
            (Resolve-SkuFriendlyName $t) | Should -Be 'Office 365 E5 EEA (no Teams)'
        }
    }

    It '2.2.3 drift pin: EVERY emitted no-Teams spelling is priced by its OWN row, not by the alias fallback' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # The spelling list is DERIVED from the switch itself -- every tier crossed with both
            # lineage seeds at Teams='NoTeams' -- so a renamed target is picked up automatically and
            # only the tier grid below is hand-maintained. -Family is inert (Get-UsageBaseTier already
            # baked family into $Tier); the semantically correct value is passed for readability only.
            $ladder = [ordered]@{
                'E5' = 'Enterprise'; 'E3' = 'Enterprise'; 'E1' = 'Enterprise'
                'F3' = 'Enterprise'; 'F1' = 'Enterprise'
                'BusinessPremium' = 'Business'; 'BusinessStandard' = 'Business'; 'BusinessBasic' = 'Business'
            }
            $spellings = [System.Collections.Generic.List[string]]::new()
            foreach ($tier in $ladder.Keys) {
                # An M365 canonical and an O365 canonical: the switch branches on lineage for E5/E3/F3.
                foreach ($cur in @('SPE_E3', 'ENTERPRISEPACK')) {
                    $t = (Resolve-TargetBaseSku -Tier $tier -Teams 'NoTeams' -Family $ladder[$tier] -CurrentCanonical $cur -SkuData $Sku).TargetSku
                    if ($spellings -notcontains $t) { [void]$spellings.Add($t) }
                }
            }
            # Vacuity guard: a broken derivation would leave the price loop below asserting nothing.
            $spellings.Count | Should -Be 11 -Because 'the switch emits 11 distinct no-Teams spellings -- a change here means a rung was added, dropped, or merged'

            foreach ($s in $spellings) {
                # Get-SkuMonthlyPrice is a DIRECT row lookup with no alias fallback. The module's own
                # Get-ResolvedSkuPrice does fall back to the WITH-Teams canonical (planCapabilityAliases
                # maps 10 of these 11), so a dropped or renamed no-Teams row would still report
                # Priced=$true while quoting the with-Teams price -- e.g. E5 no-Teams surfacing as
                # 61.04 instead of 53.25, presented to the customer as a confirmed figure. Asserting
                # .Priced inherits exactly that blindness; asserting the own row is what discriminates.
                Get-SkuMonthlyPrice $s | Should -BeGreaterThan 0 -Because "$s must carry its own M365SkuPricing.csv row, or the alias fallback silently quotes the with-Teams price as confirmed"
            }
        }
    }
}

Describe 'Get-TargetStackDisplay' {
    It 'returns the target base plus non-base retained add-ons, de-duplicated' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $s = Get-TargetStackDisplay -TargetBaseSku 'STANDARDPACK' -AssignedSkus @('SPE_E3','VISIOCLIENT','Microsoft_365_Copilot') -SkuData $Sku
            $s[0] | Should -Be 'STANDARDPACK'
            $s   | Should -Contain 'VISIOCLIENT'
            $s   | Should -Contain 'Microsoft_365_Copilot'
            $s   | Should -Not -Contain 'SPE_E3'    # a base-class SKU is represented by the target base, not retained
        }
    }
    It 'excludes every base-class SKU and keeps identity suites + add-ons as retained' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $s = Get-TargetStackDisplay -TargetBaseSku 'SPE_E3' -AssignedSkus @('SPE_E3','EMSPREMIUM','VISIOCLIENT') -SkuData $Sku
            $s | Should -Contain 'EMSPREMIUM'      # identity suite: not a base class -> retained
            $s | Should -Contain 'VISIOCLIENT'
            (@($s | Where-Object { $_ -eq 'SPE_E3' })).Count | Should -Be 1   # only the target-base entry, no dup
        }
    }
    It 'is base-only safe (target base alone, no add-ons)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $s = Get-TargetStackDisplay -TargetBaseSku 'STANDARDPACK' -AssignedSkus @('STANDARDPACK') -SkuData $Sku
            $s.Count | Should -Be 1
            $s[0]    | Should -Be 'STANDARDPACK'
        }
    }
    It 'de-duplicates a repeated non-base SKU (the Contains guard, which base-exclusion hides)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # The first test's title says "de-duplicated", but every SKU it repeats is base-class and
            # is dropped by the IsBase check BEFORE the Contains guard is consulted -- so that guard
            # is unexercised there (mutation-verified: deleting it leaves all three brief tests
            # green). A repeated ADD-ON is the only shape that reaches it.
            $s = Get-TargetStackDisplay -TargetBaseSku 'STANDARDPACK' -AssignedSkus @('VISIOCLIENT','VISIOCLIENT') -SkuData $Sku
            (@($s | Where-Object { $_ -eq 'VISIOCLIENT' })).Count | Should -Be 1
            $s.Count | Should -Be 2
        }
    }
    It 'surfaces a co-held Unattended-License spelling as retained (Task 10 held-spelling gate)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Get-TlBaseClassification gates IsBase on the HELD spelling, so the Unattended E3
            # variant is NOT base-class even though it alias-resolves to SPE_E3. It is a real,
            # separately-paid entitlement the user keeps, so it must appear as a retained add-on
            # rather than vanishing into the target base it happens to alias to.
            $unattended = 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License'
            $s = Get-TargetStackDisplay -TargetBaseSku 'STANDARDPACK' -AssignedSkus @('SPE_E3', $unattended) -SkuData $Sku
            $s | Should -Contain $unattended
            $s | Should -Not -Contain 'SPE_E3'
        }
    }
    It 'keeps [string[]] shape on a single-element stack (raw return, deliberately unwrapped)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Every other test in this Describe wraps the call in @(...), which re-boxes an unrolled
            # bare [string] straight back into an array -- so none of them can see this defect. Here
            # the return is captured RAW. A base-only user is the commonest shape, and without the
            # leading comma on the module's return the pipeline unrolls the 1-element array to a
            # bare [string]: .Count still reads 1 (scalars report Count 1), but [0] indexes into the
            # STRING and yields 'S', the SKU's first character, not the SKU.
            $raw = Get-TargetStackDisplay -TargetBaseSku 'STANDARDPACK' -AssignedSkus @('STANDARDPACK') -SkuData $Sku
            $raw -is [string[]] | Should -BeTrue -Because 'the leading-comma return must preserve array shape for a single-element stack'
            $raw.Count | Should -Be 1
            $raw[0] | Should -Be 'STANDARDPACK' -Because 'an unrolled bare [string] would index to its first character instead'
        }
    }
    It 'does not seed the stack with a blank target base (NoBase user)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # Reachable in production: Resolve-TargetBaseSku's default arm returns $CurrentCanonical
            # unchanged, so a NoBase user carries an empty TargetSku into here. A blank first element
            # would render as an empty base row in the T2b stack.
            $s = Get-TargetStackDisplay -TargetBaseSku '   ' -AssignedSkus @('VISIOCLIENT') -SkuData $Sku
            $s.Count | Should -Be 1
            $s[0] | Should -Be 'VISIOCLIENT' -Because 'the blank base must be skipped, so the first retained add-on lands at element 0'
        }
    }
    It 'skips a whitespace-only entry in AssignedSkus' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $s = Get-TargetStackDisplay -TargetBaseSku 'STANDARDPACK' -AssignedSkus @('VISIOCLIENT', '   ') -SkuData $Sku
            $s.Count | Should -Be 2
            $s | Should -Not -Contain ''
        }
    }
}

Describe 'Get-TargetTenantContext' {
    It 'classifies an Enterprise tenant and closes the Business gate above 250 arbitrage seats' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $rows = @(
                [pscustomobject]@{ SkuPartNumber='SPE_E3'; ConsumedUnits='800' },
                [pscustomobject]@{ SkuPartNumber='SPE_E5'; ConsumedUnits='50' }
            )
            $c = Get-TargetTenantContext -SkuRows $rows -SkuData $Sku
            $c.Family | Should -Be 'Enterprise'
            $c.CombinedArbitrageSeats | Should -BeGreaterThan 250
            $c.BusinessTargetsFeasible | Should -BeFalse
        }
    }
    It 'allows Business targets on a small tenant under the 250-seat gate' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $rows = @( [pscustomobject]@{ SkuPartNumber='O365_BUSINESS_PREMIUM'; ConsumedUnits='40' } )
            $c = Get-TargetTenantContext -SkuRows $rows -SkuData $Sku
            $c.CombinedArbitrageSeats  | Should -BeLessOrEqual 250
            $c.BusinessTargetsFeasible | Should -BeTrue
        }
    }
    It 'is empty-input safe (returns a shaped object, never throws)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $c = Get-TargetTenantContext -SkuRows @() -SkuData $Sku
            $c | Should -Not -BeNullOrEmpty
            $c.PSObject.Properties.Name | Should -Contain 'BusinessTargetsFeasible'
            $c.PSObject.Properties.Name | Should -Contain 'Family'
        }
    }
    It 'gates at exactly 250 seats -- 250 is eligible, 251 is not (250 gate, NOT the 300 hard cap)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            # The 850-seat and 40-seat cases above cannot tell '-le 250' apart from '-lt 250'
            # or from '-le 300'. This pins the boundary itself: 300 is Microsoft's hard
            # Business-family cap, 250 is the eligibility gate that keeps headroom under it
            # (Global Constraint 9 / 190-Arbitrage's contract).
            $at = Get-TargetTenantContext -SkuData $Sku -SkuRows @(
                [pscustomobject]@{ SkuPartNumber='O365_BUSINESS_PREMIUM'; ConsumedUnits='250' })
            $at.CombinedArbitrageSeats  | Should -Be 250
            $at.BusinessTargetsFeasible | Should -BeTrue -Because '250 is inclusive -- the gate is -le 250'

            $over = Get-TargetTenantContext -SkuData $Sku -SkuRows @(
                [pscustomobject]@{ SkuPartNumber='O365_BUSINESS_PREMIUM'; ConsumedUnits='251' })
            $over.CombinedArbitrageSeats  | Should -Be 251
            $over.BusinessTargetsFeasible | Should -BeFalse -Because 'one seat over closes the gate; the 300 cap is NOT the gate'
        }
    }
    It 'emits the exact types the T2b PlanContext consumes (string / int / real bool)' {
        InModuleScope TargetLicense -Parameters @{ Sku = $script:Sku } {
            param($Sku)
            $c = Get-TargetTenantContext -SkuData $Sku -SkuRows @(
                [pscustomobject]@{ SkuPartNumber='O365_BUSINESS_PREMIUM'; ConsumedUnits='40' })
            $c.Family                  | Should -BeOfType [string]
            $c.CombinedArbitrageSeats  | Should -BeOfType [int]
            # A real [bool], never a truthy string -- $PlanContext.BusinessTargetsFeasible is
            # branched on directly in T2b.
            $c.BusinessTargetsFeasible | Should -BeOfType [bool]
        }
    }
}

Describe 'Get-UserPopulation (population buckets -- spec 2.0)' {
    # The brief's Describe-level `InModuleScope` cannot be used here: Pester v5 executes a Describe
    # body at DISCOVERY, before this file's BeforeAll has imported the module, so it dies with "No
    # modules named 'TargetLicense' are currently loaded" -- and the run still reports "Failed: 0"
    # while silently skipping every test in the block (the exact count-is-the-real-check trap).
    # House idiom instead: InModuleScope INSIDE each It, with the row builder defined once into the
    # module's script scope by a BeforeAll so it is single-sourced and visible to all of them.
    BeforeAll {
        InModuleScope TargetLicense {
            function script:New-PopRow {
                param([hashtable]$Over = @{})
                $base = @{
                    'All Tags' = ''; 'Account Enabled' = 'True'; 'Mailbox Type' = 'UserMailbox'
                    'Admin Roles' = ''; 'Missing Data Sources' = ''
                }
                foreach ($k in $Over.Keys) { $base[$k] = $Over[$k] }
                [PSCustomObject]$base
            }
        }
    }

    It 'Get-RowField reads an absent column without throwing under StrictMode (the reason it exists)' {
        InModuleScope TargetLicense {
            # New-PopRow always carries all five columns, so no OTHER test in this block ever
            # reaches the absent-property branch -- and that branch is the whole point of the
            # function: an older run's CSV genuinely lacks columns a newer consumer asks for, and a
            # bare property read would throw under this module's Set-StrictMode -Version Latest.
            $sparse = [PSCustomObject]@{ 'All Tags' = 'DORMANT' }
            Get-RowField $sparse 'Mailbox Type'            | Should -Be ''
            Get-RowField $sparse 'Mailbox Type' 'fallback' | Should -Be 'fallback'
            Get-RowField $null   'All Tags'                | Should -Be ''
            Get-RowField $sparse 'All Tags'                | Should -Be 'DORMANT'
        }
    }

    It 'a plain enabled user-mailbox with activity data is Assessed' {
        InModuleScope TargetLicense {
            $r = Get-UserPopulation -UserRow (New-PopRow) -SkuData @{}
            $r.Population       | Should -Be 'Assessed'
            $r.ExclusionReason  | Should -Be ''
            $r.NotAssessedReason| Should -Be ''
        }
    }
    It 'Account Enabled False excludes as Disabled' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Account Enabled' = 'False' }) -SkuData @{}).ExclusionReason | Should -Be 'Disabled'
        }
    }
    It 'a disabled TAG excludes as Disabled even when Account Enabled reads True' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'All Tags' = 'INACTIVE_HOLD' }) -SkuData @{}).ExclusionReason | Should -Be 'Disabled'
        }
    }
    It 'Shared mailbox type excludes as Shared mailbox' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Mailbox Type' = 'SharedMailbox' }) -SkuData @{}).ExclusionReason | Should -Be 'Shared mailbox'
        }
    }
    It 'Room mailbox excludes as Room/equipment' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Mailbox Type' = 'RoomMailbox' }) -SkuData @{}).ExclusionReason | Should -Be 'Room/equipment'
        }
    }
    It 'DORMANT excludes as Dormant family; STALE_SIGNIN does NOT' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'All Tags' = 'DORMANT' }) -SkuData @{}).ExclusionReason | Should -Be 'Dormant family'
            (Get-UserPopulation -UserRow (New-PopRow @{ 'All Tags' = 'STALE_SIGNIN' }) -SkuData @{}).Population   | Should -Be 'Assessed'
        }
    }
    It 'ADMIN_REVIEW or non-empty admin roles excludes as Admin productivity review' {
        InModuleScope TargetLicense {
            # v1 admin policy (spec 2.0): admin accounts are excluded outright, target = current.
            # Low-privilege-admin right-sizing is deferred to v2 -- override only on an explicit ask.
            (Get-UserPopulation -UserRow (New-PopRow @{ 'All Tags' = 'ADMIN_REVIEW' }) -SkuData @{}).ExclusionReason | Should -Be 'Admin productivity review'
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Admin Roles' = 'Global Administrator' }) -SkuData @{}).ExclusionReason | Should -Be 'Admin productivity review'
        }
    }
    It 'DEVICE_ACCOUNT excludes as Device / kiosk' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'All Tags' = 'DEVICE_ACCOUNT' }) -SkuData @{}).ExclusionReason | Should -Be 'Device / kiosk'
        }
    }
    It 'exclusion wins over a would-be right-size (first match in table order)' {
        InModuleScope TargetLicense {
            # Disabled + Shared -> Disabled (earlier bucket)
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Account Enabled' = 'False'; 'Mailbox Type' = 'SharedMailbox' }) -SkuData @{}).ExclusionReason | Should -Be 'Disabled'
        }
    }
    It 'an exclusion outranks an insufficient-data blocker (Excluded, never NotAssessed)' {
        InModuleScope TargetLicense {
            # The buckets run first and return early, so a disabled row carrying a blocker token
            # must still read Excluded -- otherwise the same user is reported under two headings.
            $r = Get-UserPopulation -UserRow (New-PopRow @{ 'Account Enabled' = 'False'; 'Missing Data Sources' = 'ActiveUserDetail' }) -SkuData @{}
            $r.Population        | Should -Be 'Excluded'
            $r.ExclusionReason   | Should -Be 'Disabled'
            $r.NotAssessedReason | Should -Be ''
        }
    }
    It 'missing ActiveUserDetail -> NotAssessed with an insufficient-data reason (real column vocabulary)' {
        InModuleScope TargetLicense {
            $r = Get-UserPopulation -UserRow (New-PopRow @{ 'Missing Data Sources' = 'ActiveUserDetail; EXOConfig' }) -SkuData @{}
            $r.Population        | Should -Be 'NotAssessed'
            $r.NotAssessedReason | Should -BeLike 'insufficient data:*ActiveUserDetail*'
        }
    }
    It 'missing M365AppPlatform is the second real blocker' {
        InModuleScope TargetLicense {
            $r = Get-UserPopulation -UserRow (New-PopRow @{ 'Missing Data Sources' = 'M365AppPlatform' }) -SkuData @{}
            $r.Population        | Should -Be 'NotAssessed'
            $r.NotAssessedReason | Should -BeLike 'insufficient data:*M365AppPlatform*'
        }
    }
    It 'R3: an AvailableData token never appears on the CSV and must not be treated as a blocker' {
        InModuleScope TargetLicense {
            # 'ActivityData' is an in-process Get-AvailableDataTokens value -- it occurs on 0 rows of
            # every one of the 12 reference runs in output/ (3,362 to 3,392 rows each). Filtering on
            # it made the whole insufficient-data gate dead code, and the original fixture used the
            # same fabricated token, so the pin was green on a gate that could never fire.
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Missing Data Sources' = 'ActivityData' }) -SkuData @{}).Population | Should -Be 'Assessed'
        }
    }
    It 'a rung-relevant source alone stays Assessed -- Task 13b A1 holds the target at current instead' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Missing Data Sources' = 'MailboxUsage' }) -SkuData @{}).Population | Should -Be 'Assessed'
        }
    }
    It 'unmeasured EntraCA/ComplianceDLP alone does NOT force NotAssessed (user stays Assessed -- RC2 conservative-net path)' {
        InModuleScope TargetLicense {
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Missing Data Sources' = 'EntraCA; ComplianceDLP' }) -SkuData @{}).Population | Should -Be 'Assessed'
        }
    }
    It 'recognizes ArchiveSize vocabulary while an otherwise assessable row stays Assessed' {
        InModuleScope TargetLicense {
            $script:TlMissingSourceVocabulary | Should -Contain 'ArchiveSize'
            (Get-UserPopulation -UserRow (New-PopRow @{ 'Missing Data Sources' = 'ArchiveSize' }) -SkuData @{}).Population | Should -Be 'Assessed'
        }
    }
    It 'R3 drift guard: every insufficient-data blocker is a real Missing Data Sources token' {
        InModuleScope TargetLicense {
            # A comment cannot stop the R3 regression from coming back; this can. Each blocker must
            # be a member of the UserContext.psm1:284-305 vocabulary constant, so renaming a token
            # upstream -- or re-introducing an in-process AvailableData token, which is absent from
            # that constant by construction -- fails here instead of silently re-deadening the gate.
            $script:TlPopulationBlockers.Count | Should -BeGreaterThan 0
            foreach ($b in $script:TlPopulationBlockers) {
                $script:TlMissingSourceVocabulary | Should -Contain $b
            }
            $script:TlMissingSourceVocabulary | Should -Not -Contain 'ActivityData'
        }
    }
}

Describe 'Get-TargetComplianceAddon (directional net -- spec 2.4)' {
    # HARNESS NOTE (same class as the accuracy fold above): the brief wrapped this Describe body in a
    # single block-level `InModuleScope TargetLicense { ... }`. That form resolves the module during
    # Pester's DISCOVERY phase -- before the file's BeforeAll has imported it -- so it aborts the
    # container and contributes ZERO tests. Restructured onto the per-It idiom the rest of this file
    # uses: the fixture builder lives in BeforeAll in TEST scope, and Get-CompAddon marshals the row
    # and SkuData across the module boundary itself.
    #
    # Real prices, not fixtures, and both netted legs are priced non-zero on the shipping CSV
    # (AAD_PREMIUM 6.41, ATP_ENTERPRISE 1.73) -- so every "nets" assertion below is discriminating
    # rather than 0-equals-0. Verified against M365SkuData.json: SPE_E3 SuiteIncludes carries
    # AAD_PREMIUM + ATP_ENTERPRISE, ENTERPRISEPACK carries ATP_ENTERPRISE only, STANDARDPACK carries
    # neither, SPE_E5 carries INFORMATION_PROTECTION_COMPLIANCE, and EMS carries AAD_PREMIUM.
    BeforeAll {
        function New-CompRow {
            param([hashtable]$Over = @{})
            $base = @{
                'Assigned Licenses' = 'SPE_E3'; 'CA Policy Scope' = ''; 'DLP User Scope' = ''
                'MDO Policy Coverage' = ''; 'Missing Data Sources' = ''
            }
            foreach ($k in $Over.Keys) { $base[$k] = $Over[$k] }
            [PSCustomObject]$base
        }
        function Get-CompAddon {
            param([hashtable]$Over = @{}, [string]$Cur = 'SPE_E3', [string]$Tgt = 'STANDARDPACK')
            InModuleScope TargetLicense -Parameters @{ R = (New-CompRow $Over); C = $Cur; T = $Tgt; S = $script:Sku } {
                param($R, $C, $T, $S)
                Get-TargetComplianceAddon -UserRow $R -CurrentCanonical $C -TargetCanonical $T -SkuData $S
            }
        }
    }

    It 'SPE_E3 -> E1 with a measured CA policy nets Entra P1 (AAD_PREMIUM) into the target' {
        $r = Get-CompAddon @{ 'CA Policy Scope' = 'Require MFA' }
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'AAD_PREMIUM')
        $r.Parts      | Should -Contain 'Conditional Access (Entra ID P1)'
        $r.Review     | Should -BeFalse
    }
    It 'C3 general gap retains one P1 charge even with overlapping markers' -ForEach 'EntraCAGeneral','EntraCAGeneral; EntraCA' {
        $r = Get-CompAddon @{ 'Missing Data Sources'=$_; 'CA Policy Scope'=' ' }
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'AAD_PREMIUM')
        $r.Review | Should -BeTrue
    }
    It 'audit finding 07: a policy scope that is unknown for the account keeps Entra P1 conservatively, at Review' {
        $r = Get-CompAddon @{ 'Missing Data Sources' = 'EntraCARoles' }
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'AAD_PREMIUM')
        $r.Review     | Should -BeTrue
        (Get-CompAddon @{}).MonthlyEUR | Should -Be ([decimal]0) -Because 'the control: a measured empty scope adds nothing'
    }
    It 'a surviving co-held standalone AAD_PREMIUM SUPPRESSES the CA net (third conjunct)' {
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E3; AAD_PREMIUM'; 'CA Policy Scope' = 'Require MFA' }
        $r.MonthlyEUR | Should -Be ([decimal]0)
        $r.Parts      | Should -Not -Contain 'Conditional Access (Entra ID P1)'
    }
    It 'ENTERPRISEPACK (O365 E3) -> E1 nets MDO only -- current does not provide Entra P1' {
        # Directionality, not need: the row IS in CA scope, but ENTERPRISEPACK never bundled Entra P1,
        # so the move strips nothing and there is nothing to add back (Get-StandaloneEntraP1Note's fact).
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'ENTERPRISEPACK'; 'CA Policy Scope' = 'Require MFA'; 'MDO Policy Coverage' = 'Standard Preset' } 'ENTERPRISEPACK'
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
        $r.Parts      | Should -Be @('Defender for Office 365 coverage (MDO P1)')
    }
    It 'a BuiltInProtection entry alongside a real domain scope does NOT disqualify the MDO leg (the ^BuiltInProtection$ anchor only excludes the bare preset)' {
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'ENTERPRISEPACK'; 'MDO Policy Coverage' = 'BuiltInProtection; DomainScope:contoso.com' } 'ENTERPRISEPACK'
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')
        $r.Parts      | Should -Contain 'Defender for Office 365 coverage (MDO P1)'
    }
    It 'a BARE BuiltInProtection preset nets nothing -- it creates no MDO P1 licensing requirement (110 convention)' {
        # The negative twin of the pin above, and the case that actually fires on real data: on run
        # 20260728_175442 the ONLY two shapes present are '' (3,317 rows) and bare 'BuiltInProtection'
        # (75 rows). Without this, deleting the -notmatch clause outright still passes the pin above.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'ENTERPRISEPACK'; 'MDO Policy Coverage' = 'BuiltInProtection' } 'ENTERPRISEPACK'
        $r.MonthlyEUR | Should -Be ([decimal]0)
        $r.Parts      | Should -Not -Contain 'Defender for Office 365 coverage (MDO P1)'
    }
    It 'empty CA scope WITHOUT the EntraCA token = measured zero -> no CA net' {
        $r = Get-CompAddon
        $r.MonthlyEUR | Should -Be ([decimal]0)
        $r.Review     | Should -BeFalse
    }
    It 'EntraCA token present (unmeasured) -> conservative CA net + Review + disclosure' {
        $r = Get-CompAddon @{ 'Missing Data Sources' = 'EntraCA' }
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'AAD_PREMIUM')
        $r.Review     | Should -BeTrue
        $r.Notes      | Should -BeLike '*not measured*'
    }
    It 'DLP scope present -> money leg stays 0 and Review (blocked until sign-off) but the need is disclosed' {
        # 'Assigned Licenses' names the CURRENT base on purpose. Leaving the default 'SPE_E3' here
        # while passing -Cur 'SPE_E5' made SPE_E3 an accidental SURVIVING co-hold, so CA and MDO were
        # suppressed by the third conjunct rather than by the empty-scope path this test reads as
        # exercising -- two mechanisms hiding behind one 0.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E5'; 'DLP User Scope' = 'EU-PII [Teams Chat DLP,Endpoint DLP]' } 'SPE_E5'
        $r.MonthlyEUR | Should -Be ([decimal]0)
        $r.Review     | Should -BeTrue
        $r.Notes      | Should -BeLike '*DLP*'
    }
    It 'the blocked DLP leg is money-safe by CHOICE, not by accident -- the SKU carries a real price that is deliberately not booked' {
        # Section 10 row 7: the DLP add-back is disclosed but never priced until Bruno signs off.
        # INFORMATION_PROTECTION_COMPLIANCE is priced 10.40 on the shipping CSV, so a future edit that
        # folds the DLP leg into the netting call would move MonthlyEUR off 0 and fail here. Asserting
        # the price is non-zero FIRST is what makes the 0 below evidence of a decision.
        (Get-SkuMonthlyPrice 'INFORMATION_PROTECTION_COMPLIANCE') | Should -BeGreaterThan ([decimal]0)
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E5'; 'DLP User Scope' = 'EU-PII [Endpoint DLP]' } 'SPE_E5'
        $r.MonthlyEUR | Should -Be ([decimal]0)
    }
    It 'all three legs at once -- Parts is exactly CA, MDO, DLP in that order and only CA+MDO are priced' {
        $r = Get-CompAddon @{
            'Assigned Licenses' = 'SPE_E5'; 'CA Policy Scope' = 'Require MFA'
            'MDO Policy Coverage' = 'Standard Preset'; 'DLP User Scope' = 'EU-PII [Endpoint DLP]'
        } 'SPE_E5'
        $r.Parts | Should -Be @(
            'Conditional Access (Entra ID P1)',
            'Defender for Office 365 coverage (MDO P1)',
            'E5-tier compliance (DLP -- under review, EUR 0 booked)')
        # The DLP part is PRESENT while contributing nothing -- the money block proven end to end.
        $r.MonthlyEUR | Should -Be ((Get-SkuMonthlyPrice 'AAD_PREMIUM') + (Get-SkuMonthlyPrice 'ATP_ENTERPRISE'))
        $r.Review     | Should -BeTrue
    }
    It 'a surviving co-held STANDALONE Purview provider suppresses the DLP disclosure entirely' {
        # The DLP block books nothing, so its whole output is a factual claim -- and 'the target strips
        # E5-tier DLP' is false when the user keeps a Purview provider through the move. Standalone
        # INFORMATION_PROTECTION_COMPLIANCE takes Test-CoHeldProvider's canonical-equals-plan branch.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E5; INFORMATION_PROTECTION_COMPLIANCE'; 'DLP User Scope' = 'EU-PII [Endpoint DLP]' } 'SPE_E5'
        $r.Review     | Should -BeFalse
        $r.Notes      | Should -Not -BeLike '*DLP*'
        $r.Parts      | Should -Not -Contain 'E5-tier compliance (DLP -- under review, EUR 0 booked)'
        $r.MonthlyEUR | Should -Be ([decimal]0)
    }
    It 'a surviving co-held Purview SUITE suppresses the DLP disclosure (coverage-alias branch): <_>' -ForEach @('M365_PURVIEW_SUITE_BUSINESS', 'PURVIEW_SUITE_FLW', 'SPE_F5_COMP') {
        # Until 2026-10-13 these rows carried INFORMATION_PROTECTION_COMPLIANCE and reached the guard
        # through Test-CoHeldProvider's SuiteIncludes branch. The token is gone (none of them includes
        # the sellable Purview Suite; it made 070 book the suite as included in them), and the
        # coverage alias each carries to the suite is what says it provides what the suite provides.
        $r = Get-CompAddon @{ 'Assigned Licenses' = "SPE_E5; $_"; 'DLP User Scope' = 'EU-PII [Endpoint DLP]' } 'SPE_E5'
        $r.Review | Should -BeFalse
        $r.Notes  | Should -Not -BeLike '*DLP*'
        $r.Parts  | Should -Not -Contain 'E5-tier compliance (DLP -- under review, EUR 0 booked)'
    }
    It 'a surviving co-held F5 Security + Compliance suppresses the DLP disclosure through the F5 Compliance token its row names' {
        # Its row names SPE_F5_COMP (Learn: it carries all 21 of F5 Compliance's plans), whose coverage
        # alias is the Purview Suite -- the token-then-alias read of the SuiteIncludes branch.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E5; SPE_F5_SECCOMP'; 'DLP User Scope' = 'EU-PII [Endpoint DLP]' } 'SPE_E5'
        $r.Review | Should -BeFalse
        $r.Notes  | Should -Not -BeLike '*DLP*'
    }
    It 'CONTROL: a co-held licence with neither the token nor the alias leaves the DLP disclosure in place (Security and Compliance for FLW, whose row cannot name the suite)' {
        # BY DESIGN since 2026-10-13, disclosed: the add-on lacks four of the suite's plans on Learn, so
        # its row names neither the suite nor F5 Compliance, and it has no capability profile. No real
        # run holds it (0 of 40). This It is the control that the alias branch is what the three
        # cases above pass through.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E5; M365_SECURITY_COMPLIANCE_FOR_FLW'; 'DLP User Scope' = 'EU-PII [Endpoint DLP]' } 'SPE_E5'
        $r.Review | Should -BeTrue
        $r.Notes  | Should -BeLike '*DLP*'
    }

    # -- F3 (accuracy fold): a SURVIVING co-held provider suppresses the leg -----------------
    It 'F3: a surviving EMS co-hold provides Entra P1 -- the CA leg is NOT netted (RC4/PR #38 bug class)' {
        # The shipped bug this pins: an E3+EMS user keeps Entra P1 FROM EMS through an E3 -> E1 move,
        # so netting AAD_PREMIUM on top would bill the customer for a licence they still hold.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E3; EMS'; 'CA Policy Scope' = 'Require MFA' }
        $r.MonthlyEUR | Should -Be ([decimal]0)
        $r.Parts      | Should -Not -Contain 'Conditional Access (Entra ID P1)'
    }
    It 'F3: a surviving standalone AAD_PREMIUM co-hold suppresses the CA leg' {
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'SPE_E3; AAD_PREMIUM'; 'CA Policy Scope' = 'Require MFA'; 'Missing Data Sources' = 'EntraCA' }
        $r.MonthlyEUR | Should -Be ([decimal]0)   # survives even on the conservative unmeasured path
    }
    It 'F3: a surviving standalone ATP_ENTERPRISE co-hold suppresses the MDO leg' {
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'ENTERPRISEPACK; ATP_ENTERPRISE'; 'MDO Policy Coverage' = 'Standard Preset' } 'ENTERPRISEPACK'
        $r.MonthlyEUR | Should -Be ([decimal]0)
        $r.Parts      | Should -Not -Contain 'Defender for Office 365 coverage (MDO P1)'
    }
    It 'F3: a no-Teams spelling of the CURRENT base is the licence being replaced, not a surviving provider' {
        # The "surviving" filter compares CANONICALS for a money reason. Verified live against
        # M365SkuData.json: 'Microsoft_365_E3_(no_Teams)' aliases to SPE_E3 AND carries its own
        # SuiteIncludes entry containing AAD_PREMIUM. Comparing held spellings literally would leave
        # the base being REMOVED sitting in $heldOthers, where Test-CoHeldProvider reads it as an
        # independent provider and suppresses the CA leg -- under-booking the add-back and
        # OVERSTATING the saving on exactly the EEA/no-Teams tenants this repo keeps being bitten by.
        $r = Get-CompAddon @{ 'Assigned Licenses' = 'Microsoft_365_E3_(no_Teams)'; 'CA Policy Scope' = 'Require MFA' }
        $r.MonthlyEUR | Should -Be (Get-SkuMonthlyPrice 'AAD_PREMIUM')
        $r.Parts      | Should -Contain 'Conditional Access (Entra ID P1)'
    }
}

Describe 'Get-DeltaSlices (decomposition + negative-slice collapse -- spec 3.1)' {
    # HARNESS NOTE (third sighting of the same class -- see the two Describes above): the brief wrapped
    # this body in a single block-level `InModuleScope TargetLicense { ... }`, which resolves the module
    # during Pester's DISCOVERY phase (before the file's BeforeAll import) and contributes ZERO tests.
    # Restructured onto the per-It idiom; assertions byte-preserved. No fixture helper is needed here --
    # this function is pure arithmetic over two literal PSCustomObjects, so each It builds its own
    # inside the module scope with nothing to marshal across the boundary.
    It 'no Teams unbundle (WithTeams->WithTeams) yields ONE base-tier slice = whole delta' {
        InModuleScope TargetLicense {
            $cur = [PSCustomObject]@{ BaseSku='SPE_E3'; Tier='E3'; Teams='WithTeams'; MonthlyEUR=39.67d }
            $tgt = [PSCustomObject]@{ TargetSku='STANDARDPACK'; Tier='E1'; Teams='WithTeams'; ListMonthlyEUR=8.7d; IntermediateWithTeamsSku='STANDARDPACK'; IntermediateWithTeamsMonthlyEUR=8.7d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))
            $s.Count           | Should -Be 1
            $s[0].Kind         | Should -Be 'BaseTier'
            $s[0].MonthlyEUR   | Should -Be (30.97d)
            $s[0].RealizingTags| Should -Contain 'E3_TO_E1'
        }
    }
    It 'both slices non-negative -> two slices (BaseTier + TeamsUnbundle) summing to the delta' {
        InModuleScope TargetLicense {
            # E3 WithTeams (27.58) -> E1 NoTeams (5.88); intermediate = E1 WithTeams (8.70).
            $cur = [PSCustomObject]@{ BaseSku='ENTERPRISEPACK'; Tier='E3'; Teams='WithTeams'; MonthlyEUR=27.58d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_E1_(no_Teams)'; Tier='E1'; Teams='NoTeams'; ListMonthlyEUR=5.88d; IntermediateWithTeamsSku='STANDARDPACK'; IntermediateWithTeamsMonthlyEUR=8.7d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))
            $s.Count | Should -Be 2
            ($s | Where-Object Kind -eq 'BaseTier').MonthlyEUR      | Should -Be (18.88d)  # 27.58 - 8.70
            ($s | Where-Object Kind -eq 'TeamsUnbundle').MonthlyEUR | Should -Be (2.82d)   # 8.70 - 5.88
            ((ConvertTo-StableDecimal ($s | Measure-Object -Property MonthlyEUR -Sum).Sum))  | Should -Be (21.7d)  # 27.58 - 5.88
        }
    }
    It 'A1 flagship: a NEGATIVE Teams slice collapses to ONE slice = post-clamp total with union realizing tags' {
        InModuleScope TargetLicense {
            # STANDARDPACK (E1 WithTeams 8.70) -> Office_365_F3_EEA_(no_Teams) 6.00; intermediate F3 WithTeams = DESKLESSPACK 3.68.
            $cur = [PSCustomObject]@{ BaseSku='STANDARDPACK'; Tier='E1'; Teams='WithTeams'; MonthlyEUR=8.7d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_F3_EEA_(no_Teams)'; Tier='F3'; Teams='NoTeams'; ListMonthlyEUR=[decimal]6.00; IntermediateWithTeamsSku='DESKLESSPACK'; IntermediateWithTeamsMonthlyEUR=3.68d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))
            $s.Count            | Should -Be 1
            $s[0].Kind          | Should -Be 'Collapsed'
            $s[0].MonthlyEUR    | Should -Be (2.7d)
            $s[0].RealizingTags | Should -Contain 'TEAMS_UNBUNDLING'
            $s[0].RealizingTags | Should -Contain 'FRONTLINE'
        }
    }
    It 'post-clamp delta <= 0 (inversion) returns NO slices' {
        InModuleScope TargetLicense {
            # Office_365_E1_(no_Teams) 5.88 -> Office_365_F3_EEA_(no_Teams) 6.00 (raw -0.12).
            $cur = [PSCustomObject]@{ BaseSku='Office_365_E1_(no_Teams)'; Tier='E1'; Teams='NoTeams'; MonthlyEUR=5.88d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_F3_EEA_(no_Teams)'; Tier='F3'; Teams='NoTeams'; ListMonthlyEUR=[decimal]6.00; IntermediateWithTeamsSku='Office_365_F3_EEA_(no_Teams)'; IntermediateWithTeamsMonthlyEUR=[decimal]6.00 }
            @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0)).Count | Should -Be 0
        }
    }
    It 'compliance add-back folds into the base-tier slice only' {
        InModuleScope TargetLicense {
            $cur = [PSCustomObject]@{ BaseSku='SPE_E3'; Tier='E3'; Teams='WithTeams'; MonthlyEUR=39.67d }
            $tgt = [PSCustomObject]@{ TargetSku='STANDARDPACK'; Tier='E1'; Teams='WithTeams'; ListMonthlyEUR=8.7d; IntermediateWithTeamsSku='STANDARDPACK'; IntermediateWithTeamsMonthlyEUR=8.7d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly (6.1d))  # e.g. AAD_PREMIUM add-back
            $s.Count         | Should -Be 1
            $s[0].MonthlyEUR | Should -Be (24.87d)  # 39.67 - (8.70 + 6.10)
        }
    }
    It 'never emits a negative-amount slice' {
        InModuleScope TargetLicense {
            $cur = [PSCustomObject]@{ BaseSku='STANDARDPACK'; Tier='E1'; Teams='WithTeams'; MonthlyEUR=8.7d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_F3_EEA_(no_Teams)'; Tier='F3'; Teams='NoTeams'; ListMonthlyEUR=[decimal]6.00; IntermediateWithTeamsSku='DESKLESSPACK'; IntermediateWithTeamsMonthlyEUR=3.68d }
            foreach ($sl in @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))) { $sl.MonthlyEUR | Should -BeGreaterOrEqual ([decimal]0) }
        }
    }

    # -- Self-review additions (checklist: "sum of surviving slices == the clamped total it
    # decomposes -- to the cent -- pin it"). The brief pins that identity on the two-slice path only;
    # these two pin it on the OTHER path that can decompose (collapse) and on the construction-time
    # contract Tasks 20/21 consume. Both are money-load-bearing: Global Constraint 6 requires
    # X - Y = C + A by construction, which only holds if the slices a user contributes sum to that
    # user's own clamped delta on EVERY path.
    It 'a COLLAPSED slice still sums to the post-clamp total to the cent (never the un-collapsed 5.02 base slice)' {
        InModuleScope TargetLicense {
            # Discriminating by construction: the collapse case's base slice alone prices 5.02 while the
            # honest post-clamp total is 2.70. Emitting the decomposed base slice instead of the collapsed
            # total would OVERSTATE this user's contribution to X - Y by 2.32/mo -- so this pin fails on
            # exactly the bug the collapse exists to prevent.
            $cur = [PSCustomObject]@{ BaseSku='STANDARDPACK'; Tier='E1'; Teams='WithTeams'; MonthlyEUR=8.7d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_F3_EEA_(no_Teams)'; Tier='F3'; Teams='NoTeams'; ListMonthlyEUR=[decimal]6.00; IntermediateWithTeamsSku='DESKLESSPACK'; IntermediateWithTeamsMonthlyEUR=3.68d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))
            ((ConvertTo-StableDecimal ($s | Measure-Object -Property MonthlyEUR -Sum).Sum)) | Should -Be (2.7d)
        }
    }
    It 'on a TWO-slice move the add-back lands on the base slice only -- the Teams slice is untouched' {
        InModuleScope TargetLicense {
            # The brief's "folds into the base-tier slice only" pin runs on the single-slice path, where
            # there is no other slice to fold into -- so it cannot catch a misfold. This one can: with
            # both slices present, charging the 2.00 add-back to the Teams slice (or splitting it) leaves
            # the SUM correct while moving euros between slices, and Task 20 realizes the two slices off
            # DIFFERENT tag sets -- so a misfold silently reclassifies real money between Committed and
            # Additional. The tier change is what strips the bundled CA/MDO capability, never the Teams
            # position, so the base slice is the only honest home for it.
            $cur = [PSCustomObject]@{ BaseSku='ENTERPRISEPACK'; Tier='E3'; Teams='WithTeams'; MonthlyEUR=27.58d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_E1_(no_Teams)'; Tier='E1'; Teams='NoTeams'; ListMonthlyEUR=5.88d; IntermediateWithTeamsSku='STANDARDPACK'; IntermediateWithTeamsMonthlyEUR=8.7d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]2.00))
            $s.Count | Should -Be 2
            ($s | Where-Object Kind -eq 'BaseTier').MonthlyEUR      | Should -Be (16.88d)  # 27.58 - (8.70 + 2.00)
            ($s | Where-Object Kind -eq 'TeamsUnbundle').MonthlyEUR | Should -Be (2.82d)   # 8.70 - 5.88, add-back free
            ((ConvertTo-StableDecimal ($s | Measure-Object -Property MonthlyEUR -Sum).Sum))   | Should -Be (19.7d)  # 27.58 - 5.88 - 2.00
        }
    }
    It 'every slice is built UNREALIZED in the Additional bucket -- realization is stamped later by Build' {
        InModuleScope TargetLicense {
            # Task 20/21 contract. If a slice were ever born Realized, Build's stamping pass would have
            # nothing to overturn and the whole user's delta would land in Committed unread.
            $cur = [PSCustomObject]@{ BaseSku='ENTERPRISEPACK'; Tier='E3'; Teams='WithTeams'; MonthlyEUR=27.58d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_E1_(no_Teams)'; Tier='E1'; Teams='NoTeams'; ListMonthlyEUR=5.88d; IntermediateWithTeamsSku='STANDARDPACK'; IntermediateWithTeamsMonthlyEUR=8.7d }
            foreach ($sl in @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))) {
                $sl.Realized | Should -BeFalse
                $sl.Bucket   | Should -Be 'Additional'
                $sl.FromSku  | Should -Not -BeNullOrEmpty
                $sl.ToSku    | Should -Not -BeNullOrEmpty
            }
        }
    }

    # -- Task 20 controller-assigned pins. Both live here rather than in the Test-SliceRealized
    # Describe below because both assert Get-DeltaSlices OUTPUT -- but both exist for Task 20's sake:
    # the realization test reads a slice's amount and its RealizingTags and nothing else, so a wrong
    # amount or a leaked tag is only ever visible as money landing in the wrong bucket.
    It 'a COLLAPSED slice books the add-back too -- max(0, current - target - addon), never the add-back-free total' {
        InModuleScope TargetLicense {
            # The two add-back pins above both run on paths that emit the RAW slice arithmetic; the
            # collapse path emits $postClamp, computed separately at the top of the function, so
            # neither of them covers it. Discriminating by construction: dropping the add-back from
            # the collapsed total yields 2.70 (the amount the collapse pin above asserts), so this
            # It goes red on exactly that mutation while every other slice test stays green.
            $cur = [PSCustomObject]@{ BaseSku='STANDARDPACK'; Tier='E1'; Teams='WithTeams'; MonthlyEUR=8.7d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_F3_EEA_(no_Teams)'; Tier='F3'; Teams='NoTeams'; ListMonthlyEUR=[decimal]6.00; IntermediateWithTeamsSku='DESKLESSPACK'; IntermediateWithTeamsMonthlyEUR=3.68d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly (1.73d))  # real ATP_ENTERPRISE price
            $s.Count         | Should -Be 1
            $s[0].Kind       | Should -Be 'Collapsed'
            $s[0].MonthlyEUR | Should -Be (0.97d)   # 8.70 - (6.00 + 1.73)
        }
    }
    It 'a BaseTier slice is NOT realizable by TEAMS_UNBUNDLING, and IS realizable off the off-ladder EXO tag' {
        InModuleScope TargetLicense {
            # The two slices of a decomposed move are realized off DIFFERENT tag sets (spec 3.2), which
            # is the only thing keeping their euros apart: widening $baseRealizers with
            # $script:TL_TeamsTags would let a TEAMS_UNBUNDLING-only user's base slice read Committed
            # as well, moving the whole base-tier amount out of Additional on a package that never
            # proposed a tier change. The positive half pins the off-ladder EXO tag, which is in the
            # base set by design (a plan packaging EXO_ONLY_DOWNGRADE has realized the base move,
            # just further down than the model ladder goes).
            $cur = [PSCustomObject]@{ BaseSku='ENTERPRISEPACK'; Tier='E3'; Teams='WithTeams'; MonthlyEUR=27.58d }
            $tgt = [PSCustomObject]@{ TargetSku='Office_365_E1_(no_Teams)'; Tier='E1'; Teams='NoTeams'; ListMonthlyEUR=5.88d; IntermediateWithTeamsSku='STANDARDPACK'; IntermediateWithTeamsMonthlyEUR=8.7d }
            $s = @(Get-DeltaSlices -Current $cur -Target $tgt -AddOnMonthly ([decimal]0))
            $base = @($s | Where-Object Kind -eq 'BaseTier')[0]
            $base.RealizingTags | Should -Not -Contain 'TEAMS_UNBUNDLING'
            $base.RealizingTags | Should -Contain 'EXO_ONLY_DOWNGRADE'
        }
    }
}

Describe 'Test-SliceRealized (three-part realization -- spec 3.2)' {
    # HARNESS NOTE (fifth sighting of the same class -- see the four Describes above): the brief wrapped
    # this body in a single block-level `InModuleScope TargetLicense { ... }`, which Pester resolves
    # during DISCOVERY, before this file's BeforeAll import, so the container dies while the run still
    # reports "Failed: 0". Restructured onto the per-It idiom; assertions byte-preserved. The brief's
    # BeforeEach fixture is kept, only moved INSIDE the module session state so the per-It bodies below
    # read the very same slice object (New-TLSlice is module-private and cannot be called from test
    # scope anyway).
    BeforeEach {
        InModuleScope TargetLicense {
            $script:baseSlice = New-TLSlice -Kind 'BaseTier' -FromSku 'SPE_E3' -ToSku 'STANDARDPACK' -MonthlyEUR (30.97d) -RealizingTags @('E3_TO_E1','FRONTLINE','EXO_ONLY_DOWNGRADE')
        }
    }
    It 'realized when the savings-attribution tag is in the slice set and savings > 0' {
        InModuleScope TargetLicense {
            Test-SliceRealized -Slice $script:baseSlice -Tags @('E3_TO_E1') -RealizedSavingsTag 'E3_TO_E1' -RealizedSavingsEUR (371.64d) -SkuData @{} | Should -BeTrue
        }
    }
    It 'NOT realized when the attribution tag is outside the slice set (single-claimant went elsewhere)' {
        InModuleScope TargetLicense {
            Test-SliceRealized -Slice $script:baseSlice -Tags @('E3_TO_E1','INACTIVE_ADDON') -RealizedSavingsTag 'INACTIVE_ADDON' -RealizedSavingsEUR ([decimal]120) -SkuData @{} | Should -BeFalse
        }
    }
    It 'Savings=0 Review -> NOT realized (Additional)' {
        InModuleScope TargetLicense {
            Test-SliceRealized -Slice $script:baseSlice -Tags @('E3_TO_E1') -RealizedSavingsTag 'E3_TO_E1' -RealizedSavingsEUR ([decimal]0) -SkuData @{} | Should -BeFalse
        }
    }
    It 'CSV-only fallback: no attribution tag, but a realizing tag present + savings > 0 -> realized' {
        InModuleScope TargetLicense {
            Test-SliceRealized -Slice $script:baseSlice -Tags @('FRONTLINE') -RealizedSavingsTag '' -RealizedSavingsEUR (88.8d) -SkuData @{} | Should -BeTrue
        }
    }
    It 'CSV-only fallback with no realizing tag present -> NOT realized' {
        InModuleScope TargetLicense {
            Test-SliceRealized -Slice $script:baseSlice -Tags @('COPILOT') -RealizedSavingsTag '' -RealizedSavingsEUR (88.8d) -SkuData @{} | Should -BeFalse
        }
    }
    It 'collapsed slice realizes on its union set (Teams tag alone)' {
        InModuleScope TargetLicense {
            $col = New-TLSlice -Kind 'Collapsed' -FromSku 'STANDARDPACK' -ToSku 'Office_365_F3_EEA_(no_Teams)' -MonthlyEUR (2.7d) -RealizingTags @('E3_TO_E1','FRONTLINE','TEAMS_UNBUNDLING','EXO_ONLY_DOWNGRADE')
            Test-SliceRealized -Slice $col -Tags @('TEAMS_UNBUNDLING') -RealizedSavingsTag 'TEAMS_UNBUNDLING' -RealizedSavingsEUR ([decimal]12) -SkuData @{} | Should -BeTrue
        }
    }

    # -- Self-review additions. The brief's six cases cover the tag axes; these pin the two contract
    # facts Task 21 reads back (a real [bool], never a truthy array) and the one asymmetry the brief's
    # cases leave un-exercised.
    It 'returns a real [bool] on every path -- Task 21 branches on it directly' {
        InModuleScope TargetLicense {
            # $present is built with @(... | Where-Object ...), so returning it (or any array/count
            # expression) instead of a comparison would still be TRUTHY under Should -BeTrue while
            # being an Object[]. Task 21 assigns this to $realized and branches on it.
            (Test-SliceRealized -Slice $script:baseSlice -Tags @('E3_TO_E1') -RealizedSavingsTag 'E3_TO_E1' -RealizedSavingsEUR (371.64d) -SkuData @{}) | Should -BeOfType [bool]
            (Test-SliceRealized -Slice $script:baseSlice -Tags @('COPILOT')  -RealizedSavingsTag ''          -RealizedSavingsEUR (88.8d) -SkuData @{}) | Should -BeOfType [bool]
        }
    }
    It 'CSV-only fallback with a realizing tag present but ZERO booked savings -> NOT realized' {
        InModuleScope TargetLicense {
            # Found by mutation, not by reading: with the brief's six cases in place, replacing the
            # fallback's whole return with a bare $true still passed everything -- every CSV-fallback
            # case it pins books 88.80. Constraint 8's fallback is a CONJUNCTION (mapped non-hygiene
            # tag present AND Estimated Annual Savings > 0), and this is its second half: a hedged
            # Savings=0 Review row carries the tag but commits nothing, so its base candidate belongs
            # in Additional exactly as the attribution-tag path already pins.
            Test-SliceRealized -Slice $script:baseSlice -Tags @('FRONTLINE') -RealizedSavingsTag '' -RealizedSavingsEUR ([decimal]0) -SkuData @{} | Should -BeFalse
        }
    }
    It 'part 1 gates the attribution branch too: a row carrying NO realizing tag never realizes, whatever the attribution tag says' {
        InModuleScope TargetLicense {
            # HONEST TITLE (fix wave 1): this pins part 1, NOT "the attribution tag must be on the
            # row". The code deliberately does not enforce the latter -- Tags=@('FRONTLINE') with
            # -RealizedSavingsTag 'E3_TO_E1' and savings > 0 returns $true, since part 1 is satisfied
            # by FRONTLINE and part 2 only asks whether the attribution tag is in the SLICE set.
            # Attribution coherence (feeding the tag the plan actually packaged under) is the
            # caller's contract, gap#2 in Task 23, not this function's.
            # What the fixture below really exercises: INACTIVE_ADDON is in neither the slice set nor
            # any realizer set, so part 1 short-circuits BEFORE the attribution branch is reached --
            # the sibling fallback pin covers the same early return on the empty-attribution path only.
            Test-SliceRealized -Slice $script:baseSlice -Tags @('INACTIVE_ADDON') -RealizedSavingsTag 'E3_TO_E1' -RealizedSavingsEUR (371.64d) -SkuData @{} | Should -BeFalse
        }
    }
    It 'a HYGIENE tag with real savings never realizes, on a slice carrying EVERY realizer the constants define (Constraint 8 non-hygiene clause)' {
        InModuleScope TargetLicense {
            # Property lock, NOT a restatement of the constants' current contents -- so this slice is
            # deliberately built from the union of all three realizer sets rather than from
            # $script:baseSlice's explicit three-tag list. Mutation-proven necessary: with the
            # explicit fixture, adding STALE_SIGNIN to $script:TL_BaseTierTags left this test GREEN,
            # because the fixture never reads the constants (M8/M9 both survived, then both caught).
            # BIZ_BASIC_REVIEW and STALE_SIGNIN are RemediationActions.json "Hygiene": true actions --
            # always Savings=0 Review findings that the engine never lets absorb a paying user's
            # euros. Admitting one to any realizer set would let a hygiene row book its whole base
            # delta as Committed, i.e. as sellable, off an action nobody committed to. The savings
            # figure is deliberately non-zero so this can only fail on the tag axis.
            $allRealizers = @($script:TL_BaseTierTags + $script:TL_TeamsTags + $script:TL_OffLadderTags) | Select-Object -Unique
            $wide = New-TLSlice -Kind 'Collapsed' -FromSku 'SPE_E3' -ToSku 'STANDARDPACK' -MonthlyEUR (30.97d) -RealizingTags $allRealizers
            foreach ($hyg in @('BIZ_BASIC_REVIEW', 'STALE_SIGNIN')) {
                Test-SliceRealized -Slice $wide -Tags @($hyg) -RealizedSavingsTag '' -RealizedSavingsEUR (371.64d) -SkuData @{} | Should -BeFalse -Because "$hyg is a hygiene action and must never realize a base slice"
            }
        }
    }
}

Describe 'Build-TargetLicenseModel (money model + Appendix A -- spec 3.0/3.1/3.3)' {
    # HARNESS NOTE. Build-TargetLicenseModel is the module's FIRST exported function, so the Its below
    # call it directly in TEST scope -- no InModuleScope wrapper, and therefore none of the
    # discovery-time module-resolution breakage the four Describes above had to be restructured around.
    # The two private helpers this task adds (Get-TlMoney) are still probed with the per-It
    # InModuleScope idiom, since they are deliberately not exported.
    #
    # Real prices throughout (the file-level $script:Sku is Initialize-SkuData over the shipping
    # M365SkuData.json + M365SkuPricing.csv), so every money pin below is a real CSV row:
    # STANDARDPACK 8.70, SPE_E3 39.67, SPE_E5 61.04, DESKLESSPACK 3.68, SPE_F1 9.09, M365_F1 2.73,
    # Office_365_E1_(no_Teams) 5.88, Office_365_F3_EEA_(no_Teams) 6.00, Microsoft_365_F1_EEA_(no_Teams) 2.27.
    BeforeAll {
        # Fixture: the usage columns mirror the spec Appendix A profiles AND are FULLY MEASURED, the
        # same deliberate opposite of Task 13's sparse golden rows that New-BlkRow adopted. Two columns
        # the brief's sketch omitted are load-bearing and were added after tracing the classifier:
        #   * 'Teams: Meetings Organized' -- Get-TlMeasuredSum returns $null when ANY of its five Teams
        #     columns is absent, so without it every fixture row read "Teams unmeasured" and kept the
        #     current base's WithTeams position, which makes A1's no-Teams F3 target (and A3's
        #     no-Teams E1 target) unreachable.
        #   * the OneDrive / SharePoint / Exchange counters -- B1's F1 gate needs all four measured, so
        #     the F1 rung is unreachable without them (that is Task 13b's R1/B1 rebaseline working).
        # Exchange is deliberately NON-zero here so no fixture reaches F1 by accident; the one test
        # that wants F1 overrides it to a measured zero.
        function New-URow {
            param([hashtable]$Over = @{})
            $base = @{
                'User Principal Name'='u@x.com'; 'Display Name'='U'; 'Department'='D'
                'Account Enabled'='True'; 'Mailbox Type'='UserMailbox'; 'Admin Roles'=''
                'Assigned Licenses'='STANDARDPACK'; 'Annual License Cost (EUR)'='104.40'
                'All Tags'=''; 'Missing Data Sources'=''
                'CA Policy Scope'=''; 'DLP User Scope'=''; 'MDO Policy Coverage'=''
                'Risk-based CA Policies'=''
                'Estimated Annual Savings (EUR)'='0'
                'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Mailbox Size (MB)'='1229'
                'Litigation Hold'='No'; 'Has Archive Mailbox'='No'; 'Archive Status'=''
                'Teams: Team Chat'='0'; 'Teams: Private Chat'='0'; 'Teams: Calls'='0'
                'Teams: Meetings'='0'; 'Teams: Meetings Organized'='0'; 'Teams Platforms'='Web'
                'Exchange: Sent'='4'; 'Exchange: Received'='30'
                'OneDrive: Files'='0'; 'OneDrive: Synced'='0'; 'OneDrive: Shared'='0'
                'SharePoint: Files'='0'; 'SharePoint: Shared'='0'; 'SharePoint: Pages'='0'
                'Teams Intensity'='None'; 'Exchange Intensity'='Low'
                # Two complete call logs without a call: an E5 is held at its tier otherwise (audit finding 32).
                'Disabled Plans'=''; 'Telephone Activity Evidence'="No calls recorded $([char]0x2014) complete"
                # A tenant read without Azure Virtual Desktop: a base that carries its access rights is held at its tier otherwise.
                'Azure Virtual Desktop Evidence'='Not set up'
            }
            foreach ($k in $Over.Keys) { $base[$k] = $Over[$k] }
            [PSCustomObject]$base
        }
    }

    It 'A1 flagship: STANDARDPACK zero-Teams F3 target collapses to a single 2.70/mo slice' {
        # 'All Tags' carries FRONTLINE as well as the PlanContext attribution: Test-SliceRealized's
        # part 1 asks the ROW, so an attribution alone realizes nothing (and must not).
        $ctx = @{ Family='Enterprise'; BusinessTargetsFeasible=$false; RealizedSavingsTag='FRONTLINE'; RealizedSavingsEUR=32.4d }
        $m = Build-TargetLicenseModel -UserRow (New-URow @{ 'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='32.40' }) -SkuData $script:Sku -PlanContext $ctx
        $m.Population              | Should -Be 'Assessed'
        $m.CurrentBaseMonthlyEUR   | Should -Be (8.7d)
        $m.TargetBaseMonthlyEUR    | Should -Be ([decimal]6.00)
        $m.DeltaBaseMonthlyEUR     | Should -Be (2.7d)
        $m.DeltaBaseAnnualEUR      | Should -Be (32.4d)
        @($m.Slices).Count         | Should -Be 1
        $m.Slices[0].Kind          | Should -Be 'Collapsed'
        $m.Realization             | Should -Be 'Committed'
        $m.Evidence                | Should -Match 'EUR'
        $m.Evidence                | Should -Not -Match 'u@x\.com'    # identifier-free
        $m.Evidence                | Should -Not -Match '(?i)recommend'
    }
    It 'A2: E3 + idle Visio -- current_base is SPE_E3 alone (Visio not summed); base delta only' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3; VISIOCLIENT'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='E3_TO_E1; INACTIVE_ADDON'; 'Estimated Annual Savings (EUR)'='371.64' }
        $ctx = @{ Family='Enterprise'; BusinessTargetsFeasible=$false; RealizedSavingsTag='E3_TO_E1'; RealizedSavingsEUR=371.64d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.CurrentBaseSku        | Should -Be 'SPE_E3'
        $m.CurrentBaseMonthlyEUR | Should -Be (39.67d)   # NOT the whole stack
        $m.RetainedAddOns        | Should -Contain 'VISIOCLIENT'
        # BARE-consumption pin for Get-TargetStackDisplay's leading-comma return: @()-wrapping that
        # call NESTS it (measured: Count 1 holding a [string[]]), which turns the add-on filter into
        # one inner array and would fail both of these.
        @($m.RetainedAddOns)[0] | Should -BeOfType [string]
        $m.Realization           | Should -Be 'Committed'
    }
    It 'A3: E5 email-only realized by EXO_ONLY_DOWNGRADE -> off-ladder base slice (52.34 committed) + Teams remainder (2.82 additional)' {
        # Zero Teams -> the model unbundles the E1 target to Office_365_E1_(no_Teams) (5.88).
        # Whole-row delta is E5 -> E1-no-Teams = 61.04 - 5.88 = 55.16, decomposed as an off-ladder
        # base slice (61.04 - 8.70 = 52.34, the conservative ladder E1 WITH-Teams delta the EXO
        # package books, Committed) plus a Teams-unbundle remainder (8.70 - 5.88 = 2.82, Additional).
        $r = New-URow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Teams: Team Chat'='0'; 'Teams Intensity'='None'; 'Exchange Intensity'='High'; 'Mailbox Size (MB)'='40000'; 'All Tags'='EXO_ONLY_DOWNGRADE'; 'Estimated Annual Savings (EUR)'='628.08' }
        $ctx = @{ Family='Enterprise'; BusinessTargetsFeasible=$false; RealizedSavingsTag='EXO_ONLY_DOWNGRADE'; RealizedSavingsEUR=628.08d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.TargetTier          | Should -Be 'E1'
        $m.TargetTeams         | Should -Be 'NoTeams'
        $m.DeltaBaseMonthlyEUR | Should -Be (55.16d)   # 61.04 - 5.88 (whole row)
        $m.Realization         | Should -Be 'Committed'
        $m.Divergence          | Should -BeTrue
        ($m.Slices | Where-Object Realized).Kind | Should -Contain 'OffLadderBase'
        (@($m.Slices | Where-Object { $_.Kind -eq 'OffLadderBase' })[0]).MonthlyEUR | Should -Be (52.34d)  # 61.04 - 8.70
        (@($m.Slices | Where-Object { $_.Kind -eq 'TeamsUnbundle' -and -not $_.Realized })[0]).MonthlyEUR | Should -Be (2.82d)  # 8.70 - 5.88
        # X - Y = C + A still holds: 52.34 committed + 2.82 additional == 55.16.
        ((ConvertTo-StableDecimal ($m.Slices | Measure-Object -Property MonthlyEUR -Sum).Sum)) | Should -Be (55.16d)
    }
    It 'A4: FRONTLINE_RESCUE (E1) vs model F3 -> divergence flagged, C uses the conservative min' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Teams: Team Chat'='30'; 'Teams Intensity'='Medium'; 'Mailbox Size (MB)'='1500'; 'All Tags'='FRONTLINE_RESCUE'; 'Estimated Annual Savings (EUR)'='366.96' }
        $ctx = @{ Family='Enterprise'; BusinessTargetsFeasible=$false; RealizedSavingsTag='FRONTLINE_RESCUE'; RealizedSavingsEUR=366.96d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.TargetTier   | Should -Be 'F3'
        $m.Divergence   | Should -BeTrue
        $m.DivergenceNote | Should -Not -Be ''
        # min-of-deltas governs (spec 3.3): committed must be the CONSERVATIVE overlap, never a
        # silent full commit of the larger delta. Assert committed > 0 AND committed <= BOTH the
        # model's own F3 delta and the package-implied E1 delta (derive from real prices, no drift).
        # SCOPE, honestly: these are BOUNDS, so this test rules out the full-commit regression but
        # does NOT discriminate the min itself -- any smaller figure, including a wrongly-halved one,
        # satisfies both. The exact-equality pin lives on the FRONTLINE_DOWNGRADE test below
        # ('caps Committed at the F3-implied delta', Should -Be $f3Implied); this one is deliberately
        # left as bounds because its own model delta is net of a compliance add-back and the package
        # delta is gross, so an equality here would pin that gross-vs-net gap rather than the rule.
        $committed = ($m.Slices | Where-Object { $_.Bucket -eq 'Committed' } | Measure-Object -Property MonthlyEUR -Sum).Sum
        $curMonthly     = Get-SkuMonthlyPrice 'SPE_E3'          # current base
        $modelF3Delta   = $curMonthly - (Get-SkuMonthlyPrice 'SPE_F1')        # model target: F3 with Teams
        $packageE1Delta = $curMonthly - (Get-SkuMonthlyPrice 'STANDARDPACK')  # FRONTLINE_RESCUE packages to E1
        $committed | Should -BeGreaterThan ([decimal]0)
        $committed | Should -BeLessOrEqual $modelF3Delta        # cannot exceed the model's own saving
        $committed | Should -BeLessOrEqual $packageE1Delta      # nor the package-implied saving -> no silent full-commit
    }
    It 'A5: right-size-only -- heavy-desktop SPE_E5 keeps current, delta 0, no negative contribution' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Desktop Apps Used'='Word; Excel; Outlook'; 'Teams: Team Chat'='200'; 'Teams Intensity'='High' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
        $m.CorrectlySized      | Should -BeTrue
        $m.Realization         | Should -Be 'None'
        @($m.Slices).Count     | Should -Be 0
    }
    It 'A6: multi-SKU base isolation -- current_base = MICROSOFT365_E3 (39.67), add-ons retained on stack' {
        $r = New-URow @{ 'Assigned Licenses'='MICROSOFT365_E3; Microsoft_365_Copilot; VISIOCLIENT'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.CurrentBaseSku        | Should -Be 'MICROSOFT365_E3'
        $m.CurrentBaseMonthlyEUR | Should -Be (39.67d)
        $m.TargetStack           | Should -Contain 'Microsoft_365_Copilot'
        $m.TargetStack           | Should -Contain 'VISIOCLIENT'
    }
    It 'A7: price-inversion clamp -- Office_365_E1_(no_Teams) 5.88 vs F3 6.00 -> delta 0, validated' {
        $r = New-URow @{ 'Assigned Licenses'='Office_365_E1_(no_Teams)'; 'Annual License Cost (EUR)'='70.56'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Teams: Team Chat'='0'; 'Teams Intensity'='None'; 'Mailbox Size (MB)'='1200' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
        $m.Clamped             | Should -BeTrue
        $m.ClampReason         | Should -Be 'inversion'
        $m.CorrectlySized      | Should -BeTrue
        $m.Evidence            | Should -Match '(?i)validated'
    }
    It 'A2 forced stay is DependencyHeld, never CorrectlySized: the constraint decided it, not the usage' {
        # The exact shape T2a's same-tier A2 hoist created and nothing then classified: a desktop E3
        # user holding a standalone Teams Phone add-on with measured-zero Teams counters. Without the
        # force the target flips to the no-Teams E3 twin (a real delta); WITH it the Teams axis is
        # pinned to with-Teams, the target collapses back onto the current base, and the row lands in
        # the inversion clamp -- where it used to borrow CorrectlySized and read "validated" on the
        # card while inflating CorrectlySizedCount. Nothing about this account was validated.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3; MCOEV'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'
                         'Teams: Team Chat'='0'; 'Teams: Private Chat'='0'; 'Teams: Calls'='0'; 'Teams: Meetings'='0' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        # fixture preconditions -- a model change must not quietly stop producing this shape
        $m.CurrentBaseSku      | Should -Be 'SPE_E3'
        $m.TargetBaseSku       | Should -Be $m.CurrentBaseSku
        $m.BlockCodes          | Should -Contain 'TEAMS_ADDON_DEPENDENCY'
        $m.Clamped             | Should -BeTrue
        $m.ClampReason         | Should -Be 'inversion'   # unchanged: the clamp arm is the same arm
        # the ruling
        $m.DependencyHeld      | Should -BeTrue
        $m.CorrectlySized      | Should -BeFalse
        $m.Confidence          | Should -Be 'Review' -Because 'a constraint decided this, not the usage -- High would certify a judgement nobody made'
        $m.Evidence            | Should -Not -Match '(?i)validated'
        $m.Evidence            | Should -Match '(?i)Teams-dependent add-on'
        # identity of the money is untouched -- this reclassification moves no euros
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
        $m.DeltaBaseAnnualEUR  | Should -Be ([decimal]0)
    }
    It '2026-10-08 refresh: a held M365_TEAMS_PREMIUM pins the Teams base like the other Teams Premium spellings -- the no-Teams twin delta it used to book is gone' {
        # M365_TEAMS_PREMIUM (Microsoft's current "Microsoft Teams Premium" part number) joined
        # SkuData.TeamsPremiumSkus, which Get-TeamsDependentAddonNote reads, so the A2 floor now engages
        # for it. The same desktop E3 seat with measured-zero Teams counters books a real no-Teams twin
        # delta with no add-on (the control) and ZERO with either Teams Premium spelling: a euro figure
        # in this view moves DOWN for a seat holding the current part number, on purpose.
        $over = @{ 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'
                   'Teams: Team Chat'='0'; 'Teams: Private Chat'='0'; 'Teams: Calls'='0'; 'Teams: Meetings'='0' }
        $model = {
            param([string]$Lic)
            Build-TargetLicenseModel -UserRow (New-URow ($over + @{ 'Assigned Licenses'=$Lic })) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        }
        $control = & $model 'SPE_E3'
        $legacy  = & $model 'SPE_E3; Microsoft_Teams_Premium'
        $current = & $model 'SPE_E3; M365_TEAMS_PREMIUM'
        $control.DeltaBaseAnnualEUR | Should -BeGreaterThan ([decimal]0) -Because 'non-vacuity: with no add-on the seat really books the no-Teams twin delta'
        $control.DependencyHeld     | Should -BeFalse
        $legacy.DependencyHeld      | Should -BeTrue -Because 'non-vacuity: the older spelling already pins the base'
        $legacy.DeltaBaseAnnualEUR  | Should -Be ([decimal]0)
        $current.BlockCodes         | Should -Contain 'TEAMS_ADDON_DEPENDENCY'
        $current.DependencyHeld     | Should -BeTrue
        $current.DeltaBaseAnnualEUR | Should -Be ([decimal]0)
        $current.TargetBaseSku      | Should -Be $current.CurrentBaseSku
    }
    It 'A genuine no-change inversion WITHOUT the force keeps CorrectlySized + High (the reclassification is scoped)' {
        # Same clamp arm, no Teams-dependent add-on: nothing forced the stay, so the row really is
        # validated. If this went Review/DependencyHeld too, the new cohort would just be the old
        # CorrectlySized one under a gloomier name.
        $r = New-URow @{ 'Assigned Licenses'='Office_365_E1_(no_Teams)'; 'Annual License Cost (EUR)'='70.56'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Teams: Team Chat'='0'; 'Teams Intensity'='None'; 'Mailbox Size (MB)'='1200' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.ClampReason    | Should -Be 'inversion'
        $m.DependencyHeld | Should -BeFalse
        $m.CorrectlySized | Should -BeTrue
        $m.Confidence     | Should -Be 'High'
    }
    It 'A row carrying NO Teams columns at all is never dependency-held (unmeasured is not "supports less")' {
        # T3-26 review item. DependencyHeld renders a claim about the CUSTOMER'S USAGE -- "the
        # measured usage would support a lower base, a held add-on pins it" -- so it must never
        # fire off silence. A row with the Teams counters ABSENT (a trimmed CSV, a pre-T0 export,
        # a report that failed to download) has no measured Teams activity in either direction:
        # Get-UsageBaseTier keeps the position the current base already carries rather than
        # reading absence as zero, so the A2 force lands on a with-Teams answer and BINDS
        # NOTHING. The negative is the whole point -- the same row with the counters PRESENT and
        # zero is the sibling test above, which asserts DependencyHeld true.
        $row = New-URow @{ 'Assigned Licenses'='SPE_E3; MCOEV'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No' } |
               Select-Object -ExcludeProperty 'Teams: *'
        @($row.PSObject.Properties.Name) | Should -Not -Contain 'Teams: Team Chat' -Because 'the fixture is only meaningful if the columns really are absent'
        $m = Build-TargetLicenseModel -UserRow $row -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Population     | Should -Be 'Assessed' -Because 'absent Teams counters are not one of the whole-row usage reports that block assessment'
        $m.BlockCodes     | Should -Contain 'TEAMS_ADDON_DEPENDENCY' -Because 'the force IS engaged -- the add-on is held; this test is about whether it BOUND'
        $m.CurrentTeams   | Should -Be 'WithTeams'
        $m.TargetTeams    | Should -Be 'WithTeams' -Because 'silence must never be read as a no-Teams answer'
        $m.DependencyHeld | Should -BeFalse -Because 'nothing was measured, so nothing supports a claim that the usage supports less'
    }
    It 'The A2 force only flags a stay it actually CAUSED -- a real Teams user is validated, not dependency-held' {
        # ForceWithTeams is engaged on ANY holder of a Teams-dependent add-on, including one whose own
        # Teams usage already put them at with-Teams. There the force changed nothing, so the stay is
        # genuine -- and the card's claim ("usage supports less, the add-on requires with-Teams") would
        # be FALSE. Flagging on the raw flag rather than on it having BOUND is the trap this pins.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3; MCOEV'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'
                         'Teams: Team Chat'='200'; 'Teams Intensity'='High' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.BlockCodes     | Should -Contain 'TEAMS_ADDON_DEPENDENCY' -Because 'the force IS engaged on this row'
        $m.DependencyHeld | Should -BeFalse -Because 'the user is already a with-Teams user -- the force changed nothing'
        $m.CorrectlySized | Should -BeTrue
    }
    # TITLE NOTE: the brief's wording for this test read "current - (targetList + addon) < 0 with
    # addon > 0". Pester 5 EXPANDS anything between angle brackets in an It name as a -ForEach
    # template placeholder, so that title became the unparseable '$($ 0 with addon )' and the test
    # died with "The term '$' is not recognized" before its body ran at all. Same assertion, angle
    # brackets spelled out.
    It 'contrived close-tier -- addback is near-unreachable at real prices: current minus (targetList + addon) goes negative while the addon is non-zero -> addback clamp, Review, NOT correctly sized' {
        # Real Enterprise deltas dwarf the ~8 EUR of CA+MDO add-ons, so the addback branch never
        # fires on live prices (see the "Section 2.4 tier bump -- DEFERRED (v1)" out-of-scope note).
        # Force it by mocking the netting helper AS SEEN INSIDE the module so the retained add-on
        # exceeds the tier saving; SPE_E3 with a measured CA scope keeps the add-back semantically real.
        Mock -ModuleName TargetLicense Get-ComplianceNettingAddon {
            @{ MonthlyAddon = [decimal]999; DepParts = @('Conditional Access (Entra ID P1)') }
        }
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'Mailbox Size (MB)'='5000'; 'CA Policy Scope'='Require MFA' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
        $m.Confidence          | Should -Be 'Review'
        $m.CorrectlySized      | Should -BeFalse
        $m.ClampReason         | Should -Be 'addback'
        $m.Evidence            | Should -Match 'not cost-effective'
    }
    It 'D2 consolidation: a SUITE_INVERSION E3 user with a model E3->E1 downgrade lands in Additional with a divergence note (nothing double-added)' {
        # SUITE_INVERSION is a D2 tag (consolidation up/sideways). The usage model still identifies an
        # E1 base downgrade, but a D2 tag is never in a slice's RealizingTags, so the base slice is
        # UNrealized (Additional). The row carries IsD2Consolidation + a review-which-applies note, and
        # the single base slice sits entirely in Additional -- X-Y=C+A holds with C=0.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='SUITE_INVERSION'; 'Estimated Annual Savings (EUR)'='120' }
        $ctx = @{ Family='Enterprise'; BusinessTargetsFeasible=$false; RealizedSavingsTag='SUITE_INVERSION'; RealizedSavingsEUR=[decimal]120 }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.TargetTier          | Should -Be 'E1'
        $m.DeltaBaseMonthlyEUR | Should -Be (30.97d)   # 39.67 - 8.70
        $m.IsD2Consolidation   | Should -BeTrue
        $m.Divergence          | Should -BeTrue
        $m.DivergenceNote      | Should -Not -Be ''
        $m.Realization         | Should -Be 'Additional'       # D2 tag never realizes a ladder slice
        # [decimal] cast on the Committed sum: Measure-Object over an EMPTY set returns a $null Sum,
        # and C = 0 is precisely what this test is asserting.
        (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Committed' }  | Measure-Object -Property MonthlyEUR -Sum).Sum)) | Should -Be ([decimal]0)
        (ConvertTo-StableDecimal ($m.Slices | Where-Object { $_.Bucket -eq 'Additional' } | Measure-Object -Property MonthlyEUR -Sum).Sum) | Should -Be (30.97d)
    }
    It 'excluded row (disabled) -> Excluded record, target = current, delta 0, not $null' {
        $m = Build-TargetLicenseModel -UserRow (New-URow @{ 'Account Enabled'='False'; 'Assigned Licenses'='STANDARDPACK' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Population          | Should -Be 'Excluded'
        $m.ExclusionReason     | Should -Be 'Disabled'
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
    }
    It 'add-on-only, no base, no exclusion -> NotAssessed with "no base suite detected" (record, not $null)' {
        $m = Build-TargetLicenseModel -UserRow (New-URow @{ 'Assigned Licenses'='VISIOCLIENT' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Population        | Should -Be 'NotAssessed'
        $m.NotAssessedReason | Should -BeLike '*no base suite detected*'
    }
    It 'truly unlicensed (no Assigned Licenses, no exclusion) -> $null' {
        # A BLANK cell is the synthetic shape. The REAL one is a sentinel: OutputWriter writes
        # '[UNLICENSED]' (2,335 of the 3,392 reference rows) or '[NOT IN DIRECTORY]' into this
        # column and never leaves it empty, so before the sentinel filter this guard could not
        # fire on real data and every such account shipped a NotAssessed record claiming
        # 'no base suite detected' -- a reason that is false for an account holding nothing.
        Build-TargetLicenseModel -UserRow (New-URow @{ 'Assigned Licenses'='' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' } | Should -Be $null
        Build-TargetLicenseModel -UserRow (New-URow @{ 'Assigned Licenses'='[UNLICENSED]' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' } | Should -Be $null
        Build-TargetLicenseModel -UserRow (New-URow @{ 'Assigned Licenses'='[NOT IN DIRECTORY]' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' } | Should -Be $null
    }
    It 'an EXCLUDED unlicensed account keeps its Excluded record, with no sentinel on the stack' {
        # DELIBERATE ASYMMETRY, measured on the reference CSV rather than assumed: the Excluded
        # branch returns BEFORE the empty-assigned guard, so 106 of that run's 2,335 sentinel rows
        # (disabled / dormant-family / admin-review accounts that hold no licence) stay in the view
        # as Excluded records instead of being dropped. That is left alone on purpose -- "Excluded
        # from right-sizing (Disabled)" is a TRUE statement about such an account, unlike the
        # 'no base suite detected' reason this filter removes, and hoisting the guard above the
        # branch would move a customer-visible ExcludedCount (262 -> 156) for no money change.
        # Filtering at the SPLIT is still what keeps the literal string '[UNLICENSED]' from being
        # rendered as a retained add-on on those very rows.
        $r = New-URow @{ 'Assigned Licenses'='[UNLICENSED]'; 'Account Enabled'='False' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Population        | Should -Be 'Excluded'
        @($m.RetainedAddOns) | Should -Not -Contain '[UNLICENSED]'
        @($m.TargetStack)    | Should -Not -Contain '[UNLICENSED]'
    }
    It 'a sentinel alongside a real licence leaves the real licence untouched' {
        # Belt-and-braces on the filter's blast radius: it removes the sentinel and nothing else,
        # so a row that does hold a base is still assessed exactly as before.
        $m = Build-TargetLicenseModel -UserRow (New-URow @{ 'Assigned Licenses'='[UNLICENSED]; STANDARDPACK' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m                    | Should -Not -BeNullOrEmpty
        $m.CurrentBaseSku     | Should -Be 'STANDARDPACK'
        @($m.RetainedAddOns)  | Should -Not -Contain '[UNLICENSED]'
    }
    It 'a NotAssessed row (whole-row usage report missing) keeps target = current at delta 0' {
        # The third early-return branch, distinct from NoBase above: the row HAS a base, but
        # $script:TlPopulationBlockers fired, so no rung can be chosen.
        $m = Build-TargetLicenseModel -UserRow (New-URow @{ 'Missing Data Sources'='ActiveUserDetail' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Population          | Should -Be 'NotAssessed'
        $m.TargetBaseSku       | Should -Be 'STANDARDPACK'
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
        $m.Confidence          | Should -Be 'Review'
    }

    # -- Accuracy fold (E1-narrow/E2, D2-honesty, D3, E3) ---------------------------------------
    It 'E2: a blocked row carries the machine-stable codes and the floor, not just prose' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Blocked             | Should -BeTrue
        @($m.BlockCodes).Count | Should -BeGreaterOrEqual 1
        $m.FloorTier           | Should -Not -Be ''
        $m.DeltaBaseMonthlyEUR | Should -Be ([decimal]0)
        $m.Confidence          | Should -Be 'Review'
    }
    It 'E2: EVERY firing blocker reaches BlockCodes, not just the last one assigned' {
        # The whole point of the E2 widening: hold AND an unmeasured rung source fire together here,
        # and a single BlockReason string used to keep only one of them.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.BlockCodes | Should -Contain 'HOLD_UNESTABLISHED'
        $m.BlockCodes | Should -Contain 'UNMEASURED_SOURCE'
    }
    It 'a DISCLOSURE-only code (not blocked) still reaches BlockCodes and Evidence, and demotes Confidence' {
        # A3/A4 fire on a row that is NOT blocked: E5 -> E1 strips the Intune entitlement E5 provides.
        # A disclosure that never reaches the card is not a disclosure.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='40000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Blocked             | Should -BeFalse
        $m.BlockCodes          | Should -Contain 'INTUNE_ENTITLEMENT'
        $m.DeltaBaseMonthlyEUR | Should -BeGreaterThan ([decimal]0)   # delta untouched by a disclosure
        $m.Confidence          | Should -Be 'Review'
        $m.Evidence            | Should -BeLike '*Intune*'
    }
    It 'D2 honesty: an Additional row says the candidate is not packaged yet' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'
                         'Teams Intensity'='Medium'; 'All Tags'=''; 'Estimated Annual Savings (EUR)'='0' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Realization | Should -Be 'Additional'
        $m.Evidence    | Should -BeLike '*does not yet package*'
        $m.Evidence    | Should -Not -Match '(?i)recommend'
    }
    It 'D2 honesty: a Committed row does NOT carry the unpackaged sentence' {
        $ctx = @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE'; RealizedSavingsEUR=32.4d }
        $m = Build-TargetLicenseModel -UserRow (New-URow @{ 'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='32.40' }) -SkuData $script:Sku -PlanContext $ctx
        $m.Realization | Should -Be 'Committed'
        $m.Evidence    | Should -Not -BeLike '*does not yet package*'
    }
    It 'D3: a SECURITY_GAP package alongside an identified base downgrade flags the existing Divergence field' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'
                         'Teams Intensity'='Medium'; 'All Tags'='SECURITY_GAP' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Divergence     | Should -BeTrue
        $m.DivergenceNote | Should -Not -Be ''
        $m.Confidence     | Should -Be 'Review'
    }
    It 'D3: SHARED_MBX_CANDIDATE is a contradiction tag too -- verified NOT population-excluded by Task 17' {
        # The brief asked for this to be re-verified at implement time rather than assumed: Task 17's
        # shared-mailbox exclusion covers SHARED_MAILBOX / _HOLD / _RETAIN / DISABLED_SHARED_MAILBOX,
        # and SHARED_MBX_CANDIDATE is NOT among them -- so such a row IS assessed here, and a package
        # proposing to convert the mailbox (removing the licence outright) contradicts a base
        # downgrade exactly the way SECURITY_GAP does. Both halves are asserted so this stays honest
        # if Task 17's list ever drifts.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'
                         'Teams Intensity'='Medium'; 'All Tags'='SHARED_MBX_CANDIDATE' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Population     | Should -Be 'Assessed'
        $m.Divergence     | Should -BeTrue
        $m.DivergenceNote | Should -Not -Be ''
        $m.Confidence     | Should -Be 'Review'
    }
    It 'E3: High is never emitted on a row proposing a base CHANGE (and IS kept on Excluded / inversion-clamped rows)' {
        $change = Build-TargetLicenseModel -UserRow (New-URow) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $change.TargetBaseSku | Should -Not -Be $change.CurrentBaseSku
        $change.Confidence    | Should -Not -Be 'High'
        $excl = Build-TargetLicenseModel -UserRow (New-URow @{ 'Account Enabled'='False' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $excl.Confidence | Should -Be 'High'      # "(no High in v1)" is REJECTED -- see the design notes
        $inv = Build-TargetLicenseModel -UserRow (New-URow @{ 'Assigned Licenses'='Office_365_E1_(no_Teams)'; 'Mailbox Size (MB)'='1200' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $inv.ClampReason  | Should -Be 'inversion'
        $inv.Confidence   | Should -Be 'High'
        $inv.TargetBaseSku| Should -Be $inv.CurrentBaseSku     # the money-target revert is what keeps High honest
    }

    # -- X - Y = C + A, by construction on every path (Global Constraints 6/7) -------------------
    It 'the money identity holds on every branch: X - Y == C + A and every term is >= 0' {
        $ctxA1 = @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE'; RealizedSavingsEUR=32.4d }
        $ctxA3 = @{ Family='Enterprise'; RealizedSavingsTag='EXO_ONLY_DOWNGRADE'; RealizedSavingsEUR=628.08d }
        $cases = @(
            @{ Row = (New-URow @{ 'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='32.40' }); Ctx = $ctxA1 }                      # A1 collapsed
            @{ Row = (New-URow @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='40000'; 'All Tags'='EXO_ONLY_DOWNGRADE'; 'Estimated Annual Savings (EUR)'='628.08' }); Ctx = $ctxA3 }  # A3 off-ladder split
            @{ Row = (New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'All Tags'='SUITE_INVERSION' }); Ctx = @{ Family='Enterprise' } }      # D2 all-Additional
            @{ Row = (New-URow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'Teams: Team Chat'='200' }); Ctx = @{ Family='Enterprise' } }                                    # A5 clamped
            @{ Row = (New-URow @{ 'Assigned Licenses'='Office_365_E1_(no_Teams)'; 'Mailbox Size (MB)'='1200' }); Ctx = @{ Family='Enterprise' } }                                           # A7 inversion
            @{ Row = (New-URow @{ 'Account Enabled'='False' }); Ctx = @{ Family='Enterprise' } }                                                                                           # Excluded
            @{ Row = (New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes' }); Ctx = @{ Family='Enterprise' } }                                                               # Blocked
        )
        foreach ($c in $cases) {
            $m = Build-TargetLicenseModel -UserRow $c.Row -SkuData $script:Sku -PlanContext $c.Ctx
            $x = (ConvertTo-StableDecimal $m.CurrentBaseMonthlyEUR)
            $y = (ConvertTo-StableDecimal $m.TargetBaseMonthlyEUR)
            $committed  = (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Committed'  } | Measure-Object -Property MonthlyEUR -Sum).Sum))
            $additional = (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Additional' } | Measure-Object -Property MonthlyEUR -Sum).Sum))
            ($x - $y)              | Should -Be ($committed + $additional)
            ($x - $y)              | Should -BeGreaterOrEqual ([decimal]0)
            $committed             | Should -BeGreaterOrEqual ([decimal]0)
            $additional            | Should -BeGreaterOrEqual ([decimal]0)
            $m.DeltaBaseMonthlyEUR | Should -Be ($x - $y)
            foreach ($sl in @($m.Slices)) { (ConvertTo-StableDecimal $sl.MonthlyEUR) | Should -BeGreaterOrEqual ([decimal]0) }
        }
    }

    # -- Assigned item 1: FRONTLINE_DOWNGRADE (081) realizer + implied tier ----------------------
    It 'FRONTLINE_DOWNGRADE realizes a base slice AND caps Committed at the F3-implied delta (081 pairing)' {
        # 081 emits this ONE tag for both its F3 and its F1 leg, so the implied-tier map keys it at the
        # HIGHER rung (F3). Here the usage model targets F1, which is CHEAPER than the F3 the package
        # implies, so min-of-deltas must book only the F3-implied overlap and leave the remainder in
        # Additional -- under-committing an F1-booked row rather than overstating it.
        $r = New-URow @{ 'Assigned Licenses'='STANDARDPACK'; 'Mailbox Size (MB)'='2'
                         'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'
                         'All Tags'='FRONTLINE_DOWNGRADE'; 'Estimated Annual Savings (EUR)'='43.32' }
        $ctx = @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE_DOWNGRADE'; RealizedSavingsEUR=43.32d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.TargetTier  | Should -Be 'F1'
        $m.Realization | Should -Be 'Committed'      # dead without the realizer-set half of the pairing
        $m.Divergence  | Should -BeTrue              # dead without the implied-tier half
        $committed = (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Committed' } | Measure-Object -Property MonthlyEUR -Sum).Sum))
        $f3Implied = (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'DESKLESSPACK')
        $committed | Should -Be $f3Implied                                   # capped at the package rung
        $committed | Should -BeLessThan ((ConvertTo-StableDecimal $m.DeltaBaseMonthlyEUR))    # the rest stayed Additional
    }

    # -- Fix wave 1: the divergence cap covers COLLAPSED slices too ------------------------------
    It 'a collapsed slice realized by a Teams-axis tag is capped, not full-committed (Constraint 8)' {
        # Reachable overstatement the BaseTier-only cap allowed: a zero-Teams STANDARDPACK user takes
        # the F3 target, whose no-Teams spelling (6.00) prices ABOVE the with-Teams intermediate
        # (DESKLESSPACK 3.68), so Task 19 collapses the delta into ONE slice carrying the UNION
        # realizing set. TEAMS_UNBUNDLING is in that union and packages a Teams-axis move only -- it
        # implies no base-rung change at all -- yet it used to commit the entire 2.70/mo base move.
        $r = New-URow @{ 'All Tags'='TEAMS_UNBUNDLING'; 'Estimated Annual Savings (EUR)'='32.40' }
        $ctx = @{ Family='Enterprise'; RealizedSavingsTag='TEAMS_UNBUNDLING'; RealizedSavingsEUR=32.4d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        @($m.Slices).Count      | Should -Be 1                    # capped to zero -> no 0.00 Committed twin
        $m.Slices[0].Kind       | Should -Be 'Collapsed'
        $m.DeltaBaseMonthlyEUR  | Should -Be (2.7d)
        (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Committed'  } | Measure-Object -Property MonthlyEUR -Sum).Sum)) | Should -Be ([decimal]0)
        (ConvertTo-StableDecimal ((ConvertTo-StableDecimal ($m.Slices | Where-Object { $_.Bucket -eq 'Additional' } | Measure-Object -Property MonthlyEUR -Sum).Sum))) | Should -Be (2.7d)
        $m.Divergence           | Should -BeTrue
        $m.DivergenceNote       | Should -Not -Be ''
    }
    It 'a zero-overlap divergence leaves the row Additional -- Realization must not read Committed while booking 0' {
        # The other half of the same scenario, asserted on the fields the aggregate and the card read:
        # Task 22 counts committed rows off Realization, and the Additional-honesty sentence is gated
        # on it, so a 0.00 "Committed" would both inflate that count and silence the disclosure.
        $r = New-URow @{ 'All Tags'='TEAMS_UNBUNDLING'; 'Estimated Annual Savings (EUR)'='32.40' }
        $ctx = @{ Family='Enterprise'; RealizedSavingsTag='TEAMS_UNBUNDLING'; RealizedSavingsEUR=32.4d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.Realization | Should -Be 'Additional'
        $m.Evidence    | Should -BeLike '*does not yet package*'
        $m.Confidence  | Should -Be 'Review'
        $m.Slices[0].Realized | Should -BeFalse
    }

    # -- Fix wave 2 ------------------------------------------------------------------------------
    It 'every base/off-ladder realizing tag has an implied rung (lockstep drift guard)' {
        # The realizer sets and TL_TagImpliedTier are a PAIR, and adding a tag to one without the
        # other is a money bug in whichever direction the cap happens to fall (pre-fix-wave-1 it
        # over-booked at the full model delta; now the unmapped fallback prices the package at the
        # rung the user already holds, so it books ZERO and silently drops the euros). Same lockstep
        # class as TagDisplay's DisplayMap/ColorAssignment and RemediationActions' tag coverage:
        # a comment cannot stop the regression returning, this can.
        InModuleScope TargetLicense {
            $realizers = @($script:TL_BaseTierTags + $script:TL_OffLadderTags) | Select-Object -Unique
            $unmapped = @($realizers | Where-Object { -not $script:TL_TagImpliedTier.ContainsKey($_) })
            $unmapped | Should -BeNullOrEmpty -Because "every base-slice realizing tag needs a TL_TagImpliedTier entry: $($unmapped -join ', ')"
            # And no overcorrection in the other direction either: the map holds implied rungs for
            # realizing tags, not for tags nothing can realize. Set equality today, asserted as such.
            $orphans = @($script:TL_TagImpliedTier.Keys | Where-Object { $realizers -notcontains $_ })
            $orphans | Should -BeNullOrEmpty -Because "TL_TagImpliedTier should not carry rungs for non-realizing tags: $($orphans -join ', ')"
        }
    }
    It 'every base/off-ladder realizing tag is a SAVINGS action in RemediationActions.json (lockstep drift guard)' {
        # The OTHER half of the same pairing, and the more dangerous one to get wrong. A realizing
        # tag with no savings-lane entry in RemediationActions.json can never be picked as the
        # plan's single-claimant $savTag, so it reaches Build with $savTag = '' -- which is NOT
        # "no attribution, leave it in Additional" but Test-SliceRealized's CSV-only fallback,
        # "any realizing tag present AND the row booked money". Its whole base delta would then
        # book Committed against savings NO package claims, i.e. the un-conservative direction, on
        # exactly the rows the Unplanned appendix exists to flag as unclaimed.
        # The engine's always-supplied RealizedSavingsEUR does not stop this (it supplies the same
        # amount the fallback would read); this invariant is the only thing that does, so it is
        # pinned here instead of described in a comment. Unreachable today, deliberately.
        $realizers = InModuleScope TargetLicense { , (@($script:TL_BaseTierTags + $script:TL_OffLadderTags) | Select-Object -Unique) }
        @($realizers).Count | Should -BeGreaterThan 0     # never pass vacuously on an empty set
        $actions = (Get-Content (Join-Path $script:RepoRoot 'remediation\RemediationActions.json') -Raw | ConvertFrom-Json).Actions
        $missing = @($realizers | Where-Object { -not $actions.PSObject.Properties[$_] })
        $missing | Should -BeNullOrEmpty -Because "a base-realizing tag with no RemediationActions.json entry books Committed off the row's own savings: $($missing -join ', ')"
        # Present but in the compliance lane is the same failure: $savActions excludes it, so
        # $savTag is still '' and the fallback still fires.
        $compLane = @($realizers | Where-Object { $actions.PSObject.Properties[$_] -and "$($actions.$_.Lane)" -eq 'Compliance' })
        $compLane | Should -BeNullOrEmpty -Because "a base-realizing tag must be a SAVINGS action, not a compliance-lane one: $($compLane -join ', ')"
    }
    It 'BIZ_DOWNGRADE implies the package TARGET rung (Business Basic), so 145 euros land Committed' {
        # Fix wave 3. The map shipped with 'BusinessStandard' -- 145-BusinessDowngrade's SOURCE, not
        # its target (145:66 targets O365_BUSINESS_ESSENTIALS, or the EEA no-Teams Business Basic
        # spelling). Because the package delta is priced as (current - implied rung), naming the rung
        # the user already holds priced every 145 package at 0, and the zero-overlap guard then sent
        # the ENTIRE genuinely-packaged delta to Additional. Single-claimant says the opposite: 145
        # books current-minus-Basic as Committed. Real prices: Business Standard 12.74, the model's
        # F3 target 3.68, Business Basic 6.37 -> the cap bites at 6.37 and 2.69 stays Additional.
        $r = New-URow @{ 'Assigned Licenses'='O365_BUSINESS_PREMIUM'; 'Teams: Team Chat'='40'
                         'All Tags'='BIZ_DOWNGRADE'; 'Estimated Annual Savings (EUR)'='76.44' }
        $ctx = @{ Family='Business'; RealizedSavingsTag='BIZ_DOWNGRADE'; RealizedSavingsEUR=76.44d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.CurrentTier | Should -Be 'BusinessStandard'
        $m.Divergence  | Should -BeTrue
        $m.Realization | Should -Be 'Committed'
        $committed = (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Committed' } | Measure-Object -Property MonthlyEUR -Sum).Sum))
        $packageBasicDelta = (Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM') - (Get-SkuMonthlyPrice 'O365_BUSINESS_ESSENTIALS')
        $committed | Should -BeGreaterThan ([decimal]0)          # 0 under the source-rung defect
        $committed | Should -Be $packageBasicDelta               # min-of-deltas at the TARGET rung
        $additional = (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Additional' } | Measure-Object -Property MonthlyEUR -Sum).Sum))
        ($committed + $additional) | Should -Be ((ConvertTo-StableDecimal $m.DeltaBaseMonthlyEUR))   # X-Y=C+A survives
    }
    It 'an UNPRICED package rung books nothing, not everything (conservative cap fallback)' {
        # Contrived on purpose (the plan sanctions contrived fixtures for the close-tier cases): every
        # shipping implied rung is priced today, so the fallback is forced by mocking the resolver AS
        # SEEN INSIDE the module, filtered to the PACKAGE rung only ('E1') so the model's own F3 target
        # and its with-Teams intermediate still resolve and price normally.
        # FRONTLINE_RESCUE packages to E1 while the usage model targets F3 -- the A4 shape, with the
        # package rung's price removed. Every other rung is forwarded to the real resolver: Pester 6
        # no longer falls back to the real command when no filter matches.
        $realResolve = InModuleScope TargetLicense { Get-Command Resolve-TargetBaseSku -CommandType Function }
        Mock -ModuleName TargetLicense Resolve-TargetBaseSku { & $realResolve @PesterBoundParameters }
        Mock -ModuleName TargetLicense Resolve-TargetBaseSku {
            [pscustomobject]@{ TargetSku='STANDARDPACK'; ListMonthlyEUR=[decimal]0; Priced=$false }
        } -ParameterFilter { $Tier -eq 'E1' }
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='30'; 'Mailbox Size (MB)'='1500'
                         'All Tags'='FRONTLINE_RESCUE'; 'Estimated Annual Savings (EUR)'='366.96' }
        $ctx = @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE_RESCUE'; RealizedSavingsEUR=366.96d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.TargetTier          | Should -Be 'F3'                       # the model's own target still priced
        $m.DeltaBaseMonthlyEUR | Should -BeGreaterThan ([decimal]0)     # ... so the row still identifies a move
        $m.Divergence          | Should -BeTrue
        (ConvertTo-StableDecimal (($m.Slices | Where-Object { $_.Bucket -eq 'Committed'  } | Measure-Object -Property MonthlyEUR -Sum).Sum)) | Should -Be ([decimal]0)
        (ConvertTo-StableDecimal ((ConvertTo-StableDecimal ($m.Slices | Where-Object { $_.Bucket -eq 'Additional' } | Measure-Object -Property MonthlyEUR -Sum).Sum))) | Should -Be ((ConvertTo-StableDecimal $m.DeltaBaseMonthlyEUR))
        $m.Realization         | Should -Be 'Additional'
        $m.Evidence            | Should -BeLike '*does not yet package*'
    }

    # -- Assigned item 2: European-aware money parse (Get-TlMoney) -------------------------------
    It 'Get-TlMoney reads European, US and plain money cells (Get-TlNumber cannot -- it is invariant-only)' {
        InModuleScope TargetLicense {
            Get-TlMoney '88,80'    | Should -Be (88.8d)
            Get-TlMoney '1.234,56' | Should -Be (1234.56d)
            Get-TlMoney '1234.56'  | Should -Be (1234.56d)
            Get-TlMoney '1,234.56' | Should -Be (1234.56d)
            Get-TlMoney '-114,96'  | Should -Be (-114.96d)
            Get-TlMoney ''         | Should -Be ([decimal]0)
            Get-TlMoney 'not a number' | Should -Be ([decimal]0)
            # The discriminating contrast that makes the helper necessary rather than decorative:
            # the invariant reader silently returns 0 for the European thousands form, which would
            # turn a genuinely Committed row into an Additional one.
            Get-TlNumber '1.234,56' | Should -Be ([decimal]0)
        }
    }
    It 'a European-formatted savings cell still realizes the slice (CSV-only attribution path)' {
        # No RealizedSavingsEUR in PlanContext, so the row's own 'Estimated Annual Savings (EUR)' cell
        # is the booked-savings evidence. Swap Get-TlMoney back to Get-TlNumber here and this row reads
        # Additional -- the exact silent under-commit the European parse exists to prevent.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'
                         'All Tags'='E3_TO_E1'; 'Estimated Annual Savings (EUR)'='1.234,56' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Realization | Should -Be 'Committed'
    }
    It 'a zero savings cell leaves the same row Additional (the money read is discriminating, not a rubber stamp)' {
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'
                         'All Tags'='E3_TO_E1'; 'Estimated Annual Savings (EUR)'='0,00' }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Realization | Should -Be 'Additional'
    }

    # -- gap#2: attribution-tag-on-row coherence ------------------------------------------------
    It 'an attribution naming a tag this row does not carry is discarded, not trusted (gap#2)' {
        # Test-SliceRealized's part 2 trusts -RealizedSavingsTag without re-checking row membership --
        # deliberately the CALLER's contract. So an incoherent PlanContext (a tag absent from
        # 'All Tags', with money attached) must not let another user's packaged move realize this
        # row's slice. The attribution is dropped and the row falls back to its OWN CSV cell, which
        # here is 0 -> Additional.
        $r = New-URow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'
                         'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='0' }
        $ctx = @{ Family='Enterprise'; RealizedSavingsTag='E3_TO_E1'; RealizedSavingsEUR=371.64d }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext $ctx
        $m.Realization | Should -Be 'Additional'
    }
}

Describe 'Get-TargetLicenseAggregate (X-Y=C+A + buckets + mix -- spec 2c/3.0)' {
    # HARNESS NOTE (7th sighting of the block-level InModuleScope breakage): a `BeforeAll` that wraps
    # its body in `InModuleScope TargetLicense { ... }` resolves the module during Pester's DISCOVERY
    # pass and dies. Every probe of a module-private constant below therefore uses the per-It
    # InModuleScope idiom the rest of this file already uses. Get-TargetLicenseAggregate itself is
    # exported, so the Its call it directly in TEST scope with no wrapper at all.
    #
    # FIXTURE NOTE. The brief's sketch re-ran Initialize-SkuData into a second `$script:sku` inside
    # this Describe. PowerShell variable names are case-INSENSITIVE, so that is the very same
    # `$script:Sku` the file-level BeforeAll already initialized -- a redundant re-init of the same
    # variable, not a second fixture. Dropped; this block reuses `$script:Sku` exactly as the
    # Build-TargetLicenseModel Describe above does.
    #
    # New-ARow is DELIBERATELY sparser than New-URow above: it omits 'Teams: Meetings Organized' and
    # the OneDrive / SharePoint / Exchange counters, so Get-TlMeasuredSum reads those axes as
    # UNMEASURED. That is a realistic shape (a trimmed CSV) and it exercises the aggregate against
    # rows whose targets land on the conservative side. Consequences, measured against the shipped
    # model rather than assumed, and relied on by the pins below:
    #   * unmeasured Teams keeps the current base's WithTeams position (Task 13's R1 rule), so no
    #     fixture here takes a no-Teams target;
    #   * an unmeasured email/OneDrive/SharePoint trio makes B1's F1 gate unreachable, so a sub-2 GB
    #     mailbox lands on F3 -- which is why every row that needs an E1 target below carries a
    #     'Mailbox Size (MB)' at or above 2048.
    BeforeAll {
        function New-ARow {
            param([hashtable]$Over = @{})
            $base = @{
                'User Principal Name'='u@x.com'; 'Display Name'='U'; 'Department'='D'
                'Account Enabled'='True'; 'Mailbox Type'='UserMailbox'; 'Admin Roles'=''
                'Assigned Licenses'='STANDARDPACK'; 'Annual License Cost (EUR)'='104.40'
                'All Tags'=''; 'Missing Data Sources'=''
                'CA Policy Scope'=''; 'DLP User Scope'=''; 'MDO Policy Coverage'=''
                'Estimated Annual Savings (EUR)'='0'
                'Uses Desktop Apps'='No'; 'No Desktop Apps'='Yes'; 'Mailbox Size (MB)'='1229'
                'Teams: Team Chat'='0'; 'Teams: Private Chat'='0'; 'Teams: Calls'='0'
                'Teams: Meetings'='0'; 'Teams Intensity'='None'; 'Exchange Intensity'='Low'
                'Disabled Plans'=''; 'Telephone Activity Evidence'="No calls recorded $([char]0x2014) complete"   # finding 32
                'Azure Virtual Desktop Evidence'='Not set up'   # as in New-URow
            }
            foreach ($k in $Over.Keys) { $base[$k] = $Over[$k] }
            [PSCustomObject]$base
        }
    }

    It 'empty input -> zeroed aggregate with the disclaimer present (fail-closed contract)' {
        $a = Get-TargetLicenseAggregate -Rows @()
        $a.AssessedCount        | Should -Be 0
        $a.ExcludedCount        | Should -Be 0
        $a.NotAssessedCount     | Should -Be 0
        $a.CurrentBaseAnnualEUR | Should -Be ([decimal]0)
        $a.TargetBaseAnnualEUR  | Should -Be ([decimal]0)
        $a.OpportunityAnnualEUR | Should -Be ([decimal]0)
        $a.CommittedAnnualEUR   | Should -Be ([decimal]0)
        $a.AdditionalAnnualEUR  | Should -Be ([decimal]0)
        $a.BlockedCount         | Should -Be 0
        @($a.MixRows).Count     | Should -Be 0
        $a.FamilyLine           | Should -Be ''
        $a.ConsolidationLine    | Should -Be ''
        # The three collections must be real EMPTY arrays, never $null: T3/T4 iterate them directly,
        # and a $null would throw at the renderer instead of drawing an empty table. Asserted through
        # the property's own .Count (not an @()-wrapper, which would manufacture the array the
        # assertion is supposed to be checking for).
        ($null -ne $a.ExcludedBuckets)    | Should -BeTrue
        ($null -ne $a.NotAssessedBuckets) | Should -BeTrue
        ($null -ne $a.Users)              | Should -BeTrue
        $a.ExcludedBuckets.Count          | Should -Be 0
        $a.NotAssessedBuckets.Count       | Should -Be 0
        $a.Users.Count                    | Should -Be 0
        $a.MoneyBasis           | Should -Be 'BaseLicenseOnly'
        $a.Disclaimer           | Should -BeLike 'Base-license view only.*'
        $a.Disclaimer           | Should -Not -Match '(?i)recommend'
    }
    It 'the default -Disclaimer is the section-3.4 constant VERBATIM, byte for byte' {
        # -BeLike on a prefix would pass against a truncated or re-worded body, which is exactly the
        # failure this locked-copy constant exists to prevent. Compare the whole string, case-exact,
        # against the module's own single declaration -- and pin that this function does not carry a
        # second copy of the text (the brief's one hard prohibition).
        $expected = InModuleScope TargetLicense { $script:TargetLicenseDisclaimer }
        (Get-TargetLicenseAggregate -Rows @()).Disclaimer | Should -BeExactly $expected
        $src = Get-Content "$script:RepoRoot\modules\TargetLicense.psm1" -Raw
        @([regex]::Matches($src, [regex]::Escape('$script:TargetLicenseDisclaimer ='))).Count | Should -Be 1
    }
    It 'X - Y == C + A to the cent, and every term >= 0, over a mixed cohort' {
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='STANDARDPACK'; 'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='32.40' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE'; RealizedSavingsEUR=32.4d }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='E3_TO_E1'; 'Estimated Annual Savings (EUR)'='371.64' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='E3_TO_E1'; RealizedSavingsEUR=371.64d }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='E3_TO_E1'; 'Estimated Annual Savings (EUR)'='0' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),   # unrealized -> Additional
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Teams: Team Chat'='200'; 'Teams Intensity'='High' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' })   # correctly-sized
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)   # cent-exact identity
        $a.OpportunityAnnualEUR | Should -Be ($a.CurrentBaseAnnualEUR - $a.TargetBaseAnnualEUR)
        $a.CurrentBaseAnnualEUR | Should -BeGreaterOrEqual ([decimal]0)
        $a.TargetBaseAnnualEUR  | Should -BeGreaterOrEqual ([decimal]0)
        $a.OpportunityAnnualEUR | Should -BeGreaterOrEqual ([decimal]0)
        $a.CommittedAnnualEUR   | Should -BeGreaterOrEqual ([decimal]0)
        $a.AdditionalAnnualEUR  | Should -BeGreaterOrEqual ([decimal]0)
        $a.CommittedAnnualEUR   | Should -BeGreaterThan ([decimal]0)   # first two rows realized
        $a.AdditionalAnnualEUR  | Should -BeGreaterThan ([decimal]0)   # third row unrealized
        # Not merely self-consistent: the annual figures are the real monthly sums x 12, so a totalling
        # bug that preserved the identity while scaling both sides would still fail here.
        # X = 8.70 + 39.67 + 39.67 + 61.04 = 149.08/mo; Y = 3.68 + 9.09 + 9.09 + 61.04 = 82.90/mo.
        $a.CurrentBaseAnnualEUR | Should -Be (1788.96d)
        $a.TargetBaseAnnualEUR  | Should -Be (994.8d)
        $a.OpportunityAnnualEUR | Should -Be (794.16d)
        $a.Users.Count          | Should -Be 4
    }
    It 'counts + buckets: assessed/correctly-sized + excluded/not-assessed reconcile to the record count' {
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Teams: Team Chat'='200'; 'Teams Intensity'='High' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),   # correctly-sized
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Account Enabled'='False' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),                                                                                     # excluded Disabled
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Missing Data Sources'='ActiveUserDetail' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' })                                                                     # not assessed (R3: real column vocabulary)
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        ($a.AssessedCount + $a.ExcludedCount + $a.NotAssessedCount) | Should -Be $rows.Count
        $a.AssessedCount       | Should -Be 1
        $a.ExcludedCount       | Should -Be 1
        $a.NotAssessedCount    | Should -Be 1
        $a.CorrectlySizedCount | Should -Be 1
        @($a.ExcludedBuckets | Where-Object { $_.Reason -eq 'Disabled' }).Count | Should -Be 1
        @($a.NotAssessedBuckets).Count                                          | Should -BeGreaterOrEqual 1
        # Every bucket carries a non-empty reason -- a blank row on the customer-facing tab reads as
        # "we excluded someone and cannot say why".
        foreach ($b in @($a.ExcludedBuckets) + @($a.NotAssessedBuckets)) { $b.Reason | Should -Not -BeNullOrEmpty }
    }
    It 'assigned semantic 1: a genuine no-change row is counted as CorrectlySized -- never as a "price inversion"' {
        # The counter name is load-bearing. A row already at or below its target rung reaches the
        # clamp with ClampReason 'inversion' BY CONSTRUCTION (raw delta 0, no add-back), so a counter
        # labelled "price inversions" would report every validated no-change user as a pricing anomaly.
        # Both halves asserted on one row so the trap stays visible.
        $m = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Teams: Team Chat'='200'; 'Teams Intensity'='High' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.ClampReason    | Should -Be 'inversion'
        $m.CorrectlySized | Should -BeTrue
        $a = Get-TargetLicenseAggregate -Rows @($m)
        $a.CorrectlySizedCount     | Should -Be 1
        $a.OffsetByComplianceCount | Should -Be 0      # 'inversion' is not the add-back bucket
        $a.OpportunityAnnualEUR    | Should -Be ([decimal]0)
    }
    It 'mix table groups assessed users by (Tier,Teams,Family,TargetSku) with a friendly name' {
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='STANDARDPACK'; 'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='32.40' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE'; RealizedSavingsEUR=32.4d })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        @($a.MixRows).Count | Should -BeGreaterOrEqual 1
        ($a.MixRows | Select-Object -First 1).TargetSkuFriendly | Should -Not -BeNullOrEmpty
        ($a.MixRows | Select-Object -First 1).UserCount         | Should -BeGreaterOrEqual 1
    }
    It 'mix table: two users on the same rung collapse into ONE row, a third on another rung does not' {
        # Grouping is the whole point of the table -- a per-user passthrough would satisfy a bare
        # "Count >= 1" assertion, so the discriminating shape is asserted here instead.
        $same1 = Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='a@x.com'; 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $same2 = Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='b@x.com'; 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $other = Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='c@x.com'; 'Assigned Licenses'='STANDARDPACK' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $a = Get-TargetLicenseAggregate -Rows @($same1, $same2, $other)
        @($a.MixRows).Count | Should -Be 2
        $e1Row = @($a.MixRows | Where-Object { $_.TargetSku -eq 'STANDARDPACK' })
        $e1Row.Count           | Should -Be 1
        $e1Row[0].UserCount    | Should -Be 2
        $e1Row[0].Tier         | Should -Be 'E1'
        $e1Row[0].TeamsPosition| Should -Be 'WithTeams'
        $e1Row[0].Family       | Should -Be 'Enterprise'
        # 2 x STANDARDPACK at 8.70/mo = 208.80/yr of target spend on that rung.
        $e1Row[0].TargetAnnualEUR | Should -Be (208.8d)
        $e1Row[0].PriceUnconfirmed| Should -BeFalse
    }
    It 'ConsolidationLine fires when a D2 tag flags the row (IsD2Consolidation)' {
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='SUITE_INVERSION'; 'Estimated Annual Savings (EUR)'='120' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='SUITE_INVERSION'; RealizedSavingsEUR=[decimal]120 })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        $a.ConsolidationLine | Should -Not -Be ''
        $a.ConsolidationLine | Should -Match '1 user'
        # ... and stays silent when nothing is being consolidated (a line that always renders is not a
        # signal). Same fixture minus the D2 tag.
        $plain = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        (Get-TargetLicenseAggregate -Rows @($plain)).ConsolidationLine | Should -Be ''
    }
    It 'ConsolidationLine counts only D2 users whose euros actually sit under Additional (fix wave 1)' {
        # The rendered clause promises the reader that these users' "base downgrade candidates appear
        # under Additional". A D2 tag is not exclusive: when it CO-OCCURS with a realizing tag the
        # plan booked, the base slice is realized by that tag and buckets Committed while
        # IsD2Consolidation stays true -- so a tag-presence count would point the customer at a bucket
        # their money is not in. Both directions pinned on rows that differ ONLY in that respect.
        $allCommitted = Build-TargetLicenseModel -UserRow (New-ARow @{
            'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'
            'All Tags'='E3_TO_E1; SUITE_INVERSION'; 'Estimated Annual Savings (EUR)'='371.64' }) `
            -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='E3_TO_E1'; RealizedSavingsEUR=371.64d }
        $allCommitted.IsD2Consolidation | Should -BeTrue        # the D2 tag IS on the row ...
        @($allCommitted.Slices | Where-Object { $_.Bucket -ne 'Committed' }).Count | Should -Be 0   # ... and every euro is Committed
        (Get-TargetLicenseAggregate -Rows @($allCommitted)).ConsolidationLine | Should -Be ''

        $additional = Build-TargetLicenseModel -UserRow (New-ARow @{
            'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'
            'All Tags'='SUITE_INVERSION'; 'Estimated Annual Savings (EUR)'='371.64' }) `
            -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='SUITE_INVERSION'; RealizedSavingsEUR=371.64d }
        $additional.IsD2Consolidation | Should -BeTrue
        @($additional.Slices | Where-Object { $_.Bucket -ne 'Committed' }).Count | Should -BeGreaterThan 0
        $line = (Get-TargetLicenseAggregate -Rows @($additional)).ConsolidationLine
        $line | Should -Not -Be ''
        $line | Should -Match '1 user'
        # And a cohort of both counts exactly the one the sentence is true about.
        (Get-TargetLicenseAggregate -Rows @($allCommitted, $additional)).ConsolidationLine | Should -Match '^1 user'
    }
    It 'ConsolidationLine ignores a D2 row whose only non-Committed slice carries EUR 0.00 (final wave)' {
        # The slice-aware count above still counted a row whose Additional bucket holds nothing to
        # look at. A zero-amount Additional slice is a real shape, not a contrivance: Task 19 emits a
        # TeamsUnbundle remainder of exactly 0 whenever the target's with-Teams and no-Teams
        # spellings price the same, and the divergence split can leave one behind too. Telling that
        # customer their downgrade candidates "appear under Additional" points them at an empty
        # column -- the same false promise the fix-wave-1 count removed, one size smaller.
        $row = Build-TargetLicenseModel -UserRow (New-ARow @{
            'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'
            'All Tags'='SUITE_INVERSION'; 'Estimated Annual Savings (EUR)'='371.64' }) `
            -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='SUITE_INVERSION'; RealizedSavingsEUR=371.64d }
        # Positive control on the very same object: with money in the slice the line DOES fire, so
        # the silence asserted below is the amount filter and not a broken fixture.
        (Get-TargetLicenseAggregate -Rows @($row)).ConsolidationLine | Should -Match '^1 user'
        # Re-price that slice at parity. Only ConsolidationLine is asserted afterwards -- the row's
        # own X-Y=C+A identity is deliberately not, since the edit breaks it by construction.
        foreach ($sl in @($row.Slices | Where-Object { $_.Bucket -ne 'Committed' })) { $sl.MonthlyEUR = [decimal]0 }
        @($row.Slices | Where-Object { $_.Bucket -ne 'Committed' }).Count | Should -BeGreaterThan 0   # the slice is still there ...
        (Get-TargetLicenseAggregate -Rows @($row)).ConsolidationLine | Should -Be ''                  # ... it just says nothing
    }
    It 'P4: an addback-offset row increments OffsetByComplianceCount and does NOT count as correctly-sized' {
        # addback is near-unreachable at real prices -- force the retained add-on above the tier saving.
        Mock -ModuleName TargetLicense Get-ComplianceNettingAddon {
            @{ MonthlyAddon = [decimal]999; DepParts = @('Conditional Access (Entra ID P1)') }
        }
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'Mailbox Size (MB)'='5000'; 'CA Policy Scope'='Require MFA' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        $a.OffsetByComplianceCount | Should -Be 1
        $a.CorrectlySizedCount     | Should -Be 0
        $a.OpportunityAnnualEUR    | Should -Be ([decimal]0)   # the revert keeps it out of the money
        # The addback clamp was the one branch class without the identity assertion.
        $a.OpportunityAnnualEUR    | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
    }
    It 'assigned semantic 2: Y aggregates TargetBaseMonthlyEUR alone -- a price-guarded row contributes 0, not its unpriced components' {
        # On a price-guarded row the components DO NOT sum to the authoritative figure: the model keeps
        # the identified move in the display fields with TargetBaseListMonthlyEUR = 0 while reverting
        # TargetBaseMonthlyEUR to current. Re-deriving Y as (list + add-on) would therefore read this
        # user's target as EUR 0/mo and book their whole licence as opportunity. Forced by mocking the
        # resolver AS SEEN INSIDE the module, filtered to this row's own target rung.
        Mock -ModuleName TargetLicense Resolve-TargetBaseSku {
            [pscustomobject]@{ TargetSku='DESKLESSPACK'; ListMonthlyEUR=[decimal]0; Priced=$false }
        } -ParameterFilter { $Tier -eq 'F3' }
        $m = Build-TargetLicenseModel -UserRow (New-ARow) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.PriceGuarded              | Should -BeTrue
        $m.TargetBaseListMonthlyEUR  | Should -Be ([decimal]0)          # the component
        $m.TargetBaseMonthlyEUR      | Should -Be (8.7d)       # the authoritative figure
        $a = Get-TargetLicenseAggregate -Rows @($m)
        $a.PriceGuardedCount    | Should -Be 1
        $a.TargetBaseAnnualEUR  | Should -Be (104.4d)          # NOT 0 -- the component was not used
        $a.OpportunityAnnualEUR | Should -Be ([decimal]0)
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
        # Global Constraint 4: the move is still shown, under a "price unconfirmed" footnote -- a price
        # is never invented. The mix row's own money comes from the SAME authoritative field as Y, so
        # it reads 104.40 here and not the zeroed list component: a EUR 0.00 cell would be an invented
        # figure that also contradicts the KPI printed beside it.
        @($a.MixRows).Count                | Should -Be 1
        $a.MixRows[0].PriceUnconfirmed     | Should -BeTrue
        $a.MixRows[0].TargetAnnualEUR      | Should -Be (104.4d)
        $a.MixRows[0].TargetAnnualEUR      | Should -Be $a.TargetBaseAnnualEUR
        # T3 Task 25 (fix wave 1): the rung still counts the MOVE -- the model keeps the identified
        # target in the display fields, so this user IS a mover -- but its DELTA is 0, because the
        # money reverted. That pairing is the whole point: the tile says "N candidates" and shows
        # EUR 0 under a price-unconfirmed marker rather than inventing the unpriced rung's saving.
        $a.MixRows[0].MoverCount           | Should -Be 1
        $a.MixRows[0].DeltaAnnualEUR       | Should -Be ([decimal]0)
    }
    It 'T3-25 mix rows carry MoverCount + DeltaAnnualEUR: a mixed rung counts only the mover and books only the mover mixRow delta' {
        # The rung that proves both fields have to be per-row, not per-rung-arithmetic: an E3 holder
        # whose usage supports E1 and an E1 holder ALREADY there share the target rung
        # (E1 | WithTeams | Enterprise | STANDARDPACK). UserCount is 2 -- correct, the rung really
        # holds two users -- but only one of them is moving, and only one of them carries money.
        # Deriving the delta from the rung instead (e.g. TargetAnnualEUR, or UserCount x anything)
        # would bill the validated user for a change they are not making.
        $mover = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $stay  = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='STANDARDPACK'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        # fixture preconditions, so a model change cannot quietly turn this into a single-shape rung
        $mover.TargetBaseSku  | Should -Be 'STANDARDPACK'
        $mover.CurrentBaseSku | Should -Be 'SPE_E3'
        $stay.CorrectlySized  | Should -BeTrue
        $stay.TargetBaseSku   | Should -Be $stay.CurrentBaseSku
        $a = Get-TargetLicenseAggregate -Rows @($mover, $stay)
        @($a.MixRows).Count           | Should -Be 1     # one shared rung
        $a.MixRows[0].TargetSku       | Should -Be 'STANDARDPACK'
        $a.MixRows[0].UserCount       | Should -Be 2     # ... holding both users
        $a.MixRows[0].MoverCount      | Should -Be 1     # ... but only one is moving
        $a.MixRows[0].DeltaAnnualEUR  | Should -Be (371.64d)   # (39.67 - 8.70) x 12, the mover alone
        $a.MixRows[0].TargetAnnualEUR | Should -Be (208.8d)   # 2 x 8.70 x 12 -- deliberately NOT the delta
        $a.CorrectlySizedCount        | Should -Be 1
    }
    It 'T3-25 free invariant: the mix rows delta column totals to OpportunityAnnualEUR to the cent' {
        # DeltaAnnualEUR only RE-GROUPS money the rows already carry (DeltaBaseAnnualEUR, the clamped
        # X_row - Y_row), so the column has to reconcile with the headline by construction: every
        # clamped / price-guarded / blocked row contributes exactly 0 on both sides. Anything else
        # means a second, contradictory arithmetic for the same figure -- the money-truth class.
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='STANDARDPACK'; 'All Tags'='FRONTLINE'; 'Estimated Annual Savings (EUR)'='32.40' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE'; RealizedSavingsEUR=32.4d }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='E3_TO_E1'; 'Estimated Annual Savings (EUR)'='371.64' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='E3_TO_E1'; RealizedSavingsEUR=371.64d }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='E3_TO_E1'; 'Estimated Annual Savings (EUR)'='0' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Teams: Team Chat'='200'; 'Teams Intensity'='High' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        @($a.MixRows).Count | Should -BeGreaterThan 1 -Because 'a single-rung cohort would make the sum trivially equal'
        $sumDelta = [decimal]0; foreach ($r in @($a.MixRows)) { $sumDelta += (ConvertTo-StableDecimal $r.DeltaAnnualEUR) }
        $sumDelta | Should -Be $a.OpportunityAnnualEUR
        $a.OpportunityAnnualEUR | Should -BeGreaterThan ([decimal]0)   # non-vacuity: 0 == 0 proves nothing
        # ... and the mover column reconciles the same way against the assessed population: every
        # assessed row is either a mover or held at current, never both and never neither.
        $sumMovers = 0; foreach ($r in @($a.MixRows)) { $sumMovers += [int]$r.MoverCount }
        $sumMovers | Should -BeLessOrEqual $a.AssessedCount
        $sumMovers | Should -BeGreaterThan 0
        # the E5 desktop-heavy row is the validated one -- its rung must contribute no delta
        $e5 = @($a.MixRows | Where-Object { $_.TargetSku -eq 'SPE_E5' })
        @($e5).Count            | Should -Be 1
        $e5[0].MoverCount       | Should -Be 0
        $e5[0].DeltaAnnualEUR   | Should -Be ([decimal]0)
        $e5[0].TargetAnnualEUR  | Should -BeGreaterThan ([decimal]0)   # it still costs money -- just no delta
    }
    It 'T3-26 DependencyHeldCount is its own cohort, and the five states partition AssessedCount exactly' {
        # The partition Task 25's cohort lines render. Before the ruling a dependency-forced stay was
        # counted as CorrectlySized, so the tab reported it as validated -- the partition still summed,
        # which is exactly why only a DEDICATED count catches it. All five states are present here on
        # purpose: a fixture missing one lets a mis-assignment hide inside the term it was folded into.
        # 'Teams: Meetings Organized' is LOAD-BEARING here, and New-ARow does not carry it:
        # Get-TlMeasuredSum returns $null when ANY of its columns is absent, so without it the Teams
        # axis reads UNMEASURED, keeps the current base's with-Teams position, and the force has
        # nothing to lift -- correctly yielding DependencyHeld = $false. The flag means "measured
        # Teams activity would support a no-Teams base", so it must never fire on unmeasured data.
        $dep = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3; MCOEV'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Teams: Meetings Organized'='0' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $mover = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $valid = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E5'; 'Uses Desktop Apps'='Yes'; 'No Desktop Apps'='No'; 'Teams: Team Chat'='200'; 'Teams Intensity'='High' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $held  = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='True'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $offset = $null
        Mock -ModuleName TargetLicense Get-ComplianceNettingAddon { @{ MonthlyAddon = [decimal]999; DepParts = @('Conditional Access (Entra ID P1)') } } -ParameterFilter { $AddCaLeg }
        $offset = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'CA Policy Scope'='Require MFA' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }

        # fixture preconditions: five DISTINCT states, asserted before the partition so the sum below
        # cannot pass by every row landing in the same bucket
        $dep.DependencyHeld    | Should -BeTrue
        $valid.CorrectlySized  | Should -BeTrue
        $held.Blocked          | Should -BeTrue
        $offset.ClampReason    | Should -Be 'addback'
        $mover.DeltaBaseAnnualEUR | Should -BeGreaterThan ([decimal]0)

        $a = Get-TargetLicenseAggregate -Rows @($dep, $mover, $valid, $held, $offset)
        $a.AssessedCount           | Should -Be 5
        $a.DependencyHeldCount     | Should -Be 1
        $a.CorrectlySizedCount     | Should -Be 1 -Because 'the dependency-held row must no longer be counted here'
        $a.BlockedCount            | Should -Be 1
        $a.OffsetByComplianceCount | Should -Be 1
        $movers = 0; foreach ($r in @($a.MixRows)) { $movers += [int]$r.MoverCount }
        $movers | Should -Be 1
        ($movers + $a.CorrectlySizedCount + $a.DependencyHeldCount + $a.BlockedCount + $a.OffsetByComplianceCount) |
            Should -Be $a.AssessedCount -Because 'every assessed user sits in exactly one state, and the tab renders that partition'
        # the reclassification moves no money -- the dependency-held row contributes 0 on both sides
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
    }
    It 'assigned semantic 4: C and A are summed per SLICE, so a split row labelled Committed still discloses its Additional residual' {
        # The trap: this row's Realization reads 'Committed' while 0.95/mo of it is a candidate nobody
        # packaged (min-of-deltas caps the commit at the FRONTLINE_DOWNGRADE-implied F3 rung while the
        # usage model targets F1). Summing C and A off the ROW's Realization would book the whole
        # 5.97/mo as committed and silently overstate the sellable number.
        $r = New-ARow @{
            'Assigned Licenses'='STANDARDPACK'; 'Mailbox Size (MB)'='2'
            'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'
            'OneDrive: Files'='0'; 'OneDrive: Synced'='0'; 'OneDrive: Shared'='0'
            'SharePoint: Files'='0'; 'SharePoint: Shared'='0'; 'SharePoint: Pages'='0'
            'All Tags'='FRONTLINE_DOWNGRADE'; 'Estimated Annual Savings (EUR)'='43.32'
        }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE_DOWNGRADE'; RealizedSavingsEUR=43.32d }
        $m.Realization     | Should -Be 'Committed'      # row level says Committed ...
        @($m.Slices).Count | Should -Be 2                # ... but it split
        $a = Get-TargetLicenseAggregate -Rows @($m)
        $a.CommittedAnnualEUR   | Should -Be (60.24d)    # (8.70 - 3.68) x 12, the F3-implied cap
        $a.AdditionalAnnualEUR  | Should -Be (11.4d)    # (3.68 - 2.73) x 12, the residual
        $a.OpportunityAnnualEUR | Should -Be (71.64d)    # (8.70 - 2.73) x 12
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
    }
    It 'keeps the Intune reach caveat on a committed row with an additional residual' {
        Import-Module "$script:RepoRoot/modules/ReportSnapshot.psm1" -DisableNameChecking
        $r = New-ARow @{
            'Assigned Licenses'='STANDARDPACK'; 'Mailbox Size (MB)'='2'
            'Exchange: Sent'='0'; 'Exchange: Received'='0'; 'Exchange: Read'='0'
            'OneDrive: Files'='0'; 'OneDrive: Synced'='0'; 'OneDrive: Shared'='0'
            'SharePoint: Files'='0'; 'SharePoint: Shared'='0'; 'SharePoint: Pages'='0'
            'All Tags'='FRONTLINE_DOWNGRADE; E3_TO_E1'; 'Estimated Annual Savings (EUR)'='43.32'
            'Assessment'='Example | '+(Get-IntuneAppProtectionSentence -Leg @{Kind='UnknownReach'}).Trim()
        }
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='FRONTLINE_DOWNGRADE'; RealizedSavingsEUR=43.32d }
        $m.Realization | Should -Be Committed
        $m.Slices.Bucket | Should -Contain Additional
        $m.Evidence | Should -Match 'Intune app protection could not be confirmed'
        Get-LoaRightSizingNote @{Users=@($m)} @{} | Should -Match 'Intune app protection could not be confirmed.*additional'
    }
    It 'P7 compliance-lane disjointness: a 110 Compliance Cost + CA_COMPLIANCE tag never enters X-Y/C/A (spec 2.4)' {
        # The model reads ONLY base monthly figures + slices; it never reads the 110-lane column
        # 'Estimated Compliance Cost (EUR)'. So the base/add-back euros never double-book the 110
        # Compliance Cost lane -- the real base right-size delta is booked alone.
        # 'Mailbox Size (MB)'='5000' is load-bearing (see the fixture note): it is what puts this user
        # on the E1 rung the E3_TO_E1 package implies, making the model figure and the packaged figure
        # the SAME EUR 371.64 -- so a leak of the 500 EUR compliance lane could not hide in a rounding
        # difference between two nearby rungs.
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'All Tags'='E3_TO_E1; CA_COMPLIANCE'; 'Estimated Annual Savings (EUR)'='371.64'; 'Estimated Compliance Cost (EUR)'='500' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise'; RealizedSavingsTag='E3_TO_E1'; RealizedSavingsEUR=371.64d })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        $a.OpportunityAnnualEUR | Should -Be (371.64d)                       # base delta only -- the 500 EUR 110 cost is excluded
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
        $a.CommittedAnnualEUR   | Should -Be (371.64d)
        $a.AdditionalAnnualEUR  | Should -Be ([decimal]0)
    }
    It 'accuracy fold: BlockedCount counts assessed rows a safety floor held at current, and they contribute 0 to X-Y' {
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        $a.BlockedCount         | Should -Be 1
        $a.AssessedCount        | Should -Be 1     # blocked is a HELD target, not a dropped user
        $a.OpportunityAnnualEUR | Should -Be ([decimal]0)
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
    }
    It 'hybrid qualifier: BlockedOnPremMailboxCount counts BLOCKED rows whose mailbox is on-premises, and nothing else' {
        # WHY a qualifier and not a 6th partition state: on a hybrid tenant most held rows carry
        # UNMEASURED_SOURCE because Graph's usage reports structurally cannot see an on-premises
        # mailbox -- so the hold is permanent, not a collection hiccup a re-run would clear. The
        # count exists to let both surfaces SAY that; it must never join the five-way partition
        # (which is pinned above and stays untouched), because an on-prem row is already counted
        # in BlockedCount.
        #
        # Three rows, one of which qualifies. The other two are the two ways a naive
        # implementation over-counts: reading Mailbox Location without the Blocked gate, and
        # treating 'Unknown' (the unmeasured value -- the recipient sweep failed or the column
        # predates it) as a positive. Unknown must FAIL CLOSED: claiming a permanent cause from
        # an unmeasured field is exactly the class of false certainty this project bans.
        $blkOnPrem  = Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='onprem@x.com'; 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage'; 'Mailbox Location'='OnPremises' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $blkUnknown = Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='unknown@x.com'; 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage'; 'Mailbox Location'='Unknown' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $moverOnPrem = Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='mover@x.com'; 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium'; 'Mailbox Location'='OnPremises' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }

        # fixture preconditions -- without these the count below could pass on a cohort where
        # nothing is blocked at all, or where nothing was read as on-premises
        $blkOnPrem.Blocked     | Should -BeTrue
        $blkUnknown.Blocked    | Should -BeTrue
        $moverOnPrem.Blocked   | Should -BeFalse
        $blkOnPrem.MailboxOnPrem   | Should -BeTrue
        $blkUnknown.MailboxOnPrem  | Should -BeFalse -Because "'Unknown' is unmeasured, not a confirmed on-premises mailbox"
        $moverOnPrem.MailboxOnPrem | Should -BeTrue -Because 'the flag reports the mailbox, not the hold -- the Blocked gate lives in the aggregate'

        $a = Get-TargetLicenseAggregate -Rows @($blkOnPrem, $blkUnknown, $moverOnPrem)
        $a.BlockedCount                | Should -Be 2
        $a.BlockedOnPremMailboxCount   | Should -Be 1
        # ... and the qualifier never inflates the partition it qualifies
        $a.AssessedCount               | Should -Be 3
    }
    It "hybrid qualifier: 'Cloud', 'None' and a blank Mailbox Location all read false, so only a real on-premises mailbox is claimed" {
        foreach ($loc in @('Cloud', 'None', '', '   ')) {
            $m = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage'; 'Mailbox Location'=$loc }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
            $m.MailboxOnPrem | Should -BeFalse -Because "Mailbox Location '$loc' is not an on-premises mailbox"
            (Get-TargetLicenseAggregate -Rows @($m)).BlockedOnPremMailboxCount | Should -Be 0
        }
        # ... and the read is case-insensitive, because the column's producer is the only authority
        # on its casing and this consumer must not depend on it
        $lower = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage'; 'Mailbox Location'='onpremises' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $lower.MailboxOnPrem | Should -BeTrue
        (Get-TargetLicenseAggregate -Rows @($lower)).BlockedOnPremMailboxCount | Should -Be 1
    }
    It 'hybrid qualifier back-compat: a CSV predating the Mailbox Location column reads false and counts 0' {
        # New-ARow carries no 'Mailbox Location' key at all -- the shape of every export made before
        # PR #126 added CSV column 99. A property-guarded read is the difference between a
        # back-compatible zero and a StrictMode throw that would take the whole tab down.
        $r = New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage' }
        $r.PSObject.Properties.Name | Should -Not -Contain 'Mailbox Location'
        $m = Build-TargetLicenseModel -UserRow $r -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.Blocked        | Should -BeTrue
        $m.MailboxOnPrem  | Should -BeFalse
        $a = Get-TargetLicenseAggregate -Rows @($m)
        $a.BlockedCount              | Should -Be 1
        $a.BlockedOnPremMailboxCount | Should -Be 0
    }
    It 'hybrid qualifier: the flag is engine-internal -- the aggregate consumes it and never re-emits it on Users[]' {
        # The aggregate int is the ONLY consumer. Users[] is serialized into both the real and the
        # share-safe demo dashboard, and every field name there is reviewed by an allow-list in
        # tests/RemediationPlanHtml.Tests.ps1; a per-user flag nothing renders would have to be
        # added to that list for no reader's benefit. So the record carries it, the aggregate reads
        # it, and the payload projection drops it.
        $m = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Litigation Hold'='Yes'; 'Missing Data Sources'='MailboxUsage'; 'Mailbox Location'='OnPremises' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        $m.PSObject.Properties.Name | Should -Contain 'MailboxOnPrem'
        $a = Get-TargetLicenseAggregate -Rows @($m)
        $a.BlockedOnPremMailboxCount | Should -Be 1 -Because 'non-vacuity: the flag really was read before it was dropped'
        @($a.Users).Count | Should -Be 1
        foreach ($u in @($a.Users)) {
            $u.PSObject.Properties.Name | Should -Not -Contain 'MailboxOnPrem'
        }
        # ... and dropping it costs the payload nothing else: the fields the tab renders survive
        $a.Users[0].PSObject.Properties.Name | Should -Contain 'Blocked'
        $a.Users[0].PSObject.Properties.Name | Should -Contain 'Evidence'
        $a.Users[0].PSObject.Properties.Name | Should -Contain 'BlockCodes'
        $a.Users[0].Population | Should -Be 'Assessed'
    }
    It 'assigned semantic 6: BlockedCount reads Blocked, never BlockCodes -- a DISCLOSURE-only row is not blocked' {
        # A3/A4 fire on a row that is NOT blocked (E5 -> E1 strips the Intune entitlement E5 provides),
        # so BlockCodes is non-empty while the downgrade stands and books its full delta. Deriving
        # "blocked" from a non-empty Codes array would report this user as held at current; deriving
        # "no risks" from an EMPTY Codes array on a kept-current row is the same error mirrored.
        $m = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E5'; 'Mailbox Size (MB)'='40000'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }
        @($m.BlockCodes).Count | Should -BeGreaterThan 0
        $m.Blocked             | Should -BeFalse
        $a = Get-TargetLicenseAggregate -Rows @($m)
        $a.BlockedCount         | Should -Be 0
        $a.OpportunityAnnualEUR | Should -BeGreaterThan ([decimal]0)
    }
    It 'gap#3 FamilyLine (D4): a Business-base and an Enterprise-base user on a Mixed tenant derive per-user families and fire the line' {
        $biz = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPB' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed'; BusinessTargetsFeasible=$true }
        $ent = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'Teams Intensity'='Medium' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed' }
        $biz.Family | Should -Be 'Business'
        $ent.Family | Should -Be 'Enterprise'
        $a = Get-TargetLicenseAggregate -Rows (@($biz, $ent) | Where-Object { $_ })
        $a.FamilyLine | Should -Not -Be ''
        $a.FamilyLine | Should -Match 'Business'
        $a.FamilyLine | Should -Match 'Enterprise'
        $a.FamilyLine | Should -Match 'user\(s\)'            # repo copy form, matching the sibling line
        $a.FamilyLine | Should -Not -Match '--\s*,|,\s*,'    # no fragment from a blank family group
        # ... and stays silent on a single-family cohort: "Mixed tenant" printed over one family would
        # be a false statement about the customer's estate.
        (Get-TargetLicenseAggregate -Rows @($ent)).FamilyLine | Should -Be ''
        # A blank Family must not manufacture a second "family". SYNTHETIC BY NECESSITY: Build always
        # resolves a family today (Enterprise or Business, never empty), so this degraded shape cannot
        # be produced through it -- but the guard exists precisely for an input that has lost the
        # field, and an unguarded join renders the bare fragment "Mixed tenant -- 1 , 1 Enterprise".
        # KEEP IN LOCKSTEP with Build-TargetLicenseModel's row scaffold. This stub is a hand-written
        # mirror of that shape, and the aggregate reads its row fields DIRECTLY (no PSObject guards --
        # every row it sees comes from Build, which always sets them). Under StrictMode a field this
        # stub forgets is a PropertyNotFoundException, not a silent 0 -- which is the posture we want
        # for a real engine regression, and the reason this stub has to be kept current. The
        # Current* / Delta* trio below was added with the T3-25 mix fields for exactly that reason.
        $blankFamily = [PSCustomObject]@{
            UPN='blank@x.com'; Population='Assessed'; ExclusionReason=''; NotAssessedReason=''
            Family=''; CurrentBaseSku='STANDARDPACK'; CurrentBaseMonthlyEUR=8.7d
            CurrentTier='E1'; CurrentTeams='WithTeams'
            TargetBaseSku='STANDARDPACK'; TargetTier='E1'; TargetTeams='WithTeams'
            TargetBaseListMonthlyEUR=8.7d; ComplianceAddOnMonthlyEUR=[decimal]0
            TargetBaseMonthlyEUR=8.7d
            DeltaBaseMonthlyEUR=[decimal]0; DeltaBaseAnnualEUR=[decimal]0
            Clamped=$false; ClampReason=''; CorrectlySized=$false; PriceGuarded=$false
            DependencyHeld=$false
            Blocked=$false; BlockCodes=[string[]]@(); Realization='None'; IsD2Consolidation=$false
            Slices=@()
        }
        $mixedWithBlank = Get-TargetLicenseAggregate -Rows @($ent, $blankFamily)
        $mixedWithBlank.FamilyLine | Should -Be ''
    }
    It 'multi-bucket cohort: reconciliation holds, buckets and mix rows are deterministically ordered, and the mix column totals to Y' {
        # Every other It here leaves at most ONE entry per bucket, which never exercises the ordering
        # or the multi-group sum at all. These rows are rendered on a customer tab by T3/T4, so an
        # input-ordered table would reshuffle between two runs of the same tenant.
        $rows = @(
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='d1@x.com'; 'Account Enabled'='False' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='d2@x.com'; 'Account Enabled'='False' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='s1@x.com'; 'Mailbox Type'='SharedMailbox' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='r1@x.com'; 'Mailbox Type'='RoomMailbox' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='n1@x.com'; 'Missing Data Sources'='ActiveUserDetail' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='n2@x.com'; 'Assigned Licenses'='VISIOCLIENT' }) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='a1@x.com'; 'Assigned Licenses'='SPB' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed'; BusinessTargetsFeasible=$true }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='a2@x.com'; 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed' }),
            (Build-TargetLicenseModel -UserRow (New-ARow @{ 'User Principal Name'='a3@x.com'; 'Assigned Licenses'='SPE_E3'; 'Mailbox Size (MB)'='5000' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed' })
        ) | Where-Object { $_ }
        $a = Get-TargetLicenseAggregate -Rows $rows
        # Users is what Task 23 attaches and both renderers iterate, so it must carry every record
        # and nothing else -- the reconciliation below partitions exactly this collection.
        @($a.Users).Count | Should -Be $rows.Count
        ($a.AssessedCount + $a.ExcludedCount + $a.NotAssessedCount) | Should -Be $rows.Count
        $a.AssessedCount | Should -Be 3
        $a.ExcludedCount | Should -Be 4
        # Ordering: biggest bucket first, reason as the tie-break -- a total order either way round.
        @($a.ExcludedBuckets).Count      | Should -Be 3
        $a.ExcludedBuckets[0].Reason     | Should -Be 'Disabled'          # count 2 outranks the two 1s
        $a.ExcludedBuckets[0].Count      | Should -Be 2
        $a.ExcludedBuckets[1].Reason     | Should -Be 'Room/equipment'    # 1 = 1, so alphabetical
        $a.ExcludedBuckets[2].Reason     | Should -Be 'Shared mailbox'
        @($a.NotAssessedBuckets).Count   | Should -Be 2
        @($a.MixRows).Count              | Should -Be 2
        $a.MixRows[0].UserCount          | Should -Be 2                   # 2-user rung ahead of the 1-user rung
        $a.MixRows[1].UserCount          | Should -Be 1
        # The mix column and Y are the SAME money seen two ways (both read TargetBaseMonthlyEUR), so
        # they must agree to the cent -- otherwise the tab's table contradicts its own KPI.
        $mixTotal = [decimal]0
        foreach ($m in @($a.MixRows)) { $mixTotal += (ConvertTo-StableDecimal $m.TargetAnnualEUR) }
        $mixTotal | Should -Be $a.TargetBaseAnnualEUR
        $a.OpportunityAnnualEUR | Should -Be ($a.CommittedAnnualEUR + $a.AdditionalAnnualEUR)
    }
    It 'a $null element is rejected AT THE BINDER, so the caller must drop Build non-records first (Task 23 hand-off)' {
        # MEASURED, not assumed, and it surprised this task's own first draft. PowerShell's
        # [Parameter(Mandatory)] applies an implicit not-null check to a collection parameter's
        # ELEMENTS as well as to the argument itself, so an [object[]] carrying a $null never reaches
        # the function body -- the body's own null-drop is belt-and-braces behind this, not the
        # primary guard. That matters downstream: Build-TargetLicenseModel returns $null for a truly
        # unlicensed user, and `$rows = foreach ($u in $users) { Build-TargetLicenseModel ... }`
        # collects those nulls, so the wiring MUST filter (`| Where-Object { $_ }`) before calling.
        # Pinned so the constraint fails loudly here rather than mid-run on a real tenant.
        $withNull = @((Build-TargetLicenseModel -UserRow (New-ARow) -SkuData $script:Sku -PlanContext @{ Family='Enterprise' })) + @($null)
        @($withNull).Count | Should -Be 2      # the array really does carry the $null
        # Matched on the error ID, not the message: the binder's wording is localized, so an English
        # '*null*' pattern would fail this test on a non-English host for no real reason.
        { Get-TargetLicenseAggregate -Rows $withNull } |
            Should -Throw -ErrorId 'ParameterArgumentValidationErrorNullNotAllowed,Get-TargetLicenseAggregate'
        # ... and the filtered form the wiring is required to pass binds and answers normally.
        { Get-TargetLicenseAggregate -Rows (@($withNull | Where-Object { $_ })) } | Should -Not -Throw
    }
    It 'every customer-facing string is ASCII, advisory, and free of "recommend"' {
        # The mix labels and the two lines land on a customer tab, so they carry the repo's prose rules
        # (no directive verb, no byte above 0x7F, '--' not an em-dash, 'EUR' not a currency glyph).
        $biz = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPB' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed'; BusinessTargetsFeasible=$true }
        $d2  = Build-TargetLicenseModel -UserRow (New-ARow @{ 'Assigned Licenses'='SPE_E3'; 'Teams: Team Chat'='40'; 'All Tags'='SUITE_INVERSION'; 'Estimated Annual Savings (EUR)'='120' }) -SkuData $script:Sku -PlanContext @{ Family='Mixed'; RealizedSavingsTag='SUITE_INVERSION'; RealizedSavingsEUR=[decimal]120 }
        $a = Get-TargetLicenseAggregate -Rows @($biz, $d2)
        $strings = @($a.Disclaimer, $a.FamilyLine, $a.ConsolidationLine, $a.MoneyBasis) +
                   @($a.MixRows | ForEach-Object { $_.TargetSkuFriendly; $_.Tier; $_.TeamsPosition; $_.Family })
        $a.FamilyLine        | Should -Not -Be ''    # the sweep must have real prose to sweep
        $a.ConsolidationLine | Should -Not -Be ''
        foreach ($s in $strings) {
            $s | Should -Not -Match '(?i)recommend'
            $s | Should -Not -Match '[^\x00-\x7F]' -Because "customer-facing string must be ASCII: $s"
        }
    }
}
