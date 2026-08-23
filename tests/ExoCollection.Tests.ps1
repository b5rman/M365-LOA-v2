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
                                 'MdoBuiltInLoaded','MdoPresetLoaded','MdoSafeLinksLoaded','MdoSafeAttachLoaded','MdoAntiPhishLoaded')) {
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

                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue

                $result.MdoSafeLinksLoaded | Should -BeFalse -Because 'a rule whose evaluation threw leaves coverage genuinely under-evaluated'
                $result.MdoCoverageChecked | Should -BeFalse
                # All five sources still present: the healthy Safe Links rule kept contributing.
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 5
                ($result.MdoCoverageByUpn['user@contoso.com'] -join ';') | Should -BeLike '*SafeLinks:SLGood*'
            }

            # cubic #185 P3: the per-rule flag flip shipped in FOUR stages -- pin the other
            # three the same way, so a broken inner catch in any of them cannot hide behind
            # the Safe Links test.
            It 'A <Stage> rule whose per-rule evaluation throws marks the stage not-loaded, while the healthy rule still contributes' -ForEach @(
                @{ Stage = 'Preset Security Policy'; Cmdlet = 'Get-ATPProtectionPolicyRule'; Flag = 'MdoPresetLoaded';     HealthyName = 'PGood';  HealthyPolicy = 'GoodPolicy'; HealthyLike = '*Preset:GoodPolicy*' }
                @{ Stage = 'Safe Attachments';      Cmdlet = 'Get-SafeAttachmentRule';      Flag = 'MdoSafeAttachLoaded'; HealthyName = 'SAGood'; HealthyPolicy = '';           HealthyLike = '*SafeAttach:SAGood*' }
                @{ Stage = 'Anti-Phishing';         Cmdlet = 'Get-AntiPhishRule';           Flag = 'MdoAntiPhishLoaded';  HealthyName = 'APGood'; HealthyPolicy = '';           HealthyLike = '*AntiPhish:APGood*' }
            ) {
                $bad = [PSCustomObject]@{ Name = 'BadRule' }
                $bad | Add-Member -MemberType ScriptProperty -Name 'State' -Value { throw 'rule evaluation exploded' }
                Mock -CommandName $Cmdlet -MockWith { @($bad, (New-TenantWideRule -Name $HealthyName -Policy $HealthyPolicy)) }

                $result = Get-ExoData -ExoConnected $true -SkipEXO $false -SkuInventoryData (New-ExoSkuFixture) -WarningAction SilentlyContinue

                $result[$Flag]             | Should -BeFalse -Because 'a rule whose evaluation threw leaves coverage genuinely under-evaluated'
                $result.MdoCoverageChecked | Should -BeFalse
                # All five sources still present: the healthy sibling rule kept contributing.
                $result.MdoCoverageByUpn['user@contoso.com'].Count | Should -Be 5
                ($result.MdoCoverageByUpn['user@contoso.com'] -join ';') | Should -BeLike $HealthyLike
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
