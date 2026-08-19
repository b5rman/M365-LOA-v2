# Optimization Checks

164 Scenarios across 66 files + Compliance Cost Tracking

This is the full catalogue of checks the assessment runs, grouped by area. The README's
[What It Does](README.md#what-it-does) section carries the summary. Check 44b is a sub-case of
check 44 and is not counted separately, which is why the per-area counts sum to 164.

## Tier 0 — Unlicensed & Non-Human Accounts
| # | Check | Description |
|---|-------|-------------|
| 1 | **Shared mailbox (unlicensed)** | Shared mailbox under 50 GB — no license required |
| 2 | **Shared mailbox storage warning** | Unlicensed shared mailbox approaching 50 GB limit — will need a license if it exceeds the cap |
| 3 | **Room/Equipment mailbox** | No user license needed for room/equipment accounts |
| 4 | **Unlicensed user mailbox** | User mailbox with no license assigned — data will be purged after 30 days |
| 5 | **Inactive mailbox (free)** | Unlicensed mailbox on Litigation Hold — Microsoft auto-converts this to a free Inactive Mailbox that preserves all content |
| 6 | **Unlicensed data risk (OneDrive)** | Unlicensed user with OneDrive data — Microsoft will purge the data after 30 days without a license |
| 7 | **Unlicensed data risk (combined)** | Unlicensed user with mailbox and/or OneDrive data — Microsoft purges both after 30 days without a license |
| 8 | **MDO policy gap (unlicensed)** | Unlicensed mailbox in scope of Defender for Office 365 policies — needs a license for MDO coverage to apply |
| 9 | **Guest account waste** | External B2B guest user (#EXT#) holding a paid license — guests are covered by the 1:5 Entra ID member-to-guest ratio |
| 10 | **Guest user (free SKU)** | Guest user with a free license assigned — no financial impact, informational only |
| 11 | **Automation account (unlicensed)** | Unlicensed service/sync account (e.g. AD Connect, sync_*) — no license cost, consider converting to Workload Identity |
| 12 | **Dormant admin risk (unlicensed)** | Enabled unlicensed admin with no sign-in — security risk even without license cost |
| 13 | **PIM licensing check (unlicensed)** | Unlicensed user with Privileged Identity Management role assignments — requires Entra ID P2 license |
| 14 | **CA P1 licensing check (unlicensed, scoped)** | Unlicensed user targeted by a Conditional Access policy — requires Entra ID P1 license |
| 15 | **CA P1 licensing check (unlicensed, tenant-wide)** | Unlicensed user included in tenant-wide Conditional Access policies — requires Entra ID P1 license |

## Tier 1 — Quick Wins
| # | Check | Description |
|---|-------|-------------|
| 16 | **E5 Data Hoarder** | Disabled account on Litigation Hold with expensive suite — license is NOT needed for the hold |
| 17 | **Inactive Hold** | Disabled account on Litigation Hold with cheaper license — same safe removal applies |
| 18 | **Disabled account review** | Disabled account still licensed — cannot verify Litigation Hold status without Exchange Online connection; check manually before removing |
| 19 | **Disabled shared mailbox (MDO)** | Disabled shared mailbox protected by Defender for Office 365 policies — downgrade to Exchange Plan 2 or MDO add-on instead of full removal |
| 20 | **Disabled account licensed** | Sign-in is blocked and no Litigation Hold detected — remove license to stop billing |
| 21 | **Disabled account (free SKU)** | Disabled account with a free license — no financial impact but consider removing for tenant hygiene |
| 22 | **Shared mailbox on Litigation Hold** | Shared mailbox on Litigation Hold — license is NOT needed to maintain the hold, safe to remove |
| 23 | **Shared mailbox review** | Shared mailbox size is unknown (usage report missing) — cannot safely recommend removal without verifying size |
| 24 | **Shared mailbox over 50 GB** | Shared mailbox exceeds the free 50 GB limit — requires Exchange Online Plan 2 or a suite license to support the larger mailbox |
| 25 | **Shared mailbox (MDO coverage)** | Shared mailbox under 50 GB but protected by Defender for Office 365 policies — downgrade to Exchange Plan 2 or MDO add-on instead of full removal |
| 26 | **Shared mailbox waste** | Shared mailbox under 50 GB with a paid user license — shared mailboxes under 50 GB do not require a license |
| 27 | **Room/Equipment mailbox waste** | Room/equipment with full user license instead of a Teams Rooms SKU — only needs Teams Rooms license |
| 28 | **Non-human account waste** | Service accounts (svc-, app-, noreply@, etc.) holding expensive user licenses — consider Workload Identity or remove |
| 29 | **Dormant account** | User has not signed in within the configurable lookback window (default 30 days) — license is likely wasted |
| 30 | **No activity** | User signed in but has zero usage across all M365 workloads (Exchange, Teams, OneDrive, SharePoint) — license not being used |
| 31 | **Background sync only** | Zero interactive activity but OneDrive syncing in background — likely an abandoned device, not a real user |
| 32 | **Forwarding mailbox waste** | Dormant user whose mailbox only auto-forwards to an **external** address — a license is not needed just to forward (a free Mail Contact can replace it). Forwards to another recipient inside the tenant are surfaced for review only, not booked as savings |
| 33 | **Overlapping assignments** | Same license SKU assigned both directly and via group-based licensing — remove the direct assignment |
| 34 | **Duplicate suite coverage** | Standalone license already included in the user's suite — paying twice for the same capability |
| 35 | **Viral/exploratory cleanup** | Self-service free/trial licenses (Power BI Free, Teams Exploratory, etc.) alongside a paid suite — remove to clean up inventory |

## Tier 2 — Right-Sizing Opportunities
| # | Check | Description |
|---|-------|-------------|
| 36 | **Suite Inversion** | E3 plus two or more E5-included add-ons costs more than a full E5 license — upgrading to E5 saves money |
| 37 | **E3→E5 consolidation** | E3 with E5-included add-ons at similar cost to E5 — consolidating to E5 simplifies management (verify unused E5 features are acceptable) |
| 38 | **Bundle consolidation (E3)** | Office 365 E3 + EMS E3 + Windows E3 purchased separately — cheaper as a single M365 E3 bundle |
| 39 | **Bundle consolidation (E5)** | Office 365 E5 + EMS E5 + Windows E5 purchased separately — cheaper as a single M365 E5 bundle |
| 40 | **Teams unbundling** | Suite includes Teams but user has zero Teams activity — switch to the "without Teams" SKU variant to reduce cost |
| 41 | **Windows license waste** | Standalone Windows E3/E5 assigned but user has no Windows device activations — only uses Mac or mobile |
| 42 | **Seeded Visio overlap** | Visio Plan 1 assigned but E3/E5 suite already includes the Visio web app — Plan 1 is redundant |
| 43 | **Frontline candidate** | E3/E5 user who only uses web and mobile apps — eligible for much cheaper F3 Frontline license |
| 44 | **Frontline (high confidence)** | E3/E5 user with web/mobile only usage and zero desktop device activations — strong candidate for F3 downgrade |
| 44b | **Frontline CPC guard** | Web/mobile only but has Cloud PC Enterprise license — recommends E3 instead of F3 to maintain CPC prerequisites (Intune, Entra P1, Windows Enterprise E3) |
| 45 | **Frontline blocked (archive)** | Web/mobile only usage but mailbox has an archive — F3 does not support archive mailboxes |
| 46 | **Frontline rescue** | Archive blocks F3 downgrade — E1 or Business Basic supports archive and costs less than E3/E5 (Business Basic only offered on tenants under the 300-seat Business cap; E1 otherwise) |
| 47 | **Frontline blocked (multi-PC)** | Web/mobile only usage but Office is activated on 2+ PCs — F3 limits desktop apps to shared/VDI devices only |
| 48 | **Frontline review** | E3/E5 user may qualify for F3 but app platform usage data is unavailable — manual review needed |
| 49 | **F3→F1 micro-downgrade** | F3 user whose only activity is Teams on mobile/web — F1 provides Teams access at approximately half the cost |
| 50 | **Frontline add-on bloat** | F1/F3 base license + multiple add-ons costs more than Business Premium or E3 — consolidate to a single suite (Business Premium consolidation only offered on tenants under the 300-seat Business cap) |
| 51 | **Frontline compliance breach** | F1/F3 user with desktop Office app activations (Windows/Mac) — F-series does NOT include desktop apps, this is a licensing compliance violation flagged in Microsoft audits |
| 52 | **Business Basic candidate** | Business Standard user who only uses web/mobile apps — downgrade to Business Basic |
| 53 | **Business Basic review** | Business Standard user may qualify for Basic but app usage data is unavailable — manual review needed |
| 54 | **E1→Business Basic arbitrage** | Office 365 E1 user on a tenant under 300 seats — Business Basic offers the same features at a lower price |
| 55 | **O365 E3→E1 downgrade** | Office 365 E3 user with no desktop app usage and mailbox under 50 GB — Office 365 E1 provides sufficient capability |
| 56 | **E3→Business Premium** | M365 E3 user on a tenant under 300 seats with a mailbox within Business Premium's 100 GB capacity (raised from 50 GB by Microsoft's July 2026 Business packaging update, rolling out over summer 2026) — Business Premium is cheaper and includes security features |
| 57 | **Business Premium inversion** | Business Standard + security/compliance add-ons costs more than Business Premium — upgrade saves money and adds Intune + Entra P1 |
| 58 | **Business Premium security review** | Business Premium already includes Defender for Business — verify the additional Defender Suite add-on is justified |
| 59 | **E5 Voice waste** | M365 E5 user with zero Teams calls and meetings — swap to E5 without Audio Conferencing to save on telephony cost |
| 60 | **Apps Enterprise→Business** | M365 Apps for Enterprise on a tenant under 300 seats — the identical Apps for Business SKU is cheaper |
| 61 | **Standalone desktop app waste** | M365 Apps for Enterprise/Business assigned but user never uses desktop Office — only web/mobile access detected (names Business Basic as a downgrade option only on tenants under the 300-seat Business cap) |
| 62 | **A la carte waste (Kiosk)** | Exchange Kiosk + M365 Apps purchased separately costs more than a single Business Standard license |
| 63 | **A la carte waste (Plan 1)** | Exchange Plan 1 + M365 Apps purchased separately costs more than a single Business Standard license |
| 64 | **Bundle inefficiency** | Business Basic + Apps for Business purchased separately costs more than a single Business Standard license |
| 65 | **EXO Plan 2 downgrade** | Mailbox under 50 GB on Exchange Plan 2 — Exchange Plan 1 is cheaper and provides up to 50 GB |
| 66 | **EXO Plan 2 review** | Exchange Plan 2 assigned but usage data is unavailable — manual review needed before downgrading |
| 67 | **EXO Plan 1→Kiosk** | Standalone Exchange Plan 1 but web-only access and <2 GB mailbox — Kiosk is 75% cheaper. Includes compliance note when user is covered by CA/MDO policies |
| 68 | **OneDrive Plan 2→Plan 1** | Standalone OneDrive Plan 2 (unlimited storage) assigned but user stores less than 900 GB — Plan 1 with 1 TB cap is sufficient |
| 69 | **Entra P2→P1 downgrade** | Standalone Entra ID P2 assigned to non-admin who does not use PIM or risk-based Conditional Access — Entra ID P1 is sufficient |
| 70 | **Over-licensed archive** | Exchange Online Archiving add-on on a small mailbox — archive is underused and cheaper options exist |
| 71 | **Redundant archive** | Exchange Plan 2 + standalone Exchange Online Archiving — Plan 2 already includes archiving natively |
| 72 | **Teams Phone right-sizing** | Shared mailbox or room account with full Teams Phone Standard — switch to cheaper Teams Shared Devices license |
| 73 | **PBI PPU add-on waste** | Full Power BI Premium Per User license assigned but user already gets Pro from their suite — switch to the cheaper PPU add-on |

## Activity & Behavioral Analysis
| # | Check | Description |
|---|-------|-------------|
| 74 | **Shelfware (Teams Premium)** | Teams Premium assigned but user organized fewer than 3 meetings — not getting value from the add-on |
| 75 | **Shelfware (Visio/Project)** | Visio or Project desktop license assigned but zero product activation detected — user never opened the app |
| 76 | **Premium add-on waste** | Visio or Project desktop license assigned but user only activates on web/mobile — downgrade to cheaper web plan |
| 77 | **Shelfware review (web-only)** | Expensive license assigned but only web access detected and no desktop telemetry available — manual review needed |
| 78 | **Shelfware (generic)** | Expensive standalone license with zero app activity in the reporting period — consider reclaiming |
| 79 | **Teams Phone without calling plan** | Teams Phone System assigned but no Microsoft Calling Plan or Operator Connect configured — user cannot make external calls |
| 80 | **Calling plan shelfware** | Paid PSTN Calling Plan assigned but user made zero Teams calls in the reporting period — remove the calling plan |
| 81 | **Legacy service account** | Account only uses legacy protocols (POP3/IMAP4/SMTP) but holds a premium suite license — does not need a full license; stands down when a sign-in-based assessment (Never Signed In, Dormant) or a disabled-account/shared-mailbox route already covers the account |
| 82 | **Copilot prerequisite missing** | Microsoft 365 Copilot assigned but user lacks the required base license (E3/E5/Business Standard/Premium) — Copilot will not function |
| 83 | **Copilot reclaim (no activity)** | Copilot assigned but zero Copilot usage and zero M365 workload activity — strong candidate for immediate reclaim |
| 84 | **Copilot watchlist** | Copilot assigned with zero Copilot usage but user actively uses M365 workloads — monitor adoption before reclaiming |
| 85 | **Copilot reclaim (not in report)** | Copilot assigned but user does not appear in Copilot usage report and has no M365 activity — reclaim |
| 86 | **Copilot watchlist (not in report)** | Copilot assigned, user not in Copilot usage report but actively uses M365 workloads — monitor adoption |
| 87 | **Copilot reclaim (report unavailable)** | Copilot assigned, usage report unavailable, and user has no M365 workload activity — reclaim |
| 88 | **Copilot active** | Copilot assigned and actively used across M365 apps — no action needed |
| 89 | **Security Copilot** | Microsoft Security Copilot assigned — verify the security operations team is actively using it |
| 90 | **Copilot Studio (inactive)** | Copilot Studio license assigned but user has never signed in — verify if the license is still needed |
| 91 | **Copilot Studio (active)** | Copilot Studio license assigned to active user — admin/developer tool, no action needed |
| 92 | **AI add-on overlap** | User has both Teams Premium and Copilot but organizes no meetings — Teams Premium is redundant, remove it |
| 93 | **AI overlap review** | User has both Teams Premium and Copilot and actively organizes meetings — verify if webinar/town hall features justify keeping both |
| 94 | **Power BI Pro with Premium Capacity** | Power BI Pro assigned but tenant has Premium Capacity — users only consuming reports can use Free tier instead |
| 95 | **Power BI Pro + PPU overlap** | User has both Power BI Pro and Power BI Premium Per User — Pro is redundant and can be removed |
| 96 | **Expensive cold storage** | Zero M365 activity but user has a large mailbox (>10 GB) or OneDrive (>50 GB) — paying for storage only, consider archiving |
| 97 | **Forwarding mailbox review** | User has low email activity but mailbox auto-forwards to another address — verify if the mailbox is still needed |
| 98 | **Intune shelfware** | Standalone Intune or EMS license assigned but user has zero enrolled devices in Intune — device management entirely unused |
| 99 | **MDM/MAM waste** | Standalone Intune or EMS license assigned but user only accesses M365 via web browser — no devices to manage |
| 100 | **Heavy external sharer** | More than 50% of user's content is shared externally — review Data Loss Prevention (DLP) policies |

## Security & Compliance Coverage
| # | Check | Description |
|---|-------|-------------|
| 101 | **Security gap (Business)** | Business SKU user without endpoint or email threat protection — no Defender for Endpoint or Defender for Office 365 |
| 102 | **Defender Suite upsell** | User has partial Microsoft Defender coverage — specific missing components identified (MDO, MDE, MDI, MDCA, or XDR) |
| 103 | **Defender Suite upsell (E3)** | E3 user with partial Defender coverage — full Defender for E3 bundle available as upgrade path |
| 104 | **Purview upsell (full Defender)** | User has full Defender stack but no Microsoft Purview compliance coverage — DLP and information protection gap |
| 105 | **Purview upsell (no coverage)** | User has no compliance coverage — no DLP for email, Teams, or endpoints detected |
| 106 | **Purview upsell (E3)** | E3 user with Defender coverage but no Purview — compliance gap identified |
| 107 | **High risk sharing** | Heavy external sharing activity without DLP or compliance controls in place — data exfiltration risk |
| 108 | **Entra Suite overlap** | User has both Entra ID P2 and Entra ID Governance separately — paying for overlapping capabilities |
| 109 | **Bundle consolidation (Entra)** | Entra ID P2 + Governance purchased separately — cheaper as a single Entra Suite license |
| 110 | **Entra Suite review** | Entra Suite assigned alongside E3/E5 — verify bundled Entra P1/P2 features don't already cover the need |
| 111 | **Intune Suite waste** | Intune Suite add-on on M365 E3/E5 user — Intune Plan 2, Remote Help, and Advanced Analytics are included in M365 E3/E5 (and EPM, Cloud PKI, and Enterprise App Management in E5) per Microsoft's summer 2026 packaging update |

## Administrative & Compliance
| # | Check | Description |
|---|-------|-------------|
| 112 | **Admin license review** | Admin account holding a full productivity suite (E3/E5) — admins should use a security-focused SKU only |
| 113 | **PIM licensing check (licensed)** | Admin uses Privileged Identity Management but does not have an Entra ID P2 license — required for PIM; P2 is a superset of P1 and also covers CA requirements |
| 114 | **Risk-based CA licensing check** | User is in scope of a risk-based Conditional Access policy — requires Entra ID P2 for risk detection to function |
| 115 | **CA P1 licensing check (scoped)** | User is targeted by a Conditional Access policy but does not have Entra ID P1 — required for CA enforcement |
| 116 | **CA P1 licensing check (tenant-wide)** | User is included in tenant-wide Conditional Access policies but does not have Entra ID P1 |
| 117 | **MDO policy licensing check** | Mailbox is in scope of Defender for Office 365 Safe Links/Attachments/Anti-Phishing rules but lacks the MDO entitlement |
| 118 | **Licensing error** | Group-based license assignment has failed (e.g. CountViolation, MutuallyExclusive) — user may not have expected licenses |
| 119 | **Duplicate review** | License appears redundant with an assigned suite but could not be fully confirmed — manual review recommended |
| 120 | **Duplicate coverage** | Standalone license is fully covered by the user's suite — remove the standalone to stop double-paying |
| 121 | **Trial license expiry** | Trial subscription approaching expiry — convert to paid or remove before it expires |
| 122 | **License capacity queue** | User is in queue waiting for a license seat — purchase additional seats or free up existing assignments |

## Dormancy & Automation Detection
| # | Check | Description |
|---|-------|-------------|
| 123 | **Dormant account** | User has not signed in interactively for more than the configured threshold (default 30 days) — license may be wasted |
| 124 | **Automation account (dormant admin)** | Admin has no interactive sign-in but has recent non-interactive (API/service) sign-in — this is a service/automation account, not truly dormant. Where the profiled non-interactive sign-in log confirms an automation signature (steady traffic, narrow app set, no device ID on the observed sign-ins), the assessment carries the observed sign-in profile as evidence — unless the account also recorded a real Teams call, private chat, or organized meeting in the configured usage-report window, in which case that direct human-interaction evidence takes precedence and the finding falls through to Stale Sign-In instead |
| 125 | **Automation account (non-admin)** | Non-admin user has no interactive sign-in but has recent non-interactive sign-in — likely a service or automation account. A profiled automation signature from the non-interactive sign-in log is quoted as direct evidence when available; a user-device signature (device-bound or app-diverse) suppresses this finding in favor of Dormant instead, and so does a real recorded Teams call, private chat, or organized meeting — direct evidence of live human interaction an automation account would not produce |
| 126 | **Automation account (UPN/role pattern)** | Account identified as infrastructure/sync by Directory Sync role or UPN pattern (sync_*, adsync*, svc_*, service_*) — consider converting to Workload Identity |
| 127 | **Dormant admin risk** | Admin account with no sign-in at all (interactive or non-interactive) — security risk and potential license waste |
| 128 | **Automation account (never signed in)** | Service account pattern detected (Directory Sync role or UPN) with no sign-in on record — verify if the license is still needed. A profiled automation signature from the non-interactive sign-in log outranks this naming-pattern heuristic and fires the finding directly; a user-device signature overrides the pattern match and suppresses it |
| 129 | **Never signed in** | Licensed user has never signed in — license may have been assigned but never used |
| 130 | **Forwarding mailbox waste (dormant)** | Dormant or never-signed-in user whose mailbox only auto-forwards to an **external** address — license not needed to forward externally (replaceable by a Mail Contact); an internal forward is surfaced for review only, not counted as recoverable |
| 131 | **Forwarding mailbox review** | User has low email activity and mailbox auto-forwards — verify if the forwarding mailbox is still needed |

## Usage Observations (standalone licenses only)
| # | Check | Description |
|---|-------|-------------|
| 132 | **No desktop apps** | User on standalone license only uses web/mobile apps — no desktop Office installations detected |
| 133 | **Mobile apps only** | User on standalone license only accesses M365 from mobile devices — potential Frontline (F-license) candidate |
| 134 | **No M365 app activity** | User on standalone license has zero desktop, web, and mobile app activity in the reporting period |
| 135 | **No Outlook desktop** | User has Exchange entitlement but only uses Outlook on the web or mobile — no Outlook desktop client detected |
| 136 | **Teams web-only** | User accesses Teams only via web browser, no desktop client — potential Frontline candidate |
| 137 | **Low Exchange usage** | User has Exchange entitlement but email send/receive volume is below the configured low threshold |
| 138 | **Low Teams usage** | User has Teams entitlement but chat/call/meeting activity is below the configured low threshold |
| 139 | **Low OneDrive usage** | User has OneDrive entitlement but file activity is below the configured low threshold |

## Operational Review
| # | Check | Description |
|---|-------|-------------|
| 140 | **Mailbox storage warning (Plan 1)** | Mailbox approaching the 50 GB Exchange Plan 1 limit — mail flow will stop when the quota is reached |
| 141 | **Mailbox storage warning (Plan 2)** | Mailbox approaching the 100 GB Exchange Plan 2 limit — upgrade or archive needed before quota is hit |
| 142 | **Mailbox storage warning (Kiosk)** | Exchange Kiosk mailbox approaching its 2 GB limit — mail flow will stop at cap |
| 143 | **OneDrive storage warning** | OneDrive approaching the 1 TB storage limit on Business/E1 plans — file sync will stop at cap |
| 144 | **Data gap** | License SKU not recognized in the reference data — update M365SkuData.json to include this SKU for accurate analysis |

## Cloud PC Optimization
| # | Check | Description |
|---|-------|-------------|
| 145 | **Dormant Cloud PC** | Windows 365 Cloud PC provisioned but 0 hours connected in 90 days — license waste |
| 146 | **Cloud PC review** | Windows 365 Cloud PC with less than 10 hours connected in 90 days — low usage, review need |

## Tenant-Level Optimization
| # | Check | Description |
|---|-------|-------------|
| 147 | **Unassigned license pool waste** | Purchased license seats sitting unassigned in tenant inventory — costing more than €500/year and over 5% of the pool |
| 148 | **Teams Rooms Basic vs Pro** | Paying for Teams Rooms Pro licenses when the tenant has 25 or fewer rooms — qualifies for the free Teams Rooms Basic tier |
| 149 | **Device-managed account classification** | User account holds only device-class SKUs (INTUNE_A_D, MDATP_XPLAT) and no productivity entitlement — categorized as a kiosk/shared terminal so it does not get falsely flagged as a dormant human or charged for P1/MDO P1 add-ons. Carries CA/MDO scope guidance when applicable |
| 150 | **Stale Intune per-device license** | INTUNE_A_D-licensed user where ALL enrolled devices have not synced in 90+ days — likely retired hardware, license is paying for a dead device |
| 151 | **Never-synced Intune per-device license** | INTUNE_A_D-licensed user where ALL enrolled devices were provisioned but have never synced (lastSync == enrolledDateTime) — typically a failed provisioning or undelivered device |

## Newly Catalogued Checks (2026-07 engagement)

These scenarios existed in earlier releases but were never added to this table; catalogued
here alongside the three genuinely new scenarios (256, 091 and 273 from the July engagement).

| # | Check | Description |
|---|-------|-------------|
| 152 | **Teams standalone shelfware** | Standalone Microsoft Teams license with zero Teams activity — if the bundled Exchange Online Kiosk mailbox, Office for the Web, and OneDrive are also unused, the license may be reclaimed; if any of those are active, a review is suggested instead of full removal |
| 153 | **Exchange-only downgrade** | Suite user (E1/E3/E5/Business Basic/Standard/Premium) whose only measured activity is email — a standalone Exchange Online plan may be sufficient; nets out any Conditional Access or Defender for Office 365 cost the suite genuinely bundles and the user is covered by |
| 154 | **Duplicate person review** | Licensed account's display name matches another licensed account in the tenant (rehire, name change, or a leftover account from a role transition) — informational, verify before consolidating |
| 155 | **Standalone Exchange shelfware** | Standalone Exchange Online Plan 1/2 (not part of a suite) with zero email activity — strong candidate for reclaim, or conversion to a free shared mailbox if the address is still needed |
| 156 | **Standalone Apps review** | Standalone Microsoft 365 Apps license used only via web or mobile, no desktop activations detected — a downgrade to F3/O365 E1 (Enterprise tenants) or Business Basic/F3 (SMB tenants) may be worth exploring |
| 157 | **A la carte consolidation (Business)** | Exchange Kiosk or Exchange Plan 1 purchased separately alongside a standalone Apps license costs more combined than a single M365 Business Standard license — consolidating also upgrades the mailbox and adds Teams + 1 TB OneDrive |
| 158 | **SharePoint underutilization** | E3/E5 user with SharePoint Plan 2 entitlement but zero SharePoint activity — may support a broader right-sizing review if collaboration features aren't part of this user's workflow |
| 159 | **Audio Conferencing shelfware** | E5 user with zero PSTN dial-in or Teams calling activity — the no-Audio-Conferencing E5 variant may be cheaper where one exists, otherwise informational |
| 160 | **OneDrive Kiosk storage warning** | Frontline (F1/F3) user approaching or over the 2 GB OneDrive Kiosk ceiling — sync will stop at the cap; a plan that includes OneDrive Plan 1 (1 TB) may be worth considering |
| 161 | **Compliance coverage review** | User has Defender for Endpoint/Office 365 protection but no Microsoft Purview compliance capabilities (DLP, Information Protection, eDiscovery Premium, Insider Risk) — review whether add-ons are warranted for this user's data handling |
| 162 | **Intune enrollment without license** | User has Intune-enrolled devices but no license entitling Intune management — a licensing compliance gap; may already be covered by unassigned Intune device licenses in the tenant pool, worth verifying before purchasing |

## PSTN Calling-Plan Optimization

| # | Check | Description |
|---|-------|-------------|
| 163 | **PSTN calling-plan right-size** | Holder of the combined Domestic + International Calling Plan (MCOPSTN2) who placed PSTN calls but zero international calls over the reporting window — a downgrade to the Domestic-only Calling Plan (MCOPSTN1) may be worth reviewing. Uses the authoritative `getPstnCalls` call log; partitions cleanly with the calling-plan shelfware check (zero PSTN calls → remove, domestic-only → downgrade, any international → neither) and degrades gracefully when the `CallRecords.Read.All` permission is absent; withholds the downgrade rather than reading a paging-truncated log's zero international calls as confirmed domestic-only |

## Non-Human Account Add-Ons

| # | Check | Description |
|---|-------|-------------|
| 164 | **Interactive add-on on a non-human account** | Shared mailbox, room, or equipment account holding a user-interactive add-on (Copilot, Visio, Power BI Pro/Premium-Per-User, or Project) that such an account can never launch — a near-certain clean reclaim of the full add-on cost. Complements the non-human premium-suite check (which is suite-only) and claims the add-on first (Priority 26) so the workload right-sizers defer to it and a single add-on SKU is never double-counted; defers in turn to any prior removal/hold claim or premium-suite downgrade so the base license and its add-on are never claimed twice |
