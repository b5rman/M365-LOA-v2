#Requires -Version 7.0
# LoaSuite.psm1 -- the logic of tools/Invoke-LoaSuite.ps1 and tools/LoaSuite.Worker.ps1.
#
# The runner starts the shard processes and the worker runs Pester inside one of them; everything else
# is here: which test files exist, how long each is expected to take, how they are split, how a running
# process is waited for and stopped, what a Pester run is turned into (a shard's result file), whether
# the shards together amount to a clean pass, and what the report and the timings file say. Keeping that
# apart from starting processes is what lets tests/LoaSuite.Tests.ps1 feed it the exact result shapes
# Pester 5.7.1 produced for every kind of failure, and process objects that never exit, and read the
# verdict back in-process, instead of starting shards to find out.
#
# The shard object the judging functions read has: Shard (number), TimedOut, ExitCode, Result (the
# parsed result from Read-ShardResult, or $null), Problem (why Result is $null) and ResultPath.

Set-StrictMode -Version Latest
# A module function does not see the caller's $ErrorActionPreference, so a failing Import-PowerShellDataFile
# would write an error and return $null instead of reaching the catch around it.
$ErrorActionPreference = 'Stop'

$script:DefaultSecondsPerKilobyte = 0.032
$script:DefaultMinimumSeconds = 1.0
# A file listed at 0 s still weighs this much when the shards are filled, so that with every weight
# above zero the first ShardCount files land on ShardCount different shards and none is left empty.
$script:MinimumWeightSeconds = 0.1
$script:MaxListedNames = 5
$script:MaxFailureLines = 40
$script:MaxMessageLength = 400
$script:HeartbeatSeconds = 60
$script:PollMilliseconds = 250
$script:Invariant = [System.Globalization.CultureInfo]::InvariantCulture
$script:Utf8NoBom = [System.Text.UTF8Encoding]::new($false)

# -- small helpers -----------------------------------------------------------------------------

function Format-Duration {
    param([Parameter(Mandatory)][double]$Value)
    return $Value.ToString('0.0', $script:Invariant)
}

function Format-NameList {
    param([Parameter(Mandatory)][AllowEmptyCollection()][string[]]$Name)
    $shown = @($Name | Select-Object -First $script:MaxListedNames)
    $more = $Name.Count - $shown.Count
    return ($shown -join ', ') + $(if ($more -gt 0) { " (+$more more)" } else { '' })
}

function Add-Failure {
    param(
        [Parameter(Mandatory)]$List,
        [Parameter(Mandatory)][string]$Check,
        [Parameter(Mandatory)][int]$Shard,
        [Parameter(Mandatory)][string]$Message
    )
    $List.Add([pscustomobject]@{ Check = $Check; Shard = $Shard; Message = $Message })
}

function Get-OptionalProperty {
    param($Object, [Parameter(Mandatory)][string]$Name, $Default)
    if ($null -eq $Object) { return $Default }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $Default }
    return $property.Value
}

# -- the files, the timings and the split ------------------------------------------------------

function Get-SuiteTestFile {
    param([Parameter(Mandatory)][string]$Directory)
    if (-not (Test-Path -LiteralPath $Directory -PathType Container)) { throw "Test directory not found: $Directory" }
    $found = @(Get-ChildItem -LiteralPath $Directory -Filter '*.Tests.ps1' -File -Recurse)
    if ($found.Count -eq 0) { throw "No *.Tests.ps1 files under $Directory; an empty suite is not a pass." }
    $keys = [string[]]@($found | ForEach-Object { [System.IO.Path]::GetRelativePath($Directory, $_.FullName).Replace('\', '/') })
    # Culture-free order, so the split and each shard's run order are the same on every machine.
    [Array]::Sort($keys, $found, [System.StringComparer]::OrdinalIgnoreCase)
    for ($index = 0; $index -lt $found.Count; $index++) {
        [pscustomobject]@{ Key = $keys[$index]; FullPath = $found[$index].FullName; Bytes = $found[$index].Length; Order = $index }
    }
}

function ConvertTo-NonNegativeNumber {
    param($Value)
    if ($null -eq $Value) { return $null }
    try { $number = [double]$Value } catch { return $null }
    if ([double]::IsNaN($number) -or [double]::IsInfinity($number) -or $number -lt 0) { return $null }
    return $number
}

function Get-SuiteTiming {
    param([Parameter(Mandatory)][string]$TimingsFile)
    $timing = [pscustomobject]@{
        Seconds = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
        SecondsPerKilobyte = $script:DefaultSecondsPerKilobyte
        MinimumSeconds = $script:DefaultMinimumSeconds
        Problem = ''
    }
    if (-not (Test-Path -LiteralPath $TimingsFile -PathType Leaf)) {
        $timing.Problem = "timings file not found ($TimingsFile)"
        return $timing
    }
    try { $data = Import-PowerShellDataFile -LiteralPath $TimingsFile }
    catch {
        $timing.Problem = "timings file cannot be read ($($_.Exception.Message))"
        return $timing
    }
    $rate = ConvertTo-NonNegativeNumber $data['EstimateSecondsPerKilobyte']
    if ($null -ne $rate) { $timing.SecondsPerKilobyte = $rate }
    $minimum = ConvertTo-NonNegativeNumber $data['MinimumSeconds']
    if ($null -ne $minimum) { $timing.MinimumSeconds = $minimum }
    $ignored = [System.Collections.Generic.List[string]]::new()
    if ($data['Seconds'] -is [System.Collections.IDictionary]) {
        foreach ($name in $data['Seconds'].Keys) {
            $seconds = ConvertTo-NonNegativeNumber $data['Seconds'][$name]
            if ($null -eq $seconds) { $ignored.Add([string]$name) } else { $timing.Seconds[[string]$name] = $seconds }
        }
    }
    if ($ignored.Count -gt 0) { $timing.Problem = "ignored timings entries that are not non-negative numbers: $(Format-NameList $ignored.ToArray())" }
    return $timing
}

function Get-FileEstimate {
    param([Parameter(Mandatory)]$File, [Parameter(Mandatory)]$Timing)
    if ($Timing.Seconds.ContainsKey($File.Key)) {
        return [pscustomobject]@{ Seconds = [double]$Timing.Seconds[$File.Key]; Source = 'timings' }
    }
    $fromSize = ($File.Bytes / 1024.0) * $Timing.SecondsPerKilobyte
    return [pscustomobject]@{ Seconds = [math]::Max([double]$Timing.MinimumSeconds, $fromSize); Source = 'size' }
}

function Get-SuitePlan {
    param(
        [Parameter(Mandatory)][object[]]$File,
        [Parameter(Mandatory)]$Timing,
        [Parameter(Mandatory)][int]$ShardCount
    )
    if ($ShardCount -lt 1) { throw "ShardCount must be at least 1, got $ShardCount." }
    # Never more shards than files: a shard with no file would start a worker that has nothing to run.
    $shards = [math]::Min($ShardCount, $File.Count)
    $weighted = foreach ($item in $File) {
        $estimate = Get-FileEstimate -File $item -Timing $Timing
        [pscustomobject]@{ Key = $item.Key; FullPath = $item.FullPath; Order = $item.Order; Seconds = $estimate.Seconds; Source = $estimate.Source }
    }
    # The input is in name order and the sort is stable, so files of equal seconds keep name order.
    $longestFirst = @($weighted | Sort-Object -Property Seconds -Descending -Stable)
    $loads = [double[]]::new($shards)
    $buckets = [System.Collections.Generic.List[object]]::new()
    for ($index = 0; $index -lt $shards; $index++) { $buckets.Add([System.Collections.Generic.List[object]]::new()) }
    foreach ($item in $longestFirst) {
        $target = 0
        # Strictly less: a tie goes to the lowest-numbered shard.
        for ($index = 1; $index -lt $shards; $index++) { if ($loads[$index] -lt $loads[$target]) { $target = $index } }
        $loads[$target] += [math]::Max($item.Seconds, $script:MinimumWeightSeconds)
        $buckets[$target].Add($item)
    }
    for ($index = 0; $index -lt $shards; $index++) {
        [pscustomobject]@{
            Shard = $index + 1
            EstimatedSeconds = $loads[$index]
            Files = @($buckets[$index] | Sort-Object -Property Order)
        }
    }
}

# -- reading and judging the results -----------------------------------------------------------

function Read-ShardResult {
    param([Parameter(Mandatory)][string]$ResultPath)
    if (-not (Test-Path -LiteralPath $ResultPath -PathType Leaf)) {
        return [pscustomobject]@{ Result = $null; Problem = 'wrote no result file' }
    }
    try { $json = [System.IO.File]::ReadAllText($ResultPath, $script:Utf8NoBom) | ConvertFrom-Json -ErrorAction Stop }
    catch { return [pscustomobject]@{ Result = $null; Problem = "wrote a result that is not valid JSON ($($_.Exception.Message))" } }
    if ($json -isnot [pscustomobject]) { return [pscustomobject]@{ Result = $null; Problem = 'wrote a result that is not a JSON object' } }
    $missing = @(@('Result', 'Passed', 'Failed', 'Skipped', 'NotRun', 'Total', 'Containers') | Where-Object { $null -eq $json.PSObject.Properties[$_] })
    if ($missing.Count -gt 0) { return [pscustomobject]@{ Result = $null; Problem = "wrote a result without: $($missing -join ', ')" } }
    try {
        $parsed = [pscustomobject]@{
            Result = [string]$json.Result
            Passed = [int]$json.Passed; Failed = [int]$json.Failed; Skipped = [int]$json.Skipped
            NotRun = [int]$json.NotRun; Total = [int]$json.Total
            Inconclusive = [int](Get-OptionalProperty -Object $json -Name 'Inconclusive' -Default 0)
            Failures = @(Get-OptionalProperty -Object $json -Name 'Failures' -Default @() | ForEach-Object { [string]$_ })
            Containers = @(@($json.Containers) | ForEach-Object {
                [pscustomobject]@{
                    Path = [string]$_.Path
                    Result = [string]$_.Result
                    Seconds = [double](Get-OptionalProperty -Object $_ -Name 'Seconds' -Default 0)
                    ErrorCount = [int](Get-OptionalProperty -Object $_ -Name 'ErrorCount' -Default 0)
                    Error = [string](Get-OptionalProperty -Object $_ -Name 'Error' -Default '')
                }
            })
        }
    } catch {
        return [pscustomobject]@{ Result = $null; Problem = "wrote a result with a missing or invalid field ($($_.Exception.Message))" }
    }
    return [pscustomobject]@{ Result = $parsed; Problem = '' }
}

function Get-RelativeKey {
    param([Parameter(Mandatory)][string]$TestRoot, [Parameter(Mandatory)][string]$FullPath)
    $relative = [System.IO.Path]::GetRelativePath($TestRoot, $FullPath).Replace('\', '/')
    # Outside the root: a path that climbs out of it, or (on another drive) one that comes back still rooted.
    if ($relative.StartsWith('..', [System.StringComparison]::Ordinal) -or [System.IO.Path]::IsPathRooted($relative)) { return $FullPath }
    return $relative
}

function Get-ShardFailure {
    param(
        [Parameter(Mandatory)]$Shard,
        [Parameter(Mandatory)][string]$TestRoot,
        [Parameter(Mandatory)][int]$TimeoutSeconds
    )
    $number = $Shard.Shard
    $found = [System.Collections.Generic.List[object]]::new()
    if ($Shard.TimedOut) {
        Add-Failure -List $found -Check 'ShardTimeout' -Shard $number -Message "shard $number was still running after $TimeoutSeconds s and was stopped"
    } elseif ($Shard.ExitCode -ne 0) {
        $code = if ($null -eq $Shard.ExitCode) { 'unknown' } else { [string]$Shard.ExitCode }
        Add-Failure -List $found -Check 'ShardExit' -Shard $number -Message "shard $number exited with code $code"
    }
    if ($null -eq $Shard.Result) {
        Add-Failure -List $found -Check 'ShardResult' -Shard $number -Message "shard $number $($Shard.Problem) ($($Shard.ResultPath))"
        return $found
    }
    $result = $Shard.Result
    if ($result.Result -ne 'Passed') {
        Add-Failure -List $found -Check 'PesterVerdict' -Shard $number -Message "shard ${number}: Pester reported the run as '$($result.Result)'"
    }
    foreach ($container in $result.Containers) {
        # Passed and Skipped are the only containers that count as having passed (a file whose tests
        # are all skipped on purpose is Skipped). An error record fails the container whatever its
        # result says: Pester 5.7.1 calls a Describe that threw after its tests were registered
        # Passed, and no failed test exists for it.
        $accepted = $container.Result -in @('Passed', 'Skipped')
        if ($accepted -and $container.ErrorCount -eq 0) { continue }
        $key = Get-RelativeKey -TestRoot $TestRoot -FullPath $container.Path
        $why = "result $($container.Result)"
        if ($container.ErrorCount -gt 0) { $why += "; $($container.ErrorCount) error record(s), the first: $($container.Error)" }
        Add-Failure -List $found -Check 'ContainerNotPassed' -Shard $number -Message "shard ${number}: $key did not pass ($why)"
    }
    if ($result.Failed -gt 0) {
        Add-Failure -List $found -Check 'TestsFailed' -Shard $number -Message "shard ${number}: $($result.Failed) test(s) failed"
    }
    $unfinished = $result.NotRun + $result.Inconclusive
    if ($unfinished -gt 0) {
        Add-Failure -List $found -Check 'TestsNotRun' -Shard $number -Message "shard ${number}: $unfinished test(s) have no result (NotRun=$($result.NotRun), Inconclusive=$($result.Inconclusive))"
    }
    return $found
}

function Get-ContainerCountFailure {
    param(
        [Parameter(Mandatory)][object[]]$Shard,
        [Parameter(Mandatory)][object[]]$File,
        [Parameter(Mandatory)][string]$TestRoot
    )
    $seen = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
    $count = 0
    foreach ($shardRun in $Shard) {
        if ($null -eq $shardRun.Result) { continue }
        foreach ($container in $shardRun.Result.Containers) {
            $count++
            $full = [System.IO.Path]::GetFullPath($container.Path)
            $seen[$full] = 1 + $(if ($seen.ContainsKey($full)) { $seen[$full] } else { 0 })
        }
    }
    $expected = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $File) { $expected[[System.IO.Path]::GetFullPath($item.FullPath)] = $item.Key }
    $missing = @($expected.Keys | Where-Object { -not $seen.ContainsKey($_) } | ForEach-Object { $expected[$_] } | Sort-Object)
    $unexpected = @($seen.Keys | Where-Object { -not $expected.ContainsKey($_) } | ForEach-Object { Get-RelativeKey -TestRoot $TestRoot -FullPath $_ } | Sort-Object)
    $repeated = @($seen.Keys | Where-Object { $seen[$_] -gt 1 } | ForEach-Object { Get-RelativeKey -TestRoot $TestRoot -FullPath $_ } | Sort-Object)
    $found = [System.Collections.Generic.List[object]]::new()
    if ($count -ne $File.Count -or $missing.Count -gt 0 -or $unexpected.Count -gt 0 -or $repeated.Count -gt 0) {
        $detail = @()
        if ($missing.Count -gt 0) { $detail += "no container for: $(Format-NameList $missing)" }
        if ($unexpected.Count -gt 0) { $detail += "containers for files that were not part of the run: $(Format-NameList $unexpected)" }
        if ($repeated.Count -gt 0) { $detail += "reported more than once: $(Format-NameList $repeated)" }
        $tail = if ($detail.Count -gt 0) { '; ' + ($detail -join '; ') } else { '' }
        Add-Failure -List $found -Check 'ContainerCount' -Shard 0 -Message "the shards reported $count container(s) for $($File.Count) test file(s)$tail"
    }
    return $found
}

function Get-SuiteTotal {
    param([Parameter(Mandatory)][object[]]$Shard)
    $total = [ordered]@{ Passed = 0; Failed = 0; Skipped = 0; NotRun = 0; Inconclusive = 0; Total = 0; Containers = 0 }
    foreach ($shardRun in $Shard) {
        if ($null -eq $shardRun.Result) { continue }
        $total.Passed += $shardRun.Result.Passed
        $total.Failed += $shardRun.Result.Failed
        $total.Skipped += $shardRun.Result.Skipped
        $total.NotRun += $shardRun.Result.NotRun
        $total.Inconclusive += $shardRun.Result.Inconclusive
        $total.Total += $shardRun.Result.Total
        $total.Containers += $shardRun.Result.Containers.Count
    }
    return $total
}

# -- the run's files and its report ------------------------------------------------------------

function ConvertTo-PinList {
    param([AllowNull()][AllowEmptyCollection()][string[]]$Spec = @())
    # 'pwsh -File' turns -PinnedModule a,b into one string: commas are split here as well.
    $entries = @($Spec | ForEach-Object { $_ -split ',' } | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    foreach ($entry in $entries) {
        if ($entry -match '^(?<name>[^=\s]+)=(?<version>\d+(\.\d+){1,3})$') {
            [pscustomobject]@{ Name = $Matches['name']; Version = $Matches['version'] }
        } else {
            throw "-PinnedModule entries are Name=Version (for example ImportExcel=7.8.10), got '$entry'."
        }
    }
}

function Assert-SuiteRequest {
    param([switch]$UpdateTimings, [switch]$PlanOnly)
    if ($UpdateTimings -and $PlanOnly) { throw '-UpdateTimings needs a real run; it cannot be combined with -PlanOnly.' }
}

function Clear-SuiteOutput {
    param([Parameter(Mandatory)][string]$Directory)
    # Only the runner's own file names: whatever else sits in the directory is not ours to delete.
    $mine = '^(shard-\d+\.(job\.json|json|xml|log|err\.log|pid)|suite-plan\.json|suite-result\.json)$'
    foreach ($stale in @(Get-ChildItem -LiteralPath $Directory -File | Where-Object { $_.Name -match $mine })) {
        Remove-Item -LiteralPath $stale.FullName -Force
    }
}

function Get-SuitePlanDocument {
    param([Parameter(Mandatory)][object[]]$Plan, [Parameter(Mandatory)][string]$TimingsFile)
    $fileCount = 0
    foreach ($shardPlan in $Plan) { $fileCount += $shardPlan.Files.Count }
    return [ordered]@{
        Shards = $Plan.Count
        Files = $fileCount
        TimingsPath = $TimingsFile
        Plan = @($Plan | ForEach-Object {
            [ordered]@{
                Shard = $_.Shard
                EstimatedSeconds = [math]::Round($_.EstimatedSeconds, 1)
                Files = @($_.Files | ForEach-Object { [ordered]@{ File = $_.Key; Seconds = [math]::Round($_.Seconds, 1); Source = $_.Source } })
            }
        })
    }
}

function Get-SuiteResultDocument {
    param(
        [Parameter(Mandatory)]$Total,
        [Parameter(Mandatory)][object[]]$Shard,
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Failure,
        [Parameter(Mandatory)][double]$WallSeconds,
        [Parameter(Mandatory)][int]$FileCount
    )
    return [ordered]@{
        Verdict = $(if ($Failure.Count -eq 0) { 'PASS' } else { 'FAIL' })
        Passed = $Total.Passed; Failed = $Total.Failed; Skipped = $Total.Skipped; NotRun = $Total.NotRun; Inconclusive = $Total.Inconclusive
        Total = $Total.Total; Containers = $Total.Containers; Files = $FileCount
        Shards = $Shard.Count
        Seconds = [math]::Round($WallSeconds, 1)
        ShardResults = @($Shard | ForEach-Object {
            [ordered]@{
                Shard = $_.Shard; Files = $_.Plan.Files.Count; Seconds = [math]::Round($_.Seconds, 1)
                ExitCode = $_.ExitCode; TimedOut = $_.TimedOut; HasResult = ($null -ne $_.Result)
            }
        })
        Failures = @($Failure | ForEach-Object { [ordered]@{ Check = $_.Check; Shard = $_.Shard; Message = $_.Message } })
    }
}

function Format-SuiteSummary {
    param(
        [Parameter(Mandatory)]$Total,
        [Parameter(Mandatory)][int]$ShardCount,
        [Parameter(Mandatory)][double]$WallSeconds,
        [Parameter(Mandatory)][AllowEmptyCollection()][double[]]$ShardSeconds
    )
    $perShard = (@($ShardSeconds | ForEach-Object { Format-Duration $_ })) -join ','
    return ('Passed={0} Failed={1} Skipped={2} NotRun={3} Inconclusive={4} Total={5} Containers={6} Shards={7} Seconds={8} ShardSeconds={9}' -f
        $Total.Passed, $Total.Failed, $Total.Skipped, $Total.NotRun, $Total.Inconclusive, $Total.Total, $Total.Containers, $ShardCount, (Format-Duration $WallSeconds), $perShard)
}

# -- the timings file --------------------------------------------------------------------------

function Get-MeasuredDuration {
    param([Parameter(Mandatory)][object[]]$Shard, [Parameter(Mandatory)][object[]]$File)
    $keyByPath = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $File) { $keyByPath[[System.IO.Path]::GetFullPath($item.FullPath)] = $item.Key }
    $measured = @{}
    foreach ($shardRun in $Shard) {
        if ($null -eq $shardRun.Result) { continue }
        foreach ($container in $shardRun.Result.Containers) {
            $full = [System.IO.Path]::GetFullPath($container.Path)
            if ($keyByPath.ContainsKey($full)) { $measured[$keyByPath[$full]] = $container.Seconds }
        }
    }
    return $measured
}

function Format-SuiteTiming {
    param(
        [Parameter(Mandatory)][hashtable]$Measured,
        [Parameter(Mandatory)]$Timing,
        [Parameter(Mandatory)][int]$ShardCount,
        [Parameter(Mandatory)][string]$Date,
        [int]$LogicalCpu = 0
    )
    $keys = [string[]]@($Measured.Keys)
    [Array]::Sort($keys, [System.StringComparer]::OrdinalIgnoreCase)
    $machine = if ($LogicalCpu -gt 0) { "Machine: $LogicalCpu logical CPUs. " } else { '' }
    $lines = [System.Collections.Generic.List[string]]::new()
    $lines.Add('# Seconds per test file, used by tools/Invoke-LoaSuite.ps1 to split the suite into shards of about')
    $lines.Add('# equal length: files go longest first, each onto the shard with the least time so far.')
    $lines.Add('#')
    $lines.Add("# Measured on $Date by Invoke-LoaSuite.ps1 -UpdateTimings: $($keys.Count) test files in $ShardCount shard(s),")
    $lines.Add("# every check passed. ${machine}Each value is the duration Pester reported for the file,")
    $lines.Add('# in seconds, while the shards ran side by side, so it includes the slowdown from that.')
    $lines.Add('#')
    $lines.Add('# A file that is not listed is estimated from its size: EstimateSecondsPerKilobyte per KB (1024 bytes),')
    $lines.Add('# never below MinimumSeconds; both are kept from the file this one replaces.')
    $lines.Add('#')
    $lines.Add('# Refresh it with: pwsh -NoProfile -File tools/Invoke-LoaSuite.ps1 -UpdateTimings (on an otherwise idle')
    $lines.Add('# machine; it writes only after a run in which every check passed).')
    $lines.Add('@{')
    $lines.Add('    Version = 1')
    $lines.Add("    EstimateSecondsPerKilobyte = $($Timing.SecondsPerKilobyte.ToString('0.###', $script:Invariant))")
    $lines.Add("    MinimumSeconds = $($Timing.MinimumSeconds.ToString('0.###', $script:Invariant))")
    $lines.Add('    Seconds = @{')
    foreach ($key in $keys) {
        $lines.Add("        '$($key.Replace("'", "''"))' = $(([double]$Measured[$key]).ToString('0.0', $script:Invariant))")
    }
    $lines.Add('    }')
    $lines.Add('}')
    return (($lines -join "`r`n") + "`r`n")
}

function Save-SuiteTiming {
    # Rewrites the timings file from a run, but only from a run in which every check passed (FailureCount 0):
    # a crashed or half-run shard would put zeros in the table. Returns whether the file was written.
    param(
        [Parameter(Mandatory)][string]$TimingsFile,
        [Parameter(Mandatory)][hashtable]$Measured,
        [Parameter(Mandatory)]$Timing,
        [Parameter(Mandatory)][int]$ShardCount,
        [Parameter(Mandatory)][int]$FailureCount,
        [Parameter(Mandatory)][string]$Date,
        [int]$LogicalCpu = 0
    )
    if ($FailureCount -gt 0) { return $false }
    $text = Format-SuiteTiming -Measured $Measured -Timing $Timing -ShardCount $ShardCount -Date $Date -LogicalCpu $LogicalCpu
    [void][System.IO.Directory]::CreateDirectory((Split-Path -Parent $TimingsFile))
    $temporary = "$TimingsFile.tmp"
    [System.IO.File]::WriteAllText($temporary, $text, $script:Utf8NoBom)
    Move-Item -LiteralPath $temporary -Destination $TimingsFile -Force
    return $true
}

# -- waiting for the shard processes -------------------------------------------------------------
# The shard objects are the ones Invoke-SuiteShard builds: Shard, Process, Started, Seconds, ExitCode, TimedOut.
# Process is anything with Id, HasExited, ExitCode, Kill($true) and WaitForExit([ms]), which is what lets
# tests/LoaSuite.Tests.ps1 drive these two with stand-ins instead of waiting for a real limit to pass.

function Close-SuiteShard {
    param([Parameter(Mandatory)]$Shard)
    try {
        if (-not $Shard.Process.HasExited) {
            $Shard.Process.Kill($true)
            [void]$Shard.Process.WaitForExit(10000)
        }
    } catch {
        Write-Warning "[shard $($Shard.Shard)] could not stop pid $($Shard.Process.Id): $($_.Exception.Message)"
    }
}

function Wait-SuiteShard {
    param([Parameter(Mandatory)][object[]]$Running, [Parameter(Mandatory)][int]$Limit)
    $pending = [System.Collections.Generic.List[object]]::new($Running)
    $nextBeat = [DateTime]::UtcNow.AddSeconds($script:HeartbeatSeconds)
    while ($pending.Count -gt 0) {
        foreach ($shard in @($pending)) {
            $elapsed = ([DateTime]::UtcNow - $shard.Started).TotalSeconds
            if ($shard.Process.HasExited) {
                $shard.Process.WaitForExit()
            } elseif ($elapsed -gt $Limit) {
                Close-SuiteShard -Shard $shard
                $shard.TimedOut = $true
            } else {
                continue
            }
            # A getter that throws reads as $null in PowerShell (a Process whose exit code is not available
            # does too), and the judge reports a null exit code as unknown, never as 0.
            $shard.ExitCode = $shard.Process.ExitCode
            $shard.Seconds = ([DateTime]::UtcNow - $shard.Started).TotalSeconds
            [void]$pending.Remove($shard)
            $ending = if ($shard.TimedOut) { "stopped after the $Limit s limit" } else { "exited with code $($shard.ExitCode)" }
            Write-Host "[shard $($shard.Shard)] $ending, $(Format-Duration $shard.Seconds) s after it started"
        }
        if ($pending.Count -gt 0) {
            Start-Sleep -Milliseconds $script:PollMilliseconds
            if ([DateTime]::UtcNow -ge $nextBeat) {
                $names = @($pending | ForEach-Object { "shard $($_.Shard) ($(Format-Duration (([DateTime]::UtcNow - $_.Started).TotalSeconds)) s)" })
                Write-Host "... still running: $($names -join ', ')"
                $nextBeat = [DateTime]::UtcNow.AddSeconds($script:HeartbeatSeconds)
            }
        }
    }
}

# -- the shard side: what the worker does with Pester and writes -------------------------------

function Get-MessageSummary {
    param($ErrorRecord)
    # One line: a parse error spells out its cause only on the last of several lines.
    $text = ([string]$ErrorRecord -replace '\s+', ' ').Trim()
    if ($text.Length -gt $script:MaxMessageLength) { $text = $text.Substring(0, $script:MaxMessageLength) + '...' }
    return $text
}

function ConvertTo-ContainerEntry {
    param([Parameter(Mandatory)]$Container)
    # Pester 5.7.1 reports a Describe that throws AFTER its tests were registered with Result 'Passed'
    # and Passed = True on the container and the failure only in ErrorRecord (measured), so the error
    # count is part of the entry; the judge fails a container that carries one.
    $errors = @(Get-OptionalProperty -Object $Container -Name 'ErrorRecord' -Default @() | Where-Object { $null -ne $_ })
    $item = Get-OptionalProperty -Object $Container -Name 'Item' -Default $null
    $path = if ($item -is [System.IO.FileSystemInfo]) { $item.FullName } else { [string](Get-OptionalProperty -Object $Container -Name 'Name' -Default '') }
    $duration = Get-OptionalProperty -Object $Container -Name 'Duration' -Default $null
    $seconds = if ($null -ne $duration) { [double]$duration.TotalSeconds } else { 0.0 }
    return [ordered]@{
        Path = $path
        Result = [string](Get-OptionalProperty -Object $Container -Name 'Result' -Default '')
        Seconds = [math]::Round($seconds, 2)
        Passed = [int](Get-OptionalProperty -Object $Container -Name 'PassedCount' -Default 0)
        Failed = [int](Get-OptionalProperty -Object $Container -Name 'FailedCount' -Default 0)
        Skipped = [int](Get-OptionalProperty -Object $Container -Name 'SkippedCount' -Default 0)
        ErrorCount = $errors.Count
        Error = if ($errors.Count -gt 0) { Get-MessageSummary -ErrorRecord $errors[0] } else { '' }
    }
}

function Get-ShardFailureLine {
    param([Parameter(Mandatory)]$Run)
    $lines = [System.Collections.Generic.List[string]]::new()
    $sources = @(
        @{ Kind = 'test'; Items = @(Get-OptionalProperty -Object $Run -Name 'Failed' -Default @()) },
        @{ Kind = 'block'; Items = @(Get-OptionalProperty -Object $Run -Name 'FailedBlocks' -Default @()) },
        @{ Kind = 'container'; Items = @(Get-OptionalProperty -Object $Run -Name 'FailedContainers' -Default @()) }
    )
    foreach ($source in $sources) {
        foreach ($item in @($source.Items | Where-Object { $null -ne $_ })) {
            if ($lines.Count -ge $script:MaxFailureLines) { return $lines.ToArray() }
            $name = if ($source.Kind -eq 'container') {
                [string](Get-OptionalProperty -Object $item -Name 'Name' -Default '')
            } else {
                [string](Get-OptionalProperty -Object $item -Name 'ExpandedPath' -Default '')
            }
            $first = @(Get-OptionalProperty -Object $item -Name 'ErrorRecord' -Default @() | Where-Object { $null -ne $_ }) | Select-Object -First 1
            $message = if ($null -ne $first) { Get-MessageSummary -ErrorRecord $first } else { '' }
            $lines.Add("$($source.Kind): $name -- $message")
        }
    }
    return $lines.ToArray()
}

function Import-ShardModule {
    param([Parameter(Mandatory)]$Job)
    # -Global: the worker script and the tests it runs find Invoke-Pester and the pinned modules in the
    # global session, not inside this module.
    Import-Module -Name Pester -RequiredVersion 5.7.1 -Global -ErrorAction Stop
    # Same flags as the pin block in .github/workflows/pester.yml: the modules the suite mocks or imports
    # by name are loaded at their pins, in the order given, before any test file runs.
    foreach ($pin in @(Get-OptionalProperty -Object $Job -Name 'PinnedModules' -Default @() | Where-Object { $null -ne $_ })) {
        Import-Module -Name $pin.Name -RequiredVersion $pin.Version -DisableNameChecking -Global -ErrorAction Stop
    }
}

function Get-ShardConfiguration {
    param([Parameter(Mandatory)]$Job)
    $configuration = New-PesterConfiguration
    $configuration.Run.Path = [string[]]@($Job.Files)
    $configuration.Run.PassThru = $true
    $configuration.Run.Exit = $false
    $configuration.Output.Verbosity = 'Detailed'
    # The console output goes to a log file here, not a terminal: plain text keeps escape codes out of it.
    $configuration.Output.RenderMode = 'Plaintext'
    $configuration.TestResult.Enabled = $true
    $configuration.TestResult.OutputPath = [string]$Job.XmlPath
    $configuration.TestResult.OutputFormat = 'NUnitXml'
    return $configuration
}

function Write-ShardResult {
    param([Parameter(Mandatory)]$Job, [Parameter(Mandatory)]$Run)
    $duration = Get-OptionalProperty -Object $Run -Name 'Duration' -Default $null
    $result = [ordered]@{
        Shard = [int]$Job.Shard
        Pester = '5.7.1'
        Result = [string]$Run.Result
        Passed = [int]$Run.PassedCount
        Failed = [int]$Run.FailedCount
        Skipped = [int]$Run.SkippedCount
        NotRun = [int]$Run.NotRunCount
        Inconclusive = [int]$Run.InconclusiveCount
        Total = [int]$Run.TotalCount
        FailedBlocks = [int]$Run.FailedBlocksCount
        FailedContainers = [int]$Run.FailedContainersCount
        Seconds = [math]::Round($(if ($null -ne $duration) { [double]$duration.TotalSeconds } else { 0.0 }), 2)
        Containers = @(@($Run.Containers) | Where-Object { $null -ne $_ } | ForEach-Object { ConvertTo-ContainerEntry -Container $_ })
        Failures = @(Get-ShardFailureLine -Run $Run)
    }
    [System.IO.File]::WriteAllText([string]$Job.ResultPath, ($result | ConvertTo-Json -Depth 6), $script:Utf8NoBom)
}

Export-ModuleMember -Function Format-Duration, Get-SuiteTestFile, Get-SuiteTiming, Get-SuitePlan,
    Read-ShardResult, Get-ShardFailure, Get-ContainerCountFailure, Get-SuiteTotal,
    ConvertTo-PinList, Assert-SuiteRequest, Clear-SuiteOutput, Get-SuitePlanDocument, Get-SuiteResultDocument, Format-SuiteSummary,
    Get-MeasuredDuration, Format-SuiteTiming, Save-SuiteTiming,
    Close-SuiteShard, Wait-SuiteShard,
    ConvertTo-ContainerEntry, Get-ShardFailureLine, Import-ShardModule, Get-ShardConfiguration, Write-ShardResult
