# The engine sorts by amount only. Keep the financial order mandatory,
# then canonicalize equal-value packages by their within-phase identity.
function Get-B1Package($Packages,$Phase,$AmountKey) {
    $previous=[decimal]::MaxValue
    foreach ($item in $Packages) {
        if ($item.$AmountKey -gt $previous) { throw 'Package amount order changed' }
        $previous=$item.$AmountKey
    }
    foreach ($item in ($Packages | Sort-Object -Property @{Expression=$AmountKey;Descending=$true},Action)) {
        [ordered]@{
            Phase=$Phase; Action=$item.Action; Amount=$item.$AmountKey; Count=$item.UserCount
            Tags=@($item.Tags | Sort-Object)
            Members=@(foreach ($member in $item.Users | Sort-Object UPN) {
                [ordered]@{ Position=$member.UPN; Savings=$member.SavingsEUR }
            })
        }
    }
}

function Set-B1Stamp($Seat,$Stamp) {
    $ctx=$Seat.Ctx
    $tenant=$Seat.Tenant
    if ($ctx.MissingDataSources.Count -or $ctx.MissingDataSourcesStr) { throw 'Cannot replace neutral seat markers' }
    if (($Stamp.MissingDataSources -join '; ') -cne $Stamp.MissingDataSourcesStr) { throw 'Marker fields disagree' }
    $keys=(Get-B1Stamp $ctx $tenant).psbase.Keys
    if ($Stamp.psbase.Count -ne $keys.Count) { throw 'Wrong stamp width' }
    foreach ($key in $keys) {
        if (!$Stamp.Contains($key)) { throw "Missing stamp $key" }
        if ($key -in 'CaDataLoaded','PimDataLoaded','AdminRolesLoaded','MdoCoverageChecked') {
            $tenant[$key]=$Stamp[$key]
        } elseif ($null -eq $Stamp[$key]) {
            $ctx.GetType().GetProperty($key).SetValue($ctx,$null)
        } else { $ctx.$key=$Stamp[$key] }
    }
    $actual=Get-B1Stamp $ctx $tenant
    foreach ($key in $keys) {
        if ((ConvertTo-Json -InputObject $actual[$key] -Compress) -cne (ConvertTo-Json -InputObject $Stamp[$key] -Compress)) {
            throw "Stamp transfer failed for $key"
        }
    }
}
