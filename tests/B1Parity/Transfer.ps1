function Assert-B1Origin($Expected,$Actual,$Calls) {
    if (!$Actual -or $Actual -ne $Expected) { throw 'Unexpected mapper origin' }
    if ($Calls -ne 1) { throw 'Unexpected mapper invocation count' }
}

# The wire carries values, never executable type names. Restore only types seen in
# the trusted, local collector output and compare the reconstruction before mapping.
function Restore-B1Value($Source,$Wire) {
    if ($null -eq $Source) {
        if ($null -ne $Wire) { throw 'Null became populated' }
        return $null
    }
    $type=$Source.GetType()
    if ($Source -is [Collections.IDictionary]) {
        if ($Wire -isnot [Collections.IDictionary]) { throw 'Expected a dictionary' }
        if ($Source.psbase.Count -ne $Wire.psbase.Count) { throw 'Collector key count changed' }
        $copy=$Source.Clone()
        $copy.Clear()
        foreach ($k in $Source.psbase.Keys) {
            if (!$Wire.Contains($k)) { throw "Missing collector key $k" }
            $copy[$k]=Restore-B1Value $Source[$k] $Wire[$k]
        }
    } elseif ($Source -is [Collections.Generic.HashSet[string]]) {
        $copy=[Collections.Generic.HashSet[string]]::new($Source.Comparer)
        foreach ($v in $Wire) { [void]$copy.Add($v) }
        if (!$copy.SetEquals($Source) -or !$copy.Comparer.Equals($Source.Comparer)) { throw 'Set membership or comparer changed' }
    } elseif ($Source -is [Collections.IList]) {
        if ($Wire -isnot [Collections.IList]) { throw 'Expected a sequence' }
        if ($Source.Count -ne $Wire.Count) { throw 'Collector sequence count changed' }
        if ($type.IsArray) { $copy=[array]::CreateInstance($type.GetElementType(),$Source.Count) }
        else { $copy=[Activator]::CreateInstance($type) }
        for ($i=0; $i -lt $Source.Count; $i++) {
            $value=Restore-B1Value $Source[$i] $Wire[$i]
            if ($type.IsArray) { $copy[$i]=$value } else { [void]$copy.Add($value) }
        }
    } elseif ($Source -is [pscustomobject] -and $type.Name -eq 'PSCustomObject') {
        $props=@{}
        foreach ($prop in $Source.PSObject.Properties) { $props[$prop.Name]=$prop.Value }
        $copy=[pscustomobject](Restore-B1Value $props $Wire)
    } else {
        $copy=$Wire -as $type
        if (!$Source.Equals($copy)) { throw "Collector value changed ($type)" }
    }
    if ($copy.GetType() -ne $type) { throw "Collector type changed ($type)" }
    return ,$copy
}

function Copy-B1Result($Data) {
    $wire=ConvertTo-Json -InputObject $Data -Depth 60 -Compress -WarningAction Stop | ConvertFrom-Json -AsHashtable -DateKind String
    Restore-B1Value $Data $wire
}

function Get-B1Stamp($Context,$TenantContext) {
    $s=[ordered]@{}
    foreach ($key in 'CaPolicies','RiskPolicies','MatchedScopedCaPolicy','MatchedScopedRiskPolicy',
            'MissingDataSources','MissingDataSourcesStr','MdoPolicyCoverage','MdoCoverageNonBuiltIn',
            'MdoPolicySummary','MdoSharedDomainOk','AdminRoles','AdminRolesDisplay','AdminPrivilegeLevel','IsGuest','IsAdmin','IsLowPrivAdmin',
            'PimEligibleRoles','PimActiveRoles') {
        if (!$Context.PSObject.Properties[$key]) { throw "Missing context property $key" }
        $s[$key]=$Context.$key
    }
    foreach ($key in 'CaDataLoaded','PimDataLoaded','AdminRolesLoaded','MdoCoverageChecked') {
        if ($TenantContext[$key] -isnot [bool]) { throw "Missing tenant flag $key" }
        $s[$key]=$TenantContext[$key]
    }
    $s
}
