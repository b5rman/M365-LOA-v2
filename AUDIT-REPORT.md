# Golden Image Audit Report
**Date**: 2026-03-28
**Source of Truth**: `Golden Image/M365-LOA.ps1` (v0.7.1 monolith, 8,736 lines)
**Target**: v0.8 modular refactor (11 modules + 49 scenarios + orchestrator)

---

## Executive Summary

**Total discrepancies found: 95+**
- **HIGH severity: 22** (logic bugs, missing guards, broken properties, wrong API paths)
- **MEDIUM severity: 35** (missing sub-paths, altered text, missing context)
- **LOW/INFO: 38+** (cosmetic, diagnostic logging, minor text)

### Top 10 Critical Issues

| # | Location | Issue |
|---|----------|-------|
| 1 | `020-SharedMailbox.ps1` | **SHARED MAILBOX HOLD recommends license removal** - monolith correctly retains license. Data-loss risk. |
| 2 | `UserContext.psm1:201-208` | **Email App Usage parsing broken** - checks for 'True'/'Yes' but Graph returns app-name strings. All email client detection dead. |
| 3 | `080-FrontlinePipeline.ps1:48` | **`$ctx.HasArchiveMailbox` doesn't exist** on class - archive guard bypassed, F3 recs for users with active archives. |
| 4 | `150-CloudPcUtilization.ps1` | **5 HIGH issues**: wrong entry guard, missing 14-day recency, missing savings, missing prerequisite check, missing sub-paths. |
| 5 | `190-Arbitrage.ps1` | **Missing tenant family gate + 300-seat cap** - recommends Business SKUs to Enterprise tenants exceeding limits. |
| 6 | `GraphCollection.psm1:225` | **Copilot API URI wrong** - uses `beta/copilot/reports/` instead of confirmed `beta/reports/`. |
| 7 | `Helpers.psm1:126` | **Invoke-GraphWithRetry off-by-one** - retries 4x instead of 5x (uses `-lt` instead of `-le`). |
| 8 | `SkuInventory.psm1:512-524` | **HighPrivRoles has ~25 roles instead of ~55** - causes admin misclassification. |
| 9 | `SummaryEngine.psm1` | **28+ missing exec summary rows** across all tiers. |
| 10 | `OutputWriter.psm1:142` | **Extra 'CA Policies' column** breaks downstream consumer column contract. |

---

## Phase 0: Tag Inventory

### Tags in monolith but MISSING from v0.8 scenarios (~31)
Most are informational notes, observations, or tags consolidated into broader scenarios:
- INACTIVE HOLD WITH LICENSE, SHARED MAILBOX REVIEW, DATA GAP, TRIAL LICENSE, LICENSE CAPACITY QUEUE, CLOUD LICENSE SYNC ERROR
- LICENSING CHECK (split into 5 sub-tags in 110-ComplianceGaps)
- EXTERNAL SHARING REVIEW, E3 TO BUSINESS PREMIUM, BUSINESS PREMIUM INVERSION, STANDALONE APPS REVIEW
- BUNDLE OPPORTUNITY, ENTRA SUITE OVERLAP, INTUNE SUITE OVERLAP, ONEDRIVE PLAN 2 REVIEW
- ~15 usage observation sub-tags consolidated into 280-UsageObservations

### Tags in v0.8 but NOT in monolith (~12 new scenarios)
SPO_PLAN_MISMATCH, AUDIO_CONF_SHELFWARE, STALE_ACTIVATION, EXO_SHELFWARE, OD_KIOSK_WASTE, CPC_NEVER_SIGNED_IN, CPC_LOW_USAGE, FRANKENSTEIN, FRANKENSTEIN_FRONTLINE, FRANKENSTEIN_BUNDLE, DEFENDER_OVERLAP, NO_APP_CLIENT

---

## Phase 1A: Helpers

| ID | Sev | Description |
|----|-----|-------------|
| DISC-003 | **HIGH** | `Invoke-GraphWithRetry` off-by-one: `-lt` vs `-le` means v0.8 retries 4x instead of 5x |
| DISC-012 | MEDIUM | Missing user guidance in pricing CSV warning |
| DISC-014 | MEDIUM | Missing fallback guidance in ForceSkuRefresh abort message |
| DISC-019 | MEDIUM | Connection.psm1: JSON parse failure throws instead of warning+fallback |

---

## Phase 3: Data Collection Modules

### GraphCollection
| ID | Sev | Description |
|----|-----|-------------|
| DISC-3A-02 | **HIGH** | Copilot URI wrong: `beta/copilot/reports/` instead of `beta/reports/` |
| DISC-3A-01 | HIGH | Adds 401 (Unauthorized) as retryable in runspaces - monolith fails immediately on 401 |

### SkuInventory
| ID | Sev | Description |
|----|-----|-------------|
| DISC-3B-13 | **HIGH** | HighPrivRoles has ~25 roles instead of ~55 - admin misclassification |
| DISC-3B-01 | HIGH | Sign-in API uses v1.0 instead of beta (may be intentional per commit 93f542d) |
| DISC-3B-11 | MEDIUM | Missing `SkuData` return key from contract |
| DISC-3B-02 | MEDIUM | Missing `$lkpCloudPcLastActive` and `$lkpCloudPcDeviceName` lookups |
| DISC-3B-15 | MEDIUM | `$allUPNs` only from `$lkpUserObj` - misses report-only users |

### EntraCollection
| ID | Sev | Description |
|----|-----|-------------|
| DISC-3D-01 | LOW | PIM $select missing startDateTime/endDateTime fields |

---

## Phase 4: UserContext & Classes (CRITICAL)

| ID | Sev | Description |
|----|-----|-------------|
| DISC-UC-009 | **HIGH** | Email App Usage parsing uses `'True'/'Yes'` but Graph returns app-name strings - ALL email client detection broken (POP3/IMAP/SMTP never detected) |
| DISC-UC-003 | **HIGH** | `$ctx.HasArchiveMailbox` not on class - 080-FrontlinePipeline archive guard completely bypassed |
| DISC-UC-001 | **HIGH** | `$ctx.CloudPcType` not on class - 050-NoActivity misses non-Enterprise CPC users |
| DISC-UC-002 | **HIGH** | `$ctx.CloudPcDaysSinceSignIn` not on class (class has `CpcDaysSinceSignIn`) |
| DISC-UC-004/5/6 | MEDIUM | `$ctx.EmailActivity`, `$ctx.OneDriveActivity`, `$ctx.TeamsActivity` not on class |
| DISC-UC-007 | MEDIUM | `$ctx.EmailSent`/`$ctx.EmailReceived` vs actual `EmailSend`/`EmailReceive` |
| DISC-UC-008 | MEDIUM | `LastLicenseChange` never populated |
| DISC-UC-010 | MEDIUM | Overlap detection missing GroupOk safety check - false overlaps possible |

---

## Phase 5: Scenario Detection Logic

### Batch 5A (010, 020, 025)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-020A | **HIGH** | **020-SharedMailbox**: SHARED MAILBOX HOLD incorrectly recommends license removal with full savings. Monolith retains license ($0 savings). **DATA LOSS RISK.** |
| DISC-010C | MEDIUM | 010-DisabledAccount: INACTIVE HOLD says "remove license" instead of "delete user account" |
| DISC-010D | MEDIUM | 010-DisabledAccount: Missing MDO policy count in disabled shared mailbox text |

### Batch 5B (030, 040, 050)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-050A | **HIGH** | 050-NoActivity: `$ctx.CloudPcType` and `$ctx.CloudPcDaysSinceSignIn` don't exist on class |
| DISC-050B | MEDIUM | 050-NoActivity: BACKGROUND_SYNC won't fire for users already flagged for removal |

### Batch 5C (060, 070, 080)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-080A | MEDIUM | 080-FrontlinePipeline: RESCUE always targets E1, missing Business Basic path |
| DISC-080B | MEDIUM | 080-FrontlinePipeline: RESCUE missing compliance add-on cost netting |
| DISC-080C | MEDIUM | 080-FrontlinePipeline: RESCUE text says "unlimited archive" instead of "50 GB archive" |
| DISC-070A | MEDIUM | 070-DuplicateDetection: Missing MDO P1 temporal caveat (Summer 2026 E3 inclusion) |

### Batch 5D (085, 090, 095, 100)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-095B | MEDIUM | 095-Shelfware: Missing PREMIUM ADD-ON REVIEW path (desktop→web-only downgrade) |
| DISC-095C | MEDIUM | 095-Shelfware: Missing INACTIVE ADD-ON REVIEW for web-only products |
| DISC-100A | MEDIUM | 100-CopilotAdoption: Can't distinguish "report loaded, user absent" from "report failed" |

### Batch 5E (105, 110, 115)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-105A | MEDIUM | 105-TeamsPhone: Missing LICENSING CHECK for Teams Phone without Teams client (EEA) |
| DISC-110D | MEDIUM | 110-ComplianceGaps: Combined CA+MDO text missing policy counts, pricing, scoped distinction |
| DISC-110E | MEDIUM | 110-ComplianceGaps: CA standalone missing scoped vs tenant-wide branch |

### Batch 5F (120, 125, 130, 135)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-120A | **HIGH** | 120-ExoRightSizing: Different size threshold (45GB vs 50GB) |
| DISC-120B | **HIGH** | 120-ExoRightSizing: Missing "no suite with EXO" guard |
| DISC-130A | **HIGH** | 130-LegacyServiceAccount: Missing CA/MDO compliance guard |
| DISC-205A | **HIGH** | 205-ExchangeKiosk: Missing CA/MDO compliance note |

### Batch 5G (140, 145, 150, 155)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-150A | **HIGH** | 150-CloudPcUtilization: Entry guard only checks Enterprise CPC, misses Business/Standard |
| DISC-150B | **HIGH** | 150-CloudPcUtilization: Missing 14-day recency guard - false positives on active PCs |
| DISC-150C | **HIGH** | 150-CloudPcUtilization: Missing savings calculation (all $0) |
| DISC-150E | **HIGH** | 150-CloudPcUtilization: Missing CPC Enterprise prerequisite check |
| DISC-140A | MEDIUM | 140-SecurityGap: Missing 5+ sub-scenarios |

### Batch 5H (160, 165, 170, 175, 180)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-175A | **HIGH** | 175-PowerBIReview: Missing Premium Capacity review path entirely |
| DISC-170B | MEDIUM | 170-StorageWarnings: Missing 1TB SKU guard for OneDrive - false positives on E3/E5 |
| DISC-180A | MEDIUM | 180-E5VoiceShelfware: Missing meetings-organized guard (only checks calls) |

### Batch 5I (185, 190, 195, 200, 205)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-190A | **HIGH** | 190-Arbitrage: Missing tenant family gate |
| DISC-190B | **HIGH** | 190-Arbitrage: Missing 300-seat cap validation |
| DISC-190E | **HIGH** | 190-Arbitrage: Missing 5 additional arbitrage sub-scenarios |
| DISC-195A | **HIGH** | 195-FrankensteinSuite: Missing Business Premium path |
| DISC-195B | **HIGH** | 195-FrankensteinSuite: Missing tenant family gate |
| DISC-225A | **HIGH** | 225-IntuneShelfware: Checks suite SKUs instead of standalone only (not actionable) |

### Batch 5J (210-280)
| ID | Sev | Description |
|----|-----|-------------|
| DISC-255A | MEDIUM | 255-E3ToE1Downgrade: Includes SPE_E3 (M365 E3) which conflicts with separate M365 E3→BP path |
| DISC-265A | MEDIUM | 265-F3ToF1Downgrade: Missing storage gate and report existence guard |
| DISC-250A | MEDIUM | 250-AudioConfShelfware: Missing NOPSTNCONF variant handling |

---

## Phase 6: Output Pipeline

| ID | Sev | Description |
|----|-----|-------------|
| DISC-601 | **HIGH** | Extra 'CA Policies' column breaks downstream column contract |
| DISC-604 | **HIGH** | Missing userNoActRightsizeSave logic - NO ACTIVITY savings inflated |
| DISC-701 | **HIGH** | Total annual spend excludes unassigned pool waste - inflates optimization % |
| DISC-704 | **HIGH** | 28+ missing exec summary rows across all tiers |
| DISC-606 | MEDIUM | ServicePlanDetail CSV export function missing |
| DISC-703 | MEDIUM | Missing 6 Tier 2 exec summary line items |
| DISC-705 | MEDIUM | No Excel workbook generation (known gap) |
| DISC-706 | LOW | No text summary file for Word report |

---

## Phase 8: Orchestrator

| ID | Sev | Description |
|----|-----|-------------|
| DISC-803 | MEDIUM | TenantContext missing 'TenantFamily' key (needed by 190, 195, 080, 145) |
| DISC-804 | MEDIUM | TenantContext missing 'B2bGuestsCovered' key (false CA recs for B2B guests) |
| DISC-806 | MEDIUM | TenantContext potentially missing SkuData sub-keys (E3Suites, E5AddOns, etc.) |

---

## Phase 7: Supporting Files

| ID | Sev | Description |
|----|-----|-------------|
| DISC-SF-001 | **HIGH** | 7 supporting files deleted from root, only in Golden Image. Orchestrator line 301 will crash on Heatmap invocation. Files needed: M365-Heatmap.ps1, M365-SummaryXLS.ps1, M365-AssessmentDoc.ps1, M365SkuData.json, M365SkuPricing.csv, LOA_RulePack_M365.json, LOA-App-Registration-Setup.ps1 |

---

## Recommended Fix Priority

### P0 - Runtime Crashes / Data Loss (fix immediately)
1. Restore 7 supporting files from Golden Image to root
2. Fix `$ctx.HasArchiveMailbox` - add property to class or fix scenario reference
3. Fix Email App Usage parsing (True/Yes vs app-name strings)
4. Fix 020-SharedMailbox HOLD savings (must be $0, not full cost)
5. Fix `$ctx.CloudPcType` / `$ctx.CloudPcDaysSinceSignIn` property names
6. Fix Copilot API URI path
7. Fix Invoke-GraphWithRetry off-by-one

### P1 - Incorrect Recommendations (fix before production)
8. Fix HighPrivRoles set (add ~30 missing roles)
9. Fix 150-CloudPcUtilization (5 issues)
10. Fix 190-Arbitrage (tenant family + seat cap + missing sub-scenarios)
11. Fix 195-FrankensteinSuite (Business Premium path + tenant family)
12. Fix 120-ExoRightSizing (threshold + suite guard)
13. Fix 225-IntuneShelfware (standalone only, not suites)
14. Fix 175-PowerBIReview (add Premium Capacity path)
15. Fix OutputWriter extra column + savings override
16. Fix SummaryEngine missing rows + spend calculation

### P2 - Missing Context / Degraded Quality (fix for completeness)
17. Fix 080-FrontlinePipeline rescue path + compliance netting
18. Fix 130-LegacyServiceAccount + 205-ExchangeKiosk compliance notes
19. Fix 110-ComplianceGaps policy detail
20. Fix remaining property mismatches ($ctx.EmailActivity etc.)
21. Add TenantFamily + B2bGuestsCovered to TenantContext
22. Add missing exec summary rows
23. Add ServicePlanDetail CSV export
