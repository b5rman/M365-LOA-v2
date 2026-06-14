# Remediation Proposal Document Implementation Plan (Plan 3 of 3)

> **Status: ✅ Completed and shipped in v0.9.0** (refined in v0.9.1 — effort/payback stripped for the fixed-price model, labels aligned with the dashboard; see README changelog). Historical implementation record — the generator pair lives at `M365-RemediationDoc.ps1` + `remediation-doc.js`.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build `M365-RemediationDoc.ps1` + `remediation-doc.js` — the post-processor pair that renders the RemediationEngine plan as `M365_RemediationProposal_<ts>.docx`, the printable proto-statement-of-work (spec "Deliverable 2"). Plus orchestrator Stage 6 wiring.

**Architecture:** PS wrapper re-runs the engine from the run's CSVs (NO dependency on the dashboard HTML), writes a JSON payload, and invokes node with a new `remediation-doc.js` generator (CommonJS, `docx@^9.6.1`, EASI branding — same toolchain and idioms as `generate-report.js` / the `M365-AssessmentDoc.ps1` wrapper). A `-PayloadOnly` switch makes the PS side fully Pester-testable without node. Spec: `docs/superpowers/specs/2026-06-12-remediation-plan-design.md`, section "Deliverable 2".

**Tech Stack:** PowerShell 7 (UTF-8 BOM, ASCII-only), Node.js CommonJS + `docx@^9.6.1`, Pester 5.

**Reference files the implementer MUST read before coding:**
- `M365-AssessmentDoc.ps1` — node invocation, `docx` auto-install with surfaced npm stderr, cover-image validation, output conventions
- `generate-report.js` — docx idioms: `cell`/`kvTable`/`dataTable`/`headerCell` helpers, EASI branding colors, section structure, `capText`, CLI argument shape
- `M365-RemediationPlan.ps1` — CSV discovery / same-run pairing / tenant-name derivation / engine invocation (REUSE this logic verbatim where noted)
- `modules/RemediationEngine.psm1` — plan-object shape (Phases[].Packages[], ComplianceLane, Unplanned, Totals; DeadlineDate dd/MM/yyyy string or null; option C: bands only, never a rate)

**Conventions per task:** full suite green (baseline 500), commit per task, advisory tone, `--` separators, option C (no euro effort figures or rates anywhere in the docx).

---

### Task 1: PS wrapper — discovery, engine, JSON payload (`-PayloadOnly` testable)

**Files:**
- Create: `M365-RemediationDoc.ps1`
- Test: `tests/RemediationDoc.Tests.ps1` (new)

- [ ] **Step 1: Write the failing tests**

Create `tests/RemediationDoc.Tests.ps1`:

```powershell
# RemediationDoc.Tests.ps1 -- PS-side tests for the remediation proposal generator.
# -PayloadOnly keeps node out of the test path; the docx step is covered by the
# real-data smoke in the plan's final task.
BeforeAll {
    $script:scriptPath = "$PSScriptRoot\..\M365-RemediationDoc.ps1"

    function script:New-DocFixtureRun {
        param([string]$Folder, [string]$Ts = '20990101_000000')
        New-Item -ItemType Directory -Path $Folder -Force | Out-Null
        @(
            [PSCustomObject]@{
                'User Principal Name' = 'a@contoso.com'; 'Display Name' = 'Alice'; 'Department' = 'Sales'
                'All Tags' = 'DISABLED_ACCOUNT'
                'Estimated Annual Savings (EUR)' = '500'
                'Estimated Compliance Cost (EUR)' = '0'
                'Assigned Licenses' = 'Microsoft 365 E3'
                'Annual License Cost (EUR)' = '500'
                'Recommendation' = 'Account sign-in is blocked -- review whether the license can be removed.'
            }
            [PSCustomObject]@{
                'User Principal Name' = 'b@contoso.com'; 'Display Name' = 'Bob'; 'Department' = 'IT'
                'All Tags' = 'DORMANT;CA_COMPLIANCE'
                'Estimated Annual Savings (EUR)' = '300'
                'Estimated Compliance Cost (EUR)' = '74'
                'Assigned Licenses' = 'Office 365 E1'
                'Annual License Cost (EUR)' = '300'
                'Recommendation' = 'No interactive sign-in for 95 days.'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_LicenseOptimization_$Ts.csv") -NoTypeInformation -Encoding UTF8
        @(
            [PSCustomObject]@{
                'SkuPartNumber' = 'SPE_E3'; 'Friendly Name' = 'Microsoft 365 E3'; 'AppliesTo' = 'User'
                'Total' = 100; 'ConsumedUnits' = 95; 'Available' = 5
                'Monthly Unit Price (EUR)' = '33.10'
                'Next Lifecycle Date' = '27/06/2099'; 'Subscription Status' = 'Enabled'; 'Is Trial' = 'False'
            }
        ) | Export-Csv -Path (Join-Path $Folder "M365_SkuInventory_$Ts.csv") -NoTypeInformation -Encoding UTF8
        return $Folder
    }
}

Describe 'M365-RemediationDoc.ps1 -- payload generation' {
    BeforeAll {
        $script:folder = New-DocFixtureRun -Folder (Join-Path $TestDrive 'doc1')
        & $script:scriptPath -OutputFolder $script:folder -CustomerName 'Contoso' -PayloadOnly *> $null
        $script:payloadPath = Join-Path $script:folder 'M365_RemediationProposal_20990101_000000.json'
    }

    It 'Writes the payload JSON named with the run timestamp' {
        Test-Path $script:payloadPath | Should -BeTrue
    }

    It 'Payload carries plan, customer, run metadata -- and never the hourly rate' {
        $raw = Get-Content $script:payloadPath -Raw
        $p = $raw | ConvertFrom-Json
        $p.customerName | Should -Be 'Contoso'
        $p.reportDate | Should -Be '01/01/2099'
        $p.runStamp | Should -Be '20990101_000000'
        @($p.plan.Phases).Count | Should -Be 3
        $p.plan.Totals.SavingsEUR | Should -BeGreaterThan 0
        $raw | Should -Not -BeLike '*HourlyRate*'
    }

    It 'Payload pool package carries the deadline string' {
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $pool = $p.plan.Phases[0].Packages | Where-Object { $_.Tags -contains 'UNASSIGNED_POOL' }
        $pool.DeadlineDate | Should -Be '27/06/2099'
    }

    It 'Strips the per-user detail arrays from the payload (docx tables are package-level)' {
        # Users[] bloats the payload and the proposal does not print user lists --
        # only UserCount matters. The engine output keeps them; the payload drops them.
        $p = (Get-Content $script:payloadPath -Raw) | ConvertFrom-Json
        $pkg = $p.plan.Phases[0].Packages | Select-Object -First 1
        $pkg.PSObject.Properties['Users'] | Should -BeNullOrEmpty
        $pkg.UserCount | Should -BeGreaterThan 0
    }

    It 'Fails with a clear error when no LicenseOptimization CSV exists' {
        $empty = Join-Path $TestDrive 'empty'; New-Item -ItemType Directory $empty -Force | Out-Null
        { & $script:scriptPath -OutputFolder $empty -CustomerName 'X' -PayloadOnly *> $null } | Should -Throw '*LicenseOptimization*'
    }
}
```

- [ ] **Step 2: Run the new test file — failures expected** (script missing).

- [ ] **Step 3: Implement `M365-RemediationDoc.ps1`**

Contracts (REUSE the discovery/derivation logic from `M365-RemediationPlan.ps1` — copy with `# KEEP IN SYNC with M365-RemediationPlan.ps1` markers where identical):

```powershell
#Requires -Version 7.0
[CmdletBinding()]
param(
    [string]$OutputFolder = (Join-Path $PSScriptRoot 'output'),
    [string]$ReportCsv,
    [string]$CustomerName = '',   # like AssessmentDoc's -CustomerName; falls back to exec-CSV derivation
    [string]$LogoPath,            # optional cover image -- validate exactly like M365-AssessmentDoc.ps1 (exists + jpg/jpeg/png)
    [switch]$PayloadOnly          # write the JSON payload and exit (test hook; skips node entirely)
)
```

1. Same CSV discovery / run-stamp extraction / same-run SkuInventory pairing / tenant-name fallback chain as M365-RemediationPlan.ps1 (`-CustomerName` plays the role `-TenantName` plays there).
2. LogoPath validation copied from M365-AssessmentDoc.ps1 (throw/Write-Error + return on bad extension or missing file) — only when `$LogoPath` given.
3. Import RemediationEngine, build the plan (same call chain).
4. Build the payload: a hashtable `@{ customerName; reportDate (dd/MM/yyyy); runStamp; generatedOn = (Get-Date -Format 'dd/MM/yyyy'); plan = <plan> }` where `<plan>` is the engine output with each package's `Users` property REMOVED (build shallow copies — do NOT mutate the engine object; loop phases/compliance packages and `$pkg | Select-Object -ExcludeProperty Users` or rebuild [PSCustomObject] without Users) and Unplanned kept as-is.
5. Write `M365_RemediationProposal_<ts>.json` into `$OutputFolder` via `ConvertTo-Json -Depth 12` (multi-line fine here — node reads a file, not an inline const). If `-PayloadOnly`: Write-Host + `return`.
6. Node step (Task 3 fleshes out the JS; wire the invocation NOW following M365-AssessmentDoc.ps1's pattern): docx module auto-install check (copy the AssessmentDoc mechanism incl. `docx@^9.6.1` pin and npm stderr surfacing), then `& node "$PSScriptRoot\remediation-doc.js" $payloadPath $docxPath @optionalCoverArgs`; on node exit code != 0 throw with the captured stderr. Output `M365_RemediationProposal_<ts>.docx`. Delete the payload JSON after a successful docx (keep on failure for diagnosis — and always keep it under `-PayloadOnly`).

- [ ] **Step 4: Run the test file (6 passing) then the FULL suite — expect 506 / 0.**

- [ ] **Step 5: Commit**

```bash
git add M365-RemediationDoc.ps1 tests/RemediationDoc.Tests.ps1
git commit -m "feat: remediation proposal PS wrapper -- payload generation + node wiring (plan 3, task 1)"
```

---

### Task 2: `remediation-doc.js` — the docx generator

**Files:**
- Create: `remediation-doc.js`
- Test: real-data smoke in Step 4 (node-side; no Pester)

- [ ] **Step 1: Read `generate-report.js` end-to-end.** Reuse its idioms verbatim where applicable: branding constants, `cell`/`headerCell`/`kvTable`/`dataTable`/`capText` helpers, cover/header image handling, CLI parsing, `Packer` output. CLI contract: `node remediation-doc.js <payload.json> <output.docx> [--cover <img>]`.

- [ ] **Step 2: Implement the document** per spec "Deliverable 2" (advisory tone everywhere; option C wording — hours and payback bands, never rates or engagement prices; euros via `toLocaleString('de-DE')` + ' EUR' or the euro sign — match generate-report.js's existing convention):

1. **Cover/title block**: customer name, 'M365 License Remediation Proposal', 'Companion to the License Optimization Assessment of <reportDate>', generated date. Optional cover image like generate-report.js.
2. **Executive summary page**: paragraph stating recoverable spend (Totals.SavingsEUR €/yr), total estimated effort (Totals.EffortHours h), users in scope, and the payback story in option-C wording keyed off Totals.Band: green → 'the recovered annual spend exceeds the remediation effort cost within the first month after execution'; gold → '...within the first quarter'; grey → '...within the first year'; none → omit the payback sentence. Then a 3-row summary table (one per phase): Phase / Packages / Users / Recoverable EUR-yr / Effort h.
3. **One section per phase** (page break before each): heading (the dashboard's exact phase titles), phase subtotal line, then a `dataTable`: Action | Users | Recoverable EUR/yr | Effort | Payback | Deadline. Payback column = band label text ('< 1 month' / '< 1 quarter' / '< 1 year' / '> 1 year' when savings>0, '--' when savings=0); Deadline = DeadlineDate or '--'. Below the table, a compact per-package detail list: Action as bold run, then Steps sentence, then 'Prerequisites: ...' joined with '; ', then 'Verification per user: ...' when present. Empty phase → single paragraph 'Nothing found -- this area is already optimized.'
4. **Compliance investment section**: header 'Compliance investment -- de-risk, not savings'; table Action | Users | Investment EUR/yr | Effort; same detail list below. Omit the section entirely when the lane is empty.
5. **Unplanned findings appendix**: only when non-empty — table Tag | Users | EUR/yr with the loud-lockstep explanation sentence.
6. **Prerequisites & assumptions page**: deduplicated union of all package prerequisites as a bullet list, plus the standing assumptions (savings from audit run `<runStamp>`; public list prices unless stated otherwise; verification-gated actions require per-user confirmation).
7. **Methodology footnote**: effort estimates are scoping-grade planning figures, not fixed quotes; data reflects the audit point in time.
8. **'Proposed next step' closing page**: short editable template text -- e.g. phased engagement starting with Phase 1 quick wins, EASI to provide a formal quotation; explicitly marked '[Account manager: adapt this section to the customer]'.

All dynamic strings through `capText`; numbers never NaN (guard like generate-report.js).

- [ ] **Step 3: Wire-check**: `node --check remediation-doc.js` passes.

- [ ] **Step 4: Real-data smoke**: generate the payload (`pwsh -File M365-RemediationDoc.ps1 -OutputFolder .\output -CustomerName "PROTECTION UNIT" -PayloadOnly`), then run node directly on it, then run the wrapper end-to-end WITHOUT -PayloadOnly. Expect `output/M365_RemediationProposal_20260612_101433.docx` to generate; verify it opens (file size > 10KB, PK zip header bytes `50 4B`).

- [ ] **Step 5: Full suite green (506) + commit**

```bash
git add remediation-doc.js
git commit -m "feat: remediation proposal docx generator (plan 3, task 2)"
```

---

### Task 3: Orchestrator wiring + wrap-up

- [ ] **Step 1:** Add the Stage 6 block in `M365-LOA-v08.ps1` AFTER the RemediationPlan block, same non-fatal pattern:

```powershell
# Remediation proposal document (standalone deliverable -- spec 2026-06-12)
$remediationDocScript = Join-Path $PSScriptRoot "M365-RemediationDoc.ps1"
if (Test-Path $remediationDocScript) {
    Write-Host "  Generating remediation proposal document ..." -ForegroundColor DarkGreen
    try {
        & $remediationDocScript -OutputFolder $OutputFolder -CustomerName $tenantDisplayName
        Write-Log "Remediation proposal document generated successfully"
    } catch {
        Write-Log "Remediation proposal generation failed" -Level WARN -ErrorRecord $_
        Write-Warning "  Remediation proposal generation failed: $($_.Exception.Message)"
    }
}
```

- [ ] **Step 2:** Full suite green; regenerate end-to-end against `output/` once more; inspect the docx content (extract `word/document.xml` from the zip and grep for: the exec-summary payback sentence, all three phase titles, 'Compliance investment', the methodology text, and the ABSENCE of 'HourlyRate'/rate figures).
- [ ] **Step 3:** Commit wiring; dispatch the project's standard final code-review over the whole Plan-3 diff; fix findings.
- [ ] **Step 4:** Update CLAUDE.md (new files, pipeline step 7, test counts), memory, push.
