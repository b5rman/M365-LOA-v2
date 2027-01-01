#Requires -Version 7.2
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
#
# The Pester engine is chosen once per run (Invoke-LoaSuite.ps1 -PesterVersion, 5.7.1 unless told otherwise)
# and travels in each shard's job. A shard imports exactly that version, in a process of its own, and its
# result records the version that actually ran and every Pester module loaded after the run, so the judge
# fails a shard that ran anything else. Engines are never switched inside a running process.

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

function Get-SuiteSlice {
    # One slice of the suite: shard number -Slice of a split into -SliceCount, over ALL the test files. Every job of a
    # sliced CI run calls this with the same files and timings, so the slices are the shards of one split: together
    # they hold every file exactly once. (The merge checks that; it is not taken on trust.) The files come back as
    # they were handed over, in name order, so the slice can be split into shards in turn.
    param(
        [Parameter(Mandatory)][object[]]$File,
        [Parameter(Mandatory)]$Timing,
        [Parameter(Mandatory)][int]$Slice,
        [Parameter(Mandatory)][int]$SliceCount
    )
    if ($SliceCount -lt 1) { throw "SliceCount must be at least 1, got $SliceCount." }
    if ($Slice -lt 1 -or $Slice -gt $SliceCount) { throw "Slice must be between 1 and $SliceCount, got $Slice." }
    # Get-SuitePlan never makes more shards than files; a slice beyond that would hold nothing and pass over nothing.
    if ($File.Count -lt $SliceCount) { throw "Only $($File.Count) test file(s) for $SliceCount slices: a slice without a file is not a pass." }
    $plan = @(Get-SuitePlan -File $File -Timing $Timing -ShardCount $SliceCount)
    $mine = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $plan[$Slice - 1].Files) { [void]$mine.Add($item.Key) }
    foreach ($item in $File) { if ($mine.Contains($item.Key)) { $item } }
}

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
            # The engine receipt. A result without it reads as blank here, and the judge fails it (PesterEngine):
            # a shard that cannot say which Pester ran it proves nothing about the engine that was asked for.
            PesterRequested = [string](Get-OptionalProperty -Object $json -Name 'PesterRequested' -Default '')
            Pester = [string](Get-OptionalProperty -Object $json -Name 'Pester' -Default '')
            PesterModules = @(@(Get-OptionalProperty -Object $json -Name 'PesterModules' -Default @()) | Where-Object { $null -ne $_ } | ForEach-Object {
                [pscustomobject]@{
                    Version = [string](Get-OptionalProperty -Object $_ -Name 'Version' -Default '')
                    Path = [string](Get-OptionalProperty -Object $_ -Name 'Path' -Default '')
                }
            })
            PowerShell = [string](Get-OptionalProperty -Object $json -Name 'PowerShell' -Default '')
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

function Get-ShardEngineProblem {
    # What is wrong with a shard's engine receipt, or '' when it ran the requested Pester and only that one.
    # Two readings, because they can disagree: the version Pester's own run object reports (the engine that
    # ran Invoke-Pester), and the Pester modules loaded in the shard after the run (a test that imported a
    # second Pester would leave the later tests running against it).
    param([Parameter(Mandatory)]$Result, [Parameter(Mandatory)][string]$PesterVersion)
    $problems = [System.Collections.Generic.List[string]]::new()
    if (-not $Result.Pester) {
        $problems.Add('recorded no Pester version, so which engine ran is unknown')
    } elseif ($Result.Pester -ne $PesterVersion) {
        $problems.Add("ran Pester $($Result.Pester), not the requested $PesterVersion")
    }
    $loaded = @($Result.PesterModules | ForEach-Object { $_.Version })
    if ($loaded.Count -eq 0) {
        $problems.Add('recorded no loaded Pester module')
    } elseif ($loaded.Count -gt 1 -or $loaded[0] -ne $PesterVersion) {
        $problems.Add("had Pester $($loaded -join ', ') loaded after its run, not $PesterVersion alone")
    }
    return ($problems -join '; ')
}

function Get-ShardFailure {
    param(
        [Parameter(Mandatory)]$Shard,
        [Parameter(Mandatory)][string]$TestRoot,
        [Parameter(Mandatory)][int]$TimeoutSeconds,
        [Parameter(Mandatory)][string]$PesterVersion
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
    $engineProblem = Get-ShardEngineProblem -Result $result -PesterVersion $PesterVersion
    if ($engineProblem) {
        Add-Failure -List $found -Check 'PesterEngine' -Shard $number -Message "shard ${number}: $engineProblem"
    }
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
            # The pins are imported after the engine, so a Pester pin would load a second Pester over the chosen one.
            if ($Matches['name'] -eq 'Pester') { throw "-PinnedModule cannot name Pester ('$entry'): the engine is chosen with -PesterVersion." }
            [pscustomobject]@{ Name = $Matches['name']; Version = $Matches['version'] }
        } else {
            throw "-PinnedModule entries are Name=Version (for example ImportExcel=7.8.10), got '$entry'."
        }
    }
}

# -- the engine and the receipt ------------------------------------------------------------------

function ConvertTo-PesterVersion {
    # A release version of three numbers. Import-Module -RequiredVersion cannot tell a prerelease apart, and
    # [version] reads '6.2' as different from '6.2.0', so neither form is accepted. The result is normalised:
    # the import and the preflight read '05.7.1' as 5.7.1, but the judge compares the text the run reports.
    param([AllowNull()][AllowEmptyString()][string]$Value)
    $refusal = "-PesterVersion is a release version of three numbers (for example 5.7.1), got '$Value'."
    $text = if ($null -eq $Value) { '' } else { $Value.Trim() }
    if ($text -notmatch '^\d+\.\d+\.\d+$') { throw $refusal }
    try { $parsed = [version]$text } catch { throw $refusal }
    return $parsed.ToString()
}

function Get-PesterHostRequirement {
    # The lowest PowerShell a Pester engine runs on: Pester 6 needs 7.4 (pester.dev, installation; 6.0.0 release
    # notes). Below 6, the runner's own floor, 7.2, which the #Requires lines of the three tool files declare.
    # Three parts, like the host version it is compared with: [version]'7.4' sorts BELOW '7.4.0'.
    param([Parameter(Mandatory)][string]$PesterVersion)
    if (([version]$PesterVersion).Major -ge 6) { return [version]'7.4.0' }
    return [version]'7.2.0'
}

function Assert-PesterEngine {
    # The host preflight, before any shard starts: this PowerShell can run the chosen engine, and the engine is
    # installed where the shards will look for it. Returns the folder of the matching module, for the receipt.
    # -Available is what Get-Module -ListAvailable -Name Pester returns (anything with Version and ModuleBase).
    param(
        [Parameter(Mandatory)][string]$PesterVersion,
        [Parameter(Mandatory)][version]$HostVersion,
        [AllowEmptyCollection()][object[]]$Available = @()
    )
    $needed = Get-PesterHostRequirement -PesterVersion $PesterVersion
    if ($HostVersion -lt $needed) {
        throw "Pester $PesterVersion needs PowerShell $needed or later, and this is PowerShell $HostVersion. Run on a newer PowerShell, or choose an engine this host supports with -PesterVersion."
    }
    $wanted = [version]$PesterVersion
    $candidates = @($Available | Where-Object { $null -ne $_ -and $_.Version -eq $wanted })
    if ($candidates.Count -eq 0) {
        $found = @($Available | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.Version } | Sort-Object -Unique { [version]$_ } -Descending)
        $listed = if ($found.Count -gt 0) { $found -join ', ' } else { 'none' }
        throw "Pester $PesterVersion is not installed on the module path the shards use (PSModulePath). Installed: $listed. Install it side by side, or choose one of those with -PesterVersion."
    }
    # A prerelease carries the release's number in its manifest, so Import-Module -RequiredVersion would take it for
    # the release; refused here, beside the release too, since which of the two a shard loads would depend on the path.
    $prerelease = @($candidates | ForEach-Object { Get-ModulePrereleaseLabel -Module $_ } | Where-Object { $_ })
    if ($prerelease.Count -gt 0) {
        throw "Pester $PesterVersion is on the module path as the prerelease $PesterVersion-$($prerelease[0]), which Import-Module -RequiredVersion cannot tell from the release. Remove the prerelease, or choose another version with -PesterVersion."
    }
    return [string]$candidates[0].ModuleBase
}

function Initialize-PesterRegistryKey {
    # Creates the key under which Pester keeps every TestRegistry drive, before any shard starts. Pester 5.7.1 looks for
    # the key and then creates it, in two steps (Get-TempRegistry), when a test file starts: on a machine that has no such
    # key yet, as a fresh CI runner, two shards can both find it missing, and the one that creates it second loses its
    # whole test file to 'A key in this path already exists'. CreateSubKey creates the key or opens the one that is
    # there, in one call, and leaves everything in it alone.
    # -SubKey lets a test use a key of its own.
    param([string]$SubKey = 'Software\Pester')
    try { [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($SubKey).Dispose() }
    catch {
        throw "The registry key HKEY_CURRENT_USER\$SubKey could not be created ($($_.Exception.GetBaseException().Message)). Pester needs it for every test file, so no shard was started."
    }
}

function Get-ModulePrereleaseLabel {
    # The prerelease label of a module (PrivateData.PSData.Prerelease), or ''. Get-Module -ListAvailable gives both
    # levels as hashtables; anything else is read by property.
    param($Module)
    $private = Get-OptionalProperty -Object $Module -Name 'PrivateData' -Default $null
    $psData = if ($private -is [System.Collections.IDictionary]) { $private['PSData'] } else { Get-OptionalProperty -Object $private -Name 'PSData' -Default $null }
    $label = if ($psData -is [System.Collections.IDictionary]) { $psData['Prerelease'] } else { Get-OptionalProperty -Object $psData -Name 'Prerelease' -Default $null }
    return [string]$label
}

# The git variables that point a git command at another repository than the one -C names. git honours them over -C,
# and a run started from a git hook inherits them (git exports GIT_DIR to its hooks).
$script:GitLocationVariables = @('GIT_DIR', 'GIT_WORK_TREE', 'GIT_INDEX_FILE')

function Suspend-GitLocationVariable {
    # Removes those variables from this process and returns their values ($null for one that was not set).
    # Remove-Item, not [Environment]::SetEnvironmentVariable($name, $null): PowerShell hands $null to that string
    # parameter as '', which leaves the variable set and empty (measured: git then fails on an empty GIT_DIR).
    $saved = [ordered]@{}
    foreach ($name in $script:GitLocationVariables) {
        $item = Get-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
        $saved[$name] = if ($null -ne $item) { $item.Value } else { $null }
        Remove-Item -LiteralPath "Env:$name" -ErrorAction SilentlyContinue
    }
    return $saved
}

function Resume-GitLocationVariable {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Saved)
    foreach ($name in @($Saved.Keys)) {
        if ($null -ne $Saved[$name]) { Set-Item -LiteralPath "Env:$name" -Value $Saved[$name] }
    }
}

function Get-SuiteSourceReceipt {
    # Which tree the suite ran on: the commit at the top of the git work tree holding -Directory, a hash of the
    # tracked changes on top of it ('' when there are none) and the number of untracked files that git does
    # not ignore. Best effort: outside a git work tree (or in one git refuses to read), or without git, the commit
    # is '' and Note says why.
    param([Parameter(Mandatory)][string]$Directory)
    # A failing git call must give a note, not a throw. With $PSNativeCommandUseErrorActionPreference on (an opt-in a
    # profile can set), a native command's non-zero exit throws under this module's ErrorActionPreference.
    $PSNativeCommandUseErrorActionPreference = $false
    $receipt = [ordered]@{ Commit = ''; TrackedChangesSha256 = ''; UntrackedFiles = 0; Note = '' }
    $git = Get-Command -Name git -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -eq $git) { $receipt.Note = 'git was not found'; return $receipt }
    # With an inherited GIT_DIR the receipt would name another repository's commit, and its git diff would refresh that
    # repository's index: the variables are suspended for these calls only.
    $savedGitLocation = Suspend-GitLocationVariable
    try {
        $top = @(& $git.Source -C $Directory rev-parse --show-toplevel 2>$null)
        if ($LASTEXITCODE -ne 0 -or $top.Count -eq 0) { $receipt.Note = 'git found no work tree it could read here'; return $receipt }
        $root = ([string]$top[0]).Trim()
        $commit = @(& $git.Source -C $root rev-parse HEAD 2>$null)
        if ($LASTEXITCODE -ne 0 -or $commit.Count -eq 0) { $receipt.Note = 'the git work tree has no commit'; return $receipt }
        $receipt.Commit = ([string]$commit[0]).Trim()
        # Written by git to a file and hashed there: piping a binary diff through PowerShell would re-encode it.
        $patch = Join-Path ([System.IO.Path]::GetTempPath()) ('loasuite-' + [guid]::NewGuid().ToString('N') + '.patch')
        try {
            & $git.Source -C $root diff --binary --no-ext-diff --no-textconv "--output=$patch" HEAD 2>$null
            if ($LASTEXITCODE -ne 0) {
                $receipt.Note = 'git diff failed, so the tracked changes are unknown'
            } elseif ((Test-Path -LiteralPath $patch -PathType Leaf) -and (Get-Item -LiteralPath $patch).Length -gt 0) {
                $receipt.TrackedChangesSha256 = (Get-FileHash -LiteralPath $patch -Algorithm SHA256).Hash
            }
        } finally {
            Remove-Item -LiteralPath $patch -Force -ErrorAction SilentlyContinue
        }
        $untracked = @(& $git.Source -C $root ls-files --others --exclude-standard 2>$null)
        if ($LASTEXITCODE -eq 0) { $receipt.UntrackedFiles = @($untracked | Where-Object { $_ }).Count }
        elseif (-not $receipt.Note) { $receipt.Note = 'git ls-files failed, so the untracked files are unknown' }
        return $receipt
    } finally {
        Resume-GitLocationVariable -Saved $savedGitLocation
    }
}

function Format-SuiteReceipt {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$Receipt)
    $source = if ($Receipt.Commit) {
        $text = "commit $($Receipt.Commit)"
        if ($Receipt.TrackedChangesSha256) { $text += " with tracked changes (sha256 $($Receipt.TrackedChangesSha256))" }
        if ($Receipt.UntrackedFiles -gt 0) { $text += " and $($Receipt.UntrackedFiles) untracked file(s)" }
        $text
    } else { "no commit ($($Receipt.SourceNote))" }
    return "Engine: Pester $($Receipt.PesterRequested) ($($Receipt.PesterPath)) on PowerShell $($Receipt.PowerShell); source: $source"
}

function Assert-SuiteRequest {
    param([switch]$UpdateTimings, [switch]$PlanOnly, [int]$Slice = 0, [int]$SliceCount = 0, [string]$MergeFrom = '')
    if ($UpdateTimings -and $PlanOnly) { throw '-UpdateTimings needs a real run; it cannot be combined with -PlanOnly.' }
    if ($MergeFrom) {
        # The merge runs nothing. It may be told how many slices to expect (-SliceCount), and nothing else.
        if ($Slice -gt 0 -or $PlanOnly -or $UpdateTimings) { throw '-MergeFrom adds up slices that have run; it cannot be combined with -Slice, -PlanOnly or -UpdateTimings.' }
        return
    }
    if (($Slice -gt 0) -ne ($SliceCount -gt 0)) { throw '-Slice and -SliceCount go together: which slice, and of how many.' }
    # Save-SuiteTiming rewrites the whole timings file from the files that ran; a slice ran only some of them.
    if ($Slice -gt 0 -and $UpdateTimings) { throw '-UpdateTimings needs the whole suite; it cannot be combined with -Slice.' }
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
        [Parameter(Mandatory)][int]$FileCount,
        [Parameter(Mandatory)][System.Collections.IDictionary]$Receipt,
        # For a sliced run: Number, Count and Files (the keys of the slice's test files). The merge reads it.
        [System.Collections.IDictionary]$Slice
    )
    $document = [ordered]@{
        Verdict = $(if ($Failure.Count -eq 0) { 'PASS' } else { 'FAIL' })
        Passed = $Total.Passed; Failed = $Total.Failed; Skipped = $Total.Skipped; NotRun = $Total.NotRun; Inconclusive = $Total.Inconclusive
        Total = $Total.Total; Containers = $Total.Containers; Files = $FileCount
        Shards = $Shard.Count
        Seconds = [math]::Round($WallSeconds, 1)
        Receipt = $Receipt
        ShardResults = @($Shard | ForEach-Object {
            $parsed = $_.Result
            [ordered]@{
                Shard = $_.Shard; Files = $_.Plan.Files.Count; Seconds = [math]::Round($_.Seconds, 1)
                ExitCode = $_.ExitCode; TimedOut = $_.TimedOut; HasResult = ($null -ne $parsed)
                # What the shard itself says ran it; blank for a shard that left no result.
                Pester = $(if ($null -ne $parsed) { $parsed.Pester } else { '' })
                PesterModules = @(if ($null -ne $parsed) { $parsed.PesterModules | ForEach-Object { [ordered]@{ Version = $_.Version; Path = $_.Path } } })
                PowerShell = $(if ($null -ne $parsed) { $parsed.PowerShell } else { '' })
            }
        })
        Failures = @($Failure | ForEach-Object { [ordered]@{ Check = $_.Check; Shard = $_.Shard; Message = $_.Message } })
    }
    # A whole run has no Slice entry: that is how the merge tells a slice's result from any other.
    if ($null -ne $Slice) { $document['Slice'] = [ordered]@{ Number = [int]$Slice['Number']; Count = [int]$Slice['Count']; Files = @($Slice['Files']) } }
    return $document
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

# -- slices: one run spread over several machines, and adding them up ---------------------------

function Read-SuiteSliceResult {
    # One slice's suite-result.json, as the merge reads it. Document is $null, and Problem says why, for anything
    # that is not the readable result of a sliced run.
    param([Parameter(Mandatory)][string]$Path)
    $unread = { param($why) [pscustomobject]@{ Source = $Path; Document = $null; Problem = $why } }
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return (& $unread 'holds no result file') }
    try { $json = [System.IO.File]::ReadAllText($Path, $script:Utf8NoBom) | ConvertFrom-Json -ErrorAction Stop }
    catch { return (& $unread "holds a result that is not valid JSON ($($_.Exception.Message))") }
    if ($json -isnot [pscustomobject]) { return (& $unread 'holds a result that is not a JSON object') }
    $missing = @(@('Verdict', 'Passed', 'Failed', 'Skipped', 'NotRun', 'Inconclusive', 'Total', 'Containers') | Where-Object { $null -eq $json.PSObject.Properties[$_] })
    if ($missing.Count -gt 0) { return (& $unread "holds a result without: $($missing -join ', ')") }
    $slice = Get-OptionalProperty -Object $json -Name 'Slice' -Default $null
    if ($null -eq $slice) { return (& $unread 'is not the result of a slice (it has no Slice entry)') }
    try {
        $receipt = Get-OptionalProperty -Object $json -Name 'Receipt' -Default $null
        $number = Get-OptionalProperty -Object $slice -Name 'Number' -Default $null
        $count = Get-OptionalProperty -Object $slice -Name 'Count' -Default $null
        if ($null -eq $number -or $null -eq $count) { throw 'the Slice entry lacks its Number or its Count' }
        $document = [pscustomobject]@{
            Verdict = [string]$json.Verdict
            Passed = [int]$json.Passed; Failed = [int]$json.Failed; Skipped = [int]$json.Skipped
            NotRun = [int]$json.NotRun; Inconclusive = [int]$json.Inconclusive; Total = [int]$json.Total
            Containers = [int]$json.Containers
            Files = [int](Get-OptionalProperty -Object $json -Name 'Files' -Default 0)
            Seconds = [double](Get-OptionalProperty -Object $json -Name 'Seconds' -Default 0)
            Number = [int]$number; Count = [int]$count
            FileKeys = [string[]]@(@(Get-OptionalProperty -Object $slice -Name 'Files' -Default @()) | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_ })
            Commit = [string](Get-OptionalProperty -Object $receipt -Name 'Commit' -Default '')
            TrackedChangesSha256 = [string](Get-OptionalProperty -Object $receipt -Name 'TrackedChangesSha256' -Default '')
            PesterRequested = [string](Get-OptionalProperty -Object $receipt -Name 'PesterRequested' -Default '')
            FailureCount = @(@(Get-OptionalProperty -Object $json -Name 'Failures' -Default @()) | Where-Object { $null -ne $_ }).Count
        }
    } catch {
        return (& $unread "holds a result with a missing or invalid field ($($_.Exception.Message))")
    }
    return [pscustomobject]@{ Source = $Path; Document = $document; Problem = '' }
}

function Get-SuiteMerge {
    # Adds the slices of one run up, and fails on anything that keeps the sum from being the whole suite:
    #   SliceResult   a result that cannot be read, or is not a slice's
    #   SliceSet      the slices are not exactly 1..n once each, disagree on n, or n is not what was asked for
    #   SliceSource   the slices did not run the same commit, tracked changes and Pester
    #   SliceVerdict  a slice's own run did not pass
    #   SliceFiles    the files of the slices are not exactly the test files found: one in no slice, one in
    #                 two, one that is not in the suite
    # A slice's own verdict already covers its shards and containers; this covers what no single slice can see.
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][object[]]$Slice,
        [Parameter(Mandatory)][object[]]$File,
        [int]$SliceCount = 0
    )
    $failures = [System.Collections.Generic.List[object]]::new()
    foreach ($entry in @($Slice | Where-Object { $null -eq $_.Document })) {
        Add-Failure -List $failures -Check 'SliceResult' -Shard 0 -Message "$($entry.Source) $($entry.Problem)"
    }
    $read = @($Slice | Where-Object { $null -ne $_.Document } | ForEach-Object { $_.Document } | Sort-Object -Property Number -Stable)

    if ($read.Count -eq 0) {
        Add-Failure -List $failures -Check 'SliceSet' -Shard 0 -Message 'no slice result was found'
    } else {
        $counts = @($read | ForEach-Object { $_.Count } | Sort-Object -Unique)
        if ($counts.Count -gt 1) {
            Add-Failure -List $failures -Check 'SliceSet' -Shard 0 -Message "the slices disagree on the number of slices ($($counts -join ', '))"
        } else {
            $declared = [int]$counts[0]
            if ($SliceCount -gt 0 -and $declared -ne $SliceCount) {
                Add-Failure -List $failures -Check 'SliceSet' -Shard 0 -Message "$SliceCount slices were asked for, and the results are slices of $declared"
            }
            $expectedCount = if ($SliceCount -gt 0) { $SliceCount } else { $declared }
            foreach ($number in 1..$expectedCount) {
                $times = @($read | Where-Object { $_.Number -eq $number }).Count
                if ($times -eq 0) { Add-Failure -List $failures -Check 'SliceSet' -Shard $number -Message "slice $number of $expectedCount is missing" }
                elseif ($times -gt 1) { Add-Failure -List $failures -Check 'SliceSet' -Shard $number -Message "slice $number is there $times times" }
            }
            foreach ($document in @($read | Where-Object { $_.Number -lt 1 -or $_.Number -gt $expectedCount })) {
                Add-Failure -List $failures -Check 'SliceSet' -Shard 0 -Message "a result calls itself slice $($document.Number) of $($document.Count)"
            }
        }
        $sources = @($read | ForEach-Object { "commit '$($_.Commit)', tracked changes '$($_.TrackedChangesSha256)', Pester '$($_.PesterRequested)'" } | Sort-Object -Unique)
        if ($sources.Count -gt 1) {
            Add-Failure -List $failures -Check 'SliceSource' -Shard 0 -Message "the slices did not run the same source: $($sources -join ' | ')"
        }
        foreach ($document in $read) {
            if ($document.Verdict -cne 'PASS') {
                Add-Failure -List $failures -Check 'SliceVerdict' -Shard $document.Number -Message "slice $($document.Number) of $($document.Count) did not pass ($($document.FailureCount) problem(s) in its own result)"
            }
        }
    }

    $seen = [hashtable]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($document in $read) {
        foreach ($key in $document.FileKeys) { $seen[$key] = 1 + $(if ($seen.ContainsKey($key)) { $seen[$key] } else { 0 }) }
    }
    $expected = [System.Collections.Generic.HashSet[string]]::new([System.StringComparer]::OrdinalIgnoreCase)
    foreach ($item in $File) { [void]$expected.Add($item.Key) }
    $inNone = @($expected | Where-Object { -not $seen.ContainsKey($_) } | Sort-Object)
    $unknown = @($seen.Keys | Where-Object { -not $expected.Contains($_) } | Sort-Object)
    $repeated = @($seen.Keys | Where-Object { $seen[$_] -gt 1 } | Sort-Object)
    if ($inNone.Count -gt 0 -or $unknown.Count -gt 0 -or $repeated.Count -gt 0) {
        $detail = @()
        if ($inNone.Count -gt 0) { $detail += "in no slice: $(Format-NameList $inNone)" }
        if ($unknown.Count -gt 0) { $detail += "not among the test files found: $(Format-NameList $unknown)" }
        if ($repeated.Count -gt 0) { $detail += "in more than one slice: $(Format-NameList $repeated)" }
        Add-Failure -List $failures -Check 'SliceFiles' -Shard 0 -Message "the slices do not hold the $($File.Count) test file(s) exactly once; $($detail -join '; ')"
    }

    $total = [ordered]@{ Passed = 0; Failed = 0; Skipped = 0; NotRun = 0; Inconclusive = 0; Total = 0; Containers = 0 }
    foreach ($document in $read) {
        foreach ($name in @($total.Keys)) { $total[$name] += $document.$name }
    }
    return [pscustomobject]@{ Total = $total; Failures = $failures.ToArray(); Slices = $read }
}

function Format-SuiteMergeSummary {
    # The same leading fields as a run's own summary line, so whoever reads the totals reads one shape.
    param([Parameter(Mandatory)]$Merge)
    $seconds = @($Merge.Slices | ForEach-Object { [double]$_.Seconds })
    $longest = if ($seconds.Count -gt 0) { ($seconds | Measure-Object -Maximum).Maximum } else { 0 }
    $perSlice = (@($seconds | ForEach-Object { Format-Duration $_ })) -join ','
    $total = $Merge.Total
    return ('Passed={0} Failed={1} Skipped={2} NotRun={3} Inconclusive={4} Total={5} Containers={6} Slices={7} Seconds={8} SliceSeconds={9}' -f
        $total.Passed, $total.Failed, $total.Skipped, $total.NotRun, $total.Inconclusive, $total.Total, $total.Containers, @($Merge.Slices).Count, (Format-Duration $longest), $perSlice)
}

function Get-SuiteMergeDocument {
    param([Parameter(Mandatory)]$Merge, [Parameter(Mandatory)][int]$FileCount)
    $seconds = @($Merge.Slices | ForEach-Object { [double]$_.Seconds })
    $total = $Merge.Total
    return [ordered]@{
        Verdict = $(if (@($Merge.Failures).Count -eq 0) { 'PASS' } else { 'FAIL' })
        Passed = $total.Passed; Failed = $total.Failed; Skipped = $total.Skipped; NotRun = $total.NotRun; Inconclusive = $total.Inconclusive
        Total = $total.Total; Containers = $total.Containers; Files = $FileCount
        Slices = @($Merge.Slices).Count
        # The slices ran side by side on machines of their own: the run took as long as its longest slice.
        Seconds = $(if ($seconds.Count -gt 0) { [math]::Round(($seconds | Measure-Object -Maximum).Maximum, 1) } else { 0 })
        SliceResults = @($Merge.Slices | ForEach-Object {
            [ordered]@{
                Slice = $_.Number; Count = $_.Count; Verdict = $_.Verdict; Files = @($_.FileKeys).Count
                Passed = $_.Passed; Failed = $_.Failed; Skipped = $_.Skipped; NotRun = $_.NotRun; Inconclusive = $_.Inconclusive; Total = $_.Total
                Seconds = [math]::Round($_.Seconds, 1); Commit = $_.Commit; Pester = $_.PesterRequested
            }
        })
        Failures = @($Merge.Failures | ForEach-Object { [ordered]@{ Check = $_.Check; Shard = $_.Shard; Message = $_.Message } })
    }
}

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
    # Everything is checked before anything is imported, so a refused job loads nothing.
    $engine = [string](Get-OptionalProperty -Object $Job -Name 'PesterVersion' -Default '')
    if (-not $engine) { throw 'The job names no Pester version (PesterVersion); the runner writes one into every job.' }
    $pins = @(Get-OptionalProperty -Object $Job -Name 'PinnedModules' -Default @() | Where-Object { $null -ne $_ })
    foreach ($pin in $pins) {
        if ([string]$pin.Name -eq 'Pester') { throw "The job pins Pester $($pin.Version) among its modules; the engine is the job's PesterVersion, and a second import would load another Pester over it." }
    }
    # One engine per process, never switched inside one: a Pester of another version that is already loaded
    # would keep its commands next to the new one's.
    $other = @(Get-Module -Name Pester | Where-Object { $_.Version -ne [version]$engine })
    if ($other.Count -gt 0) {
        throw "Pester $(@($other | ForEach-Object { [string]$_.Version }) -join ', ') is already loaded in this process, so Pester $engine cannot be imported here; a shard starts its engine in a fresh process."
    }
    # -Global: the worker script and the tests it runs find Invoke-Pester and the pinned modules in the
    # global session, not inside this module.
    Import-Module -Name Pester -RequiredVersion $engine -Global -ErrorAction Stop
    # Same flags as the pin block in .github/workflows/pester.yml: the modules the suite mocks or imports
    # by name are loaded at their pins, in the order given, before any test file runs.
    foreach ($pin in $pins) {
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
    # -PesterModule stands in for the Pester modules loaded in the session (Get-Module -Name Pester), which is what
    # the worker records after its run; a test passes its own to make the receipt predictable.
    param([Parameter(Mandatory)]$Job, [Parameter(Mandatory)]$Run, [AllowNull()][AllowEmptyCollection()][object[]]$PesterModule = $null)
    if ($null -eq $PesterModule) { $PesterModule = @(Get-Module -Name Pester) }
    $duration = Get-OptionalProperty -Object $Run -Name 'Duration' -Default $null
    $result = [ordered]@{
        Shard = [int]$Job.Shard
        # The receipt: the version the job asked for, the version Pester's run object says ran Invoke-Pester (the
        # module that executed it), every Pester module loaded once the run was over, and the PowerShell it ran on.
        PesterRequested = [string](Get-OptionalProperty -Object $Job -Name 'PesterVersion' -Default '')
        Pester = [string](Get-OptionalProperty -Object $Run -Name 'Version' -Default '')
        PesterModules = @($PesterModule | Where-Object { $null -ne $_ } | ForEach-Object { [ordered]@{ Version = [string]$_.Version; Path = [string]$_.ModuleBase } })
        PowerShell = [string](Get-OptionalProperty -Object $Run -Name 'PSVersion' -Default '')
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
    ConvertTo-PinList, ConvertTo-PesterVersion, Get-PesterHostRequirement, Assert-PesterEngine, Initialize-PesterRegistryKey, Get-SuiteSourceReceipt, Format-SuiteReceipt,
    Assert-SuiteRequest, Clear-SuiteOutput, Get-SuitePlanDocument, Get-SuiteResultDocument, Format-SuiteSummary,
    Get-SuiteSlice, Read-SuiteSliceResult, Get-SuiteMerge, Format-SuiteMergeSummary, Get-SuiteMergeDocument,
    Get-MeasuredDuration, Format-SuiteTiming, Save-SuiteTiming,
    Close-SuiteShard, Wait-SuiteShard,
    ConvertTo-ContainerEntry, Get-ShardFailureLine, Import-ShardModule, Get-ShardConfiguration, Write-ShardResult
