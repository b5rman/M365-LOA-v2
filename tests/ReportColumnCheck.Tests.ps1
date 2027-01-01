# ReportColumnCheck.Tests.ps1 -- register item 68: tools/Invoke-ReportColumnCheck.ps1, the owner's check before a consultant package.
#
# The tool signs in, downloads the eleven usage reports through the audit's own Get-GraphReports and prints whether the audit can read
# the columns it relies on. It is run by the owner on his own tenant; nothing here connects anywhere: the tool runs in this process
# with its three boundaries (connect, download, disconnect) replaced. Synthetic data only.

BeforeAll {
    $script:rcRoot = Split-Path -Parent $PSScriptRoot
    $script:rcTool = Join-Path $script:rcRoot 'tools\Invoke-ReportColumnCheck.ps1'
    Import-Module "$script:rcRoot\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$script:rcRoot\modules\GraphCollection.psm1" -Force -DisableNameChecking

    # What Get-GraphReports returns for a tenant whose reports hold every column the rules name: built from the rules and passed
    # through the real check, so the status and the UnreadableReports table are the collector's own.
    function script:New-RcDownload {
        param([string]$WithoutReport, [string]$WithoutColumn, [string[]]$Failed = @(), [string[]]$Empty = @())
        $reports = @{}; $status = @{}
        $rules = Get-LoaReportColumnRule
        foreach ($name in @($rules.Keys)) {
            $rule = $rules[$name]
            $row = [ordered]@{}
            foreach ($column in @($rule.Key) + @($rule.Required) + @($rule.Watch) + @($rule.StateAware.Keys)) {
                if ($name -eq $WithoutReport -and $column -eq $WithoutColumn) { continue }
                $row[$column] = if ($column -eq $rule.Key) { 'person@contoso.com' } elseif ($column -in @($rule.Numeric)) { '7' } else { 'zz-secret-value' }
            }
            $reports[$name] = @([PSCustomObject]$row)
            $status[$name] = $true
        }
        foreach ($name in $Failed) { $reports[$name] = @(); $status[$name] = $false }
        foreach ($name in $Empty) { $reports[$name] = @() }
        $warn = [System.Collections.Generic.List[string]]::new()
        $unreadable = Set-LoaReportReadability -Reports $reports -LoadStatus $status -SkippedWarnings $warn 3> $null
        $reports['ReportLoadStatus'] = $status
        $reports['UnreadableReports'] = $unreadable
        $reports
    }

    # Runs the tool in this process with the three doubles. Returns what it printed and the exit code it set.
    function script:Invoke-RcTool {
        param([hashtable]$Download = (New-RcDownload), [switch]$ConnectThrows, [hashtable]$Arguments = @{}, [string]$PathLine = '  Downloaded 11 reports in 3.2s (parallel (max 6))')
        $global:LoaRcDownload = $Download; $global:LoaRcConnectThrows = [bool]$ConnectThrows; $global:LoaRcPathLine = $PathLine
        $global:LoaRcParams = $null; $global:LoaRcPeriod = $null; $global:LoaRcDisconnected = 0
        $global:LASTEXITCODE = $null
        $doubles = @{
            Connect    = { param($Params) $global:LoaRcParams = $Params; Write-Host 'tenant-name-leak'; Write-Warning 'tenant-name-leak'; if ($global:LoaRcConnectThrows) { throw 'tenant-name-leak in an exception' }; @{ ExoConnected = $false } }
            Download   = { param($Period, $Warn) $global:LoaRcPeriod = $Period; Write-Host 'download-line-leak'; if ($global:LoaRcPathLine) { Write-Host $global:LoaRcPathLine }; $global:LoaRcDownload }
            Disconnect = { $global:LoaRcDisconnected++ }
        }
        $streams = @(& $script:rcTool @Arguments @doubles *>&1)
        @{ Text = ($streams | Out-String); Lines = @($streams | ForEach-Object { "$_" }); ExitCode = $global:LASTEXITCODE }
    }
}

AfterAll {
    foreach ($name in 'LoaRcDownload', 'LoaRcConnectThrows', 'LoaRcParams', 'LoaRcPeriod', 'LoaRcDisconnected', 'LoaRcPathLine') { Remove-Variable -Name $name -Scope Global -ErrorAction SilentlyContinue }
}

Describe 'tools/Invoke-ReportColumnCheck.ps1' {
    It 'exists, parses and requires PowerShell 7.7' {
        Test-Path -LiteralPath $script:rcTool | Should -BeTrue
        $parseErrors = $null; $tokens = $null
        $script:rcAst = [System.Management.Automation.Language.Parser]::ParseFile($script:rcTool, [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
        $text = Get-Content -LiteralPath $script:rcTool -Raw
        $text | Should -Match '#Requires -PSEdition Core'
        $text.Contains("if (`$PSVersionTable.PSVersion -lt [version]'7.7') {") | Should -BeTrue
    }

    It 'says PASS and ends with 0 when all eleven reports can be read' {
        $ran = Invoke-RcTool
        $ran.ExitCode | Should -Be 0
        $ran.Text | Should -Match 'Report column check: PASS \(11 of 11 reports read\)'
        @($ran.Lines | Where-Object { $_ -match ': 1 row\(s\), columns read' }).Count | Should -Be 11
        $ran.Text | Should -Not -Match 'FAIL|INCOMPLETE'
    }

    It 'says FAIL, names the report and the column, and ends with 2 when a report cannot be read' {
        $ran = Invoke-RcTool -Download (New-RcDownload -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        $ran.ExitCode | Should -Be 2
        $ran.Text | Should -Match "Email activity: CANNOT BE READ - column\(s\) 'Send Count'"
        $ran.Text | Should -Match 'Report column check: FAIL \(1 report\(s\) cannot be read: Email activity\)'
        $ran.Text | Should -Not -Match 'PASS'
    }

    It 'says INCOMPLETE and ends with 2 when a report did not download or has no rows' {
        $ran = Invoke-RcTool -Download (New-RcDownload -Failed 'mailboxUsage' -Empty 'activations')
        $ran.ExitCode | Should -Be 2
        $ran.Text | Should -Match 'Mailbox usage: not downloaded'
        $ran.Text | Should -Match 'Office activations: no rows, so its columns cannot be checked'
        $ran.Text | Should -Match 'Report column check: INCOMPLETE \(2 report\(s\) not downloaded or without rows: Mailbox usage, Office activations\)'
        $ran.Text | Should -Not -Match 'PASS|FAIL'
    }

    It 'says FAIL first and names the incomplete reports too when both happen' {
        $ran = Invoke-RcTool -Download (New-RcDownload -WithoutReport 'teamsActivity' -WithoutColumn 'Call Count' -Failed 'mailboxUsage')
        $ran.ExitCode | Should -Be 2
        $ran.Text | Should -Match 'Report column check: FAIL \(1 report\(s\) cannot be read: Teams activity\)'
        $ran.Text | Should -Match 'Also INCOMPLETE \(1 report\(s\) not downloaded or without rows: Mailbox usage\)'
    }

    It 'still says PASS when only a column on the watch list is missing, and names it' {
        $ran = Invoke-RcTool -Download (New-RcDownload -WithoutReport 'teamsActivity' -WithoutColumn 'Meetings Organized Count')
        $ran.ExitCode | Should -Be 0
        $ran.Text | Should -Match "Teams activity: 1 row\(s\), columns read; not found, warning only: 'Meetings Organized Count'"
        $ran.Text | Should -Match 'Report column check: PASS \(11 of 11 reports read\)'
    }

    It 'says which download path the reports came through: <Expected>' -ForEach @(
        @{ Line = '  Downloaded 11 reports in 3.2s (parallel (max 6))'; Expected = 'Report column check: the reports came through the parallel download, the one a normal audit uses.' }
        @{ Line = '  Downloaded 11 reports in 41.0s (sequential)'; Expected = 'Report column check: the reports came through the sequential download, the fallback. The parallel download, which a normal audit uses, was not exercised.' }
        @{ Line = ''; Expected = 'Report column check: the collector did not say which download path it used.' }
        @{ Line = "    3 report(s) failed - retrying sequentially ...`n  Downloaded 11 reports in 9.9s (parallel (max 6))"; Expected = 'Report column check: the reports came through the parallel download, the one a normal audit uses; some were fetched again one by one after a failure there.' }
    ) {
        $ran = Invoke-RcTool -PathLine $Line
        $ran.ExitCode | Should -Be 0
        @($ran.Lines | Where-Object { $_ -ceq $Expected }).Count | Should -Be 1
        $ran.Text | Should -Not -Match 'Downloaded 11 reports in'
    }

    It 'matches the lines the collector really writes about its download path' {
        # The tool reads three phrases off the collector's console lines. They are pinned here, in the collector's own source.
        $collector = Get-Content -LiteralPath (Join-Path $script:rcRoot 'modules\GraphCollection.psm1') -Raw
        $collector | Should -Match ([regex]::Escape('$dlMode = if ($parallelSuccess) { "parallel (max $MaxParallel)" } else { "sequential" }'))
        $collector | Should -Match ([regex]::Escape('Write-Host "  Downloaded $($reportDefs.Count) reports in $([math]::Round($dlStopwatch.Elapsed.TotalSeconds, 1))s ($dlMode)"'))
        $collector | Should -Match ([regex]::Escape('report(s) failed - retrying sequentially ...'))
        $collector | Should -Match ([regex]::Escape('Falling back to sequential downloads:'))
    }

    It 'tells the owner to bring the column rules in line when a report cannot be read' {
        $ran = Invoke-RcTool -Download (New-RcDownload -WithoutReport 'emailActivity' -WithoutColumn 'Send Count')
        @($ran.Lines | Where-Object { $_ -ceq 'Do not create a package: bring the column rules in modules/GraphCollection.psm1 in line with the live report first.' }).Count | Should -Be 1
    }

    It 'ends with 1 and one fixed sentence when the download returns no report table' {
        $global:LASTEXITCODE = $null
        $streams = @(& $script:rcTool -Connect { param($Params) @{} } -Download { param($Period, $Warn) Write-Host 'only a line' } -Disconnect { } *>&1)
        $global:LASTEXITCODE | Should -Be 1
        ($streams | Out-String) | Should -Match 'Report column check stopped at the download step \(InvalidOperationException\)\. Nothing more was run\.'
    }

    It 'ends with 1 and one fixed sentence when it cannot connect, and still ends the sessions' {
        $ran = Invoke-RcTool -ConnectThrows
        $ran.ExitCode | Should -Be 1
        $ran.Text | Should -Match 'Report column check stopped at the connect step \(RuntimeException\)\. Nothing more was run\.'
        $ran.Text | Should -Not -Match 'PASS|FAIL|INCOMPLETE'
        $global:LoaRcDisconnected | Should -Be 1
    }

    It 'ends the sessions after a run that finished' {
        Invoke-RcTool | Out-Null
        $global:LoaRcDisconnected | Should -Be 1
    }

    It 'connects without touching the report privacy setting, without Exchange Online and without installing anything' {
        Invoke-RcTool | Out-Null
        $global:LoaRcParams | Should -BeOfType ([hashtable])
        $global:LoaRcParams['KeepHashedUPNs'] | Should -BeExactly $true
        $global:LoaRcParams['SkipEXO'] | Should -BeExactly $true
        $global:LoaRcParams['NoExcel'] | Should -BeExactly $true
        $global:LoaRcParams['AutoInstallModules'] | Should -BeExactly $false
        foreach ($key in 'ClientId', 'TenantId', 'CertificateThumbprint', 'CertificatePath', 'CertificatePassword') {
            $global:LoaRcParams.ContainsKey($key) | Should -BeTrue
            $global:LoaRcParams[$key] | Should -BeNullOrEmpty
        }
        $global:LoaRcParams['ScriptRoot'] | Should -BeExactly $script:rcRoot
    }

    It 'asks for the period it was given, D90 by default' {
        Invoke-RcTool | Out-Null
        $global:LoaRcPeriod | Should -BeExactly 'D90'
        Invoke-RcTool -Arguments @{ ReportPeriod = 'D30' } | Out-Null
        $global:LoaRcPeriod | Should -BeExactly 'D30'
        { Invoke-RcTool -Arguments @{ ReportPeriod = 'D45' } } | Should -Throw -ExpectedMessage '*does not belong to the set*'
    }

    It 'prints no account, no cell value and nothing the connection or the download printed: <Name>' -ForEach @(
        @{ Name = 'all readable'; Download = { New-RcDownload } }
        @{ Name = 'one unreadable'; Download = { New-RcDownload -WithoutReport 'emailActivity' -WithoutColumn 'Send Count' } }
        @{ Name = 'one incomplete'; Download = { New-RcDownload -Failed 'mailboxUsage' } }
    ) {
        $ran = Invoke-RcTool -Download (& $Download)
        $ran.Text | Should -Match 'Report column check:'
        $ran.Text | Should -Not -Match 'zz-secret-value|person@|contoso|tenant-name-leak|download-line-leak'
    }

    It 'prints nothing of a failed connection but the step and the kind of error' {
        (Invoke-RcTool -ConnectThrows).Text | Should -Not -Match 'tenant-name-leak'
    }

    It 'writes no file and does not touch the Graph request context' {
        $parseErrors = $null; $tokens = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile($script:rcTool, [ref]$tokens, [ref]$parseErrors)
        $commandNames = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) | ForEach-Object { $_.GetCommandName() })
        $commandNames.Count | Should -BeGreaterThan 5
        foreach ($banned in 'Out-File', 'Set-Content', 'Add-Content', 'Export-Csv', 'Export-Clixml', 'New-Item', 'Tee-Object', 'Start-Transcript', 'Copy-Item', 'Move-Item', 'Set-MgRequestContext', 'Update-MgAdminReportSetting', 'Invoke-MgGraphRequest') {
            $commandNames | Should -Not -Contain $banned
        }
        $redirections = @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.FileRedirectionAst] }, $true))
        foreach ($redirection in $redirections) { $redirection.Location.Extent.Text | Should -BeExactly '$null' }
        @($ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.TypeExpressionAst] -and $n.TypeName.FullName -match '^(System\.)?IO\.' }, $true)).Count | Should -Be 0
    }

    It 'downloads through the audit''s own collector by default' {
        (Get-Content -LiteralPath $script:rcTool -Raw) | Should -Match '\[scriptblock\]\$Download\s*=\s*\{[^}]*Get-GraphReports -ReportPeriod \$Period'
        (Get-Content -LiteralPath $script:rcTool -Raw) | Should -Match '\[scriptblock\]\$Connect\s*=\s*\{[^}]*Connect-LOA -Params \$Params'
    }

    It 'is not part of the consultant package' {
        $contractText = Get-Content -LiteralPath (Join-Path $script:rcRoot 'packaging\loa-runtime-contract.json') -Raw
        $contractText | Should -Match 'Invoke-AuditLogProbe\.ps1' -Because 'non-vacuity: the contract names the tools it ships'
        $contractText | Should -Not -Match 'Invoke-ReportColumnCheck'
    }
}
