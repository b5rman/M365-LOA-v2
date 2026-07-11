# Assessment-Quality Review -- 2026-07-10

Full-catalog review of all 66 scenarios on three dimensions: **relevance** (does the finding earn its place), **license logic** (is the advice licensing-correct), **metric truthfulness** (does each quoted number mean what the sentence implies). Method: one reviewer per scenario grounded in per-tag firing counts + real rendered texts from a real reference-tenant run (3,296 users), followed by an adversarial verification pass per CRITICAL/HIGH/MEDIUM finding (instructed to refute; cross-file access). All 7 CRITICALs additionally hand-verified against source before publication. Findings the verifiers refuted are listed at the end for transparency.

**Totals**: 183 confirmed (7 CRITICAL / 87 HIGH / 85 MEDIUM / 4 LOW), 24 refuted, 89 LOW-unverified. Scenarios with zero confirmed findings: 230-DefenderOverlap, 240-PowerBIProWaste, 270-StaleActivation.

Fix status legend: [ ] open, [x] fixed (PR #). Update this file as fix batches land.
## Root-cause batches -- Phase 1 (2026-07-10)

The 94 CRITICAL+HIGH findings are grouped into root-cause classes for batched TDD fix PRs, CRITICAL-bearing classes first. Each confirmed CRITICAL/HIGH finding below carries a batch tag (`Batch: RCx` or `Batch: SINGLETON`); MEDIUM/LOW are parked. Classification: three independent classifiers + one adversarial reconciler adjudicating every disputed call against source -- all 7 CRITICAL assignments match the pre-publication hand-verification.

| Order | Class | Root cause | Findings | CRITICALs |
| --- | --- | --- | --- | --- |
| 1 | RC5 | Entitlement-aware guard routes covered user to unqualified removal | 6 | #1 020 |
| 2 | RC4 | Wrong consolidation target for held SKU family/variant | 6 | #2 085, #5 195 |
| 3 | RC1 | Money column contradicts prose (Tier-1 override / hedged branch books full cost) | 7 | #3 125 |
| 4 | RC6 | Metric semantics / window mismatch in prose | 21 | #4 175 |
| 5 | RC3 | Missing litigation/retention-hold guard on removal advice | 6 | #6 210 |
| 6 | RC2 | Unmeasured data asserted as measured zero | 12 | #7 260 |
| 7 | RC7 | Pricing/naming/false-claim text error | 26 | -- |
| -- | SINGLETON | Logic/relevance/arithmetic bug fitting no class (each attaches to its scenario file's nearest batch) | 10 | -- |


## CRITICAL (7)

### 1. [CRITICAL] 020-SharedMailbox -- SHARED_MAILBOX (license-logic)

- [x] **An MDO-policy-covered shared mailbox that already holds a Defender for Office 365 entitlement is routed past the MDO-retain branch by the '-not $hasDefenderForO365' guard and lands in the Tier-1 'safe to remove' rec with full AnnualCost savings and zero MDO caveat.** _(fixed: RC5, PR #37)_
  - **Batch: RC5** -- Entitlement-aware guard routes covered user to unqualified removal
  - Branch: safe-removal fall-through for MDO-covered mailboxes that already hold a Defender for O365 entitlement
  - Code: `scenarios/020-SharedMailbox.ps1:83-99,116-130`
  - Evidence: Line 85's guard requires '-not $hasDefenderForO365', so a mailbox with MdoCoverageNonBuiltIn=true AND ATP_ENTERPRISE/THREAT_INTELLIGENCE in EffectiveSkuSet skips the branch whose own text says 'A license is needed to maintain this protection' (line 91). It then reaches lines 124-130: Tier 1, Confidence High, Savings = full AnnualCost, and the $mdoWarning (lines 116-119) only fires when tenant-wide MdoCoverageChecked is FALSE -- here coverage was checked and POSITIVE, so no warning renders. Microsoft Learn (Exchange Online limits, About shared mailboxes) states the shared mailbox must be licensed to apply Defender for Office 365 -- so the rec advises unlicensing a mailbox the code itself verified is MDO-protected, and books the MDO add-on's cost (ATP_ENTERPRISE 1.73/mo = 20.76/yr) into savings instead of netting it. Amplification to cross-check: July 2026 packaging added ATP_ENTERPRISE to E3-family suiteIncludes in M365SkuData.json; if EffectiveSkuSet is suite-expanded (as 210-ArchiveWaste's EXCHANGEENTERPRISE check implies), EVERY MDO-covered E3-family shared mailbox now takes this fall-through and the swap branch is dead for exactly the population it was written for.
  - Suggested direction: When MdoCoverageNonBuiltIn is true and the mailbox holds an MDO entitlement, do not fall through to the clean Tier-1 removal: either emit the retain-MDO variant (keep/right-size to the standalone MDO P1 add-on, savings = AnnualCost minus MDO P1 annual) or at minimum append an MDO caveat to the safe-removal text and net the add-on cost out of Savings.

### 2. [CRITICAL] 085-SuiteInversion -- E5_CONSOLIDATION (license-logic)

- [x] **The comparison target is hardcoded to commercial M365 E5 (SPE_E5) for ALL e3Suites bases, so a real Office 365 E3 user holding Teams Phone + Power BI Pro (EUR 47.02/mo) is told 'E5 is EUR 57.96/mo -- not cheaper' when the tool's own data shows Office 365 E5 (ENTERPRISEPREMIUM, EUR 41.47/mo) bundles both held add-ons and IS cheaper by EUR 5.55/mo (EUR 66.60/yr).** _(fixed: RC4, PR #38)_
  - **Batch: RC4** -- Wrong consolidation target for held SKU family/variant
  - Branch: delta<=0 consolidation branch on an Office 365 E3 (ENTERPRISEPACK) base; same defect class hits both branches for every non-SPE_E3 base in e3Suites (O365 E3, the four no-Teams EEA variants)
  - Code: `scenarios/085-SuiteInversion.ps1:28,41,47,51`
  - Evidence: Verified against the repo's own data files: M365SkuPricing.csv line 7 prices ENTERPRISEPREMIUM at 41.47 (vs SPE_E5 57.96, line 3), and M365SkuData.json line 668 lists MCOEV and POWER_BI_PRO inside ENTERPRISEPREMIUM's suiteIncludes -- so Office 365 E5 fully covers the sample user's add-ons at less than their current EUR 47.02/mo spend, making the rendered claim 'not cheaper' factually wrong for the E5 an O365 E3 holder would naturally read into the unqualified word 'E5'. The scenario's own EDU comment (lines 22-27) acknowledges the hardcoded-SPE_E5 family-mismatch problem for A3 but leaves the identical mismatch live for ENTERPRISEPACK and the no-Teams EEA variants (Helpers.psm1:644-646); for no-Teams bases the SPE_E5 target additionally re-bundles Teams the tenant deliberately unbundled. On the SUITE_INVERSION side the same mismatch understates savings (delta computed vs the pricier SPE_E5) whenever all matched add-ons are O365-E5-covered.
  - Real sample: > Has Office 365 E3 + 2 add-on(s) (Microsoft Teams Phone Standard; Power BI Pro) at €47,02/mo. E5 is €57,96/mo -- not cheaper, but consolidates to a single SKU.
  - Suggested direction: Select the comparison E5 SKU per base family (ENTERPRISEPACK -> ENTERPRISEPREMIUM, no-Teams E3 -> the matching no-Teams E5 variant, SPE_E3 -> SPE_E5) and name that SKU explicitly in both branches, with a price guard when the family target is unpriced.

### 3. [CRITICAL] 125-GuestReview -- GUEST_REVIEW (metrics)

- [x] **The swap-to-cheaper-stack branch books a right-sizing DELTA in rec.Text ('Potential savings: EUR<delta>/yr') but is emitted as Tier 1, and the output layer overrides any Tier-1 user's Estimated Savings to FULL AnnualCost - so the deliverable's savings column contradicts the rec's own netted figure and overstates savings by the entire alt-stack cost.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: cheaper-alternative-stack branch (guest has CA/MDO/mailbox dependencies, savings > 0)
  - Code: `scenarios/125-GuestReview.ps1:90-100,129 (+ modules/OutputWriter.psm1:105-115)`
  - Evidence: Lines 90-99 compute $savings = AnnualCost - altAnnual and put that delta in the text; line 129 forces $rec.Tier = 1 for every branch. OutputWriter.psm1 lines 105-115 show: when any rec has Tier -eq 1 and no Metadata['NoActRightsizeSave'] escape hatch (125 sets no metadata), $userEstimatedSavings = $ctx.AnnualCost. House savings semantics also say Tier 1 = full removal, Tier 2 = right-sizing delta - a 'replace suite with Entra P1 + MDO P1 + EXO P1' recommendation is right-sizing, not removal. Branch fired 0 users on the reference tenant, but whenever it fires the CSV/heatmap money is wrong versus the prose.
  - Suggested direction: Either emit the swap branch at Tier 2 (delta semantics match), or keep Tier 1 and pass the delta through a metadata escape (NoActRightsizeSave-style) so the reported savings equals the text's 'Potential savings' figure.

### 4. [CRITICAL] 175-PowerBIReview -- PBI_REVIEW (metrics)

- [x] **Both capacity-premised branches assert 'Tenant has Power BI Premium Capacity' / 'Premium/Fabric capacity' as fact, but the tenant flag they read is set by a partnumber regex that also matches the per-user PPU SKUs themselves, so in a PPU-only tenant (no capacity at all) the prose tells customers viewers can go Free -- which is false without capacity.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: Path 1 (Pro + tenant capacity) and Path 4 (PPU + tenant capacity) -- the 'Tenant has Power BI Premium Capacity' premise
  - Code: `scenarios/175-PowerBIReview.ps1:38-43, 107-112`
  - Evidence: Path 1 text (line 43): 'Tenant has Power BI Premium Capacity. Report consumers (viewers) can use the Free license...'; Path 4 text (line 112): 'Tenant has Power BI Premium/Fabric capacity... viewers can consume with the Free license'. The flag is computed in M365-LOA-v08.ps1:250-255 as SkuPartNumber -match '^(PBI_PREMIUM|BI_AZURE_P|POWER_BI_PREMIUM)' -- '^PBI_PREMIUM' matches PBI_PREMIUM_PER_USER and PBI_PREMIUM_PER_USER_ADDON, and '^POWER_BI_PREMIUM' matches POWER_BI_PREMIUM_PER_USER. So any tenant with even one PPU seat subscribed sets HasPbiPremiumCapacity=true, making Path 4's capacity gate vacuous for every PPU holder and making Path 1 fire on every Pro holder with a false capacity claim. Removing Pro from 'viewers' on that advice would break their report access (PPU/Pro workspace content is not Free-consumable without real capacity). Additionally, Fabric F-SKU capacity is an Azure resource that never appears in subscribedSkus, so the 'Fabric capacity' wording in Path 4 cannot be backed by this detection either.
  - Suggested direction: Tighten the tenant detection to genuine capacity SKUs only (e.g. PBI_PREMIUM_P*/EM* capacity partnumbers, explicitly excluding *_PER_USER*), or soften both texts to 'tenant subscriptions suggest Premium capacity may be present -- verify in the Fabric/Power BI admin portal' until the detection is SKU-precise.

### 5. [CRITICAL] 195-FrankensteinSuite -- BIZ_PREMIUM_INVERSION (license-logic)

- [x] **The booked savings and 'consolidating may be worth considering' advice count the full cost of M365_DEFENDER_SUITE_BUSINESS (EUR 10/mo) and M365_PURVIEW_SUITE_BUSINESS (EUR 6/mo) as absorbed by Business Premium, but per the repo's own SuiteIncludes data BP covers neither suite -- consolidation would strip MDE P2, MDO P2, Entra ID P2, Defender for Identity, Defender for Cloud Apps and E5-grade Purview, and the High-confidence savings figure is overstated by up to EUR 192/yr per user.** _(fixed: RC4, PR #38)_
  - **Batch: RC4** -- Wrong consolidation target for held SKU family/variant
  - Branch: Business Standard + security/compliance add-ons vs Business Premium consolidation
  - Code: `scenarios/195-FrankensteinSuite.ps1:136-153`
  - Evidence: Lines 136-138 put both suites in $bizSecAddons; lines 143-148 sum ALL matched add-ons into $totalAlaCartePrice and book the full delta as $bpInvSavings; line 152's text claims BP 'natively includes Intune, Entra ID P1 and Defender for Business' -- true for AAD_PREMIUM/INTUNE_A/MDE_SMB but the arithmetic silently treats the two premium suites as consolidatable too. Verified against M365SkuData.json: line 679 shows M365_DEFENDER_SUITE_BUSINESS = [WIN_DEF_ATP, ATP_ENTERPRISE, THREAT_INTELLIGENCE, AAD_PREMIUM_P2, ATA, ADALLOM_S_STANDALONE, MDE_SMB]; line 682 shows M365_PURVIEW_SUITE_BUSINESS = [INFORMATION_PROTECTION_COMPLIANCE, ADALLOM_S_STANDALONE]; line 720 shows SPB includes none of those beyond MDE_SMB/ATP_ENTERPRISE/AAD_PREMIUM (P1); SPB planCapabilities (line 1170ff) confirm DefenderForIdentity/CloudAppSecurity/AIPPlan2 = false. M365SkuPricing.csv lines 69-70 price both suites, so the overstatement is real money. This also contradicts the file's OWN covered/uncovered principle stated at lines 45-52 and implemented in both FRANKENSTEIN_FRONTLINE branches (lines 77-85, 104-112) -- the inversion branch is the only one that skips the coverage filter.
  - Suggested direction: Apply the same SuiteIncludes covered/uncovered split the FRONTLINE branches use: only add-ons whose components SPB actually covers may enter $totalAlaCartePrice; suites with uncovered components should either be excluded from the sum or named in the text as remaining separate cost (mirroring the line 92/119 wording), and Confidence/Savings adjusted accordingly.

### 6. [CRITICAL] 210-ArchiveWaste -- OVER_LICENSED_ARCHIVE (license-logic)

- [x] **The branch frames the EOA add-on purely as storage and advises removal with High confidence and full-cost savings, but on a Plan 1-tier mailbox the EOA add-on is the license that authorizes In-Place/Litigation Hold -- and 'assigned but no archive provisioned' is exactly the signature of an EOA bought for hold rights, not storage; there is no IsLitigationHold guard and no hold caveat in the text.** _(fixed: RC3, PR #41)_
  - **Batch: RC3** -- Missing litigation/retention-hold guard on removal advice
  - Branch: add-on assigned, mailbox <25 GB, no archive provisioned (non-Plan-2 population)
  - Code: `scenarios/210-ArchiveWaste.ps1:59-73 (text at 70, confidence/savings at 71)`
  - Evidence: Microsoft Learn (Place a mailbox on litigation hold): 'If a mailbox is assigned an Exchange Online Plan 1 license, you must assign that mailbox a separate Exchange Online Archiving license to place it on hold.' EOA service description: the add-on 'adds auto-expanding archiving and In-Place Hold and Litigation Hold.' Holding a mailbox requires no archive provisioning, so the branch's trigger condition (MailboxHasArchive not True/Yes, small mailbox) selects the hold-motivated population disproportionately. The rec text (line 70) mentions only mailbox size vs quota; Confidence='High' and Savings=full add-on cost (line 71) compound the wrong premise. ctx.IsLitigationHold exists (UserContext.psm1:283, from SkuInventory's LkpLitigationHold) and sibling scenarios 010/020/040 already guard on it; this branch never reads it. Contrast: the file's own REDUNDANT_ARCHIVE comment (lines 9-11) reasons carefully about hold-bound mailboxes, so the hold dimension was in scope for this scenario and is simply missing from this branch.
  - Suggested direction: Gate the branch on -not $ctx.IsLitigationHold (mirroring 010/020/040), or demote to Confidence='Review'/Savings=0 with an explicit caveat that the add-on also licenses In-Place/Litigation Hold on Plan 1-tier mailboxes and must be retained if a hold is active. Note LkpLitigationHold is EXO-sourced, so on a -SkipEXO run the guard sees false for everyone -- the caveat sentence should stay in the text regardless.

### 7. [CRITICAL] 260-BizPremiumSecurityWaste -- BIZ_PURVIEW_WASTE (metrics)

- [x] **The BIZ_PURVIEW_WASTE rec asserts hardcoded confirmed-zeros -- '(0 DLP policies, 0 sensitivity labels, 0 retention policies)' -- and books full annual savings at Medium confidence even when compliance data was never collected (-SkipCompliance, failed Connect-IPPSSession, or ComplianceData key absent).** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: Purview Suite add-on, not-deployed branch (full-savings removal rec)
  - Code: `scenarios/260-BizPremiumSecurityWaste.ps1:83-93`
  - Evidence: Line 84 computes $purviewDeployed = ($compData -and $compData.Loaded -and $compData.HasAnyPurviewConfig); the line 86 '-not $purviewDeployed' branch therefore fires identically for 'loaded and genuinely empty' and 'never loaded'. Verified in modules/ComplianceCollection.psm1: every early-return path returns Loaded=$false AND HasAnyPurviewConfig=$false (lines 40, 58), so a -SkipCompliance run makes every SPB+Purview-Suite user receive a factual '0 DLP policies...' claim plus full reclaim savings on unmeasured data. This is exactly the rubric's unmeasured-zero class; the branch should demote to Review/Savings=0 with a verify note when Loaded is false. (Tag never fired in the reference tenant, so no rendered sample exists.)
  - Suggested direction: Split the branch: Loaded=$true and HasAnyPurviewConfig=$false keeps the current text/savings; Loaded=$false (or $compData null) emits Confidence='Review', Savings=0, and text stating Purview configuration could not be measured and must be verified before acting.

## HIGH (87)

### 8. [HIGH] 010-DisabledAccount -- DISABLED_SHARED_MAILBOX (license-logic)

- [x] **The MDO-replacement rec is Tier 1 with carefully netted Savings (AnnualCost - MDO P1 annual), but OutputWriter's Tier-1 override replaces the row's Estimated Savings with FULL AnnualCost, so the customer-visible savings figure contradicts the rec's own prose that a replacement MDO P1 add-on must be purchased.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: disabled shared mailbox with MDO coverage -- replace-with-standalone-MDO-P1 sub-case
  - Code: `scenarios/010-DisabledAccount.ps1:145-157`
  - Evidence: Lines 154-156 set Savings=[math]::Max(0, $userAnnualCost - $mdoP1Annual) and Tier=1. OutputWriter.psm1 lines 102-114 (verified): when any rec has Tier -eq 1 and no NoActRightsizeSave metadata, $userEstimatedSavings = $ctx.AnnualCost -- the netting is silently discarded. The prose surfaces the P1 add-on cost per the both-options rule, but the money column overstates savings by exactly the add-on cost the text says must be spent. This is a replace/right-size action, not a full removal, so Tier 1 is the wrong classification for the file's own savings semantics.
  - Suggested direction: Set Tier=2 on this branch (it is a right-sizing/replacement, exactly like the sibling archive branch at Tier 2), or carry the netted value via metadata the way 050's NoActRightsizeSave path does.

### 9. [HIGH] 010-DisabledAccount -- INACTIVE_HOLD (license-logic)

- [x] **The F-series sub-branch books Savings = full annual cost at Confidence='High' even though its own text states no reclaim path exists on the current SKU (options are: buy MORE licensing to enable conversion, or remove the hold), and it labels the figure 'Annual cost' -- contradicting both the Savings field's meaning and the file's own design note that no-reclaim-today hold cases are demoted to Confidence='Review'.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: litigation hold, non-shared, F-series-only sub-case
  - Code: `scenarios/010-DisabledAccount.ps1:85-91`
  - Evidence: Lines 90-91 ($rec.Savings=$userAnnualCost; $rec.Confidence='High') sit AFTER the if/elseif/else and apply to all three INACTIVE_HOLD texts. For branch (a) that matches the design note ('concrete reclaim path exists TODAY'). But branch (b)'s text (line 86) says 'Inactive Mailbox conversion is not available on the current SKU' and offers upgrade-or-remove-the-hold -- exactly the 'no clean reclaim mechanism exists today' taxonomy case the file's own canonical design note (lines 44-50) says must carry Confidence='Review'. The (a)/(c) texts say 'Annual savings if conversion proceeds'; (b) says 'Annual cost' yet books the same full figure as High-confidence savings.
  - Suggested direction: Split the Savings/Confidence assignment per sub-branch: F-series keeps Savings=$userAnnualCost as a forward-looking figure but demotes to Confidence='Review' per the design note, and its text should say 'Annual savings once a reclaim path is established' rather than 'Annual cost'.

### 10. [HIGH] 020-SharedMailbox -- SHARED_MAILBOX (metrics)

- [x] **The archive branch quotes only the Archiving add-on price (2.60/mo) as the parenthetical for the two-component option 'Exchange Online Plan 1 + Archiving add-on', so the reader parses 2.60/mo as the option's total cost.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: active in-place archive (retain options)
  - Code: `scenarios/020-SharedMailbox.ps1:103-107`
  - Evidence: Line 107 renders '...consider an Exchange Online Plan 2 (EUR 6.90/mo) or Exchange Online Plan 1 + Archiving add-on (EUR 2.60/mo)' -- $eoaPrice is Get-SkuMonthlyPrice 'EXCHANGE_ARCHIVE' alone (M365SkuPricing.csv line 86 = 2.60), but the option requires Plan 1 too (EXCHANGESTANDARD, CSV line 23 = 3.50), so the true combo is 6.10/mo. As written the customer reads option 2 as 62% cheaper than Plan 2 when it is actually ~12% cheaper -- a misleading money comparison in a customer-facing deliverable.
  - Suggested direction: Render the combined figure for the second option, e.g. 'Exchange Online Plan 1 + Archiving add-on (EUR 3.50 + EUR 2.60 = EUR 6.10/mo combined)', keeping Plan 2 directly comparable.

### 11. [HIGH] 020-SharedMailbox -- SHARED_MAILBOX (license-logic)

- [x] **The over-50-GB branch offers a Microsoft 365 Business Basic/Standard/Premium suite as a valid quota fix for a SHARED mailbox, extrapolating the July 2026 100 GB Business user-mailbox quota to shared mailboxes without verification.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: over 50 GB (upgrade targets)
  - Code: `scenarios/020-SharedMailbox.ps1:62-74`
  - Evidence: Lines 66-69 render '...requires Exchange Online Plan 2 (100 GB + auto-expanding archive), an E3/E5 suite, or a Microsoft 365 Business Basic/Standard/Premium suite (100 GB since Microsoft's summer 2026 packaging update)'. Microsoft's shared-mailbox-specific guidance (About shared mailboxes; Exchange Online limits footnotes) ties the shared-mailbox uplift to 100 GB specifically to an Exchange Online Plan 2 license (or E3/E5, i.e. Plan-2-bearing suites); Business suites carry the EXO Plan 1 family. The July 2026 mailboxQuotaOverrideGB change is documented in the repo as a user-mailbox quota change -- whether it also lifts a shared mailbox licensed with a Business SKU is not established, and Learn's current text names only Plan 2/E3/E5. If the extrapolation is wrong, the customer buys a Business seat and the shared mailbox stays capped at 50 GB.
  - Suggested direction: Either verify against Microsoft's announcement that the 100 GB Business quota applies to shared mailboxes licensed with those SKUs, or hedge the Business-suite clause ('may also qualify under the summer 2026 packaging update -- verify shared-mailbox applicability') while keeping Plan 2 and E3/E5 as the confirmed targets.
  - Severity: reviewer said MEDIUM, verifier corrected to HIGH

### 12. [HIGH] 025-NonHumanPremium -- NON_HUMAN_PREMIUM (metrics)

- [x] **The quoted 'Potential savings' is computed from the account's TOTAL monthly cost (all SKUs) minus EXO Plan 2, but the sentence only names the premium suite(s) and says to switch that suite 'instead' -- on an account also holding other paid SKUs (e.g. Teams Rooms Pro, Copilot, Visio) the number over-states what the literally-described action yields.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: priced, savings > 0 branch
  - Code: `scenarios/025-NonHumanPremium.ps1:47-50`
  - Evidence: Line 47 computes ($ctx.MonthlyCost - $exo2Price) * 12 where MonthlyCost spans every assigned SKU, while the line 49 text reads '...is holding a premium user suite ($premiumNames)... consider switching to Exchange Online Plan 2 ... instead. Potential savings: EUR X/yr'. The whole-account semantics is intentional (026-NonHumanAddon defers on the premise that 025's 'whole-account -> EXO P2 downgrade already absorbs the add-on'), but the prose never states that ALL other licenses on the account are assumed removed, so a reader replacing only the named suite realizes less than the quoted figure.
  - Suggested direction: Either state the whole-account assumption in the text ('replacing all licenses on this account with a single Exchange Online Plan 2') or, when SkuList contains SKUs beyond the matched premium suites, base the delta on the premium-suite price only and let 026/160 claim the rest.

### 13. [HIGH] 026-NonHumanAddon -- NON_HUMAN_ADDON (license-logic)

- [x] **The rec asserts Power BI licenses 'require an interactive sign-in to use' and books full annual cost at Confidence=High, but a Pro/PPU license on a non-human account is a Microsoft-documented non-interactive pattern (dataset-owner scheduled refresh in shared-capacity workspaces, embedding 'master user' accounts), so the categorical cannot-use premise is licensing-wrong for exactly this SKU family.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: single base rec -- Power BI Pro / Premium Per User leg of the interactive add-on set
  - Code: `scenarios/026-NonHumanAddon.ps1:54-56,66-67,78-80`
  - Evidence: Lines 54-56 put POWER_BI_PRO/POWER_BI_PREMIUM_PER_USER/PBI_PREMIUM_PER_USER in the same 'can never launch' bucket as Copilot/Visio/Project, and line 78 renders 'that require an interactive sign-in to use. A shared, room, or equipment account cannot launch ... Power BI ...' with Savings=full add-on cost (lines 66-67, 79) and Confidence='High' (line 80). Power BI Service consumption by a service-style account needs no ongoing interactive human session and is invisible to activity reports -- the repo itself treats PBI Service usage as unmeasurable elsewhere (095 demotes POWER_BI_PRO/PPU zero-activity findings to Review for that reason), yet 026 claims High-confidence full reclaim on account type alone with no caveat. A sign-in-enabled shared mailbox (the only shared mailboxes this fires on, per the line 17 guard) is precisely the shape of a legacy service account.
  - Suggested direction: Split the PBI SKUs onto a hedged path: Confidence='Review', Savings=0 (or keep savings but demote confidence) with a sentence like 'Power BI Pro on a non-human account can indicate a service account used for dataset ownership or scheduled refresh -- verify no Power BI Service dependency before reclaiming', while Copilot/Visio/Project keep the High-confidence full-cost path.

### 14. [HIGH] 028-DeviceAccount -- DEVICE_ACCOUNT (metrics)

- [x] **The date labelled 'last sync' is ManagedDeviceOldestSync, which for a multi-device account is the OLDEST device's sync (reads as the fleet's most recent), and for a never-synced device holds the ENROLLMENT date -- so the text asserts a sync that either understates fleet activity or never happened at all.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: deviceFragment, enrolled-devices path (ManagedDeviceCount > 0 with OldestSync present)
  - Code: `scenarios/028-DeviceAccount.ps1:59-63`
  - Evidence: Line 63 renders "$($ctx.ManagedDeviceCount) $deviceWord, last sync $syncDate (${daysSince}d ago)" from OldestSync (lines 59-62). A reader parses 'last sync' as the most recent sync across the account's devices; with 3 devices where one synced yesterday and one 190d ago, the text says 'last sync ... (190d ago)', making an active kiosk fleet look stale. Worse, per the collection contract a never-connected device stores its enrolledDateTime as OldestSync (226-IntuneDeviceStale deliberately renders that case as 'enrolled Xd ago, never connected'), so 028 would print 'last sync <enrollment-date>' for a device that has never synced -- directly contradicting the co-fired 226 wording on the same user.
  - Suggested direction: Either switch the quoted date to NewestSync and label it 'most recent sync', or keep OldestSync but label it honestly ('oldest device sync'); add a distinct 'never connected (enrolled <date>)' phrasing when NeverSyncedCount covers the device(s).

### 15. [HIGH] 028-DeviceAccount -- DEVICE_ACCOUNT (license-logic)

- [x] **The license-up alternative is a fixed 'Entra ID P1 + MDO P1' pair even though the trigger is an OR -- an account in scope of CA policies only (mdoCount=0) is told to buy MDO P1 it demonstrably does not need, and vice versa.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: pathFragment (CA/MDO scope detected: caCount > 0 OR mdoCount > 0)
  - Code: `scenarios/028-DeviceAccount.ps1:77-82`
  - Evidence: Line 77 gates on `$caCount -gt 0 -or $mdoCount -gt 0`, but line 82 always emits 'license up with Entra ID P1 + MDO P1'. The scopeFragment on line 81 is count-precise (e.g. ' -- in scope of 2 CA policies' with no MDO part), so the same sentence names one gap and then prices two licenses as the remedy -- customer-visible over-purchase advice. The mismatch is aggravated by the license class: a pure INTUNE_A_D account carries no Exchange plan/mailbox, so an MDO P1 purchase can rarely be the right remedy here at all (any mdoCount likely arrives via the domain-scope MDO fallback, not a real per-mailbox policy target -- cross-check how preMdo credits mailbox-less UPNs).
  - Suggested direction: Build the alternative-license list from the same parts array as the scope phrase (Entra ID P1 only when caCount>0, MDO P1 only when mdoCount>0), and consider suppressing or hedging the MDO purchase suggestion when the account has no mailbox.

### 16. [HIGH] 030-NeverSignedIn -- AUTOMATION_ACCOUNT (metrics)

- [ ] **Because the pattern check runs before the activity check (if/elseif at lines 48/59), a pattern-matching account WITH measured workload activity books full AnnualCost savings while the text asserts only 'No interactive sign-in on record' and discloses none of the activity.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/030-NeverSignedIn.ps1`
  - Branch: service-account UPN pattern branch
  - Code: `scenarios/030-NeverSignedIn.ps1:45-58 (ordering vs. 59-76)`
  - Evidence: A scanner@/noreply@ account actively sending mail (EmailSend > 0) matches the UPN regex at line 45 and takes the AUTOMATION_ACCOUNT branch; the elseif that would surface the workload summary (lines 59-76, savings=0/Review) is never reached. The rec text (line 54) contains no activity contrast figures, so a consultant reads it as an idle account and sees Savings = full AnnualCost (line 55) at Tier 1 -- but the account may be a live automation dependency whose reclaim breaks a workflow. This also violates the house convention that enriched scenarios embed inline contrast/volume figures. The branch additionally omits the $policyWarning computed at lines 32-42, so CA/MDO scope is not surfaced on the one branch that books full-cost reclaim at Medium confidence.
  - Suggested direction: When the pattern branch fires and any workload counter is nonzero, embed the activity figures in the text (or demote to Review/savings=0 mirroring the elseif branch), and append $policyWarning to the pattern branch's text.

### 17. [HIGH] 030-NeverSignedIn -- NEVER_SIGNED_IN (metrics)

- [x] **The claim 'The sign-in record may have expired from Entra logs' is factually wrong and contradicts this file's own corrected retention model documented 20 lines below it.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: activity-detected-despite-no-sign-in (elseif branch)
  - Code: `scenarios/030-NeverSignedIn.ps1:72 (vs. comment at 92-95)`
  - Evidence: Line 72 asserts log expiry as the explanation for a blank sign-in record with observed activity. The file's own comment block (lines 92-95) states the opposite: 'Entra ID stores signInActivity for as long as the user object exists -- it does NOT age out on any retention clock (that ~180-day framing was wrong and has been removed)'. If signInActivity never expires, the truthful explanations for activity-without-sign-in are non-interactive access (SMTP AUTH, delegate access, app tokens) or mail flow that needs no sign-in (the real sample shows 248 emails RECEIVED, which requires no sign-in at all) -- not expired logs. The rubric explicitly flags a file whose text contradicts its own deference/model comments.
  - Real sample: > No interactive sign-in on record, however activity was detected in D90 (). The sign-in record may have expired from Entra logs. Review account usage. Workload activity (last 90d): 9 emails sent, 248 received; Teams 0; OneDrive 0; SharePoint 0.
  - Suggested direction: Replace the expiry claim with the accurate explanation set: activity may be non-interactive (SMTP AUTH, delegated/app access) or receive-only mail flow, which never produces an interactive sign-in; align wording with the retention model already documented at lines 92-97.

### 18. [HIGH] 040-Dormant -- AUTOMATION_ACCOUNT / DORMANT_ADMIN (license-logic)

- [x] **The litigation-hold guard exists only on the base DORMANT branch and SHARED_MBX_CANDIDATE; the three Tier-1 full-savings sub-tag branches (AUTOMATION_ACCOUNT x2, DORMANT_ADMIN) carry no IsLitigationHold check, and because a fired sub-tag REPLACES the guarded base rec (line 233), a hold-bound enabled dormant admin/service account gets 'reassigning the license' / 'converting to a Workload Identity' advice with full AnnualCost savings and zero hold warning -- directly contradicting the file's own comment (lines 102-104) that the base branch was 'the one path in this scenario that was missing the check'.** _(fixed: RC3, PR #41)_
  - **Batch: RC3** -- Missing litigation/retention-hold guard on removal advice
  - Branch: Tier-1 full-savings sub-tag branches (non-admin automation account, pattern-based automation account, dormant admin)
  - Code: `scenarios/040-Dormant.ps1:97-117,147-177,233`
  - Evidence: Lines 97-117 add the hold note + Confidence demotion to the base rec only; lines 142-152 (admin/non-admin automation), 154-165 (pattern), and 166-177 (dormant admin) book Savings=$ctx.AnnualCost with no IsLitigationHold branch. The file's own comments state removing a license from a hold-bound mailbox triggers the 30-day grace-then-permanent-deletion timer, and line 233 discards $baseRec (with its hold text) whenever $hasSubTag is true. 040 requires IsAccountEnabled (line 18), so 010's disabled-account hold handling cannot catch these users.
  - Suggested direction: Apply the same IsLitigationHold text-suffix + Confidence='Review' treatment (or a savings demotion) to the AUTOMATION_ACCOUNT and DORMANT_ADMIN branches, mirroring the base-branch pattern; update the lines 102-104 comment.

### 19. [HIGH] 040-Dormant -- DORMANT_ADMIN (metrics)

- [x] **The rec text asserts 'has not signed in for N days (interactive or non-interactive)' where N is the INTERACTIVE dormancy count, but the guard only requires -not HasRecentNonInteractive (a recency-threshold check), so an admin whose last non-interactive sign-in is e.g. 33-60 days old still gets a claim of N=237+ days of total sign-in silence -- a factually wrong customer-facing number.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: dormant admin sub-tag
  - Code: `scenarios/040-Dormant.ps1:166,172`
  - Evidence: Line 166 gates on '-not $ctx.HasRecentNonInteractive' only, never comparing $ctx.DaysSinceNonInteractive to $daysSinceSignIn; line 172 interpolates $daysSinceSignIn (interactive-only) into '(interactive or non-interactive)'. The tenant demonstrably has this shape: base DORMANT sample 1 shows 'No interactive sign-in for 138 days ... Last non-interactive sign-in: 2026-06-05 (33 days ago)' and sample 4 shows 280d interactive vs 259d non-interactive -- the same shape on an admin would render a false claim. Real DORMANT_ADMIN sample: 'has not signed in for 237 days (interactive or non-interactive)'.
  - Real sample: > Admin account (Global Administrator) has not signed in for 237 days (interactive or non-interactive). This represents both unused license spend (€72,36/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license.
  - Suggested direction: Either use min(DaysSinceSignIn, DaysSinceNonInteractive) as the quoted figure, or print the last non-interactive sign-in date separately like the base DORMANT branch does (lines 85-87), or gate the '(interactive or non-interactive)' phrasing on DaysSinceNonInteractive >= daysSinceSignIn / no NI record.

### 20. [HIGH] 050-NoActivity -- NO_ACTIVITY (license-logic)

- [x] **The E1 downgrade suggestion carries no mailbox-size, litigation-hold, or archive gate, so a user whose observed state the E1 target cannot cover (mailbox >50 GB, active Litigation Hold, or in-place archive) is still told to 'consider replacing with Office 365 E1' with netted savings booked.** _(fixed: RC3, PR #41)_
  - **Batch: RC3** -- Missing litigation/retention-hold guard on removal advice
  - Branch: standard right-size path (recent sign-in, no Cloud PC) that suggests Office 365 E1
  - Code: `scenarios/050-NoActivity.ps1:154-184 (suggestion text at 176; hold check only at 198)`
  - Evidence: Lines 154-184 net only CA (Entra P1) and MDO add-on costs into the E1 comparison; ctx.IsLitigationHold is consulted only in the ELSE (flat-removal) branch at line 198, and ctx.MailboxSizeMB/HasArchiveMailbox are never checked before the E1 text at line 176. Litigation Hold and >50 GB mailboxes require EXO Plan 2 (E3/E5-class), which E1 (EXO P1, 50 GB) does not provide - the sibling downgrade scenario 080-FrontlinePipeline implements exactly these guards (archive GUARD1, storage gate), showing the repo treats them as mandatory for a downgrade target. An E3 user on hold with a 70 GB mailbox and a sign-in 5 days ago gets a non-viable downgrade with 'Potential savings' attached.
  - Suggested direction: Gate the E1 suggestion on -not ctx.IsLitigationHold, -not ctx.HasArchiveMailbox, and MailboxSizeMB within the E1 quota (via Get-MailboxQuotaGB 'STANDARDPACK'); when a gate trips, fall through to the savings=0 review wording and name the blocker (mirrors 080's RESCUE/BLOCKED pattern).

### 21. [HIGH] 050-NoActivity -- COLD_STORAGE (license-logic)

- [x] **On a litigation-hold user the scenario emits two contradictory texts in the same report row: the base rec's hold warning says removing the license is not safe and the enabled account 'does not qualify for Inactive Mailbox conversion', while the co-fired COLD_STORAGE rec advises 'converting the mailbox to Shared or Inactive ... and removing the license'.** _(fixed: RC3, PR #41)_
  - **Batch: RC3** -- Missing litigation/retention-hold guard on removal advice
  - Branch: cold-storage escalation co-firing with the litigation-hold flat-removal branch
  - Code: `scenarios/050-NoActivity.ps1:217 (contradicts 199)`
  - Evidence: A user with IsLitigationHold, no recent sign-in, and MailboxSizeMB >10 GB takes both the else-branch (holdWarning appended at line 199, added to results at 207) and the unconditional cold-storage block at 211-219 - COLD_STORAGE has no IsLitigationHold guard, and its 'Inactive' option omits its own prerequisites (an active hold plus account deletion, per this file's own hold warning and 010's INACTIVE_HOLD wording). Both texts render side by side in the user's assessment ('All Tags' segments), so the customer reads 'removal is not safe' and 'consider ... removing the license' about the same mailbox.
  - Suggested direction: When ctx.IsLitigationHold, either suppress COLD_STORAGE (the holdWarning already covers the data question) or reword its options to state the prerequisites: Inactive Mailbox requires an active hold and account deletion; license removal alone starts the 30-day deletion timer.

### 22. [HIGH] 060-AdminReview -- ADMIN_REVIEW (license-logic)

- [x] **The admin-safe list contains the literal IDENTITY_THREAT_PROTECTION_FOR_EMS_E3, which exists nowhere else in the repo or SKU data; the real SKU is IDENTITY_THREAT_PROTECTION_FOR_EMS_E5, so holders of that pure security add-on fail the safe-list test and are told they carry a productivity license.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: admin-safe SKU filter (feeds every rec branch)
  - Code: `scenarios/060-AdminReview.ps1:20 (filter applied at :29)`
  - Evidence: Repo-wide the only literal is the `_E5` variant: M365SkuData.json:38 (friendly name 'Microsoft Defender Suite for EMS E5'), :674, :923; M365SkuPricing.csv:44; Helpers.psm1:537,643; scenarios 050:44, 140:94, 190:28, 230:62, 280:47 all use `_FOR_EMS_E5`. The `_E3` string appears ONLY in 060-AdminReview.ps1:20. An admin holding EMS E5 + this add-on therefore passes the `-notin $adminSafeSkus` filter (line 29) and the base rec renders 'Admin account carries Microsoft Defender Suite for EMS E5. Consider whether daily productivity work should run from a separate non-admin account.' -- a security-only add-on presented as productivity shelfware; the premise cannot apply (rubric relevance bug class: identity/security license judged on productivity expectations).
  - Suggested direction: Replace IDENTITY_THREAT_PROTECTION_FOR_EMS_E3 with IDENTITY_THREAT_PROTECTION_FOR_EMS_E5 (no _E3 String ID exists in the repo data; if one is believed real it must be Learn-verified first per the SKU-naming house rule).

### 23. [HIGH] 060-AdminReview -- ADMIN_REVIEW (relevance)

- [x] **Identity/security-only SKUs are missing from the admin-safe list -- ENTRA_SUITE and ENTRA_ID_GOVERNANCE (which lines 38-40 of this same file explicitly classify as PIM/identity licenses) plus the standalone Defender for Endpoint literals WIN_DEF_ATP/MDATP_XPLAT -- so an admin whose only non-safe SKU is one of these fires the 'daily productivity work' rec on a license class with zero productivity apps.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: admin-safe SKU filter vs the file's own $hasPimLicense classification
  - Code: `scenarios/060-AdminReview.ps1:19-29 (contradiction with :38-40; label at :65)`
  - Evidence: Lines 19-27 list ATA/ADALLOM_STANDALONE/ATP_ENTERPRISE/THREAT_INTELLIGENCE but not WIN_DEF_ATP or MDATP_XPLAT (both real user-assignable standalone Defender SKUs per 230-DefenderOverlap's $atomicDefenderAddOns), nor ENTRA_SUITE / ENTRA_ID_GOVERNANCE (real SKUs per M365SkuData.json:1443 addOnBundles and scenarios 200/232). The evaluate block contradicts itself: lines 38-40 treat ENTRA_ID_GOVERNANCE/ENTRA_SUITE as PIM licenses worth retaining, while line 29 counts the same SKUs as 'app-bearing' productivity licenses worth questioning. Rendered failure: an admin holding EMS + Entra Suite gets 'Admin account carries Microsoft Entra Suite. Consider whether daily productivity work should run from a separate non-admin account. PIM activations detected -- retain Entra ID P2.' The >=4-SKU collapse (line 65) additionally labels these '$skuCount paid productivity licenses'.
  - Suggested direction: Add ENTRA_SUITE, ENTRA_ID_GOVERNANCE (and its `_P2` variant if present in tenant data), WIN_DEF_ATP, MDATP_XPLAT to $adminSafeSkus, or derive the safe set from SkuData planCapabilities (identity/security-only) instead of a hand-kept literal list.

### 24. [HIGH] 070-DuplicateDetection -- DUPLICATE (license-logic)

- [ ] **Two SKUs whose suiteIncludes sets are identical (e.g. M365_BUSINESS_STANDARD + O365_BUSINESS_PREMIUM + SMB_BUSINESS_PREMIUM, all mapped to the same 8 component plans) would each be flagged as 'fully covered by' the other, so the rec advises removing BOTH copies of Business Standard and books BOTH annual costs as savings, when only one can be removed.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/070-DuplicateDetection.ps1`
  - Branch: Pass 2 suite-covers-suite when two held partnumbers have identical component sets (mutual coverage)
  - Code: `scenarios/070-DuplicateDetection.ps1:37,46-48,66-81,88-89,98,101`
  - Evidence: The outer parent loop (line 37) never skips a SKU already in $alreadyFlagged, and the inner skip (line 48) only prevents re-flagging the same otherSku. Trace with SkuList=[A,B], identical sets: parent A flags B (line 78), then parent B still runs and flags A -- text becomes 'B (fully covered by A); A (fully covered by B)', self-contradictory, and line 88 sums both prices into Savings. Verified the identical sets exist in the shipped data: M365SkuData.json lines 678, 707, 719 carry byte-identical component arrays for the three Business Standard partnumbers -- a legacy+modern partnumber co-hold during CSP/NCE migration is exactly the population 070 targets. Latent in the reference tenant (0 mutual firings among the 6 DUPLICATE hits), but the prose and money are wrong by construction if it fires.
  - Suggested direction: When a mutual-coverage pair is detected (A covers B and B covers A), flag only one direction (e.g. keep the cheaper/first-held SKU as the survivor) and word it as 'duplicate assignment of the same product family -- remove one of the two', booking only one SKU's cost.

### 25. [HIGH] 080-FrontlinePipeline -- FRONTLINE_RESCUE (license-logic)

- [x] **The CA/Entra-P1 netting assumes the CURRENT suite is the source of the user's Entra P1, but four of the ten premiumSuites (ENTERPRISEPACK, ENTERPRISEPREMIUM, ENTERPRISEPREMIUM_NOPSTNCONF, O365_BUSINESS_PREMIUM) bundle no AAD_PREMIUM -- for those holders the netting understates 'Potential savings' and can produce a false 'would also require compliance add-ons ... negating the cost benefit' BLOCKED claim.** _(fixed: RC4, PR #38)_
  - **Batch: RC4** -- Wrong consolidation target for held SKU family/variant
  - Branch: archive rescue path -- compliance add-on netting (RESCUE text and the negated-savings BLOCKED variant)
  - Code: `scenarios/080-FrontlinePipeline.ps1:70-81 (rendered at :85 and :96; premiumSuites list :26-27)`
  - Evidence: Lines 72-74 add the AAD_PREMIUM price whenever ctx.CaPolicies is non-empty, regardless of which suite is held. Verified in M365SkuData.json suiteIncludes: ENTERPRISEPACK/ENTERPRISEPREMIUM/ENTERPRISEPREMIUM_NOPSTNCONF (lines 667-669) and O365_BUSINESS_PREMIUM (line 707) contain no AAD_PREMIUM, while SPB/SPE_E3/MICROSOFT365_E3 (lines 720-723) do. A downgrade from Office 365 E3/E5 or Business Standard does not strip a P1 entitlement the suite never provided (the user's CA coverage is licensed from elsewhere or is a separate 110-ComplianceGaps matter), so the euro figure in the line 85 text is too low and the line 96 'negating the cost benefit' assertion can be outright false. O365_BUSINESS_PREMIUM also lacks ATP_ENTERPRISE, so the MDO leg (lines 75-77) is misattributed for Business Standard holders too (it is correct for the O365 E3/E5 suites, which carry ATP_ENTERPRISE post-July-2026).
  - Suggested direction: Gate each netting leg on whether the held suite actually bundles the capability (data-driven off SkuData.SuiteIncludes/planCapabilities, the same fix 256-ExoOnlyDowngrade already received) instead of netting unconditionally off ctx.CaPolicies/ctx.MdoCoverageNonBuiltIn.

### 26. [HIGH] 080-FrontlinePipeline -- FRONTLINE_BLOCKED (license-logic)

- [x] **'Reducing device count first would open the path to F3' is wrong advice -- F3 grants zero desktop Office rights, so reducing from N dedicated PCs to 1 still leaves an F3-incompatible user; the file's own standard branch says F3 'will deactivate Office on all PCs/Macs'.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: multi-PC BLOCKED (>1 Office activation)
  - Code: `scenarios/080-FrontlinePipeline.ps1:129 (contradicts :183 and :218)`
  - Evidence: Line 129 implies that fewer dedicated-PC activations make F3 suitable. But the standard branch's own note (line 183) and rec text (line 218) state F3 deactivates Office on ALL PCs/Macs -- i.e. the F3 path opens only by eliminating desktop Office use entirely, not by reducing activation count. A customer could consolidate a user to one PC per this advice and still face a licensing-breaking downgrade (the exact violation 082 exists to flag).
  - Suggested direction: Replace with 'confirming the user no longer needs desktop Office (all activations retired) would open the path to F3'.

### 27. [HIGH] 080-FrontlinePipeline -- FRONTLINE (license-logic)

- [x] **The standard E3/E5-to-F3 rec books gross savings and surfaces no MDO loss even when the user is in MDO policy scope, although every source suite now bundles MDO P1 and M365 F3 does not -- inconsistent with this same file's RESCUE branch, which nets MDO cost off the identical ctx.MdoCoverageNonBuiltIn signal.** _(fixed: RC5, PR #37)_
  - **Batch: RC5** -- Entitlement-aware guard routes covered user to unqualified removal
  - Branch: standard F3/F1 recommendation (final branch, clean web/mobile-only path)
  - Code: `scenarios/080-FrontlinePipeline.ps1:215-224 (note builder :169-206; contrast RESCUE netting :75-80)`
  - Evidence: Verified in M365SkuData.json: SPE_F1 suiteIncludes (line 727) has AAD_PREMIUM but no ATP_ENTERPRISE, while ENTERPRISEPACK/SPE_E3/MICROSOFT365_E3/SPB all carry ATP_ENTERPRISE (July 2026 packaging). So an MDO-covered user downgraded E3->F3 keeps CA (P1 in F3) but loses Defender for Office 365 -- yet the note builder (lines 169-206) mentions only E5 DLP workloads, and the Medium-confidence path books the full price delta as confirmed Savings (line 223). The RESCUE branch (lines 75-80) nets and names this exact MDO add-on cost, so the file applies two different netting standards to the same coverage signal; the standard branch's quoted euro figure is overstated for MDO-covered users and the 'both options' compliance context is missing.
  - Suggested direction: Mirror the RESCUE branch: when ctx.MdoCoverageNonBuiltIn, either net the ATP_ENTERPRISE price into the F3 savings or add a note that MDO P1 coverage would need a separate add-on after the downgrade.

### 28. [HIGH] 080-FrontlinePipeline -- FRONTLINE_BLOCKED (license-logic)

- [x] **The rec tells the customer 'Migrating or removing the archive first would open the path to F3', but this branch only fires when the PRIMARY mailbox is >= 45 GB, which is more than 20x over F3 Exchange Kiosk's 2 GB limit -- removing the archive cannot open any path to F3.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: archive mailbox present AND primary mailbox >= 45000 MB (no-rescue BLOCKED path)
  - Code: `scenarios/080-FrontlinePipeline.ps1:107 (gate at :57, contradicted by own storage guard at :150-153)`
  - Evidence: The rescue gate at line 57 requires MailboxSizeMB null or < 45000; the fall-through BLOCKED branch (lines 104-109) therefore always has a non-null primary mailbox >= 45000 MB. The scenario's own GUARD 4 (lines 150-153) silently disqualifies any user with mailbox > 2048 MB from F3. Yet line 107 blames only the archive and offers archive migration/removal as the remediation that 'would open the path to F3' -- a customer following it would spend effort migrating an archive and still be blocked by a ~45 GB primary mailbox that F3 Kiosk cannot hold.
  - Suggested direction: In the >= 45 GB branch, name the primary mailbox size as the blocking factor (alongside the archive) and drop or rewrite the 'open the path to F3' remediation; the honest framing is that this user is not an F-series candidate on storage grounds.
  - Severity: reviewer said CRITICAL, verifier corrected to HIGH

### 29. [HIGH] 080-FrontlinePipeline -- FRONTLINE_BLOCKED (license-logic)

- [x] **'F3 only provides VDI shared-device rights' is a false licensing claim, stated twice, and it contradicts this file's own GUARD 3 text which says Windows Enterprise is included in F3.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: multi-PC BLOCKED (>1 Office activation) and the standard-rec Windows caveat note
  - Code: `scenarios/080-FrontlinePipeline.ps1:129, :187 (contradicts :142)`
  - Evidence: Microsoft Learn (Windows Commercial Licensing overview) states Windows Enterprise E3 in Microsoft 365 F3 'has all the OS features, and most of the cloud services and use rights, included with regular Windows Enterprise E3' -- the exclusions are SA-benefit items (MDOP, Windows LTSC, Autopatch), not local/dedicated-device rights; F3 subscription activation steps a local Windows Pro device up to Enterprise. In the line 129 context (Office activations) the claim is doubly wrong: F3 includes no desktop Office rights in ANY form (VDI or local) -- the repo's own 082-FrontlineComplianceBreach is built on 'F-series only entitles web/mobile apps'. Line 142 in the same file says F3 includes 'Windows Enterprise, Intune, and Entra ID P1', directly contradicting lines 129/187.
  - Suggested direction: Rewrite both notes: for Office (line 129) say F3 includes no desktop Office apps at all; for Windows (line 187) say F3's Windows Enterprise E3 lacks certain SA benefits (MDOP/LTSC/Autopatch) rather than 'VDI shared-device rights only'. Cross-check the exact exclusion list against docs/Modern-Work-Plan-Comparison-Enterprise.pdf before final wording.

### 30. [HIGH] 090-TeamsUnbundling -- TEAMS_UNBUNDLING (metrics)

- [x] **"Shows 0 Teams activity" is asserted from TeamsTotal (chat + private chat + 1:1 VoIP/video calls + meetings), which structurally excludes PSTN calling -- so on Teams-Phone-bearing suites (SPE_E5, ENTERPRISEPREMIUM, ENTERPRISEPREMIUM_NOPSTNCONF are all in the trigger list) a user whose only Teams usage is PSTN telephony reads a false zero-activity statement and is offered a no-Teams switch that would strip their working phone line.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: savings branch (priced no-Teams target) -- the "shows 0 Teams activity" claim
  - Code: `scenarios/090-TeamsUnbundling.ps1:10,26-34,63-64`
  - Evidence: Verified TeamsTotal composition at modules/UserContext.psm1:189 (TeamsChatMsg + TeamsPrivateMsg + TeamsCalls + TeamsMeetings); the context pack and the repo's own 105-TeamsPhone work establish that Teams activity 'Call Count' is VoIP/video, NOT PSTN, and that PSTN truth lives in the getPstnCalls profile (tenant.PstnCallProfile). 090 never consults PstnCallProfile even when PstnData loaded, and 105/106 run AFTER 090 (Priority 105/106 > 90) so no deference can save it. A desk-phone-style E5 user (PSTN calls daily, no chat/meetings) fires this rec with a factually wrong premise.
  - Real sample: > Holds Microsoft 365 E3 (€37,69/mo) but shows 0 Teams activity in D90. ... Switching to Microsoft 365 E3 (no Teams) (€33,70/mo) is an option.
  - Suggested direction: When 'PstnData' is in tenant.AvailableData and tenant.PstnCallProfile[UPN].Total > 0, either suppress or demote to Review/savings=0 with wording that acknowledges PSTN calling; when PstnData is absent and the held SKU bundles Teams Phone, add a verify-telephony caveat to the text.

### 31. [HIGH] 091-TeamsStandaloneShelfware -- TEAMS_STANDALONE_SHELFWARE (license-logic)

- [ ] **The demotion branch attributes account-wide email/web/OneDrive activity to 'the bundled Exchange Online Kiosk mailbox, Office for the Web, or OneDrive' and asserts 'Full removal would also remove mailbox/web/file access' -- both false for the most common real-world holder of this SKU, the EEA pairing of a no-Teams suite plus standalone Teams.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/091-TeamsStandaloneShelfware.ps1`
  - Branch: bundled-activity else-branch (Tier 2 / Review / savings=0)
  - Code: `scenarios/091-TeamsStandaloneShelfware.ps1:43,50-52`
  - Evidence: The gate at line 43 reads ctx.EmailTotal/ctx.UsesWeb/ctx.ODTotal, which are per-USER metrics from the Graph usage reports (UserContext.psm1:126-141, 174, 200) -- they cannot distinguish which SKU entitles the activity. A user holding e.g. MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS + Microsoft_Teams_EEA_New (the designed EEA combination; the no-Teams suite lacks TEAMS1 so 070-DuplicateDetection's suite-covers deference at line 34 does not fire) gets mailbox/web/file rights from the suite; the Kiosk mailbox plan is not even the provisioned mailbox next to a higher Exchange plan. For that user the rec text falsely warns that reclaiming the unused Teams standalone would strip mailbox/web/file access, and a valid Tier-1 full reclaim is suppressed to savings=0/Review on a wrong premise. Conservative money direction (no wrong savings booked), but the stated consequence is licensing-incorrect.
  - Real sample: > Holds <friendly name> (EUR x.xx/mo) with 0 Teams activity, but the bundled Exchange Online Kiosk mailbox, Office for the Web, or OneDrive shows activity. Full removal would also remove mailbox/web/file access -- review whether Teams is genuinely needed before reclaiming. Annual cost: EUR y.yy (template; tag never fired in reference tenant)
  - Suggested direction: Before firing the caution branch, check whether any OTHER held SKU provides mailbox/web/OneDrive service plans (tenant.SkuData.SuiteIncludes / plan capabilities). If so, the standalone Teams SKU's bundled workloads are redundant coverage and the zero-Teams finding should stay a reclaim candidate with wording that does not claim access loss. Only when the standalone SKU is the user's sole source of those entitlements should the caution fire -- and then phrase the attribution as account-level ('mailbox/web/file activity was measured on this account, and this license is its only source of those entitlements') rather than asserting the bundled Kiosk mailbox itself shows activity.

### 32. [HIGH] 095-Shelfware -- INACTIVE_ADDON (license-logic)

- [x] **The downgrade prose claims Planner Plan 1 'keeps the licensed web app' / that removing Plan 3/5 'loses only the desktop client', but per current Microsoft Learn the Plan 3/5 vs Plan 1 delta includes major WEB capabilities, not just the desktop client.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: Visio/Project no-desktop-activation branch, priced-downgrade path and its two fallbacks (already-holds-target note, unpriced-target mention)
  - Code: `scenarios/095-Shelfware.ps1:105-117, 134, 139, 142`
  - Evidence: Line 134 text: 'downgrade to $(Resolve-SkuFriendlyName $dgTarget) ..., which keeps the licensed web app'; line 139: 'removing this plan loses only the desktop client'; line 142: 'a downgrade to ... (keeps web-based use)'; comment lines 106-111 asserts 'the desktop client is the ONLY licensing delta between ... Project Plan 3/5 and Planner Plan 1 (verified against Microsoft Learn 2026-07-04)'. Verified 2026-07-09 against learn.microsoft.com/project-for-the-web/project-architecture-overview (plans table: Roadmap = Read-Only on Planner Plan 1 vs Available on Plan 3/5; Project Online = 'Team member access' on Plan 1 vs full on Plan 3/5) and the Microsoft Project Online service description (Plan 5-only web features: portfolio analysis and prioritization, demand management/request workflow, resource capacity planning). A PROJECTPREMIUM (Plan 5) holder using Project Web App portfolio features who acts on option (1) loses those capabilities despite the text presenting the downgrade as desktop-only loss; the claim is accurate only for the VISIOCLIENT->VISIOONLINE_PLAN1 pairing. The mapping itself (line 113-117) also offers Plan 5 holders only Plan 1, never the intermediate Plan 3 right-size.
  - Suggested direction: Scope the 'keeps the licensed web app / loses only the desktop client' wording to Visio; for PROJECTPROFESSIONAL/PROJECTPREMIUM say the downgrade keeps premium Planner web plans but drops full Project Online access, Roadmap editing, and (Plan 5) portfolio/demand/resource-capacity management -- verify Project Web App reliance before downgrading; consider Plan 3 as the Plan 5 right-size target.

### 33. [HIGH] 095-Shelfware -- INACTIVE_ADDON (metrics)

- [x] **Web-only add-ons VISIOONLINE_PLAN1 and PROJECTESSENTIALS fall through to the generic 'no app/SharePoint activity detected' text at High confidence and full-cost savings, although their actual workloads (Visio web app, Project Web App task updates) are invisible to the reports this tool collects -- the exact rationale this same file uses to demote Power BI and Visio Plan 2 to Review.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: Generic 'other expensive SKUs' branch, non-Power-BI else path (High confidence, full-cost savings)
  - Code: `scenarios/095-Shelfware.ps1:158-181 (esp. 163-164, 172-174)`
  - Evidence: ExpensiveStandalone (modules/Helpers.psm1:648-663, read during this review) includes VISIOONLINE_PLAN1 (line 650) and PROJECTESSENTIALS (line 653); neither is in $shelfwareProductMap (095 line 41-43) nor the PBI list (line 169), so both hit line 173's 'Add-on license assigned but no app/SharePoint activity detected.' with Confidence='High' and Savings=full annual cost (line 174). The file's own comments concede the blind spot: lines 87-90 ('this codebase does not collect a dedicated Visio/Project activity report that would surface web-only usage') and lines 160-162 (PBI demoted to Review because its Service usage is unmeasured). A user active only in Visio for the web or in Project Web App task updates shows zero UsesDesktop/UsesWeb/UsesMobile/SPTotal (Visio and PWA are not in the M365 Apps usage report; the SharePoint report counts file actions), so the zero the sentence quotes is an unmeasured-zero for these two SKUs, yet the text asserts High confidence with no verify caveat. The comment at 158-159 even names 'Project Online Essentials' as landing here without acknowledging the mismatch, and never mentions VISIOONLINE_PLAN1 at all.
  - Suggested direction: Give VISIOONLINE_PLAN1 and PROJECTESSENTIALS the same treatment as the PBI list: Review confidence plus a named-blind-spot verify sentence (e.g. 'Visio web / Project Web App usage is not captured by the reports this tool collects -- verify before removing'), keeping savings visible per the established Review-with-savings semantics. Cross-check that UsesWeb (UserContext.psm1 / the M365 Apps usage report) indeed excludes Visio web sessions before finalizing wording.

### 34. [HIGH] 100-CopilotAdoption -- COPILOT_WATCHLIST (metrics)

- [x] **WATCHLIST asserts 'zero Copilot activity' as measured fact without consulting the $copilotMeasured guard, so on a run where the beta Copilot report failed to download every workload-active Copilot holder is labeled a non-adopter.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: WATCHLIST (zero Copilot, active workloads)
  - Code: `scenarios/100-CopilotAdoption.ps1:131-145 (guard unused; defined at 106, used only at 123)`
  - Evidence: $copilotMeasured is computed at line 106 with an explicit comment (lines 101-105) that a failed download makes $copilotActive indistinguishable from genuine non-use, but only the RECLAIM branch (line 123) checks it. The else-branch at lines 131-145 fires whenever $copilotActive is false and workloads are active, and its text (line 143) states 'assigned with zero Copilot activity ... Candidate for enablement/training before reclaiming. At-risk spend: ...' -- a genuinely active Copilot user gets publicly named a training candidate on unmeasured data. Savings=0 limits money damage, but the zero is asserted, not verified, violating the pack's unmeasured-zero rule.
  - Real sample: > M365 Copilot (€26,00/mo) assigned with zero Copilot activity, but user is active in M365 workloads (54 Teams meetings, 102 SharePoint actions, 233 OneDrive actions). Candidate for enablement/training before reclaiming. At-risk spend: €26,00/mo (€312,00/yr).
  - Suggested direction: Mirror the RECLAIM demotion: when -not $copilotMeasured, reword to 'Copilot usage could not be measured this run -- verify before treating as a training candidate' and drop the 'zero Copilot activity' assertion.

### 35. [HIGH] 105-TeamsPhone -- TEAMS_PHONE (license-logic)

- [x] **Holders of MCOTEAMS_ESSENTIALS ('Teams Phone with Calling Plan') are told 'no Microsoft Calling Plan detected' even though their SKU bundles the Microsoft 365 Domestic Calling Plan (MCOPSTN1) at service-plan level.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: Teams Phone without calling plan (base rec, lines 41-47)
  - Code: `scenarios/105-TeamsPhone.ps1:42-44 (SKU sets consumed at :12-19)`
  - Evidence: MCOTEAMS_ESSENTIALS is in teamsPhoneSkus (modules/Helpers.psm1:665-667) but its bundled calling plan is invisible to the SKU-level callingPlanSkus check (lines 17-19), so line 42's condition ($hasTeamsPhone -and -not $hasCallingPlan) is true and line 44 emits a factually false premise. Verified on Microsoft Learn licensing-service-plan-reference: MCOTEAMS_ESSENTIALS = 'Teams Phone with Calling Plan', service plans MCOPSTN1 + MCOEV. The repo's own M365SkuData.json:391 names it 'Teams Phone with Calling Plan'. The identical text fired on 22 users in the reference tenant; the pack cannot show how many hold this SKU, but any holder gets a wrong statement.
  - Real sample: > Teams Phone SKU assigned but no Microsoft Calling Plan detected. If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator.
  - Suggested direction: Treat MCOTEAMS_ESSENTIALS as satisfying the calling-plan condition (or exclude it from the no-calling-plan branch), since the plan ships inside the SKU; optionally give it its own wording. Helpers.psm1:665-672 set contents were verified in this review; cross-check only that no other consumer relies on the current split.

### 36. [HIGH] 105-TeamsPhone -- TEAMS_PHONE_RIGHTSIZE (license-logic)

- [x] **Rooms/equipment accounts are told they 'only need' the Shared Devices license (MCOCAP), but Microsoft does not support Shared Devices licensing on Teams Rooms hardware -- the correct room-device target is Teams Rooms Basic/Pro, and the repo's own rulepack says exactly that.** _(fixed: RC4, PR #38)_
  - **Batch: RC4** -- Wrong consolidation target for held SKU family/variant
  - Branch: Non-human MCOEV right-size -- room/equipment sub-population
  - Code: `scenarios/105-TeamsPhone.ps1:24, 32-36`
  - Evidence: Line 24 fires the branch for $ctx.IsRoomOrEquipment; line 35 asserts one target for all non-human types. Microsoft Learn (Teams Phone licensing) assigns 'Microsoft Teams Shared Device' to common-area telephone accounts and 'Teams Rooms Pro' to Teams Rooms accounts; LOA_RulePack_M365.json:2027-2049 states 'Teams Shared Devices licenses are not supported on Teams Rooms devices... assign Teams Rooms Basic/Pro instead', so the tool contradicts its own rulepack for the room case while booking High-confidence savings. The phrasing 'non-human accounts only need... Savings: X' is also directive, violating the advisory-tone house rule ('may be a candidate for...'). Branch fired 0 users in the reference tenant, but the text must still be right when it does fire.
  - Suggested direction: Split the target by account type: shared-mailbox/common-area phone -> Teams Shared Devices; IsRoomOrEquipment -> note Teams Rooms Basic/Pro as the supported room-device path (or at minimum caveat that Shared Devices is not supported on Teams Rooms hardware). Reword to advisory ('may be a candidate for...').

### 37. [HIGH] 105-TeamsPhone -- CALLING_PLAN_SHELFWARE (metrics)

- [x] **On the fallback basis the rec books full annual calling-plan cost at Confidence='High' from '0 Teams calls', a metric the file's own comment concedes is VoIP/video 1:1 participation and NOT a PSTN measure -- a PSTN-only caller renders as shelfware.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: TeamsCalls fallback basis (PstnData unavailable)
  - Code: `scenarios/105-TeamsPhone.ps1:74-75 vs 62-65, savings/confidence at 91-92`
  - Evidence: Lines 62-65 state: 'ctx.TeamsCalls is the Teams activity report's 1:1 Call Count (VoIP/video participation), NOT a PSTN metric, so the two genuinely diverge'. Yet lines 74-75 use TeamsCalls==0 as $noPstnCalls and lines 91-92 emit the same High-confidence, full-savings rec on that basis. A desk-phone user who places only calling-plan PSTN calls (which per the project's Learn-verified semantics are not in the 1:1 Call Count) shows 0 Teams calls and has the plan's full annual cost claimed as savings. House pattern for an unavailable authoritative source is demote to Review/savings=0 with a verify note (100-Copilot CopilotData, 095 activations); this fallback is the live path on every tenant that has not re-consented CallRecords.Read.All. The rendered text honestly says 'Teams calls', but the sentence still implies the calling plan is unused, which the quoted number cannot establish. 0 firings in the reference tenant.
  - Suggested direction: On the fallback basis demote to Confidence='Review' (optionally Savings=0) and append a verify note ('PSTN call log not collected -- confirm calling-plan usage before acting'), keeping High confidence for the PSTN-basis path only.

### 38. [HIGH] 106-PstnCallingPlanRightsize -- PSTN_RIGHTSIZE (metrics)

- [x] **On a -ReportPeriod D180 run the text claims '0 international in D180' while the underlying getPstnCalls query is hard-capped at 90 days, overstating the observation window in the anti-conservative direction (a user whose international call was 4 months ago reads as confirmed domestic-only for 180 days).**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: both rec branches — the 'in $reportPeriod' window claim inside $callCtx
  - Code: `scenarios/106-PstnCallingPlanRightsize.ps1:77,79`
  - Evidence: Line 77 takes $tenant.ReportPeriod verbatim; line 79 renders 'and 0 international in $reportPeriod'. M365-LOA-v08.ps1 line 52 permits ValidateSet('D7','D30','D90','D180'), and PstnCollection.psm1's Get-PstnCallWindow explicitly caps any longer request at the getPstnCalls 90-day API maximum (verified on Learn: 'fromDateTime and toDateTime values cannot be more than a date range of 90 days'). So the D180 activity window and the 90-day PSTN window diverge, and the sentence attributes the PSTN zero to the longer window. Default D90 runs are accurate; the hedge 'review whether this user needs to place international calls, even occasionally' softens but does not correct the quoted window.
  - Suggested direction: Render the actual PSTN window: cap the displayed period at 90 days (e.g. 'in the last 90 days (PSTN log maximum)') when ReportPeriod exceeds D90, or thread Get-PstnCallWindow's Days value through TenantContext for the text.

### 39. [HIGH] 106-PstnCallingPlanRightsize -- PSTN_RIGHTSIZE (metrics)

- [x] **The text asserts the user 'placed N domestic PSTN call(s)' but the count includes calls the user RECEIVED: ConvertTo-PstnUserProfile buckets every non-bot getPstnCalls row (user_in, user_out, conf_*, fmc_*) into Domestic/International without filtering by callType, so 'placed' misstates the metric.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: both rec branches (priced downgrade and unpriced GCC Review) via the shared $callCtx string
  - Code: `scenarios/106-PstnCallingPlanRightsize.ps1:79,89,94`
  - Evidence: Line 79 builds $callCtx = "$domesticCount domestic PSTN call(s) and 0 international in $reportPeriod" from $profile.Domestic; lines 89/94 render it as 'but placed $callCtx'. Microsoft Learn (Teams PSTN usage report / callLogRow) confirms getPstnCalls returns inbound rows (user_in = 'the user received an inbound PSTN call'), and PstnCollection.psm1's ConvertTo-PstnUserProfile only skips null-UPN bot rows. A customer cross-checking the TAC PSTN report would see fewer outbound calls than the rec claims. Secondary (conservative, not customer-visible): an inbound international call sets International>0 and suppresses the finding at line 64 even though receiving international calls consumes no plan minutes — a silent false negative.
  - Real sample: > Template render (tag never fired in reference tenant): 'User holds Microsoft Teams Domestic and International Calling Plan (EUR20.80/mo) but placed 12 domestic PSTN call(s) and 0 international in D90. ...' — where the 12 may include received calls.
  - Suggested direction: Reword to direction-neutral phrasing ('12 domestic PSTN call(s) recorded (inbound and outbound)') or have ConvertTo-PstnUserProfile track outbound-only counts (user_out*) for the 'placed' claim.

### 40. [HIGH] 110-ComplianceGaps -- CA_MDO_COMBINED / MDO_COMPLIANCE (metrics)

- [x] **The customer-visible policy count ('covered by N Defender for Office 365 policies ... MDO P1 is required') counts every entry of ctx.MdoPolicyCoverage including 'BuiltInProtection', Microsoft's free built-in preset that applies to all mailboxes and creates no MDO P1 licensing requirement -- inflating the metric that justifies the compliance charge.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: licensed-user MDO gap branches -- the $mdoCount figure quoted in both rec texts
  - Code: `scenarios/110-ComplianceGaps.ps1:96, 112 (vs. the filter at 133-135)`
  - Evidence: Lines 96 and 112 count with only a truthiness filter (`Where-Object { $_ }`), while the same file's B1 unlicensed rewrite (lines 133-135) explicitly filters `$_ -ne 'BuiltInProtection'` -- an internal contradiction proving the author knows the token can appear. Verified cross-file: ExoCollection.psm1:246 adds 'BuiltInProtection' as a per-mailbox coverage source, and M365-LOA-v08.ps1:431 joins ALL sources into the Coverage string that becomes ctx.MdoPolicyCoverage. The gap itself is real (gate at line 87 requires MdoCoverageNonBuiltIn), but a mailbox with 2 real policies + built-in renders 'covered by 3 Defender for Office 365 policies but has no MDO P1 entitlement'. DomainScope:<domain> fallback tokens are also counted as 'policies' though they are domain-level inferences. Fired 0 users in the reference tenant, so no live sample; defect is in the branch text itself.
  - Suggested direction: Apply the same BuiltInProtection exclusion used at line 134 to the mdoCount computations at lines 96 and 112 (and consider describing DomainScope:* entries as domain-level coverage rather than a counted 'policy').

### 41. [HIGH] 110-ComplianceGaps -- CA_COMPLIANCE / MDO_COMPLIANCE / CA_MDO_COMBINED (B1 unlicensed rewrite) (wording)

- [x] **The rewrite's justification 'Because the account carries no licenses to enforce policies on' is functionally false (CA is enforced at every sign-in and MDO filters the mailbox's mail flow regardless of the user's license state -- the gap is contractual, not enforcement), and 'the realistic remediation is to exclude it from the policy scope' drops the house advisory framing and presents removal of a security control's coverage as the settled decision.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: unlicensed-user text rewrite for the three CA/MDO tags
  - Code: `scenarios/110-ComplianceGaps.ps1:140`
  - Evidence: Line 140: a reader can parse the sentence as 'these policies are not in effect on this account', which is wrong for both CA (an unlicensed member/service account still signs in and is challenged/blocked by CA) and MDO (Safe Links/Safe Attachments/Anti-Phish act on mail flow to the mailbox). Every licensed-branch text in this file uses 'Review whether X or Y is the appropriate action'; this branch alone asserts 'the realistic remediation is...', violating the advisory-tone rule, and excluding an active unlicensed account from CA scope is a potential security regression presented without a hedge. Fired 0 users in the reference tenant (all three CA/MDO tags at 0), so no live sample.
  - Suggested direction: Keep the economics point but fix the premise and tone, e.g.: 'Account is unlicensed but is in scope of <X>. The policies still apply to the account technically; however, purchasing Entra ID P1 / MDO P1 for a license-less account is rarely realistic -- review whether excluding it from policy scope or licensing it is the appropriate action.'

### 42. [HIGH] 116-CloudLicensingHealth -- TRIAL_LICENSE (metrics)

- [x] **On a SKU with mixed trial + paid subscriptions the rec asserts to EVERY holder that their license 'is on a trial subscription' and quotes a countdown that can belong to the paid subscription, not the trial.** _(scenario retired: RC2, PR #42 -- the per-user trial claim is structurally unverifiable, since Graph does not attribute individual seat assignments to specific subscriptions; the correct, verifiable signal already exists at the subscription level via SkuInventory's Cloud Licensing lifecycle map. 116-CloudLicensingHealth.ps1 and its OutputWriter.psm1 'Trial License' CSV-column twin were both removed rather than reworked.)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: base rec -- IsTrial/NextLifecycle read from tenant CloudLicensingData (per-SKU aggregate)
  - Code: `scenarios/116-CloudLicensingHealth.ps1:21,27-31,36-37`
  - Evidence: Line 21 keys the finding on $skuData.IsTrial and lines 27-31 compute daysLeft from $skuData.NextLifecycle. Both come from SkuInventory's Cloud Licensing aggregate, which (per modules/SkuInventory.psm1:379-407) sets IsTrial sticky-true when ANY subscription under any allotment of the SKU carries a 'trial' tag -- with NO active-state filter in this path (line 384), unlike Add-SubscriptionToLifecycleMap:23 which deliberately guards 'a lapsed trial next to a live paid sub must not flag the SKU' -- and NextLifecycle is last-wins within an allotment / MIN across allotments regardless of trial-vs-paid. Graph does not attribute seats to subscriptions, so on a tenant holding e.g. 25 trial + 500 paid seats of one SKU, all ~525 holders are told their license is a trial, and the '(N days remaining)' figure may be the paid sub's renewal date (or a lapsed trial's past date, yielding a false '(expired N days ago)' on a fully-paid healthy SKU). The prose presents both the trial premise and the number as per-user fact.
  - Suggested direction: Verify in SkuInventory.psm1 whether the Cloud Licensing aggregate can distinguish trial-only SKUs from mixed trial+paid SKUs (e.g. also record whether any non-trial active sub exists, and carry the trial sub's own nextLifecycleDate separately). In the mixed case the prose should hedge -- 'this SKU has an active trial subscription alongside paid coverage; review which pool this seat is drawn from' -- and should not quote a countdown that may not be the trial's. Also consider mirroring the lapsed-trial active-state guard from Add-SubscriptionToLifecycleMap.

### 43. [HIGH] 120-ExoRightSizing -- EXO_RIGHTSIZE (metrics)

- [x] **The litigation-hold and auto-expanding-archive guards read EXO-only lookups that are silently empty when EXO was not connected, so in a -SkipEXO run a hold-bound Plan 2 mailbox can receive a Medium-confidence, savings-bearing downgrade rec with no 'hold state unmeasured' hedge -- an unmeasured-zero asserted as fact.** _(fixed: RC2, PR #42 -- twin gap also fixed in 190-Arbitrage/255-E3ToE1Downgrade/130-LegacyServiceAccount/050-NoActivity)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: main downgrade rec when EXO collection was skipped or failed (-SkipEXO run)
  - Code: `scenarios/120-ExoRightSizing.ps1:8, 58, 67-73, 96-97`
  - Evidence: Line 58 gates on -not $ctx.IsLitigationHold and -not $ctx.AutoExpandingArchive, and line 71 asserts ', no archive mailbox' as measured fact. IsLitigationHold/AutoExpandingArchive are populated from LkpLitigationHold/LkpAutoExpandingArchive, which SkuInventory.psm1 only fills inside 'if ($exoConnected)' (observed at SkuInventory.psm1:650-669; UserContext.psm1:283-285 default them to false/absent). The scenario's DependsOn is ActivityData only (line 8) and the file never checks $tenant.ExoConnected, so it fully evaluates on Graph-report data alone; Litigation/In-Place Hold requires Plan 2, so recommending Plan 1 to a hold-bound mailbox is a compliance regression the text never warns about. Contrast: the data-absent fallback (line 104) does say 'Review size and hold requirements', but the data-present path -- the one that books money -- has no equivalent hedge when hold data specifically is the missing piece.
  - Suggested direction: When $tenant.ExoConnected is false, demote to Confidence='Review'/Savings=0 and replace ', no archive mailbox' with a note that hold and archive state could not be verified (EXO data not collected), instead of asserting the guards passed.

### 44. [HIGH] 125-GuestReview -- GUEST_REVIEW (relevance)

- [x] **The full-removal branch keeps Confidence='High' and full-AnnualCost savings even when its own context note states the guest 'shows recent M365 workload activity', and it never names the held SKU or the active workloads - so the reader cannot verify that the Teams/SharePoint guest-access premise actually covers what the guest is doing.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/125-GuestReview.ps1`
  - Branch: no-dependency full-removal branch, guest with recent activity
  - Code: `scenarios/125-GuestReview.ps1:60,120-127`
  - Evidence: Line 60 adds the activity note; lines 120-127 fire High/full-cost regardless, with no demotion or workload breakdown. Real sample 2 shows exactly this tension: an active guest at EUR104.40/yr flagged High-confidence removal. Per M365SkuPricing.csv, EUR8.70/mo matches STANDARDPACK (O365 E1) but also MCOEV (Teams Phone) and Microsoft_Teams_Premium - for the latter two, 'B2B guests can access shared Teams and SharePoint resources' does not address the entitlement being removed. House convention (activity context in rec text) embeds per-workload volumes elsewhere; here the note is a bare boolean.
  - Real sample: > External/guest user holding a paid license (€104,40/yr). Note: this guest shows recent M365 workload activity. B2B guests can access shared Teams and SharePoint resources via their home tenant license. No mailbox, Conditional Access, or Defender for Office 365 dependencies detected. The license may be a candidate for removal. ...
  - Suggested direction: When HasAnyActivity is true, demote to Confidence='Review' (or at minimum embed which workloads are active and name the held SKU) so the removal claim is proportionate to the evidence quoted.

### 45. [HIGH] 130-LegacyServiceAccount -- LEGACY_SERVICE (wording)

- [x] **The claim 'legacy protocols do not support MFA or other modern authentication controls' is factually wrong since 2020 and, in a 2026 audit, is contradicted by the very usage being reported -- making the follow-on 'block legacy authentication via Conditional Access' advice a likely no-op for this account.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: base rec -- security note sentence
  - Code: `scenarios/130-LegacyServiceAccount.ps1:71`
  - Evidence: Exchange Online has supported OAuth 2.0 for POP, IMAP, and SMTP AUTH since 2020 (verified on Microsoft Learn: 'Deprecation of Basic authentication in Exchange Online' -- 'In 2020, we released OAuth 2.0 support for POP, IMAP, and SMTP AUTH'), and Basic auth for POP/IMAP was permanently disabled for all tenants by Oct 2022/early 2023. So any POP3/IMAP4 usage observed in the report window today is necessarily a modern-auth (OAuth) client; blocking 'legacy authentication' via CA targets basic auth and would not touch it. The sentence conflates legacy PROTOCOLS with legacy AUTHENTICATION and asserts a capability gap Microsoft's own docs refute -- a consultant deliverable stating this to a security-aware customer is a credibility risk.
  - Suggested direction: Reword to separate protocol from auth method, e.g.: 'legacy protocols are historically paired with basic authentication; since basic auth is retired in Exchange Online, verify this client authenticates via OAuth -- Microsoft recommends blocking legacy authentication via Conditional Access as a safeguard.' Drop the blanket 'do not support MFA' claim.

### 46. [HIGH] 130-LegacyServiceAccount -- LEGACY_SERVICE (license-logic)

- [x] **Exchange Plan 1 (50 GB, no archive/litigation-hold rights) and Exchange Kiosk (2 GB) are presented as 'may be a better fit' with no check or caveat on mailbox size, archive, or hold status, so the recommended targets may not cover the user's observed usage.** _(fixed: RC3, PR #41)_
  - **Batch: RC3** -- Missing litigation/retention-hold guard on removal advice
  - Branch: base rec -- Exchange Plan 1 / Exchange Kiosk downgrade-target clause
  - Code: `scenarios/130-LegacyServiceAccount.ps1:45-48,71`
  - Evidence: The Evaluate block gates only on IsLicensed/IsAdmin/EmailTotal/EmailApp/AnnualCost (lines 9-16); it never reads ctx.MailboxSizeMB, ctx.HasArchiveMailbox, or ctx.IsLitigationHold (all exist on UserContext, modules/Classes.psm1:124-128), and the rendered text carries no capacity or hold qualifier. A 60 GB or hold-bound mailbox on E3 cannot move to EXO Plan 1, and the Kiosk alternative's 2 GB ceiling is unmentioned even though sibling 205-ExchangeKiosk gates the same target on <2 GB and sibling 120-ExoRightSizing gates its P1 target on no archive/hold. The rubric requires downgrade targets to cover observed usage (mailbox size vs target quota, archive rights).
  - Suggested direction: Gate or caveat: skip/demote to Review when MailboxSizeMB approaches 50 GB or IsLitigationHold/HasArchiveMailbox is true; only offer the Kiosk alternative when mailbox <2 GB (mirroring 205); otherwise add an explicit 'verify mailbox size and hold status fit the target plan' sentence.

### 47. [HIGH] 135-ForwardingMailbox -- FORWARDING_MAILBOX (license-logic)

- [x] **When the forward target is internal, the rendered rec first states the Mail Contact conversion 'does not apply', then unconditionally appends compWarning/holdWarning sentences that warn about the consequences of 'Converting to a Mail Contact' -- a self-contradiction inside one customer-facing text.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/135-ForwardingMailbox.ps1`
  - Branch: internal-forward variant of both branches (compliance + litigation-hold notes appended)
  - Code: `scenarios/135-ForwardingMailbox.ps1:42,56,68,75,83`
  - Evidence: Line 68 sets the internal action clause to 'the free Mail Contact conversion does not apply -- review whether this mailbox is still needed rather than treating it as a direct reclaim.' But lines 75 and 83 append $compWarning ('Converting to a Mail Contact would remove it from policy scope -- verify this is acceptable.', line 42) and $holdWarning ('converting to a Mail Contact removes the mailbox/license entirely; doing so before the hold is lifted... permanently deleted.', line 56) regardless of $isExternalFwd. An internal-forward mailbox on litigation hold renders 'the conversion does not apply' followed by a paragraph about what happens if you do that conversion.
  - Suggested direction: Gate the wording of $compWarning/$holdWarning on $isExternalFwd: for internal targets phrase the caveats around 'removing the mailbox/license' generically (which is what the review would decide) instead of the Mail Contact conversion the same rec just ruled out.

### 48. [HIGH] 135-ForwardingMailbox -- FORWARDING_MAILBOX (license-logic)

- [x] **The low-email branch books the user's FULL AnnualCost (entire license stack, including suite workloads like Teams/OneDrive/SharePoint) as reclaimable on an email-only signal, with no check or mention of non-email workload activity or sign-in recency -- an actively-working suite user with a forward-only mailbox gets 'convert to a free Mail Contact' at Medium confidence with their whole E3 cost in the savings column.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: low-email forward-only branch, external target (Savings = full AnnualCost)
  - Code: `scenarios/135-ForwardingMailbox.ps1:66,80-86`
  - Evidence: Branch 2 (lines 80-86) gates only on EmailIntensity=='Low' and -not DeliverAndForward; unlike branch 1 it has no dormancy/sign-in condition. Line 66 sets $reclaimSavings = $ctx.AnnualCost for any external target, and line 84 books it at Confidence 'Medium'. The rec text ('Mailbox forwards all mail... with low exchange activity (N emails). Converting to a free Mail Contact is an option. Annual cost: EUR X') never acknowledges that the annual cost quoted covers workloads the email signal cannot see. A Mail Contact conversion removes the mailbox/license entirely (the file's own line 56 says so), which would strip Teams/OneDrive from a user who may be actively using them.
  - Suggested direction: For the non-dormant branch, either gate full-cost reclaim on absence of other workload activity (ctx Teams/OneDrive/SharePoint counters), or demote suite holders with non-email activity to Review/Savings=0 with text noting the license also carries active non-email workloads. Cross-check that ctx.AnnualCost is indeed the user's total license cost across all held SKUs.

### 49. [HIGH] 140-SecurityGap -- DEFENDER_REVIEW (license-logic)

- [ ] **The stack sum and 'Defender add-on stack: A + B = EUR X/yr ... Consolidating saves EUR D/yr' prose can include an add-on that is already redundant with the user's own base (ATP_ENTERPRISE next to M365 E3, since MDO P1 ships in the E3 family per July 2026 packaging) and already claimed by 070-DuplicateDetection -- there is no Test-SkuClaimedByPrior guard on stack members, so the same add-on euros can be double-booked and the customer gets contradictory advice ('this SKU is a duplicate, drop it free' vs 'consolidate this SKU into a paid suite').**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/140-SecurityGap.ps1`
  - Branch: arbitrage rec -- E3 leg, stack cost sum and stack listing
  - Code: `scenarios/140-SecurityGap.ps1:104, 178-185, 195-208 (comment 85-93)`
  - Evidence: Line 104 gates only on ownsCoveringSuite and priorResults SUITE_INVERSION; the per-add-on loop at 178-185 sums every priced member of $userAddOns into $stackAnnual with no claimed-SKU check. The file's own comment block (lines 85-93) acknowledges exactly this double-claim bug class for 230-DefenderOverlap ('firing the arbitrage here on top would double-claim the same add-on euros') yet the guard implemented covers only suite ownership, not prior per-SKU claims. CLAUDE.md records that 230 needed a 070-deference for ATP_ENTERPRISE-next-to-E3 after PR #24 flipped MDO P1 into E3 suiteIncludes; 140's arbitrage reads the same SKU list. Never fired in the reference tenant, so no rendered sample -- text-branch risk only.
  - Suggested direction: Exclude from $userAddOns any SKU already claimed by a prior DUPLICATE/DUPLICATE_REVIEW (Test-SkuClaimedByPrior) and/or any add-on whose capability the user's own base suite now includes (MDO P1 in E3 family); re-check the >=2 gate on the filtered set before pricing the stack.

### 50. [HIGH] 140-SecurityGap -- SECURITY_GAP (license-logic)

- [x] **Option (2) 'add standalone Defender for Business' is presented as a parallel alternative to option (1) for a gap the text defines as 'no endpoint OR email threat protection', but Defender for Business is endpoint-only -- a customer choosing option (2) still has the email half of the stated gap wide open, and the email-side add-on (standalone Defender for Office 365 Plan 1) is never mentioned.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: base rec -- Business Basic/Standard user with no Defender capability
  - Code: `scenarios/140-SecurityGap.ps1:42`
  - Evidence: Rendered sample (203 real firings) reads '...includes no endpoint or email threat protection. Options: (1) upgrade to Microsoft 365 Business Premium... or (2) add standalone Defender for Business.' Microsoft Learn (defender-business/mdb-overview, mdb-faq) confirms Defender for Business is 'an endpoint security solution... protection from ransomware, malware, phishing, and other threats on devices', and lists 'Defender for Office 365 Plan 1 to protect your organization's email' as a Business Premium capability BEYOND Defender for Business. Nothing in the text warns that option (2) remediates only the endpoint side.
  - Real sample: > Microsoft 365 Business Standard includes no endpoint or email threat protection. Options: (1) upgrade to Microsoft 365 Business Premium (adds Defender for Business, MDO P1, Intune, Entra ID P1), or (2) add standalone Defender for Business. Note: the Microsoft Defender Suite for Business Premium add-on ... requires Business Premium as the base license, so option (1) is the prerequisite for that upgrade path.
  - Suggested direction: State that option (2) covers endpoint only, and add standalone Defender for Office 365 P1 as the email-side option (or a combined '(2) add Defender for Business for endpoint plus MDO P1 for email' framing) so both halves of the opened gap have a remediation path.

### 51. [HIGH] 145-BusinessDowngrade -- BIZ_DOWNGRADE (license-logic)

- [x] **The scenario enrolls the EEA no-Teams Business Standard variants but always names with-Teams 'Business Basic' (O365_BUSINESS_ESSENTIALS) as the downgrade target, which is the wrong product family for a no-Teams holder and distorts the quoted savings delta.** _(fixed: RC4, PR #38)_
  - **Batch: RC4** -- Wrong consolidation target for held SKU family/variant
  - Branch: EEA / no-Teams Business Standard holder sub-case (latent — 0 fired in reference tenant)
  - Code: `scenarios/145-BusinessDowngrade.ps1:36-40,51`
  - Evidence: BusinessStandardSkus includes 'Microsoft_365_Business_Standard_EEA_(no_Teams)', 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' and 'Office_365_w/o_Teams_Bundle_Business_Standard' (verified in modules/Helpers.psm1:711-715). For such a holder, line 36 prices the no-Teams Standard SKU while lines 38/51 hardcode the Teams-included Business Basic as target — the rendered text would recommend a downgrade that re-adds bundled Teams the EEA tenant deliberately unbundled (and which new EEA subscriptions generally cannot purchase post-unbundling; the correct target is Business Basic EEA (no Teams)), and the €/mo savings mixes a Teams-excluded price against a Teams-included one. When the mismatch drives the delta <= 0, line 40 silently suppresses a real right-sizing opportunity instead of naming the correct no-Teams target.
  - Suggested direction: When the matched Standard SKU is a no-Teams variant, target the Business Basic no-Teams counterpart (if priced in M365SkuPricing.csv) and name it in the text; otherwise demote to Review/savings=0 with a note that the no-Teams Basic price could not be resolved.

### 52. [HIGH] 145-BusinessDowngrade -- BIZ_DOWNGRADE (metrics)

- [x] **The flagship claim 'uses only web/mobile apps (no desktop)' is over-broad: ctx.UsesDesktop only reflects Outlook/Word/Excel/PowerPoint/OneNote, so a user who lives in the Teams DESKTOP client is still told they use 'no desktop' apps.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: main downgrade rec (web/mobile-only path)
  - Code: `scenarios/145-BusinessDowngrade.ps1:35,51`
  - Evidence: The gate at line 35 tests only $ctx.UsesDesktop, which Build-UserContext derives exclusively from the appNames set @('Outlook','Word','Excel','PowerPoint','OneNote') (verified in modules/UserContext.psm1:127-140); Teams desktop usage is tracked in a separate ctx.TeamsUsesDesktop field (UserContext.psm1:246-258) that this scenario never reads. The evidence pack shows exactly this contradictable population: 4 of 5 real samples are heavy Teams users (3589 / 2885 / 5846 Teams actions) being told '(no desktop)'. The downgrade ADVICE remains licensing-correct (Business Basic covers the Teams desktop client), but the sentence is factually deniable by the customer ('I use Teams desktop every day'), undermining report credibility. Suggested wording: 'no desktop Office app usage (Outlook/Word/Excel/PowerPoint/OneNote)'.
  - Real sample: > Has Microsoft 365 Business Standard (€12,10/mo) but uses only web/mobile apps (no desktop). Activity: 3589 Teams actions, 235 OneDrive actions. A downgrade to Business Basic (€6,03/mo) may be worth considering. Savings: €6,07/mo (€72,84/yr).
  - Suggested direction: Reword line 51 to scope the claim to Office desktop apps (the five apps actually measured), e.g. 'but shows no desktop Office app usage (web/mobile only)'; optionally mention Teams desktop is unaffected by the downgrade since ctx.TeamsUsesDesktop is already available.

### 53. [HIGH] 150-CloudPcUtilization -- CPC_LOW_USAGE (metrics)

- [x] **The sentence 'the user is active in other M365 services' is asserted from sign-in recency, not workload activity, and can render with an empty supporting parenthetical while the tool's own counters show zero activity everywhere.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: zero connected hours / absent-from-report on a non-dormant user (the 'else' of the dormancy test)
  - Code: `scenarios/150-CloudPcUtilization.ps1:93-96,113-116,134-137`
  - Evidence: Lines 113-116 and 134-137 reach the 'active in other M365 services$cpcWlNote' text purely because the user is NOT dormant and HAS a sign-in on record (line 109/130 condition). $cpcWlNote (line 96) is empty when EmailTotal, TeamsTotal and ODTotal are all 0 (lines 93-95) -- e.g. a recently-signed-in user with no measured workload activity, exactly the population 050-NoActivity exists for. The rendered text then claims M365 service activity that the audit's own data contradicts, with no evidence quoted. This is the same bug class as the context pack's 'zero workload activity is the EXPECTED state' example: a factual claim the quoted data does not support.
  - Suggested direction: Gate the 'active in other M365 services' phrasing on $cpcWlParts.Count -gt 0; when the parts list is empty, say something truthful instead, e.g. 'the account has recent sign-in activity but no measured Exchange/Teams/OneDrive activity in the report window', and consider demoting that sub-case toward the dormant-style wording.

### 54. [HIGH] 150-CloudPcUtilization -- CPC_LOW_USAGE (license-logic)

- [x] **A hedged 'downsizing or reclaiming may be worth exploring' rec on a Cloud PC with REAL measured usage books the FULL annual SKU cost as Savings, overstating the deliverable's money figure when the presented primary option (downsize to a smaller CPC size) would only yield a delta.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: measured 1-9.9 connected hours ('elseif ($cpcHours -lt 10)')
  - Code: `scenarios/150-CloudPcUtilization.ps1:118-124`
  - Evidence: Lines 118-124: $rec.Savings = $cpcAnnualCost (full cost of all held CPC SKUs) at Confidence 'Medium', while the text offers 'Downsizing or reclaiming may be worth exploring' -- i.e. the branch itself concedes removal is not the established outcome (the user demonstrably connected). The context pack's savings semantics say Tier 2 = right-sizing delta and a hedged branch should carry Savings=0/Review; here the customer-facing savings column claims 100% reclaim on a license with verified usage. Contrast: the 0-hours branches (lines 106-117) booking full cost is defensible (verified-zero usage); this branch is not.
  - Suggested direction: Either book a conservative downsize delta (price difference to the smallest priced CPC size, mirroring 095's Visio downgrade-delta pattern) or set Savings=0/Confidence='Review' and keep the both-options prose; do not book full removal cost on measured-usage evidence.

### 55. [HIGH] 150-CloudPcUtilization -- CPC_DORMANT (metrics)

- [x] **'0/only X connected hours in the last 90 days' hardcodes a 90-day window that (a) does not follow the run's -ReportPeriod and (b) may not match the actual window of the Cloud PC usage source, and it can render self-contradictory prose next to 'last Cloud PC connection N days ago' when N < 90.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: all measured-hours branches (also CPC_NEVER_SIGNED_IN and both CPC_LOW_USAGE texts)
  - Code: `scenarios/150-CloudPcUtilization.ps1:81-83,112,115,122`
  - Evidence: Lines 112, 115, 122 embed the literal 'in the last 90 days' while the orchestrator accepts -ReportPeriod D7/D30/D180 and the Intune/Graph Cloud PC utilization reporting is commonly a shorter fixed window than 90 days -- if the collection window differs, the quoted zero is asserted over a period that was never measured. Additionally, $cpcActivityStr (lines 81-83) can append 'last Cloud PC connection 45 days ago' to the same sentence claiming '0 connected hours in the last 90 days' whenever the hours lookup and the days-since-sign-in lookup come from sources with different windows -- a reader-visible internal contradiction (the recency guard only suppresses <14 days).
  - Suggested direction: Derive the window text from the actual collection window (or $tenant.ReportPeriod) instead of a literal, and suppress/reword the hours claim when CpcDaysSinceSignIn falls inside the stated window with 0 measured hours.
  - Severity: reviewer said MEDIUM, verifier corrected to HIGH

### 56. [HIGH] 155-UnlicensedData -- UNLICENSED_DATA (license-logic)

- [x] **The static base text always quotes the mailbox 30-day deletion rule and offers 'convert to a Shared Mailbox' as a remedy even when the only orphaned data is OneDrive, where that option preserves nothing - and all 4 real firings in the reference tenant are exactly this OneDrive-only case.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: base rec, OneDrive-only firing case (hasOrphanedOD true, hasOrphanedMail false)
  - Code: `scenarios/155-UnlicensedData.ps1:47-50`
  - Evidence: Lines 47-50 build $dataDetails conditionally but the sentence body is one fixed string covering both data types and all three options. Every real sample starts 'OneDrive: N MB present...' (no mailbox data), yet tells the customer 'Mailbox data is permanently deleted 30 days after license removal' and lists 'convert to a Shared Mailbox' among the remedies. Shared-mailbox conversion retains Exchange mail/calendar only (learn.microsoft.com/microsoft-365/admin/email/convert-user-mailbox-to-shared-mailbox: 'all of the existing email and calendar information is retained') - it does not touch OneDrive. The OneDrive-appropriate remedies (grant another user access / transfer files, enable Microsoft 365 Archive billing, back up) are not offered as options; Archive billing is mentioned only as background. A customer with the 114 GB OneDrive-only orphan who follows the shared-mailbox option preserves none of the data at risk.
  - Real sample: > OneDrive: 117194.3 MB present on an unlicensed account. Mailbox data is permanently deleted 30 days after license removal; unlicensed OneDrive data becomes read-only after 60 days and is archived after 93 days, then enters deletion unless Microsoft 365 Archive billing is enabled. Options: back up the data, convert to a Shared Mailbox, or re-license.
  - Suggested direction: Branch the sentence on hasOrphanedMail/hasOrphanedOD: quote only the applicable lifecycle, and give the OneDrive case its own options list (transfer/grant access to another user, back up, enable Microsoft 365 Archive billing, or re-license); keep shared-mailbox conversion only when mailbox data exists.

### 57. [HIGH] 155-UnlicensedData -- INACTIVE_MAILBOX_FREE (license-logic)

- [x] **The text asserts as fact that the unlicensed-but-held mailbox 'is also no longer eDiscovery-searchable once the license was removed', but Microsoft's Content Search reference states the opposite for exactly this branch's firing condition (hold placed before license removal).** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: litigation-hold branch, eDiscovery-searchability clause
  - Code: `scenarios/155-UnlicensedData.ps1:33 (comment lines 26-31 encode the same claim)`
  - Evidence: Line 33: '(the mailbox is also no longer eDiscovery-searchable once the license was removed)'. Learn's eDiscovery Content Search feature reference (learn.microsoft.com/purview/ediscovery-content-search-reference, 'Searching disconnected or de-licensed mailboxes') says: 'If you need to preserve the data in a disconnected mailbox so that it's searchable, you must place a hold on the mailbox before removing the license. This preserves the data and keeps the disconnected mailbox searchable until the hold is removed.' This branch only fires when ctx.IsLitigationHold is true, i.e. the hold IS in place - the searchable case. Additionally, Exchange Online refuses to disable a mailbox on litigation hold when the license is removed (learn.microsoft.com/troubleshoot/exchange/user-and-shared-mailboxes/litigation-hold-mailbox-not-turn-into-inactive - the mailbox stays connected in an error state), so the 'no longer searchable' framing overstates the risk. Tag never fired in the reference tenant, so this is latent, but it is a flat customer-facing factual claim contradicted by the most on-point Learn doc.
  - Suggested direction: Soften to what Microsoft documents: the state is an unsupported/error condition and search behavior is not guaranteed; do not assert searchability is already lost. Keep the two remediation paths.

### 58. [HIGH] 160-RoomEquipment -- ROOM_EQUIPMENT (license-logic)

- [x] **Branch text tells the customer rooms 'typically only need a Teams Rooms license' and steers toward swapping in a Rooms license, contradicting the file's own (correct) branch-1 statement that booking-only resource mailboxes need NO license at all, and never surfaces plain removal as an option.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: licensed resource account holding non-room SKU(s) with NO room-permitted SKU (fallback review branch)
  - Code: `scenarios/160-RoomEquipment.ps1:74-78 (contradicts :13)`
  - Evidence: Line 76 renders: '...Room/Equipment mailboxes typically only need a Teams Rooms license -- consider whether a Teams Rooms license would be a better fit.' Line 13 (same file) correctly states: 'Booking-only resource mailboxes require no license; a Teams Rooms Basic/Pro license is needed only when a Teams Rooms device signs in with this account.' For a booking-only room holding e.g. standalone EXO P1 or E1, the right outcome is usually removing the paid license with NO replacement; as written, the advice can lead a customer to BUY a Teams Rooms license for a room with no Teams device. Also violates the both-options rule: the cheaper compliance-safe path (remove entirely, license only if a device signs in) exists in this branch's context but is absent. Secondary nit on the same line: 'holds a paid license' is asserted without any price check (detection is deliberately unpriced per lines 33-34).
  - Suggested direction: Mirror branch 1's own wording: state that booking-only resource mailboxes need no license and a Teams Rooms Basic/Pro license applies only when a Teams Rooms device signs in; present both removal-without-replacement and Rooms-license-swap as options, and name the actual SKU(s) held (branch 2 already does).

### 59. [HIGH] 170-StorageWarnings -- MAILBOX_STORAGE (license-logic)

- [x] **The branch recommends 'Adding Exchange Online Archiving' without checking whether the user already holds the archive entitlement: Microsoft 365 Business Premium -- which lands in this branch's 100 GB variant -- already INCLUDES Exchange Online Archiving, so the text tells an SPB user to buy an add-on they own; users with an archive already provisioned (ctx.HasArchiveMailbox) get the same redundant advice.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: EXO Plan 1 / Business 100 GB ceiling branch (both text variants)
  - Code: `scenarios/170-StorageWarnings.ps1:19-36 (text at 33 and 35)`
  - Evidence: Verified on Microsoft Learn (Exchange Online Archiving service description): EOA is an add-on for EXO Plan 1 / Kiosk / Business Basic / Business Standard / O365 E1 / F3, but 'the following plans already include archiving and don't require Exchange Online Archiving as an add-on: Exchange Online Plan 2, Microsoft 365 Business Premium, Microsoft 365 E3/E5, Office 365 E3/E5...'. SPB carries the EXO Plan 1 tier token (EXCHANGESTANDARD) plus the 100 GB Business quota override, so an SPB user at >=90% hits the line 33 text 'Adding Exchange Online Archiving or upgrading to an Exchange Plan 2-bearing suite may be worth considering.' The scenario also never consults ctx.HasArchiveMailbox (the field 080-FrontlinePipeline uses for exactly this), so even a Business Basic/Standard user who already purchased EOA is told to add it. In a license-optimization report, advising purchase of an already-held entitlement is a credibility defect -- it is the same redundancy class 210-ArchiveWaste exists to flag.
  - Suggested direction: Gate the EOA half of the sentence: when the held SKU already bundles archiving (SPB, or any EXCHANGEENTERPRISE-adjacent case) or ctx.HasArchiveMailbox is true, reword to 'enabling the included archive and moving older data may be worth considering' (mirroring the Plan 2 branch); keep the 'Adding Exchange Online Archiving' wording only where EOA is genuinely purchasable and absent.

### 60. [HIGH] 170-StorageWarnings -- ONEDRIVE_STORAGE (metrics)

- [x] **pctUsed is computed against a hardcoded 1 TB (1048576 MB) but the sentence labels the number '% of the tenant's configured OneDrive limit' -- in any tenant that actually raised the limit (the exact possibility the same sentence acknowledges), the printed percentage is false relative to its own label.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: OneDrive 1 TB ceiling branch
  - Code: `scenarios/170-StorageWarnings.ps1:78,99`
  - Evidence: Line 78 divides ODStorageMB by 1048576; line 99 renders '(${pctUsed}% of the tenant's configured OneDrive limit, default 1 TB, may be raised up to 5 TB for qualifying tenants)'. A 950 GB user in a tenant configured at 5 TB would read '93% of the tenant's configured OneDrive limit' when true consumption of the configured limit is ~19%. The branch's own comment (lines 67-74) concedes the configured ceiling is unknowable from the collected data, so the label asserts precisely what the code admits it cannot know. Mitigations: the trailing 'If the tenant's actual configured limit is at or near this default...' hedge, and the branch never fired in the reference tenant -- but the parenthetical still binds the number to the wrong denominator.
  - Suggested direction: Label the number as what it is: '% of the 1 TB default limit' and keep the raised-limit possibility as the separate caveat it already has.

### 61. [HIGH] 175-PowerBIReview -- PBI_OVERLAP (license-logic)

- [x] **The hedge 'Microsoft permits PPU + Pro to coexist intentionally via the PPU add-on billing model -- verify before removing' is inapplicable to the population this branch fires on: the add-on billing model uses a distinct SKU (PBI_PREMIUM_PER_USER_ADDON) that the detection deliberately excludes, so a user matching Path 3 demonstrably holds the FULL PPU SKU, which has no Pro prerequisite and cannot be the add-on arrangement.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: Path 3 (full PPU + standalone Pro overlap); same note also in Path 2
  - Code: `scenarios/175-PowerBIReview.ps1:26, 64, 90`
  - Evidence: $ppuLiterals (line 26) contains only POWER_BI_PREMIUM_PER_USER and PBI_PREMIUM_PER_USER_ADDON's full-SKU sibling PBI_PREMIUM_PER_USER -- the add-on SKU is listed separately in M365SkuData.json:481 as its own product ('Power BI Premium Per User Add-On'). If the coexistence were the deliberate add-on model, the SkuList would carry the ADDON partnumber and this branch would not fire. The caveat therefore invites the consultant to leave a genuinely redundant, double-paid Pro in place on grounds the SKU evidence already rules out. The comment (lines 59-63, 87-89) claims 'we cannot tell from SKU partnumbers alone' -- for the full-PPU-vs-addon distinction, the partnumbers DO tell.
  - Suggested direction: Replace the add-on-billing hedge with an accurate caution (e.g. confirm the assignment source -- group-based licensing -- before removal, and mention that Pro + the cheaper PPU Add-On is the sanctioned way to keep both). If the SKU-evidence argument survives the channel-provisioning cross-check, the savings hedge can be simplified rather than weakened.

### 62. [HIGH] 180-E5VoiceShelfware -- E5_VOICE (license-logic)

- [x] **The context sentence 'Other Teams activity: N meetings... -- voice specifically is unused.' asserts as fact something the data cannot show, and presents the strongest counter-evidence (active meeting organizing) as reassurance for removing a meetings feature.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: voiceCtx sub-branch: TeamsMeetings>0 or TeamsChatMsg>0 context sentence
  - Code: `scenarios/180-E5VoiceShelfware.ps1:46-49`
  - Evidence: Lines 46-49 build ' Other Teams activity: X meetings, Y chat messages -- voice specifically is unused.' from TeamsMeetings/TeamsChatMsg. 'Voice specifically is unused' is doubly wrong: (a) the only evidence is 0 one-to-one VoIP calls, which says nothing about Audio Conferencing dial-in usage in those very meetings; (b) 'voice' (Phone System/MCOEV) is RETAINED by the target SKU - what the swap removes is meeting dial-in conferencing, so a user with N meetings is exactly the profile most likely to be consuming the entitlement being dropped. A customer acting on this sentence could strip dial-in numbers from an active meeting organizer.
  - Suggested direction: Reword to what is actually measured, e.g. '... -- no one-to-one Teams calls were recorded; dial-in conferencing usage in these meetings cannot be confirmed from activity reports and should be verified before switching.' Never use meeting counts as evidence the conferencing entitlement is idle.

### 63. [HIGH] 180-E5VoiceShelfware -- E5_VOICE (metrics)

- [x] **The rec's premise '0 Teams calls, therefore the without-Audio-Conferencing variant may fit' is built on a metric (Teams 1:1 VoIP/video call count) that does not measure the capability the downgrade removes (Audio Conferencing dial-in for meetings).**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: base rec - the single TeamsCalls==0 gate that admits every finding
  - Code: `scenarios/180-E5VoiceShelfware.ps1:32,55`
  - Evidence: Line 32 gates on ctx.TeamsCalls (Teams activity '1:1 Call Count' = VoIP/video, NOT PSTN, per repo-verified field semantics), and line 55 renders 'but 0 Teams calls in the last 90 days... The No-PSTN variant... may be worth considering.' Verified on Microsoft Learn (licensing-service-plan-reference): SPE_E5_NOPSTNCONF and ENTERPRISEPREMIUM_NOPSTNCONF both still include MCOEV (Microsoft 365 Phone System); the only voice plan absent vs full E5 is MCOMEETADV (Audio Conferencing). 1:1 Teams calls never use Audio Conferencing (they work on any Teams license), so zero 1:1 calls neither confirms the removed entitlement is unused (false positive: a heavy meeting organizer with dial-in participants shows 0 calls and gets flagged) nor does calls>0 mean it is used (false negative: a VoIP caller who never uses dial-in is suppressed at line 32 despite the swap being safe).
  - Suggested direction: Gate on (or at least mention) an Audio-Conferencing usage signal - meetings organized with dial-in, which sibling 250-AudioConfShelfware already keys on - or demote this branch to Confidence='Review' with a 'verify dial-in conferencing usage before switching' note instead of booking Medium-confidence savings off an orthogonal counter.

### 64. [HIGH] 185-BundleConsolidation -- BUNDLE (license-logic)

- [x] **The rec text labels a no-Teams O365 E3 holder's stack as plain 'O365 E3' and proposes consolidating to with-Teams 'M365 E3' (priced as SPE_E3) -- a target an EEA customer on the unbundled lineup generally cannot purchase net-new since Teams was unbundled, and which silently changes their Teams position.** _(fixed: RC4, PR #38)_
  - **Batch: RC4** -- Wrong consolidation target for held SKU family/variant
  - Branch: E3 trio branch when the held O365 component is the EEA no-Teams SKU O365_w/o_Teams_Bundle_E3 (the only no-Teams variant with a pricing row, per the file's own comment)
  - Code: `scenarios/185-BundleConsolidation.ps1:36,46-58 (text at 56)`
  - Evidence: Line 36 adds 'O365_w/o_Teams_Bundle_E3' to $o365E3Skus precisely so EEA no-Teams tenants match (comment lines 26-28), and lines 29-35 confirm this is the one no-Teams variant that IS priced, so the branch genuinely fires for it. The rendered template (line 56) then reads 'O365 E3 + EMS E3 + Windows E3 = EUR X/mo. M365 E3 is EUR Y/mo -- consolidating to the unified bundle is an option.' For this sub-population the held SKU excludes Teams, the named target (SPE_E3) includes Teams, and the like-for-like consolidation target is Microsoft 365 E3 EEA (no Teams). Money direction is conservative (with-Teams bundle price is higher, understating/suppressing delta), so no inflated savings ship -- but the named advice is not executable as written for the exact population the SKU list was added to cover.
  - Suggested direction: When the matched O365 component is a no-Teams variant, price and name the M365 E3 EEA (no Teams) bundle as the consolidation target (add its pricing row if missing); keep SPE_E3 for the classic ENTERPRISEPACK path. At minimum the text should name the held SKU accurately ('O365 E3 (no Teams)') and the target as the no-Teams M365 bundle.

### 65. [HIGH] 190-Arbitrage -- E3_TO_E1 (license-logic)

- [x] **The E3-to-E1 downgrade rec never surfaces or nets the Defender for Office 365 P1 coverage that Office 365 E3 now bundles (July 2026 packaging) and E1 lacks, so in-MDO-scope users get an unqualified downgrade rec with overstated savings.** _(fixed: RC5, PR #37)_
  - **Batch: RC5** -- Entitlement-aware guard routes covered user to unqualified removal
  - Branch: O365 E3 to E1 downgrade branch
  - Code: `scenarios/190-Arbitrage.ps1:69-77`
  - Evidence: Verified in M365SkuData.json: ENTERPRISEPACK suiteIncludes contains ATP_ENTERPRISE (line 667) while STANDARDPACK does not (line 731). The branch (lines 69-77) checks archive, desktop usage, mailbox size and admin status but never reads ctx.MdoPolicyCoverage and the rendered text (all 5 real samples, e.g. 'Mailbox (11225 MB) is under E1's 50 GB limit. A downgrade to Office 365 E1 ... may be worth considering.') mentions only the mailbox. The context pack requires stripped MDO coverage to be surfaced/netted, and sibling 080-FrontlinePipeline already nets CA/MDO add-on cost for the same downgrade motion. Fired on 10 real users.
  - Real sample: > Holds Office 365 E3 (€26,22/mo) but uses web/mobile apps only (no desktop activations). Mailbox (11225 MB) is under E1's 50 GB limit. A downgrade to Office 365 E1 (€8,70/mo) may be worth considering. Potential savings: €17,52/mo (€210,24/yr).
  - Suggested direction: When ctx.MdoPolicyCoverage indicates the user is in MDO scope, either net the ATP_ENTERPRISE add-on cost out of the quoted savings (as 080 does) or append a note that E1 drops the Defender for Office 365 P1 coverage E3 now includes and an add-on would be needed.

### 66. [HIGH] 190-Arbitrage -- E3_TO_E1 (metrics)

- [x] **The rendered text asserts '(no desktop activations)' as fact, but the gate is ctx.UsesDesktop from the M365 Apps USAGE report (90-day usage booleans), not the activations report -- a user with desktop Office installed and activated but idle in the window is told, wrongly, that no activations exist.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: O365 E3 to E1 downgrade branch
  - Code: `scenarios/190-Arbitrage.ps1:69,77`
  - Evidence: Line 69 gates on '-not $ctx.UsesDesktop'; I verified modules/UserContext.psm1 lines 121-140: UsesDesktop is set from the M365 Apps usage report's per-app '(Windows)/(Mac)' usage flags, not from the Office activations report (which is a separate ActivationsData-gated source this scenario does not declare in DependsOn, line 7). The claim is printed verbatim on all 10 fired users. A customer spot-checking the activations report against this sentence can find activations that the report claims do not exist.
  - Real sample: > Holds Office 365 E3 (€26,22/mo) but uses web/mobile apps only (no desktop activations). Mailbox (29981.1 MB) is under E1's 50 GB limit. A downgrade to Office 365 E1 (€8,70/mo) may be worth considering. Potential savings: €17,52/mo (€210,24/yr).
  - Suggested direction: Reword to 'no desktop app usage detected in the last N days' (activity-report semantics), matching what the gate actually measures; only claim activation facts in ActivationsData-gated scenarios.

### 67. [HIGH] 190-Arbitrage -- E3_TO_E1 (license-logic)

- [x] **The branch guards active archive but not Litigation Hold: downgrading a hold-bound E3 mailbox to E1 drops Exchange Online Plan 2 (and E1 carries no EXCHANGE_ARCHIVE), which is what entitles Litigation/In-Place Hold -- the advice would break a legal hold.** _(fixed: RC3, PR #41; twin fix also applied to 255-E3ToE1Downgrade, same gap)_
  - **Batch: RC3** -- Missing litigation/retention-hold guard on removal advice
  - Branch: O365 E3 to E1 downgrade branch
  - Code: `scenarios/190-Arbitrage.ps1:65-70`
  - Evidence: Line 69 checks only $ctx.ArchiveStatus -ne 'Active'; ctx.IsLitigationHold (already used as a hard guard by 010/020/040 under the house rule that license changes on hold-bound mailboxes risk data loss) is never consulted, and the text never mentions hold status. A user on litigation hold with no active archive and web/mobile-only usage passes every gate. Verified in M365SkuData.json line 731 that STANDARDPACK includes neither EXCHANGEENTERPRISE nor EXCHANGE_ARCHIVE; Litigation Hold requires EXO Plan 2 or the Exchange Online Archiving add-on per Microsoft's Exchange Online service description.
  - Suggested direction: Add '-and -not $ctx.IsLitigationHold' to the gate (or demote to Review/savings=0 with a hold warning); confirm whether sibling 255-E3ToE1Downgrade shares the same gap since it guards only ArchiveStatus at its line 25.

### 68. [HIGH] 190-Arbitrage -- E3_TO_BP (license-logic)

- [x] **The E3_TO_BP text claims Business Premium 'offers the same apps with better endpoint security at a lower price', which contradicts this same file's own APPS_ARBITRAGE caveat: BP carries Apps for Business (O365_BUSINESS), which the line-124 text says lacks Shared Computer Activation and advanced Excel/virtualization features.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: M365 E3 to Business Premium branch
  - Code: `scenarios/190-Arbitrage.ps1:102 (contradicted by :124)`
  - Evidence: Line 102 asserts 'the same apps'; verified in M365SkuData.json lines 720-721 that SPE_E3 includes OFFICESUBSCRIPTION (Apps for Enterprise) while SPB includes O365_BUSINESS (Apps for Business). Line 124 of THIS file warns for the identical app swap: 'Apps for Business lacks Shared Computer Activation and a few advanced Excel/virtualization features -- verify no RDS/VDI/shared-computer deployment depends on this before downgrading' -- yet the E3-to-BP move, which performs the same swap, presents it as strictly better/cheaper. The one-sided framing also omits SharePoint Plan 2 -> Plan 1 and the Intune P2/Remote Help/Advanced Analytics components SPE_E3 gained in July 2026 that SPB lacks. Tag never fired in the reference tenant, but the text is live.
  - Suggested direction: Replace 'the same apps' with 'the same core desktop applications' plus the identical SCA/RDS caveat used in the APPS_ARBITRAGE branch, and name the enterprise capabilities dropped (SharePoint Plan 2, Windows Enterprise, Intune P2 components) so the reader can weigh the trade.

### 69. [HIGH] 200-EntraP2Downgrade -- ENTRA_P2_DOWNGRADE (metrics)

- [x] **The rec text asserts 'is not an admin (no PIM) and not in scope for Risk-Based CA' as measured fact, but all three underlying signals soft-fail to empty lookups with no availability gate, so on a run where the roleManagement or CA-policy fetch failed every standalone-P2 holder would receive a downgrade rec built on unmeasured zeros.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: base rec (only branch) - premise sentence asserting absence of PIM and Risk-Based CA scope
  - Code: `scenarios/200-EntraP2Downgrade.ps1:36-38,59`
  - Evidence: Scenario has DependsOn=@() (line 5) and gates only on ctx.IsAdmin / ctx.PimEligibleRoles / ctx.PimActiveRoles / ctx.RiskPolicies being empty (lines 36-38); EntraCollection.psm1 lines 102-106 show a failed PIM schedule-instance fetch is caught, logged WARN ('PIM not available'), and leaves the eligible/active lookups empty, and the Get-EntraData return contract carries no PimLoaded/CaLoaded flag (only ManagedDevicesLoaded) - empty-because-failed is indistinguishable from genuinely-no-PIM. This is exactly the P2 justification the finding claims to have ruled out. The rubric requires such branches to demote to Review/savings=0 with a verify note rather than assert confirmed-absence.
  - Suggested direction: Introduce a loaded-flag (or AvailableData-style token) for PIM/CA collection and, when absent, either skip the scenario or demote to Confidence='Review'/Savings=0 with wording like 'PIM and Risk-Based CA scope could not be verified on this run -- confirm before downgrading'.

### 70. [HIGH] 205-ExchangeKiosk -- EXO_KIOSK (license-logic)

- [x] **The note 'Exchange Kiosk lacks Entra P1 ... and MDO P1 ... -- add to retain coverage' misattributes a pre-existing licensing gap to the downgrade: standalone Exchange Online Plan 1 (EXCHANGESTANDARD) bundles no Entra P1 or MDO P1 either, so the Plan 1 -> Kiosk move neither creates nor worsens the CA/MDO licensing need.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: CA/MDO compliance note appended to the base rec
  - Code: `scenarios/205-ExchangeKiosk.ps1:65-82 (note text at :81, rendered into :87)`
  - Evidence: Lines 65-82 build the note purely from ctx.CaPolicies / ctx.MdoCoverageNonBuiltIn (policy SCOPE, not entitlement). Two failure modes: (a) a user whose only mailbox SKU is EXCHANGESTANDARD is told the KIOSK lacks P1/MDO 'to retain coverage', implying Plan 1 currently licenses that coverage and the downgrade strips it -- it does not, the gap exists today and is 110-ComplianceGaps' finding; a reader may reject a perfectly safe downgrade on this false premise. (b) A real combo like EMS E3 + EXO P1 (EMS supplies Entra P1, EXO P1 the mailbox) still has ctx.CaPolicies non-empty, so the note tells the customer to 'add' Entra P1 they already hold -- the branch never checks whether another held SKU bundles P1/MDO before pricing the add-on. This pattern was correct in 080-FrontlinePipeline (downgrading FROM a premium suite genuinely strips P1/MDO) but does not transfer to a standalone-Exchange source SKU.
  - Suggested direction: Reword to a neutral pre-existing-gap statement (e.g. 'user is in scope of N CA policies / M Defender policies -- neither Plan 1 nor Kiosk includes the required Entra P1 / MDO P1; the downgrade does not change this') and, before pricing the add-on, skip the note when the user's EffectiveSkuSet already carries an EntraP1/MdoP1-bearing SKU (planCapabilities in M365SkuData.json). Cross-check: confirm $preCA/$preMdo in the orchestrator populate ctx.CaPolicies/MdoCoverageNonBuiltIn regardless of held entitlement (CLAUDE.md says they do).

### 71. [HIGH] 205-ExchangeKiosk -- EXO_KIOSK (metrics)

- [x] **The client-usage claims rest on the email APP usage report, which is NOT covered by the ActivityData token this scenario gates on -- if that one report fails to download, ctx.EmailApp/EmailClientsStr are empty, every client gate passes vacuously, and the rec asserts 'uses OWA only ... no Outlook desktop client observed in the report period' on unmeasured data while booking real savings at Medium confidence.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: base rec -- client-usage claims ('uses OWA only', 'no Outlook desktop client observed')
  - Code: `scenarios/205-ExchangeKiosk.ps1:5,45-51,87`
  - Evidence: DependsOn = @('ActivityData') (line 5), but Helpers.psm1:1010 defines the ActivityData core set as emailActivity/teamsActivity/oneDriveActivity/sharePointActivity only -- the emailAppUsage report is a separate download with no token of its own. UserContext.psm1:227-241 leaves UsesOutlookDesktop=$false and EmailClientsStr='' when the EmailApp lookup row is absent, so lines 45-51 (desktop / mobile-regex / IMAP4 gates) all pass and line 87 renders a confirmed-sounding zero. This is exactly the unmeasured-zero class the engine's token gating exists to prevent (Helpers.psm1's own docstring at :987 even names EXO_KIOSK as a protected scenario, but only for email ACTIVITY, not email APP usage).
  - Suggested direction: Either add an EmailApp-report availability signal (ReportLoadStatus key from GraphCollection) and demote to Confidence='Review'/Savings=0 with a 'client usage could not be measured -- verify before downgrading' note when absent, or require a positive client observation (see next finding) so an all-empty EmailApp row cannot fire the rec. Cross-check the exact ReportLoadStatus key name for the email app usage report and whether a failed download yields an absent lookup row vs empty fields.

### 72. [HIGH] 215-WindowsLicenseWaste -- WINDOWS_WASTE (license-logic)

- [x] **When a Cloud PC dependency is detected the rec demotes to Confidence='Review' but keeps FULL annual cost in Savings, violating the house rule that a hedged/unverifiable branch carries Savings=0 + Review -- and for the actively-used-CPC case the license is near-certainly the required Windows 365 Enterprise prerequisite, so the booked savings are for a removal that is probably invalid.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: cpcDependencyRisk=true path (Cloud PC actively used, or CPC SKU with unverifiable usage data)
  - Code: `scenarios/215-WindowsLicenseWaste.ps1:24-26,67,70`
  - Evidence: Line 67 books $rec.Savings = $winCost (full annual); line 70 only flips Confidence to 'Review' without zeroing Savings. The comment at lines 24-26 documents this as deliberate ('savings are preserved (not silently dropped)'), but it contradicts the pattern this codebase applies everywhere else (080 Frontline demotes to Review/savings=0 on unknown activations; 100 COPILOT_RECLAIM demotes to Review/Savings=0 on unmeasured Copilot data) and the context-pack savings semantics. A user with a recent CPC connection or non-zero CPC hours needs this exact license class to run Windows 365 Enterprise -- full-cost savings on that row inflate the customer-visible optimization total.
  - Real sample: > (tag never fired in reference tenant -- branch reviewed as live text)
  - Suggested direction: Zero the Savings when $cpcActivelyUsed (license almost certainly required); for $cpcUnverifiedGap either zero it or keep it only with an explicit 'unconfirmed' qualifier in the text. Whether Review-confidence savings actually flow into the headline totals should be confirmed before final severity.

### 73. [HIGH] 215-WindowsLicenseWaste -- WINDOWS_WASTE (relevance)

- [x] **Three of the four matched SKUs are VDA licenses whose designed purpose is Windows virtual-desktop access FROM non-Windows endpoints, so 'zero Windows activations + Mac/mobile activations' is the EXPECTED profile of a correctly-used VDA seat, yet the branch issues a Medium-confidence full-cost removal candidate and its verify note points only at cloud VDI.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: base rec when the matched SKU is a VDA-channel SKU (WIN10_VDA_E3, WIN10_VDA_E5, E3_VDA_only)
  - Code: `scenarios/215-WindowsLicenseWaste.ps1:12,16-27,60-71`
  - Evidence: The file's own comment (lines 16-26) states the mechanism: Office inside a VDI session runs under Shared Computer Activation and never shows as a Windows platform activation -- but the guard built from that comment only checks CPC_/Windows_365_ SKUs (line 27). Classic VDA use is on-prem RDS/Citrix/VMware VDI, which has NO tenant-visible signal, and the appended verify note (line 71) says only 'not the VDA/Windows 365 prerequisite for an active Cloud PC or AVD deployment' -- a reader verifying against Cloud PC/AVD inventories would find nothing and remove a license an on-prem VDI user genuinely needs. For the VDA subset this fires on exactly the population the SKU exists for (the rubric's core relevance bug class).
  - Real sample: > (tag never fired in reference tenant -- branch reviewed as live text)
  - Suggested direction: For SKUs whose name is VDA-channel, either demote to Confidence='Review'/Savings=0, or at minimum extend the verify note to name on-prem VDI/RDS/Citrix explicitly ('...prerequisite for a Cloud PC, AVD, or on-premises virtual desktop (RDS/Citrix) deployment'); keep the confident path for WIN10_PRO_ENT_SUB.

### 74. [HIGH] 220-VisioSeeded -- VISIO_SEEDED (metrics)

- [x] **The rec books the full Plan-1 annual cost as savings on the strength of a SharePoint file-view count that cannot see Visio usage at all: SPViewed is the SharePoint activity report's 'Viewed Or Edited File Count' (any file type, SharePoint sites only), while Visio for the web diagrams are equally saved to OneDrive for Business, so a genuinely active Plan-1 user working out of OneDrive renders 'Low SharePoint activity (0 files in D90)' and gets flagged for full-cost reclaim with no verify note.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: single base rec (Visio Plan 1 + seeded suite, SPViewed < 5)
  - Code: `scenarios/220-VisioSeeded.ps1:38,45-46`
  - Evidence: Text (line 45): 'Low SharePoint activity ($($ctx.SPViewed) files in $reportPeriod) suggests the native app may be sufficient. Annual savings: ...' with Savings=$visioAnnual at Confidence='Medium'. SPViewed = SharePoint 'Viewed Or Edited File Count' (UserContext.psm1:207) -- it excludes OneDrive activity and does not isolate Visio files. Microsoft's Visio service description confirms web diagrams save to 'SharePoint or OneDrive for Business'. The code's own comment (lines 29-30) links the dedicated Visio activity report (admin/activity-reports/visio-activity), which the tool does not collect -- no 'visio' report appears anywhere in modules/. Sibling convention exists for exactly this case: 095-Shelfware's Teams Premium branch says 'Attendee-level usage cannot be confirmed with the reports this tool collects -- verify before removing' (095-Shelfware.ps1:69); 220 asserts savings with no such caveat on an equally unmeasured workload.
  - Suggested direction: Either add a verify clause to the text ('actual Visio usage is not measured by the reports this tool collects -- confirm via the Visio activity report in the admin center before acting') while keeping Medium confidence, or fold OneDrive activity (ctx.ODViewed/ODTotal) into the low-activity gate so the quoted evidence at least covers both storage locations Visio web saves to.

### 75. [HIGH] 225-IntuneShelfware -- INTUNE_SHELFWARE (license-logic)

- [x] **The one-size text tells EMS / EMS E5 suite holders that 'The MDM/MAM capability is entirely unused -- removing the standalone license ... may be worth considering', but Intune is only one of 3-6 workloads in those suites, and removal would silently strip Entra ID P1/P2 (Conditional Access, PIM), AIP, and (E5) Defender for Identity / MDCA.** _(fixed: RC5, PR #37)_
  - **Batch: RC5** -- Entitlement-aware guard routes covered user to unqualified removal
  - Branch: Branch 1 base text (zero enrolled devices, non-device-only SKU) applied to EMS/EMSPREMIUM suite holders
  - Code: `scenarios/225-IntuneShelfware.ps1:19-21,39`
  - Evidence: The matched-SKU list (line 19) mixes pure-Intune SKUs (INTUNE_A, INTUNE_SMB, INTUNE_P1, INTUNE_EDU) with full EMS suites (EMS, EMSPREMIUM). M365SkuData.json lines 665-666 confirm EMS bundles AAD_PREMIUM + RIGHTSMANAGEMENT and EMSPREMIUM bundles AAD_PREMIUM_P2 + ATA + ADALLOM_S_STANDALONE + RIGHTSMANAGEMENT. Zero enrolled devices proves nothing about the identity/protection components -- an EMS holder may hold it precisely for CA/PIM. The text never surfaces this, never checks ctx.CaPolicies/MatchedScopedCaPolicy, and offers no right-size alternative (EMS -> standalone Entra P1/P2), violating the rubric's 'CA coverage loss must be surfaced' and 'both options visible' rules for the suite case. The evidence pack shows this exact text fired on 2 real users whose held SKU is unknown -- if either holds EMS, this is customer-visible wrong-scoped advice.
  - Real sample: > User holds a standalone Intune/EMS license but has 0 enrolled devices. The MDM/MAM capability is entirely unused -- removing the standalone license or enrolling devices may be worth considering.
  - Suggested direction: Split the text by matched SKU class: for INTUNE_A/SMB/P1/EDU keep the current removal-or-enroll framing; for EMS/EMSPREMIUM say only the Intune workload appears unused, name the suite's remaining components (Entra P1/P2, AIP, and for E5 MDI/MDCA), suggest reviewing a right-size to standalone Entra ID P1/P2 instead of blanket removal, and note CA dependency when the user is in CA scope.

### 76. [HIGH] 225-IntuneShelfware -- INTUNE_SHELFWARE (metrics)

- [x] **The branch fires only when userManagedDevices > 0 (line 43 guard), yet the customer-facing text asserts 'Intune device/app management is unutilized' -- directly contradicted by the enrolled managed device(s) the branch itself just verified.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: Branch 2 (devices enrolled >0, web-only M365 app telemetry)
  - Code: `scenarios/225-IntuneShelfware.ps1:43,51`
  - Evidence: An enrolled Intune device receives compliance policies, configuration profiles, update rings, and BitLocker/encryption enforcement regardless of whether the user launches desktop/mobile M365 apps -- device management IS being utilized by definition when devices are enrolled. Likewise 'telemetry shows 100% web-only access' overreaches: the telemetry is M365 app-platform usage flags (UsesDesktop/UsesMobile/UsesWeb), which say nothing about the user signing into and working on their managed Windows device via browser. The closing advice 'Entra ID P1 alone (via Conditional Access) may suffice' compounds it: dropping the Intune entitlement while devices remain enrolled creates an enrolled-device-without-entitlement state, and any compliant-device CA grant requires Intune, so P1-alone cannot replace it for this user shape. Branch did not fire in the reference tenant (both fired users show Branch 1 text), but the static text renders verbatim if it ever does.
  - Real sample: > User holds a standalone Intune/EMS license but telemetry shows 100% web-only access (no desktop apps, no mobile apps, no Teams desktop/mobile). Intune device/app management is unutilized. If security is required for web access, Entra ID P1 alone (via Conditional Access) may suffice.
  - Suggested direction: Reword to what the data actually shows: devices are enrolled and managed, but M365 app usage is web-only -- frame as 'review whether device enrollment is still required for this user's working pattern' rather than asserting management is unutilized; if the P1-only alternative is kept, add that the enrolled devices would first need to be unenrolled and that compliant-device CA grants would no longer be available. Cross-check that following this advice would not immediately trigger 227-IntuneEnrollmentGap's enrolled-without-entitlement finding on the same user.

### 77. [HIGH] 226-IntuneDeviceStale -- INTUNE_DEVICE_NEVER_SYNCED (relevance)

- [ ] **The never-synced branch has no minimum enrollment-age grace period, so a device enrolled days ago (normal shipping/provisioning lag) fires with Confidence='High', full-cost Savings, and prose asserting 'Typically indicates failed provisioning or undelivered hardware'.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/226-IntuneDeviceStale.ps1`
  - Branch: all-devices-never-synced branch (allNeverSynced)
  - Code: `scenarios/226-IntuneDeviceStale.ps1:75-95 (esp. 80-82, 86, 91-92)`
  - Evidence: Lines 53/75 gate only on ManagedDeviceNeverSyncedCount >= ManagedDeviceCount with no age check; line 80 computes $daysSinceEnroll but it is never used as a gate, so the rendered text can read 'enrolled 2d ago, never connected. Typically indicates failed provisioning...' with High confidence and Savings=$deviceAnnual (lines 91-92). The sibling 271-NeverActivated applies a 14-day grace period for exactly this premature-zero class; per EntraCollection a just-enrolled device whose lastSync equals enrolledDateTime (normal for a device that has not completed first check-in) is classified NeverSynced, so day-one enrollments qualify. The 'no sync record' fallback (line 82) fires High confidence with no date evidence at all.
  - Suggested direction: Gate on $daysSinceEnroll (e.g. >=14d, mirroring 271's grace period) before the High-confidence/full-savings path; below threshold either skip or demote to Confidence='Review'/Savings=0 with a 'recently enrolled -- verify provisioning completed' note. The null-OldestSync 'no sync record' path should also demote from High.

### 78. [HIGH] 227-IntuneEnrollmentGap -- INTUNE_ENROLLMENT_GAP (license-logic)

- [x] **The escape hatch 'the device may already be covered by unassigned Intune device licenses in the tenant's license pool' omits the user-affinity condition, so it offers a licensing-invalid out for the very population this scenario fires on.** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: base rec -- pooled-device-license verification clause in the single Text
  - Code: `scenarios/227-IntuneEnrollmentGap.ps1:57 (population gate at :28)`
  - Evidence: Microsoft Learn is explicit: 'Users on devices enrolled with user affinity must have an Intune license assigned. Devices enrolled without user affinity need an Intune device license' (intune/device-enrollment/apple/manage-devices-tokens-apple) and 'If a device is used by more than one user, each device requires a device based software license or all users require a user software license' (intune/fundamentals/licensing/assign-licenses). A pooled device license only covers userless/shared devices. This scenario keys on ctx.ManagedDeviceCount, a per-user device lookup, so flagged devices are user-affiliated by construction -- for a single-user personal device (the common case) a pooled device license does NOT satisfy the requirement, yet the sentence invites the customer to conclude spare device licenses close the gap. The hedge should be conditioned on the device being a shared/userless terminal.
  - Suggested direction: Qualify the pooled-license clause: pooled device licenses can only cover the device if it is a shared/kiosk terminal without a primary-user affinity; a device affiliated to this user requires a user license (or removal of the affinity/enrollment).

### 79. [HIGH] 232-EntraSuiteOverlap -- ENTRA_BUNDLE (metrics)

- [ ] **The Step-Up branch's savings figure counts the retained Entra ID P2's full cost as saved, directly contradicting the same sentence's claim that the Step-Up 'keeps the existing P2 in place'.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/232-EntraSuiteOverlap.ps1`
  - Branch: Check 2, no-other-P1-source leg: Step-Up consolidation rec (savings-bearing branch)
  - Code: `scenarios/232-EntraSuiteOverlap.ps1:96-101 (savings math line 97, contradicting text line 100; gate line 96)`
  - Evidence: Line 100's text states the Step-Up add-on 'keeps the existing P2 in place and layers on Suite features', so post-change spend is P2 + Step-Up (only Governance is dropped) and the true annual delta is `(govPrice - stepUpPrice) * 12`. Line 97 instead books `($combinedCost - $stepUpPrice) * 12` = `(p2 + gov - stepUp) * 12`, adding the kept P2's EUR 8.66/mo (EUR 103.92/yr, M365SkuPricing.csv:34) to the rendered 'Potential savings' and to rec.Savings. Example with a future Step-Up price of 4.00: text renders 'Potential savings: EUR 129.12/yr' while the real delta is EUR 25.20/yr; a Step-Up priced ABOVE standalone Governance (a net cost increase) would still render positive savings because the line-96 gate compares combined (14.76) rather than gov (6.10) against the Step-Up price. Currently latent only because M365SkuPricing.csv:80 prices Microsoft_Entra_Suite_Step_Up_for_Microsoft_Entra_ID_P2 at 0.00 (routing to the Review fallback) -- the pending CSP price sweep is a tracked follow-up, and the moment that row is priced every rendering of this branch is wrong money. ENTRA_BUNDLE fired 0/3296 in the reference tenant, so no sample exists.
  - Suggested direction: Compute the delta as (govPrice - stepUpPrice) * 12 and route to the existing Review fallback (lines 107-111) when that delta is not positive; keep the text unchanged since it already describes the correct product move.
  - Severity: reviewer said CRITICAL, verifier corrected to HIGH

### 80. [HIGH] 235-OneDriveKioskWaste -- OD_KIOSK_WASTE (license-logic)

- [x] **The scenario asserts a 2 GB OneDrive quota (and, in the over-quota branch, that 'new uploads and local sync changes will be rejected by the server') for any user whose EffectiveSkuSet contains SHAREPOINTDESKLESS, but that set is a UNION across all held SKUs -- a user co-holding F3 plus any higher SharePoint/OneDrive entitlement (E1/E3/E5, Business Basic/Standard/Premium, standalone SharePoint or OneDrive plan) still matches, while their real quota is 1 TB+, making both the quota statement and the upgrade advice factually wrong for that population.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: both branches -- the SHAREPOINTDESKLESS gate feeds the asserted '2 GB limit' in the over-quota and approaching-ceiling texts
  - Code: `scenarios/235-OneDriveKioskWaste.ps1:28,46,48`
  - Evidence: Line 28 checks only presence of SHAREPOINTDESKLESS, never absence of SHAREPOINTSTANDARD/SHAREPOINTENTERPRISE/OneDrive-plan tokens. modules/UserContext.psm1 lines 496-509 build EffectiveSkuSet as an additive union of every held SKU plus its suiteIncludes expansion, so a Frankenstein F3+E1 or F3+Business Standard co-hold (exactly the population scenarios 070/115/195 exist for) keeps the Kiosk token alongside the higher plan. OneDrive quota is the highest entitlement, so line 46's 'OneDrive is over the licensed quota -- new uploads and local sync changes will be rejected' would be a false factual assertion, and line 48 would advise 'Upgrading to a license with OneDrive Plan 1 (1 TB)' to a user who already has 1 TB+.
  - Suggested direction: Gate additionally on the ABSENCE of higher SharePoint/OneDrive service-plan tokens (SHAREPOINTSTANDARD, SHAREPOINTENTERPRISE, and any standalone OneDrive plan tokens present in suiteIncludes) in EffectiveSkuSet before asserting the 2 GB Kiosk ceiling, mirroring how 210 distinguishes Plan 2 presence.

### 81. [HIGH] 250-AudioConfShelfware -- AUDIO_CONF_SHELFWARE (metrics)

- [x] **On a D180 run the PSTN-basis text asserts 'no PSTN usage ... was recorded in the last 180 days' while the getPstnCalls collection window is hard-capped at 90 days, overstating the zero-usage observation window by 2x.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: PSTN-data-available usage context (feeds both the savings-bearing and informational text variants)
  - Code: `scenarios/250-AudioConfShelfware.ps1:57,61`
  - Evidence: Line 57 derives $rpDays by stripping non-digits from $tenant.ReportPeriod ('D180' -> '180') and line 61 splices it into 'was recorded in the last $rpDays days'. But modules/PstnCollection.psm1 Get-PstnCallWindow caps any request >90 days to 90 (lines 45-49, 'getPstnCalls query-range hard limit'), and the orchestrator's ValidateSet (M365-LOA-v08.ps1:52) accepts 'D180' as a legitimate run mode. The fallback branch (line 63) is unaffected because Teams activity reports genuinely follow ReportPeriod. The fix is scenario-local: clamp the quoted window to min(rpDays, 90) when $pstnAvailable, or word it as 'over the audited PSTN window (up to 90 days)'.
  - Suggested direction: When the PSTN basis is used, quote the actual PSTN window (capped at 90 days) instead of the raw ReportPeriod digits; only the ActivityData-based fallback sentence may use $rpDays verbatim.

### 82. [HIGH] 255-E3ToE1Downgrade -- E3_TO_E1 (metrics)

- [x] **When mailbox size is unmeasured (null), the scenario still fires at Confidence 'Medium' with full savings and simply omits the mailbox clause, recommending a 50 GB plan without any 'verify mailbox size' hedge -- although the user's E3 quota is 100 GB and their actual size is unknown.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: base rec, null-MailboxSizeMB path (mailbox gate passes vacuously)
  - Code: `scenarios/255-E3ToE1Downgrade.ps1:22,87-90,100-102`
  - Evidence: Line 22 blocks only when MailboxSizeMB is non-null AND >= 50000, so null passes; lines 87-90 render an empty $mbxNote on null; line 100's fixed prose still pitches 'Exchange Plan 1 (50 GB)' and line 102 keeps Confidence 'Medium' with full delta savings. Sample 1 is a real rendered instance of this path: it has no mailbox clause at all (contrast samples 2-5 which name a size) yet asserts the E1 fit and books €210,24. UserContext.psm1:221 confirms MailboxSizeMB is $null when the mailbox usage report has no row for the user. A 60-90 GB mailbox (legal under E3's Plan 2 quota) would be silently stranded by the recommended downgrade. Rubric: zero/unmeasured values must demote to a verify note, not proceed as confirmed.
  - Real sample: > Holds Office 365 E3 (€26,22/mo) but uses only web/mobile apps (no desktop), and no archive is in use. Activity: 218 Teams actions, 15 SharePoint actions. Office 365 E1 provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost. Desktop app access and Plan 2 features may not be needed for this user. Potential annual savings: €210,24
  - Suggested direction: On the null-mailbox path, add a 'mailbox size could not be measured -- verify it is under the 50 GB E1 quota before downgrading' note and demote to Confidence 'Review' (pattern used elsewhere for unmeasured signals, e.g. 080's missing-ActivationsData demotion).

### 83. [HIGH] 255-E3ToE1Downgrade -- E3_TO_E1 (license-logic)

- [x] **ENTERPRISEPACK (Office 365 E3) is excluded from the MDO P1 netting/warning branch, but the repo's own SKU data now says ENTERPRISEPACK bundles ATP_ENTERPRISE (July 2026 packaging) while STANDARDPACK does not -- so an MDO-scoped Office 365 E3 user gets an overstated savings figure and zero warning that the E1 downgrade strips their Defender for Office 365 coverage.** _(fixed: RC5, PR #37)_
  - **Batch: RC5** -- Entitlement-aware guard routes covered user to unqualified removal
  - Branch: compliance/add-on netting gate (restricted to SPE_E3 and MICROSOFT365_E3)
  - Code: `scenarios/255-E3ToE1Downgrade.ps1:56-57,64,70-73`
  - Evidence: Line 56-57 comment asserts 'The plain ENTERPRISEPACK (legacy Office 365 E3) does NOT bundle these' and line 64 gates the whole netting block to @('SPE_E3','MICROSOFT365_E3'). But M365SkuData.json:667 lists ATP_ENTERPRISE inside ENTERPRISEPACK's suiteIncludes (July 2026 'MDO P1 into the E3 family' flip, consistent with 070/230's PR #24 handling), and M365SkuData.json:731 shows STANDARDPACK has no ATP_ENTERPRISE. All 5 real samples are ENTERPRISEPACK holders ('Holds Office 365 E3 (€26,22/mo)...') and none carries any compliance note, by construction. Either the JSON or this file's gate is right -- they currently contradict each other, and for any of the 10 fired users with ctx.MdoCoverageNonBuiltIn the printed 'Potential annual savings' is unnetted wrong money. The Entra P1/Intune/AIP exclusion for ENTERPRISEPACK remains correct; only the MDO leg is stale.
  - Real sample: > Holds Office 365 E3 (€26,22/mo) but uses only web/mobile apps (no desktop), and no archive is in use. Activity: 218 Teams actions, 15 SharePoint actions. Office 365 E1 provides web/mobile access, Exchange Plan 1 (50 GB), and SharePoint Plan 1 at a lower cost. Desktop app access and Plan 2 features may not be needed for this user. Potential annual savings: €210,24
  - Suggested direction: Move the MdoCoverageNonBuiltIn netting leg (and the corresponding sentence about losing MDO P1) outside the SPE_E3/MICROSOFT365_E3-only gate so ENTERPRISEPACK holders in MDO scope get the ATP_ENTERPRISE cost netted and the coverage-loss warning; keep the Entra P1/Intune/AIP wording restricted to the M365 E3 variants. Update the stale line 56-57 comment.

### 84. [HIGH] 256-ExoOnlyDowngrade -- EXO_ONLY_DOWNGRADE (license-logic)

- [ ] **When the tool's own math shows the downgrade saves nothing or costs MORE (netAnnualSave <= 0 with activations verifiable and no desktop activation), the rec still says 'A standalone <Plan> may be worth reviewing' with no uncertainNote and no hint that the move is uneconomical.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/256-ExoOnlyDowngrade.ps1`
  - Branch: hedged Review branch (else-path) when the reason is netDelta <= 0 rather than activation uncertainty
  - Code: `scenarios/256-ExoOnlyDowngrade.ps1:189-200 (esp. 193-197 empty-string fallthrough, 199)`
  - Evidence: Line 189 routes ALL netAnnualSave<=0 cases into the else-branch, but lines 193-197 only populate $uncertainNote for the two activation-uncertainty causes; both remaining $uncertainNote cases render ''. Example: an O365 E1 (STANDARDPACK) user whose hold/archive/mailbox-size pushes the target to Plan 2 -- Plan 2 costs about the same or more than E1, netDelta is ~0/negative, yet the customer reads 'shows activity in email only. A standalone Exchange Online Plan 2 may be worth reviewing. ... Annual cost: EUR X' -- an invitation to review a change the tool computed as pointless. Same for any suite where the compliance add-on netting eats the whole delta: the note says the cost 'has been netted out' but never says the net result is zero-or-negative.
  - Suggested direction: Either return $null when netDelta <= 0 and activations are certain (nothing actionable), or add an explicit third note ('the standalone target with the required Plan 2 tier / add-on netting costs as much as the current suite, so no savings are available') so the Review rec explains itself.

### 85. [HIGH] 260-BizPremiumSecurityWaste -- BIZ_PREMIUM_WASTE (license-logic)

- [ ] **M365_DEFENDER_SUITE_BUSINESS is missing from the file's own 'deliberate security investment' suppression list, so an SPB + Defender Suite holder receives BOTH 'downgrade to Business Standard' (base rec) and a rec2 whose entire rationale ('Business Premium already includes Defender for Business and MDO P1 natively') presupposes keeping Business Premium -- mutually contradictory advice from one scenario.**
  - **Batch: SINGLETON** -- logic/relevance/arithmetic bug; attach to `scenarios/260-BizPremiumSecurityWaste.ps1`
  - Branch: Base downgrade rec co-firing with the Defender Suite add-on rec (rec2)
  - Code: `scenarios/260-BizPremiumSecurityWaste.ps1:30-38,63,67-76`
  - Evidence: Lines 26-29 state that standalone Defender/Entra add-ons stacked on SPB signal deliberate security intent and must suppress the downgrade rec (list at 30-38 even includes the sibling bundle DEFENDER_SUITE_FLW), yet M365_DEFENDER_SUITE_BUSINESS is absent from that list and is instead detected at line 68 to ADD rec2. A customer reading both cards is told to drop the security bundle because Business Premium covers the basics, and simultaneously to drop Business Premium because its security features are unused -- following both strips Defender coverage entirely. Contradicts the file's own deference comment.
  - Suggested direction: Either add M365_DEFENDER_SUITE_BUSINESS to $standaloneSecurityAddOns (suppressing the base downgrade rec, keeping rec2 alone), or make rec2's text explicitly conditional on retaining Business Premium and suppress the base rec when $hasDefSuite.

### 86. [HIGH] 260-BizPremiumSecurityWaste -- BIZ_PREMIUM_WASTE (license-logic)

- [x] **The full SPB->Business Standard delta is booked as savings with no netting or even mention of the Entra ID P1 (tenant-wide CA) and MDO P1 coverage the downgrade strips; MDO is never mentioned anywhere in the base rec despite rec2 confirming SPB bundles MDO P1 natively.** _(fixed: RC5, PR #37)_
  - **Batch: RC5** -- Entitlement-aware guard routes covered user to unqualified removal
  - Branch: Base downgrade rec (SPB -> Business Standard)
  - Code: `scenarios/260-BizPremiumSecurityWaste.ps1:25,52-64`
  - Evidence: Line 25 filters only scoped-CA users; users credited with tenant-wide include-all CA policies (which require the Entra P1 that SPB bundles) still receive the rec, and line 63 merely disclaims 'tenant-wide (include-all) CA policies, if any, were not evaluated by this check' while line 56/64 books the un-netted full delta. MDO P1 policy scope (ctx.MdoPolicyCoverage) is neither checked nor mentioned -- Business Standard carries no MDO P1, so a user under MDO policy coverage loses protection with zero warning. Rubric: where removal strips CA/MDO coverage the user is in scope of, the add-on cost must be surfaced/netted (080-FrontlinePipeline does exactly this). Whether ctx.CaPolicies/ctx.MdoPolicyCoverage are reliably populated for SPB users depends on the orchestrator pre-pass.
  - Suggested direction: Read ctx.CaPolicies / ctx.MdoPolicyCoverage: when tenant-wide CA or MDO coverage applies, either net the Entra P1 / MDO P1 add-on cost out of $annualSave (080 pattern) or demote to Review/Savings=0 with an explicit coverage-loss warning; at minimum add an MDO sentence to the text.

### 87. [HIGH] 265-F3ToF1Downgrade -- F3_TO_F1 (license-logic)

- [x] **The branch the code itself calls unsafe (SharePoint editing that F1's view-only web apps cannot cover) is demoted to Confidence='Review' but still books the full annual downgrade savings, and the rec text never tells the reader WHY the finding is hedged.**
  - **Batch: RC1** -- Money column contradicts prose (Tier-1 override / hedged branch books full cost)
  - Branch: SPTotal>0 collaboration-activity demotion (Confidence='Review' path)
  - Code: `scenarios/265-F3ToF1Downgrade.ps1:50-52,59-63,68-69`
  - Evidence: Lines 59-63's own comment says real SharePoint activity 'is a signal the user is editing content -- something F1's view-only web apps cannot do -- so demote to Review instead of asserting a clean downgrade', yet line 69 unconditionally sets $rec.Savings = $annualSave. This violates the house rule that a hedged/unverifiable branch carries Savings=0 + Confidence='Review'. Worse, the only place the reader sees the blocking signal is line 50's neutral framing '$($ctx.SPTotal) SharePoint actions' listed under ' Other activity:' (line 52) -- the text presents the very evidence that undermines the downgrade as benign context, and the single rec string (line 68) is identical in both the Medium and Review branches, so a consultant reading the deliverable cannot tell what triggered the hedge.
  - Suggested direction: In the $hasCollabActivity branch, set Savings=0 and append an explicit sentence (e.g. ' The N SharePoint actions in the period suggest the user is working with content -- F1 cannot edit files, so verify what that activity is before treating this as a savings candidate.'). Cross-check OutputWriter.psm1 to confirm Review-confidence savings do flow into the customer savings column (they appear to -- Confidence does not gate savings).

### 88. [HIGH] 275-StandaloneExoShelfware -- EXO_SHELFWARE (metrics)

- [x] **Rec text asserts zero email activity including 'no ... reads', but the firing gate only checks EmailTotal, which is Send+Receive and deliberately excludes Read Count, so a mailbox that was actively READ during the window (Read Count > 0, sends/receives = 0) is told 'no reads' and flagged Tier 1 / High / full-cost removal.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: base rec (only branch)
  - Code: `scenarios/275-StandaloneExoShelfware.ps1:36,70`
  - Evidence: Line 36 gates on `$ctx.EmailTotal -gt 0` only; Build-UserContext sets `$ctx.EmailTotal = $ctx.EmailSend + $ctx.EmailReceive` (modules/UserContext.psm1:174) while `$ctx.EmailRead` (line 173) is populated but never consulted here. A user who read 500 archived/older emails in the last 90 days with zero new sends/receives passes the gate, and the customer-facing sentence 'zero email activity (no sends, receives, or reads) in the last 90 days' is factually false for them -- an actively-consumed mailbox gets a High-confidence full-removal recommendation. Fix is either to include EmailRead in the zero-activity gate or to drop 'or reads' from the prose (gate fix preferred: reads are genuine usage of a standalone email license). Did not fire in the reference tenant (0/3296), so no live sample, but the code path is unambiguous.
  - Suggested direction: Add `-or $ctx.EmailRead -gt 0` to the activity gate at line 36 (return $null when reads exist), or if read-only usage should still fire a softer finding, branch to Confidence='Review'/Savings=0 with wording that names the read count instead of claiming 'no reads'.

### 89. [HIGH] 279-StandaloneAppsReview -- STANDALONE_APPS (metrics)

- [x] **The rec text asserts '(no desktop activations)' but the code never reads activation data -- the gate is the activity-report usage flag $ctx.UsesDesktop, so a user who HAS activated Office on a PC but was idle in the report window is told, as fact, that they have no desktop activations.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: single base rec (web/mobile-only holder of standalone Apps SKU)
  - Code: `scenarios/279-StandaloneAppsReview.ps1:11,42,52`
  - Evidence: Line 42 gates on `if ($ctx.UsesDesktop) { return $null }` and line 11 declares DependsOn = @('ActivityData') only; the scenario never touches lookups.Activations and never declares ActivationsData, unlike siblings 082/215/270/271 which genuinely measure activations. 'No desktop activations' and 'no desktop app usage in the last N days' are different claims: the first can be false while the code path fires (activated-but-unused desktop install). The activations report is the tool's authoritative activation source and it is not consulted here. Suggested truthful phrasing: 'no desktop app usage detected in the reporting period'.
  - Suggested direction: Reword the parenthetical to describe what is actually measured ('no desktop app usage in the last <ReportPeriod> days'), or read the activations lookup and gate the claim on ActivationsData the way 082/271 do.

### 90. [HIGH] 280-UsageObservations -- NO_APP_CLIENT (metrics)

- [x] **The text asserts 'No M365 desktop, web, or mobile app activity detected' as a measured fact, but the platform flags come from the M365 Apps usage report, which is NOT covered by the scenario's DependsOn=@('ActivityData') gate - a failed apps-report download makes this branch fire tenant-wide on unmeasured data.** _(fixed: RC2, PR #42)_
  - **Batch: RC2** -- Unmeasured data asserted as measured zero
  - Branch: no desktop/web/mobile app usage but HasAnyActivity (first branch of the app-client block)
  - Code: `scenarios/280-UsageObservations.ps1:69-73`
  - Evidence: UsesDesktop/UsesWeb/UsesMobile are derived solely from Lookups.M365App (UserContext.psm1:111,122-142); Helpers.psm1:1010 defines the 'ActivityData' token as emailActivity/teamsActivity/oneDriveActivity/sharePointActivity ONLY. If the m365App report fails, $app is null for every user, all three Uses* flags are false, HasAnyActivity stays true from email/Teams counts, and line 69's condition passes for every active user - the prose then states a detected zero ('...activity detected') that was never measured, with a speculative delegated-access/forwarding explanation. The rubric's unmeasured-zero class: the branch should carry a 'verify - app usage report unavailable' note in that mode, or the apps report should gate it.
  - Suggested direction: Either include the m365App report in a token this branch checks (fall back to a 'could not be measured - verify' wording when absent), or gate the NO_APP_CLIENT branch on $ctx.M365App being a real row so absence of the report cannot render as detected-zero.

### 91. [HIGH] 285-PurviewUnderutilized -- PURVIEW_UNDERUTILIZED (license-logic)

- [x] **MDO non-built-in policy coverage is presented as an E5-exclusive workload that 'downgrading to E3 would remove' -- stale under the July 2026 packaging where MDO P1 ships inside the E3 family, so custom Safe Links/Safe Attachments/anti-phish coverage survives an E5-to-E3 move (only MDO P2 features are E5).** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: shared $e5Workloads builder (MDO leg) and its 'Downgrading to E3 would remove these capabilities' framing; also the PURVIEW_DLP_EXCLUDED negative list
  - Code: `scenarios/285-PurviewUnderutilized.ps1:77,87-88,213,263`
  - Evidence: Line 77 adds "MDO protection ($($ctx.MdoPolicySummary))" to $e5Workloads; line 88 then renders 'E5 workloads detected for this user: ...; MDO protection (...). Downgrading to E3 would remove these capabilities.' -- wrong for P1-level coverage post-July-2026 (the context pack lists this exact packaging change as a prose-lag bug class). It also feeds the line 213 suppression, so a user whose only 'E5 workload' is MDO P1-level coverage never gets the PURVIEW_DLP_EXCLUDED finding even though E3 would keep that coverage. Line 263's 'no MDO non-built-in protection' bullet in the E5-exclusive negative list carries the same stale premise.
  - Suggested direction: Only treat MDO coverage as an E5 downgrade blocker when it depends on MDO P2 features; if MdoCoverageNonBuiltIn cannot distinguish P1 vs P2, reword to 'custom MDO policies detected -- covered by MDO P1, which is included in E3 as of July 2026' instead of listing it as an E5-exclusive workload.

### 92. [HIGH] 285-PurviewUnderutilized -- PURVIEW_DLP_EXCLUDED (license-logic)

- [x] **Lines 83-85 test license-derived Capabilities flags (MdeP2OrBusiness, CloudAppSecurity, DefenderForIdentity) but the rec text calls the result 'E5 workloads detected' / 'workload usage' -- entitlement is being reported as usage, and since every M365 E5 holder is entitled to MDE P2, the justification is circular ('your E5 is justified because you hold E5') and the line 213 suppression makes PURVIEW_DLP_EXCLUDED structurally unreachable for M365 E5 suite users.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: shared $e5Workloads builder (Defender capability legs) and the FIX A suppression it drives
  - Code: `scenarios/285-PurviewUnderutilized.ps1:83-88,90,213,230-257`
  - Evidence: The same Capabilities map is used at lines 40-43 as a pure entitlement gate (eDiscoveryPremium/AuditPremium/InsiderRisk -- activity reports cannot measure these), so Capabilities['MdeP2OrBusiness'] at line 83 is also entitlement, not measured usage. For any SPE_E5/MICROSOFT365_E5 user that passes the line 43 gate, 'Defender for Endpoint P2' is therefore always appended, $e5Workloads.Count is always > 0, line 90's 'No E5-exclusive workload usage detected' can never render for them, and line 213 always suppresses PURVIEW_DLP_EXCLUDED -- the sub-tag's own savings-note machinery (lines 230-257, an E5-to-E3 map) is dead code for exactly the suite holders it targets. The evidence pack shows 0 firings of all four tags on 3,296 users, consistent with over-suppression (though also explainable by tenant posture).
  - Suggested direction: Either drop the pure-entitlement Defender legs from the suppression condition (keep them as a rendered caveat only, worded as 'entitled to', not 'detected/in use'), or gate them on an actual usage signal (e.g. Intune-managed device count for MDE onboarding).

### 93. [HIGH] 285-PurviewUnderutilized -- PURVIEW_UNDERUTILIZED (metrics)

- [x] **ctx.TeamsCalls (Teams activity '1:1 Call Count' = VoIP/video, available on ANY Teams license) is rendered as 'Teams Phone (N calls)' -- presenting non-PSTN calls as evidence of the E5-exclusive Teams Phone workload.**
  - **Batch: RC6** -- Metric semantics / window mismatch in prose
  - Branch: shared $e5Workloads builder feeding all paths' e5WorkloadNote, plus PATH 1 usageWarning and PURVIEW_DLP_EXCLUDED negative list
  - Code: `scenarios/285-PurviewUnderutilized.ps1:67,103,213,263`
  - Evidence: Line 67 builds "Teams Phone ($($ctx.TeamsCalls) calls)" and line 103 repeats it as 'In use: Teams Phone (N calls)'; the context-pack field semantics state TeamsCalls is VoIP/video 1:1 count, NOT PSTN (PSTN truth = getPstnCalls profile, which the codebase already collects into tenant.PstnCallProfile for 105/106). A user with a handful of ordinary VoIP calls is told their E5 is justified by Teams Phone usage, and the same false positive trips the FIX A suppression at line 213, silently killing an otherwise-valid PURVIEW_DLP_EXCLUDED finding. Conversely line 263 asserts 'no Teams Phone calls' from the same VoIP metric.
  - Suggested direction: Either relabel to 'Teams calling activity (N VoIP/video calls) -- verify actual PSTN usage' or, when tenant.PstnCallProfile is available ('PstnData' token), use the authoritative PSTN count the way 105/106 do; do not let a VoIP-only count feed the line 213 suppression as a Teams Phone justification.

### 94. [HIGH] 285-PurviewUnderutilized -- PURVIEW_DLP_SCOPE (wording)

- [x] **The sentence 'No Teams Chat or Endpoint DLP policies detected -- these E5-exclusive workloads justify the compliance premium' parses as a positive claim that the premium IS justified, the opposite of the branch's finding (E5-exclusive DLP is NOT deployed).** _(fixed: RC7, PR TBD)_
  - **Batch: RC7** -- Pricing/naming/false-claim text error
  - Branch: E3-tenant-wide-coverage sub-branch (user in scoped policy), with a milder echo in PURVIEW_DLP_OVERLAP
  - Code: `scenarios/285-PurviewUnderutilized.ps1:152,175`
  - Evidence: Line 152: the intended meaning is 'these are the workloads that WOULD justify the premium (and they are absent)', but the surface reading -- especially immediately after naming policies the user IS covered by -- is 'the compliance premium is justified'. This is the same both-ways-parse bug class as the 030 'entire lifetime' wording the context pack cites. Line 175's variant ('these are the premium workloads that justify E5 Compliance') is clearer but shares the ambiguity.
  - Suggested direction: Reword both to the counterfactual form, e.g. '-- deploying these E5-exclusive workloads is what would justify the E5 Compliance premium; neither is currently detected.'

## MEDIUM (85)

### 95. [MEDIUM] 010-DisabledAccount -- DISABLED_SHARED_MAILBOX (metrics)

- [ ] **The 'Exchange Online Plan 1 + Archiving add-on' option is priced with ONLY the archive add-on component (EXCHANGE_ARCHIVE, renders as 2.60/mo), omitting the Plan 1 cost, so the option reads as less than half the price of Plan 2 when the real combined cost is 3.50 + 2.60 = 6.10/mo vs 6.90/mo.**
  - Branch: disabled shared mailbox with active in-place archive
  - Code: `scenarios/010-DisabledAccount.ps1:131-136`
  - Evidence: Line 133 fetches only Get-SkuMonthlyPrice 'EXCHANGE_ARCHIVE' and line 136 splices that single figure into the parenthetical after the two-component option name: 'Exchange Online Plan 1 + Archiving add-on ($eoaPrice/mo)'. M365SkuPricing.csv confirms EXCHANGESTANDARD=3.50, EXCHANGEENTERPRISE=6.90, EXCHANGE_ARCHIVE=2.60 -- the customer comparing the two quoted prices (6.90 vs 2.60) is misled about the cheaper option's true cost. Never fired in the reference tenant, but the text defect is unconditional.
  - Suggested direction: Fetch EXCHANGESTANDARD too and quote the combined figure, e.g. 'Plan 1 + Archiving add-on (EUR3.50 + EUR2.60 = EUR6.10/mo)', mirroring how the Plan 2 option is priced.
  - Severity: reviewer said HIGH, verifier corrected to MEDIUM

### 96. [MEDIUM] 010-DisabledAccount -- DISABLED_SHARED_MAILBOX (metrics)

- [ ] **The 'protected by N Defender for Office 365 policies' count includes 'BuiltInProtection' (and any 'DomainScope:*' fallback entries), overstating the number of real licensed policies -- the standard-branch counter in the SAME file excludes BuiltInProtection, and built-in protection needs no license, weakening the 'A license is needed to maintain this protection' premise.**
  - Branch: disabled shared mailbox with MDO coverage -- policy count in rec text
  - Code: `scenarios/010-DisabledAccount.ps1:150 (vs. 185)`
  - Evidence: Line 150 counts every non-empty ';'-split entry of MdoPolicyCoverage: `@($ctx.MdoPolicyCoverage -split ';' | Where-Object { $_ }).Count`. Line 185 in the standard DISABLED_ACCOUNT branch filters `{ $_ -and $_ -ne 'BuiltInProtection' }`. Coverage strings can contain 'BuiltInProtection' alongside real policies (the branch gate at line 145 only requires MdoCoverageNonBuiltIn to be true, not that ALL entries are non-built-in), and per the orchestrator's MDO fallback a 'DomainScope:<domain>' token can also appear -- neither is a 'Defender for Office 365 policy' as the sentence implies.
  - Suggested direction: Reuse the line-185 filter (exclude BuiltInProtection, and consider excluding DomainScope:* tokens) so both counts in this file mean the same thing.

### 97. [MEDIUM] 010-DisabledAccount -- DISABLED_SHARED_MAILBOX (license-logic)

- [ ] **A disabled shared mailbox whose OWN suite includes MDO (E5, and since July 2026 packaging also the whole E3 family) is routed PAST the MDO-aware branch by the '-not $ctx.Capabilities.DefenderForO365' guard into this generic text, which recommends full-savings license removal with zero mention of the MDO policy protection that removal would strip -- while the ordinary disabled-account branch in the same file DOES append an MDO warning in the identical situation.**
  - Branch: disabled shared mailbox, generic 'consider removing the paid license' sub-case
  - Code: `scenarios/010-DisabledAccount.ps1:145,162-170`
  - Evidence: Line 145 requires -not $ctx.Capabilities.DefenderForO365, so an MDO-policy-covered shared mailbox holding E3/E5 (DefenderForO365=true after the July 2026 planCapabilities flip documented for M365SkuData.json) falls through to lines 162-170: 'consider removing the paid license' with Savings=full and no MDO caveat and no netted MDO P1 replacement cost. The rubric requires surfacing/netting the add-on cost when removal strips MDO coverage the mailbox is in scope of; the sibling branch at 145-157 exists precisely to do that, and the base branch at 184-188 appends the equivalent warning for non-shared accounts.
  - Suggested direction: Either drop the -not Capabilities.DefenderForO365 condition (suite-included MDO is exactly the case where removal strips protection and the standalone-P1 replacement applies), or append the standard branch's MDO note to the generic shared-mailbox text when MdoCoverageNonBuiltIn is true.

### 98. [MEDIUM] 010-DisabledAccount -- DISABLED_ACCOUNT (license-logic)

- [ ] **The most-fired branch presents license removal as the only path with no mention of the 30-day grace-then-permanent-deletion of mailbox content that the file's OWN hold branch documents, and no convert-to-shared-mailbox alternative -- a both-options gap on the one branch customers actually see.**
  - Branch: standard disabled account with paid license (base branch, 77 users fired)
  - Code: `scenarios/010-DisabledAccount.ps1:174-200 (text at 196)`
  - Evidence: Real sample: 'Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed to reduce costs. Annual cost: EUR104,40' (77 of 3,296 users). The INACTIVE_HOLD text at line 84 states the mechanic explicitly ('Removing the license alone... triggers a 30-day grace period after which mailbox content is permanently deleted') -- that mechanic applies equally without a hold, yet the base text at line 196 gives no data-handling caveat and no preservation alternative (convert to shared mailbox under 50 GB at no license cost), which is the standard offboarding counterpart this tool's own 020/040 scenarios are built around.
  - Real sample: > Account sign-in is blocked, no litigation hold detected. Review whether the license can be removed to reduce costs. Annual cost: €104,40
  - Suggested direction: Append one advisory sentence: removal starts the 30-day mailbox deletion window -- review whether content should first be preserved (e.g. shared-mailbox conversion, which needs no license under 50 GB).

### 99. [MEDIUM] 020-SharedMailbox -- SHARED_MAILBOX (license-logic)

- [ ] **The unknown-size branch tells the customer to verify only size and hold status 'before removing the license', omitting the active-archive and MDO-coverage retention conditions that this same file treats as reasons a license must be kept.**
  - Branch: mailbox size unknown (Review)
  - Code: `scenarios/020-SharedMailbox.ps1:51-58`
  - Evidence: Lines 51-58 early-return before the MDO check (line 85) and archive check (line 102) ever run, and the text reads 'Review whether the mailbox is under 50 GB and not on hold before removing the license.' A mailbox with unknown size (usage report missing) can still have a known active in-place archive or detected MDO coverage (EXO/Entra-sourced, independent of the Graph usage report); a customer following the enumerated checklist literally (under 50 GB + not on hold -> remove) would disable the archive or drop MDO protection -- exactly the outcomes lines 91 and 107 warn about on the sized paths.
  - Suggested direction: Extend the review note to the full retention checklist ('under 50 GB, not on hold, no active in-place archive, and not covered by Defender for Office 365 policies'), or evaluate the archive/MDO branches even when size is unknown.

### 100. [MEDIUM] 025-NonHumanPremium -- NON_HUMAN_PREMIUM (license-logic)

- [ ] **For room/equipment accounts the text reuses shared-mailbox framing: the only license alternative offered is Exchange Online Plan 2, but a room resource account signed into a Teams Rooms device must hold Teams Rooms Basic/Pro (Learn: 'Teams Rooms devices should only be assigned Teams Rooms Basic or Teams Rooms Pro licenses'; per-user enterprise suites are not authorized on shared meeting devices), and the '(>50 GB or archive)' license trigger does not describe when a resource mailbox needs a license.**
  - Branch: room/equipment population, all three text branches (shared prose)
  - Code: `scenarios/025-NonHumanPremium.ps1:12,35,43,49,52`
  - Evidence: Line 12 admits IsRoomOrEquipment and line 35 only swaps the label into the same sentence used for shared mailboxes: 'If a license is needed (>50 GB or archive), consider switching to Exchange Online Plan 2'. Verified on Microsoft Learn (rooms-plan / rooms-licensing, fetched 2026-07-09): a shared meeting device requires a Teams Rooms license in every sign-in configuration, so a customer following the EXO P2 advice on a device-bound room would unlicense the device; the correct room-device target (Teams Rooms Basic is free for up to 25 systems) is never surfaced, violating the both-options rule for this population. Sibling 160-RoomEquipment, which knows the Teams Rooms angle, defers wholesale to 025, so nothing else adds it.
  - Suggested direction: Branch the text on IsRoomOrEquipment: for rooms, note that Teams Rooms devices require a Teams Rooms Basic/Pro license (Basic free up to 25 rooms) and that resource mailboxes need no license below 50 GB, keeping EXO P2 only for the genuine large-mailbox/archive case.
  - Severity: reviewer said HIGH, verifier corrected to MEDIUM

### 101. [MEDIUM] 025-NonHumanPremium -- NON_HUMAN_PREMIUM (license-logic)

- [ ] **O365_BUSINESS_PREMIUM is Microsoft 365 Business STANDARD (not Business Premium), so when it matches, the customer-facing sentence calls a mid-tier suite 'a premium user suite (Microsoft 365 Business Standard)' -- contradicting the scenario's own stated scope of E3/E5/Business Premium -- while the modern M365_BUSINESS_STANDARD partnumber for the same product is absent, so current-tenant Business Standard escapes silently.**
  - Branch: SKU allowlist feeding $premiumNames in every text branch
  - Code: `scenarios/025-NonHumanPremium.ps1:27 (list), 33-34 ($premiumNames), 3 (scope comment)`
  - Evidence: Verified against Learn licensing-service-plan-reference (2026-07-09): String ID O365_BUSINESS_PREMIUM = product 'Microsoft 365 Business Standard' (GUID f245ecc8-75af-4f8e-b61f-27d8114de5f3); SPB (also in the list) is the real Business Premium. Header comment line 3 scopes the finding to 'E3/E5/Business Premium'. The repo already learned this partnumber trap once (090-TeamsUnbundling note: legacy O365_BUSINESS_PREMIUM alone missed current Business Standard tenants, fixed by adding M365_BUSINESS_STANDARD).
  - Suggested direction: Decide the scope: if Business Standard is meant to be in scope (a shared mailbox on any user suite is a valid finding), add M365_BUSINESS_STANDARD and soften the prose to 'a user productivity suite'; if not, drop O365_BUSINESS_PREMIUM.

### 102. [MEDIUM] 028-DeviceAccount -- DEVICE_ACCOUNT (metrics)

- [ ] **The guard's own comment says the soft caution is suppressed when ALL enrolled devices are stale or never-synced (because 226 fires a definitive reclaim), but the code tests stale>=count OR never>=count, so a mixed fleet (e.g. 1 stale + 1 never-synced of 2) keeps the 'Confirm device is still in service' caution alongside 226's contradicting reclaim rec.**
  - Branch: actionFragment, dormant path -- allStale suppression guard
  - Code: `scenarios/028-DeviceAccount.ps1:91-100`
  - Evidence: Comment lines 91-94 state the intent ('all enrolled devices already stale or never-synced ... the soft caution would contradict it'); line 98 computes `($stale -ge $count) -or ($never -ge $count)`. Stale and never-synced are mutually exclusive per device by the collection contract, so a 2-device fleet split 1/1 yields allStale=$false and line 100 emits the caution -- exactly the contradiction the comment claims to avoid, provided 226 fires on mixed fleets (its documented trigger is 'ALL devices stale OR never-synced').
  - Suggested direction: Test `($stale + $never) -ge $count` (safe because the two counts are mutually exclusive per device) so the suppression matches the stated intent.

### 103. [MEDIUM] 030-NeverSignedIn -- AUTOMATION_ACCOUNT (license-logic)

- [ ] **One-size-fits-all advice 'consider converting to a dedicated Workload Identity (no user license needed)' is the wrong license-free alternative for the mailbox-shaped patterns in the same regex (scanner@, printer@, fax@, noreply@, do-not-reply@, room_, conf_).**
  - Branch: service-account UPN pattern branch
  - Code: `scenarios/030-NeverSignedIn.ps1:45,54`
  - Evidence: A workload identity (app registration / service principal) cannot receive email and is not an SMTP mailbox target; for scanner/printer/fax/noreply accounts the correct license-free path is a shared mailbox (or Graph sendMail via app permissions), and for room_/conf_ accounts that slipped past the IsRoomOrEquipment guard (line 20) because they are regular user mailboxes, the correct path is conversion to a resource mailbox. Workload Identity is only apt for the svc_/sync_/admin_ half of the pattern list (line 45). The advice as written points customers at a tool that cannot replace a mailbox-bearing account.
  - Suggested direction: Branch the alternative on pattern class: Workload Identity for svc_/sync_/Directory Synchronization role; shared mailbox for scanner/printer/fax/noreply; resource mailbox for room_/conf_ -- or word it as 'a license-free alternative (Workload Identity, shared mailbox, or resource mailbox depending on the account's function)'.

### 104. [MEDIUM] 030-NeverSignedIn -- NEVER_SIGNED_IN (relevance)

- [ ] **No minimum account-age grace period: freshly provisioned onboarding accounts fire as Tier 1 / High confidence / full-AnnualCost reclaim, and the definitive-signal wording actively endorses the false waste conclusion.**
  - Branch: base rec, post-April-2020 definitive bucket
  - Code: `scenarios/030-NeverSignedIn.ps1:104-115,122-131`
  - Evidence: Nothing in the guards (lines 15-24) or the created-date buckets (lines 104-119) excludes very young accounts; the evidence pack shows 26- and 29-day-old accounts among the 98 fired users, and a 2-day-old pre-provisioned new hire would fire identically with 'its sign-in history is complete: this account has genuinely never signed in' (line 115) plus full-cost savings (line 125). The statement is technically true but the Tier-1 waste framing is wrong for an account awaiting its owner's start date. Sibling scenario 271-NeverActivated applies a 14-day grace for exactly this onboarding pattern (per repo docs), making 030 the outlier.
  - Real sample: > Last 90d - emails: 0 sent, 0 received, Teams 0, OneDrive 0, SharePoint 0. Account is 26 days old (created 2026-06-12) -- Entra has recorded sign-in activity for this account's entire lifetime, so the absence of any recorded sign-in is a definitive signal. Annual cost: €72,36
  - Suggested direction: Add a short grace window (e.g. 14 days, matching 271) that either suppresses the rec or demotes it to Review/savings=0 with 'recently provisioned -- may be onboarding' wording.

### 105. [MEDIUM] 030-NeverSignedIn -- NEVER_SIGNED_IN (wording)

- [ ] **Real rendered output contains empty parentheses -- 'activity was detected in D90 ()' -- plus the raw internal token 'D90' leaking into customer prose.**
  - Branch: activity-detected-despite-no-sign-in (elseif branch)
  - Code: `scenarios/030-NeverSignedIn.ps1:59-72`
  - Evidence: The branch condition (lines 59-60) fires on any of EmailSend/TeamsTotal/ODTotal/SPTotal > 0, but $activityDetails (lines 64-67) is only populated from the UsesDesktop/UsesWeb/UsesMobile flags -- a user with workload counts but no app-usage flags renders an empty '($activityStr)'. Confirmed verbatim in the evidence pack sample. Separately, line 72 interpolates $reportPeriod raw ('in D90') even though the digits-only $rpd was already computed at line 63 and is used correctly in the workload summary ('last 90d').
  - Real sample: > No interactive sign-in on record, however activity was detected in D90 (). The sign-in record may have expired from Entra logs. Review account usage. Workload activity (last 90d): 9 emails sent, 248 received; Teams 0; OneDrive 0; SharePoint 0.
  - Suggested direction: Say 'in the last ${rpd} days' and only emit the parenthetical when $activityDetails is non-empty; when empty, name the triggering workload counters instead (e.g. 'email activity').

### 106. [MEDIUM] 040-Dormant -- AUTOMATION_ACCOUNT / DORMANT_ADMIN (license-logic)

- [ ] **$policyWarning ('In scope of N CA policies + N MDO policies (Entra P1 / MDO P1 required) -- review scope before reclaiming') is computed for every user (lines 33-43) but spliced only into the base DORMANT text (line 119); the sub-tag branches that book FULL AnnualCost savings (non-admin AUTOMATION_ACCOUNT, pattern AUTOMATION_ACCOUNT, DORMANT_ADMIN) replace the base rec and silently drop the CA/MDO license-dependency caveat, so the highest-confidence reclaim rows lose exactly the compliance warning the rubric requires on removal advice.**
  - Branch: full-savings sub-tag branches vs the base rec's CA/MDO policy warning
  - Code: `scenarios/040-Dormant.ps1:33-43,119,148,160,172,233`
  - Evidence: Lines 148, 160, 172 build sub-tag texts with no $policyWarning; line 233 discards the base rec that carried it. Only the ADMIN automation variant (line 143) mentions CA at all, and about non-interactive-flow coverage, not the license entitlement the reclaim would strip.
  - Suggested direction: Append $policyWarning to the three full-savings sub-tag texts (it is already computed and empty-string-safe).

### 107. [MEDIUM] 040-Dormant -- STALE_SIGNIN (wording)

- [ ] **'Review whether sign-in hygiene needs attention' is undefined jargon that implies a problem, while the interactive-sign-in-vs-workload divergence it describes is routinely benign (long-lived tokens / PRT refresh keep desktop and mobile apps working without a new interactive sign-in) -- the text never offers this explanation even though this same file's AUTOMATION_ACCOUNT text acknowledges 'a device with apps refreshing tokens' as a cause; 85 real users (2.6% of the tenant) receive this rec with no stated action.**
  - Branch: stale sign-in with workload activity
  - Code: `scenarios/040-Dormant.ps1:76`
  - Evidence: Line 76 renders the hygiene sentence; line 148 shows the file already knows the token-refresh explanation. All five real samples pair 'No interactive sign-in for 34-143 days' with active desktop/mobile usage (e.g. Teams 122, Teams 246) -- clearly active users whose apps refresh tokens non-interactively, not a hygiene incident.
  - Real sample: > No interactive sign-in for 43 days, however M365 workload activity was detected in the last 90 days (desktop app usage, web app usage). Workload activity (last 90d): 0 emails sent, 0 received; Teams 122; OneDrive 43; SharePoint 35. Review whether sign-in hygiene needs attention before considering any license changes.
  - Suggested direction: Replace 'sign-in hygiene needs attention' with a one-line explanation that interactive sign-in recency and workload activity can legitimately diverge (apps refresh tokens non-interactively), and state the concrete check (confirm the account is in active use / session policies behave as intended) -- keeping the 'no license change' conclusion.

### 108. [MEDIUM] 040-Dormant -- DORMANT / DORMANT_ADMIN (wording)

- [ ] **When AnnualCost is 0 (free-SKU-only holders) the rendered prose becomes self-refuting or noise: DORMANT_ADMIN asserts 'This represents both unused license spend (€0,00/yr) and...' -- claiming spend the quoted figure denies -- and base DORMANT tells the customer a €0,00 license 'may be a candidate for removal or reassignment', which has no monetary value to reassign.**
  - Branch: zero-cost license holders in the base DORMANT and DORMANT_ADMIN branches
  - Code: `scenarios/040-Dormant.ps1:84,119,172`
  - Evidence: Real DORMANT_ADMIN sample 2 renders 'unused license spend (€0,00/yr)'; real DORMANT sample 3 renders 'candidate for removal or reassignment. Annual cost: €0,00'. Line 84 suppresses the cost suffix only for admins in the base branch, and lines 119/172 interpolate AnnualCost unconditionally with no zero-cost variant.
  - Real sample: > Admin account (Global Administrator, Purview Workload Content Administrator) has not signed in for 642 days (interactive or non-interactive). This represents both unused license spend (€0,00/yr) and an opportunity to tighten access controls. Consider removing the admin role or reassigning the license.
  - Suggested direction: Add a zero-cost text variant: for DORMANT_ADMIN drop the spend clause and lead with the access-control angle (which is the real finding for a 642-day-dormant Global Admin); for base DORMANT omit the cost suffix or reframe as account hygiene when AnnualCost is 0.

### 109. [MEDIUM] 050-NoActivity -- COLD_STORAGE (license-logic)

- [ ] **The shared-mailbox conversion advice is not qualified by mailbox size even though the branch triggers from 10 GB with no upper bound - above 50 GB an unlicensed shared mailbox is out of licensing bounds and the license (EXO P2 entitlement) must be retained, so 'converting the mailbox to Shared ... and removing the license' is licensing-wrong for the >50 GB slice.**
  - Branch: cold-storage escalation, 'convert to Shared ... and removing the license' option
  - Code: `scenarios/050-NoActivity.ps1:211-217`
  - Evidence: Line 211 fires on MailboxSizeMB > 10240 with no ceiling; line 217 unconditionally pairs the Shared conversion with 'removing the license'. Microsoft licenses shared mailboxes over 50 GB (or with archive/hold) only with an EXO Plan 2 license - scenario 020-SharedMailbox maintains a dedicated '>50 GB' sub-case for precisely this constraint, which this text ignores.
  - Suggested direction: Split the wording on a 50 GB threshold: below it keep the current option; above it state that a shared-mailbox conversion would still require retaining an EXO Plan 2-class license (or reducing the mailbox first), mirroring 020's >50 GB wording.

### 110. [MEDIUM] 050-NoActivity -- NO_ACTIVITY (relevance)

- [ ] **The identity-only suppression set stops at Entra/EMS/ITP SKUs, so a user whose only paid SKUs are other security/management-only licenses with zero productivity workloads (standalone Intune INTUNE_A, MDE WIN_DEF_ATP/MDATP_XPLAT, Defender for Cloud Apps ADALLOM_STANDALONE, ATA, standalone MDO ATP_ENTERPRISE/THREAT_INTELLIGENCE) is still assessed under the 'zero workload activity = waste' premise - the exact bug class the 2026-07-09 Entra P1 fix (this file's own comment, lines 34-41) acknowledges for hybrid/on-prem-mailbox tenants.**
  - Branch: identity-only license suppression guard (which paid SKUs count as 'no workloads expected')
  - Code: `scenarios/050-NoActivity.ps1:42-50`
  - Evidence: Lines 42-45 hardcode only AAD_PREMIUM(_P2)/ENTRA_ID_GOVERNANCE/ENTRA_SUITE/EMS(PREMIUM)/ITP(...); line 49-50 lets any other paid SKU through. An MDE-only or Intune-user-license-only holder with a recent sign-in would even reach the E1 comparison (line 176) - a productivity-suite comparison for a security-only license class. 028-DeviceAccount only absorbs the INTUNE_A_D device-shape case, not user-based INTUNE_A or MDE-only humans. No such firing is visible in the reference tenant (3 NO_ACTIVITY hits, all EUR 72.36/yr), so this is population-dependent.
  - Suggested direction: Extend the set to the security/management-only paid standalones (or derive 'grants no M365 workload' from tenant.SkuData planCapabilities instead of a hardcoded list), keeping 030/040 as the catch for genuinely unused holders.

### 111. [MEDIUM] 050-NoActivity -- NO_ACTIVITY (relevance)

- [ ] **The only branch that actually fired on the reference tenant (all 3 hits) renders a non-actionable sentence - 'The current license may warrant further review' - with no stated reason the right-size option was dropped and no concrete option, and its 'no workload activity ... but user has recent activity' phrasing reads self-contradictory until the parenthetical clarifies the 'activity' is only an Entra sign-in.**
  - Branch: standard right-size fallback (recent sign-in, netSave<=0, savings=0)
  - Code: `scenarios/050-NoActivity.ps1:179-183 (text at 180)`
  - Evidence: All three real samples are the line-180 fallback (EUR 72.36/yr = ~6.03/mo, below the E1-plus-add-ons floor, so netSave<=0). The reader is told neither why nothing is proposed (the license is already cheaper than the E1 comparison target) nor what to review (e.g. whether the recent sign-ins are federated SSO into non-M365 apps, or whether the license can be reclaimed if genuinely unused). Per the rubric, a savings=0 informational branch must say something actionable; this one is pure noise in the deliverable.
  - Real sample: > No M365 workload activity detected, but user has recent activity (last Entra sign-in 2 days ago). The current license may warrant further review. Annual cost: €72,36
  - Suggested direction: State the reason and the remaining option explicitly, e.g. 'the current license already costs less than the smallest right-size target, so review whether the recent sign-ins reflect real use (they may be SSO into non-M365 apps) or whether the license can be reclaimed', and consider 'recent sign-in' instead of 'recent activity' in the lead sentence.

### 112. [MEDIUM] 060-AdminReview -- ADMIN_REVIEW (metrics)

- [ ] **'(no recent activations on record)' implies an activation-history lookback window, but PimActiveRoles is a point-in-time snapshot of currently-Activated role assignment instances, so an admin who elevates via PIM regularly but was not elevated at collection time is falsely described as having no recent activations.**
  - Branch: pimNote: PIM-eligible WITH a PIM license (third elseif)
  - Code: `scenarios/060-AdminReview.ps1:45-46 (source semantics: modules/EntraCollection.psm1:90-96)`
  - Evidence: EntraCollection.psm1:90-96 builds PimActiveRoles from roleAssignmentScheduleInstances filtered to assignmentType -eq 'Activated' -- Graph returns only CURRENT instances, and PIM activations expire after hours. There is no 'record' of recent activations being consulted; a daily PIM user scanned outside an elevation window reads a confident negative that is untrue. The advisory direction ('retain Entra ID P2 if elevation is still expected') stays safe, but the quoted metric does not mean what the sentence implies.
  - Suggested direction: Reword to reflect the snapshot: e.g. 'PIM-eligible (not elevated at the time of this scan)' instead of 'no recent activations on record'. Same nuance applies to 'PIM activations detected' in the first two branches (means: currently elevated), which reads acceptably but could say 'active PIM elevation detected'.

### 113. [MEDIUM] 060-AdminReview -- ADMIN_REVIEW (relevance)

- [ ] **The low-priv branch presumes the flagged account is a separate, dedicated admin identity ('rather than maintain a separate licensed admin identity') with a paired primary account, but nothing verifies that; the only real fired sample is a Copilot + Business Standard daily-driver profile where 'fold low-priv roles into the user's primary account' is incoherent because this likely IS the primary account.**
  - Branch: low-priv admin base rec
  - Code: `scenarios/060-AdminReview.ps1:69-70`
  - Evidence: A user assigned Microsoft Copilot for Microsoft 365 and Business Standard is almost certainly the person's working account, not a secondary admin identity -- the advice to consolidate into 'the user's primary account' then points at the account itself. It is also the only branch without a 'consider/review' hedge ('Common pattern is to fold...' states the action as settled practice).
  - Real sample: > Admin account (1 low-priv role) holds Power Automate per user plan, Microsoft Copilot for Microsoft 365, Microsoft 365 Business Standard. Common pattern is to fold low-priv roles into the user's primary account rather than maintain a separate licensed admin identity. PIM-eligible role assignments detected but the user does not hold a PIM-licensed SKU (Entra ID P2, Entra ID Governance, or Entra Suite) -- the eligible assignments cannot be activated and may be stale.
  - Suggested direction: Hedge and cover both account shapes: e.g. 'If this is a dedicated admin identity, consider whether the low-priv roles could sit on the user's primary account instead of maintaining a separately licensed account.' -- which is a no-op read when the account is already the primary.

### 114. [MEDIUM] 070-DuplicateDetection -- DUPLICATE (wording)

- [ ] **When first-parent-wins attribution assigns a standalone to a suite that the same sentence then flags as removable, the customer is told 'Entra ID P1 (included in EMS E3)' and 'EMS E3 (fully covered by M365 E3)' side by side, with no statement that P1 remains covered by M365 E3 after EMS E3 is dropped.**
  - Branch: Base rec, multi-hit join where a covered SKU's cited covering suite is itself flagged for removal in the same sentence
  - Code: `scenarios/070-DuplicateDetection.ps1:37,60,78,98`
  - Evidence: Real rendered sample from the reference tenant shows exactly this chain. The advice is actually safe -- Pass 2 (lines 66-76) only flags EMS E3 after proving every EMS component (including AAD_PREMIUM) is in M365 E3's enabled set, so coverage is transitive -- but the prose anchors P1's redundancy to the SKU being removed. A careful reader can conclude they must keep EMS E3 to keep P1 covered (undoing 124.80 of the 197.16 quoted), or hesitate on both removals. The attribution comes from iteration order (line 37: whichever parent suite appears first in SkuList claims the hit at line 60), not from the most durable covering suite.
  - Real sample: > Redundant with suite: Microsoft Entra ID P1 (included in Enterprise Mobility + Security E3); Enterprise Mobility + Security E3 (fully covered by Microsoft 365 E3). The redundant SKU(s) may be candidates for removal. Annual overlap cost: €197,16
  - Suggested direction: When the covering suite for hit X is itself in $alreadyFlagged (or ends the loop flagged), re-attribute X to the surviving top-level suite ('included in Microsoft 365 E3') or append a clause such 'coverage for the included licenses is retained by Microsoft 365 E3 after removal'.

### 115. [MEDIUM] 080-FrontlinePipeline -- FRONTLINE (license-logic)

- [ ] **The note claims manager/leader analytics are 'available in E3/E5', but per Microsoft Learn manager/leader insights require the Viva Insights add-on (or a Copilot license) and are NOT included in E3/E5 -- the downgrade differentiator is false, and the parenthetical also parses ambiguously.**
  - Branch: standard rec -- unconditional Viva Insights note (all non-F1 targets)
  - Code: `scenarios/080-FrontlinePipeline.ps1:190-192`
  - Evidence: Line 191: 'F3 Viva Insights limited to personal insights only (no manager/leader analytics available in E3/E5)'. Microsoft Learn (Viva Insights environment requirements / license assignment) states manager, leader, and advanced insights require 'applicable Viva Insights licensing' as an add-on; E3/E5 include only personal-insights service plans. So E3/E5 users have no manager/leader analytics to lose either, making this note noise that overstates what the downgrade gives up. Secondarily, the parenthetical literally reads as 'no manager/leader analytics [are] available in E3/E5' -- the opposite of its (incorrect) intent, the same ambiguity bug class as the rubric's sign-in example.
  - Suggested direction: Drop the note, or reword to the true delta if one exists after checking the Viva service description (e.g. premium personal-insights features included with E5-tier plans).

### 116. [MEDIUM] 082-FrontlineComplianceBreach -- FRONTLINE_COMPLIANCE (metrics)

- [ ] **The rec quotes a cumulative, lifetime activation device count as if it evidenced an ongoing licensing violation (Confidence 'High', Tier 3), but the activations report is not ReportPeriod-scoped and its 'Last Activated Date' column (which the scenario never reads) may show the activation predates the F-series assignment - e.g. a residual activation from a former E3 that has since dropped to reduced-functionality mode.**
  - Branch: single rec branch - activation count quoted as evidence of a current breach
  - Code: `scenarios/082-FrontlineComplianceBreach.ps1:45-57, :62-63`
  - Evidence: Verified via Microsoft Learn: getOffice365ActivationsUserDetail column 5 is 'Last Activated Date' and the report describes users who 'activated their Office subscription on at least one device' - a cumulative state, not activity within the audit window. Lines 45-56 sum Windows+Mac counts without any recency check, and the text 'user has N desktop Office activation(s)' plus Confidence='High' asserts a present-tense breach the data does not date. Notably, sibling 080-FrontlinePipeline actively creates this exact population (E3-to-F downgrades of users with an old activation), and the scenario fired 0/3296 in the reference tenant, so no real sample tempers this.
  - Suggested direction: Surface 'Last Activated Date' in the rec text (e.g. 'last activated <date> -- verify whether desktop Office is still in use') and consider demoting to Review when the last activation predates a plausible license-change window.

### 117. [MEDIUM] 085-SuiteInversion -- SUITE_INVERSION (relevance)

- [ ] **No materiality floor on the delta: a real user fired a High-confidence, savings-bearing Tier-2 rec recommending a whole-suite E3->E5 migration for EUR 0.53/mo (EUR 6.36/yr).**
  - Branch: delta>0 savings branch
  - Code: `scenarios/085-SuiteInversion.ps1:44,54`
  - Evidence: Line 44 gates only on `$delta -gt 0`; line 54 stamps Confidence='High' unconditionally. A suite migration (procurement change, plan re-provisioning, feature-delta review) for EUR 6.36/yr is effort-negative advice a consultant would not put in a report, and disproportionate to the 'High' confidence/Tier-2 savings framing. Worse, because SUITE_INVERSION is savings-bearing, sibling scenarios defer to it (per this repo's deference design), so a EUR 6.36/yr finding can suppress or outrank materially larger findings on the same user -- that knock-on lives in the sibling files and needs cross-check.
  - Real sample: > Has Microsoft 365 E3 + 2 E5-included add-on(s) (Microsoft Teams Phone Standard; Power BI Pro) totalling €58,49/mo. Full M365 E5 costs €57,96/mo -- upgrading to M365 E5 saves €0,53/mo (€6,36/yr).
  - Suggested direction: Add a minimum-delta threshold (e.g. route deltas below ~EUR 2-3/mo into the savings-0 E5_CONSOLIDATION wording, or demote to Confidence='Review').

### 118. [MEDIUM] 090-TeamsUnbundling -- TEAMS_UNBUNDLING (relevance)

- [ ] **The savings=0 fallback text ('The equivalent Without Teams SKU may be an option.') cannot distinguish its two trigger causes: when the target SKU is merely unpriced the hedge is fine, but when tuDelta <= 0 (the no-Teams variant costs the same or more) the text still suggests the switch, which offers the customer zero benefit while stripping a workload -- pointless-at-best advice with no price context, held-SKU name, or explanation of why no savings figure appears.**
  - Branch: fallback branch (target unpriced OR delta <= 0)
  - Code: `scenarios/090-TeamsUnbundling.ps1:63,66-68`
  - Evidence: Line 63 gates the priced branch on ($tuDelta -gt 0 -and $tuNoTeamsPrice -gt 0); everything else -- including a priced-but-not-cheaper no-Teams variant -- falls into the generic line 67 text, which names neither the held SKU nor either price. The branch never fired in the reference tenant (all 5 samples are the priced branch), so the text has had no real-world scrutiny.
  - Suggested direction: Split the fallback: unpriced target -> keep the hedge but name the held SKU and add a 'verify current pricing' note; delta <= 0 -> either stay silent or state explicitly that the without-Teams variant offers no cost advantage at current pricing.

### 119. [MEDIUM] 091-TeamsStandaloneShelfware -- TEAMS_STANDALONE_SHELFWARE (wording)

- [ ] **The action sentence 'review whether Teams is genuinely needed before reclaiming' points the consultant's follow-up at the wrong workload -- zero Teams activity is the already-established evidence; the unresolved question is whether the bundled mailbox/web/file usage must be preserved (or covered by a cheaper alternative).**
  - Branch: bundled-activity else-branch (Tier 2 / Review / savings=0)
  - Code: `scenarios/091-TeamsStandaloneShelfware.ps1:51`
  - Evidence: The branch fires precisely because TeamsTotal is 0 (gate at line 35), so 'whether Teams is genuinely needed' is the one question the data has already answered. The blocking question the reader must actually resolve is the bundled-workload usage. No alternative preserving that usage is named either (a standalone Exchange plan mention is deliberately descoped per the repo's no-Kiosk-price-row decision, which is acceptable, but the review question can still target the right workload without pricing).
  - Real sample: > ...Full removal would also remove mailbox/web/file access -- review whether Teams is genuinely needed before reclaiming. Annual cost: EUR y.yy (template; tag never fired in reference tenant)
  - Suggested direction: Reword to aim the review at the bundled usage, e.g. '...review whether the mailbox/web/file usage on this account must be preserved (for example via an alternative license) before reclaiming' -- keeps advisory tone and directs the consultant to the actual open question.

### 120. [MEDIUM] 100-CopilotAdoption -- COPILOT_ACTIVE (wording)

- [ ] **The raw report column header 'Copilot Chat Last Activity Date' leaks verbatim into the customer-facing app list because the app-name cleanup regex requires a leading space before 'Copilot' that this column does not have.**
  - Branch: ACTIVE informational trail (copilotActive true)
  - Code: `scenarios/100-CopilotAdoption.ps1:85,92,116`
  - Evidence: Line 92 strips ' Copilot Last Activity Date' (leading space) then 'Microsoft '; the column 'Copilot Chat Last Activity Date' (line 85) contains neither pattern, so the full header survives. All 5 real samples show it: the most-fired tag of the scenario (52 of 3,296 users) renders a date-column name inside a list of app names, reading like data corruption in the flagship deliverable.
  - Real sample: > M365 Copilot license assigned, active in: Copilot Chat Last Activity Date, Excel, Outlook, PowerPoint, Teams, Word. Monitor adoption depth for ROI.
  - Suggested direction: After the existing replace, also strip a trailing ' Last Activity Date' (or special-case the Chat column) so it renders as 'Copilot Chat'.
  - Severity: reviewer said HIGH, verifier corrected to MEDIUM

### 121. [MEDIUM] 100-CopilotAdoption -- COPILOT_STUDIO (license-logic)

- [ ] **'Monitor via Teams admin center' points the customer at the wrong admin surface -- Copilot Studio usage/capacity is monitored in the Power Platform admin center (Licensing > Copilot Studio) and Copilot Studio's own analytics, not the Teams admin center.**
  - Branch: Copilot Studio with sign-in activity (informational)
  - Code: `scenarios/100-CopilotAdoption.ps1:228`
  - Evidence: Microsoft Learn ('Manage Copilot Studio credits and capacity', 'Microsoft 365 Copilot reporting options for admins') places all Copilot Studio consumption and agent analytics in the Power Platform admin center and Copilot Studio; the Teams admin center has no Copilot Studio monitoring role. An admin following this advice will not find the data. Tag never fired in the reference tenant, but the text is wrong whenever it does.
  - Suggested direction: Replace with 'Monitor via the Power Platform admin center (Licensing > Copilot Studio) or Copilot Studio analytics.'

### 122. [MEDIUM] 105-TeamsPhone -- TEAMS_PHONE_RIGHTSIZE (wording)

- [ ] **'Teams Shared Space' is not a Microsoft product name -- Learn, the repo's own SKU map, and the remediation deliverable all call MCOCAP '(Microsoft) Teams Shared Devices', so the dashboard and the remediation plan name different products for the same action.**
  - Branch: Non-human MCOEV right-size -- product naming in rec text
  - Code: `scenarios/105-TeamsPhone.ps1:35`
  - Evidence: Microsoft Learn licensing-service-plan-reference: MCOCAP = 'Microsoft Teams Shared Devices' (verified this review); M365SkuData.json:58 has the same; remediation/RemediationActions.json:67 step text says 'swap Teams Phone (MCOEV) for Teams Shared Devices (MCOCAP)'. Line 35 hardcodes the invented 'Teams Shared Space' instead of using Resolve-SkuFriendlyName, and tests/Scenarios.Tests.ps1:7442-7451 ('FIX2') asserts the text must say 'Teams Shared Space' and must NOT say 'Teams Shared Devices', locking the wrong name in. Violates the SKU-naming source-of-truth rule (never invent names).
  - Suggested direction: Use Resolve-SkuFriendlyName 'MCOCAP' (single source of truth) and update/remove the FIX2 test assertion; confirm why FIX2 renamed it before reverting (git history of Scenarios.Tests.ps1:7442).

### 123. [MEDIUM] 105-TeamsPhone -- CALLING_PLAN_SHELFWARE (metrics)

- [ ] **With -ReportPeriod D180 (valid per the orchestrator's ValidateSet) the text claims '0 PSTN calls in D180' while the PSTN collection window is capped at 90 days, overstating the observation window by half.**
  - Branch: PSTN basis on a non-default D180 run
  - Code: `scenarios/105-TeamsPhone.ps1:57, 72, 91`
  - Evidence: Line 57 takes $reportPeriod verbatim from tenant config and line 91 renders '0 $callBasis in $reportPeriod'; M365-LOA-v08.ps1:52 allows D180; per the PstnCollection design (Get-PstnCallWindow, 'capped at the 90-day query limit'), getPstnCalls is only queried for ~90 days regardless. The raw 'D90' token itself is house style across sibling scenarios (090/095/220/270), so only the PSTN-basis window mismatch is flagged, not the token format. The fallback 'Teams calls' basis is unaffected (activity reports genuinely honor D180).
  - Suggested direction: When the PSTN basis is used, render the actual PSTN window (min of ReportPeriod and 90 days), e.g. '0 PSTN calls in the last 90 days'; 106-PstnCallingPlanRightsize.ps1:79 shares this pattern and should be checked in the same pass.

### 124. [MEDIUM] 105-TeamsPhone -- TEAMS_PHONE (relevance)

- [ ] **The branch fires its paid-SKU-oriented review text on holders of the free 'Microsoft Teams Phone Resource Account' license (PHONESYSTEM_VIRTUALUSER), for whom Teams Phone without a per-user calling plan is the normal, correctly licensed auto-attendant/call-queue configuration with zero cost to optimize.**
  - Branch: Teams Phone without calling plan (base rec) -- free resource-account license holders
  - Code: `scenarios/105-TeamsPhone.ps1:42-44 (set membership at modules/Helpers.psm1:665-667)`
  - Evidence: PHONESYSTEM_VIRTUALUSER is in teamsPhoneSkus (modules/Helpers.psm1:666) and Learn confirms it is the zero-cost license 'for voice applications like Auto Attendants and Call Queues'. An enabled resource account holding it passes the guards at lines 8-9 and is neither shared-mailbox nor room, so line 42 fires and the customer sees a license-review item for a EUR 0.00 license whose no-calling-plan state is by design -- classic 'premise cannot apply to this license class' noise that dilutes the 22 identical firings in the reference tenant.
  - Real sample: > Teams Phone SKU assigned but no Microsoft Calling Plan detected. If using Direct Routing, Operator Connect, or Teams Phone Mobile, this is valid. If no PSTN route is configured, review with the Teams administrator.
  - Suggested direction: Exclude PHONESYSTEM_VIRTUALUSER (and GOV/Faculty variants if ever added) from this branch, or give resource accounts their own wording acknowledging the expected configuration; cross-check whether reference-tenant firings are dominated by resource accounts before tuning further.

### 125. [MEDIUM] 106-PstnCallingPlanRightsize -- PSTN_RIGHTSIZE (license-logic)

- [ ] **The downgrade advice omits that Calling Plan minutes are pooled tenant-wide per plan type: removing this MCOPSTN2 seat also removes its international minutes from the shared pool that OTHER MCOPSTN2 holders draw on, which can push active international callers into Communications Credits overage.**
  - Branch: priced downgrade branch (and unpriced branch) advice text
  - Code: `scenarios/106-PstnCallingPlanRightsize.ps1:89,94`
  - Evidence: Lines 89/94 present the downgrade purely as a per-user decision ('review whether this user needs to place international calls'). Microsoft Learn (Teams PSTN usage report, Capability column) confirms pooling is the norm — MCOPSTN8 is called out as 'not pooled across users like the other calling plans are', i.e. MCOPSTN1/MCOPSTN2 minutes pool at tenant level. For a tenant whose international callers rely on pool headroom contributed by domestic-only seats, the per-user framing understates the tenant-level impact. The user's own observed usage IS covered by MCOPSTN1 (equal domestic allotment), so the advice is not wrong — it is incomplete at consultant grade.
  - Suggested direction: Append a short caveat: 'Note: calling plan minutes are pooled across users of the same plan -- confirm remaining international-plan holders retain sufficient pooled international minutes before downgrading.'

### 126. [MEDIUM] 115-OverlappingLicense -- OVERLAPPING (wording)

- [ ] **The parenthetical group list is the user's ENTIRE license-group list, not the group(s) that actually assign the duplicated SKU, so on any multi-group user the text misattributes the overlap to groups that have nothing to do with it.**
  - Branch: direct+group overlap hygiene note (base rec)
  - Code: `scenarios/115-OverlappingLicense.ps1:20`
  - Evidence: Line 20 interpolates $ctx.LicenseGroups into '...assigned both directly and via group ($($ctx.LicenseGroups))'. I inspected modules\UserContext.psm1: lines 457-460 add EVERY group that assigns ANY SKU to $groupNames, and line 482 joins them all into ctx.LicenseGroups — there is no filtering to the overlapping SKU's assigning group(s). A user holding EMS E3 direct+via 'Group-B' who is ALSO in 'Group-A' (assigning E3) would read 'Enterprise Mobility + Security E3 assigned both directly and via group (Group-A; Group-B)', implying both groups assign EMS E3. The advice ('remove the direct assignment') then points the admin at the wrong group to verify. The single real sample happens to be a one-group user, so it rendered correctly by luck. When multiple SKUs overlap, all are lumped against one undifferentiated group list with no per-SKU pairing.
  - Real sample: > Enterprise Mobility + Security E3 assigned both directly and via group (Group-B). No cost impact (Microsoft deduplicates). Removing the direct assignment would simplify administration -- verify the direct assignment doesn't enable service plans the group assignment disables before removing it.
  - Suggested direction: Track the assigning group name per overlapping SKU during the UserContext overlap pass (the assignedBy id is in hand at UserContext.psm1:457-459) and render only the group(s) that assign the duplicated SKU, e.g. 'assigned both directly and via group X' per SKU, or fall back to 'via group-based licensing' when the specific group is not resolvable.

### 127. [MEDIUM] 125-GuestReview -- GUEST_REVIEW (metrics)

- [ ] **The branch asserts 'no mailbox ... or Defender for Office 365 dependencies detected' as High-confidence fact without gating on whether the EXO/MDO sources were ever collected - in a -SkipEXO run (or failed EXO connection) every guest reads as dependency-free and gets full-cost High-confidence removal on unmeasured data.**
  - Branch: no-dependency full-removal branch ('No mailbox, Conditional Access, or Defender for Office 365 dependencies detected')
  - Code: `scenarios/125-GuestReview.ps1:7,26-28,120-127`
  - Evidence: hasMailbox (line 28) reads ctx.MailboxType, populated only from Get-EXOMailbox under $exoConnected (SkuInventory.psm1:653-661); hasMDO (line 27) reads MdoCoverageNonBuiltIn from ExoCollection data. DependsOn=@() (line 7) and the Evaluate block never consults tenant.ExoConnected or tenant.MdoCoverageChecked, both of which exist in TenantContext. Rubric: zero-counts may only be asserted as fact when the source loaded; unverifiable branches should demote to Review with a verify note.
  - Suggested direction: When tenant.ExoConnected/MdoCoverageChecked is false, soften 'detected' wording to note the mailbox/MDO dimension was not assessed and demote the removal branch to Confidence='Review'.

### 128. [MEDIUM] 125-GuestReview -- GUEST_REVIEW (license-logic)

- [ ] **The alternative stack presents Entra ID P1 (and MDO P1) as per-guest monthly licenses to assign in place of the current license, but guest CA licensing is tenant-level - the legacy 1:5 B2B allowance (which the tool itself models as B2bGuestsCovered) or Entra External ID MAU-based billing (first 50,000 MAU/month free) - so the quoted replacement cost, and therefore the 'Potential savings' figure, models a mechanism Microsoft does not use for guests.**
  - Branch: alt-stack CA leg + CA context note ('requires Entra ID P1')
  - Code: `scenarios/125-GuestReview.ps1:46,72-81,94-98`
  - Evidence: Lines 72-75 add AAD_PREMIUM at full per-seat price into $altMonthly and render 'replacing with: Entra ID P1 (EUR x/mo)'; line 46 says '(requires Entra ID P1)'. SkuInventory.psm1:596-602 shows B2bGuestsCovered is the guests-per-member ratio - when that ratio is exceeded, the realistic remediation is additional tenant P1 seats or MAU billing, not a P1 seat assigned to this guest. The MDO P1 leg (lines 77-81) has the same per-guest-assignment framing. Branch fired 0 users on the reference tenant and carries Confidence='Review', limiting exposure.
  - Suggested direction: Reword the CA leg to describe tenant-level coverage options (B2B allowance headroom or External ID MAU billing) rather than pricing a per-guest P1 assignment into the swap stack; keep the per-guest EXO P1 leg, which is genuinely per-user.

### 129. [MEDIUM] 135-ForwardingMailbox -- FORWARDING_MAILBOX (license-logic)

- [ ] **The dormant branch offers 'Converting to a free Mail Contact or shared mailbox' with full-AnnualCost savings but ignores mailbox size and archive status: a shared mailbox over 50 GB (or with an archive) still requires a paid license, so that option does not deliver the quoted reclaim; and in copy mode ($fwdMode='copy') the Mail Contact path deletes the retained mail history with no data-retention caveat unless litigation hold happens to be set.**
  - Branch: dormant/no-sign-in branch, external target ('Mail Contact or shared mailbox' options)
  - Code: `scenarios/135-ForwardingMailbox.ps1:29,66,73,75-76`
  - Evidence: Line 73 renders 'Converting to a free Mail Contact or shared mailbox is an option.' next to 'Annual cost: EUR X' with $rec.Savings = full AnnualCost (line 66/76). The branch fires in copy mode (DeliverAndForward=true, line 29), where the mailbox is accumulating mail, yet neither ctx.MailboxSizeMB nor archive status qualifies the shared-mailbox option -- the rubric explicitly lists 'mailbox size vs target quota' as required coverage, and sibling 020-SharedMailbox has a dedicated >50 GB sub-case for exactly this reason. The only data-loss caveat is the litigation-hold note (line 56).
  - Suggested direction: Qualify the shared-mailbox option with the 50 GB ceiling (and archive presence) using ctx.MailboxSizeMB/ctx.HasArchiveMailbox, and add a one-clause data-retention caveat to the Mail Contact option when the mailbox operates in copy mode.

### 130. [MEDIUM] 135-ForwardingMailbox -- FORWARDING_MAILBOX (metrics)

- [ ] **'low exchange activity (N emails)' quotes the aggregate EmailTotal without distinguishing sent mail -- on a forward-only mailbox (no local delivery) nonzero activity is most plausibly outbound sends or reads, which a Mail Contact cannot replace, so the number as quoted understates the strongest counter-signal to the very conversion being suggested; 'exchange' is also lowercased where the product name is meant.**
  - Branch: low-email forward-only branch (metric wording)
  - Code: `scenarios/135-ForwardingMailbox.ps1:80,83`
  - Evidence: Line 83 renders 'with low exchange activity ($($ctx.EmailTotal) emails)' followed immediately by 'Converting to a free Mail Contact is an option.' A mailbox with EmailIntensity 'Low' can still have up to ~49 emails in the window; if those are sends, the mailbox is actively used as a sending identity and a Mail Contact (receive/relay only) breaks that workflow -- yet the text presents the aggregate as supporting evidence for the conversion. Sibling 040-Dormant already splits EmailSend vs EmailReceive for exactly this kind of judgement.
  - Suggested direction: Quote the send/receive split (ctx.EmailSend / ctx.EmailReceive) instead of the bare total, and when sends are nonzero note that a Mail Contact cannot send mail; capitalize 'Exchange' or use 'email activity'. Cross-check EmailTotal's composition (send+receive+read) in UserContext.psm1.

### 131. [MEDIUM] 140-SecurityGap -- SECURITY_GAP (license-logic)

- [ ] **'Includes no endpoint or email threat protection' overstates the gap: every Business Basic/Standard mailbox carries baseline Exchange Online Protection (anti-spam, anti-malware, basic anti-phishing), so the factually defensible claim is 'no ADVANCED threat protection (no Defender for Office 365, no endpoint protection)' -- a security-literate customer admin can dispute the report's accuracy as written.**
  - Branch: base rec -- opening premise sentence
  - Code: `scenarios/140-SecurityGap.ps1:42`
  - Evidence: EOP is included with all Exchange Online mailboxes (Microsoft positions MDO P1/P2 as layers on top of the EOP baseline); Business Basic and Standard both include Exchange Online Plan 1. The sample text asserts a blanket absence of email threat protection for 203 users whose mail is in fact EOP-filtered.
  - Real sample: > Microsoft 365 Business Standard includes no endpoint or email threat protection.
  - Suggested direction: Reword to 'includes no advanced threat protection beyond baseline Exchange Online Protection -- no Defender for Office 365 and no endpoint protection'.

### 132. [MEDIUM] 140-SecurityGap -- SECURITY_GAP (relevance)

- [ ] **203 users (6.2% of the reference tenant) receive byte-identical boilerplate with zero per-user evidence, zero cost figures (ComplianceCost=0, Savings=0), and a 40-word tangential note about a Business-Premium-only suite add-on -- pure security-upsell framing that sits in tension with this file's own rewrite rationale ('An LOA is about right-sizing and reclaim, not security upsell', the stated reason DEFENDER_REVIEW's 658-firing noise was eliminated).**
  - Branch: base rec -- firing population and evidence content
  - Code: `scenarios/140-SecurityGap.ps1:34-45 (rationale contradiction: 50-53)`
  - Evidence: Evidence pack: usersFired=203, both samples identical modulo the SKU name join. The branch quotes no per-user signal (no device, mailbox, or usage datum) and quantifies neither option, so the consultant report carries 203 interchangeable rows a reader cannot prioritize; the trailing 'Microsoft Defender Suite for Business Premium add-on' note is only relevant to someone already committed to option (1).
  - Real sample: > Microsoft 365 Business Standard includes no endpoint or email threat protection. Options: (1) upgrade to Microsoft 365 Business Premium... or (2) add standalone Defender for Business. Note: the Microsoft Defender Suite for Business Premium add-on... requires Business Premium as the base license...
  - Suggested direction: Either add a per-user qualifier (e.g. active mailbox/device usage) and the monthly cost of each option to make individual rows actionable, or roll the finding up to a single tenant-level summary line; consider dropping the Defender-Suite-prerequisite note from the per-user text.

### 133. [MEDIUM] 142-ComplianceCoverageReview -- COMPLIANCE_COVERAGE (license-logic)

- [ ] **The E3 branch's admission gate requires the user to have NO DLP capability at all, yet its rendered text asserts 'E3 already includes DLP for Exchange, SharePoint, and OneDrive' -- so the branch is unreachable for every correctly-modeled E3 user (its own described audience) and can only render for users whose E3-variant partnumber is missing from planCapabilities, in which case the text contradicts the very condition that fired it.**
  - Branch: E3 branch (else-branch, $onE3 = true)
  - Code: `scenarios/142-ComplianceCoverageReview.ps1:37-40,51,58`
  - Evidence: Gate at lines 37-40 returns null when $caps['DLP'] -eq $true. I verified M365SkuData.json: ENTERPRISEPACK (line 852) and SPE_E3 (line 1214) both carry DLP=true and DlpEmailFiles=true (plus MdoP1=true after the July 2026 flip), so every modeled E3-family holder is suppressed at the Purview gate before reaching line 58. The text at line 58 is written for exactly that suppressed population ('has E3 DLP, lacks E5-exclusive Purview'). The only way to render it is via a prefix-matched variant (line 51 regex '^...Microsoft_365_E3') absent from planCapabilities, where the engine just determined the user lacks DLP while the sentence tells the customer they have it. Evidence pack: 0 of 3,296 users fired -- consistent with a dead intended branch.
  - Suggested direction: Split the Purview gate per audience: for the E3 branch, gate on absence of the E5-exclusive capabilities the text actually lists (AIPPlan2/eDiscoveryPremium/InsiderRisk/EndpointDlp/DlpTeams) instead of absence of baseline DLP, so the branch reaches the population its second sentence describes; verify how Build-UserContext unions Capabilities across co-held SKUs before changing the gate.
  - Severity: reviewer said HIGH, verifier corrected to MEDIUM

### 134. [MEDIUM] 142-ComplianceCoverageReview -- COMPLIANCE_COVERAGE (relevance)

- [ ] **The Business branch is the same 'no target SKU and no per-user data signal' upsell scaffolding the file's own comment says was suppressed: it names only generic 'Microsoft Purview add-ons' and fires purely on license shape with zero user-level evidence.**
  - Branch: Business branch ($onBusiness = true)
  - Code: `scenarios/142-ComplianceCoverageReview.ps1:42-47,50,56`
  - Evidence: Comment at lines 42-47 justifies removing the old generic fallback because it 'had no target SKU and no per-user data signal -- pure upsell scaffolding, contrary to the LOA's reclaim-not-upsell philosophy', and claims the surviving branches fire 'Only ... when a concrete SKU target exists'. But line 56's text ('Consider Microsoft Purview add-ons if data protection requirements apply to this user') names no concrete SKU and quotes no per-user signal (no sharing volume, email volume, or data-handling indicator) -- the same defect, merely scoped to Business SKUs. Sibling 285-PurviewUnderutilized demonstrates the house pattern of embedding per-user activity/risk signals in Purview prose. Fired 0/3296 in the reference tenant, so no live noise observed, but any future fire is an unactionable hedge.
  - Suggested direction: Either name a concrete target for the reachable Business population (Business Basic/Standard + Defender add-on) and/or condition the rec on a per-user data signal (e.g. external sharing count, mailbox volume) so the 'if data protection requirements apply' hedge is backed by evidence -- or fold this population into the suppression rationale at lines 42-47.

### 135. [MEDIUM] 142-ComplianceCoverageReview -- COMPLIANCE_COVERAGE (relevance)

- [ ] **The suppression list that implements the file's own 'no upsell noise on top of a Tier-1 removal rec' rationale misses AUTOMATION_ACCOUNT (which 030/040 emit INSTEAD OF NEVER_SIGNED_IN/DORMANT) and GUEST_REVIEW (125's Tier-1 guest reclaim), so exactly the stacking the comment forbids can still occur.**
  - Branch: top-of-Evaluate suppression gate (both text branches)
  - Code: `scenarios/142-ComplianceCoverageReview.ps1:21-28`
  - Evidence: Lines 21-24 state the intent: 'Telling a never-signed-in or dormant user "you have security but no Purview" is upsell noise on top of a Tier-1 removal rec'. Lines 25-28 check NEVER_SIGNED_IN/DORMANT/NO_ACTIVITY/BACKGROUND_SYNC/DISABLED_ACCOUNT/STALE_SIGNIN -- but per the documented sub-tag behavior, a dormant automation-shaped account carries AUTOMATION_ACCOUNT instead of DORMANT, so it passes this gate (DORMANT_ADMIN is incidentally covered by the IsAdmin exit at line 17; AUTOMATION_ACCOUNT is not). Likewise a licensed guest already flagged Tier-1 by 125-GuestReview (Priority 125 < 142) would receive a 'consider Purview add-ons' rec on top of the reclaim. This is the same known suppression-list gap CLAUDE.md tracks for 090/280/273.
  - Suggested direction: Add AUTOMATION_ACCOUNT and GUEST_REVIEW to the priorResults suppression list (verify first whether 030 emits AUTOMATION_ACCOUNT alongside or instead of NEVER_SIGNED_IN, and whether guests can reach line 30 at all via an earlier guest guard).

### 136. [MEDIUM] 145-BusinessDowngrade -- BIZ_DOWNGRADE (license-logic)

- [ ] **The text presents desktop apps as the only thing lost in a Standard-to-Basic downgrade, but Business Standard also carries entitlements invisible to activity reports (Teams webinar hosting with attendee registration/reporting, Clipchamp, Loop workspaces) and no verify-caveat is given.**
  - Branch: main downgrade rec — downgrade-impact disclosure
  - Code: `scenarios/145-BusinessDowngrade.ps1:51-52`
  - Evidence: Line 51 frames the entire justification on '(no desktop)' and quotes only email/Teams/OneDrive counts; none of the other Standard-over-Basic deltas are measurable from the Graph usage reports this scenario reads, yet the rec carries Confidence='Medium' with booked savings and no 'verify webinar/Clipchamp dependency' note. Sibling scenario 050 sets the house pattern of adding an explicit caveat for report-invisible workloads (Power Platform / Copilot web chat). The heavy-Teams profile of the real flagged users (3589-5846 Teams actions) makes webinar hosting a plausible dependency for precisely this population.
  - Real sample: > Has Microsoft 365 Business Standard (€12,10/mo) but uses only web/mobile apps (no desktop). Activity: 5846 Teams actions, 746 OneDrive actions. A downgrade to Business Basic (€6,03/mo) may be worth considering. Savings: €6,07/mo (€72,84/yr).
  - Suggested direction: Append a short caveat sentence to the rec text, e.g. 'Business Standard also includes webinar hosting, Clipchamp and Loop workspaces, which are not visible in usage reports -- verify no dependency before downgrading.'

### 137. [MEDIUM] 150-CloudPcUtilization -- CPC_PREREQUISITE (license-logic)

- [ ] **The Tier-3 compliance-gap rec names the missing prerequisite licenses but attaches no compliance cost, unlike sibling Tier-3 scenarios that price the remediation -- the customer sees a licensing violation with zero financial dimension.**
  - Branch: Windows 365 Enterprise prerequisite gap (Tier 3 compliance)
  - Code: `scenarios/150-CloudPcUtilization.ps1:36-43`
  - Evidence: Lines 36-43: the rec lists 'Microsoft Intune, Entra ID P1, Windows 10/11 Enterprise' as missing (all three have standalone pricing rows in M365SkuPricing.csv, and the named bundles are priced) yet emits only Savings=0 with no ComplianceCost, while the tool's Tier-3 convention elsewhere (110-ComplianceGaps, 227-IntuneEnrollmentGap) quantifies what closing the gap costs. The prose itself is licensing-correct (verified against Learn: W365 Enterprise requires Win 10/11 Enterprise + Intune + Entra ID P1, bundled in M365 E3/E5/F3/Business Premium), but the finding is less actionable than its Tier-3 peers because the buy-decision has no number.
  - Suggested direction: Populate the ComplianceCost (or equivalent) with the cheaper of (sum of missing standalone prices) vs (delta to the cheapest qualifying bundle), following the 110-ComplianceGaps costing pattern, so the gap carries the same financial visibility as other Tier-3 findings.

### 138. [MEDIUM] 150-CloudPcUtilization -- DATA_GAP (wording)

- [ ] **The text asserts a Cloud PC 'is provisioned' when the tool only knows a CPC license is ASSIGNED -- and in the absent-from-report branch the most plausible reality is that no Cloud PC was ever provisioned at all, making the claim likely false exactly where it is stated most confidently.**
  - Branch: usage API failed (line 63) and user-absent-from-usage-report (lines 126-139)
  - Code: `scenarios/150-CloudPcUtilization.ps1:67,133,136`
  - Evidence: Line 67: 'Cloud PC is provisioned ($cpcFriendlyGap)' fires on nothing more than a CPC SKU in SkuList after the usage API failed tenant-wide -- license assignment does not establish provisioning (Enterprise provisioning additionally requires a provisioning-policy group assignment). Lines 133/136: 'is provisioned but no connection data was returned for this user' -- when the usage source DID load and the user simply has no row, absence more plausibly means an unprovisioned (license-assigned-but-never-deployed) Cloud PC, which is a stronger reclaim story than the text tells. The advice direction survives either way, but the factual framing is unsupported.
  - Suggested direction: Reword to what is actually known: 'holds a Cloud PC license ($cpcFriendly)'. If SkuInventory's CloudPcUsageData semantics confirm that absence from the report means never-provisioned, say that explicitly in the 133/136 branch -- it strengthens the finding truthfully.

### 139. [MEDIUM] 155-UnlicensedData -- INACTIVE_MAILBOX_FREE (license-logic)

- [ ] **The text presents 'deleting the user account while the hold remains active' as a directly available first option, but Microsoft's documented remediation for the unlicensed-on-hold error state requires reassigning the license first and completing conversion steps while the account is licensed.**
  - Branch: litigation-hold branch, remediation options ('delete now OR re-license')
  - Code: `scenarios/155-UnlicensedData.ps1:33`
  - Evidence: Line 33: 'Consider either deleting the user account while the hold remains active, which converts the mailbox into a true Inactive Mailbox... or re-licensing the account'. Learn's troubleshoot article for exactly this state (learn.microsoft.com/troubleshoot/exchange/user-and-shared-mailboxes/litigation-hold-mailbox-not-turn-into-inactive) prescribes: '1. Reassign the user license to resolve the account error. The following steps must be completed while the user account is licensed.' - i.e. re-license is a prerequisite of the delete-to-inactive path from this error state, not an alternative to it. The two are framed as mutually exclusive options.
  - Suggested direction: Reword to Microsoft's documented sequence: temporarily re-license to clear the error state, then either delete the account while the hold is active (creating a true Inactive Mailbox at no ongoing license cost) or keep the account licensed.

### 140. [MEDIUM] 155-UnlicensedData -- UNLICENSED_DATA (license-logic)

- [ ] **'Convert to a Shared Mailbox, or re-license' are presented as alternative options, but for this scenario's firing population (unlicensed only, per the line 8 guard) shared-mailbox conversion requires re-licensing first - one option is a prerequisite of the other.**
  - Branch: base rec options list, mailbox-present case
  - Code: `scenarios/155-UnlicensedData.ps1:50 (guard at line 8)`
  - Evidence: Line 50 options list vs. line 8 'if ($ctx.IsLicensed) { return $null }'. Learn (learn.microsoft.com/microsoft-365/admin/email/convert-user-mailbox-to-shared-mailbox): 'The user mailbox needs a license assigned to it before you convert it to a shared mailbox. Otherwise, you won't see the option to convert the mailbox. If you've removed the license, add it back so you can convert the mailbox.' Every user this rec ever renders for has already lost the license, so 'convert to a Shared Mailbox' is not directly actionable as written.
  - Real sample: > OneDrive: 49017.9 MB present on an unlicensed account. ... Options: back up the data, convert to a Shared Mailbox, or re-license.
  - Suggested direction: Phrase the conversion path with its prerequisite: 'temporarily re-license, convert to a Shared Mailbox, then remove the license (mailbox must stay under 50 GB unlicensed)'.

### 141. [MEDIUM] 160-RoomEquipment -- ROOM_EQUIPMENT (wording)

- [ ] **The text asserts the account 'has a Teams Rooms license' whenever ANY room-permitted SKU matched, but the permitted set includes MCOCAP (Microsoft Teams Shared Devices) and bare calling-plan/Teams Phone SKUs -- an account whose only 'room' SKU is MCOCAP or a calling plan is told it holds a Teams Rooms license it does not have.**
  - Branch: mixed branch -- room-permitted SKU present alongside non-room SKU(s) (both priced and unpriced text variants)
  - Code: `scenarios/160-RoomEquipment.ps1:65,68 (match set :19-32)`
  - Evidence: Lines 19-32: $userRoomSkus is built from $isRoomPermittedSku, which matches MCOCAP and any SKU in tenant.SkuData.CallingPlanSkus/TeamsPhoneSkus. Line 65/68 then renders 'resource account has a Teams Rooms license but also carries <X>'. Verified against Microsoft Learn licensing-service-plan-reference (2026-07-09): MCOCAP = 'Microsoft Teams Shared Devices', a distinct product from Teams Rooms Basic/Pro/Standard. A room holding only MCOPSTN1 + E1 would render the same false 'has a Teams Rooms license' claim. Treating these SKUs as room-permitted for detection is fine (per the lines 20-22 comment); naming them 'a Teams Rooms license' in customer prose is not.
  - Suggested direction: Render the actual matched room-permitted SKU friendly name(s) (Resolve-SkuFriendlyName, as already done for the non-room list) instead of the hardcoded phrase 'a Teams Rooms license', or say 'a room/device-class license'.

### 142. [MEDIUM] 160-RoomEquipment -- ROOM_EQUIPMENT (relevance)

- [ ] **A savings=0, Confidence='High', Tier-2 rec fires on EVERY correctly-unlicensed room/equipment mailbox -- the expected, nothing-to-do state -- so a tenant with dozens of properly provisioned rooms gets dozens of confirmation rows in the deliverables.**
  - Branch: unlicensed resource mailbox informational branch
  - Code: `scenarios/160-RoomEquipment.ps1:11-16`
  - Evidence: Lines 11-16 emit a rec for any IsRoomOrEquipment account with IsLicensed=false: '<MailboxType> - no user license assigned. Booking-only resource mailboxes require no license; a Teams Rooms Basic/Pro license is needed only when a Teams Rooms device signs in with this account.' The only actionable content is conditional on a fact the tool cannot observe (whether a Teams Rooms device signs in), so the row is noise for correctly configured rooms -- the same relevance class as flagging zero workload activity on an identity-only license. Evidence pack: 0 firings in the reference tenant (no in-scope rooms), so this is untested against real volume but structurally fires on the whole correctly-configured room population.
  - Suggested direction: Either drop the branch (no finding = no row) or demote it to a tenant-level/summary observation instead of a per-mailbox High-confidence recommendation; per-mailbox output is only warranted when something is actually anomalous.

### 143. [MEDIUM] 160-RoomEquipment -- ROOM_EQUIPMENT (license-logic)

- [ ] **The removal-candidate text carries no litigation/retention-hold caveat: a room mailbox on hold whose mailbox is under 50 GB gets its EXO Plan 2 (or other mailbox-bearing SKU) flagged full-cost as a removal candidate, but a hold requires the mailbox to stay licensed -- the exact condition 010/020/040 guard with IsLitigationHold.**
  - Branch: mixed branch -- non-room SKU flagged as removal candidate, including EXO Plan 2 on a sub-50 GB mailbox
  - Code: `scenarios/160-RoomEquipment.ps1:39-45,59-72`
  - Evidence: Lines 39-45: EXO Plan 2 is size-justified only when MailboxSizeMB is null or >=51200; ctx.IsLitigationHold is never consulted anywhere in the file, and neither text variant (lines 65, 68) mentions hold status before presenting the license as a removal candidate with booked savings. Sibling scenarios treat hold-bound mailboxes as must-retain (SHARED_MAILBOX_HOLD, and 020/040's IsLitigationHold gates) precisely because unlicensing them breaks hold compliance. Rare population (rooms on hold), but wrong money plus a compliance risk when it occurs.
  - Suggested direction: Extend the size-justification check with ctx.IsLitigationHold (treat hold like over-limit: Plan 2 justified), or at minimum add a hold caveat sentence to the removal-candidate text when IsLitigationHold is true.

### 144. [MEDIUM] 165-ViralCleanup -- VIRAL_CLEANUP (license-logic)

- [ ] **The customer-facing premise 'assigned alongside a paid productivity suite ... can cause provisioning conflicts' can render for users whose only non-viral SKU is an identity/device/single-workload license (Microsoft_Entra_Suite, Microsoft_Entra_ID_Governance, Microsoft_Intune_Suite, MEETING_ROOM/MTR_PREM/Microsoft_Teams_Rooms_Pro, standalone EXCHANGEENTERPRISE/EXCHANGE_S_ENTERPRISE, POWERAPPS_PER_USER), none of which is a productivity suite -- and for identity suites the 'provisioning conflicts' rationale (overlapping workload service plans) does not apply at all.**
  - Branch: base rec (only branch) -- 'alongside a paid productivity suite' premise
  - Code: `scenarios/165-ViralCleanup.ps1:17-22,26`
  - Evidence: The $hasPaidSuite gate (lines 17-22) admits any SkuList entry that is a suiteIncludes key, excluded only by the addOnBundles set and the 4 viral literals. Spot-check of M365SkuData.json: suiteIncludes keys include the modern Learn String IDs Microsoft_Entra_Suite / Microsoft_Entra_ID_Governance / Microsoft_Intune_Suite plus MEETING_ROOM, MTR_PREM, Microsoft_Teams_Rooms_Pro, EXCHANGEENTERPRISE, EXCHANGE_S_ENTERPRISE and POWERAPPS_PER_USER, while addOnBundles (M365SkuData.json line 1443 + Helpers.psm1:535-542) carries only the SHORT literals ENTRA_SUITE / INTUNE_SUITE -- so the long-form Entra/Intune Suite String IDs a real tenant actually assigns are NOT excluded. A TEAMS_EXPLORATORY + Microsoft_Entra_Suite-only user would be told the viral license sits 'alongside a paid productivity suite', which is false (identity suite, no Teams/Exchange/SharePoint plans to conflict with). This mirrors the rubric's identity-license bug class. Population is narrow (needs viral SKU + no real suite; 0 users fired in the 3,296-user reference tenant), hence MEDIUM not HIGH.
  - Suggested direction: Either tighten the gate to genuine productivity suites (e.g. exclude the long-form Entra/Intune Suite, Teams Rooms and standalone-EXO keys, or add the Microsoft_Entra_Suite/Microsoft_Intune_Suite String IDs to addOnBundles so all three consumers 120/165/275 benefit), or soften the prose to 'alongside a paid license' and drop the suite-specific provisioning-conflict framing when no workload suite is present.

### 145. [MEDIUM] 165-ViralCleanup -- VIRAL_CLEANUP (license-logic)

- [ ] **The rec suggests considering removal of Power Apps / Power Automate viral plans purely on SKU presence, with no caveat that Power Platform usage is invisible to M365 activity reports and that apps/flows built under the viral (trial P2) entitlement may stop working -- a verify-first note the tool's own sibling branches (050-NoActivity Power Platform caveat, 080 F1 note) consistently include.**
  - Branch: base rec (only branch) -- removal suggestion covering POWERAPPS_VIRAL / FLOW_P2_VIRAL
  - Code: `scenarios/165-ViralCleanup.ps1:12-14,26`
  - Evidence: Lines 12-14 match POWERAPPS_VIRAL and FLOW_P2_VIRAL; line 26 renders 'Removing the viral assignment(s) is worth considering.' with Confidence='High' and no usage check or verification note. The context pack states Power Platform / server-side workloads are INVISIBLE to M365 activity reports, so the scenario cannot know whether the user runs flows/apps under the viral plan; a paid suite's seeded Power Apps/Automate-for-O365 plans do not cover premium (P2-trial) capabilities, so removal can break live automation. The advisory hedge softens it, but the text presents removal with only an upside (provisioning conflicts) and no risk side -- for the Teams viral SKUs the advice is safe, so the missing caveat matters specifically on the two Power Platform literals.
  - Suggested direction: When the matched viral set includes POWERAPPS_VIRAL or FLOW_P2_VIRAL, append a note along the lines of: '-- NOTE: Power Platform usage is not visible in M365 activity reports; verify no apps or flows depend on the viral entitlement before removing it.' (Teams-only matches can keep the current shorter text.)

### 146. [MEDIUM] 170-StorageWarnings -- MAILBOX_STORAGE (wording)

- [ ] **'Auto-expanding archive only covers the archive mailbox -- consider moving older data to the archive' presupposes that an archive exists and that auto-expanding archiving is enabled; archives are NOT enabled by default and the tool already collects the state this sentence ignores.**
  - Branch: EXO Plan 2 100 GB ceiling branch (the only branch that fired on the reference tenant)
  - Code: `scenarios/170-StorageWarnings.ps1:50`
  - Evidence: Per Microsoft Learn, the archive mailbox 'is not enabled by default -- it must be configured', and auto-expanding archiving must be turned on separately. If the one real user who fired this has no archive provisioned, 'moving older data to the archive' is unactionable as worded (there is no archive to move to), and the auto-expanding clause reads as a measured statement about this mailbox rather than a generic capability note. The collection layer exposes ctx.HasArchiveMailbox and LkpAutoExpandingArchive, so the text could be accurate instead of generic.
  - Real sample: > Primary mailbox is 95.1 GB (95% of 100 GB limit), 460 emails in the report period (Medium intensity). Auto-expanding archive only covers the archive mailbox -- consider moving older data to the archive.
  - Suggested direction: Branch the remedy on archive state: no archive -> 'enabling In-Place Archiving and moving older data may be worth considering'; archive present -> current wording; mention auto-expanding archive only when the collected flag confirms it.

### 147. [MEDIUM] 170-StorageWarnings -- ONEDRIVE_STORAGE (relevance)

- [ ] **Confidence='High' on a premise the branch's own comment declares unverifiable -- the actual configured OneDrive ceiling is unknown, so per the house rule this hedged branch should carry Confidence='Review' (Savings is already 0).**
  - Branch: OneDrive 1 TB ceiling branch
  - Code: `scenarios/170-StorageWarnings.ps1:100 (vs comment 67-74 and hedge in 99)`
  - Evidence: Lines 67-74 state the allocated/quota column is not captured and 'We cannot know the tenant's actual configured ceiling from ctx.ODStorageMB alone'; the rec text itself hedges with 'If the tenant's actual configured limit is at or near this default...' -- yet line 100 ships Confidence='High'. The at-capacity premise is only true conditionally, which is the definition of a Review-confidence finding. The mailbox branches' High confidence is fine (their quotas are certain); this one is not.
  - Suggested direction: Set Confidence='Review' for the ONEDRIVE_STORAGE rec until the allocated-quota column is wired through the collection layer (at which point High becomes justified and the hedging can be dropped).

### 148. [MEDIUM] 175-PowerBIReview -- PBI_REVIEW (relevance)

- [ ] **Even with a genuine-capacity tenant, Path 1 fires an identical, per-user-undifferentiated boilerplate segment on EVERY Pro holder (no per-user Power BI usage signal is collected or referenced), so in a capacity tenant with hundreds of Pro seats the report gains hundreds of identical savings=0 'consider this user's role' segments -- noise rather than a per-user finding.**
  - Branch: Path 1 (Pro + capacity) savings=0 informational rec
  - Code: `scenarios/175-PowerBIReview.ps1:39-46`
  - Evidence: Lines 39-46: the only per-user condition is $hasPbiPro; the text quotes no user-specific data (role, workspace, or activity -- Power BI usage is not in the collected Graph reports). The rubric's relevance test for savings=0 branches ('actionable or noise') is failed at scale: the decision rule (viewer vs creator) is stated but is identical for the whole Pro population. 0 users fired in the reference tenant, so no real sample exists to soften this.
  - Suggested direction: Consider surfacing this once as a tenant-level observation (exec summary row: 'N Pro seats in a Premium-capacity tenant -- review viewer vs creator split') instead of, or in addition to, capping the per-user emission; alternatively gate on some per-user differentiator if one becomes collectable.

### 149. [MEDIUM] 180-E5VoiceShelfware -- E5_VOICE (wording)

- [ ] **The target SKU is never named and is mislabeled 'The No-PSTN variant', so the customer is told neither which product to buy nor what capability they would give up (Audio Conferencing dial-in - which the text never mentions anywhere).**
  - Branch: base rec - target SKU description in the rendered text
  - Code: `scenarios/180-E5VoiceShelfware.ps1:36,55`
  - Evidence: Line 55 renders the held SKU via Resolve-SkuFriendlyName but the target only as 'The No-PSTN variant (EUR x/mo)'. Microsoft's product names (Learn, the repo's declared single source of truth for SKU naming) are 'Microsoft 365 E5 without Audio Conferencing' / 'Office 365 E5 without Audio Conferencing'. 'No-PSTN' reads as 'no PSTN calling', but PSTN calling capability (Phone System, MCOEV) is retained in both target SKUs - the actual functional delta (loss of meeting dial-in Audio Conferencing) appears nowhere in the customer-facing sentence, so the trade-off cannot be evaluated from the report.
  - Suggested direction: Render the target with Resolve-SkuFriendlyName $noVoiceSku and add one clause stating the delta, e.g. 'the without-Audio-Conferencing variant drops meeting dial-in numbers only -- Teams calling and all security/compliance plans are retained.'

### 150. [MEDIUM] 185-BundleConsolidation -- BUNDLE (license-logic)

- [ ] **A holder of the without-Audio-Conferencing O365 E5 variant is compared against full SPE_E5 and told 'M365 E5 is EUR Y/mo', proposing a bundle that re-adds the Audio Conferencing component the customer deliberately excluded, when the like-for-like target SPE_E5_NOPSTNCONF exists in this repo's own data (250-AudioConfShelfware maps SPE_E5 -> SPE_E5_NOPSTNCONF).**
  - Branch: E5 trio branch when the held O365 component is ENTERPRISEPREMIUM_NOPSTNCONF (O365 E5 without Audio Conferencing)
  - Code: `scenarios/185-BundleConsolidation.ps1:37,62-73 (text at 70)`
  - Evidence: Line 37 includes ENTERPRISEPREMIUM_NOPSTNCONF in $o365E5Skus; lines 64-65 always price the bundle as 'SPE_E5'; text at line 70 names the held stack plain 'O365 E5' and the target plain 'M365 E5'. Comparing a no-conf a-la-carte price to the with-conf bundle price understates the achievable delta (conservative money, may even suppress a real finding), and the named target contradicts the customer's evident purchasing choice. Sibling scenario 250 actively recommends the opposite direction (E5 -> no-PSTN variant) for zero-usage users, so a consultant deliverable could present both moves to related populations.
  - Suggested direction: When the matched E5 component is ENTERPRISEPREMIUM_NOPSTNCONF, price and name SPE_E5_NOPSTNCONF as the consolidation target (falling back to SPE_E5 only if the no-conf bundle row is unpriced, with the text naming the variant accurately).

### 151. [MEDIUM] 195-FrankensteinSuite -- BIZ_PREMIUM_INVERSION (license-logic)

- [ ] **The trigger list matches the EEA/no-Teams Business Standard variants but the consolidation target is always Teams-inclusive 'SPB' at the SPB price, so a tenant that deliberately runs unbundled no-Teams SKUs is pointed at the wrong Business Premium variant with a not-like-for-like price comparison.**
  - Branch: no-Teams Business Standard variants matched, Teams-inclusive SPB recommended
  - Code: `scenarios/195-FrankensteinSuite.ps1:131-133,146,152`
  - Evidence: Lines 131-133 include MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS, Microsoft_365_Business_Standard_EEA_(no_Teams) and Office_365_w/o_Teams_Bundle_Business_Standard in $bizStdSkus; line 146 prices the target as Get-SkuMonthlyPrice 'SPB' and line 152 names 'M365 Business Premium' unconditionally. For an EEA no-Teams Standard holder the purchasable like-for-like target is the no-Teams Business Premium variant (different SKU, different price), and moving to Teams-inclusive SPB can also duplicate a separately held standalone Teams SKU -- the text acknowledges neither. The repo already models this unbundling elsewhere (090-TeamsUnbundling handles EEA variants), so the audience is real.
  - Suggested direction: When the matched Standard SKU is a no-Teams variant, either target/price the no-Teams BP variant or add a sentence noting the Teams-inclusive target re-adds Teams and the no-Teams BP equivalent should be priced instead.

### 152. [MEDIUM] 200-EntraP2Downgrade -- ENTRA_P2_DOWNGRADE (license-logic)

- [ ] **The text implies PIM and Risk-Based CA are the only user-level reasons to hold Entra ID P2, but P2 also uniquely licenses access reviews and entitlement management (basic Identity Governance) - neither is measured by the tool, so a user who is the subject of an access-review policy or uses access packages would lose required entitlement after the suggested P1 downgrade.**
  - Branch: base rec - implied completeness of the P2-justification checklist
  - Code: `scenarios/200-EntraP2Downgrade.ps1:36-38,59`
  - Evidence: The Evaluate block consults only IsAdmin, PimEligibleRoles/PimActiveRoles, and RiskPolicies (lines 36-38) before concluding 'A downgrade to Entra ID P1 ... may be worth considering' (line 59). Access reviews and entitlement management are P2-exclusive capabilities with per-user license requirements; the file itself already treats the related Governance add-on as P2-dependent (lines 31-34), yet the customer-facing prose carries no 'verify access reviews / entitlement management usage' caveat, unlike the manual-verify caveats peer scenarios attach for unmeasurable workloads (e.g. Power Platform).
  - Suggested direction: Append a caveat to the rec text: Entra ID P2 also covers access reviews and entitlement management, which this audit cannot measure -- verify the account is not in scope of either before downgrading.

### 153. [MEDIUM] 205-ExchangeKiosk -- EXO_KIOSK (metrics)

- [ ] **'Uses OWA only' and 'web-only access' are never observed, only inferred by excluding desktop/mobile/IMAP4 -- a POP3- or SMTP-active user (both added to EmailClientsStr by UserContext.psm1:235,237 and not gated here), or a user with zero recorded email-app usage at all, passes every gate and is told they use OWA only.**
  - Branch: base rec -- 'uses OWA only ... web-only access' asserted by elimination
  - Code: `scenarios/205-ExchangeKiosk.ps1:45-51,87`
  - Evidence: Gates at lines 45-51 exclude UsesOutlookDesktop, the mobile regex, and IMAP4 App -- POP3 App and SMTP App are deliberately allowed (Kiosk supports POP, so the DOWNGRADE stays sound), but the PROSE then overclaims: a POP3-scripted service account gets 'uses OWA only, ... web-only access' which is factually false for that account. ctx.UsesOutlookWeb exists (UserContext.psm1:241) yet is never checked, so there is no positive evidence of OWA use behind the sentence. Truthful framing is 'no desktop, mobile or IMAP client observed in the report period', with OWA-only asserted only when UsesOutlookWeb is true.
  - Suggested direction: Gate on $ctx.UsesOutlookWeb for the 'uses OWA only' wording (or branch the sentence: OWA-observed vs no-rich-client-observed), and mention POP retention explicitly when EmailClientsStr contains POP3 ('POP3 access is retained on Kiosk').

### 154. [MEDIUM] 215-WindowsLicenseWaste -- WINDOWS_WASTE (metrics)

- [ ] **The rendered clause 'user only active on: <platforms>' presents Office desktop ACTIVATION platforms as the user's activity footprint -- a user who works daily on a Windows device via web apps (no desktop Office install; Teams-in-browser is recorded as 'Used Web', not 'Used Windows', in the Teams device report) renders as 'user only active on: Mac', a false activity claim.**
  - Branch: base rec text -- 'user only active on:' clause
  - Code: `scenarios/215-WindowsLicenseWaste.ps1:66 (gate context 54-60)`
  - Evidence: Verified in modules/UserContext.psm1:150-166 that ctx.ActivatedPlatforms is built solely from the Office activations report (semicolon-joined platform names where activation count > 0). The Teams-device fallback at lines 54-58 catches Teams DESKTOP on Windows ('Used Windows') but not Windows browser-only usage, so a web-only Windows-device user with a personal-Mac Office activation passes the gate at line 60 and gets prose asserting they are 'only active on: Mac'. The first half of the sentence ('no Windows platform activations') is accurate; the 'only active on' rewording of the same data overstates it into an activity statement.
  - Real sample: > (tag never fired in reference tenant -- branch reviewed as live text)
  - Suggested direction: Reword to describe what was measured: 'Office desktop activations recorded only on: <platforms>' instead of 'user only active on: <platforms>'.

### 155. [MEDIUM] 215-WindowsLicenseWaste -- WINDOWS_WASTE (license-logic)

- [ ] **For the Windows E5 SKU the branch presents removal as the only path, but Windows 10/11 Enterprise E5 bundles Microsoft Defender for Endpoint -- which is platform-agnostic (macOS/iOS/Android supported) and may be exactly why a Mac-only user holds the license -- and a right-sizing alternative (E5 -> E3 downgrade, or standalone MDE if only the security component is used) exists but is never surfaced.**
  - Branch: base rec when the matched SKU is the E5 tier (WIN10_VDA_E5)
  - Code: `scenarios/215-WindowsLicenseWaste.ps1:62-67`
  - Evidence: Line 66's text offers only 'may be a candidate for removal' with full annual cost, identical for all four SKUs. Removing WIN10_VDA_E5 from a Mac user strips MDE coverage their Mac may be enrolled in, i.e., a security-coverage loss the rubric requires surfacing, and the 'both options visible' rule requires the E5->E3 delta alternative to appear when it exists. (For the E3-tier SKUs removal-only is fine -- there is no lower Windows tier.)
  - Real sample: > (tag never fired in reference tenant -- branch reviewed as live text)
  - Suggested direction: When $winSku is the E5 variant, add a sentence noting the bundled Defender for Endpoint component (works on non-Windows endpoints) and present the E5->E3 downgrade delta as the alternative; confirm how M365SkuData.json models WIN10_VDA_E5's plan capabilities before wording the security note.

### 156. [MEDIUM] 220-VisioSeeded -- VISIO_SEEDED (license-logic)

- [ ] **The text presents the seeded 'Visio in Microsoft 365' web app as a sufficient replacement for Visio Plan 1 without disclosing that the seeded app is a reduced edition (basic diagrams/flowcharts with a limited template and shape set), so a user whose existing diagrams rely on Plan-1-only templates/stencils would lose editing capability the prose never warns about.**
  - Branch: single base rec (Visio Plan 1 + seeded suite, SPViewed < 5)
  - Code: `scenarios/220-VisioSeeded.ps1:45`
  - Evidence: Text (line 45): 'alongside a Microsoft 365 suite that already includes the ''Visio in Microsoft 365'' web app ... suggests the native app may be sufficient' and books full Plan-1 annual cost. Microsoft Learn (baseline-products-features, Visio for the web section) describes the seeded app as 'create and edit basic diagrams and flowcharts ... with limited templates'; Visio Plan 1 unlocks the full web template/shape gallery. The overlap is therefore partial, not like-for-like, and the rec carries no compatibility caveat -- contrast with the rubric requirement that a downgrade target cover observed usage.
  - Suggested direction: Add one clause: the seeded app offers a basic template/shape subset -- review whether the user's existing diagrams open and edit correctly in it before removing Plan 1.

### 157. [MEDIUM] 226-IntuneDeviceStale -- INTUNE_DEVICE_STALE (metrics)

- [ ] **For a multi-device user the text labels ManagedDeviceOldestSync as 'last sync', quoting the OLDEST device's last sync as if it were the fleet's most recent sync, overstating dormancy.**
  - Branch: all-devices-stale branch (allStale), multi-device case
  - Code: `scenarios/226-IntuneDeviceStale.ps1:101-106`
  - Evidence: Lines 101-104 render " last sync $oldestStr (${daysSince}d ago, threshold 90d)" from ctx.ManagedDeviceOldestSync while the sentence's subject is 'N enrolled Intune devices' (line 106). With 2 devices last synced 400d and 95d ago, the customer reads 'last sync ... (400d ago)' when a device in fact synced 95d ago. The all-stale gate keeps the finding directionally valid (every device is >90d), but the quoted number does not mean what the sentence implies. EntraCollection's per-user lookup also carries NewestSync, which is the honest 'most recent sync' figure.
  - Suggested direction: When ManagedDeviceCount > 1, either quote NewestSync as 'most recent sync' or reword to 'oldest device last synced <date> (Nd ago)'; single-device wording can stay. Requires confirming NewestSync is plumbed onto UserContext.

### 158. [MEDIUM] 226-IntuneDeviceStale -- INTUNE_DEVICE_STALE (license-logic)

- [ ] **The enrichment asserts as fact that co-held endpoint Defender licenses are 'covering the same never-connected/stale/unhealthy device(s)', but MDE/Defender-for-Business coverage is onboarding-based and independent of Intune sync state -- the license may protect devices outside this Intune set, or protect nothing (a different finding).**
  - Branch: co-license Defender enrichment appended in all three branches
  - Code: `scenarios/226-IntuneDeviceStale.ps1:64-73, 87-89, 107-109, 124-126`
  - Evidence: Lines 87-89/107-109/124-126 render 'Plus EUR X/yr in <names> covering the same stale device -- full stack reclaim is EUR Y/yr.' Nothing in the branch measures MDE onboarding; the inference is plausible for a single-purpose kiosk account but is stated as established coverage, and the precise 'full stack reclaim is EUR Y/yr' figure inherits that unverified premise (while only $deviceAnnual is booked as Savings, per the line 57-60 comment). A customer could also see WIN_DEF_ATP/MDATP_XPLAT euros claimed again in a later 230-DefenderOverlap rec's Savings, since this text-only mention leaves the SKUs unclaimed.
  - Suggested direction: Hedge the coverage claim ('also holds <names> (EUR X/yr) -- review whether these protect only the same dead device(s); if so, the combined reclaim is up to EUR Y/yr') so the full-stack figure is presented as conditional rather than established.

### 159. [MEDIUM] 227-IntuneEnrollmentGap -- INTUNE_ENROLLMENT_GAP (relevance)

- [ ] **Confidence is 'High' while the rec text itself concedes the gap may not exist ('worth verifying before purchasing additional licenses') because pooled device-license consumption is invisible to the tool.**
  - Branch: base rec -- Confidence field vs the text's own hedge
  - Code: `scenarios/227-IntuneEnrollmentGap.ps1:57,63`
  - Evidence: Line 57 hedges that the device 'may already be covered by unassigned Intune device licenses' and instructs verification; device-license consumption is not tracked per-device anywhere Graph exposes, so the tool genuinely cannot rule this out for shared terminals. The rubric requires a hedged/unverifiable branch to carry Confidence='Review'; line 63 hardcodes 'High'. (If finding 1's fix narrows the hedge to shared/userless devices only, High becomes defensible for the ordinary user-affiliated case -- the two should be resolved together.)
  - Suggested direction: Either demote to Confidence='Review' while the pooled-coverage hedge stands unconditionally, or tighten the hedge per finding 1 and keep High.

### 160. [MEDIUM] 227-IntuneEnrollmentGap -- INTUNE_ENROLLMENT_GAP (metrics)

- [ ] **The '(Device)' cost figure is a single device-license annual price and is never multiplied by the device count, understating the device-route cost by N times whenever the finding reports multiple devices.**
  - Branch: base rec -- 'Estimated cost' comparison when ManagedDeviceCount > 1
  - Code: `scenarios/227-IntuneEnrollmentGap.ps1:51,57`
  - Evidence: Line 57 renders '$($ctx.ManagedDeviceCount) enrolled devices ... Estimated cost: EUR X/yr (User) or EUR Y/yr (Device)'. A user license covers up to 15 devices at the (User) figure, but each enrolled device needs its own device license, so for a 3-device user the true device-option cost is 3x the quoted (Device) figure. The side-by-side presentation invites a per-option cost comparison that is only correct for exactly one device; $intuneDeviceAnnual (line 51) has no device-count factor.
  - Suggested direction: Multiply the device figure by ManagedDeviceCount (or label it 'per device') so the User-vs-Device comparison is truthful for multi-device users.

### 161. [MEDIUM] 232-EntraSuiteOverlap -- ENTRA_BUNDLE (relevance)

- [ ] **The consolidation branch only recognizes the full-price standalone Governance SKU, so the canonical real-world pairing it exists for -- Entra ID P2 + 'Governance Step Up for Entra ID P2' (ENTRA_ID_GOVERNANCE_P2) -- never fires the rec.**
  - Branch: Check 2 detection gate (and Check 1's standalone-Governance match)
  - Code: `scenarios/232-EntraSuiteOverlap.ps1:29-36, 42, 67`
  - Evidence: Lines 29-36 match only the literals 'ENTRA_ID_GOVERNANCE' / 'Microsoft_Entra_ID_Governance'. Per Microsoft Learn licensing-fundamentals, the six Governance products 'differ only in their prerequisites' and the one sold to a P2 customer is 'Microsoft Entra ID Governance Step Up for Microsoft Entra ID P2' -- modeled in this repo as ENTRA_ID_GOVERNANCE_P2 (M365SkuData.json:27, and specifically special-cased by sibling 200-EntraP2Downgrade). That partnumber matches neither literal, M365SkuData.json's suiteIncludes has no expansion of ENTRA_ID_GOVERNANCE_P2 into ENTRA_ID_GOVERNANCE (only ENTRA_SUITE / Microsoft_Entra_Suite expand there, lines 670/700-701), and M365SkuPricing.csv has no ENTRA_ID_GOVERNANCE_P2 row. So the branch targets the unusual purchase shape (P2 + full-price Governance, whose own prerequisite tier makes it an odd buy for a P2 holder) while silently missing its core population -- consistent with 0/3296 firings for both ENTRA_BUNDLE and ENTRA_SUITE_OVERLAP in the reference tenant. If a Step-Up holder were ever matched via a future suiteIncludes expansion instead, the text would quote the standalone EUR 6.10/mo price for a SKU the customer buys at Step-Up pricing.
  - Suggested direction: Extend the Governance match to ENTRA_ID_GOVERNANCE_P2 (pricing off the held partnumber, mirroring Check 3's held-literal rule) once a Step-Up price row exists; until then the miss is silent rather than wrong, but the scenario's reach is near-zero.

### 162. [MEDIUM] 245-SharePointMismatch -- teamscalls-pstn-conflation-suppression (metrics)

- [ ] **The TeamsCalls>0 suppression is premised on 'Active Teams Phone/PSTN' / 'anchored to E5 by active E5-exclusive workloads', but ctx.TeamsCalls is the Teams activity report '1:1 Call Count' (VoIP/video) available in every Teams-bearing plan, so ordinary VoIP callers are silently excluded on a false premise.**
  - Branch: E5-anchor suppression guard (TeamsCalls>0 early return)
  - Code: `scenarios/245-SharePointMismatch.ps1:31-34`
  - Evidence: Lines 31-33: comment block says 'Suppress when user is anchored to E5 by active E5-exclusive workloads ... # Active Teams Phone/PSTN'. TeamsCalls is VoIP/video 1:1 calls, NOT PSTN (the exact conflation the repo already fixed in 105-TeamsPhone via PR5); VoIP calling ships in E1/F3/Business Basic, so it anchors nobody to E5 -- and the scenario fires on E3 holders anyway (the single reference-tenant sample is 'Holds Office 365 E3 ...'), where 'needs E5 regardless' is incoherent. No Teams Phone SKU (MCOEV/calling plan) or PstnCallProfile check is made. Effect is false negatives: a zero-SharePoint E3/E5 user who placed one ordinary Teams call in the window never gets this observation, which plausibly contributes to the 1/3296 firing rate. The sibling UsesDesktop guard (line 34) is defensible logic but its '(E3+ feature)' label is also wrong (desktop apps ship in Business Standard/Premium and Apps for Enterprise).
  - Real sample: > Holds Office 365 E3 which includes SharePoint Plan 2, but shows zero SharePoint activity (no files viewed, edited, or shared) in the last 90 days. If SharePoint collaboration is not part of this user's workflow, a license with fewer collaboration features may be more cost-effective -- this observation may support a broader right-sizing review.
  - Suggested direction: Either key the suppression on an actual Teams Phone/PSTN signal (MCOEV/calling-plan SKU in SkuList, or tenant.PstnCallProfile when PstnData is available) or on broader Teams collaboration intensity if the real intent is 'active collaborator'; rewrite both comments to state the true premise.

### 163. [MEDIUM] 245-SharePointMismatch -- standalone-spo-p2-blank-sku-name (license-logic)

- [ ] **A holder of the standalone 'SharePoint Online (Plan 2)' SKU (String ID SHAREPOINTENTERPRISE) passes the line-18 gate but the SuiteIncludes reverse-lookup finds no suite, so $skuName resolves to empty string and the customer sees 'Holds  which includes SharePoint Plan 2, ...' -- malformed prose under a suite framing the file's own header says it excludes.**
  - Branch: SKU gate + friendly-name resolution feeding the base rec text
  - Code: `scenarios/245-SharePointMismatch.ps1:18,40-46`
  - Evidence: Line 18 gates on EffectiveSkuSet.Contains('SHAREPOINTENTERPRISE'); Build-UserContext adds every raw SkuList partnumber to EffectiveSkuSet (UserContext.psm1:500), and SHAREPOINTENTERPRISE is a real standalone SKU partnumber (M365SkuData.json:583 FriendlyNames = 'SharePoint Online (Plan 2)'). Lines 40-42 then only match SKUs that are SuiteIncludes KEYS whose expansion contains the token -- the standalone SKU is not a suite key, so $spPlan2Sku stays $null; Resolve-SkuFriendlyName coerces $null to '' and returns '' (Helpers.psm1:301-307). Line 46 renders 'Holds $skuName which includes...' with a blank name and double space. The header comment (lines 15-17, 'Only E3/E5 enterprise suites') documents an intent the gate does not enforce. Latent in the reference tenant (only 1 firing, an O365 E3 suite holder), but any tenant with a zero-activity standalone SPO Plan 2 seat renders broken text.
  - Suggested direction: Either skip when $spPlan2Sku is $null (standalone SPO plans belong to a 275-style standalone-shelfware framing, and a plan-level P2->P1 downgrade would be the correct advice there), or fall back to the user's actual held SKU name so the prose never renders blank.

### 164. [MEDIUM] 255-E3ToE1Downgrade -- E3_TO_E1 (wording)

- [ ] **The text claims the user 'uses only web/mobile apps (no desktop)' but the gate tests only Office-app platform flags (ctx.UsesDesktop); a daily Teams-desktop-client user with web-only Office reads a factually false sentence whenever 190's E3_TO_BP suppression does not fire.**
  - Branch: base rec desktop gate -- '(no desktop)' wording vs Teams desktop client
  - Code: `scenarios/255-E3ToE1Downgrade.ps1:19,28-33,100`
  - Evidence: Line 19 gates on ctx.UsesDesktop, which UserContext.psm1:121-144 derives solely from the M365 Apps usage report (Windows/Mac Office apps); Teams desktop usage is the separate TeamsUsesDesktop field. The file's own comment (lines 28-33) acknowledges the mismatch but relies entirely on 190-Arbitrage emitting E3_TO_BP -- yet per CLAUDE.md that path is gated on E3ToBpEligible (combined arbitrage seats <= 250) and tenant family, which cannot hold in this 3,296-user reference tenant, so Teams-desktop-only users fall through to 255 here. The downgrade advice itself stays licensing-correct (E1's TEAMS1 includes the Teams desktop client), so this is a truthfulness/wording defect, not wrong advice: sample 1's '218 Teams actions' user may well be on the Teams desktop app while being told they use 'no desktop'.
  - Real sample: > Holds Office 365 E3 (€26,22/mo) but uses only web/mobile apps (no desktop), and no archive is in use. Activity: 218 Teams actions, 15 SharePoint actions. ...
  - Suggested direction: Reword to scope the claim to what was measured, e.g. 'uses only web/mobile Office apps (no desktop Office activity recorded)', optionally appending Teams desktop status from ctx.TeamsUsesDesktop since E1 still permits the Teams desktop client.

### 165. [MEDIUM] 255-E3ToE1Downgrade -- E3_TO_E1 (metrics)

- [ ] **The prose asserts 'no archive is in use' as established fact, but the gate only excludes ArchiveStatus -eq 'Active' -- an empty/unknown status (user absent from the archive lookup, e.g. a -SkipEXO run) passes the gate and the sentence asserts a possibly unmeasured zero.**
  - Branch: base rec, 'no archive is in use' clause when ArchiveStatus is empty/unknown
  - Code: `scenarios/255-E3ToE1Downgrade.ps1:25,100`
  - Evidence: Line 25 tests only for the literal 'Active'; line 100 unconditionally renders 'and no archive is in use'. UserContext.psm1:284 defaults ctx.ArchiveStatus to "" when LkpArchiveStatus has no entry for the UPN, so 'not measured' and 'measured, no archive' are indistinguishable to the reader. The scenario's DependsOn is only ActivityData, so nothing gates it on the EXO-derived archive data being loaded. Rubric bug class: zero-state asserted as fact when the source may not have loaded.
  - Suggested direction: Only claim 'no archive is in use' when ArchiveStatus is a confirmed non-Active value from a loaded lookup; when the status is empty/unknown, either drop the clause or say 'archive status could not be verified -- confirm before downgrading' (E1 has no archive rights, so this is load-bearing for the advice).

### 166. [MEDIUM] 256-ExoOnlyDowngrade -- EXO_ONLY_DOWNGRADE (license-logic)

- [ ] **For a suite bundling AAD_PREMIUM_P2, any CA-policy scope triggers netting of the FULL Entra ID P2 price, but plain (non-risk-based) Conditional Access only requires P1 -- the note's euro figure implies the customer must buy P2 to keep 'Conditional Access', overstating the required add-on and understating savings.**
  - Branch: compliance add-on netting, Entra P2-bundling suites (SPE_E5/MICROSOFT365_E5)
  - Code: `scenarios/256-ExoOnlyDowngrade.ps1:160-176`
  - Evidence: Lines 160-168: $p1Sku = if ($bundlesEntraP2) { 'AAD_PREMIUM_P2' } else { 'AAD_PREMIUM' } keyed purely on what the suite bundles, not on what the user's coverage needs; the dependency label added is just 'Conditional Access' (line 168), yet the price netted (line 167) and rendered in the note (line 175) is the P2 price even when ctx.RiskPolicies is empty and P1 would suffice. ctx.MatchedScopedRiskPolicy / ctx.RiskPolicies exist and are unused here. Conservative direction (understates savings), but the licensing implication in the prose -- P2 cost needed for CA -- is wrong for non-risk CA.
  - Suggested direction: Net P2 only when risk-based CA (ctx.RiskPolicies / MatchedScopedRiskPolicy) is in scope; otherwise net P1 and label accordingly -- mirrors 110-ComplianceGaps' P1-vs-P2 distinction.

### 167. [MEDIUM] 256-ExoOnlyDowngrade -- EXO_ONLY_DOWNGRADE (license-logic)

- [ ] **The downgrade to a standalone Exchange plan silently drops OneDrive/SharePoint entitlement, and the gate only proves zero ACTIVITY in the 90-day window -- a user with stored OneDrive data (no recent activity) would lose access to it, yet neither branch's text carries any data-retention caution (the routing note covers only mailbox size/hold/archive).**
  - Branch: both text branches -- workload-loss disclosure
  - Code: `scenarios/256-ExoOnlyDowngrade.ps1:113-114,136-142,190,199`
  - Evidence: Lines 113-114 gate on SPTotal/ODTotal activity counts, not stored data; lines 136-142 route Plan 1 vs Plan 2 solely on litigation hold / archive / mailbox size; lines 190 and 199 mention only 'zero Teams, desktop apps, SharePoint, or OneDrive' (activity) with no note that a standalone Exchange plan includes no OneDrive at all. Contrast: 080's F1 branch explicitly enumerates what the target drops ('NO OneDrive...'). Whether a stored-OD-size field is available on ctx to gate or word this needs verification.
  - Suggested direction: Add a sentence noting the standalone Exchange target includes no OneDrive/SharePoint/Office apps, and (if an OD storage field exists on UserContext) either gate on stored OD data or call out 'N MB of OneDrive data would need migration/review'.

### 168. [MEDIUM] 260-BizPremiumSecurityWaste -- BIZ_PURVIEW_REVIEW (metrics)

- [ ] **The text asserts 'While basic DLP exists' but the gating condition can be satisfied with ZERO DLP policies -- HasAnyPurviewConfig is true when only sensitivity labels or retention policies exist.**
  - Branch: Purview Suite add-on, deployed-but-no-E5-DLP branch
  - Code: `scenarios/260-BizPremiumSecurityWaste.ps1:94-98`
  - Evidence: Branch fires when $purviewDeployed (Loaded + HasAnyPurviewConfig) and -not DlpHasE5Coverage (line 94). Verified modules/ComplianceCollection.psm1:436: $hasAnyPurview = (dlpPolicies>0 OR labels>0 OR retentionPolicies>0). A tenant with 5 labels and 0 DLP policies renders 'While basic DLP exists, premium Teams/Endpoint DLP is not deployed' -- the first clause is factually false for that tenant. Savings=0/Review limits the damage, but a consultant deliverable stating a DLP posture that does not exist undermines credibility.
  - Suggested direction: Gate the 'basic DLP exists' clause on DlpHasE3Coverage (or DlpPolicyCount>0) and reword the labels/retention-only case to 'compliance configuration exists (labels/retention) but no DLP is deployed'.

### 169. [MEDIUM] 265-F3ToF1Downgrade -- F3_TO_F1 (license-logic)

- [ ] **The claim that 'Microsoft 365 F1 provides calendar-only Exchange access without email' overstates F1's licensed entitlement: per current Microsoft Learn, F1 includes NO rights to an Exchange mailbox at all -- the Exchange Online K1 service plan may be enabled solely to light up the Teams calendar, and Microsoft explicitly recommends disabling Outlook on the web for F1 users.**
  - Branch: base rec text -- F1 Exchange entitlement description
  - Code: `scenarios/265-F3ToF1Downgrade.ps1:68 (also file-header comment line 2 'F1 = Calendar-only')`
  - Evidence: Learn 'Microsoft 365 and Office 365 plan options', footnote 3: 'Microsoft 365 F1 doesn't include rights to an Exchange mailbox. To enable a full Teams experience, Microsoft 365 F1 licenses may come with the Exchange Online K1 service plan enabled. Although the Exchange Online K1 service plan will provision a mailbox for the user, Microsoft 365 F1 users aren't entitled to use the mailbox.' A customer reading 'calendar-only Exchange access' may plan on users keeping OWA calendar access, which is not a licensed use; the accurate framing is Teams-calendar-only via a technically-enabled-but-not-entitled service plan. All other entitlement claims in the text (view-only Office web/mobile, no Forms/Power Apps/Power Automate, OneDrive 2 GB same as F3) were verified correct against the same Learn tables.
  - Suggested direction: Reword to something like 'Microsoft 365 F1 includes no mailbox rights (its Exchange service plan exists only to support the Teams calendar -- Microsoft recommends disabling Outlook on the web for F1 users)' so the compliance boundary is explicit.

### 170. [MEDIUM] 271-NeverActivated -- NEVER_ACTIVATED (license-logic)

- [ ] **The CA trade-off names only Entra ID P1 ('add via EMS or scope-exclude') and the list never surfaces risk-based CA (Entra P2) or any other E5-exclusive capability lost when an E5 holder is right-sized to E1/Business Basic.**
  - Branch: trade-off list (CA-policy trade-off; E5-holder coverage generally)
  - Code: `scenarios/271-NeverActivated.ps1:74-77 (and 62-81 for the E5 gap)`
  - Evidence: Lines 74-77 build 'N CA policies require Entra ID P1 (add via EMS or scope-exclude)' from ctx.CaPolicies but never read ctx.RiskPolicies / ctx.MatchedScopedRiskPolicy, which the orchestrator populates alongside CaPolicies. A user in scope of a risk-based CA policy needs Entra P2, not P1 -- 'add via EMS' (EMS E3 = P1 only) would under-license them, and E5 (in the $appsSkus trigger list, line 22-25) is exactly the SKU class that bundles P2 today. More broadly the trade-off list (lines 62-81: mailbox, archive, CPC, CA-P1, MDO-P1) is E3-centric; for SPE_E5/ENTERPRISEPREMIUM/MICROSOFT365_E5 holders nothing warns about losing P2/PIM, MDO P2, or other E5-tier coverage the rubric says must be surfaced when a downgrade strips it.
  - Real sample: > No desktop Office activations on any tracked platform. No web or mobile Office app use detected in the report period either. License was last changed 658 days ago. Right-size candidate: E1 or Business Basic, if desktop apps are not needed. Verify the user has another route to Office (Cloud PC, Citrix, or any web/mobile usage outside the report window) before any change.
  - Suggested direction: Add a trade-off leg keyed on ctx.RiskPolicies / MatchedScopedRiskPolicy ('N risk-based CA policies require Entra ID P2') mirroring how 110-ComplianceGaps distinguishes RISK_CA from CA, and consider an E5-holder line noting E5-tier security/compliance entitlements are not covered by E1/Business Basic.

### 171. [MEDIUM] 271-NeverActivated -- NEVER_ACTIVATED (license-logic)

- [ ] **Business Basic is offered unconditionally as a right-size candidate with no tenant-family / 300-seat Business-cap qualification, in a 3,296-user Enterprise-scale reference tenant where every one of the 20 fired samples carries it.**
  - Branch: closing right-size candidate text (both the with-tradeoffs and no-tradeoffs variants)
  - Code: `scenarios/271-NeverActivated.ps1:110-114`
  - Evidence: Lines 111 and 113 always render 'Right-size candidate: E1 or Business Basic'. The Business family is hard-capped at 300 seats tenant-wide, and sibling scenarios (190-Arbitrage, 278-BundleOpportunity) deliberately gate any Business-family recommendation on TenantFamily and a 250-combined-seat eligibility check precisely because the option is often not actionable at enterprise scale; this scenario has access to the same $tenant context but never consults it. All 5 evidence samples ('Right-size candidate: E1 or Business Basic, if desktop apps are not needed.') present the option without the cap caveat. Not flatly wrong advice (20 users could fit under 300), but it omits a real eligibility constraint the tool already knows about, and cross-family Enterprise+Business mixing is a management trade-off the prose never surfaces.
  - Real sample: > No desktop Office activations on any tracked platform. Office apps used on web in the report period (Word, Excel). Right-size candidate: E1 or Business Basic, if desktop apps are not needed.
  - Suggested direction: Mirror 190's approach: consult $tenant.TenantFamily / E1ToBasicEligible (or BusinessFamilyConsumed) and either drop the Business Basic mention for ineligible Enterprise tenants or append a '(Business family is capped at 300 seats tenant-wide)' qualifier.

### 172. [MEDIUM] 272-ExternalSharingReview -- EXTERNAL_SHARING (relevance)

- [ ] **The only remediation path offered is buying Purview add-ons; the no-cost governance alternative (review whether the external sharing itself is appropriate / tighten OneDrive-SharePoint sharing settings) is never surfaced, so a spend recommendation is the sole option on a Review-confidence Tier-3 finding.**
  - Branch: single base rec (only emit path)
  - Code: `scenarios/272-ExternalSharingReview.ps1:38`
  - Evidence: Line 38's second sentence: 'If this volume or data sensitivity warrants compliance controls, adding Purview add-ons (DLP/Information Protection) may be appropriate.' For a heavy external sharer flagged precisely because sharing MAY be risky, the first-line consultant response is usually to validate the sharing pattern or scope tenant sharing controls -- both free -- before licensing per-user DLP/AIP. The house 'both options visible' rule cuts both ways: this branch presents license acquisition as the only path when a compliance-preserving non-spend alternative exists in exactly this context. With only 2/3296 users firing, the finding is well-scoped, but each rendered card reads as a one-sided upsell.
  - Real sample: > User shared 30 files externally in D90 but lacks advanced compliance coverage (DLP/Information Protection). If this volume or data sensitivity warrants compliance controls, adding Purview add-ons (DLP/Information Protection) may be appropriate.
  - Suggested direction: Add a second option clause: review whether the external-sharing volume is business-legitimate (and consider tenant/site sharing-setting restrictions) OR add Purview coverage if the data sensitivity warrants it.

### 173. [MEDIUM] 273-DuplicatePersonReview -- DUPLICATE_PERSON (relevance)

- [ ] **The rec text's same-person explanations (rehire, name change, role-transition leftover) omit the deliberate secondary admin account, which is the dominant real firing case (4 of 5 samples are adm*-prefixed pairs), where the suggested account consolidation is counter to security best practice.**
  - Branch: single base rec (the only .Text branch in the scenario)
  - Code: `scenarios/273-DuplicatePersonReview.ps1:40`
  - Evidence: Samples 1/3 are a user@ / adm-user@ pair and samples 2/5 a second such pair -- classic intentionally-separate privileged accounts (adm prefix, same display name). For that population the finding IS the same person, so the text's 'consolidating to a single account may be worth reviewing' points the reader toward merging a deliberately-segregated admin identity into a daily-driver account, which contradicts standard privileged-access guidance (separate admin accounts are recommended practice). The text hedges on coincidental name matches but never names the intentional-admin-account case as a legitimate, keep-as-is outcome, so the dominant firing population reads as unresolved noise or, worse, a consolidation nudge.
  - Real sample: > This account's display name matches another licensed account in the tenant (adm.user@redacted.local). Common names can coincidentally match -- verify before acting. If this represents the same person (for example a rehire, name change, or a leftover account from a role transition), consolidating to a single account may be worth reviewing.
  - Suggested direction: Add a third disposition to the text: a deliberately separate admin/service identity (e.g. adm*-prefixed) with the same display name is a legitimate pattern and should NOT be consolidated -- the actionable review there is whether the secondary account needs the licenses it holds (which 060-AdminReview covers), not account consolidation. Optionally soften 'consolidating to a single account' so it is explicitly conditioned on the accounts not being an intentional privileged/unprivileged split.

### 174. [MEDIUM] 275-StandaloneExoShelfware -- EXO_SHELFWARE (license-logic)

- [ ] **The 'free shared mailbox' alternative is offered without checking the user's actual mailbox size or archive status (both available on ctx), so for an EXCHANGEENTERPRISE (Plan 2) holder with a >50 GB mailbox or an active In-Place/Online Archive the promised free conversion is not actually free.**
  - Branch: base rec -- shared-mailbox-conversion alternative sentence
  - Code: `scenarios/275-StandaloneExoShelfware.ps1:70`
  - Evidence: Line 70: 'it may be a candidate for conversion to a free shared mailbox (under 50 GB) rather than outright removal'. The '(under 50 GB)' parenthetical hedges size but the scenario never reads ctx.MailboxSizeMB to tailor the sentence, and nothing covers the archive case: a shared mailbox retaining an active archive requires an Exchange Online license under Microsoft licensing, so a Plan 2 user with HasArchiveMailbox=true would be steered toward a 'free' conversion that still needs a paid license (or silently loses the archive on license removal -- the 30-day-grace warning at the end of the text covers primary mailbox content but does not mention archive data). Scenario 020/080 treat active archive as a distinct sub-case; this branch does not.
  - Suggested direction: When ctx.HasArchiveMailbox is true (or MailboxSizeMB > ~46080), swap or annotate the alternative sentence: state that the archive/size means the shared-mailbox route still requires a license, and that removal also deletes archive content -- keeping the both-options rule honest for the Plan 2 population this scenario explicitly targets.

### 175. [MEDIUM] 278-BundleOpportunity -- BUNDLE_OPPORTUNITY (license-logic)

- [ ] **Consolidating an OFFICESUBSCRIPTION (Microsoft 365 Apps for enterprise) holder into Business Standard silently downgrades the desktop-app tier to Apps for business (loses shared computer activation, Group Policy/enterprise management support), but the High-confidence rec text presents the move as a pure win with no capability caveat.**
  - Branch: Both paths when the standalone app SKU is OFFICESUBSCRIPTION (Apps for enterprise)
  - Code: `scenarios/278-BundleOpportunity.ps1:35-37, 60-61, 82-83`
  - Evidence: Line 35 includes OFFICESUBSCRIPTION (15.44/mo Apps for enterprise) in the same allowlist as O365_BUSINESS/SMB_BUSINESS (11.50/mo Apps for business). Lines 60 and 82 render identical 'saves EUR X/mo ... 1 TB OneDrive included' prose regardless of which app SKU is held; nothing warns that Business Standard bundles the *business* app tier. A customer who deployed Apps for enterprise for shared-computer activation (RDS/VDI) or GPO servicing would follow this advice and break those deployments. Confidence='High' (lines 61, 83) is disproportionate for the OFFICESUBSCRIPTION case.
  - Suggested direction: When $appSku -eq 'OFFICESUBSCRIPTION', append a caveat naming the enterprise-app features not carried over (shared computer activation, device-based/GPO management) and consider demoting that sub-case to Confidence='Review'.

### 176. [MEDIUM] 280-UsageObservations -- WEB_MOBILE_ONLY (metrics)

- [ ] **'No desktop apps used - uses web/mobile only' claims more than is measured: the underlying report tracks only Outlook/Word/Excel/PowerPoint/OneNote, so a user running the Teams desktop client (or Access/Publisher desktop) daily is still told they use 'web/mobile only'.**
  - Branch: NoDesktopApps + desktop entitlement (elseif branch)
  - Code: `scenarios/280-UsageObservations.ps1:76-79`
  - Evidence: UserContext.psm1:127 hardcodes $appNames = Outlook/Word/Excel/PowerPoint/OneNote; Teams desktop usage is tracked separately as TeamsUsesDesktop (UserContext.psm1:249-258) and is never consulted here. NoDesktopApps = ($usesWeb -and -not $usesDesktop) (UserContext.psm1:143). Sibling scenario 255 explicitly distinguishes UsesDesktop from TeamsUsesDesktop for exactly this reason. The categorical prose 'No desktop apps used' is therefore falsifiable by the customer for a Teams-desktop-heavy user, undermining trust in the observation even though the advice itself stays hedged.
  - Suggested direction: Scope the claim to what is measured ('No Office desktop app usage (Outlook/Word/Excel/PowerPoint/OneNote)') and/or also require -not $ctx.TeamsUsesDesktop before asserting web/mobile-only.

### 177. [MEDIUM] 280-UsageObservations -- NO_APP_CLIENT (relevance)

- [ ] **The NO_APP_CLIENT text states an observation with a speculative explanation but no action, contradicting the file's own emit rule ('Only emits for non-suite users where the observation leads to a concrete standalone action', line 4).**
  - Branch: no desktop/web/mobile app usage but HasAnyActivity
  - Code: `scenarios/280-UsageObservations.ps1:73 (vs. stated rule at line 4)`
  - Evidence: The rendered text (line 73) ends after listing possible causes (delegated access, forwarding, background sync) - unlike LOW_EXCHANGE ('The current Exchange plan may be worth reviewing') and WEB_MOBILE_ONLY ('A web-only license may be sufficient'), it never tells the consultant what to review or decide. Per the rubric's savings=0 test, this reads as noise unless a review step is named (e.g. verify whether the mailbox is effectively shared/forwarded and whether the license class matches that pattern).
  - Suggested direction: Append an advisory action, e.g. '-- review whether this account is effectively used as a shared/forwarded mailbox and whether a mailbox-only plan would fit.'

### 178. [MEDIUM] 285-PurviewUnderutilized -- PURVIEW_UNDERUTILIZED (metrics)

- [ ] **'Audio Conferencing (N meetings organized)' equates ordinary Teams meeting organization with Audio Conferencing usage -- organizing Teams meetings requires no Audio Conferencing entitlement (dial-in/dial-out is the AC feature), so the count does not evidence the E5 workload it is attached to.**
  - Branch: shared $e5Workloads builder (Audio Conferencing leg) and the PURVIEW_DLP_EXCLUDED negative list
  - Code: `scenarios/285-PurviewUnderutilized.ps1:68,213,263`
  - Evidence: Line 68 appends "Audio Conferencing ($($ctx.TeamsMeetingsOrganized) meetings organized)" to $e5Workloads; any user who organizes normal VoIP-only Teams meetings on any suite would satisfy this, gets told this E5 capability is 'detected'/'in use', and trips the line 213 suppression. Line 263 mirrors it negatively ('no Audio Conferencing meetings organized') -- a phrase that conflates two different things.
  - Suggested direction: Reword to 'organizes Teams meetings (N in period) -- verify whether PSTN dial-in (Audio Conferencing) is actually used before treating this as an E5 blocker', or drop it from the suppression condition and keep it as a caveat only.

### 179. [MEDIUM] 285-PurviewUnderutilized -- PURVIEW_DLP_EXCLUDED (metrics)

- [ ] **Line 263 asserts 'no MDO non-built-in protection' as measured fact, but ctx.MdoCoverageNonBuiltIn defaults to false/empty when MDO coverage was never checked (-SkipEXO or EXO connection failure) -- an unmeasured zero asserted as a confirmed zero, and the scenario never consults tenant.MdoCoverageChecked.**
  - Branch: final rec text's list of asserted negatives
  - Code: `scenarios/285-PurviewUnderutilized.ps1:77,263`
  - Evidence: The scenario's only data gates are ComplianceData.Loaded (line 30) and DependsOn ActivityData; MDO coverage comes from the separate ExoData collection whose availability is signalled via TenantContext.MdoCoverageChecked (per the module contract), which this file never reads. On a -SkipEXO run the rec would still print the full confirmed-negative list including the MDO clause. The rubric explicitly flags zero-counts asserted without the source having loaded.
  - Suggested direction: Condition the MDO clause on tenant.MdoCoverageChecked; when unchecked, replace with 'MDO policy coverage not assessed in this run (Exchange Online collection skipped)'.

## LOW (4)

### 180. [LOW] 116-CloudLicensingHealth -- TRIAL_LICENSE (wording)

- [x] **The expired branch renders '(expired N days ago)' and then tells the customer to plan 'before the trial expires' -- the sentence contradicts its own parenthetical in the same breath.** _(moot: RC2, PR #42 -- 116-CloudLicensingHealth.ps1 retired, see finding #42)_
  - Branch: expired-trial variant of daysNote (daysLeft < 0)
  - Code: `scenarios/116-CloudLicensingHealth.ps1:36-37`
  - Evidence: Line 36 builds daysNote = " (expired N days ago)" when daysLeft -lt 0, but line 37 appends the one-size-fits-all closing 'Plan for conversion to a paid subscription or migration to an alternative SKU before the trial expires.' For an already-expired trial that advice is impossible to follow as written, and it also misstates the situation: an expired trial subscription is in Microsoft's grace/disabled/deleted lifecycle, so the real urgency is service restoration and data-retention deadlines, not pre-expiry planning. No live sample exists (0 users fired in the reference tenant), but the rendered string is fully determined by lines 36-37.
  - Real sample: > "<SKU> is on a trial subscription (expired 12 days ago). Plan for conversion to a paid subscription or migration to an alternative SKU before the trial expires." (constructed from lines 36-37; branch never fired in reference tenant)
  - Suggested direction: Branch the closing sentence: for daysLeft < 0 say something like 'The trial has already lapsed -- review whether the subscription is in its grace or disabled period and whether conversion or data export is needed before Microsoft deletes the data.' Keep the current 'before the trial expires' wording only for the days-remaining and no-date branches.
  - Severity: reviewer said HIGH, verifier corrected to LOW

### 181. [LOW] 160-RoomEquipment -- ROOM_EQUIPMENT (metrics)

- [ ] **When the non-room list mixes priced and unpriced SKUs, the text lists ALL of them but the quoted 'Potential annual savings' sums only the priced ones -- the reader parses the euro figure as covering the whole listed set, and the 'no pricing data -- verify cost' caveat exists only in the all-unpriced else branch.**
  - Branch: mixed branch, priced path (nonRoomAnnual > 0) with a mixed priced+unpriced non-room SKU set
  - Code: `scenarios/160-RoomEquipment.ps1:60-66 (caveat only at :68)`
  - Evidence: Line 60 joins every $userNonRoomSkus name into $nonRoomFriendly; line 61 sums Get-SkuMonthlyPrice per SKU (unpriced SKUs contribute 0 -- the else branch at lines 67-69 shows the code anticipates zero-priced SKUs); line 65 renders 'also carries <A; B>. The non-room license(s) may be candidates for removal. Potential annual savings: EUR<sum of A only>'. A room carrying one priced and one unpriced non-room SKU reports an understated figure attributed to both, with no disclosure that one SKU's cost is unknown.
  - Suggested direction: When the set is mixed, append the existing unpriced caveat naming which SKU(s) lack pricing (e.g. 'no pricing data available for <B> -- savings shown covers <A> only').
  - Severity: reviewer said MEDIUM, verifier corrected to LOW

### 182. [LOW] 235-OneDriveKioskWaste -- OD_KIOSK_WASTE (license-logic)

- [ ] **The over-quota text groups E3 under 'a plan that included OneDrive Plan 1 (E3, Business Standard, Business Premium -- 1 TB)', but E3 carries OneDrive for Business Plan 2 with 1+ TB expandable to 5 TB, so the plan tier is mislabeled and the capacity understated in customer-facing licensing prose.**
  - Branch: over-quota branch (usagePct >= 100)
  - Code: `scenarios/235-OneDriveKioskWaste.ps1:46`
  - Evidence: Line 46: 'a license downgrade from a plan that included OneDrive Plan 1 (E3, Business Standard, Business Premium -- 1 TB)'. Microsoft Learn ('Changing from a Microsoft 365 E plan to a Microsoft 365 F plan', verified 2026-07-09) states E3/E5 OneDrive is '1+ TB storage ... Up to 5 TB of initial OneDrive storage per user based on the default quota'; only the Business family and O365 E1 carry OneDrive Plan 1 at a fixed 1 TB. A licensing-audit deliverable mislabeling E3's OneDrive tier undercuts credibility and could steer a reader to believe E3 caps at 1 TB.
  - Suggested direction: Reword to e.g. '...from a plan with full OneDrive storage (Business Standard/Premium -- OneDrive Plan 1, 1 TB; E3 -- OneDrive Plan 2, 1 TB or more)' or drop the plan-tier label and just say '1 TB or more'.
  - Severity: reviewer said MEDIUM, verifier corrected to LOW

### 183. [LOW] 272-ExternalSharingReview -- EXTERNAL_SHARING (wording)

- [ ] **Customer-facing prose renders the raw internal ReportPeriod token ('in D90') instead of a human-readable window, so the reader cannot tell what time period the 81/30-file counts cover.**
  - Branch: single base rec (only emit path)
  - Code: `scenarios/272-ExternalSharingReview.ps1:36-38`
  - Evidence: Line 36 pulls $tenant.ReportPeriod verbatim ('D90'/'D30'/'D180') and line 38 splices it into the sentence. Both real rendered samples confirm: 'User shared 81 files externally in D90 but lacks...'. 'D90' is a Graph API period code, meaningless to the report consumer; every other activity-enriched scenario phrases this as e.g. 'in the last 90 days'. Since the whole finding is a period-scoped activity metric, an opaque window label leaves the headline number uninterpretable.
  - Real sample: > User shared 81 files externally in D90 but lacks advanced compliance coverage (DLP/Information Protection). If this volume or data sensitivity warrants compliance controls, adding Purview add-ons (DLP/Information Protection) may be appropriate.
  - Suggested direction: Map the ReportPeriod token to prose once ('the last 90 days') before interpolation, mirroring how sibling scenarios phrase their activity windows.
  - Severity: reviewer said MEDIUM, verifier corrected to LOW

## LOW -- reviewer-reported, not adversarially verified (89)

- [ ] **020-SharedMailbox / SHARED_MAILBOX** (wording) -- The safe-removal text says the same thing twice and the first sentence's phrase 'a user license under 50 GB' attaches the size to the license instead of the mailbox. [`scenarios/020-SharedMailbox.ps1:126`]
- [ ] **020-SharedMailbox / SHARED_MAILBOX** (relevance) -- Every rec this scenario emits concerns a sign-in-ENABLED shared mailbox account (disabled ones route to 010), yet no branch mentions Microsoft's 'always block sign-in for the shared mailbox account' guidance or advises checking for direct-use activity before the Tier-1 reclaim. [`scenarios/020-SharedMailbox.ps1:17,124-130`]
- [ ] **025-NonHumanPremium / NON_HUMAN_PREMIUM** (wording) -- Customer-facing prose embeds the raw partnumber 'EXCHANGEENTERPRISE' ('no pricing data available for EXCHANGEENTERPRISE -- verify cost before acting') where the friendly name 'Exchange Online Plan 2' already appears earlier in the same sentence. [`scenarios/025-NonHumanPremium.ps1:43`]
- [ ] **025-NonHumanPremium / NON_HUMAN_PREMIUM** (wording) -- For rooms the subject label is raw $ctx.MailboxType, which likely renders the EXO RecipientTypeDetails token ('RoomMailbox is holding a premium user suite...') instead of a readable 'Room Mailbox'. [`scenarios/025-NonHumanPremium.ps1:35`]
- [ ] **026-NonHumanAddon / NON_HUMAN_ADDON** (license-logic) -- Removal is presented as the only disposition ('may be candidates for removal'); reallocation of the seat to an active human user is the standard alternative for these add-ons (especially Copilot, which is typically on annual commitment where mid-term removal realizes nothing until renewal), and the sibling Copilot scenario's own vocabulary already uses 'reallocate'. [`scenarios/026-NonHumanAddon.ps1:78`]
- [ ] **026-NonHumanAddon / NON_HUMAN_ADDON** (wording) -- For a room or equipment account the customer-facing sentence opens with the raw EXO recipient-type token -- 'RoomMailbox is holding user-interactive add-on license(s)...' -- instead of friendly prose, and the shared-mailbox label ('Shared mailbox') is case-inconsistent with 025's ('Shared Mailbox'). [`scenarios/026-NonHumanAddon.ps1:73`]
- [ ] **028-DeviceAccount / DEVICE_ACCOUNT** (wording) -- 'Typical path: exclude the account from CA/MDO policy scope (device-managed accounts don't need full CA/MDO coverage)' is directive-leaning ('exclude the account') and makes an unhedged blanket security claim -- many tenants deliberately keep kiosk accounts inside device-compliance CA policies. [`scenarios/028-DeviceAccount.ps1:82`]
- [ ] **028-DeviceAccount / DEVICE_ACCOUNT** (relevance) -- When Intune device data failed to load and no policy scope exists, the entire rec collapses to 'Device-managed account. Annual cost: EUR X.' -- a savings=0 informational line with zero actionable content and no acknowledgment that the device inventory could not be verified. [`scenarios/028-DeviceAccount.ps1:52-54,115`]
- [ ] **030-NeverSignedIn / NEVER_SIGNED_IN** (wording) -- The 'genuinely ambiguous' framing omits the strongest fact available -- no recorded sign-in in the 6+ years SINCE April 2020 -- which is what actually justifies the full AnnualCost savings the rec still books. [`scenarios/030-NeverSignedIn.ps1:116-119,125`]
- [ ] **040-Dormant / DORMANT** (wording) -- The cost suffix has no terminating period, so when the retention note follows it the rendered text runs two sentences together: 'Annual cost: €104,40 Note: the last-sign-in date comes from...'. [`scenarios/040-Dormant.ps1:84,94-96`]
- [ ] **050-NoActivity / NO_ACTIVITY** (wording) -- Day counts are always pluralized, producing customer-visible '1 days ago' in real output. [`scenarios/050-NoActivity.ps1:134,137`]
- [ ] **060-AdminReview / ADMIN_REVIEW** (wording) -- 'retain Entra ID P2' names a specific standalone SKU even when $hasPimLicense was satisfied by ENTRA_ID_GOVERNANCE or ENTRA_SUITE (or by P2 arriving inside a bundle via EffectiveSkuSet), so a Suite-only holder is told to retain a SKU they do not hold; separately, 'the user no longer holds a PIM-licensed SKU' asserts a past holding the tool never observed. [`scenarios/060-AdminReview.ps1:41-46 (and :44 for 'no longer')`]
- [ ] **070-DuplicateDetection / DUPLICATE_NOTE** (wording) -- The caveat's framing 'rollout completes August 1, 2026 ... verify the service plan is already present before removing' is correct today (2026-07-09) but goes stale in under a month; after the completion date the verify-first hedge reads as if the inclusion were still uncertain. [`scenarios/070-DuplicateDetection.ps1:114-121`]
- [ ] **082-FrontlineComplianceBreach / FRONTLINE_COMPLIANCE** (wording) -- 'F-series licenses only entitle web and mobile apps' overstates Microsoft 365 F1's rights - the repo's own 080-FrontlinePipeline F1 note states F1 Office web apps are VIEW-ONLY with no mailbox/OneDrive rights - so for an M365_F1 holder (in the $fSeriesSkus list, line 14) the sentence grants entitlements the SKU does not have. [`scenarios/082-FrontlineComplianceBreach.ps1:14, :62`]
- [ ] **082-FrontlineComplianceBreach / FRONTLINE_COMPLIANCE** (wording) -- The parenthetical always renders 'on Windows/Mac' even when every counted activation is on a single platform, so a Windows-only case reads as if Mac activations were observed too. [`scenarios/082-FrontlineComplianceBreach.ps1:48-51, :62`]
- [ ] **085-SuiteInversion / SUITE_INVERSION** (wording) -- Neither branch uses any advisory framing -- 'upgrading to M365 E5 saves EUR 9,19/mo' reads as a directive conclusion, violating the advisory-tone house rule that mandates 'consider whether' / 'may be a candidate for' phrasing. [`scenarios/085-SuiteInversion.ps1:47,51`]
- [ ] **085-SuiteInversion / SUITE_INVERSION** (metrics) -- There is no price guard on the SPE_E5 lookup: if the pricing row were ever absent, Get-SkuMonthlyPrice's zero return would render 'Full M365 E5 costs EUR 0,00/mo' and book the user's entire combined spend as savings. [`scenarios/085-SuiteInversion.ps1:41-42,47`]
- [ ] **085-SuiteInversion / E5_CONSOLIDATION** (wording) -- 'not cheaper, but consolidates to a single SKU' never quantifies the actual cost increase (e.g. +EUR 8.17/mo, ~+EUR 98/yr for a real sample) nor names any capability gained, so a cost-optimization report is suggesting paying more with no stated benefit or magnitude. [`scenarios/085-SuiteInversion.ps1:51`]
- [ ] **090-TeamsUnbundling / TEAMS_UNBUNDLING** (wording) -- The raw Graph period token leaks into customer-facing prose: every real sample reads '0 Teams activity in D90' instead of 'in the last 90 days', unexplained jargon in a consulting deliverable and inconsistent with the enrichment convention used elsewhere (e.g. '0 calls / 12 meetings in the last 90 days'). [`scenarios/090-TeamsUnbundling.ps1:54,64,67`]
- [ ] **090-TeamsUnbundling / TEAMS_UNBUNDLING** (wording) -- Singular counts render with plural nouns in the contrast note -- real samples show '1 SharePoint actions', and the same pattern would produce '1 emails' / '1 OneDrive actions'. [`scenarios/090-TeamsUnbundling.ps1:58-60`]
- [ ] **091-TeamsStandaloneShelfware / TEAMS_STANDALONE_SHELFWARE** (metrics) -- Neither branch states the measurement window -- '0 Teams activity' and 'no use of the bundled ... mailbox, Office for the Web, or OneDrive' read as lifetime facts when they are ReportPeriod-window counts (default 90 days). [`scenarios/091-TeamsStandaloneShelfware.ps1:48,51`]
- [ ] **095-Shelfware / INACTIVE_ADDON** (wording) -- The rendered prose interpolates the raw ReportPeriod token, producing customer-facing jargon like 'organized 0 meetings in D90' instead of 'in the last 90 days'. [`scenarios/095-Shelfware.ps1:25, 69, 72`]
- [ ] **100-CopilotAdoption / COPILOT_PREREQUISITE** (wording) -- The illustrative qualifying-plan list is an imprecise paraphrase of Microsoft's list: 'Education A1-A5' implies nonexistent A2/A4 tiers, 'E1-E5' blends the O365-only E1 into one range, and qualifying standalone OneDrive/Planner/Project/Visio plans are omitted while 'standalone Exchange/SharePoint/Teams' are named. [`scenarios/100-CopilotAdoption.ps1:66`]
- [ ] **106-PstnCallingPlanRightsize / PSTN_RIGHTSIZE** (wording) -- 'Note: getPstnCalls does not report Telstra calling plans' quotes a raw Graph API function name in customer-facing prose, and the caveat is largely inapplicable to the flagged population (Telstra Calling is a separate Australian operator SKU; a user flagged here holds Microsoft's MCOPSTN2, whose calls ARE in the log). [`scenarios/106-PstnCallingPlanRightsize.ps1:89,94`]
- [ ] **110-ComplianceGaps / PIM_COMPLIANCE** (wording) -- When the user holds only ACTIVE PIM role assignments the text still offers 'removing the PIM-eligible role assignment' as the remediation, mismatching its own detail string ('N active role(s)'); and sentence 2 ('PIM requires Entra ID P2 or Entra ID Governance') silently drops Entra Suite, which sentence 1 listed as a qualifying entitlement. [`scenarios/110-ComplianceGaps.ps1:42-45`]
- [ ] **110-ComplianceGaps / RISK_CA_COMPLIANCE** (wording) -- The text hardcodes the singular ('targeted by a risk-based Conditional Access policy' / 'excluding this user from the risk-based CA policy') while ctx.RiskPolicies is a semicolon-joined list that can name multiple policies, producing 'a ... policy (PolicyA; PolicyB)' when more than one risk policy matches. [`scenarios/110-ComplianceGaps.ps1:62`]
- [ ] **115-OverlappingLicense / LICENSE_ERROR** (wording) -- The customer-facing text renders raw SKU partnumbers ('SPE_E3: CountViolation') instead of friendly names, diverging from the repo's Resolve-SkuFriendlyName convention that the sibling OVERLAPPING field already follows. [`scenarios/115-OverlappingLicense.ps1:41`]
- [ ] **115-OverlappingLicense / LICENSE_ERROR** (license-logic) -- The fallback guidance 'review group-based licensing in Entra ID' presumes the failed assignment is group-based, but license assignment error states are also collected from DIRECT assignments, so a direct-assignment error with an unmatched code sends the admin to the wrong place. [`scenarios/115-OverlappingLicense.ps1:36-37`]
- [x] **116-CloudLicensingHealth / TRIAL_LICENSE** (wording) -- 'Plan for conversion to a paid subscription or migration to an alternative SKU' is a directive imperative, not the advisory register ('consider whether', 'review whether') the house style mandates. _(moot: RC2, PR #42 -- scenario retired, see finding #42)_ [`scenarios/116-CloudLicensingHealth.ps1:37`]
- [ ] **120-ExoRightSizing / EXO_RIGHTSIZE** (wording) -- Line 39's comment contains the Unicode not-equal character in 'missing data ≠ zero', violating the project's ASCII-only rule for PowerShell source (post cp1252-shatter incident all PS files were scrubbed to ASCII). [`scenarios/120-ExoRightSizing.ps1:39`]
- [ ] **125-GuestReview / GUEST_REVIEW** (wording) -- The mailbox note splices the raw Exchange RecipientTypeDetails enum into customer prose, rendering 'has a UserMailbox mailbox' (or 'has a SharedMailbox mailbox') - an internal value plus a redundant noun. [`scenarios/125-GuestReview.ps1:56-59`]
- [ ] **125-GuestReview / GUEST_REVIEW** (relevance) -- The free-SKU branch is a hedged, zero-savings 'review whether intentional' note yet ships with Confidence='High' and Tier=1 - the tier column labels a no-waste informational observation as a full-removal finding, and house rules say hedged review branches carry Confidence='Review'. [`scenarios/125-GuestReview.ps1:18-23`]
- [ ] **130-LegacyServiceAccount / LEGACY_SERVICE** (wording) -- 'Potential savings: EUR X/yr.' is quoted as an unqualified figure one sentence before the same rec discloses Entra P1/MDO P1 add-on costs that erode it, so a CA/MDO-covered user's headline savings reads as net when it is gross. [`scenarios/130-LegacyServiceAccount.ps1:48-49,67,71`]
- [ ] **135-ForwardingMailbox / FORWARDING_MAILBOX** (relevance) -- In the dormant/never-signed-in branch, the CA half of the compliance note ('targeted by N CA policies... Converting to a Mail Contact would remove it from policy scope -- verify this is acceptable') implies active protection would be lost, but CA policies only exercise at interactive sign-in -- which this branch has just asserted is not happening -- so the more useful framing is CA scope cleanup, as sibling 010-DisabledAccount's note already does for blocked accounts. [`scenarios/135-ForwardingMailbox.ps1:33-35,42,75`]
- [ ] **140-SecurityGap / DEFENDER_REVIEW** (wording) -- The else-branch phrase 'with no new capabilities lost' is garbled -- it mixes the gain frame ('new capabilities') with the loss frame ('lost') into a sentence ('covers the same capabilities with no new capabilities lost') that says neither 'nothing is gained' nor 'nothing is lost' cleanly; the intended reassurance is that consolidation is capability-neutral. [`scenarios/140-SecurityGap.ps1:199 (rendered at 205)`]
- [ ] **140-SecurityGap / SECURITY_GAP** (wording) -- When the user holds more than one Business SKU the '; ' join produces 'Microsoft 365 Business Basic; Microsoft 365 Business Standard includes no...' -- a semicolon splice with singular verb agreement that reads like a truncated list and momentarily parses as two separate statements. [`scenarios/140-SecurityGap.ps1:35, 42`]
- [ ] **142-ComplianceCoverageReview / COMPLIANCE_COVERAGE** (wording) -- The phrase 'advanced compliance' means two different things across the two branches of the same scenario: the Business text counts plain DLP and Information Protection as 'advanced compliance capabilities', while the E3 text treats those as included baseline and reserves 'advanced Purview' for E5-exclusive features. [`scenarios/142-ComplianceCoverageReview.ps1:56,58`]
- [ ] **145-BusinessDowngrade / BIZ_DOWNGRADE** (wording) -- Neither the platform claim nor the activity figures quote the reporting window, so 'uses only web/mobile apps' and 'Activity: 4864 emails...' read as permanent characterizations rather than a 90-day snapshot. [`scenarios/145-BusinessDowngrade.ps1:44-48,51`]
- [ ] **155-UnlicensedData / UNLICENSED_DATA** (wording) -- Both branches quote the 30/60/93-day lifecycle anchored to 'license removal' with no hedge that the tool does not know when removal happened, so the reader cannot tell whether the countdown is just starting or nearly (or already) expired. [`scenarios/155-UnlicensedData.ps1:40,50`]
- [ ] **155-UnlicensedData / UNLICENSED_OD_DATA** (wording) -- The parenthetical '(retention policies and holds are honored)' attached to the no-billing deletion path invites the parse that holds will preserve the data, when Learn says that without Archive billing the data is deleted at 365 days even if retention policies or holds exist. [`scenarios/155-UnlicensedData.ps1:40`]
- [ ] **160-RoomEquipment / ROOM_EQUIPMENT** (wording) -- Every rec text uses a single dash as the section separator after the MailboxType lead-in ('RoomMailbox - resource account...'), violating the house rule that the in-text section separator is double-dash (--). [`scenarios/160-RoomEquipment.ps1:13,65,68,76`]
- [ ] **170-StorageWarnings / MAILBOX_STORAGE** (license-logic) -- The Kiosk branch presents 'Upgrading to Exchange Plan 1' as the only remedy, although Microsoft explicitly documents Exchange Online Archiving as a purchasable add-on for Exchange Online Kiosk -- a cheaper storage-relief alternative the sibling Plan 1 branch does present, so the single-option wording is an avoidable both-options omission. [`scenarios/170-StorageWarnings.ps1:62`]
- [ ] **175-PowerBIReview / PBI_OVERLAP** (wording) -- 'Annual savings if independent: EUR X' is ambiguous -- 'independent' has no referent in the sentence and a customer cannot tell it means 'if the two assignments are independent of a deliberate add-on billing arrangement'. [`scenarios/175-PowerBIReview.ps1:90`]
- [ ] **185-BundleConsolidation / BUNDLE** (relevance) -- The 'already has unified M365' skip list (line 22) contains only E3-side partnumbers (SPE_E3, SPE_E5 aside, MICROSOFT365_E3, Microsoft_365_E3_Extra_Features) and omits MICROSOFT365_E5 and the M365 EEA no-Teams unified SKUs, so a user already on an M365 E5-family SKU who co-holds the O365 E5 trio would still be told 'consolidating to the unified bundle is an option' for a bundle family they already own. [`scenarios/185-BundleConsolidation.ps1:22`]
- [ ] **190-Arbitrage / E3_TO_E1** (wording) -- Mailbox size is rendered as raw MB with stray decimals ('29981.1 MB', '32291.7 MB') while being compared against a GB limit in the same sentence, which reads as unpolished telemetry rather than consulting prose. [`scenarios/190-Arbitrage.ps1:77`]
- [ ] **190-Arbitrage / E1_TO_BASIC** (wording) -- The E1_TO_BASIC and E3_TO_BP texts carry no advisory hedge at all ('offers identical web/mobile capabilities at a lower price' / 'offers the same apps ... at a lower price'), unlike the sibling branches' 'may be worth considering' and 'verify ... before downgrading', and 'identical' is an absolute claim. [`scenarios/190-Arbitrage.ps1:49,102`]
- [ ] **195-FrankensteinSuite / FRANKENSTEIN_FRONTLINE** (wording) -- 'Business SKUs are limited to 300-seat tenants' misstates the licensing rule -- the 300-seat cap is per Business subscription, not a tenant-size limit, and the sibling FRANKENSTEIN_BUNDLE text at line 179 already phrases it correctly ('limited to 300 seats'). [`scenarios/195-FrankensteinSuite.ps1:119,121`]
- [ ] **195-FrankensteinSuite / FRANKENSTEIN_FRONTLINE** (wording) -- $crossFamilyNote uses a single spaced dash as its section separator ('require coordination - 300-seat Business cap...'), violating the house rule that in-text separators must be double dash (--). [`scenarios/195-FrankensteinSuite.ps1:32`]
- [ ] **200-EntraP2Downgrade / ENTRA_P2_DOWNGRADE** (license-logic) -- There is no unpriced-target guard: if AAD_PREMIUM were absent from the pricing CSV, Get-SkuMonthlyPrice returns 0.00, the savings>0 guard at line 55 still passes, and the prose would render 'Entra ID P1 (EUR 0.00/mo)' while booking the FULL P2 cost as a Tier-2 downgrade delta - currently latent because both SKUs are priced. [`scenarios/200-EntraP2Downgrade.ps1:52-59`]
- [ ] **205-ExchangeKiosk / EXO_KIOSK** (metrics) -- 'for N Defender policies' counts every semicolon-separated entry of ctx.MdoPolicyCoverage, but the orchestrator's domain-based MDO fallback appends a 'DomainScope:<domain>' marker to that field, which would be counted (and implicitly labelled) as a Defender policy. [`scenarios/205-ExchangeKiosk.ps1:76-79`]
- [ ] **205-ExchangeKiosk / EXO_KIOSK** (wording) -- Two readability nits: the '(< 2 GB)' parenthetical after the storage figure never says it refers to the Kiosk mailbox cap (a customer cannot tell why 2 GB matters), and the note's closing clause 'add to retain coverage or exclude from scope' is terse imperative phrasing that sits at the directive edge of the advisory-tone rule. [`scenarios/205-ExchangeKiosk.ps1:81,87`]
- [ ] **210-ArchiveWaste / REDUNDANT_ARCHIVE** (metrics) -- "Plan 2 natively includes a 1.5 TB auto-expanding archive" overstates the out-of-box entitlement: the archive provisions at 100 GB, auto-expanding archiving must be explicitly enabled by an admin, and 1.5 TB is the incremental growth cap, not an included size. [`scenarios/210-ArchiveWaste.ps1:51`]
- [ ] **210-ArchiveWaste / REDUNDANT_ARCHIVE** (wording) -- The text asserts the mailbox 'has Exchange Plan 2' even when the Plan 2 entitlement is derived from an E3/E5 suite via EffectiveSkuSet expansion -- a customer checking their subscriptions will not find an 'Exchange Online Plan 2' license and may distrust the finding. [`scenarios/210-ArchiveWaste.ps1:41-51`]
- [ ] **210-ArchiveWaste / OVER_LICENSED_ARCHIVE** (wording) -- "Removing the add-on until the mailbox approaches X GB is an option" parses ambiguously -- 'removing ... until' reads as a continuous action rather than the intended 'remove now and revisit if/when the mailbox approaches its quota'. [`scenarios/210-ArchiveWaste.ps1:70`]
- [ ] **215-WindowsLicenseWaste / WINDOWS_WASTE** (wording) -- Line 27 embeds literal invisible Unicode characters (U+200B zero-width space and U+FEFF) inside a PowerShell string regex class, violating the repo's ASCII-only-in-PS-strings rule and inviting silent corruption on any future re-encode. [`scenarios/215-WindowsLicenseWaste.ps1:27`]
- [ ] **220-VisioSeeded / VISIO_SEEDED** (wording) -- 'the native app may be sufficient' is ambiguous: 'native app' conventionally means an installed desktop application, the opposite of the seeded WEB app the sentence intends, so a reader can parse it as 'the Visio desktop app is sufficient' -- an entitlement the user's suite does not include; the opening sentence is also a verbless fragment. [`scenarios/220-VisioSeeded.ps1:45`]
- [ ] **225-IntuneShelfware / INTUNE_SHELFWARE** (wording) -- hasDeviceLicenseOnly (line 22) only inspects the MATCHED Intune SKUs, so a normal human user holding e.g. E3 + a stray INTUNE_A_D gets prose describing their account as 'The device account or shared/kiosk terminal' -- the DEVICE_ACCOUNT deference at line 15 cannot cover them because 028 requires the ENTIRE SkuList to be device-class. [`scenarios/225-IntuneShelfware.ps1:15,20-22,37`]
- [ ] **226-IntuneDeviceStale / INTUNE_DEVICE_NEVER_SYNCED** (wording) -- Multi-device renderings pair a singular headline/figure with a plural fleet ('Never-synced device -- 3 enrolled Intune devices, enrolled 400d ago, never connected' -- which device?), and 'reclaiming the per-device Intune license' plus the full-stack euro figure implicitly assume a single INTUNE_A_D seat even though per-device licensing implies one license per enrolled device, so the quoted reclaim may understate for N>1. [`scenarios/226-IntuneDeviceStale.ps1:40-42, 81, 86, 88`]
- [ ] **227-IntuneEnrollmentGap / INTUNE_ENROLLMENT_GAP** (wording) -- The sentence first proposes 'Assigning ... a device license' and then states in the same sentence that device licenses 'don't need to be assigned to a specific device' -- self-contradictory guidance on the same action. [`scenarios/227-IntuneEnrollmentGap.ps1:57`]
- [ ] **227-IntuneEnrollmentGap / INTUNE_ENROLLMENT_GAP** (wording) -- For an unlicensed user the code zeroes ComplianceCost on the stated rationale that buying a license is unrealistic, but the identical rec text still leads with license-purchase options and quotes purchase costs, contradicting the branch's own rationale. [`scenarios/227-IntuneEnrollmentGap.ps1:57,59-62`]
- [ ] **230-DefenderOverlap / DEFENDER_OVERLAP** (wording) -- The rec text says the suite 'already includes this capability' without ever naming the capability, so the customer cannot verify the redundancy claim without independently knowing what e.g. THREAT_INTELLIGENCE or WIN_DEF_ATP delivers. [`scenarios/230-DefenderOverlap.ps1:164`]
- [ ] **230-DefenderOverlap / DEFENDER_OVERLAP** (wording) -- A standalone Microsoft Entra ID P2 redundancy renders in customer deliverables under Category 'Defender Overlap' / tag DEFENDER_OVERLAP, mislabeling an identity-license finding as a Defender finding in heatmap tiles and the Recommendation Category column. [`scenarios/230-DefenderOverlap.ps1:94,124-127,163`]
- [ ] **230-DefenderOverlap / DEFENDER_OVERLAP** (wording) -- Joining triggering suite names with ' + ' is ambiguous when a friendly name itself contains ' + ' (confirmed: EMSPREMIUM renders as 'Enterprise Mobility + Security E5'), and the relative clause 'which already includes' stays singular for a plural suite list. [`scenarios/230-DefenderOverlap.ps1:160,164`]
- [ ] **230-DefenderOverlap / DEFENDER_OVERLAP** (license-logic) -- EMS E5 genuinely bundles Defender for Identity and Defender for Cloud Apps, but 230 models it only in the EntraP2 trigger group, so a standalone ATA or ADALLOM_STANDALONE next to EMS E5 alone is never flagged by this scenario (false negative, money left unreported by 230 itself). [`scenarios/230-DefenderOverlap.ps1:97,121-127`]
- [ ] **232-EntraSuiteOverlap / ENTRA_SUITE_OVERLAP** (wording) -- Check 1's text is a bare declaration with no advisory action clause -- it asserts 'the standalone license is redundant' and quotes the overlap cost without any 'consider/review whether' framing. [`scenarios/232-EntraSuiteOverlap.ps1:48`]
- [ ] **235-OneDriveKioskWaste / OD_KIOSK_WASTE** (relevance) -- There is no shared-mailbox / room-equipment / non-human guard, so an enabled F3-licensed shared mailbox with residual OneDrive data would be described as a 'Frontline user' with forward-looking 'if storage needs continue to grow' framing, contradicting the file's own suppression rationale that the growth premise requires ongoing interactive user activity. [`scenarios/235-OneDriveKioskWaste.ps1:19-23,46,48`]
- [ ] **240-PowerBIProWaste / PBI_PRO_WASTE** (wording) -- The rec text says 'an E5 suite' without naming which held suite provides the Power BI Pro coverage, unlike sibling 070 whose text names the covering suite ('included in <suite>'). [`scenarios/240-PowerBIProWaste.ps1:50`]
- [ ] **245-SharePointMismatch / emdash-unicode-line32** (wording) -- Line 32 contains an em-dash, the only non-ASCII character in the file, violating the repo's ASCII-only policy for PowerShell files. [`scenarios/245-SharePointMismatch.ps1:32`]
- [ ] **245-SharePointMismatch / no-sharepoint-less-sku-implied** (wording) -- The phrase 'a license with fewer collaboration features may be more cost-effective' implies a SharePoint-less or SharePoint-lite license tier exists as the lever, when every realistic cheaper target (E1, F3, Business Basic) still includes SharePoint (Plan 1/Kiosk) -- the actual lever is a whole-suite downgrade. [`scenarios/245-SharePointMismatch.ps1:46`]
- [ ] **250-AudioConfShelfware / AUDIO_CONF_SHELFWARE** (wording) -- The savings-bearing text with the fallback basis jumps from 'organized 0 meetings and made 0 Teams calls' straight to 'If PSTN dial-in capability is not required' without ever stating that the held E5 includes Audio Conferencing, so the causal link the reader needs is missing -- while the savings=0 sibling branch does include that explanatory clause. [`scenarios/250-AudioConfShelfware.ps1:77 vs 81`]
- [ ] **250-AudioConfShelfware / AUDIO_CONF_SHELFWARE** (wording) -- The parenthetical evidence statement '(no calling-plan calls and no Audio Conferencing dial-in)' understates what was actually checked -- the file's own header says the profile covers conference dial-OUT rows (conf_out) too -- and, unlike sibling 106 which uses the same source, carries no Telstra-exclusion caveat. [`scenarios/250-AudioConfShelfware.ps1:61 (cf. header 6-7)`]
- [ ] **255-E3ToE1Downgrade / E3_TO_E1** (wording) -- When the CA+MDO add-on cost equals or exceeds the E3-E1 delta, [math]::Max floors the figure so the text reads 'Office 365 E1 ... at a lower cost ... Potential annual savings: €0.00' without telling the reader the downgrade is actually net-neutral or net-negative once add-ons are repurchased. [`scenarios/255-E3ToE1Downgrade.ps1:75,85,100`]
- [ ] **256-ExoOnlyDowngrade / EXO_ONLY_DOWNGRADE** (wording) -- In the Review branch the complianceNote still says the add-on cost 'has been netted out of any savings estimate' while that branch shows NO savings estimate -- it ends with the UN-netted full suite 'Annual cost: EUR X', so a reader can wrongly assume the displayed figure reflects the netting. [`scenarios/256-ExoOnlyDowngrade.ps1:175,198-199`]
- [ ] **256-ExoOnlyDowngrade / EXO_ONLY_DOWNGRADE** (metrics) -- '(N emails in the reporting period)' renders ctx.EmailTotal, which per 040's shared-mailbox comment aggregates send+receive (and possibly read) counts -- if read actions are summed, 'N emails' materially inflates what a reader takes as message volume. [`scenarios/256-ExoOnlyDowngrade.ps1:185,190,199`]
- [ ] **260-BizPremiumSecurityWaste / BIZ_PREMIUM_WASTE** (wording) -- The rec names three bundled security features (Intune, Defender for Business, Entra ID P1 -- header also lists AIP) but its evidence sentence covers only two signals (managed devices, scoped CA); Defender for Business onboarding and information-protection/label usage were never assessed, and the sentence implies the quoted evidence spans the whole stack. [`scenarios/260-BizPremiumSecurityWaste.ps1:2,17-25,63`]
- [ ] **265-F3ToF1Downgrade / F3_TO_F1** (wording) -- The text describes the account's email and OneDrive posture purely in terms of the F3 SKU ('a downgrade may be worth considering if email is not needed', 'OneDrive stays at the same 2 GB Kiosk allowance as F3'), but the scenario only requires that ONE held SKU is F3 (Select-Object -First 1) -- a co-held standalone (e.g. Exchange Online Plan 1 or OneDrive Plan 1) would make both statements misdescribe the account's effective entitlements. [`scenarios/265-F3ToF1Downgrade.ps1:14,68`]
- [ ] **270-StaleActivation / STALE_ACTIVATION** (wording) -- The action sentence 'Desktop app access may be worth reviewing' is desktop-specific, but the trigger (line 13) fires on ANY activated platform, including Android/iOS-only activations where 'desktop app access' is not what is stale. [`scenarios/270-StaleActivation.ps1:13,47`]
- [ ] **270-StaleActivation / STALE_ACTIVATION** (metrics) -- 'Annual license cost: €X' quotes ctx.AnnualCost — the user's ENTIRE license stack (all held SKUs) — inside a finding scoped only to the Apps-bearing SKU's activation, inviting a reader to take the full-stack figure as the amount at stake for this stale-activation observation. [`scenarios/270-StaleActivation.ps1:47`]
- [ ] **270-StaleActivation / STALE_ACTIVATION** (wording) -- The raw internal ReportPeriod token 'D90' leaks verbatim into customer-facing prose ('zero app usage in D90') instead of a human-readable period like 'the last 90 days'. [`scenarios/270-StaleActivation.ps1:35,47`]
- [ ] **271-NeverActivated / NEVER_ACTIVATED** (wording) -- The Business Basic fallback clause 'so it may still fit there' is emitted whenever the mailbox exceeds 50 GB, without checking the size against the Business Basic quota it just quoted -- a mailbox at or near 100 GB would render a self-contradictory sentence. [`scenarios/271-NeverActivated.ps1:63-70`]
- [ ] **272-ExternalSharingReview / EXTERNAL_SHARING** (wording) -- The parenthetical '(DLP/Information Protection)' is repeated verbatim in both sentences of a two-sentence rec, making the text read like boilerplate. [`scenarios/272-ExternalSharingReview.ps1:38`]
- [ ] **273-DuplicatePersonReview / DUPLICATE_PERSON** (wording) -- The sentence asserts a match with 'another licensed account' (singular) but $others can render a semicolon-joined list of multiple UPNs, making the grammar contradict the evidence shown in the same parenthesis. [`scenarios/273-DuplicatePersonReview.ps1:37-40`]
- [ ] **275-StandaloneExoShelfware / EXO_SHELFWARE** (relevance) -- The Conditional Access half of the policy warning implies removing this standalone EXO license has CA licensing dependencies, but standalone EXCHANGESTANDARD/EXCHANGEENTERPRISE bundle no Entra ID P1, so CA scope and enforcement are unaffected by removing the EXO SKU specifically. [`scenarios/275-StandaloneExoShelfware.ps1:60-62`]
- [ ] **278-BundleOpportunity / BUNDLE_OPPORTUNITY** (wording) -- 'Business SKUs limited to 300-seat tenants' misstates the constraint -- the 300-seat cap is per Business-family subscription seats, not a restriction to tenants of 300 users or fewer. [`scenarios/278-BundleOpportunity.ps1:60, 82`]
- [ ] **278-BundleOpportunity / BUNDLE_OPPORTUNITY** (wording) -- Neither rec text contains any advisory framing -- 'Consolidating into M365 Business Standard ... saves EUR X/mo' reads as a settled instruction, violating the advisory-tone house rule that every assessment use 'consider whether' / 'may be a candidate for' phrasing. [`scenarios/278-BundleOpportunity.ps1:60, 82`]
- [ ] **279-StandaloneAppsReview / STANDALONE_APPS** (license-logic) -- The suggested targets (F3 / O365 E1 / Business Basic) are full suites bundling Exchange, Teams and SharePoint, while the SKU being reviewed is a desktop-apps-only standalone -- the text calls this a 'downgrade' and never notes that a user who holds a separate mail plan alongside the Apps SKU would end up double-covered on Exchange/Teams if they adopt the suite. [`scenarios/279-StandaloneAppsReview.ps1:27,49,52`]
- [ ] **279-StandaloneAppsReview / STANDALONE_APPS** (wording) -- The sentence 'user only uses web/mobile versions' states a permanent behavior but is derived from a bounded activity window (ReportPeriod, default 90 days) that the text never mentions -- sibling scenarios consistently embed the window ('in the last 90 days'). [`scenarios/279-StandaloneAppsReview.ps1:52`]
- [ ] **280-UsageObservations / NO_APP_CLIENT** (wording) -- Both texts use a single ' - ' as the in-sentence section separator, violating the house rule that requires a double dash (--). [`scenarios/280-UsageObservations.ps1:73,79`]
- [ ] **280-UsageObservations / LOW_EXCHANGE** (wording) -- The quoted activity counts ('N sent, N received', 'N actions') omit the reporting window, so the reader cannot judge whether the volume is actually low. [`scenarios/280-UsageObservations.ps1:91,99`]

## Refuted by the adversarial pass (24) -- listed for transparency, no action

- **025-NonHumanPremium / NON_HUMAN_PREMIUM** -- claimed: SPE_E3_RPA1 is the E3 Unattended (RPA) suite -- a license that exists specifically FOR non-human automation -- yet when it matches, the rec asserts 'Non-human accounts typically do not require productivity suites' and steers toward EXO Plan 2, which would break an unattended Power Automate entitlement on an account genuinely running bot flows.
  - Refutation: The claimed harm scenario — a genuine unattended-RPA bot account being steered off SPE_E3_RPA1 toward EXO Plan 2 — cannot reach 025's rec text, for three compounding reasons verified in source: 1. Population gate (025 line 12): 025 fires ONLY on IsSharedMailbox or IsRoomOrEquipment accounts. ... (truncated; full reasoning in the sweep result JSON)
- **026-NonHumanAddon / NON_HUMAN_ADDON** -- claimed: The text states a shared/room/equipment account 'cannot launch Copilot, Visio, Power BI, or Project', but the scenario only fires on sign-in-ENABLED accounts (line 17 skips disabled), for which interactive use is possible-but-inappropriate rather than impossible -- a reader who knows the account is actually signed into (e.g. a Teams Rooms console account, or a shared mailbox someone logs into) can dismiss the finding as factually wrong.
  - Refutation: The mechanical facts are accurate (line 17 gates to accountEnabled accounts, verified via UserContext.psm1:77; line 78 says "cannot launch"), but they do not produce the claimed defect. (1) The reviewer's own key example, a Teams Rooms account, performs interactive sign-ins only on a locked-down ... (truncated; full reasoning in the sweep result JSON)
- **028-DeviceAccount / DEVICE_ACCOUNT** -- claimed: A kiosk account paying for INTUNE_A_D with ZERO enrolled devices gets only a savings=0 'Review whether a device was ever provisioned.' -- while DEVICE_ACCOUNT's firing suppresses 225-IntuneShelfware, the scenario that would book exactly this device-license shelfware as savings, so the reclaimable cost vanishes from the report and this branch's text never mentions reclaim as an option.
  - Refutation: The claim's core mechanism is false: 225-IntuneShelfware's zero-enrolled-devices branch (scenarios/225-IntuneShelfware.ps1:33-42) — including the dedicated INTUNE_A_D per-device text at line 37 — explicitly sets $rec.Savings = 0 (line 41, Confidence 'Medium', Tier 2). It never books the ... (truncated; full reasoning in the sweep result JSON)
- **070-DuplicateDetection / DUPLICATE_REVIEW** -- claimed: The hedged branch tells the customer to 'review coverage manually before removing' and demotes Confidence to 'Review', yet line 101 still books the full overlap cost as Savings for both branches -- violating the house rule that a hedged branch carries Savings=0 + Review, so unverified euros can land in the savings column.
  - Refutation: The claim's factual mechanics are accurate (scenarios/070-DuplicateDetection.ps1:92-95 set DUPLICATE_REVIEW/Review with a 'review coverage manually' hedge, and line 101 books $dupAnnualWaste for both branches), but the alleged defect — "unverified euros land in the savings column" — does not hold ... (truncated; full reasoning in the sweep result JSON)
- **082-FrontlineComplianceBreach / FRONTLINE_COMPLIANCE** -- claimed: The 'Office|Microsoft 365 Apps|M365 Apps' product regex can sweep a legacy-named Visio row ('Visio Pro for Office 365') into the desktop-Office activation count, and the skip list omits VISIOCLIENT/PROJECTPROFESSIONAL/PROJECTPREMIUM, so an F3 user legitimately holding Visio/Project Plan 2 would be told their desktop activation 'requires E3, E5, Business Standard/Premium, or a standalone Apps license' - wrong, it is entitled by the Visio/Project license they already hold.
  - Refutation: The claim's mechanical observations are accurate (the line-47 regex would match an 'Office'-containing string; the lines 28-40 skip list omits VISIOCLIENT/PROJECTPROFESSIONAL/PROJECTPREMIUM; the line-62 text omits Visio/Project as desktop entitlements), but the harm hinges entirely on the ... (truncated; full reasoning in the sweep result JSON)
- **082-FrontlineComplianceBreach / FRONTLINE_COMPLIANCE** -- claimed: Both-options rule violation: the text presents only the license-uplift path ('desktop activations require E3, E5, Business Standard/Premium, or a standalone Apps license... Review whether the F-series license is appropriate') and never mentions the zero-cost alternative of deactivating/uninstalling the desktop Office installation while keeping the F license - which is also the only remediation consistent with the ComplianceCost=0 the rec books.
  - Refutation: The claim fails on three grounds. 1) The rec text does not present a license uplift as the only path. Line 62 states a licensing FACT ("F-series licenses only entitle web and mobile apps -- desktop activations require E3, E5, Business Standard/Premium, or a standalone Apps license") and then closes ... (truncated; full reasoning in the sweep result JSON)
- **085-SuiteInversion / SUITE_INVERSION** -- claimed: The scenario consults no usage data (DependsOn=@()) yet asserts an unconditional 'upgrading to M365 E5 saves EUR X/mo', presenting consolidation as the only path when dropping an idle add-on can save strictly more.
  - Refutation: The claim's core assertions do not survive contact with the source files. 1. The 'unstated premise' is stated in-sentence. 085's text (scenarios/085-SuiteInversion.ps1:47) opens with the premise: "Has Microsoft 365 E3 + 3 E5-included add-on(s) (...) totalling EUR 67,15/mo. Full M365 E5 costs ... (truncated; full reasoning in the sweep result JSON)
- **090-TeamsUnbundling / TEAMS_UNBUNDLING** -- claimed: The non-human guard excludes shared mailboxes and room/equipment (line 14) but not phone resource accounts, so an auto-attendant/call-queue account co-holding a Teams-bundled suite (legacy pattern: resource account licensed with E1/E3 before or alongside the free virtual-user license) gets 'switch to the no-Teams SKU' advice that would break its call routing -- zero measured Teams activity is the EXPECTED state for a resource account.
  - Refutation: Two independent refutations. (1) The suggested guard is structurally a no-op in 090: ctx.IsPhoneResource (UserContext.psm1:399) is true only for PHONESYSTEM_VIRTUALUSER with no other paid SKU, and every SKU in 090's $teamsBundledSkus list is a paid suite — so any IsPhoneResource=true account has no ... (truncated; full reasoning in the sweep result JSON)
- **100-CopilotAdoption / AI_ADDON_OVERLAP / AI_OVERLAP_REVIEW** -- claimed: Both branches reduce Teams Premium's residual (non-Copilot-overlapping) value to 'webinar/branding', omitting Premium-only features that 'meetings organized' cannot measure -- advanced meeting protection (watermarking/E2EE), advanced Virtual Appointments, and the Queues app -- so a call-queue agent or Virtual Appointments scheduler with 0 organized meetings would have full TP savings booked at High confidence on an incomplete premise.
  - Refutation: The claimed harm — "a call-queue agent or Virtual Appointments scheduler with 0 organized meetings would have full TP savings booked at High confidence" via AI_ADDON_OVERLAP (100:174) — is prevented by existing deference. 095-Shelfware (Priority 95, runs first per ScenarioEngine.psm1:70-71) fires ... (truncated; full reasoning in the sweep result JSON)
- **100-CopilotAdoption / COPILOT_RECLAIM** -- claimed: The branch books the full annual Copilot cost as Savings while the only action the text proposes is reallocation, which by itself does not reduce spend -- the savings-realizing option (remove/true-down at renewal) is never mentioned, violating the both-options rule in the money direction.
  - Refutation: The quoted facts are accurate (scenarios/100-CopilotAdoption.ps1:124 proposes "Reallocating to a more active user may be worth considering" and line 125 books $copilotAnnual), but the claimed defect does not hold up as stated. 1. The removal/true-down option IS customer-visible in the same finding. ... (truncated; full reasoning in the sweep result JSON)
- **116-CloudLicensingHealth / TRIAL_LICENSE** -- claimed: A savings=0, Tier-3 informational finding at Priority 116 wins the user's primary category over genuine savings scenarios (120/135/145/150/170/190/205...), breaking the repo's own convention that savings-0 informational scenarios sit at 270-285.
  - Refutation: The mechanics are real (116-CloudLicensingHealth.ps1:5 Priority 116, :38 Savings=0; ScenarioEngine.psm1:228 lowest-Priority-wins; no cross-scenario deference), but the claimed customer-visible harm does not materialize and the cited convention is misstated. (1) The reporting layer already ... (truncated; full reasoning in the sweep result JSON)
- **120-ExoRightSizing / EXO_RIGHTSIZE** -- claimed: Both hedged sub-branches demote Confidence to 'Review' but still book the full Plan2-to-Plan1 delta (EUR 40.80/yr) into Savings, violating the house rule that a hedged/unverifiable branch carries Savings=0 + Confidence='Review'.
  - Refutation: The mechanics are as described (scenarios/120-ExoRightSizing.ps1:97 books the Plan2->Plan1 delta for both Review-demoted branches), but the claimed house-rule violation does not hold. The Savings=0+Review rule applies to the unmeasured-data class — branches reading a possibly-failed source (context ... (truncated; full reasoning in the sweep result JSON)
- **130-LegacyServiceAccount / LEGACY_SERVICE** -- claimed: The rendered 'MDO P1 (...) for N Defender policies' count is derived from ALL entries in ctx.MdoPolicyCoverage while the firing gate is the non-built-in flag, so N can include built-in-protection entries and the orchestrator's 'DomainScope:<domain>' fallback token -- overstating the number of actual custom MDO policies that drive the licensing requirement.
  - Refutation: The claim's central failure scenario is impossible by construction, and the residual counting behavior does not make the rendered sentence false. 1. DomainScope token cannot co-occur with a custom policy. In the orchestrator's MDO pre-pass (D:\M365-LOA-v2\M365-LOA-v08.ps1 lines 412-418), the ... (truncated; full reasoning in the sweep result JSON)
- **175-PowerBIReview / PBI_OVERLAP** -- claimed: When PBI_PREMIUM_PER_USER_ADDON has no price row, line 53 fabricates the add-on price as PPU/2 and the customer-facing text then quotes that invented figure as the actual add-on price ('Swapping to the PPU Add-On (EUR X/mo)') and books Savings computed from it -- contrary to the repo-wide unpriced-target guard convention (Review/savings=0, no invented figures, cf. 106/232/026).
  - Refutation: The PPU/2 fallback at scenarios/175-PowerBIReview.ps1:53 exists exactly as quoted, but it is dead code under the repo's own data: M365SkuPricing.csv:153 prices PBI_PREMIUM_PER_USER_ADDON at 8.50, and Get-SkuMonthlyPrice (Helpers.psm1:309-315) returns that value, so the line-53 condition ... (truncated; full reasoning in the sweep result JSON)
- **180-E5VoiceShelfware / E5_VOICE** -- claimed: 180 and 250-AudioConfShelfware recommend the identical SKU swap (SPE_E5->SPE_E5_NOPSTNCONF / ENTERPRISEPREMIUM->ENTERPRISEPREMIUM_NOPSTNCONF) keyed on different usage signals; if 250 does not defer to a prior E5_VOICE rec, a user with 0 Teams calls AND 0 audio-conferencing usage gets the same price delta booked twice.
  - Refutation: The claimed missing deference exists in the code. scenarios/250-AudioConfShelfware.ps1 line 51 explicitly checks `$priorResults.ContainsKey('E5_VOICE')` inside its suppression block (lines 46-53, commented "Suppress if already flagged for Tier 1 removal or E5 Voice already covers this") and returns ... (truncated; full reasoning in the sweep result JSON)
- **225-IntuneShelfware / INTUNE_SHELFWARE** -- claimed: 'has 0 enrolled devices' for the per-device INTUNE_A_D license is measured as devices attributed to THIS user account (ctx.ManagedDeviceCount), but shared/kiosk devices -- the intended use case for device licenses -- are commonly enrolled WITHOUT user affinity (DEM / self-deploying Autopilot) and attribute to no user, so the count reads 0 while the licensed devices are alive and managed.
  - Refutation: The underlying data observation is accurate but the claimed customer-visible harm is prevented by existing gating, and the branch never fired on the real reference tenant. 1. Attribution mechanics verified (claim's factual core is true): modules/EntraCollection.psm1:299-312 keys managed devices by ... (truncated; full reasoning in the sweep result JSON)
- **227-IntuneEnrollmentGap / INTUNE_ENROLLMENT_GAP** -- claimed: When INTUNE_A_D has no pricing row, the text silently renders the INTUNE_A user price labeled '(Device)', overstating the device-license cost roughly 4x.
  - Refutation: The fallback branch exists as described (227:49-51), but the claimed harm cannot manifest: M365SkuPricing.csv line 127 carries INTUNE_A_D,1.82, so Get-SkuMonthlyPrice 'INTUNE_A_D' returns 1.82 and the fallback to the INTUNE_A user price (6.90) is dead code in the shipped configuration — the ... (truncated; full reasoning in the sweep result JSON)
- **230-DefenderOverlap / DEFENDER_OVERLAP** -- claimed: The file's own deference rationale ('a user already flagged for FULL license removal must not also get a partial add-on-removal rec') is enforced only for NO_ACTIVITY/BACKGROUND_SYNC, not for the other full-removal scenarios that run earlier (NEVER_SIGNED_IN at Priority 30, DORMANT/DORMANT_ADMIN/AUTOMATION_ACCOUNT at 38-40), so a dormant or never-signed-in E5 user can receive both 'entire license may be removable' and a High-confidence 'this add-on may be removable' rec in the same row.
  - Refutation: The factual mechanics of the claim check out (230-DefenderOverlap.ps1:17 guards only NO_ACTIVITY/BACKGROUND_SYNC; nothing suppresses it on a NEVER_SIGNED_IN or DORMANT user, and 106-PstnCallingPlanRightsize.ps1:50-53 does defer to the wider Tier-1 set), but the claimed DEFECT does not survive ... (truncated; full reasoning in the sweep result JSON)
- **240-PowerBIProWaste / PBI_PRO_WASTE** -- claimed: The rec asserts 'an E5 suite that already includes Power BI Pro' and books the full standalone cost as savings without checking whether the suite's Power BI Pro service plan is disabled for this user -- and the deference chain means that, for all mainstream E5 suites, the disabled-plan case is essentially the ONLY population this scenario can still fire on, i.e. exactly the case where the advice is wrong.
  - Refutation: The claim's load-bearing evidence link is factually wrong. It asserts SkuInventory.psm1:570-580 puts the 'POWER_BI_PRO' string ID into UserDisabledPlansMap when an E5 assignment disables the Power BI Pro plan. In fact those lines store the Graph ServicePlanName — which for Power BI Pro inside every ... (truncated; full reasoning in the sweep result JSON)
- **250-AudioConfShelfware / AUDIO_CONF_SHELFWARE** -- claimed: For every Office 365 E5 (ENTERPRISEPREMIUM) holder this scenario can only ever emit the informational branch, whose text suggests considering 'a license without this entitlement' even though the mapped alternative is identically priced, so the implied swap yields exactly EUR 0 and the suggestion is non-actionable noise.
  - Refutation: The mechanical chain checks out but the defect as stated does not. Verified facts: M365SkuPricing.csv rows 7-8 price ENTERPRISEPREMIUM and ENTERPRISEPREMIUM_NOPSTNCONF identically at 41.47, so for an O365 E5 holder $annualSave is 0, line 74's `$annualSave -gt 0` gate fails, and the informational ... (truncated; full reasoning in the sweep result JSON)
- **256-ExoOnlyDowngrade / EXO_ONLY_DOWNGRADE** -- claimed: The gate excludes UsesDesktop, UsesWeb and UsesMobile, but every real email-only human reads mail in SOME Outlook client (desktop Outlook -> UsesDesktop, OWA -> UsesWeb via the Apps usage report which counts Outlook, mobile Outlook -> UsesMobile) -- so the only users who can pass are accounts with mail flow but NO app client at all (delegate access, forwarding, SMTP relay), the exact population where 'shows activity in email only ... a standalone plan may be worth considering' is aimed at possibly non-human-driven traffic; consistent with 0/3296 firings in the reference tenant.
  - Refutation: The mechanism half-checks out but the claim's population analysis is wrong in both directions, and the harm it predicts is already prevented by 256's own deference chain. VERIFIED TRUE: UsesDesktop/UsesWeb/UsesMobile come from the M365 Apps usage report and Outlook IS in the tracked app list ... (truncated; full reasoning in the sweep result JSON)
- **278-BundleOpportunity / BUNDLE_OPPORTUNITY** -- claimed: Rec text asserts the Business Standard consolidation 'includes Teams', but a NEW Business Standard subscription in the EEA has excluded Teams since October 2023, so the promised capability (and the with-Teams price used in the savings math) may not match what the customer can actually buy.
  - Refutation: The claim's core licensing premise is factually wrong. Microsoft's own EEA announcement (microsoft.com/licensing/news/Microsoft365-Teams-EEA) states that the October 1, 2023 removal of with-Teams suites for net-new subscribers applied ONLY to Enterprise suites (Office 365 E1/E3/E5, Microsoft 365 ... (truncated; full reasoning in the sweep result JSON)
- **279-StandaloneAppsReview / STANDALONE_APPS** -- claimed: No unpriced-SKU guard: if Get-SkuMonthlyPrice returns 0 for the matched SKU (e.g. SMB_BUSINESS or O365_BUSINESS missing from M365SkuPricing.csv), the customer-facing text renders 'EUR 0.00/mo ... Annual cost: EUR 0.00', which reads as 'this license is free' and undermines the downgrade suggestion entirely.
  - Refutation: The code observation is accurate but the claimed harm cannot occur with the shipped data. Scenario 279 (D:\M365-LOA-v2\scenarios\279-StandaloneAppsReview.ps1:45-52) does splice Get-SkuMonthlyPrice output into the text with no `if ($appCost -le 0)` guard. However, the scenario can only match against ... (truncated; full reasoning in the sweep result JSON)
- **280-UsageObservations / LOW_TEAMS** -- claimed: 'A full Teams license may not be needed' implies a lighter Teams tier exists, but for the non-suite population this scenario is restricted to, the Teams entitlement is the standalone Teams SKU itself - there is no cheaper Teams-only tier to step down to, so the only real option is removal, which the text never names.
  - Refutation: The claim's factual premise is wrong: a standalone-Teams holder (Microsoft_Teams_EEA_New / Microsoft_Teams_Enterprise_New) never reaches the LOW_TEAMS branch. UserContext.psm1:499-514 sets HasTeamsEntitlement solely from EffectiveSkuSet.Contains('TEAMS1'), and EffectiveSkuSet is built from the raw ... (truncated; full reasoning in the sweep result JSON)

