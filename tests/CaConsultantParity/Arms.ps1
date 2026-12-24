. "$PSScriptRoot/../CaConsultantFixtures.ps1"
$script:caRoot=[IO.Path]::GetFullPath("$PSScriptRoot/../..")
$script:caBase='27e9a16ccff096a5207c8bf142bda6dcd9ea48b8'

function Initialize-CaArm($Folder,[switch]$Candidate) {
    $null=New-Item $Folder -ItemType Directory -ErrorAction Stop
    $paths=@('Invoke-M365LOA.ps1','modules','data','remediation','scenarios')
    if ($Candidate) {
        $items=git -C $script:caRoot ls-files --cached --others --exclude-standard -- @paths
        if ($LASTEXITCODE) { throw 'Candidate inventory failed' }
        foreach ($item in $items) {
            $dest=Join-Path $Folder $item
            $null=[IO.Directory]::CreateDirectory((Split-Path $dest))
            [IO.File]::Copy("$script:caRoot/$item",$dest)
        }
    } else {
        $zip="$Folder.zip"
        git -C $script:caRoot archive --format=zip -o $zip $script:caBase -- @paths
        if ($LASTEXITCODE) { throw 'Pinned archive unavailable' }
        [IO.Compression.ZipFile]::ExtractToDirectory($zip,$Folder)
    }
    $stubs=Get-CaStubMap
    foreach ($key in $stubs.Keys) { Set-Content "$Folder/modules/$key.psm1" -Value $stubs[$key] }
    $null=New-Item "$Folder/postprocess" -ItemType Directory
}

function Invoke-CaArm($Folder,$Mode,$Fault='') {
    $file="$Folder.json"
    $log=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$PSScriptRoot/Run.ps1" -Tree $Folder -Mode $Mode -Result $file -Fault $Fault 2>&1
    if ($LASTEXITCODE -or !(Test-Path $file)) { throw "Child failed: $log" }
    Get-Content -Raw -LiteralPath $file | ConvertFrom-Json -AsHashtable -DateKind String -Depth 80
}

# Map order is not data. Array order, nulls, key spelling, types and all CSV text are.
function ConvertTo-CaOrdered($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $map=[ordered]@{}
        $keys=[string[]]@($Value.psbase.Keys)
        [array]::Sort($keys,[StringComparer]::Ordinal)
        foreach ($k in $keys) { $map[$k]=ConvertTo-CaOrdered $Value[$k] }
        return $map
    }
    if ($Value -is [array]) {
        $items=[object[]]::new($Value.Length)
        for ($i=0; $i -lt $items.Length; $i++) { $items[$i]=ConvertTo-CaOrdered $Value[$i] }
        return ,$items
    }
    $Value
}

function Assert-CaPrivate($Arm) {
    $export=ConvertTo-Json -InputObject $Arm.Exports -Depth 10 -Compress
    $fixture=Get-CaFixture Granted
    foreach ($value in @('PRIVATE-CANARY')+@($fixture.Groups.Values)+@($fixture.Policies.id)) {
        if ($export.Contains($value,[StringComparison]::OrdinalIgnoreCase)) { throw 'Private export value' }
    }
}

function Assert-CaParity($Reference,$Actual) {
    Assert-CaPrivate $Actual
    if ($Reference.psbase.Count -ne $Actual.psbase.Count) { throw 'Different result keys' }
    foreach ($key in $Reference.psbase.Keys) {
        if ($key -cnotin $Actual.psbase.Keys) { throw "Missing $key" }
        $left=ConvertTo-Json -InputObject (ConvertTo-CaOrdered $Reference[$key]) -Depth 80 -Compress -WarningAction Stop
        $right=ConvertTo-Json -InputObject (ConvertTo-CaOrdered $Actual[$key]) -Depth 80 -Compress -WarningAction Stop
        if (![string]::Equals($left,$right,[StringComparison]::Ordinal)) { throw "Different $key" }
    }
}

function Assert-CaBaseline($Arm,$Mode) {
    $pin=Get-Content "$PSScriptRoot/Expected.json" -Raw | ConvertFrom-Json -AsHashtable
    if ($pin.base -cne $script:caBase -or $Arm.Facts.Run -cne $pin.clock) { throw 'Wrong reference' }
    Assert-CaPrivate $Arm
    if ($Arm.Requests.Count -ne $pin.requests[$Mode] -or $Arm.Warnings.Count -ne $pin.warningCount -or
        @($Arm.Requests -match '/groups/Missing\|\?\$select=id,visibility\|\|1\|1\|404$').Count -ne $pin.visibility[$Mode] -or
        @($Arm.Requests -match '/transitiveMembers/\$count\|').Count -ne 2 -or
        @($Arm.Requests -match '\|2\|1\|429$').Count -ne 1 -or @($Arm.Requests -match '\|2\|2\|200$').Count -ne 1 -or
        $Arm.Delays.Count -ne 1 -or $Arm.Delays[0] -ne 2 -or $Arm.Stages.'Test-LoaMembershipUnavailable' -ne 4) {
        throw "Unexpected directory schedule $Mode"
    }
    if ($Arm.Stages.'Get-EntraData' -ne 1 -or $Arm.Stages.'Get-LoaCaScopeEvidence' -ne 1 -or
        $Arm.Stages.'Build-TargetLicenseModel' -ne 7 -or $Arm.Cards.Count -ne 7 -or $Arm.Rows.Count -ne 7 -or
        !$Arm.Console.Count -or $Arm.Exports.psbase.Count -ne 3 -or !$Arm.Summary.Count -or !$Arm.Cards[3].Stamp.IsGuest) { throw 'Incomplete reference' }
    foreach ($i in 0..6) {
        $pinRow=$pin.positions[$i]
        $card=$Arm.Cards[$i]
        $user="position$($i+1)@fixture.invalid"
        $rows=@($Arm.Rows | Where-Object { $_.'User Principal Name' -ceq $user })
        if ($rows.Count -ne 1 -or $card.Stamp.UPN -cne $user -or
            $card.Stamp.CaScopeEvidence.General.State -cne $pinRow[0] -or $rows[0].'CA Policy Scope' -cne $pinRow[1] -or
            $rows[0].'Estimated Annual Savings (EUR)' -cne $pinRow[2] -or $rows[0].'Estimated Compliance Cost (EUR)' -cne $pinRow[3] -or
            $rows[0].'All Tags' -cne $pinRow[4] -or ($card.Tags -join '; ') -cne $pinRow[4]) { throw "Wrong reference position $($i+1)" }
    }
    foreach ($area in 'facts','target') {
        $actual=if ($area -eq 'facts') { $Arm.Facts } else { $Arm.Plan.TargetLicense }
        foreach ($key in $pin[$area].Keys) {
            if ($actual[$key] -isnot [ValueType] -or $actual[$key] -is [bool] -or [decimal]$actual[$key] -ne [decimal]$pin[$area][$key]) {
                throw "Wrong reference $area.$key"
            }
        }
    }
}
