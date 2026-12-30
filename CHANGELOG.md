# Changelog

Current: **v0.9.246**

Newest first. Every entry records what changed for the assessments a customer sees and the
Pester test count the change was gated on. The current release is summarised in
[README.md](README.md#version); everything else lives here.

### Unreleased -- Assessment advice and optional consultant review

- Reviewed assessments give a suggested next step and distinguish missing SharePoint measurements from measured inactivity. A trial or right-sizing notice alone no longer hides eligible questions. Standard can publish reviewed reports from a read-only archive.
- [Consultant review](README.md#optional-consultant-review) groups related Conditional Access questions on **Investigations**. Verify membership separately for each eligible account. A confirmed exclusion that could affect a charge blocks publication for the entire run. Desktop Excel can save the sheet’s filter without quotes and the workbook still validates.
- Keep the original trusted installation, package, pricing and private record for unfinished reviews. Older workbooks can fail validation after an upgrade. If the matching original cannot complete the review, preserve the original audit and arrange a new assessment. Never transfer answers between runs.
- The right-sizing view checks recorded savings before suggesting Microsoft 365 F1 from F3. For Microsoft 365 E3 and E5 accounts with a Cloud PC, it also checks which plans would retain the required services. A move from E5 to E3 depends on savings recorded by the assessment. The view can move amounts from committed to additional savings. The assessed savings per account stay unchanged.

### v0.9.246 -- Keep customer reports with the original audit

- Standard and Secure assessments now use the audit start time in the customer Excel filename. The Standard Word assessment uses it too. Consultant review can now match the completed reports even when an assessment runs past midnight. Standalone report generation is unchanged.
- The review warning now indicates when a required report is missing. Secure can also identify a report with a different timestamp in the same run folder. The original reports remain available.
- Verified on the release code in #516 with 25,115 Pester tests passed, 0 failed and 3 skipped across 172 containers. In a separate manual check of a synthetic Secure assessment that crossed midnight, costs, savings and compliance amounts stayed unchanged for all eight accounts. No seat sweep inputs changed. No new seat sweep or live tenant assessment was run.

### v0.9.245 -- Consultant review for individual assessment questions

- With [optional consultant review](README.md#optional-consultant-review), consultants can record dated evidence in a private workbook for eligible Teams Phone, Power BI Premium Per User and SharePoint Plan 2 questions. Unanswered questions keep their caveats. Saving the workbook leaves the reports unchanged.
- Applying validated answers creates a separate set of reports with updated wording and preserves the originals and financial results. Secure packages with runtime contract v2 produce two HTML reports and one Excel assessment. Keep the workbook and supporting evidence private.
- If workbook validation fails before Apply, correct the flagged answers and validate again. For an interrupted Apply, follow the recovery instructions in the guide and keep the submitted workbook unchanged.
- Regression checks at release scale used synthetic seats. The merged test suite recorded 25,096 passed, 0 failed and 3 skipped across 171 containers. The seat comparison for #513 against v0.9.244 passed with 0 differences across 685,836 seats. #514 changed no comparison inputs. Live tenant validation remains pending.

### v0.9.244 -- Whole-account removals for never-signed-in and dormant accounts are held for review where the meeting count cannot be read, and such accounts get no shared-mailbox conversion beside an automation reading with calendar use; a guest saving can include one possible Entra ID P1 replacement where Conditional Access coverage is uncertain; the Power BI Premium Per User cost is kept where a proposed E5 change retains Power BI Pro

- No new permission and no new CSV column. Collection is unchanged.

- Amounts are EUR per year, retail, excluding VAT, on synthetic data. No catalog price changes.

#### Never-signed-in and dormant accounts: no shared-mailbox conversion beside an automation reading with calendar use, no "never used" package for an account with activity, and a hold where the meeting count cannot be read

- Before: a never-signed-in or dormant mailbox that only receives mail, shows calendar use and is read as automation by the sign-in log could be offered a shared-mailbox conversion. On a never-signed-in account a service-account name already prevented that. Now: the conversion is not offered, whatever the account is called. The never-signed-in account keeps its review card at EUR 0. The dormant account keeps a stale sign-in review card at EUR 0, which quotes the sign-in reading. Both cards are in no remediation package.

- Unchanged: without an automation reading the conversion is offered as before. A dormant mailbox with an automation reading and no calendar use is still offered the conversion.

- Before: where a never-signed-in account with measured activity (mail, Teams, files, apps) got a review card at EUR 0, the remediation plan could still list the account under the removal of never-used licenses. That was already prevented where calendar use was the only signal or the account had a service-account name. Now: that review card is in no remediation package. Its short summary states the evidence, unless another open question (Exchange DLP, telephone, Copilot) is on the card. In the onboarding window nothing changes.

- Before: where the email activity report gave a blank or invalid meeting count for a mailbox, the never-signed-in, dormant, dormant-administrator and automation-account cards booked the whole annual cost, as on a measured zero. Now: such a card is held for review: EUR 0, no license named for removal, no remediation package. It says that calendar use could not be checked. A measured zero, a report without meeting columns and an account without a report row book as before. The shared-mailbox conversion is not held on a blank count, because a shared mailbox keeps its calendar.

- Beside a held card, the cards that rest on the licenses alone may book their own case, as they do beside the other held cards of these two assessments: a duplicate license, an unused add-on, a Copilot license without use, a redundant archive add-on. The cards that stand down for any never-signed-in or dormant account stay down.

- Money on synthetic accounts (Office 365 E3 at EUR 330.96 a year, Microsoft 365 E3 at EUR 476.04): a never-signed-in account that loses the conversion goes from the whole annual cost to EUR 0. A dormant one goes to the Teams-free suite card's own figure (EUR 93.48 on Office 365 E3, EUR 38.88 on Microsoft 365 E3). A held card goes from the whole annual cost to EUR 0.

- Limits: it is not known whether Microsoft ever leaves a meeting count blank in a real report. The right-sizing view still assesses a held never-signed-in account as before. The idle-account, forwarding-mailbox and bundle-opportunity cards (050, 135, 278) do not read a blank meeting count yet. A card that the Exchange DLP, telephone or Copilot check already holds at EUR 0 names that question only, not the calendar.

- Measured: CI suite 24,644 passed, 0 failed, 3 skipped of 24,647 across 160 test files. Seat sweep PASS, 685,836 synthetic seats, 5,096 differ, all on account shapes this change adds to the sweep: 4,662 totals are lower (EUR 1,492,648.32 in all) and 4 are higher (EUR 90.96 in all). The 4 are a dormant automation account with Teams Rooms Pro: its conversion card was already held at EUR 0 over the telephone service, and the Teams-free suite card now books EUR 33.84 or EUR 11.64. Not tried on a live tenant.

#### The Power BI Premium Per User cost is kept where a proposed E5 change retains Power BI Pro

- When a proposed change for unused voice or audio conferencing keeps Power BI Pro available, the assessment can now include the annual Premium Per User add-on cost for accounts with qualifying activity. Estimated license savings are unchanged.

- Measured: CI suite 24,558 passed, 0 failed, 3 skipped of 24,561 across 160 test files. Seat sweep PASS, 675,468 synthetic seats, 18 differ: on each the Premium Per User cost of EUR 102.00 is now included (EUR 1,836.00 in all). No saving changed.

#### A guest saving can include one possible Entra ID P1 replacement where Conditional Access coverage is uncertain

- If the proposed change could remove the guest’s last Entra ID P1 coverage, the estimate can now include one possible replacement. This can reduce the guest saving to zero. The assessment explains what the audit could not confirm and whether the replacement cost is included. An independent move to Exchange Online Kiosk can still save money when the guest saving falls to zero. Collection, permissions and compliance cost rules are unchanged.

- Measured: CI suite 24,468 passed, 0 failed, 3 skipped of 24,471 across 160 test files. Seat sweep PASS, 675,468 synthetic seats, 962 differ: 17 totals are lower by EUR 76.92 each (EUR 1,307.64 in all) and none is higher. On the other 945 a card changed and the total did not.

- **Verified at release scale.** Tests: 24,644 passed, 0 failed, 3 skipped of 24,647 across 160 test files, run in CI on the release code; the analyzer reports 133 files, 0 errors. No single seat sweep against v0.9.243 was run for this release. Each of the three changes was swept in CI against the code before it, the earliest of them (the guest change) against v0.9.243 itself, and each sweep gave PASS with 0 scenario errors; their figures are in the three sections above. Together 4,679 totals are lower (EUR 1,493,955.96 in all) and 4 are higher (EUR 90.96 in all), each summed across the synthetic cases, and the compliance cost total rises by EUR 1,836.00. In none of the three sweeps is a total above the account's license cost, does a pair of removal-claim cards appear that was not there before, or does the license cost total change. The license ledger finds 1,064 cases on the release code in which two assessments together book more than the licenses they name cost; none is new in any of the three sweeps, and no card newly names a license the account does not hold. The sweep builds its accounts directly: it does not run the account builder, the summaries, the remediation plan or the reports, so those are covered by the direct tests, not by the sweep. Known: the unreadable meeting count and the shared computer activation check were tried on synthetic data only, not on a live tenant; inbox rules that forward mail are not read, so an account that looks dead but has such a rule can still be booked; and where archive auto-expansion is switched on for the whole organisation, the F3 to F1 downgrade stays held at EUR 0 for a mailbox with an active archive.

### v0.9.243 -- New read-only Graph permission `Member.Read.Hidden`: an existing app registration needs it added and consent renewed; moves to plans without Azure Virtual Desktop rights, and three moves to plans without shared computer activation, can be held where the tenant or the account may use them; cards that depend on Conditional Access scope that could not be confirmed go to review; a new assessment for Power BI Pro accounts that use Premium Per User content; one new CSV column

- **New permission: Microsoft Graph `Member.Read.Hidden` (read-only).** Add it to an existing app registration and renew admin consent. Without it the audit still runs and warns that hidden group membership may be incomplete.

- One new CSV column, 127, `Azure Virtual Desktop Evidence`. In Reviewed mode, `Assessment Summary` and `Assessment Details` move to columns 128 and 129; Legacy mode has 127 columns.

- Amounts are EUR per year, retail, excluding VAT, on synthetic data. No catalog price changes.

#### A Conditional Access warning now gives a short reason, and a separate read-only tool checks policy references

- No new permission and no new CSV column. No card, amount, report or workbook changes. An ordinary audit makes no extra request.

- Before: a warning said that Conditional Access membership could not be read completely, without a cause.

- Now, on a Standard run only: where the audit recorded a cause, the console shows one short explanation without names or ids next to that warning, which stays. It normally states how many enabled policies are concerned, whether an inclusion or an exclusion is concerned, and what the read returned. Example: "One enabled Conditional Access policy has an exclusion whose group membership could not be verified. The membership request returned 404. The read-only reference check can show whether the group still resolves."

- A Secure run gives no such explanation. The warning stays.

- New separate tool: `tools/Invoke-CaReferenceDiagnostic.ps1`. It checks whether the users, groups and role templates named directly in Conditional Access policies (enabled, report-only and disabled) still exist. It is offline unless `-Live` is given. With `-Live` it uses the existing read permissions, sends read requests only, changes nothing in the tenant and writes no file. By default the console summary is anonymous.

- A group that no longer resolves, is not among the deleted objects and has no matching deletion event in the retained audit history is described as likely orphaned, with deletion unconfirmed, once the checks on it are complete. A missing user or role template is described as an unresolved reference.

- Limits: the tool does not check who is effectively in a policy, nor role membership, and it gives no financial impact. It stops scheduling work at 285 seconds, so a scan can end as partial. It is not part of the exported runtime. The section "Consultant check for Conditional Access references" in README.md describes it.

- Measured: CI suite 24,244 passed, 0 failed, 3 skipped of 24,247 across 156 test files. Seat sweep PASS, 675,468 synthetic seats, none differ. The sweep does not reach the console text or the tool; tests cover them.

#### Three moves off a license with shared computer activation are held for review where the account uses it or may use it

- Before: the Office activation report's column `Activated On Shared Computer` was downloaded and not read. Three cards booked a move to a plan without that right and did not check whether the account uses it. An account that uses Office only on shared computers can show zero activated devices, so the never-activated card could list its license as never activated.

- Now: the three moves are checked for that right. They are Apps for enterprise to Apps for business; Business Premium to Business Standard; and Exchange Online Kiosk or Plan 1 with Apps for enterprise to Business Standard. Plans with the right are Microsoft 365 Apps for enterprise (alone or in a suite) and, of the business plans, Business Premium. Plans without it are Business Standard and Apps for business.

- Where the report says Yes for the account, or its own value cannot be read and no Yes is shown, the card is at Review, books EUR 0, shows the amount for comparison only, and has no remediation package.

- Exception: the move still books where another license on the account is shown to keep the right. The card then names that license.

- Where the report says No, or a complete report has no row for the account, the move is booked as before.

- Where the report failed or lacks the column, or where the account has no row and the report has rows that match no account, the amount books as before and the card says shared computer activation could not be checked, unless another license is shown to keep the right.

- The never-activated card is not shown where the report says Yes. It is also not shown where the value cannot be read and the account uses Office on Windows. Where shared computer activation could not be checked, the card says so.

- The right-sizing view keeps Business Premium where the Business Premium card is held for this reason.

- Example, EUR per year, before to now (synthetic): Business Premium to Business Standard 76.32 to 0; Apps for enterprise to Apps for business 55.44 to 0; Exchange Online Kiosk plus Apps for enterprise 61.92 to 0; Exchange Online Plan 1 plus Apps for enterprise 83.16 to 0.

- The move from Business Premium to Business Standard is also on the Azure Virtual Desktop check below. Either check can hold it.

- Limits: the move from Business Premium to a Frontline plan is not on this check. The right-sizing view knows it only through the Business Premium card. The check was run with synthetic data only, not on a live tenant.

- Measured: CI suite 24,051 passed, 0 failed, 3 skipped of 24,054 across 153 test files. Seat sweep PASS, 675,468 synthetic seats, 2,320 differ: 228 rows lower by EUR 15,874.56 in total, none higher, all on the synthetic accounts added for this check.

#### A Power BI Pro account that uses Premium Per User content can now get a new assessment

- No new permission, no new data, and no new CSV column.

- Before: an account with Power BI Pro and no Premium Per User license that used Premium Per User content got no assessment of that gap.

- Now: a new assessment, category "Power BI PPU Access Review", appears where the account has an active Power BI Pro license (standalone or in a suite) and no Premium Per User license.

- The Power BI activity log must also hold a confirmed event in a workspace that is a Premium Per User workspace today, or a confirmed report view whose data model sits in one.

- The assessment asks whether continued access is needed and what covers it. It states the yearly price of the Premium Per User add-on as compliance cost: EUR 102.00 per account at the catalog price. It never books a saving.

- Confidence: Medium on a complete log with no license change in the period; otherwise Review with the same amount.

- No cost (EUR 0, Review, no remediation package) where the add-on has no price, or where another booked assessment may take away the Power BI Pro license. Where an earlier assessment already books the removal of all licenses, the card does not appear.

- The card says that a trial, or a change in licensing or workspace configuration, may explain the activity. It does not claim a past breach.

- The card on Power BI viewers that cannot move to Fabric (Free) no longer repeats the Premium Per User reason for the content the new card covers. Where that was its only reason, it no longer appears. Its other reasons stay, without an offer of Fabric (Free), and it then enters no remediation package.

- Where the account has another finding, the row keeps the category of that finding. Look for `PBI_PPU_ACCESS_REVIEW` in `All Tags`.

- The executive summary counts the accounts with a stated cost in the licensing compliance total and lists the accounts without one on their own row. The row for Power BI viewers that could move to Fabric (Free) after a capacity change no longer counts either group.

- The card on Power BI use without a Power BI license: High becomes Medium where its cost rests on Premium Per User use. No amount changes.

- Limits: the license data does not show whether a trial is running. There is no card for guests, shared mailboxes, rooms, disabled accounts, accounts that hold the Power BI self-service trial license, or accounts with a license the audit does not know.

- The cost is also withheld where a booked change replaces the license that carries Power BI Pro by one that includes it too, for example Microsoft 365 E5 to E5 without Audio Conferencing, so the stated compliance cost can be too low.

- Measured: CI suite 23,923 passed, 0 failed, 3 skipped of 23,926 across 152 test files. Seat sweep PASS, 666,204 synthetic seats, 684 differ: no saving moved; compliance cost EUR 3,468.00 higher (34 seats at EUR 102.00).

#### A malformed audit-log page or next-page link no longer counts as a complete read, and a search-delay warning is removed once it no longer applies

- No new permission and no new CSV column. No scenario rule, price or savings formula changes.

- Before: a malformed page of audit-log results, or a malformed link to the next page, could count as a complete read.

- Now: the activity family concerned is marked incomplete. The records that were read are kept, and valid links are still followed.

- Before: when Microsoft delayed the start of the searches, the warning stayed in the run's warning list even when all searches completed later.

- Now: the warning is removed when all searches have completed, or when a later warning explains what is still missing. The log file keeps the history.

- Consequence: an incomplete read cannot show that a service was unused, so such a card may describe missing activity differently.

- The executive summary text of a Standard run states a full recovery or a partial read, for example: "All N audit-log searches completed across three activity families after an initial submission delay." or "N of M audit-log searches were read completely. Any recorded activity is kept, but missing activity cannot establish that a service was unused."

- These sentences are not in the Word report. A Secure run does not write this summary text.

- The warnings block of that summary no longer ends with the advice to check the Graph permissions, because a warning can have another cause.

- Measured: CI suite 23,803 passed, 0 failed, 3 skipped of 23,806 across 152 test files. Seat sweep PASS, 666,204 synthetic seats, none differ. The sweep does not reach the paging and the warnings; tests cover them.

#### More cards ask whether Azure Virtual Desktop access rights stay before they book a move to a plan without them

- No new permission. Two new read-only reads for the whole tenant: whether the directory holds the Azure Virtual Desktop app, and, only if so, the successful sign-ins to it.

- One new CSV column, 127, `Azure Virtual Desktop Evidence`. Its values are `Not set up`, `No sign-ins recorded`, `Sign-ins recorded` or blank (not established). The value is the same on every row, and the column is not in the customer workbook.

- In Reviewed mode, `Assessment Summary` and `Assessment Details` move to columns 128 and 129. In Legacy mode there are now 127 columns.

- Before: only the Microsoft 365 F3 to F1 card asked whether the Azure Virtual Desktop access rights stay. Other cards that move an account to a plan without those rights booked the saving without mentioning it.

- Now the question is also asked for: Microsoft 365 E3 to Office 365 E1; the Exchange-only move; Business Premium to Business Standard; the frontline moves and the archive rescue whose target lacks the rights; an account without activity moved to Office 365 E1; the replacement of every license by one Exchange Online plan. It is asked only where a license that goes includes the rights, for example Microsoft 365 E3, E5 or Business Premium. The same moves from Office 365 E3 are unchanged.

- Case 1: the app is not in the directory. The move is booked as before, and the text is unchanged.

- Case 2: the app is in the directory, the log is read to its end, and there is no successful sign-in by an account without a Cloud PC. The move is booked, and the card states the days read.

- Case 3: a successful sign-in by an account without a Cloud PC is recorded, or a read failed or was cut off. The card is at Review, books EUR 0, shows the amount for comparison only, and enters no remediation package.

- In case 3 the card still books where another license on the account is shown to keep the rights, and names that license. The replacement of every license has no such exception.

- Example: Microsoft 365 E3, web use only, Azure Virtual Desktop in use: EUR 371.64 per year before, EUR 0 now.

- The right-sizing view follows the column, except for Microsoft 365 F3 to F1. With `Sign-ins recorded`, a blank value or an older export without the column, it keeps the current plan unless another license is shown to keep the rights.

- Windows Education A3 and A5 now count as licenses that keep the rights, also for the F3 to F1 card. An account that holds one of them beside Microsoft 365 F3 can book that move again (EUR 76.32 per year). This removes the known limit stated in v0.9.242.

- Limits: use is read per tenant, not per account. The sign-in log covers at most 30 days and needs Entra ID P1 or P2. Sign-ins of Cloud PC holders are set aside. The F3 to F1 card does not read the tenant.

- The card that moves a shared or non-human account to an Exchange Online plan and the guest review are not on this check. The replacement of every license on a legacy-protocol mailbox is. It is not confirmed that the app is absent in every tenant where the service was never set up.

- Measured: CI suite 23,725 passed, 0 failed, 3 skipped of 23,728 across 152 test files. Seat sweep PASS, 666,204 synthetic seats, 2,622 differ: 2,268 rows lower by EUR 762,687.36 in total, none higher, all on the synthetic accounts added for this check.

#### New read-only permission `Member.Read.Hidden`: Conditional Access scope that cannot be confirmed is no longer read as in or out of a policy

- **New permission: the read-only Microsoft Graph application permission `Member.Read.Hidden`. An existing app registration needs it added and admin consent renewed. Without it the audit still runs and warns that hidden group membership may be incomplete. README.md, section "Graph API Permissions", describes the two ways to do it. Start a new session after consent.**

- No price changes. No new CSV column.

- Before: a group list that was read only in part could look like an empty group or like a confirmed policy match.

- Now: a list that ends short of the count Microsoft reports is read once more. If it is still short, or a hidden group could not be verified, the accounts concerned are marked as not confirmed instead of as in or out of the policy.

- Now: Conditional Access groups with more than 10,000 members are read name by name. Before, such a group counted as the whole tenant. Where that list cannot be completed, the amounts still treat the group as the whole tenant.

- Cards whose change would take away the Entra ID P1 or P2 that an unconfirmed policy may need go to Review and say why, for example: "The audit could not confirm whether a group includes this account in Conditional Access."

- For an unconfirmed Conditional Access scope the amount usually stays. A compliance cost on an unread exclusion stays, at Review, as provisional. An Entra ID P2 to P1 downgrade moves to Review and normally keeps its amount where the audit could not confirm whether a group brings the account into a risk-based policy.

- One of those amounts can go down: the move of a shared or non-human account to an Exchange Online plan (card 025) now sets aside the price of Entra ID P1 (EUR 76.92) where an inclusion is open. Where that would use up the whole saving, the card keeps the original amount at Review.

- The same check covers the groups behind Defender for Office 365, DLP and Intune app protection policies, admin roles and Entra governance. Where such a group is hidden and the permission is missing, savings that depend on it can be lower or withheld (EUR 0, Review).

- More complete lists can move savings and compliance costs in either direction.

- The columns `CA Policy Scope` and `Risk-based CA Policies` list only confirmed policies. An amount can still include a provisional license cost.

- `Missing Data Sources` shows new markers: `EntraCAGeneral`, `EntraCAScopedGeneral`, `EntraCARisk`, `EntraCAScopedRisk`. The executive summary text shows a block "Conditional Access collection gaps".

- A licensing group whose member count is not known shows `Unknown` in the workbook.

- The app registration setup script, run again on an existing registration, keeps the existing certificates and permissions, or stops without uploading when it cannot read the existing certificates.

- The account summary says "A supporting finding needs review." (or "Some supporting findings need review.") where the main finding is firm and another one is at Review.

- Measured: CI suite 23,531 passed, 0 failed, 3 skipped of 23,534 across 151 test files. Seat sweep PASS, 657,052 synthetic seats, 185 differ: 2 rows lower by EUR 153.84 in total, none higher, compliance cost unchanged. The sweep does not reach the reading of groups; tests cover it.

#### The Business Standard bundle card books no saving for an account with a confirmed or possible high-privilege admin role

- No new permission, no new data, and no new CSV column.

- Before: the bundle card that replaces Exchange Online Kiosk or Plan 1 plus Microsoft 365 Apps for enterprise by Business Standard booked its saving also for an account with a high-privilege admin role, or one where such a role could not be ruled out. Other cards had already stood down there.

- Now: for such an account the card stays visible at Review, EUR 0, and says why.

- Example: for the Exchange Online pairs, EUR 83.16 (Plan 1) or EUR 61.92 (Kiosk) per year before, EUR 0 now.

- Microsoft 365 Apps for business is unchanged.

- In the remediation plan such an account, where it books no other saving, stays in the consolidation package as "under review with no savings included", apart from the accounts that contribute savings.

- For an account with a confirmed or possible high-privilege role, the policy licensing cards and the never-activated card no longer suggest taking the account out of the policy. The policy licensing cards ask to keep the existing sign-in or mail protection while the gap is resolved. The never-activated card names the license the policies require.

- Where a booked license removal already covers such an account, the card says that the saving includes the removal and that no compliance cost is included.

- Measured: CI suite 23,019 passed, 0 failed, 3 skipped of 23,022 across 142 test files. Seat sweep PASS, 656,656 synthetic seats, 2,892 differ in the wording of the never-activated card only; no amount changed. The sweep has no account with Apps for enterprise beside one of these Exchange plans; tests and a separate comparison cover it.

#### An Office 365 E3 license no longer carries both an E5 consolidation saving and an E1 move

- No new permission, no new data, and no new CSV column.

- Before: an account with Office 365 E3 and add-ons that an E5 covers could book two savings on the same Office 365 E3 license: the consolidation into one E5, and the move from E3 to Office 365 E1.

- Now: the E3 to E1 move of the license arbitrage card is not shown where a consolidation with a saving above zero names the same Office 365 E3 license.

- A consolidation at EUR 0, or of another license, changes nothing.

- The consolidation is kept also where the E1 move would save more.

- Example: Office 365 E3, Teams Phone and Power BI Pro: EUR 285.24 per year before (226.56 and 58.68), EUR 58.68 now. Office 365 E3 alone stays at EUR 226.56.

- The never-activated card (always EUR 0) names no smaller plan beside such a consolidation and enters no remediation package.

- Measured: CI suite 22,909 passed, 0 failed, 3 skipped of 22,912 across 142 test files. Seat sweep PASS, 656,656 synthetic seats, 76 differ: 28 rows lower by EUR 6,343.68 in total, none higher.

#### A move from Office 365 E1 or Business Basic to a Frontline plan is not booked over an archive

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data.

- Before: the card saw an archive only through the Microsoft 365 usage report's archive flag, the Exchange archive status or a hold. With those clear, it booked the move from Office 365 E1 or Business Basic to a Frontline plan (F3 or F1) over an archive that Exchange had measured (also at 0 MB) or an auto-expanding archive. Over a cross-premises archive it booked nothing, but still named the plan. Frontline plans include no archive. For example, Office 365 E1 booked EUR 60.24 per year (retail, excluding VAT), and Business Basic booked EUR 32.28.

- Now, where any of these, or a cross-premises archive, is found and the account has no hold: the card is Review, books EUR 0, names no target plan and enters no remediation package. The card names what was found, for example "an archive mailbox, measured at 0 MB". Where only the newly read evidence shows the archive and the seat would not suit the move anyway (mailbox or OneDrive over 2 GB, or no price gain), there is no card.

- Now, where Exchange data was read but the sources do not all agree that there is no archive: nothing is booked, and the card says: "Archive status could not be verified this run -- confirm no active archive applies before considering a downgrade." A card already held because the mailbox is used over IMAP gives that reason only.

- Where every source agrees that there is no archive: the amount and confidence are as before. An account without an Exchange Online mailbox is as before, unless it has a cloud archive.

- The archive review that existed before already booked EUR 0; it now also stays out of the remediation packages. Without the Microsoft 365 Apps usage report, the card no longer says that the user uses web and mobile apps only.

- The right-sizing view no longer offers a Frontline plan to such an Office 365 E1 or Business Basic account, nor where the card is held because the mailbox is used over IMAP.

- Other cards can now book their own amount on such an account, for example Office 365 E1 to Business Basic, EUR 27.96.

- This check does not change the hold card or the move from Microsoft 365 E3 or E5 to Frontline. The Azure Virtual Desktop check above can hold that move where the target plan lacks those rights.

- Measured: CI suite 22,875 passed, 0 failed, 3 skipped of 22,878 across 141 test files. Seat sweep: PASS, 656,656 synthetic seats, 220 differ; 120 rows lower (EUR 4,985.52), 12 rows higher (EUR 358.56).

- **Verified at release scale.** Tests: 24,244 passed, 0 failed, 3 skipped of 24,247 across 156 test files, run in CI on the release code; the analyzer reports 133 files, 0 errors. The seat sweep over 675,468 synthetic cases, run against the previous release (v0.9.242), gave PASS with 0 scenario errors; 9,143 cases differ. 2,661 totals are lower (EUR 791,164.92 in all), each summed across the synthetic cases; 2,268 of them (EUR 762,687.36) are on the accounts added for the Azure Virtual Desktop check. 12 totals are higher (EUR 358.56 in all): on accounts with Business Basic and Apps for business and a possible archive, the Frontline move is now held and the Business Standard bundle books instead. The compliance cost total goes from EUR 2,524,778.28 to EUR 2,528,246.28, all from the new Power BI assessment (34 cases of EUR 102.00). The license cost total is unchanged, and no total is above the account's license cost. 10 pairs of removal-claim cards appear that were not on v0.9.242. In 8 of them one card is at EUR 0. The other 2 are the same two cards on one guest shared mailbox, and together they book exactly the cost of its license. The license ledger finds 1,064 cases in which two assessments together book more than the licenses they name cost, the same number as on v0.9.242 and none new. No card names a license the account does not hold. The sweep builds its accounts directly: it does not run the account builder, the summaries, the remediation plan, the reports, the console text or the new diagnostic tool, so those are covered by the direct tests, not by the sweep. Known: the shared computer activation check was tried on synthetic data only, not on a live tenant; inbox rules that forward mail are not read, so an account that looks dead but has such a rule can still be booked; and where archive auto-expansion is switched on for the whole organisation, the F3 to F1 downgrade stays held at EUR 0 for a mailbox with an active archive.

### v0.9.242 -- Calendar use, admin roles held through a group, telephone service, recent Copilot use and IMAP now hold back or change savings that were booked before; Teams trials, Azure Virtual Desktop rights and service-named accounts with activity are checked first; Power BI Premium Per User is priced for the license it needs; reviewed assessment wording is the default

- Amounts are EUR per year, retail excluding VAT, on synthetic data. No new permission is needed, and an existing app registration needs no change. New audits default to the reviewed assessment text mode, which adds the `Assessment Summary` and `Assessment Details` columns to the reviewed CSV files.

- Account summaries retain conditions, missing evidence and deferrals alongside the estimate. The customer workbook wraps the full summary beside each amount. Remediation checks include both Conditional Access options and confirmation of zero Teams use before a switch.
- Billing follow-up shows unassigned seat counts for otherwise eligible products with a confirmed positive price and unverified billing. Historical reproductions identify amounts already counted and disclose missing price and seat evidence. Customer workbook reconciliation checks tenant savings against the plan, including runs without heatmap tiles.
- Both Word styles run finalisation. Classic remains the default. Both documents use German number formatting. The assessment report retains cents in its reconciliation total.
- New audits default to `-AssessmentTextMode Reviewed` for standalone and combined user summaries with supporting evidence in Excel and the dashboard. Reviewed CSV files retain all 126 existing fields and add `Assessment Summary` and `Assessment Details`. Legacy remains available for fixed-width integrations.
- Added shared wording for the remediation dashboard and Word proposal. The reports present checks before actions, distinguish alternatives from included savings and keep existing progress keys.
- Added synthetic regression comparisons for ordered findings, original export columns, target licences and remediation plans. Run `tools/Measure-AssessmentSummaries.ps1` on a reviewed CSV to check readability without printing account text.

#### An admin role held through a group counts, and role membership that could not be read completely withholds the assessments that need it

- No new permission is needed and no CSV column is added or removed. The checks used synthetic data. Where the admin roles were read completely, the only change is that the members of a role-assignable group now count as holders of its role; nothing is withheld.

- Before: a role assigned to a group (a role-assignable group) made none of its members an admin, and left them outside every Conditional Access policy scoped to that role. A downgrade meant for an ordinary user could be priced for such an admin.

- Now: the members of such a group count as holders of the role, for admin status and for Conditional Access policies that include or exclude the role. An account gets one entry per role, however many paths lead to it. A group that was read completely and has no members adds nobody.

- Now, where the members of a role or of its group could not be read completely: the holders that were read stay admins. Every other account has an unknown admin status for that run. Such an account is never shown as an admin and gets no admin card.

- The run warns with the number of accounts affected, on the console, in the log and in the run's warning list. The warning reads: "Admin role evidence incomplete - N account(s) could not be confirmed as non-admin or as in or out of a role-based Conditional Access scope; the assessments that need that were withheld, so this run understates the optimization potential". The `Missing Data Sources` column of an affected account shows `AdminRoles`, plus `AdminRolesHighPriv` where a high-privilege role is among them.

- For an account of unknown admin status these assessments are not shown:
  - legacy service account, compliance coverage review, Exchange Online Kiosk move, usage observations, Entra ID P2 to P1 downgrade: always;
  - frontline move (enterprise and business), Business downgrade, the license arbitrage moves, Office E3 to E1, Exchange-only move: only while a high-privilege role is among the unread ones.

- For such an account, the dormant-account assessment and the shared-mailbox conversion of a never-signed-in account stay visible as a hold: Review, EUR 0, no license claim, no remediation package. The card says: "This change is not proposed while the following is open. This run could not confirm whether the account holds an administrator role, because the admin role membership was not read completely. Verify the role assignments of this account first." Other assessments on the same account that remove no right in question (for example a duplicate license or an unused add-on) keep their amount.

- Where a Conditional Access policy is scoped to a role that was not read completely, and the account is confirmed for no other policy:
  - no Entra ID P1 or P2 compliance cost is booked on that uncertain scope;
  - the Entra ID P2 to P1 downgrade is not shown where the open scope is a risk-based policy;
  - Office E3 to E1, the Exchange-only move, the Business Premium review, the no-activity assessment and the frontline move's archive rescue into Office 365 E1 or Business Basic do not propose a change that removes the account's only Entra ID plan; they still book where another Entra ID plan stays on the account;
  - the cards say: "A Conditional Access policy is scoped to an admin role whose membership was not read completely, so the CA dependency of this account could not be checked." They no longer say that no policy applies.

- The right-sizing view does not assess an account of unknown admin status.

- Changed from before: when the admin-role read failed completely, the Entra ID P2 to P1 downgrade used to be booked at Review with the note that admin role assignments could not be verified. It is now not shown, the same as on a partial read. A failed PIM or Conditional Access read is treated as before.

- Known limit: when a role could not be read completely, every account of the tenant that is not a known holder is treated as unknown. The run makes no extra call per account to settle it.

- Measured: CI suite 22,788 passed, 0 failed, 3 skipped of 22,791. Seat sweep: 656,656 synthetic seats, verdict PASS; 1,416 rows lower by EUR 352,062.48 in total and 12 rows higher by EUR 228.48 in total, all on the synthetic accounts whose role or policy-scope evidence is open. The 12 higher rows: a downgrade or Kiosk move is withheld, and a bundle or consolidation assessment that stood down beside it books instead.

#### The never-signed-in card (030) no longer books an account with measured activity as automation

- No new permission, data or CSV column is needed. Amounts are EUR per year, retail, excluding VAT. The checks used synthetic data.

- Before (v0.9.241): a never-signed-in account named like a service account (for example svc_, scanner@, room_ or conf_), or holding the Directory Synchronization role, was booked as an automation account, Tier 1, at the full license cost, even where it sent mail or used Teams.

- Now: any measured activity stops that booking: mail sent, received or read, calendar, Teams, OneDrive, SharePoint, Office apps, Power BI and recorded calls. The account gets the card an ordinary name gets: the activity review (Tier 2, Review, EUR 0), which for a service-named account enters no remediation package, or the shared-mailbox conversion where it qualifies.

- A measured zero, a blank cell, a missing column and a missing report row are booked as before.

- For example, an Office 365 E3 account with 20 messages sent: before EUR 330.96, now EUR 0.

- For example, a receive-only mailbox that meets the conversion criteria, with calendar use and no automation reading from sign-ins, gets the shared-mailbox conversion at High confidence (EUR 330.96), asking to confirm the delegates who use the calendar.

- An account's total can rise: in the sweep, 82 rows where a smaller saving now books (for example the E3 to E1 downgrade, a kiosk plan or an unused calling plan), at most EUR 392.40 per account.

- A review card for a service-named account with recorded calls stays out of every remediation package.

- In the reviewed Assessment Details, the administrator card of a Directory Synchronization account no longer advises a separate non-admin account. Where that card is the account's only card, its short summary still mentions a separate account.

- Known limits: where the sign-in log itself reads as automation, mail use still does not stop the booking; and such an account with calendar use can still be offered the shared-mailbox conversion on some routes (the never-signed-in and dormant cards).

- Measured: CI suite 22,675 passed, 0 failed, 3 skipped of 22,678 across 137 containers. Seat sweep: 652,080 synthetic seats; 2,712 rows lower by EUR 757,344.24 in total, 82 rows higher by EUR 17,813.76 in total.

#### The report regeneration script tries again when Windows briefly holds a file

- Only the report regeneration script (`Invoke-LOAReportRegeneration.ps1`) behaves differently. A normal audit run is unchanged. No report content, figure or card changes.

- Before: the script moved each finished report and the finished folder once. If another program held one at that moment, the run stopped with an access error.

- Now: it tries each of those moves, and the deletion of its working folder, up to five times, 100 ms apart. A missing file is not tried again. If a move still fails, the run stops with that error and publishes no finished folder. If the working folder then cannot be deleted either, a warning names the folder to delete by hand. Before, the deletion error hid the error of the move.

- Why: two of our own automated test runs stopped once with "Access to the path is denied" and passed when started again. A virus scanner or the Windows indexer holding a new file is the likely cause; this is not proven.

- Measured: test suite (CI) on this change: 22,581 passed, 0 failed, 3 skipped of 22,584 across 136 containers. Analyzer check passed. The tests hold files for a moment, and for good, while the script runs.

#### A Teams trial is called safe to remove only where a paid license that stays includes Teams

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. No amount changes: the old card booked EUR 0 too.

- Before: beside a paid suite, the viral/exploratory cleanup card called removing a Teams Exploratory or Teams (Free) license worth considering, at High confidence, and its remediation step included that removal. It did not ask whether a license that stays includes Teams. For example, a user with Microsoft 365 E3 (no Teams) and Teams Exploratory could lose Teams.

- Now, where a paid license that stays is shown to include Teams with its Teams plan on: the cleanup card is unchanged, word for word.

- Now, where no paid license that stays is shown to include Teams, or the audit could not establish it: a separate card, "Teams Trial Transition", replaces the cleanup for the Teams trial. It is Review, books EUR 0 and enters no remediation package. It does not name the account's main category where a card that books an amount applies. The category has its own dashboard tile and appears in the summary workbook and the executive summary.

- The card says: "If the account still needs Teams, consider verifying or assigning a license with Teams first, and removing the trial only after that." and "Check also which license gives the account its OneDrive and SharePoint rights, because these can end with the trial."

- A license does not count as keeping Teams when, for example, its Teams plan is switched off, an earlier assessment that books a saving takes it, or it is a Teams Rooms license on a person's account. The card does not read Teams activity, because an account without a meeting can still need Teams.

- Power Apps and Power Automate trials keep their cleanup. On an account with both kinds, each card names only its own licenses. The cleanup's remediation step now says to remove only the licenses named, and to keep a Teams trial that a Teams Trial Transition review names.

- Known limits: a Teams Essentials license is not recognized as including Teams, so that account gets the review. Other Teams trial licenses (Microsoft Teams Commercial Cloud and Microsoft Teams Exploratory Dept) are still not read by this check. An assessment evaluated after the cleanup card can still propose a change to the license that keeps Teams.

- Measured: CI suite 22,605 passed, 0 failed, 3 skipped of 22,608. Seat sweep: 645,216 synthetic seats; no row amount changed. On 3,156 seats the review card replaces the cleanup card, and on 682 of those the main category changes from Viral Cleanup to that of another card.

#### Defender-scoped conversion cards show their two paths in one dashboard bullet

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. No booked amount, tier, confidence, tag or category changes.

- Before: without calendar use, the card stated the two paths in three sentences: "Two paths worth considering. Path A: ... . Path B: ... ." On the dashboard, each sentence of the card became its own bullet, so that was three bullets. With calendar use (since the earlier calendar change), the opening was already joined to Path A with a colon: "Two paths worth considering: Path A: ... . Path B: ... ." That was two bullets.

- Now: on both Defender-scoped conversion cards (030 and 040), with and without calendar use, the card is one sentence: "Two paths worth considering: Path A: ...; Path B: ... ." It is one bullet on the dashboard. The Defender-scoped conversion card is the shared-mailbox card in the form used for a mailbox in scope of a Defender for Office 365 policy. The plain conversion card (mailbox not in such a scope) is not changed. The words of each path, its amount and its conditions are unchanged. Only the punctuation between the opening, Path A and Path B changed: a colon after the opening and a semicolon between the paths. In the card text and the CSV, the two paths are separated by a semicolon. The dashboard shows that semicolon as a comma.

- Why: the dashboard's intended maximum is seven bullets per card. With every optional sentence present, the Defender-scoped never-signed-in conversion card (030) showed 8 bullets. The earlier entry about the one-sentence telephone note recorded this as a known limit.

- Bullet counts: measured on synthetic accounts (Microsoft 365 E5, complete call logs with no call, mailbox offered for conversion, every optional sentence present). The Defender-scoped never-signed-in conversion card (030) now shows 7 bullets with calendar use and 6 without. The Defender-scoped dormant conversion card (040) shows 6 with calendar use and 5 without. Before this change, the 030 card showed 8 bullets with and without calendar use. Among the synthetic quiet Microsoft 365 E5 accounts tested, no conversion card shows more than seven bullets. This removes the known limit stated in the telephone-note entry.

- Known limits: the joined bullet is longer than the 40 words the LOA otherwise allows for one dashboard bullet. This one bullet is exempt from that limit. On a card where both paths carry an amount, the bullet is 47 words (measured on the dashboard). Two longer forms exist, counted from the card text and not rendered in a test. One is 58 words, where Path A frees nothing because the add-on costs at least as much as the license. The other is 66 words, where in addition the license has no price. The earlier calendar entry says that without calendar use the Defender-scoped card's text "is what it was". That no longer holds: the one-sentence form now applies with and without calendar use.

- Measured: test suite (CI) on this change: 22,560 passed, 0 failed, 3 skipped of 22,563 across 136 containers. Analyzer check passed. Seat sweep: 640,704 synthetic seats compared with the previous version; 0 seats differed, and no booked figure or card changed. The sweep builds no seat in scope of a Defender for Office 365 policy, so it does not reach the changed sentence. The tests cover it: the card text and the rendered dashboard bullet, on both cards, with and without calendar use.

#### A Microsoft 365 F3 to F1 move is booked only where another license is shown to keep the Azure Virtual Desktop rights

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. Office 365 F3 to F1 is unchanged.

- Before: the card booked the move to Microsoft 365 F1 without mentioning Azure Virtual Desktop. Microsoft 365 F3 includes access rights to Windows 10/11 Enterprise there, Microsoft 365 F1 does not, and the audit has no record of that use. For example, Microsoft 365 F3 alone booked EUR 76.32 per year (retail, excluding VAT).

- Now, where no other license on the account is shown to keep the rights: the card is Review, books EUR 0 and enters no remediation package. It shows the amount for comparison only. The card says: "The audit cannot see Azure Virtual Desktop use, so confirm that the user does not use it or holds another eligible license before any change."

- Now, where another license is shown to keep the rights: the amount and confidence are as before, and the card names the license to keep, for example Windows Enterprise E3.

- A license does not count as keeping the rights when, for example, its own Windows plan is switched off, an earlier booked card takes it, or an earlier booked card may take it without naming it.

- The right-sizing view no longer offers F1 for a Microsoft 365 F3 account in the same situation, or where another card books an amount on that account, and says why. The F3 to F1 summary, remediation step and dashboard description now mention the Azure Virtual Desktop license.

- The Cloud PC version of card 265 already booked EUR 0; it now also stays out of the remediation packages.

- Known limit: Windows Education A3/A5 is eligible at Microsoft but is not recognized here, so an account with no other license that keeps the rights goes to Review.

- Measured: CI suite 22,555 passed, 0 failed, 3 skipped of 22,558. Seat sweep: 640,704 synthetic seats; 1,084 rows lower by EUR 82,437.12 in total, none higher; only card 265 changed.

#### The telephone note is one sentence when both call logs are complete and hold no call

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. No booked amount, tier, confidence, tag or category changes, and the wording of the right-sizing view is not changed.

- Before (two sentences): "No PSTN or Direct Routing calls were recorded during the period checked. Before switching, verify that no assigned telephone number or operational phone service depends on Teams."

- Now (one sentence): "No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams."

- Why: the dashboard shows each sentence of a card as its own bullet, so the note now takes one bullet instead of two. What it asks for and when it appears are unchanged.

- Measured on synthetic accounts (Microsoft 365 E5, complete call logs with no call, a mailbox offered for conversion to a shared mailbox, every optional sentence present): the plain never-signed-in conversion card (030) goes from 8 bullets to 7 with calendar use (7 to 6 without); the Defender-scoped dormant conversion card (040) goes from 8 to 7; the Defender-scoped never-signed-in conversion card (030) goes from 9 to 8.

- Known limit: with every optional sentence present, the Defender-scoped never-signed-in conversion card (030) still shows 8 bullets, one more than the dashboard's intended maximum of seven.

- Measured: CI suite on this change, 22,353 passed, 0 failed, 3 skipped of 22,356 across 134 containers. Analyzer check passed. Seat sweep: 622,696 synthetic seats compared with the previous version; no booked figure differed (row savings, compliance cost and license cost totals identical; tier, category, savings breakdown and tags changed on 0 seats). 21,582 cards on 16,760 seats changed, in text only.

#### The Frontline move cards (080 and 081) are held for review where the move would cost IMAP access

- No new permission is needed, no CSV column is added or removed, and the email app usage report was already collected. Amounts are EUR per year, retail, excluding VAT. The checks used synthetic data.

- Before: these two cards did not read the report. For example, a web or mobile user with a small mailbox who used IMAP in the report period was booked the move to a Frontline plan, and would lose IMAP access.

- Now: where the report shows IMAP use and no other license on the account keeps an Exchange Online Plan 1 or Plan 2 mailbox after the change, the card is Tier 2, Review, EUR 0, names no target, claims no license, is in no remediation package, and says: "A move to a Frontline plan is not proposed while that access is in use."

- For POP only, the move to F3 stays, because its mailbox keeps POP. An F1 target becomes F3 where no other license keeps a full mailbox, because F1 has no mailbox.

- If the report is not collected, is not matched to accounts or has no IMAP column, the amount stays and the card says IMAP use could not be checked this run. An account with no row in a matched report, or with an empty IMAP cell, is handled as before.

- Unchanged: the rescue of an archive into Office 365 E1 or Business Basic, which keep IMAP.

- On the Exchange Kiosk card, a report cell reading False, 0, No or blank spaces was read as IMAP use. It now reads as not used. Microsoft documents the cell as a date or blank, so a real run is not expected to change.

- With the Frontline move held, another card can book on the account. For example, Office 365 E3 goes from EUR 221.88 to EUR 226.56 (the E3 to E1 downgrade, which keeps IMAP). Examples of row totals: Microsoft 365 E5 EUR 623.40 to EUR 77.28; Office 365 E1 EUR 60.24 to EUR 0; Business Premium EUR 120.12 to EUR 76.32.

- Known limits: the meaning of the report's IMAP cell rests on Microsoft's documentation and was not checked on a live tenant, and the cell's date is not compared with the report period. On Office 365 E3 with Teams Phone and Power BI Pro, the E3 to E1 downgrade (EUR 226.56) and the suite consolidation (EUR 58.68) can both book. The same already happens on other account shapes.

- Measured: CI suite 22,444 passed, 0 failed, 3 skipped of 22,447 across 135 containers. Seat sweep: 631,680 synthetic seats; 710 rows lower by EUR 77,959.20 in total, 608 rows higher by EUR 4,640.64 in total.

#### The short Assessment Summary names a mailbox's calendar counts

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. Card text, `Assessment Details`, amounts, tiers and tags are not changed, and legacy text mode is not changed.

- Before: where a card named a mailbox's calendar counts, only `Assessment Details` carried them. The short summary did not.

- Now: in the reviewed text mode (the default for new audits), the short summary in the `Assessment Summary` column adds one sentence; on the shared-mailbox conversion cards it follows the mail sentence. For example: "The calendar recorded 2 meetings created and 7 meeting interactions in 90 days."

- The sentence needs both of these: the email activity report shows a calendar count above 0 for the mailbox, and the card's own text prints those counts. No sentence is added for a calendar with no recorded use, for a card whose text does not print the counts, or for a blocked or held conversion.

- A count the report did not give has no label and no zero. For example: "The calendar recorded 2 meetings created in 90 days." The number of days is the report period: 90 by default, and a 30-day period was tested.

- An account with several cards that print the counts gets the sentence once.

- Unchanged: a deferred change keeps its one-line "Defer ..." summary, which carries no evidence sentence and did not carry the mail counts either.

- Tested on the never-signed-in card (030), the dormant card (040), their shared-mailbox conversion cards, the stale sign-in card, the storage warning card and the held forwarding-mailbox card.

- Measured: CI suite on this change, 22,276 passed, 0 failed, 3 skipped of 22,279 across 134 containers. Analyzer check passed. Seat sweep: not applicable; the sweep does not exercise the summary text, and the tests cover it.

#### The shared-mailbox conversion card names calendar use and asks the customer to confirm delegates

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. Which mailboxes are offered the conversion, tier, confidence, license claims, booked amount and remediation package are not changed.

- Now: where the never-signed-in card (030) or the dormant card (040) offers to convert a mailbox to a shared mailbox, and the email activity report shows calendar use (a meetings-created or meeting-interactions count above 0 over the report period), the card adds one sentence. For example: "The mailbox recorded 2 meetings created and 7 meeting interactions during the report period, so confirm that delegates use this calendar before converting the mailbox."

- A count the report did not give has no label and no zero. For example: "The mailbox recorded 2 meetings created during the report period, so confirm that delegates use this calendar before converting the mailbox."

- Why: a shared mailbox keeps its calendar, so calendar use does not withdraw the conversion. The report does not say who used the calendar, so the card names the counts and asks.

- Where the sentence is: the shared-mailbox conversion cards (030 and 040), in the plain form and in the form for a mailbox in scope of a Defender for Office 365 policy; and the secondary conversion suggestion on the never-signed-in card (030) for a receive-only mailbox below the conversion card's thresholds (more than 100 messages received and more than 100 MB). In the reviewed text mode, `Assessment Details` carries the new sentences.

- Beside calendar use, the words "no other workload activity" on the secondary suggestion are replaced, because they would be false beside a calendar. For example, it now reads: "The mail profile is receive-only (0 sent, 10 received)."

- Beside calendar use only, the opening "Two paths worth considering. Path A: ..." on the Defender-scoped card becomes "Two paths worth considering: Path A: ...", so that it is one bullet on the dashboard. Without calendar use, that card's text is what it was.

- No calendar sentence for a conversion blocked by the archive or by mailbox size over 50 GB, for a conversion card or a secondary suggestion held for Exchange data loss prevention or for the telephone service, or for a card in the onboarding window, which offers no conversion.

- Unchanged: a measured zero, a blank cell, a missing column and a missing report row leave every card exactly as it was.

- Measured: CI suite on this change, 22,194 passed, 0 failed, 3 skipped of 22,197 across 134 containers. Analyzer check passed. Seat sweep: 618,264 synthetic seats compared with the previous version; no booked figure differed. 3,840 cards changed, in text only, all of them the shared-mailbox conversion card. The sweep reaches only the plain conversion card; the tests cover the Defender-scoped card and the secondary suggestion.

#### Calendar use counts as activity, so a mailbox used through its calendar is no longer booked as unused

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. This change moves booked amounts: an account's total can fall, and it can also rise. Amounts are EUR per year, retail, excluding VAT.

- Before: the Exchange email activity report row carries two calendar counts, "Meeting Created Count" and "Meeting Interacted Count", but the cards that book an unused account did not use them. A person who works in a calendar and sends and reads no mail read as "no Exchange activity", and cards booked a saving for an unused account.

- Now: calendar use counts as activity when either count is above 0 over the report period (90 days by default). There is no minimum count and no recency filter: the report gives no date for calendar use. The two counts are not added together, because the same meeting can be in both.

- For the never-signed-in card (030), the dormant card (040), the no-activity card (050), the forwarding mailbox card (135) and the storage warnings card (170), only a count above 0 changes the card. A measured zero, a blank or unreadable cell and a missing column leave them as they were. Not changed: the mail counts, the activity thresholds and the Teams meeting counters.

- With calendar use, the never-signed-in card (030) no longer books its plain removal, or the removal that rests on sign-ins read as automation: the account gets the activity review at Tier 2, Review, EUR 0.

- With calendar use, the dormant card (040) no longer books the dormant-account removal. It writes the stale sign-in review at Tier 2, Review, EUR 0, or no card where the account sent and received 50 or more messages together. On both cards, a mailbox offered for conversion to a shared mailbox keeps its conversion card.

- With calendar use, the no-activity card (050) is not written, because calendar use is treated like a mail read. The storage warnings card (170) reads calendar use the same way: for example, on a large mailbox with calendar use and otherwise low activity it writes its EUR 0 storage warning and names the meeting counts, where the same mailbox with zero counts gets the cold-storage card.

- With calendar use, the forwarding mailbox card (135) holds the Mail Contact conversion at Tier 2, Review, EUR 0, because a Mail Contact has no calendar. The card adds, for example: "The email activity report recorded 9 meetings created and 35 meeting interactions during the reporting period."

- The removal card for a standalone Exchange Online license (275) is not written with calendar use. If a meeting cell is blank or unreadable, in a meeting column the report has, that card is withheld for the mailbox. If the report lacks a meeting column and no calendar use was read, the card keeps its figure and adds: "Calendar use of this mailbox could not be checked: the email activity report lacks a meeting count column."

- Measured example 1: an Office 365 E3 account, last sign-in 100 days ago, no mail, 9 meetings created and 35 meeting interactions. Before: a dormant-account removal, Tier 1, EUR 330.96. Now: the stale sign-in review at EUR 0, and the account's total is EUR 93.48, booked by the Teams unbundling card (090). That card stands down beside a dormant-account removal, but not beside a stale sign-in review.

- Another example: a standalone Exchange Online account (Plan 1), with a recent sign-in, no mail and calendar use. Before: the no-activity card (050), Tier 2, EUR 0. Now: the usage observation (280), Tier 2, EUR 0. The amount stays at EUR 0, but the card changes.

- An account's total can also rise. Where a held or booked unused-account card kept other cards off the account, those cards now book their own measured cases. In the seat sweep, the largest group is the rows that now book the E3 to E1 downgrade (255): 104 seats, +36,208.32 EUR.

- Known limits: a card names a measured zero beside a positive, for example "0 meetings created and 35 meeting interactions". The report does not say who used the calendar. For the standalone Exchange Online card (275), a missing report row has no sentence of its own.

- Measured: CI suite on this change, 21,516 passed, 0 failed, 3 skipped of 21,519 across 133 containers (the run before it: 21,384 across 132). Analyzer check passed. Seat sweep against the previous version over 611,616 synthetic seats: passed. 13,452 seats differ; 8,064 rows lower (-2,256,907.92 EUR across the synthetic seats) and 888 rows higher (+97,105.44 EUR). In the sweep, each row that moved is on a seat whose email report row has the meeting columns. Compliance cost and license cost totals unchanged. No new over-claim. Also in the sweep, 2,408 standalone Exchange Online cards (275) on seats whose report row has no meeting columns changed in text only (the "could not be checked" sentence), with no amount, tier or tag change on them.

#### A mail-enabled security group whose PIM lists fail counts as not supported by PIM only when both lists are explicitly refused

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. Card wording, prices and how both cards compute their figures are unchanged; only which groups settle the check changes, as below.

- Unchanged: before a move from Microsoft Entra ID P2 to Microsoft Entra ID P1 is proposed, the audit reads Entra governance use, including eligible or time-bound membership or ownership of groups managed in Privileged Identity Management (PIM for Groups). Microsoft Graph has no list of PIM-managed groups, so the audit reads two lists for each group that can be PIM-managed: the eligibility list and the assignment list. If the groups cannot all be settled, the check stays open: the Entra ID P2 downgrade card (200) books no saving and sits at Review, and where that card is withheld for this reason, the Microsoft Entra Suite consolidation card (232) books no saving for that account either and also sits at Review.

- Before: a mail-enabled security group (not a Microsoft 365 group) was treated as not supported by PIM when one of its PIM lists failed on its first page with HTTP 400 and no readable JSON error body, nothing was read from the group, and its other list either failed the same way or answered with an empty list. An unreadable answer could therefore be taken as proof that the group does not support PIM.

- Now: such a group is treated as not supported by PIM only when both lists are refused, each refusal is HTTP 400 on the first page with no items, and each carries Microsoft Graph's explicit error code `ResourceTypeNotSupported`.

- Measured: in tests with synthetic data, on an account holding Microsoft 365 E3, Entra ID P2 and Entra ID Governance where the only group is a mail-enabled security group. Both lists refused with HTTP 400 and the explicit code settle the check, and the Entra ID P2 downgrade card keeps its figure; before this change that case left the check open. Both lists refused with HTTP 400 and no error details leave the check open, and the Entra ID P2 downgrade card and the Microsoft Entra Suite consolidation card each book EUR 0 at Review; before this change that case settled the check.

- Now: these other answers also leave the check open for such a group, each one tested: the code `ResourceTypeNotSupported` on both lists with HTTP 403 or HTTP 500; a different error code on one list; one list refused while the other answers with an empty list; an error body that cannot be read unambiguously.

- Unchanged: a group whose eligibility list returns items is still counted as PIM-managed, and the accounts eligible through it still count, also when its other list fails. An HTTP 400 from a group that is not a mail-enabled security group still leaves the check open.

- Now: for a group whose PIM reads leave the check open, the run log has one summary line that names each failed list with its reason, page and HTTP status, in place of one line per failed list. Retry lines on HTTP 429 and 5xx are unchanged. As before, the log does not contain the text of a Microsoft Graph error message.

- Measured: the seat sweep compared 611,616 synthetic seats with the previous version and no booked figure differed. The sweep does not exercise this rule; the tests cover it.

#### The Power BI Premium Per User card now prices the license that Premium Per User content needs, rather than only turning on Power BI Pro

- No new permission is needed, and no CSV column is added or removed. Amounts are EUR per year, retail, excluding VAT. The checks used synthetic data.

- Before: where the suite carried Power BI Pro with its service plan switched off and the account used a Premium Per User workspace, the card only offered to turn the plan on, and showed compliance cost 0. Turning it on does not license Premium Per User. With no Power BI Pro base, the card quoted the full Premium Per User license at EUR 249.60.

- Now: with the plan switched off and Premium Per User content, the remedy is to turn the plan back on and assign the Premium Per User add-on, at compliance cost EUR 102.00. With no Power BI Pro base, the card prices the cheaper of the full license (EUR 249.60) and Power BI Pro plus the add-on (EUR 247.20), so EUR 247.20. Ordinary shared workspaces are unchanged: with the plan off, the card still says to turn it on, at cost 0; with no base, it still quotes Power BI Pro at EUR 145.20.

- A Premium Per User requirement counts only when the audit log reports the event as successful or has no success field at all. A success field that is present but blank or unreadable does not confirm it. Where the only content is unconfirmed, the card is Review, costs 0, is in no remediation package, and says: "The log does not state whether these events succeeded, so a Premium Per User requirement is not confirmed." Beside ordinary shared content, the ordinary remedy stands and the card says that the unconfirmed content is not costed.

- A missing price is never read as free: with no priced remedy, the card is Review without a cost and in no remediation package.

- Known limit: an account whose Power BI Pro is active and that uses Premium Per User content without a Premium Per User license gets no card.

- Measured: CI suite 22,353 passed, 0 failed, 3 skipped of 22,356 across 134 containers. Seat sweep: 622,696 synthetic seats; no booked row figure moved; the card changed on 600 seats (32: compliance cost 0 to EUR 102.00; 568: EUR 249.60 to EUR 247.20).

#### The bundle consolidation card says a Teams Rooms license stays with its meeting-room device

- No new permission is needed, no new data is collected, and no CSV column is added or removed. The checks used synthetic data. No booked amount moves; only card text changes.

- Before: the bundle consolidation card (185) treated a priced Teams Rooms license like any other license held beside the three it consolidates. For example, beside Office 365 E5, Enterprise Mobility + Security E5 and Windows E5 with a Microsoft 365 E5 target, the card said "Additionally, the bundle would cover the co-held Microsoft Teams Rooms Pro -- consolidating would supersede it as well". Under other targets, for example a Microsoft 365 E3 bundle, the card named it among the co-held licenses that remain a separate cost, with no reason given.

- Now: the card recognizes a priced Teams Rooms license before it compares anything with the bundle, in both the E3 and the E5 family. The license gets a sentence of its own: "The co-held Microsoft Teams Rooms Pro belongs to a meeting-room device, so it is retained for its device as a separate cost and the bundle does not replace it." With two such licenses the sentence is plural and names both.

- Now: the Teams Rooms license no longer appears in the "would supersede" sentence or in the general sentence about licenses that remain a separate cost.

- Now: where an earlier card on the same account already books a saving on the Teams Rooms license itself, the bundle card does not name the license. The exception is a removal that waits on a litigation hold: there the bundle card says the license is retained, because it stays while the hold stands.

- Unchanged: other co-held licenses are treated as before. For example, Power BI Pro beside the E5 licenses is still listed as covered by the Microsoft 365 E5 bundle.

- Unchanged: a Teams Rooms license with a price of zero, such as Teams Rooms Basic, is not named on the card.

- Not changed: for example, Office 365 E5, Enterprise Mobility + Security E5 and Windows E5 beside Teams Rooms Pro still book one bundle card at EUR 148.56 per year (retail, excluding VAT), funded only by those three licenses. Tier, confidence, card number and remediation package membership are unchanged.

- Measured: the seat sweep compared 618,264 synthetic seats with the previous version and no booked figure differed. None of those seats reaches the new sentence, so the unit tests cover it, not the sweep.

#### The overlapping-license card offers a direct removal only where the group covers it

- No new permission is needed and no new data is collected. The checks used synthetic data only. The card books EUR 0.

- Before: the overlapping-license card (281) counted a license held both directly and through a group as an overlap, whatever the state of either assignment. The card proposed removing the direct assignment for each such license, even when the group assignment was in error, disabled, or switched off a service plan the direct assignment enables. Removing it there takes service away from the user.

- Now: the card offers a direct assignment for removal only where the audit data proves the group side covers it. For each license, the data must state which service plans the direct assignment has switched off, and at least one healthy group assignment must exist.

- Now: a healthy group assignment is active, has no error, has its switched-off service plans stated, and has a group name the audit could read. A group whose name cannot be read does not count, because the card must be able to name the group that keeps the license.

- Now: each service plan the direct assignment enables must stay enabled through the healthy group assignments. A license that does not pass gets no overlap card, and nothing is written about it as a proposal.

- Now: two or more healthy groups can cover together, so a plan that one group switches off counts as kept when another healthy group enables it. An account with one license that passes and one that does not gets a card that names only the license that passes, and the account's short assessment summary does the same.

- Now: a direct assignment that is itself in error can still be offered for removal when a healthy group covers it. Its error stays on the license-error card, which is unchanged. Where the data does not state an assignment's switched-off plans, this is not read as nothing switched off, and that assignment proves nothing.

- Now: the card names in parentheses only the healthy group or groups that keep the named licenses (before: every group the account receives licenses from), and adds the sentence "At audit time the group assignment was active, without errors, and enabled every service plan the direct assignment enables." Where a named license is kept by more than one healthy group, the card instead reads "At audit time the group assignments named were active, without errors, and together enabled every service plan the direct assignment enables." Two groups that share a display name count as two groups, and the card prints that name once; with one group per license, the earlier sentence is unchanged. The step of the remediation package "Remove group-shadowed assignments" reads "Remove the direct assignment of each license the assessment names, and no other; the group assignment it names remains authoritative". The action shown in the dashboard and the remediation proposal reads "Remove only the direct assignments named in each assessment, and only if the group keeps every required service enabled."

- Now: the executive summary's overlapping-assignments count counts only the accounts that get a card, so it can be lower than the number of accounts with a license held both ways.

- Unchanged: an account that the disabled-account card (010) already flags for license removal gets no overlap card. The license-error card still shows there.

- Unchanged: the CSV columns 'License Assignment' and 'Overlapping Licenses' keep their names and still describe each overlap, including those that no longer get a card. No CSV column is added or removed.

- Not changed: no booked saving moves, because the card booked EUR 0 before and books EUR 0 now. Card number, tier, confidence, priority and package membership are unchanged. On a new run, the number of overlapping-license cards and of accounts in the package can only stay the same or drop.

#### A smaller plan is proposed to a recent Copilot user only where it keeps what the use needs

- Amounts are in EUR per year, retail excluding VAT. The checks used synthetic data. No new permission is needed and no new data is collected.

- Before, assessments that proposed a smaller plan because a person works only in mail or on the web did not read recent Copilot use. They could book a move to an Exchange Online plan, a Frontline plan or Office 365 E1 for a person who had just used Copilot in Word or Excel.

- Now one rule applies for a person with recent Copilot use, from the plan that is proposed. For Office 365 E1 or Microsoft 365 Business Basic (255, 190, 145, and 080 where an archive must be kept), the amount stays only where each of Word, Excel, PowerPoint, OneNote and Outlook used with Copilot also shows web or mobile use of the same app. Otherwise the card is held.

- For that person a move to Microsoft 365 F3 or F1 (080, 081, 265) is held. So is a move to an Exchange Online plan alone (256) and the removal of the Exchange Online plan (275).

- A move that keeps the desktop apps keeps its amount, such as 080 to Microsoft 365 E3 for a Cloud PC user.

- Held means the card stays at Tier 2 and Review with EUR 0, in no remediation package.

- A Copilot date that cannot be read, use that names no app, and a verified prompt that only the audit log shows also hold a move to E1 or Business Basic. Copilot use only in Chat, Edge, Loop or Teams does not.

- Business Premium to Business Standard (260) keeps its amount, at Review, and asks you to check sensitivity labels, unless the tenant is shown to have none.

- Never activated (271) and standalone apps (279) name no smaller plan where the rule holds it.

- The E3 to E1 card (255) says "uses only web/mobile apps" only where such use was recorded. Otherwise it says the account shows no desktop Office use. This wording also changes for accounts without Copilot.

- The right-sizing view applies the same rule and names no plan without Teams after Copilot use in Teams. Where only the Frontline plan is held, it can show Office 365 E1 or Business Basic instead. This includes accounts whose OneDrive report is missing, because the Frontline plan depends on that report and the view's E1 estimate does not.

- The export has one new last column, "Copilot Plan Evidence", for example "Recent use: Word; Not readable: Excel". It holds app names and a status, never prompt content. The customer workbook leaves it out.

- Unchanged: a Copilot date older than the report period protects nothing. An account without a row in the Copilot report, and without a verified prompt in the audit log, keeps its booking.

- Examples, all with Microsoft 365 Copilot. Microsoft 365 E3 (no Teams), only email, Copilot in Word: was 354.36, now 0 (256). Microsoft 365 E3, Word on the web, Copilot in Word: stays 371.64 (255); with Copilot in Excel: was 371.64, now 0. Business Standard, Word on the web, Copilot in Outlook: was 76.44, now 0 (145). Exchange Online Plan 1 without mail use: was 42.00, now 0 (275).

- An amount can also go up. Where a Frontline card is held, a later card that fits the use can book instead, for example 366.96 (Microsoft 365 F3) becomes 371.64 (Office 365 E1).

- Known limit: the Copilot report does not say whether the desktop, web or mobile app was used, so the rule rests on the Microsoft 365 Apps report.

- **Verified.** Tests: the test suite in CI on this change, 20,969 passed, 0 failed, 2 skipped of 20,971 across 117 containers (master before it: 20,808 of 20,810 across 117). The analyzer check passed. The seat sweep against a27e7d9 over 590,564 synthetic cases passed: 3,472 rows are lower and 328 higher, and every one of them is an account with Copilot use. Known issue, older than this change: on Office 365 E3 with Teams Phone and Power BI Pro, the move to a larger suite (085) and the move to E1 (190) can both book although they are alternatives. That now also happens on 4 synthetic accounts with Copilot use (285.24 together). Not tried against a live tenant.

#### The Intune card appears for every standalone Intune license

- No new permission is needed and no new data is collected. The checks used synthetic data. The card books EUR 0.

- Before: the Intune shelfware card (225), which flags an account that holds a standalone Intune or Enterprise Mobility + Security license with 0 enrolled devices, did not appear for Intune Plan 1 and six other standalone Intune licenses unless another license on the account brought Intune. Example: Office 365 E1 with Intune Plan 1.

- Now: the card appears for each of the ten standalone Intune and Enterprise Mobility + Security licenses the assessment knows.

- Now: where the card is new, it does not change the row's category when another assessment that books a saving fired. Savings, costs and category amounts do not change. An account that had "No Findings" can now show "Intune Shelfware".

- Now: the government per-device Intune license gets the per-device wording. Beside Microsoft 365 E3 it had the per-user wording.

- Now: the part of the card about enrolled devices with web-only use can appear for those seven licenses too, except for the government per-device license. It needs both the Microsoft 365 Apps report and the Teams device report, as for the other licenses.

#### Six assessments say what they could not check instead of reading it as a zero

- All six assessments book EUR 0, before and after. No saving changes. No new permission is needed and no new data is collected.

- Never activated (271). Before, the trade-offs for mailbox size, archive, Conditional Access and Defender for Office 365 disappeared from the card when their data was not collected. Now one sentence names the trade-offs that were not checked for this account. Where Exchange Online data was not read but the mailbox usage report shows an archive, the archive trade-off is listed. Where only part of the Defender for Office 365 policies was read, the number of policies reads "at least N".

- SharePoint underutilization (245). The card still stays away from users of the desktop Office apps. Before, without the Microsoft 365 Apps usage report, it appeared for them too, without a word. Now it still appears, and it says that desktop use could not be checked.

- Intune shelfware (225), for the part that says a user with enrolled devices uses Microsoft 365 apps on the web only. Before, it could appear with only one of the two reports it rests on (Microsoft 365 Apps usage and Teams device usage). Now it appears only when both reports were read.

- Device-managed account (028). Before, without the Intune device inventory the card said nothing about devices. Now it says enrollment could not be checked and asks you to verify that a device is enrolled and in service.

- Copilot Studio (100). Before, the card said "no sign-in activity detected" when the sign-in data was not available, and also for an account with a recorded non-interactive sign-in or workload activity. Now it says the sign-in data was not available, or names what was recorded. Both cases are at Review.

- Unlicensed data (155), for accounts with mailbox data. Before, without the mailbox type, the card read as if the mailbox belonged to a person. Now it says the type was not established and that the mailbox may be a shared, room or equipment mailbox. Up to 50 GB those need no license, and the 30-day deletion and the conversion to a shared mailbox would then not apply. Above 50 GB they need a license too.

- When all data was collected, the cards read as before, except the Copilot Studio case with a non-interactive sign-in or workload activity.

- **Verified.** Tests: the test suite in CI on this change, 20,808 passed, 0 failed, 2 skipped of 20,810 across 117 containers (the run before it: 20,773 across 116). The analyzer check passed. The seat sweep against 9520439 over 579,484 synthetic cases passed: 1,430 differ, all in the wording of the never-activated assessment, no row higher or lower. It does not reach the new wording of the other five; the tests do.

#### Recent Copilot use keeps a person's licenses

- Amounts are in EUR per year, retail excluding VAT. The checks used synthetic data. No new permission is needed and no new data is collected.

- Before: the Copilot reclaim assessment (100) did not read all columns of Microsoft's Copilot usage report. A person who only used Copilot Chat for work or web, Edge or the Microsoft 365 app, or who only showed prompts or active days, was booked as unused.

- Before: the never-signed-in (030), dormant (040) and no-activity (050) assessments, background sync included, booked the whole license cost, or a move to a smaller plan, on an account whose Copilot use was recent.

- Now: a recent date in Teams, Word, Excel, PowerPoint, Outlook, OneNote or Loop, work Chat, or a verified prompt in the audit log keeps the Copilot license as Copilot Active.

- Now: web Chat, Edge, the Microsoft 365 app, the total date, prompt counts or active days alone give Copilot At Risk, Review, EUR 0, in no remediation package. The card asks how the account uses Copilot.

- Now: a date or count that cannot be read or placed in the report period also gives Review, EUR 0. The card calls it uncertain, not use. "Recent" means inside the report's own period, up to its refresh date.

- Now: recent or uncertain Copilot use holds the cards of 030, 040 and 050. The card stays, at Review, Tier 2, EUR 0, in no remediation package. Cards that propose a smaller plan stand down beside a held mailbox conversion. Savings that only compare licenses, such as a duplicate, are still reported.

- The forwarding mailbox (135) and legacy service account (130) assessments book nothing beside Copilot use. The guest review (125) names it and goes to Review; its amount does not change. Teams unbundling (090), standalone Teams shelfware (091) and the Exchange-only downgrade (256) count a recent Teams Copilot date as Teams use.

- Savings can go up in two cases. An old Copilot date alone no longer protects a license: an idle account with only a Word date from a year ago books EUR 327.60, where it booked 0. And a duplicate license, or a cheaper bundle for licenses held separately, is now reported beside a held no-activity card that booked nothing or less before.

- An account missing from a loaded usage report keeps its booking, and the card says the report has no row for it.

- Examples: Microsoft 365 E3 with Copilot, Word used four days before the report date. Never signed in, or last sign-in 120 or 60 days ago: was 803.64, now 0. Signed in six days ago with no other activity: was 371.64, now 0. An empty report row: 327.60, unchanged.

- The dashboard shows "Review" for Copilot use that does not show whether the paid features are used. "Copilot Active Apps" lists only apps used in the report period. The summary says "Copilot use confirmed", "Copilot adoption to review" and "no use in the report period".

- The assessments that propose a smaller plan because a person works only in mail or on the web are covered by the entry on smaller plans and Copilot use.

- **Verified.** Tests: the test suite in CI on this change, 20,771 passed, 0 failed, 2 skipped of 20,773 across 116 containers (the run before it: 20,647 across 115). The analyzer check passed. The seat sweep against f15a785 over 579,484 synthetic cases passed: 6,908 differ, 3,424 rows lower (-1,139,587.68 EUR across the synthetic cases), 304 rows higher (+33,675.84 EUR, the licenses named above as duplicates and bundles), no new license over-claim.

#### A forwarding mailbox's license saving is held unless the email activity report shows zero sends and zero reads

- The amounts below are EUR per year, retail excluding VAT, on synthetic data. No new permission and no new data is collected.

- The forwarding mailbox assessment (135) proposes a free Mail Contact for a mailbox that forwards its mail to an external address, and counts the account's whole license cost as a saving. A Mail Contact takes the mailbox away. Before, it did not look at sent mail, and for an account that still signs in it did not look at read mail either.

- Now it counts that saving only where the email activity report shows zero sends and zero reads for the period. One send or one read holds it, and so does a missing report row, a missing column, or a send or read count that is blank or not a whole number. Received mail does not hold it.

- Held means: the card stays, at Review, Tier 2, EUR 0, and says what was recorded or what is missing. Where sends were recorded, it also says that the count does not identify who or what sent the mail.

- Every 135 card that does not propose the conversion is left out of the remediation package "Replace forward-only mailboxes". That now includes accounts with Teams or other app use and forwards to an internal address, which were listed there at EUR 0 before.

- The standalone Exchange assessment (275) proposes to remove the license of a mailbox that forwards only where the report shows zero sends, zero receives and zero reads. Without that, it would have counted the held saving again as "zero email activity" on a missing count.

- The usage observation (280) and the Exchange Kiosk assessment (205) quote no mail count on a forwarding mailbox whose send or receive count the report does not give.

- The summary says "Mailbox Forwarding Review", and the dashboard describes the tile as a review, instead of "waste" and "replace with Mail Contact". The text summary has one forwarding line instead of two.

- Examples: Exchange Online Plan 1 with 3 sent, 7 received, 65 read was EUR 42.00, now EUR 21.24 (the move to Exchange Kiosk) where the email app report and the absence of an archive were read. Microsoft 365 E3 with the same mail was EUR 476.04, now EUR 38.88 (the edition without Teams). Exchange Online Plan 1 with 7 received and nothing sent or read: EUR 42.00, unchanged.

- No account's total rises in the synthetic cases.

- Not settled: Microsoft does not document whether a forwarded message counts as a send in this report. If it does, a mailbox that only forwards reads Review at EUR 0.

- **Verified.** Tests: the test suite in CI on this change, 20,315 passed, 0 failed, 2 skipped of 20,317 across 115 containers (the run before it: 20,227 across 114). The analyzer check passed. The seat sweep against 05c07b1 over 557,700 synthetic cases passed: 24,524 differ, 18,400 rows lower (-3,827,650.08 EUR across the synthetic cases), none higher, no new license over-claim.

#### Changes that would end a user's telephone service are held back for review

- The amounts below are EUR per year, retail excluding VAT, on synthetic data. No new permission and no new data is collected.

- Teams Phone needs a license with Teams and Phone System. Before, six assessments could propose to take one away without reading the telephone evidence, or read it only in part: Teams unbundling (090), standalone Teams shelfware (091), Exchange-only downgrade (256), legacy service account (130), forwarding mailbox (135), never activated (271).

- Now such a change is held: Tier 2, Review, EUR 0, no license claimed, not in a remediation package. The card says which license the telephone service rests on and what would be missing. Assessment 271 never booked a saving; it now names no target.

- A hold applies when the account has a separate telephone license (Teams Phone, Teams Phone Mobile or Business Voice) and what stays is not shown to include both Teams and Phone System. A quiet period does not release it.

- For Phone System that is part of an E5-class suite, recorded PSTN or Direct Routing calls withdraw 090, 091 and 256 (no card), and hold 130, 135 and 271. A calling plan beside it, or call records that are missing or incomplete, also hold the change.

- Where both call logs are complete and hold no call, the proposal and any saving stay, at Review, and the card adds: "No PSTN or Direct Routing calls were recorded during the period checked. Before switching, verify that no assigned telephone number or operational phone service depends on Teams."

- The Exchange-only downgrade (256) writes no card on any recorded call, also without a telephone license.

- An E5-class suite whose own Phone System plan is switched off for the user is treated as having none, unless calls were recorded or the account holds a calling plan or a separate telephone license.

- Examples: Microsoft 365 E5 with 3 recorded calls on an incomplete log was EUR 690.48 per year, now EUR 0. Office 365 E5 with 3 recorded calls was EUR 479.88, now EUR 0. Microsoft 365 E5 without call records was EUR 93.48, now EUR 0. Microsoft 365 E5 with two complete logs and no call stays at EUR 93.48, now at Review.

- An account's total can also rise. When the Teams swap is held, a later assessment that keeps the telephone service can book instead. Microsoft 365 E3 with Teams Phone was EUR 38.88 (swap to the edition without Teams), now EUR 371.64 (Office 365 E1, which includes Teams).

- The calling plan assessment (105) mentions the Teams swap only where 090 books it.

- The same hold now applies to the disabled account (010), shared mailbox (020), shared mailbox on a premium license (025), never signed in (030), dormant (040), no activity (050), frontline (080), guest review (125) and room and equipment (160) assessments, and to the right-sizing view.

- A held card also suggests no smaller or cheaper license.

- A blocked sign-in is not read as proof that a telephone service has ended. A disabled account with a telephone license or an E5-class suite is held too where the call records are not complete.

- The license of a resource account (call queue, auto attendant) or of a shared phone is held when an assessment would remove it.

- A calling plan is held when calls were recorded and the account has no other telephone license.

- The no-activity assessment (050) writes no card when a call was recorded and the card would say the account is unused, including the background-sync card. A move that keeps the telephone service stays, and its card names the calls.

- Examples, Microsoft 365 E5 with 3 recorded calls: disabled account (010) EUR 732.48 to EUR 0; shared mailbox (020) EUR 732.48 to EUR 0; shared mailbox on a premium license (025) EUR 649.68 to EUR 0; guest review (125) EUR 690.48 to EUR 0; room (160) EUR 732.48 to EUR 0; no activity (050), EUR 628.08, now writes no card.

- Microsoft 365 E3 with Teams Phone and two complete call logs without a call: dormant (040) and never signed in (030) go from EUR 580.44 to EUR 0. The right-sizing view on Microsoft 365 E5 goes from EUR 635.04 to EUR 0 where calls were recorded or the call records are not complete.

- The per-user CSV and the workbook have a new last column, "Telephone Activity Evidence". Its values are "Calls recorded", "No calls recorded — complete", "Incomplete" or "Not collected". The right-sizing view reads it.

- An older export without this column, or a blank cell, is never read as zero calls.

- The executive summary lists disabled accounts held over their telephone service on a line of their own, not as paid waste.

- Assigned telephone numbers are not read. Conference dial-ins count as calls.

- A calling plan on a suite without Phone System and without a recorded call is assessed as before.

- **Verified, the first assessments.** Tests: the test suite in CI on this change, 20,225 passed, 0 failed, 2 skipped of 20,227 across 114 containers (the run before it: 20,004 across 113). The analyzer check passed. The seat sweep against 8a1dde3 over 533,500 synthetic cases passed: 41,910 differ, 7,518 rows lower (-2,962,535.28 EUR across the synthetic cases) and 672 rows higher (+204,445.44 EUR). All 672 hold Office 365 E3 or Microsoft 365 E3 with Teams Phone: the Teams swap is held there and the move to Office 365 E1, which includes Teams, is booked instead. The sweep does not run the remediation plan, so tests/TeamsPhoneDependency.Tests.ps1 (222 tests) covers that. Not tried against a live tenant.

- **Verified, the remaining assessments.** Tests: the test suite in CI on this part, before the forwarding change (the entry above) was merged in, 20,537 passed, 0 failed, 2 skipped of 20,539 across 114 containers (the run before it: 20,227 across 114). The analyzer check passed. The seat sweep against 05c07b1 over 546,244 synthetic cases passed: 56,944 differ; 25,124 rows lower (-13,085,003.52 EUR across the synthetic cases) and 328 rows higher (+19,899.36 EUR). On each of the 328, a card is held or withdrawn over the telephone service, and a later card then counts a change that leaves the account a license with Phone System. 144 are shared mailboxes with Microsoft 365 E5 with calling minutes and a duplicate license or add-on. 116 are Microsoft 365 E3 (no Teams) with Teams Phone, where the move to Office 365 E1 (no Teams) is counted instead of a frontline license. 64 are guests with Teams Shared Devices and Exchange Online Plan 1. 4 are accounts with recorded calls and an unused add-on or duplicate. The sweep does not run the remediation plan; tests/TeamsPhoneDependency.Tests.ps1 (549 tests) covers that. Not tried against a live tenant.

- **Verified at release scale.** Tests: 22,788 passed, 0 failed, 3 skipped of 22,791 across 140 containers, run in CI on the release code; the analyzer reports 130 files, 0 errors. The seat sweep over 656,656 synthetic cases, run against the previous release (v0.9.241), gave PASS with 0 scenario errors; 174,122 cases differ. 78,964 totals are lower (EUR 28,971,306.00 in all) and 2,938 are higher (EUR 308,654.40 in all), each summed across the synthetic cases. The compliance cost total goes from EUR 2,476,791.36 to EUR 2,479,692.24, the licence cost total is unchanged, and no total is above the account's licence cost. 225 pairs of removal-claim cards appear that were not on v0.9.241 (10 kinds of pair). 102 of them are on never-signed-in, receive-only accounts with a service-style name, which v0.9.241 treated as automation: the Shared Mailbox conversion now stands beside a Kiosk move or a licence-change assessment, as it does for the same account with an ordinary name. On 102 such accounts the parts of the savings breakdown also add up to more than the licence cost; the total itself does not. The licence ledger finds 1,064 cases in which two assessments together book more than the licences they name cost (1,134 on v0.9.241). 6 are new: a duplicate licence and a Frontline move on the same Microsoft 365 E5, on service-named accounts with Teams web use, an overlap that v0.9.241 already has on other accounts. No card names a licence the account does not hold. The sweep builds its accounts directly: it does not run the account builder, the summaries, the remediation plan or the reports, so those are covered by the direct tests, not by the sweep. Known: inbox rules that forward mail are not read, so an account that looks dead but has such a rule can still be booked; and where archive auto-expansion is switched on for the whole organisation, the F3 to F1 downgrade stays held at EUR 0 for a mailbox with an active archive, because the collector then records neither the mailbox's own flag nor an archive size.

### v0.9.241 -- The Office E3 to E1 downgrade is booked only when stored OneDrive data is shown to fit; a licensed account without the license right to keep its mailbox or OneDrive data gets a warning; changes that would take away an account's only Exchange data loss prevention right are held back for review; the background-sync card counts SharePoint shares and page visits as activity, and two cards stand down beside a duplicate-license removal; the two premium DLP reviews say when a policy runs in simulation mode; the F3 to F1 downgrade is held where the mailbox may still be needed

- Amounts are EUR per year, retail excluding VAT, on synthetic data. No new permission. Only the Exchange data loss prevention check reads more than before (see its entry below).

- Assessments 190 and 255 book the Office E3 to E1 downgrade only when the account's stored OneDrive data fits E1's standard 1 TB allowance (1,099,511,627,776 bytes; exactly equal fits), or a verified OneDrive entitlement that stays after the move. Allowances are never added together.

- With no OneDrive usage row, or a report that has no size column but reports files, the saving stays and the card says "OneDrive storage could not be verified for this account."

- A readable size with an unreadable file count is decided on the size alone.

- Where the size column is present but blank or malformed for the account, the card is Tier 2, Review, EUR 0, with the same sentence.

- Where measured data is above the covered capacity, the card is Tier 2, Review, EUR 0, with "This account's stored OneDrive data exceeds E1's standard 1 TB allowance; verify that sufficient OneDrive capacity will remain before downgrading."

- A storage-blocked card quotes no saving figure, and no remediation package acts on it. The Exchange-only assessment (256) adds no second storage card for a suite blocked this way.

- The dashboard shows the semicolon in the second sentence as a comma; the card text and CSV keep the semicolon.

- Where a right-size would take that only right away, the never-activated assessment (271) names no right-size candidate and says why.

- One card's figure can rise while the account's total falls. In the sweep, on accounts holding Business Premium and Office 365 E3 with a blank OneDrive size, the Exchange-only assessment (256) now books the Business Premium move (EUR 187.20, before Review at EUR 0), because Office 365 E3 stays with at least as much OneDrive storage, and the Business Premium review (EUR 76.32) stands down. Those accounts fall from EUR 302.88 to EUR 187.20.

- **Verified.** Tests: the test suite in CI, 18,891 passed, 0 failed, 2 skipped of 18,893 across 109 containers. The analyzer check passed. The seat sweep against b5d5874 over 458,584 synthetic cases passed with 2,260 differing, no row higher and 1,692 rows lower (-536,598.72 EUR across the synthetic cases). The sweep does not read the usage report, so tests/E3ToE1OneDriveFit.Tests.ps1 covers that path. Not tried against a live tenant.

- Workload data warning (assessment 155). Before this change, assessment 155 looked only at accounts with no license at all. An account that held some license, but none that covers its mailbox or its OneDrive, got no warning about the data it holds. Shared, room and equipment mailbox accounts were skipped entirely.

- Such a licensed account now gets one card, "Workload Data Risk": Tier 2, Review, EUR 0, no license claimed, never in a remediation package. The card names each affected store (mailbox, OneDrive, or both on the one card).

- The mailbox is warned when a size above zero was measured, the mailbox is not confirmed to be outside Exchange Online, and no held license both gives a mailbox and has its mailbox plan enabled. This is read per license, so a second license with an enabled mailbox plan counts.

- OneDrive is warned when the usage report shows at least one file (even with a size of 0 or an unread size), or, without a file count above zero, more than 100 MB of stored data (104,857,600 bytes; exactly that amount does not warn). A blank file count is not read as zero files, so no warning is written from it.

- Where the catalogue shows that the account's licenses carry no such plan, or the plan is switched off, the card says the licenses "include no enabled" plan. Where that cannot be established (for example, Entra ID P1 on its own), the card says the right "could not be established from its licenses". An unestablished right is never worded as absent.

- Where the mailbox type was not established, the card adds: "The mailbox type was not established, so verify that it is a user mailbox before assigning a license." Where the mailbox location was not read, it asks to verify that the mailbox is an Exchange Online mailbox. A hold is named only when the evidence confirms it. The card gives no deletion advice and no countdown.

- The same checks apply to disabled accounts and guests. There the card sits beside the account's other cards and never names the row beside a real finding.

- A shared, room or equipment mailbox needs no license for its mailbox, so the mailbox is never warned about there. An unlicensed shared, room or equipment mailbox account with OneDrive data now gets the existing unlicensed OneDrive warning, which it did not get before. A fully unlicensed user account keeps exactly the cards it had.

- The run log gets one line with two counts: licensed accounts without an established OneDrive right whose file count was not reported and whose size did not warn, and unlicensed shared or resource mailbox accounts warned about OneDrive only.

- Surfaces: the executive summary has a new Risk row and text line "Workload data risk"; the dashboard has a "Workload Data Risk" tile; the customer workbook colours the category. Their labels say the right is "absent or not established". SCENARIOS.md lists the check as row 5b.

- No booked figure changes: no saving, tier or confidence of any other card moves.

- Known limits: when this card and the archive storage note are the only two cards on an account, the row's category reads "Workload Data Risk" (it read "Archive Storage Warning" before). A standalone OneDrive or SharePoint plan is read as "could not be established". How many accounts get the card on a real tenant has not been measured.

- **Verified (workload data warning).** Tests: the test suite in CI, 19,011 passed, 0 failed, 2 skipped of 19,013 across 110 containers. The analyzer check passed. The seat sweep in CI over 458,584 synthetic cases passed: 112,552 cases differ, each by the one added card; no row higher, no row lower. tests/WorkloadDataRisk.Tests.ps1 (120 tests) covers the paths the sweep does not read (usage report rows, the summary, the remediation plan). 54 of 54 named mutants were caught by the tests. Not tried against a live tenant.

- Exchange data loss prevention right (assessments 120, 125, 130, 275). Before this change, a change could take away an account's only Exchange data loss prevention (DLP) right: Exchange Online Plan 2 to Plan 1 (120), a standalone Exchange Online Plan 2 removal (275), a legacy-protocol account moved to Plan 1 (130), and a guest account whose paid standalone Exchange Online Plan 2 is removed without a replacement that includes Plan 2 (125).

- Now the change is held back for review, as Tier 2, Review, EUR 0, with no license claimed and not in a remediation package, where an Exchange DLP policy covers the mailbox, may cover it (including a policy in simulation mode), or coverage could not be checked. The card names the case and, where nothing else keeps the right, says "Verify the remaining Exchange DLP licence before downgrading."

- The change stays booked where SharePoint Online (Plan 2) or OneDrive for Business (Plan 2) stays on the account with all its plans switched on; the card names the license that carries the right. On a guest card (125), a license that the same card takes away does not count. None of the four asks the question for an account shown to have no Exchange Online mailbox (an on-premises mailbox or none); an unknown mailbox location does not show that. The other checks of each assessment still apply.

- Where a policy is scoped to all mailboxes but the run saw no mailbox for the account, the card says the audit could not determine coverage. On a run without a completed Exchange DLP policy read (compliance collection skipped, failed or refused), these four changes are held back unless one of the two licenses above stays on the account or the account is shown to have no Exchange Online mailbox.

- The DLP read now includes who each Exchange policy includes and excludes, including sender groups and their members.

- Assessments 260 and 285 no longer state that DLP is missing when the policy list was only partly read. Where no premium policy was read there, 260 says it "could not confirm whether premium Teams or Endpoint DLP is deployed".

- Where a policy that was read targets Teams chat or Endpoint DLP for some users only, 260 keeps its EUR 0 review card and says "A DLP policy targets Teams chat for some users." (or the same for Endpoint DLP). On a partly read list it adds "The audit read only part of the policy list, so additional coverage is unknown." Before, a fully read list of that kind said premium DLP was not deployed.

- A DLP location of All is now recognised when the service hands the All entry back as an object, for Teams chat, Endpoint DLP, Exchange, SharePoint and OneDrive. A tenant-wide Teams chat or Endpoint DLP policy that is not in simulation mode therefore gets no premium review from 260 or 285, and 285 reads a tenant-wide Exchange, SharePoint or OneDrive policy as tenant-wide where it read it as limited to some users.

- An All location counts as tenant-wide only where none of the settings that can narrow it is filled in: named senders, accounts or groups, exceptions, adaptive scopes and administrative units. A setting the audit could not read keeps it from counting too.

- Where those settings could not be read on a Teams chat or Endpoint DLP policy on All, 260 says "A DLP policy is configured to target Teams chat. The audit could not establish its full scope." (or the same for Endpoint DLP), and 285 writes no card. A setting that holds only blank entries counts as not read. For an account that an E3-level policy names, beside a narrowed premium policy on All, 285 names the premium policy in place of calling the coverage E3-only.

- Beside tenant-wide E3-level DLP, where a premium policy for some users was read, 285 says "A DLP policy targets Teams chat for some users." (or the same for Endpoint DLP), the words 260 uses, in place of saying that neither is detected. Its Teams chat line then no longer says that Teams chat DLP is not deployed, and an account named by a premium policy that is not in simulation mode reads as justified for the premium.

- 285 no longer writes its card saying the account was found in no policy where an Exchange policy on All with sender restrictions covers, or may cover, that account, or where a narrowed policy on All for SharePoint, OneDrive, Teams or endpoints is on. Every 285 card books EUR 0, as before.

- Not covered: removals of Office 365 E3 and other suites, and whole-account removals (for example the forwarding mailbox conversion in assessment 135 and the dormant or disabled account removals). The check follows the shape of one captured sample of test policies; any other shape is read as unknown, the same as an unchecked policy. Not tried against a live tenant.

- Background-sync card (assessment 050). SharePoint files shared internally or externally, and SharePoint pages visited, now count as activity; before, only files viewed or edited did. An account with such SharePoint activity beside its OneDrive sync gets no background-sync card and no whole-license reclaim from it.

- Synthetic example: a Microsoft 365 E3 account with 3 synced files, 75 SharePoint page visits and 8 shares had EUR 476.04 per year booked with a license-removal action. That claim and action are gone. The account's total is now EUR 38.88 per year, from the Teams unbundling assessment, the same as for the same account with files viewed.

- Other assessments that stood aside because of the background-sync card can now apply to such an account, so a total that held only the zero-saving recent-sign-in review can now carry a saving.

- Where no SharePoint count is above 0 and the SharePoint activity report holds no row for the account, or lacks an activity count column, the card's tier and figure stay as before. The card now says "0 recorded interactive" and "OneDrive files viewed/shared", and adds "SharePoint use could not be verified: the SharePoint activity report holds no row for this account." or "SharePoint use could not be verified: the SharePoint activity report lacks an activity count column."

- Where no SharePoint count is above 0 and a count in the account's row is blank or cannot be read, the card is Tier 2, Review, EUR 0, with "SharePoint use could not be verified: an activity count in the SharePoint report row for this account could not be read." No remediation package acts on it, and the same holds for the two background-sync review cards that already booked EUR 0 (recent sign-in, and Microsoft 365 Apps usage not measured).

- Where all four SharePoint counts are present and 0, the card and its figure are unchanged.

- Teams unbundling (assessment 090) no longer proposes a no-Teams swap on a suite that duplicate coverage already puts forward for removal because another license on the account includes it. Before, both cards booked on that license. Synthetic example: with Microsoft 365 E5, E5 with Calling Minutes and Visio, the two cards booked EUR 825.96 on the EUR 732.48 Microsoft 365 E5; the swap card is gone. Where the first Teams suite on the account is the duplicate, no swap is proposed for the one that stays.

- The Business Premium downgrade (assessment 260) is likewise not offered on a Business Premium license that duplicate coverage puts forward for removal, and its Purview Suite finding is not repeated where that coverage removes the Purview Suite itself. The findings about other add-ons still report.

- With the Teams unbundling card gone from a removed suite, the legacy mail protocol assessment can apply to the account. Synthetic examples, legacy protocols only and no Teams use: Microsoft 365 E3 beside E5 totals EUR 1166.52 of EUR 1208.52, where it totalled EUR 592.20; Office 365 E1 beside E3 totals EUR 393.36, where it totalled EUR 364.80. Both new totals apply where the Exchange data loss prevention check below finds nothing to protect.

- Exchange data loss prevention right carried by a suite (assessments 130, 190, 255). The legacy mail protocol move to an Exchange Online plan now asks the same question for a suite that carries the right, not only for a standalone Exchange Online Plan 2, and the Office E3 to E1 downgrade asks it too. Where an Exchange DLP policy covers the mailbox, may cover it, or coverage could not be checked, and neither SharePoint Online (Plan 2) nor OneDrive for Business (Plan 2) stays on the account, the card is Tier 2, Review, EUR 0 and not in a remediation package. Synthetic example, legacy protocols only and no Teams use: Microsoft 365 E3 beside E5 totals EUR 1166.52 where DLP is confirmed clear, and EUR 553.32 where coverage is confirmed or unresolved (the duplicate Microsoft 365 E3 at EUR 476.04 and the E5 voice review at EUR 77.28).

- For the legacy mail protocol assessment (130), a license counts as carrying the right also where the catalogue has no plan data for it, among them Microsoft 365 E7, Office 365 E4, the unattended Microsoft 365 E3 and the government and education editions of E3 and E5. A license the catalogue does not know at all is treated the same way. Before this, the legacy mail protocol move on a Microsoft 365 E7 account was booked whatever the DLP read showed (synthetic example: EUR 1061.04 per year).

- **Effect on a run without a completed Exchange DLP policy read** (compliance collection skipped, failed or refused): the E3 to E1 downgrade and the legacy mail protocol move to Exchange Online Plan 1 book EUR 0 for every account that holds the right, unless one of those two licenses stays on the account or the account is shown to have no Exchange Online mailbox. The Exchange-only assessment (256), the never-activated assessment (271) and the Business Premium security assessment (260) offer no other downgrade in place of a move held back this way.

- Assessment 260 says "While basic DLP exists" only where a policy that is turned on targets Exchange, SharePoint or OneDrive. With a complete read and no policy it says "The audit found no DLP policies."; with policies but no such active one it says "The audit found no active DLP policy for Exchange, SharePoint, OneDrive, Teams chat or Endpoint DLP."

- Assessment 285 no longer calls a tenant-wide policy in simulation mode active: it says the policies "run in simulation mode only". Policies that are turned off are no longer counted as scoped: with all of them off the card says "No DLP policy in the tenant is turned on."

- Exchange data loss prevention right, removals and conversions (assessments 010, 020, 025, 030, 040, 050, 080, 125, 135, 160, 256, 260). The same hold now covers the other changes that can take an account's only right away: removing an account's licenses, converting a mailbox to a shared mailbox, the room and equipment removals, the guest removals of a suite, the frontline downgrades, the Business Premium to Business Standard move, the Exchange-only downgrade and the Office E3 to E1 move for an account with no activity. A held card is Tier 2, Review, EUR 0, claims no license and is not in a remediation package; it keeps the hold, archive and data backup notes. Where moving off the account's suite would take the only right away, the never-activated assessment (271) names no right-size to Office 365 E1 or Business Basic, and the account is left out of that assessment's remediation package. A removal card that already books EUR 0 now carries the same data loss prevention sentence and is left out of the package, and it no longer offers Exchange Online Plan 1 beside an archive. The executive summary counts a held disabled account as "data loss prevention review", not as a paid account whose cost is wasted.


- Frontline guests whose guest review is held over that right: Microsoft 365 F1 has no mailbox entitlement, so the F3 to F1 assessment books only where a separate Exchange Online (Plan 1 or Plan 2) license on a user mailbox is shown to be live and unclaimed, and a license carrying the data loss prevention right stays with all its plans switched on. The standalone Exchange and bundle assessments then take nothing from that relied mailbox license. Otherwise the downgrade is held at EUR 0, as is the standalone Exchange assessment where it applies, and neither is in the remediation package. A guest review that books EUR 0 for any other reason changes nothing.
- The nonprofit donation of Microsoft 365 Business Premium now counts as carrying the right, like Business Premium itself.

- A removal is still booked when the account is dead (owner ruling of 2026-12-14, an exception to this hold): a user mailbox of an account that is neither a guest nor a service account, with no mailbox forwarding, no recent non-interactive sign-in, the Microsoft 365 Apps and Teams device reports collected, a report row for email, Teams, OneDrive and SharePoint with 0 mails sent, 0 read, 0 meeting requests sent or answered and 0 in the Teams, OneDrive and SharePoint counts the audit reads (a blank count is not 0), and no other use (organized Teams meetings, Cloud PC hours, Power BI and audit-log use included). A missing or unread report among those counts as in use; Cloud PC, Power BI and audit-log use count where those were read. Mail that is only received does not count as use. A disabled, dormant or never-signed-in account alone is not enough. Conversions, automation and service accounts, guests, and shared, room and equipment mailboxes are never treated as dead. Synthetic example: a dead disabled Microsoft 365 E3 account still books EUR 476.04 a year under a tenant-wide Exchange DLP policy; the same account that still sends mail books EUR 0.

- **Effect on a run without a completed Exchange DLP policy read**: the removals, conversions and downgrades above book EUR 0 for every account that holds the right and is not dead, unless SharePoint Online (Plan 2) or OneDrive for Business (Plan 2) stays or the account is shown to have no Exchange Online mailbox. Expect lower totals than before on such a run.

- **Known limits (Exchange data loss prevention).** Inbox rules that forward mail are not read, so only mailbox-level forwarding is checked for a dead account: a dead-looking account with such a rule can still be booked. The usage reports cover the run's report period, so a short period is weaker evidence. A second suite that stays on the account is not counted as keeping the right.

- **Verified (background-sync card and duplicate-license stand-downs).** Tests: before the finding 37 change was merged in, the test suite in CI on this change passed (19,130 passed, 0 failed, 2 skipped of 19,132 across 111 containers), its analyzer check passed, and its seat sweep against 9532751 over 462,840 synthetic cases passed. With finding 37 merged in, the 36 test files that the merge and the two assessment changes touch passed locally (12,417 passed, 0 failed, 0 skipped), and the analyzer reported 0 errors. The full test suite and the seat sweep were not run locally on the merged state; they run as checks on the pull request. The new tests are in tests/BackgroundSyncSharePointUse.Tests.ps1 and tests/DoubleClaimPairs.Tests.ps1. Named mutants were caught by the tests. Not tried against a live tenant.

- Where the only tenant-wide Teams chat or Endpoint DLP policies are in simulation mode, assessments 260 and 285 no longer treat premium DLP as deployed. Each writes its premium review at EUR 0 and says "A tenant-wide DLP policy for Teams chat is in simulation mode and enforces nothing." (or the same for Endpoint DLP).

- Assessment 285 writes that review for an account a policy names as well as for one no policy names, under the conditions the card already had.

- For an account named by a premium policy, assessment 285 no longer says the E5 Compliance premium is justified by the workload when every policy that names the account for it runs in simulation mode. The card says "The DLP policies that name this user for Teams Chat run in simulation mode, which enforces nothing."

- Where a policy not in simulation mode may still cover the account, through an All location that other settings narrow or a scope entry of that policy that could not be resolved to accounts, the card says "A DLP policy that is not in simulation mode targets Teams Chat for some users and may cover this user." It does not ask for enforcement.

- A premium policy for some users that runs only in simulation mode is described as "in simulation mode". A policy for some users that is not in simulation mode, beside a simulated tenant-wide policy, is named apart: "Another DLP policy, not in simulation mode, targets Teams chat for some users."

- The note about unresolved policy scope in assessment 285 now counts scope entries, such as group names, and no longer calls them policies.

- The dashboard guide for the Compliance Posture Review category adds the sentence "A DLP policy in simulation mode enforces nothing."

- No amounts change: every card involved stays at EUR 0. The frontline downgrade (080) warning does not tell simulated premium policies apart from enforced ones.

- F3 to F1 downgrade (assessment 265). F1 gives no right to use a mailbox. No new permission and no new data is collected.

- Before, the saving was booked when email and OneDrive activity read zero. Now, where no standalone plan keeps the mailbox and it may still be needed, the downgrade is held: Tier 2, Review, EUR 0, no license claimed, not in a remediation package. The held card names the reasons.

- A hold applies when the Exchange mailbox data was not read, mail is forwarded, an archive is in use, more than 100 MB (104,857,600 bytes) of mail is stored or its size was not read, POP3, IMAP or SMTP is used, the email app usage report was not available, the email activity report has no measured zero for sends, receives and reads, or the account appears to be a service or device account.

- A standalone Exchange Online Plan 1 or Plan 2 on the account keeps the mailbox when the Exchange data was read, the mailbox plan is switched on, no earlier card takes the license, it is a user mailbox, and the mail and any archive fit the plan. The saving is then booked as before (EUR 76.32 per year for Microsoft 365 F3, EUR 11.40 for Office 365 F3), and the card says to keep that plan. A kept Plan 2 also carries an auto-expanding archive, whose size the audit does not read: the saving is booked and the card says the archive stays on that plan and its size was not read. Plan 1 does not carry an auto-expanding archive, so the downgrade is held there. A confirmed litigation hold still books nothing.

- For a guest whose guest review is held over the Exchange data loss prevention right, a license that carries that right must also stay. Otherwise the downgrade is held even where a plan keeps the mailbox.

- Where the change would remove the account's last mailbox entitlement, the card now says: "Before switching to F1, verify that this mailbox is no longer required, that no delegates or forwarding rules depend on it, and that the user does not require access to shared mailboxes." Delegates are not collected.

- An F3 account whose mailbox plan is switched off, with no mailbox record, usage row, archive or forwarding (and the Exchange data read), is booked as before, unless the guest reason above holds it.

- The standalone Exchange Online assessment (275) now books EUR 0 for a plan that assessment 265 keeps or holds. Before, it could book removal of Exchange Online Plan 1 (EUR 42.00 per year) beside the F1 downgrade, which together left no mailbox entitlement. The bundle assessment (278) does not swap such a plan.

- Where the email report did not measure zero, the assessment 265 card, and the assessment 275 card held because of it, say that email activity was not measured instead of saying there was none.

- The summary line now reads "no email or OneDrive activity" (before: "empty mailbox"). The remediation prerequisite and step say the mailbox must no longer be required or stay on another license.

- **Verified (card 265 mailbox hold).** Tests: the test suite in CI on this change, 20,002 passed, 0 failed, 2 skipped of 20,004 across 113 containers (the master run before it: 19,906 across 112). The analyzer check passed. The seat sweep against 5b406c2 over 515,632 synthetic cases passed: 6,108 differ, no row higher and 3,096 rows lower (-222,884.64 EUR across the synthetic cases), with no error or warning line. The sweep does not run the summaries or the remediation plan, so the direct tests cover the summary line and the remediation text; the new tests are in tests/F3MailboxHold.Tests.ps1 (98 tests). The 22 mutants written for the final lines of the rule were re-run on this code and all caught by the tests. Not tried against a live tenant.

- **Verified at release scale.** Tests: 20,002 passed, 0 failed, 2 skipped of 20,004 across 113 containers, run in CI on the release code; the analyzer reports 120 files, 0 errors. The seat sweep over 515,632 synthetic cases, run against the previous release (v0.9.240), gave PASS with 0 scenario errors; 155,678 cases differ. 788 totals are higher (EUR 73,995.60 in all), all on accounts that sync OneDrive and use SharePoint: the EUR 0 background-sync card they carried is gone, so the other assessments now apply to them. 20,674 totals are lower (EUR 6,831,723.36 in all). The compliance cost total and the licence cost total are unchanged, and no total is above the account's licence cost. 252 pairs of removal-claim cards appear that were not on v0.9.240; in none do the two cards name the same licence, and none goes above the account's licence cost. The licence ledger finds 868 cases against 1,772 on v0.9.240, none new, and no card names a licence the account does not hold. The sweep does not run the summaries, the remediation plan or the reports, and it never builds an account's context from the usage report, so those are covered by the direct tests, not by the sweep. Known: a guest whose mailbox type was not established and who has never signed in, is dormant or is disabled can still have a Teams Rooms licence put forward (the same as on v0.9.240); inbox rules that forward mail are not read, so an account that looks dead but has such a rule can still be booked; and a Plan 2 whose archive is switched on organisation-wide with auto-expansion is held at EUR 0 for the F3 to F1 downgrade, because the collector does not read that setting.

### v0.9.240 -- PowerShell 7.7 is required to run the LOA, and older versions stop with a message; an Exchange-only move is not booked over stored OneDrive data that no license that stays is shown to hold

- Amounts are EUR per year, retail excluding VAT, on synthetic data. No new permission; the catalogue and the price list are unchanged. Every machine that runs the LOA needs PowerShell 7.7 before it takes this release: older versions stop with a message. Booked money can only go down, in one place: an Exchange-only move is no longer booked where the account's stored OneDrive data is shown not to fit a license that stays, or its size cannot be read from a usage row that exists. An account with no usage row, or a report with no storage column, keeps its booking and the card says the storage could not be verified.

- Before: the README said PowerShell 7.0 or later, and the LOA ran on 7.6. On PowerShell 7.7 (.NET 11) a double converts to a decimal exactly, so a money figure that passes through a double can read differently on a different PowerShell, and the tests ran on both versions.

- Now: PowerShell 7.7 or later is required for every LOA run. The orchestrator, the six post-processors (including the standalone workbook builder), the runtime exporter and the audit-log probe check the version first, before anything else runs, and stop with one message that names the script, the version needed and the version found, says where to install PowerShell 7.7 and says to start the script with `pwsh`. Windows PowerShell 5.1 stops on PowerShell's own message that the script needs the Core edition.

- The app registration setup script, which a customer's Global Administrator runs once, is unchanged: it still runs on Windows PowerShell 5.1 as well as PowerShell 7.

- No figure, tag, card or permission changes on PowerShell 7.7. The tests run on PowerShell 7.7 only: one test job instead of two, which the CI machine provisions itself (the official release, its SHA-256 and Microsoft's signature checked), so the machine's own PowerShell does not matter for CI. On PowerShell 7.6 many test files now stop on the version check; run the suite on 7.7.

- Before: the Exchange-only assessment (256) booked the move of an email-only account to a standalone Exchange plan, which carries no OneDrive, after checking only file actions. A drive nobody touched in the reporting period can still hold years of files, and the stored size was shown rounded to 0.1 MB, so a small occupied drive read as zero.

- Now: the assessment reads the account's stored bytes and file count and books the move only when a license that stays supplies OneDrive at a capacity the data fits (equal fits, one byte over does not; overlapping allowances are never added, and a switched-off SharePoint plan supplies nothing). Where the data is not shown to fit, the card is Review at EUR 0 and names the data and the prerequisite (migrate or retain it); it is kept out of the remediation plan's packages. The plan's example, Office 365 E1 with 20 emails and 50 GB stored, goes from EUR 62.40 to EUR 0.

- Where the usage report has no row for the account, or no storage column at all and no file count above zero, the booking stands and the card says "OneDrive storage could not be verified for this account." Where the row is there but its size cannot be read, the move is booked only against a license that stays and offers at least as much OneDrive as the one removed, and never against a "1 TB or more" suite (Office 365 and Microsoft 365 E3 and E5), whose real allowance may be larger. The OneDrive activity check is unchanged.

- Fewer Exchange-only moves are booked; no figure goes up. No new permission and no new collector. The CSV column "OneDrive File Count" is blank, not 0, where the count was not read. Synthetic data only; not tried against a live tenant.

- Seat sweep (CI, against the previous release): 444,752 synthetic cases, PASS, 10,014 differing, 822 booked rows lower by EUR 212,052.96 a year in all and none higher; 0 new co-fired pairs. On the same seats the Business Premium and Purview waste assessment (260) adds 408 cards, and the never-activated assessment (271) changes wording only (708 cards); no row rises above its license cost and no new pair of removal claims appears. The remaining differences are the disclosure sentence on booked cards.

- Still open: the booked case for an unread size is not reached when every other assessment runs, because the duplicate-license or the E3-to-E1 assessment claims one suite first; the CSV size column still shows a very large figure for an overflowing byte cell; capacity is the catalogue's nominal allowance, not the account's allocated quota (finding 38); the other assessments still read the rounded size.

- **Verified at release scale.** Tests: 18,762 passed, 0 failed, 2 skipped of 18,764 across 108 files, run on PowerShell 7.7.0 / .NET 11.0.0 (the one test job; it asserts the version); the analyzer reports 120 files, 0 errors. The seat sweep over 444,752 synthetic cases, run against the previous release (v0.9.239), gave PASS: 10,014 cases differ; no total is higher and 822 are lower (EUR 212,052.96 in all), all of them Exchange-only moves no longer booked because the stored OneDrive data is not shown to be safe (the plan's example, Office 365 E1 with 50 GB stored, goes from EUR 62.40 to EUR 0). The Business Premium and Purview waste assessment adds 408 cards on the same seats, the never-activated assessment changes wording only (708 cards), and the remaining differences are the disclosure sentence on booked cards. No total is above the account's licence cost, the compliance cost total and the licence cost total are unchanged, and no new pair of removal claims appears. The sweep does not run the summaries, the remediation plan or the reports, and it never builds an account's context from the usage report, so the parser and the report join are covered by the direct tests, not by the sweep. Known, and the same as on v0.9.239: the licence ledger finds 1,516 cases, none new, in which two assessments together book more than the licences they name cost; and a guest whose mailbox type was not established and who has never signed in, is dormant or is disabled can still have a Teams Rooms licence put forward by the sign-in based assessments.

### v0.9.239 -- Cost Analysis counts a retained or held shared mailbox on its own line; a Windows signal in the Microsoft 365 apps report stops a Windows licence removal from being priced; a licensing group's name is looked up by its id; a device account in risk-based policy scope is told it needs Entra ID P2

- Amounts are EUR per year, retail excluding VAT, on synthetic data. No new permission; the catalogue and the price list are unchanged. Booked money can only go down, in one place: a standalone Windows licence removal is no longer booked for a seat whose Microsoft 365 apps report shows Windows use. The other changes are summary text, a name lookup and wording.

- Before: in the executive summary text, "Shared mailbox (no license needed)" was the whole Shared Mailbox category minus the premium downgrades and the Defender swaps. That remainder still held the retain and hold cards, which keep the license and which the Tier 1 line already leaves out, so the two sections counted different mailboxes.

- Now: those cards are a fourth part of the same partition and print on their own line, "Shared mailbox retained or on hold (license kept)", with whatever money their rows carry, such as a separately priced add-on claim. The removal line counts only what the Tier 1 line counts. A premium-downgrade row that also carries a retain tag stays on the downgrade line. A trimmed CSV without the `All Tags` column still prints the one unsplit line.

- Summary text only. Total identified waste is unchanged, and so are every per-user row, tag, tier, saving, subtotal and the CSV. A run with no retained or held shared mailbox prints exactly what it printed before. Synthetic data only; not tried against a live tenant.

- Still open: a Shared Mailbox row with no removal tag still reads as removable, as before; the plan's neutral "not identified" part for such legacy rows is not added.

- Before: the standalone Windows licence assessment (215) priced a removal when the activations report showed only Mac or mobile activations. It never read the Microsoft 365 apps report, so a user with Word on Windows and one Mac activation was booked at EUR 83.16 a year.

- Now: an explicit `True` or `Yes` in the apps report's aggregate `Windows` column, or in any per-app `(Windows)` column, counts as Windows use, and 215 books nothing for that seat. It acts in the same veto as the Windows activation count and the Teams device "used Windows" signal. A missing column, `No`, `Unknown` or an absent report changes nothing, so a Mac-only seat with complete measured data is still priced.

- Fewer Windows licence removals are booked; no figure goes up and nothing is added. No new permission, no new column, and the card text is unchanged. Synthetic data only; not tried against a live tenant.

- Not changed: the Cloud PC, virtual desktop, prior-claim and pricing branches of 215. Still open: the apps report's Teams Windows column name is taken from the plan, and any `(Windows)` column matches.

- Before: the name lookup for each assigning group sent no group id, so it could not return that group's name.

- Now: one request per distinct assigning group carries the id. A failed or blank answer shows the id, and the bulk group inventory can still replace it. No new permission is needed (`Group.Read.All` is already requested). A group's name no longer depends on the bulk inventory, so the License Groups column and the assessments that quote group names can show it where that inventory failed or omitted the group.

- Before: the device account assessment counted general Conditional Access and Defender for Office 365 policies, not risk-based ones. An account covered only by risk-based policies got no policy-scope sentence.

- Now: it counts distinct Conditional Access and risk-based policy names and lists the risk-based ones separately. It names Entra ID P2 when a risk-based policy applies, and Entra ID P1 when only general Conditional Access policies do. Scope exclusion comes after an administrator's review of the account's security requirements, and the sentence says a plan with the same entitlement also qualifies. It no longer says that device-managed accounts do not need full coverage.

- A device account covered only by a risk-based policy for all users now gets that sentence too. No compliance cost is booked for it: the compliance assessment still skips device accounts.

- The dashboard guide for the category now names the license per policy type, the review and the equivalent-plan route. It no longer says these policies cannot enforce on such accounts.

- Wording only for these assessments: tag, tier, confidence, savings and compliance cost are unchanged. Not tried against a live tenant.

- Still open: a failed group lookup logs nothing; the sentence says "CA/MDO policy scope" even when only one of the two applies; the remediation steps for device accounts name neither the review nor the license alternative.

- **Verified at release scale.** Tests: 18,617 passed, 0 failed, 2 skipped of 18,619 across 107 files, on both PowerShell 7.6 and 7.7; the analyzer reports 120 files, 0 errors. The seat sweep over 435,660 synthetic accounts, run against the previous release (v0.9.238), gave PASS with 0 accounts differing: no figure, tag or card moved on the grid. That is expected for this release and says little about it: the sweep does not run the summaries, the remediation plan or the reports, and it never builds an account's context from the Microsoft 365 apps report, so it cannot see the Windows signal or the summary line; the direct tests for each change are the evidence. Known, and the same as on v0.9.238: the licence ledger finds 1,516 cases, none new, in which two assessments together book more than the licences they name cost (13 patterns); and a guest whose mailbox type was not established and who has never signed in, is dormant or is disabled can still have a Teams Rooms licence put forward by the sign-in based assessments.

### v0.9.238 -- The unassigned-licence pool counts only seats shown to be paid; a mailbox marker alone no longer books the inactive-mailbox route; assessments name a hold only when the evidence confirms one; every report is built from the selected audit run; with -RestorePrivacySetting the privacy close-out is verified; money figures no longer depend on the PowerShell version; card amounts are written the same way on every machine

- Amounts are EUR per year, retail excluding VAT, on synthetic data. No new permission; the catalogue and the price list are unchanged. Booked money is lower in two places: the unassigned-licence pool counts only seats shown to be paid, and a licensed disabled account (not a shared or room mailbox) whose mailbox marker shows no hold that retains content is now reviewed at EUR 0.

- Before this change, where the audit could not read a mailbox's Exchange Online data, many notes said a litigation hold could not be verified. Several asked only to confirm that neither a litigation hold nor an archive applies. The audit acts on any hold or retention marker, and on such an account it read none.

- In one case, the remediation plan could still say "already verified by the audit". That case was an on-premises mailbox with an active cloud archive, on the standalone Exchange shelfware assessment.

- Now the notes say a hold could not be verified (hold status, or hold and archive state), not a litigation hold. Where a note says what to check, it asks to confirm that no hold or retention policy applies. Where a note asked about a hold and an archive, it now asks to confirm that no hold, retention policy or active (or auto-expanding) archive applies.

- The Exchange-only downgrade notes say that hold, retention and archive status could not be verified. Where a saving had been booked, the note also says that Exchange Online Plan 2 is the right target if any of them applies (or, where Plan 2 would save nothing, that downgrading to it may not be worthwhile), and that no saving is booked until all three are confirmed. The disabled-account review asks to review whether a hold or retention policy applies.

- The remediation plan now also recognises the on-premises mailbox with a cloud archive, so it says "could not be verified" there. As before, one such account changes that wording for every package of the run.

- The unread-mailbox notes change no booked figure, tag, tier, confidence, priority, block or downgrade decision. Still open: the archive add-on assessment and the dashboard's over-licensed-archive guide do not name retention policies. Organization-wide retention policies leave no marker on a mailbox, so the audit does not see them. They have not been tried against a live tenant.

- Before this change, three assessment sentences said that a mailbox hold does not cover OneDrive, even where the audit could not know that. An eDiscovery hold or a retention policy can include OneDrive, and the audit reads only the mailbox's markers.

- The audit acts on any hold or retention marker, but several prerequisites and steps, two dashboard guides and some assessment conditions asked about a litigation hold only.

- Now those three sentences say that it is not established whether OneDrive is covered. The sentence for a confirmed litigation hold ("Litigation Hold protects the mailbox but not OneDrive") is unchanged.

- The prerequisites now name holds and retention. For disabled accounts, active shared mailboxes, shared mailbox candidates and standalone Exchange shelfware, the text reads "No hold or retention marker on the mailbox (already verified by the audit ...)". For never signed in, dormant, automation and dormant admin accounts, it reads "No license removal where the mailbox carries a hold or retention marker (already verified by the audit ...)". For no activity, it reads "No license removal or downgrade where the mailbox carries a hold or retention marker (already verified by the audit ...)".

- Seven remediation steps ask to verify holds and retention policies, and the disabled-accounts and legacy-service-account dashboard guides name them. Assessment conditions shown when Exchange Online mailbox data could not be read (the archive-holder downgrade, Business Premium to Business Standard, and, when app usage was not collected either, Business to Frontline and E3 to E1) name holds and retention policies too.

- The hold checks and the OneDrive sentences change no booked figure, tag, tier, confidence, priority, block or downgrade decision. They have not been tried against a live tenant.

- Before this change, many account assessments said a mailbox was on litigation hold whenever the `Litigation Hold` column in the CSV was true, and the remediation plan gave "a litigation hold or an active archive mailbox is present" as one block reason. That column is true for any mailbox hold or retention marker, including a retention policy exclusion.

- Assessments now name a hold only when the evidence confirms one, by its kind: a litigation hold, an eDiscovery hold or a retention policy hold. Any other marker is described as a hold or retention marker that does not establish what is preserved, or in words to that effect.

- The CSV has a new last column, `Mailbox Hold Evidence`, which is also shown in the customer workbook. Its values are `Confirmed: <kinds>`, `Policy exclusion only`, `Not established`, `No marker`, and blank when the mailbox was not collected.

- In the remediation plan the hold reason now comes from `Mailbox Hold Evidence`, and an archive has its own reason. A plan built from an export without that column calls the hold not established.

- On a marker that does not establish what is preserved, the forwarding mailbox assessment says content that no hold or retention policy preserves is permanently deleted after Microsoft's 30-day grace period. The unlicensed OneDrive assessment says the marker does not establish whether OneDrive is covered.

- The no-activity suggestion for accounts with no marker now names only what blocked the downgrade: "an archive-capable target", "a target that has room for the primary mailbox", or both.

- Naming holds by their evidence changes no booked figure, tag, confidence, tier, priority, block or downgrade decision. The assessment text for a confirmed litigation hold is unchanged. It has not been tried against a live tenant.

- Developer tooling, no assessment changes: a seat-sweep test no longer runs its workers at idle priority. With a seat sweep running on the same machine, those workers got no processor and the test job hit its time limit.

- CI: the test, PowerShell 7.7 and analysis jobs run only on the runners labelled loa-test (LOA, LOA 2), so they no longer take the third runner, which is kept for the seat sweep: a sweep and a test run never wait for each other. Without a runner carrying loa-test those jobs wait in the queue.

- Seat sweep: the comparison after the workers is faster, with the same result byte for byte. It had become the longest part of a sweep (36 of 86 minutes in one CI sweep). The comparison alone, in two later CI sweeps of the whole grid on the owner's machine: 26.8 minutes with the old code (#436's sweep), 20.6 with the new one (#437's own sweep); on a Linux machine, one quarter of the grid (108,915 seats per side): 622.6 s before, 256.1 s after. Each seat's cards are listed once per run instead of once per pass and read field by field without a function call per field; a seat whose cards are the same on both sides skips the card pairing (it could find no difference); the per-card filters are loops instead of pipelines; and each run's invariant census, co-fire pairs and ledger run on a thread of their own from 10,000 seats up (Compare-SeatSweepRuns -Parallel Auto, Always or Never), each thread touching only its own run's objects. Checked: the old and the new comparison write byte-identical seat-sweep.json and seat-sweep.md on that quarter, on a 20,000-seat sample and on the same sample with 1,000 seats changed in every way the comparator reports, on two threads and on one.

- CI: the seat-sweep job runs only on the owner's third runner service, the one labelled seat-sweep, so a sweep (most of an hour or more) never holds one of the two runners the test and analysis jobs queue for. Without a runner carrying that label the job waits in the queue.

- CI (developer tooling, no assessment changes): a new workflow, .github/workflows/seat-sweep.yml (check run `sweep`), runs the seat sweep on every pull request that touches the scenarios, the modules, the catalogue files or the sweep's own code: the pull request's tree against its base branch over the whole grid, on the owner's Windows machine, with (N - 1) / 2 workers per tree, rounded down, on N logical processors. The check fails on what must be fixed before the merge: an invariant failure (the verdict's FAIL lines), a licence over-claim new on the pull request, or a card that newly names a licence the seat does not hold. The verdict's advisories and review items and a new shared claim are warnings, to be fixed or explained in the pull request, and rows moved are a notice to explain. tools/Invoke-SeatSweepGate.ps1 applies those rules (Get-SeatSweepGate in SeatSweep.Compare.psm1) and writes each item to the job log, as an annotation on the pull request and into the job summary, ending with the command that reproduces the sweep, so whoever implements the pull request, a coding session included, can act on it alone. The report and the worker logs are kept as the seat-sweep artifact for 14 days.

- Seat sweep: the workers now start below normal priority (new -WorkerPriority, BelowNormal by default; Idle and Normal also accepted), so a sweep no longer makes the machine it runs on sluggish: anything else gets the processor first. The log line of each worker names the priority it got. The result does not depend on it.

- The money booked for unassigned licences, in the pool and in the true-down package of the remediation plan, now counts only unassigned seats shown to be paid; before, every unassigned seat counted, trial seats included.

- A seat is paid only on an active subscription whose trial flag is false; with P paid and C assigned seats, the counted number is the smaller of the unassigned seats and P minus C, and never below 0.

- The count is used only when the whole subscription list was read, every active subscription shows paid or trial with its seat count, and paid plus trial equals the licence's seats; otherwise none of that licence's unassigned seats is counted. Seats left out are named by number with no amount, as tier Capacity in the executive summary and in a CAPACITY NOT COUNTED AS PAID block in the text summary.

- Synthetic examples at list price, per year, Microsoft 365 E3: 25 unused trial seats move the pool from EUR 11,901.00 to EUR 0, and annual spend and estimated optimization potential fall by the same amount; 20 paid plus 5 trial seats with 17 assigned move it from EUR 3,808.32 to EUR 1,428.12; 25 unused paid seats stay at EUR 11,901.00; a licence with no subscription record now adds nothing to the pool.

- A licence with only part of its unassigned seats counted reads "3 paid of 8" on the dashboard, the Word report and the remediation plan: 3 are shown to be paid, and the other 5 are not shown to be paid, which does not make them trials; the true-down deadline is now the paid subscription's renewal date, not an earlier trial end; the licence inventory CSV gains four columns at the end: Paid Seats, Trial Seats, Seat Split (Verified or Unverified) and Paid Next Lifecycle Date.

- Older exports from before this change: a remediation plan rebuilt from one counts a licence's pool only when its status is Enabled, Active or Warning and Is Trial is False, while the executive summary, dashboard and Word report from that run still carry the old pool, so the plan can read lower than they do.

- The unassigned-pool rule changes no assigned seat, per-account result, price or permission; a paid subscription in the Warning state still counts as paid; the dashboard's Subscription Alerts panel still shows the earliest date of all active subscriptions, which can be a trial's; the rule has not been tried against a live tenant, and how often live seats fail to add up to the licence total is not measured.

- Seat sweep (developer tooling, no assessment changes): new `-WorkersPerTree N` on tools/Invoke-SeatSweep.ps1. Each tree was swept by one single-threaded worker, so a sweep used two logical processors whatever the machine had. With N, each tree is swept by N workers, each taking every N-th seat of the grid's own order (the expensive shapes spread evenly), and the slices are interleaved back into that order (Merge-SeatSweepSlices in SeatSweep.Compare.psm1) before anything is compared: the report, the verdict and the ledger are those of a single worker per tree. The per-seat counters and scenario errors are summed and the trait keys a tree's class does not declare are united; slices that do not come from one tree and one grid are refused. The default stays 1, with the file names of every earlier run; each worker holds its own runs in memory and the timeout applies to each. The comparison after the workers is what needs memory: comparing half the grid (217,830 seats per side) held about 7 GB in one process, and two such comparisons at once were killed at 16 GB, so a whole-grid run wants roughly 16 GB free. Checked: the same 8-seat subset swept with 1 and 3 workers per tree gives identical seats in identical order on both trees (tests/SeatSweep.Tests.ps1), and a 60-seat subset likewise.

- Seat sweep (developer tooling, no assessment changes): the worker records each held licence's annual price on the seat, and the comparator gains a licence ledger, a "Licence ledger" section in seat-sweep.md and a `ledger` property on Compare-SeatSweepRuns' result. A row with a booked Tier 1 card is out of scope, because OutputWriter books that figure alone. On every other row, the booked Tier 2 cards that name a licence (FlaggedSkus) are grouped where they name a common one, transitively, and each group is checked against the annual price of the licences it names: an over-claim books more than they cost (the #421 shape, two cards booking one Teams Phone licence twice); a shared group has two or more cards within the price and is listed for review (correct for an increment or a netting card, a defect for two alternatives); an unheld card names a licence the seat does not hold. Booked money without FlaggedSkus is counted as unattributed, so the section states how much of the booked money the ledger sees. New items on the candidate are listed, and the candidate's own items are grouped by pattern as an inventory. The ledger moves no figure and is not an input of the sweep's own verdict; the CI sweep gate described above fails a pull request on a new over-claim or on a new card naming a licence the seat does not hold, and warns on a new shared group. A baseline run from before this change has no prices, and its amount checks are skipped.

- tests/SeatSweep.Tests.ps1 passed only when an earlier file in the same shard had loaded Helpers (its comparator tests use ConvertTo-StableDecimal since the decimal change in this release); it now imports Helpers itself when the command is missing.

- The ledger's first inventory, measured when the ledger was added: 231,994 rows checked and 83,824 out of scope (a Tier 1 card); EUR 60,431,620.80 booked on the checked rows, 55.2 % of it on cards that name a licence. 1,516 over-claims in 13 patterns, all of them already present then: DUPLICATE beside TEAMS_UNBUNDLING (804), FRONTLINE (420) and FRONTLINE_RESCUE (228) on a Microsoft 365 E5 seat, and ROOM_EQUIPMENT beside INTUNE_SUITE_OVERLAP, REDUNDANT_ARCHIVE or SUITE_INVERSION (64); for example DUPLICATE=732.48 + TEAMS_UNBUNDLING=93.48 on SPE_E5 books 825.96 against the licence's 732.48. 316 shared groups listed for review; 0 cards naming a licence the seat does not hold. The over-claims are listed for triage; the ledger moves no figure.

- Amounts in card text are now written with a comma for thousands and a point for decimals on every machine, for example 1,265.64. Before, the same data could read 1,265.64, 1.265,64, 1 265,64 or 1'265.64 depending on the machine's regional format. A OneDrive storage size on one card follows the same format. Dates in card text are unchanged.

- Before this change, on a machine whose format groups thousands with a no-break space or a narrow no-break space (for example Belgian French), two held-back mailbox conversion cards (never signed in and dormant, on an account that holds a telephony licence) could carry a stray fragment of the savings figure they had just removed, such as 693,68. This happened only for figures of 1,000 or more. The booked amounts were not affected, because the held-back card books nothing.

- The euro badge in the dashboards now picks up a complete amount grouped with the separators earlier runs wrote, so cards from older exports get their badge too. Before this change, a figure of 1,000 or more grouped with a no-break space, a narrow no-break space or an apostrophe got no euro badge on either dashboard page (the licence heatmap and the remediation plan). A figure with an ordinary space inside it is still not taken.

- The number format changes no amount: row savings, totals, compliance cost and annual cost are identical. When it changed, a comparison of 435,660 synthetic seats showed no row higher or lower and no recommendation added or removed; only card text differed. The executive summary, the dashboard tiles, and the console and log lines are still written in the machine's own format, and the Word report and the remediation plan page keep their own fixed number formats. On a machine that uses a decimal comma, the cards can therefore read differently from the tiles, the summary, the Word report and the remediation plan. It has not been tried against a live tenant.

- PowerShell 7.7 runs on .NET 11, which converts a double to a decimal exactly: [decimal]8.7 is 8.699999999999999289457264240 there, where PowerShell 7.6 and earlier give 8.7. PowerShell takes that route for every [decimal] cast of a double, for a CSV cell ([decimal]'8.70' parses through a double), and wherever it mixes a double into decimal arithmetic or a decimal comparison. On 7.7 the suite failed 861 tests that pass on 7.6.

- What a customer would have seen on 7.7: the remediation plan's totals and the dashboard KPIs summed through Measure-Object (always a double) with a binary tail (489.60000000000002273736754432); the dashboard's Copilot annual investment priced from a CSV cell with the same tail; the Word assessment's tile, pool and Copilot amounts read from the dashboard JSON likewise. An archive at exactly 90 % of its 50 GB or 100 GB reference stopped raising the storage warning (scenario 170), and an archive of exactly 0.01 MB read '<0.01 MB' (scenarios 080, 120, 130), because a decimal compared with the double 0.9 or 0.01 moved the boundary. The paired-step tolerance and the quota buffer, written as [decimal]0.005 and [decimal]0.9, gained the same tail.

- New ConvertTo-StableDecimal (modules/Helpers.psm1, a KEEP-IN-SYNC copy in postprocess/M365-SummaryXLS.ps1) is a port of .NET 10's double-to-decimal conversion, and converts a string the way PowerShell's own cast does. Fuzz-checked against the native cast on PowerShell 7.6 (1.2 million doubles and singles, 800,000 strings, value and scale compared as text: no difference) and on 7.7 against the 7.6 output (no difference). Every place above now goes through it, or writes the constant as a decimal literal (0.9d, 0.01d, 0.005d). The JSON price override in M365SkuData.json and the engagement file's hourly rate, both read with ConvertFrom-Json, go through it as well. So does the executive summary's new Estimated Annual Compliance Cost row (a Measure-Object total) and the summary text's line for it.

- On PowerShell 7.6 and earlier the conversion changes nothing: the helper returns exactly what the cast returned. It changes no assessment, price, text or permission.

- A first version of the helper, never released, read the binary exponent with BitConverter.DoubleToUInt64Bits and SingleToUInt32Bits, which exist only from .NET 6 (PowerShell 7.2). On PowerShell 7.0 and 7.1, the minimum README.md and #Requires state, it failed with 'method not found', and the executive summary with it. The released helper uses DoubleToInt64Bits and SingleToInt32Bits, which exist on every PowerShell 7 and give the same exponent bits (fuzz-checked again on 7.6: 1.2 million doubles and singles, negatives included, no difference from the native cast). tests/StableDecimal.Tests.ps1 checks both copies call only those two. Reported by Codex on #427 after the merge.

- The tests no longer depend on the runtime either: a test that wrote a money figure as a double literal or cast one to [decimal] now writes the decimal literal 7.6 produced from it (value and scale), or converts through ConvertTo-StableDecimal. tests/StableDecimal.Tests.ps1 pins the conversion and fails on the patterns that bring the dependency back: an inexact double literal cast to [decimal], a [decimal] cast of a Measure-Object -Sum (inline, or through a variable or a [decimal]-typed variable), and a new non-integer double literal on the money path.

- CI gains a PowerShell 7.7 lane (.github/workflows/pester-pwsh77.yml, check run test-pwsh77): the same suite, pins and shard runner as the Pester workflow, on a portable PowerShell 7.7.0 the job provisions into the runner's tool cache. The download is checked against the release's SHA-256 list and Microsoft's Authenticode signature, the runner's own PowerShell is left as it is, and the run step refuses to start unless it and every child pwsh run on 7.7.0. tests/CiChangeScope.Tests.ps1 holds the lane to the workflows' conventions and to the Pester workflow's pins, docx version and shard command.

- Before this change, the Word assessment report read its headline figures back out of the HTML dashboard using a pattern that only recognised digits, dots and commas. On a machine that groups thousands with a no-break space or an apostrophe, a headline figure was cut to its first group, so a six-figure spend printed as three digits. Unassigned-pool, Teams Rooms, spend-not-assessed and department amounts read from the summary text could also be dropped.

- The report now reads each of these figures (headline, pool, Teams Rooms, spend-not-assessed and department) as one complete amount, or nothing. The patterns are checked, for amounts that are not negative, against the number formats of every culture installed on the machine that ran the tests, including Indian digit grouping and the Arabic and Adlam separators.

- The executive summary CSV, and the Excel executive summary tab with it, has one new Overview row, "Estimated Annual Compliance Cost", for a run with account rows, and the summary text carries the same figure. It is not part of the spend and not a saving, and it changes no existing figure, subtotal or booked saving. The report takes its headline figures from the same run's files only, as exact numbers whenever those files state them exactly.

- Readers see several differences. Where the run states a figure exactly, the headline boxes and the compliance box show it in whole euros in the report's own number format, whatever machine wrote the run; otherwise a box shows the figure as the run wrote it. A compliance cost of zero now shows a box saying no add-on licence cost is booked. A run whose files carry no compliance total anywhere shows "Not available". A report built from the summary text alone now drops a zero-value Tier 1 or Tier 2 row whatever culture wrote it (before, only a "0,00" zero was dropped).

- Still open in the Word report: a thousands separator customised to an ordinary space is still not read on the tier-table rows of the summary text, so an older summary can print such a row cut, as before, and a current one stops the report because its tables do not add up. The headline reading has not been tried against a live tenant, and the document has not been opened in Word.

- Before this change, any Exchange Online In-Place Hold entry on a licensed disabled account that is not a shared or room mailbox (an eDiscovery hold, a retention policy, an exclusion, a policy that only deletes, or an unrecognised value) put the account on the inactive-mailbox route. On a qualifying licence the card proposed deleting the account; on others it proposed an upgrade or releasing the hold. Either way it booked the account's priced cost as a saving. That route now needs evidence that something retains content: litigation hold, an eDiscovery hold, or a mailbox retention policy that retains content. The card names which kind, and the disabled-account and unlicensed-mailbox cards describe a hold other than litigation hold as possibly covering only part of the mailbox. The wording for a literal litigation hold is unchanged.

- A licensed disabled account that is not a shared or room mailbox, and whose marker shows no such evidence, now gets a review card: Tier 2, confidence Review, EUR 0, no licence claimed, no deletion advice, and no place in a remediation package. This is the only booked figure the hold-evidence rule changes: the card's saving goes from the account's priced cost, with any Dynamics 365 licence it claimed, to EUR 0. The cautious guard is unchanged: a marker still holds back downgrades and removals that a hold would block.

- The shared-mailbox hold cards, the unlicensed-mailbox card and the common hold caution on other cards now state that a hold exists only on that same evidence. An unresolved shared-mailbox card is Review instead of High.

- The per-user CSV has a new column, "Remediation Ineligible Tags" (just before `Mailbox Hold Evidence`, which is the last column), naming advisories that no remediation package may act on. A CSV without the column is handled as before. The customer Excel workbook leaves this column out.

- In the summary text, "Litigation Hold (active)" and "Inactive mailboxes (free)" now count only mailboxes whose evidence retains content (litigation, eDiscovery or retention holds). Other marked accounts appear on a new line, "Hold marker unresolved", and disabled accounts in review on "Disabled accounts (hold review)".

- Not changed: the "Litigation Hold" CSV column is still True for any marker. Compliance-tag and delay holds are not collected, and the hold evidence has not been tried against a live tenant.

- With -RestorePrivacySetting, the audit now closes out the report privacy setting (displayConcealedNames) before it disconnects. It does this when the run completes and also when it stops with an error after connecting, such as when no users are found or every user fails analysis, whether or not this run changed the setting. Before, a final run that found names already visible restored nothing.

- With the switch, a run that asked to make names visible always sends the change that hides them again, because a read taken soon after may still show the old value. Any other run reads the setting first and changes it only when names are visible. After a change, the run reads the setting back a limited number of times, waiting between reads.

- The close-out counts as verified only when a read shows names hidden. Otherwise the run ends with the error "Privacy close-out unverified" and names the manual check: Microsoft 365 admin center > Settings > Org settings > Reports. A run that was already stopping, or a Secure-profile run whose deliverables were incomplete, keeps its own error and also reports the failed close-out. A verified close-out prints one confirmation line in both output profiles.

- -KeepHashedUPNs only affects data collection. With both switches nothing is made visible and the close-out still runs; where names are already hidden it is one read and no change. The privacy close-out changes no assessment, price or permission.

- Without -RestorePrivacySetting the audit leaves the setting as it is at the end of the run, as before. How long Microsoft takes to serve a changed setting has not been measured, so a close-out can end unverified although the change takes effect later. A run whose process is killed does no close-out. The close-out has not yet been tried against a live tenant.

- Before, a report in an output folder holding several runs or two customers could take an input file from another run and show the other run's tenant name, licensing groups, Copilot trend, licence inventory or figures.

- The dashboard (HTML heatmap), the Word assessment, the remediation dashboard and the remediation proposal now pick up a companion file only when it sits beside the chosen report or summary and carries the same time stamp in its name. A file passed by name may sit elsewhere. A report or summary whose file name was changed (a renamed copy too) carries no recognised time stamp, so no other file is paired with it by itself; the dashboard still reads an executive summary passed with -SummaryCsv.

- Where the run did not write an optional file, the script goes without it: its section is left out, or the figures come from the report or summary alone. A missing required file stops the script and names it: a report, summary or workbook passed by name, and for the workbook rebuild that run's executive summary.

- The audit now hands every report this run's own files. The customer Excel script has a new -SourceXlsx parameter and, once it is given, never falls back to another workbook (run by hand without it, it still takes the newest workbook); when this run's workbook was not written, the audit warns instead of copying an older one. The dashboard stops when an explicitly passed executive summary carries a different time stamp from the report's.

- Run by hand without a chosen report or summary, a script still starts from the newest one in the folder and reads only that run's files. The workbook rebuild (postprocess/M365-MakeXLS.ps1) starts from the newest report CSV with a time stamp in its name, requires that run's executive summary, and takes inventory, licensing groups and service plans only from that run.

- Choosing each run's own files changes no assessment, price or permission.

- **Verified at release scale.** Tests: 18,573 passed, 0 failed, 2 skipped of 18,575 across 105 files. The seat sweep over 435,660 synthetic accounts, run against the previous release, gave PASS: 327,678 accounts differ; no total is higher and 2,056 are lower (EUR 855,921.60 in all), each now EUR 0. All of them come from the disabled-account hold review, which replaces the inactive-mailbox card on 2,120 accounts (the other 64 keep their total); the remaining differences are card text and the confidence of shared-mailbox hold cards. No total is above the account's licence cost, and the compliance cost total and the licence cost total are unchanged. The sweep does not run the summaries, the remediation plan or the reports, so it does not cover the unassigned-pool rule or the report changes. Known, and the same as on v0.9.237: the licence ledger finds 1,516 cases, none new, in which two assessments together book more than the licences they name cost (13 patterns, grouped in the ledger bullet above); and a guest whose mailbox type was not established and who has never signed in, is dormant or is disabled can still have a Teams Rooms licence put forward by the sign-in based assessments.

### v0.9.237 -- A Teams Rooms licence is not read as a person's entitlement; one licence funds one action; a guest with a Rooms licence and an unknown mailbox type is reviewed, not reclaimed; Standard runs wait up to 90 minutes for the audit log

- Amounts are EUR per account per year, retail excluding VAT, on synthetic accounts. No new permission; the catalogue and the price list are unchanged.

- Suite Inversion beside a shared mailbox's whole-account assessment (scenarios 085, 020 and 025). On a shared mailbox, scenario 020 (remove the licence or, where a Defender for Office 365 policy covers the mailbox, replace it with a standalone Defender for Office 365 Plan 1) and scenario 025 (switch to Exchange Online Plan 2) price the whole account. Scenario 085 (consolidate the E3 suite and its add-ons into one E5 licence) booked its own figure beside them, so the same suite was counted twice. Now scenario 085 gives no assessment when scenario 020's or 025's card books an amount, and where their cards book nothing (a litigation hold, a retained mailbox), scenario 085 is unchanged. Office 365 E3 + Teams Phone + Power BI Pro on a shared mailbox past 50 GB: EUR 556.44 becomes EUR 497.76. Microsoft 365 E3 (no Teams) + Teams Phone + Microsoft Defender Suite past 50 GB: EUR 610.92 becomes EUR 583.56. Office 365 E3 + Teams Phone + Power BI Pro on a small mailbox, with Defender for Office 365 in scope (scenario 020's replacement with Defender for Office 365 Plan 1): EUR 580.56 becomes EUR 559.80.

- E5 voice swap beside the removal of the same E5 (scenarios 180, 250 and 070). Scenario 070 puts Microsoft 365 E5 forward for removal when the Microsoft 365 E5 with Calling Minutes licence beside it already includes it, while scenario 180 and its Audio Conferencing twin, scenario 250, proposed swapping that same E5 for the version without Audio Conferencing, so two assessments counted the same E5. Now scenarios 180 and 250 give no assessment when scenario 070 puts forward the E5 they would swap, and a claim on any other licence leaves them unchanged; without a call log, the EUR 0 assessment from scenario 180 beside the removal is gone too. Microsoft 365 E5 + E5 with Calling Minutes + Visio (an active person): EUR 888.48 becomes EUR 836.88. Microsoft 365 E5 + E5 with Calling Minutes + Teams Phone: EUR 836.88, unchanged; the EUR 77.28 swap is no longer listed beside it.

- E5 consolidation and Teams Phone swap on one Teams Phone licence (scenarios 085 and 105). On a shared mailbox where scenarios 020 and 025 book nothing (a litigation hold), scenario 085 consolidates into an E5 that includes Teams Phone, and scenario 105 swaps the same Teams Phone licence for Teams Shared Devices; the two are alternative uses of one licence, yet both counted it. The account now counts the better of the two once: scenario 105 books only what the swap adds over scenario 085's figure and says so, and when the consolidation is worth more, scenario 105 books nothing and shows the swap for comparison. Microsoft 365 E3 (no Teams) + Teams Phone + Microsoft Purview Suite, on hold: EUR 101.76 becomes EUR 74.40 (scenario 085: EUR 27.36, scenario 105: EUR 47.04). With Microsoft Defender Suite added to that account: EUR 226.56 becomes EUR 152.16 (scenario 105 at EUR 0). Microsoft 365 E3 (no Teams) + Teams Phone alone, on hold: EUR 74.40, unchanged. Guest with Teams Phone + Entra ID P2 + Microsoft 365 E3 (no Teams), Conditional Access in scope, on hold: EUR 501.12, unchanged (scenario 085: EUR 12.24; scenario 105: EUR 62.16 instead of EUR 74.40; the guest card: EUR 426.72 instead of EUR 414.48). In the remediation proposal the account is listed under the Teams Phone action, with the Teams Phone step, when the swap is worth more, and under the Suite Inversion action when the consolidation is worth more; where the account's amount also holds another assessment, the Teams Phone package keeps its note that the estimate includes more than the Teams Phone change.

- Teams Phone on a guest's retained shared mailbox (scenarios 105 and 125). On a guest whose mailbox is a retained shared mailbox and who holds a standalone Teams Phone licence, the Teams Phone right-size and the guest route both counted the same licence. Now scenario 105 names that licence on its booked shared-mailbox card, and scenario 125 books only the remainder and says which assessment already put the rest forward. Teams Rooms Pro, Exchange Online Plan 1 and Teams Phone with a mailbox past 50 GB: the figure goes from EUR 554.40 to EUR 480.00; on litigation hold, from EUR 562.80 to EUR 489.60. Microsoft 365 E3 and Teams Phone on hold: from EUR 580.44 to EUR 507.24. A member shared mailbox is unchanged at EUR 74.40. Where the swap alone is worth more than the guest route (Exchange Online Plan 1 and Teams Phone, mailbox past 50 GB), the guest card books nothing further: EUR 138.00 becomes EUR 74.40.

- Duplicate coverage on a room (scenarios 070 and 160). On a room account, scenario 070 could put a standalone licence forward as included in a suite while scenario 160 put that suite forward for removal. Scenario 160 now decides each claim separately: where another licence that stays supplies the service, the card names that licence; where the standalone is a licence a room does not need anyway, the card says the standalone's removal does not depend on the suite staying, and no figure moves (Microsoft 365 E5 and Entra ID P2 on a room with no sign-in ever: EUR 842.16, unchanged); where the room may keep the standalone, the two removals are alternatives and the better one is counted once (Microsoft 365 E5 and Teams Phone: EUR 836.88 becomes EUR 732.48; Business Premium and Exchange Online Plan 2 on a room past 50 GB: EUR 312.00 becomes EUR 229.20).

- Entra ID P1 inside a Teams Rooms licence (scenarios 025, 080 and 260). With the suite's own Entra ID P1 plan switched off, the Entra ID P1 inside a Teams Rooms Pro or legacy Teams Rooms Premium licence on a person's or shared mailbox's account was read as the suite's P1, and a P1 replacement (EUR 76.92) was deducted for a P1 the change does not take away. That is no longer done. Scenario 025 with Microsoft 365 E3 (own P1 switched off) and legacy Teams Rooms Premium: EUR 295.56 becomes EUR 372.48; with a priced Teams Rooms Pro: EUR 711.96 becomes EUR 788.88. Scenario 080 rescue: EUR 242.76 becomes EUR 319.68. With the suite's own P1 switched on, nothing changes and the figure stays EUR 295.56.

- Compliance cost for a Conditional Access P1 from a Teams Rooms licence (scenario 110). A person or shared mailbox in Conditional Access scope whose only Entra ID P1 comes with a Teams Rooms licence now gets the same compliance cost as the same account without the Rooms licence: EUR 76.92, or EUR 97.68 on the combined Conditional Access and Defender card (previously EUR 20.76). The card names the Rooms licence in one sentence. Savings do not move. Where the mailbox type was not read (a run without Exchange, an account the mailbox sweep did not return, no mailbox object, or an on-premises mailbox), the card stays at Review with the amount withheld. A room device is unchanged.

- Guest replacement figure (scenario 125). A guest's replacement figure no longer includes an Entra ID P1 replacement when the guest's only P1 comes with a Teams Rooms licence. Example: a guest with Exchange Online Plan 1 and Teams Rooms Pro, with a policy in scope, goes from EUR 339.48 to EUR 416.40 in savings, and EUR 76.92 stays as compliance cost (scenario 110).

- A guest holding a Teams Rooms licence whose mailbox type was not established (scenario 125). Where Exchange Online data was not collected, no mailbox was returned for the account, the mailbox sweep left the account out, or the account is listed only as an on-premises mail user, the audit cannot tell whether the account serves a Teams Rooms device. The account now gets a classification review card (EUR 0, Review) that says which of the four it is and reads: "Confirm whether this account serves a Teams Rooms device before reclaiming its Rooms license." The Teams Rooms licence is left out of the guest card's removal list, its figure and the remediation proposal. A guest with Teams Rooms Pro alone: EUR 416.40 becomes EUR 0. With Exchange Online Plan 1 beside it: EUR 458.40 becomes EUR 42.00, the figure of the same guest without the Rooms licence. A guest whose mailbox type was read is unchanged.

- Remediation proposal, Teams Phone package. Where an account's estimate is the Teams Phone right-size and the Entra ID P2 to P1 downgrade and nothing else (EUR 74.40 + EUR 32.76 = EUR 107.16), and every account in the package is such an account, the package step names both actions and both amounts, counted once. Where only some accounts are, or an account's estimate holds something else beside the Teams Phone change, the step says so and points to the account-level recommendations; the P2 downgrade is not written as an instruction for the whole package. A package of phone-only accounts reads as before.

- Remediation proposal, room accounts. Where a room account is filed under the duplicate-licence package and its assessment also puts another licence forward for removal, the package step now reads: "Review the account's listed license changes together; Before removing a license, confirm that any entitlement being relied on is provided by a license the account will retain". The package, its members and the amounts are unchanged.

- Tooling only: the seat sweep grid gained one trait, seven shapes and four stacks, for 413,832 synthetic seats.

- A Teams Rooms licence is a device licence: it can cover a meeting-room device, but on any other account it is not evidence that the person holds the plans its row names (Microsoft Entra ID P1, Intune, Teams Phone or Audio Conferencing). The five changes below apply that to the places where it was still being read as the person's own entitlement.

- Duplicate coverage (scenario 070). On an account that is not a room or equipment mailbox, a Teams Rooms licence no longer makes a standalone licence look redundant. Before, a person holding Teams Rooms Pro beside a standalone Microsoft Entra ID P1 (EUR 76.92), Intune (EUR 82.80), Teams Phone (EUR 104.40) or Audio Conferencing (EUR 27.72) got a "Duplicate Coverage" card at High that said the standalone was included in Teams Rooms Pro and booked its price. Now there is no card on that basis. A user suite on the account, such as Microsoft 365 E3, still triggers the duplicate card, and the card names that suite. On a room mailbox nothing changes: Microsoft Entra ID P1 beside Teams Rooms Pro is still put forward at EUR 76.92.

- Legacy Teams Rooms Premium (scenario 070). A legacy Teams Rooms Premium licence beside a current Teams Rooms Pro licence is no longer read as a duplicate of the other, in either order. Before, Teams Rooms Pro was shown as fully covered by Teams Rooms Premium at High, for EUR 416.40 a year. Now the account gets one review note at EUR 0: a possible licence transition, to confirm when the legacy subscription expires and whether the move to Teams Rooms Pro is complete before either licence is released. Other savings on the account are unaffected.

- Conditional Access, Cloud PC, No Activity and the remediation plan (scenarios 110, 150, 050). A person in Conditional Access scope whose only Entra ID P1 comes with a Teams Rooms licence used to get no Conditional Access card. Now the card is shown, priced as described in the scenario 110 bullet above (or at Review with the amount withheld where the mailbox type was not read), and the text says the P1 on the account comes with Teams Rooms licensing, can cover the room device's sign-ins, is not counted as the person's entitlement, and asks whether the person uses the account. A person with a real user licence that supplies Entra ID P1 still gets no card, a room mailbox still gets none, and an account with no Entra ID P1 at all still gets the ordinary card (High, EUR 76.92). The Cloud PC prerequisite card names Intune and Entra ID P1 as missing when only a Teams Rooms licence supplies them, with a saving of 0 before and after. The No Activity note that removing a licence would remove Conditional Access coverage no longer appears when the only Entra ID P1 comes with a Teams Rooms licence; no figure moves. In the remediation plan, a Teams Rooms licence kept beside the suite being replaced is not read as keeping Entra ID P1 or Intune for the person. For Microsoft 365 E3 with Teams Rooms Pro, Conditional Access in scope and a move from E3 to E1, the plan now adds back Entra ID P1 (EUR 6.41 a month), so that seat's figure is EUR 76.92 a year lower than before, and the Intune entitlement disclosure is raised.

- Guest-typed room (scenario 125, Guest Review). A guest-typed account whose mailbox is a room or equipment mailbox and that holds a Teams Rooms licence is now a classification conflict. Before, the guest card put the Teams Rooms licence forward: a guest room with Teams Rooms Pro alone showed EUR 416.40 a year. Now one card, "Guest Room Classification Review" (new tag GUEST_ROOM_REVIEW, EUR 0, Review), asks whether a Teams Rooms device signs in with the account and asks for the account type to be corrected if so. No Teams Rooms licence is put forward as a guest saving. Other paid licences on the account are assessed by the room card (scenario 160) as on any room: with Microsoft 365 E5 the room row goes from EUR 1,148.88 to EUR 732.48, and with Exchange Online Plan 1 from EUR 458.40 to EUR 42.00. The card has its own dashboard tile and guide entry and is in no remediation package. An ordinary licensed guest is unchanged, and so is a guest on a user or shared mailbox holding a Teams Rooms licence. On a run without Exchange data the room mailbox is not known and the rule does not fire.

- Intune shelfware (scenario 225). For a person holding Enterprise Mobility + Security beside a Teams Rooms licence, the card no longer names Teams Rooms Pro as the licence through which Entra ID P1 would survive removal of the suite. With no other supplier the card reads as it does for the suite alone, and a real supplier (for example Microsoft 365 Business Premium, or a standalone Entra ID P1 or P2) is still named. Review and EUR 0 before and after.

- Unchanged: the room card (scenario 160), the catalogue and prices, and the rule that a Teams Rooms licence is put forward only beside another Teams Rooms licence, and the readers that do not count a Rooms licence for a person, are unchanged.

- A Teams Rooms licence is a device licence. On an account that is not a room device, it is no longer counted as the licence that keeps Intune or Microsoft Entra ID P1 for the account after a Microsoft 365 suite is removed. Microsoft describes Teams Rooms licences as licensing the room system; the presence of one on a person's account is not evidence that the person's Intune app protection or Entra ID P1 survives the removal of E3 or E5. The same holds for a person's Cloud PC: a Teams Rooms licence is not counted as supplying its Intune or Entra ID P1 prerequisite either.

- A person's mailbox, used for email only, on Microsoft 365 E3 beside Teams Rooms Pro (also beside Teams Rooms Standard or Teams Rooms Premium), where the run could not establish whether Intune app protection covers the account: the E3 to E1 downgrade card, which booked EUR 371.64 at Medium, now stays a review at no saving, as for the same person without the Rooms licence. With a litigation hold, the Exchange-only downgrade card, which booked EUR 393.24, now stays a review at no saving. On Microsoft 365 E5 beside Teams Rooms Pro with unknown coverage, the Exchange-only downgrade card, which had booked EUR 690.48 (EUR 649.68 on a litigation hold) since the duplicate-coverage change described further down in this entry, returns to a review at no saving.

- For the same person where app protection is known to cover the account, the E3 to E1 downgrade card goes from EUR 371.64 to EUR 288.84 (the cost of keeping Intune is netted again). On Microsoft 365 E5 beside Teams Rooms Pro with known coverage, the E5 licence is still put forward for an Exchange-only downgrade, at EUR 607.68 instead of EUR 690.48. With a Conditional Access policy in scope on E3 beside Teams Rooms Pro, the E3 to E1 downgrade card no longer says that another licence on the account already provides Microsoft Entra ID P1, and the Entra ID P1 replacement is netted, so the card books EUR 294.72 at Review. On an archive mailbox, the frontline card books EUR 242.76 for E3 beside Teams Rooms Pro or Teams Rooms Premium, instead of EUR 319.68, and EUR 499.20 for E5 beside Teams Rooms Pro, instead of EUR 576.12; the Entra ID P1 replacement, EUR 76.92, is netted.

- A shared mailbox holding Microsoft 365 E3 or E5 beside the retired Teams Rooms Premium, with a Conditional Access policy in scope: the non-human premium card books EUR 295.56 (E3) or EUR 552.00 (E5) instead of EUR 372.48 or EUR 628.92. The EUR 76.92 is the cost of replacing Entra ID P1 for a mailbox whose Conditional Access dependency the card preserves; it is not a rule that every shared mailbox needs Entra ID P1. With Conditional Access collected and the mailbox outside its scope, nothing is deducted, and the figures are unchanged at EUR 372.48 (E3) and EUR 628.92 (E5).

- Unchanged: for a room device nothing changes, and the room card reads a Teams Rooms licence as before; a room holding Teams Rooms Pro and Microsoft 365 E5 still shows EUR 732.48 on the room card and keeps its Rooms licence. A genuine user licence that stays still counts: Business Premium beside Enterprise Mobility + Security E3 on the same unknown-coverage seat still books EUR 187.20 at Medium on the Exchange-only downgrade card.

- Before, when an account held a Teams Rooms licence beside a suite whose plans include the Rooms licence's plans (Microsoft 365 E5 is the example), the duplicate-coverage card said the Rooms licence was "fully covered by" the suite, at High confidence, and booked the Rooms licence's price: EUR 416.40 for Microsoft Teams Rooms Pro and EUR 342.00 for Microsoft Teams Rooms Standard. On a room mailbox the room card put the Microsoft 365 E5 suite forward on the same account at EUR 732.48, so together the two cards booked the room's whole licence cost: EUR 1,148.88 for a room holding Teams Rooms Pro and Microsoft 365 E5, and every licence on the room was put forward.

- Now, a Teams Rooms licence is put forward as a duplicate only beside another Teams Rooms licence. A licence that is not a Teams Rooms licence never makes a Teams Rooms licence a duplicate, whatever that licence costs (a price, a 0.00 price or no price in the price list) and whatever the mailbox is (a room, or a person's own mailbox). The reason, per Microsoft's Teams Rooms licensing page, is that a shared meeting device requires a Teams Rooms licence, and per-user Microsoft 365 suite licences are not authorised for use on shared meeting devices. On that same room the figure is now EUR 732.48, the room card alone on the suite, and the Teams Rooms Pro licence is kept.

- The room this was reported on held Microsoft Teams Rooms Standard, Visio Plan 2 and Microsoft 365 E5 with Calling Minutes, a suite with no price in the price list. Before, it showed EUR 498.00 (EUR 156.00 for the Visio licence plus EUR 342.00 for the Rooms licence); now it shows EUR 156.00, the Visio licence alone. The room card stays a review at no saving there, because the suite has no price.

- Unchanged: a Teams Rooms licence beside another Teams Rooms licence is still compared, and a standalone licence that a Teams Rooms licence itself includes is still put forward (Microsoft Entra ID P1 beside Teams Rooms Pro, EUR 76.92). A room holding Teams Rooms Pro and Microsoft 365 E3 shows what it showed before (EUR 476.04, the room card on the suite). On a room holding Teams Rooms Pro, Microsoft 365 E5 and a standalone Microsoft Entra ID P1, the P1 is still put forward (EUR 76.92) and the Teams Rooms licence is not. The room card and the price list are not changed.

- Knock-on, measured on the seat sweep: on an account where another card (the guest review, legacy service account or forwarding mailbox card) had deducted the duplicate-coverage card's claim from its own figure, that card now carries the amount itself, and those accounts' totals are the same or lower. That change alone raised 10 totals -- a person's own mailbox holding Teams Rooms Pro beside Microsoft 365 E5 with email-only use and unknown app-protection coverage, where the Exchange-only downgrade card booked EUR 690.48 or EUR 649.68 -- and a later change in this release returns those to a review at no saving.

- **Standard runs wait up to 90 minutes for the audit log by default.** Without `-OutputProfile Secure`, the read of the audit-log searches at the end of collection now waits up to 90 minutes by default (before: 15), as a Secure run already did. A value you pass with `-AuditLogWaitMinutes` is used as given in both profiles. Collection still ends as soon as the searches are read, so a run whose searches are read within 15 minutes is unchanged.

- **Verified at release scale.** Tests: 17,852 passed, 0 failed, 2 skipped of 17,854 across 97 files. The seat sweep over 425,060 synthetic accounts, run against the previous release, gave PASS: 19,008 accounts differ; 10,834 totals are lower (EUR 3,146,714.88 in all) and 786 are higher (EUR 57,102.48, the Entra ID P1 replacements no longer deducted for a P1 that came only with a Teams Rooms licence); no total is above the account's licence cost; the compliance cost total rises by EUR 127,841.04, EUR 76.92 on each of 1,662 accounts. The before and after figures quoted in the bullets above were measured per change during this release; some of the 'before' figures never shipped. Known and unchanged: a guest whose mailbox type was not established and who has never signed in, is dormant or is disabled still has a Teams Rooms licence put forward by the sign-in based assessments.

### v0.9.236 -- A failed Word report or privacy restore no longer ends a run as complete; the closing banner states analysis gaps; three cards say how they relate to another card on the same account; the Word reports install one exact docx version

- **Three cards say how they relate to another card on the same account.** Each gains one sentence, and
  only when the other card is there. The Exchange-only downgrade card beside an E5 consolidation or suite
  inversion option: "A separate E5 consolidation option appears in this assessment -- that option and this
  downgrade are alternative directions for this account's suite licensing, not additive actions." The E3 to
  E1 downgrade card beside a Stale Sign-In review: "A separate Stale Sign-In review also appears in this
  assessment -- that review is about sign-in hygiene, and this downgrade is a license option beside it, not a
  contradiction of it." The unused calling plan card beside a Teams Unbundling option: "A separate Teams
  Unbundling option also appears in this assessment -- that suite swap and reclaiming this calling plan
  address different licences and fit together." No saving, tier or confidence changes, and no card is added
  or withdrawn.

- On a Standard run, if the Word assessment report or the Word remediation proposal cannot be generated, the run now ends with `Assessment run INCOMPLETE`, lists what failed and exits with an error, instead of the completion line. This includes a machine where Node.js is missing or the `docx` package cannot be installed. The CSV files, the Excel workbook and the dashboard are still written first. A failed dashboard, customer workbook or remediation dashboard remains a warning, as before.

- Running `postprocess/M365-AssessmentDoc.ps1` by hand now ends with an error when the report generator fails. The report data file is kept for diagnosis, as before.

- Reading and changing the usage-report privacy setting (`displayConcealedNames`) is now retried on throttling and server errors.

- With `-RestorePrivacySetting`, a restore that fails now ends the run with an error that names it and the manual steps. Before, the run showed a warning and then the completion line. The default is unchanged: without the switch the setting stays lowered for follow-up runs.

- **The closing banner says when the analysis had gaps.** When users were skipped after an error,
  or scenario evaluations failed and were left out, the run already warned mid-run; the closing banner still
  said "complete" in green and nothing else. It now adds one yellow line under that line with the counts, for
  example `Analysis gaps: 3 of 500 user(s) were skipped after an error; 7 scenario evaluation(s) failed and
  were left out -- details in the log.` The line appears in both output profiles (Standard and Secure)
  and is written to the run log as a warning. A run without gaps prints exactly what it printed before. The
  run is not stopped and no output file changes.

- **A catalogue price that overrides the price list is logged.** A `skuMonthlyPricesEUR` block in
  `M365SkuData.json` replaces the price from `M365SkuPricing.csv` for the same part number. That happened
  silently. The run log now carries a warning naming the part number, both prices and that the catalogue
  price is used. An equal price and a part number that is only in the catalogue give no warning. The shipped
  catalogue has no such block, so no price changes.

- The Word assessment report and the Word remediation proposal now install exactly version 9.6.1 of the `docx` package on a machine that does not have it, instead of the newest 9.x release. The install no longer writes a `package.json` or a `package-lock.json` into the tool folder, and a failed install names that exact version in the message that tells you how to install it by hand.

- When Microsoft Graph throttles or fails a request and gives the wait as a date (`Retry-After: Wed, 21 Oct 2026 07:28:00 GMT`) instead of a number of seconds, the retry now waits until that date, up to the same 120-second limit, instead of using the audit's own back-off. A wait in seconds works as before. A value that is not a whole number of seconds, such as `1.5` or `+30`, is ignored and the audit's own back-off applies.

- **The console says "Assessment"; the Secure profile waits up to 90 minutes for the audit log.**
  The start line, the completion line and the run log header now read "M365 License
  Optimization Assessment" (before: "Audit"). With the Secure output profile, the default
  audit-log wait is 90 minutes (before: 30); Standard stays at 15. A value you pass is used as
  given in both profiles. Collection still ends as soon as the audit-log searches are read; the
  wait is an upper limit. No assessment or figure changes.

- Added a versioned source-owned runtime inventory, semantic memory exporter and explicit memory-host hooks. Secure packaging no longer needs source text patches for future contract versions.

- Added an opt-in Secure output profile with concise progress, three completed customer reports and isolated working files; the default Standard CLI remains unchanged.

- Added export-boundary, profile-lifetime and report-failure regression tests. See [the runtime contract](packaging/README.md) for the host and verification interfaces.

- **The test run on CI fails when Node.js, the docx package or ImportExcel is missing.** Tests that need one
  of them skip themselves on a machine without it, which is intended on a laptop. On the CI runners a missing
  one now fails the run instead of ending green with tests skipped. Node.js 18 or later is required there.

- **Verified at release scale.** Tests: 17,020 passed, 0 failed, 2 skipped of 17,022 across 88 files. The
  release was compared with v0.9.235 on 386,120 synthetic accounts: no saving, compliance cost, tier or
  category moved and no card was added or withdrawn; 1,822 accounts differ in card text only (910 unused
  calling plan cards, 912 Exchange-only downgrade cards), each by the new sentence. The comparison has no
  account that shows the E3 to E1 downgrade card beside a Stale Sign-In review, so that sentence is covered
  by the tests alone.

### v0.9.235 -- The executive summary, the dashboard tiles, the Word report's tables and the Excel pivot follow each account's assessed tier; dormant admin accounts count in Tier 1; a shared mailbox swap moves to Tier 2

- **The dashboard tiles and the Word report's tables follow each account's assessed tier too.** On the
  dashboard a category with accounts in two tiers shows one tile per tier (`Dormant Accounts (Tier 1)`,
  `Dormant Accounts (Tier 2)`), each with that tier's accounts and money; a category in one tier keeps its
  name and sits under the tier its accounts carry. A review finding (Admin Review, Stale Sign-In, Copilot At
  Risk, a retained shared mailbox) shows as a count; its accounts' savings from other findings are on one
  `Savings from other findings on review-only accounts (Tier N)` tile per tier, whose account count is an
  overlapping subset. A compliance tile shows the savings from other findings on its accounts, captioned
  so. Copilot At Risk no longer carries an advisory amount. The Word report gains an Other table (the Tier 3
  rows, their residual row, the Other subtotal), builds all three tables from exact amounts (a saving under
  one euro no longer disappears behind the dashboard's whole-euro figure), and says "Category savings and
  savings from other findings on review-only accounts add up to each section's subtotal." only after
  checking every table against its subtotal to the cent; a report whose tables would not add up is not
  written. A report built from the output of v0.9.234 or an earlier release keeps the earlier wording (output
  of a development build made between the two parts of this change pairs the new summary with the old
  dashboard and is refused until the dashboard is regenerated). The Excel Assessments sheet reads each
  account's main finding from its own category, so a Power BI saving recorded after a data-gap note is no
  longer blanked. A dashboard row that books a saving without a valid tier now stops the dashboard with an
  error naming its category. Unchanged: every account's card, category, tier and booked saving; the
  subtotals; Other savings; and Estimated Optimization Potential. Verified: the dashboard
  and both Word input paths rebuilt from a 48-run synthetic corpus and from 43 real assessment runs agree with
  the executive summary in every Tier 1, Tier 2 and Other section to the cent (on the real runs the previous
  version's Word tables matched 23 of 129 sections when built from the dashboard and 66 of 129 when built from
  the summary text, and had no Other table); the Excel Assessments pivot of the real runs is unchanged (0 of
  963 cells moved); 28 of 28 mutants killed by named tests; suite 16,764 passed / 0 failed / 2 skipped of
  16,766 across 85 files.

- **Executive-summary category rows now sit under the tier their accounts carry.** A category with
  accounts in both tiers gets one row per tier, each with that tier's accounts and money.
  The main finding that places an account is taken from the account's own card, never from the
  order in which findings were recorded.
  Categories whose cards are all Tier 2 (Unused Premium Add-Ons, Duplicate Licenses, Non-Human
  Premium, Copilot Reclaim, Copilot At Risk) left the Tier 1 list and print under Tier 2 only. Each
  category row books the whole saving of the accounts whose main finding it is, at that tier; a review
  finding (Admin Review, Stale Sign-In, Copilot At Risk, a retained shared mailbox) books nothing, and
  its accounts' savings from other findings are on the `Savings from other findings on review-only
  accounts (N accounts, an overlapping subset of the rows above)` line. The rows of a section plus that
  line add up to that section's subtotal to the cent. In `M365_ExecutiveSummary_*.csv` and `M365_OptimizationSummary_*.txt`, the four License
  Arbitrage views and the Frontline rescue alternative print after the Tier 2 subtotal under the Tier
  value `Tier 2 view`, below a `Detail views -- overlap with totals; do not add` header; the text
  summary prefixes each with `[view]`. A new `License Arbitrage` row carries its money once. Tier 3
  money prints by category under the Tier value `Other`. Unchanged: every account's card, category,
  tier and booked saving; the TIER 1 and TIER 2 subtotals; Other savings; and the headline Estimated
  Optimization Potential. The heatmap and the Word report follow the same rule since the entry above.
  Verified: 16,702 passed / 0 failed / 2 skipped of 16,704 across 85 files; the executive
  summary rebuilt from 44 real audit runs on both versions -- headline, both subtotals and Other
  savings identical on every run, every section's rows plus its residual line equal to its subtotal.

- **Executive-summary savings subtotals now follow each account's assessed tier.** Some savings move
  between Tier 1 and Tier 2; total estimated savings are unchanged. The two subtotals used to be
  summed from a fixed list of categories, so a category with cards in both tiers landed wholly in
  one subtotal. Now each account's row counts whole in the subtotal of the tier its own card
  carries. Across 48 real audit runs, Tier 2 cards that were counted as Tier 1 move to Tier 2
  (unused premium add-ons, duplicate licences, shared-mailbox candidates, disabled accounts where
  only a Defender add-on is netted, and shared mailboxes kept on a downgraded licence); Tier 2
  cards on accounts whose main finding is Copilot usage or an overlapping licence assignment move
  from the Other savings line to Tier 2; and savings on an account whose main card is a Tier 3
  compliance finding move to the named Other savings line. No account's booked saving or card
  changes, and the subtotals plus Other savings, the unassigned pool and tenant right-sizing still
  add up to Estimated Optimization Potential exactly. A row that books a saving without a valid
  tier now stops the run after the CSVs are written, with an error naming its category, instead
  of the tier being guessed from the category.

- **Dormant admin accounts count in Tier 1.** The dormant-admin card (tag `DORMANT_ADMIN`, category
  `Dormant Admin Review`) is a Tier 1 card: it books the admin account's whole licence. Its category
  was missing from the list the Tier 1 subtotal reads, so its amount landed in the Tier 2 subtotal,
  and no Tier 2 line named it. It now counts in the Tier 1 subtotal and has its own Tier 1 line,
  `Dormant Admin Review (admin account, no interactive sign-in >N days)` in the CSV, and
  `Dormant admin accounts (no interactive sign-in >Nd)` in the text summary.

- **A shared mailbox swap moves to Tier 2.** A shared mailbox under 50 GB inside a Defender for
  Office 365 policy can have its licence replaced by a standalone Defender for Office 365 P1 add-on.
  That swap is a Tier 2 saving: the licence price minus the add-on. It used to count in the Tier 1
  subtotal under `Shared Mailbox (no license needed under 50 GB)`. It now counts in the Tier 2
  subtotal, under the new line `Shared Mailbox to Defender for Office 365 P1 add-on (under 50 GB, in
  a Defender policy)`. The Tier 1 line keeps only the licence removal. The text summary carries the
  swap as `Shared mailbox -> Defender for Office 365 P1 add-on (<50 GB)`, and the cost analysis gains
  a line for it, with `Total identified waste` unchanged. No assessment card, its savings figure, its
  tier or confidence, or any per-user row changes. Tier 1, Tier 2, other savings, the unassigned pool
  and tenant right-sizing still add up to Estimated Optimization Potential exactly.

- **Verified.** Full Pester suite on the head: 16,673 passed / 0 failed / 2 skipped of 16,675
  tests across 85 files. No seat sweep covers these changes, because the sweep never builds the
  executive summary. Instead the executive summary was rebuilt from the per-user CSVs of 48 real
  runs (550 to 3,453 accounts each), once with the previous code and once with this one. Estimated
  Optimization Potential was identical on every run; 40 runs move money between Tier 1, Tier 2 and
  Other savings, and on each of them the three movements equal, to the cent, the savings of the
  rows whose own tier differs from the tier the old category list assumed. For the earlier change
  in this section (the dormant-admin line and the shared-mailbox swap) the same rebuild of three of
  those runs showed Tier 1 going from EUR 7,265.64 to 7,948.80 and Tier 2 from 1,324.80 to 641.64
  on the 2026-11-08 run (20 accounts), with the headline unchanged.

- **Verified at release scale.** Full Pester suite on the release head: 16,764 passed, 0 failed, 2
  skipped, of 16,766 tests across 85 files (v0.9.234 recorded 16,663 across 85 files). No seat sweep:
  no assessment card, savings figure, tier or confidence and no per-account row changes in this
  release, and the sweep never builds the executive summary, the dashboard or the Word report.
  Instead each output these changes touch was rebuilt from real runs with the previous and the new
  code, as the entries above describe: the executive summary from 48 real runs and its rows from 44,
  with Estimated Optimization Potential identical on every run; the dashboard, both Word input paths
  and the Excel pivot from 43, with every Tier 1, Tier 2 and Other section adding up to its subtotal
  to the cent. No Graph permission is added and no collected data changes, so no re-consent is
  needed.

### v0.9.234 -- The Exchange Kiosk card stops pricing a Kiosk the account already holds; a licence assigned inside a shelfware card's window is held back; downgrades that take Intune away read Intune app protection; the Entra ID P2 downgrade reads Entra governance

- **Six new read-only permissions.** This release adds six read-only Microsoft Graph application
  permissions in total: `DeviceManagementApps.Read.All` (Intune app protection),
  `PrivilegedEligibilitySchedule.Read.AzureADGroup`, `PrivilegedAssignmentSchedule.Read.AzureADGroup`,
  `RoleManagementPolicy.Read.AzureADGroup`, `AccessReview.Read.All` and
  `EntitlementManagement.Read.All` (Entra governance). No write permission is added. Existing app
  registrations need them granted with admin consent before the next run: re-run the app registration
  setup script, or add them by hand and grant admin consent. Until consent is granted, the run
  continues with a warning, and these cards book no saving and are held at Review, with the figure
  shown for comparison only: Microsoft 365 E3 to Office 365 E1, the Exchange-only downgrade of a
  suite that includes Intune and Business Premium to Business Standard (on accounts where no other
  held licence keeps Intune), and the Entra ID P2 to P1 downgrade. The Entra Suite consolidation that
  follows it also books no saving, unless the read of who approves PIM activations for Microsoft
  Entra roles, which needs no new permission, finds a dependency; it then books on its own figure.
  The bullets further down give the detail of each.

- **Kiosk already held.** Where another held licence already includes an Exchange Online Kiosk
  mailbox (Microsoft 365 F3, Office 365 F3, their EEA editions without Teams, or a standalone
  Exchange Online Kiosk licence), the Exchange Online Plan 1 to Kiosk card (`EXO_KIOSK`) now proposes
  removing the standalone Exchange Online Plan 1 and books its whole list price, EUR 42.00/yr, instead
  of pricing a second Kiosk beside the one the account already pays for (EUR 21.24/yr before: Plan 1
  less a new Kiosk). Where that mailbox has an archive and no held licence keeps it, the card prices
  the Exchange Online Archiving add-on (EUR 2.60/mo, EUR 31.20/yr) beside the held Kiosk and books
  the net EUR 10.80/yr at Medium confidence, where before those seats booked nothing at Review. The card also says to switch the held licence's
  Kiosk plan back on where the per-licence data shows it off, since Microsoft does not allow a Kiosk
  beside Plan 1 on one mailbox, and asks to verify the plan is enabled where that data is absent; a
  licence an earlier card already books for removal does not count as a provider, and Microsoft 365
  F1, which includes no mailbox, stays on the purchase path as before.

- **Verified at scale.** Full Pester suite on the head: 14,558 passed / 0 failed / 2 skipped of
  14,560 tests across 83 files. Seat sweep
  against master over 331,296 synthetic seats for the Kiosk-already-held change: Verdict PASS; 3,644
  cards changed, every one `EXO_KIOSK`; rows higher 3,608 (+EUR 66,655.20 in total), rows lower 0; no
  card added or removed, and no other card's figure moved. A second seat sweep against master for the
  Teams-unbundling follow-up: Verdict PASS; 80 cards changed, every one `EXO_KIOSK`, each from
  EUR 21.24/yr to EUR 42.00/yr; rows higher 80 (+EUR 1,660.80 in total), rows lower 0; no card added
  or removed, and no other card's figure moved. Seat sweep against master over 331,296
  synthetic seats, run as a control: Verdict PASS; the text of 24,946 cards changed
  (`INTUNE_SHELFWARE` 17,894, `ENTRA_P2_DOWNGRADE` 4,388, `E3_TO_E1` 2,664); rows higher 0, rows
  lower 0; no card added or removed, and no figure, tier or confidence moved.

- **A Teams-unbundling swap keeps the Kiosk.** Where a booked Teams-unbundling swap (the
  TEAMS_UNBUNDLING card) replaces the Kiosk-providing licence (Microsoft 365 F3 or Office 365 F3) with
  its EEA (no Teams) edition on the same account, the Exchange Online Plan 1 to Kiosk card
  (`EXO_KIOSK`) now treats the Kiosk as staying with the account, proposes removing Exchange Online
  Plan 1 and books its whole price, EUR 42.00/yr; before, the card kept the purchase path and booked
  EUR 21.24/yr for a new Kiosk. The card names the no-Teams edition the account would move to as the
  licence the Kiosk comes with, and asks to verify that licence's Exchange Kiosk plan is enabled as
  part of removing Exchange Plan 1. The Teams-unbundling card's own figure is unchanged; the two cards
  book on different licences. A swap whose replacement does not include an Exchange Online Kiosk
  mailbox (for example Microsoft 365 F1 to its EEA edition), or any other earlier card that books
  removing the licence, leaves the Kiosk card on the Kiosk purchase path as before.

- **Wording changes on the Intune, E3 to E1 and Entra ID P2 cards.** No savings figure, tier,
  confidence, priority or claimed licence changed on any account; this is a wording change only. On
  an account with zero Intune-enrolled devices that holds a standalone Intune licence or Enterprise
  Mobility + Security E3 or E5, the Intune shelfware card (`INTUNE_SHELFWARE`) no longer says "The
  MDM/MAM capability is entirely unused" (standalone card) or "so its Intune (MDM/MAM) workload
  appears unused" (EMS cards). Both cards now add: "No Intune device management (MDM) was found,
  and Intune app protection without enrollment (MAM) was not assessed." The standalone card now
  ends with: "Removing the standalone license or enrolling devices may be worth considering once
  app protection use is reviewed." The EMS cards' reclaim sentence now reads: "If none of them are
  needed either, the suite may be a candidate for reclaim once app protection use is reviewed." The
  per-device Intune licence card is unchanged. These cards book no saving, before and after, and
  their confidence is unchanged. On the E3 to E1 downgrade card (`E3_TO_E1`), on an account with
  zero Intune-enrolled devices, "No Intune-enrolled devices were found for this account, so no
  device-management dependency was detected." now reads "No Intune-enrolled devices were found for
  this account, so no device-management (MDM) dependency was detected, but Intune app protection
  without enrollment (MAM) was not assessed." The card's figure, confidence and the number of
  bullets on the dashboard are unchanged. On the Entra ID P2 to P1 downgrade card
  (`ENTRA_P2_DOWNGRADE`), "is not an admin (no PIM)" now reads "is not an admin (no directory-role
  PIM eligibility)". On the card shown when one of the Graph reads for admin roles, PIM or
  Conditional Access failed, "This account no PIM eligibility ..." now reads "This account has no
  directory-role PIM eligibility ...". On that same card, the sentence naming the checks that could
  not be verified now starts with a capital letter, so the dashboard shows it as a bullet of its
  own. The card's figure, confidence and the licence it names are unchanged.

- **New permission, admin consent needed again.** The audit now reads Intune app protection and app
  configuration policies, who they are assigned to, and the app registrations that carry them, through
  the read-only Microsoft Graph application permission `DeviceManagementApps.Read.All`. The app
  registration setup script adds it. Existing customers must grant admin consent again for this
  permission before the next run. Without it the run continues with a warning, and the three downgrade
  cards below book no saving (held at Review, the figure shown for comparison only) until consent is
  granted.

- **Downgrade cards read Intune app protection.** Intune app protection works without device enrollment,
  so an account with zero enrolled devices can still depend on Intune. Before this change, three
  downgrade cards that take Intune away read "no enrolled devices" as "Intune unused": Microsoft 365 E3
  to Office 365 E1 (`E3_TO_E1`), the Exchange-only downgrade (`EXO_ONLY_DOWNGRADE`, for a suite that
  includes Intune) and Business Premium to Business Standard (`BIZ_PREMIUM_WASTE`). Where an Intune app
  protection policy covers the account and no other held licence keeps Intune, the cost of keeping that
  protection through Intune Plan 1 (EUR 6.90/mo, EUR 82.80/yr) is netted out of the figure once and the
  card is held at Review. The Exchange-only card nets the same cost out of its Exchange Online Plan 2
  comparison. Where that cost takes the whole difference, the card shows Review with no saving. Where the
  Intune Plan 1 price is not on file, the card shows Review with no saving and says why. Where the
  policies could not be read completely (consent missing, or a read that did not finish), the card is a
  review with no booked saving and the figure is given for comparison only. The same holds account by
  account where the policies were read but whether one applies to this account could not be established,
  because their assignments or group members were only partly read; an account whose coverage the read
  did settle keeps its normal outcome. Where a policy's assignment uses a filter, the figure is kept and
  the card is held at Review, saying a policy exists in the tenant. Where another held licence keeps
  Intune, nothing is netted or held back, whatever the policies show. When the app protection read did not
  run at all, every card reads exactly as before. A downgrade held this way never lets a later downgrade
  card book in its place; the
  litigation-hold, archive and Cloud PC blockers are unchanged. Examples from the synthetic sweep:
  Microsoft 365 E3 to E1 goes from EUR 371.64 to EUR 288.84 at Review; the Exchange-only downgrade of
  Microsoft 365 E3 to Exchange Online Plan 2 goes from EUR 393.24 to EUR 310.44 at Review; Business
  Premium to Business Standard goes from EUR 76.32 to no saving at Review, because the Intune cost takes
  the whole difference.

- **Intune shelfware card names app protection.** The `INTUNE_SHELFWARE` card now says whether Intune app
  protection policies exist in the tenant, or that they could not be checked. No figure changes.

- **Verified at scale.** Full Pester suite on the head (merged with master): 16,536 passed / 0 failed /
  2 skipped of 16,538 tests across 84 files. Seat sweep against master over 376,320 synthetic seats:
  Verdict PASS; 6,224 seats differ, all on the new app-protection shapes; rows higher 0, rows lower
  2,030; 884 cards added, every one at Savings 0 / Review; no row above the account's cost.

- **Recently assigned licences.** A licence whose own assignment state changed less than its
  shelfware card's window ago is held back instead of booked. The date is Graph's
  licenseAssignmentStates lastUpdatedDateTime; no new permission. A card whose every priced licence
  is held back stays visible at Savings 0 and Review confidence, with conditional wording, the days held and the days to
  review, and says the date is the latest state change, not necessarily the first assignment.
  Windows: report period (Teams Premium, generic shelfware); PSTN call-log window (Audio
  Conferencing); 30 days (Visio, Project); Power BI activity-log window, up to 27 days (Power BI
  Pro, Premium Per User). At the full window, or with a missing, blank, unreadable or future date,
  the card books as before. The booked Audio Conferencing card names the PSTN window it read instead
  of "90 days". Premium Per User judges each licence on its own date and books only the others; a
  held-back add-on also holds back the Pro-bearing licences under it when nothing else that stays
  includes Power BI Pro. A held-back Teams Premium, Visio, Project or Audio Conferencing card still
  claims its licence. The summary and remediation plan count it as before.

- **The Entra ID P2 downgrade reads Entra governance first.** Before proposing the move from
  Microsoft Entra ID P2 to Microsoft Entra ID P1, the audit now reads the Microsoft Entra governance
  features whose users Microsoft's licensing requires to hold Microsoft Entra ID P2 or Microsoft
  Entra ID Governance: eligible or time-bound membership or ownership of groups managed in
  Privileged Identity Management (PIM for Groups); approving PIM activation requests, for Microsoft
  Entra roles and for PIM-managed groups; taking part in an access review, as a reviewer or as a
  reviewed user; and holding an access package assignment. Azure-resource PIM is outside this
  assessment and is not read.

- **Groups that can be PIM-managed are read one by one.** Microsoft Graph has no list of PIM-managed
  groups of its own, so the audit reads every group that can be PIM-managed: security and Microsoft
  365 groups that are not dynamic and not synchronized from on-premises. A mail-enabled security group
  whose PIM list fails on its first page with HTTP 400 and no error details is treated as not
  PIM-manageable only when nothing was read from it; if its other list returns items, the check stays
  open. Any other failed read, of that group or of any other, also leaves the check open.

- **Five read-only permissions, admin consent needed again.** The audit reads the governance
  features through five read-only Microsoft Graph application permissions:
  `PrivilegedEligibilitySchedule.Read.AzureADGroup`,
  `PrivilegedAssignmentSchedule.Read.AzureADGroup`, `RoleManagementPolicy.Read.AzureADGroup`,
  `AccessReview.Read.All` and `EntitlementManagement.Read.All`. Existing app registrations re-run
  the setup script and grant consent. No write permission is added. Without that consent, the Entra
  ID P2 downgrade books no saving until consent is granted.

- **The Entra ID P2 downgrade card names what it checked.** Until the governance read has run, the
  card is exactly as before. When nothing is found for the account, it keeps its figure, EUR
  32.76/yr at today's prices at Medium confidence, and names the features it checked. When a
  dependency is found, it books no saving, names the use, and explains that Microsoft licensing
  requires Microsoft Entra ID P2 or Microsoft Entra ID Governance for it. It is held at Review.

- **An unfinished read books no saving.** Where the read could not be completed for an account, the
  card books no saving, sits at Review, and names what could not be read: missing consent, a page
  that could not be read, PIM-managed groups that could not all be found, a participant who could
  not be identified, or an approval rule naming the requestor's manager or a sponsor. It shows the
  downgrade's value only as what it would otherwise save, and it never says the dependency is
  absent. One account's unfinished read does not affect another account that the read settles.

- **The Microsoft Entra Suite consolidation follows the downgrade.** Where the downgrade card could
  not complete its check, the consolidation of Entra ID P2 and Entra ID Governance into Microsoft
  Entra Suite also books no saving and names the same gap. Where a dependency is found, it books on
  its own figure, EUR 58.08/yr on Microsoft 365 E3 + Entra ID P2 + Entra ID Governance, because
  Microsoft Entra Suite includes both Entra ID P2 and Entra ID Governance.

- **A governance card beside a removal stays visible.** Beside a whole-account removal another
  assessment books, such as a dormant account, the downgrade advice stands down as before. Where a
  governance dependency was found or could not be assessed, a card with no saving stays to say so,
  so it is reviewed before the license is removed. A card that books no saving never takes the
  account's headline place from a card that books money.

- **Verified at scale.** Full Pester suite on the head: 16,648 passed / 0 failed / 2 skipped of
  16,650 tests across 85 files. Seat sweep against master over 386,120 synthetic seats: Verdict
  PASS; 232 seats differ, all on the new governance shapes; rows lower 92 (EUR -3,013.92 in total,
  92 x 32.76); rows higher 4 (EUR +101.28 in total, the consolidation booking EUR 58.08 instead of
  the downgrade's EUR 32.76 where a dependency was found); 64 cards added (the no-saving card beside
  a whole-account removal); no new co-fired pair.

- **The missing-module message names the install command.** When a required PowerShell module is
  missing, the console line and the error message now list the `Install-Module` commands for the
  missing modules and say to install them and run again. Before, they said to re-run with
  `-AutoInstallModules`, a parameter `Invoke-M365LOA.ps1` does not have, so following that advice
  failed. No assessment changes.

- **Verified at release scale.** Full Pester suite on the release head: 16,663 passed, 0 failed, 2
  skipped, of 16,665 tests across 85 files (v0.9.233 recorded 14,286 across 82 files). Seat sweep
  against v0.9.233 over 386,120 synthetic seats: Verdict PASS. 40,584 seats differ: 4,988 rows
  higher (EUR +95,322.24 in total) and 2,418 rows lower (EUR -583,354.08 in total). 948 cards were
  added, each at savings 0 and Review; no card was removed. No row is above the account's cost, there
  were no scenario errors, and compliance cost and licence prices are unchanged. Every moved row
  comes from a change described in this release.

### v0.9.233 -- The old script name is removed

- **The old script name `M365-LOA-v08.ps1` is gone.** The command is `.\Invoke-M365LOA.ps1`, with the
  same parameters as before. Running `.\M365-LOA-v08.ps1` now fails, because the file no longer exists.

- **Nothing an assessment produces changed in this release.** No module, scenario, post-processor,
  report generator or data file changed, so no row, card, figure or report text can move. Verified:
  the full suite passed 14,286 tests across 82 files (zero failures, two skips). No seat sweep was
  run: the sweep compares modules, scenarios and the two catalogue files, and none of them changed,
  so it would compare identical code.

### v0.9.232 -- The new script name, usage reports downloading in parallel again, and the audit-log read reporting progress

- **The script that runs the audit is now `Invoke-M365LOA.ps1`, and the old name still works in
  this release.** The command is `.\Invoke-M365LOA.ps1` with the same parameters as before. The old
  name `M365-LOA-v08.ps1` prints a notice that it was renamed and starts `Invoke-M365LOA.ps1` with
  the same parameters. The next release removes the old name.

- **The repository is tidier.** The post-processors and the standalone workbook script live in
  `postprocess/`, the Word generators in `report/`, and the licence catalogue, the price list and
  the rule pack in `data/`. The audit's outputs are still written into `output/`.

- **The banner, the log header and the completion line no longer carry a version number.** The
  banner at the start of a run and the header of the run's log file read
  `M365 License Optimization Audit`; the line at the end of a run reads
  `M365 License Optimization Audit complete`. The script's help no longer opens with a v0.8 title
  or names the old monolithic script, and its `-OutputFolder` help says the default is the output
  folder beside the script, which it has always been.

- **Usage reports download in parallel again, up to six at a time.** Since April 2026
  every run had quietly fallen back to downloading them one after another: the token the parallel
  downloads need was read from a request that had lost it on a redirect. The token is now taken
  from a call Microsoft Graph answers itself, with a permission the app registration already has;
  no new permission. When the parallel downloads cannot start, the console and the log now say why.

- **The audit-log read at the end of the data collection reports on the console.** One line comes
  before it starts, saying how many searches are submitted and waiting and how many minutes it
  waits at most. About once a minute one more line says it is still waiting, and a closing line
  says why it stopped: nothing left to read, the time limit, submitting stopped, or an unexpected
  error. Before, its only feedback was a progress bar, which many hosts do not show and no
  transcript carries; a run could look hung for up to fifteen minutes.

- **Maintainers' tooling reads the catalogue from `data/` only.** The seat sweep, the check that
  a change moves no figure, no longer accepts a tree with the catalogue at the repository root. The
  CodeRabbit configuration file is gone; CodeRabbit left the review pipeline on 2026-09-05.

- **Nothing an assessment produces changed in this release.** Verified: the full suite passed
  14,315 tests across 82 files (zero failures, two skips); the seat sweep over 318,320 synthetic
  seats against v0.9.231 passed with no seat differing: no row, no card and no figure moved.

### v0.9.231 -- Power Automate and Copilot activity from the audit log, prices for licences that had none, and fewer savings counted twice

- **Power Automate flow authoring and Microsoft 365 Copilot use in the audit log are now confirmed,
  so they change assessments on every run that reads the log.** An account the log shows authoring a
  flow or using Copilot is not treated as idle: the no-activity removal does not fire, and the
  Copilot reclaim stands down. The F3-to-F1 and frontline F1 offers fall back or stop booking where
  the log shows flow authoring or agent building. An idle Copilot holder the log shows prompting
  reads as active, and Copilot use hosted in Teams counts as Teams activity. Power Apps canvas-app
  launches stay unconfirmed and change nothing. Two open questions stay out of every assessment: a
  guest's zero is never read in any activity type, though a guest's positive evidence still counts,
  and a Copilot Studio agent interaction is never read as use, since no probe has shown whose
  identity an autonomous agent carries; a member's zero still reads as zero, and building or
  publishing an agent does count. Verified: the full suite passed 14,079 tests across 81 files (zero
  failures, two skips); the seat sweep over 318,320 synthetic seats against the previous master
  passed, with 18,316 seats differing, every one explained; rows are higher on 3,532 seats and lower
  on 3,974, and no row is above the account's cost.

- **A Power Automate per user plan held beside Power Apps Premium is no longer put forward as a
  duplicate.** Microsoft lists Power Apps Premium's Power Automate rights as covering flows only
  within an app, a condition this audit cannot see. Where the duplicate was the only card booking
  that licence, the account's figure falls by up to its annual price; where a guest review,
  forwarding-mailbox, legacy-protocol or room card books the account, that card now carries the
  price. The no-activity card's Power Platform note names the Power Automate licences Microsoft
  sells; such a card reads at Review. Two Power Automate part numbers on no Microsoft list leave the
  catalogue's names and prices; an account holding one reads it as a paid licence at an unknown
  price, with no saving booked. Verified: 13,992 tests passed across 80 files (zero failures, two
  skips); the seat sweep over 318,320 synthetic seats moved no row higher, lowered 640 rows and
  withdrew 1,108 duplicate cards.

- **A new Power Apps Review card (check 105) questions a Power Apps Premium licence whose canvas-app
  launches, flow authoring and Copilot Studio agent use the confirmed audit log measures at zero,
  and books no saving.** It covers enabled member accounts (not guests, shared mailboxes, rooms or
  equipment; administrators included) where the customer confirms that every relevant production
  environment logs to Purview. This audit does not read model-driven app use or flow runs, so the
  licence may still be in use; the card names both gaps and points to the Power Platform admin
  center's Active users and All licensed users reports, and shows the list price for comparison
  only, or says none is on file. Microsoft 365 Copilot and Microsoft first-party agent interactions
  do not stop the card, and the Power Apps per app plan is not assessed. It stands down beside a
  device-account, sign-in, dormancy or no-activity finding, a booked whole-account route or another
  finding that already books the licence, and never leads over one that books money. Power Apps
  launches are not confirmed yet, so no real run shows the card or changes a figure. Verified: the full suite
  passed 13,967 tests across 79 files (zero failures, two skips); the seat sweep over 316,020
  synthetic seats added the card on 40 seats at no saving and moved no figure.

- **The audit log collector reads the Copilot identities a real tenant writes, and counts
  Microsoft's own agents as activity, not as paid Copilot use.** The first probe on a tenant whose
  log records found two identity forms the collector did not read: Copilot.M365Copilot. and
  MicrosoftAgent. identities. Copilot.M365Copilot. now counts as Microsoft 365 Copilot, beside the
  documented Copilot.MicrosoftCopilot. form. Interactions with Microsoft's own agents, inside
  Outlook, Word and PowerPoint, have a measure of their own. They count as a person at work, which
  stands down inactivity findings and the Copilot reclaim, but never as use of the paid Microsoft
  365 Copilot licence. An idle Copilot holder seen only through them gets the Copilot watchlist card
  at no saving, with the sentence "The interactions with Microsoft first-party agents show activity,
  but do not establish use of the paid Microsoft 365 Copilot license." A later change in
  this section confirms Copilot use, so this applies on real runs. Every run changes the collected data: the user CSV
  gains the column Microsoft First-Party Agent Interactions, and an alias interaction moves from
  Copilot Other Interactions into the Copilot counts it belongs to. The probe prints more: identity
  forms from fixed lists, everything else masked, and licence-type and actor categories. The licence
  type decides nothing.

- **Copilot holders the confirmed audit log shows prompting are read as active, and the Watchlist
  wording no longer claims zero use.** A later change in this section confirms Copilot use, after
  two live runs on a tenant whose log records it, so the log-based changes below apply on real
  runs. A Microsoft 365 Copilot holder whom the confirmed log shows sending verified
  prompts is read as active, with no reclaim, even if the usage report shows no Copilot activity or
  was not available. The card says whether that report was read and what the log saw: Copilot
  interactions, dated active days, work-resource use, prompts and the three hosts used most. An idle
  Copilot holder whom the confirmed log shows at work in any confirmed kind gets the watchlist card,
  Copilot adoption to review, instead of no Copilot card. That card names the evidence and, beside
  Copilot interactions with no verified prompt, says that none of them is a verified prompt. Copilot
  interactions the confirmed log shows inside Teams count as Teams activity, so the no-Teams suite
  swap, the standalone Teams reclaim and the Exchange-only downgrade are not proposed for that user;
  cards held back for them show what any Teams user sees. A confirmed agent authoring event
  (building a Copilot Studio agent) keeps the seat off Microsoft 365 F1 while the current licence's
  Copilot Studio for Teams plan is switched on: frontline checks propose F3 instead, and the
  F3-to-F1 review shows its figure for comparison only, booking nothing. Agent or Copilot chat alone
  never does this. The guest review names a guest's Copilot and agent evidence once, beside any
  Power Apps or flow evidence its note names. Add-on shelfware cards name the audit-log evidence in
  a sentence of their own, at the same figure. The executive and text summaries gain a Copilot
  audit-log row (measured, or observed with its reason) and counts of Copilot holders by dated
  active days. The dashboard shows each holder's audit-log figures and, only when measured, the
  median Copilot interactions per active holder; a holder the log shows prompting counts as used in
  the Provisioned vs Used matrix. In the user CSV, the Copilot Days Active column is left blank when
  the log could not date every one of a holder's Copilot interactions; the interaction count is
  kept. The four wording changes below apply to every run, including runs without audit-log
  collection. Every Watchlist label reads "Copilot adoption to review", and no watchlist text in the
  summaries or on the dashboard says "zero Copilot usage" any more, because a holder on the
  watchlist may have no usage report or may show confirmed audit activity. The watchlist card says
  "No Copilot activity recorded in the usage report." where that report was read, and "Copilot usage
  could not be measured from the usage report" where it was not. The Word report's Copilot pipeline
  table again lists the pipeline lines its parser had dropped, and an older run's summary no longer
  lists the watchlist line twice. The dashboard's Copilot app gap lists say whether the usage report
  was read, and read "not reported" when it was not. A run whose only unmeasured Copilot cards are
  watchlist cards now reads as unmeasured on the dashboard, where it read as measured before.
  Nothing in the audit's Graph calls or permissions changes.

- **Per-user Power Apps, Power Automate and Copilot activity reaches the assessments only for a
  confirmed kind.** The kinds are Power Apps launches, Power Automate flow authoring and Copilot
  activity. A later change confirms a kind by naming it, after a first live run on a tenant whose
  log records it shows its records arrive as expected. A later change in this section
  confirms flow authoring and Copilot use; Power Apps launches are not confirmed yet. Once confirmed, a kind's positive counts are read as a person
  at work. The no-activity check no longer reads such an account as idle, so it raises no "no
  activity", background-sync or cold-storage card, and the mailbox-storage card counts it as in use.
  The legacy-service and forwarding-mailbox checks count it as a person at work beyond email. The
  Copilot reclaim no longer offers to remove the Copilot licence of a holder the log shows at work,
  guests included; that evidence never counts as Copilot use. For a person the log shows launching
  Power Apps or authoring flows, the frontline checks propose an F3 licence, which carries both, not
  Microsoft 365 F1, which has neither, where F3 costs less than the current licence. The F3-to-F1
  check puts that move forward for review, booking nothing. The guest review names a Power Apps
  launch or flow the log shows and asks which licence supports it; a guest the log shows at work in
  any confirmed kind moves to review where no dependency was found, naming the activity. Where cards
  mention Power Platform use, the note says what the log observed, or that it may not cover every
  environment when none was observed. Only where that absence is measured
  (-PowerPlatformAuditCoverageConfirmed passed, the area read completely and the log seen recording
  it) does the note's Power Platform question narrow to flow runs and model-driven apps, which this
  audit does not read. A positive count changes a card only when the collection loaded; an absence
  keeps every condition of the previous change. Nothing in the audit's Graph calls, permissions or
  collected columns changes.

- **The audit reads Power Apps, Power Automate and Copilot activity per user from the Microsoft
  Purview audit log.** It writes thirteen new columns at the end of the user CSV: six Power Platform
  columns, filled for every account, and seven Copilot columns, filled only for Microsoft 365
  Copilot licence holders. No assessment, card or figure reads them yet; the customer workbook omits
  them. In the count columns a blank cell means not read, and an observed count is always written.
  Power Apps Last Launch and Copilot Hosts are filled only beside a positive count. Copilot Prompts
  is 0 only when, besides the conditions in the next sentence, the account had Copilot interactions
  and every one of them was identified as Microsoft 365 Copilot and carried prompt metadata;
  otherwise a zero stays blank. A 0 is a measured zero, written only when audit ingestion is on, the
  area was read in full, the log was seen recording it, and the operator passed
  -PowerPlatformAuditCoverageConfirmed, saying the customer confirmed every relevant production
  environment logs to Purview for the audit window. A run that runs out of its -AuditLogWaitMinutes
  (15 by default) keeps the newest weeks and reads the rest as not read, never as zero. It needs
  one new read-only application permission, AuditLogsQuery.Read.All; existing setups re-run the
  setup script to grant it. Only counts, dates and host names are kept per user; file names, URLs,
  message content and raw audit records are not kept, logged or exported. Known limit: until a
  tenant's first live run confirms the operation names and the search-status permission, do not pass
  -PowerPlatformAuditCoverageConfirmed there; that first run is tools/Invoke-AuditLogProbe.ps1,
  which the tenant owner runs once. The probe prints counts and Microsoft's own operation and host
  labels, and nothing that identifies the tenant or a person; it does not change the tenant's report
  privacy setting.

- **The Purview Suite FLW is Microsoft 365 F5 Compliance under a new name, so the audit now counts
  it as carrying Exchange Online Archiving and withdraws its unsupported EUR 6.00 price.** Before,
  the audit's catalogue treated the Purview Suite FLW as a separate product with no archive and a
  list price of EUR 6.00 a month that no Microsoft page supports. Microsoft's Modern Work Plan
  Comparison for enterprise, published 1 October 2026, lists the Purview Suite FLW where Microsoft
  365 F5 Compliance stood, and Microsoft's Purview service description carries only the new name.
  Microsoft's plan list for F5 Compliance includes Exchange Online Archiving, so the audit now
  treats the suite as it treats F5 Compliance: wherever a held F5 Compliance keeps a mailbox's
  archive, a held Purview Suite FLW does too. The room assessment keeps it with its Microsoft 365 F3
  base; the guest review prices a replacement that includes the archive before handing it back; the
  inactive-mailbox, storage and Kiosk cards read its archive; and a standalone Exchange Online
  Archiving add-on held beside it is reported as included in it (EUR 31.20 a year). The price is
  withdrawn: the part number the catalogue gave the suite appears on no Microsoft page (the
  product's real identifier is F5 Compliance's), so a licence under that part number is now reported
  as paid at an unknown price, and the run's pricing-gap warning names it. On an account holding it,
  no duplicate card names the Purview Suite FLW as the redundant licence, because an unpriced
  licence is never put forward. Whole-account figures (disabled, dormant, never-signed-in,
  forwarding, legacy-protocol, guest, shared-mailbox and room cards) no longer include EUR 72.00 a
  year for it. Where the guest review books no figure on a guest holding it, because the replacement
  it prices costs more than the account's known cost, the F3-to-F1 review (EUR 76.32 a year, Review)
  and the OneDrive Kiosk notice appear beside that guest, as they do beside any licence without a
  price. Microsoft 365 F5 Compliance keeps its name in the audit, because Microsoft's licensing
  reference still lists the part number under that name. None of the 40 real audit runs holds the
  Purview Suite FLW part number, so no delivered assessment changes. Verified at release scale, the
  full suite passed 10,599 tests across 73 files with zero failures and two skips; the previous
  version recorded 10,589 across 73 files, so 10 tests are new. A seat sweep against the previous
  version on 223,288 synthetic seats (two new licence stacks: the Purview Suite FLW on Microsoft 365
  F3 alone and beside an Exchange Online Archiving add-on) passed, differing on 6,916 seats, all
  holding the Purview Suite FLW. 4,040 rows are lower, by EUR 289,647.84 in total, because the
  withdrawn EUR 72.00 a year is no longer in the whole-account figures and the room assessment keeps
  the suite for its archive. 516 rows are higher, by EUR 15,220.80, because a standalone Exchange
  Online Archiving add-on beside the suite is now reported as included in it (EUR 31.20 a year) and
  guest rows are no longer netted off by it. No row is above the account's cost, and there are no
  errors.

- **The Microsoft Purview Suite is no longer reported as included in a frontline compliance add-on
  or in Enterprise Mobility + Security E5.** Before, the Microsoft Purview Suite (formerly
  Microsoft 365 E5 Compliance, EUR 10.40 a month) was reported as a duplicate "included in"
  Microsoft 365 F5 Compliance (EUR 7.40 a month), F5 Security + Compliance and Security and
  Compliance for Firstline Workers, and as "fully covered by" Enterprise Mobility + Security
  (EMS E5). Each of those cards booked EUR 124.80 a year at High confidence. None of those licences
  includes the suite: Microsoft's own service-plan lists show the suite and F5 Compliance each carry
  plans the other lacks, and EMS E5 carries two of the suite's 23 plans (Defender for Cloud Apps and
  Azure Information Protection Premium P2). Now those cards no longer appear. The same mechanism reported the Purview Suite (FLW) as included
  in F5 Compliance (EUR 72.00 a year), the second known limit of v0.9.230. Nothing is claimed
  between the two now (the Purview Suite FLW is Microsoft 365 F5 Compliance renamed: the entry
  above). The Purview Suite FLW and the Purview Suite for Business beside EMS E5 no longer
  produce a card either. Also no
  longer booked, by design: F5 Compliance beside Security and Compliance for Firstline Workers
  (Microsoft's plan list for that add-on lacks four of F5 Compliance's plans), EUR 88.80 a year
  before. Unchanged and still reported: beside Microsoft 365 E5, which includes every plan of the
  suite, the Purview Suite (EUR 124.80), the Purview Suite for Business (EUR 72.00), F5 Compliance
  (EUR 88.80) and F5 Security + Compliance (EUR 144.00) are
  still reported as included; F5 Compliance beside F5 Security + Compliance, which carries all of F5
  Compliance's plans, still books EUR 88.80. Where one of the withdrawn cards had been netted off a
  later finding on the same account (the guest review, the forwarding-mailbox conversion, the
  legacy-protocol replacement and the room assessment), that finding now books its full figure; the
  account total does not rise. None of the 40 real audit runs holds any of the licences named here,
  or EMS E5, so no delivered assessment changes. Verified at release scale, the full suite passed
  10,589 tests across 73 files with zero failures and two skips; the previous version recorded
  10,543 across 72 files, so 46 tests are new. A seat sweep against the previous version on 217,360
  synthetic seats (twelve new licence stacks) differed on 5,974 seats, all on seven licence stacks.
  5,128 duplicate cards were withdrawn and 846 reworded (the Purview Suite for Business beside
  Microsoft 365 E5, same figure). 2,636 rows are lower, by EUR 290,025.60 in total; no row is
  higher, none is above the account's cost, and there are no errors. A second sweep on four stacks
  added after review (F5 Security + Compliance, and Security and Compliance for Firstline Workers,
  each beside the Purview Suite (FLW) and the Purview Suite for Business; 3,952 seats) withdrew
  3,408 duplicate cards of EUR 72.00 that no Microsoft page supports either, with 1,744 rows lower
  by EUR 125,568.00 in total and no row higher. Every other seat books the same money as before.
- **The Copilot reclaim now stands down beside a booked shared-mailbox removal, so the Copilot
  licence is booked once.** Before, on a shared mailbox that held a Microsoft 365 Copilot licence,
  had no mail and no workload activity, and already had its licence removal booked by the
  shared-mailbox assessment, the Copilot reclaim booked the Copilot annual cost a second time beside
  that removal. Where the removal was the whole account, the Savings Breakdown added up to more than
  the account's cost. Where the removal was the swap that keeps a Defender for Office 365 P1 add-on,
  the two figures were added together and capped at the account's cost, which wiped out the Defender
  remainder the swap had promised to leave. Now the removal books the licence once and the Copilot
  reclaim stands down, because a shared mailbox cannot use Copilot. The stand-down is savings-aware:
  where the shared-mailbox assessment keeps the licence and books nothing (a litigation hold, a
  mailbox over 50 GB, an active archive, or a mailbox size that was not measured), the Copilot
  reclaim still appears. The information cards are unchanged: Copilot active, Copilot watchlist,
  Copilot prerequisite missing, the Teams Premium overlap review, Security Copilot and Copilot
  Studio appear as before. On a synthetic seat with Business Premium and Copilot Business at
  EUR 458.52 a year, the removal books EUR 458.52 for the whole account, or EUR 437.76 beside
  Defender for Office 365 scope; before, the reclaim added EUR 229.32 beside it. No delivered
  assessment was affected: none of the 1,431 shared-mailbox rows across 49 real runs held a Copilot
  licence with no activity. Verified at release scale, the full suite passed 10,543 tests across 72
  files with zero failures and two skips; the previous version recorded 10,536, so 7 tests are new.
  A seat sweep against the previous version on 201,552 synthetic seats differed on 16 seats, all of
  them an idle shared mailbox holding Copilot Business, with or without Teams Premium beside it. On
  those seats the Copilot reclaim card is gone, and 8 rows are lower by exactly EUR 20.76 each, the
  Defender for Office 365 remainder the swap had promised to leave (EUR 166.08 in total). The other
  8 rows keep their figure and lose only the double count in their Savings Breakdown. No row is
  higher, none is above the account's cost, and there are no errors. Every other seat books the same
  money as before.
- **Six calling-plan licences are now recognised, and the country zone 1 pay-as-you-go plan is
  reported as unused on an account with zero PSTN calls.** Before, a Teams Phone holder beside one
  of them was told "no Microsoft Calling Plan detected", and none of them was ever reported as
  unused. The six are Microsoft Teams Calling Plan pay-as-you-go (country zone 1) and its US
  spelling, Microsoft Teams Domestic Calling Plan (240 min), Microsoft 365 Domestic Calling Plan
  (120 minutes) - US, TELSTRA Calling for O365 and the Skype for Business PSTN Usage Calling Plan.
  The country zone 1 pay-as-you-go fee (EUR 1.73 a month) is reported as unused on an account with
  zero PSTN calls in the call log, at EUR 20.76 a year with High confidence, exactly as the other
  priced calling plans are. Without the call log the card books nothing, at Review, as it already
  does for every calling plan. A pay-as-you-go calling plan grants a phone number and no calling
  minutes. On a Teams Phone account holding a pay-as-you-go plan without Communications Credits, the
  Teams Phone review now says so: the plan is named, the account has no outbound calling route on
  it, and the reader is asked whether Communications Credits are needed, or whether Direct Routing,
  Operator Connect or Teams Phone Mobile carries the calls. Beside Communications Credits or a plan
  with minutes, the pay-as-you-go plan counts as a calling plan, as before. This review books
  nothing. Communications Credits and the Skype for Business PSTN Usage Calling Plan are consumption
  billing: nothing is charged while idle, and neither is ever reported as unused. A calling plan
  with no list price on file (the 240-minute plan, the 120-minute US plan, the TELSTRA plan, the US
  pay-as-you-go plan and the two GCC plans) is now reported on an account with zero calls as a
  review item with no figure, naming the plan and that no list price is on file. Before, such a plan
  was not mentioned at all. The 240-minute and 120-minute domestic plans are not proposed as
  step-down targets from the 1,200-minute or international plan, because the call log counts calls,
  not minutes. On a room or equipment account, a calling plan among the six is treated as permitted
  beside Teams Rooms and is no longer counted as a saving. The note that a standalone Teams add-on
  needs a Teams-capable base now covers the pay-as-you-go plan as well. Verified at release scale:
  10,536 tests across 72 files (0 failed, 2 skipped). In the seat sweep of 203,840 synthetic seats
  against the previous release, 372 rows are higher by exactly EUR 20.76 each (the country zone 1
  pay-as-you-go fee reported as unused on an account with zero calls) and 64 room rows are lower by
  EUR 20.76 each (a calling plan on a room is no longer counted as a saving), every one on a seat
  holding one of the six plans, and no other seat in the sweep changed. No run to date holds any of
  the six plans, so existing assessments do not change.
- **Retired licences show the month they were withdrawn from sale.** On the heatmap's Licenses &
  Subscriptions tab, a licence Microsoft no longer sells carries a "Retired MM/YYYY" chip beside the
  Tenant subscription and Trial chips, with the footnote "Retired: a licence Microsoft stopped
  selling in the month shown.", shown only when the tenant holds such a licence. Three licences
  carry the month today: Teams Rooms Standard and Teams Rooms Premium (09/2022) and the legacy
  Dynamics 365 for Marketing user licence (09/2023). The SKU inventory CSV and the workbook's SKU
  Inventory sheet gain a last column, Retired, with the withdrawal date or blank. The executive
  summary row for accounts holding the legacy Marketing user licence, and its line in the text
  summary and the Word report, now name the month it was withdrawn from sale ("retired 09/2023")
  beside the existing renewal note. The dates live in the licence catalogue: a report from an older
  catalogue or inventory file shows no chip and reads exactly as before. No assessment, cost or
  saving changes. Gated on 10,510 tests across 71 files (0 failed, 2 skipped).
- **A whole-account removal that rests on sign-in evidence alone now includes the account's Dynamics
  365 app licences in its figure.** A removal card for an account that has never signed in, is
  dormant, is a dormant admin or is disabled now counts its priced Dynamics 365 app licences in its
  figure, because an account that shows no sign-in is not using any of them. On a disabled account
  those cards are the standard removal, the review card shown when Exchange Online data was not
  available and the inactive-mailbox conversion offered on a litigation hold. Each card says so in
  one sentence: "The account also holds N Dynamics 365 licence(s) (EUR X/yr), included in this
  figure because the account shows no sign-in on record." The last clause reads "because the account
  shows no recent interactive sign-in" on dormant cards and "because the account is disabled" on
  disabled ones. Every other assessment keeps the earlier rule. Cards that rest on activity evidence
  (no Microsoft 365 workload activity, a forwarding mailbox or a legacy-protocol service account),
  and the automation account, shared-mailbox conversion, stale sign-in, admin review and guest
  review cards, still count the Dynamics licence in the spend, leave it out of their figures and say
  so. A card whose figure the audit withholds because telephony use could not be measured (a Teams
  Phone or calling-plan licence while the call record could not be collected) keeps the earlier
  sentence and claims nothing. When another assessment on the same account has already booked the
  licence this way, a card that leaves it out (the guest review first of all) now says it is already
  included in the whole-account removal the other assessment books, and is not counted again,
  instead of "not in this figure". The account's Estimated Annual Savings (EUR) rises by the
  licences' yearly price, and the ceiling on its booked savings rises by exactly that amount and no
  more. A new per-user column, Unassessed Licence Claimed (EUR), shows what a sign-in-based removal
  booked on the account (blank or 0 elsewhere). The executive summary's Spend group gains a row,
  "Dynamics 365 app licences booked for removal: M account(s)", with the amount, and the Dynamics
  row's label adds ", of which EUR Y/yr on M disabled, dormant or never-signed-in account(s) is
  booked for removal". The text summary's SPEND COUNTED, NOT ASSESSED block carries the same line
  and a note, the Word report's "Spend Counted, Not Assessed" section names the booked amount as the
  one exception to "not savings", and the heatmap's spend tooltip says how much of the Dynamics
  amount is booked for removal. Total Annual M365 Spend does not move, because the licence was
  already counted there. The amount reaches Estimated Optimization Potential through the account's
  own row, so the reconciliation (Tier 1 + Tier 2 + Other savings + Unassigned pool + Tenant
  right-sizing) still adds up exactly. A later assessment that stands down beside a booked
  whole-account removal treats the Dynamics licence as claimed too, so nothing books it twice. A
  removal that waits on a litigation hold keeps its figure at Review, as before, with the Dynamics
  licence inside it. Measured against the previous version over 199,920 synthetic seats: 592 rows
  higher, each by exactly EUR 1,092.00 (Sales Enterprise), none lower, none above the account's cost
  plus the claimed amount, no errors, and four compliance cost figures on a guest holding only a
  Dynamics licence fell to 0, because the removal booked there already stands that cost down. Gated
  on 10,485 tests across 71 files (0 failed, 2 skipped).

- **Dynamics 365 app licences and tenant-level subscriptions are now priced and counted in the
  spend, and never assessed.** They were shown as "unknown price" or left out of every total. No
  assessment books them, calls them paid or counts them in a saving, because the audit collects no
  usage for them and cannot judge them. It now shows what they cost. Dynamics 365 app licences
  assigned to users -- Business Central Essentials (EUR 69.30), Business Central Team Members
  (EUR 6.90) and Sales Enterprise (EUR 91.00), all per user per month, and the legacy Marketing user
  licence (EUR 0.00) -- are kept out of the account's Annual License Cost, the figure every
  assessment books against, and shown in a new per-user column, Unassessed Licence Cost (EUR), whose
  total joins Total Annual M365 Spend. A duplicate-licence finding beside one of them is now
  confident rather than hedged, at the same amount, because the licence's price is known.
  Tenant-level subscriptions, bought for the tenant and not assigned to a person, are priced at list
  price x 12 x the units bought: extra file storage (EUR 0.18 per GB, was EUR 0.16), Dataverse file
  capacity (EUR 1.73 per GB) and database capacity (EUR 34.70 per GB), both previously read as free,
  and the Customer Insights plan (EUR 1,473.00) and attach (EUR 866.50) per tenant. They are counted
  in the spend, never placed in the unassigned-licence pool and never added to any person's cost.
  Three subscriptions that already had a price -- the Copilot Studio tenant licence, the Power
  Automate per-process plan and a Windows 365 shared-use Cloud PC pool -- were counted in no total
  before and are now in the spend too. The executive summary gains a Spend group outside the savings
  reconciliation: a row per priced tenant-level subscription and their total, a row for the Dynamics
  365 app licences with the number of accounts holding them, and a count-only row for a tenant-level
  subscription with no list price. The savings headline and its subtotals (Tier 1 + Tier 2 + Other
  savings + Unassigned pool + Tenant right-sizing) are unchanged and still add up exactly; the
  headline's percentage of spend now has the whole bill underneath it, so it reads lower on a tenant
  that holds these licences. The text summary carries the same figures in a block headed "SPEND
  COUNTED, NOT ASSESSED", the Word report renders it, the heatmap's spend KPI includes the amounts
  and names them in its tooltip (when a run's executive summary is missing, the dashboard's fallback sums the
  per-user columns and cannot see the tenant-level amounts), and the licence inventory shows each tenant-level
  subscription's
  annual cost instead of an "unknown price" line. Accounts holding the legacy Dynamics 365 Marketing
  user licence, which Microsoft stopped renewing in September 2025, are counted on a tenant row of
  their own as a renewal question, never as a saving. On an account that holds a Dynamics 365 app
  licence, every assessment that adds up its licences leaves those licences out of its figure and
  says so in one sentence: "The account also holds N Dynamics 365 licence(s) (EUR X/yr) that this
  audit counts in spend and does not assess, so they are not in this figure." An account whose only
  licence is a Dynamics 365 licence is no longer described as holding free licences only or as
  carrying no financial impact. On an account with no Microsoft 365 cost of its own, the sentence
  ends "so no figure is quoted for it" (or "for them"), since its card carries no figure to be out
  of. Thirteen assessments changed their wording this way; their money did not move, except where a
  licence of unknown price had been read as possibly granting a mailbox (see below). The heatmap's
  Licenses & Subscriptions tab names a tenant subscription: its row carries a "Tenant subscription"
  mark, shows the units bought instead of assigned seats, with no availability or utilisation, and
  gives its annual cost on those units. The "paid seats in use" headline above the table no longer
  counts those units as seats, and the Unassigned Licenses tile's detail and guide say such
  subscriptions are never listed there and are counted in the spend. Two assessment outcomes move by
  design. A disabled shared mailbox holding a Dynamics 365 licence is now a confident finding rather
  than a hedged one, because the licence's price is known. A guest holding a Dynamics 365 licence
  beside an Enterprise Mobility + Security or Teams Rooms Pro licence (neither grants a mailbox) is
  now assessed as the same guest without the Dynamics licence: the earlier hedged figure read the
  unpriced licence as one that might grant the mailbox. Measured against the previous version across
  199,920 synthetic seats before release: 528 rows lower by exactly EUR 1.92 each (the storage price
  leaving a seat's cost), 438 rows higher (guests holding a Dynamics 365 licence beside a licence
  that grants no mailbox, each now equal to the same guest without it), none above the account's
  cost, and no errors. Every other seat holding a Dynamics 365 or tenant-level licence books the
  same money as before. Gated on 10,346 tests across 71 files (0 failed, 2 skipped).

- **The executive summary's headline now includes the Teams Rooms saving.** Estimated Optimization
  Potential counts the rooms on a paid Teams Rooms Pro licence that could use the free Teams Rooms
  Basic licence (free for up to 25 certified devices per tenant). Before, that saving sat on its
  own tenant row and in no total. The headline is now user rows, unassigned licences and Teams
  Rooms, and the subtotals, including a new "tenant right-sizing" total, add up to it exactly.
  Every deliverable that shows or rebuilds the headline agrees to the cent: the executive summary
  (CSV and text), the heatmap, the remediation plan and proposal, the Word report and the
  workbook's executive sheet. The new Phase 2 remediation action lists licences, not people, so no
  user count moves. A room's saving is the average price of the priced Pro rooms only. A room on a
  retired Teams Rooms Standard or Premium licence (both withdrawn from sale on 2022-09-01) with no
  list price is counted among the rooms that can move to Basic but never in the amount, and the
  summary says so on its row. A tenant whose Pro rooms are all unpriced sees the room count and no
  amount. Teams Rooms Basic devices "without Audio Conferencing" count against the same 25 free
  Basic slots. No per-user assessment changed, so no account's row moves, and no room assessment
  books a room's own Teams Rooms Pro cost, so nothing is counted twice. Of the 37 runs to date, 21
  hold a Teams Rooms Pro licence and would show the new headline term; none holds a retired
  Standard or Premium room licence. No synthetic seat sweep applies, since the change touches
  tenant-level totals rather than per-user cards.
  Gated on 10,030 tests across 69 files (0 failed, 2 skipped).

- **Licences with no list price on file now carry one, and more licences read as free.** 23 licences
  now carry the approved retail price (EUR excluding VAT, annual commitment, annual payment), among
  them Microsoft 365 E7 (91.92) and Agent 365 (13.00). Each priced licence adds its cost to the
  account's annual figure and is counted by every removal and right-size assessment. Ten licences
  now read as free with an explicit 0.00 row: Business Apps, Microsoft 365 E3 Extra Features, the E5
  suite components, Microsoft 365 Lighthouse, the Copilot Studio user licence, the two
  Sustainability user licences, Rights Management Service Basic, Microsoft Business Center and Teams
  Rooms Basic without Audio Conferencing. A free licence beside an identity licence no longer stops
  the account reading as identity-only. The Entra Suite Step-Up for Entra ID P2 (7.80, replacing a
  0.00 placeholder) counts as a paid identity licence, and the Entra ID P2 downgrade keeps the P2 it
  requires. Teams Premium (8.70 for the current part number and its departmental spelling) has one
  claimant per seat whichever part number it carries: the shelfware assessment claims an idle seat
  first, and the Copilot overlap assessment stands down on it and also beside a booked
  shared-mailbox removal (before this change the overlap assessment booked the licence a second
  time, EUR 104.40 on top of that removal). The executive summary's Teams Rooms row counts Teams
  Rooms Pro without Audio Conferencing at 34.70 and Basic rooms without it against the 25 free Basic
  slots. Ten product names from Microsoft's licensing list join the catalogue, and the introductory
  Teams Premium part number is named "Microsoft Teams Premium Introductory Pricing". Tenant
  subscriptions are not priced per user, so the three Customer Insights offers stay unpriced: a
  per-tenant figure would book the whole subscription on one holder's removal card. Known limits:
  Microsoft 365 E7 is priced but not modelled, so an E7-only account can still receive
  conditional-access and Intune compliance findings that E7 covers (no run to date holds one); the
  departmental Power BI and Project spellings are priced but not read by the Power BI and Project
  assessments; and a Power BI author whose other licences are all free now receives the
  unlicensed-consumer compliance finding, correctly, since none of those licences carries Power BI
  Pro. Measured across 193,060 synthetic seats before release, against the code before this change:
  10,572 seats differ; the annual cost rises on 9,800 seats (EUR 2,376,931.20 in total); 6,708 rows
  book more (EUR 1,356,156.48 in total) and 392 rows book less (EUR 12,841.92, the P2 downgrade
  beside the Step-Up); 4,032 cards are added, 2,746 withdrawn and 7,592 reworded or re-figured. Of
  the 37 runs to date, 20 hold at least one newly priced licence and 17 hold a newly free one
  (Rights Management Service Basic in 17). Gated on 9,961 tests across 69 files (0 failed, 2
  skipped).

- **Four more places now read an unpriced trial or free licence as free.** A trial beside an
  identity licence no longer stops the account reading as identity-only. The no-activity assessment
  no longer puts that licence forward on the account, while the never-signed-in and dormant-account
  assessments still put it forward on the sign-in basis and say the account holds only
  identity-class paid licences, naming only the identity licence. The usage observations on a PIM
  holder stand down in the same way. An account holding only a trial gets no no-activity card. The
  never-signed-in and dormant shared-mailbox conversion cards no longer count a trial among the
  "licences with no price on record". A Teams Phone resource account beside a trial still reads
  as a resource account. Unchanged by design: the unattended-licence review's list of free add-ons
  (an explicit list plus a 0.00 price row), and the Power BI entitlement read, which answers
  "unknown" rather than "no" for an unpriced trial. The Entra ID P2 downgrade now stands down
  beside a duplicate-licence reclaim that already claims the same P2 (Entra Suite beside a standalone
  P2 booked EUR 142.44 on a EUR 109.68 licence). None of the 37 runs to date holds a trial without a
  0.00 price row, nor Entra Suite beside a standalone P2, so no real account changes today.
  Measured across 179,340 synthetic seats before release, against the code before this change: 12 rows book more (EUR 1,008.48 in total -- the P2
  downgrade or the duplicate reclaim that the no-activity card used to stand down, the figures the
  code already books beside a licence with a 0.00 price row) and 780 rows book less (EUR 25,552.80,
  the Entra Suite double claim); 852 cards are withdrawn, 20 added and 76 reworded. Gated on 9,924
  tests across 68 files (0 failed, 2 skipped).

- **A confirmed litigation hold no longer stands down the later assessments that leave the
  mailbox plan alone, and informational cards stand down beside a booked removal or replacement of
  the whole licence.** The dormant-account, never-signed-in and forwarding-mailbox assessments on
  such a mailbox still put the whole licence forward for removal at Review, since the removal waits
  on the hold. Before this change every later assessment on the same account stood down; now one
  whose change leaves the mailbox plan and archive untouched stays visible beside it: a duplicate
  licence, an idle add-on, a Teams, phone, Copilot, Cloud PC, Power BI, Visio, Windows, Entra or
  Defender licence, a suite consolidation, or a redundant archive add-on beside Exchange Online
  Plan 2. Assessments that change the mailbox plan (E3 to E1, Business Premium to Standard, Kiosk,
  standalone Exchange, F3 to F1, or an F-series stack folded into E3 or Business Premium) still stand
  down, and an unverified hold, with no Exchange data
  for the account, changes nothing. The row totals do not move, but the per-user Savings Breakdown
  can now list more than the licence cost on such an account; for example, a redundant archive
  add-on beside Exchange Online Plan 2 books EUR 31.20 beside the held removal. Beside an
  assessment that already puts the whole licence forward for removal or replacement (a guest
  review, a legacy-protocol replacement, a Mail Contact conversion, a shared-mailbox removal, a
  premium-suite downgrade, or a dormant-account, never-signed-in or no-activity removal), these
  informational cards no longer render: compliance coverage review, mailbox and archive storage
  warnings, Intune shelfware, OneDrive Kiosk risk, SharePoint underutilization, stale app
  activation, never activated, unattended licence review, standalone Apps review, usage
  observations and Purview underutilization. The Intune shelfware card also no longer renders
  beside a dormant or never-signed-in removal. The Windows licence review keeps one caveat beside
  such a route: a VDA-channel or Windows Enterprise E5 licence with no Windows activation may serve
  an on-premises virtual desktop that no report shows, so the card says the route would remove that
  licence and asks the reader to verify before acting; it states no figure. The Defender Suite
  consolidation no longer renders beside a booked move of an inactive account to Office 365 E1,
  because the suite needs the Microsoft 365 E3 base that move replaces; it still renders beside the
  Cloud PC right-size, which keeps an E3 base, and beside a right-size that is blocked. Known and
  not changed: on a held mailbox a no-activity removal still makes its later cards stand down, and
  the Intune enrollment-gap compliance cost still books beside a booked route. Measured across
  173,460 synthetic seats before release, against the code before this change: no row books more or
  less; 42,464 cards are withdrawn, 3,528 are added and 418 are reworded; 2,174 seats show a
  per-user Savings Breakdown above the licence cost, all on held mailboxes, while the row total is
  unchanged. On the held-mailbox cases measured, 2,466 later cards are newly booked and 224 are
  shown at zero. Gated on 9,843 tests across 67 files (0 failed, 2 skipped).

- **Cards name licences with no list price, and a zero or missing activity count is no longer read
  as low.** Text only: no figure, tier or confidence changes. The Never Signed In card names
  licences with no list price where it said "No financial impact", and counts no saving for them;
  licences recognised as free keep the sentence. Three more disabled-account cards now name such
  licences too, as two did already: the litigation-hold, unverified Exchange Online and
  Defender-scoped shared-mailbox cards. On the forward-only mailbox, Visio Plan 1, low Exchange, low
  Teams and Exchange Plan 2 cards, a zero count no longer reads as low: they say nothing was sent,
  received, viewed or recorded in the report period when the account's row reads 0. The forward-only
  and Visio Plan 1 cards say the report holds no row when it has none; positive counts keep their
  words. Known and not changed: the forward-only mailbox card still books its saving when the email
  activity report has no row for the mailbox (filed for an owner decision). Measured across 168,504
  synthetic seats before release: 5,032 seats change wording, no figure moves. Gated on 9,469 tests
  across 65 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **The Power BI Pro reclaim stands down beside a booked guest review.** On a licensed guest with a
  Power BI activity log, the Power BI Pro reclaim (the checks that put a standalone Power BI Pro
  forward because its holder only views content, or shows no activity) was put forward beside a
  guest review that already books handing back the whole licence stack, the Power BI Pro included.
  Example: a guest with a mailbox on Microsoft 365 E3 + Power BI Pro read 579.24 + 145.20 on a
  621.24 stack; the row came to 621.24 where the guest review's own figure is 579.24, and it now
  reads 579.24. The reclaim stands down only where the guest review books a saving; beside one that
  books nothing, it stays. Measured across 162,840 synthetic seats before release: 12 seats change,
  8 book less (-336.00), none book more. Gated on 9,198 tests across 62 files (0 failed, 2 skipped
  -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot
  grant) on PowerShell 7.6.4.

- **A licence with no price is no longer read as free.** On a licence with no price above zero, free
  means an explicit 0.00 price row, a trial or free marker in the part number (`_TRIAL` or `vTrial`,
  or a closing `_VIRAL` or `_FREE`), or Microsoft's product name saying Trial, Free or Viral (for
  example Microsoft Teams Trial, Business Apps (free)). Any other licence with no price is read as
  paid at an unknown price. Where the disabled-account card read "free SKU only" for an account
  holding a paid licence with no list price (a Dynamics 365 app, for example), it now names that
  licence and books nothing for it. The guest review's free card likewise names such a licence
  instead of calling the assignment free. Owner ruling: an unpriced trial counts as free in what a
  card claims and cannot keep a paid licence in a figure. Measured effect: guests with a mailbox
  holding, for example, Windows 10/11 Enterprise E3 or Microsoft 365 Apps for enterprise beside
  an unpriced trial are now put forward for removal at the licences' full cost, as already
  happened beside a licence with an explicit 0.00 row. The duplicate-licence finding puts a
  duplicate forward for review, at the same figure, beside a named licence the catalogue holds no
  data for (no price, contents or capability row), but not beside a trial or free licence (as
  defined above). On a disabled shared mailbox with an archive, where nothing it holds is read as
  licensing the archive, its archive card now names a licence the catalogue holds no data for (a
  trial included) and says, at Review, that whether removing it would disable the archive could
  not be confirmed. Known limits: some free licences carry no marker (for example Rights
  Management Service Basic Content Protection) and read as paid until they get a 0.00 price row;
  a few other checks still read an unpriced trial as paid; and the never-signed-in card still
  says "No financial impact" where no licence on the account has a list price (follow-ups). In the
  catalogue refresh tool's report tables, a licence name or part number is now shown as its own
  text: `&`, `<` and `>` are encoded and every other ASCII punctuation character gets a backslash
  (checked in PowerShell's Markdown renderer over a fixed list of names built to inject markup); the
  two file names on its summary line are code spans a backtick cannot close early. The audit's
  catalogue-staleness warning names both of the tool's steps. Measured across 159,300 synthetic
  seats before release: 2,968 seats change, 408 book more (+21,187.20, the guests described above),
  none books less, and no account's primary category changes. Gated on 9,173 tests across 62 files
  (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link
  probe this host cannot grant) on PowerShell 7.6.4.

- **Microsoft's current Teams Premium licence is recognised.** Microsoft now sells Teams Premium
  under the part number `M365_TEAMS_PREMIUM`; the older `Microsoft_Teams_Premium` is its
  introductory-pricing offer. The assessment knew only the older spellings, so an account on the
  current Teams Premium was not read as holding it. It now is: the Teams-unbundling and
  Exchange-only findings say the add-on needs a licence that includes Teams (the Teams-unbundling
  finding moves to Review at the same figure), the Copilot assessment puts the overlap with
  Copilot's Teams Intelligent Recap forward for review without a figure, because the licence has no
  price in the price list yet, and the licence right-sizing view of the remediation proposal keeps
  such an account on a licence with Teams, so that view's opportunity no longer counts the step to a
  no-Teams licence for it. How much that removes depends on the licence and how the account uses
  it: EUR 38.88 a year on a Microsoft 365 E3 seat that uses the desktop apps, between EUR 11.64 and
  EUR 93.48 a year on the licences measured; the seat sweep does not run that view. Until the
  licence gets its catalogue name, which lands with its price, the findings show its part number.
  A new tool, `tools/Update-SkuFriendlyNames.ps1`, adds the part numbers Microsoft's licensing list
  carries and the catalogue lacks. It never renames or removes a name -- Microsoft's downloadable
  list can lag its own Learn page, so a name that differs is only reported -- and it warns about
  every addition without a price row, because a licence without one adds nothing to the cost or
  the savings the audit reports. Measured across 148,072 synthetic seats before release: 912 seats change, none books
  more or less, and no account's primary finding moves. Gated on 9,059 tests across 62 files
  (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link
  probe this host cannot grant) on PowerShell 7.6.4.

- **The Power BI Premium Per User, Visio and Defender add-on findings no longer count licences another assessment
  already removes or replaces.** On a licensed guest, the guest review puts the licences forward for
  replacement by what the account still needs. The Power BI Premium Per User findings -- the
  redundant Power BI Pro beside it, the cheaper Premium Per User add-on and the Premium Per User
  activity-log review -- and the Visio Plan 1 reclaim booked a further change to licences the guest
  review already replaces, so the account came to its licence cost instead of the guest review's
  route: 42.00 higher where the replacement keeps an Exchange Online (Plan 1) mailbox, up to 139.68
  where it also keeps Entra ID P1 and Defender for Office 365 P1. The Defender add-on consolidation
  stayed beside a dormant-account, never-signed-in or no-activity removal of the whole licence: the
  account's total was right, but the Savings Breakdown added the two past the licence cost and the
  two findings advised incompatible changes. The same check found the three findings beside a
  shared mailbox's licence removal, the Visio reclaim beside a conversion to a shared mailbox, and
  the Defender consolidation counting add-ons that the premium-suite assessment of a retained shared
  mailbox already counts. Each finding now stands down beside these when they book a saving, and
  stays where they book nothing; the Defender consolidation stays beside the no-activity finding's
  cheaper-plan suggestion, which keeps the add-ons and leaves them out of its own figure. Measured
  across 141,912 synthetic seats before release: 196 seats change, 144 book less (-9,218.88) and
  none book more, and the Savings Breakdown adds up past the licence on 168 fewer accounts. Gated on
  8,890 tests across 60 files (0 failed, 2 skipped -- the opt-in Word refresh path
  (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A standalone Power BI Pro beside a Microsoft 365 E5 whose own Power BI Pro is switched off is no
  longer put forward for removal as a confirmed duplicate.** Microsoft 365 E5 and Office 365 E5
  include Power BI Pro as a service plan, which an administrator can switch off for an account. The
  assessment did not recognise that plan, so a suite's switched-off Power BI Pro read as switched on:
  beside a standalone Power BI Pro, the duplicate check put the standalone forward at High as
  included in the suite, though it was the account's only working Power BI Pro. It now reads the
  plan, with the archive's rule: Power BI Pro counts as off only where no other licence the account
  holds still provides it. The standalone is put forward for review at the same figure, and the card
  names the suite's switched-off Power BI Pro plan and says to switch it back on before removing the
  standalone; switched off on both licences, the standalone is put forward for review as likely
  redundant. A suite whose Power BI Pro is switched off no longer counts as giving the account Power
  BI Pro: beside Power BI Premium Per User, the swap to the cheaper Premium Per User add-on, which
  relies on the suite's Power BI Pro, is no longer offered, and the Premium Per User activity cards
  no longer say the account already holds a Power BI Pro license -- they name one as the option, and
  count the whole idle licence or the step down that the withdrawn swap had partly claimed. Measured
  across 146,288 synthetic seats before release: 48 seats change, 12 book less (-1,353.60) and none
  book more. The rest change confidence or wording only, or move money between the two Power BI
  cards at the same total; on 16 of them, beside Microsoft 365 E5 with Calling Minutes, the duplicate
  card now names a standalone Entra ID P2 as included in the suite that stays. Gated on 8,865 tests
  across 60 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **The Exchange Kiosk downgrade names the mail client the usage report observed, instead of saying
  every such mailbox is used through Outlook on the web.** The Kiosk downgrade puts forward Exchange
  Online Kiosk for a standalone Exchange Online (Plan 1) mailbox under 2 GB that the email app usage
  report shows with no Outlook desktop or mobile client and no IMAP. Its card said the mailbox "uses
  OWA only ... web-only access" on every such seat: on a mailbox read only through POP3, where the
  legacy-protocol finding on the same account says Outlook on the web was not used, and on a mailbox
  the report observed no client for at all. The card now names the clients the report observed.
  Outlook on the web alone keeps the existing sentence; POP3 or SMTP is named as such, and POP3 adds
  that Exchange Kiosk supports POP, though not IMAP; with no client observed, the card states the
  mailbox size and email volume and that no Outlook desktop client was observed. Where the email app
  usage report was not collected, the existing hedge stays. No figure moves. Measured across 136,080
  synthetic seats before release: 3,336 seats change, all wording on the Kiosk card, and none book
  more or less. Gated on 8,749 tests across 58 files (0 failed, 2 skipped -- the opt-in Word refresh
  path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A forward-only mailbox's Mail Contact conversion is counted once beside the other findings on the
  account.** When a mailbox forwards all its mail to an external address, the forwarding finding puts
  it forward for conversion to a free Mail Contact, which frees the whole licence. It booked that whole
  figure beside every other finding on the account, so a Frontline, Kiosk, Office 365 E1 or Business
  Standard downgrade, an arbitrage or a consolidation, a duplicate or idle add-on reclaim and the
  conversion all counted the same licence: the account's total was capped at its licence cost, but the
  Savings Breakdown added the findings up past it, and two findings advised incompatible changes. The
  Kiosk step beside the forwarding finding was the first known limit of v0.9.230. The forwarding
  finding now counts only the part of the licence the earlier findings leave, and says so ("The two
  routes add up: ..."), as it already did beside the legacy-protocol replacement; where they already
  count the whole licence -- a dormancy removal, for one -- it books nothing and becomes a review. The
  findings that would book a further change to the same licences stand down beside a booked
  conversion: the Kiosk, E3 -> E1, E1 -> Business Basic, Business Premium -> Business Standard,
  Business Standard -> Business Basic, F3 -> F1, Entra ID P2 -> P1 and Apps for enterprise -> Apps for
  business downgrades, the E5 voice-edition swap, the bundle, Business Premium, Defender, Entra and
  Intune Suite and Exchange-plus-apps consolidations, the Cloud PC, Power BI, Visio, archive, Windows,
  Intune device and Audio Conferencing reclaims, the standalone Exchange reclaim, the standalone-apps
  review and the never-activated right-size suggestion. Beside an internal forward, or activity beyond
  the forward, the conversion books nothing and those findings stay live. No account's total moves.
  Measured across 141,912 synthetic seats before release: 5,788 seats change, none book more or less,
  and the Savings Breakdown adds up past the licence on none of the accounts whose conversion books
  (5,182 before). Gated on 8,831 tests across 58 files (0 failed, 2 skipped -- the opt-in Word refresh
  path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **The archive-storage warning says when its 50 GB reference applies, and a held archiving add-on
  whose archive plan is on is no longer offered for purchase.** The archive-storage warning reads a
  measured archive against the archive capacity of the licences an account would keep. Where another
  assessment puts forward the licence that expands the archive (for example the archiving add-on
  beside Exchange Online (Plan 1), or Exchange Online (Plan 2) that the right-sizing card replaces),
  it said the 50 GB reference applied "for the current assignment", although the licences assigned
  today still give the expanded archive. It now says the 50 GB reference applies once the licence
  changes other assessments propose are made, and that today's licences give the expanded archive
  (100 GB initial allocation). Where a kept add-on has its own archive plan switched off, the
  duplicate and Kiosk cards advise switching it back on, which keeps the expanded archive, so the
  warning says the 50 GB reference applies only as long as that plan stays off. Every other seat
  keeps the existing wording. On a disabled shared mailbox whose archive is licensed by a held
  Exchange Online Archiving add-on, the cheaper option read "Exchange Online Plan 1 + Archiving
  add-on", as if the add-on were to be bought. It now names Exchange Online (Plan 1) beside the
  add-on already held, at the same figure. An add-on whose own archive plan is switched off, and F5
  Compliance and its frontline siblings, keep the existing wording. The room assessment's code now
  cites the Microsoft Purview and Microsoft Defender entries of Microsoft's Product Terms for the
  Microsoft 365 F1/F3 prerequisite; the combined entry it cited no longer resolves. Both cards book
  nothing. Measured across 132,840 synthetic seats before release: 168 seats change, all wording on
  the archive-storage card (4) and the shared-mailbox archive card (164), and none book more or
  less. Gated on 8,713 tests across 56 files (0 failed, 1 skipped) in the Pester workflow on
  Windows; on PowerShell 7.6.4 under Linux, where one file cannot load and host-only tests fail on
  master too, 8,620 tests ran with no new failure.

- **On a licensed guest, the guest review no longer has its saving counted a second time by the
  legacy-protocol replacement or by two consolidations.** The guest review proposes replacing the
  guest's licences with what its account still needs -- for a mailbox, an Exchange Online plan. On
  a guest using POP3, IMAP or SMTP the legacy-protocol finding proposed the same move, so both booked
  it: the third known limit of v0.9.230. The legacy-protocol finding now books nothing beside a
  booked guest review. It stays on the account as a review of the protocol use, shows its own figure
  for comparison only, and says the guest review already puts the licences forward. Where the guest
  review prices the replacement more cautiously -- Exchange Online (Plan 2) beside a held archiving
  add-on, where the legacy-protocol finding prices Plan 1 -- the account keeps the guest review's
  figure, as the other findings that stand down beside it do. A guest whose mailbox forwards all its
  mail to an external address still comes to its whole licence cost once: the forwarding finding
  books the part the guest review leaves. The Business Premium and Business Standard consolidations
  and the Defender add-on consolidation stood down beside the legacy-protocol replacement but not
  beside the guest review, so on any licensed guest they booked a change to licences the guest review
  already replaces; they now stand down beside it too, and the security-gap finding on a Business
  licence says its options apply only if the licence is kept. Measured across 136,080 synthetic
  seats before release: 4,826 seats change, 1,424 book less (-78,090.72) and none book more; every
  move is on a licensed guest. Gated on 8,733 tests across 57 files (0 failed, 2 skipped -- the
  opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant)
  on PowerShell 7.6.4.

- **Verified at release scale.** The full suite passed 14,079 tests with zero failures and two
  skips, both environment-dependent. The sweep over 318,320 synthetic seats against v0.9.230 passed
  with zero scenario errors on either side and no row booking more than its licence cost: 23,580
  accounts book more (3,525,108.48 EUR in total), 28,442 book less (3,828,850.80 EUR), and
  compliance cost rises by 546.24 EUR. The three known limits of v0.9.230 are closed: the Kiosk
  downgrade beside the forwarding finding (the forward-only Mail Contact entry above), the Purview
  Suite (FLW) read as included in F5 Compliance (the frontline compliance add-on entry), and the
  guest review's saving counted twice beside the legacy-protocol replacement (the legacy-protocol
  guest entry). The three known limits of the entry on licences with no price were closed later in
  this release (the cards that name unpriced licences, the trial readers and the new 0.00 price
  rows). Limits still open are named in their own entries, such as Microsoft 365 E7, priced but not
  modelled.

### v0.9.230 -- Switched-off plans are read per licence, archiving is credited to the licences that provide it, and later findings stand down beside the legacy-protocol replacement

- **Three archive cards now say exactly what they compare, and a room keeps the Microsoft 365 F1 its
  compliance add-on requires as a prerequisite.** On a disabled shared mailbox with an archive, the
  cheaper archive option is compared against the mailbox licence it replaces as well as the add-on
  that licenses the archive, counting only a mailbox licence whose own Exchange plan is on. On F3
  beside F5 Compliance it costs 10.39 a month less, not 1.30, and beside F3 and the archiving add-on
  the option is now named. That card books nothing. On Exchange Online (Plan 1), the archive-storage
  warning names a kept F5 Compliance whose own archive plan is switched off beside a live archiving
  add-on that the duplicate check puts forward: it is not counted toward the expanded archive. The
  duplicate and Kiosk cards already said so on that seat. A room that keeps a frontline compliance
  add-on (F5 Compliance, F5 Security + Compliance or Security and Compliance for Firstline Workers)
  with the Exchange Online Plan 1 or Kiosk plan it sits on also keeps a held Microsoft 365 F1, which
  Microsoft's Product Terms list (with F3) as the add-on's prerequisite, instead of booking it, and
  the card names it. An F3 already stays as that Kiosk plan, and Office 365 F3 is not read as the
  base. The release notes below are corrected where they overstated: the 50 GB archive reference,
  the archive facts the guest review reads, and when the Kiosk card's switch-back note appears. The
  Purview Suite (FLW) is still put forward as included in F5 Compliance on the catalogue rows alone,
  a known limit: Microsoft's service plan list has no Purview Suite row, and its Purview service
  description lists the Purview Suite (FLW) among the licences that give the archive, so on the
  archive the two read as equivalent and keeping F5 Compliance books the smaller figure. The seat
  sweep gained one licence stack (Teams Rooms Pro beside F3 and F5 Compliance). Measured across
  132,840 synthetic seats before release: 176 seats change, all wording on the shared-mailbox
  archive and archive-storage cards, and none book more or less. No grid seat holds Microsoft 365 F1
  beside a standalone Plan 1 or Kiosk and a frontline add-on, so the F1 rule moves no measured
  figure; on such a room it books the F1 less (32.76 a year for Microsoft 365 F1). Gated on 8,707
  tests across 56 files (0 failed, 1 skipped) in the Pester workflow on Windows; on PowerShell 7.6.4
  under Linux, where one file cannot load and host-only tests fail on master too, 8,614 tests ran
  with no new failure.

- **A room whose litigation hold or auto-expanding archive is licensed by an archiving add-on keeps
  the add-on and the Exchange Online plan it sits on.** The room assessment decides which held
  licence a hold or an auto-expanding archive depends on. It never counted the Exchange Online
  Archiving add-on, which has no catalogue row, so a room holding it beside Exchange Online
  (Plan 1), Exchange Online Kiosk or Office 365 E1 read as holding nothing that licenses the
  archive: with an auto-expanding archive and sign-in blocked, the card booked the add-on and the
  plan for removal (EUR 73.20 a year beside Plan 1, EUR 51.96 beside Kiosk, EUR 135.60 with E1). It
  did count Microsoft 365 F5 Compliance, F5 Security + Compliance and Security and Compliance for
  Firstline Workers on their own, with no mailbox plan for their archive to attach to, so beside
  Microsoft 365 F3 it kept the add-on and booked the F3 (EUR 109.08). Microsoft sells the archiving
  add-on for Exchange Online Plan 1 and Kiosk and the suites that carry them, and it adds litigation
  hold and auto-expanding archiving to that plan (Microsoft Learn, Exchange Online Archiving service
  description). Each of these add-ons now licenses the hold or the archive only beside a live
  Exchange Online Plan 1 or Kiosk plan, standalone or inside a suite such as E1 or F3: it is kept
  with that plan, the plan is kept with it where it too was a removal candidate (a plan already
  staying on the account is used first), and the card names the plan the add-on sits on. Switched
  off, the add-on is kept exactly where it is kept switched on, and the card says to switch it back
  on. Where the plan underneath is switched off, the pair is kept as if it were on, and the card
  says the plan is switched off and that switching it back on is what licenses the hold or archive.
  Each licence is read with its own switched-off plans, as the duplicate check reads them, so a live
  Plan 1 is never named as switched off because an E1 beside it has its Exchange plan off, and
  Business Premium with its own archive off beside a live archiving add-on is now told to switch it
  back on. A licence that carries the archive only through its Exchange Online (Plan 2) plan --
  Office 365 E3, Microsoft 365 E3/E5 -- with that plan switched off is kept the same way and named
  by that plan, as the inactive-mailbox card names it; where another held licence supplies the hold
  live, that licence is the one kept. An add-on with no such plan beside it -- alone, or beside
  Microsoft 365 F1, which gives no mailbox -- licenses nothing on its own and is booked like the
  archiving add-on alone; this reverses the earlier rule that a room on hold keeps F5 Compliance on
  its own. Beside a licence that includes the archive itself the duplicate card still books the
  add-on, and Teams Rooms licences carry no Exchange plan, so the add-on beside one is unchanged.
  One shared helper (`Get-SkuTokenSupply`) answers the question, and the room assessment is its only
  caller. The seat sweep grid gains four room shapes (an auto-expanding archive with sign-in
  blocked, with the add-on's archive or the plan underneath switched off, and a hold with that plan
  switched off), one trait and two licence stacks. Measured across 132,020 synthetic seats before
  release: 896 seats change, all on the room card; 168 book less (-18,535.68 EUR) and 48 book more
  (+7,545.60 EUR, the frontline add-ons beside Microsoft 365 F1), and the rest change wording only.
  Gated on 8,324 passing tests across 56 files on PowerShell 7.4.6 under Linux, where the 135 tests
  that fail on master for this host (Windows paths and setup-script source scans) fail identically
  and no other test fails; 130 skipped. 26 of 28 mutants killed; the two survivors are equivalent.

- **A service plan switched off on one licence no longer reads as switched off on every licence
  the account holds.** The assessment kept one list of switched-off plans for the whole account,
  and two things went wrong. Office 365 E3, Microsoft 365 E3 and E5 and the A3 and A5 education
  suites provide Exchange Online (Plan 1) coverage and the archive only through their Exchange
  Online (Plan 2) plan, so with that plan switched off the account still read as having a mailbox
  plan and an archive. And a plan switched off on one licence hid the same plan where another
  licence has it switched on. Each licence now gives the account only what its own plans provide:
  - A Business Premium downgrade, a frontline downgrade and the switch of a shared mailbox's premium
    suite to Exchange Online (Plan 2) now net the Entra ID P1 or Defender for Office 365 (Plan 1)
    the account would lose, and keep the full figure when a licence that stays provides it.
  - The compliance check no longer reports a missing Entra ID P1 or Defender for Office 365 when
    another held licence provides it.
  - A disabled account on litigation hold whose suite has its Exchange Online (Plan 2) plan
    switched off is no longer told its licensing supports Inactive Mailbox conversion: the card
    names the suite and the switched-off plan and says switching it back on restores eligibility;
    where another held licence still provides Litigation Hold, the card keeps the conversion and
    gives that licence as the reason.
    The disabled shared mailbox card and the mailbox storage warning name it the same way, instead
    of crediting the suite with the archive or advising an upgrade to the plan already held.
  - The mailbox storage warning no longer warns about the 50 GB Plan 1 limit on a suite whose
    Exchange plan is switched off, and reads a Microsoft 365 E5 that has its plan on, held beside
    it, at the E5's own limit.
  The seat sweep gained six switched-off plans, tenant-wide Conditional Access, 33 account shapes
  and two licence stacks. Measured across 127,836 synthetic seats before release: 904 seats
  change, 76 book less (-3,738.72, the add-on a downgrade now nets) and none book more, and the
  compliance cost falls on 136 (-9,337.92, a gap another licence already covers). Gated
  on 8,637 tests across 56 files (0 failed, 2 skipped -- the opt-in Word refresh path
  (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Three wording details on the legacy-protocol and forwarding findings.** Where the only earlier
  finding that counts part of the licence is the legacy-protocol replacement it names, the
  forwarding finding now says "the assessment before this one already counts", not the plural.
  The legacy-protocol finding's Mail Contact sentence says a Mail Contact "could replace even the
  Exchange plan this route would keep", which reads the same on the findings that keep the stack
  pending a check. And where the Microsoft 365 Apps usage report shows Outlook on the web for an
  account the email apps usage report shows on POP3, IMAP or SMTP only, the legacy-protocol
  finding says which report it reads instead of stating that Outlook on the web was not used. No
  figure changes. The seat sweep grid names the web app on the three web shapes these findings read
  and gains an Outlook-on-the-web-only forward (105,504 seats), and the same-seat guard now checks
  the forwarding finding beside the legacy-protocol replacement directly. Gated on 8,599 tests
  across 55 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A POP3, IMAP or SMTP account that also works in Office on the web, on a Cloud PC or in Power
  BI is no longer advised down to one Exchange Online plan, and beside that replacement the
  forwarding-mailbox finding now counts the rest of the licence.** The legacy-protocol assessment
  already booked nothing, at review, where measured Teams, OneDrive or SharePoint activity,
  organized meetings or desktop Office activations showed a person at work. Word, Excel,
  PowerPoint or OneNote used on the web, Cloud PC connected hours, and Power BI report views or
  authoring now count the same way and are named on the card, so the finding that prices that use
  -- the Business Basic downgrade, the Cloud PC right-size, the Power BI overlap and the other
  right-sizing findings -- books instead. Outlook on the web does not count (it is email, which
  every Exchange Online plan includes), and neither do Power BI events the activity log could not
  tie to a person. On a mailbox that forwards all its mail to an external address, a Mail Contact
  frees the Exchange plan the replacement keeps as well, so the forwarding-mailbox finding now
  books that remaining part of the licence beside the replacement -- at review, because the POP3,
  IMAP or SMTP access has to be retired first -- and the row shows the whole route once; the
  replacement's card names that step. Wherever the legacy-protocol finding appears beside an
  external forward, including where either card books nothing, the forwarding finding now says the
  Mail Contact needs that access retired first and stays at review. The forwarding finding also reads the same three uses itself, with or without a
  legacy protocol: on a forward-only mailbox whose owner works in Office on the web, on a Cloud PC or
  in Power BI, it no longer books the whole licence for a Mail Contact conversion -- which would
  take those away with the account -- but stays at review naming the use, as it already did for
  Teams, OneDrive and SharePoint activity, and the finding that prices that use books instead.
  Measured across 99,756 synthetic seats before release: 4,428 seats change, 3,140 book less
  (-589,456.80) and 1,092 book more (+46,422.72), every one a legacy-protocol account or a
  forward-only mailbox, and no row books above its licence cost. On 32 of those seats, which hold
  Exchange Online (Plan 1), the Kiosk downgrade still books beside the forwarding finding's
  remainder on the same plan, so the cards add up to more than the licence while the row stays at
  its cost -- the pairing the Kiosk downgrade already has with the forwarding finding on a
  forward-only Plan 1 mailbox without legacy protocols. Gated on 8,582 tests across 55 files
  (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link
  probe this host cannot grant) on PowerShell 7.6.4.

- **A held Microsoft 365 F5 Compliance, F5 Security + Compliance or Security and Compliance for
  Firstline Workers add-on now counts as the archive a mailbox keeps.** The assessment recognised
  a kept archive only through the Exchange Online Archiving add-on itself. An Exchange Online
  (Plan 1) user who reads mail in the browser, has an archive and holds one of these add-ons was
  therefore offered Exchange Online Kiosk paired with a new archiving add-on, which costs more than
  Plan 1, so the card booked nothing. Kiosk alone now keeps the archive through the add-on already
  held: the card books the Plan 1 to Kiosk saving, as it already did beside the archiving add-on,
  and says the held add-on includes Exchange Online Archiving, so no separate archiving add-on is
  needed. Where the add-on's own archive plan is switched off -- also beside a live archiving add-on
  that the duplicate check puts forward -- the card says to switch it back on. Beside Exchange
  Online (Plan 1), the archive-storage warning reads the archive against the initial 100 GB
  allocation of an expanding archive instead of the 50 GB native reference. The 50 GB reference
  still applies where the add-on's own archive plan is switched off and no other enabled licence
  kept on the account supplies the archive. The seat sweep gained one licence stack (Plan 1
  beside F5 Compliance and the archiving add-on). Measured across 93,636 synthetic seats before release: 188 seats
  change, 152 book more (+3,228.48) and none book less. Gated on 8,535 tests across 55
  files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Four licence bundles now match the service plans Microsoft publishes for them.** Every licence
  bundle the assessment knows was checked against Microsoft's list of the service plans in each
  licence (updated 2026-09-29), and four disagreed:
  - Teams Rooms Pro, Teams Rooms Premium and Teams Rooms Standard include no Exchange Online plan
    (Microsoft's Teams Rooms licensing pages agree), but the assessment read all three as including
    Exchange Online (Plan 1), and Pro and Premium also Exchange Online (Plan 2) and archiving. A
    room on litigation hold, with an auto-expanding archive, over the 50 GB a room mailbox holds
    without a licence, or whose size was not read, now keeps the licence that really provides those
    rights: a Microsoft 365 E3 or an Exchange Online (Plan 2) beside a Teams Rooms licence on such a
    room is no longer put forward for removal, and for the E3 the card says nothing else on the
    account provides the right. An Exchange Online plan or the archiving add-on held beside a Teams
    Rooms licence is no longer called a duplicate of it: on a room, the room card assesses it
    instead; on a user account, an Exchange Online (Plan 1) can be put forward for Exchange Online
    Kiosk instead. A disabled account on
    litigation hold holding Teams Rooms Pro or Premium beside Exchange Online (Plan 1) or the
    archiving add-on is no longer told it holds Exchange Online (Plan 2): its card says Inactive
    Mailbox conversion is not available on the licences it holds, at Review. A disabled shared
    mailbox's archive line no longer names a Teams Rooms licence among those that license the
    archive.
  - Microsoft 365 Business Premium Donation includes every Business Premium service plan; the
    assessment knew its name but not what it includes. Its bundle now lists Business Premium's
    plans: an Exchange Online (Plan 1), the archiving add-on, Entra ID P1 or Defender
    for Office 365 P1 held beside it is put forward as a duplicate, and no Conditional Access or
    Defender compliance cost is booked against plans it includes. It has no price in the price
    list, so the downgrade and arbitrage checks do not treat it as a paid Business Premium seat,
    and an Exchange Online (Plan 2) beside it is not called a duplicate (no Microsoft page states
    its mailbox size). A disabled holder on litigation hold now gets the Inactive Mailbox
    conversion card at High, and a disabled shared mailbox holding it is told the donation
    licenses its archive.
  - Microsoft 365 Security and Compliance for Firstline Workers includes Entra ID P2, Defender for
    Identity and Defender for Cloud Apps, which the assessment did not know. A standalone licence
    of any of the three beside it is now put forward as a duplicate, and a standalone Entra ID P2
    there gets that card alone, not also a downgrade to Entra ID P1. Where a guest in Conditional
    Access scope hands the add-on back, the guest card now prices an Entra ID P1 replacement, also
    when the guest's Microsoft 365 F1 or F3 already provides Entra ID P1, so there the figure is
    conservative.
  - Microsoft Purview Suite (FLW) and Microsoft Purview Suite for Business: Microsoft publishes no
    service-plan list for either, so neither is read as including Exchange Online Archiving until
    it does.
  The seat sweep grid gains four room shapes and seventeen licence stacks so that every licence whose
  bundle changed is swept. Measured across 93,024 synthetic seats before release: 7,930 seats
  change, 2,828 book more (+125,775.36 EUR) and 1,912 book less (-103,958.88 EUR), and the
  compliance cost falls by 46,083.84 EUR. On 88 of them the itemised breakdown sums above the
  licence cost, because a whole-account guest or forwarding-mailbox finding and the new duplicate or
  room finding list the same licence; the booked figure stays at the licence cost. Gated on 8,487
  tests across 54 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`)
  and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Microsoft 365 F5 Compliance, F5 Security + Compliance and Security and Compliance for
  Firstline Workers now count as including Exchange Online Archiving.** Microsoft lists Exchange
  Online Archiving in all three add-ons, but the assessment read them as carrying no archive. Beside
  the standalone Exchange Online Archiving add-on, that add-on is now put forward as a duplicate
  (EUR 31.20 a year). Where F5 Compliance is held beside the Purview Suite for frontline workers, the
  Purview Suite is put forward instead of F5 Compliance, which also carries the archive. A room
  mailbox on litigation hold keeps the add-on as the licence its hold relies on. A disabled shared
  mailbox with an archive is told the add-on licenses it. Exchange Online (Plan 1) beside F5
  Compliance now qualifies a disabled account on hold for Inactive Mailbox conversion. A Plan 1
  mailbox near its limit is told to enable the archive it holds instead of adding one. Where the
  add-on's own archive plan is switched off, the cards say so and say to switch it back on first;
  the archiving add-on beside it is then put forward at review. None of the three add-ons gives an
  account a mailbox, so a guest holding one is still offered Exchange Online Kiosk where Kiosk fits.
  The guest review no longer hands one of these add-ons back, with nothing in its place, from a guest
  mailbox that needs its archive (on litigation hold, with an archive, with an archive size the run
  measured, or where the run could not read the hold and archive state): it prices a replacement
  that keeps the archive. The rule also reads a cloud archive for an on-premises mailbox, but such
  an account has no cloud mailbox for a replacement to host, so that fact moves no card. Microsoft
  365 F1 accounts keep their wording, because F1 gives no mailbox for the archive to attach to. The
  US-government spellings of F5 Compliance are not changed. The seat sweep gained nine licence
  stacks and five account shapes so that it reaches every new path. Measured across 75,336
  synthetic seats before release: 2,308 seats change, 944 book more (+27,447.84) and 260 book less
  (-5,659.68). Gated on 8,422 tests across 53 files (0 failed, 2 skipped -- the opt-in Word
  refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on
  PowerShell 7.6.4.

- **On an account used only through POP3, IMAP or SMTP, the findings for licences the
  legacy-protocol replacement already covers no longer book beside it.** That assessment proposes
  replacing the account's whole licence stack with one Exchange Online plan and books the stack less
  that plan. Later findings on licences inside the same stack -- the E3 to E1, Business Premium to
  Business Standard, Business Standard to Business Basic and E1 to Business Basic downgrades, the
  Apps for enterprise arbitrage, the E5 voice-edition and Audio Conferencing swaps, the bundle
  consolidations (including the moves into Business Premium, Business Standard and a Defender
  suite), the Entra ID P2 downgrade, the Entra and Intune suite overlaps, the Defender and Power BI
  overlaps, and the Windows, Cloud PC, Power BI Pro, Power BI Premium Per User, Visio and per-device
  Intune reclaims -- booked their own change to the same licences, so a row could read the whole
  account as removable although every route keeps a mailbox. They now stand down wherever the
  replacement books a saving; the forwarding-mailbox finding stays beside it (the entry above says
  what it now books there); the security-gap finding beside it
  says its options apply only if the licence is kept; and the never-activated finding points at that
  replacement instead of listing E1 or Business Basic. Where another finding puts forward removing
  the very Exchange Online plan the replacement keeps -- a standalone plan flagged as a duplicate
  beside Business Premium -- the two are alternatives: the replacement now books only what its route
  saves beyond that removal and says so, so the row shows the better route once instead of both, and
  its stack sentence no longer lists that plan among the licences removed. Measured across
  72,576 synthetic seats before release: 3,486 seats change, 1,660 book less
  (-83,027.52) and none book more; every move is on a legacy-protocol account. Gated on 8,439
  tests across 52 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and
  the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A licence whose plan is switched off on it and on the licence that includes or covers it is
  put forward for review.** Read per licence, such a pair got no duplicate card: neither licence
  provides the service, so there was nothing to switch back on first. The standalone provides
  nothing, though, and the licence that includes it provides the service once its plan is back on,
  so the card now puts the standalone forward with its money at Review, hedged as on a licence
  whose plans are all disabled: "Exchange Online Archiving for Exchange Online (likely redundant
  with Office 365 E3 -- the service is switched off on both for this user)". That books again the
  archiving add-on with its plan off beside Office 365 E3 with E3's Exchange plan off -- put
  forward at High before the per-licence reading, as included in E3, which holds only once that
  plan is back on -- and puts forward, where no duplicate card stood before, standalones switched
  off on both, among them Exchange Online (Plan 1) or (Plan 2), SharePoint (Plan 1) or Microsoft
  Teams Enterprise beside Office 365 E3, Exchange Online (Plan 1) beside Business Premium, and
  Defender for Business or Entra ID P2 beside Microsoft 365 E5. Exchange Online (Plan 2) beside
  Business Premium, both mailboxes switched off, is put forward the same way, though Business
  Premium does not include Plan 2: it covers it through its 100 GB mailbox, so the card needs that
  mailbox to be at least as large as Plan 2's once switched back on. A licence that provides the
  service live still claims the standalone first, at High. The seat sweep grid gains the archive
  switched off on both Office 365 E3 and the add-on, and the mailbox on both Business Premium and
  Plan 2. Measured across 67,680 synthetic seats before release: 16 seats change, 16 book more
  (+663.84) and none book less. Gated on 8,398 tests across 52 files (0 failed, 2 skipped -- the
  opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant)
  on PowerShell 7.6.4.

- **The duplicate check now reads which licence has a plan switched off.** An administrator can
  switch off a service plan on one licence; the assessment saw only that the plan was off for the
  account, not on which licence. So a suite whose own plan is switched off still read as covering a
  live standalone of that plan, and the duplicate card put the standalone forward for removal at
  High -- the account's only live copy of the service. Office 365 E3 and Microsoft 365 E3/E5 with
  their Exchange plan off beside a live Exchange Online (Plan 1) did this (those suites carry
  Plan 1 coverage and the archive only through their Plan 2 mailbox plan), as did Business Premium
  with its archive off beside a live archiving add-on or Exchange Online (Plan 2), Office 365 E3
  with its SharePoint plan off beside a live SharePoint (Plan 1), and Office 365 E3 beside
  Microsoft 365 E5 with E5's Exchange plan off. Each licence now counts only its own switched-on
  plans as live. Where the covering licence holds the plan but has it switched off, the card stays,
  with the same money, at Review: it names that plan and says to switch it back on before removing
  the other licence, which provides the service until then. A licence that provides the service
  live claims the standalone first, at High, so only what no live licence provides waits for a
  plan to be switched back on. Where that standalone is Entra ID P2 beside an Entra ID Governance
  licence, the card says Governance keeps its prerequisite once the suite's P2 plan is back on,
  not that it keeps it now. The same rule now puts forward a live
  Exchange Online (Plan 2) beside Business Premium or Office 365 E3, and a live Exchange Online
  (Plan 1) beside Business Premium, whose own Exchange plan is off -- there was no card there
  before. The other way round, a licence whose own plan is switched off beside one that provides it
  live is put forward at High at its own price -- a saving the old reading hid -- and where the
  suite put forward has the shared plan off itself, the card no longer asks the reader to check
  which suite provides it. A standalone Exchange Online (Plan 2)
  with its own plan off beside Business Premium keeps its money at Review. A card that names a plan
  the product catalogue has no name for (Microsoft Teams, for one) uses Microsoft's service-plan
  name. Every other card reads the switched-off plans as before. The seat sweep grid gains a
  suite's own Exchange or SharePoint plan, a standalone Plan 2's, and the Exchange plans of both
  Business Premium and a standalone Plan 1 switched off, beside the licences they overlap with.
  Measured across 66,720 synthetic seats before release: 176 seats
  change, 32 book more (+1,656.96) and none book less. Gated on 8,397 tests across 52 files (0 failed,
  2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this
  host cannot grant) on PowerShell 7.6.4.

- **The Business Premium to Business Standard downgrade is no longer suggested for a mailbox that
  needs Business Premium's archiving.** Business Standard does not include Exchange Online
  Archiving, so it has no litigation hold, no auto-expanding archive and no cloud archive for an
  on-premises mailbox, and its archive holds 50 GB. The downgrade card did not check for any of
  these. A mailbox on litigation hold, with an auto-expanding archive, with a cloud archive for an
  on-premises mailbox or with an archive of 50 GB or more now gets no downgrade card; the Defender
  Suite and Purview Suite findings on the same account still report. Where the run could not read
  the account's hold and archive state, or found an archive but not its size, the card stays at
  review, books nothing, says what to confirm and shows the figure for comparison only. The E3 to
  E1 and E3 to Business Premium downgrades already worked this way. The seat sweep gained two
  account shapes so that it reaches every new path. Measured across 62,176 synthetic seats before
  release: 352 seats change, 320 book less (-23,199.36) and none book more. Gated on 8,371 tests
  across 51 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A switched-off Exchange Online Archiving plan is now seen, and counts as switched off only where
  no other licence still provides the archive.** Microsoft 365 Business Premium, its no-Teams
  editions and the Exchange Online Archiving add-on carry archiving as one service plan, which an
  administrator can switch off for an account. The assessment did not recognise that plan, so a
  switched-off archive read as switched on everywhere. It now reads it, with one rule: the archive
  counts as off only when no licence the account holds still provides it. An archiving add-on
  switched off beside Business Premium, Microsoft 365 E3/E5 or Exchange Online (Plan 2) therefore
  keeps that licence's archive in view, and the add-on is still put forward as a duplicate. The
  same rule books Exchange Online Archiving for Exchange Server switched off beside Exchange
  Online (Plan 2) as redundant (EUR 31.20 a year) instead of holding it for review. Exchange
  Online Archiving for Exchange Server archives on-premises mailboxes, so it does not count as
  keeping a switched-off cloud archive on. Every other switched-off plan reads as before. Where the
  archive really is switched off, the cards name the licence and say to switch it back on. A
  disabled account on litigation hold is no longer offered Inactive Mailbox conversion as if its
  archive were on: the card says switching the plan back on restores that option, and moves to
  review with the same figure. The mailbox-storage warning says to switch the archive back on, and
  an Exchange Online (Plan 1) or Office 365 E1 user with a working archiving add-on is now told to
  enable that archive instead of "Adding Exchange Online Archiving". The archive-storage warning
  measures a switched-off archive against the 50 GB reference and says why. A room on litigation
  hold whose Business Premium archive is switched off still keeps that licence, and the card says
  switching it back on is what licenses the hold. The Exchange Online Kiosk downgrade says when the
  retained archiving add-on is switched off; its saving is unchanged. The seat sweep can now switch
  a service plan off on a held licence and resolves it with the code the assessment runs. Measured
  across 61,248 synthetic seats before release: 312 seats change, 4 book more (+124.80) and
  none book less. Gated on 8,355 tests across 51 files (0 failed, 2 skipped -- the opt-in Word
  refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on
  PowerShell 7.6.4.

- **Verified at release scale.** The full suite passed 8,705 tests with zero failures and two skips,
  both environment-dependent. The sweep over 132,840 synthetic seats against v0.9.229 passed with
  zero scenario errors on either side and no row booking more than its licence cost: 5,894 accounts
  book more (234,587.28 EUR in total), 8,860 book less (1,016,498.16 EUR), and compliance cost falls
  by 94,454.40 EUR. Three known limits stand: on a forward-only Exchange Online (Plan 1) mailbox the
  Kiosk downgrade can still book beside the forwarding finding on the same plan, whether or not the
  legacy-protocol replacement is beside it, with the row at its cost; the Purview Suite (FLW) is
  still put forward as included in F5 Compliance on the catalogue rows alone; and on a licensed
  guest using POP3, IMAP or SMTP both the guest review's replacement and the legacy-protocol
  replacement can book, so the row can count the same saving twice, up to the licence cost.

### v0.9.229 -- Four corrections: only real price gaps are named, four report details match the data, Exchange Online (Plan 2) beside Business Premium gets its real reason, and a dormant admin who only receives mail is assessed

- **The price-list warning names only prices that are really missing, and Microsoft 365 Copilot
  Business is priced under the part number a tenant reported for it.** One run listed eight
  licences as missing from the price list (`M365SkuPricing.csv`); one price was really missing.
  Microsoft 365 Copilot Business was already priced (EUR 19.11/month), but under a different part
  number from the one the tenant reported, `MICROSOFT_365_COPILOT_FOR_BUSINESS`. That part number
  now carries the same price, name and Business-plan prerequisite, so these seats count toward
  spend, an unassigned seat counts as unassigned-licence waste, the Copilot card names the product,
  the dashboard's Copilot investment includes it, and a duplicate-licence card on the same seat is
  no longer held at Review for an unknown licence. Three of the eight are free and now read EUR
  0.00: the Dynamics 365 Marketing user licence (Customer Insights - Journeys, formerly Marketing,
  is licensed by capacity and its user licence costs nothing), Dynamics 365 Business Central for
  IWs, and Power Apps and Logic Flows; a list price on the two free sign-ups would have counted
  their 10,000 unused seats as waste. The warning no longer lists those three, or a tenant-level
  licence, whose price no figure uses. A EUR 0.00 row on its own is not read as an answer:
  some rows are placeholders for a paid product that has no figure yet (the Microsoft Entra Suite
  add-on for Entra ID P2, Communications Credits), and those stay on the warning. Paid Dynamics 365 apps
  (Sales, Business Central, the older CRM licences) now appear on their own "Not assessed" line
  instead of as missing prices: the assessment collects no Dynamics 365 usage, so they stay out of
  spend and savings -- a price would let a finding based on Microsoft 365 activity alone count the
  licence of someone who works only in Dynamics 365 as removable. When the price list cannot be
  read, every paid licence stays on the warning, Dynamics 365 included. Marking the three licences
  free also moves figures where one sits beside an identity-only suite (Enterprise Mobility +
  Security, Entra ID): a guest's remaining licences are then all removable, so the guest finding no
  longer holds back the price of a replacement mailbox plan, and the no-activity finding stands down
  because only identity licences are left; no account books more than its licences cost. Gated on
  8,260 tests across 50 files (0 failed, 2 skipped -- the opt-in Word refresh path
  (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Four report details now say what the data shows.** Disabled accounts are split into
  paid and free-licence-only by the licences each one actually holds; the split was fixed at "all
  paid", so a tenant whose disabled accounts held only free licences read "licence cost is wasted"
  for every one of them. An account counts as free-licence-only when every licence it holds is
  priced at EUR 0.00; a licence with no price counts as paid. Microsoft Defender for Endpoint
  Server leaves the unassigned-licence waste: it is licensed per onboarded server, and onboarded
  servers do not count as assigned seats, so its "unassigned" seats are no evidence of waste. The
  summary lists it on its own line, to compare with the onboarded-server count in Microsoft
  Defender. It no longer appears in the executive summary's list of unassigned licences, the
  dashboard's licence inventory notes the exception, and the remediation plan no longer
  proposes reducing it. The unassigned-licence waste and the estimated optimization potential
  drop by its price for those seats wherever a tenant holds it. Amounts in the executive summary
  always carry two decimals (229.20, never 229.2). An
  account with no licence now reads "No Findings - no license assigned." -- or "sign-in blocked
  and no license assigned." -- instead of "active user with matching license profile". Gated on
  8,247 tests across 50 files (0 failed, 2 skipped -- the opt-in Word refresh path
  (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Exchange Online (Plan 2) beside Business Premium gets its real reason, and the Business
  Premium (no Teams) licences are recognised as including archiving.** A user holding Microsoft
  365 Business Premium and a standalone Exchange Online (Plan 2) was told the Plan 2 is "fully
  covered by" Business Premium. Business Premium does not include Plan 2: what covers it is
  Business Premium's own mailbox -- 100 GB since July 2026, 50 GB plus a 50 GB addition in
  Microsoft's plan comparison for small and medium businesses -- and its Exchange Online
  Archiving. The duplicate finding now says so, and the check states that reason as its rule: a
  suite covers Exchange Online (Plan 2) only when it gives the account a mailbox at least as
  large as Plan 2's 100 GB plus archiving; archiving alone, or a 50 GB mailbox, does not. Where
  every Exchange plan on the account is switched on, the saving is unchanged. Two cases now book
  nothing: when the suite's own Exchange plan is switched off for the user, the standalone Plan 2
  is the mailbox they actually use, so it is no longer put forward; and when an archive plan is
  switched off, Plan 2 is no longer called "likely redundant" beside a suite with a 50 GB mailbox
  or no archiving. Beside Business Premium the card and its saving stay. The Business Premium (no
  Teams) licences were missing Exchange
  Online Archiving, which Microsoft's service plan reference lists for them; they now read like
  Business Premium, so a standalone Exchange Online (Plan 2) or an archiving add-on beside one is
  flagged as a duplicate, and their archive reads as the expandable one -- so the warning that a
  50 GB archive is filling up no longer appears on them. A disabled account holding one now gets
  Business Premium's inactive-mailbox option at the same confidence, and on a room under
  litigation hold it now counts as the licence that supports the hold, as Business Premium
  does; no figure changes. Gated on 8,239 tests across 50
  files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A dormant admin whose only activity is received mail is now assessed as a dormant admin.**
  The general dormant card books nothing for an administrator, because the dormant-admin card is
  the one that carries the money -- but that card treated received mail as activity. An admin who
  had not signed in for months and whose mailbox only received mail therefore matched neither:
  the licence itself was never put forward, and the summary reported no dormant admin accounts,
  while a non-admin in the same position had its whole licence put forward. Received mail is not
  use (the general dormant card already treats it that way for everyone else), so the
  dormant-admin card now applies, exactly as it does to an admin with no mail at all: the full
  licence cost at high confidence -- review under a hold or when the Exchange data could not be
  verified, and no figure on an account holding a telephony licence whose line use could not be
  checked -- and it asks to confirm the mailbox is not an alert or notification address before
  acting. An admin with a recent non-interactive
  sign-in still gets the general card at zero, since the account is still refreshing tokens, and
  a Directory Synchronization Accounts holder that receives mail keeps that general card at zero,
  as before. The seat sweep grid gains its first admin seats to measure this. Gated on 8,236 tests
  across 50 files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and
  the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **Verified at release scale.** The full suite passed 8,301 tests with zero failures and two
  skips, both environment-dependent. The tracked sweep over 49,248 synthetic seats against
  v0.9.228 passed with zero scenario errors on either side and no row booking more than its
  licence cost: 1,132 accounts book more, 214,151.76 EUR in total, none book less, and every class
  of seat was traced to a change above and checked against the price list rather than taken from
  the summary. 428 dormant admins whose only activity is received mail now book their full licence
  cost (119,975.28 EUR); 28 more such admins get the dormant-admin finding with no change in the
  booked figure -- 24 hold a telephony licence whose line use could not be checked and stay at
  review with no figure, and 4 had already booked their full cost. 320 accounts holding Microsoft
  365 Copilot Business under the part number a tenant reports now count its 229.32 EUR a year, 4
  of them net of another finding (73,343.04 EUR): on 156 the Copilot finding puts the licence
  forward at high confidence instead of at review with no figure, on 152 a finding that prices the
  account's whole stack -- a removal, a guest's replacement plan, or the legacy-protocol,
  non-human or shared-mailbox finding -- now includes it, and on 12 shared mailboxes and rooms a
  non-human-account finding newly names it. 212 accounts holding a Business Premium (no Teams)
  licence book the standalone Exchange Online (Plan 2) or archiving add-on beside it, now flagged
  as a duplicate -- 28 of them only up to their licence cost or net of a guest finding (11,833.44
  EUR). 172 guest accounts holding Enterprise Mobility + Security E5 beside a licence now marked
  free no longer have a replacement mailbox plan held back -- Exchange Online Plan 1, with
  archiving or Plan 2 where the mailbox needs it (9,000.00 EUR). The other findings on those
  accounts move with them: in wording, by netting out a licence another finding now books, or by
  standing down. One known pair is disclosed rather than fixed in this release: on 24
  legacy-protocol accounts whose mailbox needs Plan 2 (a hold, an auto-expanding archive, a large
  mailbox or an archive of 50 GB or more) and that hold Business Premium (no Teams) beside a
  standalone Plan 2, the legacy-protocol finding keeps the Plan 2 that the new duplicate finding
  removes. The two propose opposite routes, and the row now books up to the account's full licence
  cost -- 679.20 EUR of the total -- where either route on its own saves less. The same pair
  already stood beside Business Premium; it is filed as a follow-up. On 44 accounts the itemised
  breakdown now sums above the licence cost: 20 are those legacy-protocol accounts, and on the
  other 24 -- guests holding Business Premium (no Teams) beside Plan 2 or the archiving add-on --
  a whole-account guest finding and the new duplicate list the same licence, and the booked figure
  stays at the licence cost.

### v0.9.228 -- The setup script says when it did not finish, keeps a log of the run, and treats an unanswered prompt as No

- **A setup prompt nobody answers now counts as No.** Each Y/N prompt in the customer setup script
  tested its answer with `.Trim()`, which fails when there is no answer at all -- what PowerShell
  returns when the window has no input to read (closed or redirected input). PowerShell then
  skipped the whole check, so "Do you want to continue?" let the setup go on as if the answer had
  been Y, and "Use existing app?" let it go on with no app at all (reproduced on Windows
  PowerShell 5.1 and PowerShell 7). Every prompt now reads its answer through one check that
  treats no answer as No: the setup is cancelled at those two prompts, and an optional step (the
  portal consent fallback, Exchange, Purview retention, the Fabric group) is skipped as if
  declined. A typed Y or N works as before. Also, for an Exchange role that was not granted or
  could not be confirmed, App-Registration-Details.txt now names the step the role needs first:
  the app's service principal in Exchange Online (`New-ServicePrincipal`, "if absent", with the
  application id and the service principal's object id). The setup records a role as failed when
  Exchange could not create or find that principal, and the role command alone fails the same way
  until it exists. No permission or role is added or widened. Gated on 8,227 tests across 50
  files (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the
  symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **The customer setup script now says when it did not finish, and keeps a log of the run.** Its
  closing banner always read "SETUP COMPLETE!", even when admin consent for a Microsoft Graph
  permission, an Exchange or Purview role, or the Fabric admin API group had failed; only
  App-Registration-Details.txt said so. The banner now follows the grant outcomes that file
  records. Anything that failed turns it into "SETUP COMPLETE -- WITH WARNINGS, action required"
  and is named. Anything the run could not confirm -- a step that was skipped, or a check that
  could not be read -- is listed under "please confirm" and is never called a failure. An Exchange
  step that was asked for and failed before it reached the roles now counts as failed in both
  places; it used to read as not verified. The admin consent for the Exchange Online API
  permission, without which the app cannot reach Exchange at all, is now checked and shown the same
  way; it used to be listed as granted on every run, and a refused consent, or a failed update of
  the app's API permissions, was even announced on screen as done. Each run also writes a
  timestamped log, with the full detail of each error, to a Logs folder next to the setup script,
  so a failed step can be diagnosed afterwards; if that folder cannot be written, the run says so
  and carries on without a log. The log records the tenant's own ids, so it stays on that machine
  and is not part of the auditor package. Smaller fixes: for an Exchange role that was not
  granted, the manual command in App-Registration-Details.txt named the outcome instead of the
  role ("-Role 'Failed'"), and now names the role; when the script had to create the app's service
  principal and Graph returned nothing for it, every later step ran against an empty principal
  even after the script had confirmed the real one, which it now uses; the Exchange fallback
  script is written next to the setup script instead of into whatever folder the setup was
  started from; a PowerShell window set to stop on every error no longer cuts the setup short at
  the first reported failure; and the script no longer fails to parse under Windows PowerShell
  5.1, where one console message carried a character 5.1 reads as a closing quote. No permission
  or role is added or widened. Gated on 8,204 tests across 50 files (0 failed, 2 skipped -- the
  opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant)
  on PowerShell 7.6.4.

- **Verified at release scale.** The full suite passed 8,227 tests with zero failures and two
  skips, both environment-dependent. The tracked sweep over 43,260 synthetic seats against
  v0.9.227 passed with zero scenario errors on either side and found every seat identical: no
  figure, tier or assessment text moved, as expected for a release that changes only the
  customer setup script, which no assessment reads.

### v0.9.227 -- Assessment colours reach every tab, and a card that books nothing gives one reason for it

- **The licences a card names are listed in the same order every time.** Where an assessment
  notes that another finding already puts a licence forward, it names those licences. Two runs of
  the same assessment on the same data could list them in a different order, so the same
  engagement re-run could word the same finding differently, and two reports of one tenant could
  not be compared line by line. They are now always listed in a fixed order, led by the finding
  the assessment ranks first, so the same data produces the same wording. No figure, finding or
  confidence changes: across the 43,260-account test grid the only difference is the order of the
  names inside that one sentence, on the accounts whose cards name more than one claimed licence.
  Gated on 8,129 tests across 50 files (0 failed, 2 skipped -- the opt-in Word refresh path
  (`LOA_TEST_WORD=1`) and the symbolic-link probe this host cannot grant) on PowerShell 7.6.4.

- **A legacy-protocol card that books nothing now gives one reason for it, and still names the
  other assessment.** On an account where a separate Exchange right-sizing assessment keeps the
  Exchange Online Archiving add-on beside Exchange Plan 1, the legacy-protocol card books
  nothing. It used to give two unrelated causes for that nil figure several bullets apart -- for
  example an archive size that could not be measured, and the differing archive target -- so a
  reader met two disconnected explanations for one number. The card now states the cause its own
  evidence establishes, and adds one plain sentence naming what the other assessment proposes and
  warning that the two are alternatives rather than additions. A card whose figure is fully taken
  by another assessment's claim gets that sentence too: before, it could be marked for review
  with nothing on the card explaining why. The mirror case, an account whose measured archive
  sits at the 50 GB gate, stated one cause twice; its first sentence now says only that nothing
  is booked and leaves the reason to the sentence that names the add-on. Wording only: rendering
  every seat in the 43,260-seat grid on both versions produced 105,980 identical assessments --
  no savings, tier, confidence or wording change anywhere. Gated on 8,121 tests across 50 files
  (0 failed, 2 skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link
  probe this host cannot grant) on PowerShell 7.6.4.

- **Topic tabs in the customer workbook keep their colours.** A per-category tab whose
  membership changed was rebuilt without the assessment and tier colours the main user sheet
  carries, so the same finding looked coloured on one tab and plain on another. Both columns
  are now coloured on rebuilt tabs as well, from the same rule the main sheet uses. Colour
  only: no figure, tier value or assessment text changes.

- **The customer workbook now colours the Assessment Tier column.** Each row's tier cell is
  shaded by what the finding asks for: tier 1 removal, tier 2 right-sizing, tier 3 compliance.
  Rows with no finding get no tier colour at all, so colour always means there is something
  to act on. The three shades are told apart by
  lightness as well as colour, so they stay distinguishable in print and for the common forms
  of colour blindness. Colour only: no figure, tier value or assessment text changes.

- **A legacy-service card that books nothing no longer offers its figure as savings.**
  When a separate Exchange right-sizing assessment keeps the Exchange Online Archiving
  add-on beside its Plan 1 target, the legacy-protocol card books nothing, because its
  whole-stack alternative removes that add-on. Its Plan 1 wording now states the
  difference as a comparison instead of "Potential savings", and the sentences that
  follow give the reason. Wording only, and only on that path: no figure, tier or
  confidence changes, and the differential sweep against master over 43,260 seats
  reported 0 rows differing -- no seat in the current chain pairs that claim with this
  wording, so the guard is what keeps the card's voice from depending on another
  assessment's branch order. Gated on 8,105 tests across 50 files (0 failed, 2
  skipped -- the opt-in Word refresh path (`LOA_TEST_WORD=1`) and the symbolic-link
  probe this host cannot grant) on PowerShell 7.6.4.

- **A legacy-protocol mailbox no longer counts a license twice.** When another assessment on
  the same account already puts a license forward -- for example an Exchange Online Archiving
  add-on that the account's Exchange Online Plan 2 already covers -- the legacy-protocol
  assessment now counts only the rest of the account's licensing and names the license it
  left out. Before, both assessments counted that license, so the account's total could
  overstate what it can save by that license's price while still reading below its cost.
  The finding is still issued for the same accounts, and no other assessment changes.

- **Archive storage warnings are coloured in the customer workbook.** Rows whose
  assessment category is Archive Storage Warning now take the same cell colour as the
  mailbox and OneDrive storage warnings, instead of the uncoloured default. Colour only:
  no figure, tier or assessment text changes.

- **Storage warnings share one colour in the dashboard's license-waste chart.** Archive and
  OneDrive storage warnings, and the general storage-warning category, were drawn in the
  neutral default colour there while the mailbox storage warning had its own. All four now
  use the same colour, so one family of finding reads as one family. Colour only: no figure,
  tier or assessment text changes.

- **Verified at release scale.** The full suite passed 8,129 tests with zero failures and two
  skips, both environment-dependent. The tracked 43,260-seat sweep against v0.9.226 passed with
  zero scenario errors on either side and no row booking more than its license cost: 650 accounts
  book less, none book more, 38,004.24 EUR in total. Every reduction was checked against the price
  list rather than taken from the summary. Each one is the list price of one or more licenses that
  another finding on the same account had already put forward, which the legacy-protocol
  assessment no longer counts a second time -- 16 distinct amounts in all, from 20.76 for a
  Defender for Office plan up to 800.16 on accounts where several licenses were involved. The
  other 140 changed findings moved only their wording.

### v0.9.226 -- Measured archive sizes now drive the Exchange, guest and archive add-on assessments

- **The run log now covers the whole run.** It previously stopped writing once the
  remediation plan started. From then on, a remediation step that succeeded left no
  record anywhere, and one that failed showed only a short on-screen warning without the
  error detail the log normally keeps. The final run summary and, on a run that lowered
  the report privacy setting, the reminder to restore it appeared on screen only. All of
  it now reaches the log. No report, figure or assessment changes.
- **A sign-in candidate that cannot be looked up no longer stops the audit.** An account
  whose user principal name arrives absent or blank is skipped before any request is
  built, and the run reports how many were skipped instead of ending without reports.
  Accounts that are skipped keep the same hedged wording they already had. Every other
  candidate is still profiled exactly as before, and no assessment figure changes.
- **Archive collection reports progress while it runs.** Counts appear in the console and
  log after the first item, every ten items, and the final item, without mailbox identities
  or extra Exchange requests. A console, log, status-bar, or final-summary output failure no
  longer stops later mailbox checks or changes whether the collection evidence is complete.
- **Archive advice uses readable sizes and the correct F3 mailbox limit.** Frontline cards
  format archive sizes for display while preserving exact measurements for capacity checks.
  Tiny positive readings remain distinct from empty archives, and a reading just below the
  50 GB threshold is not displayed as reaching it. F3 replacement advice states a 2 GB
  primary mailbox; the E1 and Business Basic capacities remain unchanged.
- **Text-summary percentages match the displayed annual spend.** The unassigned-license
  pool is no longer added a second time to the denominator for subtotal percentages.
  Annual spend, savings amounts, prices, and replacement choices are unchanged.
- **Archive-capacity messages now make the strict 50 GB boundary readable.** Exchange
  right-sizing and legacy-service assessments retain the existing gate and pricing, while
  describing readings within 1 MB of 50 GB as below or above the boundary. Tiny positive
  readings remain distinct from a measured zero; the CSV continues to retain the exact MB
  measurement. The same rule now covers the mailbox figures on those cards: a size that
  rounds up to the 45 GB or 50 GB limit is described as below or above the boundary
  rather than printed as the limit the same sentence says it is under. These archive and
  mailbox figures now use a period as the decimal separator on every host, matching the
  Frontline cards.

- **Native Exchange archive-size values are now measured.** The collector recognizes finite
  `Unlimited<ByteQuantifiedSize>` values in native and remoting-deserialized form, then uses
  the embedded byte count. Unlimited, malformed, and unrecognized objects remain unmeasured.
- **Guest mailbox replacement now uses measured archive capacity.** A measured active
  archive below 50 GB can remain on Exchange Online Plan 1; exactly 50 GB, a larger archive,
  an unmeasured active archive, litigation hold, or auto-expansion requires expanded archive
  rights. The guest assessment compares priced Plan 2 and Plan 1 plus Exchange Online
  Archiving options, credits only enabled licenses proven to remain, and does not turn a
  missing target price into a zero-cost replacement.
- **Guest archive data warnings now report the retained reading.** Whole-license removal
  cards show a measured archive size even if another mailbox made the collection stage
  incomplete. A null or unusable reading is described as unmeasured rather than as zero.
- **Exchange right-sizing now gates savings on archive capacity.** Exchange Online Plan 2
  can move to native Plan 1 when an active archive is measured strictly below 50 GB, or
  when an enabled co-held Archiving add-on is proven to survive that exact swap. Exactly
  50 GB and larger archives do not meet the under-50-GB gate. When an active archive is
  unmeasured and neither native Plan 1 fit nor a surviving expanded archive provider is
  verified, the affected assessment keeps the current stack at Review confidence with no
  booked saving. Legacy-service advice retains its existing Plan 2 route for holds,
  auto-expansion, large primary mailboxes, and measured archives that need expanded rights.
- **Frontline and Exchange Kiosk targets now retain enough archive capacity.** A trusted
  archive reading remains usable when a later collection step fails, and measured 0 MB still
  means a provisioned archive. Native 50 GB capacity is accepted only below 50 GB; larger,
  auto-expanding, cross-premises, or unmeasured archives require a proven retained or fully
  priced Archiving component. A zero-savings Review names every missing required price.
- **An empty archive can make its Archiving add-on removable.** A measured 0 MB archive
  supports reclaiming the modern Archiving add-on only when an enabled native archive
  entitlement remains after earlier recommendations. A completed, explicit absence can still
  support the separate unused-add-on reclaim. Missing or malformed readings cannot establish an
  empty archive or prove absence. When another recommendation replaces E1 with Business Basic,
  the archive assessment withholds an additional add-on saving until it can verify a retained
  provider.
- **Archive add-on branch verification before integration.** PowerShell 7.6.4 discovered 7,912 tests across 42 files:
  7,911 passed, 0 failed, 1 skipped, and 0 containers failed in `00:05:45.871`.
  The only skip is the opt-in Word refresh path (`LOA_TEST_WORD=1`); all nine frozen
  non-document files retained their hashes during the run. The reproducibility environment
  used Node 24.14.0 with `docx` 9.6.1. That branch's full 40,320-seat differential sweep completed
  with no scenario errors or new co-fired claim pairs: 382 seats differed, with 6 higher
  by EUR 187.20, 288 lower by EUR 8,909.52, and 88 zero-value cards removed, for a net
  decrease of EUR 8,722.32.
- **Measured archive capacity now produces an informational storage warning near the native
  50 GB limit or the initial 100 GB expanded-archive reference.** It does not book savings
  or imply a configured quota. When an ordinary assessment applies, that assessment
  continues to own the row's primary category and any savings.
- **The per-user CSV now includes `Archive Size (MB)` after `Guest Invitation`.** The
  column is unconditional. A measured zero is numeric `0`; an unread size is blank and
  carries `ArchiveSize` in `Missing Data Sources`. A verified absence remains blank without
  that marker.
- **Archive measurement is bounded and serial.** The collector performs an organization
  auto-expansion preflight and publishes or retains a measurement only where both
  organization-level and mailbox-level values report that auto-expansion is disabled.
  Organization-wide true, unknown, or failed preflight results make every selected archive
  unmeasured and issue no statistics requests. With organization false, any archive
  whose mailbox-level state is unknown also skips its unpublishable statistics request. The
  failure breaker counts only mailbox readings actually attempted. Successful readings are
  retained when a later mailbox failure leaves the stage incomplete; unread sizes remain
  blank. A proven per-user absence remains proven even when this size stage is skipped,
  capped, interrupted, or unable to read the organization setting.
- **Two run controls are available:** `-SkipArchiveSize` (off by default) skips the stage,
  and `-MaxArchiveMailboxes` (default `2000`, positive integer) skips the entire stage
  before mailbox statistics calls when the selected population exceeds the cap. The serial
  stage reports progress and keeps its operational cost bounded.
- **The collection stage itself only records evidence.** The guest and Exchange consumers
  described above decide how that evidence changes advice.
- **The collection stage itself does not change licensing decisions or prices.** The measured
  archive-capacity warning described above uses the retained reading separately, remains
  informational, and leaves another applicable assessment as the primary savings owner.
- **Archive measurements now appear as separate advisory facts on removal and retention
  cards.** Disabled, never-signed-in, and dormant account cards distinguish a measured archive
  from primary mailbox and OneDrive data. A zero measurement remains an empty provisioned
  archive, and an active archive with no valid reading is explicitly unmeasured; card decisions
  and figures are unchanged.
- **Collection does not change scenario decisions or figures.** Quoted card figures, savings,
  dashboards, and remediation packages do not change. The collector reuses the existing
  Exchange Online app-only connection; no role-assignment or consent code changes. Archive
  sizes remain unavailable if that connection cannot read `Get-OrganizationConfig`. A
  connected-session role lookup confirms that `Get-OrganizationConfig` is present in
  **View-Only Configuration** (the returned role list also included `Organization
  Configuration`, `Mail Recipients`, `O365SupportViewConfig`, and `Mail Tips`). This
  confirms the role mapping only; a successful app-only call and the two-shape statistics
  smoke test remain deferred.
- **Branch verification before integration.** The archive Exchange-capacity branch ran
  7,891 tests across 41 files (7,890 passed, 0 failed, 1 skipped) in `00:06:30.0375749`;
  the archive storage-warning branch ran
  7,891 tests across 41 files (7,890 passed, 0 failed, 1 skipped) in `00:04:32.542`;
  the guest archive replacement branch ran
  7,872 tests across 40 files (7,871 passed, 0 failed, 1 skipped) in `00:04:23.97`;
  the archive data-at-risk branch ran 7,881 tests across 37 files (7,880 passed, 0 failed,
  1 skipped) in `00:06:09.4011828`. All four runs used PowerShell 7.6.4 and reported 0 container
  failures.
  The only skip is the opt-in Word refresh path (`LOA_TEST_WORD=1`); the frozen changed-file
  hash check found no changes during the run. The reproducibility environment
  used Node 24.14.0 with `docx` 9.6.1. The archive Exchange-capacity branch's full
  38,728-seat differential sweep completed
  with no scenario errors, higher rows, or new co-fired claim pairs; all 2,124 changed seats
  and the downstream archive, shelfware, and bundle movements were reconciled.
- **The check catalogue now lists the archive storage warning.** Two rows join Operational
  Review: an archive near the capacity of the licenses it would keep, and an archive whose
  supplying license another assessment would change. The catalogue now counts 167 checks.
- **Verified at release scale.** The full suite passed 8,084 tests with zero failures and two
  skips, both environment-dependent. The tracked 43,260-seat sweep against v0.9.225 passed
  with zero scenario errors and no row booking more than its license cost: 3,788 seats book
  less and 1,554 book more. On 28 guest mailboxes that hold Exchange Online Plan 2 with an
  Exchange Online Archiving add-on and a hold or auto-expanding archive, a duplicate-add-on
  finding and a guest replacement finding now appear together; together they book exactly
  the most those mailboxes can save.

### v0.9.225 -- Incomplete Exchange pricing stays reviewable instead of inventing savings

- **Exchange downgrade paths now guard incomplete and uneconomic prices.** Plan 2 to Plan 1
  right-sizing produces a zero-savings Review when either price is missing, and no proposal when
  both prices are known but the target is equal to or more expensive than the held license. The
  Exchange Kiosk assessment likewise names a missing held or target price in a zero-savings Review
  and suppresses known non-positive savings. A known-zero Plan 1 source produces no Kiosk proposal
  even when its target price is absent. No affected card prints a fabricated free price or negative
  saving. When the legacy-protocol assessment cannot price Plan 1, it still retains an independently
  eligible Kiosk alternative and its own price-availability disclosure.
- **Bundle opportunities now honor only positive legacy-service claims.** When the Kiosk target
  price is absent, the zero-savings Exchange Kiosk assessment releases a valid Business Standard
  bundle assessment. A positive legacy-protocol assessment makes the Business Standard bundle
  assessment defer its claim; a zero-savings legacy-protocol assessment leaves that bundle
  assessment available, and nonlegacy bundle opportunities remain eligible.
- **Verified at release scale.** The full suite passed 7,777 tests with zero failures and one skip.
  The tracked 33,128-seat stock-price sweep passed with zero scenario errors: the legacy-protocol
  assessment appeared on 2,280 seats, and all 10 changed seats moved lower, reducing the modeled
  total by EUR 277.20 per year; no seat moved higher.
### v0.9.224 -- Three price and coverage corrections: a missing price is no longer free, an active archive no longer books a removal, and two equivalent security add-ons no longer remove each other

- **A license whose price is absent from the price list is no longer treated as free.** The
  price lookup returns zero both for a license that costs nothing and for one whose row was
  never filled in, and a downgrade assessment read that zero as a free destination:
  moving Microsoft Entra ID P2 down to P1 booked the whole P2 price as a saving when the P1
  row was missing. That false claim then stood in the way of the alternative the account
  actually qualified for -- consolidating into Entra Suite -- because the licence had already
  been counted as dealt with. A destination whose price cannot be established now reports zero, says which
  price is missing, and leaves the alternative visible. A price authored as 0.00 remains a
  known price and is unaffected.
- **A mailbox with an active archive no longer books a removal saving, and the report says
  what would be saved after the archive is dealt with.** A standalone Exchange license with no
  email activity is assessed for removal, but where the mailbox carries an active archive the
  card already told the reader to keep the license -- while still booking the full removal as
  a saving. A mailbox kept on-premises whose archive is hosted in the cloud was not
  considered at all, and is now covered by the same rule. That figure is now zero, and the
  removal appears as a conditional amount instead:
  after the archive is migrated, and if the license is then confirmed to be no longer
  required, what its removal would be worth. The amount is stated, not counted, so it is
  visible as a future opportunity without inflating the current total. Mailboxes with no
  archive are unaffected.
- **Two licenses that provide the same protection no longer justify removing each other.**
  Where an account held two licences whose contents are identical -- two security
  add-ons, or two editions of the same suite -- the duplicate check flagged both as redundant -- each one's presence used as the reason the other could
  go -- so the report recommended removing the only two licenses that supplied the
  capability. A license that has justified another's removal is now kept, and the account is
  left with one of the pair. Where the two differ in price, the cheaper is retained and the
  dearer is the one put forward, so the saving reflects the more expensive license actually
  being released.
- **Test coverage**: gated on 7,734 tests across 36 Pester containers, up from 7,697 across
  34, with two new containers covering the duplicate-provider orders and the archive branch.

### v0.9.223 -- A shared-mailbox downgrade prices the protection the switch removes

- **Where the report proposes moving a shared mailbox off a premium suite onto Exchange
  Online Plan 2, the saving now carries the cost of the protection that switch takes away.**
  Exchange Online Plan 2 includes neither Defender for Office 365 nor Microsoft Entra ID P1,
  while Microsoft 365 E3/E5 and Business Premium include both and Office 365 E3 includes
  Defender for Office 365. On an account that actually depends on either -- a mailbox inside
  the scope of a Defender for Office 365 policy, or an account inside the scope of a
  Conditional Access policy -- the figure now nets the replacement add-on out, so it is the
  saving that survives keeping the protection rather than a gross difference between two
  license prices.
- **The accounts this affects are the ones the report already says to keep a license on.**
  A shared mailbox under 50 GB with no active archive is assessed as a license that can be
  removed or swapped, and that assessment has always priced its own Defender replacement.
  The ones reaching this downgrade are the mailboxes over 50 GB, or with an active in-place
  archive, where the license has to stay: those cards priced the whole difference to Plan 2
  and said nothing about the protection the move would drop.
- **The card names what the switch removes and what replacing it costs, in one sentence,
  immediately before the figure.** Nothing else on the card changes, and it does not restate
  what the mailbox's own assessment on the same row already says.
- **Where nothing is owed, nothing changes.** The replacement is priced only where the
  account is genuinely in scope, the license being handed back actually provides the
  capability (a service plan switched off for the account provides nothing), and no license
  staying on the account still provides it afterwards. Each of the two is decided on its own,
  so an Office 365 E3 mailbox in both scopes is netted for Defender for Office 365 alone.
- **A check that did not run is netted as a stated precaution, not read as "no
  dependency".** When the Defender policy scan or the Conditional Access collection did not
  complete, every account in the tenant reads as out of scope, which is indistinguishable
  from a confirmed clear. The replacement is netted anyway, the card says it is a precaution
  rather than confirmed scope, and the assessment's confidence drops to Review. A check that
  completed and found nothing still books the full saving at full confidence.
- **Measured across 25,872 synthetic seats before release**: 328 seats move, every one of
  them downward, by EUR 15,424.32 in total. No other assessment on any seat changes -- no
  card appears or disappears, no tier or category moves, and no account's total exceeds what
  its licenses cost.
- **Test coverage**: gated on 7697 tests across 34 Pester containers, measured against the
  7666 passing on the previous release.

### v0.9.222 -- The guest license assessment prices the mailbox plan the mailbox actually needs

- **Where removing a guest's licenses would leave a mailbox behind, the report now prices the
  Exchange Online plan that fits that mailbox.** It priced Plan 1 whatever the mailbox looked
  like. It now prices Exchange Online Kiosk where the license handed back only ever provided a
  Kiosk-tier mailbox (Microsoft 365 F3, Office 365 F3, a standalone Kiosk plan) and the mailbox
  holds under 1.8 GB with no archive; Exchange Online Plan 2 where the mailbox is on litigation
  hold, has an auto-expanding archive, holds 45 GB or more, or where its size could not be
  collected on the run; and Plan 1 otherwise. The card names the plan and, whenever it is not
  Plan 1, the mailbox fact that chose it. The choices are the ones the report's other
  right-sizing assessments already make for the same mailbox, so a guest mailbox and a member
  mailbox with the same facts are now quoted the same plan.
- **A guest invited from another organisation is quoted no replacement mailbox plan where that
  mailbox is idle and unheld.** Microsoft's own guidance is explicit that such an account is
  never signed in to Exchange Online in the host tenant, even when it holds a license, so the
  mailbox that license provisions cannot be used by the guest. Where this run measured that
  mailbox and found no mail activity, no forwarding, no legal hold, no archive and a size it
  could read, there is nothing to replace and the whole license becomes reclaimable.
- **Everything else about that mailbox keeps the plan quoted, and the card says which fact
  kept it.** Mail is delivered, forwarded and read by delegates without the guest ever
  signing in, so an invitation alone is not evidence that a mailbox is idle: measured mail
  activity, a forwarding address, a legal hold, an archive mailbox, a size this run could
  not establish, a run that could not measure the account at all, and a run that could not
  verify the account's hold and archive state each keep the plan.
  Two of those deserve naming. The unmeasured case is read PER ACCOUNT rather than per
  tenant: a shared, room, equipment or scheduling mailbox never appears in the
  mailbox-activity report even when the report itself was collected, and reading only
  whether the report arrived treated every such account as idle on no evidence. And a
  mailbox under legal hold is idle by nature, which is why the hold keeps the plan too --
  and with it the sentence naming the hold, which the report would otherwise have dropped
  from the card entirely. The Conditional Access and Defender replacement legs are
  untouched throughout, because those follow the account's sign-in and mail-flow scope
  rather than the mailbox. A guest whose credentials live in this tenant, or a member
  converted to a guest, keeps the mailbox plan and the choice above.
- **An archive is content this audit cannot size, and a whole-license removal now says so.**
  The data warning on those cards lists the mailbox and OneDrive figures the usage reports
  return; no report returns an archive size, so an account with a nearly empty primary
  mailbox and a full archive carried no warning at all. It now carries one sentence naming
  the archive.
- **The per-user CSV gains one column, "Guest Invitation"**, reading `B2B invited` or `Internal`
  for a guest and blank for a member, so the distinction above is visible per account. The
  audit reads it from two directory properties it now collects (`creationType` and
  `externalUserState`); no new permission is required, and an account whose properties the
  directory did not return reads as internal, which keeps the more cautious replacement. The
  two dashboards are unchanged in this release.
- **A mailbox plan is never read off a license the audit cannot place on the Exchange ladder.**
  The plan above is chosen from the tier of the licenses being handed back, and a license
  whose Exchange plan the audit cannot establish -- an archive add-on held on its own is the
  real case -- used to be skipped in that reading rather than counted. Skipping it could read
  a partly understood set of licenses as wholly Kiosk-tier and quote the cheapest plan of
  all. Such a license now blocks the Kiosk answer outright, and where it is the only thing
  handed back the dearest plan is quoted instead, with the card saying what could not be
  established. Government, faculty, alumni and student editions of Exchange Online Plan 1
  and Plan 2 are placed from the plan named in the product itself, so a GCC tenant is no
  longer told the plan could not be established for a license that states it; the editions
  whose plan the catalogue genuinely does not state keep the cautious answer, and so does
  any future spelling this audit has never seen -- the product name is the evidence, so a
  license absent from the catalogue is not placed by the shape of its name. A size the
  report returns as a negative number, or one it returns unreadably, is quoted the dearest
  plan as well -- and the card distinguishes a figure that was collected and cannot be used
  from one that was never collected at all.
- **What moved, measured across 25,480 synthetic seats**: 1,178 seats book more (+41,643.36)
  and 2,542 book less (-98,566.56). By cause, and this list is complete -- each figure is
  the NET of that class, so the seat counts sum to 3,720 and the amounts to -56,923.20:
  818 seats are invited guests with an idle mailbox whose plan is no longer deducted (all
  818 book more, +34,057.92); 842 are invited guests whose mailbox is NOT idle and which
  therefore keep the plan (798 book less and 44 more, -29,347.20 net); 1,616 are a mailbox
  on hold, over 45 GB, with an auto-expanding archive or of unmeasured size, now replaced
  at 82.80 instead of 42.00 (all book less, -62,872.32); 316 are Kiosk-tier mailboxes
  replaced at 20.76 instead of 42.00 (all book more, +6,580.80); 120 are an account whose
  only mailbox-granting license is one the audit cannot place (all book less, -4,896.00);
  and 8 are the known limit below (-446.40). No row books more than its account costs, and
  356 guest figures fall to nothing at all, because the plan they now deduct is the same
  plan the other assessment on the same seat already deducted -- the 40.80 that used to
  appear beside a shared-mailbox downgrade on an oversized or hold-bound guest shared
  mailbox is gone, and the three exceptions the double-claim guard held open for it are
  retired and pinned out.
- **Test coverage**: gated on 7,666 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (86 added, measured against the 7,580 on v0.9.221). The
  new tests walk the plan-choice table cell by cell with its boundaries (1,842 against 1,843
  MB; 46,079 against 46,080 MB; the wording change at 50 GB; a size absent with and without
  the collection failure that explains it; a negative size; a license the ladder scan cannot
  place, alone and beside a Kiosk-tier one; each government, faculty, alumni and student
  edition), run the seat grid's own guest shapes through the full set of assessments and
  check each figure against the price list, put every new card sentence through the
  dashboards' own sentence splitter, and pin the invited-guest card against an internal
  guest on the identical license stack in every state -- idle, reading, forwarding, held,
  archived, of an unmeasured size, and absent from the activity report. Thirty-five
  deliberate breakages of the new rules were each caught by a named test.

### v0.9.221 -- The Entra Suite consolidation stands down beside a duplicate-license reclaim of the same Entra ID P2

- **One standalone Entra ID P2 license is no longer both reclaimed and consolidated.** On an
  account holding a suite that already includes Entra ID P2 -- Microsoft 365 E5, Enterprise
  Mobility + Security E5, the Defender Suite or the F5 Security add-on -- beside a separately
  assigned Entra ID P2 and Entra ID Governance, two assessments were acting on the same P2: the
  duplicate-license reclaim took it, and the Entra Suite consolidation still counted it as spend
  and offered to fold it, with Governance, into the Entra Suite. Once the redundant P2 is gone
  the account's remaining Entra spend is Governance alone, which costs less than the Entra Suite
  would, so there is nothing left to consolidate. The consolidation now stands down wherever the
  duplicate-license reclaim already takes that P2; the Governance license itself is unaffected,
  because the suite's own Entra ID P2 continues to satisfy its prerequisite. The consolidation
  is unchanged on an account whose only Entra ID P2 is the standalone one, and unchanged beside
  a reclaim of some other duplicate license.
- **The duplicate-license card says so.** With the consolidation gone, that card is the only
  one on such an account that mentions Governance at all, and a reader who knows Governance
  needs an Entra ID P1 or P2 base might hesitate to remove the P2. The card now states, in one
  sentence ahead of its cost line, that the Governance license keeps its prerequisite through
  the Entra ID P2 the suite already bundles, so removing the standalone P2 does not affect it.
  The sentence appears only where the P2 is the license being reclaimed and a Governance license
  is held that the same card does not also list as redundant.
- **Measured:** the shipped 19,200-seat synthetic grid held no account of this shape -- its only
  Governance account sits on Microsoft 365 E3, where a different assessment already handles the
  P2 -- so the class was invisible to the sweep until the grid was extended by 400 seats holding
  the two suites named above beside a standalone P2 and Governance. On those, 46 accounts now
  report less, 2,671.68 in total (58.08 each: 18 Microsoft 365 E5 accounts at 1,045.44 and 28
  Enterprise Mobility + Security E5 accounts at 1,626.24), none reports more, no other assessment
  moves, and no account's figure exceeds what its licenses cost before or after.
- **Test coverage**: gated on 7,580 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (34 added, measured against the 7,546 on v0.9.220). The new
  tests run the reclaim and the consolidation together on every priced P2-bundling suite and both
  Governance spellings, keep the consolidation live beside a reclaim of a different license and
  beside a non-claim note, keep the Intune Suite overlap and the P2-downgrade route unchanged,
  reproduce the two arm-table rows through the full assessment set, and render the new card
  sentence through the dashboards' own sentence splitter with its cost badge still trailing.

### v0.9.220 -- The seat sweep tells a change from a line ending

- **The differential seat sweep no longer reports a file as changed when only its line endings
  differ.** The sweep attributes every moved figure to the files whose content changed between
  the two copies of the audit it compares, and it softens one of its failure conditions -- an
  assessment that moved although its check was not touched -- to an advisory when a shared
  module or catalogue file changed. It identified a file by a digest of its raw bytes, so a copy
  of the audit written by an editor, a script or an archive tool that uses Unix line endings,
  beside a checkout that uses Windows ones, read as "every module modified": a noisy report, and
  a weaker gate, since the advisory could then cover a real out-of-scope move. The digest now
  folds Windows line endings to Unix ones before hashing; everything else in a file -- a
  byte-order mark, a lone carriage return, a non-ASCII byte -- still counts as content, and the
  digest of a file that already uses Unix endings is unchanged. Sweeps that export their baseline
  from version control were never affected; sweeps against a hand-made copy were.
- **No assessment output moves**: no savings figure, tier, confidence or card text changes.
  Everything in this release is tooling and tests.
- **Test coverage**: gated on 7,546 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (11 added, measured against the 7,535 on v0.9.219). The
  new tests digest the same text with both line endings and require one hash, keep a
  byte-order mark, a lone carriage return and a non-ASCII byte as content, and sweep a copy of
  the release rewritten with Unix line endings against the checkout, requiring zero touched
  files and a PASS.

### v0.9.219 -- Add-on assessments stand down beside a shared-mailbox downgrade that already prices the add-on

- **Three assessments no longer book a saving that a shared-mailbox downgrade has already put
  forward.** On an active shared mailbox whose license cannot simply be removed -- over the
  50 GB an unlicensed mailbox is allowed, or with an archive in use -- the report offers a
  switch to Exchange Online Plan 2, and that figure is the whole account's licensing less the
  Plan 2 it would keep. The redundant Defender add-on assessment, the Entra ID P2 downgrade and
  the Intune Suite / Entra Suite overlap each priced one of the licenses already inside that
  figure as a separate saving, so one seat was reported twice. They now stand down on such an
  account, and only there: the standalone add-on reclaim on a regular user account whose
  matching service plan is switched off is a different finding on a different population, and
  it is unchanged. Where the downgrade itself books nothing -- Exchange Online Plan 2 carries no
  price in the list in use, or the account's licensing is no dearer than Plan 2 -- it has
  claimed nothing and all three remain on offer.
- **The downgrade itself no longer quotes a figure when the suite it would replace carries no
  price.** A handful of real license spellings -- Microsoft 365 E5 with Calling Minutes, the
  education A3 and A5 family -- are not in the price list this report costs from. On such an
  account the downgrade's figure was the co-held add-ons alone less Exchange Online Plan 2,
  which can be SMALLER than what one of those add-ons is worth on its own, and it still counted
  as having priced them: 26.88 put forward for the account while a redundant Entra ID P2 on the
  same account was worth 109.68 to reclaim. A missing price is not a price of zero, so the
  downgrade now states that the saving cannot be quantified from the current price list and asks
  for the cost to be checked, books nothing, and leaves the other assessments' own figures
  standing. Where a priced suite sits beside an unpriced one it books the priced part -- a lower
  bound on the real figure -- and says which license the figure leaves out. Where the only suite
  on such an account is unpriced and its add-on is one no other assessment covers, the account
  now shows no figure at all: the previous release's figure there was derived from the missing
  price.
- **A Teams Phone license is no longer both reclaimed and downgraded.** On a shared mailbox kept
  licensed for a legal hold that holds a standalone Teams Phone license beside a suite already
  including one, two assessments were both acting on that same license: the duplicate-license
  reclaim took it, and the Teams Phone right-sizing moved it to the cheaper shared-device plan.
  Both have been shown there for some time -- neither account's total ever exceeded what its
  licenses cost, so the duplicate claim on one license never tripped the check that watches for
  it, which is how the pair went unnoticed -- and this release's other change would have widened
  where it could happen. The right-sizing now stands down wherever the reclaim already takes the
  license, so the right-sizing's 74.40 is no longer put forward there; the account's total falls
  by that amount wherever nothing else was already holding it at what the licenses cost.
- **Measured across 19,200 synthetic seats:** 96 accounts now report less, 5,309.76 in total,
  and 6 report more, 415.20 in total. No account's figure exceeds what its licenses cost --
  before or after -- and the per-assessment breakdown over-runs an account on 1,174 seats
  instead of 1,232. The 6 that report more are accounts where the unused-calling-plan reclaim
  surfaces once the downgrade stops claiming the seat, and each lands exactly on what the
  account's licenses cost, never above. On the 24 accounts whose figures change because their
  suite is unpriced the money does not simply fall, it moves: the reclaim those accounts already
  carried is now put forward by the duplicate-coverage assessment instead -- at the same amount
  where it is an add-on, and split between that reclaim and the calling-plan one where the
  license is a Teams Phone -- and each guest account's own remaining share is re-derived from
  what is left unclaimed, falling to nothing where another assessment now claims all of it and
  rising where what remains is worth more, in which case the account's total does not change at
  all. On accounts whose suite IS priced, the three assessments named above moved, and so did
  the Teams Phone right-sizing on hold-bound shared mailboxes holding a standalone Teams Phone
  license; nothing else moved anywhere.
- **The measurement grid itself now reaches these classes.** The differential sweep that gates
  every change to a figure crosses a fixed set of synthetic accounts, and none of them held a
  regular-user shared mailbox too big to unlicense beside one of these add-ons, nor an account
  whose only suite is unpriced -- so any of these changes could have passed the gate without the
  gate having anything to say. It gains the member oversized shared-mailbox shapes, six license
  stacks that pair each add-on with the suite that covers it, two unpriced-suite stacks, a
  hold-bound member shared mailbox, the priced twin of the Teams Phone pair and a stack holding
  a priced suite beside an unpriced one, taking it to 19,200 accounts, and this release's
  figures are measured on it.
- **A disclosed consequence.** On one of these retained shared mailboxes that also has the
  add-on's matching service plan switched off somewhere on the account, the review asking which
  copy of the capability is the active one is no longer shown. The downgrade replaces the whole
  stack with Exchange Online Plan 2, so which copy is live stops being a question the reader
  has to settle before acting. Two further reviews go the same way and for the same reason: on
  a retained shared mailbox holding the Intune Suite, or Entra ID P2 with Entra ID Governance,
  beside Microsoft 365 E3, the reviews asking whether the add-on's remaining unique
  capabilities are in use are no longer shown either.
- **Test coverage**: gated on 7,535 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (16 added, measured against the 7,519 on v0.9.218).

### v0.9.218 -- A guest license assessment books what the other assessments on the same account have not

- **The guest-account assessment now states the whole-account route and books only the part of
  it no other assessment has already put forward.** It weighs two routes: removing every
  license on the account and buying the replacement the account still needs (a mailbox plan, or
  the Entra ID P1 or Defender for Office 365 P1 a policy in scope requires), or handing back
  only the licenses no other assessment has claimed. It names the better of the two, states
  what the report already shows for that account, and books the difference -- so the two
  figures together come to the route's own total and no euro is counted twice. Where what is
  already put forward is worth as much or more, nothing further is booked and the card says so
  in figures rather than hinting that a cheaper option might exist.
- **Three readings it replaces, each measured.** An account whose licenses were all claimed by
  another assessment used to put forward the account's own cost -- higher than the honest
  figure by exactly the replacement it would force, which the previous release disclosed as a
  known residue; 468 of the 16,168 measured seats now read lower, each by exactly that
  replacement's price. An account WITH a mailbox in the same position used to book nothing at
  all, because the mailbox plan is priced whether or not another assessment has claimed the
  license that supplies it; those accounts now book the route (the largest single move is
  +618.24 on a Microsoft 365 E5 seat). And a partly claimed account used to put forward only
  the leftover license, which understates the route by the claimed one.
- **Measured across 16,168 synthetic seats, on this release and the one before it:** 2,628
  seats book more (+470,442.72), 480 book less (-26,111.52), a net +444,331.20. No row books
  more than its account costs, no whole-account guest figure is anything but the account cost,
  and the per-assessment slices over-run the account on 972 seats instead of 1,440.
- **Where the money appears in the summary.** The executive summary's guest row takes its
  amount from each account's primary assessment, and on a claimed account the primary is the
  earlier one -- so that row does not move; the increase surfaces under Teams Unbundling,
  Duplicate Coverage and Frontline Right-Sizing, and the remediation plan keeps these accounts
  in the earlier assessment's package. Whether the guest row should read its own slice instead
  is a separate question.
- **Accepted consequences, disclosed rather than left to be found.** On 12 measured seats a
  Microsoft 365 F3 guest's separate downgrade to F1 (76.32) is no longer offered beside the
  guest card, which now books 55.44: the row reads 67.08 where 87.96 was available. It is kept
  under the smaller-of-two-alternatives convention, and making that downgrade's stand-down
  size-aware is filed separately. The replacement mailbox plan is still priced as Exchange
  Online Plan 1 whatever the mailbox's size, hold or archive state, so on an oversized or
  hold-bound guest shared mailbox the figure assumes a plan that could not hold it (240
  measured seats, 40.80 each) -- pre-existing, and a size-aware plan choice is filed
  separately. Two assessments that already stand down beside a booked guest review now do so
  on more accounts: an Entra ID P2 downgrade (32.76) on 32 seats, where the row still reads
  195.48 more than before, and a bundle-consolidation card that books nothing on 8. And on a
  guest shared mailbox holding a standalone Defender add-on beside Microsoft 365 E5 three
  overlapping slices now sum past the account's cost (the row itself is capped at it); the
  overlap between the shared-mailbox downgrade and the Defender card predates this change and
  is filed separately.
- **The card names both routes, in figures.** Where removing everything wins, it states that
  route's total, what the report already shows for the account and the remainder it books.
  Where handing back only the unclaimed licenses wins, it states THAT route's total beside the
  other one, so the comparison is between two totals rather than between a total and a
  remainder.
- **The data warning follows the route.** Removing every license leaves nothing that could host
  the account's files, so there the OneDrive purge warning is raised whenever the account holds
  OneDrive content. Where the route instead keeps a license another assessment has already put
  forward, that license may still host the files -- and there the warning is raised only when
  nothing left on the account would. The mailbox half stays withheld either way, because the
  replacement plan keeps the mailbox.
- **Unclaimed accounts are unchanged, and that is a test contract.** Where no other assessment
  has booked anything on the account the two routes are the same route, so every figure and
  every sentence is what it was.
- **Test coverage**: gated on 7,519 passing tests, 0 failures and 1 skipped (the opt-in Word
  path) across 34 Pester containers (15 added, measured against the 7,487 on v0.9.215).

### v0.9.217 -- Plan 2 downgrade assessments disclose the org-wide retention licensing gap

- **The Exchange Online Plan 2 right-sizing assessment now discloses the org-wide
  retention licensing gap.** When the tenant has an enabled Purview retention policy
  covering Exchange, the card notes that Exchange Online Plan 1 is not on Microsoft's
  license list for organization-wide retention policies -- Plan 2 and the Exchange Online
  Archiving add-on are. The disclosure does not change the finding's confidence: the
  evidence for the saving is unchanged, and the audit cannot see which mailboxes a
  policy covers. When retention policies could not be collected, the card says so and
  asks for a manual check rather than staying quiet, because on many tenants that
  collection is not available to the audit at all and silence there would drop the
  disclosure on exactly the runs that need it. **Teams-only or SharePoint-only
  retention never triggers the note, and no savings figure or confidence value changes
  anywhere.**
- **Why this is a licensing disclosure and not a data-loss warning.** Downgrading a
  retention-covered mailbox to Plan 1 keeps the mailbox, its contents and its hold; what it
  does not keep is a license for the retention service the mailbox still benefits from.
  Microsoft's list for organization-wide retention names Exchange Plan 2 and Exchange Online
  Archiving but not Plan 1, so the remedy is to leave the seat on Plan 2 or to plan the
  Archiving add-on alongside Plan 1 -- which is what the card now says. The earlier theory
  that the risk lay in the Recoverable Items quota does not hold: that quota is raised by
  the hold or the retention policy itself, with no license plan in the rule.
- **Retention scoped only to Teams or SharePoint stays silent, deliberately.** Microsoft
  licenses those locations on Plan-1-class seats, so raising the caveat there would accuse
  every tenant whose retention never touches a mailbox. The check reads enabled policies
  whose workload includes Exchange, never the mere existence of a policy.
- The same gap exists on other downgrade routes -- E3 to E1, a suite to a standalone Plan 1,
  a premium suite to Frontline. Those are recorded as follow-ups rather than changed here:
  whether one tenant-wide fact should print the same sentence across five assessments is a
  deliberate choice still to be made.
- **Test coverage**: gated on 7,504 passing Pester tests (14 added, measured against the
  7,490 on v0.9.216).

### v0.9.216 -- Frontline archive wording names the Exchange Online Archiving route

- **The Frontline right-sizing cards no longer call Microsoft 365 F3's archive position
  "zero archive rights."** F3 includes no archive natively, and the one card whose only
  blocker is the archive plus compliance add-on cost now names the Exchange Online
  Archiving add-on as an alternative to verify. Wording only; no figure, tier or
  confidence changes anywhere.
- **Test coverage**: gated on 7490 passing tests, 0 failures and 1 skipped (the opt-in
  Word path) across 34 Pester containers, measured against the 7487 on v0.9.215. The
  three new tests: one confirms the netting-negated card names the add-on route together
  with its price, one confirms the same card with the add-on unpriced names the route
  with no price attached, and one confirms the storage-blocked card never names the
  add-on route.

### v0.9.215 -- No personal identifiers in tracked comments

Chore: run-analysis comments across two scenario files and the scenario test suite now
describe their reference-run seats neutrally, including two test descriptions and one
fixture value. No behaviour change; test behaviour and assertions are unchanged.

- **Test coverage**: gated on 7487 passing tests, 0 failures and 1 skipped (the opt-in
  Word path) across 34 Pester containers, unchanged from the 7487 on v0.9.214
  (comment-only change).

### v0.9.214 -- Every change to a savings figure is measured across 16,168 synthetic seats before it ships

- **A differential seat sweep is now part of the definition of done for any change that
  decides a euro figure.** A new tool, Invoke-SeatSweep, runs the complete set of 165 checks
  over a grid of 16,168 synthetic seats -- 86 license stacks, 47 account shapes (licensed
  guests with and without a mailbox, with Conditional Access or Defender coverage, with a Mac
  activation, dormant, never signed in, shared-mailbox and room accounts, and non-guest
  controls), both tenant families, with and without telephony data -- on two copies of the
  audit at once: the release being changed and the change itself. It then classifies every
  difference: which rows book more or less and by how much, grouped by account shape and
  license stack; which assessments appeared, disappeared or changed a figure, tier,
  confidence, claimed license or wording, each attributed to the check that produces it; and
  whether that check is one the change touched. Five conditions fail the sweep outright: a
  row booking more than the account's annual cost, a whole-account guest figure that is not
  the annual cost, a full-removal figure newly zeroed without the marker that keeps the row
  honest (the report would otherwise read the whole annual cost from it), an assessment that
  moved although its check was not touched and runs before every touched check (so it cannot
  be a downstream effect of the change), and a check that threw on either copy (a comparison
  against a copy that threw is incomplete). A license price that moved shows up as a changed
  annual cost on every seat holding it, even where nothing books. The sweep's exit code
  carries the verdict, so a script chaining it sees a failure. Four more conditions are
  listed for review: an assessment that moved downstream
  of a touched check, which the change must explain; a per-assessment breakdown that adds
  up to more than the row it belongs to; a full-removal figure below the annual cost on a
  check other than the guest review (a retained add-on is legitimate there); and a
  license-removal claim newly booked beside another figure on the same seat, listed in the
  form the repository's same-seat guard uses to name such pairs. The report is produced by the person making the change and attached
  to the change; it is not a reviewer's tool. Every seat in the grid is synthetic.
- **The sweep reproduces the hand-built measurement it replaces.** Run on the two development
  copies that measurement was last taken on, the tool's figures match it seat for seat:
  16,168 of 16,168 seats identical on row savings, tags, breakdown, tier and category, and
  every one of the 40,990 and 38,610 individual assessments on the two sides.
- **Its own tests prove it can see a change.** They sweep the same tree twice and require
  zero differences, add a check to a copy of the release and require the sweep to report
  exactly that addition on every seat, export a baseline straight from version control, and
  keep the tool's list of removal-claim tags in lockstep with the same-seat guard so the two
  can never drift.
- **No assessment output moves**: no savings figure, tier, confidence or card text changes.
  Everything in this release is tooling and tests.
- **Test coverage**: gated on 7487 tests across 34 Pester containers, measured against the
  7411 passing on the previous release. The 76 new tests: forty-five on the comparator's
  classification and its markdown summary, ten on the grid data file, and twenty-one end
  to end across ten real sweeps.

### v0.9.213 -- Bundle consolidation is not offered beside an assessment that replaces the whole stack

- **The bundle-consolidation assessment no longer appears beside an assessment that
  already replaces or removes the whole license stack.** An account licensed a la carte --
  Office 365 E3 plus Enterprise Mobility + Security plus Windows Enterprise -- is offered a
  consolidation into a single Microsoft 365 E3 -- and the same is true in either edition,
  since the E5 version of those three licenses is offered a Microsoft 365 E5 and behaves
  identically. That offer is only meaningful while those three licenses stay on the seat.
  Two other assessments propose replacing the whole
  stack instead: an active shared mailbox inside Defender for Office 365 scope, which is
  offered a standalone Defender add-on in place of its license, and a licensed guest, who is
  offered a cheaper replacement stack. Both keep a license on the account, so neither reads
  as a full removal, and the consolidation figure was being counted on top of theirs -- one
  seat, two different destinations. The report caps a user's savings at what their licenses
  cost, so what the customer saw was the two figures adding up past that cap and being
  clamped to it: the account's whole cost, reading as though every euro on the seat were
  recoverable, when the better of the two routes recovers 96 per cent of it and the other
  92. The per-assessment breakdown printed beside that total showed both figures, so it
  summed to more than the row it belonged to. The consolidation now stands down where
  either of those figures is booked, and the whole-stack route is the one that stays.
  The same holds where the removal is complete -- a shared mailbox that is safe to
  unlicense, or a guest whose whole license goes: the consolidation used to leave a review
  card there pointing at a duplicate-license assessment the seat did not have; it now says
  nothing, because nothing is left to consolidate.
- **The standalone Windows license assessment stands down on the same two assessments, and
  on a shared mailbox being moved to Exchange Online Plan 2.** A Windows Enterprise license
  on an account that activated Office only on Mac or mobile devices is put forward for
  removal on its own. That figure was being counted beside a figure that already covered
  the same license: the shared mailbox offered the Defender add-on, the guest offered a
  cheaper stack, and -- a separate case, and true of the previous release as well -- a
  shared mailbox held over its 50 GB limit or with an active archive, which is offered
  a move to Exchange Online Plan 2 priced against everything on the account. All
  three price the whole account, this Windows license among them. On the a la carte
  stack the two figures summed to more than the licenses cost, the row was clamped
  to the account's full cost, and the breakdown beside it printed the sum. The
  Windows assessment now stands down wherever one of those three has booked a figure,
  and still fires where they keep the license and book nothing. Where the Windows
  license is a virtual-desktop-access edition the assessment booked nothing to begin
  with and only asked for the dependency to be checked; that ask goes too, because
  the license it is about is leaving the account either way.
- **The Exchange-only downgrade stands down on a licensed guest as well, and that overlap
  is older than this release.** A licensed guest who uses nothing but email was being
  offered two destinations for one seat: a cheaper replacement stack, and a standalone
  Exchange Online plan in place of the suite. On the a la carte stack that pairing is new
  here, for the same reason as the Windows one -- the consolidation used to claim the suite
  and the Exchange-only assessment stood down behind it, and with the consolidation now
  standing aside it took its place. **On an account holding a single suite the same pair
  existed BEFORE this release**, because the consolidation never applied there and nothing
  was standing the Exchange-only assessment down at all. On a Microsoft 365 E3 account
  costing 476.04 a year both assessments booked the identical 434.04 -- the suite minus a
  standalone Plan 1 either way -- so the breakdown printed 868.08 against a row clamped to
  476.04, the account's whole cost. The Exchange-only assessment now stands down wherever
  the guest replacement is booked, and the row reads that route's own figure.
- **One consequence reaches accounts where no figure was ever double-counted.** Where the
  guest assessment removes the whole stack outright rather than replacing it, the previous
  release had kept the Exchange-only card and reduced its figure instead -- and on those
  accounts the report total was never wrong, because a full removal already supersedes the
  smaller figures rather than adding to them. The card goes there too, because it was
  advice that contradicted the other assessment on the same account: it proposed keeping a
  cheaper Exchange plan on a seat whose licenses are all being handed back. Nothing a
  customer would have acted on changes value; one card stops appearing.
- **The guest assessment no longer prices a replacement mailbox plan when the licenses it
  would replace are known not to include a mailbox.** A licensed guest is offered a cheaper
  replacement stack, and on an account with a mailbox that stack included a standalone
  Exchange Online Plan 1 -- priced off the bare fact that a mailbox exists, without asking
  whether the licenses being handed back were the ones providing it. Two shapes got that
  wrong. Where another assessment already proposes swapping the account's suite, what the
  guest assessment values is the license left beside it -- a standalone Windows Enterprise
  license -- and the swap keeps the suite's mailbox, so nothing needs replacing. Where the
  account holds only a Windows license, nothing on it provides the mailbox in the first
  place. Both quoted a 42.00 a year replacement against an 83.16 a year license and booked
  41.16, and because the standalone Windows assessment stands down behind any booked guest
  figure, that understated figure was what the row kept. The guest figure now rises to the
  license's full value and the two never sum: where the suite is being swapped the row
  reads 93.48 for the swap plus 83.16 for the license left over, and on the Windows-only
  account it reads 83.16.
- **That correction applies only where the license reference can tell.** The replacement
  plan is dropped for a license the reference data positively describes as carrying no
  mailbox -- the Windows Enterprise editions, the Apps-only subscriptions, Microsoft 365 F1,
  Enterprise Mobility + Security, and any bundle whose contents are listed without an
  Exchange plan. Where the reference names a product but does not list what is inside it,
  the plan is kept and the figure is unchanged, because several such products do include a
  mailbox: Office 365 E2 and E4, the older small-business packs, the Microsoft 365 E3
  unattended license, both standalone Teams licenses, and every government, education and
  reseller-channel spelling of the enterprise suites. A guest holding one of those with a
  mailbox reads exactly as it did before -- an Office 365 E2 account, for instance, still
  shows 159.00 a year less a 42.00 replacement, or 117.00. Keeping the plan where the
  answer is not established is deliberate: dropping it raises the figure, and a figure
  should not rise because a question could not be answered.
- **On the accounts where the plan IS dropped, the assessment now reads as a full removal
  rather than a swap.** It books the license's whole value, and -- like every other
  full-removal assessment in the report -- it records which licenses that figure covers, so
  later assessments of the same account do not count the same euros again. That record is
  read by the later assessments that consult prior claims on the same account; on these
  accounts the record is new, because the assessment used to be a swap and a swap leaves a
  license behind.
- **A replacement is now priced by ONE rule, everywhere: where the licenses being handed
  back are what supplied something the account needs.** This is the substance of the guest
  changes in this release, and it replaces a rule that ran in two directions at once.
  Previously the assessment priced what the account LACKED. So a guest on Office 365 E1 with
  a mailbox and a Conditional Access policy in scope had an Entra ID P1 purchase deducted
  from its saving -- 104.40 less a 42.00 mail plan less a 76.92 Entra ID P1 goes negative, so
  the assessment booked nothing at all -- even though that E1 never provided the Entra ID P1
  and the policy gap exists whether or not the license goes. The licensing compliance
  assessment prices exactly the same 76.92 on the same account, so the purchase was both
  charged to the wrong assessment and counted twice. That account now books 62.40, the
  mailbox replacement alone, and names the compliance assessment as the place the Entra ID
  P1 is costed.
- **And in the other direction: a guest whose own license IS what provides the coverage now
  prices its replacement.** On a Microsoft 365 E3 guest in Conditional Access scope the
  suite provides the Entra ID P1 that policy needs -- and the suite is the thing being
  handed back, so removing it is exactly what creates the purchase. The assessment used to
  put the whole 476.04 forward while stating, on the same card, that a replacement would
  still have to carry Entra ID P1. It now books 399.12 and prices that replacement. Across
  the synthetic sweep 1,336 cards carried that contradiction, 88 of them on accounts where
  the replacement the card named costs MORE than the license being removed -- a Microsoft
  365 F1 at 32.76 against an Entra ID P1 at 76.92 -- and those 88 now book nothing rather
  than a license's full value.
- **A need those licenses never supplied is stated, not deducted.** For Conditional Access
  the card names the licensing compliance assessment, which prices that gap on the same
  account. For Defender it names the requirement itself, because the compliance assessment
  does not raise a Defender gap for guest accounts at all, so pointing at it would send the
  reader to a figure that is not there. A guest on Office 365 E1 plus a Windows license with
  both a Conditional Access and a Defender policy in scope reads 145.56 -- its 187.56 cost
  less the mail plan it really does depend on -- where the previous release deducted all
  three legs and booked 47.88.
- **Where nothing on the seat provides what the account needs, the whole stack is put
  forward for removal and the requirement is stated beside it.** A guest whose entire
  license stack is a Windows Enterprise subscription, with a mailbox that stack does not
  license and a Conditional Access policy in scope, was offered Entra ID P1 as a replacement
  for an operating-system license: 6.24 a year booked against an 83.16 license, and because
  it was a booked figure it displaced the 83.16 Windows removal behind it. It now reads
  83.16, its own cost. An Office 365 E4 account at 276.00 in Conditional Access scope reads
  276.00 for the same reason, where the previous release booked 199.08. Neither product
  provides Entra ID P1, so neither purchase belongs to this assessment.
- **The one place the previous figure survives is an account whose licenses another
  assessment has ALREADY claimed in full, and it is disclosed rather than tidied away.**
  Where a swap or downgrade assessment has claimed every priced license on the seat, there
  is nothing left for this assessment to value against -- the licenses are priced at their
  own full cost by the assessment that claimed them -- so removing the account's licenses
  outright is still a separate, larger finding but cannot be netted. It is therefore put
  forward at the account's own cost, without the replacement deducted -- unless that replacement would cost as much as the
  license or more, where nothing is put forward and the card names the price gap instead (a
  Microsoft 365 F1 guest in Conditional Access scope, 32.76 a year against an Entra ID P1 at
  76.92, read 32.76 at full cost before this correction). Just under that threshold the
  figure put forward is still the account's cost, above the honest figure by the replacement's
  price; that residue is named in the code and is the subject of a filed follow-up. An Office 365 E3
  guest in Conditional Access scope whose suite is being swapped for its no-Teams edition
  reads 330.96, and a Microsoft 365 E3 one reads 476.04 -- the previous release booked
  nothing on both. On the Microsoft 365 E3 account the card states plainly that a
  replacement would still have to carry Entra ID P1, which is the honest reading there and
  the only place in the report it now appears.
- **A coverage the license reference does not itemise is no longer read as coverage the
  account does not have.** The check for "does anything on this seat provide what the
  account depends on" read one source: the reference's per-product capability summary. That
  summary answers for every product with a row and reports the same thing for a product it
  has never profiled as for one that genuinely provides nothing. On a guest holding
  Microsoft 365 F1 plus the frontline security and compliance add-on, with no mailbox and a
  Defender for Office 365 policy in scope, the add-on's own contents list Defender for
  Office 365 P1 while the summary has no row for it at all -- so the assessment concluded
  the coverage was not provided, put the whole 212.76 forward for removal, and told the
  reader in as many words that the licenses held on the account do not supply it. The
  question is now answered from the license's own contents as well, and only the plans the
  tenant has actually enabled count, so a service switched off inside a suite is still not
  coverage. That account reads 192.00 -- its cost less the 20.76 replacement. Three
  products in the whole reference are in that position for Defender or Entra ID P1, two of
  them priced; all three are now read correctly. Its sibling, the Defender suite for
  frontline workers, DOES have a summary row and was answered correctly all along -- and
  under the one replacement rule the two now agree in the figure as well as the answer,
  because a coverage the license provides is a coverage its removal has to replace: that
  account reads 84.00, its 104.76 cost less the same 20.76, where the previous release put
  the whole 104.76 forward.
- **The mailbox question is asked only of accounts that have a mailbox.** A guest with no
  mailbox, in Conditional Access scope, holding an Exchange Online Kiosk plan beside a
  Windows Enterprise license was offered Entra ID P1 in place of an operating-system license
  and an unused mail plan: 27.00 booked against a 103.92 stack, and because it was a booked
  figure it displaced the 83.16 Windows removal behind it. Nothing on that account provides
  Entra ID P1 and the account has no mailbox to replace, so nothing is bought in exchange
  and the stack is put forward whole. Those accounts read their own cost -- 103.92, 125.16
  and 165.96 on the three Exchange plans -- above what the report reached before.
- **The same rule applies to the license LEFT on a seat another assessment has partly
  claimed.** On a guest holding Office 365 E3 plus Enterprise Mobility + Security, with a
  Conditional Access policy in scope and the suite claimed by a swap assessment, what this
  assessment hands back is the Enterprise Mobility + Security license -- and that is
  precisely what provides the Entra ID P1 the policy needs, since Office 365 E3 provides
  none. The previous release put the whole account, 462.00, forward for removal and dropped
  the "requires Entra ID P1" note from its own summary because the account does hold one
  today; the row read 462.00. It now prices the replacement against exactly the license being
  handed back and books 54.12, with the row at 147.60 -- the swap's 93.48 plus this
  assessment's 54.12, which covers different licenses and sums exactly. Where the leftover
  license provides nothing -- a Windows Enterprise subscription, for instance -- no
  replacement is priced.
- **A guest shared mailbox whose license another assessment already prices is left to that
  assessment.** The shared-mailbox assessment runs first and owns that seat's license
  question, whether it removes the license outright or swaps it for a standalone Defender
  add-on. A guest shared mailbox produced both cards, and the guest card's whole-account
  figure sat beside a figure for the same action. It now stands down wherever the
  shared-mailbox assessment books a saving. Where that assessment keeps the license and
  books nothing -- an account on hold, one over its 50 GB limit, one with an active archive,
  or one whose whole cost the Defender add-on it is offered would consume -- the guest
  question is still open and the guest assessment still runs. Several other assessments
  already stand down on the same signal for the same reason.
- **Three classes of account now read LESS than the previous release, and each is the
  intended answer rather than a side effect.** First, a guest whose own license provides the
  coverage its policies need: the replacement is now deducted, so a Microsoft 365 E3 in
  Conditional Access scope reads 399.12 instead of 476.04, an Enterprise Mobility + Security
  account 54.12 instead of 89.04, and an identity-protection add-on 27.12 instead of 82.80.
  Second, a guest holding a standalone Exchange plan beside a Windows Enterprise license:
  it genuinely does depend on that Exchange plan for its mailbox, so a replacement mail plan
  is priced and the difference booked -- 61.92 on a Kiosk-plus-Windows account, 123.96 on a
  Plan 2 one -- while the Windows license on its own would have been put forward at 83.16.
  Where the guest figure is the smaller of the two, as on the Kiosk account, that is the one
  the report keeps, because both are real routes off one account; on the Plan 2 account the
  guest figure is the larger and nothing is given up. The same two stacks WITH a Conditional
  Access policy in scope join that class here: they used to book nothing, so the 83.16
  Windows removal stood, and they now book the mail-plan difference instead -- 83.16 down to
  61.92 on the Kiosk account. Third, and the largest of the three: a guest whose stack provides the coverage but
  whose LEFTOVER license does not, on an account another assessment has partly claimed. A
  Microsoft 365 E3 plus a Windows license in Conditional Access scope, with the suite claimed
  by a swap, used to be put forward whole at 559.20; the suite is what provides the Entra ID
  P1, so the account is a replacement rather than a removal, and what this assessment hands
  back is the Windows license alone -- 83.16, with the row at 122.04 alongside the swap's
  38.88. Across the synthetic sweep 348 accounts move that way, 85,442.40 a year of reported
  saving withdrawn. The alternative was to keep putting the account forward whole while
  stating on the same card that a replacement would still be needed, which is the
  contradiction this release exists to remove; measured, that reading leaves 868 such cards
  standing. Every one of these three is an under-statement rather than an over-statement,
  which is the direction the report takes wherever a figure is uncertain.
- **On the retained runs no figure moves, and one duplicate line goes.** Across the 31
  retained runs, 68,381 rows, no account holds a standalone Windows license at all, and
  every one of the 36 guest findings sits on a lone Office 365 E1 with no mailbox, no
  Conditional Access policy and no Defender policy in scope. Eighteen of those 36 carry a
  dormant-account finding as well, and both assessments were putting the same 104.40 license
  forward at its full cost: the row was right, because a full removal supersedes rather than
  adds, but the per-assessment breakdown beside it printed 104.40 twice on the fourteen runs
  that carry that column, 208.80 against a 104.40 account. The guest assessment now stands down where another assessment already
  proposes removing the same licenses and says so on its card. All 36 row totals are
  unchanged at 104.40. The other corrections in this release are measured on the sweep of
  synthetic accounts that gates it -- 16,168 of them -- built to hold the license
  combinations a real tenant may hold but these runs happen not to.
- **An assessment that keeps the license and books nothing still leaves the consolidation
  on the table.** A shared mailbox that is on hold, over its 50 GB limit, has an active
  archive, or whose size this run could not measure is told to keep its license and books
  no saving; a guest whose replacement stack is not actually cheaper books none either.
  Those accounts still get the consolidation assessed, because nothing has been taken away
  from the seat.
- **No figure on the reference run moves for the three stand-downs.** That run contains no
  bundle-consolidation finding, no standalone-Windows finding and no Exchange-only downgrade at all -- none of
  the three appears on any of the 31 retained runs, re-checked for this release -- so all
  three changes are guards against a shape the run does not hold rather than corrections
  to a number already reported. The guest assessment they defer to does occur on retained
  runs, which is what makes the pairing reachable rather than hypothetical.
- **A replacement card now warns about OneDrive content that no replacement plan would host.**
  Where the guest card proposes swapping the license for a mailbox plan or a policy add-on,
  none of those plans licenses OneDrive, so the card carries the same data-at-risk warning
  the removal cards carry, naming the OneDrive size, whenever the account holds OneDrive
  content and no license that stays on the seat hosts it. The swap card had assumed the seat
  kept a license that hosts the data; the mailbox stays, on the replacement plan or on a
  license another assessment keeps on the account, so the
  warning names OneDrive only. No figure moves.
- **Test coverage**: gated on 7411 passing tests, 0 failures and 1 skipped (the opt-in Word
  refresh path) across 33 Pester containers, measured against the 7281 passing on the
  previous release. The 130 new tests cover all three stand-downs and the pricing
  corrections. For the
  consolidation: the two account shapes measured end to end, from the assessments through
  to the row total and its per-assessment breakdown, plus the same two run through every
  check the product has -- which is what proves the shape occurs in practice and not only
  in a two-check chain; controls proving the consolidation is still assessed when the other
  assessment keeps the license, books nothing, or is absent altogether, including one on a
  mailbox held over its limit where the review card is expected to stay; the figures derived
  from the live price list with their arithmetic stated; and a source guard that the
  stand-down keeps covering the E5 version of the same stack. For the Windows license: all
  four account shapes it must stand down on, both row totals, a control showing it still
  books on its own, a control showing a claim on a different license leaves it alone, and a
  source guard on where each of the two checks has to sit. The cross-check that looks for
  two incompatible actions on one account gained this stack, a second stack on which the
  Windows figure actually books, and three seat shapes carrying app activations -- it had
  none before, so no check that reads activation data could fire inside it at all, which is
  how the Windows pairs walked past it. For the Exchange-only downgrade: both account
  shapes -- the a la carte stack and the single suite -- through to their row totals and
  breakdowns, a third shape where a Conditional Access policy makes the guest figure
  smaller and the stand-down still holds, the same seat run through every check the product
  has, a control on an Office 365 E1 account where the replacement stack costs more than
  the license it replaces so the guest assessment books nothing and the downgrade correctly
  stays, a control showing a booked claim of another kind leaves it alone, and a recorded
  fact about why the pair stayed hidden: on an account whose Teams plan is entitled, the
  Teams-unbundling assessment claims the suite first and the downgrade was already standing
  down behind it. The cross-check gained that email-only guest shape in both its plain and
  Conditional-Access forms, and its non-vacuity floor -- which fails a shape that books
  nothing anywhere -- now names every shape either of these two releases added, rather than
  only the earlier batch's three. For the two pricing corrections: both mailbox shapes --
  the leftover license beside a swapped suite, and the Windows-only account -- each through
  to its row total and per-assessment breakdown, and each also run through every check the
  product has; four controls where the replaced licenses DO include a mailbox and the
  replacement plan must still be priced (an Office 365 E1 account, the same account with a
  Conditional Access policy and a Defender policy in scope, and the a la carte trio); a
  control that an unrecognised license spelling still keeps the replacement plan, since a
  product the catalogue has never seen might carry a mailbox and an unknown must never be
  what raises a figure; and, for the compliance legs, the exact account the sweep measured
  the regression on plus an Office 365 E1 account where both legs are live at once, so each
  is separately falsifiable -- both asserting that the dependency itself is still disclosed
  while only its price leaves. A new reference check answers the mailbox question in
  three states rather than two -- included, not included, or not established -- and has
  sixteen tests of its own: one per rule against a real product, a guard that every
  Windows edition reads as carrying no mailbox so the list stays the single place that
  says so, the whole not-established class named product by product, and a census over
  the entire reference proving all three answers occur and that the "not included"
  answer stays a small, evidenced set. Twenty more cover the guest assessment itself:
  every priced product in the not-established class driven end to end to its figure, an
  account whose licenses are all claimed elsewhere keeping its replacement plan, the
  swap-versus-removal distinction with the row total either way, the Windows-only
  account with and without a policy in scope and its row through every check the product
  has, the data warning with a control on either side of it, the naming of the paid
  license only, and the sentence that renders when there is no license left to name.
  Eleven more cover the swap-or-removal decision itself: the account whose replacement
  plan is decided from the whole account rather than from what is left of it, with its row
  total either way; the mirror seat where the account really does depend on a license being
  handed back and the replacement plan stays; the account whose licenses are all claimed
  elsewhere and which books nothing; the unpriced unclassifiable license beside a Windows
  one, with a control on the priced version of the same shape where the figure must NOT
  rise; the two sentences that name what the account needs, each with the other absent; and
  a census of the license reference on both of the two bases the review passes counted, so
  the numbers quoted in the code carry their basis. The cross-check that looks for two
  incompatible actions on one account gained a mailbox-less guest in Conditional Access
  scope -- an account shape it could not build at all, since every seat it made had a
  mailbox -- and a new invariant checked on every seat it visits: a full-removal guest
  figure must be the account's whole cost, which is what makes it safe to sit beside
  another assessment rather than being summed with it.
  Thirteen more cover the corrections above: the account whose add-on the reference cannot
  profile and the sibling that it can, driven to their figures either way; the one priced
  product in the whole reference that is in the same position for Entra ID P1; the
  mailbox-less account holding an Exchange plan, through to its row total, with the same
  stack WITH a mailbox as its control and the unclassifiable-license case restated as the
  other side of the same rule; the leftover license that provides the coverage, with its row
  total, its Defender twin, and a control where the leftover provides nothing; the account
  whose replacement is priced against a leftover and must therefore not read as a full
  removal; and both directions of the shared-mailbox stand-down, with a Tier-2 control that
  the guest finding survives an assessment which keeps the license. The cross-check that
  looks for two incompatible actions on one account gained three inputs: a license stack the
  reference positively says carries no mailbox -- which is what lets the guest assessment
  reach its whole-account route on every guest shape at once, a route none of its seats
  could reach before; a second stack that pairs the guest assessment with the
  standalone-Teams one, whose two directions are recorded on its allow-list with the reason
  each is safe; and a guest shared mailbox inside Defender scope, which is the arm of the
  shared-mailbox assessment that leaves a license on the seat -- without it, deleting the
  new stand-down changed nothing inside that cross-check and the pair was guarded by
  silence. Every figure is derived from the live price list with its arithmetic stated, and
  each guard was checked by breaking it: reverting any one of them turns a named subset of
  these tests red, forty-four such reversals run for this release.
  For the one replacement model: the account whose own license supplies the coverage, with
  its figure and the sentence it no longer prints; the two spellings whose replacement costs
  more than they do, which must book nothing rather than their full value; the two
  arithmetic sizes of a supplied capability, one leg and two; the account holding a
  standalone Exchange plan beside a Windows license, driven through both assessments and the
  row total, where the guest figure now lands exactly on the reclaim it stands down; the
  lane split run through every check the product has, so the guest figure and the compliance
  figure are measured on one row rather than asserted about each other; the fully-claimed
  supersede on a stack that supplies nothing and on one that does, the second being the one
  place the previous figure survives; the guard that stops a second whole-stack figure
  appearing beside an assessment that already removes the same licenses, with a control
  showing the same account still books on its own; and a source guard that the machinery the
  model replaced is gone and cannot return unnoticed. Six of the forty-one reversals are
  this round's: forcing the supply answer to always-yes turns 30 tests red, to always-no 20,
  restoring the old "buy what is missing" leg 25, dropping the fully-claimed supersede 3,
  dropping the new guard 1, and reverting the swap-or-removal decision to the previous
  release's form 13. Eight more cover the ninth round: the price-inverted
  replacement that must book nothing whether or not another assessment has claimed the
  license (five: the refused seat, its unclaimed twin, the control that pins the residue
  described above, the equal-price boundary and an unpriceable replacement) and the
  OneDrive warning on a replacement (three, two of them controls), with three reversals
  of their own.

### v0.9.212 -- Each license-removal assessment now records which licenses it claims

- **Every assessment that recommends taking a license away records the licenses that
  figure covers.** Nineteen such assessments across six checks -- disabled accounts,
  active and disabled shared mailboxes, never-signed-in and dormant accounts, automation
  and dormant-admin accounts, zero-activity and abandoned-device accounts, and licensed
  guests -- now name the paid licenses their figure would release. Free co-held
  entitlements are excluded, because the figure never priced them; unpriced licenses are
  included, because unpriced means the price is unknown rather than nothing, and the
  removal still takes the license away. **No row total, tier or confidence value changes
  anywhere.** Three assessments do change a figure of their own, and the reference run
  contains none of the accounts they change it on. Where a licensed guest or an active
  shared mailbox already has its license booked for removal, the bundle-consolidation and
  standalone-Exchange assessments no longer book a second figure for licenses that removal
  already takes away; and where the guest's account is also dormant, has never signed in,
  or is a shared mailbox, the guest review now books nothing of its own. Each of those
  cards says so in its own words. Before this release they carried a second figure the row
  total had been discarding anyway: the report resolves a user's savings by replacing the
  sum of the right-sizing figures with the largest full-removal figure, so only the removal
  figure ever reached the total, while the per-assessment breakdown printed beside it could
  add up to more than the row it belonged to. That replacement rule is only sound while a
  removal takes the whole stack; recording the claim is what will let a future
  partial-removal figure coexist with unrelated right-sizing figures instead of
  discarding them.
- **A withheld figure no longer leaves a claim behind.** When an account holds a
  telephony license whose use this run could not measure, the dormant and
  never-signed-in assessments withdraw their savings figure and say why. That withdrawal
  now takes the license record with it, so a card that books nothing is never read as
  having spoken for the seat. The same account with a real call log keeps both.
- Right-sizing assessments record nothing, deliberately. The zero-activity check reports
  a difference between two licenses rather than a license to release, and naming licenses
  there would restate that difference as a claim on the whole seat.
- Three checks needed no change: the standalone Teams and standalone Exchange assessments
  already recorded the single license they price, and the unlicensed-data check has no
  license to claim. All three are now pinned so they cannot drift out.
- One other wording was watched for and did not shift: the Intune shelfware assessment
  describes which co-held license still supplies a capability, and it reads these same
  claim records. Measured over 728 reference seats it does not shift -- it requires the
  record to sit under a duplicate-license or downgrade heading, which none of these
  produce.
- **Test coverage**: gated on 7281 tests across 33 Pester containers, measured against the
  7199 passing on the previous release. The 82 new tests: eleven for the new paid-stack helper, nineteen
  per-assessment tests carrying figures measured before and after the change, twenty-one
  controls covering every arm that keeps a license on the seat, books nothing, or has its
  figure withdrawn, a sweep over every shape these checks fire on asserting that none
  records a claim without a figure, a guard that every finding in a full-removal
  check writes its own tier rather than inheriting it, and twenty-three covering the seven
  accounts where a second figure is now withdrawn -- each measured both with and without
  the record, so the change is pinned in both directions -- plus three seat shapes added to
  the cross-check that looks for two incompatible actions on one account.

### v0.9.211 -- Three presentation fixes from a read of one v0.9.207 card

- **Two assessments on one row no longer say the same thing three times.** A shared mailbox
  with an active in-place archive received two cards: one stating that the mailbox is under
  50 GB but has an active archive, that removing the license would disable it, and that
  either Exchange Online Plan 2 or Exchange Online Plan 1 plus the Archiving add-on would
  keep it -- with both prices. The second card then repeated the archive fact twice more and
  named Plan 2 a second time. The second card now adds only the two things the first cannot
  know: which of those options its own savings figure is priced on, and that a license
  therefore stays on the account, so the change is a switch rather than a reclaim. It also
  names, in one clause and without a second price, that the cheaper Plan 1 plus Archiving
  combination the other card offers would save slightly more. Where the mailbox is over
  50 GB instead, that clause is absent -- the options named there are Plan 2 or an E3/E5
  suite, and neither is cheaper. The savings figure, its tier and its confidence are
  unchanged on every shape, and a mailbox with no such second assessment reads exactly as
  before.
- **The Power BI activity block is gone from accounts that hold no Power BI license and
  recorded no activity.** The per-user detail view on both dashboards printed "Role: no
  activity recorded / Events recorded: 0" for a shared mailbox on Business Premium -- a
  license that includes no Power BI Pro. That pair is what every account without Power BI
  looks like, so on those accounts it said nothing and sat beside the assessment as noise.
  The report now carries the account's Power BI entitlement as its own fact, and the block
  is shown only where it is evidence: a Power BI Pro holder with no recorded activity (the
  finding behind an unused-license assessment), any account with recorded activity
  (including one with no license, which is its own compliance finding), and any account
  whose entitlement -- or whose role in the activity log -- could not be determined. An
  undetermined entitlement, a role the log recorded but could not classify, and a report
  produced before this release all keep the block -- nothing is hidden on the strength of a
  question the audit could not answer. (An activity log that was not collected at all
  still hides the block, as it has since v0.9.202: without the log there is no activity
  fact to show.)
- **A new report column: Power BI Entitlement.** The per-user CSV gains a 104th column
  reading Yes, No or Unknown for whether the account holds Power BI Pro rights, derived from
  the assigned licenses through the same catalogue check the unlicensed-consumer assessment
  uses. It is filled for every account, whether or not the Power BI activity log was
  collected.
- **Two dashboard tiles name the finding rather than the data source.** The Power BI tile
  subtitles read "Power BI Pro right-sizing" and "Premium Per User right-sizing" in place of
  "... right-sized from the activity log". Where the evidence came from is already explained
  in the Assessment Guide entry behind each tile.
- **Test coverage**: gated on 7199 tests across 33 Pester containers, measured against the
  7142 passing on the previous release.

### v0.9.210 -- A license the report says to take away is no longer also downgraded

- **A booked shared-mailbox conversion now stands down every downgrade and swap on the
  seat.** A receive-only mailbox already booked for conversion to an unlicensed shared
  mailbox -- which takes the license away entirely -- was still being offered a cheaper plan
  for that same license: the E3-to-E1 downgrade, the duplicate-license reclaim, the idle
  add-on reclaim, the E5 voice swap, the audio conferencing swap, the Entra ID P2
  downgrade, the calling-plan reclaim, the bundle consolidation, the cross-family arbitrage
  downgrades, the bundle opportunity, the standalone Exchange swap and the redundant
  archive add-on. 12 checks now name that claim directly and a further 23 inherit it
  through the shared removal-claim check. On a Microsoft 365 E3 seat costing EUR 476.04 a
  year the conversion booked the whole license and the E1 downgrade added EUR 371.64
  beside it. The
  previous release closed two of these cards; a sweep of every seat shape against every
  license stack found the rest. Only a conversion the report can actually cost takes those
  options away. A conversion that is genuinely blocked -- an archive to preserve, or a
  mailbox too large to convert free of charge -- keeps them open, and so does one whose
  figure had to be withheld: where an account holds a phone license and the call records
  were never collected, the conversion cannot be costed, so it books nothing and the
  alternatives stay on the report with their own figures. Those alternatives are safe on
  exactly that shape, because each keeps the phone license the open question is about. The
  one exception is the switch to a no-Teams suite, which is withheld either way -- that is
  the single change that cannot be recommended while "is there a live phone line here" is
  unanswered.
- **A shared mailbox whose license is being removed no longer also collects add-on and swap
  cards.** Where the report already recommends removing a shared mailbox's license outright,
  an idle Visio, Project or Power BI add-on on the same account was booked again on top --
  EUR 104.40 a year for the Visio add-on on a EUR 632.04 stack already recommended for
  removal. The E5 voice swap, the Entra ID P2 downgrade and the redundant Defender add-on
  reclaim did the same, as did the Entra and Intune Suite consolidations and the redundant
  Power BI Pro reclaim. A mailbox whose license must be RETAINED (a hold, an active archive,
  or a mailbox over the free 50 GB conversion ceiling) keeps every one of those cards: the
  license stays, so an unused add-on on it is still genuinely reclaimable.
- **A licensed guest is assessed once, by the guest review.** The no-activity check was
  right-sizing a guest's license -- proposing a cheaper plan -- while the guest review on
  the same row said the guest should not hold a paid license at all, and the right-size
  figure replaced the row total, so the weaker of the two claims won the row. Licensed
  guests now go to the guest review, and the 14 checks that run after it stand down when it
  books a figure: the Business Standard and Business Premium downgrades, the three
  cross-family arbitrage routes, the Entra ID P2 downgrade, the redundant
  archive add-on, E3-to-E1, F3-to-F1, the E5 voice and audio conferencing swaps, the bundle
  opportunity, the idle Cloud PC assessment, the standalone Exchange reclaim, the Exchange
  Kiosk downgrade, and the Entra and Intune Suite consolidations. On a Business Standard
  guest that pairing was EUR 110.88 plus EUR 76.44 against a EUR 152.88 license; on a
  guest holding a
  standalone Exchange plan the reclaim alone showed EUR 82.80 against an EUR 82.80 license
  while the guest review showed EUR 40.80 beside it. Where the guest review books nothing --
  a free license, or a dependency it could not price -- every one of those cards stays.
- **A guest whose license is being removed is warned about the data that goes with it.** The
  no-activity check carries a data-at-risk warning for accounts holding a mailbox or
  OneDrive, and handing licensed guests to the guest review took that warning away with
  them. The guest review's own removal cards now carry it: the content and its size, the
  instruction to back up or migrate first, and the unlicensed-OneDrive deadlines (read-only
  after 60 days, archived at 93). It appears only where the account actually holds data, and
  only on the cards that remove the license outright -- a card that moves the guest to a
  cheaper license leaves the data in place and says nothing about it.
- **A compliance purchase is no longer priced for a seat being unlicensed.** On a seat whose
  license a shared-mailbox conversion already claims, the Conditional Access gap no longer
  quotes an Entra ID P1 purchase (EUR 76.92 a year on a standalone Exchange seat). The gap
  itself is still reported, with the existing sentence explaining that removing the account
  from the policy is the realistic step for a license being reclaimed.
- **A mailbox with no email at all is no longer offered a smaller mailbox plan.** The
  Exchange Kiosk downgrade is for someone who reads their mail in the browser, and it was
  also firing where the reports showed no email activity whatsoever -- alongside the card
  that recommends removing the same Exchange plan outright, so one seat carried both
  "shrink this plan" and "remove this plan" and the savings breakdown listed both figures.
  No email is not browser-only use, so the downgrade no longer applies there and the
  removal card stands alone. The Kiosk figure disappears from those seats. Where the
  Exchange plan is the account's only paid license the account total is unchanged, because
  the removal card supersedes the smaller figure anyway; where the plan is held beside
  another license the removal is one of several figures that add up, so the Kiosk amount
  leaves the total as well (EUR 118.68 to EUR 97.44 on an Exchange plan held with the
  desktop apps). A mailbox with any send, receive or read activity is unaffected.
- **The switch to a standalone Exchange plan is withheld on an unresolved phone line, like
  the no-Teams switch.** That swap removes Teams, so where an account holds a phone license
  and the call records were never collected it now stands down for the stated reason rather
  than by accident -- the same treatment the no-Teams switch already had.
- **What deliberately did not change.** The guest review still nets findings raised BEFORE
  it out of its own figure and names the excluded license on the card, so the frontline
  downgrade, the duplicate reclaim, the idle add-on reclaim, the no-Teams switch, the
  Copilot reclaim and the calling-plan reclaim all keep firing alongside it without
  double-counting. The archive add-on beside a right-sized license also keeps its card: that
  account keeps a cheaper license, and its mailbox archive is still separately reclaimable.
  Two reclaims naming different licenses on one account are also left alone -- a standalone
  Exchange plan and an unused Visio add-on are two separate products, and reporting both is
  correct.
- **Test coverage**: gated on 7142 tests across 33 Pester containers, measured against the
  7071 passing on the previous release.

### v0.9.209 -- The Node test suite for the two Word generators runs with the rest of the gate

- **The Node tests now actually run.** The two Word-document generators -- the assessment
  report and the remediation proposal -- have a 184-test Node suite covering their payload
  validation, their pure helpers, and the text that really lands in the .docx. It had no
  tracked entry point: its only runner lived in a file that is not distributed, so a fresh
  checkout ran none of it and the local Pester run, the only gate this repo has, never saw
  it. A new Pester container runs each of the five Node test files, reads the pass/fail
  summary back, and fails if a file reports a failure, reports no passes at all, or hangs.
  Where Node or the docx package is absent the suite is skipped with one warning naming
  what to install -- never silently passed.
- **A test that could only pass by accident now passes on purpose.** The check that the
  .docx reader rejects a file that is not a .docx read a file which is not distributed with
  the repo, so on a fresh checkout it failed with "file not found" instead of testing the
  reader at all. It now writes its own fixture.
- **A missing docx install now reads as a missing install.** Without that package neither
  generator can start, so every test that runs one failed with an opaque
  module-resolution dump that looked exactly like a regression in the generators
  themselves. The harness checks once, up front, and names the package to install.
- **The reader the tests assert on reads the whole document.** It read the document body
  only, so a test asserting an amount is absent "from the whole document" never covered the
  header and footer, which both generators do emit. It now reads those too, rejects a
  corrupt or ZIP64 archive instead of returning arbitrary bytes, checks the decompressed
  size against the archive's own record, and no longer decodes an escaped ampersand twice
  (text containing "&lt;" was being reported as markup).
- **Four guards were narrowed or given a positive twin.** The euro-formatting tests that
  need a full-ICU build of Node are skipped with a stated reason on a build without one,
  rather than failing, and locale-independent twins run everywhere; a guard that accepted
  any of three error messages now pins the one it actually throws; the whitespace-padded
  Purview row is asserted to reach the page, not merely to avoid the gap note; and the
  "never write into the repository" check compares Windows paths case-insensitively, so it
  can fail as intended.
- **The suite follows v0.9.208 where that release moved code.** v0.9.208 lifted the
  image-type helper out of both generators into the shared house-template module, so
  three of the five Node test files could no longer find it. They now read it from its
  new home, and the guard that used to compare the two copies for drift is replaced by
  one that pins the consolidation itself -- the two customer documents can no longer
  disagree about image type, so the old guard had nothing left to defend. Every other
  extracted helper was checked against the v0.9.208 sources and is byte-identical.
- **The archive reader now verifies the CRC of what it read**, so corruption that keeps
  the original length is caught instead of reaching the assertions as though the writer
  had produced it, and it no longer mistakes those four signature bytes appearing inside
  a ZIP comment for the archive's own end record.
- **The wrapper is honest about its own prerequisites.** A machine without Node now
  skips the probe guard instead of failing it, matching the rest of the file; the guard
  that checked the docx probe against itself now checks it against a real require(); a
  run that times out reports whatever the child printed instead of nothing at all; and
  a machine that builds the deliverables must have the full-ICU Node data the proposal's
  euro formatting depends on -- that one FAILS rather than skipping, because a
  small-ICU build ships the wrong thousands separator to the customer.
- **A proposal built from a payload with a missing or impossible amount is now refused,
  not rendered as EUR 0.** This is the one change in this release a customer could see.
  The proposal generator formats every euro figure through a guard that turns anything
  unusable into zero -- correct for the arithmetic it performs on figures that the audit has
  already produced, but it also meant an amount simply ABSENT from the payload reached
  the page as "EUR 0", with the run reporting success. That is the reverse of the rule
  this tool follows everywhere else: something unmeasured is not zero. The payload check
  now refuses a plan in which any package or total amount is missing, is not a real
  number, or is negative -- every work package's savings and user count, every compliance
  package's cost and user count, every row of the unplanned appendix, and the run totals
  -- and it refuses a malformed row outright instead of printing it as a blank line. It
  names the exact field and writes no document. A genuine zero still renders: a tenant
  with nothing recoverable is a legitimate result, and a run that reports one is not a
  failed run. Nothing the audit itself produces can trip any of this; it catches a broken
  hand-off, which is what it is there for.
- **No assessment output moves**: no savings figure, tier, confidence or card text
  changes. Everything else in this release is test-side.
- **Test coverage**: gated on 7071 tests across 33 Pester containers, measured against
  the 7059 passing on the previous release. The Node suite is now 184 tests, up from the
  142 (of which 141 passed) it carried while it was untracked and unreviewed.

### v0.9.208 -- The Word deliverables render in the house document template

- **Both Word documents now carry the house document template's own design.** The
  assessment report and the remediation proposal used to paint their own look: purple
  headings, tinted table headers, a text-only footer and, on any machine where the two
  brand images were absent, no logo at all. They now render in the template value for
  value: A4 with 2.5 cm margins, Axiforma body text at 10pt in the template's text colour
  with Axiforma SemiBold headings, headings numbered 1 / 1.1 / 1.1.1, plain 0.5pt grid
  tables with a bold first row, dash bullets, the colour bar and the watermark on the
  cover, the logo strip on every following page, and a "page / total" footer carrying the
  document's date (the report date on the assessment, the proposal's own date on the
  proposal). The template primitives live in one shared module, `docx-brand.js`, and the
  two documents' style and numbering parts are held byte-identical by test.
- **The cover follows the template's composition.** The document name in the template's
  Title style, "Prepared for" and the date beneath it, the identity block (the
  organisation, plus the consultant's name, and role beneath it, when
  `LOA-Engagement.json` carries `ConsultantName` and optionally `ConsultantRole`) and a
  "Classification: Confidential" line. A Table of Contents page follows; "About This
  Assessment" and "Disclaimer" became numbered sections so they appear in it.
- **Nothing in the file says the document was generated.** After the document is written,
  Word itself refreshes and re-saves it where Word is installed: the Table of Contents is
  filled, so no update prompt appears on first open, and the application, author and
  last-editor properties are Word's own. Without Word the document still stands, and Word
  fills the contents when it is first opened. The document properties name the consultant
  (or the organisation) as author, the proposal cover carries its date as a plain line,
  and the introduction no longer refers to "this tool".
- **Headline figures keep their emphasis inside the template palette.** The annual-spend,
  optimisation-potential, Copilot and compliance-cost callouts are bordered boxes; savings
  figures are bold accent purple, spend and cost figures bold text, and the pink cost colour
  and the purple tints are gone. Body text is one size, and notes are italic. A compliance
  figure is reported even when the spend figures are absent.
- **Artwork is looked for by the template's own file names** in the `assets` folder
  (`header-allpages.jpg`, `header-frontpage.jpg`, `footer-frontpage.jpg`). A missing or
  unreadable file prints a warning naming the expected path and the document still renders,
  never silently unbranded. `-LogoPath` keeps working and now sets the cover watermark; an
  image of another shape is fitted to the slot width at its own proportions with its bottom
  edge kept in place, and the fit is reported, so nothing is ever stretched.
- **Three deliberate departures from a byte copy of the template**: the footer date is the
  document's date rather than a live date field (a deliverable's date must not change every
  time it is opened); the Table of Contents sits on its own page, since the documents run
  to ten pages and more and the cover watermark occupies the bottom third of page one; and
  fonts are named, not embedded, exactly as in the template.
- **Test coverage**: gated on 7059 tests across 32 Pester containers (the new
  `tests/DocxBrand.Tests.ps1` asserts on the rendered documents' own parts: styles,
  numbering, section geometry, header and footer artwork, cover, Table of Contents, document
  properties, wording; `tests/DocxFinalize.Tests.ps1` covers the Word refresh contract),
  measured against the 6974 passing on the previous release.

### v0.9.207 -- Three card-ranking fixes from the second v0.9.206 run

- **A booked shared-mailbox conversion no longer also gets a no-Teams swap.** A receive-only
  mailbox whose conversion to a shared mailbox was already booked also received a card
  recommending a switch to the no-Teams suite -- on the reference run two seats each showed
  EUR 20.76 a year more than the conversion card itself stated, the two Tier 2 cards summed
  past the seat's own annual cost. The Business Premium security-downgrade card summed
  beside the same booked conversion and now stands down too. Only a conversion that is
  genuinely blocked keeps those options open; one whose figure is merely withheld (telephony
  evidence not collected) still counts as the booked path. The no-Teams option stays visible when the conversion
  itself is blocked (an archive, or a mailbox too large to convert).
- **An idle Cloud PC now gets its own assessment instead of none at all.** An account with
  no measured activity, on a suite with no cheaper prerequisite-carrying replacement
  (Business Premium with Cloud PC Enterprise), used to book nothing -- the no-activity check
  found no cheaper suite to move to, and the Cloud PC's own idle-usage assessment was
  suppressed alongside it. The Cloud PC assessment now leads the row and books the idle
  Cloud PC (EUR 452.40 on the reference seat, idle 399 days); the no-activity finding stays
  as a secondary review note. On a run where the Cloud PC usage report did not load, the
  data-collection notice no longer takes the primary slot from that finding.
- **An overlapping-assignment finding no longer outranks a money finding.** The
  same-license-assigned-twice card books no saving, but it could still win the primary slot
  ahead of a real finding, and it was counted in the Quick Wins subtotal alongside genuine
  savings -- on the reference run EUR 568.80 of Cloud PC downsizing money read as Tier 1
  because of it. It no longer wins the primary slot over a money finding and no longer
  contributes to the Quick Wins subtotal; any money that ever lands on that finding would
  surface in the existing Other Savings reconciliation row.
- **Test coverage**: gated on 6974 tests across 30 Pester containers, measured against the
  6938 passing on the previous release.

### v0.9.206 -- Six card and summary defects from the first v0.9.204 run

- **A Business Premium archive rescue now targets Business Basic.** A Business Premium
  account with an archived mailbox, on a tenant whose combined arbitrage seat count sits
  above the eligibility threshold, was rescued onto Office 365 E1 -- a different product
  family, with a 50 GB archive instead of 100, and a smaller saving. Moving a Business
  Premium source to Business Basic adds no new Business-family seat, so it now takes Basic
  regardless of that threshold; on four such seats the saving rose from EUR 27.12 to
  EUR 55.08 a year.
- **The disabled shared-mailbox archive card now reads the licenses actually held.** It used
  to price two retention options for every disabled account with an archived shared mailbox,
  as if each held a suite. Where nothing on the account grants a mailbox at all, the archive
  was never licensed by it, and the card now says so instead of pricing options that change
  nothing; where a held license already licenses the archive, the card says keeping it keeps
  the archive; where the plan data collected could not confirm whether a held license covers
  the archive, the card says so and asks for a review rather than assuming either way; and a
  cheaper archive-capable option is named only when it actually costs less, and by at least
  one euro a month. No saving moves -- this card has never booked one.
- **Exec-summary display rows now carry only their own findings' money.** The Duplicate
  Licenses row summed a hygiene finding that books nothing alongside genuine
  duplicate-coverage money, so a row worth EUR 20.76 showed EUR 734.76; the Shared Mailbox
  row counted retained mailboxes as removable and showed their unrelated Business Premium
  downgrade money under a "no license needed" label; the Teams Phone and Admin Review rows
  carried Power BI money that belonged to a different finding. The Duplicate, Shared
  Mailbox, Non-Human Premium and Teams Phone rows now read only their own tagged money, the
  Shared Mailbox count excludes retained mailboxes, and Admin Review is count-only, since
  that check never books a saving. The text summary's cost-analysis block splits its
  shared-mailbox line into a removal half and a premium-suite-downgrade half the same way.
  Tier subtotals and the headline total are derived independently and do not change.
- **One Power BI verdict per idle Premium Per User seat, not two contradicting ones.** A
  Premium Per User holder who also held a standalone Power BI Pro license, with zero
  recorded Power BI events on a complete activity log, used to get one card recommending the
  Pro be dropped and another recommending the Premium Per User license be dropped instead --
  opposite advice on the same seat. The overlap check now stands down on that exact shape,
  and the Premium Per User check prices both licenses together and names the smaller step.
  Any recorded Power BI activity keeps today's split unchanged.
- **A Power BI report viewer is no longer read as an automation account.** An account whose
  only sign-in traffic was Microsoft Authentication Broker and Power BI Service profiled
  exactly like a service account on the sign-in log, and was reclaimed in full, while the
  Power BI activity log showed a person opening reports through that same traffic. A viewer
  or author with recorded events on a complete log now blocks that automation reading on
  both the dormant and never-signed-in checks, names the Power BI evidence on the card, and
  lets the Power BI viewer check assess the seat instead.
- **Four cards now say what was actually measured.** The in-band onboarding-window card
  leads with the account's age and no longer offers a shared-mailbox conversion to a
  mailbox that young; the no-activity card no longer calls Microsoft 365 F1 an add-on; the
  blocked Power BI free-viewer card now says a workspace would need to be placed on
  qualifying capacity, rather than implying it already sits there; and the disabled
  shared-mailbox card no longer tells a holder of the standalone Defender for Office 365 P1
  to buy the license they already hold. No saving moves on any of the four.
- **Test coverage**: gated on 6938 tests across 30 Pester containers, measured
  against the 6800 passing on the previous release.

### v0.9.205 -- Receive-only mailboxes say what counts as activity, in fewer words

- **The recency fact on a receive-only card says what counts, not how the reports work.**
  Where the usage reports carry a row for the mailbox but no last-activity date, the card now
  reads "Received mail alone does not set Exchange's last-activity date; only sending or
  reading does, so the date of last real use is unknown." -- the same fact as before, in
  half the words, and still without a recommendation of its own.
- **Dormant and disabled-account cards word the received-mail note the same way.** The
  workload-history note on those cards now ends "N emails were received in the reporting
  period, but receipt alone does not set Exchange's last-activity date; only sending or
  reading does." in place of the longer sentence that said the same.
- **The never-signed-in receive-only card is five sentences plus the note, not eight.** The
  lead and its cause are one sentence -- "No interactive sign-in on record, but this mailbox
  received mail in the last 90 days, which needs no sign-in." -- the generic
  non-interactive-access explanation and the "Review account usage." closer are dropped, and
  the profile line, the recency fact, the conversion option, the Defender for Office 365 note
  and the workload line are unchanged. Every other never-signed-in card keeps its existing
  text.
- **An account that organised Teams meetings is no longer read as receive-only.** Organised
  meetings are direct human activity, but they are not part of the Teams activity total the
  receive-only test summed, so such an account could read "no other workload activity" and be
  offered a shared-mailbox conversion. The test now excludes any real Teams call, private chat or
  organised meeting, on every exit of that shape; where the conversion was booked for such an
  account, it no longer is.
- **Everything else is text only**: no other savings figure, tier or confidence moves.
- **Test coverage**: gated on 6800 tests across 30 Pester containers, measured
  against the 6795 passing on the previous release.

### v0.9.204 -- Free-viewer candidates are checked down to the data model, and the tenant row prices the capacity trade

- **A viewed report's own data model is now checked, not just the report.** Microsoft
  requires both a report and its data model to sit on Fabric F64+ or Premium P capacity
  before a view-only account can move to the free license. The Power BI activity log now
  resolves the data model behind each viewed report, and the workspace inventory says where
  each model lives. Where every model behind an account's viewed reports is confirmed on
  qualifying capacity, and the workspace inventory itself was read in full, the free-viewer
  finding moves from Medium to High confidence; the booked saving does not change.
- **A model on the wrong capacity keeps the seat in use, and names which workspace.** When a
  viewed report's data model sits in a Premium Per User workspace, or in one on shared
  capacity, on a trial capacity or on a capacity that is not active, the account cannot move
  to the free license, and the card names the model's own workspace and the measured cause as
  the reason, separately from a report that fails the same test on its own workspace.
- **What the audit cannot trace to a model stays a Medium hedge, and is counted.** A
  dashboard view records no data model at all, and a model the workspace inventory cannot
  place is the same kind of gap; both keep the finding at Medium confidence, and the card
  states how many such items it found.
- **The tenant-level row for seats stuck on shared capacity now prices the trade.** Alongside
  the seat count, it states the Power BI Pro spend those seats represent and, on a tenant
  that owns no qualifying capacity of its own, the smallest capacity that would qualify them
  for the free license and the seat count at which that capacity would pay for itself; a
  tenant that already owns qualifying capacity is told to move the content there instead.
  This row stays count-only -- no per-user saving moves.
- **The price list gained Microsoft Fabric F64 capacity, priced two ways** -- pay-as-you-go
  and a one- or three-year reservation, both West Europe EUR list estimates read from
  Microsoft's published Fabric pricing.
- **Test coverage**: gated on 6795 tests across 30 Pester containers, measured
  against the 6729 passing on the previous release.

### v0.9.203 -- Premium Per User seats are right-sized from the Power BI activity log

- **A new check reads what a Premium Per User seat actually did in Power BI.** Premium Per
  User is the most expensive per-user Power BI license Microsoft sells. The audit now
  classifies every account holding it, or its cheaper add-on, from the tenant's Power BI
  activity log over a window of up to 27 days. There are three outcomes on the report: no
  activity at all, activity that never touched a Premium Per User workspace, and activity
  the audit could not place. An account with activity in a Premium Per User workspace gets
  no card, because that is the whole test.
- **What justifies the license is the workspace, not the role.** Content in a Premium Per
  User workspace requires a Premium Per User license from everyone who opens it, so one
  successful event in such a workspace settles the question outright -- a passive view
  included. An attempt the log records as failed is not use of the product and counts
  towards nothing, so both the zero reading and the use reading rest on successful events
  (an event the log gives no status for counts as one). The converse is what makes this a
  finding. Premium Per User features cannot run in a shared-capacity workspace, and on
  Fabric F64 or higher and on Premium P capacity an author needs only Power BI Pro while a
  view-only account needs only Fabric (Free). So an account whose whole recorded footprint
  sits outside Premium Per User workspaces is offered the step-down to Power BI Pro, and
  the figure booked is that swap rather than the whole license. That step-down is offered
  only when every workspace the account used is classified as a shared or capacity
  workspace outside Premium Per User; activity confined to a personal workspace, or in
  a workspace the audit could not classify, stays an evidence gap with no saving. A view-only account whose
  every workspace already qualifies is told Fabric (Free) is a further step, once each
  report's semantic model is confirmed on that capacity. For the add-on there is no
  cheaper rung below it, so the card offers removing it while the Power BI Pro license
  underneath it stays.
- **A seat with no recorded activity is a reclaim candidate, and names the smaller step
  too.** Removing the license is the first option, and a Power BI Pro license the
  alternative for content on shared capacity if Power BI is still used occasionally -- on a
  seat that already holds Power BI Pro the card says so instead of offering to buy one. The
  annual price of the license is booked, at Review confidence, only where the activity log
  was read end to end. Where Microsoft's rate limit cut that read short the card stays
  visible and books nothing: an unread page can carry the one event that justifies the seat.
  And where the license is absent from the price list the card names that, rather than
  printing a zero that would read as a license costing nothing.
- **Where two Power BI licenses sit on one seat, one card prices both of them.** An account
  can hold the full Premium Per User license and the cheaper add-on at the same time, and
  the add-on then layers features the full license already carries -- so both verdicts name
  it and both figures include its price. An account can also hold Power BI Pro beside the
  add-on, and if nothing in Power BI was used at all the whole idle stack is removable: that
  card prices Pro and the add-on together and offers keeping Pro and dropping only the
  add-on as the smaller step. The Power BI Pro review that used to answer the Pro half of
  that stack now stands down, so the reader gets one answer instead of two that contradict
  each other. A license another finding already claims -- a Power BI Pro included in a
  Microsoft 365 E5 suite, or one an earlier card already proposes removing -- is left to
  that finding and never priced twice. Each price is read from the list on its own, and a
  license with no list price is named as unpriced and contributes nothing to the figure.
- **Where another Power BI finding already proposes part of the same change, only the
  remainder is booked.** A Premium Per User license beside a Power BI Pro license supplied
  by the account's suite already has its own finding, which prices swapping the full license
  for the cheaper add-on. That leaves the add-on's price still on the seat. So where this
  reading is the stronger one -- nothing in Power BI was used at all, and the whole license
  is removable -- it books what the other card does not, and says on the card that the rest
  is already proposed there. Where the other card already proposes the larger change, this
  one keeps the finding visible and books nothing rather than counting the same euros twice.
- **A personal workspace is a gap in the evidence, not a verdict.** Content in an account's
  own My workspace never sits on shared capacity, and the activity log records which
  workspace an operation touched but not which capability it used -- so whether Premium Per
  User features were used there cannot be read from the log at all. An account whose whole
  recorded footprint stayed in a personal workspace therefore books nothing and says that
  the account holder is the one who can settle it. Where a personal workspace sits beside
  shared ones, the step-down to Power BI Pro is still offered and the card counts only the
  shared workspaces it could actually check.
- **Every reading says that workspace capacity mode was read as it stands today.** The log
  records when the events happened; the workspace inventory records what each workspace is
  now, and a workspace can have moved between the two. That is why the step-down to Power BI
  Pro is offered for confirmation rather than as a settled fact, even though the saving is
  booked. And where a workspace the account used is missing from the tenant workspace
  inventory, or sits on a capacity the Power BI admin API did not return, the card says so
  and books nothing. The audit does not know that content sits outside Premium Per User; it
  knows it could not check.
- **Two existing Power BI reviews give way where the new one has better evidence.** The
  generic shelfware check inferred Power BI use for a Premium Per User holder from Office
  and SharePoint activity, which says nothing about Power BI itself. The license-only review
  for a tenant that owns Power BI Premium capacity asked the reader to consider which
  workspaces the account uses. Both questions are now answered from measured events, so
  where the activity log was collected those two cards stand down in favour of the new one.
  Where it was not collected, both stay exactly as before. The two checks that read a
  license overlap rather than activity -- Premium Per User beside a suite-supplied Pro, and
  beside a standalone Pro -- are unchanged, so an account holding both licenses keeps that
  separate finding, which prices the redundant Power BI Pro, while this one prices the
  Premium Per User license itself.
- **Test coverage**: gated on 6729 tests across 30 Pester containers, measured
  against the 6623 passing on the previous release.

### v0.9.202 -- Power BI evidence reaches the report, and consumers without a license are named

- **What each account actually did in Power BI is now on the report.** The per-user CSV
  gains four columns: the account's Power BI role (viewer, author or none), how many
  activity events were recorded for it, the date of the most recent one, and which clients
  it used -- Power BI on the web, on mobile, inside Teams. The heatmap and the remediation
  plan show the same four facts as a "Power BI activity" block on the account's detail
  view. Where the activity log was never collected the columns say "Unmeasured" and the
  block is hidden, because nothing collected is not the same fact as nothing done. The same
  answer is given where the log was collected only in part -- Microsoft's rate limit can cut
  a read short -- for the accounts that did not appear in the pages that were read: a partial
  log proves what an account did, never that it did nothing. Accounts that DO appear keep
  their facts either way, and "no activity recorded" is stated only off a log read end to end.
- **A new check names accounts using Power BI content without a Power BI license.** An
  enabled account with no Power BI Pro, no Premium Per User and no individual trial
  license, recorded acting on content in a workspace on shared capacity, is a licensing
  compliance gap. A suite that includes Power BI Pro clears the account -- unless that
  service plan has been switched off for it, which the card states as the reason the
  account holds no Power BI license. Microsoft's rule is that a free license may consume
  shared content only from a workspace on Fabric F64 or higher, or on Premium P capacity,
  and that publishing, sharing or editing needs a paid license on any capacity. The card
  names the workspaces, says which of the two applies to that account, and offers either
  assigning a license or moving the content to qualifying capacity. The compliance cost is
  the annual price of the license actually owed, and nothing on an account holding no
  license at all, or one already flagged for license removal elsewhere in the assessment:
  buying a license for an account nobody licensed is not a realistic remediation, so the
  finding is stated without a figure.
- **Which license that check asks for depends on the content, not on a default.** Content
  in a Premium Per User workspace needs a Premium Per User license from every person who
  opens it, so that card asks for Premium Per User and prices it there rather than quoting
  the cheaper Power BI Pro. Free capacity buys free viewing but never free authoring, so an
  account with no Power BI license that publishes or edits in a workspace on Fabric F64 or
  higher is named too. Neither of those two cards offers moving the content to qualifying
  capacity: for one that is a different decision entirely, and for the other it has already
  happened. And where the account's own suite carries Power BI Pro with only the service
  plan switched off, the card offers turning it back on, or removing the access, and books
  nothing -- the license is already paid for, so quoting a price would ask the customer to
  buy a second copy of it.
- **That check never accuses on data the audit could not read.** Personal workspaces,
  content on qualifying capacity the account only viewed, and workspaces the tenant
  inventory could not answer for are all left out of the count, so the number on the card
  is a floor rather than an estimate. A paid suite the license catalogue cannot answer for
  clears the account instead of flagging it, and so does a switched-off Power BI plan on an
  account holding two suites that carry it -- the audit can see that the plan is off
  somewhere on the account but not which of the two it belongs to, and the other may still
  license it. Only successful operations count, so a refused view accuses
  nobody, and activity recorded against an application rather than a person is no longer
  attributed to any account. Guests are absent from the per-user cards and reported as a
  tenant-level count instead, because a guest's Power BI license can be assigned by their
  home organisation, which this audit cannot see. A partly read activity log keeps the
  finding and says the count may be low; a license change inside the evidence window drops
  the card to Review confidence and stops it asserting what the account held when the
  events happened.
- **Three more suites are recognised as already including Power BI Pro.** The set of suites
  that bundle Pro is now read from the license catalogue instead of a hand-kept list, which
  adds Developer E5 and the two Education A5 suites. A Power BI Pro sitting next to one of
  those used to read as a standalone license; the Power BI overlap and right-sizing checks
  now both see it as bundled.
- **The Power BI right-sizing cards are shorter, and say when the account was last in
  Power BI.** Each fact is one short sentence, so both dashboards break them into readable
  lines, and the two view-only cards now print the date of the last recorded Power BI
  activity and how long ago that was. Internal API operation names no longer appear in
  customer text. Where a card proposes a license change and that license comes from a
  group, the note names only the group that assigns the Power BI license -- it used to list
  every group assigning anything to the account, which reads as five changes for one
  license.
- **Test coverage**: gated on 6623 tests across 30 Pester containers, measured
  against the 6449 passing on the previous release.

### v0.9.201 -- The Power BI activity window stays inside Microsoft's 28-day retention

- **The first live Power BI activity collection failed on its very first request.** With
  the Fabric tenant setting switched on, the capacity and workspace inventory came back
  fine and the oldest day of events was then refused outright. Microsoft keeps 28 days of
  Power BI activity and checks that boundary at the moment a request arrives, while the
  audit had worked its 28-day window out a few seconds earlier -- before the sign-in, the
  capacity probe and the workspace list. By the time the oldest day was asked for, its
  start time was 28 days and a few seconds old, which put it outside retention. That one
  refused day stood down the entire collection, so the Power BI right-sizing check never
  ran at all.
- **The window is now worked out immediately before the events are requested, and it asks
  for 27 days rather than 28.** Reading the clock again at the last moment is the actual
  fix; stopping a full day inside the retention boundary is what keeps it robust against a
  slow tenant, a long retry or a clock a few minutes out. The number the cards print is
  now exactly the span that was requested and read, so "the last 27 days" means 27 days.
  Shorter reporting periods are unaffected -- a 7-day window was never near the boundary.
- **Any refused request stays a visible failure.** The audit does not quietly drop a day
  the service refuses and carry on, because a refused first request cannot be told apart
  from a request the audit built wrongly, and a complete-looking window over a silently
  dropped day is the kind of absence a Power BI Pro reclaim is booked on. Nor does it
  shave minutes off the oldest day to stay clear of the boundary while still reporting
  28 days. A full day of head-room removes the problem outright.
- **Test coverage**: gated on 6449 tests across 30 Pester containers, measured
  against the 6443 passing on the previous release.

### v0.9.200 -- Power BI Pro is right-sized from the activity log, not guessed from Office usage

- **A new collection reads what a Power BI Pro holder actually does in Power BI.** The prior
  usage checks could only infer Power BI use from Office and SharePoint activity, which says
  nothing about the product itself. A new collector pulls the Power BI Admin activity log
  (author vs. viewer, per user, over the real collected window) plus the tenant's capacity
  and workspace inventory, and classifies every Power BI Pro holder by role. It needs one
  thing the audit cannot switch on by itself: the Fabric tenant setting "Service principals
  can access read-only admin APIs", scoped to a security group the setup script creates and
  adds the app to -- a Fabric administrator still has to flip the setting by hand, and the
  setup script prints the exact steps. Without it, nothing about the assessment changes;
  Power BI Pro stays covered by the existing usage-proxy and licence-only checks.
- **Three new findings replace one blunt one.** A view-only user whose every viewed report
  sits on Fabric F64+ or Premium P capacity may be able to move to Fabric (Free) -- booked
  at Medium confidence, and only where the whole window was read. A Pro holder with zero
  recorded Power BI activity is a reclaim candidate, again only on a complete log. A
  truncated log (some pages missing) puts a figure on neither of them: absence of use cannot
  be confirmed from a partial read, and neither can the view-only role itself, since the
  authoring operation or the shared-capacity view that would change the answer may sit in a
  page that was never read. Both keep their finding as a review instead, and say what was
  actually read rather than claiming the full window. A viewer who touched even one shared,
  Premium Per User or trial-capacity workspace cannot move to Fabric (Free) on that
  evidence -- that card books nothing and names the workspace or condition that is blocking
  the move, in plain words rather than an internal code.
- **The activity log covers 28 days at most, and every card says so.** Microsoft retains
  roughly 28 days of Power BI activity events regardless of how long the rest of the audit's
  reporting window runs, and the report never claims a longer one. The window is a rolling
  one -- the 28 days up to the moment the run starts, not the last 28 calendar dates -- so
  every hour a card claims to cover was really requested. A run that only captured part of
  that window is a truncated log, and a truncated log never books a reclaim: presence of
  activity is trustworthy from a partial read, absence is not.
- **The two prior proxies stand down once the real evidence is available.** The Office and
  SharePoint activity check that used to stand in for Power BI Pro usage, and the
  licence-only "the tenant has Premium capacity, check this user's role" review, both used
  to fire regardless of whether the real evidence existed. They now stand down for any seat
  the activity log actually covers, so the same seat is never told twice -- once from
  indirect evidence, once from the real thing.
- **A handful of rules are built in rather than left to judgement.** Trial capacity and
  Premium Per User workspaces never qualify a viewer for the free licence, even when the
  underlying capacity size would otherwise pass. Free consumption also requires the report's
  semantic model to sit on the same qualifying capacity, which the activity log itself
  cannot confirm -- the card states that condition rather than claiming it was checked. An
  author is never flagged, at any confidence. And a Power BI Pro held next to an E5-family
  suite that already includes it is left entirely to the existing overlap check, which has
  stronger evidence for that exact seat.
- **Test coverage**: gated on 6443 tests across 30 Pester containers, measured
  against the 6,228 passing on the previous release.

### v0.9.199 -- A licence swap is only offered when there is a licence to swap

- **An account holding no suite is no longer offered one.** A user holding only
  Power BI and Project Plan 3 was told to replace her licences with Office 365 E1,
  at a stated saving of EUR 170.28/yr. Office 365 E1 contains no Project, so acting
  on it would have taken away the product she actually uses and replaced it with an
  unrelated one -- and the same card said, two sentences later, that the account has
  no mailbox, while proposing a mailbox suite. The finding behind it was sound
  (nothing measured on a paid licence); only the proposed remedy was not. Such an
  account now gets a review card with no figure attached, which says plainly that
  Project and Visio publish no per-user usage report, so silence in the activity
  data is the expected reading for them rather than evidence that nobody is using
  them.
- **A swap is now priced against the licence it actually replaces.** Where an
  account held a suite *and* a separate add-on, the saving quoted for moving to a
  cheaper suite included the add-on's price -- even though the cheaper suite does
  not contain it and the add-on stays on the account. The figure now covers the
  suite alone, and the card names the licence that is being kept and left out of the
  total.
- **One version of that could have recommended spending more.** On an account with a
  Cloud PC and an unrelated add-on, the same arithmetic quoted a saving of EUR 157.56
  a year for moving to Microsoft 365 E3 -- but E3 does not contain the add-on, so the
  licences left after the move would have cost more per month than the ones before
  it. That card no longer quotes a figure, and says instead that the usage pattern
  should be reviewed against the current stack. On the two tenants on file none of
  this changes a published figure; it removes ways for one to be wrong.
- **A mailbox its licence does not cover is now named as such.** Two accounts on
  Microsoft 365 F1 have a real mailbox that is protected by Defender for Office 365
  policies, and the report's only comment was that they lacked the Defender licence
  those policies need -- at EUR 20.76 a year. That was true but beside the point:
  Microsoft 365 F1 grants no mailbox at all, so buying Defender would have paid to
  protect something the licence does not cover. The report now says so, drops the
  cost, and asks for the mailbox to be licensed or removed. It makes this claim only
  where every licence on the account is one the catalogue actually knows, so an
  unrecognised product is never treated as proof that no mailbox is included.
- **Test coverage**: gated on 6,228 passing Pester tests (11 added, measured against
  the 6,217 on the previous release).

### v0.9.198 -- Tile subtitles read the same way

- **The tile subtitles had drifted into four different grammars.** The one most of
  them use is a contrast -- what the account has, then what is missing ("Phone
  license, no calling activity") -- and 32 subtitles follow it. Seventeen did not:
  some joined two fragments with a semicolon, one used an ampersand, nine used a
  slash where the word "or" belonged, and three ended with an instruction that only
  repeated the tile's own name. Those now read like the rest.
- **One subtitle was also inconsistent about spelling.** "No licence" was the only
  British spelling in a report that says "license" everywhere else, including its
  column headings.
- **One was quietly wrong.** The Business Review tile said "needs review", which is
  accurate but says nothing; the obvious replacement, naming an unpriced downgrade
  target, would have been wrong, because that tile also covers the case where app
  usage data was missing. It now says the amount is unconfirmed, which is true of
  both.
- **A guard keeps the form from drifting again.** It covers both subtitle maps --
  the predefined tiles and the larger auto-generated one that actually grows.
- **Test coverage**: gated on 6,217 passing Pester tests (1 added, measured against
  the 6,216 on the previous release).

### v0.9.197 -- Dashboard tiles line up, and a renewal shows how soon it is

- **Tiles sitting side by side no longer drift out of line.** A tile whose one-line
  subtitle sat beside one that wrapped to two lines pushed its own count and euro
  figure down, so neighbouring tiles disagreed about where their numbers belonged.
  The subtitle now reserves two lines whether or not it uses them, so every tile in
  a row shares the same baseline at any window width.
- **Two subtitles were also shortened.** Of the 36 tile subtitles only two ran past
  36 characters, and both were Cloud PC ones: "0 hours in the connection report
  window" is now "No connection hours recorded", and "Cloud PC usage could not be
  collected" is now "Cloud PC usage not collected". Neither may state a time window,
  because the Cloud PC connection report is not scoped to one -- that rule is now
  enforced as a property of every Cloud PC subtitle rather than as two spellings.
- **An upcoming auto-renewal now shows how soon it is.** The renewal list was a flat
  grey. Renewals inside a week now read in the same colour the report already uses
  for "needs attention soon", those inside a month in its review colour, and anything
  beyond that stays grey. The reds and pinks are deliberately left alone: those mean a
  suspended or expired subscription, and an auto-renewing one is a deadline, not a
  fault. On the reference tenant this marks two subscriptions renewing within five
  days, both of which carry findings elsewhere in the same report.
- **The by-SKU and by-user tabs swapped places.** By-SKU now sits directly after
  Assessments by Category, so the report moves from category to license to person.
- **Test coverage**: gated on 6,216 passing Pester tests (3 added, measured against
  the 6,213 on the previous release). The light theme carries darker values of the
  same two hues for the renewal badge, because at that size the badge is body text.

### v0.9.196 -- Unlicensed CA and shared-mailbox rows no longer chip as a P1-buy

- **Heatmap and remediation-plan chips no longer restated Unlicensed CA Scope
  or Shared Mailbox Compliance as Licensing Compliance Gap.** DisplayMap still
  maps CA/PIM/MDO/risk-CA tags to that P1-buy label; those chips are withheld
  on those two primaries. Rec headings use the primary category instead.
  Licensed CA as a secondary on another primary still chips. RawTags stay 1:1
  with the rec.
- **The remediation engine reads Assessment Category (and the pre-rename
  Recommendation Category column) so formatRec can apply the same heading
  rule.**
- **Test coverage**: gated on 6,213 passing Pester tests (6 added, measured
  against the 6,207 on v0.9.195).

### v0.9.195 -- Unlicensed Conditional Access is no longer a P1-buy backlog

- **Unlicensed accounts in Conditional Access scope no longer win primary
  Compliance Gap.** The reference tenant had 85 of 97 Compliance Gap primaries with no
  licence, so the category read as a buy-P1 list. Those rows are now
  **Unlicensed CA Scope**. Shared-mailbox unlicensed stays Shared Mailbox
  Compliance. MDO-only unlicensed stays Compliance Gap -- mail still flows.
  Risk-based CA on an unlicensed account follows the same Unlicensed CA Scope
  split (buying P2 for a license-less account is the same trap). An unlicensed
  account that also has a PIM gap still gets Unlicensed CA Scope as primary --
  PIM was emitted first at the same priority and would otherwise keep
  Compliance Gap. The unlicensed risk-CA card no longer prices a P2 add-on.
- **The licensing-check "Conditional Access (no P1)" line is licensed users
  only.** A new "Unlicensed in CA scope" line carries the rest, with a suffix
  when the count is not zero: exclude from policy or license the account. The
  exec-CSV Admin rows match: `Conditional Access without P1 (licensed)` and
  `Unlicensed in CA scope`. The licensing-check total still unions every
  CA-family tag.
- **Heatmap, Excel, and the customer XLSX keep Unlicensed CA Scope off the
  P1-buy views.** Licensing Compliance's licensed filter applies only to
  CA-family tags, so unlicensed PIM and MDO secondaries still surface.
  Unlicensed CA primaries land on their own tile. Unlicensed MDO primaries
  still land on Licensing Compliance. CA-family tags on an unlicensed row
  cannot join the Compliance Gap workbook tab, including when a higher-priority
  finding (Dormant) won primary, or when Assigned Licenses is unmeasured; PIM
  and other non-CA tags on that row still can.
- **Test coverage**: gated on 6,207 passing Pester tests (24 added, measured
  against the 6,183 on the previous release).

### v0.9.194 -- DATA QUALITY says what a non-zero missing-sources count is

- **A non-zero "Users with missing sources" line now reads "per-user report rows
  absent".** v0.9.193 correctly dropped the false "report sources unavailable"
  claim; the remaining licensed count then had no explanation. Zero stays a bare
  number, matching the other DATA QUALITY lines.
- **Test coverage**: gated on 6,183 passing Pester tests (same count as the
  previous release; assertions updated).

### v0.9.193 -- Customer CSV money, data-quality wording, and Excel euro signs

- **The executive-summary CSV no longer prints an unrounded binary float.** The
  `Duplicate Licenses` row on the reference tenant run read `413,15999999999997` because `$addRow` wrote the
  summed `[double]` as-is. Money amounts are now rounded to two decimal places at that
  single choke point. Subscription-alert rows still pass `LockedOut` / `Enabled (Trial)`
  through as text -- those are status strings, not currency. The `.txt`, heatmap and
  remediation plan already formatted correctly; only this CSV was wrong.
- **DATA QUALITY no longer reports a collection failure that did not happen.** Unlicensed
  and not-in-directory accounts have no Graph usage-report row; that is the expected
  state. Counting them produced "290 users -- one or more report sources unavailable"
  on a clean run (235 of those 290 were unlicensed). The count now covers licensed
  users only, and the "report sources unavailable" suffix is gone. A licensed user
  whose usage-report row is actually missing is still counted.
- **Customer CSVs now start with a UTF-8 BOM.** Excel on a Windows/Belgian locale was
  rendering the euro sign as `â‚¬` because the files were UTF-8 without a BOM. The
  XLSX was unaffected. The `.txt` summary is unchanged (no BOM).
- **Test coverage**: gated on 6,183 passing Pester tests (9 added, measured against the
  6,174 on the previous release).

### v0.9.192 -- Live phone routes and blocked sign-in stand Conditional Access down

- **Teams Phone Review no longer lists people whose Direct Routing or non-conference
  PSTN call log already proves a live route.** Those seats were confirmed-keep and were
  becoming the primary category. Phone with no route evidence is still listed, including
  conference-only PSTN rows. A dormant or never-signed-in account that still shows
  call-log use still gets the card so Phone is not reclaimed with the rest of the licence.
- **Conditional Access (and risk-based CA) findings are no longer raised on accounts
  with sign-in blocked.** CA does not evaluate if nobody can sign in. Defender for
  Office 365 on those mailboxes is still reported, because mail still flows.
- **Test coverage**: gated on 6,174 passing Pester tests (7 added, measured against the
  6,167 on the previous release).

### v0.9.191 -- The 300-seat warning counts the seats the limit is actually on

- **The Business 300-seat warning was measuring the wrong thing.** It counted seats
  *assigned* to people. Microsoft's limit is on seats *provisioned*: an organisation
  provisioned for 250 seats may provision only 50 more, and the cap is enforced on that
  figure. The two are different numbers, and the report was quoting the one the contract
  does not use.
- **The failure that mattered was silence.** A tenant with 300 seats provisioned and none yet
  assigned is at the limit and will be refused the next seat, and the report said nothing at
  all -- the check skipped any subscription with nobody on it. A tenant 30 seats *under* the
  limit could meanwhile be warned. Both directions are now correct.
- **Suspended subscriptions count, and the report says how to get those seats back.** Seats
  on a suspended subscription keep occupying the tenant's purchasing quota until the
  subscription is cancelled, so leaving them out would promise headroom the purchase would
  then refuse. They are counted, named separately, and the card states that cancelling the
  subscription releases them at no cost -- so 260 live seats plus 50 dead ones reads as a
  cleanup rather than a reason to move to an enterprise plan.
- **Trial seats are counted, and now with a real number.** They occupy the limit while they
  exist and lapse when the trial ends, which the card explains. Where the audit cannot
  establish how many are trial seats it says so rather than guessing a figure.
- **A free portal licence no longer counts against the limit.** Microsoft Business Center is
  free and is not one of the three plans the limit covers, but its seats were being counted,
  which could push a tenant over the reporting threshold on a licence that costs nothing.
- **That one correction moves three things, in two directions.** On a tenant holding Business
  Center seats it lowers the Business seat count, which can **release** two kinds of finding
  that were being suppressed by a free product -- a consolidation opportunity, and the
  cross-family move recommendations that share the same seat budget. It also stops that free
  licence from classifying the tenant as part-Business at all, which for a tenant whose only
  Business-family product was Business Center **withdraws** those same recommendations, since
  the tenant is simply an enterprise one. Both directions are correct: a free portal licence
  should never have been shaping either judgement.
- **A cross-family move is no longer recommended when it cannot be bought.** The eligibility
  check for moving to a Business plan counts assigned seats, but the limit is on provisioned
  ones -- so a tenant with 200 assigned and 300 provisioned was being shown a saving for a
  move that the purchase would refuse. Where the audit can see the tenant is at or over the
  limit, the card stays and says so instead of quoting an amount. Where it cannot establish
  the figure at all, the card also claims no saving -- see below. This check is
  tenant-wide: it stops these moves being recommended once the limit is reached, but
  it does not divide the remaining seats between users, so where several people
  qualify the seats needed can still exceed what is left. Read the total as the value
  of the opportunity, not as a set of purchases that can all be made at once.
- **The consolidation card respects the same limit.** Withdrawing the cross-family
  saving had an unintended consequence: a separate card that proposes consolidating
  a la carte licences into Business Standard stood down only while the cross-family
  card was claiming money, so withdrawing that claim let it through -- on a tenant
  that had just been told it cannot buy Business seats. It now reads the same
  provisioned figure and stays silent at the limit, so the two cards can no longer
  disagree in the same report.
- **An unconfirmable seat count is treated as a reason to hold back, not to proceed.**
  Where the audit cannot establish how many Business seats the tenant has provisioned,
  the cross-family cards state that plainly and claim no saving, and the consolidation
  card stays silent. A withheld figure can be recovered on the next run; a purchase the
  customer cannot make cannot be. The card says which of the two situations it is in --
  seats genuinely exhausted, or a count that could not be read -- and never quotes a
  seat number it did not measure.
- **A blocked card no longer opens by claiming capacity it then says cannot be bought.**
  Two of the cross-family cards led with "spare Business-tier capacity" and closed by
  saying no further Business seat can be purchased. The seat figure still appears; the
  claim about headroom stands down, since headroom is exactly what is in question.
- **A compliance count no longer contradicts itself.** The text summary printed the frontline
  desktop breach count indented beneath a "Licensing check flags" total that did not include
  it, so a tenant whose only compliance finding was three such breaches read "0 total" with a
  "3" underneath.
- **Test coverage**: gated on 6,167 passing Pester tests (38 added, measured against the
  6,129 on the previous release), including the provisioned-but-unassigned tenant that was
  previously invisible, both suspended-seat directions, a control proving a genuine breach
  on live seats is never framed as recoverable inventory, and a culture-pinned check that
  the withheld amount is printed whole, and is still printed at all on hosts that group
  thousands with a space or an apostrophe rather than a comma.

### v0.9.190 -- The report says how much Purview is actually configured

- **The audit now reports how many Purview policy objects exist in the tenant.** It counts
  DLP policies, sensitivity labels and retention policies -- figures the audit has collected
  whenever the compliance check runs, for as long as that check has existed, and discarded
  every time. On the reference tenant all three were zero while 263 users were reported as
  having "Advanced" compliance coverage, and nothing in the report said otherwise.
- **This sits beside the per-user compliance column, which answers a different question.**
  That column reports what each account's licence entitles it to. This notice reports what is
  configured. The two can disagree completely, and until now only one of them was visible.
- **It is a count of what exists, not a verdict on how well Purview is deployed.** A policy
  that exists may be unscoped, disabled or abandoned; one leftover test policy is enough to
  keep a workload out of the notice. The wording says what was counted and stops there.
- **It makes no claim about what the licensing covers**, because nothing in this check looks
  at licensing. The customer is pointed at the comparison and left to make it. A tenant with
  no qualifying Purview entitlement must not be told it already owns something it would have
  to buy, so the notice never says the missing controls are covered, licensed or paid for.
- **A workload the audit could not measure is not reported as a zero.** If the DLP, label or
  retention fetch fails or is skipped, that workload is left out of the notice entirely
  rather than counted as absent -- and a run started with compliance collection switched off
  produces no notice at all.
- **The Word document no longer frames this as something to buy.** The licensing-compliance
  table in the customer report carries a standing note explaining that the rows above it are
  licences that may need to be added. That note is correct for the gaps it was written for and
  wrong for this notice, which makes no licensing claim at all -- and on a tenant with no other
  gap the Purview row would have been the only row beneath it. It is now reported separately,
  without that note.
- **Counting is not identical across the three, and the report says so.** Sensitivity labels are
  counted only when active, while DLP and retention policies are counted whether enabled or not.
  Claiming the count ignored enforcement was true of two of the three.
- **No figure moves anywhere.** The notice carries no amount, enters no subtotal, and every
  total in the report is derived exactly as before.
- **Test coverage**: gated on 6,129 passing Pester tests (23 added, measured against the
  6,106 on the previous release), including a 13-state matrix proving the executive-summary
  row and its narrative twin appear under exactly the same conditions, and a check that runs
  the Word generator's own parser over the produced text to prove the line survives into the
  customer document.

### v0.9.189 -- A phone line in daily use is no longer proposed for removal

- An account that places and receives real telephone calls is no longer offered for
  shared-mailbox conversion or license removal on the strength of its sign-in record. A
  desk phone or reception line produces no interactive sign-in at all, so the audit read
  it as dormant -- while another section of the same card reported its calls. On the
  reference tenant one account was proposed for removal at EUR 588.48 while its own
  assessment stated that a PSTN route was configured and in use.
- This covers accounts with **no mail at all**, which is the commoner shape for a phone
  resource: a conference-room or reception line that has never signed in and receives no
  mail was previously booked at full cost, including when its name matched the
  service-account naming pattern the audit looks for. Every route that could book such an
  account is now closed, not just the shared-mailbox conversion.
- **Where call records were not collected at all, an account holding a telephone license
  is no longer reclaimed on the assumption that it is idle.** Absence of call data is not
  evidence of an unused line. This is deliberately narrowed to accounts that actually hold
  a telephony license: one without a phone plan cannot have placed a call, so missing call
  data changes nothing for it. On the reference tenant the narrow rule affects 3 accounts
  and EUR 896.40, where hedging every account with no call data would have withheld 45
  accounts and EUR 10,638.12. The card stays visible and states the cause.
- The finding is corrected rather than silenced. The account keeps a review card that
  now names the call activity as the reason, so a reader can see why no reclaim was
  proposed. Whether a phone-only account still needs its full license is left as a
  question for the reviewer rather than turned into an automatic saving.
- A confirmed record of calls is what stands a finding down; incomplete data never does.
  Where call records were not collected at all, accounts with no telephony license are
  assessed exactly as before; accounts that hold one are covered by the point above.
- **The security and compliance coverage columns now say what they measure.** They report
  what each license entitles an account to, never what is switched on. On the reference
  tenant 263 users read "Advanced" compliance coverage while that tenant had no DLP
  policies, no sensitivity labels and no retention policies configured -- and nothing in
  the report contradicted it, because the check that would have is E5-gated and never
  fired. The values now read "Advanced (entitlement)". The column names are unchanged.
- **An idle add-on is counted rather than priced at zero.** Where a user's idle Visio,
  Project or Power BI license is already counted inside another finding's saving, the
  summary row read "1 user / EUR 0,00" -- as though the finding were worth nothing. It
  now shows the count with no amount, and says the amount sits with that user's main
  finding. On the reference tenant that row was concealing a EUR 145.20 Power BI Pro
  seat: the same idle seat that would resolve the tenant's failed Power BI assignment
  without buying anything.
- A console warning that named five standalone products as unmapped suites is silenced.
  Console output only; no report content depended on it.
- **Every phone-plan spelling reaches the hedge, including the free ones.** Teams Phone
  Standard shares no name prefix with the other phone plans and was missed, and a resource
  account holding only a free or unpriced phone licence has no annual cost -- so its
  removal card carried no caveat at all. Both now get the same review treatment. No figure
  moves: those accounts were already costing nothing.
- **The caveat reaches the conversion card, not just the removal card.** Where converting
  the mailbox to a free shared mailbox happened to save nothing -- the replacement add-on
  costing as much as the licence -- the card recommended the conversion at full confidence
  with no mention that the line's use was unverifiable. It is now a review like the others.
  No figure moves; those cards were already booking nothing.
- **Audio Conferencing counts as a phone licence for this purpose.** Dial-in usage appears
  only in the same call log, and nowhere else in the audit, so an account whose only
  activity is joining meetings by phone is exactly the account that log hides. It is now
  covered by the same review. No figure changes on the reference tenant: no dormant account
  there holds Audio Conferencing.
- **The review now applies by default, with two named exceptions.** Deciding case by case
  which cards needed the caveat kept missing one -- most recently the admin service-account
  card, which ends by suggesting the account be converted to a workload identity and would
  have taken the phone line with it. Every card on such an account now carries the caveat
  unless it concludes nothing about the licence: the onboarding watch and the sign-in
  hygiene review. No figure changes; the newly covered cards were already booking nothing.
- **What moves and what does not.** The coverage wording, the add-on row and the console
  warning move no figure anywhere -- every subtotal, the pool total and the headline
  optimisation figure are derived exactly as before. The telephony fix does move money,
  by design: it withdraws one incorrect claim on the reference tenant.
- **Test coverage**: gated on 6,106 passing Pester tests (66 added, measured against the
  6,040 on the previous release), including both directions of every new guard -- the
  conversion still fires when call records are absent and when they confirm silence, and
  the suppression is pinned tag-agnostically so it cannot hand the same euros to any
  other finding.

### v0.9.188 -- An unattended/RPA license on a person's account gets a three-state review

- A new check reads accounts holding an unattended/RPA license (for example Microsoft 365
  E3 Unattended) and separates three situations instead of treating them alike: the person
  is covered by a standard user license beside it, the account is doing the automation work
  the license was bought for, or the only substantive license on the account is the
  unattended one while a person's own use is on record.
- **The first version of this check rested on a wrong premise and was corrected before
  release.** Microsoft's terms permit an unattended license on a regular user account
  outright -- the restriction is on use: one device or virtual machine, robotic process
  automation only. Moving the license to a dedicated bot or service identity is therefore
  presented as good practice rather than a requirement, and the finding is about whether a
  person's own use of Microsoft 365 is covered.
- Only evidence a correctly-working bot does not produce counts as a person: an interactive
  sign-in inside the run's own dormancy window, or Teams activity that needs a live
  participant (a call, a private chat, an organized meeting). Mail counters are deliberately
  not read -- an invoice or inbox-processing bot driving Outlook produces exactly that
  pattern, which is the work this license exists to cover. Where the run's own sign-in
  profiling reads the account as automation, the card says so instead of naming a person.
- Both evidence routes disclose their own limit on the card, because neither is conclusive:
  a robot can sign in with the account's own credentials, and an automated flow can post
  Teams messages or create meetings as the account. Confidence is Review throughout, and the
  finding books no savings and no compliance cost -- pricing the proper subscription would
  be an invented figure. The dashboard's assessment guide carries the same two limits, so it
  can never read more certain than the card it explains.
- The finding reaches every customer surface: its own dashboard tile and guide entry, the
  executive summary's licensing compliance total, the text and Word summaries, and the
  remediation plan's compliance lane.
- **Test coverage**: gated on 6,040 passing Pester tests (47 added, measured against the
  5,993 on the previous release), including both wrong directions of every gate -- an active
  bot on six shapes stays out of the accusation, a two-year-old sign-in and an unmeasured
  sign-in age stay out, an automation verdict routes to its own wording, and each evidence
  route's disclosure is pinned to its own leg so a blanket append fails.
### v0.9.187 -- The Business 300-seat warning counts the right seats and states the right facts

- The warning that a tenant is approaching Microsoft's 300-seat cap on the Business
  family no longer counts Apps for business toward the total. That subscription sits
  outside the Business Basic/Standard/Premium cap under a separate 300-seat limit of its
  own, so including it inflated the figure and could raise the warning on a tenant that
  was not near the limit. Business Basic, Business Standard and Business Premium continue
  to count.
- The headline says "assigned", not "provisioned". The number is a count of seats
  assigned to users, and calling it provisioned named a different quantity the row never
  computes -- a tenant showing 260 assigned against 300 purchased has far less headroom
  than the word "provisioned" implies.
- The trial sentence no longer quotes a seat count. It previously reported the whole
  subscription's seats as trial-covered whenever any part of it was a trial, so a tenant
  with 200 paid and 60 trial Business Standard seats read as "260 seats are trial-
  covered". The audit's data cannot separate those two figures, so the count is dropped
  rather than corrected: the sentence now states only what is actually known -- that at
  least one subscription is a trial, and that its seats lapse on expiry unless it is
  converted. Reporting an exact trial-seat count is filed as separate future work.
- **Test coverage**: gated on 5,993 passing Pester tests (9 added), including a control
  re-pointed onto a subscription where it still discriminates -- after the split, the
  one it previously used passed for a second reason and no longer proved what it claimed.

### v0.9.186 -- Room and equipment mailboxes are assessed by what their license entitles

- Meeting rooms and equipment mailboxes are now assessed in one place, by the scenario
  that understands them, instead of being handed a downgrade written for shared
  mailboxes. A room carrying a premium suite previously drew a card proposing Exchange
  Online Plan 2, priced across the whole account; that card is withdrawn, and the room's
  own assessment states what is reclaimable and what has to stay.
- The reclaim now asks whether anything **still on the account** supplies the right,
  rather than matching product names. A room on Microsoft 365 E3 or E5 holds Exchange
  Online Plan 2 as part of the suite, which the previous name-matching missed entirely
  -- so an oversized mailbox, a mailbox whose size could not be measured, and a mailbox
  with an auto-expanding archive were each having their only qualifying license booked
  for removal. One of those cards was recommending removal of the very license its own
  note told the reader to keep. **Those shapes now book nothing.**
- The hold question is asked once and answered once. A room holding an unrelated
  co-licensed product used to take a different path and reach a different answer about
  the same mailbox.
- When every removal candidate turns out to be blocked, the card stays visible at zero
  savings and names the blocker, instead of disappearing. A finding that cannot be acted
  on is still worth seeing; silence reads as nothing found.
- Rooms holding an add-on already claimed elsewhere in the report no longer have it
  counted twice.
- **Test coverage**: gated on 5,984 passing Pester tests (33 added), with each money
  change reproduced against the real evaluation chain and its euro figure recorded
  before and after.

### v0.9.185 -- Two tenant-wide Defender for Office 365 exposures reach the customer report

- The audit now reports two licensing exposures that only exist at tenant level, so they
  had no per-user card to appear on and reached none of the customer-facing deliverables.
  The first names the workloads a Defender for Office 365 policy protects without every
  protected seat holding the entitlement. The second names the shared mailboxes that sit
  inside a Defender policy's scope without one.
- Both notices appear in the executive summary **and** in the Word report. This is the
  substantive part of the release: the rows existed in the summary spreadsheet, but
  nothing the customer reads picked them up -- the Word generator parses the narrative
  summary rather than that sheet, the customer workbook drops the sheet entirely, and the
  dashboard selects rows by tier and never looks at tenant-level ones. Each row now has a
  narrative twin in the Licensing Compliance section, which the Word report renders
  alongside its other sections.
- The shared-mailbox notice compares comparable quantities. It previously counted every
  shared mailbox in policy scope against the tenant's total prepaid entitlements --
  counting mailboxes that already held one, and treating assigned seats as though they
  were available. It now states how many actually need an entitlement against how many
  are genuinely unassigned, which on the reference tenant is a materially different and
  much smaller gap.
- Both notices are count-only and carry no euro figure, so neither can move a savings
  total. The standing note above the section already offers the alternative to buying:
  scope the policies to entitled users, or exclude the unlicensed seats.
- The first notice reads the tenant-wide protection setting in a way that cannot mistake
  "off" for "on". Exchange Online can return that setting as text rather than as a true
  or false value, and the original reading treated any text at all as "on" -- so a tenant
  with the protection switched off could have been told it was exposed. The reading now
  compares the value properly, and an unreadable setting produces no notice rather than a
  false one.
- **Test coverage**: gated on 5,951 passing Pester tests (71 added), including a parity
  matrix that flips each condition governing these two notices in turn and asserts the
  narrative line appears exactly when its summary row does, so neither surface can be
  changed alone without the other following. Verified against the shipped code rather
  than traced: the real parse block from the Word generator's own script was run over a
  summary fixture, both notices land in the payload field the Word report renders as its
  Licensing Compliance table, and every other parsed field stays byte-identical.

### v0.9.184 -- Downgrade cards say out loud what they assume about your purchasing agreement

- Every card that proposes moving a seat onto the Business family -- Office 365 E1 to
  Business Basic, Microsoft 365 E3 to Business Premium, and Apps for enterprise to Apps
  for business -- now states the assumption it rests on: that the tenant buys through
  CSP or an MCA. An Enterprise Agreement with an enterprise-wide commitment can bar
  that move outright, and the card previously presented the saving without ever raising
  it. The same disclosure now appears on both bundle-consolidation cards. The figures
  themselves are unchanged; what changed is that the reader is told which purchasing
  arrangement the figure assumes.
- The E3-to-Business-Premium card additionally answers two questions consultants were
  being left to raise themselves: how Defender for Business coexists with Defender for
  Endpoint P1/P2 on a mixed estate, and that Business Premium carries no on-premises
  CAL equivalency -- worded conditionally, because the audit does not detect on-premises
  servers.
- The remediation checklist matches. The three arbitrage actions each gain a purchasing-
  vehicle check as a prerequisite, and the two Defender for Office 365 compliance actions
  gain their compliant-scoping alternatives: scope the policies to entitled users, or
  exclude the unlicensed seats, instead of buying an entitlement for every seat in scope.
- The within-family E3-to-E1 card deliberately does **not** carry the disclosure, since
  it never leaves the Enterprise family and the assumption does not apply to it.
- **No savings figure, tier, or confidence value moves anywhere in this release** --
  six fixtures hold the money output byte-identical to the previous release for the
  same inputs.
- **Test coverage**: gated on 5,880 passing Pester tests (16 added: all six reworded
  sites, the within-family negative control that proves the disclosure is targeted
  rather than blanket, the surgical-edit contract on the checklist file, and a gate
  proving every other checklist entry is untouched -- its steps for all of them, and
  its prerequisites for all but the one entry the previous release rewrites, which is
  excluded by name and re-checked by a companion test that fails if that exclusion ever
  stops being both necessary and correctly scoped).

### v0.9.183 -- A hold-bound account states which subscriptions can actually preserve its mailbox

- The inactive-mailbox card no longer sounds equally confident on every license. An
  account on a subscription that genuinely supports the conversion -- Enterprise
  E3/E5, Education, Government, **Microsoft 365 Business Premium**, Exchange Online
  Plan 2, or Exchange Online Plan 1 with the Archiving add-on -- keeps its confident
  card and now names the entitlement it is relying on. An account whose license
  cannot support the conversion at all (Business Basic, Business Standard, Office 365
  E1, standalone Plan 1, F-series) is marked for review rather than presented as a
  settled reclaim, because the reclaim it describes needs a license change or a hold
  release first. **No savings figure moves on any path -- only the confidence and the
  wording.**
- Business Premium is now stated as qualifying instead of hedged. The card previously
  said Microsoft's documentation was inconsistent on that point; current Microsoft
  documentation resolves it in two places, so the hedge is gone and Business Premium
  appears in the list of subscriptions the conversion works on.
- An account holding Exchange Online Plan 1 through a suite alongside the standalone
  Archiving add-on is recognised as qualifying, and is described by the entitlement it
  actually holds rather than by another product's name.
- Cards for accounts that need a license change first now explain the licence-
  reassignment position for a backlog of departures -- single departures are covered
  by the termination exception, while a batch needs enough qualifying licenses held
  long enough -- and say to confirm the terms with the licensing reseller rather than
  presenting them as measured fact. The same guidance reaches the remediation
  checklist.
- **Test coverage**: gated on 5,864 passing Pester tests (23 added: Business Premium
  qualifying through its bundled archiving, the disabled-archive control that proves
  the check fails closed, the Business Standard and Office 365 E1 review demotions,
  the suite-plus-add-on shape, the F-series-with-Plan-2 case that previously read the
  wrong card, a control proving Exchange Server archiving never qualifies, and one test
  per route that could previously claim a hold-capable subscription without checking
  whether its Exchange plan was switched on).

### v0.9.182 -- A Business-only Cloud PC releases the standalone Windows reclaim

- One owner-ruled change closes the question v0.9.180 recorded as escalated: a
  standalone Windows E3/E5 holder whose Cloud PCs are all Windows 365 Business is now
  assessed as a reclaim candidate at the license's catalogue price. Windows 365
  Business needs no Windows-license prerequisite, so a Business-only Cloud PC cannot
  be the reason to keep the license -- the card states that catalogue fact, asks only
  the remaining virtual-desktop question (Azure Virtual Desktop or on-premises VDI),
  and books the figure at medium confidence. **This release books new savings on that
  shape by owner decision.**
- Enterprise, Frontline, unknown, and mixed Cloud PC stacks keep their conservative
  reviews unchanged, the Windows Enterprise E5 product-terms and VDA-channel reviews
  still own their licenses whatever the Cloud PC edition, and an unpriced Windows
  license still never books a figure.
- **Test coverage**: gated on 5,841 passing Pester tests (5 added: the booked arm at
  the catalogue figure, both wrong-direction discriminator mutants killed, the
  review-ladder ordering pinned, the price guard proven non-vacuous, and every
  non-Business population held byte-stable against the previous release).

### v0.9.181 -- Blocked shapes stop booking savings the customer cannot take

- Three owner-ruled changes close the escalated questions the previous release recorded:
  where an account's own state blocks the proposed action, the card now books nothing
  instead of booking money at the same figure with a caution beside it.
- A room or equipment mailbox whose Exchange Online Plan 2 is justified by a litigation
  hold or auto-expanding archive no longer counts that plan as reclaimable: it leaves
  the removal candidates and the savings figure, the card discloses the exclusion beside
  the retention caution, and when the Plan 2 was the only non-room license the finding
  stands down entirely.
- An F3-to-F1 swap blocked by a confirmed litigation hold books nothing until the hold
  is released -- the hold requires the mailbox entitlement F1 does not carry -- with the
  would-be saving shown for comparison only. A provisioned archive, stored mailbox
  content, or an uncollected mailbox size still books at review, unchanged.
- A legacy-service-account card whose Exchange-only premise is contradicted by measured
  activity (Teams, OneDrive, SharePoint, organized meetings, or desktop Office
  activations) books nothing and says why: the delta stays visible for comparison only,
  and when a separate Exchange right-sizing assessment already carries the same license
  move, the card acknowledges that claim instead of restating the deference story the
  contradiction has already replaced.
- Savings figures move down on these blocked shapes by design -- each previously booked
  money an account in that state could not actually release. Every other shape,
  including every review-and-keep-the-figure case from the previous release, is
  unchanged.
- **Test coverage**: gated on 5,836 passing Pester tests (6 added: every zeroed arm
  and every unblocked twin mutation-verified in both directions, the no-trigger controls
  pinned byte-stable at their booked figures).

### v0.9.180 -- Six money-claim guards follow signals the audit already holds

- A suite's switched-off service plan no longer reads as active coverage: the Defender
  add-on and Power BI Pro overlap cards now check the account's disabled service plans,
  and when the matching plan is switched off somewhere on the account the card becomes a
  review that says plainly that the report cannot attribute which copy -- the suite's or
  the standalone's -- is the one switched off, and asks which is active to be verified
  before the standalone is removed.
- The guest-license card states which dependency sources this run actually measured: a
  mailbox, Conditional Access or Defender for Office 365 check that could not be
  collected is named as unmeasured instead of being read as "no dependencies detected".
- A room or equipment mailbox on litigation hold, or with an auto-expanding archive, now
  carries that fact as a caution on every branch that suggests removing licenses -- the
  hold or archive needs a qualifying Exchange license to stay on the account.
- The F3-to-F1 card resolves the mailbox-and-hold question for what it actually proposes
  -- a plan swap whose target carries no Exchange mailbox entitlement -- disclosing a
  litigation hold, a provisioned archive, stored mailbox content, or an unverified
  Exchange sweep before the switch, and saying explicitly that the action is a plan
  downgrade rather than a license removal.
- The Windows-license card's Cloud PC hedge names the real edition facts: a Windows 365
  Business Cloud PC has no licensing prerequisite, so the card states that instead of
  calling the license its likely required prerequisite; Enterprise and Frontline
  editions keep the dependency hedge.
- The legacy-service-account card states the measured non-email activity (Teams,
  OneDrive, SharePoint, organized meetings, desktop Office activations) beside its
  Exchange-only figure, so a working person behind an IMAP client is no longer read as a
  background service without comment.
- No savings figure changed anywhere in this release: every guard fires only where the
  old claim was wrong, at the same booked figure, and demotes the card to a review.
- **Test coverage**: gated on 5,830 passing Pester tests (31 added: every guard
  mutation-verified in both directions, Savings equality pinned on every demote, and
  untouched populations pinned byte-identical).

### v0.9.179 -- Eleven cards state what the run measured instead of asking the reader

- Compliance cards on unlicensed accounts now follow the account's sign-in state: on a
  disabled account they say that Conditional Access is not enforced while sign-in stays
  blocked, and that Defender for Office 365 keeps filtering the mailbox's inbound mail
  regardless. The same cards now name the right exclusion lever for the policies they
  list -- a tenant-wide "All users" policy needs an explicit per-policy exclusion, while
  a scoped policy is left by removing the account from its targeting group.
- Cards that asked the reader to verify a fact this run had already measured now state
  it instead: whether a Cloud PC is assigned and whether it has ever been connected to;
  whether a mailbox is on litigation or in-place hold; whether a viral/exploratory
  license is throwing a live assignment error right now (the error code is quoted, and a
  group-assigned license points the action at the assigning group); whether a dormant
  account's Teams Phone line shows real calls in the collected call log; whether an
  admin account sits in any Conditional Access policy's scope at all; and which side of
  an unpriced license comparison is the one missing from the price catalogue.
- Where something genuinely could not be measured, the card now names the exact cause
  instead of listing possibilities -- "the call log was collected but truncated" is a
  different instruction to the reader than "the permission was never granted", and the
  card now says which one happened. No savings figure, tier, or confidence changed
  anywhere in this release.
- **Test coverage**: gated on 5,799 passing Pester tests (40 added: every new
  determination pinned in both directions, each of the ten touched files proven to fail
  its pins with the fix removed, and a 46-fixture drift harness proving no money moved).
### v0.9.178 -- The Copilot tab and the Copilot figures agree on who holds Copilot

- The heatmap's Copilot Adoption tab and the figures shown on it now decide "does this
  tenant hold Copilot" from the same single list of Copilot license spellings. Before,
  the tab's visibility was derived one way and the investment figure another, so a future
  Copilot spelling could have shown Copilot spend while the tab stayed hidden -- or the
  reverse. One deliberate consequence: a tenant whose only Copilot-named licenses are
  Copilot Studio or Security Copilot no longer gets an adoption tab full of zeros, since
  those products are not the seat-based productivity Copilot the tab measures; their
  holders still appear in the report's counts.
- The Remediation Plan's user-count chip now follows the light theme like its sibling
  chips instead of keeping its dark colours on a light page.
- **Test coverage**: gated on 5,759 passing Pester tests (4 added: the tab and the
  figures reading one spelling list cannot drift apart, a Studio-only tenant keeps its
  counts while the tab hides, and the chip's colours resolve per theme).
### v0.9.177 -- Conversion cards say how recently the mailbox was last worked

- A card reading "Distribution-shape mailbox -- 0 sent / 102 received in 90d, 102 MB
  retained, and no interactive sign-in on record" told you mail arrives, but nothing about
  whether anyone is still dealing with it -- which is the question that decides whether the
  address should be converted to a free shared mailbox or retired outright. Every one of
  these cards now states the most recent date on which anyone sent or read mail in the
  mailbox, and how long ago that was: recently, and the mailbox is in live use; long ago,
  and it may no longer be read by anyone. Where no such date is available the card says so
  and names which of three reasons applies -- the usage reports carry no activity row for
  the account, they carry a date this run could not read, or they record no send or read at
  all, which is not the same as no mail arriving, because simply receiving a message does
  not update that date. The date is stated as a fact and nothing more: the card's own
  options remain the only action it recommends, and a path that would free nothing now says
  so instead of quoting a saving of zero. Nothing about the savings, the tier or the
  confidence of any card changes.
- **Test coverage**: gated on 5,755 passing Pester tests (70 added: the six states of
  the new sentence, the thresholds that separate them, the seven cards that carry it, and
  guards that the fact never argues for or against the options the same card offers).

### v0.9.176 -- Every table column sorts on click

- Only two of the report's tables could be re-ordered. Every column header in both HTML
  dashboards now sorts on click: the per-category and per-license drill-downs, the license
  inventory, the licensing-groups list, the workload usage matrix, the unassigned-seat and
  Copilot lists, and all three tables in the remediation plan. Amounts sort by value rather
  than as text, dates sort as dates, and a cell holding no value -- an unpriced license, an
  amount that could not be confirmed, a group whose membership could not be read -- always
  sorts to the bottom whichever way the arrow points. Every table still opens in the order it
  always did, because nothing re-orders until a header is clicked; the workload columns sort
  by how much of the entitlement is in use rather than alphabetically; and in the remediation
  plan a row's "addressed" tick stays with its own user through any sort, so the progress you
  have recorded cannot drift onto someone else.
- **Test coverage**: gated on 5,685 passing Pester tests (26 added: the sorting rules
  themselves, a pin per table that it is really wired up, and the row-identity guarantee the
  remediation checklist depends on).

### v0.9.175 -- The Copilot tab appears only when the tenant holds Copilot

- On a tenant holding no Copilot licenses at all, the dashboard still showed a Copilot tab
  full of zeros -- and a leftover adoption-trend file from an earlier run could even re-reveal
  it. The tab (button and panel both) is now rendered only when at least one account actually
  holds a Copilot license, decided from license assignments alone: a tenant with Copilot
  seats but a failed usage report keeps the tab with its hedged wording, and seats with zero
  usage keep it too -- that reclaim story is what the tab exists for. The Word report's
  Copilot figures are unaffected in every state.
- **Test coverage**: gated on 5,659 passing Pester tests (8 added across the three
  visibility states, including the extraction contract the Word report depends on).

### v0.9.174 -- A hovered table header follows the light theme

- In the dashboard's white theme, hovering a sortable table header (for example the Category
  column in a finding's drill-down) painted the dark theme's deep purple fill under
  light-theme text -- a 1.7-to-1 contrast patch on an otherwise white table. The hover color
  now follows the chosen theme through its own design token: a soft lavender in the light
  theme (5.4-to-1 against the header text), and the exact same fill as before in the dark
  theme, verified by hovering the reported element in a real browser in both themes.
- **Test coverage**: gated on 5,651 passing Pester tests (2 added: a both-themes guard
  over every header-hover fill and a contrast pin computed from the declared values).

### v0.9.173 -- A room's Teams Rooms license question is answered from its own sign-in record

- The room and equipment mailbox card used to close with "a Teams Rooms Basic/Pro license is
  needed only when a Teams Rooms device signs in with this account" -- asking the reader to
  establish a fact the audit had already collected. The card now states the determination
  from measured signals, strongest first: an account whose sign-in is blocked cannot have a
  device signing in at all (booking-only confirmed); an account with no interactive or
  non-interactive sign-in on record is booking-only today, said with full confidence only
  when Entra's records cover the account's whole lifetime (interactive records begin April
  2020, non-interactive May 2020 -- the stricter boundary governs); an account WITH a sign-in
  on record names the evidence, adds the Intune-enrolled device count when the device
  inventory was actually collected, and asks which device uses the account; and when sign-in
  data was not collected on the run, the card keeps the question and names the cause. No
  figure moved -- the card stays informational.
- **Test coverage**: gated on 5,649 passing Pester tests (30 added across the four states,
  including both-directions Intune-gate pins and the April/May 2020 record-boundary).

### v0.9.172 -- Compliance cards list each Conditional Access policy on its own line

- A Licensing Compliance Gap card used to pack the Conditional Access policy names into one
  long bracketed sentence, which the dashboards render as a single dense bullet -- and past
  the third name the list was cut off with an ellipsis. Each policy now renders as its own
  bullet ("CA policy 1 of 6: ..."), every name in full, capped at eight with an "And N more"
  line when a tenant scopes more than that. Risk-based Conditional Access cards received the
  same treatment so adjacent cards read consistently. Presentation only -- no figure, count,
  or determination changed.
- **Test coverage**: gated on 5,619 passing Pester tests (20 added: 12 for the new helper
  including splitter-compatibility, 8 rendered-pipeline scenario pins).

### v0.9.171 -- A fully netted Business Premium seat is correctly licensed, and now reports nothing

- The Business Premium review card had one state whose entire content was "the downgrade we
  considered does not pay": when replacing the Conditional Access and Defender for Office 365
  coverage a downgrade would strip costs as much as or more than the downgrade saves, the card
  still rendered, at zero savings, telling the reader nothing actionable. Per an owner decision,
  that state now reports nothing at all -- the seat is simply correctly licensed. On a live
  assessment-quality review run this quiets roughly ninety such cards. Every state that has
  something to say is unchanged: a downgrade that nets a real saving still books it, the
  Purview and Defender-Suite findings on the same seat still report independently, and a seat
  whose coverage could not be measured keeps its hedged card.
- **Test coverage**: gated on 5,599 passing Pester tests (9 added for the suppression and
  its controls, 7 rewritten keeping their discriminating purpose).

### v0.9.170 -- A Cloud PC's own age is read in the right calendar again; Defender coverage is never claimed for a mailbox that doesn't exist

- A Cloud PC's build date and its last-connection date were being read back in the machine's own
  regional calendar instead of the calendar they were written in. On a machine set to day-before-
  month formatting, a genuine 12 August build date silently became a future date and clamped the
  machine's age to zero, and any date past the 12th of the month failed to parse at all -- so the
  safeguard that keeps a newly-built Cloud PC from being flagged as waste was, on those machines,
  running on garbage input for every Cloud PC in the tenant. On a live assessment-quality review
  run this had silently suppressed a real finding worth EUR 452.40, with the card contradicting
  itself by stating the machine had been provisioned the same day it also reported a connection 28
  days earlier. Both dates are now used exactly as the report returns them, so the age and last-
  connection checks run on the real dates regardless of the machine's regional settings.
- An account's Defender for Office 365 coverage could be credited purely from a match on its UPN
  domain, with no check that the account has a mailbox at all. Over a hundred cards on a live
  assessment-quality review run stated, in the same breath, that an account has no Exchange Online
  mailbox and that a Defender for Office 365 licence is required to protect it -- mail-flow
  protection has nothing to protect when there is no mailbox to deliver to. That domain-only
  signal is now withheld whenever an account has no Exchange Online mailbox anywhere; an on-
  premises hybrid mailbox is left untouched, since mail routed through it can still pass through
  cloud-based protection.
- The Cloud PC connection report has never been scoped to a 90-day window, or to any window this
  tool chooses -- Microsoft's own documentation describes it as covering roughly the last four
  weeks. Every place that still claimed "90 days" -- the per-user CSV column header, the executive
  summary's Cloud PC rows, and the text report -- now says so honestly: the column header reads
  "Cloud PC Total Hours" with no window claimed, and the wording describes the report's own recent
  window instead of a figure it never measured.
- Two executive-summary rows -- Teams Unbundling and the Frontline right-sizing row -- reported a
  user count for one population but summed the money for a larger one, because the euro figure
  took a user's whole assessment total even when part of it belonged to an unrelated Cloud PC
  finding riding along on the same account. Both rows now book only the money their own finding
  accounts for, matching the user count printed beside it. Cloud PC reclaim and downsizing money,
  which previously had no row of its own anywhere in the executive summary and sat invisible
  inside the subtotal, now has one -- "Cloud PC Reclaim / Downsize (dormant, never-used, or low-
  usage Cloud PC)", EUR 2,714.40 across 7 users on the same live review run.
- **Test coverage**: 5,553 -> 5,590 Pester tests, covering the calendar-safe date helper and its
  three call sites, the mailbox-presence gate on the domain-based Defender coverage fallback, the
  window-less column header, and the three corrected executive-summary rows.

### v0.9.169 -- A Cloud PC nobody has connected to is called dormant, not "low usage"

- The Cloud PC findings decided whether a machine counted as dormant by looking at the PERSON, not
  the machine: if the account had signed into Microsoft 365 recently, the machine could never be
  reported as dormant no matter what its own usage showed. On the first audit ever to collect real
  Cloud PC hours, every one of the seven machines with zero recorded hours was filed under "low
  usage" -- the label meant for machines used a little -- and the executive summary's "Dormant
  Cloud PC (0 hours)" line reported zero, on the same page as seven machines that had recorded
  exactly zero. Two of them had never been switched on since being created, which the report said
  in the card text while still calling them low usage.
- Dormancy is now decided by the machine's own recorded hours. A Cloud PC with no connection time
  is reported as dormant, and one that has never been connected to is reported as never used,
  whatever its owner is doing elsewhere. The person's own inactivity still matters -- it is stated
  in the card and it raises the confidence, because two independent signals are stronger than one
  -- it just no longer decides what the finding is called.
- Nothing about the money changes: the same machines are flagged for the same amounts. What changes
  is which finding they appear under, and therefore which remediation action they are routed to --
  a machine never switched on now goes to the low-risk "reclaim never-used Cloud PCs" step instead
  of a review that asks whether its size suits a usage pattern it does not have.
- Machines genuinely used a little are unaffected and keep the low-usage finding, which now means
  what it says.
- Review of the change surfaced a gap it would otherwise have made worse: nothing checked how
  recently a Cloud PC was BUILT. A machine created last week for a long-standing employee has no
  usage for a reason that is not waste, and because the corrected finding routes never-used
  machines to a lower-risk, no-prerequisite reclaim step, acting on such a false positive had just
  become easier. The provisioning date was already being collected and read by nothing; it is now
  the floor. A Cloud PC under 30 days old still appears with its cost, but books no saving and
  says why.
- The same correction was applied to the case where the usage report returns no row at all for a
  machine. There its usage is genuinely unknown, so the owner's activity remains the only signal
  and still decides -- except where the report has separately confirmed the machine was never
  connected to, which it can do even with no usage row. That card used to say "never been signed
  into since provisioning" while being filed as low usage.
- **Test coverage**: 5,542 -> 5,553 Pester tests. The re-tagging and the provisioning floor are
  mutation-verified, and eleven existing tests that pinned the old behaviour were re-examined one
  by one and rewritten to assert what they were each actually protecting -- one of them had been
  pinning the self-contradiction as correct.

### v0.9.168 -- A reclaim list only names the people it is actually reclaiming from

- The remediation plan groups people into action packages. A finding can be deliberately reduced to
  no saving -- a Cloud PC provisioned days ago, an account still inside its onboarding window, a
  shared mailbox on legal hold that must NOT be unlicensed -- and those people were still listed
  inside the action that says to reclaim or unlicense, with nothing beside their name. A consultant
  working down that list had no way to tell them apart from the real candidates.
- An action that recovers money now lists only the people it recovers money from. Actions that
  recover nothing are unchanged: those are reviews, and everyone in them belongs there. That
  distinction matters more than it sounds -- on the current reference audit, 163 of 255 package
  memberships book nothing, and the large majority are whole-package reviews such as the 94-seat
  Business Premium review and the 29 resource-account rows. Removing people simply for booking
  nothing would have deleted those findings entirely. After the change, 227 memberships remain and
  135 of them still book nothing, which is the review population correctly left in place.
- The test is applied per finding type, not per package. Several packages present two different
  finding types under one action heading, and two of those pair a pure review with a money-earning
  sibling -- the Business Standard downgrade and the stacked-add-on consolidation both do. Judging
  those by the package as a whole would have removed every review row the moment its sibling
  recovered anything for somebody else, deleting exactly the findings this change sets out to
  protect. Both pairs are now pinned by tests.
- Known consequence, stated plainly: someone dropped from a recovery action disappears from the
  remediation deliverable ONLY if they have no other action anywhere -- anyone who also has
  compliance work still appears in the compliance lane, and is still counted. For the rest, the
  finding remains in the per-user assessment CSV and on the heatmap, where the reason it was
  reduced to no saving is written out, but the remediation dashboard reaches people only through
  action lists, so inside that one deliverable they are no longer reachable. On the reference
  audit that is 23 people (443 -> 420 in scope). That is the intended trade: the alternative is a
  list that tells a consultant to reclaim a license the assessment already decided not to
  reclaim.
- No figure moves. Every person removed from a list was contributing nothing, so every package
  total, every tier subtotal and the headline recovery figure are unchanged. The count of people in
  scope now excludes anyone the plan no longer asks for any action at all, while still including
  those who remain in the compliance lane.
- The clearest improvement is a safety one: hold-bound shared mailboxes are no longer listed under
  "unlicense disabled shared mailboxes", an action that must never be applied to them.
- **Test coverage**: 5,528 -> 5,542 Pester tests, mutation-verified in every direction that
  matters -- removing the rule, making it unconditional, judging by package instead of by finding
  type, and dropping the per-person exemption each fail their own tests.

### v0.9.166 -- Cloud PC usage statistics are actually collected

- Cloud PC utilization was never assessed on any tenant, and the audit did not say so. The usage
  report request was written to the wrong convention: Microsoft returns this report as a stream
  (a JSON body served under a binary content type), and the Graph client refuses to read that
  unless it is told to take the response as a file, so the request failed every single time. No
  audit run on record has ever contained a Cloud PC connection hour. The request now takes the
  report the same way every other usage report in the tool already does, so Cloud PC hours,
  last-connection dates and per-machine usage are collected and assessed for the first time.
- The failure was recorded as a success, which is what made it expensive rather than merely
  invisible. With no hours to read, the audit treated "we have no usage data for this person" as
  "this person has not used their Cloud PC", and assessed three Cloud PCs as unused at their full
  annual cost -- while the assessment text on those same cards said, correctly, that no connection
  data had been returned. A failed or empty collection is now recognised as a failure, so it can
  no longer produce a saving.
- A user who had signed in on the day the audit ran was handled differently from one who signed in
  the day before, because of how an empty value compares against zero. Reviewing that turned up the
  same mistake in four places, and one of them was costing real money outside Cloud PC entirely: in
  the zero-usage assessment, an account whose last sign-in was the same day was written up for full
  licence removal, while the identical account signed in a day earlier was written up for a cheaper
  replacement licence. The later the sign-in, the harsher the finding -- the opposite of the
  intended behaviour. All four sites now treat a same-day value as the recent value it is.
- The report is fetched a page at a time. If a later page failed after earlier pages had succeeded,
  the run still counted as measured, and every Cloud PC on the pages that were never fetched looked
  identical to a Cloud PC nobody had connected to -- so they were assessed for removal at full cost
  with high confidence. A partially-read report is now reported as not collected.
- The count of affected users was labelled "users with unknown SKUs" on the summary and "unknown
  SKU, incomplete analysis" on the dashboard. Neither is true of this group: the licence is
  recognised and priced, it is the usage data that is missing. Both now say so. This mattered
  because the change above is what lets that count be non-zero for the first time.
- When the Cloud PC statistics genuinely cannot be collected, the affected users now carry a note
  saying so, instead of the note being suppressed for anyone who had signed in recently. Suppressing
  it there meant the people most likely to be using a Cloud PC were the least likely to be told the
  tool could not measure it.
- The provisioned-device fallback no longer reports a Cloud PC record's last modification time as a
  "last connection" date. On the run that surfaced this, that produced dates that were wrong by
  months, including one machine reported as connected the same day.
- **Test coverage**: 5,514 -> 5,528 Pester tests. Every fix is mutation-verified: reverting any
  one of them fails its own guard and nothing else.

### v0.9.165 -- Seven licence prices the catalogue was missing

- Four paid products carried no price row, so every seat of them was costed at zero: they added
  nothing to the reported annual spend, and any reclaim or downgrade involving them either quoted
  no figure or quoted one that ignored them. Planner Plan 1 is newly priced. The other three are
  alternate partnumber spellings of products the catalogue already prices -- Microsoft 365 E5
  without Audio Conferencing, Microsoft 365 Business Premium no-Teams, and the Microsoft 365 E3
  no-Teams bundle -- each now carrying the same price as the spelling it duplicates, so a tenant
  holding one of them no longer shows that licence as free.
- Because Planner Plan 1 now has a price, Project Plan 3 and Plan 5 shelfware assessments switch
  from "no price is on file for that plan" to a costed downgrade option: the card books the
  difference between the held plan and Planner Plan 1 rather than the full plan cost. That is the
  behaviour the downgrade logic was already written for -- it keys on the target price.
- Three genuinely free products (Copilot Studio Viral Trial, Power Pages vTrial for Makers, Teams
  Exploratory Dept) gained explicit zero rows. Assessments distinguish "free" from "price unknown"
  and hedge on the latter, so these were being hedged as unknown when their cost is a known zero.
- Those three zero rows also change one thing beyond wording, and it is worth stating plainly: a
  licence with an explicit zero price counts as free rather than as unknown, and an account whose
  only other licences are identity products (such as Entra ID P1) is then read as an identity-only
  account. Those accounts are deliberately excluded from the "no activity" findings, because an
  identity licence grants no mailbox or Teams access and so has no activity to show. The three
  products here are the departmental and trial spellings of products already treated as free, so
  this aligns them with the rest of the catalogue rather than introducing a new rule.
- **Test coverage**: 5,510 -> 5,514 Pester tests. Three suites had used these SKUs as their
  deliberately-unpriced fixtures and were re-pointed or made to inject the unpriced state, so each
  price guard still proves what it claims; the four new tests pin the free-licence behaviour above
  in both directions.

### v0.9.164 -- The workload-history note stops contradicting measured counters and hybrid mailboxes

- Dormant and disabled-account assessments carry a workload-history note; when no last-activity
  date exists it read as "no activity" -- flatly contradicted two sentences away when the same card
  showed a real received-mail count. A receive-only mailbox legitimately has counters and no date
  (Exchange's last-activity date tracks sends and reads, not passive receipt), so the note now
  states the measured received count and why no date exists.
- The same note named Exchange among the workloads the usage reports checked, on accounts whose
  mailbox is not hosted in Exchange Online -- something those reports structurally cannot see, and
  on a heavily hybrid tenant that claim rendered on most of the cards carrying the note. For such
  accounts the note now covers only the cloud-side workloads (Teams, OneDrive, SharePoint) and
  states that email activity is outside the email usage reports' scope.
- Assessment verdicts and figures are unchanged -- this is wording accuracy only, pinned by tests
  on both populations.
- **Test coverage**: 5,494 -> 5,510 Pester tests.

### v0.9.163 -- A survivor claim stops crediting a licence the report is removing

- When a suite is proposed for reclaim, the card names the coverage that would survive because
  another licence on the same account supplies it independently. It could name a licence that a
  different card in the same report proposes removing -- so the reassurance rested on something
  the reader was being told to give up. The claim now rests only on licences no other finding is
  removing, and where every supplier is being removed it is dropped rather than made.
- **Test coverage**: 5,474 -> 5,494 Pester tests.

### v0.9.162 -- Cards that agree with themselves: a restored savings badge, an honest onboarding note

- A new account that has not signed in yet is held back from reclaim assessment for its first sixty
  days, on the assumption that a quiet new seat is provisioning lag rather than waste. That assumption
  was stated as fact even when the account was plainly busy -- one account sending and receiving
  thousands of messages through delegated access was still described as likely onboarding lag. The
  card now describes the activity that was actually measured. The seat is still held back from reclaim
  for its full sixty days, because the reason for the grace period is the account's age, not its
  quietness -- so no figure changes anywhere.
- The wording of that category has been corrected to match. It previously told the reader that zero
  usage at this age is expected, which is no longer true of everything the category now covers.
- The Office 365 E3 to E1 downgrade card lost its savings badge whenever desktop activation data was
  available, because a closing remark about activations was placed after the figure and the badge is
  only attached to a closing figure. The remark now comes first and the badge is back.
- That same card did not mention a co-held Microsoft 365 Copilot add-on, though the equivalent card
  elsewhere in the report does. On an account with measured Copilot use, a separate add-on cost went
  unmentioned beside a downgrade proposal. It is now stated on both.
- A Teams Premium card that deliberately books nothing -- because the user does organize meetings --
  presented its figure in the same voice the report uses for savings it is actually claiming. It now
  reads as a comparison rather than a proposal, matching how every other unbooked figure is presented.
- A cross-reference that tells the reader two findings are alternative resolutions of the same overlap,
  rather than two things to do, previously appeared for only one kind of co-held licence. It now
  appears for the others as well, and those cards are marked for review consistently.
- A conversion option offered to a new account inside its onboarding window did not carry the
  OneDrive warning that the same option carries once the account is older. Converting a mailbox
  preserves the mail but not the account's OneDrive content, and the older card says so. The two
  now read the same, so the warning travels with the offer at every age.
- One card still described accounts in the onboarding window as having no activity, after the
  category was widened to include accounts that do show activity through delegated or shared
  access. It now matches the wording used everywhere else, and defers only where nothing was
  measured.
- **Test coverage**: 5,414 -> 5,474 Pester tests.

### v0.9.161 -- The PIM note stops contradicting the compliance card

- Two checks disagreed about the same account. The admin review treats a standalone Microsoft Entra
  ID Governance P2 licence as PIM-enabling; the compliance check does not count it, so it still
  raises a PIM licensing gap and prices the remedy. On an admin holding only that licence the two
  cards contradicted: one said to retain the PIM-enabling licence, the other said none was held.
- The admin review now decides its "PIM licensing is assessed separately" pointer from what the
  compliance check actually does, rather than from whether a licence is held. Those are different
  questions and were being answered by one test. The wording that names the held licence is
  unchanged and still correct, so the affected admin now reads both -- the licence is worth keeping,
  and the licensing question is assessed elsewhere.
- Two in-code justifications were wrong and are corrected, including one claiming this licence can
  only reach an account through a bundle. It can be held on its own, which is the whole population
  the disagreement affects.
- A second half of the same mistake is fixed with it. The compliance check skips room, equipment and
  phone-resource accounts entirely, and skips disabled accounts that still hold a licence -- so for
  an admin-flagged account of any of those kinds the pointer promised an assessment that never
  appears. The pointer now follows every condition the compliance check applies, not just its
  licence test, and a drift guard fails the test run if that check gains a condition the admin
  review does not account for.
- No figure changes: savings, tier, confidence and compliance cost are identical across all seven
  PIM states.
- **Test coverage**: 5,402 -> 5,414 Pester tests.

### v0.9.160 -- Assessment text: grammar, honest evidence, and cards that agree with each other

- Counts now read as English. Around forty-five places where an assessment counted something
  -- add-ons, admin roles, Teams actions, emails sent, days since a sign-in, desktop
  activations -- paired the number with a fixed word or a bracketed "(s)", so a count of
  exactly one read as "1 add-on(s)" or "1 days ago". Every one of these now agrees in number,
  and where the sentence also carries a verb or pronoun tied to the count -- a desktop-
  activation note that says whether "it" or "they" should still be in use -- those agree too.
  Only the wording changed; the same accounts are flagged, at the same figures.
- Policy names shown on a compliance card are now wrapped in quotes. Some Conditional Access
  policy names carry their own colon (a Microsoft-managed preset naming itself
  "Microsoft-managed: Multifactor authentication..."), and printed bare that colon read as the
  start of a second clause rather than part of the name.
- A few cards joined two independent statements with a comma and "however", reading as one
  run-on instead of two facts; these now use the report's own double-dash separator, matching
  the rest of the document. One executive-summary row that still used a single hyphen is
  switched to the same separator.
- "Licence" is now spelled "license" everywhere an assessment emits it, matching the spelling
  used everywhere else in the report.
- Eleven scenario files each had one genuine grammar defect in a card's wording -- a sentence
  missing its subject, a dropped article, a modifier describing the wrong word, a sentence
  repeated in full, two clauses joined with the wrong conjunction, or a sentence structured so
  the reader has to re-read it to find the actual subject. Each now says the same thing
  correctly.
- The non-interactive sign-in evidence behind the automation-account checks is more honest
  about what it shows. The application list behind a sign-in pattern is capped at three; the
  sentence now says "including" once there are more than three, instead of implying the three
  shown are the whole list. And when the case for "looks like a real user's device" rests
  entirely on the number of applications used rather than any device signal (0% device-bound),
  the explanation now leads with the token-refresh reading instead of a device claim the data
  does not support.
- Four cards were rewritten so they no longer talk past each other. A "no workload activity
  ever recorded" claim now says what it actually means -- that the usage reports carry no
  activity date for the account, not that the account has none. A savings note that credits
  another held license for keeping a protection in place now names every license supplying it,
  not just the first one found. And both E3-to-E1 downgrade cards now point to a co-held Suite
  Inversion or E3-to-E5 finding on the same account when one is present, so the downgrade and
  the consolidation read as alternatives instead of independent claims.
- Two more cards were corrected for the same reason. The admin-account review now states
  plainly when workload activity could not be measured this run, instead of staying silent
  about it, and its PIM note now asks whether the elevated role assignments are still needed --
  leaving the separate PIM-licensing question to the compliance check that already prices it.
  The Business security-gap card now states that Defender for Office 365 does not apply when
  the account has no Exchange Online mailbox to protect, rather than pitching it regardless.
- A closing review pass caught four more places where a card contradicted its own evidence, or
  its own other half. The zero-usage right-sizing card said the account had "signed in
  recently" even when the only reason it fired was a Cloud PC assignment -- a seat idle for
  over a year read that way; it now names whichever of the two it actually found. A note
  listing three or more co-held Teams add-ons chained them as "X and Y and Z" instead of a
  proper list. The Business security-gap card stopped offering Defender for Office 365 as a
  reason to upgrade on the same account where it had just said that protection does not
  apply, and its not-applicable note moved to the end of the option instead of opening it.
  And three call counts that the count-agreement pass missed still read "(1 calls)".
- **Test coverage**: 5,328 -> 5,402 Pester tests.

### v0.9.159 -- The savings badge appears on the cards that state "Potential annual savings"

- Fifteen assessment card families state their figure as "Potential annual savings" -- among them the E3-to-E1 and Business downgrades, the shared-mailbox conversions, and the add-on overlap reviews -- and on those
  cards the amount was printed as an ordinary bullet instead of the euro badge every other
  savings card shows. The dashboards' badge reader recognised the neighbouring wordings
  ("Savings", "Annual savings", "Estimated compliance cost") but not this one. It now does,
  in both the assessment heatmap and the remediation dashboard, so the E3-to-E1, Frontline
  downgrade, shared-mailbox conversion, Defender overlap, Power BI, Audio Conferencing,
  F3-to-F1, room-and-equipment, archive, Intune Suite, Exchange-only and Business Premium
  cards all present their amount the same way. No figure changes.
- The badge stays a statement of money actually found. A conditional amount -- worded
  "Potential savings if confirmed" or "Annual savings once a reclaim path is established" --
  is deliberately still shown without a badge, and two cards that could book nothing while
  quoting a figure were corrected: the Business Premium downgrade now explains that the
  compliance licences to be added back cost as much as the downgrade saves, instead of
  printing a zero; and the shared-mailbox conversion card states no savings figure at all
  for an account whose licences carry no price on record.
- **Test coverage**: 5,307 -> 5,328 Pester tests.

### v0.9.158 -- Compliance and remaining assessment cards: shorter sentences, badges restored, a budget that holds

- The compliance cards stop running long. The risk-based Conditional Access finding now
  states how many policies target the user and lists them in a separate sentence, capped at
  three names plus a count of any others, so the card no longer grows with every additional
  policy name on a tenant with many of them. The Purview under-utilisation card drops a
  restatement of activity figures it already showed, and its Teams-calling caveat is split
  into what was measured and what to verify.
- Two rendering faults that hid content are fixed. On the Purview DLP card, the note about
  group-scoped policies began in lower case, which glued the finding sentence into the note
  and pushed it out of the card's bullet list; and on the standalone Exchange, no-activity
  and Exchange-only downgrade cards, a caution was joined to the sentence before it in a way
  that swallowed that sentence into the caution block. Both now read as separate points.
- Three more card families regain their euro badge, which appears only when the figure is the
  card's closing line: the Frontline downgrade, Teams standalone shelfware and Cloud PC
  utilisation cards all printed notes after the figure. The non-human premium suite card gets
  the same reordering; its badge additionally depends on a label wording shared by around
  fifteen cards, which is left for a single decision rather than changed in one place. The
  figure itself is unchanged in every case.
- The Frontline downgrade card's caution block was a single 88-word paragraph holding up to
  nine separate points. Product facts (mailbox and OneDrive size against the plan's limits,
  Windows and Viva coverage, the netted Defender add-on) now read as ordinary bullets, and
  the genuine warnings (F-series device eligibility, DLP coverage, an unavailable activations
  report) each render as their own styled caution.
- Long sentences shortened across the remaining cards, with every fact kept: the never-
  activated card's duplicate-licence and trade-off passages (58 and 51 words down to 22 and
  30), the Cloud PC prerequisite warning shared by the E3-to-E1, Exchange-only and F3-to-F1
  downgrades (45 down to 25), the Entra Suite step-up note (45 down to 23), the unlicensed
  OneDrive retention rules on hold-protected accounts (76 down to 30), and two disabled-
  account-on-hold passages (43 and 41 down to 29 and 30).
- New: cards that quote a figure while the account also holds a licence with no price on
  record now say so, rather than leaving the reader to assume the figure covers everything.
- A budget guard now runs with the test suite so assessment text cannot drift back. It bans
  the option-list run-on that no dashboard can break apart, and holds every scenario file to
  the number of over-long sentences it has today -- a number that may only go down.
- Follow-up corrections from the review of the above. The Frontline downgrade card's savings
  badge now appears only when the saving is actually booked; where the figure is conditional
  -- an unverified mailbox hold, or desktop installations that still need checking -- it stays
  in the text without a badge, so a conditional amount is never read as money already found.
  The new no-price-on-record note counts only licences genuinely missing from the price list;
  products that are free by design are no longer counted as unpriced. And four more long
  sentences are split: the forwarding-mailbox finding, the Exchange Kiosk and legacy-protocol
  coverage-gap notes, and the Business Premium add-on dependency note.
- **Test coverage**: 5,238 -> 5,307 Pester tests.

### v0.9.157 -- Shelfware and add-on cards: shorter cautions, every cost badge back

- Seven shelfware/add-on card shapes regain their cost badge: the Windows license waste
  cards (all five variants) and the Visio/Project downgrade-alternative and already-holds notes had prose
  continuing after the cost line, which suppressed the euro badge and produced run-on
  bullets of up to 55 words. The notes now precede the cost line and the longest
  sentences are halved (55 to 31, 53 to 27, 46 to 29, 45 to 26 words). The Copilot
  Business prerequisite note is split into readable sentences, and the seeded-Visio
  review names the seeded web app precisely. Ten files were measured branch by branch;
  the 49 already-compliant shapes are untouched. Figures, confidence levels, and
  assessment logic are unchanged everywhere.
- **Test coverage**: 5,216 -> 5,238 Pester tests.

### v0.9.156 -- Right-size assessment cards regain their savings badge

- The Business Standard downgrade cards' savings figure renders as its own euro badge
  again: the cross-route disclosures that used to trail the money line (hiding the badge
  and burying the figure mid-card) are compacted to one sentence each and now precede it.
  The E3-to-E1 cards get the same money-last treatment and drop a sentence that restated
  the headline. The co-held-Basic disclosure keeps its retention-neutrality note.
- The Frontline downgrade SharePoint caution and the Cloud PC guard on the Frontline
  pipeline card are shortened with every fact kept (storage caps, eligibility terms,
  the E3 alternative). Figures, confidence levels, and assessment logic are unchanged
  everywhere.
- **Test coverage**: 5,186 -> 5,216 Pester tests.

### v0.9.155 -- Shorter dormancy-family assessment cards

- The automation-account assessments no longer repeat their own conclusion: the sign-in
  citation folds into the opening sentence and a sentence that restated what the sign-in
  evidence already established is dropped (it still appears when that evidence is absent),
  bringing the longest cards within the report's sentence budget.
- The receive-only mailbox observation splits its 46-word sentence into a short evidence
  sentence and a separate conversion suggestion.
- On zero-activity cards where the assessment keeps a (cheaper) license, the Power
  Platform and Copilot caution notes now speak of "changing" rather than "removing" the
  license; full-removal cards keep their existing wording byte-for-byte.
- Two disabled-account-on-hold cards now show their conditional savings figure as its own
  line instead of it merging into the data-backup warning, and a cost hedge prevents a
  misleading EUR 0.00 estimate when no price is on file. Figures, confidence levels, and
  assessment logic are unchanged everywhere.
- **Test coverage**: 5,165 -> 5,186 Pester tests.

### v0.9.154 -- Option lists render as numbered one-line choices instead of run-on sentences

- Six assessment cards that presented their choices as a single long "Options: (a) ..., or
  (b) ..." sentence now present each choice as its own numbered "Option 1:" / "Option 2:"
  line on every surface: the disabled F-series account on litigation hold, the blocked
  shared-mailbox conversions (never-signed-in and dormant), the three unlicensed-data-at-risk
  variants, and the resource-mailbox review. The unlicensed-data cards also split their
  data-lifecycle facts (30/60/93-day deadlines, both pay-as-you-go rates, the archive-billing
  condition) into separate short sentences -- every figure and deadline is unchanged.
- Figures, confidence levels, and assessment logic are unchanged everywhere.
- **Test coverage**: 5,141 -> 5,165 Pester tests.

### v0.9.153 -- Shorter shared assessment notes, and hold cautions render as their own callout

- Four shared assessment-note fragments are compacted to one sentence each with every fact
  kept: the "no Defender for Office 365 policy found" determination (now also states in the
  same sentence that built-in mailbox protection remains on Office 365 E1), the
  cross-premises-archive hold note, the confirmed-litigation-hold caution, and the
  "no sensitivity labels configured" determination (which no longer runs over length when
  the suite carries a long regional edition name).
- The three shared hold/archive notes now render as their own highlighted NOTE/CAUTION
  callout on the dashboards instead of merging into the preceding finding sentence -- the
  finding stays a normal bullet and the caution stands alone. Figures, confidence levels,
  and assessment logic are unchanged everywhere.
- **Test coverage**: 5,133 -> 5,141 Pester tests.

### v0.9.152 -- Internal: assessment-text measurement harness (no assessment changes)

- Adds tools/Measure-AssessmentText.ps1, a read-only measurement of assessment card
  length against the dashboards' own sentence rules (run-on option lists in source; CSV
  segments over 7 sentences or carrying a 40+ word sentence). Groundwork for the
  assessment-text compaction series -- no card text, figure, or assessment changes.
- **Test coverage**: 5,121 -> 5,133 Pester tests (29th test file).

### v0.9.151 -- The Teams-free Microsoft 365 E5 editions regain family entitlements the catalogue had dropped

- Six Microsoft 365 E5 no-Teams catalogue rows were missing four entitlements every
  with-Teams edition of the same family carries (Azure Information Protection P1, Stream,
  and the two free Power Platform plans). Coverage reads and the redundant-license check
  now see them: a standalone AIP P1 held next to one of these suites is correctly assessed
  as covered by the suite, and a co-held E3-family or Office 365 E5 no-Teams suite is now
  recognised as fully covered by one of these editions (the same suite-covers-suite
  behavior the with-Teams family has always had). The Office 365 E5 no-Teams editions are
  deliberately unchanged -- that family does not bundle AIP P1.
- Guard hardening, no assessment change: a chained test now pins the
  zero-usage-to-Cloud-PC hand-off end to end, and the source-scan ban on re-inlined Cloud
  PC detector patterns catches the anchored single-family form it previously missed.
- **Test coverage**: 5,108 -> 5,121 Pester tests.

### v0.9.150 -- A failed identity lookup can no longer read as zero Defender coverage

- When the audit cannot resolve a recipient or expand a group that scopes a Defender for
  Office 365 policy (a throttled or failed lookup rather than a confirmed "does not
  exist"), the affected policy stage is now reported as unmeasured for that run instead of
  silently contributing zero coverage -- the same hedged treatment a failed policy fetch
  already receives. Assessments that key on Defender coverage (compliance gaps, downgrade
  netting) hedge accordingly instead of overstating savings or flagging false gaps.
- A recipient the service confirms does not exist stays a measured negative (unchanged),
  and a transient lookup failure is no longer remembered for the rest of the run.
- **Test coverage**: 5,091 -> 5,108 Pester tests.

### v0.9.149 -- Every compliance netting now asks whether another license keeps the capability; activation evidence reaches the E3-to-E1 cards

- The remaining downgrade assessments that subtract replacement security-license costs (the
  frontline review's standard path, both E3-to-E1 assessments, the Exchange-only downgrade)
  now ask whether another held license keeps providing the capability after the swap --
  and whether that license is itself already booked for removal by another finding. A seat
  keeping Defender for Office 365 through a co-held license no longer has a replacement
  cost subtracted, releasing understated savings; a license another card removes never
  counts as the keeper. The Business Standard downgrade was verified to owe no such
  netting at all.
- Both E3-to-E1 cards now state what the Activations report actually shows: existing
  desktop activations are named with a verify note, a confirmed zero strengthens the
  no-desktop evidence, and nothing is claimed when the report was not collected. Figures
  are unchanged -- this is evidence on the card, not a money change.
- The zero-usage right-size figures are no longer booked when the Microsoft 365 Apps usage
  report was not collected -- the card presents the figure as a conditional review instead,
  completing the v0.9.146 treatment for the last two arms that still booked on that state.
- A user absent from a successfully collected apps report is a measured zero again in the
  frontline review and the Business Standard downgrade (previously silently skipped or
  given a false "data is missing" card).
- A Windows 365 Frontline / Shared Use holder is now routed like an Enterprise holder by
  the frontline review's Cloud PC guard -- and where the held suite already is the guard's
  E3 answer, the seat keeps its standard F3 finding (licensing-clean for Frontline) instead
  of being silently dropped, with F1 never offered (it is absent from the Frontline
  qualifying list).
- Repo hygiene: the last trace of the never-used Supabase scaffold left .gitignore.
- The frontline review's archive rescue is now Cloud PC dependency-aware: a Cloud PC holder
  (Enterprise or Frontline / Shared Use) whose prerequisites come from the suite being
  downgraded is routed to the archive-capable E3 target that keeps them, instead of an
  E1/Business Basic rescue that would break the Cloud PC -- with a review card, never a
  booked figure, when no cheaper target satisfies both constraints.
- The E3-to-E1 Cloud PC block card now carries the same activation evidence as the main
  card, and the zero-usage review's two remaining no-figure arms (a blocked or
  break-even downgrade) hedge their zero-activity claim when the apps report was not
  collected -- text only, no figures move.
- **Test coverage**: 5,004 -> 5,091 Pester tests.

### v0.9.148 -- Windows 365 Frontline gets the same downgrade guard as Enterprise; unpriced Cloud PC text and right-size wording cleaned up

- Downgrades that strip Intune, Entra ID P1 or Windows Enterprise (the zero-usage E1
  right-size, E3-to-E1, the Exchange-only downgrade, F3-to-F1) already refused to fire for a
  Windows 365 Enterprise holder, whose Cloud PC needs those prerequisites. Windows 365
  Frontline / Shared Use has the same requirements per Microsoft's licensing but was
  invisible to that guard -- a Frontline holder could be offered a swap that would break the
  Cloud PC. All four assessments now share one prerequisite check covering both editions,
  and the cards name the edition actually held instead of calling every Cloud PC "Windows
  365 Enterprise". Windows 365 Business needs no prerequisites and is deliberately
  unaffected. Microsoft pools Frontline licenses at the tenant level rather than assigning
  them to users, so this is defensive hardening -- no live tenant figure changes.
- The under-10-hours Cloud PC card no longer renders "(EUR 0.00/mo)" or "a full reclaim
  would free EUR 0.00/yr" for a Cloud PC edition missing from the price list -- it names the
  pricing gap instead, and a mixed priced+unpriced holder gets one clear figures disclaimer
  at Review instead of two overlapping notes at Medium.
- The zero-usage right-size cards' storage and compliance notes no longer close with
  "before removing the license" on cards that keep a license: the storage note now asks the
  reader to verify the replacement plan's storage limits, and the compliance note states
  that the replacement plan must still carry the Entra ID P1 / MDO P1 entitlement (or the
  account be excluded from those policies first). The full-removal card keeps its original
  wording unchanged.
- The license right-sizing view now names the no-Teams Office 365 E5 target by its real
  Microsoft part number, so the dashboard shows "Office 365 E5 EEA (no Teams)" instead of a
  raw internal spelling; the price list's duplicate row for the misspelled variant was
  removed (same price, one product).
- **Test coverage**: 4,970 -> 5,004 Pester tests.

### v0.9.147 -- Compliance netting asks what a downgrade actually takes away; disabled-account cards disclose an unevaluated Defender check

- The Business Premium review and the Frontline rescue path both subtract the cost of
  replacement security licenses (Entra ID P1, Defender for Office 365 P1) from their
  downgrade savings. Both previously netted on the dependency signal alone -- without asking
  whether the seat actually LOSES the capability. Both now ask three questions before
  netting: is the user in scope, does the license being downgraded actually grant the
  capability to this user (an admin-disabled service plan grants nothing), and does another
  held license keep providing it afterwards. A Business Premium seat that also holds EMS
  keeps Entra ID P1 through it, so no replacement cost is owed -- previously that single
  netting silently zeroed the entire downgrade figure on any tenant with a tenant-wide
  Conditional Access policy (up to EUR 76.32 per seat per year released).
- A license that another finding on the same user already books for removal (for example a
  standalone Entra ID P1 flagged as redundant with the suite) does not count as a surviving
  provider -- otherwise the report would book the removal and a release that depends on that
  same license staying, and following both would leave the seat without the capability.
- The survivor check is a new shared helper that fails closed: an unknown or unpriceable
  co-held license keeps the netting (understates, never invents a saving).
- Disabled-account cards now carry the "MDO policy scope was not evaluated" note on runs
  where the Defender policy collection failed or Exchange Online was skipped -- including
  the early review card that every cloud-mailbox disabled account receives on a -SkipEXO
  run, which previously hedged litigation hold but said nothing about MDO.
- A partial Defender policy collection failure (a rule that could not be evaluated while
  its query succeeded) now also reaches the end-of-run warning summary, once per run,
  instead of only the transient console line.
- **Test coverage**: 4,925 -> 4,970 Pester tests.

### v0.9.146 -- A failed Microsoft 365 Apps usage report never reads as measured-zero app usage in four more assessments

- When the Microsoft 365 Apps usage report fails to download, every user's desktop, web and
  mobile app-usage flags read as false -- indistinguishable from a measured zero. Four
  assessments still treated that state as evidence: the E1/Business-Basic-to-Frontline
  downgrade booked its delta on an unestablished "web/mobile only" premise (when Teams
  device data survived the failure), the standalone-Teams reclaim asserted "no use of
  Office for the Web" and booked the full license cost, the stale-activation review claimed
  "zero app usage" as fact, and the zero-usage assessment's full-cost paths (including the
  abandoned-device reading) counted the unmeasured flags as confirmed silence.
- All four now check whether the report was actually collected. On a run where it was not:
  the Frontline downgrade presents a review card with the figure as a conditional and the
  surviving Teams evidence named; the standalone-Teams reclaim routes to its existing
  review card, which no longer claims the bundled workloads "show activity" when nothing
  was measured; the stale-activation card states that usage could not be measured (and its
  active-elsewhere note no longer concludes "stale device activations" from evidence the
  same card declares unestablishable); and the zero-usage full-cost paths present review
  cards naming the unread report. A user merely absent from a successfully collected
  report is still a measured zero -- nothing changes on healthy runs.
- The Frontline review card for a Microsoft 365 F1 target now carries the same
  capability warning as its measured siblings (no mailbox rights, view-only web apps, no
  Power Apps/Automate) -- a price figure alone cannot convey what that plan strips.
- **Test coverage**: 4,898 -> 4,925 Pester tests.

### v0.9.145 -- Five assessments stop deleting live findings over unrelated or zero-value cards; Audio Conferencing aligns its evidence standard

- Five cross-assessment deferrals (E5 Voice, Audio Conferencing shelfware, E3-to-E1
  downgrade, Exchange-only downgrade, bundle consolidation) previously stood down whenever
  certain other assessments produced ANY card for the user -- including cards that booked no
  savings, kept the license in place, or concerned a completely different license the user
  also holds. Each deferral now checks that the earlier finding actually books savings AND
  names the same license before standing down. Ordinary shapes this releases: an E3 seat
  co-held with Power BI Pro (where the E5-consolidation review card, which books nothing,
  deleted the E3-to-E1 downgrade outright), a two-suite holder where the frontline review
  claimed the E5 while the E3's downgrade vanished, and every Audio Conferencing finding on
  tenants without PSTN call-log consent.
- Two deferral terms were removed outright rather than refined: the frontline "blocked"
  review and the E5-consolidation review always book zero and always keep the source
  license, so no refinement of those terms could ever have an effect.
- The Audio Conferencing shelfware assessment now applies the same evidence standard as its
  E5 Voice sibling: on tenants where the PSTN call log was not collected, Teams VoIP
  activity cannot establish that dial-in conferencing is unused, so the card presents its
  figure as a conditional review instead of booking it. Findings backed by the real call
  log are unchanged.
- The E3-to-E1 downgrade now also defers to the duplicate-license finding when that finding
  already books the same license's full cost as redundant -- the two cards were
  contradictory advice about one license.
- **Test coverage**: 4,856 -> 4,898 Pester tests.

### v0.9.144 -- A partly failed Defender for Office 365 policy collection now reads as unmeasured, not as confirmed-zero coverage

- The Defender for Office 365 policy evaluation queries four policy families (preset security
  policies, Safe Links, Safe Attachments, anti-phishing). Previously, if any of those queries
  failed -- for example an RBAC role gap on one cmdlet -- the run still reported MDO scope as
  fully evaluated, so a user whose covering policy sat in the failed query read as having
  confirmed-zero MDO coverage. The five assessments that key their safeguards on that state
  (shared-mailbox removal, disabled-account removal, zero-usage right-sizing, the frontline
  review, and the Business Premium security review) then presented confident figures with no
  MDO caveat and no precautionary netting.
- Each policy family's collection outcome is now tracked individually, and MDO scope is
  reported as evaluated only when all four succeeded (a rule that could not be individually
  evaluated also counts as a failure of its family). On a partial failure the five
  assessments' existing hedges and precautionary netting engage, exactly as on a run where
  Exchange Online was never connected -- no assessment wording changed, only when the
  safeguards fire. Policies that WERE collected still count in full: a measured positive is
  never discarded because a sibling query failed.
- A failure of the built-in-protection query alone deliberately does not flip the state:
  Microsoft's free built-in preset creates no licensing dependency and is excluded from every
  coverage count, so its absence cannot change any assessment's answer.
- The run output now warns which policy families failed when MDO scope ends up unmeasured,
  alongside the existing per-query skipped-data entries.
- **Test coverage**: 4,843 -> 4,856 Pester tests.

### v0.9.143 -- Dashboard tiles put euros on the right card; exec arbitrage rows show their own money; variant spellings reach five more assessments

- The dashboard's dormant Cloud PC and background-sync findings now carry their own assessment
  categories on every surface: previously a dormant Cloud PC's full-cost figure was booked
  under the "Under 10 connected hours" tile (with the Dormant Cloud PC tile listing the same
  users and no money), and background-sync seats' euros sat under Zero M365 Usage. The
  executive summary's Tier-1 totals are unchanged by construction (the zero-usage row now sums
  both categories), the customer XLSX shows the two Cloud PC lenses as separate pivot rows,
  and tile membership no longer leaks onboarding-watch users into unrelated tiles (the tile
  map now derives each row's primary finding the same way the savings gate does).
- The four license-arbitrage lines in the executive summary (E1-to-Basic, E3-to-E1,
  E3-to-Business-Premium, Apps arbitrage) now show only their own finding's figure, read from
  the per-finding savings breakdown, instead of each user's whole-row total -- euros belonging
  to co-fired findings no longer inflate those display lines. Reconciled subtotals were
  already correct and are pinned unchanged.
- A Cloud PC edition with no row in the current price list is no longer presented as a
  High-confidence removal candidate showing EUR 0.00 -- the card names the pricing gap and
  asks for the cost to be confirmed before acting.
- Five assessments now recognise the modern, EEA, no-Teams, HUB and COMM license spellings
  they always meant to cover: the disabled-account litigation-hold guidance (including the
  correction that Microsoft 365 F3 / F1 editions cannot do Inactive Mailbox conversion), the
  MDO-P1-in-E3 packaging caveat, the E3 compliance-coverage review, the OneDrive-ceiling
  remedy (no more suggesting an E3/E5 upgrade to a no-Teams E3 holder), and the
  frontline-stack review. The Plan-1-plus-Archiving reclaim path also recognises the real
  standalone archiving add-on part number.
- **Test coverage**: 4,775 -> 4,843 Pester tests.

### v0.9.142 -- A failed apps-usage report never reads as "no desktop"; Copilot evidence is product- and read-aware

- When the Microsoft 365 Apps usage report was not collected, every user's desktop-usage flags
  read as false, so the E3-to-E1 downgrade booked its full delta on an unmeasured "web/mobile
  only" premise and the Exchange-only downgrade failed to stand down for real web-app users.
  The E3-to-E1 assessment now presents a review card naming the gap (with the figure as a
  conditional only -- and, for a Windows 365 Enterprise holder whose suite supplies the Cloud
  PC prerequisites, the condition also names that dependency, which is measured even when app
  usage is not); the Exchange-only downgrade stands down entirely, mirroring its existing
  Teams-device handling. A user merely absent from a collected report is still a measured
  zero -- behaviour there is unchanged.
- The Business Premium downgrade now nets the Defender for Office 365 P1 replacement cost as
  a stated precaution when policy coverage could not be evaluated this run (previously the
  gross delta was booked), reading the user's actual entitlements so a disabled service plan
  is never counted; the disabled-shared-mailbox reclaim gained the same "MDO policy scope was
  not evaluated" note its shared-mailbox sibling already carried.
- Microsoft 365 Copilot for Sales (a Dynamics 365 product whose usage is invisible to the
  M365 Copilot report) is no longer swept into the M365 Copilot assessment: a Sales-only seat
  previously booked a full reclaim at High confidence off the wrong report, and a Sales seat
  next to an unpriced education Copilot could be quoted at the Dynamics price. Dynamics
  Copilot products are outside this audit's scope and are no longer assessed.
- A mailbox with recorded reads but no sends or receives is no longer reclaimed as "zero M365
  workload activity" -- somebody is opening that mailbox, so the Copilot seat routes to the
  watchlist instead, and the watchlist card names the reads as its evidence.
- **Test coverage**: 4,737 -> 4,775 Pester tests.

### v0.9.141 -- Cross-assessment deference is license-precise; add-ons are never booked twice beside a whole-account downgrade

- A shared mailbox, room or equipment account holding a premium suite plus an interactive
  add-on (Copilot, Visio, Power BI, Teams Premium) was booked twice: the whole-account
  downgrade to Exchange Online Plan 2 already prices every held license into its figure, and
  the add-on's own shelfware/overlap assessments then booked the same add-on again -- the sum
  hit the account's annual-cost cap and silently erased the Exchange Online remainder the
  downgrade card promised to keep. The whole-account claim now names every priced license it
  consumes, and the add-on assessments (shelfware, Copilot pipeline, Visio-seeded, Power BI
  Pro/Premium-Per-User) stand down for exactly those licenses -- and only those.
- The sign-in-hygiene review (a zero-saving observation) no longer suppresses the no-Teams
  and standalone-Teams findings on the same seat -- real figures were being deleted by a card
  that books nothing.
- Cross-assessment deference between the downgrade routes is now license-precise: a claim on
  one seat no longer deletes an unrelated co-held seat's finding (e.g. an E5 claimed for a
  Frontline right-size no longer silently drops the co-held Office 365 E3's E3-to-E1
  assessment), and zero-saving hedge cards no longer delete real alternatives (an email-only
  E5 seat on a tenant without the PSTN call log now gets its standalone-Exchange assessment
  beside the voice review, where previously it got only the review). The Windows-license
  reclaim beside a bundle consolidation is deferred only when the consolidation actually
  books that same Windows license.
- **Test coverage**: 4,667 -> 4,737 Pester tests.

### v0.9.140 -- Variant license spellings carry their real bundled plans; Frontline downgrade nets MDO as a precaution on unverified runs

- Ten variant SKU spellings (the EEA no-Teams E5 editions including the without-Audio-Conferencing
  and with-Calling-Minutes forms, both 500-seat HUB bundles, two no-Teams Office 365 E1
  spellings, and the EEA E3 Unattended license) previously expanded to no bundled service plans
  at all, so their holders were assessed as if the suite included nothing: compliance-gap
  findings priced Entra ID P2 / MDO P1 the suite already bundles, the Frontline downgrade
  skipped its MDO netting (roughly EUR 97.68/yr overstated per affected holder), and Cloud PC
  prerequisite checks read Intune / Entra ID P1 as missing. Each spelling now carries its own
  bundled-plan row derived from its family (no-Teams editions carry no Teams plan;
  without-Audio-Conferencing editions carry no Audio Conferencing plan), and a drift guard
  fails by name if a future spelling arrives without one.
- The EEA no-Teams Microsoft 365 F1 row was incomplete (identity plans only) -- its holders now
  get the SharePoint Kiosk and rights-management plans the edition includes, which also revives
  the OneDrive Kiosk 2 GB ceiling warning for them.
- The Frontline downgrade (E3/E5 -> F3/F1) now nets the MDO P1 replacement cost as a stated
  precaution when Defender for Office 365 policy coverage could not be evaluated this run and
  the source suite bundles MDO -- previously the figure was overstated by the whole replacement
  cost on such runs. When that precaution alone erases the saving, a review card says so
  instead of the finding disappearing.
- **Test coverage**: 4,631 -> 4,667 Pester tests.

### v0.9.139 -- No-activity right-sizing never books a retained Cloud PC; background-sync reads sign-in evidence

- The no-activity right-size figures (the E3 and Office 365 E1 suggestions for a signed-in
  user with zero workload activity) no longer count a held Cloud PC license's own price as
  suite waste: the same card that says the E3 target "meets Cloud PC prerequisites" was
  booking the Cloud PC as removed. The Cloud PC subtotal is now excluded from both deltas and
  the card names the retained Cloud PC license(s) and the excluded monthly cost. On a stack
  whose only paid licenses are Cloud PCs, the card no longer claims the license "includes
  Windows 365 Enterprise prerequisites" (those come from a suite the account does not hold).
- The background-sync finding (OneDrive syncing in the background with zero interactive
  activity, previously always a full-cost reclaim) now reads the evidence that contradicts an
  abandoned-device reading: a seat holding a Cloud PC license is handed to the Cloud PC
  utilization checks instead (which previously could never assess these seats), and a seat
  with an Entra sign-in inside the last 30 days gets a review-only card that claims no saving.
  A Cloud PC seen only through the usage report (grace period, license already removed) is
  deliberately NOT handed off and keeps an assessment.
- The expensive-cold-storage note no longer closes with license-removal advice on a seat whose
  sibling assessment recommends keeping a (cheaper) license -- the mailbox/OneDrive data
  advice stays, the license question defers to the right-size assessment on the same account.
- **Test coverage**: 4,607 -> 4,631 Pester tests.

### v0.9.138 -- Internal hardening: one winner-selection implementation, quieter per-user logging

- The assessment category shown for a user and that user's winning assessment (tier, confidence)
  are now decided by a single shared implementation with a guaranteed tie-break (first listed
  wins), removing a latent PowerShell sort-stability edge where the two could in principle
  disagree on a priority tie. No assessment text, figure or column changed.
- The per-user scenario summary log line moved from INFO to DEBUG -- on large tenants this
  removes roughly one synchronous disk write per assessed user; run with `-VerboseLog` to see
  the lines again.
- Removed two pieces of dead machinery: the legacy plain-text recommendation branch in the
  scenario engine (a scenario returning plain text now surfaces as a loud warning instead of
  being silently wrapped), and an unused copy of the rule-pack data the SKU loader parsed on
  every run (the summary engine loads it itself and remains the single consumer).
- **Test coverage**: 4,596 -> 4,607 Pester tests.

### v0.9.137 -- Microsoft 365 Copilot is priced under both of Microsoft's String IDs

- The `M365_Copilot` spelling ("Microsoft Copilot for Microsoft 365" -- the same product as
  `Microsoft_365_Copilot`, which Microsoft lists under two String IDs) now carries the same
  EUR 27.30 price row, so a tenant that reports the seat under that ID gets the Copilot reclaim
  and watchlist figures instead of the "not in the current price list" note.
- The dashboard's Copilot-investment tile follows automatically. The unpriced-licence guard
  added in v0.9.131 stays in place (its tests now exercise it through a synthetic spelling).
- **Test coverage**: 4,594 -> 4,596 Pester tests (two positive-path tests for the newly priced spelling).

### v0.9.136 -- Test fixtures start from the same empty policy fields the assessment does

- Internal quality only: every hand-built test user now starts with empty Conditional Access,
  risk-policy and Defender policy fields, exactly as the assessment initialises them, so a test
  can no longer drift into a policy-in-scope branch by accident; one test that relied on that
  accident now states its premise. Three guard tests pin the contract. No assessment text,
  output or figure changed.
- **Test coverage**: 4,591 -> 4,594 Pester tests.

### v0.9.135 -- Two assessments stop quoting a saving they do not book

- **Business Premium inversion** (Business Standard + add-ons vs Business Premium) and **Entra
  Suite consolidation** (Entra ID P2 + Governance) keep their figure visible when a competing
  assessment on the same license already books the saving -- but the figure now reads as
  "would otherwise save about ..." rather than "Potential savings: ...", so the card's wording
  and its booked amount agree. Every such fork in the assessment now follows the same rule.
- **Test coverage**: 4,587 -> 4,591 Pester tests.

### v0.9.134 -- The check catalogue re-verified, row by row, against the assessment code

- **Every row of [SCENARIOS.md](SCENARIOS.md) was checked against the scenario that implements it**
  (trigger population, thresholds, the product proposed, what is booked and what is only
  reviewed). The catalogue now lists **156 checks**: one row per distinct finding a customer can
  see on an assessment card.
- **Corrected**: rows that had drifted from the code -- among them three that stated the opposite
  of the assessment (a hold-bound mailbox's license is retained, not removable), thresholds
  (Exchange Plan 2 right-sizing at 45 GB; external sharing at 25 files, not a percentage),
  product names (the No-PSTN E5 variant; Teams Shared Devices for shared mailboxes only), and
  counts or ratios the code does not use (suite inversion fires on one add-on; no fixed
  "75% cheaper" or "EUR 500 / 5%" gates).
- **Removed** (the old catalogue had 165 rows: 164 numbered plus sub-row 44b): 12 rows describing
  checks that were never built or have been retired (unlicensed
  shared-mailbox size, unlicensed automation/admin accounts, OneDrive Plan 2 downgrade, four
  usage-observation variants, trial expiry and licence-queue rows, an Entra Suite review).
- **Merged**: 17 rows that described the same code branch twice (forwarding mailbox x2, external
  sharing, compliance coverage, Copilot "not in report" variants, scoped vs tenant-wide CA, the
  unlicensed/licensed variants of the PIM/CA/MDO compliance branches, and the a-la-carte union row).
- **Added**: 20 checks the catalogue never listed -- premium suites on non-human accounts, the
  E1/Business Basic Frontline downgrade, Defender and Power BI Pro overlap with E5, stale and
  never-activated Apps, stale sign-in, onboarding watch, shared-mailbox conversion, the large-data
  observation, Cloud PC prerequisites, the combined CA + MDO gap, standalone Audio Conferencing,
  the three Purview DLP scope findings, Purview Suite for Business, and the shared-mailbox archive
  and Defender-Suite retain/review cards.
- README's per-area summary table follows the new catalogue. No assessment, output or test
  changed (4,587 Pester tests).

### v0.9.133 -- Documentation reorganised: a short README, a full changelog, a check catalogue

- **README.md** is now a navigable overview -- contents, a quick start, what the assessment
  collects, requirements, setup, usage, outputs and the current release -- instead of a
  4,000-line scroll. Nothing was dropped: the two long sections moved to files of their own.
- **SCENARIOS.md** carries the full catalogue of the 164 optimization checks, by area; the
  README keeps a per-area summary table that links to it.
- **CHANGELOG.md** carries the full version history (newest first); the README keeps only the
  current release's entry and links to the rest.
- No assessment, output or test changed (4,587 Pester tests).

### v0.9.132 -- The zero-activity review nets Defender for Office 365 for every edition that bundles it

- When Defender for Office 365 policy coverage could not be collected, the zero-activity
  right-size card nets the MDO P1 replacement cost as a precaution only for licences that
  actually bundle it. That entitlement read now also recognises editions whose own spelling
  has no catalogue row (EEA, no-Teams and HUB variants) by consulting the canonical edition --
  and only then, so a service plan an administrator has switched off is never re-admitted.
  Before this, such a holder's figure was overstated by the full MDO P1 replacement cost on
  every run where the policy fetch failed.
- **Test coverage**: 4,583 -> 4,587 Pester tests.

### v0.9.131 -- Copilot assessments: the right prerequisite for Copilot Business, and no EUR 0.00 cards

- **Microsoft 365 Copilot Business is checked against its own prerequisite list** -- Business
  Basic, Business Standard, Business Premium or Microsoft 365 Apps for Business (including the
  EEA / no-Teams editions of those plans). A Copilot Business seat on an Enterprise plan such as
  E3 now receives the prerequisite assessment, which names that rule; the Enterprise Copilot
  add-on keeps its broad qualifying list.
- **A Copilot licence with no price in the current price list is never shown as EUR 0.00.** The
  card names the licence as not priced, books no figure and asks for the cost to be confirmed,
  instead of quoting a zero amount at high confidence.
- The catalogue's Copilot list now carries Microsoft's documented `M365_Copilot` spelling
  ("Microsoft Copilot for Microsoft 365") and drops a spelling Microsoft does not publish; the
  dashboard's Copilot-investment tile follows the same list.
- **Test coverage**: 4,568 -> 4,583 Pester tests.

### v0.9.130 -- Copilot price list corrected

- **Microsoft 365 Copilot** is priced at EUR 27.30/month and **Microsoft 365 Copilot Business**
  at EUR 19.11/month (both were 26.00). Every Copilot figure -- the reclaim and watchlist cards,
  the Copilot tab's at-risk spend, the executive summary's Copilot rows -- now derives from
  these prices; because Business is now the cheaper of the two, a user holding both is
  assessed on the Business price (the tool's under-commit rule for a reclaim).
- No assessment logic changes.

### v0.9.129 -- Deferral guards that can actually fail, and the right product on every card

No measured change on the reference assessment run (every affected licence shape is absent
from it); the corrections protect tenants holding E5 voice, Teams Rooms, Entra P2, Business
Basic + Apps, standalone Exchange Plan 2 with archiving, or Windows Enterprise licences.

- **Three "stand-down" guards that could never fire were replaced by ones that can.** The E5
  voice, audio-conferencing, and Entra P2 reviews deferred to sibling assessments whose
  relevant cards always carry no savings by construction; those terms were removed and, where
  a real overlap exists, replaced by a licence-precise check against the sibling's actual
  claim -- restoring findings that were being silently deleted (one worth EUR 32.76 per user
  per year).
- **A retained shared mailbox can still be right-sized.** A shared mailbox that must keep its
  licence (over-size or active archive) now still receives the premium-suite-to-Exchange-Plan-2
  assessment -- the licence must stay, but not the expensive one; the card says so.
- **Rooms are assessed by the review that owns them.** Disabled rooms are no longer skipped,
  and a room holding a Teams Rooms licence is handed to the room review instead of receiving a
  whole-account Exchange downgrade that would have stripped a sign-in-prerequisite licence
  (an EUR 333.60 per device overstatement).
- **An E3 automation suite is no longer priced as a Copilot add-on**, and a Copilot reclaim on
  a multi-licence account quotes the cheapest genuine Copilot licence rather than whichever
  happened to be listed first (EUR 312 instead of EUR 1,008 in the measured shape).
- **Bundle-consolidation cards net out licences the duplicate review already claims** and stay
  visible with the reason stated instead of disappearing; the same review names the Windows
  licence actually held. Two further same-seat overlaps (archive review vs Exchange
  right-sizing; Business Basic + Apps consolidation vs Frontline downgrade) now book once.
- The Purview review names unmeasured Conditional Access as unmeasured on every arm.
- Review-round wording fixes: a retained shared mailbox's downgrade card names Exchange Online
  Plan 2 as the licence that stays; the Business Basic + Apps fork note names the edition
  actually held; a bundle-consolidation card's equation always shows the gross sum of the three
  licences it names, with only the saving netted; the Purview card's unmeasured-CA clause reads
  as a clause. A card that defers its saving to another assessment states the amount as what it
  "would otherwise save" rather than as a booked figure, and a Teams Rooms device's mixed
  add-on stack only claims the licences its figure actually prices.

- **Test coverage**: 4,484 -> 4,568 Pester tests.

### v0.9.128 -- Assessments read the evidence they claim to read

Measured change on the reference assessment run: one full-removal card (EUR 104.40) steps down
to a review, one Frontline figure (EUR 60.24) gains a verification hedge, and 37 forwarding
assessments no longer book a conditional EUR 3,964.44 over organized-meeting evidence.

- **A mailbox someone reads is no longer treated as a zero-activity mailbox.** The
  never-signed-in, dormancy, no-activity, and standalone-Teams reviews now count mailbox read
  activity as human evidence before proposing full removal -- while the shared-mailbox
  conversion assessments deliberately keep ignoring reads, because a mailbox read by delegates
  is exactly what a shared-mailbox candidate looks like. Each gate's choice is documented and
  pinned by tests in both directions.
- **Evidence that was never collected is no longer asserted as absent.** The forwarding review
  no longer books a full reclaim over a user who organizes meetings; the Cloud PC review no
  longer counts a directory sign-in as a Cloud PC connection; the Frontline reviews hedge when
  OneDrive size was not measured; the Exchange Kiosk review no longer books its saving when
  hold and archive were never checked; the archive review reads the archive's actual status.
- **Bundled security components are netted even for editions the catalogue lists without their
  own component breakdown** -- one Frontline rescue path overstated by EUR 97.68 per user per
  year for such editions; it now inherits the base edition's breakdown.
- **A licence already scheduled for reclaim no longer accrues a compliance-licence price**
  on the Intune enrollment-gap review; the gap itself stays visible with the reasoning stated.
- The shared-mailbox conversion offer on inactive Exchange accounts now names its size
  conditions instead of offering an unconditional free conversion.
- On a run where Defender for Office 365 policy coverage could not be collected, a
  zero-activity card for a user in Conditional Access scope no longer lists the MDO P1
  add-on as "required for compliance" one sentence before saying its coverage could not be
  evaluated; the precautionary netting is unchanged and the amount is still disclosed once.
- Review-round fixes: the never-signed-in automation card discloses when the Teams device
  report was not collected; a forwarding mailbox whose owner organized Teams meetings is no
  longer reclaimed at full cost on the low-email branch; the stale-sign-in card names the
  measured read count; a dormant Directory Synchronization account is assessed as a service
  account rather than a dormant administrator.

- **Test coverage**: 4,363 -> 4,484 Pester tests.

### v0.9.127 -- Teams-free editions are right-sized onto Teams-free targets

No measured change on the reference assessment run (it holds no Teams-unbundled editions);
the corrections protect EEA, HUB-channel, and no-Teams tenants.

- **Every right-sizing assessment now aims a Teams-free edition at the matching Teams-free
  target.** The Frontline, no-activity, Business Premium, and E1-to-Basic reviews previously
  proposed the with-Teams product for holders of a no-Teams edition -- silently reversing the
  customer's Teams unbundling and, in each case, understating the saving (between EUR 5.52 and
  EUR 38.88 per user per year depending on the assessment).
- **Edition detection is name-based, deliberately.** One catalogued developer edition would be
  misclassified by a component-based check (its catalogue entry omits a Teams component the
  real product includes, per Microsoft's own documentation); the name-based check is verified
  against the whole catalogue and pinned by tests so a future catalogue change fails loudly.
- **The E1-to-Basic review prices the edition actually held** rather than the with-Teams list
  price -- a naive widening would have booked 2.4x the true saving for a no-Teams E1 holder.
- Where a matching Teams-free target has no price in the current list, the assessment names the
  target and asks for pricing confirmation instead of quoting a figure -- including one silent
  gap on the Cloud PC path that the independent review reproduced and which is now covered by a
  dedicated test.
- Swap texts across the E3-to-E1 and F3-to-F1 reviews now always name the edition that was
  actually priced; HUB-channel editions joined the voice and audio-conferencing reviews'
  recognition lists.

- **Test coverage**: 4,276 -> 4,363 Pester tests.

### v0.9.126 -- One seat's saving is booked once, across every overlapping assessment

No measured change on the reference assessment run (the affected licence combinations do not
occur in it); the corrections protect tenants where two assessments used to price the same
licence twice.

- **Sixteen corrections ensure that when two assessments could each propose a replacement for
  the same licence, only one books the saving.** The telephony, Exchange right-sizing, archive,
  bundle-consolidation, suite-inversion, security-consolidation, legacy-protocol, standalone-
  Exchange, and bundle-opportunity reviews now stand down -- or keep their card with the figure
  explicitly carried by the owning assessment -- when an earlier assessment already priced that
  seat. Measured examples before the fix: one shared Plan 2 mailbox was booked twice for a
  combined figure close to double its licence cost, and one guest account's combined figure
  exceeded the total cost of every licence it holds.
- **Guest assessments now subtract, rather than double-count, licences another assessment
  already claimed** -- the netted figure excludes those licences' cost and the card says so.
- **Proxy evidence no longer books telephony savings.** The Teams Phone and E5 voice reviews
  book a figure only from authoritative call-log evidence; where only indirect activity data
  is available, the figure appears as advisory context instead.
- Where a card is kept alongside a deferral, it is because its content is genuinely distinct
  (for example, the legacy-protocol review keeps its security observations while the licence
  figure moves to the Exchange right-sizing assessment).
- The consolidation review's Office 365 E3 pick is no longer order-dependent between multiple
  held editions, and its Business Standard/Premium alternatives respect each edition's own
  Teams position.

- **Test coverage**: 4,131 -> 4,276 Pester tests.

### v0.9.125 -- The email-only review recognises every Microsoft 365 E5 edition

No measured change on the reference assessment run (it holds no E5-family licences); the
corrections protect E5 tenants on regional, channel, and no-Teams editions.

- **The email-only downgrade review now recognises the whole Microsoft 365 / Office 365 E5
  family** -- seventeen additional editions (no-Teams and EEA variants, HUB-channel and
  Calling-Minutes editions, the developer and education A5 editions) previously never reached
  the standalone-Exchange assessment at all.
- **Bundled security add-ons are always netted out of the savings figure, even for editions
  the catalogue lists without their own component breakdown** -- such an edition now inherits
  its base edition's breakdown instead of being priced as though it bundled nothing, which
  would have overstated one edition's saving by EUR 130 per user per year.
- Where several qualifying licences are held, the assessment prices one that is actually
  priceable in the current price list rather than whichever happens to be listed first.
- A licensing premise was re-verified rather than "fixed": moving a user from Microsoft 365 E3
  to Business Premium does **not** break a Windows 365 Cloud PC -- Business Premium is on
  Microsoft's own prerequisite-inclusion list -- and that fact is now pinned by a test so a
  future catalogue change cannot silently invalidate it.

- **Test coverage**: 4,115 -> 4,131 Pester tests.

### v0.9.124 -- A new observation: significant stored data on a barely-used account

One user on the reference assessment run gains this card; everything else is unchanged.

- **Accounts holding significant data with very low measured activity now get a data-hygiene
  observation.** Previously an account had to be completely inactive (covered by the
  cold-storage review) or pressing against a plan's storage ceiling (covered by the quota
  warnings) to be noticed -- a 15 GB mailbox or a 60 GB OneDrive on an account someone barely
  touches fell between the two. The new assessment names the measured activity against the
  tool's own low-activity thresholds, books no savings, and advises confirming the stored
  data is still required -- never removal.
- The card is structurally exclusive with the cold-storage review (zero-activity accounts stay
  there), always yields the primary slot to a real quota warning on the same account, and
  inherits the storage reviews' existing deference to removal and shared-mailbox assessments.
- Where the only measured signal is OneDrive sync traffic -- which a powered-on device
  generates without a person -- the card says so honestly instead of asserting the account is
  in use.
- The report guide's Storage Warning descriptions now cover both card kinds.

- **Test coverage**: 4,092 -> 4,115 Pester tests.

### v0.9.123 -- An unmeasured signal is named as unmeasured, plus six housekeeping corrections

No output changes on the reference assessment run; text-accuracy and robustness only.

- **The Purview utilisation review no longer asserts a telephony absence it could not measure.**
  Where the phone-system call log was not collected, its "no E5-exclusive workload usage"
  finding now claims only what was measured and states that telephony could be neither
  confirmed nor excluded; where the log was collected, the confirmed wording is unchanged. The
  same card also no longer states the unverified calling count twice.
- **An unpriced licence no longer renders "(EUR 0.00/mo)"** next to the sentence explaining
  that no price is on file.
- **Identity-only licence detection in the usage observations is consolidated** onto the shared
  helper the other scenarios already use, with the previous behaviour for edge populations
  explicitly preserved.
- **A run now summarises scenario-evaluation failures at completion** (one warning line naming
  the count) instead of recording them only in the per-user log entries.
- Assorted dead code removed (an unused licence list, an unreachable text branch, a duplicated
  list entry).

- **Test coverage**: 4,074 -> 4,092 Pester tests.

### v0.9.122 -- Chromebook Teams users are no longer invisible to the activity model

No measured change on the reference assessment run (it has no ChromeOS Teams usage); the fix
protects any tenant with Chromebook users.

- **Teams on ChromeOS now counts as web-client usage.** ChromeOS was the one device platform
  the activity model recorded without classifying, so a person whose only Microsoft 365
  footprint was Teams on a Chromebook could read as having no activity at all -- exposing them
  to full-removal assessments (and to dormant-account classifications) that were false for
  them. It is classified as web -- not desktop -- because Microsoft ships no ChromeOS desktop
  Teams client, so every assessment sentence about desktop clients stays true.
- **Chromebook-only users now reach the assessments that genuinely fit them**: the
  frontline-licence candidacy reviews treat them as the web-only population they are, and the
  web-only usage observation can name them.
- The platform model now carries an invariant test: every device platform the report records
  must classify into at least one usage category, so a future platform column cannot
  reintroduce this gap silently.

- **Test coverage**: 4,057 -> 4,073 Pester tests.

### v0.9.121 -- Zero-Teams findings read every Teams signal, and a report's absence is no longer mistaken for a user's silence

On the reference assessment run this removes EUR 465.72/yr of over-claimed savings -- 12 of 25
Teams-unbundling findings were firing for people demonstrably running the Teams client. The
other corrections have no measured effect on that run and protect other tenant shapes.

- **The Teams-unbundling and standalone-Teams reviews now read every collected Teams signal.**
  Both previously keyed "no Teams activity" on the chat/calls/meetings counters alone -- a
  person who organizes meetings, or who runs the Teams client on a device (including ChromeOS,
  which the device report records differently), read as zero and could be offered a switch
  that strips the client they demonstrably use.
- **When the Teams device report could not be collected, the affected assessments say so**
  instead of presenting the zero-activity finding as fully corroborated.
- **The email-only downgrade check no longer mistakes one user's absence from a loaded report
  for missing data.** It previously stood down whenever the individual user had no row in the
  Teams device report -- but a user with no Teams usage legitimately has no row there; that
  silence is an answer. It now stands down only when the report itself failed to download.
- **The E5 voice review agrees with its sibling about organized meetings.** Where the
  phone-system call log is unavailable, organizing meetings now counts as evidence the
  audio-conferencing capability may be in use -- matching the audio-conferencing review's
  existing treatment of the same evidence for the same swap.

- **Test coverage**: 4,030 -> 4,057 Pester tests.

### v0.9.120 -- The security-consolidation check names its E3 editions, and the F1 catalogue tells the truth

No customer figure moves on current data (verified against the reference assessment run); the
corrections protect other tenant shapes.

- **The Defender-Suite consolidation check now works from an explicit, reviewed list of
  qualifying Microsoft 365 E3 editions.** The old prefix match silently swept in US-government
  editions (where this consolidation SKU is not the applicable vehicle) and the Extra Features
  add-on, while missing the HUB-channel spellings entirely. Education editions remain out of
  scope; the unattended-automation edition remains in.
- **Microsoft 365 F1's catalogue entry no longer lists a mailbox service it does not deliver.**
  The bundle listing for all three F1 spellings now agrees with the capability model
  (calendar-only, no mailbox), so nothing downstream can re-derive a mailbox from the raw
  bundle data.
- **Assessments name the exact licence they price.** The Exchange-only downgrade now records
  which suite its figure was computed against, and the Business Premium security review only
  stands down when that exact licence was claimed -- an account holding Business Premium
  alongside a second suite keeps its independent Business Premium finding.
- **Licence spellings polluted with invisible characters can no longer sidestep the capability
  model.** A zero-width character in a licence identifier previously made the capability lookup
  miss, letting the raw bundle data answer instead.

- **Test coverage**: 4,009 -> 4,030 Pester tests.

### v0.9.119 -- Four corrections where an assessment trusted the wrong signal

No customer figure moves on current data; each change makes an assessment's evidence match its
claim.

- **Microsoft 365 F1 is calendar-only, and the tool now knows it.** F1's licence bundle carries
  an Exchange entry that exists for calendar and free/busy lookups, not a mailbox -- but the
  entitlement checks read the entry as "has a mailbox", so F1-only accounts could collect
  mailbox-quota warnings, archive-waste findings and hold caveats for a mailbox that does not
  exist. The capability model always said calendar-only; it now drives the answer, for all
  three spellings of the licence.
- **The Entra Suite Step-Up arithmetic now matches its own card.** The card says the Step-Up
  keeps the existing Entra ID P2 in place; the savings figure was computed as though P2 were
  dropped too, and the comparison gate could show a positive saving for a Step-Up that costs
  more than the licence it replaces. Both now follow the card. (No figure changes today -- the
  Step-Up has no list price on file yet.)
- **An unverified calling signal no longer hides a compliance finding.** The E5-utilisation
  review treated ordinary Teams calls -- available on any licence -- as evidence the E5 voice
  capabilities were in use, and silently withheld its "this user is outside every scoped DLP
  policy" finding on that basis. Only verified phone-system usage now counts; the unverified
  count is disclosed on the card as context, with a note that it did not justify the licence.
- **A downgrade proposal that books nothing no longer blocks a live alternative.** Where the
  Exchange-only downgrade produces a zero-saving review card (for example when Exchange data
  could not be verified), the Business Premium security review now proceeds instead of being
  silently suppressed by it.

- **Test coverage**: 3,978 -> 4,009 Pester tests.

### v0.9.118 -- Downgrades respect the Cloud PC, and savings are only booked on measured inputs

Two themes across five scenario files. Savings totals can only decrease (no path books more
than before): affected downgrades either stop booking a figure until a human confirms the
blocker, or route to the safer, cheaper-delta target.

- **A downgrade is never proposed at a price that would break the person's Cloud PC.** Windows
  365 Enterprise requires Intune, Entra ID P1 and Windows Enterprise from the user's base
  licence. Three downgrade assessments (E3 to E1, suite to standalone Exchange, F3 to F1) now
  check whether the licence being removed is what supplies those prerequisites -- and where it
  is, the assessment states the dependency and books no saving, keeping the would-be figure
  visible as a conditional. Where the held licence never supplied them (Office 365 family), the
  downgrade is unaffected -- a Cloud PC there runs on separately-held licences the downgrade
  does not touch. One false compliance card is also gone: a Microsoft 365 E3/E5 holder with a
  Cloud PC was told Windows Enterprise was missing because the check did not recognise the
  modern licence names.
- **The Exchange-only downgrade now sees every Teams signal.** Its "email only" test missed
  Teams client usage from the device report and meetings the person organised, so a Teams user
  could be offered a plan with no Teams at all. It also now stands down when the frontline
  assessment has already claimed the seat with real savings.
- **Savings are no longer booked on inputs that were never measured.** Where Exchange Online
  data is unavailable, the Exchange-only downgrade books no saving until hold and archive
  status are confirmed (both figures stay visible in the note); a mailbox whose size could not
  be measured is routed to the larger Plan 2 target whose ceiling holds under any true size;
  and the Defender for Office 365 replacement cost is netted out as a precaution, saying so
  plainly. Where the Conditional Access policy fetch failed, the assessment now says the
  dependency could not be checked instead of silently assuming there is none.
- **A nearly-full mailbox is no longer described as "at or above" a limit it is still below** --
  the routing note now says "approaching" for the band under 50 GB, matching the wording
  convention used elsewhere in the report.

- **Test coverage**: 3,888 -> 3,933 Pester tests.

### v0.9.117 -- Assessments stop describing active people as inactive

Five corrections, all of the same kind: an assessment stated something the collected data did
not support. No savings total changes; some assessments now appear for fewer people, and one
appears for more.

- **Organising Teams meetings now counts as being active.** The measure of "any Microsoft 365
  activity" summed email, chat, calls, files and sites -- but not meetings a person *organised*.
  Someone whose work is largely running meetings could therefore be described as having no
  activity at all. Four assessments were affected. The most damaging told such a person they
  showed "no readiness for AI-assisted productivity" and proposed reclaiming their Copilot
  licence; they are now correctly identified as active but not yet using Copilot, which is a
  training conversation rather than a removal. Another proposed removing a licence outright.
- **A mailbox that is being read is no longer described as unused.** One assessment measured
  only mail *sent and received*, so a mailbox someone was actively reading looked idle -- and
  the licence it proposed moving to provides a calendar with no mailbox at all. It now checks
  reads as well.
- **Where the licence assignment date is unavailable**, the new-account settling-in period could
  not be applied, and a licence assigned days earlier could be assessed as long-unused. The
  assessment now says so plainly, and withholds the figure it would otherwise have quoted for
  removing it.
- **Shared-mailbox conversion advice now warns about OneDrive content** before the licence is
  removed, matching the equivalent assessment elsewhere in the report. Conversion preserves the
  mailbox; it does not preserve OneDrive.
- **Frontline right-sizing no longer skips people flagged as dormant who are demonstrably still
  working** -- a colleague who runs meetings or whose device still connects in the background.
  This is the population frontline licensing is designed for, and an equivalent assessment was
  already treating it this way.

- **Test coverage**: 3,859 -> 3,888 Pester tests.

### v0.9.116 -- A tile that described the opposite of its own contents, and advice that contradicted the same report

Four corrections. None of them changes a euro total: one changes what an assessment says, two
change which assessments appear, and one is invisible -- dead wording that could never have
reached a report.

- **The stale-Intune-device finding sat under the wrong heading.** It was grouped under
  "Intune Shelfware", whose subtitle reads *"Intune assigned, no enrolled devices"* -- but
  that finding only appears when devices **are** enrolled and have stopped checking in. The
  tile and its guide entry stated the opposite of the cards inside it. It now has its own
  heading, "Intune Device Reclaim", with wording that matches what it actually found. The
  original heading is unchanged for the assessment it genuinely describes.
- **That same finding could contradict a removal.** It suggested reclaiming a per-device
  Intune license on an account another assessment proposed to unlicense entirely. It now
  steps aside when a full removal has already been proposed -- but deliberately stays when
  the other assessment only proposes a smaller license, because in that case the account
  keeps its licensing and the idle device is still worth recovering.
- **The Frontline right-sizing assessment was guessing.** It tried to avoid contradicting a
  removal by inferring one from usage data rather than checking whether one had actually
  been proposed. The check could never fire, and it was not the check its own description
  claimed. It now looks at the real assessments for that account. Some accounts will no
  longer receive a Frontline suggestion alongside a removal; none will receive a different
  figure.
- **Dead wording removed** from the stale sign-in assessment -- a sentence that could never
  reach a report under any input. No report changes.

- **Test coverage**: 3,839 -> 3,859 Pester tests.

### v0.9.115 -- No assessment quotes a price it does not have

Four places could put a number in front of you that Microsoft never published.

- **Teams Premium alongside Copilot.** Microsoft sells Teams Premium under several names and
  only one of them has a published list price in the tool's price file. A customer holding one
  of the others saw "EUR 0.00/mo ... Annual savings: EUR 0.00" presented with high confidence --
  a saving of nothing, stated as fact. The finding still appears, because the overlap with
  Copilot is real either way, but it no longer shows a price, books no saving, and names the
  licence whose price is missing so it can be checked.
- **Intune enrolment gaps.** Where the per-device licence had no published price, the review
  substituted the per-user price and labelled it "(Device)" -- roughly four times too high. The
  device option is now named without a figure instead.
- **Power BI Premium Per User.** Where the cheaper add-on had no published price, the review
  invented one as half the full price and reported the difference as a real saving. It now says
  the add-on may be sufficient and that no price is on file.
- **Defender for Office 365 policy counts** on two cards included Microsoft's free built-in
  protection preset, which every mailbox gets automatically and which creates no licensing
  requirement. Those counts were overstated by one; they now match what the customer actually
  pays for.

The first and last of these change figures you may have seen on a previous report. The two
middle ones could not occur with the current price file -- they were fixed because a future
price change would have made them live.

- **Test coverage**: 3,830 -> 3,839 Pester tests.

### v0.9.114 -- Consolidation and downgrade options now name the right edition, and stop where a mailbox is on hold

The previous release made four assessments recognise every edition of a licence. This one fixes
the other half of the same problem in four more places: recognising the edition a customer holds
is only useful if the replacement offered back matches it.

- **The bundle-consolidation review** (Office 365 E5 + EMS + Windows into one suite) always
  proposed the standard Microsoft 365 E5, whichever edition was held. A customer on the EEA
  no-Teams edition was quietly offered a suite that bundles Teams back in, and the saving was
  understated because it was measured against the dearer product. It now proposes the matching
  edition, including for the "without Audio Conferencing" variant, and says which position is
  preserved.
- **The E3-to-Business-Premium review** only recognised one spelling of Microsoft 365 E3, so
  holders of the modern and EEA editions were never assessed at all. It now recognises the whole
  family and proposes the Business Premium edition that matches.
- **The Purview review** suggested some EEA customers move to an *unattended automation* licence
  -- a product intended for scripted processes, not people. It also treated two Microsoft 365 E5
  editions as though they were Office 365, roughly doubling the figure quoted alongside them.
  Both are corrected; one figure appears where none did before, and one comes down.
- **The security-consolidation review** did not recognise the no-Teams editions of Business
  Premium, or the EEA editions of Frontline F1 and F3, so those customers were never offered the
  consolidation.

**Two safety corrections in the same area.** The E3-to-Business-Premium option is an Exchange
Plan 2 to Plan 1 move, and it was being offered without checking whether the mailbox was on
litigation hold or had an archive -- something the equivalent E3-to-E1 option has always checked.
It now stops in those cases. Separately, where a customer holds two editions of the same product,
the review no longer lets the order they happen to appear in decide which one is assessed.

No figures change for a tenant on the standard licence names.

- **Test coverage**: 3,784 -> 3,830 Pester tests.

### v0.9.113 -- Assessments recognise more licence spellings, and offer the matching edition

Microsoft sells the same product under several names -- the EEA "no Teams" editions, the HUB
channel variants, the education editions. Four assessments matched on a short hand-written list
of names, so a customer holding one of the other spellings was simply never assessed:

- **Never-activated and stale-activation reviews** now recognise every spelling of an
  Office-bearing suite, rather than the thirteen that happened to be listed by name.
- **The F3-to-F1 review** now recognises the EEA editions of Frontline F3.
- **The E3-to-E1 review** now reads the product catalogue's own list of E3 editions instead of
  three hard-coded names, so the no-Teams, HUB and education editions are all covered. The
  unattended-automation edition stays excluded on purpose: its usage is invisible to the
  activity reports the assessment relies on, so a "browser only" reading of it is not sound.

**Where an assessment proposes a swap, the replacement now matches the edition you hold.** This
is the part that matters most. Recognising an EEA no-Teams licence is only useful if the
suggested replacement is also a no-Teams licence -- offering a customer who deliberately
unbundled Teams a replacement that bundles it back would quietly undo that decision and misstate
the saving at the same time. Both the E3-to-E1 and F3-to-F1 reviews now choose the replacement
edition from the licence actually held, and neither will quote a figure against a replacement
with no known price.

Nothing changes for a tenant on the standard licence names.

- **Test coverage**: 3,758 -> 3,784 Pester tests.

### v0.9.112 -- Business Standard is now offered Business Basic, not a Frontline licence

A Microsoft 365 Business Standard user who only works in the browser and on mobile was being
offered Microsoft 365 F3 -- a Frontline licence built for deskless staff. The natural step down
from Business Standard is Business Basic, and it is better on every measure that matters:

- **It costs the customer less.** F3 is EUR 9.09 a month against Business Basic's EUR 6.37, so
  the Frontline route was also the smaller saving -- EUR 43.80 a year instead of EUR 76.44.
- **It keeps the mailbox and the files.** Business Basic keeps the 100 GB mailbox and 1 TB of
  OneDrive. F3 would have cut both to 2 GB.
- **It gives up only what the user is not using.** The whole finding is that this person never
  opens the desktop Office apps; Business Basic is Business Standard without them.

Business Premium is unaffected and still assessed for the Frontline route where that fits, and
nothing changes for Enterprise licences, where F3 remains the right target. Because this only
applies to Business-family tenants, it will not alter the figures on an Enterprise report.

- **Test coverage**: 3,752 -> 3,758 Pester tests.


### v0.9.111 -- Four places where an assessment contradicted itself about the same account

When one assessment says an account's licence should be reclaimed, every other assessment on
that same account has to agree. Four did not.

- **You are no longer asked to buy a licence for an account the same report says to remove.**
  A dormant account that sits in the scope of a Conditional Access, Defender for Office, or
  PIM policy was showing both findings side by side: reclaim the seat, *and* budget for the
  Entra ID or Defender add-on the policy requires. On the reference tenant one account was
  quoted EUR 109.68 a year of Entra ID P2 against EUR 76.92 of reclaim -- spending more than
  the saving, on a seat marked for removal. The gap is real and the finding stays visible,
  because the customer may well decide to keep the account; only the cost figure is dropped,
  with a line explaining that removing the account from the policy or role assignment is the
  more realistic route once the licence is gone. An account being *right-sized* to a cheaper
  licence is deliberately unaffected -- it keeps a licence, so it keeps the obligation.
- **A disabled admin account no longer gets advice about its day-to-day working habits.**
  The admin review card suggests running daily productivity work from a separate non-admin
  account. On an account already flagged as disabled and due for reclaim, that is advice for
  a person who is not there. A shared mailbox retained for a litigation hold still gets the
  card, because its licence is genuinely being kept.
- **A redundant licence is no longer counted twice on a shared mailbox or resource account.**
  Where an assessment already prices the *whole* account -- a shared mailbox being reclaimed,
  or a room account being moved down to Exchange Online Plan 2 -- that figure already includes
  any duplicate add-on sitting alongside it. The duplicate-coverage finding was adding the
  same money on top. It now steps aside, but only when the whole-account figure is a real one:
  on a mailbox retained for a hold, where nothing is being reclaimed, the redundant add-on is
  still independently recoverable and is still reported.
- **Storage warnings stop appearing on accounts being deleted.** "Consider archiving to stay
  under the quota, or upgrade to a bigger plan" is advice for a mailbox somebody is keeping.
  It no longer appears alongside a recommendation to remove that mailbox's licence -- including
  the narrow case of a shared mailbox sitting between 45 and 50 GB, which was close enough to
  the ceiling to trigger the warning but not large enough for the mailbox assessment to stop
  recommending removal. It is still shown wherever the licence is genuinely being kept: on a
  mailbox retained for a hold, and on an account being moved to a cheaper plan, where the
  mailbox size is exactly what decides whether the cheaper plan fits.

No savings figure changes anywhere in this release. The reference tenant's compliance
investment total moves from EUR 5,122.20 to EUR 5,012.52; the optimisation figure is
unchanged at EUR 38,559.

- **Test coverage**: 3,726 -> 3,752 Pester tests.

### v0.9.110 -- The light theme now applies to the whole page

Two dashboard fixes, both reported from a real run.

- **Selecting text in the light theme no longer paints a dark purple block.** The pages told
  the browser they supported "light dark" and to follow the operating system for the parts the
  browser draws itself -- the text-selection highlight, scrollbars, and checkboxes. On a machine
  set to dark, switching the report to light left those parts dark, so highlighting a table row
  produced an unreadable dark purple band. The browser is now told which theme is actually in
  use, so selection, scrollbars and form controls follow the button like everything else.
- **The header buttons are readable.** On the heatmap, "How It Works", "Guide" and the theme
  toggle were drawn in the dimmest text colour -- below the accessibility threshold for text at
  that size in either theme, and dim enough that the theme button was easy to miss entirely.
  They now use the same colour the remediation dashboard already used for the identical buttons.

- **Test coverage**: 3,723 -> 3,726 Pester tests.

### v0.9.109 -- The console no longer stutters during a run

The Microsoft Graph PowerShell SDK reports a progress bar for every single request it makes,
and never tells PowerShell when those requests are done. PowerShell therefore keeps the yellow
"Graph Request completed" banner reserved at the bottom of the terminal for the entire audit:
it permanently occupies several rows, repaints on every request, and makes the stage-by-stage
output appear to jump rather than scroll.

That banner is now suppressed. The audit's own two progress bars -- the sign-in profiling
stage's live counter and estimated time remaining, and the call-record paging counter -- are
deliberately kept, because those are the two stages that can run for several minutes with no
other sign of life. They remain the only things drawing a progress bar, so what you see during
a run is now the audit's own reporting rather than the SDK's.

Also silenced: a five-line "unapproved verbs" warning that appeared mid-run. Two of the
report generators loaded a shared module without the switch that suppresses it, which every
other load in the tool already passed.

- **Test coverage**: 3,714 -> 3,723 Pester tests.

### v0.9.108 -- Five places where a saving was claimed on evidence that did not support it

Every item here books, or misplaces, money. Four are corrections to what a figure claims; the
fifth puts a population back on the remediation plan.

- **Disabled shared mailboxes protected by Defender (010).** When Microsoft repackaged the
  suites in July 2026, Defender for Office 365 P1 became part of E3 and E5. This assessment
  only offered the "replace with a standalone Defender add-on" option when Defender came from
  a *separate* add-on, so a mailbox that got the same protection from its suite fell through
  to a plain "shared mailboxes typically do not require a licence" card -- full savings, no
  mention of the Defender coverage that removal would end. Where the protection comes from
  does not change the finding, so the netted option now applies to both.
- **Dormant accounts that still organise Teams meetings (040).** Organising a meeting is
  direct evidence a person is using the account. That signal was already respected earlier in
  the assessment, but three later branches -- two automation-account variants and the dormant
  admin card -- tested a narrower activity measure that does not count organised meetings.
  A real employee whose sign-in pattern happens to resemble automation, which is what a phone
  or personal laptop produces, could therefore be reported as a service account at the full
  annual cost of their licence, and it would be the only card they got.
- **New starters inside the onboarding window (100, 150).** Accounts between 30 and 59 days old
  already carry an explicit note that zero usage at that age is expected provisioning lag. The
  Copilot and Cloud PC assessments did not read it and reclaimed the add-on anyway, on exactly
  the evidence the onboarding note had ruled inconclusive. Those cards now stay on the report --
  the licence and its cost are still named, so nothing disappears from view -- but they claim no
  saving and say why, and invite a re-check once the account passes 60 days.
- **Large dormant mailboxes and OneDrive stores (050).** This card deliberately claims no
  savings of its own -- the money belongs to the zero-activity card beside it. Because of how
  the report reconciles full-removal findings, a card marked "no savings" at that level could
  be read as unpriced and silently fall back to the whole licence cost. Reclassified so it
  cannot, in the dashboard tile as well as the underlying finding -- the tile's grouping also
  drives which heading the assessment guide files it under.
- **Defender policy counts no longer include Microsoft's free preset.** Ten assessments
  counted the built-in protection preset alongside real policies when telling you how many
  Defender policies a licence change would affect. Built-in protection costs nothing and
  needs no licence, so including it overstated what was at stake by one on every affected
  card. (Found by review of the first fix above, which made one of those counts customer-
  facing far more often than before.)
- **Onboarding-window accounts now appear in the remediation plan.** They previously had no
  action mapped, and because they carry no savings and no compliance cost they dropped out of
  the plan entirely rather than showing up anywhere. On a 3,396-user reference audit this moves
  the plan from 347 to 365 users covered, with the recoverable total unchanged to the cent --
  they are a follow-up to re-check after 60 days, not a saving.

- **Test coverage**: 3,683 → 3,714 Pester tests.

### v0.9.107 -- Assessments recognise the EEA and no-Teams spellings of a licence

Microsoft sells the same product under several partnumbers -- the EEA "no Teams" editions, the
500-seat HUB editions, the "COMM" and unattended variants. Two assessments matched the plain
spelling only, so a tenant on any of those editions was silently skipped:

- **Frontline licensing compliance (082).** The check that finds desktop Office installed on a
  Frontline licence knew three spellings. A tenant licensed with the EEA or no-Teams edition of
  F1/F3 was never assessed at all. The same gap ran in the opposite direction on the same card:
  the exemption for users who legitimately hold desktop rights through another licence also
  matched plain spellings only, so someone holding, for example, Microsoft 365 E5 without Audio
  Conferencing alongside a Frontline licence could be reported for a licensing breach they do
  not have. Both directions now resolve the licence to its base edition first, and the card
  still names the edition actually assigned rather than the base it resolved to.
- **Shared mailboxes (020).** The check for "does this mailbox carry an Exchange licence at all"
  missed twenty editions, including the no-Teams and HUB editions of E3, E5, Business Basic,
  Business Standard and Business Premium. A shared mailbox on any of them was skipped here and
  picked up instead by the assessment that proposes an Exchange Plan 2 downgrade -- the wrong
  card for a shared mailbox.

Teams Rooms licences deliberately stay outside the shared-mailbox assessment: they do carry
Exchange, but a meeting-room device is covered by the room and resource assessment, where
"convert to a free shared mailbox" is not the right advice.

- **Test coverage**: 3,667 → 3,683 Pester tests.

### v0.9.106 -- One licence, one saving: three more places where the same SKU was counted twice

v0.9.104 fixed assessments that proposed two different swaps for the same *seat*. This release
fixes the closely related case where two assessments book savings against the same individual
*licence*, because the second one never checked whether an earlier assessment had already
claimed it:

- **Archive add-on already flagged as duplicate (070/210).** Since Microsoft's packaging update
  put archiving into the E3/E5 suites, Duplicate Detection (070) correctly flags a standalone
  Exchange Online Archiving add-on as redundant. Archive Waste (210) then flagged the very same
  add-on again, so a EUR 31.20 licence was counted as EUR 62.40 of savings. 210 now steps aside
  when 070 has already claimed that add-on. This applies to both of 210's assessments -- the
  Business Premium case reaches the second one, which the original bug report had missed.
- **Entra ID P2: downgrade or consolidate, not both (200/232).** An account holding Entra ID P2
  alongside Entra ID Governance got a P2-to-P1 downgrade from one assessment and an Entra Suite
  consolidation from another. They are alternative treatments of one licence, but both figures
  were counted. The Entra Suite consolidation now stays on the card as an option to compare --
  it simply no longer adds its own savings on top, and is marked for review so the two routes
  are weighed against each other rather than summed.

Three further assessments (Exchange Kiosk, Exchange Shelfware and Standalone Apps Review) each
carried their own hand-written copy of this same "has another assessment already claimed this
licence?" check. All three now share one implementation. Behaviour is unchanged -- this removes
the copy-paste drift that allowed the archive gap above to exist in the first place.

- **Test coverage**: 3,647 → 3,667 Pester tests.

### v0.9.105 -- Unmeasured data is no longer read as a clean bill of health

Several assessments treated a signal that was never collected as though it had been checked and
come back clear. Where that signal was a litigation hold, the result was a confident removal or
downgrade recommendation for an account whose hold status had never actually been verified:

- **Frontline Pipeline (080)** gained the litigation-hold gate, Exchange-Online-unverified hedge,
  and unmeasured-mailbox-size hedge that its sibling assessment already had. A blocked case now
  says which blocker applies instead of proceeding.
- **E3 to E1 (255).** A genuinely unmeasured mailbox size no longer books the full downgrade
  saving just because Exchange Online itself connected successfully.
- **No Activity (050).** The abandoned-device assessment now carries the same hold disclosure the
  file's other removal assessments use.
- **Non-Human Premium (025).** Room and equipment mailboxes on litigation hold were reachable
  only through a path that could not see their hold state; they now get a hold-aware card of
  their own rather than a downgrade recommendation.
- **Disabled Account (010).** An unmeasured mailbox size no longer renders as "(under 50 GB)"
  with the full licence cost booked as savings.
- **Business Premium Security Waste (260).** The "no Conditional Access policy scoped to this
  user" statement is now made only when the Conditional Access data actually loaded.

- **Test coverage**: 3,614 → 3,647 Pester tests.

### v0.9.104 -- The same-seat double-count guard now covers the rest of the catalog

v0.9.91 fixed two cases where two alternative ways to right-size one licence were both counted
as savings, because OutputWriter sums every Tier 2 assessment on a user -- two mutually
exclusive proposals for the same seat get added together instead of only one being counted. The
same root cause was still open in eight more places across the catalog:

- **Frontline vs. no-Teams suite (080/090).** Frontline Pipeline (080) and Teams Unbundling
  (090) can each independently propose a different swap for the same premium-suite,
  web/mobile-only, zero-Teams seat. 090 now steps aside once 080 has already booked a saving on
  that licence.
- **No-Teams suite vs. Business/E3 downgrade (090/145/190/255).** Business Downgrade (145),
  all three of Arbitrage's downgrade routes (190), and E3-to-E1 (255) each propose a different
  swap from the one Teams Unbundling (090) already booked -- Business Basic vs. Business
  Standard no-Teams, E1 vs. E3 no-Teams, and so on. All four now defer to a savings-bearing 090
  result.
- **Teams Phone rightsizing vs. shared-mailbox removal (020/025/105).** A shared mailbox already
  claimed by Shared Mailbox (020) or Non-Human Premium (025) no longer also gets a Teams Phone
  calling-plan downgrade (105) added on top.
- **Windows waste vs. bundle consolidation (185/215).** Bundle Consolidation (185) folds a
  standalone Windows licence into a suite and keeps it; Windows License Waste (215) proposed
  removing that same licence on top. 215 now steps aside once 185 has booked the consolidation.
- **Business Premium security waste vs. Frontline/no-Teams (080/090/260).** Business Premium
  Security Waste (260) gained the same Frontline defer 145 already had, plus a Teams Unbundling
  defer of its own.
- **Bundle opportunity vs. Apps arbitrage, and a duplicate-SKU guard (070/190/278).** Bundle
  Opportunity (278) now defers to a savings-bearing Apps Arbitrage (190) result on the same Apps
  licence, and separately stops double-claiming a standalone Apps SKU already flagged by
  Duplicate Detection (070).

Every guard only steps aside for a route that is genuinely booking a saving -- a blocked or
hedged assessment still leaves the alternative live, exactly as v0.9.91 already did.

One refinement beyond v0.9.91's shape: Frontline Pipeline (080) and Teams Unbundling (090) each
only ever propose a change for the *first* qualifying licence a given user holds, so a user
holding two different qualifying suites could have had an unrelated seat's finding wrongly
suppressed by a same-seat guard keyed on the assessment tag alone. Both scenarios now tag which
licence they actually priced, and every consumer checks that tag instead of just the
assessment's presence -- so a genuinely separate seat is never silently dropped.

- **Test coverage**: 3,577 → 3,614 Pester tests.

### v0.9.103 -- License Right-Sizing is now an action tile among the plan's phases

The separate License Right-Sizing tab has been folded into the remediation plan itself,
because a whole second page of cohort tables and population breakdowns was adding more
complexity than it was worth. It now appears where the rest of the work does: as one more
action tile in Phase 2, the phase for changes to confirm per user first, sitting alongside
the other packages and opening the same way. The tile states the annual difference that no
other package in the plan already covers, how many accounts are candidates, and how many of
them you have worked through.

Opening it shows the full detail: each account whose measured usage supports a different
base licence, biggest annual difference first, with the licence it holds today, the candidate
to consider, the yearly difference, and a marker where the remediation plan already covers
it -- plus one honest sentence for everyone else, saying how many accounts were validated as
correctly licensed and how many stay on their current licence. Clicking a row still opens the
same per-account evidence, and each row can be ticked off like any other item on the plan.
The proposal document carries the same finding as a short paragraph. A long phase column now
scrolls within the screen instead of running off the bottom of the page, with the phase
heading pinned in place while its actions scroll past.

### v0.9.102 -- Hybrid tenants: the right-sizing view says why held accounts stay held

The License Right-Sizing view reports how many accounts were held at the licence they hold
today because the usage a smaller licence depends on could not be measured. Where those
accounts keep their mailbox on premises, that is permanent rather than a gap in this run's
data collection: Microsoft 365's usage reports cannot see an on-premises mailbox at all. The
dashboard and the proposal document now both say so, and both state plainly that re-running
the assessment will not change it.

### v0.9.101 -- The License Right-Sizing section arrives in the remediation proposal document

The Word proposal document now carries the base-licence view the dashboard's License
Right-Sizing tab introduced: current base-licence spend against the smallest base each
account's measured usage supports, the split between amounts the remediation plan already
packages and amounts identified beyond it, and the ideal target mix as a cohort table (a
target whose list price could not be confirmed is marked and never booked as an opportunity).
The document accounts for every assessed user with honest counts -- candidates, validated as
correctly licensed, held by a licensing dependency, held at their current base (the document
states the count and points to the dashboard's per-user evidence rather than guessing at
causes), and offset by compliance add-ons -- and renders the same base-licence-only
disclaimer as the dashboard, from the same single source. The document never carries
per-user identities for this view; the per-user drill-down lives in the interactive
dashboard only. As everywhere in this series, these figures are candidate targets for
verification at Review confidence -- they are never added to the report's Optimization
Potential. Note for operators re-running older assessments: exports from before the
right-sizing columns were added still render this section, but the Conditional Access and
DLP add-back checks cannot be measured from them, so run a fresh assessment before acting
on its figures. Also note that several licence prices that earlier releases carried as
unpriced (zero) now have their real rates, so a re-run can legitimately show a higher
current base spend than an older report did -- that is a correction, not new spend.

### v0.9.100 -- The License Right-Sizing tab arrives on the remediation dashboard

The remediation dashboard gains a second tab: License Right-Sizing. It presents, at Review
confidence, the base-licence view the engine has been building -- the current spend against
the smallest base each account's measured usage supports, split into amounts the remediation
plan already packages versus amounts identified beyond it, with candidate cohort tiles per
target rung ("Ideal Microsoft 365 F3 candidates: N -- EUR X/yr delta") and a per-user
drill-down showing the current stack, the candidate target, the evidence, and every reason an
account was held where it is. Accounts are never silently dropped: every assessed user is
either a candidate, validated as correctly licensed, held by a licensing dependency, held by
a safety floor, or held because usage data was not measured this run -- and the tab says
which, with honest counts. The share-safe demo mode anonymizes every identity on the new tab
(verified field-by-field), and identity fields are not carried at all for accounts the tab
never renders. These figures are candidate targets for verification -- they are never added
to the report's Optimization Potential.

### v0.9.99 -- Target-license engine complete (internal; the view arrives with the next release)

The target-license engine now produces its full result: for every assessable account, the
smallest base licence the measured usage supports, the yearly difference against the current
base licence, and an honest split of that difference into amounts the remediation plan already
packages versus amounts identified beyond it -- reconciling exactly, to the cent, on real
assessment data. Accounts whose data did not load keep their current licence and say so; an
account with no licence at all is no longer counted as "could not be assessed". Compliance
add-ons the target would strip (Conditional Access, Defender for Office 365) are priced back
in before any saving is stated, and a capability the audit could not measure is never treated
as absent. Nothing visible changes in this release: the License Right-Sizing tab and document
section arrive next, and their figures will be presented for verification at Review confidence
-- they are never added to the report's Optimization Potential.

### v0.9.98 -- Target-license engine foundations (internal, no deliverable change yet)

Groundwork for the upcoming License Right-Sizing view: a new internal engine module that can
read a finished assessment and work out, per account, the smallest base licence the measured
usage actually supports -- with hard safety floors (litigation hold and archives, mailbox size
against the target's real quota, Cloud PC prerequisites, Teams-dependent add-ons, and any
account whose data sources did not load keeps its current licence and says so). Every no-Teams
target it can name is priced from its own confirmed price row -- a price is never inferred from
the with-Teams edition. Nothing in the generated deliverables changes in this release; the
engine ships dark until the License Right-Sizing tab arrives. This view will present candidate
targets at Review confidence for verification -- it never adds its figures to the Optimization
Potential.

The engine is now wired in: whenever the remediation plan or the remediation proposal is
generated, this base-licence view is computed alongside the phased plan and travels with it. It
reads only the finished assessment files -- no additional tenant access, no extra permissions --
and it is deliberately conservative, so an account whose usage data did not load, or whose target
price is unconfirmed, keeps its current licence and contributes nothing to the figures. Each
account's booked total is attributed to the same action the plan already packages it under, so
the two views cannot disagree about who is being moved where. If the calculation cannot be
completed for any reason it is skipped with a warning and the remediation plan is produced
exactly as before. Nothing is rendered yet -- the License Right-Sizing tab and the matching
proposal section arrive in the next two releases.

### v0.9.97 -- Copilot Active moves to the Copilot tab, and the two user counts agree

The dashboards now treat "Copilot Active" as what it is: a usage observation, not a licence
finding. An account whose only assessment was that it uses Copilot productively no longer
appears in the assessment views at all -- those accounts are reported on the Copilot tab,
where Copilot adoption is already analysed in depth. Accounts that carry a genuine saving or
compliance cost stay exactly where they were, and the Copilot Active category card now counts
only those, so the number on the card and the list behind it agree.

That move also settles a contradiction between two headline numbers. The Overview figure
counted users with an actionable finding while the by-user tab counted a slightly wider set,
so one report showed two different totals for what read as the same thing. Both were correct
for what they measured, but only one population is worth putting in front of a reader, and
the two now converge on it; the wider heading has been retired. On assessment cards, a
Copilot-Active note sitting alongside a real finding no longer takes a segment and a label
chip of its own, since the finding it accompanies is what the card is about. Both dashboards
render this identically.

Two further clarity fixes. Some categories book no savings of their own: the users listed
under them carry real euro figures earned by their other findings, which is why the category
card shows a dash rather than a total. Opening one of those categories now states that above
the table instead of only in a footnote below it, so the explanation arrives before the
numbers. And the Copilot tab now reports how many Copilot holders have no Exchange Online
mailbox, marking each affected holder: Copilot still works on their other cloud content, but
Copilot in Outlook and mail or calendar grounding stay unavailable until a mailbox is
provisioned or migrated. That is the structural reason an Outlook adoption bar can look
capped, and it was previously invisible on the tab that raises the question.

Elsewhere, four assessment cards lost wording that restated something the same sentence had
already established, and separate admin accounts no longer count as duplicate-person evidence.
Keeping a distinct admin account alongside a person's everyday account is recommended
practice, so a shared display name across that pair is expected rather than a finding, and the
admin account's own licence question is already covered by its own assessment. A genuine pair
of two ordinary accounts sharing a name still surfaces. No savings or compliance figures
change anywhere in this release.

### v0.9.96 -- Assessment cards read faster, and two irrelevant cards are gone

A page-by-page review of the generated report flagged fourteen places where an assessment
card made the reader work too hard. Twelve are wording: sentences that had grown into 40-70
word run-ons -- the OneDrive data-backup callout, the duplicate-licence caution, the
admin-account cross-references, the phone-route checks, the Copilot no-mailbox note, the
PIM and Identity Protection findings, and the duplicate-person explainer -- now say the same
thing in half the words, and USD storage rates no longer appear on removal cards (the
Unlicensed Data assessment, which is about orphaned-data cost, keeps them).

Two are behaviour. First, the Frontline downgrade assessment no longer emits a card whose
only content is "the downgrade we did not propose would not work" -- a candidate blocked on
storage or price is simply not flagged, instead of receiving a zero-value review card whose
"covered by a separate assessment" claim was not always true. Candidates with a genuine
question to answer (SharePoint activity, an unmeasured mailbox) keep their cards. Second,
the Security Gap assessment stops proposing endpoint protection for accounts whose measured
Intune device count is zero: the endpoint option becomes a verify-first note (unmanaged
devices are invisible to Intune, so the question is redirected, not dismissed), and the
email-side option leads. No savings or compliance figures change anywhere in this release.

### v0.9.95 -- The Frontline downgrade assessment recognises accounts without a cloud mailbox

Follow-up to v0.9.94, found by verifying that release against a fresh audit run. An account
whose mailbox is not hosted in Exchange Online never has a mailbox-size reading -- the usage
report has no row for a mailbox it does not host -- and the Frontline downgrade assessment was
reading that as "the mailbox size could not be measured", asking the reader to confirm the
mailbox is under the 2 GB Frontline ceiling. That ceiling applies to an Exchange Online mailbox
such an account does not have, so the question had no answer, and the saving stayed withheld
behind it.

The assessment now recognises this account shape the same way v0.9.94's other assessments do:
it states that no Exchange Online mailbox exists, and reports the saving. Accounts with a
cloud archive keep the original cautious wording, and accounts whose mailbox size is genuinely
unmeasured are still hedged.

### v0.9.94 -- Assessments stop asking about a hold that cannot exist

When an account's mailbox is not hosted in Exchange Online, Microsoft 365 cannot place a
litigation hold on it. Six assessments were swept for this pattern -- some can reach it on
today's data, others are hardened for the same account shape ahead of when they can -- and all
six were still asking the reader to confirm a hold before acting, because they treated "no
mailbox data for this account" as "we could not check" rather than "there is nothing to check".

They now state the finding: the account has no Exchange Online mailbox, so no Microsoft 365
hold or cloud archive applies. Where that was the only thing holding a figure back, the saving
is now reported instead of withheld -- on the E3-to-E1 downgrade assessment, two accounts in a
recent review were showing no saving for this reason alone.

One case genuinely stays open: an on-premises mailbox can still have a cloud archive, and that
archive can be held. Those accounts keep the original wording.

### v0.9.93 -- The licence reference data is re-verified against the current matrix

Two related corrections to the reference data the tool reasons from, both found by checking it
against a freshly exported licensing matrix dated 27 July 2026 -- four months newer than the
copy the tool had been carrying.

**Information Protection.** A card assessing whether an Enterprise Mobility + Security add-on
could be dropped reported that Information Protection had no replacement and would be lost.
Microsoft 365 Business Premium includes it, so the warning was wrong -- and wrong in the
direction that makes a saving look riskier than it is. The reference data contradicted itself:
two places already recorded Business Premium as including it; only the entry the assessment
reads disagreed.

Nine plans had the same internal disagreement, and all nine are now resolved -- but not all in
the same direction, which is the point. Five are suites the matrix confirms as including
Information Protection, so the missing entry was added. The other four are compliance *add-ons*
rather than suites, and there the reference data was wrong the other way round: an add-on layers
the advanced tier on top of a base licence that already provides the basic one, so recording the
basic tier against the add-on itself overstates what the add-on contributes. Microsoft's own
service-plan catalogue settles this consistently -- every one of these add-ons ships the advanced
plan and none ships the basic one -- including for the single plan where the matrix's own two
Information Protection rows disagree with each other. A new check now requires the two halves of
the reference data to agree for every plan, with no exemptions.

**Plan capability flags.** A sweep of every capability flag against the same matrix found
thirteen corrections, clustered in two places:

- **Frontline F1 was described using Frontline F3's capabilities.** F1 was recorded as having a
  Kiosk mailbox (it is calendar-only), as having no OneDrive (it has the same 2 GB as F3), and
  as having full web and mobile app access (both are read-only). Those now read *ReadOnly*
  rather than a yes/no that could only be wrong either way.
- **Windows entitlements were inverted between two plans.** Business Premium was credited with
  Windows Enterprise (it includes Windows Business, a lower tier), while Frontline F3 -- which
  does include Windows Enterprise, bar one servicing option -- was recorded as not having it.

Also: the two Purview add-on suites omitted Defender for Cloud Apps, which the add-on genuinely
provides. Their Information Protection entries are part of the nine described above.

**What this changes in a report.** Nothing on a tenant that does not hold one of the four
compliance add-ons, which was verified against a real audit rather than assumed. More
generally: the mailbox, storage, app-access, Windows and endpoint corrections are reference
data that no assessment reads yet, so they are fixed now to be right for the first one that
does. The Information Protection correction is read, but everywhere it is read it sits
alongside checks for data loss prevention and eDiscovery that these add-ons satisfy on their
own, so no assessment reaches a different conclusion. The Defender for Cloud Apps correction
can change a report, and should: a holder of one of the two Purview add-ons may now see that
product listed among their entitlements, and their security coverage summary may read one
level higher -- because the add-on does include it and the data previously said otherwise.

A new check keeps the Frontline F1/F3 distinction from collapsing again.

### v0.9.92 -- Copilot seats that cannot reach the mailbox now say so

Microsoft supports Copilot mailbox grounding only for primary mailboxes hosted in Exchange
Online. On a tenant whose mailboxes are largely elsewhere that is not a footnote: **18 of 56
Copilot holders** on the reference tenant have no Exchange Online mailbox, and their cards
said *"Monitor adoption depth for ROI"* or suggested user training -- neither of which can
resolve a prerequisite the product itself requires.

The report's own data matched Microsoft's documentation almost exactly: of the holders with a
cloud mailbox, 35 of 38 showed Outlook Copilot activity; of those without one, 1 of 18 did.

Those cards now carry a note explaining the two consequences separately, because they are easy
to conflate:

- **Copilot in Outlook is unavailable** to the user -- the icon appears but cannot be opened.
- **Copilot everywhere else still works** on other cloud content, but cannot draw on that
  user's mail or calendar.

So the licence is not idle, and the note claims no saving. It explains which part of the spend
cannot currently be delivered -- a mailbox migration question rather than a licensing one.

The note stays silent when the mailbox is in Exchange Online, and equally when the check could
not be made: an unanswered question is not a finding.

### v0.9.91 -- Two alternative ways to fix one licence are no longer added together

Some licences have more than one sensible right-sizing route, and the report shows them all --
that is deliberate, so you can choose. But when two routes replace the *same* licence with
*different* products, only one of them can ever be done. Two cases were adding both figures
into the same savings total.

- **Office 365 E1 with no Teams use.** One assessment proposed Office 365 F3, another proposed
  the no-Teams version of E1 -- targets that disagree with each other about Teams -- and both
  amounts were counted. On a EUR 104.40 licence that came to EUR 94.08, implying the seat
  would cost EUR 10.32 a year afterwards; the best either route actually achieves is EUR
  60.24. The F3 route now carries the saving and the other steps aside.
- **Business Standard heading in opposite directions.** One assessment proposed moving down to
  Business Basic, another moving up to Business Premium. The card already said in words that
  these are alternatives -- the arithmetic now agrees with it. The Business Premium comparison
  still appears in full, it simply stops claiming money the other route already claimed.

Both fixes only step aside for a route that is genuinely booking a saving. A blocked or hedged
assessment, which books nothing, no longer suppresses a still-valid alternative.

**This lowers a reported total, by design.** On the reference tenant that is EUR 71.28 across
8 users -- 0.3% -- moving from EUR 23,671.80 to EUR 23,600.52. Nothing was lost; the figure
was counting one seat twice.

### v0.9.90 -- A diagnostic that could not fail is now able to

v0.9.88 added a second figure to the recipient-sweep log line, so that "0 accounts with a
cloud archive" could be told apart from "the check silently returned nothing" -- two readings
with opposite consequences.

The figure was written to ignore accounts reporting *no* archive. Exchange Online reports
exactly that for accounts without one, so on a tenant where nobody has an archive the number
was zero either way: it looked like evidence while being incapable of contradicting anything.
It now counts every account the check returns an answer for, whatever the answer is, so it can
be compared against what the mailbox check saw and actually settle the question.

No change to any assessment, figure or deliverable -- this is one number in the run log.

### v0.9.89 -- The report says where each mailbox lives

v0.9.88 worked out whether an account has an Exchange Online mailbox, and used it to drop a
hold warning that could not apply. It then threw that answer away. On the tenant that prompted
the work, **175 licensed users hold an Exchange entitlement with no Exchange Online mailbox** --
a large part of the estate -- and nothing in any deliverable said so.

- **New column: `Mailbox Location`** on the per-user report (and the workbook it feeds), with
  one of four values:
  - `Cloud` -- the mailbox is in Exchange Online and was inspected directly.
  - `OnPremises` -- the account is mail-enabled but its mailbox is not in Exchange Online.
  - `None` -- no mailbox anywhere in the tenant.
  - `Unknown` -- the check could not be made this run. Deliberately distinct from `None`: not
    looking is not the same as looking and finding nothing, and nothing is ever suppressed on
    an `Unknown`.
- **It explains absences.** Mailbox size, email volume and archive state come from reports that
  only cover Exchange Online, so for a non-`Cloud` account those columns are blank because the
  data does not exist -- not because the mailbox is empty. The column is what makes that
  readable rather than looking like missing data.
- **`Unknown` carries its own meaning**, so unlike the Conditional Access and DLP columns it
  needs no separate "missing data" marker to be interpreted correctly.

Also in this release: the two places that decide "this account has no Exchange Online mailbox"
now share one definition rather than each carrying their own copy, so the two can no longer
drift apart. Behaviour is unchanged.

### v0.9.88 -- Hybrid tenants: the hold question is answered instead of asked

The last step of the v0.9.86/87 pair. Those two stopped the report claiming a litigation-hold
check it had not made on tenants whose mailboxes live on their own Exchange server. They
replaced a false claim with an honest one -- "could not be verified, check before acting".

Honest, but still an errand nobody can run. **Removing a Microsoft 365 licence does not
delete or endanger a mailbox hosted on your own Exchange server.** That mailbox lives in
your database, the licence has no authority over it, and Microsoft's 30-day-grace-then-
deletion clock is an Exchange *Online* rule. Nor can any cloud API read a hold on it. So for
those accounts the sentence was noise sitting on top of the advice that actually mattered.

- **The audit now establishes where each mailbox lives.** A second, cheap Exchange Online
  sweep sees the accounts the mailbox sweep cannot: in a hybrid tenant, directory sync
  represents an on-premises mailbox in Exchange Online as a mail-enabled user. No new
  permission and no re-consent -- the app already holds the recipient read it needs.
- **The result is a shorter card, not a longer one.** Where there is no Exchange Online
  mailbox, the hold line is dropped and the disabled-account assessment says plainly that
  removing the licence does not affect a mailbox. The OneDrive data warning is untouched --
  that content *is* cloud-hosted, *is* covered by the licence, and *does* get deleted.
- **One exception, and it is the reason this is not a blanket rule.** An on-premises mailbox
  can still have a cloud archive (Microsoft's "Exchange Online Archiving for Exchange
  Server"). That archive is licensed, lives in Exchange Online, and can be under hold. Those
  accounts keep a warning -- now naming the archive rather than the mailbox. The remediation
  checklist follows the same distinction.
- **A failed sweep is never read as "no mailbox".** If the sweep does not run, every account
  stays unclassified and nothing is suppressed -- the report simply behaves as it did before.
  The same applies to `-SkipEXO` runs.
- **No change to any euro figure**, on any tenant. This is a claims-and-confidence change.

### v0.9.87 -- The remediation checklist stops claiming a hold check it did not make

Companion to v0.9.86, for the other deliverable. Each action in the remediation plan lists
what the audit already confirmed, so the person doing the work knows what they can skip.
One of those lines said litigation hold was "already verified by the audit".

- **When that was wrong.** The plan only downgraded that claim if Exchange Online had
  returned *nothing at all*. On a tenant whose mailboxes are mostly on-premises it returns
  plenty -- just not those mailboxes -- so the claim stood for accounts that were never
  checked. On the run that surfaced this, that covered 70 of 77 disabled accounts.
- **What changed.** The plan now also listens to the assessments themselves. If any account
  in an action carries the "mailbox data is not available" note, that action's prerequisite
  says the hold could not be verified and asks for a manual check. Deliberately keyed to what
  the assessment already concluded rather than worked out a second time, so the two
  deliverables cannot contradict each other.
- **It does not fire on every tenant.** Plenty of accounts have no mailbox at all -- unlicensed
  accounts, identity-only licences -- and treating that as unverified would soften every
  action everywhere, which is the same as saying nothing.
- **Wording no longer blames collection**, for the same reason as v0.9.86: on a hybrid tenant
  the data *was* collected, just not for that mailbox.



### v0.9.86 -- Hold checks are reported per mailbox, so hybrid tenants stop reading as "checked and clear"

Assessments that advise removing a licence tell you whether a litigation hold stands in the
way. On a tenant whose mailboxes are mostly on-premises, most of those accounts were never
returned by the Exchange Online lookup at all -- and the report was presenting that silence
as a completed check.

- **What was wrong.** The audit decided "was Exchange Online data collected?" once for the
  whole tenant, as a simple did-anything-come-back test. A hybrid tenant answers yes -- data
  came back for the cloud mailboxes -- so every account was treated as verified, including
  the on-premises ones Exchange Online had never been asked about. Those accounts default to
  "no hold", which then read as a confirmed clean check. On the run that surfaced this, 70 of
  77 disabled-account cards stated *"no litigation hold detected"* for mailboxes the audit had
  never seen.
- **What changed.** The check is now made per account: an assessment only claims the hold was
  checked when that specific mailbox was actually returned. Where it was not, the card says
  the mailbox data is not available for that account and asks you to confirm before acting.
  Accounts with no mailbox at all -- identity-only licences, for instance -- stay silent
  rather than collecting a caveat about a mailbox that does not exist, and accounts that
  genuinely were checked keep full confidence.
- **No savings figures change.** This affects what the report claims to have verified, not
  what it estimates: every euro stays booked exactly as before. The affected cards move to
  "Review" and gain a line naming what could not be confirmed.
- **The wording no longer blames collection.** Cards used to say Exchange Online data "was not
  collected this run", which is simply untrue on a hybrid tenant where it was collected for
  hundreds of other mailboxes -- and it sent readers to investigate a fetch that had worked.
  They now name the observable fact instead: the mailbox data is not available for that
  account, which holds whichever cause applies.



### v0.9.85 -- The workbook no longer loses three sheets when an audit is re-run in the same window

A crash at the very last step of workbook generation ("[9/9] Building Assessments pivot and
Intensity Analysis"), reported as `The term 'Get-LoaPrimaryTag' is not recognized`. It cost
considerably more than that single error line suggested, so it is worth describing in full.

- **When it happened.** Only when an audit ran in a PowerShell window that had already run
  one earlier, across a version update. A first run in a fresh window was never affected,
  which is why it surfaced intermittently rather than on every run.
- **Why.** The workbook builder shares its category-labelling component with the HTML
  dashboard, and loads it on demand if the session does not already have it. The dashboard
  loads that same component in-process at the end of every audit and leaves it in memory --
  so the next audit in that window found a copy already loaded and skipped its own load,
  even when the copy was older than the version now on disk and no longer had the part the
  workbook needed.
- **What it cost.** The step is near the end, but three sheets are produced after it: the
  workbook was written **without Executive Summary, Assessments and Intensity Analysis**,
  and the audit then stopped before generating the optimization heatmap, the remediation
  dashboard, the assessment document and the remediation proposal. The CSV exports were
  unaffected -- they are written earlier and were complete and correct.
- **The fix** reloads the shared component from disk whenever the required part is missing,
  instead of accepting whatever an earlier run left behind. A regression test reproduces the
  stale-session sequence end to end.
- **Recovering an affected run:** the audit does not need to be repeated. Open a new
  PowerShell window and re-run the post-processors against the existing CSVs -- start with
  `pwsh -File M365-MakeXLS.ps1` for the workbook, then the dashboard and document scripts.

### v0.9.84 -- Assessments state what the audit found, instead of asking you to check it

An accuracy pass on assessment wording. Several cards asked the reader to go and verify
something the audit had already determined from data it collects -- and in one case asked
immediately after asserting the opposite in the previous sentence. No savings figure
changes anywhere in this release.

- **The E3 to E1 cards now report their own findings.** They used to close with "review
  whether any Safe Links / Safe Attachments / anti-phishing dependency exists" on *every*
  card -- including cards that had just stated the account IS covered by Defender for
  Office 365 and priced the replacement. Defender policy scope, Conditional Access scope
  and Intune enrolment are all collected per user, so the card now names what was found:
  which Defender policies cover the account, or that none do (and that Office 365 E1 keeps
  the built-in mailbox protection that comes with every Exchange plan, so email protection
  does not simply disappear). Where a signal genuinely could not be collected on that run,
  the card says which one and keeps the review note rather than reporting a false negative.
- **Intune is now checked rather than delegated.** Office 365 E1 includes no Intune at all,
  and the report can see how many devices an account has enrolled -- it now names the count
  and the replacement to price (a standalone Intune Plan 1) instead of asking whether a
  dependency exists.
- **Sensitivity labels: the report now uses what it already collects.** Label configuration
  was being read every run and never used in the downgrade assessments. On a tenant with no
  labels configured, the Information Protection caveat now disappears entirely -- nobody can
  be applying a label that does not exist. Where labels do exist they are named, and the
  caveat narrows to the one thing genuinely not measurable: whether that specific person
  applies them.
- **Two licensing corrections.** Microsoft 365 Business Standard was described as including
  "no endpoint or email threat protection" -- the email half was wrong, since every
  Microsoft 365 business subscription includes built-in mailbox protection (anti-spam,
  anti-malware and spoof protection) switched on by default. The card now names the real
  gap: the advanced Defender for Office 365 layer (Safe Links, Safe Attachments,
  impersonation protection). Separately, manual sensitivity labelling was tagged as an E5
  feature; it is included from E3 upwards, and only automatic labelling requires E5.
- **External sharing** reads as a finding rather than a hypothetical: where an account holds
  no Information Protection or DLP entitlement at all, the card now says plainly that none
  of the externally shared content could be classified or inspected.
- **The user detail panel gives Confidence its own heading.** It previously shared the
  "Category" label, so a card read "CATEGORY  Disabled Account  HIGH" -- two different
  things under one heading.

### v0.9.83 -- Dashboard headline reads cleanly, and the confidence chips are explained

Three fixes from reading a freshly generated dashboard, all presentation-only -- no figure
on any deliverable changes.

- **Two counters no longer look like they disagree.** The Overview KPI and the "All Users
  with Assessments" tab both used the word "assessments" while counting different things:
  the KPI leaves out Copilot Active users who have no savings or compliance cost attached
  (they are informational, not something to act on) and the tab does not. On a real report
  that read as 494 against 529 with nothing to explain the gap. Both figures were correct;
  the KPI is now labelled **"With Actionable Findings"** so the narrower one says so on its
  face. Its hover text, which already spelled out the exclusions, is unchanged.
- **The Potential Annual Savings tile lost its duplicate line.** It printed the per-user /
  unassigned-seat split as a second line of small print directly beneath the tile, saying
  the same thing as the tooltip the tile already carries. The tile now shows just the
  percentage of annual spend; hover for the breakdown.
- **The Assessment Guide now explains the confidence chips.** High, Medium and Review
  appeared on every user card with no legend anywhere in the report. The guide has a section
  describing what each one means -- including that Review is deliberately hedged and its
  figures are conditional on whatever the assessment text names -- and that confidence
  describes the strength of the evidence, not the size of the amount. The legend renders the
  real chips rather than look-alikes, so it cannot drift from what the report shows.

### v0.9.82 -- Sign-in log profiling is genuinely faster this time (measured, not assumed)

The non-interactive sign-in profiling stage now issues four queries at a time instead of
one after another. On a run with around 100 candidate accounts this takes the stage from
roughly 16 minutes to about 4-5.

Two earlier releases tried to speed this stage up and neither actually did, so this one
was measured on a live tenant before any code changed:

- **What was actually slow.** A single sign-in log query takes 4-9 seconds to come back.
  Because every query waited for the previous one to finish, the stage spent about 16
  minutes issuing roughly 115 requests -- a rate of about a fifth of what Microsoft's
  published limit for this data allows. Two consecutive full runs recorded no throttling
  at all, so the tool was never being held back by Microsoft's rate limit; it was simply
  waiting on one response at a time.
- **Why the delay between queries wasn't the problem.** v0.9.52-v0.9.54 added a deliberate
  minimum gap between queries to stay under that published limit. That gap is only applied
  when a query returns faster than the minimum -- and these queries never do, so it was
  never actually adding any wait. Correct safeguard, but not the cause.
- **Why the larger page size wasn't either.** v0.9.77 raised the page size from 100 rows to
  999 and this release corrects that entry's claim: it did cut the number of requests per
  account by roughly half, but each larger page took proportionally longer to come back, and
  the two effects cancelled out (997 seconds versus 941 before it, on consecutive runs of
  the same tenant). Page size is a zero-sum trade on this endpoint. It was still worth
  keeping for a different reason: it removed a silent cap that was truncating the
  classifier's evidence at 300 sign-in events per account where the real figure was 411 or
  more, so assessments are based on complete data. Accuracy, not speed.
- **What this release changes.** Running four queries at once hides the per-query wait,
  while the pacing safeguard is now applied across the group rather than to each query, so
  the *average* request rate still stays under Microsoft's published limit. The limit --
  rather than the waiting -- becomes what sets the pace, which is the fastest this stage can
  legitimately run. A read-only measurement against a live tenant confirmed four
  simultaneous queries complete 3-4x faster than the same four in sequence, with no
  throttling.

Unchanged: every classification threshold, the 7-day window, the 300-account cap, and the
soft-fail behaviour (a tenant that cannot use this endpoint still fails on the very first
query and every affected assessment keeps its existing hedged wording). The number of
simultaneous queries is configurable, and setting it to 1 restores one-at-a-time behaviour
if a tenant ever needs it.

### v0.9.81 -- The two dashboards read like a manual, not a wall of text

A presentation pass on the heatmap and remediation plan's explanatory surfaces,
prompted by feedback that the welcome overlay was "way too much text ... like a
wall that I am staring at":

- **Welcome overlay rewritten as numbered steps.** The connective prose dropped
  from 153 words to 52 while keeping every fact, and the worked example still
  computes its prices live at generation time -- it can never show a false
  EUR 0.00.
- **The remediation plan's "How it works" guide rebuilt on one legend
  pattern.** Word count dropped from 537 to 226, and it now fits on one screen
  at 1280x800 in both light and dark theme with no scrolling required. It
  spells out what a "package" is, makes clear the risk chip reflects the
  action class rather than the individual user, explains what it means when a
  package has no deadline chip at all, and keeps the reminder that closing a
  compliance gap by narrowing policy scope is a real alternative to buying a
  license.
- **A new assessment Confidence chip** (High / Medium / Review) on the
  heatmap's user card. It is drawn as an outline, deliberately different from
  the filled tag and category bubbles beside it, so the two are easy to tell
  apart at a glance. Review is the visually quietest of the three, because it
  marks a hedged finding whose figures are conditional.
- **A new "only savings-bearing findings" toggle** on the user analysis
  table, composing with the existing category and text filters.
- **Groundwork for self-hosted fonts.** Both dashboards can now embed their
  Sora / JetBrains Mono font files directly, with a tightened
  Content-Security-Policy, whenever approved font files are present under
  `assets/fonts/`. No font files are included in this release -- that is a
  deliberate supply-chain decision, not an oversight -- so every deliverable
  generated today still loads fonts from the Google Fonts CDN exactly as
  before. Nothing about font loading changes until the approved files are
  added; this mechanism only activates that future switch, it does not flip
  it.
- **A raw Graph API method name that had leaked into customer-visible
  assessment text is now plain English.** "getPstnCalls" read as an internal
  implementation detail with no meaning to a reader; it now says "Microsoft's
  PSTN call log" in the calling-plan right-sizing assessment and its matching
  guide entry (three occurrences, not the one originally expected).
- **A defect caught in review before it shipped.** One guide-text string
  escaped an apostrophe using PowerShell's own convention rather than
  JavaScript's; because that text lives inside a PowerShell here-string, the
  two literal apostrophes passed straight through into the dashboard's inline
  script. That broke the script's syntax outright and would have silently
  disabled every piece of client-side interactivity on the page -- no tiles,
  no filters, no sorting, no modals -- while every existing automated test
  still passed, since none of them execute the generated script. It is fixed,
  and both HTML-generating test files now run a real JavaScript syntax check
  over every emitted script block. The guard needs `node` on PATH; CI now
  provisions it explicitly (see the workflow), so this class of defect cannot
  recur unnoticed there. Locally, the guard self-skips silently if `node`
  isn't installed -- it is a safety net, not a substitute for CI.

Verified with the full automated test suite green (3003 tests), both
dashboards regenerated from reference report data, and confirmed directly in
a browser in both light and dark theme: the welcome overlay's numbered steps
and worked example render with real prices, the How-it-works modal fits
without scrolling in either theme, the confidence chip is visually distinct
from the tag and category bubbles by direct style comparison, the
savings-only toggle correctly reduces the user table and composes with the
category filter, and both dashboards stayed fully interactive throughout with
zero console errors.

### v0.9.80 -- Assessment cards read as clean prose, top to bottom

A readability pass across the assessment text itself, not the numbers. Every
fix below is text-only -- savings, tier, and confidence figures are unchanged
throughout.

- **No more mid-sentence run-ons.** A missing period had been merging two
  sentences into a single 56-word bullet on affected cards; fixed at the source.
- **"Options: (1) ... or (2) ..." now reads as two clear sentences** ("Option 1:
  ... Option 2: ...") instead of one long parenthetical list, on 222 cards in a
  generated dashboard -- each option now renders as its own bullet.
- **Multi-part callout notes no longer split awkwardly.** Nine callout sites
  (data-retention notes, hold warnings, and similar) were rebuilt as one
  self-contained sentence each, so a continuation clause can no longer render
  above the sentence that introduces it.
- **The account-level cost line is no longer repeated.** Roughly 150 cards
  restated the whole-account annual cost as its own bullet even though the
  card header already shows that figure; the restatement is dropped and every
  per-SKU price line is kept and properly terminated.
- **Two small Dormant-assessment fixes:** a note whose relevance to the reader
  wasn't clear was reworded, and a card that could show a false EUR 0.00 now
  omits the figure instead.
- **The suggested action always renders last.** The phrase set the dashboard
  recognizes as a closing suggested action was widened from two phrases to
  seven, closing the remaining cases where the suggested action rendered in
  the middle of a card instead of as its conclusion -- 54 ordering issues
  resolved to zero on a generated dashboard.
- **A downgrade assessment now names its target unambiguously and prices it
  honestly**, and no longer proposes the same downgrade another assessment on
  the same user has already proposed.
- **Co-held Copilot licenses are disclosed on downgrade cards.** When a user
  being assessed for a base-license downgrade separately holds a Microsoft 365
  Copilot add-on, the card now states plainly, per downgrade target, whether
  the add-on stays entitled and what happens to its desktop and Teams surfaces.
- **Three wording fixes:** a mismatched article, a sentence whose subject was
  a bare license-code list, and two products that were named only by their
  short code on first mention are now spelled out in full before any
  abbreviation is used.
- **Identity-only license holders no longer see a "0 emails, 0 Teams,
  0 OneDrive, 0 SharePoint" line** -- that license class doesn't carry any of
  those services, so the line was never meaningful. Reclaim value for these
  accounts is unchanged.
- **One additional sentence-boundary fix found during verification:** a
  savings figure on the non-human premium-suite assessment could run directly
  into the following disclosure sentence with no terminator when the account
  also held other priced licenses; now properly terminated.

Verified with the full automated test suite green, a source-wide sweep for
mid-sentence run-ons and unterminated sentence joins (one further instance
found and fixed, described above), and both dashboards regenerated from
reference report data with the affected cards inspected directly in the
rendered output.

### v0.9.79 -- Every savings figure is now traceable to the assessment that earns it

A money-display-accuracy pass across all five deliverables. The exact per-user and
per-tenant savings totals are unchanged everywhere they were already correct -- this
release is about making sure every euro on screen is attached to the finding that
actually produces it, rather than borrowed from a co-fired finding on the same user.

- **New savings-breakdown column.** The detailed report now carries a column listing
  each fired assessment on a user alongside the amount it individually contributes,
  so every other deliverable can attribute a user's savings precisely instead of
  guessing from priority order.
- **Remediation plan groups users under the assessment that pays.** Where a user
  carries more than one savings-eligible assessment, the remediation plan now
  prefers the one that actually books the money over the first savings-capable
  assessment in priority order -- a hedged, review-only finding could previously
  advertise savings its own action could never deliver.
- **Dashboard tiles no longer show a euro figure they don't own.** Hygiene and
  compliance-review categories -- which carry no savings of their own -- now show a
  dash instead of an amount borrowed from a different, co-fired finding on the same
  user (roughly 5,000/yr of previously misattributed tile money removed on a
  generated dashboard). At-risk Copilot spend is now marked advisory rather than
  presented as a confirmed reclaim. The tile detail view was updated to match, so a
  card and the list behind it can no longer disagree. The headline savings figure
  is unchanged, and its explanatory sub-line now reconciles to it exactly.
- **Customer workbook (Excel) follows the same rule.** The same hygiene/compliance
  categories now leave the savings cell blank in the Assessments pivot instead of
  inheriting a figure. A single category can also mix rows that earn savings with rows
  that don't -- the pivot now classifies each row on its own instead of the whole
  category at once, so a mixed category's total reflects only what its own
  savings-earning rows contribute (on a generated workbook, the Suite Inversion row now
  shows roughly 86/yr, its own genuinely-earned share, rather than the unfiltered total
  of every row sharing that category). The Dormant tab also no longer lists users who
  are workload-active despite carrying a stale sign-in record.
- **A category still gets credit for money its own finding earned.** Deciding whether a
  row's savings belong to its category is now based on the finding that actually won the
  row, not simply the first finding listed on it. A newly-provisioned account still inside
  its onboarding grace window, for example, can also carry a genuine licensing finding --
  and that finding's savings now appear under its own category instead of being withheld.
  The dashboard, its tile detail view and the workbook all apply the identical rule, so the
  three can never disagree about which category owns a figure.
- **Plain-text summary reconciles exactly.** A new "Other savings" line accounts for
  the remainder so the visible lines always sum to the headline figure, and the
  add-on shelfware row now names Audio Conferencing specifically instead of a
  generic label.
- **Word report tier subtotals corrected.** Tier subtotals now come from the same
  authoritative reconciliation used everywhere else in the report, rather than
  being recomputed from tile data -- a mismatch that had understated the Tier 1
  subtotal by roughly two-thirds on a generated report. Categories with no savings
  of their own now render as a line with no figure instead of silently disappearing,
  and the reconciliation now renders exactly. A related null-safety fix restored
  Copilot Adoption content that a latent crash had been silently replacing with
  stale placeholder values.

Verified with the full automated test suite green and all five deliverables (dashboard,
customer workbook, Word assessment report, remediation plan, remediation proposal)
regenerated from reference report data. Most of the changes above were directly
inspected in that regenerated output; three could not be, and will only be observable
on a freshly generated report: the savings-aware remediation grouping (depends on the
new savings-breakdown column), the plain-text summary's "Other savings" reconciliation
line, and the Word report's own reconciliation line. The latter two are sourced from
the plain-text summary, which is produced only during a live, connected audit run --
not by any of the standalone tools used to regenerate the other deliverables here.

### v0.9.78 -- Assessment-quality bundle (report window, retention cost, automation evidence, Audio Conferencing, Frontline, advisory bullet)

- **Report-window wording:** assessments that describe a usage window now render
  "in the last N days" in place of the raw report-period token, so the text reads
  in plain language and matches the window the audit actually ran with.
- **Unlicensed OneDrive retention notes:** the retention guidance for unlicensed
  accounts with orphaned OneDrive data now states Microsoft's pay-as-you-go archive
  cost (USD 0.05 per GB per month of storage, USD 0.60 per GB to reactivate) alongside
  the existing 60-day read-only and 93-day archive lifecycle facts. The figures come
  from a single shared helper so every affected assessment stays in step.
- **Automation Account card structure (030/040):** the two Automation Account card
  shapes -- one built on the sign-in-signature evidence, one on sign-in recency --
  now share one harmonized structure with the same evidence ordering on every card.
  Money and confidence are unchanged.
- **Authenticator traffic is not automation:** non-interactive sign-in classification
  no longer reads Microsoft Authenticator-only traffic (a user's phone refreshing
  tokens) as automation. Workload-active users that this previously flagged as
  automation accounts now receive the stale-sign-in hygiene assessment or no finding;
  zero-activity accounts keep the automation assessment.
- **Executive summary rows:** the Stale Sign-In row is now count-only, because its
  users' savings always belong to other findings. The Audio Conferencing row's label
  now states that it covers E5-bundled Audio Conferencing and points standalone add-on
  seats at the Unused Premium Add-Ons row.
- **Audio Conferencing idle detection is conference-precise:** idleness now keys on
  actual conference dial-in activity from the calling-plan log rather than any
  telephony, so a phone-active user (calling plan or Direct Routing) with zero
  conference dial-in now surfaces a previously-masked idle Audio Conferencing finding.
  Without the calling-plan log the previous conservative behavior is unchanged.
- **Business-to-Frontline downgrade (081):** the assessment now also evaluates users
  who are dormant by interactive sign-in but demonstrably working -- web/mobile
  activity, live token refreshes. An unmeasured mailbox size produces a hedged review
  rather than a silent skip, so the user's shape is never assumed away.
- **Advisory closing bullet:** the advisory sentence ("Consider ..." / "Review ...")
  now renders as the closing bullet of each assessment on both dashboards.

### v0.9.77 -- Sign-in log profiling page size raised to the endpoint maximum

> **Correction (v0.9.82):** the speed claim in this entry did not hold up when measured.
> The larger page size did cut the number of requests per account, but each larger page
> took proportionally longer to return and the two effects cancelled out -- consecutive
> real runs recorded 941 and 997 seconds. The genuine benefit of this change is the larger
> evidence sample described below, not a faster stage. See v0.9.82 for the measurement and
> the change that did make it faster.

- The non-interactive sign-in profiling stage now requests the Microsoft Graph
  signIns endpoint at 999 rows (one row below its documented 1,000-row maximum, up from 100).
  Profiling candidates are, by definition, accounts with recent non-interactive
  activity (hourly token-refresh traffic), so at the old page size nearly every
  candidate needed three throttle-paced requests; one larger page brings that to
  a single request per candidate. (This release claimed that made the stage
  roughly 3x faster; see the correction above -- it did not.) The larger page also gives the
  automation-vs-user classifier a bigger event sample per account (up to 999
  events instead of the previous 300-event ceiling), so assessments get more
  evidence, not less. Pacing against Microsoft's documented signIns throttle
  (5 requests per 10 seconds per app) is unchanged, as is every classification
  threshold.

### v0.9.76 -- Assessment-quality bundle (105/040/140/095/081/190)

- **Teams Phone route note (105):** the standing "review with the Teams administrator"
  hedge is dropped once the audit has an authoritative PSTN / Direct Routing determination
  for the user, letting the route note stand on the evidence it already carries. The full
  hedge is retained only where asking the administrator remains the right next step (no
  authoritative call signal to reason from). Savings, Tier, and Confidence are unchanged.
- **Stale sign-in review (040):** the stale-sign-in hygiene assessment is no longer
  surfaced for clearly-active users -- a direct human Teams signal (a real call, private
  chat, or organized meeting), or any workload at or above the tool's own Low activity bar,
  now suppresses it. It is kept only for the marginal set where the sign-in record is
  genuinely stale relative to observed activity. No reclaim figure is affected.
- **Security Gap cross-reference (140):** the duplicate Defender-Suite / Entra ID P2
  restatement is collapsed into a single self-contained cross-reference, and dropped
  entirely when the identity-protection assessment did not co-fire on the same user -- so a
  security-upsell tangent no longer appears where it has no companion finding. Text only;
  no savings change.
- **Standalone Audio Conferencing shelfware (095):** an idle standalone Audio Conferencing
  add-on (MCOMEETADV) may be a candidate for reclaim. The assessment is price-guarded and
  gated on PSTN / dial-in evidence -- it books a figure only when the add-on is priced and
  the user shows no conferencing usage, and demotes to a review when that evidence is
  unavailable rather than asserting confirmed non-use.
- **E1 / Business Basic to Frontline downgrade (081):** a new assessment for E1 or Business
  Basic users whose measured activity is web/mobile-only, with a small mailbox and no
  archive or hold. A Frontline plan (F3/F1) may provide equivalent access at a lower cost;
  the option is surfaced as a review when a Frontline target is not a safe or cheaper fit
  for the user's shape (blockers named rather than a delta invented).
- **Arbitrage frontline defer (190):** the E1 -> Business Basic arbitrage leg now defers to
  a savings-bearing 081 Frontline assessment on the same seat, so a single seat's euros are
  never booked by both paths. The defer is savings-aware -- a review-only 081 block (no
  figure booked) does not suppress the arbitrage leg.

### v0.9.75 -- EEA no-Teams base licenses priced at their own rate

- Six EEA "no Teams" base-license price rows were added to the SKU pricing table
  (exact partnumbers listed in the pricing table). Each value matches a sibling spelling
  already in the table or a CSP-confirmed list rate -- no price was invented.
- Why it matters: `Get-SkuMonthlyPrice` has no alias fallback, so these six spellings
  read as UNPRICED (EUR 0.00) today and surface in the pricing-gap warning. Pricing
  each spelling directly moves it from 0 to its real rate (an INCREASE) and clears the
  warning for holders of those partnumbers.
- Scope: pricing data (+ pins). No scenario Evaluate changes. SkuInventory annual cost
  and heatmap unit price for holders of these six spellings CHANGE (0 -> real rate).
  Because these spellings now carry a real rate, holders in the no-Teams Business
  Standard downgrade population and the O365-family no-Teams E3 consolidation population
  now receive fully priced assessments instead of the unpriced Review hedge they got
  while the rate read as zero. Groundwork for the forthcoming base-license right-sizing view.

### v0.9.74 — Progress indicator while call records download

- The audit's PSTN and Direct Routing call-record downloads now show a live progress bar
  while they run. These two steps query Microsoft Graph's call-records service, which
  aggregates the whole tenant's call log for the reporting window on the server side — a
  single request can take many seconds on a busy tenant, during which the console previously
  printed nothing between one step's summary line and the next. On the first live Direct
  Routing collection this read as if the audit had stalled. The run now displays the step
  it's on and the rows gathered so far, so a slow-but-healthy download is clearly
  distinguishable from a hang.
- Console-only change: no effect on what is collected, the assessments produced, or any
  figure in the deliverables. The indicator is honest about what it can know — because the
  service reveals the total page count only as it is read, the bar reports the current page
  and running row count rather than a fabricated percentage.

### v0.9.73 — Retention-policy role grant corrected

- The retention-policy read access introduced in v0.9.72 could not be granted the way that
  release attempted it. The **View-Only Retention Management** role exists only in the
  Microsoft Purview / Security & Compliance role store, not in Exchange Online's, so
  assigning it inside the Exchange Online session failed on a real tenant with "the role
  can't be found". The setup script now grants it the documented way instead: in a Security
  & Compliance PowerShell (`Connect-IPPSSession`) session it ensures the app has a service
  principal in that store, then creates a **role group** (`M365-LOA Retention Readers`) that
  carries the role with the app as a member. This was found and verified end-to-end on a
  live tenant.
- The two pre-existing Exchange Online roles (View-Only Configuration, View-Only Recipients)
  are unchanged — they exist in both role stores, so their Exchange Online assignment path is
  untouched.
- Nothing else changes for existing customers: re-running the setup script adds the missing
  retention grant, the re-run stays idempotent (an already-granted role group is left in
  place), and no OAuth re-consent is needed. The customer package's App-Registration-Details
  file now reports the retention role's grant state the same three-state way as the other
  roles (granted / not granted this run / not verified this run), and its manual-remediation
  hint shows the Security & Compliance role-group commands rather than the Exchange one-liner
  that could not succeed. The collection code, savings math, and assessment wording are all
  unchanged.

### v0.9.72 — Direct Routing telephony evidence, retention-policy visibility, and Copilot Chat wording

- Telephony assessments now count Microsoft Teams **Direct Routing** calls as real PSTN
  usage evidence, alongside the Calling Plan and Operator Connect calls already measured.
  A phone user whose calls run only over Direct Routing is no longer read as "PSTN-silent,"
  so the Teams-unbundling, E5 voice, audio-conferencing, SharePoint-mismatch, and
  Purview-utilization assessments no longer treat that user's telephony as absent — in
  particular, the voice-related ones stop offering to remove a phone capability that is
  genuinely in use. The calling-plan checks are unchanged in what they conclude (Direct
  Routing calls route over the customer's own SBC and never use a Microsoft Calling Plan,
  so an unused calling plan is still flagged), but a calling-plan card for a user who does
  place Direct Routing calls now discloses those calls and why they leave the calling plan
  unused, instead of a flat "0 PSTN calls" claim. No new permission is required — Direct
  Routing shares the existing `CallRecords.Read.All` grant.
- **Retention policies are now measured** once the updated app registration is in place.
  The setup script grants one additional read-only role — **View-Only Retention
  Management** — which lets the audit read Microsoft Purview retention policies. Retention
  is the third Purview signal (with DLP and sensitivity labels) behind the Business Premium
  Purview reclaim assessment and the E5 compliance-utilization summary; without it that
  signal always read as unmeasured, holding those assessments to hedged "could not be
  measured" wording. Because this is an RBAC role assignment rather than a Graph permission,
  existing customers only need to re-run the setup script to add it — the re-run is
  idempotent and needs no OAuth re-consent. The collection code, savings math, and
  assessment wording are otherwise unchanged; the role simply lets the already-written
  retention check succeed. (The grant mechanism this release used was corrected in v0.9.73 —
  see below.)
- The no-activity assessment no longer states that Copilot Chat usage is invisible to the
  reports: the Copilot usage report already measures Chat activity — including the web
  Copilot Chat surface — so that blanket caveat is gone. The assessment now cross-checks the
  Copilot usage data the audit already collected for the same user. If measured Copilot
  activity is found, it is surfaced on the card and the card stays review-level (the account
  is not fully idle). If Copilot usage was measured and none was found, the reading is
  corroborated and the card keeps its normal confidence rather than being lowered to review —
  so a Copilot holder whose Copilot usage was measured as zero no longer has its no-activity
  assessment demoted on that basis. The hedged "verify Copilot usage first" note now appears
  only when the Copilot usage report could not be collected for the run.

### v0.9.71 — Assessment sentences separate cleanly in the dashboards

- Evidence notes that follow a cost figure on an assessment card — the last
  sign-in date, the workload-activity history, a compliance-scope or
  disabled-plan caution — now begin their own sentence, so the dashboards
  render each as its own bullet point instead of running it onto the end of
  the cost line. This is a presentation fix only: no savings figure, tier, or
  assessment logic changes.

### v0.9.70 — Savings figures always match the assessment card

- The savings engine no longer assumes every full-removal (Tier 1) assessment
  is worth the account's entire license cost: when an assessment computes its
  own explicit savings figure, that figure is now what lands in the report,
  with the full-license-cost fallback reserved for assessments that don't
  state one. When a full-removal assessment and a right-sizing assessment
  apply to the same account, the removal figure supersedes rather than adds —
  one account can never book more than its licenses cost.
- Dormant accounts holding admin roles no longer book their full license cost
  in the savings column while their assessment card deliberately shows no
  amount (admin licenses need a role review, not an automatic reclaim — the
  dedicated dormant-admin assessment remains the path that states a figure
  when reclaim is genuinely on the table). On most tenants this changes no
  totals; where it applies, the report becomes more conservative and the
  numbers match what the card says.

### v0.9.69 — Data-backup reminder on removal assessments

- Dormant, disabled, and never-signed-in accounts that still hold data now say
  so on their license-removal assessments: when the mailbox or OneDrive holds
  more than a trivial amount, the card shows the sizes and asks to consider
  backing up or migrating the content first — including the fact that an
  unlicensed OneDrive becomes read-only after 60 days and is archived after
  93 days. For accounts on litigation hold slated for deletion, the card
  additionally points out that the hold protects the mailbox but not OneDrive.
  (The no-activity assessment already carried a data note; this brings the
  other removal assessments in line, rendered with the same highlighted
  callout styling in the dashboards.)

### v0.9.68 — Add-on reclaims on retained shared mailboxes; MDE P2 joins the E5 comparison

- Shared mailboxes whose base license must stay in place (litigation hold, mailbox
  size, or an active archive) are no longer skipped by the non-human add-on check:
  a user-interactive add-on (Copilot, Visio, Project, or a Power BI license) that
  such an account cannot use interactively is now surfaced as an independent
  reclaim candidate, with the
  assessment stating explicitly that retaining the mailbox does not require the
  add-on. Shared mailboxes already assessed for whole-account removal are still
  left to that assessment (no double-counting).
- The E3-to-E5 suite-inversion comparison now counts a standalone Microsoft
  Defender for Endpoint P2 license toward the add-on total for Microsoft 365
  family targets (Microsoft 365 E5 includes the same protection), instead of
  only noting it as contained. Office 365 family targets are unaffected. The
  Business-family downgrade checks recognize the same license spelling, so its
  holders are consistently excluded from those downgrade suggestions.

### v0.9.67 — Windows 10/11 Enterprise E5 (Original) priced and virtualization-aware

- The `WIN_ENT_E5` license now has its confirmed CSP price (€14.59/month) —
  its detection coverage was added in v0.9.65 but stayed silent behind the
  price guard until a verified price was available.
- The assessment for this license is deliberately cautious: Windows
  Enterprise E5's product terms grant virtualization use rights (Virtual
  Desktop Access, Azure Virtual Desktop, local virtual instances), so a
  holder with zero Windows activations may be a correctly-working virtual
  desktop user rather than waste — the card presents the potential yearly
  amount as a conditional figure and asks to verify the virtual-desktop
  dependency first, matching how the VDA-channel Windows licenses are
  already treated.

### v0.9.66 — Honest data-provenance wording; one source of truth for shared checks

- Assessments that reference the PSTN call log now distinguish "collected but
  incomplete for this run" from "not available" — a truncated call-log download
  no longer reads as if no records existed (the E5 voice assessment previously
  made that claim).
- The litigation-hold safety disclosure on full-removal assessments now comes
  from one shared source across all scenarios that use it, so wording stays
  consistent between cards; the no-activity assessment's hold caution regains
  its explicit note about obtaining legal/records-owner approval.
- An audit run where Exchange Online connected but returned no mailbox data is
  no longer treated as "verified" — affected assessments now carry the
  could-not-be-verified note instead of confident hold-checked wording.
- Suite-inversion and shelfware assessments now defer to a prior full-account
  removal finding only when that finding actually books savings — a zero-savings
  review card (for example on an admin account under automation review) no
  longer silently suppresses a genuine consolidation or reclaim opportunity,
  matching the behavior of the other savings-aware deference checks.
- Internal quality guards: the two spreadsheet-sanitizer copies are now
  drift-guarded against diverging, and the duplicated PSTN-completeness checks
  are consolidated behind one helper.

### v0.9.65 — Government/VL license coverage, restored CLI switch, session hygiene

- The audit now recognizes the Government and volume-licensing Intune variants
  (Microsoft Intune Government, Microsoft Intune Device for Government,
  Microsoft Intune Plan 1 A VL) and the Windows 10/11 Enterprise E5 (Original)
  license, all verified against Microsoft's licensing reference. Most
  importantly, a correctly-licensed Intune Government holder with an enrolled
  device is no longer flagged with a false licensing-compliance cost.
- The Windows and Intune standalone license lists are now maintained in one
  place with a drift guard, so future Microsoft SKU additions cannot silently
  fall out of coverage.
- The `-KeepHashedUPNs` switch is back on the command line (it existed in
  v0.7 but was lost in the v0.8 rewrite while the summary text still advised
  using it).
- The audit now disconnects its Microsoft Graph and Exchange Online sessions
  when a run completes, and a run started with `-RestorePrivacySetting` now
  restores the admin-center name-privacy setting even if the run crashes
  mid-audit (runs without the switch are unchanged — the setting is never
  restored automatically, since back-to-back runs need it to stay lowered).
- Generated spreadsheets additionally neutralize fullwidth Unicode variants of
  formula-starting characters, and per-user rows note when Cloud Licensing
  subscription data was unavailable during the run.
- The Notes section gains a short privacy runbook: the whole output folder
  (including the log file) is customer data, with an engagement-close
  checklist.

### v0.9.64 — Advisory wording completed across every deliverable; exec-summary display accuracy

- The executive summary's narrative text now uses advisory phrasing throughout —
  the last directive lines ("should only have…", "should be removed", "Reduce
  seat count…") are reworded as considerations, matching the assessment tone used
  everywhere else.
- Exec-summary display accuracy: the "Device Account / Stale Intune" line now
  shows its euro amount (it always had one — it just wasn't displayed), the
  Windows License Waste line gains its amount, standalone-Teams shelfware gets
  its own named Tier 1 line (its euros previously sat anonymously in the Tier 2
  subtotal), and the Copilot At Risk line is count-only (the tag itself is
  always a zero-savings watch item, so any amount shown there belonged to a
  different finding). Tier subtotals still reconcile exactly with the Estimated
  Optimization Potential.
- The Word proposal's closing page no longer contains an internal placeholder
  line, and its closing sentence now simply points at the interactive
  remediation dashboard for per-user detail.
- Heatmap text polish: the "No Audio Conferencing" guide note says the variant
  is *typically* lower cost (the audit itself flags the cases where it isn't),
  and all remaining special-dash characters in generated text were normalized
  for encoding safety.
- The Teams Shared Devices license (MCOCAP) is now named by its real Microsoft
  product name everywhere (one assessment previously called it "Teams Shared
  Space", a product that does not exist), and the calling-plan remediation
  prerequisite names the actual PSTN evidence the audit checks — including the
  caveat when only the unverified VoIP/video proxy was available.

### v0.9.63 — Duplicate-suite detection with disabled plans; one claimant per euro

- Duplicate-suite detection no longer goes silent for users holding two overlapping
  suites when the duplicate service plans (typically the second Exchange/Teams plan)
  are disabled on one of the assignments — that disablement is the standard
  dual-suite configuration and the strongest evidence *of* redundancy, not evidence
  against it. The assessment now names the disabled duplicate plans as evidence and
  adds a caution to verify which suite currently provides the mailbox/Teams service
  (and re-enable the retained suite's corresponding plans) before removing the
  redundant one. A child suite whose every service plan is disabled for the user is
  still flagged, with hedged wording at Review confidence.
- An idle add-on's cost is never claimed twice: when the suite-inversion assessment
  folds an add-on's cost into its E5-consolidation figure, the shelfware assessment
  now defers on that same add-on instead of booking its full cost a second time.
- Right-sizing and overlap assessments (Windows licensing, archive add-on, Defender
  overlap, Entra Suite overlap, bundle opportunity, Copilot, Cloud PC) now defer to
  a prior full-account removal finding on the same user — and only when that prior
  finding actually books savings, so a zero-savings review card (for example on an
  admin account) no longer silently suppresses a genuine reclaim opportunity.
- Copilot and Cloud PC informational findings still appear for dormant accounts:
  a confirmed "Copilot actively used" observation and a Cloud PC licensing
  prerequisite gap are independent signals, so only the money advice defers to the
  removal finding, never the informational or compliance card.
- The SharePoint plan-mismatch assessment no longer reads VoIP/video call counts as
  telephony evidence; it now uses the same verified PSTN-evidence check as the other
  telephony-aware assessments.

### v0.9.62 — Remediation guide restyled and completed; pricing line simplified

- The "How it works" guide's dense paragraph sections are now scannable legends:
  the risk section shows the actual Low/Medium/High chips it explains, the deadline
  section shows a sample deadline chip, and the money and cross-track sections use
  short bulleted rows instead of walls of text.

- The remediation plan's "How it works" guide now has a combined "Savings and
  compliance figures" section explaining both tracks side by side: the teal savings
  amount (each user attributed to exactly one package, so totals never double-count)
  and the peach compliance figure (a cost to close gaps, never mixed into savings).
- The closing note on effort and pricing simplified to "Remediation effort and
  pricing are scoped separately." — in the dashboard and in the Word proposal's
  methodology note and closing page alike (the commercial model is discussed
  per engagement, not pre-stated in the deliverables).

### v0.9.61 — Customer-facing guide content refreshed across both HTML deliverables

A full editorial and accuracy pass over every explanatory surface in the heatmap
dashboard and the remediation plan — content only, the visual design is unchanged:

- **Complete Assessment Guide coverage.** Every category and tag a report can surface
  now has a real tile subtitle and a real "Considerations" entry — more than forty
  entries were written for findings that previously fell back to a generic placeholder,
  and every entry (new and existing) was verified against what the assessment logic
  actually checks today. A new automated coverage guard fails the test suite if a
  future assessment ships without its guide text.
- **Advisory tone throughout.** The guide's tier descriptions, considerations, and
  overlay copy consistently present options rather than instructions, matching the
  assessments themselves.
- **Accuracy fixes.** Stale claims corrected — including a tile that described a
  "declining usage" check that never existed, Cloud PC wording that asserted a
  measurement window the underlying report does not have, and time-window statements
  that now follow the report period the audit actually ran with instead of a
  hardcoded 90 days. The welcome overlay's worked example now computes its prices
  from the live pricing data at generation time, so it can never drift stale again.
- **Remediation plan guide additions.** The "How it works" guide now explains the
  risk chips (verified against how every action is actually classified), the renewal
  deadline chips, and each headline figure via hover tooltips — including that the
  recoverable total never double-counts a user. The additional-findings section is
  reworded in customer language.

Verified with expanded automated coverage and both deliverables regenerated and
inspected against reference report data.

### v0.9.60 — EXO-only downgrade covers HUB-channel E3, protects unattended licenses

- The email-only Exchange downgrade assessment now recognizes the HUB purchasing-channel
  spelling of Microsoft 365 E3 EEA (no Teams). While that variant has no confirmed price
  on file, the assessment presents the option without a savings figure — and never
  renders a false zero price for any unpriced license, matching the convention
  established elsewhere in v0.9.59.
- The Microsoft 365 E3 Unattended License is deliberately excluded from this assessment:
  that license exists for unattended Office Apps automation, which is invisible to the
  activity reports, so an "email-only" reading is structurally unreliable for it and a
  standalone-Exchange downgrade could strip the entitlement the license was bought for.

### v0.9.59 — Deliverable money display and SKU data consistency

Display-accuracy and SKU-coverage batch (deep-review batch 2):

- **Heatmap tile totals no longer double-book savings.** A tile's detail modal summed
  savings across every listed user, including users whose savings are booked under a
  different tile (their primary category) — the modal total could exceed the tile card's
  own figure. The modal now books primary-category members only, mirroring the card;
  users attributed elsewhere show a marker with an explanatory tooltip, and SKU-level
  modals (which intentionally sum across all findings) are relabeled to say so.
- **Spreadsheet and CSV formula-injection hardening.** All XLSX exports and the
  executive-summary/delta CSVs now neutralize cell values that begin with `=`, so a
  crafted display name can never execute as a formula when the report is opened.
- **Unassigned-license pool matches the executive summary.** The remediation plan's
  true-down package now applies the same subscription-status filter as the executive
  summary, so a suspended subscription's seats can no longer inflate the pool.
- **Premium-suite recognition is alias-complete.** Shared-mailbox/room premium-suite
  findings and frontline right-sizing now recognize every Enterprise-suite spelling
  (EEA no-Teams, HUB, unattended-license variants) plus Business Premium, via a single
  alias-resolved membership helper instead of hand-kept literal lists.
- **Teams unbundling covers more bundled SKUs.** Business Basic (prepaid), Business
  Standard (prepaid), Microsoft 365 F1, and the E5 without-Audio-Conferencing /
  with-Calling-Minutes variants are now assessed for the no-Teams switch, each mapped
  to its variant-correct no-Teams counterpart (verified against Microsoft's licensing
  reference); the E5 variants also get the Teams Phone verification caveat, and a
  variant with no real no-Teams counterpart is presented without an invented figure.
- **SKU trigger lists completed.** Defender-overlap, Intune-Suite-overlap, E5-voice,
  and audio-conferencing assessments now recognize the EEA/HUB/unattended E5 and E3
  spellings they were missing; downgrade targets always preserve the held variant.
- **Collection warnings reach the end-of-run summary.** A failed compliance collection
  (DLP, labels, or retention) and a sign-in fetch that returns no activity data now
  appear in the closing warning rollup instead of only in the log.

Verified with expanded automated coverage and regenerated deliverables (heatmap,
customer workbook, remediation plan) inspected against reference report data.

### v0.9.58 — Share-safe demo export, privacy-restore completeness, and setup-script accuracy

Security and operational hardening batch (deep-review batch 3):

- **A genuinely share-safe remediation demo file.** `M365-RemediationPlan.ps1 -DemoOutput`
  now writes a second HTML file whose raw source contains no real identifiers at all:
  names, UPNs, and departments are anonymized in PowerShell before the file is written
  (deterministic pools, empty fields stay empty), assessment text is replaced with a
  placeholder, the progress key is a hash, the visible header shows a generic tenant
  label, and progress/export controls are disabled. The in-browser `?demo=1` view now
  also anonymizes departments and displays a banner stating that view is NOT share-safe
  (it masks on screen only). A new README section documents which deliverables may be
  shared outside an engagement -- the demo export is the only one.
- **Privacy restore on catastrophic abort.** When `-RestorePrivacySetting` is passed,
  the all-users-failed abort now restores the tenant's report-privacy setting before
  terminating, matching the empty-tenant abort's existing behavior.
- **Setup-script accuracy.** The app-registration script's generated details file now
  builds its permissions list from the same array the grant loop uses (two granted
  permissions were previously missing from the customer-facing list), and it explicitly
  documents that the signing certificate stays installed for repeat audit runs.

Verified with expanded automated coverage and a regenerated demo export checked for
identifier leakage against real report data.

### v0.9.57 — Assessment money truth and Exchange-data honesty across reclaim assessments

A residual-risk review of the assessment catalog found two classes of money-accuracy
defects, both now closed:

- **Partial-license savings no longer book the whole account.** The standalone Exchange
  shelfware (275) and standalone Teams shelfware (091) assessments price a single
  license, but were classified so that the report booked the account's ENTIRE license
  cost as savings whenever other paid licenses were co-held. Both now book exactly the
  figure their own text states, name the co-held licenses excluded from it, and carry a
  price guard so an unpriced license can never inflate the booked amount. The Teams
  assessment also now recognizes SharePoint activity as use of the SKU's bundled
  workloads before proposing full reclaim.
- **"Hold status was never checked" is no longer treated as "no hold".** On runs where
  Exchange Online data was not collected, litigation-hold status is unknowable -- yet
  full-removal assessments (never-signed-in 030 incl. its automation-account branches,
  dormant 040, no-activity 050, Exchange Kiosk right-size 205, Exchange-only downgrade
  256, archive add-on review 210, standalone Exchange shelfware 275, unlicensed-data 155)
  previously read that as confirmed clear. Every affected assessment now discloses the
  gap explicitly and demotes to Review; the archive add-on review's hold-dependent branch
  (add-on assigned but no archive provisioned) additionally books no savings amount (the
  figure appears only as a conditional in the assessment text), since an unverified hold
  undermines that branch's own premise -- its Plan 2 redundant-archive branch is
  hold-independent and unaffected. A shared helper (`Get-HoldDisclosure`) drives the never-signed-in and dormant
  assessments (030/040) and is gated on real mailbox evidence so it stays silent for
  accounts with no mailbox at all; the remaining assessments carry the same disclosure
  inline, and the never-signed-in remediation package gains the same hold-verification
  prerequisite its siblings carry.
- **Shared-mailbox retain findings can no longer absorb other savings.** Assessment
  branches that conclude a shared mailbox's license must be KEPT (oversize, active
  archive, size unknown) now carry their own tag, so the remediation plan attributes any
  co-occurring savings (for example a redundant archive add-on) to the action that earns
  them instead of the "unlicense shared mailboxes" package the assessment itself argues
  against. Dashboards group the new tag under the existing Shared Mailbox tile.

Verified with expanded automated coverage (2,028 -> 2,120 tests) and regenerated
deliverable previews; assessments with unchanged inputs render identically.

### v0.9.56 — Automation Account no longer overrides real Teams engagement

An assessment-quality review of generated deliverables found that genuinely active
employees could be flagged **Automation Account** -- accounts with dozens of private
Teams chats and several calls recorded in the reporting window. Traced to
`SignInLogCollection.psm1`'s non-interactive sign-in log classifier: its "Automation"
verdict (steady traffic, one application, 0% device-bound) is also exactly what a
human's Teams client produces on an unregistered device (a personal phone, BYOD, or a
plain web session) -- and 030-NeverSignedIn / 040-Dormant let that verdict override
real workload-activity evidence outright.

- New shared helper `Test-HasHumanTeamsSignal` (Helpers.psm1) is true when an
  account recorded a real Teams call, a private 1:1 chat message, or an organized
  meeting -- direct evidence of live human interaction an automation or service
  account would not produce. Deliberately excludes channel/team chat (a bot could
  plausibly post there) and plain meeting attendance (weaker than organizing one).
- Both scenarios now gate their "Automation" verdict branch on the *absence* of
  this signal -- when present, the account falls through to the existing, already
  properly-hedged **Stale Sign-In** (040) or activity-detected (030) assessment
  instead, with a note naming both the NI evidence and the contradicting Teams
  signal so the reader sees why the automation reading isn't being asserted.
- No change to the Automation verdict's role elsewhere (UPN-pattern-based
  detection, litigation-hold handling, or any other scenario) -- this is scoped to
  the two places a profiled NI-log verdict alone could override direct evidence.
- **cubic follow-up fixes** (2 P1, 2 P2): `TeamsMeetingsOrganized` is not one of
  `TeamsTotal`'s summands, so an account whose *only* signal was an organized
  meeting bypassed the new guard entirely and still landed on the full-cost
  no-activity path -- both scenarios' activity gates now explicitly include the
  human-signal check, and the organized-meeting evidence is named in the
  activity detail list. Also corrected wording that implied the NI log (a fixed
  7-day window) and Teams evidence (the tenant's configured, often longer,
  reporting period) necessarily overlap -- reworded to name the actual window
  each source covers instead of claiming "the same window."
- Test coverage: 2,022 → 2,028 Pester tests. All 6 new tests (4 for the original
  fix, 2 for the cubic follow-up) verified meaningful by temporarily reverting
  each change and confirming the corresponding tests failed first.

### v0.9.54 — Sign-in log pacing survives internal retries too

cubic follow-up on v0.9.53's same-day fix: the pacing clock now correctly marks
request start, but only accounted for `Invoke-GraphWithRetry`'s single, outermost
call -- if that function retried internally (a 429/5xx), the true last HTTP attempt
fired later than the call's own start, so the outer clock could still understate how
recently a request actually happened and let the next one fire too soon right after
a retry.

- `Invoke-GraphWithRetry` gained an optional `-LastAttemptStopwatch` `[ref]`
  parameter (Helpers.psm1, default unset -- no-op for its ~40 other call sites),
  updated to a fresh marker at the start of *every* internal attempt. By the time the
  function returns or throws, the ref reflects the most recent attempt, not the
  first.
- `SignInLogCollection.psm1` reads this back after each call and re-syncs its outer
  pacing clock from it, so a request that retried internally is measured from its
  real last attempt instead of the call's original start.
- A `[ref]` parameter cannot carry an explicit `= $null` default in PowerShell --
  the default expression itself is run through the same type-transformation
  pipeline as a supplied argument, and `$null` cannot transform into a `[ref]`,
  throwing for every one of the ~40 existing callers that omit the parameter. Caught
  by running the new tests before assuming they passed; fixed by omitting the
  default entirely (PowerShell's normal not-supplied-so-`$null` behavior applies
  without it).
- Test coverage: 2,017 → 2,022 Pester tests. New regression tests verified
  meaningful the same way as v0.9.53's: temporarily reverted the fix, confirmed all
  four new tests failed, restored it.

### v0.9.53 — Sign-in log pacing clock now marks request start, not finish

Follow-up to v0.9.52, same day: the just-shipped pacing was still measurably
slower than the throttle ceiling required. The pacing clock was resetting AFTER
each request completed (in a `finally` block), so it measured the interval from
when the PREVIOUS request *finished* rather than when it *started* -- meaning
every request's own round-trip time was pure overhead added on top of the pacing
interval, instead of counting toward it. A request that took 500ms plus a 2200ms
wait cost 2700ms total, not 2200ms.

- The clock now marks the moment a request is about to fire, not when the previous
  one finished. A request that already took `MinRequestIntervalMs` (e.g. it hit an
  internal retry) needs zero extra wait before the next one -- the actual safety
  margin under Graph's 5-requests-per-10-seconds ceiling is unchanged, this only
  removes padding that was never necessary.
- This also fully subsumes v0.9.52's mid-run-failure clock-reset fix: marking the
  clock unconditionally *before* every attempt (rather than *after*, in a `finally`)
  structurally can't skip a failed attempt, so the extra `try/finally` wrapping
  around the reset is no longer needed.
- New test proves the fix directly via an ordered call log (asserts the sequence is
  reset-then-request for every attempt, never request-then-reset) -- verified
  meaningful by temporarily reverting the fix and confirming the test fails with
  exactly the expected mismatch before restoring it.
- Test coverage: 2,016 → 2,017 Pester tests.

### v0.9.52 — Throttle-aware pacing and a live status bar for sign-in log profiling

The non-interactive sign-in log profiling collection (`SignInLogCollection.psm1`) could
take several minutes on a tenant with 100+ candidates, with no indication of progress in
between -- a single static console line that read as hung. Investigation traced this to
Microsoft's own documented Graph throttle for the `signIn` resource (5 requests per 10
seconds per app per tenant), a hard ceiling no amount of code change removes.

- **Deliberate pacing**: every individual request against `auditLogs/signIns` -- across
  candidates and across a single candidate's own paged requests -- is now paced at a
  minimum interval apart, staying comfortably under the documented ceiling instead of
  firing as fast as `Invoke-GraphWithRetry` allows and eating reactive 429-retry
  overhead. New pure helper `Get-PaceSleepMs` computes the wait.
- **Live status bar**: a `Write-Progress` status line now reports "N / Total candidates"
  with a live ETA as the run proceeds, replacing the single static console line.
- **Review fixes** (two, from an adversarial review pass on this same PR):
  the pacing clock only reset after a *successful* request, not a failed one -- on any
  candidate after the first, a request failure left the clock stale, so the very next
  real request could fire far sooner than the intended minimum interval, right after the
  kind of failure most likely to cascade into another 429 (fixed: the clock now resets
  on every attempt, success or failure); and the pacing only covered the outer request
  cadence, not `Invoke-GraphWithRetry`'s own internal 429/5xx retries, which use their
  own exponential/`Retry-After` backoff and could occasionally undercut the intended
  interval -- `Invoke-GraphWithRetry` gained an optional `-MinRetryDelaySeconds` floor
  (opt-in, default 0, no behavior change for its ~40 other call sites) so this
  collector's internal retries respect the same floor as its outer pacing.
- No change to candidate selection, the lookback window, or any assessment logic --
  this is a pacing/UX fix only.
- Test coverage: 2,005 → 2,016 Pester tests.

### v0.9.51 — Review follow-ups: partial-data honesty, a licensing alias, and three assessment fixes

Five fixes from a review pass over recent batches -- a data-completeness gap in the
PSTN evidence path, a licensing alias, and three assessment-accuracy hardenings:

- **Teams Phone Review (105) / Calling Plan Right-Size (106) / Audio Conferencing
  Shelfware (250)**: PSTN call-log paging truncation no longer reads as
  confirmed-zero. A completeness flag now threads from collection through the
  shared evidence helper into these three assessments -- on truncated data,
  the Calling Plan Right-Size check (106) withholds its downgrade assessment
  entirely rather than reading a truncated log's zero international calls as
  confirmed domestic-only, while the Teams Phone Review (105) and Audio
  Conferencing Shelfware (250) checks fall back to their pre-existing hedged
  wording instead of asserting a clean zero; presence-based observations
  (calls actually recorded for the user) are unaffected.
- **Duplicate Detection (070) / Suite Inversion (085) / Bundle Consolidation
  (185)**: a Learn-verified coverage alias recognizes the standalone Defender
  for Endpoint P2 license (MDATP_XPLAT) as covered by suites carrying the same
  service plan (the Microsoft 365 E5 family and the security suites carrying
  the same plan) -- these assessments stop listing it as a surviving separate
  cost under those suites.
- **Legacy Service Account (130)**: now stands down for an account already
  classified by Never Signed In (030) or Dormant (040) -- including their
  Automation Account, Onboarding Watch, and Stale Sign-In sub-routes -- and for
  disabled accounts, shared mailboxes, or room/equipment accounts, so the same
  account does not receive a downgrade assessment on top of a removal or
  conversion assessment.
- **Windows License Waste (215)**: when a user holds more than one standalone
  Windows subscription, the assessment now picks the highest-cost one
  deterministically, instead of depending on collection order.
- **Intune Shelfware (225)**: hardened against absent SKU reference data -- a
  tenant missing the relevant SKU-capability lookups no longer risks a script
  error.
- Test coverage: 1,947 → 1,995 Pester tests.

### v0.9.50 — Assessment coherence for automation-classified accounts

Follow-up pass from the sign-in log evidence release's assessment-quality review:

- **Deference gates**: the Purview coverage review (142), Exchange Kiosk right-size (205), and
  bundle opportunity (278) assessments now stand down for accounts already classified as
  Automation Account, matching how they treat the other full-removal classifications -- a
  right-sizing or add-on observation is moot when the assessment already presents the full
  license for review. The no-activity check (050) gains the same guard defensively.
- **Litigation-hold consistency**: the Automation Account assessment reached via the
  service-account naming pattern in Never Signed In (030) now flags hold-bound mailboxes at
  Review confidence with the standard hold caution, matching every other path to that
  assessment.
- Test coverage: 1,995 → 2,005 Pester tests.

### v0.9.49 — Non-interactive sign-in log evidence for automation detection

Adds a direct-evidence check for telling automation accounts from human accounts, replacing
the indirect naming-pattern and recency heuristics the Automation Account and Dormant
assessments previously relied on alone:

- **New collection module — `SignInLogCollection.psm1`**: for licensed accounts whose
  interactive sign-in is stale or absent but whose non-interactive sign-in is recent, profiles
  the last 7 days of non-interactive sign-in events (beta `auditLogs/signIns` endpoint, capped
  per user) and classifies the signature: steady traffic, a narrow set of client apps, and no
  device ID on the observed sign-ins is consistent with unattended automation; device-bound or
  app-diverse traffic is consistent with a user's own device refreshing tokens in the background.
- **Never Signed In (030) / Dormant (040)** now read the classified verdict as evidence: an
  automation signature fires the Automation Account assessment directly and quotes the
  observed sign-in profile in the finding text; a user-device signature suppresses the
  automation label -- 040 falls back to the base Dormant assessment, and 030's naming-pattern
  heuristic is overridden rather than trusted on its own.
- **New Graph permission — `Directory.Read.All`**: required alongside `AuditLog.Read.All` for
  the `auditLogs/signIns` query (Graph checks tenant licensing on this call and returns an
  intermittent 403 without it). **New in this release; existing app registrations must re-run
  the setup script and re-consent before this data is collected.**
- **Graceful degradation**: the sign-in log endpoint also requires Entra ID P1/P2 on the
  tenant. Without the license, without consent, or on any collection error, profiling
  soft-fails -- 030/040 simply keep their pre-existing hedged wording and no scenario is
  skipped.
- Test coverage: 1,883 → 1,947 Pester tests.

### v0.9.48 — Assessment terminology in all report columns

Completes the terminology-consistency effort: the four CSV/XLSX columns that
still carried the internal `Recommendation` prefix now read `Assessment`,
matching the advisory language already used in every card's own text.

- **Column renames** (`M365_LicenseOptimization_{ts}.csv` and the in-process
  XLSX): `Recommendation` → `Assessment`, `Recommendation Category` →
  `Assessment Category`, `Recommendation Confidence` → `Assessment
  Confidence`, `Recommendation Tier` → `Assessment Tier`.
- **Summary text heading**: the `.txt` summary's section heading is now
  `ASSESSMENT DISTRIBUTION:` (previously `RECOMMENDATION DISTRIBUTION:`).
- **Workbook tab**: the Excel pivot sheet is now named `Assessments`
  (previously `Recommendations`), in both the in-process workbook
  (ExcelWriter.psm1) and the customer-facing copy (M365-SummaryXLS.ps1).
- **Previously saved reports stay usable**: a CSV generated before this
  change can still be passed to `-PriorReportPath` for a delta comparison
  and still re-runs cleanly through the remediation dashboard and proposal
  generator — both normalize the old column name on import rather than
  requiring a re-run. The Word assessment report accepts either the old or
  new `.txt` section heading, and the customer-facing XLSX post-processor
  renames either the old or new column headers and worksheet tab it finds.
  Two paths have no such tolerance and require a report generated by this
  version or later: the HTML heatmap dashboard, and a standalone workbook
  rebuild via `M365-MakeXLS.ps1` (which re-runs the Excel writer over a
  saved CSV and would otherwise produce a workbook missing the category
  tabs and Assessments pivot).
- Test coverage: 1,879 → 1,883 Pester tests.

### v0.9.47 — Evidence enrichment: assessments show the data behind their claims

A finding is easier to act on when the card shows the evidence it rests on.
Fifteen assessments now render supporting data the audit already collects —
each claim gated on its data source, so anything unmeasured is omitted rather
than asserted:

- **Compliance Gap (110)**: Conditional Access cards name the policies (up to
  three inline, then "first three, ..."), Defender for Office 365 cards name
  the policy types, and PIM cards name the roles behind the count. Also fixes
  a counting bug where a user with multiple PIM roles was always reported as
  holding a single role.
- **Disabled Account (010)**: the generic card now anchors each account with
  its last interactive sign-in, most recent recorded workload activity (or an
  explicit "never recorded" / "could not be verified" statement), and mailbox
  size — previously identical cards become individually gradable.
- **Dormant (040)**: the base card carries the same workload-history note its
  sub-variants already had.
- **Teams Phone Review (105)**: the card no longer just asks "is a PSTN route
  configured?" — when the PSTN call log was collected, it answers from the
  user's own call records, scoped honestly to what that log covers (Calling
  Plan / Operator Connect / Teams Phone Mobile plus Audio Conferencing
  dial-in; Direct Routing is logged separately and is neither claimed nor
  denied from this data).
- **Shared Mailbox (020)**: the safe-to-remove card states which checks passed
  (no litigation hold, no active archive, no Defender for Office 365 policy
  scope) — each claim rendered only when that check's data was actually
  collected in that audit.
- **Admin Review (060)**: adds measured email/Teams activity and the admin
  privilege level, showing what the separate-admin-account suggestion is
  weighed against.
- **Guest Review (125)**: a guest whose only signal is app/platform usage (all
  activity counters zero) now has that signal named ("Office web apps: Word,
  Excel") instead of a bare "shows activity".
- **Security Gap (140)**: adds a per-user exposure line (Intune-enrolled
  devices, email actions) so SKU-identical cards differ by real exposure, and
  cross-references a co-fired risk-based-CA gap — the Defender Suite upgrade
  path includes Entra ID P2 and would resolve both, avoiding a double
  purchase of standalone P2.
- **Stale Activation (270)**: states the user's other measured activity — the
  evidence that separates "stale device" from "user left".
- **Unlicensed Data Risk (155)**: the unlicensed-data card shows the account's
  last sign-in as staleness context (the 60/93-day OneDrive clocks themselves
  run from license removal, which the audit does not capture); sizes at or
  above 1 GB render in GB and OneDrive shows its file count.
- **Cross-assessment coherence (090/195/225)**: Teams Unbundling notes when
  the same account's admin-review assessment may move the license to another
  user; the Business Premium consolidation notes it also closes the
  separately assessed security gap; the Intune suite-shelfware card names
  workloads that would survive suite removal because another held license
  supplies them independently.
- **Business Downgrade (145) / Never Activated (271)**: when the proposed
  Business Basic target is already assigned alongside the subject seat, the
  card says so — and reconciles with the Duplicate Detection finding as two
  alternative resolutions of the same overlap. The Business Downgrade card
  states both the conservative Standard-to-Basic delta and the full Standard
  cost freed by removing the Standard seat outright; the Never Activated card
  states the cost freed by removing the desktop-bearing seat and demotes to
  Review confidence so a human resolves the overlap.
- **Never Signed In (030)**: accounts created from 2021 onward drop the
  April-2020 sign-in-tracking explainer (confusing trivia on a clearly modern
  account); accounts created near that boundary keep it, where the fact is
  load-bearing.

### v0.9.46 — Consolidation and downgrade assessments disclose the fate of co-held licenses

A card that proposed a license change while the user held OTHER paid SKUs
stayed silent about what happens to them. Seven assessments now say it
explicitly, without changing any savings figure:

- **Suite Inversion / E5 Consolidation (085)**: "consolidating to a single
  E5 licence" now names what the E5 target does NOT absorb ("Not absorbed by
  Office 365 E5 and remaining as separate cost: Microsoft Entra ID P1;
  Microsoft 365 Copilot"), softens the "single licence" phrasing when
  survivors exist, and separately names a co-held suite the target would
  fully supersede (e.g. EMS under Microsoft 365 E5) — deferring to the
  Duplicate Detection finding when that already claims the suite.
- **Bundle Consolidation (185)**: the "unified bundle" card states its scope
  ("the consolidation covers only the three named licenses") and names
  co-held paid SKUs that remain separate cost.
- **Teams Unbundling (090) and Exchange-Only Downgrade (256)**: when a
  standalone Teams-dependent add-on is co-held (Teams Phone, a Calling Plan,
  Audio Conferencing, Teams Premium), the card now warns that the proposed
  no-Teams / standalone-Exchange target removes the base those add-ons
  require. The Teams Unbundling assessment demotes to Review confidence in
  that case (a swap that would strand a paid add-on needs a human decision).
- **Business Premium Review (260)**: the Business Standard downgrade option
  now discloses that a co-held Defender/Purview Suite *for Business* requires
  the Business Premium base and cannot remain on Business Standard, and
  demotes to Review confidence when that applies.
- **Legacy Service Account (130)**: the savings figure compares the account's
  ENTIRE licensing stack against the single Exchange plan — the card now
  names all held paid licenses and states that premise.
- **Bundle Opportunity (278)**: consolidating an Apps for Enterprise holder
  into Business Standard now carries the same Shared Computer Activation
  caveat the Apps Arbitrage assessment already had (shared wording, single
  source of truth).

### v0.9.45 — Route coherence: fixed contradictions, labeled alternatives, added a route-decision badge

This tool presents both a cost-reduction ("savings") route and a
compliance-investment route per user — by design, both stay visible and
neither is ever suppressed. Reviewing real assessment cards surfaced two
places where that design read as the tool disagreeing with itself, plus a
request for a way to spot users where a genuine decision is needed.

**Two genuine defects, fixed:**
- **Duplicate Person Review** flagged deliberate admin/productivity account
  pairs (e.g. `jsmith` / `admjsmith`) as a possible duplicate to consolidate
  — exactly the separation Admin Review recommends as good practice, not a
  problem. The assessment now recognizes the pattern: the admin account
  names the likely pairing directly, the non-admin side gets a matching
  hedge (it cannot see the paired account's own admin status).
- **Teams Phone Review**'s "no calling plan detected" finding said nothing
  when the same account was separately flagged inactive (never signed in,
  dormant, etc.) — a working phone number nobody signs into is a resource-
  or shared-line pattern, and that fact is a safety gate on any reclaim, not
  a footnote. The card now surfaces it explicitly before any license action.

**Three route forks, labeled (not suppressed):** Business Downgrade names
the Security Gap finding as the alternative route when both fire on the
same user; the Business Premium consolidation notes that its math assumes
the Business Standard downgrade route was *not* taken; and a Security Gap
finding on an account already flagged for removal now states its options
apply only if the account is retained. All three are wording-only —
savings figures, tiers, and confidence levels are unchanged, and neither
option is ever hidden.

**Route-decision badge (heatmap):** a new chip — matching the existing
admin-privilege chip's visual style — now marks users who carry both a
real savings-route finding and a real compliance-route finding
simultaneously (67 of 3336 rows on the reference tenant), making the users
who need an explicit savings-vs-compliance decision from the customer
findable at a glance rather than requiring a card-by-card read. The
classification (savings/compliance/informational) is derived from each
finding's remediation tier and cross-checked against the remediation
plan's own action catalogue, so the two deliverables can never disagree
about which route a finding belongs to.

### v0.9.44 — Stale Sign-In assessments name the activity source and the token-refresh evidence

The Stale Sign-In finding (no interactive sign-in beyond the threshold, but
real M365 workload activity in the window) listed its detected channels as a
bare "(desktop app usage, web app usage)" — which reads like Office desktop,
even when both signals came from the Teams client alone (the two sources are
independent reports: the M365 Apps usage report covers only the five Office
apps, the Teams device usage report covers the Teams client — a real
Teams-only user on Windows + browser surfaced the ambiguity). The
parenthetical now names the source per channel: "(desktop app usage: Teams;
web app usage: Teams)", or "Office apps and Teams" where both apply. The
assessment also now cites the last non-interactive sign-in ("2026-06-30 (15
days ago) -- background token refreshes keep this account working without an
interactive prompt") — the evidence that explains why an actively-working
user appears in a sign-in hygiene review: their access rides on long-lived
tokens / device SSO rather than interactive sign-ins. The truly-dormant
branch already cited this; the Stale Sign-In branch did not.

### v0.9.43 — Remediation plan: hold prerequisites state what the audit verified

Several remediation packages carried a "No litigation hold on the mailbox --
verify per user before unlicensing" prerequisite, phrased as if the audit had
never looked — when in fact every emitting assessment checks the mailbox's
litigation-hold status from Exchange Online. The prerequisites now state the
fact: "(already verified by the audit ...)", with each package's own detail —
dormant/zero-activity/automation/admin packages note that hold-bound users are
flagged Review-confidence in their assessment and should retain the license;
the shared-mailbox package notes hold-bound mailboxes are reported in a
separate package; the zero-activity Exchange package notes affected mailboxes
are excluded entirely. The wording is dynamic: on a run where Exchange Online
data was not collected (the hold status genuinely could not be checked), the
same prerequisites render "(could not be verified -- Exchange Online data was
not collected during this audit; check manually before acting)" instead, in
both the remediation dashboard and the Word proposal. The execution steps keep
their "verify no litigation hold" action as an execution-time re-check — a
hold placed after the audit ran would not appear in a point-in-time report.

### v0.9.42 — Remediation plan: Business Premium consolidation step names its add-ons

The "Consolidate add-ons to Business Premium" package's step read "map the
Business Standard + security add-on stack to Microsoft 365 Business Premium",
which was easy to misread as involving the Microsoft Defender Suite for
Business Premium add-on (a product that *requires* a Business Premium base and
cannot sit on Basic/Standard — a fact the same users' assessment cards state
in a different context). The step and prerequisite now name what the package
actually consolidates: standalone SKUs that Business Premium already covers
(Entra ID P1, Intune) stacked next to Business Standard — and the step
explicitly retains any uncovered add-ons the per-user assessment names as
separate cost on top of Business Premium (the E5-grade Defender Suite /
Purview Suite for Business bundles), matching the scenario's own coverage
logic.

### v0.9.41 — Never Signed In: new-account grace period + Onboarding Watch

An account under 60 days old with no sign-in yet is normal onboarding lag,
not license waste — but the Never Signed In assessment flagged it at full
reclaim (the triggering real case: a 31-account bulk-provisioning batch, all
created the same day, flagged 33 days later). Three age bands now apply, to
every branch including the automation-account pattern (a weeks-old service
account may still be mid-deployment):

- **Under 30 days**: no finding at all — provisioning lag is expected.
- **30–59 days**: a new savings-free **Onboarding Watch** finding (own
  heatmap tile) — a month of provisioned-but-untouched licenses is worth a
  "is the rollout on track?" conversation while there is still time to true
  down, and pure suppression would make a stalling provisioning wave
  invisible between audit runs. It never books savings and never enters the
  remediation plan; it is a watch list, not a work list.
- **60+ days**: the full Never Signed In assessment, unchanged.

The bands only apply when the account's creation date is actually known; an
unknown creation date keeps the existing ambiguous-wording treatment. The
day count itself now floors partial days instead of rounding (an account
59.5 days old previously read as 60 and left the grace window half a day
early).

### v0.9.40 — Receive-only never-signed-in mailboxes get the shared-mailbox conversion option

A licensed account with no interactive sign-in on record whose only measured
activity is receiving mail (0 sent, N received, zero Teams/OneDrive/SharePoint,
no app usage) behaves like a receive-only endpoint — the assessment previously
named "receive-only mail flow" as the cause but never offered the action it
implies. The Never Signed In assessment now surfaces conversion to a shared
mailbox (free under 50 GB, primary SMTP and aliases preserved) with the
conditional reclaim figure in prose, and — when the mailbox sits in Defender
for Office 365 policy scope — the standalone MDO P1 add-on required to keep
that protection, with the netted figure. When the account also meets the full
conversion thresholds the Dormant scenario already uses (over 100 received,
over 100 MB retained), it gets the same Shared Mailbox Candidate finding with
booked savings that dormant accounts get — a never-signed-in account is an even
stronger conversion signal, so only dormant users receiving it was a gap.
Guards mirror the established license-removal classes: litigation hold and
admin accounts are excluded, and the mailbox shape must be Exchange-verified.
A mailbox that matches the conversion shape but carries an in-place archive
or sits at/over the 50 GB unlicensed shared-mailbox cap gets a blocked-variant
assessment that names the blocker and presents a blocker-specific
retain-a-license option instead of the free-conversion path — never a silent
full-cost reclaim. The retained license depends on the blocker: an archive
alone can be kept with Exchange Online Plan 2 or Plan 1 + Archiving, but an
over-50 GB primary mailbox requires Plan 2 (Plan 1 + Archiving adds archive
capacity only and does not raise the 50 GB primary cap). When the mailbox is
in Defender for Office 365 policy scope, the reclaim figures are presented
MDO-aware (keep a standalone MDO P1 for the netted figure, or exclude from
MDO scope for the full figure) rather than as an unconditional full cost. Two fixes landed alongside in the
Dormant scenario's own Shared Mailbox Candidate finding: the MDO-covered leg
now reports its netted savings figure correctly in the CSV (it previously
booked the full license cost, contradicting its own text), and archived or
over-cap mailboxes get the same blocked-variant treatment there (the old gate
had no archive check and no 50 GB upper bound, so a 60 GB mailbox could be
told conversion was "free under 50 GB").

### v0.9.39 — Remediation plan: centered filter + select-all checkbox

The per-package filter field is now horizontally centered inside the modal
instead of hugging the left edge. Every package modal also gains a select-all
checkbox in the table header, to the left of the Name column: it ticks or
clears every currently visible row in one click (respecting an active filter
— a row hidden by the filter is left untouched), and its own checked state
reflects whether everything currently visible has been addressed.

### v0.9.38 — Dashboard headers show month + year only

The heatmap and remediation plan header subtitle previously showed the full
report date (e.g. "15 Jul 2026"). It now shows just the month and year (e.g.
"July 2026"), matching how the report period is meant to read on a
customer-facing deliverable.

### v0.9.37 — Remediation plan: per-package filter replaces the main-page search

The user search box that previously sat above the phase columns on the main
dashboard page is gone. Instead, every package modal (savings, compliance, and
the unassigned-license pool) now has its own filter field that narrows that
package's affected-user list by name or UPN, or affected-SKU list by friendly
name, as you type. The Export CSV button always exports the full list
regardless of an active filter.

### v0.9.36 — Remediation plan: Export CSV button moved next to the risk chip

The Export CSV button in each remediation package modal now sits directly next to
the risk chip in the header, instead of down by the affected-users table.

### v0.9.35 — Remediation plan: per-package CSV export and a global user search

Each work package in the remediation dashboard now has an **Export CSV** button that
downloads the affected-user list — name, UPN, assigned licenses, annual cost, attributed
savings (savings lane only), the current addressed/open checklist state, and the user's
status in the other track — as a worklist snapshot to hand to whoever executes the
changes. The file uses a semicolon delimiter with a UTF-8 byte-order mark so European
Excel opens it correctly on double-click, exports money as whole euros, and neutralizes
spreadsheet formula injection the same way the audit's own CSV writers do. The unassigned-
license pool package exports its SKU rows the same way. The button is hidden in demo mode:
anonymized data never leaves the page as a file.

A **search box** above the phase columns finds any user by name or UPN and shows every
work package they appear in, with a done/open badge per package; clicking a result opens
that package directly. In demo mode the search operates on the anonymized names.

### v0.9.34 — Copilot Adoption tab: trend chart callout moved above the chart

The "N owned · N used on a typical day · ~N idle" summary line under the Copilot Adoption
tab's 90-day trend chart now appears directly under the chart's subtitle, ahead of the chart
itself, so the headline numbers are visible before scrolling past the graph.

### v0.9.33 — Copilot Adoption tab: window labels follow the real audit period, richer one-line verdict

The Copilot Adoption tab's window labels ("Ever used (90d)" and similar) previously assumed
every audit ran with the default 90-day period. They now follow the audit's real `-ReportPeriod`,
so a 30-day or 180-day run shows the correct window instead of a hardcoded "90d".

The one-line verdict at the top of the tab previously recognized only one adoption pattern
("Wide reach, shallow daily depth") and fell back to a generic sentence for every other tenant.
It now also recognizes strong, everyday adoption; broadly low reach (the license is largely
unused — the single most actionable Copilot finding a tenant can have, and one that now stays
hedged rather than asserted if the underlying usage data couldn't be measured this run); and
usage trending up or down between the first and last windows of up to 30 days each (shorter for
a report shorter than 60 days — a D30 run compares two 15-day windows). The existing
wide-reach/shallow-depth wording was also corrected to no longer claim usage is "concentrated
in a few apps" — a detail this summary card doesn't measure — and the "active on a typical day"
percentage now compares against the seat count averaged over that same window, rather than
against today's seat count alone, so the figure stays accurate for a tenant whose seat count
changed during the audit.

### v0.9.32 — License Inventory view, recency-annotated Copilot assessments, Copilot tab layout tweaks

The dashboard now shows the complete license estate, not only the exceptions. The former
Subscription Alerts tab is relabeled **Licenses & Subscriptions**: alerts stay on top, and a
new License Inventory table below lists every owned SKU with assigned/total/available seats,
a utilization bar, per-seat monthly price, assigned-seat annual cost, and Trial / status /
renewal chips — paid licenses first by annual cost, free and unpriced SKUs grouped below.
The tab now appears whenever inventory data exists, so the report answers "what do we
actually own" without opening the raw CSV.

Copilot Active assessments now state per-app recency instead of a flat app list — "active
in: Chat (today), Teams (3d ago), Excel (85d ago)", most recent first — using the per-app
last-activity dates the collector already fetched. An activity date that cannot be parsed
renders as a bare app name rather than a fabricated "today".

On the Copilot Adoption tab, the App Penetration & Daily Depth matrix now sits above the
90-day trend chart, and the matrix subtitle line was removed.

### v0.9.31 — Copilot Adoption tab redesigned: honest verdict, inline trend, reach+depth matrix

The Copilot Adoption tab now leads with a hero verdict band stating the honest headline —
**"active on a typical day"** — directly beside the softer "ever used" figure, so the two no
longer read as one flattering stat. The 90-day trend chart is inline on the page again (no
longer hidden behind a per-app tile click introduced in v0.9.29): it scales to the real daily
activity so the line reads clearly, with the enabled-seat count shown as an "owned vs. used"
callout instead of a chart line, and weekend day-columns shaded so the weekday/weekend
sawtooth reads as explained rather than random noise. The App Penetration bars are unchanged
in place — all 8 apps, same styling — now paired with a daily-depth column and a signal-gated
sparkline, resolving the previous tab's contradiction between the penetration bars (breadth)
and the separate per-app tile grid (depth): a long reach bar next to a small depth number is
now the finding itself ("tried once, not sticky"), not a confusing mismatch. The full 90-day
history and per-app deep-dive remain one click away via the retained modal. Also fixes a
pre-existing bug where the App Penetration bar color was hardcoded instead of theme-aware, so
it now adapts correctly in light mode.

### v0.9.30 — Light/dark theme toggle for the HTML reports

Both interactive HTML deliverables (the optimization heatmap and the remediation plan) now
carry a light/dark theme toggle in the header. On first open the report follows the viewer's
operating-system colour preference; toggling flips the whole page instantly and the choice is
remembered per browser via localStorage, with a pre-paint step that avoids a flash of the
wrong theme. Every surface (cards, tables, tiles, chart gridlines and sparklines, and the
header with its logo) is driven through CSS variables so both themes stay legible, and dark
mode is unchanged from before.

The Copilot Adoption trend tiles were also restyled to reuse the Overview tab's KPI and
dashboard-tile styling for a consistent look across the report, with taller gradient-filled
sparklines.

### v0.9.29 — Copilot trend tiles open a full graph modal per app

The Copilot Adoption tab's trend section no longer renders one large tenant-wide chart inline.
The section now shows the KPI strip plus a grid of clickable tiles — a leading **All Copilot
apps** tile for the tenant-wide series, followed by one tile per Copilot surface — and
clicking any tile opens the full trend graph for that series in a modal (bold 7-day rolling
average, faint daily line, date axis, hover tooltip with exact per-day values).

A deliberate scaling choice makes the per-app graphs readable: the tenant-wide graph keeps
the enabled-seats ceiling as a dashed reference line, while a per-app graph scales to its own
series — an app averaging half a user per day would otherwise render as a flat line squashed
under a 55-seat ceiling — and states the enabled seat count as text instead.

### v0.9.28 — Copilot adoption trend chart tells the full adoption story

The trend chart on the heatmap's Copilot Adoption tab previously showed only two raw lines —
daily active users (a sawtooth dominated by the weekday/weekend cycle) and enabled seats —
with a headline that quoted a single arbitrary day (on one tenant that day was a Sunday,
reading as 4% adoption when the weekday average was 27%). The chart now presents:

- **A KPI strip** with windowed figures instead of one day's value: enabled seats with growth
  since the start of the trend history, average daily active users in the most recent window
  versus the first window of the same length (up to 30 days each, shorter on tenants with less
  trend history — the cards label the real window), the peak day, and the weekday-versus-weekend
  average that explains the sawtooth.
- **A smoothed main chart**: a bold 7-day rolling average as the readable adoption signal,
  with the raw daily line kept faintly behind it, the enabled-seats ceiling, date labels on
  the horizontal axis, and a hover tooltip showing the exact values for any day.
- **A per-app adoption grid**: one card per Copilot surface (Copilot Chat, Teams, Outlook,
  Word, Excel, PowerPoint, Loop, OneNote), sorted by recent usage, each with its average
  daily active users over the recent window, its peak, its trend direction, and a sparkline
  on a shared scale — so an app with near-zero adoption visibly reads as near-zero next to
  the apps that carry usage.

The per-app series are embedded only when the trend CSV actually carries per-app columns; a
report produced by an older collector hides the per-app grid rather than presenting
unmeasured data as confirmed zeros.

### v0.9.27 — Copilot adoption trend collection fixed (Graph rejects JSON for this report)

The Copilot Adoption tab's trend chart never appeared: the tenant-level
trend report request failed with a 400 Bad Request on every run since the feature shipped. A
live diagnostic against the Graph endpoint found the cause — the v1.0 Copilot report endpoints serve
this report as CSV only, rejecting our `$format=application/json` request with "JSON format
is not supported" (Microsoft's own documentation example shows the JSON form, but the service
does not honor it yet). The trend download now uses the same download-and-detect pattern as
the per-user Copilot report that always worked: it requests the report without a format
parameter, accepts the CSV the service actually returns, and still recognizes a JSON body
automatically should Microsoft enable it later. Verified live: the same tenant that failed on
every prior run now returns the full 90-day adoption history. Additionally, any future Graph
rejection of this report is now self-diagnosing — the audit log records the service's actual
error explanation instead of only a bare status code, which is what left this failure
unexplained across two runs.

### v0.9.26 — Findings no longer vanish from customer deliverables when another finding outranks them

Each user's row carries one *primary* assessment category (the highest-priority finding) plus
the full list of finding tags. Several customer-facing surfaces counted only by primary
category, so a finding on a user who also had a higher-priority finding silently disappeared
from that surface: in a generated dashboard, the Guest tile read 0 while 2 licensed
guests existed, a 40-user Business Standard downgrade class had no tile at all, the Excel
assessment's Compliance Gap tab listed 36 of 46 affected users, and the executive summary's
Business Premium Inversion row read 0 of 23. Four surfaces now count *users* from the
structured tag data (the same source the per-user tag bubbles already use), while every euro
figure and the Tier 1/Tier 2 subtotals deliberately stay primary-based so savings are still
booked exactly once and the reconciliation identity (Tier 1 + Tier 2 + Other + Pool = total
potential) is unchanged — verified to the cent against a reference run. In detail: the
executive summary's user counts switch to tag-based counting and gain a previously missing
Teams Phone / Calling Plan row; the HTML dashboard's tiles add tag-based membership (replacing
a dead text-matching fallback), repair several stale tile-to-category mappings, and generate
tiles for finding classes that never win the primary slot; the Excel assessment's category
tabs admit rows by tag as well as by primary category (and no longer drop Shared Mailbox
Candidate rows the source workbook included); and the text/Word summary's "Shared mailboxes"
inventory line now states how many are licensed, so the inventory count and the finding count
visibly reconcile across documents.

### v0.9.25 — Business-family downgrade suggestions now respect the 300-seat cap everywhere they appear

The v0.9.24 fix below taught the audit to correctly detect Enterprise/Business/Mixed tenants and
to keep three specific license-arbitrage suggestions off tenants too large for Microsoft's
300-seat Business cap. Three other assessments that also suggest a Business-family license
(Frontline Rescue, Frontline Add-On Bloat, and Standalone Desktop App Waste) were checking only
whether the tenant held *any* Business-family license at all, not whether the tenant had spare
capacity under the cap — so a tenant with thousands of Enterprise seats and only a handful of
Business seats could still receive a Business Basic or Business Premium suggestion for every
qualifying user, a suggestion that could never actually be carried out at that scale. These three
assessments now check the same 300-seat cap the others already did, falling back to their
Enterprise-family alternative (Office 365 E1, or no suggested downgrade target) once the cap is
reached. Two independent adversarial reviews were run against this fix — the first caught that the
seat count feeding the new check was itself too narrow (undercounting exactly the license types
these three assessments look at), which has since been corrected and independently re-verified.

### v0.9.24 — Four savings-figure double-counting and classification fixes

- **Tenant type detection modernized** — the audit classifies each tenant as Enterprise,
  Business, or Mixed to pick the right downgrade targets and to gate cross-family
  license-arbitrage suggestions behind Microsoft's 300-seat Business cap. That detection
  missed the newer Microsoft 365 E3/E5 partnumbers and every EEA "no Teams" variant: a
  fully Teams-unbundled European tenant was misclassified, and a tenant with hundreds of
  E3 seats under a newer partnumber counted as having almost none — leaving arbitrage
  suggestions open on tenants far too large to ever fit under the Business seat cap. The
  detection now recognizes the full current partnumber families.
- **License Arbitrage no longer double-counts with Duplicate License Detection** — when a
  license was already flagged as redundant (fully covered by a bigger suite the user also
  holds), the arbitrage check could book a second savings figure on that same license
  with contradictory advice (remove it vs. downgrade it). Each arbitrage path now stands
  down when the license it targets is already claimed as a duplicate.
- **Defender stack consolidation no longer counts already-redundant add-ons** — since
  Microsoft's 2026 packaging update added Defender for Office 365 Plan 1 into E3, a
  standalone MDO P1 next to E3 is routinely flagged as duplicate coverage; the Defender
  consolidation assessment was still counting that same add-on's cost into its
  "consolidate your stack" savings, booking the same money twice.
- **Modern E5 partnumber joins the Teams Unbundling check** — one spelling of the E5
  partnumber was missing from the Teams Unbundling assessment while two related
  assessments (Audio Conferencing shelfware and email-only downgrade) both recognized
  it. For that partnumber only, an email-only user could receive both of those
  assessments at once, with overlapping savings and mutually exclusive swap targets.
  The Teams Unbundling check now covers it (including the Teams Phone verify-first
  caveat), and the email-only downgrade stands down when the Audio Conferencing
  assessment already booked real savings on the same license.

### v0.9.23 — "Never Signed In" no longer books full license cost on a hedged finding

Found while re-reviewing a single generated user assessment a second time, after an
initial wording concern (see v0.9.22 below) turned out to already be fixed — a closer look at the
underlying figures surfaced a separate, more significant issue.

- **Never Signed In (030)** — when an account has no interactive sign-in on record but shows real
  activity (for example, the account is sending or receiving email through a service account,
  delegate, or app-only connection), the assessment correctly and deliberately does NOT claim the
  license as reclaimable — the text explicitly says the account may have legitimate non-interactive
  access and needs review, not removal. However, this finding was still being counted internally as
  a full license-removal candidate, which silently overrode its own "no savings, review first" figure
  with the account's entire annual license cost. In the reviewed output, 4 accounts were
  affected, inflating the report's headline recoverable-savings figure by EUR 770.40 for money the
  assessment's own text said was NOT confirmed reclaimable. The account is now categorized correctly
  so its stated EUR 0 figure is the one that reaches the report — no change to any other "Never Signed
  In" finding, including the genuine full-cost removal candidates (service-account pattern accounts,
  and accounts with a genuinely complete no-activity history).

### v0.9.22 — Two bugs found during an assessment-quality review of generated deliverables

Found by reviewing generated deliverables end-to-end rather than synthetic test fixtures — the
same assessment-quality review method that has repeatedly caught real bugs throughout this
project's history.

- **Compliance posture collection (`ComplianceCollection.psm1`)** — the module's DLP policy,
  sensitivity label, and retention policy checks each run independently against Microsoft Purview.
  One of them can fail (for example, a permissions gap for the connecting account) while the
  others succeed — but the overall "did we connect" flag stayed true regardless, so a single
  failed check was silently read as "confirmed zero" instead of "we don't know." A tenant with
  genuinely zero DLP policies and zero sensitivity labels, but whose retention-policy check failed,
  would have received a false "no compliance features configured" assessment. Each of the three
  checks now tracks its own success independently, and the two compliance-related assessments that
  read this data name specifically which check(s) couldn't be completed rather than asserting a
  blanket zero — and, critically, a genuinely confirmed positive reading (real DLP/labels found) is
  never overridden into "unmeasured" just because an unrelated check happened to fail alongside it.
- **Duplicate License Detection (070)** — when a redundant license is covered by more than one held
  suite, the assessment now attributes it to the largest/most comprehensive suite held, rather than
  whichever suite happened to be listed first by Microsoft's API. Previously, a redundant Entra ID
  P1 license could be described as "included in Enterprise Mobility + Security E3" when that same
  EMS suite was itself flagged for removal in the same assessment — accurate, but not reassuring
  that the license would remain covered once EMS was removed (it was, via the bigger Microsoft 365
  E3 suite, just never stated). No change to the savings figure — this only affects which suite gets
  named in the assessment text.

Both fixes went through this project's adversarial self-review process before merging, which caught
and fixed a real regression in the first draft: the compliance-posture fix initially could override
a genuinely confirmed "Purview is deployed" reading into a false "not measured" claim whenever an
unrelated check failed — fixed so a confirmed positive finding is never suppressed by an unrelated
failure.

### v0.9.21 — MDO policy scope and Office-deactivation warnings corrected for two narrow account types

Two small follow-ups tracked as GitHub issues after the assessment-quality-review engagement closed
(RC7, v0.9.20) — both surfaced by CodeRabbit during that batch's review but deliberately scoped out
as different-root-cause territory at the time.

- **Device Account (028)** — a device-only kiosk account (no Exchange/Office/Teams entitlement) was
  credited with "MDO policy coverage" from the tenant-wide domain-scope fallback signal, even though
  MDO's actual protections (mail-delivery scanning, Safe Links in a signed-in Office/Teams client)
  have nothing to act on for an account with no mailbox. The license-up alternative could suggest
  buying MDO P1 to close a gap that doesn't exist for this population. Now gated on the account
  actually having a mailbox (mirrors the same gate `010-DisabledAccount.ps1` already uses).
- **Frontline Right-Sizing (080)** — the F3/F1 downgrade warning asserted unconditionally that
  desktop Office would be deactivated on all the user's devices, without checking whether the account
  separately holds a standalone Apps SKU (Microsoft 365 Apps for Enterprise/Business, or the SMB
  bundle) that would keep Office working regardless of the suite downgrade. Now names the co-held
  entitlement and asks for verification instead of asserting a false loss of access.

Both fixes are narrowly scoped (2 files) with no savings/tier impact. Adversarial self-review before
the PR caught and fixed two wording issues in the 080 fix (a fact restated twice in the same sentence,
and an inconsistent "and"/"but" between two sibling branches) and added a missing regression-guard
test for the no-co-held-SKU case.

### v0.9.20 — Pricing, naming, and false-claim corrections across 20 scenarios (assessment-quality RC7 batch — final batch)

Seventh and final fix batch from the assessment-quality review, closing out the full engagement
(183 confirmed findings across all 66 scenarios, reviewed for relevance, license-logic correctness,
and metric truthfulness). Unlike prior batches, this one had no single root cause — 26 independent
pricing, SKU-naming, and false-claim defects across 20 scenario files, plus a companion fix to the
remediation dashboard's action catalog.

- **Shared Mailbox (020) and its disabled-account twin (010)** — the over-50GB option list offered a
  Business Basic/Standard/Premium suite as a way to raise a shared mailbox past 50GB; Microsoft ties
  that bump to Exchange Online Plan 2 (or an E3/E5 suite) only — a shared mailbox on a Business suite
  stays capped at 50GB regardless. Also, the archive-retention option quoted only the Archiving
  add-on's price as if it were the total cost of "Plan 1 + Archiving," making it read as far cheaper
  than Plan 2 than it actually is; now shows the combined figure.
- **Non-Human Add-On (026)** — Power BI Pro/Premium Per User on a shared mailbox or room account is
  now assessed separately from Copilot/Visio/Project: those three genuinely can't run without an
  interactive session, but Power BI licenses on a service-style account are a documented pattern
  (scheduled dataset refresh, embedded reporting) — now a lower-confidence, separately-labeled finding
  instead of the same full-confidence claim as the others.
- **Device Account (028)** — the license-up alternative named both Entra ID P1 and MDO P1 regardless
  of which policy type the account was actually in scope for; now names only the relevant one(s).
- **Never Signed In (030)** — dropped a claim that a blank sign-in record "may have expired from Entra
  logs" (Entra doesn't age out this record) in favor of the real explanations — non-interactive
  access or receive-only mail flow — and fixed a rendering bug where the evidence sentence could show
  an empty pair of parentheses instead of naming what was actually observed.
- **Admin Review (060)** — a SKU-name typo meant one real security add-on was never recognized as
  admin-safe; also added several identity/security-only licenses that were incorrectly counted as
  "productivity" licenses worth questioning on an admin account.
- **Frontline Pipeline (080)** — three wording fixes: reducing a user's device count does not open a
  path to the F-series (it has zero desktop Office rights regardless of device count); an oversized
  mailbox — not just its archive — is what actually blocks a Kiosk downgrade; and F-series Windows
  rights are a full license for a dedicated device, not "VDI shared-device only."
- **Shelfware (095)** — the Visio downgrade's "keeps the web app, loses only the desktop client"
  framing was copied onto Project, where it's false — Project's cheaper web tier also drops Project
  Online access and Roadmap editing (and, on the Premium tier, portfolio/resource-capacity planning).
- **Teams Phone (105)** — a Teams Phone SKU that already bundles its own calling plan was told it had
  "no calling plan detected."
- **Compliance Gaps (110)** — the unlicensed-account text claimed policies "can't be enforced" on a
  license-less account, which is backwards (Conditional Access and Defender both still apply); reworded
  to the real, contractual reason and restored the advisory tone used everywhere else in this scenario.
- **Legacy Service Account (130)** — dropped a "legacy protocols don't support MFA" claim that's been
  inaccurate since Exchange Online retired Basic Authentication; also closed the same pre-existing-gap
  compliance-note issue found in Exchange Kiosk below.
- **Security Gap (140)** — the endpoint-security upsell option didn't cover the email half of the
  stated gap; now names a standalone email-security add-on alongside it.
- **Unlicensed Data (155)** — an OneDrive-only orphaned-data finding quoted mailbox-deletion rules and
  offered a Shared Mailbox conversion that does nothing for OneDrive; now tailored per data type. Also
  corrected a claim that a held mailbox becomes un-searchable once delicensed — Microsoft's guidance is
  the opposite when the hold predates the license removal.
- **Room/Equipment (160)** — a fallback finding contradicted this scenario's own correct guidance
  elsewhere in the same file, telling customers a booking-only room "typically needs a Teams Rooms
  license" instead of no license at all; now consistent and names the actual license held.
- **Storage Warnings (170)** — stopped recommending "Add Exchange Online Archiving" to accounts that
  already have it bundled in their suite or already have an archive provisioned.
- **Power BI Review (175)** — a hedge suggesting Pro + Premium Per User might be an intentional add-on
  billing arrangement doesn't apply to the population this finding covers (they hold the full PPU
  license, not the distinct add-on SKU); reworded, with the same fix applied to the remediation
  dashboard's action catalog so the two no longer disagree.
- **Arbitrage (190)** — an E3-to-Business-Premium suggestion claimed "the same apps," contradicting
  this scenario's own Apps-for-Business caveat elsewhere in the same file; now names the real
  trade-offs (Shared Computer Activation, SharePoint tier, Intune components).
- **Exchange Kiosk (205)** — a compliance note attributed a pre-existing licensing gap to the
  downgrade itself, and didn't check whether another held license already covered it.
- **Intune Shelfware (225)** — a finding for accounts with enrolled devices claimed device management
  "is unutilized," which a currently-enrolled device contradicts by definition; reworded to what's
  actually unused (M365 app usage, not device management).
- **Intune Enrollment Gap (227)** — a suggestion that a spare pooled device license might already cover
  the gap didn't note that pooled licenses only work for devices with no assigned user.
- **Purview Underutilized (285)** — Defender for Office 365 coverage was counted as an E5-exclusive
  capability that downgrading to E3 would remove; Defender for Office 365 P1 now ships inside E3, so
  that's no longer accurate — reworded to context rather than a downgrade blocker. Two other sentences
  read as asserting the E5 premium was justified when the finding's point was the opposite; reworded
  to state plainly what would justify it and that it isn't currently in place.

+58 tests net (1,412 → 1,470); no pricing changes. This closes the assessment-quality-review-2026-07
engagement — all 183 confirmed findings across all 66 scenarios have now been addressed.

### v0.9.19 — Unmeasured data no longer reads as a confirmed zero (assessment-quality RC2 batch)

Sixth fix batch from the assessment-quality review, and the largest so far (12 findings, one
critical). Every finding shared one root cause: a recommendation branch treated "we checked and
it's genuinely zero" identically to "we never checked" — a failed or skipped data collection
silently defaulted to the same value a real, verified negative would produce, and the
recommendation then asserted that default as measured fact.

- **Business Premium Security Review (260, critical)** — the Purview add-on "not deployed" finding
  fired identically whether Purview configuration was genuinely checked and found empty, or never
  checked at all (compliance data collection skipped or failed) — asserting a specific "0 DLP
  policies, 0 sensitivity labels, 0 retention policies" count that was never actually queried, and
  booking full savings on it. Now distinguishes the two: a genuinely empty configuration keeps its
  existing figure; a never-measured run demotes to Review with a verify-before-acting caveat.
- **Trial-license reporting (was: Cloud Licensing Health, 116)** — retired outright rather than
  fixed. Microsoft Graph does not attribute individual license seats to specific subscriptions, so
  a per-user "your license is a trial" claim was unverifiable whenever a license type had both
  trial and paid seats active at once — every paid-seat holder could be told they were on a trial.
  The correct signal already exists at the subscription level (the SKU Inventory sheet's Trial
  column, and the heatmap's subscription-alert tiles), so the redundant, unfixable per-user version
  — including its raw CSV column — was removed rather than reworked.
- **Exchange right-sizing (120), Arbitrage (190), E3-to-E1 Downgrade (255), Legacy Service Account
  (130), No Activity (050)** — five downgrade/removal recommendations read litigation-hold and
  archive state from a source that goes silently blank whenever Exchange Online wasn't connected
  for the run, reading as "confirmed no hold" instead of "never checked." All five now demote to
  Review (with savings held back as a conditional figure in the text, not booked as confirmed) when
  that check couldn't run; 255 separately gained a hedge for an unmeasured mailbox size.
- **Exchange Kiosk Candidate (205), Usage Observation (280)** — both asserted a confirmed "no
  desktop/app usage" from a report that isn't guaranteed to have downloaded; now hedge instead of
  asserting when that specific report failed.
- **Entra P2 Downgrade (200)** — "not an admin, no elevated access, not in a risk-based policy"
  was asserted as fact even when the underlying checks failed to run; now names which check(s)
  couldn't be verified and demotes to Review, but keeps the savings figure (a failed check here is
  a one-run hiccup re-verified every audit, not a structurally unmeasurable premise).
- **Shelfware (095)** — two add-ons (a web-only Visio plan, Project Online Essentials) were held to
  a higher confidence than this same finding already applies to Power BI, despite having the
  identical blind spot (their usage isn't visible to any report this tool collects).
- **Copilot Adoption (100)** — the "at-risk spend, candidate for training" finding asserted zero
  Copilot usage even when the usage report failed to download; now hedges in that case, matching
  the adjacent reclaim finding's own existing safeguard.
- **Teams Phone Review (105)** — the calling-plan shelfware finding's fallback basis (used only
  when the authoritative call log wasn't available) booked full cost from a Teams VoIP/video metric
  that cannot establish PSTN calling was actually unused; now demoted to Review on that basis only.
- **Windows License Review (215)** — three of four matched license types are designed specifically
  for Windows access from a non-Windows device, so "zero Windows sign-ins" is the expected,
  correct-use pattern for them, not evidence of waste — they now demote to Review naming the
  on-premises virtual-desktop deployments this tool cannot see.
- **Seeded Visio Overlap (220)** — the "low SharePoint activity" evidence used to justify removing
  a standalone Visio plan can't see Visio usage saved to OneDrive instead; now demoted to Review
  with the gap named explicitly.

+52 tests net (1,355 → 1,407; the trial-license retirement above removed 7 scenario-specific tests
along with the finding, more than offset by new coverage elsewhere in the batch); no pricing changes.

### v0.9.18 — Litigation-hold and archive/size guards on removal and downgrade advice (assessment-quality RC3 batch)

Fifth fix batch from the assessment-quality review. Six findings (one critical) shared one root
cause: a recommendation to remove or downgrade a license carried no check for Litigation/In-Place
Hold — or, for two Exchange downgrade targets, no check that the target plan could actually cover
the mailbox's archive or size — even though the entitlement being removed sometimes IS what
authorizes the hold on that mailbox:

- **Archive Waste (210, critical)** — the "add-on assigned but unprovisioned" branch read as pure
  shelfware, but on a Plan 1-tier mailbox the Exchange Online Archiving add-on is the entitlement
  that authorizes Litigation/In-Place Hold, and "assigned but no archive provisioned" is exactly
  the signature of an add-on bought for hold rights, not storage. A confirmed hold now zeroes the
  savings and demotes to Review with hold-aware text; the non-hold path keeps its existing figure
  but gains a verify-first caveat, since the underlying hold flag reads false for every user on a
  `-SkipEXO` run and would otherwise leave the reader with zero signal either way.
- **Dormant (040)** — the litigation-hold guard existed only on the base Dormant finding; the
  three full-savings sub-findings that replace it (automation account, two variants; dormant
  admin) carried no hold check of their own, so a hold-bound dormant admin or service account got
  unqualified "reassign the license" advice with full confidence and zero warning. All three now
  demote to Review with the same hold warning the base finding already used.
- **No Activity (050)** — the Office 365 E1 downgrade path carried no check for hold, an active
  archive, or a mailbox already over E1's own quota, all three of which E1 cannot cover; it now
  blocks the downgrade and names every blocker. The Cold Storage escalation's "convert to
  Shared/Inactive and remove the license" advice is now hold-aware itself instead of relying on a
  co-fired sibling finding to carry the hold fact — which left it either contradicting that
  sibling or, on a right-sizing path that never mentions hold at all, silently vanishing with no
  disclosure.
- **Legacy Service Account (130)** — the Exchange Plan 1 / Exchange Kiosk downgrade suggestion
  carried no mailbox-size, hold, or archive check; it now reroutes to Exchange Plan 2 when a
  genuine blocker (hold, an auto-expanding archive, or an oversized mailbox) rules out Plan 1 —
  mirroring 120-ExoRightSizing's own established distinction that only an auto-expanding archive
  disqualifies Plan 1, not a bounded one — and the Exchange Kiosk mention drops whenever Kiosk
  itself can't be confirmed to fit.
- **Arbitrage (190) and E3-to-E1 Downgrade (255)** — both recommend the same Office 365/Microsoft
  365 E1 downgrade target and both already guarded against an active archive, but neither checked
  for litigation hold, which base E1 cannot support without also adding the Exchange Online
  Archiving add-on. Fixed together as a matched pair.

+22 tests (1,332 → 1,354); no pricing changes.

### v0.9.17 — Metric semantics corrected in recommendation text (assessment-quality RC6 batch)

Fourth fix batch from the assessment-quality review. 21 findings (one critical), most of them
metric-semantics defects — a recommendation's text cited a metric that didn't actually measure
the claim being made: a report-period window overstated as the real evidence window, or an
activity count from the wrong data source standing in for the one that matters. A few are the
closely related license-logic version of the same root cause: an entitlement flag (true for
nearly every holder of a SKU) presented as confirmed usage, or a co-held SKU's real entitlement
silently overriding the assumed one:

- **Power BI Review (175, critical)** — Path 4's "if the tenant also has Fabric F64+ capacity"
  clause had asserted Fabric capacity was detected; Fabric is an Azure resource never visible in
  M365 license data, so no code path here could legitimately claim to have found it. Reworded to
  state only what was verified (a genuine Power BI Premium capacity SKU), with Fabric named as a
  possible additional signal the reader should check elsewhere, not a confirmed fact.
- **PSTN evidence (090, 180, 285)** — a new shared `Test-HasPstnEvidence` helper (the
  authority-with-fallback pattern already correct in 250-AudioConfShelfware) now backs every
  scenario that reasons about telephony: `ctx.TeamsCalls` is a VoIP/video count available on any
  Teams license and was three separate times read as confirmed PSTN calling evidence. Teams
  Unbundling (090) now suppresses on confirmed real PSTN usage on Teams-Phone-bearing suites and
  adds a verify-telephony caveat when the real call log isn't available; E5 Voice Shelfware (180)
  gates on the same authoritative evidence and demotes to Review with a verify note when it isn't
  available, instead of booking Medium-confidence savings off an orthogonal VoIP counter; Purview
  Underutilized (285) relabels a VoIP-only proxy count instead of calling it "Teams Phone".
- **Purview Underutilized (285)** — the E5-workload-usage list mixed genuine per-user usage
  (PSTN calling, PIM roles, Risk-CA, MDO coverage) with pure license entitlement flags (Defender
  for Endpoint P2 / Cloud Apps / Identity) that are true for nearly
  every E5 holder regardless of behavior. The suppression gate this list drove had become a
  near-tautology — "your E5 is justified because you hold E5" — making the DLP-exclusion finding
  structurally unreachable for most E5 users. Usage and entitlement are now tracked separately;
  entitlements are still surfaced in the text, but only as a caveat, never as suppression grounds.
- **PSTN call window (106, 250)** — the real, capped call-log window (`PstnWindowDays`, now
  threaded from `PstnCollection.psm1` through the tenant context) replaces two independent, and
  occasionally wrong, local re-derivations of the same figure from the raw report-period token.
- **Wording and evidence-window fixes (012/014/019/040/052/053/055/060/066/080/088/089)** —
  storage-warning and workload-usage text across NonHumanPremium, DeviceAccount, Dormant,
  BusinessDowngrade, CloudPcUtilization, StorageWarnings, Arbitrage, OneDriveKioskWaste,
  StandaloneExoShelfware and StandaloneAppsReview now cite the metric that was actually measured
  instead of one that reads similarly but isn't (e.g. "no desktop app usage" no longer silently
  covers the Teams desktop client, which is a separate signal; "no email activity" now also checks
  the read count, not only sends/receives; an EffectiveSkuSet co-hold with a real SharePoint Plan
  1/2 entitlement no longer reads as a 2 GB OneDrive Kiosk risk).

+59 tests (1,273 → 1,332). New `Test-PbiPremiumCapacitySku` and `Test-HasPstnEvidence` helpers in
`Helpers.psm1`; no pricing changes.

### v0.9.16 — Savings column matches the recommendation text (assessment-quality RC1 batch)

Third fix batch from the assessment-quality review. Seven findings (one critical) shared one
defect: the Estimated Savings column booked the full license cost while the recommendation's own
text promised a smaller netted figure, a "verify first" hedge, or no figure at all. No engine
change was needed — each fix corrects the scenario that produced the mismatch:

- **Guest review (125, critical)** — a guest whose policy dependencies can be covered by a
  cheaper replacement stack now books exactly the delta its text advertises (not the guest's
  full license cost), and a replacement stack with a missing price row demotes to Review instead
  of overstating the delta. An active guest is no longer flagged as a High-confidence removal
  without naming the held license and the workloads in use.
- **Disabled accounts (010)** — the "replace with a standalone Defender for Office 365 P1"
  option books the netted figure it describes, and the F-series litigation-hold finding (no
  reclaim path exists on the current SKU) is demoted to Review with the figure relabelled as
  conditional savings.
- **Forwarding mailbox (135)** — a low-email forward on a user with real Teams/OneDrive/
  SharePoint activity no longer books the user's entire license stack as reclaimable on an
  email-only signal; the internal-forward wording no longer promises the inapplicable Mail
  Contact conversion.
- **Cloud PC (150)** — a Cloud PC with real but low usage books the conservative same-family
  downsize delta (new family floor-price helper, ladders never crossed) instead of the full
  license; the full-reclaim figure stays visible in the text.
- **Windows license waste (215)** — the "verify the Cloud PC/AVD dependency first" hedges book
  no savings; the conditional reclaim figure moves into the text.
- **F3 to F1 (265)** — the SharePoint-activity hedge books no savings and now explains the
  blocking evidence instead of listing it as benign context.

+30 tests (1,243 → 1,273). No pricing changes; the tenant-wide savings headline is expected to
DROP on the next audit run on tenants with these profiles — that is the correction, not a
regression.

### v0.9.15 — Family/variant-correct consolidation targets (assessment-quality RC4 batch)

Second fix batch from the assessment-quality review. Six recommendations compared the held
suite to the wrong target for its family or Teams/no-Teams variant, or counted capabilities the
target does not carry:

- **Suite Inversion (085)** — the E5 comparison was hardcoded to Microsoft 365 E5 for every E3
  base, so an Office 365 E3 holder was told "E5 is not cheaper" when Office 365 E5 (which bundles
  their add-ons) actually is. Now family/variant-aware, counts only the add-ons the target really
  bundles, and no-Teams holders are handled without ever pointing them at a with-Teams suite.
- **Business Premium inversion (195)** — the Defender Suite for Business and Purview Suite for
  Business were counted as absorbed by Business Premium, which bundles neither; savings that
  double-counted those E5-grade suites are removed and the remaining separate cost is named.
- **Frontline rescue (080), Office 365 E3→E1 arbitrage (185), Business Standard downgrade (145)**
  — no-Teams and Office-365-family holders are now compared to the correct same-family/variant
  target (with a Review price-guard where that target has no published price), rather than a
  with-Teams or wrong-family SKU.
- **Teams Phone (105)** — Room and Equipment accounts are no longer told to move to a Teams
  Shared Devices license (unsupported on Teams Rooms hardware); the review now points at Teams
  Rooms Basic/Pro.

+15 tests (1,228 → 1,243). Adds a `BusinessStandardNoTeamsSkus` reference list. No pricing changes.

### v0.9.14 — Entitlement-aware removal guards (assessment-quality RC5 batch)

First fix batch from the assessment-quality review. Six recommendations that advised removing
or downgrading a license without accounting for the Defender for Office 365 (MDO P1) or
Microsoft Entra ID P1 coverage the change would strip now net the replacement add-on out of the
savings figure (or surface the coverage loss), so the reported reclaim is honest:

- **Shared mailbox (020)** — a shared mailbox that is in Defender for Office 365 scope **and**
  already carries the entitlement (via an E3/E5 suite) is now right-sized to a standalone MDO P1
  add-on (both options shown) instead of being booked as a full-cost "safe to remove". This was
  the batch's CRITICAL finding.
- **Frontline → F3 (080), Office 365 E3 → E1 (190 and 255), Business Premium → Business
  Standard (260)** — each now nets the MDO P1 (and, where applicable, Entra ID P1) cost the
  downgrade would strip, and names the coverage in the assessment.
- **Intune/EMS shelfware (225)** — an EMS / EMS E5 suite holder with no enrolled devices is no
  longer told to "remove the standalone license"; the text now explains the suite bundles
  identity and information-protection workloads beyond Intune, and demotes to a Review.

A shared `Get-ComplianceNettingAddon` helper is now the single source of truth for the MDO-P1
and Entra-ID-P1 netting legs, so the price and wording can no longer drift per scenario. +20
tests (1,228 total). No pricing or SKU-data changes.

### v0.9.13 — Assessment-quality review: root-cause batch tagging (docs only)

Phase 1 of the assessment-quality remediation: the 94 CRITICAL+HIGH findings in
[ASSESSMENT-QUALITY-REVIEW-2026-07.md](ASSESSMENT-QUALITY-REVIEW-2026-07.md) are now grouped
into seven root-cause classes (plus a singleton bucket) so fixes can land as coherent
batched releases, CRITICAL-bearing classes first. Each finding carries a batch tag
(`Batch: RCx` or `Batch: SINGLETON`) and the file opens with a batch-summary table. Classification was done by three independent
classifiers plus one adversarial reconciler adjudicating every disputed call against source;
all seven CRITICAL assignments match the pre-publication hand-verification. No code changes
in this version.

### v0.9.12 — Assessment-quality review report (docs only)

A full-catalog review of all 66 scenarios' customer-facing assessment content on three
dimensions — relevance, license logic, and metric truthfulness — grounded in real rendered
texts and per-tag firing counts from a 3,296-user reference-tenant run, with every
CRITICAL/HIGH/MEDIUM finding adversarially verified and all CRITICALs hand-verified
against source. Results tracked in [ASSESSMENT-QUALITY-REVIEW-2026-07.md](ASSESSMENT-QUALITY-REVIEW-2026-07.md):
**183 confirmed findings (7 CRITICAL / 87 HIGH / 85 MEDIUM / 4 LOW)** plus 89 unverified
LOW-severity observations and 24 refuted claims listed for transparency. Fix status is
tracked per finding via checkboxes in that file; remediation lands in subsequent
root-cause-batched releases. No code changes in this version.

### v0.9.11 — "Never Signed In" evidence sentence no longer reads as its own contradiction

The post-April-2020 confidence qualifier read *"Entra has recorded sign-in activity for this
account's entire lifetime, so the absence of any recorded sign-in is a definitive signal"* —
which parses as "there IS sign-in activity on record", directly contradicting the Never
Signed In finding it qualifies. The intended point was about the tracking **window**: the
account was created after Entra began recording sign-ins (April 2020), so a blank
last-sign-in is trustworthy. Reworded to *"created after Entra began tracking sign-ins
(April 2020), so its sign-in history is complete: this account has genuinely never signed
in."* Logic, confidence tiers, and the pre-2020/unknown-date branches are unchanged.

### v0.9.10 — Identity-only license holders no longer get a meaningless "No Activity" finding

A generated assessment flagged a user holding **only Microsoft Entra ID P1** with *"No M365
workload activity detected … may warrant further review"*. An identity-class license grants
no mailbox, Teams, OneDrive, or Office — zero workload activity is the expected state, not
a waste signal, and the branch's implicit Office 365 E1 comparison is a productivity-license
answer to an identity-license question. Standalone identity licensing on ordinary users is
a common, legitimate pattern (hybrid users on on-prem Exchange, third-party app SSO, MFA/
Conditional Access-only coverage).

- **Fix**: the No-Activity scenario's identity-only guard (Entra P1/P2, EMS, ITP stacks) was
  gated on the user being an admin or holding PIM roles; it now applies to every user whose
  paid SKUs are all identity-class. No reclaim signal is lost — a genuinely unused identity
  license is still caught by the sign-in-based scenarios (Never Signed In / Dormant), which
  measure the only layer an identity license operates on.
- **Test coverage**: 1,205 → 1,208 Pester tests (non-admin skip, admin-skip regression pin,
  identity-SKU-alongside-productivity-suite still assessed).

### v0.9.9 — Copilot Active users get their assessment text back in the dashboards

A pure Copilot-Active user (Copilot license + measured Copilot usage, no other finding)
showed a **blank assessment pane** in the heatmap per-user view: the scenario writes real
assessment text ("license assigned, active in: Teams, Word -- monitor adoption depth for
ROI") and the CSV carries it, but the dashboard render layer deliberately skipped
COPILOT_ACTIVE segments as "informational, no card needed". Because the raw text is
non-empty, the "No assessment text available" fallback never fired either — the pane just
rendered empty, which reads as broken and hides the one sentence a consultant wants to see
on that user. The same skip existed in the remediation dashboard's shared formatRec copy,
where a packaged user who also carries the Copilot Active tag lost that segment from their
detail view.

- **Fix**: both renderers now render COPILOT_ACTIVE like any other segment — a lightweight
  informational card using the existing Copilot Active tag label and style. No pipeline,
  CSV, or counting changes; the category-level exclusions (findings KPI, Word doc tables,
  Summary XLSX assessments tab) are intentional and remain.
- **Test coverage**: 1,202 → 1,205 Pester tests (render regression locks in both dashboards).

### v0.9.8 — Copilot adoption undercount fixed (exec summary + heatmap ROI)

A generated report showed the exec summary and heatmap Copilot ROI section reporting
78% adoption when the true figure was 96% — the Copilot adoption/reclaim counts were
undercounting because they only counted each user's *primary* recommendation category,
missing anyone where a higher-priority scenario (e.g. duplicate-license detection) won that
slot on the same user.

- **Copilot Active/Watchlist/Reclaim/Total now count every holder, not just primary-category
  winners** — switched from the primary-category-only counter to the same structured tag-based
  counter the heatmap's tile system already uses, so a Copilot-active user whose primary finding
  is something else (duplicate license, admin review, etc.) is no longer invisible to the Copilot
  adoption figures.
- **Fixes an internal inconsistency** — the heatmap's Copilot ROI panel computes its holder total
  independently from license data (always correct) but sourced Active/Watchlist/Reclaim from the
  exec summary (previously undercounted), so the three counts didn't sum to the total. They now
  do automatically, since the heatmap panel reads directly from the corrected exec summary data.
- **The standalone "Copilot Reclaim Pipeline" section in the text/Word report also fixed** —
  it reused the same primary-category-only counters, so its adoption breakdown could disagree
  with the corrected exec summary figures for the same tenant. Gained its own tag-based counters,
  matching the CSV. **Deliberately NOT changed**: Tier 1's own "Copilot Reclaim" row and its
  contribution to the Tier 1/Cost-Analysis subtotals stay primary-category-based — those are
  genuine partition members of the reconciled money totals, and switching them to tag-based
  counting would double-book a user's savings when their primary finding is something else but
  they also carry a secondary Copilot tag.
- **Test coverage**: 1,195 → 1,202 Pester tests.

### v0.9.7 — Subscription alerts no longer fabricate a day count

A generated report flagged four subscription alerts all showing "999 days remaining" —
a fabricated placeholder, not a real countdown. Fixed at the source across all three
deliverables that surface subscription alerts (dashboard, executive summary text, and the
customer-facing Word report).

- **No more fabricated day counts** — Suspended and Locked Out subscriptions never carry a
  real renewal date (Microsoft doesn't report one for those states), so the tool previously
  substituted a placeholder "999" that rendered as "999d remaining" everywhere. It's now
  replaced with the honest, actionable fact instead: how many users are still assigned to
  that subscription.
- **Noise reduction** — a non-Enabled subscription with zero users assigned (nothing to act
  on) no longer appears in any deliverable at all.
- **Locked Out subscriptions now get their own badge** — previously the dashboard mislabeled
  them as "Expiring" (a status they don't actually match), alongside the fake day count.
- **Word report gap closed** — Locked Out subscriptions were being silently dropped from the
  customer-facing report entirely; they now appear correctly alongside Suspended and Warning
  alerts.
- **Trial subscriptions read identically across all three deliverables** — the CSV already
  marked a trial subscription's status with "(Trial)"; the text/Word report now does too.
- **Sort order hardened** — an unknown-date alert now always sorts ahead of a dated one,
  regardless of how far in the past that date falls (previously a rare edge case could invert
  the ordering).
- **Overdue-but-still-Enabled subscriptions worded correctly** — a subscription can show a
  renewal date already in the past while still marked active (a brief processing-lag state);
  this no longer renders as nonsensical text ("-3 days remaining") — it now reads "expired
  3 days ago", consistent with how the dashboard already handled this case.
- **Test coverage**: 1,183 → 1,195 Pester tests.

### v0.9.6 — Non-human account add-on reclaim (new scenario 026)

A new scenario that catches wasted interactive add-ons on accounts that can never use them,
with the single-claimant guards needed so it never double-books another scenario's savings.

- **New scenario — interactive add-on on a non-human account (026)**: a shared mailbox, room,
  or equipment account holding a user-interactive add-on (Copilot, Visio, Power BI Pro/Premium-
  Per-User, or Project) is flagged as a near-certain clean reclaim — a non-human account has no
  interactive sign-in and cannot launch any of these apps. Fills the gap where the non-human
  premium-suite check (025) is suite-only and the workload right-sizers (070/095/100/175/220/240)
  have no recipient-type awareness. It runs first (Priority 26) and claims the add-on, so those
  scenarios defer to it and a single add-on SKU is never double-counted.
- **Single-claimant integrity** — 026 defers to any prior removal/hold claim on the account, and
  to the premium-suite downgrade (025), whose whole-account-minus-Exchange-Plan-2 reclaim already
  absorbs the add-on cost; the room/equipment right-sizing check (160) excludes any SKU 026 has
  already claimed from its own cost sum. Together these close every path where the base licence
  and its add-on could be claimed twice on the same non-human account.
- **False-positive guard** — the Microsoft 365 E3 *Unattended* suite (an RPA-bot licence that is
  carried in the same reference map as the interactive Copilot SKUs) is explicitly excluded, so a
  legitimate unattended-automation licence is never mislabelled as a reclaimable add-on.
- **Test coverage**: 1,164 → 1,183 Pester tests.

### v0.9.5 — Money-accuracy fixes + verified quick wins

Post-audit correctness and coverage work.

- **Forwarding-mailbox savings gated on external target** — `135-ForwardingMailbox` only books the full license as recoverable when the mailbox forwards to an **external** address (a free Mail Contact can replace it). A forward to another recipient **inside the tenant** can't be converted that way, so it now surfaces for review with no savings booked — closing a headline-inflating false positive.
- **Executive-summary reconciliation** — the summary now emits an explicit "Other savings" line so **Tier 1 + Tier 2 + Other + Pool** reconciles exactly to Estimated Optimization Potential (previously a compliance-primary row carrying a secondary reclaim could sit in the headline total but neither subtotal).
- **Universal Print duplicate detection** — a standalone Universal Print licence (~€272/yr) held alongside a Microsoft 365 E3/E5/F3 or Business Premium suite (all of which bundle it) is now flagged as redundant by the duplicate-coverage check. Deliberately excludes Office 365 E3/E5, which do **not** bundle Universal Print.
- **Render drift guard** — a test now enforces that the five shared assessment-rendering helpers stay byte-identical between the heatmap and the remediation dashboard, so a one-sided edit can't silently diverge the two deliverables.
- **Test coverage**: 1,145 → 1,164 Pester tests.

### v0.9.4 — PSTN calling-plan right-sizing + July 2026 Microsoft pricing & packaging update

Two bodies of work since v0.9.3: a new PSTN calling-plan right-sizing capability, and the
application of Microsoft's December 2025 pricing and packaging changes — list-price increases
effective July 1, 2026, and a capability-packaging rollout completing August 1, 2026 — to the
tool's reference data and scenario logic, so savings figures, compliance gaps, and overlap
findings reflect the new SKU contents.

**PSTN calling-plan right-sizing**

- **New scenario — PSTN calling-plan right-size (106)**: a holder of the combined Domestic +
  International Calling Plan who placed PSTN calls but zero international calls over the window
  is assessed for a downgrade to the Domestic-only Calling Plan. Partitions cleanly with the
  existing calling-plan shelfware check (zero PSTN calls → remove; domestic-only → downgrade;
  any international → neither).
- **New collection module — `PstnCollection.psm1`**: per-user PSTN call profile from the Graph
  v1.0 `getPstnCalls` call log, keyed by UPN into domestic / international / unknown buckets. A
  403 or collection failure is non-fatal — calling-plan scenarios fall back to the Teams-activity
  heuristic and the right-size scenario is skipped.
- **Calling-plan shelfware now PSTN-aware** — the existing shelfware check keys on authoritative
  `getPstnCalls` data when available, falling back to the legacy Teams-call heuristic otherwise.
- **App registration** — `CallRecords.Read.All` (application) added to the setup script; existing
  app registrations must re-run setup and re-consent before PSTN data is collected.
- **Cross-scenario deference cleanup** — closed the tracked follow-ups from the prior review
  cycle (duplicate-name and usage-observation scenarios gained the dormant-admin/automation
  deference their peers already carried; Power BI and Visio single-claimant guards tightened).

**July 2026 Microsoft pricing & packaging update**

- **Pricing** — the announced per-SKU list-price increases applied across `M365SkuPricing.csv`
  (E3/E5, Frontline, EMS, Entra, Windows, and Apps families). These are the announced
  percentage uplifts over the prior EUR rows; replacing them with a real CSP EUR price list
  remains a tracked follow-up.
- **Packaging — Defender for Office 365 P1 into E3** — MDO P1 now ships inside Microsoft 365 /
  Office 365 E3. Duplicate detection now flags a standalone MDO add-on next to E3 as redundant,
  and the E3 MDO compliance-gap check no longer falsely fires.
- **Packaging — Intune into E3/E5/EMS** — Intune Plan 2, Remote Help, and Advanced Analytics
  now ship in M365 E3/E5 and EMS; Endpoint Privilege Management, Cloud PKI, and Enterprise App
  Management additionally ship in M365 E5. The Intune Suite overlap check was split — a
  savings-bearing finding next to E5 (only Microsoft Tunnel for MAM remains unique) and a
  savings-0 review next to E3/EMS.
- **Packaging — Business mailbox 100 GB** — Business Basic/Standard/Premium mailboxes moved from
  50 GB to 100 GB. Storage warnings, archive checks, and the E3→Business Premium downgrade gate
  now derive the mailbox ceiling from a shared `Get-MailboxQuotaGB` helper instead of a
  hardcoded 50 GB literal.
- **Defender-overlap deference** — the Defender-overlap scenario now defers to duplicate
  detection on the same SKU, closing a pre-existing double-claim.
- **Test coverage**: 968 → 1,145 Pester tests.

### v0.9.3 — New scenarios, cross-scenario dedupe fixes, and decimal-precision correctness

Two new scenarios and a wide correctness sweep across the existing catalog, driven by a
conflict-check exercise that vetted 10 proposed new scenarios against the 61 already in
production.

- **New scenario — Exchange-only downgrade (256)**: a suite user (E1/E3/E5/Business Basic/
  Standard/Premium) whose only measured activity is email gets assessed against a standalone
  Exchange Online plan. Its final review found 10 cross-scenario blocking issues before merge
  — missing deference to 5 other right-sizers, a reverse-direction collision with Business
  Premium security review (both scenarios claiming the same user's savings with contradictory
  targets), a stale suite gate that included apps-only SKUs with no Exchange entitlement at
  all, a missing single-claimant guard against the duplicate-detection scenario, an
  activity gate that admitted web/mobile-only users, and two compliance-netting bugs from
  hardcoded SKU-tier buckets — replaced with a data-driven lookup against the tenant's own
  suite-to-service-plan map.
- **New scenario — Teams standalone shelfware (091)**: standalone Microsoft Teams license
  with zero Teams activity, checked against its bundled Exchange Kiosk mailbox, Office for
  the Web, and OneDrive before recommending full reclaim vs. a lighter review.
- **New scenario — Duplicate person review (273)**: flags when a licensed account's display
  name matches another licensed account in the tenant (rehire, name change, leftover
  role-transition account) — informational only, never books savings twice.
- **Cross-scenario double-claim fixes**: 9 pre-existing bugs found while vetting the new
  scenarios against the existing catalog — two scenarios claiming overlapping Defender
  add-on savings on the same user, two more double-booking the same Teams Premium or Power
  BI Pro savings, a dead Microsoft Learn SKU literal that silently zeroed a right-sizing
  path, a capacity SKU mismatched for a per-user one, and a few missing activity guards.
  Fixed with a new exported single-claimant helper now used at multiple call sites.
- **Decimal-precision fix**: a PowerShell method-overload pitfall (`[math]::Max(0, <decimal
  expression>)` silently resolves to the integer overload, truncating currency to whole
  euros) found and fixed across the per-user savings cap and four scenario files, plus two
  existing tests that shared the identical bug in their own expected-value math.
- **Test coverage**: 887 → 968 Pester tests.

### v0.9.2 — Deep-review batch: real bugs across the full scenario catalog

An 11-agent review (code quality + Microsoft Learn scenario validation) checked every one of
the then-61 scenario files against official Microsoft licensing documentation, followed by a
remediation cycle across several PRs.

- **Dead-in-production fixes**: an archive-waste scenario was gated on a repo-internal token
  instead of the real Exchange Archive add-on partnumbers (never fired on real data); a
  Defender-overlap scenario wrongly treated Office 365 E5 as covering Endpoint P2/Identity/
  Cloud Apps protection it does not include.
- **EEA/no-Teams SKU canonicalization**: added shared lookup sets for Copilot-qualifying,
  Teams Premium, Power BI Pro-bearing, and Visio-seeded suites so region/bundle SKU variants
  are covered consistently instead of scenario-by-scenario.
- **PowerShell tail-expression quirk swept**: a bare `@()` or generic-collection `::new()` as
  the last expression of an `else` branch can silently collapse to `$null` — found and fixed
  across 6 scenario files and one collection module.
- **Report generation hardening**: the Word/docx report generator gained array-normalization
  helpers (PowerShell's `ConvertTo-Json` collapses single-element arrays, corrupting
  key/value-tuple fields if not guarded) and the remediation-proposal generator gained
  payload-shape validation instead of silently producing an empty report on malformed input.
- **Test coverage**: 526 → 887 Pester tests.

### v0.9.1 — Remediation deliverables: fixed-price model, savings-attribution correctness, client workflow

A refinement pass over the v0.9.0 remediation deliverables — sharper money, a workflow the
customer can actually drive day-to-day, and tighter copy throughout.

- **Fixed-price engagement model** — all effort-hours and payback bands removed from both the
  dashboard and the proposal docx. Pricing/effort is scoped in a separate fixed-price
  quotation, so the deliverables now report *recoverable spend and affected users only*. (The
  engine still computes effort internally; re-enabling is a render-layer change only.) Renewal
  true-down deadlines stay — those are hard dates, not estimates.
- **Savings now reconcile to the right package** — three attribution bugs fixed so every euro
  lands where the work actually happens:
  - `DORMANT_ADMIN` and `BIZ_PREMIUM_WASTE` were unmapped and their savings vanished into the
    "unplanned findings" appendix — now mapped to real packages (plus
    `INTUNE_DEVICE_STALE` / `INTUNE_DEVICE_NEVER_SYNCED`).
  - **Hygiene-action guard**: always-€0 review actions (e.g. Device Account, Stale Sign-in)
    no longer absorb a paying user's savings via the single-claimant rule. A user with a real
    savings tag is attributed there first; €0-only users still anchor to their first mapped
    tag, so the plan total continues to reconcile exactly with the assessment report.
  - `SHELFWARE` → `INACTIVE_ADDON` tag unified across the engine, summary, and tag-display
    maps — shelfware reclaim was routing to "unplanned" instead of its own tile.
- **License-removal-aware disabled-account guard** — the right-sizing scenarios that defer to
  a disabled account now use `Test-DisabledForRemoval` (DISABLED_ACCOUNT / _REVIEW /
  DISABLED_SHARED_MAILBOX / INACTIVE_HOLD) instead of a blanket "account disabled" check. A
  disabled **shared mailbox kept licensed for a Litigation Hold** still gets its add-on
  reclaims surfaced — the base license stays, so the downgrade is legitimate.
- **Client progress tracking in the dashboard** — per-user done/open checkmarks with automatic
  localStorage save (namespaced per report), an Export / Import / Reset toolbar for moving
  progress between machines, and per-package progress counts. A user appearing in more than one
  tile gets a **cross-tile bubble** in a lane-named column (Compliance / Savings) showing their
  status elsewhere, so addressing them in one place is visible in the other. Affected-user
  lists are alphabetized.
- **"How it works" orientation guide** — a first-visit walkthrough modal (matching the
  heatmap's guide), re-openable from the toolbar, explaining phases, the compliance lane,
  deadlines, and the progress workflow.
- **Readability** — multi-sentence assessments render as bullet points in *both* the heatmap
  and the remediation dashboard; user-modal licenses, steps, and prerequisites stack one per
  line; license friendly names replace raw SKU part numbers.
- **Cleaner copy** — phase headers simplified to "Phase 1/2/3"; compliance lane labelled
  "Compliance" throughout; savings tile titles tightened to concise verb-led phrasing;
  compliance package titles state the gap and the required license; dashboard and docx labels
  kept in lockstep.
- **KPI polish** — the "Remediation actions" tile counts all work packages (savings +
  compliance); the Compliance KPI number carries the peach compliance colour; headline euro
  tiles round to whole euros (matching the heatmap).
- **Security** — heatmap `To-JsonString` hardened against inline-`</script>` breakout
  (`<`/`>`/`&` escaped in serialized JSON), matching the dashboard's existing hardening.
- **Test coverage**: 505 → 527 Pester tests.

### v0.9.0 — Remediation deliverables: phased work plan, dashboard, and proposal document

The audit now converts directly into a remediation engagement. Every run additionally produces
two **standalone remediation deliverables** built from a new plan engine:

- **`RemediationEngine.psm1` + `remediation/RemediationActions.json`** — a pure transform that
  turns the audit's per-user findings into a phased work plan: Phase 1 quick wins (no user
  interaction, incl. an unassigned-seat true-down package with renewal deadlines), Phase 2
  verification-gated right-sizing (with per-user verification questions), Phase 3 structural
  projects, plus a separate compliance-investment lane. Single-claimant rule guarantees the
  plan's user savings always reconcile exactly with the assessment report; unmapped tags
  surface loudly in an "unplanned findings" appendix instead of vanishing. Effort estimates
  per package (scoping-grade) and payback bands (< 1 month / quarter / year) computed from an
  internal hourly rate in the **gitignored `LOA-Engagement.json`** — the rate and engagement
  prices are never rendered in any deliverable
- **`M365_RemediationPlan_<ts>.html`** (`M365-RemediationPlan.ps1`) — proposal dashboard:
  KPI header, three phase columns of package cards (savings, hours, payback badge, risk,
  true-down deadline chips), click-through package modals with per-user drill-down (licenses,
  costs, and the assessment text rendered in the heatmap's tag-bubble format), compliance
  lane, `?demo=1` anonymization for sales decks
- **`M365_RemediationProposal_<ts>.docx`** (`M365-RemediationDoc.ps1` + `remediation-doc.js`)
  — the printable proto-statement-of-work: executive payback summary, a page per phase with
  package tables and per-package steps/prerequisites/verification questions, compliance
  investment section, prerequisites & assumptions, methodology footnote, and an editable
  "proposed next step" closing page for the account manager
- **`modules/TagDisplay.psm1`** — tag label/colour maps extracted from the heatmap into a
  single shared source consumed by both dashboards (lockstep-tested)
- Both deliverables regenerate from any past output folder without tenant access
- **Test coverage**: 432 → 505 Pester tests

### v0.8.8 — Sprint 4: report-gate correctness, customer-visible fixes, scenario dedupe, security hygiene

- **Per-report download gate (T1)**: a failed activity-report download is now
  distinguishable from a legitimately quiet tenant. `Get-GraphReports` tracks per-report
  status; `ActivityData` requires ALL four core reports downloaded (a failed Email report
  no longer reads as tenant-wide zero email producing false Tier-1 findings); new
  `ActivationsData` token gates the activation-dependent scenarios (270/271/215/082) —
  previously a failed activations report flagged every Apps-SKU user as NEVER_ACTIVATED.
  Also fixed a latent runspace bug where a failed parallel download leaked `$null` into
  the output stream, counted as rows, and was never retried
- **Locale/UTC robustness (T2)**: remaining culture-sensitive datetime parses (Cloud PC
  sign-in age, Cloud Licensing renewal dedup, 271's grace window) moved to
  InvariantCulture/RoundtripKind against UTC now; 401 dropped from the parallel-download
  retry list (fixed token cannot refresh); `ConvertTo-DoubleField` preserves negative signs
- **Customer-visible fixes (T3)**: Recommendations XLSX column renamed to 'Estimated
  Annual Savings (EUR)' (value was always savings, not cost); heatmap tag-map audit added
  15 missing tag labels (Device Account, Intune device staleness, disabled shared mailbox,
  and more — their bubbles silently did not render); **subscription alerts split into a
  warning tier (trials/suspended/expired) and a quiet informational tier** — healthy
  monthly auto-renewing subscriptions now render as "renews <date>" planning cues instead
  of perpetual "14d remaining" alarms; `companySubscription.isTrial` now collected (also
  fixes the always-empty 'Is Trial' SkuInventory CSV column)
- **Scenario logic (T4)**: right-sizing scenarios (085/095/185/195/200/230/240) skip
  disabled accounts entirely — 010 already claims every disabled+licensed account, and the
  old suppression missed its INACTIVE_HOLD/SHARED_MAILBOX_HOLD variants (contradictory
  recs with double-claimed savings); 115 keeps LICENSE_ERROR findings alive on disabled
  accounts; Power BI Pro savings now have a single claimant (070 duplicate detection,
  175 PPU overlap, and 240 could all claim the same standalone Pro); ALL-CAPS tag
  prefixes removed from 025/030 rec text (advisory-tone convention)
- **Security hygiene (T5)**: `LOA-Connection.json` and `*.pfx` gitignored; the tenant
  report-privacy setting (`displayConcealedNames`) is restored at end of run when the
  audit lowered it (GDPR); Assessment-doc cover image validated (extension allowlist)
  before reaching node; group member-count failures no longer trigger an unbounded
  full-membership download, and unknown counts render as '?' instead of corrupting
  per-SKU totals; bearer tokens/JWTs redacted from runspace error logs
- **Test coverage**: 395 → 432 Pester tests

### v0.8.7 — Hardening sprints, security tier, and critical gate fix

- **CRITICAL — AvailableData gate fix**: the activity-data availability gate collapsed to a
  concatenated scalar string (`$()`+`$()` PowerShell pitfall), silently skipping all 29
  ActivityData-gated scenarios — a production run showed zero DORMANT/NEVER_ACTIVATED/
  STALE_SIGNIN findings with no warning. Logic extracted to a testable
  `Get-AvailableDataTokens` helper with 8 regression tests
- **PowerShell 7 enforced**: `#Requires -Version 7.0` on the orchestrator and all three
  post-processors (+ UTF-8 BOM so a standalone 5.1 launch fails fast with the clear
  #Requires message instead of an ANSI-encoding ParseException cascade)
- **Security tier**: heatmap HTML-injection escaping for PowerShell-interpolated values +
  defense-in-depth CSP meta tag; CSV formula/DDE injection neutralized across all four
  CSV export paths (`ConvertTo-CsvSafeValue` — numeric columns never corrupted)
- **Guest Conditional Access scoping**: an All-users CA policy that excludes guests is no
  longer credited to guest users; guest-targeted policies now are — fixes false
  compliance-gap and false-coverage assessments on B2B accounts
- **Executive summary counting overhaul**: counts derived from the structured `All Tags`
  column instead of prose matching — fixes multiple categories that reported 0 users
  (Web-Only Mailbox, Mailbox Storage, Forwarding, Defender Overlap) and secondary
  findings hidden by primary-category demotion
- **Crash resistance**: per-user analysis isolated (one bad user logs WARN and is skipped;
  a catastrophic guard aborts loudly if every user fails), malformed pricing-CSV cells and
  subscription dates are skipped instead of thrown, broken scenario files are skipped at load
- **Collection correctness**: never-synced vs stale Intune devices no longer double-counted;
  unscoped MDO rules correctly read as tenant-wide; ComplianceCollection empty-result
  contract completed (a skipped compliance run no longer reads as zero-Purview tenant);
  locale-robust decimal/date parsing (InvariantCulture, UTC) throughout
- **AssessmentDoc robustness**: artifact pairing by run timestamp (multi-run folders can't
  mix outputs), `docx@^9.6.1` pin, extraction regex immune to embedded JSON literals
- **Test coverage**: 350 → 395 Pester tests

### v0.8.6 — Microsoft licensing source-of-truth alignment and heatmap polish

- **Source-of-truth refactor**: 230-DefenderOverlap, 140-SecurityGap, and 080-FrontlinePipeline no longer carry their own hardcoded SKU friendly-name maps. All user-visible product names now resolve through `Resolve-SkuFriendlyName` against `M365SkuData.json`, so a Microsoft rename only needs a single JSON edit. Fixes a user-reported bug where `MDATP_XPLAT` was labelled "Defender for Endpoint Plan 1" when it is in fact Microsoft Defender for Endpoint **P2**
- **Litigation-hold guard on SHARED_MBX_CANDIDATE**: 040-Dormant's distribution-style sub-tag now checks `-not $ctx.IsLitigationHold` before recommending conversion to a free SharedMailbox. License removal on a hold-bound mailbox triggers Microsoft's 30-day grace then permanent deletion — same invariant 010 and 020 already enforce
- **E5 No-PSTN savings annotation**: 285-PurviewUnderutilized's `$_e5ToE3` lookup now includes `ENTERPRISEPREMIUM_NOPSTNCONF` → `ENTERPRISEPACK`, so users on Office 365 E5 without PSTN Conferencing see a savings figure in the rec text instead of a blank
- **Heatmap subtitle accuracy**: 22 live scenario categories that previously fell through to a generic "Auto-detected category" subtitle on the heatmap tiles now show meaningful descriptions. Audited cross-reference between every `Recommendation.Category` emitted by `scenarios/*.ps1` and the heatmap's `$_autoTileDesc` map. Affected categories include Storage Warning, OneDrive Kiosk Risk, Defender Overlap, License Arbitrage, Cloud Licensing Health, Frankenstein Suite, Stale App Activation, and 15 more
- **Assessment Guide enrichment**: 21 new `actionMap` entries added to the in-HTML Assessment Guide modal so the "Considerations" column shows full advisory text per category rather than the brief tile subtitle as a fallback
- **Test coverage**: 329 → 350 tests. New regression tests for the litigation-hold guard, the MDATP_XPLAT P2 naming, PURVIEW_DLP_EXCLUDED suppression, and ENTERPRISEPREMIUM_NOPSTNCONF mapping

### v0.8.5 — Performance, security, and assessment accuracy

- **CA/MDO pre-computation**: CA policy matching, Risk CA matching, and MDO coverage are now resolved once before the per-user loop into pre-indexed dictionaries (`$_caByUser`, `$_riskByUser`, `$_mdoByUser`), eliminating O(U×P) per-user policy iteration
- **Shared group member cache**: Consolidated three independent group-member expansion caches (`$pimGroupCache`, `$__caGroupMemberCache`, `$__mdoGroupMemberCache`) into a single `Resolve-GroupMembersWithCache` function in Helpers.psm1. A group referenced by PIM, CA, and MDO now triggers 1 Graph API call instead of 3. Includes >10K member circuit breaker with `[ALL_TENANT]` marker and `-NoCircuitBreaker` switch for PIM full expansion
- **EXO recipient cache**: `Resolve-RecipientObjectId` now caches `Get-EXORecipient` results (hits and misses), eliminating repeated cmdlet calls for the same identity across MDO rule processing
- **HashSet deduplication for CA/Risk policies**: Replaced `List[string]` + `Sort-Object -Unique` pipeline (100K pipeline invocations at scale) with `HashSet[string]` + `Sort-Object` for per-user CA and Risk policy name assembly
- **Cached datetime for dormancy calculation**: `Build-UserContext` now accepts a `$Now` parameter (computed once before the per-user loop) instead of calling `Get-Date` per user (200K DateTime allocations at 100K users)
- **Purview E5 workload enrichment**: 285-PurviewUnderutilized now checks for concrete E5 workload usage signals (Teams Phone PSTN, PIM eligible/active roles, Risk-based CA, MDO non-built-in policies, Defender P2/MCAS/Defender for Identity) before flagging underutilization — eliminates false positives for users actively consuming E5 security/compliance features
- **Stored XSS fix (heatmap)**: `M365-Heatmap.ps1` UPNs and app keys in `onclick` handlers are now JSON-serialised via `JSON.stringify()` instead of raw string interpolation; `data-tip` attributes use `escHtml()` throughout; `escHtml()` now escapes single quotes as `&#39;`
- **Arbitrage seat cap race condition fix**: `190-Arbitrage.ps1` E1→Basic and Apps→Business eligibility flags were each checking `$_bizFamilyConsumed` independently, creating a race where both could pass a 300-seat tenant check separately. A single combined counter (`$_combinedArbitrageSeats`) now aggregates Business, STDPACK, E3, and Apps seats before all three eligibility flags evaluate
- **Test coverage expanded**: 42 new Pester tests — 7 for `Resolve-GroupMembersWithCache` (cache deduplication, circuit breaker, miss paths) and 35 behavioral tests across 12 previously uncovered scenarios; 274/274 tests pass

### v0.8.4 — Assessment accuracy and licensing correctness fixes

- **ComplianceGaps unlicensed-user regression fix**: 110-ComplianceGaps gate now only skips `disabled+licensed` accounts — unlicensed users covered by CA/MDO policies correctly regain compliance-cost findings (399 users affected in production)
- **Inactive Mailbox and Shared Mailbox hold text corrected**: Assessment text now reflects the correct Microsoft guidance — delete the user account to trigger Inactive Mailbox conversion, not "remove the license"; shared mailbox hold notes that the license is NOT needed to maintain the hold
- **CA and MDO policy counts in compliance notes**: DisabledAccount, Dormant, and NeverSignedIn scenarios now include specific counts ("N CA policies (requires Entra P1), N MDO policies (requires MDO P1)") in policy dependency warnings
- **Copilot prerequisite check data-driven**: 100-CopilotAdoption COPILOT_PREREQUISITE check replaces hardcoded base license list with dynamic FreeSkuSet from M365SkuPricing.csv — any paid non-Copilot SKU automatically qualifies
- **Frontline F1 SharePoint guard**: 080-FrontlinePipeline F1 target selection now requires `SPTotal=0` — users with SharePoint write activity are correctly routed to F3 (F1 = SharePoint read-only only)
- **Frontline F1 caveat expanded**: F1 recommendation now explicitly warns about SharePoint read-only, Office web apps view-only (no editing), and absent Power Apps/Automate rights (invisible to activity reports — verify manually)
- **DefenderOverlap intentional exclusions documented**: 230-DefenderOverlap code now contains explicit comments listing SKUs that must NOT be added to the redundancy check: MDVM Premium add-on (E5 includes Core only; Premium tier is intentional), Defender Experts for Hunting/XDR (managed service, not a software overlap), and unassigned tenant-level MDO licenses held for shared mailbox coverage

### v0.8.3 — Financial accuracy and scenario interaction fixes

- **Savings inflation fix**: Tier-1 override now uses structured `.Tier` property instead of brittle text regex; review-only paths (NO_ACTIVITY right-size with no net savings, COLD_STORAGE, admin AUTOMATION_ACCOUNT) no longer inflate to full annual cost
- **SkippedWarnings pipeline**: Data collection warnings from Graph/SKU/EXO/Entra modules now flow through to the summary report (DATA COLLECTION WARNINGS section)
- **CloudLicensing CSV columns**: `Trial License` and `Cloud License Errors` now populated from actual Cloud Licensing API data instead of hardcoded placeholders
- **Scenario suppression fixes**: Tier-2 right-sizing scenarios (Arbitrage, BusinessDowngrade, BundleConsolidation, Shelfware, SuiteInversion, FrankensteinSuite) now suppress when Tier-1 removal tags already fired, preventing contradictory recommendations
- **FRONTLINE subtag suppression**: Downstream scenarios now check FRONTLINE_RESCUE and FRONTLINE_BLOCKED in addition to base FRONTLINE tag
- **E3_TO_E1 deduplication**: 255-E3ToE1Downgrade now suppresses when 190-Arbitrage already emitted E3_TO_E1
- **GuestReview B2B coverage**: 125-GuestReview now consumes `B2bGuestsCovered` to skip unnecessary Entra P1 alternative cost in covered tenants
- **SKU list alignment**: 270-StaleActivation Apps-bearing SKU list aligned with 271-NeverActivated (3 missing Business SKUs added)
- **ComplianceGaps disabled-account gate**: 110-ComplianceGaps no longer produces compliance-cost recs on disabled accounts
- **ScenarioEngine noise reduction**: Removed redundant per-user `Write-Warning` calls (dependency skips, errors, unexpected types) that flooded console on large tenants

---
