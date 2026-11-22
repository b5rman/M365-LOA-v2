# SliceConsumerGuard.Tests.ps1 -- issue #296.
#
# Column 98 ('Savings Breakdown') holds RAW, pre-cap, pre-Tier-1-override per-tag figures.
# OutputWriter.psm1 says so itself: "an attribution hint for RemediationEngine/consumers,
# NOT a reconciling partition". That is deliberate and must not be "fixed" in the data.
#
# The risk this guard closes: SummaryEngine reads those slices for a small allow-list of
# display rows (since 2026-11-09 the detail VIEWS of Get-LoaTierDisplayTable, read through its
# $tagSlice scriptblock; until then the $tagSliceSavings rows). A tag that books the account's WHOLE annual cost has a
# slice equal to the whole licence, so when two such cards land on one row the row total
# takes the MAX while the two slices each still read the full amount -- and two display
# rows then show the same euros. Observed on run 20260912_092004: 3 seats where two
# full-cost removals co-fired and the slices summed to exactly 2x the licence. Nothing
# reported those tags, so no figure was wrong -- but nothing prevented it either.
#
# BOTH lists are DERIVED FROM SOURCE by AST, never typed here, so they cannot drift:
#   * the slice-read tags come from the real $views table of Get-LoaTierDisplayTable (the
#     entries with Whole = $false, the ones `& $tagSlice $v.Tags` reads), and the ONE call site
#     is pinned so a second slice reader cannot appear unseen;
#   * the full-cost tags come from scenarios that actually assign $ctx.AnnualCost into a
#     rec's Savings -- NOT from the same-seat matrix guard's $ssmRemovalTags, which is a
#     claim-class taxonomy and omits FORWARDING_MAILBOX even though 135 books full cost.
#
# Where the derivation cannot read an argument statically it FAILS rather than skipping:
# a guard that silently sees fewer call sites is the failure mode this file exists to stop.
#
# TWO SCOPE LIMITS, both measured rather than assumed:
#   * SummaryEngine is not the only reader of column 98. RemediationEngine parses it too
#     (RemediationEngine.psm1:343-347), but only for the TAG NAMES -- the amount it then
#     accumulates is the row's whole 'Estimated Annual Savings (EUR)' (:269), attributed to
#     ONE tag per row under the single-claimant rule. It cannot sum two tags' slice amounts,
#     so it is outside this risk. A future edit that made it read the AMOUNTS would be.
#   * 'books the whole cost' means a $ctx.AnnualCost read. A scenario booking
#     $ctx.MonthlyCost * 12 would carry the same risk and be invisible here; today no
#     scenario does, and every MonthlyCost figure that reaches a Savings is a delta
#     against a target price.
#   * The reshaping test is SYNTACTIC, so it cannot tell a partial figure from a whole
#     one wrapped in a no-op ([math]::Round($ctx.AnnualCost, 2)), nor from a subtraction
#     whose subtrahend is provably zero on that control-flow path (125:906 books the whole
#     account as AnnualCost - $altAnnual on an arm where $altAnnual is 0 by construction).
#     Both read as reshaped. Neither loses a tag today -- no scenario wraps a booking in a
#     no-op, and 125 is flagged anyway through its bare booking at 125:1441 -- but a file
#     whose ONLY whole-cost booking took such a shape would be missed.

Describe 'Savings Breakdown slice consumers (#296)' {

    BeforeAll {
        $script:repoRoot = Split-Path -Parent $PSScriptRoot

        function Get-LoaParsedAst {
            param([string]$Path)
            $tokens = $null; $errors = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
            if ($errors.Count -gt 0) { throw "parse errors in ${Path}: $($errors[0].Message)" }
            return $ast
        }

        # ---------------------------------------------------------------------------
        # 1. Tags read through a slice, from the real table.
        # ---------------------------------------------------------------------------
        # Since 2026-11-09 (the display rows follow the row's tier) SummaryEngine reads column 98
        # in ONE place: Get-LoaTierDisplayTable's detail views -- the literal $views table, whose
        # entries with Whole = $false are summed by `& $tagSlice $v.Tags`. The tags are derived
        # from that table; the call site is counted and its argument pinned to the table, so a
        # second reader (or a reader of some other list) is loud, never silent.
        $summaryAst = Get-LoaParsedAst (Join-Path $script:repoRoot 'modules\SummaryEngine.psm1')

        $sliceCalls = @($summaryAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.CommandElements.Count -ge 2 -and
            $n.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.CommandElements[0].VariablePath.UserPath -eq 'tagSlice'
        }, $true))

        # A Tags value is statically resolvable only when EVERY node inside it is part of a
        # literal string array. A variable, a call or an expandable string is unresolvable,
        # and is reported by line rather than quietly contributing nothing.
        $literalNodeTypes = @(
            [System.Management.Automation.Language.ArrayExpressionAst]
            [System.Management.Automation.Language.ArrayLiteralAst]
            [System.Management.Automation.Language.StatementBlockAst]
            [System.Management.Automation.Language.PipelineAst]
            [System.Management.Automation.Language.CommandExpressionAst]
            [System.Management.Automation.Language.StringConstantExpressionAst]
        )

        $script:sliceCallCount = $sliceCalls.Count
        # Column 98 enters the module through Get-LoaTagSliceIndex alone, and its SliceTotals / LegacyTagUsers
        # members are read only inside $tagSlice: a second index call or a member read elsewhere (the
        # shared-mailbox swap view computed an unread SHARED_MAILBOX slice until cubic saw it on PR #402) is a
        # column-98 reader this guard's $tagSlice derivation would not see -- so both are counted here.
        $script:indexCallSites = @($summaryAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaTagSliceIndex'
        }, $true) | ForEach-Object { "SummaryEngine.psm1:$($_.Extent.StartLineNumber)" })
        # The one place allowed to read the index's members is the $tagSlice scriptblock itself (by extent, not by a
        # variable name: a function handed the index under the same name would otherwise read it unseen).
        $tagSliceAssign = $summaryAst.Find({
            param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
            $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and $n.Left.VariablePath.UserPath -eq 'tagSlice' }, $true)
        $script:tagSliceExtent = if ($tagSliceAssign) { $tagSliceAssign.Extent } else { $null }
        $script:indexMemberReads = @($summaryAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.MemberExpressionAst] -and
            $n.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
            $n.Member.Value -in @('SliceTotals', 'LegacyTagUsers')
        }, $true) | Where-Object {
            $inTagSlice = $script:tagSliceExtent -and $_.Extent.StartOffset -ge $script:tagSliceExtent.StartOffset -and $_.Extent.EndOffset -le $script:tagSliceExtent.EndOffset
            # the index builder's own return table and its hashtable literals are not reads
            $fn = $_; while ($fn -and $fn -isnot [System.Management.Automation.Language.FunctionDefinitionAst]) { $fn = $fn.Parent }
            -not $inTagSlice -and (-not $fn -or $fn.Name -ne 'Get-LoaTagSliceIndex')
        } | ForEach-Object { "SummaryEngine.psm1:$($_.Extent.StartLineNumber) -- $($_.Extent.Text)" })
        $script:unresolvedSliceArgs = [System.Collections.Generic.List[string]]::new()
        $script:sliceTags = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        $script:viewCount = 0

        foreach ($call in $sliceCalls) {
            # The one reader must read the table: any other argument is a call site this guard does not cover.
            if ($call.CommandElements[1].Extent.Text -ne '$v.Tags') {
                $script:unresolvedSliceArgs.Add("SummaryEngine.psm1:$($call.Extent.StartLineNumber) -- $($call.Extent.Text)")
            }
        }
        $tableFn = $summaryAst.Find({
            param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LoaTierDisplayTable' }, $true)
        $viewsAssign = if ($tableFn) {
            $tableFn.Body.Find({
                param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and
                $n.Left -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $n.Left.VariablePath.UserPath -eq 'views' }, $true)
        }
        if (-not $viewsAssign) { $script:unresolvedSliceArgs.Add('SummaryEngine.psm1 -- no $views table in Get-LoaTierDisplayTable') }
        foreach ($entry in @(if ($viewsAssign) { $viewsAssign.Right.FindAll({ param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true) })) {
            $script:viewCount++
            $tagsPair = @($entry.KeyValuePairs | Where-Object { $_.Item1.Extent.Text.Trim("'") -eq 'Tags' })
            $wholePair = @($entry.KeyValuePairs | Where-Object { $_.Item1.Extent.Text.Trim("'") -eq 'Whole' })
            $whole = if ($wholePair.Count -eq 1) { $wholePair[0].Item2.Extent.Text.Trim() } else { '' }
            if ($tagsPair.Count -ne 1 -or $whole -notin @('$true', '$false')) {
                $script:unresolvedSliceArgs.Add("SummaryEngine.psm1:$($entry.Extent.StartLineNumber) -- $($entry.Extent.Text)")
                continue
            }
            if ($whole -eq '$true') { continue }   # a whole-row read ($tagWholeRows), not a slice
            $arg = $tagsPair[0].Item2
            $literals = [System.Collections.Generic.List[string]]::new()
            $resolvable = $true
            foreach ($node in $arg.FindAll({ param($n) $true }, $true)) {
                if ($node.GetType() -notin $literalNodeTypes) { $resolvable = $false; break }
                if ($node -is [System.Management.Automation.Language.StringConstantExpressionAst]) {
                    $literals.Add($node.Value)
                }
            }
            if (-not $resolvable -or $literals.Count -eq 0) {
                $script:unresolvedSliceArgs.Add(
                    "SummaryEngine.psm1:$($arg.Extent.StartLineNumber) -- $($arg.Extent.Text)")
                continue
            }
            foreach ($t in $literals) { [void]$script:sliceTags.Add($t) }
        }

        # ---------------------------------------------------------------------------
        # 2. Tags whose scenario books the account's whole annual cost.
        # ---------------------------------------------------------------------------
        # A read counts only when nothing reshapes the figure on the way into the
        # assignment: 020's netted arm ([math]::Max(0, AnnualCost - MDO P1)) and 025's
        # (MonthlyCost - Plan 2) * 12 are partial figures and must not be flagged.
        # The SAME walk is applied to a carrier variable's own references -- a bare name
        # scan marked 010's netted MDO arm as a whole-cost booking (010:845 reads the
        # carrier $userAnnualCost inside a subtraction), the exact shape this excludes.
        function Test-UnreshapedRead {
            param(
                [System.Management.Automation.Language.Ast]$Ast,
                [scriptblock]$IsRead
            )
            foreach ($read in $Ast.FindAll($IsRead, $true)) {
                $node = $read
                $reshaped = $false
                while ($null -ne $node -and -not [object]::ReferenceEquals($node, $Ast)) {
                    if (-not [object]::ReferenceEquals($node, $read) -and (
                            $node -is [System.Management.Automation.Language.BinaryExpressionAst] -or
                            $node -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -or
                            $node -is [System.Management.Automation.Language.CommandAst])) { $reshaped = $true; break }
                    $node = $node.Parent
                }
                if (-not $reshaped) { return $true }
            }
            return $false
        }

        # Does this scenario assign the account's WHOLE annual cost into a rec's Savings?
        # Flow-INsensitive on purpose: a variable that ever carries the bare figure is
        # treated as carrying it, so a later re-zeroing cannot hide a booking. 135 needs
        # the transitive closure ($ctx.AnnualCost -> $reclaimSavings -> $dormantSavings135).
        # $ctxNames grows the same way, so an aliased context ($c = $ctx) cannot hide the
        # read behind another variable name.
        function Test-ScenarioBooksFullCost {
            param([System.Management.Automation.Language.Ast]$Ast)

            $assignments = @($Ast.FindAll({
                param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))

            $ctxNames = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            [void]$ctxNames.Add('ctx')
            $carriers = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $booksFullCost = $false
            do {
                $changed = $false
                $isAnnualCostRead = {
                    param($n)
                    $n -is [System.Management.Automation.Language.MemberExpressionAst] -and
                    $n.Expression -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $ctxNames.Contains($n.Expression.VariablePath.UserPath) -and
                    $n.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                    $n.Member.Value -eq 'AnnualCost'
                }
                $isCarrierRead = {
                    param($n)
                    $n -is [System.Management.Automation.Language.VariableExpressionAst] -and
                    $carriers.Contains($n.VariablePath.UserPath)
                }
                foreach ($a in $assignments) {
                    if ($a.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
                        $rhs = $a.Right
                        while ($rhs -is [System.Management.Automation.Language.PipelineAst] -or
                               $rhs -is [System.Management.Automation.Language.CommandExpressionAst] -or
                               $rhs -is [System.Management.Automation.Language.ParenExpressionAst]) {
                            $rhs = if ($rhs -is [System.Management.Automation.Language.PipelineAst]) {
                                if ($rhs.PipelineElements.Count -eq 1) { $rhs.PipelineElements[0] } else { $null }
                            } elseif ($rhs -is [System.Management.Automation.Language.ParenExpressionAst]) {
                                $rhs.Pipeline
                            } else { $rhs.Expression }
                        }
                        if ($rhs -is [System.Management.Automation.Language.VariableExpressionAst] -and
                            $ctxNames.Contains($rhs.VariablePath.UserPath)) {
                            if ($ctxNames.Add($a.Left.VariablePath.UserPath)) { $changed = $true }
                        }
                    }

                    $carries = (Test-UnreshapedRead -Ast $a.Right -IsRead $isAnnualCostRead) -or
                               (Test-UnreshapedRead -Ast $a.Right -IsRead $isCarrierRead)
                    if (-not $carries) { continue }
                    if ($a.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
                        if ($carriers.Add($a.Left.VariablePath.UserPath)) { $changed = $true }
                    } elseif ($a.Left -is [System.Management.Automation.Language.MemberExpressionAst] -and
                              $a.Left.Member.Value -eq 'Savings') { $booksFullCost = $true }
                }
            } while ($changed)
            return $booksFullCost
        }

        $script:fullCostTags = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        $script:fullCostFiles = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)

        foreach ($file in Get-ChildItem (Join-Path $script:repoRoot 'scenarios\*.ps1')) {
            $ast = Get-LoaParsedAst $file.FullName
            if (-not (Test-ScenarioBooksFullCost -Ast $ast)) { continue }

            [void]$script:fullCostFiles.Add($file.Name)
            # Attribute to every tag the file can emit -- the definition's own Tag key and
            # every literal $rec.Tag assignment. Coarser than per-arm, and deliberately so:
            # over-flagging asks for a reviewed exception, under-flagging hides a real case.
            foreach ($hashtable in $ast.FindAll({
                param($n) $n -is [System.Management.Automation.Language.HashtableAst] }, $true)) {
                foreach ($pair in $hashtable.KeyValuePairs) {
                    if ($pair.Item1.Extent.Text.Trim("'") -ne 'Tag') { continue }
                    if ($pair.Item2.Extent.Text.Trim() -match "^'([A-Z0-9_]+)'") {
                        [void]$script:fullCostTags.Add($Matches[1])
                    }
                }
            }
            foreach ($a in $ast.FindAll({
                param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true)) {
                if ($a.Left -isnot [System.Management.Automation.Language.MemberExpressionAst]) { continue }
                if ($a.Left.Member.Value -ne 'Tag') { continue }
                if ($a.Right.Extent.Text.Trim() -match "^'([A-Z0-9_]+)'$") {
                    [void]$script:fullCostTags.Add($Matches[1])
                }
            }
        }

        # ---------------------------------------------------------------------------
        # 3. The reviewed exceptions.
        # ---------------------------------------------------------------------------
        # A tag here is read through a slice AND books the whole licence, so it needs a
        # reason the slice cannot be one of two full-cost figures on one row. The reason
        # must be an argument something else already enforces -- not a reading of the
        # scenario, which is what made the first draft of this list wrong.
        #
        # EMPTY since 2026-11-09: the only full-cost tag ever read through a slice was
        # SHARED_MAILBOX (the Tier 1 shared-mailbox row's slice minus the swap view). That row is
        # a partition row now -- it books the whole rows of the Shared Mailbox primaries at Tier 1
        # and reads no slice; the swap view's own slice computation, unread since then, is removed
        # (cubic on PR #402) and the index-call count above keeps it out -- so the exception it needed (the same-seat matrix guard,
        # Scenarios.Tests.ps1 $ssmAllow, which keeps a booked SHARED_MAILBOX removal from
        # co-firing with a second booked card) is no longer load-bearing here. The four slices
        # still read are the License Arbitrage tags, which book a delta, never the account.
        $script:reviewedExceptions = @()
    }

    It 'resolves every slice read statically: one $tagSlice call site, reading the $views table, every Tags value a literal array' {
        # Loud blindness: a read this guard cannot see is a call site it does not cover, and
        # silently covering fewer call sites is how the guard would rot.
        $script:unresolvedSliceArgs | Should -BeNullOrEmpty -Because (
            'the one slice call must read $v.Tags from the literal $views table of Get-LoaTierDisplayTable, ' +
            'and every view must carry a literal Tags array and a $true/$false Whole. Rewrite the table, or teach the resolver the new form.')
    }

    It 'derives both lists from source at their known sizes' {
        # Exact counts, not floors: a derivation that silently narrowed would still satisfy
        # a "greater than" bar while covering less than it did yesterday.
        $script:sliceCallCount | Should -Be 1 -Because 'the one & $tagSlice call site in Get-LoaTierDisplayTable (the views loop); the 26 $tagSliceSavings rows became partition rows or views on 2026-11-09'
        $script:viewCount | Should -Be 5 -Because 'the four License Arbitrage views and the Frontline rescue alternative (a whole-row read, not a slice)'
        $script:sliceTags.Count | Should -Be 4 -Because 'the distinct tags the slice views read: E1_TO_BASIC, E3_TO_E1, E3_TO_BP, APPS_ARBITRAGE'
        $script:fullCostFiles.Count | Should -Be 7 -Because 'the scenarios that assign $ctx.AnnualCost into a rec Savings'
        # RE-PINNED 2026-11-22 (owner ruling of 2026-11-21, the guest-typed room): 125-GuestReview, one of the seven files, gained the Savings-0 Tier-2 tag
        # GUEST_ROOM_REVIEW, so the tags those files can emit went from 19 to 20. That card books nothing, and no slice view reads it (the anchor below).
        $script:fullCostTags.Count | Should -Be 20 -Because 'the tags those scenarios can emit (19 before 125 gained GUEST_ROOM_REVIEW)'
        $script:fullCostTags | Should -Contain 'GUEST_ROOM_REVIEW' -Because 'the twentieth tag is 125''s guest-typed room card, not some other new tag'
        $script:sliceTags | Should -Not -Contain 'GUEST_ROOM_REVIEW'

        # Named anchors, so a derivation that returned the right COUNT of wrong things fails.
        $script:sliceTags | Should -Contain 'E1_TO_BASIC'
        $script:fullCostTags | Should -Contain 'NEVER_SIGNED_IN'
        $script:fullCostTags | Should -Contain 'FORWARDING_MAILBOX' -Because (
            '135 books $ctx.AnnualCost on an external forward while $ssmRemovalTags omits it -- ' +
            'this tag is why the danger list is derived here instead of borrowed')
        $script:fullCostTags | Should -Not -Contain 'CALLING_PLAN_SHELFWARE' -Because (
            '105 books the calling plan SKU, not the account -- a delta booking is not this risk')
        $script:fullCostTags | Should -Not -Contain 'NON_HUMAN_PREMIUM' -Because (
            '025 books (MonthlyCost - Exchange Online Plan 2) * 12, not the whole account')
    }

    It 'tells a whole-cost booking from a netted one, through a carrier variable' {
        # The walk is applied to a CARRIER's own references, not just to $ctx.AnnualCost.
        # Without that, 010's netted MDO arm reads as a whole-cost booking because it
        # mentions the carrier inside a subtraction. Each case is the real shape it names.
        $parse = {
            param($Source)
            $t = $null; $e = $null
            $ast = [System.Management.Automation.Language.Parser]::ParseInput($Source, [ref]$t, [ref]$e)
            if ($e.Count -gt 0) { throw "fixture does not parse: $($e[0].Message)" }
            Test-ScenarioBooksFullCost -Ast $ast
        }

        # NETTED ONLY (010:26 seeds the carrier, 010:845 nets it) -- not a whole-cost booking.
        & $parse '$userAnnualCost = $ctx.AnnualCost
                  $rec.Text = "costs $userAnnualCost"
                  $rec.Savings = [math]::Max([decimal]0, $userAnnualCost - $mdoP1Annual)' |
            Should -BeFalse -Because 'a carrier read inside a subtraction is a partial figure'

        # BARE through the same carrier (135's shape) -- a whole-cost booking.
        & $parse '$reclaimSavings = $ctx.AnnualCost
                  $rec.Savings = $reclaimSavings' |
            Should -BeTrue -Because 'the carrier reaches Savings unreshaped'

        # An ALIASED context cannot hide the read behind another name.
        & $parse '$c = $ctx
                  $rec.Savings = $c.AnnualCost' |
            Should -BeTrue -Because '$c is the same context object'

        # A figure the account never supplied is not this risk.
        & $parse '$rec.Savings = [math]::Round(($ctx.MonthlyCost - $targetPrice) * 12, 2)' |
            Should -BeFalse -Because '025 and 130 book a delta, not the account'

        # ONE CASE PER RESHAPING NODE TYPE. The netted fixture above stacks a subtraction
        # inside a method call, so either term alone catches it and deleting one of them
        # left the suite green. Each of these isolates a single term.
        & $parse '$userAnnualCost = $ctx.AnnualCost
                  $rec.Savings = $userAnnualCost - $mdoP1Annual' |
            Should -BeFalse -Because 'a subtraction alone makes the figure partial'

        & $parse '$userAnnualCost = $ctx.AnnualCost
                  $rec.Savings = [decimal]::Subtract($userAnnualCost, $mdoP1Annual)' |
            Should -BeFalse -Because 'a method call alone makes the figure partial'

        & $parse '$userAnnualCost = $ctx.AnnualCost
                  $rec.Savings = Get-NettedFigure $userAnnualCost $mdoP1Annual' |
            Should -BeFalse -Because 'a command alone makes the figure partial'

        # The member name is a discriminator in its own right: without an UNRESHAPED
        # non-AnnualCost read, dropping it from the predicate changed no outcome at all.
        & $parse '$rec.Savings = $ctx.MonthlyCost' |
            Should -BeFalse -Because 'the monthly cost is not the figure this guard is about'

        # A parenthesised alias is still the same context object.
        & $parse '$c = ($ctx)
                  $rec.Savings = $c.AnnualCost' |
            Should -BeTrue -Because 'parentheses do not hide the alias'
    }

    It 'column 98 enters the module through one Get-LoaTagSliceIndex call, inside Get-LoaTierDisplayTable, and its members are read only by $tagSlice' {
        $script:tagSliceExtent | Should -Not -BeNullOrEmpty -Because 'the exclusion below is scoped to the $tagSlice scriptblock; without it every member read would count, so this cannot pass vacuously'
        $script:indexCallSites.Count | Should -Be 1 -Because "every index call is a column-98 reader: $($script:indexCallSites -join ', ')"
        $tableFn = $summaryAst.Find({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq 'Get-LoaTierDisplayTable' }, $true)
        @($tableFn.Body.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-LoaTagSliceIndex' }, $true)).Count | Should -Be 1 -Because 'the one call feeds $tagSlice'
        $script:indexMemberReads | Should -BeNullOrEmpty -Because "a SliceTotals / LegacyTagUsers read outside `$tagSlice is a slice consumer the derivation above does not cover (the swap view's dead SHARED_MAILBOX slice was one): $($script:indexMemberReads -join '; ')"
    }

    It 'reads no full-cost tag through a slice without a reviewed exception' {
        $risky = @($script:sliceTags | Where-Object { $script:fullCostTags.Contains($_) })
        $unreviewed = @($risky | Where-Object { $_ -notin $script:reviewedExceptions })
        $unreviewed | Should -BeNullOrEmpty -Because (
            'a tag whose scenario books the whole licence has a slice equal to the whole ' +
            'licence, so two such cards on one row make two display rows show the same ' +
            'euros. If a new slice view needs one, show what stops the pair ' +
            'forming and add it to $reviewedExceptions with that reason -- see issue #296.')
    }

    It 'keeps the reviewed-exception list honest in both directions' {
        # A stale exception is as bad as a missing one: it hides the next real case.
        # The count assertion is what stops this block asserting nothing at all when the
        # list is empty -- the loop alone would pass over zero entries -- and the SHARED_MAILBOX
        # check is why it is empty: nothing reads that slice since the partition rows.
        $script:reviewedExceptions.Count | Should -Be 0 -Because 'no slice view reads a full-cost tag since 2026-11-09; adding an exception is a review gate, not a formality'
        $script:sliceTags.Contains('SHARED_MAILBOX') | Should -BeFalse -Because 'the Shared Mailbox row is a partition row (whole rows of its Tier 1 primaries), so the exception it needed is retired, not stale'
        $script:fullCostTags.Contains('SHARED_MAILBOX') | Should -BeTrue -Because 'non-vacuity: 020 still books the whole licence, so the risk would be real if a slice of it were read again'
        foreach ($tag in $script:reviewedExceptions) {
            $script:sliceTags.Contains($tag) | Should -BeTrue -Because "$tag is listed as a reviewed slice exception but nothing reads its slice any more"
            $script:fullCostTags.Contains($tag) | Should -BeTrue -Because "$tag is listed as a reviewed slice exception but no longer books the whole licence"
        }
    }
}
