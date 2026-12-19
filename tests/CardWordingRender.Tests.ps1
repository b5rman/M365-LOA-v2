using module ..\modules\Classes.psm1

# The card sentences added by the wording batch (the unpriced-licence disclosure on 010's hold, unverified-
# Exchange and Defender-scoped cards and on 030's zero-cost leg; the three-state mail-volume and file-count
# lead-ins on 135, 220, 280 and 120) are rendered through the REAL dashboard chain: the scenarios run for real,
# the row is the one Build-UserRow writes, M365-Heatmap.ps1 emits its page from that CSV, and cleanBody /
# extractAmount / styleNotes / formatRecBody / formatRec are lifted out of the EMITTED page and run in node. A
# source regex over the scenario strings cannot see what the splitter, the advisory partition or the chip
# extractor do to a sentence (the PR #107 and #200 classes), which is why this file exists.
#
# What it pins, per card:
#   * every body bullet is a whole sentence (capital start, terminal stop, 40 words at most), and NO bullet
#     opens on a pronoun (a "They ..." / "It ..." sentence cut loose from the sentence that names its subject);
#   * the new wording stands where it was put: a sentence of its own on the cards with room (010's unverified-
#     Exchange and Defender-scoped cards, 030), and INSIDE the money sentence of 010's hold card, which has no
#     sentence to spare;
#   * no figure is pulled out of the unpriced-licence wording, and a card that chipped its money sentence before
#     the change still chips the same figure (the money sentence stays last);
#   * the 7-bullet budget (tools/Measure-AssessmentText.ps1's SentenceBudget; callouts are blocks, not bullets):
#     each card, on its longest realistic shape, either stays within 7 or renders exactly as many bullets as the
#     same seat without the new wording -- the batch adds no bullet to a card that has none to spare.
# The booked cards of 030, 040 and 125 (owner decision 2026-10-12) are rendered the same way beside a PRICED Dynamics 365 licence, each against
# the SAME seat without it: the clause is one whole bullet of its own, exactly once, the euro badge is the card's own figure and never the
# licence's, and the clause adds exactly one bullet to the card's count.
# THE CLAIMING ARMS (owner decision 2026-10-12, the second one): a whole-account removal that rests on sign-in evidence alone claims the Dynamics 365
# licence (010's disabled-account cards, 030's flat removal, 040's base card and DORMANT_ADMIN). Those cards carry the CLAIMED sentence ("..., included in
# this figure because <the route's own evidence>.": no sign-in on record for 030, no recent interactive sign-in for 040, disabled for 010) in the place of the not-assessed one, and the
# row books the licence's price on top of the card's own figure. They are rendered the same way: the claimed sentence is one whole bullet (or the
# parenthetical inside the hold card's money sentence, which quotes the claimed total), exactly once, no chip is lifted out of it, the budget holds, and
# the row carries the claimed figure.
# A card that does NOT claim, beside a sign-in route that BOOKS the licence on the same account (the guest review is the case), says the licence is "already
# included in the whole-account removal another assessment books for this account" (the first fix round): rendered the same way, against the seat whose
# prior claimed no Dynamics licence.
# THE AUDIT-LOG ITEM (audit-log PR 2, Task 3): 130 and 135 read the human-use builder, which now names the audit log's counts as ONE item (last, after Office on the web, Cloud PC
# hours and Power BI), and 130's evidence sentence is split in two (R4) so that the evidence list is a bullet of its own. They are rendered the same way: the context is stamped by
# the real Set-AuditLogContextFields, the scenario runs alone, the row is Build-UserRow's. One, two and five legs on a complete and on a partial read beside Office on the web (130),
# and one leg in 135's dormant and low-mail arms (the low-mail arm also with two and with five legs, and with the legs that existed before the audit log at their widest; its
# evidence sentence is split like 130's), each against the SAME seat without the audit log: the same bullets bar the evidence bullet, no chip, nothing booked. The five-count
# 130 evidence bullet ran 37 words on a complete read and 41 on a partial one: a disclosed limit, not an assertion (34 and 38 since 2026-10-25, see the paragraph on the confirming commit below).
# THE AUDIT-LOG TERM IN 050 AND 170 (audit-log PR 2, Task 4): 050's Power Platform note is three-state (today's two sentences while the log cannot speak, the absence stated when it can), and 170's
# activity sentence names the audit item of an account the log shows at work (its sync-only closing gives way to the standard one). They are rendered the same way: the flat removal and the right-size
# arm of 050, each state (unread through an unconfirmed family, an observed zero, an observed zero from a partial read, a measured zero) against the unread twin -- the note is one callout and one
# whole bullet in every state, the same bullet count, the same chips, the same figure, at Review -- and 170's sync and audit-only cards against the card master writes for an account whose mail is
# read. The worst 170 shape (every counter just under its Low bar plus five audit counts on a partial read; four are named since 2026-10-25, and the five-name shape is c4-170-wide-6p) is rendered and its longest bullet reported, not asserted.
# THE F1 SENTENCES OF 080 AND 081 (audit-log PR 2, Task 5): 080's F1 body note and the "Note:" callout of 081's three F1 arms (the booked card, the unverified-hold card, the apps-unmeasured hedge) are
# three-state, and a confirmed launch or flow authoring event sends the seat to the F3 card instead (owner decision D2). They are rendered the same way, each state against the unread twin: the
# absence is exactly ONE bullet of its own (a callout takes one sentence, so it follows the callout), every bullet is whole and at most 40 words, the chip, the callouts and the figure are the
# twin's, and on the two arms that book the money sentence stays last. The F3 card of a confirmed launch is compared with the card master writes for the same seat reading its mail (BF-063).
# THE 265 NOTE AND THE POSITIVE CARD (audit-log PR 2, Task 6): 265's note ("Note: F1's Office web and mobile apps are view-only ...") is three-state like 080's and 081's, and a confirmed launch or flow authoring event
# leaves nothing to fall back to (F1 is the scenario's only target), so the card books nothing: Savings 0 at Review with its figure in prose. They are rendered the same way: the note in each state against the unread
# twin (the absence is exactly ONE bullet after the callout, the chip and the figure are the twin's), and the positive card as two whole bullets of its own (the use, the figure in the comparison voice) with no euro chip.
# THE FOUR NOTES OF 125 (audit-log PR 2, Task 7): the guest review's Power Platform note (the swap card, the increment card, the covered-outright card and the no-dependency card) is three-state like the others, and a confirmed
# Power Apps launch or flow authoring event is named in it. They are rendered the same way, on the no-dependency card (High on master; a guest holding Power BI Pro alone) and on the swap card, each state against the unread twin:
# the absence is exactly ONE bullet after the note, the note stays one callout, the chips and the figure are the twin's; a positive turns the note into one callout that names the use and, on the no-dependency card, adds the
# activity sentence as one bullet and drops the card from High to Review. Round 2 (owner decision 2026-10-23): ANY confirmed audit-log use is activity for that card, so an agent or Copilot count alone (the copilot family confirmed alone: the note stays today's; all three confirmed: the observed or measured note) gives it the same activity sentence and Review. 050's observed and measured notes say "are not read by this audit" (a card may only say what this audit reads). Since 2026-10-25 (the paragraph on the confirming commit below): a Copilot Studio agent interaction is HELD and a guest's zero is never read, so the 125 cases of the observed and measured states, and the agent-interaction ones, assert the unread card.
# Task 9b (the owner's "maximize usable signals" rule): when the confirmed evidence is of the copilot family (an agent interaction, an agent authoring event or a Copilot interaction), the Power Platform note cannot name it, so
# the no-dependency card names it in ONE sentence of its own right after the activity sentence ("The audit log shows <evidence> by this guest."): two more bullets than the unread card (the activity sentence and this one), three
# beside the absence sentence the note's clause states. They are rendered the same way, on a complete and on a partial read, with three counts at once, with a long license name, and on the suite arm (the mailbox axis unverified);
# the evidence bullet is at most 40 words, follows the activity bullet, and is never written beside a launch or a flow authoring event (the note names it: the seat that holds a launch and a Copilot count renders the note alone).
# THE SIXTH AUDIT-LOG LEG (Copilot identity fix, Task 3, review finding C4): interactions with Microsoft first-party agents are a sixth count the evidence phrase names, last, after the Copilot interactions ("6 interactions with Microsoft first-party agents"), and scenario 100's COPILOT_WATCHLIST card appends the owner's caveat sentence ("The interactions with Microsoft first-party agents show activity, but do not establish use of the paid Microsoft 365 Copilot license.") after the evidence sentence in BOTH forms (the usage report read, the usage report unavailable). They are rendered the same way, in the last Describe of this file: the card with the agent count alone (the evidence bullet and the caveat bullet are the two bullets its unaudited twin lacks), beside real Copilot activity, and with all six legs at once on a complete and on a partial read; and the sixth leg inside 130's and 135's evidence text, where the six-leg bullet is longer than the five-leg one by exactly six words. Every row records the longest bullet it renders and asserts the measured number, so a change of length fails the row; the rows whose six-leg bullet is over the 40-word bar say so and prove that the check refuses them (a disclosed limit, not a hidden one).
# THE CONFIRMING COMMIT (owner decision 2026-10-25: flow and copilot are confirmed on the collector's list, powerapps is not, and two questions stay unread). Two of its rules reach this file; the third, the shipped list
# itself, does not, because every audit tenant here passes its own confirmation list (New-CwAuditTenant -Confirmed).
#   * THE GUEST RULE (ledger T7): no probe has shown which key a guest's records carry, so a guest's ZERO is never read, in any family; a guest's positive is unchanged. Scenario 125 sees only guests, so its observed-zero
#     and measured-zero notes are unreachable: the 125 cases of those states (obs, obsp, obs1, meas) assert the UNREAD card -- the unread twin's text and rendered card byte for byte, the old absence sentence absent --
#     and carry "guest rule 2026-10-25: unread" in their names. They stay, and flip back when the rule is lifted.
#   * THE STUDIO HOLD (ledger OQ2): no probe has shown whose identity an autonomous Copilot Studio agent's run carries, so the positive count of Copilot Studio agent interactions is never read -- not activity, not in the
#     evidence phrase, not a Positive of the Power Platform clause; its zero is read as any zero. A case whose only trigger was that count now renders the card of a seat the log says nothing about and asserts exactly that,
#     naming the hold; the path it covered stays covered on a count that is not held (agent AUTHORING in 125 and 100, a Copilot interaction in 265), in cases of their own. A case that stamped it among other counts keeps
#     the stamped count and names the others: "five counts, four named" and "six counts, five named" (the fixtures keep the count, the cards no longer name it), and every word count and verdict is the measured one.
# Needs node, like the other rendered-chain tests; without it the cases are skipped.

Set-StrictMode -Version Latest

# Does the file-scope line above govern the discovery phase? (Pester 5 does not carry it into BeforeAll or It, which set
# it again.) Read an unset variable here; the It below receives the answer as data.
$cwDiscoveryStrict = $false
try { $null = $cwNobodySetThisDuringDiscovery } catch { $cwDiscoveryStrict = $true }

$script:cwHasNode = [bool](Get-Command node -ErrorAction SilentlyContinue)

# ---------------------------------------------------------------------------------------------------------
# The budget rows, built at discovery from literals. Case / Twin name cases built in the BeforeAll below; Extra
# is the number of bullets the new wording is declared to add over its twin; Limit is the 7-bullet ceiling, or 0
# for a shape that was ALREADY over it without the batch (its twin proves that: the row asserts only that the
# batch added nothing); Marker is a phrase that proves the case reached the arm the row names it for.
# ---------------------------------------------------------------------------------------------------------
$cwBudgetRows = [System.Collections.Generic.List[hashtable]]::new()
# 010 INACTIVE_HOLD, the qualifying arm. The Enterprise leg's source clause is one sentence, the other three
# legs' is two, so a plain seat renders 6 bullets on the first and 7 (the limit) on the rest. A measured archive
# adds an "Archive: 5.2 GB." bullet that was on the card before the batch: 7 on the Enterprise leg, 8 on the rest.
foreach ($leg in @('ent', 'p2', 'p1eoa', 'bp')) {
    foreach ($shape in @('plain', 'long')) {
        $limit = if ($leg -ne 'ent' -and $shape -eq 'long') { 0 } else { 7 }
        $cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = "qualifying arm, $leg leg, $shape seat"; Case = "hb-$leg-$shape-mixed"; Twin = "hb-$leg-$shape-priced"; Extra = 0; Limit = $limit; Marker = 'Annual savings if conversion proceeds' })
    }
}
# 010 INACTIVE_HOLD, the arms with no hold-capable licence (ten and eleven bullets on a generic base before the
# batch, nine and ten on an F-series one: over the budget already), and the two switched-off-plan arms.
foreach ($shape in @('plain', 'long')) {
    $cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = "generic base beside an unpriced licence, $shape seat"; Case = "hb-generic-$shape-mixed"; Twin = "hb-generic-$shape-priced"; Extra = 0; Limit = 0; Marker = 'No held subscription that includes Litigation Hold' })
    $cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = "unpriced licence alone, $shape seat"; Case = "hb-generic-$shape-unpriced"; Twin = "hb-generic-$shape-priced"; Extra = 0; Limit = 0; Marker = 'No held subscription that includes Litigation Hold' })
    $cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = "F-series base beside an unpriced licence, $shape seat"; Case = "hb-fseries-$shape-mixed"; Twin = "hb-fseries-$shape-priced"; Extra = 0; Limit = 0; Marker = 'F1/F3 do not include Litigation Hold' })
}
$cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = 'Exchange plan switched off, long seat'; Case = 'hb-offmbx-long-mixed'; Twin = 'hb-offmbx-long-priced'; Extra = 0; Limit = 7; Marker = 'plan switched off for this account' })
$cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = 'archive switched off, long seat'; Case = 'hb-offarch-long-mixed'; Twin = 'hb-offarch-long-priced'; Extra = 0; Limit = 7; Marker = 'archive plan switched off for this account' })
# 010's two cards that keep the disclosure as a sentence of their own: one more bullet, well inside the budget.
foreach ($stack in @('mixed', 'unpriced')) {
    $cwBudgetRows.Add(@{ Card = 'DISABLED_ACCOUNT_REVIEW'; Name = "$stack seat, notes and callouts on"; Case = "rb-$stack"; Twin = 'rb-priced'; Extra = 1; Limit = 7; Marker = 'hold status could not be checked' })
    $cwBudgetRows.Add(@{ Card = 'DISABLED_SHARED_MAILBOX'; Name = "Defender-scoped, $stack seat, notes and callouts on"; Case = "db-$stack"; Twin = 'db-priced'; Extra = 1; Limit = 7; Marker = 'protected by' })
}
# 030's flat leg: the disclosure REPLACES "No financial impact -- cleanup candidate.", sentence for sentence.
$cwBudgetRows.Add(@{ Card = 'NEVER_SIGNED_IN'; Name = 'unpriced licence against its recognised-free twin, hold and data on'; Case = 'nb-unpriced'; Twin = 'nb-free'; Extra = 0; Limit = 7; Marker = 'genuinely never signed in' })
# The class rule of 2026-10-12: a PRICED Dynamics 365 app licence is counted aside (UnassessedAnnualCost / UnassessedSkus), never in a card's figure, and
# the card that holds one says so with Get-UnassessedLicenceClause -- a sentence of its own, or inside the money sentence of the hold card that has none
# to spare. Each row is the seat with the licence against the SAME seat without it (the priced twin), and the clause adds no bullet over the declared one.
foreach ($leg in @('ent', 'p2', 'p1eoa', 'bp')) {
    foreach ($shape in @('plain', 'long')) {
        $limit = if ($leg -ne 'ent' -and $shape -eq 'long') { 0 } else { 7 }
        $cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = "unassessed licence, qualifying arm, $leg leg, $shape seat"; Case = "ua-hb-$leg-$shape"; Twin = "hb-$leg-$shape-priced"; Extra = 0; Limit = $limit; Marker = 'Annual savings if conversion proceeds' })
    }
}
foreach ($shape in @('plain', 'long')) {
    $cwBudgetRows.Add(@{ Card = 'INACTIVE_HOLD'; Name = "unassessed licence alone, $shape seat"; Case = "ua-hb-generic-$shape"; Twin = "hb-generic-$shape-priced"; Extra = 0; Limit = 0; Marker = 'No held subscription that includes Litigation Hold' })
}
$cwBudgetRows.Add(@{ Card = 'DISABLED_ACCOUNT_REVIEW'; Name = 'unassessed licence beside a suite, notes and callouts on'; Case = 'ua-rb'; Twin = 'rb-priced'; Extra = 1; Limit = 7; Marker = 'hold status could not be checked' })
$cwBudgetRows.Add(@{ Card = 'DISABLED_SHARED_MAILBOX'; Name = 'unassessed licence beside a suite, Defender-scoped, notes and callouts on'; Case = 'ua-db'; Twin = 'db-priced'; Extra = 1; Limit = 7; Marker = 'protected by' })
$cwBudgetRows.Add(@{ Card = 'NEVER_SIGNED_IN'; Name = 'unassessed licence alone against its recognised-free twin, hold and data on'; Case = 'ua-nb'; Twin = 'nb-free'; Extra = 1; Limit = 7; Marker = 'genuinely never signed in' })
$cwBudgetRows.Add(@{ Card = 'TEAMS_STANDALONE_SHELFWARE'; Name = 'unassessed licence beside the standalone Teams licence'; Case = 'ua-teams'; Twin = 'ua-teams-ctl'; Extra = 1; Limit = 7; Marker = 'Annual savings:' })
$cwBudgetRows.Add(@{ Card = 'EXO_SHELFWARE'; Name = 'unassessed licence beside the standalone Exchange licence'; Case = 'ua-exo'; Twin = 'ua-exo-ctl'; Extra = 1; Limit = 7; Marker = 'Potential annual savings:' })
$cwBudgetRows.Add(@{ Card = 'ROOM_EQUIPMENT'; Name = 'unassessed licence beside a room licence and a suite'; Case = 'ua-room'; Twin = 'ua-room-ctl'; Extra = 1; Limit = 7; Marker = 'Potential annual savings:' })
$cwBudgetRows.Add(@{ Card = 'GUEST_REVIEW'; Name = 'unassessed licence alone on a guest'; Case = 'ua-guest'; Twin = 'ua-guest-unpriced'; Extra = 1; Limit = 7; Marker = 'Review whether the license assignment is intentional' })
# 010's standard DISABLED_ACCOUNT card CLAIMS the licence (owner decision 2026-10-12, the second one): the claimed sentence is one bullet more than the card
# on the same seat without the licence, on the longest realistic shape (a Conditional Access note, the sign-in and workload notes, the MDO caveat and the
# data callout all on).
$cwBudgetRows.Add(@{ Card = 'DISABLED_ACCOUNT'; Name = 'claimed licence beside a suite, notes and callouts on'; Case = 'cl-da'; Twin = 'cl-da-ctl'; Extra = 1; Limit = 7; Marker = 'Review whether the license can be removed' })
# The booked cards of 030, 040 and 125 beside a PRICED Dynamics 365 licence (owner decision 2026-10-12), each against the SAME seat without it
# (Microsoft 365 E3 alone, then Microsoft 365 E3 + Dynamics 365 Sales Enterprise), on the longest realistic shape of the card (the hold, data and
# Teams-client notes a flat card can carry; OneDrive data on a conversion card). Chip = the label the twin's euro badge carries ('' = the card has
# no money sentence of its own, so it has no badge); Savings = the figure the row books, the same with and without the licence.
# Limit: every one of the 20 cards stays inside the 7-bullet ceiling WITH the clause (measured: the longest, 030's MDO fork and 125's increment
# and covered-outright cards, sit exactly AT 7 with the clause and 6 without), so no budget is raised and no row needs the Limit 0 form the rows
# above use for a card that was over the ceiling before the clause. The last two are 125's Savings-0 cards that speak of EVERY license on the
# account (adversarial re-read, 2026-10-12): they book nothing, so Savings is 0 and neither the card nor its twin has a euro badge. The
# already-claimed card has always opened a bullet on "This account's licenses ..." (a pronoun subject, in Known with the other irregular
# bullets the card has always had); the clause is not that bullet.
$cwBookedArms = @(
    @{ Key = 'never';       Card = 'NEVER_SIGNED_IN';       Label = 'flat leg, hold and data and Teams-device caveat on'; Marker = 'genuinely never signed in';                            Chip = '';                           Savings = 476.04d; Admin = $false; Known = @(); Limit = 7; Claims = $true; Reason = 'the account shows no sign-in on record' }
    @{ Key = 'never-auto';  Card = 'AUTOMATION_ACCOUNT';    Label = '030 non-interactive verdict';                        Marker = 'active unattended use';                               Chip = '';                           Savings = 476.04d; Admin = $false; Known = @('This pattern, steady traffic, a narrow application set, and no registered device, is consistent with unattended automation rather than a user''s device.'); Limit = 7 }
    @{ Key = 'never-svc';   Card = 'AUTOMATION_ACCOUNT';    Label = '030 service-account pattern';                        Marker = 'Possible automation account';                         Chip = '';                           Savings = 476.04d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'never-conv';  Card = 'SHARED_MBX_CANDIDATE';  Label = '030 conversion, money sentence last';                Marker = 'May be a candidate for conversion to a shared mailbox'; Chip = 'Potential annual savings: '; Savings = 476.04d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'never-mdo';   Card = 'SHARED_MBX_CANDIDATE';  Label = '030 conversion, MDO fork';                           Marker = 'Two paths worth considering';                         Chip = '';                           Savings = 455.28d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'never-blk';   Card = 'SHARED_MBX_CANDIDATE';  Label = '030 conversion, blocked';                            Marker = 'Conversion to an unlicensed shared mailbox is blocked'; Chip = '';                         Savings = 0d;      Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'dorm';        Card = 'DORMANT';               Label = '040 base card, hold and data on';                    Marker = 'candidate for removal or reassignment';               Chip = '';                           Savings = 476.04d; Admin = $false; Known = @(); Limit = 7; Claims = $true; Reason = 'the account shows no recent interactive sign-in' }
    @{ Key = 'dorm-auto';   Card = 'AUTOMATION_ACCOUNT';    Label = '040 non-interactive verdict';                        Marker = 'yet M365 workload activity continues';                Chip = '';                           Savings = 476.04d; Admin = $false; Known = @('This pattern, steady traffic, a narrow application set, and no registered device, is consistent with unattended automation rather than a user''s device.'); Limit = 7 }
    @{ Key = 'dorm-ni';     Card = 'AUTOMATION_ACCOUNT';    Label = '040 recent non-interactive sign-in';                 Marker = 'last non-interactive sign-in:';                       Chip = '';                           Savings = 476.04d; Admin = $false; Known = @('This may indicate a service or automation account, or a device with apps refreshing tokens.'); Limit = 7 }
    @{ Key = 'dorm-svc';    Card = 'AUTOMATION_ACCOUNT';    Label = '040 service-account pattern';                        Marker = 'service account UPN pattern detected';                Chip = '';                           Savings = 476.04d; Admin = $false; Known = @('service account UPN pattern detected.'); Limit = 7 }
    @{ Key = 'dorm-admin';  Card = 'DORMANT_ADMIN';         Label = '040 dormant admin';                                  Marker = 'This represents both unused license spend';           Chip = '';                           Savings = 476.04d; Admin = $true;  Known = @(); Limit = 7; Claims = $true; Reason = 'the account shows no recent interactive sign-in' }
    @{ Key = 'dorm-conv';   Card = 'SHARED_MBX_CANDIDATE';  Label = '040 conversion, money sentence last';                Marker = 'May be a candidate for conversion to a shared mailbox'; Chip = 'Potential annual savings: '; Savings = 476.04d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'dorm-mdo';    Card = 'SHARED_MBX_CANDIDATE';  Label = '040 conversion, MDO fork';                           Marker = 'Two paths worth considering';                         Chip = '';                           Savings = 455.28d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'dorm-blk';    Card = 'SHARED_MBX_CANDIDATE';  Label = '040 conversion, blocked';                            Marker = 'Conversion to an unlicensed shared mailbox is blocked'; Chip = '';                         Savings = 0d;      Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'guest-nodep'; Card = 'GUEST_REVIEW';          Label = '125 removal, no dependency';                         Marker = 'The license may be a candidate for removal.';         Chip = '';                           Savings = 476.04d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'guest-swap';  Card = 'GUEST_REVIEW';          Label = '125 swap';                                           Marker = 'To maintain policy compliance at lower cost';         Chip = '';                           Savings = 434.04d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'guest-inc';   Card = 'GUEST_REVIEW';          Label = '125 increment beside a prior claim';                 Marker = 'already put forward by';                              Chip = '';                           Savings = 479.24d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'guest-cov';   Card = 'GUEST_REVIEW';          Label = '125 covered outright';                               Marker = 'are not supplied by the licenses held on it';         Chip = '';                           Savings = 330.96d; Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'guest-incz';  Card = 'GUEST_REVIEW';          Label = '125 increment that comes to nothing, Savings 0';     Marker = 'so nothing further is booked here';                   Chip = '';                           Savings = 0d;      Admin = $false; Known = @(); Limit = 7 }
    @{ Key = 'guest-claimed'; Card = 'GUEST_REVIEW';        Label = '125 removal already claimed, Savings 0';             Marker = 'that proposes removing them';                         Chip = '';                           Savings = 0d;      Admin = $false; Known = @('This account''s licenses are already covered by a separate assessment that proposes removing them, so no additional savings are counted here, review that assessment alongside this one before deciding.'); Limit = 7 }
    @{ Key = 'guest-booked'; Card = 'GUEST_REVIEW';         Label = '125 removal beside a sign-in route that BOOKS the licence, Savings 0'; Marker = 'that proposes removing them'; Chip = ''; Savings = 0d; Admin = $false; Known = @('This account''s licenses are already covered by a separate assessment that proposes removing them, so no additional savings are counted here, review that assessment alongside this one before deciding.'); Limit = 7; Booked = $true }
)
foreach ($arm in $cwBookedArms) {
    $cwBudgetRows.Add(@{ Card = $arm.Card; Name = "booked card beside a priced Dynamics licence: $($arm.Label)"; Case = "bk-$($arm.Key)"; Twin = "bk-$($arm.Key)-ctl"; Extra = 1; Limit = $arm.Limit; Marker = $arm.Marker })
}
# 135, 220, 280, 120: a three-state lead-in is the same number of bullets in every state. Except 135 on an absent row: since audit finding 29 that
# card is held, and says in two more bullets what is not counted and what to review. A mailbox somebody uses adds the two that name the evidence.
foreach ($state in @('zero', 'norow')) {
    $cwBudgetRows.Add(@{ Card = 'FORWARDING_MAILBOX'; Name = "$state against a positive count"; Case = "fwd-$state"; Twin = 'fwd-positive'; Extra = $(if ($state -eq 'norow') { 2 } else { 0 }); Limit = 7; Marker = 'forwards all mail' })
    $cwBudgetRows.Add(@{ Card = 'FORWARDING_MAILBOX'; Name = "$state against a positive count, hold note on"; Case = "fb-$state"; Twin = 'fb-positive'; Extra = $(if ($state -eq 'norow') { 2 } else { 0 }); Limit = 7; Marker = 'litigation hold' })
    $cwBudgetRows.Add(@{ Card = 'VISIO_SEEDED'; Name = "$state against a positive count"; Case = "visio-$state"; Twin = 'visio-positive'; Extra = 0; Limit = 7; Marker = 'Annual savings: ' })
}
foreach ($prefix in 'fwd', 'fb') { $cwBudgetRows.Add(@{ Card = 'FORWARDING_MAILBOX'; Name = "sends and reads ($prefix)"; Case = "$prefix-used"; Twin = "$prefix-norow"; Extra = 2; Limit = 7; Marker = '3 send actions and 65 read actions' }) }
$cwBudgetRows.Add(@{ Card = 'LOW_EXCHANGE and LOW_TEAMS'; Name = 'measured zero against a positive count'; Case = 'obs-zero'; Twin = 'obs-positive'; Extra = 0; Limit = 7; Marker = 'recorded in the report period' })
$cwBudgetRows.Add(@{ Card = 'EXO_RIGHTSIZE'; Name = 'measured zero against a positive count'; Case = 'exo-zero'; Twin = 'exo-positive'; Extra = 0; Limit = 7; Marker = 'no email sent or received in the report period' })
# Audit-log PR 2 (Task 3): 130 and 135 name the builder's audit-log item. Each case is the card with the item against the SAME seat with Office on the web only (the
# item that was already there before the audit log), so the audit-log item adds no bullet. 130's evidence sentence is a bullet of its own since R4, and the web-only
# twin carries that bullet too. The five-leg cases are in the rows for their bullet COUNT only: their word count is a disclosed limit (see the Context below).
foreach ($alCase in @('al-lsa-web-1c', 'al-lsa-web-1p', 'al-lsa-web-2c', 'al-lsa-web-2p', 'al-lsa-web-5c', 'al-lsa-web-5p')) {
    $cwBudgetRows.Add(@{ Card = 'LEGACY_SERVICE'; Name = "Office on the web plus the audit-log item ($alCase)"; Case = $alCase; Twin = 'al-lsa-web'; Extra = 0; Limit = 7; Marker = 'activity beyond email' })
}
foreach ($alCase in @('al-fwd-dormant-1c', 'al-fwd-dormant-1p')) {
    $cwBudgetRows.Add(@{ Card = 'FORWARDING_MAILBOX'; Name = "dormant arm, the audit-log item ($alCase)"; Case = $alCase; Twin = 'al-fwd-dormant-web'; Extra = 0; Limit = 7; Marker = 'app use beyond email' })
}
foreach ($alCase in @('al-fwd-low-1c', 'al-fwd-low-1p', 'al-fwd-low-2c', 'al-fwd-low-2p', 'al-fwd-low-5c', 'al-fwd-low-5p')) {
    $cwBudgetRows.Add(@{ Card = 'FORWARDING_MAILBOX'; Name = "low-mail arm, the audit-log item ($alCase)"; Case = $alCase; Twin = 'al-fwd-low-web'; Extra = 0; Limit = 7; Marker = 'active non-email workloads' })
}
# Audit-log PR 2 (Task 4): 050's Power Platform note in every state is one callout and one bullet, the same as the unread note, on the flat removal (rem) and the right-size arm (rs).
foreach ($ppArm in @('rem', 'rs')) {
    foreach ($ppState in @('unc', 'obs', 'obsp', 'meas')) {
        $ppMarker = switch ($ppState) { 'unc' { 'Power Automate flows and Power Apps run server-side' } default { 'are not read by this audit' } }
        $cwBudgetRows.Add(@{ Card = 'NO_ACTIVITY'; Name = "Power Platform note, $ppState ($ppArm)"; Case = "pp-$ppArm-$ppState"; Twin = "pp-$ppArm-unread"; Extra = 0; Limit = 7; Marker = $ppMarker })
    }
}
# ... and 170's activity sentence names the audit item without adding a bullet to the card master writes for an account whose mail is read (the same standard closing).
foreach ($stCase in @('al170-sync-1c', 'al170-sync-1p', 'al170-only-1c', 'al170-only-2p', 'al170-only-5c', 'al170-only-5p')) {
    $cwBudgetRows.Add(@{ Card = 'STORAGE_WARNING'; Name = "the audit item in the activity sentence ($stCase)"; Case = $stCase; Twin = 'al170-reads'; Extra = 0; Limit = 7; Marker = 'observed in the' })
}
# Audit-log PR 2 (Task 5): the F1 sentences of 080 (its body note) and 081 (the callout of its booked, unverified-hold and apps-unmeasured arms). Each state against the unread twin, which is the card master
# writes: the unconfirmed state (the real state today) adds nothing and reads the unread wording; an observed or a measured zero adds exactly ONE bullet, the absence sentence. 'm' is 080's longest realistic
# shape, with the Defender for Office 365 netting on (two more bullets that were there before). Limit 7 holds in every state.
foreach ($f1Card in @(
        @{ Card = 'FRONTLINE'; Key = 'f1-080'; Label = '080 F1 body note'; Unread = 'Power Platform usage is invisible to activity reports' }
        @{ Card = 'FRONTLINE'; Key = 'f1-080m'; Label = '080 F1 body note with the MDO netting on'; Unread = 'Power Platform usage is invisible to activity reports' }
        @{ Card = 'FRONTLINE_DOWNGRADE'; Key = 'f1-081b'; Label = '081 booked arm'; Unread = 'confirm the user does not rely on these before considering a downgrade' }
        @{ Card = 'FRONTLINE_DOWNGRADE'; Key = 'f1-081h'; Label = '081 unverified-hold arm'; Unread = 'confirm the user does not rely on these before any change' }
        @{ Card = 'FRONTLINE_DOWNGRADE'; Key = 'f1-081x'; Label = '081 apps-unmeasured hedge'; Unread = 'confirm the user does not rely on these before any change' })) {
    foreach ($f1State in @('unc', 'obs', 'obsp', 'obs1', 'meas')) {
        $f1Extra = if ($f1State -eq 'unc') { 0 } else { 1 }
        $f1Marker = if ($f1State -eq 'unc') { $f1Card.Unread } else { 'The audit log shows no Power Apps launch or flow authoring' }
        $cwBudgetRows.Add(@{ Card = $f1Card.Card; Name = "$($f1Card.Label), $f1State"; Case = "$($f1Card.Key)-$f1State"; Twin = "$($f1Card.Key)-unread"; Extra = $f1Extra; Limit = 7; Marker = $f1Marker })
    }
}

# Audit-log PR 2 (Task 6): 265's note on a Microsoft 365 F3 seat. Each state against the unread twin, which is the card master writes: the unconfirmed state (the real state today) adds nothing; an observed or a measured
# zero adds exactly ONE bullet, the absence sentence after the note; a confirmed positive turns the closing money bullet (a chip on master's card) into two bullets, the use and the figure in prose, so it is declared with
# the bullets MEASURED on the real chain. The SharePoint arm swaps one bullet for two, and the hold arm is unchanged.
foreach ($f3State in @('unc', 'obs', 'obsp', 'obs1', 'meas')) {
    $f3Extra = if ($f3State -eq 'unc') { 0 } else { 1 }
    $f3Marker = if ($f3State -eq 'unc') { 'confirm the user does not rely on these before downgrading' } else { 'The audit log shows no Power Apps launch or flow authoring' }
    $cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = "265 note, $f3State"; Case = "f3-265-$f3State"; Twin = 'f3-265-unread'; Extra = $f3Extra; Limit = 7; Marker = $f3Marker })
}
foreach ($f3Positive in @('pos', 'posf', 'posb', 'posp')) {
    $cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = "265 confirmed positive, $f3Positive"; Case = "f3-265-$f3Positive"; Twin = 'f3-265-unread'; Extra = 2; Limit = 7; Marker = 'The downgrade would otherwise save about' })
}
$cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = '265 confirmed positive beside SharePoint activity'; Case = 'f3-265-sp-pos'; Twin = 'f3-265-sp'; Extra = 1; Limit = 7; Marker = 'The downgrade would otherwise save about' })
$cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = '265 confirmed positive beside a confirmed hold'; Case = 'f3-265-hold-pos'; Twin = 'f3-265-hold'; Extra = 0; Limit = 7; Marker = 'the litigation hold blocks the swap' })
$cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = '265 confirmed positive on the longest realistic shape'; Case = 'f3-265-wide-pos'; Twin = 'f3-265-wide'; Extra = 1; Limit = 7; Marker = 'The downgrade would otherwise save about' })
# Studio hold (owner decision 2026-10-25): the agent interaction is never read, so the card keeps master's fallback bullet and gains the observed absence (+1); the path the row used to cover -- a
# confirmed copilot-family count that is no launch and no flow event: the fallback bullet out, the absence bullet in -- is kept on a Copilot interaction.
$cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = '265 no activity at all beside a HELD agent interaction (the fallback bullet stays, the observed absence bullet joins)'; Case = 'f3-265-none-agent'; Twin = 'f3-265-none'; Extra = 1; Limit = 7; Marker = 'The audit log shows no Power Apps launch or flow authoring' })
$cwBudgetRows.Add(@{ Card = 'F3_TO_F1'; Name = '265 no activity at all beside a confirmed Copilot interaction (the fallback bullet out, the absence bullet in)'; Case = 'f3-265-none-copilot'; Twin = 'f3-265-none'; Extra = 0; Limit = 7; Marker = 'The audit log shows no Power Apps launch or flow authoring' })

# Audit-log PR 2 (Task 7): 125's four Power Platform notes, on the no-dependency card (nodep, Tier 1) and the swap card (swap, Tier 2). Each state against the unread twin, which is the card master writes: the unconfirmed
# state (the real state today) adds nothing; an observed or a measured zero adds exactly ONE bullet, the absence sentence after the note; a confirmed positive replaces the note by one that names the use (a callout
# either way) and, on the no-dependency card, adds ONE bullet: the activity sentence a Positive now joins (the swap card has no activity sentence to join, so its callout is all that changes). Limit 7 holds in every state.
# THE GUEST RULE (owner decision 2026-10-25): scenario 125 sees only guests and a guest's zero is never read, so the observed and measured states answer the UNREAD note and add nothing -- those rows are declared
# with Extra 0, the unread note's marker and the old arm's absence sentence as ABSENT (a row's Absent lists words the card must NOT carry, Why says which rule keeps them out). The cases stay: when the rule is lifted they flip back.
$cwGuestAbsence = 'The audit log shows no Power Apps launch or flow authoring by this guest'
$cwGuestWhy = 'a guest''s zero is never read (guest rule 2026-10-25)'
$cwHeldWhy = 'the Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25)'
foreach ($g125Arm in @('nodep', 'swap')) {
    foreach ($g125State in @('unc', 'obs', 'obsp', 'obs1', 'meas')) {
        $g125Suffix = if ($g125State -eq 'unc') { '' } else { ' -- guest rule 2026-10-25: unread' }
        $cwBudgetRows.Add(@{ Card = 'GUEST_REVIEW'; Name = "125 $g125Arm note, $g125State$g125Suffix"; Case = "g125-$g125Arm-$g125State"; Twin = "g125-$g125Arm-unread"; Extra = 0; Limit = 7; Marker = 'not visible in usage reports'; Absent = @($cwGuestAbsence); Why = $cwGuestWhy })
    }
    foreach ($g125Positive in @('pos', 'posf', 'posb', 'posp')) {
        $g125Extra = if ($g125Arm -eq 'nodep') { 1 } else { 0 }
        $cwBudgetRows.Add(@{ Card = 'GUEST_REVIEW'; Name = "125 $g125Arm confirmed positive, $g125Positive"; Case = "g125-$g125Arm-$g125Positive"; Twin = "g125-$g125Arm-unread"; Extra = $g125Extra; Limit = 7; Marker = 'verify which license supports that use' })
    }
}
# ... and round 2: an agent interaction (4) alone on the no-dependency card. Since 2026-10-25 that interaction is Copilot Studio's and HELD (its positive is never read: no activity sentence, no evidence sentence) and a guest's zero
# is never read, so all four states render the unread twin (+0, the unread note's marker, no audit-log words at all). The path they covered -- a confirmed copilot-family count that is no launch and no flow event: the
# copilot family confirmed alone leaves the note as today's and adds the activity sentence AND (Task 9b) the sentence that names the evidence (+2) -- is kept on agent AUTHORING, in all four tenants: a guest gets the
# same +2 and today's note in every one of them, because the absence sentence the other three used to add (+3) is a guest's zero.
foreach ($g125AgentState in @('alone', 'obs', 'obs1', 'meas')) {
    $cwBudgetRows.Add(@{ Card = 'GUEST_REVIEW'; Name = "125 nodep, a HELD agent interaction, $g125AgentState -- Studio hold 2026-10-25: unread"; Case = "g125-nodep-agent-$g125AgentState"; Twin = 'g125-nodep-unread'; Extra = 0; Limit = 7; Marker = 'not visible in usage reports'; Absent = @('audit log'); Why = $cwHeldWhy })
    $g125AuthorMarker = if ($g125AgentState -eq 'obs1') { 'The audit log shows 1 agent authoring event observed in the collected portions of the last 90 days by this guest' } else { 'The audit log shows 1 agent authoring event observed in the last 90 days by this guest' }
    $cwBudgetRows.Add(@{ Card = 'GUEST_REVIEW'; Name = "125 nodep, an agent authoring event, $g125AgentState"; Case = "g125-nodep-author-$g125AgentState"; Twin = 'g125-nodep-unread'; Extra = 2; Limit = 7; Marker = $g125AuthorMarker; Absent = @($cwGuestAbsence); Why = $cwGuestWhy })
}
# Task 9b: the copilot family's counts on the no-dependency card, each against the unread twin of its own seat. A Copilot interaction alone, the three counts at once, on a complete and on a partial read, with
# the one-day read (-obs1), with a long license name, and on the suite arm. The seat holding a launch AND a Copilot count renders the note's launch AND (PR 3, the phrase scoped to the copilot family) the copilot-family sentence (+2: the activity sentence and that sentence).
# Since 2026-10-25 the three counts of -copilot3 name two (the agent interaction is held, Absent '4 agent interaction'), and the one-day read of a GUEST no longer adds the absence sentence (+2, not +3): the
# longest shape this card renders is now 6 bullets.
foreach ($g125Evidence in @(
        @{ Key = 'nodep-copilot-alone'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'The audit log shows 12 Copilot interactions observed in the last 90 days by this guest'; Absent = @(); Why = '' }
        @{ Key = 'nodep-copilot3-alone'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the last 90 days by this guest'; Absent = @('4 agent interaction'); Why = $cwHeldWhy }
        @{ Key = 'nodep-copilot3-p'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'observed in the collected portions of the last 90 days by this guest'; Absent = @('4 agent interaction'); Why = $cwHeldWhy }
        @{ Key = 'nodep-copilot3-obs1'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'observed in the collected portions of the last 90 days by this guest'; Absent = @('4 agent interaction', $cwGuestAbsence); Why = "$cwHeldWhy and $cwGuestWhy" }
        @{ Key = 'nodep-copilot3-long'; Twin = 'g125-nodep-long-unread'; Extra = 2; Marker = 'observed in the collected portions of the last 90 days by this guest'; Absent = @('4 agent interaction'); Why = $cwHeldWhy }
        @{ Key = 'suite-copilot3-p'; Twin = 'g125-suite-unread'; Extra = 2; Marker = 'observed in the collected portions of the last 90 days by this guest'; Absent = @('4 agent interaction'); Why = $cwHeldWhy }
        @{ Key = 'suite-copilot3-obs1'; Twin = 'g125-suite-unread'; Extra = 2; Marker = 'observed in the collected portions of the last 90 days by this guest'; Absent = @('4 agent interaction', $cwGuestAbsence); Why = "$cwHeldWhy and $cwGuestWhy" }
        @{ Key = 'nodep-mixed'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'verify which license supports that use'; Absent = @(); Why = '' }
        @{ Key = 'nodep-five'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'verify which license supports that use'; Absent = @('4 agent interaction'); Why = $cwHeldWhy }
        @{ Key = 'nodep-five-p'; Twin = 'g125-nodep-unread'; Extra = 2; Marker = 'verify which license supports that use'; Absent = @('4 agent interaction'); Why = $cwHeldWhy })) {
    $g125EvidenceSuffix = if ($g125Evidence.Key -like '*-obs1') { ' -- guest rule 2026-10-25: unread' } else { '' }
    $cwBudgetRows.Add(@{ Card = 'GUEST_REVIEW'; Name = "125 $($g125Evidence.Key), the copilot family's evidence$g125EvidenceSuffix"; Case = "g125-$($g125Evidence.Key)"; Twin = $g125Evidence.Twin; Extra = $g125Evidence.Extra; Limit = 7; Marker = $g125Evidence.Marker; Absent = $g125Evidence.Absent; Why = $g125Evidence.Why })
}
# Every row names the words its card must NOT carry (Absent, a list) and the rule that keeps them out (Why); the rows above that say nothing get the empty defaults, because a -ForEach row is read under strict mode.
foreach ($cwBudgetRow in $cwBudgetRows) {
    if (-not $cwBudgetRow.ContainsKey('Absent')) { $cwBudgetRow['Absent'] = @() }
    if (-not $cwBudgetRow.ContainsKey('Why')) { $cwBudgetRow['Why'] = '' }
}

# The money bullet of every INACTIVE_HOLD arm that carries the disclosure.
$cwMoneyRows = @(
    @{ Case = 'hb-ent-long-mixed';        Money = 'Annual savings if conversion proceeds:';             Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-p2-long-mixed';         Money = 'Annual savings if conversion proceeds:';             Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-p1eoa-plain-mixed';     Money = 'Annual savings if conversion proceeds:';             Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-bp-plain-mixed';        Money = 'Annual savings if conversion proceeds:';             Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-generic-long-mixed';    Money = 'Annual savings once a reclaim path is established:'; Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-generic-long-unpriced'; Money = 'Annual savings once a reclaim path is established:'; Tail = 'so no saving is counted for it' }
    @{ Case = 'hb-fseries-long-mixed';    Money = 'Annual savings once a reclaim path is established:'; Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-offmbx-long-mixed';     Money = 'Annual savings once a reclaim path is established:'; Tail = 'so it is not counted in this figure' }
    @{ Case = 'hb-offarch-long-mixed';    Money = 'Annual savings once a reclaim path is established:'; Tail = 'so it is not counted in this figure' }
)

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
    $script:cwSku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
    $script:cwScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
    $script:cwEur = [char]0x20AC
    $script:cwDyn = 'DYN365_BUSCENTRAL_PREMIUM'
    $script:cwDynName = Resolve-SkuFriendlyName $script:cwDyn
    $script:cwDynP = 'DYN365_ENTERPRISE_SALES'   # a Dynamics 365 app licence WITH a price: counted aside, never assessed
    $script:cwUpn = 'testuser@contoso.com'

    # -Off names, per held licence, the plan tokens switched off on it (the shape UserLicenseOffTokensMap carries).
    function script:New-CwCtx {
        param([string[]]$Skus, [hashtable]$Off = @{})
        $ctx = [UserContext]::new()
        $ctx.UPN = $script:cwUpn; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true
        # Audit finding 27: the base seat's stored OneDrive bytes are a measured zero, so the E3 to E1 cards read as they did before the storage check
        # (an unmeasured seat carries the disclosure sentence; the f27-* cases set their own bytes).
        $ctx.ODUsedBytes = 0
        [decimal]$monthly = 0
        [decimal]$unassessed = 0
        $unassessedHeld = [System.Collections.Generic.List[string]]::new()
        $ctx.EffectiveSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($sku in $Skus) {
            $own = @($sku) + @(@($script:cwSku.SuiteIncludes[$sku]) | Where-Object { $_ })
            foreach ($token in $own) {
                if ($Off.ContainsKey($sku) -and @($Off[$sku]) -contains $token) { continue }
                [void]$ctx.EffectiveSkuSet.Add($token)
            }
            # Build-UserContext's cost split: a tenant-level part number is in no per-user figure, and a Dynamics 365 app licence goes to the
            # unassessed cost and the unassessed list instead of AnnualCost.
            if (Test-SkuIsTenantLevel -Sku $sku -SkuData $script:cwSku) { continue }
            if (Test-SkuIsUnassessedApp -Sku $sku -SkuData $script:cwSku) { $unassessed += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku)); $unassessedHeld.Add($sku); continue }
            $monthly += (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $sku))
        }
        $ctx.SkuList = [string[]]$Skus
        $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.UnassessedAnnualCost = [math]::Round($unassessed * 12, 2); $ctx.UnassessedSkus = [string[]]@($unassessedHeld)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:cwSku)
        $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
        $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2025-03-01'; $ctx.DaysSinceSignIn = 10
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
        # Audit finding 01: a case that sets IsLitigationHold = $true on this base means a measured litigation hold.
        $ctx.HoldEvidenceState = 'Affirmative'; $ctx.HoldEvidenceKinds = [string[]]@('LitigationHold')
        $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 10
        $ctx.HasExchangeEntitlement = $true
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $ctx.MissingDataSources = [string[]]@()
        return $ctx
    }

    function script:New-CwTenant {
        param([switch]$ExoUnverified, [switch]$MdoUnchecked, [hashtable]$Off = @{})
        $t = @{
            SkuData = $script:cwSku
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = (-not $MdoUnchecked); BusinessFamilyProvisioned = 0
            UserDisabledPlansMap = @{ $script:cwUpn = @() }; UserLicenseOffTokensMap = @{}; Lookups = @{ Activations = @{} }
            # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
            ExoConnected = (-not $ExoUnverified)
        }
        if (-not $ExoUnverified) { $t.ExoDataPopulated = $true }
        if ($Off.Count -gt 0) {
            $perLicence = @{}
            $flat = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($sku in $Off.Keys) {
                $perLicence[$sku] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($Off[$sku]))
                foreach ($token in @($Off[$sku])) { [void]$flat.Add($token) }
            }
            $t.UserLicenseOffTokensMap = @{ $script:cwUpn = $perLicence }
            $t.UserDisabledPlansMap = @{ $script:cwUpn = $flat }
        }
        return $t
    }

    # Run ONE scenario file for real and return the row Build-UserRow writes for it.
    function script:New-CwRow {
        param([string]$Name, [string]$ScenarioFile, [UserContext]$Ctx, [hashtable]$Tenant, [object[]]$Stubs = @())
        $defs = @($script:cwScenarios | Where-Object { $_._SourceFile -like "*$ScenarioFile" })
        if ($defs.Count -ne 1) { throw "case $Name : expected one scenario matching *$ScenarioFile, found $($defs.Count)" }
        # A stub is a PRIOR card, there so the scenario under test sees a claim; it is not part of the row.
        $stubTags = @($Stubs | ForEach-Object { $_.Tag })
        $recs = @(Invoke-Scenarios -Scenarios (@($Stubs) + $defs) -Context $Ctx -TenantContext $Tenant | Where-Object { $_.Tag -notin $stubTags })
        if ($recs.Count -eq 0) { throw "case $Name : the scenario produced no assessment" }
        # The assessments the row was built from, for a case that asserts the rec's own claim fields (tier, confidence, priority, stamp).
        $script:cwRecs[$Name] = $recs
        $row = Build-UserRow -Context $Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
        $row.'User Principal Name' = "$Name@contoso.com"
        return $row
    }

    function script:Get-CwJsBlock {
        param([string]$Html, [string]$Start, [string]$End)
        $from = $Html.IndexOf($Start, [StringComparison]::Ordinal)
        if ($from -lt 0) { throw "Rendered heatmap did not contain: $Start" }
        $to = $Html.IndexOf($End, $from, [StringComparison]::Ordinal)
        if ($to -lt $from) { throw "Rendered heatmap did not contain, after '$Start': $End" }
        return $Html.Substring($from, $to - $from)
    }

    # Bullets of a rendered card, decoded; the chip text(s) the card carries.
    function script:Get-CwBullets {
        param([string]$Card)
        return @([regex]::Matches($Card, '<li style="margin-bottom:4px;line-height:1.5">(?<text>.*?)</li>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    function script:Get-CwChips {
        param([string]$Card)
        return @([regex]::Matches($Card, 'font-weight:600;padding:2px 8px;border-radius:3px">(?<text>[^<]*)</div>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode($_.Groups['text'].Value) })
    }
    # The callouts of a rendered card ("Note: ..."), decoded, lead word included: blocks of their own that the renderer sets after the bullets, not bullets.
    function script:Get-CwCallouts {
        param([string]$Card)
        return @([regex]::Matches($Card, '<div style="margin-top:6px;[^"]*"><strong>(?<lead>[^<]*)</strong> (?<text>.*?)</div>') |
            ForEach-Object { [System.Net.WebUtility]::HtmlDecode("$($_.Groups['lead'].Value) $($_.Groups['text'].Value)") })
    }

    # The cases. Each is one real scenario file on one real seat; New-CwCase adds its row.
    $script:cwRows = [ordered]@{}
    $script:cwRecs = @{}
    function script:New-CwCase {
        param([string]$Name, [string]$ScenarioFile, [UserContext]$Ctx, [hashtable]$Tenant, [object[]]$Stubs = @())
        $script:cwRows[$Name] = New-CwRow $Name $ScenarioFile $Ctx $Tenant -Stubs $Stubs
    }
    # A prior card that claims one licence at a booked saving (the FlaggedSkus convention), as an earlier scenario would leave it. Tier 1 = a
    # whole-stack removal at full cost, which is what 125's already-claimed card reads (any prior with Tier 1 and Savings above 0).
    # -Tag names the claim a scenario reads by tag (225 sees a claim on a licence only under DUPLICATE or DUPLICATE_REVIEW); the default is the stub tag every other case uses.
    function script:New-CwClaim {
        param([string]$Sku, [decimal]$Savings = 100, [int]$Tier = 2, [string]$Tag = 'ZZ_CLAIM')
        @{
            Tag = $Tag; Category = 'Stub'; Tier = $Tier; Confidence = 'Medium'; Priority = 1; DependsOn = @()
            Evaluate = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new()
                $r.Tag = $Tag; $r.Text = 'prior stub'; $r.Savings = $Savings; $r.Tier = $Tier; $r.Confidence = 'Medium'
                $r.Metadata.FlaggedSkus = [string[]]@($Sku)
                return $r
            }.GetNewClosure()
        }
    }
    # A prior card that BOOKS the Dynamics claim, as 030 / 040 / 010 leave it: Tier 1, a figure, the stack and the licence in the stamp, and the marker
    # Add-UnassessedLicenceClaim writes (the first fix round: the guest review beside it says the licence is already included there).
    function script:New-CwBookedClaim {
        param([string[]]$Sku, [decimal]$Savings, [decimal]$Claimed)
        @{
            Tag = 'ZZ_CLAIM'; Category = 'Stub'; Tier = 1; Confidence = 'High'; Priority = 1; DependsOn = @()
            Evaluate = {
                param($ctx, $pr, $tenant)
                $r = [Recommendation]::new()
                $r.Tag = 'ZZ_CLAIM'; $r.Text = 'prior stub'; $r.Savings = $Savings; $r.Tier = 1; $r.Confidence = 'High'
                $r.Metadata.FlaggedSkus = [string[]]@($Sku)
                $r.Metadata.ClaimsUnassessedCost = $Claimed
                return $r
            }.GetNewClosure()
        }
    }
    # The set the clause is handed to build the SAME sentence the 125 card carries beside that stub.
    $cwBookedRec = [Recommendation]::new()
    $cwBookedRec.Tag = 'ZZ_CLAIM'; $cwBookedRec.Tier = 1; $cwBookedRec.Savings = 1568.04d; $cwBookedRec.Metadata.ClaimsUnassessedCost = [decimal]1092.00
    $script:cwBookedPriors = @{ ZZ_CLAIM = @($cwBookedRec) }
    $mixed = @('SPE_E3', $script:cwDyn)
    $only = @($script:cwDyn)
    # -- 010: the three cards that returned before the unpriced clause was built --
    foreach ($shape in @(@{ K = 'mixed'; Skus = $mixed }, @{ K = 'only'; Skus = $only })) {
        $c = New-CwCtx $shape.Skus; $c.IsAccountEnabled = $false; $c.IsLitigationHold = $true; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000
        New-CwCase "hold-$($shape.K)" '010-DisabledAccount.ps1' $c (New-CwTenant)
        $c = New-CwCtx $shape.Skus; $c.IsAccountEnabled = $false; $c.MailboxSizeMB = 2000
        New-CwCase "review-$($shape.K)" '010-DisabledAccount.ps1' $c (New-CwTenant -ExoUnverified)
        $c = New-CwCtx $shape.Skus; $c.IsAccountEnabled = $false; $c.IsSharedMailbox = $true; $c.MailboxType = 'SharedMailbox'; $c.MailboxSizeMB = 1000
        $c.MdoCoverageNonBuiltIn = $true; $c.MdoSharedDomainOk = $true; $c.MdoPolicyCoverage = 'Standard Preset'; $c.ODStorageMB = 5000
        New-CwCase "defender-$($shape.K)" '010-DisabledAccount.ps1' $c (New-CwTenant)
    }
    # -- 030: the zero-cost flat leg, on licences with no list price and on a recognised-free licence --
    foreach ($shape in @(@{ K = 'unpriced'; Skus = $only }, @{ K = 'free'; Skus = @('TEAMS_EXPLORATORY') })) {
        $c = New-CwCtx $shape.Skus; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.IsDormant = $false
        $c.DaysSinceAccountCreated = 400; $c.AccountCreatedDate = '2024-01-01'
        New-CwCase "never-$($shape.K)" '030-NeverSignedIn.ps1' $c (New-CwTenant)
    }
    # -- 135: the three states of the mail volume and a mailbox somebody uses (audit finding 29), and the same seats on a litigation hold (the hold note) --
    foreach ($shape in @(@{ K = 'positive'; Total = 150; Row = $true; Sent = 0; Read = 0 }, @{ K = 'zero'; Total = 0; Row = $true; Sent = 0; Read = 0 }, @{ K = 'norow'; Total = 0; Row = $false; Sent = 0; Read = 0 }, @{ K = 'used'; Total = 10; Row = $true; Sent = 3; Read = 65 })) {
        foreach ($variant in @(@{ Prefix = 'fwd'; Hold = $false }, @{ Prefix = 'fb'; Hold = $true })) {
            $c = New-CwCtx @('SPE_E3')
            $c.ForwardingTarget = 'ext@partner.example'; $c.ForwardingIsExternal = $true; $c.DeliverAndForward = $false
            $c.EmailIntensity = 'Low'; $c.EmailTotal = $shape.Total; $c.EmailSend = $shape.Sent; $c.EmailReceive = $shape.Total - $shape.Sent; $c.EmailRead = $shape.Read
            if ($variant.Hold) { $c.IsLitigationHold = $true; $c.MailboxSizeMB = 2000 }
            if ($shape.Row) { $c.Email = [PSCustomObject]@{ 'Send Count' = "$($shape.Sent)"; 'Receive Count' = "$($shape.Total - $shape.Sent)"; 'Read Count' = "$($shape.Read)" } } else { $c.MissingDataSources = [string[]]@('EmailActivity') }
            New-CwCase "$($variant.Prefix)-$($shape.K)" '135-ForwardingMailbox.ps1' $c (New-CwTenant)
        }
    }
    # -- 220: the three states of the SharePoint file count --
    foreach ($shape in @(@{ K = 'positive'; Viewed = 2; Row = $true }, @{ K = 'zero'; Viewed = 0; Row = $true }, @{ K = 'norow'; Viewed = 0; Row = $false })) {
        $c = New-CwCtx @('SPE_E3', 'VISIOONLINE_PLAN1'); $c.SPViewed = $shape.Viewed
        if ($shape.Row) { $c.SharePoint = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn } } else { $c.MissingDataSources = [string[]]@('SharePointActivity') }
        New-CwCase "visio-$($shape.K)" '220-VisioSeeded.ps1' $c (New-CwTenant)
    }
    # -- 280: LOW_EXCHANGE and LOW_TEAMS, positive and measured zero --
    foreach ($shape in @(@{ K = 'positive'; Sent = 3; Received = 4; Teams = 7 }, @{ K = 'zero'; Sent = 0; Received = 0; Teams = 0 })) {
        $c = New-CwCtx @('EXCHANGESTANDARD'); $c.HasTeamsEntitlement = $true
        $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }; $c.Teams = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $c.EmailIntensity = 'Low'; $c.TeamsIntensity = 'Low'
        $c.EmailSend = $shape.Sent; $c.EmailReceive = $shape.Received; $c.EmailTotal = $shape.Sent + $shape.Received; $c.TeamsTotal = $shape.Teams
        $c.HasAnyActivity = $true; $c.UsesDesktop = $true
        New-CwCase "obs-$($shape.K)" '280-UsageObservations.ps1' $c (New-CwTenant)
    }
    # -- 120: the email note, positive and measured zero --
    foreach ($shape in @(@{ K = 'positive'; Total = 30 }, @{ K = 'zero'; Total = 0 })) {
        $c = New-CwCtx @('EXCHANGEENTERPRISE'); $c.MailboxSizeMB = 3000
        $c.Mailbox = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }; $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $c.EmailIntensity = 'Low'; $c.EmailTotal = $shape.Total; $c.EmailSend = $shape.Total; $c.HasAnyActivity = $true
        New-CwCase "exo-$($shape.K)" '120-ExoRightSizing.ps1' $c (New-CwTenant)
    }

    # -- the budget cases: each card on its longest realistic shape, beside the same seat without the new wording --
    # 010 INACTIVE_HOLD. 'plain' is a hold with a 2 GB mailbox; 'long' adds 5 GB of OneDrive (the IMPORTANT callout) and a
    # measured 5.2 GB archive (its "Archive: 5.2 GB." bullet). priced = the seat's own licences; mixed = those plus a licence
    # with no list price; unpriced = the unpriced licence alone.
    function script:New-CwHoldCtx {
        param([string[]]$Skus, [hashtable]$Off = @{}, [switch]$Long)
        $c = New-CwCtx $Skus -Off $Off
        $c.IsAccountEnabled = $false; $c.IsLitigationHold = $true; $c.MailboxSizeMB = 2000
        if ($Long) { $c.ODStorageMB = 5000; $c.ArchiveSizeMB = 5300; $c.HasArchiveMailbox = $true }
        return $c
    }
    $qualifying = [ordered]@{ ent = @('SPE_E3'); p2 = @('EXCHANGEENTERPRISE'); p1eoa = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON'); bp = @('SPB') }
    foreach ($leg in $qualifying.Keys) {
        foreach ($shape in @('plain', 'long')) {
            foreach ($stack in @('priced', 'mixed')) {
                $skus = if ($stack -eq 'mixed') { @($qualifying[$leg]) + $script:cwDyn } else { @($qualifying[$leg]) }
                New-CwCase "hb-$leg-$shape-$stack" '010-DisabledAccount.ps1' (New-CwHoldCtx $skus -Long:($shape -eq 'long')) (New-CwTenant)
            }
        }
    }
    foreach ($shape in @('plain', 'long')) {
        foreach ($stack in @('priced', 'mixed', 'unpriced')) {
            $skus = switch ($stack) { 'priced' { @('EXCHANGESTANDARD') } 'mixed' { @('EXCHANGESTANDARD', $script:cwDyn) } 'unpriced' { @($script:cwDyn) } }
            New-CwCase "hb-generic-$shape-$stack" '010-DisabledAccount.ps1' (New-CwHoldCtx $skus -Long:($shape -eq 'long')) (New-CwTenant)
        }
        foreach ($stack in @('priced', 'mixed')) {
            $skus = if ($stack -eq 'mixed') { @('SPE_F1', $script:cwDyn) } else { @('SPE_F1') }
            New-CwCase "hb-fseries-$shape-$stack" '010-DisabledAccount.ps1' (New-CwHoldCtx $skus -Long:($shape -eq 'long')) (New-CwTenant)
        }
    }
    foreach ($stack in @('priced', 'mixed')) {
        $off = @{ EXCHANGEENTERPRISE = @('EXCHANGEENTERPRISE') }
        $skus = if ($stack -eq 'mixed') { @('EXCHANGEENTERPRISE', $script:cwDyn) } else { @('EXCHANGEENTERPRISE') }
        New-CwCase "hb-offmbx-long-$stack" '010-DisabledAccount.ps1' (New-CwHoldCtx $skus -Off $off -Long) (New-CwTenant -Off $off)
        $off = @{ SPB = @('EXCHANGE_ARCHIVE') }
        $skus = if ($stack -eq 'mixed') { @('SPB', $script:cwDyn) } else { @('SPB') }
        New-CwCase "hb-offarch-long-$stack" '010-DisabledAccount.ps1' (New-CwHoldCtx $skus -Off $off -Long) (New-CwTenant -Off $off)
    }
    # 010 DISABLED_ACCOUNT_REVIEW and the Defender-scoped card: every note and callout on (MDO scope not evaluated, 5 GB
    # of OneDrive, a measured archive, the sign-in-name note).
    foreach ($stack in @('priced', 'mixed', 'unpriced')) {
        $skus = switch ($stack) { 'priced' { @('SPE_E3') } 'mixed' { @('SPE_E3', $script:cwDyn) } 'unpriced' { @($script:cwDyn) } }
        $c = New-CwCtx $skus; $c.IsAccountEnabled = $false; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000; $c.ArchiveSizeMB = 5300; $c.HasArchiveMailbox = $true
        New-CwCase "rb-$stack" '010-DisabledAccount.ps1' $c (New-CwTenant -ExoUnverified -MdoUnchecked)
        $c = New-CwCtx $skus; $c.IsAccountEnabled = $false; $c.IsSharedMailbox = $true; $c.MailboxType = 'SharedMailbox'; $c.MailboxSizeMB = 1000
        $c.MdoCoverageNonBuiltIn = $true; $c.MdoSharedDomainOk = $true; $c.MdoPolicyCoverage = 'Standard Preset'; $c.ODStorageMB = 5000
        $c.MdoUpnNote = " Note: This mailbox's sign-in name uses the contoso.com domain, but its primary email address (@fabrikam.com) is covered by MDO policies."
        New-CwCase "db-$stack" '010-DisabledAccount.ps1' $c (New-CwTenant)
    }
    # 010's standard card, claimed licence: Microsoft 365 E3 against Microsoft 365 E3 + a PRICED Dynamics licence, every note on (MDO scope not evaluated,
    # a Conditional Access policy in scope, OneDrive data, a measured archive).
    foreach ($variant in @(@{ K = 'cl-da-ctl'; Skus = @('SPE_E3') }, @{ K = 'cl-da'; Skus = @('SPE_E3', $script:cwDynP) })) {
        $c = New-CwCtx $variant.Skus; $c.IsAccountEnabled = $false; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000; $c.ArchiveSizeMB = 5300; $c.HasArchiveMailbox = $true
        $c.CaPolicies = 'Require MFA for all users'
        New-CwCase $variant.K '010-DisabledAccount.ps1' $c (New-CwTenant -MdoUnchecked)
    }
    # 030's flat leg with the hold note, the data note, the Teams-device caveat and the archive fact all on.
    foreach ($shape in @(@{ K = 'unpriced'; Skus = $only }, @{ K = 'free'; Skus = @('TEAMS_EXPLORATORY') })) {
        $c = New-CwCtx $shape.Skus; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.IsDormant = $false
        $c.DaysSinceAccountCreated = 400; $c.AccountCreatedDate = '2024-01-01'
        $c.IsLitigationHold = $true; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000; $c.ArchiveSizeMB = 5300; $c.HasTeamsEntitlement = $true
        $t = New-CwTenant
        $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData')
        New-CwCase "nb-$($shape.K)" '030-NeverSignedIn.ps1' $c $t
    }

    # -- the class rule of 2026-10-12: the same cards with a PRICED Dynamics 365 licence beside the seat, each against its priced twin --
    foreach ($leg in $qualifying.Keys) {
        foreach ($shape in @('plain', 'long')) {
            New-CwCase "ua-hb-$leg-$shape" '010-DisabledAccount.ps1' (New-CwHoldCtx (@($qualifying[$leg]) + $script:cwDynP) -Long:($shape -eq 'long')) (New-CwTenant)
        }
    }
    foreach ($shape in @('plain', 'long')) {
        New-CwCase "ua-hb-generic-$shape" '010-DisabledAccount.ps1' (New-CwHoldCtx @($script:cwDynP) -Long:($shape -eq 'long')) (New-CwTenant)
    }
    $uaSuite = @('SPE_E3', $script:cwDynP)
    $c = New-CwCtx $uaSuite; $c.IsAccountEnabled = $false; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000; $c.ArchiveSizeMB = 5300; $c.HasArchiveMailbox = $true
    New-CwCase 'ua-rb' '010-DisabledAccount.ps1' $c (New-CwTenant -ExoUnverified -MdoUnchecked)
    $c = New-CwCtx $uaSuite; $c.IsAccountEnabled = $false; $c.IsSharedMailbox = $true; $c.MailboxType = 'SharedMailbox'; $c.MailboxSizeMB = 1000
    $c.MdoCoverageNonBuiltIn = $true; $c.MdoSharedDomainOk = $true; $c.MdoPolicyCoverage = 'Standard Preset'; $c.ODStorageMB = 5000
    $c.MdoUpnNote = " Note: This mailbox's sign-in name uses the contoso.com domain, but its primary email address (@fabrikam.com) is covered by MDO policies."
    New-CwCase 'ua-db' '010-DisabledAccount.ps1' $c (New-CwTenant)
    foreach ($shape in @(@{ K = 'never'; Skus = @($script:cwDynP) })) {
        $c = New-CwCtx $shape.Skus; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.IsDormant = $false
        $c.DaysSinceAccountCreated = 400; $c.AccountCreatedDate = '2024-01-01'
        New-CwCase "ua-$($shape.K)" '030-NeverSignedIn.ps1' $c (New-CwTenant)
    }
    $c = New-CwCtx @($script:cwDynP); $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.IsDormant = $false
    $c.DaysSinceAccountCreated = 400; $c.AccountCreatedDate = '2024-01-01'
    $c.IsLitigationHold = $true; $c.MailboxSizeMB = 2000; $c.ODStorageMB = 5000; $c.ArchiveSizeMB = 5300; $c.HasTeamsEntitlement = $true
    $t = New-CwTenant
    $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData')
    New-CwCase 'ua-nb' '030-NeverSignedIn.ps1' $c $t
    # 091 and 275: a Tier-1 reclaim of the only assessable licence, with and without the licence beside it
    foreach ($variant in @(@{ K = 'ua-teams-ctl'; Skus = @('Microsoft_Teams_Enterprise_New') }, @{ K = 'ua-teams'; Skus = @('Microsoft_Teams_Enterprise_New', $script:cwDynP) })) {
        $c = New-CwCtx $variant.Skus
        New-CwCase $variant.K '091-TeamsStandaloneShelfware.ps1' $c (New-CwTenant)
    }
    foreach ($variant in @(@{ K = 'ua-exo-ctl'; Skus = @('EXCHANGESTANDARD') }, @{ K = 'ua-exo'; Skus = @('EXCHANGESTANDARD', $script:cwDynP) })) {
        $c = New-CwCtx $variant.Skus; $c.EmailTotal = 0; $c.EmailRead = 0
        New-CwCase $variant.K '275-StandaloneExoShelfware.ps1' $c (New-CwTenant)
    }
    # 160: a room holding a Teams Rooms licence and a suite
    foreach ($variant in @(@{ K = 'ua-room-ctl'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E3') }, @{ K = 'ua-room'; Skus = @('Microsoft_Teams_Rooms_Pro', 'SPE_E3', $script:cwDynP) })) {
        $c = New-CwCtx $variant.Skus; $c.IsRoomOrEquipment = $true; $c.MailboxType = 'RoomMailbox'
        New-CwCase $variant.K '160-RoomEquipment.ps1' $c (New-CwTenant)
    }
    # 125: a guest whose only licence is the Dynamics one, against a guest whose only licence is free
    foreach ($variant in @(@{ K = 'ua-guest'; Skus = @($script:cwDynP) }, @{ K = 'ua-guest-unpriced'; Skus = @($script:cwDyn) }, @{ K = 'ua-guest-free'; Skus = @('FLOW_FREE') })) {
        $c = New-CwCtx $variant.Skus; $c.IsGuest = $true; $c.UserType = 'Guest'
        New-CwCase $variant.K '125-GuestReview.ps1' $c (New-CwTenant)
    }

    # -- the booked cards of 030, 040 and 125 (owner decision 2026-10-12): Microsoft 365 E3 + a PRICED Dynamics 365 licence (bk-<arm>) against the SAME seat
    #    without it (bk-<arm>-ctl). The longest realistic shape of each card: the hold, OneDrive data and a measured archive on a flat card, OneDrive data on a
    #    conversion card (which needs the mailbox NOT on hold), and the Teams-device report not collected, so the Teams-client caveat is a sentence too.
    function script:New-CwTenantNoTeamsDevice {
        $t = New-CwTenant
        $t.AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData')
        return $t
    }
    function script:New-CwNeverCtx {
        param([string[]]$Skus, [hashtable]$Set = @{})
        $c = New-CwCtx $Skus; $c.LastSignIn = ''; $c.DaysSinceSignIn = ''; $c.IsDormant = $false
        $c.DaysSinceAccountCreated = 400; $c.AccountCreatedDate = '2024-01-01'; $c.HasTeamsEntitlement = $true
        foreach ($k in $Set.Keys) { $c.$k = $Set[$k] }
        return $c
    }
    function script:New-CwDormantCtx {
        param([string[]]$Skus, [hashtable]$Set = @{})
        $c = New-CwCtx $Skus; $c.IsDormant = $true; $c.LastSignIn = '2025-01-01'; $c.DaysSinceSignIn = 200
        foreach ($k in $Set.Keys) { $c.$k = $Set[$k] }
        return $c
    }
    function script:New-CwGuestCtx {
        param([string[]]$Skus, [hashtable]$Set = @{})
        $c = New-CwCtx $Skus; $c.IsGuest = $true; $c.UserType = 'Guest'
        foreach ($k in $Set.Keys) { $c.$k = $Set[$k] }
        return $c
    }
    $bkHoldData = @{ IsLitigationHold = $true; MailboxSizeMB = 2000; ODStorageMB = 5000; ArchiveSizeMB = 5300 }
    $bkConv = @{ EmailSend = 0; EmailReceive = 500; EmailTotal = 500; MailboxSizeMB = 2000; ODStorageMB = 5000 }
    $bkConvBig = @{ EmailSend = 0; EmailReceive = 500; EmailTotal = 500; MailboxSizeMB = 60000; ODStorageMB = 5000 }
    $bkMdo = @{ MdoCoverageNonBuiltIn = $true; MdoPolicyCoverage = 'Standard Preset' }
    $bkAuto = @{ NiSignatureVerdict = 'Automation'; NiEvidence = " Non-interactive sign-in log (last 30 days): 120 events, 1 distinct application (Contoso App), 0% from a registered device. This pattern -- steady traffic, a narrow application set, and no registered device -- is consistent with unattended automation rather than a user's device." }
    foreach ($variant in @(@{ Sfx = '-ctl'; Skus = @('SPE_E3') }, @{ Sfx = ''; Skus = @('SPE_E3', $script:cwDynP) })) {
        $bkSkus = [string[]]$variant.Skus; $bk = $variant.Sfx
        # 030-NeverSignedIn
        New-CwCase "bk-never$bk" '030-NeverSignedIn.ps1' (New-CwNeverCtx $bkSkus $bkHoldData) (New-CwTenantNoTeamsDevice)
        New-CwCase "bk-never-auto$bk" '030-NeverSignedIn.ps1' (New-CwNeverCtx $bkSkus ($bkHoldData + $bkAuto)) (New-CwTenantNoTeamsDevice)
        New-CwCase "bk-never-svc$bk" '030-NeverSignedIn.ps1' (New-CwNeverCtx $bkSkus ($bkHoldData + @{ UPN = 'svc_app@contoso.com' })) (New-CwTenantNoTeamsDevice)
        New-CwCase "bk-never-conv$bk" '030-NeverSignedIn.ps1' (New-CwNeverCtx $bkSkus $bkConv) (New-CwTenantNoTeamsDevice)
        New-CwCase "bk-never-mdo$bk" '030-NeverSignedIn.ps1' (New-CwNeverCtx $bkSkus ($bkConv + $bkMdo)) (New-CwTenantNoTeamsDevice)
        New-CwCase "bk-never-blk$bk" '030-NeverSignedIn.ps1' (New-CwNeverCtx $bkSkus $bkConvBig) (New-CwTenantNoTeamsDevice)
        # 040-Dormant
        New-CwCase "bk-dorm$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus $bkHoldData) (New-CwTenant)
        New-CwCase "bk-dorm-auto$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus ($bkHoldData + $bkAuto + @{ ODTotal = 5; HasAnyActivity = $true })) (New-CwTenant)
        New-CwCase "bk-dorm-ni$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus ($bkHoldData + @{ HasRecentNonInteractive = $true; DaysSinceNonInteractive = 3; LastNonInteractiveSignIn = '2026-10-09' })) (New-CwTenant)
        New-CwCase "bk-dorm-svc$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus ($bkHoldData + @{ UPN = 'svc_app@contoso.com' })) (New-CwTenant)
        New-CwCase "bk-dorm-admin$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus ($bkHoldData + @{ IsAdmin = $true; AdminRoles = 'Global Administrator'; AdminRolesDisplay = 'Global Administrator' })) (New-CwTenant)
        New-CwCase "bk-dorm-conv$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus $bkConv) (New-CwTenant)
        New-CwCase "bk-dorm-mdo$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus ($bkConv + $bkMdo)) (New-CwTenant)
        New-CwCase "bk-dorm-blk$bk" '040-Dormant.ps1' (New-CwDormantCtx $bkSkus $bkConvBig) (New-CwTenant)
    }
    # 125-GuestReview: the stack of the card (the covered-outright card is a Microsoft 365 E3-less seat: Office 365 E3 supplies no Entra ID P1, so a
    # Conditional Access policy is a dependency nothing on the seat answers; the increment card needs a prior claim on Power BI Pro).
    foreach ($variant in @(@{ Sfx = '-ctl'; Dyn = @() }, @{ Sfx = ''; Dyn = @($script:cwDynP) })) {
        $bk = $variant.Sfx; $bkDyn = [string[]]$variant.Dyn
        $guestData = @{ MailboxSizeMB = 2000; ODStorageMB = 5000 }
        New-CwCase "bk-guest-nodep$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('SPE_E3') + $bkDyn)) @{ ODStorageMB = 5000; MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }) (New-CwTenant)
        New-CwCase "bk-guest-swap$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('SPE_E3') + $bkDyn)) $guestData) (New-CwTenant)
        New-CwCase "bk-guest-inc$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('SPE_E3', 'POWER_BI_PRO') + $bkDyn)) $guestData) (New-CwTenant) -Stubs @(New-CwClaim -Sku 'POWER_BI_PRO')
        New-CwCase "bk-guest-cov$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('ENTERPRISEPACK') + $bkDyn)) @{ CaPolicies = 'Require MFA'; MatchedScopedCaPolicy = $true; MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null; ODStorageMB = 5000 }) (New-CwTenant)
        # The Savings-0 cards that speak of every license: Office 365 E1 with a 60 GB mailbox beside a separate assessment of 33.84 a year (the whole
        # route frees 21.60, so the increment comes to nothing), and a guest with no dependency beside a Tier-1 removal of the whole stack.
        New-CwCase "bk-guest-incz$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('STANDARDPACK') + $bkDyn)) @{ MailboxSizeMB = 60000; ODStorageMB = 5000 }) (New-CwTenant) -Stubs @(New-CwClaim -Sku 'STANDARDPACK' -Savings 33.84)
        New-CwCase "bk-guest-claimed$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('SPE_E3') + $bkDyn)) @{ ODStorageMB = 5000; MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }) (New-CwTenant) -Stubs @(New-CwClaim -Sku 'SPE_E3' -Savings 476.04 -Tier 1)
        # ... and beside a prior that BOOKS the Dynamics licence too (030 / 040 / 010): the card says the licence is already included there. The twin is the
        # same seat without the licence, beside the prior that claims the stack alone.
        $bookedStub = if ($bkDyn.Count -gt 0) { New-CwBookedClaim -Sku ([string[]](@('SPE_E3') + $bkDyn)) -Savings 1568.04 -Claimed 1092.00 } else { New-CwClaim -Sku 'SPE_E3' -Savings 476.04 -Tier 1 }
        New-CwCase "bk-guest-booked$bk" '125-GuestReview.ps1' (New-CwGuestCtx ([string[]](@('SPE_E3') + $bkDyn)) @{ ODStorageMB = 5000; MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }) (New-CwTenant) -Stubs @($bookedStub)
    }

    # -- audit-log PR 2, Task 3: 130 and 135 read the human-use builder, which now names the audit log's counts as ONE item (last, after Office on the web, Cloud PC hours
    #    and Power BI). Every case is the REAL Evaluate output: the context is stamped by the real Set-AuditLogContextFields from a tenant that carries the audit-log keys,
    #    the scenario file runs alone, and the row is the one Build-UserRow writes. al-lsa-web / al-fwd-*-web are the twins WITHOUT the audit log (Office on the web is
    #    the item that was already there); -1c / -2c / -5c are one, two and five legs on a complete read, -1p / -2p / -5p the same on a partial one (63 of the 90 days).
    function script:New-CwAuditTenant {
        param($AuditProfile = @{}, [switch]$Partial, [string[]]$Confirmed = @('powerapps', 'flow', 'copilot'), [switch]$Coverage, [switch]$ExoUnverified, [switch]$AppsUnmeasured, [int]$DaysRead = 0)
        $t = New-CwTenant -ExoUnverified:$ExoUnverified
        if ($AppsUnmeasured) { $t.AvailableData = @($t.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' }) }
        # -DaysRead overrides the 63 days of a partial read (Task 5's one-day read, the longest window phrase the collector can produce)
        $days = if ($DaysRead -gt 0) { $DaysRead } elseif ($Partial) { 63 } else { 90 }
        $family = { @{ Loaded = $true; Complete = (-not $Partial); PipelineObserved = $true; DaysRead = $days; RecordCount = 1 } }
        $t['AuditLogLoaded'] = $true
        $t['AuditLogComplete'] = (-not $Partial)
        $t['AuditLogWindowDays'] = 90
        $t['AuditLogDaysRead'] = $days
        $t['AuditLogProfile'] = $AuditProfile
        $t['AuditLogFamilies'] = @{ powerapps = (& $family); flow = (& $family); copilot = (& $family) }
        $t['AuditLogIngestionEnabled'] = $true
        $t['AuditLogCoverageConfirmed'] = [bool]$Coverage
        $t['AuditLogConfirmedFamilies'] = [string[]]@($Confirmed)
        return $t
    }
    # 130's seat: Microsoft 365 E3 read through POP3 only (the grid's exLegacy shape), optionally with Office on the web.
    function script:New-CwLegacySeat {
        param([string[]]$Web = @())
        $c = New-CwCtx @('SPE_E3')
        $c.EmailApp = [PSCustomObject]@{ 'POP3 App' = 'True' }; $c.EmailClientsStr = 'POP3'
        $c.HasTeamsEntitlement = $false
        $c.EmailSend = 50; $c.EmailReceive = 100; $c.EmailTotal = 150; $c.EmailIntensity = 'Low'; $c.HasAnyActivity = $true
        $c.Mailbox = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }; $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        if ($Web.Count -gt 0) { $c.UsesWeb = $true; $c.M365App = $true; $c.WebApps = [string[]]$Web }
        return $c
    }
    # 135's seat: forwards all mail to an external address; -Arm dormant (no sign-in for 200 days) or low (low mail), optionally with Office on the web.
    function script:New-CwForwardSeat {
        param([ValidateSet('dormant', 'low')] [string]$Arm, [string[]]$Web = @())
        $c = New-CwCtx @('SPE_E3')
        $c.ForwardingTarget = 'ext@partner.example'; $c.ForwardingIsExternal = $true; $c.DeliverAndForward = $false
        $c.EmailIntensity = 'Low'; $c.EmailTotal = 150; $c.EmailReceive = 150
        $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn; 'Send Count' = '0'; 'Receive Count' = '150'; 'Read Count' = '0' }
        if ($Arm -eq 'dormant') { $c.IsDormant = $true; $c.LastSignIn = '2025-01-01'; $c.DaysSinceSignIn = 200 }
        if ($Web.Count -gt 0) { $c.UsesWeb = $true; $c.M365App = $true; $c.WebApps = [string[]]$Web }
        return $c
    }
    function script:New-CwAuditCase {
        param([string]$Name, [string]$ScenarioFile, [UserContext]$Ctx, [hashtable]$Tenant)
        Set-AuditLogContextFields -Ctx $Ctx -Upn $script:cwUpn -Tenant $Tenant
        New-CwCase $Name $ScenarioFile $Ctx $Tenant
    }
    $alOne = @{ $script:cwUpn = @{ AppLaunches = 3; AppsDistinct = 1 } }
    $alTwo = @{ $script:cwUpn = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2 } }
    # $alFive stamps FIVE counts; since 2026-10-25 the 4 agent interactions among them are Copilot Studio's and held (never read), so every card built from it names the other four.
    $alFive = @{ $script:cwUpn = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true } }
    # 130 with Office on the web: the twin without the audit log, then one, two and five counts (four named), complete and partial.
    New-CwAuditCase 'al-lsa-web' '130-LegacyServiceAccount.ps1' (New-CwLegacySeat -Web @('Word')) (New-CwTenant)
    foreach ($leg in @(@{ K = '1'; Entry = $alOne }, @{ K = '2'; Entry = $alTwo }, @{ K = '5'; Entry = $alFive })) {
        foreach ($win in @(@{ K = 'c'; Partial = $false }, @{ K = 'p'; Partial = $true })) {
            New-CwAuditCase "al-lsa-web-$($leg.K)$($win.K)" '130-LegacyServiceAccount.ps1' (New-CwLegacySeat -Web @('Word')) (New-CwAuditTenant -AuditProfile $leg.Entry -Partial:([bool]$win.Partial))
        }
    }
    # 130 on a seat that books on master (no web use): the booked card, and the same seat with an UNCONFIRMED launch (the value stamped, nothing read).
    New-CwAuditCase 'al-lsa-plain' '130-LegacyServiceAccount.ps1' (New-CwLegacySeat) (New-CwTenant)
    New-CwAuditCase 'al-lsa-unc' '130-LegacyServiceAccount.ps1' (New-CwLegacySeat) (New-CwAuditTenant -AuditProfile $alOne -Confirmed @())
    # 135, the dormant arm and the low-mail arm: the booked card, the unconfirmed twin, the Office on the web twin, and one leg on a complete and a partial read.
    foreach ($arm in @('dormant', 'low')) {
        New-CwAuditCase "al-fwd-$arm" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm $arm) (New-CwTenant)
        New-CwAuditCase "al-fwd-$arm-unc" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm $arm) (New-CwAuditTenant -AuditProfile $alOne -Confirmed @())
        New-CwAuditCase "al-fwd-$arm-web" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm $arm -Web @('Word')) (New-CwTenant)
        New-CwAuditCase "al-fwd-$arm-1c" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm $arm) (New-CwAuditTenant -AuditProfile $alOne)
        New-CwAuditCase "al-fwd-$arm-1p" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm $arm) (New-CwAuditTenant -AuditProfile $alOne -Partial)
    }
    # 135's low-mail arm with two and with five audit-log legs, on a complete and on a partial read (its evidence sentence is split like 130's, so the list is a bullet of its own).
    foreach ($leg in @(@{ K = '2'; Entry = $alTwo }, @{ K = '5'; Entry = $alFive })) {
        foreach ($win in @(@{ K = 'c'; Partial = $false }, @{ K = 'p'; Partial = $true })) {
            New-CwAuditCase "al-fwd-low-$($leg.K)$($win.K)" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm low) (New-CwAuditTenant -AuditProfile $leg.Entry -Partial:([bool]$win.Partial))
        }
    }
    # The legs that were there BEFORE the audit log, at their widest the fixtures allow and with no audit-log leg at all: Teams, OneDrive and SharePoint counts of three and four
    # digits, and the web item with every app the Microsoft 365 apps report can name (Outlook is left out of it). -wider adds Cloud PC connected hours and Power BI report views.
    $lowWide = New-CwForwardSeat -Arm low -Web @('Outlook', 'Word', 'Excel', 'PowerPoint', 'OneNote')
    $lowWide.TeamsTotal = 1234; $lowWide.ODTotal = 567; $lowWide.SPTotal = 89
    New-CwAuditCase 'al-fwd-low-wide' '135-ForwardingMailbox.ps1' $lowWide (New-CwTenant)
    $lowWider = New-CwForwardSeat -Arm low -Web @('Outlook', 'Word', 'Excel', 'PowerPoint', 'OneNote')
    $lowWider.TeamsTotal = 1234; $lowWider.ODTotal = 567; $lowWider.SPTotal = 89
    $lowWider.CpcUsageHours = 12.5; $lowWider.PbiRole = 'Viewer'; $lowWider.PbiEventCount = 345
    $lowWiderTenant = New-CwTenant
    $lowWiderTenant['PbiActivityWindowDays'] = 27
    New-CwAuditCase 'al-fwd-low-wider' '135-ForwardingMailbox.ps1' $lowWider $lowWiderTenant

    # -- audit-log PR 2, Task 4: 050's Power Platform note in every state, on the flat removal (pp-rem-*) and on the right-size arm (pp-rs-*), against the unread twin; and 170's activity sentence with the
    #    audit item. Every case is the REAL Evaluate output through Build-UserRow, the context stamped by the real Set-AuditLogContextFields. pp-<arm>-unread is the seat on a tenant with no audit keys
    #    (today's card); -unc is the real state today (the log loaded and the coverage stated, no family confirmed) and must render that card exactly; -obs is every family confirmed with no coverage
    #    statement (an observed zero), -obsp the same read incompletely (63 of the 90 days) with the coverage stated, -meas every family confirmed and the coverage stated (a measured zero).
    function script:New-CwNoActSeat {
        param([ValidateSet('removal', 'rightsize')] [string]$Arm)
        $c = New-CwCtx @('SPE_E3', 'POWERAPPS_PER_USER')
        if ($Arm -eq 'removal') { $c.DaysSinceSignIn = 200; $c.LastSignIn = '2025-01-01' } else { $c.DaysSinceSignIn = 15; $c.LastSignIn = '2025-03-16' }
        return $c
    }
    $quietEntry = @{ $script:cwUpn = @{} }
    foreach ($ppSeat in @(@{ K = 'rem'; Arm = 'removal' }, @{ K = 'rs'; Arm = 'rightsize' })) {
        New-CwAuditCase "pp-$($ppSeat.K)-unread" '050-NoActivity.ps1' (New-CwNoActSeat $ppSeat.Arm) (New-CwTenant)
        New-CwAuditCase "pp-$($ppSeat.K)-unc" '050-NoActivity.ps1' (New-CwNoActSeat $ppSeat.Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Confirmed @() -Coverage)
        New-CwAuditCase "pp-$($ppSeat.K)-obs" '050-NoActivity.ps1' (New-CwNoActSeat $ppSeat.Arm) (New-CwAuditTenant -AuditProfile $quietEntry)
        New-CwAuditCase "pp-$($ppSeat.K)-obsp" '050-NoActivity.ps1' (New-CwNoActSeat $ppSeat.Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage)
        New-CwAuditCase "pp-$($ppSeat.K)-meas" '050-NoActivity.ps1' (New-CwNoActSeat $ppSeat.Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Coverage)
    }
    # 170's storage seat: Microsoft 365 E3 with a 15 GB mailbox; -OdSync adds the OneDrive client's sync traffic and nothing else (the true sync-only seat), -Reads a mail reader, -Wide every counter
    # just under its Low bar (49 emails, 99 reads, 19 Teams actions, 9 OneDrive and 9 SharePoint actions): the longest activity sentence the card can carry before the audit log.
    function script:New-CwStorageSeat {
        param([switch]$OdSync, [int]$Reads = 0, [switch]$Wide)
        $c = New-CwCtx @('SPE_E3')
        $c.MailboxSizeMB = 15360
        if ($OdSync) { $c.ODSynced = 5; $c.ODTotal = 5; $c.HasAnyActivity = $true }
        if ($Reads -gt 0) { $c.EmailRead = $Reads }
        if ($Wide) { $c.EmailSend = 20; $c.EmailReceive = 29; $c.EmailTotal = 49; $c.EmailRead = 99; $c.TeamsTotal = 19; $c.ODSynced = 5; $c.ODTotal = 9; $c.SPTotal = 9; $c.HasAnyActivity = $true }
        return $c
    }
    New-CwAuditCase 'al170-sync' '170-StorageWarnings.ps1' (New-CwStorageSeat -OdSync) (New-CwTenant)
    New-CwAuditCase 'al170-sync-unc' '170-StorageWarnings.ps1' (New-CwStorageSeat -OdSync) (New-CwAuditTenant -AuditProfile $alOne -Confirmed @())
    New-CwAuditCase 'al170-sync-1c' '170-StorageWarnings.ps1' (New-CwStorageSeat -OdSync) (New-CwAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'al170-sync-1p' '170-StorageWarnings.ps1' (New-CwStorageSeat -OdSync) (New-CwAuditTenant -AuditProfile $alOne -Partial)
    New-CwAuditCase 'al170-reads' '170-StorageWarnings.ps1' (New-CwStorageSeat -Reads 25) (New-CwTenant)
    New-CwAuditCase 'al170-only-1c' '170-StorageWarnings.ps1' (New-CwStorageSeat) (New-CwAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'al170-only-2p' '170-StorageWarnings.ps1' (New-CwStorageSeat) (New-CwAuditTenant -AuditProfile $alTwo -Partial)
    New-CwAuditCase 'al170-only-5c' '170-StorageWarnings.ps1' (New-CwStorageSeat) (New-CwAuditTenant -AuditProfile $alFive)
    New-CwAuditCase 'al170-only-5p' '170-StorageWarnings.ps1' (New-CwStorageSeat) (New-CwAuditTenant -AuditProfile $alFive -Partial)
    New-CwAuditCase 'al170-wide' '170-StorageWarnings.ps1' (New-CwStorageSeat -Wide) (New-CwTenant)
    New-CwAuditCase 'al170-wide-5p' '170-StorageWarnings.ps1' (New-CwStorageSeat -Wide) (New-CwAuditTenant -AuditProfile $alFive -Partial)

    # -- audit-log PR 2, Task 5: the F1 sentences of 080 and 081 in every state, and the F3 card a confirmed launch sends the seat to (owner decision D2). Every case is the REAL Evaluate output
    #    through Build-UserRow, the context stamped by the real Set-AuditLogContextFields. The seat is the grid's f1Fit shape (web apps alone, no mail, OneDrive or SharePoint, a mailbox under 5 MB).
    #    -unread is the seat on a tenant with no audit keys (today's card); -unc is the real state today (the log loaded and the coverage stated, no family confirmed) and must render that card exactly;
    #    -obs is every family confirmed with no coverage statement (an observed zero), -obsp the same read incompletely (63 of the 90 days) with the coverage stated, -meas every family confirmed
    #    and the coverage stated (a measured zero); -pos is a confirmed launch (the F3 card) and -mail the same seat reading its mail on a tenant with no audit keys (the F3 card master writes,
    #    BF-063). f1-080 is a Microsoft 365 E3 seat; f1-080m the same with the Defender for Office 365 netting on; f1-081b / f1-081h / f1-081x are a Business Basic seat on 081's booked arm, its
    #    unverified-hold arm (Exchange Online unread) and its hedge (the Microsoft 365 Apps usage report not collected).
    function script:New-CwF1Seat {
        param([string[]]$Skus, [int]$MailReads = 0, [switch]$MdoScope)
        $c = New-CwCtx $Skus
        $c.MailboxSizeMB = 1
        $c.UsesWeb = $true; $c.M365App = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }; $c.HasAnyActivity = $true
        $c.EmailTotal = 0; $c.EmailRead = $MailReads; $c.ODTotal = 0; $c.SPTotal = 0
        # Card 265 reads a measured zero and the stored mail size before it moves a mailbox to F1 (owner, 2026-12-14).
        $c.Email = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn; 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = "$MailReads" }; $c.OneDrive = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn }
        $c.Mailbox = [PSCustomObject]@{ 'User Principal Name' = $script:cwUpn; 'Storage Used (Byte)' = '1048576' }
        if ($MdoScope) { $c.MdoCoverageNonBuiltIn = $true; $c.MdoPolicyCoverage = 'Standard Preset' }
        return $c
    }
    $f1Arms = @(
        @{ Key = 'f1-080'; File = '080-FrontlinePipeline.ps1'; Skus = @('SPE_E3'); Mdo = $false; Exo = $false; Apps = $false }
        @{ Key = 'f1-080m'; File = '080-FrontlinePipeline.ps1'; Skus = @('SPE_E3'); Mdo = $true; Exo = $false; Apps = $false }
        @{ Key = 'f1-081b'; File = '081-BusinessToFrontline.ps1'; Skus = @('O365_BUSINESS_ESSENTIALS'); Mdo = $false; Exo = $false; Apps = $false }
        @{ Key = 'f1-081h'; File = '081-BusinessToFrontline.ps1'; Skus = @('O365_BUSINESS_ESSENTIALS'); Mdo = $false; Exo = $true; Apps = $false }
        @{ Key = 'f1-081x'; File = '081-BusinessToFrontline.ps1'; Skus = @('O365_BUSINESS_ESSENTIALS'); Mdo = $false; Exo = $false; Apps = $true }
    )
    foreach ($f1Arm in $f1Arms) {
        $armSwitches = @{ ExoUnverified = $f1Arm.Exo; AppsUnmeasured = $f1Arm.Apps }
        $seatSwitches = @{ MdoScope = $f1Arm.Mdo }
        $unreadTenant = New-CwTenant -ExoUnverified:$f1Arm.Exo
        if ($f1Arm.Apps) { $unreadTenant.AvailableData = @($unreadTenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' }) }
        New-CwAuditCase "$($f1Arm.Key)-unread" $f1Arm.File (New-CwF1Seat $f1Arm.Skus @seatSwitches) $unreadTenant
        New-CwAuditCase "$($f1Arm.Key)-unc" $f1Arm.File (New-CwF1Seat $f1Arm.Skus @seatSwitches) (New-CwAuditTenant -AuditProfile $quietEntry -Confirmed @() -Coverage @armSwitches)
        New-CwAuditCase "$($f1Arm.Key)-obs" $f1Arm.File (New-CwF1Seat $f1Arm.Skus @seatSwitches) (New-CwAuditTenant -AuditProfile $quietEntry @armSwitches)
        New-CwAuditCase "$($f1Arm.Key)-obsp" $f1Arm.File (New-CwF1Seat $f1Arm.Skus @seatSwitches) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage @armSwitches)
        New-CwAuditCase "$($f1Arm.Key)-obs1" $f1Arm.File (New-CwF1Seat $f1Arm.Skus @seatSwitches) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage -DaysRead 1 @armSwitches)
        New-CwAuditCase "$($f1Arm.Key)-meas" $f1Arm.File (New-CwF1Seat $f1Arm.Skus @seatSwitches) (New-CwAuditTenant -AuditProfile $quietEntry -Coverage @armSwitches)
        if (-not $f1Arm.Mdo) {
            New-CwAuditCase "$($f1Arm.Key)-pos" $f1Arm.File (New-CwF1Seat $f1Arm.Skus) (New-CwAuditTenant -AuditProfile $alOne @armSwitches)
            $mailTenant = New-CwTenant -ExoUnverified:$f1Arm.Exo
            if ($f1Arm.Apps) { $mailTenant.AvailableData = @($mailTenant.AvailableData | Where-Object { $_ -ne 'M365AppUsageData' }) }
            New-CwAuditCase "$($f1Arm.Key)-mail" $f1Arm.File (New-CwF1Seat $f1Arm.Skus -MailReads 25) $mailTenant
        }
    }

    # -- audit-log PR 2, Task 6: 265's note in every state, and the card a confirmed Power Apps launch or flow authoring event leaves at Savings 0. Every case is the REAL Evaluate output through
    #    Build-UserRow, the context stamped by the real Set-AuditLogContextFields. The seat is a Microsoft 365 F3 holder on the grid's f1Fit shape (web apps alone, no mail, no OneDrive, no SharePoint, a
    #    mailbox under 5 MB). f3-265-unread is the seat on a tenant with no audit keys (today's card); -unc is the real state today (the log loaded and the coverage stated, no family confirmed) and must
    #    render that card exactly; -obs is every family confirmed with no coverage statement (an observed zero), -obsp the same read incompletely (63 of the 90 days) with the coverage stated, -obs1 a
    #    read of ONE day, -meas every family confirmed and the coverage stated (a measured zero). -pos is a confirmed launch, -posf a confirmed flow authoring event alone, -posb both, -posp a launch from
    #    a partial read. -sp / -hold / -none are the SharePoint, the confirmed-hold and the no-activity-at-all arms of master's card, and their -pos twins the same seat beside a confirmed launch;
    #    -wide / -wide-pos the longest realistic shape (SharePoint, Teams chat, two legs from a partial read); -none-agent the no-activity seat beside a confirmed agent interaction (every family confirmed, no
    #    coverage statement: the grid's copilot-family shape) and -none-agent-unc its twin with nothing confirmed, which must render master's card exactly. Since 2026-10-25 that agent interaction is Copilot Studio's and held,
    #    so -none-agent renders what -none-obs renders (the same seat on the same tenant with a quiet entry); -none-copilot / -none-copilot-unc are the same pair on a Copilot interaction, the path -none-agent covered before.
    function script:New-CwF3Seat {
        param([int]$Sharepoint = 0, [int]$Chat = 0, [switch]$Hold, [switch]$NoActivity)
        # A Windows VDA license (no list price) keeps the Azure Virtual Desktop rights, so card 265's other guards stay the subject here (finding 17).
        $c = New-CwF1Seat @('SPE_F1', 'E3_VDA_only')
        if ($Sharepoint -gt 0) { $c.SPTotal = $Sharepoint }
        if ($Chat -gt 0) { $c.TeamsChatMsg = $Chat }
        if ($Hold) { $c.IsLitigationHold = $true }
        if ($NoActivity) { $c.HasAnyActivity = $false }
        return $c
    }
    $flowOnly = @{ $script:cwUpn = @{ FlowAuthoringEvents = 2 } }
    New-CwAuditCase 'f3-265-unread' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwTenant)
    New-CwAuditCase 'f3-265-unc' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $quietEntry -Confirmed @() -Coverage)
    New-CwAuditCase 'f3-265-obs' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $quietEntry)
    New-CwAuditCase 'f3-265-obsp' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage)
    New-CwAuditCase 'f3-265-obs1' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage -DaysRead 1)
    New-CwAuditCase 'f3-265-meas' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $quietEntry -Coverage)
    New-CwAuditCase 'f3-265-pos' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'f3-265-posf' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $flowOnly)
    New-CwAuditCase 'f3-265-posb' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $alTwo)
    New-CwAuditCase 'f3-265-posp' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $alOne -Partial)
    New-CwAuditCase 'f3-265-sp' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Sharepoint 7) (New-CwTenant)
    New-CwAuditCase 'f3-265-sp-pos' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Sharepoint 7) (New-CwAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'f3-265-hold' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Hold) (New-CwTenant)
    New-CwAuditCase 'f3-265-hold-pos' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Hold) (New-CwAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'f3-265-none' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwTenant)
    New-CwAuditCase 'f3-265-none-pos' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwAuditTenant -AuditProfile $alOne)
    $agentChat = @{ $script:cwUpn = @{ AgentInteractions = 4 } }
    New-CwAuditCase 'f3-265-none-agent' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwAuditTenant -AuditProfile $agentChat)
    New-CwAuditCase 'f3-265-none-agent-unc' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwAuditTenant -AuditProfile $agentChat -Confirmed @())
    # THE STUDIO HOLD (owner decision 2026-10-25): the agent interaction above is Copilot Studio's and its positive is never read, so -none-agent renders what the same seat renders beside a quiet
    # entry on the same tenant (-none-obs: every family confirmed, no coverage statement, nothing positive). The path the case used to cover -- a confirmed copilot-family count that is no launch
    # and no flow event is workload activity, so master's "No activity detected" bullet goes and the observed absence takes its place -- stays covered on a count that is NOT held and does not touch
    # 265's F1 target: a Copilot interaction (-none-copilot; agent authoring would block F1 and change the card, decision D1) and its unconfirmed twin (-none-copilot-unc).
    New-CwAuditCase 'f3-265-none-obs' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwAuditTenant -AuditProfile $quietEntry)
    $copilotChat = @{ $script:cwUpn = @{ CopilotInteractions = 12 } }
    New-CwAuditCase 'f3-265-none-copilot' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwAuditTenant -AuditProfile $copilotChat)
    New-CwAuditCase 'f3-265-none-copilot-unc' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -NoActivity) (New-CwAuditTenant -AuditProfile $copilotChat -Confirmed @())
    New-CwAuditCase 'f3-265-wide' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Sharepoint 7 -Chat 12) (New-CwTenant)
    New-CwAuditCase 'f3-265-wide-pos' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Sharepoint 7 -Chat 12) (New-CwAuditTenant -AuditProfile $alTwo -Partial)

    # -- audit-log PR 2, Task 7: 125's four Power Platform notes in every state, on the no-dependency card (g125-nodep-*) and on the swap card (g125-swap-*), against the unread twin. Every case is the REAL Evaluate
    #    output through Build-UserRow, the context stamped by the real Set-AuditLogContextFields. g125-<arm>-unread is the seat on a tenant with no audit keys (today's card); -unc is the real state today (the log
    #    loaded and the coverage stated, no family confirmed) and must render that card exactly; -obs is every family confirmed with no coverage statement (an observed zero), -obsp the same read incompletely (63 of
    #    the 90 days) with the coverage stated, -obs1 a read of ONE day, -meas every family confirmed and the coverage stated (a measured zero). -pos is a confirmed launch, -posf a confirmed flow authoring event
    #    alone, -posb both, -posp a launch from a partial read. The no-dependency seat holds Power BI Pro alone with OneDrive data (no licence on it grants a mailbox, so master's card is High; on a suite the
    #    unverified mailbox axis already makes it Review); the swap seat is a Microsoft 365 E3 guest with a mailbox and OneDrive data.
    function script:New-CwG125Seat {
        # 'suite' is the Microsoft 365 E3 guest with no mailbox the audit found: the suite owes a mailbox that was not found, so the mailbox axis is unverified and master's card is already Review (Task 9b). -Licence puts a
        # long license name on the seat (the activity sentence quotes the name the dashboard shows).
        param([ValidateSet('nodep', 'swap', 'suite')] [string]$Arm, [string]$Licence = '')
        $noMailbox = @{ ODStorageMB = 5000; MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
        if ($Licence) { $noMailbox['LicenseFriendly'] = $Licence }
        if ($Arm -eq 'nodep') { return (New-CwGuestCtx @('POWER_BI_PRO') $noMailbox) }
        if ($Arm -eq 'suite') { return (New-CwGuestCtx @('SPE_E3') $noMailbox) }
        return (New-CwGuestCtx @('SPE_E3') @{ MailboxSizeMB = 2000; ODStorageMB = 5000 })
    }
    foreach ($g125Arm in @('nodep', 'swap')) {
        New-CwAuditCase "g125-$g125Arm-unread" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwTenant)
        New-CwAuditCase "g125-$g125Arm-unc" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Confirmed @() -Coverage)
        New-CwAuditCase "g125-$g125Arm-obs" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $quietEntry)
        New-CwAuditCase "g125-$g125Arm-obsp" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage)
        New-CwAuditCase "g125-$g125Arm-obs1" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Partial -Coverage -DaysRead 1)
        New-CwAuditCase "g125-$g125Arm-meas" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $quietEntry -Coverage)
        New-CwAuditCase "g125-$g125Arm-pos" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $alOne)
        New-CwAuditCase "g125-$g125Arm-posf" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $flowOnly)
        New-CwAuditCase "g125-$g125Arm-posb" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $alTwo)
        New-CwAuditCase "g125-$g125Arm-posp" '125-GuestReview.ps1' (New-CwG125Seat $g125Arm) (New-CwAuditTenant -AuditProfile $alOne -Partial)
    }
    # Round 2: an agent interaction (4) alone. -alone: the copilot family confirmed alone with the coverage stated; -obs / -obs1 / -meas: all three families confirmed (no coverage statement; a one-day read with
    # the coverage stated; the coverage stated). Since 2026-10-25 the agent interaction is HELD (Copilot Studio's positive is never read) and the guest's zero is never read, so all four render the unread twin's
    # card byte for byte. The path they covered -- a confirmed copilot-family count that is no launch and no flow event gives the no-dependency card its activity sentence and the sentence naming the evidence -- stays
    # covered on agent AUTHORING (1), a count that is not held and that scenario 125 reads in the same words (-author-*): the same four tenants, and no absence sentence in any of them (the guest rule).
    $agentAuthor = @{ $script:cwUpn = @{ AgentAuthoringEvents = 1 } }
    New-CwAuditCase 'g125-nodep-agent-alone' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentChat -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'g125-nodep-agent-obs' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentChat)
    New-CwAuditCase 'g125-nodep-agent-obs1' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentChat -Partial -Coverage -DaysRead 1)
    New-CwAuditCase 'g125-nodep-agent-meas' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentChat -Coverage)
    New-CwAuditCase 'g125-nodep-author-alone' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentAuthor -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'g125-nodep-author-obs' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentAuthor)
    New-CwAuditCase 'g125-nodep-author-obs1' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentAuthor -Partial -Coverage -DaysRead 1)
    New-CwAuditCase 'g125-nodep-author-meas' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $agentAuthor -Coverage)
    # Task 9b: the copilot family's counts. copilot-alone: a Copilot interaction (12) with the copilot family confirmed alone; copilot3-*: an agent interaction (4), an agent authoring event (1) and 12 Copilot
    # interactions together, the copilot family confirmed alone (-alone), read incompletely (-p, the partial form of the window), and with every family confirmed on a one-day read (-obs1: the absence sentence
    # followed it, the longest shape, until 2026-10-25; a guest's zero is never read now, so it adds none); copilot3-long: the partial read on a seat with a long license name, beside its own unread twin; suite-*: the
    # same on the Microsoft 365 E3 guest whose mailbox axis is unverified; mixed: a launch (3) AND a Copilot interaction (12) with every family confirmed (the note names the launch, so the card writes no sentence of
    # its own). Since 2026-10-25 the 4 agent interactions of -copilot3-* are held (Copilot Studio's, never read), so those cards name the authoring event and the 12 Copilot interactions.
    $copilotOne = @{ $script:cwUpn = @{ CopilotInteractions = 12 } }
    $copilotThree = @{ $script:cwUpn = @{ AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 } }
    $launchPlusCopilot = @{ $script:cwUpn = @{ AppLaunches = 3; CopilotInteractions = 12 } }
    $longLicence = 'Microsoft 365 E5 (no Teams); Microsoft Power BI Pro; Microsoft Teams Premium; Windows 10/11 Enterprise E5'
    New-CwAuditCase 'g125-nodep-copilot-alone' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $copilotOne -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'g125-nodep-copilot3-alone' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $copilotThree -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'g125-nodep-copilot3-p' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $copilotThree -Confirmed @('copilot') -Partial -Coverage)
    New-CwAuditCase 'g125-nodep-copilot3-obs1' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $copilotThree -Partial -Coverage -DaysRead 1)
    New-CwAuditCase 'g125-nodep-long-unread' '125-GuestReview.ps1' (New-CwG125Seat 'nodep' -Licence $longLicence) (New-CwTenant)
    New-CwAuditCase 'g125-nodep-copilot3-long' '125-GuestReview.ps1' (New-CwG125Seat 'nodep' -Licence $longLicence) (New-CwAuditTenant -AuditProfile $copilotThree -Confirmed @('copilot') -Partial -Coverage)
    New-CwAuditCase 'g125-suite-unread' '125-GuestReview.ps1' (New-CwG125Seat 'suite') (New-CwTenant)
    New-CwAuditCase 'g125-suite-copilot3-p' '125-GuestReview.ps1' (New-CwG125Seat 'suite') (New-CwAuditTenant -AuditProfile $copilotThree -Confirmed @('copilot') -Partial -Coverage)
    New-CwAuditCase 'g125-suite-copilot3-obs1' '125-GuestReview.ps1' (New-CwG125Seat 'suite') (New-CwAuditTenant -AuditProfile $copilotThree -Partial -Coverage -DaysRead 1)
    New-CwAuditCase 'g125-nodep-mixed' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $launchPlusCopilot -Coverage)
    # five: all five counts (3 launches, 2 flow authoring events, 4 agent interactions, 1 agent authoring event, 12 Copilot interactions) with every family confirmed, on a complete (five) and on a partial (five-p) read;
    # since 2026-10-25 the sentence of its own names two of them (the agent interactions are held) and the note names the launches and the flow events.
    New-CwAuditCase 'g125-nodep-five' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $alFive -Coverage)
    New-CwAuditCase 'g125-nodep-five-p' '125-GuestReview.ps1' (New-CwG125Seat 'nodep') (New-CwAuditTenant -AuditProfile $alFive -Partial -Coverage)

    # ---- Task 3 (scenario 100) cases go below this line ----

    # -- audit-log PR 3, Task 3: scenario 100's COPILOT_ACTIVE and COPILOT_WATCHLIST forms with the audit log: the veto (a verified prompt makes the holder active), the intensity sentence and the
    #    host sentence (two sentences of their own), and the watchlist routing of an idle holder the log shows at work (the evidence is a sentence of its own after the lead, and a second sentence says no
    #    Copilot interaction is a verified prompt). Every case is the REAL Evaluate output through Build-UserRow, the context stamped by the real Set-AuditLogContextFields; the twins are the SAME seat
    #    on a tenant with no audit key (master's card). c100-act-* are COPILOT_ACTIVE cases, c100-wl-* COPILOT_WATCHLIST ones: -apps is a holder whose usage report shows two apps, -veto the holder
    #    the usage report shows idle and the log shows prompting, -unavail the same on a run whose Copilot usage report never downloaded, -note a holder with no Exchange Online mailbox (the NOTE:
    #    sentence), -longest the longest forms (four-digit counts, a 180-day window read in part, the three longest host labels and 33 other hosts), -inter an idle or active holder with Copilot
    #    interactions and no verified prompt, -launch one with Power Apps launches, -mixed one with all five signals on a partial read, -wide the widest list of workload counts beside the
    #    Business lead. The seat is Microsoft 365 E3 with the Microsoft 365 Copilot add-on ("M365 Copilot") unless the case says Business ("M365 Copilot (Business)").
    function script:New-CwCopilotSeat {
        param([string[]]$Skus = @('SPE_E3', 'Microsoft_365_Copilot'), [hashtable]$Set = @{})
        $c = New-CwCtx $Skus
        foreach ($k in $Set.Keys) { $c.$k = $Set[$k] }
        return $c
    }
    function script:New-CwCopilotAuditTenant {
        param($AuditProfile, [switch]$Partial, [string[]]$Confirmed = @('powerapps', 'flow', 'copilot'), [int]$WindowDays = 90, [int]$DaysRead = 0, [switch]$Unavailable)
        $t = New-CwAuditTenant -AuditProfile $AuditProfile -Partial:$Partial -Confirmed $Confirmed -DaysRead $DaysRead
        $t['AuditLogWindowDays'] = $WindowDays
        if ($Unavailable) { $t.AvailableData = @($t.AvailableData | Where-Object { $_ -ne 'CopilotData' }) }
        return $t
    }
    function script:New-CwCopilotPlainTenant {
        param([switch]$Unavailable)
        $t = New-CwTenant
        if ($Unavailable) { $t.AvailableData = @($t.AvailableData | Where-Object { $_ -ne 'CopilotData' }) }
        return $t
    }
    $cpBusiness = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS')
    $cpApps = [PSCustomObject]@{ 'Report Refresh Date' = '2026-10-15'; 'Report Period' = '90'; 'Microsoft Teams Copilot Last Activity Date' = '2026-10-15'; 'Word Copilot Last Activity Date' = '2026-10-10' }
    $cpNoMailbox = @{ MailboxType = ''; MailboxLocation = 'None'; HasExchangeEntitlement = $false; MailboxSizeMB = $null }
    $cpWork = @{ HasAnyActivity = $true; EmailTotal = 45; EmailSend = 20; EmailReceive = 25; TeamsChatMsg = 12 }
    $cpWide = @{ HasAnyActivity = $true; EmailTotal = 1234; EmailSend = 600; EmailReceive = 634; EmailRead = 99; TeamsChatMsg = 40; TeamsMeetings = 12; TeamsMeetingsOrganized = 3; SPTotal = 20; ODTotal = 30 }
    $cpHosts36 = 'Security Copilot Standalone 400; Copilot in Azure 300; Copilot in Defender 200; ' + ((1..33 | ForEach-Object { 'Host{0:D2} 1' -f $_ }) -join '; ')
    $cpPrompt = @{ $script:cwUpn = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 2'; CopilotGroundedInteractions = 4 } }
    $cpPrompt4 = @{ $script:cwUpn = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Teams 7; Word 3; Chat 1; Loop 1'; CopilotGroundedInteractions = 4 } }
    $cpPrompt1 = @{ $script:cwUpn = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = 'Word 12'; CopilotGroundedInteractions = 4 } }
    $cpPrompt36 = @{ $script:cwUpn = @{ CopilotInteractions = 12; CopilotPrompts = 9; CopilotPromptsVerified = $true; CopilotDaysActive = 5; CopilotDaysVerified = $true; CopilotHosts = $cpHosts36; CopilotGroundedInteractions = 4 } }
    $cpLongest = @{ $script:cwUpn = @{ CopilotInteractions = 1234; CopilotPrompts = 2000; CopilotPromptsVerified = $true; CopilotDaysActive = 90; CopilotDaysVerified = $true; CopilotHosts = $cpHosts36; CopilotGroundedInteractions = 1000 } }
    $cpInter = @{ $script:cwUpn = @{ CopilotInteractions = 12 } }
    # $cpMixed stamps the five signals below; since 2026-10-25 the 4 agent interactions are Copilot Studio's and held, so every card built from it names four ("all five signals" in the comments that follow means the five on the seat).
    $cpMixed = @{ $script:cwUpn = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12 } }
    # COPILOT_ACTIVE, the usage report shows two apps: master's card (the twin), then with a verified prompt in the log (two sentences after the closing one), then the longest form.
    New-CwAuditCase 'c100-act-apps-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set @{ CopilotUsage = $cpApps }) (New-CwCopilotPlainTenant)
    New-CwAuditCase 'c100-act-apps' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set @{ CopilotUsage = $cpApps }) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt)
    New-CwAuditCase 'c100-act-apps-longest' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set @{ CopilotUsage = $cpApps }) (New-CwCopilotAuditTenant -AuditProfile $cpLongest -Partial -WindowDays 180 -DaysRead 120)
    # COPILOT_ACTIVE, the veto alone: the usage report was read and is silent (-veto), the usage report never downloaded (-unavail), the longest form on each, the host list at four, one and 36 hosts.
    New-CwAuditCase 'c100-act-veto' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt)
    New-CwAuditCase 'c100-act-veto-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt -Unavailable)
    New-CwAuditCase 'c100-act-veto-business' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt)
    New-CwAuditCase 'c100-act-veto-longest' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpLongest -Partial -WindowDays 180 -DaysRead 120)
    New-CwAuditCase 'c100-act-veto-longest-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness) (New-CwCopilotAuditTenant -AuditProfile $cpLongest -Partial -WindowDays 180 -DaysRead 120 -Unavailable)
    New-CwAuditCase 'c100-act-veto-hosts4' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt4)
    New-CwAuditCase 'c100-act-veto-hosts1' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt1)
    New-CwAuditCase 'c100-act-veto-hosts36' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt36)
    # ... and the order beside the mailbox note: the audit sentences come BEFORE the NOTE: sentence, which the page sets after the bullets as the one callout.
    New-CwAuditCase 'c100-act-apps-note-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set (@{ CopilotUsage = $cpApps } + $cpNoMailbox)) (New-CwCopilotPlainTenant)
    New-CwAuditCase 'c100-act-apps-note' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set (@{ CopilotUsage = $cpApps } + $cpNoMailbox)) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt)
    New-CwAuditCase 'c100-act-veto-note' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpNoMailbox) (New-CwCopilotAuditTenant -AuditProfile $cpPrompt)
    # COPILOT_WATCHLIST: master's card for a holder who works in M365 (the twin), then the idle holder the log shows at work (-idle: no workload counts, so the lead has no list) with Copilot
    # interactions (-inter) on a read report and on an unavailable one, a holder who works in M365 beside Copilot interactions, a launch and all five signals on a partial read, the
    # mailbox note, and the widest list of workload counts beside the Business lead.
    New-CwAuditCase 'c100-wl-active-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotPlainTenant)
    New-CwAuditCase 'c100-wl-inter-idle' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpInter)
    New-CwAuditCase 'c100-wl-inter-idle-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpInter -Unavailable)
    New-CwAuditCase 'c100-wl-inter-active' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $cpInter)
    New-CwAuditCase 'c100-wl-inter-active-unavail-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotPlainTenant -Unavailable)
    New-CwAuditCase 'c100-wl-inter-active-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $cpInter -Unavailable)
    New-CwAuditCase 'c100-wl-launch-active' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'c100-wl-mixed-p' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $cpMixed -Partial)
    New-CwAuditCase 'c100-wl-mixed-p-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $cpMixed -Partial -Unavailable)
    New-CwAuditCase 'c100-wl-note-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set ($cpWork + $cpNoMailbox)) (New-CwCopilotPlainTenant)
    New-CwAuditCase 'c100-wl-note' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set ($cpWork + $cpNoMailbox)) (New-CwCopilotAuditTenant -AuditProfile $cpInter)
    New-CwAuditCase 'c100-wl-wide-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotPlainTenant)
    New-CwAuditCase 'c100-wl-wide' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $cpInter)
    New-CwAuditCase 'c100-wl-wide-enterprise' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $cpInter)
    # The lead (the first fix round, then the owner's decision of 2026-10-24): the measured lead names the licence and the workloads, and "No Copilot activity recorded in the usage report." follows
    # as a sentence of its own on EVERY run, beside any evidence and none. -agent is agent interactions alone and -author agent authoring alone (no Copilot interaction, so no prompt sentence);
    # -wide-mixed-p is the widest seat of all (every one of the seven workload counts, all five signals on a partial read, Business and Enterprise); -wide-launch the widest seat with a launch alone;
    # -wide-mixed-p-unavail the widest seat on the unmeasured arm.
    # THE STUDIO HOLD (owner decision 2026-10-25): the agent interactions of -agent are Copilot Studio's and are never read, so -agent-active renders the unaudited twin's card and -agent-idle the card of an
    # idle holder the log says nothing about: master's COPILOT_RECLAIM (-rc-idle-unread is that twin, on the plain tenant). The watchlist routing those two cases covered -- an idle holder, and a holder who
    # works in M365, whom the confirmed log shows at work through a copilot-family count that is no Copilot interaction -- stays covered on agent AUTHORING (-author-active, and -author-idle for the idle holder).
    $cpAgent = @{ $script:cwUpn = @{ AgentInteractions = 4 } }
    $cpAuthor = @{ $script:cwUpn = @{ AgentAuthoringEvents = 1 } }
    New-CwAuditCase 'c100-wl-agent-idle' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpAgent)
    New-CwAuditCase 'c100-rc-idle-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotPlainTenant)
    New-CwAuditCase 'c100-wl-author-idle' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $cpAuthor)
    New-CwAuditCase 'c100-wl-agent-active' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $cpAgent)
    New-CwAuditCase 'c100-wl-author-active' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $cpAuthor)
    New-CwAuditCase 'c100-wl-wide-mixed-p' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $cpMixed -Partial)
    New-CwAuditCase 'c100-wl-wide-enterprise-mixed-p' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $cpMixed -Partial)
    New-CwAuditCase 'c100-wl-wide-launch' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $alOne)
    New-CwAuditCase 'c100-wl-wide-mixed-p-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $cpMixed -Partial -Unavailable)
    New-CwAuditCase 'c100-wl-wide-enterprise-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWide) (New-CwCopilotPlainTenant)
    # Owner decision 2026-10-24 (ledger I3-5): the watchlist lead and its usage-report sentence are the same on every run, and the unmeasured notice reads "could not be measured from the usage report".
    # The widest seats (all seven workload counts) on the unmeasured arm, Business and Enterprise, with and without audit evidence: -unavail-unread is the plain tenant whose usage report never
    # downloaded, -unavail-mixed-p the same with all five audit signals on a partial read.
    New-CwAuditCase 'c100-wl-wide-unavail-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotPlainTenant -Unavailable)
    New-CwAuditCase 'c100-wl-wide-enterprise-unavail-unread' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWide) (New-CwCopilotPlainTenant -Unavailable)
    New-CwAuditCase 'c100-wl-wide-enterprise-unavail-mixed-p' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $cpMixed -Partial -Unavailable)

    # -- Copilot identity fix (Task 3, review finding C4): the sixth audit-log leg, "N interactions with Microsoft first-party agents" (owner decisions ID-8 and DB), rendered in MIXED evidence and not only
    #    alone. msAgent is the agent count alone (6); msSix is all six counts at once (3 launches, 2 flow events, 4 agent interactions, 1 agent authoring event, 12 Copilot interactions, 6 first-party agent
    #    interactions) -- since 2026-10-25 FIVE of them are named, because the 4 agent interactions are Copilot Studio's and held (never read), and the five-count seat of the rows above names four. c4-100-*:
    #    scenario 100's COPILOT_WATCHLIST with the evidence sentence AND the owner's caveat -- the agent count alone on an idle holder (-idle) and on a holder who works in M365
    #    (-active), on a read report and on an unavailable one (-unavail), and the six counts on a partial read beside the widest lead (-six-p; the sentence there is "the shared phrase of the five named
    #    counts on a partial window", beside the verified-prompt sentence and the caveat). c4-lsa-web-6* is 130 (Office on the web beside the six counts) and c4-fwd-*-6* is 135's low-mail and dormant arms, on a complete (c) and
    #    a partial (p) read; their twins are the cards with Office on the web alone (al-lsa-web, al-fwd-low-web, al-fwd-dormant-web), as for the five-count rows above. c4-170-wide-6p is 170's worst shape
    #    (every counter just under its Low bar) with every count the hold leaves named: the widest activity sentence the card can carry, beside the four-name one of al170-wide-5p.
    $msAgent = @{ $script:cwUpn = @{ MicrosoftAgentInteractions = 6 } }
    $msSix = @{ $script:cwUpn = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentInteractions = 4; AgentAuthoringEvents = 1; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true; MicrosoftAgentInteractions = 6 } }
    New-CwAuditCase 'c4-100-agent-idle' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $msAgent)
    New-CwAuditCase 'c4-100-agent-idle-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat) (New-CwCopilotAuditTenant -AuditProfile $msAgent -Unavailable)
    New-CwAuditCase 'c4-100-agent-active' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $msAgent)
    New-CwAuditCase 'c4-100-agent-active-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Set $cpWork) (New-CwCopilotAuditTenant -AuditProfile $msAgent -Unavailable)
    New-CwAuditCase 'c4-100-six-c' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $msSix)
    New-CwAuditCase 'c4-100-six-p' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $msSix -Partial)
    New-CwAuditCase 'c4-100-six-p-unavail' '100-CopilotAdoption.ps1' (New-CwCopilotSeat -Skus $cpBusiness -Set $cpWide) (New-CwCopilotAuditTenant -AuditProfile $msSix -Partial -Unavailable)
    foreach ($win in @(@{ K = 'c'; Partial = $false }, @{ K = 'p'; Partial = $true })) {
        # 135's dormant arm with the five counts of audit-log PR 2 (the seat that existed before the sixth leg; no earlier row renders it) -- four of them named since 2026-10-25, because the agent interactions are held:
        # the reference the six-count dormant rows are measured against.
        New-CwAuditCase "c4-fwd-dormant-5$($win.K)" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm dormant) (New-CwAuditTenant -AuditProfile $alFive -Partial:([bool]$win.Partial))
        New-CwAuditCase "c4-lsa-web-6$($win.K)" '130-LegacyServiceAccount.ps1' (New-CwLegacySeat -Web @('Word')) (New-CwAuditTenant -AuditProfile $msSix -Partial:([bool]$win.Partial))
        New-CwAuditCase "c4-fwd-low-6$($win.K)" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm low) (New-CwAuditTenant -AuditProfile $msSix -Partial:([bool]$win.Partial))
        New-CwAuditCase "c4-fwd-dormant-6$($win.K)" '135-ForwardingMailbox.ps1' (New-CwForwardSeat -Arm dormant) (New-CwAuditTenant -AuditProfile $msSix -Partial:([bool]$win.Partial))
    }
    New-CwAuditCase 'c4-170-wide-6p' '170-StorageWarnings.ps1' (New-CwStorageSeat -Wide) (New-CwAuditTenant -AuditProfile $msSix -Partial)



    # ---- Task 4 (090 / 091 / 125 / 095 / 080 / 081 / 265) cases go below this line ----

    # -- audit-log PR 3, Task 4: the cards the plan's decision D1 and the 095 sentence add, through the real chain. Every case is the REAL Evaluate output through Build-UserRow, the context stamped by the
    #    real Set-AuditLogContextFields (New-CwAuditCase). 265 (decision D1): a confirmed agent AUTHORING event leaves nothing to fall back to (F1 is its only target) and the card says so in the comparison voice,
    #    in two forms -- authoring alone (one evidence-and-right sentence, then the comparison) and a launch or a flow event beside it (the evidence, the two missing rights and the comparison, three sentences).
    #    f3d-265-auth is the copilot family confirmed alone (the Power Platform note stays today's), -auth-all every family confirmed with no coverage statement (the observed note), -auth-p the same from a
    #    partial read, -both a launch, a flow event and an authoring event, -both-p the longest realistic shape (all five counts from a partial read), -auth-sp / -auth-chat the SharePoint seat and the seat that
    #    also holds agent and Copilot chat counts, -auth-unc the unconfirmed twin; the unread twins are f3-265-unread and f3-265-sp above. 095 (the audit sentence): a Teams Premium seat (a1-tp-*), a Visio Plan 2
    #    seat on its two-option card (a1-visio-*) and a Power BI Pro seat whose card ends in its money sentence (a1-pbi-*), each unread, unconfirmed, with all five counts and with all five from a partial read
    #    (the longest sentence).
    $authorOnly = @{ $script:cwUpn = @{ AgentAuthoringEvents = 1 } }
    $authorBoth = @{ $script:cwUpn = @{ AppLaunches = 3; AppsDistinct = 1; FlowAuthoringEvents = 2; AgentAuthoringEvents = 1 } }
    $authorChat = @{ $script:cwUpn = @{ AgentAuthoringEvents = 1; AgentInteractions = 4; CopilotInteractions = 12; CopilotDaysActive = 5; CopilotDaysVerified = $true } }
    New-CwAuditCase 'f3d-265-auth' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $authorOnly -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'f3d-265-auth-all' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $authorOnly)
    New-CwAuditCase 'f3d-265-auth-p' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $authorOnly -Confirmed @('copilot') -Partial -Coverage)
    New-CwAuditCase 'f3d-265-both' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $authorBoth)
    New-CwAuditCase 'f3d-265-both-p' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $alFive -Partial)
    # f3d-265-both-chat (fix round, 2026-10-24): the same five counts from a complete read. Chat never blocks F1 (owner 2026-10-23), so the evidence names the launches, the flow events and the authoring event only.
    New-CwAuditCase 'f3d-265-both-chat' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $alFive)
    New-CwAuditCase 'f3d-265-auth-sp' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat -Sharepoint 7) (New-CwAuditTenant -AuditProfile $authorOnly -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'f3d-265-auth-chat' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $authorChat -Confirmed @('copilot') -Coverage)
    New-CwAuditCase 'f3d-265-auth-unc' '265-F3ToF1Downgrade.ps1' (New-CwF3Seat) (New-CwAuditTenant -AuditProfile $authorOnly -Confirmed @() -Coverage)

    # 095: the seats are active elsewhere (the activity note the audit sentence follows).
    function script:New-CwAddOnSeat {
        param([string[]]$Skus, [hashtable]$Set = @{})
        $c = New-CwCtx $Skus
        $c.EmailTotal = 120
        foreach ($name in $Set.Keys) { $c.$name = $Set[$name] }
        return $c
    }
    $addOnSeats = @(
        @{ Key = 'tp'; Skus = @('SPE_E3', 'Microsoft_Teams_Premium'); Set = @{ TeamsMeetingsOrganized = 0 } }
        @{ Key = 'visio'; Skus = @('SPE_E3', 'VISIOCLIENT'); Set = @{ TeamsTotal = 45 } }
        @{ Key = 'pbi'; Skus = @('SPE_E3', 'POWER_BI_PRO'); Set = @{ TeamsTotal = 45 } }
    )
    foreach ($addOn in $addOnSeats) {
        New-CwAuditCase "a1-$($addOn.Key)-unread" '095-Shelfware.ps1' (New-CwAddOnSeat $addOn.Skus $addOn.Set) (New-CwTenant)
        New-CwAuditCase "a1-$($addOn.Key)-unc" '095-Shelfware.ps1' (New-CwAddOnSeat $addOn.Skus $addOn.Set) (New-CwAuditTenant -AuditProfile $alFive -Confirmed @() -Coverage)
        New-CwAuditCase "a1-$($addOn.Key)-five" '095-Shelfware.ps1' (New-CwAddOnSeat $addOn.Skus $addOn.Set) (New-CwAuditTenant -AuditProfile $alFive)
        New-CwAuditCase "a1-$($addOn.Key)-five-p" '095-Shelfware.ps1' (New-CwAddOnSeat $addOn.Skus $addOn.Set) (New-CwAuditTenant -AuditProfile $alFive -Partial)
    }

    # -- Lane A (2026-11-02): three assessment texts say only what the audit measured. Every case is the REAL Evaluate output through Build-UserRow, rendered with the others (the last Describe asserts them).
    #    225 (zero enrolled devices proves no device management, MDM, and says nothing about Intune app protection without enrollment, MAM, which the audit never collects): the zero-device card on each arm of its
    #    three-way text -- standalone (la-225-std), per-device (-perdevice, the control that keeps its text), EMS E3 (-ems3) and EMS E5 (-ems5) -- and on the two EMS E5 shapes that carry the most callouts (-ems5-mixed: two) and the most
    #    bullets (-ems5-claimedout), both beside a duplicate card that claims the Azure Information Protection P1 licence the suite bundles (the stub is tagged DUPLICATE, the tag 225 reads a claim under).
    #    200 ("(no PIM)" claimed more than the directory-role checks made): the normal arm, the seven fetch-failed combinations (P = the PIM fetch failed, A = the admin-role fetch, C = the Conditional Access fetch)
    #    and the arm with no Entra ID P1 price on file (the control that keeps its text).
    #    255 (the same app-protection clause inside its Intune dependency sentence): a Microsoft 365 E3 seat with 0 and with 3 enrolled devices on the plain shape (la-255-nodev / -dev), on the shape in Conditional Access and
    #    Defender for Office 365 scope with sensitivity labels configured (-scoped) and on the shape whose Conditional Access fetch failed (-caunk), plus the seat whose device inventory never loaded (-unloaded, the control).
    function script:New-La225Ctx {
        param([string[]]$Skus)
        $c = New-CwCtx $Skus
        $c.ManagedDeviceCount = 0
        $c.Capabilities = @{ IntunePlan1 = $true }
        return $c
    }
    function script:New-La225Tenant {
        $t = New-CwTenant
        $t.ManagedDevicesLoaded = $true
        return $t
    }
    $laDuplicateClaim = New-CwClaim -Sku 'RIGHTSMANAGEMENT' -Tag 'DUPLICATE'
    New-CwCase 'la-225-std' '225-IntuneShelfware.ps1' (New-La225Ctx @('INTUNE_A')) (New-La225Tenant)
    New-CwCase 'la-225-perdevice' '225-IntuneShelfware.ps1' (New-La225Ctx @('INTUNE_A_D')) (New-La225Tenant)
    New-CwCase 'la-225-ems3' '225-IntuneShelfware.ps1' (New-La225Ctx @('EMS')) (New-La225Tenant)
    New-CwCase 'la-225-ems5' '225-IntuneShelfware.ps1' (New-La225Ctx @('EMSPREMIUM')) (New-La225Tenant)
    New-CwCase 'la-225-ems5-mixed' '225-IntuneShelfware.ps1' (New-La225Ctx @('EMSPREMIUM', 'AAD_PREMIUM_P2', 'RIGHTSMANAGEMENT')) (New-La225Tenant) -Stubs @($laDuplicateClaim)
    New-CwCase 'la-225-ems5-claimedout' '225-IntuneShelfware.ps1' (New-La225Ctx @('EMSPREMIUM', 'RIGHTSMANAGEMENT')) (New-La225Tenant) -Stubs @($laDuplicateClaim)

    function script:New-La200Tenant {
        param([bool]$Pim = $true, [bool]$Admin = $true, [bool]$Ca = $true)
        $t = New-CwTenant
        $t.PimDataLoaded = $Pim; $t.AdminRolesLoaded = $Admin; $t.CaDataLoaded = $Ca
        return $t
    }
    New-CwCase 'la-200-normal' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-La200Tenant)
    foreach ($laFetch in @(
            @{ K = 'P';   Pim = $false; Admin = $true;  Ca = $true }
            @{ K = 'A';   Pim = $true;  Admin = $false; Ca = $true }
            @{ K = 'C';   Pim = $true;  Admin = $true;  Ca = $false }
            @{ K = 'PA';  Pim = $false; Admin = $false; Ca = $true }
            @{ K = 'PC';  Pim = $false; Admin = $true;  Ca = $false }
            @{ K = 'AC';  Pim = $true;  Admin = $false; Ca = $false }
            @{ K = 'PAC'; Pim = $false; Admin = $false; Ca = $false })) {
        New-CwCase "la-200-ff-$($laFetch.K)" '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-La200Tenant -Pim $laFetch.Pim -Admin $laFetch.Admin -Ca $laFetch.Ca)
    }
    # The arm with no Entra ID P1 price: its gate is the loaded price map, so the tenant carries a copy of the catalogue without that one row.
    $laNoP1Prices = @{}
    foreach ($laPriceKey in $script:cwSku.MonthlyPrices.Keys) { if ($laPriceKey -ne 'AAD_PREMIUM') { $laNoP1Prices[$laPriceKey] = $script:cwSku.MonthlyPrices[$laPriceKey] } }
    $laNoP1Sku = $script:cwSku.Clone()
    $laNoP1Sku.MonthlyPrices = $laNoP1Prices
    $laNoP1Tenant = New-La200Tenant
    $laNoP1Tenant.SkuData = $laNoP1Sku
    New-CwCase 'la-200-nop1' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) $laNoP1Tenant

    # -- Lane C (2026-11-07): 200 reads the Graph governance evidence (TenantContext EntraGovernance); 232 follows 200's withheld downgrade. Each lc-* case is the REAL
    # Evaluate output through Build-UserRow, rendered with the others; la-200-normal (no evidence key) is the twin.
    function script:New-LcGovEvidence {
        param([hashtable]$Reasons = @{}, [hashtable]$Dependents = @{})
        $ev = @{ Family = 'EntraGovernance'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@(); FeatureReasons = @{}; GroupDiscoveryComplete = $true
            CandidateGroupCount = 0; PimGroupCount = 0; DependentUpns = @{}; UnresolvedUpns = @{}; UnresolvedAllExcept = [System.Collections.Generic.List[hashtable]]::new() }
        foreach ($f in 'PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages') {
            $ev.FeatureReasons[$f] = if ($Reasons.ContainsKey($f)) { $Reasons[$f] } else { '' }
            $ev.DependentUpns[$f] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($u in @($Dependents[$f] | Where-Object { $_ })) { [void]$ev.DependentUpns[$f].Add($u) }
            $ev.UnresolvedUpns[$f] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            if ($ev.FeatureReasons[$f] -ne '') { $ev.Complete = $false; $ev.UnresolvedAllExcept.Add(@{ Feature = $f; Except = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }) }
        }
        $ev.UnreadSources = [string[]]@('PimGroups', 'Approvers', 'AccessReviews', 'AccessPackages' | Where-Object { $ev.FeatureReasons[$_] -ne '' })
        if ($ev.UnreadSources.Count -gt 0) { $ev.FailureReason = $ev.FeatureReasons[$ev.UnreadSources[0]] }
        return $ev
    }
    function script:New-LcTenant { param($Governance) $t = New-La200Tenant; $t.EntraGovernance = $Governance; return $t }
    $lcUpn = (New-CwCtx @('AAD_PREMIUM_P2')).UPN
    New-CwCase 'lc-200-absent' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-LcTenant (New-LcGovEvidence))
    New-CwCase 'lc-200-present' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-LcTenant (New-LcGovEvidence -Dependents @{ PimGroups = @($lcUpn); Approvers = @($lcUpn); AccessReviews = @($lcUpn); AccessPackages = @($lcUpn) }))
    New-CwCase 'lc-200-unknown' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-LcTenant (New-LcGovEvidence -Reasons @{ PimGroups = 'GroupDiscovery'; AccessReviews = 'MissingScope' }))
    New-CwCase 'lc-200-unknown-all' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-LcTenant (New-LcGovEvidence -Reasons @{ PimGroups = 'MissingScope'; Approvers = 'UnresolvedApprover'; AccessReviews = 'PagingFailure'; AccessPackages = 'Unidentified' }))
    $lcFfTenant = New-LcTenant (New-LcGovEvidence -Reasons @{ AccessPackages = 'PagingFailure' })
    $lcFfTenant.PimDataLoaded = $false; $lcFfTenant.AdminRolesLoaded = $false; $lcFfTenant.CaDataLoaded = $false
    New-CwCase 'lc-200-unknown-ff' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) $lcFfTenant
    # A booked dormancy removal ahead of 200 (the stub is a prior card, not part of the row): the governance risk stays as a caveat.
    $lcRoute = @{ Tag = 'DORMANT'; Category = 'Stub'; Tier = 1; Confidence = 'High'; Priority = 1; DependsOn = @(); Evaluate = { param($ctx, $pr, $tenant) $r = [Recommendation]::new(); $r.Tag = 'DORMANT'; $r.Text = 'prior stub'; $r.Savings = 100; $r.Tier = 1; $r.Confidence = 'High'; return $r } }
    New-CwCase 'lc-200-route-unknown' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-LcTenant (New-LcGovEvidence -Reasons @{ AccessReviews = 'MissingScope' })) -Stubs @($lcRoute)
    New-CwCase 'lc-200-route-present' '200-EntraP2Downgrade.ps1' (New-CwCtx @('AAD_PREMIUM_P2')) (New-LcTenant (New-LcGovEvidence -Dependents @{ PimGroups = @($lcUpn) })) -Stubs @($lcRoute)
    # 232 beside 200's withheld downgrade (a stub carrying 200's marker, as 200's Unknown card does): the consolidation follows, 0 / Review / disclosure.
    $lcMarker = @{ Tag = 'ENTRA_P2_DOWNGRADE'; Category = 'Stub'; Tier = 2; Confidence = 'Review'; Priority = 1; DependsOn = @(); Evaluate = { param($ctx, $pr, $tenant) $r = [Recommendation]::new(); $r.Tag = 'ENTRA_P2_DOWNGRADE'; $r.Text = 'prior stub'; $r.Savings = 0; $r.Tier = 2; $r.Confidence = 'Review'; $r.Metadata = @{ GovernanceUnresolved = $true }; return $r } }
    New-CwCase 'lc-232-unknown' '232-EntraSuiteOverlap.ps1' (New-CwCtx @('SPE_E3', 'AAD_PREMIUM_P2', 'ENTRA_ID_GOVERNANCE')) (New-LcTenant (New-LcGovEvidence -Reasons @{ PimGroups = 'GroupDiscovery' })) -Stubs @($lcMarker)

    function script:New-La255Ctx {
        param([int]$Devices, [switch]$Scoped)
        $c = New-CwCtx @('SPE_E3')
        $c.ManagedDeviceCount = $Devices
        $c.UsesWeb = $true; $c.UsesDesktop = $false
        $c.EmailTotal = 40; $c.TeamsTotal = 10; $c.HasAnyActivity = $true
        $c.Capabilities = (Merge-UserCapabilities -SkuList @('SPE_E3'))
        if ($Scoped) { $c.CaPolicies = 'Require MFA'; $c.MatchedScopedCaPolicy = $true; $c.MdoPolicyCoverage = 'SafeLinks-Custom'; $c.MdoCoverageNonBuiltIn = $true }
        return $c
    }
    function script:New-La255Tenant {
        param([switch]$Labels, [switch]$CaUnloaded, [switch]$DevicesUnloaded)
        $t = New-CwTenant
        $t.ManagedDevicesLoaded = (-not $DevicesUnloaded)
        if ($CaUnloaded) { $t.CaDataLoaded = $false }
        if ($Labels) {
            $t.ComplianceData = @{
                Loaded = $true; SensitivityLabelsLoaded = $true; SensitivityLabelCount = 4
                DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}
                SensitivityLabels = @(@{ DisplayName = 'Public' }, @{ DisplayName = 'Internal' }, @{ DisplayName = 'Confidential' }, @{ DisplayName = 'Highly Confidential' })
            }
        }
        return $t
    }
    New-CwCase 'la-255-nodev' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) (New-La255Tenant)
    # Audit finding 27: the E3 to E1 card with the stored OneDrive data over Office 365 E1's 1 TB, unreadable, and not measured at all.
    function script:New-F27Ctx {
        param($Bytes, $Row, [string]$Sku = 'SPE_E3')
        $c = New-La255Ctx 0
        if ($Sku -ne 'SPE_E3') {
            $c = New-CwCtx @($Sku)
            $c.UsesWeb = $true; $c.UsesDesktop = $false; $c.M365App = @{ 'Word (Web)' = 'Yes' }
            $c.EmailTotal = 40; $c.HasAnyActivity = $true; $c.MailboxSizeMB = 1500; $c.MailboxType = 'UserMailbox'; $c.MailboxLocation = 'Cloud'
            $c.Capabilities = (Merge-UserCapabilities -SkuList @($Sku))
        }
        $c.ODUsedBytes = $Bytes; $c.ODUsage = $Row
        return $c
    }
    New-CwCase 'f27-255-over' '255-E3ToE1Downgrade.ps1' (New-F27Ctx ([long]2199023255552) @{ 'Storage Used (Byte)' = '2199023255552'; 'File Count' = '9' }) (New-La255Tenant)
    New-CwCase 'f27-255-blank' '255-E3ToE1Downgrade.ps1' (New-F27Ctx $null @{ 'Storage Used (Byte)' = ''; 'File Count' = '0' }) (New-La255Tenant)
    New-CwCase 'f27-255-norow' '255-E3ToE1Downgrade.ps1' (New-F27Ctx $null $null) (New-La255Tenant)
    New-CwCase 'f27-190-over' '190-Arbitrage.ps1' (New-F27Ctx ([long]2199023255552) @{ 'Storage Used (Byte)' = '2199023255552'; 'File Count' = '9' } -Sku 'ENTERPRISEPACK') (New-La255Tenant)
    New-CwCase 'f27-190-norow' '190-Arbitrage.ps1' (New-F27Ctx $null $null -Sku 'ENTERPRISEPACK') (New-La255Tenant)
    New-CwCase 'la-255-dev' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 3) (New-La255Tenant)
    New-CwCase 'la-255-nodev-scoped' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0 -Scoped) (New-La255Tenant -Labels)
    New-CwCase 'la-255-dev-scoped' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 3 -Scoped) (New-La255Tenant -Labels)
    New-CwCase 'la-255-nodev-caunk' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) (New-La255Tenant -Labels -CaUnloaded)
    New-CwCase 'la-255-dev-caunk' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 3) (New-La255Tenant -Labels -CaUnloaded)
    New-CwCase 'la-255-unloaded' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) (New-La255Tenant -DevicesUnloaded)

    # -- Lane B (B2, 2026-11-03): 260, 255 and 225 read the Intune app-protection evidence. Every case is the REAL Evaluate output through Build-UserRow, rendered with the others (the
    #    last Describe asserts them). The twin of each case is the same seat with NO evidence key (the card master writes, the NOT RUN card): the existing la-255-* and la-225-* cases, and the
    #    lb-260-*-none cases below. 260: a plain seat and the longest realistic one (a -SkipEXO run: the hold hedge and the Defender for Office 365 precaution), each in every state of the evidence.
    #    255: the plain, scoped (Conditional Access and Defender for Office 365 in scope, labels configured) and Conditional-Access-unloaded shapes in the states the owner's rules turn on, plus
    #    the enrolled-devices and unloaded-inventory seats. 225: the standalone, EMS E3 and EMS E5 arms in the states that change its note.
    function script:New-LbCwEvidence {
        param([Parameter(Mandatory)][string]$Shape)
        $ci = [StringComparer]::OrdinalIgnoreCase
        $ev = @{
            Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
            PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
            AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
            CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            UnresolvedUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            UnresolvedAllExcept = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
            RegistrationsRead = $true
        }
        switch ($Shape) {
            'Absent'       { $ev.PolicyCount = 0 }
            'NotCovered'   { $ev.PolicyCount = 2; [void]$ev.CoveredUpns.Add('someone.else@contoso.com') }
            'Possible'     { [void]$ev.PossiblyCoveredUpns.Add($script:cwUpn) }
            # An unfinished read that left a policy's reach open for everybody (owner 2026-11-07): the account is unresolved, so the card is withheld like an Unknown one.
            'Unresolved'   { $ev.ScopeComplete = $false; $ev.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new($ci)) }
            'Covered'      { [void]$ev.CoveredUpns.Add($script:cwUpn) }
            'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false; $ev.UnreadSources = [string[]]@('managedAppPolicies', 'windowsManagedAppProtections') }
            'UnknownOther' { $ev.Complete = $false; $ev.FailureReason = 'PagingFailure'; $ev.PolicyCount = 3; $ev.ScopeComplete = $false; $ev.UnreadSources = [string[]]@('managedAppPolicies') }
            default { throw "unknown evidence shape $Shape" }
        }
        return $ev
    }
    $lbCwStates = [ordered]@{ none = ''; absent = 'Absent'; notcovered = 'NotCovered'; possible = 'Possible'; zero = 'Covered'; unknown = 'UnknownScope'; unknownother = 'UnknownOther'; unreach = 'Unresolved' }

    # 260: a Business Premium seat with no managed device. 'long' is a -SkipEXO run: the hold and archive hedge and the Defender for Office 365 precaution are both on the card.
    function script:New-Lb260Ctx {
        $c = New-CwCtx @('SPB')
        $c.ManagedDeviceCount = 0; $c.MatchedScopedCaPolicy = $false
        return $c
    }
    function script:New-Lb260Tenant {
        param([string]$Evidence = '', [switch]$Long)
        $t = if ($Long) { New-CwTenant -ExoUnverified -MdoUnchecked } else { New-CwTenant }
        $t.ManagedDevicesLoaded = $true
        if ($Evidence) { $t.IntuneAppProtection = New-LbCwEvidence $Evidence }
        return $t
    }
    foreach ($lbShape in @('plain', 'long')) {
        foreach ($lbState in $lbCwStates.Keys) {
            New-CwCase "lb-260-$lbShape-$lbState" '260-BizPremiumSecurityWaste.ps1' (New-Lb260Ctx) (New-Lb260Tenant -Evidence $lbCwStates[$lbState] -Long:($lbShape -eq 'long'))
        }
    }
    # ... and the booked arm, which the shipped list cannot reach (the pair saves less a month than Intune Plan 1 costs): Business Premium priced so that the pair saves 10.00 a month.
    $lbSavedPrices = @{ SPB = $script:cwSku.MonthlyPrices['SPB'] }
    try {
        $script:cwSku.MonthlyPrices['SPB'] = 22.74d
        New-CwCase 'lb-260-synthetic-none' '260-BizPremiumSecurityWaste.ps1' (New-Lb260Ctx) (New-Lb260Tenant)
        New-CwCase 'lb-260-synthetic-netted' '260-BizPremiumSecurityWaste.ps1' (New-Lb260Ctx) (New-Lb260Tenant -Evidence 'Covered')
    } finally { $script:cwSku.MonthlyPrices['SPB'] = $lbSavedPrices['SPB'] }

    # 255: the seats of the Lane A cases (a Microsoft 365 E3 holder on the web and mobile apps), in the states the owner's rules turn on.
    $lbCw255States = [ordered]@{ absent = 'Absent'; notcovered = 'NotCovered'; possible = 'Possible'; netted = 'Covered'; unknown = 'UnknownScope'; unknownother = 'UnknownOther'; unreach = 'Unresolved' }
    foreach ($lbState in $lbCw255States.Keys) {
        $lbEv = $lbCw255States[$lbState]
        $lbT = New-La255Tenant; $lbT.IntuneAppProtection = New-LbCwEvidence $lbEv
        New-CwCase "lb-255-plain-$lbState" '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) $lbT
        $lbT = New-La255Tenant -Labels; $lbT.IntuneAppProtection = New-LbCwEvidence $lbEv
        New-CwCase "lb-255-scoped-$lbState" '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0 -Scoped) $lbT
        $lbT = New-La255Tenant -Labels -CaUnloaded; $lbT.IntuneAppProtection = New-LbCwEvidence $lbEv
        New-CwCase "lb-255-caunk-$lbState" '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) $lbT
    }
    foreach ($lbState in @('possible', 'netted', 'unknown', 'unreach')) {
        $lbT = New-La255Tenant; $lbT.IntuneAppProtection = New-LbCwEvidence $lbCw255States[$lbState]
        New-CwCase "lb-255-dev-$lbState" '255-E3ToE1Downgrade.ps1' (New-La255Ctx 3) $lbT
    }
    foreach ($lbState in @('netted', 'unknown')) {
        $lbT = New-La255Tenant -DevicesUnloaded; $lbT.IntuneAppProtection = New-LbCwEvidence $lbCw255States[$lbState]
        New-CwCase "lb-255-unloaded-$lbState" '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) $lbT
    }
    # ... and the zero card, which the shipped list cannot reach for Microsoft 365 E3 either: Intune Plan 1 priced above what the downgrade saves.
    $lbSavedPrices = @{ INTUNE_A = $script:cwSku.MonthlyPrices['INTUNE_A'] }
    try {
        $script:cwSku.MonthlyPrices['INTUNE_A'] = [decimal]35.00
        $lbT = New-La255Tenant; $lbT.IntuneAppProtection = New-LbCwEvidence 'Covered'
        New-CwCase 'lb-255-synthetic-zero' '255-E3ToE1Downgrade.ps1' (New-La255Ctx 0) $lbT
    } finally { $script:cwSku.MonthlyPrices['INTUNE_A'] = $lbSavedPrices['INTUNE_A'] }

    # 225: the zero-device arms in the states that change the note.
    foreach ($lbArm in @(@{ Key = 'std'; Sku = 'INTUNE_A' }, @{ Key = 'ems3'; Sku = 'EMS' }, @{ Key = 'ems5'; Sku = 'EMSPREMIUM' })) {
        foreach ($lbState in @(@{ Key = 'absent'; Ev = 'Absent' }, @{ Key = 'present'; Ev = 'Covered' }, @{ Key = 'unknown'; Ev = 'UnknownScope' })) {
            $lbT = New-La225Tenant; $lbT.IntuneAppProtection = New-LbCwEvidence $lbState.Ev
            New-CwCase "lb-225-$($lbArm.Key)-$($lbState.Key)" '225-IntuneShelfware.ps1' (New-La225Ctx @($lbArm.Sku)) $lbT
        }
    }

    # -- Lane B (B2, round 2, 2026-11-03): 256 (EXO_ONLY_DOWNGRADE) follows the same app-protection rule whenever its downgrade removes Intune entitlement. Every case (lc-256-*) is the REAL
    #    Evaluate output through Build-UserRow, rendered with the others (the last Describe of the file asserts them). The twin of each case is the same seat with NO evidence key (lc-256-*-none: the
    #    card master writes, the NOT RUN card). Seats: a Microsoft 365 E3 holder who shows email activity only (the plain card), Business Premium (the seat 260's rule never reached), the longest
    #    realistic card (a -SkipEXO run: the Defender for Office 365 precaution, the unverified-Exchange note and the Plan 2 comparison), a litigation hold (the Plan 2 route), a desktop activation
    #    (the review card), an EMS co-holder (the survivor), and two seats that must NOT move: Office 365 E3 (no Intune in its own row) and a Cloud PC holder (the prerequisite card returns before the leg).
    function script:New-Lc256Ctx {
        param([string[]]$Skus = @('SPE_E3'), [switch]$Hold, [switch]$Cpc, [switch]$Mdo)
        $c = New-CwCtx $Skus
        $c.TeamsTotal = 0; $c.UsesDesktop = $false; $c.UsesWeb = $false; $c.UsesMobile = $false
        $c.SPTotal = 0; $c.ODTotal = 0
        $c.EmailTotal = 20; $c.HasAnyActivity = $true
        $c.HasArchiveMailbox = $false; $c.IsLitigationHold = [bool]$Hold; $c.ArchiveStatus = 'None'
        # Audit finding 26: a MEASURED empty OneDrive, so these cards are the ones master writes (the class default is an account with no
        # usage row, where a booked 256 card adds its storage disclosure sentence).
        $c.ODUsage = [PSCustomObject]@{ 'Storage Used (Byte)' = '0'; 'File Count' = '0' }; $c.ODUsedBytes = 0; $c.ODFileCount = 0
        $c.MailboxSizeMB = 1000
        if ($Cpc) { $c.HasCpcEnterprise = $true }
        if ($Mdo) { $c.MdoCoverageNonBuiltIn = $true }
        return $c
    }
    function script:New-Lc256Tenant {
        param([string]$Evidence = '', [switch]$Long, [switch]$Activation, [switch]$NoActivationsData)
        $t = if ($Long) { New-CwTenant -ExoUnverified -MdoUnchecked } else { New-CwTenant }
        if ($NoActivationsData) { $t.AvailableData = @($t.AvailableData | Where-Object { $_ -ne 'ActivationsData' }) }
        if ($Activation) { $t.Lookups.Activations[$script:cwUpn] = @([pscustomobject]@{ 'Product Type' = 'Microsoft 365 Apps for enterprise'; 'Windows' = '1'; 'Mac' = '0' }) }
        if ($Evidence) { $t.IntuneAppProtection = New-LbCwEvidence $Evidence }
        return $t
    }
    $lcCwStates = [ordered]@{ none = ''; absent = 'Absent'; notcovered = 'NotCovered'; possible = 'Possible'; covered = 'Covered'; unknown = 'UnknownScope'; unknownother = 'UnknownOther'; unreach = 'Unresolved' }
    foreach ($lcState in $lcCwStates.Keys) {
        New-CwCase "lc-256-e3-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence $lcCwStates[$lcState])
    }
    foreach ($lcState in @('none', 'covered', 'unknown', 'unreach')) {
        $lcEv = $lcCwStates[$lcState]
        New-CwCase "lc-256-spb-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPB')) (New-Lc256Tenant -Evidence $lcEv)
        New-CwCase "lc-256-long-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence $lcEv -Long)
        New-CwCase "lc-256-hold-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx -Hold) (New-Lc256Tenant -Evidence $lcEv)
        New-CwCase "lc-256-activ-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence $lcEv -Activation)
        New-CwCase "lc-256-cpc-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPE_E3', 'CPC_E_2C_8GB_128GB') -Cpc) (New-Lc256Tenant -Evidence $lcEv)
        New-CwCase "lc-256-ent-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('ENTERPRISEPACK')) (New-Lc256Tenant -Evidence $lcEv)
    }
    foreach ($lcState in @('none', 'covered', 'unknown')) {
        New-CwCase "lc-256-ems-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPE_E3', 'EMS')) (New-Lc256Tenant -Evidence $lcCwStates[$lcState])
    }
    # -- Lane B (B2, round 3, 2026-11-03): the cards the three review findings turned on. (B1) a source with no list price (the education A3 spelling): no saving was measured, so no card sets the cost of Intune
    #    Plan 1 against a worth; a COVERED account reads the figure-free sentence. (B2) master's own figure-free review cards -- the activations report missing, Defender for Office 365 with no price (below) -- print no
    #    savings figure, so a COVERED account reads the same figure-free sentence there and never "netted out of the savings figure". (B3) the Cloud PC prerequisite card, whose PROSE follows the leg: the net after the
    #    deduction where one is owed, no figure where the deduction takes it all (below), the evidence's sentence after the figure (an EMS co-holder keeps Intune: the survivor sentence).
    foreach ($lcState in @('none', 'covered', 'unknown')) {
        New-CwCase "lc-256-unpriced-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('M365EDU_A3_FACULTY')) (New-Lc256Tenant -Evidence $lcCwStates[$lcState])
    }
    foreach ($lcState in @('none', 'covered')) {
        New-CwCase "lc-256-noact-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence $lcCwStates[$lcState] -NoActivationsData)
    }
    foreach ($lcState in @('absent', 'possible')) {
        New-CwCase "lc-256-cpc-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPE_E3', 'CPC_E_2C_8GB_128GB') -Cpc) (New-Lc256Tenant -Evidence $lcCwStates[$lcState])
    }
    foreach ($lcState in @('none', 'covered')) {
        New-CwCase "lc-256-cpcems-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPE_E3', 'EMS', 'CPC_E_2C_8GB_128GB') -Cpc) (New-Lc256Tenant -Evidence $lcCwStates[$lcState])
    }
    # ... and the cards the shipped price list cannot reach: Intune Plan 1 priced above what the downgrade saves (the zero card), at a price that leaves the primary figure positive and consumes the Plan 2
    # comparison figure, and with no list price at all.
    $lcSavedPrice = @{ Had = $script:cwSku.MonthlyPrices.ContainsKey('INTUNE_A'); Value = $script:cwSku.MonthlyPrices['INTUNE_A'] }
    try {
        $script:cwSku.MonthlyPrices['INTUNE_A'] = [decimal]100.00
        New-CwCase 'lc-256-synthetic-zero' '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence 'Covered')
        New-CwCase 'lc-256-synthetic-zero-long' '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence 'Covered' -Long)
        New-CwCase 'lc-256-cpc-zero' '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPE_E3', 'CPC_E_2C_8GB_128GB') -Cpc) (New-Lc256Tenant -Evidence 'Covered')
        $script:cwSku.MonthlyPrices['INTUNE_A'] = [decimal]12.00
        New-CwCase 'lc-256-synthetic-consumed' '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPB')) (New-Lc256Tenant -Evidence 'Covered' -Long)
        [void]$script:cwSku.MonthlyPrices.Remove('INTUNE_A')
        New-CwCase 'lc-256-synthetic-noprice' '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx) (New-Lc256Tenant -Evidence 'Covered')
        New-CwCase 'lc-256-cpc-noprice' '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx @('SPE_E3', 'CPC_E_2C_8GB_128GB') -Cpc) (New-Lc256Tenant -Evidence 'Covered')
    } finally {
        if ($lcSavedPrice.Had) { $script:cwSku.MonthlyPrices['INTUNE_A'] = $lcSavedPrice.Value } else { [void]$script:cwSku.MonthlyPrices.Remove('INTUNE_A') }
    }
    # Defender for Office 365 with no list price while the account is in its scope: a required netting that cannot be priced, so master books nothing and writes a review card with no savings figure.
    $lcSavedAtp = @{ Had = $script:cwSku.MonthlyPrices.ContainsKey('ATP_ENTERPRISE'); Value = $script:cwSku.MonthlyPrices['ATP_ENTERPRISE'] }
    try {
        [void]$script:cwSku.MonthlyPrices.Remove('ATP_ENTERPRISE')
        foreach ($lcState in @('none', 'covered')) {
            New-CwCase "lc-256-mdounp-$lcState" '256-ExoOnlyDowngrade.ps1' (New-Lc256Ctx -Mdo) (New-Lc256Tenant -Evidence $lcCwStates[$lcState])
        }
    } finally {
        if ($lcSavedAtp.Had) { $script:cwSku.MonthlyPrices['ATP_ENTERPRISE'] = $lcSavedAtp.Value } else { [void]$script:cwSku.MonthlyPrices.Remove('ATP_ENTERPRISE') }
    }

    # -- Lane D (2026-11-03), the per-window grace: a licence whose OWN assignment state changed less than its arm's window ago is held back -- the card stays, at Savings 0, in the conditional voice. Every case is the REAL Evaluate
    #    of 095 / 176 / 178 on a seat whose licence dates come from the REAL Get-LoaLicenseStateEvidence (one fixed instant), through Build-UserRow, rendered with the others (the last Describe asserts them).
    #    095, on four arms and ten forms: Teams Premium without and with attendee activity (gd-tp, gd-tp-att), Audio Conferencing on a 60-day call log, without and with ordinary phone calls on the account (gd-ac, gd-ac-calls), the activation arm for Visio and Project (gd-visio, gd-project), the generic arm
    #    for Visio Plan 1, Project Online Essentials and Power BI Pro without the Power BI token (gd-visioweb, gd-projess, gd-pbi095); 176 (gd-176); 178 fully deferred on one licence
    #    (gd-178-one), on three with the most days left on the add-on (gd-178-all), on the add-on spelling (gd-178-addon) and partly deferred (gd-178-part: the Premium Per User licence held back, the Pro booked; gd-178-part2: two legs held back,
    #    one booked), and the add-on held back with the Pro-bearing licences under it held back too (gd-178-with1, gd-178-with2). The controls (-ctl) are the same seats with the evidence at 400 days: the booked card each arm wrote before the rule.
    $script:cwGraceRun = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)
    # The evidence of when each licence's own state changed, through the REAL builder: part number -> age in days.
    function script:Set-GdEvidence {
        param([UserContext]$Ctx, [hashtable]$Ages)
        $rows = [System.Collections.Generic.List[object]]::new()
        $partOf = @{}
        $number = 0
        foreach ($part in $Ages.Keys) {
            $number++
            $skuId = '00000000-0000-0000-0000-{0:D12}' -f $number
            $partOf[$skuId] = $part
            $stamp = $script:cwGraceRun.Subtract([timespan]::FromTicks([long][math]::Round([double]$Ages[$part] * [timespan]::TicksPerDay))).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            $rows.Add(@{ skuId = $skuId; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $stamp })
        }
        $Ctx.LicenseStateAsOfUtc = $script:cwGraceRun
        $Ctx.LicenseStateBySku = (Get-LoaLicenseStateEvidence -AssignmentStates $rows.ToArray() -SkuIdToPartNumber $partOf -AsOfUtc $script:cwGraceRun)
        return $Ctx
    }
    function script:New-GdSeat {
        param([string[]]$Skus, [hashtable]$Ages, [hashtable]$Set = @{})
        $c = New-CwAddOnSeat $Skus $Set
        $c.HasAnyActivity = $true
        return (Set-GdEvidence $c $Ages)
    }
    # The tenant of the Audio Conferencing arm: the call log collected and whole, this account's profile an authoritative zero conference dial-in (with -Calls ordinary phone calls on it), read over -Window days.
    function script:New-GdPstnTenant {
        param([int]$Window, [int]$Calls = 0)
        $t = New-CwTenant
        $t.AvailableData = [string[]]@(@($t.AvailableData) + 'PstnData')
        $t.PstnCallProfile = @{ $script:cwUpn = @{ Domestic = $Calls; International = 0; Unknown = 0; Total = $Calls; Conference = 0; DirectRouting = 0 } }
        $t.PstnDataComplete = $true; $t.PstnDirectRoutingLoaded = $true; $t.PstnDirectRoutingComplete = $true; $t.PstnWindowDays = $Window
        return $t
    }
    # The tenant of the Power BI cards: the activity token, a COMPLETE log over -Window days in which this account did nothing (no profile row), one shared workspace on an F64 capacity.
    function script:New-GdPbiTenant {
        param([int]$Window = 27)
        $t = New-CwTenant
        $t.AvailableData = [string[]]@(@($t.AvailableData) + 'PbiActivityData')
        $t.PbiActivityLoaded = $true; $t.PbiActivityComplete = $true; $t.PbiActivityWindowDays = $Window; $t.PbiActivityDaysRead = $Window + 1
        $t.PbiActivityProfile = @{}; $t.PbiDatasetMap = @{}; $t.PbiWorkspaceMapComplete = $true; $t.HasQualifyingPbiCapacity = $true
        $t.PbiWorkspaceMap = @{ 'ws-f64' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = 'F64'; CapacityState = 'Active'; AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true }  }
        return $t
    }
    $gdMature = 400
    $gdQuiet = @{}
    # 095, Teams Premium: the organiser arm, without and with attendee activity (the two booking sub-arms the rule defers)
    New-CwCase 'gd-tp' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = 5 } @{ TeamsMeetingsOrganized = 0 }) (New-CwTenant)
    New-CwCase 'gd-tp-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = $gdMature } @{ TeamsMeetingsOrganized = 0 }) (New-CwTenant)
    New-CwCase 'gd-tp-att' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = 5 } @{ TeamsMeetingsOrganized = 0; TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-tp-att-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'Microsoft_Teams_Premium') @{ Microsoft_Teams_Premium = $gdMature } @{ TeamsMeetingsOrganized = 0; TeamsTotal = 45 }) (New-CwTenant)
    # 095, Audio Conferencing on a 60-day call log (the window is the log's, not the report period's)
    New-CwCase 'gd-ac' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'MCOMEETADV') @{ MCOMEETADV = 50 }) (New-GdPstnTenant 60)
    New-CwCase 'gd-ac-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'MCOMEETADV') @{ MCOMEETADV = $gdMature }) (New-GdPstnTenant 60)
    New-CwCase 'gd-ac-calls' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'MCOMEETADV') @{ MCOMEETADV = 50 }) (New-GdPstnTenant 60 -Calls 3)
    New-CwCase 'gd-ac-calls-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'MCOMEETADV') @{ MCOMEETADV = $gdMature }) (New-GdPstnTenant 60 -Calls 3)
    # 095, the activation arm (a fixed 30 days)
    New-CwCase 'gd-visio' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'VISIOCLIENT') @{ VISIOCLIENT = 12 } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-visio-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'VISIOCLIENT') @{ VISIOCLIENT = $gdMature } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-project' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'PROJECTPROFESSIONAL') @{ PROJECTPROFESSIONAL = 12 } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-project-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'PROJECTPROFESSIONAL') @{ PROJECTPROFESSIONAL = $gdMature } @{ TeamsTotal = 45 }) (New-CwTenant)
    # 095, the generic arm: the three named standalone sub-arms (no Power BI token for the Pro), and a priced standalone no named branch takes
    New-CwCase 'gd-visioweb' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'VISIOONLINE_PLAN1') @{ VISIOONLINE_PLAN1 = 5 } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-visioweb-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'VISIOONLINE_PLAN1') @{ VISIOONLINE_PLAN1 = $gdMature } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-projess' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'PROJECTESSENTIALS') @{ PROJECTESSENTIALS = 5 } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-projess-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'PROJECTESSENTIALS') @{ PROJECTESSENTIALS = $gdMature } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-pbi095' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = 5 } @{ TeamsTotal = 45 }) (New-CwTenant)
    New-CwCase 'gd-pbi095-ctl' '095-Shelfware.ps1' (New-GdSeat @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-CwTenant)
    # 176, one Pro on a complete log (27 days)
    New-CwCase 'gd-176' '176-PowerBiActivityRightsize.ps1' (New-GdSeat @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = 5 } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-176-ctl' '176-PowerBiActivityRightsize.ps1' (New-GdSeat @('SPE_E3', 'POWER_BI_PRO') @{ POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    # 178, fully deferred on one licence, on three (the add-on has the most days left and leads) and on the add-on spelling; partly deferred on one and on two legs
    New-CwCase 'gd-178-one' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER') @{ PBI_PREMIUM_PER_USER = 5 } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-one-ctl' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER') @{ PBI_PREMIUM_PER_USER = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-all' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER = 9; PBI_PREMIUM_PER_USER_ADDON = 3; POWER_BI_PRO = 20 } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-all-ctl' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER = $gdMature; PBI_PREMIUM_PER_USER_ADDON = $gdMature; POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-addon' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER_ADDON = 4; POWER_BI_PRO = 15 } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-part' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-part-ctl' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER = $gdMature; POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-part2' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER = 6; PBI_PREMIUM_PER_USER_ADDON = $gdMature; POWER_BI_PRO = 14 } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    #    The add-on held back on its own clock with nothing Pro-bearing left under it (T4d): the mature Pro (gd-178-with1), or the mature Premium Per User licence and the mature Pro (gd-178-with2), are held back WITH it.
    New-CwCase 'gd-178-with1' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)
    New-CwCase 'gd-178-with2' '178-PowerBiPpuActivityReview.ps1' (New-GdSeat @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') @{ PBI_PREMIUM_PER_USER = $gdMature; PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = $gdMature } @{ TeamsTotal = 45 }) (New-GdPbiTenant)

    # -- Audit finding 37: the Exchange data loss prevention sentences, on the real 120 / 275 / 130 / 260 cards --
    function script:New-CwDlpData {
        param([string]$State = 'clear')
        $policy = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'Enable'; Enabled = $true
            ExchangeLocation = @('All'); ExchangeSender = @(); ExchangeSenderException = @(); ExchangeSenderMemberOf = @()
            ExchangeSenderMemberOfException = @(); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @() }
        if ($State -eq 'simulation') { $policy.Mode = 'TestWithNotifications' }
        if ($State -eq 'unresolved') { $policy.ExchangeLocation = @('someone@contoso.com') }
        $read = ($State -ne 'denied')
        @{ Loaded = $true; DlpPoliciesLoaded = $read; DlpReadState = $(if ($read) { 'Complete' } else { 'AccessDenied' })
           DlpPolicies = @($(if ($State -in 'covered', 'simulation', 'unresolved') { $policy })); DlpUserScope = @{}; DlpSenderGroups = @{} }
    }
    function script:New-CwDlpCtx {
        param([string[]]$Skus = @('EXCHANGEENTERPRISE'), [switch]$Silent, [switch]$Legacy)
        $c = New-CwCtx $Skus
        $c.MailboxSizeMB = 5120; $c.HasArchiveMailbox = $false; $c.HoldEvidenceState = ''; $c.HoldEvidenceKinds = [string[]]@()
        $c.Mailbox = [pscustomobject]@{ x = 1 }; $c.Email = [pscustomobject]@{ x = 1 }; $c.EmailIntensity = 'Low'
        if (-not $Silent) { $c.EmailTotal = 10; $c.EmailSend = 5; $c.EmailReceive = 5 }
        # The silent mailbox has the row a real feed gives, meeting columns included (audit finding 28): a row without them makes 275 add
        # its missing-column sentence, which is not the card this case renders.
        if ($Silent) { $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0'; 'Meeting Created Count' = '0'; 'Meeting Interacted Count' = '0' } }
        if ($Legacy) { $c.EmailApp = [pscustomobject]@{ 'POP3 App' = 'True' } }
        return $c
    }
    function script:New-CwDlpTenant {
        param([string]$State = 'clear')
        $t = New-CwTenant
        $t.UserLicenseOffTokensMap = @{}
        if ($State -ne 'skipped') { $t.ComplianceData = New-CwDlpData $State } else { $t.Remove('ComplianceData') }
        return $t
    }
    foreach ($state in 'clear', 'covered', 'denied', 'skipped', 'simulation', 'unresolved') {
        New-CwCase "dlp-120-$state" '120-ExoRightSizing.ps1' (New-CwDlpCtx) (New-CwDlpTenant $state)
    }
    New-CwCase 'dlp-120-survivor' '120-ExoRightSizing.ps1' (New-CwDlpCtx @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE')) (New-CwDlpTenant 'covered')
    New-CwCase 'dlp-120-survivors' '120-ExoRightSizing.ps1' (New-CwDlpCtx @('EXCHANGEENTERPRISE', 'SHAREPOINTENTERPRISE', 'WACONEDRIVEENTERPRISE')) (New-CwDlpTenant 'covered')
    foreach ($state in 'clear', 'covered') {
        New-CwCase "dlp-275-$state" '275-StandaloneExoShelfware.ps1' (New-CwDlpCtx -Silent) (New-CwDlpTenant $state)
        New-CwCase "dlp-130-$state" '130-LegacyServiceAccount.ps1' (New-CwDlpCtx -Legacy) (New-CwDlpTenant $state)
    }
    # Audit finding 28: the held 275 card on a feed without the meeting columns carries the missing-column sentence too.
    $c = New-CwDlpCtx -Silent; $c.Email = [pscustomobject]@{ 'Send Count' = '0'; 'Receive Count' = '0'; 'Read Count' = '0' }
    New-CwCase 'dlp-275-covered-nocal' '275-StandaloneExoShelfware.ps1' $c (New-CwDlpTenant 'covered')
    foreach ($read in @($true, $false)) {
        foreach ($teams in @($false, $true)) {
            $c = New-CwCtx @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'); $c.MatchedScopedCaPolicy = $false; $c.ManagedDeviceCount = 0
            $t = New-CwTenant; $t.ManagedDevicesLoaded = $true
            $t.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $true; DlpPoliciesLoaded = $read; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
                DlpPolicyCount = 1; DlpHasE3Coverage = $true; DlpHasE5Coverage = $false; DlpHasE3Any = $true; DlpHasE5Any = $teams
                DlpE5ScopedWorkloads = $(if ($teams) { 'Teams Chat' } else { '' }); DlpUserScope = @{}; DlpGroupScopeCount = 0 }
            New-CwCase "dlp-260-$(if ($teams) { 'teams-' })$(if ($read) { 'whole' } else { 'partial' })" '260-BizPremiumSecurityWaste.ps1' $c $t
        }
    }
    # A premium All whose narrowing settings the audit did not read.
    $c = New-CwCtx @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'); $c.MatchedScopedCaPolicy = $false; $c.ManagedDeviceCount = 0
    $t = New-CwTenant; $t.ManagedDevicesLoaded = $true
    $t.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $true; DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
        DlpPolicyCount = 1; DlpHasE3Coverage = $true; DlpHasE5Coverage = $false; DlpHasE3Any = $true; DlpHasE5Any = $true
        DlpE5ScopedWorkloads = 'Teams Chat'; DlpUserScope = @{}; DlpGroupScopeCount = 0
        DlpPolicies = @([pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'Enable'; TeamsLocation = @('All') }) }
    New-CwCase 'dlp-260-teams-unread' '260-BizPremiumSecurityWaste.ps1' $c $t
    # 285 beside tenant-wide E3-level DLP: no premium policy read, one for some users, and an account in a scoped policy.
    foreach ($case in @(
        @{ Name = 'dlp-285-overlap-none'; Scoped = ''; Held = '' }
        @{ Name = 'dlp-285-overlap-both'; Scoped = 'Endpoint DLP, Teams Chat'; Held = '' }
        @{ Name = 'dlp-285-scope-both'; Scoped = 'Endpoint DLP, Teams Chat'; Held = 'OneDrive' }
        @{ Name = 'dlp-285-scope-premium'; Scoped = 'Teams Chat'; Held = 'Teams Chat' }
    )) {
        $c = New-CwCtx @('SPE_E5'); $c.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }; $c.TeamsChatMsg = 12
        $scope = @{}
        if ($case.Held) {
            $held = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$held.Add($case.Held)
            $scope[$c.UPN] = @{ Policies = @('Synthetic policy'); Workloads = $held }
        }
        $t = New-CwTenant
        $t.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $true; DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
            DlpPolicyCount = 2; DlpHasE3Coverage = $true; DlpHasE5Coverage = $false; DlpHasE3Any = $true; DlpHasE5Any = [bool]$case.Scoped
            DlpE3Workloads = 'Exchange'; DlpE5ScopedWorkloads = $case.Scoped; DlpUserScope = $scope; DlpGroupScopeCount = 0 }
        New-CwCase $case.Name '285-PurviewUnderutilized.ps1' $c $t
    }

    # 260 and 285 beside no policy, policies turned off and policies in simulation.
    $cwOff = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'Disable'; ExchangeLocation = @('All') }
    $cwSim = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'TestWithNotifications'; ExchangeLocation = @('All'); ExchangeSender = @(); ExchangeSenderException = @()
        ExchangeSenderMemberOf = @(); ExchangeSenderMemberOfException = @(); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @(); PolicyRBACScopes = @() }
    foreach ($case in @(
        @{ Name = 'dlp-260-none'; Skus = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'); File = '260-BizPremiumSecurityWaste.ps1'; Policies = @(); E3 = $false }
        @{ Name = 'dlp-260-off'; Skus = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'); File = '260-BizPremiumSecurityWaste.ps1'; Policies = @($cwOff); E3 = $false }
        @{ Name = 'dlp-285-off'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policies = @($cwOff); E3 = $false }
        @{ Name = 'dlp-285-simulation'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policies = @($cwSim); E3 = $true }
    )) {
        $c = New-CwCtx $case.Skus; $c.MatchedScopedCaPolicy = $false; $c.ManagedDeviceCount = 0
        $c.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
        $t = New-CwTenant; $t.ManagedDevicesLoaded = $true
        $t.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $true; DlpPoliciesLoaded = $true; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
            DlpPolicies = @($case.Policies); DlpPolicyCount = @($case.Policies).Count; DlpHasE3Coverage = $case.E3; DlpHasE5Coverage = $false; DlpHasE3Any = $case.E3; DlpHasE5Any = $false
            DlpE3Workloads = $(if ($case.E3) { 'Exchange' } else { '' }); DlpE5ScopedWorkloads = ''; DlpUserScope = @{}; DlpGroupScopeCount = 0 }
        New-CwCase $case.Name $case.File $c $t
    }

    # Premium DLP on All in simulation mode (260, 285), a policy that names the account in simulation mode, and the unresolved-entry note.
    $cwTeamsSim = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'TestWithNotifications'; ExchangeLocation = @(); ExchangeSender = @(); ExchangeSenderException = @(); ExchangeSenderMemberOf = @()
        ExchangeSenderMemberOfException = @(); ExchangeAdaptiveScopes = @(); ExchangeAdaptiveScopesException = @(); TeamsLocation = @('All'); TeamsLocationException = @()
        TeamsAdaptiveScopes = @(); TeamsAdaptiveScopesException = @(); PolicyRBACScopes = @() }
    $cwTeamsNamedSim = [pscustomobject]@{ Name = 'Synthetic policy'; Mode = 'TestWithNotifications'; TeamsLocation = @($script:cwUpn) }
    $cwTeamsNarrowed = [pscustomobject]@{ Name = 'Narrowed policy'; Mode = 'Enable'; TeamsLocation = @('All'); TeamsLocationException = @('other@test.invalid') }
    foreach ($case in @(
        @{ Name = 'dlp-260-premium-sim'; Skus = @('SPB', 'M365_PURVIEW_SUITE_BUSINESS'); File = '260-BizPremiumSecurityWaste.ps1'; Policy = $cwTeamsSim; E3 = $true; Held = '' }
        @{ Name = 'dlp-285-premium-sim'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policy = $cwTeamsSim; E3 = $true; Held = '' }
        @{ Name = 'dlp-285-premium-sim-alone'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policy = $cwTeamsSim; E3 = $false; Held = '' }
        @{ Name = 'dlp-285-named-sim'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policy = $cwTeamsNamedSim; E3 = $false; Held = 'Teams Chat' }
        @{ Name = 'dlp-285-entries'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policy = $null; E3 = $false; Held = '' }
        @{ Name = 'dlp-285-named-sim-reach'; Skus = @('SPE_E5'); File = '285-PurviewUnderutilized.ps1'; Policy = @($cwTeamsNamedSim, $cwTeamsNarrowed); E3 = $false; Held = 'Teams Chat' }
    )) {
        $c = New-CwCtx $case.Skus; $c.MatchedScopedCaPolicy = $false; $c.ManagedDeviceCount = 0; $c.TeamsChatMsg = 12
        $c.Capabilities = @{ eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true }
        $scope = @{}
        if ($case.Held) {
            $held = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$held.Add($case.Held)
            $scope[$c.UPN] = @{ Policies = @('Synthetic policy'); Workloads = $held }
        }
        $t = New-CwTenant; $t.ManagedDevicesLoaded = $true
        $t.ComplianceData = @{ Loaded = $true; HasAnyPurviewConfig = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; SensitivityLabelsLoaded = $true; RetentionPoliciesLoaded = $true
            DlpPolicies = @($case.Policy | Where-Object { $_ }); DlpPolicyCount = 2; DlpHasE3Coverage = $case.E3; DlpHasE5Coverage = [bool]($case.Policy -eq $cwTeamsSim)
            DlpHasE3Any = $true; DlpHasE5Any = [bool]$case.Policy; DlpE3Workloads = $(if ($case.E3) { 'Exchange' } else { '' })
            DlpE5ScopedWorkloads = $(if ($case.Policy) { 'Teams Chat' } else { '' }); DlpUserScope = $scope
            DlpGroupScopeCount = $(if ($case.Name -eq 'dlp-285-entries') { 3 } else { 0 }) }
        New-CwCase $case.Name $case.File $c $t
    }

    # Synthetic texts that prove the checks below can FAIL (the vacuous-guard class), carried through the
    # same node run as rows of their own. syn-hold-standalone is the real plain Business Premium hold card with
    # its disclosure moved out of the money sentence into a sentence of its own: the shape cubic found at eight bullets.
    $holdText = [string]$script:cwRows['hb-bp-plain-mixed'].Assessment
    $inlineText = Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced $false -Inline
    $standaloneText = Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced $false
    if (-not $holdText.Contains("$inlineText.")) { throw 'hb-bp-plain-mixed does not carry the parenthetical, so the standalone synthetic card would prove nothing' }
    # syn-lsa-unsplit is the real 130 card of two audit-log legs on a partial read with its evidence sentence put back into ONE sentence with the working-user sentence (the
    # wording before R4); syn-long-bullet is a plain 45-word first bullet. Both prove the 40-word check of the audit-log rows below can FAIL.
    $unsplitText = ([string]$script:cwRows['al-lsa-web-2p'].Assessment).Replace('). A working user, not just a background integration, may be behind the legacy-protocol pattern.', ') -- a working user, not just a background integration, may be behind the legacy-protocol pattern.')
    if ($unsplitText -ceq [string]$script:cwRows['al-lsa-web-2p'].Assessment) { throw 'al-lsa-web-2p does not carry the split evidence sentence, so the unsplit synthetic card would prove nothing' }
    $longBulletText = 'A long sentence ' + ('word ' * 40) + 'ends here. A short one follows.'
    $synthetic = [ordered]@{
        'syn-pronoun'          = 'No list price is on file for Contoso Suite. It is not counted in this figure.'
        'syn-trailing'         = "The licence is held. Potential annual savings: $($script:cwEur)10.00. No list price is on file for Contoso Suite, so it is not counted in this figure."
        'syn-leading'          = "The licence is held. No list price is on file for Contoso Suite, so it is not counted in this figure. Potential annual savings: $($script:cwEur)10.00."
        'syn-eight'            = 'The first sentence stands here. The second sentence stands here. The third sentence stands here. The fourth sentence stands here. The fifth sentence stands here. The sixth sentence stands here. The seventh sentence stands here. The eighth sentence stands here.'
        'syn-hold-standalone'  = $holdText.Replace("$inlineText.", ".$standaloneText")
        'syn-lsa-unsplit'      = $unsplitText
        'syn-long-bullet'      = $longBulletText
    }

    $script:cwCards = @{}
    $script:cwTexts = @{}
    # Top-level variables are discovery-phase only in Pester 5, so the run phase asks again.
    if ([bool](Get-Command node -ErrorAction SilentlyContinue)) {
        $folder = Join-Path $TestDrive 'card-wording-render'
        New-Item -ItemType Directory -Force -Path $folder | Out-Null
        $rows = @($script:cwRows.Values)
        $rows | Export-Csv -LiteralPath (Join-Path $folder 'M365_LicenseOptimization_20990101_000000.csv') -NoTypeInformation -Encoding UTF8
        & "$PSScriptRoot\..\postprocess\M365-Heatmap.ps1" -OutputFolder $folder *> $null
        $htmlPath = Get-ChildItem -LiteralPath $folder -Filter 'M365_OptimizationHeatmap_*.html' | Select-Object -First 1 -ExpandProperty FullName
        if (-not $htmlPath) { throw 'Heatmap emitted no HTML' }
        $html = Get-Content -Raw -LiteralPath $htmlPath
        $jobs = [System.Collections.Generic.List[object]]::new()
        foreach ($name in $script:cwRows.Keys) {
            $row = $script:cwRows[$name]
            $script:cwTexts[$name] = [string]$row.Assessment
            $jobs.Add([ordered]@{ name = $name; text = [string]$row.Assessment; tags = @($row.'All Tags' -split ';\s*' | Where-Object { $_ }); category = [string]$row.'Assessment Category' })
        }
        foreach ($name in $synthetic.Keys) {
            $script:cwTexts[$name] = $synthetic[$name]
            $jobs.Add([ordered]@{ name = $name; text = $synthetic[$name]; tags = @('DISABLED_ACCOUNT'); category = 'Disabled Account' })
        }
        $inputPath = Join-Path $folder 'cases.json'
        $outputPath = Join-Path $folder 'cards.json'
        [System.IO.File]::WriteAllText($inputPath, ($jobs | ConvertTo-Json -Depth 5 -AsArray), [System.Text.UTF8Encoding]::new($false))
        $js = @(
            Get-CwJsBlock $html 'const TAG_DISPLAY_LABELS =' 'const TAG_ROUTE_MAP ='
            Get-CwJsBlock $html 'const TAG_LABEL_STYLE_MAP =' 'function showTab('
            Get-CwJsBlock $html 'function escHtml(s)' '// ---- Universal sortable'
            Get-CwJsBlock $html 'function cleanBody(s)' 'function renderSubAlerts('
            Get-CwJsBlock $html 'function extractAmount(body)' 'const REC_LABEL_COLORS'
            Get-CwJsBlock $html 'function styleNotes(html)' '// TAG_DISPLAY_LABELS is declared'
            Get-CwJsBlock $html 'function getTagLabelStyle(tag)' '// Render a segment body'
            Get-CwJsBlock $html 'function formatRecBody(body)' 'function formatRec(raw, tags, category)'
            Get-CwJsBlock $html 'function formatRec(raw, tags, category)' 'function renderDashboard('
            "const fs = require('fs');"
            "const jobs = JSON.parse(fs.readFileSync($($inputPath | ConvertTo-Json -Compress), 'utf8'));"
            'const out = {};'
            'for (const j of jobs) { out[j.name] = formatRec(j.text, j.tags, j.category); }'
            "fs.writeFileSync($($outputPath | ConvertTo-Json -Compress), JSON.stringify(out), 'utf8');"
        ) -join "`n"
        $scriptPath = Join-Path $folder 'render-cards.js'
        [System.IO.File]::WriteAllText($scriptPath, $js, [System.Text.UTF8Encoding]::new($false))
        $raw = (& node $scriptPath 2>&1 | Out-String)
        if ($LASTEXITCODE -ne 0) { throw "formatRec failed in node: $raw" }
        $rendered = [System.IO.File]::ReadAllText($outputPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
        foreach ($card in $rendered.PSObject.Properties) { $script:cwCards[$card.Name] = [string]$card.Value }
    }

    # $KnownPronounLed names a bullet the card ALREADY rendered before this batch (not one of its
    # sentences): 010's qualifying hold arm says "That is achieved by deleting the user account ...", and its
    # switched-off Exchange plan arm says "That plan provides Litigation Hold, ...".
    function script:Assert-CwWholeBullets {
        param([string]$Name, [string[]]$KnownPronounLed = @(), [string[]]$KnownIrregular = @())
        $bullets = Get-CwBullets $script:cwCards[$Name]
        $bullets.Count | Should -BeGreaterThan 1 -Because "$Name : the card renders as a bullet list"
        foreach ($b in $bullets) {
            if ($KnownIrregular -notcontains $b) { $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Name : a bullet opens on a capital: $b" }
            $b | Should -Match '[.!?]$' -Because "$Name : a bullet is a whole sentence: $b"
            if (($KnownPronounLed -notcontains $b) -and ($KnownIrregular -notcontains $b)) {
                $b | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Name : a pronoun subject must not become its own bullet: $b"
            }
            # The one allowed exception to the 40-word budget (owner, 2026-12-19): the Defender-scoped conversion card of 030 and 040 states its two
            # paths as ONE bullet, so that the card stays within seven (the dashboard shows the semicolon between the paths as a comma). 47 words on a priced card; 66 is the longest the sentence can get (Path A
            # frees nothing AND the license has no price to quote), counted from the strings in the two scenario files.
            $wordLimit = if ($b -clike 'Two paths worth considering: Path A: *, Path B: *') { 66 } else { 40 }
            @($b -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual $wordLimit -Because "$Name : rendered bullet over $wordLimit words: $b"
        }
    }

    # The 7-bullet budget on one rendered card.
    function script:Assert-CwBulletBudget {
        param([string]$Case, [int]$Limit)
        $count = @(Get-CwBullets $script:cwCards[$Case]).Count
        $count | Should -BeLessOrEqual $Limit -Because "$Case : $count body bullets against a budget of $Limit"
    }
}

Describe 'The wording batch through the real dashboard chain (node, the emitted page)' {
    It 'the harness runs: every case rendered a card, and the checks can FAIL (a pronoun-led bullet is caught, a clause after a money sentence kills the chip, an eighth bullet breaks the budget)' -Skip:(-not $script:cwHasNode) {
        foreach ($name in $script:cwRows.Keys) { $script:cwCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        # non-vacuity of the pronoun check
        $bullets = Get-CwBullets $script:cwCards['syn-pronoun']
        @($bullets | Where-Object { $_ -match '^(It|Its|They|Their|This|That|These|Those)\b' }).Count | Should -Be 1 -Because 'the checker must be able to see a pronoun-led bullet'
        { Assert-CwWholeBullets 'syn-pronoun' } | Should -Throw
        # non-vacuity of the chip checks: a trailing money sentence chips, and a sentence after it takes the chip away
        (Get-CwChips $script:cwCards['syn-leading']) | Should -Be @("Potential annual savings: $($script:cwEur)10.00")
        @(Get-CwChips $script:cwCards['syn-trailing']).Count | Should -Be 0 -Because 'extractAmount anchors on the END of the body, so a clause after the money sentence unbadges it'
        # non-vacuity of the budget check: eight sentences are eight bullets, seven are allowed, and the real hold card with
        # its disclosure moved into a sentence of its own (the shape that rendered eight) is caught while the real card is not
        @(Get-CwBullets $script:cwCards['syn-eight']).Count | Should -Be 8
        { Assert-CwBulletBudget -Case 'syn-eight' -Limit 7 } | Should -Throw
        { Assert-CwBulletBudget -Case 'syn-eight' -Limit 8 } | Should -Not -Throw
        @(Get-CwBullets $script:cwCards['syn-hold-standalone']).Count | Should -Be (@(Get-CwBullets $script:cwCards['hb-bp-plain-mixed']).Count + 1)
        { Assert-CwBulletBudget -Case 'syn-hold-standalone' -Limit 7 } | Should -Throw
        { Assert-CwBulletBudget -Case 'hb-bp-plain-mixed' -Limit 7 } | Should -Not -Throw
    }

    It 'strict mode reaches the checks: reading a variable nobody set throws inside an It body, and did while the file was discovered' -ForEach @(@{ DiscoveryStrict = $cwDiscoveryStrict }) {
        $DiscoveryStrict | Should -BeTrue -Because 'the file-scope Set-StrictMode governs discovery'
        $threw = $false
        try { $null = $cwNobodySetThis } catch { $threw = $true }
        $threw | Should -BeTrue -Because 'Set-StrictMode at file scope does not reach BeforeAll or It in Pester 5; the file-level BeforeAll sets it again'
    }

    Context '010 -- the hold, unverified-Exchange and Defender-scoped cards' {
        It '<Case> renders whole bullets, the disclosure stands as one bullet of its own, and no figure is pulled out of it' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'review-mixed';    Mixed = $true }
            @{ Case = 'review-only';     Mixed = $false }
            @{ Case = 'defender-mixed';  Mixed = $true }
            @{ Case = 'defender-only';   Mixed = $false }
        ) {
            Assert-CwWholeBullets $Case
            $clause = (Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced (-not $Mixed)).Trim()
            $clause | Should -BeLike 'No list price is on file for*' -Because 'non-vacuity: the expected clause is the real one'
            $bullets = Get-CwBullets $script:cwCards[$Case]
            @($bullets | Where-Object { $_ -ceq $clause }).Count | Should -Be 1 -Because "$Case : the clause is exactly one whole bullet"
            @($bullets | Where-Object { $_ -match 'No list price' }).Count | Should -Be 1 -Because "$Case : and no other bullet carries a piece of it"
            # None of these cards ever carried a chip (their money is conditional prose or lives in the
            # row's figure), so a chip appearing now is a figure lifted out of the new sentence.
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : no figure is pulled out of the clause"
        }

        It '<Case> -- the hold card carries the disclosure inside its money sentence, as one whole bullet, and no figure is pulled out of it' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'hold-mixed';  Mixed = $true }
            @{ Case = 'hold-only';   Mixed = $false }
        ) {
            Assert-CwWholeBullets $Case -KnownPronounLed @('That is achieved by deleting the user account while the hold is active, and it retains all content for eDiscovery at no per-user cost.')
            $tail = if ($Mixed) { 'so it is not counted in this figure' } else { 'so no saving is counted for it' }
            $inline = (Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced (-not $Mixed) -Inline).Trim()
            $inline | Should -BeExactly "(no list price is on file for $($script:cwDynName), $tail)" -Because 'non-vacuity: the expected parenthetical is the real one'
            $bullets = Get-CwBullets $script:cwCards[$Case]
            @($bullets | Where-Object { $_ -match 'list price' }).Count | Should -Be 1 -Because "$Case : exactly one bullet carries the disclosure"
            @($bullets | Where-Object { $_ -match 'list price' -and $_ -match '^Annual savings (if conversion proceeds|once a reclaim path is established):' -and $_.EndsWith("$inline.", [StringComparison]::Ordinal) }).Count |
                Should -Be 1 -Because "$Case : and it is the money bullet, which ends with the parenthetical and its own full stop"
            @($bullets | Where-Object { $_ -ceq "$inline." -or $_ -match '^No list price' }).Count | Should -Be 0 -Because "$Case : no bullet of its own"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : the conditional label never chips, and no figure is pulled out of the disclosure"
        }

        It 'the IMPORTANT callout of <Case> still renders after the disclosure' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'hold-mixed' }, @{ Case = 'review-mixed' }, @{ Case = 'defender-mixed' }
        ) {
            $card = $script:cwCards[$Case]
            $clauseAt = $card.IndexOf('list price is on file', [StringComparison]::Ordinal)
            $importantAt = $card.IndexOf('<strong>Important:</strong>', [StringComparison]::Ordinal)
            $clauseAt | Should -BeGreaterThan 0
            $importantAt | Should -BeGreaterThan $clauseAt -Because "$Case : callouts are pinned after the bullets"
        }
    }

    Context '010 INACTIVE_HOLD -- the money bullet of every arm that carries the disclosure' {
        It '<Case>: one whole money bullet ends with the parenthetical and a full stop, nothing else names the price list, and nothing chips' -Skip:(-not $script:cwHasNode) -ForEach $cwMoneyRows {
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            # (PowerShell variables are case-insensitive: the row's $Money is the label, so the bullets get another name)
            $moneyBullets = @($bullets | Where-Object { $_.StartsWith($Money, [StringComparison]::Ordinal) })
            $moneyBullets.Count | Should -Be 1 -Because "$Case : the money line is one bullet"
            $euro = [regex]::Escape([string]$script:cwEur)
            $moneyBullets[0] | Should -MatchExactly ("^$([regex]::Escape($Money)) ${euro}[\d.,]+ \(no list price is on file for $([regex]::Escape($script:cwDynName)), $([regex]::Escape($Tail))\)\.$")
            @($bullets | Where-Object { $_ -match 'list price' }).Count | Should -Be 1 -Because "$Case : only the money bullet carries the disclosure"
            @($moneyBullets[0] -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : the folded sentence stays inside the 40-word budget"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : a conditional label never chips, and no figure is pulled out of the parenthetical"
        }
    }

    Context 'the 7-bullet budget -- every card the batch touched, on its longest realistic shape' {
        It '<Card> (<Name>): within the budget, or exactly as long as the same seat without the new wording, plus the <Extra> bullet(s) declared' -Skip:(-not $script:cwHasNode) -ForEach $cwBudgetRows {
            $script:cwTexts[$Case] | Should -BeLike "*$Marker*" -Because "$Case : the case reached the arm it is named for"
            # A row that no longer reaches the arm its old name described lists that arm's words as ABSENT (and says which rule keeps them out): the unread form is present, the arm's own words are not.
            foreach ($absentWords in @($Absent)) { $script:cwTexts[$Case] | Should -Not -BeLike "*$absentWords*" -Because "$Case : the case does not reach the arm its old name described -- $Why" }
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twin = @(Get-CwBullets $script:cwCards[$Twin])
            $twin.Count | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin rendered"
            $bullets.Count | Should -Be ($twin.Count + $Extra) -Because "$Case renders $($bullets.Count) bullets, its twin $Twin $($twin.Count): the batch adds $Extra"
            if ($Limit -gt 0) {
                Assert-CwBulletBudget -Case $Case -Limit $Limit
            } else {
                $twin.Count | Should -BeGreaterThan 7 -Because "$Twin is listed as over the budget WITHOUT the batch; if the card now fits, give the row a limit"
            }
        }

        It 'the plain non-Enterprise hold card sits exactly AT the limit: the money sentence is its seventh bullet (<Case>)' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'hb-p2-plain-mixed' }, @{ Case = 'hb-p1eoa-plain-mixed' }, @{ Case = 'hb-bp-plain-mixed' }
        ) {
            @(Get-CwBullets $script:cwCards[$Case]).Count | Should -Be 7 -Because "$Case : a two-sentence source clause makes seven bullets; a sentence of its own for the disclosure would be an eighth"
        }
    }

    Context '030 -- the zero-cost flat leg' {
        It 'a seat with a licence that has no list price renders the clause as one whole bullet; a recognised-free seat renders the old sentence' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'never-unpriced'
            Assert-CwWholeBullets 'never-free'
            $clause = (Get-UnpricedLicenseClause -Skus @($script:cwDyn) -NothingPriced $true).Trim()
            @(Get-CwBullets $script:cwCards['never-unpriced'] | Where-Object { $_ -ceq $clause }).Count | Should -Be 1
            $script:cwCards['never-unpriced'] | Should -Not -Match 'No financial impact'
            @(Get-CwBullets $script:cwCards['never-free'] | Where-Object { $_ -ceq 'No financial impact, cleanup candidate.' }).Count | Should -Be 1 -Because 'cleanBody turns the " -- " into a comma; the sentence is otherwise untouched'
            foreach ($name in @('never-unpriced', 'never-free')) { @(Get-CwChips $script:cwCards[$name]).Count | Should -Be 0 -Because "$name : the leg books nothing, so no chip" }
        }
    }

    Context 'a priced Dynamics 365 licence the audit counts aside (2026-10-12) -- the clause through the real chain' {
        It '<Case>: the hold card CLAIMS the licence and says so INSIDE its money sentence, as one whole bullet that quotes the claimed figure and ends with the parenthetical, and no figure is pulled out of it' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'ua-hb-ent-plain';     Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES') }
            @{ Case = 'ua-hb-ent-long';      Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES') }
            @{ Case = 'ua-hb-p2-plain';      Skus = @('EXCHANGEENTERPRISE', 'DYN365_ENTERPRISE_SALES') }
            @{ Case = 'ua-hb-p1eoa-plain';   Skus = @('EXCHANGESTANDARD', 'EXCHANGEARCHIVE_ADDON', 'DYN365_ENTERPRISE_SALES') }
            @{ Case = 'ua-hb-bp-plain';      Skus = @('SPB', 'DYN365_ENTERPRISE_SALES') }
            @{ Case = 'ua-hb-generic-plain'; Skus = @('DYN365_ENTERPRISE_SALES') }
            @{ Case = 'ua-hb-generic-long';  Skus = @('DYN365_ENTERPRISE_SALES') }
        ) {
            Assert-CwWholeBullets $Case -KnownPronounLed @('That is achieved by deleting the user account while the hold is active, and it retains all content for eDiscovery at no per-user cost.')
            $ctx = New-CwCtx $Skus
            $inline = (Get-UnassessedLicenceClause -Ctx $ctx -Claimed -Inline -Reason 'the account is disabled').Trim()
            $inline | Should -BeLike '(the account*, included in this figure because the account is disabled)' -Because 'non-vacuity: the expected parenthetical is the real one'
            $total = (ConvertTo-StableDecimal $ctx.AnnualCost) + (ConvertTo-StableDecimal $ctx.UnassessedAnnualCost)
            $bullets = Get-CwBullets $script:cwCards[$Case]
            @($bullets | Where-Object { $_ -match 'included in this figure because' }).Count | Should -Be 1 -Because "$Case : exactly one bullet carries the clause"
            @($bullets | Where-Object { $_ -match 'counts in spend' }).Count | Should -Be 0 -Because "$Case : a claiming card never also says the licence is not assessed"
            $money = @($bullets | Where-Object { $_ -match 'included in this figure because' -and $_ -match '^Annual savings (if conversion proceeds|once a reclaim path is established):' -and $_.EndsWith("$inline.", [StringComparison]::Ordinal) })
            $money.Count | Should -Be 1 -Because "$Case : and it is the money bullet, which ends with the parenthetical and its own full stop"
            $money[0] | Should -BeLike "*: $($script:cwEur)$($total.ToString('N2', [cultureinfo]::InvariantCulture)) (the account*" -Because "$Case : the money bullet quotes the claimed total, the card's own cost and the licence's yearly price together"
            if ($Case -notlike '*generic*') {
                # The qualifying text opens on the monthly amount of the figure the card books (the second fix round): the claimed total over 12, to the cent, never the
                # account's Microsoft 365 cost alone. The legs without a hold entitlement quote no monthly amount.
                $monthlyBullets = @($bullets | Where-Object { $_.StartsWith('Account is disabled but retains a paid license (', [StringComparison]::Ordinal) })
                $monthlyBullets.Count | Should -Be 1 -Because "$Case : non-vacuity: the qualifying card opens on its monthly amount"
                $monthlyBullets[0] | Should -BeLike "*($($script:cwEur)$(([math]::Round($total / 12, 2)).ToString('N2', [cultureinfo]::InvariantCulture))/mo) due to litigation hold.*" -Because "$Case : the monthly amount follows the annual figure the money bullet quotes"
                $monthlyBullets[0] | Should -Not -BeLike "*($($script:cwEur)$(((ConvertTo-StableDecimal $ctx.MonthlyCost)).ToString('N2', [cultureinfo]::InvariantCulture))/mo)*" -Because "$Case : and is not the Microsoft 365 cost alone"
            }
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : the conditional label never chips, and no figure is pulled out of the parenthetical"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be $total -Because "$Case : the row books the claimed figure"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Unassessed Licence Claimed (EUR)') | Should -Be ((ConvertTo-StableDecimal $ctx.UnassessedAnnualCost))
        }

        It '<Case>: the clause is one whole bullet of its own (claimed: <Claimed>), and no figure is pulled out of it' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'ua-rb';    Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES'); Claimed = $true;  Reason = 'the account is disabled' }
            @{ Case = 'ua-db';    Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES'); Claimed = $false; Reason = '' }
            @{ Case = 'ua-never'; Skus = @('DYN365_ENTERPRISE_SALES');           Claimed = $true;  Reason = 'the account shows no sign-in on record' }
            @{ Case = 'ua-nb';    Skus = @('DYN365_ENTERPRISE_SALES');           Claimed = $true;  Reason = 'the account shows no sign-in on record' }
            @{ Case = 'ua-guest'; Skus = @('DYN365_ENTERPRISE_SALES');           Claimed = $false; Reason = '' }
            @{ Case = 'cl-da';    Skus = @('SPE_E3', 'DYN365_ENTERPRISE_SALES'); Claimed = $true;  Reason = 'the account is disabled' }
        ) {
            Assert-CwWholeBullets $Case
            $ctx = New-CwCtx $Skus
            $clause = (Get-UnassessedLicenceClause -Ctx $ctx -Claimed:$Claimed -Reason $Reason).Trim()
            $likeness = if ($Claimed) { "*, included in this figure because $Reason." } else { '*that this audit counts in spend and does not assess, so *' }
            $clause | Should -BeLike $likeness -Because 'non-vacuity: the expected clause is the real one'
            $needle = if ($Claimed) { 'included in this figure because' } else { 'counts in spend' }
            $other = if ($Claimed) { 'counts in spend' } else { 'included in this figure because' }
            $bullets = Get-CwBullets $script:cwCards[$Case]
            @($bullets | Where-Object { $_ -ceq $clause }).Count | Should -Be 1 -Because "$Case : the clause is exactly one whole bullet"
            @($bullets | Where-Object { $_ -match $needle }).Count | Should -Be 1 -Because "$Case : and no other bullet carries a piece of it"
            @($bullets | Where-Object { $_ -match $other }).Count | Should -Be 0 -Because "$Case : a card says the licence is in the figure or that it is not, never both"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : none of these cards chipped before, so a chip is a figure lifted out of the clause"
            if ($Claimed) {
                # The row books the card's own cost plus the licence's price, and reports the licence's part in column 108.
                (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $ctx.AnnualCost) + (ConvertTo-StableDecimal $ctx.UnassessedAnnualCost)) -Because "$Case : the row books the claimed figure"
                (ConvertTo-StableDecimal $script:cwRows[$Case].'Unassessed Licence Claimed (EUR)') | Should -Be ((ConvertTo-StableDecimal $ctx.UnassessedAnnualCost))
            } else {
                (ConvertTo-StableDecimal $script:cwRows[$Case].'Unassessed Licence Claimed (EUR)') | Should -Be 0 -Because "$Case : a card that does not claim leaves column 108 at 0"
            }
        }

        It 'the zero-cost 030 card (and the free guest) say there is no Microsoft 365 licence cost, never "No financial impact" or "free SKU only"' -Skip:(-not $script:cwHasNode) {
            @(Get-CwBullets $script:cwCards['ua-never'] | Where-Object { $_ -ceq 'No Microsoft 365 license cost is involved, cleanup candidate.' }).Count | Should -Be 1 -Because 'cleanBody turns the " -- " into a comma'
            $script:cwCards['ua-never'] | Should -Not -Match 'No financial impact'
            @(Get-CwBullets $script:cwCards['ua-guest'] | Where-Object { $_ -ceq 'No Microsoft 365 license cost is involved.' }).Count | Should -Be 1
            $script:cwCards['ua-guest'] | Should -Not -Match 'free SKU only'
        }

        It '<Case> still chips the SAME figure as its twin without the Dynamics licence: the clause stands before the money sentence, which stays last' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'ua-teams'; Twin = 'ua-teams-ctl'; Chip = 'Annual savings: ' }
            @{ Case = 'ua-exo';   Twin = 'ua-exo-ctl';   Chip = 'Potential annual savings: ' }
            @{ Case = 'ua-room';  Twin = 'ua-room-ctl';  Chip = 'Potential annual savings: ' }
        ) {
            Assert-CwWholeBullets $Case
            $chips = @(Get-CwChips $script:cwCards[$Case])
            $twinChips = @(Get-CwChips $script:cwCards[$Twin])
            $twinChips.Count | Should -Be 1 -Because "$Twin : non-vacuity, the twin chips its figure"
            $twinChips[0] | Should -BeLike "$Chip*"
            $chips | Should -Be $twinChips
            $clause = (Get-UnassessedLicenceClause -Ctx (New-CwCtx @('SPE_E3', 'DYN365_ENTERPRISE_SALES'))).Trim()
            $clause | Should -BeLike '*counts in spend*' -Because 'non-vacuity'
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -match 'counts in spend' }).Count | Should -Be 1 -Because "$Case : the clause is one bullet"
        }
    }

    Context 'the booked cards of 030, 040 and 125 beside a priced Dynamics 365 licence (owner decision 2026-10-12) -- the clause through the real chain' {
        It '<Case>: the clause is one whole bullet of its own, exactly once (claimed: <Claims>); the euro badge is the card''s own figure and never the licence''s' -Skip:(-not $script:cwHasNode) -ForEach @(
            foreach ($arm in $cwBookedArms) { @{ Case = "bk-$($arm.Key)"; Twin = "bk-$($arm.Key)-ctl"; Chip = $arm.Chip; Savings = $arm.Savings; Admin = $arm.Admin; Known = $arm.Known; Marker = $arm.Marker; Claims = [bool]($arm.ContainsKey('Claims') -and $arm.Claims); Booked = [bool]($arm.ContainsKey('Booked') -and $arm.Booked); Reason = $(if ($arm.ContainsKey('Reason')) { [string]$arm.Reason } else { '' }) } }
        ) {
            $e3Annual = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'SPE_E3')) * 12, 2)
            $dynAnnual = [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'DYN365_ENTERPRISE_SALES')) * 12, 2)
            # The bullets these cards have always had that the whole-bullet rules flag: the evidence's "This pattern ..." and 040's "This may indicate ..."
            # (a sentence that opens on "This"), 040's pattern card opening on a lower-case "service account UPN pattern detected.", and the dormant admin
            # card's "This represents both unused license spend (...)" -- which, on a card that CLAIMS the licence, quotes the claimed total. None is the
            # clause; the clause is checked below as a bullet of its own.
            $known = @($Known)
            if ($Admin) {
                $spendShown = if ($Claims) { $e3Annual + $dynAnnual } else { $e3Annual }
                $known += "This represents both unused license spend ($($script:cwEur)$($spendShown.ToString('N2', [cultureinfo]::InvariantCulture))/yr) and an opportunity to tighten access controls."
            }
            Assert-CwWholeBullets $Case -KnownIrregular $known
            $priors = if ($Booked) { $script:cwBookedPriors } else { $null }
            $clause = (Get-UnassessedLicenceClause -Ctx (New-CwCtx @('SPE_E3', 'DYN365_ENTERPRISE_SALES')) -Claimed:$Claims -Reason $Reason -PriorResults $priors).Trim()
            $likeness = if ($Claims) { "*, included in this figure because $Reason." } elseif ($Booked) { '*, already included in the whole-account removal another assessment books for this account, so it is not counted again here.' } else { '*that this audit counts in spend and does not assess, so it is not in this figure.' }
            $clause | Should -BeLike $likeness -Because 'non-vacuity: the expected clause is the real one'
            $needle = if ($Claims) { 'included in this figure because' } elseif ($Booked) { 'already included in the whole-account removal' } else { 'counts in spend' }
            $other = if ($Claims -or $Booked) { 'counts in spend' } else { 'included in this figure because' }
            $script:cwTexts[$Case] | Should -BeLike "*$Marker*" -Because "$Case reached the card it is named for"
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            @($bullets | Where-Object { $_ -ceq $clause }).Count | Should -Be 1 -Because "$Case : the clause is exactly one whole bullet"
            @($bullets | Where-Object { $_ -match $needle }).Count | Should -Be 1 -Because "$Case : and no other bullet carries a piece of it"
            @($bullets | Where-Object { $_ -match $other }).Count | Should -Be 0 -Because "$Case : a card says the licence is in the figure or that it is not, never both"
            @(Get-CwBullets $script:cwCards[$Twin] | Where-Object { $_ -match 'counts in spend|included in this figure because' }).Count | Should -Be 0 -Because "$Twin : CONTROL, the seat without the licence has nothing to say"
            # The euro badge: the same chip as the twin's -- the card's own figure -- and never the licence's yearly price.
            $chips = @(Get-CwChips $script:cwCards[$Case])
            $twinChips = @(Get-CwChips $script:cwCards[$Twin])
            $chips | Should -Be $twinChips -Because "$Case : the clause leaves the badge where it was"
            if ($Chip) {
                $twinChips.Count | Should -Be 1 -Because "$Twin : non-vacuity, the money sentence chips"
                $twinChips[0] | Should -BeLike "$Chip*"
                $twinChips[0] | Should -BeLike "*$($script:cwEur)$($Savings.ToString('N2', [cultureinfo]::InvariantCulture))*" -Because 'the badge is the card''s own figure'
            } else {
                $twinChips.Count | Should -Be 0 -Because "$Twin : this card has no money sentence, so no badge"
            }
            foreach ($chip in $chips) { $chip | Should -Not -BeLike "*$(([decimal]1092).ToString('N2', [cultureinfo]::InvariantCulture))*" -Because "$Case : the licence's 1,092.00 is never the card's figure" }
            # The row books the card's figure: the same with and without the licence, except on a card that CLAIMS it, where the claimed licence's price is
            # on top (and column 108 reports it).
            $booked = if ($Claims) { $Savings + $dynAnnual } else { $Savings }
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be $booked -Because "$Case : the row books the card's own figure$(if ($Claims) { ' plus the licence it claims' })"
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -Be $Savings
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Unassessed Licence Claimed (EUR)') | Should -Be $(if ($Claims) { $dynAnnual } else { 0 })
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Unassessed Licence Claimed (EUR)') | Should -Be 0
        }
    }

    Context '135 -- the mail volume' {
        It '<Case> renders whole bullets with the lead-in as one bullet of its own' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'fwd-positive'; Lead = 'Mailbox forwards all mail to ext@partner.example (forward-only, no local delivery) with low exchange activity (150 emails).' }
            @{ Case = 'fwd-zero';     Lead = 'Mailbox forwards all mail to ext@partner.example (forward-only, no local delivery), and no email was sent or received in the report period.' }
            @{ Case = 'fwd-used';     Lead = 'The email activity report recorded 3 send actions and 65 read actions during the reporting period.' }
            @{ Case = 'fwd-used';     Lead = 'No savings are counted for converting this mailbox.' }
            @{ Case = 'fwd-norow';    Lead = 'Mailbox forwards all mail to ext@partner.example (forward-only, no local delivery), and the email activity report holds no row for the mailbox.' }
        ) {
            Assert-CwWholeBullets $Case
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Lead }).Count | Should -Be 1
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
        }

        It 'an absent row states the fact and claims neither reading: nothing sent, nor unmeasured' -Skip:(-not $script:cwHasNode) {
            $text = [System.Net.WebUtility]::HtmlDecode($script:cwCards['fwd-norow'])
            $text | Should -BeLike '*holds no row for the mailbox.*'
            $text | Should -Not -BeLike '*could not be measured*'
            $text | Should -Not -BeLike '*no email was sent or received*'
        }
    }

    Context '220 -- the SharePoint file count' {
        It '<Case> renders whole bullets, the lead-in is one bullet, and the money sentence still chips the same figure' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'visio-positive'; Lead = 'Low SharePoint activity (2 files in the last 90 days) suggests the seeded web app may be sufficient.' }
            @{ Case = 'visio-zero';     Lead = 'No SharePoint files were viewed or edited in the last 90 days, which suggests the seeded web app may be sufficient.' }
            @{ Case = 'visio-norow';    Lead = 'The SharePoint activity report holds no row for this account.' }
        ) {
            Assert-CwWholeBullets $Case
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Lead }).Count | Should -Be 1
            $annual = [math]::Round((Get-SkuMonthlyPrice 'VISIOONLINE_PLAN1') * 12, 2)
            @(Get-CwChips $script:cwCards[$Case]) | Should -Be @("Annual savings: $($script:cwEur)$($annual.ToString('N2', [cultureinfo]::InvariantCulture))")
        }

        It 'an absent row states the fact and claims neither reading, and the OneDrive sentence still reads' -Skip:(-not $script:cwHasNode) {
            $text = [System.Net.WebUtility]::HtmlDecode($script:cwCards['visio-norow'])
            $text | Should -Not -BeLike '*could not be measured*'
            $text | Should -Not -BeLike '*No SharePoint files were viewed*'
            @(Get-CwBullets $script:cwCards['visio-norow'] | Where-Object { $_ -like '*which a SharePoint-only count does not cover.' }).Count | Should -Be 1
        }
    }

    Context '130 and 135 with the audit log (audit-log PR 2, Task 3) -- the builder''s audit-log item through the real chain' {
        It 'the 40-word check of these rows can FAIL: a 45-word bullet is refused, and so is 130''s evidence sentence before R4 (one sentence with the working-user sentence, 45 words)' -Skip:(-not $script:cwHasNode) {
            { Assert-CwWholeBullets 'syn-long-bullet' } | Should -Throw
            # the same long first bullet, once the harness is told it is irregular in everything BUT its length, still fails on the length alone
            $longBullet = @(Get-CwBullets $script:cwCards['syn-long-bullet'])[0]
            @($longBullet -split '\s+' | Where-Object { $_ }).Count | Should -BeGreaterThan 40
            { Assert-CwWholeBullets 'syn-long-bullet' -KnownIrregular @($longBullet) } | Should -Throw
            $contradicts = 'That activity contradicts the Exchange-only premise, so no savings are booked here, review what the account actually needs before considering an Exchange-only plan.'
            $unsplit = @(Get-CwBullets $script:cwCards['syn-lsa-unsplit'] | Where-Object { $_ -like 'This account also shows activity beyond email*' })
            $unsplit.Count | Should -Be 1 -Because 'before R4 the evidence list and the working-user sentence were ONE bullet'
            @($unsplit[0] -split '\s+' | Where-Object { $_ }).Count | Should -BeGreaterThan 40
            { Assert-CwWholeBullets 'syn-lsa-unsplit' -KnownPronounLed @($contradicts) -KnownIrregular @($unsplit[0]) } | Should -Throw -Because 'the only thing left to fail is the length'
            # CONTROL: the real card, split in two, passes the same check
            $evidence2p = 'This account also shows activity beyond email (Office on the web (Word), 3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days).'
            { Assert-CwWholeBullets 'al-lsa-web-2p' -KnownPronounLed @($evidence2p, $contradicts) } | Should -Not -Throw
        }

        It '<Case>: 130''s evidence is a bullet of its own with the audit item last, and the card is whole bullets, no chip, nothing booked, the same bullets as the twin without the audit log' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al-lsa-web-1c'; Evidence = 'Office on the web (Word), 3 Power Apps launches observed in the last 90 days' }
            @{ Case = 'al-lsa-web-1p'; Evidence = 'Office on the web (Word), 3 Power Apps launches observed in the collected portions of the last 90 days' }
            @{ Case = 'al-lsa-web-2c'; Evidence = 'Office on the web (Word), 3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
            @{ Case = 'al-lsa-web-2p'; Evidence = 'Office on the web (Word), 3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days' }
        ) {
            $evidenceBullet = "This account also shows activity beyond email ($Evidence)."
            $workingUser = 'A working user, not just a background integration, may be behind the legacy-protocol pattern.'
            $contradicts = 'That activity contradicts the Exchange-only premise, so no savings are booked here, review what the account actually needs before considering an Exchange-only plan.'
            Assert-CwWholeBullets $Case -KnownPronounLed @($evidenceBullet, $contradicts)
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            @($bullets | Where-Object { $_ -ceq $evidenceBullet }).Count | Should -Be 1 -Because "$Case : the evidence list, audit item last, is one whole bullet"
            @($bullets | Where-Object { $_ -ceq $workingUser }).Count | Should -Be 1 -Because "$Case : the working-user sentence is a bullet of its own (R4)"
            @($bullets | Where-Object { $_ -ceq $contradicts }).Count | Should -Be 1
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : the comparison figure is prose and never a chip"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "$Case : a person at work books nothing"
            $twin = @(Get-CwBullets $script:cwCards['al-lsa-web'])
            $bullets.Count | Should -Be $twin.Count -Because "$Case : the audit-log item adds no bullet"
            $others = @($bullets | Where-Object { $_ -notlike 'This account also shows activity beyond email*' })
            $twinOthers = @($twin | Where-Object { $_ -notlike 'This account also shows activity beyond email*' })
            $others | Should -Be $twinOthers -Because "$Case : every other bullet is the twin's, word for word"
        }

        It '<Case>: the 130 evidence beside FIVE counts on the seat -- the Copilot Studio agent interactions are held, so FOUR are named -- is one whole bullet of its own (capital start, terminal stop, the audit item last); its word count is a disclosed limit and not an assertion' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al-lsa-web-5c'; Evidence = 'Office on the web (Word), 3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days' }
            @{ Case = 'al-lsa-web-5p'; Evidence = 'Office on the web (Word), 3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days' }
        ) {
            # Studio hold (owner decision 2026-10-25): the seat carries 4 agent interactions, Copilot Studio's, and that positive is never read, so the evidence names the other four counts and not it.
            # Measured on the real chain: this bullet is 34 words on a complete read and 38 on a partial one, both inside the 40-word bar (it was 37 and 41 while the fifth count was named: the
            # partial read was over the bar then, the plan's disclosed known limit). The widest bullet the card can carry now is the six-count seat of c4-lsa-web-6c / -6p, in the last Describe. Nothing here asserts the length.
            $evidenceBullet = "This account also shows activity beyond email ($Evidence)."
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            @($bullets | Where-Object { $_ -ceq $evidenceBullet }).Count | Should -Be 1 -Because "$Case : the four named counts are one item inside one whole bullet"
            $script:cwTexts[$Case] | Should -Not -BeLike '*agent interaction*' -Because "$Case : the 4 Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25), so no sentence names them"
            foreach ($b in $bullets) {
                if ($b -ceq $evidenceBullet -or $b -like 'That activity contradicts*') { continue }
                $b | Should -MatchExactly '^[A-Z0-9]'
                $b | Should -Match '[.!?]$'
            }
            $evidenceBullet | Should -MatchExactly '^[A-Z0-9]'
            $evidenceBullet | Should -Match '[.!?]$'
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
        }

        It '130 on a seat that books on master: the unconfirmed launch (stamped, nothing read) renders the booked card exactly, and the figure is the same' -Skip:(-not $script:cwHasNode) {
            (ConvertTo-StableDecimal $script:cwRows['al-lsa-plain'].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because 'non-vacuity: the seat books its Exchange-only replacement'
            (ConvertTo-StableDecimal $script:cwRows['al-lsa-unc'].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows['al-lsa-plain'].'Estimated Annual Savings (EUR)'))
            $script:cwTexts['al-lsa-unc'] | Should -BeExactly $script:cwTexts['al-lsa-plain']
            $script:cwCards['al-lsa-unc'] | Should -BeExactly $script:cwCards['al-lsa-plain']
            $script:cwTexts['al-lsa-plain'] | Should -Not -BeLike '*activity beyond email*'
        }

        It '<Case>: 135''s <Arm> names the audit item in its evidence clause as a whole bullet, books nothing, chips nothing -- and the unconfirmed twin renders as the booked card' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al-fwd-dormant-1c'; Arm = 'dormant arm'; Twin = 'al-fwd-dormant'; Unconfirmed = 'al-fwd-dormant-unc'
               Bullet = 'This account also shows app use beyond email (3 Power Apps launches observed in the last 90 days), which an interactive sign-in record does not capture.' }
            @{ Case = 'al-fwd-dormant-1p'; Arm = 'dormant arm'; Twin = 'al-fwd-dormant'; Unconfirmed = 'al-fwd-dormant-unc'
               Bullet = 'This account also shows app use beyond email (3 Power Apps launches observed in the collected portions of the last 90 days), which an interactive sign-in record does not capture.' }
            @{ Case = 'al-fwd-low-1c'; Arm = 'low-mail arm'; Twin = 'al-fwd-low'; Unconfirmed = 'al-fwd-low-unc'
               Bullet = 'This account also shows active non-email workloads (3 Power Apps launches observed in the last 90 days).' }
            @{ Case = 'al-fwd-low-1p'; Arm = 'low-mail arm'; Twin = 'al-fwd-low'; Unconfirmed = 'al-fwd-low-unc'
               Bullet = 'This account also shows active non-email workloads (3 Power Apps launches observed in the collected portions of the last 90 days).' }
        ) {
            Assert-CwWholeBullets $Case -KnownPronounLed @($Bullet)
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Bullet }).Count | Should -Be 1 -Because "$Case : the evidence clause is one whole bullet"
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq 'The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable.' }).Count | Should -Be 1 -Because "$Case : the booking consequence is a bullet of its own on both arms"
            $script:cwTexts[$Case] | Should -Not -BeLike '* -- the license is serving*' -Because "$Case : the evidence sentence ends at its closing parenthesis (the R4 split, as in 130)"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "$Case : a person at work books nothing"
            # CONTROL: the booked card, and the unconfirmed twin renders it exactly
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the seat books on master"
            (ConvertTo-StableDecimal $script:cwRows[$Unconfirmed].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)'))
            $script:cwTexts[$Unconfirmed] | Should -BeExactly $script:cwTexts[$Twin]
            $script:cwCards[$Unconfirmed] | Should -BeExactly $script:cwCards[$Twin]
        }

        It '<Case>: 135''s low-mail arm names <Legs> audit-log leg(s) in an evidence sentence of its own, and EVERY bullet of the card is at most 40 words' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al-fwd-low-1c'; Legs = 'one'; Evidence = '3 Power Apps launches observed in the last 90 days' }
            @{ Case = 'al-fwd-low-1p'; Legs = 'one'; Evidence = '3 Power Apps launches observed in the collected portions of the last 90 days' }
            @{ Case = 'al-fwd-low-2c'; Legs = 'two'; Evidence = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
            @{ Case = 'al-fwd-low-2p'; Legs = 'two'; Evidence = '3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days' }
        ) {
            # Before the split (the R4 of 135's low-mail sentence) the two-leg partial card ran one 44-word bullet: the evidence list and the booking consequence were ONE sentence.
            $evidenceBullet = "This account also shows active non-email workloads ($Evidence)."
            $consequence = 'The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable.'
            Assert-CwWholeBullets $Case -KnownPronounLed @($evidenceBullet)
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            foreach ($b in $bullets) { @($b -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : every bullet is at most 40 words: $b" }
            @($bullets | Where-Object { $_ -ceq $evidenceBullet }).Count | Should -Be 1 -Because "$Case : the evidence list, audit item last, is one whole bullet"
            @($bullets | Where-Object { $_ -ceq $consequence }).Count | Should -Be 1 -Because "$Case : the booking consequence is a bullet of its own"
            $script:cwTexts[$Case] | Should -Not -BeLike '* -- the license is serving*' -Because "$Case : the old merged form is gone"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "$Case : a person at work books nothing"
            # the same bullets as the twin with Office on the web, bar the evidence bullet
            $twin = @(Get-CwBullets $script:cwCards['al-fwd-low-web'])
            $bullets.Count | Should -Be $twin.Count -Because "$Case : the audit-log item adds no bullet"
            $others = @($bullets | Where-Object { $_ -notlike 'This account also shows active non-email workloads*' })
            $twinOthers = @($twin | Where-Object { $_ -notlike 'This account also shows active non-email workloads*' })
            $others | Should -Be $twinOthers -Because "$Case : every other bullet is the twin's, word for word"
        }

        It '<Case>: 135''s low-mail arm beside FIVE audit-log counts on the seat -- the Copilot Studio agent interactions are held, so FOUR are named -- renders one whole evidence bullet of its own; its longest bullet is reported, not asserted' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al-fwd-low-5c'; Evidence = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days' }
            @{ Case = 'al-fwd-low-5p'; Evidence = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days' }
        ) {
            # Studio hold (owner decision 2026-10-25): the seat carries 4 agent interactions, Copilot Studio's, and that positive is never read, so the evidence names the other four counts and not it.
            # Measured on the real chain: the evidence bullet is 29 words on a complete read and 33 on a partial one, under the 40-word bar since the split (the merged
            # evidence-plus-consequence bullet ran 50 and 54; with the fifth count named it was 32 and 36). Nothing here asserts the length.
            $evidenceBullet = "This account also shows active non-email workloads ($Evidence)."
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            @($bullets | Where-Object { $_ -ceq $evidenceBullet }).Count | Should -Be 1 -Because "$Case : the four named counts are one item inside one whole bullet"
            $script:cwTexts[$Case] | Should -Not -BeLike '*agent interaction*' -Because "$Case : the 4 Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25), so no sentence names them"
            foreach ($b in $bullets) {
                $b | Should -MatchExactly '^[A-Z0-9]'
                $b | Should -Match '[.!?]$'
            }
            @($bullets | Where-Object { $_ -ceq 'The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable.' }).Count | Should -Be 1
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
        }

        It '<Case>: 135''s low-mail arm with the legs that existed BEFORE the audit log at their widest, and no audit-log leg, renders whole bullets and books nothing; its longest bullet is reported, not asserted' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al-fwd-low-wide'; Evidence = '1234 Teams actions, 567 OneDrive actions, 89 SharePoint actions, Office on the web (Word, Excel, PowerPoint, OneNote)' }
            @{ Case = 'al-fwd-low-wider'; Evidence = '1234 Teams actions, 567 OneDrive actions, 89 SharePoint actions, Office on the web (Word, Excel, PowerPoint, OneNote), 12.5 connected hours on a Cloud PC, 345 Power BI report views in the last 27 days' }
        ) {
            # Measured on the real chain: the evidence bullet is 24 words for Teams + OneDrive + SharePoint + the web (the longest bullet of that card is the 26-word Review
            # bullet), and 41 words once Cloud PC hours and Power BI views join them -- one over the bar, reachable without the audit log, and 59 words before the split.
            $evidenceBullet = "This account also shows active non-email workloads ($Evidence)."
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            @($bullets | Where-Object { $_ -ceq $evidenceBullet }).Count | Should -Be 1 -Because "$Case : the legs are one whole bullet"
            foreach ($b in $bullets) {
                $b | Should -MatchExactly '^[A-Z0-9]'
                $b | Should -Match '[.!?]$'
            }
            @($bullets | Where-Object { $_ -ceq 'The license is serving more than the forwarding mailbox, so its full cost is not booked as reclaimable.' }).Count | Should -Be 1
            $script:cwTexts[$Case] | Should -Not -BeLike '*audit log*' -Because "$Case : no audit-log leg"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
        }
    }

    Context '050 and 170 with the audit log (audit-log PR 2, Task 4) -- the Power Platform note and the activity sentence through the real chain' {
        # The note's first sentence is a callout (a block the renderer sets after the bullets) and its second is a bullet; cleanBody turns the " -- " into ", ".
        $cwPpCallout = @{
            unc  = 'Note: user holds Power Apps Premium, Power Automate flows and Power Apps run server-side without generating M365 app activity.'
            obs  = 'Note: user holds Power Apps Premium, the audit log shows no Power Apps launch, flow authoring or agent event by this account in the last 90 days, but it may not cover every environment.'
            obsp = 'Note: user holds Power Apps Premium, the audit log shows no Power Apps launch, flow authoring or agent event by this account in the 63 of the last 90 days the audit log covered, but it may not cover every environment.'
            meas = 'Note: user holds Power Apps Premium, the audit log shows no Power Apps launch, flow authoring or agent event by this account in the last 90 days.'
        }
        $cwPpRows = foreach ($ppForm in @(@{ K = 'rem'; Verb = 'removing' }, @{ K = 'rs'; Verb = 'changing the license' })) {
            foreach ($ppKind in @('unc', 'obs', 'obsp', 'meas')) {
                $ppBullet = switch ($ppKind) {
                    'unc' { "Review usage via Power Platform admin center before $($ppForm.Verb)." }
                    'meas' { 'Flow runs and model-driven app use are not read by this audit, so verify those in the Power Platform admin center if the account relies on them.' }
                    default { "Flow runs and model-driven app use are not read by this audit, so review usage in the Power Platform admin center before $($ppForm.Verb)." }
                }
                @{ Case = "pp-$($ppForm.K)-$ppKind"; Twin = "pp-$($ppForm.K)-unread"; Callout = $cwPpCallout[$ppKind]; Bullet = $ppBullet }
            }
        }

        It '<Case>: 050''s Power Platform note is one callout and one whole bullet, with the bullet count and chips of the unread twin, and the card books what the twin books, at Review' -Skip:(-not $script:cwHasNode) -ForEach $cwPpRows {
            Assert-CwWholeBullets $Case
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$Twin : non-vacuity, the twin rendered a bullet list"
            @($bullets | Where-Object { $_ -ceq $Bullet }).Count | Should -Be 1 -Because "$Case : the note's second sentence is one whole bullet"
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            @($callouts | Where-Object { $_ -ceq $Callout }).Count | Should -Be 1 -Because "$Case : the note's first sentence is the callout"
            $callouts.Count | Should -Be (@(Get-CwCallouts $script:cwCards[$Twin])).Count -Because "$Case : no callout is added or lost"
            $bullets.Count | Should -Be $twinBullets.Count -Because "$Case : the same number of bullets as the unread twin"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : no chip is added or lost"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin books"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review' -Because "$Case : the note demotes in every state"
        }

        It 'the real state today (the log loaded, the coverage stated, no family confirmed) renders the unread card exactly: <Unconfirmed> against <Unread>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Unconfirmed = 'pp-rem-unc'; Unread = 'pp-rem-unread' }
            @{ Unconfirmed = 'pp-rs-unc'; Unread = 'pp-rs-unread' }
            @{ Unconfirmed = 'al170-sync-unc'; Unread = 'al170-sync' }
        ) {
            $script:cwTexts[$Unconfirmed] | Should -BeExactly $script:cwTexts[$Unread]
            $script:cwCards[$Unconfirmed] | Should -BeExactly $script:cwCards[$Unread]
            (ConvertTo-StableDecimal $script:cwRows[$Unconfirmed].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Unread].'Estimated Annual Savings (EUR)'))
            $script:cwTexts[$Unread] | Should -Not -BeLike '*audit log*' -Because "$Unread : master's card names no audit log"
        }

        It '<Case>: 170''s activity sentence names the audit item as ONE whole bullet, the card closes with the standard wording (never the sync-only one), chips nothing and books nothing' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al170-sync-1c'; Activity = 'Measured activity in the report period: 5 OneDrive actions, 3 Power Apps launches observed in the last 90 days.' }
            @{ Case = 'al170-sync-1p'; Activity = 'Measured activity in the report period: 5 OneDrive actions, 3 Power Apps launches observed in the collected portions of the last 90 days.' }
            @{ Case = 'al170-only-1c'; Activity = 'Measured activity in the report period: 3 Power Apps launches observed in the last 90 days.' }
            @{ Case = 'al170-only-2p'; Activity = 'Measured activity in the report period: 3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days.' }
            # al170-only-5c / -5p carry FIVE counts on the seat; the 4 agent interactions are Copilot Studio's and held (owner decision 2026-10-25), so the sentence names the other four.
            @{ Case = 'al170-only-5c'; Activity = 'Measured activity in the report period: 3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days.' }
            @{ Case = 'al170-only-5p'; Activity = 'Measured activity in the report period: 3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days.' }
        ) {
            # "It may be worth confirming ..." is the card's own second closing sentence, a pronoun-led bullet on master as well (al170-reads has it).
            Assert-CwWholeBullets $Case -KnownPronounLed @('It may be worth confirming that the stored data is still required and that the storage profile is intentional.')
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            @($bullets | Where-Object { $_ -ceq $Activity }).Count | Should -Be 1 -Because "$Case : the activity sentence, audit item last, is one whole bullet"
            $script:cwTexts[$Case] | Should -Not -BeLike '*agent interaction*' -Because "$Case : no sentence names a Copilot Studio agent interaction -- the seat that stamps 4 of them holds them (Studio hold 2026-10-25)"
            @($bullets | Where-Object { $_ -ceq 'The account is in use, so this is a data-hygiene observation rather than a licensing finding.' }).Count | Should -Be 1 -Because "$Case : the standard closing"
            $script:cwTexts[$Case] | Should -Not -BeLike '*only measured activity is OneDrive sync*'
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
        }

        It 'the true sync-only card keeps its sync-only closing as one bullet, and the card with every counter just under its Low bar renders whole bullets without the audit item' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'al170-sync' -KnownPronounLed @()
            @(Get-CwBullets $script:cwCards['al170-sync'] | Where-Object { $_ -like 'The only measured activity is OneDrive sync traffic*' }).Count | Should -Be 1
            Assert-CwWholeBullets 'al170-wide' -KnownPronounLed @('It may be worth confirming that the stored data is still required and that the storage profile is intentional.')
            $script:cwTexts['al170-wide'] | Should -Not -BeLike '*audit log*'
        }

        It 'the worst 170 shape (every counter just under its Low bar and the audit counts on a partial read: <Case>, <Named> counts named) renders one whole activity bullet of its own; its length is reported, not asserted' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'al170-wide-5p'; Named = 'four'; Phrase = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days.' }
            @{ Case = 'c4-170-wide-6p'; Named = 'five'; Phrase = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents observed in the collected portions of the last 90 days.' }
        ) {
            # Studio hold (owner decision 2026-10-25): al170-wide-5p stamps five counts and names four (the 4 agent interactions are Copilot Studio's and held); c4-170-wide-6p stamps six and names five, the widest
            # activity sentence the card can carry. Measured on the real chain: that bullet is 53 words on the first (it was 56 while the agent interactions were named) and 59 on the second (the same card without the
            # audit item: 27), both over the 40-word bar -- a disclosed known limit, reachable only with four counters within a few events of their Low bars AND four or five audit counts at once. The plan's form
            # ("Measured activity in the report period: ...; <audit item>.") is kept, so nothing asserts the length.
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $activity = @($bullets | Where-Object { $_ -like 'Measured activity in the report period:*' })
            $activity.Count | Should -Be 1
            $activity[0] | Should -MatchExactly '^[A-Z0-9]'
            $activity[0] | Should -Match '[.!?]$'
            $activity[0] | Should -BeLike "*$Phrase"
            $script:cwTexts[$Case] | Should -Not -BeLike '*4 agent interaction*' -Because "$Case : the 4 Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25), so the sentence does not name them"
            foreach ($b in $bullets) {
                $b | Should -MatchExactly '^[A-Z0-9]'
                $b | Should -Match '[.!?]$'
            }
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
        }
    }

    Context '080 and 081 with the audit log (audit-log PR 2, Task 5) -- the F1 note and callouts through the real chain, and the F3 card a confirmed launch sends the seat to' {
        # (A Context-body variable is a discovery-time variable: an It body sees only what -ForEach hands it, so every row carries what its body needs.)
        # The euro chip is the money sentence of the two arms that book (080, 081's booked arm); 081's unverified-hold arm and its hedge book nothing and carry their figure in prose.
        $cwF1Keys = @(
            @{ Key = 'f1-080'; Chips = 1 }
            @{ Key = 'f1-080m'; Chips = 1 }
            @{ Key = 'f1-081b'; Chips = 1 }
            @{ Key = 'f1-081h'; Chips = 0 }
            @{ Key = 'f1-081x'; Chips = 0 }
        )
        $cwF1Cases = foreach ($f1Row in $cwF1Keys) {
            foreach ($f1State in @('obs', 'obsp', 'obs1', 'meas')) { @{ Key = $f1Row.Key; Chips = $f1Row.Chips; State = $f1State; Case = "$($f1Row.Key)-$f1State"; Twin = "$($f1Row.Key)-unread" } }
        }

        # obsp is a partial read of 63 of the 90 days and obs1 a read of ONE day: the collector's longest window phrase, so the longest absence bullet it can produce (080's observed sentence,
        # measured at exactly 40 words; a measured zero needs a complete family, which has read the whole window by construction, so it never carries a day count).
        It '<Case>: the absence is ONE whole bullet of its own, the card has the bullets (plus that one), chips, callouts and figure of the unread twin, and every bullet is at most 40 words' -Skip:(-not $script:cwHasNode) -ForEach $cwF1Cases {
            Assert-CwWholeBullets $Case
            $windowText = switch ($State) {
                'obsp' { 'in the 63 of the last 90 days the audit log covered' }
                'obs1' { 'in the 1 day of the last 90 days the audit log covered' }
                default { 'in the last 90 days' }
            }
            $lead = "The audit log shows no Power Apps launch or flow authoring by this account $windowText"
            $absence = if ($Key -like 'f1-080*') {
                if ($State -eq 'meas') { "$lead, so of the Power Platform checks only flow runs and model-driven app use remain to verify manually." }
                else { "$lead, but it may not cover every environment, so verify Power Platform use manually." }
            }
            else {
                if ($State -eq 'meas') { "$lead." } else { "$lead, but it may not cover every environment." }
            }
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$Twin : non-vacuity, the twin rendered a bullet list"
            @($bullets | Where-Object { $_ -ceq $absence }).Count | Should -Be 1 -Because "$Case : the absence is one whole bullet"
            $bullets.Count | Should -Be ($twinBullets.Count + 1) -Because "$Case : the absence is the one bullet the state adds to the unread card"
            if ($Key -like 'f1-080*') {
                # 080: the F1 rights bullet loses its parenthetical (it moves into the absence bullet), and nothing else changes
                $unreadRights = 'F1 also has NO Power Apps/Automate rights (Power Platform usage is invisible to activity reports, verify manually).'
                @($twinBullets | Where-Object { $_ -ceq $unreadRights }).Count | Should -Be 1 -Because "$Twin : non-vacuity, today's bullet"
                @($bullets | Where-Object { $_ -ceq 'F1 also has NO Power Apps/Automate rights.' }).Count | Should -Be 1 -Because "$Case : the rights fact stands alone"
                $others = @($bullets | Where-Object { $_ -cne $absence -and $_ -cne 'F1 also has NO Power Apps/Automate rights.' })
                $twinOthers = @($twinBullets | Where-Object { $_ -cne $unreadRights })
                ($others -join "`n") | Should -BeExactly ($twinOthers -join "`n") -Because "$Case : every other bullet is the twin's, word for word"
            }
            else {
                $others = @($bullets | Where-Object { $_ -cne $absence })
                ($others -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's, word for word"
            }
            # (PowerShell variables are case-insensitive: the row's $Chips is the number of chips, so the chip texts get another name)
            $chipTexts = @(Get-CwChips $script:cwCards[$Case])
            $chipTexts.Count | Should -Be $Chips -Because "$Case : the chip is the money sentence of a booking card and no figure is lifted out of the new sentence"
            ($chipTexts -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : the chip is the twin's"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count -Because "$Case : no callout is added or lost"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly $script:cwRows[$Twin].'Assessment Confidence'
        }

        It '<Case>: 081''s callout is ONE sentence that stays a callout (narrowed to the blind spots on a measured zero), and the absence is not inside it' -Skip:(-not $script:cwHasNode) -ForEach @(
            foreach ($f1Key in @('f1-081b', 'f1-081h', 'f1-081x')) {
                foreach ($f1State in @('obs', 'obsp', 'meas')) { @{ Key = $f1Key; State = $f1State; Case = "$f1Key-$f1State"; Twin = "$f1Key-unread" } }
            }
        ) {
            $lead = switch ($Key) {
                'f1-081x' { 'Note: Microsoft 365 F1 has NO mailbox rights, view-only Office web apps, and no Power Apps or Power Automate for Microsoft 365, confirm the user does not rely on' }
                default { 'Note: F1 has NO mailbox rights and no Power Apps or Power Automate for Microsoft 365, confirm the user does not rely on' }
            }
            $end = if ($Key -eq 'f1-081b') { 'before considering a downgrade.' } else { 'before any change.' }
            $narrow = if ($Key -eq 'f1-081x') { 'the mailbox or on editing in the Office web apps, and on flow runs or model-driven apps,' } else { 'the mailbox, and on flow runs or model-driven apps,' }
            $confirm = if ($State -eq 'meas') { $narrow } else { 'these' }
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            $callouts.Count | Should -Be 1 -Because "$Case : the F1 caution is the card's one callout"
            $callouts[0] | Should -BeExactly "$lead $confirm $end"
            $callouts[0] | Should -Not -BeLike '*audit log*' -Because "$Case : the absence is a bullet of its own, not part of the callout"
            @($callouts[0] -split '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because "$Case : the callout is one sentence for the splitter"
            $twinCallouts = @(Get-CwCallouts $script:cwCards[$Twin])
            $twinCallouts.Count | Should -Be 1
            $twinCallouts[0] | Should -BeExactly "$lead these $end" -Because "$Twin : non-vacuity, today's callout"
        }

        It '<Key>: the real state today (the log loaded and the coverage stated, no family confirmed) renders the unread card exactly' -Skip:(-not $script:cwHasNode) -ForEach @(
            foreach ($f1Row in $cwF1Keys) { @{ Key = $f1Row.Key } }
        ) {
            $script:cwTexts["$Key-unc"] | Should -BeExactly $script:cwTexts["$Key-unread"]
            $script:cwCards["$Key-unc"] | Should -BeExactly $script:cwCards["$Key-unread"]
            (ConvertTo-StableDecimal $script:cwRows["$Key-unc"].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows["$Key-unread"].'Estimated Annual Savings (EUR)'))
            $script:cwTexts["$Key-unread"] | Should -Not -BeLike '*audit log*' -Because "$Key-unread : master's card names no audit log"
        }

        It '080 and 081 keep the money sentence last on the booked arm: the absence sits before it, the chip is the same figure, in every state' -Skip:(-not $script:cwHasNode) -ForEach @(
            foreach ($f1Key in @('f1-080', 'f1-081b')) { foreach ($f1State in @('unc', 'obs', 'obsp', 'meas')) { @{ Key = $f1Key; Case = "$f1Key-$f1State"; State = $f1State } } }
        ) {
            $chips = @(Get-CwChips $script:cwCards[$Case])
            $chips.Count | Should -Be 1
            $label = if ($Key -eq 'f1-080') { 'Potential savings: ' } else { 'Potential annual savings: ' }
            $chips[0] | Should -BeLike "$label*"
            $script:cwTexts[$Case] | Should -Match ([regex]::Escape($label) + '\S+( \(\S+\))?\.$') -Because "$Case : the money sentence is the last sentence of the raw text, so extractAmount lifts it"
            if ($State -ne 'unc') {
                $script:cwTexts[$Case].IndexOf('The audit log shows', [StringComparison]::Ordinal) | Should -BeGreaterThan 0 -Because "$Case : non-vacuity, the absence is in the text"
                $script:cwTexts[$Case].IndexOf('The audit log shows', [StringComparison]::Ordinal) | Should -BeLessThan $script:cwTexts[$Case].IndexOf($label, [StringComparison]::Ordinal) -Because "$Case : the absence is before the money sentence"
            }
        }

        It '<Key>: a confirmed launch sends the seat to the F3 card master writes for a mail read -- the same bullets, callouts and chip, whole bullets, no audit sentence' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Key = 'f1-080'; Chips = 1 }
            @{ Key = 'f1-081b'; Chips = 1 }
            @{ Key = 'f1-081h'; Chips = 0 }
            @{ Key = 'f1-081x'; Chips = 0 }
        ) {
            Assert-CwWholeBullets "$Key-pos"
            Assert-CwWholeBullets "$Key-mail"
            $script:cwTexts["$Key-pos"] | Should -BeExactly $script:cwTexts["$Key-mail"] -Because "$Key : the existing F3 resolution, unchanged"
            $script:cwCards["$Key-pos"] | Should -BeExactly $script:cwCards["$Key-mail"]
            $script:cwTexts["$Key-pos"] | Should -Not -BeLike '*audit log*'
            $script:cwTexts["$Key-pos"] | Should -Not -BeLike '*Power Apps*'
            $script:cwTexts["$Key-pos"] | Should -Not -BeLike '*Microsoft 365 F1*'
            @(Get-CwChips $script:cwCards["$Key-pos"]).Count | Should -Be $Chips
            (ConvertTo-StableDecimal $script:cwRows["$Key-pos"].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows["$Key-mail"].'Estimated Annual Savings (EUR)'))
            if ($Chips -gt 0) {
                (ConvertTo-StableDecimal $script:cwRows["$Key-unread"].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan ((ConvertTo-StableDecimal $script:cwRows["$Key-pos"].'Estimated Annual Savings (EUR)')) -Because "$Key : the F1 card booked more than the F3 card"
                (ConvertTo-StableDecimal $script:cwRows["$Key-pos"].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Key : the F3 saving is booked, never zeroed"
            }
        }
    }

    Context '265 with the audit log (audit-log PR 2, Task 6) -- the note in every state and the card a confirmed launch or flow authoring event leaves at Savings 0, through the real chain' {
        # (A Context-body variable is a discovery-time variable: an It body sees only what -ForEach hands it, so every row carries what its body needs.)
        $cwF3NoteCases = foreach ($f3NoteState in @('obs', 'obsp', 'obs1', 'meas')) { @{ State = $f3NoteState; Case = "f3-265-$f3NoteState"; Twin = 'f3-265-unread' } }
        $cwF3PositiveCases = @(
            @{ Case = 'f3-265-pos'; Use = '3 Power Apps launches observed in the last 90 days' }
            @{ Case = 'f3-265-posf'; Use = '2 flow authoring events observed in the last 90 days' }
            @{ Case = 'f3-265-posb'; Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
            @{ Case = 'f3-265-posp'; Use = '3 Power Apps launches observed in the collected portions of the last 90 days' }
        )

        # obsp is a partial read of 63 of the 90 days and obs1 a read of ONE day: the collector's longest window phrase, so the longest absence bullet it can produce.
        It '<Case>: the absence is ONE whole bullet of its own after the note, the card has the bullets (plus that one), chip, callouts and figure of the unread twin, and every bullet is at most 40 words' -Skip:(-not $script:cwHasNode) -ForEach $cwF3NoteCases {
            Assert-CwWholeBullets $Case
            $windowText = switch ($State) {
                'obsp' { 'in the 63 of the last 90 days the audit log covered' }
                'obs1' { 'in the 1 day of the last 90 days the audit log covered' }
                default { 'in the last 90 days' }
            }
            $lead = "The audit log shows no Power Apps launch or flow authoring by this account $windowText"
            $absence = if ($State -eq 'meas') { "$lead." } else { "$lead, but it may not cover every environment." }
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$Twin : non-vacuity, the twin rendered a bullet list"
            @($bullets | Where-Object { $_ -ceq $absence }).Count | Should -Be 1 -Because "$Case : the absence is one whole bullet"
            $bullets.Count | Should -Be ($twinBullets.Count + 1) -Because "$Case : the absence is the one bullet the state adds to the unread card"
            (@($bullets | Where-Object { $_ -cne $absence }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's, word for word"
            $chipTexts = @(Get-CwChips $script:cwCards[$Case])
            $chipTexts.Count | Should -Be 1 -Because "$Case : the card still books, so the money sentence is still lifted into its chip, and no figure is lifted out of the new sentence"
            ($chipTexts -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : the chip is the twin's"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count -Because "$Case : no callout is added or lost"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin books"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly $script:cwRows[$Twin].'Assessment Confidence'
        }

        It '<Case>: the note stays ONE sentence and a callout (narrowed on a measured zero, never dropped), and the absence is not inside it' -Skip:(-not $script:cwHasNode) -ForEach $cwF3NoteCases {
            $lead = 'Note: F1''s Office web and mobile apps are view-only (not full edit like F3), and Power Apps/Power Automate for Microsoft 365, Forms, and To Do are not included in F1, confirm the user does not rely on'
            $confirm = if ($State -eq 'meas') { 'editing in the Office web and mobile apps, on Forms or To Do, or on flow runs or model-driven apps, before downgrading.' } else { 'these before downgrading.' }
            # The seat holds a Windows VDA license, and the card names it in a callout of its own (finding 17).
            $all = @(Get-CwCallouts $script:cwCards[$Case])
            @($all | Where-Object { $_ -like 'NOTE: keep *Azure Virtual Desktop access rights*' }).Count | Should -Be 1
            $callouts = @($all | Where-Object { $_ -notlike 'NOTE: keep *' })
            $callouts.Count | Should -Be 1 -Because "$Case : the F1 caution is the card's one other callout"
            $callouts[0] | Should -BeExactly "$lead $confirm"
            $callouts[0] | Should -Not -BeLike '*audit log*' -Because "$Case : the absence is a bullet of its own, not part of the callout"
            @($callouts[0] -split '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because "$Case : the callout is one sentence for the splitter"
            $twinCallouts = @(Get-CwCallouts $script:cwCards[$Twin] | Where-Object { $_ -notlike 'NOTE: keep *' })
            $twinCallouts.Count | Should -Be 1
            $twinCallouts[0] | Should -BeExactly "$lead these before downgrading." -Because "$Twin : non-vacuity, today's callout"
        }

        It 'the real state today (the log loaded and the coverage stated, no family confirmed) renders the unread card exactly' -Skip:(-not $script:cwHasNode) {
            $script:cwTexts['f3-265-unc'] | Should -BeExactly $script:cwTexts['f3-265-unread']
            $script:cwCards['f3-265-unc'] | Should -BeExactly $script:cwCards['f3-265-unread']
            (ConvertTo-StableDecimal $script:cwRows['f3-265-unc'].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows['f3-265-unread'].'Estimated Annual Savings (EUR)'))
            $script:cwTexts['f3-265-unread'] | Should -Not -BeLike '*audit log*' -Because "f3-265-unread : master's card names no audit log"
        }

        It '<Case>: a confirmed positive is two whole bullets of its own -- the use, and the figure in prose -- with no euro chip, nothing booked, at Review' -Skip:(-not $script:cwHasNode) -ForEach $cwF3PositiveCases {
            Assert-CwWholeBullets $Case
            $figure = [math]::Round(((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'SPE_F1')) - (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'M365_F1'))) * 12, 2)
            $useBullet = "The audit log shows $Use, and F1 includes no Power Apps or Power Automate for Microsoft 365."
            $figureBullet = "The downgrade would otherwise save about $($script:cwEur)$($figure.ToString('N2', [cultureinfo]::InvariantCulture))/yr, shown for comparison only and not booked here while the account's Power Platform activity stands."
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards['f3-265-unread'])
            @($bullets | Where-Object { $_ -ceq $useBullet }).Count | Should -Be 1 -Because "$Case : the use is one whole bullet"
            @($bullets | Where-Object { $_ -ceq $figureBullet }).Count | Should -Be 1 -Because "$Case : the figure is one whole bullet, in the comparison voice"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : a zeroed card has no euro badge (the booking voice would chip one)"
            @(Get-CwChips $script:cwCards['f3-265-unread']).Count | Should -Be 1 -Because 'non-vacuity: the unread twin has the chip'
            $script:cwTexts[$Case] | Should -Not -BeLike '*Potential annual savings:*'
            # the card is the twin's with its chip (the money sentence) replaced by the two bullets: every other bullet is the twin's, word for word
            (@($bullets | Where-Object { $_ -cne $useBullet -and $_ -cne $figureBullet }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            $bullets.Count | Should -Be ($twinBullets.Count + 2) -Because "$Case : the two sentences are the only bullets the positive adds"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards['f3-265-unread']).Count -Because "$Case : no callout is added or lost"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows['f3-265-unread'].'Estimated Annual Savings (EUR)') | Should -Be $figure -Because 'non-vacuity: the unread twin books the figure'
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
        }

        It 'a confirmed launch beside a confirmed litigation hold renders the hold card exactly (the hold voice keeps precedence)' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3-265-hold-pos'
            $script:cwTexts['f3-265-hold-pos'] | Should -BeExactly $script:cwTexts['f3-265-hold']
            $script:cwCards['f3-265-hold-pos'] | Should -BeExactly $script:cwCards['f3-265-hold']
            $script:cwTexts['f3-265-hold'] | Should -BeLike '*the litigation hold blocks the swap until it is released.' -Because 'non-vacuity: the hold card closes in the hold voice'
            $script:cwTexts['f3-265-hold-pos'] | Should -Not -BeLike '*audit log*'
            @(Get-CwChips $script:cwCards['f3-265-hold-pos']).Count | Should -Be 0
        }

        It 'SharePoint activity beside a confirmed launch keeps its evidence bullet and swaps the closing "reduce spend" bullet for the two audit-log bullets, within the budget' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3-265-sp-pos'
            Assert-CwWholeBullets 'f3-265-sp'
            $spEvidence = 'SharePoint activity in the period (7 actions) suggests the user is working with content, F1''s view-only web apps cannot edit files, so review what that activity is before treating this as a savings candidate.'
            $bullets = @(Get-CwBullets $script:cwCards['f3-265-sp-pos'])
            $twinBullets = @(Get-CwBullets $script:cwCards['f3-265-sp'])
            @($bullets | Where-Object { $_ -ceq $spEvidence }).Count | Should -Be 1
            @($twinBullets | Where-Object { $_ -ceq $spEvidence }).Count | Should -Be 1 -Because 'non-vacuity: master''s card has the evidence bullet'
            @($twinBullets | Where-Object { $_ -like 'A confirmed downgrade would reduce spend by*' }).Count | Should -Be 1 -Because 'non-vacuity: master''s card closes in the SharePoint voice'
            @($bullets | Where-Object { $_ -like 'A confirmed downgrade would reduce spend by*' }).Count | Should -Be 0
            @($bullets | Where-Object { $_ -like 'The audit log shows 3 Power Apps launches*' }).Count | Should -Be 1
            @($bullets | Where-Object { $_ -like 'The downgrade would otherwise save about*' }).Count | Should -Be 1
            $bullets.Count | Should -Be ($twinBullets.Count + 1) -Because 'the reduce-spend bullet is replaced by two'
            $bullets.Count | Should -BeLessOrEqual 7
            @(Get-CwChips $script:cwCards['f3-265-sp-pos']).Count | Should -Be 0
        }

        It 'a card with no activity at all loses master''s "No activity detected" bullet beside a confirmed launch, and keeps it otherwise' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3-265-none-pos'
            Assert-CwWholeBullets 'f3-265-none'
            @(Get-CwBullets $script:cwCards['f3-265-none'] | Where-Object { $_ -ceq 'No activity detected across any workload in the report period.' }).Count | Should -Be 1 -Because 'non-vacuity: master''s card has the bullet'
            @(Get-CwBullets $script:cwCards['f3-265-none-pos'] | Where-Object { $_ -like 'No activity detected*' }).Count | Should -Be 0
            @(Get-CwBullets $script:cwCards['f3-265-none-pos']).Count | Should -Be (@(Get-CwBullets $script:cwCards['f3-265-none']).Count + 1) -Because 'one bullet out, two in'
        }

        It 'a card with no activity at all keeps master''s "No activity detected" bullet beside a HELD agent interaction (Copilot Studio''s positive is never read, Studio hold 2026-10-25): the card is the quiet entry''s card exactly -- the observed absence bullet joins, the booked figure and chip are master''s -- and the unconfirmed twin renders master''s card exactly' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3-265-none-agent'
            $bullets = @(Get-CwBullets $script:cwCards['f3-265-none-agent'])
            $twinBullets = @(Get-CwBullets $script:cwCards['f3-265-none'])
            @($twinBullets | Where-Object { $_ -ceq 'No activity detected across any workload in the report period.' }).Count | Should -Be 1 -Because 'non-vacuity: master''s card has the bullet'
            @($bullets | Where-Object { $_ -ceq 'No activity detected across any workload in the report period.' }).Count | Should -Be 1 -Because 'the held agent interaction is no activity the card can read (Studio hold 2026-10-25), so master''s fallback bullet stays'
            @($bullets | Where-Object { $_ -ceq 'The audit log shows no Power Apps launch or flow authoring by this account in the last 90 days, but it may not cover every environment.' }).Count | Should -Be 1 -Because 'the held count is no positive for launches or flow authoring, so those two read as a quiet entry reads: an observed zero'
            $bullets.Count | Should -Be ($twinBullets.Count + 1) -Because 'nothing out, one in'
            @(Get-CwChips $script:cwCards['f3-265-none-agent']).Count | Should -Be 1 -Because 'the card still books, so its money sentence is still lifted into the chip'
            (@(Get-CwChips $script:cwCards['f3-265-none-agent']) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards['f3-265-none']) -join '|')
            (ConvertTo-StableDecimal $script:cwRows['f3-265-none-agent'].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows['f3-265-none'].'Estimated Annual Savings (EUR)'))
            $script:cwRows['f3-265-none-agent'].'Assessment Confidence' | Should -BeExactly $script:cwRows['f3-265-none'].'Assessment Confidence'
            # the held count changes nothing at all: same seat, same tenant, an entry with nothing positive in it renders the same card byte for byte
            $script:cwTexts['f3-265-none-agent'] | Should -BeExactly $script:cwTexts['f3-265-none-obs'] -Because 'the held agent interaction changes nothing: f3-265-none-obs is the same seat on the same tenant with a quiet entry'
            $script:cwCards['f3-265-none-agent'] | Should -BeExactly $script:cwCards['f3-265-none-obs']
            $script:cwTexts['f3-265-none-agent-unc'] | Should -BeExactly $script:cwTexts['f3-265-none']
            $script:cwCards['f3-265-none-agent-unc'] | Should -BeExactly $script:cwCards['f3-265-none']
        }

        It 'a card with no activity at all loses master''s "No activity detected" bullet beside a confirmed Copilot interaction too (the path the agent interaction covered before the Studio hold): the observed absence bullet takes its place, the booked figure and chip are master''s, and the unconfirmed twin renders master''s card exactly' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3-265-none-copilot'
            $bullets = @(Get-CwBullets $script:cwCards['f3-265-none-copilot'])
            $twinBullets = @(Get-CwBullets $script:cwCards['f3-265-none'])
            @($twinBullets | Where-Object { $_ -ceq 'No activity detected across any workload in the report period.' }).Count | Should -Be 1 -Because 'non-vacuity: master''s card has the bullet'
            @($bullets | Where-Object { $_ -like 'No activity detected*' }).Count | Should -Be 0
            @($bullets | Where-Object { $_ -ceq 'The audit log shows no Power Apps launch or flow authoring by this account in the last 90 days, but it may not cover every environment.' }).Count | Should -Be 1
            $bullets.Count | Should -Be $twinBullets.Count -Because 'one bullet out, one in'
            @(Get-CwChips $script:cwCards['f3-265-none-copilot']).Count | Should -Be 1 -Because 'the card still books, so its money sentence is still lifted into the chip'
            (@(Get-CwChips $script:cwCards['f3-265-none-copilot']) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards['f3-265-none']) -join '|')
            (ConvertTo-StableDecimal $script:cwRows['f3-265-none-copilot'].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows['f3-265-none'].'Estimated Annual Savings (EUR)'))
            $script:cwRows['f3-265-none-copilot'].'Assessment Confidence' | Should -BeExactly $script:cwRows['f3-265-none'].'Assessment Confidence'
            $script:cwTexts['f3-265-none-copilot-unc'] | Should -BeExactly $script:cwTexts['f3-265-none']
            $script:cwCards['f3-265-none-copilot-unc'] | Should -BeExactly $script:cwCards['f3-265-none']
        }

        It 'the longest realistic positive (SharePoint, Teams chat, two legs from a partial read) renders whole bullets of at most 40 words within the budget; its bullets are reported, not asserted' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3-265-wide-pos'
            Assert-CwWholeBullets 'f3-265-wide'
            Assert-CwBulletBudget -Case 'f3-265-wide-pos' -Limit 7
            @(Get-CwChips $script:cwCards['f3-265-wide-pos']).Count | Should -Be 0
        }
    }

    Context '125 with the audit log (audit-log PR 2, Task 7) -- the four notes in every state and the card a confirmed positive leaves, through the real chain' {
        # (A Context-body variable is a discovery-time variable: an It body sees only what -ForEach hands it, so every row carries what its body needs.)
        $cwG125Arms = @(
            @{ Arm = 'nodep'; Ending = 'require a license' }
            @{ Arm = 'swap'; Ending = 'may require the current license' }
        )
        $cwG125NoteCases = foreach ($g125Row in $cwG125Arms) {
            foreach ($g125NoteState in @('obs', 'obsp', 'obs1', 'meas')) { @{ Arm = $g125Row.Arm; Ending = $g125Row.Ending; State = $g125NoteState; Case = "g125-$($g125Row.Arm)-$g125NoteState"; Twin = "g125-$($g125Row.Arm)-unread" } }
        }
        $cwG125PositiveCases = foreach ($g125Row in $cwG125Arms) {
            foreach ($g125Positive in @(
                    @{ Key = 'pos'; Use = '3 Power Apps launches observed in the last 90 days' }
                    @{ Key = 'posf'; Use = '2 flow authoring events observed in the last 90 days' }
                    @{ Key = 'posb'; Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days' }
                    @{ Key = 'posp'; Use = '3 Power Apps launches observed in the collected portions of the last 90 days' })) {
                @{ Arm = $g125Row.Arm; Case = "g125-$($g125Row.Arm)-$($g125Positive.Key)"; Twin = "g125-$($g125Row.Arm)-unread"; Use = $g125Positive.Use }
            }
        }

        # GUEST RULE (owner decision 2026-10-25, Helpers' Test-AuditLogGuestAccount): no probe has shown which key a guest's audit-log records carry, so a guest's zero is never read, in any family, and scenario 125 sees
        # only guests. Every zero state below -- observed, observed from a partial read, observed from a one-day read, measured -- therefore answers the UNREAD note: the card is the unread twin's card byte for byte and the
        # absence sentence these cases used to pin (the would-be sentence is still built here, so the case flips back when the rule is lifted) is asserted ABSENT. A guest's positive is unchanged (the Positive Its below).
        # obsp is a partial read of 63 of the 90 days and obs1 a read of ONE day: the collector's longest window phrase, so the longest absence bullet it can produce (35 words).
        It '<Case>: a guest''s zero is read as the unread note -- the card is the unread twin''s card exactly, no absence bullet, and every bullet is at most 40 words -- guest rule 2026-10-25: unread' -Skip:(-not $script:cwHasNode) -ForEach $cwG125NoteCases {
            Assert-CwWholeBullets $Case
            $windowText = switch ($State) {
                'obsp' { 'in the 63 of the last 90 days the audit log covered' }
                'obs1' { 'in the 1 day of the last 90 days the audit log covered' }
                default { 'in the last 90 days' }
            }
            $lead = "The audit log shows no Power Apps launch or flow authoring by this guest $windowText"
            $absence = if ($State -eq 'meas') { "$lead." } else { "$lead, but it may not cover every environment." }
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$Twin : non-vacuity, the twin rendered a bullet list"
            @($bullets | Where-Object { $_ -ceq $absence }).Count | Should -Be 0 -Because "$Case : a guest's zero is never read (guest rule 2026-10-25), so the absence sentence is not written"
            @($bullets | Where-Object { $_ -like 'The audit log shows*' }).Count | Should -Be 0 -Because "$Case : nothing the audit log shows reaches the card of a guest whose log shows nothing positive"
            $script:cwTexts[$Case] | Should -BeExactly $script:cwTexts[$Twin] -Because "$Case : the unread form -- the unread twin's text, byte for byte (guest rule 2026-10-25)"
            $script:cwCards[$Case] | Should -BeExactly $script:cwCards[$Twin] -Because "$Case : and the unread twin's rendered card"
            $bullets.Count | Should -Be $twinBullets.Count -Because "$Case : the state adds no bullet to the unread card"
            ($bullets -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every bullet is the twin's, word for word"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : the chips are the twin's"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count -Because "$Case : no callout is added or lost"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin books"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly $script:cwRows[$Twin].'Assessment Confidence' -Because "$Case : a zero from the log never moves the confidence"
        }

        It '<Case>: the note stays ONE sentence and a callout -- today''s note in every state, because a guest''s measured zero is not read either (the narrowed note is unreachable) -- and no absence is inside it -- guest rule 2026-10-25: unread' -Skip:(-not $script:cwHasNode) -ForEach $cwG125NoteCases {
            $unreadCallout = "Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate), these are not visible in usage reports and $Ending."
            $narrowedCallout = "Note: verify the guest does not run flows or model-driven apps, this audit does not read them, and they $Ending."
            $callout = $unreadCallout
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            @($callouts | Where-Object { $_ -ceq $narrowedCallout }).Count | Should -Be 0 -Because "$Case : the note narrows only on a measured zero, and a guest's zero is never read (guest rule 2026-10-25)"
            @($callouts | Where-Object { $_ -ceq $callout }).Count | Should -Be 1 -Because "$Case : the Power Platform caution is one callout"
            foreach ($one in @($callouts | Where-Object { $_ -like 'Note: verify the guest*' })) {
                $one | Should -Not -BeLike '*audit log*' -Because "$Case : the absence is a bullet of its own, not part of the callout"
                @($one -split '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because "$Case : the callout is one sentence for the splitter"
            }
            @(Get-CwCallouts $script:cwCards[$Twin] | Where-Object { $_ -ceq $unreadCallout }).Count | Should -Be 1 -Because "$Twin : non-vacuity, today's callout"
        }

        It 'the real state today (the log loaded and the coverage stated, no family confirmed) renders the unread card exactly: <Arm>' -Skip:(-not $script:cwHasNode) -ForEach $cwG125Arms {
            $script:cwTexts["g125-$Arm-unc"] | Should -BeExactly $script:cwTexts["g125-$Arm-unread"]
            $script:cwCards["g125-$Arm-unc"] | Should -BeExactly $script:cwCards["g125-$Arm-unread"]
            (ConvertTo-StableDecimal $script:cwRows["g125-$Arm-unc"].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows["g125-$Arm-unread"].'Estimated Annual Savings (EUR)'))
            $script:cwRows["g125-$Arm-unc"].'Assessment Confidence' | Should -BeExactly $script:cwRows["g125-$Arm-unread"].'Assessment Confidence'
            $script:cwTexts["g125-$Arm-unread"] | Should -Not -BeLike '*audit log*' -Because "g125-$Arm-unread : master's card names no audit log"
        }

        It '<Case>: a confirmed positive is ONE callout that names the use and asks which license supports it; the no-dependency card gains the activity sentence as one whole bullet of its own and drops from High to Review; the figure, the chips and the callouts are the twin''s' -Skip:(-not $script:cwHasNode) -ForEach $cwG125PositiveCases {
            $activityBullet = 'This guest holds POWER_BI_PRO and shows activity in the period, review what that access is used for before treating the license as removable.'
            $callout = "Note: the audit log shows $Use by this guest, verify which license supports that use before changing the guest's assigned licenses."
            Assert-CwWholeBullets $Case -KnownPronounLed @($activityBullet)
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            @($callouts | Where-Object { $_ -ceq $callout }).Count | Should -Be 1 -Because "$Case : the note is one callout that names the use"
            @($callout -split '(?<=[.!?])\s+(?=[A-Z0-9])').Count | Should -Be 1 -Because "$Case : and one sentence for the splitter"
            $callouts.Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count -Because "$Case : no callout is added or lost"
            $script:cwTexts[$Case] | Should -Not -Match 'would end'
            $script:cwTexts[$Case] | Should -Not -BeLike '*actively use Power Platform*'
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : the chips are the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin books"
            if ($Arm -eq 'nodep') {
                $script:cwRows[$Twin].'Assessment Confidence' | Should -BeExactly 'High' -Because "$Twin : non-vacuity, master's no-dependency card is High on this seat"
                $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
                @($bullets | Where-Object { $_ -ceq $activityBullet }).Count | Should -Be 1 -Because "$Case : the activity sentence is one whole bullet"
                $bullets.Count | Should -Be ($twinBullets.Count + 1) -Because "$Case : the activity sentence is the one bullet a positive adds"
                (@($bullets | Where-Object { $_ -cne $activityBullet }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            }
            else {
                $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly $script:cwRows[$Twin].'Assessment Confidence'
                ($bullets -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : the swap card's bullets are the twin's, word for word"
            }
        }

        # STUDIO HOLD (owner decision 2026-10-25): no probe has shown whose identity an autonomous Copilot Studio agent's run carries, so the positive count of Copilot Studio agent interactions is never read -- not activity, not
        # in the evidence phrase, not a Positive of the Power Platform clause -- although the copilot family is confirmed. The four cases stamp 4 of them on the no-dependency guest in the four tenants this section always used
        # (the copilot family confirmed alone; every family confirmed with no coverage statement, on a one-day read, and with the coverage stated), and each now renders the unread twin's card byte for byte (for the
        # last three the GUEST RULE says the same of the zero states: a guest's zero is never read). The path they covered is kept on agent AUTHORING in the next It.
        It '<Case>: a Copilot Studio agent interaction is HELD -- the no-dependency card is the unread twin''s card exactly (no activity sentence, no evidence sentence, no absence, today''s note, High confidence) -- Studio hold 2026-10-25: unread' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'g125-nodep-agent-alone' }
            @{ Case = 'g125-nodep-agent-obs' }
            @{ Case = 'g125-nodep-agent-obs1' }
            @{ Case = 'g125-nodep-agent-meas' }
        ) {
            $twinName = 'g125-nodep-unread'
            $activityBullet = 'This guest holds POWER_BI_PRO and shows activity in the period, review what that access is used for before treating the license as removable.'
            $unreadCallout = 'Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate), these are not visible in usage reports and require a license.'
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$twinName])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$twinName : non-vacuity, the twin rendered a bullet list"
            @($bullets | Where-Object { $_ -ceq $activityBullet }).Count | Should -Be 0 -Because "$Case : a held agent interaction is no activity the card can read (Studio hold 2026-10-25), so the card does not say the guest shows activity"
            @($bullets | Where-Object { $_ -like 'The audit log shows*' }).Count | Should -Be 0 -Because "$Case : and no sentence names the held interaction or, for a guest, a zero (Studio hold and guest rule 2026-10-25)"
            $script:cwTexts[$Case] | Should -Not -BeLike '*audit log*' -Because "$Case : the card names no audit log, as the unread twin's does not"
            Assert-CwWholeBullets $Case
            $script:cwTexts[$Case] | Should -BeExactly $script:cwTexts[$twinName] -Because "$Case : the unread form -- the unread twin's text, byte for byte"
            $script:cwCards[$Case] | Should -BeExactly $script:cwCards[$twinName] -Because "$Case : and the unread twin's rendered card"
            $bullets.Count | Should -Be $twinBullets.Count -Because "$Case : the held count adds no bullet"
            ($bullets -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every bullet is the twin's, word for word"
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            @($callouts | Where-Object { $_ -ceq $unreadCallout }).Count | Should -Be 1 -Because "$Case : the Power Platform caution is today's one callout"
            $callouts.Count | Should -Be @(Get-CwCallouts $script:cwCards[$twinName]).Count -Because "$Case : no callout is added or lost"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$twinName]) -join '|') -Because "$Case : the chips are the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$twinName].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            $script:cwRows[$twinName].'Assessment Confidence' | Should -BeExactly 'High' -Because "$twinName : non-vacuity, master's no-dependency card is High on this seat"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'High' -Because "$Case : a held count leaves the twin's High (it moved the card to Review while the interaction was read)"
        }

        It '<Case>: an agent authoring event alone (the path the agent interaction covered before the Studio hold) gives the no-dependency card the activity sentence AND the sentence naming the evidence, each one whole bullet of its own, and drops it from High to Review; the Power Platform note is today''s note in every tenant -- a guest''s zero is never read, so no absence bullet follows (guest rule 2026-10-25) -- and the figure, chips and callouts are the twin''s' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'g125-nodep-author-alone'; Evidence = 'observed in the last 90 days' }
            @{ Case = 'g125-nodep-author-obs'; Evidence = 'observed in the last 90 days' }
            @{ Case = 'g125-nodep-author-obs1'; Evidence = 'observed in the collected portions of the last 90 days' }
            @{ Case = 'g125-nodep-author-meas'; Evidence = 'observed in the last 90 days' }
        ) {
            $twinName = 'g125-nodep-unread'
            $activityBullet = 'This guest holds POWER_BI_PRO and shows activity in the period, review what that access is used for before treating the license as removable.'
            $unreadCallout = 'Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate), these are not visible in usage reports and require a license.'
            Assert-CwWholeBullets $Case -KnownPronounLed @($activityBullet)
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$twinName])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$twinName : non-vacuity, the twin rendered a bullet list"
            $evidenceBullet = "The audit log shows 1 agent authoring event $Evidence by this guest."
            @($bullets | Where-Object { $_ -ceq $activityBullet }).Count | Should -Be 1 -Because "$Case : the activity sentence is one whole bullet"
            @($bullets | Where-Object { $_ -ceq $evidenceBullet }).Count | Should -Be 1 -Because "$Case : the evidence is one whole bullet of its own"
            [array]::IndexOf($bullets, $evidenceBullet) | Should -Be ([array]::IndexOf($bullets, $activityBullet) + 1) -Because "$Case : the evidence bullet follows the activity bullet"
            @($bullets | Where-Object { $_ -like 'The audit log shows no Power Apps launch or flow authoring*' }).Count | Should -Be 0 -Because "$Case : a guest's zero is never read (guest rule 2026-10-25), even where every family is confirmed, so the absence sentence of the old observed and measured arms is not written"
            $bullets.Count | Should -Be ($twinBullets.Count + 2) -Because "$Case : the activity sentence and the evidence are the two bullets the count adds"
            (@($bullets | Where-Object { $_ -cne $activityBullet -and $_ -cne $evidenceBullet }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            @($callouts | Where-Object { $_ -ceq $unreadCallout }).Count | Should -Be 1 -Because "$Case : the Power Platform caution is today's one callout, in every tenant"
            $callouts.Count | Should -Be @(Get-CwCallouts $script:cwCards[$twinName]).Count -Because "$Case : no callout is added or lost"
            $script:cwTexts[$Case] | Should -Not -BeLike '*Note: the audit log shows*' -Because "$Case : an agent count is no Positive for the Power Platform note"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$twinName]) -join '|') -Because "$Case : the chips are the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$twinName].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            $script:cwRows[$twinName].'Assessment Confidence' | Should -BeExactly 'High' -Because "$twinName : non-vacuity, master's no-dependency card is High on this seat"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
        }
    }

    Context '125 with the audit log (audit-log PR 2, Task 9b) -- the copilot family''s evidence is named once, in a sentence of its own, through the real chain' {
        # The seat holds POWER_BI_PRO (the license name the fixtures print), the long-name seat the 16-word name below, the suite seat Microsoft 365 E3 (SPE_E3). The twin of a case is the card master writes for the same seat.
        # Since 2026-10-25: the three counts of -copilot3 (an agent interaction, an agent authoring event, 12 Copilot interactions) name TWO, because the agent interaction is Copilot Studio's and held (Studio hold); and the
        # two -obs1 cases read a ONE-day window of every family with the coverage stated, which used to add the absence sentence and now does not, because a guest's zero is never read (guest rule): their Kind is 'unread'
        # and their name carries the rule. The observed branch of the body is the one a lifted guest rule returns those rows to.
        It '<Case><Suffix>: the evidence is ONE whole bullet of at most 40 words right after the activity bullet; the card has the twin''s other bullets (and the absence sentence where the note''s clause states one), callouts, chips and figure, at Review' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'g125-nodep-copilot-alone'; Suffix = ''; Twin = 'g125-nodep-unread'; Licence = 'POWER_BI_PRO'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 12 Copilot interactions observed in the last 90 days by this guest.' }
            @{ Case = 'g125-nodep-copilot3-alone'; Suffix = ''; Twin = 'g125-nodep-unread'; Licence = 'POWER_BI_PRO'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the last 90 days by this guest.' }
            @{ Case = 'g125-nodep-copilot3-p'; Suffix = ''; Twin = 'g125-nodep-unread'; Licence = 'POWER_BI_PRO'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days by this guest.' }
            @{ Case = 'g125-nodep-copilot3-obs1'; Suffix = ' -- guest rule 2026-10-25: unread'; Twin = 'g125-nodep-unread'; Licence = 'POWER_BI_PRO'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days by this guest.' }
            @{ Case = 'g125-nodep-copilot3-long'; Suffix = ''; Twin = 'g125-nodep-long-unread'; Licence = 'Microsoft 365 E5 (no Teams); Microsoft Power BI Pro; Microsoft Teams Premium; Windows 10/11 Enterprise E5'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days by this guest.' }
            @{ Case = 'g125-suite-copilot3-p'; Suffix = ''; Twin = 'g125-suite-unread'; Licence = 'SPE_E3'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days by this guest.' }
            @{ Case = 'g125-suite-copilot3-obs1'; Suffix = ' -- guest rule 2026-10-25: unread'; Twin = 'g125-suite-unread'; Licence = 'SPE_E3'; Kind = 'unread'; Window = ''; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days by this guest.' }
        ) {
            # (the dashboard turns a semicolon between licenses into a comma: cleanBody)
            $activityBullet = "This guest holds $($Licence.Replace('; ', ', ')) and shows activity in the period, review what that access is used for before treating the license as removable."
            $lead = "The audit log shows no Power Apps launch or flow authoring by this guest $Window"
            $absence = "$lead, but it may not cover every environment."
            $unreadCallout = 'Note: verify the guest does not actively use Power Platform services (Power Apps, Power Automate), these are not visible in usage reports and require a license.'
            Assert-CwWholeBullets $Case -KnownPronounLed @($activityBullet)
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$Twin : non-vacuity, the twin rendered a bullet list"
            @($bullets | Where-Object { $_ -ceq $activityBullet }).Count | Should -Be 1 -Because "$Case : the activity sentence is one whole bullet"
            @($bullets | Where-Object { $_ -like '*4 agent interaction*' }).Count | Should -Be 0 -Because "$Case : no sentence names a Copilot Studio agent interaction -- the rows that stamp 4 of them hold them (Studio hold 2026-10-25)"
            @($bullets | Where-Object { $_ -like 'The audit log shows no Power Apps launch or flow authoring*' }).Count | Should -Be 0 -Because "$Case : a guest's zero is never read (guest rule 2026-10-25), so no absence is written beside the evidence"
            @($bullets | Where-Object { $_ -ceq $Evidence }).Count | Should -Be 1 -Because "$Case : the evidence is one whole bullet of its own"
            @($Evidence -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : the evidence bullet is at most 40 words"
            [array]::IndexOf($bullets, $Evidence) | Should -Be ([array]::IndexOf($bullets, $activityBullet) + 1) -Because "$Case : the evidence bullet follows the activity bullet"
            if ($Kind -eq 'unread') {
                $bullets.Count | Should -Be ($twinBullets.Count + 2) -Because "$Case : the activity sentence and the evidence are the two bullets the copilot-family count adds"
                (@($bullets | Where-Object { $_ -cne $activityBullet -and $_ -cne $Evidence }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            }
            else {
                @($bullets | Where-Object { $_ -ceq $absence }).Count | Should -Be 1 -Because "$Case : the absence is one whole bullet"
                $bullets.Count | Should -Be ($twinBullets.Count + 3) -Because "$Case : the activity sentence, the evidence and the absence are the three bullets the state adds"
                (@($bullets | Where-Object { $_ -cne $activityBullet -and $_ -cne $Evidence -and $_ -cne $absence }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            }
            @($bullets).Count | Should -BeLessOrEqual 7 -Because "$Case : the 7-bullet budget"
            $callouts = @(Get-CwCallouts $script:cwCards[$Case])
            @($callouts | Where-Object { $_ -ceq $unreadCallout }).Count | Should -Be 1 -Because "$Case : the Power Platform caution is today's one callout (the copilot family's count is no launch)"
            $callouts.Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count -Because "$Case : no callout is added or lost"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : the chips are the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin books"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
        }

        It '<Case>: a launch or a flow authoring event beside copilot-family counts -- the note names the launch (and the flow event) and the card writes the copilot family''s sentence after the activity sentence, each fact once, whole bullets' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'g125-nodep-mixed'; Use = '3 Power Apps launches observed in the last 90 days'; Evidence = 'The audit log shows 12 Copilot interactions observed in the last 90 days by this guest.' }
            # g125-nodep-five / -five-p stamp FIVE counts (3 launches, 2 flow events, 4 agent interactions, 1 agent authoring event, 12 Copilot interactions); the agent interactions are Copilot Studio's and held (owner decision 2026-10-25), so the sentence of its own names two.
            @{ Case = 'g125-nodep-five'; Use = '3 Power Apps launches and 2 flow authoring events observed in the last 90 days'; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the last 90 days by this guest.' }
            @{ Case = 'g125-nodep-five-p'; Use = '3 Power Apps launches and 2 flow authoring events observed in the collected portions of the last 90 days'; Evidence = 'The audit log shows 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days by this guest.' }
        ) {
            $twinName = 'g125-nodep-unread'
            $activityBullet = 'This guest holds POWER_BI_PRO and shows activity in the period, review what that access is used for before treating the license as removable.'
            $callout = "Note: the audit log shows $Use by this guest, verify which license supports that use before changing the guest's assigned licenses."
            Assert-CwWholeBullets $Case -KnownPronounLed @($activityBullet)
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$twinName])
            $script:cwTexts[$Case] | Should -Not -BeLike '*4 agent interaction*' -Because "$Case : no sentence names a Copilot Studio agent interaction -- the rows that stamp 4 of them hold them (Studio hold 2026-10-25)"
            @($bullets | Where-Object { $_ -ceq $activityBullet }).Count | Should -Be 1
            @($bullets | Where-Object { $_ -ceq $Evidence }).Count | Should -Be 1 -Because "$Case : the copilot family's evidence is one whole bullet of its own"
            @($Evidence -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : the evidence bullet is at most 40 words"
            [array]::IndexOf($bullets, $Evidence) | Should -Be ([array]::IndexOf($bullets, $activityBullet) + 1) -Because "$Case : the evidence bullet follows the activity bullet"
            $bullets.Count | Should -Be ($twinBullets.Count + 2) -Because "$Case : the activity sentence and the copilot family's sentence are the two bullets a confirmed use adds; the note names the launch"
            (@($bullets | Where-Object { $_ -cne $activityBullet -and $_ -cne $Evidence }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            @($bullets).Count | Should -BeLessOrEqual 7 -Because "$Case : the 7-bullet budget"
            @(Get-CwCallouts $script:cwCards[$Case] | Where-Object { $_ -ceq $callout }).Count | Should -Be 1 -Because "$Case : the note is one callout that names the use"
            $evidenceItem = ($Evidence.Substring('The audit log shows '.Length) -replace ' by this guest\.$', '')
            ([regex]::Matches([System.Net.WebUtility]::HtmlDecode($script:cwCards[$Case]), [regex]::Escape($evidenceItem))).Count | Should -Be 1 -Because "$Case : the copilot family's counts are named once"
            $script:cwTexts[$Case] | Should -Not -MatchExactly 'The audit log shows (?!no )[^.]*Power Apps launch' -Because "$Case : the sentence of its own never names the launch the note names"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$twinName].'Estimated Annual Savings (EUR)'))
        }
    }
    Context '280 and 120 -- the measured zero' {
        It 'LOW_EXCHANGE and LOW_TEAMS render their lead-ins whole: <Case>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'obs-positive'; Exchange = 'Low Exchange activity (3 sent, 4 received).'; Teams = 'Low Teams activity (7 actions).' }
            @{ Case = 'obs-zero';     Exchange = 'No email was sent or received in the report period.'; Teams = 'No Teams chats, calls or meetings attended were recorded in the report period.' }
        ) {
            # two assessments in one row: render-wise they are two cards; the lead sentence is a
            # single-sentence-then-advice body, so the lead stands as a bullet of its own
            $card = $script:cwCards[$Case]
            $card | Should -Not -BeNullOrEmpty
            $text = [System.Net.WebUtility]::HtmlDecode($card)
            $text | Should -BeLike "*$Exchange*"
            $text | Should -BeLike "*$Teams*"
            foreach ($b in (Get-CwBullets $card)) {
                $b | Should -MatchExactly '^[A-Z0-9]'
                $b | Should -Match '[.!?]$'
                $b | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b'
            }
            (Get-CwBullets $card).Count | Should -BeGreaterThan 1
            @(Get-CwBullets $card | Where-Object { $_ -ceq $Exchange }).Count | Should -Be 1
            @(Get-CwBullets $card | Where-Object { $_ -ceq $Teams }).Count | Should -Be 1
        }

        It 'the Plan 2 right-size card keeps its bullets whole with the new email note: <Case>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'exo-positive'; Note = '30 emails in the report period (Low intensity)' }
            @{ Case = 'exo-zero';     Note = 'no email sent or received in the report period' }
        ) {
            Assert-CwWholeBullets $Case
            $text = [System.Net.WebUtility]::HtmlDecode($script:cwCards[$Case])
            $text | Should -BeLike "*$Note*"
        }
    }

    # ---- Task 3 (scenario 100) Contexts go below this line ----

    Context '100 with the audit log (audit-log PR 3, Task 3) -- COPILOT_ACTIVE and COPILOT_WATCHLIST through the real chain: the sentences are whole bullets of their own, in the right place, and the budget against the unaudited twin' {
        BeforeAll {
            # The words of one rendered bullet, the way Assert-CwWholeBullets counts them.
            function script:Measure-CwBulletWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
            $script:cwIntensity = 'The audit log shows 12 Copilot interactions on 5 days observed in the last 90 days, 4 with accessed resources, 9 prompts.'
            $script:cwHostLine = 'Most used in Teams (7), Word (3) and Chat (2).'
            $script:cwNoneLine = 'None of the Copilot interactions is a verified prompt.'
            $script:cwWatchInter = 'The audit log shows 12 Copilot interactions observed in the last 90 days.'
            $script:cwReportLine = 'No Copilot activity recorded in the usage report.'
        }

        It 'every case rendered a card, and every bullet of every COPILOT_ACTIVE and COPILOT_WATCHLIST card is whole: <Case>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-act-apps-unread' }, @{ Case = 'c100-act-apps' }, @{ Case = 'c100-act-apps-longest' }
            @{ Case = 'c100-act-veto' }, @{ Case = 'c100-act-veto-unavail' }, @{ Case = 'c100-act-veto-business' }, @{ Case = 'c100-act-veto-longest' }, @{ Case = 'c100-act-veto-longest-unavail' }
            @{ Case = 'c100-act-veto-hosts4' }, @{ Case = 'c100-act-veto-hosts1' }, @{ Case = 'c100-act-veto-hosts36' }
            @{ Case = 'c100-act-apps-note-unread' }, @{ Case = 'c100-act-apps-note' }, @{ Case = 'c100-act-veto-note' }
            @{ Case = 'c100-wl-active-unread' }, @{ Case = 'c100-wl-inter-idle' }, @{ Case = 'c100-wl-inter-idle-unavail' }, @{ Case = 'c100-wl-inter-active' }
            @{ Case = 'c100-wl-inter-active-unavail-unread' }, @{ Case = 'c100-wl-inter-active-unavail' }, @{ Case = 'c100-wl-launch-active' }, @{ Case = 'c100-wl-mixed-p' }
            @{ Case = 'c100-wl-mixed-p-unavail' }, @{ Case = 'c100-wl-note-unread' }, @{ Case = 'c100-wl-note' }, @{ Case = 'c100-wl-wide-unread' }, @{ Case = 'c100-wl-wide-enterprise' }, @{ Case = 'c100-wl-wide' }
            # c100-wl-agent-idle left this list on 2026-10-25 (Studio hold): its held agent interaction is never read, so it is master's COPILOT_RECLAIM card of an idle holder, which chips its money; its own It is below. -author-idle takes its place.
            @{ Case = 'c100-wl-author-idle' }, @{ Case = 'c100-wl-agent-active' }, @{ Case = 'c100-wl-author-active' }, @{ Case = 'c100-wl-wide-mixed-p' }, @{ Case = 'c100-wl-wide-enterprise-mixed-p' }
            @{ Case = 'c100-wl-wide-launch' }, @{ Case = 'c100-wl-wide-mixed-p-unavail' }, @{ Case = 'c100-wl-wide-enterprise-unread' }
            @{ Case = 'c100-wl-wide-unavail-unread' }, @{ Case = 'c100-wl-wide-enterprise-unavail-unread' }, @{ Case = 'c100-wl-wide-enterprise-unavail-mixed-p' }
        ) {
            $script:cwCards[$Case] | Should -Not -BeNullOrEmpty -Because "$Case rendered"
            Assert-CwWholeBullets $Case
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : neither card form chips a figure (the at-risk spend is not a booked label, the active card names no money)"
        }

        It 'COPILOT_ACTIVE with the usage report''s apps: master''s card (the twin) plus exactly two bullets, the intensity sentence and the host sentence, right after the closing sentence' -Skip:(-not $script:cwHasNode) {
            $twin = @(Get-CwBullets $script:cwCards['c100-act-apps-unread'])
            $card = @(Get-CwBullets $script:cwCards['c100-act-apps'])
            $twin.Count | Should -Be 2
            $card.Count | Should -Be ($twin.Count + 2)
            $card[0] | Should -BeExactly $twin[0]
            $card[1] | Should -BeExactly 'Monitor adoption depth for ROI.'
            $card[2] | Should -BeExactly $script:cwIntensity
            $card[3] | Should -BeExactly $script:cwHostLine
            @(Get-CwCallouts $script:cwCards['c100-act-apps']).Count | Should -Be 0
        }

        It 'COPILOT_ACTIVE, the veto alone: <Case> -- five bullets: the lead, what the usage report said, the intensity sentence, the host sentence, the closing sentence' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-act-veto'; Lead = 'M365 Copilot license assigned.'; Report = 'The usage report showed no Copilot activity.' }
            @{ Case = 'c100-act-veto-unavail'; Lead = 'M365 Copilot license assigned.'; Report = 'The Copilot usage report was unavailable this run.' }
            @{ Case = 'c100-act-veto-business'; Lead = 'M365 Copilot (Business) license assigned.'; Report = 'The usage report showed no Copilot activity.' }
        ) {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $card.Count | Should -Be 5
            $card[0] | Should -BeExactly $Lead
            $card[1] | Should -BeExactly $Report
            $card[2] | Should -BeExactly $script:cwIntensity
            $card[3] | Should -BeExactly $script:cwHostLine
            $card[4] | Should -BeExactly 'Monitor adoption depth for ROI.'
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0
            $script:cwRows[$Case].'Estimated Annual Savings (EUR)' | Should -Not -BeNullOrEmpty
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "$Case : a holder the log shows prompting books nothing"
        }

        It 'the longest forms: the intensity sentence is ONE whole bullet of 26 words and the host sentence ONE of 20 (plan evidence E2c), on the usage-report-active card and on the veto card with the unavailable lead' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-act-apps-longest'; Bullets = 4 }
            @{ Case = 'c100-act-veto-longest'; Bullets = 5 }
            @{ Case = 'c100-act-veto-longest-unavail'; Bullets = 5 }
        ) {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $card.Count | Should -Be $Bullets
            $intensity = @($card | Where-Object { $_ -clike 'The audit log shows 1234 Copilot interactions on 90 days observed in the collected portions of the last 180 days, 1000 with accessed resources, 2000 prompts.' })
            $intensity.Count | Should -Be 1 -Because "$Case : the intensity sentence is a bullet of its own"
            (Measure-CwBulletWords $intensity[0]) | Should -Be 26
            $hostLine = @($card | Where-Object { $_ -clike 'Most used in Security Copilot Standalone (400), Copilot in Azure (300) and Copilot in Defender (200), with 33 other hosts.' })
            $hostLine.Count | Should -Be 1 -Because "$Case : the host sentence is a bullet of its own"
            (Measure-CwBulletWords $hostLine[0]) | Should -Be 20
            $script:cwTexts[$Case] | Should -Not -BeLike '*Host01*' -Because "$Case : the other 33 hosts stay in the CSV and the dashboard's detail"
        }

        It 'the host list: <Case> reads as one bullet "<Expect>"' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-act-veto-hosts4'; Expect = 'Most used in Teams (7), Word (3) and Chat (1), with 1 other host.' }
            @{ Case = 'c100-act-veto-hosts1'; Expect = 'Most used in Word (12).' }
            @{ Case = 'c100-act-veto-hosts36'; Expect = 'Most used in Security Copilot Standalone (400), Copilot in Azure (300) and Copilot in Defender (200), with 33 other hosts.' }
        ) {
            @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Expect }).Count | Should -Be 1
            @(Get-CwBullets $script:cwCards[$Case]).Count | Should -Be 5
        }

        It 'the order beside the mailbox note (CI-11): <Case> -- the audit sentences are bullets and come BEFORE the NOTE: sentence, which is the last sentence of the card and the one callout the page sets after the bullets' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-act-apps-note'; Twin = 'c100-act-apps-note-unread'; Extra = 2 }
            @{ Case = 'c100-act-veto-note'; Twin = ''; Extra = 0 }
        ) {
            $text = $script:cwTexts[$Case]
            $text.IndexOf('The audit log shows', [StringComparison]::Ordinal) | Should -BeGreaterThan 0 -Because 'non-vacuity: the card names the log'
            $text.IndexOf('The audit log shows', [StringComparison]::Ordinal) | Should -BeLessThan $text.IndexOf('NOTE:', [StringComparison]::Ordinal) -Because "$Case : the audit sentences sit before the NOTE: sentence in the card's text"
            $text | Should -Match 'Exchange Online\.$' -Because "$Case : nothing follows the NOTE: sentence"
            $card = $script:cwCards[$Case]
            $callouts = @(Get-CwCallouts $card)
            $callouts.Count | Should -Be 1
            $callouts[0] | Should -BeLike 'Note: this account has no Exchange Online mailbox*'
            $callouts[0] | Should -Not -BeLike '*audit log*' -Because "$Case : the audit sentences are not swallowed into the callout"
            $card.IndexOf('<strong>Note:</strong>', [StringComparison]::Ordinal) | Should -BeGreaterThan $card.IndexOf('</ul>', [StringComparison]::Ordinal) -Because "$Case : the page sets the callout after the bullets"
            $bullets = @(Get-CwBullets $card)
            @($bullets | Where-Object { $_ -ceq $script:cwIntensity }).Count | Should -Be 1
            @($bullets | Where-Object { $_ -ceq $script:cwHostLine }).Count | Should -Be 1
            if ($Twin) { $bullets.Count | Should -Be (@(Get-CwBullets $script:cwCards[$Twin]).Count + $Extra) -Because "$Case : the two audit sentences are the only bullets the twin lacks" }
        }

        # The measured arm: the licence and the workloads, then the owner's usage-report sentence of its own, then the log's sentences -- six bullets. The unmeasured arm keeps its lead and
        # closes with the owner's notice ("could not be measured from the usage report", the parenthesis kept): five bullets.
        It 'COPILOT_WATCHLIST, an idle holder with Copilot interactions and no verified prompt: <Case> -- <Bullets> bullets, in the order the card is written' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-wl-inter-idle'; Bullets = 6; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads.'; Report = 'No Copilot activity recorded in the usage report.'; Tail = 'Candidate for enablement/training before reclaiming.' }
            @{ Case = 'c100-wl-inter-idle-unavail'; Bullets = 5; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads.'; Report = ''; Tail = 'Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable), verify actual usage before treating this as a training candidate.' }
        ) {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $expected = @($Lead)
            if ($Report) { $expected += $Report }
            $expected += @($script:cwWatchInter, $script:cwNoneLine, $Tail, 'At-risk spend: *')
            $expected.Count | Should -Be $Bullets -Because 'non-vacuity: the expectation lists the bullets the row names'
            $card.Count | Should -Be $Bullets
            for ($i = 0; $i -lt $expected.Count; $i++) { $card[$i] | Should -BeLikeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $Bullets" }
            $script:cwTexts[$Case] | Should -Not -BeLike '*zero Copilot activity*' -Because "$Case : the log has shown Copilot interactions, so the card never claims zero"
            $script:cwRows[$Case].'Estimated Annual Savings (EUR)' | Should -Not -BeNullOrEmpty -Because "$Case : non-vacuity, the row carries a figure (a blank cell would cast to 0)"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
        }

        # Since 2026-10-25 (Studio hold) this path is covered on agent AUTHORING, the copilot-family count that is not held: -author-idle takes the place of -agent-idle and -author-active stays; the two agent-interaction cases have their own It below.
        It 'COPILOT_WATCHLIST beside copilot-family evidence that is no Copilot interaction (agent authoring): <Case> -- the same lead and usage-report sentence as beside Copilot interactions and the card never claims zero, but no sentence says a prompt is unverified (no Copilot interaction is named)' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-wl-author-idle'; Evidence = 'The audit log shows 1 agent authoring event observed in the last 90 days.'; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads.' }
            @{ Case = 'c100-wl-author-active'; Evidence = 'The audit log shows 1 agent authoring event observed in the last 90 days.'; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).' }
        ) {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $card.Count | Should -Be 5 -Because "$Case : lead, usage-report sentence, evidence sentence, closing advice, at-risk spend"
            $card[0] | Should -BeLikeExactly $Lead
            $card[1] | Should -BeExactly 'No Copilot activity recorded in the usage report.'
            $card[2] | Should -BeExactly $Evidence
            $card[3] | Should -BeExactly 'Candidate for enablement/training before reclaiming.'
            $card[4] | Should -BeLike 'At-risk spend: *'
            $script:cwTexts[$Case] | Should -Not -BeLike '*zero Copilot activity*' -Because "$Case : the log HAS shown Copilot-related use, so the card never claims zero"
            $script:cwTexts[$Case] | Should -Not -BeLike '*verified prompt*' -Because "$Case : no Copilot interaction is named, so no sentence about a verified prompt"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
        }

        # STUDIO HOLD (owner decision 2026-10-25): the 4 agent interactions of these two cases are Copilot Studio's and never read, so the log shows this holder nothing the card can use and each case renders the card of the
        # same holder on a tenant with no audit key, byte for byte. A holder who works in M365 keeps master's COPILOT_WATCHLIST card (it was this card plus the evidence sentence while the interaction was read); an IDLE holder is
        # master's COPILOT_RECLAIM card -- zero Copilot activity and zero workload activity, the money sentence chipped -- and no longer a watchlist card (it routed to the watchlist while the interaction was read).
        It 'COPILOT_WATCHLIST / COPILOT_RECLAIM beside a HELD agent interaction: <Case> is the card of the same holder the log says nothing about (<Twin>), byte for byte -- <What> -- Studio hold 2026-10-25: unread' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-wl-agent-idle'; Twin = 'c100-rc-idle-unread'; Tag = 'COPILOT_RECLAIM'; Booked = $true; What = 'an idle holder is no longer a watchlist card: it is the reclaim card, which books' }
            @{ Case = 'c100-wl-agent-active'; Twin = 'c100-wl-active-unread'; Tag = 'COPILOT_WATCHLIST'; Booked = $false; What = 'a holder who works in M365 keeps master''s watchlist card, with no evidence sentence' }
        ) {
            Assert-CwWholeBullets $Case
            $script:cwRows[$Case].'All Tags' | Should -BeExactly $Tag -Because "$Case : the held interaction changes no card: $What"
            $script:cwTexts[$Case] | Should -BeExactly $script:cwTexts[$Twin] -Because "$Case : the unread form -- the text of $Twin, byte for byte"
            $script:cwCards[$Case] | Should -BeExactly $script:cwCards[$Twin] -Because "$Case : and its rendered card"
            $script:cwTexts[$Case] | Should -Not -BeLike '*audit log*' -Because "$Case : a held agent interaction is named nowhere on the card"
            @(Get-CwBullets $script:cwCards[$Twin]).Count | Should -BeGreaterThan 2 -Because "$Twin : non-vacuity, the twin rendered its bullets"
            (@(Get-CwBullets $script:cwCards[$Case]) -join "`n") | Should -BeExactly (@(Get-CwBullets $script:cwCards[$Twin]) -join "`n") -Because "$Case : every bullet is the twin's, word for word"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$Twin]) -join '|') -Because "$Case : the chips are the twin's"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be $(if ($Booked) { 1 } else { 0 }) -Because "$Case : the reclaim card chips its money sentence, the watchlist card chips nothing"
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            if ($Booked) { (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Case : non-vacuity, the reclaim card books" }
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly $script:cwRows[$Twin].'Assessment Confidence' -Because "$Case : the confidence is the twin's"
        }

        # Every measured WATCHLIST card carries the owner's usage-report sentence right after the lead (decision 2026-10-24), the twin of a seat the log says nothing about included, so the audit
        # rows add only the log's own sentences after it; the unmeasured rows keep their lead and add the log's sentences before the unmeasured notice.
        It 'COPILOT_WATCHLIST of a holder who works in M365: <Case> is the unaudited twin''s card plus exactly <Extra> bullet(s) right after the usage-report sentence / the lead -- <What>' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-wl-inter-active'; Twin = 'c100-wl-active-unread'; Extra = 2; Measured = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'the evidence sentence and the prompt sentence' }
            @{ Case = 'c100-wl-launch-active'; Twin = 'c100-wl-active-unread'; Extra = 1; Measured = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'the evidence sentence alone (a launch is no Copilot interaction: no prompt sentence)' }
            @{ Case = 'c100-wl-mixed-p'; Twin = 'c100-wl-active-unread'; Extra = 2; Measured = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'ONE evidence sentence over the four signals the Studio hold leaves of the five on the seat, on a partial read, and the prompt sentence' }
            # (c100-wl-agent-active is not here since 2026-10-25: its agent interactions are held, so it adds no bullet to the twin -- it has its own It above, beside c100-wl-agent-idle.)
            @{ Case = 'c100-wl-author-active'; Twin = 'c100-wl-active-unread'; Extra = 1; Measured = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'the evidence sentence (agent authoring alone: no prompt sentence)' }
            @{ Case = 'c100-wl-inter-active-unavail'; Twin = 'c100-wl-inter-active-unavail-unread'; Extra = 2; Measured = $false; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'the unmeasured arm: both sentences before the unmeasured notice, the lead unchanged' }
            @{ Case = 'c100-wl-mixed-p-unavail'; Twin = 'c100-wl-inter-active-unavail-unread'; Extra = 2; Measured = $false; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'the unmeasured arm on a partial read, the lead unchanged' }
            @{ Case = 'c100-wl-note'; Twin = 'c100-wl-note-unread'; Extra = 2; Measured = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).'; What = 'the evidence sentence and the prompt sentence, beside the mailbox note, which stays the one callout' }
        ) {
            # (PowerShell variables are case-insensitive: the row's $Twin is the case's name, so the twin's bullets get another name)
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets.Count | Should -BeGreaterThan 2 -Because "$Twin : non-vacuity, the twin rendered its bullets"
            $card.Count | Should -Be ($twinBullets.Count + $Extra)
            $card.Count | Should -BeLessOrEqual 7 -Because "$Case : inside the 7-bullet budget"
            $card[0] | Should -BeLikeExactly $Lead -Because "$Case : the lead's form"
            $twinBullets[0] | Should -BeLikeExactly $Lead -Because "$Twin : the twin has the same lead -- nothing keys it on what the log holds"
            if ($Measured) {
                $twinBullets[1] | Should -BeExactly $script:cwReportLine -Because "$Twin : the owner's usage-report sentence stands on a seat the log says nothing about"
                $card[1] | Should -BeExactly $script:cwReportLine -Because "$Case : the usage-report sentence follows the lead, as it does on the twin"
                $card[2] | Should -BeLike 'The audit log shows *' -Because "$Case : the evidence sentence follows it"
            }
            else { $card[1] | Should -BeLike 'The audit log shows *' -Because "$Case : the evidence sentence follows the lead" }
            $card[$card.Count - 1] | Should -BeExactly $twinBullets[$twinBullets.Count - 1] -Because "$Case : the card still ends as the twin does (the at-risk spend, last)"
            # the bullets the twin has are still there, in order, around the added ones: the lead included, since the lead is the same
            $added = @($card | Where-Object { $_ -clike 'The audit log shows *' -or $_ -ceq $script:cwNoneLine })
            $added.Count | Should -Be $Extra
            $kept = @($card | Where-Object { $_ -notin $added })
            $kept.Count | Should -Be $twinBullets.Count
            ($kept -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every bullet but the added ones is the twin's, in order"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count
        }

        It 'the mixed-evidence evidence sentence is ONE whole bullet of 33 words or fewer (plan evidence E2b: 33), naming the four signals the Studio hold leaves of the five on the seat' -Skip:(-not $script:cwHasNode) {
            # Studio hold (owner decision 2026-10-25): the seat stamps 4 agent interactions, Copilot Studio's, and that positive is never read. Measured: the sentence is 30 words (it was 33 while the fifth signal was named).
            $card = @(Get-CwBullets $script:cwCards['c100-wl-mixed-p'])
            $evidence = @($card | Where-Object { $_ -clike 'The audit log shows 3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days.' })
            $evidence.Count | Should -Be 1
            (Measure-CwBulletWords $evidence[0]) | Should -BeLessOrEqual 33
            $script:cwTexts['c100-wl-mixed-p'] | Should -Not -BeLike '*4 agent interaction*' -Because 'the 4 Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25), so no sentence names them'
        }

        # THE 40-WORD RULE ON THE WIDEST SEATS. Master's lead with every one of the seven workload counts present was 36 words on the Enterprise seat and 37 on the Business seat. A ONE-sentence lead
        # that carried the usage-report clause as well would be 41 words on the Enterprise seat and 42 on the Business seat (the lead and the owner's 8-word sentence run together), over the rule. The
        # owner's sentence "No Copilot activity recorded in the usage report." is a sentence of its own instead, so the widest lead is 34 words on the Business seat and 33 on the Enterprise seat, three
        # SHORTER than master's, and EVERY bullet of every widest card is within 40 words, in every form the card can take, on EVERY run: with no audit evidence at all, beside Copilot interactions,
        # beside the five signals on the seat on a partial read (four are named since 2026-10-25: the agent interactions are Copilot Studio's and held), beside a launch alone, and on the unmeasured arm with and
        # without audit evidence (its lead is one word shorter, the notice 26 words).
        It 'the widest seats (every one of the seven workload counts present): <Case> -- every bullet is within 40 words and the lead is <LeadWords> words' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'c100-wl-wide-unread'; LeadWords = 34; Lead = 'M365 Copilot (Business) (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide'; LeadWords = 34; Lead = 'M365 Copilot (Business) (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-mixed-p'; LeadWords = 34; Lead = 'M365 Copilot (Business) (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-launch'; LeadWords = 34; Lead = 'M365 Copilot (Business) (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-enterprise-unread'; LeadWords = 33; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-enterprise'; LeadWords = 33; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-enterprise-mixed-p'; LeadWords = 33; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-unavail-unread'; LeadWords = 32; Lead = 'M365 Copilot (Business) (*) assigned, user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-mixed-p-unavail'; LeadWords = 32; Lead = 'M365 Copilot (Business) (*) assigned, user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-enterprise-unavail-unread'; LeadWords = 31; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
            @{ Case = 'c100-wl-wide-enterprise-unavail-mixed-p'; LeadWords = 31; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads (1234 emails, 99 emails read, 40 Teams chats, 12 Teams meetings, 3 Teams meetings organized, 20 SharePoint actions, 30 OneDrive actions).' }
        ) {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $card.Count | Should -BeGreaterThan 2 -Because "$Case : non-vacuity, the card rendered its bullets (the unmeasured card without audit evidence is three: the lead, the notice, the at-risk spend)"
            $card.Count | Should -BeLessOrEqual 7 -Because "$Case : inside the 7-bullet budget"
            $card[0] | Should -BeLikeExactly $Lead -Because "$Case : the lead's form"
            (Measure-CwBulletWords $card[0]) | Should -Be $LeadWords
            foreach ($bullet in $card) { (Measure-CwBulletWords $bullet) | Should -BeLessOrEqual 40 -Because "$Case : a bullet of the widest card: $bullet" }
        }

        It 'the 40-word checks above CAN fail on these seats (non-vacuity): master''s lead was 37 words on the widest Business seat and 36 on the Enterprise seat, the lead is three words shorter now, and the lead and the owner''s sentence run together would be 42 and 41' -Skip:(-not $script:cwHasNode) {
            $businessTwin = @(Get-CwBullets $script:cwCards['c100-wl-wide-unread'])
            $enterpriseTwin = @(Get-CwBullets $script:cwCards['c100-wl-wide-enterprise-unread'])
            $businessTwin.Count | Should -Be 4 -Because 'the lead, the owner''s usage-report sentence, the closing advice and the at-risk spend'
            $enterpriseTwin.Count | Should -Be 4
            $businessTwin[1] | Should -BeExactly $script:cwReportLine
            $enterpriseTwin[1] | Should -BeExactly $script:cwReportLine
            (Measure-CwBulletWords $businessTwin[0]) | Should -Be 34
            (Measure-CwBulletWords $enterpriseTwin[0]) | Should -Be 33
            (Measure-CwBulletWords $script:cwReportLine) | Should -Be 8
            # master's lead is this lead with its first words as master wrote them
            $masterBusiness = $businessTwin[0].Replace('assigned, and the user is active', 'assigned with zero Copilot activity, but user is active')
            $masterEnterprise = $enterpriseTwin[0].Replace('assigned, and the user is active', 'assigned with zero Copilot activity, but user is active')
            $masterBusiness | Should -Not -BeExactly $businessTwin[0] -Because 'non-vacuity: the replacement applies'
            $masterEnterprise | Should -Not -BeExactly $enterpriseTwin[0] -Because 'non-vacuity: the replacement applies'
            (Measure-CwBulletWords $masterBusiness) | Should -Be 37 -Because 'master''s lead on the Business seat with every workload count present'
            (Measure-CwBulletWords $masterEnterprise) | Should -Be 36 -Because 'master''s lead on the Enterprise seat with every workload count present'
            # the rejected one-sentence form: the lead and the owner's sentence in ONE bullet
            $runTogetherBusiness = "$($businessTwin[0]) $($script:cwReportLine)"
            $runTogetherEnterprise = "$($enterpriseTwin[0]) $($script:cwReportLine)"
            (Measure-CwBulletWords $runTogetherBusiness) | Should -Be 42 -Because 'run together the lead is two words over the rule on the widest Business seat'
            (Measure-CwBulletWords $runTogetherEnterprise) | Should -Be 41 -Because 'and one word over it on the widest Enterprise seat: the sentence has to stand alone'
        }
    }



    # ---- Task 4 (090 / 091 / 125 / 095 / 080 / 081 / 265) Contexts go below this line ----

    Context '265 with the audit log (audit-log PR 3, Task 4, decision D1) -- the card a confirmed agent authoring event leaves at Savings 0, in its two forms, through the real chain' {
        # (A Context-body variable is a discovery-time variable: an It body sees only what -ForEach hands it, so every row carries what its body needs.)
        It '<Case>: the authoring form is whole bullets of its own in place of the unread twin''s chip -- <Words>; no euro chip, nothing booked, at Review, within the budget' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'f3d-265-auth'; Twin = 'f3-265-unread'; Words = 'the evidence with the one missing right, then the comparison'; Item = '1 agent authoring event observed in the last 90 days'; Form = 'alone' }
            @{ Case = 'f3d-265-auth-all'; Twin = 'f3-265-obs'; Words = 'the same behind the observed Power Platform note'; Item = '1 agent authoring event observed in the last 90 days'; Form = 'alone' }
            @{ Case = 'f3d-265-auth-p'; Twin = 'f3-265-unread'; Words = 'the partial window'; Item = '1 agent authoring event observed in the collected portions of the last 90 days'; Form = 'alone' }
            @{ Case = 'f3d-265-both'; Twin = 'f3-265-unread'; Words = 'a launch, a flow event and an authoring event in three sentences'; Item = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days'; Form = 'both' }
            @{ Case = 'f3d-265-both-p'; Twin = 'f3-265-unread'; Words = 'the longest realistic evidence (all five counts on the seat, a partial read: the chat counts are no reason and stay out)'; Item = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the collected portions of the last 90 days'; Form = 'both' }
            @{ Case = 'f3d-265-both-chat'; Twin = 'f3-265-unread'; Words = 'all five counts on the seat from a complete read: the launches, the flow events and the authoring event only'; Item = '3 Power Apps launches, 2 flow authoring events and 1 agent authoring event observed in the last 90 days'; Form = 'both' }
            @{ Case = 'f3d-265-auth-chat'; Twin = 'f3-265-unread'; Words = 'authoring beside agent and Copilot chat counts: the authoring event only'; Item = '1 agent authoring event observed in the last 90 days'; Form = 'alone' }
        ) {
            Assert-CwWholeBullets $Case
            $figure = [math]::Round(((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'SPE_F1')) - (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'M365_F1'))) * 12, 2)
            $money = "$($script:cwEur)$($figure.ToString('N2', [cultureinfo]::InvariantCulture))"
            # (the dashboard turns " -- " into ", " in cleanBody)
            $comparison = if ($Form -eq 'alone') { "The downgrade would otherwise save about $money/yr, shown for comparison only and not booked here while the account's agent authoring stands." }
            else { "The downgrade would otherwise save about $money/yr, shown for comparison only and not booked here while the account's Power Platform and agent authoring activity stands." }
            $expectedBullets = if ($Form -eq 'alone') { @("The audit log shows $Item, and F1 includes no Copilot Studio for Teams.", $comparison) }
            else { @("The audit log shows $Item.", 'F1 includes no Power Apps or Power Automate for Microsoft 365 and no Copilot Studio for Teams.', $comparison) }
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$Twin : non-vacuity, the twin rendered a bullet list"
            foreach ($expected in $expectedBullets) { @($bullets | Where-Object { $_ -ceq $expected }).Count | Should -Be 1 -Because "$Case : whole bullet: $expected" }
            $bullets.Count | Should -Be ($twinBullets.Count + $expectedBullets.Count) -Because "$Case : the twin's money sentence (its chip) is replaced by the authoring sentences"
            $twinChips = @(Get-CwChips $script:cwCards[$Twin])
            $twinChips.Count | Should -Be 1 -Because "$Twin : non-vacuity, the unread twin has the chip"
            # the card is the twin's bullets bar its chip: every other bullet is the twin's, word for word (the observed twin carries the observed absence bullet, so the oracle follows its seat)
            (@($bullets | Where-Object { $expectedBullets -cnotcontains $_ }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : a zeroed card has no euro badge (the booking voice would chip one)"
            $script:cwTexts[$Case] | Should -Not -BeLike '*Potential annual savings:*'
            $script:cwTexts[$Case] | Should -Not -BeLike '*agent interaction*' -Because "$Case : chat never blocks F1 (owner 2026-10-23), so the closing never names it"
            $script:cwTexts[$Case] | Should -Not -BeLike '*Copilot interaction*' -Because "$Case : chat never blocks F1 (owner 2026-10-23), so the closing never names it"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count -Because "$Case : no callout is added or lost"
            foreach ($expected in $expectedBullets) { @($expected -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : at most 40 words: $expected" }
            Assert-CwBulletBudget -Case $Case -Limit 7
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
            (ConvertTo-StableDecimal $script:cwRows[$Twin].'Estimated Annual Savings (EUR)') | Should -BeGreaterThan 0 -Because "$Twin : non-vacuity, the twin books"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly 'Review'
        }

        It 'SharePoint activity beside a confirmed authoring event keeps its evidence bullet and swaps the closing "reduce spend" bullet for the two authoring bullets; the seat that also holds agent and Copilot chat counts is whole bullets within the budget; the unconfirmed twin renders the unread card exactly' -Skip:(-not $script:cwHasNode) {
            Assert-CwWholeBullets 'f3d-265-auth-sp'
            Assert-CwWholeBullets 'f3d-265-auth-chat'
            $spBullets = @(Get-CwBullets $script:cwCards['f3d-265-auth-sp'])
            $spTwin = @(Get-CwBullets $script:cwCards['f3-265-sp'])
            $spEvidence = 'SharePoint activity in the period (7 actions) suggests the user is working with content, F1''s view-only web apps cannot edit files, so review what that activity is before treating this as a savings candidate.'
            @($spBullets | Where-Object { $_ -ceq $spEvidence }).Count | Should -Be 1
            @($spTwin | Where-Object { $_ -like 'A confirmed downgrade would reduce spend by*' }).Count | Should -Be 1 -Because 'non-vacuity: master''s card closes in the SharePoint voice'
            @($spBullets | Where-Object { $_ -like 'A confirmed downgrade would reduce spend by*' }).Count | Should -Be 0
            @($spBullets | Where-Object { $_ -like 'The audit log shows 1 agent authoring event*' }).Count | Should -Be 1
            @($spBullets | Where-Object { $_ -like 'The downgrade would otherwise save about*' }).Count | Should -Be 1
            $spBullets.Count | Should -Be ($spTwin.Count + 1) -Because 'the reduce-spend bullet is replaced by two'
            Assert-CwBulletBudget -Case 'f3d-265-auth-sp' -Limit 7
            @(Get-CwChips $script:cwCards['f3d-265-auth-sp']).Count | Should -Be 0

            $chatBullets = @(Get-CwBullets $script:cwCards['f3d-265-auth-chat'])
            @($chatBullets | Where-Object { $_ -ceq 'The audit log shows 1 agent authoring event observed in the last 90 days, and F1 includes no Copilot Studio for Teams.' }).Count | Should -Be 1 -Because 'the authoring event is named ALONE (the chat counts on the seat are no reason), and the sentence stays one bullet'
            @($chatBullets | Where-Object { $_ -like '*agent interaction*' -or $_ -like '*Copilot interaction*' }).Count | Should -Be 0 -Because 'chat never blocks F1 (owner 2026-10-23): no bullet names it'
            Assert-CwBulletBudget -Case 'f3d-265-auth-chat' -Limit 7
            (ConvertTo-StableDecimal $script:cwRows['f3d-265-auth-chat'].'Estimated Annual Savings (EUR)') | Should -Be 0

            $script:cwTexts['f3d-265-auth-unc'] | Should -BeExactly $script:cwTexts['f3-265-unread']
            $script:cwCards['f3d-265-auth-unc'] | Should -BeExactly $script:cwCards['f3-265-unread']
            (ConvertTo-StableDecimal $script:cwRows['f3d-265-auth-unc'].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows['f3-265-unread'].'Estimated Annual Savings (EUR)'))
        }
    }

    Context '095 with the audit log (audit-log PR 3, Task 4) -- the audit sentence is one whole bullet of its own right after the activity bullet, and the card''s chip, callouts and figure are the unread twin''s' {
        It '<Key>, <Variant>: the sentence is ONE whole bullet of at most 40 words right after the activity bullet; the card has the unread twin''s bullets (plus that one), chip, callouts, figure and confidence' -Skip:(-not $script:cwHasNode) -ForEach @(
            foreach ($seatRow in @(
                    @{ Key = 'tp'; Activity = 'User is active elsewhere: 120 emails.' }
                    @{ Key = 'visio'; Activity = 'User is active elsewhere: 120 emails, 45 Teams actions.' }
                    @{ Key = 'pbi'; Activity = 'User is active elsewhere: 120 emails, 45 Teams actions.' })) {
                # Both variants stamp FIVE counts; the 4 agent interactions are Copilot Studio's and held (owner decision 2026-10-25), so the sentence names four.
                @{ Key = $seatRow.Key; Activity = $seatRow.Activity; Variant = 'five counts, four named'; Case = "a1-$($seatRow.Key)-five"; Item = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the last 90 days' }
                @{ Key = $seatRow.Key; Activity = $seatRow.Activity; Variant = 'five counts from a partial read, four named'; Case = "a1-$($seatRow.Key)-five-p"; Item = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event and 12 Copilot interactions observed in the collected portions of the last 90 days' }
            }
        ) {
            Assert-CwWholeBullets $Case
            $twinName = "a1-$Key-unread"
            $sentence = "The audit log shows $Item."
            $bullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$twinName])
            $twinBullets.Count | Should -BeGreaterThan 1 -Because "$twinName : non-vacuity, the twin rendered a bullet list"
            @($twinBullets | Where-Object { $_ -ceq $Activity }).Count | Should -Be 1 -Because "$twinName : non-vacuity, the twin carries the activity bullet"
            @($bullets | Where-Object { $_ -ceq $sentence }).Count | Should -Be 1 -Because "$Case : the audit sentence is one whole bullet of its own"
            $script:cwTexts[$Case] | Should -Not -BeLike '*agent interaction*' -Because "$Case : no sentence names a Copilot Studio agent interaction -- the seat that stamps 4 of them holds them (Studio hold 2026-10-25)"
            @($sentence -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$Case : at most 40 words (E2b measured the longest at 33; 30 since the Studio hold named four of the five counts)"
            [array]::IndexOf($bullets, $sentence) | Should -Be ([array]::IndexOf($bullets, $Activity) + 1) -Because "$Case : the audit bullet follows the activity bullet"
            $bullets.Count | Should -Be ($twinBullets.Count + 1) -Because "$Case : the audit sentence is the one bullet the evidence adds"
            (@($bullets | Where-Object { $_ -cne $sentence }) -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's"
            (@(Get-CwChips $script:cwCards[$Case]) -join '|') | Should -BeExactly (@(Get-CwChips $script:cwCards[$twinName]) -join '|') -Because "$Case : the chip is the twin's, and no figure is lifted out of the new sentence"
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$twinName]).Count -Because "$Case : no callout is added or lost"
            Assert-CwBulletBudget -Case $Case -Limit 7
            (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be ((ConvertTo-StableDecimal $script:cwRows[$twinName].'Estimated Annual Savings (EUR)')) -Because "$Case : the figure is the twin's"
            $script:cwRows[$Case].'Assessment Confidence' | Should -BeExactly $script:cwRows[$twinName].'Assessment Confidence'
        }

        It '<Key>: the Power Platform seat''s card still ends in its money sentence (the chip), and the unconfirmed twin renders the unread card exactly' -Skip:(-not $script:cwHasNode) -ForEach @(@{ Key = 'tp' }, @{ Key = 'visio' }, @{ Key = 'pbi' }) {
            $script:cwTexts["a1-$Key-unc"] | Should -BeExactly $script:cwTexts["a1-$Key-unread"]
            $script:cwCards["a1-$Key-unc"] | Should -BeExactly $script:cwCards["a1-$Key-unread"]
            $script:cwTexts["a1-$Key-unread"] | Should -Not -BeLike '*audit log*' -Because "a1-$Key-unread : master's card names no audit log"
            if ($Key -ne 'visio') {
                @(Get-CwChips $script:cwCards["a1-$Key-five"]).Count | Should -Be 1 -Because 'the audit sentence goes BEFORE the money sentence, which the dashboard lifts into the chip only from the end of the body'
                $script:cwTexts["a1-$Key-five"] | Should -Match ' Annual cost: \S+\.$'
            }
        }
    }
}

Describe 'The sixth audit-log leg in MIXED evidence (Copilot identity fix, Task 3, review finding C4) -- scenario 100''s watchlist card with the evidence and the caveat, and the phrase of the six counts on the seat (five named since 2026-10-25: the Copilot Studio agent interactions are held) inside 130''s and 135''s evidence text: every row records the longest bullet it renders and asserts the measured number' {
    BeforeAll {
        # The words of one rendered bullet (the way Assert-CwWholeBullets counts them) and the longest bullet of a rendered card. Names of their own: a helper parked in a sibling Context is invisible
        # when a filter runs this one alone.
        function script:Measure-CwLegWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
        function script:Get-CwLongestBullet {
            param([string]$Case)
            $all = @(Get-CwBullets $script:cwCards[$Case])
            return ($all | Sort-Object -Property @{ Expression = { Measure-CwLegWords $_ }; Descending = $true } | Select-Object -First 1)
        }
        $script:cwAgentEvidence = 'The audit log shows 6 interactions with Microsoft first-party agents observed in the last 90 days.'
        $script:cwAgentCaveat = 'The interactions with Microsoft first-party agents show activity, but do not establish use of the paid Microsoft 365 Copilot license.'
        # The phrase of the six counts on the seat (3 launches, 2 flow events, 4 agent interactions, 1 agent authoring event, 12 Copilot interactions, 6 first-party agent interactions) since the Studio hold
        # (owner decision 2026-10-25): the 4 agent interactions are Copilot Studio's and never read, so five counts are named.
        $script:cwSixItem = '3 Power Apps launches, 2 flow authoring events, 1 agent authoring event, 12 Copilot interactions and 6 interactions with Microsoft first-party agents'
        $script:cwContradicts = 'That activity contradicts the Exchange-only premise, so no savings are booked here, review what the account actually needs before considering an Exchange-only plan.'
        # Defined here as well as in the Copilot Context of the big Describe: this Describe stands alone, and a filter that runs it alone must not depend on a sibling's BeforeAll.
        $script:cwNoneLine = 'None of the Copilot interactions is a verified prompt.'
    }

    It '<Case>: the agent count ALONE on scenario 100''s watchlist card -- <Bullets> whole bullets in the order the card is written (the evidence bullet is 16 words, the caveat 20), no chip, nothing booked; the longest bullet is <Longest> words (<Which>), inside the 40-word bar' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'c4-100-agent-idle'; Twin = ''; Bullets = 6; Report = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads.'; Tail = 'Candidate for enablement/training before reclaiming.'; Longest = 20; Which = 'the caveat' }
        @{ Case = 'c4-100-agent-idle-unavail'; Twin = ''; Bullets = 5; Report = $false; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads.'; Tail = 'Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable), verify actual usage before treating this as a training candidate.'; Longest = 26; Which = 'the unavailable-report notice' }
        @{ Case = 'c4-100-agent-active'; Twin = 'c100-wl-active-unread'; Bullets = 6; Report = $true; Lead = 'M365 Copilot (*) assigned, and the user is active in M365 workloads (45 emails, 12 Teams chats).'; Tail = 'Candidate for enablement/training before reclaiming.'; Longest = 20; Which = 'the caveat' }
        @{ Case = 'c4-100-agent-active-unavail'; Twin = 'c100-wl-inter-active-unavail-unread'; Bullets = 5; Report = $false; Lead = 'M365 Copilot (*) assigned, user is active in M365 workloads (45 emails, 12 Teams chats).'; Tail = 'Copilot usage could not be measured from the usage report (the Copilot usage report was unavailable), verify actual usage before treating this as a training candidate.'; Longest = 26; Which = 'the unavailable-report notice' }
    ) {
        Assert-CwWholeBullets $Case
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $expected = @($Lead)
        if ($Report) { $expected += 'No Copilot activity recorded in the usage report.' }
        $expected += @($script:cwAgentEvidence, $script:cwAgentCaveat, $Tail, 'At-risk spend: *')
        $card.Count | Should -Be $Bullets
        $expected.Count | Should -Be $Bullets -Because 'non-vacuity: the expectation lists the bullets the row names'
        for ($i = 0; $i -lt $expected.Count; $i++) { $card[$i] | Should -BeLikeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $Bullets" }
        (Measure-CwLegWords $script:cwAgentEvidence) | Should -Be 16
        (Measure-CwLegWords $script:cwAgentCaveat) | Should -Be 20
        (Measure-CwLegWords (Get-CwLongestBullet $Case)) | Should -Be $Longest -Because "$Case : the longest bullet is $Which"
        $script:cwTexts[$Case] | Should -Not -BeLike '*verified prompt*' -Because 'no Copilot interaction is named, so no sentence about a verified prompt'
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : no figure is lifted out of either new sentence"
        @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0
        (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "$Case : the watchlist card books nothing"
        Assert-CwBulletBudget -Case $Case -Limit 7
        if ($Twin) {
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $card.Count | Should -Be ($twinBullets.Count + 2) -Because "$Case : the evidence bullet and the caveat are the two bullets the unaudited twin lacks"
            $kept = @($card | Where-Object { $_ -cne $script:cwAgentEvidence -and $_ -cne $script:cwAgentCaveat })
            ($kept -join "`n") | Should -BeExactly ($twinBullets -join "`n") -Because "$Case : every other bullet is the twin's, word for word"
        }
    }

    # Studio hold (owner decision 2026-10-25): these seats stamp SIX counts and the sentence names FIVE -- the 4 agent interactions are Copilot Studio's and never read. Measured on the real chain, the evidence bullet is 32 words on a complete
    # read and 36 on a partial one (35 and 39 while all six were named), so on the complete read the widest bullet of the card is the 34-word lead, not the evidence.
    It '<Case>: all six counts on the seat, five of them named (the Copilot Studio agent interactions are held, 2026-10-25), beside the widest lead -- the ONE evidence bullet is <EvidenceWords> words (the four-count bullet of c100-wl-wide-mixed-p is 30: the first-party count adds 6 to the partial form), then the verified-prompt bullet and the caveat; <Bullets> bullets (the budget is 7), every one inside the 40-word bar, the longest <Longest> words' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'c4-100-six-c'; Window = 'observed in the last 90 days'; EvidenceWords = 32; Bullets = 7; LeadWords = 34; Longest = 34; Report = $true }
        @{ Case = 'c4-100-six-p'; Window = 'observed in the collected portions of the last 90 days'; EvidenceWords = 36; Bullets = 7; LeadWords = 34; Longest = 36; Report = $true }
        @{ Case = 'c4-100-six-p-unavail'; Window = 'observed in the collected portions of the last 90 days'; EvidenceWords = 36; Bullets = 6; LeadWords = 32; Longest = 36; Report = $false }
    ) {
        Assert-CwWholeBullets $Case
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $evidence = "The audit log shows $($script:cwSixItem) $Window."
        $card.Count | Should -Be $Bullets
        Assert-CwBulletBudget -Case $Case -Limit 7
        $script:cwTexts[$Case] | Should -Not -BeLike '*4 agent interaction*' -Because "$Case : the 4 Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25), so the sentence does not name them"
        @($card | Where-Object { $_ -ceq $evidence }).Count | Should -Be 1 -Because "$Case : the five named counts are ONE evidence bullet, exactly as the shared phrase words them"
        (Measure-CwLegWords $evidence) | Should -Be $EvidenceWords
        (Measure-CwLegWords $card[0]) | Should -Be $LeadWords -Because 'the lead is the widest one the card can carry'
        $at = [array]::IndexOf($card, $evidence)
        $card[$at + 1] | Should -BeExactly $script:cwNoneLine -Because 'a Copilot interaction is among the legs, so the verified-prompt bullet follows the evidence'
        $card[$at + 2] | Should -BeExactly $script:cwAgentCaveat -Because 'and the caveat follows it'
        if ($Report) { $card[1] | Should -BeExactly 'No Copilot activity recorded in the usage report.' -Because 'the owner''s usage-report sentence follows the lead on the measured arm' }
        else { $script:cwTexts[$Case] | Should -Not -BeLike '*No Copilot activity recorded*' -Because 'the report was not available, so it recorded nothing to quote' }
        (Measure-CwLegWords (Get-CwLongestBullet $Case)) | Should -Be $Longest
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
        (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0
    }

    # Studio hold (owner decision 2026-10-25): the six-count seat names FIVE (the 4 agent interactions are never read) and the five-count seat of the reference names FOUR, so the first-party count still adds exactly 6 words.
    # Measured on the real chain, every number is 3 below what it was while the agent interactions were named; two verdicts moved with them: 130's complete read is exactly AT the bar now (40 words, accepted) and 135's
    # low-mail partial read is inside it (39); the five-count reference of 130's partial read (38) and of 135's dormant complete read (38) are no longer over it.
    It '<Case>: <Card> -- the evidence bullet of the six counts on the seat (five named: the Copilot Studio agent interactions are held, 2026-10-25) is <Words> words (<Verdict>); the four-name form of <Five> (five counts on the seat) is <FiveWords> (<FiveVerdict>), so the first-party count adds exactly 6; the sentence adds no bullet to its twin and moves no other bullet; the 40-word check <Check> this card' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'c4-lsa-web-6c'; Card = '130 beside Office on the web, a complete read'; Twin = 'al-lsa-web'; Five = 'al-lsa-web-5c'; Frame = 'This account also shows activity beyond email (Office on the web (Word), {0}).'; Window = 'observed in the last 90 days'; Prefix = 'This account also shows activity beyond email*'; Words = 40; FiveWords = 34; Verdict = 'inside the bar: exactly at it'; FiveVerdict = 'inside it'; Check = 'accepts' }
        @{ Case = 'c4-lsa-web-6p'; Card = '130 beside Office on the web, a partial read'; Twin = 'al-lsa-web'; Five = 'al-lsa-web-5p'; Frame = 'This account also shows activity beyond email (Office on the web (Word), {0}).'; Window = 'observed in the collected portions of the last 90 days'; Prefix = 'This account also shows activity beyond email*'; Words = 44; FiveWords = 38; Verdict = 'OVER the bar: newly'; FiveVerdict = 'inside it'; Check = 'refuses' }
        @{ Case = 'c4-fwd-low-6c'; Card = '135 low-mail arm, a complete read'; Twin = 'al-fwd-low-web'; Five = 'al-fwd-low-5c'; Frame = 'This account also shows active non-email workloads ({0}).'; Window = 'observed in the last 90 days'; Prefix = 'This account also shows active non-email workloads*'; Words = 35; FiveWords = 29; Verdict = 'inside the bar'; FiveVerdict = 'inside it'; Check = 'accepts' }
        @{ Case = 'c4-fwd-low-6p'; Card = '135 low-mail arm, a partial read'; Twin = 'al-fwd-low-web'; Five = 'al-fwd-low-5p'; Frame = 'This account also shows active non-email workloads ({0}).'; Window = 'observed in the collected portions of the last 90 days'; Prefix = 'This account also shows active non-email workloads*'; Words = 39; FiveWords = 33; Verdict = 'inside the bar'; FiveVerdict = 'inside it'; Check = 'accepts' }
        @{ Case = 'c4-fwd-dormant-6c'; Card = '135 dormant arm, a complete read'; Twin = 'al-fwd-dormant-web'; Five = 'c4-fwd-dormant-5c'; Frame = 'This account also shows app use beyond email ({0}), which an interactive sign-in record does not capture.'; Window = 'observed in the last 90 days'; Prefix = 'This account also shows app use beyond email*'; Words = 44; FiveWords = 38; Verdict = 'OVER the bar: newly'; FiveVerdict = 'inside it'; Check = 'refuses' }
        @{ Case = 'c4-fwd-dormant-6p'; Card = '135 dormant arm, a partial read'; Twin = 'al-fwd-dormant-web'; Five = 'c4-fwd-dormant-5p'; Frame = 'This account also shows app use beyond email ({0}), which an interactive sign-in record does not capture.'; Window = 'observed in the collected portions of the last 90 days'; Prefix = 'This account also shows app use beyond email*'; Words = 48; FiveWords = 42; Verdict = 'OVER the bar'; FiveVerdict = 'already over: no earlier row renders it'; Check = 'refuses' }
    ) {
        # (The evidence bullet is a pronoun-led sentence ("This account ...") and, on 130, so is "That activity contradicts ...": both are the cards' own, as in the five-count rows above.)
        $evidence = $Frame -f "$($script:cwSixItem) $Window"
        $bullets = @(Get-CwBullets $script:cwCards[$Case])
        $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
        @($bullets | Where-Object { $_ -ceq $evidence }).Count | Should -Be 1 -Because "$Case : the five named counts are one item inside one whole bullet"
        $script:cwTexts[$Case] | Should -Not -BeLike '*4 agent interaction*' -Because "$Case : the 4 Copilot Studio agent interactions on the seat are held (Studio hold 2026-10-25), so the sentence does not name them"
        $script:cwTexts[$Five] | Should -Not -BeLike '*4 agent interaction*' -Because "$Five : and neither does the reference, whose seat stamps them too"
        (Measure-CwLegWords $evidence) | Should -Be $Words -Because "$Case : the measured length of the evidence bullet"
        (Measure-CwLegWords (Get-CwLongestBullet $Case)) | Should -Be $Words -Because "$Case : the evidence bullet is the longest bullet of the card"
        (Measure-CwLegWords (Get-CwLongestBullet $Five)) | Should -Be $FiveWords -Because "$Five : the four-name reference, measured on the same chain"
        ($Words - $FiveWords) | Should -Be 6 -Because 'the first-party count is "6 interactions with Microsoft first-party agents": six words'
        $bullets.Count | Should -Be $twinBullets.Count -Because "$Case : the first-party count adds no bullet to the twin with Office on the web alone"
        $others = @($bullets | Where-Object { $_ -notlike $Prefix })
        $twinOthers = @($twinBullets | Where-Object { $_ -notlike $Prefix })
        $others | Should -Be $twinOthers -Because "$Case : every other bullet is the twin's, word for word"
        foreach ($b in $bullets) {
            $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : a bullet opens on a capital: $b"
            $b | Should -Match '[.!?]$' -Because "$Case : a bullet is a whole sentence: $b"
            if ($b -cne $evidence) { (Measure-CwLegWords $b) | Should -BeLessOrEqual 40 -Because "$Case : every bullet but the evidence bullet is inside the 40-word bar: $b" }
        }
        ($Words -gt 40) | Should -Be ($Verdict -like 'OVER*') -Because "$Case : the verdict follows the measurement"
        ($FiveWords -gt 40) | Should -Be ($FiveVerdict -like 'already over*') -Because "$Five : the verdict of the four-name reference follows the measurement"
        $wholeBullets = { Assert-CwWholeBullets $Case -KnownPronounLed @($evidence, $script:cwContradicts) }
        if ($Check -eq 'refuses') { $wholeBullets | Should -Throw -ExpectedMessage '*rendered bullet over 40 words*' -Because "$Case : the 40-word rule bites on this bullet, so the limit is disclosed here and not hidden" }
        else { $wholeBullets | Should -Not -Throw }
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : the comparison figure is prose and never a chip"
        (ConvertTo-StableDecimal $script:cwRows[$Case].'Estimated Annual Savings (EUR)') | Should -Be 0 -Because "$Case : a person at work books nothing"
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------------------------
# Lane A (2026-11-02): three assessment texts say only what the audit measured. WORDING ONLY -- no euro figure, tag, tier, confidence, priority or stamp moves.
#   * 225 (Intune shelfware, zero enrolled devices): the audit reads Intune ENROLLED devices (Graph managedDevices); Intune app protection without enrollment (MAM)
#     is never collected, so "0 enrolled devices" proves that no device management (MDM) is in use and says nothing about app protection. The standalone arm and
#     both EMS arms say so in ONE sentence, a bullet of its own right after the lead; the per-device arm (control) keeps its text.
#   * 255 (Microsoft 365 E3 to Office 365 E1): Get-IntuneDependencyFinding's zero-device sentence carries the same clause. It stays ONE sentence ON PURPOSE: 255
#     appends it to a card that already renders 7, 8 or 9 bullets, so a second sentence would be an eighth, ninth or tenth. The positive-device and failed-inventory
#     sentences (controls) are untouched.
#   * 200 (Entra ID P2 to P1): "(no PIM)" claimed more than was checked. The card checks admin roles, directory-role PIM eligibility and risk-based Conditional
#     Access; PIM for Groups, activation approvers, access reviews and access packages are never read. The normal arm now says "(no directory-role PIM eligibility)",
#     the fetch-failed arm says "has no directory-role PIM eligibility" (the old words also rendered the verbless "This account no PIM eligibility ..."), and the
#     failed-check list -- which starts a sentence -- starts with a capital: the dashboards split a body on a stop followed by a capital, and a lowercase start
#     ("admin role assignments could not be verified") was glued onto the previous bullet (a defect of master's, measured on this chain).
# Each case is the REAL Evaluate output through Build-UserRow, rendered through the heatmap's EMITTED JavaScript in node (the cases are built in the file-level BeforeAll,
# all named la-*). Prices are never pasted: 200's are built the way the scenario builds them, 255's are compared with the 3-device twin of the same seat.
# THE ONE DISCLOSED LIMIT: the EMS E5 suite sentence ("Enterprise Mobility + Security E5 is a suite, Intune is only one of its workloads, it also bundles ...") is 44 words
# on master and untouched by this lane. It is asserted to be EXACTLY that bullet and EXACTLY 44 words (the pattern of the sixth-audit-log-leg Describe above); every
# other bullet of every card is held to 40.
# Needs node, like the other rendered-chain tests; without it the cases are skipped.
# ---------------------------------------------------------------------------------------------------------------------------------------------------------
$la225Mam = 'No Intune device management (MDM) was found, and Intune app protection without enrollment (MAM) was not assessed.'
$la225LeadStd = 'User holds a standalone Intune license but has 0 enrolled devices.'
$la225LeadE3 = 'User holds Enterprise Mobility + Security E3 but has 0 enrolled devices.'
$la225LeadE5 = 'User holds Enterprise Mobility + Security E5 but has 0 enrolled devices.'
$la225SuiteE3 = 'Enterprise Mobility + Security E3 is a suite, Intune is only one of its workloads, it also bundles Entra ID P1 (Conditional Access) and Azure Information Protection P1.'
$la225SuiteE5 = 'Enterprise Mobility + Security E5 is a suite, Intune is only one of its workloads, it also bundles Entra ID P1 and P2 (Conditional Access, Privileged Identity Management, Identity Protection), Azure Information Protection P1, Microsoft Defender for Identity, and Microsoft Defender for Cloud Apps.'
$la225Strip = 'Reclaiming the unused device-management value by removing the suite would strip that identity and information-protection coverage too, so review whether those workloads are relied on first.'
$la225StripPartial = 'Reclaiming the unused device-management value by removing the suite would strip the parts of that coverage not supplied by other held licenses, so review whether those workloads are relied on first.'
$la225StripFrom = 'Reclaiming the unused device-management value by removing the suite would strip that identity and information-protection coverage from this suite, so review whether those workloads are relied on first.'
$la225Reclaim = 'If none of them are needed either, the suite may be a candidate for reclaim once app protection use is reviewed.'
$la225Beyond = 'The other bundled workloads named above, beyond the two checked here, were not individually checked for independent coverage and may still be affected.'
$la225SurviveNote = 'Note: not all of that coverage would be lost, Entra ID P1 and P2 (supplied by: Microsoft Entra ID P2) would survive removal of the suite, as other held licenses supply that workload independently, the other bundled workloads named above, beyond the two checked here, were not individually checked for independent coverage and may still be affected.'
$la225AipNote = 'Note: Azure Information Protection P1 is also supplied by another license on this account, but that license is itself flagged as redundant elsewhere in this report, acting on both findings would leave that workload uncovered, so treat them as one decision rather than two.'
# The five 225 cards whose text this lane changes, with the bullets the card must render (the master bullets with the lead cut at the stop and the sentence inserted as bullet 2).
$la225Rows = @(
    @{ Case = 'la-225-std';             Confidence = 'Medium'; Mam = $la225Mam; OverBar = '';             Callouts = @();                                    Bullets = @($la225LeadStd, $la225Mam, 'Removing the standalone license or enrolling devices may be worth considering once app protection use is reviewed.') }
    @{ Case = 'la-225-ems3';            Confidence = 'Review'; Mam = $la225Mam; OverBar = '';             Callouts = @();                                    Bullets = @($la225LeadE3, $la225Mam, $la225SuiteE3, $la225Strip, $la225Reclaim) }
    @{ Case = 'la-225-ems5';            Confidence = 'Review'; Mam = $la225Mam; OverBar = $la225SuiteE5;  Callouts = @();                                    Bullets = @($la225LeadE5, $la225Mam, $la225SuiteE5, $la225Strip, $la225Reclaim) }
    @{ Case = 'la-225-ems5-mixed';      Confidence = 'Review'; Mam = $la225Mam; OverBar = $la225SuiteE5;  Callouts = @($la225SurviveNote, $la225AipNote); Bullets = @($la225LeadE5, $la225Mam, $la225SuiteE5, $la225StripPartial, $la225Reclaim) }
    @{ Case = 'la-225-ems5-claimedout'; Confidence = 'Review'; Mam = $la225Mam; OverBar = $la225SuiteE5;  Callouts = @($la225AipNote);                     Bullets = @($la225LeadE5, $la225Mam, $la225SuiteE5, $la225StripFrom, $la225Reclaim, $la225Beyond) }
)
# The control: the per-device arm keeps its master text, so it renders its master bullets and never mentions app protection.
$la225PerDevice = @(
    @{ Case = 'la-225-perdevice'; Confidence = 'Medium'; Bullets = @('User holds a per-device Intune license but has 0 enrolled devices.', 'The device account or shared/kiosk terminal may have been retired, review whether the license can be released.') }
)
$la225AllRows = @($la225Rows) + @($la225PerDevice)

# 200: the bullets are templates ({E} the euro sign, {P2} / {P1} the monthly prices as the scenario formats them); the failed-check sentence closes with the shared tail.
$la200Lead = 'Has standalone Entra ID P2 ({E}{P2}/mo).'
$la200Tail = 'If clear, Entra ID P1 ({E}{P1}/mo) may be worth considering.'
$la200Verify = ' could not be verified this run (Graph fetch failed), confirm before downgrading.'
$la200Rows = @(
    @{ Case = 'la-200-normal'; Confidence = 'Medium'; PronounLed = 0; Bullets = @('Has standalone Entra ID P2 ({E}{P2}/mo) but is not an admin (no directory-role PIM eligibility) and not in scope for Risk-Based CA.', 'A downgrade to Entra ID P1 ({E}{P1}/mo) may be worth considering.') }
    @{ Case = 'la-200-ff-P';   Confidence = 'Review'; PronounLed = 1; Bullets = @($la200Lead, 'This account is not an admin and is not in scope for Risk-Based CA.', ('PIM role eligibility' + $la200Verify), $la200Tail) }
    @{ Case = 'la-200-ff-A';   Confidence = 'Review'; PronounLed = 1; Bullets = @($la200Lead, 'This account has no directory-role PIM eligibility and is not in scope for Risk-Based CA.', ('Admin role assignments' + $la200Verify), $la200Tail) }
    @{ Case = 'la-200-ff-C';   Confidence = 'Review'; PronounLed = 1; Bullets = @($la200Lead, 'This account has no directory-role PIM eligibility and is not an admin.', ('Risk-Based Conditional Access scope' + $la200Verify), $la200Tail) }
    @{ Case = 'la-200-ff-PA';  Confidence = 'Review'; PronounLed = 1; Bullets = @($la200Lead, 'This account is not in scope for Risk-Based CA.', ('PIM role eligibility and admin role assignments' + $la200Verify), $la200Tail) }
    @{ Case = 'la-200-ff-PC';  Confidence = 'Review'; PronounLed = 1; Bullets = @($la200Lead, 'This account is not an admin.', ('PIM role eligibility and Risk-Based Conditional Access scope' + $la200Verify), $la200Tail) }
    @{ Case = 'la-200-ff-AC';  Confidence = 'Review'; PronounLed = 1; Bullets = @($la200Lead, 'This account has no directory-role PIM eligibility.', ('Admin role assignments and Risk-Based Conditional Access scope' + $la200Verify), $la200Tail) }
    @{ Case = 'la-200-ff-PAC'; Confidence = 'Review'; PronounLed = 0; Bullets = @($la200Lead, ('PIM role eligibility and admin role assignments and Risk-Based Conditional Access scope' + $la200Verify), $la200Tail) }
)

# 255: the zero-device card against its 3-device twin on three shapes; the bullet counts are the ones master renders (plain 7, scoped 8, Conditional Access unread 9).
$la255New = 'No Intune-enrolled devices were found for this account, so no device-management (MDM) dependency was detected, but Intune app protection without enrollment (MAM) was not assessed.'
$la255Positive = 'Office 365 E1 includes no Intune: 3 Intune-enrolled devices were found for this account, so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade.'
$la255Failed = 'The Intune device inventory could not be collected this run, so device-management dependency could not be checked, review whether this account manages devices through Intune before downgrading.'
$la255Callout = 'Note: Microsoft 365 E3 also includes Entra ID P1, Intune, MDO P1, and AIP P1, none of which are in Office 365 E1.'
$la255Rows = @(
    @{ Name = 'plain';  Case = 'la-255-nodev';        Twin = 'la-255-dev';        Count = 7; New = $la255New; Positive = $la255Positive; Callout = $la255Callout; PronounStart = '' }
    @{ Name = 'scoped'; Case = 'la-255-nodev-scoped'; Twin = 'la-255-dev-scoped'; Count = 8; New = $la255New; Positive = $la255Positive; Callout = $la255Callout; PronounStart = 'This user appears to depend on Conditional Access' }
    @{ Name = 'caunk';  Case = 'la-255-nodev-caunk';  Twin = 'la-255-dev-caunk';  Count = 9; New = $la255New; Positive = $la255Positive; Callout = $la255Callout; PronounStart = '' }
)

Describe 'Lane A (2026-11-02) -- three assessment texts say only what the audit measured (225, 255, 200)' {
    BeforeAll {
        # Names of their own: a helper parked in a sibling block is invisible when a filter runs this Describe alone.
        function script:Measure-LaWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
        # Every bullet of one rendered card is a whole sentence: a capital start, a stop at the end, 40 words at most. -OverBar names the ONE bullet the card already rendered over the
        # bar before this lane (the EMS E5 suite sentence): it must be on the card exactly once and exactly -OverBarWords long, and every other bullet is held to 40. A pronoun-led bullet
        # (a sentence cut loose from the one that names its subject) is allowed only where the card already had it: -PronounLed is how many, -PronounStart how they begin.
        function script:Assert-LaWholeBullets {
            param([string]$Case, [string]$OverBar = '', [int]$OverBarWords = 0, [int]$PronounLed = 0, [string]$PronounStart = '')
            $all = @(Get-CwBullets $script:cwCards[$Case])
            $all.Count | Should -BeGreaterThan 1 -Because "$Case : the card renders as a bullet list"
            if ($OverBar) { @($all | Where-Object { $_ -ceq $OverBar }).Count | Should -Be 1 -Because "$Case : the disclosed over-bar bullet is on the card exactly once" }
            foreach ($b in $all) {
                $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : a bullet opens on a capital: $b"
                $b | Should -Match '[.!?]$' -Because "$Case : a bullet is a whole sentence: $b"
                $words = Measure-LaWords $b
                if ($OverBar -and $b -ceq $OverBar) { $words | Should -Be $OverBarWords -Because "$Case : the pre-existing over-bar bullet is exactly $OverBarWords words: $b" }
                else { $words | Should -BeLessOrEqual 40 -Because "$Case : rendered bullet over 40 words: $b" }
            }
            $led = @($all | Where-Object { $_ -match '^(It|Its|They|Their|This|That|These|Those)\b' })
            $led.Count | Should -Be $PronounLed -Because "$Case : the pronoun-led bullets are the ones the card already had ($PronounLed): $($led -join ' | ')"
            foreach ($b in $led) { $b | Should -BeLike "$PronounStart*" -Because "$Case : and each is the known one" }
        }
        # 200's templates: {E} the euro sign, {P2} and {P1} the monthly prices, {D} the monthly difference, {A} the booked annual figure -- all built the way the scenario builds them (N2, invariant culture).
        function script:Expand-LaPrice {
            param([string]$Template)
            $p2 = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'AAD_PREMIUM_P2')); $p1 = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'AAD_PREMIUM'))
            $monthly = [math]::Round($p2 - $p1, 2); $annual = [math]::Round($monthly * 12, 2)
            return $Template.Replace('{E}', [string]$script:cwEur).Replace('{P2}', $p2.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{P1}', $p1.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{D}', $monthly.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{A}', $annual.ToString('N2', [cultureinfo]::InvariantCulture))
        }
    }

    It 'the data of this Describe is all there and its checks can FAIL: a 45-word bullet and a pronoun-led bullet are both refused, and the over-bar exception holds only for the exact text at the exact length' -Skip:(-not $script:cwHasNode) -ForEach @(@{ OverBar = $la225SuiteE5; Rows225 = @($la225Rows).Count; Rows200 = @($la200Rows).Count; Rows255 = @($la255Rows).Count }) {
        # The rows are read at DISCOVERY: a renamed or emptied row list would generate no test at all, silently. 225: the five cards whose text changes; 200: the normal arm and the seven fetch-failed combinations; 255: the three shapes.
        $Rows225 | Should -Be 5
        $Rows200 | Should -Be 8
        $Rows255 | Should -Be 3
        { Assert-LaWholeBullets 'syn-long-bullet' } | Should -Throw -Because 'a first bullet of 45 words is over the bar'
        { Assert-LaWholeBullets 'syn-pronoun' } | Should -Throw -Because 'a bullet opening on "It" is a sentence cut loose from its subject'
        { Assert-LaWholeBullets 'la-225-ems5' -OverBar $OverBar -OverBarWords 44 } | Should -Not -Throw
        { Assert-LaWholeBullets 'la-225-ems5' -OverBar $OverBar -OverBarWords 40 } | Should -Throw -Because 'the disclosed bullet is measured, not waved through: a different length fails'
        { Assert-LaWholeBullets 'la-225-ems5' } | Should -Throw -Because 'without the disclosure the 44-word bullet is over the bar'
        { Assert-LaWholeBullets 'la-225-ems3' -OverBar $OverBar -OverBarWords 44 } | Should -Throw -Because 'the exception names a bullet the E3 card does not carry'
    }

    Context '225 -- the zero-enrolled-devices card says what was measured (no device management, MDM) and that app protection without enrollment (MAM) was not assessed' {
        It '225 <Case>: the card renders exactly these bullets, and the app-protection sentence is bullet 2, a whole sentence of its own (kills the old "MDM/MAM ... entirely unused" wording, a lowercase sentence glued onto bullet 1, and a sentence grown past the 40-word bar)' -Skip:(-not $script:cwHasNode) -ForEach $la225Rows {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $card.Count | Should -Be $Bullets.Count -Because "$Case renders: $($card -join ' | ')"
            for ($i = 0; $i -lt $Bullets.Count; $i++) { $card[$i] | Should -BeExactly $Bullets[$i] -Because "$Case : bullet $($i + 1) of $($Bullets.Count)" }
            $card[1] | Should -BeExactly $Mam -Because "$Case : bullet 2 is the sentence itself"
        }

        It '225 <Case>: the text and the rendered card never say "MDM/MAM", "entirely unused" or "appears unused" (kills the old wording coming back on any arm)' -Skip:(-not $script:cwHasNode) -ForEach $la225AllRows {
            foreach ($words in @('MDM/MAM', 'entirely unused', 'appears unused')) {
                $script:cwTexts[$Case] | Should -Not -BeLike "*$words*" -Because "$Case : a zero enrolled-device count proves no MDM and says nothing about app protection"
                $script:cwCards[$Case] | Should -Not -BeLike "*$words*" -Because "$Case : and neither does the rendered card"
            }
        }

        It '225 <Case>: every bullet is a whole sentence (capital, stop, 40 words at most), none opens on a pronoun, and the one pre-existing over-bar bullet is exactly itself and exactly 44 words (kills a sentence grown past the bar)' -Skip:(-not $script:cwHasNode) -ForEach $la225Rows {
            Assert-LaWholeBullets $Case -OverBar $OverBar -OverBarWords 44 -PronounLed 0
        }

        It '225 <Case>: the callouts are master''s, word for word, and no chip is lifted out of the card (kills a callout lost or reworded, and a figure lifted out of the new sentence)' -Skip:(-not $script:cwHasNode) -ForEach $la225Rows {
            $got = @(Get-CwCallouts $script:cwCards[$Case])
            $got.Count | Should -Be $Callouts.Count -Because "$Case callouts: $($got -join ' | ')"
            for ($i = 0; $i -lt $Callouts.Count; $i++) { $got[$i] | Should -BeExactly $Callouts[$i] -Because "$Case : callout $($i + 1)" }
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : the card books nothing, so it has no euro badge"
        }

        It '225 <Case>: nothing is booked and nothing is claimed -- Savings 0, Tier 2, <Confidence>, Priority 225, no stamp -- and the card is inside the 7-bullet budget' -Skip:(-not $script:cwHasNode) -ForEach $la225Rows {
            $row = $script:cwRows[$Case]
            $cell = $row.'Estimated Annual Savings (EUR)'
            $cell | Should -BeOfType ([decimal]) -Because "$Case : the row's savings cell is present and typed"
            $cell | Should -Be 0
            $row.'Assessment Category' | Should -BeExactly 'Intune Shelfware'
            $row.'Assessment Tier' | Should -Be 2
            $row.'Assessment Confidence' | Should -BeExactly $Confidence
            $recs = @($script:cwRecs[$Case])
            $recs.Count | Should -Be 1 -Because "$Case : one assessment"
            $rec = $recs[0]
            $rec.Tag | Should -BeExactly 'INTUNE_SHELFWARE'
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Savings | Should -Be 0
            $rec.Tier | Should -Be 2
            $rec.Confidence | Should -BeExactly $Confidence
            $rec.Priority | Should -Be 225
            @($rec.Metadata.Keys).Count | Should -Be 0 -Because "$Case : 225 stamps nothing, as on master (no FlaggedSkus, no other key)"
            Assert-CwBulletBudget -Case $Case -Limit 7
        }

        It '225 per-device control (<Case>): the card renders exactly its master bullets, says nothing about app protection, and books and claims nothing (kills the sentence leaking into the per-device arm)' -Skip:(-not $script:cwHasNode) -ForEach $la225PerDevice {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $card.Count | Should -Be $Bullets.Count -Because "$Case renders: $($card -join ' | ')"
            for ($i = 0; $i -lt $Bullets.Count; $i++) { $card[$i] | Should -BeExactly $Bullets[$i] -Because "$Case : bullet $($i + 1) of $($Bullets.Count)" }
            $script:cwTexts[$Case] | Should -Not -MatchExactly 'MAM' -Because 'a per-device licence makes no per-user app-protection claim'
            $script:cwTexts[$Case] | Should -Not -Match 'app protection'
            Assert-LaWholeBullets $Case
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            $row = $script:cwRows[$Case]
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
            $rec = @($script:cwRecs[$Case])[0]
            $rec.Tier | Should -Be 2
            $rec.Confidence | Should -BeExactly $Confidence
            $rec.Priority | Should -Be 225
            @($rec.Metadata.Keys).Count | Should -Be 0
            Assert-CwBulletBudget -Case $Case -Limit 7
        }
    }

    Context '200 -- the Entra ID P2 downgrade card names the check it made (directory-role PIM eligibility), and the failed-check sentence splits off its own bullet' {
        It '200 <Case>: the full ordered bullets, prices built the way the scenario builds them (kills "(no PIM)", the old confirmed clause, and a failed-check list that starts lowercase and glues onto the previous bullet)' -Skip:(-not $script:cwHasNode) -ForEach $la200Rows {
            $card = @(Get-CwBullets $script:cwCards[$Case])
            $expected = @($Bullets | ForEach-Object { Expand-LaPrice $_ })
            $card.Count | Should -Be $expected.Count -Because "$Case renders: $($card -join ' | ')"
            for ($i = 0; $i -lt $expected.Count; $i++) { $card[$i] | Should -BeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $($expected.Count)" }
        }

        It '200 <Case>: the card never says "(no PIM)" or "no PIM eligibility" -- not in the text, not in the rendered card (kills either old phrase coming back)' -Skip:(-not $script:cwHasNode) -ForEach $la200Rows {
            $script:cwTexts[$Case] | Should -Not -MatchExactly '\(no PIM\)' -Because 'PIM for Groups, approvers, access reviews and access packages are not read, so a bare "no PIM" over-claims'
            $script:cwTexts[$Case] | Should -Not -MatchExactly '\bno PIM eligibility' -Because 'the old confirmed clause, which also rendered the verbless "This account no PIM eligibility"'
            $script:cwCards[$Case] | Should -Not -MatchExactly '\(no PIM\)'
            $script:cwCards[$Case] | Should -Not -MatchExactly '\bno PIM eligibility'
        }

        It '200 <Case>: every bullet is a whole sentence (capital, stop, 40 words at most), and the pronoun-led bullets are the "This account ..." ones the card already had (<PronounLed>)' -Skip:(-not $script:cwHasNode) -ForEach $la200Rows {
            Assert-LaWholeBullets $Case -PronounLed $PronounLed -PronounStart 'This account '
        }

        It '200 <Case>: exactly one chip, the booked saving built the way the scenario builds it, and no callout' -Skip:(-not $script:cwHasNode) -ForEach $la200Rows {
            $chips = @(Get-CwChips $script:cwCards[$Case])
            $chips.Count | Should -Be 1 -Because "$Case chips: $($chips -join ' | ')"
            $chips[0] | Should -BeLikeExactly 'Savings: *'
            $chips[0] | Should -BeExactly (Expand-LaPrice 'Savings: {E}{D}/mo ({E}{A}/yr)')
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0
        }

        It '200 <Case>: the booked 32.76 at Tier 2, Priority 200, <Confidence>, stamped on AAD_PREMIUM_P2 alone, inside the 7-bullet budget (kills a figure, tier, confidence, priority or stamp moving with the wording)' -Skip:(-not $script:cwHasNode) -ForEach $la200Rows {
            $row = $script:cwRows[$Case]
            $cell = $row.'Estimated Annual Savings (EUR)'
            $cell | Should -BeOfType ([decimal])
            $cell | Should -Be 32.76d
            $annualDifference = [math]::Round([math]::Round(((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'AAD_PREMIUM_P2'))) - ((ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'AAD_PREMIUM'))), 2) * 12, 2)
            $annualDifference | Should -Be 32.76d -Because 'non-vacuity: the literal is the P2 to P1 difference x 12 on this catalogue'
            $row.'Assessment Category' | Should -BeExactly 'Entra P2 Downgrade'
            $row.'Assessment Tier' | Should -Be 2
            $row.'Assessment Confidence' | Should -BeExactly $Confidence
            $recs = @($script:cwRecs[$Case])
            $recs.Count | Should -Be 1
            $rec = $recs[0]
            $rec.Tag | Should -BeExactly 'ENTRA_P2_DOWNGRADE'
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Savings | Should -Be 32.76d
            $rec.Tier | Should -Be 2
            $rec.Confidence | Should -BeExactly $Confidence
            $rec.Priority | Should -Be 200
            (@($rec.Metadata.Keys) -join '|') | Should -BeExactly 'FlaggedSkus' -Because "$Case : the stamp is the only key, as on master"
            @($rec.Metadata.FlaggedSkus).Count | Should -Be 1
            (@($rec.Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'AAD_PREMIUM_P2'
            Assert-CwBulletBudget -Case $Case -Limit 7
        }

        It '200 no-P1-price control (la-200-nop1): the arm that asks the reader to confirm keeps its words byte for byte, books nothing and stamps nothing' -Skip:(-not $script:cwHasNode) {
            $card = @(Get-CwBullets $script:cwCards['la-200-nop1'])
            $card.Count | Should -Be 2 -Because ($card -join ' | ')
            $card[0] | Should -BeExactly 'Has standalone Entra ID P2 and Entra ID P1 is the downgrade target, but the Entra ID P1 price is missing from the loaded pricing data.'
            $card[1] | Should -BeExactly 'Savings cannot be calculated, verify the target price and confirm admin role, PIM eligibility, and Risk-Based Conditional Access requirements before downgrading.'
            @(Get-CwChips $script:cwCards['la-200-nop1']).Count | Should -Be 0
            @(Get-CwCallouts $script:cwCards['la-200-nop1']).Count | Should -Be 0
            $row = $script:cwRows['la-200-nop1']
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
            $rec = @($script:cwRecs['la-200-nop1'])[0]
            $rec.Tier | Should -Be 2
            $rec.Confidence | Should -BeExactly 'Review'
            $rec.Priority | Should -Be 200
            @($rec.Metadata.Keys).Count | Should -Be 0 -Because 'the missing-price card stamps no P2 claim'
            Assert-LaWholeBullets 'la-200-nop1'
        }
    }

    Context '255 -- the Intune dependency sentence of the E3 to E1 card says what was measured and what was not assessed, as one sentence, and adds no bullet' {
        It '255 <Name>: the 0-device card is its 3-device twin but for the ONE Intune bullet, which is exactly the new sentence; the same <Count> bullets, so the sentence adds none (kills the old sentence, a second sentence, and a sentence past the 40-word bar)' -Skip:(-not $script:cwHasNode) -ForEach $la255Rows {
            # (PowerShell variables are case-insensitive: the row's $Twin is the case name, so the twin's bullets get another name.)
            $script:cwTexts[$Case] | Should -BeLike '*also includes Entra ID P1, Intune*' -Because "$Case : the case reached the E3 compliance branch"
            $zeroBullets = @(Get-CwBullets $script:cwCards[$Case])
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $zeroBullets.Count | Should -Be $Count -Because "$Case renders: $($zeroBullets -join ' | ')"
            $twinBullets.Count | Should -Be $Count -Because "$Twin renders: $($twinBullets -join ' | ')"
            $zeroIntune = @($zeroBullets | Where-Object { $_ -clike 'No Intune-enrolled devices were found for this account*' })
            $zeroIntune.Count | Should -Be 1 -Because "$Case : one Intune bullet"
            $zeroIntune[0] | Should -BeExactly $New
            $twinIntune = @($twinBullets | Where-Object { $_ -clike '*Intune-enrolled devices were found for this account*' })
            $twinIntune.Count | Should -Be 1 -Because "$Twin : one Intune bullet"
            $twinIntune[0] | Should -BeExactly $Positive
            [array]::IndexOf($zeroBullets, $zeroIntune[0]) | Should -Be ([array]::IndexOf($twinBullets, $twinIntune[0])) -Because 'the sentence stands where the positive sentence stands'
            (@($zeroBullets | Where-Object { $_ -cne $zeroIntune[0] }) -join "`n") | Should -BeExactly (@($twinBullets | Where-Object { $_ -cne $twinIntune[0] }) -join "`n") -Because "$Case : every other bullet is the twin's, word for word"
        }

        It '255 <Name>: every bullet is a whole sentence (capital, stop, 40 words at most), the new sentence is within the bar, and the old "so no device-management dependency was detected." is gone' -Skip:(-not $script:cwHasNode) -ForEach $la255Rows {
            Assert-LaWholeBullets $Case -PronounLed $(if ($PronounStart) { 1 } else { 0 }) -PronounStart $PronounStart
            Assert-LaWholeBullets $Twin -PronounLed $(if ($PronounStart) { 1 } else { 0 }) -PronounStart $PronounStart
            (Measure-LaWords $New) | Should -BeLessOrEqual 40 -Because 'the sentence is ONE sentence inside the bar'
            $script:cwTexts[$Case] | Should -Not -BeLike '*so no device-management dependency was detected.*' -Because "$Case : the old sentence"
            $script:cwCards[$Case] | Should -Not -BeLike '*so no device-management dependency was detected.*' -Because "$Case : the old sentence, rendered"
            $script:cwTexts[$Twin] | Should -Not -BeLike '*app protection*' -Because "$Twin : an enrolled device is a dependency whatever app protection does, so the twin has no clause"
        }

        It '255 <Name>: the callout, the chip and the money and claim fields are the twin''s -- nothing is booked, re-figured or re-claimed (kills a figure, tier, confidence, priority or stamp moving with the sentence, and a second sentence that adds a bullet)' -Skip:(-not $script:cwHasNode) -ForEach $la255Rows {
            foreach ($cardName in @($Case, $Twin)) {
                $got = @(Get-CwCallouts $script:cwCards[$cardName])
                $got.Count | Should -Be 1 -Because "$cardName callouts: $($got -join ' | ')"
                $got[0] | Should -BeExactly $Callout
            }
            $zeroChips = @(Get-CwChips $script:cwCards[$Case])
            $twinChips = @(Get-CwChips $script:cwCards[$Twin])
            $zeroChips.Count | Should -Be 1 -Because "$Case chips: $($zeroChips -join ' | ')"
            $zeroChips[0] | Should -BeExactly $twinChips[0] -Because "$Case : the chip is the twin's"
            $zeroRow = $script:cwRows[$Case]
            $twinRow = $script:cwRows[$Twin]
            $zeroRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $zeroRow.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0 -Because 'non-vacuity: the E3 to E1 card books a saving on this seat'
            $zeroRow.'Estimated Annual Savings (EUR)' | Should -Be $twinRow.'Estimated Annual Savings (EUR)'
            $zeroRow.'Assessment Tier' | Should -Be $twinRow.'Assessment Tier'
            $zeroRow.'Assessment Confidence' | Should -BeExactly $twinRow.'Assessment Confidence'
            $zeroRow.'Assessment Category' | Should -BeExactly 'E3 to E1 Review'
            $a = @($script:cwRecs[$Case])
            $b = @($script:cwRecs[$Twin])
            $a.Count | Should -Be 1
            $b.Count | Should -Be 1
            $a[0].Tag | Should -BeExactly 'E3_TO_E1'
            $a[0].Savings | Should -Be $b[0].Savings
            $a[0].Tier | Should -Be $b[0].Tier
            $a[0].Confidence | Should -BeExactly $b[0].Confidence
            $a[0].Priority | Should -Be 255
            $a[0].Priority | Should -Be $b[0].Priority
            (@($a[0].Metadata.Keys) -join '|') | Should -BeExactly (@($b[0].Metadata.Keys) -join '|')
            (@($a[0].Metadata.FlaggedSkus) -join '|') | Should -BeExactly (@($b[0].Metadata.FlaggedSkus) -join '|')
            (@($a[0].Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'SPE_E3'
            Assert-CwBulletBudget -Case $Case -Limit $Count
        }

        It '255 unloaded-inventory control (la-255-unloaded): the failed-inventory sentence is the only Intune bullet, with no app-protection clause, and the card is the plain 3-device card but for it' -Skip:(-not $script:cwHasNode) -ForEach @(@{ Failed = $la255Failed; Positive = $la255Positive }) {
            $card = @(Get-CwBullets $script:cwCards['la-255-unloaded'])
            $plain = @(Get-CwBullets $script:cwCards['la-255-dev'])
            $card.Count | Should -Be 7 -Because ($card -join ' | ')
            @($card | Where-Object { $_ -ceq $Failed }).Count | Should -Be 1 -Because 'the sentence master renders when the inventory could not be collected'
            $script:cwTexts['la-255-unloaded'] | Should -Not -BeLike '*app protection*'
            $script:cwTexts['la-255-unloaded'] | Should -Not -BeLike '*Intune-enrolled devices were found*'
            (@($card | Where-Object { $_ -cne $Failed }) -join "`n") | Should -BeExactly (@($plain | Where-Object { $_ -cne $Positive }) -join "`n") -Because 'only the Intune bullet differs from the plain card of the seat with enrolled devices'
            Assert-LaWholeBullets 'la-255-unloaded'
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------------------------
# Lane B (B2, 2026-11-03): scenarios 260, 255 and 225 read the Intune app-protection evidence the collector of B1 gathers. Each case (lb-*) is the REAL Evaluate output through
# Build-UserRow, rendered through the heatmap's EMITTED JavaScript in node, and compared with its TWIN: the same seat with no evidence key (the NOT RUN card, which is the card
# master writes -- the la-255-* and la-225-* cases above, and the lb-260-*-none cases). What this pins, per card:
#   * the card is the twin's bullets with the evidence's sentences put where the scenario puts them and nothing else moved -- every added sentence is a whole bullet of its own
#     (a capital, a stop, 40 words at most), none glued onto a neighbour;
#   * the euro badge: the twin's, unchanged, wherever the figure is unchanged (ABSENT, NOT COVERED, POSSIBLE); the NET figure where the deduction is owed; NONE on a card that books
#     nothing (the zero card, an UNKNOWN card), whose figure is a comparison in prose with no label the badge matches;
#   * the callouts are the twin's, and the money and claim fields (Savings typed first, Confidence, the claim stamp) are the ones the owner's rules give;
#   * the bullet count: the twin's plus exactly the bullets the evidence adds. Where a combination is over the 7-bullet budget the twin already was, or the owner's own text forces it, the
#     row says so (Limit and Why) and asserts the MEASURED count; the report of the lane lists them.
# Needs node, like the other rendered-chain tests; without it the cases are skipped -- and the first test of this Describe FAILS rather than skips, so a missing node is never a pass.
# ---------------------------------------------------------------------------------------------------------------------------------------------------------
$lbRows260 = @(
    foreach ($lbShape in @('plain', 'long')) {
        $lbAnchor = 'If the security and device management features'
        $lbHoldLine = if ($lbShape -eq 'long') { 'Once the hold and archive state is confirmed clear' } else { '' }
        @{ Case = "lb-260-$lbShape-absent"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{Absent}'); Chip = 'same'; Savings = 'same'; Confidence = $(if ($lbShape -eq 'plain') { 'Medium' } else { 'Review' }); Limit = 7 }
        @{ Case = "lb-260-$lbShape-notcovered"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{NotCovered}'); Chip = 'same'; Savings = 'same'; Confidence = $(if ($lbShape -eq 'plain') { 'Medium' } else { 'Review' }); Limit = 7 }
        @{ Case = "lb-260-$lbShape-possible"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{Possible260}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Limit = 7 }
        @{ Case = "lb-260-$lbShape-zero"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{Zero260}'); Drop = $lbHoldLine; Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 7 }
        @{ Case = "lb-260-$lbShape-unknown"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{UnknownScope1}', '{UnknownScope2}'); Tail = $(if ($lbShape -eq 'plain') { @('{Conditional260}') } else { @() }); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 7 }
        @{ Case = "lb-260-$lbShape-unknownother"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{UnknownOther1}', '{UnknownOther2}'); Tail = $(if ($lbShape -eq 'plain') { @('{Conditional260}') } else { @() }); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 7 }
        # Owner 2026-11-07: an unresolved reach caused by an unfinished read is withheld like an UNKNOWN card (Savings 0, Review, the figure as prose, no badge)
        @{ Case = "lb-260-$lbShape-unreach"; Twin = "lb-260-$lbShape-none"; Anchor = $lbAnchor; Mam = @('{UnknownReach1}', '{UnknownReach2}'); Tail = $(if ($lbShape -eq 'plain') { @('{Conditional260}') } else { @() }); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 7 }
    }
)
$lbRows255 = @(
    foreach ($lbShape in @('plain', 'scoped', 'caunk')) {
        $lbTwin = @{ plain = 'la-255-nodev'; scoped = 'la-255-nodev-scoped'; caunk = 'la-255-nodev-caunk' }[$lbShape]
        @{ Case = "lb-255-$lbShape-absent"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNoneAbsent}'); Chip = 'same'; Savings = 'same'; Confidence = $(if ($lbShape -eq 'scoped') { 'Review' } else { 'Medium' }); Limit = 9 }
        @{ Case = "lb-255-$lbShape-notcovered"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNoneNotCovered}'); Chip = 'same'; Savings = 'same'; Confidence = $(if ($lbShape -eq 'scoped') { 'Review' } else { 'Medium' }); Limit = 9 }
        @{ Case = "lb-255-$lbShape-possible"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNonePossible}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Limit = 9 }
        @{ Case = "lb-255-$lbShape-netted"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNoneNetted}'); Chip = 'net'; Savings = 'net'; Confidence = 'Review'; Limit = 9 }
        @{ Case = "lb-255-$lbShape-unknown"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNoneScope0}', '{UnknownScope1}', '{UnknownScope2}'); Tail = @($(if ($lbShape -eq 'scoped') { '{Conditional255Scoped}' } else { '{Conditional255}' })); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 12 }
        @{ Case = "lb-255-$lbShape-unknownother"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNoneOther1}', '{UnknownOther2}'); Tail = @($(if ($lbShape -eq 'scoped') { '{Conditional255Scoped}' } else { '{Conditional255}' })); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 11 }
        @{ Case = "lb-255-$lbShape-unreach"; Twin = $lbTwin; Replaces = $la255New; With = @('{DevicesNoneReach1}', '{UnknownReach2}'); Tail = @($(if ($lbShape -eq 'scoped') { '{Conditional255Scoped}' } else { '{Conditional255}' })); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 11 }
    }
    @{ Case = 'lb-255-dev-netted'; Twin = 'la-255-dev'; Replaces = $la255Positive; With = @('{DevFoldNetted}'); Chip = 'net'; Savings = 'net'; Confidence = 'Review'; Limit = 9 }
    @{ Case = 'lb-255-dev-possible'; Twin = 'la-255-dev'; Replaces = $la255Positive; With = @($la255Positive, '{Possible255}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Limit = 9 }
    @{ Case = 'lb-255-dev-unknown'; Twin = 'la-255-dev'; Replaces = $la255Positive; With = @($la255Positive, '{UnknownScope1}', '{UnknownScope2}'); Tail = @('{Conditional255}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 12 }
    @{ Case = 'lb-255-dev-unreach'; Twin = 'la-255-dev'; Replaces = $la255Positive; With = @($la255Positive, '{UnknownReach1}', '{UnknownReach2}'); Tail = @('{Conditional255}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 12 }
    @{ Case = 'lb-255-unloaded-netted'; Twin = 'la-255-unloaded'; Replaces = $la255Failed; With = @($la255Failed, '{Netted255}'); Chip = 'net'; Savings = 'net'; Confidence = 'Review'; Limit = 9 }
    @{ Case = 'lb-255-unloaded-unknown'; Twin = 'la-255-unloaded'; Replaces = $la255Failed; With = @($la255Failed, '{UnknownScope1}', '{UnknownScope2}'); Tail = @('{Conditional255}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Limit = 12 }
)
$lbRows225 = @(
    foreach ($lbArm in @(@{ Key = 'std'; Twin = 'la-225-std'; Confidence = 'Medium' }, @{ Key = 'ems3'; Twin = 'la-225-ems3'; Confidence = 'Review' }, @{ Key = 'ems5'; Twin = 'la-225-ems5'; Confidence = 'Review' })) {
        @{ Case = "lb-225-$($lbArm.Key)-absent"; Twin = $lbArm.Twin; Replaces = $la225Mam; With = @('No Intune device management (MDM) was found, and no Intune app protection or app configuration policy is configured in this tenant.'); Offer225 = $true; Confidence = $lbArm.Confidence }
        @{ Case = "lb-225-$($lbArm.Key)-present"; Twin = $lbArm.Twin; Replaces = $la225Mam; With = @('No Intune device management (MDM) was found, but Intune app protection policies exist in this tenant.'); Offer225 = $false; Confidence = $lbArm.Confidence }
        @{ Case = "lb-225-$($lbArm.Key)-unknown"; Twin = $lbArm.Twin; Replaces = $la225Mam; With = @('No Intune device management (MDM) was found, and Intune app protection could not be checked this run.'); Offer225 = $false; Confidence = $lbArm.Confidence }
    }
)

# THE MEASURED BULLET COUNTS (rendered through the real chain, 2026-11-03) of every card above, which each row asserts as its limit. The budget is 7 bullets; a row over it says why:
#   * the twin already was: 260's longest realistic card (a -SkipEXO run: the hold hedge and the Defender for Office 365 precaution) renders 8 bullets on master, and 255's NOT RUN cards
#     render 7 (plain), 8 (Conditional Access and Defender for Office 365 in scope) and 9 (the Conditional Access fetch failed), so a card that adds nothing is over by what it was;
#   * the owner's own text forces it: a missing consent is TWO sentences of the owner's (260 adds both, and 255 a sentence of its own for the device fact before them), and an UNKNOWN card
#     that books nothing quotes its figure as a sentence where the booked card wore it as a badge (+1 on the cards with no hold hedge to carry it).
# The ABSENT, NOT COVERED, POSSIBLE and NETTED states add no bullet to 255 at all (the Intune sentence is one sentence for one sentence), and one to 260 (the sentence).
$lbMeasured = @{
    'lb-260-plain-absent' = 5; 'lb-260-plain-notcovered' = 5; 'lb-260-plain-possible' = 5; 'lb-260-plain-zero' = 5; 'lb-260-plain-unknown' = 7; 'lb-260-plain-unknownother' = 7; 'lb-260-plain-unreach' = 7
    'lb-260-long-absent' = 9; 'lb-260-long-notcovered' = 9; 'lb-260-long-possible' = 9; 'lb-260-long-zero' = 8; 'lb-260-long-unknown' = 10; 'lb-260-long-unknownother' = 10; 'lb-260-long-unreach' = 10
    'lb-255-plain-absent' = 7; 'lb-255-plain-notcovered' = 7; 'lb-255-plain-possible' = 7; 'lb-255-plain-netted' = 7; 'lb-255-plain-unknown' = 10; 'lb-255-plain-unknownother' = 9; 'lb-255-plain-unreach' = 9
    'lb-255-scoped-absent' = 8; 'lb-255-scoped-notcovered' = 8; 'lb-255-scoped-possible' = 8; 'lb-255-scoped-netted' = 8; 'lb-255-scoped-unknown' = 11; 'lb-255-scoped-unknownother' = 10; 'lb-255-scoped-unreach' = 10
    'lb-255-caunk-absent' = 9; 'lb-255-caunk-notcovered' = 9; 'lb-255-caunk-possible' = 9; 'lb-255-caunk-netted' = 9; 'lb-255-caunk-unknown' = 12; 'lb-255-caunk-unknownother' = 11; 'lb-255-caunk-unreach' = 11
    'lb-255-dev-netted' = 7; 'lb-255-dev-possible' = 8; 'lb-255-dev-unknown' = 10; 'lb-255-dev-unreach' = 10; 'lb-255-unloaded-netted' = 8; 'lb-255-unloaded-unknown' = 10
}
foreach ($lbRow in (@($lbRows260) + @($lbRows255))) { $lbRow.Limit = $lbMeasured[$lbRow.Case] }
Describe 'Lane B (B2, 2026-11-03) -- 260, 255 and 225 say what the audit knows about Intune app protection, through the real dashboard chain' {
    BeforeAll {
        function script:Measure-LbWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
        # The sentences, as the contract words them (this file's own copy), as the dashboards render them: {E} the euro sign, {PRICE} Intune Plan 1's monthly price, and so on.
        $script:lbTokens = @{
            Absent             = 'No Intune app protection or app configuration policy is configured in this tenant.'
            NotCovered         = 'Intune app protection policies exist in this tenant, but none is assigned to this account.'
            Possible260        = 'An Intune app protection policy exists in this tenant, and whether it applies to this account could not be determined, so confirm it before downgrading to Microsoft 365 Business Standard, which does not include Intune.'
            Possible255        = 'An Intune app protection policy exists in this tenant, and whether it applies to this account could not be determined, so confirm it before downgrading to Office 365 E1, which does not include Intune.'
            Zero260            = 'Intune app protection applies to this account, and keeping it through Intune Plan 1 ({E}{PRICE}/mo) would cost at least as much as this downgrade would be worth.'
            Netted255          = 'Intune app protection applies to this account, so this comparison keeps it through Intune Plan 1 ({E}{PRICE}/mo, netted out of the savings figure).'
            UnknownScope1      = 'App-protection requirements could not be checked because the required permission has not been consented.'
            UnknownScope2      = 'Complete consent and rerun before acting on this downgrade.'
            UnknownOther1      = 'Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked.'
            UnknownOther2      = 'Rerun before acting on this downgrade.'
            UnknownReach1      = 'Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read.'
            UnknownReach2      = 'Rerun before acting on this downgrade.'
            Conditional260     = 'Once app-protection requirements are checked and none applies, this downgrade would be worth about {E}{GROSS260}/yr, shown for comparison only, not booked here.'
            Conditional255     = 'Once app-protection requirements are checked and none applies, this downgrade would be worth about {E}{GROSS255}/yr, shown for comparison only, not booked here.'
            Conditional255Scoped = 'Once app-protection requirements are checked and none applies, this downgrade would be worth about {E}{PRE255SCOPED}/yr, shown for comparison only, not booked here.'
            DevicesNoneAbsent  = 'No Intune-enrolled devices were found for this account and no Intune app protection or app configuration policy is configured in this tenant, so no Intune dependency was detected.'
            DevicesNoneNotCovered = 'No Intune-enrolled devices were found for this account, and Intune app protection policies exist in this tenant, but none is assigned to this account.'
            DevicesNonePossible = 'No Intune-enrolled devices were found for this account, but an Intune app protection policy exists in this tenant and whether it applies to this account could not be determined, so confirm it before downgrading.'
            DevicesNoneNetted  = 'No Intune-enrolled devices were found for this account, but Intune app protection applies to it, so this comparison keeps that protection through Intune Plan 1 ({E}{PRICE}/mo, netted out of the savings figure).'
            DevicesNoneScope0  = 'No Intune-enrolled devices were found for this account.'
            DevicesNoneOther1  = 'No Intune-enrolled devices were found for this account, but Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked.'
            DevicesNoneReach1  = 'No Intune-enrolled devices were found for this account, and Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read.'
            DevFoldNetted      = 'Office 365 E1 includes no Intune: 3 Intune-enrolled devices were found for this account, and Intune app protection also applies, so this comparison keeps both through Intune Plan 1 ({E}{PRICE}/mo, netted out of the savings figure).'
        }
        $script:lbPrice = (ConvertTo-StableDecimal (Get-SkuMonthlyPrice 'INTUNE_A'))
        $script:lbGross260 = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM')) * 12, 2)
        $script:lbGross255 = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2)
        $script:lbNet255 = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
        # the scoped shape (Conditional Access and Defender for Office 365 in scope): the figure before the leg is already net of their add-backs
        $script:lbPre255Scoped = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'AAD_PREMIUM') - (Get-SkuMonthlyPrice 'ATP_ENTERPRISE')) * 12, 2)
        $script:lbNet255Scoped = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'AAD_PREMIUM') - (Get-SkuMonthlyPrice 'ATP_ENTERPRISE') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
        # A token ({Name}) is a sentence of the table, {E} the euro sign, {PRICE} Intune Plan 1's monthly price, {GROSS260} / {GROSS255} the figures before the leg: all as the scenarios format them (N2, invariant culture).
        function script:Expand-LbToken {
            param([AllowEmptyString()][string]$Text)
            $t = $Text
            if ($script:lbTokens.ContainsKey($t.Trim('{', '}'))) { $t = $script:lbTokens[$t.Trim('{', '}')] }
            return $t.Replace('{E}', [string]$script:cwEur).Replace('{PRICE}', $script:lbPrice.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{GROSS260}', $script:lbGross260.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{GROSS255}', $script:lbGross255.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{PRE255SCOPED}', $script:lbPre255Scoped.ToString('N2', [cultureinfo]::InvariantCulture))
        }
        # The twin's bullets with the evidence's put where the scenario puts them.
        function script:Get-LbExpectedBullets {
            param([string[]]$Twin, [hashtable]$Row)
            $out = [System.Collections.Generic.List[string]]::new()
            $anchored = $false
            foreach ($bullet in $Twin) {
                $b = $bullet
                if ($Row.ContainsKey('Drop') -and $Row.Drop -and $b -clike "$($Row.Drop)*") { continue }
                if ($Row.ContainsKey('Replaces') -and $Row.Replaces -and $b -ceq $Row.Replaces) { foreach ($w in $Row.With) { [void]$out.Add((Expand-LbToken $w)) }; continue }
                if ($Row.ContainsKey('Anchor') -and -not $anchored -and $b -clike "$($Row.Anchor)*") { foreach ($m in $Row.Mam) { [void]$out.Add((Expand-LbToken $m)) }; $anchored = $true }
                if ($Row.ContainsKey('Offer225') -and $Row.Offer225) { $b = $b -creplace ' once app protection use is reviewed\.$', '.' }
                [void]$out.Add($b)
            }
            if ($Row.ContainsKey('Tail')) { foreach ($t in $Row.Tail) { [void]$out.Add((Expand-LbToken $t)) } }
            return , @($out)
        }
        function script:Assert-LbWholeBullets {
            param([string]$Case)
            $all = @(Get-CwBullets $script:cwCards[$Case])
            $all.Count | Should -BeGreaterThan 1 -Because "$Case : the card renders as a bullet list"
            foreach ($b in $all) {
                $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : a bullet opens on a capital: $b"
                $b | Should -Match '[.!?]$' -Because "$Case : a bullet is a whole sentence: $b"
                (Measure-LbWords $b) | Should -BeLessOrEqual 40 -Because "$Case : rendered bullet over 40 words: $b"
            }
        }
        # The chips and money fields of a case against its twin.
        function script:Assert-LbMoney {
            param([string]$Case, [string]$Twin, [hashtable]$Row)
            $chips = @(Get-CwChips $script:cwCards[$Case])
            $twinChips = @(Get-CwChips $script:cwCards[$Twin])
            $caseRow = $script:cwRows[$Case]; $twinRow = $script:cwRows[$Twin]
            $cell = $caseRow.'Estimated Annual Savings (EUR)'
            $cell | Should -BeOfType ([decimal]) -Because "$Case : the savings cell is present and typed"
            switch ($Row.Savings) {
                'same' { $cell | Should -Be $twinRow.'Estimated Annual Savings (EUR)'; $chips.Count | Should -Be $twinChips.Count; if ($twinChips.Count -gt 0) { $chips[0] | Should -BeExactly $twinChips[0] } }
                'net'  {
                    $pre = $script:lbGross255; $net = $script:lbNet255
                    if ($Case -like 'lb-255-scoped-*') { $pre = $script:lbPre255Scoped; $net = $script:lbNet255Scoped }
                    $cell | Should -Be $net
                    $chips.Count | Should -Be 1 -Because "$Case chips: $($chips -join ' | ')"
                    $chips[0] | Should -BeExactly $twinChips[0].Replace($pre.ToString('N2', [cultureinfo]::InvariantCulture), $net.ToString('N2', [cultureinfo]::InvariantCulture)) -Because 'the badge is the twin''s with the net figure'
                }
                'zero' { $cell | Should -Be 0; $chips.Count | Should -Be 0 -Because "$Case : a card that books nothing wears no euro badge" }
            }
            $got = @(Get-CwCallouts $script:cwCards[$Case]); $want = @(Get-CwCallouts $script:cwCards[$Twin])
            $got.Count | Should -Be $want.Count
            for ($i = 0; $i -lt $want.Count; $i++) { $got[$i] | Should -BeExactly $want[$i] -Because "$Case : callout $($i + 1) is the twin's" }
            $caseRow.'Assessment Tier' | Should -Be $twinRow.'Assessment Tier'
        }
    }

    It 'node is present, so no rendered-chain case of this Describe is skipped (a missing node fails here, it is never a pass)' {
        # (the file-level $script:cwHasNode is a discovery-phase variable: the run phase asks again)
        [bool](Get-Command node -ErrorAction SilentlyContinue) | Should -BeTrue -Because 'the cards below are rendered through the emitted dashboard JavaScript'
        foreach ($name in @($script:cwRows.Keys | Where-Object { $_ -like 'lb-*' })) { $script:cwCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        @($script:cwRows.Keys | Where-Object { $_ -like 'lb-*' }).Count | Should -Be 55 -Because 'the 260, 255 and 225 cases below (46 before the unresolved-reach cases of 2026-11-07, six more, then the three 255 not-covered cases of the PR #397 review): nothing dropped out of the build'
    }

    It 'the cards over the 7-bullet budget are exactly the disclosed ones, each at its measured count (a limit cannot be raised without this list changing)' -ForEach @(@{ Measured = $lbMeasured }) {
        $over = @($Measured.GetEnumerator() | Where-Object { $_.Value -gt 7 } | ForEach-Object { $_.Key } | Sort-Object)
        $over.Count | Should -Be 29 -Because '22 before the five over-budget unresolved-reach cards of 2026-11-07 (260 long, 255 plain, scoped, caunk and dev), then the 255 scoped and caunk not-covered cards of the PR #397 review, at their absent twins'' counts'
        @($Measured.GetEnumerator() | Where-Object { $_.Key -like 'lb-260-plain-*' -and $_.Value -gt 7 }).Count | Should -Be 0 -Because '260''s plain card stays within the budget in every state'
        @($Measured.GetEnumerator() | Where-Object { $_.Key -like 'lb-255-*' -and $_.Value -gt 7 }).Count | Should -Be 22 -Because 'sixteen before the four unresolved-reach cards of 2026-11-07 (plain, scoped, caunk, dev), each withheld like an UNKNOWN card and over the budget by the same sentences, and the scoped and caunk not-covered cards of the PR #397 review (two more), at their absent twins'' counts'
    }
    It 'the checks can FAIL: a 45-word bullet and a card of eight sentences are both refused' -Skip:(-not $script:cwHasNode) {
        { Assert-LbWholeBullets 'syn-long-bullet' } | Should -Throw -Because 'a first bullet of 45 words is over the bar'
        @(Get-CwBullets $script:cwCards['syn-eight']).Count | Should -Be 8 -Because 'non-vacuity of the bullet counter the rows below use'
    }

    Context '260 -- the Business Premium to Business Standard card, in every state of the evidence' {
        It '260 <Case>: the twin''s bullets with the evidence''s sentences where the scenario puts them, every bullet whole and within 40 words, the budget measured' -Skip:(-not $script:cwHasNode) -ForEach $lbRows260 {
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $expected = Get-LbExpectedBullets -Twin $twinBullets -Row $PSItem
            $got = @(Get-CwBullets $script:cwCards[$Case])
            $got.Count | Should -Be $expected.Count -Because "$Case renders: $($got -join ' | ')"
            for ($i = 0; $i -lt $expected.Count; $i++) { $got[$i] | Should -BeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $($expected.Count)" }
            Assert-LbWholeBullets $Case
            $got.Count | Should -BeLessOrEqual $Limit -Because "$Case : $($got.Count) bullets against the declared limit $Limit (the twin renders $($twinBullets.Count))"
        }

        It '260 <Case>: the money and claim fields are the owner''s: Savings (typed, then the value), <Confidence>, Tier 2, Priority 260, no claim stamp' -Skip:(-not $script:cwHasNode) -ForEach $lbRows260 {
            Assert-LbMoney -Case $Case -Twin $Twin -Row $PSItem
            $row = $script:cwRows[$Case]
            $row.'Assessment Confidence' | Should -BeExactly $Confidence
            $row.'Assessment Category' | Should -BeExactly 'Business Premium Review'
            $rec = @($script:cwRecs[$Case])[0]
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Tier | Should -Be 2
            $rec.Priority | Should -Be 260
            $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'the base card stamps nothing, as on master'
            $script:cwTexts[$Case] | Should -Not -Match '(?i)\bunused\b|every user'
        }

        It '260 the zero and UNKNOWN cards carry no booking voice and no money label (the euro badge matches "Potential annual savings"), the figure of an UNKNOWN card is prose' -Skip:(-not $script:cwHasNode) -ForEach @('lb-260-plain-zero', 'lb-260-long-zero', 'lb-260-plain-unknown', 'lb-260-long-unknown', 'lb-260-plain-unknownother') {
            $script:cwTexts[$_] | Should -Not -Match 'Potential annual savings'
            $script:cwCards[$_] | Should -Not -Match 'Potential annual savings'
            @(Get-CwChips $script:cwCards[$_]).Count | Should -Be 0
            (@(Get-CwBullets $script:cwCards[$_]) -join ' | ') | Should -Not -Match '(?i)\bsaves\b|\bfrees?\b'
        }

        It '260 the booked arm on a synthetic price list (Business Premium priced so the pair saves 10.00 a month): the net, 37.20, is the badge, at Review, with the Netted sentence a bullet of its own' -Skip:(-not $script:cwHasNode) {
            $row = $script:cwRows['lb-260-synthetic-netted']
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $row.'Estimated Annual Savings (EUR)' | Should -Be 37.20d
            $script:cwRows['lb-260-synthetic-none'].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:cwRows['lb-260-synthetic-none'].'Estimated Annual Savings (EUR)' | Should -Be 120.00 -Because 'the twin books the whole pair'
            $row.'Assessment Confidence' | Should -BeExactly 'Review'
            @(Get-CwBullets $script:cwCards['lb-260-synthetic-netted']) | Should -Contain (Expand-LbToken '{Netted255}')
            $chips = @(Get-CwChips $script:cwCards['lb-260-synthetic-netted'])
            $chips.Count | Should -Be 1
            $chips[0] | Should -BeLike ('*' + (37.2d).ToString('N2', [cultureinfo]::InvariantCulture) + '*')
            Assert-LbWholeBullets 'lb-260-synthetic-netted'
        }
    }

    Context '255 -- the Microsoft 365 E3 to Office 365 E1 card, in the states the owner''s rules turn on' {
        It '255 <Case>: master''s Intune bullet is replaced by the evidence''s, and the twin''s other bullets stand word for word' -Skip:(-not $script:cwHasNode) -ForEach $lbRows255 {
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $expected = Get-LbExpectedBullets -Twin $twinBullets -Row $PSItem
            $got = @(Get-CwBullets $script:cwCards[$Case])
            $got.Count | Should -Be $expected.Count -Because "$Case renders: $($got -join ' | ')"
            for ($i = 0; $i -lt $expected.Count; $i++) { $got[$i] | Should -BeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $($expected.Count)" }
            $got.Count | Should -BeLessOrEqual $Limit -Because "$Case : $($got.Count) bullets against the declared limit $Limit (the twin renders $($twinBullets.Count))"
        }

        It '255 <Case>: every bullet is a whole sentence (a capital, a stop, 40 words at most) except the one the card already rendered over the bar' -Skip:(-not $script:cwHasNode) -ForEach $lbRows255 {
            foreach ($b in @(Get-CwBullets $script:cwCards[$Case])) {
                $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : $b"
                $b | Should -Match '[.!?]$' -Because "$Case : $b"
                if ($b -match 'Intune|App-protection|app-protection|downgrade would be worth') { (Measure-LbWords $b) | Should -BeLessOrEqual 40 -Because "$Case : the bullets this lane wrote are held to 40: $b" }
            }
        }

        It '255 <Case>: the callout is the twin''s, the badge and the money and claim fields are the owner''s (<Savings>), Review, Tier 2, Priority 255, the stamp follows the booking' -Skip:(-not $script:cwHasNode) -ForEach $lbRows255 {
            Assert-LbMoney -Case $Case -Twin $Twin -Row $PSItem
            $row = $script:cwRows[$Case]
            $row.'Assessment Confidence' | Should -BeExactly $Confidence
            $rec = @($script:cwRecs[$Case])[0]
            $rec.Tag | Should -BeExactly 'E3_TO_E1'
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Tier | Should -Be 2
            $rec.Priority | Should -Be 255
            if ($Savings -eq 'zero') { $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card that books nothing claims nothing' }
            else { (@($rec.Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'SPE_E3' }
            $script:cwTexts[$Case] | Should -Not -Match '(?i)\bunused\b|every user'
            $script:cwTexts[$Case] | Should -Not -BeLike '*without enrollment (MAM) was not assessed*' -Because 'the collector ran, so "not assessed" would be false'
        }

        It '255 the zero card (Intune Plan 1 priced above what the downgrade saves, a synthetic list): Savings 0, Review, no stamp, no badge, no booking voice, the reason in a bullet of its own' -Skip:(-not $script:cwHasNode) {
            $row = $script:cwRows['lb-255-synthetic-zero']
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
            $row.'Assessment Confidence' | Should -BeExactly 'Review'
            @(Get-CwChips $script:cwCards['lb-255-synthetic-zero']).Count | Should -Be 0
            $script:cwTexts['lb-255-synthetic-zero'] | Should -Not -Match 'Potential annual savings|\bsaves\b|\bfrees?\b|freeing'
            @(@(Get-CwBullets $script:cwCards['lb-255-synthetic-zero']) | Where-Object { $_ -like 'No Intune-enrolled devices were found for this account, but Intune app protection applies to it, and keeping that protection through Intune Plan 1*' }).Count | Should -Be 1
            @($script:cwRecs['lb-255-synthetic-zero'])[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            Assert-LbWholeBullets 'lb-255-synthetic-zero'
        }
    }

    Context '225 -- the zero-enrolled-devices card: the note follows the evidence, the offer waits for a review wherever app protection was not measured absent' {
        It '225 <Case>: the twin''s bullets with the note replaced (and the offer''s review clause dropped only where app protection was measured absent), every bullet whole' -Skip:(-not $script:cwHasNode) -ForEach $lbRows225 {
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $expected = Get-LbExpectedBullets -Twin $twinBullets -Row $PSItem
            $got = @(Get-CwBullets $script:cwCards[$Case])
            $got.Count | Should -Be $expected.Count -Because "$Case renders: $($got -join ' | ')"
            for ($i = 0; $i -lt $expected.Count; $i++) { $got[$i] | Should -BeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $($expected.Count)" }
            $got.Count | Should -Be $twinBullets.Count -Because 'the note is one sentence for one sentence: no bullet is added'
            $got.Count | Should -BeLessOrEqual 7
            foreach ($b in $got) {
                $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : $b"
                $b | Should -Match '[.!?]$' -Because "$Case : $b"
                # the EMS E5 suite sentence is the one bullet that was already over the bar on master (44 words); every bullet this lane wrote is within it
                if ($b -notlike 'Enterprise Mobility + Security E5 is a suite*') { (Measure-LbWords $b) | Should -BeLessOrEqual 40 -Because "$Case : $b" }
            }
            if (-not $Offer225) { $script:cwTexts[$Case] | Should -BeLike '*once app protection use is reviewed.*' -Because 'app protection was not measured absent, so the offer still waits for the review' }
            else { $script:cwTexts[$Case] | Should -Not -BeLike '*app protection use is reviewed*' -Because 'app protection was measured absent, so there is nothing to review' }
        }

        It '225 <Case>: nothing is booked or claimed (Savings 0 as a decimal, Tier 2, <Confidence>, Priority 225, no stamp), no chip, no callout of its own' -Skip:(-not $script:cwHasNode) -ForEach $lbRows225 {
            $row = $script:cwRows[$Case]
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
            $row.'Assessment Confidence' | Should -BeExactly $Confidence
            $rec = @($script:cwRecs[$Case])[0]
            $rec.Savings | Should -BeOfType ([decimal])
            $rec.Savings | Should -Be 0
            $rec.Tier | Should -Be 2
            $rec.Priority | Should -Be 225
            @($rec.Metadata.Keys).Count | Should -Be 0
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be @(Get-CwCallouts $script:cwCards[$Twin]).Count
            $script:cwTexts[$Case] | Should -Not -Match '(?i)entirely unused|appears unused|MDM/MAM'
        }
    }

    Context 'NOT RUN -- the existing cases are the cards master writes (the evidence changed nothing for a tenant the collector never saw)' {
        It 'the twins carry the NOT RUN sentences: 255''s three Intune sentences and 225''s note are the ones of master, word for word' -Skip:(-not $script:cwHasNode) {
            $script:cwTexts['la-255-nodev'] | Should -BeLike '*Intune app protection without enrollment (MAM) was not assessed.*'
            $script:cwTexts['la-255-dev'] | Should -BeLike '*so device management would need to be replaced (for example a standalone Intune Plan 1) before this downgrade.*'
            $script:cwTexts['la-255-unloaded'] | Should -BeLike '*The Intune device inventory could not be collected this run*'
            $script:cwTexts['la-225-std'] | Should -BeLike '*No Intune device management (MDM) was found, and Intune app protection without enrollment (MAM) was not assessed.*'
            foreach ($name in @('lb-260-plain-none', 'lb-260-long-none')) {
                $script:cwTexts[$name] | Should -Not -BeLike '*Intune app protection*' -Because 'a 260 card says nothing about app protection until the collector has run'
                $script:cwTexts[$name] | Should -BeLike '*No managed devices were found.*'
            }
        }
    }
}

# ---------------------------------------------------------------------------------------------------------------------------------------------------------
# Lane B (B2, round 2, 2026-11-03): scenario 256 (EXO_ONLY_DOWNGRADE) follows the same Intune app-protection rule as 255 and 260 whenever its downgrade removes Intune entitlement. Each case
# (lc-256-*, built in the file-level BeforeAll) is the REAL Evaluate output through Build-UserRow, rendered through the heatmap's EMITTED JavaScript in node, and compared with its TWIN: the same
# seat with no evidence key (lc-256-*-none, the card master writes). What this pins, per card:
#   * the card is the twin's bullets with the evidence's sentences AFTER them and nothing else moved -- each sentence a whole bullet of its own (a capital, a stop, 40 words at most), the count
#     measured (none is over the 7-bullet budget: the longest, an UNKNOWN card on a litigation hold or a -SkipEXO run, renders six);
#   * the euro badge: the twin's wherever the figure is unchanged; the NET figure where the Intune Plan 1 deduction is owed; NONE on a card that books nothing and quotes no figure (the zero card,
#     the no-price card) and none on an UNKNOWN card, whose comparison figure is prose with no label the badge matches;
#   * the callouts are the twin's, except the Plan 2 comparison of an unverified-Exchange card, which nets the same Intune cost as the primary figure (and is figure-free on an UNKNOWN card);
#   * the money and claim fields (Savings typed first, Confidence, the claim stamp): a card the evidence zeroes reserves no licence, master's own zero cards keep theirs;
#   * the seat that must not move: Office 365 E3 (no Intune in its own row) is the twin's, byte for byte;
#   * round 3 (2026-11-03): a source with no list price has no measured saving, so no card sets the cost of Intune Plan 1 against a worth (a COVERED account reads the figure-free sentence); master's own
#     figure-free review cards (a desktop activation, the activations report missing, Defender for Office 365 with no price) print no savings figure, so a COVERED account reads that sentence there too and
#     never "netted out of the savings figure"; and the Cloud PC prerequisite card, which books nothing and returns before the leg, follows the leg in its PROSE: the figure it quotes is the one after the
#     deduction, none where the deduction takes it all, and the evidence's sentence stands after the figure with "Review whether the Cloud PC is still required" still last.
# Needs node, like the other rendered-chain tests; without it the cases are skipped -- and the first test of this Describe FAILS rather than skips, so a missing node is never a pass.
# ---------------------------------------------------------------------------------------------------------------------------------------------------------
$lcRows256 = @(
    # the plain card: a Microsoft 365 E3 holder who shows email activity only, in every state of the evidence
    @{ Case = 'lc-256-e3-absent'; Twin = 'lc-256-e3-none'; Tail = @('{Absent}'); Chip = 'same'; Savings = 'same'; Confidence = 'Medium'; Stamp = 'SPE_E3'; Bullets = 3; Fig = 'e3' }
    @{ Case = 'lc-256-e3-notcovered'; Twin = 'lc-256-e3-none'; Tail = @('{NotCovered}'); Chip = 'same'; Savings = 'same'; Confidence = 'Medium'; Stamp = 'SPE_E3'; Bullets = 3; Fig = 'e3' }
    @{ Case = 'lc-256-e3-possible'; Twin = 'lc-256-e3-none'; Tail = @('{Possible256}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 3; Fig = 'e3' }
    @{ Case = 'lc-256-e3-covered'; Twin = 'lc-256-e3-none'; Tail = @('{Netted}'); Chip = 'net'; Savings = 'net'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 3; Fig = 'e3' }
    @{ Case = 'lc-256-e3-unknown'; Twin = 'lc-256-e3-none'; Tail = @('{UnknownScope1}', '{UnknownScope2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 5; Fig = 'e3' }
    @{ Case = 'lc-256-e3-unknownother'; Twin = 'lc-256-e3-none'; Tail = @('{UnknownOther1}', '{UnknownOther2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 5; Fig = 'e3' }
    # Owner 2026-11-07: an unresolved reach from an unfinished read is withheld like an UNKNOWN card on every route of 256
    @{ Case = 'lc-256-e3-unreach'; Twin = 'lc-256-e3-none'; Tail = @('{UnknownReach1}', '{UnknownReach2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 5; Fig = 'e3' }
    # Business Premium: the seat 260's rule never reached
    @{ Case = 'lc-256-spb-covered'; Twin = 'lc-256-spb-none'; Tail = @('{Netted}'); Chip = 'net'; Savings = 'net'; Confidence = 'Review'; Stamp = 'SPB'; Bullets = 3; Fig = 'spb' }
    @{ Case = 'lc-256-spb-unknown'; Twin = 'lc-256-spb-none'; Tail = @('{UnknownScope1}', '{UnknownScope2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 5; Fig = 'spb' }
    @{ Case = 'lc-256-spb-unreach'; Twin = 'lc-256-spb-none'; Tail = @('{UnknownReach1}', '{UnknownReach2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 5; Fig = 'spb' }
    # a -SkipEXO run: the Defender for Office 365 precaution, the unverified-Exchange note and the Plan 2 comparison (booking is zero on master already)
    @{ Case = 'lc-256-long-covered'; Twin = 'lc-256-long-none'; Tail = @('{Netted}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 4; Fig = 'long1'; Callouts = 'plan2net' }
    @{ Case = 'lc-256-long-unknown'; Twin = 'lc-256-long-none'; Tail = @('{UnknownScope1}', '{UnknownScope2}', '{Conditional}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = ''; Bullets = 6; Fig = 'long1'; Callouts = 'free' }
    @{ Case = 'lc-256-long-unreach'; Twin = 'lc-256-long-none'; Tail = @('{UnknownReach1}', '{UnknownReach2}', '{Conditional}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = ''; Bullets = 6; Fig = 'long1'; Callouts = 'free' }
    # a litigation hold: the Plan 2 route
    @{ Case = 'lc-256-hold-covered'; Twin = 'lc-256-hold-none'; Tail = @('{Netted}'); Chip = 'net'; Savings = 'net'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 4; Fig = 'hold' }
    @{ Case = 'lc-256-hold-unknown'; Twin = 'lc-256-hold-none'; Tail = @('{UnknownScope1}', '{UnknownScope2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 6; Fig = 'hold' }
    @{ Case = 'lc-256-hold-unreach'; Twin = 'lc-256-hold-none'; Tail = @('{UnknownReach1}', '{UnknownReach2}', '{Conditional}'); Chip = 'none'; Savings = 'zero'; Confidence = 'Review'; Stamp = ''; Bullets = 6; Fig = 'hold' }
    # a desktop activation: master's own review card (Savings 0, the holder's annual cost as its badge, the claim stamp it always had)
    @{ Case = 'lc-256-activ-covered'; Twin = 'lc-256-activ-none'; Tail = @('{NeedsPlan1}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 4; Fig = 'e3' }
    @{ Case = 'lc-256-activ-unknown'; Twin = 'lc-256-activ-none'; Tail = @('{UnknownScope1}', '{UnknownScope2}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 5; Fig = 'e3' }
    @{ Case = 'lc-256-activ-unreach'; Twin = 'lc-256-activ-none'; Tail = @('{UnknownReach1}', '{UnknownReach2}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 5; Fig = 'e3' }
    # an EMS co-holder: another licence keeps Intune, so nothing is deducted and nothing is withheld
    @{ Case = 'lc-256-ems-covered'; Twin = 'lc-256-ems-none'; Tail = @('{Survivor}'); Chip = 'same'; Savings = 'same'; Confidence = 'Medium'; Stamp = 'SPE_E3'; Bullets = 3; Fig = 'e3' }
    @{ Case = 'lc-256-ems-unknown'; Twin = 'lc-256-ems-none'; Tail = @('{UnknownSurvivor}'); Chip = 'same'; Savings = 'same'; Confidence = 'Medium'; Stamp = 'SPE_E3'; Bullets = 3; Fig = 'e3' }
    # round 3 (B2): master's other figure-free review cards -- the activations report missing, Defender for Office 365 with no list price: a COVERED account reads the figure-free sentence
    @{ Case = 'lc-256-noact-covered'; Twin = 'lc-256-noact-none'; Tail = @('{NeedsPlan1}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 4; Fig = 'e3' }
    @{ Case = 'lc-256-mdounp-covered'; Twin = 'lc-256-mdounp-none'; Tail = @('{NeedsPlan1}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'SPE_E3'; Bullets = 4; Fig = 'e3' }
    # round 3 (B1): a source with no list price (Microsoft 365 A3 for Faculty): master's review card (Savings 0, no annual cost to show, the claim stamp it has); no worth was measured, so no worth comparison
    @{ Case = 'lc-256-unpriced-covered'; Twin = 'lc-256-unpriced-none'; Tail = @('{NeedsPlan1}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'M365EDU_A3_FACULTY'; Bullets = 3; Fig = 'e3' }
    @{ Case = 'lc-256-unpriced-unknown'; Twin = 'lc-256-unpriced-none'; Tail = @('{UnknownScope1}', '{UnknownScope2}'); Chip = 'same'; Savings = 'same'; Confidence = 'Review'; Stamp = 'M365EDU_A3_FACULTY'; Bullets = 4; Fig = 'e3' }
)
# the seat the leg must not touch: Office 365 E3 holds no Intune in its own row, so the card is the twin's, in every state
$lcRowsStill256 = @(
    foreach ($lcSeat in @(@{ Key = 'ent'; Bullets = 2; Stamp = 'ENTERPRISEPACK' })) {
        foreach ($lcState in @('covered', 'unknown', 'unreach')) {
            @{ Case = "lc-256-$($lcSeat.Key)-$lcState"; Twin = "lc-256-$($lcSeat.Key)-none"; Bullets = $lcSeat.Bullets; Stamp = $lcSeat.Stamp }
        }
    }
)
# round 3 (B3): the Cloud PC prerequisite card books nothing and returns before the leg is applied, but its PROSE follows the leg. Rendered, the card is the twin's first three bullets, the figure bullet
# (kept, or the NET figure where the deduction is owed, or none), the evidence's sentence(s), and "Review whether the Cloud PC is still required ..." last.
$lcRowsCpc256 = @(
    @{ Case = 'lc-256-cpc-absent'; Twin = 'lc-256-cpc-none'; Figure = 'keep'; Tail = @('{Absent}'); Bullets = 6 }
    @{ Case = 'lc-256-cpc-possible'; Twin = 'lc-256-cpc-none'; Figure = 'keep'; Tail = @('{Possible256}'); Bullets = 6 }
    @{ Case = 'lc-256-cpc-covered'; Twin = 'lc-256-cpc-none'; Figure = 'net'; Tail = @('{Netted}'); Bullets = 6 }
    @{ Case = 'lc-256-cpc-unknown'; Twin = 'lc-256-cpc-none'; Figure = 'keep'; Tail = @('{UnknownScope1}', '{UnknownScope2}'); Bullets = 7 }
    @{ Case = 'lc-256-cpc-unreach'; Twin = 'lc-256-cpc-none'; Figure = 'keep'; Tail = @('{UnknownReach1}', '{UnknownReach2}'); Bullets = 7 }
    @{ Case = 'lc-256-cpcems-covered'; Twin = 'lc-256-cpcems-none'; Figure = 'keep'; Tail = @('{Survivor}'); Bullets = 6 }
)
Describe 'Lane B (B2, round 2, 2026-11-03) -- 256 says what the audit knows about Intune app protection, through the real dashboard chain' {
    BeforeAll {
        function script:Measure-LcWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
        $script:lcEur = [string]$script:cwEur
        function script:Get-LcPrice { param([string]$Sku) return (ConvertTo-StableDecimal (Get-SkuMonthlyPrice $Sku)) }
        $script:lcIntune = Get-LcPrice 'INTUNE_A'
        # The figures before and after the Intune Plan 1 deduction (the scenario rounds the annual figure to 2 places): E3 and Business Premium to Exchange Online (Plan 1), E3 to Plan 2 (a hold),
        # and the -SkipEXO card's two figures, each net of the Defender for Office 365 precaution (Plan 1 and the Plan 2 alternative).
        function script:New-LcFigure {
            param([decimal]$Monthly)
            return @{ Pre = [math]::Round($Monthly * 12, 2); Net = [math]::Round(($Monthly - $script:lcIntune) * 12, 2) }
        }
        $script:lcFig = @{
            e3    = New-LcFigure ((Get-LcPrice 'SPE_E3') - (Get-LcPrice 'EXCHANGESTANDARD'))
            spb   = New-LcFigure ((Get-LcPrice 'SPB') - (Get-LcPrice 'EXCHANGESTANDARD'))
            hold  = New-LcFigure ((Get-LcPrice 'SPE_E3') - (Get-LcPrice 'EXCHANGEENTERPRISE'))
            long1 = New-LcFigure ((Get-LcPrice 'SPE_E3') - (Get-LcPrice 'EXCHANGESTANDARD') - (Get-LcPrice 'ATP_ENTERPRISE'))
            long2 = New-LcFigure ((Get-LcPrice 'SPE_E3') - (Get-LcPrice 'EXCHANGEENTERPRISE') - (Get-LcPrice 'ATP_ENTERPRISE'))
        }
        # The sentences, as the contract words them (this file's own copy), as the dashboards render them (" -- " reads ", ").
        $script:lcTokens = @{
            Absent          = 'No Intune app protection or app configuration policy is configured in this tenant.'
            NotCovered      = 'Intune app protection policies exist in this tenant, but none is assigned to this account.'
            Possible256     = 'An Intune app protection policy exists in this tenant, and whether it applies to this account could not be determined, so confirm it before downgrading to Exchange Online (Plan 1), which does not include Intune.'
            Netted          = 'Intune app protection applies to this account, so this comparison keeps it through Intune Plan 1 ({E}{PRICE}/mo, netted out of the savings figure).'
            NeedsPlan1      = 'Intune app protection applies to this account, and keeping it after this downgrade would need Intune Plan 1 ({E}{PRICE}/mo).'
            UnknownScope1   = 'App-protection requirements could not be checked because the required permission has not been consented.'
            UnknownScope2   = 'Complete consent and rerun before acting on this downgrade.'
            UnknownOther1   = 'Intune app protection policies could not be read completely this run, so app-protection requirements could not be checked.'
            UnknownOther2   = 'Rerun before acting on this downgrade.'
            UnknownReach1   = 'Intune app protection policies exist in this tenant, but whether one applies to this account could not be established because their assignments or group members were only partly read.'
            UnknownReach2   = 'Rerun before acting on this downgrade.'
            Conditional     = 'Once app-protection requirements are checked and none applies, this downgrade would be worth about {E}{GROSS}/yr, shown for comparison only, not booked here.'
            Survivor        = 'Intune app protection applies to this account, and another license on this account keeps providing Intune after this downgrade.'
            UnknownSurvivor = 'Intune app protection policies could not be read this run, but another license on this account keeps providing Intune after this downgrade.'
        }
        function script:Expand-LcToken {
            param([string]$Token, [string]$Fig)
            $t = $script:lcTokens[$Token.Trim('{', '}')]
            if ($null -eq $t) { throw "no sentence for $Token" }
            return $t.Replace('{E}', $script:lcEur).Replace('{PRICE}', $script:lcIntune.ToString('N2', [cultureinfo]::InvariantCulture)).Replace('{GROSS}', $script:lcFig[$Fig].Pre.ToString('N2', [cultureinfo]::InvariantCulture))
        }
        function script:Assert-LcWholeBullets {
            param([string]$Name)
            $all = @(Get-CwBullets $script:cwCards[$Name])
            $all.Count | Should -BeGreaterThan 1 -Because "$Name : the card renders as a bullet list"
            foreach ($b in $all) {
                $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Name : a bullet opens on a capital: $b"
                $b | Should -Match '[.!?]$' -Because "$Name : a bullet is a whole sentence: $b"
                (Measure-LcWords $b) | Should -BeLessOrEqual 40 -Because "$Name : rendered bullet over 40 words: $b"
            }
        }
        # The callouts the card should carry: the twin's, except the Plan 2 comparison of the unverified-Exchange card.
        function script:Get-LcExpectedCallouts {
            param([string[]]$TwinCallouts, [string]$Mode)
            $want = [System.Collections.Generic.List[string]]::new()
            foreach ($callout in $TwinCallouts) { [void]$want.Add($callout) }
            switch ($Mode) {
                'plan2net' {
                    $want.Count | Should -Be 2
                    $one = $script:lcFig.long1; $two = $script:lcFig.long2
                    $want[1] = $want[1].Replace($script:lcEur + $two.Pre.ToString('N2', [cultureinfo]::InvariantCulture), $script:lcEur + $two.Net.ToString('N2', [cultureinfo]::InvariantCulture)).Replace($script:lcEur + $one.Pre.ToString('N2', [cultureinfo]::InvariantCulture), $script:lcEur + $one.Net.ToString('N2', [cultureinfo]::InvariantCulture))
                    $want[1] | Should -Not -BeExactly $TwinCallouts[1] -Because 'non-vacuity: both figures of the Plan 2 comparison move'
                }
                'free' {
                    $want.Count | Should -Be 2
                    $want[1] = 'Note: Exchange Online mailbox data is not available for this account, so hold, retention and archive status could not be verified.'
                }
            }
            return , $want.ToArray()
        }
        # The chips and the money fields of a case against its twin.
        function script:Assert-LcMoney {
            param([string]$Name, [string]$TwinName, [hashtable]$Spec)
            $gotChips = @(Get-CwChips $script:cwCards[$Name]); $twinChips = @(Get-CwChips $script:cwCards[$TwinName])
            $caseRow = $script:cwRows[$Name]; $twinRow = $script:cwRows[$TwinName]
            $cell = $caseRow.'Estimated Annual Savings (EUR)'
            $cell | Should -BeOfType ([decimal]) -Because "$Name : the savings cell is present and typed"
            switch ($Spec.Savings) {
                'same' { $cell | Should -Be $twinRow.'Estimated Annual Savings (EUR)'; $gotChips.Count | Should -Be $twinChips.Count; if ($twinChips.Count -gt 0) { $gotChips[0] | Should -BeExactly $twinChips[0] } }
                'net' {
                    $f = $script:lcFig[$Spec.Fig]
                    $cell | Should -Be $f.Net
                    $twinRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
                    $twinRow.'Estimated Annual Savings (EUR)' | Should -Be $f.Pre -Because 'non-vacuity: the twin books the figure before the deduction'
                    $gotChips.Count | Should -Be 1 -Because "$Name chips: $($gotChips -join ' | ')"
                    $gotChips[0] | Should -BeExactly $twinChips[0].Replace($f.Pre.ToString('N2', [cultureinfo]::InvariantCulture), $f.Net.ToString('N2', [cultureinfo]::InvariantCulture)) -Because 'the badge is the twin''s with the net figure'
                }
                'zero' { $cell | Should -Be 0; $gotChips.Count | Should -Be 0 -Because "$Name : a card that books nothing wears no euro badge" }
            }
            $got = @(Get-CwCallouts $script:cwCards[$Name]); $want = Get-LcExpectedCallouts -TwinCallouts @(Get-CwCallouts $script:cwCards[$TwinName]) -Mode $(if ($Spec.ContainsKey('Callouts')) { $Spec.Callouts } else { '' })
            $got.Count | Should -Be $want.Count
            for ($i = 0; $i -lt $want.Count; $i++) { $got[$i] | Should -BeExactly $want[$i] -Because "$Name : callout $($i + 1)" }
            $caseRow.'Assessment Tier' | Should -Be $twinRow.'Assessment Tier'
        }
    }

    It 'node is present, so no rendered-chain case of this Describe is skipped (a missing node fails here, it is never a pass)' {
        [bool](Get-Command node -ErrorAction SilentlyContinue) | Should -BeTrue -Because 'the cards below are rendered through the emitted dashboard JavaScript'
        foreach ($name in @($script:cwRows.Keys | Where-Object { $_ -like 'lc-256-*' })) { $script:cwCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        @($script:cwRows.Keys | Where-Object { $_ -like 'lc-256-*' }).Count | Should -Be 52 -Because 'the 256 cases (45 before the seven unresolved-reach cases of 2026-11-07): nothing dropped out of the build'
    }

    It 'the check can FAIL: a 45-word bullet is refused' -Skip:(-not $script:cwHasNode) {
        { Assert-LcWholeBullets 'syn-long-bullet' } | Should -Throw -Because 'a first bullet of 45 words is over the bar'
    }

    Context 'the twins carry master''s cards (the evidence changed nothing for a tenant the collector never saw)' {
        It '<Name>: no sentence about app protection, and the money sentence of master''s card' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Name = 'lc-256-e3-none'; Savings = 'Potential annual savings' }
            @{ Name = 'lc-256-spb-none'; Savings = 'Potential annual savings' }
            @{ Name = 'lc-256-hold-none'; Savings = 'Potential annual savings' }
            @{ Name = 'lc-256-ems-none'; Savings = 'Potential annual savings' }
            @{ Name = 'lc-256-activ-none'; Savings = 'Annual cost' }
            @{ Name = 'lc-256-long-none'; Savings = 'Potential annual savings' }
            @{ Name = 'lc-256-cpc-none'; Savings = '' }
            @{ Name = 'lc-256-cpcems-none'; Savings = '' }
            @{ Name = 'lc-256-ent-none'; Savings = 'Potential annual savings' }
            @{ Name = 'lc-256-unpriced-none'; Savings = '' }
            @{ Name = 'lc-256-noact-none'; Savings = 'Annual cost' }
            @{ Name = 'lc-256-mdounp-none'; Savings = 'Annual cost' }
        ) {
            $script:cwTexts[$Name] | Should -Not -Match '(?i)app.protection|Intune Plan 1|keeps providing Intune'
            if ($Savings) { $script:cwTexts[$Name] | Should -BeLike ('*' + $Savings + ': *') }
        }
    }

    Context '256 -- the card in every state of the evidence' {
        It '256 <Case>: the twin''s bullets with the evidence''s sentences after them, every bullet whole and within 40 words, the count measured and inside the 7-bullet budget' -Skip:(-not $script:cwHasNode) -ForEach $lcRows256 {
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $wantBullets = [System.Collections.Generic.List[string]]::new()
            foreach ($b in $twinBullets) { [void]$wantBullets.Add($b) }
            foreach ($t in $Tail) { [void]$wantBullets.Add((Expand-LcToken $t $Fig)) }
            $gotBullets = @(Get-CwBullets $script:cwCards[$Case])
            $gotBullets.Count | Should -Be $wantBullets.Count -Because "$Case renders: $($gotBullets -join ' | ')"
            for ($i = 0; $i -lt $wantBullets.Count; $i++) { $gotBullets[$i] | Should -BeExactly $wantBullets[$i] -Because "$Case : bullet $($i + 1) of $($wantBullets.Count)" }
            Assert-LcWholeBullets $Case
            $gotBullets.Count | Should -Be $Bullets -Because "$Case : the measured count (the twin renders $($twinBullets.Count))"
            $gotBullets.Count | Should -BeLessOrEqual 7
        }

        It '256 <Case>: the badge, the callouts and the money and claim fields are the owner''s: Savings (typed, then the value) <Savings>, <Confidence>, Tier 2, Priority 256, the stamp follows the booking' -Skip:(-not $script:cwHasNode) -ForEach $lcRows256 {
            Assert-LcMoney -Name $Case -TwinName $Twin -Spec $PSItem
            $gotRow = $script:cwRows[$Case]
            $gotRow.'Assessment Confidence' | Should -BeExactly $Confidence
            $gotRow.'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade'
            $gotRec = @($script:cwRecs[$Case])[0]
            $gotRec.Tag | Should -BeExactly 'EXO_ONLY_DOWNGRADE'
            $gotRec.Savings | Should -BeOfType ([decimal])
            $gotRec.Tier | Should -Be 2
            $gotRec.Priority | Should -Be 256
            if ($Stamp) { (@($gotRec.Metadata.FlaggedSkus) -join '|') | Should -BeExactly $Stamp } else { $gotRec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card the evidence zeroes reserves no licence' }
            $script:cwTexts[$Case] | Should -Not -BeLike '*was not assessed*' -Because 'the collector ran, so "not assessed" would be false'
        }

        It '256 <Case>: a card that books nothing from the evidence carries no booking voice and no money label (the euro badge matches "Potential annual savings")' -Skip:(-not $script:cwHasNode) -ForEach @(
            @{ Case = 'lc-256-e3-unknown' }, @{ Case = 'lc-256-e3-unknownother' }, @{ Case = 'lc-256-spb-unknown' }, @{ Case = 'lc-256-hold-unknown' }, @{ Case = 'lc-256-long-unknown' }
        ) {
            $script:cwTexts[$Case] | Should -Not -Match 'Potential annual savings'
            $script:cwCards[$Case] | Should -Not -Match 'Potential annual savings'
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            (@(Get-CwBullets $script:cwCards[$Case]) -join ' | ') | Should -Not -Match '(?i)\bsaves\b|\bfrees?\b'
            @(@(Get-CwBullets $script:cwCards[$Case]) | Where-Object { $_ -like 'Once app-protection requirements are checked and none applies, this downgrade would be worth about*/yr, shown for comparison only, not booked here.' }).Count | Should -Be 1 -Because 'the comparison figure is one bullet of its own'
        }
    }

    Context '256 -- the seats the leg must not touch' {
        It '256 <Case>: the card is the twin''s, bullet for bullet, badge for badge, callout for callout and word for word' -Skip:(-not $script:cwHasNode) -ForEach $lcRowsStill256 {
            $script:cwTexts[$Case] | Should -BeExactly $script:cwTexts[$Twin]
            $script:cwCards[$Case] | Should -BeExactly $script:cwCards[$Twin]
            @(Get-CwBullets $script:cwCards[$Case]).Count | Should -Be $Bullets
            $gotRow = $script:cwRows[$Case]
            $gotRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $gotRow.'Estimated Annual Savings (EUR)' | Should -Be $script:cwRows[$Twin].'Estimated Annual Savings (EUR)'
            $gotRow.'Assessment Confidence' | Should -BeExactly $script:cwRows[$Twin].'Assessment Confidence'
            $gotRec = @($script:cwRecs[$Case])[0]
            (@($gotRec.Metadata.FlaggedSkus) -join '|') | Should -BeExactly $Stamp
        }
    }

    Context '256 -- the Cloud PC prerequisite card follows the leg in its prose and nowhere else (round 3, B3)' {
        It 'the twin is master''s card: five bullets, the figure sentence fourth and "Review whether the Cloud PC is still required" last' -Skip:(-not $script:cwHasNode) {
            $twin = @(Get-CwBullets $script:cwCards['lc-256-cpc-none'])
            $twin.Count | Should -Be 5
            $twin[3] | Should -BeExactly ('If the Cloud PC dependency is ruled out, the change could free approximately ' + $script:lcEur + $script:lcFig.e3.Pre.ToString('N2', [cultureinfo]::InvariantCulture) + '/yr.')
            $twin[4] | Should -BeLike 'Review whether the Cloud PC is still required, or whether its prerequisites would be sourced separately.'
            @(Get-CwChips $script:cwCards['lc-256-cpc-none']).Count | Should -Be 0
        }

        It '256 <Case>: the twin''s bullets, the figure (<Figure>), the evidence''s sentence(s), then "Review whether ..." last; every bullet whole and within 40 words, <Bullets> bullets in the 7-bullet budget' -Skip:(-not $script:cwHasNode) -ForEach $lcRowsCpc256 {
            $twinBullets = @(Get-CwBullets $script:cwCards[$Twin])
            $twinBullets.Count | Should -Be 5 -Because 'non-vacuity: the twin is master''s five-bullet card'
            $figureBullet = switch ($Figure) {
                'keep' { $twinBullets[3] }
                'net' {
                    $f = $script:lcFig.e3
                    $twinBullets[3] | Should -BeLike ('*' + $f.Pre.ToString('N2', [cultureinfo]::InvariantCulture) + '/yr.') -Because 'non-vacuity: the twin quotes the figure before the deduction'
                    $twinBullets[3].Replace($f.Pre.ToString('N2', [cultureinfo]::InvariantCulture), $f.Net.ToString('N2', [cultureinfo]::InvariantCulture))
                }
            }
            $want = [System.Collections.Generic.List[string]]::new()
            foreach ($b in $twinBullets[0..2]) { [void]$want.Add($b) }
            [void]$want.Add($figureBullet)
            foreach ($t in $Tail) { [void]$want.Add((Expand-LcToken $t 'e3')) }
            [void]$want.Add($twinBullets[4])
            $got = @(Get-CwBullets $script:cwCards[$Case])
            $got.Count | Should -Be $want.Count -Because "$Case renders: $($got -join ' | ')"
            for ($i = 0; $i -lt $want.Count; $i++) { $got[$i] | Should -BeExactly $want[$i] -Because "$Case : bullet $($i + 1) of $($want.Count)" }
            $got.Count | Should -Be $Bullets -Because "$Case : the measured count (the twin renders $($twinBullets.Count))"
            $got.Count | Should -BeLessOrEqual 7
            $got[-1] | Should -BeLike 'Review whether the Cloud PC is still required*' -Because 'the closing action stays last'
            Assert-LcWholeBullets $Case
            if ($Figure -eq 'net') {
                $script:cwTexts[$Case] | Should -Not -BeLike ('*' + $script:lcFig.e3.Pre.ToString('N2', [cultureinfo]::InvariantCulture) + '*') -Because 'a figure quoted for a COVERED account is the figure after the deduction'
            }
        }

        It '256 <Case>: the blocker''s money and claim fields are untouched: Savings 0 (typed first), Review, Tier 2, the stamp master gives it, no badge, no callout' -Skip:(-not $script:cwHasNode) -ForEach $lcRowsCpc256 {
            Assert-LcMoney -Name $Case -TwinName $Twin -Spec @{ Savings = 'same'; Fig = 'e3' }
            $gotRow = $script:cwRows[$Case]
            $gotRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $gotRow.'Estimated Annual Savings (EUR)' | Should -Be 0
            $gotRow.'Assessment Confidence' | Should -BeExactly 'Review'
            @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
            @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0
            $gotRec = @($script:cwRecs[$Case])[0]
            $gotRec.Savings | Should -BeOfType ([decimal])
            $gotRec.Savings | Should -Be 0
            $gotRec.Tier | Should -Be 2
            (@($gotRec.Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'SPE_E3'
        }
    }

    Context '256 -- the cards the shipped price list cannot reach (a synthetic list for Intune Plan 1)' {
        It 'the deduction takes the whole saving (Intune Plan 1 at 100.00): Savings 0 at Review, no stamp, no badge and no "Annual cost", no booking voice, the reason a bullet of its own' -Skip:(-not $script:cwHasNode) {
            $holder = (Get-LcPrice 'SPE_E3').ToString('N2', [cultureinfo]::InvariantCulture)
            $reason = 'Intune app protection applies to this account, and keeping it through Intune Plan 1 (' + $script:lcEur + ([decimal]100).ToString('N2', [cultureinfo]::InvariantCulture) + '/mo) would cost at least as much as this downgrade would be worth.'
            $gotRow = $script:cwRows['lc-256-synthetic-zero']
            $gotRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $gotRow.'Estimated Annual Savings (EUR)' | Should -Be 0
            $gotRow.'Assessment Confidence' | Should -BeExactly 'Review'
            $wantBullets = @(
                "Holds Microsoft 365 E3 ($($script:lcEur)$holder/mo) but shows activity in email only (20 emails in the reporting period).",
                'A standalone Exchange Online (Plan 1) may be worth reviewing.',
                $reason
            )
            $gotBullets = @(Get-CwBullets $script:cwCards['lc-256-synthetic-zero'])
            $gotBullets.Count | Should -Be $wantBullets.Count -Because ($gotBullets -join ' | ')
            for ($i = 0; $i -lt $wantBullets.Count; $i++) { $gotBullets[$i] | Should -BeExactly $wantBullets[$i] -Because "bullet $($i + 1)" }
            @(Get-CwChips $script:cwCards['lc-256-synthetic-zero']).Count | Should -Be 0
            $script:cwTexts['lc-256-synthetic-zero'] | Should -Not -Match 'Potential annual savings|Annual cost|(?i)\bsaves\b|\bfrees?\b|\bfreeing\b'
            @($script:cwRecs['lc-256-synthetic-zero'])[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            Assert-LcWholeBullets 'lc-256-synthetic-zero'
        }

        It 'the same on an unverified-Exchange run: the Defender for Office 365 precaution says what it was netted out of (not "the figure"), the callouts are master''s figure-free ones, and the card is four bullets' -Skip:(-not $script:cwHasNode) {
            $bullets = @(Get-CwBullets $script:cwCards['lc-256-synthetic-zero-long'])
            $bullets.Count | Should -Be 4
            $bullets[2] | Should -BeExactly 'Defender for Office 365 coverage could not be verified this run (Exchange Online mailbox data is not available for this account), so its replacement cost has been netted out of what this downgrade would be worth as a precaution.'
            $bullets[3] | Should -BeLike 'Intune app protection applies to this account, and keeping it through Intune Plan 1 (*/mo) would cost at least as much as this downgrade would be worth.'
            @(Get-CwChips $script:cwCards['lc-256-synthetic-zero-long']).Count | Should -Be 0
            $callouts = @(Get-CwCallouts $script:cwCards['lc-256-synthetic-zero-long'])
            $callouts.Count | Should -Be 2
            $callouts[1] | Should -BeExactly 'Note: Exchange Online mailbox data is not available for this account, so hold, retention and archive status could not be verified.'
            $script:cwRows['lc-256-synthetic-zero-long'].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:cwRows['lc-256-synthetic-zero-long'].'Estimated Annual Savings (EUR)' | Should -Be 0
            (Measure-LcWords $bullets[2]) | Should -BeLessOrEqual 40
            $script:cwTexts['lc-256-synthetic-zero-long'] | Should -Not -Match 'Potential annual savings|Annual cost'
            Assert-LcWholeBullets 'lc-256-synthetic-zero-long'
        }

        It 'Intune Plan 1 has no list price: Savings 0 at Review, no stamp, no badge, the reason a bullet of its own' -Skip:(-not $script:cwHasNode) {
            $bullets = @(Get-CwBullets $script:cwCards['lc-256-synthetic-noprice'])
            $bullets.Count | Should -Be 3
            $bullets[2] | Should -BeExactly 'Intune app protection applies to this account, but Intune Plan 1 has no list price on file, so the cost of keeping it could not be netted and no saving is counted.'
            @(Get-CwChips $script:cwCards['lc-256-synthetic-noprice']).Count | Should -Be 0
            $script:cwRows['lc-256-synthetic-noprice'].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:cwRows['lc-256-synthetic-noprice'].'Estimated Annual Savings (EUR)' | Should -Be 0
            $script:cwRows['lc-256-synthetic-noprice'].'Assessment Confidence' | Should -BeExactly 'Review'
            @($script:cwRecs['lc-256-synthetic-noprice'])[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
            $script:cwTexts['lc-256-synthetic-noprice'] | Should -Not -Match 'Potential annual savings|Annual cost'
            Assert-LcWholeBullets 'lc-256-synthetic-noprice'
        }

        It 'the Plan 2 comparison nets the same Intune cost, and a Plan 2 figure the deduction consumes is never quoted (Business Premium, Intune Plan 1 at 12.00, an unverified-Exchange run)' -Skip:(-not $script:cwHasNode) {
            $callouts = @(Get-CwCallouts $script:cwCards['lc-256-synthetic-consumed'])
            $callouts.Count | Should -Be 2
            $callouts[1] | Should -BeLike '*downgrading to Exchange Online Plan 2 instead may not be worthwhile at this price difference*'
            $callouts[1] | Should -Not -Match ([regex]::Escape($script:lcEur)) -Because 'the callout quotes no Plan 2 figure'
            @(Get-CwBullets $script:cwCards['lc-256-synthetic-consumed']) | Should -Contain ('Intune app protection applies to this account, so this comparison keeps it through Intune Plan 1 (' + $script:lcEur + ([decimal]12).ToString('N2', [cultureinfo]::InvariantCulture) + '/mo, netted out of the savings figure).')
            $script:cwRows['lc-256-synthetic-consumed'].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:cwRows['lc-256-synthetic-consumed'].'Estimated Annual Savings (EUR)' | Should -Be 0 -Because 'the unverified run books nothing, as on master'
            Assert-LcWholeBullets 'lc-256-synthetic-consumed'
        }

        It 'the Cloud PC card when the deduction takes the whole saving (Intune Plan 1 at 100.00): no figure sentence, the reason in its place, "Review whether ..." still last' -Skip:(-not $script:cwHasNode) {
            $twin = @(Get-CwBullets $script:cwCards['lc-256-cpc-none'])
            $got = @(Get-CwBullets $script:cwCards['lc-256-cpc-zero'])
            $want = @($twin[0], $twin[1], $twin[2], ('Intune app protection applies to this account, and keeping it through Intune Plan 1 (' + $script:lcEur + ([decimal]100).ToString('N2', [cultureinfo]::InvariantCulture) + '/mo) would cost at least as much as this downgrade would be worth.'), $twin[4])
            $got.Count | Should -Be $want.Count -Because ($got -join ' | ')
            for ($i = 0; $i -lt $want.Count; $i++) { $got[$i] | Should -BeExactly $want[$i] -Because "bullet $($i + 1)" }
            $script:cwTexts['lc-256-cpc-zero'] | Should -Not -Match 'could free approximately|Potential annual savings|Annual cost'
            @(Get-CwChips $script:cwCards['lc-256-cpc-zero']).Count | Should -Be 0
            $script:cwRows['lc-256-cpc-zero'].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:cwRows['lc-256-cpc-zero'].'Estimated Annual Savings (EUR)' | Should -Be 0
            $script:cwRows['lc-256-cpc-zero'].'Assessment Confidence' | Should -BeExactly 'Review'
            (@(@($script:cwRecs['lc-256-cpc-zero'])[0].Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'SPE_E3' -Because 'master''s blocker keeps the stamp it has'
            Assert-LcWholeBullets 'lc-256-cpc-zero'
        }

        It 'the Cloud PC card when Intune Plan 1 has no list price: no figure sentence, the reason in its place, "Review whether ..." still last' -Skip:(-not $script:cwHasNode) {
            $twin = @(Get-CwBullets $script:cwCards['lc-256-cpc-none'])
            $got = @(Get-CwBullets $script:cwCards['lc-256-cpc-noprice'])
            $want = @($twin[0], $twin[1], $twin[2], 'Intune app protection applies to this account, but Intune Plan 1 has no list price on file, so the cost of keeping it could not be netted and no saving is counted.', $twin[4])
            $got.Count | Should -Be $want.Count -Because ($got -join ' | ')
            for ($i = 0; $i -lt $want.Count; $i++) { $got[$i] | Should -BeExactly $want[$i] -Because "bullet $($i + 1)" }
            $script:cwTexts['lc-256-cpc-noprice'] | Should -Not -Match 'could free approximately|Potential annual savings|Annual cost'
            @(Get-CwChips $script:cwCards['lc-256-cpc-noprice']).Count | Should -Be 0
            $script:cwRows['lc-256-cpc-noprice'].'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $script:cwRows['lc-256-cpc-noprice'].'Estimated Annual Savings (EUR)' | Should -Be 0
            (@(@($script:cwRecs['lc-256-cpc-noprice'])[0].Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'SPE_E3'
            Assert-LcWholeBullets 'lc-256-cpc-noprice'
        }
    }

    Context '256 -- round 3 measured: the longest bullet and the longest card of every 256 case stay inside the bars (40 words, 7 bullets)' {
        It 'every lc-256 case renders at most 7 bullets, none over 40 words (the longest card is the UNKNOWN Cloud PC card at seven)' -Skip:(-not $script:cwHasNode) {
            $mostBullets = 0; $mostWords = 0
            foreach ($name in @($script:cwRows.Keys | Where-Object { $_ -like 'lc-256-*' })) {
                $all = @(Get-CwBullets $script:cwCards[$name])
                $all.Count | Should -BeLessOrEqual 7 -Because "$name : $($all.Count) bullets"
                if ($all.Count -gt $mostBullets) { $mostBullets = $all.Count }
                foreach ($b in $all) { $w = Measure-LcWords $b; if ($w -gt $mostWords) { $mostWords = $w }; $w | Should -BeLessOrEqual 40 -Because "$name : $b" }
            }
            $mostBullets | Should -Be 7 -Because 'non-vacuity: the UNKNOWN Cloud PC card is at the budget'
            $mostWords | Should -BeGreaterThan 30 -Because 'non-vacuity: the sweep reaches the long bullets'
        }
    }
}

# =====================================================================================================================
# Lane D (2026-11-03), D3 part 3 -- the cards a licence's per-window grace holds back, through the REAL dashboard chain
#
# A licence whose OWN assignment state changed less than its arm's window ago is held back: 095 (four arms), 176 and 178 keep the card
# visible at Savings 0, Review, Tier 2, in the conditional voice, and say when the licence's state last changed, that this is not necessarily
# the first assignment, and when to look again (Get-LicenseGraceDeferralText). 178 can also book a card for the legs that remain and say why
# the others are not in the figure. These Its render those cards the way the dashboard does (the real scenario, the real Build-UserRow, the
# emitted page's cleanBody / extractAmount / formatRec in node) and pin what a reader sees:
#   * the card is there at Savings 0 with no euro chip (a conditional figure in prose is never a chip), every bullet is a whole sentence
#     (capital, full stop, 40 words at most), and the bullets are exactly these, in this order: the arm's lead, the measurement caveats the
#     booked card of the arm carries (each a bullet of its own), the activity note, the three deferral sentences, and on 178's fully deferred
#     card the sentence naming the other held-back licences;
#   * the days held and the days left are the card's own metadata, in the words of the card;
#   * the conditional figure ("would free about ...") is the licence's yearly price (the sum of the held-back legs on 178);
#   * no booking voice anywhere: no "saves", "Potential annual savings", "Annual cost:", "Option 1", "Option 2", "candidate for reclaim";
#   * 178's partly deferred card: the chip is the figure of the legs that book, each held-back leg is two bullets of its own (when its state
#     changed, and that it is not counted), the one closing sentence about what the dates are is on the card exactly once, the advice names only
#     what books, and there is no "keeping the ..." alternative.
# THE STRICT RULE APPLIES: no bullet of these cards opens on It, Its, They, Their, This, That, These or Those (each rendered bullet stands alone, the
# PR #107 and #200 class). The first deferral sentence opens "The license's assignment state ..." (095 and 176, a card about one licence) or "The <name>
# license's ..." (178), the second "The change is the most recent one ...", and a held-back leg's second sentence on 178 names the licence ("The Power BI Pro
# license is not counted ..."). A leg held back WITH the add-on gets a sentence of its own, not the "also changed state" one.
# Without node the Its are skipped like the rest of this file; the first It of this Describe is not skipped and fails when node is absent, so a
# skip is never read as a rendered pass.
# =====================================================================================================================

# The three deferral sentences as the dashboard renders them (cleanBody turns " -- " into ", "), with {E} for the euro sign and {amt} for the quoted amount.
function New-GdDeferral {
    param([int]$Held, [int]$Remaining, [string]$Phrase, [string]$Subject, [string]$Assigned)
    $ago = if ($Held -eq 0) { 'less than a day ago' } elseif ($Held -eq 1) { '1 day ago' } else { "$Held days ago" }
    $left = if ($Remaining -eq 1) { '1 day' } else { "$Remaining days" }
    return @(
        "$Subject's assignment state last changed $ago, so it may not yet have been held for $Phrase."
        "The change is the most recent one to the assignment, which is not necessarily when the $Assigned was first assigned."
        "No saving is counted yet, consider reviewing it again in $left, and if it is still unused then, removing it would free about {E}{amt}/yr."
    )
}
# One deferred card's row: the bullets the dashboard renders, in order.
function New-GdRow {
    param(
        [string]$Case, [string]$Ctl, [string]$Tag, [int]$Held, [int]$Remaining, [int]$Window, [string[]]$Parts, [string]$Lead,
        [string[]]$Mid = @(), [string]$Notes = '', [string[]]$Tail = @(), [string]$Subject = 'The license', [string]$Assigned = 'license', [string]$Phrase, [string[]]$Others = @()
    )
    $bullets = @($Lead) + $Mid + @(if ($Notes) { $Notes }) + $Tail + (New-GdDeferral -Held $Held -Remaining $Remaining -Phrase $Phrase -Subject $Subject -Assigned $Assigned) + $Others
    return @{ Case = $Case; Ctl = $Ctl; Tag = $Tag; Held = $Held; Remaining = $Remaining; Window = $Window; Parts = $Parts; Bullets = [string[]]$bullets; Mid = [string[]]$Mid; Tail = [string[]]$Tail; Subject = $Subject }
}
$gdMail = 'User is active elsewhere: 120 emails.'
$gdTeams = 'User is active elsewhere: 120 emails, 45 Teams actions.'
$gdReportPhrase = 'the whole 90-day window this check reads'
$gdLogPhrase = 'the whole 27-day activity log window this check reads'
$gdActivationPhrase = 'the 30 days this check allows before it reads a missing activation as unused'
$gdTpFeatures = 'Premium features are organizer-driven.'
$gdTpFeaturesAtt = 'Premium features are largely organizer-driven, though some (live-translated captions, personalized timeline markers) are available to attendees.'
$gdTpAttendee = 'Attendee-level usage cannot be confirmed with the reports this tool collects, verify before removing.'
$gdActivationWeb = 'Web-app usage cannot be independently verified with the reports this tool collects, confirm before removing.'
$gdAcCalls = 'The user does place phone calls (3 calling-plan/PSTN calls in the window), but phone calls do not use Audio Conferencing, only meeting dial-in does, and none was recorded.'
$gdPpuLicense = 'The Power BI Premium Per User license'
$gdAddOn = 'The Premium Per User add-on'
$gdRows = @(
    New-GdRow -Case 'gd-tp' -Ctl 'gd-tp-ctl' -Tag 'INACTIVE_ADDON' -Held 5 -Remaining 85 -Window 90 -Parts @('Microsoft_Teams_Premium') -Lead 'Add-on license assigned but organized 0 meetings in the last 90 days.' -Mid @($gdTpFeatures) -Notes $gdMail -Phrase $gdReportPhrase
    New-GdRow -Case 'gd-tp-att' -Ctl 'gd-tp-att-ctl' -Tag 'INACTIVE_ADDON' -Held 5 -Remaining 85 -Window 90 -Parts @('Microsoft_Teams_Premium') -Lead 'Add-on license assigned but organized 0 meetings in the last 90 days.' -Mid @($gdTpFeaturesAtt) -Notes $gdTeams -Tail @($gdTpAttendee) -Phrase $gdReportPhrase
    New-GdRow -Case 'gd-ac' -Ctl 'gd-ac-ctl' -Tag 'INACTIVE_ADDON' -Held 50 -Remaining 10 -Window 60 -Parts @('MCOMEETADV') -Lead 'Microsoft 365 Audio Conferencing add-on assigned, but the PSTN call log (conference dial-in/out rows included) records no Audio Conferencing dial-in in the last 60 days.' -Notes $gdMail -Phrase 'the whole 60-day call log window this check reads'
    New-GdRow -Case 'gd-ac-calls' -Ctl 'gd-ac-calls-ctl' -Tag 'INACTIVE_ADDON' -Held 50 -Remaining 10 -Window 60 -Parts @('MCOMEETADV') -Lead 'Microsoft 365 Audio Conferencing add-on assigned, but the PSTN call log (conference dial-in/out rows included) records no Audio Conferencing dial-in in the last 60 days.' -Mid @($gdAcCalls) -Notes $gdMail -Phrase 'the whole 60-day call log window this check reads'
    New-GdRow -Case 'gd-visio' -Ctl 'gd-visio-ctl' -Tag 'INACTIVE_ADDON' -Held 12 -Remaining 18 -Window 30 -Parts @('VISIOCLIENT') -Lead 'Add-on license assigned but no Visio desktop activation detected.' -Mid @($gdActivationWeb) -Notes $gdTeams -Phrase $gdActivationPhrase
    New-GdRow -Case 'gd-project' -Ctl 'gd-project-ctl' -Tag 'INACTIVE_ADDON' -Held 12 -Remaining 18 -Window 30 -Parts @('PROJECTPROFESSIONAL') -Lead 'Add-on license assigned but no Project desktop activation detected.' -Mid @($gdActivationWeb) -Notes $gdTeams -Phrase $gdActivationPhrase
    New-GdRow -Case 'gd-visioweb' -Ctl 'gd-visioweb-ctl' -Tag 'INACTIVE_ADDON' -Held 5 -Remaining 85 -Window 90 -Parts @('VISIOONLINE_PLAN1') -Lead 'Add-on license assigned but no app/SharePoint activity detected.' -Mid @('Visio web app usage is not captured by the reports this tool collects, verify before removing.') -Notes $gdTeams -Phrase $gdReportPhrase
    New-GdRow -Case 'gd-projess' -Ctl 'gd-projess-ctl' -Tag 'INACTIVE_ADDON' -Held 5 -Remaining 85 -Window 90 -Parts @('PROJECTESSENTIALS') -Lead 'Add-on license assigned but no app/SharePoint activity detected.' -Mid @('Project Online web app usage is not captured by the reports this tool collects, verify before removing.') -Notes $gdTeams -Phrase $gdReportPhrase
    New-GdRow -Case 'gd-pbi095' -Ctl 'gd-pbi095-ctl' -Tag 'INACTIVE_ADDON' -Held 5 -Remaining 85 -Window 90 -Parts @('POWER_BI_PRO') -Lead 'Add-on license assigned but no app/SharePoint activity detected.' -Mid @('Power BI Service usage is not captured by the reports this tool collects, verify in the Power BI admin usage metrics before removing.') -Notes $gdTeams -Phrase $gdReportPhrase
    New-GdRow -Case 'gd-176' -Ctl 'gd-176-ctl' -Tag 'PBI_SHELFWARE' -Held 5 -Remaining 22 -Window 27 -Parts @('POWER_BI_PRO') -Lead 'No Power BI activity was recorded for this account in the last 27 days.' -Phrase $gdLogPhrase
    New-GdRow -Case 'gd-178-one' -Ctl 'gd-178-one-ctl' -Tag 'PBI_PPU_SHELFWARE' -Held 5 -Remaining 22 -Window 27 -Parts @('PBI_PREMIUM_PER_USER') -Lead 'No Power BI activity was recorded for this account in the last 27 days.' -Subject $gdPpuLicense -Phrase $gdLogPhrase
    New-GdRow -Case 'gd-178-all' -Ctl 'gd-178-all-ctl' -Tag 'PBI_PPU_SHELFWARE' -Held 3 -Remaining 24 -Window 27 -Parts @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Lead 'No Power BI activity was recorded for this account in the last 27 days.' -Subject $gdAddOn -Assigned 'add-on' -Phrase $gdLogPhrase `
        -Others @('The Power BI Premium Per User license and the Power BI Pro license also changed state within the last 27 days, so they are held back too and their cost is included in that amount.')
    New-GdRow -Case 'gd-178-addon' -Ctl '' -Tag 'PBI_PPU_SHELFWARE' -Held 4 -Remaining 23 -Window 27 -Parts @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Lead 'No Power BI activity was recorded for this account in the last 27 days.' -Subject $gdAddOn -Assigned 'add-on' -Phrase $gdLogPhrase `
        -Others @('The Power BI Pro license also changed state within the last 27 days, so it is held back too and its cost is included in that amount.')
    New-GdRow -Case 'gd-178-with1' -Ctl '' -Tag 'PBI_PPU_SHELFWARE' -Held 5 -Remaining 22 -Window 27 -Parts @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Lead 'No Power BI activity was recorded for this account in the last 27 days.' -Subject $gdAddOn -Assigned 'add-on' -Phrase $gdLogPhrase `
        -Others @('The Power BI Pro license is held back too, because the Premium Per User add-on needs it underneath, its cost is included in that amount.')
    New-GdRow -Case 'gd-178-with2' -Ctl '' -Tag 'PBI_PPU_SHELFWARE' -Held 5 -Remaining 22 -Window 27 -Parts @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Lead 'No Power BI activity was recorded for this account in the last 27 days.' -Subject $gdAddOn -Assigned 'add-on' -Phrase $gdLogPhrase `
        -Others @('The Power BI Premium Per User license and the Power BI Pro license are held back too, because the Premium Per User add-on needs a license that includes Power BI Pro underneath, their cost is included in that amount.')
)
# 178's partly deferred cards: the legs that remain book (Booked, priced from the live list), each held-back leg is two bullets of its own, the closing sentence follows the last of them, and the advice
# (rendered last by the dashboard's advisory partition) names only the legs that book. HeldBack is the Metadata.GraceDeferredSkus the card carries.
$gdPartLead = 'No Power BI activity was recorded for this account in the last 27 days.'
$gdPartDisclosure = 'The date is the most recent state change to that assignment, which is not necessarily when it was first assigned.'
$gdPartDisclosure2 = 'Each date is the most recent state change to its assignment, which is not necessarily when it was first assigned.'
$gdPartRows = @(
    @{ Case = 'gd-178-part'; Disclosure = $gdPartDisclosure; Ctl = 'gd-178-part-ctl'; Booked = [string[]]@('POWER_BI_PRO'); HeldBack = [string[]]@('PBI_PREMIUM_PER_USER')
       Bullets = [string[]]@($gdPartLead
           'The Power BI Premium Per User license changed state 5 days ago, so it may not yet have been held for the whole 27-day activity log window.'
           'The Power BI Premium Per User license is not counted in this figure, consider reviewing it again in 22 days.'
           $gdPartDisclosure
           'Consider whether its Power BI Pro license is still needed.') }
    @{ Case = 'gd-178-part2'; Disclosure = $gdPartDisclosure2; Ctl = ''; Booked = [string[]]@('PBI_PREMIUM_PER_USER_ADDON'); HeldBack = [string[]]@('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
       Bullets = [string[]]@($gdPartLead
           'The Power BI Premium Per User license changed state 6 days ago, so it may not yet have been held for the whole 27-day activity log window.'
           'The Power BI Premium Per User license is not counted in this figure, consider reviewing it again in 21 days.'
           'The Power BI Pro license changed state 14 days ago, so it may not yet have been held for the whole 27-day activity log window.'
           'The Power BI Pro license is not counted in this figure, consider reviewing it again in 13 days.'
           $gdPartDisclosure2
           'Consider whether its Power BI Premium Per User Add-On is still needed.') }
)

Describe 'Lane D (2026-11-03) -- the cards a licence''s per-window grace holds back (095, 176, 178), through the real dashboard chain' {
    BeforeAll {
        # Names of their own: a helper parked in a sibling block is invisible when a filter runs this Describe alone.
        function script:Measure-GdWords { param([string]$Text) return @($Text -split '\s+' | Where-Object { $_ }).Count }
        # The euro sign, the quoted amount ("{amt}": the yearly list price of the parts, rendered with invariant N2 like the scenarios do) and nothing else.
        function script:Expand-GdAmount {
            param([string]$Template, [string[]]$Parts)
            [decimal]$annual = 0
            foreach ($part in $Parts) { $annual += [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice $part)) * 12, 2) }
            return $Template.Replace('{E}', [string]$script:cwEur).Replace('{amt}', $annual.ToString('N2', [cultureinfo]::InvariantCulture))
        }
        function script:Get-GdAnnual { param([string[]]$Parts) [decimal]$sum = 0; foreach ($part in $Parts) { $sum += [math]::Round((ConvertTo-StableDecimal (Get-SkuMonthlyPrice $part)) * 12, 2) }; return $sum }
        # Every bullet of one rendered card is a whole sentence: a capital or digit at the start, a full stop at the end, 40 words at most.
        function script:Assert-GdWholeBullets {
            param([string]$Case)
            $all = @(Get-CwBullets $script:cwCards[$Case])
            $all.Count | Should -BeGreaterThan 1 -Because "$Case : the card renders as a bullet list"
            foreach ($b in $all) {
                $b | Should -MatchExactly '^[A-Z0-9]' -Because "$Case : a bullet opens on a capital: $b"
                $b | Should -Match '\.$' -Because "$Case : a bullet is a whole sentence: $b"
                $b | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$Case : a pronoun subject must not become its own bullet, and these cards have no exception: $b"
                (Measure-GdWords $b) | Should -BeLessOrEqual 40 -Because "$Case : rendered bullet over 40 words: $b"
            }
        }
        # A card that books nothing speaks in the conditional voice: none of the words of a booked card, in the text the scenario wrote or in the card the dashboard drew.
        function script:Assert-GdNoBookingVoice {
            param([string]$Case)
            foreach ($source in @($script:cwTexts[$Case], $script:cwCards[$Case])) {
                $source | Should -Not -BeNullOrEmpty -Because "$Case : non-vacuity, there is text to scan"
                $source | Should -Not -Match '(?i)\bsaves\b' -Because "$Case : no 'saves'"
                foreach ($phrase in @('Potential annual savings', 'Annual cost:', 'Option 1', 'Option 2', 'candidate for reclaim')) {
                    $source | Should -Not -BeLike "*$phrase*" -Because "$Case : no booking voice ($phrase)"
                }
            }
        }
        function script:Get-GdDays { param([int]$Count) if ($Count -eq 1) { return '1 day' } else { return "$Count days" } }
    }

    It 'the harness runs: node is present (this It is not skipped, so a skipped Describe is never read as a rendered pass), every gd case rendered a card, and the checks can FAIL (a booked control and a 45-word bullet are both refused)' {
        # (asked again here: a top-level variable of this file is discovery-phase only)
        [bool](Get-Command node -ErrorAction SilentlyContinue) | Should -BeTrue -Because 'the cards of this Describe are only proven through the emitted page in node'
        $names = @($script:cwRows.Keys | Where-Object { $_ -like 'gd-*' })
        $names.Count | Should -Be 30 -Because 'the cases of this Describe: 15 deferred cards (the two of them held back with the add-on included), 12 controls, the 2 partly deferred cards of 178 and the control of the first (a renamed or dropped case would otherwise drop out silently)'
        foreach ($name in $names) { $script:cwCards[$name] | Should -Not -BeNullOrEmpty -Because "$name rendered" }
        { Assert-GdNoBookingVoice 'gd-tp-ctl' } | Should -Throw -Because 'the control is the booked card, which has the booking voice: the scan can see it'
        { Assert-GdNoBookingVoice 'gd-178-one-ctl' } | Should -Throw -Because 'the 178 control says "Potential annual savings"'
        { Assert-GdWholeBullets 'syn-long-bullet' } | Should -Throw -Because 'a first bullet of 45 words is over the bar'
    }

    It '<Case>: the control seat (the same licence at 400 days) books, and its card has the booked voice -- the deferred card below is the booked card held back, not a card that never booked' -Skip:(-not $script:cwHasNode) -ForEach @($gdRows + $gdPartRows | Where-Object { $_.Ctl }) {
        $row = $script:cwRows[$Ctl]
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because "$Ctl : the savings cell is present and typed"
        $row.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0 -Because "$Ctl : a mature licence books"
        $script:cwTexts[$Ctl] | Should -Match '(?:Annual cost:|Option 1|Potential annual savings:)' -Because "$Ctl : the booked card carries the booking voice that the deferred card must not"
        $recs = @($script:cwRecs[$Ctl])
        $recs.Count | Should -Be 1
        $recs[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because "$Ctl : a mature licence is not held back"
    }

    It '<Case>: a deferred card is visible at Savings 0 -- one card, its tag, Review, Tier 2, the savings cell a typed 0 and no euro chip' -Skip:(-not $script:cwHasNode) -ForEach $gdRows {
        $script:cwCards[$Case] | Should -Not -BeNullOrEmpty -Because "$Case : the card is rendered"
        @(Get-CwBullets $script:cwCards[$Case]).Count | Should -BeGreaterThan 3 -Because "$Case : the lead and the three deferral sentences, at least"
        $row = $script:cwRows[$Case]
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because "$Case : the row's savings cell is present and typed"
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $row.'All Tags' | Should -BeExactly $Tag -Because "$Case : the tag is on the row"
        $row.'Assessment Tier' | Should -Be 2
        $row.'Assessment Confidence' | Should -BeExactly 'Review'
        $recs = @($script:cwRecs[$Case])
        $recs.Count | Should -Be 1 -Because "$Case : one assessment"
        $rec = $recs[0]
        $rec.Tag | Should -BeExactly $Tag
        $rec.Savings | Should -BeOfType ([decimal])
        $rec.Savings | Should -Be 0
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -BeExactly 'Review'
        $rec.Metadata['GraceDeferred'] | Should -BeOfType ([bool])
        $rec.Metadata['GraceDeferred'] | Should -Be $true
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : a card that books nothing has no euro badge, and the conditional figure in the last sentence is prose"
        if ($Tag -eq 'INACTIVE_ADDON') {
            @($rec.Metadata['FlaggedSkus']).Count | Should -Be 1 -Because "$Case : 095 keeps the stamp on its deferred card, so the later readers stand down"
        } else {
            $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because "$Case : 176 and 178 stamp only where money is booked"
        }
    }

    It '<Case>: the bullets are exactly these, in this order -- the lead, the measurement caveats (each a bullet of its own), the activity note, the three deferral sentences and, on 178, the sentence naming the others -- and each is a whole sentence of 40 words at most' -Skip:(-not $script:cwHasNode) -ForEach $gdRows {
        $expected = @($Bullets | ForEach-Object { Expand-GdAmount $_ $Parts })
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $card.Count | Should -Be $expected.Count -Because "$Case renders: $($card -join ' | ')"
        for ($i = 0; $i -lt $expected.Count; $i++) { $card[$i] | Should -BeExactly $expected[$i] -Because "$Case : bullet $($i + 1) of $($expected.Count)" }
        Assert-GdWholeBullets $Case
        # the caveats the booked card carries are bullets of their own on the deferred card
        foreach ($caveat in @($Mid + $Tail)) { @($card | Where-Object { $_ -ceq $caveat }).Count | Should -Be 1 -Because "$Case : the measurement caveat is one bullet of its own: $caveat" }
        # the callouts of a deferred card: none (the Visio seeded-suite note belongs to the booked downgrade card)
        @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0 -Because "$Case : a deferred card has no callout"
    }

    It '<Case>: the days held and the days left are the card''s own metadata, in the words of the card, on the one bullet that says each' -Skip:(-not $script:cwHasNode) -ForEach $gdRows {
        $rec = @($script:cwRecs[$Case])[0]
        $rec.Metadata['GraceDaysHeld'] | Should -BeOfType ([int]) -Because "$Case : days held is an [int]"
        $rec.Metadata['GraceDaysRemaining'] | Should -BeOfType ([int])
        $rec.Metadata['GraceWindowDays'] | Should -BeOfType ([int])
        $rec.Metadata['GraceDaysHeld'] | Should -Be $Held -Because "$Case : days held (the lead leg's on a card of several)"
        $rec.Metadata['GraceDaysRemaining'] | Should -Be $Remaining
        $rec.Metadata['GraceWindowDays'] | Should -Be $Window
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $heldWords = if ($rec.Metadata['GraceDaysHeld'] -eq 0) { 'less than a day ago' } else { "$(Get-GdDays $rec.Metadata['GraceDaysHeld']) ago" }
        @($card | Where-Object { $_ -like "*last changed $heldWords, so it may not yet have been held for*" }).Count | Should -Be 1 -Because "$Case : the days held, once"
        @($card | Where-Object { $_ -like "*consider reviewing it again in $(Get-GdDays $rec.Metadata['GraceDaysRemaining']),*" }).Count | Should -Be 1 -Because "$Case : the days left, once"
        $script:cwTexts[$Case] | Should -BeLike "*last changed $heldWords, so it may not yet have been held for*" -Because "$Case : and the text the scenario wrote says the same"
    }

    It '<Case>: the conditional figure is the price of what is held back -- "would free about" once, in prose, and nowhere a chip' -Skip:(-not $script:cwHasNode) -ForEach $gdRows {
        $amount = (Get-GdAnnual $Parts).ToString('N2', [cultureinfo]::InvariantCulture)
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $figure = @($card | Where-Object { $_ -like '*would free about*' })
        $figure.Count | Should -Be 1 -Because "$Case : one conditional figure sentence"
        $figure[0] | Should -BeLike "*would free about $($script:cwEur)$amount/yr." -Because "$Case : the sentence quotes the yearly price of the held-back licence(s)"
        $script:cwTexts[$Case] | Should -BeLike "*removing it would free about $($script:cwEur)$amount/yr.*" -Because "$Case : the text the scenario wrote says it too"
        (Get-GdAnnual $Parts) | Should -BeGreaterThan 0 -Because "$Case : non-vacuity, the licence has a price"
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0
    }

    It '<Case>: no booking voice -- no "saves", no "Potential annual savings", no "Annual cost:", no "Option 1" / "Option 2", no "candidate for reclaim" (text and rendered card)' -Skip:(-not $script:cwHasNode) -ForEach $gdRows {
        Assert-GdNoBookingVoice $Case
    }

    It '<Case>: the card names its lead licence in the first deferral sentence -- "The license" on a card about one licence, the licence''s own name on 178''s' -Skip:(-not $script:cwHasNode) -ForEach $gdRows {
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $first = @($card | Where-Object { $_ -like '*assignment state last changed*' })
        $first.Count | Should -Be 1
        $first[0] | Should -BeLike "$Subject's assignment state last changed*"
        $first[0] | Should -Not -BeLike 'This*' -Because "$Case : the first deferral sentence never opens on a pronoun"
        if ($Tag -eq 'PBI_PPU_SHELFWARE') { $first[0] | Should -Not -BeLike "The license's*" -Because "$Case : a card of several licences names the licence, never just 'The license'" }
    }

    It '<Case> (partly deferred): the chip is the figure of the legs that book, each held-back leg is two bullets of its own, the closing sentence is on the card exactly once, the advice names only what books, and there is no alternative to keep a leg' -Skip:(-not $script:cwHasNode) -ForEach $gdPartRows {
        $bookedAnnual = Get-GdAnnual $Booked
        $bookedAnnual | Should -BeGreaterThan 0 -Because "$Case : non-vacuity, a leg books"
        $row = $script:cwRows[$Case]
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because "$Case : the savings cell is present and typed"
        $row.'Estimated Annual Savings (EUR)' | Should -Be $bookedAnnual -Because "$Case : the row books the legs that remain, not the held-back ones"
        @(Get-CwChips $script:cwCards[$Case]) | Should -Be @("Potential annual savings: $($script:cwEur)$($bookedAnnual.ToString('N2', [cultureinfo]::InvariantCulture))") -Because "$Case : the chip is the booked figure"
        $rec = @($script:cwRecs[$Case])[0]
        $rec.Tag | Should -BeExactly 'PBI_PPU_SHELFWARE'
        $rec.Savings | Should -BeOfType ([decimal])
        $rec.Savings | Should -Be $bookedAnnual
        $rec.Confidence | Should -BeExactly 'Review'
        $rec.Tier | Should -Be 2
        @($rec.Metadata['FlaggedSkus']) | Should -Be $Booked -Because "$Case : the stamp names only the legs that book"
        @($rec.Metadata['GraceDeferredSkus']) | Should -Be $HeldBack -Because "$Case : and the held-back legs are listed apart"
        $rec.Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because "$Case : the card is not deferred, it books"
        $card = @(Get-CwBullets $script:cwCards[$Case])
        $card.Count | Should -Be $Bullets.Count -Because "$Case renders: $($card -join ' | ')"
        for ($i = 0; $i -lt $Bullets.Count; $i++) { $card[$i] | Should -BeExactly $Bullets[$i] -Because "$Case : bullet $($i + 1) of $($Bullets.Count)" }
        Assert-GdWholeBullets $Case
        @($card | Where-Object { $_ -ceq $Disclosure }).Count | Should -Be 1 -Because "$Case : the closing sentence stands exactly once, however many legs are held back"
        @($card | Where-Object { $_ -like '*changed state*, so it may not yet have been held for the whole 27-day activity log window.' }).Count | Should -Be $HeldBack.Count -Because "$Case : one held-back sentence per held-back leg, each a bullet of its own"
        @($card | Where-Object { $_ -match '^The .+ (license|add-on) is not counted in this figure, consider reviewing it again in \d+ days?\.$' }).Count | Should -Be $HeldBack.Count -Because "$Case : and its second sentence, as its own bullet, naming the licence it is about"
        $script:cwTexts[$Case] | Should -Not -BeLike '*keeping the*' -Because "$Case : no alternative that keeps a leg the figure does not describe"
        $script:cwTexts[$Case] | Should -Not -BeLike '*Option 1*'
        @($card | Where-Object { $_ -like 'Consider whether*' }).Count | Should -Be 1 -Because "$Case : one piece of advice"
        @(Get-CwCallouts $script:cwCards[$Case]).Count | Should -Be 0
    }
}

# Lane C (2026-11-07): the Graph governance evidence on scenario 200's cards and on 232's consolidation that follows it, through the heatmap's emitted JavaScript in node.
# Absent = the twin (la-200-normal, no evidence key) with two whole bullets added at its end; Present, Unknown and the route caveat render as whole sentences of at most 40 words,
# the Azure exclusion is its own bullet exactly once on every 200 card and never on 232's, and the gap is named, never "absent".
Describe 'Lane C (2026-11-07) -- 200 and 232 say what the audit knows about the governance features, through the real dashboard chain' {
    BeforeAll {
        $script:lcAzure = 'Azure-resource PIM is outside this assessment.'
        $script:lcAbsent = 'No eligible or time-bound PIM for Groups membership or ownership, PIM approval role, access review or access package assignment was found for this account.'
    }
    It 'every lc-* card is whole sentences of at most 40 words: <_>' -ForEach @('lc-200-absent', 'lc-200-present', 'lc-200-unknown', 'lc-200-unknown-all', 'lc-200-unknown-ff', 'lc-200-route-unknown', 'lc-200-route-present', 'lc-232-unknown') {
        $known = @(Get-CwBullets $script:cwCards[$_] | Where-Object { $_ -like 'This account *' })
        Assert-CwWholeBullets -Name $_ -KnownPronounLed $known
    }
    It 'Absent is the twin with the measured features and the Azure exclusion added as two whole bullets, and the same booked figure' {
        $twin = @(Get-CwBullets $script:cwCards['la-200-normal'])
        $card = @(Get-CwBullets $script:cwCards['lc-200-absent'])
        $card | Should -Be (@($twin) + @($script:lcAbsent, $script:lcAzure))
        @(Get-CwChips $script:cwCards['lc-200-absent']) | Should -Be @(Get-CwChips $script:cwCards['la-200-normal'])
        $script:cwRecs['lc-200-absent'][0].Savings | Should -Be $script:cwRecs['la-200-normal'][0].Savings
    }
    It 'the Azure exclusion is its own bullet exactly once on every 200 card, never on 232''s, and never on the twin' -ForEach @('lc-200-absent', 'lc-200-present', 'lc-200-unknown', 'lc-200-unknown-all', 'lc-200-unknown-ff', 'lc-200-route-unknown', 'lc-200-route-present') {
        @(Get-CwBullets $script:cwCards[$_] | Where-Object { $_ -ceq $script:lcAzure }).Count | Should -Be 1
        @(Get-CwBullets $script:cwCards['lc-232-unknown'] | Where-Object { $_ -like '*Azure*' }).Count | Should -Be 0
        @(Get-CwBullets $script:cwCards['la-200-normal'] | Where-Object { $_ -like '*Azure*' }).Count | Should -Be 0
    }
    It 'Unknown names the gap as its own bullet and quotes the figure only in the conditional voice: <Case>' -ForEach @(
        @{ Case = 'lc-200-unknown'; Gap = 'Whether this account depends on PIM for Groups membership or ownership or access reviews could not be assessed.' }
        @{ Case = 'lc-200-unknown-all'; Gap = 'Whether this account depends on PIM for Groups membership or ownership, approving PIM activations, access reviews or access packages could not be assessed.' }) {
        $bullets = @(Get-CwBullets $script:cwCards[$Case])
        @($bullets | Where-Object { $_ -ceq $Gap }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -match 'would otherwise save about' }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -match '^(Savings|Potential savings):' }).Count | Should -Be 0
        $script:cwRecs[$Case][0].Savings | Should -Be 0
        $script:cwRecs[$Case][0].Confidence | Should -Be 'Review'
    }
    It 'several gaps: one short sentence per cause after the opener' {
        $bullets = @(Get-CwBullets $script:cwCards['lc-200-unknown-all'])
        foreach ($cause in 'The app registration has no consent to read PIM for Groups assignments.', 'Part of the access reviews could not be read.',
            'Someone in the access package assignments could not be identified.', 'Some approvers are set by a rule this audit cannot resolve into people.') {
            @($bullets | Where-Object { $_ -ceq $cause }).Count | Should -Be 1 -Because $cause
        }
    }
    It '232''s consolidation beside 200''s withheld downgrade carries the gap and no booking voice' {
        $bullets = @(Get-CwBullets $script:cwCards['lc-232-unknown'])
        @($bullets | Where-Object { $_ -match 'PIM-managed groups could not all be discovered' }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -like 'The consolidation of this Entra ID P2 is not counted here either until that can be assessed.' }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -match 'Potential savings' }).Count | Should -Be 0
        $script:cwRecs['lc-232-unknown'][0].Savings | Should -Be 0
    }
}

Describe 'Audit finding 27 -- the stored OneDrive sentences of the E3 to E1 cards through the real dashboard chain' {
    BeforeAll {
        $script:f27Unverified = 'OneDrive storage could not be verified for this account.'
        $script:f27Excess = "This account's stored OneDrive data exceeds E1's standard 1 TB allowance; verify that sufficient OneDrive capacity will remain before downgrading."
    }
    It '<Case>: the blocked card renders the owner-approved sentence as one bullet of its own, shows no euro chip, and books nothing' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'f27-255-over'; Sentence = 'excess' }
        @{ Case = 'f27-190-over'; Sentence = 'excess' }
        @{ Case = 'f27-255-blank'; Sentence = 'unverified' }
    ) {
        # The dashboard writes a semicolon inside a sentence as a comma, so the second sentence reaches the reader with ", verify": the text of the
        # card and the CSV keep the owner's semicolon (asserted on the rec below).
        $expected = if ($Sentence -eq 'excess') { $script:f27Excess.Replace('; verify', ', verify') } else { $script:f27Unverified }
        if ($Sentence -eq 'excess') { $script:cwRecs[$Case][0].Text.EndsWith(" $script:f27Excess") | Should -BeTrue }
        $bullets = @(Get-CwBullets $script:cwCards[$Case])
        @($bullets | Where-Object { $_ -ceq $expected }).Count | Should -Be 1 -Because "$Case : $($bullets -join ' | ')"
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because 'a blocked card prints no figure'
        $script:cwRecs[$Case][0].Savings | Should -BeOfType ([decimal])
        $script:cwRecs[$Case][0].Savings | Should -Be 0
        $script:cwRecs[$Case][0].Metadata['RemediationIneligible'] | Should -BeTrue
        # The second sentence is the owner's wording of 2026-12-03, used verbatim: it opens on "This account's", a noun phrase the strict
        # bullet rule's pronoun pattern still matches. It is named here as known, never reworded.
        Assert-CwWholeBullets $Case -KnownPronounLed @($script:f27Excess.Replace('; verify', ', verify'))
    }
    It '<Case>: a seat with no usage row keeps its euro chip and carries the disclosure as one bullet' -Skip:(-not $script:cwHasNode) -ForEach @(@{ Case = 'f27-255-norow' }, @{ Case = 'f27-190-norow' }) {
        $bullets = @(Get-CwBullets $script:cwCards[$Case])
        @($bullets | Where-Object { $_ -ceq $script:f27Unverified }).Count | Should -Be 1 -Because "$Case : $($bullets -join ' | ')"
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 1 -Because 'the money sentence still trails the card'
        $script:cwRecs[$Case][0].Savings | Should -BeGreaterThan 0
        Assert-CwWholeBullets $Case
    }
}

Describe 'Audit finding 37 -- the Exchange data loss prevention sentences through the real dashboard chain' {
    BeforeAll {
        $script:cwDlpCovered = 'An Exchange data loss prevention policy covers this mailbox.'
        $script:cwDlpVerify = 'Verify the remaining Exchange DLP licence before downgrading.'
    }
    It '<Case>: the blocked card is whole bullets with the cause and the verify sentence each one bullet, no chip, within seven' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'dlp-120-covered';    Cause = 'An Exchange data loss prevention policy covers this mailbox.' }
        @{ Case = 'dlp-120-denied';     Cause = 'The audit could not verify Exchange data loss prevention coverage because access to the policy read was denied.' }
        @{ Case = 'dlp-120-skipped';    Cause = 'Exchange data loss prevention coverage was not checked in this run.' }
        @{ Case = 'dlp-120-simulation'; Cause = 'An Exchange data loss prevention policy in simulation mode may apply to this mailbox.' }
        @{ Case = 'dlp-120-unresolved'; Cause = 'The audit could not determine whether an Exchange data loss prevention policy covers this mailbox.' }
        @{ Case = 'dlp-275-covered';    Cause = 'An Exchange data loss prevention policy covers this mailbox.' }
        @{ Case = 'dlp-130-covered';    Cause = 'An Exchange data loss prevention policy covers this mailbox.' }
    ) {
        Assert-CwWholeBullets $Case
        Assert-CwBulletBudget -Case $Case -Limit 7
        $bullets = Get-CwBullets $script:cwCards[$Case]
        @($bullets | Where-Object { $_ -ceq $Cause }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -ceq $script:cwDlpVerify }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -match 'booked (now|here)\.$' }).Count | Should -Be 1 -Because 'the figure is shown for comparison in a bullet of its own'
        @(Get-CwChips $script:cwCards[$Case]).Count | Should -Be 0 -Because 'a card that books nothing chips no figure'
    }
    It 'dlp-275-covered-nocal: the held card on a feed without meeting columns says so in one bullet beside the cause, and chips no figure' -Skip:(-not $script:cwHasNode) {
        $bullets = @(Get-CwBullets $script:cwCards['dlp-275-covered-nocal'])
        @($bullets | Where-Object { $_ -ceq 'Calendar use of this mailbox could not be checked: the email activity report lacks a meeting count column.' }).Count | Should -Be 1 -Because ($bullets -join ' | ')
        @($bullets | Where-Object { $_ -ceq $script:cwDlpCovered }).Count | Should -Be 1
        @(Get-CwChips $script:cwCards['dlp-275-covered-nocal']).Count | Should -Be 0
        $script:cwCards['dlp-275-covered'] | Should -Not -Match 'Calendar use'
        Assert-CwWholeBullets 'dlp-275-covered-nocal'
    }
    It 'the clear twins carry no data loss prevention wording, and the 275 clear card keeps the chip the covered one loses' -Skip:(-not $script:cwHasNode) {
        foreach ($case in 'dlp-120-clear', 'dlp-275-clear', 'dlp-130-clear') {
            Assert-CwWholeBullets $case
            $script:cwCards[$case] | Should -Not -Match 'data loss prevention'
        }
        @(Get-CwChips $script:cwCards['dlp-275-clear']).Count | Should -Be 1
    }
    It '<Case>: a surviving licence keeps the money bullet and names who carries the right, in two bullets of their own' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'dlp-120-survivor';  Keeper = 'SharePoint Online (Plan 2) stays on the account and carries the Exchange data loss prevention right after this change.' }
        @{ Case = 'dlp-120-survivors'; Keeper = 'SharePoint Online (Plan 2) and OneDrive for Business (Plan 2) stay on the account and carry the Exchange data loss prevention right after this change.' }
    ) {
        Assert-CwWholeBullets $Case
        Assert-CwBulletBudget -Case $Case -Limit 7
        $bullets = Get-CwBullets $script:cwCards[$Case]
        $clear = Get-CwBullets $script:cwCards['dlp-120-clear']
        @($bullets | Where-Object { $_ -ceq $clear[1] }).Count | Should -Be 1 -Because 'the booked sentence is the one the clear card writes'
        @($bullets | Where-Object { $_ -ceq $script:cwDlpCovered }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -ceq $Keeper }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -ceq $script:cwDlpVerify }).Count | Should -Be 0
        (Get-CwChips $script:cwCards[$Case]) | Should -Be (Get-CwChips $script:cwCards['dlp-120-clear'])
    }
    It '260 on a partly read policy list renders the could-not-confirm sentence as one bullet and keeps the card''s count and chip' -Skip:(-not $script:cwHasNode) {
        Assert-CwWholeBullets 'dlp-260-partial'
        $partial = Get-CwBullets $script:cwCards['dlp-260-partial']
        $whole = Get-CwBullets $script:cwCards['dlp-260-whole']
        @($partial | Where-Object { $_ -ceq 'The audit read only part of the DLP policy list and could not confirm whether premium Teams or Endpoint DLP is deployed.' }).Count | Should -Be 1
        @($whole | Where-Object { $_ -ceq 'While basic DLP exists, premium Teams/Endpoint DLP is not deployed.' }).Count | Should -Be 1
        $partial.Count | Should -Be $whole.Count
        (Get-CwChips $script:cwCards['dlp-260-partial']) | Should -Be (Get-CwChips $script:cwCards['dlp-260-whole'])
    }
    It '285 renders each observed premium workload as one bullet, without the statement that none is detected' -Skip:(-not $script:cwHasNode) {
        $teams = 'A DLP policy targets Teams chat for some users.'
        $endpoint = 'A DLP policy targets Endpoint DLP for some users.'
        foreach ($case in 'dlp-285-overlap-both', 'dlp-285-scope-both') {
            # 'This user sent ...' belongs to the no-premium card only.
            Assert-CwWholeBullets $case
            $bullets = Get-CwBullets $script:cwCards[$case]
            @($bullets | Where-Object { $_ -ceq $teams }).Count | Should -Be 1 -Because $case
            @($bullets | Where-Object { $_ -ceq $endpoint }).Count | Should -Be 1 -Because $case
            @($bullets | Where-Object { $_ -match 'currently detected' }).Count | Should -Be 0 -Because $case
            $bullets.Count | Should -BeLessOrEqual 7 -Because $case
        }
        @(Get-CwBullets $script:cwCards['dlp-285-overlap-both'] | Where-Object { $_ -ceq 'The user sent 12 Teams Chat messages.' }).Count | Should -Be 1
        @(Get-CwBullets $script:cwCards['dlp-285-overlap-none'] | Where-Object { $_ -match 'neither is currently detected\.$' }).Count | Should -Be 1
        Assert-CwWholeBullets 'dlp-285-scope-premium'
        @(Get-CwBullets $script:cwCards['dlp-285-scope-premium'] | Where-Object { $_ -ceq 'Includes Teams Chat (E5-exclusive), E5 compliance entitlement is justified for this user.' }).Count | Should -Be 1
        (Get-CwChips $script:cwCards['dlp-285-overlap-both']) | Should -Be (Get-CwChips $script:cwCards['dlp-285-overlap-none'])
    }
    It '260 on a limited Teams chat policy renders the scope as one bullet and the unknown coverage on a partly read list only' -Skip:(-not $script:cwHasNode) {
        Assert-CwWholeBullets 'dlp-260-teams-whole'
        Assert-CwWholeBullets 'dlp-260-teams-partial'
        $whole = Get-CwBullets $script:cwCards['dlp-260-teams-whole']
        $partial = Get-CwBullets $script:cwCards['dlp-260-teams-partial']
        $scope = 'A DLP policy targets Teams chat for some users.'
        $unknown = 'The audit read only part of the policy list, so additional coverage is unknown.'
        @($whole | Where-Object { $_ -ceq $scope }).Count | Should -Be 1
        @($partial | Where-Object { $_ -ceq $scope }).Count | Should -Be 1
        @($whole | Where-Object { $_ -ceq $unknown }).Count | Should -Be 0
        @($partial | Where-Object { $_ -ceq $unknown }).Count | Should -Be 1
        $partial.Count | Should -Be ($whole.Count + 1)
        (Get-CwChips $script:cwCards['dlp-260-teams-partial']) | Should -Be (Get-CwChips $script:cwCards['dlp-260-teams-whole'])
    }
    It '<Case>: "<Sentence>" is one whole bullet' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'dlp-260-none'; Sentence = 'The audit found no DLP policies.' }
        @{ Case = 'dlp-260-off'; Sentence = 'The audit found no active DLP policy for Exchange, SharePoint, OneDrive, Teams chat or Endpoint DLP.' }
        @{ Case = 'dlp-285-off'; Sentence = 'No DLP policy in the tenant is turned on.' }
        @{ Case = 'dlp-285-simulation'; Sentence = 'Tenant-wide DLP policies for Exchange run in simulation mode only.' }
    ) {
        Assert-CwWholeBullets $Case
        @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Sentence }).Count | Should -Be 1
    }
    It '<Case>: "<Sentence>" is one whole bullet of the premium DLP card' -Skip:(-not $script:cwHasNode) -ForEach @(
        @{ Case = 'dlp-260-premium-sim';       Sentence = 'A tenant-wide DLP policy for Teams chat is in simulation mode and enforces nothing.' }
        @{ Case = 'dlp-285-premium-sim';       Sentence = 'A tenant-wide DLP policy for Teams chat is in simulation mode and enforces nothing.' }
        @{ Case = 'dlp-285-premium-sim-alone'; Sentence = 'A tenant-wide DLP policy for Teams chat is in simulation mode and enforces nothing.' }
        @{ Case = 'dlp-285-premium-sim-alone'; Sentence = 'Enforcing Teams Chat or Endpoint DLP (E5-exclusive) tenant-wide is what would justify the E5 Compliance premium.' }
        @{ Case = 'dlp-285-named-sim';         Sentence = 'The DLP policies that name this user for Teams Chat run in simulation mode, which enforces nothing.' }
        @{ Case = 'dlp-285-named-sim';         Sentence = 'Enforcing premium DLP would justify the E5 Compliance premium.' }
        @{ Case = 'dlp-285-named-sim-reach';   Sentence = 'A DLP policy that is not in simulation mode targets Teams Chat for some users and may cover this user.' }
    ) {
        # The excluded card's second sentence opens on "This" since before the premium DLP change.
        Assert-CwWholeBullets $Case -KnownPronounLed @('This user was not found in any directly scoped policy.')
        @(Get-CwBullets $script:cwCards[$Case] | Where-Object { $_ -ceq $Sentence }).Count | Should -Be 1
        # 260's card states the add-on's own price, so it chips as its twins do; 285 names no figure.
        $chips = if ($Case -like 'dlp-260*') { @(Get-CwChips $script:cwCards['dlp-260-none']) } else { @() }
        @(Get-CwChips $script:cwCards[$Case]) | Should -Be $chips -Because 'a card that books nothing chips no saving'
    }
    It '285 renders the unresolved scope entries as one note' -Skip:(-not $script:cwHasNode) {
        Assert-CwWholeBullets 'dlp-285-entries' -KnownPronounLed @('This user was not found in any directly scoped policy.')
        @(Get-CwCallouts $script:cwCards['dlp-285-entries'] | Where-Object { $_ -like '*: 3 DLP policy scope entries (such as group names) could not be resolved to accounts, this user may be covered through one of them.' }).Count | Should -Be 1
    }
    It '260 on a premium All with unread settings renders the open question as one bullet' -Skip:(-not $script:cwHasNode) {
        Assert-CwWholeBullets 'dlp-260-teams-unread'
        $bullets = Get-CwBullets $script:cwCards['dlp-260-teams-unread']
        @($bullets | Where-Object { $_ -ceq 'A DLP policy is configured to target Teams chat.' }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -ceq 'The audit could not establish its full scope.' }).Count | Should -Be 1
        @($bullets | Where-Object { $_ -like '*for some users*' }).Count | Should -Be 0
    }
}
