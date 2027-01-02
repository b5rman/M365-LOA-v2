# SeatSweep.Grid.psd1 -- the default seat grid for tools/Invoke-SeatSweep.ps1.
#
# Restricted-language data (Import-PowerShellDataFile): literals only, so the grid is reviewed
# as data and never runs code. The worker (tools/SeatSweep.Worker.ps1) builds every seat as
#   Families x PstnData x Shapes x Stacks
# from a [UserContext] seeded with Base, then the shape's traits applied in order (each trait is
# a bag of [UserContext] property assignments), then the derived fields: SkuList, HasCpcEnterprise
# (Build-UserContext's own test), UnknownSkus / HasUnknownSku (the swept tree's own test of which
# held licences the catalogue understands), MonthlyCost / AnnualCost from the catalogue prices,
# EffectiveSkuSet expanded through SuiteIncludes (the Set-CtxEffectiveFromRows idiom),
# Capabilities from Merge-UserCapabilities, the ActiveUser row.
# The underscore keys are worker operations rather than properties:
#   _ScopeMarkers   = @(tokens)       appended after all shared traits, in both trees
#   _Scope          = @{ dimension = cause } evidence overlay only where the class declares it
#   _DropTokens     = @(plan tokens)  removed from EffectiveSkuSet AFTER expansion (a disabled plan)
#   _MacActivation  = $true           the tenant's Activations lookup carries a Mac/iOS row for the seat
#   _DisabledPlans  = @{ licence = @(Microsoft plan names) }  switched off on that held licence;
#                     the swept tree's SkuInventory code builds the seat's UserDisabledPlansMap
#                     entry and the EffectiveSkuSet filter from them (ServicePlans lists the plans)
#   _Tenant         = @{ key = value } set on the seat's own tenant, every value deep-copied for that
#                     seat (a per-user lookup is keyed by Base.UPN, as TenantWithPstn's profile is);
#                     the keys the worker builds itself -- SkuData, TenantFamily, AvailableData,
#                     Lookups, the two disabled-plan maps, every TenantWithPstn key -- are refused
#   _TenantData     = @(tokens)       added to the seat's AvailableData ('PstnData' is the axis's)
#   _IntuneAppProtection = @{ plain data }  the Intune app-protection evidence (Lane B, B1) as plain data: Loaded, Complete, FailureReason, PolicyCount and ScopeComplete,
#                     with optional UPN lists and counts. The worker builds the collector's own object from it (HashSets and a List of HashSets, which a data file cannot
#                     hold) and sets it on the seat's tenant as IntuneAppProtection, a key a _Tenant may not set; a seat without the op has no such key (collector not run)
#   _EntraGovernance = @{ plain data }  the Entra governance evidence (Lane C) as plain data: Loaded, Complete and FeatureReasons (each feature -> '' or its reason), with
#                     optional DependentUpns / UnresolvedUpns (feature -> UPNs), UnresolvedAllExcept (@( @{ Feature; Except = @(UPNs) } )) and GroupDiscoveryComplete; set on
#                     the seat's tenant as EntraGovernance, a key a _Tenant may not set; a seat without the op has no such key (collector not run)
#   _PstnCalls      = @{ counter = count }  recorded calls on the seat's call profile (Domestic, International, Conference, DirectRouting); only where the
#                     PstnData axis is on, since that axis owns the log
#   _LicenseStates  = @{ part number = spec }  when each held licence's own assignment state last changed, as Build-UserContext keeps it (ctx.LicenseStateBySku): the worker
#                     writes one licenseAssignmentStates row per held part number the table covers and the swept tree's Get-LoaLicenseStateEvidence reads the rows against the
#                     run's one instant. A spec is a NUMBER, an age in days (the row's lastUpdatedDateTime is that instant less the age, so a negative age is a date in the
#                     future), or a STRING, the lastUpdatedDateTime text as written ('' is a blank date); '*' stands for every held part number the table does not name. Traits
#                     merge per key, a later trait winning; a shape that names none keeps an empty map (every licence reads Missing). Any other spec is an error naming the trait
#
# The grid started as the PR #255 review sweep (laneE-adv7, 16,168 seats), ported verbatim except
# for two shape names (gNoMbxOd5g / gNoMbxCaOd5g, which the prototype called *BigOd* while
# setting 5 GB), and has been extended since. The sweep prints the seat total when it runs, and every shape and
# stack is named in tests/SeatSweepGridInventory.txt, one per line: a new shape or stack gets its line there.
# Since 2027-01-01 an addition is described in a comment beside its entries below, never in this header. Until
# then every pull request that added a shape rewrote a total and the paragraph that follows, and two such pull
# requests conflicted every time. What follows is the history up to then, newest first.
# -- cards 080 and 081, register item 35 (one trait, SMTP sending on an idle mailbox, and two shapes of the F1-shaped seat: SMTP sending and a service-account name; 702,424 seats before them) -- register item 24, card 232's governance and suite spellings (five stacks, no shape and no trait) -- four stacks of register item 38 (two E3 suites in both list orders; 291 before) and three stacks of register items 41 and 44 (2026-12-30; 288 before) -- cards 050 and 135, register item 5 (four shapes with a blank
# meeting cell: the idle member, the abandoned sync, the external forward signed in and dormant; 685,836 seats before them) -- cards 030 and 040, register items 2 and 5 (two traits, the automation
# reading and the conversion mailbox with a blank meeting cell, and nine shapes; 675,468 seats before them) -- audit finding 36, shared computer activation (four shapes of the
# active member: Yes, unreadable, unreadable beside Windows app use, not measured; two stacks: Exchange Online Kiosk and Plan 1 beside Microsoft 365 Apps
# for enterprise; 666,204 seats before it) -- audit finding 07, partial admin-role coverage (three traits with the role-evidence stamps and four shapes: a confirmed admin whose role-based policy scope is open, an account of unresolved membership, active and dormant, and one beside an open low-privilege role; no stack; 652,080 seats before it) -- the service-name arm of 030 (one trait with a service account's sign-in name and six shapes on the
# never signed in seat: measured zeros, a blank send cell, one message sent and one read, each beside seven received, a Teams web client and a mailbox that receives 150 messages; no stack; 645,216 seats before it)
# -- audit finding 45 (two stacks, no shape and no trait: a Teams trial beside Microsoft 365 E3 with
# and without Teams; 640,704 seats before it) -- audit finding 17, Azure Virtual Desktop rights before F3 to F1 (four stacks: Microsoft 365 F3 and its no-Teams
# edition beside a Windows license that keeps them, Microsoft 365 F3 beside the Windows license card 215 can take, and Microsoft 365 F3 beside a Microsoft 365 E3 that card 255 may take; no shape; 631,680 seats before it)
# -- audit finding 10, IMAP access on Frontline moves (one trait that dates IMAP use beside Outlook on the
# web, two shapes -- that use on the web-only measured mailbox, and the same with a standalone Exchange Online Plan 2 switched off -- and three stacks: Office 365 E1 and Microsoft 365 E3
# beside a standalone Plan 1 that the duplicate card takes, and Office 365 E1 beside a Plan 2 that stays; 622,696 seats before it) -- audit finding 34, the Power BI remedy (two traits, a view-only log in a Premium Per User workspace
# and its ordinary shared-capacity control, and four shapes: each on the active member, and again with the Microsoft 365 E5 Power BI Pro plan off; no stack; 618,264 seats before it) -- audit finding 28, the conversion advice (three traits with the 150-received report row and six shapes: the never signed in and the dormant
# mailbox beside a measured-zero calendar and a positive in each column; no stack; 611,616 seats before it) -- audit finding 28, the calendar (four traits with the raw email report row and its two meeting
# columns, and nineteen shapes: a measured-zero twin and a positive in each column on the never signed in, dormant, idle, external-forward (recent and dormant)
# and standalone-mailbox seats, and a blank cell on the last; no stack; 590,564 seats before it) -- audit finding 31, the plan changes (one trait with an unreadable app date and ten
# shapes, recent Copilot use beside each card that proposes a smaller plan; no stack; 579,484 seats before it) -- audit finding 31 (recent Copilot use: three traits with the raw usage report row
# and eight shapes; no stack; 570,620 seats before it) -- audit finding 32, the remaining routes (eight shapes with recorded calls, one per
# removal or downgrade route, and two stacks: a call queue account with Microsoft 365 E3, a shared phone with a mailbox plan; 557,700 seats before it) -- audit finding 29 (who uses a forwarding mailbox: nine traits with the raw
# email report row and 22 shapes; no stack; 533,500 seats before it) -- audit finding 32 (a telephone service that needs Teams and Phone System: the worker op _PstnCalls, two traits,
# four shapes and seven stacks; 515,632 seats before it) -- card 265's mailbox facts (owner, 2026-12-14: five traits and seven shapes; the two DLP guest shapes gained the mailbox usage row; f1Fit now carries the
# measured email counts and the mailbox usage row the downgrade reads; 508,128 seats before it) -- audit finding 37, the removals and conversions (nine
# DLP shapes and the dlpUnread trait, beside a completed empty DLP read as the grid's default; 498,480 seats before it)
# -- audit finding 37, the remaining routes (eight clear and enforced-cover DLP shapes for scenarios 135, 256,
# 260 and 080; no trait and no stack; 489,904 seats before it) -- audit finding 30 (the background-sync seat's SharePoint activity row: three traits and four
# shapes, a measured zero, page visits and shares at the stale and at the recent sign-in, and an unreadable page count; no stack; 485,616 seats before it) -- audit finding 37 (the Exchange data loss prevention evidence: six traits, twenty-two shapes and the
# stacks Exchange Online (Plan 2) beside SharePoint (Plan 2) and beside OneDrive for Business (Plan 2); 458,584 seats before it) -- audit finding 27(the Base seat's measured-zero OneDrive row, six storage traits and thirteen
# shapes: six email-only seats and seven web-only seats on the 1 TB boundary and the unmeasured states; no stack; 444,752 seats before it) -- audit finding 26 (seven OneDrive storage traits on seven email-only shapes, and the stack
# Office 365 E1 + Office 365 F3; 435,660 seats before it) -- audit finding 01 (ten hold-evidence shapes: eDiscovery, exclusion and unresolved markers; no stack; 425,060 seats before it) -- 2026-11-23 (085's consolidation and 105's Teams Phone swap on one licence: three stacks, Microsoft 365 E3 (no Teams)
# + Teams Phone beside the Defender and Purview Suites, alone, and beside Entra ID P2; no trait and no shape; 420,248 seats before it) -- 2026-11-23 (180 and 250 beside 070's removal of the E5 they would swap: two stacks, Microsoft 365 E5 + E5 with
# Calling Minutes beside Teams Phone and beside Visio; no trait and no shape; 417,040 seats before it) -- 2026-11-23 (the three double claims tracked after PR #420, 085 beside a booked whole-account shared-mailbox route:
# two stacks, Office 365 E3 + Teams Phone + Power BI Pro and Microsoft 365 E3 (no Teams) + Teams Phone + the Defender Suite; no trait and no shape; 413,832 seats before
# it) -- 2026-11-22 (the guest Teams Phone netting and the room provider rule: one trait, a creation date
# Entra's sign-in records cover whole; seven shapes, a guest with no mailbox on a run without Exchange, a room with sign-in blocked, created 2024, blocked past 50 GB and blocked with an unmeasured size, and the guest shared mailbox past 50 GB and on hold with a policy in scope; four stacks, Teams Rooms Pro beside
# Microsoft 365 E5 and Teams Phone, Exchange Online Plan 1 beside Teams Phone, Business Premium beside Teams Rooms Pro and Office 365 E3 beside the legacy Teams Rooms Premium;
# 400,304 seats before it) -- 2026-11-22 (the five Teams Rooms follow-ups: seven stacks, Teams Rooms Pro beside a standalone Entra ID P1,
# Intune and Teams Phone, the Microsoft 365 E3 control, the legacy Teams Rooms Premium beside the current Pro with and without a standalone Entra ID P1, and Enterprise Mobility +
# Security beside Teams Rooms Pro; no trait and no shape; 389,272 seats before it) -- 2026-11-21 (scenario 070 and a Teams Rooms licence: two stacks, Teams Rooms Pro beside Microsoft 365 E5 and
# Teams Rooms Standard with Visio beside Microsoft 365 E5 with Calling Minutes, so a sweep can see a Rooms licence put forward as a duplicate of a user suite; no trait and no
# shape; 386,120 seats before it) -- 2026-11-07 (Lane C: the Entra governance evidence scenario 200 reads, TenantContext key EntraGovernance)
# added the worker op _EntraGovernance, six traits (govAbsent, govPresent, govUnknownScope, govUnknownDiscovery, govSettled, govNamed) and ten shapes, six on the active member,
# three on the dormant member and one on the dormant member on a litigation hold; no stack (the P2 stacks it needs were already in the grid); 376,320 seats before it -- 2026-11-07 (Lane B, B2, the owner's per-account ruling: an unresolved reach caused by an unfinished read follows B-Unknown,
# and one failed group read must not make every other account Unknown) gave the evidence two keys, UnresolvedUpns and UnresolvedAllExcept, taught the worker op _IntuneAppProtection
# both, re-stated mamUnresolved through UnresolvedAllExcept, and added two traits, mamResolvedPartial and mamUnresolvedNamed, each on the two base seats the other mam traits use
# (four shapes); no stack -- 2026-11-03, later (Lane B, B2: scenario 256's Exchange-only downgrade reads the Intune app-protection evidence
# too, on routes the email-only evidence seats never take) added one trait, exoUnverified (Exchange Online not connected on the seat's own tenant), and six shapes: the email-only
# member on a litigation hold (256's Plan 2 route) and with Exchange unverified (256's Plan 1 vs Plan 2 comparison at Savings 0), each without the evidence, covered by a policy,
# and refused for lack of consent; no stack -- 2026-11-03 (the Intune app-protection evidence of Lane B, B1: the TenantContext key IntuneAppProtection, which
# scenarios 260 and 255 will read to decide whether taking Intune away -- Business Premium -> Business Standard, Microsoft 365 E3 -> Office 365 E1 -- is safe for an account with no
# enrolled device; at this change nothing reads it, so each new seat books exactly as its base seat) added the worker op _IntuneAppProtection, seven traits (mamAbsent, mamCovered,
# mamPossible, mamUnresolved, mamNotCovered, mamUnknownScope, mamUnknownPaging) and fourteen shapes, each trait on the two base seats that book the arms the evidence decides,
# nonGuestActive (260: SPB, SPB + EMS) and nonGuestEmailOnly (255: SPE_E3, SPE_E3 + EMS, SPE_E3 + Teams Rooms Pro, with Office 365 E3 as the control that carries no Intune), and
# no stack: the stacks the controls ride on were on the grid already. The op takes the evidence as plain data and the worker builds the collector's own object from it (HashSets, a
# List of HashSets, real booleans); a seat without one of the traits has NO IntuneAppProtection key, the state of a collector that never ran, so every older seat is unchanged)
# -- 2026-11-03, later (Lane D, 178's Premium Per User add-on: four stacks hold the add-on PBI_PREMIUM_PER_USER_ADDON, which no
# grid stack held, so the rule that holds the booked legs back with a held-back add-on was reached by no seat; licMixed names the add-on at 5 days; no trait or shape was added) -- 2026-11-03 (Lane D, the per-licence grace window: the worker gives a seat the evidence of when EACH held licence's own
# assignment state last changed, through the new _LicenseStates op, so a sweep can show which arms of 095, 176 and 178 the change reaches) added six traits, twelve shapes and
# three stacks: licRecent, licMid, licMature, licUnknown and licFuture put every held licence at one age (5 days, 45 days, 400 days, a blank date, a date 3 days ahead) and licMixed
# puts the add-ons at 5 days and every other held licence at 400; each is crossed with the two seats the changed arms meet, the email-only member (095's Teams Premium, activation
# and generic arms) and the active member with a Power BI activity log of no events (176 and 178), twelve shapes in all; the stacks hold Microsoft 365 E3 beside Audio
# Conferencing, Project Plan 3 and Project Online Essentials, which no grid stack held, so 095's Audio Conferencing, Project Plan 3 and Project Online Essentials branches were
# reached by no seat. A shape without a licence-state trait keeps an empty map, which reads Missing, so every seat that existed before sweeps as it did) -- 2026-11-02 (the EEA F3 spellings join the plan-off traits: Learn's service-plan reference lists
# EXCHANGE_S_DESKLESS and POWER_VIRTUAL_AGENTS_O365_F1 on Microsoft 365 F3 EEA (no Teams) and Office 365 F3 EEA (no Teams) under the same plan ids as on their
# with-Teams twins, so disF3Kiosk and disPvaO365 switch them off there too and the ServicePlans table lists both plans on both spellings; no trait, shape or
# stack was added) -- 2026-11-01 (the Kiosk the seat already holds: scenario 205 books removing the whole Exchange Online Plan 1
# beside a licence that already provides an Exchange Online Kiosk mailbox, instead of pricing a second Kiosk) added one trait, two shapes and eight stacks: the stacks hold
# Exchange Online Plan 1 beside each provider spelling (Microsoft 365 F3, Office 365 F3, the two EEA no-Teams F3 spellings and the standalone Kiosk), beside the standalone
# Kiosk with Microsoft 365 Apps for business (278's Path 1 composing with 205), beside two providers, and beside Microsoft 365 F1, which has no mailbox and is the control that stays on
# the purchase path; the trait disF3Kiosk switches the Kiosk plan off on both F3 spellings, on the shapes exMeasuredWebDisF3Kiosk and exMeasuredArchiveWeb0DisF3Kiosk, each
# beside its twin; the ServicePlans table gained the Kiosk plan on DESKLESSPACK (SPE_F1 listed it already); 2026-10-25, later (PR #371's review: the trait disPaFlow switches Power Apps
# Premium's in-app Power Automate plan off, on the shape nonGuestActiveDisPaFlow, twin nonGuestActive); 2026-10-25 (the Power Automate part numbers: the stack SPE_E3 + POWER_AUTOMATE_PER_USER,
# a part number Microsoft does not list, became SPE_E3 + POWERAUTOMATE_ATTENDED_RPA, and SPE_E3 + POWERAPPS_PER_USER + FLOW_PER_USER joined, the seat
# of 070's withdrawn Power Automate duplicate; no trait and no shape); 2026-10-24, the last change that day (the Power Apps review card, PR 4 of the audit-log lane: scenario 283 points
# the consultant at a Power Apps Premium licence on an enabled member whose canvas-app launches, flow authoring and Copilot Studio agent interactions and authoring the confirmed
# audit log MEASURES at zero, and books nothing) added two traits, sixteen shapes and one stack: alZeroMeasuredCopilot and alZeroMeasuredMsAgent (alZeroMeasured's tenant --
# coverage stated, every family confirmed and read whole -- carrying alCopilotC's, resp. alMsAgentC's, profile entry key for key: a Microsoft 365 Copilot interaction, resp. an
# interaction with a Microsoft first-party agent, beside Power Platform counts that are measured zeros; the controls of decision D4, because those interactions are a person at
# work and not Power Apps use, so the card still fires); twelve shapes on the active member nonGuestActive (the five zero states, the unconfirmed launch, the four confirmed
# positives and the two D4 traits); four controls beside the measured zero (a shared mailbox, a disabled account and a dormant member on a litigation hold, each the gate that keeps
# the card away, and an active admin, which must fire: admins are not excluded); and the stack Microsoft 365 E3 beside the Power Apps per app plan (decision D2: the per app plan
# alone never reaches the card; the stack beside Power Apps Premium is older). The file went past the data-file size cap with it (THE SIZE LIMIT, below); 2026-10-24, the change
# before it (every loader of this file passes -SkipLimitCheck, THE SIZE
# LIMIT below) added two shapes, no trait and no stack: the 58.6 GB mailbox beside the first-party-agent pair (nonGuestNoActBigMbxAlMsAgentC and its unconfirmed twin,
# 170's side of 050's gate, which the identity fix left out to keep the last units of the cap free); 2026-10-24, later still (the Copilot identity fix: an
# interaction with a Microsoft
# first-party agent is a person at work once the copilot family is confirmed, and nothing more) added two traits, twelve shapes and no stack: alMsAgentC (the
# copilot family confirmed, a profile entry whose only key is MicrosoftAgentInteractions = 6) and its unconfirmed twin alMsAgent (the control that no card
# moves), each on six base seats the audit-log consumers meet it on -- the member with no activity (050's NO_ACTIVITY and, on the two stacks that hold Copilot,
# 100's cards for an idle holder: its reclaim, or the watchlist card a confirmed use brings; an idle Copilot holder has no shape of its own, the stack decides
# holding), the licensed guest without a mailbox (125, and 100 beside it), the dormant external forward (135), the POP3-only mailbox (130) and the two controls,
# the F1-fit seat (080, 081 and 265: no F1 effect, the F1 rule reads agent authoring alone) and the entitled email-only seat (090, 091 and 256: no Teams effect,
# the interaction names no host). THE ENTRY IS SPARSE, as alAgentChat's is: the stamping reads a count the entry does not hold exactly as the zero or the blank of a
# complete entry (tests/SeatSweep.Tests.ps1 pins it in both regimes, the coverage statement off and an absence the log can measure), so the zeros and the two false
# flags a complete entry lists would stamp nothing more and were left out while the file was at its size cap (THE SIZE LIMIT, below). THE COLLECTOR'S IDENTITY ALIAS IS
# INVISIBLE TO THE GRID: a real tenant writes the Microsoft 365 Copilot identity as Copilot.M365Copilot.<surface> (Apps, BizChat, WebChat, CoworkChat), which the
# collector now classifies as that family beside Learn's Copilot.MicrosoftCopilot.<surface>, but a trait carries the profile entry the collector would have written
# AFTER classification, so no identity string ever reaches a seat and a sweep cannot tell the two forms apart; tests/AuditLogCollection.Tests.ps1 covers the alias.
# A tree from before the fix ignores the new key, so each new seat books exactly as its no-audit twin there; 2026-10-24, later the same day (a confirmed Teams-hosted Copilot interaction beside
# scenario 256's zero-Teams gate, the third gate of decision D2 of that lane) added two traits, four shapes and no stack: emailOnlyEntitled (email
# alone, the Base's Teams entitlement left on -- the grid's emailOnly turns it off, so 090 and 091 never fire on it and the seat 256 books beside the
# confirmed interaction had no row) and teamsChat3 (three real Teams events), and the licensed member with email alone beside a confirmed Teams-hosted
# Copilot interaction (nonGuestEmailEntitledAlCopilotTeamsC), beside the same interaction unconfirmed (nonGuestEmailEntitledAlCopilotTeams, the control
# that no card moves), beside the three real Teams events (nonGuestEmailEntitledTeamsChat3, the twin the confirmed form must read as) and plain
# (nonGuestEmailEntitled); 2026-10-24 (the Copilot intensity, PR 3 of the audit-log lane: how much the log
# saw of an idle Microsoft 365 Copilot holder, and agent authoring beside the F1 cards) added nine traits, thirteen shapes and no stack: eight
# audit-log traits on the PR 2 block (alCopilotPrompt and alCopilotTeams, each with a confirmed twin; alCopilotWord / alCopilotWordC, the Word-hosted
# control; alCopilotPromptPartialC, a 63-of-90-day read; alCopilotUndatedC, interactions whose days the records could not fully date), the plan-off
# trait disPvaO365 (Power Virtual Agents for Office 365 switched off on each of the eleven licences the F1 cards of 080, 081 and 265 move a seat from on
# this grid; ServicePlans lists the plan on all eleven) and CopilotDaysVerified on the older alCopilot / alCopilotC; the shapes are the member no-activity seat
# beside each Copilot trait (eight), the licensed guest beside the prompt trait (two: 100's reclaim of an idle Copilot holder, withdrawn by the
# confirmed twin) and the F1-fit seat beside a confirmed and an unconfirmed agent authoring event and beside the confirmed one with the source's
# plan switched off (three); 2026-10-23 (the early adversarial pass of the audit-log lane's PR 2, carried
# into its gates task) added five shapes, no trait and no stack, each an existing al* trait on an existing base: the licensed guest beside a
# confirmed Copilot interaction (gNoMbxAlCopilotC), beside the same count unconfirmed (gNoMbxAlCopilot, the control that no card moves) and
# beside a confirmed agent interaction (gNoMbxAlAgentChatC) -- the seats on which scenario 100's Copilot reclaim of an idle Copilot holder meets
# the audit log with nothing in front of it (100 reads no guest flag and 050 never claims a guest), beside 125's guest review -- and the dormant
# member on a litigation hold beside a confirmed launch (nonGuestDormantHoldAlLaunchC) and beside the unconfirmed one (nonGuestDormantHoldAlLaunch,
# the control): 040's hold-blocked DORMANT, booked at the full figure at Review and stamped so that the hold-safe consumers read it as no claim,
# met no audit trait on the grid; 2026-10-22 (the first consumers of the Purview audit-log fields, PR 2 of
# that lane; the worker now stamps the fourteen fields through the swept tree's own Set-AuditLogContextFields) added twenty-one traits,
# forty-six shapes and two stacks: the eighteen al* traits (six unconfirmed positives, seven confirmed positives and five zeros,
# listed after pbiLogAuthor), f1Fit (the seat 080, 081 and 265 offer Microsoft 365 F1 to), odSyncOnly (050's BACKGROUND_SYNC seat, which
# the grid lacked) and syncStaleSignIn (that seat with a sign-in 45 days ago, on a run started with -InactiveSignInDays 60: 050's
# Tier-1 abandoned-device arm); the shapes cross a base seat that reaches each consumer's arm on the baseline (nonGuestNoAct,
# nonGuestNoActBigMbx, nonGuestOdSync, nonGuestOdSyncBigMbx, nonGuestOdSyncStale, nonGuestF1Fit, gNoMbx, gMbx, exLegacy,
# exForwardEmailOnly, exForwardDormant) with the traits
# that matter to it (where the grid has both, the unconfirmed twin beside the confirmed one is the control that no card moves);
# the stacks hold Microsoft 365 E3 beside Power Apps Premium and beside the Power Automate Per User Plan (050's Power Platform
# note); 2026-10-14 (the Purview Suite FLW is Microsoft 365 F5
# Compliance renamed) added two stacks, no trait and no shape: the Purview Suite FLW on Microsoft 365 F3 alone and beside
# the archiving add-on, as each frontline compliance add-on is held; 2026-10-13 (the Purview Suite is not included in a
# frontline compliance add-on) added sixteen stacks, no trait and no shape: the commercial Purview Suite beside each
# frontline compliance add-on, beside EMS E5 and beside Microsoft 365 E5; F5 Compliance beside F5 Security + Compliance
# and beside Security and Compliance for FLW; the Purview Suite (FLW) and the Purview Suite for Business beside EMS E5,
# beside Microsoft 365 E5, beside F5 Security + Compliance and beside Security and Compliance for FLW; the Purview Suite
# for Business beside Business Premium (see their entries after the F5 Compliance + Purview Suite (FLW) stack);
# 2026-10-12 (the Copilot reclaim beside a booked
# shared-mailbox removal) added the trait idleMbx and two shapes, no stack: a member shared mailbox with no mail and
# no workload activity, without and with Defender for Office 365 scope (nonGuestSharedMbxIdle, nonGuestSharedMbxIdleMdo);
# 2026-10-12, later the same day (the six
# calling-plan spellings the calling-plan set lacked) added four stacks, no trait and no shape: Microsoft 365
# E3 with Teams Phone Standard beside the pay-as-you-go plan alone, the same beside Communications Credits,
# beside the 240-minute Domestic Calling Plan, and beside the legacy PSTN Usage plan (see their entries after
# the 120-minute stack); 2026-10-12 (tenant spend: the
# Dynamics 365 app licences are priced and counted in the spend but kept out of every per-user cost, and
# the tenant-level subscriptions are priced per tenant) added five stacks, no trait and no shape: Microsoft
# 365 E3 beside Dynamics 365 Sales Enterprise (the seat's cost excludes the 91.00 and no card books it),
# the same beside EMS (070's DUPLICATE, no longer DUPLICATE_REVIEW once the Dynamics licence is understood:
# tag and confidence move, the money does not), Microsoft 365 E3 beside extra file storage (a tenant-level
# part number on a seat adds nothing to its cost), Dynamics 365 Sales Enterprise ALONE (an account whose only
# licence is one the audit counts and never assesses: its cost reads zero, and 010, 030 and 125 must not call it
# a free-SKU account) and Office 365 E3 beside the same licence. The older stack of E3 beside the Customer
# Insights base licence now holds a licence priced at the tenant figure, 1,473.00 a month: its AnnualCost is
# identical to master on every seat -- the proof that no tenant price reaches a per-user figure -- and so is
# every BOOKED figure on it and on the Dynamics stacks, because a scenario that adds up the price of the
# licences a seat holds on its own (160's reclaim sum on a room, 050's retained add-on cost, 195's add-on sum,
# 025's other-licence sentence, 091's and 275's other-paid-licence test, 125's and 130's netting) skips a
# licence that fails Test-SkuIsAssessable (the class rule of 2026-10-12; tests/UnassessedLicenceScenarios.Tests.ps1
# scans scenarios/ for a held-licence price loop that does not). Before that rule, on this grid's first run, 12
# seats of the Customer Insights stack booked more and 8 booked less than on master (160 and 050). Dynamics 365
# Business Central Team
# Members, which four stacks held as the named-but-unpriced licence the unknown-licence class sweeps, is priced
# now (6.90), so those four stacks hold Business Central Premium instead (named, no price row, no bundle
# row, no profile): the class keeps its seats and the three new stacks carry the priced licence; the same
# day's second step added two more, EMS and a Teams Rooms Pro room licence each beside the Dynamics licence, which
# gate the GUEST review: its figure is the one the seat without the Dynamics licence books on master, so rows move
# HIGHER against master on guest seats, by design (see their entry at the end of the stack list);
# 2026-10-11 (the names and prices
# batch: 22 licences priced, ten more read free, and the Entra Suite Step-Up priced at 7.80) added
# twelve stacks, no trait and no shape: the Step-Up beside Entra ID P2, and the bare P2 + Governance
# pair (232's Step-Up arm, which no other Governance stack reached); Microsoft 365 E3 beside Intune
# Plan 2 (070's partial duplicate), Project Plan 3 and Power BI Pro for departments (priced, read by
# no card), Viva Learning and the Extra Features licence; a Teams Rooms Pro room without Audio
# Conferencing; Microsoft 365 E7 alone; E5 with Phone System and the 120-minute calling plan
# (105's priced gate); and the two free reads (Entra ID P2 beside the free Copilot Studio user
# licence, and E5 Extra Features alone) -- the grid held none of those licences, so no sweep saw
# what a price row moves, and the review of that batch added a thirteenth and a fourteenth: the education Microsoft
# Fabric (Free) licence alone (unpriced and free by its product NAME and by nothing else: the seat for
# the name rule now that Business Apps (free) has its 0.00 row), and Microsoft 365 E3 beside the Customer Insights
# base licence, a tenant subscription the per-user list must never price); 2026-10-11, earlier the same day (the trial
# ruling's remaining readers, and the review of that change) added six stacks, no shape: Entra ID P1 beside
# the Teams Commercial trial and its control beside Power Automate Free (an explicit 0.00 row), then
# the four the review found the grid could not see: Entra ID P2 beside the trial, Enterprise
# Mobility + Security and P2 beside it, and the Entra Suite beside P2 with and without it. On
# stacks the grid lacked, 050's Savings-0 no-activity card (some forty later scenarios read it)
# stood the later cards down, and reading the trial as free releases them; no stack held the Entra
# Suite, where 070's duplicate and 200's downgrade of one P2 summed past the licence. The grid holds
# no seat with a Privileged Identity Management role, so 280's two arms are unit-tested only, and
# the sweep worker builds its own context and never sets the phone-resource flag, so that
# reader is too; 2026-10-10 (the hold rulings: a
# whole-licence removal that waits on a litigation hold is stamped blocked) added seven shapes, no trait
# and no stack: the dormant member on hold, the dormant admin on hold, the member that never signed
# in on hold (040's base and admin cards and 030's flat card, each at the full figure at Review), the
# email-only forward on hold and the dormant forward on hold (135's two arms beside the hold note),
# the member that never signed in without a hold, the control twin, and the dormant member on hold
# whose add-on archive is provably absent (210's Plan 1 route, which is not hold-safe; found by the
# adversarial review)
# -- the grid had no enabled member seat under a hold that was not a shared mailbox, a room or a guest,
# so no sweep saw a later card beside a hold-waiting removal; 2026-10-10 (the card-wording batch:
# a zero cost is not "no financial impact", and a zero count is not a measured count) added five
# traits and eight shapes, no stack: a disabled account whose Exchange data the sweep did not return
# and a disabled shared mailbox in Defender for Office 365 scope (two of 010's three cards that
# returned before the unpriced-licence clause was built; the third is disabledHold), the
# forward-only mailbox whose email activity report holds no row, on a member and on a guest (135's
# mail volume has three states), the active member whose SharePoint row reads 0 (220's file count;
# the same seat without the row is the absent state) and the one whose row reads 2 (the positive
# count, which keeps its words), and a Low seat whose Exchange and Teams rows both read 0 (280's
# measured zeros) and the one whose Teams row reads 7 (the positive control); 2026-10-09 (the guest review beside
# the Power BI activity cards) added one trait and five shapes, no stack: an author-only activity
# log, and the licensed guest with a mailbox and a view-only log, with no events and with an
# author-only log, the mailbox-less guest with the view-only log, and the member author (no grid
# seat was a guest with an activity log, so no sweep saw the Power BI Pro reclaim book beside a
# booked guest review on Microsoft 365 E3 + Power BI Pro); 2026-10-09 (the owner's ruling
# that an unpriced trial counts as free) added one stack, no shape: Microsoft 365 E3 beside
# Enterprise Mobility + Security and the Teams Commercial trial, 070's duplicate beside a trial,
# which must stay a plain DUPLICATE at High because a trial is not an unknown licence;
# 2026-10-09 (the classes the
# review of the unpriced-licence fix found the grid could not see) added five stacks, no shape:
# a priced licence beside the Teams Commercial trial, twice (Windows 10/11 Enterprise E3 and
# Microsoft 365 Apps for enterprise: a guest holding one is the census class a rule that reads a
# trial as free would move, and no seat held the trial beside a priced licence), the two
# licences whose Microsoft product name says Trial / free (Microsoft Teams Trial, Business Apps
# (free)) with no price row, and Exchange Online Kiosk beside the Team Members licence (a mailbox
# licence the catalogue knows beside one it holds no data for: the disabled shared mailbox's
# archive arm); 2026-10-08 (the unpriced-licence
# class: licences the catalogue names but holds no price, suite or capability row for, which the
# audit's unknown-licence flag reads; the worker now sets that flag) added a plain disabled
# account and a disabled shared mailbox with no archive (two shapes: 010's paid removal card and
# its shared-mailbox twin) and five stacks: Business Central Team Members alone, the Microsoft 365
# E3 Hub spelling alone (a mailbox suite the catalogue cannot see into), the Teams Commercial
# trial alone (a trial-named licence), and Microsoft 365 E3 beside the Team Members licence and
# beside Enterprise Mobility + Security and the Team Members licence (070's duplicate beside an
# unmapped licence); 2026-10-08 (the Teams Premium
# part number M365_TEAMS_PREMIUM) added Microsoft 365 E3 beside it and Business Premium beside
# it and Microsoft 365 Copilot Business (two stacks, no new shape); 2026-10-06 (Power BI Pro
# switched off on Microsoft 365 E5) added the plan off on the suite and on both the suite and a
# standalone Power BI Pro (two traits; four shapes: an active member, the same with both off, and
# the two Power BI activity-log seats), and Microsoft 365 E5 beside Power BI Pro and beside
# Premium Per User (two stacks); 2026-10-05 (the downgrades
# beside the forward-only reclaim) added mailboxes that forward all their mail externally: seven
# members (email-only, with a measured archive, dormant, with a Mac activation, an idle Cloud PC,
# a Power BI licence with no events, a stale device) and two guests (one with a large mailbox;
# nine shapes); 2026-10-04 (the guest review
# beside the legacy-protocol replacement) added the licensed guest on POP3 only: plain, with an
# external forward, on litigation hold, with an archive and using Office on the web (five shapes);
# 2026-10-04 named the web app on
# the three web shapes 130 and 135 read and added an Outlook-on-the-web-only forward (one shape);
# 2026-10-03 (the #329 review round) added a Teams Rooms licence beside Microsoft 365 F3 and F5
# Compliance (one stack; its blocked-room shape is the roomAutoExpDisabled below);
# 2026-10-03 (the archiving add-on beside its base) added a room with an auto-expanding archive
# and sign-in blocked, with its switched-off twin, the add-on on Exchange Online Kiosk and beside
# Teams Rooms Standard, and the base's Exchange plan switched off (one trait, two shapes);
# 2026-10-03 (EffectiveSkuSet per licence) added Office 365 E3 and Microsoft 365 E3/E5 with their
# own Exchange plan off on the seat classes that read the mailbox and archive tokens (eleven
# shapes), a plan two held licences carry switched off on one of them -- Entra ID P1, Defender for
# Office 365, Teams (six traits, twenty-two shapes, two of them the twins) -- tenant-wide
# Conditional Access (one trait), and Business Premium beside EMS and beside Office 365 E3 (two
# stacks); 2026-10-03 (the tenant-data op) added an idle and a low-use Cloud PC and a complete
# Power BI activity log without and with the seat's view-only events (four shapes), and Microsoft
# 365 E3 beside a Cloud PC, Power BI Pro, Premium Per User and both Power BI licences (four
# stacks); 2026-10-03 (the opposite-
# Exchange-routes follow-up) added six POP3-only shapes: Office used on a phone only, Outlook on
# the web only, Cloud PC connected hours, Power BI report views, Power BI events with no viewer
# or author role, and a dormant external forward; then four member forward-only mailboxes for
# 135's own activity gates: Office on the web with POP3 and with no legacy protocol, Cloud PC
# hours, and a phone-only control; 2026-10-03 (later) added Plan 1
# beside F5 Compliance and the archiving add-on (one stack); 2026-10-03 added a room on its own,
# oversized, with an unmeasured size and with an auto-expanding archive (four shapes), and the
# licences whose bundle rows were checked against Microsoft's service plan list that day: the three
# Teams Rooms licences beside a suite and beside the Exchange plans, Microsoft 365 Business
# Premium Donation alone and beside the plans Business Premium carries, and Microsoft 365 Security
# and Compliance for Firstline Workers beside the security plans it carries (seventeen stacks);
# 2026-10-03 also added the frontline compliance add-ons that carry Exchange Online Archiving
# (nine stacks) and their archive plan switched off (one trait, five shapes); 2026-10-03 (the
# opposite-Exchange-routes rounds 2-3) added a member legacy-protocol mailbox with an external
# forward and Microsoft 365 E3 beside four standalone Defender add-ons; 2026-10-03 also added the
# archive switched off on both Office 365 E3 and the archive add-on, and the mailbox on both
# Business Premium and a standalone Plan 2 (one shape each); 2026-10-02 (the opposite-Exchange-
# routes round 1) added a POP3-only account using Office on the web, one with a stale Intune
# device, four Business Standard / Business Basic stacks and Microsoft 365 E3 beside a per-device
# Intune licence; 2026-10-02 (later) added a suite's own Exchange or SharePoint plan and a
# standalone Plan 2's switched off (four shapes), Plan 1 switched off on both Business Premium and
# the standalone (one shape) and Office 365 E3 beside a standalone Plan 1, Plan 2 and SharePoint
# Plan 1 and under Microsoft 365 E5 (four stacks), for 070's per-licence map; 2026-10-02 also
# added a mailbox the Exchange sweep did not return and a desktop user with a cloud archive for
# an on-premises mailbox (one shape each) and
# Business Premium's own
# Exchange plan switched off (one shape); 2026-10-01 added the switched-off
# service plan (_DisabledPlans, with the ServicePlans table) on the archive plans and a standalone
# Plan 1, its twenty-three shapes, and the archive add-on and a standalone Plan 1 beside Business
# Premium; 2026-09-06 added the three
# nonGuestSharedMbx* shapes, six add-on stacks, two unpriced-suite stacks, the priced Teams
# Phone twin and the mixed priced/unpriced premium stack; 2026-09-07 added the two
# P2-bundling-suite + standalone P2 + Governance stacks, the seven guest MAILBOX-FACT
# shapes (hold, oversized, bounded archive, auto-expanding archive, unmeasured size, and the
# B2B-invited guest with and without Conditional Access), then the four ways an invited
# mailbox is NOT idle (measured mail activity, a forwarding address, no per-user row in the
# activity report, a legal hold) and the four mailbox FACTS crossed with the invitation
# (bounded archive, auto-expanding archive, unmeasured size, oversized) so the replacement
# mailbox plan 125-GuestReview prices is exercised on every fact that chooses it, on an
# internal guest and on an invited one alike; and the member shared mailbox that is
# oversize in both Conditional Access and Defender for Office 365 scope, the only shape
# that reaches 025-NonHumanPremium's Entra ID P1 netting leg; 2026-09-09 added measured
# Exchange report rows and client-use shapes, including POP-only accounts, plus the three
# Exchange stack pairings needed to exercise legacy-protocol and bundle ownership; 2026-09-09
# added measured guest archive sizes at zero, below, exactly at and above the strict 50 GB
# native-archive boundary; 2026-09-10 added the member native- and expanded-entitlement
# archive-warning threshold shapes, plus archive measurements for disabled, never-signed-in,
# and dormant member accounts. Every seat is
# synthetic and lives at contoso.com. Extend it by adding a trait, a shape or a stack, and
# 2026-09-10 added eight measured Exchange archive shapes and two archive-provider stacks
# for issue #274. Issue #277 adds
# the measured-zero and confirmed-absence routes for the retained Plan 1 plus archive add-on
# stack, then a stale-zero archive shape and E1 plus modern Archiving pairing that exercise
# the 205 provider-claim boundary and 190 same-tier conservative withholding. Issue #278
# adds the failed archive-size read with stale negative presence flags so the Kiosk target's
# fail-closed arm is reachable; its cross-premises twin keeps recipient-only archive evidence
# on the archive-safe Frontline path. 2026-10-01 added Business Premium beside the part number a
# tenant reported for Microsoft 365 Copilot Business and beside the free Dynamics 365 Marketing
# user licence, and an identity-only suite beside each of two licences declared free that day
# (103 shapes x 109 stacks x 2 families x 2 PstnData states).
# 2026-10-01 also added the first ADMIN seats: five dormant member shapes (received-only
# mail, a recent non-interactive sign-in, the Directory Synchronization Accounts role, and the
# two controls) for 040-Dormant's DORMANT_ADMIN hand-off -- 108 shapes. Nothing here is read by
# the audit itself.
#
# THE SIZE LIMIT. THIS FILE IS PAST THE DEFAULT SIZE CAP OF Import-PowerShellDataFile, SO IT LOADS ONLY WITH -SkipLimitCheck AND EVERY LOADER PASSES IT (a switch since
# PowerShell 7.2, which tools/Invoke-SeatSweep.ps1 and tools/SeatSweep.Worker.ps1 declare; Microsoft documents the default cap as 500 keys and a maximum of 5000 AST nodes).
# Measured 2026-10-24 on pwsh 7.6.4, the file's unit is one for every key, one for every scalar value (a string, a number, $true, $false) and one more for every non-empty
# array on top of its elements; an empty array or table, a comment and a blank line cost nothing; a file of 4,999 units loads and one of 5,000 is refused. The Copilot identity
# fix left the file 9 units under the cap and the 58.6 GB mailbox pair spent 8 of them (4,998 units, room for one more); the Power Apps review card (PR 4 of the audit-log
# lane: two traits, sixteen shapes and one stack, 181 units) took it to 5,179, 180 over the largest size that loads. A load without the switch therefore fails now, with an
# error that does not name the cause: "Cannot generate a PowerShell object for a ScriptBlock evaluating dynamic expressions", followed by the whole file. The switch lifts
# the size cap only: the file is still read as data and never run (measured 2026-10-24 on pwsh 7.6.4:
# a data file holding a command or a subexpression is refused with the switch too, and nothing in it ran). tests/SeatSweep.Tests.ps1 fails by name on any
# Import-PowerShellDataFile call in tools/ or tests/ without the switch (the readers of other, small data files are listed there) and sweeps a copy grown far past the
# cap end to end, so a new loader of this file passes the switch too.
#
# A TRAIT KEY THE SWEPT TREE'S CLASS DOES NOT DECLARE IS SKIPPED THERE, not fatal: the
# worker leaves the property at its class default, records the key under the run's
# grid.unsupportedTraitKeys, and the orchestrator prints it. That is what lets a grid built
# for a [UserContext] field this release adds be swept against a baseline that predates the
# field (the b2bInvited trait against v0.9.220) -- the baseline seat is then the same seat
# without the fact, which is exactly what the baseline knew. tests/SeatSweep.Tests.ps1's
# structure pins still require every key to be a property of the CURRENT class, so a typo
# cannot hide behind the skip.
#
# RemovalTags mirrors the same-seat matrix guard's typed $ssmRemovalTags in
# tests/Scenarios.Tests.ps1 -- the guard is the policy holder, and tests/SeatSweep.Tests.ps1
# fails when the two lists drift.
@{
    # -- the tenant-level axes --
    Families = @('Enterprise', 'Business')
    PstnData = @($true, $false)

    # -- the base seat: New-BaseUserContext plus the matrix guard's New-SsmCtx additions --
    # CaPolicies / RiskPolicies / MdoPolicyCoverage are '' by contract (BF-126: the class default
    # is $null and `$null -ne ''` is true, so an unset field runs every policy gate's in-scope
    # branch); ForwardingTarget likewise (135 fires on the null default). 1500 MB reaches
    # 205-ExchangeKiosk's 2 GB ceiling; both entitlement flags are stated because 090 and
    # 275/205 read them and neither fires on the empty default.
    Base = @{
        UPN                    = 'testuser@contoso.com'
        IsLicensed             = $true
        IsAccountEnabled       = $true
        SignInDataLoaded       = $true
        LastSignIn             = '2025-03-01'
        DaysSinceSignIn        = 10
        CaPolicies             = ''
        RiskPolicies           = ''
        MdoPolicyCoverage      = ''
        MailboxType            = 'UserMailbox'
        MailboxLocation        = 'Cloud'
        MailboxSizeMB          = 1500
        HasExchangeEntitlement = $true
        HasTeamsEntitlement    = $true
        ForwardingTarget       = ''
        # Audit finding 27 (2026-12-03): the base seat is fully measured -- a matched OneDrive usage row with an explicit zero in both cells. A seat without
        # a usage row is the trait odNoRow (scenario 256 and the E3 to E1 routes keep their booking there and add the disclosure sentence).
        ODUsage                = @{ 'Storage Used (Byte)' = '0'; 'File Count' = '0' }
        ODUsedBytes            = 0
        ODFileCount            = 0
        # Audit finding 36: a measured No. The production default is $null (not measured), which adds a disclosure to every move that loses the right.
        SharedComputerActivated = $false
    }

    # -- the tenant: New-TestTenantContext's defaults (SkuData is injected by the worker) --
    Tenant = @{
        AvailableData             = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
        ReportPeriod              = 'D90'
        InactiveSignInDays        = 30
        MdoCoverageChecked        = $true
        BusinessFamilyProvisioned = 0
        UserDisabledPlansMap      = @{}
        ExoConnected              = $true
        CaDataLoaded              = $true
        ManagedDevicesLoaded      = $true
        # A completed Exchange DLP policy read with no policies (audit finding 37): an unread one holds every removal that
        # takes the only right away, and the sweep would then see no booked removal. The dlp* traits below set the other states.
        ComplianceData            = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicyCount = 0; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{}; DlpIdentityUpns = @('testuser@contoso.com') }
        # A read tenant without Azure Virtual Desktop (audit finding 17, second part): an unread one holds every move from a plan that carries its
        # access rights, and the sweep would then see no booked move. The avd* traits below set the other states.
        AvdEvidence               = @{ Loaded = $true; AppPresent = $false }
        E1ToBasicEligible         = $true
        E3ToBpEligible            = $true
        AppsEntToBizEligible      = $true
        BusinessFamilyConsumed    = 0
    }
    # -- added when the PstnData axis is on (New-AuthoritativePstnTenant); the worker also adds
    #    the 'PstnData' token to AvailableData. The profile is keyed by Base.UPN. --
    TenantWithPstn = @{
        PstnCallProfile           = @{ 'testuser@contoso.com' = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
        PstnDataComplete          = $true
        PstnDirectRoutingLoaded   = $true
        PstnDirectRoutingComplete = $true
        PstnWindowDays            = 90
    }

    # -- traits: the prototype's scriptblocks as property bags --
    # Supplemental controls use one explicit stack per profile and measured PSTN.
    # Shared fields and markers apply to both trees. Only the evidence view is new.
    ScopeCount = 396
    ScopeProfiles = @{
        '025' = @{ Stack='SPE_E3'; Traits='sharedMbx bigMbx'; Sets=@('Routes','Roles') }
        '050' = @{ Stack='SPE_E3'; Traits='scopeQuiet'; Sets=@('Routes','Roles') }
        '080' = @{ Stack='SPE_E3'; Traits='otherActivity scopeWeb'; Sets=@('Routes','Roles') }
        '110' = @{ Stack='EXCHANGESTANDARD'; Traits='active'; Sets=@('Routes','Roles', 'Holders') }
        '125' = @{ Stack='SPE_E3'; Traits='active guest'; Sets=@('Routes','Roles', 'Holders') }
        '200' = @{ Stack='AAD_PREMIUM_P2'; Traits='active'; Sets=@('Routes','Roles', 'Dependencies') }
        '255' = @{ Stack='SPE_E3'; Traits='otherActivity scopeWide'; Sets=@('Routes','Roles') }
        '256' = @{ Stack='Microsoft_365_E3_(no_Teams)'; Traits='emailOnly bigMbx'; Sets=@('Routes','Roles') }
        '260' = @{ Stack='SPB'; Traits='otherActivity scopeDesktop'; Sets=@('Routes','Roles') }
        Boundary = @{ Stack='O365_BUSINESS_PREMIUM+M365EDU_A3_FACULTY'; Traits='sharedMbx bigMbx'; Sets=@('Shared') }
        Unpriced = @{ Stack='AAD_PREMIUM_P2+M365EDU_A3_FACULTY'; Traits='sharedMbx bigMbx'; Sets=@('Shared') }
        Offset = @{ Stack='SPE_E3'; Traits='sharedMbx bigMbx guest'; Sets=@('Shared') }
        StepUp = @{ Stack='SPE_E3+AAD_PREMIUM_P2+ENTRA_ID_GOVERNANCE'; Traits='otherActivity scopeDesktop'; Sets=@('Claims') }
        Basic = @{ Stack='EXCHANGESTANDARD+O365_BUSINESS'; Traits='otherActivity scopeBundle'; Sets=@('Claims'); Family='Business' }
        Standard = @{ Stack='EXCHANGESTANDARD+OFFICESUBSCRIPTION'; Traits='otherActivity scopeBundle'; Sets=@('Claims'); Family='Business' }
    }
    ScopeSets = @{
        Routes = @('Clear','Confirmed','ConfirmedScoped','In','Out','ScopedIn','ScopedOut','RiskIn','RiskOut',
            'ScopedRiskIn','ScopedRiskOut','ConfirmedRisk','ConfirmedScopedRisk','Unavailable',
            'MixedIn','MixedScoped','MixedRisk','MixedScopedRisk','MixedConfirmed','MixedUnavailable','MixedOut','MixedRiskOut')
        Dependencies = @('Pim','Governance')
        Shared = @('Clear','ScopedIn','ScopedOut')
        Claims = @('Clear','High','Low','ShortOut','LowShortOut','ShortRiskOut','LowShortRiskOut','Pim','Governance')
        Roles = @('RoleOut','RoleIn','RoleRiskOut','RoleRiskIn','ShortOut','ShortIn','ShortRiskOut','ShortRiskIn',
            'LowShortOut','LowShortIn','LowShortRiskOut','LowShortRiskIn','LowRoleOut','LowRoleIn','LowRoleRiskOut','LowRoleRiskIn'
        )
        Holders = @('HolderIn','HolderOut','HolderRiskIn','HolderRiskOut','LowHolderIn','LowHolderOut','LowHolderRiskIn','LowHolderRiskOut')
    }
    ScopeModes = @{
        Clear='scopeClear'
        Confirmed='caTenantWide scopeConfirmed'
        ConfirmedScoped='ca scopeConfirmed'
        ConfirmedRisk='riskCredit scopeConfirmed'
        ConfirmedScopedRisk='riskCredit riskScoped scopeConfirmed'
        In='gapGeneral unknownGeneral'
        Out='caTenantWide gapGeneral excludeGeneral'
        ScopedIn='gapGeneral gapScoped unknownScopedGeneral'
        ScopedOut='ca gapGeneral gapScoped excludeScopedGeneral'
        RiskIn='gapRisk unknownRisk'
        RiskOut='riskCredit gapRisk excludeRisk'
        ScopedRiskIn='gapRisk gapScopedRisk unknownScopedRisk'
        ScopedRiskOut='riskCredit riskScoped gapRisk gapScopedRisk excludeScopedRisk'
        Unavailable='listFailure scopeUnavailable'
        MixedOut='roleAllOpen ca gapGeneral gapScoped gapRisk mixedOutGeneral'
        MixedRiskOut='roleLowOpen riskCredit riskScoped gapGeneral gapRisk gapScopedRisk mixedOutRisk'
        MixedIn='roleAllOpen gapGeneral gapRisk mixedGeneral'
        MixedScoped='roleLowOpen gapGeneral gapScoped gapRisk mixedScopedGeneral'
        MixedRisk='roleAllOpen gapGeneral gapRisk mixedRisk'
        MixedScopedRisk='roleLowOpen gapGeneral gapRisk gapScopedRisk mixedScopedRisk'
        MixedConfirmed='roleAllOpen gapGeneral riskCredit gapScopedRisk mixedConfirmed'
        MixedUnavailable='roleLowOpen listFailure scopeUnavailable'
        High='highGap scopeClear'
        Low='lowGap scopeClear'
        Pim='pimGap scopeClear'
        Governance='govUnknownDiscovery scopeClear'
        RoleIn='highGap generalRoleGap roleGeneralInclusion'
        RoleOut='highGap generalRoleGap roleGeneralExclusion'
        RoleRiskIn='highGap riskRoleGap roleRiskInclusion'
        RoleRiskOut='highGap riskRoleGap roleRiskExclusion'
        ShortIn='highGap generalRoleGap roleGeneralInclusion'
        ShortOut='highGap generalRoleGap ca roleGeneralExclusion'
        ShortRiskIn='highGap riskRoleGap roleRiskInclusion'
        ShortRiskOut='highGap riskRoleGap riskCredit riskScoped roleRiskExclusion'
        HolderIn='admin scopePrivileged ca scopeConfirmed'
        HolderOut='admin scopePrivileged scopeClear'
        HolderRiskIn='admin scopePrivileged riskCredit riskScoped scopeConfirmed'
        HolderRiskOut='admin scopePrivileged scopeClear'
        LowRoleIn='lowGap generalRoleGap roleGeneralInclusion'
        LowRoleOut='lowGap generalRoleGap roleGeneralExclusion'
        LowRoleRiskIn='lowGap riskRoleGap roleRiskInclusion'
        LowRoleRiskOut='lowGap riskRoleGap roleRiskExclusion'
        LowShortIn='lowGap generalRoleGap roleGeneralInclusion'
        LowShortOut='lowGap generalRoleGap ca roleGeneralExclusion'
        LowShortRiskIn='lowGap riskRoleGap roleRiskInclusion'
        LowShortRiskOut='lowGap riskRoleGap riskCredit riskScoped roleRiskExclusion'
        LowHolderIn='admin scopeLow ca scopeConfirmed'
        LowHolderOut='admin scopeLow scopeClear'
        LowHolderRiskIn='admin scopeLow riskCredit riskScoped scopeConfirmed'
        LowHolderRiskOut='admin scopeLow scopeClear'
    }

    Traits = @{
        scopeDefaults = @{ _Tenant=@{ AdminRolesLoaded=$true; AdminRolesComplete=$true; PimDataLoaded=$true; ExoDataPopulated=$true } }
        scopeQuiet = @{ DaysSinceSignIn=8; MailboxSizeMB=10; Email=@{ 'Send Count'=0; 'Receive Count'=0; 'Read Count'=0; 'Meeting Created Count'=0; 'Meeting Interacted Count'=0 } }
        scopeWeb = @{ TeamsUsesWeb=$true; MailboxSizeMB=100; ODStorageMB=0; ArchiveSizeMB=0 }
        scopeBundle = @{ EmailSend=40; EmailReceive=300; EmailRead=200; EmailTotal=540; MailboxSizeMB=1500; _Tenant=@{ BusinessFamilyConsumed=10 } }
        scopeWide = @{ MailboxSizeMB=46000 }
        scopeDesktop = @{ TeamsUsesDesktop=$true; MailboxSizeMB=10 }
        scopePrivileged = @{ AdminPrivilegeLevel='High' }
        scopeLow = @{ IsLowPrivAdmin=$true; AdminPrivilegeLevel='Low'; AdminRoles='Reader'; AdminRolesDisplay='Reader' }
        riskCredit = @{ RiskPolicies='Risk control' }
        riskScoped = @{ MatchedScopedRiskPolicy=$true }
        listFailure = @{ _Tenant=@{ CaDataLoaded=$false }; _ScopeMarkers=@('EntraCA') }
        pimGap = @{ _Tenant=@{ PimDataLoaded=$false } }
        gapGeneral = @{ _ScopeMarkers=@('EntraCAGeneral') }
        gapScoped = @{ _ScopeMarkers=@('EntraCAScopedGeneral') }
        gapRisk = @{ _ScopeMarkers=@('EntraCARisk') }
        gapScopedRisk = @{ _ScopeMarkers=@('EntraCAScopedRisk') }
        highGap = @{ _ScopeMarkers=@('AdminRoles','AdminRolesHighPriv') }
        lowGap = @{ _ScopeMarkers=@('AdminRoles') }
        generalRoleGap = @{ _ScopeMarkers=@('EntraCARoles','EntraCAGeneral','EntraCAScopedGeneral') }
        riskRoleGap = @{ _ScopeMarkers=@('EntraRiskCARoles','EntraCARisk','EntraCAScopedRisk') }
        scopeClear = @{ _Scope=@{} }
        scopeConfirmed = @{ _Scope=@{} }
        scopeUnavailable = @{ _Scope=@{ General='PolicyList'; Risk='PolicyList'; ScopedGeneral='PolicyList'; ScopedRisk='PolicyList' } }
        unknownGeneral = @{ _Scope=@{ General='DirectInclusion' } }
        unknownScopedGeneral = @{ _Scope=@{ General='DirectInclusion'; ScopedGeneral='DirectInclusion' } }
        unknownRisk = @{ _Scope=@{ Risk='DirectInclusion' } }
        unknownScopedRisk = @{ _Scope=@{ Risk='DirectInclusion'; ScopedRisk='DirectInclusion' } }
        excludeGeneral = @{ _Scope=@{ General='DirectExclusion' } }
        excludeScopedGeneral = @{ _Scope=@{ General='DirectExclusion'; ScopedGeneral='DirectExclusion' } }
        excludeRisk = @{ _Scope=@{ Risk='DirectExclusion' } }
        excludeScopedRisk = @{ _Scope=@{ Risk='DirectExclusion'; ScopedRisk='DirectExclusion' } }
        roleGeneralExclusion = @{ _Scope=@{ General='RoleExclusion'; ScopedGeneral='RoleExclusion' } }
        roleGeneralInclusion = @{ _Scope=@{ General='RoleInclusion'; ScopedGeneral='RoleInclusion' } }
        roleRiskExclusion = @{ _Scope=@{ Risk='RoleExclusion'; ScopedRisk='RoleExclusion' } }
        roleRiskInclusion = @{ _Scope=@{ Risk='RoleInclusion'; ScopedRisk='RoleInclusion' } }
        mixedOutGeneral = @{ _Scope=@{ General=@('DirectExclusion','RoleInclusion'); ScopedGeneral='DirectExclusion'; Risk='RoleInclusion' } }
        mixedOutRisk = @{ _Scope=@{ Risk=@('DirectExclusion','RoleInclusion'); ScopedRisk='DirectExclusion'; General='RoleInclusion' } }
        mixedGeneral = @{ _Scope=@{ General=@('DirectInclusion','RoleInclusion'); Risk='RoleInclusion' } }
        mixedScopedGeneral = @{ _Scope=@{ General=@('DirectInclusion','RoleInclusion'); ScopedGeneral='DirectInclusion'; Risk='RoleInclusion' } }
        mixedRisk = @{ _Scope=@{ Risk=@('DirectInclusion','RoleInclusion'); General='RoleInclusion' } }
        mixedScopedRisk = @{ _Scope=@{ Risk=@('DirectInclusion','RoleInclusion'); ScopedRisk='DirectInclusion'; General='RoleInclusion' } }
        mixedConfirmed = @{ _Scope=@{ General='RoleInclusion'; ScopedRisk='RoleInclusion' } }
        legacyPop = @{ EmailApp = @{ 'POP3 App' = 'True' }; EmailClientsStr = 'POP3' }
        # Audit finding 10: the email app usage report dates IMAP use beside Outlook on the web. A kiosk mailbox has no IMAP access.
        imapDated = @{ EmailApp = @{ 'IMAP4 App' = '2026-11-20'; 'Outlook For Web' = '2026-11-20' }; EmailClientsStr = 'IMAP4; OWA' }
        exchangeRows = @{ Mailbox = @{ 'User Principal Name' = 'testuser@contoso.com' }; Email = @{ 'User Principal Name' = 'testuser@contoso.com' }; EmailIntensity = 'Low' }
        otherActivity = @{ HasAnyActivity = $true; TeamsTotal = 80; TeamsChatMsg = 40; SPTotal = 10; UsesWeb = $true }
        outlookClient = @{ UsesOutlookDesktop = $true }
        readOnlyEmail = @{ EmailRead = 20; HasAnyActivity = $true; UsesWeb = $true }
        guest     = @{ IsGuest = $true; UserType = 'Guest'; IsGuestWithLicense = $true }
        ca        = @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true }
        mdo       = @{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' }
        noMbx     = @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
        # Audit finding 32: three recorded PSTN calls, and Microsoft 365 E5 with its own Phone System plan switched off.
        pstnCalls  = @{ _PstnCalls = @{ Domestic = 3 } }
        disE5Phone = @{ _DisabledPlans = @{ 'SPE_E5' = @('MCOEV') } }
        emailOnly = @{ HasTeamsEntitlement = $false; EmailSend = 50; EmailReceive = 100; EmailTotal = 150; HasAnyActivity = $true }
        active    = @{ TeamsTotal = 80; TeamsChatMsg = 40; EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500; ODTotal = 50; SPTotal = 50; HasAnyActivity = $true; UsesDesktop = $true; UsesWeb = $true; TeamsUsesDesktop = $true }
        webOnly   = @{ HasTeamsEntitlement = $false; UsesWeb = $true; M365App = $true; EmailSend = 20; EmailReceive = 80; EmailTotal = 100; HasAnyActivity = $true }
        # Audit finding 36: the account's own reading, and the report as a whole ($null and no marker = no row the audit may read as No).
        sharedYes         = @{ SharedComputerActivated = $true }
        sharedUnread      = @{ SharedComputerActivated = $null; SharedActivationUnreadable = $true }
        sharedNotMeasured = @{ SharedComputerActivated = $null; SharedActivationUnreadable = $false }
        windowsApps       = @{ HasWindowsAppUsage = $true }
        mac       = @{ ActivatedPlatforms = 'Mac, iOS'; _MacActivation = $true }
        dormant   = @{ IsDormant = $true; LastSignIn = '2025-01-01'; DaysSinceSignIn = 200 }
        never     = @{ LastSignIn = ''; DaysSinceSignIn = ''; DaysSinceAccountCreated = 400 }
        # 2026-11-22: a creation date Entra's sign-in records cover whole (on or after 1 May 2020), which is what closes 160-RoomEquipment's 'no sign-in record ever' state on an enabled room.
        created2024 = @{ AccountCreatedDate = '2024-01-15'; DaysSinceAccountCreated = 400 }
        disabled  = @{ IsAccountEnabled = $false }
        bigData   = @{ MailboxSizeMB = 20000; ODStorageMB = 60000; ODUsage = @{ 'Storage Used (Byte)' = '62914560000'; 'File Count' = '100' }; ODUsedBytes = 62914560000; ODFileCount = 100 }
        bigOd     = @{ ODStorageMB = 60000; ODUsage = @{ 'Storage Used (Byte)' = '62914560000'; 'File Count' = '100' }; ODUsedBytes = 62914560000; ODFileCount = 100 }
        od5g      = @{ ODStorageMB = 5000; ODUsage = @{ 'Storage Used (Byte)' = '5242880000'; 'File Count' = '100' }; ODUsedBytes = 5242880000; ODFileCount = 100 }
        # Audit finding 26 (2026-12-02): the OneDrive usage row as scenario 256 reads it through Helpers' Get-LoaOneDriveStorageState -- the row itself (a
        # dictionary here; its two columns present), the raw bytes and the file count. A seat with none of these traits has NO usage row: 256 keeps its
        # booking there and adds its disclosure sentence. ODUsedBytes does not exist on a tree from before the finding (recorded as unsupported, never
        # thrown), which is why these are traits and not Base keys. Since audit finding 27 the Base seat carries the measured-zero row (odEmpty restates it)
        # and the no-row seat is the trait odNoRow.
        odNoRow        = @{ ODUsage = $null; ODUsedBytes = $null; ODFileCount = $null }
        # Audit finding 27: the boundary of Office 365 E1's standard 1 TB allowance (1,099,511,627,776 bytes) for the E3 to E1 routes (190 and 255): one byte
        # under and exactly at it fit, one byte over and 2 TB do not; a row without the bytes column carries no measurement for anyone (the booking stands).
        od1TbLess1     = @{ ODUsage = @{ 'Storage Used (Byte)' = '1099511627775'; 'File Count' = '100' }; ODUsedBytes = 1099511627775; ODFileCount = 100; ODStorageMB = 1048576 }
        od1Tb          = @{ ODUsage = @{ 'Storage Used (Byte)' = '1099511627776'; 'File Count' = '100' }; ODUsedBytes = 1099511627776; ODFileCount = 100; ODStorageMB = 1048576 }
        od1TbPlus1     = @{ ODUsage = @{ 'Storage Used (Byte)' = '1099511627777'; 'File Count' = '100' }; ODUsedBytes = 1099511627777; ODFileCount = 100; ODStorageMB = 1048576 }
        od2Tb          = @{ ODUsage = @{ 'Storage Used (Byte)' = '2199023255552'; 'File Count' = '100' }; ODUsedBytes = 2199023255552; ODFileCount = 100; ODStorageMB = 2097152 }
        odNoBytesColumn = @{ ODUsage = @{ 'File Count' = '5' }; ODUsedBytes = $null; ODFileCount = 5; ODStorageMB = 0 }
        odEmpty        = @{ ODUsage = @{ 'Storage Used (Byte)' = '0'; 'File Count' = '0' }; ODUsedBytes = 0; ODFileCount = 0; ODStorageMB = 0 }
        odOneByte      = @{ ODUsage = @{ 'Storage Used (Byte)' = '1'; 'File Count' = '0' }; ODUsedBytes = 1; ODFileCount = 0; ODStorageMB = 0 }
        od50g          = @{ ODUsage = @{ 'Storage Used (Byte)' = '53687091200'; 'File Count' = '1204' }; ODUsedBytes = 53687091200; ODFileCount = 1204; ODStorageMB = 51200 }
        od1k           = @{ ODUsage = @{ 'Storage Used (Byte)' = '1000'; 'File Count' = '2' }; ODUsedBytes = 1000; ODFileCount = 2; ODStorageMB = 0 }
        odBlankBytes   = @{ ODUsage = @{ 'Storage Used (Byte)' = ''; 'File Count' = '0' }; ODUsedBytes = $null; ODFileCount = 0; ODStorageMB = 0 }
        odFilesNoBytes = @{ ODUsage = @{ 'Storage Used (Byte)' = ''; 'File Count' = '5' }; ODUsedBytes = $null; ODFileCount = 5; ODStorageMB = 0 }
        odBytesNoFiles = @{ ODUsage = @{ 'Storage Used (Byte)' = '4096'; 'File Count' = '' }; ODUsedBytes = 4096; ODFileCount = $null; ODStorageMB = 0 }
        sharedMbx = @{ IsSharedMailbox = $true; MailboxType = 'SharedMailbox'; LastSignIn = ''; DaysSinceSignIn = ''; EmailReceive = 300; EmailTotal = 300; HasAnyActivity = $true }
        # 2026-10-12, applied AFTER sharedMbx: the shared mailbox that receives nothing and shows no workload
        # activity. Every shared-mailbox shape above carries mail, so 100 reached its watchlist on all of
        # them and never its reclaim arm -- the seat where the Copilot cost was booked beside 020's removal
        # (PR #356's filed class) had no row on the grid.
        idleMbx   = @{ EmailReceive = 0; EmailTotal = 0; HasAnyActivity = $false }
        # Audit finding 01: 'hold' is a MEASURED litigation hold, the case every earlier hold shape meant. The three
        # traits after it are the other things a mailbox marker can be; a tree from before the evidence fields reads
        # all four as the bare hold flag (the keys are skipped and named), which is what it collected.
        hold      = @{ IsLitigationHold = $true; HoldEvidenceState = 'Affirmative'; HoldEvidenceKinds = @('LitigationHold') }
        holdEDiscovery = @{ IsLitigationHold = $true; HoldEvidenceState = 'Affirmative'; HoldEvidenceKinds = @('eDiscovery') }
        holdExclusion  = @{ IsLitigationHold = $true; HoldEvidenceState = 'Exclusion' }
        holdUnresolved = @{ IsLitigationHold = $true; HoldEvidenceState = 'Ambiguous' }
        bigMbx    = @{ MailboxSizeMB = 60000 }
        # 2026-10-01: above 90% of the 100 GB Business mailbox (92,160 MB), so 170's mailbox
        # warning fires on Business Premium too -- bigMbx sits below that line.
        nearQuotaMbx = @{ MailboxSizeMB = 95000 }
        # 2026-09-07, the mailbox facts that choose a replacement plan (Helpers'
        # Get-MailboxReplacementPlan): a bounded archive read the two-field way 130/205
        # read it, an auto-expanding one on top of it, and a size the mailbox-usage report
        # never returned (null WITH the MailboxUsage token -- the RC2 unmeasured state;
        # null WITHOUT the token is measured-absent and is not a trait here).
        archive        = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active' }
        archiveMeasured0     = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 0 }
        archiveMeasuredStale0 = @{ MailboxHasArchive = 'No'; HasArchiveMailbox = $false; ArchiveStatus = 'None'; HasCrossPremisesArchive = $false; AutoExpandingArchive = $false; ArchiveSizeMB = 0; MissingDataSources = @() }
        archiveReadFailed    = @{ MailboxHasArchive = 'No'; HasArchiveMailbox = $false; ArchiveStatus = 'None'; HasCrossPremisesArchive = $false; AutoExpandingArchive = $false; MissingDataSources = @('ArchiveSize') }
        archiveCrossPremises = @{ MailboxHasArchive = 'No'; HasArchiveMailbox = $false; ArchiveStatus = 'None'; HasCrossPremisesArchive = $true; AutoExpandingArchive = $false; MissingDataSources = @('ArchiveSize') }
        archiveConfirmedAbsent = @{ MailboxHasArchive = 'False'; HasArchiveMailbox = $false; ArchiveStatus = 'None'; HasCrossPremisesArchive = $false; MissingDataSources = @() }
        archiveMeasuredBelow = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 51199 }
        archiveMeasuredExact = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 51200 }
        archiveMeasuredAbove = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 51201 }
        # Scenario 170's archive warning is driven by a measured archive reading and an
        # independently derived entitlement, not by the primary mailbox size. Keep one
        # native and one expanded threshold shape in the tracked grid so a future provider
        # mapping change cannot make the warning population silently unreachable.
        archiveWarningNative   = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 46080 }
        archiveWarningExpanded = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; ArchiveSizeMB = 92160 }
        # A trusted archive-size reading is independently useful even if legacy presence
        # flags lag; these shapes keep each consumer's disclosure path reachable.
        archiveMeasured = @{ ArchiveSizeMB = 1536 }
        autoExp        = @{ HasArchiveMailbox = $true; ArchiveStatus = 'Active'; AutoExpandingArchive = $true }
        sizeUnmeasured = @{ MailboxSizeMB = $null; MissingDataSources = @('MailboxUsage') }
        # 2026-10-02: the Exchange mailbox sweep ran but did not return this mailbox (no
        # mailbox type, while the mailbox-usage report shows one) -- Test-ExoDataVerified's
        # per-user leg, so every hold and archive fact reads as unverified for this seat only.
        exoMissed      = @{ MailboxType = '' }
        # A guest INVITED from another organisation (Graph creationType = 'Invitation'): the
        # GUEST can never sign in to the mailbox its licence provisions, so 125 prices no
        # replacement mailbox plan -- but only where that mailbox is also IDLE: no mail
        # activity, no forwarding, no hold, no archive, and the activity actually measured
        # for this account. The b2bActive / b2bFwd / b2bNoRow / b2bHold traits below are the
        # four seats where the leg is KEPT instead.
        b2bInvited     = @{ IsB2BInvitedGuest = $true; ExternalUserState = 'Accepted' }
        # The four ways an invited mailbox is NOT idle, one trait each, so the sweep can see
        # the arm at all: mail this run measured, a forward, the per-user row missing from
        # getEmailActivityUserDetail (the counters then read zero for free -- the round-2
        # defect), and a legal hold. Composed onto the b2bInvited shapes below.
        b2bActive      = @{ EmailSend = 100; EmailReceive = 400; EmailRead = 200; EmailTotal = 500; HasAnyActivity = $true }
        b2bFwd         = @{ ForwardingTarget = 'ext@partner.example'; ForwardingIsExternal = $true }
        b2bNoRow       = @{ MissingDataSources = @('EmailActivity') }
        # 2026-10-10, the three states of a per-user usage report (Helpers' Test-ActivityReportRowAbsent):
        # a positive count, a MEASURED zero (the account has a row and it reads 0: exchangeRows with no
        # mail, or spRow / teamsLow below) and an ABSENT row. UserContext writes the counters as 0 when the
        # row is missing and stamps '<Source>Activity' into MissingDataSources; Get-Intensity puts a
        # total of 0 in 'Low', so an absent email row still reads Low.
        emailNoRow     = @{ Email = $null; EmailIntensity = 'Low'; MissingDataSources = @('EmailActivity') }
        # Audit finding 31: the account's row in the Copilot usage report -- use in an app, use in Edge alone, and only an old date.
        copWord        = @{ CopilotUsage = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Report Refresh Date' = '2026-12-14'; 'Report Period' = '90'; 'Last Activity Date' = '2026-12-10'; 'Word Copilot Last Activity Date' = '2026-12-10'; 'Prompts submitted for All Apps' = '5' } }
        copEdge        = @{ CopilotUsage = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Report Refresh Date' = '2026-12-14'; 'Report Period' = '90'; 'Last Activity Date' = '2026-12-10'; 'Edge Last Activity Date' = '2026-12-10'; 'Prompts submitted for All Apps' = '5' } }
        copOld         = @{ CopilotUsage = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Report Refresh Date' = '2026-12-14'; 'Report Period' = '90'; 'Last Activity Date' = '2025-11-05'; 'Word Copilot Last Activity Date' = '2025-11-05'; 'Prompts submitted for All Apps' = '0' } }
        # The same row with an Excel date that cannot be read beside the Word date.
        copWordBad     = @{ CopilotUsage = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Report Refresh Date' = '2026-12-14'; 'Report Period' = '90'; 'Last Activity Date' = '2026-12-10'; 'Word Copilot Last Activity Date' = '2026-12-10'; 'Excel Copilot Last Activity Date' = 'unreadable'; 'Prompts submitted for All Apps' = '5' } }
        # Audit finding 29: 135 books only on an email report row that gives a measured 0 for sends and for reads, so a forward needs
        # the raw row beside the counters the other traits set. Each goes LAST in its shape. fwdSends and fwdAppSends are the rows of
        # emailOnly (50 / 100) and of webOnly and mobileOnly (20 / 80).
        fwdInbound     = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 7; 'Read Count' = 0 }; EmailSend = 0; EmailReceive = 7; EmailRead = 0; EmailTotal = 7; EmailIntensity = 'Low'; HasAnyActivity = $true }
        fwdZero        = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0 }; EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; EmailIntensity = 'Low' }
        fwdOneSend     = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 1; 'Receive Count' = 7; 'Read Count' = 0 }; EmailSend = 1; EmailReceive = 7; EmailRead = 0; EmailTotal = 8; EmailIntensity = 'Low'; HasAnyActivity = $true }
        fwdOneRead     = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 7; 'Read Count' = 1 }; EmailSend = 0; EmailReceive = 7; EmailRead = 1; EmailTotal = 7; EmailIntensity = 'Low'; HasAnyActivity = $true }
        fwdBlankSend   = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = ''; 'Receive Count' = 0; 'Read Count' = 0 }; EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; EmailIntensity = 'Low' }
        fwdMissingRead = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 7 }; EmailSend = 0; EmailReceive = 7; EmailRead = 0; EmailTotal = 7; EmailIntensity = 'Low'; HasAnyActivity = $true }
        fwdSends       = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 50; 'Receive Count' = 100; 'Read Count' = 0 }; EmailSend = 50; EmailReceive = 100; EmailRead = 0; EmailTotal = 150 }
        fwdAppSends    = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 20; 'Receive Count' = 80; 'Read Count' = 0 }; EmailSend = 20; EmailReceive = 80; EmailRead = 0; EmailTotal = 100 }
        # A Teams web client and no Teams action: active enough that 050 leaves the seat, so 275 speaks beside a held 135.
        fwdTeamsWeb    = @{ TeamsUsesWeb = $true; TeamsPlatStr = 'Web'; HasAnyActivity = $true }
        # Audit finding 28 (what the calendar says of a mailbox): the email report row with its two meeting columns beside the counters it leaves at zero. The
        # other fwd* rows carry no meeting column, which is the missing-header state. Each goes LAST in its shape.
        calZero        = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0; 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 }; EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; EmailIntensity = 'Low' }
        calCreated     = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0; 'Meeting Created Count' = 9; 'Meeting Interacted Count' = 0 }; EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; EmailIntensity = 'Low' }
        calInteracted  = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0; 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 35 }; EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; EmailIntensity = 'Low' }
        calBlank       = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 0; 'Read Count' = 0; 'Meeting Created Count' = ''; 'Meeting Interacted Count' = 0 }; EmailSend = 0; EmailReceive = 0; EmailRead = 0; EmailTotal = 0; EmailIntensity = 'Low' }
        # Audit finding 28, stage 2 (the conversion advice): the same report row for a mailbox that receives 150 messages and sends none, which is what 030 and 040
        # offer to convert to a shared mailbox (the 1,500 MB default mailbox is past their 100 MB bar). Each goes LAST in its shape.
        calConvZero    = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 150; 'Read Count' = 0; 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 0 }; EmailSend = 0; EmailReceive = 150; EmailRead = 0; EmailTotal = 150; EmailIntensity = 'Medium'; HasAnyActivity = $true }
        calConvCreated = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 150; 'Read Count' = 0; 'Meeting Created Count' = 9; 'Meeting Interacted Count' = 0 }; EmailSend = 0; EmailReceive = 150; EmailRead = 0; EmailTotal = 150; EmailIntensity = 'Medium'; HasAnyActivity = $true }
        calConvInteracted = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 150; 'Read Count' = 0; 'Meeting Created Count' = 0; 'Meeting Interacted Count' = 35 }; EmailSend = 0; EmailReceive = 150; EmailRead = 0; EmailTotal = 150; EmailIntensity = 'Medium'; HasAnyActivity = $true }
        # Register items 2 and 5 (cards 030 and 040, 2026-12-25). calConvBlank: the conversion mailbox with a blank meeting cell, which is not a zero;
        # the conversion stays, because a shared mailbox keeps its calendar. niAutomation: the sign-in log reads the account as automation; no shape
        # set that reading before, so no seat reached the branches that decide on it.
        calConvBlank   = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = 0; 'Receive Count' = 150; 'Read Count' = 0; 'Meeting Created Count' = ''; 'Meeting Interacted Count' = 0 }; EmailSend = 0; EmailReceive = 150; EmailRead = 0; EmailTotal = 150; EmailIntensity = 'Medium'; HasAnyActivity = $true }
        niAutomation   = @{ NiSignatureVerdict = 'Automation'; NiEvidence = ' Non-interactive sign-ins come from one application and no device.' }
        # A service account by its sign-in name, with the name in the DLP identity list as the Base seat has its own. Goes LAST in its shape.
        svcName        = @{ UPN = 'svc_scan@contoso.com'; _Tenant = @{ ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicyCount = 0; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{}; DlpIdentityUpns = @('svc_scan@contoso.com') } } }
        # Azure Virtual Desktop in the tenant: not read, sign-ins by an account without a Cloud PC, and the log read to its end without one.
        avdUnread      = @{ _Tenant = @{ AvdEvidence = @{ Loaded = $false; FailureReason = 'NotRun' } } }
        avdInUse       = @{ _Tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $false; WindowDays = 30; OtherUserSignIns = 1 } } }
        avdNoUse       = @{ _Tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $true; SignInsRead = $true; SignInsComplete = $true; WindowDays = 30; OtherUserSignIns = 0 } } }
        spRow          = @{ SharePoint = @{ 'User Principal Name' = 'testuser@contoso.com' } }
        teamsLow       = @{ Teams = @{ 'User Principal Name' = 'testuser@contoso.com' }; TeamsIntensity = 'Low'; TeamsTotal = 0 }
        # The positive twins: a SharePoint row that reads 2 files (220's "Low SharePoint activity (2 files
        # ...)") and a Teams row that reads 7 actions (280's "Low Teams activity (7 actions)"). Their cards
        # keep their words, so the sweep shows the three-state wording changing only the zero arms.
        spLowUse       = @{ SharePoint = @{ 'User Principal Name' = 'testuser@contoso.com' }; SPViewed = 2 }
        teamsLowUse    = @{ Teams = @{ 'User Principal Name' = 'testuser@contoso.com' }; TeamsIntensity = 'Low'; TeamsTotal = 7 }
        room      = @{ IsRoomOrEquipment = $true; MailboxType = 'RoomMailbox'; LastSignIn = ''; DaysSinceSignIn = '' }
        dropP1    = @{ _DropTokens = @('AAD_PREMIUM', 'AAD_PREMIUM_P2') }
        dropMdo   = @{ _DropTokens = @('ATP_ENTERPRISE') }
        # 2026-10-01, the dormant-admin hand-off (040-Dormant): the grid had no admin seat at
        # all. An admin, mail that is only RECEIVED (below 040's 100-mail conversion bar), a
        # recent non-interactive sign-in, and the Directory Synchronization Accounts role --
        # the four facts that decide between DORMANT_ADMIN and the admin base card.
        admin       = @{ IsAdmin = $true; AdminRoles = 'Global Administrator'; AdminRolesDisplay = 'Global Administrator' }
        receiveOnly = @{ EmailReceive = 30; EmailTotal = 30; HasAnyActivity = $true }
        recentNi    = @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 2; LastNonInteractiveSignIn = '2025-08-01' }
        dirSyncRole = @{ IsAdmin = $true; AdminRoles = 'Directory Synchronization Accounts'; AdminRolesDisplay = 'Directory Synchronization Accounts' }
        # Audit finding 07 (2026-12-18): an admin role whose holders were not all read. The stamps are the ones Build-UserContext and the orchestrator
        # write into MissingDataSources: 'AdminRoles' (this account is not confirmed as a non-admin), 'AdminRolesHighPriv' (the open role is a
        # high-privilege one), 'EntraCARoles' / 'EntraRiskCARoles' (a Conditional Access policy names such a role, so the account's place in its scope
        # is unknown). A known holder keeps IsAdmin and carries only the scope stamps; an account of unresolved membership carries the others.
        roleScopeOpen = @{ MissingDataSources = @('EntraCARoles', 'EntraRiskCARoles') }
        roleAllOpen   = @{ MissingDataSources = @('AdminRoles', 'AdminRolesHighPriv', 'EntraCARoles', 'EntraRiskCARoles') }
        # The open role is a low-privilege one (no 'AdminRolesHighPriv'): the cards that let a low-privilege admin through still assess this account.
        roleLowOpen   = @{ MissingDataSources = @('AdminRoles', 'EntraCARoles', 'EntraRiskCARoles') }
        # 2026-10-01, a SERVICE PLAN switched off on a held licence, named the way Graph reports
        # it. Unlike dropP1/dropMdo, which trim scenario tokens out of EffectiveSkuSet, these go
        # through the swept tree's own SkuInventory code (the plan-name map, then the per-user
        # set) into both the UserDisabledPlansMap entry and the EffectiveSkuSet filter -- so a
        # change to that code is visible to the sweep. Business Premium's own archive plan (on
        # each of its spellings the grid holds), the archive add-on's, and the Exchange Server
        # archive's, whose plan name already maps to EXCHANGE_ARCHIVE on every tree.
        disBpArchive     = @{ _DisabledPlans = @{ 'SPB' = @('EXCHANGE_S_ARCHIVE_ADDON'); 'Microsoft_365_Business_Premium_(no_Teams)' = @('EXCHANGE_S_ARCHIVE_ADDON'); 'Office_365_w/o_Teams_Bundle_Business_Premium' = @('EXCHANGE_S_ARCHIVE_ADDON') } }
        disAddonArchive  = @{ _DisabledPlans = @{ 'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON') } }
        disServerArchive = @{ _DisabledPlans = @{ 'EXCHANGEARCHIVE' = @('EXCHANGE_S_ARCHIVE') } }
        # A mailbox plan, both ways round: a standalone Exchange Online (Plan 1) switched off beside
        # Business Premium, and Business Premium's OWN Plan 1 switched off (beside a live standalone on
        # the SPB+EXCHANGESTANDARD stack). The per-user set reads the two alike -- it cannot say which
        # licence has the plan off -- so neither may flag the other licence for removal; only the
        # archive token is attributed per licence (review, 2026-10-02).
        disStandaloneP1  = @{ _DisabledPlans = @{ 'EXCHANGESTANDARD' = @('EXCHANGE_S_STANDARD') } }
        disBpExchange    = @{ _DisabledPlans = @{ 'SPB' = @('EXCHANGE_S_STANDARD') } }
        # 2026-10-03: the archive plan of a frontline compliance add-on switched off. Microsoft 365
        # F5 Compliance, F5 Security + Compliance and Security and Compliance for Firstline Workers
        # each carry Exchange Online Archiving; beside the archiving add-on this is the mirror of
        # disAddonArchive -- whichever licence still has the archive on is the one to keep.
        # 2026-10-14: and on the Purview Suite FLW, Microsoft 365 F5 Compliance renamed.
        disF5Archive     = @{ _DisabledPlans = @{ 'SPE_F5_COMP' = @('EXCHANGE_S_ARCHIVE_ADDON'); 'SPE_F5_SECCOMP' = @('EXCHANGE_S_ARCHIVE_ADDON'); 'M365_SECURITY_COMPLIANCE_FOR_FLW' = @('EXCHANGE_S_ARCHIVE_ADDON'); 'PURVIEW_SUITE_FLW' = @('EXCHANGE_S_ARCHIVE_ADDON') } }
        # 2026-11-01: the Exchange Online Kiosk plan switched off on a frontline F3 -- Microsoft does not allow it beside Exchange Online Plan 1, so a seat that holds
        # both has it off. 205 names this state on its held-Kiosk card (switch it back on in the same change that removes Plan 1). Both F3 spellings carry the plan.
        # 2026-11-02: and both EEA no-Teams F3 spellings, which carry the same plan (Learn's service-plan reference, read that day).
        disF3Kiosk       = @{ _DisabledPlans = @{
            'SPE_F1' = @('EXCHANGE_S_DESKLESS'); 'DESKLESSPACK' = @('EXCHANGE_S_DESKLESS')
            'Microsoft_365_F3_EEA_(no_Teams)' = @('EXCHANGE_S_DESKLESS'); 'Office_365_F3_EEA_(no_Teams)' = @('EXCHANGE_S_DESKLESS') } }
        # 2026-10-03: the Exchange Online plan an archive add-on sits on, switched off on each licence that
        # carries one (Plan 1 on the standalone and on Office 365 E1, Kiosk on the standalone and on
        # Microsoft 365 F3) -- 160 keeps the add-on and that base, and says to switch the base back on.
        disArchiveAddOnBase = @{ _DisabledPlans = @{ 'EXCHANGESTANDARD' = @('EXCHANGE_S_STANDARD'); 'STANDARDPACK' = @('EXCHANGE_S_STANDARD'); 'EXCHANGEDESKLESS' = @('EXCHANGE_S_DESKLESS'); 'SPE_F1' = @('EXCHANGE_S_DESKLESS') } }
        # 2026-10-02, a SUITE's own plan switched off beside a live standalone of it or beside a
        # second suite, and a standalone Plan 2's own -- the shapes the per-user set read alike
        # whichever licence had the plan off (070 reads the per-licence map since). Office 365 E3
        # and Microsoft 365 E3/E5 carry Exchange Online (Plan 1) coverage and the archive only
        # through EXCHANGE_S_ENTERPRISE, and SharePoint (Plan 1) coverage through SHAREPOINTENTERPRISE.
        disE3Exchange    = @{ _DisabledPlans = @{ 'ENTERPRISEPACK' = @('EXCHANGE_S_ENTERPRISE'); 'SPE_E3' = @('EXCHANGE_S_ENTERPRISE') } }
        disE5Exchange    = @{ _DisabledPlans = @{ 'SPE_E5' = @('EXCHANGE_S_ENTERPRISE') } }
        disE3SharePoint  = @{ _DisabledPlans = @{ 'ENTERPRISEPACK' = @('SHAREPOINTENTERPRISE') } }
        disStandaloneP2  = @{ _DisabledPlans = @{ 'EXCHANGEENTERPRISE' = @('EXCHANGE_S_ENTERPRISE') } }
        # Both holders of Exchange Online (Plan 1) with it switched off (review, PR #326), both holders
        # of the archive -- Office 365 E3's Exchange plan, which carries its archive, and the archive
        # add-on's own -- and both mailboxes beside a standalone Plan 2 -- Business Premium's and Plan
        # 2's own (2026-10-03). On a stack holding both licences neither provides the service, and 070
        # puts the standalone forward at Review, hedged (owner decision 2026-10-03); on a stack holding
        # one of them the seat reads as that licence's single-plan shape.
        disP1Both        = @{ _DisabledPlans = @{ 'SPB' = @('EXCHANGE_S_STANDARD'); 'EXCHANGESTANDARD' = @('EXCHANGE_S_STANDARD') } }
        disArchiveBoth   = @{ _DisabledPlans = @{ 'ENTERPRISEPACK' = @('EXCHANGE_S_ENTERPRISE'); 'EXCHANGEARCHIVE_ADDON' = @('EXCHANGE_S_ARCHIVE_ADDON') } }
        disP2Both        = @{ _DisabledPlans = @{ 'SPB' = @('EXCHANGE_S_STANDARD'); 'EXCHANGEENTERPRISE' = @('EXCHANGE_S_ENTERPRISE') } }
        # 2026-10-03, EffectiveSkuSet per licence: a plan two held licences both carry, switched off
        # on ONE of them. The other licence's live copy now counts for the user, and a card about
        # the licence with the plan off -- the suite a downgrade or a removal takes away -- reads
        # that licence's own part of the set. Entra ID P1 on Microsoft 365 E3, on EMS and on
        # Business Premium; Defender for Office 365 (Plan 1) on Office 365 E3, Microsoft 365 E3 and
        # Business Premium; Teams on Microsoft 365 E5.
        disE3EntraP1     = @{ _DisabledPlans = @{ 'SPE_E3' = @('AAD_PREMIUM') } }
        disEmsEntraP1    = @{ _DisabledPlans = @{ 'EMS' = @('AAD_PREMIUM') } }
        disBpEntraP1     = @{ _DisabledPlans = @{ 'SPB' = @('AAD_PREMIUM') } }
        disE3Defender    = @{ _DisabledPlans = @{ 'ENTERPRISEPACK' = @('ATP_ENTERPRISE'); 'SPE_E3' = @('ATP_ENTERPRISE') } }
        disBpDefender    = @{ _DisabledPlans = @{ 'SPB' = @('ATP_ENTERPRISE') } }
        disE5Teams       = @{ _DisabledPlans = @{ 'SPE_E5' = @('TEAMS1') } }
        # 2026-10-06: Power BI Pro switched off on Microsoft 365 E5, and on both the suite and a
        # standalone Power BI Pro beside it. Its plan, BI_AZURE_P2, folds to no catalogue token, so
        # SkuInventory maps it to POWER_BI_PRO by an explicit entry. The suite's own plan off is 070's
        # held path (the standalone put forward at Review, the suite's plan to be switched back on
        # first); both off, the hedged "likely redundant" card. Beside Premium Per User it takes the
        # suite's Power BI Pro out of EffectiveSkuSet, which 175's swap to the PPU add-on and 178's
        # "already holds a Power BI Pro license" wording read.
        disE5PowerBi     = @{ _DisabledPlans = @{ 'SPE_E5' = @('BI_AZURE_P2') } }
        disPowerBiBoth   = @{ _DisabledPlans = @{ 'SPE_E5' = @('BI_AZURE_P2'); 'POWER_BI_PRO' = @('BI_AZURE_P2') } }
        # 2026-10-25 (PR #371): Power Apps Premium's in-app Power Automate plan switched off. The catalogue row names that plan alone, so the
        # switch empties the row; 070 must not read the licence as "all of its service plans disabled" (it is a partial row).
        disPaFlow        = @{ _DisabledPlans = @{ 'POWERAPPS_PER_USER' = @('Flow_PowerApps_PerUser') } }
        # 2026-10-24, the Copilot intensity (PR 3 of the audit-log lane), decision D1: Copilot Studio for Teams is the service plan Power Virtual
        # Agents for Office 365, which every licence 080, 081 and 265 move a seat from carries and Microsoft 365 F1, which they move to, does not
        # (Learn lists it on every licence below but one; see ServicePlans for Business Basic). Here it is switched off on the licence each card moves
        # from on this grid -- the F3 editions and, since 2026-11-02, their two EEA no-Teams spellings (F1 plan), Office 365 E1 and Business Basic (P1 plan), Office 365 E3, its no-Teams edition and
        # Microsoft 365 E3 (P2 plan), Microsoft 365 E5, Business Premium and its two no-Teams editions (P3 plan) -- the control beside a confirmed
        # agent authoring event: with the SOURCE's plan off the F1 move removes no Copilot Studio for Teams right the seat has today. The catalogue
        # has no token for the plan, so the tree puts the plan's own name in the licence's entry of the per-licence map (the entry the F1 rule reads)
        # and EffectiveSkuSet does not move. A stack that holds none of the sixteen licences below takes no plan off and sweeps as its twin; a stack that
        # holds several (Business Premium beside Office 365 E3, say) has the plan off on each of them. One flag does move, on the stacks whose
        # licences carry no Teams plan (the no-Teams spellings): the worker makes both entitlement flags of a seat with a plan off follow
        # EffectiveSkuSet, so the control's HasTeamsEntitlement reads false there where its twin keeps the Base's true. 080, 081 and 265 do not
        # read it, and on master every card, text and row of the control equals its twin's on every stack (measured 2026-10-24).
        disPvaO365 = @{ _DisabledPlans = @{
            'SPE_F1' = @('POWER_VIRTUAL_AGENTS_O365_F1'); 'DESKLESSPACK' = @('POWER_VIRTUAL_AGENTS_O365_F1')
            'Microsoft_365_F3_EEA_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_F1'); 'Office_365_F3_EEA_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_F1')
            'STANDARDPACK' = @('POWER_VIRTUAL_AGENTS_O365_P1'); 'O365_BUSINESS_ESSENTIALS' = @('POWER_VIRTUAL_AGENTS_O365_P1')
            'Microsoft_365_Business_Basic_EEA_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_P1')   # 2027-01-02, register item 56's stack
            'SPE_E3' = @('POWER_VIRTUAL_AGENTS_O365_P2'); 'ENTERPRISEPACK' = @('POWER_VIRTUAL_AGENTS_O365_P2'); 'Office_365_E3_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_P2')
        'Microsoft_365_E3_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_P2')
            'Microsoft_365_E5_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_P3')
            'SPE_E5' = @('POWER_VIRTUAL_AGENTS_O365_P3'); 'SPB' = @('POWER_VIRTUAL_AGENTS_O365_P3')
            'Microsoft_365_Business_Premium_(no_Teams)' = @('POWER_VIRTUAL_AGENTS_O365_P3'); 'Office_365_w/o_Teams_Bundle_Business_Premium' = @('POWER_VIRTUAL_AGENTS_O365_P3') } }
        # Conditional Access that applies to the whole tenant, not a policy scoped to this user: the
        # state 260 nets Entra ID P1 on (the ca trait's scoped policy makes it stand down first).
        caTenantWide     = @{ CaPolicies = 'Require MFA for all users'; MatchedScopedCaPolicy = $false }
        # 2026-10-02: one enrolled Intune device that has not synced in 90+ days -- the evidence
        # 226-IntuneDeviceStale needs to reclaim a per-device Intune licence.
        staleDevice      = @{ ManagedDeviceCount = 1; ManagedDeviceStaleCount = 1; ManagedDeviceNeverSyncedCount = 0 }
        # 2026-10-03, the opposite-Exchange-routes follow-up (owner ruling: 130 reads Office on the
        # web, Cloud PC connected hours and Power BI report views as human use). Office used on a
        # phone or tablet only (webOnly's twin -- not one of 130's signals), Outlook named as the
        # only web app (OWA is email, so not one either), the per-user Cloud PC hours and Power BI
        # role and event count the orchestrator stamps, and events with no viewer or author role
        # (Test-HasHumanPbiSignal reads those as no human signal). The grid tenant carries no Cloud
        # PC or Power BI collection, so these exercise 130's own arm, not 150's or 175's.
        mobileOnly     = @{ HasTeamsEntitlement = $false; UsesMobile = $true; M365App = $true; EmailSend = 20; EmailReceive = 80; EmailTotal = 100; HasAnyActivity = $true }
        webOutlookOnly = @{ WebApps = @('Outlook') }
        # 2026-10-04 (polish, PR #334 review): webOnly sets UsesWeb with no app named, an arm the
        # shared builder covers but UserContext never produces (it names every app it counts), so
        # the web shapes that 130 and 135 read now name one.
        webWord        = @{ WebApps = @('Word') }
        cpcHours       = @{ CpcUsageHours = 5 }
        pbiViewer      = @{ PbiRole = 'Viewer'; PbiEventCount = 5 }
        pbiUnknown     = @{ PbiRole = 'Unknown'; PbiEventCount = 5 }
        # 2026-10-03, the first traits that carry TENANT data (_Tenant / _TenantData). The seat's
        # tenant was one per family and PstnData state, so a scenario that reads per-user data from
        # it -- 150's Cloud PC usage, 175-178's Power BI activity log -- booked on no seat, and a
        # sweep PASS said nothing about it. Each trait mirrors its collector's shape and sets the
        # context fields the audit stamps from the same data, so the two never disagree.
        # Cloud PC (SkuInventory.psm1, the usage report): hours a [double], both lookups keyed by
        # the lower-cased UPN, the last connection in whole days; Build-UserContext copies them to
        # CpcUsageHours / CpcDaysSinceSignIn. Idle: 0 connected hours, last connection 30 days ago
        # -- 150's measured-zero arm (CPC_DORMANT: the machine decides the tag, the user is active).
        # Low use: 5 hours, under 150's 10-hour line, its last connection also 30 days ago -- 150's
        # money block needs 14 days or more, or the Cloud PC reads as recently used.
        cpcIdle      = @{ CpcUsageHours = 0.0; CpcDaysSinceSignIn = 30
                          _Tenant = @{ CloudPcUsageLoaded = $true; LkpCloudPcUsageHours = @{ 'testuser@contoso.com' = 0.0 }; LkpCloudPcDaysSinceSignIn = @{ 'testuser@contoso.com' = 30 } } }
        cpcLowUse    = @{ CpcUsageHours = 5.0; CpcDaysSinceSignIn = 30
                          _Tenant = @{ CloudPcUsageLoaded = $true; LkpCloudPcUsageHours = @{ 'testuser@contoso.com' = 5.0 }; LkpCloudPcDaysSinceSignIn = @{ 'testuser@contoso.com' = 30 } } }
        # Power BI (PbiActivityCollection.psm1's Get-PbiData, as the orchestrator hands it on): the
        # 'PbiActivityData' token and a log read in full -- a 27-day window drained over 28
        # calendar days -- beside an inventory read in full: one shared workspace on an active F64
        # capacity, with one semantic model. The two traits differ by the seat's profile row
        # alone. pbiNoEvents: no row, so the orchestrator stamps the measured zero ('None', 0) --
        # 176's and 178's shelfware arms, and on the Pro + Premium Per User stack 175 Path 3 stands
        # down so 178 prices both. pbiLogViewer: the seat's row, view-only (12 ViewReport events
        # in that workspace, on that model) -- 176's confirmed Fabric (Free) arm, 178's Premium Per
        # User to Pro arm and 175 Path 3's overlap; on qualifying capacity 177 has nothing to
        # accuse. (The follow-up's pbiViewer above stamps the context fields alone, for 130.) No
        # last-activity date on either: the cards print its age in days, and a card text that
        # moved with the calendar would read as a change between two sweeps.
        pbiNoEvents  = @{ PbiRole = 'None'; PbiEventCount = 0; _TenantData = @('PbiActivityData')
                          _Tenant = @{ PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                                       PbiActivityProfile = @{}
                                       PbiWorkspaceMap = @{ '00000000-0000-4000-8000-0000000000a1' = @{
                                           Name = 'Contoso Sales'; CapacityId = '00000000-0000-4000-8000-0000000000c1'; Sku = 'F64'; CapacityState = 'Active'
                                           AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
                                       PbiDatasetMap = @{ '00000000-0000-4000-8000-0000000000d1' = '00000000-0000-4000-8000-0000000000a1' }
                                       PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $true } }
        pbiLogViewer = @{ PbiRole = 'Viewer'; PbiEventCount = 12; PbiClients = 'Power BI Web'; _TenantData = @('PbiActivityData')
                          _Tenant = @{ PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                                       PbiActivityProfile = @{ 'testuser@contoso.com' = @{
                                           Role = 'Viewer'; EventCount = 12; ViewerEventCount = 12; AuthorEventCount = 0; FailedEventCount = 0
                                           ViewerOps = @('ViewReport'); AuthorOps = @(); OtherOps = @()
                                           ViewedWorkspaceIds = @('00000000-0000-4000-8000-0000000000a1'); ViewerWorkspaceIds = @('00000000-0000-4000-8000-0000000000a1')
                                           AuthorWorkspaceIds = @(); AllWorkspaceIds = @('00000000-0000-4000-8000-0000000000a1')
                                           ViewedDatasetIds = @('00000000-0000-4000-8000-0000000000d1'); ViewerOpsWithoutDataset = 0
                                           ConsumptionMethods = @('Power BI Web'); LastActivityUtc = $null } }
                                       PbiWorkspaceMap = @{ '00000000-0000-4000-8000-0000000000a1' = @{
                                           Name = 'Contoso Sales'; CapacityId = '00000000-0000-4000-8000-0000000000c1'; Sku = 'F64'; CapacityState = 'Active'
                                           AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
                                       PbiDatasetMap = @{ '00000000-0000-4000-8000-0000000000d1' = '00000000-0000-4000-8000-0000000000a1' }
                                       PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $true } }
        # 2026-10-09, pbiLogViewer's creator twin: the same log and inventory, the seat's row author-only
        # (6 EditReport events in that workspace). 176 gives an author no card -- the Pro stays,
        # silently -- so on a standalone Pro it books nothing with or without a guest review beside it.
        # 177 reads the author rule, which ignores AllowsFreeViewers: creating content owes a licence on
        # any capacity, so an account holding no Power BI licence owes one for publishing in this F64
        # workspace ("author on qualifying capacity only"), and a guest never reaches the card.
        pbiLogAuthor = @{ PbiRole = 'Author'; PbiEventCount = 6; PbiClients = 'Power BI Web'; _TenantData = @('PbiActivityData')
                          _Tenant = @{ PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                                       PbiActivityProfile = @{ 'testuser@contoso.com' = @{
                                           Role = 'Author'; EventCount = 6; ViewerEventCount = 0; AuthorEventCount = 6; FailedEventCount = 0
                                           ViewerOps = @(); AuthorOps = @('EditReport'); OtherOps = @()
                                           ViewedWorkspaceIds = @(); ViewerWorkspaceIds = @()
                                           AuthorWorkspaceIds = @('00000000-0000-4000-8000-0000000000a1'); AllWorkspaceIds = @('00000000-0000-4000-8000-0000000000a1')
                                           ViewedDatasetIds = @(); ViewerOpsWithoutDataset = 0
                                           ConsumptionMethods = @('Power BI Web'); LastActivityUtc = $null } }
                                       PbiWorkspaceMap = @{ '00000000-0000-4000-8000-0000000000a1' = @{
                                           Name = 'Contoso Sales'; CapacityId = '00000000-0000-4000-8000-0000000000c1'; Sku = 'F64'; CapacityState = 'Active'
                                           AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
                                       PbiDatasetMap = @{ '00000000-0000-4000-8000-0000000000d1' = '00000000-0000-4000-8000-0000000000a1' }
                                       PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $true } }
        # 2026-12-18, audit finding 34: the view-only log off qualifying capacity, where 177 has something to accuse.
        # The same complete log and inventory shape as pbiLogViewer, the seat's row view-only (12 ViewReport events,
        # every one confirmed, in one workspace on one model), and a tenant that owns no F64+ or Premium capacity. The
        # two traits differ by the workspace entry ALONE, as Get-PbiData writes it: pbiLogViewerPpu's is a Premium Per
        # User workspace (dedicated, the capacity SKU 'PPU'), pbiLogViewerShared's the same workspace on ordinary
        # shared capacity (no capacity, SKU or state) -- the control. On a stack with no Power BI licence 177 prices
        # Power BI Pro + the Premium Per User add-on against the full licence on the first and Power BI Pro on the
        # second; with Microsoft 365 E5's Power BI Pro plan switched off (disE5PowerBi) it books the add-on alone on
        # the first and the free plan toggle on the second. The row carries the reducer's ConfirmedWorkspaceIds: 177's
        # Premium Per User remedy needs a confirmed event there, and a row without the key confirms nothing.
        pbiLogViewerPpu = @{ PbiRole = 'Viewer'; PbiEventCount = 12; PbiClients = 'Power BI Web'; _TenantData = @('PbiActivityData')
                          _Tenant = @{ PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                                       PbiActivityProfile = @{ 'testuser@contoso.com' = @{
                                           Role = 'Viewer'; EventCount = 12; ViewerEventCount = 12; AuthorEventCount = 0; FailedEventCount = 0
                                           UncertainEventCount = 0
                                           ViewerOps = @('ViewReport'); AuthorOps = @(); OtherOps = @()
                                           ViewedWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2'); ViewerWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2')
                                           AuthorWorkspaceIds = @(); AllWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2')
                                           ConfirmedWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2')
                                           ViewedDatasetIds = @('00000000-0000-4000-8000-0000000000d2'); ConfirmedViewedDatasetIds = @('00000000-0000-4000-8000-0000000000d2'); ViewerOpsWithoutDataset = 0
                                           ConsumptionMethods = @('Power BI Web'); LastActivityUtc = $null } }
                                       PbiWorkspaceMap = @{ '00000000-0000-4000-8000-0000000000a2' = @{
                                           Name = 'Contoso Finance'; CapacityId = '00000000-0000-4000-8000-0000000000c2'; Sku = 'PPU'; CapacityState = 'Active'
                                           AllowsFreeViewers = $false; IsPpu = $true; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
                                       PbiDatasetMap = @{ '00000000-0000-4000-8000-0000000000d2' = '00000000-0000-4000-8000-0000000000a2' }
                                       PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $false } }
        pbiLogViewerShared = @{ PbiRole = 'Viewer'; PbiEventCount = 12; PbiClients = 'Power BI Web'; _TenantData = @('PbiActivityData')
                          _Tenant = @{ PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                                       PbiActivityProfile = @{ 'testuser@contoso.com' = @{
                                           Role = 'Viewer'; EventCount = 12; ViewerEventCount = 12; AuthorEventCount = 0; FailedEventCount = 0
                                           UncertainEventCount = 0
                                           ViewerOps = @('ViewReport'); AuthorOps = @(); OtherOps = @()
                                           ViewedWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2'); ViewerWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2')
                                           AuthorWorkspaceIds = @(); AllWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2')
                                           ConfirmedWorkspaceIds = @('00000000-0000-4000-8000-0000000000a2')
                                           ViewedDatasetIds = @('00000000-0000-4000-8000-0000000000d2'); ConfirmedViewedDatasetIds = @('00000000-0000-4000-8000-0000000000d2'); ViewerOpsWithoutDataset = 0
                                           ConsumptionMethods = @('Power BI Web'); LastActivityUtc = $null } }
                                       PbiWorkspaceMap = @{ '00000000-0000-4000-8000-0000000000a2' = @{
                                           Name = 'Contoso Finance'; CapacityId = ''; Sku = ''; CapacityState = ''
                                           AllowsFreeViewers = $false; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
                                       PbiDatasetMap = @{ '00000000-0000-4000-8000-0000000000d2' = '00000000-0000-4000-8000-0000000000a2' }
                                       PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $false } }

        # 2026-10-22, the first consumers of the Purview audit-log fields (PR 2 of the audit-log lane). The worker stamps the fourteen
        # audit-log fields through the swept tree's own Set-AuditLogContextFields, from the tenant data an al* trait puts on its seat
        # (the _Tenant keys Invoke-M365LOA.ps1 hands the scenarios: AuditLogLoaded, AuditLogProfile keyed by Base.UPN, AuditLogFamilies,
        # AuditLogIngestionEnabled, AuditLogCoverageConfirmed, the window and the days read; the token AuditLogData). Every block states
        # all three families loaded, complete and observed over the whole 90-day window, and the audit-log preflight on, unless the trait
        # says otherwise. Eighteen traits in three groups:
        #   real-state positives -- no list of their own, so the seat carries the swept tree's own confirmation list, as a real run
        #     does (the worker threads it, 2026-10-25: flow and copilot since the confirming commit, none before), and the operator
        #     passed no coverage statement: alLaunch (3 launches), alFlow (2 flow authoring events), alAgentAuthor (1 agent authoring
        #     event), alAgentChat (4 agent interactions), alCopilot (5 Copilot interactions on 2 days), alLaunchPartial (3 launches
        #     from a powerapps read that was NOT complete: 63 of 90 days). The stamping copies a positive whatever is confirmed.
        #   confirmed counterparts -- the same blocks with AuditLogConfirmedFamilies naming the family: alLaunchC, alFlowC, alAgentAuthorC,
        #     alAgentChatC, alCopilotC, alLaunchPartialC (a confirmed positive from a partial read), and alMixedC (a launch AND a flow
        #     event with ONLY powerapps confirmed).
        #   zeros -- an empty profile entry: alZeroUnconfirmed (coverage stated, no family confirmed: it names an EMPTY list, so it
        #     keeps that meaning whatever the swept tree confirms), alZeroObserved (all confirmed, no
        #     coverage statement), alZeroMeasured (all confirmed, coverage stated: the one that may read as a measured zero), alZeroPartial
        #     (every family read incompletely) and alZeroDeadPipeline (no family returned a record).
        alLaunch = @{ _TenantData = @('AuditLogData')
                      _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                   AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                   AuditLogProfile = @{ 'testuser@contoso.com' = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2099-01-01T00:00:00.0000000Z' } }
                                   AuditLogFamilies = @{
                                       powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                       flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                       copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alFlow = @{ _TenantData = @('AuditLogData')
                    _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                 AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                 AuditLogProfile = @{ 'testuser@contoso.com' = @{ FlowAuthoringEvents = 2 } }
                                 AuditLogFamilies = @{
                                     powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                     flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                     copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alAgentAuthor = @{ _TenantData = @('AuditLogData')
                           _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                        AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                        AuditLogProfile = @{ 'testuser@contoso.com' = @{ AgentAuthoringEvents = 1 } }
                                        AuditLogFamilies = @{
                                            powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                            flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                            copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alAgentChat = @{ _TenantData = @('AuditLogData')
                         _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                      AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                      AuditLogProfile = @{ 'testuser@contoso.com' = @{ AgentInteractions = 4 } }
                                      AuditLogFamilies = @{
                                          powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                          flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                          copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilot = @{ _TenantData = @('AuditLogData')
                       _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                    AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                    AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true } }
                                    AuditLogFamilies = @{
                                        powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                        flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                        copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alLaunchPartial = @{ _TenantData = @('AuditLogData')
                             _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $false; AuditLogWindowDays = 90; AuditLogDaysRead = 63
                                          AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                          AuditLogProfile = @{ 'testuser@contoso.com' = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2099-01-01T00:00:00.0000000Z' } }
                                          AuditLogFamilies = @{
                                              powerapps = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 }
                                              flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alZeroUnconfirmed = @{ _TenantData = @('AuditLogData')
                               _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                            AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true; AuditLogConfirmedFamilies = @()
                                            AuditLogProfile = @{ 'testuser@contoso.com' = @{} }
                                            AuditLogFamilies = @{
                                                powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alZeroObserved = @{ _TenantData = @('AuditLogData')
                            _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                         AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                         AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                         AuditLogProfile = @{ 'testuser@contoso.com' = @{} }
                                         AuditLogFamilies = @{
                                             powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alZeroMeasured = @{ _TenantData = @('AuditLogData')
                            _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                         AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                                         AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                         AuditLogProfile = @{ 'testuser@contoso.com' = @{} }
                                         AuditLogFamilies = @{
                                             powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alZeroPartial = @{ _TenantData = @('AuditLogData')
                           _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $false; AuditLogWindowDays = 90; AuditLogDaysRead = 63
                                        AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                                        AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                        AuditLogProfile = @{ 'testuser@contoso.com' = @{} }
                                        AuditLogFamilies = @{
                                            powerapps = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 }
                                            flow      = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 }
                                            copilot   = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 } } } }
        alZeroDeadPipeline = @{ _TenantData = @('AuditLogData')
                                _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                             AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                                             AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                             AuditLogProfile = @{ 'testuser@contoso.com' = @{} }
                                             AuditLogFamilies = @{
                                                 powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $false; DaysRead = 90 }
                                                 flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $false; DaysRead = 90 }
                                                 copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $false; DaysRead = 90 } } } }
        alLaunchC = @{ _TenantData = @('AuditLogData')
                       _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                    AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                    AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                    AuditLogProfile = @{ 'testuser@contoso.com' = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2099-01-01T00:00:00.0000000Z' } }
                                    AuditLogFamilies = @{
                                        powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                        flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                        copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alFlowC = @{ _TenantData = @('AuditLogData')
                     _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                  AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                  AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                  AuditLogProfile = @{ 'testuser@contoso.com' = @{ FlowAuthoringEvents = 2 } }
                                  AuditLogFamilies = @{
                                      powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                      flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                      copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alAgentAuthorC = @{ _TenantData = @('AuditLogData')
                            _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                         AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                         AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                         AuditLogProfile = @{ 'testuser@contoso.com' = @{ AgentAuthoringEvents = 1 } }
                                         AuditLogFamilies = @{
                                             powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alAgentChatC = @{ _TenantData = @('AuditLogData')
                          _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                       AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                       AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                       AuditLogProfile = @{ 'testuser@contoso.com' = @{ AgentInteractions = 4 } }
                                       AuditLogFamilies = @{
                                           powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                           flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                           copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotC = @{ _TenantData = @('AuditLogData')
                        _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                     AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                     AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                     AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true } }
                                     AuditLogFamilies = @{
                                         powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                         flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                         copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alLaunchPartialC = @{ _TenantData = @('AuditLogData')
                              _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $false; AuditLogWindowDays = 90; AuditLogDaysRead = 63
                                           AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                           AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                           AuditLogProfile = @{ 'testuser@contoso.com' = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2099-01-01T00:00:00.0000000Z' } }
                                           AuditLogFamilies = @{
                                               powerapps = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 }
                                               flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                               copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alMixedC = @{ _TenantData = @('AuditLogData')
                      _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                   AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                   AuditLogConfirmedFamilies = @('powerapps')
                                   AuditLogProfile = @{ 'testuser@contoso.com' = @{ AppLaunches = 3; AppsDistinct = 1; AppLastLaunchUtc = '2099-01-01T00:00:00.0000000Z'; FlowAuthoringEvents = 2 } }
                                   AuditLogFamilies = @{
                                       powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                       flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                       copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        # 2026-10-24, the Copilot intensity (PR 3 of the audit-log lane): the entries a Copilot holder's audit-log profile carries beyond a bare interaction
        # count -- the prompts (CopilotPromptsVerified: every interaction was identity-confirmed and carried message metadata), the days (CopilotDaysVerified:
        # every interaction was dated), the host list, the interactions that read a resource and the last interaction -- each on the PR 2 block with
        # a confirmed form and, for the prompt, Teams and Word traits, an unconfirmed twin (the control that no card moves). The stamping copies a positive
        # whatever is confirmed, so a twin pair differs only in what a consumer may read. Eight traits:
        #   alCopilotPrompt / alCopilotPromptC -- 12 interactions, 9 of them prompts, on 5 dated days, hosts Teams 7, Word 3 and Chat 2, 4 reading a resource;
        #   alCopilotTeams / alCopilotTeamsC   -- 5 interactions on 2 dated days, no prompt count (blank), hosts Teams 3 and Word 2;
        #   alCopilotWord / alCopilotWordC     -- the same hosted in Word alone: a Copilot interaction that is not Teams activity (the control);
        #   alCopilotPromptPartialC            -- the prompt trait from a copilot read of 63 of the 90 days (confirmed only);
        #   alCopilotUndatedC                  -- 3 interactions and a day count the records could not fully date (CopilotDaysVerified false; confirmed only).
        alCopilotPrompt = @{ _TenantData = @('AuditLogData')
                             _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                          AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                          AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4; CopilotLastInteractionUtc = '2099-01-01T00:00:00.0000000Z' } }
                                          AuditLogFamilies = @{
                                              powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotPromptC = @{ _TenantData = @('AuditLogData')
                              _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                           AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                           AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                           AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4; CopilotLastInteractionUtc = '2099-01-01T00:00:00.0000000Z' } }
                                           AuditLogFamilies = @{
                                               powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                               flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                               copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotTeams = @{ _TenantData = @('AuditLogData')
                            _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                         AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                         AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotPrompts = ''; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Teams 3; Word 2' } }
                                         AuditLogFamilies = @{
                                             powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotTeamsC = @{ _TenantData = @('AuditLogData')
                             _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                          AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                          AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                          AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotPrompts = ''; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Teams 3; Word 2' } }
                                          AuditLogFamilies = @{
                                              powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                              copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotWord = @{ _TenantData = @('AuditLogData')
                           _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                        AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                        AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotPrompts = ''; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Word 5' } }
                                        AuditLogFamilies = @{
                                            powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                            flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                            copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotWordC = @{ _TenantData = @('AuditLogData')
                            _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                         AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                         AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                         AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotPrompts = ''; CopilotDaysActive = 2; CopilotDaysVerified = $true; CopilotHosts = 'Word 5' } }
                                         AuditLogFamilies = @{
                                             powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                             copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alCopilotPromptPartialC = @{ _TenantData = @('AuditLogData')
                                     _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $false; AuditLogWindowDays = 90; AuditLogDaysRead = 63
                                                  AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                                  AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                                  AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4; CopilotLastInteractionUtc = '2099-01-01T00:00:00.0000000Z' } }
                                                  AuditLogFamilies = @{
                                                      powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                      flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                      copilot   = @{ Loaded = $true; Complete = $false; PipelineObserved = $true; DaysRead = 63 } } } }
        alCopilotUndatedC = @{ _TenantData = @('AuditLogData')
                               _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                            AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                            AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                            AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 3; CopilotDaysActive = 1; CopilotDaysVerified = $false } }
                                            AuditLogFamilies = @{
                                                powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        # 2026-10-24, the Copilot identity fix (ledger ID-8): an interaction with a Microsoft first-party agent (an identity MicrosoftAgent.<app>.<agent>, which the collector keeps
        # as a count of its own, MicrosoftAgentInteractions) is a person at work once the copilot family is confirmed -- workload activity, through the one human-use check -- and
        # nothing more: not a Copilot interaction, a prompt, a day, a host, an agent interaction or an authoring event, no Teams use, and no proof that the paid Microsoft 365
        # Copilot licence was used. The entry holds the one count the collector writes for an account whose only record is such an interaction, MicrosoftAgentInteractions = 6, and
        # nothing else: sparse like alAgentChat's, because the stamping reads a count the entry does not hold exactly as the zero or the blank of the complete entry the collector
        # writes (every count 0 or blank, the two verified flags false), and the zeros were left out while the file was at its size cap (the header, THE SIZE LIMIT). Two traits, the confirmed form being
        # the unconfirmed one plus the confirmation list, as every pair above is:
        #   alMsAgent  -- the unconfirmed state, the real one today: the stamping keeps the count and no card moves (the control);
        #   alMsAgentC -- the same entry with every family confirmed.
        # A tree from before the fix ignores the key, and the entry stamps nothing there: each seat books exactly as its no-audit twin.
        alMsAgent = @{ _TenantData = @('AuditLogData')
                       _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                    AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                    AuditLogProfile = @{ 'testuser@contoso.com' = @{ MicrosoftAgentInteractions = 6 } }
                                    AuditLogFamilies = @{
                                        powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                        flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                        copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alMsAgentC = @{ _TenantData = @('AuditLogData')
                        _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                     AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $false
                                     AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                     AuditLogProfile = @{ 'testuser@contoso.com' = @{ MicrosoftAgentInteractions = 6 } }
                                     AuditLogFamilies = @{
                                         powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                         flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                         copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        # 2026-10-24, the Power Apps review card (PR 4 of the audit-log lane), decision D4: a Microsoft 365 Copilot interaction, and an interaction with a Microsoft first-party agent,
        # on a seat whose Power Platform counts are MEASURED ZEROS. Each trait is alZeroMeasured's tenant -- the operator's coverage statement, every family confirmed and read whole
        # over the 90 days, the pipeline seen -- so the four counts the card reads (canvas-app launches, flow authoring, Copilot Studio agent interactions and authoring) stamp as a real 0;
        # its profile entry is the one alCopilotC, resp. alMsAgentC, carries, copied key for key (5 Copilot interactions on 2 dated days, resp. 6 first-party-agent interactions). The entry
        # holds no Power Platform count, and the stamping reads a count the entry does not hold as the measured zero when the absence can be measured (the Describe on the first-party-agent
        # traits pins that regime). They are the CONTROLS of the decision: the Power Apps review card still fires beside them, because those interactions are a person at work
        # (Test-AuditLogHumanUse reads True) and not Power Apps use -- the card names its four counts exactly and claims nothing about any other activity. Measured on master 1dcd3f1e
        # (the plan's evidence E1): Get-PowerPlatformUseClause answers MeasuredZero on both seats, with copilotInt=5, resp. msAgent=6, stamped beside the four zeros.
        alZeroMeasuredCopilot = @{ _TenantData = @('AuditLogData')
                                   _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                                AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                                                AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                                AuditLogProfile = @{ 'testuser@contoso.com' = @{ CopilotInteractions = 5; CopilotDaysActive = 2; CopilotDaysVerified = $true } }
                                                AuditLogFamilies = @{
                                                    powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                    flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                    copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        alZeroMeasuredMsAgent = @{ _TenantData = @('AuditLogData')
                                   _Tenant = @{ AuditLogLoaded = $true; AuditLogComplete = $true; AuditLogWindowDays = 90; AuditLogDaysRead = 90
                                                AuditLogIngestionEnabled = $true; AuditLogCoverageConfirmed = $true
                                                AuditLogConfirmedFamilies = @('powerapps', 'flow', 'copilot')
                                                AuditLogProfile = @{ 'testuser@contoso.com' = @{ MicrosoftAgentInteractions = 6 } }
                                                AuditLogFamilies = @{
                                                    powerapps = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                    flow      = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 }
                                                    copilot   = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90 } } } }
        # 2026-10-22, the seat 080, 081 and 265 offer Microsoft 365 F1 to: an account that uses the web apps alone and shows no mail, no
        # OneDrive and no SharePoint activity (the F1 gate of 080 and 081, which also wants the Exchange and OneDrive report rows to exist
        # and a mailbox under 5 MB; 265 reads the same counters on an F3 holder). HasAnyActivity keeps 050 from claiming the seat.
        f1Fit      = @{ UsesWeb = $true; M365App = $true; HasAnyActivity = $true; EmailTotal = 0; EmailRead = 0; ODTotal = 0; SPTotal = 0; MailboxSizeMB = 1
                        Email = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }; OneDrive = @{ 'User Principal Name' = 'testuser@contoso.com' }
                        Mailbox = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Storage Used (Byte)' = '1048576' } }
        # Card 265 (owner, 2026-12-14): the mailbox facts that hold a downgrade to F1, each laid over f1Fit's measured idle mailbox. An internal forward (135 converts
        # only external ones), more than 100 MiB of stored mail, counts and usage row not read, and no mailbox record at all.
        f3Forward  = @{ ForwardingTarget = 'colleague@contoso.com'; ForwardingIsExternal = $false }
        f3Stored   = @{ Mailbox = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Storage Used (Byte)' = '314572800' } }
        f3Unread   = @{ Email = @{ 'User Principal Name' = 'testuser@contoso.com' }; Mailbox = $null }
        f3NoRow    = @{ Mailbox = $null }
        # Register item 35: SMTP sending on the idle mailbox. An F3 kiosk mailbox keeps it and F1 has no mailbox.
        f3Smtp     = @{ EmailApp = @{ 'SMTP App' = 'True' }; EmailClientsStr = 'SMTP' }
        # The usage row behind the base seat's 1,500 MB mailbox: without it a standalone Exchange plan cannot be shown to hold the mail.
        mbxRow     = @{ Mailbox = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Storage Used (Byte)' = '1572864000' } }
        # 2026-10-22, 050's BACKGROUND_SYNC seat: OneDrive synced 5 files in the background and nothing else moved (the Base's sign-in 10
        # days ago makes it the Review / Savings 0 card; an older sign-in would make it the abandoned-device Tier-1 claim). The grid had none.
        odSyncOnly = @{ ODSynced = 5; ODTotal = 5; HasAnyActivity = $true }
        # 2026-10-22 (amendment), 050's Tier-1 BACKGROUND_SYNC seat: the abandoned-device claim at the full AnnualCost. odSyncOnly's account with a
        # sign-in 45 days ago, which is neither "recent" to 050 (its own fixed 30-day line, so the Review / Savings 0 arm above it does not take
        # the seat) nor dormant. Dormant is DaysSinceSignIn >= the run's -InactiveSignInDays (UserContext.psm1), and 040 and 050 both stand aside
        # for a dormant account, so the seat needs a run started with a threshold above 45: a real tenant can ask for one (the parameter takes 1
        # to 365; 050's own notes describe this very state, a sign-in 45 days ago on a tenant configured with a larger threshold). The seat's
        # tenant carries that threshold itself (_Tenant, 60), so the shared Tenant's 30 and every other seat stay as they are, and the seat
        # reads the way that run would hand it to the scenarios.
        syncStaleSignIn = @{ DaysSinceSignIn = 45; _Tenant = @{ InactiveSignInDays = 60 } }
        # Audit finding 30 (2026-12-04): the sync-only seat's own SharePoint activity row. odSyncOnly alone has no row (050 keeps its card and says SharePoint use
        # could not be verified); with all four cells at 0 the zero is measured; 75 page visits and 8 shares stop the reclaim; a blank page cell books nothing.
        spSyncZero   = @{ SharePoint = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Viewed Or Edited File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0'; 'Visited Page Count' = '0' } }
        spSyncVisits = @{ SharePoint = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Viewed Or Edited File Count' = '0'; 'Shared Internally File Count' = '5'; 'Shared Externally File Count' = '3'; 'Visited Page Count' = '75' }
                          SPShared = 8; SPPages = 75; SPTotal = 83 }
        spSyncUnread = @{ SharePoint = @{ 'User Principal Name' = 'testuser@contoso.com'; 'Viewed Or Edited File Count' = '0'; 'Shared Internally File Count' = '0'; 'Shared Externally File Count' = '0'; 'Visited Page Count' = '' } }
        # 2026-10-24 (a confirmed Teams-hosted Copilot interaction beside scenario 256's zero-Teams gate): an account whose only activity is email and which IS
        # entitled to Teams -- the Base's HasTeamsEntitlement stays true here, where emailOnly turns it off and 090 and 091 never fire. On the Teams-bundled suites
        # 090 books such a seat; a confirmed Teams-hosted interaction withdraws 090 (decision D2), and 256, which reads the same Teams signals, must withdraw with it.
        emailOnlyEntitled = @{ EmailSend = 50; EmailReceive = 100; EmailTotal = 150; HasAnyActivity = $true }
        # Three real Teams events (three chat messages): the seat a Teams-hosted Copilot interaction must be read as, because 090, 091 and 256 all treat any of them as Teams activity.
        teamsChat3 = @{ TeamsTotal = 3; TeamsChatMsg = 3 }

        # 2026-11-03, Lane B (B1): the Intune app-protection evidence (EntraCollection's Get-IntuneAppProtectionEvidence; TenantContext key IntuneAppProtection). Intune app
        # protection works WITHOUT device enrollment, so zero enrolled devices does not show Intune unused; scenarios 260 (Business Premium -> Business Standard) and 255 (Microsoft
        # 365 E3 -> Office 365 E1) take Intune away and will read this evidence. A seat without one of these traits has NO IntuneAppProtection key on its tenant -- the collector never
        # ran, which is the state every figure, confidence and sentence of a seat keeps until a scenario reads the key. The collector's result holds HashSets and a List, which a data
        # file cannot, so each trait states its evidence as PLAIN DATA under the worker op _IntuneAppProtection and the worker builds the collector's own object from it, refusing a
        # form that states a flag or a count as text or a state no run produces (SeatSweep.Worker.ps1, ConvertTo-SweepIntuneAppProtection). The five fields a reader decides on are
        # required -- Loaded, Complete, FailureReason, PolicyCount, ScopeComplete -- and the rest is optional and stands for what the collector leaves empty. The account is the Base
        # UPN; a set that does not hold it holds the colleague other.user@contoso.com, so "the account is in no set" is read off sets that are not empty. Seven states, each a complete
        # evidence object of the kind the collector returns:
        #   mamAbsent        -- a complete read of a tenant with no app management policy at all: the bounded absence (two list calls, nothing else)
        #   mamCovered       -- one policy (iOS app protection) assigned to all users, no exclusion: every account is covered, this one included
        #   mamPossible      -- one policy whose assignment carries a filter: the account is in PossiblyCoveredUpns, the scope read in full
        #   mamUnresolved    -- one policy whose scope was not read in full (a group lookup failed for a policy that could reach anyone, so UnresolvedAllExcept holds one entry that
        #                       knows no exclusion): the account is in no set, ScopeComplete is false and its reach is open
        #   mamNotCovered    -- one policy assigned to a group the account is not in, the scope read in full: policies exist and none is assigned to this account
        #   mamResolvedPartial -- ScopeComplete false: one all-users policy whose exclusion group failed AFTER naming this account (UnresolvedAllExcept holds that one entry, which
        #                       knows this account is excluded), the account in no covering set: its reach is RESOLVED despite the partial read, so it reads NotCovered
        #   mamUnresolvedNamed -- ScopeComplete false: a read named this account (UnresolvedUpns) for a policy whose exclusions were not all read: its reach is open
        #   mamUnknownScope  -- the read was refused for lack of DeviceManagementApps.Read.All (FailureReason MissingScope, nothing read): UNKNOWN beside a zero count. ScopeComplete is
        #                       false: the collector never reports a complete scope on a failed enumeration
        #   mamUnknownPaging -- a later page failed after a policy that reaches all users had been read (FailureReason PagingFailure): UNKNOWN beside a positive count that would
        #                       cover the account if the read were taken as complete
        mamAbsent = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 0; ScopeComplete = $true } }
        mamCovered = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $true; RegistrationsRead = $true
            TypeCounts = @{ iosManagedAppProtection = 1 }
            AllUsersPolicyExclusions = @( @{ ExcludedUpns = @() } ) } }
        mamPossible = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $true; RegistrationsRead = $true
            TypeCounts = @{ iosManagedAppProtection = 1 }
            CoveredUpns = @('other.user@contoso.com'); PossiblyCoveredUpns = @('testuser@contoso.com') } }
        mamUnresolved = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $false; RegistrationsRead = $true
            TypeCounts = @{ iosManagedAppProtection = 1 }
            CoveredUpns = @('other.user@contoso.com')
            UnresolvedAllExcept = @( @{ KnownNotReached = @() } ) } }
        mamResolvedPartial = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $false; RegistrationsRead = $true
            TypeCounts = @{ iosManagedAppProtection = 1 }
            CoveredUpns = @('other.user@contoso.com')
            UnresolvedAllExcept = @( @{ KnownNotReached = @('testuser@contoso.com') } ) } }
        mamUnresolvedNamed = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $false; RegistrationsRead = $true
            TypeCounts = @{ iosManagedAppProtection = 1 }
            CoveredUpns = @('other.user@contoso.com')
            UnresolvedUpns = @('testuser@contoso.com') } }
        mamNotCovered = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $true; RegistrationsRead = $true
            TypeCounts = @{ iosManagedAppProtection = 1 }
            CoveredUpns = @('other.user@contoso.com') } }
        mamUnknownScope = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $false; FailureReason = 'MissingScope'; PolicyCount = 0; ScopeComplete = $false
            UnreadSources = @('managedAppPolicies', 'windowsManagedAppProtections') } }
        mamUnknownPaging = @{ _IntuneAppProtection = @{
            Loaded = $true; Complete = $false; FailureReason = 'PagingFailure'; PolicyCount = 1; ScopeComplete = $false; RegistrationsRead = $true
            UnreadSources = @('managedAppPolicies')
            TypeCounts = @{ iosManagedAppProtection = 1 }
            AllUsersPolicyExclusions = @( @{ ExcludedUpns = @() } ) } }
        # 2026-11-03, Lane B (B2): Exchange Online not connected this run (a -SkipEXO run, or a failed connection) on the seat's own tenant, so Test-ExoDataVerified reads false and
        # 256 reaches the arm where hold and archive could not be checked and it compares Plan 1 with Plan 2 at Savings 0. No other seat could reach that arm: the shared tenant is
        # connected.
        exoUnverified = @{ _Tenant = @{ ExoConnected = $false } }
        # 2026-11-03, Lane D (the per-licence grace window): the per-licence assignment-state evidence. Build-UserContext keeps, for every held part number, the instant THAT licence's own
        # assignment state last changed and how far it can be believed (ctx.LicenseStateBySku, read against the run's instant ctx.LicenseStateAsOfUtc), and this lane makes the cards of
        # 095, 176 and 178 defer a licence whose own state changed less than the window their check reads ago (the owner's "per window" policy of 2026-11-02); a licence with no usable
        # date is never deferred. Each trait sets ONE age for every held licence ('*' = every held part number the table does not name), so a shape differs from its twin by that one fact. The windows
        # of the lane's arms are 90 days (095) and 30 and 27 days (the activation and Power BI arms):
        #   licRecent  -- 5 days: inside every window;
        #   licMid     -- 45 days: inside the 90-day windows and past the 30-day and 27-day ones, the seat where a rule per window and a single flat one part;
        #   licMature  -- 400 days: past every window, the control that the evidence alone defers nothing;
        #   licUnknown -- a blank date: the row exists and carries no date, so the quality is Missing and the licence keeps the decision it had before this evidence existed;
        #   licFuture  -- a date 3 days AFTER the run's instant (a negative age): a skewed clock, quality Future, not believed, never deferred;
        #   licMixed   -- the add-on licences at 5 days and every other held licence at 400: on SPE_E3 + POWER_BI_PRO + PBI_PREMIUM_PER_USER the Premium Per User licence is recent and the
        #                 Pro licence mature, the mixed-licence seat that a per-licence date separates and the account-wide maximum cannot. The Premium Per User ADD-ON (PBI_PREMIUM_PER_USER_ADDON) is one of
        #                 the add-ons: on SPE_E3 + POWER_BI_PRO + PBI_PREMIUM_PER_USER_ADDON the add-on is recent and the standalone Pro mature, the seat 178's hold-with rule reads.
        # A shape that carries none of these keeps the empty map the class declares: every licence reads Missing, which is the decision the cards made before.
        licRecent  = @{ _LicenseStates = @{ '*' = 5 } }
        licMid     = @{ _LicenseStates = @{ '*' = 45 } }
        licMature  = @{ _LicenseStates = @{ '*' = 400 } }
        licUnknown = @{ _LicenseStates = @{ '*' = '' } }
        licFuture  = @{ _LicenseStates = @{ '*' = -3 } }
        licMixed   = @{ _LicenseStates = @{ '*' = 400; 'M365_TEAMS_PREMIUM' = 5; 'MCOMEETADV' = 5; 'VISIOCLIENT' = 5; 'PROJECTPROFESSIONAL' = 5; 'PROJECTESSENTIALS' = 5; 'VISIOONLINE_PLAN1' = 5; 'PBI_PREMIUM_PER_USER' = 5; 'PBI_PREMIUM_PER_USER_ADDON' = 5 } }
        # 2026-11-07, Lane C: the Entra governance evidence (EntraCollection's Get-EntraGovernanceEvidence; TenantContext key EntraGovernance) that scenario 200's Entra ID P2 ->
        # P1 downgrade reads (and 232's consolidation of the same P2, which follows 200). A seat without one of these traits has NO EntraGovernance key -- the collector never ran,
        # and 200 keeps its figure, confidence and text. Plain data under the worker op _EntraGovernance (SeatSweep.Worker.ps1, ConvertTo-SweepEntraGovernance). The account is the
        # Base UPN; a set that does not hold it holds the colleague other.user@contoso.com.
        #   govAbsent           -- a complete read, nobody depends on any feature: the booked figure stays, the measured features and the Azure exclusion are named
        #   govPresent          -- the account is an eligible member of a PIM-managed group: Savings 0, the dependency named, no claim stamp (232 books on its own evidence)
        #   govUnknownScope     -- the access reviews were refused for lack of consent (open for everyone): C-Unknown, Savings 0 at Review, 232 follows
        #   govUnknownDiscovery -- PIM-managed groups could not all be discovered (PimGroups and Approvers open for everyone): C-Unknown
        #   govSettled          -- a partial PIM for Groups read that settles THIS account (it is in Except): per account, Absent -- the booked figure stays
        #   govNamed            -- a partial PIM for Groups read that names this account: Unknown for this account
        govAbsent = @{ _EntraGovernance = @{ Loaded = $true; Complete = $true; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = ''; AccessPackages = '' } } }
        govPresent = @{ _EntraGovernance = @{ Loaded = $true; Complete = $true; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = ''; AccessPackages = '' }
            DependentUpns = @{ PimGroups = @('testuser@contoso.com', 'other.user@contoso.com') } } }
        govUnknownScope = @{ _EntraGovernance = @{ Loaded = $true; Complete = $false; FeatureReasons = @{ PimGroups = ''; Approvers = ''; AccessReviews = 'MissingScope'; AccessPackages = '' }
            DependentUpns = @{ Approvers = @('other.user@contoso.com') }
            UnresolvedAllExcept = @( @{ Feature = 'AccessReviews'; Except = @() } ) } }
        govUnknownDiscovery = @{ _EntraGovernance = @{ Loaded = $true; Complete = $false; GroupDiscoveryComplete = $false
            FeatureReasons = @{ PimGroups = 'GroupDiscovery'; Approvers = 'GroupDiscovery'; AccessReviews = ''; AccessPackages = '' }
            UnresolvedAllExcept = @( @{ Feature = 'PimGroups'; Except = @() }, @{ Feature = 'Approvers'; Except = @() } ) } }
        govSettled = @{ _EntraGovernance = @{ Loaded = $true; Complete = $false; FeatureReasons = @{ PimGroups = 'Partial'; Approvers = ''; AccessReviews = ''; AccessPackages = '' }
            DependentUpns = @{ PimGroups = @('other.user@contoso.com') }
            UnresolvedAllExcept = @( @{ Feature = 'PimGroups'; Except = @('testuser@contoso.com') } ) } }
        govNamed = @{ _EntraGovernance = @{ Loaded = $true; Complete = $false; FeatureReasons = @{ PimGroups = 'Partial'; Approvers = ''; AccessReviews = ''; AccessPackages = '' }
            UnresolvedUpns = @{ PimGroups = @('testuser@contoso.com') }
            UnresolvedAllExcept = @( @{ Feature = 'PimGroups'; Except = @('testuser@contoso.com') } ) } }
        # Audit finding 37: the Exchange data loss prevention evidence scenarios 120, 130 and 275 read before a change takes Exchange Online Plan 2 away
        # (TenantContext.ComplianceData in the collector's shape). A seat without one of these traits keeps the tenant's completed, empty DLP read; dlpUnread takes it away.
        #   dlpClear      -- a complete read with no policy: confirmed not covered, every figure as before the change
        #   dlpCovered    -- one enforced policy on every Exchange mailbox
        #   dlpExcluded   -- the same policy with a sender-group exception that names the account as a direct member
        #   dlpSimulation -- the same policy in simulation mode
        #   dlpDenied     -- the policy read was refused
        # disSpoDlpSurvivor switches the SharePoint plan off on the standalone SharePoint (Plan 2) licence, so it no longer keeps the DLP right.
        dlpClear = @{ _Tenant = @{ ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicyCount = 0; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{}; DlpIdentityUpns = @('testuser@contoso.com') } } }
        dlpCovered = @{ _Tenant = @{ ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicyCount = 1; DlpUserScope = @{}; DlpSenderGroups = @{}; DlpIdentityUpns = @('testuser@contoso.com')
            DlpPolicies = @( @{ Name = 'Synthetic policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All'); ExchangeSender = @(); ExchangeSenderException = @(); ExchangeSenderMemberOf = @(); ExchangeSenderMemberOfException = @(); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @() } ) } } }
        dlpExcluded = @{ _Tenant = @{ ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicyCount = 1; DlpUserScope = @{}; DlpIdentityUpns = @('testuser@contoso.com')
            DlpSenderGroups = @{ '11111111-1111-1111-1111-111111111111' = @{ Complete = $true; DirectUpns = @('testuser@contoso.com'); AllUpns = @('testuser@contoso.com') } }
            DlpPolicies = @( @{ Name = 'Synthetic policy'; Mode = 'Enable'; Enabled = $true; ExchangeLocation = @('All'); ExchangeSender = @(); ExchangeSenderException = @(); ExchangeSenderMemberOf = @(); ExchangeSenderMemberOfException = @('{"ExternalDirectoryObjectId":"11111111-1111-1111-1111-111111111111","RecipientTypeDetails":"MailUniversalDistributionGroup"}'); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @() } ) } } }
        dlpSimulation = @{ _Tenant = @{ ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicyCount = 1; DlpUserScope = @{}; DlpSenderGroups = @{}; DlpIdentityUpns = @('testuser@contoso.com')
            DlpPolicies = @( @{ Name = 'Synthetic policy'; Mode = 'TestWithNotifications'; Enabled = $true; ExchangeLocation = @('All'); ExchangeSender = @(); ExchangeSenderException = @(); ExchangeSenderMemberOf = @(); ExchangeSenderMemberOfException = @(); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @() } ) } } }
        dlpUnread = @{ _Tenant = @{ ComplianceData = @{} } }
        dlpDenied = @{ _Tenant = @{ ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $false; DlpReadState = 'AccessDenied'; DlpPolicyCount = 0; DlpPolicies = @(); DlpUserScope = @{}; DlpSenderGroups = @{}; DlpIdentityUpns = @() } } }
        disSpoDlpSurvivor = @{ _DisabledPlans = @{ 'SHAREPOINTENTERPRISE' = @('SHAREPOINTENTERPRISE') } }
    }

    # -- shapes: an ordered list of traits each (the worker sorts shape names for a stable seat
    #    order). The g* shapes are licensed guests on every axis 125-GuestReview prices; the
    #    nonGuest* shapes keep the non-guest scenarios in the sweep. --
    Shapes = @{
        exWebImap                          = @('exchangeRows', 'webOnly', 'imapDated')
        exWebImapPlan2Off                  = @('exchangeRows', 'webOnly', 'imapDated', 'disStandaloneP2')
        exLegacyHold = @('exchangeRows','emailOnly','legacyPop','hold')
        exLegacyAutoExp = @('exchangeRows','emailOnly','legacyPop','autoExp')
        exLegacyLarge = @('exchangeRows','emailOnly','legacyPop','bigMbx')
        exLegacyHoldCaMdo = @('exchangeRows','emailOnly','legacyPop','hold','ca','mdo')
        exMeasuredLegacy = @('exchangeRows','emailOnly','legacyPop')
        exMeasuredLegacyArchive = @('exchangeRows','emailOnly','legacyPop','archive')
        exMeasuredLegacyArchive0 = @('exchangeRows','emailOnly','legacyPop','archiveMeasured0')
        exMeasuredLegacyArchiveBelow = @('exchangeRows','emailOnly','legacyPop','archiveMeasuredBelow')
        exMeasuredLegacyArchiveExact = @('exchangeRows','emailOnly','legacyPop','archiveMeasuredExact')
        exMeasuredLegacyArchiveAbove = @('exchangeRows','emailOnly','legacyPop','archiveMeasuredAbove')
        # 2026-10-02: a POP3-only account that also uses Office on the web, and one with a stale
        # Intune device -- the two legacy-protocol profiles on which a later card (145, 220; 226)
        # can book, so its stand-down beside 130's whole-stack replacement is visible here. Since
        # the 2026-10-03 follow-up the web use stops 130 booking (145 and 220 book there instead),
        # and exLegacyMobile carries their stand-down on the Business stacks.
        exLegacyWeb = @('exchangeRows','webOnly','webWord','legacyPop')
        exLegacyStaleDevice = @('exchangeRows','emailOnly','legacyPop','staleDevice')
        # 2026-10-03 (round 2): a MEMBER legacy-protocol mailbox that forwards externally -- the
        # grid's only forward sat on a guest shape, where 125 claims first -- so 135's forward-only
        # card meets 130's replacement here. It sends mail, so 135 is held (audit finding 29); its Inbound twin books the remainder.
        exLegacyForward = @('exchangeRows','emailOnly','legacyPop','b2bFwd','fwdSends')
        # 2026-10-03, the follow-up: the human-use signals and their controls on a POP3-only
        # account, and the dormant forward that reaches 135's dormant branch.
        exLegacyMobile = @('exchangeRows','mobileOnly','legacyPop')
        exLegacyWebOutlook = @('exchangeRows','webOnly','webOutlookOnly','legacyPop')
        exLegacyCpcHours = @('exchangeRows','emailOnly','legacyPop','cpcHours')
        exLegacyPbiViewer = @('exchangeRows','emailOnly','legacyPop','pbiViewer')
        exLegacyPbiUnknown = @('exchangeRows','emailOnly','legacyPop','pbiUnknown')
        exLegacyForwardDormant = @('exchangeRows','emailOnly','legacyPop','b2bFwd','dormant','fwdSends')
        # 2026-10-03 (owner ruling, second step): 135's own activity gates read the same three uses
        # as 130. Member forward-only mailboxes with Office on the web (with POP3, and with no legacy
        # protocol at all -- the ruling's own population), with Cloud PC hours, and a phone-only
        # control, so the sweep sees the reclaim stand down and the fitting card book instead.
        exLegacyForwardWeb = @('exchangeRows','webOnly','webWord','legacyPop','b2bFwd','fwdInbound')
        exForwardWeb = @('exchangeRows','webOnly','webWord','b2bFwd','fwdInbound')
        # The production twin on an Exchange-only licence, whose apps report can name only Outlook on
        # the web: OWA is email, so it is no reason to hold 135 (the control for exForwardWeb). It sends mail; its Inbound twin books.
        exForwardWebOutlook = @('exchangeRows','webOnly','webOutlookOnly','b2bFwd','fwdAppSends')
        exForwardCpcHours = @('exchangeRows','emailOnly','b2bFwd','cpcHours','fwdInbound')
        exForwardMobile = @('exchangeRows','mobileOnly','b2bFwd','fwdAppSends')
        # 2026-10-05 (the downgrades beside the forward-only reclaim): 135 nets every card booked before
        # it and the cards after it stand down beside a booked one. A census of every shape here with an
        # external low-mail forward added showed the later cards that booked beside it; these reach them
        # all. The email-only member forward (the Kiosk, E1, Business Standard, Entra ID P1, arbitrage,
        # bundle, E5 voice, Defender, Intune and archive cards), the same with a measured archive (the
        # bundle opportunity), the dormant forward with no mail (135's dormant branch beside the
        # dormancy removal it now nets to 0), the email-only forward with a Mac activation (the Windows
        # reclaim 185's stand-down releases), and two guest mailboxes that forward with no measured mail
        # (the standalone Exchange and F3 -> F1 cards, and 135 beside 125's guest review without a
        # legacy protocol).
        exForwardEmailOnly = @('exchangeRows','emailOnly','b2bFwd','fwdSends')
        exForwardArchiveWarning = @('exchangeRows','emailOnly','archiveWarningNative','b2bFwd','fwdSends')
        exForwardDormant = @('exchangeRows','b2bFwd','dormant','fwdZero')
        exForwardMac = @('exchangeRows','emailOnly','mac','b2bFwd','fwdSends')
        # Round 1 of the review: the idle Cloud PC, the Power BI licence with no events on a complete log and
        # the stale managed device, each on the email-only forward -- the grid carried them only on shapes
        # whose other activity zeroes 135, so the 150 / 176 / 178 / 226 cards met the conversion nowhere.
        exForwardCpcIdle = @('exchangeRows','emailOnly','b2bFwd','cpcIdle','fwdSends')
        exForwardPbiNoEvents = @('exchangeRows','emailOnly','b2bFwd','pbiNoEvents','fwdSends')
        exForwardStaleDevice = @('exchangeRows','emailOnly','b2bFwd','staleDevice','fwdSends')
        # 2026-10-10, the hold rulings: the member removals and the forward-only conversion on a mailbox
        # under litigation hold -- 040's base DORMANT and DORMANT_ADMIN, 030's flat NEVER_SIGNED_IN and
        # 135's low-mail and dormant arms, each at the full figure at Review with the hold note.
        nonGuestDormantHold = @('dormant','hold')
        nonGuestDormantAdminHold = @('dormant','admin','hold')
        nonGuestNeverHold = @('never','hold')
        exForwardEmailOnlyHold = @('exchangeRows','emailOnly','b2bFwd','hold','fwdSends')
        exForwardDormantHold = @('exchangeRows','b2bFwd','dormant','hold','fwdZero')
        # 2026-10-10, fix round 1 (found by the adversarial review): the dormant member on hold whose add-on archive is provably absent --
        # 210's Plan 1 archive-absent route, which is not hold-safe and must stay withdrawn beside the stamped removal. The grid carried
        # no hold shape with the archive-absent facts, so no sweep could see that class. The Base mailbox (1,500 MB) is under the Plan 1
        # quota, so the route is reachable on STANDARDPACK + EXCHANGEARCHIVE_ADDON.
        nonGuestDormantHoldArchiveAbsent = @('dormant','hold','exchangeRows','archiveConfirmedAbsent')
        gMbxFwd = @('guest','exchangeRows','b2bFwd','fwdZero')
        gMbxBigFwd = @('guest','exchangeRows','bigMbx','b2bFwd','fwdZero')
        exMeasuredWeb = @('exchangeRows','webOnly')
        exMeasuredQuiet = @('exchangeRows','otherActivity')
        exMeasuredArchiveQuiet = @('exchangeRows','otherActivity','archive')
        exMeasuredArchiveWeb = @('exchangeRows','webOnly','archive')
        exMeasuredArchiveWeb0 = @('exchangeRows','webOnly','archiveMeasured0')
        exMeasuredArchiveStaleWeb0 = @('exchangeRows','webOnly','archiveMeasuredStale0')
        exArchiveReadFailedWeb = @('exchangeRows','webOnly','archiveReadFailed')
        exCrossPremisesArchiveWeb = @('exchangeRows','webOnly','archiveCrossPremises')
        # 2026-10-02: the same archive on a desktop user, which no Frontline downgrade claims
        # first -- the Business Premium -> Business Standard downgrade's cross-premises exclusion.
        exCrossPremisesArchiveActive = @('exchangeRows','active','archiveCrossPremises')
        exConfirmedArchiveAbsent = @('exchangeRows','webOnly','archiveConfirmedAbsent')
        exMeasuredArchiveWebBelow = @('exchangeRows','webOnly','archiveMeasuredBelow')
        exMeasuredArchiveWebExact = @('exchangeRows','webOnly','archiveMeasuredExact')
        exMeasuredArchiveWebAbove = @('exchangeRows','webOnly','archiveMeasuredAbove')
        exMeasuredAutoExp = @('exchangeRows','webOnly','autoExp')
        exMeasuredHold = @('exchangeRows','webOnly','hold')
        exExoMissedWeb = @('exchangeRows','webOnly','exoMissed')
        exMeasuredCaMdo = @('exchangeRows','webOnly','ca','mdo')
        exMeasuredRead = @('exchangeRows','readOnlyEmail')
        exMeasuredDesktop = @('exchangeRows','webOnly','outlookClient')
        exMeasuredBig = @('exchangeRows','webOnly','bigMbx')
        gMbx               = @('guest')
        # The licensed guest whose only mail client is POP3 (2026-10-04). 125-GuestReview books
        # replacing its whole stack with the Exchange plan the mailbox needs, and 130 proposed the
        # same move and booked it too; 130 now books nothing beside a booked guest review. The
        # forward reaches 135's remainder beside both, the hold 130's Plan 2 reroute, the archive
        # (size unmeasured) its hedge arm, and Office on the web its contradicted arm.
        gLegacy            = @('guest', 'exchangeRows', 'emailOnly', 'legacyPop')
        gLegacyFwd         = @('guest', 'exchangeRows', 'emailOnly', 'legacyPop', 'b2bFwd', 'fwdSends')
        gLegacyHold        = @('guest', 'exchangeRows', 'emailOnly', 'legacyPop', 'hold')
        gLegacyArchive     = @('guest', 'exchangeRows', 'emailOnly', 'legacyPop', 'archive')
        gLegacyWeb         = @('guest', 'exchangeRows', 'webOnly', 'webWord', 'legacyPop')
        gMbxCa             = @('guest', 'ca')
        gMbxMdo            = @('guest', 'mdo')
        gMbxCaMdo          = @('guest', 'ca', 'mdo')
        gMbxCaMdoMac       = @('guest', 'ca', 'mdo', 'mac')
        gMbxMac            = @('guest', 'mac')
        gMbxCaMac          = @('guest', 'ca', 'mac')
        gNoMbx             = @('guest', 'noMbx')
        gNoMbxCa           = @('guest', 'noMbx', 'ca')
        gNoMbxCaMac        = @('guest', 'noMbx', 'ca', 'mac')
        gNoMbxCaMdoMac     = @('guest', 'noMbx', 'ca', 'mdo', 'mac')
        gEmailOnly         = @('guest', 'emailOnly')
        gEmailOnlyCa       = @('guest', 'emailOnly', 'ca')
        gEmailOnlyMac      = @('guest', 'emailOnly', 'mac')
        gEmailOnlyCaMdoMac = @('guest', 'emailOnly', 'ca', 'mdo', 'mac')
        gActive            = @('guest', 'active')
        gActiveCa          = @('guest', 'active', 'ca')
        gActiveCaMdo       = @('guest', 'active', 'ca', 'mdo')
        gActiveMac         = @('guest', 'active', 'mac')
        gActiveCaMdoMac    = @('guest', 'active', 'ca', 'mdo', 'mac')
        gWebOnly           = @('guest', 'webOnly')
        gWebOnlyCa         = @('guest', 'webOnly', 'ca')
        gWebOnlyMac        = @('guest', 'webOnly', 'mac')
        gDormant           = @('guest', 'dormant')
        gDormantCa         = @('guest', 'dormant', 'ca')
        gNever             = @('guest', 'never')
        gBigData           = @('guest', 'active', 'bigData')
        gMbxCaBigOd        = @('guest', 'ca', 'bigOd')
        gSharedMbx         = @('guest', 'sharedMbx')
        gNoMbxMdo          = @('guest', 'noMbx', 'mdo')
        gNoMbxMdoMac       = @('guest', 'noMbx', 'mdo', 'mac')
        # 5 GB of OneDrive on a no-mailbox guest (125's data-at-risk note fires above 100 MB);
        # the prototype called these *BigOd* while setting 5000 -- renamed to say what they set.
        gNoMbxOd5g         = @('guest', 'noMbx', 'od5g')
        gNoMbxCaOd5g       = @('guest', 'noMbx', 'ca', 'od5g')
        gNoMbxCaMdo        = @('guest', 'noMbx', 'ca', 'mdo')
        gSharedMbxMdo      = @('guest', 'sharedMbx', 'mdo')
        gSharedMbxHold     = @('guest', 'sharedMbx', 'hold')
        gSharedMbxBig      = @('guest', 'sharedMbx', 'bigMbx')
        gRoom              = @('guest', 'room')
        gNoMbxCaDisP1      = @('guest', 'noMbx', 'ca', 'dropP1')
        gNoMbxMdoDisMdo    = @('guest', 'noMbx', 'mdo', 'dropMdo')
        gMbxCaDisP1        = @('guest', 'ca', 'dropP1')
        gNoMbxCaMdo2       = @('guest', 'noMbx', 'ca', 'mdo', 'od5g')
        # 2026-09-07: the guest MAILBOX facts on a MEMBER-style guest. Until now the only
        # hold / oversized guest mailboxes on the grid were the SHARED ones (gSharedMbxHold /
        # gSharedMbxBig), where 020 and 025 also fire, so the replacement plan 125 prices on a
        # plain guest mailbox with a hold, an archive, 45 GB+ of content or an unmeasured
        # size was unreachable here.
        gMbxHold           = @('guest', 'hold')
        gMbxBig            = @('guest', 'bigMbx')
        gMbxArchive        = @('guest', 'archive')
        gMbxArchive0       = @('guest', 'archiveMeasured0')
        gMbxArchiveBelow   = @('guest', 'archiveMeasuredBelow')
        gMbxArchiveExact   = @('guest', 'archiveMeasuredExact')
        gMbxArchiveAbove   = @('guest', 'archiveMeasuredAbove')
        gMbxAutoExp        = @('guest', 'autoExp')
        gMbxSizeUnmeasured = @('guest', 'sizeUnmeasured')
        # The B2B-invited guest, with and without Conditional Access in scope: the mailbox
        # leg is dropped, the CA leg is not.
        gMbxB2b            = @('guest', 'b2bInvited')
        gMbxCaB2b          = @('guest', 'ca', 'b2bInvited')
        gMbxB2bActive      = @('guest', 'ca', 'b2bInvited', 'b2bActive')
        gMbxB2bFwd         = @('guest', 'ca', 'b2bInvited', 'b2bFwd')
        gMbxB2bNoRow       = @('guest', 'ca', 'b2bInvited', 'b2bNoRow')
        gMbxB2bHold        = @('guest', 'ca', 'b2bInvited', 'hold')
        gMbxB2bArchive     = @('guest', 'ca', 'b2bInvited', 'archive')
        gMbxB2bAutoExp     = @('guest', 'ca', 'b2bInvited', 'autoExp')
        gMbxB2bSizeUnmeasured = @('guest', 'ca', 'b2bInvited', 'sizeUnmeasured')
        gMbxB2bBig         = @('guest', 'ca', 'b2bInvited', 'bigMbx')
        nonGuestActive     = @('active')
        # Audit finding 36: cards 190, 260 and 278 hold on the first two and disclose on the last; card 271 is withheld on the first and the third.
        nonGuestActiveSharedYes           = @('active', 'sharedYes')
        nonGuestActiveSharedUnread        = @('active', 'sharedUnread')
        nonGuestActiveSharedUnreadWindows = @('active', 'sharedUnread', 'windowsApps')
        nonGuestActiveSharedNotMeasured   = @('active', 'sharedNotMeasured')
        nonGuestEmailOnly  = @('emailOnly')
        # The tenant's Azure Virtual Desktop reading on the seats cards 255, 256 and 260 move: held where unread or in use, booked with a note on no use.
        nonGuestEmailOnlyAvdUnread = @('emailOnly', 'avdUnread')
        nonGuestEmailOnlyAvdInUse  = @('emailOnly', 'avdInUse')
        nonGuestEmailOnlyAvdNoUse  = @('emailOnly', 'avdNoUse')
        nonGuestActiveAvdUnread    = @('active', 'avdUnread')
        # 050's move of an idle account to Office 365 E1 and 130's replacement of every license by an Exchange Online plan.
        nonGuestNoActAvdUnread     = @('avdUnread')
        nonGuestNoActAvdInUse      = @('avdInUse')
        exMeasuredLegacyAvdUnread  = @('exchangeRows','emailOnly','legacyPop','avdUnread')
        exMeasuredLegacyAvdInUse   = @('exchangeRows','emailOnly','legacyPop','avdInUse')
        # Audit finding 26: the email-only member crossed with each OneDrive storage state (nonGuestEmailOnly itself is the no-usage-row seat).
        nonGuestEmailOnlyOdEmpty = @('emailOnly', 'odEmpty')
        nonGuestEmailOnlyOdOneByte = @('emailOnly', 'odOneByte')
        nonGuestEmailOnlyOd50g = @('emailOnly', 'od50g')
        nonGuestEmailOnlyOd1k = @('emailOnly', 'od1k')
        nonGuestEmailOnlyOdBlankBytes = @('emailOnly', 'odBlankBytes')
        nonGuestEmailOnlyOdFilesNoBytes = @('emailOnly', 'odFilesNoBytes')
        nonGuestEmailOnlyOdBytesNoFiles = @('emailOnly', 'odBytesNoFiles')
        # Audit finding 27: the base seat is measured empty now, so the no-usage-row seat of finding 26 is its own shape; and the web-only member with a
        # measured mailbox (the seat 190 and 255 offer Office 365 E1) crossed with each storage state that decides the E3 to E1 routes.
        nonGuestEmailOnlyOdNoRow = @('emailOnly', 'odNoRow')
        # The email-only member on the same boundary: on the whole scenario set a web-only seat can be claimed by an earlier card (the frontline
        # routes), and the email-only one is the seat 255 prices and 256 would offer a standalone Exchange plan.
        nonGuestEmailOnlyOd1TbLess1 = @('emailOnly', 'od1TbLess1')
        nonGuestEmailOnlyOd1Tb = @('emailOnly', 'od1Tb')
        nonGuestEmailOnlyOd1TbPlus1 = @('emailOnly', 'od1TbPlus1')
        nonGuestEmailOnlyOd2Tb = @('emailOnly', 'od2Tb')
        nonGuestEmailOnlyOdNoBytesColumn = @('emailOnly', 'odNoBytesColumn')
        exMeasuredWebOdNoRow = @('exchangeRows', 'webOnly', 'odNoRow')
        exMeasuredWebOd1TbLess1 = @('exchangeRows', 'webOnly', 'od1TbLess1')
        exMeasuredWebOd1Tb = @('exchangeRows', 'webOnly', 'od1Tb')
        exMeasuredWebOd1TbPlus1 = @('exchangeRows', 'webOnly', 'od1TbPlus1')
        exMeasuredWebOd2Tb = @('exchangeRows', 'webOnly', 'od2Tb')
        exMeasuredWebOdBlankBytes = @('exchangeRows', 'webOnly', 'odBlankBytes')
        exMeasuredWebOdNoBytesColumn = @('exchangeRows', 'webOnly', 'odNoBytesColumn')
        nonGuestMac        = @('active', 'mac')
        nonGuestDormant    = @('dormant')
        nonGuestNever      = @('never')
        nonGuestDormantRecv          = @('dormant', 'receiveOnly')
        nonGuestDormantAdmin         = @('dormant', 'admin')
        nonGuestDormantAdminRecv     = @('dormant', 'admin', 'receiveOnly')
        nonGuestDormantAdminRecvNi   = @('dormant', 'admin', 'receiveOnly', 'recentNi')
        nonGuestDormantDirSyncRecv   = @('dormant', 'dirSyncRole', 'receiveOnly')
        # Audit finding 07, partial role coverage: the known direct holder of an incompletely read role (a confirmed admin whose role-based policy
        # scope is open), and the account whose membership is unresolved, active and dormant (the dormant one shows 040's hold).
        nonGuestActiveAdminRoleScopeOpen = @('active', 'admin', 'roleScopeOpen')
        nonGuestActiveRoleOpen           = @('active', 'roleAllOpen')
        nonGuestDormantRoleOpen          = @('dormant', 'roleAllOpen')
        nonGuestActiveLowRoleOpen        = @('active', 'roleLowOpen')
        disabledArchiveMeasured = @('disabled', 'archiveMeasured')
        neverArchiveMeasured    = @('never', 'archiveMeasured')
        dormantArchiveMeasured  = @('dormant', 'archiveMeasured')
        nonGuestNoAct      = @()
        nonGuestArchiveWarningNative   = @('exchangeRows', 'emailOnly', 'archiveWarningNative')
        nonGuestArchiveWarningExpanded = @('exchangeRows', 'emailOnly', 'archiveWarningExpanded')
        # 2026-09-06, the add-on-beside-shared-mailbox-downgrade class: the MEMBER half of the
        # seats its arm table measured. gSharedMbxBig above is the guest twin, and on a guest the
        # pre-existing GUEST_REVIEW stand-downs already silence 200/232, so the guest shape alone
        # could not reach the class. 020 RETAINS a mailbox this size and 025 books the downgrade.
        nonGuestSharedMbxBig    = @('sharedMbx', 'bigMbx')
        nonGuestSharedMbxBigMdo = @('sharedMbx', 'bigMbx', 'mdo')
        # 2026-09-06 round 3: the MEMBER hold-bound shared mailbox. 020 books its hold arm at 0
        # and 025 returns on the hold key, so neither of 105's whole-account terms engages --
        # which is where the 070-plus-105 pair on one Teams Phone licence was largest, and the
        # gSharedMbxHold twin above was the only shape reaching it.
        nonGuestSharedMbxHold   = @('sharedMbx', 'hold')
        # 2026-09-07, the compliance-netting legs: the MEMBER shared mailbox that is
        # oversize AND in BOTH Conditional Access and Defender for Office 365 scope. 020
        # retains at 0 and 025 books the downgrade, so both replacement legs are owed on the
        # figure. nonGuestSharedMbxBigMdo above reaches the MDO leg alone; NOTHING on the
        # grid reached the Entra ID P1 one, so a PASS could not have been evidence for it.
        nonGuestSharedMbxBigCaMdo = @('sharedMbx', 'bigMbx', 'ca', 'mdo')
        # 2026-10-12, the Copilot-on-a-shared-mailbox class: a MEMBER shared mailbox with no mail and no
        # workload activity, without and with Defender for Office 365 scope -- 020's Tier-1 removal and its
        # Tier-2 swap, each the only claimant left on the seat (025 returns on the key, 026 on the booked
        # figure), so 100's reclaim arm is reached with the Copilot usage report loaded.
        nonGuestSharedMbxIdle    = @('sharedMbx', 'idleMbx')
        nonGuestSharedMbxIdleMdo = @('sharedMbx', 'idleMbx', 'mdo')
        # 2026-10-01, the switched-off archive plan (the _DisabledPlans traits), each shape beside
        # a twin without it, on every seat class that reads the archive token: an active member
        # (070's duplicates, 210's archive add-on), a disabled account under a hold (010's
        # inactive-mailbox route) and as a shared mailbox with an archive (010's archive arm), a
        # room under a hold (160), the archive-warning thresholds, an oversized mailbox and one near its quota (170),
        # and an archive measured empty (210's over-licensed arm). On a stack that holds no
        # licence a trait names, the seat is its twin.
        nonGuestActiveDisBpArchive     = @('active', 'disBpArchive')
        nonGuestActiveDisAddonArchive  = @('active', 'disAddonArchive')
        nonGuestActiveDisServerArchive = @('active', 'disServerArchive')
        nonGuestActiveDisStandaloneP1  = @('active', 'disStandaloneP1')
        nonGuestActiveDisBpExchange    = @('active', 'disBpExchange')
        nonGuestActiveDisE3Exchange    = @('active', 'disE3Exchange')
        nonGuestActiveDisE5Exchange    = @('active', 'disE5Exchange')
        nonGuestActiveDisE3SharePoint  = @('active', 'disE3SharePoint')
        nonGuestActiveDisStandaloneP2  = @('active', 'disStandaloneP2')
        nonGuestActiveDisP1Both        = @('active', 'disP1Both')
        nonGuestActiveDisArchiveBoth   = @('active', 'disArchiveBoth')
        nonGuestActiveDisP2Both        = @('active', 'disP2Both')
        # 2026-10-08, the unpriced-licence class: a disabled account with no mailbox fact, and the
        # same as a shared mailbox with no archive and no hold, so the two cards 010 gives a
        # disabled account holding only a licence the catalogue cannot price (the standard paid
        # removal and the shared-mailbox one) are reached on a seat of their own. The archive and
        # hold shapes around them reach 010's other arms first.
        disabledPlain                  = @('disabled')
        disabledShared                 = @('disabled', 'sharedMbx')
        disabledHold                   = @('disabled', 'hold')
        disabledHoldDisBpArchive       = @('disabled', 'hold', 'disBpArchive')
        disabledHoldDisAddonArchive    = @('disabled', 'hold', 'disAddonArchive')
        disabledHoldDisServerArchive   = @('disabled', 'hold', 'disServerArchive')
        # Audit finding 01: the disabled account whose marker is an eDiscovery hold (keeps the route), an exclusion
        # or unresolved (the review card at 0), alone, with OneDrive data and as a shared mailbox; and the enabled
        # seats whose money must not move on such a marker (dormant, never signed in, the Exchange right-size arm,
        # a shared mailbox, a guest, an unlicensed mailbox holder is a stack of its own).
        disabledHoldEDiscovery         = @('disabled', 'holdEDiscovery')
        disabledHoldEDiscoveryOd       = @('disabled', 'holdEDiscovery', 'bigData')
        disabledHoldExclusion          = @('disabled', 'holdExclusion')
        disabledHoldUnresolved         = @('disabled', 'holdUnresolved')
        disabledSharedHoldExclusion    = @('disabled', 'sharedMbx', 'holdExclusion')
        nonGuestSharedMbxHoldExclusion = @('sharedMbx', 'holdExclusion')
        nonGuestDormantHoldExclusion   = @('dormant', 'holdExclusion')
        nonGuestNeverHoldUnresolved    = @('never', 'holdUnresolved')
        exMeasuredHoldExclusion        = @('exchangeRows', 'webOnly', 'holdExclusion')
        gMbxHoldExclusion              = @('guest', 'holdExclusion')
        disabledSharedArchive               = @('disabled', 'sharedMbx', 'archive')
        disabledSharedArchiveDisBpArchive   = @('disabled', 'sharedMbx', 'archive', 'disBpArchive')
        disabledSharedArchiveDisAddonArchive = @('disabled', 'sharedMbx', 'archive', 'disAddonArchive')
        roomHold                       = @('room', 'hold')
        roomHoldDisBpArchive           = @('room', 'hold', 'disBpArchive')
        roomHoldDisAddonArchive        = @('room', 'hold', 'disAddonArchive')
        # 2026-10-03: a member room on its own and with each mailbox fact that needs a licence
        # to stay on it (160-RoomEquipment): past the 50 GB a room carries unlicensed, a size the
        # report never returned, and an auto-expanding archive. Beside a Teams Rooms licence the
        # room's other licences are removal candidates only while something kept supplies those
        # rights -- which is what the Teams Rooms bundle rows decide.
        roomPlain                      = @('room')
        roomBig                        = @('room', 'bigMbx')
        roomSizeUnmeasured             = @('room', 'sizeUnmeasured')
        roomAutoExp                    = @('room', 'autoExp')
        # 2026-11-22 (the follow-up to PR #419): the room states in which 160's closed-negative arm BOOKS with no archive or hold in the way -- sign-in blocked, and no record
        # ever on an account created after Entra's sign-in records begin -- plus the blocked room past 50 GB and with an unmeasured size, where a size-justified Exchange Online
        # Plan 2 is a licence the room may keep. Without them no seat showed 160 booking a suite's removal beside 070's claim that the suite covers a standalone.
        roomDisabled                   = @('room', 'disabled')
        roomCreated2024                = @('room', 'created2024')
        roomBigDisabled                = @('room', 'bigMbx', 'disabled')
        roomSizeUnmeasuredDisabled     = @('room', 'sizeUnmeasured', 'disabled')
        # 2026-11-22: the retained guest shared mailbox WITH a Conditional Access policy in scope (past 50 GB, and on hold) -- 125's replacement legs and 110's gap card on the
        # same seat. The four gSharedMbx* shapes above carry no policy, so no seat showed whether a Teams Rooms licence was read as the guest's Entra ID P1.
        gSharedMbxBigCa                = @('guest', 'sharedMbx', 'bigMbx', 'ca')
        gSharedMbxHoldCa               = @('guest', 'sharedMbx', 'hold', 'ca')
        # 2026-11-22: a guest whose mailbox type the audit did not read because Exchange was not collected on the run (the other blank-type guest shapes, gNoMbx*, are all
        # 'no mailbox object' on a run that did collect Exchange) -- 125's classification review of a Teams Rooms licence on such a guest.
        gNoMbxExoNotCollected          = @('guest', 'noMbx', 'exoUnverified')
        # 2026-10-03: a room with an auto-expanding archive and no hold, sign-in blocked -- the
        # closed-negative arm that BOOKS -- beside its switched-off twin. With no such shape no
        # seat showed 160 booking the archiving add-on and the Exchange Online plan it sits on
        # for removal while they licensed the archive.
        roomAutoExpDisabled                = @('room', 'autoExp', 'disabled')
        roomAutoExpDisabledDisAddonArchive = @('room', 'autoExp', 'disabled', 'disAddonArchive')
        roomHoldDisArchiveAddOnBase            = @('room', 'hold', 'disArchiveAddOnBase')
        roomAutoExpDisabledDisArchiveAddOnBase = @('room', 'autoExp', 'disabled', 'disArchiveAddOnBase')
        nonGuestArchiveWarningNativeDisBpArchive      = @('exchangeRows', 'emailOnly', 'archiveWarningNative', 'disBpArchive')
        nonGuestArchiveWarningNativeDisAddonArchive   = @('exchangeRows', 'emailOnly', 'archiveWarningNative', 'disAddonArchive')
        nonGuestArchiveWarningExpandedDisBpArchive    = @('exchangeRows', 'emailOnly', 'archiveWarningExpanded', 'disBpArchive')
        nonGuestArchiveWarningExpandedDisAddonArchive = @('exchangeRows', 'emailOnly', 'archiveWarningExpanded', 'disAddonArchive')
        exMeasuredBigDisBpArchive         = @('exchangeRows', 'webOnly', 'bigMbx', 'disBpArchive')
        exMeasuredNearQuota               = @('exchangeRows', 'webOnly', 'nearQuotaMbx')
        exMeasuredNearQuotaDisBpArchive   = @('exchangeRows', 'webOnly', 'nearQuotaMbx', 'disBpArchive')
        exMeasuredNearQuotaDisAddonArchive = @('exchangeRows', 'webOnly', 'nearQuotaMbx', 'disAddonArchive')
        exMeasuredArchiveWeb0DisAddonArchive = @('exchangeRows', 'webOnly', 'archiveMeasured0', 'disAddonArchive')
        # 2026-10-03: a frontline compliance add-on's archive plan switched off, each beside its
        # twin above: an active member (070's duplicates), a disabled account under a hold and a
        # disabled shared mailbox with an archive (010), a room under a hold (160) and the native
        # archive-warning threshold (170).
        nonGuestActiveDisF5Archive               = @('active', 'disF5Archive')
        disabledHoldDisF5Archive                 = @('disabled', 'hold', 'disF5Archive')
        disabledSharedArchiveDisF5Archive        = @('disabled', 'sharedMbx', 'archive', 'disF5Archive')
        roomHoldDisF5Archive                     = @('room', 'hold', 'disF5Archive')
        nonGuestArchiveWarningNativeDisF5Archive = @('exchangeRows', 'emailOnly', 'archiveWarningNative', 'disF5Archive')
        # 2026-11-01: the Kiosk plan of an F3 switched off beside Plan 1, each beside its twin (exMeasuredWeb, exMeasuredArchiveWeb0): the measured browser-only
        # mailbox that reaches 205, without and with a measured empty archive.
        exMeasuredWebDisF3Kiosk                  = @('exchangeRows', 'webOnly', 'disF3Kiosk')
        exMeasuredArchiveWeb0DisF3Kiosk          = @('exchangeRows', 'webOnly', 'archiveMeasured0', 'disF3Kiosk')
        # 2026-10-03, EffectiveSkuSet per licence. Office 365 E3 and Microsoft 365 E3/E5 with their
        # own Exchange plan off, beside each twin above, on every seat class that reads the
        # mailbox or archive tokens the suite carries through that plan: a disabled account under
        # a hold and a disabled shared mailbox with an archive (010), a room under a hold (160), the
        # archive-warning threshold, a mailbox near its quota and an oversized one (170), an archive
        # measured empty (210), the archive-rescue seat (080) and a licensed guest (125).
        disabledHoldDisE3Exchange                 = @('disabled', 'hold', 'disE3Exchange')
        disabledHoldDisE5Exchange                 = @('disabled', 'hold', 'disE5Exchange')
        disabledSharedArchiveDisE3Exchange        = @('disabled', 'sharedMbx', 'archive', 'disE3Exchange')
        roomHoldDisE3Exchange                     = @('room', 'hold', 'disE3Exchange')
        nonGuestArchiveWarningNativeDisE3Exchange = @('exchangeRows', 'emailOnly', 'archiveWarningNative', 'disE3Exchange')
        nonGuestArchiveWarningNativeDisE5Exchange = @('exchangeRows', 'emailOnly', 'archiveWarningNative', 'disE5Exchange')
        exMeasuredNearQuotaDisE3Exchange          = @('exchangeRows', 'webOnly', 'nearQuotaMbx', 'disE3Exchange')
        exMeasuredBigDisE3Exchange                = @('exchangeRows', 'webOnly', 'bigMbx', 'disE3Exchange')
        exMeasuredArchiveWeb0DisE3Exchange        = @('exchangeRows', 'webOnly', 'archiveMeasured0', 'disE3Exchange')
        exMeasuredArchiveWebDisE3Exchange         = @('exchangeRows', 'webOnly', 'archive', 'disE3Exchange')
        gMbxDisE3Exchange                         = @('guest', 'disE3Exchange')
        # A plan two held licences carry, off on one, each beside a twin: Business Premium's
        # downgrade (260, under tenant-wide Conditional Access and Defender for Office 365 policy),
        # the frontline downgrade and its archive rescue (080), the non-human premium switch (025),
        # a licensed guest (125) and a mailbox nobody uses Teams on (090).
        nonGuestActiveCaWideMdo                   = @('active', 'caTenantWide', 'mdo')
        nonGuestActiveCaWideMdoDisBpEntraP1       = @('active', 'caTenantWide', 'mdo', 'disBpEntraP1')
        nonGuestActiveCaWideMdoDisEmsEntraP1      = @('active', 'caTenantWide', 'mdo', 'disEmsEntraP1')
        nonGuestActiveCaWideMdoDisBpDefender      = @('active', 'caTenantWide', 'mdo', 'disBpDefender')
        nonGuestActiveCaWideMdoDisE3EntraP1       = @('active', 'caTenantWide', 'mdo', 'disE3EntraP1')
        nonGuestActiveCaWideMdoDisE3Defender      = @('active', 'caTenantWide', 'mdo', 'disE3Defender')
        exMeasuredCaMdoDisE3EntraP1               = @('exchangeRows', 'webOnly', 'ca', 'mdo', 'disE3EntraP1')
        exMeasuredCaMdoDisE3Defender              = @('exchangeRows', 'webOnly', 'ca', 'mdo', 'disE3Defender')
        exMeasuredCaMdoDisEmsEntraP1              = @('exchangeRows', 'webOnly', 'ca', 'mdo', 'disEmsEntraP1')
        exMeasuredArchiveWebCaMdo                 = @('exchangeRows', 'webOnly', 'archive', 'ca', 'mdo')
        exMeasuredArchiveWebCaMdoDisE3EntraP1     = @('exchangeRows', 'webOnly', 'archive', 'ca', 'mdo', 'disE3EntraP1')
        exMeasuredArchiveWebCaMdoDisE3Defender    = @('exchangeRows', 'webOnly', 'archive', 'ca', 'mdo', 'disE3Defender')
        exMeasuredArchiveWebCaMdoDisEmsEntraP1    = @('exchangeRows', 'webOnly', 'archive', 'ca', 'mdo', 'disEmsEntraP1')
        # Beside Business Premium nothing claims the second licence first, so these two decide on
        # the survivor test alone: Business Premium's own Entra ID P1 off beside EMS (the archive
        # rescue) and its own Defender off beside Office 365 E3 (the frontline downgrade).
        exMeasuredArchiveWebCaMdoDisBpEntraP1     = @('exchangeRows', 'webOnly', 'archive', 'ca', 'mdo', 'disBpEntraP1')
        exMeasuredCaMdoDisBpDefender              = @('exchangeRows', 'webOnly', 'ca', 'mdo', 'disBpDefender')
        nonGuestSharedMbxBigCaMdoDisE3EntraP1     = @('sharedMbx', 'bigMbx', 'ca', 'mdo', 'disE3EntraP1')
        nonGuestSharedMbxBigCaMdoDisE3Defender    = @('sharedMbx', 'bigMbx', 'ca', 'mdo', 'disE3Defender')
        nonGuestSharedMbxBigCaMdoDisEmsEntraP1    = @('sharedMbx', 'bigMbx', 'ca', 'mdo', 'disEmsEntraP1')
        gActiveCaMdoDisE3EntraP1                  = @('guest', 'active', 'ca', 'mdo', 'disE3EntraP1')
        gActiveCaMdoDisE3Defender                 = @('guest', 'active', 'ca', 'mdo', 'disE3Defender')
        gActiveCaMdoDisEmsEntraP1                 = @('guest', 'active', 'ca', 'mdo', 'disEmsEntraP1')
        exMeasuredReadDisE5Teams                  = @('exchangeRows', 'readOnlyEmail', 'disE5Teams')
        # 2026-10-03, the tenant-data traits on the active member seat, each a twin of
        # nonGuestActive that differs from it by that one trait.
        nonGuestActiveCpcIdle     = @('active', 'cpcIdle')
        nonGuestActiveCpcLowUse   = @('active', 'cpcLowUse')
        nonGuestActivePbiNoEvents = @('active', 'pbiNoEvents')
        nonGuestActivePbiViewer   = @('active', 'pbiLogViewer')
        # 2026-10-06, Power BI Pro switched off on Microsoft 365 E5, each a twin of a shape above
        # that differs from it by that one trait: the active member (070's held path on the E5 + Power
        # BI Pro stack, 175's swap to the Premium Per User add-on on the E5 + PPU stack), the same with
        # the plan off on the standalone too, and the two activity-log seats (178's shelfware and
        # Premium Per User to Pro arms, beside 175's swap).
        nonGuestActiveDisE5PowerBi            = @('active', 'disE5PowerBi')
        nonGuestActiveDisPowerBiBoth          = @('active', 'disPowerBiBoth')
        nonGuestActiveDisPaFlow               = @('active', 'disPaFlow')
        nonGuestActivePbiNoEventsDisE5PowerBi = @('active', 'pbiNoEvents', 'disE5PowerBi')
        nonGuestActivePbiViewerDisE5PowerBi   = @('active', 'pbiLogViewer', 'disE5PowerBi')
        # 2026-12-18, audit finding 34: the active member viewing content off qualifying capacity, each a twin of
        # nonGuestActive that differs from it by that one trait, and each again with Microsoft 365 E5's Power BI Pro
        # plan switched off. The Premium Per User pair is where 177's compliance cost follows the workspace (Power BI
        # Pro + the add-on instead of the full licence on a stack with no Power BI licence; the add-on instead of
        # nothing with the bundled plan off); the ordinary pair is the control that keeps Power BI Pro and the free
        # plan toggle. Four shapes.
        nonGuestActivePbiViewerPpu                = @('active', 'pbiLogViewerPpu')
        nonGuestActivePbiViewerShared             = @('active', 'pbiLogViewerShared')
        nonGuestActivePbiViewerPpuDisE5PowerBi    = @('active', 'pbiLogViewerPpu', 'disE5PowerBi')
        nonGuestActivePbiViewerSharedDisE5PowerBi = @('active', 'pbiLogViewerShared', 'disE5PowerBi')
        # 2026-10-09, the guest review beside the Power BI activity cards. No grid seat was a licensed
        # guest with an activity log, so no sweep saw 176 book its Pro reclaim beside a booked
        # GUEST_REVIEW (Microsoft 365 E3 + Power BI Pro: 579.24 and 145.20 on a 621.24 stack). The
        # active guest with a mailbox and a view-only log, the same with no events (shelfware) and with
        # an author-only log (176 gives an author no card: the control); the mailbox-less guest with the
        # view-only log, where the guest review is the whole-account Tier-1 arm instead of the increment;
        # and the member author, the twin on which 177 accuses an account with no Power BI licence that
        # the guest twin is outside of.
        gActivePbiViewer        = @('guest', 'active', 'pbiLogViewer')
        gActivePbiNoEvents      = @('guest', 'active', 'pbiNoEvents')
        gActivePbiAuthor        = @('guest', 'active', 'pbiLogAuthor')
        gNoMbxPbiViewer         = @('guest', 'noMbx', 'pbiLogViewer')
        nonGuestActivePbiAuthor = @('active', 'pbiLogAuthor')
        # 2026-10-10, the card-wording batch. 010's other two cards that returned before the unpriced
        # clause was built (the hold card is disabledHold): the disabled account the Exchange sweep did not
        # return (the unverified-Exchange card) and the disabled shared mailbox in Defender policy scope.
        disabledExoMissed   = @('disabled', 'exoMissed')
        disabledSharedMdo   = @('disabled', 'sharedMbx', 'mdo')
        # 135's mail volume: a positive total is exForwardEmailOnlyInbound, a measured zero is gMbxFwd (an
        # Exchange row that reads 0); these two are the absent row, on a member and on a guest.
        exForwardNoRow      = @('emailNoRow', 'b2bFwd')
        gMbxFwdNoRow        = @('guest', 'emailNoRow', 'b2bFwd')
        # 220's file count: the active member's SharePoint row reads 0 (nonGuestActive, without the row,
        # is the absent state), and 280's measured zeros: Exchange and Teams rows that both read 0.
        nonGuestActiveSpRow = @('active', 'spRow')
        nonGuestQuietTeams  = @('exchangeRows', 'otherActivity', 'teamsLow')
        # The positive twins of those two (see spLowUse / teamsLowUse): their cards are unchanged.
        nonGuestActiveSpLowUse = @('active', 'spLowUse')
        nonGuestLowTeams       = @('exchangeRows', 'otherActivity', 'teamsLowUse')
        # 2026-10-22, the first consumers of the Purview audit-log fields (PR 2): each base below is a seat whose arm the BASELINE reaches
        # (the census in the plan's Task 1), crossed with the al* traits so a consumer's change moves a row here and nowhere else.
        # nonGuestNoAct + each of the eighteen audit traits: 050's NO_ACTIVITY seat (a licensed member with no activity at all).
        nonGuestNoActAlLaunch            = @('alLaunch')
        nonGuestNoActAlFlow              = @('alFlow')
        nonGuestNoActAlAgentAuthor       = @('alAgentAuthor')
        nonGuestNoActAlAgentChat         = @('alAgentChat')
        nonGuestNoActAlCopilot           = @('alCopilot')
        nonGuestNoActAlLaunchPartial     = @('alLaunchPartial')
        nonGuestNoActAlZeroUnconfirmed   = @('alZeroUnconfirmed')
        nonGuestNoActAlZeroObserved      = @('alZeroObserved')
        nonGuestNoActAlZeroMeasured      = @('alZeroMeasured')
        nonGuestNoActAlZeroPartial       = @('alZeroPartial')
        nonGuestNoActAlZeroDeadPipeline  = @('alZeroDeadPipeline')
        nonGuestNoActAlLaunchC           = @('alLaunchC')
        nonGuestNoActAlFlowC             = @('alFlowC')
        nonGuestNoActAlAgentAuthorC      = @('alAgentAuthorC')
        nonGuestNoActAlAgentChatC        = @('alAgentChatC')
        nonGuestNoActAlCopilotC          = @('alCopilotC')
        nonGuestNoActAlLaunchPartialC    = @('alLaunchPartialC')
        nonGuestNoActAlMixedC            = @('alMixedC')
        # A 58.6 GB mailbox and no other activity: 050 takes it as NO_ACTIVITY, and with a confirmed launch beside it 170 must take it as
        # STORAGE_WARNING (the partition is exclusive and exhaustive). The unconfirmed twin is the control that no card moves, and the
        # plain seat the no-trait control.
        nonGuestNoActBigMbx              = @('bigMbx')
        nonGuestNoActBigMbxAlLaunch      = @('bigMbx', 'alLaunch')
        nonGuestNoActBigMbxAlLaunchC     = @('bigMbx', 'alLaunchC')
        # 050's BACKGROUND_SYNC seat, with a confirmed launch or flow event beside it, and with a big mailbox (170's sync-only wording).
        nonGuestOdSync                   = @('odSyncOnly')
        nonGuestOdSyncAlLaunchC          = @('odSyncOnly', 'alLaunchC')
        nonGuestOdSyncAlFlowC            = @('odSyncOnly', 'alFlowC')
        nonGuestOdSyncBigMbx             = @('odSyncOnly', 'bigMbx')
        nonGuestOdSyncBigMbxAlLaunchC    = @('odSyncOnly', 'bigMbx', 'alLaunchC')
        # 050's Tier-1 BACKGROUND_SYNC seat (a sign-in 45 days ago on a run started with -InactiveSignInDays 60, see syncStaleSignIn): the
        # abandoned-device claim at the full AnnualCost, which a person the audit log shows at work is not. With a confirmed launch beside it,
        # and with the unconfirmed launch (the control that no card moves).
        nonGuestOdSyncStale              = @('odSyncOnly', 'syncStaleSignIn')
        nonGuestOdSyncStaleAlLaunchC     = @('odSyncOnly', 'syncStaleSignIn', 'alLaunchC')
        nonGuestOdSyncStaleAlLaunch      = @('odSyncOnly', 'syncStaleSignIn', 'alLaunch')
        # Audit finding 30: the same seat with its SharePoint row (nonGuestOdSync and nonGuestOdSyncStale are the missing-row seats).
        nonGuestOdSyncStaleSpZero        = @('odSyncOnly', 'syncStaleSignIn', 'spSyncZero')
        nonGuestOdSyncStaleSpVisits      = @('odSyncOnly', 'syncStaleSignIn', 'spSyncVisits')
        nonGuestOdSyncStaleSpUnread      = @('odSyncOnly', 'syncStaleSignIn', 'spSyncUnread')
        nonGuestOdSyncSpVisits           = @('odSyncOnly', 'spSyncVisits')
        # The F1 target of 080 (Microsoft 365 E3 and the other premium suites), 081 (Business Basic) and 265 (an F3 holder): web apps alone,
        # no mail, no OneDrive, no SharePoint, a mailbox under 5 MB. With the launch, the flow event and the zeros beside it.
        nonGuestF1Fit                    = @('f1Fit')
        nonGuestF1FitAlLaunchC           = @('f1Fit', 'alLaunchC')
        nonGuestF1FitAlFlowC             = @('f1Fit', 'alFlowC')
        nonGuestF1FitAlLaunch            = @('f1Fit', 'alLaunch')
        nonGuestF1FitAlZeroObserved      = @('f1Fit', 'alZeroObserved')
        nonGuestF1FitAlZeroMeasured      = @('f1Fit', 'alZeroMeasured')
        # 125's licensed guest, with and without a mailbox, beside a launch (confirmed and not) and the two zeros that may speak.
        gNoMbxAlLaunchC                  = @('guest', 'noMbx', 'alLaunchC')
        gNoMbxAlLaunch                   = @('guest', 'noMbx', 'alLaunch')
        gNoMbxAlZeroObserved             = @('guest', 'noMbx', 'alZeroObserved')
        gNoMbxAlZeroMeasured             = @('guest', 'noMbx', 'alZeroMeasured')
        gMbxAlLaunchC                    = @('guest', 'alLaunchC')
        # 130's POP3-only mailbox beside a confirmed launch, a confirmed agent authoring event, and the unconfirmed launch (the control).
        exLegacyAlLaunchC                = @('exchangeRows', 'emailOnly', 'legacyPop', 'alLaunchC')
        exLegacyAlAgentAuthorC           = @('exchangeRows', 'emailOnly', 'legacyPop', 'alAgentAuthorC')
        exLegacyAlLaunch                 = @('exchangeRows', 'emailOnly', 'legacyPop', 'alLaunch')
        # 135's external forward: the email-only mailbox and the dormant one beside a confirmed launch, and the dormant one beside the
        # unconfirmed launch (the control).
        exForwardEmailOnlyAlLaunchC      = @('exchangeRows', 'emailOnly', 'b2bFwd', 'fwdInbound', 'alLaunchC')
        exForwardDormantAlLaunchC        = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero', 'alLaunchC')
        exForwardDormantAlLaunch         = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero', 'alLaunch')
        # 2026-10-23 (the early adversarial pass of that lane, carried into its gates task): the licensed guest beside a confirmed Copilot interaction, beside the
        # unconfirmed one (the control that no card moves) and beside a confirmed agent interaction. Nothing in 100 reads IsGuest and 050 never claims a guest, so
        # on these seats 100's Copilot reclaim of an idle Copilot holder meets the audit log with nothing standing in front of it, beside 125's guest review.
        gNoMbxAlCopilotC                 = @('guest', 'noMbx', 'alCopilotC')
        gNoMbxAlCopilot                  = @('guest', 'noMbx', 'alCopilot')
        gNoMbxAlAgentChatC               = @('guest', 'noMbx', 'alAgentChatC')
        # The dormant member on a litigation hold (040's hold-blocked DORMANT, booked at the full figure at Review and stamped so that the hold-safe consumers
        # read it as no claim) beside a confirmed launch, and beside the unconfirmed one (the control that no card moves).
        nonGuestDormantHoldAlLaunchC     = @('dormant', 'hold', 'alLaunchC')
        nonGuestDormantHoldAlLaunch      = @('dormant', 'hold', 'alLaunch')
        # 2026-10-24, the Copilot intensity (PR 3 of the audit-log lane): the audit log shows an idle Microsoft 365 Copilot holder at work. Each Copilot
        # trait on nonGuestNoAct (a licensed member with no activity at all), confirmed and, for the three that matter to the cards, beside its
        # unconfirmed twin (the control that no card moves): the prompt trait (9 prompts, hosts Teams 7, Word 3 and Chat 2), the Teams trait (5
        # interactions, hosts Teams 3 and Word 2, no prompt count) and the Word trait (5 interactions hosted in Word alone: the control for a Copilot
        # interaction that is not Teams activity); then the prompt trait from a 63-of-90-day read and the interactions whose day count the records
        # could not fully date. The licensed guest beside the prompt trait is the seat where 100's reclaim of an idle Copilot holder meets the log
        # with nothing in front of it, confirmed and not.
        nonGuestNoActAlCopilotPrompt            = @('alCopilotPrompt')
        nonGuestNoActAlCopilotPromptC           = @('alCopilotPromptC')
        nonGuestNoActAlCopilotTeams             = @('alCopilotTeams')
        nonGuestNoActAlCopilotTeamsC            = @('alCopilotTeamsC')
        nonGuestNoActAlCopilotWord              = @('alCopilotWord')
        nonGuestNoActAlCopilotWordC             = @('alCopilotWordC')
        nonGuestNoActAlCopilotPromptPartialC    = @('alCopilotPromptPartialC')
        nonGuestNoActAlCopilotUndatedC          = @('alCopilotUndatedC')
        gNoMbxAlCopilotPrompt                   = @('guest', 'noMbx', 'alCopilotPrompt')
        gNoMbxAlCopilotPromptC                  = @('guest', 'noMbx', 'alCopilotPromptC')
        # 2026-10-24, decision D1 of the Copilot intensity (PR 3 of the audit-log lane): the F1-fit seat -- web apps alone, no mail, no OneDrive, no SharePoint,
        # a mailbox under 5 MB, which 080, 081 and 265 offer Microsoft 365 F1 to -- beside one agent authoring event, confirmed and not (the control that no
        # card moves), and beside the confirmed one with the SOURCE licence's Power Virtual Agents plan switched off (disPvaO365). On master agent use stays out
        # of the F1 rule, so the seat books an F1 card on every stack whose licence one of the three cards moves from (measured 2026-10-24: 265 on the two F3
        # editions, 081 on Office 365 E1 and Business Basic, 080 on Microsoft 365 E3 and E5, Office 365 E3, Business Premium and the no-Teams spellings of
        # Office 365 E3 and Business Premium -- the eleven licences disPvaO365 listed then, and since 2026-11-02 the two EEA F3 spellings 265 moves from); the shapes are where a change that keeps a seat off F1 on authoring
        # moves a row. nonGuestNoActAlAgentAuthor and nonGuestNoActAlAgentAuthorC, the no-activity seat beside the same event, are the other side of it: on
        # master only the CONFIRMED one reaches 265's F1 arm (at Review, on 25 stacks); the unconfirmed one gets 050's NO_ACTIVITY and no F1 card (measured
        # 2026-10-24).
        nonGuestF1FitAlAgentAuthor        = @('f1Fit', 'alAgentAuthor')
        nonGuestF1FitAlAgentAuthorC       = @('f1Fit', 'alAgentAuthorC')
        nonGuestF1FitAlAgentAuthorPvaOffC = @('f1Fit', 'alAgentAuthorC', 'disPvaO365')
        # 2026-10-24, later the same day (a confirmed Teams-hosted Copilot interaction beside scenario 256's zero-Teams gate, the third gate of decision D2): the
        # licensed member whose only activity is email and who is entitled to Teams, beside a confirmed Teams-hosted Copilot interaction (alCopilotTeamsC: 5
        # interactions, hosts Teams 3 and Word 2), beside the same interaction unconfirmed (the control that no card moves), beside three real Teams events (the
        # twin: what the seat with a Teams-hosted interaction must read as, whose money the confirmed form must equal on every stack) and plain. On the
        # Teams-bundled suites 090 books the plain seat; on b23e1f2d the confirmed form withdrew 090 and 256 booked its standalone-Exchange swap on the seat
        # instead (measured 2026-10-24, Enterprise family, PstnData off: Microsoft 365 E5 690.48 of 732.48 a year, Office 365 E5 479.88, Microsoft 365 Business
        # Standard 110.88, Business Basic 34.44 and Office 365 E1 62.40 where the twin books nothing, and Microsoft 365 Business Premium 187.20 where the twin books
        # 260's own 76.32).
        nonGuestEmailEntitled                = @('exchangeRows', 'emailOnlyEntitled')
        nonGuestEmailEntitledAlCopilotTeamsC = @('exchangeRows', 'emailOnlyEntitled', 'alCopilotTeamsC')
        nonGuestEmailEntitledAlCopilotTeams  = @('exchangeRows', 'emailOnlyEntitled', 'alCopilotTeams')
        nonGuestEmailEntitledTeamsChat3      = @('exchangeRows', 'emailOnlyEntitled', 'teamsChat3')
        # 2026-10-24, the Copilot identity fix: the first-party-agent traits on the base seats the audit-log consumers meet a person-at-work reading on, each confirmed form
        # beside its unconfirmed twin (the control that no card moves). nonGuestNoAct is 050's NO_ACTIVITY seat AND, on the two stacks that hold Copilot, the idle Copilot holder of 100:
        # the stack decides holding, so an idle holder has no shape of its own (a second pair on the same traits would be the same seat twice). Then 125's licensed guest without a
        # mailbox (and 100 beside it), 135's dormant external forward and 130's POP3-only mailbox; and the two controls: the F1-fit seat (080, 081 and 265 -- the F1 rule reads agent
        # authoring alone, so no F1 card moves on the interaction) and the licensed member with email alone who is entitled to Teams (090, 091 and 256 -- the interaction names no
        # host, so no Teams decision moves). Then, added later the same day, the 58.6 GB mailbox with no other activity (nonGuestNoActBigMbx), 170's side of 050's gate: with the
        # confirmed interaction 050's NO_ACTIVITY stands down and 170's STORAGE_WARNING takes the seat, as beside a confirmed launch; unconfirmed, the seat books as the plain one.
        nonGuestNoActAlMsAgentC          = @('alMsAgentC')
        nonGuestNoActAlMsAgent           = @('alMsAgent')
        gNoMbxAlMsAgentC                 = @('guest', 'noMbx', 'alMsAgentC')
        gNoMbxAlMsAgent                  = @('guest', 'noMbx', 'alMsAgent')
        exForwardDormantAlMsAgentC       = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero', 'alMsAgentC')
        exForwardDormantAlMsAgent        = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdZero', 'alMsAgent')
        exLegacyAlMsAgentC               = @('exchangeRows', 'emailOnly', 'legacyPop', 'alMsAgentC')
        exLegacyAlMsAgent                = @('exchangeRows', 'emailOnly', 'legacyPop', 'alMsAgent')
        nonGuestF1FitAlMsAgentC          = @('f1Fit', 'alMsAgentC')
        nonGuestF1FitAlMsAgent           = @('f1Fit', 'alMsAgent')
        nonGuestEmailEntitledAlMsAgentC  = @('exchangeRows', 'emailOnlyEntitled', 'alMsAgentC')
        nonGuestEmailEntitledAlMsAgent   = @('exchangeRows', 'emailOnlyEntitled', 'alMsAgent')
        nonGuestNoActBigMbxAlMsAgentC    = @('bigMbx', 'alMsAgentC')
        nonGuestNoActBigMbxAlMsAgent     = @('bigMbx', 'alMsAgent')
        # 2026-10-24, the Power Apps review card (PR 4 of the audit-log lane): scenario 283 reads a Power Apps Premium licence (POWERAPPS_PER_USER) on an enabled member -- not a guest, a
        # shared mailbox or a room, an admin included -- whose four Power Platform counts the confirmed audit log MEASURES at zero (canvas-app launches, flow authoring, Copilot Studio agent
        # interactions and authoring), and it books nothing. It can reach these sixteen shapes only on the two stacks that hold the licence (alone, and beside Microsoft 365 E3); the stack
        # SPE_E3 + POWERAPPS_PER_APP is its control (decision D2). Twelve of the shapes are the ACTIVE MEMBER (nonGuestActive, a person at work in every workload) crossed with each state the
        # clause can answer:
        #   AlZeroMeasured          -- the measured zero, the one state that reads MeasuredZero: the card's trigger;
        #   AlZeroObserved          -- the same zeros with the operator's coverage statement off (ObservedZero), AlZeroUnconfirmed -- no family confirmed (Unread), AlZeroPartial -- 63 of the
        #                              90 days read (ObservedZero) and AlZeroDeadPipeline -- no family returned a record (Unread): zeros that are not measured, so no card;
        #   AlLaunch                -- a launch the log shows but no family confirms (Unread), and the four confirmed positives AlLaunchC, AlFlowC, AlAgentChatC (a Copilot Studio agent
        #                              interaction) and AlAgentAuthorC: no card;
        #   AlZeroMeasuredCopilot, AlZeroMeasuredMsAgent -- the controls of decision D4 (a Copilot, resp. first-party-agent, interaction beside the measured zeros): a person at work and not
        #                              Power Apps use, so the card FIRES.
        # The other four are controls beside the measured zero, each exercising one gate of the card (the guest, gNoMbxAlZeroMeasured, and the member with no activity,
        # nonGuestNoActAlZeroMeasured, are older; so is the F1-fit seat, nonGuestF1FitAlZeroMeasured, whose F1 cards are right-sizes and not routes, so the card stands beside them):
        #   nonGuestSharedMbxAlZeroMeasured   -- a shared mailbox: the shared-mailbox gate (020's booked removal is a whole-account route as well);
        #   disabledPlainAlZeroMeasured       -- a disabled account: the enabled gate (010's removal is a route too);
        #   nonGuestDormantHoldAlZeroMeasured -- a dormant member on a litigation hold: 040's DORMANT removal books at Review and is stamped hold-blocked, which the hold-safe consumers read as
        #                                        no claim; the card has no such reading (its presence list and its route test both see the DORMANT card), so it stands down;
        #   nonGuestActiveAdminAlZeroMeasured -- an ACTIVE ADMIN, which must FIRE: admins are not excluded (unlike 280, whose admin gate this card does not copy -- admin status alone does not
        #                                        say whether the licence needs review); on SPE_E3 + POWERAPPS_PER_USER the seat books 060's ADMIN_REVIEW, a Savings-0 review and no route.
        # MEASURED by the full sweep of 2026-10-25 against master 1dcd3f1e (316,020 seats): the card on the measured active member, the two D4 controls, the admin and the older F1-fit seat, each on
        # the two stacks holding Power Apps Premium (40 seats), at Savings 0 and with no row figure moved; on no other shape of this block and never on the per app stack.
        nonGuestActiveAlZeroMeasured        = @('active', 'alZeroMeasured')
        nonGuestActiveAlZeroObserved        = @('active', 'alZeroObserved')
        nonGuestActiveAlZeroUnconfirmed     = @('active', 'alZeroUnconfirmed')
        nonGuestActiveAlZeroPartial         = @('active', 'alZeroPartial')
        nonGuestActiveAlZeroDeadPipeline    = @('active', 'alZeroDeadPipeline')
        nonGuestActiveAlLaunch              = @('active', 'alLaunch')
        nonGuestActiveAlLaunchC             = @('active', 'alLaunchC')
        nonGuestActiveAlFlowC               = @('active', 'alFlowC')
        nonGuestActiveAlAgentChatC          = @('active', 'alAgentChatC')
        nonGuestActiveAlAgentAuthorC        = @('active', 'alAgentAuthorC')
        nonGuestActiveAlZeroMeasuredCopilot = @('active', 'alZeroMeasuredCopilot')
        nonGuestActiveAlZeroMeasuredMsAgent = @('active', 'alZeroMeasuredMsAgent')
        nonGuestSharedMbxAlZeroMeasured     = @('sharedMbx', 'alZeroMeasured')
        disabledPlainAlZeroMeasured         = @('disabled', 'alZeroMeasured')
        nonGuestDormantHoldAlZeroMeasured   = @('dormant', 'hold', 'alZeroMeasured')
        nonGuestActiveAdminAlZeroMeasured   = @('active', 'admin', 'alZeroMeasured')
        # 2026-11-03, Lane B (B1): the seven Intune app-protection evidence states (the mam* traits above) on the two base seats that book the arms the evidence decides. Each shape is
        # its base seat plus the ONE trait its name ends in, and the base seat itself (no trait: the collector never ran) is the control of its family.
        #   nonGuestActive    -- the active member: 260's Business Premium -> Business Standard card books on it (SPB, and beside EMS, whose Intune survives the downgrade); the member uses
        #                        the desktop apps and Teams, so no frontline card, no Teams unbundling and no email-only card claims the seat first
        #   nonGuestEmailOnly -- the member who uses email alone: 255's Microsoft 365 E3 -> Office 365 E1 card books on it (SPE_E3; beside EMS, which 070 books as a duplicate of the
        #                        suite and so cannot survive; beside Teams Rooms Pro, whose row carries Intune but which is a device licence, so since the 2026-11-21 owner ruling it keeps
        #                        neither Intune nor Entra ID P1 for the person and the seat reads like Microsoft 365 E3 alone; Office 365 E3 carries none). The web-only seats
        #                        are the frontline cards' (080 books the suite's move to F3 first), so 255 never books on them
        nonGuestActiveMamAbsent = @('active', 'mamAbsent')
        nonGuestActiveMamCovered = @('active', 'mamCovered')
        nonGuestActiveMamPossible = @('active', 'mamPossible')
        nonGuestActiveMamUnresolved = @('active', 'mamUnresolved')
        nonGuestActiveMamNotCovered = @('active', 'mamNotCovered')
        nonGuestActiveMamUnknownScope = @('active', 'mamUnknownScope')
        nonGuestActiveMamUnknownPaging = @('active', 'mamUnknownPaging')
        nonGuestEmailOnlyMamAbsent = @('emailOnly', 'mamAbsent')
        nonGuestEmailOnlyMamCovered = @('emailOnly', 'mamCovered')
        nonGuestEmailOnlyMamPossible = @('emailOnly', 'mamPossible')
        nonGuestEmailOnlyMamUnresolved = @('emailOnly', 'mamUnresolved')
        nonGuestEmailOnlyMamNotCovered = @('emailOnly', 'mamNotCovered')
        nonGuestEmailOnlyMamUnknownScope = @('emailOnly', 'mamUnknownScope')
        nonGuestEmailOnlyMamUnknownPaging = @('emailOnly', 'mamUnknownPaging')
        # 2026-11-07, Lane B (B2, per-account ruling): the account whose reach is resolved despite a partial read, and the account a partial read names, on the same two base seats.
        nonGuestActiveMamResolvedPartial = @('active', 'mamResolvedPartial')
        nonGuestActiveMamUnresolvedNamed = @('active', 'mamUnresolvedNamed')
        nonGuestEmailOnlyMamResolvedPartial = @('emailOnly', 'mamResolvedPartial')
        nonGuestEmailOnlyMamUnresolvedNamed = @('emailOnly', 'mamUnresolvedNamed')
        # 2026-11-03, Lane B (B2): 256 (Exchange-only downgrade) reads the same evidence on two routes the email-only seat above never takes. A litigation hold routes it to Exchange
        # Online Plan 2; Exchange not connected (exoUnverified) puts it on the arm that compares Plan 1 with Plan 2 and books 0. Each route carries the covered account (the Intune
        # Plan 1 deduction, on the Plan 2 comparison too) and the refused read (UNKNOWN: Savings 0, no claim stamp), beside the route without the evidence as its control.
        nonGuestEmailOnlyHold = @('emailOnly', 'hold')
        nonGuestEmailOnlyHoldMamCovered = @('emailOnly', 'hold', 'mamCovered')
        nonGuestEmailOnlyHoldMamUnknownScope = @('emailOnly', 'hold', 'mamUnknownScope')
        nonGuestEmailOnlyExoUnv = @('emailOnly', 'exoUnverified')
        nonGuestEmailOnlyExoUnvMamCovered = @('emailOnly', 'exoUnverified', 'mamCovered')
        nonGuestEmailOnlyExoUnvMamUnknownScope = @('emailOnly', 'exoUnverified', 'mamUnknownScope')
        # 2026-11-03, Lane D (the per-licence grace window): the two seats the changed arms meet, each crossed with the six licence-state traits, so a shape differs from its plain twin
        # by that one fact. The email-only member (nonGuestEmailOnly) is where 095's Teams Premium, activation and generic arms book; the active member whose Power BI activity log holds
        # no events (nonGuestActivePbiNoEvents) is where 176 and 178 reach their no-use arms. Twelve shapes.
        nonGuestEmailOnlyLicRecent                = @('emailOnly', 'licRecent')
        nonGuestEmailOnlyLicMid                   = @('emailOnly', 'licMid')
        nonGuestEmailOnlyLicMature                = @('emailOnly', 'licMature')
        nonGuestEmailOnlyLicUnknown               = @('emailOnly', 'licUnknown')
        nonGuestEmailOnlyLicFuture                = @('emailOnly', 'licFuture')
        nonGuestEmailOnlyLicMixed                 = @('emailOnly', 'licMixed')
        nonGuestActivePbiNoEventsLicRecent        = @('active', 'pbiNoEvents', 'licRecent')
        nonGuestActivePbiNoEventsLicMid           = @('active', 'pbiNoEvents', 'licMid')
        nonGuestActivePbiNoEventsLicMature        = @('active', 'pbiNoEvents', 'licMature')
        nonGuestActivePbiNoEventsLicUnknown       = @('active', 'pbiNoEvents', 'licUnknown')
        nonGuestActivePbiNoEventsLicFuture        = @('active', 'pbiNoEvents', 'licFuture')
        nonGuestActivePbiNoEventsLicMixed         = @('active', 'pbiNoEvents', 'licMixed')
        # 2026-11-07, Lane C: the six governance evidence states on the active member (200 books its P2 -> P1 downgrade there: Entra ID P2 alone, beside Microsoft 365 E3 or
        # Office 365 E3, and beside Governance, where 232's Entra Suite consolidation is the released route), and three on the dormant member, where a booked whole-account removal
        # stands the downgrade advice down and the governance risk stays as a caveat (Unknown and Present) or nothing stays (Absent). The base seats are the controls.
        nonGuestActiveGovAbsent           = @('active', 'govAbsent')
        nonGuestActiveGovPresent          = @('active', 'govPresent')
        nonGuestActiveGovUnknownScope     = @('active', 'govUnknownScope')
        nonGuestActiveGovUnknownDiscovery = @('active', 'govUnknownDiscovery')
        nonGuestActiveGovSettled          = @('active', 'govSettled')
        nonGuestActiveGovNamed            = @('active', 'govNamed')
        nonGuestDormantGovAbsent          = @('dormant', 'govAbsent')
        nonGuestDormantGovPresent         = @('dormant', 'govPresent')
        nonGuestDormantGovUnknownScope    = @('dormant', 'govUnknownScope')
        # Review F1: a dormant member on a confirmed litigation hold (040's removal is hold-blocked: a route for 200, not a stand-down for 232) beside Unknown.
        nonGuestDormantHoldGovUnknownScope = @('dormant', 'hold', 'govUnknownScope')
        # Audit finding 37: the five Exchange DLP states on the three seats that reach a route taking Exchange Online Plan 2 away -- the measured web-only
        # mailbox (120), the measured POP3-only mailbox (130) and the member with no activity, with its mailbox size measured and not (275 books only
        # where 120 does not) -- and one enforced-cover seat with the standalone SharePoint plan off, where that licence no longer keeps the right.
        exMeasuredWebDlpClear              = @('exchangeRows', 'webOnly', 'dlpClear')
        exMeasuredWebDlpCovered            = @('exchangeRows', 'webOnly', 'dlpCovered')
        exMeasuredWebDlpExcluded           = @('exchangeRows', 'webOnly', 'dlpExcluded')
        exMeasuredWebDlpSimulation         = @('exchangeRows', 'webOnly', 'dlpSimulation')
        exMeasuredWebDlpDenied             = @('exchangeRows', 'webOnly', 'dlpDenied')
        exMeasuredWebDlpCoveredDisSpo      = @('exchangeRows', 'webOnly', 'dlpCovered', 'disSpoDlpSurvivor')
        exMeasuredLegacyDlpClear           = @('exchangeRows', 'emailOnly', 'legacyPop', 'dlpClear')
        exMeasuredLegacyDlpCovered         = @('exchangeRows', 'emailOnly', 'legacyPop', 'dlpCovered')
        exMeasuredLegacyDlpExcluded        = @('exchangeRows', 'emailOnly', 'legacyPop', 'dlpExcluded')
        exMeasuredLegacyDlpSimulation      = @('exchangeRows', 'emailOnly', 'legacyPop', 'dlpSimulation')
        exMeasuredLegacyDlpDenied          = @('exchangeRows', 'emailOnly', 'legacyPop', 'dlpDenied')
        nonGuestNoActDlpClear              = @('dlpClear')
        nonGuestNoActDlpCovered            = @('dlpCovered')
        nonGuestNoActDlpExcluded           = @('dlpExcluded')
        nonGuestNoActDlpSimulation         = @('dlpSimulation')
        nonGuestNoActDlpDenied             = @('dlpDenied')
        nonGuestNoActSizeUnmeasuredDlpClear   = @('sizeUnmeasured', 'dlpClear')
        nonGuestNoActSizeUnmeasuredDlpCovered = @('sizeUnmeasured', 'dlpCovered')
        # The same finding's guest routes (125 replaces or removes the whole stack): the licensed guest with a mailbox and the invited guest
        # whose mailbox is idle, on a clear read and under enforced cover.
        gMbxDlpClear                       = @('guest', 'dlpClear')
        gMbxDlpCovered                     = @('guest', 'dlpCovered', 'mbxRow')
        gMbxB2bDlpClear                    = @('guest', 'b2bInvited', 'dlpClear')
        gMbxB2bDlpCovered                  = @('guest', 'b2bInvited', 'dlpCovered', 'mbxRow')
        # The routes closed after #455, each as a clear and an enforced-cover twin: the free Mail Contact conversion (135, the
        # forward with no activity row and the dormant forward), the Exchange-only and Business Standard moves (256, 260) and the
        # Frontline move (080). Without the clear twin these cards are only swept on a tenant that never read its DLP policies.
        exForwardNoRowDlpClear             = @('emailNoRow', 'b2bFwd', 'dlpClear')
        exForwardNoRowDlpCovered           = @('emailNoRow', 'b2bFwd', 'dlpCovered')
        exForwardDormantDlpClear           = @('exchangeRows', 'b2bFwd', 'dormant', 'dlpClear', 'fwdZero')
        exForwardDormantDlpCovered         = @('exchangeRows', 'b2bFwd', 'dormant', 'dlpCovered', 'fwdZero')
        nonGuestEmailOnlyDlpClear          = @('emailOnly', 'dlpClear')
        nonGuestEmailOnlyDlpCovered        = @('emailOnly', 'dlpCovered')
        nonGuestF1FitDlpClear              = @('f1Fit', 'dlpClear')
        nonGuestF1FitDlpCovered            = @('f1Fit', 'dlpCovered')
        # The default read is complete and empty, so these keep the two blocking states in reach: an unread policy list
        # for the Plan 2 routes and the no-activity card, and a covering policy for each class whose removal or conversion
        # is held, with one disabled seat that still sends mail beside the quiet one.
        exMeasuredWebDlpUnread             = @('exchangeRows', 'webOnly', 'dlpUnread')
        exMeasuredLegacyDlpUnread          = @('exchangeRows', 'emailOnly', 'legacyPop', 'dlpUnread')
        nonGuestNoActDlpUnread             = @('dlpUnread')
        nonGuestDisabledDlpCovered         = @('disabled', 'dlpCovered')
        nonGuestDisabledMailDlpCovered     = @('disabled', 'exchangeRows', 'emailOnly', 'dlpCovered')
        sharedMbxDlpCovered                = @('sharedMbx', 'dlpCovered')
        nonGuestDormantDlpCovered          = @('dormant', 'dlpCovered')
        nonGuestNeverDlpCovered            = @('never', 'dlpCovered')
        roomDlpCovered                     = @('room', 'dlpCovered')
        # Card 265: one shape per check on the F3 downgrade (the stacks supply it with and without a standalone Exchange plan).
        nonGuestF1FitMbxForward            = @('f1Fit', 'f3Forward')
        nonGuestF1FitMbxArchive            = @('f1Fit', 'archive')
        nonGuestF1FitMbxStored             = @('f1Fit', 'f3Stored')
        nonGuestF1FitMbxLegacy             = @('f1Fit', 'legacyPop')
        nonGuestF1FitMbxUnread             = @('f1Fit', 'f3Unread')
        # Register item 35: 080 and 081 ask the same checks before they name F1. SMTP sending and a service-account name had no seat.
        nonGuestF1FitMbxSmtp               = @('f1Fit', 'f3Smtp')
        nonGuestF1FitMbxSvcName            = @('f1Fit', 'svcName')
        nonGuestF1FitNoMbx                 = @('f1Fit', 'noMbx', 'f3NoRow')
        nonGuestF1FitNoMbxDisKiosk         = @('f1Fit', 'noMbx', 'f3NoRow', 'disF3Kiosk')
        # Audit finding 32: the email-only seat 090 and 256 speak to, 130's legacy-protocol seat and 135's forward-only seat, each with
        # recorded calls (their twins without the trait are the same seats with none), and the first with the E5 phone plan off.
        nonGuestEmailEntitledCalls         = @('exchangeRows', 'emailOnlyEntitled', 'pstnCalls')
        nonGuestEmailEntitledE5PhoneOff    = @('exchangeRows', 'emailOnlyEntitled', 'disE5Phone')
        exMeasuredLegacyCalls              = @('exchangeRows', 'emailOnly', 'legacyPop', 'pstnCalls')
        exForwardEmailOnlyCalls            = @('exchangeRows', 'emailOnly', 'b2bFwd', 'pstnCalls', 'fwdInbound')
        # Audit finding 29. The forwards that must keep booking, on a measured inbound row (nothing sent, nothing read): each is the twin of
        # the shape of the same name, which sends mail and is held. Then one shape per kind of evidence, and the seats where a held 135
        # lets 275 speak (a Teams web client and no mail), beside the measured zero where it may.
        # exLegacyForwardDormantInbound has Office on a phone: without it 040's dormancy removal takes the seat before 130 and 135.
        exForwardEmailOnlyInbound          = @('exchangeRows', 'emailOnly', 'b2bFwd', 'fwdInbound')
        exForwardArchiveWarningInbound     = @('exchangeRows', 'emailOnly', 'archiveWarningNative', 'b2bFwd', 'fwdInbound')
        exForwardMacInbound                = @('exchangeRows', 'emailOnly', 'mac', 'b2bFwd', 'fwdInbound')
        exForwardCpcIdleInbound            = @('exchangeRows', 'emailOnly', 'b2bFwd', 'cpcIdle', 'fwdInbound')
        exForwardPbiNoEventsInbound        = @('exchangeRows', 'emailOnly', 'b2bFwd', 'pbiNoEvents', 'fwdInbound')
        exForwardStaleDeviceInbound        = @('exchangeRows', 'emailOnly', 'b2bFwd', 'staleDevice', 'fwdInbound')
        exForwardEmailOnlyHoldInbound      = @('exchangeRows', 'emailOnly', 'b2bFwd', 'hold', 'fwdInbound')
        exForwardWebOutlookInbound         = @('exchangeRows', 'webOnly', 'webOutlookOnly', 'b2bFwd', 'fwdInbound')
        exForwardMobileInbound             = @('exchangeRows', 'mobileOnly', 'b2bFwd', 'fwdInbound')
        exLegacyForwardInbound             = @('exchangeRows', 'emailOnly', 'legacyPop', 'b2bFwd', 'fwdInbound')
        exLegacyForwardDormantInbound      = @('exchangeRows', 'mobileOnly', 'legacyPop', 'b2bFwd', 'dormant', 'fwdInbound')
        gLegacyFwdInbound                  = @('guest', 'exchangeRows', 'emailOnly', 'legacyPop', 'b2bFwd', 'fwdInbound')
        exForwardInboundDlpClear           = @('exchangeRows', 'b2bFwd', 'fwdInbound', 'dlpClear')
        exForwardInboundDlpCovered         = @('exchangeRows', 'b2bFwd', 'fwdInbound', 'dlpCovered')
        exForwardOneSend                   = @('exchangeRows', 'b2bFwd', 'fwdOneSend')
        exForwardOneRead                   = @('exchangeRows', 'b2bFwd', 'fwdOneRead')
        exForwardDormantOneSend            = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdOneSend')
        exForwardDormantOneRead            = @('exchangeRows', 'b2bFwd', 'dormant', 'fwdOneRead')
        exForwardMissingRead               = @('exchangeRows', 'b2bFwd', 'fwdMissingRead')
        exForwardBlankSendTeamsWeb         = @('exchangeRows', 'b2bFwd', 'fwdTeamsWeb', 'fwdBlankSend')
        exForwardNoRowTeamsWeb             = @('emailNoRow', 'b2bFwd', 'fwdTeamsWeb')
        exForwardZeroTeamsWeb              = @('exchangeRows', 'b2bFwd', 'fwdTeamsWeb', 'fwdZero')
        # Audit finding 28: the same seat beside a measured-zero calendar, a positive in each column and (275) a blank cell. 275: a Teams web client and no
        # forward, so 050 leaves the seat and 275 speaks; 030, 040 and 050: the never signed in, dormant and idle member; 135: the external forward, recent
        # (a Teams web client, or 050 and 275 take it first) and dormant.
        exTeamsWebCalZero                  = @('exchangeRows', 'fwdTeamsWeb', 'calZero')
        exTeamsWebCalCreated               = @('exchangeRows', 'fwdTeamsWeb', 'calCreated')
        exTeamsWebCalInteracted            = @('exchangeRows', 'fwdTeamsWeb', 'calInteracted')
        exTeamsWebCalBlank                 = @('exchangeRows', 'fwdTeamsWeb', 'calBlank')
        nonGuestNeverCalZero               = @('never', 'calZero')
        nonGuestNeverCalCreated            = @('never', 'calCreated')
        nonGuestNeverCalInteracted         = @('never', 'calInteracted')
        nonGuestDormantCalZero             = @('dormant', 'calZero')
        nonGuestDormantCalCreated          = @('dormant', 'calCreated')
        nonGuestDormantCalInteracted       = @('dormant', 'calInteracted')
        nonGuestNoActCalZero               = @('calZero')
        nonGuestNoActCalCreated            = @('calCreated')
        nonGuestNoActCalInteracted         = @('calInteracted')
        exForwardCalZero                   = @('exchangeRows', 'b2bFwd', 'fwdTeamsWeb', 'calZero')
        exForwardCalCreated                = @('exchangeRows', 'b2bFwd', 'fwdTeamsWeb', 'calCreated')
        exForwardCalInteracted             = @('exchangeRows', 'b2bFwd', 'fwdTeamsWeb', 'calInteracted')
        exForwardDormantCalZero            = @('exchangeRows', 'b2bFwd', 'dormant', 'calZero')
        exForwardDormantCalCreated         = @('exchangeRows', 'b2bFwd', 'dormant', 'calCreated')
        exForwardDormantCalInteracted      = @('exchangeRows', 'b2bFwd', 'dormant', 'calInteracted')
        # Audit finding 28, stage 2: the shared-mailbox conversion of a mailbox that receives 150 messages, never signed in (030) and dormant (040), beside a
        # measured-zero calendar and a positive in each column. The card, its tier, its figure and its package stay; its text names the calendar.
        nonGuestNeverCalConvZero           = @('never', 'calConvZero')
        nonGuestNeverCalConvCreated        = @('never', 'calConvCreated')
        nonGuestNeverCalConvInteracted     = @('never', 'calConvInteracted')
        nonGuestDormantCalConvZero         = @('dormant', 'calConvZero')
        nonGuestDormantCalConvCreated      = @('dormant', 'calConvCreated')
        nonGuestDormantCalConvInteracted   = @('dormant', 'calConvInteracted')
        # The service-name arm of 030: it books the never signed in seat on measured zeros and on a blank cell, and stands down on each measured activity.
        nonGuestNeverSvcZero               = @('never', 'calZero', 'svcName')
        nonGuestNeverSvcBlank              = @('never', 'fwdBlankSend', 'svcName')
        nonGuestNeverSvcSent               = @('never', 'fwdOneSend', 'svcName')
        nonGuestNeverSvcRead               = @('never', 'fwdOneRead', 'svcName')
        nonGuestNeverSvcTeamsWeb           = @('never', 'fwdTeamsWeb', 'svcName')
        nonGuestNeverSvcReceives           = @('never', 'calConvZero', 'svcName')
        # Register item 2 (2026-12-25): the conversion mailbox the sign-in log reads as automation. Beside calendar use neither 030 nor 040 offers the
        # conversion (030 keeps its review card, 040 its stale sign-in card). The two controls have a measured-zero calendar: 030 books the automation
        # card there, 040 still converts (left open, a separate register item).
        nonGuestNeverCalConvCreatedAuto    = @('never', 'niAutomation', 'calConvCreated')
        nonGuestDormantCalConvCreatedAuto  = @('dormant', 'niAutomation', 'calConvCreated')
        nonGuestNeverCalConvZeroAuto       = @('never', 'niAutomation', 'calConvZero')
        nonGuestDormantCalConvZeroAuto     = @('dormant', 'niAutomation', 'calConvZero')
        # Register item 5 (2026-12-25): a blank meeting cell holds the whole-account card of 030 and 040 at EUR 0 (the plain account, and the service name
        # that takes 030's automation card). The two conversion shapes are the controls: the conversion is not held, a shared mailbox keeps its calendar.
        nonGuestNeverMeetingUnread         = @('never', 'calBlank')
        nonGuestDormantMeetingUnread       = @('dormant', 'calBlank')
        nonGuestSvcNeverMeetingUnread      = @('never', 'calBlank', 'svcName')
        nonGuestNeverConvMeetingUnread     = @('never', 'calConvBlank')
        nonGuestDormantConvMeetingUnread   = @('dormant', 'calConvBlank')
        # Register item 5, second half (2026-12-30): the same blank cell holds 050's cards (the idle member, the abandoned sync at the whole annual cost) and
        # 135's Mail Contact conversion (signed in with a Teams web client, and dormant, where 040 is held too and 135 used to book in its place).
        nonGuestNoActMeetingUnread         = @('calBlank')
        nonGuestOdSyncStaleMeetingUnread   = @('odSyncOnly', 'syncStaleSignIn', 'calBlank')
        nonGuestForwardMeetingUnread       = @('b2bFwd', 'fwdTeamsWeb', 'calBlank')
        nonGuestDormantForwardMeetingUnread = @('dormant', 'b2bFwd', 'calBlank')
        # Audit finding 32, the remaining routes: the seat of each removal or downgrade card with recorded calls (the twin without the trait has none).
        nonGuestNoActCalls                 = @('pstnCalls')
        nonGuestOdSyncStaleCalls           = @('odSyncOnly', 'syncStaleSignIn', 'pstnCalls')
        nonGuestSharedMbxIdleCalls         = @('sharedMbx', 'idleMbx', 'pstnCalls')
        nonGuestSharedMbxBigCalls          = @('sharedMbx', 'bigMbx', 'pstnCalls')
        disabledPlainCalls                 = @('disabled', 'pstnCalls')
        exMeasuredWebCalls                 = @('exchangeRows', 'webOnly', 'pstnCalls')
        gMbxCalls                          = @('guest', 'pstnCalls')
        roomDisabledCalls                  = @('room', 'disabled', 'pstnCalls')
        # Audit finding 31: recent Copilot use on the routes that read the account as idle (050 twice, 030, 040 and the sync seat), and on
        # the guest, the seat where 100's own reclaim books. copOld is the one that may go up: an old date is no recent use.
        nonGuestNoActCopWord               = @('copWord')
        nonGuestNoActCopEdge               = @('copEdge')
        nonGuestNoActCopOld                = @('copOld')
        nonGuestNeverCopWord               = @('never', 'copWord')
        nonGuestDormantCopWord             = @('dormant', 'copWord')
        nonGuestOdSyncStaleCopWord         = @('odSyncOnly', 'syncStaleSignIn', 'copWord')
        gNoMbxCopEdge                      = @('guest', 'noMbx', 'copEdge')
        gNoMbxCopOld                       = @('guest', 'noMbx', 'copOld')
        # Audit finding 31, the plan changes: recent Copilot use beside each card that proposes a smaller plan. Email only (255, 256), with
        # use that is no desktop app and with an old date as controls; the web user (080, 081, 145, 190, 255), whose Word use is matched by
        # Word on the web in one shape and by nothing in another; the zero-email user (080's and 081's F1, 265, 275); the archive rescue
        # whose winner can be F3; and the active user of 260.
        nonGuestEmailOnlyCopWord           = @('emailOnly', 'copWord')
        nonGuestEmailOnlyCopEdge           = @('emailOnly', 'copEdge')
        nonGuestEmailOnlyCopOld            = @('emailOnly', 'copOld')
        exMeasuredWebCopWord               = @('exchangeRows', 'webOnly', 'copWord')
        exMeasuredWebWordCopWord           = @('exchangeRows', 'webOnly', 'webWord', 'copWord')
        exMeasuredWebWordCopWordBad        = @('exchangeRows', 'webOnly', 'webWord', 'copWordBad')
        nonGuestF1FitCopWord               = @('f1Fit', 'copWord')
        exMeasuredArchiveWebCopWord        = @('exchangeRows', 'webOnly', 'archive', 'webWord', 'copWord')
        exMeasuredArchiveWebCaMdoCopWord   = @('exchangeRows', 'webOnly', 'archive', 'ca', 'mdo', 'webWord', 'copWord')
        nonGuestActiveCopWord              = @('active', 'copWord')
    }

    # -- stacks: held partnumbers per seat, in the prototype's order --
    Stacks = @(
        @('STANDARDPACK', 'EXCHANGESTANDARD'),
        @('SPE_E3', 'EXCHANGESTANDARD'),
        @('STANDARDPACK', 'EXCHANGEENTERPRISE'),
        @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON'),
        @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'),
        @('STANDARDPACK', 'EXCHANGEARCHIVE_ADDON'),
        @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE'),
        @('EXCHANGEENTERPRISE', 'EXCHANGEARCHIVE_ADDON', 'AAD_PREMIUM'),
        @('EXCHANGESTANDARD', 'O365_BUSINESS'),
        @('EXCHANGEENTERPRISE', 'O365_BUSINESS'),
        # residuals that supply Entra ID P1/P2 or MDO beside a swappable suite
        @('ENTERPRISEPACK', 'AAD_PREMIUM'),
        @('ENTERPRISEPACK', 'AAD_PREMIUM_P2'),
        @('ENTERPRISEPACK', 'EMSPREMIUM'),
        @('ENTERPRISEPACK', 'ATP_ENTERPRISE'),
        @('ENTERPRISEPACK', 'SPE_F5_SEC'),
        @('ENTERPRISEPACK', 'IDENTITY_THREAT_PROTECTION'),
        @('SPE_E3', 'EMS'),
        @('Microsoft_365_E3_EEA_(no_Teams)', 'EMS'),
        @('Office_365_E3_(no_Teams)', 'EMS'),
        @('ENTERPRISEPACK', 'EMS', 'VISIOCLIENT'),
        @('M365_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW'),
        @('M365_F1', 'DEFENDER_SUITE_FLW'),
        @('EXCHANGESTANDARD', 'Microsoft_Teams_EEA_New'),
        @('EXCHANGEDESKLESS', 'Microsoft_Teams_EEA_New'),
        @('ENTERPRISEPACK', 'WINDOWS_STORE'),
        @('SPE_E3_RPA1', 'WIN10_PRO_ENT_SUB'),
        @('ENTERPRISEPACK', 'EMS', 'AAD_PREMIUM'),
        @('SPE_E5', 'EMS'),
        @('ENTERPRISEPACK', 'DEFENDER_SUITE_FLW'),
        @('M365_F1', 'WIN10_PRO_ENT_SUB', 'M365_SECURITY_COMPLIANCE_FOR_FLW'),
        # suites with a standalone Windows licence (the 215 stand-down class)
        @('ENTERPRISEPACK', 'WIN10_PRO_ENT_SUB'),
        @('SPE_E3', 'WIN10_PRO_ENT_SUB'),
        @('WIN10_PRO_ENT_SUB'),
        @('WIN10_VDA_E3'),
        @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB'),
        @('SPE_E5', 'WIN10_VDA_E5'),
        @('STANDARDPACK', 'WIN10_PRO_ENT_SUB'),
        @('O365_BUSINESS_ESSENTIALS', 'WIN10_PRO_ENT_SUB'),
        @('SPB', 'WIN10_PRO_ENT_SUB'),
        @('SPE_E3', 'VISIOCLIENT'),
        @('ENTERPRISEPACK', 'VISIOCLIENT'),
        @('Microsoft_Teams_EEA_New'),
        @('Microsoft_Teams_EEA_New', 'WIN10_PRO_ENT_SUB'),
        @('Microsoft_Teams_Enterprise_New'),
        @('MIDSIZEPACK'),
        @('MIDSIZEPACK', 'WIN10_PRO_ENT_SUB'),
        @('LITEPACK'),
        @('LITEPACK_P2'),
        @('STANDARDWOFFPACK'),
        @('STANDARDWOFFPACK', 'WIN10_PRO_ENT_SUB'),
        @('ENTERPRISEWITHSCAL'),
        @('SPE_E3_RPA1'),
        @('ENTERPRISEPACK', 'Microsoft_Teams_EEA_New'),
        @('M365_F1'),
        @('M365_F1', 'WIN10_PRO_ENT_SUB'),
        @('Microsoft_365_F1_EEA_(no_Teams)'),
        @('OFFICESUBSCRIPTION'),
        @('OFFICESUBSCRIPTION', 'WIN10_PRO_ENT_SUB'),
        @('O365_BUSINESS'),
        @('EXCHANGESTANDARD', 'WIN10_PRO_ENT_SUB'),
        @('EXCHANGEDESKLESS', 'WIN10_PRO_ENT_SUB'),
        @('EXCHANGEENTERPRISE', 'WIN10_PRO_ENT_SUB'),
        @('EXCHANGEARCHIVE_ADDON', 'WIN10_PRO_ENT_SUB'),
        @('ENTERPRISEPACK', 'EMS', 'WIN10_PRO_ENT_SUB', 'EXCHANGEARCHIVE_ADDON'),
        @('DESKLESSPACK'),
        @('SPE_F1'),
        # Audit finding 17: the Windows license keeps the Azure Virtual Desktop rights of F3; the E3 does so only where no earlier card takes it.
        @('SPE_F1', 'WIN10_VDA_E3'),
        @('Microsoft_365_F3_EEA_(no_Teams)', 'WIN10_VDA_E3'),
        @('SPE_F1', 'WIN10_PRO_ENT_SUB'),
        @('SPE_F1', 'SPE_E3'),
        @('Microsoft_365_E3_EEA_(no_Teams)', 'WIN10_PRO_ENT_SUB'),
        @('Office_365_E3_(no_Teams)', 'WIN10_PRO_ENT_SUB'),
        @('Microsoft_365_E5_EEA_(no_Teams)', 'WIN10_VDA_E5'),
        # an unknown suite, alone and beside a known one
        @('ZZ_TOTALLY_UNKNOWN_SUITE', 'WIN10_PRO_ENT_SUB'),
        @('ENTERPRISEPACK', 'ZZ_TOTALLY_UNKNOWN_SUITE'),
        # single suites and the common pairs
        @('SPE_E3'),
        @('SPE_E5'),
        @('ENTERPRISEPACK'),
        @('STANDARDPACK'),
        # Audit finding 26: Office 365 E1 beside Office 365 F3, whose 2 GB of OneDrive stays when 256 moves the E1 to a standalone Exchange plan.
        @('STANDARDPACK', 'DESKLESSPACK'),
        @('SPB'),
        @('O365_BUSINESS_ESSENTIALS'),
        @('ENTERPRISEPACK', 'EMS'),
        @('EXCHANGEENTERPRISE'),
        @('EXCHANGESTANDARD'),
        @('EMS'),
        @('EMS', 'WIN10_PRO_ENT_SUB'),
        @('EMSPREMIUM'),
        @('INTUNE_SUITE'),
        @('POWERAPPS_PER_USER'),
        @('IDENTITY_THREAT_PROTECTION'),
        @('OFFICESUBSCRIPTION', 'SPE_E3'),
        @('SPE_E3', 'Microsoft_Teams_EEA_New'),
        @('EXCHANGEARCHIVE_ADDON'),
        @('O365_BUSINESS_ESSENTIALS', 'OFFICESUBSCRIPTION'),
        @('STANDARDPACK', 'OFFICESUBSCRIPTION'),
        @('SPE_F5_SEC', 'WIN10_PRO_ENT_SUB'),
        @('M365_F1', 'EMS'),
        @('OFFICESUBSCRIPTION', 'EMS'),
        @('WINDOWS_STORE', 'WIN10_PRO_ENT_SUB'),
        @('ENTERPRISEPACK', 'WIN10_PRO_ENT_SUB', 'EXCHANGEARCHIVE_ADDON'),
        # 2026-09-06: each pairs a 230 / 200 / 232 trigger suite with the very add-on that suite
        # covers, which no earlier stack did -- without them the add-on-beside-shared-mailbox-
        # downgrade class books on no seat in this grid and the sweep reports zero either way.
        @('SPE_E5', 'MDATP_XPLAT'),
        @('SPE_E5', 'ATP_ENTERPRISE'),
        @('SPE_E5', 'AAD_PREMIUM_P2'),
        @('SPE_E3', 'AAD_PREMIUM_P2'),
        @('SPE_E5', 'INTUNE_SUITE'),
        @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'),
        # 2026-09-06, adversarial pass: the UNPRICED-SUITE class. Microsoft 365 E5 with Calling
        # Minutes has no row in M365SkuPricing.csv, so 025's whole-account figure would be the
        # co-held add-on less Plan 2 and smaller than the add-on's own reclaim -- the seat where
        # a claim priced off a missing price could suppress a larger honest figure.
        @('SPE_E5_CALLINGMINUTES', 'AAD_PREMIUM_P2'),
        # 2026-09-06, round-2 review: the 070-vs-105 pair the unpriced-suite arm released -- 070
        # claims the bundled Teams Phone licence and 105 proposed downgrading the same one.
        @('SPE_E5_CALLINGMINUTES', 'MCOEV', 'MCOPSTN2'),
        # 2026-09-06 round 3: the PRICED twin of that Teams Phone pair -- on the hold shapes 070
        # and 105 both booked the same MCOEV on master, with no unpriced suite involved at all.
        @('SPE_E5', 'MCOEV'),
        # 2026-09-06 round 3: the MIXED priced/unpriced premium stack -- 025 books the priced
        # part and names the suite its figure leaves out, and the co-held P2 is inside that figure.
        @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'AAD_PREMIUM_P2'),
        # 2026-09-07: a suite that BUNDLES Entra ID P2 beside a standalone P2 and a standalone
        # Governance licence. 070 claims the redundant P2 (its Pass 1 reads the suite's own
        # suiteIncludes row), 230 defers to that stamp and 200 skips on the bundling suite, so
        # the only P2 claim on the seat is 070's -- the one 232's Entra Suite consolidation did
        # not read. The shipped grid's only Governance stack sits on Microsoft 365 E3, where 200
        # fires and zeroes that consolidation, so the class booked on no seat here before these
        # two landed. Microsoft 365 E5 is a premium suite (025/050 intercept some shapes);
        # EMS E5 is identity-only and reaches the shared-mailbox and no-activity shapes too.
        @('SPE_E5', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'),
        @('EMSPREMIUM', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'),
        # 2026-10-01: the part number a tenant reported for Microsoft 365 Copilot Business,
        # priced and on CopilotBusinessSkus since that day (before, 100 read it through its
        # generic COPILOT residual, unpriced), and the Dynamics 365 Marketing user licence,
        # free since that day (an explicit 0.00 row; before, unpriced and so read as paid).
        @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS'),
        @('SPB', 'D365_MARKETING_USER'),
        # The same day's free rows move money only beside an identity-only suite: there the free
        # licence leaves the paid stack, so a guest's licences are all removable (125's Tier-1
        # arm instead of the hedged Tier 2) and 050 stands down on an identity-only stack.
        # Beside Business Premium they move only the FlaggedSkus stamp.
        @('EMSPREMIUM', 'POWERAPPS_INDIVIDUAL_USER'),
        @('AAD_PREMIUM', 'D365_MARKETING_USER'),
        # 2026-10-01: standalone Exchange Online (Plan 2) beside Business Premium -- covered by
        # its 100 GB mailbox and archiving -- and beside the no-Teams spelling, whose bundle row
        # gained the archive that day (with an archive add-on beside it too). No stack reached
        # this duplicate class before.
        @('SPB', 'EXCHANGEENTERPRISE'),
        # 2026-10-01: the archive add-on beside Business Premium, which carries the same archive
        # plan -- the stack where a switched-off add-on plan and a switched-off Business Premium
        # plan read alike to a per-user set without per-licence attribution.
        @('SPB', 'EXCHANGEARCHIVE_ADDON'),
        # ...and a standalone Exchange Online (Plan 1) beside it: Business Premium's own row
        # provides the same mailbox plan when the standalone's is switched off.
        @('SPB', 'EXCHANGESTANDARD'),
        @('Microsoft_365_Business_Premium_(no_Teams)', 'EXCHANGEENTERPRISE'),
        @('Microsoft_365_Business_Premium_(no_Teams)', 'EXCHANGEARCHIVE_ADDON'),
        # ...and the no-Teams spellings alone, so the archive consumers (080, 120, 125, 170, 205,
        # 210) are swept on the corrected rows too.
        @('Microsoft_365_Business_Premium_(no_Teams)'),
        @('Office_365_w/o_Teams_Bundle_Business_Premium'),
        # 2026-10-03: the frontline compliance add-ons that carry Exchange Online Archiving
        # (Microsoft Learn, "Product names and service plan identifiers for licensing", read
        # 2026-10-03), on Microsoft 365 F3 and its Kiosk mailbox: alone, and beside the archiving
        # add-on (070's duplicate class). Then F5 Compliance beside Microsoft 365 F1, which has no
        # mailbox at all; beside the Purview Suite FLW (F5 Compliance renamed, 2026-10-14: its row
        # carries the archive again, its part number has no price); and beside a standalone Exchange Online
        # (Plan 1), which puts the add-on's archive beside a Plan 1 mailbox.
        @('SPE_F1', 'SPE_F5_COMP'),
        @('SPE_F1', 'SPE_F5_SECCOMP'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW'),
        @('SPE_F1', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON'),
        @('SPE_F1', 'SPE_F5_SECCOMP', 'EXCHANGEARCHIVE_ADDON'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'EXCHANGEARCHIVE_ADDON'),
        @('M365_F1', 'SPE_F5_COMP'),
        @('SPE_F1', 'SPE_F5_COMP', 'PURVIEW_SUITE_FLW'),
        # 2026-10-14: the Purview Suite FLW is Microsoft 365 F5 Compliance renamed (Microsoft's Modern Work
        # Plan Comparison of 1 October 2026 and the Purview service description carry only the new name),
        # so its row carries the archive like F5 Compliance's; its part number is on no Microsoft page and
        # has no price row. On F3 alone and beside the archiving add-on, as each frontline add-on is.
        @('SPE_F1', 'PURVIEW_SUITE_FLW'),
        @('SPE_F1', 'PURVIEW_SUITE_FLW', 'EXCHANGEARCHIVE_ADDON'),
        # 2026-10-13 (the Purview Suite is not included in a frontline compliance add-on): the
        # commercial Purview Suite beside each of the three frontline add-ons (no card now; it
        # booked 124.80 at High on every one), beside EMS E5 (no card; "fully covered" booked the
        # same), and beside Microsoft 365 E5 (the card stays: E5 names it). F5 Compliance beside
        # F5 Security + Compliance (the card stays: the bigger add-on's row names it) and beside
        # Security and Compliance for FLW (no card: Microsoft's plan list for that licence lacks
        # four of F5 Compliance's plans). The Purview Suite (FLW) and the Purview Suite for
        # Business beside Microsoft 365 E5 (the card stays, through the coverage alias) and beside
        # EMS E5 (no card). The Purview Suite for Business beside Business Premium (no card either
        # way: Business Premium carries no Defender for Cloud Apps).
        @('SPE_F1', 'SPE_F5_COMP', 'INFORMATION_PROTECTION_COMPLIANCE'),
        @('SPE_F1', 'SPE_F5_SECCOMP', 'INFORMATION_PROTECTION_COMPLIANCE'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'INFORMATION_PROTECTION_COMPLIANCE'),
        @('SPE_F1', 'SPE_F5_SECCOMP', 'SPE_F5_COMP'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'SPE_F5_COMP'),
        @('EMSPREMIUM', 'INFORMATION_PROTECTION_COMPLIANCE'),
        @('EMSPREMIUM', 'PURVIEW_SUITE_FLW'),
        @('EMSPREMIUM', 'M365_PURVIEW_SUITE_BUSINESS'),
        @('SPE_E5', 'INFORMATION_PROTECTION_COMPLIANCE'),
        @('SPE_E5', 'PURVIEW_SUITE_FLW'),
        @('SPE_E5', 'M365_PURVIEW_SUITE_BUSINESS'),
        @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'),
        # 2026-10-13 (later; the adversarial review): the two bigger frontline add-ons beside each
        # Purview suite -- 72.00 at High on master through the subset test, no card now (nobody can
        # say either add-on includes either suite).
        @('SPE_F1', 'SPE_F5_SECCOMP', 'PURVIEW_SUITE_FLW'),
        @('SPE_F1', 'SPE_F5_SECCOMP', 'M365_PURVIEW_SUITE_BUSINESS'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'PURVIEW_SUITE_FLW'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'M365_PURVIEW_SUITE_BUSINESS'),
        @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP'),
        # 2026-10-03 (later): ...and beside both F5 Compliance and the archiving add-on, so the
        # disF5Archive and disAddonArchive shapes switch one copy's OWN archive plan off beside the
        # other's live copy -- the state the per-user set reads as on, and 205's Kiosk target keeps.
        @('SPE_F1', 'EXCHANGESTANDARD', 'SPE_F5_COMP', 'EXCHANGEARCHIVE_ADDON'),
        # 2026-11-01: Exchange Online Plan 1 beside a licence that already provides an Exchange Kiosk mailbox -- scenario 205's held arm (remove the whole Plan 1) -- one stack
        # per provider spelling. The F3 stacks above held Plan 1 only beside F5 Compliance.
        # Microsoft 365 F3 beside Plan 1, with no compliance add-on: the plain held arm.
        @('SPE_F1', 'EXCHANGESTANDARD'),
        # Office 365 F3 (DESKLESSPACK) beside Plan 1: the held arm on the Office spelling.
        @('DESKLESSPACK', 'EXCHANGESTANDARD'),
        # The EEA no-Teams F3 spellings beside Plan 1: the held arm on a spelling the alias map folds onto the base SKU (Microsoft 365 F3 and Office 365 F3 EEA).
        @('Microsoft_365_F3_EEA_(no_Teams)', 'EXCHANGESTANDARD'),
        @('Office_365_F3_EEA_(no_Teams)', 'EXCHANGESTANDARD'),
        # A standalone Exchange Online Kiosk beside Plan 1: the held arm on a provider that is the Kiosk plan itself.
        @('EXCHANGEDESKLESS', 'EXCHANGESTANDARD'),
        # Microsoft 365 F1 beside Plan 1, the control: F1 carries no mailbox, so 205 stays on the purchase arm (a second Kiosk, 21.24).
        @('M365_F1', 'EXCHANGESTANDARD'),
        # Standalone Kiosk + Plan 1 + Microsoft 365 Apps for business (decision D-K6): 205 books the Plan 1 and 278's Path 1 (Kiosk + Apps to Business Standard) composes beside it.
        # Apps for business, not Apps for enterprise (OFFICESUBSCRIPTION): in the Business family 190's APPS_ARBITRAGE claims the enterprise Apps licence and 278 stands down on it, so only this licence reaches the composition, and only there (278 returns for an Enterprise tenant, so its seats carry 205's 42.00 alone).
        @('EXCHANGEDESKLESS', 'EXCHANGESTANDARD', 'O365_BUSINESS'),
        # Two providers beside Plan 1 (Microsoft 365 F3 and the standalone Kiosk): the held arm names the provider whichever is read.
        @('SPE_F1', 'EXCHANGEDESKLESS', 'EXCHANGESTANDARD'),
        # 2026-10-02: Office 365 E3 beside a standalone of each plan it carries through another
        # (Exchange Online Plan 1, through its Plan 2 mailbox plan; SharePoint Plan 1, through its
        # Plan 2), beside a standalone Plan 2, and under Microsoft 365 E5 -- two suites that both
        # carry Exchange. No stack paired them before, so a switched-off suite plan could not
        # reach 070's duplicate test.
        @('ENTERPRISEPACK', 'EXCHANGESTANDARD'),
        @('ENTERPRISEPACK', 'EXCHANGEENTERPRISE'),
        @('ENTERPRISEPACK', 'SHAREPOINTSTANDARD'),
        @('SPE_E5', 'ENTERPRISEPACK'),
        # 2026-10-03: the bundle rows checked against Microsoft Learn's "Product names and service
        # plan identifiers for licensing" (page updated 2026-09-29). The three Teams Rooms licences
        # (Pro, Premium and Standard) beside a suite -- whether a kept Teams Rooms licence supplies
        # the Exchange rights a room needs (160) -- and beside the Exchange plans (070's
        # duplicates); no stack held a Teams Rooms licence before.
        @('Microsoft_Teams_Rooms_Pro', 'SPE_E3'),
        @('Microsoft_Teams_Rooms_Pro', 'EXCHANGEENTERPRISE'),
        @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD'),
        @('Microsoft_Teams_Rooms_Pro', 'EXCHANGEARCHIVE_ADDON'),
        @('MTR_PREM', 'SPE_E3'),
        @('MTR_PREM', 'EXCHANGESTANDARD'),
        @('MEETING_ROOM', 'SPE_E3'),
        @('MEETING_ROOM', 'EXCHANGESTANDARD'),
        # 2026-10-03 (the #329 review round): a Teams Rooms licence beside Microsoft 365 F3 and F5
        # Compliance -- 160's mixed arm, which books the non-room licences while a hold or archive
        # keeps the add-on, and so used to book the F3 the add-on is licensed on.
        @('Microsoft_Teams_Rooms_Pro', 'SPE_F1', 'SPE_F5_COMP'),
        # Microsoft 365 Business Premium Donation, alone and beside the plans Business Premium
        # carries (a mailbox plan, the archive, Entra ID P1, Defender for Office 365 P1).
        @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)'),
        @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'EXCHANGESTANDARD'),
        @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'EXCHANGEENTERPRISE'),
        @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'EXCHANGEARCHIVE_ADDON'),
        @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'AAD_PREMIUM'),
        @('Microsoft_365_Business_Premium_Donation_(Non_Profit_Pricing)', 'ATP_ENTERPRISE'),
        # Microsoft 365 Security and Compliance for Firstline Workers beside a standalone of each
        # security plan it carries: Entra ID P2, Defender for Identity and Defender for Cloud Apps
        # (the add-on alone on Microsoft 365 F3 is among the archive stacks above).
        @('M365_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'AAD_PREMIUM_P2'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'ATA'),
        @('SPE_F1', 'M365_SECURITY_COMPLIANCE_FOR_FLW', 'ADALLOM_STANDALONE'),
        # 2026-10-02, the opposite-Exchange-routes round 1: no stack held Business Standard, so
        # the later cards that booked beside 130's whole-stack replacement on it -- the Business
        # Standard -> Business Basic downgrade (on the exLegacyWeb shape), the consolidation into
        # Business Premium, Business Basic plus Apps for business consolidated into Business
        # Standard, and Visio beside a Business suite (exLegacyWeb again) -- were invisible here;
        # and Microsoft 365 E3 beside a per-device Intune licence for the stale-device reclaim
        # (the exLegacyStaleDevice shape).
        @('O365_BUSINESS_PREMIUM'),
        @('O365_BUSINESS_PREMIUM', 'AAD_PREMIUM', 'INTUNE_A'),
        @('O365_BUSINESS_ESSENTIALS', 'O365_BUSINESS'),
        @('O365_BUSINESS_PREMIUM', 'VISIOONLINE_PLAN1'),
        @('SPE_E3', 'INTUNE_A_D'),
        # 2026-10-03 (round 3): Microsoft 365 E3 beside four standalone Defender add-ons, the
        # stack 140's Defender consolidation arm prices -- the grid's only atomic Defender stacks
        # sat on Office 365 E3 or E5, where that arm never booked beside 130.
        @('SPE_E3', 'MDATP_XPLAT', 'THREAT_INTELLIGENCE', 'ATA', 'ADALLOM_STANDALONE'),
        # 2026-10-03: the archiving add-on on Exchange Online Kiosk, a base it is sold for that no
        # stack held, and beside Teams Rooms Standard, which carries no Exchange plan -- so 160
        # must not read it as the add-on's base.
        @('EXCHANGEDESKLESS', 'EXCHANGEARCHIVE_ADDON'),
        @('MEETING_ROOM', 'EXCHANGEARCHIVE_ADDON'),
        # 2026-10-03: Business Premium beside a second licence that carries its Entra ID P1 (EMS) or
        # its Defender for Office 365 (Office 365 E3) -- the stacks where 260's downgrade loses the
        # capability only if Business Premium's own copy is the live one.
        @('SPB', 'EMS'),
        @('SPB', 'ENTERPRISEPACK'),
        # 2026-10-03 (the tenant-data op): Microsoft 365 E3 beside an Enterprise Cloud PC, beside
        # Power BI Pro, beside Premium Per User and beside both. No stack held a Cloud PC or a
        # standalone Power BI licence, so 150 and 175-178 booked on no seat whatever the tenant
        # said. E3 carries every Cloud PC Enterprise prerequisite (no CPC_PREREQUISITE card on its
        # own) and bundles no Power BI Pro (240 and 175 Path 2 stay out).
        @('SPE_E3', 'CPC_E_2C_8GB_128GB'),
        @('SPE_E3', 'POWER_BI_PRO'),
        @('SPE_E3', 'PBI_PREMIUM_PER_USER'),
        @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER'),
        # 2026-10-06: Microsoft 365 E5, which includes Power BI Pro, beside a standalone Power BI Pro
        # (070's duplicate, which 240 defers to) and beside Premium Per User (175's swap to the PPU
        # add-on, 178). No stack paired a Power BI licence with a suite that includes Power BI Pro.
        @('SPE_E5', 'POWER_BI_PRO'),
        @('SPE_E5', 'PBI_PREMIUM_PER_USER'),
        # 2026-10-08: M365_TEAMS_PREMIUM, the current Microsoft Teams Premium part number, joined the
        # Teams Premium set (Helpers' $teamsPremiumSkus). It has no price row, and no stack held any
        # Teams Premium spelling, so its readers booked on no seat here. Microsoft 365 E3 beside it
        # reaches 090's no-Teams swap, whose Teams-dependent add-on note (Get-TeamsDependentAddonNote)
        # and Review demotion read the set (256's standalone-Exchange swap reads it the same way); the
        # Copilot Business stack reaches 100's Teams Premium + Copilot overlap on an unpriced spelling,
        # which books 0 at Review, and 090's note beside Business Premium.
        @('SPE_E3', 'M365_TEAMS_PREMIUM'),
        @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS', 'M365_TEAMS_PREMIUM'),
        # 2026-10-08, the unpriced-licence class. The catalogue NAMES these three licences and holds
        # no price row, suite row or capability profile for any of them (read that day), so the
        # audit sees a licence it cannot price. 070 reads the unknown-licence flag the worker sets
        # and puts a duplicate beside one forward at Review (DUPLICATE_REVIEW, "unmapped SKU(s)");
        # 010 does not read it, it decides paid-or-free from the price rule (a licence with no price
        # above zero that is not recognised free is paid), which is what these stacks put in front of
        # the disabled-account shapes. Business Central Premium (it was Team Members until 2026-10-12,
        # when the owner priced that one at 6.90 and the licence left this class: it is a PRICED
        # Dynamics app licence now, held by the three stacks added that day) is an unpriced, non-trial
        # licence; the Microsoft 365 E3 Hub spelling is a mailbox
        # suite the catalogue cannot see into (no bundle row, so no Exchange token, no Teams); the
        # Teams Commercial trial is unpriced AND trial-named, so it must not read as a paid
        # licence. Microsoft 365 E3 beside the Premium licence is a priced suite beside an
        # unpriced one; adding Enterprise Mobility + Security gives 070 a real duplicate (the
        # suite carries EMS's plans, as the SPE_E3 + EMS stack above) beside the unmapped licence.
        @('DYN365_BUSCENTRAL_PREMIUM'),
        @('Microsoft_365_E3'),
        @('TEAMS_COMMERCIAL_TRIAL'),
        @('SPE_E3', 'DYN365_BUSCENTRAL_PREMIUM'),
        @('SPE_E3', 'EMS', 'DYN365_BUSCENTRAL_PREMIUM'),
        # 2026-10-09 (the owner's ruling that an unpriced trial counts as free). 070's duplicate
        # beside the Teams Commercial trial: the trial is recognised free, so it is not an unknown
        # licence and must not hedge the duplicate, which stays a plain DUPLICATE at High at the
        # same money as Microsoft 365 E3 beside Enterprise Mobility + Security alone (the stack
        # above does hedge it, the Premium licence being a paid licence the catalogue holds
        # no data for).
        @('SPE_E3', 'EMS', 'TEAMS_COMMERCIAL_TRIAL'),
        # 2026-10-09. A priced licence beside the Teams Commercial trial (priced; the trial named,
        # unpriced and trial-named, so a reader of the name takes it for free): a licensed guest on a
        # small user mailbox holding one of the pair is the class whose figure moved when the paid
        # stack was read with the free-licence predicate (GUEST_REVIEW from Tier 2 to Tier 1 at the
        # priced licence's cost), and the shipped grid held the trial only alone. By the owner's
        # ruling (2026-10-09: an unpriced trial counts as $0 / free and cannot justify a paid
        # claim) that move IS the intended reading, so a sweep against master shows it on this
        # class, and only on this class, as higher GUEST_REVIEW rows -- the same Tier-1 card master
        # already gives a guest holding an explicit 0.00-row free licence. Windows 10/11 Enterprise
        # E3 carries no mailbox; Microsoft 365 Apps for enterprise is priced and has a capability
        # profile.
        @('WIN10_VDA_E3', 'TEAMS_COMMERCIAL_TRIAL'),
        @('OFFICESUBSCRIPTION', 'TEAMS_COMMERCIAL_TRIAL'),
        # Audit finding 36: card 278's two routes from Microsoft 365 Apps for enterprise, which card 190 releases where it holds its own move.
        @('EXCHANGEDESKLESS', 'OFFICESUBSCRIPTION'),
        @('EXCHANGESTANDARD', 'OFFICESUBSCRIPTION'),
        # 2026-10-11 (the trial ruling reaches the last "is this free" readers: the identity-only
        # test with its four callers, 050's and 280's all-free arms, 030's and 040's mixed-price
        # notes and the phone-resource test). Entra ID P1 beside the Teams Commercial trial, an
        # identity licence beside an unpriced, trial-named one. Until then the trial counted as a
        # PAID licence there, so the seat was not identity-only: 050 assessed it, and 030 / 040 wrote
        # the zero-activity line where an identity-only seat gets the sentence naming the licence.
        # Under the ruling the trial is free and the seat is identity-only, as it already was
        # beside an explicit 0.00 row (the next stack).
        @('AAD_PREMIUM', 'TEAMS_COMMERCIAL_TRIAL'),
        # The control for the stack above: the same identity licence beside Power Automate Free,
        # which has an explicit 0.00 row. Identity-only before the ruling's follow-up as well, so a
        # sweep against master must show no difference on this stack at all.
        @('AAD_PREMIUM', 'FLOW_FREE'),
        # 2026-10-11 (the review of the change above). The pair above is the grid's only identity
        # licence beside the trial, and no later card books on it once 050 stands down, so a sweep
        # that moved no row there said nothing about the class. On a stack where a later card does
        # book, 050's Savings-0 no-activity card used to stand it down, and reading the trial as
        # free releases it, exactly as an explicit 0.00 row beside the same licences always has.
        # Entra ID P2 beside the trial: 200's P2 to P1 downgrade, a standalone P2 with nothing
        # beside it that bundles P2.
        @('AAD_PREMIUM_P2', 'TEAMS_COMMERCIAL_TRIAL'),
        # Enterprise Mobility + Security and a standalone P2 beside the trial: EMS E5 bundles P2,
        # so 070 books the standalone one as a duplicate at its full price, and 200 stays silent
        # (its own gate reads the bundle).
        @('EMSPREMIUM', 'AAD_PREMIUM_P2', 'TEAMS_COMMERCIAL_TRIAL'),
        # The Entra Suite beside a standalone P2 and no other Entra ID P1, no trial. Since register item 44 (2026-12-30) 070
        # puts nothing forward here: the Suite needs an Entra ID P1 base and includes neither P1 nor P2, and this P2 is the
        # only base on the account. 200 books its step down to P1 instead (070 booked the whole P2 before).
        @('ENTRA_SUITE', 'AAD_PREMIUM_P2'),
        # The same beside the trial, which no card reads as a reason to stand down.
        @('ENTRA_SUITE', 'AAD_PREMIUM_P2', 'TEAMS_COMMERCIAL_TRIAL'),
        # Register item 44, the two seats where 070 still claims the P2 beside the Suite: a standalone Entra ID P1 that stays
        # as the base (070 booked P1 and P2 together before), and Microsoft 365 E3 as the base -- the control, and on the
        # shapes where 255 moves that E3 to Office 365 E1 the seat where the P2 is kept as the base that is left.
        @('ENTRA_SUITE', 'AAD_PREMIUM_P2', 'AAD_PREMIUM'),
        @('SPE_E3', 'ENTRA_SUITE', 'AAD_PREMIUM_P2'),
        # Register item 41: Office 365 E3 listed before the Microsoft 365 E3 that makes it a duplicate, with the add-ons 085
        # folds into an E5. 085 built its consolidation on the Office 365 E3 that 070 removes; it now reads the E3 that stays.
        @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO', 'SPE_E3'),
        # Register item 38: two E3 suites, each pair in both list orders. 070 removes the Office 365 E3; 255 and 090 read the
        # Microsoft 365 E3 that stays whatever the order, and on the email-only shapes 256 takes that suite over where it books more.
        @('Microsoft_365_E3_(no_Teams)', 'Office_365_E3_(no_Teams)'),
        @('Office_365_E3_(no_Teams)', 'Microsoft_365_E3_(no_Teams)'),
        @('SPE_E3', 'ENTERPRISEPACK'),
        @('ENTERPRISEPACK', 'SPE_E3'),
        # Register item 70: 080 prices its frontline move on the suite that stays, as 255 and 090 do. Four more pairs with the suite that 070
        # removes listed first: an E5 that stays (180's voice swap), two Microsoft 365 suites, two Business suites, and two Office 365 E3
        # spellings (190's move to Office 365 E1). The opposite order of the first is the stack SPE_E5 + ENTERPRISEPACK.
        @('ENTERPRISEPACK', 'SPE_E5'),
        @('SPE_E3', 'SPE_E5'),
        @('O365_BUSINESS_PREMIUM', 'SPB'),
        @('Office_365_E3_(no_Teams)', 'ENTERPRISEPACK'),
        # The control of item 70: two suites of which 070 puts neither forward. 080 keeps its pick there.
        @('ENTERPRISEPACK', 'SPB'),
        # Register item 60: an Intune Suite beside a base on which 232 writes its note at 0. On a disabled room card 160 removes the Suite.
        @('SPE_E3', 'INTUNE_SUITE'),
        # Register item 56: 195 consolidates a Business Basic without Teams with the desktop apps license; 256 books the same Basic without the guard.
        # The pair with Teams, where 090 books it as well, is on the grid above.
        @('Microsoft_365_Business_Basic_EEA_(no_Teams)', 'O365_BUSINESS'),
        # Register item 74: a license that 070 calls covered by the suite which 080 moves to a smaller plan. Microsoft 365 F3 covers both of the first two,
        # Office 365 E1 and Business Basic cover none of the three. SPE_E3 + EMS and the two E5 stacks of the rule were on the grid already.
        @('SPE_E3', 'AAD_PREMIUM'),
        @('SPE_E3', 'INTUNE_A'),
        @('SPB', 'AAD_PREMIUM'),
        # Two licences whose Microsoft product name says free: Business Apps (free) and Microsoft
        # Teams Trial. Both were named and unpriced, with no bundle row or profile, and neither part
        # number carries a trial or free marker, so a rule that reads the NAME would take them for
        # free where one that reads the part number does not. Business Apps (free) got its explicit
        # 0.00 row on 2026-10-11, so it is free by its row now and this stack sweeps the free-only
        # licence; the Teams Trial licence is still a name-rule seat (for the word Trial), and the
        # education Fabric (Free) licence at the end of this list is the seat for the word Free.
        @('SMB_APPS'),
        @('MS_TEAMS_IW'),
        # A known Kiosk mailbox beside a licence the catalogue holds no data for: on a disabled
        # shared mailbox 010's archive arm asks what the other licence provides, and a licence with
        # no data is the case that decides between a hedge at Review and the determinate sentence.
        @('EXCHANGEDESKLESS', 'DYN365_BUSCENTRAL_PREMIUM'),
        # 2026-10-11 (the names and prices batch). The Entra Suite Step-Up for Entra ID P2 was a
        # 0.00 placeholder and is priced 7.80, a paid identity licence: beside the P2 it requires the
        # seat is identity-only (050 silent, 030/040 name the held licences instead of restating
        # zeros), and 200-EntraP2Downgrade must not propose P2 -> P1 on it, since the Step-Up needs P2.
        @('AAD_PREMIUM_P2', 'Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2'),
        # The BARE pair of Entra ID P2 and Entra ID Governance: 232's Step-Up arm (no other P1 source
        # on the seat) compares the Step-Up, 7.80, with the Governance licence it would replace, 6.10,
        # and stays at Review / 0. The existing Governance stacks all carry another P1- or P2-bearing
        # suite (the bare-Suite arm, or a duplicate claim on the P2) and never reach it.
        @('AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE'),
        # Microsoft 365 E3 carries Intune Plan 2 since the July 2026 packaging, so the standalone
        # Intune Plan 2 (3.50) beside it is 070's partial duplicate, now priced and understood.
        @('SPE_E3', 'INTUNE_P2'),
        # Project Plan 3 for departments (26.00): in the license list of 27 stored runs, no seat assigned. Read by 095 and 026 as Project Plan 3.
        @('SPE_E3', 'PROJECT_PLAN3_DEPT'),
        # Power BI Pro for departments (12.10): read as Power BI Pro by 026, 070, 095, 174 to 178 and 240.
        @('SPE_E3', 'POWER_BI_PRO_DEPT'),
        # A Teams Rooms Pro room without Audio Conferencing (34.70) beside an Exchange Online Plan 1:
        # a room stack like the Teams Rooms Pro ones above, for 160's cards at the new price.
        @('Microsoft_Teams_Rooms_Pro_without_Audio_Conferencing', 'EXCHANGESTANDARD'),
        # Microsoft 365 E7 (91.92) alone: priced, named, with no bundle row and no capability profile
        # yet, which is the state the audit reads it in (the E7 modelling is a separate change).
        @('MICROSOFT_365_E7'),
        # Microsoft 365 E5 with Phone System and the 120-minute Domestic Calling Plan (5.20, a part
        # number the catalogue now names): 105's calling-plan shelfware opens at the price, 62.40 a
        # year on authoritative zero PSTN calls, Review / 0 where the call log is unmeasured.
        @('SPE_E5', 'MCOEV', 'MCOPSTN_5'),
        # 2026-10-12 (the six calling-plan spellings the set lacked; licence expert, 2026-10-11), four
        # stacks on Microsoft 365 E3 with a standalone Teams Phone Standard so 105's two read sites are
        # reached without 070's duplicate on a bundled Phone System. The pay-as-you-go plan (1.73: a
        # number and 0 minutes) ALONE: on master it was no calling plan at all (the Teams Phone card
        # said "no Microsoft Calling Plan detected" and nothing priced it); now the card says the
        # plan has no outbound route without Communications Credits, and the fee books 20.76 a year
        # on authoritative zero calls, Review / 0 where the log is unmeasured.
        @('SPE_E3', 'MCOEV', 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)'),
        # The same plan BESIDE Communications Credits: a routed pair (no Teams Phone card at all,
        # where master wrote none either because the credits were already a set member); the fee is
        # still the shelfware, the credits never are.
        @('SPE_E3', 'MCOEV', 'Microsoft_Teams_Calling_Plan_pay_as_you_go_(country_zone_1)', 'MCOPSTNC'),
        # The 240-minute Domestic Calling Plan (no price row): a route (the Teams Phone card master
        # wrote is gone) and, on zero calls, a shelfware card at Review with no figure where master
        # dropped it in silence -- the unpriced-target rule until the owner prices it.
        @('SPE_E3', 'MCOEV', 'MCOPSTN_6'),
        # The legacy PSTN Usage Calling Plan (pay per minute, USD 0 idle): a route, and never a
        # shelfware card on any basis -- the seat that proves the consumption exclusion.
        @('SPE_E3', 'MCOEV', 'MCOPSTNPP'),
        # Viva Learning (3.50) beside Microsoft 365 E3: a priced licence the catalogue understands, so
        # it no longer hedges a neighbouring duplicate or counts as an unmapped licence.
        @('SPE_E3', 'VIVA_LEARNING'),
        # The Extra Features licence (0.00, free) beside Microsoft 365 E3: a free licence beside a
        # paid suite adds nothing to the cost and no unpriced-licence clause to the cards.
        @('SPE_E3', 'Microsoft_365_E3_Extra_Features'),
        # A free add-on beside an identity licence (Copilot Studio user licence, 0.00, beside Entra ID
        # P2): the paid stack is identity-only, so 050 stays silent on zero workload activity.
        @('AAD_PREMIUM_P2', 'VIRTUAL_AGENT_USL'),
        # A free-only stack (E5 Extra Features, 0.00): the seat 010 and 125 read as holding nothing paid.
        @('M365_E5_SUITE_COMPONENTS'),
        # Microsoft Fabric (Free) for faculty: the one unpriced licence whose Microsoft product name says Free
        # and whose part number says nothing (no price row, not in the free set, no trial or free marker), so
        # the name rule is the only thing that reads it as free -- the seat Business Apps (free) was until its
        # 0.00 row. An education licence and a grid seat for the name rule alone: no card is written for it, and
        # it is what lets 010 and 125 read the seat as holding nothing paid.
        @('POWER_BI_STANDARD_FACULTY'),
        # 2026-10-11 (the review of the names-and-prices batch): Microsoft 365 E3 beside the Customer Insights base
        # licence, a TENANT subscription (AppliesTo Company) the owner priced at 1,473.00 per tenant per month. Priced
        # per user it booked the whole subscription on one holder's removal card (18,152.04 on this stack at Tier 1).
        # Since 2026-10-12 the licence IS priced (1,473.00) and is listed as tenant-level (tenantLevelSkus), so
        # Build-UserContext keeps it out of the seat's cost: AnnualCost is identical to master on every seat of
        # this stack (the same seat on Microsoft 365 E3 alone), and so is every booked figure, because a scenario
        # that sums the price of the licences a seat holds on its own skips a licence that fails
        # Test-SkuIsAssessable. Before that rule 20 of its 980 seats moved on the first run: a room (160) booked
        # the licence's price (+476.04 on the row once the cap bites) and a no-activity seat (050) lost its
        # right-size (-371.64), because both read Get-SkuMonthlyPrice of a held licence that is priced but not in
        # the cost. The wording of the cards that name an unpriced licence moves (this one has a price now). The
        # seat that keeps a per-tenant price from entering a per-user figure unseen.
        @('SPE_E3', 'DYN365_CUSTOMER_INSIGHTS_BASE'),
        # 2026-10-12 (tenant spend): Dynamics 365 Sales Enterprise (91.00 a month, priced by the owner) beside
        # Microsoft 365 E3. A Dynamics 365 app licence is real spend the audit cannot assess (it collects no
        # Dynamics usage), so the seat's AnnualCost stays the E3 figure -- the 91.00 goes to the unassessed cost --
        # and no whole-account card books it. It moves no row against master: the sums that read a held licence's
        # price skip it (Test-SkuIsAssessable), as they skip the tenant plan above.
        @('SPE_E3', 'DYN365_ENTERPRISE_SALES'),
        # The same licence beside E3 and EMS: EMS is a duplicate of E3's own identity bundle, and a priced
        # Dynamics licence is a licence the catalogue understands, so 070 raises DUPLICATE (High) where master
        # raised DUPLICATE_REVIEW beside the unmapped licence: tag and confidence move, the duplicate's own money
        # does not.
        @('SPE_E3', 'EMS', 'DYN365_ENTERPRISE_SALES'),
        # A tenant-level part number (extra file storage, 0.18 a GB a month) held by a seat: it contributes to
        # neither the seat's cost nor its unassessed cost, so this seat sweeps identical to Microsoft 365 E3 alone.
        @('SPE_E3', 'SHAREPOINTSTORAGE'),
        # 2026-10-12 (the licence-class fix round). Dynamics 365 Sales Enterprise ALONE: an account whose only licence is
        # one the audit counts in spend and never assesses. Its AnnualCost is 0 and the 91.00 is in the unassessed cost,
        # so 010, 030 and 125 -- which read a zero cost as "free SKU only" or "no financial impact" -- say the account
        # holds a licence they do not assess instead (Get-UnassessedLicenceClause), and no whole-account card books it.
        @('DYN365_ENTERPRISE_SALES'),
        # Office 365 E3 beside the same licence: the Enterprise suite WITHOUT the Windows and EMS components of Microsoft 365
        # E3, the stack 050 right-sizes and 135 reclaims, so both read a seat whose only assessable licence is a suite.
        # It sweeps identical to Office 365 E3 alone in every booked figure.
        @('ENTERPRISEPACK', 'DYN365_ENTERPRISE_SALES'),
        # 2026-10-12 (the licence-class fix round, second step). Enterprise Mobility + Security E3, and a Teams Rooms Pro room licence,
        # each beside the same priced Dynamics licence. They gate the released unknown-licence hedge on a GUEST. On master the Dynamics
        # licence has no price, so it sits in the guest's paid stack as a licence of unknown price: the mailbox-grant census of 125 reads
        # 'Unknown' and the review keeps its Exchange leg, the lower, hedged figure (on most guest seats a Tier 2 card where the twin books
        # Tier 1). Priced, the licence is counted aside (Test-SkuIsAssessable; Get-PaidSkuStack leaves it out), the census sees only the
        # licence that is left, which grants no mailbox, and the review books exactly what the seat WITHOUT the Dynamics licence books on
        # master (EMS alone; the Rooms Pro licence alone): the same tier, figure, confidence and claim stamp. Rows therefore move HIGHER
        # against master on guest seats, by design, and the Dynamics price is in no figure. The suite stacks above cannot reach it:
        # Microsoft 365 E3 grants a mailbox, so the census keeps the leg with or without the Dynamics licence and those seats book what
        # master books.
        @('EMS', 'DYN365_ENTERPRISE_SALES'),
        @('Microsoft_Teams_Rooms_Pro', 'DYN365_ENTERPRISE_SALES'),
        # 2026-10-22 (the audit-log fields' first consumers): a Power Platform licence beside a suite. 050's Power Platform note ("verify
        # Power Platform usage by hand") needs a held Power Apps or Power Automate licence beside the suite it right-sizes or removes;
        # the grid held POWERAPPS_PER_USER only on its own and POWER_AUTOMATE_PER_USER nowhere.
        @('SPE_E3', 'POWERAPPS_PER_USER'),
        # 2026-10-24 (the Power Apps review card, decision D2): the per app plan beside the same suite, the control of the stack above. A per app plan is allocated to an environment and consumed
        # when an app is shared with a user, not a licence a per-user card can measure or reclaim (Learn, "About Power Apps per app plans"), so the card reads POWERAPPS_PER_USER only: a seat that
        # holds the per app plan and not Power Apps Premium must never reach it.
        @('SPE_E3', 'POWERAPPS_PER_APP'),
        # 2026-10-25 (the Power Automate part numbers). POWER_AUTOMATE_PER_USER is not a Microsoft part number: Microsoft's "Product names and service
        # plan identifiers for licensing" lists the per-user Power Automate licences as FLOW_PER_USER ("Power Automate per user plan") and
        # POWERAUTOMATE_ATTENDED_RPA ("Power Automate Premium"), so no tenant held the stack that stood here; it is now the current Power Automate
        # Premium beside the suite. And Power Apps Premium beside the per user plan: the catalogue read Power Apps Premium as INCLUDING FLOW_PER_USER,
        # so 070 booked the Power Automate licence as a duplicate, while Power Apps Premium carries only Flow_PowerApps_PerUser ("Power Automate for
        # Power Apps per User Plan": flows in an app's context; Microsoft's Power Automate licensing FAQ). The stack came in before the catalogue fix,
        # so the sweep shows the withdrawn duplicate.
        @('SPE_E3', 'POWERAUTOMATE_ATTENDED_RPA'),
        @('SPE_E3', 'POWERAPPS_PER_USER', 'FLOW_PER_USER'),
        # 2026-11-03, Lane D (the per-licence grace window): Microsoft 365 E3 beside each of three priced add-ons that 095 reads and no grid stack held, so the Audio Conferencing, Project
        # Plan 3 and Project Online Essentials branches of 095 were reached by no seat. They are the stacks the licence-state shapes need to show the change on those branches.
        @('SPE_E3', 'MCOMEETADV'),
        @('SPE_E3', 'PROJECTPROFESSIONAL'),
        @('SPE_E3', 'PROJECTESSENTIALS'),
        # 2026-11-03, later (Lane D, 178's Premium Per User add-on): the add-on PBI_PREMIUM_PER_USER_ADDON (8.50 a month) in the shapes 178 reads, and no grid stack held it, so the rule that holds
        # the booked legs back WITH a held-back add-on (when no licence that stays provides Power BI Pro) was reached by no seat. The add-on beside a standalone Pro is the add-on-only leg; beside
        # the full Premium Per User licence it is a second leg (the co-hold), and beside Pro as well it is the three-leg seat. Microsoft 365 E5 provides Power BI Pro, so the E5 stack is the one
        # where the suite that stays carries the Pro and the rule must not hold anything with the add-on.
        @('SPE_E3', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON'),
        @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'),
        @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'),
        @('SPE_E5', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'),
        # 2026-11-21 (scenario 070 and a Teams Rooms licence): Teams Rooms Pro beside Microsoft 365 E5, both priced. A Teams Rooms licence is a device licence and a user
        # suite is not authorized on a room device, yet 070 read the Rooms licence as fully covered by the suite (a duplicate at High) while 160 put the suite forward on the
        # same room, together the room's whole licence cost. The grid held no Rooms licence beside an E5 suite, so a sweep could not see that class.
        @('Microsoft_Teams_Rooms_Pro', 'SPE_E5'),
        # 2026-11-21 (the same class, the original seat): Teams Rooms Standard (MEETING_ROOM) with Visio and Microsoft 365 E5 with Calling Minutes, a suite with no price row. 070 read
        # the Standard licence as fully covered by that unpriced suite, so the rule does not depend on the suite carrying a price; the Visio licence is the add-on 026 books on a
        # room, the neighbour that must keep its figure.
        @('MEETING_ROOM', 'VISIOCLIENT', 'SPE_E5_CALLINGMINUTES'),
        # 2026-11-22 (the five Teams Rooms follow-ups, owner rulings of 2026-11-21). A Teams Rooms licence is a device licence, so on an account that is not a room it supplies
        # nothing to the person. Seven stacks, no shape and no trait. (1) Teams Rooms Pro and Exchange Online (Plan 1) beside a standalone Entra ID P1, Intune and Teams Phone:
        # 070 read each standalone as included in the Rooms licence on a person; on the room shapes it still does. (2) The positive control: Microsoft 365 E3 beside Teams Rooms
        # Pro and the standalone Entra ID P1, where the user suite is the provider 070 names. (3) The legacy Teams Rooms Premium beside the current Teams Rooms Pro, alone and
        # beside a standalone Entra ID P1: a possible transition, never a duplicate (the second stack is the control that the EUR 0 note does not suppress the add-on's saving
        # on a room). (4) Enterprise Mobility + Security beside Teams Rooms Pro: 225 named the Rooms licence as the supplier of the Entra ID P1 that survives the suite. The
        # guest-typed room (shape gRoom) and the Conditional Access shapes meet these and the earlier Teams Rooms stacks, so 125's classification card and 110's review card
        # need no stack of their own.
        @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'AAD_PREMIUM'),
        @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'INTUNE_A'),
        @('Microsoft_Teams_Rooms_Pro', 'EXCHANGESTANDARD', 'MCOEV'),
        @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', 'AAD_PREMIUM'),
        @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro'),
        @('MTR_PREM', 'Microsoft_Teams_Rooms_Pro', 'AAD_PREMIUM'),
        # 2026-11-22 (the follow-up to PR #419): Teams Rooms Pro beside Microsoft 365 E5 and a standalone Teams Phone (a different retained provider on a room), Exchange Online
        # Plan 1 beside Teams Phone (the shared-mailbox swap beside a guest route worth less than the swap), and Business Premium / Office 365 E3 beside a Teams Rooms licence
        # (the Entra ID P1 source reads of 260, 025 and 080 with the suite's own plan switched off).
        @('Microsoft_Teams_Rooms_Pro', 'SPE_E5', 'MCOEV'),
        @('EXCHANGESTANDARD', 'MCOEV'),
        @('SPB', 'Microsoft_Teams_Rooms_Pro'),
        @('ENTERPRISEPACK', 'MTR_PREM'),
        @('EMS', 'Microsoft_Teams_Rooms_Pro'),
        # 2026-11-23 (the three double claims tracked after PR #420). An Office 365 E3 and a Microsoft 365 E3 (no Teams) beside E5 add-ons that make 085's consolidation book, on
        # a shared mailbox: past 50 GB 025 books the switch to Exchange Online Plan 2 and 085 booked beside it; on a small mailbox 020 books its removal or its netted swap; on
        # hold neither books and 085 stays. No grid seat held such a stack before, so no sweep could see the pair.
        @('ENTERPRISEPACK', 'MCOEV', 'POWER_BI_PRO'),
        @('Microsoft_365_E3_(no_Teams)', 'MCOEV', 'IDENTITY_THREAT_PROTECTION'),
        # 2026-11-23 (the same lane, 180 and 250 beside 070's removal of the E5 they would swap): Microsoft 365 E5 beside the E5 with Calling Minutes and Teams Phone (the seat the
        # brief measured, the row already at the account cost) and beside Visio, an add-on 070 does not claim, so the swap's figure moved the row: 732.48 + 104.40 + 77.28 was
        # capped at the account's 888.48 where the two real actions free 836.88. The grid's only E5 + E5 with Calling Minutes stack before it was capped on every seat.
        @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'MCOEV'),
        @('SPE_E5', 'SPE_E5_CALLINGMINUTES', 'VISIOCLIENT'),
        # 2026-11-23 (the same lane, 085's consolidation and 105's Teams Phone swap on one Teams Phone licence, owner ruling: the row books the better route once). On a held shared
        # mailbox (020 and 025 book nothing there) the Microsoft 365 E3 (no Teams) + Teams Phone + Defender Suite stack above is the seat where the swap is worth more (74.40 against
        # 27.36); beside the Purview Suite as well the consolidation is worth more (152.16); Teams Phone alone beside the suite is the control (085 books 0 and claims nothing, 105 books
        # 74.40); Entra ID P2 beside it is the guest seat the brief measured, where 125's route nets both cards.
        @('Microsoft_365_E3_(no_Teams)', 'MCOEV', 'IDENTITY_THREAT_PROTECTION', 'INFORMATION_PROTECTION_COMPLIANCE'),
        @('Microsoft_365_E3_(no_Teams)', 'MCOEV'),
        @('Microsoft_365_E3_(no_Teams)', 'MCOEV', 'AAD_PREMIUM_P2'),
        # Audit finding 37: Exchange Online (Plan 2) beside each standalone licence that keeps the Exchange data loss prevention right after the change.
        @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE'),
        @('EXCHANGEENTERPRISE', 'WACONEDRIVEENTERPRISE'),
        # Audit finding 32: a separate Teams Phone license beside its only Teams license, beside a second one, and Phone System built into an E5
        # that gets Teams from a standalone license, has a calling plan or has Teams Phone Mobile.
        @('SPE_E3', 'MCOEV'),
        @('ENTERPRISEPACK', 'MCOEV'),
        @('Microsoft_Teams_EEA_New', 'MCOEV'),
        @('SPE_E3', 'Microsoft_Teams_EEA_New', 'MCOEV'),
        @('Microsoft_365_E5_(no_Teams)', 'Microsoft_Teams_EEA_New'),
        @('SPE_E5', 'MCOPSTN1'),
        @('SPE_E5', 'Operator_Connect_Mobile'),
        # The license of a call queue or auto attendant beside a suite, and a shared phone beside a mailbox plan.
        @('SPE_E3', 'PHONESYSTEM_VIRTUALUSER'),
        @('MCOCAP', 'EXCHANGESTANDARD'),
        # Audit finding 45: a Teams trial where no paid license has Teams (165's transition review) and where the suite has it (165's cleanup).
        @('Microsoft_365_E3_(no_Teams)', 'TEAMS_EXPLORATORY'),
        @('SPE_E3', 'TEAMS_EXPLORATORY'),
        # Register items 23 and 25: priced licenses no card read. The departmental licenses take the branch of their commercial twin: 095 (Visio Plan 2's
        # and Project Plan 1's own arms; the other two are in the stacks above), 178 and 175 (Premium Per User alone, beside the departmental Pro and beside an E5),
        # 070 and 240 (Pro beside an E5) and 220 (Visio Plan 1 beside Business Standard).
        @('SPE_E3', 'VISIO_PLAN2_DEPT'),
        @('SPE_E3', 'PROJECT_PLAN1_DEPT'),
        # The commercial Planner Plan 1, the same arm of 095 (owner decision 76).
        @('SPE_E3', 'PROJECT_P1'),
        @('SPE_E3', 'PBI_PREMIUM_PER_USER_DEPT'),
        @('SPE_E3', 'PBI_PREMIUM_PER_USER_DEPT', 'POWER_BI_PRO_DEPT'),
        @('SPE_E5', 'POWER_BI_PRO_DEPT'),
        @('SPE_E5', 'PBI_PREMIUM_PER_USER_DEPT'),
        @('O365_BUSINESS_PREMIUM', 'VISIO_PLAN1_DEPT'),
        # Teams Essentials: 091 on each edition alone, the edition without a mailbox beside an Exchange plan and beside Teams Phone, and 070's duplicate.
        @('TEAMS_ESSENTIALS_AAD'),
        @('Teams_Ess'),
        @('EXCHANGESTANDARD', 'Teams_Ess'),
        @('Teams_Ess', 'MCOEV'),
        @('SPE_E3', 'TEAMS_ESSENTIALS_AAD'),
        # Register item 24: card 232 reads every Entra ID Governance and Entra Suite spelling. Every governance stack above holds the standard one.
        # Frontline governance beside the suite (232 alone: 070's bundle row lacks the spelling), Governance P2 beside the long suite spelling, the standard
        # license beside the Frontline suite, Frontline governance beside Entra ID P2 (200's downgrade or 232's consolidation, never both), and a Governance P2
        # beside the P2 it requires, where 232 books no consolidation.
        @('SPE_F1', 'ENTRA_SUITE', 'ENTRA_ID_GOVERNANCE_FLW'),
        @('SPE_F1', 'Microsoft_Entra_Suite', 'ENTRA_ID_GOVERNANCE_P2'),
        @('SPE_F1', 'ENTRA_SUITE_FLW', 'ENTRA_ID_GOVERNANCE'),
        @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_FLW'),
        @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE', 'ENTRA_ID_GOVERNANCE_P2'),
        # Register item 61: the Frontline step-up beside the Entra ID P2 it requires, where 200 proposes no downgrade to P1.
        @('SPE_F1', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE_P2_FLW')
    )

    # -- the service plans each licence carries, for the _DisabledPlans traits (2026-10-01) --
    # Microsoft's names, from "Product names and service plan identifiers for licensing"
    # (learn.microsoft.com, read 2026-10-01): Exchange Online Archiving is EXCHANGE_S_ARCHIVE_ADDON
    # in Microsoft 365 Business Premium, in its EEA (no Teams) edition and in the Exchange Online
    # Archiving for Exchange Online add-on, and EXCHANGE_S_ARCHIVE in Exchange Online Archiving for
    # Exchange Server; Exchange Online (Plan 1) is EXCHANGE_S_STANDARD. Read again 2026-10-03:
    # EXCHANGE_S_ARCHIVE_ADDON is also in the Microsoft 365 F5 Compliance, F5 Security + Compliance
    # and Security and Compliance for Firstline Workers add-ons. Only the plans a trait
    # switches off are listed: the archive plans on every licence of the grid that carries them --
    # the archiving add-on has no catalogue row, so its plan list is how a sweep knows it still
    # provides the archive -- and the Plan 1 mailbox plan on the standalone licence the trait
    # switches it off on, and on Business Premium for the trait that switches off its own. The second no-Teams
    # spelling is the catalogue's. 2026-10-02: Exchange Online (Plan 2) is EXCHANGE_S_ENTERPRISE in
    # Office 365 E3, Microsoft 365 E3 and E5 and the standalone, and SharePoint (Plan 2) is
    # SHAREPOINTENTERPRISE in Office 365 E3. The per-licence map also reads a licence's LIVE plans --
    # a live plan of its own keeps a token its row would otherwise carry through a switched-off one --
    # so a licence with such a plan lists it too; of these licences only Business Premium has one
    # (its archive plan). 2026-10-03 (Learn, page of 2026-09-29): Entra ID P1 is AAD_PREMIUM in
    # Microsoft 365 E3, EMS and Business Premium; Defender for Office 365 (Plan 1) is ATP_ENTERPRISE
    # in Office 365 E3, Microsoft 365 E3 and Business Premium; Teams is TEAMS1 in Microsoft 365 E5.
    # 2026-10-06 (Learn, read that day; its table last updated 2026-08-19): Power BI Pro is
    # BI_AZURE_P2 (70d33638-9c74-4d01-bfd3-562de28bd4ba) in Microsoft 365 E5, in the Power BI Pro
    # licence and in Power BI Premium Per User (beside its own BI_AZURE_P3, which no trait switches
    # off). Neither standalone has a catalogue row, so their plan lists are how a sweep knows they
    # still provide Power BI Pro live beside a suite with its plan switched off.
    # 2026-10-24 (Learn's service-plan reference, read 2026-10-23/24 for the PR 3 plan and again 2026-10-24; the page's table was last updated 2026-08-19;
    # the catalogue carries no token for the plan): Power Virtual Agents for Office 365 -- Copilot Studio for Teams -- is POWER_VIRTUAL_AGENTS_O365_F1 in
    # Microsoft 365 F3 and Office 365 F3, POWER_VIRTUAL_AGENTS_O365_P1 in Office 365 E1, POWER_VIRTUAL_AGENTS_O365_P2 in Office 365 E3 (and its no-Teams
    # edition) and Microsoft 365 E3, and POWER_VIRTUAL_AGENTS_O365_P3 in Microsoft 365 E5 and in Business Premium (and its two no-Teams editions). Business
    # Basic is listed with the P1 plan on the plan's word: the published row of its O365_BUSINESS_ESSENTIALS spelling names no Power Virtual Agents plan
    # (the row of its EEA no-Teams spelling names P1). These are the eleven licences the F1 cards of 080, 081 and 265 move a seat from on this grid
    # (Microsoft 365 F1 carries none). disPvaO365 switches the plan off on each, and the worker refuses a plan this table does not list on the licence,
    # so all eleven list it (Office 365 F3, Business Basic and the Office 365 E3 no-Teams edition had no entry).
    # 2026-11-02 (Learn's service-plan reference, read that day): the two EEA no-Teams F3 spellings, which 265 resolves onto the F3 editions and moves to F1 on
    # the held-Kiosk stacks, carry EXCHANGE_S_DESKLESS (4a82b400-a79f-41a4-b4e2-e94f5787b113) and POWER_VIRTUAL_AGENTS_O365_F1
    # (ba2fdb48-290b-4632-b46a-e4ecc58ac11a), the plan ids of their with-Teams twins; disF3Kiosk and disPvaO365 switch them off there, so thirteen sources list it.
    # 2026-11-23 (Microsoft's published service-plan table, its CSV as downloaded 2026-07-22): Microsoft 365 E3 (no Teams) carries POWER_VIRTUAL_AGENTS_O365_P2
    # (041fe683-03e4-45b6-b1af-c0cdc516daee), the plan id of Microsoft 365 E3. The double-claim stacks of that day bring it in as a source of 080's F1 card, so
    # disPvaO365 switches it off there too and fourteen sources list it.
    ServicePlans = @{
        'SPB'                                          = @('EXCHANGE_S_ARCHIVE_ADDON', 'EXCHANGE_S_STANDARD', 'AAD_PREMIUM', 'ATP_ENTERPRISE', 'POWER_VIRTUAL_AGENTS_O365_P3')
        'EMS'                                          = @('AAD_PREMIUM')
        'Microsoft_365_Business_Premium_(no_Teams)'    = @('EXCHANGE_S_ARCHIVE_ADDON', 'POWER_VIRTUAL_AGENTS_O365_P3')
        'Office_365_w/o_Teams_Bundle_Business_Premium' = @('EXCHANGE_S_ARCHIVE_ADDON', 'POWER_VIRTUAL_AGENTS_O365_P3')
        'EXCHANGEARCHIVE_ADDON'                        = @('EXCHANGE_S_ARCHIVE_ADDON')
        'EXCHANGEARCHIVE'                              = @('EXCHANGE_S_ARCHIVE')
        'EXCHANGESTANDARD'                             = @('EXCHANGE_S_STANDARD')
        'STANDARDPACK'                                 = @('EXCHANGE_S_STANDARD', 'POWER_VIRTUAL_AGENTS_O365_P1')
        'O365_BUSINESS_ESSENTIALS'                     = @('POWER_VIRTUAL_AGENTS_O365_P1')
        # Register item 56's stack. Learn's row of this spelling lists the plan (0683001c-0492-4d59-9515-d9a6426b5813; read 2027-01-02): the sixteenth source of disPvaO365.
        'Microsoft_365_Business_Basic_EEA_(no_Teams)'  = @('POWER_VIRTUAL_AGENTS_O365_P1')
        'EXCHANGEDESKLESS'                             = @('EXCHANGE_S_DESKLESS')
        'SPE_F1'                                       = @('EXCHANGE_S_DESKLESS', 'POWER_VIRTUAL_AGENTS_O365_F1')
        'DESKLESSPACK'                                 = @('EXCHANGE_S_DESKLESS', 'POWER_VIRTUAL_AGENTS_O365_F1')
        'Microsoft_365_F3_EEA_(no_Teams)'              = @('EXCHANGE_S_DESKLESS', 'POWER_VIRTUAL_AGENTS_O365_F1')
        'Office_365_F3_EEA_(no_Teams)'                 = @('EXCHANGE_S_DESKLESS', 'POWER_VIRTUAL_AGENTS_O365_F1')
        'SPE_F5_COMP'                                  = @('EXCHANGE_S_ARCHIVE_ADDON')
        'SPE_F5_SECCOMP'                               = @('EXCHANGE_S_ARCHIVE_ADDON')
        'M365_SECURITY_COMPLIANCE_FOR_FLW'             = @('EXCHANGE_S_ARCHIVE_ADDON')
        'PURVIEW_SUITE_FLW'                            = @('EXCHANGE_S_ARCHIVE_ADDON')
        'ENTERPRISEPACK'                               = @('EXCHANGE_S_ENTERPRISE', 'SHAREPOINTENTERPRISE', 'ATP_ENTERPRISE', 'POWER_VIRTUAL_AGENTS_O365_P2')
        'Office_365_E3_(no_Teams)'                     = @('POWER_VIRTUAL_AGENTS_O365_P2')
        'Microsoft_365_E3_(no_Teams)'                  = @('POWER_VIRTUAL_AGENTS_O365_P2')
        'Microsoft_365_E5_(no_Teams)'                  = @('POWER_VIRTUAL_AGENTS_O365_P3')
        'SPE_E3'                                       = @('EXCHANGE_S_ENTERPRISE', 'AAD_PREMIUM', 'ATP_ENTERPRISE', 'POWER_VIRTUAL_AGENTS_O365_P2')
        'SPE_E5'                                       = @('EXCHANGE_S_ENTERPRISE', 'TEAMS1', 'MCOEV', 'BI_AZURE_P2', 'POWER_VIRTUAL_AGENTS_O365_P3')
        'EXCHANGEENTERPRISE'                           = @('EXCHANGE_S_ENTERPRISE')
        'POWER_BI_PRO'                                 = @('BI_AZURE_P2')
        'POWER_BI_PRO_DEPT'                            = @('BI_AZURE_P2')
        # Audit finding 37: the SharePoint plan of the standalone SharePoint (Plan 2) licence, for disSpoDlpSurvivor.
        'SHAREPOINTENTERPRISE'                         = @('SHAREPOINTENTERPRISE')
        # 2026-10-25: Power Apps Premium's plans on Learn's service-plan reference (four of its seven; the AI Builder and Power Pages plans
        # no trait switches off).
        'POWERAPPS_PER_USER'                           = @('POWERAPPS_PER_USER', 'Flow_PowerApps_PerUser', 'DYN365_CDS_P2', 'EXCHANGE_S_FOUNDATION')
        'PBI_PREMIUM_PER_USER'                         = @('BI_AZURE_P2')
        'PBI_PREMIUM_PER_USER_DEPT'                    = @('BI_AZURE_P2')
    }

    # -- removal-claim tags for the co-fire pass (lockstep with the matrix guard) --
    RemovalTags = @(
        'GUEST_REVIEW', 'SHARED_MAILBOX', 'SHARED_MBX_CANDIDATE', 'DISABLED_ACCOUNT',
        'INACTIVE_HOLD', 'DISABLED_ACCOUNT_REVIEW', 'DISABLED_SHARED_MAILBOX', 'NEVER_SIGNED_IN', 'DORMANT',
        'DORMANT_ADMIN', 'AUTOMATION_ACCOUNT', 'NO_ACTIVITY', 'BACKGROUND_SYNC', 'EXO_SHELFWARE',
        'TEAMS_STANDALONE_SHELFWARE',
        # 2026-09-06: 025-NonHumanPremium's whole-account downgrade. It swaps the premium
        # SUITE for Exchange Online Plan 2, but its figure is the whole priced stack less
        # Plan 2 and it stamps every priced licence on the seat, so every OTHER licence
        # there is claimed for removal. Moved out of the guard's downgrade half in the
        # round that made 230/200/232 stand down on it.
        'NON_HUMAN_PREMIUM',
        # 2026-10-02: 130-LegacyServiceAccount's whole-stack replacement, for the same reason --
        # its figure is the whole stack less one Exchange Online plan -- in the round that made
        # the later right-sizers stand down beside a booked one.
        'LEGACY_SERVICE',
        # 2026-10-05: 135-ForwardingMailbox's Mail Contact conversion, which frees the whole
        # licence, in the round that made it net the cards booked before it and the cards after
        # it stand down beside a booked one.
        'FORWARDING_MAILBOX'
    )
}
