# Remediation Dashboard Implementation Plan (Plan 2 of 3)

> **Status: ✅ Completed and shipped in v0.9.0** (substantially refined in v0.9.1 — client progress tracking, cross-tile bubbles, "How it works" guide, KPI rounding, fixed-price labels; see README changelog). Historical implementation record — the dashboard lives at `M365-RemediationPlan.ps1`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `M365-RemediationPlan.ps1` — a standalone post-processor that renders the RemediationEngine plan object as `M365_RemediationPlan_<ts>.html` (a separate deliverable from the assessment heatmap) — plus orchestrator Stage 6 wiring and Pester smoke tests.

**Architecture:** Thin renderer over the Plan-1 engine: auto-discover the run's CSVs → `Build-RemediationPlan` → inject the plan object as single-line JSON into a self-contained dark-theme HTML page (same visual language, escHtml/CSP hardening, and file conventions as M365-Heatmap.ps1) → JS renders phase columns, package cards, modals, compliance lane, unplanned appendix. Spec: `docs/superpowers/specs/2026-06-12-remediation-plan-design.md`.

**Tech Stack:** PowerShell 7 (`#Requires -Version 7.0`, UTF-8 BOM, ASCII-only strings), inline HTML/CSS/JS in here-strings (literal `@'...'@` for the JS section, interpolated `@"..."@` only where PS values are injected — same split as M365-Heatmap.ps1), Pester 5.

**Reference files the implementer MUST read before coding:**
- `M365-Heatmap.ps1` — visual language (CSS variables/palette/fonts), `Parse-Decimal`, `To-JsonString`, `ConvertTo-HtmlSafe`, `escHtml()`, the CSP `<meta>` block, here-string interpolation split, CSV auto-discovery
- `M365-AssessmentDoc.ps1` — run-timestamp pairing (`Resolve-RunFile` concept), single-line JS-const JSON extraction contract
- `modules/RemediationEngine.psm1` — the plan-object shape (Phases/Packages/ComplianceLane/Unplanned/Totals; DeadlineDate is a dd/MM/yyyy STRING on the pool package, else `$null`)

**Conventions for every task:** full suite green (`pwsh -Command "Invoke-Pester -Path ./tests"`, baseline 477), commit per task, advisory tone in all user-visible text, `--` separators, no euro effort figures anywhere (option C: bands only).

---

### Task 1: Script scaffold — discovery, engine call, JSON injection, HTML shell

**Files:**
- Create: `M365-RemediationPlan.ps1`
- Test: `tests/RemediationPlanHtml.Tests.ps1` (new)

- [ ] **Step 1: Write the failing tests**

Create `tests/RemediationPlanHtml.Tests.ps1`:

```powershell
# RemediationPlanHtml.Tests.ps1 -- smoke tests for the M365-RemediationPlan.ps1 renderer.
# Fixture-driven: tiny CSVs in TestDrive (must NOT depend on the gitignored output/ folder).
BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\M365-RemediationPlan.ps1"

    function script:New-FixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        $userCsv = Join-Path $Folder "M365_LicenseOptimization_$Ts.csv"
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'a@contoso.com'; 'Display Name' = 'Alice <Sales>'; 'Department' = 'Sales'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'
                'Estimated Compliance Cost (EUR)' = '0'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'b@contoso.com'; 'Display Name' = 'Bob'; 'Department' = 'IT'
                'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Estimated Annual Savings (EUR)' = '300'
                'Estimated Compliance Cost (EUR)' = '74'
            }
        ) | Export-Csv -Path $userCsv -NoTypeInformation -Encoding UTF8
        $skuCsv = Join-Path $Folder "M365_SkuInventory_$Ts.csv"
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path $skuCsv -NoTypeInformation -Encoding UTF8
        return $Folder
    }

    function script:Invoke-Renderer {
        param([string]$Folder, [string]$TenantName = 'Contoso & Co')
        & $script:scriptPath -OutputFolder $Folder -TenantName $TenantName *> $null
        $html = Get-ChildItem $Folder -Filter 'M365_RemediationPlan_*.html' | Select-Object -First 1
        if (-not $html) { throw 'renderer produced no HTML file' }
        return (Get-Content $html.FullName -Raw)
    }
}

Describe 'M365-RemediationPlan.ps1 -- scaffold' {
    It 'Generates M365_RemediationPlan_<ts>.html with the run timestamp from the user CSV' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run1')
        & $script:scriptPath -OutputFolder $folder -TenantName 'Contoso' *> $null
        Test-Path (Join-Path $folder 'M365_RemediationPlan_20990101_000000.html') | Should -BeTrue
    }

    It 'Injects the plan as a single-line REMPLAN JS const that round-trips through ConvertFrom-Json' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run2')
        $html = Invoke-Renderer -Folder $folder
        $m = [regex]::Match($html, 'const REMPLAN\s*=\s*(\{.*\});')
        $m.Success | Should -BeTrue
        $plan = $m.Groups[1].Value | ConvertFrom-Json
        $plan.Totals.SavingsEUR | Should -BeGreaterThan 0
        @($plan.Phases).Count | Should -Be 3
    }

    It 'HTML-escapes the PS-interpolated tenant display name (S1 contract)' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run3')
        $html = Invoke-Renderer -Folder $folder -TenantName '<script>alert(1)</script>'
        $html | Should -Not -BeLike '*<script>alert(1)</script>*'
        $html | Should -BeLike '*&lt;script&gt;alert(1)&lt;/script&gt;*'
    }

    It 'Carries the defense-in-depth CSP meta tag' {
        $folder = New-FixtureRun -Folder (Join-Path $TestDrive 'run4')
        $html = Invoke-Renderer -Folder $folder
        $html | Should -BeLike '*http-equiv="Content-Security-Policy"*'
        $html | Should -BeLike "*object-src 'none'*"
    }

    It 'Fails with a clear error when no LicenseOptimization CSV exists' {
        $empty = Join-Path $TestDrive 'empty'; New-Item -ItemType Directory $empty -Force | Out-Null
        { & $script:scriptPath -OutputFolder $empty -TenantName 'X' *> $null } | Should -Throw '*LicenseOptimization*'
    }
}
```

- [ ] **Step 2: Run the new test file — expect failures** (script missing)

Run: `pwsh -Command "Invoke-Pester -Path ./tests/RemediationPlanHtml.Tests.ps1 -Output Detailed"`

- [ ] **Step 3: Implement the scaffold `M365-RemediationPlan.ps1`**

Structure (write complete working code following these contracts — read the reference files for the established patterns):

```powershell
#Requires -Version 7.0
<#
.SYNOPSIS
    Standalone post-processor: renders the remediation plan dashboard
    (M365_RemediationPlan_<ts>.html) from a completed audit's CSVs.
    Separate deliverable from the assessment heatmap -- this is the
    proposal-conversation artifact (spec 2026-06-12-remediation-plan-design.md).
#>
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'output'),
    [string]$ReportCsv,          # explicit user CSV; else newest M365_LicenseOptimization_*.csv in OutputFolder
    [string]$TenantName = ''     # optional display name; orchestrator passes it; else derived (see below)
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
```

Required behaviors:
1. Resolve `$ReportCsv` (param or newest `M365_LicenseOptimization_*.csv`); `throw` with 'LicenseOptimization' in the message when none found. Extract the run timestamp `yyyyMMdd_HHmmss` from the filename; pair `M365_SkuInventory_<ts>.csv` same-run (fallback: newest, WARN host message) — SkuInventory optional (engine accepts empty `-SkuRows`).
2. `Import-Module "$PSScriptRoot\modules\RemediationEngine.psm1" -Force`; load `remediation\RemediationActions.json` via `Import-RemediationActions`; `Get-EngagementConfig -ScriptRoot $PSScriptRoot`; call `Build-RemediationPlan`.
3. Tenant name: use `-TenantName` when given; else try the same-run `M365_ExecutiveSummary_<ts>.csv` the way M365-Heatmap.ps1 derives it (read that script and copy the approach); else fall back to `'M365 Tenant'`.
4. Copy (with `# KEEP IN SYNC with M365-Heatmap.ps1` markers) the helpers: `ConvertTo-HtmlSafe` (PS-side escaping for interpolated values) and `To-JsonString` (single-line `ConvertTo-Json -Depth 12 -Compress` wrapper — match the heatmap's implementation).
5. Compute display strings PS-side where formatting is locale-sensitive: report date (`dd/MM/yyyy` from the run timestamp), totals (raw numbers go in the JSON; JS formats euros with `toLocaleString('de-DE')` like generate-report.js does).
6. Emit the HTML file: `M365_RemediationPlan_<ts>.html` in `$OutputFolder`. The shell for THIS task: full `<head>` (charset, the heatmap's CSP meta block copied verbatim, viewport, title 'M365 Remediation Plan', the heatmap's Google-Fonts links and base CSS custom properties/palette copied so later tasks restyle nothing), a header section with `$(ConvertTo-HtmlSafe $TenantName)` + report date + placeholder `<div id="phases"></div><div id="compliance"></div><div id="unplanned"></div><div id="modal-root"></div>`, and a literal `@'...'@` script section containing `const REMPLAN = __REMPLAN__;` token-replaced after the here-string with the single-line JSON (the heatmap does the same dance for its consts — copy the established mechanism: interpolated section for consts, literal section for code; whichever split the heatmap uses, follow it).
7. Apply the heatmap's `escHtml()` JS helper (copy verbatim, KEEP-IN-SYNC marker) — later tasks use it for ALL plan-derived strings.
8. Final `Write-Host` lines matching the project style ("Remediation plan written: <path>").

- [ ] **Step 4: Run the new test file — all 5 pass; then the FULL suite (482 expected)**

- [ ] **Step 5: Commit**

```bash
git add M365-RemediationPlan.ps1 tests/RemediationPlanHtml.Tests.ps1
git commit -m "feat: remediation dashboard scaffold -- discovery, engine call, JSON injection (plan 2, task 1)"
```

---

### Task 2: Dashboard rendering — header KPIs, phase columns, package cards, compliance lane, unplanned appendix

**Files:**
- Modify: `M365-RemediationPlan.ps1` (the JS/CSS section)
- Test: `tests/RemediationPlanHtml.Tests.ps1` (append)

- [ ] **Step 1: Write the failing tests** (append):

```powershell
Describe 'M365-RemediationPlan.ps1 -- dashboard rendering' {
    BeforeAll {
        $script:folder = New-FixtureRun -Folder (Join-Path $TestDrive 'render')
        $script:html = Invoke-Renderer -Folder $script:folder
    }
    It 'Renders three phase sections with their titles' {
        $script:html | Should -BeLike '*Phase 1*Quick wins*'
        $script:html | Should -BeLike '*Phase 2*Verification*'
        $script:html | Should -BeLike '*Phase 3*Structural*'
    }
    It 'Renders a package card renderer with payback band labels and no euro effort figures' {
        $script:html | Should -BeLike '*payback*'
        # option C: the internal rate must never appear anywhere in the page
        $script:html | Should -Not -BeLike '*HourlyRate*'
        $script:html | Should -Not -BeLike '*125*EUR/h*'
    }
    It 'Has a compliance lane section labeled as investment (not savings)' {
        $script:html | Should -BeLike '*Compliance investment*'
    }
    It 'Renders the unplanned appendix section markup' {
        $script:html | Should -BeLike '*unplanned*'
    }
    It 'Renders empty phases as already-optimized rather than hiding them' {
        $script:html | Should -BeLike '*already optimized*'
    }
}
```

- [ ] **Step 2: Run — expect failures.**

- [ ] **Step 3: Implement the rendering JS/CSS** in the literal script section. Layout contract (visual language = assessment heatmap: same palette variables, dark surfaces, card styling — lift CSS patterns from M365-Heatmap.ps1 rather than inventing):

1. **Header**: tenant name (already escaped PS-side), 'Remediation Plan -- proposal companion to the License Optimization Assessment of <reportDate>', KPI row computed from `REMPLAN.Totals`: recoverable EUR/yr (`toLocaleString('de-DE')` + ' EUR/yr' or euro sign via `€`), total effort hours, combined payback badge, total users in scope.
2. **Payback badge helper** `bandBadge(band, savings)`: band 'green' → label `payback < 1 month`, 'gold' → `payback < 1 quarter`, 'grey' → `payback < 1 year`, 'none' with savings > 0 → `payback > 1 year` (muted), 'none' with savings == 0 → no badge. Colors from the heatmap palette (teal `#3ddad7` for green, the steel-blue `#5b89b6` for gold-band, `#6a6a8e` muted for grey/none). NO euro effort figures anywhere — hours only (option C).
3. **Phase columns**: a 3-column grid (stack on narrow viewports). Column headers: 'Phase 1 -- Quick wins (no user interaction)', 'Phase 2 -- Verification-gated', 'Phase 3 -- Structural projects', each with phase subtotals (EUR/yr, hours, user count). Empty phase → a quiet card: 'Nothing found -- this area is already optimized.'
4. **Package card** (per `phase.Packages` entry, all strings through `escHtml`): Action title; savings `EUR x/yr`; effort `~Nh`; payback badge; user count chip; RiskClass chip (Low teal / Medium steel / High peach — heatmap palette); deadline chip when `DeadlineDate` non-null: `true-down before <date>` (peach). Card is clickable → opens the Task-3 modal (`onclick` wired via `data-` index attributes + addEventListener, NOT inline JS string interpolation — same XSS posture as the heatmap's JSON.stringify approach).
5. **Compliance lane**: full-width section under the phases, header 'Compliance investment -- de-risk, not savings', grey/peach styling, cards show ComplianceCostEUR as 'investment EUR x/yr', user count, NO payback badge.
6. **Unplanned appendix**: renders ONLY when `REMPLAN.Unplanned.length > 0`: warning-styled section 'Unplanned findings -- categories detected by the audit without a remediation mapping yet' listing tag, user count, EUR (loud-lockstep surface). When empty, emit `<!-- unplanned: none -->` so the section grep in tests still matches the word 'unplanned'.
7. **Methodology footer**: one muted paragraph: effort estimates are scoping-grade; savings figures come from audit run `<ts>`; advisory tone.

- [ ] **Step 4: Real-data verification** (manual): `pwsh -File M365-RemediationPlan.ps1 -OutputFolder .\output` → open/inspect `output/M365_RemediationPlan_20260612_101433.html`; confirm: 6 Phase-1 / 9 Phase-2 / 2 Phase-3 packages, pool card with deadline 26/06/2026, compliance lane 5 cards, no unplanned section content, header totals EUR 49,269.08 / 82h.

- [ ] **Step 5: Full suite green (487 expected) + commit**

```bash
git add M365-RemediationPlan.ps1 tests/RemediationPlanHtml.Tests.ps1
git commit -m "feat: remediation dashboard rendering -- phases, package cards, compliance lane (plan 2, task 2)"
```

---

### Task 3: Package detail modal + demo anonymization

**Files:**
- Modify: `M365-RemediationPlan.ps1`
- Test: `tests/RemediationPlanHtml.Tests.ps1` (append)

- [ ] **Step 1: Failing tests** (append):

```powershell
Describe 'M365-RemediationPlan.ps1 -- modal and anonymization' {
    BeforeAll {
        $script:html3 = Invoke-Renderer -Folder (New-FixtureRun -Folder (Join-Path $TestDrive 'modal'))
    }
    It 'Ships a modal renderer that escapes user-derived strings' {
        $script:html3 | Should -BeLike '*showPackageModal*'
        # fixture display name contains <Sales> -- must never appear unescaped
        $script:html3 | Should -Not -BeLike '*Alice <Sales>*'
    }
    It 'Modal content covers steps, prerequisites and verification question' {
        $script:html3 | Should -BeLike '*Prerequisites*'
        $script:html3 | Should -BeLike '*Verification*'
    }
    It 'Ships the demo anonymization toggle' {
        $script:html3 | Should -BeLike '*DEMO_Anonymize*'
    }
}
```

- [ ] **Step 2: Run — failures expected.**

- [ ] **Step 3: Implement:**

1. `showPackageModal(phaseIdx, pkgIdx)` — overlay modal (heatmap modal styling): package Action as title; meta row (savings, hours, payback badge, risk); Steps paragraph; Prerequisites bullet list; VerificationQuestion highlighted box when non-empty ('Ask per user: ...'); affected-user table (Name / UPN / Dept / EUR-yr, sorted savings desc, `escHtml` on every cell — the pool package reuses this table as SKU rows, which is by design: UPN=partnumber, Name=friendly name, Dept='N unassigned seat(s)'). Close on backdrop click + Escape.
2. Wire cards: render cards with `data-phase`/`data-pkg` attributes; one delegated `addEventListener('click', ...)` resolves indices — no user data in inline handlers.
3. `DEMO_Anonymize()` — read M365-Heatmap.ps1's demo machinery first and reuse its approach at small scale: a `DEMO_CHARACTER_NAMES` array (copy the heatmap's list), deterministic index assignment per unique UPN, replaces `Users[].Name` with a character name and `Users[].UPN` with `<character>@redacted.local`, skips the pool package (Tags includes 'UNASSIGNED_POOL' — SKU names are not personal data), then re-renders. Trigger: `?demo=1` URL param or `D` keypress, matching whichever convention the heatmap uses (read it; mirror it).

- [ ] **Step 4: Real-data check** (manual): regenerate against output/, open modal on the DORMANT package (82 users), verify demo toggle anonymizes user rows but not the pool SKUs.

- [ ] **Step 5: Full suite green (490 expected) + commit**

```bash
git add M365-RemediationPlan.ps1 tests/RemediationPlanHtml.Tests.ps1
git commit -m "feat: remediation dashboard modal + demo anonymization (plan 2, task 3)"
```

---

### Task 4: Orchestrator Stage 6 wiring

**Files:**
- Modify: `M365-LOA-v08.ps1` (Stage 6, after the heatmap step)
- Test: manual orchestrator-shape check (the post-processor block pattern is not unit-tested for the other three either; consistency check below)

- [ ] **Step 1: Add the wiring** after the heatmap block in `M365-LOA-v08.ps1` (same non-fatal try/catch pattern as the heatmap/SummaryXLS/AssessmentDoc blocks — copy the structure):

```powershell
# Remediation plan dashboard (standalone deliverable -- spec 2026-06-12)
$remediationScript = Join-Path $PSScriptRoot "M365-RemediationPlan.ps1"
if (Test-Path $remediationScript) {
    Write-Host "  Generating remediation plan dashboard ..." -ForegroundColor DarkGreen
    try {
        & $remediationScript -OutputFolder $OutputFolder -TenantName $tenantDisplayName
        Write-Log "Remediation plan dashboard generated successfully"
    } catch {
        Write-Log "Remediation plan generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Remediation plan generation failed: $($_.Exception.Message)"
    }
}
```

Place it AFTER the AssessmentDoc block (the remediation deliverables are additive; assessment artifacts keep their order).

- [ ] **Step 2: Verify**: full Pester suite green; then a dry consistency check — `Select-String -Path M365-LOA-v08.ps1 -Pattern 'RemediationPlan'` shows the block, and running the renderer standalone against `output/` still works (`pwsh -File M365-RemediationPlan.ps1 -OutputFolder .\output -TenantName "PROTECTION UNIT"`).

- [ ] **Step 3: Commit**

```bash
git add M365-LOA-v08.ps1
git commit -m "feat: orchestrator stage 6 wires the remediation plan dashboard (plan 2, task 4)"
```

---

### Task 5: Wrap-up — final review pass + docs

- [ ] **Step 1:** Dispatch the project's standard code-reviewer over the whole Plan-2 diff; fix findings; re-run suite.
- [ ] **Step 2:** Update CLAUDE.md (post-commit convention): renderer entry, orchestrator pipeline step 7 mention, test counts.
- [ ] **Step 3:** Push.

## Out of scope (Plan 3)

`M365-RemediationDoc.ps1` (docx proposal via node `docx@^9.6.1`, AssessmentDoc pattern) — separate plan.
