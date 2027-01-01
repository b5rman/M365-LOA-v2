BeforeAll {
    $root=Split-Path $PSScriptRoot
    $inventoryFile="$PSScriptRoot/ConsultantReview/ReasonInventory.json"
    . "$PSScriptRoot/ConsultantReview/Inventory.ps1"
}
Describe 'R2 source inventory boundary' {
    It 'accounts for the complete scenario directory and the final hold pipeline' {
        Test-Path -LiteralPath $inventoryFile|Should -BeTrue
        $expected=Get-Content $inventoryFile -Raw|ConvertFrom-Json -AsHashtable
        $expected.Producers.Count|Should -Be 72
        $actual=Get-ReviewSourceInventory $root
        @(Compare-ReviewSourceInventory $expected $actual)|Should -BeNullOrEmpty
    }
    It 'identifies an unclassified <_> without accepting a change in source order' -ForEach @('producer','secondary','late hold','repeated tag','conditional tag','unchanged tag','display gate','changed cost') {
        $case=$_
        $expected=Get-Content $inventoryFile -Raw|ConvertFrom-Json -AsHashtable
        $copy=Join-Path $TestDrive ($case.Replace(' ','-'))
        $null=New-Item $copy -ItemType Directory
        Copy-Item "$root/scenarios" $copy -Recurse
        $null=New-Item "$copy/modules" -ItemType Directory
        Copy-Item "$root/modules/ScenarioEngine.psm1","$root/modules/Helpers.psm1",
            "$root/modules/AssessmentText.psm1","$root/modules/SummaryEngine.psm1" "$copy/modules"
        $path="$copy/scenarios/110-ComplianceGaps.ps1"
        $key='110-ComplianceGaps.ps1'
        switch ($case) {
            producer {
                $key='999-New.ps1'
                Copy-Item "$copy/scenarios/245-SharePointMismatch.ps1" "$copy/scenarios/$key"
            }
            secondary {
                $s=Get-Content $path -Raw
                $s.Replace("'RISK_CA_COMPLIANCE'","'NEW_SECONDARY'")|Set-Content $path
            }
            'repeated tag' {
                $s=Get-Content $path -Raw
                $s.Replace('$rec.Tag = ''MDO_COMPLIANCE''','$rec.Tag = ''MDO_COMPLIANCE''; $rec.Tag = ''MDO_COMPLIANCE''')|Set-Content $path
            }
            'conditional tag' {
                $key='150-CloudPcUtilization.ps1'
                $path="$copy/scenarios/$key"
                (Get-Content $path -Raw).Replace("'CPC_DORMANT'","'NEW_BRANCH'")|Set-Content $path
            }
            'unchanged tag' {
                $key='245-SharePointMismatch.ps1'
                $path="$copy/scenarios/$key"
                (Get-Content $path -Raw).Replace('$ctx.SPTotal -gt 0','$ctx.SPTotal -gt 1')|Set-Content $path
            }
            'changed cost' {
                $before=Get-Content $path -Raw
                $before.Contains('$rec.ComplianceCost = $p2Annual;')|Should -BeTrue
                $before.Replace('$rec.ComplianceCost = $p2Annual;', '$rec.ComplianceCost = 0;')|Set-Content $path
            }
            'display gate' {
                $key='AssessmentText'
                $path="$copy/modules/AssessmentText.psm1"
                (Get-Content $path -Raw).Replace('$facts.Measured -and $facts.Direct -gt 0','$facts.Measured -and $facts.Direct -gt 1')|Set-Content $path
            }
            'late hold' {
                $key='Engine'
                $path="$copy/modules/ScenarioEngine.psm1"
                (Get-Content $path -Raw).Replace('Complete-LoaPbiPpuAccessReview -Results','Set-LoaNewHold -Card $rec; Complete-LoaPbiPpuAccessReview -Results')|Set-Content $path
            }
        }
        $actual=Get-ReviewSourceInventory $copy
        if ($case -in 'secondary','repeated tag','conditional tag','unchanged tag') {
            # Exercise the structural checks independently of the source hash.
            $actual.Producers[$key].Body=$expected.Producers[$key].Body
        }
        @(Compare-ReviewSourceInventory $expected $actual) -join ','|Should -BeExactly $key
    }
    It 'includes both conditional Cloud PC outcomes, repeated cost tags and helper retags' {
        $found=Get-ReviewSourceInventory $root
        $found.Producers.'150-CloudPcUtilization.ps1'.Assignments |Should -Contain CPC_DORMANT
        $found.Producers.'150-CloudPcUtilization.ps1'.Assignments |Should -Contain CPC_NEVER_SIGNED_IN
        $cost=$found.Producers.'110-ComplianceGaps.ps1'.Assignments
        @($cost|Where-Object {$_ -ceq 'CA_COMPLIANCE'}).Count |Should -Be 2
        $cost|Should -Contain RISK_CA_COMPLIANCE
        $found.Retags |Should -Contain 'Set-LoaAvdRightsHold/FRONTLINE_BLOCKED'
        $found.Retags |Should -Contain 'Set-LoaCopilotPlanHold/FRONTLINE_BLOCKED'
        $found.Retags |Should -Contain 'Set-LoaDuplicateClaimKept/DUPLICATE_NOTE'
        $found.Engine|Should -Contain 'Complete-LoaPbiPpuAccessReview'
        $found.Engine|Should -Contain '$card.Confidence=Review'
    }
}

Describe 'Explicit pilot boundaries and exclusions' {
    It 'covers every default, alternate and repeated output through a reason or an explicit family exclusion' {
        $pin=Get-Content $inventoryFile -Raw|ConvertFrom-Json -AsHashtable
        $total=0
        $matched=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
        foreach ($name in $pin.Producers.Keys) {
            $p=$pin.Producers[$name]
            $p.Guards|Should -Match '^\d+:[A-F0-9]{64}$'
            $pin.Exclusions[$p.Family]|Should -Not -BeNullOrEmpty
            foreach ($tag in @($p.Default)+$p.Assignments) {
                if ($pin.Answers.Contains("$name/$tag")) {
                    [void]$matched.Add("$name/$tag")
                    $rule=$pin.Answers["$name/$tag"]
                    foreach ($field in 'Evidence','Resolution','Slots','Dependencies','Yes','No','Witness','Retain') {
                        $rule[$field]|Should -Not -BeNullOrEmpty
                    }
                }
                $total++
            }
        }
        foreach ($answer in $pin.Answers.Keys) { $matched.Contains($answer)|Should -BeTrue -Because "$answer must be produced" }
        $total|Should -Be 254
        $pin.Answers.Keys -join ',' |Should -BeExactly '105-TeamsPhone.ps1/TEAMS_PHONE,110-ComplianceGaps.ps1/CA_COMPLIANCE,174-PowerBiPpuAccessReview.ps1/PBI_PPU_ACCESS_REVIEW,245-SharePointMismatch.ps1/SPO_PLAN_MISMATCH'
        foreach ($gate in 'ScenarioEngine','Helpers','SummaryEngine','AssessmentText') {
            $pin.Pipelines[$gate].Guards|Should -Match '^[1-9]\d*:[A-F0-9]{64}$'
            $pin.Pipelines[$gate].Boundary|Should -Not -BeNullOrEmpty
        }
    }
}

Describe 'R9 coverage across assessment families' {
    It 'accounts for every source position, including repeated assignments and the three final retags' {
        $pin=Get-Content $inventoryFile -Raw | ConvertFrom-Json -AsHashtable
        $advice=Get-Content "$PSScriptRoot/fixtures/AdvisoryDecisions.json" -Raw | ConvertFrom-Json -AsHashtable
        $actions=(Get-Content "$root/remediation/RemediationActions.json" -Raw | ConvertFrom-Json -AsHashtable).Actions
        $path="$PSScriptRoot/ConsultantReview/FamilyDecisions.csv"
        Test-Path -LiteralPath $path | Should -BeTrue -Because 'each final finding needs an independent disposition'
        . "$PSScriptRoot/ConsultantReview/FamilyCoverage.ps1"
        $ledger=@(Get-ReviewFamilyLedger $pin $advice $actions (Import-Csv $path))
        $ledger.Count | Should -Be 257
        @($ledger | Where-Object Action | ForEach-Object Tag | Sort-Object -Unique).Count | Should -Be 97
        $expected=@{
            Lifecycle=55;Voice=8;Collaboration=1;Analytics=19;Scope=12;Protection=36
            Plans=73;Adoption=26;Capacity=27
        }
        foreach ($group in $ledger | Group-Object Family) {
            $group.Count | Should -Be $expected[$group.Name] -Because $group.Name
        }
        @($ledger | Where-Object Rule | ForEach-Object Rule | Sort-Object -Unique) |
            Should -BeExactly @('CaMembership','PhoneRoute','Plan2Need','PremiumAccess')
    }
}
