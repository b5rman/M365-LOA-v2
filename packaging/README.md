# Runtime packaging contract

The consultant command `tools/Invoke-CaReferenceDiagnostic.ps1` runs only from a
trusted repository checkout. It is never invoked by the assessment or included in
the runtime export. Only its pure diagnostic module is shared with the LOA.
Private details require an explicit local console request. The tool checks the
final destination reported by the SDK. It cannot prevent every internal redirect.
The supervising process enforces the overall deadline if an SDK call blocks.
For offline and explicit live modes see the [usage guide](../README.md#consultant-check-for-conditional-access-references).

The normal PowerShell CLI defaults to `-OutputProfile Standard` and keeps its report and console behavior.
`-OutputProfile Secure` selects a concise console and a unique run folder with private working files
and three customer deliverables: the HTML dashboard, Excel summary and HTML remediation plan.
`-NoHeatmap` still omits the dashboard. Incomplete generation fails after normal cleanup; completed
reports remain available. Secure defaults audit-log collection to 90 minutes and honors an explicit
`-AuditLogWaitMinutes`. Collection finishes earlier when its searches are complete; a request already
in progress can finish after the limit. The previous process `LOA_OUTPUT_PROFILE` value is restored on success or failure.

## Before you create a consultant package

From the checkout you export from, run the report column check on your own tenant:

```powershell
pwsh -NoProfile -File tools/Invoke-ReportColumnCheck.ps1
```

Create the package only on `PASS`. On `FAIL`, Microsoft has renamed or dropped a usage report column, or a
number column no longer holds numbers: bring the column rules in `modules/GraphCollection.psm1` in line
first. On `INCOMPLETE`, a report did not download or holds no rows: run the check again. The check also
says which download path the reports came through; a normal audit uses the parallel one.
The check signs in with the audit's app registration, does not touch the usage-report privacy setting and
prints column names and counts only. The tool itself writes no file; the collector it runs downloads some
reports to temporary files and deletes them, as in every audit. It is not part of the package: a
consultant who meets a changed report gets a stopped audit and a message to pass on.

## Export a supported runtime

```powershell
pwsh -File tools/Export-LoaRuntime.ps1 -SourceRoot . -OutputDirectory D:\Build\runtime -Mode Disk
pwsh -File tools/Export-LoaRuntime.ps1 -SourceRoot . -OutputDirectory D:\Build\memory -Mode Memory
pwsh -File tools/Export-LoaRuntime.ps1 -SourceRoot . -OutputDirectory D:\Build\tests -Mode MemoryTests
```

PowerShell 7.7 or later is required, as for the audit itself (README, Requirements): the exporter and the
entry points and report scripts it packages stop on an older version before anything runs.

The destination must be absent or empty and outside the source. The exporter validates every input
before writing. Its sole normal output is a JSON receipt with schema version, mode, relative file
names and SHA-256 hashes, and the number of exported scenario scripts (zero in MemoryTests).
No receipt or manifest is placed inside the runtime. Disk mode preserves every byte.

`packaging/loa-runtime-contract.json` owns the runtime inventory. Add or remove modules and scenarios
in its explicit file lists with the corresponding source change. Unknown files inside declared runtime
directories, missing declared files, links, unsafe paths and unsupported contract versions fail early.
Unrelated developer tools outside those directories do not enter the runtime. Dependency versions
are tested against CI pins; consumers install test dependencies only in their isolated source copy.

A consumer can copy the contract and exporter outside the payload, export Disk, then export Memory
from that runtime-only snapshot using `-ContractPath` pointing to the copied manifest. MemoryTests uses
the original source tree, since verification tests are intentionally absent from the runtime.

## Memory host version 1

The host explicitly sets `LOA_RUNTIME_HOST=MemoryV1` and supplies:

- `Test-LoaMemoryFile`, `Get-LoaMemoryText`, `Get-LoaMemoryScript`
- `Import-LoaMemoryModule`, `Get-LoaMemoryScenarioFiles`
- Global roots `LoaMemoryRoot`, `LoaMemoryModuleRoot`, `LoaMemoryPostprocessRoot`, `LoaMemoryToolsRoot`, `LoaMemoryScenarioRoot`

The source owns conditional imports, resource access and scenario enumeration. Memory export removes
only AST using-module statements that resolve to the declared Classes module and replaces actual
PSScriptRoot variable nodes with the matching root. Comments and string literals are untouched.
The host must load Classes into the shared session before compiling dependent scriptblocks. This
preserves type identity and stable roots inside nested functions, where automatic PSScriptRoot
otherwise becomes empty. The host loads proprietary runtime scripts from memory without extracting
them to disk; exporter output is an intermediate build artifact, not a customer distribution.

MemoryTests exports Classes, Scenarios and ScenarioEngine verification files with the same AST
rules. The host sets `LoaReferenceTestsRoot` to a verification-only reference tree. ScenarioEngine
fixtures temporarily replace and restore the in-memory scenario inventory. Test descriptions and
formatting are never downstream transformation anchors.

Older source commits without the contract require a separately maintained legacy adapter. Do not
retroactively apply this contract to a previously tested version or silently fall back to text patches.
