#Requires -PSEdition Core
<#
.SYNOPSIS
    Standalone post-processor: renders the remediation plan dashboard
    (M365_RemediationPlan_<ts>.html) from a completed audit's CSVs.
    Separate deliverable from the assessment heatmap -- this is the
    proposal-conversation artifact (spec 2026-06-12-remediation-plan-design.md).
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path (Split-Path -Parent $PSScriptRoot) 'output'),
    [string]$ReportCsv,          # explicit user CSV; else newest M365_LicenseOptimization_*.csv in OutputFolder
    [string]$TenantName = '',    # optional display name; orchestrator passes it; else derived (see below)
    # DR-012 (D4): also write a second, fully share-safe M365_RemediationPlan_<ts>_DEMO.html
    # -- the plan is anonymized in PowerShell BEFORE serialization (see
    # ConvertTo-DemoAnonymizedPlan below), unlike the client-side ?demo=1 quick fix, whose
    # raw page source still carries the real data underneath.
    [switch]$DemoOutput,
    [ValidateSet('Legacy','Reviewed')][string]$AssessmentTextMode = 'Legacy',
    [hashtable]$ReportSnapshot
)

# PowerShell 7.7 or later only (README, Requirements). On .NET 11 a double converts to a decimal exactly, so a money figure
# that passes through a double reads differently below 7.7, and the suite runs on 7.7 alone. First, before anything runs.
if ($PSVersionTable.PSVersion -lt [version]'7.7') {
    throw "M365-RemediationPlan.ps1 needs PowerShell 7.7 or later, and this is PowerShell $($PSVersionTable.PSVersion). Install PowerShell 7.7 from Microsoft (https://learn.microsoft.com/powershell/scripting/install/installing-powershell-on-windows) and start the script with pwsh, not powershell.exe."
}

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ── HTML-escape helper (PS-side, for values interpolated into the HTML here-string) ──
# KEEP IN SYNC with ConvertTo-HtmlSafe in M365-Heatmap.ps1
function ConvertTo-HtmlSafe {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return '' }
    return ($Text -replace '&', '&amp;' -replace '<', '&lt;' -replace '>', '&gt;' -replace '"', '&quot;' -replace "'", '&#39;')
}

# ── Single-line JSON serializer ──────────────────────────────────────────────────
# KEEP IN SYNC with To-JsonString in M365-Heatmap.ps1
# NOTE: this copy deliberately uses -Depth 12, NOT the heatmap's -Depth 5.
# The remediation plan object nests Users[] inside Packages[] inside Phases[]
# (depth ~7 to leaf values). -Depth 5 would serialize inner hashtables as the
# literal string "System.Collections.Hashtable", silently breaking the Task-3
# user-detail modal. Do NOT reduce depth here to match the heatmap.
function To-JsonString([object]$obj) {
    $json = ConvertTo-Json -InputObject $obj -Depth 12 -Compress
    # HTML-harden the serialized JSON: a literal '</script>' inside a string value
    # (e.g. a malicious display name) would otherwise terminate the inline <script>
    # block before escHtml() ever runs. \uXXXX escapes are valid JSON, round-trip
    # losslessly through JSON.parse/ConvertFrom-Json, and JS source containing
    # 'const X = {...}' treats them identically. Goes beyond the heatmap's
    # To-JsonString on purpose (deliberate hardening, not drift).
    $bs = [string][char]92   # backslash, built from its char code so no editor/tooling
                             # ever collapses a literal backslash-u escape in this source
    return $json.Replace('&', $bs + 'u0026').Replace('<', $bs + 'u003c').Replace('>', $bs + 'u003e')
}

# ── Demo share-safe export (DR-012, decision D4) ────────────────────────────────
# The embedded JS ships a client-side ?demo=1 quick fix (DEMO_Anonymize / see the
# "Demo anonymization" section far below) that rewrites names on screen -- but the
# page's raw HTML source still carries the real names/UPNs/departments/assessment
# text underneath, so that view is explicitly NOT share-safe (opening it and using
# View Source, or reading the REMPLAN const, still exposes real data). This section
# is the SERVER-SIDE port of the same anonymization used only by -DemoOutput, which
# anonymizes the plan object BEFORE it is ever serialized into a page, so the
# resulting M365_RemediationPlan_<ts>_DEMO.html file's raw source never contains
# real identifiers or assessment prose at all.

# KEEP IN SYNC with DEMO_CHARACTER_NAMES in the embedded JS below (same pool, so a
# tenant that regenerates both a live view and a demo export sees the same style
# of fake identity). Not a hard requirement -- the two anonymization passes never
# run against the same data -- but keeping them aligned avoids confusion.
$script:DemoCharacterNames = @(
    'Tony Stark', 'Steve Rogers', 'Natasha Romanoff', 'Bruce Banner', 'Peter Parker',
    'Wanda Maximoff', 'Stephen Strange', 'Carol Danvers', 'Scott Lang', 'Hope Van Dyne',
    'Sam Wilson', 'Bucky Barnes', 'Clint Barton', 'Nick Fury', 'Maria Hill',
    'Pepper Potts', 'Happy Hogan', 'May Parker', 'Shuri Udaku', 'Okoye Milaje',
    'Peter Quill', 'Gamora Zen', 'Drax Destroyer', 'Rocket Raccoon', 'Groot Flora',
    'Nebula Luphomoid', 'Mantis Empath', 'Thor Odinson', 'Loki Laufeyson', 'Valkyrie Brunnhilde',
    'Heimdall Watcher', 'Jane Foster', 'Darcy Lewis', 'Erik Selvig', 'Matt Murdock',
    'Jessica Jones', 'Luke Cage', 'Danny Rand', 'Frank Castle', 'Wade Wilson'
)
# Generic department pool -- KEEP IN SYNC with DEMO_DEPT_NAMES in the embedded JS below.
$script:DemoDeptNames = @(
    'Operations', 'Finance', 'Marketing', 'Engineering', 'Sales', 'Support',
    'Human Resources', 'Legal', 'Product', 'IT', 'Procurement', 'Facilities'
)

function Get-Sha256Hex {
    # Deterministic, non-reversible tenant-name hash for the demo file's PROGRESS_KEY
    # (DR-012) -- the real tenant name must not appear anywhere in a file meant for
    # external sharing, not even inside a localStorage key literal.
    param([Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    $bytes = [System.Text.Encoding]::UTF8.GetBytes($Text)
    $hashBytes = [System.Security.Cryptography.SHA256]::HashData($bytes)
    return -join ($hashBytes | ForEach-Object { $_.ToString('x2') })
}

function Get-DemoAnonValue {
    # Deterministic first-encounter assignment from $Pool, keyed by $Key. Mirrors the
    # embedded JS DEMO_GetCharacterName()'s wrap-suffix rule (PR #76, cubic P2): once
    # $Pool cycles, a bare modulo would hand two DIFFERENT keys the identical
    # anonymized value -- for names that silently re-merges two real people into one
    # demo identity. Appending "<n+1>" once the pool has wrapped keeps every distinct
    # key mapped to a UNIQUE anonymized value, however many distinct keys there are.
    #
    # Real-data catch (2026-07-19): -Key was Mandatory [string] with no
    # AllowEmptyString, and PowerShell's Mandatory-parameter binder rejects an EMPTY
    # STRING argument outright ("Cannot bind argument to parameter 'Key' because it
    # is an empty string") -- distinct from its usual $null-only Mandatory check.
    # Real tenant data routinely has an empty Department (very common on shared/room
    # mailboxes) and occasionally an empty Display Name or UPN, so a live
    # -DemoOutput run crashed here. A blank/whitespace-only key now short-circuits
    # to '' without touching $Map/$Index: an empty field is already anonymous, so it
    # stays empty rather than acquiring a fake pool value it never had.
    param(
        [Parameter(Mandatory)][AllowEmptyString()][string]$Key,
        [Parameter(Mandatory)][string[]]$Pool,
        [Parameter(Mandatory)][hashtable]$Map,
        [Parameter(Mandatory)][ref]$Index
    )
    $Key = "$Key".Trim()
    if (-not $Key) { return '' }
    if (-not $Map.ContainsKey($Key)) {
        $base = $Pool[$Index.Value % $Pool.Count]
        $wrap = [math]::Floor($Index.Value / $Pool.Count)
        $Map[$Key] = if ($wrap -gt 0) { "$base $($wrap + 1)" } else { $base }
        $Index.Value = $Index.Value + 1
    }
    return $Map[$Key]
}

function Test-TenantPackage {
    # A tenant-level package lists LICENCES, not people: the synthetic unassigned-seat pool
    # (UNASSIGNED_POOL) and the Teams Rooms Pro-to-Basic package (TEAMS_ROOMS_BASIC) reuse the user
    # table as licence rows (UPN = part number). Their rows are not personal data and are never
    # anonymised. Twin of isTenantPkg() in the page script below -- change both together.
    param([Parameter(Mandatory)]$Package)
    $tags = @($Package.Tags)
    return (($tags -contains 'UNASSIGNED_POOL') -or ($tags -contains 'TEAMS_ROOMS_BASIC'))
}

function ConvertTo-DemoAnonymizedPlan {
    # Deep-anonymizes a RemediationEngine plan object for the share-safe -DemoOutput
    # export: rewrites every real user's Name/UPN/Dept and replaces Rec (the
    # assessment text -- can embed real identifiers the demo rewrite cannot reach)
    # with a fixed placeholder. Tenant-level package rows (licence pseudo-rows, tags
    # UNASSIGNED_POOL and TEAMS_ROOMS_BASIC -- Test-TenantPackage) are left untouched --
    # SKU names and seat counts are not personal data. Returns a DEEP COPY; never
    # mutates $Plan (project immutability
    # convention) -- the real file is still built from the untouched original.
    param([Parameter(Mandatory)]$Plan)

    # Deep clone via JSON round-trip: simplest correct deep-copy for this nested
    # hashtable/array structure. -Depth 12 matches To-JsonString's own depth so
    # nothing here silently flattens into the literal string "System.Collections.Hashtable".
    $clone = ConvertTo-Json -InputObject $Plan -Depth 12 | ConvertFrom-Json -Depth 12

    $nameMap = @{}; $nameIdx = 0
    $deptMap = @{}; $deptIdx = 0
    $recPlaceholder = '[assessment hidden in demo]'

    # Every package that can carry real people, across all three phases plus the
    # independent compliance lane (single-claimant rule means a user's savings and
    # compliance items are tracked as separate package memberships).
    $packages = [System.Collections.Generic.List[object]]::new()
    foreach ($ph in @($clone.Phases)) { foreach ($pkg in @($ph.Packages)) { $packages.Add($pkg) } }
    foreach ($pkg in @($clone.ComplianceLane)) { $packages.Add($pkg) }

    foreach ($pkg in $packages) {
        if (Test-TenantPackage $pkg) { continue }   # licence rows, not people
        foreach ($u in @($pkg.Users)) {
            # Mirrors the JS anonPackageUsers() key: UPN first, Name as fallback.
            # Real-data catch (2026-07-19): a user's Name and/or UPN can independently
            # be empty (e.g. a resource mailbox with a UPN but no Display Name) --
            # each field is only overwritten when ITS OWN original value was
            # non-empty, so a field that was genuinely blank in the real data stays
            # blank in the anonymized output instead of acquiring a fictitious value
            # it never had. Get-DemoAnonValue returns '' for a fully blank identity
            # (both Name and UPN empty) rather than throwing or inventing a name.
            $origUpn  = "$($u.UPN)".Trim()
            $origName = "$($u.Name)".Trim()
            $origKey  = if ($origUpn) { $origUpn } elseif ($origName) { $origName } else { '' }
            $charName = Get-DemoAnonValue -Key $origKey -Pool $script:DemoCharacterNames -Map $nameMap -Index ([ref]$nameIdx)
            $u.Name = if ($origName) { $charName } else { '' }
            $u.UPN  = if ($origUpn -and $charName) { ($charName.ToLowerInvariant() -replace '\s+', '.') + '@redacted.local' } else { '' }
            if ($u.PSObject.Properties.Match('Dept').Count -gt 0) {
                $u.Dept = Get-DemoAnonValue -Key "$($u.Dept)" -Pool $script:DemoDeptNames -Map $deptMap -Index ([ref]$deptIdx)
            }
            if ($u.PSObject.Properties.Match('Rec').Count -gt 0) {
                $u.Rec = $recPlaceholder
            }
            $u.PSObject.Properties.Remove('AssessmentSummary')
            $u.PSObject.Properties.Remove('AssessmentDetails')
        }
    }

    # License Right-Sizing tab rows (TargetLicense.Users) share the same identity space as the
    # packages above -- anonymized with the SAME $nameMap/$deptMap so a user who appears in both
    # a package AND the right-sizing tab gets ONE consistent fake identity rather than two
    # different characters for the same person. Field-by-field parity with the package walk (an
    # originally-blank field stays blank instead of acquiring a fabricated value).
    #
    # Evidence, ExclusionReason, NotAssessedReason and the block/clamp codes are NOT rewritten:
    # TargetLicense.psm1 authors them from SKU / tier / EUR tokens only, never from the person.
    # That is an authorship contract, not an assumption -- the mandatory leak test serializes
    # every anonymized record whole and greps it for the planted identity, so a future field
    # that starts naming the user fails there rather than shipping quietly.
    if ($clone.PSObject.Properties.Match('TargetLicense').Count -gt 0 -and $clone.TargetLicense) {
        foreach ($u in @($clone.TargetLicense.Users)) {
            $origUpn  = "$($u.UPN)".Trim()
            $origName = "$($u.Name)".Trim()
            $origKey  = if ($origUpn) { $origUpn } elseif ($origName) { $origName } else { '' }
            $charName = Get-DemoAnonValue -Key $origKey -Pool $script:DemoCharacterNames -Map $nameMap -Index ([ref]$nameIdx)
            $u.Name = if ($origName) { $charName } else { '' }
            $u.UPN  = if ($origUpn -and $charName) { ($charName.ToLowerInvariant() -replace '\s+', '.') + '@redacted.local' } else { '' }
            if ($u.PSObject.Properties.Match('Dept').Count -gt 0) {
                $u.Dept = Get-DemoAnonValue -Key "$($u.Dept)" -Pool $script:DemoDeptNames -Map $deptMap -Index ([ref]$deptIdx)
            }
        }
    }
    return $clone
}

# This script lives in postprocess/; the repository resources it uses (modules, data, assets) are under the repository root.
$repoRoot = Split-Path -Parent $PSScriptRoot
# -DisableNameChecking on every repo-module import (see the orchestrator, which already
# does this for all 12): Helpers exports Download-GraphReport / DownloadGraphReportNoPeriod,
# and "Download" is not one of PowerShell's approved verbs, so importing it without the
# switch prints a five-line "unapproved verbs" warning mid-run. The other two modules have
# no unapproved verbs today -- the flag is on them for uniformity, so the rule is "every
# repo-module import carries it" rather than a list someone has to keep current.
# Helpers comes first: it carries the run-identity readers used below, and the engine's
# dependency guard must later bind to THIS instance. Reuse the caller's Helpers instance so
# its initialized run logger remains active.
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/Helpers.psm1'
} else {
    Import-Module "$repoRoot\modules\Helpers.psm1" -DisableNameChecking
}

# ── Resolve ReportCsv ────────────────────────────────────────────────────────────
if (-not $ReportCsv) {
    $candidates = @(Get-ChildItem -LiteralPath $OutputFolder -Filter 'M365_LicenseOptimization_*.csv' -ErrorAction SilentlyContinue |
                    Where-Object { $_.Name -notmatch 'SkuInventory|ServicePlan' } |
                    Sort-Object LastWriteTime -Descending)
    if (-not $candidates) {
        throw "No M365_LicenseOptimization_*.csv found in '$OutputFolder'. Use -ReportCsv to specify a file."
    }
    $ReportCsv = $candidates[0].FullName
}

if (-not (Test-Path -LiteralPath $ReportCsv)) {
    throw "Report CSV not found: $ReportCsv"
}

# ── Extract run timestamp from filename ─────────────────────────────────────────
$runStamp = $null
if ([System.IO.Path]::GetFileName($ReportCsv) -match '_(\d{8}_\d{6})\.csv$') {
    $runStamp = $Matches[1]
}
if (-not $runStamp) { $runStamp = (Get-Date).ToString('yyyyMMdd_HHmmss') }

# ── Pair same-run SKU Inventory CSV ─────────────────────────────────────────────
# The same run as the report, beside it, or none: another run's inventory would print its unassigned seats and their money.
$skuCsvPath = Resolve-LoaRunCompanion -AnchorPath $ReportCsv -Prefix 'M365_SkuInventory' -Extension 'csv'
if (-not $skuCsvPath -and $env:LOA_OUTPUT_PROFILE -ne 'Secure') {
    Write-Host "  No SKU inventory of this run beside the report -- unassigned-licence figures are left out" -ForegroundColor DarkGray
}

# ── Load CSVs ────────────────────────────────────────────────────────────────────
$userRows = @(Import-Csv -LiteralPath $ReportCsv -Encoding UTF8)
$skuRows  = @()
if ($skuCsvPath) {
    $skuRows = @(Import-Csv -LiteralPath $skuCsvPath -Encoding UTF8)
}

# ── Tenant name derivation ──────────────────────────────────────────────────────
# Priority: -TenantName param -> same-run ExecutiveSummary CSV (Tier=Overview, Category=Tenant)
# -> fall back to 'M365 Tenant'. Never another run's summary: it would name another tenant.
# KEEP IN SYNC with tenant-name derivation in M365-Heatmap.ps1.
if (-not $TenantName) {
    $sumCsv = Resolve-LoaRunCompanion -AnchorPath $ReportCsv -Prefix 'M365_ExecutiveSummary' -Extension 'csv'
    if ($sumCsv) {
        $sumRows = @(Import-Csv -LiteralPath $sumCsv -Encoding UTF8)
        $tenantRow = $sumRows | Where-Object { $_.'Tier' -eq 'Overview' -and $_.'Category' -eq 'Tenant' } | Select-Object -First 1
        if ($tenantRow) { $TenantName = [string]$tenantRow.'Users' }
    }
    if (-not $TenantName) { $TenantName = 'M365 Tenant' }
}

# ── Load RemediationEngine and build plan ───────────────────────────────────────
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/RemediationEngine.psm1'
} else {
    Import-Module "$repoRoot\modules\RemediationEngine.psm1" -Force -DisableNameChecking
}
if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
    Import-LoaMemoryModule 'modules/TagDisplay.psm1'
} else {
    Import-Module "$repoRoot\modules\TagDisplay.psm1" -Force -DisableNameChecking
}

$actionsPath = Join-Path $repoRoot 'remediation\RemediationActions.json'
$actionData  = Import-RemediationActions -Path $actionsPath
$config      = Get-EngagementConfig -ScriptRoot $repoRoot
# ORDER IS LOAD-BEARING: Initialize-SkuData populates Helpers' module-scope SKU/price state, and the
# engine's target-license pass prices every base SKU through it. Called BEFORE Build-RemediationPlan
# (and with Helpers imported before RemediationEngine, above, so TargetLicense's own dependency guard
# binds to THIS initialized instance rather than nesting a fresh empty one) -- otherwise every price
# reads 0 and the base-licence view silently reports the tenant as costing nothing.
$skuData     = Initialize-SkuData -ScriptRoot $repoRoot -WarningAction SilentlyContinue
$reviewed = $AssessmentTextMode -eq 'Reviewed'
if ($ReportSnapshot) {
    $plan = $ReportSnapshot.Plan.Clone()
    if ($ReportSnapshot['Public'] -and $ReportSnapshot.Public['TrialNotice']) { $plan.TrialNotice=$ReportSnapshot.Public.TrialNotice }
    $reviewed = $plan['AssessmentTextMode'] -eq 'Reviewed'
} else {
$plan = Build-RemediationPlan -UserRows $userRows -SkuRows $skuRows -ActionData $actionData -Config $config -SkuData $skuData -IncludePresentation:$reviewed
if ($reviewed) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/RemediationText.psm1'
    } else {
        Import-Module "$repoRoot\modules\RemediationText.psm1" -Force -DisableNameChecking
    }
    $plan = ConvertTo-LoaRemediationDisplayPlan -Plan $plan
}
}

# MixRows covers target suites only. Include the current suites and retained
# add-ons too, without changing the model's comparison keys or stack order.
if ($plan.TargetLicense -and $plan.TargetLicense.Users) {
    $displayNames = @{}
    foreach ($user in $plan.TargetLicense.Users) {
        foreach ($part in @($user.CurrentBaseSku, $user.TargetBaseSku) + @($user.RetainedAddOns) + @($user.TargetStack)) {
            if ($part -and !$displayNames.ContainsKey($part) -and $skuData.FriendlyNames.ContainsKey($part)) {
                # Only catalogue entries can enter the customer and demo lookup.
                $displayNames[$part] = $skuData.FriendlyNames[$part]
            }
        }
    }
    $plan.TargetLicense = $plan.TargetLicense.PSObject.Copy()
    $plan.TargetLicense | Add-Member NoteProperty LicenseNames $displayNames -Force
    if ($ReportSnapshot -and $ReportSnapshot['Public'] -and $ReportSnapshot.Public['RightSizingNote']) {
        $plan.TargetLicense | Add-Member NoteProperty ReviewNote $ReportSnapshot.Public.RightSizingNote -Force
    }
}

# Date labels reflect the audit, even when its files have been copied.
$auditDate = Get-LoaReportAuditDate -ReportCsv $ReportCsv
$reportDate = $auditDate.ToString('MMMM yyyy', [cultureinfo]::InvariantCulture)
if (!$ReportSnapshot) {
    $plan = Get-LoaOrderedReportPlan $plan
    Set-LoaDeadlineLabels $plan $auditDate
}

# ── Output path ─────────────────────────────────────────────────────────────────
if (-not (Test-Path -LiteralPath $OutputFolder)) {
    New-Item -ItemType Directory -Path $OutputFolder -Force | Out-Null
}
$htmlOutput = Join-Path $OutputFolder "M365_RemediationPlan_$runStamp.html"

# Tag label/style data shared with the heatmap (modules/TagDisplay.psm1 = single
# source of truth) -- feeds the formatRec() assessment renderer in the user modal.
# Identical for the real file and the -DemoOutput file (not personal data), so it
# is computed once here rather than inside New-RemediationPlanScriptHead below.
$jsTagDisplayLabels = To-JsonString (Get-LoaTagDisplay).DisplayMap
$jsTagLabelStyleMap = To-JsonString (Get-LoaTagDisplay).StyleMap

# Static marker so a file-level grep can confirm the appendix decision even though
# the section itself is rendered by JS (which only runs in a browser, not in tests).
$unplannedMarker = ''
if (@($plan.Unplanned).Count -eq 0) { $unplannedMarker = '<!-- unplanned: none -->' }

# ── Escaped values for PS interpolation into HTML ────────────────────────────────
$safeTenantName = ConvertTo-HtmlSafe $TenantName
$safeReportDate = ConvertTo-HtmlSafe $reportDate

# ── Build HTML ───────────────────────────────────────────────────────────────────
# Structure: interpolated @"..."@ carries head + static HTML up to (but NOT including)
# the <script> tag -- this shell is REUSED for both the real file and, when
# -DemoOutput is set, the second share-safe file below. The REMPLAN const (built
# per-output by New-RemediationPlanScriptHead) is appended via plain string
# concatenation so that PS metacharacters ($( backtick) in the serialized plan
# JSON can never be expanded by the interpolated here-string engine -- critical if
# RemediationActions.json ever gains Steps strings containing $( or backtick
# sequences. The literal @'...'@ section ($literalJsBlock) carries all JavaScript
# logic (no PS variable expansion) and is likewise shared verbatim between outputs.
# KEEP IN SYNC with M365-Heatmap.ps1 here-string split convention.
#
# DR-012 CRITICAL fix: the shell is split a SECOND time around the visible header's
# tenant-label <p> -- that line is the ONLY place the tenant name reaches the
# rendered page, so it can no longer live inside the single shared $html blob (the
# -DemoOutput file must never render the real tenant name anywhere in its file
# content). $htmlHead runs up to end of <h1>; $htmlTail picks up right after the
# tenant-label line; the two per-output header lines ($realHeaderLine /
# $demoHeaderLine, below) are assembled between them per-output.

# ── Self-hosted fonts (PR B): embed woff2 as data: URIs so client-site laptops with ──
# blocked/slow CDN access render identically offline. Falls back to the Google Fonts
# CDN link (today's shipped behavior) when assets/fonts is absent -- this ships dormant
# until approved font files are dropped into assets/fonts/, at which point embedding
# turns on automatically with no further code change.
# KEEP IN SYNC with the identical block in M365-Heatmap.ps1.
$_fontCss = ''
$_fontDir = Join-Path $repoRoot 'assets' 'fonts'
$_fontMap = @(
    @{File='sora-v*-latin-regular.woff2';           Family='Sora';           Weight=400},
    @{File='sora-v*-latin-600.woff2';                Family='Sora';           Weight=600},
    @{File='sora-v*-latin-700.woff2';                Family='Sora';           Weight=700},
    @{File='sora-v*-latin-800.woff2';                Family='Sora';           Weight=800},
    @{File='jetbrains-mono-v*-latin-regular.woff2';  Family='JetBrains Mono'; Weight=400},
    @{File='jetbrains-mono-v*-latin-500.woff2';      Family='JetBrains Mono'; Weight=500},
    @{File='jetbrains-mono-v*-latin-600.woff2';      Family='JetBrains Mono'; Weight=600},
    @{File='jetbrains-mono-v*-latin-700.woff2';      Family='JetBrains Mono'; Weight=700}
)
foreach ($_f in $_fontMap) {
    # Sort-Object Name makes the -First 1 pick deterministic if more than one file
    # ever matches the wildcard (e.g. two vendored versions left in assets/fonts).
    # -ErrorAction SilentlyContinue means a missing assets/fonts directory produces
    # no error output at all -- this is the shipped-today state, not an edge case.
    $_hit = @(Get-ChildItem -Path $_fontDir -Filter $_f.File -ErrorAction SilentlyContinue | Sort-Object Name) | Select-Object -First 1
    if ($_hit) {
        $_b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($_hit.FullName))
        $_fontCss += "@font-face{font-family:'$($_f.Family)';font-style:normal;font-weight:$($_f.Weight);font-display:swap;src:url(data:font/woff2;base64,$_b64) format('woff2')}`n"
    }
}
$_fontsEmbedded = [bool]$_fontCss
$_fontBlock = if ($_fontsEmbedded) {
    "<style>`n$_fontCss</style>"
} else {
    '<link href="https://fonts.googleapis.com/css2?family=JetBrains+Mono:wght@400;500;600;700&family=Sora:wght@400;600;700;800&display=swap" rel="stylesheet">'
}
# CSP is built from these pieces so the embed path can drop both font-CDN origins
# entirely (data: is already allowed for the base64 src on both directives); the
# CDN-fallback path keeps them, byte-identical to the CSP shipped before this change.
$_cspStyleSrc = if ($_fontsEmbedded) { "'unsafe-inline' data:" } else { "'unsafe-inline' https://fonts.googleapis.com data:" }
$_cspFontSrc  = if ($_fontsEmbedded) { "'self' data:" } else { "'self' data: https://fonts.gstatic.com" }
$_cspContent  = "default-src 'self'; script-src 'unsafe-inline'; style-src $_cspStyleSrc; img-src 'self' data:; font-src $_cspFontSrc; connect-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"

$htmlHead = @"
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<!-- Defense-in-depth CSP. Self-contained file://-opened report using inline scripts and
     inline event handlers, so script-src must allow 'unsafe-inline'. Real XSS mitigation
     is escHtml() (JS layer) + ConvertTo-HtmlSafe (PS layer). This header removes cheap
     escalation surfaces: no plugins, no remote/base-tag hijack, no outbound calls.
     KEEP IN SYNC with CSP block in M365-Heatmap.ps1 -->
<meta http-equiv="Content-Security-Policy" content="$_cspContent">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>M365 Remediation Plan</title>
$_fontBlock
<style>
/* Base CSS -- KEEP IN SYNC with :root / base styles in M365-Heatmap.ps1 */
:root{
  --p-dark-navy:#111125;--p-purple:#48349a;--p-teal:#3ddad7;--p-pink:#ef6ea7;--p-peach:#ff9f80;--p-steel:#5b89b6;
  --navy-surface:#181835;--navy-card:#1e1e42;--navy-border:#2a2a55;
  --purple-dim:#362878;--purple-glow:rgba(72,52,154,.35);
  --chip-users-bg:#362878;--chip-users-fg:#d0d0e8;
  --teal-dim:rgba(61,218,215,.12);--teal-glow:rgba(61,218,215,.25);
  --pink-dim:rgba(239,110,167,.12);--pink-glow:rgba(239,110,167,.25);
  --peach-dim:rgba(255,159,128,.12);--steel-dim:rgba(91,137,182,.12);
  --text-primary:#eeeef5;--text-secondary:#9898b8;--text-dim:#6a6a8e;
  /* Semantic tokens for what used to be hardcoded (values = original dark look) */
  --overlay-hover:rgba(255,255,255,.03);--overlay-2:rgba(255,255,255,.05);
  --overlay-soft:rgba(255,255,255,.06);--overlay-med:rgba(255,255,255,.08);
  --overlay-12:rgba(255,255,255,.12);--logo-filter:brightness(0) invert(1);
  --shadow-sm:rgba(0,0,0,.2);--shadow-md:rgba(0,0,0,.3);
}
/* Light theme: viewer toggles data-theme on <html>; overrides the dark tokens above */
:root[data-theme="light"]{
  color-scheme:light;
  --p-dark-navy:#eef0f7;--navy-surface:#ffffff;--navy-card:#ffffff;--navy-border:#e1e4ef;
  --text-primary:#1b1d2b;--text-secondary:#54586e;--text-dim:#8a8ea6;
  --p-teal:#0e9c99;--purple-glow:rgba(72,52,154,.12);--teal-dim:rgba(14,156,153,.10);
  --chip-users-bg:rgba(72,52,154,.12);--chip-users-fg:#48349a;
  --overlay-hover:rgba(20,22,45,.03);--overlay-2:rgba(20,22,45,.05);
  --overlay-soft:rgba(20,22,45,.06);--overlay-med:rgba(20,22,45,.10);
  --overlay-12:rgba(20,22,45,.12);--logo-filter:none;
  --shadow-sm:rgba(30,35,80,.08);--shadow-md:rgba(30,35,80,.12);
}
/* color-scheme must FOLLOW the chosen theme, not the OS. It governs everything the
   BROWSER paints rather than this stylesheet: the text-selection highlight, scrollbars,
   and form controls. Declared statically as "light dark" it meant "use the OS
   preference" -- so a viewer on a dark OS who toggled this page to light kept getting
   dark-mode UA colours, most visibly a dark purple selection block over light rows.
   The light override lives in the :root[data-theme="light"] block below. */
html{color-scheme:dark}
*{box-sizing:border-box;margin:0;padding:0}
*::-webkit-scrollbar{width:8px;height:8px}
*::-webkit-scrollbar-track{background:var(--overlay-hover);border-radius:4px}
*::-webkit-scrollbar-thumb{background:rgba(61,218,215,.25);border-radius:4px}
*::-webkit-scrollbar-thumb:hover{background:rgba(61,218,215,.4)}
*{scrollbar-width:thin;scrollbar-color:rgba(61,218,215,.25) var(--overlay-hover)}
body{font-family:'Sora',-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;background:var(--p-dark-navy);color:var(--text-primary);font-size:14px;line-height:1.6;transition:background .2s ease,color .2s ease}
header{position:relative;background:var(--navy-surface);color:var(--text-primary);padding:32px 32px 24px;overflow:hidden}
header::before{content:'';position:absolute;inset:0;background:radial-gradient(ellipse 700px 500px at 25% 20%,var(--purple-glow) 0%,transparent 70%),radial-gradient(ellipse 500px 400px at 75% 70%,rgba(61,218,215,.08) 0%,transparent 70%);pointer-events:none}
header h1{font-family:'Sora',sans-serif;font-size:24px;font-weight:700;letter-spacing:.3px;position:relative}
header p{margin-top:4px;color:var(--text-secondary);font-size:13px;position:relative}
.card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:20px;margin-bottom:20px;box-shadow:0 4px 20px var(--shadow-sm)}
.modal-overlay{display:none;position:fixed;inset:0;background:rgba(0,0,0,.65);z-index:1000;align-items:center;justify-content:center}
.modal-overlay.open{display:flex}
.modal-box{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:14px;padding:28px 32px;max-width:860px;width:96%;max-height:92vh;overflow-y:auto;position:relative;box-shadow:0 24px 80px rgba(0,0,0,.5)}
.modal-close{position:absolute;top:14px;right:18px;border:none;background:none;font-size:22px;cursor:pointer;color:var(--text-dim);line-height:1;padding:2px 6px;border-radius:4px}
.modal-close:hover{background:var(--overlay-med);color:var(--text-primary)}
.modal-box h3{font-family:'Sora',sans-serif;font-size:17px;font-weight:700;color:var(--text-primary);margin-bottom:10px;padding-right:30px}
.modal-meta{display:flex;gap:10px;flex-wrap:wrap;align-items:center;font-family:'JetBrains Mono',monospace;font-size:12px;color:var(--text-secondary);margin-bottom:16px}
.modal-meta .m-save{color:var(--p-teal);font-size:16px;font-weight:700}
.modal-meta .m-invest{color:var(--p-peach);font-size:16px;font-weight:700}
.modal-section{margin-bottom:14px}
.modal-box h3.account-name{font-size:17px;font-weight:600;color:var(--p-teal);margin-bottom:4px;overflow-wrap:anywhere}
.account-upn{font-size:12px;color:var(--text-dim);margin-bottom:16px;overflow-wrap:anywhere}
.package-summary{margin:0 0 14px}
.package-summary .assessment-summary,.package-summary .assessment-summary>:last-child{margin-bottom:0}
.modal-section p.list-hint{font-size:12px;color:var(--text-secondary);margin:0 0 6px}
.modal-section .m-label{font-size:11px;font-weight:600;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px;margin-bottom:4px}
.modal-section p{font-size:13px;color:var(--text-primary)}
.modal-section ul{margin-left:18px;font-size:13px}
.modal-section ul li{margin-bottom:3px}
$(Get-LoaAssessmentStyles)
.lic-list{list-style:none;margin:0;padding:0}
.lic-list li{font-size:13px;color:var(--text-primary);padding:3px 0 3px 14px;position:relative;border-bottom:1px solid var(--overlay-2)}
.lic-list li:last-child{border-bottom:none}
.lic-list li::before{content:'';position:absolute;left:0;top:10px;width:5px;height:5px;border-radius:50%;background:var(--p-teal)}
/* Guide-modal legend lists: chip-anchored rows instead of paragraph walls.
   Fixed label column so every description starts at the same x regardless of
   the chip/label width -- the rows read as an aligned two-column legend. */
.guide-legend{list-style:none;margin:8px 0 0;padding:0}
.guide-legend li{display:grid;grid-template-columns:104px 1fr;column-gap:14px;align-items:start;padding:7px 0;font-size:12.5px;line-height:1.55;color:var(--text-primary);border-bottom:1px solid var(--overlay-2)}
.guide-legend li:last-child{border-bottom:none}
.guide-legend .chip{justify-self:start;margin-top:2px;white-space:nowrap}
.guide-legend .trk{justify-self:start;margin-top:1px}
.guide-legend .glabel{font-weight:700;color:var(--text-primary);justify-self:start}
.guide-legend .glabel-multi{display:flex;gap:6px;justify-self:start;flex-wrap:wrap}
.guide-note{font-size:11.5px;color:var(--text-dim);margin:4px 0 2px}
.trk{font-family:'Sora',sans-serif;font-weight:700}
.trk-sav{color:var(--p-teal)}
.trk-comp{color:var(--p-peach)}
.verify-box{background:var(--teal-dim);border:1px solid var(--teal-glow);border-left:4px solid var(--p-teal);border-radius:8px;padding:10px 14px;font-size:13px;margin-bottom:14px}
.modal-table{width:100%;border-collapse:collapse;font-size:13px;margin-top:6px}
/* Keep long account lists scrollable without pushing the instructions off screen. */
@media screen and (max-width:640px){
  .modal-box{padding:20px 16px;overflow-wrap:anywhere}
  .modal-box .modal-table{display:block;max-width:100%;overflow-x:auto;overflow-wrap:normal}
}
.modal-table th{text-align:left;font-size:13px;font-weight:600;color:var(--text-secondary);background:var(--navy-surface);padding:8px;border-bottom:1px solid var(--navy-border)}
.modal-table td{padding:7px 8px;border-bottom:1px solid var(--overlay-2)}
.modal-table td.num{font-family:'JetBrains Mono',monospace;text-align:right;white-space:nowrap}
.modal-table th.num{text-align:right}
.modal-table tr.u-row{cursor:pointer}
.modal-table tr.u-row:hover td{background:rgba(61,218,215,.07)}
/* Sortable headers. Unlike the heatmap's, these th are not position:sticky, so the hover
   fill can be one of the shared translucent overlay tokens -- both theme blocks define it,
   which is what keeps the hover following the theme instead of freezing at its dark value.
   The caret is drawn with ::after so no header markup has to carry an icon span: dim on
   every sortable column, opaque on the active one, flipped while the sort is ascending. */
.modal-table.lsort th{cursor:pointer;user-select:none}
.modal-table.lsort th:hover{background:var(--overlay-2)}
.modal-table.lsort th::after{content:'\25BC';font-size:9px;margin-left:4px;opacity:.4;display:inline-block}
/* Column headers here WRAP (the heatmap's are nowrap), and the six headers of the
   right-sizing table already sit at their wrap point inside the modal -- an in-flow
   caret pushed that header block from 65px to 83px. Taking the caret out of the flow
   and reserving its width in the padding instead keeps every header exactly as tall as
   it was before the column became sortable. The progress column is excluded: it has no
   text to wrap, and its select-all box is centred, so an overlaid caret would land on
   top of the box rather than beside it. */
.modal-table.lsort th:not(.chk-cell){position:relative;padding-right:16px}
.modal-table.lsort th:not(.chk-cell)::after{position:absolute;right:4px;top:8px;margin-left:0}
.modal-table.lsort th.lsort-active::after{opacity:1}
.modal-table.lsort th.lsort-asc::after{transform:rotate(180deg)}
.back-link{display:inline-block;font-size:12px;color:var(--p-teal);text-decoration:none;margin-top:4px}
.back-link:hover{text-decoration:underline}
.comp-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px var(--shadow-md);border-color:var(--overlay-12)}
main{padding:24px 32px}
h2{font-family:'Sora',sans-serif;font-size:16px;font-weight:600;color:var(--p-teal);margin-bottom:4px}
.section-desc{font-size:12px;color:var(--text-dim);margin-bottom:20px}
.text-muted{color:var(--text-dim)}
/* KPI row -- KEEP IN SYNC with .kpis/.kpi in M365-Heatmap.ps1 */
.kpis{display:flex;gap:16px;margin-top:22px;flex-wrap:wrap;position:relative}
.kpi{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:12px;padding:16px 22px;min-width:160px;flex:1}
.kpi .label{font-size:11px;color:var(--text-dim);text-transform:uppercase;letter-spacing:.5px}
.kpi .value{font-family:'JetBrains Mono',monospace;font-size:26px;font-weight:700;margin-top:4px}
.kpi .sub{font-size:11px;color:var(--text-dim);margin-top:2px}
.kpi.good .value{color:var(--p-teal)}
.kpi.comp .value{color:var(--p-peach)}
/* Phase columns */
/* No align-items here on purpose: the grid default is stretch, and stretch is what gives
   the row its equal-height lanes (see the .phase-col note below). An align-items:start
   would silently shrink every column back to its own content and bring the ragged
   bottoms back. */
.phase-grid{display:grid;grid-template-columns:repeat(4,1fr);gap:18px;margin-bottom:28px}
@media(max-width:1500px){.phase-grid{grid-template-columns:repeat(2,1fr)}}
.phase-col{background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:14px;padding:18px;position:relative;display:flex;flex-direction:column;max-height:max(320px,calc(100vh - 96px))}
.phase-col h2{font-size:14px;margin-bottom:2px}
.phase-col.comp-col{border-color:rgba(255,159,128,.30)}
.phase-col.comp-col h2{color:var(--p-peach)}
.phase-sub{font-size:11px;color:var(--text-dim);font-family:'JetBrains Mono',monospace;margin-bottom:0}
/* Viewport-capped, equal-height phase columns (2026-08-02, owner ask). On the reference
   run Phase 1 carries 24 tiles and Phase 2 carries 16, so the columns ran ~2500px
   against a ~1270px viewport and the reader had to scroll the whole page past the
   grid to reach the bottom of a single column. Two rules do the work together:

   1. The CAP. max-height on .phase-col, viewport-relative. Nothing on this page is
      fixed or sticky chrome (the header scrolls away with the document), so the
      subtracted offset is breathing room -- main's padding plus a gap below the fold
      -- not a chrome measurement. max() gives a hard floor instead of crushing
      columns into slits on a short window.

   2. The KANBAN EQUAL-HEIGHT RULE. Capping each column independently left four ragged
      bottoms in the same grid row (a short Phase 3 ending mid-air beside a Phase 2
      running to its cap). The grid's default align-items:stretch sizes every column to
      the ROW's height instead, and an auto-sized grid row takes the tallest item's
      contribution CLAMPED BY that item's max-height -- so the row lands on
      min(cap, tallest natural content) with no JS and no measured heights. A lane with
      three tiles keeps its tiles at the top and simply runs its background and border
      down to the shared bottom edge.

   The column is therefore the capped box and .phase-scroll is the flexible remainder
   inside it, which is why the cap moved off .phase-scroll: a max-height on both would
   fight, and the scroll box has to be free to take whatever height the row hands the
   column. The small negative margin/padding pair buys the cards' hover shadow room to
   paint instead of being clipped at the scroll edge. */
/* min-height:0 is LOAD-BEARING, not tidying: a flex item's automatic minimum size is
   its content size, so without this override the scroll box refuses to shrink below its
   own tile stack, blows straight through the column's max-height and scrolls the page
   again instead of itself. */
.phase-scroll{flex:1 1 auto;min-height:0;overflow-y:auto;overflow-x:hidden;padding:0 6px;margin:0 -6px}
/* Title + subtotal ride at the top of the scroll box, so the column never loses its
   own label while its tiles move. Opaque background matching the column surface --
   the tiles pass UNDER it, not through it. */
.phase-head{position:sticky;top:0;z-index:2;background:var(--navy-surface);padding-bottom:14px}
/* Scroll cue: a soft fade at the cut-off edge, so a capped column reads as
   deliberately clipped rather than accidentally truncated. Applied only to columns
   that genuinely overflow (.is-overflowing) and cleared once the reader reaches the
   bottom (.is-at-end) -- both toggled by syncPhaseScrollCues() below. */
.phase-col.is-overflowing::after{content:'';position:absolute;left:1px;right:1px;bottom:1px;height:46px;border-radius:0 0 13px 13px;background:linear-gradient(to bottom,transparent,var(--navy-surface));pointer-events:none;opacity:1;transition:opacity .18s ease}
.phase-col.is-overflowing.is-at-end::after{opacity:0}
/* Stacked single-column layout: an inner scrollbar per column is hostile on a narrow
   screen (two nested scroll surfaces, no visible column edge to anchor them), so the
   cap, the sticky header and the fade are all dropped and the columns flow again.
   Lifting the cap also lifts the equal-height rule as a side effect: one column per
   grid row means each row already sizes to its own single item, so stretch has nothing
   left to equalise and every stacked lane returns to its natural height. */
@media(max-width:820px){.phase-grid{grid-template-columns:1fr}
.phase-col{max-height:none}
.phase-scroll{overflow:visible;padding:0;margin:0}
.phase-head{position:static}
.phase-col.is-overflowing::after{display:none}}
/* Package cards -- visual family of .tile-card/.dash-tile in M365-Heatmap.ps1 */
.pkg-card{background:var(--navy-card);border:1px solid var(--navy-border);border-radius:10px;padding:14px 16px;cursor:pointer;transition:all .18s;border-left:4px solid var(--p-purple);box-shadow:0 2px 8px var(--shadow-sm);margin-bottom:12px}
.pkg-card:hover{transform:translateY(-2px);box-shadow:0 6px 20px var(--shadow-md);border-color:var(--overlay-12)}
.pkg-title{font-size:13px;font-weight:600;color:var(--text-primary);margin-bottom:4px}
.pkg-amount{font-family:'JetBrains Mono',monospace;font-size:18px;font-weight:700;color:var(--p-teal)}
.pkg-amount.is-zero{color:var(--text-dim);font-size:13px;font-weight:500}
.pkg-meta{font-size:11px;color:var(--text-secondary);margin-top:6px;display:flex;align-items:center;gap:8px;flex-wrap:wrap;font-family:'JetBrains Mono',monospace}
.pkg-chips{margin-top:10px;display:flex;gap:6px;flex-wrap:wrap}
.chip{display:inline-block;padding:2px 8px;border-radius:20px;font-size:10px;font-weight:600;letter-spacing:.3px;font-family:'Sora',sans-serif}
/* .chip-users resolves through its own token PAIR because it needs different values per
   theme: --purple-dim is deliberately dark-only (the light block never restates it -- the
   PR #216 header-hover lesson), so the old background:var(--purple-dim);color:#d0d0e8 kept
   painting the one opaque dark-purple pill, with pale lavender text, inside otherwise light
   cards while every sibling chip (risk/deadline) followed the theme. Dark values are the
   shipped look, byte-for-byte; light matches the sibling idiom (translucent dim + tone). */
.chip-users{background:var(--chip-users-bg);color:var(--chip-users-fg)}
.chip-risk-low{background:var(--teal-dim);color:var(--p-teal)}
.chip-risk-medium{background:var(--steel-dim);color:var(--p-steel)}
.chip-risk-high{background:var(--peach-dim);color:var(--p-peach)}
.chip-deadline{background:var(--peach-dim);color:var(--p-peach)}
.pkg-empty{background:var(--navy-card);border:1px dashed var(--navy-border);border-radius:10px;padding:18px;font-size:12px;color:var(--text-dim);text-align:center}
/* Compliance cards (rendered as the 4th column in .phase-grid) */
.comp-card{background:var(--navy-card);border:1px solid var(--navy-border);border-left:4px solid var(--p-peach);border-radius:10px;padding:14px 16px;margin-bottom:12px;cursor:pointer;transition:all .18s}
.comp-card .pkg-amount{color:var(--p-peach);font-size:16px}
/* Unplanned appendix (loud-lockstep surface) */
.unplanned-section{background:var(--pink-dim);border:1px solid var(--p-pink);border-radius:14px;padding:18px;margin-bottom:28px}
.unplanned-section h2{color:var(--p-pink)}
.unplanned-row{display:flex;gap:14px;padding:6px 0;border-bottom:1px solid var(--overlay-soft);font-size:12px;align-items:center;flex-wrap:wrap}
.unplanned-row .u-tag{font-family:'JetBrains Mono',monospace;font-weight:600;min-width:220px}
.methodology{font-size:11px;color:var(--text-dim);line-height:1.7;margin:8px 0 24px;max-width:980px}
/* ---- Progress tracking (client working tool: localStorage auto-save) -------- */
.progress-toolbar{display:flex;align-items:center;gap:14px;flex-wrap:wrap;background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:12px;padding:12px 18px;margin-bottom:20px}
.progress-toolbar .pt-label{font-family:'Sora',sans-serif;font-weight:700;color:var(--text-primary);font-size:13px}
.progress-toolbar .pt-bar{flex:1;min-width:120px;height:7px;background:var(--overlay-med);border-radius:4px;overflow:hidden}
.progress-toolbar .pt-fill{height:100%;background:linear-gradient(90deg,var(--p-teal),var(--p-purple));transition:width .25s}
.progress-toolbar .pt-count{cursor:help;font-family:'JetBrains Mono',monospace;font-size:12px;color:var(--text-secondary);white-space:nowrap}
.progress-toolbar .pt-demo{color:var(--p-peach)}
.progress-toolbar .pt-actions{display:flex;gap:8px;flex-wrap:wrap}
.prog-btn{background:var(--navy-card);color:var(--text-primary);border:1px solid var(--navy-border);border-radius:6px;padding:6px 12px;font-size:12px;cursor:pointer;font-family:'Sora',sans-serif;transition:all .15s}
.prog-btn:hover{border-color:var(--p-teal);color:var(--text-primary)}
.prog-btn.ghost{background:transparent;color:var(--text-dim)}
.prog-btn.ghost:hover{color:var(--p-peach);border-color:var(--p-peach)}
.pkg-progress{margin-top:10px;display:flex;align-items:center;gap:8px}
.pkg-progress .pp-bar{flex:1;height:5px;background:var(--overlay-med);border-radius:3px;overflow:hidden}
.pkg-progress .pp-fill{height:100%;background:var(--p-teal);transition:width .2s}
.pkg-progress.complete .pp-fill{background:#5fdc8a}
.pkg-progress .pp-txt{font-family:'JetBrains Mono',monospace;font-size:10px;color:var(--text-secondary);white-space:nowrap}
#modal-progress{margin:2px 0 12px}
.modal-table th.chk-cell,.modal-table td.chk-cell{width:48px;text-align:center;padding-left:4px;padding-right:4px}
/* The progress column's header holds the select-all widget AND, since it became
   sortable, the shared sort caret. Without nowrap the caret drops onto a second line
   under the box, which pushes the whole header row from 30px to 48px and lets the
   column collapse back to the width of the box alone. */
.modal-table th.chk-cell{white-space:nowrap}
.row-chk{display:inline-block;width:16px;height:16px;border:1.5px solid var(--navy-border);border-radius:4px;cursor:pointer;vertical-align:middle;position:relative;transition:all .12s}
.row-chk:hover{border-color:var(--p-teal)}
.row-chk.done{background:var(--p-teal);border-color:var(--p-teal)}
.row-chk.done::after{content:'';position:absolute;left:4.5px;top:1px;width:4px;height:8px;border:solid var(--p-dark-navy);border-width:0 2px 2px 0;transform:rotate(45deg)}
.modal-table tr.done td:not(.xt-cell){opacity:.55}
.modal-table tr.done td:not(.chk-cell):not(.xt-cell){text-decoration:line-through}
.modal-table th.xt-cell,.modal-table td.xt-cell{text-align:center;width:92px;white-space:nowrap}
.xt-bub{display:inline-block;padding:2px 9px;border-radius:20px;font-size:10px;font-weight:600;font-family:'Sora',sans-serif;letter-spacing:.2px;cursor:help}
.xt-bub.done{background:rgba(95,220,138,.16);color:#5fdc8a}
.xt-bub.open{background:var(--overlay-soft);color:var(--text-dim)}
/* ---- Per-tile CSV export button (sits in the affected-users label row) ------- */
.csv-btn{text-transform:none;letter-spacing:0}
/* ---- Per-package filter (inside each modal's affected-users/SKUs table) ------- */
.modal-filter-input{display:block;width:100%;max-width:360px;margin:8px auto 2px;padding:7px 12px;border-radius:8px;border:1px solid var(--navy-border);background:var(--navy-card);color:var(--text-primary);font-size:12.5px;font-family:'Sora',sans-serif}
.modal-filter-input:focus{outline:none;border-color:var(--p-teal)}
.modal-filter-input::placeholder{color:var(--text-dim)}
/* "How it works" header button + guide modal (matches the heatmap info-btn look) */
.info-btn{background:none;border:1px solid var(--navy-border);border-radius:6px;padding:4px 10px;font-size:12px;color:var(--text-secondary);cursor:pointer;margin-left:8px;vertical-align:middle;font-family:'Sora',sans-serif}
.info-btn:hover{border-color:var(--p-teal);color:var(--p-teal)}
.guide-lead{font-size:13px;color:var(--text-secondary);line-height:1.6;margin-bottom:14px}
.guide-modal .m-label{color:var(--p-teal)}
.guide-modal ul.lic-list li strong{color:var(--text-primary)}
/* Task B2 (2026-07-25): tighter vertical rhythm so 5 legend sections + 12 rows
   fit one screen without the modal box scrolling -- scoped to .guide-modal only,
   the shared .modal-section/.guide-legend spacing used by the package/user-detail
   modals (which hold far less content per screen) is untouched.
   Fix wave 1 (2026-07-25): restoring 4 review-flagged facts pushed 3 rows to a
   second line; tightened further (row padding 5px->3px, section gap 8px->6px)
   rather than shortening those facts back out -- still comfortably readable, and
   still scoped to .guide-modal only. */
.guide-modal .modal-section{margin-bottom:6px}
.guide-modal .guide-legend li{padding:3px 0}
/* Demo share-safety banner (DR-012) -- shown only while the page is in demo mode */
.demo-banner{margin-top:14px;padding:10px 16px;border-radius:10px;font-size:12px;font-weight:600;line-height:1.5;position:relative}
.demo-banner-unsafe{background:var(--pink-dim);border:1px solid var(--p-pink);color:var(--p-pink)}
.demo-banner-safe{background:var(--teal-dim);border:1px solid var(--teal-glow);color:var(--p-teal)}
/* License Right-Sizing -- an action TILE in the Phase 2 column, whose click-modal carries
   what the full-width card below the grid used to (owner call, 2026-08-02: down there it
   "sits all the way at the bottom, the customer will never see it"). The tile is a plain
   .pkg-card and deliberately takes NO styling of its own -- it has to read as one of the
   phase's actions, not as a parallel report parked in the same column. The one addition is
   the note line under the amount, which qualifies WHICH euros the face is stating. */
.pkg-amount-note{font-size:11px;color:var(--text-dim);margin-top:2px;line-height:1.4}
.rs-headline{font-family:'JetBrains Mono',monospace;font-size:12px;font-weight:500;color:var(--text-secondary);margin-left:8px}
.rs-flow{font-family:'JetBrains Mono',monospace;font-size:13px;color:var(--text-secondary);margin:6px 0;line-height:1.7}
.rs-arrow{color:var(--p-teal);padding:0 6px}
/* Per-user target status chips. Reuse the .chip family and the existing palette pairs --
   no new colour is introduced. chip-validated reads a shade stronger than chip-neutral:
   "validated" is a finding, the neutral states are the absence of one. */
.chip-committed{background:var(--teal-dim);color:var(--p-teal)}
.chip-additional{background:var(--steel-dim);color:var(--p-steel)}
.chip-validated{background:var(--overlay-soft);color:var(--text-secondary)}
.chip-neutral{background:var(--overlay-soft);color:var(--text-dim)}
.chip-blocked{background:var(--peach-dim);color:var(--p-peach)}
</style>
</head>
<body>
<!-- Pre-paint theme boot: apply saved choice, else follow OS, before first paint -->
<script>
(function(){try{
  var t=localStorage.getItem('loaTheme');
  if(!t){t=window.matchMedia&&window.matchMedia('(prefers-color-scheme: light)').matches?'light':'dark';}
  if(t==='light'){document.documentElement.setAttribute('data-theme','light');}
}catch(e){}})();
</script>

<!-- ── Modal root ──────────────────────────────────────────────────────────── -->
<div class="modal-overlay" id="modal-root">
  <div class="modal-box" id="modal-box">
    <button class="modal-close" id="modal-close-btn">&#215;</button>
    <div id="modal-content"></div>
  </div>
</div>

<header>
  <img src="data:image/png;base64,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" alt="EASI" style="position:absolute;top:34px;right:32px;height:22px;z-index:1;filter:var(--logo-filter);opacity:.8">
  <h1><span style="background:linear-gradient(135deg,var(--p-teal),#8b7ed8);-webkit-background-clip:text;-webkit-text-fill-color:transparent;background-clip:text">M365 Remediation Plan</span></h1>
"@

# Tenant-label header line, built per-output (DR-012 CRITICAL fix). This is the
# only place the tenant name reaches the visible page, so the two outputs get
# genuinely different content here rather than a shared interpolated blob: the
# real file keeps $safeTenantName (already ConvertTo-HtmlSafe'd, S1 XSS contract);
# the demo file gets a plain generic literal -- deliberately NOT a hash (hashing
# is reserved for the invisible PROGRESS_KEY localStorage namespace below, not for
# anything a viewer of the page can read).
$realHeaderLine = "  <p>$safeTenantName &mdash; $safeReportDate <button type=`"button`" class=`"info-btn`" id=`"howitworks-btn`">&#x1F4A1; How It Works</button> <button type=`"button`" class=`"info-btn`" id=`"theme-toggle`" onclick=`"toggleTheme()`" data-tip=`"Toggle light / dark theme`">&#x1F319; Theme</button></p>"
$demoTenantLabel = 'Demo Tenant (anonymized)'
$demoHeaderLine = "  <p>$demoTenantLabel &mdash; $safeReportDate <button type=`"button`" class=`"info-btn`" id=`"howitworks-btn`">&#x1F4A1; How It Works</button> <button type=`"button`" class=`"info-btn`" id=`"theme-toggle`" onclick=`"toggleTheme()`" data-tip=`"Toggle light / dark theme`">&#x1F319; Theme</button></p>"

$htmlTail = @"
  <div class="kpis" id="kpis"></div>
  <div id="demo-banner"></div>
</header>

<main>
  <div id="progresstoolbar"></div>
  <div id="phases"></div>
  $unplannedMarker
  <div id="unplanned"></div>
  $(if ($ReportSnapshot) { $ReportSnapshot.Html })
</main>
"@

# REMPLAN/tag-display/PROGRESS_KEY head, injected via plain concatenation -- NOT
# inside the interpolated here-string. This ensures PS metacharacters ($( backtick)
# inside the serialized plan JSON are never expanded, regardless of what
# RemediationActions.json Steps strings may contain. The test regex
# `const REMPLAN\s*=\s*(\{.*\});` matches this concatenated form unchanged.
# Built once per OUTPUT (the real file and, when -DemoOutput is set, the second
# share-safe file) since REMPLAN/PROGRESS_KEY/IS_DEMO_OUTPUT differ between the
# two; TAG_DISPLAY_LABELS/TAG_LABEL_STYLE_MAP are identical for both (not personal
# data) and were already computed once, above.
# StrictMode-safe member read/enumerate for either shape the plan takes by the time it is
# serialized: the engine's hashtable (real file) or a ConvertFrom-Json PSCustomObject (the demo
# clone). A bare dot-read of an absent property on a PSCustomObject THROWS under
# `Set-StrictMode -Version Latest`, so the two shapes cannot share one naive accessor.
function Get-PlanMember {
    param($Obj, [Parameter(Mandatory)][string]$Name)
    if ($null -eq $Obj) { return $null }
    if ($Obj -is [System.Collections.IDictionary]) {
        if ($Obj.Contains($Name)) { return $Obj[$Name] }
        return $null
    }
    if ($Obj.PSObject.Properties.Match($Name).Count -gt 0) { return $Obj.$Name }
    return $null
}
function Get-PlanMemberName {
    param($Obj)
    if ($null -eq $Obj) { return @() }
    if ($Obj -is [System.Collections.IDictionary]) { return @($Obj.Keys) }
    return @($Obj.PSObject.Properties.Name)
}

# Identity trim for the right-sizing cohort, applied at the single serialization choke point
# below so BOTH emitted files get it from one place.
#
# TargetLicense.Users carries a record per licensed account, but only the ASSESSED cohort is ever
# RENDERED per-user: rsModel filters on Population === 'Assessed' before it builds a row
# (and, since the card fold, narrows further to the candidates whose target actually differs), and
# no other surface in this dashboard reads the cohort at all. The Excluded and NotAssessed
# records are there so the counts and the reason buckets add up -- and those are AGGREGATE fields,
# computed already. Their Name / UPN / Dept therefore have no consumer anywhere: on the reference
# run that is 443 identity records of 1163, none of them reachable from any pixel, shipped into a
# file a consultant hands to a customer.
#
# BLANKED, NOT REMOVED, deliberately and three ways over: the record still states its own Population
# and reason (the cohort keeps adding up, and a future surface can still count it); the array shape
# stays uniform, so the guard suite's field sweeps still see every property name a non-assessed
# record can carry; and both demo anonymizers stay correct without being told about this at all,
# because both already leave a blank field blank.
function New-IdentityTrimmedPlan {
    param([Parameter(Mandatory)]$Plan)

    $tl = Get-PlanMember -Obj $Plan -Name 'TargetLicense'
    if (-not $tl) { return $Plan }
    $users = @(Get-PlanMember -Obj $tl -Name 'Users')
    if ($users.Count -eq 0) { return $Plan }

    $trimmed = [System.Collections.Generic.List[object]]::new()
    foreach ($u in $users) {
        if ("$(Get-PlanMember -Obj $u -Name 'Population')" -eq 'Assessed') { $trimmed.Add($u); continue }
        # PSObject.Copy() is a SHALLOW clone that preserves property ORDER and value TYPES exactly.
        # A rebuild through a hashtable would reorder the record, and a JSON round-trip would retype
        # every decimal on the real file's payload -- neither is acceptable for a change whose whole
        # point is that nothing else about the output moves.
        if ($u -is [System.Collections.IDictionary]) {
            $c = @{}
            foreach ($k in $u.Keys) { $c[$k] = $u[$k] }
            foreach ($f in @('Name', 'UPN', 'Dept')) { if ($c.ContainsKey($f)) { $c[$f] = '' } }
        } else {
            $c = $u.PSObject.Copy()
            foreach ($f in @('Name', 'UPN', 'Dept')) {
                if ($c.PSObject.Properties.Match($f).Count -gt 0) { $c.$f = '' }
            }
        }
        $trimmed.Add($c)
    }

    # Rebuild the two containers around the new array WITHOUT mutating the caller's plan: the
    # engine's plan object is the caller's own live object, and the demo run renders from a second
    # object built off it. Immutability is the project convention here, not a nicety.
    $tlCopy = [ordered]@{}
    foreach ($k in (Get-PlanMemberName $tl)) { $tlCopy[$k] = $tl.$k }
    $tlCopy['Users'] = $trimmed.ToArray()

    $planCopy = [ordered]@{}
    foreach ($k in (Get-PlanMemberName $Plan)) { $planCopy[$k] = $Plan.$k }
    $planCopy['TargetLicense'] = [PSCustomObject]$tlCopy
    return [PSCustomObject]$planCopy
}

function New-RemediationPlanScriptHead {
    param(
        [Parameter(Mandatory)]$Plan,
        [Parameter(Mandatory)][string]$ProgressKeyValue,
        [Parameter(Mandatory)][bool]$IsDemoOutput
    )
    # T2b attaches a 5th plan key, TargetLicense (the base-license-only view), and BOTH of its
    # halves now reach the page whole:
    #   * the AGGREGATE half -- scalars, cohort counts, reason buckets, the ideal-mix rows,
    #     FamilyLine/ConsolidationLine and the section-3.4 Disclaimer -- is PII-free (SKU /
    #     tier / EUR / counts only) and is what the License Right-Sizing card's figures render;
    #   * Users[] carries UPN / Name / Dept / Evidence per licensed user and drives the card's
    #     candidates table and the per-user evidence view behind it.
    # T3 Task 24 through 26 shipped with Users[] STRIPPED here, because the only demo
    # anonymizer at the time (ConvertTo-DemoAnonymizedPlan) rewrote package Users only, and
    # those rows would have put real identities into the -DemoOutput file that exists precisely
    # to be share-safe. Task 27 taught BOTH demo paths to walk the cohort (the PS-side
    # anonymizer above, which runs BEFORE this function on the demo plan, and the client-side
    # DEMO_Anonymize in the emitted JS), so the strip is gone and the plan is serialized as-is:
    # the real file carries real identities exactly as its package tables always have, and the
    # demo file carries the same records under fake ones. The guard test greps planted
    # identities in both files and sweeps every emitted field name -- see
    # tests/RemediationPlanHtml.Tests.ps1's share-safe Describes.
    #
    # ONE thing is still removed on the way out, and it is removed HERE because this is the single
    # point both files pass through: the identity fields of the cohort records nothing renders --
    # see New-IdentityTrimmedPlan above. That is a payload-weight and data-minimisation trim, not a
    # share-safety mechanism: the demo file's share-safety still rests entirely on the anonymizer.
    $planJson = To-JsonString (New-IdentityTrimmedPlan -Plan $Plan)
    $head  = "<script>`nconst REMPLAN = " + $planJson + ";`n"
    $head += "const TAG_DISPLAY_LABELS = " + $jsTagDisplayLabels + ";`n"
    $head += "const TAG_LABEL_STYLE_MAP = " + $jsTagLabelStyleMap + ";`n"
    # Per-report progress namespace (tenant + run stamp, or the -DemoOutput file's
    # SHA256-hashed tenant substitute -- see ConvertTo-DemoAnonymizedPlan's header
    # comment). localStorage key for the client's "addressed" checkmarks -- unique
    # per report so two customers' dashboards on the same machine never collide.
    # Serialized via To-JsonString so a tenant name containing '</script>' or other
    # markup is \uXXXX-hardened (S1 XSS contract) -- raw ConvertTo-Json would let
    # '<'/'>' through. Injected by concatenation like REMPLAN.
    # PROGRESS_KEY itself stays `const` and holds the real value for non-demo use;
    # ACTIVE_PROGRESS_KEY is the mutable key everything actually reads/writes --
    # DEMO_Anonymize() repoints it at a redacted placeholder when ?demo=1 is active
    # on the REAL file, so the real tenant name never reaches localStorage, an
    # exported progress file, or view-source in that (still not share-safe) view.
    $head += "const PROGRESS_KEY = " + (To-JsonString $ProgressKeyValue) + ";`n"
    # IS_DEMO_OUTPUT (DR-012, decision D4): true only in the server-generated
    # -DemoOutput file -- forces demo state on load (no ?demo=1 needed) and hides
    # the progress Export/Import/Reset controls entirely (see renderProgressToolbar
    # and the demo-detection block in the literal JS below).
    $head += "const IS_DEMO_OUTPUT = " + $(if ($IsDemoOutput) { 'true' } else { 'false' }) + ";`n"
    $head += "var ACTIVE_PROGRESS_KEY = PROGRESS_KEY;`n"
    return $head
}

# Literal JS section -- no PS variable expansion; escHtml and all rendering logic.
# KEEP IN SYNC with escHtml() in M365-Heatmap.ps1 (JS layer XSS protection).
# Shared VERBATIM between the real file and the -DemoOutput file (only the head
# built by New-RemediationPlanScriptHead, above, differs between the two).
$literalJsBlock = (Get-LoaAssessmentSummaryScript) + "`n" + @'

// escHtml -- KEEP IN SYNC with escHtml() usage convention in M365-Heatmap.ps1
function escHtml(s) {
  if (s == null) return '';
  return String(s)
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

// ---- Universal sortable table headers -------------------------------------------
// KEEP IN SYNC with the copy in the sibling dashboard -- this block is byte-identical in
// M365-Heatmap.ps1 and M365-RemediationPlan.ps1. The two files deliberately duplicate
// shared helpers instead of sharing a source file (cleanBody / extractAmount /
// formatRecBody follow the same rule), so the selectors below name widgets only one of
// the two dashboards renders; on the other side those branches simply never match.
//
// Any <table class="lsort"> gets click-to-sort column headers. NOTHING sorts until a
// header is clicked, so each table's deliberate initial order -- affected users A-Z,
// pool rows biggest-reclaim-first, right-sizing candidates delta-descending, the tile
// modal's savings-descending list -- is exactly what renders first.
//
// Rows move as DOM NODES within their own <tbody>. That is what keeps every per-row
// binding intact through a sort: an inline onclick, a data-u / data-tl index attribute,
// a checkbox's .done class and the rowKey it maps to all travel with the row they were
// rendered on, so re-ordering can never re-point a checkbox at a different user. Each
// <tbody> also sorts independently, which keeps a sectioned table (the License Inventory
// splits paid / trial / free) grouped -- rows sort inside their own section.
var LSORT_NOVALUE = /^[\s\u2013\u2014?-]+$/;
var LSORT_ISO  = /^(\d{4})-(\d{2})-(\d{2})$/;
var LSORT_DMY  = /^(\d{1,2})[\/.-](\d{1,2})[\/.-](\d{4})$/;

// The sort key of one rendered cell. '' means "no value", and those always sort last.
// A placeholder is a no-value cell, not the literal glyph: this report renders "-" for an
// unpriced SKU, "--" for a price-unconfirmed delta, a long dash where a user's savings are
// booked under another tile, and "?" for a group whose member count could not be read. The
// "?" matters as much as the dashes -- it sits in an otherwise numeric column, and without
// this it would drag the whole Members column onto the text compare, where 12 sorts before 9.
function lsortCellText(td) {
  if (!td) { return ''; }
  // An explicit key wins. A cell that renders its unit beside the number ("6 seat(s)") is
  // not readable as a number, and rewording the cell to suit the sorter would change what
  // the reader sees -- so the bare value travels in data-sort and the cell keeps its text.
  // Only the pool table's seat column needs this today: a sweep of every sortable column in
  // both dashboards, driven off really-rendered markup, found no other cell that prints a
  // unit inline (euro amounts, percentages and "5 / 10" ratios all read as numbers already).
  var explicit = td.getAttribute ? td.getAttribute('data-sort') : null;
  if (explicit !== null && explicit !== undefined) { return explicit; }
  // The progress column carries no text at all -- its value IS the checkbox state.
  var chk = td.querySelector ? td.querySelector('[data-chk],[data-rs-chk]') : null;
  if (chk) { return chk.classList.contains('done') ? 'done' : 'open'; }
  var s = (td.textContent || '').replace(/\s+/g, ' ').trim();
  return LSORT_NOVALUE.test(s) ? '' : s;
}

// Numeric reading of a rendered cell; NaN when the cell is not a number. Mirrors
// Parse-Decimal (M365-Heatmap.ps1) / ConvertTo-RemDecimal (RemediationEngine.psm1):
// negative-aware, and it reads both the en-GB "1,234.56" the heatmap prints and the
// de-DE "1.234,56" (and bare-thousands "1.234") the remediation plan prints. A group
// separator is only ever recognised in runs of exactly three digits behind a non-zero
// lead, so a genuine "0.123" stays a fraction instead of becoming one hundred and
// twenty-three. "1.234" IS read as 1234, which is right for every amount either dashboard
// prints today; a future column rendering exactly three decimal places would need its own
// rule rather than this one.
function lsortNum(s) {
  var t = String(s).replace(/[\u20AC\u00A3$%\s\u00A0]/g, '');
  if (t.indexOf('/') >= 0) { t = t.split('/')[0]; }   // "5 / 10" seats, "1.234 EUR/yr"
  if (!t) { return NaN; }
  var neg = t.charAt(0) === '-';
  if (neg) { t = t.substring(1); }
  var v = NaN;
  if (/^[1-9]\d{0,2}(\.\d{3})+$/.test(t))     { v = parseFloat(t.replace(/\./g, '')); }
  else if (/^[1-9]\d{0,2}(,\d{3})+$/.test(t)) { v = parseFloat(t.replace(/,/g, '')); }
  else if (/^[\d.]+,\d{1,2}$/.test(t))        { v = parseFloat(t.replace(/\./g, '').replace(',', '.')); }
  else if (/^[\d,]+\.\d{1,2}$/.test(t))       { v = parseFloat(t.replace(/,/g, '')); }
  else if (/^\d+(\.\d+)?$/.test(t))           { v = parseFloat(t); }
  if (isNaN(v)) { return NaN; }
  return neg ? -v : v;
}

// Date reading; NaN when the cell is not a date. Returns a comparable yyyymmdd integer.
// dd/MM/yyyy is the shape every date this report renders already uses (subscription
// renewal dates, the pool package's true-down deadline); the ISO form is accepted too.
function lsortDate(s) {
  var t = String(s).trim(), m = LSORT_ISO.exec(t);
  if (m) { return Number(m[1]) * 10000 + Number(m[2]) * 100 + Number(m[3]); }
  m = LSORT_DMY.exec(t);
  if (m) { return Number(m[3]) * 10000 + Number(m[2]) * 100 + Number(m[1]); }
  return NaN;
}

// The ordering itself, kept pure so it can be reasoned about -- and tested -- without a
// DOM: it takes the column's rendered cell strings and returns row indexes in sorted
// order. A column counts as dates or numbers only when EVERY value-carrying cell in it
// reads as one, so a single text cell keeps the whole column on the text compare. Dates
// are decided before numbers, because "01/02/2026" would otherwise read as the number 1.
function lsortOrder(vals, dir) {
  var filled = [], i;
  for (i = 0; i < vals.length; i++) { if (vals[i] !== '') { filled.push(vals[i]); } }
  var asDate = filled.length > 0 && filled.every(function(v) { return !isNaN(lsortDate(v)); });
  var asNum  = !asDate && filled.length > 0 && filled.every(function(v) { return !isNaN(lsortNum(v)); });
  var keyed = [];
  for (i = 0; i < vals.length; i++) {
    keyed.push({
      i: i,
      empty: vals[i] === '',
      n: asDate ? lsortDate(vals[i]) : (asNum ? lsortNum(vals[i]) : 0),
      s: String(vals[i]).toLowerCase()
    });
  }
  keyed.sort(function(a, b) {
    // An absent value is not a small one, so empty cells sit at the bottom in BOTH
    // directions rather than flipping to the top when the arrow turns over.
    if (a.empty !== b.empty) { return a.empty ? 1 : -1; }
    var c = 0;
    if (!a.empty) { c = (asDate || asNum) ? (a.n - b.n) : a.s.localeCompare(b.s); }
    if (dir < 0) { c = -c; }
    return c || (a.i - b.i);   // stable: equal keys keep the order they were rendered in
  });
  return keyed.map(function(k) { return k.i; });
}

function lsortApply(table, col, dir) {
  var bodies = table.tBodies, b, i;
  for (b = 0; b < bodies.length; b++) {
    var tb = bodies[b], rows = [], vals = [];
    for (i = 0; i < tb.rows.length; i++) {
      rows.push(tb.rows[i]);
      vals.push(lsortCellText(tb.rows[i].cells[col]));
    }
    if (rows.length < 2) { continue; }
    var order = lsortOrder(vals, dir), frag = document.createDocumentFragment();
    for (i = 0; i < order.length; i++) { frag.appendChild(rows[order[i]]); }
    tb.appendChild(frag);
  }
}

// Re-runs the active sort after a table rebuilt its rows in place -- the License Groups
// table replaces its own tbody every time its filter box changes, and without this the
// sort silently reverts while the header still shows an arrow. A table nobody has sorted
// yet carries no state, so it is left exactly as rendered.
function lsortReapply(table) {
  if (!table) { return; }
  var col = table.getAttribute('data-lsort-col');
  if (col === null || col === '') { return; }
  lsortApply(table, Number(col), table.getAttribute('data-lsort-dir') === '-1' ? -1 : 1);
}

function lsortHeaderClick(th, table) {
  var col = th.cellIndex;
  var same = table.getAttribute('data-lsort-col') === String(col);
  var dir = (same && table.getAttribute('data-lsort-dir') === '1') ? -1 : 1;
  table.setAttribute('data-lsort-col', String(col));
  table.setAttribute('data-lsort-dir', dir > 0 ? '1' : '-1');
  var hdr = th.parentNode, i;
  for (i = 0; i < hdr.cells.length; i++) {
    hdr.cells[i].classList.remove('lsort-active');
    hdr.cells[i].classList.remove('lsort-asc');
  }
  th.classList.add('lsort-active');
  if (dir > 0) { th.classList.add('lsort-asc'); }
  lsortApply(table, col, dir);
}

// ONE delegated listener covers every sortable table on the page, including the ones that
// only exist while a modal is open. A header cell that holds a real control (the
// select-all checkbox at the head of the progress column) stays sortable, but the control
// itself keeps its own click -- ticking select-all must never also re-order the table.
document.addEventListener('click', function(e) {
  var t = e.target;
  if (!t || !t.closest) { return; }
  if (t.closest('[data-chk-all],a,button,input,select,label')) { return; }
  var th = t.closest('th');
  if (!th) { return; }
  var table = th.closest('table.lsort');
  if (!table || !table.tHead || !th.parentNode || th.parentNode.parentNode !== table.tHead) { return; }
  lsortHeaderClick(th, table);
});

// Theme toggle: flip data-theme on <html>, persist, sync button label
function toggleTheme(){
  var isLight = document.documentElement.getAttribute('data-theme') === 'light';
  var next = isLight ? 'dark' : 'light';
  if (next === 'light') { document.documentElement.setAttribute('data-theme','light'); }
  else { document.documentElement.removeAttribute('data-theme'); }
  try { localStorage.setItem('loaTheme', next); } catch (e) {}
  updateThemeLabel();
}
function updateThemeLabel(){
  var b = document.getElementById('theme-toggle'); if (!b) return;
  var isLight = document.documentElement.getAttribute('data-theme') === 'light';
  b.textContent = (isLight ? String.fromCodePoint(0x2600, 0xFE0F) : String.fromCodePoint(0x1F319)) + ' Theme';
}
document.addEventListener('DOMContentLoaded', updateThemeLabel);

// Modal close wiring
(function() {
  var overlay = document.getElementById('modal-root');
  var closeBtn = document.getElementById('modal-close-btn');
  if (overlay) overlay.addEventListener('click', function(e) { if (e.target === overlay) overlay.classList.remove('open'); });
  if (closeBtn) closeBtn.addEventListener('click', function() { overlay.classList.remove('open'); });
  document.addEventListener('keydown', function(e) { if (e.key === 'Escape' && overlay) overlay.classList.remove('open'); });
})();

// True only while the detail modal is actually on screen. renderPackageModal()
// unconditionally opens the modal and _modalPkg is NOT cleared on close, so any
// post-action "refresh the open modal" call must gate on this -- otherwise Reset
// or Import would re-open a modal the user had already closed.
function isModalOpen() { var m = document.getElementById('modal-root'); return !!(m && m.classList.contains('open')); }

// ---- Progress tracking ---------------------------------------------------------
// The client works the dashboard like a checklist. Every tick auto-saves to
// localStorage immediately (no Save button) under PROGRESS_KEY (tenant+run stamp,
// injected above) so two customers' dashboards on one machine never collide.
// Honest limit: localStorage is browser+machine-local -- it survives reloads and
// the next day on the same machine, but not a fresh re-download or another PC;
// the Export/Import buttons cover those. Persistence is disabled in demo mode.
var PROGRESS = {};            // rowKey -> true (addressed)
function progLoad() {
  if (DEMO_applied) return;
  try {
    var raw = window.localStorage.getItem(ACTIVE_PROGRESS_KEY);
    if (raw) { var o = JSON.parse(raw); if (o && o.done && typeof o.done === 'object') PROGRESS = o.done; }
  } catch (e) { /* private mode / disabled storage -- stay in-memory */ }
}
function progSave() {
  if (DEMO_applied) return;
  try {
    window.localStorage.setItem(ACTIVE_PROGRESS_KEY, JSON.stringify({ v: 1, key: ACTIVE_PROGRESS_KEY, savedAt: new Date().toISOString(), done: PROGRESS }));
  } catch (e) { /* quota / private mode -- progress stays in-memory this session */ }
}
// Package identity = the engine's own grouping key (Phase|Action for savings,
// C|Action for compliance). The engine merges same-Phase-same-Action rows into one
// package and Action is always set from RemediationActions.json, so this is
// collision-free AND stable across re-renders. Do NOT substitute a render index --
// packages re-sort by savings, which would change the key and orphan saved progress.
function pkgKeyOf(p, isComp) { return (isComp ? 'C' : 'P' + (p.Phase || '')) + '|' + String(p.Action || ''); }
function userKeyOf(u) { return String((u && (u.UPN || u.Name)) || ''); }
function rowKey(p, isComp, u) { return pkgKeyOf(p, isComp) + '||' + userKeyOf(u); }
function pkgKeys(p, isComp) { return asArray(p.Users).map(function(u){ return rowKey(p, isComp, u); }); }
function progCount(keys) { var d = 0; for (var i = 0; i < keys.length; i++) { if (PROGRESS[keys[i]]) d++; } return d; }
function progIsDone(k) { return !!PROGRESS[k]; }
function progToggle(k) { if (PROGRESS[k]) { delete PROGRESS[k]; } else { PROGRESS[k] = true; } progSave(); }
// Sets every key in one bulk operation and saves ONCE -- used by the header
// select-all checkbox so ticking/unticking N rows doesn't trigger N separate
// localStorage writes (unlike calling progToggle in a loop, which would also
// flip each key independently rather than driving them all to the same state).
function progSetMany(keys, done) {
  keys.forEach(function(k) { if (done) { PROGRESS[k] = true; } else { delete PROGRESS[k]; } });
  progSave();
}
// Cross-tile awareness: a user can sit in one savings tile AND one compliance tile
// (the engine adds to both lanes independently). Progress is tracked per tile (per
// task), but we surface a hint so the consultant knows the same person still has an
// open item elsewhere. USER_OCCUR maps UPN -> every tile it appears in; lazily built
// and invalidated (set null) when the data changes (demo rewrites UPNs).
var USER_OCCUR = null;
function buildUserOccur() {
  USER_OCCUR = {};
  function add(p, isComp) {
    if (isTenantPkg(p)) return;  // tenant-level rows are licences, not users
    asArray(p.Users).forEach(function(u) {
      var id = userKeyOf(u);
      if (!id) return;
      var display = p.Display && packageDisplay(p);
      (USER_OCCUR[id] = USER_OCCUR[id] || []).push({ key: rowKey(p, isComp, u), label: display ? display.Title : String(p.Action || ''), isComp: !!isComp });
    });
  }
  asArray(REMPLAN.Phases).forEach(function(ph) { asArray(ph.Packages).forEach(function(p) { add(p, false); }); });
  asArray(REMPLAN.ComplianceLane).forEach(function(p) { add(p, true); });
}
function crossTileHint(u, currentKey) {
  if (!USER_OCCUR) buildUserOccur();
  var occ = USER_OCCUR[userKeyOf(u)] || [];
  var out = '';
  for (var i = 0; i < occ.length; i++) {
    if (occ[i].key === currentKey) continue;   // skip the row we are rendering
    var done = !!PROGRESS[occ[i].key];
    var lane = occ[i].isComp ? 'Compliance' : 'Savings';
    // Colour-coded bubble (green = done, grey = open) in the 'Other track' column.
    // The word gives the status at a glance; the tooltip + aria-label name the
    // track and the exact action for detail / accessibility.
    var tip = 'Also in ' + lane + ' -- ' + (done ? 'done' : 'not yet done') + ': ' + occ[i].label;
    out += '<span class="xt-bub ' + (done ? 'done' : 'open') + '" title="' + escHtml(tip) + '" aria-label="' + escHtml(tip) + '">' + (done ? 'done' : 'open') + '</span>';
  }
  return out;
}
// The "X / Y done" bar, shared by every tile face and every modal that has rows to
// track -- packages, the compliance lane, and the right-sizing tile. Extracted from
// pkgProgressHtml (whose output is unchanged) so the synthetic tile gets the bar its
// neighbours have from the SAME code rather than from a look-alike copy.
function progressBarHtml(done, total) {
  if (total === 0) return '';
  var pct = Math.round(done / total * 100);
  return '<div class="pkg-progress' + (done === total ? ' complete' : '') + '">'
    + '<div class="pp-bar"><div class="pp-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pp-txt">' + done.toLocaleString('en-GB') + ' of ' + total.toLocaleString('en-GB') + ' complete</span></div>';
}
function pkgProgressHtml(p, isComp) {
  var keys = pkgKeys(p, isComp);
  return progressBarHtml(progCount(keys), keys.length);
}
// Right-sizing candidates track in the SAME PROGRESS store as every package row, under
// their own key namespace. Collision-free against pkgKeyOf by construction: every package
// row key is 'P<phase>|<Action>||<upn>' or 'C|<Action>||<upn>', so no package key can ever
// start 'RS|'. Going through the shared store (rather than a second one) is also what
// makes the demo-mode disable, Export/Import and Reset apply to these rows for free.
function rsRowKey(u) { return 'RS|' + userKeyOf(u); }
function rsProgKeys() {
  var m = rsModel();
  return m ? m.movers.map(rsRowKey) : [];
}
function overallCounts() {
  var total = 0, done = 0, products = 0, rooms = 0;
  asArray(REMPLAN.Phases).forEach(function(ph) {
    asArray(ph.Packages).forEach(function(p) {
      var k = pkgKeys(p, false);
      total += k.length;
      done += progCount(k);
      if (asArray(p.Tags).includes('UNASSIGNED_POOL')) products += k.length;
      if (asArray(p.Tags).includes('TEAMS_ROOMS_BASIC')) rooms += k.length;
    });
  });
  var accountRows = total - products - rooms, phaseRows = total;
  asArray(REMPLAN.ComplianceLane).forEach(function(p) { var k = pkgKeys(p, true); total += k.length; done += progCount(k); });
  // The right-sizing candidates are tickable rows on this dashboard, so they belong in the
  // header's worklist count -- a checklist whose overall bar does not move when a row is
  // ticked is worse than no bar. It is a ROW count and never money: nothing here reaches
  // the four header KPIs, which read the engine's own Totals.
  var rk = rsProgKeys();
  total += rk.length; done += progCount(rk);
  var breakdown = ['Phase account rows: ' + accountRows, 'Compliance rows: ' + (total - phaseRows - rk.length)];
  if (products) breakdown.push('License products: ' + products);
  if (rooms) breakdown.push('Room license rows: ' + rooms);
  if (rk.length) breakdown.push('Right-sizing rows: ' + rk.length);
  return { total: total, done: done, explanation: breakdown.join(' · ') + '. Each row counts separately. An account may appear in multiple packages.' };
}
function renderProgressToolbar() {
  var el = document.getElementById('progresstoolbar');
  if (!el) return;
  var c = overallCounts();
  if (c.total === 0) { el.innerHTML = ''; return; }
  var pct = Math.round(c.done / c.total * 100);
  var demoNote = DEMO_applied ? ' <span class="pt-demo">&middot; demo: not saved</span>' : '';
  // DR-012: a -DemoOutput file has nothing to persist or export -- the data was
  // already anonymized before the page was written, and there is no real progress
  // to carry between this throwaway file and anywhere else. Drop the controls
  // entirely rather than leave clickable-but-no-op buttons in a shared file.
  var actionsHtml = (typeof IS_DEMO_OUTPUT !== 'undefined' && IS_DEMO_OUTPUT) ? '' :
      '<span class="pt-actions">'
    +   '<button type="button" class="prog-btn" data-prog="export">Export progress</button>'
    +   '<button type="button" class="prog-btn" data-prog="import">Import progress</button>'
    +   '<button type="button" class="prog-btn ghost" data-prog="reset">Reset</button>'
    +   '<input type="file" id="prog-file" accept="application/json,.json" style="display:none">'
    + '</span>';
  el.innerHTML = '<div class="progress-toolbar">'
    + '<span class="pt-label">Progress</span>'
    + '<div class="pt-bar"><div class="pt-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pt-count" title="' + escHtml(c.explanation) + '">' + c.done.toLocaleString('en-GB') + ' of ' + c.total.toLocaleString('en-GB') + (c.total === 1 ? ' item complete' : ' items complete') + demoNote + '</span>'
    + actionsHtml + '</div>';
}
function progExport() {
  if (DEMO_applied) return;   // demo is throwaway -- never export progress under the anonymized view
  try {
    var data = JSON.stringify({ v: 1, key: ACTIVE_PROGRESS_KEY, savedAt: new Date().toISOString(), done: PROGRESS }, null, 2);
    var blob = new Blob([data], { type: 'application/json' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = 'M365_RemediationProgress_' + String(ACTIVE_PROGRESS_KEY).replace(/[^A-Za-z0-9_.-]+/g, '_') + '.json';
    document.body.appendChild(a); a.click();
    setTimeout(function() { URL.revokeObjectURL(url); if (a.parentNode) a.parentNode.removeChild(a); }, 0);
  } catch (e) { window.alert('Could not export progress in this browser.'); }
}
function progImportFile(file) {
  if (DEMO_applied) return;   // demo is throwaway -- never merge progress into the anonymized view
  if (!file) return;
  var reader = new FileReader();
  reader.onload = function() {
    try {
      var o = JSON.parse(String(reader.result || '{}'));
      var done = (o && o.done && typeof o.done === 'object') ? o.done : null;
      if (!done) { window.alert('No progress data found in that file.'); return; }
      Object.keys(done).forEach(function(k) { if (done[k]) PROGRESS[k] = true; });
      progSave();
      renderPhases(); renderProgressToolbar();
      refreshOpenModal();
    } catch (e) { window.alert('That file is not a valid progress export.'); }
  };
  reader.readAsText(file);
}
function progReset() {
  if (!window.confirm('Clear all "addressed" marks for this report? This cannot be undone.')) return;
  PROGRESS = {}; progSave();
  renderPhases(); renderProgressToolbar();
  refreshOpenModal();
}
// Repaint whichever modal is on screen after a bulk progress change (Reset / Import). Both
// views have to be answered here: the right-sizing one keeps _modalPkg null on purpose, so
// the old `if (_modalPkg && ...)` line would have left its ticked rows showing stale state.
function refreshOpenModal() {
  if (!isModalOpen()) return;
  if (_rsModalActive) { renderRightsizingModal(); return; }
  if (_modalPkg) { renderPackageModal(_modalPkg, _modalIsComp); }
}
function updateModalProgress() {
  var el = document.getElementById('modal-progress');
  if (!el || !_modalPkg) return;
  var keys = pkgKeys(_modalPkg, _modalIsComp);
  var total = keys.length, done = progCount(keys);
  var pct = total ? Math.round(done / total * 100) : 0;
  el.className = 'pkg-progress' + (total && done === total ? ' complete' : '');
  el.innerHTML = '<div class="pp-bar"><div class="pp-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pp-txt">' + done.toLocaleString('en-GB') + ' of ' + total.toLocaleString('en-GB') + ' complete</span>';
}
// Delegated toolbar events (the toolbar innerHTML is re-rendered; delegate from
// the stable #progresstoolbar parent so handlers survive re-render).
(function() {
  var bar = document.getElementById('progresstoolbar');
  if (!bar) return;
  bar.addEventListener('click', function(e) {
    var btn = e.target.closest('[data-prog]');
    if (!btn) return;
    var act = btn.getAttribute('data-prog');
    if (act === 'export') { progExport(); }
    else if (act === 'reset') { progReset(); }
    else if (act === 'import') { var f = document.getElementById('prog-file'); if (f) f.click(); }
  });
  bar.addEventListener('change', function(e) {
    var inp = e.target.closest('#prog-file');
    if (inp && inp.files && inp.files[0]) { progImportFile(inp.files[0]); inp.value = ''; }
  });
})();

// ---- Per-tile CSV export ---------------------------------------------------------
// Exports the OPEN package's affected-user list (exactly what the modal shows,
// including the current addressed/open checkbox state) as a worklist snapshot the
// client can hand to whoever executes the changes. Semicolon delimiter + UTF-8 BOM:
// European Excel opens comma-CSVs as one column and mangles accents without the
// BOM. Money is exported as whole-euro plain integers (no locale grouping, no
// cents) -- sidesteps the dot-vs-comma decimal ambiguity entirely and matches the
// dashboard's own whole-euro fmtEur display convention.
function csvCell(v) {
  var s = v == null ? '' : String(v);
  // Formula-injection guard -- ConvertTo-CsvSafeValue (Helpers.psm1) parity:
  // a leading = or @ or control char is always neutralized with a leading quote;
  // a leading + or - only when the value does NOT parse as a number.
  if (/^[=@\x00-\x1F]/.test(s)) { s = "'" + s; }
  else if (/^[+-]/.test(s) && !isFinite(Number(s))) { s = "'" + s; }
  return '"' + s.replace(/"/g, '""') + '"';
}
function csvDownload(filename, rows) {
  try {
    var body = rows.map(function(r) { return r.map(csvCell).join(';'); }).join('\r\n');
    var blob = new Blob([String.fromCharCode(0xFEFF) + body], { type: 'text/csv;charset=utf-8' });
    var url = URL.createObjectURL(blob);
    var a = document.createElement('a');
    a.href = url;
    a.download = filename;
    document.body.appendChild(a); a.click();
    setTimeout(function() { URL.revokeObjectURL(url); if (a.parentNode) a.parentNode.removeChild(a); }, 0);
  } catch (e) { window.alert('Could not export a CSV in this browser.'); }
}
// The cross-tile bubble as plain text for the CSV's "other track" column.
function crossTileText(u, currentKey) {
  if (!USER_OCCUR) buildUserOccur();
  var occ = USER_OCCUR[userKeyOf(u)] || [];
  for (var i = 0; i < occ.length; i++) {
    if (occ[i].key !== currentKey) { return PROGRESS[occ[i].key] ? 'done' : 'open'; }
  }
  return '';
}
function pkgCsvExport() {
  if (DEMO_applied) return;   // demo is throwaway -- anonymized data must not leave the page as a file
  if (!_modalPkg) return;
  var p = _modalPkg, isComp = _modalIsComp;
  var isTenant = isTenantPkg(p);
  // The Rooms package's rows are Pro licences and the rooms held on each, not unassigned seats.
  var isRooms = asArray(p.Tags).indexOf('TEAMS_ROOMS_BASIC') >= 0;
  var rows = [];
  if (isTenant) {
    rows.push(isRooms ? ['Licence', 'Rooms', 'Annual savings (EUR)', 'Addressed'] : ['SKU', 'Unassigned seats', 'Annual savings (EUR)', 'Addressed']);
    _modalUsers.forEach(function(u) {
      var rk = rowKey(p, isComp, u);
      rows.push([u.Name, u.Dept, Math.round(Number(u.SavingsEUR) || 0), progIsDone(rk) ? 'yes' : 'no']);
    });
  } else {
    var otherLane = isComp ? 'Savings track' : 'Compliance track';
    var head = ['Name', 'UPN', 'Department', 'Assigned licenses', 'Annual license cost (EUR)'];
    // Attributed savings only in the savings lane -- a compliance package must not
    // export a user's savings booked in a different package (single-claimant rule,
    // same gate the modal drill-down enforces via !_modalIsComp).
    if (!isComp) { head.push('Attributed savings (EUR)'); }
    head.push('Addressed', otherLane);
    rows.push(head);
    _modalUsers.forEach(function(u) {
      var rk = rowKey(p, isComp, u);
      var r = [u.Name, u.UPN, u.Dept, u.Licenses, Math.round(Number(u.AnnualCostEUR) || 0)];
      if (!isComp) { r.push(Math.round(Number(u.SavingsEUR) || 0)); }
      r.push(progIsDone(rk) ? 'yes' : 'no', crossTileText(u, rk));
      rows.push(r);
    });
  }
  // Filename: action slug + run stamp only -- never the tenant name (the file may
  // be forwarded outside the org; PROGRESS_KEY's run-stamp segment is not
  // tenant-identifying, mirroring the demo-key reasoning).
  var stamp = String(PROGRESS_KEY).split('::').pop();
  var slug = String(p.Action || 'package').replace(/[^A-Za-z0-9_.-]+/g, '_').replace(/^_+|_+$/g, '') || 'package';
  csvDownload('M365_Remediation_' + slug + '_' + stamp + '.csv', rows);
}

// ---- Formatting helpers --------------------------------------------------------
// This dashboard intentionally renders NO effort hours or payback bands. The engine
// still computes EffortHours/Band (they ride in REMPLAN, reversible) but the
// proposal presents findings, savings, risk, prerequisites and renewal deadlines
// only -- effort/pricing/timeline is a separate fixed-price quotation. Do not
// reintroduce hour or payback figures here.
function asArray(x) { return x == null ? [] : (Array.isArray(x) ? x : [x]); }
// A tenant-level package lists LICENCES, not people (UPN = the part number): the unassigned-seat pool and the
// Teams Rooms Pro-to-Basic package. ONE predicate for every site that must not read a row as a user -- the user
// counts, the cross-tile index, the demo anonymiser, the unit label, the modal. Twin of Test-TenantPackage (PS side).
function isTenantPkg(p) { var t = asArray(p.Tags); return t.indexOf('UNASSIGNED_POOL') >= 0 || t.indexOf('TEAMS_ROOMS_BASIC') >= 0; }

// Use the heatmap's whole-euro format. CSV exports keep their numeric fields.
function fmtEur(n) {
  var v = parseFloat(n);
  return '\u20ac' + (Number.isFinite(v) ? Math.round(v) : 0).toLocaleString('en-GB');
}

function riskChip(risk) {
  var r = String(risk || 'Low');
  var cls = r.toLowerCase() === 'high' ? 'chip-risk-high' : (r.toLowerCase() === 'medium' ? 'chip-risk-medium' : 'chip-risk-low');
  return '<span class="chip ' + cls + '">risk: ' + escHtml(r) + '</span>';
}

// ---- Header KPIs ------------------------------------------------------------
function renderKpis() {
  var t = REMPLAN.Totals || {};
  // Count every work package the dashboard presents -- savings-lane (incl. the
  // zero-savings review/hygiene actions, which are still real work) AND the
  // compliance lane. The KPI is a worklist count, so it covers all tracks.
  var pkgCount = 0;
  asArray(REMPLAN.Phases).forEach(function(ph) { pkgCount += asArray(ph.Packages).length; });
  pkgCount += asArray(REMPLAN.ComplianceLane).length;
  var comp = Number(t.ComplianceCostEUR) || 0;
  var h = '';
  h += '<div class="kpi good" title="Potential savings across all packages. Each account contributes savings to at most one package.">'
    + '<div class="label">' + (REMPLAN.TrialNotice ? 'Annual Optimization Potential' : 'Potential Annual Savings') + '</div><div class="value">' + fmtEur(t.SavingsEUR) + '/yr</div><div class="sub">across all savings packages</div></div>';
  h += '<div class="kpi" title="Includes review packages with no direct savings and the compliance packages.">'
    + '<div class="label">Remediation Packages</div><div class="value">' + pkgCount + '</div><div class="sub">across savings &amp; compliance</div></div>';
  h += '<div class="kpi comp" title="Estimated annual cost to close licensing or security gaps. This cost is separate from potential savings.">'
    + '<div class="label">Potential Compliance Costs</div><div class="value">' + fmtEur(comp) + '/yr</div><div class="sub">estimated coverage cost</div></div>';
  h += '<div class="kpi" title="Each account counts once across savings and compliance packages. License products and room licenses are counted separately.">'
    + '<div class="label">Accounts with Actions</div><div class="value">' + Number(t.UserCount || 0).toLocaleString('en-GB') + '</div><div class="sub">distinct accounts in packages</div></div>';
  document.getElementById('kpis').innerHTML = h;
}

// ---- Phase columns + package cards -------------------------------------------
var PHASE_TITLES = [
  'Phase 1',
  'Phase 2',
  'Phase 3'
];

function packageDisplay(p) {
  var d = p.Display;
  function text(s) { return typeof s === 'string' && s.trim().length > 0; }
  return d && (d.Status === 'Reviewed' || d.Status === 'Fallback') &&
    [d.Title, d.Lead, d.ScopeUnit, d.Verify].every(text) && typeof d.Question === 'string' &&
    Array.isArray(d.Checks) && d.Checks.every(text) &&
    asArray(p.Prerequisites).every(function(s){ return d.Checks.indexOf(s) >= 0; }) &&
    (!p.VerificationQuestion || p.VerificationQuestion === d.Question) &&
    Array.isArray(d.Actions) && d.Actions.length && d.Actions.every(text) ? d : null;
}

function packageInstructions(d) {
  function list(title, items) {
    if (!items.length) return '';
    return '<div class="modal-section"><div class="m-label">' + title + '</div><ul class="lic-list">' +
      items.map(function(s){ return '<li>' + escHtml(s) + '</li>'; }).join('') + '</ul></div>';
  }
  return '<div class="modal-rec package-summary">' + formatAssessmentSummary(d.Lead) + '</div>'
    + list('Before making a change', d.Checks)
    + (d.Question ? '<div class="verify-box">' + escHtml(d.Question) + '</div>' : '')
    + list('Options after approval', d.Actions)
    + '<div class="modal-section"><div class="m-label">After the change</div><p>' + escHtml(d.Verify) + '</p></div>';
}

function pkgCard(p, phaseIdx, pkgIdx) {
  var display = p.Display && packageDisplay(p);
  var save = Number(p.SavingsEUR) || 0;
  var isRooms = asArray(p.Tags).indexOf('TEAMS_ROOMS_BASIC') >= 0;
  var noun = display ? display.ScopeUnit : (isTenantPkg(p) ? (isRooms ? 'room license' : 'license product') : 'account');
  var unit = ' ' + escHtml(noun) + (Number(p.UserCount) === 1 ? '' : 's');
  var amount = save > 0
    ? '<div class="pkg-amount">' + fmtEur(save) + '/yr</div>'
    : '<div class="pkg-amount is-zero">no direct savings</div>';
  var chips = '<span class="chip chip-users">' + Number(p.UserCount || 0) + unit + '</span>' + riskChip(p.RiskClass);
  if (p.DeadlineDate) chips += '<span class="chip chip-deadline">' + escHtml(p.DeadlineLabel || p.DeadlineDate) + '</span>';
  return '<div class="pkg-card" data-phase="' + phaseIdx + '" data-pkg="' + pkgIdx + '">'
    + '<div class="pkg-title">' + escHtml(display ? display.Title : p.Action) + '</div>'
    + amount
    + '<div class="pkg-chips">' + chips + '</div>'
    + pkgProgressHtml(p, false)
    + '</div>';
}

// Phases render as columns 1-3 of a 4-column grid; the compliance lane is the
// 4th column (peach) -- it fills the space the short Phase 3 leaves and reads as
// a parallel track (compliance items are all Phase-3 structural work anyway).
function renderPhases() {
  var phases = asArray(REMPLAN.Phases);
  // The right-sizing tile lands in PHASE 2 -- the verify-first column, which is what
  // right-sizing at Review confidence is. Built once here, outside the loop, so the model is
  // derived a single time per render. Its column falls back to the last one that exists on a
  // payload with fewer than two phases (this script emits three); an empty Phases array leaves
  // it nowhere to attach and it is not drawn.
  var rsm = phases.length ? rsModel() : null;
  var rsTile = rsm ? rsTileHtml(rsm) : '';
  var rsPhaseIdx = Math.min(1, phases.length - 1);
  var h = '<div class="phase-grid">';
  phases.forEach(function(ph, pi) {
    var pkgs = asArray(ph.Packages);
    var sav = 0, usr = 0;
    pkgs.forEach(function(p) {
      sav += Number(p.SavingsEUR) || 0;
      // Tenant-level package rows (the pool's unassigned SKUs, the Rooms package's Pro licences) are
      // not people -- exclude from the phase's "N user(s)" subtotal (their own cards already label
      // them "SKU(s)" / "licence(s)").
      if (!isTenantPkg(p)) { usr += Number(p.UserCount) || 0; }
    });
    // .phase-scroll is the viewport-capped scroll box and .phase-head is the sticky
    // title row INSIDE it -- sticky only works against the element's own scroll
    // container, so the header cannot stay a sibling of the scroll box.
    h += '<div class="phase-col"><div class="phase-scroll"><div class="phase-head"><h2>' + escHtml(PHASE_TITLES[pi] || ('Phase ' + (pi + 1))) + '</h2>';
    // THE SUBTOTAL ABOVE IS COMPUTED FROM `pkgs` ALONE, and the tile below is never in it.
    // That is the point: the tile's euros are a base-license view that the engine's package
    // totals -- and therefore this column's subtotal, the header KPIs and the proposal
    // document -- deliberately do not contain. Adding it here would put right-sizing money
    // into a savings figure the single-claimant rule guarantees is free of it.
    h += '<div class="phase-sub">' + fmtEur(sav) + '/yr &middot; ' + usr.toLocaleString('en-GB') + (usr === 1 ? ' account' : ' accounts') + '</div></div>';
    // Placed in the column's own descending-savings order (the engine sorts each phase's
    // packages that way -- RemediationEngine.psm1) ranked on the figure its face states, so it
    // reads as one of the column's actions rather than as an afterthought pinned to the end.
    var rsHere = (pi === rsPhaseIdx) ? rsTile : '';
    var rsPlaced = !rsHere;
    if (pkgs.length === 0) {
      if (rsHere) { h += rsHere; rsPlaced = true; }
      else { h += '<div class="pkg-empty">' + (REMPLAN.AssessmentTextMode === 'Reviewed'
        ? 'The audit identified no Phase ' + Number(ph.Number) + ' savings packages in this run.'
        : 'Nothing found -- this area is already optimized.') + '</div>'; }
    } else {
      pkgs.forEach(function(p, ki) {
        if (!rsPlaced && (Number(p.SavingsEUR) || 0) < Number(rsm.additional)) { h += rsHere; rsPlaced = true; }
        h += pkgCard(p, pi, ki);
      });
      if (!rsPlaced) { h += rsHere; }
    }
    h += '</div></div>';
  });

  // 4th column -- Compliance (de-risk, not savings)
  var lane = asArray(REMPLAN.ComplianceLane);
  var comp = Number((REMPLAN.Totals || {}).ComplianceCostEUR) || 0;
  // Same scroll box + sticky head as the savings columns -- consistent behaviour across
  // the whole grid, even though this lane is usually short enough never to overflow.
  h += '<div class="phase-col comp-col"><div class="phase-scroll"><div class="phase-head"><h2>Compliance</h2>';
  h += '<div class="phase-sub">' + fmtEur(comp) + '/yr &middot; Estimated coverage cost</div></div>';
  if (lane.length === 0) {
    h += '<div class="pkg-empty">Nothing found -- no compliance licensing gaps were detected.</div>';
  } else {
    lane.forEach(function(p, ci) {
      var display = p.Display && packageDisplay(p);
      var unit = Number(p.UserCount) === 1 ? ' account' : ' accounts';
      h += '<div class="comp-card" data-comp="' + ci + '">'
        + '<div class="pkg-title">' + escHtml(display ? display.Title : p.Action) + '</div>'
        + '<div class="pkg-amount">' + fmtEur(p.ComplianceCostEUR) + '/yr</div>'
        + '<div class="pkg-chips"><span class="chip chip-users">' + Number(p.UserCount || 0) + unit + '</span>' + riskChip(p.RiskClass) + '</div>'
        + pkgProgressHtml(p, true)
        + '</div>';
    });
  }
  h += '</div></div>';

  h += '</div>';
  document.getElementById('phases').innerHTML = h;
  wirePhaseScroll();
}

// ---- Viewport-capped column plumbing -----------------------------------------
// Two states, both purely presentational: .is-overflowing says the column's tile stack
// is taller than the lane the row gave it (so the fade cue is honest -- a short Phase 3
// or Compliance lane stretched to the shared bottom edge has nothing below its last
// tile and never wears one), .is-at-end says the reader has already reached the bottom
// (so the cue clears instead of permanently tinting the last tile). Nothing here reads
// or writes plan data, progress state or sort order.
function syncPhaseScrollCues() {
  var cols = document.querySelectorAll('#phases .phase-col');
  for (var i = 0; i < cols.length; i++) {
    var box = cols[i].querySelector('.phase-scroll');
    if (!box) { continue; }
    // Below the stacking breakpoint the cap is lifted in CSS, which leaves
    // scrollHeight == clientHeight, so this reports "not overflowing" on its own.
    var over = (box.scrollHeight - box.clientHeight) > 2;
    cols[i].classList.toggle('is-overflowing', over);
    cols[i].classList.toggle('is-at-end', !over || (box.scrollTop + box.clientHeight) >= (box.scrollHeight - 2));
  }
}
// Passive, and it touches classList only when the boolean actually flips -- no layout
// work per scroll event beyond the three geometry reads.
function onPhaseScroll(e) {
  var box = e.currentTarget;
  var col = box.parentNode;
  if (!col || !col.classList) { return; }
  var atEnd = (box.scrollTop + box.clientHeight) >= (box.scrollHeight - 2);
  if (col.classList.contains('is-at-end') !== atEnd) { col.classList.toggle('is-at-end', atEnd); }
}
// Re-run after every renderPhases(): innerHTML replacement drops the old nodes and
// their listeners with them, so these are re-attached rather than accumulated.
function wirePhaseScroll() {
  var boxes = document.querySelectorAll('#phases .phase-scroll');
  for (var i = 0; i < boxes.length; i++) {
    boxes[i].addEventListener('scroll', onPhaseScroll, { passive: true });
  }
  syncPhaseScrollCues();
}
// One rAF-coalesced resize handler for the whole grid: the cap is viewport-relative,
// so which columns overflow changes as the window changes.
var PHASE_CUE_RAF = 0;
window.addEventListener('resize', function() {
  if (PHASE_CUE_RAF) { return; }
  PHASE_CUE_RAF = requestAnimationFrame(function() { PHASE_CUE_RAF = 0; syncPhaseScrollCues(); });
}, { passive: true });

// ---- Unplanned appendix (loud-lockstep: money figures never vanish silently) --
// When empty the PS layer already emitted a static <!-- unplanned: none --> marker.
function renderUnplanned() {
  var up = asArray(REMPLAN.Unplanned);
  var el = document.getElementById('unplanned');
  if (up.length === 0) { el.innerHTML = ''; return; }
  var h = '<div class="unplanned-section"><h2>Additional findings -- detected by the assessment but not yet part of a remediation package</h2>'
        + '<div class="section-desc">These categories carry money figures that are not yet grouped into a package above, so they are listed here rather than left out of the total. '
        + 'Review each one in the per-user assessment.</div>';
  up.forEach(function(u) {
    h += '<div class="unplanned-row">'
      + '<span class="u-tag">' + escHtml(u.Tag) + '</span>'
      + '<span>' + Number(u.Users || 0) + (Number(u.Users) === 1 ? ' account' : ' accounts') + '</span>'
      + '<span>' + fmtEur(u.SavingsEUR) + '/yr savings</span>'
      + '<span>' + fmtEur(u.ComplianceCostEUR) + '/yr compliance</span>'
      + '</div>';
  });
  h += '</div>';
  el.innerHTML = h;
}

// ==== License Right-Sizing tile ================================================
// ONE ACTION TILE in the Phase 2 column, painting REMPLAN.TargetLicense (built by
// modules/TargetLicense.psm1 via the engine), with everything else behind its click-modal.
//
// Two reductions got it here. The second tab shipped in PR #137 was withdrawn 2026-08-02:
// on the reference run it spent a page of cohort machinery -- X->Y KPIs, candidate tiles, a
// ten-rung mix table, five cohort paragraphs and a 720-row browse list -- on 19 candidate
// changes worth EUR 1,361/yr, which is 1.3% of a EUR 108k report. The full-width card that
// replaced it inverted that ratio but kept the wrong ADDRESS: below the phase grid, where
// the owner's verdict was that it "sits all the way at the bottom, the customer will never
// see it". So it is now shaped like what it is -- one more action to work through, in the
// column of actions that need verifying first, opening the same way every neighbour does.
//
// All money here is BASE-LICENSE-ONLY (see the section-3.4 disclaimer the modal renders),
// and the tile FACE states only the part of it no package in these columns already books
// (rsTileHtml documents why that distinction is load-bearing). The per-user evidence view
// survives unchanged and is reachable ONLY from a row of the candidates table.
//
// Internal-vocabulary mappers, shared by the candidates table and the per-user
// drill-down modal below it. The model speaks its own tokens -- 'WithTeams', ladder tier
// codes ('F3', 'BusinessPremium', 'ExoOnly') -- and none of that is customer prose, so none
// of it may reach the page. Both are TOTAL: an unrecognised value returns a generic phrase
// or an empty string, NEVER the token itself, so a future model value degrades to vaguer
// copy (or an omitted clause) instead of leaking an internal name onto a customer
// deliverable. Every return is a LITERAL (no payload text passes through), which is why
// their output is spliced unescaped -- if you ever return part of the input, escHtml it at
// the same time. File-scope rather than nested: the per-user evidence modal they serve is
// built at click time, outside the candidates table's own closure, and a second copy of this
// vocabulary is exactly the drift a single mapper exists to prevent.
function rsTeamsProse(t) {
  if (t === 'NoTeams') { return 'without Teams'; }
  if (t === 'WithTeams') { return 'with Teams'; }
  return '';
}
// Ladder rung -> the label a customer would recognise. E-/F-codes are already Microsoft's
// own public names and pass through; the compound Business rungs and the Exchange-only rung
// are not. An unranked tier can legitimately flow through the model (T2b: CurrentTier is not
// guaranteed to be a ladder rung), and it returns '' so the caller omits the clause.
function rsTierProse(t) {
  var m = {
    'E5': 'E5', 'E3': 'E3', 'E1': 'E1', 'F3': 'F3', 'F1': 'F1',
    'BusinessPremium': 'Business Premium', 'BusinessStandard': 'Business Standard',
    'BusinessBasic': 'Business Basic', 'ExoOnly': 'Exchange Online only'
  };
  var k = String(t || '');
  return Object.prototype.hasOwnProperty.call(m, k) ? m[k] : '';
}
// Accuracy-fold code -> the sentence a customer can act on. THIRD mapper on the same contract as
// the two above (TOTAL, literal-only returns, spliced unescaped), and file-scope for the same
// reason: two surfaces now state these causes -- the blocked-cohort summary and the per-user fold
// -- and a second copy of the vocabulary is exactly the drift a single mapper exists to prevent.
// 'UNMEASURED_SOURCE' is a token the model uses to reason with; it is not something to put in front
// of a reader, and until now the drill-down printed it verbatim.
// Every return is a CLAUSE, so a caller can write "N held because " + prose and get a sentence.
// An unrecognised code degrades to the generic clause rather than leaking the raw token: a code
// added to the model later reaches this page as vaguer copy, never as jargon.
function rsBlockCodeProse(c) {
  var m = {
    'UNMEASURED_SOURCE': 'the usage data the lower base depends on was not measured this run',
    'LITIGATION_HOLD': 'a litigation hold is set on the mailbox',
    'EDISCOVERY_HOLD': 'an eDiscovery hold is set on the mailbox',
    'RETENTION_HOLD': 'a retention policy hold is set on the mailbox',
    'HOLD_EXCLUSION_ONLY': 'the mailbox carries a policy exclusion marker, which does not show that anything is preserved',
    'HOLD_UNESTABLISHED': 'the mailbox carries a hold or retention marker that does not establish what is preserved',
    'ARCHIVE_PRESENT': 'an archive mailbox is present',
    'MAILBOX_QUOTA': 'the mailbox is larger than the lower base can hold',
    'TEAMS_ADDON_DEPENDENCY': 'a held Teams-dependent add-on requires the Teams entitlement the current base supplies',
    'RECENT_COPILOT_USE': 'recent Copilot use is recorded or cannot be ruled out, and the usage figures this view reads do not include it',
    'TELEPHONE_SERVICE': 'the licenses held include Teams Phone, a calling plan or calling minutes beside Phone System, or Phone System with calls recorded or not ruled out, and the target is not shown to keep both Teams and Phone System',
    'VDI_OR_CLOUD_PC': 'a held Windows 365 Cloud PC license requires Intune, Entra ID P1 and Windows Enterprise, which the lowest rungs do not carry',
    'CLOUD_PC_PLAN': 'for the Windows 365 Cloud PC this account holds, this view considers no plan below Microsoft 365 E3',
    'CLOUD_PC_E3_NOT_BOOKED': 'this export shows no amount booked under a Frontline Right-Sizing finding for this account, which holds a Windows 365 Cloud PC',
    'CLOUD_PC_E3_UNKNOWN': 'this export has no column with the amount booked per finding, so this view cannot read what a Frontline Right-Sizing finding booked for this account, which holds a Windows 365 Cloud PC',
    'FRONTLINE_HELD': 'the Frontline finding for this account is held for review, so a Frontline plan is not offered as the target',
    'F3_TO_F1_HELD': 'the finding that proposes Microsoft 365 F1 for this account is held for review, so F1 is not offered as the target',
    'F3_TO_F1_NOT_PROPOSED': 'the assessment books no move to Microsoft 365 F1 for this account, so F1 is not offered as the target',
    'F3_TO_F1_UNKNOWN': 'this export does not show whether the assessment proposes Microsoft 365 F1 for this account, so F1 is not offered as the target',
    'SHARED_ACTIVATION': 'the current base includes shared computer activation, which the account may use and the lower base does not include',
    'AVD_RIGHTS': 'the current base includes Azure Virtual Desktop access rights that the lower base does not, and this view cannot confirm that another license keeps them',
    'TEAMS_DESKTOP_CLIENT': 'the Teams desktop client is in use, so this is not a web-only or mobile-only profile',
    'INTUNE_ENTITLEMENT': 'the lower base does not carry the Intune device management the current one provides',
    'RISK_CA_P2': 'risk-based Conditional Access is in scope and the lower base does not carry Entra ID P2'
  };
  var k = String(c || '');
  return Object.prototype.hasOwnProperty.call(m, k) ? m[k] : 'a condition was recorded while the target base was worked out';
}

// The candidate rows behind the per-user evidence view, in rendered order so a row's
// data-tl index is its index here. Populated by rsModel(), read by the modal.
var _rsUsers = [];
// True while the right-sizing modal (or its per-user evidence view) is the modal on screen.
// It is what routes the evidence view's Back link home, and it is deliberately a THIRD state
// alongside _modalPkg/_modalIsComp rather than a fourth package-shaped fake: this view has no
// package behind it, and pretending otherwise is how Reset/Import would try to re-render it
// as one.
var _rsModalActive = false;

// Partnumber -> the name a customer would recognise, built by rsModel() from the
// payload's own MixRows (see there for why the payload rather than a second SKU table). File
// scope for the same reason the three prose mappers below are: the per-user evidence modal is
// built at click time, outside the candidates table's own closure, and it renders the SAME two
// stacks that table does. A second copy of this lookup is exactly the drift that let the table
// say "Office 365 E3 -> Office 365 F3 EEA (no Teams)" while the modal it opened said
// "ENTERPRISEPACK -> Office_365_F3_EEA_(no_Teams)" underneath. TOTAL: a rung MixRows never
// priced returns its partnumber unchanged -- vaguer than the friendly name, never wrong, and
// never the literal "undefined".
var _rsFriendly = {};
function rsSkuName(s) {
  var k = String(s || '');
  return Object.prototype.hasOwnProperty.call(_rsFriendly, k) ? _rsFriendly[k] : k;
}

// Does the model's target actually MOVE this user? Three axes, because the model can move any
// one of them independently: the partnumber (a spelling/edition change), the ladder tier, or
// the Teams position (an EEA unbundle keeps the tier). T2b hard contract -- the Review
// confidence marker keys off this, and since the fold so does the shortlist's own membership
// test, because a same-tier entitlement disclosure (A2 class, the 105-TeamsPhone population)
// sets Review = true BY DESIGN on a row that is not moving at all, and printing "Review" there
// asks the reader to review a change nobody proposed.
function rsIsTargetMove(u) {
  if (!u) { return false; }
  return String(u.TargetBaseSku || '') !== String(u.CurrentBaseSku || '')
      || String(u.TargetTier || '')    !== String(u.CurrentTier || '')
      || String(u.TargetTeams || '')   !== String(u.CurrentTeams || '');
}

// EVERYTHING THE TILE AND ITS MODAL BOTH NEED, derived once. Returns null when there is no
// tile to draw, which is also the signal every caller uses to stand down -- rsProgKeys, the
// phase-column emitter and the modal all gate on it, so the tile, its progress rows and its
// modal can never disagree about whether right-sizing has anything to say on this run.
//
// THREE null cases, all deliberate:
//   * no aggregate at all -- an older CSV pair carries none;
//   * AssessedCount <= 0 -- nothing could be assessed;
//   * no candidate on either counter -- nobody is moving.
// The first two are RC2 class: "nobody needs a base change" is a FINDING and it is false of a
// view that was never computed, so absence claims less, which here is the honest amount. The
// third is the owner's call of 2026-08-02 -- a "nothing to do" tile in a column of actions is
// noise, and the counts still reach the reader through the proposal document.
function rsModel() {
  // Cleared on EVERY call, not only on the populated path: this runs again on each render (the
  // ?demo=1 switch repaints the grid), and a stale array left by a previous payload would leave
  // data-tl indices addressing rows that are no longer on screen.
  _rsUsers = [];
  var tl = REMPLAN.TargetLicense;
  if (!tl || Number(tl.AssessedCount || 0) <= 0) { return null; }

  // The card and its drill-down share the same labels, including retained add-ons.
  _rsFriendly = Object.assign(Object.create(null), tl.LicenseNames || {});
  asArray(tl.MixRows).forEach(function(r) {
    var k = String((r && r.TargetSku) || '');
    if (k && r.TargetSkuFriendly) { _rsFriendly[k] = String(r.TargetSkuFriendly); }
  });

  // THE CANDIDATES. The same population MixRows' MoverCount sums to, derived from the SAME
  // three axes the model moves independently (partnumber, ladder tier, Teams position) via the
  // shared rsIsTargetMove -- never from a single flag that could drift away from them. Blocked,
  // validated, dependency-held and compliance-offset rows all stand still on all three axes by
  // construction, so none of them can appear here.
  _rsUsers = asArray(tl.Users).filter(function(u) {
    return u && u.Population === 'Assessed' && rsIsTargetMove(u);
  });
  // Biggest delta first: this is a shortlist to act on, not an A->Z directory.
  _rsUsers.sort(function(a, b) {
    return Number(b.DeltaBaseAnnualEUR || 0) - Number(a.DeltaBaseAnnualEUR || 0)
      || String(a.Name || a.UPN || '').localeCompare(String(b.Name || b.UPN || ''), 'en-US')
      || String(a.UPN || '').localeCompare(String(b.UPN || ''), 'en-US');
  });
  var rsMovers = _rsUsers;

  // The engine's own candidate total, summed from the rows' OWN MoverCount (never from
  // UserCount, which counts everyone whose target is that rung -- movers and stayers alike).
  // It is the honest count when the payload carries no per-user cohort to shortlist: a tile
  // that said "no changes identified" there would report a payload gap as a clean bill.
  var rsMixMovers = 0;
  asArray(tl.MixRows).forEach(function(r) { rsMixMovers += Number((r && r.MoverCount) || 0); });
  // The headline reports the ENGINE's figure whenever the two disagree. This line used to be a
  // truthiness test that took the cohort's own length whenever it had one, so ANY non-empty
  // cohort won -- including a partial one. Users[] is already trimmed by population at the payload
  // choke point and could be trimmed further; MixRows' MoverCount sum is tenant-level and cannot
  // be, which makes it the safer of the two to headline. The table is unaffected: it renders
  // whatever rows exist, because it is a shortlist to act on rather than a directory, and five
  // real rows under a heading that admits to nine is the honest shape of a trimmed payload. On
  // every payload this script emits the two agree exactly.
  var rsCount = (rsMovers.length === rsMixMovers) ? rsMovers.length : rsMixMovers;
  if (rsCount <= 0 && rsMovers.length === 0) { return null; }

  return {
    tl: tl,
    movers: rsMovers,
    count: rsCount,
    assessed: Number(tl.AssessedCount || 0),
    opp: Number(tl.OpportunityAnnualEUR || 0),
    committed: Number(tl.CommittedAnnualEUR || 0),
    // THE FACE FIGURE, and the one number on this tile that may sit beside the packaged
    // actions in the same column. See rsTileHtml for why it can never be the opportunity.
    additional: Number(tl.AdditionalAnnualEUR || 0),
    validated: Number(tl.CorrectlySizedCount || 0),
    // ONE "held" number, not three. Blocked, dependency-held and compliance-offset are three
    // different reasons for the same outcome -- the account stays on the base it holds -- and
    // the rarer two are zero on most tenants. Enumerating states nobody is in was a good part
    // of what made the withdrawn tab read as machinery. None of the three is "validated": that
    // word belongs to CorrectlySized alone, and the sentence keeps them either side of its "and".
    held: Number(tl.BlockedCount || 0)
        + Number(tl.DependencyHeldCount || 0)
        + Number(tl.OffsetByComplianceCount || 0),
    onPrem: Number(tl.BlockedOnPremMailboxCount || 0)
  };
}

// THE TILE FACE, built to be indistinguishable from the packages beside it: same .pkg-card
// shell, same title/amount/chips/progress order, same click-to-modal behaviour.
//
// MONEY INTEGRITY -- the constraint this whole tile is built around. The face states
// AdditionalAnnualEUR (EUR 537 on the reference run), NEVER OpportunityAnnualEUR (EUR 1,361).
// The difference between them, CommittedAnnualEUR, is base-move money that the packages in
// THESE SAME COLUMNS already book, and every neighbouring tile obeys the single-claimant rule
// -- so a face stating the whole opportunity would sit in a grid where a reader adds the tiles
// up and double-counts EUR 824 of it. The full opportunity is still stated, once, inside the
// modal, where the do-not-double-count footnote is next to it to explain the relationship.
function rsTileHtml(m) {
  if (!m) return '';
  var keys = m.movers.map(rsRowKey);
  var chips = '<span class="chip chip-users">' + m.count + (m.count === 1 ? ' candidate change' : ' candidate changes') + '</span>'
            // Styled as a risk chip (the steel of chip-risk-medium) because it carries the same
            // instruction those chips do -- confirm before acting. Every candidate here is
            // Review confidence by construction, so the chip is a constant, not a field read.
            + '<span class="chip chip-risk-medium">confidence: Review</span>';
  return '<div class="pkg-card rs-tile" data-rs="1">'
    + '<div class="pkg-title">License Right-Sizing</div>'
    + '<div class="pkg-amount">' + fmtEur(m.additional) + '/yr</div>'
    + '<div class="pkg-amount-note">beyond the packaged actions</div>'
    + '<div class="pkg-chips">' + chips + '</div>'
    + progressBarHtml(progCount(keys), keys.length)
    + '</div>';
}

// The tile's click-modal: everything the withdrawn full-width card carried, unchanged in
// substance. The candidates table first, one honest sentence for everyone else, the
// do-not-double-count footnote, and the locked disclaimer adjacent to the money it qualifies.
function renderRightsizingModal() {
  var m = rsModel();
  if (!m) return;
  var tl = m.tl, rsMovers = m.movers, rsCount = m.count;
  var rsAssessed = m.assessed, rsOpp = m.opp, rsCommitted = m.committed;
  var rsValidated = m.validated, rsHeld = m.held, rsOnPrem = m.onPrem;
  // Not a package view: Reset/Import must not try to re-render this as one (showHowItWorks
  // clears the same two). _rsModalActive is what routes the evidence view's Back link home.
  _modalPkg = null; _modalIsComp = false; _rsModalActive = true;

  var h = '<h3>License Right-Sizing'
        + (rsCount > 0
            ? ' <span class="rs-headline">' + rsCount + (rsCount === 1 ? ' candidate change, ' : ' candidate changes, ') + fmtEur(rsOpp) + '/yr identified</span>'
            : '')
        + '</h3>';
  if (tl.ReviewNote) { h += '<div class="section-desc">' + escHtml(tl.ReviewNote) + '</div>'; }
  // The zero-mover lead is gated on the ROWS as well as the count, so the mirror image of the
  // trimmed-payload case above (an aggregate reporting nothing while the cohort carries movers)
  // can never print "No base-license changes identified" over a populated table.
  h += '<div class="section-desc">' + ((rsCount > 0 || rsMovers.length)
      ? 'Base-license fit check -- candidate changes at Review confidence, verify the evidence before acting.'
      : 'No base-license changes identified.') + '</div>';

  if (rsMovers.length) {
    // Same affordance line the package modals carry, so the two behave alike to a reader who
    // has just come from one: the row opens the evidence, the box records that it was handled.
    h += '<div class="modal-section"><div class="m-label">Candidate changes (' + rsMovers.length + ')'
       + ' &middot; Select a row for evidence and mark it complete after review.</div>';
    h += '<div id="modal-progress" class="pkg-progress"></div>';
    // Column three is headed "Candidate base", never "Target base": every row here is a
    // proposal at Review confidence, and a "target" heading reads as a decision already taken.
    // The euro column is the DELTA a move saves, never the rung's cost.
    h += '<table class="modal-table lsort"><thead><tr><th class="chk-cell"></th><th>User</th><th>Current base</th><th>Candidate base</th>'
       + '<th class="num">Base delta &#8364;/yr</th><th>In plan</th></tr></thead><tbody>';
    rsMovers.forEach(function(u, i) {
      // Realization is the SAME engine field the withdrawn tab's status chip read. Committed
      // means the base move is already a remediation action above, and the chip exists so a
      // reader scanning this table can see which euros the footnote below is talking about. It
      // is never SUMMED here: Committed is a slice-level total in the aggregate, and a per-user
      // sum over the chipped rows is a different (larger) number.
      var rsInPlan = String(u.Realization || '') === 'Committed'
        ? '<span class="chip chip-committed">in plan</span>' : '';
      // PRICE-GUARDED CANDIDATE. The move is real; the target rung carries no price row, so the
      // engine books a delta of zero rather than inventing one. Rendered through fmtEur like
      // every other row that arrives as a flat "0 EUR" -- a confident claim that this change is
      // worth nothing, which is not what was measured. The row keeps its place on the shortlist
      // (it is still a candidate worth acting on), states the unknown next to the target it
      // applies to, and shows a dash where the money would be. The booked value stays 0; nothing
      // here invents an amount, and the marker is a LITERAL so it needs no escaping.
      var rsUnpriced  = u.PriceGuarded ? ' <span class="text-muted">(price unconfirmed -- no saving booked)</span>' : '';
      var rsDeltaCell = u.PriceGuarded ? '--' : (fmtEur(u.DeltaBaseAnnualEUR));
      // Tickable exactly like a package row, in the shared PROGRESS store under the RS
      // namespace. Its own data- attribute (never [data-chk]) so the delegated handler can
      // route it without the package path's _modalPkg/_modalUsers, which this view has none
      // of -- and index-only, so no user string lands in an attribute.
      var rsDone = progIsDone(rsRowKey(u));
      h += '<tr class="u-row' + (rsDone ? ' done' : '') + '" data-tl="' + i + '">'
         + '<td class="chk-cell"><span class="row-chk' + (rsDone ? ' done' : '') + '" data-rs-chk="1" data-u="' + i + '" role="checkbox" aria-checked="' + (rsDone ? 'true' : 'false') + '" title="Mark addressed"></span></td>'
         + '<td>' + escHtml(u.Name || u.UPN || '') + '</td>'
         + '<td>' + escHtml(rsSkuName(u.CurrentBaseSku)) + '</td>'
         + '<td>' + escHtml(rsSkuName(u.TargetBaseSku)) + rsUnpriced + '</td>'
         + '<td class="num">' + rsDeltaCell + '</td>'
         + '<td>' + rsInPlan + '</td></tr>';
    });
    h += '</tbody></table></div>';
  } else if (rsCount > 0) {
    // Candidates exist per the aggregate, but this payload carries no cohort to shortlist -- a
    // shape this script no longer emits, answered anyway because the alternative is a card that
    // states a count and then shows nothing at all.
    h += '<div class="section-desc">Per-user candidate detail is not carried in the report payload -- the count above is the tenant-level roll-up.</div>';
  }

  // EVERYONE ELSE, in one sentence. The on-premises clause is ADDITIVE CONTEXT and never a
  // per-row causation claim: it is read straight off the aggregate rather than recounted here,
  // so this card and the proposal document print one number. It matters because "held"
  // otherwise invites the reader to expect a better re-run, and where the mailbox is
  // on-premises Microsoft 365's usage reports can never see it.
  var rsHeldNote = (rsOnPrem > 0)
    ? '. ' + rsOnPrem + (rsOnPrem === 1 ? ' mailbox is' : ' mailboxes are') + ' on-premises. Microsoft 365 usage reports cannot show on-premises email activity.'
    : '.';
  // The DENOMINATOR leads: "193 validated and 507 held" reads as the whole tenant until the
  // reader works out it is 700 of 719 assessed accounts. Naming the assessed population first
  // makes the shortlist above proportionate rather than alarming, and costs one clause.
  h += '<div class="section-desc" style="margin-top:14px">Assessed accounts: ' + rsAssessed + '. Correctly licensed: ' + rsValidated + '. Kept on the current base license pending review: ' + rsHeld + rsHeldNote + '</div>';

  // Do-not-double-count. The headline figure is the WHOLE base opportunity, part of which the
  // packages above already book; without this line a reader adds the two together. fmtEur over
  // the aggregate's own Committed total -- see the chip comment for why it is never re-summed.
  // It qualifies the OPPORTUNITY, deliberately, not "the changes above": the table's "in plan"
  // chips are slice-level membership, so adding up the chipped rows gives a larger figure than
  // this one (EUR 856.08 against EUR 823.68 on the reference run). Both numbers are right, and
  // wording that invites the reader to reconcile them invites a discrepancy that is not there.
  if (rsCommitted > 0) {
    h += '<div class="section-desc text-muted">' + fmtEur(rsCommitted) + '/yr of the opportunity above is already captured by packages in this plan. Avoid counting it twice.</div>';
  }

  // Section-3.4 locked disclaimer, authored ASCII in TargetLicense.psm1 and rendered verbatim,
  // adjacent to the money it qualifies. In one modal there is nowhere else it could go, which
  // is half the point of the fold -- but adjacency is a contract, so it stays pinned.
  if (tl.Disclaimer) { h += '<div class="methodology">' + escHtml(tl.Disclaimer) + '</div>'; }
  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
  rsUpdateModalProgress();
}

// The RS modal's own progress bar refresher. Deliberately separate from updateModalProgress:
// that one reads _modalPkg, which this view sets to null precisely so Reset/Import cannot
// mistake it for a package -- so it early-returns here and would silently leave the bar empty.
function rsUpdateModalProgress() {
  var el = document.getElementById('modal-progress');
  if (!el || !_rsModalActive) return;
  var keys = rsProgKeys();
  var total = keys.length, done = progCount(keys);
  var pct = total ? Math.round(done / total * 100) : 0;
  el.className = 'pkg-progress' + (total && done === total ? ' complete' : '');
  el.innerHTML = '<div class="pp-bar"><div class="pp-fill" style="width:' + pct + '%"></div></div>'
    + '<span class="pp-txt">' + done.toLocaleString('en-GB') + ' of ' + total.toLocaleString('en-GB') + ' complete</span>';
}

// One chip per candidate, used by the per-user evidence view below. It draws on the same
// vocabulary the card's summary sentence does, so the shortlist and the tenant summary cannot
// tell different stories about the same account:
//   held for review    -- a lower rung fitted the usage and a safety floor withheld it
//   held by dependency -- the usage supports less; a held add-on pins the base (T3-26)
//   validated          -- no base change identified; 0 EUR base opportunity
//   price unconfirmed  -- a move was identified, its target price was not (no saving booked)
//   not cost-effective -- a lower base exists but the add-ons it forces back cost more
//   Committed          -- a base move this plan already packages as a remediation action
//   Additional         -- a base candidate identified beyond those packages
// Build-TargetLicenseModel makes these mutually exclusive (every branch returns), so today the
// order changes nothing. It is written worst-case-first anyway, as the safe failure mode if that
// ever stops holding: a refusal to advise must never surface as 'validated', and a genuinely
// correctly-licensed account must never surface as a candidate for a change.
function rsBucketChip(u) {
  if (!u) { return '<span class="chip chip-neutral">--</span>'; }
  if (u.Blocked) { return '<span class="chip chip-blocked">held for review</span>'; }
  // Checked BEFORE the validated arm below, deliberately. These two used to be the same engine
  // flag, and the whole point of separating them is that a dependency-forced stay must never read
  // as a validation -- so if a model regression ever set both, the cautious label has to win.
  if (u.DependencyHeld) { return '<span class="chip chip-neutral">held by dependency</span>'; }
  if (u.CorrectlySized) { return '<span class="chip chip-validated">validated</span>'; }
  if (u.PriceGuarded) { return '<span class="chip chip-neutral">price unconfirmed</span>'; }
  if (u.Clamped) { return '<span class="chip chip-neutral">not cost-effective</span>'; }
  var r = String(u.Realization || '');
  if (r === 'Committed') { return '<span class="chip chip-committed">Committed</span>'; }
  if (r === 'Additional') { return '<span class="chip chip-additional">Additional</span>'; }
  return '<span class="chip chip-neutral">--</span>';
}

// Second-level detail for one assessed user: current stack -> target stack -> delta -> status
// -> accuracy fold -> evidence. Index-only lookup via _rsUsers, so no user string ever travels
// in an attribute or a handler. Evidence is authored identifier-free by TargetLicense.psm1;
// escHtml still guards every field it and the stacks are built from (XSS posture).
function showRightsizingUserModal(i) {
  var u = _rsUsers[i];
  if (!u) return;
  var isMove = rsIsTargetMove(u);
  // Through rsSkuName on BOTH sides, the same lookup the card's table uses. This modal opens
  // FROM that table, and it used to print the partnumbers underneath a row that had just named
  // the licenses in full -- "ENTERPRISEPACK -> Office_365_F3_EEA_(no_Teams)" against
  // "Office 365 E3 -> Office 365 F3 EEA (no Teams)". Microsoft Learn's friendly names are the
  // only customer-visible SKU naming in this deliverable. The lookup is TOTAL, so a retained
  // add-on (never a base rung, so never in MixRows) passes through unchanged rather than
  // vanishing. Still escHtml'd: these are payload strings like any other.
  var curAdds = asArray(u.RetainedAddOns).map(rsSkuName);
  var cur = escHtml(rsSkuName(u.CurrentBaseSku) + (curAdds.length ? ' + ' + curAdds.join(' + ') : ''));
  var tgt = escHtml(asArray(u.TargetStack).map(rsSkuName).join(' + '));
  var h = '<h3>' + escHtml(u.Name || u.UPN || 'User') + ' -- target base</h3>';
  h += '<div class="modal-section"><div class="m-label">Current stack &#8594; target stack</div>'
     + '<div class="rs-flow">' + cur + ' <span class="rs-arrow">-&gt;</span> ' + tgt + '</div>'
     + '<div class="section-desc">' + (isMove
         ? 'Retained add-ons carry across unchanged -- only the base license differs.'
         : 'The base license is unchanged: this account stays on the base it holds today.')
     + '</div></div>';

  // Base delta, with the ladder move stated in customer prose. Both mappers are TOTAL and
  // return '' on an unrecognised token, so an unranked tier omits the clause instead of
  // printing 'BusinessPremium' at a customer. A clause is added only where that axis actually
  // moved -- naming the current Teams position on a row that keeps it reads as a change.
  var rsBits = [];
  var tierFrom = rsTierProse(u.CurrentTier), tierTo = rsTierProse(u.TargetTier);
  if (isMove && tierFrom && tierTo && tierFrom !== tierTo) { rsBits.push(tierFrom + ' to ' + tierTo); }
  var teamsFrom = rsTeamsProse(u.CurrentTeams), teamsTo = rsTeamsProse(u.TargetTeams);
  if (isMove && teamsTo && teamsFrom !== teamsTo) { rsBits.push(teamsTo); }
  h += '<div class="modal-section"><div class="m-label">Base delta</div><p>'
     + fmtEur(u.DeltaBaseAnnualEUR) + '/yr'
     + (rsBits.length ? ' (' + rsBits.join(', ') + ')' : '') + '</p></div>';

  // T2b hard contract: the Review marker renders ONLY where the target actually differs from
  // current. Rows that keep Review while standing still are real and common (A2 entitlement
  // disclosures, and every held row -- whose chip already says so), and asking the reader to
  // review a change nobody proposed is how a no-op grows a to-do. High/Medium still render:
  // "this account is validated, High confidence" is a finding, not a request.
  var conf = String(u.Confidence || '');
  var showConf = conf && (conf !== 'Review' || isMove);
  // The money chips carry their meaning here as well as in the table legend -- the modal is a
  // standalone view, and a bare "Committed" invites the reading this contract forbids (that it
  // is every euro the plan realizes for this account, rather than the base move it packages).
  // Keyed off the CHIP, not off Realization, so the note can never describe a chip that another
  // arm won: a held or price-guarded row states its own status and nothing else.
  var chip = rsBucketChip(u);
  var chipNote = chip.indexOf('chip-committed') >= 0
        ? 'A base move this plan already packages as a remediation action.'
        : (chip.indexOf('chip-additional') >= 0
            ? 'A base candidate identified beyond the plan packages -- no remediation action covers it yet.'
            : '');
  h += '<div class="modal-section"><div class="m-label">Status</div><p>' + chip
     + (showConf ? ' &middot; confidence: ' + escHtml(conf) : '') + '</p>'
     + (chipNote ? '<div class="section-desc">' + chipNote + '</div>' : '') + '</div>';

  // Accuracy fold: EVERY firing code, not just the last one (E2), plus the lowest rung the
  // floors still support. Codes fire on rows that are NOT blocked at all (disclosure-only
  // classes), which is why the heading branches -- calling a disclosure a blocker overstates
  // it. An EMPTY code list renders nothing and claims nothing: "no code fired" is not the same
  // statement as "no risk exists", and this block never makes the second one.
  var codes = asArray(u.BlockCodes).map(String);
  if (codes.length) {
    // rsTierProse is TOTAL and yields '' on an unrecognised rung, which would print the label with
    // nothing after it. The floor of a held row is at worst the base the account already holds.
    var floor = u.Blocked ? (rsTierProse(u.FloorTier) || 'the base it holds today') : rsTierProse(u.FloorTier);
    // Through rsBlockCodeProse, never spliced raw: these are the model's internal tokens, and
    // "LITIGATION_HOLD, MAILBOX_QUOTA" is not something to hand a customer. De-duplicated because
    // two unrecognised codes both resolve to the mapper's generic clause, and printing it twice
    // would read as two separate findings. Literal-only returns, so spliced unescaped exactly like
    // the sibling mappers -- if one ever returns part of its input, escHtml it at the same time.
    var rsCodeProse = [];
    codes.forEach(function(c) {
      var p = rsBlockCodeProse(c);
      if (rsCodeProse.indexOf(p) < 0) { rsCodeProse.push(p); }
    });
    h += '<div class="modal-section"><div class="m-label">' + (u.Blocked ? 'Held by' : 'Noted') + '</div><p>'
       + rsCodeProse.join('; ')
       + (floor ? ' &middot; lowest base still supported: ' + floor : '') + '</p>'
       + '<div class="section-desc">' + (u.Blocked
           ? 'A lower base fits the measured usage and was withheld by these safety floors -- the evidence below states the reason in full.'
           // States only that codes were RECORDED, and points at the evidence. It must not add an
           // all-clear of any kind: a TEAMS_ADDON_DEPENDENCY row is one whose base a held add-on
           // PINNED, so reassuring the reader that the base above is unaffected would validate
           // exactly the license the dependency is keeping in place.
           : 'Recorded against this account while the target base was worked out -- the evidence below states each one in full.')
       + '</div></div>';
  }

  // ONE advisory paragraph, deliberately not split into bullets. The model authors this string
  // as period-less multi-clause prose joined on ' -- ', and its clauses are not independent
  // sentences, so both available splitters would cut mid-thought (the heatmap's sentence
  // splitter as readily as a ' -- ' split).
  h += '<div class="modal-section"><div class="m-label">Evidence</div><p>' + escHtml(u.Evidence) + '</p></div>';
  // Back to the candidates list, exactly as the package user-detail view returns to its
  // package. Since the fold this view is reached from INSIDE a modal rather than from a
  // mounted card, so without it the only way out was closing the modal entirely.
  h += '<div class="modal-section"><a href="#" class="back-link" data-back="1">&#8592; Back to License Right-Sizing</a></div>';
  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
}

// ---- Package detail modal ------------------------------------------------------
// Shared renderer: works for phase packages (savings) and compliance-lane
// packages (investment). The pool package reuses the user table as SKU rows
// by design: UPN=partnumber (identity only -- rowKey/sort/progress tracking,
// not rendered), Name=friendly name, Dept='N seat(s)' (table header carries
// "Unassigned" once instead of repeating it per row). The Teams Rooms package
// does the same with Dept='N room(s)' and a "Rooms" header.
// State for the second-level user-detail view (back navigation re-renders the package).
var _modalPkg = null, _modalIsComp = false, _modalUsers = [];

function renderPackageModal(p, isCompliance) {
  if (!p) return;
  _modalPkg = p; _modalIsComp = !!isCompliance; _rsModalActive = false;
  var save = Number(p.SavingsEUR) || 0;
  var isTenant = isTenantPkg(p);
  var isRooms = asArray(p.Tags).indexOf('TEAMS_ROOMS_BASIC') >= 0;
  var display = p.Display && packageDisplay(p);
  var h = '<h3>' + escHtml(display ? display.Title : p.Action) + '</h3>';

  // Affected users sorted A->Z by display name (case-insensitive). Pool SKU rows
  // are not users -- they stay biggest-reclaim-first. Computed up front (rather
  // than down by the affected-users table) so the meta row below can place the
  // Export CSV button, which depends on it having rows.
  var users = asArray(p.Users).slice().sort(isTenant
    ? function(a, b) { return (Number(b.SavingsEUR) || 0) - (Number(a.SavingsEUR) || 0) || compareNames(a, b); }
    : compareNames);
  function compareNames(a, b) {
    return String(a.Name || a.UPN || '').localeCompare(String(b.Name || b.UPN || ''), 'en-US')
      || String(a.UPN || '').localeCompare(String(b.UPN || ''), 'en-US');
  }
  _modalUsers = users;

  // Meta row -- savings/investment, risk (no effort/payback: scoped separately)
  h += '<div class="modal-meta">';
  if (isCompliance) {
    h += '<span class="m-invest">Estimated coverage cost · ' + fmtEur(p.ComplianceCostEUR) + '/yr</span>';
  } else if (save > 0) {
    h += '<span class="m-save">' + fmtEur(save) + '/yr</span>';
  } else {
    h += '<span class="text-muted">no direct savings</span>';
  }
  h += riskChip(p.RiskClass);
  // Export CSV sits right next to the risk chip (Bruno ask, 2026-07-16 -- was
  // down by the affected-users label). Index-free data- attribute, delegated
  // handler (XSS posture). Hidden in demo mode -- anonymized data must not
  // leave the page as a file.
  if (users.length > 0 && !DEMO_applied) {
    h += '<button type="button" class="prog-btn csv-btn" data-csv="1" title="Download this list as a semicolon-delimited CSV for Excel">Export CSV</button>';
  }
  if (p.DeadlineDate) h += '<span class="chip chip-deadline">' + escHtml(p.DeadlineLabel || p.DeadlineDate) + '</span>';
  h += '</div>';

  if (display) {
    h += packageInstructions(display);
  } else {
  // Prerequisites -- bullet list (same .lic-list style as Steps/licenses); shown above Steps
  var prereqs = asArray(p.Prerequisites).map(function(q){ return String(q).trim(); }).filter(function(q){ return q; });
  if (prereqs.length > 0) {
    h += '<div class="modal-section"><div class="m-label">Prerequisites</div><ul class="lic-list">'
       + prereqs.map(function(q){ return '<li>' + escHtml(q) + '</li>'; }).join('')
       + '</ul></div>';
  }

  // Steps -- semicolon-joined; render as a bullet list (same style as licenses)
  if (p.Steps) {
    var stepList = String(p.Steps).split(';').map(function(s){ return s.trim(); }).filter(function(s){ return s; });
    var stepsHtml = stepList.length > 1
      ? '<ul class="lic-list">' + stepList.map(function(s){ return '<li>' + escHtml(s) + '</li>'; }).join('') + '</ul>'
      : '<p>' + escHtml(p.Steps) + '</p>';
    h += '<div class="modal-section"><div class="m-label">Steps</div>' + stepsHtml + '</div>';
  }

  // Verification question (only when the action is verification-gated)
  if (p.VerificationQuestion) {
    h += '<div class="verify-box"><strong>Verification</strong> -- Ask per user: ' + escHtml(p.VerificationQuestion) + '</div>';
  }

  }
  // Every affected row is checkable (auto-saved). Pool rows are SKUs -- still
  // checkable ("trued this SKU down") but no per-user detail drill-down.
  // chkTd: index-only data- attributes (no user data in the DOM -- XSS posture).
  function chkTd(ui, done) {
    return '<td class="chk-cell"><span class="row-chk' + (done ? ' done' : '') + '" data-chk="1" data-u="' + ui + '" role="checkbox" aria-checked="' + (done ? 'true' : 'false') + '" title="Mark addressed"></span></td>';
  }
  // Select-all header checkbox: same custom row-chk widget, styled identically
  // to the per-row ones so it reads as native to the table, not a mismatched
  // native <input type=checkbox>. Its checked state is set after the table is
  // in the DOM (updateSelectAllState(), called at the end of this function).
  var selectAllTh = '<th class="chk-cell"><span class="row-chk" id="modal-select-all" data-chk-all="1" role="checkbox" aria-checked="false" title="Select / deselect all"></span></th>';
  if (users.length > 0) {
    var listName = isTenant ? (isRooms ? 'Room licenses' : 'License products') : 'Affected accounts';
    var hint = isTenant ? (isRooms ? 'Mark each completed move to Basic.' : 'Mark each completed reduction.')
                        : 'Select a row for details. Mark it complete when the work is done.';
    h += '<div class="modal-section"><div class="m-label">' + listName + ' (' + users.length + ')</div>'
       + '<p class="list-hint">' + hint + '</p>';
    // Per-package filter (Bruno, 2026-07-16: "put the search field in every tile
    // and not on the main page"). Filters this table's rows only -- no cross-package
    // search/index. Always starts empty (fresh HTML on every modal open).
    var filterPlaceholder = isTenant ? (isRooms ? 'Filter by license name…' : 'Filter by product name…') : 'Filter by name or UPN…';
    h += '<input type="text" class="modal-filter-input" data-modal-filter="1" placeholder="' + filterPlaceholder + '" autocomplete="off" aria-label="Filter this list">';
    h += '<div id="modal-progress" class="pkg-progress"></div>';
    // Pool keeps Seats + per-SKU savings (meaningful, no drill-down); the user table
    // shows Name + UPN, plus a cross-tile hint when the user also appears elsewhere.
    // Part number dropped (2026-07-13, Bruno ask) -- SKU friendly Name is enough for
    // this audience; "unassigned" moves to the column header instead of every row.
    if (isTenant) {
      var seatsHead = isRooms ? 'Rooms' : 'Unassigned seats';
      h += '<table class="modal-table lsort"><thead><tr>' + selectAllTh + '<th>Name</th><th>' + seatsHead + '</th><th class="num">Annual savings</th></tr></thead><tbody>';
      users.forEach(function(u, ui) {
        var rk = rowKey(p, isCompliance, u), done = progIsDone(rk);
        // The seat cell reads "N seat(s)", or "N paid of M seat(s)" -- numbers with words beside them, which no
        // numeric parser can take. data-sort carries the cell's first number (the seats the row books) so the column
        // sorts by value while the cell keeps the wording; both come from the same u.Dept, so they cannot disagree.
        var seatSort = (String(u.Dept == null ? '' : u.Dept).match(/-?[0-9]+/) || [''])[0];
        h += '<tr' + (done ? ' class="done"' : '') + '>' + chkTd(ui, done) + '<td>' + escHtml(u.Name) + '</td><td data-sort="' + escHtml(seatSort) + '">' + escHtml(String(u.Dept || '').replace(/\b(\d+) (seat|room)\(s\)$/i, function(_, n, unit) { return n + ' ' + unit + (Number(n) === 1 ? '' : 's'); })) + '</td><td class="num">' + fmtEur(u.SavingsEUR) + '</td></tr>';
      });
    } else {
      // The cross-tile column is always the OPPOSITE lane (a user has at most one
      // savings + one compliance tile), so name it after that lane directly.
      var otherLane = isCompliance ? 'Savings' : 'Compliance';
      h += '<table class="modal-table lsort"><thead><tr>' + selectAllTh + '<th>Name</th><th>UPN</th><th class="xt-cell" title="Status in the ' + otherLane + ' track">' + otherLane + '</th></tr></thead><tbody>';
      users.forEach(function(u, ui) {
        var rk = rowKey(p, isCompliance, u), done = progIsDone(rk);
        h += '<tr class="u-row' + (done ? ' done' : '') + '" data-u="' + ui + '">' + chkTd(ui, done) + '<td>' + escHtml(u.Name) + '</td><td>' + escHtml(u.UPN) + '</td><td class="xt-cell">' + crossTileHint(u, rk) + '</td></tr>';
      });
    }
    h += '</tbody></table></div>';
  }

  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
  updateModalProgress();
  updateSelectAllState();
}

// ---- Heatmap assessment renderer (formatRec pipeline) ---------------------------
// KEEP IN SYNC with M365-Heatmap.ps1: cleanBody, extractAmount, styleNotes,
// getTagLabelStyle are copied VERBATIM from the heatmap so the remediation user
// modal renders assessments identically (tag bubbles, amount badges, NOTE/
// SECURITY/CAUTION/IMPORTANT callouts). TAG_DISPLAY_LABELS and TAG_LABEL_STYLE_MAP
// are injected as consts above (from modules/TagDisplay.psm1).
// formatRecBody() (multi-sentence bodies -> bulleted list, NOTE/CAUTION callouts)
// is now byte-identical to the heatmap's copy -- KEEP IN SYNC.
function cleanBody(s) {
  // Replace em-dashes and double hyphens with commas
  s = s.replace(/\s*\u2014\s*/g, ', ');
  s = s.replace(/\s*--\s*/g, ', ');
  // Replace semicolons with commas
  s = s.replace(/;\s*/g, ', ');
  // Clean up double commas
  s = s.replace(/,\s*,/g, ',');
  // Trim leading comma after label extraction
  s = s.replace(/^,\s*/, '');
  return s;
}
function extractAmount(body) {
  // Pull out trailing cost/savings amounts into a styled badge
  // Patterns ordered from most specific to most general; first match wins
  const patterns = [
    /\.\s*((?:Potential |Estimated )?(?:savings|cost|waste):\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/mo\s*\(\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/yr\))\.?$/i,
    /\.\s*(Annual (?:waste|cost|overlap cost|savings|compliance cost|licensing cost):\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:\/yr)?)\.?$/i,
    /\.\s*(Saves?\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/mo\s*\(\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+\/yr\))\.?$/i,
    /\.\s*(Estimated compliance cost:\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:\/yr)?)\.?$/i,
    /\.\s*((?:Annual |Estimated )?(?:cost|savings):\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))+(?:\/yr)?)\.?$/i,
    // v0.9.159: the label 16 sites across 15 right-sizing scenario files share. Patterns 2 and 5 anchor the
    // capture immediately after a period, where "Potential " sits instead, so it never
    // chipped and those cards rendered their figure as an ordinary bullet. Added as its
    // own alternative rather than widened into pattern 2/5 so the exact accepted spelling
    // stays readable. The conditional-money exception is UNCHANGED: a label with words
    // between the keyword and the colon ("Potential savings if confirmed:") still cannot
    // match, which is what keeps a zeroed card's figure unbadged.
    /\.\s*(Potential annual savings:\s*\u20AC(?:[\d.,]|[\u00A0\u202F\u2019\u0027\u060C\u066B\u066C\u2E41](?=\d))*\d(?:\/yr)?)\.?$/i
  ];
  for (const rx of patterns) {
    const am = body.match(rx);
    if (am) {
      const cleaned = body.replace(rx, '.').replace(/\.\s*\.$/, '.').trim();
      return { body: cleaned, amount: am[1] };
    }
  }
  return { body: body, amount: null };
}
function styleNotes(html) {
  // Style NOTE:, SECURITY:, CAUTION:, IMPORTANT: as colored callout blocks
  return html
    .replace(/\bNOTE:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(91,137,182,.12);border-left:3px solid #5b89b6;border-radius:0 4px 4px 0;font-size:11.5px;color:#5b89b6;line-height:1.5"><strong>Note:</strong> ')
    .replace(/\bSECURITY:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(239,110,167,.12);border-left:3px solid #ef6ea7;border-radius:0 4px 4px 0;font-size:11.5px;color:#ef6ea7;line-height:1.5"><strong>Security:</strong> ')
    .replace(/\bCAUTION:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(255,159,128,.12);border-left:3px solid #ff9f80;border-radius:0 4px 4px 0;font-size:11.5px;color:#ff9f80;line-height:1.5"><strong>Caution:</strong> ')
    .replace(/\bIMPORTANT:\s*/gi, '<div style="margin-top:6px;padding:5px 8px;background:rgba(255,159,128,.12);border-left:3px solid #ff9f80;border-radius:0 4px 4px 0;font-size:11.5px;color:#ff9f80;line-height:1.5"><strong>Important:</strong> ')
    // Close the div: match from the callout open tag to end of string or next callout/pipe
    .replace(/(<div style="margin-top:6px[^>]*><strong>\w+:<\/strong>\s*)([\s\S]*?)(?=<div style="margin-top:6px|$)/g, '$1$2</div>');
}
function getTagLabelStyle(tag) {
  return TAG_LABEL_STYLE_MAP[tag] || { border:'#48349a', bg:'rgba(72,52,154,.15)', text:'var(--text-secondary)' };
}
// Render a segment body for readability. Single-sentence bodies render inline
// (verbatim). Multi-sentence bodies become a bulleted list -- each sentence is a
// <li>, except NOTE:/SECURITY:/CAUTION:/IMPORTANT: sentences which break out as
// their own styleNotes() callout block (order preserved). A sentinel avoids JS
// regex lookbehind for older-browser safety.
// KEEP-IN-SYNC with M365-Heatmap.ps1 formatRecBody().
function formatRecBody(body) {
  var src = String(body || '');
  var SEP = String.fromCharCode(1);  // sentinel -- never appears in assessment text
  var marked = src.replace(/([.!?])\s+(?=[A-Z0-9])/g, '$1' + SEP);
  var sentences = marked.split(SEP).map(function(s){ return s.trim(); }).filter(function(s){ return s; });
  if (sentences.length <= 1) return styleNotes(escHtml(src));
  var out = '', bullets = [];
  var flush = function(){
    if (bullets.length) {
      out += '<ul style="margin:4px 0;padding-left:18px;list-style:disc">' + bullets.join('') + '</ul>';
      bullets = [];
    }
  };
  // Run-review item G (2026-07-24): the advisory sentence ("Consider ...", "Review ...")
  // is the assessment's conclusion and must close the card -- previously it rendered
  // wherever the scenario happened to place it, sandwiched between evidence bullets.
  // Conservative partition: only sentences STARTING with an advisory lead float (a
  // mid-sentence "review" or a NOTE referring to its neighbor is never torn out of
  // context); callout sentences (NOTE/SECURITY/CAUTION/IMPORTANT) pin after the floated
  // advice so the visual order stays bullets -> advice -> callout blocks.
  // Task C6 (2026-07-25, 51-card "may be a candidate" class from run 20260724_215811):
  // widened from the original Consider/Review pair to also recognize the report's own
  // fixed "may be a candidate" vocabulary. Still a closed set of literal action-leading
  // phrases, deliberately NOT a broad "contains" heuristic -- a sentence that merely
  // CONTAINS one of these words but does not START with one of these phrases stays put.
  // Deliberate exclusions: compound explanatory sentences that merely CONTAIN "may be a
  // candidate" mid-sentence (e.g. 095's Audio-Conferencing sentence -- starts "Audio
  // Conferencing lets participants...", already ends on its own advice) and 273's
  // conditional "If this represents the same person..."/"If the other account is
  // inactive..." -- both stay in place, unmatched by design.
  // Fix wave 1 (2026-07-25): 150-CloudPcUtilization.ps1's 0-hour branch emits "The Cloud
  // PC license may be a candidate for removal or reassignment." -- an inserted product
  // name kept it out of the Task C6 set even though it is the same suggested-action lead
  // as its sibling variants. Added as a seventh literal alternative (still closed-set).
  var isAdvisory = function(s){ return /^(Consider |Review |The license may be a candidate|The current license may|May be a candidate|Desktop app access may|The Cloud PC license may be a candidate)/.test(s); };
  var isCallout  = function(s){ return /\b(NOTE|SECURITY|CAUTION|IMPORTANT):/i.test(s); };
  var normals = sentences.filter(function(s){ return !isAdvisory(s) && !isCallout(s); });
  var advice  = sentences.filter(function(s){ return isAdvisory(s) && !isCallout(s); });
  var callouts = sentences.filter(isCallout);
  normals.concat(advice).forEach(function(s){
    bullets.push('<li style="margin-bottom:4px;line-height:1.5">' + escHtml(s) + '</li>');
  });
  flush();
  callouts.forEach(function(s){ out += styleNotes(escHtml(s)); });
  return out;
}

// onlyTags (optional): when provided, render only segments whose tag is in the
// list -- used by the compliance user modal to show just the compliance-gap
// finding, not the user's unrelated savings findings. Falls back to all segments
// if the filter would leave nothing.
function formatRec(raw, tags, onlyTags, category) {
  if (!raw) return '<span style="color:var(--text-dim)">No assessment text available.</span>';
  const parts = raw.split(' | ').filter(p => p.trim());
  const tagArr = Array.isArray(tags) ? tags : (tags ? [tags] : []);
  if (parts.length === 0) return escHtml(raw);
  const gapLabel = TAG_DISPLAY_LABELS.CA_COMPLIANCE;
  const scopeCats = { 'Unlicensed CA Scope':1, 'Shared Mailbox Compliance':1 };
  var filter = (onlyTags && onlyTags.length) ? onlyTags : null;
  if (filter && !parts.some(function(p, i){ return filter.indexOf(tagArr[i]) >= 0; })) {
    filter = null;  // nothing matched -- don't blank the assessment, show all
  }
  const items = parts.map((p, i) => {
    const tag = (i < tagArr.length) ? tagArr[i] : null;
    // COPILOT_ACTIVE as a SECONDARY finding renders on the Copilot Adoption tab instead of the
    // assessment card (presentation decision 2026-07-28). The PRIMARY position (i === 0) still
    // renders: after the USERS filter, Copilot-Active-primary cards exist only for users listed
    // because of their secondary money, and dropping their lead segment would leave a category
    // chip with no matching body (the historical blank-pane class this skip was once reverted for).
    // KEEP-IN-SYNC with the heatmap's formatRec (the skip line itself is byte-identical).
    if (tag === 'COPILOT_ACTIVE' && i > 0 && parts.length > 1) return null;

    // Compliance modal: keep only the segments matching the package's tags
    if (filter && filter.indexOf(tag) < 0) return '';

    const cleaned = cleanBody(p.trim());
    const { body, amount } = extractAmount(cleaned);
    const bodyHtml = formatRecBody(body);
    const amountHtml = amount
      ? '<div style="margin-top:5px;display:inline-block;background:rgba(255,159,128,.15);color:#ff9f80;font-size:11px;font-weight:600;padding:2px 8px;border-radius:3px">' + escHtml(amount) + '</div>'
      : '';

    if (tag) {
      // KEEP-IN-SYNC with heatmap formatRec: gap-map recs on Unlicensed CA Scope /
      // Shared Mailbox Compliance keep the primary name.
      const mapped = TAG_DISPLAY_LABELS[tag] || tag.replace(/_/g, ' ');
      const label = (scopeCats[category] && mapped === gapLabel) ? category : mapped;
      const ls = getTagLabelStyle(tag);
      return '<li style="margin-bottom:12px;padding:8px 10px;background:var(--navy-surface);border-radius:6px;border-left:3px solid ' + ls.border + '">'
        + '<span style="display:inline-block;background:' + ls.bg + ';color:' + ls.text + ';font-size:10px;font-weight:700;padding:2px 8px;border-radius:20px;margin-bottom:4px;letter-spacing:0.3px">' + escHtml(label) + '</span>'
        + '<br><span style="color:var(--text-secondary);line-height:1.6;font-size:12.5px">' + bodyHtml + '</span>'
        + amountHtml
        + '</li>';
    }

    // Fallback: no tag available, render as plain card
    return '<li style="margin-bottom:12px;padding:8px 10px;background:var(--navy-surface);border-radius:6px;border-left:3px solid #5b89b6">'
      + '<span style="color:var(--text-secondary);line-height:1.6;font-size:12.5px">' + bodyHtml + '</span>'
      + amountHtml
      + '</li>';
  }).filter(x => x);
  return '<ul style="list-style:none;padding:0;margin:0">' + items.join('') + '</ul>';
}

// ---- Power BI activity evidence (engine Users[] fields, CSV cols 100-103) --------
// Mirrors the heatmap's pbiRoleLabel/pbiActivitySection pair. Deliberately NOT part of the
// byte-identity KEEP-IN-SYNC set: this file builds markup by concatenation with its own
// modal-section/m-label classes, where the heatmap uses template literals and modal-field.
// The rule the two DO share is the visibility one: '' (a pre-PR-A or trimmed CSV) and
// 'Unmeasured' (the activity log was never collected) both hide the section, because
// neither is the measured 'None'/0 the section states as a finding. The date is sliced out
// of the ISO string the export already carries -- no day arithmetic against a browser clock.
function pbiRoleLabel(role) {
  if (role === 'None')    return 'no activity recorded';
  if (role === 'Viewer')  return 'view-only';
  if (role === 'Author')  return 'author';
  if (role === 'Unknown') return 'activity recorded (role not classified)';
  return role;
}

function pbiActivitySection(u) {
  var role = (u && u.PbiRole != null) ? String(u.PbiRole) : '';
  if (!role || role === 'Unmeasured') return '';
  var ev      = (u && u.PbiEvents != null) ? String(u.PbiEvents) : '';
  // Spec D item D3, hand-mirrored from the heatmap's copy (this pair is deliberately NOT in
  // the byte-identity KEEP-IN-SYNC set -- see the block comment above). A MEASURED ABSENCE
  // ON AN ACCOUNT THAT HOLDS NO POWER BI ENTITLEMENT IS NOT EVIDENCE FOR ANYTHING: it is
  // what every non-holder in the tenant looks like, and the block exists as evidence for
  // the Power BI scenarios, all of which are about Pro/PPU holders.
  //
  // ONLY the conjunction hides: a determined 'No' AND a measured zero. 'Unknown' (an
  // uncatalogued SKU) and '' (an export predating CSV column 104) KEEP the block -- never
  // hide on something unmeasured, the same rule the 'Unmeasured' return above enforces on
  // the activity axis. Any recorded event keeps it too.
  var ent = (u && u.PbiEntitlement != null) ? String(u.PbiEntitlement) : '';
  if (role === 'None' && ev === '0' && ent === 'No') { return ''; }
  var iso     = (u && u.PbiLast != null) ? String(u.PbiLast) : '';
  var clients = (u && u.PbiClients != null) ? String(u.PbiClients) : '';
  var dm = /^(\d{4}-\d{2}-\d{2})/.exec(iso);
  var items = '<li>Role: ' + escHtml(pbiRoleLabel(role)) + '</li>';
  if (ev !== '') { items += '<li>Events recorded: ' + escHtml(ev) + '</li>'; }
  if (dm)        { items += '<li>Last activity: ' + escHtml(dm[1]) + '</li>'; }
  if (clients)   { items += '<li>Clients: ' + escHtml(clients) + '</li>'; }
  return '<div class="modal-section"><div class="m-label">Power BI activity</div>'
    + '<ul class="lic-list">' + items + '</ul></div>';
}

// ---- Per-user detail view (second level inside the modal) -----------------------
// Mirrors the heatmap's user modal: licenses, costs, and the full assessment text.
// Register item 59 (owner, 2027-01-02): each finding of an account states its own saving, so the findings of ONE account can add up to
// more than the account's figure. Said only where that can happen: two or more findings and a saving. The function has the same text
// in M365-Heatmap.ps1 and M365-RemediationPlan.ps1 (pinned in tests/RemediationPlanHtml.Tests.ps1).
function accountOverlapNote(findingCount, savings) {
  if (!(Number(findingCount) >= 2) || !(Number(savings) > 0)) return '';
  return '<p class="text-muted" style="margin-top:8px;font-size:12px">Savings of these findings can overlap. The account total counts each license once.</p>';
}

function renderUserModal(u) {
  if (!u) return;
  var h = '<h3 class="account-name">' + escHtml(u.Name || u.UPN) + '</h3>';
  h += '<div class="account-upn">' + escHtml(u.UPN) + '</div>';
  // Licenses stacked one per line (split the semicolon-joined string) for readability.
  var licList = String(u.Licenses || '').split(';').map(function(s){ return s.trim(); }).filter(function(s){ return s; });
  var licHtml = licList.length
    ? '<ul style="padding-left:16px;margin:0">' + licList.map(function(s){ return '<li>' + escHtml(s) + '</li>'; }).join('') + '</ul>'
    : '<p><span class="text-muted">not recorded in this export</span></p>';
  h += '<div class="modal-field"><div class="mf-label">Assigned Licenses</div><div class="mf-value">' + licHtml + '</div></div>';
  h += '<div class="modal-field"><div class="mf-label">Annual License Cost</div><div class="mf-value" style="font-weight:600">' + fmtEur(u.AnnualCostEUR) + '</div></div>';
  if (!_modalIsComp && Number(u.SavingsEUR) > 0) {
    h += '<div class="modal-field"><div class="mf-label">Savings attributed to this package</div><div class="mf-value" style="font-weight:700;color:var(--p-teal)">' + fmtEur(u.SavingsEUR) + '/yr</div></div>';
  }
  // Rendered in demo mode too: role / count / date / client names carry no identity, which
  // is why the anonymizer needs no knowledge of the four fields either.
  h += pbiActivitySection(u);
  if (DEMO_applied) {
    // Recommendation text can embed real UPNs/names the demo rewrite cannot reach.
    h += '<div class="modal-section"><div class="m-label">Assessment</div><p class="text-muted">Hidden in demo mode -- the assessment text may contain real identifiers.</p></div>';
  } else if (u.Rec) {
    // Heatmap formatRec pipeline: AllTags is semicolon-joined, 1:1 with ' | ' segments.
    // In a compliance package, show ONLY the compliance-gap segment(s) -- pass the
    // package's tags as the filter so unrelated savings findings are hidden.
    var recTags = String(u.AllTags || '').split(';').map(function(t){ return t.trim(); }).filter(function(t){ return t; });
    var onlyTags = (_modalIsComp && _modalPkg) ? asArray(_modalPkg.Tags) : null;
    var details = typeof u.AssessmentDetails === 'string' ? u.AssessmentDetails.split(' | ') : [];
    var valid = typeof u.AssessmentSummary === 'string' && details.length && details.length === recTags.length && details.every(function(s){ return s.trim(); });
    var summary = valid && !onlyTags ? u.AssessmentSummary.trim() : '';
    var body = valid ? formatRec(formatAssessmentAmounts(u.AssessmentDetails), recTags, onlyTags, u.Category)
                     : formatRec(formatAssessmentAmounts(u.Rec), recTags, onlyTags, u.Category);
    if (summary && summary.indexOf(' | ') < 0 && summary !== u.AssessmentDetails.trim()) {
      body = formatSupportingFindings(summary, recTags, body);
    }
    h += formatAssessmentField(body);
    if (!onlyTags) { h += accountOverlapNote(recTags.length, u.SavingsEUR); }
  }
  h += '<div class="modal-section"><a href="#" class="back-link" data-back="1">&#8592; Back to package</a></div>';
  document.getElementById('modal-content').innerHTML = h;
}

function showUserModal(ui) { renderUserModal(_modalUsers[ui]); }

// Delegated clicks INSIDE the modal: user-row drill-down + back navigation.
// Indices only in data- attributes (heatmap XSS posture).
document.getElementById('modal-content').addEventListener('click', function(e) {
  // Right-sizing row checkmark. Its own attribute, and checked first: this view has no
  // _modalPkg/_modalUsers behind it (deliberately -- see renderRightsizingModal), so it
  // cannot go through the package path below.
  var rsChk = e.target.closest('[data-rs-chk]');
  if (rsChk) {
    var ru = _rsUsers[parseInt(rsChk.getAttribute('data-u'), 10)];
    if (ru) {
      var rk = rsRowKey(ru);
      progToggle(rk);
      var rdone = progIsDone(rk);
      rsChk.classList.toggle('done', rdone);
      rsChk.setAttribute('aria-checked', rdone ? 'true' : 'false');
      var rtr = rsChk.closest('tr'); if (rtr) rtr.classList.toggle('done', rdone);
      rsUpdateModalProgress();
      renderPhases();
      renderProgressToolbar();
    }
    return;
  }
  // Select-all header checkbox -- checked before the per-row [data-chk] check
  // since it also matches the generic '.row-chk' shape.
  var chkAll = e.target.closest('[data-chk-all]');
  if (chkAll) { toggleAllVisible(); return; }
  // Row checkmark toggle -- runs before the row drill-down so ticking the box
  // never opens the detail view. Auto-saves and refreshes card/modal/toolbar counts.
  var chk = e.target.closest('[data-chk]');
  if (chk) {
    var cu = _modalUsers[parseInt(chk.getAttribute('data-u'), 10)];
    if (cu && _modalPkg) {
      var k = rowKey(_modalPkg, _modalIsComp, cu);
      progToggle(k);
      var done = progIsDone(k);
      chk.classList.toggle('done', done);
      chk.setAttribute('aria-checked', done ? 'true' : 'false');
      var tr = chk.closest('tr'); if (tr) tr.classList.toggle('done', done);
      updateModalProgress();
      renderPhases();
      renderProgressToolbar();
      updateSelectAllState();
    }
    return;
  }
  var csv = e.target.closest('[data-csv]');
  if (csv) { pkgCsvExport(); return; }
  var back = e.target.closest('[data-back]');
  if (back) {
    e.preventDefault();
    // Two homes, one link: the right-sizing evidence view returns to the candidates list,
    // a package user-detail view to its package.
    if (_rsModalActive && isModalOpen()) { renderRightsizingModal(); return; }
    if (_modalPkg && isModalOpen()) renderPackageModal(_modalPkg, _modalIsComp);
    return;
  }
  // Right-sizing candidate row -> the per-user evidence view. Checked BEFORE the package
  // drill-down: since the fold both tables live inside #modal-content and both mark their
  // rows .u-row, so the discriminator is which index attribute the row carries.
  var rsRow = e.target.closest('tr[data-tl]');
  if (rsRow) { showRightsizingUserModal(parseInt(rsRow.getAttribute('data-tl'), 10)); return; }
  var row = e.target.closest('tr.u-row');
  if (row) { showUserModal(parseInt(row.getAttribute('data-u'), 10)); }
});

function showPackageModal(phaseIdx, pkgIdx) {
  var ph = asArray(REMPLAN.Phases)[phaseIdx];
  if (!ph) return;
  renderPackageModal(asArray(ph.Packages)[pkgIdx], false);
}

// Second lookup path: compliance-lane cards resolve via REMPLAN.ComplianceLane.
function showComplianceModal(compIdx) {
  renderPackageModal(asArray(REMPLAN.ComplianceLane)[compIdx], true);
}

// ONE delegated click listener on the grid; indices travel via data- attributes
// so no user-derived data ever lands in an inline handler (heatmap XSS posture).
// Handles both phase package cards and the 4th-column compliance cards.
document.getElementById('phases').addEventListener('click', function(e) {
  var comp = e.target.closest('.comp-card');
  if (comp) { showComplianceModal(parseInt(comp.getAttribute('data-comp'), 10)); return; }
  // The right-sizing tile IS a .pkg-card (that is the point of it), so it has to be routed
  // before the package branch below -- which would otherwise read its absent data-phase as
  // NaN and open nothing at all, silently.
  var rs = e.target.closest('[data-rs]');
  if (rs) { renderRightsizingModal(); return; }
  var card = e.target.closest('.pkg-card');
  if (!card) return;
  showPackageModal(parseInt(card.getAttribute('data-phase'), 10), parseInt(card.getAttribute('data-pkg'), 10));
});

// ---- Demo anonymization (client-side quick fix -- NOT share-safe by itself) ----
// Rewrites Name/UPN/Dept on screen when ?demo=1 is present, so a live screen-share
// of the REAL file doesn't show real identifiers. This does NOT scrub the page's
// raw HTML source: REMPLAN, the assessment text, and this file's View Source all
// still carry the real data underneath -- hence the visible "NOT share-safe"
// banner (renderDemoBanner, below) whenever this quick fix is the active mode.
// For an ACTUALLY share-safe file, generate the report with -DemoOutput instead:
// it anonymizes the plan in PowerShell BEFORE the page is ever written (see
// ConvertTo-DemoAnonymizedPlan near the top of this script), so the exported
// _DEMO.html's raw source never contains real names/UPNs/departments/assessment
// text at all. anonymize_heatmap.py is unrelated and stale (see its own top-of-file
// banner) -- it targeted a retired heatmap demo mechanism, not this one.
var DEMO_CHARACTER_NAMES = ['Tony Stark', 'Steve Rogers', 'Natasha Romanoff', 'Bruce Banner', 'Peter Parker', 'Wanda Maximoff', 'Stephen Strange', 'Carol Danvers', 'Scott Lang', 'Hope Van Dyne', 'Sam Wilson', 'Bucky Barnes', 'Clint Barton', 'Nick Fury', 'Maria Hill', 'Pepper Potts', 'Happy Hogan', 'May Parker', 'Shuri Udaku', 'Okoye Milaje', 'Peter Quill', 'Gamora Zen', 'Drax Destroyer', 'Rocket Raccoon', 'Groot Flora', 'Nebula Luphomoid', 'Mantis Empath', 'Thor Odinson', 'Loki Laufeyson', 'Valkyrie Brunnhilde', 'Heimdall Watcher', 'Jane Foster', 'Darcy Lewis', 'Erik Selvig', 'Matt Murdock', 'Jessica Jones', 'Luke Cage', 'Danny Rand', 'Frank Castle', 'Wade Wilson'];
var DEMO_nameMap = {};
var DEMO_nameIndex = 0;
function DEMO_GetCharacterName(key) {
  key = String(key || '').trim();
  // Real-data catch (2026-07-19, cubic P3): a blank key (a user whose Name AND UPN
  // are both genuinely empty) short-circuits to '' without touching the map/index --
  // mirrors the PS-side -DemoOutput anonymizer's Get-DemoAnonValue, which returns ''
  // for an empty key rather than handing it the first pool value.
  if (!key) return '';
  if (!Object.prototype.hasOwnProperty.call(DEMO_nameMap, key)) {
    // Once the 40-name pool has cycled, a bare modulo would hand the 41st distinct
    // user the SAME name (and, since UPN is derived from it, the same fake UPN) as
    // the 1st -- silently merging two real people into one demo identity everywhere
    // that identity is used as a key (user search, cross-tile tracking). A wrap
    // suffix keeps every returned identity unique while the base 40 names stay
    // exactly as before (cubic P2, PR #76 review).
    var base = DEMO_CHARACTER_NAMES[DEMO_nameIndex % DEMO_CHARACTER_NAMES.length];
    var wrap = Math.floor(DEMO_nameIndex / DEMO_CHARACTER_NAMES.length);
    DEMO_nameMap[key] = wrap > 0 ? (base + ' ' + (wrap + 1)) : base;
    DEMO_nameIndex++;
  }
  return DEMO_nameMap[key];
}

// Generic department pool (DR-012) -- KEEP IN SYNC with $script:DemoDeptNames
// (the PS-side -DemoOutput port) near the top of this script. Same deterministic
// first-encounter + wrap-suffix discipline as DEMO_GetCharacterName, keyed by the
// ORIGINAL department string rather than by user, so every user in the same real
// department still shows the same fake one.
var DEMO_DEPT_NAMES = ['Operations', 'Finance', 'Marketing', 'Engineering', 'Sales', 'Support', 'Human Resources', 'Legal', 'Product', 'IT', 'Procurement', 'Facilities'];
var DEMO_deptMap = {};
var DEMO_deptIndex = 0;
function DEMO_GetDeptName(key) {
  key = String(key || '').trim();
  // Real-data catch (2026-07-19, cubic P3): a genuinely blank Department (very
  // common on shared/room mailboxes) short-circuits to '' -- see the identical
  // comment on DEMO_GetCharacterName above.
  if (!key) return '';
  if (!Object.prototype.hasOwnProperty.call(DEMO_deptMap, key)) {
    var base = DEMO_DEPT_NAMES[DEMO_deptIndex % DEMO_DEPT_NAMES.length];
    var wrap = Math.floor(DEMO_deptIndex / DEMO_DEPT_NAMES.length);
    DEMO_deptMap[key] = wrap > 0 ? (base + ' ' + (wrap + 1)) : base;
    DEMO_deptIndex++;
  }
  return DEMO_deptMap[key];
}

// Renders (or clears) the demo-mode banner. IS_DEMO_OUTPUT (injected PS-side,
// true only in a -DemoOutput file) takes a different, "safe to share" message --
// that file was anonymized before it was ever written, unlike this quick fix.
function renderDemoBanner() {
  var el = document.getElementById('demo-banner');
  if (!el) return;
  if (typeof IS_DEMO_OUTPUT !== 'undefined' && IS_DEMO_OUTPUT) {
    el.innerHTML = '<div class="demo-banner demo-banner-safe">Demo export -- names, UPNs, departments, and assessment text were anonymized before this file was generated. Safe to share externally.</div>';
  } else if (DEMO_applied) {
    el.innerHTML = '<div class="demo-banner demo-banner-unsafe">Demo view -- names anonymized on screen only. This file is NOT share-safe (source contains real data). Use the demo export for sharing.</div>';
  } else {
    el.innerHTML = '';
  }
}

var DEMO_applied = false;
function DEMO_Anonymize() {
  // Idempotence guard: a second pass would read the already-rewritten
  // @redacted.local UPNs as new keys and hand every user a fresh character.
  if (DEMO_applied) { return; }
  DEMO_applied = true;
  // PROGRESS_KEY is baked in server-side from the REAL tenant name (see the
  // PS-side `const PROGRESS_KEY = ...` injection) so it survives view source
  // and any exported/localStorage-persisted progress file. Demo mode is meant
  // for external sharing (e.g. a sales deck) -- the real tenant name must not
  // leak through this channel. Repoint the mutable ACTIVE_PROGRESS_KEY (every
  // consumer -- progLoad/progSave/progExport/the toolbar -- reads that, never
  // the const) at a redacted placeholder BEFORE any of them run. Run stamp is
  // kept (harmless, not tenant-identifying) so demo keys stay unique per run.
  ACTIVE_PROGRESS_KEY = 'loa-remplan::demo-tenant::' + String(PROGRESS_KEY).split('::').pop();
  function anonPackageUsers(p) {
    // Tenant-level package rows (pool, Teams Rooms) are licence names, not personal data -- never rewrite them.
    if (isTenantPkg(p)) return;
    asArray(p.Users).forEach(function(user) {
      // Real-data catch (2026-07-19, cubic P3): each field is only rewritten when
      // its OWN original value was non-empty -- parity with the -DemoOutput
      // server-side anonymizer (ConvertTo-DemoAnonymizedPlan), which was fixed for
      // the identical hole. A genuinely blank Name/UPN (e.g. a resource mailbox
      // with a UPN but no Display Name) must stay blank in the on-screen quick fix
      // instead of acquiring a fabricated value it never had.
      var origUpn = String(user.UPN || '').trim();
      var origName = String(user.Name || '').trim();
      var charName = DEMO_GetCharacterName(origUpn || origName || '');
      user.Name = origName ? charName : '';
      user.UPN  = (origUpn && charName) ? (charName.toLowerCase().replace(/\s+/g, '.') + '@redacted.local') : '';
      user.Dept = DEMO_GetDeptName(user.Dept || '');
      delete user.AssessmentSummary;
      delete user.AssessmentDetails;
    });
  }
  asArray(REMPLAN.Phases).forEach(function(ph) { asArray(ph.Packages).forEach(anonPackageUsers); });
  asArray(REMPLAN.ComplianceLane).forEach(anonPackageUsers);
  // License Right-Sizing cohort: the card's second identity-bearing array, walked with the
  // SAME shared name/dept maps as the package walk above, so a user who appears in both
  // surfaces gets one consistent fake identity. Evidence and the reason/code fields are
  // authored identifier-free by TargetLicense.psm1 (SKU / tier / EUR tokens only), so no
  // client scrub is needed for them -- the server-side leak test is what holds that claim.
  if (REMPLAN.TargetLicense && REMPLAN.TargetLicense.Users) {
    asArray(REMPLAN.TargetLicense.Users).forEach(function(user) {
      var origUpn = String(user.UPN || '').trim();
      var origName = String(user.Name || '').trim();
      var charName = DEMO_GetCharacterName(origUpn || origName || '');
      user.Name = origName ? charName : '';
      user.UPN  = (origUpn && charName) ? (charName.toLowerCase().replace(/\s+/g, '.') + '@redacted.local') : '';
      user.Dept = DEMO_GetDeptName(user.Dept || '');
    });
  }
  // Demo is throwaway: never show or persist real progress under fake names.
  PROGRESS = {};
  USER_OCCUR = null;   // UPNs were rewritten -- rebuild the cross-tile index on next render
  // Re-render after anonymization. renderPhases() is what repaints the right-sizing tile (and
  // rebuilds _rsUsers from the rewritten payload) since the fold moved it into the phase grid;
  // the candidates table itself lives in a modal, and the line below closes any open one rather
  // than repainting it. On the SHIPPED boot order this is PARITY AND DEFENCE, not a fix for a
  // live leak: the demo branch runs before the first paint (see the demo-trigger block at the
  // bottom of this script), so nothing has displayed a real name by the time this executes. It
  // belongs here anyway -- this function's contract is "the page now shows anonymized data", and
  // any call that is NOT the boot one (a re-ordered boot, a later invocation) leaves real names
  // on a painted grid under a rewritten payload.
  _rsModalActive = false;
  document.getElementById('modal-root').classList.remove('open');
  renderKpis();
  renderPhases();
  renderUnplanned();
  renderProgressToolbar();
  renderDemoBanner();
}

// ---- Per-package filter (inside each modal, not on the main page) ---------------
// Filters the CURRENTLY OPEN package's affected-users/SKUs table by matching each
// row's visible text (Bruno: "put the search field in every tile and not on the
// main page" -- replaces the earlier cross-package search panel). Pure DOM show/
// hide, no re-render -- checkbox state, cross-tile bubbles, and the CSV export
// (which always exports the full unfiltered list) are all unaffected. No index to
// build/invalidate: the modal's own HTML IS the data source.
function filterModalRows(q) {
  q = String(q || '').trim().toLowerCase();
  var rows = document.querySelectorAll('#modal-content .modal-table tbody tr');
  rows.forEach(function(tr) {
    tr.style.display = (!q || tr.textContent.toLowerCase().indexOf(q) >= 0) ? '' : 'none';
  });
  updateSelectAllState();   // filtering changes which rows count toward "all done"
}
function visibleModalRows() {
  return [].slice.call(document.querySelectorAll('#modal-content .modal-table tbody tr'))
    .filter(function(tr) { return tr.style.display !== 'none'; });
}
// Header checkbox reflects whether every currently VISIBLE row is done -- not
// every row in the package, so it stays meaningful while a filter is active.
function updateSelectAllState() {
  var all = document.getElementById('modal-select-all');
  if (!all) return;
  var rows = visibleModalRows();
  var allDone = rows.length > 0 && rows.every(function(tr) {
    var c = tr.querySelector('[data-chk]'); return c && c.classList.contains('done');
  });
  all.classList.toggle('done', allDone);
  all.setAttribute('aria-checked', allDone ? 'true' : 'false');
}
// Select/deselect every VISIBLE row (respects an active filter -- a hidden row
// is neither shown nor addressable, so it must not be silently toggled along
// with it). Toggle-all semantics: if not everything visible is done yet, this
// marks the rest done; if everything visible is already done, this clears all
// of them -- matching the header checkbox's own displayed state.
function toggleAllVisible() {
  if (!_modalPkg) return;
  var rows = visibleModalRows();
  if (rows.length === 0) return;
  var keys = rows.map(function(tr) {
    var chk = tr.querySelector('[data-chk]');
    var u = _modalUsers[parseInt(chk.getAttribute('data-u'), 10)];
    return rowKey(_modalPkg, _modalIsComp, u);
  });
  var target = !keys.every(function(k) { return progIsDone(k); });
  progSetMany(keys, target);
  rows.forEach(function(tr) {
    var chk = tr.querySelector('[data-chk]');
    chk.classList.toggle('done', target);
    chk.setAttribute('aria-checked', target ? 'true' : 'false');
    tr.classList.toggle('done', target);
  });
  updateModalProgress();
  renderPhases();
  renderProgressToolbar();
  updateSelectAllState();
}
// Delegated 'input' listener on the stable #modal-content parent -- the filter
// input itself is rebuilt on every renderPackageModal() call (innerHTML swap), so
// binding directly to it would need re-attaching on every render.
document.getElementById('modal-content').addEventListener('input', function(e) {
  var inp = e.target.closest('[data-modal-filter]');
  if (inp) { filterModalRows(inp.value); }
});

// ---- "How it works" guide (orientation; opens in the shared modal) -------------
function showHowItWorks() {
  var reviewed = REMPLAN.AssessmentTextMode === 'Reviewed';
  var firstPhase = reviewed ? 'Usually no end-user contact. The owner still checks prerequisites.'
    : 'Quick wins -- no end-user interaction needed.';
  var savings = reviewed ? 'Each account has at most one savings package. It may also need compliance work.'
    : 'Each account contributes savings to at most one package.';
  var coverage = 'Policy owners can approve a scope exception where appropriate. Preserve required protection and keep coverage costs separate from savings.';
  var progress = reviewed ? 'Each row is one progress item. Checking it records progress in this browser without changing a license or confirming savings.'
    : 'Auto-saves in this browser instantly; survives reload.';
  _modalPkg = null; _modalIsComp = false; _rsModalActive = false;   // not a package view -- keeps Reset/Import from refreshing it
  var h = '<h3>How This Remediation Plan Works</h3>'
    + '<p class="guide-lead">Every package groups accounts or products for one <strong>advisory</strong> action. Your organization decides which changes to approve.</p>'
    + '<div class="guide-modal">'
    + '<div class="modal-section"><div class="m-label">The three phases</div><ul class="guide-legend">'
    +   '<li><span class="glabel">Phase 1</span><span>' + firstPhase + '</span></li>'
    +   '<li><span class="glabel">Phase 2</span><span>Review each proposed license change against the needs of the account before approval.</span></li>'
    +   '<li><span class="glabel">Phase 3</span><span>Schedule structural changes alongside other planned work.</span></li>'
    + '</ul></div>'
    + '<div class="modal-section"><div class="m-label">Risk chips</div><ul class="guide-legend">'
    +   '<li><span class="chip chip-risk-low">risk: Low</span><span>No end-user impact expected when the package prerequisites hold. Reflects the action class, not the individual.</span></li>'
    +   '<li><span class="chip chip-risk-medium">risk: Medium</span><span>Check the impact of the change for each account.</span></li>'
    +   '<li><span class="chip chip-risk-high">risk: High</span><span>Involve the owner of the affected security control, compliance requirement or mailbox hold first.</span></li>'
    + '</ul></div>'
    + '<div class="modal-section"><div class="m-label">Deadline chip</div><ul class="guide-legend">'
    +   '<li><span class="chip chip-deadline">Renewal date</span><span>The unused license package shows the earliest recorded deadline relative to the audit. If it has passed, ask procurement for the next reduction date. No chip means no date was recorded.</span></li>'
    + '</ul></div>'
    + '<div class="modal-section"><div class="m-label">Figures</div><ul class="guide-legend">'
    +   '<li><span class="trk trk-sav">Savings</span><span>' + savings + '</span></li>'
    +   '<li><span class="trk trk-comp">Compliance</span><span>' + coverage + '</span></li>'
    + '</ul></div>'
    + '<div class="modal-section"><div class="m-label">Tracking</div><ul class="guide-legend">'
    +   '<li><span class="glabel">Tick a row</span><span>' + progress + '</span></li>'
    +   '<li><span class="glabel">Export / Import</span><span>Portable backup, or move progress to another PC.</span></li>'
    +   '<li><span class="glabel-multi"><span class="xt-bub done">done</span><span class="xt-bub open">open</span></span><span>Shows whether that user is already handled on the other track (savings vs compliance).</span></li>'
    + '</ul></div>'
    + '</div>'
    + '<p class="guide-note">Remediation effort and pricing are scoped <strong>separately</strong>.</p>';
  document.getElementById('modal-content').innerHTML = h;
  document.getElementById('modal-root').classList.add('open');
}
(function() {
  var b = document.getElementById('howitworks-btn');
  if (b) b.addEventListener('click', showHowItWorks);
})();

// Demo trigger: EITHER the ?demo=1 URL param (client-side quick fix on the real
// file -- NOT share-safe, see the comment above DEMO_Anonymize) OR this being a
// server-generated -DemoOutput file (IS_DEMO_OUTPUT, injected PS-side -- already
// fully anonymized before this page was ever written, so the client-side rewrite
// pass is unnecessary; only the state flags need to flip). Must run BEFORE
// progLoad()/the first render -- DEMO_Anonymize() repoints ACTIVE_PROGRESS_KEY at
// a redacted placeholder, and progLoad() must never read real localStorage
// progress (under the real-tenant key) into a demo view, even for the very first
// paint.
var _isDemoView = false;
try {
  var _isDemoOutputFile = (typeof IS_DEMO_OUTPUT !== 'undefined' && IS_DEMO_OUTPUT);
  _isDemoView = /[?&]demo=1(&|$)/.test(window.location.search) || _isDemoOutputFile;
  if (_isDemoOutputFile) {
    DEMO_applied = true;
  } else if (_isDemoView) {
    DEMO_Anonymize();
  }
} catch (demoErr) { /* location unavailable in exotic embeddings -- demo stays off */ }

progLoad();
renderKpis();
renderPhases();
renderUnplanned();
renderProgressToolbar();
renderDemoBanner();

// Auto-open the guide on first visit (once per browser; skipped in demo mode so it
// never lands in a presentation screenshot). Mirrors the heatmap welcome behaviour:
// if localStorage is unavailable (private mode), show it rather than suppress it.
if (!_isDemoView) {
  try {
    if (!window.localStorage.getItem('loa_remplan_guide_seen')) {
      showHowItWorks();
      window.localStorage.setItem('loa_remplan_guide_seen', '1');
    }
  } catch (guideErr) { showHowItWorks(); }
}
</script>
</body>
</html>
'@

# ── Write output ─────────────────────────────────────────────────────────────────
# $htmlHead/$htmlTail are the static shell (head/CSS/body markup, minus the tenant
# label line) built above -- the tenant-label header line, the REMPLAN/PROGRESS_KEY
# head, and the literal JS body are all appended per-output so the real tenant name
# never reaches the -DemoOutput file's content (DR-012).
$realScriptHead = New-RemediationPlanScriptHead -Plan $plan -ProgressKeyValue "loa-remplan::$TenantName::$runStamp" -IsDemoOutput:$false
if ($ReportSnapshot -and $ReportSnapshot.Facts.Mode -ne 'Live') {
    $realScriptHead = New-RemediationPlanScriptHead -Plan $plan -ProgressKeyValue "loa-remplan::$TenantName::$($ReportSnapshot.Facts.Mode)::$runStamp" -IsDemoOutput:$false
}
$realHtml = $htmlHead + "`n" + $realHeaderLine + "`n" + $htmlTail + $realScriptHead + $literalJsBlock

[System.IO.File]::WriteAllText($htmlOutput, $realHtml, [System.Text.Encoding]::UTF8)
$size = [math]::Round((Get-Item -LiteralPath $htmlOutput).Length / 1KB, 1)
if ($env:LOA_OUTPUT_PROFILE -ne 'Secure') {
    Write-Host ""
    Write-Host "  Remediation plan written: $htmlOutput ($size KB)" -ForegroundColor Green
}

if ($DemoOutput) {
    # Share-safe export (DR-012, decision D4): the plan is anonymized BEFORE
    # serialization (ConvertTo-DemoAnonymizedPlan, defined near the top of this
    # script) so this file's raw HTML source never carries real names/UPNs/
    # departments/assessment text -- unlike the client-side ?demo=1 quick fix on
    # the real file above, which only hides the data on screen.
    $demoPlan = ConvertTo-DemoAnonymizedPlan -Plan $plan
    $demoProgressKeyValue = "loa-remplan::demo-" + (Get-Sha256Hex $TenantName) + "::$runStamp"
    $demoScriptHead = New-RemediationPlanScriptHead -Plan $demoPlan -ProgressKeyValue $demoProgressKeyValue -IsDemoOutput:$true
    $demoHtml = $htmlHead + "`n" + $demoHeaderLine + "`n" + $htmlTail + $demoScriptHead + $literalJsBlock

    # NOTE: deliberately NOT named $demoOutput -- PowerShell variable names are
    # case-insensitive, and the [switch]$DemoOutput parameter above is declared
    # with an explicit type that constrains any SAME-NAME (case-insensitive)
    # reassignment in this scope back to [SwitchParameter], which throws when
    # handed a plain path string.
    $demoOutputPath = Join-Path $OutputFolder "M365_RemediationPlan_${runStamp}_DEMO.html"
    [System.IO.File]::WriteAllText($demoOutputPath, $demoHtml, [System.Text.Encoding]::UTF8)
    $demoSize = [math]::Round((Get-Item -LiteralPath $demoOutputPath).Length / 1KB, 1)
    Write-Host "  Share-safe demo export written: $demoOutputPath ($demoSize KB)" -ForegroundColor Green
}
Write-Host ""
