param($Tree,$Work)
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
$env:LOA_RUNTIME_HOST=''
[threading.thread]::CurrentThread.CurrentCulture=[cultureinfo]::InvariantCulture
. "$PSScriptRoot/Transfer.ps1"
. "$PSScriptRoot/B1CardRoutes.ps1"
. "$PSScriptRoot/BookSupport.ps1"
. "$PSScriptRoot/GuestCaAggregate.ps1"
foreach ($name in 'Helpers','ScenarioEngine','UserContext','OutputWriter','TagDisplay','SummaryEngine','TargetLicense','RemediationEngine','AssessmentText') {
    Import-Module "$Tree/modules/$name.psm1" -DisableNameChecking -Force
    if ((Get-Module $name).Path -ne [IO.Path]::GetFullPath("$Tree/modules/$name.psm1")) { throw "Wrong module root for $name" }
}
$script:instant=[datetime]::new(2026,11,21,0,0,0,[DateTimeKind]::Utc)
$script:catalog=Initialize-SkuData -ScriptRoot $Tree
$actions=Import-RemediationActions -Path "$Tree/remediation/RemediationActions.json"
$rules=@(Import-Scenarios -Path "$Tree/scenarios")
if ($rules.Count -ne @(Get-ChildItem "$Tree/scenarios/*.ps1").Count) { throw 'Incomplete scenario set' }
$shapes=[ordered]@{
  Kiosk=@{Skus='EXCHANGESTANDARD','AAD_PREMIUM';MailboxMb=100}
  Limit=@{Skus='EXCHANGESTANDARD','AAD_PREMIUM';MailboxMb=1843}
  Hold=@{Skus='EXCHANGESTANDARD','AAD_PREMIUM';MailboxMb=100;Hold=$true}
  QuietSmall=@{Skus='SPE_F1';MailboxMb=10}
  QuietLarge=@{Skus='SPE_F1';MailboxMb=46000}
  Legacy=@{Skus='SPE_F1';MailboxMb=46000;MailOnly=$true}
  BreakEven=@{Skus='AAD_PREMIUM';MailboxMb=0}
  NoMail=@{Skus='SPE_E3';MailboxMb=0}
  Shared=@{Skus='SPE_E3';Shared=$true;MailboxMb=53000}
  Edge=@{Skus='SPE_E3';Shared=$true;MailboxMb=53000}
  AddOn=@{Skus='SPE_E5','MDATP_XPLAT';MailboxMb=46000}
  P2=@{Skus='AAD_PREMIUM_P2';MailboxMb=0}
  Governance=@{Skus='AAD_PREMIUM_P2','ENTRA_ID_GOVERNANCE';MailboxMb=0}
  Apps=@{Skus='EXCHANGESTANDARD','OFFICESUBSCRIPTION','AAD_PREMIUM';MailboxMb=100;Family='Business'}
  Member=@{Skus='EXCHANGESTANDARD','AAD_PREMIUM';MailboxMb=100}
}
$all=[ordered]@{}
foreach($schedule in 'DirectOut','DirectIn','FirstOut','List'){
 $folder=(New-Item "$Work/$schedule" -ItemType Directory).FullName
 $shape=switch ($schedule) { DirectOut {'RoutesFailOut'} DirectIn {'RoutesFailIn'} default {'Roles'} }
 $trace=& "$PSHOME/pwsh.exe" -NoProfile -NonInteractive -File "$PSScriptRoot/Map.ps1" $Tree $folder $shape '' "Guest-$schedule" 2>&1
 if($LASTEXITCODE){throw "Map failed for $schedule. $($trace | Select-Object -Last 3)"}
 $map=Get-Content "$folder/Map.json" -Raw|ConvertFrom-Json -AsHashtable -DateKind String
 if($map.GuestCase -cne $schedule -or !$map.Stamps[3].IsGuest){throw 'Map'}
 $groups=@{On=[Collections.Generic.List[object]]::new();Off=[Collections.Generic.List[object]]::new()}
 foreach($name in $shapes.Keys){
 foreach($textMode in 'On','Off'){
    $key="$schedule/$name/$textMode"
    $spec=$shapes[$name]
    $seat=New-B1Seat -Upn "synthetic$name" @spec
    Set-B1Stamp $seat $map.Stamps[3]
    $c=$seat.Ctx
    $c.CaScopeEvidence=$map.Views[3]
    $c.IsGuest=$c.IsGuestWithLicense=($name -ne 'Member')
    $c.UserType=if($c.IsGuest){'Guest'}else{'Member'}
    $seat.Tenant.IncludeAssessmentText=($textMode -eq 'On')
    $seat.Tenant.AdminRolesComplete=$schedule -ne 'FirstOut'
    # Synthetic boundary cost from H2. Do not edit catalogue prices.
    if($name -eq 'Edge'){$c.MonthlyCost=13.31d;$c.AnnualCost=159.72d}
    if($name -eq 'Legacy'){
        $c.EmailApp=[pscustomobject]@{'POP3 App'=$true;'IMAP4 App'=$false;'Outlook For Web'=$false}
        $c.EmailClientsStr='POP3'
    }
    if(!$spec.MailboxMb -or $name -like 'Quiet*'){
        if(!$spec.MailboxMb){$c.MailboxType='None'}
        $c.EmailSend=$c.EmailRead=$c.EmailReceive=$c.EmailTotal=0
        $c.Email=[pscustomobject]@{'Send Count'=0;'Receive Count'=0;'Read Count'=0;'Meeting Created Count'=0;'Meeting Interacted Count'=0}
        $seat.Tenant.Lookups.Email[$c.UPN]=$c.Email
    }
    $r=Invoke-B1CardSeat $seat $rules
    if ($seat.Tenant.IncludeAssessmentText -and $r.Cards.Count) {
        $state=Add-LoaAssessmentPresentation $c $r.Cards $r.Row D90 @{}
        if($state -ne 'Reviewed'){throw "$key presentation $state"}
    }
    $groups[$textMode].Add($r.Row)
    $id=$key.Replace('/','-')
    $summary=@(Build-ExecutiveSummary -UserRows @($r.Row) -SkuInventoryData $seat.Inventory)
    $path=Export-LicenseOptimizationCsv -Rows @($r.Row) -OutputFolder $Work -Timestamp $id
    $csv=@(Import-Csv $path)
    if($csv.Count -ne 1){throw "$key CSV"}
    $p=Build-RemediationPlan -UserRows $csv -ActionData $actions -Config @{HourlyRateEUR=125d} -SkuData $script:catalog -IncludePresentation:$seat.Tenant.IncludeAssessmentText
    if(!$p.TargetLicense){throw "$key target"}
    $isolated=[ordered]@{}
    foreach($priority in 125,200,205,232,265,278){
        $one=Invoke-B1CardSeat $seat @($rules|Where-Object Priority -eq $priority)
        $isolated["$priority"]=@($one.Cards|ForEach-Object {"$($_.Tag)=$($_.Savings)"})
    }
    $all[$key]=[ordered]@{
      Support=@($r.Cards|Where-Object Tag -ne GUEST_REVIEW|ForEach-Object Text)
      Annual=$c.AnnualCost;Row=$csv[0].'Estimated Annual Savings (EUR)';Cost=[decimal]$csv[0].'Estimated Compliance Cost (EUR)'
      Primary=$csv[0].'Assessment Category';Tier=$csv[0].'Assessment Tier';Breakdown=$csv[0].'Savings Breakdown'
      Cards=@(foreach($rec in $r.Cards){
        [ordered]@{Tag=$rec.Tag;Tier=$rec.Tier;Savings=$rec.Savings;Cost=$rec.ComplianceCost;Confidence=$rec.Confidence
          Claim=@($rec.Metadata.FlaggedSkus|Where-Object {$_});Hold=$rec.Metadata.HoldBlocked;Priority=$rec.Priority}
      })
      Summary=$summary
      Packages=@(foreach($phase in $p.Phases){Get-B1Package $phase.Packages $phase.Number SavingsEUR})
      Lane=@(Get-B1Package $p.ComplianceLane 'Compliance' ComplianceCostEUR)
      Estimate=@{Assessed=$p.TargetLicense.AssessedCount;Committed=$p.TargetLicense.CommittedAnnualEUR;Additional=$p.TargetLicense.AdditionalAnnualEUR;Alternatives=$p.TargetLicense.Users}
      Isolated=$isolated['125'] -join ';';Controls=$isolated
    }
 }
 }
 foreach ($mode in 'On','Off') {
    $subset=@(foreach($name in $shapes.Keys){$all["$schedule/$name/$mode"]})
    Assert-GuestCaAggregate $groups[$mode].ToArray() $subset $Work "$schedule-$mode" $seat.Inventory $actions $script:catalog ($mode -eq 'On')
 }
}
ConvertTo-Json -InputObject $all -Depth 60 -WarningAction Stop|Set-Content "$Work/Seats.json"
