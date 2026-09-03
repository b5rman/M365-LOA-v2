# Optimization Checks

165 checks across 70 scenario files (including two tenant-level findings), plus compliance cost tracking

This is the full catalogue of checks the assessment runs, grouped by area: one row per distinct
finding a customer can see on an assessment card. The README's [What It Does](README.md#what-it-does)
section carries the per-area summary. Re-verified row by row against the scenario code on 2026-08-19.

## Tier 0 — Unlicensed & Non-Human Accounts
| # | Check | Description |
|---|-------|-------------|
| 1 | **Room/Equipment mailbox** | Booking-only room or equipment account with no user license — the audit answers whether a Teams Rooms Basic/Pro license is needed from the account's own sign-in record: a blocked sign-in, or no sign-in on record for an account created after Entra began tracking both sign-in channels (May 2020), confirms none is needed; an older or unknown-age account with no record is flagged for review instead; a sign-in on record means the device behind it must be identified (Intune enrolment corroborates); and an uncollected sign-in report is reported as unmeasured |
| 2 | **Unlicensed user mailbox** | User mailbox with no license assigned — mailbox data is permanently deleted 30 days after license removal; back up, convert to a shared mailbox (under 50 GB) or re-license |
| 3 | **Inactive mailbox on hold** | Unlicensed mailbox still on Litigation Hold while the account exists — not yet a free Inactive Mailbox; deleting the account while the hold remains converts it at no license cost |
| 4 | **Unlicensed OneDrive data** | Unlicensed user with OneDrive data — read-only after 60 days, archived at 93 days, deleted only if archive retention billing is never enabled |
| 5 | **Unlicensed data risk (combined)** | Unlicensed user with mailbox and OneDrive data — the mailbox is deleted 30 days after license removal; OneDrive follows the separate 60/93-day timeline |
| 6 | **Guest account with paid license** | External B2B guest user holding a paid license — guests are covered by the tenant's Entra ID member-to-guest entitlement for most needs; the paid license may be reclaimable, netted against any real dependency; a dependency check the run could not measure (mailbox, Conditional Access or Defender for Office 365) is named as unmeasured instead of read as clear |
| 7 | **Guest user (free SKU)** | Guest user with only a free license assigned — no financial impact, review whether the assignment is intentional |
| 8 | **Premium suite on a non-human account** | Shared mailbox, room or equipment account holding a premium user suite (E3/E5/Business Premium) — Exchange Online Plan 2 may be sufficient; the figure assumes the whole account is right-sized |
| 9 | **Interactive add-on on a non-human account** | Shared mailbox, room or equipment account holding a user-interactive add-on (Copilot, Visio or Project) it can never launch — a near-certain reclaim of the add-on; a co-held Power BI Pro/Premium Per User is flagged separately at lower confidence, since it can reflect a service account's dataset refresh |
| 10 | **Device-managed account** | Account holding only device-class licenses (per-device Intune, Defender for Endpoint) and no productivity entitlement — categorised as a kiosk/shared terminal so it is not flagged for user-license upsells; reviewed for policy scope instead |

## Tier 1 — Quick Wins
| # | Check | Description |
|---|-------|-------------|
| 11 | **Disabled account on hold (expensive suite)** | Disabled account on Litigation Hold still carrying an expensive suite — removing the license alone is not safe; deleting the account while the hold is active can convert the mailbox to a free Inactive Mailbox |
| 12 | **Disabled account on hold (other license)** | Disabled account on Litigation Hold with a cheaper or F-series license — removing the license alone is not safe; confirm a hold-capable entitlement exists before relying on Inactive Mailbox conversion |
| 13 | **Disabled account review** | Disabled account still licensed, Exchange Online data not available — hold status could not be checked; review whether active holds exist before removing the license |
| 14 | **Disabled shared mailbox (MDO)** | Disabled shared mailbox protected by Defender for Office 365 policies — a standalone Defender for Office 365 P1 add-on may keep that protection instead of full removal |
| 15 | **Disabled shared mailbox (archive)** | Disabled account converted to a shared mailbox with an active in-place archive — removing the license disables the archive; Exchange Online Plan 2, or Plan 1 plus Archiving, keeps it available |
| 16 | **Disabled account licensed** | Sign-in is blocked and no Litigation Hold is detected — the license may be removed to stop billing |
| 17 | **Disabled account (free SKU)** | Disabled account with only a free license — no financial impact, consider removing for tenant hygiene |
| 18 | **Shared mailbox on Litigation Hold** | Shared mailbox on Litigation Hold — the license is required to maintain the hold and cannot be removed while the hold is active |
| 19 | **Shared mailbox review** | Shared mailbox size is unknown (usage report missing) — removal cannot be safely proposed without verifying size and hold status |
| 20 | **Shared mailbox over 50 GB** | Shared mailbox above the free 50 GB limit — requires Exchange Online Plan 2 or a suite license; the license is retained |
| 21 | **Shared mailbox with active archive** | Shared mailbox under 50 GB with an active in-place archive — removing the license disables the archive; Exchange Online Plan 2, or Plan 1 plus the Archiving add-on, is needed to keep it |
| 22 | **Shared mailbox (MDO coverage)** | Shared mailbox under 50 GB but protected by Defender for Office 365 policies — a standalone Defender for Office 365 P1 add-on may keep that protection instead of full removal |
| 23 | **Shared mailbox waste** | Shared mailbox under 50 GB with a paid user license and no hold, archive or MDO dependency — shared mailboxes under 50 GB do not require a license |
| 24 | **Room/Equipment mailbox waste** | Room or equipment account carrying non-room licenses alongside (or instead of) a Teams Rooms license — the non-room licenses may be candidates for removal, with the same measured sign-in determination as check 1 stating whether a Teams Rooms license is needed instead; an Exchange Online Plan 2 justified by a litigation hold or auto-expanding archive is excluded from the removal candidates and the figure (the check stands down entirely when it was the only non-room license), with the exclusion disclosed and the retention question flagged |
| 25 | **Dormant account** | User has not signed in interactively within the configurable window (default 30 days) — the license is likely wasted; automation and admin accounts are routed to their own checks |
| 26 | **No activity** | User signed in but shows zero usage across all M365 workloads (Exchange, Teams, OneDrive, SharePoint) — a cheaper plan or removal may apply where the account holds a suite to replace; a stack of add-ons alone is reviewed rather than reclaimed, since products such as Project and Visio publish no per-user usage report |
| 27 | **Background sync only** | Zero interactive activity but OneDrive syncing in the background — likely an abandoned powered-on device, not a real user; a sign-in within the last 30 days turns this into a review that claims no saving, and a seat holding a Cloud PC license is assessed under the Cloud PC utilization checks instead |
| 28 | **Forwarding mailbox waste (external)** | Dormant or never-signed-in user whose mailbox only auto-forwards to an external address — a license is not needed just to forward (a free Mail Contact can replace it); an internal forward stays a review item |
| 29 | **Overlapping assignments** | Same license assigned both directly and via group-based licensing — no cost impact, removing the direct assignment simplifies administration |
| 30 | **Duplicate suite coverage** | Standalone license already included in the user's suite — paying twice for the same capability; the standalone is a removal candidate |
| 31 | **Viral/exploratory cleanup** | Self-service free/trial licenses (Teams Exploratory, Power Apps/Automate viral plans, Teams Free) alongside a paid suite — removing them avoids provisioning conflicts |
| 32 | **Teams standalone shelfware** | Standalone Microsoft Teams license with zero Teams activity — if the bundled Exchange Online Kiosk mailbox, Office for the Web and OneDrive are also unused the license may be reclaimed; otherwise a review item |
| 33 | **Standalone Exchange shelfware** | Standalone Exchange Online Plan 1/2 (not part of a suite) with zero email activity, reads included — a reclaim candidate, or conversion to a free shared mailbox when the address is still needed and size allows |

## Tier 2 — Right-Sizing Opportunities
| # | Check | Description |
|---|-------|-------------|
| 34 | **Suite inversion** | E3 plus one or more E5-included add-ons costs more than a full E5 license — upgrading to E5 may reduce cost |
| 35 | **E3→E5 consolidation** | E3 with E5-included add-ons at similar cost to E5 — consolidating to E5 may simplify management (verify unused E5 features are acceptable) |
| 36 | **Bundle consolidation (E3)** | Office 365 E3 + EMS E3 + Windows E3 purchased separately — cheaper as a single M365 E3 bundle |
| 37 | **Bundle consolidation (E5)** | Office 365 E5 + EMS E5 + Windows E5 purchased separately — cheaper as a single M365 E5 bundle |
| 38 | **Teams unbundling** | Suite includes Teams but the user shows zero Teams activity on any client — the "without Teams" variant of the suite may reduce cost |
| 39 | **Windows license waste** | Standalone Windows E3/E5 assigned but no Windows device activations (Mac or mobile only) — the Windows license may be reclaimable, subject to Cloud PC dependencies; a holder whose Cloud PCs are all Windows 365 Business (which carries no licensing prerequisite) is assessed as a reclaim candidate at the license's catalogue price, while Enterprise, Frontline, or mixed Cloud PC stacks stay under review |
| 40 | **Seeded Visio overlap** | Visio Plan 1 assigned but the E3/E5 suite already includes the Visio web app — Plan 1 may be redundant (actual Visio usage is not measured) |
| 41 | **Frontline candidate** | E3/E5 user who only uses web and mobile apps, no desktop activations — a candidate for the much cheaper F3 Frontline license at Medium confidence |
| 42 | **Frontline (Cloud PC holder)** | Web/mobile only but holds a Cloud PC Enterprise license — E3 is proposed instead of F3 to avoid F3's 2 GB storage cap and eligibility limits a Cloud PC user is likely to exceed |
| 43 | **Frontline blocked (archive)** | Web/mobile only usage but the mailbox has an archive — F3 does not support archive mailboxes |
| 44 | **Frontline rescue** | Archive blocks F3 — E1 or Business Basic supports the archive and costs less than E3/E5 (Business Basic only on tenants under the 300-seat Business cap) |
| 45 | **Frontline blocked (multi-PC)** | Web/mobile only usage but Office is activated on 2+ PCs — F3 includes no desktop Office apps, so downgrading would deactivate Office on those devices |
| 46 | **Frontline review** | E3/E5 user may qualify for F3 but the device activations report was unavailable — confidence demoted to Review, manual check needed |
| 47 | **Frontline downgrade (E1/Business Basic)** | Office 365 E1 or Business Basic user who only uses web and mobile apps — F3 (or F1 when there is no email, OneDrive or SharePoint use) may be sufficient; archive, hold, storage and price-inversion cases stay visible as review items |
| 48 | **F3→F1 micro-downgrade** | F3 user whose only activity is Teams on mobile/web — F1 provides Teams access at a significantly lower cost; a confirmed litigation hold blocks the swap outright until released, so no saving is booked there and the figure is shown for comparison only, while a provisioned archive, stored mailbox content or an unverified Exchange sweep keeps the case visible as a review item, since F1 removes the mailbox entitlement |
| 49 | **Frontline add-on bloat** | F1/F3 base license + multiple add-ons costs more than Business Premium or E3 — consolidating to a single suite may be cheaper (Business Premium only on tenants under the 300-seat Business cap) |
| 50 | **Frontline compliance breach** | F1/F3 user with desktop Office app activations (Windows/Mac) and no co-held desktop-entitling license — F-series licenses do not include desktop apps; a licensing compliance violation that Microsoft audits flag |
| 51 | **Business Basic candidate** | Business Standard user who only uses web/mobile apps — Business Basic may be sufficient |
| 52 | **Business Basic review** | Business Standard user may qualify for Basic but app usage data is unavailable — manual review needed |
| 53 | **E1→Business Basic arbitrage** | Office 365 E1 user on a tenant under the 300-seat Business cap — Business Basic offers the same features at a lower price |
| 54 | **E3→E1 downgrade** | Office 365 E3 or Microsoft 365 E3 user with no desktop app usage and a mailbox under 50 GB — Office 365 E1 provides sufficient capability; Conditional Access and Defender dependencies are netted out or named |
| 55 | **E3→Business Premium** | M365 E3 user with desktop Office or Teams app usage on a tenant under the 300-seat Business cap and a mailbox within Business Premium's 100 GB capacity — Business Premium is cheaper and keeps desktop apps and security features |
| 56 | **Business Premium inversion** | Business Standard + security/compliance add-ons costs more than Business Premium — upgrading may save money and adds Intune + Entra ID P1 |
| 57 | **Business Premium security waste** | Business Premium with no managed devices and no scoped Conditional Access — Business Standard may be sufficient, reported only where a saving survives the cost of replacing any Conditional Access or Defender for Office 365 coverage the downgrade would strip (or where that coverage could not be measured); a seat whose replacement cost consumes the whole difference is treated as correctly licensed and reports nothing; co-held add-ons are reviewed separately |
| 58 | **Business Premium + Defender Suite** | Business Premium user also holding the Defender Suite for Business add-on — Business Premium already includes Defender for Business and Defender for Office 365 P1 natively, so the add-on may be removable |
| 59 | **Business Purview waste** | Business Premium user holding the Purview Suite for Business add-on with no DLP, labels or retention configured tenant-wide — may be a reclaim candidate; treated as review when deployment could not be fully measured |
| 60 | **E5 Voice waste** | M365 E5 user with no confirmed PSTN or Audio Conferencing usage — the No-PSTN E5 variant may be worth considering to save on conferencing cost |
| 61 | **Audio Conferencing shelfware** | E5 user with zero Audio Conferencing dial-in in the PSTN call log (phone calls alone do not count) — the no-Audio-Conferencing E5 variant may be cheaper where one exists, otherwise informational |
| 62 | **Apps Enterprise→Business** | M365 Apps for Enterprise on a tenant with spare Business-tier seats — Apps for Business is cheaper but drops Shared Computer Activation |
| 63 | **Standalone Apps review** | Standalone Microsoft 365 Apps license used only via web or mobile, no desktop app usage detected — a downgrade to F3/Office 365 E1 (Enterprise tenants) or Business Basic/F3 (tenants with spare Business-tier capacity) may be worth exploring |
| 64 | **A la carte waste (Kiosk)** | Exchange Kiosk + M365 Apps purchased separately costs more than a single Business Standard license — consolidating may be cheaper |
| 65 | **A la carte waste (Plan 1)** | Exchange Plan 1 + M365 Apps purchased separately costs more than a single Business Standard license — consolidating may be cheaper |
| 66 | **Bundle inefficiency** | Business Basic + Apps for Business purchased separately costs more than a single Business Standard license — consolidating may be cheaper |
| 67 | **Exchange-only downgrade** | Suite user (E1/E3/E5/Business Basic/Standard/Premium) whose only measured activity is email — a standalone Exchange Online plan may be sufficient; Conditional Access, Defender and Cloud PC dependencies are netted out or block the downgrade |
| 68 | **EXO Plan 2 downgrade** | Mailbox under 45 GB on Exchange Plan 2 with no archive or hold — Exchange Plan 1 is cheaper and provides up to 50 GB |
| 69 | **EXO Plan 2 review** | Exchange Plan 2 assigned but usage data is unavailable — manual review needed before downgrading |
| 70 | **EXO Plan 1→Kiosk** | Standalone Exchange Plan 1 with web-only access and a mailbox under 2 GB — Exchange Kiosk is the lower-priced plan; includes a compliance note when the user is covered by CA/MDO policies |
| 71 | **Entra P2→P1 downgrade** | Standalone Entra ID P2 on a non-admin who does not use PIM or risk-based Conditional Access — Entra ID P1 may be sufficient |
| 72 | **Over-licensed archive** | Exchange Online Archiving add-on assigned but no archive provisioned — removing it may be an option, subject to hold status |
| 73 | **Redundant archive** | Exchange Plan 2 + standalone Exchange Online Archiving — Plan 2 already includes archiving natively |
| 74 | **Teams Phone right-sizing** | Shared mailbox with full Teams Phone Standard — Teams Shared Devices may be the cheaper fit; rooms get a review flag toward Teams Rooms instead |
| 75 | **PSTN calling-plan right-size** | Holder of the combined Domestic + International Calling Plan with PSTN calls recorded (placed or received) but zero international calls over the reporting window — the Domestic-only plan may be worth reviewing; uses the authoritative PSTN call log |
| 76 | **PBI PPU add-on waste** | Full Power BI Premium Per User license assigned while Pro comes from the suite — the cheaper PPU add-on may be sufficient |
| 77 | **Defender overlap (E5)** | Standalone Defender add-on (Office 365 P1/P2, Endpoint, Identity, Cloud Apps, or Entra ID P2) held alongside an E5-family suite that already includes it — the standalone may be redundant; when the covering service plan is switched off in one of the account's assignments, the finding becomes a review naming that fact instead of a confirmed overlap |
| 78 | **Power BI Pro overlap (E5)** | Standalone Power BI Pro held alongside an E5 suite that already includes it — the standalone may be redundant; when the Power BI Pro service plan is switched off in one of the account's assignments, the finding becomes a review naming that fact |

## Activity & Behavioral Analysis
| # | Check | Description |
|---|-------|-------------|
| 79 | **Shelfware (Teams Premium)** | Teams Premium assigned but the user organised fewer than 3 meetings — not getting value from the add-on |
| 80 | **Shelfware (Visio/Project)** | Visio or Project desktop license assigned but no desktop activation detected — web usage cannot be verified, confirm before removing |
| 81 | **Visio/Project web plan option** | Visio or Project desktop license assigned but no desktop activation detected — a lower-priced web plan may be worth considering |
| 82 | **Shelfware review (no activation data)** | Visio or Project license assigned but the activation report was unavailable — desktop usage could not be confirmed, manual review needed |
| 83 | **Shelfware (generic)** | Expensive standalone license with zero app activity in the reporting period — consider reclaiming |
| 84 | **Standalone Audio Conferencing shelfware** | Standalone Audio Conferencing license with no dial-in recorded in the PSTN call log — a reclaim candidate; without an authoritative call log the finding stays a review item |
| 85 | **Teams Phone without calling plan** | Teams Phone System assigned but no Microsoft Calling Plan detected, and the call log does not prove a Direct Routing or non-conference PSTN route — confirm the route; if none is configured, Teams Phone may be a candidate for removal; a proven Direct Routing / Operator Connect user is not flagged |
| 86 | **Calling plan shelfware** | Paid PSTN Calling Plan assigned but zero PSTN calls (or, as a fallback, zero Teams calls) recorded — may be a candidate for removal |
| 87 | **Legacy service account** | Account only uses legacy protocols (POP3/IMAP4/SMTP) but holds a paid license — a cheaper Exchange plan may be a better fit; stands down when a sign-in-based or disabled-account assessment already covers the account, and measured Teams/OneDrive/SharePoint activity, organized meetings, or desktop Office activations contradict the Exchange-only premise, so the finding becomes a review naming that evidence with no saving booked and the delta shown for comparison only |
| 88 | **Copilot prerequisite missing** | Microsoft 365 Copilot assigned but the user lacks a qualifying base license (Business and Enterprise Copilot have different lists) — Copilot will not function |
| 89 | **Copilot reclaim (no activity)** | Copilot assigned but zero Copilot usage and zero M365 workload activity — a strong candidate for reclaim; an unpriced Copilot edition is named and not booked |
| 90 | **Copilot watchlist** | Copilot assigned with zero Copilot usage but the user actively uses M365 workloads — monitor adoption before reclaiming |
| 91 | **Copilot reclaim (report unavailable)** | Copilot assigned, usage report unavailable, user has no M365 workload activity — verify usage before reclaiming |
| 92 | **Copilot active** | Copilot assigned and actively used across M365 apps — no action needed; a missing Exchange Online mailbox is noted where it limits Copilot |
| 93 | **Security Copilot** | Microsoft Security Copilot assigned — verify the security operations team is actively using it |
| 94 | **Copilot Studio (inactive)** | Copilot Studio license assigned but the user has never signed in — verify whether the license is still needed |
| 95 | **Copilot Studio (active)** | Copilot Studio license assigned to an active user — admin/developer tool, productivity metrics do not apply |
| 96 | **AI add-on overlap** | User has both Teams Premium and Copilot but organises no meetings — Teams Premium may be redundant |
| 97 | **AI overlap review** | User has both Teams Premium and Copilot and actively organises meetings — verify whether webinar/town hall features justify keeping both |
| 98 | **Power BI Pro unused (activity log)** | Power BI Pro assigned but zero events recorded for this account in the Power BI activity log, over a window of up to 27 days — a reclaim candidate; a truncated log (some pages missing) keeps the finding a review instead, since absence of use cannot be confirmed from a partial page set |
| 99 | **Power BI viewer on F64+/Premium capacity** | Power BI Pro assigned to a view-only user whose every viewed workspace sits on qualifying Fabric F64+ or Premium P capacity — the seat may move to Fabric (Free); the data model behind each viewed report is checked against the same capacity rule, at High confidence once every model resolves and the workspace inventory was read in full, otherwise Medium confidence with the unresolved items counted |
| 100 | **Power BI viewer not Free-eligible** | Power BI Pro assigned to a view-only user who viewed content on a shared, Premium Per User or trial-capacity workspace or on a capacity that is not active, or whose viewed report's own data model sits on one of those (the card names which of the four the audit measured) — none of those qualify a view-only user for Fabric (Free), so the account cannot move to it on that evidence; whether moving that content, or its data model, to qualifying F64+/Premium capacity is worthwhile is the open question |
| 101 | **Power BI Pro with Premium capacity (activity log not collected)** | Power BI Pro assigned and the tenant subscription includes Power BI Premium capacity, but the Power BI activity log was not collected — users only consuming reports may be able to use the Free license; role review needed |
| 102 | **Power BI Pro + PPU overlap** | User has both Power BI Pro and Power BI Premium Per User — Pro may be redundant; verify how it was assigned before removing |
| 103 | **Power BI Premium Per User unused (activity log)** | Premium Per User license, or its add-on, assigned but zero successful events recorded for this account in the Power BI activity log, over a window of up to 27 days (an attempt the log records as failed is not use of the product, so it counts towards nothing) — a reclaim candidate, with a Power BI Pro license named as the alternative for occasional use of content on shared capacity; where the account also holds Power BI Pro or the Premium Per User add-on, the whole idle Power BI stack is priced together, and where a separate Power BI overlap assessment already claims part of the license only the remainder is booked; a truncated log (some pages missing) keeps the finding a review with no saving booked, since absence of use cannot be confirmed from a partial page set |
| 104 | **Power BI Premium Per User to Pro** | Premium Per User license, or its add-on, assigned, successful activity recorded, and none of it in a Premium Per User workspace — Premium Per User is only required to work in Premium Per User workspaces, so, when every workspace used is classified as a shared or capacity workspace outside Premium Per User (activity confined to a personal or unclassifiable workspace is check 105), the step-down to Power BI Pro is offered and that swap booked rather than the whole license, with a co-held Premium Per User add-on priced alongside it since it adds the same features on a Power BI Pro license; each workspace's capacity mode is read as it stands today while the events are up to 27 days old, so the finding stays a review, and a view-only account whose every workspace qualifies is told Fabric (Free) is a further step once each report's semantic model is confirmed on that capacity |
| 105 | **Power BI Premium Per User unclassified** | Premium Per User license, or its add-on, assigned and successful activity recorded, but at least one workspace the account used is missing from the tenant workspace inventory or sits on a capacity the Power BI admin API did not return, and in one shape the events carried no workspace id at all — capacity mode could not be checked, so the license question is left open with no saving booked, and confirming those workspaces in the Power BI admin portal would settle it; a footprint that never left the account's own personal workspace is the same class of gap, since Premium Per User feature use there is not visible in the activity log, and the account holder is the one who can settle it |
| 106 | **Expensive cold storage** | Zero M365 activity but a large mailbox (>10 GB) or OneDrive (>50 GB) — paying for storage only, consider archiving |
| 107 | **Forwarding mailbox review (low email)** | Low email activity on an auto-forwarding mailbox — a Mail Contact conversion may free the license when no other activity is found; internal forwards stay a review item |
| 108 | **Intune shelfware** | Standalone Intune or EMS license assigned but zero enrolled devices — device management entirely unused |
| 109 | **Intune web-only review** | Standalone Intune or EMS assigned; devices are enrolled and managed, but the user only uses M365 via web — review whether enrollment is needed |
| 110 | **SharePoint underutilization** | E3/E5 user with SharePoint Plan 2 entitlement but zero SharePoint activity — may support a broader right-sizing review if collaboration features are not part of this user's workflow |
| 111 | **Stale activation** | Microsoft 365 Apps activated on one or more devices but zero app usage detected in the reporting period — the activations may be on devices no longer in active use; review access |
| 112 | **Never activated** | Licensed, signed-in user holding an Apps-bearing suite who has never activated Microsoft 365 Apps on any platform — a lighter-weight license may be worth reviewing once the 14-day grace period passes; no saving is booked |

## Security & Compliance Coverage
| # | Check | Description |
|---|-------|-------------|
| 113 | **Security gap (Business)** | Business SKU user with only built-in mailbox protection and no managed endpoint security — Defender for Business and/or Defender for Office 365 P1 may close the gap |
| 114 | **Defender consolidation** | User holds 2+ standalone Defender add-ons whose combined cost exceeds an equivalent Defender Suite add-on — consolidating may lower cost |
| 115 | **Defender consolidation (E3)** | E3 user with 2+ stacked Defender add-ons costing more than the Defender Suite (E3) add-on — consolidating may lower cost |
| 116 | **Purview under-utilised (E5)** | E5 user with full Purview compliance entitlement but zero DLP, labels or retention deployed — the compliance premium may not be justified |
| 117 | **Purview DLP overlap (E5)** | E5 compliance-entitled user on a tenant with only tenant-wide E3-level DLP deployed — Teams Chat or Endpoint DLP would be needed to justify the E5 compliance premium; neither is currently detected |
| 118 | **Purview DLP scope (E5)** | E5 compliance-entitled user directly in scope of a named DLP policy — whether the covered workloads are E5-exclusive (Teams Chat, Endpoint DLP) determines if the E5 premium is justified for this user |
| 119 | **Purview DLP excluded (E5)** | E5 compliance-entitled user not found in any scoped DLP policy, with no other measured E5-exclusive workload usage — a possible E3 downgrade candidate worth reviewing |
| 120 | **Compliance coverage review (Business)** | Business user with Defender protection but no DLP, Information Protection, eDiscovery or Insider Risk — review whether add-on compliance capabilities are needed |
| 121 | **Compliance coverage review (E3)** | E3 user with Defender coverage but no advanced Purview compliance — an E5 upgrade may be justified if the capabilities are needed |
| 122 | **High-risk external sharing** | More than 25 files shared externally with no DLP or Information Protection coverage — review Data Loss Prevention policies |
| 123 | **Entra Suite overlap** | User holds both Entra Suite and standalone Entra ID Governance — Entra Suite already includes Governance, so the standalone may be redundant |
| 124 | **Bundle consolidation (Entra)** | Entra ID P2 + Governance purchased separately — consolidating into Entra Suite (or its Step-Up add-on) may be cheaper |
| 125 | **Intune Suite overlap** | Intune Suite add-on on an M365 E3/E5 user — Intune Plan 2, Remote Help and Advanced Analytics are included in M365 E3/E5 (and EPM, Cloud PKI and Enterprise App Management in E5), so the add-on may be partly or wholly redundant |

## Administrative & Compliance
| # | Check | Description |
|---|-------|-------------|
| 126 | **Admin license review** | Admin account holding any app-bearing productivity license — consider whether daily work should run from a separate non-admin account |
| 127 | **PIM licensing check** | Account with Privileged Identity Management role assignments but no Entra ID P2, Entra ID Governance or Entra Suite entitlement — any of the three satisfies PIM; unlicensed accounts are flagged without a priced remedy |
| 128 | **Risk-based CA licensing check** | User in scope of a risk-based Conditional Access policy without Entra ID P2 or Entra Suite — Identity Protection requires P2 or Suite (Entra ID Governance does not include it); unlicensed non-shared accounts are primary-categorised Unlicensed CA Scope, not a P2-buy Compliance Gap; unlicensed shared mailboxes stay Shared Mailbox Compliance |
| 129 | **CA P1 licensing check** | User targeted by a Conditional Access policy (scoped or tenant-wide) without Entra ID P1 or P2 — P1 is required for CA enforcement and P2 includes it; licensed accounts without P1 stay Compliance Gap; Conditional Access findings are not raised when sign-in is blocked; unlicensed non-shared accounts are primary-categorised Unlicensed CA Scope (exclude from policy or license the account — not a P1-buy backlog); unlicensed shared mailboxes stay Shared Mailbox Compliance |
| 130 | **MDO policy licensing check** | Mailbox in scope of Defender for Office 365 Safe Links/Attachments/Anti-Phishing rules without the MDO entitlement — the policies apply technically, but the account lacks the license; a domain-wide policy match alone is not credited to an account with no mailbox anywhere (neither in Exchange Online nor on-premises); unlicensed non-shared mailboxes stay Compliance Gap (mail still flows) and are flagged without a priced remedy; unlicensed shared mailboxes stay Shared Mailbox Compliance |
| 131 | **CA + MDO combined licensing check** | User in scope of both Conditional Access and Defender for Office 365 policies with neither entitlement in place — Entra ID P1 and MDO P1 are both required; the Defender for Office 365 half is likewise not credited from a domain-wide match alone on an account with no mailbox anywhere; flagged as one combined gap; Conditional Access findings are not raised when sign-in is blocked, while MDO coverage on those mailboxes still is; unlicensed combined-CA rows on non-shared accounts are Unlicensed CA Scope, not Compliance Gap; unlicensed shared mailboxes stay Shared Mailbox Compliance |
| 132 | **Licensing error** | Group-based license assignment has failed (e.g. CountViolation, MutuallyExclusive) — the user may not have the expected licenses |
| 133 | **Duplicate review** | License appears redundant with an assigned suite but an unrecognised SKU prevents confirmation — manual review recommended |
| 134 | **Duplicate person review** | Licensed account whose display name matches another licensed account (rehire, name change, leftover account) — informational, verify before consolidating; deliberate admin/user pairs are excluded |
| 135 | **Intune enrollment without license** | User has Intune-enrolled devices but no license entitling Intune management — a licensing compliance gap; unassigned device licenses in the tenant pool only cover userless devices, so a device tied to this user still needs its own entitlement |
| 136 | **Unattended/RPA license assignment** | Account holding an unattended/RPA license (for example Microsoft 365 E3 Unattended) — Microsoft's terms permit the license on a regular user account, so this is an assignment-hygiene review rather than a compliance gap; each unattended license covers Microsoft 365 in a single device or virtual machine, for robotic process automation only. The card states what else is on the account: a standard user license beside it, other paid licensing the audit does not classify as a user base, an automation reading from the run's own non-interactive sign-in profiling, a record too old or too ambiguous to separate a person from the bot, or nothing on record at all |
| 137 | **Unattended license in a person's use** | Account whose only substantive license is an unattended/RPA license, with evidence of a person's own use — an interactive sign-in inside the run's dormancy window, or Teams activity that needs a live participant (a call, a private chat, an organized meeting). That license does not cover a person's own use, so a standard user subscription is reviewed for it; mail counters are deliberately not read as evidence of a person, since a bot driving Outlook produces them. Each evidence route discloses its own limit: a robot can sign in with the account's own credentials, and an automated flow can post Teams messages as the account |
| 138 | **Power BI use without a Power BI license** | Account with no Power BI Pro or Premium Per User license, recorded acting on Power BI content, over a window of up to 27 days, in one or more workspaces on shared capacity — a free license may only consume shared content from a Fabric F64+ or Premium P capacity workspace, and may never publish or edit in a shared workspace on any capacity, so this is a licensing compliance gap; the compliance cost is the annual price of the license owed, Premium Per User where the content sits in a Premium Per User workspace and Power BI Pro otherwise, dropped for an account holding no license at all, for one already flagged for license removal, and for one whose suite carries Power BI Pro with only the service plan switched off (where the card offers turning it back on instead). Workspaces the tenant inventory could not answer for, personal workspaces and workspaces on qualifying capacity the account only viewed never count; an account holding a paid suite the catalogue cannot answer for is never flagged, and a suite whose Power BI Pro plan is switched off no longer clears the account unless it is one of two such suites, where the audit cannot tell which one the plan belongs to. A truncated activity log, or a license change inside the evidence window, keeps the finding a review |

## Dormancy & Automation Detection
| # | Check | Description |
|---|-------|-------------|
| 139 | **Automation account (dormant admin)** | Admin with no interactive sign-in but recent non-interactive (API/service) sign-ins — a service/automation account rather than a dormant user; a profiled sign-in signature is cited where available |
| 140 | **Automation account (non-admin)** | Non-admin user with no interactive sign-in but recent non-interactive sign-ins — likely a service or automation account; a human Teams signal reroutes it to the stale sign-in review |
| 141 | **Automation account (UPN/role pattern)** | Account identified as infrastructure/sync by the Directory Synchronization role or a UPN pattern (e.g. svc_, sync_, admin_, noreply@, room_, conf_) — consider converting to a Workload Identity |
| 142 | **Dormant admin risk** | Admin account with no interactive sign-in beyond the threshold and no recent non-interactive sign-in — security risk and license waste |
| 143 | **Automation account (never signed in)** | Service-account pattern (Directory Sync role or UPN) with no sign-in on record — verify whether the license is still needed; a profiled automation signature is cited where available |
| 144 | **Never signed in** | Licensed user who has never signed in — the license may have been assigned but never used; accounts under 60 days old are treated as onboarding |
| 145 | **Onboarding watch** | Licensed account 30-59 days old with no sign-in yet — expected provisioning lag, no saving claimed; re-check once the account passes 60 days |
| 146 | **Stale sign-in review** | No interactive sign-in beyond the threshold but measurable workload activity (background token refreshes keep the account working) — a sign-in hygiene review, not a reclaim; suppressed for clearly active users |
| 147 | **Shared-mailbox conversion candidate** | Dormant or never-signed-in user mailbox that only receives mail — conversion to a free shared mailbox may free the license; hold, archive and size blockers keep it a review item; a confirmed record of PSTN or Direct Routing calls stands the offer down entirely, since a desk phone or reception line produces no interactive sign-in; the most recent date anyone sent or read from the mailbox is stated, or the absence of one is named |

## Usage Observations (standalone licenses only)
| # | Check | Description |
|---|-------|-------------|
| 148 | **No desktop apps** | User on a standalone license who only uses web/mobile apps — no desktop Office installations detected, a web-only license may be sufficient |
| 149 | **No M365 app client** | User on a standalone license with workload activity but no desktop, web or mobile app client activity — delegated, forwarding or background access; review the license fit |
| 150 | **Low Exchange usage** | User has Exchange entitlement but email send/receive volume is below the configured low threshold — informational |
| 151 | **Low Teams usage** | User has Teams entitlement but chat/call/meeting activity is below the configured low threshold — informational |

## Operational Review
| # | Check | Description |
|---|-------|-------------|
| 152 | **Mailbox storage warning (Plan 1)** | Mailbox approaching its Exchange Plan 1 quota (50 GB; 100 GB for Business suites since 2026) — mail flow stops at the limit |
| 153 | **Mailbox storage warning (Plan 2)** | Mailbox approaching the 100 GB Exchange Plan 2 limit — moving older mail to the archive may be worth considering |
| 154 | **Mailbox storage warning (Kiosk)** | Exchange Kiosk mailbox approaching its 2 GB limit — mail flow stops at the cap; Exchange Plan 1 may be needed |
| 155 | **OneDrive storage warning** | OneDrive approaching the tenant's default 1 TB limit (may be raised to 5 TB) — sync stops at the configured limit |
| 156 | **OneDrive Kiosk storage warning** | Frontline (F1/F3) user approaching or over the 2 GB OneDrive Kiosk ceiling — sync stops at the cap; a plan with OneDrive Plan 1 (1 TB) may be worth considering |
| 157 | **Large data on a barely-used account** | Mailbox over 10 GB or OneDrive over 50 GB on an account whose activity is measurable but low — a data-hygiene observation, no saving claimed |
| 158 | **Stale Intune per-device license** | Per-device Intune license where ALL enrolled devices have not synced in 90+ days — likely retired hardware, the license is paying for a dead device |
| 159 | **Never-synced Intune per-device license** | Per-device Intune license where ALL enrolled devices were provisioned but never synced — typically a failed provisioning or undelivered device |

## Cloud PC Optimization
| # | Check | Description |
|---|-------|-------------|
| 160 | **Dormant Cloud PC** | Windows 365 Cloud PC provisioned but never signed in, or 0 hours connected in the recent usage window — license waste |
| 161 | **Cloud PC low usage** | Windows 365 Cloud PC with under 10 hours connected recently — downsizing within the same family or reclaim may be worth considering |
| 162 | **Cloud PC prerequisites missing** | Windows 365 Enterprise assigned without its prerequisite Intune, Entra ID P1 or Windows Enterprise entitlement — a licensing compliance gap; a qualifying suite covers all three |
| 163 | **Cloud PC data gap** | Cloud PC provisioned but the usage-hours report returned no data for this tenant — utilisation cannot be assessed automatically this run |

## Tenant-Level Optimization
| # | Check | Description |
|---|-------|-------------|
| 164 | **Unassigned license pool waste** | Purchased license seats sitting unassigned in tenant inventory — every paid, enabled SKU with unassigned seats is surfaced and valued at list price |
| 165 | **Teams Rooms Basic vs Pro** | Paying for Teams Rooms Pro licenses while the tenant's 25 free Basic slots are not full — those Pro rooms may qualify for the free tier |
