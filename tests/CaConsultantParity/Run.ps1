# One fresh process per arm and shape. Only the test driver creates the disposable tree.
param([string]$Tree,[string]$Mode,[string]$Result,[string]$Fault)
$ErrorActionPreference='Stop'
$env:PSModulePath=Join-Path $PSHOME 'Modules'
$env:LOA_RUNTIME_HOST=''
$env:PATH=''
[CultureInfo]::CurrentCulture=[cultureinfo]'en-US'
. "$PSScriptRoot/../CaConsultantFixtures.ps1"
# -File owns this process. Its script scope is the root visible to the isolated stubs.
$script:CaTest=Get-CaFixture $Mode
$script:CaTest.Clock=[datetime]::new(2026,12,23,12,0,0,[DateTimeKind]::Utc)
$script:CaTest.Stages=@{}
$script:CaTest.Cards=[Collections.Generic.List[object]]::new()
function global:Get-Date {
    param([datetime]$Date=$script:CaTest.Clock,[string]$Format)
    if ($Format) { $Date.ToString($Format) } else { $Date }
}
function global:Stop-CaRequest($Reason) {
    $script:CaTest.Denied.Add($Reason)
    throw "Denied offline request ($Reason)"
}
function global:Get-MgContext {
    @{Environment='Global';AuthType='AppOnly';Scopes=@(if ($script:CaTest.Access -eq 'Granted') {'Member.Read.Hidden'})}
}
function global:Get-MgEnvironment($Name) {
    if ($Name -ne 'Global') { Stop-CaRequest environment }
    @{Name=$Name;GraphEndpoint='https://graph.microsoft.com'}
}
function global:Get-MgDirectoryRole {
    param([switch]$All)
    if (!$All -or $args.Count) { Stop-CaRequest roles }
    $script:CaTest.Trace.Add('GET|directoryRoles|All||1|1|200')
}
function global:Invoke-MgGraphRequest {
    param($Method,$Uri,$Headers,$OutputType,$ErrorAction)
    $d=$script:CaTest
    if ($OutputType -or ($ErrorAction -and $ErrorAction -ne 'Stop')) { Stop-CaRequest options }
    if ($Method -cne 'GET' -or $args.Count) { Stop-CaRequest method }
    $url=[uri]::new([uri]'https://graph.microsoft.com/',[string]$Uri)
    if ($url.Scheme -ne 'https' -or $url.Authority -ne 'graph.microsoft.com' -or $url.UserInfo -or $url.Fragment) { Stop-CaRequest host }
    $path=$url.AbsolutePath
    $query=$url.Query
    $details=@(foreach ($k in $Headers.Keys | Sort-Object) { "$($k.ToLowerInvariant())=$($Headers[$k])" }) -join '&'
    $status=200
    $page=1
    $reply=@{value=@()}
    if ($path -eq '/v1.0/identity/conditionalAccess/policies') {
        $reply.value=$d.Policies
    } elseif ($path -match '^/v1.0/groups/([^/]+)(.*)$') {
        $id=$Matches[1]
        $tail=$Matches[2]
        $name=if ($id -eq $d.Groups.Nested) { 'Nested' } elseif ($id -eq $d.Groups.Missing) { 'Missing' } else { Stop-CaRequest group }
        $path=$path.Replace($id,$name)
        if ($tail -eq '' -and $query -eq '?$select=id,visibility' -and $name -eq 'Missing') {
            $status=404
        } elseif ($tail -eq '/transitiveMembers/$count' -and !$query -and $details -eq 'consistencylevel=eventual') {
            $reply=2
        } elseif ($tail -eq '/transitiveMembers/microsoft.graph.user' -and $details -eq 'consistencylevel=eventual') {
            # One direct seat and a second seat reached through a nested group.
            $reply['@odata.count']=2
            if ($query -eq '?$skiptoken=second') {
                $page=2
                $reply.value=@(@{userPrincipalName=$d.Users[1]})
            } else {
                $reply.value=@(@{userPrincipalName=$d.Users[0]})
                $reply['@odata.nextLink']=$url.GetLeftPart([UriPartial]::Path)+'?$skiptoken=second'
            }
        } else { Stop-CaRequest groupPath }
        if ($name -eq 'Missing') { $status=404 }
    } elseif ($path -notmatch '^/(v1\.0|beta)/(roleManagement/directory/(roleDefinitions|roleEligibilityScheduleInstances|roleAssignmentScheduleInstances)|policies/roleManagementPolicies|deviceManagement/managedDevices|deviceAppManagement/(managedAppPolicies|windowsManagedAppProtections|managedAppRegistrations|iosManagedAppProtections|androidManagedAppProtections|targetedManagedAppConfigurations|windowsInformationProtectionPolicies|mdmWindowsInformationProtectionPolicies|defaultManagedAppProtections))$') {
        Stop-CaRequest route
    }
    $key="$Method|$path|$query|$details|$page"
    $d.Attempts[$key]++
    if ($page -eq 2 -and $d.Attempts[$key] -eq 1) { $status=429 }
    $d.Trace.Add("$key|$($d.Attempts[$key])|$status")
    if ($status -ne 200) {
        throw [Microsoft.PowerShell.Commands.HttpResponseException]::new('PRIVATE-CANARY',[Net.Http.HttpResponseMessage]::new([Net.HttpStatusCode]$status))
    }
    $reply
}
function global:Start-Sleep { param($Seconds) $script:CaTest.Delays+=@($Seconds) }
function global:Confirm-CaFixture {
    param($Snapshot)
    if (!$Snapshot.Plan) { Stop-CaRequest snapshot }
    $script:CaTest.Validated++
    @{}
}
Set-Alias -Name Assert-LoaReportSet -Value Confirm-CaFixture -Scope Global
foreach ($blocked in 'Start-Process','Invoke-RestMethod','Invoke-WebRequest','Connect-MgGraph','Install-Module',
    'Connect-ExchangeOnline','node','pwsh','powershell','Start-Job','Invoke-Command','curl','Invoke-CaReferenceDiagnostic','Invoke-LoaCaReferenceScan') {
    Set-Item "function:global:$blocked" { Stop-CaRequest transport }
}
if ($Fault -in 'Method','Host','Privacy','Process','Scanner','Fallback') {
    try {
        switch ($Fault) {
            Method { Invoke-MgGraphRequest POST v1.0/identity/conditionalAccess/policies }
            Host { Invoke-MgGraphRequest GET https://outside.invalid/ }
            Privacy { Invoke-MgGraphRequest GET v1.0/admin/reportSettings }
            Process { Start-Process node }
            Scanner { Invoke-LoaCaReferenceScan }
            Fallback { Invoke-WebRequest 'https://outside.invalid/' }
        }
    } catch {
        # The collector can swallow a transport exception. The independent ledger must survive.
        if (!$script:CaTest.Denied.Count) { throw }
    }
}
$stages=@{
    'Get-EntraData'='EntraCollection'; 'Get-LoaCaScopeEvidence'='EntraCollection'
    'Invoke-GraphWithRetry'='Helpers'; 'Get-LoaGroupSize'='Helpers'; 'Test-LoaMembershipUnavailable'='Helpers'; 'Build-UserContext'='UserContext'
    'Invoke-Scenarios'='ScenarioEngine'; 'Build-UserRow'='OutputWriter'; 'Build-ExecutiveSummary'='SummaryEngine'
    'New-LoaLiveSnapshot'='ReportSnapshot'; 'Build-RemediationPlan'='RemediationEngine'; 'Build-TargetLicenseModel'='TargetLicense'
}
function Assert-CaOrigin {
    foreach ($stage in $stages.Keys) {
        $files=$script:CaTest.Stages[$stage]
        $expected=[IO.Path]::GetFullPath("$Tree/modules/$($stages[$stage]).psm1")
        if (!$files -or @($files | Where-Object { $_ -ne $expected }).Count) { throw "Stage origin: $stage" }
    }
}
function Assert-CaSdk {
    foreach ($cmd in 'Invoke-MgGraphRequest','Get-MgDirectoryRole','Get-MgContext','Get-MgEnvironment') {
        if ((Get-Command $cmd).ScriptBlock.File -ne $PSCommandPath) { throw "Wrong SDK origin: $cmd" }
    }
}
try {
    if ($script:CaTest.Denied.Count) { throw "Denied offline request: $($script:CaTest.Denied)" }
    Assert-CaSdk
    foreach ($name in $stages.Keys) {
        $path="$Tree/modules/$($stages[$name]).psm1"
        $ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$null)
        $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
        if (!$fn) { throw "Stage origin: $name" }
        $line=$fn.Body.EndBlock.Statements[0].Extent.StartLineNumber
        $null=Set-PSBreakpoint -Script $path -Line $line -Action {
            $frame=(Get-PSCallStack)[1]
            $d=$script:CaTest
            $d.Stages[$frame.Command]+= @($frame.ScriptName)
            if ($frame.Command -eq 'Build-UserRow') {
                $recs=$script:recommendations
                $d.Cards.Add(@{
                    Position=$d.Cards.Count+1; Tags=@($recs | ForEach-Object Tag)
                    Recommendations=@($recs)
                    Stamp=$script:ctx | Select-Object UPN,CaPolicies,RiskPolicies,MatchedScopedCaPolicy,MatchedScopedRiskPolicy,CaScopeEvidence,MissingDataSources,IsGuest
                })
            }
        }
    }
    $entry="$Tree/Invoke-M365LOA.ps1"
    # Freeze the orchestrator's analysis instant after its UtcNow assignment.
    $loop=Select-String -LiteralPath $entry -SimpleMatch 'foreach ($upn in $allUPNs) {' | Select-Object -Last 1
    $null=Set-PSBreakpoint -Script $entry -Line $loop.LineNumber -Action { Set-Variable now $script:CaTest.Clock -Scope 1 }
    # A forwarding alias still reaches the product. The resolved origin must reject it.
    if ($Fault -eq 'Collector') { Set-Alias Get-EntraData 'EntraCollection\Get-EntraData' -Scope Global }
    if ($Fault -eq 'Mapper') { Set-Alias Get-LoaCaScopeEvidence 'EntraCollection\Get-LoaCaScopeEvidence' -Scope Global }
    $folder=Join-Path $Tree 'synthetic'
    $streams=. $entry -OutputFolder $folder -OutputProfile Standard -KeepHashedUPNs -SkipEXO -SkipAuditLog -SkipPbiActivity -NoHeatmap *>&1
    $d=$script:CaTest
    if ($d.Denied.Count) { throw "Denied offline request: $($d.Denied)" }
    if (!$d.Cards[0].Stamp.UPN -or !$d.Cards[0].Tags[0]) { throw "Missing row capture" }
    Assert-CaOrigin
    Assert-CaSdk
    foreach ($stage in 'Get-EntraData','Get-LoaCaScopeEvidence') {
        if ((Get-Command $stage).Module.Path -ne [IO.Path]::GetFullPath("$Tree/modules/EntraCollection.psm1")) {
            throw "Stage origin: $stage"
        }
    }
    if ($now -ne $d.Clock -or $ts -ne '20261223_120000') { throw 'Clock drift' }
    if ($d.Validated -ne 1 -or $d.Excel -ne 1 -or (Test-Path "$Tree/postprocess/*.ps1")) { throw 'Renderer boundary' }
    if ($EntraData.AdminRolesLoaded -ne $true -or $EntraData.AdminRolesComplete -ne $true -or !$EntraData.CaDataLoaded) { throw 'Incomplete collector' }
    if ($userRows.Count -ne 7 -or $d.Cards.Count -ne 7 -or (Get-ScenarioErrorTotal)) { throw 'Incomplete analysis' }
    $exports=@{}
    $exports.SummaryText=Get-Content "$folder/M365_OptimizationSummary_$ts.txt" -Raw
    foreach ($file in Get-ChildItem $folder -File -Filter '*.csv') { $exports[$file.Name]=Get-Content $file.FullName -Raw }
    $hits=@{}
    foreach ($key in $stages.Keys) { $hits[$key]=$d.Stages[$key].Count }
    $resultData=[ordered]@{
        StreamWarnings=@($streams | Where-Object { $_ -is [Management.Automation.WarningRecord] } | ForEach-Object Message)
        Requests=$d.Trace; Delays=$d.Delays; Stages=$hits; Cards=$d.Cards; Rows=@(Import-Csv $mainCsvPath)
        Warnings=@($SkippedWarnings); Exports=$exports; Summary=$summaryRows
        Plan=$_reportView.Plan; Facts=$_reportView.Facts; Public=$_reportView.Public
        # Only the disposable root and the measured analysis duration vary.
        Console=@(foreach ($record in $streams) {
            if ($record -is [Management.Automation.InformationRecord]) {
                $text=([string]$record.MessageData).Replace($Tree,'<arm>')
                $text -replace '^(  \d+ users analyzed \(\d+ recommendations\) in )[\d.]+s$', '$1<duration>'
            }
        })
    }
    $resultData | ConvertTo-Json -Depth 65 -Compress -WarningAction Stop | Set-Content -LiteralPath $Result
} catch {
    [Console]::Error.WriteLine("$($_.Exception.Message) $($_.ScriptStackTrace)")
    exit 1
}
