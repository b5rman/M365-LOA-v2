Describe 'Consultant comparison boundary' {
    BeforeAll {
        . "$PSScriptRoot/B1Parity/Transfer.ps1"
        . "$PSScriptRoot/CaConsultantFixtures.ps1"
    }
    It 'round trips each source independently and rejects a lost recovery field' {
        foreach ($mode in 'Granted','Missing','Preloaded') {
            $fixture = Get-CaFixture $mode
            $source = $fixture.Metadata
            Assert-CaProjection $source
            $copy = Copy-B1Result $source
            $copy.Recovery.GetType() | Should -Be $source.Recovery.GetType()
            Assert-CaProjection $copy
            $copy.Recovery.Attempts.GetType() | Should -Be ([object[]])
            $copy.Recovery.Attempts[0].GetType() | Should -Be ([int])
            $copy.Direct.GetType() | Should -Be ([bool])
            $copy.Recovery.State.GetType() | Should -Be ([string])
            $existing=Copy-B1Result @{Uses=$fixture.ExistingUses}
            $existing.Uses.SetEquals($fixture.ExistingUses) | Should -BeTrue
            { Assert-CaProjection @{ Recovery=@{ Bad=$fixture.ExistingUses } } } | Should -Throw '*Unsupported projection*'
            ($null -eq $copy.Recovery.Status) | Should -BeTrue
            $wire = $copy | ConvertTo-Json -Depth 10 | ConvertFrom-Json -AsHashtable
            $wire.Recovery.Remove('Status')
            { Restore-B1Value $source $wire } | Should -Throw '*key count changed*'
        }
    }
}

Describe 'Standard consultant comparison against pinned master' {
    BeforeAll {
        . "$PSScriptRoot/CaConsultantParity/Arms.ps1"
        $ref=@{}
        $actual=@{}
        $modes='Granted','Missing','Preloaded'
        # No candidate starts until all three independent self-checks pass.
        foreach ($mode in $modes) {
            $base=Join-Path $TestDrive "base-$mode"
            $repeat=Join-Path $TestDrive "repeat-$mode"
            Initialize-CaArm $base
            Initialize-CaArm $repeat
            $ref[$mode]=Invoke-CaArm $base $mode
            Assert-CaBaseline $ref[$mode] $mode
            Assert-CaParity $ref[$mode] (Invoke-CaArm $repeat $mode)
        }
        foreach ($mode in $modes) {
            # After both reference runs agree, apply the exact guest wording change
            # to the reference only. Keep the real CSV, plan and card comparisons.
            $old='The dependencies detected on this account (Conditional Access policy scope) are not supplied by the licenses held on it, so review whether the license can be removed. Any licensing those dependencies require is a separate purchase rather than a replacement for this license. Entra ID P1 may be needed if the policy applies.'
            $new='Entra ID P1 may be needed if the policy applies. Consider whether the license is still needed for other services.'
            $book=$ref[$mode]
            $guest=$book.Cards[3].Recommendations[2]
            if ($guest.Tag -cne 'GUEST_REVIEW') { throw 'Expected the guest assessment' }
            $csv="M365_LicenseOptimization_$($book.Facts.Run).csv"
            $places=@(
                @{Record=$guest; Fields=@('Text'); Count=1}
                @{Record=$book.Rows[6]; Fields=@('Assessment','Assessment Details'); Count=1}
                @{Record=$book.Plan.ComplianceLane[0].Users[4]; Fields=@('Rec','AssessmentDetails'); Count=1}
                @{Record=$book.Plan.Phases[1].Packages[0].Users[0]; Fields=@('Rec','AssessmentDetails'); Count=1}
                @{Record=$book.Exports; Fields=@($csv); Count=2}
            )
            foreach ($place in $places) {
                foreach ($field in $place.Fields) {
                    $value=$place.Record[$field]
                    if (!$value -or $value.Split($old,[StringSplitOptions]::None).Length -ne (1+$place.Count)) {
                        throw "Unexpected reference wording in $field"
                    }
                    $place.Record[$field]=$value.Replace($old,$new)
                }
            }
            # Apply only the reviewed presentation edits to exact reference cells.
            # The raw findings, prices, remaining columns and actual arm stay untouched.
            $lane=$book.Plan.ComplianceLane[0]
            $packages=$book.Plan.Phases[1].Packages
            if ($lane.Display.Lead -cne 'Conditional Access applies without detected Microsoft Entra ID P1 coverage. Preserve sign-in protection during review.') {
                throw 'Unexpected reference compliance heading'
            }
            $lane.Display.Lead='Consider Microsoft Entra ID P1 where Conditional Access applies and coverage is missing. Keep sign-in protection in place.'
            $copies=@{
                1=@($lane.Users[0])
                2=@($lane.Users[1],$packages[1].Users[0])
                3=@($lane.Users[2],$packages[1].Users[1])
                5=@($lane.Users[3],$packages[1].Users[3])
                6=@($lane.Users[4],$packages[0].Users[0])
            }
            foreach ($index in 1,2,3,5,6) {
                $row=$book.Rows[$index]
                $oldPair=($row | Select-Object 'Assessment Summary','Assessment Details' | ConvertTo-Csv -UseQuotes AsNeeded)[1]
                foreach ($field in 'Assessment Summary','Assessment Details') {
                    $from=$book.Rows[$index][$field]
                    if ($index -in 2,3) {
                        $to=$from.Replace('The audit found 2 Conditional Access policies without detected Entra ID P1 coverage.', 'The audit found 2 Conditional Access policies without detected Entra ID P1 coverage. Consider adding any missing license coverage while keeping protection in place.').
                            Replace('Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action.', 'Consider how to close the licensing gap while maintaining protection.')
                    } else {
                        $to=$from.Replace('The estimated cost is provisional.', 'The estimated cost is provisional. The policy owner can confirm scope while keeping protection in place.')
                        if ($index -eq 6) {
                            $to=$to.Replace('The guest sponsor can assess continued access, mailbox and Power Platform needs.', 'Consider reassigning the license if the guest sponsor confirms required services can continue, including mailbox and Power Platform access.').
                                Replace('External/guest user holding a paid license','Estimated license value for this guest')
                        }
                    }
                    if ($from -ceq $to) { throw "Missing reference advice $index $field" }
                    $book.Rows[$index][$field]=$to
                    $planKey=$field.Replace(' ','')
                    foreach ($user in $copies[$index]) {
                        if ($user[$planKey] -cne $from) { throw "Unexpected reference plan $index $field" }
                        $user[$planKey]=$to
                    }
                }
                # Match both adjacent fields together. Some summaries repeat and
                # the original Assessment column can equal the old details.
                $newPair=($row | Select-Object 'Assessment Summary','Assessment Details' | ConvertTo-Csv -UseQuotes AsNeeded)[1]
                if ($book.Exports[$csv].Split($oldPair,[StringSplitOptions]::None).Length -ne 2) {
                    throw "Unexpected reference CSV advice $index"
                }
                $book.Exports[$csv]=$book.Exports[$csv].Replace($oldPair,$newPair)
            }
            # Register item 48 renamed one executive summary row. The label alone moves, in the row and in its own CSV.
            . "$PSScriptRoot/B1Parity/SummaryLabel.ps1"
            Set-FrozenSummaryLabel $book
            $overview="M365_ExecutiveSummary_$($book.Facts.Run).csv"
            $printed=@($book.Exports.psbase.Keys | Where-Object { $book.Exports[$_].Contains($summaryLabelOld) })
            if ($printed.Count -ne 1 -or $printed[0] -cne $overview -or
                $book.Exports[$overview].Split($summaryLabelOld,[StringSplitOptions]::None).Length -ne 2) {
                throw "Unexpected reference summary label in $($printed -join ', ')"
            }
            $book.Exports[$overview]=$book.Exports[$overview].Replace($summaryLabelOld,$summaryLabelNew)
            # Register items 22 and 34 added two columns, blank on these seven rows.
            . "$PSScriptRoot/B1Parity/AddedColumns.ps1"
            Add-FrozenColumns $book.Rows
            $book.Exports[$csv]=Add-FrozenCsvColumns $book.Exports[$csv] $book.Rows.Count
            # The consultant notice belongs to the Standard information stream only.
            $notice='  One enabled Conditional Access policy has an exclusion whose group membership could not be verified. The membership request returned 404. The read-only reference check can show whether the group still resolves.'
            if ($mode -eq 'Missing') {
                $notice+=' An assignment check was incomplete for one enabled Conditional Access policy (direct exclusion). The group visibility lookup returned 404.'
            }
            $lines=$ref[$mode].Console
            $anchor=@($lines -cmatch '^  7 users analyzed \(\d+ recommendations\) in <duration>$')
            if ($anchor.Count -ne 1) { throw 'Expected one analysis completion message' }
            $ref[$mode].Console=@(foreach ($line in $lines) {
                if ($line -ceq $anchor[0]) { $notice }
                $line
            })
            # The load message counts every tag-writing site of the scenario files, and card 150 has two more
            # than the pinned base (the notice and the never-signed-in card beside an unread hours cell).
            $loadLine='  Scenarios: 72 loaded (178 sub-scenarios)'
            if (@($ref[$mode].Console -ceq $loadLine).Count -ne 1) { throw 'Expected one scenario load message' }
            $ref[$mode].Console=@(foreach ($line in $ref[$mode].Console) {
                if ($line -ceq $loadLine) { '  Scenarios: 72 loaded (180 sub-scenarios)' } else { $line }
            })
            $tree=Join-Path $TestDrive "candidate-$mode"
            Initialize-CaArm $tree -Candidate
            $actual[$mode]=Invoke-CaArm $tree $mode
        }
    }

    It 'matches every observation for <Mode>' -ForEach @('Granted','Missing','Preloaded' | ForEach-Object { @{Mode=$_} }) {
        Assert-CaParity $ref[$Mode] $actual[$Mode]
        Assert-CaBaseline $actual[$Mode] $Mode
    }
    It 'keeps one direct exclusion, two known matches and a separate restoration' {
        $d=Get-CaFixture Granted
        $d.Policies.Count | Should -Be 10
        @($d.Policies | Where-Object state -eq enabled).Count | Should -Be 4
        $d.Inventory.IdToUpn[$d.Policies[0].conditions.users.excludeUsers[0]] | Should -Be $d.Users[2]
        $d.Policies[0].conditions.users.excludeGroups | Should -Be @($d.Groups.Missing)
        @($d.Groups.Values | Sort-Object -Unique).Count | Should -Be 3
        $actual.Granted.Cards[2].Tags | Should -Not -Contain CA_COMPLIANCE
        $actual.Granted.Cards[0].Tags | Should -Contain CA_COMPLIANCE
        $paid=@($actual.Granted.Cards[4].Recommendations | Where-Object Tag -eq CA_COMPLIANCE)
        $paid.Count | Should -Be 1
        $paid[0].Confidence | Should -BeExactly Review
        $paid[0].ComplianceCost | Should -Be 76.92
    }
    It 'retains all book entries and clears the real synthetic index even if every post-row projection throws' {
        $tree=Join-Path $TestDrive 'throwing-index'
        Initialize-CaArm $tree -Candidate
        $entry="$tree/Invoke-M365LOA.ps1"
        $source=(Get-Content $entry -Raw).Replace('$caLinkEnabled = $false','$caLinkEnabled = $true')
        $call='$null = Get-LoaCaDiagnosticReviewInput'
        $source=$source.Replace($call,'$indexProbe=$caLinkIndex; $indexCalls++; '+$call)
        $close='# PRIVACY CLOSE-OUT (opt-in)'
        $check='if (!$indexCalls -or $null -eq $indexProbe -or $indexProbe.Count -or $caLinkIndex) { throw "Index lifetime" }'
        $source=$source.Replace($close,$check+[Environment]::NewLine+$close)
        Set-Content $entry -NoNewline -Value $source
        $module="$tree/modules/CaConsultantDiagnostics.psm1"
        $body=Get-Content $module -Raw
        $anchor='$positions=@(for'
        $body.Split($anchor,[StringSplitOptions]::None).Count | Should -Be 2
        $fault='if ($Index.Run) { Add-Content "$PSScriptRoot/attempts.txt" "attempt" }; throw "PRIVATE-LINK"'
        Set-Content $module -NoNewline -Value $body.Replace($anchor,$fault+[Environment]::NewLine+$anchor)
        $arm=Invoke-CaArm $tree Granted
        @(Get-Content "$tree/modules/attempts.txt").Count | Should -Be 7
        Assert-CaParity $ref.Granted $arm
    }

    It 'detects <Fault> even if totals agree' -ForEach @(
        @{Fault='balanced cents';Message='Different Rows'}
        @{Fault='lost tag';Message='Different Cards'}
        @{Fault='changed guest wording';Message='Different Cards'}
        @{Fault='changed coverage guidance';Message='Different Plan'}
        @{Fault='changed CSV advice';Message='Different Exports'}
        @{Fault='added warning';Message='Different Warnings'}
        @{Fault='extra request';Message='Different Requests'}
        @{Fault='private value';Message='Private export value'}
        @{Fault='alternate estimate';Message='Different Plan'}
        @{Fault='retry order';Message='Different Requests'}
        @{Fault='lost marker';Message='Different Cards'}
        @{Fault='added notice';Message='Different Console'}
        @{Fault='duplicate notice';Message='Different Console'}
        @{Fault='moved notice';Message='Different Console'}
        @{Fault='missing notice';Message='Different Console'}
        @{Fault='raw reference';Message='Different Console'}
        @{Fault='duplicate warning';Message='Different StreamWarnings'}
        @{Fault='confidence';Message='Different Rows'}
    ) {
        # Fresh wire copy for each fault. Never mutate the reference or another candidate.
        $copy=Get-Content "$TestDrive/candidate-Granted.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 80
        switch ($Fault) {
            'balanced cents' {
                $col='Estimated Annual Savings (EUR)'
                ($copy.Rows | Where-Object { $_.$col -eq '145.20' }).$col='145.19'
                $copy.Rows[0][$col]='0.01'
                ($copy.Rows | Measure-Object -Property $col -Sum).Sum | Should -Be 145.20
            }
            'lost tag' { $copy.Cards[0].Tags=@('NO_ACTIVITY') }
            'changed guest wording' { $copy.Cards[3].Recommendations[2].Text+=' Extra.' }
            'changed coverage guidance' { $copy.Plan.ComplianceLane[0].Display.Lead+=' Extra.' }
            'changed CSV advice' {
                $file="M365_LicenseOptimization_$($copy.Facts.Run).csv"
                $copy.Exports[$file]=$copy.Exports[$file].Replace('The policy owner can confirm scope','Unverified')
            }
            'added warning' { $copy.Warnings+=@('Unexpected') }
            'extra request' { $copy.Requests+=@($copy.Requests[0]) }
            'private value' { $copy.Exports.SummaryText+='PRIVATE-CANARY' }
            'alternate estimate' { $copy.Plan.TargetLicense.AdditionalAnnualEUR=0.01 }
            'retry order' { $copy.Requests[9],$copy.Requests[10]=$copy.Requests[10],$copy.Requests[9] }
            'added notice' { $copy.Console+=@('Unexpected notice') }
            'duplicate notice' { $copy.Console+=@($copy.Console -match 'membership request returned 404') }
            'moved notice' {
                $copy.Console=@($copy.Console -notmatch 'membership request returned 404')+@($copy.Console -match 'membership request returned 404')
            }
            'missing notice' { $copy.Console=@($copy.Console -notmatch 'membership request returned 404') }
            'raw reference' { $copy.Console=$copy.Console -replace 'membership request',(Get-CaFixture Granted).Groups.Missing }
            'duplicate warning' { $copy.StreamWarnings+=@($copy.StreamWarnings[0]) }
            'confidence' {
                $row=$copy.Rows | Where-Object 'Assessment Confidence' -eq Review | Select-Object -First 1
                $row.'Assessment Confidence'='High'
            }
            'lost marker' { $copy.Cards[4].Stamp.CaScopeEvidence.Markers=@() }
        }
        { Assert-CaParity $ref.Granted $copy } | Should -Throw "*$Message*"
    }
    It 'detects <Fault> in a disposable product copy' -ForEach @(
        @{Fault='row shift';Message='Different Rows'}
        @{Fault='removed tag';Message='Different Rows'}
        @{Fault='customer warning';Message='Different Warnings'}
        @{Fault='directory read';Message='Different Requests'}
        @{Fault='export leak';Message='Private export value'}
        @{Fault='scanner call';Message='Denied offline request: transport'}
    ) {
        $tree=Join-Path $TestDrive ("product-"+$Fault.Replace(' ','-'))
        Initialize-CaArm $tree -Candidate
        $file="$tree/Invoke-M365LOA.ps1"
        $anchor='$userRows.Add($row)'
        $insert=switch ($Fault) {
            'row shift' {
                'if ($userCount -eq 4) { $row."Estimated Annual Savings (EUR)"="145.19" }'
                'if ($userCount -eq 5) { $row."Estimated Annual Savings (EUR)"="0.01" }'
            }
            'removed tag' { 'if ($userCount -eq 1) { $row."All Tags"="NO_ACTIVITY" }' }
            'customer warning' {
                $anchor='$membershipWarning = Get-LoaMembershipWarning'
                '$SkippedWarnings.Add("Unexpected customer warning")'
            }
            'directory read' {
                $file="$tree/modules/EntraCollection.psm1"
                $anchor='$listing = Read-GraphListComplete -Uri $uri -ValidateOrigin'
                '$null=Invoke-MgGraphRequest -Method GET -Uri $uri'
            }
            'export leak' { 'if ($userCount -eq 5) { $row.Assessment="PRIVATE-CANARY" }' }
            'scanner call' { 'if ($userCount -eq 1) { try { Invoke-LoaCaReferenceScan } catch { $null=$_ } }' }
        }
        $source=Get-Content $file -Raw
        $source.Split($anchor,[StringSplitOptions]::None).Count | Should -Be 2
        $lf=[Environment]::NewLine
        Set-Content -NoNewline -LiteralPath $file -Value $source.Replace($anchor,($insert -join $lf)+$lf+$anchor)
        if ($Fault -eq 'scanner call') {
            { Invoke-CaArm $tree Granted } | Should -Throw "*$Message*"
        } else {
            $changed=Invoke-CaArm $tree Granted
            if ($Fault -in 'row shift','removed tag') {
                ($changed.Rows | Measure-Object -Property 'Estimated Annual Savings (EUR)' -Sum).Sum | Should -Be 145.20
            }
            { Assert-CaParity $ref.Granted $changed } | Should -Throw "*$Message*"
        }
    }
    It 'rejects a substituted <Fault> in the child process' -ForEach @(
        @{Fault='Collector';Message='Stage origin: Get-EntraData'}
        @{Fault='Mapper';Message='Stage origin: Get-LoaCaScopeEvidence'}
    ) {
        $tree=Join-Path $TestDrive "fault-$Fault"
        Initialize-CaArm $tree -Candidate
        { Invoke-CaArm $tree Granted $Fault } | Should -Throw "*$Message*"
    }
    It 'detects a swallowed <Fault> denial inside the running audit' -ForEach @(
        @{Fault='Method';Reason='method';Call='Invoke-MgGraphRequest POST v1.0/identity/conditionalAccess/policies'}
        @{Fault='Host';Reason='host';Call='Invoke-MgGraphRequest GET https://outside.invalid/'}
        @{Fault='Privacy';Reason='route';Call='Invoke-MgGraphRequest GET v1.0/admin/reportSettings'}
        @{Fault='Process';Reason='transport';Call='Start-Process node'}
        @{Fault='Scanner';Reason='transport';Call='Invoke-CaReferenceDiagnostic'}
        @{Fault='Fallback';Reason='transport';Call='Invoke-WebRequest https://outside.invalid/'}
    ) {
        $tree=Join-Path $TestDrive "fault-$Fault"
        Initialize-CaArm $tree -Candidate
        $entry="$tree/Invoke-M365LOA.ps1"
        $source=Get-Content $entry -Raw
        $anchor='$membershipWarning = Get-LoaMembershipWarning'
        $source.Split($anchor,[StringSplitOptions]::None).Count | Should -Be 2
        # Exercise the post-run denial ledger even when the caller catches the error.
        $insert='try { '+$Call+' } catch { $null=$_ }'+[Environment]::NewLine
        Set-Content -LiteralPath $entry -NoNewline -Value $source.Replace($anchor,$insert+$anchor)
        { Invoke-CaArm $tree Granted } | Should -Throw "*Denied offline request: $Reason*"
    }
}
