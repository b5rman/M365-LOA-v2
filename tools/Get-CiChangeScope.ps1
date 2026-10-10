#Requires -Version 7.0
<#
.SYNOPSIS
    Says whether a CI run may end green without testing: only Markdown changed AND the previous head's run of this job passed.
.DESCRIPTION
    The first step after checkout in .github/workflows/pester.yml and script-analysis.yml. It writes
    docs_only=true to the step output only when BOTH of these hold, and docs_only=false otherwise:

      1. every file THIS event changed ends in .md (any letter case); and
      2. the check run of the SAME job on the previous head commit concluded 'success'.

    Every later step of the job runs unless the output is exactly 'true', so a missing or empty output
    also runs the job in full.

    What THIS event changed, and which commit is the previous head:
      pull_request, action synchronize   changed: the files that differ between the pull request's head
                                         before the push (github.event.before) and after it
                                         (github.event.after); previous head: github.event.before
      push                               changed: the files that differ between github.event.before and
                                         github.sha; previous head: github.event.before
    Any other event or action -- a pull request that is opened or reopened, a manual run -- is tested in
    full, so the first run of every pull request is a real one.

    The second condition is read from the GitHub REST API with GITHUB_TOKEN (the token needs
    'checks: read'): GET /repos/{owner}/{repo}/commits/{sha}/check-runs?check_name=<job name>. A job's
    check run is named after the job, which is the job id here (neither workflow sets a name:). The call
    is made only when every changed file is Markdown, so a code change never depends on the API. GitHub
    attaches the check runs of a pull_request workflow to the pull request's head commit, not to the merge
    commit (that is how it shows a pull request's checks, but GitHub's documentation does not say so in so
    many words), and that head commit is what github.event.before names on a synchronize; if that were not
    so, the lookup would find no check run and the job would simply always run in full.

    Unknown never skips. docs_only=false is what each of these produces, with the reason printed: an
    all-zero before (the first push of a branch); a commit this clone does not have (the old head after a
    force-push, or any commit in a shallow clone); a value that is not a lower-case commit id; a git
    failure; an empty list of files; no token; an API error; no check run of that name from GitHub
    Actions; a check run that is not completed with the conclusion 'success' (failure, cancelled,
    skipped, neutral, timed out, still running, no conclusion yet); several check runs of which any is
    not a success; an answer that lists fewer check runs than it counts. The script catches everything,
    always writes the output and always exits 0: a failure to decide must not turn into a failed job,
    only into a full run.

    A previous run that was itself a skip concluded 'success' too (its steps were skipped, the job was
    not), so a chain of Markdown-only pushes keeps skipping. That is acceptable only because the first
    link of every chain was a real run that passed: a skip needs a success behind it, a pull request's
    first run and every run after a code change are real, and a failed, cancelled or never-run link
    breaks the chain and makes the next run real again.

    The trade-off that remains, accepted: a skipped run does not re-test the pull request against a
    master that has moved since the previous run. The push to master after a merge does: every master
    push has its own run, which nothing cancels (the concurrency group of a master push is its run id),
    and that run is itself skipped only when the merged change touched Markdown only and the previous
    master commit passed.
.PARAMETER EventName
    github.event_name.
.PARAMETER Action
    github.event.action (pull_request events only).
.PARAMETER Before
    github.event.before.
.PARAMETER After
    github.event.after (pull_request synchronize only).
.PARAMETER Sha
    github.sha (push only).
.PARAMETER RepositoryRoot
    The clone to ask. Defaults to the current directory.
.PARAMETER OutputFile
    The file the step output is appended to. Defaults to $env:GITHUB_OUTPUT; nothing is written when
    it is empty.
.PARAMETER GitHubRepository
    owner/name of the repository on GitHub. Defaults to $env:GITHUB_REPOSITORY.
.PARAMETER JobName
    The name of the job whose previous run is looked up. Defaults to $env:GITHUB_JOB, the job id.
.PARAMETER Token
    The token the API is called with. Defaults to $env:GITHUB_TOKEN; without one the job runs in full.
.PARAMETER ApiUrl
    The API base URL. Defaults to $env:GITHUB_API_URL, else https://api.github.com. The token is sent
    only to an https URL (or to a loopback address, for tests).
.PARAMETER GitRunner
    Test seam. A scriptblock { param($Root, $Argument) } that stands in for git and returns an object
    with ExitCode, Output and Error.
.PARAMETER CheckRunReader
    Test seam. A scriptblock { param($GitHubRepository, $Sha, $JobName, $Token, $ApiUrl) } that stands in
    for the API call and returns the answer (an object with total_count and check_runs), or throws.
.PARAMETER PassThru
    Return the verdict (DocsOnly, Reason, Files) as an object.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][AllowEmptyString()][string]$EventName,
    [string]$Action = '',
    [string]$Before = '',
    [string]$After = '',
    [string]$Sha = '',
    [string]$RepositoryRoot = (Get-Location -PSProvider FileSystem).ProviderPath,
    [string]$OutputFile = $env:GITHUB_OUTPUT,
    [string]$GitHubRepository = $env:GITHUB_REPOSITORY,
    [string]$JobName = $env:GITHUB_JOB,
    [string]$Token = $env:GITHUB_TOKEN,
    [string]$ApiUrl = $env:GITHUB_API_URL,
    [scriptblock]$GitRunner,
    [scriptblock]$CheckRunReader,
    [switch]$PassThru
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$script:GitTimeoutMilliseconds = 60000
$script:ApiTimeoutSeconds = 30
$script:MaxListedFiles = 20
$utf8NoBom = [System.Text.UTF8Encoding]::new($false)
$script:GitRunner = $GitRunner

function Invoke-Git {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string[]]$Argument)
    if ($null -ne $script:GitRunner) { return (& $script:GitRunner $Repository $Argument) }
    $start = [System.Diagnostics.ProcessStartInfo]::new()
    $start.FileName = (Get-Command git -ErrorAction Stop).Source
    $start.UseShellExecute = $false
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    $start.StandardOutputEncoding = [System.Text.Encoding]::UTF8
    $start.StandardErrorEncoding = [System.Text.Encoding]::UTF8
    foreach ($item in (@('-C', $Repository, '-c', 'core.quotepath=false') + $Argument)) { [void]$start.ArgumentList.Add($item) }
    $process = [System.Diagnostics.Process]::new()
    $process.StartInfo = $start
    [void]$process.Start()
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit($script:GitTimeoutMilliseconds)) {
        $process.Kill($true)
        $process.WaitForExit()
        throw "git $($Argument[0]) timed out"
    }
    return [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdoutTask.GetAwaiter().GetResult(); Error = $stderrTask.GetAwaiter().GetResult() }
}

function Get-CommitRange {
    # Returns the two commit ids to compare, or the reason this event is not compared.
    param(
        [AllowEmptyString()][string]$EventName, [AllowEmptyString()][string]$Action,
        [AllowEmptyString()][string]$Before, [AllowEmptyString()][string]$After, [AllowEmptyString()][string]$Sha
    )
    $isPush = $EventName -eq 'push'
    $isUpdate = $EventName -eq 'pull_request' -and $Action -eq 'synchronize'
    if (-not $isPush -and -not $isUpdate) {
        $what = if ($Action) { "'$EventName' ($Action)" } else { "'$EventName'" }
        return [pscustomobject]@{ Base = ''; Head = ''; Why = "event $what is always tested in full" }
    }
    $head = if ($isPush) { $Sha } else { $After }
    foreach ($id in @($Before, $head)) {
        if ($id -cnotmatch '^[0-9a-f]{40}([0-9a-f]{24})?$') {
            return [pscustomobject]@{ Base = ''; Head = ''; Why = "'$id' is not a commit id" }
        }
    }
    if ($Before -cmatch '^0+$') {
        return [pscustomobject]@{ Base = ''; Head = ''; Why = 'the before commit is all zeros (the first push of a branch)' }
    }
    return [pscustomobject]@{ Base = $Before; Head = $head; Why = '' }
}

function Get-ChangedFile {
    param([Parameter(Mandatory)][string]$Repository, [Parameter(Mandatory)][string]$Base, [Parameter(Mandatory)][string]$Head)
    foreach ($commit in @($Base, $Head)) {
        if ((Invoke-Git -Repository $Repository -Argument @('cat-file', '-e', "$commit^{commit}")).ExitCode -ne 0) {
            throw "commit $commit is not in this clone"
        }
    }
    # --no-renames lists a rename as the deletion of the old path and the addition of the new one, so
    # a .ps1 renamed to .md still shows its .ps1; -z keeps unusual file names intact.
    $diff = Invoke-Git -Repository $Repository -Argument @('diff', '--name-only', '--no-renames', '-z', $Base, $Head, '--')
    if ($diff.ExitCode -ne 0) { throw "git diff exited with $($diff.ExitCode): $($diff.Error.Trim())" }
    return @($diff.Output.Split([char]0, [System.StringSplitOptions]::RemoveEmptyEntries))
}

function Get-Field {
    param($Object, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Object) { return $null }
    $property = $Object.PSObject.Properties[$Name]
    if ($null -eq $property) { return $null }
    return $property.Value
}

function Invoke-CheckRunLookup {
    # The real API call. Throws on anything but a good answer.
    param([string]$GitHubRepository, [string]$Sha, [string]$JobName, [string]$Token, [string]$ApiUrl)
    $base = [System.Uri]::new($ApiUrl.TrimEnd('/'))
    if ($base.Scheme -ne 'https' -and -not ($base.Scheme -eq 'http' -and $base.IsLoopback)) {
        throw "the API URL '$ApiUrl' is not https, so the token is not sent"
    }
    $uri = "$($base.AbsoluteUri.TrimEnd('/'))/repos/$GitHubRepository/commits/$Sha/check-runs?check_name=$([System.Uri]::EscapeDataString($JobName))&per_page=100"
    $headers = @{ Authorization = "Bearer $Token"; Accept = 'application/vnd.github+json'; 'X-GitHub-Api-Version' = '2022-11-28' }
    return (Invoke-RestMethod -Method Get -Uri $uri -Headers $headers -UserAgent 'loa-ci-change-scope' -TimeoutSec $script:ApiTimeoutSeconds -ErrorAction Stop)
}

function Get-PreviousRunState {
    # Did the previous head's run of this job succeed? Anything short of a clear yes is a no, with the reason.
    param([string]$Sha, [string]$GitHubRepository, [string]$JobName, [string]$Token, [string]$ApiUrl)
    $short = $Sha.Substring(0, 8)
    if ([string]::IsNullOrWhiteSpace($Token)) { return [pscustomobject]@{ Succeeded = $false; Why = 'there is no token to read the previous run with' } }
    if ($GitHubRepository -notmatch '^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$') { return [pscustomobject]@{ Succeeded = $false; Why = "'$GitHubRepository' is not an owner/name repository" } }
    if ([string]::IsNullOrWhiteSpace($JobName)) { return [pscustomobject]@{ Succeeded = $false; Why = 'there is no job name to look the previous run up by' } }
    try {
        $response = & $script:CheckRunReader $GitHubRepository $Sha $JobName $Token $ApiUrl
        # The property itself, not Get-Field: an empty list unrolls to nothing on its way out of a function
        # and would read as no list at all, which is a different (and less exact) reason than none found.
        $runsProperty = if ($null -eq $response) { $null } else { $response.PSObject.Properties['check_runs'] }
        if ($null -eq $runsProperty -or $null -eq $runsProperty.Value) { return [pscustomobject]@{ Succeeded = $false; Why = "the answer about $short has no check_runs list" } }
        $listed = @($runsProperty.Value | Where-Object { $null -ne $_ })
        $total = Get-Field -Object $response -Name 'total_count'
        if ($null -ne $total -and [int]$total -gt $listed.Count) { return [pscustomobject]@{ Succeeded = $false; Why = "the answer about $short lists $($listed.Count) of $total check runs" } }
        $mine = @($listed | Where-Object { (Get-Field -Object $_ -Name 'name') -ceq $JobName -and (Get-Field -Object (Get-Field -Object $_ -Name 'app') -Name 'slug') -ceq 'github-actions' })
        if ($mine.Count -eq 0) { return [pscustomobject]@{ Succeeded = $false; Why = "there is no check run named '$JobName' from GitHub Actions on $short" } }
        foreach ($run in $mine) {
            $status = Get-Field -Object $run -Name 'status'
            $conclusion = Get-Field -Object $run -Name 'conclusion'
            if ($status -cne 'completed' -or $conclusion -cne 'success') {
                $shown = if ($null -eq $conclusion) { 'no conclusion yet' } else { [string]$conclusion }
                return [pscustomobject]@{ Succeeded = $false; Why = "the previous run of '$JobName' on $short is $status ($shown)" }
            }
        }
    } catch {
        return [pscustomobject]@{ Succeeded = $false; Why = "the previous run of '$JobName' on $short could not be read ($($_.Exception.Message))" }
    }
    return [pscustomobject]@{ Succeeded = $true; Why = "the previous run of '$JobName' on $short succeeded" }
}

function Get-Verdict {
    param(
        [AllowEmptyString()][string]$EventName, [AllowEmptyString()][string]$Action,
        [AllowEmptyString()][string]$Before, [AllowEmptyString()][string]$After, [AllowEmptyString()][string]$Sha,
        [Parameter(Mandatory)][string]$Repository,
        [string]$GitHubRepository, [string]$JobName, [string]$Token, [string]$ApiUrl
    )
    $range = Get-CommitRange -EventName $EventName -Action $Action -Before $Before -After $After -Sha $Sha
    if ($range.Why) { return [pscustomobject]@{ DocsOnly = $false; Reason = $range.Why; Files = @() } }
    $files = @(Get-ChangedFile -Repository $Repository -Base $range.Base -Head $range.Head)
    if ($files.Count -eq 0) {
        $between = "$($range.Base.Substring(0, 8)) and $($range.Head.Substring(0, 8))"
        return [pscustomobject]@{ DocsOnly = $false; Reason = "git lists no changed file between $between"; Files = @() }
    }
    $others = @($files | Where-Object { $_ -notmatch '\.md\z' })
    if ($others.Count -gt 0) {
        return [pscustomobject]@{ DocsOnly = $false; Reason = "$($others.Count) of $($files.Count) changed file(s) are not Markdown"; Files = $files }
    }
    # Only Markdown changed. The code is still only as good as the run that last tested it.
    $previous = Get-PreviousRunState -Sha $range.Base -GitHubRepository $GitHubRepository -JobName $JobName -Token $Token -ApiUrl $ApiUrl
    if (-not $previous.Succeeded) {
        return [pscustomobject]@{ DocsOnly = $false; Reason = "all $($files.Count) changed file(s) are Markdown, but $($previous.Why)"; Files = $files }
    }
    return [pscustomobject]@{ DocsOnly = $true; Reason = "all $($files.Count) changed file(s) are Markdown and $($previous.Why)"; Files = $files }
}

if ([string]::IsNullOrWhiteSpace($ApiUrl)) { $ApiUrl = 'https://api.github.com' }
$script:CheckRunReader = if ($null -ne $CheckRunReader) { $CheckRunReader } else { ${function:Invoke-CheckRunLookup} }

$verdict = [pscustomobject]@{ DocsOnly = $false; Reason = 'not decided'; Files = @() }
try {
    $verdict = Get-Verdict -EventName $EventName -Action $Action -Before $Before -After $After -Sha $Sha -Repository $RepositoryRoot `
        -GitHubRepository $GitHubRepository -JobName $JobName -Token $Token -ApiUrl $ApiUrl
} catch {
    $verdict = [pscustomobject]@{ DocsOnly = $false; Reason = "could not decide ($($_.Exception.Message))"; Files = @() }
}

$value = if ($verdict.DocsOnly) { 'true' } else { 'false' }
if ($OutputFile) {
    try { [System.IO.File]::AppendAllText($OutputFile, "docs_only=$value`n", $utf8NoBom) }
    catch { Write-Host "Could not write the step output ($($_.Exception.Message)); the job runs in full." }
}
if ($verdict.DocsOnly) {
    Write-Host "::notice title=Tests skipped::Documentation-only change: $($verdict.Reason), so the checks of this run are skipped."
} else {
    Write-Host "Not a documentation-only change: $($verdict.Reason). The job runs in full."
}
$listed = @($verdict.Files | Select-Object -First $script:MaxListedFiles)
foreach ($file in $listed) { Write-Host "  $file" }
if ($verdict.Files.Count -gt $listed.Count) { Write-Host "  ... and $($verdict.Files.Count - $listed.Count) more" }
if ($PassThru) { $verdict }
exit 0
