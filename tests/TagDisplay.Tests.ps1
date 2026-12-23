# TagDisplay.Tests.ps1 -- shared tag label/style source of truth
BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\TagDisplay.psm1" -Force
    Import-Module "$PSScriptRoot\ScenarioTagScanner.psm1" -Force
    $script:heatmapSrc = Get-Content -LiteralPath "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -Raw
}
Describe 'Get-LoaTagDisplay' {
    BeforeAll { $script:td = Get-LoaTagDisplay }
    It 'Returns non-empty display map, palette, assignment and style map' {
        $script:td.DisplayMap.Count | Should -BeGreaterThan 100
        $script:td.Palette.Count | Should -BeGreaterThan 5
        $script:td.ColorAssignment.Count | Should -BeGreaterThan 80
        $script:td.StyleMap.Count | Should -Be $script:td.ColorAssignment.Count
    }
    It 'Every color assignment references an existing palette key' {
        foreach ($k in $script:td.ColorAssignment.Keys) {
            $script:td.Palette.ContainsKey($script:td.ColorAssignment[$k]) | Should -BeTrue -Because $k
        }
    }
    It 'Every display-map tag has a color assignment (lockstep)' {
        foreach ($k in $script:td.DisplayMap.Keys) {
            $script:td.ColorAssignment.ContainsKey($k) | Should -BeTrue -Because "$k has a label but no color"
        }
    }
}

Describe 'Review 2026-07 -- reverse lockstep: every scenario-emitted tag has a DisplayMap entry' {
    # A tag missing from DisplayMap silently renders no heatmap bubble for that finding --
    # a real historical bug class (audited 2026-06-12, 15 tags found missing at the time).
    # Get-AllEmittedScenarioTags (ScenarioTagScanner.psm1, shared with RemediationEngine
    # .Tests.ps1's drift guard) scans the live scenario files for every way a Tag literal
    # can reach a Recommendation: a plain rec-level .Tag = 'X' assignment, a conditional
    # .Tag = if (...) { 'X' } else { 'Y' } assignment (both branches, e.g. 150's CPC tags),
    # and the scenario-level top `Tag = 'X'` hashtable key that ScenarioEngine backfills
    # onto any rec that leaves its own .Tag unset. Scanned ONCE here and cached -- both
    # It blocks below reuse the same result rather than re-scanning every file twice.
    BeforeAll {
        # Fetched directly rather than relying on the sibling 'Get-LoaTagDisplay' Describe's
        # $script:td -- Pester happens to run Describes in file order today, but this block
        # must not depend on that (test randomization or reordering would otherwise turn
        # into a null-reference instead of a clear failure).
        $script:tagDisplayLocal = Get-LoaTagDisplay
        $script:emittedTags = Get-AllEmittedScenarioTags -ScenarioDir "$PSScriptRoot\..\scenarios"
    }

    It 'Finds a substantial number of distinct emitted tags (scan sanity check)' {
        # Guards against a regex/path regression silently making this test vacuously pass.
        $script:emittedTags.Count | Should -BeGreaterThan 100
    }

    It 'Every emitted tag has a DisplayMap entry -- no allow-listed gaps exist as of this review' {
        $missing = @($script:emittedTags | Where-Object { -not $script:tagDisplayLocal.DisplayMap.ContainsKey($_) })
        $missing | Should -BeNullOrEmpty -Because "these scenario-emitted tags render no heatmap bubble: $($missing -join ', ')"
    }
}

Describe 'Get-LoaTagDisplay -- RouteMap (savings-vs-compliance route classification)' {
    BeforeAll {
        $script:tdRoute = Get-LoaTagDisplay
        $script:actionsPath = "$PSScriptRoot\..\remediation\RemediationActions.json"
        $script:actionsRaw = Get-Content -LiteralPath $script:actionsPath -Raw | ConvertFrom-Json
        $script:emittedTagsRoute = Get-AllEmittedScenarioTags -ScenarioDir "$PSScriptRoot\..\scenarios"
    }

    It 'Returns a non-empty RouteMap with only valid route values' {
        $script:tdRoute.RouteMap.Count | Should -BeGreaterThan 100
        $validRoutes = @('savings', 'compliance', 'info')
        foreach ($k in $script:tdRoute.RouteMap.Keys) {
            $validRoutes | Should -Contain $script:tdRoute.RouteMap[$k] -Because "$k has an unrecognized route value"
        }
    }

    It 'Every scenario-emitted tag has a RouteMap entry (reverse lockstep)' {
        $missing = @($script:emittedTagsRoute | Where-Object { -not $script:tdRoute.RouteMap.ContainsKey($_) })
        $missing | Should -BeNullOrEmpty -Because "these scenario-emitted tags have no route classification: $($missing -join ', ')"
    }

    It 'Every RemediationActions.json Lane:Compliance tag is classified compliance (forward lockstep)' {
        $laneComplianceTags = @($script:actionsRaw.Actions.PSObject.Properties | Where-Object { $_.Value.Lane -eq 'Compliance' } | ForEach-Object { $_.Name })
        $laneComplianceTags.Count | Should -BeGreaterThan 0 -Because 'sanity check the JSON parse found the Lane:Compliance entries'
        foreach ($tag in $laneComplianceTags) {
            $script:tdRoute.RouteMap[$tag] | Should -Be 'compliance' -Because "$tag carries Lane:Compliance in RemediationActions.json"
        }
    }

    It 'Every RemediationActions.json Hygiene:true tag is classified info, never savings' {
        $hygieneTags = @($script:actionsRaw.Actions.PSObject.Properties | Where-Object { $_.Value.Hygiene -eq $true } | ForEach-Object { $_.Name })
        $hygieneTags.Count | Should -BeGreaterThan 0 -Because 'sanity check the JSON parse found the Hygiene:true entries'
        foreach ($tag in $hygieneTags) {
            $script:tdRoute.RouteMap[$tag] | Should -Be 'info' -Because "$tag carries Hygiene:true (always savings=0) in RemediationActions.json"
        }
    }

    It 'A RemediationActions.json entry that is neither Lane:Compliance nor Hygiene:true is classified savings' {
        $moneyedTags = @($script:actionsRaw.Actions.PSObject.Properties | Where-Object { $_.Value.Lane -ne 'Compliance' -and $_.Value.Hygiene -ne $true } | ForEach-Object { $_.Name })
        $moneyedTags.Count | Should -BeGreaterThan 30 -Because 'sanity check: most RemediationActions.json entries are real savings packages'
        foreach ($tag in $moneyedTags) {
            $script:tdRoute.RouteMap[$tag] | Should -Be 'savings' -Because "$tag has a real (non-Hygiene, non-Compliance-lane) remediation package"
        }
    }

    It 'SECURITY_GAP is classified compliance (Tier-3 upgrade-advisory, no remediation package)' {
        $script:tdRoute.RouteMap['SECURITY_GAP'] | Should -Be 'compliance'
    }

    It 'DUPLICATE_PERSON is classified info (Hygiene-equivalent Review-only finding, never a route decision)' {
        $script:tdRoute.RouteMap['DUPLICATE_PERSON'] | Should -Be 'info'
    }

    It 'DATA_GAP is classified info (telemetry-failure informational tag, not a compliance route)' {
        $script:tdRoute.RouteMap['DATA_GAP'] | Should -Be 'info'
    }

    It 'SHARED_MAILBOX_HOLD is classified info (010: disabled shared mailbox kept licensed for a litigation hold -- savings 0, no compliance-investment option, no RemediationActions.json entry)' {
        $script:tdRoute.RouteMap['SHARED_MAILBOX_HOLD'] | Should -Be 'info'
    }

    It 'SHARED_MAILBOX_RETAIN is classified info (DR-016/D3: 020 retain-only branches -- mailbox size unknown / over 50 GB / active archive -- are savings-0 Hygiene reviews, never a claimable savings package)' {
        $script:tdRoute.RouteMap['SHARED_MAILBOX_RETAIN'] | Should -Be 'info'
    }

    It 'PURVIEW_UNDERUTILIZED is classified info (285: E5 Purview-utilization review, savings 0, not a new-compliance-spend ask)' {
        $script:tdRoute.RouteMap['PURVIEW_UNDERUTILIZED'] | Should -Be 'info'
    }
}

Describe 'Get-LoaTagDisplay -- CategoryMap and Get-LoaPrimaryTag -Category (Codex on PR #402, 2026-11-09)' {
    <#
    'All Tags' is emission order, and emission order is not Priority order wherever a rec-level override parks a tag
    above a LATER file's tag: 150 emits DATA_GAP at Priority 282 before 176 emits PBI_SHELFWARE at 176, so a Power BI
    Activity Review card led 'All Tags' with DATA_GAP and the order proxy classified the row's EARNED money as a
    review-only residual. The row's 'Assessment Category' is the winner's category by construction, so a reader that
    has it resolves the winning tag exactly through the CategoryMap. The map is generated from scenarios\*.ps1 by
    Get-ScenarioTagCategoryPairs and must stay in lockstep in both directions.
    #>
    BeforeAll {
        $script:tdCat = Get-LoaTagDisplay
        $script:catPairs = Get-ScenarioTagCategoryPairs -ScenarioDir "$PSScriptRoot\..\scenarios"
        $script:emittedTagsCat = @(Get-AllEmittedScenarioTags -ScenarioDir "$PSScriptRoot\..\scenarios")
    }

    It 'the scanner resolves every Category right-hand side and finds the known pairs (sanity before the lockstep)' {
        $script:catPairs.Unresolved | Should -BeNullOrEmpty -Because "a Category the scanner cannot resolve would silently drop out of the lockstep: $($script:catPairs.Unresolved -join ' | ')"
        @($script:catPairs.Pairs).Count | Should -BeGreaterThan 200
        @($script:catPairs.Pairs | Where-Object { $_.Tag -eq 'DATA_GAP' -and $_.Category -eq 'Data Gap' }).Count | Should -BeGreaterOrEqual 1
        @($script:catPairs.Pairs | Where-Object { $_.Tag -eq 'CA_COMPLIANCE' -and $_.Category -eq 'Unlicensed CA Scope' }).Count | Should -BeGreaterOrEqual 1 -Because '110 resolves its categories through a helper scriptblock'
        @($script:catPairs.Pairs | Where-Object { $_.Tag -eq 'DORMANT' -and $_.Category -eq 'Dormant' }).Count | Should -BeGreaterOrEqual 1 -Because 'a header pair (multi-line hashtable)'
        @($script:catPairs.Pairs | Where-Object { $_.Tag -eq 'CPC_NEVER_SIGNED_IN' -and $_.Category -eq 'Dormant Cloud PC' }).Count | Should -BeGreaterOrEqual 1 -Because 'a .Tag written as if/else of literals'
    }

    It 'every scenario (tag, category) pair is in the CategoryMap (forward lockstep)' {
        $map = $script:tdCat.CategoryMap
        $map.Count | Should -BeGreaterThan 100
        $missing = @($script:catPairs.Pairs | Where-Object { -not $map.ContainsKey($_.Tag) -or (@($map[$_.Tag]) -notcontains $_.Category) } | ForEach-Object { "$($_.Tag) -> '$($_.Category)' ($($_.File):$($_.Line))" } | Sort-Object -Unique)
        $missing | Should -BeNullOrEmpty -Because "these scenario pairs have no CategoryMap entry (regenerate the map): $($missing -join '; ')"
    }

    It 'every CategoryMap tag is an emitted tag, every emitted tag has an entry, and no entry names a category no scenario emits (reverse lockstep)' {
        $map = $script:tdCat.CategoryMap
        $stale = @($map.Keys | Where-Object { $_ -notin $script:emittedTagsCat })
        $stale | Should -BeNullOrEmpty -Because "these CategoryMap tags are no longer emitted: $($stale -join ', ')"
        $unmapped = @($script:emittedTagsCat | Where-Object { -not $map.ContainsKey($_) })
        $unmapped | Should -BeNullOrEmpty -Because "these emitted tags have no CategoryMap entry: $($unmapped -join ', ')"
        $pairSet = @($script:catPairs.Pairs | ForEach-Object { "$($_.Tag)|$($_.Category)" } | Sort-Object -Unique)
        $extra = @(foreach ($k in $map.Keys) { foreach ($c in @($map[$k])) { if ("$k|$c" -notin $pairSet) { "$k -> '$c'" } } })
        $extra | Should -BeNullOrEmpty -Because "these CategoryMap entries match no scenario pair: $($extra -join '; ')"
    }

    It 'resolves the winning tag by the row category where emission order is not Priority order (150 DATA_GAP 282 before 176 PBI_SHELFWARE 176)' {
        Get-LoaPrimaryTag -AllTags 'DATA_GAP; PBI_SHELFWARE' -Category 'Power BI Activity Review' | Should -BeExactly 'PBI_SHELFWARE'
        Get-LoaPrimaryTag -AllTags 'DATA_GAP; PBI_SHELFWARE' -Category 'Data Gap' | Should -BeExactly 'DATA_GAP'
        Get-LoaPrimaryTag -AllTags 'DATA_GAP; PBI_SHELFWARE' | Should -BeExactly 'DATA_GAP' -Because 'without a category the order proxy stands: the heatmap tile gate and the Excel pivot still call it that way (PR 2 passes the category)'
        Get-LoaPrimaryTag -AllTags 'ONBOARDING_WATCH; DUPLICATE' -Category 'Duplicate Coverage' | Should -BeExactly 'DUPLICATE'
    }

    It 'falls through to the order proxy when no tag carries the category (blank, legacy category names) and matches the category case-insensitively' {
        Get-LoaPrimaryTag -AllTags 'ONBOARDING_WATCH; DUPLICATE' -Category '' | Should -BeExactly 'DUPLICATE'
        Get-LoaPrimaryTag -AllTags 'ONBOARDING_WATCH; DUPLICATE' -Category $null | Should -BeExactly 'DUPLICATE'
        Get-LoaPrimaryTag -AllTags 'DATA_GAP; PBI_SHELFWARE' -Category 'No Such Category' | Should -BeExactly 'DATA_GAP'
        Get-LoaPrimaryTag -AllTags 'BACKGROUND_SYNC' -Category 'No Activity' | Should -BeExactly 'BACKGROUND_SYNC' -Because 'older runs filed BACKGROUND_SYNC under No Activity; a single tag is the primary either way'
        Get-LoaPrimaryTag -AllTags 'DATA_GAP; PBI_SHELFWARE' -Category 'power bi activity review' | Should -BeExactly 'PBI_SHELFWARE'
        Get-LoaPrimaryTag -AllTags 'STALE_SIGNIN; INACTIVE_ADDON' -Category 'Stale Sign-In' | Should -BeExactly 'STALE_SIGNIN' -Because 'the PR #114 case: the leading tag IS the winner, the money stays a co-fired finding''s'
        Get-LoaPrimaryTag -AllTags '' -Category 'Dormant' | Should -BeExactly ''
    }

    It 'the map is not a superset: a .Tag in one if/else arm never takes the other arm''s category, and 110''s helper gives ''Unlicensed CA Scope'' to its three CA tags only (Fable round 5 R1)' {
        $map = $script:tdCat.CategoryMap
        @($map['CPC_LOW_USAGE']) | Should -Not -Contain 'Dormant Cloud PC' -Because '150''s else arm sets CPC_LOW_USAGE and keeps the header category; the dormant arm''s category is not its'
        @($map['CPC_LOW_USAGE']) | Should -Contain 'Cloud PC Review'
        @($map['PIM_COMPLIANCE']) | Should -Not -Contain 'Unlicensed CA Scope' -Because '110''s $categoryFor returns it only for CA_COMPLIANCE, CA_MDO_COMBINED and RISK_CA_COMPLIANCE'
        @($map['MDO_COMPLIANCE']) | Should -Not -Contain 'Unlicensed CA Scope'
        @($map['CA_COMPLIANCE']) | Should -Contain 'Unlicensed CA Scope'
        @($map['PIM_COMPLIANCE']) | Should -Contain 'Shared Mailbox Compliance' -Because 'the helper''s first clause tests no tag, so it applies to every caller'
        @($script:catPairs.Pairs | Where-Object { $_.Tag -eq 'PIM_COMPLIANCE' -and $_.Category -eq 'Unlicensed CA Scope' }).Count | Should -Be 0 -Because 'the scanner itself must not emit the artefact (the lockstep derives from it)'
        @($script:catPairs.Pairs | Where-Object { $_.Tag -eq 'CPC_LOW_USAGE' -and $_.Category -eq 'Dormant Cloud PC' }).Count | Should -Be 0
        # the reachable shape 110 documents (unlicensed PIM + CA: CA wins at Priority 109, PIM was emitted first)
        Get-LoaPrimaryTag -AllTags 'PIM_COMPLIANCE; CA_COMPLIANCE' -Category 'Unlicensed CA Scope' | Should -BeExactly 'CA_COMPLIANCE'
        Get-LoaPrimaryTag -AllTags 'PIM_COMPLIANCE; CA_COMPLIANCE' -Category 'Compliance Gap' | Should -BeExactly 'PIM_COMPLIANCE'
    }

    It 'the scanner''s branch rule: arms of one if statement exclude, sibling if blocks pair, a tag-only arm inherits the header (fixture scenario, cubic on PR #402)' {
        $dir = Join-Path $TestDrive 'scanner-fixture'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @'
@{
    Tag = 'HEADER_TAG'; Category = 'Header Category'; Tier = 2; Confidence = 'Medium'; Priority = 500
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $rec = [Recommendation]::new()
        if ($ctx.A) {
            $rec.Tag = 'ARM_ONE_TAG'
            $rec.Category = 'Arm One Category'
        } elseif ($ctx.B) {
            $rec.Tag = 'ARM_TWO_TAG'
        } else {
            $rec.Category = 'Else Category'
        }
        $results.Add($rec)
        $rec2 = [Recommendation]::new()
        if ($ctx.C) { $rec2.Tag = 'SIBLING_TAG' }
        if ($ctx.D) { $rec2.Category = 'Sibling Category' }
        $results.Add($rec2)
        return $results
    }
}
'@ | Set-Content (Join-Path $dir '999-Fixture.ps1') -Encoding utf8
        $r = Get-ScenarioTagCategoryPairs -ScenarioDir $dir
        $r.Unresolved | Should -BeNullOrEmpty
        $set = @($r.Pairs | ForEach-Object { "$($_.Tag)|$($_.Category)" } | Sort-Object -Unique)
        $set | Should -Contain 'HEADER_TAG|Header Category'
        $set | Should -Contain 'ARM_ONE_TAG|Arm One Category' -Because 'a tag and a category in the same arm pair'
        $set | Should -Not -Contain 'ARM_TWO_TAG|Arm One Category' -Because 'two arms of one if statement are exclusive'
        $set | Should -Not -Contain 'ARM_TWO_TAG|Else Category' -Because 'a clause and the else are exclusive'
        $set | Should -Contain 'ARM_TWO_TAG|Header Category' -Because 'a tag-only arm inherits the scenario-level category'
        $set | Should -Contain 'HEADER_TAG|Else Category' -Because 'a category-only arm belongs to the header tag'
        $set | Should -Contain 'SIBLING_TAG|Sibling Category' -Because 'independent sibling if blocks can both hold, so they pair'
        $set | Should -Not -Contain 'SIBLING_TAG|Arm One Category' -Because 'a different rec block never pairs'
    }

    It 'the scanner''s argument-aware helper reading evaluates a parameter test under -or and -not, never as a conjunction or un-negated (fixture scenario, display rows PR 2)' {
        # Until the display rows PR 2 every parameter test in one condition was read as a conjunction, and a negated test
        # as if it were not negated: `$tag -eq 'OR_ONE' -or $tag -eq 'OR_TWO'` never held for either tag (OR_TWO lost
        # 'Or Category' and gained the else's), and `-not ($tag -in ...)` held exactly where it does not. Both were
        # invented certainty. The reading is now three-valued: a parameter test is true or false for the argument,
        # anything else is unknown; -and / -or / -not combine those, a clause is taken when its condition can hold and
        # surely taken only when it must.
        $dir = Join-Path $TestDrive 'scanner-or-not'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @'
@{
    Tag = 'HEADER_TAG'; Category = 'Header Category'; Tier = 3; Confidence = 'Medium'; Priority = 501
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        $categoryFor = {
            param([string]$tag)
            if ($tag -eq 'OR_ONE' -or $tag -eq 'OR_TWO') { return 'Or Category' }
            elseif (-not ($tag -in @('NOT_TAG', 'MIX_TAG'))) { return 'Not Category' }
            elseif ($ctx.Flag -or $tag -eq 'MIX_TAG') { return 'Mix Category' }
            else { return 'Else Category' }
        }
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $a = [Recommendation]::new(); $a.Tag = 'OR_TWO'; $a.Category = & $categoryFor 'OR_TWO'; $results.Add($a)
        $b = [Recommendation]::new(); $b.Tag = 'NOT_TAG'; $b.Category = & $categoryFor 'NOT_TAG'; $results.Add($b)
        $c = [Recommendation]::new(); $c.Tag = 'OTHER_TAG'; $c.Category = & $categoryFor 'OTHER_TAG'; $results.Add($c)
        $d = [Recommendation]::new(); $d.Tag = 'MIX_TAG'; $d.Category = & $categoryFor 'MIX_TAG'; $results.Add($d)
        return $results
    }
}
'@ | Set-Content (Join-Path $dir '998-OrNot.ps1') -Encoding utf8
        $r = Get-ScenarioTagCategoryPairs -ScenarioDir $dir
        $r.Unresolved | Should -BeNullOrEmpty
        $cats = { param($t) @($r.Pairs | Where-Object { $_.Tag -eq $t } | ForEach-Object { $_.Category } | Sort-Object -Unique) }
        (& $cats 'OR_TWO') | Should -Be @('Or Category') -Because 'the -or test holds for OR_TWO and is the whole condition, so the clause is surely taken'
        (& $cats 'OTHER_TAG') | Should -Be @('Not Category') -Because 'the negated -in test holds for a tag outside the list, surely'
        (& $cats 'NOT_TAG') | Should -Be @('Else Category', 'Mix Category') -Because 'the negation fails for NOT_TAG; the third condition reads runtime state (unknown), so it may be taken and the else stays reachable'
        (& $cats 'MIX_TAG') | Should -Be @('Mix Category') -Because 'unknown -or true is true: the third clause is surely taken'
    }

    It 'the scanner reports a parameter test it cannot evaluate instead of inventing a category, and reads a literal switch as every case (the documented, deliberate over-approximation)' {
        $dir = Join-Path $TestDrive 'scanner-unresolved-switch'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @'
@{
    Tag = 'HEADER_TAG'; Category = 'Header Category'; Tier = 3; Confidence = 'Medium'; Priority = 502
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        $likeFor = {
            param([string]$tag)
            if ($tag -like 'LIKE_*') { return 'Like Category' }
            return 'Plain Category'
        }
        $dynFor = {
            param([string]$tag)
            if ($tag -in @('DYN_ONE', $ctx.ExtraTag)) { return 'Dyn Category' }
            return 'Dyn Plain'
        }
        $switchFor = {
            param([string]$tag)
            switch ($tag) {
                'SW_ONE' { 'Switch One' }
                'SW_TWO' { 'Switch Two' }
                default  { 'Switch Default' }
            }
        }
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $a = [Recommendation]::new(); $a.Tag = 'LIKE_TAG'; $a.Category = & $likeFor 'LIKE_TAG'; $results.Add($a)
        $b = [Recommendation]::new(); $b.Tag = 'SW_ONE'; $b.Category = & $switchFor 'SW_ONE'; $results.Add($b)
        $c = [Recommendation]::new(); $c.Tag = 'DYN_TWO'; $c.Category = & $dynFor 'DYN_TWO'; $results.Add($c)
        return $results
    }
}
'@ | Set-Content (Join-Path $dir '997-Unresolved.ps1') -Encoding utf8
        $r = Get-ScenarioTagCategoryPairs -ScenarioDir $dir
        @($r.Unresolved | Where-Object { $_ -match "-like 'LIKE_\*'" }).Count | Should -Be 1 -Because 'a parameter test outside -in/-notin/-eq/-ne fails the lockstep instead of widening or narrowing the map'
        @($r.Pairs | Where-Object { $_.Tag -eq 'LIKE_TAG' -and $_.Category -eq 'Like Category' }).Count | Should -Be 0 -Because 'nothing is concluded from a test the scanner did not understand'
        @($r.Unresolved | Where-Object { $_ -match 'non-literal' }).Count | Should -Be 1 -Because 'a list holding a run-time value could contain any tag, so "false" for DYN_TWO would be invented certainty (Fable review)'
        $sw = @($r.Pairs | Where-Object { $_.Tag -eq 'SW_ONE' } | ForEach-Object { $_.Category } | Sort-Object -Unique)
        $sw | Should -Be @('Switch Default', 'Switch One', 'Switch Two') -Because 'switch cases are not evaluated against the argument: every case and the default count, a superset by design'
    }

    It 'the scanner reads only literal shapes in a parameter test: a computed value is reported, never read as the string constants it is built from (cubic on PR 2)' {
        $dir = Join-Path $TestDrive 'scanner-computed-rhs'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        @'
@{
    Tag = 'HEADER_TAG'; Category = 'Header Category'; Tier = 3; Confidence = 'Medium'; Priority = 503
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        $computedFor = {
            param([string]$tag)
            if ($tag -eq ('OR_ONE' + '_TAG')) { return 'Computed Category' }
            return 'Computed Plain'
        }
        $computedListFor = {
            param([string]$tag)
            if ($tag -in @('LIST_ONE', ('LIST' + '_TWO'))) { return 'Computed List Category' }
            return 'Computed List Plain'
        }
        $literalFor = {
            param([string]$tag)
            if ($tag -in ('LIT_ONE', 'LIT_TWO')) { return 'Literal Category' }
            if ($tag -eq ('LIT_THREE')) { return 'Literal Three' }
            return 'Literal Plain'
        }
        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $a = [Recommendation]::new(); $a.Tag = 'OR_ONE_TAG'; $a.Category = & $computedFor 'OR_ONE_TAG'; $results.Add($a)
        $b = [Recommendation]::new(); $b.Tag = 'LIST_TWO'; $b.Category = & $computedListFor 'LIST_TWO'; $results.Add($b)
        $c = [Recommendation]::new(); $c.Tag = 'LIT_TWO'; $c.Category = & $literalFor 'LIT_TWO'; $results.Add($c)
        $d = [Recommendation]::new(); $d.Tag = 'LIT_THREE'; $d.Category = & $literalFor 'LIT_THREE'; $results.Add($d)
        return $results
    }
}
'@ | Set-Content (Join-Path $dir '996-Computed.ps1') -Encoding utf8
        $r = Get-ScenarioTagCategoryPairs -ScenarioDir $dir
        @($r.Unresolved | Where-Object { $_ -match 'non-literal' -and $_ -match [regex]::Escape("('OR_ONE' + '_TAG')") }).Count | Should -Be 1 -Because 'a computed -eq value is reported as unresolved, so a new shape fails the lockstep'
        @($r.Pairs | Where-Object { $_.Tag -eq 'OR_ONE_TAG' }).Count | Should -Be 0 -Because "reading ('OR_ONE' + '_TAG') as 'OR_ONE' would skip the clause the argument takes and pair only 'Computed Plain'"
        @($r.Unresolved | Where-Object { $_ -match 'non-literal' -and $_ -match [regex]::Escape("('LIST' + '_TWO')") }).Count | Should -Be 1 -Because 'a computed element inside an -in list is no literal either'
        @($r.Pairs | Where-Object { $_.Tag -eq 'LIST_TWO' }).Count | Should -Be 0 -Because 'nothing is concluded from a list the scanner cannot read'
        $lit2 = @($r.Pairs | Where-Object { $_.Tag -eq 'LIT_TWO' } | ForEach-Object { $_.Category } | Sort-Object -Unique)
        $lit2 | Should -Contain 'Literal Category' -Because 'a parenthesized comma list of string constants is a literal list'
        $lit2 | Should -Not -Contain 'Literal Three' -Because "LIT_TWO -eq ('LIT_THREE') is a certain 'false' from one parenthesized string constant"
        @($r.Pairs | Where-Object { $_.Tag -eq 'LIT_THREE' } | ForEach-Object { $_.Category }) | Should -Contain 'Literal Three'
        @($r.Unresolved | Where-Object { $_ -match 'LIT_' }).Count | Should -Be 0 -Because 'the literal shapes stay readable'
    }

    It 'a multi-category tag matches any of its categories; two tags of the row category keep emission order (the winner rule''s tie-break)' {
        Get-LoaPrimaryTag -AllTags 'DORMANT; CA_COMPLIANCE' -Category 'Unlicensed CA Scope' | Should -BeExactly 'CA_COMPLIANCE'
        Get-LoaPrimaryTag -AllTags 'DORMANT; CA_COMPLIANCE' -Category 'Compliance Gap' | Should -BeExactly 'CA_COMPLIANCE'
        Get-LoaPrimaryTag -AllTags 'SHARED_MAILBOX; SHARED_MAILBOX_HOLD' -Category 'Shared Mailbox' | Should -BeExactly 'SHARED_MAILBOX'
        Get-LoaPrimaryTag -AllTags 'SHARED_MAILBOX_HOLD; SHARED_MAILBOX' -Category 'Shared Mailbox' | Should -BeExactly 'SHARED_MAILBOX_HOLD'
    }
}

Describe 'M365-Heatmap.ps1 -- Shared Mailbox tile TagKey lockstep (adversarial review item 2, 2026-07-19)' {
    # SHARED_MAILBOX_RETAIN (020's retain-only branches, DR-016) is a live emitted tag with
    # RouteMap 'info' and no home in the "Shared Mailbox" tile's TagKey array. Without this
    # tag listed here, the heatmap's auto-tag-tile pass (in M365-Heatmap.ps1) treats it
    # as an unclaimed tag and creates a SEPARATE "Shared Mailbox (Retain)" tag-tile (its
    # TagDisplay label) for the same always-EUR0 users the Shared Mailbox tile already lists
    # -- a spurious duplicate tile. Source-presence guard (house convention: no JS harness to
    # exercise the generated tile grid directly).
    It 'The Shared Mailbox tile TagKey includes SHARED_MAILBOX_RETAIN alongside SHARED_MAILBOX and SHARED_MAILBOX_HOLD' {
        $script:heatmapSrc | Should -BeLike "*TagKey=@('SHARED_MAILBOX','SHARED_MAILBOX_HOLD','SHARED_MAILBOX_RETAIN')*"
    }
}

Describe 'Get-LoaPrimaryTag / Get-LoaNeverPrimaryWithPeersTags (cubic PR #114 P1)' {
    <#
    'All Tags' lists a user's fired tags in EMISSION order (scenario file order), which is
    only a PROXY for rec-Priority order -- and the primary (winning) category is the category
    of the LOWEST-Priority fired rec. The proxy breaks for a tag in the deferred highest-priority
    group: ONBOARDING_WATCH and ARCHIVE_STORAGE emit at Priority 9999, so either can lead
    'All Tags' while a later, lower-Priority finding owns the row's real primary category.
    Consumers that route-gate money on the leading tag would then apply an info route and hide
    savings the row genuinely earned.
    #>
    BeforeAll {
        $script:derivedNeverPrimary = @(Get-OutrankedByAnyPeerTags -ScenarioDir "$PSScriptRoot\..\scenarios")
    }

    It 'Get-LoaTagDisplay exposes NeverPrimaryWithPeers' {
        (Get-LoaTagDisplay).NeverPrimaryWithPeers | Should -Not -BeNullOrEmpty
    }

    It 'The declared never-primary set matches the set derived mechanically from scenario sources (drift guard)' {
        # Re-derives from scenarios\*.ps1: a tag whose LOWEST emitted rec Priority belongs to
        # the HIGHEST group loses to every ordinary peer, while equal group members preserve
        # their emission order when alone. A future member drifting from the declared group
        # fails here instead of silently reopening the hidden-savings bug.
        $declared = @(Get-LoaNeverPrimaryWithPeersTags) | Sort-Object
        $script:derivedNeverPrimary.Count | Should -BeGreaterThan 0 -Because 'the scanner must find at least the known ONBOARDING_WATCH case, else it is silently matching nothing'
        ($declared -join ',') | Should -BeExactly (($script:derivedNeverPrimary | Sort-Object) -join ',')
    }

    It 'the scanner drops a scenario-level pair only when EVERY rec the file tags with that tag sets its own Priority (finding 34 follow-up, 174)' {
        # 174 runs at 174 and emits its one card at 9999. The scenario-level pair is the backfill for recs
        # that leave Priority unset; where no such rec exists it is not an emission, and counting it would
        # put the card's lowest priority at 174 and keep it out of the derived group.
        $dir = Join-Path $TestDrive 'scan'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $head = "@{{`n    Tag = 'T_{0}'; Category = 'C'; Tier = 2; Confidence = 'Review'; Priority = 17{1}`n    Evaluate = {{`n"
        # A: one rec, tagged with the scenario tag, own priority -> only the override.
        Set-Content -Path (Join-Path $dir '171-A.ps1') -Value (($head -f 'A', 1) + "        `$rec.Tag = 'T_A'`n        `$rec.Priority = 9999`n    }`n}")
        # B: tagged with the scenario tag, NO override -> the scenario-level pair stays.
        Set-Content -Path (Join-Path $dir '172-B.ps1') -Value (($head -f 'B', 2) + "        `$rec.Tag = 'T_B'`n    }`n}")
        # C: two recs with the scenario tag, only one overrides -> both pairs.
        Set-Content -Path (Join-Path $dir '173-C.ps1') -Value (($head -f 'C', 3) + "        `$one.Tag = 'T_C'`n        `$one.Priority = 9999`n        `$two.Tag = 'T_C'`n    }`n}")
        # D: never tags a rec itself (the engine backfills both) -> the scenario-level pair stays.
        Set-Content -Path (Join-Path $dir '174-D.ps1') -Value (($head -f 'D', 4) + "        `$rec.Savings = 0`n    }`n}")
        # E: an override on an untagged rec falls back to the scenario tag, and the pair stays too.
        Set-Content -Path (Join-Path $dir '175-E.ps1') -Value (($head -f 'E', 5) + "        `$rec.Priority = 9999`n    }`n}")
        # F: one rec overrides, a second one is built and never tagged (it takes both defaults) -> both pairs.
        Set-Content -Path (Join-Path $dir '176-F.ps1') -Value (($head -f 'F', 6) + "        `$one = [Recommendation]::new()`n        `$one.Tag = 'T_F'`n        `$one.Priority = 9999`n        `$two = [Recommendation]::new()`n    }`n}")
        $pairs = @(Get-ScenarioTagPriorityPairs -ScenarioDir $dir | ForEach-Object { "$($_.Tag)=$($_.Priority)" } | Sort-Object)
        ($pairs -join ',') | Should -BeExactly 'T_A=9999,T_B=172,T_C=173,T_C=9999,T_D=174,T_E=175,T_E=9999,T_F=176,T_F=9999'
        (@(Get-OutrankedByAnyPeerTags -ScenarioDir $dir) -join ',') | Should -BeExactly 'T_A'
        # The real file: its only pair is the deferred one.
        $real = @(Get-ScenarioTagPriorityPairs -ScenarioDir "$PSScriptRoot\..\scenarios" | Where-Object { $_.Tag -eq 'PBI_PPU_ACCESS_REVIEW' } | ForEach-Object { [int]$_.Priority })
        ($real -join ',') | Should -BeExactly '9999'
    }

    It 'ONBOARDING_WATCH and ARCHIVE_STORAGE are the deferred highest-priority group' {
        @(Get-LoaNeverPrimaryWithPeersTags) | Should -Contain 'ONBOARDING_WATCH'
        @(Get-LoaNeverPrimaryWithPeersTags) | Should -Contain 'ARCHIVE_STORAGE'
    }

    It 'Skips a never-primary leading tag when a real peer follows it' {
        Get-LoaPrimaryTag -AllTags 'ONBOARDING_WATCH; DUPLICATE' | Should -BeExactly 'DUPLICATE'
    }

    It 'Returns the tag itself when it fires ALONE (a lone Onboarding Watch row IS an Onboarding Watch row)' {
        Get-LoaPrimaryTag -AllTags 'ONBOARDING_WATCH' | Should -BeExactly 'ONBOARDING_WATCH'
        Get-LoaPrimaryTag -AllTags 'ARCHIVE_STORAGE' | Should -BeExactly 'ARCHIVE_STORAGE'
    }

    It 'preserves emission order when only deferred-group tags co-fire' {
        Get-LoaPrimaryTag -AllTags 'ONBOARDING_WATCH; ARCHIVE_STORAGE' | Should -BeExactly 'ONBOARDING_WATCH'
        Get-LoaPrimaryTag -AllTags 'ARCHIVE_STORAGE; ONBOARDING_WATCH' | Should -BeExactly 'ARCHIVE_STORAGE'
    }

    It 'skips archive storage for an ordinary savings peer in either emission order' {
        Get-LoaPrimaryTag -AllTags 'ARCHIVE_STORAGE; ENTRA_P2_DOWNGRADE' | Should -BeExactly 'ENTRA_P2_DOWNGRADE'
        Get-LoaPrimaryTag -AllTags 'ENTRA_P2_DOWNGRADE; ARCHIVE_STORAGE' | Should -BeExactly 'ENTRA_P2_DOWNGRADE'
        Get-LoaPrimaryTag -AllTags 'ARCHIVE_STORAGE; DUPLICATE' | Should -BeExactly 'DUPLICATE'
        Get-LoaPrimaryTag -AllTags 'DUPLICATE; ARCHIVE_STORAGE' | Should -BeExactly 'DUPLICATE'
    }

    It 'Leaves an ordinary leading tag untouched (STALE_SIGNIN stays primary over a later INACTIVE_ADDON)' {
        # The core PR #114 behaviour: STALE_SIGNIN (Priority 45) genuinely outranks
        # INACTIVE_ADDON (95), so the row's money is a co-fired finding's and must stay
        # suppressed. This is exactly what "use the earning tag from Savings Breakdown"
        # would have broken.
        Get-LoaPrimaryTag -AllTags 'STALE_SIGNIN; INACTIVE_ADDON' | Should -BeExactly 'STALE_SIGNIN'
    }

    It 'Drops empty/whitespace-only segments (stray leading semicolon) and trims' {
        Get-LoaPrimaryTag -AllTags '; DUPLICATE; NO_ACTIVITY' | Should -BeExactly 'DUPLICATE'
        Get-LoaPrimaryTag -AllTags '   E5_CONSOLIDATION;OTHER' | Should -BeExactly 'E5_CONSOLIDATION'
    }

    It 'Returns an empty string (never $null) for blank, whitespace-only and null input' {
        Get-LoaPrimaryTag -AllTags ''    | Should -BeExactly ''
        Get-LoaPrimaryTag -AllTags '   ' | Should -BeExactly ''
        Get-LoaPrimaryTag -AllTags $null | Should -BeExactly ''
    }

    It 'Matches never-primary tags case-insensitively (parity with the hashtable RouteMap lookup)' {
        Get-LoaPrimaryTag -AllTags 'Onboarding_Watch; DUPLICATE' | Should -BeExactly 'DUPLICATE'
    }
}
