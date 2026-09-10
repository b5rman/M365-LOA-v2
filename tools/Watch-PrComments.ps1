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
    [ValidateRange(1, 90)][int]$LookbackDays = 14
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
Write-Host "Watching $Repo for PR comments without '$SelfMarker' (from $since, every ${IntervalSeconds}s)"

while ($true) {
    $pollStart = [DateTime]::UtcNow.ToString('yyyy-MM-ddTHH:mm:ssZ')
    try {
        # STATE-AGNOSTIC BY DESIGN. An earlier version listed only OPEN pull requests and went
        # permanently silent the moment a thread was merged -- which is exactly when a
        # counterpart is most likely to reply about what landed. Watch anything touched
        # recently instead, whatever its state.
        #
        # AND ONLY THE ONES THAT MOVED. A pull request whose updatedAt has not advanced since the
        # last sweep cannot have gained a comment, so fetching its comment list is a wasted call.
        # This matters: the lookback window here holds 50 pull requests, so polling every one of
        # them each minute cost 51 requests a poll -- roughly 3,060 an hour against GitHub's
        # 5,000/hour authenticated limit, 61% of the budget burned permanently and contending
        # with this session's own gh calls. Filtering on updatedAt makes the steady state ONE
        # request per poll, with extra calls only when something actually changed.
        $cutoff = [DateTime]::UtcNow.AddDays(-$LookbackDays).ToString('yyyy-MM-ddTHH:mm:ssZ')
        $open = @(gh pr list --repo $Repo --state all --limit 50 --json number,updatedAt --jq "[.[] | select(.updatedAt > \"$cutoff\" and .updatedAt > \"$since\") | .number] | .[]" 2>$null)
    } catch {
        $open = @()
    }

    foreach ($pr in $open) {
        if ([string]::IsNullOrWhiteSpace($pr)) { continue }
        try {
            # `since` filters server-side on updated_at, so an edited older comment also
            # surfaces -- deliberate: an edit to a reply is still something to read.
            $raw = gh api "repos/$Repo/issues/$pr/comments?since=$since" 2>$null
            if ([string]::IsNullOrWhiteSpace($raw)) { continue }
            $comments = @($raw | ConvertFrom-Json)
        } catch {
            # One failed request must never kill the watch.
            continue
        }

        foreach ($c in $comments) {
            $body = [string]$c.body
            if ($body -like "*$SelfMarker*") { continue }   # our own; -like so the marker needs no regex escaping
            $author = if ($c.user -and $c.user.login) { $c.user.login } else { 'unknown' }
            $snippet = ($body -replace '\s+', ' ').Trim()
            if ($snippet.Length -gt 160) { $snippet = $snippet.Substring(0, 160) + '...' }
            Write-Host "PR #$pr  new comment by $author  $($c.html_url)"
            Write-Host "    $snippet"
        }
    }

    # Advance only after a successful sweep of the poll, and to the time the poll STARTED --
    # a comment posted while the loop was mid-request must not fall through the gap.
    $since = $pollStart
    Start-Sleep -Seconds $IntervalSeconds
}
