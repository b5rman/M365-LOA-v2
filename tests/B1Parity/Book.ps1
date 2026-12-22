param($Tree,$Work,$Shape,$Digest)
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
$env:LOA_RUNTIME_HOST=''
[threading.thread]::CurrentThread.CurrentCulture=[cultureinfo]::InvariantCulture
. "$PSScriptRoot/Transfer.ps1"
. "$PSScriptRoot/B1CardRoutes.ps1"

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

try {
    foreach ($name in 'Helpers','ScenarioEngine','UserContext','OutputWriter','TagDisplay','SummaryEngine','TargetLicense','RemediationEngine') {
        Import-Module "$Tree/modules/$name.psm1" -DisableNameChecking -Force
        if ((Get-Module $name).Path -ne [IO.Path]::GetFullPath("$Tree/modules/$name.psm1")) { throw "Wrong module root for $name" }
    }
    $script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
    $script:catalog=Initialize-SkuData -ScriptRoot $Tree
    $actions=Import-RemediationActions -Path "$Tree/remediation/RemediationActions.json"
    $scenarios=@(Import-Scenarios -Path "$Tree/scenarios")
    if ($scenarios.Count -ne @(Get-ChildItem "$Tree/scenarios/*.ps1").Count) { throw 'Incomplete scenario set' }
    if (!$Digest -or $Digest -ne (Get-FileHash "$Work/Map.json").Hash) { throw 'Unexpected stamp file' }
    $map=Get-Content "$Work/Map.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String
    if ($map.Stamps.Count -ne 10 -or ($map.Positions -join ',') -cne ((1..10) -join ',')) { throw 'Incomplete stage 1' }
    Reset-ScenarioErrorTotal
    $rows=[Collections.Generic.List[object]]::new()
    $accounts=foreach ($n in 1..10) {
        $spec=Get-B1Stack $n $Shape
        $seat=New-B1Seat -Upn "position$n@fixture.invalid" @spec
        if ($Shape -like 'Routes*') {
            if ($n -eq 6) { Set-B1Activity $seat '050' }
            if ($n -eq 10) { Set-B1Activity $seat '080' }
        }
        Set-B1Stamp $seat $map.Stamps[$n-1]
        if ($seat.Ctx.PSObject.Properties['CaScopeEvidence']) {
            if ($map.Views[$n-1].Source -ne 'Mapped') { throw 'Missing stage 1 evidence' }
            $seat.Ctx.CaScopeEvidence=$map.Views[$n-1]
        }
        if ($seat.Ctx.IsGuest) {
            $seat.Ctx.UserType='Guest'
            $seat.Ctx.IsGuestWithLicense=$seat.Ctx.IsLicensed
        }
        $recs=@(Invoke-Scenarios -Scenarios $scenarios -Context $seat.Ctx -TenantContext $seat.Tenant)
        if ((Get-ScenarioErrorTotal) -ne 0) { throw "Scenario failed at position $n" }
        $row=Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData $seat.Inventory
        $rows.Add($row)
        if ($row.'Estimated Annual Savings (EUR)' -isnot [decimal]) { throw 'Missing row money' }
        [ordered]@{
            Producer=@(foreach($rec in $recs){ $rec.Priority })
            Cards=@(foreach($rec in $recs){
                [ordered]@{ Tag=$rec.Tag; Tier=$rec.Tier; Confidence=$rec.Confidence; Savings=$rec.Savings
                    Compliance=$rec.ComplianceCost; Claim=@(foreach($sku in $rec.Metadata.FlaggedSkus) { $sku }); Text=$rec.Text }
            })
            Savings=$row.'Estimated Annual Savings (EUR)'
            Compliance=$row.'Estimated Compliance Cost (EUR)'
            Breakdown=$row.'Savings Breakdown'
            Ineligible=$row.'Remediation Ineligible Tags'
        }
    }
    $summary=@(Build-ExecutiveSummary -UserRows $rows.ToArray() -SkuInventoryData $seat.Inventory)
    $file=Export-LicenseOptimizationCsv -Rows $rows.ToArray() -OutputFolder $Work -Timestamp 'fixture'
    $csv=@(Import-Csv -LiteralPath $file)
    if ($csv.Count -ne $rows.Count) { throw 'CSV population changed' }
    $plan=Build-RemediationPlan -UserRows $csv -ActionData $actions -Config @{HourlyRateEUR=[decimal]125} -SkuData $catalog
    $tl=$plan.TargetLicense
    if (!$tl -or ($tl.AssessedCount -lt 1 -and $Shape -notin 'Roles','RoleFailure')) { throw 'Right-sizing comparison reached no alternatives' }
    $result=[ordered]@{
        Rows=$accounts; Summary=$summary; Export=$csv
        Assessed=$tl.AssessedCount; Committed=$tl.CommittedAnnualEUR; Additional=$tl.AdditionalAnnualEUR
        Alternatives=$tl.Users
        Packages=@(foreach ($phase in $plan.Phases) {
            Get-B1Package $phase.Packages $phase.Number SavingsEUR
        })
        ComplianceLane=@(Get-B1Package $plan.ComplianceLane 'Compliance' ComplianceCostEUR)
    }
    $result | ConvertTo-Json -Depth 40 -WarningAction Stop | Set-Content "$Work/Book.json"
} catch {
    Write-Host $_.Exception.Message $_.ScriptStackTrace
    exit 1
}
