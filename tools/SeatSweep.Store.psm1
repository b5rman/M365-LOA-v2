# SeatSweep.Store.psm1 -- what CI may reuse of an earlier seat sweep, and where it is kept (tools/SeatSweep.Ci.ps1).
#
# A sweep's conclusion depends on the files it reads and on nothing else, so two keys are built from the git blob ids of
# those files. WHICH files is read from the paths list of .github/workflows/seat-sweep.yml in the candidate commit: one
# list, which tests/CiChangeScope.Tests.ps1 already holds complete.
#   verdict key -- the swept files of BOTH trees plus the sweep's own code (the candidate's copy, which runs both sides).
#   run key     -- the swept files of ONE tree plus the sweep's own code plus the UTC date. The date is there because a
#                  seat's dates are written relative to the day of the run and some card texts print them, so results
#                  of two days are not comparable rec by rec.
# A run also records a hash of EVERY module of its tree, the ones the worker never loads included, and the comparison
# softens a failure to a warning when a module differs between the sides. So the run key holds every module, and the
# verdict key names the modules that differ.
# Unknown never reuses: a git failure, an unreadable list or a list that matches no file throws.

Set-StrictMode -Version Latest

$script:WorkflowPath = '.github/workflows/seat-sweep.yml'
# A sweep reads the trees' own copy of these; everything else on the list is the sweep's own code, read from the candidate.
$script:TreePrefixes = @('scenarios/', 'modules/', 'data/')
$script:MetaName = 'meta.json'
# The modules a run records, as tools/SeatSweep.Worker.ps1 lists them.
$script:RecordedModulePattern = '^modules/[^/]+\.psm1$'
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)

function ConvertTo-SweepHash {
    param([Parameter(Mandatory)][AllowEmptyString()][string[]]$Part)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Part -join "`n")
    return [System.Convert]::ToHexString([System.Security.Cryptography.SHA256]::HashData($bytes)).ToLowerInvariant()
}

function Invoke-SweepGit {
    param([Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string[]]$Argument)
    $lines = @(& git -C $RepositoryRoot -c core.quotepath=false @Argument)
    if ($LASTEXITCODE -ne 0) { throw "git $($Argument[0]) failed (exit $LASTEXITCODE) in $RepositoryRoot" }
    return , $lines
}

function Get-SeatSweepInputPattern {
    # The paths list of the workflow as two lists of regexes: what is read from a swept tree, and the sweep's own code.
    param([Parameter(Mandatory)][string]$WorkflowText)
    $entries = [System.Collections.Generic.List[string]]::new()
    $inList = $false
    foreach ($line in ($WorkflowText -split "`r?`n")) {
        if ($line -match '^\s+paths:\s*$') { $inList = $true; continue }
        if (-not $inList -or $line -match '^\s*#') { continue }
        if ($line -match "^\s+-\s+'([^']+)'\s*$") { $entries.Add($Matches[1]); continue }
        break
    }
    $tree = [System.Collections.Generic.List[string]]::new()
    $tool = [System.Collections.Generic.List[string]]::new()
    foreach ($entry in $entries) {
        $pattern = '^' + [regex]::Escape($entry).Replace('\*\*', '.*').Replace('\*', '[^/]*') + '$'
        $isTree = @($script:TreePrefixes | Where-Object { $entry.StartsWith($_, [System.StringComparison]::Ordinal) }).Count -gt 0
        if ($isTree) { $tree.Add($pattern) } else { $tool.Add($pattern) }
    }
    if ($tree.Count -eq 0 -or $tool.Count -eq 0) { throw "The paths list of $($script:WorkflowPath) names $($tree.Count) swept and $($tool.Count) sweep-code path(s); both are needed" }
    return [pscustomobject]@{ Tree = $tree.ToArray(); Tool = $tool.ToArray() }
}

function Get-SeatSweepFileLine {
    # Mode, blob id and path of every file of the commit that a pattern matches.
    param([Parameter(Mandatory)][string]$RepositoryRoot, [Parameter(Mandatory)][string]$Commit, [Parameter(Mandatory)][string[]]$Pattern)
    $listing = Invoke-SweepGit -RepositoryRoot $RepositoryRoot -Argument @('ls-tree', '-r', '--full-tree', $Commit)
    $matched = @(foreach ($line in $listing) {
            $path = $line.Substring($line.IndexOf("`t") + 1)
            foreach ($p in $Pattern) { if ($path -cmatch $p) { $line; break } }
        })
    if ($matched.Count -eq 0) { throw "No file of commit $Commit matches the sweep's paths; refusing to compare nothing" }
    return , $matched
}

function Get-SeatSweepKey {
    param(
        [Parameter(Mandatory)][string]$RepositoryRoot,
        [Parameter(Mandatory)][string]$Baseline,
        [Parameter(Mandatory)][string]$Candidate,
        [Parameter(Mandatory)][string]$Date,
        [string]$Engine = [string]$PSVersionTable.PSVersion
    )
    $workflow = Invoke-SweepGit -RepositoryRoot $RepositoryRoot -Argument @('show', "${Candidate}:$($script:WorkflowPath)")
    $pattern = Get-SeatSweepInputPattern -WorkflowText ($workflow -join "`n")
    $lines = { param($Commit, $Of) Get-SeatSweepFileLine -RepositoryRoot $RepositoryRoot -Commit $Commit -Pattern $Of }
    $tool = ConvertTo-SweepHash -Part (& $lines $Candidate $pattern.Tool)
    $base = ConvertTo-SweepHash -Part (& $lines $Baseline $pattern.Tree)
    $head = ConvertTo-SweepHash -Part (& $lines $Candidate $pattern.Tree)
    $baseModules = @(& $lines $Baseline $script:RecordedModulePattern)
    $headModules = @(& $lines $Candidate $script:RecordedModulePattern)
    # The paths whose line is on one side only: changed, added or removed modules.
    $differing = @(Compare-Object -ReferenceObject $baseModules -DifferenceObject $headModules -CaseSensitive |
            ForEach-Object { $_.InputObject.Substring($_.InputObject.IndexOf("`t") + 1) } | Sort-Object -Unique)
    return [pscustomobject]@{
        Verdict      = ConvertTo-SweepHash -Part (@('verdict', $Engine, $tool, $base, $head) + $differing)
        BaselineRun  = ConvertTo-SweepHash -Part @('run', $Engine, $tool, $base, (ConvertTo-SweepHash -Part $baseModules), $Date)
        CandidateRun = ConvertTo-SweepHash -Part @('run', $Engine, $tool, $head, (ConvertTo-SweepHash -Part $headModules), $Date)
    }
}

function Save-SeatSweepEntry {
    # Written beside its place and moved there whole, so a job cancelled half way leaves no entry that reads as one.
    param(
        [Parameter(Mandatory)][string]$StoreDirectory,
        [Parameter(Mandatory)][ValidateSet('verdicts', 'runs')][string]$Kind,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][hashtable]$File,
        [hashtable]$Meta = @{}
    )
    $parent = Join-Path $StoreDirectory $Kind
    $target = Join-Path $parent $Key
    $staging = Join-Path $parent ".tmp-$([guid]::NewGuid().ToString('N'))"
    New-Item -ItemType Directory -Path $staging -Force | Out-Null
    foreach ($name in $File.Keys) { Copy-Item -LiteralPath $File[$name] -Destination (Join-Path $staging $name) }
    $record = @{} + $Meta
    $record['savedUtc'] = [datetime]::UtcNow.ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
    $record['files'] = @($File.Keys)
    [System.IO.File]::WriteAllText((Join-Path $staging $script:MetaName), ($record | ConvertTo-Json), $utf8NoBom)
    if (Test-Path -LiteralPath $target) { Remove-Item -LiteralPath $target -Recurse -Force }
    Move-Item -LiteralPath $staging -Destination $target
}

function Find-SeatSweepEntry {
    # The entry's directory and record, or nothing: missing, incomplete, unreadable and too old all read as nothing.
    param(
        [Parameter(Mandatory)][string]$StoreDirectory,
        [Parameter(Mandatory)][ValidateSet('verdicts', 'runs')][string]$Kind,
        [Parameter(Mandatory)][string]$Key,
        [Parameter(Mandatory)][double]$MaxAgeDays
    )
    $directory = Join-Path (Join-Path $StoreDirectory $Kind) $Key
    $metaPath = Join-Path $directory $script:MetaName
    if (-not (Test-Path -LiteralPath $metaPath)) { return $null }
    try {
        $meta = [System.IO.File]::ReadAllText($metaPath, $utf8NoBom) | ConvertFrom-Json
        # ConvertFrom-Json gives a DateTime for an ISO stamp; the cast also reads it where it stays text.
        $saved = ([datetime]$meta.savedUtc).ToUniversalTime()
        $missing = @($meta.files | Where-Object { -not (Test-Path -LiteralPath (Join-Path $directory $_)) })
    } catch {
        Write-Warning "Ignoring the unreadable sweep entry $directory ($($_.Exception.Message))"
        return $null
    }
    if ($missing.Count -gt 0) { return $null }
    if (([datetime]::UtcNow - $saved).TotalDays -gt $MaxAgeDays) { return $null }
    return [pscustomobject]@{ Directory = $directory; Meta = $meta }
}

function Clear-SeatSweepStore {
    # Runs are large (several hundred MB each on the whole grid), so only the newest few stay; verdicts are small and age out.
    param([Parameter(Mandatory)][string]$StoreDirectory, [int]$KeepRuns = 6, [double]$KeepVerdictDays = 30)
    $byAge = {
        param($Kind)
        $path = Join-Path $StoreDirectory $Kind
        if (Test-Path -LiteralPath $path) { Get-ChildItem -LiteralPath $path -Directory -Force | Sort-Object LastWriteTimeUtc -Descending }
    }
    $runs = @(& $byAge 'runs')
    $verdicts = @(& $byAge 'verdicts')
    $stale = @()
    $stale += @($runs | Where-Object { $_.Name -notlike '.tmp-*' } | Select-Object -Skip $KeepRuns)
    $stale += @($verdicts | Where-Object { $_.Name -notlike '.tmp-*' -and ([datetime]::UtcNow - $_.LastWriteTimeUtc).TotalDays -gt $KeepVerdictDays })
    # A staging directory left by a job that was cancelled while it wrote.
    $stale += @(@($runs) + @($verdicts) | Where-Object { $_.Name -like '.tmp-*' -and ([datetime]::UtcNow - $_.LastWriteTimeUtc).TotalDays -gt 1 })
    foreach ($d in $stale) { Remove-Item -LiteralPath $d.FullName -Recurse -Force }
}

Export-ModuleMember -Function Get-SeatSweepInputPattern, Get-SeatSweepKey, Save-SeatSweepEntry, Find-SeatSweepEntry, Clear-SeatSweepStore
