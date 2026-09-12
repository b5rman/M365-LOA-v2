# SliceConsumerGuard.Tests.ps1 -- issue #296.
#
# Column 98 ('Savings Breakdown') holds RAW, pre-cap, pre-Tier-1-override per-tag figures.
# OutputWriter.psm1 says so itself: "an attribution hint for RemediationEngine/consumers,
# NOT a reconciling partition". That is deliberate and must not be "fixed" in the data.
#
# The risk this guard closes: SummaryEngine reads those slices for a small allow-list of
# display rows ($tagSliceSavings). A tag that books the account's WHOLE annual cost has a
# slice equal to the whole licence, so when two such cards land on one row the row total
# takes the MAX while the two slices each still read the full amount -- and two display
# rows then show the same euros. Observed on run 20260912_092004: 3 seats where two
# full-cost removals co-fired and the slices summed to exactly 2x the licence. Nothing
# reported those tags, so no figure was wrong -- but nothing prevented it either.
#
# BOTH lists are DERIVED FROM SOURCE by AST, never typed here, so they cannot drift:
#   * the slice-read tags come from the real `& $tagSliceSavings @(...)` call sites;
#   * the full-cost tags come from scenarios that actually assign $ctx.AnnualCost into a
#     rec's Savings -- NOT from the same-seat matrix guard's $ssmRemovalTags, which is a
#     claim-class taxonomy and omits FORWARDING_MAILBOX even though 135 books full cost.
#
# Where the derivation cannot read an argument statically it FAILS rather than skipping:
# a guard that silently sees fewer call sites is the failure mode this file exists to stop.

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
        # 1. Tags read through a slice, from the real call sites.
        # ---------------------------------------------------------------------------
        $summaryAst = Get-LoaParsedAst (Join-Path $script:repoRoot 'modules\SummaryEngine.psm1')

        $sliceCalls = @($summaryAst.FindAll({
            param($n)
            $n -is [System.Management.Automation.Language.CommandAst] -and
            $n.CommandElements.Count -ge 2 -and
            $n.CommandElements[0] -is [System.Management.Automation.Language.VariableExpressionAst] -and
            $n.CommandElements[0].VariablePath.UserPath -eq 'tagSliceSavings'
        }, $true))

        # An argument is statically resolvable only when EVERY node inside it is part of a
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
        $script:unresolvedSliceArgs = [System.Collections.Generic.List[string]]::new()
        $script:sliceTags = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)

        foreach ($call in $sliceCalls) {
            foreach ($arg in $call.CommandElements[1..($call.CommandElements.Count - 1)]) {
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
        }

        # ---------------------------------------------------------------------------
        # 2. Tags whose scenario books the account's whole annual cost.
        # ---------------------------------------------------------------------------
        # A $ctx.AnnualCost read counts only when nothing reshapes it on the way into the
        # assignment: 020's netted arm ([math]::Max(0, AnnualCost - MDO P1)) and 025's
        # (MonthlyCost - Plan 2) * 12 are partial figures and must not be flagged.
        function Test-BareAnnualCostExpression {
            param([System.Management.Automation.Language.Ast]$Ast)
            $reads = $Ast.FindAll({
                param($n)
                $n -is [System.Management.Automation.Language.MemberExpressionAst] -and
                $n.Expression -is [System.Management.Automation.Language.VariableExpressionAst] -and
                $n.Expression.VariablePath.UserPath -eq 'ctx' -and
                $n.Member -is [System.Management.Automation.Language.StringConstantExpressionAst] -and
                $n.Member.Value -eq 'AnnualCost'
            }, $true)
            foreach ($read in $reads) {
                $parent = $read.Parent
                $reshaped = $false
                while ($null -ne $parent -and $parent -ne $Ast) {
                    if ($parent -is [System.Management.Automation.Language.BinaryExpressionAst] -or
                        $parent -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -or
                        $parent -is [System.Management.Automation.Language.CommandAst]) { $reshaped = $true; break }
                    $parent = $parent.Parent
                }
                if (-not $reshaped) { return $true }
            }
            return $false
        }

        $script:fullCostTags = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
        $script:fullCostFiles = [System.Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)

        foreach ($file in Get-ChildItem (Join-Path $script:repoRoot 'scenarios\*.ps1')) {
            $ast = Get-LoaParsedAst $file.FullName
            $assignments = @($ast.FindAll({
                param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true))

            # Flow-INsensitive on purpose: a variable that ever carries the bare figure is
            # treated as carrying it, so a later re-zeroing cannot hide a booking. 135 needs
            # the transitive closure ($ctx.AnnualCost -> $reclaimSavings -> $dormantSavings135).
            $carriers = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $booksFullCost = $false
            do {
                $changed = $false
                foreach ($a in $assignments) {
                    $carries = Test-BareAnnualCostExpression -Ast $a.Right
                    if (-not $carries) {
                        foreach ($v in $a.Right.FindAll({
                            param($n) $n -is [System.Management.Automation.Language.VariableExpressionAst] }, $true)) {
                            if ($carriers.Contains($v.VariablePath.UserPath)) { $carries = $true; break }
                        }
                    }
                    if (-not $carries) { continue }
                    if ($a.Left -is [System.Management.Automation.Language.VariableExpressionAst]) {
                        if ($carriers.Add($a.Left.VariablePath.UserPath)) { $changed = $true }
                    } elseif ($a.Left -is [System.Management.Automation.Language.MemberExpressionAst] -and
                              $a.Left.Member.Value -eq 'Savings') { $booksFullCost = $true }
                }
            } while ($changed)
            if (-not $booksFullCost) { continue }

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
            foreach ($a in $assignments) {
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
        #   SHARED_MAILBOX -- the same-seat matrix guard (Scenarios.Tests.ps1, $ssmAllow)
        #     fails the suite when a booked removal claim co-fires with any other booked
        #     card outside its allow-list, and no SHARED_MAILBOX pair is on that list. So
        #     across the grid that guard sweeps, this tag never shares a row with a second
        #     booked card at all, let alone a second full-cost one. That evidence is
        #     grid-bounded, exactly like the rest of the suite's co-fire claims.
        $script:reviewedExceptions = @('SHARED_MAILBOX')
    }

    It 'resolves every $tagSliceSavings argument statically' {
        # Loud blindness: an argument this guard cannot read is a call site it does not
        # cover, and silently covering fewer call sites is how the guard would rot.
        $script:unresolvedSliceArgs | Should -BeNullOrEmpty -Because (
            'every slice call site must pass a literal string array so this guard can see ' +
            'which tags are read. Rewrite the call, or teach the resolver the new form.')
    }

    It 'derives both lists from source at their known sizes' {
        # Exact counts, not floors: a derivation that silently narrowed would still satisfy
        # a "greater than" bar while covering less than it did yesterday.
        $script:sliceCallCount | Should -Be 26 -Because 'the & $tagSliceSavings call sites in SummaryEngine.psm1'
        $script:sliceTags.Count | Should -Be 23 -Because 'the distinct tags those call sites read'
        $script:fullCostFiles.Count | Should -Be 7 -Because 'the scenarios that assign $ctx.AnnualCost into a rec Savings'
        $script:fullCostTags.Count | Should -Be 19 -Because 'the tags those scenarios can emit'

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

    It 'reads no full-cost tag through a slice without a reviewed exception' {
        $risky = @($script:sliceTags | Where-Object { $script:fullCostTags.Contains($_) })
        $unreviewed = @($risky | Where-Object { $_ -notin $script:reviewedExceptions })
        $unreviewed | Should -BeNullOrEmpty -Because (
            'a tag whose scenario books the whole licence has a slice equal to the whole ' +
            'licence, so two such cards on one row make two display rows show the same ' +
            'euros. If a new $tagSliceSavings row needs one, show what stops the pair ' +
            'forming and add it to $reviewedExceptions with that reason -- see issue #296.')
    }

    It 'keeps the reviewed-exception list honest in both directions' {
        # A stale exception is as bad as a missing one: it hides the next real case.
        foreach ($tag in $script:reviewedExceptions) {
            $script:sliceTags.Contains($tag) | Should -BeTrue -Because "$tag is listed as a reviewed slice exception but nothing reads its slice any more"
            $script:fullCostTags.Contains($tag) | Should -BeTrue -Because "$tag is listed as a reviewed slice exception but no longer books the whole licence"
        }
    }
}
