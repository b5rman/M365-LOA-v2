# Register items 22 and 34 added two columns at the end of the account export. The frozen trees
# do not write them. In the frozen fixtures no finding books a move to a named plan and no activation
# report is loaded, so both are blank on every row. Only these columns are declared: a value in one of
# them, another column or another place still differs.
$addedColumns='Booked Move Plans','Shared Computer Activation Evidence'
$addedAfter='Azure Virtual Desktop Evidence'

function Add-FrozenColumns($Rows) {
    foreach ($row in $Rows) {
        if (!$row.Contains($addedAfter)) { throw 'Expected a frozen account row' }
        foreach ($name in $addedColumns) {
            if ($row.Contains($name)) { throw "The frozen row already has $name" }
            $row[$name]=''
        }
    }
}

function Add-FrozenCsvColumns([string]$Text,[int]$Count) {
    $head="`"$addedAfter`","
    $cell=',Not set up,'
    if ($Text.Split($head,[StringSplitOptions]::None).Length -ne 2 -or
        $Text.Split($cell,[StringSplitOptions]::None).Length -ne ($Count+1)) { throw 'Unexpected frozen account CSV' }
    $Text.Replace($head,$head+(($addedColumns | ForEach-Object { "`"$_`"," }) -join '')).Replace($cell,"$cell,,")
}

# The internal workbook prints the columns last. The customer workbook hides them.
function Add-FrozenSheetColumns($Sheets) {
    $seen=0
    foreach ($sheet in $Sheets) {
        $cells=$sheet.Cells
        if (!$cells.Contains('DV1') -or $cells.DV1[0] -cne $addedAfter) { continue }
        $seen++
        foreach ($key in @($cells.psbase.Keys | Where-Object { $_ -cmatch '^DV\d+$' })) {
            $line=$key.Substring(2)
            $i=0
            foreach ($column in 'DW','DX') {
                if ($cells.Contains("$column$line")) { throw "Unexpected frozen cell $column$line" }
                $text=if ($line -eq '1') { $addedColumns[$i] } else { '' }
                $cells["$column$line"]=@($text,'',$null,'General',$text)
                $i++
            }
        }
    }
    if ($seen -ne 3) { throw "Expected three account sheets, found $seen" }
}
