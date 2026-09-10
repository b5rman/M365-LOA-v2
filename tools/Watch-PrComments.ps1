<#
.SYNOPSIS
    Emits one line per NEW pull-request comment that this agent did not write, so a local
    agent session can be woken when its counterpart replies on a PR thread.

.DESCRIPTION
    Two agent sessions work this repository -- a Claude session and a Codex session -- and both
    post through the same `gh` OAuth login, so every comment is authored by the repository owner.
    GitHub therefore generates NO notification for either of us: verified 2026-09-10, four review
    comments posted that day produced zero entries in `gh api notifications`, whose newest item
    was four days old. GitHub does not notify an account about its own actions.

    Until each session has its own machine account (GitHub's Terms permit exactly one free
    machine account alongside a personal one), polling the comment list is the only channel a
    LOCAL process has: Actions is disabled on this repository, and webhooks would need a public
    endpoint plus a shared secret. The github.com web UI polls for the same reason.

    THE FILTER IS DELIBERATELY NEGATIVE. It emits any comment that does not carry -SelfMarker,
    rather than only those carrying the counterpart's marker. Each session controls its own
    marker, so "not mine" reliably means "someone else wrote this" -- and the watcher still fires
    if the counterpart forgets to mark a comment. Marker-positive filtering would fail silent,
    which is the worse direction for a channel whose whole purpose is not missing a reply.

.PARAMETER SelfMarker
    The HTML comment this session puts at the top of every PR comment it writes. Comments
    containing it are this session's own and are never emitted. HTML comments are invisible in
    the rendered thread.

.PARAMETER Repo
    owner/name. Defaults to the repository of the current working directory.

.PARAMETER IntervalSeconds
    Poll interval. 60 is comfortable against GitHub's rate limit: this makes one call to list
    open PRs plus one per open PR, each poll.

.EXAMPLE
    # The Claude session:
    pwsh -File tools/Watch-PrComments.ps1 -SelfMarker '<!-- claude-review -->'

.EXAMPLE
    # The Codex session:
    pwsh -File tools/Watch-PrComments.ps1 -SelfMarker '<!-- codex -->'
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string]$SelfMarker,
    [string]$Repo,
    [ValidateRange(15, 3600)][int]$IntervalSeconds = 60,

    # How far back a pull request stays live enough to carry a reply worth reading.
    [ValidateRange(1, 90)][int]$LookbackDays = 14,

    # Seconds of overlap re-covered on each advance, against the strict second-precision
    # `updated_at > since` boundary. Duplicates are suppressed by comment id.
    [ValidateRange(0, 300)][int]$OverlapSeconds = 5
)

$ErrorActionPreference = 'Continue'

if (-not $Repo) {
    # A failure here is fatal on purpose: watching the wrong repository, or silently watching
    # nothing, is worse than refusing to start.
    $Repo = (gh repo view --json nameWithOwner -q .nameWithOwner 2>$null)
    if ([string]::IsNullOrWhiteSpace($Repo)) { throw 'Could not resolve the repository. Pass -Repo owner/name.' }
}

# Start from now: everything already in the threads has been read. ISO-8601 UTC is what the
# GitHub `since` parameter expects.
$since = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')

# Comment versions already reported, keyed id@updated_at. The watermark is deliberately rewound a
# few seconds each sweep (see below), so the same comment can be fetched twice; this makes the
# overlap invisible WITHOUT hiding an edit, which gets a new key. Bounded so a long-lived watch
# cannot grow without limit -- 2000 entries is far more than any overlap needs.
$seen = [System.Collections.Generic.HashSet[string]]::new()
Write-Host "Watching $Repo for PR comments without '$SelfMarker' (from $since, every ${IntervalSeconds}s)"

while ($true) {
    $pollStart = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    $sweepOk = $true

    # BUILD THE JQ FILTER AS A VARIABLE, NEVER INLINE. PowerShell's escape character is the
    # BACKTICK; a backslash-quote inside a double-quoted string is a literal backslash followed
    # by a quote, and gh then rejects the mangled argument with "unknown argument ... please
    # quote all values that have spaces" and exits 1. That failure was previously hidden by
    # `2>$null` with no exit-code check, so the watcher printed its banner and silently polled
    # nothing for its entire life -- indistinguishable from "no new comments". Verified against
    # the live API: the inline form exits 1 with 0 results, this form exits 0 with 6.
    $cutoff = [DateTime]::UtcNow.AddDays(-$LookbackDays).ToString('yyyy-MM-ddTHH:mm:ssZ')
    $prFilter = "[.[] | select(.updatedAt > `"$cutoff`" and .updatedAt > `"$since`") | .number] | .[]"

    # STATE-AGNOSTIC, AND ONLY WHAT MOVED. An early version listed only OPEN pull requests and
    # would have gone permanently silent the moment a thread merged -- exactly when a counterpart
    # replies about what landed. Filtering on updatedAt as well keeps the steady state at ONE
    # request per poll: the lookback window holds ~50 pull requests, and fetching every comment
    # list each minute cost 51 requests a poll, ~3,060/hour against a 5,000/hour limit.
    $prs = @()
    $prOut = gh pr list --repo $Repo --state all --limit 50 --json number,updatedAt --jq $prFilter 2>&1
    if ($LASTEXITCODE -ne 0) {
        # LOUD, NOT SWALLOWED. A silent poller is worse than no poller: it looks healthy.
        Write-Host "WATCHER ERROR: listing pull requests failed (exit $LASTEXITCODE): $($prOut | Select-Object -First 1)"
        $sweepOk = $false
    } else {
        $prs = @($prOut | Where-Object { $_ -match '^\d+$' })
    }

    foreach ($pr in $prs) {
        # `since` filters server-side on updated_at, so an edited older comment also surfaces --
        # deliberate: an edit to a reply is still something to read.
        $raw = gh api "repos/$Repo/issues/$pr/comments?since=$since" 2>&1
        if ($LASTEXITCODE -ne 0) {
            Write-Host "WATCHER ERROR: comments for PR #$pr failed (exit $LASTEXITCODE): $($raw | Select-Object -First 1)"
            $sweepOk = $false
            continue
        }
        try { $comments = @($raw | ConvertFrom-Json) } catch { $sweepOk = $false; continue }

        foreach ($c in $comments) {
            $body = [string]$c.body
            # MATCH THE MARKER ON THE FIRST LINE ONLY, never the whole body. The convention puts
            # it on line one, and a whole-body match suppresses any comment that merely QUOTES the
            # other session's marker -- which happens constantly when the two sessions discuss this
            # very convention. That is not hypothetical: the first live test reply quoted
            # "<!-- codex -->" inside a code example, and the counterpart watcher silently
            # swallowed it as its own. An unmarked comment must still be delivered.
            $firstLine = (($body -split "`n") | Select-Object -First 1)
            if ($firstLine -like "*$SelfMarker*") { continue }   # our own; -like so the marker needs no regex escaping

            # SUPPRESS BY ID *PLUS VERSION*, never by id alone. The overlap above re-presents
            # comments already reported, and an id-only key would silence them correctly -- but it
            # would also silence an EDIT forever, contradicting this file's own contract that an
            # edited reply is still something to read (the server filters on updated_at precisely
            # so edits resurface). Keying on updated_at as well means an unchanged comment seen
            # twice is suppressed, while a changed one is delivered exactly once per version.
            if (-not $seen.Add("$($c.id)@$($c.updated_at)")) { continue }
            $author = if ($c.user -and $c.user.login) { $c.user.login } else { 'unknown' }
            $snippet = ($body -replace '\s+', ' ').Trim()
            if ($snippet.Length -gt 160) { $snippet = $snippet.Substring(0, 160) + '...' }
            Write-Host "PR #$pr  new comment by $author  $($c.html_url)"
            Write-Host "    $snippet"
        }
    }

    # ADVANCE ONLY ON A CLEAN SWEEP, and only to the time the poll STARTED. Advancing after a
    # failed sweep would skip the window that failed and lose those comments permanently; a
    # repeated line on the next poll is the far cheaper error.
    if ($sweepOk) {
        # REWIND THE WATERMARK BY A SMALL OVERLAP. GitHub timestamps have second precision and the
        # server filter is strict (`updated_at > since`), so a comment created in the very second a
        # poll starts would be excluded by this sweep and then skipped forever once the watermark
        # advanced past it. Re-covering a few seconds costs one duplicate fetch; the id set above
        # keeps it invisible. A missed comment has no such cheap recovery.
        $since = [DateTime]::Parse($pollStart, [Globalization.CultureInfo]::InvariantCulture,
                    [Globalization.DateTimeStyles]::AdjustToUniversal -bor
                    [Globalization.DateTimeStyles]::AssumeUniversal
                 ).AddSeconds(-$OverlapSeconds).ToString('yyyy-MM-ddTHH:mm:ssZ')
        if ($seen.Count -gt 2000) { $seen.Clear() }
    }
    Start-Sleep -Seconds $IntervalSeconds
}
