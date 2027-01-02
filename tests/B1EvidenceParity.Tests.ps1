# Offline comparisons only. No account data, installed SDK or live service is required.
param([switch]$SaveEvidence)

Describe 'B1 C0 evidence parity' {
    BeforeAll {
        . "$PSScriptRoot/B1Parity/Compare.ps1"
        . "$PSScriptRoot/B1Parity/Transfer.ps1"
        . "$PSScriptRoot/B1Parity/Inventory.ps1"
        . "$PSScriptRoot/B1Parity/Fixtures.ps1"
        . "$PSScriptRoot/B1Parity/Outcomes.ps1"
        # Flip only the specific phase delivered by a future correction. Its
        # baseline, readable twin and cents stay fixed. All others use strict parity.
        $script:phaseBySchedule=@{
            LargeOut='Declared'
            LargeIn='Declared'
            ContinuedIn='Declared'
            ContinuedOut='Declared'
            DefenderTarget='Declared'
            DefenderException='Declared'
            Paging='Declared'
        }
        $script:pair = Invoke-B1Comparison -Root (Split-Path $PSScriptRoot) -Work $TestDrive
        if ($SaveEvidence) {
            $script:evidencePath=Join-Path (Split-Path $PSScriptRoot) ('output/c3-evidence/Reference-' + [guid]::NewGuid().ToString('N'))
            [void](New-Item $evidencePath -ItemType Directory -Force)
            $pair.Base | ConvertTo-Json -Depth 60 -WarningAction Stop | Set-Content "$evidencePath/Core.json"
            Get-B1Inventory $pair.BaselineTree | Set-Content "$evidencePath/Field-inventory.txt"
        }
    }

    It 'keeps Core identical on the original C0 and post-278 references' {
        $historical=New-B1Tree (Split-Path $PSScriptRoot) $TestDrive original -Historical
        # A miswired -Historical switch would otherwise compare the same tree twice.
        $file='scenarios/278-BundleOpportunity.ps1'
        (Get-FileHash "$historical/$file").Hash | Should -Not -Be (Get-FileHash "$($pair.BaselineTree)/$file").Hash
        $original=Invoke-B1Arm $historical "$TestDrive/originalCore" Core
        # The preserved C0 Core result, independent of both fresh executions.
        $savings=294.72d,371.64d,350.88d,371.64d,76.44d,58.68d,226.56d,91.44d,33.60d,0d
        $original.Rows.Count | Should -Be 10
        foreach ($i in 0..9) {
            ConvertTo-B1Money $original.Rows[$i].Savings | Should -Be $savings[$i]
            ConvertTo-B1Money $original.Rows[$i].Compliance | Should -Be $(if ($i -eq 4) {109.68d} else {0d})
        }
        Compare-B1Results $original $pair.Base | Should -BeNullOrEmpty
    }

    It 'CollectorParity reaches both transports with size before membership' {
        $pair.Base.Requests[0].Split('|')[0] | Should -BeExactly 'size:target'
        $pair.Base.Requests[1].Split('|')[0] | Should -BeExactly 'page:target:1'
    }
    It 'PolicyMapParity records the positive 255 seat and the nonmatch' {
        $pair.Base.Stamps[0].CaPolicies | Should -BeExactly 'Credit'
        $pair.Base.Stamps[1].CaPolicies | Should -BeExactly ''
        $pair.Base.Rows[0].Producer | Should -Contain 255
    }
    It 'TargetLicenseParity assesses a real exported row' {
        $pair.Base.Assessed | Should -Be 10
        foreach ($package in $pair.Base.Packages) {
            $package.Members.Count | Should -Be $package.Count
            $package.Members.Position | Should -Not -BeNullOrEmpty
        }
        ConvertTo-B1Money $pair.Base.ComplianceLane[0].Amount | Should -Be 109.68d
    }
    It 'matches the frozen baseline across processes' {
        $pair.Differences | Should -BeNullOrEmpty
    }

    It 'replays the baseline identically before comparing the candidate' {
        $pair.Drift | Should -BeNullOrEmpty
        $pair.Base.Stamps.Count | Should -Be 10
        $pair.Base.RolesComplete | Should -BeTrue
        ($pair.Base.Requests -replace '\|.*$','') | Should -Be @('size:target','page:target:1','size:exception','page:exception:1',
            'size:credit','page:credit:1','size:risk','page:risk:1')
    }

    It 'retains the inclusion cost on 255 and one priced P2 compliance leg on 110' {
        $pair.Base.Stamps[0].MatchedScopedCaPolicy | Should -BeTrue
        $pair.Base.Stamps[4].MatchedScopedRiskPolicy | Should -BeTrue
        ConvertTo-B1Money $pair.Base.Rows[0].Savings | Should -Be 294.72d
        ConvertTo-B1Money $pair.Base.Rows[1].Savings | Should -Be 371.64d
        ConvertTo-B1Money $pair.Base.Rows[4].Compliance | Should -Be 109.68d
        $cost=@($pair.Base.Summary | Where-Object Category -eq 'Estimated Annual Compliance Cost')
        $cost.Count | Should -Be 1
        ConvertTo-B1Money $cost[0].'Annual Amount (EUR)' | Should -Be 109.68d
        ConvertTo-B1Money $pair.Base.Alternatives[0].ComplianceAddOnMonthlyEUR | Should -Be 6.41d
    }

    It 'transfers Defender credit and exception through both stages and the CSV' {
        $pair.Base.Defender[2] | Should -BeExactly 'SafeLinks:Scope'
        $pair.Base.Defender[3] | Should -BeNullOrEmpty
        $pair.Base.SafeLinksLoaded | Should -BeTrue
        $pair.Base.Stamps[2].MdoPolicyCoverage | Should -BeExactly 'SafeLinks:Scope'
        $pair.Base.Stamps[2].MdoCoverageNonBuiltIn | Should -BeTrue
        $pair.Base.Stamps[3].MdoPolicyCoverage | Should -BeNullOrEmpty
        ((ConvertTo-B1Money $pair.Base.Rows[3].Savings) - (ConvertTo-B1Money $pair.Base.Rows[2].Savings)) | Should -Be 20.76d
        ConvertTo-B1Money $pair.Base.Alternatives[2].ComplianceAddOnMonthlyEUR | Should -Be 1.73d
        $pair.Base.Alternatives[3].ComplianceAddOnMonthlyEUR | Should -Be 0
    }

    It 'keeps one E3 claim, a real standalone downgrade and a separate P2 claim' {
        $pair.Base.Rows[5].Breakdown | Should -BeExactly 'SUITE_INVERSION=58.68'
        $pair.Base.Rows[6].Breakdown | Should -BeExactly 'E3_TO_E1=226.56'
        $pair.Base.Rows[6].Producer | Should -Contain 190
        $pair.Base.Rows[7].Breakdown | Should -BeExactly 'SUITE_INVERSION=58.68;ENTRA_P2_DOWNGRADE=32.76'
        ConvertTo-B1Money $pair.Base.Rows[7].Savings | Should -Be 91.44d
        ConvertTo-B1Money $pair.Base.Rows[8].Savings | Should -Be 33.60d
        $pair.Base.Rows[8].Ineligible | Should -Match 'NEVER_ACTIVATED'
        $pair.Base.Rows[8].Producer | Should -Contain 271
        $pair.Base.Alternatives[8].IsD2Consolidation | Should -BeTrue
        $pair.Base.Alternatives[8].Realization | Should -BeExactly Additional
        ConvertTo-B1Money $pair.Base.Committed | Should -Be 1691.88d
        ConvertTo-B1Money $pair.Base.Additional | Should -Be 379.32d
        @($pair.Base.Packages.Amount | ForEach-Object { ConvertTo-B1Money $_ }) | Should -Contain 183.72d
    }

    It 'detects removing the actual credited match in an independent scratch baseline' {
        $changed=New-B1Tree (Split-Path $PSScriptRoot) $TestDrive 'lost-credit'
        $scriptFile=Join-Path $changed 'Invoke-M365LOA.ps1'
        $source=Get-Content $scriptFile -Raw
        $needle='$ctx.CaPolicies = if ($preCA.ContainsKey($upn))'
        $source.Split($needle,[StringSplitOptions]::None).Count | Should -Be 2
        Set-Content $scriptFile $source.Replace($needle,'$ctx.CaPolicies = if ($false)')
        $altered=Invoke-B1Arm $changed "$TestDrive/lost-run"
        Assert-B1Sensitivity $pair.Base $altered
        $altered.Stamps[0].CaPolicies | Should -BeExactly ''
        $altered.Rows[0].Producer | Should -Contain 255
        ConvertTo-B1Money $altered.Rows[0].Savings | Should -Be 371.64d
        $altered.Alternatives[0].ComplianceAddOnMonthlyEUR | Should -Be 0
        $diff=@(Compare-B1Results $pair.Base $altered)
        foreach ($name in 'Stamps','Rows','Summary','Export','Alternatives') { $diff | Should -Contain $name }
        # Execute both real booking workers with only the transfer call removed.
        $scratch=Join-Path $TestDrive 'no-transfer'
        Copy-Item "$PSScriptRoot/B1Parity" $scratch -Recurse
        $bookFile=Join-Path $scratch 'Book.ps1'
        $book=Get-Content $bookFile -Raw
        $call='Set-B1Stamp $seat $map.Stamps[$n-1]'
        $book.Split($call,[StringSplitOptions]::None).Count | Should -Be 2
        Set-Content $bookFile $book.Replace($call,'')
        . "$scratch/Compare.ps1"
        $ignoredBase=Invoke-B1Arm $pair.BaselineTree "$TestDrive/ignored-master"
        $ignoredChange=Invoke-B1Arm $changed "$TestDrive/ignored-change"
        @(Compare-B1Results $ignoredBase $ignoredChange) | Should -Be @('Stamps')
        { Assert-B1Sensitivity $ignoredBase $ignoredChange } | Should -Throw '*booking*'
    }

    It 'requires a typed complete transport including empty sets, comparers and nested fields' {
        $set=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        [void]$set.Add('Known')
        $data=@{ Internal=@{ Known=$set; Complete=$false; Refs=[string[]]@(); Missing=$null } }
        $back=Copy-B1Result $data
        $back.Internal.Known.Contains('KNOWN') | Should -BeTrue
        $back.Internal.Refs.GetType() | Should -Be ([string[]])
        $back.Internal.Remove('Missing')
        { Restore-B1Value $data $back } | Should -Throw '*key count*'
    }

    It 'pins the 19 scenario files and normalized financial operands to the frozen tree' {
        $base=Get-B1Inventory $pair.BaselineTree
        $current=Get-B1Inventory $pair.CandidateTree
        @($base | Where-Object { $_ -like 'scenarios/*' } | ForEach-Object { $_.Split('|')[0] } | Sort-Object -Unique).Count | Should -Be 19
        $base.Count | Should -BeGreaterThan 190
        @($base | Where-Object { $_ -like 'modules/Classes.psm1|*' }).Count | Should -Be 4
        # Collector records include the schedule gap diagnostic and the CA load predicate.
        $collector='modules/EntraCollection.psm1|Get-EntraData|*'
        $changed=@($current | Where-Object { $_ -like $collector })
        $changed.Count | Should -Be 12
        $bytes=[Text.Encoding]::UTF8.GetBytes(($changed -join "`n"))
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($bytes)) | Should -BeExactly '8E3F15BAF38093339ACE96926CE7DD9C26D8553E94488EF562A5D2F6A066A270'
        # C3 moves the actual mapper into EntraCollection and changes the
        # presentation reads. Pin BOTH complete ordered inventories, duplicates
        # included. Report the changed expressions on drift.
        $base.Count | Should -Be 197
        # C5 records five existing pricing operands in presentation metadata
        # (025 twice, 050, 255, 260). The Helpers export list also gained
        # the display-only Intune matcher. Keep every occurrence pinned.
        $modulePath='modules/CaConsultantDiagnostics.psm1'
        $prior=@($current | Where-Object { $_.Split('|')[0] -cne $modulePath })
        $extra=@($current | Where-Object { $_.Split('|')[0] -ceq $modulePath })
        $prior.Count | Should -Be 226
        # Register items 36 and 38: the Helpers export list gained the four functions that settle a duplicate claim beside a moved suite.
        # Register item 23: it gained Get-LoaCommercialSku. Register item 74: it gained Test-SkuKeptWithMovedPlan.
        # Register item 34: it gained the function that writes the shared computer activation column.
        $priorBytes=[Text.Encoding]::UTF8.GetBytes(($prior -join [char]10))
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($priorBytes)) | Should -BeExactly 'F0089F2237503CCEE5B6E15D04798AC7FC8B607A43F2FB8BA85E38C540479B3F'
        $extra.Count | Should -Be 6
        $extra | Should -BeExactly @(
            'modules/CaConsultantDiagnostics.psm1|Get-LoaCaDiagnosticIssue|''CaPoliciesIncludeAll''|''CaPoliciesIncludeAll'',''CaPoliciesScoped'',''RiskPoliciesIncludeAll'',''RiskPoliciesScoped'''
            'modules/CaConsultantDiagnostics.psm1|Get-LoaCaDiagnosticIssue|''CaPoliciesScoped''|''CaPoliciesIncludeAll'',''CaPoliciesScoped'',''RiskPoliciesIncludeAll'',''RiskPoliciesScoped'''
            'modules/CaConsultantDiagnostics.psm1|Get-LoaCaDiagnosticIssue|''RiskPoliciesIncludeAll''|''CaPoliciesIncludeAll'',''CaPoliciesScoped'',''RiskPoliciesIncludeAll'',''RiskPoliciesScoped'''
            'modules/CaConsultantDiagnostics.psm1|Get-LoaCaDiagnosticIssue|''RiskPoliciesScoped''|''CaPoliciesIncludeAll'',''CaPoliciesScoped'',''RiskPoliciesIncludeAll'',''RiskPoliciesScoped'''
            'modules/CaConsultantDiagnostics.psm1|Get-LoaCaDiagnosticIssue|CaPoliciesSkipped|$complete=$EntraData.CaPolicyListComplete -eq $true -and !$EntraData.CaPoliciesSkipped'
            'modules/CaConsultantDiagnostics.psm1|Get-LoaCaDiagnosticIssue|CaPoliciesSkipped|$EntraData.CaPoliciesSkipped'
        )
        $current.Count | Should -Be 232
        $current.Count | Should -Be ($prior.Count+$extra.Count)
        $masterHash='1F6D299D88A64D136C5CCBF5510768F38D3F1D322CB1D57FE69BF6BAC9F0F5BB'
        # 025/260 qualify the display flag by price. 040 prefers the role explanation.
        # The Azure Virtual Desktop hold lengthens three of these statements (the required context fields, the tenant
        # context and the Helpers export list) and changes no Conditional Access expression. The Premium Per User access
        # review (card 174) adds two names to that export list and changes no Conditional Access expression either.
        # Audit finding 36 adds names to the required context fields and to that export list, and changes no Conditional Access expression.
        # H1 shares the two list reads, changes the 025 inclusion predicate,
        # adds two guest preflight reads and exports the cause classifier.
        # H2 names the original three-way dependency predicate in 125.
        # H4 exports the shared formatter and qualifies the two guest policy descriptions.
        # The hold of cards 030 and 040 on an unreadable meeting count adds one name to that export list and changes no Conditional Access expression.
        # The unread Cloud PC hours map adds one key to the tenant context and one name to that export list, and changes no Conditional Access expression.
        # Register items 36 and 38 add four names to that export list (the functions that settle a duplicate claim beside a moved suite) and change no Conditional Access expression.
        # Register item 74 adds one name to that export list (the reader of a license that stays with a moved suite's new plan) and changes no Conditional Access expression.
        # Register item 23 adds one name to that export list (Get-LoaCommercialSku) and changes no Conditional Access expression.
        # Register item 34 adds one name to that export list and changes no Conditional Access expression.
        $mappedHash='A3EEC8F21A71C15179C66091B99715840B8D22BCD12FFE3E1F819DAF3F5709BF'
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($base -join "`n")))) | Should -BeExactly $masterHash
        $actual=[Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($current -join "`n"))))
        if ($actual -cne $mappedHash) { Compare-Object $base $current -CaseSensitive | Out-String | Write-Host }
        $actual | Should -BeExactly $mappedHash
    }

    It 'rejects a substitute entry point and duplicate replay' {
        { Assert-B1Origin 'real' 'substitute' 1 } | Should -Throw '*origin*'
        { Assert-B1Origin 'real' 'real' 2 } | Should -Throw '*invocation count*'
    }

    It 'distinguishes explicit null from omitted visibility and missing consent' {
        $d=New-B1Directory Matrix
        Assert-B1Fixture $d
        $d.Groups.empty.Remove('Visibility')
        { Assert-B1Fixture $d } | Should -Throw '*visibility*'
        $d=New-B1Directory Unverified
        $d.Remove('Consent')
        { Assert-B1Fixture $d } | Should -Throw '*consent*'
    }

    It 'accepts only same-origin continuation links with read-only SDK fakes' {
        foreach ($cloud in 'default','national') {
            $endpoint="https://$cloud.invalid"
            $context={ @{Environment=$cloud} }
            $environment={ param($name) @{Name=$name;GraphEndpoint=$endpoint} }
            $next='/v1.0/members?$skiptoken=a%2Bb'
            Get-B1Endpoint 'v1.0/members' $next $context $environment | Should -BeExactly "$endpoint$next"
            foreach ($bad in 'https://other.invalid/',"http://$cloud.invalid/","$endpoint`:444/") {
                { Get-B1Endpoint '/v1.0/members' $bad $context $environment } | Should -Throw '*origin*'
            }
        }
        { Get-B1Endpoint 'v1.0/members' '/next' $context {} } | Should -Throw '*endpoint*'
    }

    It 'rejects one-cent, sub-cent, offsetting and card-only changes' {
        $other=$pair.Repeat.Clone()
        $other.Rows=($pair.Base.Rows | ConvertTo-Json -Depth 20 | ConvertFrom-Json -AsHashtable)
        $other.Rows[0].Savings=294.73d
        $other.Rows[1].Savings=371.63d
        Compare-B1Results $pair.Base $other | Should -Contain 'Rows'
        { ConvertTo-B1Money 1.001d } | Should -Throw '*exact cent*'
        $other.Rows[0].Savings=294.72d
        $other.Rows[1].Savings=371.64d
        $other.Rows[2].Producer+=256
        Compare-B1Results $pair.Base $other | Should -Contain 'Rows'
    }

    It 'rejects untyped or incomplete values before replay' {
        $sample=@{ Scope=[string[]]@('Member'); State=@{ Complete=$false } }
        $wire=@{ Scope=@('Member'); State=@{ Complete=$true } }
        { Restore-B1Value $sample $wire } | Should -Throw '*value changed*'
        { Restore-B1Value $sample ([pscustomobject]$wire) } | Should -Throw
    }

    It 'detects losing the product CA marker from collection through right-sizing' {
        $tree=New-B1Tree (Split-Path $PSScriptRoot) $TestDrive 'lost-marker'
        $source=Join-Path $tree 'modules/UserContext.psm1'
        $text=Get-Content $source -Raw
        $needle='$missingDataSources.Add("EntraCA")'
        $text.Split($needle,[StringSplitOptions]::None).Count | Should -Be 2
        Set-Content $source $text.Replace($needle,'$null')
        $original=Invoke-B1Arm $pair.BaselineTree "$TestDrive/with-marker" Unavailable
        $lost=Invoke-B1Arm $tree "$TestDrive/without-marker" Unavailable
        $different=@(Compare-B1Results $original $lost)
        foreach ($key in 'Stamps','Export','Alternatives','Committed') { $different | Should -Contain $key }
        $original.Stamps[0].MissingDataSources | Should -Contain 'EntraCA'
        $lost.Stamps[0].MissingDataSources | Should -Not -Contain 'EntraCA'
        $different | Should -Not -Contain 'Rows'
        ConvertTo-B1Money $original.Committed | Should -Be 1481.88d
        ConvertTo-B1Money $lost.Committed | Should -Be 1789.56d
    }

    It 'starts Core position one with no missing reports before stamp transfer' {
        $markers=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -Command {
            param($tree,$builder)
            $ErrorActionPreference='Stop'
            $env:PSModulePath=Join-Path $PSHOME 'Modules'
            Import-Module "$tree/modules/Helpers.psm1","$tree/modules/UserContext.psm1" -DisableNameChecking
            . $builder
            $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
            $script:catalog=Initialize-SkuData -ScriptRoot $tree
            $spec=Get-B1Stack 1 Core
            $seat=New-B1Seat -Upn 'position1@fixture.invalid' @spec
            "before=$($seat.Ctx.MissingDataSources -join ',')"
        } -args $pair.BaselineTree,"$PSScriptRoot/B1Parity/Seats.ps1"
        $LASTEXITCODE | Should -Be 0
        ($markers | Select-Object -Last 1) | Should -BeExactly 'before='
    }

    Context 'O1 state' {
        BeforeAll {
            $script:today=Invoke-B1Arm $pair.BaselineTree "$TestDrive/state-master" LargeOut
            $script:declared=Invoke-B1Arm $pair.BaselineTree "$TestDrive/state-twin" LargeOut -Readable
        }
        It 'accepts the readable twin only in the declared state' {
            Compare-B1Results $today $declared -Declared $declared -Phase Declared | Should -BeNullOrEmpty
        }
        It 'rejects <Fault> on the unchanged third seat and isolates the row' -ForEach @(
            @{Fault='lost credit'}, @{Fault='one cent'}, @{Fault='extra card'}
        ) {
            $bad=$declared | ConvertTo-Json -Depth 60 | ConvertFrom-Json -AsHashtable -DateKind String
            switch ($Fault) {
                'lost credit' { $bad.Rows[2].Savings=350.88 }
                'one cent' { $bad.Rows[2].Savings=273.97 }
                'extra card' { $bad.Rows[2].Cards+=@{ Tag='EXTRA'; Savings=0 } }
            }
            @(Compare-B1Results $today $bad -Declared $declared -Phase Declared) | Should -Be @('Rows')
        }
        It 'accepts only master before activation and rejects a no-op after activation' {
            Compare-B1Results $today $today -Declared $declared -Phase Master | Should -BeNullOrEmpty
            Compare-B1Results $today $declared -Declared $declared -Phase Master | Should -Contain 'Rows'
            @(Compare-B1Results $today $today -Declared $declared -Phase Declared) | Should -BeExactly @(
                'Alternatives','Committed','ComplianceLane','Export','Packages','Policies','Rows','Stamps','Summary'
            )
        }
    }

    It 'retains exact cents even for a fractional change below one millionth' {
        { ConvertTo-B1Money 1.00000001d } | Should -Throw '*exact cent*'
    }

    It 'records actual query and headers on both membership transports' {
        $pair.Base.Requests[0] | Should -BeExactly 'size:target|query=|headers=consistencylevel=eventual'
        $pair.Base.Requests[1] | Should -BeExactly 'page:target:1|query=$select=userPrincipalName&$top=999|headers='
    }

    Context 'scheduled replies for <Shape>' -ForEach @(
        @{Shape='Inclusion'}, @{Shape='Exclusion'}, @{Shape='LargeOut'}, @{Shape='ContinuedIn'},
        @{Shape='LargeIn'}, @{Shape='ContinuedOut'}, @{Shape='DefenderTarget'}, @{Shape='DefenderException'},
        @{Shape='Roles'}, @{Shape='RoleFailure'}, @{Shape='Claims'},
        @{Shape='Matrix'}, @{Shape='Paging'}, @{Shape='Unavailable'}, @{Shape='Unverified'}
    ) {
        BeforeAll {
            $script:expected=Invoke-B1Arm $pair.BaselineTree "$TestDrive/base-$Shape" $Shape
            $script:twin=$null
            $script:phase='Master'
            if ($phaseBySchedule.ContainsKey($Shape)) {
                $script:phase=$phaseBySchedule[$Shape]
                $script:twin=Invoke-B1Arm $pair.BaselineTree "$TestDrive/readable-$Shape" $Shape -Readable
            }
            if ($SaveEvidence) {
                $expected | ConvertTo-Json -Depth 60 -WarningAction Stop | Set-Content "$evidencePath/$Shape.json"
                if ($twin) { $twin | ConvertTo-Json -Depth 60 -WarningAction Stop | Set-Content "$evidencePath/$Shape-readable.json" }
            }
            $script:observed=Invoke-B1Arm $pair.CandidateTree "$TestDrive/work-$Shape" $Shape
        }
        It 'matches both trees across stamps, ordered cards, CSV, summary and plan' {
            # With a declared reference, require transport equality as well as all business keys.
            $reference=Get-B1ReaderReference $expected $Shape $twin $phase
            Compare-B1ScopeResults $reference $observed $Shape | Should -BeNullOrEmpty
        }
        It 'pins the master response to the scheduled inputs' {
            if ($twin) {
                Assert-B1Outcome $Shape $expected
                Assert-B1Outcome $Shape $twin -Readable
                # A no-op implementation must lose even where only the stamps move.
                Compare-B1Results $expected $expected -Declared $twin -Phase Declared | Should -Contain 'Stamps'
            }
            switch ($Shape) {
                { $_ -in 'Inclusion','Exclusion','LargeOut','ContinuedIn' } {
                    # Freeze observed master numbers independently of future scope decisions.
                    $kept=$Shape -in 'Exclusion','LargeOut'
                    $expected.Rows[0].Producer | Should -Contain 255
                    $expected.Rows[3].Producer | Should -Contain 25
                    $expected.Rows[7].Producer | Should -Contain 25
                    $expected.Rows[8].Producer | Should -Contain 256
                    $expected.Rows[9].Producer | Should -Contain 260
                    $expected.Assessed | Should -Be 6
                    ConvertTo-B1Money $expected.Rows[5].Compliance | Should -Be 0
                    if ($kept) {
                        $expected.Rows[0].Breakdown | Should -BeExactly 'E3_TO_E1=294.72'
                        $expected.Rows[1].Producer | Should -Not -Contain 260
                        $expected.Rows[2].Breakdown | Should -BeExactly 'E3_TO_E1=273.96'
                        $expected.Rows[3].Breakdown | Should -BeExactly 'NON_HUMAN_PREMIUM=316.32'
                        $expected.Rows[4].Producer | Should -Contain 110
                        ConvertTo-B1Money $expected.Rows[4].Compliance | Should -Be 76.92d
                        $cost=$expected.Summary | Where-Object Category -eq 'Estimated Annual Compliance Cost'
                        ConvertTo-B1Money $cost.'Annual Amount (EUR)' | Should -Be 76.92d
                        $expected.Rows[6].Producer | Should -Not -Contain 200
                        ConvertTo-B1Money $expected.Rows[7].Savings | Should -Be 0
                        $expected.Rows[8].Breakdown | Should -BeExactly 'EXO_ONLY_DOWNGRADE=277.44'
                        ConvertTo-B1Money $expected.Rows[9].Savings | Should -Be 0
                        ConvertTo-B1Money $expected.Alternatives[0].ComplianceAddOnMonthlyEUR | Should -Be 6.41d
                    } else {
                        $expected.Rows[0].Breakdown | Should -BeExactly 'E3_TO_E1=371.64'
                        $expected.Rows[1].Breakdown | Should -BeExactly 'BIZ_PREMIUM_WASTE=76.32'
                        $expected.Rows[2].Breakdown | Should -BeExactly 'E3_TO_E1=350.88'
                        $expected.Rows[3].Breakdown | Should -BeExactly 'NON_HUMAN_PREMIUM=393.24'
                        ConvertTo-B1Money $expected.Rows[4].Compliance | Should -Be 0
                        $expected.Rows[6].Breakdown | Should -BeExactly 'ENTRA_P2_DOWNGRADE=32.76'
                        $expected.Rows[7].Breakdown | Should -BeExactly 'NON_HUMAN_PREMIUM=70.08'
                        $expected.Rows[7].Cards[1].Claim | Should -Contain 'O365_BUSINESS_PREMIUM'
                        $expected.Rows[8].Breakdown | Should -BeExactly 'EXO_ONLY_DOWNGRADE=354.36'
                        $expected.Rows[9].Breakdown | Should -BeExactly 'BIZ_PREMIUM_WASTE=76.32'
                        ConvertTo-B1Money $expected.Alternatives[0].ComplianceAddOnMonthlyEUR | Should -Be 0
                    }
                }
                Claims {
                    foreach ($position in 1,3,6) {
                        $row=$expected.Rows[$position-1]
                        $row.Breakdown | Should -BeExactly 'SUITE_INVERSION=58.68'
                        $row.Producer | Should -Contain 85
                        foreach ($blocked in 190,255,256) { $row.Producer | Should -Not -Contain $blocked }
                        ($row.Cards | Where-Object Tag -eq 'SUITE_INVERSION').Claim | Should -Contain ENTERPRISEPACK
                    }
                    $expected.Rows[1].Producer | Should -Contain 255
                    $expected.Rows[1].Breakdown | Should -BeExactly 'E3_TO_E1=226.56'
                    $expected.Rows[6].Producer | Should -Contain 190
                }
                { $_ -in 'Roles','RoleFailure' } {
                    $expected.RolesComplete | Should -BeFalse
                    $expected.Assessed | Should -Be 0
                    $expected.Stamps[1].MissingDataSources | Should -Contain 'EntraCARoles'
                    $expected.Stamps[1].MissingDataSources | Should -Contain 'EntraRiskCARoles'
                    $expected.Stamps[3].CaPolicies | Should -BeExactly 'Guest'
                    $expected.Stamps[4].CaPolicies | Should -BeExactly 'Direct'
                    if ($Shape -eq 'Roles') {
                        ($expected.Requests -replace '\|.*$','') | Should -Contain 'page:roleMembers:2'
                        $expected.Stamps[0].CaPolicies | Should -BeExactly 'IncludeRole; Independent'
                        $expected.Stamps[0].IsAdmin | Should -BeTrue
                        $expected.Stamps[2].CaPolicies | Should -BeExactly 'IncludeRole'
                        $expected.Stamps[2].RiskPolicies | Should -BeNullOrEmpty
                    } else {
                        $expected.Stamps[0].AdminRolesLoaded | Should -BeFalse
                        $expected.Stamps[0].CaPolicies | Should -BeExactly 'Independent'
                        $expected.Stamps[0].MissingDataSources | Should -Contain 'EntraCARoles'
                    }
                }
                Matrix {
                    $positions=@{ C01='12'; C02='45'; C03='45'; C04='1245'; C05='123'; C06=''; C07='123'
                        C08=''; C09='123'; C10='123'; C10b='12'; C11='12345'; C11b='12345'; C11c='12345'
                        C12='1'; C12b='2345'; C13=''; C14='123' }
                    foreach ($policy in $positions.Keys) {
                        $found=foreach ($n in 1..5) {
                            if (($expected.Stamps[$n-1].CaPolicies -split '; ') -contains $policy) { $n }
                        }
                        ($found -join '') | Should -BeExactly $positions[$policy] -Because $policy
                    }
                    $expected.Stamps[0].RiskPolicies | Should -BeExactly ''
                    ($expected.Requests -replace '\|.*$','') | Should -Contain 'page:partial:2'
                    $expected.Retries | Should -Be 7
                    $expected.Pages | Should -Be 11
                }
                Paging {
                    ($expected.Requests -replace '\|.*$','') | Should -Contain 'size:large'
                    ($expected.Requests -replace '\|.*$','') | Should -Not -Contain 'page:large:1'
                    ($expected.Requests -replace '\|.*$','') | Should -Not -Contain 'page:continued:2'
                    $expected.Stamps[1].CaPolicies | Should -BeExactly 'LargeIn; LargeOut'
                }
                Unavailable {
                    $expected.SafeLinksLoaded | Should -BeFalse
                    foreach ($stamp in $expected.Stamps) {
                        $stamp.CaDataLoaded | Should -BeFalse
                        $stamp.MdoCoverageChecked | Should -BeFalse
                        $stamp.MissingDataSources | Should -Contain 'EntraCA'
                    }
                }
                Unverified {
                    ($expected.Requests -replace '\|.*$','') | Should -Contain 'page:hidden:1'
                    $expected.Stamps[0].CaPolicies | Should -BeExactly 'HiddenOut'
                    $expected.Stamps[0].CaDataLoaded | Should -BeTrue
                }
            }
        }
    }
}

Describe 'C6 directional PolicyMapParity' {
    BeforeAll {
        . "$PSScriptRoot/B1Parity/Compare.ps1"
        . "$PSScriptRoot/B1Parity/Fixtures.ps1"
    }
    It 'requires both raw directions with a failing transport and a hidden successful empty response' {
        foreach ($kind in 'Fail','Hidden') {
            foreach ($direction in 'In','Out') {
                $fixture=New-B1Directory "Routes$kind$direction"
                $fixture.Groups.unread.Mode | Should -Be $(if ($kind -eq 'Fail') { 'Fail' } else { 'OK' })
                $fixture.Consent | Should -Be ($kind -ne 'Hidden')
                $fixture.Policies.Count | Should -Be 3
            }
        }
    }
    Context 'real collectors through CSV and remediation' {
        BeforeAll {
            $root=Split-Path $PSScriptRoot
            $script:reference=New-B1Tree $root $TestDrive reference
            $script:currentTree=New-B1Tree $root $TestDrive working -Candidate
            if ($script:reference -eq $script:currentTree) { throw 'Comparison requires separate trees' }
        }
        It 'reaches every priced route on <Shape>' -ForEach @('RoutesFailIn','RoutesFailOut','RoutesHiddenIn','RoutesHiddenOut' | ForEach-Object { @{Shape=$_} }) {
            $master=Invoke-B1Arm $script:reference "$TestDrive/ref-$Shape" $Shape
            $actual=Invoke-B1Arm $script:currentTree "$TestDrive/current-$Shape" $Shape
            $out=$Shape.EndsWith('Out')
            $master.Requests -join ' ' | Should -Match 'page:unread:1'
            @($actual.Requests -like 'page:unread:1|*').Count | Should -Be 1
            $actual.Stamps.Count | Should -Be 10
            $actual.Stamps[0].MissingDataSources | Should -Contain EntraCAGeneral
            $actual.Stamps[0].MissingDataSources | Should -Contain EntraCAScopedGeneral
            $actual.Stamps[6].MissingDataSources | Should -Contain EntraCARisk
            $actual.Stamps[6].MissingDataSources | Should -Contain EntraCAScopedRisk
            $actual.Stamps[2].MissingDataSources | Should -Not -Contain EntraCAGeneral
            $actual.Export.Count | Should -Be 10
            $actual.Assessed | Should -Be $master.Assessed
            $actual.Assessed | Should -BeGreaterThan 0
            $master.Stamps[3].IsGuest | Should -BeTrue
            $actual.Stamps[3].IsGuest | Should -BeTrue
            foreach ($n in 0..9) {
                $before=$master.Rows[$n]
                $after=$actual.Rows[$n]
                # Relative to 9bab5c6, H adds the guest allowance at position 4
                # to the existing shared mailbox allowance at position 8.
                $delta=if ($n -in 3,7 -and -not $out) { 76.92d } else { 0d }
                ConvertTo-B1Money $after.Savings | Should -Be ((ConvertTo-B1Money $before.Savings)-$delta) -Because "$Shape position $($n+1)"
                $after.Compliance | Should -Be $before.Compliance
                $after.Cards.Count | Should -Be $before.Cards.Count -Because "$Shape position $($n+1) must retain every card exactly once"
                $after.Producer | Should -Be $before.Producer
                for ($i=0; $i -lt $before.Cards.Count; $i++) {
                    $after.Cards[$i].Tag | Should -BeExactly $before.Cards[$i].Tag
                    $after.Cards[$i].Tier | Should -Be $before.Cards[$i].Tier
                    ($after.Cards[$i].Claim -join ',') | Should -BeExactly ($before.Cards[$i].Claim -join ',')
                }
                foreach ($field in 'CaPolicies','RiskPolicies','MatchedScopedCaPolicy','MatchedScopedRiskPolicy') {
                    $actual.Stamps[$n][$field] | Should -BeExactly $master.Stamps[$n][$field]
                }
                $actual.Export[$n].'CA Policy Scope' | Should -BeExactly $(if ($n -eq 2) { 'Independent' } else { '' })
            }
            $amounts=if ($out) { 294.72d,0d,273.96d,357.12d,76.44d,294.72d,0d,316.32d,277.44d,294.72d }
                     else { 371.64d,76.32d,273.96d,357.12d,76.44d,371.64d,32.76d,316.32d,354.36d,371.64d }
            @($actual.Rows | ForEach-Object { ConvertTo-B1Money $_.Savings }) | Should -Be $amounts
            ConvertTo-B1Money $actual.Rows[4].Compliance | Should -Be $(if ($out) { 76.92d } else { 0d })
            $expectedTags='E3_TO_E1','BIZ_PREMIUM_WASTE','E3_TO_E1','GUEST_REVIEW','','NO_ACTIVITY','ENTRA_P2_DOWNGRADE','NON_HUMAN_PREMIUM','EXO_ONLY_DOWNGRADE','FRONTLINE_RESCUE'
            foreach ($n in 0,1,2,3,5,6,7,8,9) {
                $tag=$expectedTags[$n]
                $cards=@($actual.Rows[$n].Cards | Where-Object Tag -eq $tag)
                if ($out -and $n -in 1,6) { $cards.Count | Should -Be 0; continue }
                $cards.Count | Should -Be 1 -Because "$Shape $tag"
                ConvertTo-B1Money $cards[0].Savings | Should -Be $amounts[$n]
                if ($n -ne 2) {
                    $cards[0].Confidence | Should -Be Review
                    $cards[0].Text | Should -Match $(if ($out) { 'group excludes' } else { 'group includes' })
                }
            }
            $actual.Rows[5].Cards[0].Text | Should -Match 'E1'
            ConvertTo-B1Money $actual.Alternatives[0].ComplianceAddOnMonthlyEUR | Should -Be 6.41d
            $retained=if ($out) { 0d } else { 76.92d }
            foreach ($i in 0,3) {
                $actual.Alternatives[$i].Confidence | Should -Be Review
                ConvertTo-B1Money $actual.Alternatives[$i].DeltaBaseAnnualEUR | Should -Be ((ConvertTo-B1Money $master.Alternatives[$i].DeltaBaseAnnualEUR)-$retained)
            }
            # Positions 6 (no activity) and 10 (archive rescue): the export names Office 365 E1, so the view shows that plan
            # with the Entra ID P1 cost it keeps for an unconfirmed scope: 294.72, also where the card books 371.64 (In shapes).
            # Master showed Microsoft 365 F3 at 366.96 on both, additional on 6 and captured on 10.
            ConvertTo-B1Money $actual.Committed | Should -Be ((ConvertTo-B1Money $master.Committed)-$retained+294.72d-72.24d)
            ConvertTo-B1Money $actual.Additional | Should -Be ((ConvertTo-B1Money $master.Additional)-$retained-366.96d)
            $actual.Export[5].'Booked Move Plans' | Should -BeExactly 'NO_ACTIVITY=STANDARDPACK'
            $actual.Export[9].'Booked Move Plans' | Should -BeExactly 'FRONTLINE_RESCUE=STANDARDPACK'
            $actual.Export[9].'Savings Breakdown' | Should -BeExactly $(if ($out) { 'FRONTLINE_RESCUE=294.72' } else { 'FRONTLINE_RESCUE=371.64' })
            foreach ($i in 5,9) {
                $actual.Alternatives[$i].TargetBaseSku | Should -BeExactly 'STANDARDPACK'
                ConvertTo-B1Money $actual.Alternatives[$i].DeltaBaseAnnualEUR | Should -Be 294.72d
                @($master.Alternatives[$i].Slices | ForEach-Object { "$($_.Bucket)=$(ConvertTo-B1Money $_.MonthlyEUR)" }) |
                    Should -Be @($(if ($i -eq 5) { 'Additional=30.58' } else { 'Committed=30.58' }))
                @($actual.Alternatives[$i].Slices | ForEach-Object { "$($_.Bucket)=$(ConvertTo-B1Money $_.MonthlyEUR)" }) |
                    Should -Be @('Committed=24.56')
            }
            $actual.Alternatives[2].ComplianceAddOnMonthlyEUR | Should -Be $master.Alternatives[2].ComplianceAddOnMonthlyEUR
        }
    }
}
