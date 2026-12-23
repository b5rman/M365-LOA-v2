using module ../../modules/Classes.psm1
# Offline only. Run in a fresh pwsh for each tree. See Compare-AuditPages.ps1.
param([Parameter(Mandatory)][string]$Out, [switch]$ControlsOnly)
$ErrorActionPreference = 'Stop'
[threading.thread]::CurrentThread.CurrentCulture = [cultureinfo]::InvariantCulture
$root = (Resolve-Path "$PSScriptRoot/../..").Path
$Out = (New-Item -ItemType Directory -Path $Out -ErrorAction Stop).FullName
Set-Location $root
. ./tests/AuditLogTestFixtures.ps1
foreach ($module in 'Helpers','GraphCollection','UserContext','TargetLicense','RemediationEngine','AuditLogCollection','SummaryEngine','ScenarioEngine','OutputWriter','TagDisplay') {
    Import-Module "$root/modules/$module.psm1" -DisableNameChecking -Force
    if ((Get-Module $module).Path -ne [IO.Path]::GetFullPath("$root/modules/$module.psm1")) { throw "Wrong module root for $module" }
}

# Reuse the same synthetic seat definitions as the individual card contracts.
# Extract only the named fixture builders, never Pester hooks or product code.
$fixtures = @{
    AuditLogKeepSignals = 'New-KsNaSeat','New-KsNaTenant'
    AuditLogCopilotIntensity = 'New-CiRecord','New-T4FSeat'
    CopilotUseEvidence = 'New-CueSeat','New-CuePlanSeat','New-CueCsv','Get-CueRow'
}
foreach ($file in $fixtures.Keys) {
    $ast = [Management.Automation.Language.Parser]::ParseFile("$root/tests/$file.Tests.ps1",[ref]$null,[ref]$null)
    foreach ($name in $fixtures[$file]) {
        $found = @($ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "script:$name"},$true))
        if ($found.Count -ne 1) { throw "Expected one fixture $name" }
        . ([scriptblock]::Create($found[0].Extent.Text))
    }
}
$script:cueLive = [ordered]@{
    Refresh='Report Refresh Date'; Upn='User Principal Name'; Name='Display Name'; Period='Report Period'
    Last='Last Activity Date'; PromptsAll='Prompts submitted for All Apps'; PromptsWork='Prompts submitted for Copilot Chat (work)'
    PromptsWeb='Prompts submitted for Copilot Chat (web)'; ActiveDays='Active Usage Days for All Apps'
}
$script:cueNow = [datetime]::new(2026,12,16,0,0,0,[DateTimeKind]::Utc)
$script:ciNow = $script:cueNow.AddDays(-2)
$script:ciIdentity = 'Copilot.MicrosoftCopilot.Microsoft365Copilot'
$script:ciUpn = $script:ksUpn = $script:cueUpn = 'fixture' + [char]64 + 'example.invalid'
$script:cueSku = $script:ksNaSku = $script:t4fSku = Initialize-SkuData -ScriptRoot $root -WarningAction SilentlyContinue
$actions = Import-RemediationActions -Path 'remediation/RemediationActions.json'
$rules = @(Import-Scenarios -Path "$root/scenarios")
if ($rules.Count -ne @(Get-ChildItem ./scenarios/*.ps1).Count) { throw 'Scenario discovery incomplete' }
$observations = [ordered]@{}
$bookings = [ordered]@{}
$stamp = '20261222_120000'
$now = [datetime]::new(2026,12,22,12,0,0,[DateTimeKind]::Utc)

# These replacements live only in this process. No network, no Graph SDK.
& (Get-Module AuditLogCollection) {
    function script:Write-Log {}
    function script:Write-Progress {}
    function script:Invoke-GraphWithRetry {
        param($Method,$Uri,$MaxRetries,$Body,$ContentType)
        $s = $global:A0Transport
        $s.Requests.Add("$Method $Uri $MaxRetries $($global:LoaAuditTestClock.T.Ticks)")
        if ($Method -eq 'POST') {
            $s.Posts++
            if ($s.Delay -and $s.Posts -eq 11) { throw (New-LoaAuditTestGraphError 429 130) }
            $s.Accepted++
            return @{ id="q$($s.Accepted)"; status='notStarted' }
        }
        if ($Method -ne 'GET') { throw 'Unexpected operation' }
        if ($Uri -notmatch '/records') { return @{status='succeeded'; isRecordCountLimitExceeded=$false} }
        if ($s.Mode -eq 'allBad') { return @{} }
        if ($Uri -match '/q[123]/records' -and !$s.Quiet) { return @{value=@($s.Other)} }
        if ($Uri -notmatch "/q$($s.Position)/records") { return @{value=@()} }
        $s.Calls++
        if ($s.Calls -gt 2) { throw 'Unexpected continuation' }
        if ($s.Calls -eq 2) {
            if ($s.Mode -eq 'lateBad') { return @{} }
            if ($s.Mode -eq 'lateFail') { throw (New-LoaAuditTestGraphError 403) }
            return @{value=@($s.Target)}
        }
        $next = $Uri + '?skip=two'
        switch ($s.Mode) {
            'empty'    { return @{value=@()} }
            'missing'  { return @{} }
            'fail'     { throw (New-LoaAuditTestGraphError 403) }
            'number'   { return @{value=@(); '@odata.nextLink'=4} }
            'dict'     { return @{value=$s.Target} }
            'mixed'    { return @{value=@($s.Target,$null)} }
            'hit'      { return @{value=@($s.Target)} }
            'linkHit'  { return @{value=@($s.Target); '@odata.nextLink'=4} }
            'carry'    { return @{'@odata.nextLink'=$next} }
            'lateBad'  { return @{value=@($s.Target); '@odata.nextLink'=$next} }
            'lateFail' { return @{value=@($s.Target); '@odata.nextLink'=$next} }
            default    { throw 'Unexpected schedule' }
        }
    }
}

function Read-AuditFixture($Key,$Mode,$Event='prompt',$Days=90,$Delay=$true,$Quiet=$false,$Ingestion=$true) {
    $op = @{flow='CreateFlow';author='BotCreate';apps='LaunchPowerApp'}[$Event]
    if (!$op) { $op='CopilotInteraction' }
    $family = switch ($Event) { flow {'flow'} apps {'powerapps'} default {'copilot'} }
    $hostName = if ($Event -eq 'word') { 'Word' } else { 'Teams' }
    $position = @{flow=5;copilot=6;powerapps=4}[$family]
    if ($Days -eq 7) { $position -= 3 }
    $global:A0Transport = @{
        Mode=$Mode; Delay=$Delay; Quiet=$Quiet; Position=$position; Posts=0; Accepted=0; Calls=0
        Requests=[Collections.Generic.List[string]]::new()
        Other=(New-CiRecord -Id other -Upn independent)
        Target=(New-CiRecord -Id target -Operation $op -Messages @(@{isPrompt=($Event -ne 'interaction')}) -AppHost $hostName)
    }
    Reset-LoaAuditTestFixtures $now
    $s = $global:A0Transport
    $warnings = [Collections.Generic.List[string]]::new()
    $observed = [Collections.Generic.List[object]]::new()
    $params = @{SkippedWarnings=$warnings; Clock=$global:LoaAuditTestTick; Sleep=$global:LoaAuditTestAdvance}
    $h = Start-AuditLogQueries -ReportPeriod "D$Days" -Now $now -IngestionEnabled $Ingestion @params 6>$null
    if ($Delay -and ($h.Pending.Count -ne 29 -or $warnings.Count -ne 1)) { throw "Missing delay for $Key" }
    $initial = $warnings.Count
    $r = Complete-AuditLogQueries -Handle $h -WaitMinutes 90 -Observe { $observed.Add(@($args)) } @params 6>$null
    if ($s.Accepted -ne (3*[math]::Ceiling($Days/7)) -or (!$s.Calls -and $Mode -ne 'allBad')) { throw "Incomplete replay $Key" }
    $trace = [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes(($s.Requests -join '|'))))
    $observations[$Key] = [ordered]@{
        Trace=$trace; Calls=$s.Calls; Observers=$observed.Count; Initial=$initial; Warnings=$warnings.Count-$initial
        Family=$family; Families=$r.Families; Profile=$r.AuditLogProfile; Loaded=$r.AuditLogLoaded
        Complete=$r.AuditLogComplete; Days=$r.AuditLogDaysRead; Skip=$r.SkipReason
    }
    $r.Warnings=$warnings
    $r.Ingestion=$Ingestion
    return $r
}

function Set-FixtureAudit($Seat,$Result,$Coverage=$true) {
    $tenant = $Seat.Tenant
    $tenant.AuditLogIngestionEnabled=$Result.Ingestion
    $tenant.AuditLogConfirmedFamilies=[string[]]@(Get-AuditLogConfirmedFamilies)
    $tenant.AuditLogCoverageConfirmed=$Coverage
    $tenant.AdminRolesLoaded=$true
    $tenant.AdminRolesComplete=$true
    $tenant.CaDataLoaded=$true
    foreach ($key in 'AuditLogLoaded','AuditLogComplete','AuditLogProfile','AuditLogWindowDays','AuditLogDaysRead') {
        $tenant[$key]=$Result[$key]
    }
    $tenant.AuditLogFamilies=$Result.Families
    if ($Result.AuditLogLoaded) { $tenant.AvailableData=[string[]]@($tenant.AvailableData + 'AuditLogData') }
    $ctx=$Seat.Ctx
    # Mirror the live stamp. Right-sizing reads the exported cell, not the tenant fixture.
    $ctx.AvdEvidence = Get-LoaAvdEvidenceLabel -Tenant $tenant
    Set-AuditLogContextFields -Ctx $ctx -Upn $ctx.UPN -Tenant $tenant
    $ctx.CopilotPlanEvidence=Get-LoaCopilotPlanEvidence -Ctx $ctx -Tenant $tenant
}

# One defect per family, short and long windows, and no observed pipeline.
foreach ($days in 7,30,90,180) {
    foreach ($event in 'flow','apps','prompt') {
        $key="window/$days/$event"
        $r=Read-AuditFixture $key 'missing' $event $days $false ($days -eq 7)
        $seat=@{Ctx=New-KsNaSeat; Tenant=New-KsNaTenant -NoAudit}
        Set-FixtureAudit $seat $r
        $obs=$observations[$key]
        $obs.State=(Get-AuditLogCopilotSummaryState -Tenant $seat.Tenant).State
        $obs.Measured=Test-AuditLogAbsenceMeasurable -Family $obs.Family -Tenant $seat.Tenant
        $obs.Flow=$seat.Ctx.PpFlowAuthoringEvents
        $obs.Copilot=$seat.Ctx.CopilotInteractions
        $seat.Ctx.IsGuest=$true
        Set-FixtureAudit $seat $r
        $obs.GuestFlow=$seat.Ctx.PpFlowAuthoringEvents
        $obs.GuestCopilot=$seat.Ctx.CopilotInteractions
    }
}
foreach ($mode in 'allBad','empty','carry') {
    $r=Read-AuditFixture "quiet/$mode" $mode 'prompt' 7 $false $true $null
    $observations["quiet/$mode"].Token = 'AuditLogData' -in (Get-AvailableDataTokens -Lookups @{} -AuditLogLoaded $r.AuditLogLoaded 6>$null)
}
if ($ControlsOnly) {
    $observations | ConvertTo-Json -Depth 20 | Set-Content "$Out/Controls.json"
    return
}

function Invoke-AuditSeat($Key,$Seat,$Selected,$Result,$Coverage=$true) {
    Set-FixtureAudit $Seat $Result $Coverage
    $ctx = $Seat.Ctx
    Reset-ScenarioErrorTotal
    $cards = @(Invoke-Scenarios -Scenarios $Selected -Context $ctx -TenantContext $Seat.Tenant)
    if ((Get-ScenarioErrorTotal) -ne 0) { throw "Scenario error $Key" }
    $row = Build-UserRow -Context $ctx -Recommendations $cards -PrimaryCategory (Get-PrimaryCategory -Results $cards) -SkuInventoryData $Seat.Inventory
    if ($row.'Azure Virtual Desktop Evidence' -cne 'Not set up') { throw "Missing desktop evidence for the no-app fixture $Key" }
    if ($row.'Estimated Annual Savings (EUR)' -isnot [decimal]) { throw "Missing row money $Key" }
    $bookings[$Key] = [ordered]@{
        Cards=@(foreach ($card in $cards) {
            [ordered]@{
                Priority=$card.Priority; Tag=$card.Tag; Tier=$card.Tier; Confidence=$card.Confidence
                Claim=@($card.Metadata.FlaggedSkus); Savings=$card.Savings; Cost=$card.ComplianceCost
                Ineligible=$card.Metadata.RemediationIneligible
            }
        })
        Tags=$row.'All Tags'; Savings=$row.'Estimated Annual Savings (EUR)'; Cost=$row.'Estimated Compliance Cost (EUR)'
        Breakdown=$row.'Savings Breakdown'; Ineligible=$row.'Remediation Ineligible Tags'; PlanEvidence=$row.'Copilot Plan Evidence'
    }
    $observations[$Key]=[ordered]@{
        Text=($cards.Text -join '|'); Flow=$ctx.PpFlowAuthoringEvents; Copilot=$ctx.CopilotInteractions
        Prompts=$ctx.CopilotPrompts; Host=$row.'Copilot Hosts'; State=Get-AuditLogCopilotSummaryState -Tenant $Seat.Tenant
    }
    return $row
}

function Save-AuditPlan($Key,$Rows) {
    $plan = Build-RemediationPlan -UserRows $Rows -ActionData $actions -Config @{HourlyRateEUR=[decimal]125} -SkuData $script:cueSku
    $tl=$plan.TargetLicense
    if ($null -eq $tl) { throw "No right-sizing model $Key" }
    $bookings[$Key].Plan=[ordered]@{
        Assessed=$tl.AssessedCount; Committed=$tl.CommittedAnnualEUR; Additional=$tl.AdditionalAnnualEUR
        Phases=@(foreach ($phase in $plan.Phases) {
            foreach ($package in $phase.Packages) {
                [ordered]@{Phase=$phase.Number; Action=$package.Action; Savings=$package.SavingsEUR
                    Members=@($package.Users | Sort-Object UPN | Select-Object UPN,SavingsEUR)}
            }
        })
        Compliance=@(foreach ($package in $plan.ComplianceLane) {
            [ordered]@{Cost=$package.ComplianceCostEUR; Members=@($package.Users.UPN | Sort-Object)}
        })
    }
}

$cases=@(
    @{Name='050'; Skus='SPE_E3'; Rules=50,170}
    @{Name='100E'; Skus='SPE_E3','Microsoft_365_Copilot'; Rules=100}
    @{Name='100B'; Skus='SPB','MICROSOFT_365_COPILOT_FOR_BUSINESS'; Rules=100}
    @{Name='080'; Skus='SPE_E3'; Rules=80}
    @{Name='081'; Skus='O365_BUSINESS_ESSENTIALS'; Rules=81}
    @{Name='265'; Skus='SPE_F1'; Rules=265}
)
$modes='empty','missing','number','fail','hit','dict','carry','linkHit','lateBad','lateFail'
foreach ($event in 'flow','author','prompt','apps') {
    foreach ($mode in $modes) {
        $prefix="single/$event/$mode"
        $r=Read-AuditFixture $prefix $mode $event
        foreach ($coverage in $true,$false) {
            foreach ($spec in $cases) {
                $ctx = switch -Wildcard ($spec.Name) {
                    '050'  { New-KsNaSeat -Skus $spec.Skus }
                    '100*' { New-KsNaSeat -Arm rightsize -Skus $spec.Skus }
                    default { New-T4FSeat -Skus $spec.Skus }
                }
                $seat=@{Ctx=$ctx; Tenant=New-KsNaTenant -NoAudit; Inventory=@{}}
                $selected=@($rules | Where-Object { $_.Priority -in $spec.Rules })
                if ($selected.Count -ne @($spec.Rules).Count) { throw "Missing scenario $($spec.Name)" }
                $null=Invoke-AuditSeat "$prefix/$coverage/$($spec.Name)" $seat $selected $r $coverage
            }
        }
    }
}

foreach ($signal in 'prompt','word','interaction') {
    $shapes=if ($signal -eq 'prompt') { @($modes | Where-Object {$_ -ne 'number'}) + 'mixed' } else { 'hit','mixed' }
    foreach ($mode in $shapes) {
        $prefix="combined/$signal/$mode"
        $r=Read-AuditFixture $prefix $mode $signal
        foreach ($n in 'never','dormant','idle60','sync','idle6','255','190','145','rescueE1','cloudPcE3','256','rescueF3','081','265','275','f1','260','279') {
            $seat=if ($n -in 'never','dormant','idle60','sync','idle6') {
                New-CueSeat -Route $n -Copilot (Get-CueRow)
            } else { New-CuePlanSeat -Plan $n -Cells @{} }
            $key="$prefix/$n"
            $row=Invoke-AuditSeat $key $seat $rules $r
            Save-AuditPlan $key @($row | ConvertTo-Csv | ConvertFrom-Csv)
        }
    }
}

# The same report includes a holder with activity, one without, a paying
# compliance gap and an identical licensed control outside policy scope.
foreach ($mode in 'hit','carry','missing','dict','lateBad','lateFail') {
    $key="portfolio/$mode"
    $dir=(New-Item -ItemType Directory -Path "$Out/$mode").FullName
    $r=Read-AuditFixture $key $mode 'prompt' 90 $false
    $rows=foreach ($position in 'active','quiet','charged','control') {
        $script:cueUpn = if ($position -eq 'active') { $script:ciUpn } else { "$position" + [char]64 + 'example.invalid' }
        $seat = if ($position -in 'active','quiet') { New-CuePlanSeat -Plan 255 -Cells @{} } else {
            New-CueSeat -Route active -Skus @('O365_BUSINESS_PREMIUM') -AllMeasured
        }
        if ($position -eq 'charged') {
            $seat.Ctx.CaPolicies='Synthetic policy'
            $seat.Ctx.MatchedScopedCaPolicy=$true
        }
        Invoke-AuditSeat "$key/$position" $seat $rules $r
    }
    $state=Get-AuditLogCopilotSummaryState -Tenant $seat.Tenant
    $common=@{UserRows=$rows; SkuInventoryData=@{}; TenantDisplayName='Synthetic'; CopilotAuditState=$state.State
              CopilotAuditReason=$state.Reason; CopilotAuditWindow=$state.Window}
    $summary=@(Build-ExecutiveSummary @common)
    $export=@{Timestamp=$stamp; OutputFolder=$dir}
    $file=Export-LicenseOptimizationCsv -Rows $rows @export
    $csv=@(Import-Csv -LiteralPath $file)
    if ($csv.Count -ne 4) { throw 'Portfolio population changed' }
    $null=Export-ExecutiveSummaryCsv -SummaryRows $summary @export
    $null=Export-OptimizationSummaryText -SummaryRows $summary -SkippedWarnings $r.Warnings @export @common
    $bookings[$key]=[ordered]@{
        Summary=@($summary | Where-Object { [decimal]0 -ne ($_.'Annual Amount (EUR)' -as [decimal]) } | Select-Object Tier,Category,Users,'Annual Amount (EUR)')
    }
    Save-AuditPlan $key $csv
    $observations[$key].Buckets=@($summary | Where-Object { $_.Category -like 'Copilot holders with*' } | Select-Object Category,Users)
    $inventory=foreach ($sku in 'SPE_E3','Microsoft_365_Copilot','O365_BUSINESS_PREMIUM') {
        [pscustomobject]@{SkuPartNumber=$sku; PrepaidUnits=@{Enabled=2;Warning=0;Suspended=0}
            ConsumedUnits=2; CapabilityStatus='Enabled'; AppliesTo='User'}
    }
    $null=Export-SkuInventoryCsv -SubscribedSkus $inventory -SkuInventoryData @{} @export
}
$observations | ConvertTo-Json -Depth 30 -WarningAction Stop | Set-Content "$Out/Evidence.json"
$bookings | ConvertTo-Json -Depth 30 -WarningAction Stop | Set-Content "$Out/Bookings.json"
