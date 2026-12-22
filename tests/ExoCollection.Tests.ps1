# ExoCollection.Tests.ps1 -- Pester tests for Get-ExoData's MDO stage-fidelity contract.
# FU-01 (cubic #183 P1): MdoCoverageChecked used to be set unconditionally, so it meant
# "the MDO stage ran", not "the fetches succeeded". A partial RBAC failure then read as a
# fully-evaluated zero-coverage tenant for every consumer (020/050/080/260/010).
#
# Focus: the per-stage outcome flags and the derived MdoCoverageChecked only. Never makes a
# real Exchange Online call -- every external cmdlet is mocked.

# Pester 5: Discovery runs before any BeforeAll, so InModuleScope below needs the module
# loaded at file-evaluation time as well.
Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
Import-Module "$PSScriptRoot\..\modules\ExoCollection.psm1" -Force -DisableNameChecking

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\ExoCollection.psm1" -Force -DisableNameChecking
}

Describe 'Get-ExoData MDO coverage fidelity (FU-01)' {

    InModuleScope ExoCollection {

        BeforeAll {
            # Stub the external EXO cmdlets so Mock can target them inside the module scope
            # (ComplianceCollection.Tests.ps1 idiom). [CmdletBinding()] so the module's
            # "-ErrorAction Stop" call form binds.
            function Get-ATPBuiltInProtectionRule { [CmdletBinding()] param() }
            function Get-ATPProtectionPolicyRule  { [CmdletBinding()] param() }
            function Get-SafeLinksRule            { [CmdletBinding()] param() }
            function Get-SafeAttachmentRule       { [CmdletBinding()] param() }
            function Get-AntiPhishRule            { [CmdletBinding()] param() }
            function Get-AtpPolicyForO365         { [CmdletBinding()] param() }
            # Unreached today (fixtures carry no group scopes) -- belt-and-braces so a future
            # fixture with a group scope cannot escape to the real cmdlet.
            function Get-EXORecipient             { [CmdletBinding()] param([string]$Identity) }
            # Shadow Helpers' Write-Log inside the module scope so the WARN-evidence test can
            # mock it without touching the real log sink.
            function Write-Log {
                [CmdletBinding()]
                param([string]$Message, [string]$Level = 'INFO', $ErrorRecord)
            }

            # One licensed mailbox, resolvable both ways. Deliberately no group scopes anywhere
            # in these fixtures, so Resolve-GroupMembersWithCache is never reached.
            function New-ExoSkuFixture {
                return @{
                    IdToUpn               = @{}
                    LkpMailboxPrimarySmtp = @{ 'user@contoso.com' = 'user@contoso.com' }
                    LkpSmtpToUpn          = @{ 'user@contoso.com' = 'user@contoso.com' }
                }
            }

            # An ENABLED rule with no recipient conditions at all -- the :189 no-condition
            # branch seeds it with every known mailbox, so it contributes real coverage.
            function New-TenantWideRule {
                param([string]$Name, [string]$Policy)
                $o = [PSCustomObject]@{ State = 'Enabled'; Name = $Name }
                if ($Policy) { $o | Add-Member -MemberType NoteProperty -Name 'Policy' -Value $Policy }
                return $o
            }
        }

        BeforeEach {
            # Default: all five stages succeed and every one contributes tenant-wide coverage.
            Mock Get-ATPBuiltInProtectionRule { New-TenantWideRule -Name 'BuiltIn' }
            Mock Get-ATPProtectionPolicyRule  { New-TenantWideRule -Name 'PresetRule' -Policy 'Standard' }
            Mock Get-SafeLinksRule            { New-TenantWideRule -Name 'SL1' }
            Mock Get-SafeAttachmentRule       { New-TenantWideRule -Name 'SA1' }
            Mock Get-AntiPhishRule            { New-TenantWideRule -Name 'AP1' }
            # EX-15 default: the toggle reads successfully as OFF, so the read adds no
            # SkippedWarnings entry and every pre-existing $warns.Count pin holds.
            Mock Get-AtpPolicyForO365         { [PSCustomObject]@{ EnableATPForSPOTeamsODB = $false } }
        }

        Context 'Control and contract shape' {

            It 'CONTROL: every fetch succeeds -- MdoCoverageChecked true, all five stage flags true, coverage mapped' {
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeTrue
                $result.MdoBuiltInLoaded    | Should -BeTrue
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue

                # Non-vacuity: the fixtures really do produce coverage, so a later "coverage
                # survived" assertion is meaningful.
                $result.MdoCoverageByUpn.ContainsKey('user@contoso.com') | Should -BeTrue
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 5
                $warns.Count | Should -Be 0
            }

            It 'Contract shape: the early (not-connected) return carries the same key set as the success return, with every flag false' {
                # ComplianceCollection $emptyResult lesson -- consumers read these keys without
                # ContainsKey guards, so a short early-return feeds $null into scenarios.
                $success = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue
                $early   = Get-ExoData -ExoConnected $false -SkipEXO $true -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue

                foreach ($k in @('MdoCoverageByUpn','MdoPolicyDomains','MdoAllTenantSources','MdoCoverageChecked',
                                 'MdoBuiltInLoaded','MdoPresetLoaded','MdoSafeLinksLoaded','MdoSafeAttachLoaded','MdoAntiPhishLoaded',
                                 'AtpSpoTeamsOdbEnabled','AtpPolicyLoaded')) {
                    $success.ContainsKey($k) | Should -BeTrue -Because "$k must be present on the success return"
                }

                $successKeys = ($success.Keys | Sort-Object) -join ','
                $earlyKeys   = ($early.Keys   | Sort-Object) -join ','
                $earlyKeys | Should -BeExactly $successKeys -Because 'both return paths must carry the full contract'

                $early.MdoCoverageChecked  | Should -BeFalse
                $early.MdoBuiltInLoaded    | Should -BeFalse
                $early.MdoPresetLoaded     | Should -BeFalse
                $early.MdoSafeLinksLoaded  | Should -BeFalse
                $early.MdoSafeAttachLoaded | Should -BeFalse
                $early.MdoAntiPhishLoaded  | Should -BeFalse
                # EX-15: the early return reads "not evaluated" on both new keys.
                $early.AtpSpoTeamsOdbEnabled | Should -BeFalse
                $early.AtpPolicyLoaded       | Should -BeFalse
            }
        }

        Context 'ATP SPO/OneDrive/Teams toggle read (EX-15)' {

            It 'Toggle ON: AtpPolicyLoaded true, AtpSpoTeamsOdbEnabled true, no warning recorded' {
                Mock Get-AtpPolicyForO365 { [PSCustomObject]@{ EnableATPForSPOTeamsODB = $true } }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.AtpPolicyLoaded       | Should -BeTrue
                $result.AtpSpoTeamsOdbEnabled | Should -BeTrue
                $warns.Count | Should -Be 0
            }

            It 'Toggle OFF: AtpPolicyLoaded true, AtpSpoTeamsOdbEnabled false -- a measured OFF is not a failure' {
                # (The BeforeEach default already mocks a successful OFF read; restated
                # explicitly so this test cannot silently ride the default.)
                Mock Get-AtpPolicyForO365 { [PSCustomObject]@{ EnableATPForSPOTeamsODB = $false } }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.AtpPolicyLoaded       | Should -BeTrue
                $result.AtpSpoTeamsOdbEnabled | Should -BeFalse
                $warns.Count | Should -Be 0
            }

            It 'A STRING "False" is a measured OFF -- the read must not use [bool] (deepseek review, BF-170 class)' {
                # `[bool]'False'` is $true: the cast asks "is this string non-empty", not
                # "is this false". EXO's REST-backed cmdlets can hand back a property
                # deserialized as a string, and this row accuses a tenant of a workload-
                # protection exposure, so a cast here turns a measured OFF into a false
                # accusation. Restoring `[bool]` fails BOTH assertions below.
                Mock Get-AtpPolicyForO365 { [PSCustomObject]@{ EnableATPForSPOTeamsODB = 'False' } }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.AtpPolicyLoaded       | Should -BeTrue
                $result.AtpSpoTeamsOdbEnabled | Should -BeFalse -Because 'the string "False" states the toggle is OFF'
            }

            It 'A STRING "True" is still a measured ON -- the comparison is total, not just false-safe' {
                # The control for the test above: a fix that hard-coded $false, or one that
                # only special-cased the string 'False', would pass it and fail here.
                Mock Get-AtpPolicyForO365 { [PSCustomObject]@{ EnableATPForSPOTeamsODB = 'True' } }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.AtpPolicyLoaded       | Should -BeTrue
                $result.AtpSpoTeamsOdbEnabled | Should -BeTrue
            }

            It 'Cmdlet throws (absent on a non-MDO tenant): both keys false, one SkippedWarnings entry, MDO stage flags untouched' {
                Mock Get-AtpPolicyForO365 { throw "The term 'Get-AtpPolicyForO365' is not recognized" }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.AtpPolicyLoaded       | Should -BeFalse -Because 'a failed read is "not evaluated", never a determination'
                $result.AtpSpoTeamsOdbEnabled | Should -BeFalse
                @($warns).Count | Should -Be 1
                @($warns)[0] | Should -BeLike '*ATP SPO/OneDrive/Teams toggle*'
                # The toggle read is independent of the five MDO policy stages.
                $result.MdoCoverageChecked | Should -BeTrue
            }

            It 'LOW-9 -- empty result set (read succeeded, zero objects): keys stay false AND the outcome leaves a trace' {
                # Before the fix this was the ONE outcome with no trace at all: both keys
                # $false exactly like the throw path, but no WARN and no SkippedWarnings
                # entry, so an operator could not tell the toggle went unevaluated.
                Mock Get-AtpPolicyForO365 { @() }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.AtpPolicyLoaded       | Should -BeFalse
                $result.AtpSpoTeamsOdbEnabled | Should -BeFalse
                @($warns).Count | Should -Be 1 -Because 'a successful-but-empty read must not be silent'
                @($warns)[0] | Should -BeLike '*ATP SPO/OneDrive/Teams toggle - no policy object returned*'
            }

            It 'LOW-9 -- the empty-read trace is distinguishable from the throw-path trace' {
                # Discriminator: both paths leave the same key state, so the entries must
                # not read identically or the trace answers "unevaluated" without saying why.
                Mock Get-AtpPolicyForO365 { @() }
                $emptyWarns = [System.Collections.Generic.List[string]]::new()
                $null = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $emptyWarns -WarningAction SilentlyContinue

                Mock Get-AtpPolicyForO365 { throw 'RBAC denied' }
                $throwWarns = [System.Collections.Generic.List[string]]::new()
                $null = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $throwWarns -WarningAction SilentlyContinue

                @($emptyWarns)[0] | Should -Not -BeExactly @($throwWarns)[0]
                @($throwWarns)[0] | Should -BeLike '*RBAC denied*'
            }
        }

        Context 'Outer-catch stage failures (one at a time)' {

            It 'Preset Security Policy fetch throws -- MdoCoverageChecked false, MdoPresetLoaded false, other stages true, surviving coverage kept' {
                Mock Get-ATPProtectionPolicyRule { throw 'UnauthorizedAccessException: missing role' }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeFalse
                $result.MdoPresetLoaded     | Should -BeFalse
                $result.MdoBuiltInLoaded    | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue
                $warns.Count | Should -BeGreaterThan 0
                # A measured positive is never discarded because a sibling stage failed.
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 4
            }

            It 'Safe Links fetch throws -- MdoCoverageChecked false, MdoSafeLinksLoaded false, other stages true, surviving coverage kept' {
                Mock Get-SafeLinksRule { throw 'UnauthorizedAccessException: missing role' }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeFalse
                $result.MdoSafeLinksLoaded  | Should -BeFalse
                $result.MdoBuiltInLoaded    | Should -BeTrue
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue
                $warns.Count | Should -BeGreaterThan 0
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 4
            }

            It 'Safe Attachments fetch throws -- MdoCoverageChecked false, MdoSafeAttachLoaded false, other stages true, surviving coverage kept' {
                Mock Get-SafeAttachmentRule { throw 'UnauthorizedAccessException: missing role' }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeFalse
                $result.MdoSafeAttachLoaded | Should -BeFalse
                $result.MdoBuiltInLoaded    | Should -BeTrue
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue
                $warns.Count | Should -BeGreaterThan 0
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 4
            }

            It 'Anti-Phishing fetch throws -- MdoCoverageChecked false, MdoAntiPhishLoaded false, other stages true, surviving coverage kept' {
                Mock Get-AntiPhishRule { throw 'UnauthorizedAccessException: missing role' }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeFalse
                $result.MdoAntiPhishLoaded  | Should -BeFalse
                $result.MdoBuiltInLoaded    | Should -BeTrue
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $warns.Count | Should -BeGreaterThan 0
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 4
            }
        }

        Context 'Built-in Protection exclusion (the discriminator)' {

            It 'DISCRIMINATOR: Built-in Protection alone throws -- MdoCoverageChecked stays TRUE while MdoBuiltInLoaded is false' {
                Mock Get-ATPBuiltInProtectionRule { throw 'UnauthorizedAccessException: missing role' }
                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked | Should -BeTrue -Because 'every consumer of MdoCoverageChecked asks about NON-built-in coverage -- BuiltInProtection is excluded from the NonBuiltIn computation and from every policy count (PR #147/RC6), so its failure cannot change any gated answer; folding stage 1 into the AND would net MDO precautionarily and hedge tenant-wide for a failure that provably affects nothing'
                $result.MdoBuiltInLoaded   | Should -BeFalse
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue
                $warns.Count | Should -BeGreaterThan 0
            }
        }

        Context 'Inner per-rule failures' {

            It 'A Safe Links rule whose per-rule evaluation throws marks the stage not-loaded, while the healthy rule in the same stage still contributes coverage' {
                $bad = [PSCustomObject]@{ Name = 'BadRule' }
                # PowerShell SWALLOWS a ScriptProperty getter's exception ($stP.Value reads
                # $null) -- the throw that actually reaches the inner catch is the null-deref
                # on .ToString() in the module's State read. Either way the rule's evaluation
                # dies inside the inner try, which is the path under test.
                $bad | Add-Member -MemberType ScriptProperty -Name 'State' -Value { throw 'scope evaluation exploded' }
                # Bad rule FIRST, so a surviving healthy contribution also proves the loop
                # continued past the inner catch.
                Mock Get-SafeLinksRule { @($bad, (New-TenantWideRule -Name 'SLGood')) }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded | Should -BeFalse -Because 'a rule whose evaluation threw leaves coverage genuinely under-evaluated'
                $result.MdoCoverageChecked | Should -BeFalse
                # All five sources still present: the healthy Safe Links rule kept contributing.
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 5
                ($result.MdoCoverageByUpn['user@contoso.com'] -join ';') | Should -BeLike '*SafeLinks:SLGood*'
                # FU-01 residual: an inner per-rule failure reaches the END-OF-RUN ROLLUP, which
                # is what the consultant actually reads back -- before this it existed only in
                # the transient console line and the log file.
                @($warns) -join '|' | Should -BeLike '*MDO coverage INCOMPLETE*Safe Links*'
            }

            # cubic #185 P3: the per-rule flag flip shipped in FOUR stages -- pin the other
            # three the same way, so a broken inner catch in any of them cannot hide behind
            # the Safe Links test.
            It 'A <Stage> rule whose per-rule evaluation throws marks the stage not-loaded, while the healthy rule still contributes' -ForEach @(
                @{ Stage = 'Preset Security Policy'; Cmdlet = 'Get-ATPProtectionPolicyRule'; Flag = 'MdoPresetLoaded';     HealthyName = 'PGood';  HealthyPolicy = 'GoodPolicy'; HealthyLike = '*Preset:GoodPolicy*'; RollupNames = 'Preset Security Policies' }
                @{ Stage = 'Safe Attachments';      Cmdlet = 'Get-SafeAttachmentRule';      Flag = 'MdoSafeAttachLoaded'; HealthyName = 'SAGood'; HealthyPolicy = '';           HealthyLike = '*SafeAttach:SAGood*'; RollupNames = 'Safe Attachments' }
                @{ Stage = 'Anti-Phishing';         Cmdlet = 'Get-AntiPhishRule';           Flag = 'MdoAntiPhishLoaded';  HealthyName = 'APGood'; HealthyPolicy = '';           HealthyLike = '*AntiPhish:APGood*'; RollupNames = 'Anti-Phishing' }
            ) {
                $bad = [PSCustomObject]@{ Name = 'BadRule' }
                $bad | Add-Member -MemberType ScriptProperty -Name 'State' -Value { throw 'rule evaluation exploded' }
                Mock -CommandName $Cmdlet -MockWith { @($bad, (New-TenantWideRule -Name $HealthyName -Policy $HealthyPolicy)) }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result[$Flag]             | Should -BeFalse -Because 'a rule whose evaluation threw leaves coverage genuinely under-evaluated'
                $result.MdoCoverageChecked | Should -BeFalse
                # All five sources still present: the healthy sibling rule kept contributing.
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 5
                ($result.MdoCoverageByUpn['user@contoso.com'] -join ';') | Should -BeLike $HealthyLike
                # FU-01 residual: the rollup entry names this stage, in every stage that has an
                # inner per-rule loop -- not just the Safe Links one above.
                @($warns) -join '|' | Should -BeLike "*MDO coverage INCOMPLETE*$RollupNames*"
            }

            It 'BOUNDED: many failing rules in one stage still produce exactly ONE rollup entry' {
                # Why the inner catches do not append directly (and why the original author left
                # them flag-only): they sit inside a per-rule loop, so a systematically-failing
                # property read would flood the end-of-run rollup with one line per rule. The
                # stage is recorded once and the single entry is emitted from the INCOMPLETE
                # block, which already names every failed stage.
                $bads = 1..6 | ForEach-Object {
                    $b = [PSCustomObject]@{ Name = "BadRule$_" }
                    $b | Add-Member -MemberType ScriptProperty -Name 'State' -Value { throw 'rule evaluation exploded' }
                    $b
                }
                Mock Get-SafeLinksRule { $bads }

                $warns = [System.Collections.Generic.List[string]]::new()
                $null  = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                @($warns).Count | Should -Be 1 -Because 'six failing rules are one under-evaluated stage, not six warnings'
                @($warns)[0] | Should -BeLike '*MDO coverage INCOMPLETE*Safe Links*'
            }

            It 'NO DUPLICATE: a stage that failed at the OUTER catch adds no second rollup entry' {
                # The outer catch already recorded the cmdlet exception for that stage, which is
                # the more specific message; the INCOMPLETE entry exists for the stages that have
                # no outer entry at all.
                Mock Get-SafeLinksRule { throw 'UnauthorizedAccessException: missing role' }

                $warns = [System.Collections.Generic.List[string]]::new()
                $null  = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                @($warns).Count | Should -Be 1
                @($warns)[0] | Should -BeLike '*MDO Safe Links rules*'
                (@($warns) -join '|') | Should -Not -BeLike '*INCOMPLETE*'
            }

            It 'MIXED: an outer failure in one stage and an inner failure in another give one entry each' {
                Mock Get-AntiPhishRule { throw 'UnauthorizedAccessException: missing role' }
                $bad = [PSCustomObject]@{ Name = 'BadRule' }
                $bad | Add-Member -MemberType ScriptProperty -Name 'State' -Value { throw 'rule evaluation exploded' }
                Mock Get-SafeLinksRule { @($bad, (New-TenantWideRule -Name 'SLGood')) }

                $warns = [System.Collections.Generic.List[string]]::new()
                $null  = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                @($warns).Count | Should -Be 2
                (@($warns) -join '|') | Should -BeLike '*MDO Anti-Phishing rules*'
                (@($warns) -join '|') | Should -BeLike '*MDO coverage INCOMPLETE*'
                # cubic PR #188 P2: the rollup entry names ONLY the inner-only stage -- the
                # outer stage's own entry above already covers Anti-Phishing, so repeating it
                # inside the INCOMPLETE line reported one failure twice.
                $incomplete = @($warns | Where-Object { $_ -like '*INCOMPLETE*' })[0]
                $incomplete | Should -BeLike '*Safe Links*'
                $incomplete | Should -Not -BeLike '*Anti-Phishing*'
            }
        }

        # FU-11: PR #185 made the stage flags derive from the per-rule catches, but the two
        # IDENTITY RESOLUTION helpers swallow their own failures BELOW those catches --
        # Resolve-RecipientObjectId returned (and CACHED) $null, and Get-GroupMemberUpns
        # passed on the empty set Resolve-GroupMembersWithCache returns after a failed
        # expansion. The rule then evaluates without throwing and contributes ZERO coverage
        # while the stage flag still reads "fully evaluated" -- 110 false MDO gaps and
        # un-netted (overstated) savings in 010/020/050/080/260, with no hedge anywhere.
        Context 'Identity resolution failures (FU-11)' {

            BeforeAll {
                # A rule scoped to a GROUP by display name: not a GUID and not an SMTP, so
                # Resolve-IdentityToMailboxSmtps falls through to Resolve-RecipientObjectId
                # and then to Get-GroupMemberUpns -- the two swallowing helpers under test.
                function New-GroupScopedRule {
                    param([string]$Name)
                    return [PSCustomObject]@{ State = 'Enabled'; Name = $Name; SentToMemberOf = @('MarketingGroup') }
                }
                # Same identity twice, so the caching behaviour of the recipient resolver is
                # observable through the mock's invocation count.
                function New-RecipientScopedRule {
                    param([string]$Name)
                    return [PSCustomObject]@{ State = 'Enabled'; Name = $Name; SentTo = @('GhostRecipient', 'GhostRecipient') }
                }
            }

            BeforeEach {
                Mock Get-EXORecipient {
                    [PSCustomObject]@{ ExternalDirectoryObjectId = '11111111-1111-1111-1111-111111111111' }
                }
            }

            It 'CONTAINMENT: a group-scoped rule that resolves cleanly keeps every stage flag true and contributes coverage' {
                # Non-vacuity for the whole context: the group plumbing really does reach
                # coverage, so the failure assertions below are about the failure, not about
                # a fixture that never covered anyone.
                Mock Resolve-GroupMembersWithCache {
                    $s = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
                    [void]$s.Add('user@contoso.com')
                    return ,$s
                }
                Mock Get-SafeLinksRule { New-GroupScopedRule -Name 'SLGroup' }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 5
                ($result.MdoCoverageByUpn['user@contoso.com'] -join ';') | Should -BeLike '*SafeLinks:SLGroup*'
                @($warns).Count | Should -Be 0
            }

            It 'A group-scoped rule whose member expansion FAILS marks that stage not-loaded and MdoCoverageChecked false' {
                Mock Resolve-GroupMembersWithCache {
                    if ($null -ne $ResolutionFailed) { $ResolutionFailed.Value = $true }
                    return ,([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                }
                Mock Get-SafeLinksRule { New-GroupScopedRule -Name 'SLGroup' }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded  | Should -BeFalse -Because 'an expansion that failed leaves the rule scope under-evaluated -- the rule itself never threw, so the per-rule catch cannot see it'
                $result.MdoCoverageChecked  | Should -BeFalse
                # The counter is per STAGE: the sibling stages resolved nothing and must stay true.
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue
                # Measured positives from the healthy stages survive.
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 4
                # ONE rollup entry, emitted by the existing FU-01 INCOMPLETE block -- no new
                # append site inside the per-rule loop.
                @($warns).Count | Should -Be 1
                @($warns)[0] | Should -BeLike '*MDO coverage INCOMPLETE*Safe Links*'
            }

            It 'BOUNDED: several group-scoped rules failing in one stage still produce exactly ONE rollup entry' {
                Mock Resolve-GroupMembersWithCache {
                    if ($null -ne $ResolutionFailed) { $ResolutionFailed.Value = $true }
                    return ,([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                }
                Mock Get-SafeLinksRule { @((New-GroupScopedRule -Name 'SLG1'), (New-GroupScopedRule -Name 'SLG2'), (New-GroupScopedRule -Name 'SLG3')) }

                $warns = [System.Collections.Generic.List[string]]::new()
                $null  = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                @($warns).Count | Should -Be 1 -Because 'three failing expansions are one under-evaluated stage, not three warnings'
            }

            It 'DETERMINATE not-found recipient is a MEASURED negative -- stage flags stay true and the null is cached' {
                Mock Get-EXORecipient { throw "The operation couldn't be performed because object 'GhostRecipient' couldn't be found." }
                Mock Get-SafeLinksRule { New-RecipientScopedRule -Name 'SLGhost' }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded | Should -BeTrue -Because 'a recipient that provably does not exist is an answer, not a failed lookup'
                $result.MdoCoverageChecked | Should -BeTrue
                @($warns).Count | Should -Be 0
                # Cached: the identity appears twice in the rule, and a measured negative is
                # resolved once (pre-existing behaviour, preserved).
                Should -Invoke Get-EXORecipient -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GhostRecipient' }
            }

            It 'TYPE-NAME LEG: a ManagementObjectNotFound exception with a localized (non-matching) message is still a MEASURED negative' {
                # Fable review (this branch): the classifier's type-name leg was untested --
                # a mutant deleting 'ManagementObjectNotFound|' survived the suite. The
                # message here deliberately matches NO message leg, so only the exception
                # TYPE name can classify it; the test fails (flag flips, cache skipped) if
                # that leg is removed.
                if (-not ('FU11ManagementObjectNotFoundException' -as [type])) {
                    Add-Type -TypeDefinition 'public class FU11ManagementObjectNotFoundException : System.Exception { public FU11ManagementObjectNotFoundException(string m) : base(m) {} }'
                }
                Mock Get-EXORecipient { throw [FU11ManagementObjectNotFoundException]::new("Das Objekt 'GhostRecipient' wurde nicht gefunden.") }
                Mock Get-SafeLinksRule { New-RecipientScopedRule -Name 'SLGhostLocalized' }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded | Should -BeTrue
                $result.MdoCoverageChecked | Should -BeTrue
                @($warns).Count | Should -Be 0
                Should -Invoke Get-EXORecipient -Times 1 -Exactly -ParameterFilter { $Identity -eq 'GhostRecipient' }
            }

            It 'CLASSIFIER SCOPE: a subject-agnostic infra "could not be found" message is a FAILURE, never a determinate negative' {
                # Fable review MEDIUM (this branch): the uncontracted "could not be found"
                # leg was dropped from the pattern -- "A valid certificate could not be
                # found in the certificate store" is an infra failure, and classifying it
                # determinate would cache the null and skip the signal, resurrecting the
                # exact silent-zero state FU-11 closes. Pins the leg's ABSENCE.
                Mock Get-EXORecipient { throw 'A valid certificate could not be found in the certificate store.' }
                Mock Get-SafeLinksRule { New-RecipientScopedRule -Name 'SLCertFail' }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded | Should -BeFalse
                $result.MdoCoverageChecked | Should -BeFalse
                @($warns).Count | Should -Be 1
            }

            It 'TRANSIENT recipient failure flips the stage flag AND is not cached (a later lookup re-queries)' {
                Mock Get-EXORecipient { throw 'The request was throttled by the service (429). Please retry.' }
                Mock Get-SafeLinksRule { New-RecipientScopedRule -Name 'SLThrottled' }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded | Should -BeFalse
                $result.MdoCoverageChecked | Should -BeFalse
                @($warns).Count | Should -Be 1
                @($warns)[0] | Should -BeLike '*MDO coverage INCOMPLETE*Safe Links*'
                # Both occurrences hit the cmdlet: caching a transient $null poisons every
                # later lookup of the same identity for the rest of the run.
                Should -Invoke Get-EXORecipient -Times 2 -Exactly -ParameterFilter { $Identity -eq 'GhostRecipient' }
            }

            It 'built-in group resolution failure marks only the built-in stage incomplete' {
                Mock Resolve-GroupMembersWithCache {
                    $ResolutionFailed.Value = $true
                    return ,([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                }
                Mock Get-ATPBuiltInProtectionRule {
                    [PSCustomObject]@{ State='Enabled'; ExceptIfSentToMemberOf=@('Fixture') }
                }
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue
                $result.MdoBuiltInLoaded | Should -BeFalse
                $result.MdoCoverageChecked | Should -BeTrue
                Should -Invoke Resolve-GroupMembersWithCache -Times 1 -Exactly -ParameterFilter { $CheckCount }
            }

            It 'BUILT-IN EXCLUSION HOLDS: a resolution failure reached only through Built-in Protection leaves MdoCoverageChecked true' {
                # Stage 1 is excluded from the derived flag (PR #185 discriminator); the
                # counter is reset at the start of every participating stage so a built-in
                # resolution failure cannot leak into the Preset stage's verdict.
                Mock Get-EXORecipient { throw 'The request was throttled by the service (429). Please retry.' }
                Mock Get-ATPBuiltInProtectionRule {
                    [PSCustomObject]@{ State = 'Enabled'; Name = 'BuiltIn'; ExceptIfSentTo = @('GhostRecipient') }
                }

                $warns  = [System.Collections.Generic.List[string]]::new()
                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -SkippedWarnings $warns -WarningAction SilentlyContinue

                $result.MdoCoverageChecked  | Should -BeTrue
                $result.MdoPresetLoaded     | Should -BeTrue
                $result.MdoSafeLinksLoaded  | Should -BeTrue
                $result.MdoSafeAttachLoaded | Should -BeTrue
                $result.MdoAntiPhishLoaded  | Should -BeTrue
                @($warns).Count | Should -Be 0
            }

            It 'Each participating stage flips independently: a failure in <Stage> leaves the other three true' -ForEach @(
                @{ Stage = 'Preset';          Cmdlet = 'Get-ATPProtectionPolicyRule'; Flag = 'MdoPresetLoaded';     Others = @('MdoSafeLinksLoaded','MdoSafeAttachLoaded','MdoAntiPhishLoaded') }
                @{ Stage = 'Safe Attachments'; Cmdlet = 'Get-SafeAttachmentRule';      Flag = 'MdoSafeAttachLoaded'; Others = @('MdoPresetLoaded','MdoSafeLinksLoaded','MdoAntiPhishLoaded') }
                @{ Stage = 'Anti-Phishing';    Cmdlet = 'Get-AntiPhishRule';           Flag = 'MdoAntiPhishLoaded';  Others = @('MdoPresetLoaded','MdoSafeLinksLoaded','MdoSafeAttachLoaded') }
            ) {
                Mock Resolve-GroupMembersWithCache {
                    if ($null -ne $ResolutionFailed) { $ResolutionFailed.Value = $true }
                    return ,([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
                }
                Mock -CommandName $Cmdlet -MockWith { New-GroupScopedRule -Name 'GroupRule' }

                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue

                $result[$Flag]             | Should -BeFalse
                $result.MdoCoverageChecked | Should -BeFalse
                foreach ($o in $Others) { $result[$o] | Should -BeTrue -Because "$o resolved nothing and must not inherit another stage's failure" }
            }
        }

        Context 'Run-output evidence' {

            It 'A partial-failure run writes the INCOMPLETE warning naming the failed stage(s)' {
                Mock Get-AntiPhishRule { throw 'UnauthorizedAccessException: missing role' }
                Mock Write-Log { }

                $null = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue

                Should -Invoke Write-Log -Times 1 -Exactly -ParameterFilter {
                    $Level -eq 'WARN' -and $Message -like '*MDO coverage INCOMPLETE*' -and $Message -like '*Anti-Phishing*'
                }
            }

            It 'A fully successful run writes no INCOMPLETE warning' {
                Mock Write-Log { }

                $null = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue

                Should -Invoke Write-Log -Times 0 -Exactly -ParameterFilter {
                    $Message -like '*MDO coverage INCOMPLETE*'
                }
            }
        }
    }
}
