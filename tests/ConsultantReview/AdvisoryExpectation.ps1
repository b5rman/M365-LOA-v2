# Expected renderer for the eight synthetic seats. The untouched Frozen and
# Repeat arms run first. Only the additional disposable reference gets these
# literal substitutions. Its own writers produce Excel line breaks, document
# paragraphs, proof hashes and package copies. No candidate file is imported.
function Get-ReviewFixtureSubtitleMap {
    @{
        'SharePoint Underutilization' = @('E3/E5 user, zero SharePoint activity', 'SharePoint activity zero or unknown')
        'Licensing Compliance' = @('Missing CA/MDO entitlement', 'Possible licensing gap')
        'Unlicensed CA Scope' = @('In CA scope with no license', 'No license assigned')
        'Shared Mailbox Gap' = @('Unlicensed mailbox in policy scope', 'No license assigned to mailbox')
    }
}

function Set-ReviewFixtureAdvice([string]$Tree) {
    $heatmap = [ordered]@{
        'Review the gap -- closing it may require an added entitlement, or the account may be a candidate for exclusion from policy scope' = 'Consider how to meet any outstanding licensing requirements without reducing protection'
        'Unlicensed shared mailbox targeted by Conditional Access or Defender for Office 365 policies. Either assign the required entitlement (Entra P1, MDO P1) or exclude the mailbox from policy scope.' = 'This shared mailbox has no assigned license. If Conditional Access, Defender for Office 365 or Privileged Identity Management applies, consider adding any missing coverage while preserving existing protections.'
        'Device-managed account holding only device-class licenses (e.g. per-device Intune, Defender for Endpoint). The device itself is enrolled (phone, tablet, kiosk, or shared device); the account authenticates via the enrolled device rather than as an interactive user. Typical path is to exclude it from CA/MDO policy scope after an administrator has reviewed its security requirements. If it stays in scope it needs a license for each kind of policy that applies: Entra ID P1 for Conditional Access (Entra ID P2 where a policy is risk-based) and, for an account with a mailbox, MDO P1 for Defender for Office 365 policies other than built-in protection. A plan that includes the same entitlement also qualifies.' = 'Only device licenses are assigned. If the device has been retired, consider releasing unused licenses. Otherwise, consider closing any licensing gaps while keeping the device protected.'
        'E3/E5 user with no SharePoint activity in the reporting period. Verify whether the SharePoint entitlement is actually required for this user.' = 'If SharePoint Plan 2 features are unnecessary, consider a smaller plan that covers the other services in use.'
        'User is targeted by security policies but lacks the required license entitlement. Either add the entitlement or exclude the user from the policies.' = 'A license required by a security policy may be missing. Consider closing any confirmed gap while keeping existing protections in place.'
        'Account has no licence and is in Conditional Access scope. Buying Entra ID P1 for a license-less account is rarely realistic -- exclude it from the policies, or license the account first.' = 'No license is assigned. If Conditional Access applies, consider how to meet its licensing requirements while preserving sign-in protection.'
    }
    $path = "$Tree/postprocess/M365-Heatmap.ps1"
    $source = [IO.File]::ReadAllText($path)
    foreach ($item in (Get-ReviewFixtureSubtitleMap).GetEnumerator()) {
        # The mailbox description occurs in the static and automatic tile maps.
        $copies = if ($item.Key -ceq 'Shared Mailbox Gap') { 2 } else { 1 }
        $old, $new = $item.Value
        if ($source.Split($old,[StringSplitOptions]::None).Count -ne (1 + $copies)) { throw 'Unexpected frozen tile count' }
        $source = $source.Replace($old,$new)
    }
    foreach ($pair in $heatmap.GetEnumerator()) {
        if ($source.Split($pair.Key,[StringSplitOptions]::None).Count -ne 2) { throw 'Expected one frozen heatmap description' }
        $source = $source.Replace($pair.Key,$pair.Value)
    }
    [IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($true))

    $remediation = [ordered]@{
        "Title = 'Review guest licenses'" = "Title = 'Review guest licenses with the sponsor'"
        'Ask the sponsor which services the guest still needs.' = 'Consider replacing or releasing a guest license only if the sponsor confirms required services can continue. Keep coverage until any hold and retention requirements are clear.'
        'Conditional Access applies without detected Microsoft Entra ID P1 coverage. Preserve sign-in protection during review.' = 'Consider Microsoft Entra ID P1 where Conditional Access applies and coverage is missing. Keep sign-in protection in place.'
        "Title = 'Review accounts without a sign-in record'" = "Title = 'Review license release for accounts without a sign-in record'"
        'The audit found no interactive sign-in record. Missing history alone cannot rule out planned use.' = 'No interactive sign-in was recorded. Missing history alone cannot rule out planned use. If the planned start was cancelled and no service depends on the account, consider releasing the license.'
    }
    $path = "$Tree/modules/RemediationText.psm1"
    $source = [IO.File]::ReadAllText($path)
    foreach ($pair in $remediation.GetEnumerator()) {
        if ($source.Split($pair.Key,[StringSplitOptions]::None).Count -ne 2) { throw "Expected one frozen lead or title for $($pair.Key)" }
        $source = $source.Replace($pair.Key,$pair.Value)
    }
    [IO.File]::WriteAllText($path,$source)
    $path = "$Tree/modules/AssessmentText.psm1"
    $source = [IO.File]::ReadAllText($path)
    $anchor = '        $Row.''Assessment Details'' = $copy.Details'
    if ($source.Split($anchor,[StringSplitOptions]::None).Count -ne 2) { throw 'Expected a single assignment of frozen details' }
    $display = @'
        if ($Row.'Assessment Summary'.Contains('The guest sponsor can assess continued access, mailbox and Power Platform needs.')) {
            $guest = @($Recommendations | Where-Object Tag -CEQ 'GUEST_REVIEW')
            if ($guest.Count -ne 1 -or $guest[0].Tier -ne 1 -or $guest[0].Savings -ne 145.20d -or $Context.IsLitigationHold -or $guest[0].Metadata.RemediationIneligible) {
                throw 'Expected one eligible synthetic guest recovery'
            }
        }
        $Row.'Assessment Summary' = $Row.'Assessment Summary'.
            Replace('The guest sponsor can assess continued access, mailbox and Power Platform needs.', 'Consider reassigning the license if the guest sponsor confirms required services can continue, including mailbox and Power Platform access.').
            Replace('The audit found 2 Conditional Access policies without detected Entra ID P1 coverage.', 'The audit found 2 Conditional Access policies without detected Entra ID P1 coverage. Consider adding any missing license coverage while keeping protection in place.').
            Replace('Review advanced Purview needs alongside other E5 entitlements.', 'No configuration was found for the Purview controls assessed. Consider whether planned protections or other E5 features justify keeping the plan.').
            Replace('The estimated cost is provisional.', 'The estimated cost is provisional. The policy owner can confirm scope while keeping protection in place.')
        $Row.'Assessment Details' = $Row.'Assessment Details'.
            Replace('External/guest user holding a paid license (', 'Estimated license value for this guest (').
            Replace('Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action.', 'Consider how to close the licensing gap while maintaining protection.').
            Replace('The estimated cost is provisional.', 'The estimated cost is provisional. The policy owner can confirm scope while keeping protection in place.')
'@
    [IO.File]::WriteAllText($path,$source.Replace($anchor,($anchor+[Environment]::NewLine+$display)))

    # The right-sizing view of the plan page explains seven more reasons a plan is kept. Page text only:
    # each line follows the frozen line of the key it is listed under.
    $labels = [ordered]@{
        TEAMS_ADDON_DEPENDENCY = @(
            "    'RECENT_COPILOT_USE': 'recent Copilot use is recorded or cannot be ruled out, and the usage figures this view reads do not include it',"
        )
        VDI_OR_CLOUD_PC = @(
            "    'CLOUD_PC_PLAN': 'for the Windows 365 Cloud PC this account holds, this view considers no plan below Microsoft 365 E3',"
            "    'CLOUD_PC_E3_NOT_BOOKED': 'this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC',"
            "    'CLOUD_PC_E3_UNKNOWN': 'this export has no column with the amount booked per finding, so this view cannot read what a Frontline Right-Sizing finding booked for this account, which holds a Windows 365 Cloud PC',"
        )
        FRONTLINE_HELD = @(
            "    'F3_TO_F1_HELD': 'the finding that proposes Microsoft 365 F1 for this account is held for review, so F1 is not offered as the target',"
            "    'F3_TO_F1_NOT_PROPOSED': 'the assessment books no move to Microsoft 365 F1 for this account, so F1 is not offered as the target',"
            "    'F3_TO_F1_UNKNOWN': 'this export does not show whether the assessment proposes Microsoft 365 F1 for this account, so F1 is not offered as the target',"
        )
    }
    $path = "$Tree/postprocess/M365-RemediationPlan.ps1"
    $source = [IO.File]::ReadAllText($path)
    foreach ($pair in $labels.GetEnumerator()) {
        $hits = [regex]::Matches($source, "(?m)^    '$($pair.Key)': '[^\r\n]*',(\r?\n)")
        if ($hits.Count -ne 1) { throw "Expected one frozen plan label for $($pair.Key)" }
        $eol = $hits[0].Groups[1].Value
        $source = $source.Insert($hits[0].Index + $hits[0].Length, (($pair.Value -join $eol) + $eol))
    }
    [IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($true))

    # Register item 59: the assessment dashboard's account popup ends an account's findings with one sentence where two or more
    # of them booked a saving, and the Savings view of the workbook gains a fourth note. The dashboard's rows carry that number
    # (SavingFindings, the pairs of the row's own 'Savings Breakdown'). Page and sheet text and that one field only: no row,
    # card, amount or plan field is touched, and the remediation plan is not changed. Each frozen line is declared once and
    # must stand exactly once in the frozen file.
    $overlap = [ordered]@{
        'postprocess/M365-Heatmap.ps1' = @(
            @{ Old = 'function formatAccountAssessment(u) {'
               New = @(
                '// Register item 59 (owner, 2027-01-02): each finding of an account states its own saving, so the findings of ONE account can add up to'
                '// more than the account''s figure. Said only where that can happen: two or more findings that BOOKED a saving (u.SavingFindings, the'
                '// count of the row''s ''Savings Breakdown'' pairs; decision 102) and a saving on the account. A finding without an amount does not count.'
                '// The remediation plan''s popup shows no account total and does not say it (decision 107).'
                'function accountOverlapNote(findingCount, savings) {'
                '  if (!(Number(findingCount) >= 2) || !(Number(savings) > 0)) return '''';'
                '  return ''<p class="text-muted" style="margin-top:8px;font-size:12px">Savings of these findings can overlap. The account total counts each license once.</p>'';'
                '}'
                ''
                'function formatAccountAssessment(u) {') }
            @{ Old = '${formatAssessmentField(formatAccountAssessment(u))}`;'
               New = @('${formatAssessmentField(formatAccountAssessment(u))}${accountOverlapNote(u.SavingFindings, u.Savings)}`;') }
            # The frozen writer lists a pair only for a finding that booked above zero, so counting the pairs is the same number.
            @{ Old = '        RawTags  = $rawTagArr'
               New = @('        RawTags  = $rawTagArr',
                       '        SavingFindings = if ($r.PSObject.Properties[''Savings Breakdown'']) { @("$($r.''Savings Breakdown'')" -split '';'' | Where-Object { $_ -match ''='' }).Count } else { $null }') }
            @{ Old = 'Category, Tier, Primary, Tags, RawTags, Licenses,'
               New = @('Category, Tier, Primary, Tags, RawTags, SavingFindings, Licenses,') }
        )
        'postprocess/M365-SummaryXLS.ps1' = @(
            @{ Old = "        'Compliance costs are separate. Annual estimates above are rounded for display.')) {"
               New = @("        'Compliance costs are separate. Annual estimates above are rounded for display.',",
                       "        'Savings of the findings on one account can overlap. The account total counts each license once.')) {") }
        )
    }
    foreach ($file in $overlap.GetEnumerator()) {
        $path = "$Tree/$($file.Key)"
        $source = [IO.File]::ReadAllText($path)
        $eol = if ($source.Contains("`r`n")) { "`r`n" } else { "`n" }
        foreach ($edit in $file.Value) {
            if ($source.Split($edit.Old,[StringSplitOptions]::None).Count -ne 2) { throw "Expected one frozen line for the overlap sentence in $($file.Key): $($edit.Old)" }
            $source = $source.Replace($edit.Old, ($edit.New -join $eol))
        }
        [IO.File]::WriteAllText($path,$source,[Text.UTF8Encoding]::new($true))
    }

    # Register item 48 renamed one executive summary row. The label alone moves; its count and place are compared.
    . "$PSScriptRoot/../B1Parity/SummaryLabel.ps1"
    $path = "$Tree/modules/SummaryEngine.psm1"
    $source = [IO.File]::ReadAllText($path)
    if ($source.Split($summaryLabelOld,[StringSplitOptions]::None).Count -ne 2) { throw 'Expected one frozen summary label' }
    [IO.File]::WriteAllText($path,$source.Replace($summaryLabelOld,$summaryLabelNew))
}

# Predict only approved subtitles. Do not edit the reference objects.
function Get-ReviewExpectedTiles($Tiles) {
    $subtitles = Get-ReviewFixtureSubtitleMap
    foreach ($tile in $Tiles) {
        $copy = @{} + $tile
        if ($tile.base -cin $subtitles.Keys) {
            $old, $new = $subtitles[$tile.base]
            if ($tile.desc -cne $old) { throw 'Unexpected frozen tile subtitle' }
            $copy.desc = $new
        }
        $copy
    }
}

# R0 captures the source plan and both renderings, not the notice matrix's private ledger.
function Assert-ReviewR0Advice($Frozen,$Display) {
    $textOnly = '^/(?:Phases/\d+/Packages|ComplianceLane)/\d+/(?:Display/(?:Lead|Title)|Users/\d+/Assessment(?:Summary|Details))$'
    foreach ($mode in 'Plan','Live','Reproduce') {
        if ($mode -eq 'Plan') {
            $before = $Frozen.Plan
            $after = $Display.Plan
        } else {
            $before = $Frozen[$mode].'RemediationPlan.REMPLAN'
            $after = $Display[$mode].'RemediationPlan.REMPLAN'
            $tiles = @(Get-ReviewExpectedTiles $Frozen[$mode].'OptimizationHeatmap.TILES')
            $actual = $Display[$mode].'OptimizationHeatmap.TILES'
            if (!$tiles.Count -or !$actual.Count) { throw "Missing $mode tiles" }
            $drift = @(Compare-LoaReviewEvidence @{Tiles=$tiles} @{Tiles=$actual})
            if ($drift.Count) { throw "Display prediction changed a protected field in $mode $($drift[0])" }
        }
        if (!$before.TargetLicense.Users.Count -or !$before.Totals -or !$before.Phases.Count) { throw "Missing $mode controls" }
        # Compare whole plans, including ordered membership, amounts and per-account targets.
        foreach ($path in (Compare-LoaReviewEvidence $before $after)) {
            if ($path -cnotmatch $textOnly) { throw "Display prediction changed a protected field in $mode $path" }
        }
    }
}

# Require the frozen and display-only arms to agree on every card, booking,
# decision and control. The candidate must then match the full rendered proof.
function Assert-ReviewFixtureAdvice($Frozen,$Display) {
    function Select-ReviewControls($Record) {
        $proof = @(foreach ($r in $Record.Ledger.Proof) {
            $entry = @{} + $r
            $entry.Remove('RowHash')
            $entry
        })
        @{Cards=$Record.Cards; Findings=$Record.Findings; Rules=$Record.Rules; Dispositions=$Record.Dispositions
          Held=$Record.Held; Counts=$Record.Counts; Public=$Record.Public; Proof=$proof
          Targets=$Record.Rendered.'RemediationPlan.REMPLAN'.TargetLicense
          Totals=$Record.Rendered.'RemediationPlan.REMPLAN'.Totals; Tiles=$Record.Rendered.'OptimizationHeatmap.TILES'}
    }
    $expected = Select-ReviewControls $Frozen
    $expected.Tiles = @(Get-ReviewExpectedTiles $expected.Tiles)
    $delta = @(Compare-LoaReviewEvidence $expected (Select-ReviewControls $Display))
    if ($delta.Count) { throw "Display fixture changed a protected field $($delta[0])" }
    if ($Frozen.Ledger.SourceDigest -ceq $Display.Ledger.SourceDigest) { throw 'Missing display prediction' }
}
