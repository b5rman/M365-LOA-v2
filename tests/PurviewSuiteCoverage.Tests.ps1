# PurviewSuiteCoverage.Tests.ps1 -- the commercial Microsoft Purview Suite is not included in a frontline
# compliance add-on, and no licence is read as covering a suite whose catalogue row cannot describe it
# (2026-10-13; the H1 finding of BUGS/2026-10-09-license-powershell-review.md).
#
# THE DEFECT. INFORMATION_PROTECTION_COMPLIANCE is the part number of the sellable Microsoft Purview Suite
# (formerly Microsoft 365 E5 Compliance, 10.40 a month). The catalogue wrote the same string into the rows
# of the frontline compliance add-ons to say "has Purview capability", and 070-DuplicateDetection read a part
# number in a parent's row as proof that the parent includes the product: Microsoft 365 F5 Compliance (7.40)
# "included" the 10.40 suite and booked 124.80 a year at High, and so did F5 Security + Compliance and
# Security and Compliance for Firstline Workers. The suite's OWN row names only Defender for Cloud Apps,
# because the catalogue has no token for any Purview service plan, so 070's second pass ("every plan the
# child provides is in the parent") read the suite as "fully covered" by Enterprise Mobility + Security E5
# and by every other licence carrying that one plan.
#
# THE FACTS (Microsoft Learn, "Product names and service plan identifiers for licensing", read 2026-10-13).
# The Purview Suite's plan list (23 plans) and F5 Compliance's (21) each hold plans the other lacks: the
# suite has Data Classification in Microsoft 365 and Information Protection and Governance Analytics -
# Standard, which F5 Compliance lacks; F5 Compliance has Data Loss Prevention and Exchange Online Archiving,
# which the suite lacks. Security and Compliance for Firstline Workers lacks Data Investigations,
# Information Governance, Insider Risk Management and Records Management of the suite's list -- and of F5
# Compliance's. F5 Security + Compliance carries every one of F5 Compliance's 21 plans. Microsoft 365 E5
# carries every plan of the suite. The Purview Suite (FLW) and the Purview Suite for Business have no row
# on that page; a rights list is not a plan list (tests/CatalogueLearnRows.Tests.ps1), so the audit claims
# nothing about them beyond what a parent's row names.
#
# THE FIX. (1) The Purview Suite token leaves the five rows that carried it falsely; F5 Security +
# Compliance's row names F5 Compliance, the product it includes. (2) M365SkuData.json's new
# partialSuiteRows key names the sellable suites whose row cannot describe them (the Purview Suite, the
# Purview Suite (FLW), the Purview Suite for Business, F5 Compliance); Initialize-SkuData reads it into
# SkuData.PartialSuiteRows and 070 never runs its component-subset pass for a member -- only a parent row
# that names the licence or its coverage alias covers it. (3) The Purview Suite for Business gains the
# coverage alias to the Purview Suite that the (FLW) suite and F5 Compliance already had, so each stays
# covered by the Microsoft 365 E5 family, whose rows name the suite. An older catalogue without the key
# reads every suite as before.
#
# Every fixture is synthetic (contoso.com). Mutants: ~/.claude/tools/mutants/PurviewSuiteCoverage.mutants.ps1.
using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:pscRoot     = (Resolve-Path "$PSScriptRoot\..").Path
    $script:pscSkuData  = Initialize-SkuData -ScriptRoot $script:pscRoot
    $script:pscJson     = Get-Content -LiteralPath (Join-Path $script:pscRoot 'data\M365SkuData.json') -Raw -Encoding UTF8 | ConvertFrom-Json
    $script:psc070      = @(Import-Scenarios -Path (Join-Path $script:pscRoot 'scenarios') | Where-Object { $_.Tag -eq 'DUPLICATE' })[0]
    # 2026-10-25: Power Apps Premium joined the set (its row names only its in-app Power Automate plan; tests/PowerAutomateCatalogue.Tests.ps1).
    $script:pscPartial  = @('INFORMATION_PROTECTION_COMPLIANCE', 'PURVIEW_SUITE_FLW', 'M365_PURVIEW_SUITE_BUSINESS', 'SPE_F5_COMP', 'POWERAPPS_PER_USER')
    $script:pscStripped = @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW', 'M365_PURVIEW_SUITE_BUSINESS')

    function script:New-PscTenant {
        param($SkuData = $script:pscSkuData)
        return @{
            SkuData = $SkuData; TenantFamily = 'Enterprise'
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }
        }
    }
    # 070 alone, through Invoke-Scenarios (the engine stamps the tag), on an active member seat holding $Skus.
    function script:Invoke-Psc070 {
        param([string[]]$Skus, $SkuData = $script:pscSkuData)
        $ctx = [UserContext]::new()
        $ctx.UPN = 'testuser@contoso.com'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        $ctx.SkuList = $Skus
        $monthly = [decimal]0; foreach ($k in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $k) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 10
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        # The leading comma keeps an EMPTY or one-card result an array on the way out of the function
        # (a bare return unrolls it; under StrictMode .Count on the unrolled $null is an error, not 0).
        return , @(Invoke-Scenarios -Scenarios @($script:psc070) -Context $ctx -TenantContext (New-PscTenant -SkuData $SkuData) |
            Where-Object { $_.Tag -in @('DUPLICATE', 'DUPLICATE_REVIEW') })
    }
    function script:Get-PscAnnual { param([string]$Sku) return [math]::Round([decimal](Get-SkuMonthlyPrice $Sku) * 12, 2) }
}

Describe 'Purview Suite coverage 2026-10-13 -- the catalogue rows and the partial-row key' {
    It 'no frontline or business compliance row carries the Purview Suite token any more: <_>' -ForEach @('SPE_F5_COMP', 'SPE_F5_SECCOMP', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW', 'M365_PURVIEW_SUITE_BUSINESS') {
        $row = @($script:pscJson.suiteIncludes.$_)
        $row.Count | Should -BeGreaterThan 0 -Because "non-vacuity: $_ has a row"
        $row | Should -Not -Contain 'INFORMATION_PROTECTION_COMPLIANCE' -Because "Learn's plan list for $_ (or, for the two Purview suites, no plan list at all) does not make it the sellable Purview Suite"
    }
    It 'the Microsoft 365 E5 family still names the Purview Suite, which Learn lists plan for plan inside E5' {
        foreach ($e5 in @('SPE_E5', 'MICROSOFT365_E5', 'SPE_E5_NOPSTNCONF', 'SPE_E5_CALLINGMINUTES', 'Microsoft_365_E5_(no_Teams)')) {
            @($script:pscJson.suiteIncludes.$e5) | Should -Contain 'INFORMATION_PROTECTION_COMPLIANCE' -Because "$e5 includes the suite"
        }
    }
    It 'F5 Security + Compliance names F5 Compliance, every one of whose 21 plans it carries (Learn)' {
        @($script:pscJson.suiteIncludes.SPE_F5_SECCOMP) | Should -Contain 'SPE_F5_COMP'
        @($script:pscJson.suiteIncludes.M365_SECURITY_COMPLIANCE_FOR_FLW) | Should -Not -Contain 'SPE_F5_COMP' -Because 'Security and Compliance for Firstline Workers lacks four of F5 Compliance''s plans on Learn'
    }
    It 'partialSuiteRows names exactly the four sellable suites whose row cannot describe them, and Power Apps Premium' {
        $script:pscJson.PSObject.Properties.Name | Should -Contain 'partialSuiteRows'
        @($script:pscJson.partialSuiteRows) | Sort-Object | Should -Be ($script:pscPartial | Sort-Object)
    }
    It 'every partial row names nothing the catalogue can discriminate on (Defender for Cloud Apps, the archive on F5 Compliance and, since 2026-10-14, on the Purview Suite FLW): <_>' -ForEach @('INFORMATION_PROTECTION_COMPLIANCE', 'PURVIEW_SUITE_FLW', 'M365_PURVIEW_SUITE_BUSINESS', 'SPE_F5_COMP') {
        $row = @($script:pscJson.suiteIncludes.$_)
        $row.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the row exists and is partial, not absent'
        $row | Where-Object { $_ -notin @('ADALLOM_S_STANDALONE', 'EXCHANGE_ARCHIVE') } | Should -BeNullOrEmpty -Because 'a row that could discriminate would not need the key'
    }
    It 'the Purview Suite for Business gains the coverage alias to the Purview Suite that the (FLW) suite and F5 Compliance already had' {
        foreach ($child in @('M365_PURVIEW_SUITE_BUSINESS', 'PURVIEW_SUITE_FLW', 'SPE_F5_COMP', 'SPE_F5_COMP_GCC')) {
            $script:pscJson.skuCoverageAliases.$child | Should -Be 'INFORMATION_PROTECTION_COMPLIANCE' -Because "$child is covered by a licence that includes the Purview Suite -- the E5 family"
        }
    }
    It 'Initialize-SkuData reads the key into SkuData.PartialSuiteRows, a case-insensitive set of the five' {
        $set = $script:pscSkuData.PartialSuiteRows
        # Not piped: a HashSet on the pipeline enumerates into its members.
        $set.GetType().FullName | Should -Match '^System\.Collections\.Generic\.HashSet`1\[\[System\.String'
        $set.Count | Should -Be 5
        foreach ($k in $script:pscPartial) { $set.Contains($k) | Should -BeTrue -Because $k }
        $set.Contains('spe_f5_comp') | Should -BeTrue -Because 'the comparer ignores case, like every other SKU set'
        $set.Contains('SPE_F5_SECCOMP') | Should -BeFalse -Because 'its security plans make its row discriminating; it is covered by the subset test as before'
    }
    It 'a catalogue without the key gives an EMPTY set, never $null' {
        $tree = Join-Path $TestDrive 'nokey'
        $dir = Join-Path $tree 'data'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        Copy-Item -LiteralPath (Join-Path $script:pscRoot 'data\M365SkuPricing.csv') -Destination $dir
        $raw = Get-Content -LiteralPath (Join-Path $script:pscRoot 'data\M365SkuData.json') -Raw -Encoding UTF8
        $stripped = $raw -replace '(?m)^\s*"partialSuiteRows":[^\r\n]*\r?\n', ''
        $stripped | Should -Not -Match 'partialSuiteRows' -Because 'the control catalogue has no key'
        $stripped | Should -Not -Be $raw -Because 'non-vacuity: the line was there to strip'
        [System.IO.File]::WriteAllText((Join-Path $dir 'M365SkuData.json'), $stripped, [System.Text.UTF8Encoding]::new($false))
        $old = Initialize-SkuData -ScriptRoot $tree
        # Leave the module-scope catalogue as the suite expects it, before any assertion: a failing one must not leave the stripped catalogue (or the
        # inline fallback, when the stripped file was not read) under every Describe that follows.
        $script:pscSkuData = Initialize-SkuData -ScriptRoot $script:pscRoot
        # Control: the stripped catalogue WAS READ. A catalogue that is not read at all (the file in the wrong folder, a missing file) leaves the same
        # empty PartialSuiteRows, so the assertions below could not tell "an older catalogue" from "no catalogue". SkuDataLoaded is set only once the
        # JSON parsed; the rows of the five partial suites are the content proof, because only the file carries them (the inline fallback holds
        # eight suites, none of them a Purview one -- and it DOES hold SPE_E5, so that row would not tell the two apart).
        $old.SkuDataLoaded | Should -BeTrue -Because 'the stripped catalogue was read; a catalogue that was never read gives the same empty set'
        foreach ($k in $script:pscPartial) {
            $old.SuiteIncludes.ContainsKey($k) | Should -BeTrue -Because "the stripped catalogue still carries the $k row, so the only thing it lacks is the key"
        }
        # Not piped: an empty HashSet on the pipeline is nothing, which -Not -BeNull would read as $null.
        ($null -ne $old.PartialSuiteRows) | Should -BeTrue -Because 'an older catalogue gives an empty set, never $null'
        $old.PartialSuiteRows.GetType().FullName | Should -Match 'HashSet'
        $old.PartialSuiteRows.Count | Should -Be 0
    }
}

Describe 'Purview Suite coverage 2026-10-13 -- 070 through its real Evaluate' {
    It 'books nothing: <Why> (<Skus>)' -ForEach @(
        @{ Skus = @('SPE_F5_COMP', 'INFORMATION_PROTECTION_COMPLIANCE');                  Why = 'F5 Compliance (7.40) does not include the Purview Suite (10.40); master booked 124.80 at High' }
        @{ Skus = @('SPE_F5_SECCOMP', 'INFORMATION_PROTECTION_COMPLIANCE');               Why = 'F5 Security + Compliance does not include the Purview Suite; master booked 124.80' }
        @{ Skus = @('M365_SECURITY_COMPLIANCE_FOR_FLW', 'INFORMATION_PROTECTION_COMPLIANCE'); Why = 'Security and Compliance for FLW does not include the Purview Suite; master booked 124.80' }
        @{ Skus = @('EMSPREMIUM', 'INFORMATION_PROTECTION_COMPLIANCE');                   Why = 'EMS E5 carries two of the suite''s 23 plans (Defender for Cloud Apps, AIP Premium P2); master read it as fully covered, 124.80' }
        @{ Skus = @('EMSPREMIUM', 'PURVIEW_SUITE_FLW');                                   Why = 'the same for the Purview Suite (FLW)' }
        @{ Skus = @('EMSPREMIUM', 'M365_PURVIEW_SUITE_BUSINESS');                         Why = 'the same for the Purview Suite for Business' }
        @{ Skus = @('SPE_F5_COMP', 'PURVIEW_SUITE_FLW');                                  Why = 'since 2026-10-14 the FLW suite is F5 Compliance renamed, one product under two part numbers: neither row names the other and the FLW part number has no price row, so nothing is put forward (disclosed); master booked 72.00 (the v0.9.230 known limit 2)' }
        @{ Skus = @('M365_SECURITY_COMPLIANCE_FOR_FLW', 'SPE_F5_COMP');                   Why = 'Security and Compliance for FLW lacks four of F5 Compliance''s plans on Learn; master booked 88.80' }
        @{ Skus = @('M365EDU_A5_STUUSEBNFT', 'SPE_F5_COMP');                              Why = 'a row with Defender for Cloud Apps and the archive but no Purview Suite proves nothing about F5 Compliance' }
        @{ Skus = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS');                                Why = 'Business Premium carries no Defender for Cloud Apps: no card on master either (the control for the key)' }
        # The four flips the adversarial review found (2026-10-13): the bigger frontline add-ons beside the
        # two Purview suites. Master booked 72.00 at High on each through pass 2 (the suite's row, a
        # subset); nobody can say either add-on includes either suite, and 070's pass 1 chases the
        # CHILD's alias only, so F5 Security + Compliance's F5 Compliance token covers neither suite here.
        @{ Skus = @('SPE_F1', 'SPE_F5_SECCOMP', 'PURVIEW_SUITE_FLW');                   Why = 'F5 Security + Compliance beside the (FLW) suite: master booked 72.00 (included in); since 2026-10-14 the FLW part number has no price row, so 070 never puts it forward (the priced twin is pinned below)' }
        @{ Skus = @('SPE_F1', 'SPE_F5_SECCOMP', 'M365_PURVIEW_SUITE_BUSINESS');         Why = 'F5 Security + Compliance beside the Business suite: master booked 72.00 (fully covered by)' }
        @{ Skus = @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW'); Why = 'Security and Compliance for FLW beside the (FLW) suite: master booked 72.00; unpriced since 2026-10-14' }
        @{ Skus = @('SPE_E5', 'PURVIEW_SUITE_FLW');                                       Why = 'since 2026-10-14 the FLW part number has no price row (it is on no Microsoft page), and 070 never puts an unpriced licence forward; priced as its product it books -- pinned below' }
        @{ Skus = @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'M365_PURVIEW_SUITE_BUSINESS'); Why = 'Security and Compliance for FLW beside the Business suite: master booked 72.00' }
    ) {
        $r = Invoke-Psc070 -Skus $Skus
        $r.Count | Should -Be 0 -Because $Why
    }
    It 'books: <Why> (<Skus> -> <Child> <Figure>)' -ForEach @(
        @{ Skus = @('SPE_E5', 'INFORMATION_PROTECTION_COMPLIANCE');          Child = 'INFORMATION_PROTECTION_COMPLIANCE'; Figure = 124.80; Phrase = 'included in Microsoft 365 E5';                          Why = 'E5 names the suite and Learn lists every one of its plans inside E5' }
        @{ Skus = @('Microsoft_365_E5_(no_Teams)', 'INFORMATION_PROTECTION_COMPLIANCE'); Child = 'INFORMATION_PROTECTION_COMPLIANCE'; Figure = 124.80; Phrase = 'included in'; Why = 'an E5 spelling with its own row names the suite too' }
        @{ Skus = @('SPE_E5', 'M365_PURVIEW_SUITE_BUSINESS');                Child = 'M365_PURVIEW_SUITE_BUSINESS'; Figure = 72.00;  Phrase = 'included in Microsoft 365 E5';                          Why = 'the NEW coverage alias keeps the card master booked through the subset test' }
        @{ Skus = @('SPE_E5', 'SPE_F5_COMP');                                Child = 'SPE_F5_COMP';                 Figure = 88.80;  Phrase = 'included in Microsoft 365 E5';                          Why = 'the coverage alias: E5 includes the suite, so it covers F5 Compliance' }
        @{ Skus = @('SPE_E5', 'SPE_F5_SECCOMP');                             Child = 'SPE_F5_SECCOMP';              Figure = 144.00; Phrase = 'fully covered by Microsoft 365 E5';                     Why = 'a row with security plans is discriminating; the subset test still runs for it, and the F5 Compliance token it now carries resolves through the alias' }
        @{ Skus = @('SPE_F5_SECCOMP', 'SPE_F5_COMP');                        Child = 'SPE_F5_COMP';                 Figure = 88.80;  Phrase = 'included in Microsoft 365 F5 Security \+ Compliance Add-on'; Why = 'the bigger add-on''s row names F5 Compliance (Learn: all 21 plans)' }
        @{ Skus = @('SPE_E5', 'EMSPREMIUM');                                 Child = 'EMSPREMIUM';                  Figure = 196.56; Phrase = 'fully covered by Microsoft 365 E5';                     Why = 'CONTROL: the subset test is untouched for a suite whose row describes it' }
    ) {
        $r = Invoke-Psc070 -Skus $Skus
        $r.Count | Should -Be 1 -Because $Why
        $r[0].Tag | Should -Be 'DUPLICATE'
        $r[0].Confidence | Should -Be 'High'
        @($r[0].Metadata.FlaggedSkus) | Should -Be @($Child)
        $r[0].Savings | Should -Be ([decimal]$Figure)
        $r[0].Savings | Should -Be (Get-PscAnnual $Child) -Because 'the figure is the child''s own annual price, read off the shipped price list'
        $r[0].Text | Should -Match $Phrase
    }
    It 'the first finding of the review, measured: F5 Compliance beside the Purview Suite on an F3 seat books nothing, and the E5 twin books the suite' {
        (Invoke-Psc070 -Skus @('SPE_F1', 'SPE_F5_COMP', 'INFORMATION_PROTECTION_COMPLIANCE')).Count | Should -Be 0
        $twin = Invoke-Psc070 -Skus @('SPE_F1', 'SPE_E5', 'INFORMATION_PROTECTION_COMPLIANCE')
        $twin.Count | Should -Be 1
        $twin[0].Savings | Should -Be ([decimal]124.80)
    }
}

Describe 'Purview Suite FLW 2026-10-14 -- F5 Compliance renamed: priced as its product, 070 reads it as it reads F5 Compliance' {
    BeforeAll {
        # The catalogue's PURVIEW_SUITE_FLW part number has no price row (it is on no Microsoft page), and
        # 070 never puts an unpriced licence forward. Priced here at F5 Compliance's figure, in the module
        # scope Get-SkuMonthlyPrice reads, to prove the coverage reads; the catalogue is reloaded after.
        & (Get-Module Helpers) { $script:SkuData.MonthlyPrices['PURVIEW_SUITE_FLW'] = [decimal]7.40 }
        $script:pscFlwAnnual = [math]::Round([decimal]7.40 * 12, 2)
    }
    AfterAll {
        $script:pscSkuData = Initialize-SkuData -ScriptRoot $script:pscRoot
        (Get-SkuMonthlyPrice 'PURVIEW_SUITE_FLW') | Should -Be ([decimal]0) -Because 'the injected price is gone with the reload'
    }
    It 'non-vacuity: the row is F5 Compliance''s and the price is injected' {
        @($script:pscJson.suiteIncludes.PURVIEW_SUITE_FLW | Sort-Object) | Should -Be @($script:pscJson.suiteIncludes.SPE_F5_COMP | Sort-Object)
        (Get-SkuMonthlyPrice 'PURVIEW_SUITE_FLW') | Should -Be ([decimal]7.40)
    }
    It 'beside Microsoft 365 E5 it is put forward as included (the coverage alias to the Purview Suite, which E5 names), at its price' {
        $r = Invoke-Psc070 -Skus @('SPE_E5', 'PURVIEW_SUITE_FLW')
        $r.Count | Should -Be 1
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('PURVIEW_SUITE_FLW')
        $r[0].Savings | Should -Be $script:pscFlwAnnual
        $r[0].Text | Should -Match 'Microsoft Purview Suite FLW \(included in Microsoft 365 E5\)'
    }
    It 'the archiving add-on beside it is put forward as included in it: the row carries the archive' {
        $r = Invoke-Psc070 -Skus @('PURVIEW_SUITE_FLW', 'EXCHANGEARCHIVE_ADDON')
        $r.Count | Should -Be 1
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('EXCHANGEARCHIVE_ADDON')
        $r[0].Text | Should -Match 'included in Microsoft Purview Suite FLW'
    }
    It 'books nothing, disclosed: <Why> (<Skus>)' -ForEach @(
        @{ Skus = @('SPE_F1', 'SPE_F5_SECCOMP', 'PURVIEW_SUITE_FLW'); Why = 'F5 Security + Compliance includes F5 Compliance (its row names SPE_F5_COMP), but the FLW suite''s coverage alias is the Purview Suite and 070''s pass 1 chases the child''s alias one product deep -- filed, not changed here' }
        @{ Skus = @('SPE_F1', 'SPE_F5_COMP', 'PURVIEW_SUITE_FLW');   Why = 'one product under two part numbers: neither row names the other, and a partial row never takes the subset pass' }
        @{ Skus = @('EMSPREMIUM', 'PURVIEW_SUITE_FLW');              Why = 'EMS E5 names neither the FLW suite nor the Purview Suite' }
        @{ Skus = @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW'); Why = 'Security and Compliance for FLW lacks four of F5 Compliance''s plans' }
    ) {
        (Invoke-Psc070 -Skus $Skus).Count | Should -Be 0 -Because $Why
    }
}

Describe 'Purview Suite coverage 2026-10-13 -- the key decides, an older catalogue reads as before' {
    BeforeAll {
        # The shipped catalogue with the key EMPTIED (what Initialize-SkuData gives an older catalogue)
        # and with the key ABSENT from the hashtable (a caller that built SkuData by hand).
        $script:pscEmptied = $script:pscSkuData.Clone()
        $script:pscEmptied['PartialSuiteRows'] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $script:pscAbsent = $script:pscSkuData.Clone()
        $script:pscAbsent.Remove('PartialSuiteRows')
    }
    It 'with the key emptied, EMS E5 is read as fully covering the Purview Suite again -- the subset test over the partial row is what the key switches off' {
        $r = Invoke-Psc070 -Skus @('EMSPREMIUM', 'INFORMATION_PROTECTION_COMPLIANCE') -SkuData $script:pscEmptied
        $r.Count | Should -Be 1
        $r[0].Savings | Should -Be ([decimal]124.80)
        $r[0].Text | Should -Match 'fully covered by Enterprise Mobility \+ Security E5'
    }
    It 'with the key absent from SkuData, 070 still runs (an empty set, never $null): E5 covers the suite through pass 1 and EMS E5 through the old subset test' {
        $e5 = Invoke-Psc070 -Skus @('SPE_E5', 'INFORMATION_PROTECTION_COMPLIANCE') -SkuData $script:pscAbsent
        $e5.Count | Should -Be 1
        $e5[0].Savings | Should -Be ([decimal]124.80)
        $ems = Invoke-Psc070 -Skus @('EMSPREMIUM', 'INFORMATION_PROTECTION_COMPLIANCE') -SkuData $script:pscAbsent
        $ems.Count | Should -Be 1 -Because 'an older catalogue reads as before; the row fix alone cannot close the subset test'
    }
    It 'with the key emptied, F5 Compliance beside the Purview Suite books through the subset route alone: the row fix closed pass 1 ("included in"), the key closes pass 2 ("fully covered")' {
        # The suite's row is [Defender for Cloud Apps], and F5 Compliance's row carries that plan: the
        # second route the key closes. Master's card read "included in" (pass 1, the token in the
        # row); this one reads "fully covered" (pass 2), the proof that the row fix and the key each
        # close one route and neither closes both.
        $r = Invoke-Psc070 -Skus @('SPE_F5_COMP', 'INFORMATION_PROTECTION_COMPLIANCE') -SkuData $script:pscEmptied
        $r.Count | Should -Be 1 -Because 'non-vacuity for the key: without it the subset route books the suite beside F5 Compliance'
        @($r[0].Metadata.FlaggedSkus) | Should -Be @('INFORMATION_PROTECTION_COMPLIANCE')
        $r[0].Text | Should -Match 'fully covered by Microsoft 365 F5 Compliance Add-on'
        $r[0].Text | Should -Not -Match 'included in' -Because 'pass 1 is closed by the row fix whatever the key says'
    }
}
