#Requires -Version 7.0
# The Word report receives its headline money exactly: from the chosen run's own files, whatever culture wrote them and
# whatever culture reads them. A six-figure amount must never be cut at its first group separator, and a measured zero
# must stay a zero (distinct from a figure the run does not carry).

BeforeDiscovery {
    $script:wmCanRender = [bool](Get-Command node -CommandType Application -ErrorAction SilentlyContinue) -and
        (Test-Path -LiteralPath "$PSScriptRoot\..\node_modules\docx")
}

BeforeAll {
    $script:wmRoot = (Resolve-Path "$PSScriptRoot\..").Path
    Import-Module "$script:wmRoot\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$script:wmRoot\modules\SummaryEngine.psm1" -Force -DisableNameChecking
    $null = Initialize-SkuData -ScriptRoot $script:wmRoot -WarningAction SilentlyContinue 6> $null
    $script:wmEuro = [string][char]0x20AC
    $script:wmStamp = '20991231_235959'
    $script:wmNode = (Get-Command node -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1).Source

    # A copy of the report script beside a DocxFinalize stub: no npm install, and Word is never started.
    $fixture = Join-Path $TestDrive 'wm-repo'
    foreach ($folder in @('postprocess', 'modules')) { New-Item -ItemType Directory -Path (Join-Path $fixture $folder) -Force | Out-Null }
    Copy-Item -LiteralPath "$script:wmRoot\postprocess\M365-AssessmentDoc.ps1" -Destination (Join-Path $fixture 'postprocess')
    Set-Content -LiteralPath (Join-Path $fixture 'modules\DocxFinalize.psm1') -Value @(
        'function Install-LoaDocxPackage { param($RepositoryRoot) [pscustomobject]@{ Available = $true; Reason = '''' } }'
        'function Complete-LoaWordDocument { param($Path) (Get-Item -LiteralPath $Path -ErrorAction Stop).FullName | Add-Content (Join-Path (Split-Path $Path) "refresh.txt"); [pscustomobject]@{ Finalized = $false; Reason = ''test stub'' } }'
        'Export-ModuleMember -Function Install-LoaDocxPackage, Complete-LoaWordDocument'
    )
    $script:wmDocScript = Join-Path $fixture 'postprocess\M365-AssessmentDoc.ps1'

    function script:Invoke-WmInCulture {
        param([string]$Culture, [scriptblock]$Body)
        $thread = [System.Threading.Thread]::CurrentThread
        $saved = $thread.CurrentCulture
        try {
            $thread.CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo($Culture)
            & $Body
        } finally { $thread.CurrentCulture = $saved }
    }

    function script:New-WmRow {
        param([string]$Upn, [string]$Category, [string]$Tier, [decimal]$Cost, [decimal]$Savings, [decimal]$Compliance, [string]$Tags)
        [PSCustomObject][ordered]@{
            'User Principal Name' = $Upn; 'Display Name' = $Upn; 'Department' = 'IT'; 'Assessment Category' = $Category
            'Assessment Confidence' = 'High'; 'Assessment' = 'Consider it.'; 'Assessment Tier' = $Tier; 'All Tags' = $Tags
            'Annual License Cost (EUR)' = $Cost; 'Estimated Annual Savings (EUR)' = $Savings; 'Estimated Compliance Cost (EUR)' = $Compliance
            'License Friendly Names' = 'Microsoft 365 E3'; 'Assigned Licenses' = 'Microsoft 365 E3'; 'Admin Privilege Level' = ''; 'Copilot Active Apps' = ''
            'Has Exchange License' = 'True'; 'Exchange Intensity' = 'Low'; 'Has Teams License' = 'True'; 'Teams Intensity' = 'Low'
            'No Desktop Apps' = 'True'; 'Uses Desktop Apps' = 'False'; 'Has OneDrive License' = 'True'; 'OneDrive Intensity' = 'Low'
            'Has SharePoint License' = 'True'; 'SharePoint Intensity' = 'Low'; 'Security Coverage' = 'Basic'; 'Compliance Coverage' = 'Basic'
            'Mailbox Type' = 'UserMailbox'; 'User Type' = 'Member'; 'Admin Roles' = ''; 'Litigation Hold' = ''; 'Missing Data Sources' = ''
            'Mailbox Location' = 'Cloud'; 'Power BI Role' = 'Unmeasured'; 'Power BI Events' = ''; 'Power BI Last Activity' = ''
            'Power BI Clients' = ''; 'Power BI Entitlement' = 'Unknown'
        }
    }

    # Two accounts: a dormant one (all the savings) and a compliance gap (all the compliance cost). The spend is the sum
    # of the two licence costs; the compliance cost is split over both so the total is a sum, never one row's figure.
    function script:New-WmRows {
        param([decimal]$Spend, [decimal]$Savings, [decimal]$Compliance)
        $second = 45.21d
        $part = [math]::Floor($Compliance * 100 / 3) / 100
        @(
            (New-WmRow 'd1@example.invalid' 'Dormant' '1' ($Spend - $second) $Savings $part 'DORMANT')
            (New-WmRow 'k1@example.invalid' 'Compliance Gap' '3' $second 0 ($Compliance - $part) 'COMPLIANCE_GAP')
        )
    }

    # One run folder written by the real producers, every one of them under the producer's culture.
    function script:New-WmRun {
        param([string]$Name, [string]$Culture, [decimal]$Spend, [decimal]$Savings, [decimal]$Compliance)
        $dir = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $rows = @(New-WmRows -Spend $Spend -Savings $Savings -Compliance $Compliance)
        $made = Invoke-WmInCulture $Culture {
            $rows | Export-Csv -Path (Join-Path $dir "M365_LicenseOptimization_$($script:wmStamp).csv") -NoTypeInformation -Encoding utf8BOM
            $summary = Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} 6>$null
            $null = Export-ExecutiveSummaryCsv -SummaryRows $summary -OutputFolder $dir -Timestamp $script:wmStamp 6>$null
            $txt = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $dir -Timestamp $script:wmStamp 6>$null
            & "$script:wmRoot\postprocess\M365-Heatmap.ps1" -OutputFolder $dir *> $null
            @{ Txt = $txt; Summary = $summary }
        }
        return @{
            Dir = $dir; Txt = $made.Txt; Summary = $made.Summary
            SummaryCsv = Join-Path $dir "M365_ExecutiveSummary_$($script:wmStamp).csv"
            UserCsv = Join-Path $dir "M365_LicenseOptimization_$($script:wmStamp).csv"
            Heatmap = Join-Path $dir "M365_OptimizationHeatmap_$($script:wmStamp).html"
        }
    }

    # A folder holding only the chosen parts of a run, and optionally an edited summary text.
    function script:Copy-WmRun {
        param([hashtable]$Run, [string]$Name, [string[]]$Parts, [scriptblock]$EditText)
        $dir = Join-Path $TestDrive $Name
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $txt = Join-Path $dir (Split-Path $Run.Txt -Leaf)
        Copy-Item -LiteralPath $Run.Txt -Destination $txt
        if ($EditText) {
            $lines = @(Get-Content -LiteralPath $txt -Encoding UTF8 | ForEach-Object $EditText)
            [System.IO.File]::WriteAllLines($txt, [string[]]$lines, [System.Text.UTF8Encoding]::new($false))
        }
        foreach ($part in $Parts) { Copy-Item -LiteralPath $Run[$part] -Destination $dir }
        return @{ Dir = $dir; Txt = $txt }
    }

    # Runs the report script under the reader's culture with the real generator, and returns the payload it wrote plus
    # the text runs of the document.
    function script:Invoke-WmDoc {
        param([string]$Folder, [string]$Summary, [string]$Culture, [hashtable]$Options=@{})
        $out = Join-Path $TestDrive ("wm-out-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        $captured = Join-Path $out 'payload.json'
        $generator = Join-Path $script:wmRoot 'report\generate-report.js'
        $realNode = $script:wmNode
        function node {
            $a = @($args)
            Copy-Item -LiteralPath $a[1] -Destination $captured -Force
            & $realNode $generator $a[1] $a[2]
        }
        $savedExit = Get-Variable -Name LASTEXITCODE -Scope Global -ValueOnly -ErrorAction SilentlyContinue
        $failure = $null
        try {
            Invoke-WmInCulture $Culture { & $script:wmDocScript -OutputFolder $out -CustomerName 'Contoso' -SummaryFile $Summary @Options *> $null }
        } catch { $failure = $_ }
        finally {
            if ($null -ne $savedExit) { $global:LASTEXITCODE = $savedExit }
            Remove-Module -Name DocxFinalize -Force -ErrorAction SilentlyContinue
        }
        if ($failure) { throw "the report script failed: $($failure.Exception.Message)" }
        $docx = @(Get-ChildItem -LiteralPath $out -Filter 'M365_AssessmentReport_*.docx' -File)
        if ($docx.Count -ne 1) { throw "expected one document, found $($docx.Count)" }
        $runs = @(Get-WmRuns $docx[0].FullName)
        return @{ Payload = (Get-Content -LiteralPath $captured -Raw -Encoding UTF8 | ConvertFrom-Json); Runs = $runs; Text = ($runs -join "`n") }
    }

    function script:Get-WmRuns {
        param([string]$Docx)
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [System.IO.Compression.ZipFile]::OpenRead($Docx)
        try {
            $reader = [System.IO.StreamReader]::new($zip.GetEntry('word/document.xml').Open(), [System.Text.Encoding]::UTF8)
            try { $xml = $reader.ReadToEnd() } finally { $reader.Dispose() }
        } finally { $zip.Dispose() }
        [regex]::Matches($xml, '<w:t(?: [^>]*)?>([^<]*)</w:t>') | ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups[1].Value) }
    }

    # The generator alone, on a hand-written payload.
    function script:Invoke-WmRender {
        param([hashtable]$Payload)
        $out = Join-Path $TestDrive ("wm-render-" + [guid]::NewGuid().ToString('N'))
        New-Item -ItemType Directory -Path $out -Force | Out-Null
        $json = Join-Path $out 'payload.json'
        $docx = Join-Path $out 'report.docx'
        $full = @{ customerName = 'Contoso'; reportDate = '2099-12-31' } + $Payload
        $full | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath $json -Encoding UTF8
        $output = & $script:wmNode (Join-Path $script:wmRoot 'report\generate-report.js') $json $docx 2>&1
        if (-not (Test-Path -LiteralPath $docx)) { throw "the generator wrote no document: $output" }
        $runs = @(Get-WmRuns $docx)
        return @{ Runs = $runs; Text = ($runs -join "`n") }
    }

    # A payload amount that must be a NUMBER equal to the cent: a blank, a string or a missing key all fail.
    function script:Assert-WmAmount {
        param($Payload, [string]$Name, [decimal]$Expected)
        $property = $Payload.PSObject.Properties[$Name]
        $property | Should -Not -BeNullOrEmpty -Because "the payload carries $Name"
        $null -ne $property.Value | Should -BeTrue -Because "$Name is measured"
        ($property.Value -is [double] -or $property.Value -is [decimal] -or $property.Value -is [long] -or $property.Value -is [int]) |
            Should -BeTrue -Because "$Name is a number, not text ($($property.Value))"
        (ConvertTo-StableDecimal $property.Value) | Should -Be $Expected
    }
}

Describe 'The executive summary publishes the compliance total once' {
    BeforeAll {
        $script:wmSum = New-WmRun -Name 'wm-sum' -Culture 'de-DE' -Spend 123456.78d -Savings 98765.43d -Compliance 4567.89d
        $script:wmZeroSum = New-WmRun -Name 'wm-sum-zero' -Culture 'de-DE' -Spend 543.21d -Savings 0 -Compliance 0
    }

    It 'adds one Overview row holding the sum of the per-account compliance cost and the number of accounts that carry one' {
        $row = @($script:wmSum.Summary | Where-Object { $_.Tier -eq 'Overview' -and $_.Category -eq 'Estimated Annual Compliance Cost' })
        $row.Count | Should -Be 1
        $row[0].'Annual Amount (EUR)' | Should -BeOfType [decimal]
        $row[0].'Annual Amount (EUR)' | Should -Be 4567.89d
        $row[0].Users | Should -Be 2
        $row[0].'Pct of Spend' | Should -Be '' -Because 'the compliance cost is no part of the spend and no saving'
    }

    It 'writes a measured zero as a zero' {
        $row = @($script:wmZeroSum.Summary | Where-Object { $_.Category -eq 'Estimated Annual Compliance Cost' })
        $row.Count | Should -Be 1
        $row[0].'Annual Amount (EUR)' | Should -BeOfType [decimal]
        $row[0].'Annual Amount (EUR)' | Should -Be 0
        $row[0].Users | Should -Be 0
    }

    It 'writes no compliance row for account rows that carry no compliance column' {
        $rows = @(New-WmRows -Spend 500 -Savings 100 -Compliance 5 | Select-Object * -ExcludeProperty 'Estimated Compliance Cost (EUR)')
        $summary = @(Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} 6>$null)
        @($summary | Where-Object { $_.Category -eq 'Total Annual M365 Spend' }).Count | Should -Be 1
        @($summary | Where-Object { $_.Category -eq 'Estimated Annual Compliance Cost' }).Count | Should -Be 0 -Because 'an unmeasured total is not zero'
    }

    It 'leaves the spend, the potential and the tier subtotals unchanged by the new row' {
        $get = { param($category) @($script:wmSum.Summary | Where-Object { $_.Category -eq $category })[0].'Annual Amount (EUR)' }
        (& $get 'Total Annual M365 Spend') | Should -Be 123456.78d
        (& $get 'Estimated Optimization Potential') | Should -Be 98765.43d
        (& $get 'TIER 1 SUBTOTAL') | Should -Be 98765.43d
        (& $get 'TIER 2 SUBTOTAL') | Should -Be 0
    }

    It 'carries the same number into the summary text, under its own label' {
        $line = @(Get-Content -LiteralPath $script:wmSum.Txt -Encoding UTF8 | Where-Object { $_ -match 'Estimated Annual Compliance Cost' })
        $line.Count | Should -Be 1
        $line[0] | Should -Be "  Estimated Annual Compliance Cost   : $($script:wmEuro)4.567,89  (not a saving; not part of the figures above)"
    }

    It 'writes no compliance line for summary rows that carry no compliance total' {
        $rows = @(New-WmRows -Spend 500 -Savings 100 -Compliance 5)
        $dir = Join-Path $TestDrive 'wm-old-rows'
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
        $summary = @(Build-ExecutiveSummary -UserRows $rows -SkuInventoryData @{} 6>$null | Where-Object { $_.Category -ne 'Estimated Annual Compliance Cost' })
        $txt = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -OutputFolder $dir -Timestamp $script:wmStamp 6>$null
        Get-Content -LiteralPath $txt -Raw | Should -Not -Match 'Estimated Annual Compliance Cost'
    }
}

Describe 'Word publication with a desktop refresh' -Skip:(-not $script:wmCanRender) {
    BeforeAll {
        $script:refreshInput=New-WmRun -Name 'refresh-input' -Culture 'de-DE' -Spend 5000 -Savings 4479.20d -Compliance 0
        $script:refreshRoot=Split-Path (Split-Path $script:wmDocScript)
        Copy-Item "$script:wmRoot/postprocess/M365-RemediationDoc.ps1" "$script:refreshRoot/postprocess"
        foreach ($module in 'Helpers','RemediationEngine','TargetLicense','TagDisplay') {
            Copy-Item "$script:wmRoot/modules/$module.psm1" "$script:refreshRoot/modules"
        }
        foreach ($dir in 'data','remediation') { Copy-Item "$script:wmRoot/$dir" $script:refreshRoot -Recurse }
    }
    It 'passes the completed <kind> to Word for the <style> style' -ForEach @(
        @{kind='Assessment';style='Default'}
        @{kind='Remediation';style='Default'}
        @{kind='Assessment';style='Current'}
        @{kind='Remediation';style='Current'}
    ) {
        $out=(New-Item -ItemType Directory -Path "$TestDrive/$kind-$style").FullName
        $options=@{OutputFolder=$out;CustomerName='Synthetic'}
        if ($style -ne 'Default') { $options.WordStyle=$style }
        if ($kind -eq 'Assessment') { $options.SummaryFile=$script:refreshInput.Txt }
        else { $options.ReportCsv=$script:refreshInput.UserCsv }
        # The remediation wrapper loads modules by path. Isolate the fixture
        # so its copy of Helpers cannot replace the suite's catalogue.
        $shell=[powershell]::Create()
        try {
            $null=$shell.AddScript({
                param($entry,$params,$programRoot,$realNode)
                function node {
                    $program=Join-Path $programRoot (Split-Path $args[0] -Leaf)
                    # Node writes runtime and missing-artwork warnings to stderr
                    # on CI. Keep diagnostics for failures without turning them
                    # into PowerShell errors on a successful render.
                    $messages = & $realNode $program $args[1] $args[2] 2>&1
                    if ($LASTEXITCODE -ne 0) { throw "Word generator failed ($LASTEXITCODE): $messages" }
                }
                & $entry @params
            }).AddArgument("$script:refreshRoot/postprocess/M365-$($kind)Doc.ps1").AddArgument($options).AddArgument("$script:wmRoot/report").AddArgument($script:wmNode)
            $null=$shell.Invoke()
            if ($shell.HadErrors) { throw ($shell.Streams.Error -join ' ') }
        } finally { $shell.Dispose() }
        $doc=@(Get-ChildItem $out -Filter '*.docx')
        $doc.Count | Should -Be 1
        (Get-Content "$out/refresh.txt" -ErrorAction SilentlyContinue) | Should -Be $doc[0].FullName
        (Get-WmRuns $doc[0].FullName) -join ' ' | Should -Match '€4\.479\b'
    }
}

Describe 'Word money from the same run: written under <Producer>, read under <Reader>' -Skip:(-not $script:wmCanRender) -ForEach @(
    @{ Producer = 'fr-BE'; Reader = 'en-US' }
    @{ Producer = 'de-CH'; Reader = 'fr-BE' }
    @{ Producer = 'en-US'; Reader = 'de-CH' }
) {
    BeforeAll {
        $script:run = New-WmRun -Name "wm-$Producer" -Culture $Producer -Spend 123456.78d -Savings 98765.43d -Compliance 4567.89d
        $script:doc = Invoke-WmDoc -Folder $script:run.Dir -Summary $script:run.Txt -Culture $Reader
    }

    It 'puts the exact <Name> in the payload' -ForEach @(
        @{ Name = 'totalAnnualSpendAmount'; Expected = '123456.78' }
        @{ Name = 'optimizationPotentialAmount'; Expected = '98765.43' }
        @{ Name = 'complianceCostAmount'; Expected = '4567.89' }
    ) {
        Assert-WmAmount $script:doc.Payload $Name ([decimal]::Parse($Expected, [System.Globalization.CultureInfo]::InvariantCulture))
    }

    It 'keeps the complete heatmap figure in the legacy text fields' {
        ($script:doc.Payload.totalAnnualSpend -replace '[^\d]', '') | Should -Be '123457'
        ($script:doc.Payload.optimizationPotential -replace '[^\d]', '') | Should -Be '98765'
        ($script:doc.Payload.complianceCost -replace '[^\d]', '') | Should -Be '4568'
    }

    It 'prints the headline figures rounded to whole euros' {
        $script:doc.Runs | Should -Contain "$($script:wmEuro)123.457"
        $script:doc.Runs | Should -Contain "$($script:wmEuro)98.765"
        $script:doc.Runs | Should -Contain "$($script:wmEuro)4.568/yr"
        $script:doc.Runs | Should -Not -Contain "$($script:wmEuro)123"
    }
}

Describe 'Word money: cents and zero' -Skip:(-not $script:wmCanRender) {
    It 'keeps cents-only amounts exact in the payload and rounds them in the document' {
        $run = New-WmRun -Name 'wm-cents' -Culture 'fr-BE' -Spend 543.21d -Savings 0.67d -Compliance 0.37d
        $doc = Invoke-WmDoc -Folder $run.Dir -Summary $run.Txt -Culture 'en-US'
        Assert-WmAmount $doc.Payload 'totalAnnualSpendAmount' 543.21d
        Assert-WmAmount $doc.Payload 'optimizationPotentialAmount' 0.67d
        Assert-WmAmount $doc.Payload 'complianceCostAmount' 0.37d
        $doc.Runs | Should -Contain "$($script:wmEuro)543"
        $doc.Runs | Should -Contain "$($script:wmEuro)1"
        $doc.Runs | Should -Contain "$($script:wmEuro)0/yr"
    }

    It 'prints a measured zero potential and a measured zero compliance cost' {
        $run = New-WmRun -Name 'wm-zero' -Culture 'de-CH' -Spend 543.21d -Savings 0 -Compliance 0
        $doc = Invoke-WmDoc -Folder $run.Dir -Summary $run.Txt -Culture 'fr-BE'
        Assert-WmAmount $doc.Payload 'optimizationPotentialAmount' 0
        Assert-WmAmount $doc.Payload 'complianceCostAmount' 0
        $doc.Runs | Should -Contain "$($script:wmEuro)0"
        $doc.Runs | Should -Contain "$($script:wmEuro)0/yr"
        $doc.Text | Should -Match 'Potential Compliance Costs'
        $doc.Text | Should -Match 'No add-on license cost is booked for compliance findings in this assessment'
        $doc.Text | Should -Not -Match 'Not available'
    }
}

Describe 'Word money from partial and earlier inputs' -Skip:(-not $script:wmCanRender) {
    BeforeAll {
        $script:base = New-WmRun -Name 'wm-base' -Culture 'fr-BE' -Spend 123456.78d -Savings 98765.43d -Compliance 4567.89d
        # A summary text as an earlier version wrote it: no compliance line.
        $script:dropCompliance = { if ($_ -notmatch 'Estimated Annual Compliance Cost') { $_ } }
    }

    It 'reconciles an archived zero pool with <rooms> in tenant savings and still rejects a cent mismatch' -ForEach @(
        @{rooms=0d}
        @{rooms=123.45d}
    ) {
        $copy=Copy-WmRun -Run $script:base -Name "archive-$rooms" -Parts @('Heatmap','UserCsv','SummaryCsv') -EditText {
            if ($_ -notmatch 'Detail views -- overlap with totals') { $_ }
            if ($rooms -and $_ -match 'Tier 2 Subtotal') { '    Teams Rooms Pro to Basic: 1 of 1 rooms -- €123,45/yr' }
        }
        $html=Get-Content (Join-Path $copy.Dir (Split-Path $script:base.Heatmap -Leaf)) -Raw
        $html -match 'const TILES\s*=\s*(\[.*\]);' | Should -BeTrue
        $tiles=@($Matches[1] | ConvertFrom-Json)
        $facts=@{Spend=123456.78d;Potential=98765.43d+$rooms;Pool=0d;Percent=80d}
        $snapshot=@{Public=@{Label='Archived assessment';Notes=@();WordStyle='Classic'};Facts=$facts;Tiles=$tiles;PoolRows=@()}
        $options=@{ReportSnapshot=$snapshot}
        $csv=Join-Path $copy.Dir (Split-Path $script:base.SummaryCsv -Leaf)
        $lines=@(Import-Csv $csv)
        $total=$lines | Where-Object Category -eq 'Estimated Optimization Potential'
        $total.'Annual Amount (EUR)'=$facts.Potential
        $lines | Export-Csv $csv
        $doc=Invoke-WmDoc $copy.Dir $copy.Txt en-US $options
        $doc.Payload.reconciled | Should -BeTrue
        $doc.Payload.poolWaste.items.Count | Should -Be 0
        if ($rooms) { $doc.Payload.tenantRightSizing.amount | Should -Be '€123,45' }
        $facts.Pool=0.01d
        { Invoke-WmDoc $copy.Dir $copy.Txt en-US $options } | Should -Throw '*pool amounts do not reconcile*'
        $facts.Pool=0d
        $facts.Potential+=0.01d
        $total.'Annual Amount (EUR)'=$facts.Potential
        $lines | Export-Csv $csv
        { Invoke-WmDoc $copy.Dir $copy.Txt en-US $options } | Should -Throw '*do not reconcile*'
    }

    It 'text only: reads each complete amount from the summary text' {
        $only = Copy-WmRun -Run $script:base -Name 'wm-text' -Parts @()
        $doc = Invoke-WmDoc -Folder $only.Dir -Summary $only.Txt -Culture 'en-US'
        Assert-WmAmount $doc.Payload 'totalAnnualSpendAmount' 123456.78d
        Assert-WmAmount $doc.Payload 'optimizationPotentialAmount' 98765.43d
        Assert-WmAmount $doc.Payload 'complianceCostAmount' 4567.89d
        ($doc.Payload.optimizationPotentialExact -replace '[^\d]', '') | Should -Be '9876543'
        $doc.Runs | Should -Contain "$($script:wmEuro)123.457"
        $doc.Runs | Should -Contain "$($script:wmEuro)4.568/yr"
    }

    It 'text only, written under de-CH: reads the apostrophe-grouped amounts whole' {
        $swiss = New-WmRun -Name 'wm-swiss' -Culture 'de-CH' -Spend 123456.78d -Savings 98765.43d -Compliance 4567.89d
        $only = Copy-WmRun -Run $swiss -Name 'wm-swiss-text' -Parts @()
        $doc = Invoke-WmDoc -Folder $only.Dir -Summary $only.Txt -Culture 'de-DE'
        Assert-WmAmount $doc.Payload 'totalAnnualSpendAmount' 123456.78d
        Assert-WmAmount $doc.Payload 'optimizationPotentialAmount' 98765.43d
        $doc.Runs | Should -Contain "$($script:wmEuro)98.765"
    }

    It 'earlier run with its account report: the compliance total is the sum of that report' {
        $old = Copy-WmRun -Run $script:base -Name 'wm-legacy-users' -Parts @('Heatmap', 'UserCsv') -EditText $script:dropCompliance
        $doc = Invoke-WmDoc -Folder $old.Dir -Summary $old.Txt -Culture 'en-US'
        Assert-WmAmount $doc.Payload 'complianceCostAmount' 4567.89d
        $doc.Runs | Should -Contain "$($script:wmEuro)4.568/yr"
    }

    It 'earlier run with only its dashboard: the figures are the dashboard''s complete amounts' {
        $old = Copy-WmRun -Run $script:base -Name 'wm-legacy-heatmap' -Parts @('Heatmap') -EditText $script:dropCompliance
        $doc = Invoke-WmDoc -Folder $old.Dir -Summary $old.Txt -Culture 'en-US'
        $doc.Payload.complianceCostAmount | Should -BeNullOrEmpty -Because 'a whole-euro dashboard figure is not an exact amount'
        ($doc.Payload.complianceCost -replace '[^\d]', '') | Should -Be '4568'
        $doc.Payload.complianceCostUnavailable | Should -BeFalse
        $doc.Text | Should -Match '4\.568/yr'
        ($doc.Payload.totalAnnualSpend -replace '[^\d]', '') | Should -Be '123457'
    }

    It 'earlier run with no source of a compliance total says so' {
        $old = Copy-WmRun -Run $script:base -Name 'wm-legacy-none' -Parts @() -EditText $script:dropCompliance
        $doc = Invoke-WmDoc -Folder $old.Dir -Summary $old.Txt -Culture 'en-US'
        $doc.Payload.complianceCostAmount | Should -BeNullOrEmpty
        $doc.Payload.complianceCostUnavailable | Should -BeTrue
        $doc.Runs | Should -Contain 'Not available'
        $doc.Text | Should -Match 'The files of this run carry no total for the compliance remediation cost'
    }

    It 'the executive summary rows of the run win over the figures in its text' {
        $mixed = Copy-WmRun -Run $script:base -Name 'wm-precedence' -Parts @('SummaryCsv') -EditText {
            $euro = [string][char]0x20AC
            if ($_ -match '^\s*Total Annual M365 Spend\s*:') { "  Total Annual M365 Spend      : ${euro}1,00" }
            elseif ($_ -match '^\s*Estimated Optimization Potential\s*:') { "  Estimated Optimization Potential   : ${euro}2,00  (1.0% of annual spend)" }
            elseif ($_ -match '^\s*Estimated Annual Compliance Cost\s*:') { "  Estimated Annual Compliance Cost   : ${euro}3,00" }
            else { $_ }
        }
        $doc = Invoke-WmDoc -Folder $mixed.Dir -Summary $mixed.Txt -Culture 'en-US'
        Assert-WmAmount $doc.Payload 'totalAnnualSpendAmount' 123456.78d
        Assert-WmAmount $doc.Payload 'optimizationPotentialAmount' 98765.43d
        Assert-WmAmount $doc.Payload 'complianceCostAmount' 4567.89d
    }

    It 'a summary text lists the same section rows, none of them zero, whatever culture wrote it' {
        $sets = foreach ($culture in @('de-DE', 'en-US', 'de-CH')) {
            $run = New-WmRun -Name "wm-zero-rows-$culture" -Culture $culture -Spend 123456.78d -Savings 98765.43d -Compliance 4567.89d
            $only = Copy-WmRun -Run $run -Name "wm-zero-rows-$culture-text" -Parts @()
            $payload = (Invoke-WmDoc -Folder $only.Dir -Summary $only.Txt -Culture 'en-US').Payload
            $items = @($payload.tier1.items) + @($payload.tier2.items)
            @($items | Where-Object { "$($_.amount)" -match "^$($script:wmEuro)0[.,]00$" }).Count | Should -Be 0 -Because "a zero row is no finding ($culture)"
            @($items).Count | Should -BeGreaterThan 0 -Because "the dormant account is listed ($culture)"
            , (@($items | ForEach-Object { $_.category }) -join ' | ')
        }
        @($sets | Select-Object -Unique).Count | Should -Be 1 -Because ($sets -join ' // ')
    }

    It 'a malformed amount is rejected whole, never cut to its first digits' {
        $bad = Copy-WmRun -Run $script:base -Name 'wm-bad' -Parts @() -EditText {
            if ($_ -match 'Total Annual M365 Spend\s*:') { "  Total Annual M365 Spend      : $([char]0x20AC)123 4x6,78" } else { $_ }
        }
        $doc = Invoke-WmDoc -Folder $bad.Dir -Summary $bad.Txt -Culture 'en-US'
        $doc.Payload.totalAnnualSpendAmount | Should -BeNullOrEmpty
        $doc.Payload.totalAnnualSpend | Should -Be ''
        $doc.Runs | Should -Not -Contain "$($script:wmEuro)123"
    }

    It 'an amount split by an ordinary space is rejected on the spend and the compliance line alike' {
        $split = Copy-WmRun -Run $script:base -Name 'wm-split' -Parts @() -EditText {
            $euro = [string][char]0x20AC
            if ($_ -match 'Total Annual M365 Spend\s*:') { "  Total Annual M365 Spend      : ${euro}123 456,78" }
            elseif ($_ -match 'Estimated Annual Compliance Cost') { "  Estimated Annual Compliance Cost   : ${euro}4 567,89  (not a saving; not part of the figures above)" }
            else { $_ }
        }
        $doc = Invoke-WmDoc -Folder $split.Dir -Summary $split.Txt -Culture 'en-US'
        $doc.Payload.totalAnnualSpend | Should -Be ''
        $doc.Payload.totalAnnualSpendAmount | Should -BeNullOrEmpty
        $doc.Payload.complianceCost | Should -Be ''
        $doc.Payload.complianceCostAmount | Should -BeNullOrEmpty
        $doc.Payload.complianceCostUnavailable | Should -BeTrue
    }

    It 'reads a spend figure that carries a yearly unit' {
        $unit = Copy-WmRun -Run $script:base -Name 'wm-unit' -Parts @() -EditText {
            if ($_ -match 'Total Annual M365 Spend\s*:') { "$_/yr" } else { $_ }
        }
        $doc = Invoke-WmDoc -Folder $unit.Dir -Summary $unit.Txt -Culture 'en-US'
        Assert-WmAmount $doc.Payload 'totalAnnualSpendAmount' 123456.78d
    }

    It 'an unreadable account report leaves the compliance total unavailable rather than partial' {
        $old = Copy-WmRun -Run $script:base -Name 'wm-bad-users' -Parts @('UserCsv') -EditText $script:dropCompliance
        $csv = Join-Path $old.Dir "M365_LicenseOptimization_$($script:wmStamp).csv"
        $rows = @(Import-Csv -LiteralPath $csv)
        $rows[0].'Estimated Compliance Cost (EUR)' = 'n/a'
        $rows | Export-Csv -LiteralPath $csv -NoTypeInformation -Encoding utf8BOM
        $doc = Invoke-WmDoc -Folder $old.Dir -Summary $old.Txt -Culture 'en-US'
        $doc.Payload.complianceCostAmount | Should -BeNullOrEmpty
        $doc.Payload.complianceCostUnavailable | Should -BeTrue
    }

    It 'another run''s files in the same folder lend no figure' {
        $old = Copy-WmRun -Run $script:base -Name 'wm-foreign' -Parts @() -EditText $script:dropCompliance
        $foreign = New-WmRun -Name 'wm-foreign-source' -Culture 'en-US' -Spend 999999.99d -Savings 888888.88d -Compliance 777777.77d
        foreach ($file in @($foreign.SummaryCsv, $foreign.UserCsv)) {
            Copy-Item -LiteralPath $file -Destination (Join-Path $old.Dir ((Split-Path $file -Leaf) -replace $script:wmStamp, '20991231_000000'))
        }
        $doc = Invoke-WmDoc -Folder $old.Dir -Summary $old.Txt -Culture 'en-US'
        Assert-WmAmount $doc.Payload 'totalAnnualSpendAmount' 123456.78d
        $doc.Payload.complianceCostAmount | Should -BeNullOrEmpty
    }
}

Describe 'Word money: the section tables of a summary text written under <Producer>' -Skip:(-not $script:wmCanRender) -ForEach @(
    @{ Producer = 'fr-BE' }
    @{ Producer = 'de-CH' }
    @{ Producer = 'en-US' }
) {
    BeforeAll {
        # Tenant-level amounts and the pool are .txt-only figures on the text path: each must arrive whole.
        $script:euro = [string][char]0x20AC
        $run = New-WmRun -Name "wm-tables-$Producer" -Culture $Producer -Spend 123456.78d -Savings 98765.43d -Compliance 4567.89d
        $amount = Invoke-WmInCulture $Producer { (12345.67d).ToString('N2') }
        $block = @(
            '  TENANT POOL (unassigned seats):'
            "    Alpha Suite: 3/10 unassigned (30%) -- $($script:euro)$amount/yr"
            "    Pool waste total              : $($script:euro)$amount/yr  (1.0%)"
            "    Teams Rooms Pro to Basic: 2 of 3 rooms -- $($script:euro)$amount/yr (1/25 free Basic slots used)"
            "      Alpha Storage: 5 unit(s) -- $($script:euro)$amount/yr"
            "      Tenant-level subscriptions total : $($script:euro)$amount/yr  (1.0%)"
            "    Dynamics 365 user licences: 2 account(s) -- $($script:euro)$amount/yr counted in spend; not assessed"
            "    Dynamics 365 user licences booked for removal: 1 account(s) -- $($script:euro)$amount/yr (disabled, dormant or never signed in)"
            ''
            '================================================================'
            'COST ANALYSIS (EUR):'
            '  Cost by Department:'
            "    IT: 2 users, $($script:euro)$amount/yr"
        )
        $text = [string[]]@(Get-Content -LiteralPath $run.Txt -Encoding UTF8)
        # The block goes where the real one sits: inside the executive section, before the rule that closes it.
        $heading = [array]::IndexOf($text, 'EXECUTIVE FINANCIAL SUMMARY')
        $cut = [array]::IndexOf($text, '================================================================', $heading + 1)
        if ($heading -lt 0 -or $cut -le $heading) { throw 'the summary text no longer has the executive section this test edits' }
        $edited = Join-Path $TestDrive "wm-tables-$Producer-text"
        New-Item -ItemType Directory -Path $edited -Force | Out-Null
        $path = Join-Path $edited (Split-Path $run.Txt -Leaf)
        [System.IO.File]::WriteAllLines($path, [string[]](@($text[0..($cut - 1)]) + $block), [System.Text.UTF8Encoding]::new($false))
        $script:payload = (Invoke-WmDoc -Folder $edited -Summary $path -Culture 'en-US').Payload
        $script:expected = "$($script:euro)$amount"
    }

    It 'reads the <Name> amount whole' -ForEach @(
        @{ Name = 'pool line'; Read = { $script:payload.poolWaste.items[0].amount } }
        @{ Name = 'Teams Rooms'; Read = { $script:payload.tenantRightSizing.amount } }
        @{ Name = 'tenant-level subscription'; Read = { $script:payload.spendNotAssessed.items[0].amount } }
        @{ Name = 'tenant-level total'; Read = { $script:payload.spendNotAssessed.total } }
        @{ Name = 'Dynamics counted'; Read = { $script:payload.spendNotAssessed.dynamics.amount } }
        @{ Name = 'Dynamics booked'; Read = { $script:payload.spendNotAssessed.dynamicsClaimed.amount } }
        @{ Name = 'department'; Read = { $script:payload.departments[0].cost } }
    ) {
        (& $Read) | Should -BeExactly $script:expected
    }
}

Describe 'Word money: every number format .NET can write is read whole' {
    # The closed class: every culture on the machine, not a hand-picked list. The report script's own pattern and readers.
    BeforeAll {
        $ast = [System.Management.Automation.Language.Parser]::ParseFile("$script:wmRoot\postprocess\M365-AssessmentDoc.ps1", [ref]$null, [ref]$null)
        $pattern = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -in '$loaGroup', '$loaAmount' }, $true))
        $readers = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in 'ConvertTo-LoaWordAmount', 'ConvertFrom-LoaCsvAmount' }, $true))
        if ($pattern.Count -ne 2 -or $readers.Count -ne 2) { throw "the report script no longer has one amount pattern and two readers ($($pattern.Count), $($readers.Count))" }
        $source = (@($pattern | ForEach-Object { $_.Extent.Text }) + @($readers | ForEach-Object { $_.Extent.Text })) -join "`n"
        . ([scriptblock]::Create($source))
        $script:wmPattern = '^(?:' + $loaAmount + ')$'
        $script:wmCultures = @([System.Globalization.CultureInfo]::GetCultures([System.Globalization.CultureTypes]::AllCultures) | Where-Object { $_.Name })
        $script:wmValues = @([decimal]0, [decimal]0.5, [decimal]999, [decimal]1234.5, 45678.09d, 123456.78d, [decimal]12345678.5)
        $script:wmWordReader = ${function:ConvertTo-LoaWordAmount}
        $script:wmCsvReader = ${function:ConvertFrom-LoaCsvAmount}
    }

    It 'the machine offers the groupings the class is about' {
        $script:wmCultures.Count | Should -BeGreaterThan 500
        ([decimal]1234567.5).ToString('N2', [System.Globalization.CultureInfo]::GetCultureInfo('en-IN')) | Should -Be '12,34,567.50'
    }

    It 'matches the whole <Format> amount of every culture' -ForEach @(@{ Format = 'N2' }, @{ Format = 'N0' }) {
        $missed = @(foreach ($culture in $script:wmCultures) {
                foreach ($value in $script:wmValues) {
                    $text = $value.ToString($Format, $culture)
                    if ($text -cnotmatch $script:wmPattern) { "$($culture.Name) $text" }
                }
            })
        $missed.Count | Should -Be 0 -Because (($missed | Select-Object -First 8) -join ' | ')
    }

    It 'reads the exact value of every culture''s summary-text amount' {
        $wrong = @(foreach ($culture in $script:wmCultures) {
                foreach ($value in $script:wmValues) {
                    $text = [string][char]0x20AC + $value.ToString('N2', $culture) + '/yr'
                    $read = & $script:wmWordReader $text
                    if ($null -eq $read -or $read -ne $value) { "$($culture.Name) $text -> $read" }
                }
            })
        $wrong.Count | Should -Be 0 -Because (($wrong | Select-Object -First 8) -join ' | ')
    }

    It 'reads the exact value of every culture''s CSV number' {
        $wrong = @(foreach ($culture in $script:wmCultures) {
                foreach ($value in $script:wmValues) {
                    $text = $value.ToString($culture)
                    $read = & $script:wmCsvReader $text
                    if ($null -eq $read -or $read -ne $value) { "$($culture.Name) $text -> $read" }
                }
            })
        $wrong.Count | Should -Be 0 -Because (($wrong | Select-Object -First 8) -join ' | ')
    }

    It 'still matches nothing that is not one complete amount: <Text>' -ForEach @(
        @{ Text = '123 456,78' }
        @{ Text = '1,23' + ',45' }
        @{ Text = '12x345' }
        @{ Text = '1.234,567' + 'x' }
        @{ Text = '1,2345' }
        @{ Text = '1,234,5678' }
    ) {
        $Text | Should -Not -MatchExactly $script:wmPattern
    }
}

Describe 'Word money: a summary text written under <Producer>, read alone' -Skip:(-not $script:wmCanRender) -ForEach @(
    @{ Producer = 'en-IN' }
    @{ Producer = 'hi-IN' }
    @{ Producer = 'ar-SA' }
) {
    BeforeAll {
        $run = New-WmRun -Name "wm-alone-$Producer" -Culture $Producer -Spend 1234567.89d -Savings 987654.32d -Compliance 456789.12d
        $only = Copy-WmRun -Run $run -Name "wm-alone-$Producer-text" -Parts @()
        $script:alone = Invoke-WmDoc -Folder $only.Dir -Summary $only.Txt -Culture 'en-US'
    }

    It 'puts the three exact amounts in the payload and prints them' {
        Assert-WmAmount $script:alone.Payload 'totalAnnualSpendAmount' 1234567.89d
        Assert-WmAmount $script:alone.Payload 'optimizationPotentialAmount' 987654.32d
        Assert-WmAmount $script:alone.Payload 'complianceCostAmount' 456789.12d
        $script:alone.Runs | Should -Contain "$($script:wmEuro)1.234.568"
    }

    It 'lists the dormant account in the tier table with its whole amount, and reconciles' {
        $item = @($script:alone.Payload.tier1.items | Where-Object { ($_.amount -replace '\D', '') -eq '98765432' })
        $item.Count | Should -Be 1
        $script:alone.Payload.reconciled | Should -BeTrue
    }
}

Describe 'Word money: what the generator prints for a payload' -Skip:(-not $script:wmCanRender) {
    BeforeAll { $script:e = [string][char]0x20AC }

    It 'prints the number, not the text field, when the payload has both' {
        $doc = Invoke-WmRender @{
            totalAnnualSpend = "$($script:e)1"; totalAnnualSpendAmount = 123456.78d
            optimizationPotential = "$($script:e)2"; optimizationPotentialAmount = 98765.43d
            optimizationPotentialExact = "$($script:e)3,00"; otherSavings = "$($script:e)4,00"
        }
        $doc.Runs | Should -Contain "$($script:e)123.457"
        $doc.Runs | Should -Contain "$($script:e)98.765"
        $doc.Text | Should -Match ([regex]::Escape("Unassigned licenses = $($script:e)98.765,43"))
        $doc.Runs | Should -Not -Contain "$($script:e)1"
        $doc.Runs | Should -Not -Contain "$($script:e)2"
    }

    It 'normalizes archived English money in a headline and an exact reconciliation' {
        $doc=Invoke-WmRender @{optimizationPotential='€4,479';optimizationPotentialExact='€4,479.20';otherSavings='€12.34'}
        $doc.Runs | Should -Contain '€4.479'
        $doc.Text | Should -Match 'Unassigned licenses = €4\.479,20'
    }

    It 'earlier payload: the box shows the headline text and the equation the exact-cents text' {
        $doc = Invoke-WmRender @{ optimizationPotential = "$($script:e)4.479"; optimizationPotentialExact = "$($script:e)4.479,20"; otherSavings = "$($script:e)4,00" }
        $doc.Runs | Should -Contain "$($script:e)4.479"
        $doc.Text | Should -Match ([regex]::Escape("Unassigned licenses = $($script:e)4.479,20"))
    }

    It 'earlier payload without an exact figure: the equation uses the headline text' {
        $doc = Invoke-WmRender @{ optimizationPotential = "$($script:e)4.479"; otherSavings = "$($script:e)4,00" }
        $doc.Text | Should -Match ([regex]::Escape("Unassigned licenses = $($script:e)4.479"))
    }

    It 'no potential at all: the equation shows a dash, never zero' {
        $doc = Invoke-WmRender @{ otherSavings = "$($script:e)4,00" }
        $doc.Text | Should -Match ([regex]::Escape('Unassigned licenses = ' + [char]0x2014))
        $doc.Text | Should -Not -Match 'Total Annual Spend\n'
    }

    It 'prints numeric zeros in both headline boxes' {
        $doc = Invoke-WmRender @{ totalAnnualSpendAmount = 0; optimizationPotentialAmount = 0 }
        @($doc.Runs | Where-Object { $_ -ceq "$($script:e)0" }).Count | Should -Be 2
    }

    It 'falls back to the text field when the number is null' {
        $doc = Invoke-WmRender @{ totalAnnualSpendAmount = $null; totalAnnualSpend = "$($script:e)7" }
        $doc.Runs | Should -Contain "$($script:e)7"
    }

    It 'shows no compliance box for a payload that says nothing about compliance' {
        $doc = Invoke-WmRender @{ totalAnnualSpendAmount = 10 }
        $doc.Text | Should -Not -Match 'Potential Compliance Costs'
    }
}
