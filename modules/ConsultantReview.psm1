# Requires the orchestrator's existing Helpers exports Get-WinningRecommendation
# and ConvertTo-CsvLine. Do not reload Helpers and replace its run logger.
# Private, audit-only capture. No workbook data or answers enter the engine.
$script:required = [ordered]@{
    LicenseOptimization='csv'; SkuInventory='csv'; ExecutiveSummary='csv'; OptimizationSummary='txt'
    OptimizationHeatmap='html'; RemediationPlan='html'; LicenseAssessment='xlsx'
    AssessmentReport='docx'; RemediationProposal='docx'
}
$script:optional = @{LicenseGroups='csv'; ServicePlanDetail='csv'; CopilotTrend='csv'}

function Get-ReviewDigest([string]$Text) {
    [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($Text)))
}

function Assert-ReviewLocalPath([string]$Path) {
    if (!$IsWindows -or $Path -notmatch '^[a-z]:[\\/]' -or $Path.Substring(2) -match '[:*?"<>|~\x00-\x1f]|[. ](?:[\\/]|$)' -or
        $Path -match '[\\/](OneDrive[^\\/]*|Dropbox|Google Drive|iCloudDrive|Box)([\\/]|$)' -or
        [IO.DriveInfo]::new($Path).DriveType -ne 'Fixed') { throw 'A local, unsynced path is required.' }
    $full = [IO.Path]::TrimEndingDirectorySeparator([IO.Path]::GetFullPath($Path))
    if ($full.Length -le 3) { throw 'A dedicated directory is required.' }
    foreach ($sync in $env:OneDrive,$env:OneDriveConsumer,$env:OneDriveCommercial) {
        if ($sync -and ($full+'\').StartsWith($sync.TrimEnd('\')+'\', [StringComparison]::OrdinalIgnoreCase)) {
            throw 'Synchronized paths are unsupported.'
        }
    }
    for ($cursor=$full; $cursor; $cursor=[IO.Path]::GetDirectoryName($cursor)) {
        try {
            if ([IO.File]::GetAttributes($cursor) -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked paths are unsupported.' }
        } catch [IO.DirectoryNotFoundException],[IO.FileNotFoundException] { continue }
    }
    $full
}

function Assert-LoaPrivateItem([string]$Path) {
    $item=Get-Item -LiteralPath $Path -Force -ErrorAction Stop
    if ($item.LinkType -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Linked private item.' }
    $acl=[IO.FileSystemAclExtensions]::GetAccessControl($item)
    $me=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $trusted=@($me,'S-1-5-18','S-1-5-32-544')
    if ($acl.GetOwner([Security.Principal.SecurityIdentifier]).Value -notin $trusted) { throw 'Untrusted review directory owner.' }
    foreach ($rule in $acl.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        if ($rule.AccessControlType -eq 'Allow' -and $rule.IdentityReference.Value -notin $trusted) {
            throw 'Choose a restricted local review directory.'
        }
    }
}

function Get-ReviewContract($Source) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        if ((Get-LoaMemoryReviewCapability) -ne 1) { throw 'Unsupported consultant review host schema.' }
        $inventory=Get-LoaMemoryInventory
        return @{scenarioFiles=@($inventory.Keys|Where-Object {$_ -like 'scenarios/*'})}
    }
    $manifest=Get-Content -LiteralPath "$Source/packaging/loa-runtime-contract.json" -Raw -ErrorAction Stop | ConvertFrom-Json -AsHashtable
    $cap=$manifest.capabilities.consultantReview
    if ($manifest.schemaVersion -isnot [long] -or $manifest.schemaVersion -ne 2 -or
        $manifest.memorySourceVersion -isnot [long] -or $manifest.memorySourceVersion -ne 1 -or
        $manifest.capabilities.Count -ne 1 -or $cap.Count -ne 3 -or $cap.version -isnot [long] -or $cap.version -ne 1 -or
        $cap.privateSchema -isnot [long] -or $cap.privateSchema -ne 1 -or $cap.module -cne 'modules/ConsultantReview.psm1' -or
        $manifest.moduleFiles -cnotcontains $cap.module -or $manifest.moduleFiles -cnotcontains 'modules/ReportReproduce.psm1') {
        throw 'Unsupported consultant review host schema.'
    }
    $manifest
}

function Get-LoaReviewInput([string]$Source) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        $result=[ordered]@{}
        $inventory=Get-LoaMemoryInventory
        foreach ($name in ($inventory.Keys|Sort-Object)) { $result[$name]=$inventory[$name] }
        return $result
    }
    $paths=@('Invoke-M365LOA.ps1','Invoke-LOAReportRegeneration.ps1','LOA-Engagement.json','packaging/loa-runtime-contract.json')
    $pending=[Collections.Generic.Stack[string]]::new()
    foreach ($dir in 'modules','scenarios','report','postprocess','assets','data','remediation') {
        $base=Join-Path $Source $dir
        if (Test-Path -LiteralPath $base) { $pending.Push($base) }
    }
    while ($pending.Count) {
        $folder=$pending.Pop()
        if ((Get-Item -LiteralPath $folder).Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked source.' }
        foreach ($item in Get-ChildItem -LiteralPath $folder -ErrorAction Stop | Sort-Object Name) {
            if ($item.PSIsContainer) {
                if ($item.Name -ne 'node_modules') { $pending.Push($item.FullName) }
            } elseif ($item.Extension -in '.ps1','.psm1','.js','.json','.csv','.jpg','.png','.jpeg','.html','.xml','.css','.psd1','.docx','.dotx','.svg','.txt','.md','.ttf','.otf','.woff','.woff2') {
                $paths+=[IO.Path]::GetRelativePath($Source,$item.FullName).Replace('\','/')
            }
        }
    }
    $result=[ordered]@{}
    foreach ($name in $paths) {
        $file=Join-Path $Source $name
        $result[$name]=if ([IO.File]::Exists($file)) {
            if ([IO.File]::GetAttributes($file) -band [IO.FileAttributes]::ReparsePoint) { throw 'Linked source file.' }
            (Get-FileHash -LiteralPath $file).Hash
        }
    }
    $result
}

function Get-LoaReviewEngine($Source,$Profile) {
    $excel=Get-Module ImportExcel | Select-Object -First 1
    $engines=@{PowerShell=$PSVersionTable.PSVersion.ToString(); Docx=$null; EPPlusHash=$null}
    if ($excel) {
        $engines.ImportExcel=$excel.Version.ToString()
        $engines.ImportExcelHash=(Get-FileHash -LiteralPath $excel.Path).Hash
    }
    if ('OfficeOpenXml.ExcelPackage' -as [type]) {
        $engines.EPPlusHash=(Get-FileHash -LiteralPath ([OfficeOpenXml.ExcelPackage].Assembly.Location)).Hash
    }
    if ($Profile -eq 'Secure') { return $engines }
    $entry=Join-Path $Source 'report/generate-report.js'
    if ((Test-Path -LiteralPath $entry) -and (Get-Command node -CommandType Application -ErrorAction SilentlyContinue)) {
        # Resolve like the report script without executing the package.
        $resolved=& node -e "const r=require('node:module').createRequire(process.argv[1]);try{console.log(r.resolve('docx'))}catch{process.exit(1)}" $entry 2>$null
        if ($LASTEXITCODE -eq 0 -and $resolved) {
            $engines.DocxEntryHash=(Get-FileHash -LiteralPath $resolved).Hash
            for ($dir=[IO.FileInfo]::new($resolved).Directory; $dir; $dir=$dir.Parent) {
                $package=Join-Path $dir.FullName 'package.json'
                if (![IO.File]::Exists($package)) { continue }
                $meta=Get-Content -LiteralPath $package -Raw | ConvertFrom-Json
                if ($meta.name -eq 'docx') {
                    $engines.Docx=$meta.version
                    $engines.DocxPackageHash=(Get-FileHash -LiteralPath $package).Hash
                    break
                }
            }
        }
    }
    $engines
}

function New-LoaPrivateDirectory([string]$Path) {
    $acl=[Security.AccessControl.DirectorySecurity]::new()
    $acl.SetAccessRuleProtection($true,$false)
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new($sid,'FullControl','ContainerInherit,ObjectInherit','None','Allow'))
    $dir=[IO.FileSystemAclExtensions]::CreateDirectory($acl,$Path)
    if (!( [IO.FileSystemAclExtensions]::GetAccessControl($dir)).AreAccessRulesProtected) { throw 'Private ACL unavailable.' }
}

function Assert-LoaReviewRoot([string]$Root,[string]$Archive,[string]$ScriptRoot) {
    <# .SYNOPSIS
    Check the opt-in host and disjoint local folders before a connection or write.
    #>
    if ($ScriptRoot) { $null=Get-ReviewContract $ScriptRoot }
    $privatePath = Assert-ReviewLocalPath $Root
    $publicPath = Assert-ReviewLocalPath $Archive
    if ([IO.Directory]::Exists($privatePath)) { Assert-LoaPrivateItem $privatePath }
    for ($cursor=$privatePath; $cursor; $cursor=[IO.Path]::GetDirectoryName($cursor)) {
        if (Test-Path -LiteralPath (Join-Path $cursor '.git') -ErrorAction Stop) { throw 'Review storage must be outside source control.' }
    }
    foreach ($path in $privatePath,$publicPath) {
        if ([IO.File]::Exists($path)) { throw 'Expected a directory.' }
    }
    if (($privatePath+'\').StartsWith($publicPath+'\',[StringComparison]::OrdinalIgnoreCase) -or
        ($publicPath+'\').StartsWith($privatePath+'\',[StringComparison]::OrdinalIgnoreCase)) {
        throw 'Review storage must be separate from audit output.'
    }
}

function Get-ReviewArchiveInventory($Archive,$Stamp,[switch]$BeforeRun,[switch]$Secure,[string]$Deliverables) {
    $files = [ordered]@{}
    foreach ($types in $script:required,$script:optional) {
        foreach ($kind in $types.Keys) {
            $name = "M365_${kind}_$Stamp.$($types[$kind])"
            if ($Secure -and $types[$kind] -eq 'docx') { continue }
            $from=if ($Deliverables -and $types[$kind] -in 'html','xlsx') {$Deliverables} else {$Archive}
            $path = Join-Path $from $name
            $files[$name] = $null
            if (Test-Path -LiteralPath $path -ErrorAction Stop) {
                if ($BeforeRun) { throw 'A stamped file predates this run.' }
                $file = Get-Item -LiteralPath $path -Force -ErrorAction Stop
                if ($file.PSIsContainer -or $file.LinkType -or !$file.Length -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw 'Invalid archive file.'
                }
                $files[$name] = (Get-FileHash -LiteralPath $path -ErrorAction Stop).Hash
            } elseif (!$BeforeRun -and $script:required.Contains($kind)) {
                # Diagnostic only. Another run's file can never fill this gap.
                $errorInfo=[IO.FileNotFoundException]::new('Incomplete original archive.')
                $errorInfo.Data['ReviewFailure']='MissingReport'
                # A Standard folder may legitimately contain other audits.
                if ($Secure -and $Deliverables -and $from -eq $Deliverables -and [IO.Directory]::Exists($from)) {
                    $other=Get-ChildItem -LiteralPath $from -File -Filter "M365_$($kind)_*.$($types[$kind])" -ErrorAction Stop |
                        Where-Object { $_.BaseName -match "^M365_$($kind)_(\d{8}_\d{6})$" -and $Matches[1] -ne $Stamp } |
                        Select-Object -First 1
                    if ($other) { $errorInfo.Data['ReviewFailure']='DifferentStamp' }
                }
                throw $errorInfo
            }
        }
    }
    $files
}

function New-LoaReviewRun([string]$ScriptRoot,[string]$RunStamp,[hashtable]$Settings=@{},[string]$Archive) {
    <# .SYNOPSIS
    Make an in-memory run identity and collect provenance without writing to disk.
    #>
    $ErrorActionPreference='Stop'
    if ($RunStamp -cnotmatch '^\d{8}_\d{6}$') { throw 'Invalid run stamp.' }
    if ($Settings.OutputProfile -isnot [string] -or $Settings.OutputProfile -cnotin 'Standard','Secure' -or
        ($Settings.OutputProfile -eq 'Secure' -and $Settings.AssessmentTextMode -cne 'Reviewed')) { throw 'Review requires Standard or Reviewed Secure output.' }
    if ($Archive) { $null=Get-ReviewArchiveInventory $Archive $RunStamp -BeforeRun }
    $contract=Get-ReviewContract $ScriptRoot
    $inputs=Get-LoaReviewInput $ScriptRoot
    $code = [ordered]@{}
    $files = @('Invoke-M365LOA.ps1','packaging/loa-runtime-contract.json','postprocess/M365-AssessmentDoc.ps1',
        'postprocess/M365-RemediationDoc.ps1','report/generate-report.js','report/remediation-doc.js','report/docx-brand.js') +
        $contract.moduleFiles + $contract.scenarioFiles + $contract.reportScripts + $contract.dataFiles
    if ($Settings.OutputProfile -eq 'Secure') {
        $files=if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') { $inputs.Keys } else {
            @('Invoke-M365LOA.ps1','packaging/loa-runtime-contract.json')+$contract.moduleFiles+$contract.scenarioFiles+$contract.reportScripts+$contract.dataFiles
        }
    }
    foreach ($name in $files) {
        if (!$inputs[$name]) { throw 'Required source missing.' }
        $code[$name]=$inputs[$name]
    }
    $templates = [ordered]@{}
    foreach ($name in $inputs.Keys) {
        if ($Settings.OutputProfile -eq 'Standard' -and !$code.Contains($name)) { $templates[$name]=$inputs[$name] }
    }
    $options = [ordered]@{IncludeReviewNames=($Settings.IncludeReviewNames -is [bool] -and $Settings.IncludeReviewNames)}
    foreach ($field in 'Period','WordStyle','AssessmentTextMode','OutputProfile','AuditLogWaitMinutes','AuditLogMaxInFlight',
        'PowerPlatformAuditCoverageConfirmed','SignInMaxConcurrency','MaxArchiveMailboxes','InactiveSignInDays','SkipEXO','SkipPbiActivity','SkipCompliance','SkipAuditLog','SkipArchiveSize','KeepHashedUPNs') {
        $options[$field]=[string]$Settings[$field]
    }
    @{
        Schema=1; Profile=$Settings.OutputProfile; RunKey=[guid]::NewGuid().ToString('N'); Stamp=$RunStamp
        Engine=$PSVersionTable.PSVersion.ToString(); Settings=$options; Templates=$templates; Code=$code
        Producers=@($contract.scenarioFiles | ForEach-Object { [IO.Path]::GetFileName($_) })
        Source=$ScriptRoot; Inputs=$inputs; Index=@{}; Invalid=$false
    }
}

function Add-LoaReviewOccurrence($Run,$Row,$Recommendations,$Trace,[string]$Status,$Context,$AvailableData,[bool]$SharePointLoaded,$Layout,$TrialProducts) {
    <# .SYNOPSIS
    Project the final in-memory findings without retaining customer text in the manifest.
    #>
    $ErrorActionPreference='Stop'
    $cards = @($Recommendations | Where-Object { $null -ne $_ })
    $upn = [string]$Row.'User Principal Name'
    if (!$upn -or $Run.Index.ContainsKey($upn) -or $Trace.Count -ne $cards.Count) { throw 'Ambiguous row.' }
    $account=[guid]::NewGuid().ToString('N')
    $winner = Get-WinningRecommendation -Recommendations $Recommendations
    $parts = @(([string]$Row.'Assessment Details') -split ' \| ')
    $tags = @(foreach ($card in $cards) { if ($card.Tag) { $card.Tag } })
    if (($tags -join '; ') -cne [string]$Row.'All Tags') { throw 'Tag mismatch.' }
    $ready = $Status -ceq 'Reviewed' -and $tags.Count -gt 0 -and $parts.Count -eq $tags.Count -and
        ![string]::IsNullOrWhiteSpace($Row.'Assessment Summary') -and @($parts -match '^\s*$').Count -eq 0
    $identities=[Collections.Generic.HashSet[object]]::new([Collections.Generic.ReferenceEqualityComparer]::Instance)
    $ordinal=0
    $findings = @(for ($i=0; $i -lt $cards.Count; $i++) {
        $card=$cards[$i]
        $source=$Trace[$i]
        if (!$identities.Add($card) -or $source.Position -ne $i+1 -or ![object]::ReferenceEquals($source.Card,$card) -or
            $Run.Producers -cnotcontains $source.Producer) { throw 'Incomplete producer trace.' }
        $slot=if ($card.Tag) { $ordinal++; $ordinal }
        $facts=[ordered]@{}
        $reason='Unclassified'
        $dimension='Unknown'
        $complete=$null
        $presentation=$card.Metadata.Presentation
        switch ($source.Producer) {
            '245-SharePointMismatch.ps1' {
                $reason='Plan2Need'; $dimension='SharePoint'
                # False leaves the desktop question open. It is about a suite, so the standalone license never has it.
                $facts.DesktopMeasured=($AvailableData -contains 'M365AppUsageData') -or
                    ([string]$card.Text).StartsWith('Holds SharePoint Online (Plan 2),',[StringComparison]::Ordinal)
                # ActivityData can come from an unrelated workload. Missing counts cannot prove zero.
                $complete=$SharePointLoaded -and $AvailableData -contains 'ActivityData' -and $null -ne $Context.SharePoint
                foreach ($column in 'Viewed Or Edited File Count','Shared Internally File Count','Shared Externally File Count','Visited Page Count') {
                    if (!$Context.SharePoint -or [string]$Context.SharePoint.$column -notmatch '^[0-9]+$') { $complete=$false }
                }
                $facts.ReportLoaded=$SharePointLoaded
                $facts.HasRow=$null -ne $Context.SharePoint
                $facts.FileActivity=if ($complete) { $Context.SPTotal }
            }
            '105-TeamsPhone.ps1' {
                if ($card.Tag -eq 'TEAMS_PHONE') {
                    $reason='PhoneRoute'; $dimension='Voice'
                    $complete=$presentation.Measured
                    $facts.NumberProtection=$source.Facts.NumberProtection
                    $facts.ZeroMinute=[bool]$presentation.ZeroMinute
                    foreach ($key in 'Live','Calls','Days','Direct') { $facts[$key]=$presentation[$key] }
                }
            }
            '174-PowerBiPpuAccessReview.ps1' {
                $reason='PremiumAccess'; $dimension='PowerBI'
                $complete=$presentation.Complete
                $facts.Days=$presentation.Days
            }
        }
        foreach ($value in @($facts.Values)+@($complete)) {
            if ($null -ne $value -and $value -isnot [bool] -and $value -isnot [int] -and $value -isnot [long]) { throw 'Invalid review fact.' }
        }
        $entry=[ordered]@{
            OccurrenceKey=[guid]::NewGuid().ToString('N'); RunKey=$Run.RunKey; AccountKey=$account
            Producer=$source.Producer; Position=$i+1; DisplayOrdinal=$slot; Tag=$card.Tag
            CardHash=Get-ReviewCanonicalHash $card
            Winner=[object]::ReferenceEquals($winner,$card); Confidence=$card.Confidence
            DetailHash=$(if ($ready -and $slot) { Get-ReviewDigest $parts[$slot-1] })
            Branch=$card.Tag; Reason=$reason; Dimension=$dimension; SourceComplete=$complete; Facts=$facts
            Financial=[ordered]@{ AccountKey=$account; Tier=$card.Tier; Priority=$card.Priority
                Savings=$card.Savings; ComplianceCost=$card.ComplianceCost }
        }
        # The single priced compliance finding can be qualified only for the
        # exact excluded group. Replacements, combined legs and holds stay open.
        if ($source.CaDependency -and $cards.Count -eq 1 -and $entry.Confidence -ceq 'Review' -and
            $card.Savings -eq 0 -and $card.ComplianceCost -gt 0 -and
            (Test-ReviewCaEvidence $source.CaDependency $entry $source.CaAccountRef)) {
            $account=$source.CaDependency.AccountRef
            $entry.AccountKey=$entry.Financial.AccountKey=$account
            $entry.Reason='CaMembership'
            $entry.Dimension='General'
            $entry.SourceComplete=$false
            $entry.CaEvidence=$source.CaDependency.Clone()
        }
        $entry
    })
    $Run.Index[$upn]=@{ Source=$Row; Details=[string]$Row.'Assessment Details'; Tags=[string]$Row.'All Tags'; Record=[ordered]@{
        AccountKey=$account; DisplayReady=$ready; Status=$Status
        ScopeGaps=@(foreach ($marker in $script:scopeMarkers) {
            if ($Context.MissingDataSources -contains $marker) { $marker }
        })
        SummaryHash=Get-ReviewDigest $Row.'Assessment Summary'; Findings=$findings
    }}
    if ($ready -and @($findings|Where-Object Reason -CNE 'Unclassified').Count) {
        $record=$Run.Index[$upn].Record
        if (!$Layout.Parts) { $record.DisplayIssue='NoLayout';return }
        try {
            $normalized=$Row.PSObject.Copy()
            Set-LoaReviewedEvidence $normalized $Run.Settings.Period $TrialProducts
            $record.Slots=New-ReviewSlots $record $normalized $Layout
            if (!$record.Slots) { $record.DisplayIssue='UnalignedSummary' }
        } catch { $record.DisplayIssue='UnsupportedLayout' }
    }
}


function Get-ReviewBoundRow($Run,$Rows,$Archive) {
    $columns=$Rows[0].PSObject.Properties.Name
    $path=Join-Path $Archive "M365_LicenseOptimization_$($Run.Stamp).csv"
    $reader=[IO.File]::OpenText($path)
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    try {
        $header=($columns | ForEach-Object { '"'+$_+'"' }) -join ','
        if ($reader.ReadLine() -cne $header) { throw 'Header mismatch.' }
        $i=0
        foreach ($row in $Rows) {
            $name=[string]$row.'User Principal Name'
            $entry=$Run.Index[$name]
            if (!$seen.Add($name) -or ![object]::ReferenceEquals($row,$entry.Source)) { throw 'Row binding failed.' }
            if ($entry.Record.SummaryHash -cne (Get-ReviewDigest $row.'Assessment Summary') -or
                ![string]::Equals($entry.Details,[string]$row.'Assessment Details',[StringComparison]::Ordinal) -or
                ![string]::Equals($entry.Tags,[string]$row.'All Tags',[StringComparison]::Ordinal)) { throw 'Display drift.' }
            # Match the exact exporter serialization, including quoted multiline fields.
            $line=ConvertTo-CsvLine -Row $row -Columns $columns
            $buffer=[char[]]::new($line.Length)
            if ($reader.ReadBlock($buffer,0,$buffer.Length) -ne $line.Length -or
                ![string]::Equals([string]::new($buffer),$line,[StringComparison]::Ordinal) -or
                ![string]::Equals($reader.ReadLine(),'',[StringComparison]::Ordinal)) { throw 'Row mismatch.' }
            $i++
            $entry.Record.Row=$i
            $entry.Record.RowHash=Get-ReviewDigest $line
            $entry.Record
        }
        if (!$reader.EndOfStream) { throw 'Unexpected rows.' }
    } finally { $reader.Dispose() }
}

function Assert-ReviewPermission([IO.DirectoryInfo]$Directory) {
    $sid=[Security.Principal.WindowsIdentity]::GetCurrent().User
    $actual=[IO.FileSystemAclExtensions]::GetAccessControl($Directory)
    $rules=$actual.GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])
    if (!$actual.AreAccessRulesProtected -or $rules.Count -ne 1 -or $rules[0].IdentityReference -ne $sid -or
        $rules[0].AccessControlType -ne 'Allow' -or ($Directory.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'Review storage not private.'
    }
}

# Reconcile the same three sources as the audit's UPN union. Never write the keys.
# A deleted flag can be stale. Even one missing directory account holds the run.
function Get-ReviewExclusionCount($Inventory,$Lookups,$UsageReports,$Index,$Skipped) {
    $LoadStatus=$UsageReports.ReportLoadStatus
    $directory=$Inventory.LkpUserObj
    if ($directory -isnot [Collections.IDictionary] -or !$Index.Count -or
        $Inventory.TotalUserCount -isnot [int] -or $Inventory.TotalUserCount -ne $Index.Count -or
        $directory.Count -ne $Index.Count -or $Inventory.AllUPNs.Count -ne $Index.Count -or
        $LoadStatus.activeUserDetail -isnot [bool] -or !$LoadStatus.activeUserDetail -or
        $LoadStatus.m365AppDetail -isnot [bool] -or !$LoadStatus.m365AppDetail) { return }
    $assessed=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($key in $Inventory.AllUPNs) {
        if (!$key -or !$assessed.Add($key) -or !$directory.Contains($key) -or !$Index.Contains($key)) { return }
    }
    $outside=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $deleted=0
    # A report can contain only former users. Require a directory match
    # across the union while reconciling every raw row in both feeds.
    $matched=$false
    foreach ($source in 'ActiveUser','M365App') {
        $feed=$Lookups[$source]
        if ($feed -isnot [Collections.IDictionary]) { return }
        # A download can succeed while the identity column is missing. Require
        # the raw rows to reconcile with the lookup, including valid empty feeds.
        $raw=$UsageReports[$source+'Detail']
        if ($null -eq $raw) { return }
        $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($row in $raw) {
            $name=([string]$row.'User Principal Name').Trim().ToLower()
            if (!$name -or !$feed.Contains($name)) { return }
            [void]$seen.Add($name)
        }
        if ($seen.Count -ne $feed.Count) { return }
        foreach ($entry in $feed.GetEnumerator()) {
            $key=$entry.Key
            if ($null -eq $entry.Value) { return }
            if ($assessed.Contains($key)) { $matched=$true; continue }
            # Do not accept concealed identifiers or a padded duplicate of an assessed key.
            if ($key -notmatch '^[^@\s]+@[^@\s]+$') { return }
            if ($outside.Add($key) -and $source -eq 'ActiveUser' -and
                $entry.Value.'Is Deleted' -in 'True','Yes') { $deleted++ }
        }
    }
    if ($matched -and $outside.Count -eq $Skipped) {
        [ordered]@{Directory=$assessed.Count;Deleted=$deleted;ReportOnly=($Skipped-$deleted)}
    }
}

# Receipts predating the breakdown cannot establish why a row was skipped.
function Test-ReviewPopulation($Manifest) {
    if ($Manifest.PopulationComplete -isnot [bool] -or !$Manifest.PopulationComplete -or $Manifest.Failed) { return $false }
    if (!$Manifest.Contains('Exclusions')) {
        return ($Manifest.Skipped -is [int] -or $Manifest.Skipped -is [long]) -and $Manifest.Skipped -eq 0 -and
            ($Manifest.Failed -is [int] -or $Manifest.Failed -is [long]) -and
            ($Manifest.Attempted -is [int] -or $Manifest.Attempted -is [long]) -and $Manifest.Attempted -eq $Manifest.Accounts.Count
    }
    $proof=$Manifest.Exclusions
    if ($Manifest.QueueVersion -notin 2,3 -or $proof -isnot [Collections.IDictionary]) { return $false }
    foreach ($n in $Manifest.Attempted,$Manifest.Failed,$Manifest.Skipped,$proof.Directory,$proof.Deleted,$proof.ReportOnly) {
        if (($n -isnot [int] -and $n -isnot [long]) -or $n -lt 0 -or $n -gt [int]::MaxValue) { return $false }
    }
    return $Manifest.Skipped -gt 0 -and $proof.Directory -eq $Manifest.Accounts.Count -and
        $Manifest.Skipped -eq ($proof.Deleted+$proof.ReportOnly) -and
        $Manifest.Attempted -eq ($proof.Directory+$Manifest.Skipped)
}

function Complete-LoaReviewRun {
    <# .SYNOPSIS
    Bind the validated outputs and publish a new private record once.
    #>
    param($Run,[string]$Root,[string]$Archive,[string]$Deliverables,$Rows,$Scenarios,[int]$Attempted,
        [int]$Skipped,[int]$Failed,[int]$ScenarioErrors,[string]$DisplayMode,[hashtable]$TenantContext,$Snapshot,$Inventory,$UsageReports)
    $ErrorActionPreference='Stop'
    if ($Run.Invalid -or !$Rows.Count -or $Rows.Count -ne $Run.Index.Count -or $ScenarioErrors -or
        $Failed -lt 0 -or $Skipped -lt 0 -or $Attempted -ne ($Rows.Count+$Failed+$Skipped) -or $DisplayMode -ne 'Reviewed' -or
        $Run.RunKey -cnotmatch '^[a-f0-9]{32}$' -or $Run.Profile -cnotin 'Standard','Secure' -or
        !$Scenarios.Count -or (Compare-Object $Run.Producers @($Scenarios._SourceFile) -CaseSensitive)) {
        throw 'Review capture incomplete.'
    }
    Assert-LoaReviewRoot $Root $Archive
    $inputs=Get-LoaReviewInput $Run.Source
    if ((ConvertTo-Json $inputs -Compress) -cne (ConvertTo-Json $Run.Inputs -Compress)) { throw 'Review source changed during capture.' }
    $secure=$Run.Profile -eq 'Secure'
    if ($secure) {
        $Deliverables=Assert-ReviewLocalPath $Deliverables
        Assert-LoaReviewRoot $Root $Deliverables
        if (!$Snapshot) { throw 'Incomplete Secure audit.' }
    } elseif ($Deliverables) { throw 'Unexpected alternate source.' }
    $files=Get-ReviewArchiveInventory $Archive $Run.Stamp -Secure:$secure -Deliverables $Deliverables
    # Identify missing or misdated reports first, then reject any extra entries.
    if ($secure -and @(Get-ChildItem -LiteralPath $Deliverables -Force).Count -ne 3) { throw 'Incomplete Secure audit.' }
    $accounts=@(Get-ReviewBoundRow -Run $Run -Rows $Rows -Archive $Archive)
    $Run.Settings.AuditLogConfirmedFamilies=[string[]]@(foreach ($family in $TenantContext.AuditLogConfirmedFamilies) {
        if ([string]::IsNullOrWhiteSpace($family)) { continue }
        if ($family -cnotin 'flow','copilot','powerapps') { throw 'Unknown audit evidence family.' }
        $family
    })
    $engines=Get-LoaReviewEngine $Run.Source $Run.Profile
    foreach ($field in 'PowerShell','Docx','ImportExcel','DocxEntryHash','DocxPackageHash','EPPlusHash','ImportExcelHash') {
        if ($secure -and $field -like 'Docx*') { continue }
        if (!$engines[$field]) { throw 'Missing review engine provenance.' }
    }
    $record=[ordered]@{
        Schema=$Run.Schema; QueueVersion=2; RunKey=$Run.RunKey; Stamp=$Run.Stamp; Profile=$Run.Profile
        Settings=$Run.Settings; Engine=$Run.Engine; Engines=$engines; Code=$Run.Code; Templates=$Run.Templates
        Attempted=$Attempted; Skipped=$Skipped; Failed=$Failed; PopulationComplete=($Failed -eq 0)
        SourceGaps=@(Get-ReviewSourceGap -Tenant $TenantContext -Settings $Run.Settings)
        Files=$files; Accounts=$accounts
    }
    if ($Skipped -and !$Failed) {
        $proof=Get-ReviewExclusionCount $Inventory $TenantContext.Lookups $UsageReports $Run.Index $Skipped
        if ($proof) { $record.Exclusions=$proof } else { $record.PopulationComplete=$false }
    }
    if ($Snapshot) {
        $reportRoot=if ($secure) {$Deliverables} else {$Archive}
        $report=Join-Path $reportRoot "M365_RemediationPlan_$($Run.Stamp).html"
        $record.Safety=New-ReviewSafetyLedger $Snapshot $accounts $Rows (Read-ReviewPlan $report)
    }
    $binding=Get-ReviewCaBinding $record
    if ($binding) {
        $record.QueueVersion=3
        $record.CaBinding=$binding
    }
    $json=ConvertTo-Json -InputObject $record -Depth 18 -Compress -WarningAction Stop
    $rootPath=Assert-ReviewLocalPath $Root
    if (![IO.Directory]::Exists($rootPath)) { New-LoaPrivateDirectory $rootPath }
    Assert-LoaReviewRoot $rootPath $Archive
    $dest=Join-Path $rootPath $Run.RunKey
    $pending=Join-Path $rootPath ('.pending-'+[guid]::NewGuid().ToString('N'))
    if ([IO.Directory]::Exists($dest) -or (Test-Path -LiteralPath $pending)) { throw 'Review collision.' }

    $copies=Join-Path $pending 'archive'
    $owned=[Collections.Generic.List[string]]::new()
    try {
        New-LoaPrivateDirectory $pending
        Assert-ReviewPermission ([IO.DirectoryInfo]::new($pending))
        $null=[IO.Directory]::CreateDirectory($copies)
        foreach ($name in $files.Keys) {
            if (!$files[$name]) { continue }
            $copy=Join-Path $copies $name
            $owned.Add($copy)
            $from=if ($secure -and $name -match '\.(xlsx|html)$') {$Deliverables} else {$Archive}
            Copy-Item -LiteralPath (Join-Path $from $name) -Destination $copy -ErrorAction Stop
            if ((Get-FileHash -LiteralPath $copy).Hash -cne $files[$name]) { throw 'Original changed during capture.' }
            [IO.File]::SetAttributes($copy,[IO.FileAttributes]::ReadOnly)
        }
        # Reconcile the actual private copy before committing its receipt.
        $null=Get-ReviewBoundRow -Run $Run -Rows $Rows -Archive $copies
        [IO.File]::WriteAllText((Join-Path $pending 'manifest.json'),$json)
        [IO.File]::WriteAllText((Join-Path $pending 'manifest.sha256'),(Get-ReviewDigest $json))
        # Windows scanners can briefly hold a new file without delete sharing.
        for ($attempt=0; ; $attempt++) {
            try { [IO.Directory]::Move($pending,$dest); break }
            catch [IO.IOException],[UnauthorizedAccessException] {
                if ($attempt -ge 8 -or ($_.Exception.HResult -band 65535) -notin 5,32 -or (Test-Path -LiteralPath $dest)) { throw }
                Start-Sleep -Milliseconds (50 * ($attempt+1))
                $null=Assert-ReviewLocalPath $copies
                Assert-ReviewPermission ([IO.DirectoryInfo]::new($pending))
            }
        }
    } catch {
        $failure=$_
        try {
            # Never recursively remove a substituted path or an unexpected file.
            $null=Assert-ReviewLocalPath $copies
            foreach ($copy in $owned) {
                if ([IO.File]::Exists($copy) -and !([IO.FileInfo]::new($copy).LinkTarget)) {
                    [IO.File]::SetAttributes($copy,[IO.FileAttributes]::Normal)
                    [IO.File]::Delete($copy)
                }
            }
            if ([IO.Directory]::Exists($copies)) { [IO.Directory]::Delete($copies) }
            if ([IO.Directory]::Exists($pending)) {
                foreach ($file in 'manifest.json','manifest.sha256') { [IO.File]::Delete((Join-Path $pending $file)) }
                [IO.Directory]::Delete($pending)
            }
        } catch { Write-Warning 'Private review staging cleanup incomplete.' }
        throw $failure
    }
    $dest
}

function Assert-LoaReviewArchive([string]$Folder,[string]$Archive,[string]$RunKey) {
    <# .SYNOPSIS
    Check drift against an operator-controlled original and private receipt.
    #>
    $ErrorActionPreference='Stop'
    $selfContained=[IO.Path]::GetFullPath($Archive) -eq [IO.Path]::GetFullPath((Join-Path $Folder 'archive'))
    if (!$selfContained) { Assert-LoaReviewRoot $Folder $Archive }
    else { $null=Assert-ReviewLocalPath $Folder }
    Assert-ReviewPermission ([IO.DirectoryInfo]::new($Folder))
    $path=Assert-ReviewLocalPath (Join-Path $Folder 'manifest.json')
    $receipt=Assert-ReviewLocalPath (Join-Path $Folder 'manifest.sha256')
    Assert-LoaPrivateItem $path
    Assert-LoaPrivateItem $receipt
    if ($RunKey -cnotmatch '^[a-f0-9]{32}$' -or [IO.Path]::GetFileName($Folder) -cne $RunKey -or
        (Get-FileHash -LiteralPath $path).Hash -cne [IO.File]::ReadAllText($receipt)) { throw 'Review manifest mismatch.' }
    $record=[IO.File]::ReadAllText($path)|ConvertFrom-Json -AsHashtable -DateKind String
    if ($record.Schema -ne 1 -or $record.Profile -cnotin 'Standard','Secure' -or ($selfContained -ne ($record.Profile -eq 'Secure')) -or $record.RunKey -cne $RunKey -or
        $record.Stamp -cnotmatch '^\d{8}_\d{6}$') { throw 'Unexpected review identity.' }
    $copies=Assert-ReviewLocalPath (Join-Path $Folder 'archive')
    Assert-LoaPrivateItem $copies
    $privateFiles=Get-ReviewArchiveInventory $copies $record.Stamp -Secure:$selfContained
    $files=if ($selfContained) { $privateFiles } else { Get-ReviewArchiveInventory $Archive $record.Stamp }
    if ($files.Count -ne $record.Files.Count) { throw 'Archive inventory mismatch.' }
    foreach ($name in $files.Keys) {
        if ($privateFiles[$name]) { Assert-LoaPrivateItem (Join-Path $copies $name) }
        if ($privateFiles[$name] -cne $files[$name] -or !$record.Files.Contains($name) -or $record.Files[$name] -cne $files[$name]) { throw 'Archive drift.' }
    }
}
$script:scopeMarkers='EntraCA','EntraCAGeneral','EntraCARisk','EntraCAScopedGeneral','EntraCAScopedRisk','EntraCARoles','EntraRiskCARoles'
$script:reportTokens='ActivityData','ActivationsData','SignInData','M365AppUsageData','EmailAppUsageData',
    'TeamsDeviceData','CopilotData','PstnData','PbiActivityData','AuditLogData','SignInLogDetail'

function Get-ReviewSourceGap($Tenant,$Settings) {
    foreach ($source in $script:reportTokens) {
        if (($source -eq 'AuditLogData' -and $Settings.SkipAuditLog -eq 'True') -or
            ($source -eq 'PbiActivityData' -and $Settings.SkipPbiActivity -eq 'True')) { continue }
        if ($Tenant.AvailableData -notcontains $source) { $source; continue }
        if ($source -eq 'PbiActivityData' -and $Tenant.PbiActivityComplete -eq $false) { $source }
        if ($source -eq 'PstnData' -and (!(Test-PstnDataComplete -Tenant $Tenant) -or
            $Tenant.PstnDirectRoutingLoaded -ne $true -or $Tenant.PstnDirectRoutingComplete -eq $false)) { $source }
    }
}

# Only answer rules approved for the first release. No answer is an authorization
# to publish. The later decision check must verify every dependent action again.
function Get-ReviewProposition($Finding,$Account,$Period,$Gaps) {
    $f=$Finding
    $v=$f.Facts
    if ($f.Reason -ceq 'Unclassified') {
        if ($f.Confidence -ceq 'Review') { return @{Blocked='NoApprovedRule'} }
        return @{Excluded='NoIndependentQuestion'}
    }
    if ($Account.DisplayReady -isnot [bool] -or !$Account.DisplayReady -or $Account.Status -cne 'Reviewed' -or
        $Account.Row -le 0 -or $Account.RowHash -cnotmatch '^[A-F0-9]{64}$' -or
        $Account.SummaryHash -cnotmatch '^[A-F0-9]{64}$' -or $f.DisplayOrdinal -le 0 -or
        $f.DetailHash -cnotmatch '^[A-F0-9]{64}$' -or $Period -cnotmatch '^D(7|30|90|180)$' -or
        $f.Branch -cne $f.Tag -or $f.SourceComplete -isnot [bool] -or $f.Financial.Savings -ne 0 -or
        !(Test-ReviewAmount $f.Financial.Savings) -or !(Test-ReviewAmount $f.Financial.ComplianceCost)) {
        return @{Blocked='IncompleteEvidence'}
    }
    switch -CaseSensitive ("$($f.Producer)/$($f.Tag)/$($f.Dimension)/$($f.Reason)") {
        '110-ComplianceGaps.ps1/CA_COMPLIANCE/General/CaMembership' {
            $parent=Get-ReviewCaInvestigation $f $Account
            if ($f.Confidence -cne 'Review' -or $f.SourceComplete -or !$f.Winner -or
                $Account.Findings.Count -ne 1 -or $f.Financial.ComplianceCost -le 0 -or
                $Account.ScopeGaps -cnotcontains 'EntraCAGeneral' -or
                (($Account.ScopeGaps -ccontains 'EntraCAScopedGeneral') -ne ($f.CaEvidence.Scope -ceq 'Scoped')) -or
                @($Account.ScopeGaps|Where-Object { $_ -cnotin 'EntraCAGeneral','EntraCAScopedGeneral' }).Count) {
                return @{Blocked='ReviewDependency'}
            }
            $p=$f.CaEvidence
            return @{Investigation=$parent;Product='Conditional Access';Priority=110
                Known="Audit $($p.Policy) / $($p.Alias). The exclusion group could not be read."
                Question='Was this account a member of the excluded group at the audit date, including through nested groups?'
                Consequence='Membership could change the compliance estimate. Keep existing protection in place.'
                No='CheckDependencies'}
        }
        '245-SharePointMismatch.ps1/SPO_PLAN_MISMATCH/SharePoint/Plan2Need' {
            if ($f.Confidence -cne 'Review' -or $v.DesktopMeasured -isnot [bool] -or
                $v.ReportLoaded -isnot [bool] -or $v.HasRow -isnot [bool] -or
                ($f.SourceComplete -and (!$v.ReportLoaded -or !$v.HasRow)) -or
                !$v.Contains('FileActivity') -or $f.Financial.ComplianceCost -ne 0) { return @{Blocked='IncompleteEvidence'} }
            if (!$v.DesktopMeasured) { $null=$Gaps.Add('M365AppUsageData') }
            $days=$Period.Substring(1)
            if (!$f.SourceComplete -and $null -eq $v.FileActivity) {
                $null=$Gaps.Add('SharePointActivity')
                $why=if (!$v.ReportLoaded) { 'The report was not loaded.' }
                    elseif (!$v.HasRow) { 'The account row is missing from the report.' }
                    else { 'The activity counters are incomplete or could not be validated.' }
                $known="SharePoint Plan 2 is included. Individual activity could not be verified for the last $days days. $why"
            } elseif ($f.SourceComplete -and ($v.FileActivity -is [int] -or $v.FileActivity -is [long]) -and $v.FileActivity -eq 0) {
                $known="No SharePoint file activity was recorded in the last $days days."
            } else { return @{Blocked='InconsistentActivity'} }
            if (!$v.DesktopMeasured) { $known+=' Desktop app use could not be verified.' }
            return @{
                Priority=3; Product='SharePoint Plan 2'; Known=$known; No='CheckDependencies'
                Question='Does this account still require SharePoint Plan 2 features?'
                Consequence='This clarifies the collaboration requirement. It does not justify a suite change on its own.'
            }
        }
        '105-TeamsPhone.ps1/TEAMS_PHONE/Voice/PhoneRoute' {
            if ($f.Confidence -cne 'Review' -or $v.Live -isnot [bool] -or $v.ZeroMinute -isnot [bool] -or
                $f.Financial.ComplianceCost -ne 0) { return @{Blocked='IncompleteEvidence'} }
            foreach ($value in $v.Direct,$v.Calls) {
                if (($value -isnot [int] -and $value -isnot [long]) -or $value -lt 0) { return @{Blocked='IncompleteEvidence'} }
            }
            if ($v.NumberProtection -isnot [bool]) { return @{Blocked='IncompleteEvidence'} }
            if ($v.NumberProtection -or $Account.Findings.Tag -contains 'NEVER_SIGNED_IN') { return @{Blocked='NumberProtection'} }
            if ($v.Live -or $v.Direct -gt 0) { return @{Excluded='ObservedRouting'} }
            if ($v.Calls -gt 0) { return @{Blocked='CallType'} }
            if ($f.SourceComplete) {
                if (($v.Days -isnot [int] -and $v.Days -isnot [long]) -or $v.Days -lt 1) { return @{Blocked='IncompleteEvidence'} }
                $known="No calls were recorded in the last $($v.Days) days. This does not establish how the line is configured."
            } else {
                $null=$Gaps.Add('PstnData')
                $known='Calling activity was unmeasured or incomplete. The provider arrangement is unknown.'
            }
            if ($v.ZeroMinute) { $known+=' A pay-as-you-go plan is assigned.' }
            return @{
                Priority=2; Product='Teams Phone'; Known=$known; No='CheckDependencies'
                Question='Does an external provider handle calls for this account?'
                Consequence='This clarifies routing only. Number, shared line and service checks remain separate.'
            }
        }
        '174-PowerBiPpuAccessReview.ps1/PBI_PPU_ACCESS_REVIEW/PowerBI/PremiumAccess' {
            if ($f.Confidence -cnotin 'Review','Medium' -or ($v.Days -isnot [int] -and $v.Days -isnot [long]) -or
                $v.Days -lt 1) { return @{Blocked='IncompleteEvidence'} }
            $known="Power BI activity was recorded in the last $($v.Days) days for content that currently requires Premium Per User."
            if (!$f.SourceComplete) {
                $null=$Gaps.Add('PbiActivityData')
                $known+=' The activity log was incomplete.'
            }
            $cost=if ($f.Financial.ComplianceCost -gt 0) { 'The compliance estimate remains conditional.' }
                else { 'The compliance estimate was withheld.' }
            return @{
                Priority=1; Product='Power BI Premium Per User'; Known=$known; No='Reconcile'
                Question='Does this account still need access to this Power BI content?'
                Consequence="$cost Continued need does not prove licence coverage."
                Separate='EntitlementUnverified'
            }
        }
        default { return @{Blocked='NoApprovedRule'} }
    }
}

function Test-ReviewAmount($Value) {
    if ($Value -is [double] -and ![double]::IsFinite($Value)) { return $false }
    ($Value -is [decimal] -or $Value -is [double] -or $Value -is [int] -or $Value -is [long]) -and $Value -ge 0
}

# Bind every issued child to its immutable source. The manifest receipt
# protects the binding itself. A displayed investigation is never an answer.
function Get-ReviewCaBinding($Run) {
    $items=@(foreach ($a in $Run.Accounts) {
        foreach ($f in $a.Findings) {
            if (!$f.Contains('CaEvidence')) { continue }
            [ordered]@{Account=$a.AccountKey;Row=$a.Row;Occurrence=$f.OccurrenceKey;Card=$f.CardHash;Evidence=$f.CaEvidence}
        }
    })
    if ($items.Count) { Get-ReviewCanonicalHash @($Run.RunKey,$items) }
}

function Test-ReviewCaEvidence($p,$Finding,$AccountKey) {
    if ($p -isnot [Collections.IDictionary] -or $p.psbase.Count -ne 18) { return $false }
    foreach ($name in $p.psbase.Keys) {
        if ($name -ceq 'Occurrence') { continue }
        if ($p[$name] -isnot [string]) { return $false }
    }
    if ($p.Run -cne $Finding.RunKey -or $p.AccountRef -cne $AccountKey -or $p.AccountRef -cnotmatch '^[a-f0-9]{32}$' -or
        $p.Producer -cne $Finding.Producer -or $p.Tag -cne $Finding.Tag -or
        ($p.Occurrence -isnot [int] -and $p.Occurrence -isnot [long]) -or $p.Occurrence -ne $Finding.Position -or
        $p.SubjectRef -cnotmatch '^[a-f0-9]{32}$' -or $p.Policy -cnotmatch '^P[0-9]{3,}$' -or
        $p.Alias -cnotmatch '^C[0-9]{3,}$' -or $p.Scope -cnotin 'All','Scoped' -or
        $p.SubjectType -cne 'Group' -or $p.Operation -cne 'Membership' -or $p.EvidenceState -cne 'Unverified' -or
        $p.Direction -cne 'Exclude' -or $p.Reason -cne 'DirectExclusion' -or $p.Dimension -cne 'General' -or
        $p.Path -cne 'Direct' -or $p.RoleRef -cne 'Direct' -or $p.Dependency -cne 'Coverage' -or
        $p.Producer -cne '110-ComplianceGaps.ps1' -or $p.Tag -cne 'CA_COMPLIANCE') { return $false }
    return $true
}

function Get-ReviewCaInvestigation($Finding,$Account) {
    $p=$Finding.CaEvidence
    if (!(Test-ReviewCaEvidence $p $Finding $Account.AccountKey) -or
        $Finding.Dimension -cne 'General' -or $Finding.Reason -cne 'CaMembership') { throw 'Mismatched scope evidence.' }
    Get-ReviewCanonicalHash @($p.Run,$p.Policy,$p.SubjectRef,$p.Operation,$p.Dimension,$p.Scope,$p.Direction,$p.Path,$p.Reason)
}

function Get-LoaReviewQuestions {
    <# .SYNOPSIS
    Project individual questions from the verified private manifest. Never use workbook input.
    #>
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Run)
    $ErrorActionPreference='Stop'
    if ($Run.Schema -ne 1 -or $Run.Profile -cnotin 'Standard','Secure' -or $Run.Settings.AssessmentTextMode -cne 'Reviewed' -or
        (($Run.Profile -eq 'Secure' -or $Run.Settings.OutputProfile) -and $Run.Profile -cne $Run.Settings.OutputProfile) -or
        $Run.RunKey -cnotmatch '^[a-f0-9]{32}$' -or $Run.Stamp -cnotmatch '^[0-9]{8}_[0-9]{6}$' -or
        !$Run.Contains('Accounts') -or !$Run.Contains('SourceGaps')) { throw 'Invalid review binding.' }
    # Unversioned receipts must reproduce the exact questions originally issued.
    $screen=$Run.Contains('QueueVersion')
    if ($screen -and (($Run.QueueVersion -isnot [int] -and $Run.QueueVersion -isnot [long]) -or
        $Run.QueueVersion -notin 2,3 -or $Run.Safety.Version -ne 1 -or
        $Run.Safety.Proof.Count -ne $Run.Accounts.Count -or
        $Run.Safety.ProofHash -cne (Get-ReviewProofHash $Run.Safety))) {
        throw 'Invalid review queue or safety evidence.'
    }
    $shared=$Run.QueueVersion -eq 3
    $binding=Get-ReviewCaBinding $Run
    if ($shared -ne [bool]$binding -or $shared -ne $Run.Contains('CaBinding') -or
        ($shared -and ($Run.CaBinding -isnot [string] -or $binding -cne $Run.CaBinding))) {
        throw 'Invalid investigation binding.'
    }
    $ids=[Collections.Generic.HashSet[string]]::new()
    $rows=[Collections.Generic.HashSet[long]]::new()
    $gaps=[Collections.Generic.SortedSet[string]]::new([StringComparer]::Ordinal)
    $unsupported=[Collections.Generic.List[object]]::new()
    $unlinked=[Collections.Generic.List[object]]::new()
    $excluded=[Collections.Generic.List[object]]::new()
    $questions=[Collections.Generic.List[object]]::new()
    # Row numbers may repeat when several distinct questions on one account are held.
    $heldRows=[Collections.Generic.List[int]]::new()
    $considered=0
    $linkedAccounts=0
    $subjects=[ordered]@{}
    if ($Run.Failed -gt 0 -or ($screen -and !(Test-ReviewPopulation $Run))) { $null=$gaps.Add('AccountAnalysis') }
    foreach ($source in $Run.SourceGaps) {
        if ($source -cnotin $script:reportTokens) { throw 'Invalid review binding for source.' }
        # Missing dependency gates can silence the pilot producers entirely. Other
        # unrelated sources stay in the coverage record without a request to recollect.
        if ($source -in 'ActivityData','PbiActivityData') { $null=$gaps.Add($source) }
    }
    foreach ($a in $Run.Accounts) {
        if ($a.AccountKey -cnotmatch '^[a-f0-9]{32}$' -or !$ids.Add($a.AccountKey) -or
            ($null -ne $a.Row -and $a.Row -isnot [int] -and $a.Row -isnot [long]) -or
            ($a.Row -gt 0 -and !$rows.Add($a.Row))) { throw 'Invalid review binding for account.' }
        $linkedScope=$false
        $position=0
        $ordinal=0
        $groups=@{}
        foreach ($f in $a.Findings) {
            $position++
            if ($f.Tag) { $ordinal++ }
            if ($f.RunKey -cne $Run.RunKey -or $f.AccountKey -cne $a.AccountKey -or
                $f.OccurrenceKey -cnotmatch '^[a-f0-9]{32}$' -or !$ids.Add($f.OccurrenceKey) -or
                $f.Financial.AccountKey -cne $a.AccountKey -or
                ($f.Position -isnot [int] -and $f.Position -isnot [long]) -or $f.Position -ne $position -or
                ($f.Tag -and (($f.DisplayOrdinal -isnot [int] -and $f.DisplayOrdinal -isnot [long]) -or $f.DisplayOrdinal -ne $ordinal))) { throw 'Invalid review binding for occurrence.' }
            $considered++
            if ($f.Contains('CaEvidence') -ne ($f.Reason -ceq 'CaMembership')) { throw 'Incomplete scope evidence.' }
            if ($f.Contains('CaEvidence')) {
                $parent=Get-ReviewCaInvestigation $f $a
                if (!$subjects.Contains($parent)) {
                    $p=$f.CaEvidence
                    $subjects[$parent]=[ordered]@{Key=$parent;Policy=$p.Policy;Group=$p.Alias;Scope=$p.Scope;Code=$p.SubjectRef
                        Rows=[Collections.Generic.List[int]]::new();Issued=@{}}
                }
                $subjects[$parent].Rows.Add($a.Row)
            }
            $rule=Get-ReviewProposition -Finding $f -Account $a -Period $Run.Settings.Period -Gaps $gaps
            $entry=[ordered]@{AccountKey=$a.AccountKey;Row=$a.Row;OccurrenceKey=$f.OccurrenceKey;Position=$position}
            if ($rule.Separate) { $unsupported.Add($entry+@{Reason=$rule.Separate}) }
            if ($rule.Blocked) { $unsupported.Add($entry+@{Reason=$rule.Blocked}); continue }
            if ($rule.Excluded) { $excluded.Add($entry+@{Reason=$rule.Excluded}); continue }
            # Group only inside one account and only when every occurrence agrees.
            if (!$groups.ContainsKey($f.Reason)) { $groups[$f.Reason]=[Collections.Generic.List[object]]::new() }
            $groups[$f.Reason].Add(@{Rule=$rule;Entry=$entry;Finding=$f})
        }
        $candidates=[Collections.Generic.List[object]]::new()
        foreach ($name in $groups.Keys) {
            $members=$groups[$name]
            $head=$members[0]
            $first=$head.Finding
            $rule=$head.Rule
            $same=@($a.Findings | Where-Object { $_.Producer -ceq $first.Producer -and $_.Tag -ceq $first.Tag })
            $ambiguous=$same.Count -ne $members.Count
            foreach ($m in $members) {
                if ($m.Rule.Known -cne $rule.Known -or $m.Rule.Consequence -cne $rule.Consequence -or
                    $m.Finding.Confidence -cne $first.Confidence -or
                    $m.Finding.Financial.ComplianceCost -ne $first.Financial.ComplianceCost -or
                    ($m.Finding.Facts|ConvertTo-Json -Compress) -cne ($first.Facts|ConvertTo-Json -Compress)) { $ambiguous=$true }
            }
            if ($ambiguous) {
                foreach ($m in $members) { $unsupported.Add($m.Entry+@{Reason='ConflictingEvidence'}) }
                continue
            }
            $key=Get-ReviewDigest "1/$($Run.RunKey)/$($a.AccountKey)/$name/$($first.OccurrenceKey)"
            $links=@(foreach ($m in $members) {
                $card=$m.Finding
                $m.Entry+[ordered]@{QuestionKey=$key;Confidence=$card.Confidence;Primary=$card.Winner
                    DisplayOrdinal=$card.DisplayOrdinal;DetailHash=$card.DetailHash;SummaryHash=$a.SummaryHash}
            })
            $candidate=[ordered]@{
                QuestionKey=$key;Version=1;Rule=$name;Product=$rule.Product;Priority=$rule.Priority
                Row=$a.Row;AccountKey=$a.AccountKey;Source=$first.Producer;Position=$first.Position
                Known=$rule.Known;Question=$rule.Question;Consequence=$rule.Consequence
                Yes='CheckDependencies';No=$rule.No;LinkCount=$links.Count;Links=$links
            }
            if ($name -ceq 'CaMembership') {
                $candidate.Investigation=$rule.Investigation
                $candidate.QuestionKey=Get-ReviewDigest "2/$($rule.Investigation)/$key"
                $candidate.Version=2
                $candidate.Yes='Reconcile'
                foreach ($link in $links) { $link.QuestionKey=$candidate.QuestionKey }
            }
            $candidates.Add($candidate)
        }
        if ($screen) {
            if (!$a.Row -or $a.Row -ne $rows.Count) { throw 'Invalid review queue position.' }
            $proof=$Run.Safety.Proof[$a.Row-1]
            if ($proof.AccountKey -cne $a.AccountKey -or $proof.RowHash -cne $a.RowHash -or
                $proof.PackageTags -isnot [array] -or $proof.ComplianceTags -isnot [array]) {
                throw 'Invalid review queue binding.'
            }
            # Check the whole account, including independent facts, before filtering any links.
            $rules=Get-ReviewOccurrenceRuleMap $candidates
        }
        $before=$questions.Count
        foreach ($q in $candidates) {
            # A fact can be sound even when capture could not bind it to the displayed text.
            # Keep dependencies first and leave unversioned receipts on their original projection.
            $reason=$null
            if ($screen -and (Get-ReviewHold -Question $q -Account $a -Proof $proof -Manifest $Run -RulesByOccurrence $rules)) {
                $reason='ReviewDependency'
            } elseif ($screen -and $a.DisplayIssue) {
                $reason='DisplayUnavailable'
            }
            if ($reason) {
                # Keep one open check per fact, even when it supports several findings.
                $heldRows.Add($a.Row)
                foreach ($link in $q.Links) {
                    $unsupported.Add([ordered]@{AccountKey=$a.AccountKey;Row=$a.Row;OccurrenceKey=$link.OccurrenceKey
                        Position=$link.Position;Reason=$reason})
                }
                continue
            }
            $questions.Add($q)
            if ($q.Rule -ceq 'CaMembership') {
                $linkedScope=$subjects[$q.Investigation].Scope
                $subjects[$q.Investigation].Issued[[int]$a.Row]=$q.QuestionKey
            }
        }
        foreach ($marker in $script:scopeMarkers) {
            if ($linkedScope -and $marker -ceq 'EntraCAGeneral') { continue }
            if ($linkedScope -ceq 'Scoped' -and $marker -ceq 'EntraCAScopedGeneral') { continue }
            if ($a.ScopeGaps -ccontains $marker) {
                $unlinked.Add([ordered]@{AccountKey=$a.AccountKey;Row=$a.Row;Dimension=$marker})
                $null=$gaps.Add('ConditionalAccess')
            }
        }
        if ($questions.Count -gt $before) { $linkedAccounts++ }
    }
    $ordered=@($questions | Sort-Object { $_.Priority },{ $_.Source },{ $_.Row },{ $_.Position })
    $allLinks=@(foreach ($q in $ordered) { $q.Links })
    $investigations=@(foreach ($item in $subjects.Values) {
        [ordered]@{Key=$item.Key;Policy=$item.Policy;Group=$item.Group;Scope=$item.Scope;Code=$item.Code
            Rows=$item.Rows.ToArray()
            Children=@(foreach ($n in $item.Rows) { if ($item.Issued.ContainsKey($n)) { $item.Issued[$n] } })
            Held=@(foreach ($n in $item.Rows) { if (!$item.Issued.ContainsKey($n)) { $n } })}
    })
    $diagnostics=@(foreach ($gap in $gaps) {
        $message=switch ($gap) {
            'ConditionalAccess' { if ($investigations.Count) { 'Other scope evidence remains incomplete. The investigations cover only the listed accounts.' }
                else { 'Scope evidence is incomplete. No policy or cause is attributed to a finding.' } }
            'SharePointActivity' { 'Retry a failed report download. For a loaded report, check the account row and its activity counters.' }
            'AccountAnalysis' { 'The assessed accounts could not be reconciled with the directory. A fresh audit may be needed.' }
            default { 'Collection was incomplete. A fresh measurement is needed for the missing evidence.' }
        }
        [ordered]@{Source=$gap;Message=$message}
    })
    [ordered]@{
        RunKey=$Run.RunKey;Questions=$ordered;Investigations=$investigations;Links=$allLinks;Unsupported=$unsupported.ToArray()
        HeldRows=$heldRows.ToArray()
        CoverageOnly=@($Run.SourceGaps | Where-Object { !$gaps.Contains($_) } | Sort-Object -Unique)
        Gaps=$diagnostics;Unlinked=$unlinked.ToArray();Excluded=$excluded.ToArray()
        Counts=[ordered]@{Considered=$considered;Questions=$ordered.Count;Accounts=$linkedAccounts;Links=$allLinks.Count
            Unlinked=$unlinked.Count;Excluded=$excluded.Count;Unsupported=$unsupported.Count;Gaps=$diagnostics.Count
            UnsupportedFindings=[Collections.Generic.HashSet[string]]::new([string[]]@($unsupported | ForEach-Object { $_.OccurrenceKey })).Count
            FailedAccounts=$Run.Failed;AdditionalLinks=$allLinks.Count-$ordered.Count}
    }
}
# Sort object keys ordinally. Preserve array positions, raw numeric tokens,
# currency, blanks, missing fields and the distinction between null and zero.
function Write-ReviewNode($Node,$Writer) {
    if ($Node.ValueKind -eq [Text.Json.JsonValueKind]::Object) {
        $Writer.WriteStartObject()
        $keys=[string[]]@(foreach ($p in $Node.EnumerateObject()) { $p.Name })
        [array]::Sort($keys,[StringComparer]::Ordinal)
        foreach ($key in $keys) {
            $Writer.WritePropertyName($key)
            $child=$Node.GetProperty($key)
            if ([int]$child.ValueKind -in 1,2) { Write-ReviewNode $child $Writer }
            else { $child.WriteTo($Writer) }
        }
        $Writer.WriteEndObject()
    } elseif ($Node.ValueKind -eq [Text.Json.JsonValueKind]::Array) {
        $Writer.WriteStartArray()
        foreach ($child in $Node.EnumerateArray()) { Write-ReviewNode $child $Writer }
        $Writer.WriteEndArray()
    } else { $Node.WriteTo($Writer) }
}
function Get-ReviewCanonicalHash($Value) {
    $json=ConvertTo-Json -InputObject $Value -Compress -Depth 90 -WarningAction Stop -ErrorAction Stop
    $doc=[Text.Json.JsonDocument]::Parse([string]$json)
    $stream=[IO.MemoryStream]::new()
    $writer=[Text.Json.Utf8JsonWriter]::new($stream)
    try {
        Write-ReviewNode $doc.RootElement $writer
        $writer.Flush()
        $stream.Position=0
        [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($stream))
    } finally { $writer.Dispose();$stream.Dispose();$doc.Dispose() }
}

function Get-ReviewProofHash($Ledger) {
    # Bind the derived controls to their source digest. The owner-controlled
    # manifest receipt remains the trust anchor for the entire record.
    Get-ReviewCanonicalHash @($Ledger.Digest,$Ledger.SourceDigest,$Ledger.Proof)
}

# Hash the full ordered source, never a sum of recommendations. Keep customer
# fields in the original archive. Only digests and bounded facts enter the receipt.
function Get-LoaReviewLedgerHash {
    <# .SYNOPSIS
    Fingerprint all protected facts in a decision ledger, retaining source order for arrays.
    #>
    param([Parameter(Mandatory)][Collections.IDictionary]$Ledger)
    foreach ($field in 'Rows','Cards','Plan','Facts') {
        if (!$Ledger.Contains($field) -or $null -eq $Ledger[$field]) { throw 'Incomplete decision ledger.' }
    }
    Get-ReviewCanonicalHash $Ledger
}

function Read-ReviewPlan($Path) {
    $text=[IO.File]::ReadAllText($Path)
    $found=[regex]::Matches($text,'(?m)^[ \t]*const REMPLAN\s*=\s*([^\r\n]+?);[ \t]*\r?$')
    if ($found.Count -ne 1) { throw 'Missing or ambiguous original plan.' }
    $found[0].Groups[1].Value | ConvertFrom-Json -AsHashtable -DateKind String -Depth 60 -ErrorAction Stop
}

function Get-ReviewReplayDigest($Accounts,$ReportPlan,$Facts) {
    Get-LoaReviewLedgerHash @{Rows=@($Accounts.RowHash);Cards=@(foreach ($a in $Accounts) { ,@($a.Findings.CardHash) })
        Plan=$ReportPlan;Facts=$Facts}
}

function New-ReviewSafetyLedger($Snapshot,$Accounts,$Rows,$ReportPlan) {
    $plan=$Snapshot.Plan
    # Mirror the remediation renderer only on the detached comparison copy.
    # Preserve the original precision separately in SourceDigest.
    $expected=ConvertTo-Json $plan -Depth 80 -Compress -WarningAction Stop |
        ConvertFrom-Json -AsHashtable -DateKind String -Depth 90
    # These messages belong to the snapshot, never to the original decision plan.
    # An unexpected source field or malformed disclosure cannot authorize a match.
    $trial=$Snapshot.Public.TrialNotice
    $sizing=$Snapshot.Public.RightSizingNote
    $validNotices=($expected.TargetLicense -is [Collections.IDictionary] -and
        !$expected.Contains('TrialNotice') -and !$expected.TargetLicense.Contains('ReviewNote') -and
        ($null -eq $trial -or $trial -is [string]) -and ($null -eq $sizing -or $sizing -is [string]))
    if ($validNotices) {
        if ($trial) { $expected.TrialNotice=$trial }
        if ($expected.TargetLicense.Users -and $sizing) { $expected.TargetLicense.ReviewNote=$sizing }
    }
    foreach ($user in $expected.TargetLicense.Users) {
        if ($user.Population -ceq 'Assessed') { continue }
        foreach ($field in 'UPN','Name','Dept') {
            if ($user.Contains($field)) { $user[$field]='' }
        }
    }
    $published=ConvertTo-Json $ReportPlan -Depth 80 -Compress -WarningAction Stop |
        ConvertFrom-Json -AsHashtable -DateKind String -Depth 90
    if ($published.TargetLicense) { $published.TargetLicense.Remove('LicenseNames') }
    $samePlan=$validNotices -and (Get-ReviewCanonicalHash $expected) -ceq (Get-ReviewCanonicalHash $published)
    if (!$plan.TargetLicense -or !$plan.Totals -or !$plan.Phases.Count -or
        $null -eq $plan.ComplianceLane -or $null -eq $plan.Unplanned -or
        $Snapshot.Facts.Accounts -ne $Rows.Count -or $Accounts.Count -ne $Rows.Count) {
        throw 'Missing original report snapshot.'
    }
    $targets=@{}
    foreach ($target in $plan.TargetLicense.Users) {
        if (!$target.UPN -or $targets.ContainsKey($target.UPN)) { throw 'Ambiguous target membership.' }
        $targets[$target.UPN]=$target
    }
    $members=@{}
    $compliance=@{}
    $packages=@(foreach ($phase in $plan.Phases) {
        if ($null -eq $phase.Packages) { throw 'Missing original phase.' }
        $phase.Packages
    })
    foreach ($package in $plan.ComplianceLane) {
        if (!$package.Users.Count -or !$package.Tags.Count) { throw 'Incomplete compliance lane.' }
        foreach ($member in $package.Users) {
            if (!$member.UPN) { throw 'Missing compliance membership.' }
            if (!$compliance.ContainsKey($member.UPN)) { $compliance[$member.UPN]=@() }
            $compliance[$member.UPN]+=@($package.Tags)
        }
    }
    foreach ($package in $packages) {
        if (!$package.Users.Count -or !$package.Tags.Count) { throw 'Incomplete package.' }
        foreach ($member in $package.Users) {
            if (!$member.UPN) { throw 'Missing package membership.' }
            if (!$members.ContainsKey($member.UPN)) { $members[$member.UPN]=@() }
            $members[$member.UPN]+=@($package.Tags)
        }
    }
    $proof=@(foreach ($a in $Accounts) {
        $row=$Rows[$a.Row-1]
        $id=$row.'User Principal Name'
        $target=$targets[$id]
        $safe=$target.Population -ceq 'Assessed' -and $target.CorrectlySized -is [bool] -and
            $target.CorrectlySized -and $target.CurrentBaseSku -and $target.CurrentBaseSku -ceq $target.TargetBaseSku -and
            (Test-ReviewAmount $target.DeltaBaseAnnualEUR) -and $target.DeltaBaseAnnualEUR -eq 0
        foreach ($flag in 'DependencyHeld','Blocked','Divergence','PriceGuarded','IsD2Consolidation') {
            if ($target.$flag -isnot [bool] -or $target.$flag) { $safe=$false }
        }
        if ($target.SecondaryBaseSku -cne '' -or $target.Slices -isnot [array] -or $target.Slices.Count -or
            $target.RetainedAddOns -isnot [array] -or $target.RetainedAddOns.Count -or
            $target.TargetStack -isnot [array] -or $target.TargetStack.Count -ne 1 -or
            $target.TargetStack[0] -cne $target.CurrentBaseSku -or !(Test-ReviewAmount $target.CurrentBaseMonthlyEUR) -or
            !(Test-ReviewAmount $target.TargetBaseMonthlyEUR) -or
            $target.CurrentBaseMonthlyEUR -ne $target.TargetBaseMonthlyEUR) { $safe=$false }
        $tags=@(if ($members.ContainsKey($id)) { $members[$id] })
        $lane=@(if ($compliance.ContainsKey($id)) { $compliance[$id] })
        foreach ($item in $plan.Unplanned) {
            if (!$item.Tag -or $a.Findings.Tag -contains $item.Tag) { $safe=$false }
        }
        [ordered]@{AccountKey=$a.AccountKey;RowHash=$a.RowHash;PlanMatches=$samePlan;StableTarget=$safe;PackageTags=$tags;ComplianceTags=$lane
            Savings=$row.'Estimated Annual Savings (EUR)';Compliance=$row.'Estimated Compliance Cost (EUR)'}
    })
    $ledger=[ordered]@{Rows=$Rows;Cards=@(foreach ($a in $Accounts) { ,@($a.Findings.CardHash) })
        Plan=$plan;Facts=$Snapshot.Facts}
    # Keep full precision before export as well as an independently replayable
    # binding to the ordered CSV records, original cards and published plan.
    $facts=[ordered]@{}
    foreach ($key in $Snapshot.Facts.Keys) {
        if ($key -cne 'Mode') { $facts[$key]=$Snapshot.Facts[$key] }
    }
    $facts=$facts|ConvertTo-Json -Depth 14 -Compress|ConvertFrom-Json -AsHashtable -DateKind String
    $record=[ordered]@{Version=1;SourceDigest=Get-LoaReviewLedgerHash $ledger;Proof=$proof;Facts=$facts
        Digest=Get-ReviewReplayDigest $Accounts $ReportPlan $facts}
    $record.ProofHash=Get-ReviewProofHash ($record|ConvertTo-Json -Depth 14 -Compress|ConvertFrom-Json -AsHashtable -DateKind String)
    $record
}

function Get-ReviewOccurrenceRuleMap($Questions) {
    $rules=@{}
    foreach ($question in $Questions) {
        foreach ($link in $question.Links) { $rules.Add($link.OccurrenceKey,$question.Rule) }
    }
    $rules
}

function Get-ReviewHold($Question,$Account,$Proof,$Manifest,$RulesByOccurrence) {
    if ($Proof.PlanMatches -isnot [bool] -or !$Proof.PlanMatches) { return 'Published plan differs from original decisions' }
    if (!(Test-ReviewPopulation $Manifest) -or $Proof.StableTarget -isnot [bool] -or
        !$Proof.StableTarget) { return 'Unverified target or population' }
    if (!(Test-ReviewAmount $Proof.Savings) -or $Proof.Savings -ne 0 -or
        !(Test-ReviewAmount $Proof.Compliance)) { return 'Original booked amount' }
    # The sole cross-rule exception is two independently projected, zero-cost
    # facts on a stable base. Never infer independence from a zero alone.
    $tag=$Account.Findings[$Question.Position-1].Tag
    foreach ($f in $Account.Findings) {
        if ($Question.Links.OccurrenceKey -ccontains $f.OccurrenceKey) { continue }
        $other=$RulesByOccurrence[$f.OccurrenceKey]
        if ("$($Question.Rule)/$other" -cnotin 'PhoneRoute/Plan2Need','Plan2Need/PhoneRoute') {
            return 'Other recommendation or alternative'
        }
    }
    if ($Proof.PackageTags.Count) { return 'Dependent package' }
    if (($Proof.Compliance -gt 0) -ne ($Proof.ComplianceTags.Count -gt 0)) { return 'Charge and compliance membership disagree' }
    if ($Question.Rule -ceq 'CaMembership' -and ($tag -cne 'CA_COMPLIANCE' -or
        $Account.Findings.Count -ne 1 -or $Question.Links.Count -ne 1 -or $Proof.ComplianceTags.Count -ne 1 -or
        $Proof.Compliance -le 0)) { return 'Incomplete compliance evidence' }
    foreach ($t in $Proof.ComplianceTags) {
        if ($Question.Rule -cnotin 'PremiumAccess','CaMembership' -or $t -cne $tag) { return 'Dependent compliance package' }
    }
    if ($Proof.Compliance -ne $Account.Findings[$Question.Position-1].Financial.ComplianceCost) { return 'Compliance dependency' }
}

function Get-ReviewStatement($Rule,$Answer) {
    switch -CaseSensitive ("$Rule/$Answer") {
        'Plan2Need/Yes' { 'The consultant confirmed that SharePoint Plan 2 features are still needed.' }
        'Plan2Need/No' { 'The consultant confirmed that SharePoint Plan 2 features are no longer needed.' }
        'PhoneRoute/Yes' { 'The consultant confirmed that an external provider handles calls for this account.' }
        'PhoneRoute/No' { 'The consultant confirmed that an external provider does not handle calls for this account.' }
        'CaMembership/No' { 'The consultant confirmed that this account was not a member of the excluded group on the audit date.' }
        'PremiumAccess/Yes' { 'The consultant confirmed that continued access to this Power BI content is needed.' }
        default { throw 'Unsupported review answer.' }
    }
}

function Save-ReviewConflict($Directory,$Submission,$Conflicts) {
    if (![IO.Directory]::Exists($Directory)) { New-LoaPrivateDirectory $Directory }
    Assert-ReviewPermission ([IO.DirectoryInfo]::new($Directory))
    $record=[ordered]@{Version=1;RunKey=$Submission.RunKey;ParentRevision=$Submission.ParentRevision
        ManifestHash=$Submission.ManifestHash;WorkbookHash=$Submission.WorkbookHash;Conflicts=$Conflicts
        Operator=$Submission.Operator;SubmittedUtc=$Submission.SubmittedUtc}
    $name=Join-Path $Directory ($Submission.WorkbookHash+'.json')
    if ([IO.File]::Exists($name)) { Assert-LoaPrivateItem $name; return }
    $temp=Join-Path $Directory ([guid]::NewGuid().ToString('N')+'.pending')
    [IO.File]::WriteAllText($temp,(ConvertTo-Json $record -Depth 20 -Compress -WarningAction Stop))
    [IO.File]::Move($temp,$name)
}

# Same-process handoff from the verified R4 reader. The private run comes
# from the receipt, never from a workbook or a public report. A deserialized
# submission must go back through R4 before staging.
$script:reviewDisplays=[Runtime.CompilerServices.ConditionalWeakTable[object,string]]::new()
function Register-ReviewDisplay($Run,$Result) {
    $script:reviewDisplays.Add($Result,(Get-ReviewCanonicalHash @($Run,$Result)))
}

function Resolve-LoaReviewDecisions {
    <# .SYNOPSIS
    Check the batch against the original private run. Only material conflicts
    write a dispute. Preview is read-only. No publication here.
    #>
    param([Parameter(Mandatory)][Collections.IDictionary]$Run,
          [Parameter(Mandatory)][Collections.IDictionary]$Decisions,[switch]$Preview,[int]$Revision=0)
    $ErrorActionPreference='Stop'
    $result=[ordered]@{Outcome='Invalid';Changes=@();Conflicts=@();ParentRevision=0;OutstandingDispute=$false;Reason='Invalid submission or archive binding'}
    try {
        # Apply supplies the verified history revision, never an editor-provided value.
        $result.ParentRevision=$Revision
        $path=Assert-ReviewLocalPath (Join-Path $Run.Folder 'ConsultantReview.xlsx')
        # The reader calls Assert-LoaReviewArchive before rebuilding its model.
        $fresh=Read-LoaReviewDecisions -Workbook $path -Manifest $Run -Revision $Revision
        foreach ($field in 'RunKey','ParentRevision','ManifestHash','WorkbookHash','Decisions') {
            if (!$Decisions.Contains($field) -or
                (ConvertTo-Json -InputObject $fresh[$field] -Depth 16 -Compress) -cne
                (ConvertTo-Json -InputObject $Decisions[$field] -Depth 16 -Compress)) { return $result }
        }
        $raw=[IO.File]::ReadAllText((Join-Path $Run.Folder 'manifest.json'))
        if ((Get-ReviewDigest $raw) -cne $fresh.ManifestHash) { return $result }
        $m=ConvertFrom-Json $raw -AsHashtable -DateKind String -Depth 40
        $ledger=$m.Safety
        if ($ledger.Version -isnot [long] -or $ledger.Version -ne 1 -or $ledger.Digest -cnotmatch '^[A-F0-9]{64}$' -or
            $ledger.Proof.Count -ne $m.Accounts.Count -or $ledger.ProofHash -cne (Get-ReviewProofHash $ledger)) { return $result }
        foreach ($account in $m.Accounts) {
            foreach ($finding in $account.Findings) {
                if ($finding.CardHash -cnotmatch '^[A-F0-9]{64}$') { return $result }
            }
        }
        $report=Join-Path $Run.Folder "archive/M365_RemediationPlan_$($m.Stamp).html"
        $digest=Get-ReviewReplayDigest $m.Accounts (Read-ReviewPlan $report) $ledger.Facts
        if ($ledger.SourceDigest -cnotmatch '^[A-F0-9]{64}$' -or $digest -cne $ledger.Digest) { return $result }
        $queue=Get-LoaReviewQuestions $m
        $questions=$queue.Questions
        if ($fresh.Decisions.Count -ne $questions.Count) { return $result }
        $rulesByOccurrence=Get-ReviewOccurrenceRuleMap $questions
        $changes=[Collections.Generic.List[object]]::new()
        $holds=[Collections.Generic.List[object]]::new()
        $disputes=[Collections.Generic.List[object]]::new()
        for ($i=0;$i -lt $questions.Count;$i++) {
            $q=$questions[$i]
            $d=$fresh.Decisions[$i]
            $a=$m.Accounts[$q.Row-1]
            $proof=$ledger.Proof[$q.Row-1]
            $version=if ($q.Rule -ceq 'CaMembership') { 2 } else { 1 }
            if ($q.Version -ne $version -or $d.Version -ne $version -or $d.QuestionKey -cne $q.QuestionKey -or $a.AccountKey -cne $q.AccountKey -or
                $proof.AccountKey -cne $q.AccountKey -or $proof.RowHash -cne $a.RowHash -or
                $proof.PackageTags -isnot [array] -or $proof.ComplianceTags -isnot [array]) { return $result }
            if ($d.Effect -ceq 'Reconcile') { $reason='Material conflict or changed circumstances' }
            elseif ($d.Status -cne 'Confirmed') { continue }
            else { $reason=Get-ReviewHold $q $a $proof $m $rulesByOccurrence }
            if ($reason) {
                $conflict=[ordered]@{QuestionKey=$q.QuestionKey;Rule=$q.Rule;Answer=$d.Answer;Status=$d.Status
                    Disposition=$d.Disposition;Reason=$reason;Original=$proof;Occurrences=@($a.Findings.OccurrenceKey)}
                $holds.Add($conflict)
                # Only a material answer or explicit dispute survives a corrected submission.
                if ($d.Effect -ceq 'Reconcile') { $disputes.Add($conflict) }
                continue
            }
            $text=Get-ReviewStatement $q.Rule $d.Answer
            foreach ($link in $q.Links) {
                $changes.Add([ordered]@{QuestionKey=$q.QuestionKey;OccurrenceKey=$link.OccurrenceKey
                    AccountKey=$q.AccountKey;DetailHash=$link.DetailHash;Code=$d.Answer;Text=$text;Qualification=$q.Consequence})
            }
        }
        $dir=Assert-ReviewLocalPath (Join-Path $Run.Folder 'disputes')
        if ([IO.Directory]::Exists($dir)) { Assert-ReviewPermission ([IO.DirectoryInfo]::new($dir)) }
    } catch { $result.Reason='Cannot validate workbook, private permissions or original evidence'; return $result }
    $result.Reason=''
    $result.LedgerHash=$ledger.Digest
    $result.OutstandingDispute=[IO.Directory]::Exists($dir)
    if ($holds.Count -or $result.OutstandingDispute) {
        $result.Reason=if ($result.OutstandingDispute) { 'Previous dispute requires an evidenced correction or a new assessment.' }
            else { 'Review the affected original decisions before continuing.' }
        $result.Outcome='Reconcile'
        $result.Conflicts=$holds.ToArray()
        $result.HeldCount=$queue.HeldRows.Count
        if (!$Preview -and $disputes.Count) { Save-ReviewConflict $dir $fresh $disputes.ToArray() }
    } elseif ($changes.Count) {
        $result.Outcome='Wording only'
        $result.Changes=$changes.ToArray()
    } else { $result.Outcome='Unchanged' }
    if ($result.Outcome -in 'Unchanged','Wording only') { Register-ReviewDisplay $m $result }
    $result
}
# Capture the renderer's positional ownership, never infer a decision from
# assessment prose. Only normalized offsets and digests enter the receipt.
function New-ReviewSlots($Account,$Row,$Layout) {
    $parts=@($Row.'Assessment Details' -split ' \| ')
    $summary=[string]$Row.'Assessment Summary'
    $start=0
    $clauses=@(for ($i=0;$i -lt $Layout.Parts.Count;$i++) {
        $text=$Layout.Parts[$i].Replace('Check whether the user needs SharePoint Plan 2 features.',
            'A smaller plan depends on whether SharePoint Plan 2 features are needed.')
        if (($start -gt 0 -and $summary[$start-1] -cne ' ') -or $start+$text.Length -gt $summary.Length -or
            $summary.Substring($start,$text.Length) -cne $text) { return $null }
        $owners=@()
        $kind='Keep'
        if ($Layout.Owners.ContainsKey($i)) {
            $ordinal=$Layout.Owners[$i]
            $owners=@($Account.Findings|Where-Object DisplayOrdinal -EQ $ordinal|ForEach-Object OccurrenceKey)
            if ($owners.Count -ne 1) { return $null }
            $kind='Finding'
        } elseif ($Layout.Supporting -eq $i) {
            $kind='Supporting'
            $owners=@(foreach($f in $Account.Findings) {
                if ($Layout.SupportingOrdinals -contains $f.DisplayOrdinal) { $f.OccurrenceKey }
            })
            if (!$owners.Count -or $owners.Count -ne $Layout.SupportingOrdinals.Count) { return $null }
        }
        [ordered]@{Start=$start;Length=$text.Length;Hash=Get-ReviewDigest $text;Kind=$kind;Dependencies=$owners}
        $start+=$text.Length+1
    })
    $details=@(foreach ($f in $Account.Findings) {
        if (!$f.DisplayOrdinal) { continue }
        $variants=switch ($f.Reason) {
            'CaMembership' { 'No' }
            'PremiumAccess' { 'Yes' }
            'Plan2Need' { 'Yes';'No' }
            'PhoneRoute' { 'Yes';'No' }
        }
        [ordered]@{Owner=$f.OccurrenceKey;Hash=Get-ReviewDigest $parts[$f.DisplayOrdinal-1];Variants=@($variants)}
    })
    # Prove both membership slots before issuing the question. A changed
    # template holds this account alone, never an unrelated submission.
    foreach ($f in $Account.Findings) {
        if ($f.Reason -cne 'CaMembership') { continue }
        $owned=@($clauses | Where-Object { $_.Kind -ceq 'Finding' -and $_.Dependencies -ccontains $f.OccurrenceKey })
        if ($owned.Count -ne 1 -or $parts.Count -ne 1 -or $f.DisplayOrdinal -ne 1) { throw 'Unbound membership clause.' }
        $null=Format-ReviewClause $f No $parts[0] -Detail
        $null=Format-ReviewClause $f No ($summary.Substring($owned[0].Start,$owned[0].Length))
    }
    [ordered]@{Version=1;IdentityHash=Get-ReviewDigest "$($Account.AccountKey)/$($Row.'User Principal Name')"
        SummaryHash=Get-ReviewDigest $summary;EvidenceHash=Get-ReviewDigest $Row.Assessment
        ConfidenceHash=Get-ReviewDigest $Row.'Assessment Confidence';Clauses=$clauses;Details=$details}
}

function Format-ReviewClause($Finding,$Answer,[string]$Original,[switch]$Detail) {
    $statement=Get-ReviewStatement $Finding.Reason $Answer
    $prefix=''
    if ($Original.StartsWith('For review — ',[StringComparison]::Ordinal)) {
        $prefix='For review — '
        $Original=$Original.Substring($prefix.Length)
    }
    switch -CaseSensitive ($Finding.Reason) {
        'CaMembership' {
            # This verified slot is owned by the one charged 110 occurrence.
            # Only the historical group fact changes. Preserve the cost and cautions.
            $gap='The audit could not confirm whether a group excludes this account from Conditional Access.'
            $action='The policy owner can confirm scope while keeping protection in place.'
            if ($Original.Split($gap,[StringSplitOptions]::None).Count -ne 2 -or
                $Original.Split($action,[StringSplitOptions]::None).Count -ne 2) { throw 'Unexpected membership clause.' }
            return $prefix+$Original.Replace($gap,$statement).Replace($action,
                'Consider reviewing license coverage while keeping protection in place.')
        }
        'Plan2Need' {
            $caution=if ($Answer -ceq 'Yes') { 'Any change must preserve these features.' }
                else { 'A smaller plan still depends on other requirements.' }
            # A confirmation settles feature need only. Keep an unmeasured period
            # and any independent desktop gap. Older display forms follow below.
            if ($Finding.SourceComplete -is [bool] -and !$Finding.SourceComplete) {
                $desktop=if (!$Finding.Facts.DesktopMeasured) { ' Desktop app use could not be verified.' }
                $history='(SharePoint activity could not be verified for the last [0-9]+ days\.)'
                if ($Detail) {
                    $ending=[regex]::Escape(" Consider a smaller plan only if the user can work without Plan 2 features.$desktop")
                    if ($Original -cmatch ('\A(Holds [^|\r\n]+? which includes SharePoint Plan 2\.|SharePoint Plan 2 is included\.) '+$history+$ending+'\z')) {
                        return "$prefix$statement $($Matches[1]) $($Matches[2])$desktop $caution"
                    }
                } else {
                    $ending=[regex]::Escape("$desktop A smaller plan depends on whether SharePoint Plan 2 features are needed.")
                    if ($Original -cmatch ('\A'+$history+$ending+'\z')) {
                        return "$statement $($Matches[1])$desktop $caution"
                    }
                }
            }
            if ($Detail) {
                $pattern="^(Holds .+? which includes SharePoint Plan 2|Holds SharePoint Online \(Plan 2\)), but shows zero SharePoint activity \(no files viewed, edited, or shared\) in the last ([0-9]+) days\. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review\.(.*)$"
                if ($Original -cnotmatch $pattern) { throw 'Unsupported SharePoint detail.' }
                $originalPlan=$Matches[1];$days=$Matches[2];$tail=$Matches[3]
                $history=if ($Finding.SourceComplete) { "No SharePoint file activity was recorded in $days days." }
                    else { 'SharePoint activity could not be verified.' }
                return "$prefix$statement $originalPlan. $history$tail $caution"
            }
            if ($Original -cnotmatch '^No SharePoint file activity was recorded in ([0-9]+) days\.( Desktop app use could not be verified\.)? A smaller plan depends on whether SharePoint Plan 2 features are needed\.$') {
                throw 'Unsupported SharePoint clause.'
            }
            $history=if ($Finding.SourceComplete) { "No SharePoint file activity was recorded in $($Matches[1]) days." }
                else { 'SharePoint activity could not be verified.' }
            return "$statement $history$($Matches[2]) $caution"
        }
        'PhoneRoute' {
            $note='Number assignment, shared lines and service requirements still need checking.'
            if ($Answer -ceq 'No') { $note+=' Check whether a PSTN route is configured.' }
            if (!$Finding.SourceComplete) { $note+=' Actual call activity remains uncertain.' }
            if (!$Detail) {
                if ($Original -cnotin 'Teams Phone is a separate service. Ask the administrator whether another provider handles calls.',
                    'Check whether another provider handles calls.','Verify Teams Phone routing.') { throw 'Unsupported phone clause.' }
                return "$statement $note"
            }
            $lead='Teams Phone SKU assigned but no Microsoft Calling Plan detected.'
            $hedge=' If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator.'
            if ($Finding.Facts.ZeroMinute) {
                if ($Original -cnotmatch '^Teams Phone SKU assigned with [^|\r\n]+? but no Communications Credits detected\. That plan grants a phone number and no calling minutes, so without Communications Credits this account has no outbound calling route on it\.') { throw 'Unsupported phone detail.' }
                $lead=$Matches[0]
                $hedge=' If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no other PSTN route is configured, review with the Teams administrator whether Communications Credits are needed.'
                $note+=' Check whether Communications Credits are needed.'
            }
            if (!$Original.StartsWith($lead,[StringComparison]::Ordinal)) { throw 'Unsupported phone detail.' }
            $tail=$Original.Substring($lead.Length)
            if ($tail.StartsWith($hedge,[StringComparison]::Ordinal)) { $tail=$tail.Substring($hedge.Length) }
            if ($tail -cmatch '^( PSTN route check: 0 PSTN call records for this user in the last \d+ days \(Calling Plan / Operator Connect / Teams Phone Mobile\)\. (?:The Direct Routing log was collected but truncated this run|Direct Routing calls are not captured by this log)) -- if Direct Routing is in use, confirm with the Teams administrator; otherwise there is no evidence a PSTN route is in use\.$') {
                $tail=$Matches[1]+'.'
            } elseif ($tail -and $tail -cnotmatch '^ PSTN route check: 0 PSTN call records and 0 Direct Routing call records for this user in the last \d+ days\.$') {
                throw 'Unsupported phone detail.'
            }
            if ($Answer -ceq 'No') { return "$prefix$statement $note $Original" }
            return "$prefix$statement $note $lead$tail"
        }
        'PremiumAccess' {
            $prompt='Consider checking whether continued access is needed and what entitlement covers it.'
            $at=$Original.IndexOf($prompt,[StringComparison]::Ordinal)
            if ($at -lt 0 -or $at -ne $Original.LastIndexOf($prompt,[StringComparison]::Ordinal)) { throw 'Ambiguous access clause.' }
            $remaining=$Original.Remove($at,$prompt.Length).Insert($at,'Licence coverage still needs checking.')
            return "$prefix$statement $remaining"
        }
        default { throw 'Unsupported review fact.' }
    }
}

# The plan contains nested dictionaries, PSCustomObjects and arrays. Avoid a
# JSON round trip here because it would change decimal types and date values.
function Copy-ReviewValue($Value) {
    if ($Value -is [Collections.IDictionary]) {
        $copy=if ($Value.GetType() -eq [hashtable]) { @{} }
            elseif ($Value -is [Collections.Specialized.OrderedDictionary] -or $Value -is [Management.Automation.OrderedHashtable]) { [ordered]@{} }
            else { throw 'Unsupported archived dictionary type.' }
        foreach ($key in $Value.psbase.Keys) { $copy[$key]=Copy-ReviewValue $Value[$key] }
        return $copy
    }
    if ($Value -is [Collections.IList] -and $Value -isnot [array]) {
        return ,@(foreach ($item in $Value) { Copy-ReviewValue $item })
    }
    if ($Value -is [array]) {
        $copy=$Value.Clone()
        for ($i=0;$i -lt $Value.Count;$i++) { $copy[$i]=Copy-ReviewValue $Value[$i] }
        return ,$copy
    }
    if ($Value -is [Management.Automation.PSCustomObject] -and $Value.GetType() -eq [Management.Automation.PSCustomObject]) {
        $copy=$Value.PSObject.Copy()
        foreach ($p in $Value.PSObject.Properties) {
            if ($p.MemberType -eq 'NoteProperty') { $copy.($p.Name)=Copy-ReviewValue $p.Value }
        }
        return $copy
    }
    if ($null -eq $Value -or $Value -is [string] -or $Value -is [ValueType]) { return $Value }
    throw 'Unsupported archived value type.'
}

# Original confidence and the historical "For review" prefix stay intact.
# Only this narrow question can resolve all checks for one finding.
function Test-ReviewFactClosed($Finding) {
    $Finding.Reason -ceq 'Plan2Need' -and $Finding.SourceComplete -and $Finding.Facts.DesktopMeasured
}

function Set-ReviewAccountDisplay($Row,$Account,$ByOccurrence) {
    if ($Account.DisplayIssue) { throw 'Archived display layout unavailable for this account.' }
    $slots=$Account.Slots
    $summary=[string]$Row.'Assessment Summary'
    $parts=@($Row.'Assessment Details' -split ' \| ')
    if ($slots.IdentityHash -cne (Get-ReviewDigest "$($Account.AccountKey)/$($Row.'User Principal Name')") -or
        $slots.Version -ne 1 -or !$slots.Clauses.Count -or $slots.SummaryHash -cne (Get-ReviewDigest $summary) -or
        $slots.EvidenceHash -cne (Get-ReviewDigest $Row.Assessment) -or
        $slots.ConfidenceHash -cne (Get-ReviewDigest $Row.'Assessment Confidence') -or
        $slots.Details.Count -ne $parts.Count -or
        ($Account.Findings.Tag.Where({$_}) -join '; ') -cne $Row.'All Tags') { throw 'Archived display does not match the reviewed account.' }
    $edits=@{}
    foreach ($f in $Account.Findings) {
        if (!$f.DisplayOrdinal) { continue }
        $i=$f.DisplayOrdinal-1
        $slot=$slots.Details[$i]
        $key=$f.OccurrenceKey
        if ($slot.Owner -cne $key -or $slot.Hash -cne (Get-ReviewDigest $parts[$i])) { throw 'Archived detail drift.' }
        $change=$ByOccurrence[$key]
        if (!$change) { continue }
        if ($slot.Variants -cnotcontains $change.Code) { throw 'Unsupported variant.' }
        $parts[$i]=Format-ReviewClause $f $change.Code $parts[$i] -Detail
        $edits[$key]=$f
    }
    $seen=@{}
    $covered=@{}
    $end=0
    $lines=@(foreach ($clause in $slots.Clauses) {
        if ($clause.Start -ne $end -or $clause.Length -lt 1 -or $end+$clause.Length -gt $summary.Length) { throw 'Overlapping summary slots.' }
        $text=$summary.Substring($end,$clause.Length)
        if ((Get-ReviewDigest $text) -cne $clause.Hash) { throw 'Changed summary clause.' }
        $end+=$clause.Length+1
        if ($end -le $summary.Length -and ($end -eq $summary.Length -or $summary[$end-1] -cne ' ')) {
            throw 'Unexpected summary separator.'
        }
        if ($clause.Kind -eq 'Supporting') {
            if (!$clause.Dependencies.Count) { throw 'Missing supporting dependencies.' }
            if (!@($clause.Dependencies|Where-Object { $edits.ContainsKey($_) }).Count) { $text;continue }
            # Phone service and Premium coverage remain open even after the
            # narrow fact is confirmed. Never erase an unrelated review.
            $left=@(foreach ($key in $clause.Dependencies) {
                if (!(Test-ReviewFactClosed $edits[$key])) { $key }
            })
            if ($left.Count -eq 1) { 'A supporting finding needs review.' }
            elseif ($left.Count) { 'Some supporting findings need review.' }
            continue
        }
        if ($clause.Kind -eq 'Keep') { $text;continue }
        if ($clause.Kind -cne 'Finding' -or $clause.Dependencies.Count -ne 1) { throw 'Ambiguous summary dependencies.' }
        $key=$clause.Dependencies[0]
        if (!$edits.ContainsKey($key)) { $text;continue }
        $covered.Add($key,$true)
        $change=$ByOccurrence[$key]
        $line=Format-ReviewClause $edits[$key] $change.Code $text
        if (!$seen.ContainsKey($change.QuestionKey)) { $line;$seen[$change.QuestionKey]=$line }
        elseif ($seen[$change.QuestionKey] -cne $line) { throw 'Repeated fact with different qualifications.' }
    })
    if ($covered.Count -ne $edits.Count) { throw 'Missing corresponding summary slot.' }
    # Keep any normalized trailing disclosure (for example a trial notice).
    if ($end -lt $summary.Length) { $lines+=$summary.Substring($end) }
    $Row.'Assessment Summary'=$lines -join ' '
    $Row.'Assessment Details'=$parts -join ' | '
}

function New-LoaReviewedDisplay {
    <# .SYNOPSIS
    Project the trusted R4 result onto normalized archive copies. No workbook,
    customer file writes, scenario calls or private text enter this function.
    #>
    param([Parameter(Mandatory)][Collections.IDictionary]$Run,
          [Parameter(Mandatory)][Collections.IDictionary]$Resolved,
          [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Rows,
          [Parameter(Mandatory)]$Plan)
    $ErrorActionPreference='Stop'
    $binding=''
    if (!$script:reviewDisplays.TryGetValue($Resolved,[ref]$binding) -or
        $binding -cne (Get-ReviewCanonicalHash @($Run,$Resolved))) { throw 'Revalidate the original submission before rendering.' }
    if ($Plan.AssessmentTextMode -cne 'Reviewed' -or $Run.Accounts.Count -ne $Rows.Count -or
        $Resolved.Outcome -cnotin 'Wording only','Unchanged' -or $Resolved.Conflicts.Count -or
        $Resolved.LedgerHash -cnotmatch '^[A-F0-9]{64}$' -or $Resolved.LedgerHash -cne $Run.Safety.Digest -or
        (($Resolved.Outcome -ceq 'Wording only') -ne ($Resolved.Changes.Count -gt 0))) { throw 'No approved review projection.' }
    $projection=Get-LoaReviewQuestions $Run
    $copy=Copy-ReviewValue $Rows
    $planCopy=Copy-ReviewValue $Plan
    $index=@{}
    foreach ($a in $Run.Accounts) {
        if ($a.Row -ne $index.Count+1 -or $a.Row -gt $copy.Count) { throw 'Invalid account position.' }
        $row=$copy[$a.Row-1]
        $id=$row.'User Principal Name'
        if (!$id) { throw 'Missing account binding.' }
        $index.Add($id,$row)
    }
    $members=@{}
    $packages=@(foreach($phase in $planCopy.Phases){$phase.Packages})+@($planCopy.ComplianceLane)
    foreach ($package in $packages) {
        if ($package.Tags -contains 'UNASSIGNED_POOL' -or $package.Tags -contains 'TEAMS_ROOMS_BASIC') { continue }
        foreach ($u in $package.Users) {
            if (!$index.ContainsKey($u.UPN)) { throw 'Unknown remediation member.' }
            $members[$u.UPN]=$true
        }
    }
    $byOccurrence=@{}
    foreach ($c in $Resolved.Changes) { $byOccurrence.Add($c.OccurrenceKey,$c) }
    $matched=0
    $affected=@{}
    $counts=@{Assessment=@{Confirmed=0;Open=0};Actions=@{Confirmed=0;Open=0}}
    foreach ($rowNumber in $projection.HeldRows) {
        $counts.Assessment.Open++
        if ($members.ContainsKey($copy[$rowNumber-1].'User Principal Name')) { $counts.Actions.Open++ }
    }
    foreach ($q in $projection.Questions) {
        $answer=''
        $links=0
        foreach ($link in $q.Links) {
            $c=$byOccurrence[$link.OccurrenceKey]
            if (!$c) { continue }
            if ($c.QuestionKey -cne $q.QuestionKey -or $c.AccountKey -cne $q.AccountKey -or
                $c.OccurrenceKey -cne $link.OccurrenceKey -or $c.DetailHash -cne $link.DetailHash -or
                $c.Code -cnotin 'Yes','No' -or ($answer -and $answer -cne $c.Code)) { throw 'Unapproved or inconsistent fact.' }
            $answer=$c.Code
            $links++
            $matched++
        }
        if ($links -and $links -ne $q.LinkCount) { throw 'Partial confirmation of a shared fact.' }
        if ($links) { $affected[$q.AccountKey]=$true }
        $scopes=@('Assessment')
        if ($members.ContainsKey($copy[$q.Row-1].'User Principal Name')) { $scopes+='Actions' }
        $original=$Run.Accounts[$q.Row-1].Findings[$q.Position-1]
        foreach ($scope in $scopes) {
            if ($links) { $counts[$scope].Confirmed++ }
            if (!$links -or !(Test-ReviewFactClosed $original)) { $counts[$scope].Open++ }
        }
    }
    if ($matched -ne $Resolved.Changes.Count) { throw 'Unknown or duplicate occurrence.' }
    foreach ($a in $Run.Accounts) {
        if (!$affected.ContainsKey($a.AccountKey)) { continue }
        Set-ReviewAccountDisplay $copy[$a.Row-1] $a $byOccurrence
    }
    foreach ($package in $packages) {
        if ($package.Tags -contains 'UNASSIGNED_POOL' -or $package.Tags -contains 'TEAMS_ROOMS_BASIC') { continue }
        foreach ($u in $package.Users) {
            $r=$index[$u.UPN]
            if ($u -is [Collections.IDictionary]) {
                $u['AssessmentSummary']=$r.'Assessment Summary'
                $u['AssessmentDetails']=$r.'Assessment Details'
            } else {
                $u|Add-Member NoteProperty AssessmentSummary $r.'Assessment Summary' -Force
                $u|Add-Member NoteProperty AssessmentDetails $r.'Assessment Details' -Force
            }
        }
    }
    @{Rows=$copy;Plan=$planCopy;Counts=$counts}
}
Export-ModuleMember -Function New-LoaReviewedDisplay,Resolve-LoaReviewDecisions,Get-LoaReviewLedgerHash,New-LoaReviewRun,Add-LoaReviewOccurrence,Complete-LoaReviewRun,Assert-LoaReviewRoot,Assert-LoaReviewArchive,Get-LoaReviewQuestions

# R6. The receipt is trusted only in the ACL-protected, local run directory.
function Assert-ReviewEqual($Expected,$Actual) {
    if ((Get-ReviewCanonicalHash $Expected) -cne (Get-ReviewCanonicalHash $Actual)) {
        throw 'Review evidence mismatch.'
    }
}

function Get-ReviewInvestigationMarker($Manifest) {
    if ($Manifest.QueueVersion -ne 3) { return }
    $Manifest.CaBinding
    # Include held siblings and investigations even if nobody answered.
    $seen=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
    foreach ($a in $Manifest.Accounts) {
        foreach ($f in $a.Findings) {
            if (!$f.CaEvidence) { continue }
            $key=Get-ReviewCaInvestigation $f $a
            if ($seen.Add($key)) { $key; $f.CaEvidence.SubjectRef }
        }
    }
}

function Assert-ReviewCleanFile($Path,$Markers) {
    $needles=@($Markers|Where-Object {$_}|Sort-Object -Unique)
    if (!$needles.Count) { return }
    $pattern=[regex]::new((@($needles|ForEach-Object {[regex]::Escape($_)}) -join '|'),[Text.RegularExpressions.RegexOptions]::IgnoreCase)
    function Test-Text($Text) {
        $plain=[Net.WebUtility]::HtmlDecode($Text)
        $plain=$plain -replace '\\u([a-fA-F0-9]{4})',{[char][Convert]::ToInt32($_.Groups[1].Value,16)}
        if ($pattern.IsMatch($plain) -or $pattern.IsMatch([Uri]::UnescapeDataString($plain)) -or
            $pattern.IsMatch(($plain -replace '<[^>]*>',''))) { throw 'Private marker in report.' }
    }
    if ([IO.Path]::GetExtension($Path) -notin '.xlsx','.docx') { Test-Text ([IO.File]::ReadAllText($Path));return }
    $zip=[IO.Compression.ZipFile]::OpenRead($Path)
    try {
        $seen=@{}
        foreach ($entry in $zip.Entries) {
            $seen.Add($entry.FullName,$true)
            Test-Text $entry.FullName
            if ($entry.Length -gt 256MB -or $entry.FullName -match '(^|/)\.\./|vbaProject|embeddings/') { throw 'Unexpected report part.' }
            $s=[IO.StreamReader]::new($entry.Open())
            try { Test-Text ($s.ReadToEnd()) } finally { $s.Dispose() }
        }
    } finally { $zip.Dispose() }
}

function Get-ReviewFileMap($Root,$Markers) {
    $null=Assert-ReviewLocalPath $Root
    Assert-LoaPrivateItem $Root
    $map=[ordered]@{}
    foreach ($item in Get-ChildItem -LiteralPath $Root -Force) {
        Assert-LoaPrivateItem $item.FullName
        if ($item.PSIsContainer) { throw 'Unexpected report directory.' }
        $map[$item.Name]=(Get-FileHash -LiteralPath $item.FullName).Hash
        if ($Markers) { Assert-ReviewCleanFile $item.FullName $Markers }
    }
    $map
}

function Get-ReviewEnvironment($Source,$Manifest) {
    $inputs=Get-LoaReviewInput $Source
    $engines=Get-LoaReviewEngine $Source $Manifest.Profile
    if ($Manifest.Profile -eq 'Standard') {
        # The entry point contains the renderer. Permit the exact #513 to #514
        # CLI-only upgrade (LF and CRLF), never an arbitrary replacement.
        $entry='Invoke-LOAReportRegeneration.ps1'
        $original=$Manifest.Templates[$entry]
        $current=$inputs[$entry]
        $upgrade=$original -cin @(
            '9A9151027343DABA1BA62D6E093CBF93DBA12CD0F8AADDEBB54C47380A88AB5F'
            '50A852A019A695215A9DD7131434FA0C138ACA608A70231075323DD08F1EBDCF'
        ) -and $current -cin @(
            '8C073F6D35A407C0BE82271AB4E95E72432AD926AB45126821CD110069532252'
            'E1EFB44E30B97267C1A85492A4A1ACACCBBB913BB68BCB701BEC7E9ED3620EE4'
        )
        if ($original -isnot [string] -or !$current -or ($original -cne $current -and !$upgrade)) {
            throw 'Changed report inputs.'
        }
    }
    foreach ($name in @($Manifest.Code.Keys)+@($Manifest.Templates.Keys)) {
        # The Standard entry point was checked above. Secure uses its own renderer.
        if ($name -in 'Invoke-M365LOA.ps1','Invoke-LOAReportRegeneration.ps1','modules/ConsultantReview.psm1','modules/ConsultantReviewWorkbook.psm1' -or $name -like 'scenarios/*') { continue }
        $expected=if ($Manifest.Code.Contains($name)) { $Manifest.Code[$name] } else { $Manifest.Templates[$name] }
        if (!$inputs.Contains($name) -or $inputs[$name] -cne $expected) { throw 'Changed report inputs.' }
    }
    foreach ($key in 'DocxEntryHash','DocxPackageHash','EPPlusHash','ImportExcelHash') {
        if ($Manifest.Profile -eq 'Secure' -and $key -like 'Docx*') { continue }
        if (!$engines[$key] -or $engines[$key] -cne $Manifest.Engines[$key]) { throw 'Renderer unavailable or changed.' }
    }
    @{Inputs=$inputs;Engines=$engines;Locale=[cultureinfo]::CurrentCulture.Name;UI=[cultureinfo]::CurrentUICulture.Name}
}

function Write-ReviewRecord($Path,$Record,[switch]$Replace) {
    $bytes=[Text.Encoding]::UTF8.GetBytes((ConvertTo-Json -InputObject $Record -Depth 80 -Compress -WarningAction Stop))
    $temp=$Path+'.'+[guid]::NewGuid().ToString('N')
    $stream=[IO.File]::Open($temp,'CreateNew','Write','None')
    try { $stream.Write($bytes);$stream.Flush($true) } finally { $stream.Dispose() }
    [IO.File]::Move($temp,$Path,$Replace.IsPresent)
}

function Read-ReviewRecord($Path) {
    $null=Assert-ReviewLocalPath $Path
    Assert-LoaPrivateItem $Path
    [IO.File]::ReadAllText($Path)|ConvertFrom-Json -AsHashtable -DateKind String -Depth 90
}

function Get-ReviewPublishedFiles($Path,$Record) {
    if ($Record.Profile -eq 'Secure') {
        $null=Assert-ReviewLocalPath $Path
        Assert-LoaPrivateItem $Path
        if (@(Get-ChildItem -LiteralPath $Path -Force).Count -ne 1) { throw 'Unexpected publication contents.' }
        $Path=Join-Path $Path 'deliverables'
    }
    Get-ReviewFileMap $Path
}

function Get-ReviewHistory($Run,$ManifestHash,$Destination) {
    $head=@{Revision=0;Hash='';Decisions=@();Target='';Files=@{}}
    $list=@(Get-ChildItem -LiteralPath $Run.Folder -Filter 'accepted-*' -Force|Sort-Object Name)
    foreach ($item in $list) {
        $next=$head.Revision+1
        if ($item.Name -cne ('accepted-{0:D8}.json' -f $next)) { throw 'Missing receipt.' }
        $record=Read-ReviewRecord $item.FullName
        if ($record.Version -ne 1 -or $record.Revision -ne $next -or $record.Parent -cne $head.Hash -or
            $record.ManifestHash -cne $ManifestHash -or $record.Destination -ne $Destination -or
            $record.Digest -cne (Get-ReviewCanonicalHash $record.Decisions)) { throw 'Invalid receipt.' }
        $head=$record
        $head.Hash=(Get-FileHash -LiteralPath $item.FullName).Hash
    }
    if ($head.Revision) {
        $seal=Read-ReviewRecord "$($Run.Folder)/head.json"
        if ($seal.Revision -ne $head.Revision -or $seal.Hash -cne $head.Hash) { throw 'History is incomplete.' }
        if ($head.Target) {
            try { Assert-ReviewEqual $head.Files (Get-ReviewPublishedFiles $head.Target $head) }
            catch { throw 'Previous output unavailable.' }
        }
    } elseif (Test-Path -LiteralPath "$($Run.Folder)/head.json") { throw 'Missing history.' }
    $head
}

function Complete-ReviewTransaction($Run,$Destination,$ManifestHash) {
    $journal="$($Run.Folder)/pending.json"
    $j=Read-ReviewRecord $journal
    if ($j.Version -ne 1 -or $j.Id -cnotmatch '^[a-f0-9]{32}$' -or $j.Destination -ne $Destination -or
        $j.ManifestHash -cne $ManifestHash -or $j.Revision -lt 1) { throw 'Ambiguous publication.' }
    $stage=Assert-ReviewLocalPath (Join-Path $Run.Folder "work-$($j.Id)")
    Assert-LoaPrivateItem $stage
    $path="$stage/receipt.json"
    $record=Read-ReviewRecord $path
    if ((Get-FileHash -LiteralPath $path).Hash -cne $j.Hash -or $record.Revision -ne $j.Revision -or
        $record.ManifestHash -cne $ManifestHash -or $record.Destination -ne $Destination) { throw 'Damaged publication record.' }
    $book="$($Run.Folder)/ConsultantReview.xlsx"
    $fresh="$stage/next.xlsx"
    Assert-LoaPrivateItem $book
    $hash=(Get-FileHash -LiteralPath $book).Hash
    if ($hash -cnotin $record.WorkbookHash,$record.NextHash) { throw 'Changed workbook.' }
    if ($hash -cne $record.NextHash) {
        Assert-LoaPrivateItem $fresh
        if ((Get-FileHash -LiteralPath $fresh).Hash -cne $record.NextHash) { throw 'Missing next workbook.' }
    }
    $accepted=Join-Path $Run.Folder ('accepted-{0:D8}.json' -f $record.Revision)
    $seal="$($Run.Folder)/head.json"
    if (Test-Path -LiteralPath $seal) {
        $prior=Read-ReviewRecord $seal
        if (!(($prior.Hash -ceq $record.Parent -and $prior.Revision -eq $record.Revision-1) -or
            ($prior.Hash -ceq $j.Hash -and $prior.Revision -eq $record.Revision))) { throw 'Unexpected revision.' }
    } elseif ($record.Revision -ne 1) { throw 'Missing parent.' }
    if ($record.Publish) {
        $target=Join-Path $Destination ('Reviewed-{0}-{1:D8}' -f $record.Stamp,$record.Revision)
        if ($target -cne $record.Target) { throw 'Wrong destination.' }
        $ready="$stage/candidate/Reproduced"
        $moved=[IO.Directory]::Exists($target)
        if ($moved -eq [IO.Directory]::Exists($ready)) { throw 'Ambiguous move.' }
        if (!$moved) {
            if ((Test-Path -LiteralPath $accepted) -or (Test-Path -LiteralPath "$($Run.Folder)/disputes")) { throw 'Unexpected publication state.' }
            $parent=Get-ReviewHistory $Run $ManifestHash $Destination
            if ($parent.Hash -cne $record.Parent -or $parent.Revision+1 -ne $record.Revision) { throw 'Invalid parent.' }
            $manifest=Read-ReviewRecord "$($Run.Folder)/manifest.json"
            Assert-ReviewEqual $record.ApplyEnvironment (Get-ReviewEnvironment $(if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {$global:LoaMemoryRoot} else {Split-Path $PSScriptRoot -Parent}) $manifest)
            Assert-LoaReviewArchive @Run
            if ((Get-FileHash -LiteralPath "$($Run.Folder)/manifest.json").Hash -cne $ManifestHash -or
                (Get-FileHash -LiteralPath $book).Hash -cne $record.WorkbookHash) { throw 'Changed publication source.' }
            Assert-ReviewEqual $record.Files (Get-ReviewPublishedFiles $ready $record)
            $null=Assert-ReviewLocalPath $Destination
            [IO.Directory]::Move($ready,$target)
        }
        Assert-ReviewEqual $record.Files (Get-ReviewPublishedFiles $target $record)
    }
    if (![IO.File]::Exists($accepted)) {
        $temporary=Join-Path $Run.Folder ('.receipt-'+[guid]::NewGuid().ToString('N'))
        [IO.File]::Copy($path,$temporary)
        [IO.File]::Move($temporary,$accepted)
    }
    Assert-LoaPrivateItem $accepted
    if ((Get-FileHash -LiteralPath $accepted).Hash -cne $j.Hash) { throw 'Receipt collision.' }
    Write-ReviewRecord $seal @{Revision=$record.Revision;Hash=$j.Hash} -Replace
    if ($hash -cne $record.NextHash) { [IO.File]::Move($fresh,$book,$true) }
    [IO.File]::Delete($journal)
    $record
}


function ConvertTo-ReviewWordPart($Name,[string]$Xml) {
    # Word assigns fresh editing IDs on every desktop refresh. Preserve text,
    # fields, relationships, layout and the actual numbering definitions.
    if ($Name -ceq 'docProps/core.xml') {
        return $Xml -creplace '(<dcterms:(?:created|modified)\b[^>]*>)[0-9T:Z.\-]+<','$1<'
    }
    if ($Name -ceq 'word/settings.xml') {
        $Xml=$Xml -creplace '(<w:(?:rsidRoot|rsid) w:val=")[A-F0-9]{8}"','$1"'
        return $Xml -creplace '(<w1[45]:docId w1[45]:val=")(?:[A-F0-9]{8}|\{[A-F0-9-]{36}\})"','$1"'
    }
    if ($Name -cne 'word/numbering.xml') {
        return $Xml -creplace ' (w14:paraId|w:rsidR|w:rsidRDefault)="[A-F0-9]{8}"',' $1=""'
    }
    $Xml=$Xml -creplace '(<w:(?:nsid|tmpl) w:val="| w:tplc=")[A-F0-9]{8}"','$1"'
    $Xml=$Xml -creplace ' w16cid:durableId="\d+"',''
    $definitions=@{}
    $stable=$Xml -creplace '(?s)<w:abstractNum w:abstractNumId="(\d+)"(.*?)</w:abstractNum>',{
        $definitions.Add($_.Groups[1].Value,(Get-ReviewDigest $_.Groups[2].Value))
        ''
    }
    $stable=$stable -creplace '<w:abstractNumId w:val="(\d+)"/>',{
        $key=$_.Groups[1].Value
        if (!$definitions.ContainsKey($key)) { throw 'Unknown list definition.' }
        '<w:abstractNumId w:val="'+$definitions[$key]+'"/>'
    }
    $stable+(@($definitions.Values|Sort-Object) -join ',')
}

function Get-ReviewWordParts($Path) {
    $parts=@{}
    $zip=[IO.Compression.ZipFile]::OpenRead($Path)
    try {
        foreach ($entry in $zip.Entries) {
            if ($entry.FullName -ceq 'word/document.xml') { continue }
            $stream=$entry.Open()
            try {
                if ($entry.FullName -cmatch '^(docProps/core|word/(?:numbering|settings|header\d+|footer\d+|footnotes|endnotes))\.xml$') {
                    $reader=[IO.StreamReader]::new($stream)
                    try { $xml=$reader.ReadToEnd() } finally { $reader.Dispose() }
                    $stable=ConvertTo-ReviewWordPart $entry.FullName $xml
                    $hash=[Security.Cryptography.SHA256]::HashData([Text.Encoding]::UTF8.GetBytes($stable))
                } else { $hash=[Security.Cryptography.SHA256]::HashData($stream) }
                $parts.Add($entry.FullName,[Convert]::ToHexString($hash))
            } finally { $stream.Dispose() }
        }
    } finally { $zip.Dispose() }
    $parts
}

function Assert-ReviewRender($Context,$Archive,$Markers) {
    $m=$Context.Manifest
    $stamp=$m.Stamp
    $dir=$Context.Output
    $snap=$Context.Snapshot
    $facts=$snap.Facts|ConvertTo-Json -Depth 20|ConvertFrom-Json -AsHashtable
    $facts.Remove('Mode')
    Assert-ReviewEqual $m.Safety.Facts $facts
    $original=Read-ReviewPlan "$Archive/M365_RemediationPlan_$stamp.html"
    $observed=Read-ReviewPlan "$dir/M365_RemediationPlan_$stamp.html"
    $rows=@{}
    foreach ($row in $Context.Rows) { $rows.Add($row.'User Principal Name',$row) }
    $expectedHeat=[IO.File]::ReadAllText("$Archive/M365_OptimizationHeatmap_$stamp.html")
    $actualHeat=[IO.File]::ReadAllText("$dir/M365_OptimizationHeatmap_$stamp.html")
    $profiles=@(Read-LoaEmbeddedData $expectedHeat USERS)
    if ($Context.Resolved) {
        $packages=@(foreach ($phase in $original.Phases) { $phase.Packages })+@($original.ComplianceLane)
        foreach ($u in @($profiles)+@(foreach ($pkg in $packages){$pkg.Users})) {
            $r=$rows[$u.UPN]
            if (!$r) { continue }
            $u.AssessmentSummary=$r.'Assessment Summary'
            $u.AssessmentDetails=$r.'Assessment Details'
        }
    }
    Assert-ReviewEqual $profiles @(Read-LoaEmbeddedData $actualHeat USERS)
    Assert-ReviewEqual @(Read-LoaEmbeddedData $expectedHeat TILES) @(Read-LoaEmbeddedData $actualHeat TILES)
    Assert-ReviewEqual $original $observed
    $secure=$m.Profile -eq 'Secure'
    $expected=@()
    foreach ($type in 'RemediationPlan','OptimizationHeatmap','LicenseAssessment','AssessmentReport','RemediationProposal') {
        $ext=if ($type -like '*Report' -or $type -eq 'RemediationProposal') {'docx'} elseif ($type -eq 'LicenseAssessment') {'xlsx'} else {'html'}
        if ($secure -and $ext -eq 'docx') { continue }
        $name="M365_$($type)_$stamp.$ext"
        $expected+=$name
        if ($ext -eq 'docx') {
            Assert-ReviewEqual (Get-ReviewWordParts "$Archive/$name") (Get-ReviewWordParts "$dir/$name")
            $old=Get-LoaWordBodyText "$Archive/$name"
            $new=Get-LoaWordBodyText "$dir/$name"
            $notice=if ($type -eq 'AssessmentReport') {$snap.Public.AssessmentReview} else {$snap.Public.ActionsReview}
            $label=$snap.Public.Label
            $new=$new.Replace($label,($label -split ' · Regenerated ')[0])
            $days=$label -split ' · '
            $new=$new.Replace("Prepared on $($days[3].Substring(12))","Prepared on $($days[1])")
            if ($notice) {
                if ([regex]::Matches($new,[regex]::Escape($notice)).Count -ne 1) { throw 'Review notice mismatch.' }
                $new=$new.Replace($notice,'')
            }
            if (($new -replace '\r?\n+',' ') -cne ($old -replace '\r?\n+',' ')) { throw 'Word content mismatch.' }
        }
    }
    $support="$dir/Supporting"
    $validation="$dir/Validation"
    $extra=Get-ReviewFileMap $support $Markers
    if ($secure) { $evidence=@{OutputHashes=$Context.RenderHashes} }
    else {
        $checks=Get-ReviewFileMap $validation $Markers
        if ($checks.Count -ne 2 -or !$checks['AssessmentComparison.html']) { throw 'Unexpected validation content.' }
        $evidence=Read-ReviewRecord "$validation/Reconciliation.json"
    }
    if ($extra.Count -ne 3 -or
        !$extra["M365_LicenseOptimization_$stamp.xlsx"] -or !$extra["M365_ExecutiveSummary_$stamp.csv"] -or
        !$extra["M365_OptimizationSummary_$stamp.txt"]) { throw 'Unexpected support content.' }
    foreach ($item in $extra.Keys) {
        if ($extra[$item] -cne $evidence.OutputHashes["Supporting/$item"]) { throw 'Support hash mismatch.' }
    }
    Assert-ReviewExcel $Context "$dir/M365_LicenseAssessment_$stamp.xlsx" "$support/M365_LicenseOptimization_$stamp.xlsx"
    if (!$Context.Resolved) {
        # The archived customer workbook is independent of both current renders.
        # The detailed workbook is generated from CSV and has no archived counterpart.
        $baseline=@{Rows=$Context.Rows;Snapshot=$Context.Snapshot}
        Assert-ReviewExcel $baseline "$Archive/M365_LicenseAssessment_$stamp.xlsx" $null
        foreach ($key in $baseline.Cells.Keys) {
            if ($baseline.Cells[$key] -cne $Context.Cells[$key]) { throw 'Archived workbook mismatch.' }
        }
        $customerKeys=@($Context.Cells.Keys|Where-Object {$_ -notlike 'M365_LicenseOptimization_*'})
        if ($customerKeys.Count -ne $baseline.Cells.Count) { throw 'Archived sheet mismatch.' }
    }
    foreach ($leaf in 'Supporting','Validation') {
        if ($secure -and $leaf -eq 'Validation') { continue }
        [IO.Directory]::Move("$dir/$leaf",(Join-Path (Split-Path $dir) $leaf))
    }
    $files=Get-ReviewFileMap $dir $Markers
    if ($files.Count -ne $expected.Count) { throw 'Unexpected report count.' }
    foreach ($name in $expected) {
        if (!$files[$name] -or $files[$name] -cne $evidence.OutputHashes[$name]) { throw 'Report hash mismatch.' }
    }
    $Context.Files=$files
}

# Independent readback of the Office display contract. A changed renderer must still match this presentation.
function Format-LoaExpectedOfficeText {
    param([string]$Text)
    $Text = $Text -replace '\bSKUs\b','licenses' -replace '\bSKU\(s\)','licenses' -replace '\bSKU\b','license' -replace ' -- ',' — '
    $Text -creplace '€(\d{1,3}(?:[.,\u00a0\u202f]\d{3})+|\d+)[.,](\d{2})(?!\d|[.,]\d)', {
        $m = $_
        if ($Text.Substring($m.Index+$m.Length) -match '^\s*(?:/\s*mo|(?:per|a|each) month|monthly)' -or
            $Text.Substring(0,$m.Index) -match '\bmonthly (?:cost|price|rate)(?: is|:)?\s*$') { return $m.Value }
        $amount = [decimal](($m.Groups[1].Value -replace '\D','') + '.' + $m.Groups[2].Value)
        '€' + [math]::Round($amount,0,[MidpointRounding]::AwayFromZero).ToString('N0',[cultureinfo]::InvariantCulture)
    }
}

function Format-LoaExpectedOfficeSummary {
    param([string]$Text)
    $paragraphs = foreach ($paragraph in ((Format-LoaExpectedOfficeText $Text) -split '\r?\n\s*\r?\n')) {
        $parts = @($paragraph.Trim() -csplit '(?<=[.!?])\s+(?=[A-Z0-9])')
        $parts[0]
        if ($parts.Count -gt 1) {
            $notes = [Collections.Generic.List[string]]::new()
            foreach ($part in $parts[1..($parts.Count-1)]) {
                if ($part -match '^(?:The (?:€|conditional annual|annual)|Potential annual savings|Estimated annual)') {
                    if ($notes.Count) { ($notes -join "`n"); $notes.Clear() }
                    $part
                } else { $notes.Add("• $part") }
            }
            if ($notes.Count) { $notes -join "`n" }
        }
    }
    $paragraphs -join "`n"
}
function Assert-ReviewExcel($Context,$Customer,$Detailed) {
    $rows=@{}
    foreach ($r in $Context.Rows) { $rows[$r.'User Principal Name']=$r }
    $labels=(Get-LoaTagDisplay).DisplayMap
    $Context.Cells=[ordered]@{}
    foreach ($path in $Customer,$Detailed) {
        if (!$path) { continue }
        $book=Open-ExcelPackage -Path $path
        try {
            $full=@{}
            $seen=@{}
            $sheet=$book.Workbook.Worksheets['Full Findings']
            if ($sheet) {
                if ($sheet.Dimension.End.Column -ne 3) { throw 'Unexpected full finding columns.' }
                foreach ($cell in $sheet.Cells) {
                    if ($cell.Comment -or $cell.Formula) { throw 'Unexpected full finding mismatch.' }
                }
                $Context.Cells['FullHeaders']=Get-ReviewCanonicalHash @(1..3|ForEach-Object {$sheet.Cells[1,$_].Text})
                for ($i=2;$i -le $sheet.Dimension.End.Row;$i++) {
                    $key=$sheet.Cells[$i,1].Text+'|'+$sheet.Cells[$i,2].Text
                    $full[$key]+=$sheet.Cells[$i,3].Text
                }
            }
            foreach ($ws in $book.Workbook.Worksheets) {
                if (!$ws.Dimension -or $ws.Name -eq 'Full Findings') { continue }
                $columns=@{}
                for ($c=1;$c -le $ws.Dimension.End.Column;$c++) { $columns[$ws.Cells[1,$c].Text]=$c }
                $idCol=$columns['User Principal Name']
                $summary=if ($path -eq $Customer) {$columns.Assessment} else {$columns['Assessment Summary']}
                $detail=if ($path -eq $Customer) {$columns['Supporting Findings']} else {$columns['Assessment Details']}
                if ($ws.Name -eq 'User Report' -and (!$idCol -or !$summary -or !$detail)) { throw 'Missing display columns.' }
                $data=[Collections.Generic.List[object]]::new()
                foreach ($cell in $ws.Cells) {
                    if ($idCol -and $summary -and ($cell.Start.Column -in $summary,$detail -or
                        $ws.Cells[1,$cell.Start.Column].Text -like 'Assessment Details (part *)')) { continue }
                    if ($null -ne $cell.Value -or $cell.Comment -or $cell.Formula) {
                        if ($cell.Value -is [string] -and !$cell.Value.Length -and !$cell.Comment -and !$cell.Formula) { continue }
                        $value=$cell.Value
                        # CSV replay stores native Excel booleans as True/False text.
                        if ($value -is [bool]) { $value=$value.ToString() }
                        if ($ws.Name -eq 'Assessments' -and $cell.Start.Column -eq 1 -and $Context.Snapshot.Public.Label -and
                            $value -ceq $Context.Snapshot.Public.Label) { $value=($value -split ' · Regenerated ')[0] }
                        $data.Add(@($cell.Address,$value,$cell.Formula,$cell.Comment.Text))
                    }
                }
                $Context.Cells[([IO.Path]::GetFileName($path)+'/'+$ws.Name)]=Get-ReviewCanonicalHash $data.ToArray()
                if (!$summary -or !$detail -or !$idCol) { continue }
                for ($i=2;$i -le $ws.Dimension.End.Row;$i++) {
                    $id=$ws.Cells[$i,$idCol].Text
                    $r=$rows[$id]
                    if (!$r) { throw 'Unknown workbook account.' }
                    $s=$ws.Cells[$i,$summary]
                    $d=$ws.Cells[$i,$detail]
                    if ($s.Formula -or $d.Formula -or $d.Comment -or ($s.Comment -and ($path -eq $Detailed -or $s.Text.Length -le 240))) {
                        throw 'Unexpected display formula or comment mismatch.'
                    }
                    if ($path -eq $Detailed) {
                        $text=$d.Text
                        for ($n=2; $columns["Assessment Details (part $n)"]; $n++) {
                            $segment=$ws.Cells[$i,$columns["Assessment Details (part $n)"]]
                            $piece=$segment.Text
                            if ($segment.Comment -or $segment.Formula -or ($piece -and !$piece.StartsWith('Continued: ',[StringComparison]::Ordinal))) { throw 'Unexpected continuation mismatch.' }
                            if ($piece) { $text+=$piece.Substring('Continued: '.Length) }
                        }
                        if ($s.Text -cne $r.'Assessment Summary' -or
                            $text -cne ($r.'Assessment Details' -replace ' \| ',([string][char]10*2))) { throw 'Detail mismatch.' }
                    } else {
                        $expected=Format-LoaExpectedOfficeSummary $r.'Assessment Summary'
                        if ($s.Text -cne $expected) { throw 'Customer summary mismatch.' }
                        if ($expected.Length -gt 240 -and (!$s.Comment -or ($s.Comment.Text -replace '\s','') -cne ($expected -replace '\s',''))) { throw 'Customer comment mismatch.' }
                        if ($s.Hyperlink -and ($full["$id|Assessment"] -replace '\s','') -cne ($expected -replace '\s','')) { throw 'Full summary mismatch.' }
                        if ($s.Hyperlink) { $seen["$id|Assessment"]=$true }
                        $parts=@($r.'Assessment Details' -split ' \| ')
                        $tags=@($r.'All Tags' -split '\s*;\s*')
                        $lines=@(for ($j=0;$j -lt $parts.Count;$j++) {
                            if ($parts.Count -gt 1 -and $tags.Count -eq $parts.Count -and $labels[$tags[$j]]) { $labels[$tags[$j]] }
                            Format-LoaExpectedOfficeText $parts[$j]
                        })
                        if ($d.Hyperlink) {
                            $seen["$id|Supporting Findings"]=$true
                            if ($d.Text -cne 'View supporting findings ↗' -or
                                $full["$id|Supporting Findings"] -cne (($lines -join '') -replace '\r?\n','')) { throw 'Full detail mismatch.' }
                        } elseif ($d.Text -cne ($lines -join '')) { throw 'Compact detail mismatch.' }
                    }
                }
            }
            if ($full.Count -ne $seen.Count) { throw 'Unlinked full finding mismatch.' }
        } finally { $book.Dispose() }
    }
}

function Invoke-ReviewRenderPair($Stage,$Render,$Inputs,$Review) {
    $control=@{Style=$Review.Style;Manifest=$Review.Manifest}
    foreach ($kind in 'control','candidate') {
        $ctx=if ($kind -eq 'control') {$control} else {$Review}
        $path=Join-Path $Stage $kind
        & $Render $Inputs.Archive $path $ctx *> $null
        if ($ctx.Output -ne (Join-Path $path 'Reproduced')) { throw 'Unexpected renderer output.' }
        Assert-ReviewRender $ctx $Inputs.Archive $Inputs.Markers
    }
    Assert-ReviewEqual $control.Cells $Review.Cells
    foreach ($type in 'RemediationPlan','OptimizationHeatmap') {
        $name="M365_$($type)_$($Review.Manifest.Stamp).html"
        $views=@(foreach ($ctx in $control,$Review) {
            [IO.File]::ReadAllText("$($ctx.Output)/$name") -creplace '(?m)^([ \t]*const (?:USERS|REMPLAN)\s*=\s*)[^\r\n]+?;[ \t]*\r?$','$1;'
        })
        if ($views[0] -cne $views[1]) { throw 'Dashboard template mismatch.' }
    }
}

function Invoke-ReviewSameDayRender($Stage,$Render,$Inputs,$Review) {
    # Every report prints the day it was made, and each one reads the clock itself. When the day changes while the pair is
    # made, the reports can differ in that day alone: between the two renders, and on Standard inside one. Make both again
    # and compare those, whatever ended the first attempt: a lasting error ends the second one too. The comparison stays
    # exact, and an error on one and the same day stands.
    $day=(Get-Date).Date
    try { Invoke-ReviewRenderPair $Stage $Render $Inputs $Review }
    catch { if ((Get-Date).Date -eq $day) { throw } }
    if ((Get-Date).Date -eq $day) { return }
    # Publication and recovery look for the pair under these names, so the first one makes way. It stays in the private work
    # folder like the other work files. No publication is pending yet: after a crash here the next Apply starts afresh.
    $earlier=Join-Path $Stage 'earlier-day'
    New-LoaPrivateDirectory $earlier
    foreach ($kind in 'control','candidate') {
        $path=Join-Path $Stage $kind
        if ([IO.Directory]::Exists($path)) {
            Invoke-LoaFileRetry { param($from,$to) [IO.Directory]::Move($from,$to) } $path (Join-Path $earlier $kind)
        }
    }
    Invoke-ReviewRenderPair $Stage $Render $Inputs $Review
}


function Invoke-LoaReviewApply {
    <# .SYNOPSIS
    Validate or publish a complete revision from the original audit.
    #>
    param($Run,[string]$Destination,[string]$Stamp,[scriptblock]$Render,
          [switch]$Preview,[int]$Supersede=-1,[string]$Reason,[string]$Style)
    $ErrorActionPreference='Stop'
    $Run.Folder=Assert-ReviewLocalPath $Run.Folder
    $Run.Archive=Assert-ReviewLocalPath $Run.Archive
    $Destination=Assert-ReviewLocalPath $Destination
    $secure=$Run.Archive -eq (Join-Path $Run.Folder 'archive')
    if ($secure -ne ($env:LOA_OUTPUT_PROFILE -eq 'Secure')) { throw 'Review host profile mismatch.' }
    if (!$secure) { Assert-LoaReviewRoot $Run.Folder $Run.Archive }
    Assert-LoaReviewRoot $Run.Folder $Destination
    if ([IO.Path]::GetPathRoot($Destination) -ne [IO.Path]::GetPathRoot($Run.Folder) -or
        ($Destination+'\').StartsWith($Run.Archive+'\',[StringComparison]::OrdinalIgnoreCase) -or
        ($Run.Archive+'\').StartsWith($Destination+'\',[StringComparison]::OrdinalIgnoreCase)) { throw 'Invalid publication directory.' }
    $handle=$null
    $lock=Join-Path $Run.Folder 'apply.lock'
    if (Test-Path -LiteralPath $lock) { Assert-LoaPrivateItem $lock }
    try {
        if (!$Preview) { $handle=[IO.File]::Open($lock,'OpenOrCreate','ReadWrite','None') }
        elseif ([IO.File]::Exists($lock)) { $handle=[IO.File]::Open($lock,'Open','Read','None') }
    } catch { throw 'Run locked.' }
    $phase=$null
    try {
        Assert-LoaReviewArchive @Run
        $phase='Validation'
        $m=Read-ReviewRecord "$($Run.Folder)/manifest.json"
        $header=(Get-FileHash -LiteralPath "$($Run.Folder)/manifest.json").Hash
        if ($m.Stamp -cne $Stamp -or $m.Settings.OutputProfile -cne $m.Profile -or
            $m.Settings.AssessmentTextMode -cne 'Reviewed' -or $m.Settings.WordStyle -cnotin 'Classic','Current' -or
            ($Style -and $Style -ne $m.Settings.WordStyle) -or $m.Settings.Period -cne $m.Safety.Facts.Period) { throw 'Review settings mismatch.' }
        $journal="$($Run.Folder)/pending.json"
        if (Test-Path -LiteralPath $journal) {
            if ($Preview) { throw 'Interrupted apply requires recovery.' }
            $phase='Recovery'
            $null=Complete-ReviewTransaction $Run $Destination $header
            $phase='Validation'
        }
        $head=Get-ReviewHistory $Run $header $Destination
        $revision=[int]$head.Revision
        $book="$($Run.Folder)/ConsultantReview.xlsx"
        Assert-LoaPrivateItem $book
        try { $batch=Read-LoaReviewDecisions $book $Run $revision }
        catch {
            if (!$revision -or $Preview) { throw }
            # A saved copy from the previous revision is valid only for an exact retry.
            $batch=Read-LoaReviewDecisions $book $Run ($revision-1)
            if ((Get-ReviewCanonicalHash $batch.Decisions) -cne $head.Digest) { throw 'Stale workbook.' }
        }
        $digest=Get-ReviewCanonicalHash $batch.Decisions
        $result=@{Revision=$revision;Confirmed=$batch.Answered;Conflicts=0;Open=$batch.Progress.Questions-$batch.Answered;Target='';Outcome='Unchanged'}
        if ($digest -ceq $head.Digest -and !(Test-Path -LiteralPath "$($Run.Folder)/disputes")) {
            if ($batch.ParentRevision -ne $revision -and !$Preview) {
                $temp=Join-Path $Run.Folder ('.refresh-'+[guid]::NewGuid().ToString('N')+'.xlsx')
                [IO.File]::WriteAllBytes($temp,(Export-LoaReviewWorkbook $Run $revision -Accepted $head.Decisions -AsBytes))
                Assert-ReviewEqual $head.Decisions (Read-LoaReviewDecisions $temp $Run $revision).Decisions
                if ((Get-FileHash -LiteralPath $book).Hash -cne $batch.WorkbookHash) { throw 'Workbook changed.' }
                [IO.File]::Move($temp,$book,$true)
            }
            if (!$Preview) {
                $result.Target=$head.Target
                $result.Open=$head.Open
                return $result
            }
        }
        if ($batch.ParentRevision -ne $revision) { throw 'Stale workbook.' }
        # A mismatched renderer must not create a durable dispute on a valid archive.
        $source=if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {$global:LoaMemoryRoot} else {Split-Path $PSScriptRoot -Parent}
        $environment=Get-ReviewEnvironment $source $m
        $resolved=Resolve-LoaReviewDecisions $Run $batch -Preview:$Preview -Revision $revision
        if ($resolved.Outcome -eq 'Invalid') { throw 'Invalid resolution.' }
        if ($resolved.Outcome -eq 'Reconcile') {
            $result.Outcome=if ($resolved.OutstandingDispute -or $batch.Reconcile) { 'Reconcile' } else { 'Restricted' }
            # A rejected batch changes no confirmations. Report the last accepted state.
            $result.Confirmed=@($head.Decisions | Where-Object Status -eq 'Confirmed').Count
            $result.Open=if ($revision) { $head.Open } else { $batch.Progress.Questions+$resolved.HeldCount }
            $result.Conflicts=[Math]::Max(1,$resolved.Conflicts.Count)
            return $result
        }
        $correction=$false
        for ($i=0;$i -lt $head.Decisions.Count;$i++) {
            $old=$head.Decisions[$i]
            $new=$batch.Decisions[$i]
            if ($new.QuestionKey -cne $old.QuestionKey) { throw 'Question drift.' }
            if ($old.Status -in 'Confirmed','Not applicable' -and
                (Get-ReviewCanonicalHash $old) -cne (Get-ReviewCanonicalHash $new)) { $correction=$true }
        }
        if ($correction -and !$Preview -and ($Supersede -ne $revision -or $Reason.Trim().Length -lt 3 -or $Reason.Length -gt 500)) {
            throw 'Correction requires an explicit revision and reason.'
        }
        $archive=Join-Path $Run.Folder 'archive'
        $original=Read-ReviewPlan "$archive/M365_RemediationPlan_$Stamp.html"
        if ($original.AssessmentTextMode -cne 'Reviewed') { throw 'Unsupported archived presentation.' }
        $rows=@(Import-Csv -LiteralPath "$archive/M365_LicenseOptimization_$Stamp.csv")
        if (!$rows.Count -or !$rows[0].PSObject.Properties['Assessment Summary'] -or !$rows[0].PSObject.Properties['Assessment Details']) { throw 'Missing original text.' }
        foreach ($a in $m.Accounts) {
            if ($a.Slots -and !$rows[$a.Row-1].'Assessment Summary') { throw 'Missing original summary.' }
        }
        $review=@{Style=$m.Settings.WordStyle;Manifest=$m;Resolved=$resolved;CheckOnly=$true}
        & $Render $archive $null $review *> $null
        if (!$review.Snapshot -or $review.Snapshot.Facts.Period -cne $m.Settings.Period) { throw 'Missing review preview.' }
        $result.Open=$review.Counts.Assessment.Open
        $presentation=Get-ReviewCanonicalHash @($resolved.Changes|ForEach-Object {@($_.OccurrenceKey,$_.Code)})
        $publish=if ($revision) { $presentation -cne $head.Presentation } else { $batch.Answered -gt 0 }
        if ($Preview) {
            # A first preview must leave no lock file. A competing first writer
            # creates a persistent lock before touching any other state.
            if (!$handle -and [IO.File]::Exists($lock)) { throw 'Run locked.' }
            $result.Outcome='Validated'
            $result.Proposed=$resolved.Changes
            return $result
        }
        if (!$revision -and !@($batch.Decisions|Where-Object {$_.Status -ne 'Pending' -or $_.Note}).Count) { return $result }
        $next=$revision+1
        $id=[guid]::NewGuid().ToString('N')
        $stage=Join-Path $Run.Folder "work-$id"
        New-LoaPrivateDirectory $stage
        [IO.File]::Copy($book,"$stage/submitted.xlsx")
        if ((Get-FileHash -LiteralPath "$stage/submitted.xlsx").Hash -cne $batch.WorkbookHash) { throw 'Workbook changed.' }
        $target=$head.Target
        $files=$head.Files
        if ($publish) {
            if (![IO.Directory]::Exists($Destination)) { New-LoaPrivateDirectory $Destination }
            $target=Join-Path $Destination ('Reviewed-{0}-{1:D8}' -f $Stamp,$next)
            if (Test-Path -LiteralPath $target) { throw 'Version already exists.' }
            $markers=@($m.RunKey,$header,$batch.Operator)+@($m.Accounts.AccountKey)+@($m.Accounts.Findings.OccurrenceKey)+@($batch.Decisions.QuestionKey)
            $markers+=@(Get-ReviewInvestigationMarker $m)
            $markers+=@(@($batch.Decisions.Note)+@($batch.Decisions.Reference)+@($Reason)|Where-Object {$_.Length -ge 8})
            $review.CheckOnly=$false
            $phase='Rendering'
            Invoke-ReviewSameDayRender $stage $Render @{Archive=$archive;Markers=$markers} $review
            $files=$review.Files
            if ($secure) {
                $ready=Join-Path $stage 'candidate/Reproduced'
                [IO.Directory]::Move($ready,"$stage/candidate/ready")
                New-LoaPrivateDirectory $ready
                [IO.Directory]::Move("$stage/candidate/ready","$ready/deliverables")
            }
        }
        $phase='Workbook'
        $bytes=Export-LoaReviewWorkbook $Run $next -Accepted $batch.Decisions -AsBytes
        if (!$bytes.Length) { throw 'Missing next workbook.' }
        [IO.File]::WriteAllBytes("$stage/next.xlsx",$bytes)
        $refreshed=Read-LoaReviewDecisions "$stage/next.xlsx" $Run $next
        Assert-ReviewEqual $batch.Decisions $refreshed.Decisions
        $record=@{Version=1;Profile=$m.Profile;Revision=$next;Parent=$head.Hash;ManifestHash=$header;Stamp=$Stamp
            Destination=$Destination;Publish=$publish;Target=$target;Files=$files;Digest=$digest;Presentation=$presentation
            Decisions=$batch.Decisions;Changes=$resolved.Changes;Open=$result.Open;Reason=$Reason;Supersedes=$Supersede
            Operator=$batch.Operator;Submitted=$batch.SubmittedUtc;WorkbookHash=$batch.WorkbookHash;NextHash=$refreshed.WorkbookHash
            OriginalCode=(Get-ReviewCanonicalHash $m.Code);ApplyEnvironment=$environment;Ledger=$resolved.LedgerHash}
        Write-ReviewRecord "$stage/receipt.json" $record
        Assert-LoaReviewArchive @Run
        Assert-ReviewEqual $environment (Get-ReviewEnvironment $source $m)
        if ((Get-FileHash -LiteralPath $book).Hash -cne $batch.WorkbookHash -or
            (Get-FileHash -LiteralPath "$($Run.Folder)/manifest.json").Hash -cne $header -or
            (Test-Path -LiteralPath "$($Run.Folder)/disputes")) { throw 'Review inputs changed.' }
        $receiptHash=(Get-FileHash -LiteralPath "$stage/receipt.json").Hash
        $phase='Publication'
        Write-ReviewRecord $journal @{Version=1;Id=$id;Hash=$receiptHash;Revision=$next;Destination=$Destination;ManifestHash=$header}
        $null=Complete-ReviewTransaction $Run $Destination $header
        $result.Revision=$next
        $result.Outcome=if ($publish) {'Published'} else {'Recorded'}
        $result.Target=$target
        $result
    } catch {
        if ($phase -and !$Preview) {
            try {
                $failure=Join-Path $Run.Folder ('failure-'+[guid]::NewGuid().ToString('N')+'.json')
                # Never store raw renderer output, paths, evidence or exception text.
                $detail=switch -Exact ($_.Exception.Message) {
                    'Previous output unavailable.' {'Close Office and restore the latest output folder with its original files and permissions.'}
                    'Changed workbook.' {'Restore the matching submitted.xlsx from the pending work folder after preserving your edits privately.'}
                    'Private marker in report.' {'Private marker collision. Check notes and references for text already present in the reports.'}
                    'Changed report inputs.' {'Report input mismatch. Restore the original renderer and catalog.'}
                    'Correction requires an explicit revision and reason.' {'Specify the current revision and a private reason.'}
                    default {'Inspect the indicated source line and the last intact private receipt.'}
                }
                Write-ReviewRecord $failure @{Version=1;Phase=$phase;Utc=[datetime]::UtcNow.ToString('o')
                    Type=$_.Exception.GetType().Name;Line=$_.InvocationInfo.ScriptLineNumber;Detail=$detail}
            } catch { Write-Verbose 'Private diagnostic unavailable.' }
        }
        throw
    } finally { if ($handle) { $handle.Dispose() } }
}

Export-ModuleMember -Function Invoke-LoaReviewApply


function Invoke-LoaConsultantReview {
    <# .SYNOPSIS
    Validate or apply the protected Secure queue without a tenant connection.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)][ValidateSet('Validate','Apply')][string]$Operation,
          [Parameter(Mandatory)][string]$ConsultantReviewFolder,[string]$Destination,
          [int]$SupersedeRevision=-1,[string]$CorrectionReason)
    $ErrorActionPreference='Stop'
    $prior=$env:LOA_OUTPUT_PROFILE
    try {
        $preview=$Operation -eq 'Validate'
        if (($prior -and $prior -ne 'Secure') -or ($env:LOA_RUNTIME_HOST -and $env:LOA_RUNTIME_HOST -cne 'MemoryV1') -or
            ($preview -and $PSBoundParameters.ContainsKey('Destination')) -or (!$preview -and !$Destination)) { throw 'Invalid Secure operation.' }
        $env:LOA_OUTPUT_PROFILE='Secure'
        $root=if ($env:LOA_RUNTIME_HOST) {$global:LoaMemoryRoot} else {Split-Path $PSScriptRoot -Parent}
        $null=Get-ReviewContract $root
        Import-Module ImportExcel -Global -ErrorAction Stop -DisableNameChecking
        if (!$env:LOA_RUNTIME_HOST) {
            foreach ($module in 'Helpers','TagDisplay','AssessmentText','RemediationText','RemediationEngine','ExcelWriter','ReportSnapshot','SecureReports','ReportReproduce','ConsultantReviewWorkbook') {
                Import-Module "$root/modules/$module.psm1" -Global -DisableNameChecking -ErrorAction Stop
            }
        }
        $null=Initialize-SkuData -ScriptRoot $root -WarningAction SilentlyContinue
        $folder=Assert-ReviewLocalPath $ConsultantReviewFolder
        $run=@{Folder=$folder;Archive=(Join-Path $folder 'archive');RunKey=[IO.Path]::GetFileName($folder)}
        Assert-LoaReviewArchive @run
        $manifest=Read-ReviewRecord "$folder/manifest.json"
        if ($manifest.Profile -cne 'Secure') { throw 'Wrong profile.' }
        if ($preview) {
            # No destination or filesystem mutation is required for the first preview.
            $Destination=Join-Path (Split-Path $folder -Parent) 'review-preview'
            if (Test-Path -LiteralPath "$folder/head.json") { $Destination=(Read-ReviewRecord "$folder/accepted-00000001.json").Destination }
        }
        $render={
            param($SourceFolder,$Destination,$Context)
            $stamp=$Context.Manifest.Stamp
            $archive=Read-LoaReproduceArchive -SourceFolder $SourceFolder -RunStamp $stamp
            $argsForView=@{}
            if ($Context.Resolved) { $argsForView.Projection=@{Run=$Context.Manifest;Resolved=$Context.Resolved} }
            if (!$Context.CheckOnly) {
                New-LoaPrivateDirectory $Destination
                $work=Join-Path $Destination 'working'
                New-LoaPrivateDirectory $work
                $argsForView.Stage=$work
            }
            $view=New-LoaReproduceStage -Archive $archive @argsForView
            $Context.Snapshot=$view.Snapshot
            $Context.Rows=$view.Rows
            $Context.Counts=$view.Counts
            if ($Context.CheckOnly) { return }
            $files=Invoke-LoaSecureReviewRender -Stage $work -Snapshot $view.Snapshot -RunStamp $stamp
            Import-Module ImportExcel -Global -ErrorAction Stop -DisableNameChecking
            if (!$env:LOA_RUNTIME_HOST) { Import-Module "$root/modules/TagDisplay.psm1" -DisableNameChecking -Global }
            $Context.Output=Join-Path $Destination 'Reproduced'
            New-LoaPrivateDirectory $Context.Output
            $support=Join-Path $Context.Output 'Supporting'
            New-LoaPrivateDirectory $support
            $Context.RenderHashes=@{}
            foreach ($kind in $files.Keys) {
                $path=$files[$kind]
                $leaf="M365_$($kind)_$stamp"+[IO.Path]::GetExtension($path)
                $Context.RenderHashes[$leaf]=(Get-FileHash -LiteralPath $path).Hash
                [IO.File]::Move($path,(Join-Path $Context.Output $leaf))
            }
            foreach ($leaf in "M365_ExecutiveSummary_$stamp.csv","M365_OptimizationSummary_$stamp.txt","M365_LicenseOptimization_$stamp.xlsx") {
                $path=Join-Path $work $leaf
                $Context.RenderHashes["Supporting/$leaf"]=(Get-FileHash -LiteralPath $path).Hash
                [IO.File]::Move($path,(Join-Path $support $leaf))
            }
        }
        $result=Invoke-LoaReviewApply -Run $run -Destination $Destination -Stamp $manifest.Stamp -Render $render -Preview:$preview -Supersede $SupersedeRevision -Reason $CorrectionReason
        if ($result.Target) { $result.Target=Join-Path $result.Target 'deliverables' }
        $result.ExitCode=if ($result.Outcome -in 'Reconcile','Restricted') {2} else {0}
        $result.Remove('Proposed')
        $result
    } catch {
        @{ExitCode=1;Outcome='Failed';Confirmed=0;Open=0;Conflicts=0;Revision=0;Target=''}
    } finally { $env:LOA_OUTPUT_PROFILE=$prior }
}
Export-ModuleMember -Function Invoke-LoaConsultantReview
