# Child process only. The caller stages a disposable product copy without any connection settings.
#Requires -Version 7.7
param([string]$Tree,[string]$Result,[string]$Excel,[string]$NodePath,[ValidateSet('Standard','Secure','Environment','Both')][string]$Selector='Standard',[switch]$OptIn,[switch]$Projection,[switch]$Eligible,[switch]$Exclusions,[switch]$LateRender,[ValidateSet('Account','Scenario','Capture','Fallback')][string]$Fault,[string]$NoticeCase)
$ErrorActionPreference='Stop'
$env:LOA_RUNTIME_HOST=''
$env:LOA_OUTPUT_PROFILE='Standard'
$env:NODE_PATH=$NodePath
$env:PSModulePath="$PSHOME/Modules"
$privateModules=Join-Path $Tree 'offline'
$null=New-Item $privateModules -ItemType Directory
Copy-Item -LiteralPath (Split-Path $Excel) -Destination "$privateModules/ImportExcel" -Recurse
$env:PSModulePath+=";$privateModules"
[CultureInfo]::CurrentCulture=[cultureinfo]'en-US'
. "$PSScriptRoot/Fixtures.ps1"
$global:CaTest=New-ReviewFixture
if ($Eligible) {
    $seat=$global:CaTest.Users[7]
    $global:CaTest.Lookups.M365App[$seat]=[pscustomobject]@{'Word (Windows)'='No'}
    # Synthetic suite for an isolated zero-cost Plan 2 fact on a stable base.
    # Only the disposable copy changes. Real add-ons must still trigger the R4 hold.
    $catalog="$Tree/data/M365SkuData.json"
    $spec=Get-Content $catalog -Raw|ConvertFrom-Json -AsHashtable
    $spec.suiteIncludes.STANDARDPACK+=@('SHAREPOINTENTERPRISE')
    $spec|ConvertTo-Json -Depth 40|Set-Content $catalog
    $global:CaTest.Inventory.UserLicenseMap[$seat]='STANDARDPACK'
    $global:CaTest.Policies[0].conditions.users.excludeUsers+=@($global:CaTest.Inventory.LkpUserObj[$seat].Id)
    $global:CaTest.Lookups.Mailbox[$seat].'Storage Used (Byte)'=5GB
    $global:CaTest.Inventory.SubscribedSkus[1].ConsumedUnits=2
    $global:CaTest.Inventory.SubscribedSkus[1].PrepaidUnits.Enabled=2
    $global:CaTest.Inventory.SubscribedSkus+=@([pscustomobject]@{SkuPartNumber='STANDARDPACK';ConsumedUnits=1;AppliesTo='User';CapabilityStatus='Enabled';PrepaidUnits=@{Enabled=1;Warning=0;Suspended=0}})
}
if ($NoticeCase) {
    . "$PSScriptRoot/NoticeMatrix.ps1"
    Set-NoticeFixture $global:CaTest $NoticeCase
    Watch-NoticeSnapshot $Tree
}
if ($Exclusions) {
    $global:CaTest.Inventory.TotalUserCount=$global:CaTest.Users.Count
    $deleted=$global:CaTest.Users[0].Replace('position1','deleted')
    $extra=$global:CaTest.Users[0].Replace('position1','extra')
    $global:CaTest.Lookups.ActiveUser[$deleted]=[pscustomobject]@{'Is Deleted'='True'}
    $global:CaTest.Lookups.M365App[$deleted.ToUpperInvariant()]=[pscustomobject]@{}
    $global:CaTest.Lookups.M365App[$extra]=[pscustomobject]@{}
    function global:Get-TestUsageReports {
        @{activeUserDetail=@($global:CaTest.Lookups.ActiveUser.Keys | ForEach-Object { [pscustomobject]@{'User Principal Name'=$_} })
          m365AppDetail=@($global:CaTest.Lookups.M365App.Keys | ForEach-Object { [pscustomobject]@{'User Principal Name'=$_} })
          ReportLoadStatus=@{activeUserDetail=$true;m365AppDetail=$true;sharePointActivity=$true
            emailActivity=$true;teamsActivity=$true;oneDriveActivity=$true};copilotTrend=@()}
    }
    Set-Alias Get-GraphReports Get-TestUsageReports -Scope Global
}
$global:refreshCount=0

# Only load the fixture's SDK handlers, never its runner, report stubs or validation alias.
$fixtureAst=[Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot/../CaConsultantParity/Run.ps1",[ref]$null,[ref]$null)
foreach ($cmd in 'Get-Date','Stop-CaRequest','Get-MgContext','Get-MgEnvironment','Get-MgDirectoryRole','Invoke-MgGraphRequest','Start-Sleep') {
    $def=$fixtureAst.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq "global:$cmd"},$true)
    if (!$def) { throw "Missing test handler $cmd" }
    # Post-processors have their own script scopes. Use the same child-local fixture clock everywhere.
    . ([scriptblock]::Create($def.Extent.Text.Replace('$script:CaTest','$global:CaTest')))
}
if ($LateRender) {
    # Give only the two independent filename clocks later values. Leave audit
    # dates and exported assessment values on the original fixture clock.
    $global:renderClocks=@{}
    function global:Get-Date {
        param([datetime]$Date=$global:CaTest.Clock,[string]$Format)
        if ($Format -eq 'yyyyMMdd_HHmmss' -and !$PSBoundParameters.ContainsKey('Date')) {
            switch ([IO.Path]::GetFileName($MyInvocation.ScriptName)) {
                'M365-SummaryXLS.ps1' { $Date=$Date.AddMinutes(12) }
                'M365-AssessmentDoc.ps1' { $Date=$Date.AddHours(13) }
            }
            if ($Date -ne $global:CaTest.Clock) { $global:renderClocks[$Date.ToString($Format)]=$true }
        }
        if ($Format) { $Date.ToString($Format) } else { $Date }
    }
}
foreach ($cmd in 'Invoke-RestMethod','Invoke-WebRequest','Connect-MgGraph','Install-Module','Connect-ExchangeOnline','npm','Start-Process') {
    Set-Item "function:global:$cmd" { Stop-CaRequest transport }
}
function global:Get-ReviewPowerBi {
    # New-ArRow / New-ArWs shape from PowerBiPlanSwitchedOff, through the real profile reducer.
    $activityRow=[pscustomobject]@{UserId=$global:CaTest.Users[0];Activity='ViewReport';IsSuccess=$true
        WorkspaceId='fixture';DatasetId='';CreationTime='2026-12-01T10:00:00Z'}
    $workspace=@{Name='Sample';IsShared=$true;Type='Workspace';IsPpu=$true;Sku='PPU';CapacityState='Active'
        CapacityId='fixture';AllowsFreeViewers=$false;IsTrial=$false;IsUnresolvedCapacity=$false}
    @{PbiActivityLoaded=$true;PbiActivityComplete=$false;PbiActivityWindowDays=27;PbiActivityDaysRead=26
      PbiActivityProfile=ConvertTo-PbiUserProfile -Rows @($activityRow);WorkspaceMap=@{fixture=$workspace}
      DatasetMap=@{};WorkspaceMapComplete=$true;HasQualifyingPbiCapacity=$false}
}
Set-Alias Get-PbiData Get-ReviewPowerBi -Scope Global

function Read-ReviewExcel($File,[switch]$Display) {
    $book=Open-ExcelPackage -Path $File
    try {
        foreach ($sheet in $book.Workbook.Worksheets) {
            $entries=[ordered]@{}
            foreach ($cell in $sheet.Cells) {
                if ($null -ne $cell.Value -or $cell.Formula -or $cell.Comment) {
                    $entries[$cell.Address]=@($cell.Value,$cell.Formula,$cell.Comment.Text)
                    if ($Display) { $entries[$cell.Address]+= @($cell.Style.Numberformat.Format,$cell.Text) }
                }
            }
            @{Sheet=$sheet.Name;Cells=$entries}
        }
    } finally { $book.Dispose() }
}
function Read-ReviewWord($File) {
    $z=[IO.Compression.ZipFile]::OpenRead($File)
    try {
        $parts=@{}
        foreach ($entry in $z.Entries) {
            if ($entry.FullName -notmatch '^word/.+\.xml$') { continue }
            $reader=[IO.StreamReader]::new($entry.Open())
            try {
                $part=[xml]::new()
                $part.XmlResolver=$null
                $part.LoadXml($reader.ReadToEnd())
                $lines=@($part.SelectNodes("//*[local-name()='p']") | ForEach-Object InnerText)
                if ($lines.Count) { $parts[$entry.FullName]=$lines }
            } finally { $reader.Dispose() }
        }
        if (!$parts['word/document.xml']) { throw 'Empty Word report' }
        $parts
    } finally { $z.Dispose() }
}
function Read-ReviewReports($Folder,[switch]$Secure) {
    $map=@{}
    foreach ($kind in 'OptimizationHeatmap','RemediationPlan') {
        $html=[IO.File]::ReadAllText("$Folder/M365_$($kind)_20261223_120000.html").Replace("`r`n","`n")
        # Save embedded data separately to ignore object property order without hiding changes to the page.
        $map[$kind]=[regex]::Replace($html,'(?m)^[ \t]*const ([A-Z_]+)\s*=\s*([^\r\n]+?);[ \t]*\r?$',{
            param($hit)
            $key=$hit.Groups[1].Value
            $wire=$hit.Groups[2].Value
            if ($wire -notmatch '^[\[{]') { return $hit.Value }
            try { $parsed=ConvertFrom-Json -InputObject $wire -AsHashtable -NoEnumerate -DateKind String -ErrorAction Stop }
            catch { return $hit.Value }
            $map.Add("$kind.$key",$parsed)
            "const $key=<data>;"
        })
    }
    foreach ($kind in 'AssessmentReport','RemediationProposal') {
        if ($Secure) { continue }
        $map[$kind]=Read-ReviewWord "$Folder/M365_$($kind)_20261223_120000.docx"
    }
    $map.LicenseAssessment=@(Read-ReviewExcel "$Folder/M365_LicenseAssessment_20261223_120000.xlsx")
    if (!$map.'OptimizationHeatmap.USERS' -or !$map.'OptimizationHeatmap.TILES' -or !$map.'RemediationPlan.REMPLAN'.Totals -or
        !$map.LicenseAssessment.Count) { throw 'Missing report evidence' }
    $map
}

try {
    $entry="$Tree/Invoke-M365LOA.ps1"
    if ((Get-Content "$Tree/modules/Connection.psm1" -Raw).Trim() -cne (Get-CaStubMap).Connection.Trim()) { throw 'Unsafe tree' }
    $global:r0Cards=[Collections.Generic.List[object]]::new()
    $global:r0Rows=[Collections.Generic.List[object]]::new()
    $global:r0Sources=[Collections.Generic.List[string]]::new()
    $append=Select-String -Path "$Tree/modules/ScenarioEngine.psm1" -SimpleMatch '$allResults.Add($rec)'
    if (@($append).Count -ne 1) { throw 'Missing producer capture site' }
    $global:r0Site=$append
    $loop=Select-String -LiteralPath $entry -SimpleMatch 'foreach ($upn in $allUPNs) {' | Select-Object -Last 1
    $null=Set-PSBreakpoint -Script $entry -Line $loop.LineNumber -Action {
        Set-Variable now $global:CaTest.Clock -Scope 1
        if (!$global:r0Observer) {
            # Bind after the orchestrator imports the engine. A caller-scope observer cannot see its locals.
            $observe=(Get-Module ScenarioEngine).NewBoundScriptBlock({
                $global:r0Sources.Add([string]$scenario._SourceFile)
            })
            $global:r0Observer=Set-PSBreakpoint -Script $global:r0Site.Path -Line $global:r0Site.LineNumber -Action $observe
        }
    }
    $before=Select-String -LiteralPath $entry -SimpleMatch '$row = Build-UserRow'
    $null=Set-PSBreakpoint -Script $entry -Line $before.LineNumber -Action {
        $global:r0Cards.Add((@{Account=$script:upn;Producers=$global:r0Sources.ToArray();Items=@($script:recommendations)} | ConvertTo-Json -Depth 50 -Compress -WarningAction Stop))
        $global:r0Sources.Clear()
    }
    $after=Select-String -LiteralPath $entry -SimpleMatch '$status = Add-LoaAssessmentPresentation'
    $null=Set-PSBreakpoint -Script $entry -Line $after.LineNumber -Action {
        $global:r0Rows.Add($script:row.PSObject.Copy())
    }
    $liveFolder="$Tree/live"
    $options=@{}
    # The Secure caller inspects the run after this child exits. Keep it
    # under the caller's disposable workspace so TestDrive owns its lifetime.
    $privateBase=if (!$NoticeCase -and $Selector -eq 'Standard') { [IO.Path]::GetTempPath() } else { Split-Path $Tree -Parent }
    $privatePath=Join-Path $privateBase ('review-'+[guid]::NewGuid().ToString('N'))
    # Each notice workspace is unique. Bound the depth of nested Standard regeneration stages on Windows.
    if ($NoticeCase) { $privatePath=Join-Path $privateBase 'private' }
    if ($OptIn) { $options.ConsultantReviewRoot=$privatePath }
    # Faults act on a single disposable product copy. Exercise the normal
    # completion/cleanup path even when a review record must be withheld.
    if ($Fault) {
        if (!$OptIn) { throw 'Fault requires opt-in' }
        $options.RestorePrivacySetting=$true
        $global:cleanup=[Collections.Generic.List[string]]::new()
        function global:TestRestore { $global:cleanup.Add('restore'); $true }
        function global:TestDisconnect { $global:cleanup.Add('disconnect') }
        Set-Alias Restore-LOAPrivacySetting TestRestore -Scope Global
        Set-Alias Disconnect-MgGraph TestDisconnect -Scope Global
        switch ($Fault) {
            Account {
                function global:TestContext {
                    if ($args[1] -eq $global:CaTest.Users[1]) { throw 'Synthetic single-account gap' }
                    UserContext\Build-UserContext @args
                }
                Set-Alias Build-UserContext TestContext -Scope Global
            }
            Scenario {
                $scenarioPath="$Tree/scenarios/285-PurviewUnderutilized.ps1"
                $body=Get-Content $scenarioPath -Raw
                $body.Replace('Evaluate = {','Evaluate = { if ($true) { throw "Synthetic scenario failure" }') |
                    Set-Content $scenarioPath
            }
            Capture {
                function global:TestCapture { throw 'private-canary' }
                Set-Alias Add-LoaReviewOccurrence TestCapture -Scope Global
            }
            Fallback {
                function global:TestFallback { 'Legacy' }
                Set-Alias Add-LoaAssessmentPresentation TestFallback -Scope Global
            }
        }
    }
    if ($Selector -ne 'Standard') {
        $env:LOA_OUTPUT_PROFILE=if ($Selector -ne 'Secure') {'Secure'}
        if ($Selector -ne 'Environment') { $options.OutputProfile='Secure' }
        if ($Selector -eq 'Both') {
            $options.AssessmentTextMode='reviewed'
            $options.WordStyle='classic'
            $options.ReportPeriod='d90'
        }
    } else { $options.OutputProfile='Standard' }
    $streams=. $entry -OutputFolder $liveFolder -KeepHashedUPNs -SkipEXO -SkipAuditLog @options *>&1
    if ($LateRender) {
        if (!$global:renderClocks['20261223_121200'] -or ($Selector -eq 'Standard' -and !$global:renderClocks['20261224_010000'])) {
            throw 'The render clocks did not advance.'
        }
    }
    if ($NoticeCase) {
        $wordCount=if ($Selector -eq 'Standard') {2} else {0}
        if ($global:r0Cards.Count -ne 8 -or $global:r0Rows.Count -ne 8 -or $global:refreshCount -ne $wordCount) {
            throw 'Unexpected matrix rows or desktop calls'
        }
        if (!$reviewFolder -or $global:CaTest.Denied.Count -or (Get-ScenarioErrorTotal) -or
            $publicationErrors.Count -or $secureOutput.Errors.Count -or $global:CaTest.Trace.Count -ne 20) {
            throw "Matrix capture failed: $reviewFailure. Reports: $($publicationErrors.Count), trace: $($global:CaTest.Trace.Count)"
        }
        $folder=if ($Selector -eq 'Standard') {$liveFolder} else {$deliverablesFolder}
        $data=Get-NoticeCapture $folder $reviewFolder $Selector $ts
        $data | ConvertTo-Json -Depth 90 -WarningAction Stop | Set-Content -LiteralPath $Result
        $privatePath=$null # Caller owns this private root under the disposable, non-repository workspace.
        exit 0
    }
    if ($Selector -ne 'Standard') {
        if ($global:CaTest.Denied.Count -or $global:CaTest.Trace.Count -ne 20 -or $global:refreshCount -or
            $deliverableErrors.Count -or @(Get-ChildItem $deliverablesFolder -Force).Count -ne 3) { throw 'Unexpected Secure audit' }
        if ($OptIn -and (!$reviewFolder -or !(Test-Path "$reviewFolder/manifest.json") -or
            (Test-Path "$reviewFolder/ConsultantReview.xlsx") -ne $Eligible.IsPresent)) {
            throw "Unexpected Secure review queue $reviewFailure"
        }
        if (!$OptIn -and (Test-Path $privatePath)) {throw 'Opt-out wrote private files'}
        @{Private=$reviewFolder;Reports=$deliverablesFolder;Working=$secureOutput.OutputFolder;Stamp=$ts} |
            ConvertTo-Json | Set-Content -LiteralPath $Result
        $privatePath=$null # The synthetic caller owns this temporary fixture.
        exit 0
    }
    if ($Fault) {
        $dirs=@(Get-ChildItem -LiteralPath $privatePath -Directory -ErrorAction Ignore)
        $manifest=if ($dirs.Count) { Get-Content "$($dirs[0].FullName)/manifest.json" -Raw | ConvertFrom-Json }
        if ($global:CaTest.Denied.Count -or $global:CaTest.Trace.Count -ne 20 -or $publicationErrors.Count -or
            ($streams -join ' ') -match 'private-canary') { throw 'Audit safety failure' }
        $auditLog=Get-Content -LiteralPath $logFile -Raw
        if ($auditLog -match 'private-canary') { throw 'Private exception leaked.' }
        @{ Notices=[regex]::Matches($auditLog,'\[WARN\] Private review record unavailable').Count
           Rows=$userRows.Count; Failed=$userFailCount; Errors=(Get-ScenarioErrorTotal); Mode=$AssessmentTextMode
           Bundles=$dirs.Count; Captured=$manifest.Accounts.Count; Gaps=$manifest.Failed; Cleanup=($global:cleanup -join ',')
           Word=$global:refreshCount; Unavailable=($streams -join ' ') -match 'Private review record unavailable' } |
             ConvertTo-Json | Set-Content -LiteralPath $Result
        exit 0
    }
    if ($OptIn) {
        if (!$reviewFolder -or !(Test-Path -LiteralPath "$reviewFolder/manifest.json")) { throw "Capture absent $reviewFailure" }
        Assert-LoaReviewArchive $reviewFolder $liveFolder ([IO.Path]::GetFileName($reviewFolder))
        $workbook=Join-Path $reviewFolder 'ConsultantReview.xlsx'
        if ($Eligible) {
            $binding=@{Folder=$reviewFolder;Archive=$liveFolder;RunKey=[IO.Path]::GetFileName($reviewFolder)}
            $draft=Read-LoaReviewDecisions -Workbook $workbook -Manifest $binding -Revision 0
            if ($draft.Decisions.Count -ne 1 -or $draft.Answered -or $draft.Reconcile -or
                $draft.Decisions[0].Question -notmatch 'SharePoint Plan 2') { throw 'Unexpected initial review.' }
        } elseif ((Test-Path -LiteralPath $workbook) -or ($streams -join ' ') -notmatch 'No individual questions') {
            throw 'Expected diagnostic coverage without a private workbook.'
        }
        # Copy only the anonymous synthetic receipt to the evidence area.
        Copy-Item -LiteralPath "$reviewFolder/manifest.json" -Destination (Join-Path (Split-Path $Tree) 'synthetic.json')
    } elseif (Test-Path -LiteralPath $privatePath) { throw 'Opt-out wrote private files' }
    if ($global:CaTest.Denied.Count -or $global:CaTest.Trace.Count -ne 20 -or $now -ne $global:CaTest.Clock -or
        $ts -ne '20261223_120000' -or (Get-ScenarioErrorTotal) -or $userRows.Count -ne 8 -or
        $global:r0Cards.Count -ne 8 -or $global:r0Rows.Count -ne 8 -or $global:refreshCount -ne 2 -or $publicationErrors.Count) {
        throw "Audit guard: $($global:CaTest.Trace.Count) calls, $($global:r0Cards.Count) cards, $($global:r0Rows.Count) rows, $global:refreshCount Word, $publicationErrors"
    }
    $cards=@(foreach ($record in $global:r0Cards) {
        $card=$record | ConvertFrom-Json -AsHashtable -DateKind String
        if ($card.Producers.Count -ne $card.Items.Count -or $card.Producers -contains '') {
            throw "Producer mismatch: $($card.Producers.Count) source(s), $($card.Items.Count) occurrence(s)"
        }
        $card
    })
    $liveReports=Read-ReviewReports $liveFolder
    if ($Projection) {
        if (!$OptIn -or !$reviewFolder) { throw 'Synthetic projection requires private capture.' }
        $global:renderRun=Get-Content "$reviewFolder/manifest.json" -Raw | ConvertFrom-Json -AsHashtable -DateKind String -Depth 40
        # Reproduce the original renderer-only witness using the unversioned question set.
        # This synthetic projection is never passed to Apply.
        $global:renderRun.Remove('QueueVersion')
        . "$PSScriptRoot/DisplayFixture.ps1"
        $x=@{Run=$global:renderRun;Questions=(Get-LoaReviewQuestions $global:renderRun).Questions}
        $global:renderResult=New-DisplayResolution $x @{Plan2Need='No'}
        function global:Invoke-SyntheticProjection {
            param($Rows,$Plan)
            ReportSnapshot\New-LoaReproductionView -Rows $Rows -Plan $Plan -Run $global:renderRun -Resolved $global:renderResult
        }
        Set-Alias New-LoaReproductionView Invoke-SyntheticProjection -Scope Global
    }
    $archiveFolder="$Tree/archive"
    & "$Tree/Invoke-LOAReportRegeneration.ps1" -SourceFolder $liveFolder -RunStamp $ts -Destination $archiveFolder -Mode Reproduce *> $null
    if ($global:refreshCount -ne 4 -or $global:CaTest.Denied.Count -or $global:CaTest.Trace.Count -ne 20) { throw 'Offline boundary failed' }
    $repro=Read-ReviewReports "$archiveFolder/Reproduced"
    $checks=Get-Content "$archiveFolder/Reproduced/Validation/Reconciliation.json" -Raw | ConvertFrom-Json -AsHashtable
    $workbooks=@{}
    foreach ($phase in 'live','archive/Reproduced') {
        foreach ($kind in 'LicenseAssessment','LicenseOptimization') {
            $folder=if ($kind -eq 'LicenseOptimization' -and $phase -ne 'live') { "$Tree/$phase/Supporting" } else { "$Tree/$phase" }
            $workbooks["$phase.$kind"]=@(Read-ReviewExcel "$folder/M365_$($kind)_20261223_120000.xlsx" -Display)
        }
    }
    $data=@{Workbooks=$workbooks;Cards=$cards;RawRows=$global:r0Rows;Rows=@(Import-Csv $mainCsvPath)
        Summary=@(Import-Csv "$liveFolder/M365_ExecutiveSummary_$ts.csv");Requests=$global:CaTest.Trace
        Facts=$_reportView.Facts;Plan=$_reportView.Plan;Live=$liveReports;Reproduce=$repro;ArchiveFacts=$checks.Facts}
    ConvertTo-Json -InputObject $data -Depth 85 -Compress -WarningAction Stop | Set-Content -LiteralPath $Result
} catch {
    $streams | Where-Object { $_ -is [Management.Automation.WarningRecord] } | Select-Object -Last 6 | Out-Host
    [Console]::Error.WriteLine("$($_.Exception.Message) $($_.ScriptStackTrace)")
    exit 1
} finally {
    if ($privatePath -and (Split-Path $privatePath -Leaf) -match '^review-[0-9a-f]{32}$' -and
        (Test-Path -LiteralPath $privatePath) -and !(Get-Item -LiteralPath $privatePath).LinkType) {
        foreach ($dir in Get-ChildItem -LiteralPath $privatePath -Directory) {
            if ($dir.LinkType -or $dir.Name -notmatch '^[0-9a-f]{32}$') { continue }
            $archive=Join-Path $dir.FullName 'archive'
            if ([IO.Directory]::Exists($archive) -and !(Get-Item -LiteralPath $archive).LinkType) {
                foreach($file in Get-ChildItem -LiteralPath $archive -File){
                    if ($file.LinkType -or $file.Name -notmatch '^M365_[A-Za-z]+_20261223_120000\.(csv|xlsx|docx|html|txt)$') { throw 'Unexpected test archive item.' }
                    $file.IsReadOnly=$false
                    $file.Delete()
                }
                [IO.Directory]::Delete($archive)
            }
            foreach ($leaf in 'ConsultantReview.xlsx','manifest.json','manifest.sha256') { [IO.File]::Delete((Join-Path $dir.FullName $leaf)) }
            [IO.Directory]::Delete($dir.FullName)
        }
        [IO.Directory]::Delete($privatePath)
    }
}
