# Register item 48 renamed one row of the executive summary: the row counts any
# account with SharePoint Plan 2 and unmeasured or no activity, not only E3 and E5.
# The frozen trees print the old label. Only that label is declared, on exactly one
# row: its count, its place and every other row stay under comparison.
$summaryLabelOld='SharePoint Underutilization (E3/E5 zero SP)'
$summaryLabelNew='SharePoint Underutilization (SharePoint Plan 2, activity zero or unknown)'

function Set-FrozenSummaryLabel($Record) {
    $rows=@($Record.Summary | Where-Object { $_.Category -ceq $summaryLabelOld })
    if ($rows.Count -ne 1 -or $rows[0].Tier -cne 'Product') { throw "Expected one frozen SharePoint summary row, found $($rows.Count)" }
    $rows[0].Category=$summaryLabelNew
}
