# LicenseGrace.Tests.ps1 -- the per-window grace of Lane D: 095-Shelfware, 176-PowerBiActivityRightsize and 178-PowerBiPpuActivityReview hold back a
# licence whose OWN licence state changed less than the window their check reads ago, and no other scenario books it in its place
# (owner policy "per window", 2026-11-02).
#
# What this file covers, in file order:
#   * 095-Shelfware (step D3 part 1): the four arms, the window each reads, the deferred cards' whole text, every licence's own clock, and the
#     stamp that keeps 100, 175, 220, 240 and 160 standing down;
#   * 176 and 178 (step D3 part 2): the Power BI cards on a complete activity log, leg by leg on 178 (a partly and a fully deferred card, the
#     prior-claim residual), the window the collector read, and the hand-over between 095, 175, 176 and 178;
#   * the last Describe (step D3 part 3): every scenario of the catalogue, in the audit's own order, on seats where a licence is held back --
#     the seat's total is the control's less the held-back licence's figure, and no sibling books the licence in its place.
# The same cards through the dashboard, the CSV row, the executive summary and the remediation plan are pinned in CardWordingRender.Tests.ps1,
# OutputWriter.Tests.ps1, SummaryEngine.Tests.ps1 and RemediationEngine.Tests.ps1.
#
# The paragraphs below are 095's (the 176 and 178 Describes carry their own comment where they start).
#
# 095 books an add-on as shelfware when the window its arm reads shows no use of it. A licence whose own assignment state
# changed last week has not had a whole window to show use, so that absence says nothing about it yet. Where Helpers'
# Get-LicenseGraceForSku reports the licence as deferred for the arm's window, the card stays visible at Savings 0,
# Confidence Review, Tier 2, in the conditional voice (Get-LicenseGraceDeferralText: when the licence's state last changed,
# that this is not necessarily the first assignment, and when to look again), and it KEEPS its FlaggedSkus stamp: the later
# readers of the stamp (100's Teams Premium overlap, 175, 220, 240, 160) call Test-SkuClaimedByPrior, which reads presence
# and not savings, so they keep standing down and do not book the deferred licence themselves. The four arms judge on four
# windows:
#   Teams Premium organiser arm ........... the report period (the $rpDays the card already prints)
#   Audio Conferencing, authoritative ..... the call log window actually queried (TenantContext.PstnWindowDays, 90 when absent)
#   Visio / Project activation arm ........ a fixed 30 days (the activations report has no window of its own)
#   generic standalone-app arm ............ the report period
# An unknown date (no row, blank, unparseable, in the future) keeps today's decision; every licence has its own clock;
# positive use stays positive; the Savings-0 hedge arms (unmeasured PSTN, activations unavailable) are not touched.
#
# What the deferred card says: the absence fact, then what the audit CANNOT measure about the licence -- the sentences the booked card of
# the same arm carries for that (the Teams Premium organiser and attendee sentences, the phone-calls sentence of Audio Conferencing, the
# web-app caveat of the activation arm and of the Power BI / Visio / Project sub-arms) -- then the activity notes and the deferral. Only the
# BOOKING sentences are gone ("Annual cost:", "Option 1" / "Option 2", "may be a candidate for reclaim", the already-held remedy), because the
# deferral's own third sentence ("if it is still unused then, removing it would free about ...") sends the reader back to the licence later,
# and a reader looking again needs the caveat that made "unused" uncertain. The audit-log sentence stays right after the activity note.
#
# Seats are real [UserContext] objects. The evidence of when each licence's own state changed is built by the REAL
# Get-LoaLicenseStateEvidence from synthetic licenseAssignmentStates rows against one fixed instant, never by hand. The cards
# come from the REAL 095 Evaluate (Invoke-Scenarios for the chains). The control texts are the cards the arms wrote BEFORE
# this change, typed out per arm (so they pass on the code before and after it); every euro is rendered with the card's own
# invariant ToString('N2'), so the pins read the same on every host. Every fixture is synthetic (contoso.com).
using module ..\modules\Classes.psm1
Set-StrictMode -Version Latest

# The cases are data built at DISCOVERY (Pester 5 reads -ForEach there); the seats and the texts they name are built in the
# BeforeAll below. Every row carries the same keys, because under strict mode a variable the row does not define is an error.
#   Arm        a name for the row
#   Sku        the add-on whose card the row examines; Skus the licences the seat holds
#   Set        [UserContext] properties set on the seat (the activity notes the card quotes follow from them)
#   Pstn       the call log was collected and the seat's profile is an authoritative zero (the Audio Conferencing arm)
#   DropToken  data tokens withheld from the tenant
#   Kind       how the arm words its window: 'report' | 'calllog' | 'activation'
#   Window     the window, in days, the arm judges on at the default settings (90, 90 call log, 30, 90)
#   Cost       the annual cost of the add-on, the figure the deferral sentence quotes; Booked the figure the card books
#   Confidence the confidence the card books at
#   Notes      the activity note the card carries
#   Mid        what the DEFERRED card says between its lead and the activity note: the measurement caveat of the booked card of the same arm,
#              typed out, with a leading space ('' where the arm has none)
#   Tail       what the deferred card says AFTER the activity and audit notes, before the deferral ('' except for the Teams Premium attendee arm)
#   Master     the card the arm wrote before the grace rule ({w} the window in the lead, {notes}, {eur:N.NN})
$lgMail = ' User is active elsewhere: 120 emails.'
$lgTeams = ' User is active elsewhere: 120 emails, 45 Teams actions.'
$lgQuiet = @{ EmailTotal = 120 }
$lgNoToken = [string[]]@()
# The measurement caveats the booked cards carry and the deferred cards keep (typed out once; each starts with a space). None of them is a
# booking sentence.
$lgMidTpOrganizer = ' Premium features are organizer-driven.'
$lgMidTpAttendee = ' Premium features are largely organizer-driven, though some (live-translated captions, personalized timeline markers) are available to attendees.'
$lgTailTpAttendee = ' Attendee-level usage cannot be confirmed with the reports this tool collects -- verify before removing.'
$lgMidActivation = ' Web-app usage cannot be independently verified with the reports this tool collects -- confirm before removing.'
$lgMidPowerBi = ' Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.'
$lgMidVisioWeb = ' Visio web app usage is not captured by the reports this tool collects -- verify before removing.'
$lgMidProjectWeb = ' Project Online web app usage is not captured by the reports this tool collects -- verify before removing.'
$lgByArm = [ordered]@{
    'tp-high' = @{
        Arm = 'tp-high'; Sku = 'M365_TEAMS_PREMIUM'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 104.40d; Booked = 104.40d; Confidence = 'High'; Notes = $lgMail
        Mid = $lgMidTpOrganizer; Tail = ''
        Master = 'Add-on license assigned but organized 0 meetings in the last {w} days. Premium features are organizer-driven.{notes} Annual cost: {eur:104.40}.'
    }
    'tp-one-meeting' = @{
        Arm = 'tp-one-meeting'; Sku = 'M365_TEAMS_PREMIUM'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Set = @{ EmailTotal = 120; TeamsMeetingsOrganized = 1 }; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 104.40d; Booked = 104.40d; Confidence = 'High'; Notes = $lgMail
        Mid = $lgMidTpOrganizer; Tail = ''
        Master = 'Add-on license assigned but organized only 1 meeting in the last {w} days. Premium features are organizer-driven.{notes} Annual cost: {eur:104.40}.'
    }
    'tp-review' = @{
        Arm = 'tp-review'; Sku = 'M365_TEAMS_PREMIUM'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Set = @{ EmailTotal = 120; TeamsTotal = 45 }; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 104.40d; Booked = 104.40d; Confidence = 'Review'; Notes = $lgTeams
        Mid = $lgMidTpAttendee; Tail = $lgTailTpAttendee
        Master = 'Add-on license assigned but organized 0 meetings in the last {w} days. Premium features are largely organizer-driven, though some (live-translated captions, personalized timeline markers) are available to attendees.{notes} Attendee-level usage cannot be confirmed with the reports this tool collects -- verify before removing. Annual cost: {eur:104.40}.'
    }
    'tp-introductory' = @{
        Arm = 'tp-introductory'; Sku = 'Microsoft_Teams_Premium'; Skus = @('SPE_E3', 'Microsoft_Teams_Premium'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 104.40d; Booked = 104.40d; Confidence = 'High'; Notes = $lgMail
        Mid = $lgMidTpOrganizer; Tail = ''
        Master = 'Add-on license assigned but organized 0 meetings in the last {w} days. Premium features are organizer-driven.{notes} Annual cost: {eur:104.40}.'
    }
    'tp-departmental' = @{
        Arm = 'tp-departmental'; Sku = 'Teams_Premium_(for_Departments)'; Skus = @('SPE_E3', 'Teams_Premium_(for_Departments)'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 104.40d; Booked = 104.40d; Confidence = 'High'; Notes = $lgMail
        Mid = $lgMidTpOrganizer; Tail = ''
        Master = 'Add-on license assigned but organized 0 meetings in the last {w} days. Premium features are organizer-driven.{notes} Annual cost: {eur:104.40}.'
    }
    'audio-conferencing' = @{
        Arm = 'audio-conferencing'; Sku = 'MCOMEETADV'; Skus = @('SPE_E3', 'MCOMEETADV'); Set = $lgQuiet; Pstn = $true; DropToken = $lgNoToken
        Kind = 'calllog'; Window = 90; Cost = 27.72d; Booked = 27.72d; Confidence = 'Medium'; Notes = $lgMail
        Mid = ''; Tail = ''
        Master = 'Microsoft 365 Audio Conferencing add-on assigned, but the PSTN call log (conference dial-in/out rows included) records no Audio Conferencing dial-in in the last {w} days. Audio Conferencing lets participants join Teams meetings by phone -- with none recorded, this add-on may be a candidate for reclaim.{notes} Annual cost: {eur:27.72}.'
    }
    'visio-downgrade' = @{
        Arm = 'visio-downgrade'; Sku = 'VISIOCLIENT'; Skus = @('EXCHANGESTANDARD', 'VISIOCLIENT'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'activation'; Window = 30; Cost = 156.00d; Booked = 104.40d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidActivation; Tail = ''
        Master = 'Add-on license assigned but no Visio desktop activation detected. Option 1: downgrade to Visio Plan 1 ({eur:4.30}/mo), which keeps the licensed web app -- saves {eur:104.40}/yr. Option 2: remove entirely ({eur:156.00}/yr) if the web app is also unused -- web usage cannot be verified with the reports this tool collects.{notes}'
    }
    'project-downgrade' = @{
        Arm = 'project-downgrade'; Sku = 'PROJECTPROFESSIONAL'; Skus = @('EXCHANGESTANDARD', 'PROJECTPROFESSIONAL'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'activation'; Window = 30; Cost = 351.60d; Booked = 241.92d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidActivation; Tail = ''
        Master = 'Add-on license assigned but no Project desktop activation detected. Option 1: downgrade to Planner Plan 1 ({eur:9.14}/mo), which keeps basic web-based task updates but drops full Project Online access and Roadmap editing -- saves {eur:241.92}/yr. Option 2: remove entirely ({eur:351.60}/yr) if Project Online access is also unused -- web usage cannot be verified with the reports this tool collects.{notes}'
    }
    'visio-holds-target' = @{
        Arm = 'visio-holds-target'; Sku = 'VISIOCLIENT'; Skus = @('EXCHANGESTANDARD', 'VISIOCLIENT', 'VISIOONLINE_PLAN1'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'activation'; Window = 30; Cost = 156.00d; Booked = 156.00d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidActivation; Tail = ''
        Master = 'Add-on license assigned but no Visio desktop activation detected. Web-app usage cannot be independently verified with the reports this tool collects -- confirm before removing.{notes} The user already holds Visio Plan 1, so removing this plan loses only the desktop client. Annual cost: {eur:156.00}.'
    }
    'project-holds-target' = @{
        Arm = 'project-holds-target'; Sku = 'PROJECTPREMIUM'; Skus = @('EXCHANGESTANDARD', 'PROJECTPREMIUM', 'PROJECT_P1'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'activation'; Window = 30; Cost = 633.60d; Booked = 633.60d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidActivation; Tail = ''
        Master = 'Add-on license assigned but no Project desktop activation detected. Web-app usage cannot be independently verified with the reports this tool collects -- confirm before removing.{notes} The user already holds Planner Plan 1, so removing this plan keeps basic web-based task updates but loses full Project Online access and Roadmap editing, and (Plan 5 only) resource capacity planning and portfolio analysis/prioritization. Annual cost: {eur:633.60}.'
    }
    'generic-visio-web' = @{
        Arm = 'generic-visio-web'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 51.60d; Booked = 51.60d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidVisioWeb; Tail = ''
        Master = 'Add-on license assigned but no app/SharePoint activity detected. Visio web app usage is not captured by the reports this tool collects -- verify before removing.{notes} Annual cost: {eur:51.60}.'
    }
    'generic-visio-web-unmeasured' = @{
        Arm = 'generic-visio-web-unmeasured'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = $lgQuiet; Pstn = $false; DropToken = [string[]]@('M365AppUsageData')
        Kind = 'report'; Window = 90; Cost = 51.60d; Booked = 51.60d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidVisioWeb; Tail = ''
        Master = 'Add-on license assigned but no SharePoint activity detected; M365 desktop/web/mobile app usage could not be measured this run (the M365 Apps usage report was unavailable). Visio web app usage is not captured by the reports this tool collects -- verify before removing.{notes} Annual cost: {eur:51.60}.'
    }
    'generic-project-web' = @{
        Arm = 'generic-project-web'; Sku = 'PROJECTESSENTIALS'; Skus = @('SPE_E3', 'PROJECTESSENTIALS'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 84.00d; Booked = 84.00d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidProjectWeb; Tail = ''
        Master = 'Add-on license assigned but no app/SharePoint activity detected. Project Online web app usage is not captured by the reports this tool collects -- verify before removing.{notes} Annual cost: {eur:84.00}.'
    }
    'generic-powerbi-pro' = @{
        Arm = 'generic-powerbi-pro'; Sku = 'POWER_BI_PRO'; Skus = @('SPE_E3', 'POWER_BI_PRO'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 145.20d; Booked = 145.20d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidPowerBi; Tail = ''
        Master = 'Add-on license assigned but no app/SharePoint activity detected. Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.{notes} Annual cost: {eur:145.20}.'
    }
    'generic-ppu' = @{
        Arm = 'generic-ppu'; Sku = 'PBI_PREMIUM_PER_USER'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 249.60d; Booked = 249.60d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidPowerBi; Tail = ''
        Master = 'Add-on license assigned but no app/SharePoint activity detected. Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.{notes} Annual cost: {eur:249.60}.'
    }
    'generic-ppu-legacy' = @{
        Arm = 'generic-ppu-legacy'; Sku = 'POWER_BI_PREMIUM_PER_USER'; Skus = @('SPE_E3', 'POWER_BI_PREMIUM_PER_USER'); Set = $lgQuiet; Pstn = $false; DropToken = $lgNoToken
        Kind = 'report'; Window = 90; Cost = 249.60d; Booked = 249.60d; Confidence = 'Review'; Notes = $lgMail
        Mid = $lgMidPowerBi; Tail = ''
        Master = 'Add-on license assigned but no app/SharePoint activity detected. Power BI Service usage is not captured by the reports this tool collects -- verify in the Power BI admin usage metrics before removing.{notes} Annual cost: {eur:249.60}.'
    }
}
$lgCases = @($lgByArm.Values)

# A copy of a case with some keys replaced (a hashtable '+' refuses a key both sides hold).
function New-LgRow {
    param([hashtable]$Base, [hashtable]$With)
    $row = $Base.Clone()
    foreach ($key in $With.Keys) { $row[$key] = $With[$key] }
    return $row
}

# The dates the audit cannot believe: a row with a blank date, one with text that is not a date, and one three days AFTER the run.
# Quality is what the real builder makes of each (the Its assert it, so the evidence is known to have been read and refused).
$lgUnknown = @(
    @{ Variant = 'a blank date'; Spec = ''; Quality = 'Missing' }
    @{ Variant = 'an unparseable date'; Spec = 'not a date'; Quality = 'Invalid' }
    @{ Variant = 'a date three days ahead of the run'; Spec = -3; Quality = 'Future' }
)
$lgUnknownCases = @(foreach ($case in $lgCases) { foreach ($variant in $lgUnknown) { New-LgRow $case $variant } })

# The window each arm reads, one row per setting. Age is how many days ago the licence's own state last changed; Window the window
# the arm must judge on there; LeadWindow the number its lead sentence prints; Expect 'deferred' or 'booked'.
#   report-period arms (Teams Premium, generic): the same licence age defers at D90 and not at D30
$lgReportRows = @(foreach ($arm in @('tp-high', 'generic-visio-web')) {
        foreach ($setting in @(
                @{ Period = 'D90'; Age = 45; Window = 90; Expect = 'deferred' }
                @{ Period = 'D30'; Age = 45; Window = 30; Expect = 'booked' }
                @{ Period = 'D30'; Age = 20; Window = 30; Expect = 'deferred' }
                @{ Period = 'D180'; Age = 100; Window = 180; Expect = 'deferred' }
                @{ Period = 'D180'; Age = 200; Window = 180; Expect = 'booked' }
            )) {
            New-LgRow $lgByArm[$arm] (@{ TenantPatch = @{ ReportPeriod = $setting.Period }; RemoveTenantKey = [string[]]@(); LeadWindow = $setting.Window; Setting = "report period $($setting.Period)" } + @{ Age = $setting.Age; Window = $setting.Window; Expect = $setting.Expect })
        }
    })
#   Audio Conferencing: the call log window actually queried, whatever the report period says (ReportPeriod is D90 on every row but the last
#   two). With no PstnWindowDays key the window is the tenant contract's default of 90 and NOT the report period: the last two rows run a
#   30-day report period, where a licence 45 days old defers at 90 (and would not at 30) and the booked card, at 100 days, says "in the last 90 days".
$lgCallLogRows = @(foreach ($setting in @(
            @{ Patch = @{ PstnWindowDays = 60 }; Remove = [string[]]@(); Age = 70; Window = 60; Expect = 'booked'; Setting = 'a 60-day call log' }
            @{ Patch = @{ PstnWindowDays = 60 }; Remove = [string[]]@(); Age = 50; Window = 60; Expect = 'deferred'; Setting = 'a 60-day call log' }
            @{ Patch = @{ PstnWindowDays = 30 }; Remove = [string[]]@(); Age = 45; Window = 30; Expect = 'booked'; Setting = 'a 30-day call log' }
            @{ Patch = @{ PstnWindowDays = 30 }; Remove = [string[]]@(); Age = 20; Window = 30; Expect = 'deferred'; Setting = 'a 30-day call log' }
            @{ Patch = @{}; Remove = [string[]]@('PstnWindowDays'); Age = 45; Window = 90; Expect = 'deferred'; Setting = 'no call log window on the tenant (the contract default is 90)' }
            @{ Patch = @{}; Remove = [string[]]@('PstnWindowDays'); Age = 100; Window = 90; Expect = 'booked'; Setting = 'no call log window on the tenant (the contract default is 90)' }
            @{ Patch = @{ ReportPeriod = 'D30' }; Remove = [string[]]@('PstnWindowDays'); Age = 45; Window = 90; Expect = 'deferred'; Setting = 'no call log window on the tenant and a 30-day report period (the default is 90, not the report period)' }
            @{ Patch = @{ ReportPeriod = 'D30' }; Remove = [string[]]@('PstnWindowDays'); Age = 100; Window = 90; Expect = 'booked'; Setting = 'no call log window on the tenant and a 30-day report period (the default is 90, not the report period)' }
        )) {
        New-LgRow $lgByArm['audio-conferencing'] @{ TenantPatch = $setting.Patch; RemoveTenantKey = $setting.Remove; LeadWindow = $setting.Window; Setting = $setting.Setting; Age = $setting.Age; Window = $setting.Window; Expect = $setting.Expect }
    })
#   Visio / Project activation arm: a fixed 30 days, whatever the report period says
$lgActivationRows = @(foreach ($arm in @('visio-downgrade', 'project-downgrade', 'visio-holds-target')) {
        foreach ($setting in @(
                @{ Period = 'D90'; Age = 29.9; Expect = 'deferred' }
                @{ Period = 'D90'; Age = 30; Expect = 'booked' }
                @{ Period = 'D90'; Age = 45; Expect = 'booked' }
                @{ Period = 'D30'; Age = 45; Expect = 'booked' }
                @{ Period = 'D180'; Age = 29.9; Expect = 'deferred' }
                @{ Period = 'D180'; Age = 100; Expect = 'booked' }
            )) {
            New-LgRow $lgByArm[$arm] @{ TenantPatch = @{ ReportPeriod = $setting.Period }; RemoveTenantKey = [string[]]@(); LeadWindow = 30; Setting = "report period $($setting.Period)"; Age = $setting.Age; Window = 30; Expect = $setting.Expect }
        }
    })

# Positive use: the seat shows what the arm looks for, so today's arm returns no card, and a recent licence must not get one either.
$lgPositiveRows = @(
    @{ Name = 'Teams Premium, 5 meetings organised'; Sku = 'M365_TEAMS_PREMIUM'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Set = @{ EmailTotal = 120; TeamsMeetingsOrganized = 5 }; Pstn = $false; TenantPatch = @{} }
    @{ Name = 'Teams Premium, exactly 3 meetings organised (the arm needs fewer than 3)'; Sku = 'M365_TEAMS_PREMIUM'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Set = @{ EmailTotal = 120; TeamsMeetingsOrganized = 3 }; Pstn = $false; TenantPatch = @{} }
    @{ Name = 'Audio Conferencing, a recorded dial-in'; Sku = 'MCOMEETADV'; Skus = @('SPE_E3', 'MCOMEETADV'); Set = @{ EmailTotal = 120 }; Pstn = $true
       TenantPatch = @{ PstnCallProfile = @{ 'testuser@contoso.com' = @{ Domestic = 0; International = 0; Unknown = 0; Total = 2; Conference = 2; DirectRouting = 0 } } } }
    @{ Name = 'Visio, a desktop activation on record'; Sku = 'VISIOCLIENT'; Skus = @('EXCHANGESTANDARD', 'VISIOCLIENT'); Set = @{ EmailTotal = 120 }; Pstn = $false
       TenantPatch = @{ Lookups = @{ Activations = @{ 'testuser@contoso.com' = @([pscustomobject]@{ 'Product Type' = 'Visio' }) } } } }
    @{ Name = 'Project, a desktop activation on record'; Sku = 'PROJECTPROFESSIONAL'; Skus = @('EXCHANGESTANDARD', 'PROJECTPROFESSIONAL'); Set = @{ EmailTotal = 120 }; Pstn = $false
       TenantPatch = @{ Lookups = @{ Activations = @{ 'testuser@contoso.com' = @([pscustomobject]@{ 'Product Type' = 'Project' }) } } } }
    @{ Name = 'generic arm, Office desktop use'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = @{ EmailTotal = 120; UsesDesktop = $true }; Pstn = $false; TenantPatch = @{} }
    @{ Name = 'generic arm, Office web use'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = @{ EmailTotal = 120; UsesWeb = $true }; Pstn = $false; TenantPatch = @{} }
    @{ Name = 'generic arm, Office mobile use'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = @{ EmailTotal = 120; UsesMobile = $true }; Pstn = $false; TenantPatch = @{} }
    @{ Name = 'generic arm, SharePoint activity'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Set = @{ EmailTotal = 120; SPTotal = 5 }; Pstn = $false; TenantPatch = @{} }
)

# The Savings-0 hedge arms book nothing today and are not touched: the card of a recently changed licence is the card of the same seat with no evidence.
$lgHedgeRows = @(
    @{ Name = 'Audio Conferencing, the PSTN call log was not collected'; Sku = 'MCOMEETADV'; Skus = @('SPE_E3', 'MCOMEETADV'); Set = @{ EmailTotal = 120 }; Pstn = $false; DropToken = $lgNoToken; TenantPatch = @{}; Marker = 'Authoritative PSTN dial-in data was not available' }
    @{ Name = 'Audio Conferencing, the PSTN call log was truncated'; Sku = 'MCOMEETADV'; Skus = @('SPE_E3', 'MCOMEETADV'); Set = @{ EmailTotal = 120 }; Pstn = $true; DropToken = $lgNoToken; TenantPatch = @{ PstnDataComplete = $false }; Marker = 'Authoritative PSTN dial-in data was not available' }
    @{ Name = 'Visio, the activations report was unavailable'; Sku = 'VISIOCLIENT'; Skus = @('EXCHANGESTANDARD', 'VISIOCLIENT'); Set = @{ EmailTotal = 120 }; Pstn = $false; DropToken = [string[]]@('ActivationsData'); TenantPatch = @{}; Marker = 'the activations report was unavailable for this run' }
    @{ Name = 'Project, the activations report was unavailable'; Sku = 'PROJECTPROFESSIONAL'; Skus = @('EXCHANGESTANDARD', 'PROJECTPROFESSIONAL'); Set = @{ EmailTotal = 120 }; Pstn = $false; DropToken = [string[]]@('ActivationsData'); TenantPatch = @{}; Marker = 'the activations report was unavailable for this run' }
)

# The arms whose BOOKED card says, in the very words the deferred card keeps, what the reports cannot show: every arm with a caveat except
# the two Option 1 / Option 2 downgrade arms, whose booked cards say it inside the Option sentences (their caveat is the sentence the
# held-target rows beside them carry, typed once as $lgMidActivation). The Its set the REAL booked card of a seat against the REAL deferred
# card of the same seat, so a booked caveat that is reworded in the code and not on the deferred card cannot pass.
$lgSharedCaveatRows = @(foreach ($lgArmName in @('tp-high', 'tp-one-meeting', 'tp-review', 'tp-introductory', 'tp-departmental', 'visio-holds-target', 'project-holds-target',
            'generic-visio-web', 'generic-visio-web-unmeasured', 'generic-project-web', 'generic-powerbi-pro', 'generic-ppu', 'generic-ppu-legacy')) { $lgByArm[$lgArmName] })

# The sentences only a BOOKED card says, per arm (typed from the booked cards above): Gone are the pieces of text the booked card of the seat
# carries and the deferred card of the same seat must not.
$lgBookingRows = @(
    New-LgRow $lgByArm['visio-downgrade'] @{ Gone = [string[]]@('Option 1: downgrade to Visio Plan 1', 'Option 2: remove entirely', ' saves ') }
    New-LgRow $lgByArm['project-downgrade'] @{ Gone = [string[]]@('Option 1: downgrade to Planner Plan 1', 'Option 2: remove entirely', ' saves ') }
    New-LgRow $lgByArm['visio-holds-target'] @{ Gone = [string[]]@('The user already holds Visio Plan 1, so removing this plan loses only the desktop client.', 'Annual cost:') }
    New-LgRow $lgByArm['project-holds-target'] @{ Gone = [string[]]@('The user already holds Planner Plan 1, so removing this plan keeps basic web-based task updates', 'Annual cost:') }
    New-LgRow $lgByArm['audio-conferencing'] @{ Gone = [string[]]@('Audio Conferencing lets participants join Teams meetings by phone', 'this add-on may be a candidate for reclaim', 'Annual cost:') }
)

# Earlier cards the arms stand down for, before any arm runs. Each is the card an earlier scenario leaves.
$lgStandDownRows = @(
    @{ Name = 'a booked shared-mailbox removal (020)'; PriorTag = 'SHARED_MAILBOX'; PriorSavings = 100d; PriorSkus = [string[]]@() }
    @{ Name = 'a dormancy removal (040)'; PriorTag = 'DORMANT'; PriorSavings = 500d; PriorSkus = [string[]]@() }
    @{ Name = 'a no-activity removal (050), which stands the card down by presence'; PriorTag = 'NO_ACTIVITY'; PriorSavings = 0d; PriorSkus = [string[]]@() }
    @{ Name = 'a disabled-account removal (010)'; PriorTag = 'DISABLED_ACCOUNT'; PriorSavings = 400d; PriorSkus = [string[]]@() }
)

BeforeAll {
    Set-StrictMode -Version Latest
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force -DisableNameChecking
    Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
    $script:lgRoot = (Resolve-Path "$PSScriptRoot\..").Path
    $script:lgSkuData = Initialize-SkuData -ScriptRoot $script:lgRoot -WarningAction SilentlyContinue
    $script:lgScenarios = @(Import-Scenarios -Path (Join-Path $script:lgRoot 'scenarios'))
    $script:lgUpn = 'testuser@contoso.com'
    # The audit run's one instant: every licence's age is measured back from it, and it is the seat's LicenseStateAsOfUtc.
    $script:lgRun = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)
    # The quiet seat the run-phase Its use (Pester 5 keeps the file's top-level variables to the discovery phase): 120 emails, nothing else.
    $script:lgQuietSet = @{ EmailTotal = 120 }
    $script:lgMailNote = ' User is active elsewhere: 120 emails.'

    function script:Get-LgDefinition {
        param([string]$Tag)
        $found = @($script:lgScenarios | Where-Object { $_.Tag -eq $Tag })
        if ($found.Count -ne 1) { throw "expected one scenario definition tagged '$Tag', found $($found.Count)" }
        return $found[0]
    }
    $script:lgDef = Get-LgDefinition 'INACTIVE_ADDON'
    function script:Get-LgEur([decimal]$Value) { return "$([char]0x20AC)$($Value.ToString('N2', [cultureinfo]::InvariantCulture))" }

    # The evidence the audit keeps per held licence, built by the REAL builder from synthetic licenseAssignmentStates rows.
    # $Ages: part number -> how long before the run that licence's own state last changed -- a number of days (fractions
    # allowed, negative = a date in the future), a [timespan], or the lastUpdatedDateTime TEXT as written ('' is a blank date).
    function script:New-LgEvidence {
        param([hashtable]$Ages)
        $rows = [System.Collections.Generic.List[object]]::new()
        $partOf = @{}
        $number = 0
        foreach ($part in $Ages.Keys) {
            $number++
            $skuId = '00000000-0000-0000-0000-{0:D12}' -f $number
            $partOf[$skuId] = $part
            $spec = $Ages[$part]
            if ($spec -is [string]) {
                $text = $spec
            } else {
                $age = if ($spec -is [timespan]) { $spec } else { [timespan]::FromTicks([long][math]::Round([double]$spec * [timespan]::TicksPerDay)) }
                $text = $script:lgRun.Subtract($age).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
            }
            $rows.Add(@{ skuId = $skuId; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $text })
        }
        return (Get-LoaLicenseStateEvidence -AssignmentStates $rows.ToArray() -SkuIdToPartNumber $partOf -AsOfUtc $script:lgRun)
    }

    # A licensed, enabled member with the activity $Set gives it, holding $Skus. -Ages gives it the evidence (a clock and a map built
    # from the rows; @{} is a run with no row for any licence); without -Ages it is a context as it was before the evidence existed.
    # -Pstn: the call log was collected and the seat's profile is an authoritative zero. -TenantPatch sets tenant keys last,
    # -RemoveTenantKey removes some, -DropToken withholds data tokens, -ConfirmedAudit: the copilot family of the audit log is
    # confirmed and read whole, and the seat has 12 Copilot interactions in it (Get-AuditLogUseItem then has a phrase).
    function script:New-LgSeat {
        param(
            [string[]]$Skus,
            [hashtable]$Set = @{},
            [hashtable]$Ages,
            [switch]$Pstn,
            [hashtable]$TenantPatch = @{},
            [string[]]$RemoveTenantKey = @(),
            [string[]]$DropToken = @(),
            [switch]$ConfirmedAudit
        )
        $ctx = [UserContext]::new()
        $ctx.UPN = $script:lgUpn
        $ctx.IsLicensed = $true
        $ctx.IsAccountEnabled = $true
        $ctx.SignInDataLoaded = $true
        $ctx.LastSignIn = '2026-10-25'
        $ctx.DaysSinceSignIn = 9
        $ctx.HasAnyActivity = $true
        $ctx.MailboxType = 'UserMailbox'
        $ctx.MailboxLocation = 'Cloud'
        $ctx.MailboxSizeMB = 1500
        $ctx.HasExchangeEntitlement = $true
        $ctx.HasTeamsEntitlement = $true
        $ctx.CaPolicies = ''
        $ctx.RiskPolicies = ''
        $ctx.MdoPolicyCoverage = ''
        $ctx.ForwardingTarget = ''
        foreach ($key in $Set.Keys) { $ctx.$key = $Set[$key] }
        $ctx.SkuList = [string[]]$Skus
        $monthly = [decimal]0
        foreach ($held in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $held) }
        $ctx.MonthlyCost = [math]::Round($monthly, 2)
        $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
        $ctx.LicenseFriendly = ($Skus -join '+')
        $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:lgSkuData.SuiteIncludes -DisabledPlans $null
        $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
        $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $ctx.UPN }
        if ($PSBoundParameters.ContainsKey('Ages')) {
            $ctx.LicenseStateAsOfUtc = $script:lgRun
            $ctx.LicenseStateBySku = New-LgEvidence -Ages $Ages
        }
        $available = @('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData')
        if ($Pstn) { $available += 'PstnData' }
        $tenant = @{
            SkuData = $script:lgSkuData; TenantFamily = 'Enterprise'; ReportPeriod = 'D90'
            # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            AvailableData = @($available | Where-Object { $_ -notin $DropToken })
            Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{}
            InactiveSignInDays = 30; ExoConnected = $true; MdoCoverageChecked = $true
        }
        if ($Pstn) {
            $tenant.PstnCallProfile = @{ $script:lgUpn = @{ Domestic = 0; International = 0; Unknown = 0; Total = 0; Conference = 0; DirectRouting = 0 } }
            $tenant.PstnDataComplete = $true
            $tenant.PstnDirectRoutingLoaded = $true
            $tenant.PstnDirectRoutingComplete = $true
            $tenant.PstnWindowDays = 90
        }
        foreach ($key in $TenantPatch.Keys) { $tenant[$key] = $TenantPatch[$key] }
        foreach ($key in $RemoveTenantKey) { [void]$tenant.Remove($key) }
        if ($ConfirmedAudit) {
            $family = @{ Loaded = $true; Complete = $true; PipelineObserved = $true; DaysRead = 90; RecordCount = 1 }
            $tenant.AuditLogLoaded = $true
            $tenant.AuditLogComplete = $true
            $tenant.AuditLogWindowDays = 90
            $tenant.AuditLogDaysRead = 90
            $tenant.AuditLogProfile = @{ $script:lgUpn = @{ CopilotInteractions = 12 } }
            $tenant.AuditLogFamilies = @{ powerapps = $family.Clone(); flow = $family.Clone(); copilot = $family.Clone() }
            $tenant.AuditLogIngestionEnabled = $true
            $tenant.AuditLogCoverageConfirmed = $false
            $tenant.AuditLogConfirmedFamilies = [string[]]@('copilot')
            $ctx.CopilotInteractions = 12
        }
        return @{ Ctx = $ctx; Tenant = $tenant }
    }

    # The earlier results a test hands 095, in the engine's own container.
    function script:New-LgPriorMap {
        param([object[]]$Prior = @())
        $map = [System.Collections.Generic.Dictionary[string, System.Collections.Generic.List[Recommendation]]]::new([StringComparer]::OrdinalIgnoreCase)
        foreach ($rec in $Prior) {
            if (-not $map.ContainsKey($rec.Tag)) { $map[$rec.Tag] = [System.Collections.Generic.List[Recommendation]]::new() }
            $map[$rec.Tag].Add($rec)
        }
        return $map
    }
    # An earlier card as a scenario leaves it: a tag, a figure and the stamp a later card reads.
    function script:New-LgPrior {
        param([string]$Tag, [decimal]$Savings, [string[]]$Skus = @())
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Confidence = 'High'
        if ($Skus.Count -gt 0) { $rec.Metadata = @{ FlaggedSkus = [string[]]$Skus } }
        return $rec
    }
    # 095's REAL Evaluate on a seat: its cards, nothing but real cards ($null is no card). A throw is the test's failure.
    function script:Invoke-Lg095 {
        param($Seat, [object[]]$Prior = @())
        return , @(& $script:lgDef.Evaluate $Seat.Ctx (New-LgPriorMap $Prior) $Seat.Tenant | Where-Object { $null -ne $_ })
    }
    # The cards that name $Sku in their stamp (095 writes one card per idle add-on).
    function script:Get-LgCardFor {
        param($Cards, [string]$Sku)
        return , @($Cards | Where-Object { @($_.Metadata['FlaggedSkus']) -contains $Sku })
    }
    # Several scenarios in the order given (priority order), through the engine, so each sees the cards before it.
    function script:Invoke-LgChain {
        param([string[]]$Tags, [string[]]$Skus, [hashtable]$Set = @{}, [hashtable]$Ages)
        $definitions = @($Tags | ForEach-Object { Get-LgDefinition $_ })
        $seatArgs = @{ Skus = $Skus; Set = $Set }
        if ($PSBoundParameters.ContainsKey('Ages')) { $seatArgs.Ages = $Ages }
        $seat = New-LgSeat @seatArgs
        Reset-ScenarioErrorTotal
        $recs = @(Invoke-Scenarios -Scenarios $definitions -Context $seat.Ctx -TenantContext $seat.Tenant)
        if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $($Skus -join '+')" }
        return , $recs
    }
    # A price row removed for ONE call (the catalogue is shared, so it is always put back).
    function script:Use-LgNoPrice {
        param([string]$Sku, [scriptblock]$Run)
        $prices = $script:lgSkuData.MonthlyPrices
        $had = $prices.ContainsKey($Sku)
        $saved = if ($had) { $prices[$Sku] } else { $null }
        # (The leading comma keeps the callers' array an array: a function's return unrolls it, and under strict mode .Count of a bare card is an error.)
        try { [void]$prices.Remove($Sku); return , (& $Run) } finally { if ($had) { $prices[$Sku] = $saved } }
    }
    # A synthetic standalone add-on that no named branch of the generic arm takes, priced 10.00 a month, for ONE call.
    function script:Use-LgSyntheticAddOn {
        param([scriptblock]$Run)
        $part = 'CONTOSO_SYNTHETIC_ADDON'
        try {
            $script:lgSkuData.ExpensiveStandalone[$part] = 'Contoso synthetic add-on'
            $script:lgSkuData.MonthlyPrices[$part] = [decimal]10.00
            return , (& $Run)
        } finally {
            [void]$script:lgSkuData.ExpensiveStandalone.Remove($part)
            [void]$script:lgSkuData.MonthlyPrices.Remove($part)
        }
    }

    # -- the texts the arms wrote before the grace rule, and the words of the deferral --
    function script:Expand-LgMaster {
        param([string]$Template, [string]$Notes, [int]$LeadWindow = 90)
        $text = $Template.Replace('{notes}', $Notes).Replace('{w}', [string]$LeadWindow)
        return [regex]::Replace($text, '\{eur:(?<n>\d[\d,]*\.\d{2})\}', [System.Text.RegularExpressions.MatchEvaluator] {
            param($m)
            Get-LgEur ([decimal]::Parse($m.Groups['n'].Value, [System.Globalization.CultureInfo]::InvariantCulture))
        })
    }
    # The arm's lead sentence: the absence fact, the first sentence of the card it wrote before.
    function script:Get-LgLead {
        param([string]$Text)
        $at = $Text.IndexOf('. ', [StringComparison]::Ordinal)
        if ($at -lt 0) { throw "no sentence end in: $Text" }
        return $Text.Substring(0, $at + 1)
    }
    # The window as the deferral sentence words it, per arm kind.
    function script:Get-LgPhrase {
        param([string]$Kind, [int]$Window)
        switch ($Kind) {
            'report' { return "the whole $Window-day window this check reads" }
            'calllog' { return "the whole $Window-day call log window this check reads" }
            'activation' { return 'the 30 days this check allows before it reads a missing activation as unused' }
            default { throw "unknown kind '$Kind'" }
        }
    }
    function script:Get-LgDays {
        param([int]$Count)
        if ($Count -eq 1) { return '1 day' }
        return "$Count days"
    }

    # A card the arm booked (or hedged at Savings 0) before the rule: its text, its figure, its confidence, its tier, its stamp and nothing else.
    function script:Assert-LgBooked {
        param($Card, [string]$Sku, [string]$Text, [decimal]$Savings, [string]$Confidence, [string]$What)
        $Card | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
        $Card.Text | Should -BeExactly $Text -Because "$What : the text"
        $Card.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
        $Card.Savings | Should -Be $Savings -Because "$What : the figure"
        $Card.Confidence | Should -BeExactly $Confidence -Because "$What : the confidence"
        $Card.Tier | Should -Be 2 -Because "$What : the tier"
        $Card.Tag | Should -BeExactly 'INACTIVE_ADDON' -Because "$What : the tag"
        (@($Card.Metadata.Keys) -join ',') | Should -BeExactly 'FlaggedSkus' -Because "$What : a card that is not deferred carries the stamp and no grace key"
        @($Card.Metadata['FlaggedSkus']) | Should -Be @($Sku) -Because "$What : the stamp"
    }
    # One card is the other card: text, figure, confidence, tier, tag and metadata.
    function script:Assert-LgSameCard {
        param($Actual, $Expected, [string]$What)
        $Actual | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
        $Actual.Text | Should -BeExactly $Expected.Text -Because "$What : the text"
        $Actual.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
        $Actual.Savings | Should -Be $Expected.Savings -Because "$What : the figure"
        $Actual.Confidence | Should -BeExactly $Expected.Confidence -Because "$What : the confidence"
        $Actual.Tier | Should -Be $Expected.Tier -Because "$What : the tier"
        $Actual.Tag | Should -BeExactly $Expected.Tag -Because "$What : the tag"
        ((@($Actual.Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly ((@($Expected.Metadata.Keys) | Sort-Object) -join ',') -Because "$What : the metadata keys"
        @($Actual.Metadata['FlaggedSkus']) | Should -Be @($Expected.Metadata['FlaggedSkus']) -Because "$What : the stamp"
    }
    # The deferred card: Savings 0, Review, Tier 2, the stamp AND the grace facts in the metadata, and the text WHOLE -- the arm's lead, the
    # measurement caveat it keeps (-Mid: what the booked card says between the lead and the activity note about what these reports cannot
    # show), the activity note, the audit sentence (when the log speaks), the caveat that follows them (-Tail: the Teams Premium attendee
    # sentence), then exactly the three deferral sentences with the days held and left, the window in the arm's words and the figure removal
    # would free. The booking sentences are gone, and every bullet the dashboards will cut is a capitalised, period-terminated sentence of
    # at most 40 words (the caveats are bullets of their own).
    function script:Assert-LgDeferred {
        param($Card, [string]$Sku, [int]$Window, [int]$Held, [int]$Remaining, [string]$Lead, [string]$Notes, [string]$Phrase, [decimal]$Cost, [string]$What, [string]$AuditNote = '', [string]$Mid = '', [string]$Tail = '')
        $Card | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
        $Card.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
        $Card.Savings | Should -Be 0 -Because "$What : a deferred card books nothing"
        $Card.Confidence | Should -BeExactly 'Review' -Because "$What : the confidence"
        $Card.Tier | Should -Be 2 -Because "$What : the tier"
        $Card.Tag | Should -BeExactly 'INACTIVE_ADDON' -Because "$What : the tag"
        @($Card.Metadata['FlaggedSkus']) | Should -Be @($Sku) -Because "$What : the stamp stays, so the later readers of it stand down"
        $Card.Metadata['GraceDeferred'] | Should -BeOfType ([bool]) -Because "$What : GraceDeferred is a real bool"
        $Card.Metadata['GraceDeferred'] | Should -Be $true -Because "$What : GraceDeferred"
        $Card.Metadata['GraceWindowDays'] | Should -BeOfType ([int]) -Because "$What : GraceWindowDays is an [int]"
        $Card.Metadata['GraceWindowDays'] | Should -Be $Window -Because "$What : the window"
        $Card.Metadata['GraceDaysHeld'] | Should -BeOfType ([int]) -Because "$What : GraceDaysHeld is an [int]"
        $Card.Metadata['GraceDaysHeld'] | Should -Be $Held -Because "$What : the days held"
        $Card.Metadata['GraceDaysRemaining'] | Should -BeOfType ([int]) -Because "$What : GraceDaysRemaining is an [int]"
        $Card.Metadata['GraceDaysRemaining'] | Should -Be $Remaining -Because "$What : the days remaining"
        ((@($Card.Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly 'FlaggedSkus,GraceDaysHeld,GraceDaysRemaining,GraceDeferred,GraceWindowDays' -Because "$What : the metadata keys"

        $deferral = Get-LicenseGraceDeferralText -Grace @{ Deferred = $true; DaysHeld = $Held; DaysRemaining = $Remaining } -WindowPhrase $Phrase -AnnualCost $Cost
        $deferral | Should -Not -BeNullOrEmpty -Because "$What : non-vacuity, the deferral text exists"
        $Card.Text | Should -BeExactly ($Lead + $Mid + $Notes + $AuditNote + $Tail + $deferral) -Because "$What : the lead, the measurement caveat, the notes, the audit sentence, the caveat that follows them, then the deferral and nothing else"
        # the measurement caveats stay: what the reports cannot show is as true of a new licence as of an old one
        foreach ($caveat in @($Mid, $Tail)) {
            if ($caveat) { $Card.Text.Contains($caveat) | Should -BeTrue -Because "$What : the measurement caveat stays on the deferred card: $caveat" }
        }
        # the facts in words, independent of how the helper composes them
        $heldWords = if ($Held -eq 0) { 'less than a day ago' } else { "$(Get-LgDays $Held) ago" }
        $Card.Text.Contains("last changed $heldWords") | Should -BeTrue -Because "$What : the days held"
        $Card.Text.Contains($Phrase) | Should -BeTrue -Because "$What : the window in the arm's words"
        $Card.Text.Contains("again in $(Get-LgDays $Remaining)") | Should -BeTrue -Because "$What : the days left"
        $Card.Text.Contains("$(Get-LgEur $Cost)/yr") | Should -BeTrue -Because "$What : what removing it would free"
        $Card.Text.Contains('not necessarily when the license was first assigned') | Should -BeTrue -Because "$What : the date is a state change, not the first assignment"
        foreach ($booking in @('Annual cost', 'saves', 'Savings:', 'Option 1', 'Option 2', 'Potential', 'candidate for reclaim')) {
            $Card.Text.Contains($booking) | Should -BeFalse -Because "$What : no booking voice ($booking)"
        }
        # the dashboards cut a body into bullets here; every one must be a whole sentence of at most 40 words
        $bullets = @([regex]::Split($Card.Text.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])'))
        $bullets.Count | Should -BeGreaterOrEqual 4 -Because "$What : the lead and the three deferral sentences, at least"
        foreach ($bullet in $bullets) {
            $bullet | Should -Match '^[A-Z0-9]' -Because "$What : every bullet begins with a capital or a digit: $bullet"
            $bullet | Should -Match '\.$' -Because "$What : every bullet ends with a full stop: $bullet"
            @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$What : at most 40 words: $bullet"
        }
        # a caveat is a bullet of its own, so the dashboards show it as one
        foreach ($caveat in @($Mid, $Tail)) {
            if ($caveat) { ($bullets -ccontains $caveat.Trim()) | Should -BeTrue -Because "$What : the caveat is a whole bullet: $caveat" }
        }
        # the stamp is read as a claim by the one helper the later readers call
        Test-SkuClaimedByPrior -PriorResults (New-LgPriorMap @($Card)) -Tags @('INACTIVE_ADDON') -Sku $Sku -HoldSafe | Should -BeTrue -Because "$What : Test-SkuClaimedByPrior reads presence, so the deferred card still claims $Sku"
    }
}

Describe 'Per-window grace on 095 -- every arm and every sub-arm' {
    It '<Arm>: a licence whose own state changed 5 days ago is deferred -- Savings 0, Review, Tier 2, the absence fact, the activity note, the three deferral sentences, the stamp stays' -ForEach $lgCases {
        $seat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 5 }
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku $Sku
        $card.Count | Should -Be 1 -Because "095 writes exactly one card for $Sku"
        $lead = Get-LgLead (Expand-LgMaster -Template $Master -Notes $Notes)
        Assert-LgDeferred -Card $card[0] -Sku $Sku -Window $Window -Held 5 -Remaining ($Window - 5) -Lead $lead -Mid $Mid -Tail $Tail -Notes $Notes -Phrase (Get-LgPhrase -Kind $Kind -Window $Window) -Cost $Cost -What $Arm
    }

    It '<Arm>: a licence held for 400 days books the card it booked before, byte for byte as the same seat with no evidence (the control)' -ForEach $lgCases {
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1 -Because "the control seat gets one card for $Sku"
        Assert-LgBooked -Card $control[0] -Sku $Sku -Text (Expand-LgMaster -Template $Master -Notes $Notes) -Savings $Booked -Confidence $Confidence -What "$Arm control"
        $matureSeat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 400 }
        $graceRead = Get-LicenseGraceForSku -Ctx $matureSeat.Ctx -Sku $Sku -WindowDays $Window
        $graceRead.Quality | Should -BeExactly 'Valid' -Because 'non-vacuity: the 400-day date was read as a believable date'
        $graceRead.Deferred | Should -BeOfType ([bool])
        $graceRead.Deferred | Should -Be $false -Because "non-vacuity: 400 days is past the $Window-day window, so the evidence defers nothing and the card is today's"
        $mature = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $matureSeat) -Sku $Sku
        $mature.Count | Should -Be 1
        Assert-LgSameCard -Actual $mature[0] -Expected $control[0] -What "$Arm at 400 days"
    }

    It '<Arm>: one second inside the window it is still deferred, with 1 day remaining' -ForEach $lgCases {
        $age = [timespan]::FromDays($Window) - [timespan]::FromSeconds(1)
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = $age })) -Sku $Sku
        $card.Count | Should -Be 1
        $lead = Get-LgLead (Expand-LgMaster -Template $Master -Notes $Notes)
        Assert-LgDeferred -Card $card[0] -Sku $Sku -Window $Window -Held ($Window - 1) -Remaining 1 -Lead $lead -Mid $Mid -Tail $Tail -Notes $Notes -Phrase (Get-LgPhrase -Kind $Kind -Window $Window) -Cost $Cost -What "$Arm at the window less a second"
    }

    It '<Arm>: at the full window, and a second past it, the licence has had its whole window and is not deferred' -ForEach $lgCases {
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        foreach ($age in @([timespan]::FromDays($Window), ([timespan]::FromDays($Window) + [timespan]::FromSeconds(1)))) {
            $seat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = $age }
            $graceRead = Get-LicenseGraceForSku -Ctx $seat.Ctx -Sku $Sku -WindowDays $Window
            $graceRead.Quality | Should -BeExactly 'Valid' -Because "non-vacuity: the date at $age was read as a believable date"
            $graceRead.ElapsedDays | Should -BeGreaterOrEqual $Window -Because 'non-vacuity: the licence is exactly at, or a second past, the window'
            $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku $Sku
            $card.Count | Should -Be 1
            Assert-LgSameCard -Actual $card[0] -Expected $control[0] -What "$Arm at $age"
        }
    }

    It '<Arm>: <Variant> keeps today''s decision -- the card of the same seat with no evidence' -ForEach $lgUnknownCases {
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $seat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = $Spec }
        $seat.Ctx.LicenseStateBySku[$Sku] | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the licence has a row in the evidence map'
        $seat.Ctx.LicenseStateBySku[$Sku].Quality | Should -BeExactly $Quality -Because "non-vacuity: the real builder reads $Variant as $Quality"
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku $Sku
        $card.Count | Should -Be 1
        Assert-LgSameCard -Actual $card[0] -Expected $control[0] -What "$Arm with $Variant"
    }

    It '<Arm>: a context that carries no licence-state evidence at all (a clock of $null, an empty map) books the card it booked before' -ForEach $lgCases {
        $withRows = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $legacy = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken
        $legacy.Ctx.LicenseStateAsOfUtc | Should -BeNullOrEmpty -Because 'non-vacuity: the class default is no clock'
        @($legacy.Ctx.LicenseStateBySku.Keys).Count | Should -Be 0 -Because 'non-vacuity: the class default is an empty map'
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $legacy) -Sku $Sku
        $card.Count | Should -Be 1
        Assert-LgSameCard -Actual $card[0] -Expected $withRows[0] -What "$Arm on a legacy context"
    }

    It '<Arm>: another licence''s date never holds or releases this one -- a recent suite beside a mature add-on books, a mature suite beside a recent add-on defers' -ForEach $lgCases {
        $other = @($Skus | Where-Object { $_ -ne $Sku })[0]
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $released = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $other = 5; $Sku = 400 })) -Sku $Sku
        $released.Count | Should -Be 1
        Assert-LgSameCard -Actual $released[0] -Expected $control[0] -What "$Arm, $other recent and the add-on mature"
        # no row at all for the add-on while another licence has a recent one: the add-on is unknown, not young
        $noRowSeat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $other = 5 }
        $noRowSeat.Ctx.LicenseStateBySku.ContainsKey($Sku) | Should -Be $false -Because 'non-vacuity: the add-on has no row'
        $noRow = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $noRowSeat) -Sku $Sku
        $noRow.Count | Should -Be 1
        Assert-LgSameCard -Actual $noRow[0] -Expected $control[0] -What "$Arm, $other recent and no row for the add-on"
        $held = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $other = 400; $Sku = 5 })) -Sku $Sku
        $held.Count | Should -Be 1
        Assert-LgDeferred -Card $held[0] -Sku $Sku -Window $Window -Held 5 -Remaining ($Window - 5) -Lead (Get-LgLead (Expand-LgMaster -Template $Master -Notes $Notes)) -Mid $Mid -Tail $Tail -Notes $Notes -Phrase (Get-LgPhrase -Kind $Kind -Window $Window) -Cost $Cost -What "$Arm, $other mature and the add-on recent"
    }

    It '<Arm>: the confirmed audit log''s sentence stays right after the activity note on the deferred card, before the caveat that follows it and the deferral' -ForEach @($lgByArm['tp-high'], $lgByArm['tp-review'], $lgByArm['audio-conferencing'], $lgByArm['visio-downgrade'], $lgByArm['generic-visio-web']) {
        $seat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 5 } -ConfirmedAudit
        (Get-AuditLogUseItem -Ctx $seat.Ctx -Tenant $seat.Tenant) | Should -BeExactly '12 Copilot interactions observed in the last 90 days' -Because 'non-vacuity: the audit log speaks on this seat'
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku $Sku
        $card.Count | Should -Be 1
        $lead = Get-LgLead (Expand-LgMaster -Template $Master -Notes $Notes)
        Assert-LgDeferred -Card $card[0] -Sku $Sku -Window $Window -Held 5 -Remaining ($Window - 5) -Lead $lead -Mid $Mid -Tail $Tail -Notes $Notes -AuditNote ' The audit log shows 12 Copilot interactions observed in the last 90 days.' `
            -Phrase (Get-LgPhrase -Kind $Kind -Window $Window) -Cost $Cost -What "$Arm with the audit sentence"
    }
}

Describe 'Per-window grace on 095 -- the deferred card keeps what the audit cannot measure and drops only the booking sentences' {
    It '<Arm>: the measurement caveat of the booked card is on the deferred card of the same seat, in the same place, and "Annual cost:" is not' -ForEach $lgSharedCaveatRows {
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $deferredSeat = New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 5 }
        @($deferredSeat.Tenant.AvailableData) | Should -Not -Contain 'PbiActivityData' -Because 'non-vacuity: the Power BI activity log was not read, so 095 answers for a Power BI licence (176 and 178 do not)'
        $deferred = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $deferredSeat) -Sku $Sku
        $deferred.Count | Should -Be 1
        $control[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because 'non-vacuity: the control is the booked card'
        $deferred[0].Metadata['GraceDeferred'] | Should -Be $true -Because 'non-vacuity: the recent licence is deferred'
        $Mid | Should -Not -BeNullOrEmpty -Because 'non-vacuity: this arm has a caveat to keep'
        $control[0].Text.Contains('Annual cost:') | Should -BeTrue -Because 'non-vacuity: the booked card has the booking sentence'
        $deferred[0].Text.Contains('Annual cost:') | Should -BeFalse -Because 'the booking sentence goes'
        foreach ($side in @(@{ Name = 'booked'; Card = $control[0] }, @{ Name = 'deferred'; Card = $deferred[0] })) {
            $text = $side.Card.Text
            $atMid = $text.IndexOf($Mid, [StringComparison]::Ordinal)
            $atNotes = $text.IndexOf($Notes, [StringComparison]::Ordinal)
            $atMid | Should -BeGreaterThan 0 -Because "$Arm, $($side.Name) card: the caveat is on it: $Mid"
            $atNotes | Should -BeGreaterThan 0 -Because "$Arm, $($side.Name) card: the activity note is on it"
            $atMid | Should -BeLessThan $atNotes -Because "$Arm, $($side.Name) card: the caveat comes before the activity note"
            if ($Tail) {
                $atTail = $text.IndexOf($Tail, [StringComparison]::Ordinal)
                $atTail | Should -BeGreaterThan $atNotes -Because "$Arm, $($side.Name) card: the attendee caveat comes after the activity note: $Tail"
            }
        }
    }

    It '<Arm>: what only a booked card says is on the booked card of the seat and not on its deferred card' -ForEach $lgBookingRows {
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $deferred = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 5 })) -Sku $Sku
        $deferred.Count | Should -Be 1
        $deferred[0].Metadata['GraceDeferred'] | Should -Be $true -Because 'non-vacuity: the recent licence is deferred'
        @($Gone).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the row names what goes'
        foreach ($piece in $Gone) {
            $control[0].Text.Contains($piece) | Should -BeTrue -Because "non-vacuity: the booked card says: $piece"
            $deferred[0].Text.Contains($piece) | Should -BeFalse -Because "the deferred card does not say: $piece"
        }
    }

    It 'audio-conferencing, <Name>: the deferred card keeps the sentence that says the user does place phone calls, between the lead and the activity note, where the booked card has it' -ForEach @(
        @{ Name = 'calling-plan and Direct Routing calls'; CallProfile = @{ Domestic = 3; International = 0; Unknown = 0; Total = 3; Conference = 0; DirectRouting = 2 }
           Calls = ' The user does place phone calls (3 calling-plan/PSTN calls, 2 Direct Routing calls in the window), but phone calls do not use Audio Conferencing -- only meeting dial-in does, and none was recorded.' }
        @{ Name = 'one calling-plan call'; CallProfile = @{ Domestic = 1; International = 0; Unknown = 0; Total = 1; Conference = 0; DirectRouting = 0 }
           Calls = ' The user does place phone calls (1 calling-plan/PSTN call in the window), but phone calls do not use Audio Conferencing -- only meeting dial-in does, and none was recorded.' }
    ) {
        $sku = 'MCOMEETADV'
        $skus = @('SPE_E3', 'MCOMEETADV')
        $patch = @{ PstnCallProfile = @{ $script:lgUpn = $CallProfile } }
        $lead = 'Microsoft 365 Audio Conferencing add-on assigned, but the PSTN call log (conference dial-in/out rows included) records no Audio Conferencing dial-in in the last 90 days.'
        $bookingSentence = ' Audio Conferencing lets participants join Teams meetings by phone -- with none recorded, this add-on may be a candidate for reclaim.'
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Pstn -TenantPatch $patch -Ages @{})) -Sku $sku
        $control.Count | Should -Be 1
        Assert-LgBooked -Card $control[0] -Sku $sku -Text ($lead + $Calls + $bookingSentence + $script:lgMailNote + " Annual cost: $(Get-LgEur 27.72d).") -Savings 27.72d -Confidence 'Medium' -What "audio-conferencing control, $Name"
        $deferred = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Pstn -TenantPatch $patch -Ages @{ $sku = 5 })) -Sku $sku
        $deferred.Count | Should -Be 1
        Assert-LgDeferred -Card $deferred[0] -Sku $sku -Window 90 -Held 5 -Remaining 85 -Lead $lead -Mid $Calls -Notes $script:lgMailNote -Phrase (Get-LgPhrase -Kind 'calllog' -Window 90) -Cost 27.72d -What "audio-conferencing with calls, $Name"
        $mature = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Pstn -TenantPatch $patch -Ages @{ $sku = 400 })) -Sku $sku
        $mature.Count | Should -Be 1
        Assert-LgSameCard -Actual $mature[0] -Expected $control[0] -What "audio-conferencing with calls, $Name, at 400 days"
    }
}

Describe 'Per-window grace on 095 -- each arm judges on the window its own check reads' {
    It '<Arm> at <Setting>, a licence <Age> days old: <Expect> (the window is <Window> days)' -ForEach @($lgReportRows + $lgCallLogRows + $lgActivationRows) {
        $seatArgs = @{ Skus = $Skus; Set = $Set; Pstn = $Pstn; DropToken = $DropToken; TenantPatch = $TenantPatch; RemoveTenantKey = $RemoveTenantKey }
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat @seatArgs -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $masterText = Expand-LgMaster -Template $Master -Notes $Notes -LeadWindow $LeadWindow
        Assert-LgBooked -Card $control[0] -Sku $Sku -Text $masterText -Savings $Booked -Confidence $Confidence -What "$Arm control at $Setting"
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat @seatArgs -Ages @{ $Sku = $Age })) -Sku $Sku
        $card.Count | Should -Be 1
        if ($Expect -eq 'deferred') {
            Assert-LgDeferred -Card $card[0] -Sku $Sku -Window $Window -Held ([int][math]::Floor([double]$Age)) -Remaining ([int][math]::Ceiling([double]($Window - $Age))) -Lead (Get-LgLead $masterText) -Mid $Mid -Tail $Tail -Notes $Notes `
                -Phrase (Get-LgPhrase -Kind $Kind -Window $Window) -Cost $Cost -What "$Arm at $Setting"
        } else {
            Assert-LgSameCard -Actual $card[0] -Expected $control[0] -What "$Arm at $Setting"
        }
    }

    It '<Arm>: a report period with no digits leaves the window unknown, so a recent licence is not deferred -- it has the card of the same seat with no evidence' -ForEach @($lgByArm['tp-high'], $lgByArm['generic-visio-web']) {
        $seatArgs = @{ Skus = $Skus; Set = $Set; Pstn = $Pstn; DropToken = $DropToken; TenantPatch = @{ ReportPeriod = 'ALL' } }
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat @seatArgs -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $seat = New-LgSeat @seatArgs -Ages @{ $Sku = 5 }
        $seat.Tenant.ReportPeriod | Should -BeExactly 'ALL' -Because 'non-vacuity: the tenant carries the unreadable period'
        $seat.Ctx.LicenseStateBySku[$Sku].Quality | Should -BeExactly 'Valid' -Because 'non-vacuity: the recent date itself is believable'
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku $Sku
        $card.Count | Should -Be 1
        Assert-LgSameCard -Actual $card[0] -Expected $control[0] -What "$Arm with an unreadable report period"
        $card[0].Metadata.ContainsKey('GraceDeferred') | Should -Be $false -Because 'a licence is never deferred without a window'
    }
}

Describe 'Per-window grace on 095 -- what the rule leaves exactly as it was' {
    It 'positive use stays positive: <Name> gives no card with a recent licence, as it gives none with no evidence' -ForEach $lgPositiveRows {
        $without = Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -TenantPatch $TenantPatch -Ages @{})
        (Get-LgCardFor -Cards $without -Sku $Sku).Count | Should -Be 0 -Because 'non-vacuity: today the arm gives no card here'
        $recent = Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -TenantPatch $TenantPatch -Ages @{ $Sku = 5 })
        (Get-LgCardFor -Cards $recent -Sku $Sku).Count | Should -Be 0 -Because 'an arm that does not fire today does not fire because the licence is new'
    }

    It 'the Savings-0 hedge arm is not touched: <Name> -- the recent licence has the card of the same seat with no evidence' -ForEach $lgHedgeRows {
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -TenantPatch $TenantPatch -Ages @{})) -Sku $Sku
        $control.Count | Should -Be 1
        $control[0].Savings | Should -BeOfType ([decimal])
        $control[0].Savings | Should -Be 0 -Because 'non-vacuity: this arm books nothing today'
        $control[0].Text.Contains($Marker) | Should -BeTrue -Because 'non-vacuity: the seat reached the hedge arm this row names'
        foreach ($age in @(5, 400)) {
            $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -TenantPatch $TenantPatch -Ages @{ $Sku = $age })) -Sku $Sku
            $card.Count | Should -Be 1
            Assert-LgSameCard -Actual $card[0] -Expected $control[0] -What "$Name at $age days"
            $card[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because 'a hedge card is not a deferred card'
        }
    }

    It 'the VoIP-proxy suppression is not touched: an Audio Conferencing holder who calls on Teams, with no call log, gets no card at any age' {
        foreach ($ages in @(@{}, @{ MCOMEETADV = 5 }, @{ MCOMEETADV = 400 })) {
            $seat = New-LgSeat -Skus @('SPE_E3', 'MCOMEETADV') -Set @{ EmailTotal = 120; TeamsCalls = 3 } -Ages $ages
            (Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku 'MCOMEETADV').Count | Should -Be 0
        }
    }

    It 'a shared mailbox, a room or a phone device holding Audio Conferencing gets no card, however new the licence is' -ForEach @(
        @{ Property = 'IsSharedMailbox' }
        @{ Property = 'IsRoomOrEquipment' }
        @{ Property = 'IsPhoneResource' }
    ) {
        foreach ($ages in @(@{}, @{ MCOMEETADV = 5 })) {
            $seat = New-LgSeat -Skus @('SPE_E3', 'MCOMEETADV') -Set @{ EmailTotal = 120; $Property = $true } -Pstn -Ages $ages
            (Get-LgCardFor -Cards (Invoke-Lg095 -Seat $seat) -Sku 'MCOMEETADV').Count | Should -Be 0
        }
    }

    It 'the price guard comes first: an add-on with no list price gets no card at any age (<Arm>)' -ForEach @(
        @{ Arm = 'Teams Premium'; Sku = 'M365_TEAMS_PREMIUM'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Pstn = $false }
        @{ Arm = 'Audio Conferencing'; Sku = 'MCOMEETADV'; Skus = @('SPE_E3', 'MCOMEETADV'); Pstn = $true }
        @{ Arm = 'Visio activation'; Sku = 'VISIOCLIENT'; Skus = @('EXCHANGESTANDARD', 'VISIOCLIENT'); Pstn = $false }
        @{ Arm = 'generic'; Sku = 'VISIOONLINE_PLAN1'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Pstn = $false }
    ) {
        foreach ($ages in @(@{}, @{ $Sku = 5 }, @{ $Sku = 400 })) {
            $seat = New-LgSeat -Skus $Skus -Set @{ EmailTotal = 120 } -Pstn:$Pstn -Ages $ages
            $cards = Use-LgNoPrice -Sku $Sku -Run { Invoke-Lg095 -Seat $seat }
            (Get-LgCardFor -Cards $cards -Sku $Sku).Count | Should -Be 0 -Because "$Sku has no price, so no arm writes a card for it"
        }
        # non-vacuity: the same seat with the price row back writes its card
        (Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set @{ EmailTotal = 120 } -Pstn:$Pstn -Ages @{ $Sku = 400 })) -Sku $Sku).Count | Should -Be 1
    }

    It 'the earlier stand-downs come first: after <Name> no card is written, however new the licence is (<Arm>)' -ForEach @(
        foreach ($stand in $lgStandDownRows) {
            foreach ($arm in @('tp-high', 'audio-conferencing', 'visio-downgrade', 'generic-visio-web')) { New-LgRow $lgByArm[$arm] $stand }
        }
    ) {
        $prior = @(New-LgPrior -Tag $PriorTag -Savings $PriorSavings -Skus $PriorSkus)
        $control = Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{}) -Prior $prior
        $control.Count | Should -Be 0 -Because "non-vacuity: today 095 writes nothing after $Name"
        $recent = Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 5 }) -Prior $prior
        $recent.Count | Should -Be 0
    }

    It 'a duplicate claim on the add-on (070) skips the card on a recent licence, and the claim stands (<Arm>)' -ForEach @(
        $lgByArm['tp-high'], $lgByArm['audio-conferencing'], $lgByArm['visio-downgrade'], $lgByArm['generic-visio-web']
    ) {
        $claim = @(New-LgPrior -Tag 'DUPLICATE' -Savings 100d -Skus @($Sku))
        $control = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{}) -Prior $claim) -Sku $Sku
        $control.Count | Should -Be 0 -Because 'non-vacuity: the loop-top guard skips a claimed add-on today'
        $recent = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $Skus -Set $Set -Pstn:$Pstn -DropToken $DropToken -Ages @{ $Sku = 5 }) -Prior $claim) -Sku $Sku
        $recent.Count | Should -Be 0 -Because 'the grace rule sits inside the arm, after the claim guard: a claimed duplicate is not turned into a deferred card'
    }
}

Describe 'Per-window grace on 095 -- every licence has its own clock' {
    BeforeAll {
        # Two add-ons the quiet seat reaches through different arms: the Teams Premium organiser arm and the generic arm.
        $script:lgTpMaster = 'Add-on license assigned but organized 0 meetings in the last 90 days. Premium features are organizer-driven.{notes} Annual cost: {eur:104.40}.'
        $script:lgVisioMaster = 'Add-on license assigned but no app/SharePoint activity detected. Visio web app usage is not captured by the reports this tool collects -- verify before removing.{notes} Annual cost: {eur:51.60}.'
        # What each deferred card keeps between its lead and the activity note (the measurement caveat of the booked card above).
        $script:lgTpMid = ' Premium features are organizer-driven.'
        $script:lgVisioMid = ' Visio web app usage is not captured by the reports this tool collects -- verify before removing.'
    }

    It 'Teams Premium recent and Visio Plan 1 mature on one seat: the first is deferred, the second books what it booked' {
        $skus = @('SPE_E3', 'M365_TEAMS_PREMIUM', 'VISIOONLINE_PLAN1')
        $cards = Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Ages @{ M365_TEAMS_PREMIUM = 5; VISIOONLINE_PLAN1 = 400 })
        $cards.Count | Should -Be 2
        $tp = Get-LgCardFor -Cards $cards -Sku 'M365_TEAMS_PREMIUM'
        $visio = Get-LgCardFor -Cards $cards -Sku 'VISIOONLINE_PLAN1'
        $tp.Count | Should -Be 1
        $visio.Count | Should -Be 1
        Assert-LgDeferred -Card $tp[0] -Sku 'M365_TEAMS_PREMIUM' -Window 90 -Held 5 -Remaining 85 -Lead (Get-LgLead (Expand-LgMaster -Template $script:lgTpMaster -Notes $script:lgMailNote)) -Mid $script:lgTpMid -Notes $script:lgMailNote -Phrase (Get-LgPhrase -Kind 'report' -Window 90) -Cost 104.40d -What 'Teams Premium, recent'
        Assert-LgBooked -Card $visio[0] -Sku 'VISIOONLINE_PLAN1' -Text (Expand-LgMaster -Template $script:lgVisioMaster -Notes $script:lgMailNote) -Savings 51.60d -Confidence 'Review' -What 'Visio Plan 1, mature'
    }

    It 'the reverse -- Teams Premium mature and Visio Plan 1 recent: the first books High, the second is deferred' {
        $skus = @('SPE_E3', 'M365_TEAMS_PREMIUM', 'VISIOONLINE_PLAN1')
        $cards = Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Ages @{ M365_TEAMS_PREMIUM = 400; VISIOONLINE_PLAN1 = 5 })
        $cards.Count | Should -Be 2
        $tp = Get-LgCardFor -Cards $cards -Sku 'M365_TEAMS_PREMIUM'
        $visio = Get-LgCardFor -Cards $cards -Sku 'VISIOONLINE_PLAN1'
        $tp.Count | Should -Be 1
        $visio.Count | Should -Be 1
        Assert-LgBooked -Card $tp[0] -Sku 'M365_TEAMS_PREMIUM' -Text (Expand-LgMaster -Template $script:lgTpMaster -Notes $script:lgMailNote) -Savings 104.40d -Confidence 'High' -What 'Teams Premium, mature'
        Assert-LgDeferred -Card $visio[0] -Sku 'VISIOONLINE_PLAN1' -Window 90 -Held 5 -Remaining 85 -Lead (Get-LgLead (Expand-LgMaster -Template $script:lgVisioMaster -Notes $script:lgMailNote)) -Mid $script:lgVisioMid -Notes $script:lgMailNote -Phrase (Get-LgPhrase -Kind 'report' -Window 90) -Cost 51.60d -What 'Visio Plan 1, recent'
    }

    It 'both recent: both are deferred, each by its own days' {
        $skus = @('SPE_E3', 'M365_TEAMS_PREMIUM', 'VISIOONLINE_PLAN1')
        $cards = Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Ages @{ M365_TEAMS_PREMIUM = 5; VISIOONLINE_PLAN1 = 40 })
        $tp = Get-LgCardFor -Cards $cards -Sku 'M365_TEAMS_PREMIUM'
        $visio = Get-LgCardFor -Cards $cards -Sku 'VISIOONLINE_PLAN1'
        $tp.Count | Should -Be 1
        $visio.Count | Should -Be 1
        $tp[0].Metadata['GraceDaysHeld'] | Should -Be 5
        $tp[0].Metadata['GraceDaysRemaining'] | Should -Be 85
        $visio[0].Metadata['GraceDaysHeld'] | Should -Be 40
        $visio[0].Metadata['GraceDaysRemaining'] | Should -Be 50
    }

    It 'one seat, two windows: Visio Plan 2 (30 days) and Visio Plan 1 (the report period) at 45 days -- the first books, the second is deferred' {
        $skus = @('EXCHANGESTANDARD', 'VISIOCLIENT', 'VISIOONLINE_PLAN1')
        $cards = Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Ages @{ VISIOCLIENT = 45; VISIOONLINE_PLAN1 = 45 })
        $desktop = Get-LgCardFor -Cards $cards -Sku 'VISIOCLIENT'
        $web = Get-LgCardFor -Cards $cards -Sku 'VISIOONLINE_PLAN1'
        $desktop.Count | Should -Be 1
        $web.Count | Should -Be 1
        $desktop[0].Savings | Should -BeOfType ([decimal])
        $desktop[0].Savings | Should -Be 156.00 -Because 'the activation arm judges on 30 days and the licence is 45 days old'
        $desktop[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
        $web[0].Savings | Should -BeOfType ([decimal])
        $web[0].Savings | Should -Be 0 -Because 'the generic arm judges on the 90-day report period and the licence is 45 days old'
        $web[0].Metadata['GraceWindowDays'] | Should -Be 90
        $web[0].Metadata['GraceDaysRemaining'] | Should -Be 45
    }

    It 'one seat, two windows: Teams Premium (the report period, 90) and Audio Conferencing (a 60-day call log) at 70 days -- the first is deferred, the second books' {
        $skus = @('SPE_E3', 'M365_TEAMS_PREMIUM', 'MCOMEETADV')
        $cards = Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -Pstn -TenantPatch @{ PstnWindowDays = 60 } -Ages @{ M365_TEAMS_PREMIUM = 70; MCOMEETADV = 70 })
        $tp = Get-LgCardFor -Cards $cards -Sku 'M365_TEAMS_PREMIUM'
        $audio = Get-LgCardFor -Cards $cards -Sku 'MCOMEETADV'
        $tp.Count | Should -Be 1
        $audio.Count | Should -Be 1
        $tp[0].Savings | Should -BeOfType ([decimal])
        $tp[0].Savings | Should -Be 0
        $tp[0].Metadata['GraceWindowDays'] | Should -Be 90
        $audio[0].Savings | Should -BeOfType ([decimal])
        $audio[0].Savings | Should -Be 27.72d
        $audio[0].Text.Contains('in the last 60 days.') | Should -BeTrue -Because 'the booked card prints the call log window actually read'
    }

    It 'the account-wide LastLicenseChange date never holds a mature add-on' {
        $set = @{ EmailTotal = 120; LastLicenseChange = '2026-11-02' }
        $card = Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus @('SPE_E3', 'M365_TEAMS_PREMIUM') -Set $set -Ages @{ M365_TEAMS_PREMIUM = 400; SPE_E3 = 1 })) -Sku 'M365_TEAMS_PREMIUM'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeOfType ([decimal])
        $card[0].Savings | Should -Be 104.40d
        $card[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
    }
}

Describe 'Per-window grace on 095 -- the generic arm''s fall-through branch (an add-on no named branch takes)' {
    It 'books High where the app report was read and Review where it was not -- and a recent licence defers to Review either way' -ForEach @(
        @{ Name = 'the app report was read'; DropToken = [string[]]@(); Confidence = 'High'; Claim = 'no app/SharePoint activity detected' }
        @{ Name = 'the app report was not read'; DropToken = [string[]]@('M365AppUsageData'); Confidence = 'Review'; Claim = 'no SharePoint activity detected; M365 desktop/web/mobile app usage could not be measured this run (the M365 Apps usage report was unavailable)' }
    ) {
        $sku = 'CONTOSO_SYNTHETIC_ADDON'
        $skus = @('SPE_E3', $sku)
        $cost = 120.00d
        $bookedText = "Add-on license assigned but $Claim.$($script:lgMailNote) Annual cost: $(Get-LgEur $cost)."
        $control = Use-LgSyntheticAddOn -Run { Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -DropToken $DropToken -Ages @{})) -Sku $sku }
        $control.Count | Should -Be 1 -Because 'non-vacuity: the fall-through branch writes a card for the synthetic add-on'
        Assert-LgBooked -Card $control[0] -Sku $sku -Text $bookedText -Savings $cost -Confidence $Confidence -What "fall-through control, $Name"
        $recent = Use-LgSyntheticAddOn -Run { Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -DropToken $DropToken -Ages @{ $sku = 5 })) -Sku $sku }
        $recent.Count | Should -Be 1
        # an add-on no sub-arm names has no measurement caveat of its own, so its deferred card is the lead, the notes and the deferral (-Mid is empty)
        Assert-LgDeferred -Card $recent[0] -Sku $sku -Window 90 -Held 5 -Remaining 85 -Lead "Add-on license assigned but $Claim." -Mid '' -Notes $script:lgMailNote -Phrase (Get-LgPhrase -Kind 'report' -Window 90) -Cost $cost -What "fall-through deferred, $Name"
        foreach ($named in @('Power BI Service usage', 'Visio web app usage', 'Project Online web app usage')) {
            $recent[0].Text.Contains($named) | Should -BeFalse -Because "the caveat of the $named sub-arm belongs to its own SKUs, not to every add-on the generic arm takes"
        }
        $mature = Use-LgSyntheticAddOn -Run { Get-LgCardFor -Cards (Invoke-Lg095 -Seat (New-LgSeat -Skus $skus -Set $script:lgQuietSet -DropToken $DropToken -Ages @{ $sku = 400 })) -Sku $sku }
        $mature.Count | Should -Be 1
        Assert-LgSameCard -Actual $mature[0] -Expected $control[0] -What "fall-through mature, $Name"
    }
}

Describe 'Per-window grace on 095 -- the stamp stays on the deferred card, so the later readers keep standing down' {
    It '100 books no Teams Premium overlap beside the deferred card (Business Premium + Copilot Business + Teams Premium); the control books what master books' {
        $skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS', 'M365_TEAMS_PREMIUM')
        # non-vacuity: 100 alone books the overlap on this seat
        $alone = Invoke-LgChain -Tags @('COPILOT') -Skus $skus -Set $script:lgQuietSet
        $overlapAlone = @($alone | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' })
        $overlapAlone.Count | Should -Be 1 -Because '100 alone books the Teams Premium overlap'
        $overlapAlone[0].Savings | Should -BeOfType ([decimal])
        $overlapAlone[0].Savings | Should -Be 104.40d

        # the control: no evidence, 095 books the Teams Premium cost once and 100 stands down on its stamp
        $control = Invoke-LgChain -Tags @('INACTIVE_ADDON', 'COPILOT') -Skus $skus -Set $script:lgQuietSet -Ages @{}
        $shelfControl = @($control | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
        $shelfControl.Count | Should -Be 1
        $shelfControl[0].Savings | Should -BeOfType ([decimal])
        $shelfControl[0].Savings | Should -Be 104.40d
        $shelfControl[0].Confidence | Should -BeExactly 'High'
        @($control | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 0

        # recent: 095's card is deferred (Savings 0, stamped) and 100 books nothing in its place -- the licence is counted nowhere yet
        $recent = Invoke-LgChain -Tags @('INACTIVE_ADDON', 'COPILOT') -Skus $skus -Set $script:lgQuietSet -Ages @{ M365_TEAMS_PREMIUM = 5 }
        $shelfRecent = @($recent | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
        $shelfRecent.Count | Should -Be 1
        $shelfRecent[0].Savings | Should -BeOfType ([decimal])
        $shelfRecent[0].Savings | Should -Be 0
        $shelfRecent[0].Metadata['GraceDeferred'] | Should -Be $true
        @($recent | Where-Object { $_.Tag -eq 'AI_ADDON_OVERLAP' }).Count | Should -Be 0 -Because "100 stands down on the deferred card's stamp"
        [decimal]$sumRecent = 0
        foreach ($booked in @($recent | Where-Object { $_.Tag -in @('INACTIVE_ADDON', 'AI_ADDON_OVERLAP') })) {
            $booked.Savings | Should -BeOfType ([decimal]) -Because "$($booked.Tag) : a figure is a [decimal]"
            $sumRecent += $booked.Savings
        }
        $sumRecent | Should -Be 0 -Because 'no Teams Premium euro is booked anywhere on the seat'
    }

    It '220 books no seeded-Visio card beside the deferred card, and 175 books no Power BI overlap beside two deferred cards' {
        # 220: Visio Plan 1 beside Microsoft 365 E3, which seeds the Visio web app
        $aloneVisio = Invoke-LgChain -Tags @('VISIO_SEEDED') -Skus @('SPE_E3', 'VISIOONLINE_PLAN1') -Set $script:lgQuietSet
        @($aloneVisio | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 1 -Because 'non-vacuity: 220 alone books the seeded Visio'
        $visioRecent = Invoke-LgChain -Tags @('INACTIVE_ADDON', 'VISIO_SEEDED') -Skus @('SPE_E3', 'VISIOONLINE_PLAN1') -Set $script:lgQuietSet -Ages @{ VISIOONLINE_PLAN1 = 5 }
        @($visioRecent | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Metadata.ContainsKey('GraceDeferred') }).Count | Should -Be 1 -Because 'non-vacuity: 095 deferred the licence'
        @($visioRecent | Where-Object { $_.Tag -eq 'VISIO_SEEDED' }).Count | Should -Be 0 -Because "220 stands down on the deferred card's stamp"

        # 175: Power BI Premium Per User beside Power BI Pro, which 175 would book for removal
        $aloneBi = Invoke-LgChain -Tags @('PBI_REVIEW') -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Set $script:lgQuietSet
        @($aloneBi | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 1 -Because 'non-vacuity: 175 alone books the overlap'
        $biRecent = Invoke-LgChain -Tags @('INACTIVE_ADDON', 'PBI_REVIEW') -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Set $script:lgQuietSet -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 5 }
        @($biRecent | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Metadata.ContainsKey('GraceDeferred') }).Count | Should -Be 2 -Because 'non-vacuity: 095 deferred both licences'
        @($biRecent | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 0 -Because "175 stands down on the deferred cards' stamps"
    }

    It '070''s duplicate claim on an add-on is not suppressed by a recent licence: 070 books it and 095 writes no card for it' {
        $skus = @('SPE_E5', 'POWER_BI_PRO')
        # the control: Microsoft 365 E3 does not include Power BI Pro, so 095 writes its (deferred) card there
        $e3 = Invoke-LgChain -Tags @('DUPLICATE', 'INACTIVE_ADDON') -Skus @('SPE_E3', 'POWER_BI_PRO') -Set $script:lgQuietSet -Ages @{ POWER_BI_PRO = 5 }
        @($e3 | Where-Object { $_.Tag -eq 'DUPLICATE' }).Count | Should -Be 0 -Because 'non-vacuity: Microsoft 365 E3 does not duplicate Power BI Pro'
        @($e3 | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' -and $_.Metadata.ContainsKey('GraceDeferred') }).Count | Should -Be 1

        foreach ($ages in @(@{}, @{ POWER_BI_PRO = 5 }, @{ POWER_BI_PRO = 400 })) {
            $recs = Invoke-LgChain -Tags @('DUPLICATE', 'INACTIVE_ADDON') -Skus $skus -Set $script:lgQuietSet -Ages $ages
            $duplicate = @($recs | Where-Object { $_.Tag -eq 'DUPLICATE' })
            $duplicate.Count | Should -Be 1 -Because '070 claims the Power BI Pro that Microsoft 365 E5 already includes, whatever the licence age'
            $duplicate[0].Savings | Should -BeOfType ([decimal])
            $duplicate[0].Savings | Should -Be 145.20d
            @($duplicate[0].Metadata['FlaggedSkus']) | Should -Contain 'POWER_BI_PRO'
            @($recs | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 0 -Because '095 stands down on 070''s claim'
        }
    }
}

# =====================================================================================================================
# Per-window grace on 176 and 178 (Lane D, step D3 part 2; owner policy "per window", 2026-11-02)
#
# 176 (PBI_SHELFWARE: one standalone Power BI Pro) and 178 (PBI_PPU_SHELFWARE: a Premium Per User licence, the add-on that layers it on
# a Pro, and the standalone Pro the same card prices beside them) book a Power BI licence as shelfware when a COMPLETE activity log shows
# the account did nothing in it. That log was read over TenantContext.PbiActivityWindowDays (27 under the collector's clamp, shorter on
# a shorter run; a tenant without the key keeps the 27 the cards already print). A licence whose OWN assignment state changed less than
# that window ago has not had a whole window to show use, so the arm that books it defers instead, through Helpers'
# Get-LicenseGraceForSku and Get-LicenseGraceDeferralText:
#   176  the Pro is deferred: Savings 0, Review, Tier 2, in the conditional voice (the absence fact, the three deferral sentences, the
#        group note), WITHOUT FlaggedSkus (this file stamps only where money is booked, and nothing later books the Pro on absence),
#        and Metadata GraceDeferred / GraceWindowDays / GraceDaysHeld / GraceDaysRemaining.
#   178  EACH LEG has its own clock (the Premium Per User licence, the co-held add-on, the standalone Pro): a deferred leg leaves the
#        figure and the stamp, a mature leg stays. Every priced leg deferred gives the deferred card: the days of the leg with the MOST
#        days left lead it (a tie goes to the first of the licence, the add-on, the Pro), the first deferral sentence names that licence,
#        the amount is the sum of the deferred legs less 175's partial claim on the Premium Per User licence (with a sentence saying so),
#        and one sentence names the others. Some deferred gives today's card for the remaining legs -- its advice names only the legs
#        that book and offers no alternative -- plus two sentences for each held-back leg (with the days left), one closing sentence
#        about what the dates are, and Metadata.GraceDeferredSkus. The prior-claim residual is subtracted from a card that books only
#        while the Premium Per User leg itself books.
# Grace sits only on the arm that books today (a complete log, a priced figure, something left after the residual): the truncated,
# unpriced and claimed-out arms, the viewer arms and every stand-down are what they were. An unknown date (no row, blank, unparseable,
# in the future) keeps today's decision.
#
# The seats are real [UserContext] objects from this file's New-LgSeat, given a COMPLETE Power BI log in which the account did nothing
# (the grid's pbiNoEvents shape) and the evidence of each licence's own date built by the REAL Get-LoaLicenseStateEvidence. The cards
# come from the REAL 176 and 178 Evaluate (Invoke-Scenarios for the chains). The control texts are the cards the arms wrote BEFORE this
# change, typed out (so they pass on the code before and after it); every euro is rendered with the card's own invariant ToString('N2'), so the
# pins read the same on every host. Every fixture is synthetic (contoso.com).

# The cases are data built at DISCOVERY (Pester 5 reads -ForEach there); the seats and the texts they name are built in the BeforeAll of
# the Describe below. Every row of a table carries the same keys, because under strict mode a variable the row does not define is an error.

# The windows the two cards judge on, one row per setting. Age is how many days ago the licence's own state last changed; Window the
# window the log was read over (the value of PbiActivityWindowDays, or the default of 27 when OmitKey removes the key); Expect
# 'deferred' or 'booked'. Every seat's report period is D90 and its days read are the window plus one, so a window taken from either of
# them, or a literal 27, is told from the key by the rows below.
$lpWindowRows = @(
    @{ Setting = 'a 14-day window'; Window = 14; OmitKey = $false; Age = 20; Expect = 'booked' }
    @{ Setting = 'a 14-day window'; Window = 14; OmitKey = $false; Age = 10; Expect = 'deferred' }
    @{ Setting = 'a 14-day window'; Window = 14; OmitKey = $false; Age = 13.9; Expect = 'deferred' }
    @{ Setting = 'a 14-day window'; Window = 14; OmitKey = $false; Age = 14; Expect = 'booked' }
    @{ Setting = 'a 27-day window'; Window = 27; OmitKey = $false; Age = 20; Expect = 'deferred' }
    @{ Setting = 'a 27-day window'; Window = 27; OmitKey = $false; Age = 26.9; Expect = 'deferred' }
    @{ Setting = 'a 27-day window'; Window = 27; OmitKey = $false; Age = 27; Expect = 'booked' }
    @{ Setting = 'a 40-day window'; Window = 40; OmitKey = $false; Age = 35; Expect = 'deferred' }
    @{ Setting = 'a 40-day window'; Window = 40; OmitKey = $false; Age = 41; Expect = 'booked' }
    @{ Setting = 'no window key on the tenant (the default of 27)'; Window = 27; OmitKey = $true; Age = 26; Expect = 'deferred' }
    @{ Setting = 'no window key on the tenant (the default of 27)'; Window = 27; OmitKey = $true; Age = 27; Expect = 'booked' }
)

# The stacks 178 prices, as the licences whose clocks it reads, in the order its card names them (the Premium Per User licence, the
# co-held add-on, the standalone Pro). With the add-on and no full licence the add-on IS the Premium Per User leg.
$lpStacks = [ordered]@{
    'ppu'       = [string[]]@('PBI_PREMIUM_PER_USER')
    'ppu+pro'   = [string[]]@('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
    'addon+pro' = [string[]]@('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
    'ppu+addon' = [string[]]@('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
    'all three' = [string[]]@('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
}
# The two spellings of the full Premium Per User licence (Learn's String ID and the legacy repo literal); both are read, and both are stamped as held.
$lpPpuRows = @(
    @{ Ppu = 'PBI_PREMIUM_PER_USER' }
    @{ Ppu = 'POWER_BI_PREMIUM_PER_USER' }
)
# Every stack with every non-empty subset of its licences recent (the rest mature).
$lpComboRows = @(foreach ($lpStackName in $lpStacks.Keys) {
        $lpLegs = [string[]]@($lpStacks[$lpStackName])
        for ($lpMask = 1; $lpMask -lt (1 -shl $lpLegs.Count); $lpMask++) {
            $lpRecent = [string[]]@(for ($lpBit = 0; $lpBit -lt $lpLegs.Count; $lpBit++) { if ($lpMask -band (1 -shl $lpBit)) { $lpLegs[$lpBit] } })
            @{ Name = "$lpStackName, recent: $($lpRecent -join ' + ')"; Stack = $lpStackName; Legs = $lpLegs; Recent = $lpRecent }
        }
    })
# The rows of it where every leg is recent: the deferred card.
$lpAllRecentRows = @($lpComboRows | Where-Object { $_.Recent.Count -eq $_.Legs.Count })
# The seats where the add-on is held back on its own clock, every other leg is mature, and nothing under the add-on carries Power BI Pro once the legs that would book
# are removed (the suite is SPE_E3, which carries none): With is what is held back WITH the add-on, in the stack's order. The add-on upgrades a Pro seat to Premium Per
# User and grants nothing on its own, so booking the removal of the Pro-bearing licence under it is advice the seat cannot follow.
$lpWithRows = @(
    @{ Name = 'SPE_E3 + add-on + Pro'; Skus = [string[]]@('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'); Legs = [string[]]@('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'); With = [string[]]@('POWER_BI_PRO') }
    @{ Name = 'SPE_E3 + licence + add-on + Pro'; Skus = [string[]]@('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'); Legs = [string[]]@('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'); With = [string[]]@('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') }
    @{ Name = 'SPE_E3 + licence + add-on'; Skus = [string[]]@('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'); Legs = [string[]]@('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'); With = [string[]]@('PBI_PREMIUM_PER_USER') }
    @{ Name = 'SPE_E3 + legacy licence spelling + add-on'; Skus = [string[]]@('SPE_E3', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'); Legs = [string[]]@('POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'); With = [string[]]@('POWER_BI_PREMIUM_PER_USER') }
)

# Earlier cards both scenarios stand down for, before any arm runs. Each is the card an earlier scenario leaves.
$lpStandDownRows = @(
    @{ Name = 'a no-activity removal (050), which stands the card down by presence'; PriorTag = 'NO_ACTIVITY'; PriorSavings = 0d }
    @{ Name = 'a disabled-account removal (010)'; PriorTag = 'DISABLED_ACCOUNT'; PriorSavings = 400d }
    @{ Name = 'a dormancy removal (040)'; PriorTag = 'DORMANT'; PriorSavings = 500d }
    @{ Name = 'an onboarding watch (030)'; PriorTag = 'ONBOARDING_WATCH'; PriorSavings = 0d }
)

Describe 'Per-window grace on 176 and 178 -- the Power BI shelfware cards' {
    BeforeAll {
        Set-StrictMode -Version Latest
        Import-Module "$PSScriptRoot\..\modules\PbiActivityCollection.psm1" -Force -DisableNameChecking
        $script:lpDef176 = Get-LgDefinition 'PBI_SHELFWARE'
        $script:lpDef178 = Get-LgDefinition 'PBI_PPU_SHELFWARE'
        # What each licence costs a year, from the live price list (never typed): the figures the cards quote.
        $script:lpAnnual = @{}
        foreach ($lpPart in @('POWER_BI_PRO', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')) {
            $script:lpAnnual[$lpPart] = [math]::Round([decimal](Get-SkuMonthlyPrice $lpPart) * 12, 2)
        }
        $script:lpProAnnual = $script:lpAnnual['POWER_BI_PRO']
        # The licences each stack holds beside the suite, in the order 178's card names them.
        $script:lpLegs = @{
            'ppu'       = [string[]]@('PBI_PREMIUM_PER_USER')
            'ppu+pro'   = [string[]]@('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            'addon+pro' = [string[]]@('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            'ppu+addon' = [string[]]@('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
            'all three' = [string[]]@('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
        }
        # The two advisory sentences (and, where the stack holds no Pro, the one that prices it) a 178 shelfware card carries between its
        # lead and its group note. They name every licence of the stack and are the same on every card of it, deferred legs included.
        $lpProPerMonth = "$(Get-LgEur ([decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO')))/mo"
        $script:lpBody = @{
            'ppu'       = " Consider whether its Power BI Premium Per User license is still needed. If Power BI is still used occasionally, a Power BI Pro license ($lpProPerMonth) covers content on shared capacity."
            'ppu+pro'   = ' Consider whether its Power BI Pro and Premium Per User licenses are still needed. Consider whether removing only the Premium Per User license and keeping the Power BI Pro license is the smaller step.'
            'addon+pro' = ' Consider whether its Power BI Pro license and the Premium Per User add-on are still needed. Consider whether removing only the Premium Per User add-on and keeping the Power BI Pro license underneath it is the smaller step.'
            'ppu+addon' = " Consider whether its Power BI Premium Per User license and the Premium Per User add-on are still needed. If Power BI is still used occasionally, a Power BI Pro license ($lpProPerMonth) covers content on shared capacity."
            'all three' = ' Consider whether its Power BI Pro license, its Power BI Premium Per User license and the Premium Per User add-on are still needed. Consider whether removing only the Premium Per User license and add-on and keeping the Power BI Pro license is the smaller step.'
        }
        # The same advice on a card that books only SOME of the stack's legs (the others are held back): it names the legs that book and
        # offers no alternative, because "keeping the Power BI Pro license" or "removing only the Premium Per User license" would name as
        # the step to take a leg the figure and the stamp do not describe. Keyed by the booked legs in the order a card names them
        # (the Premium Per User licence, the add-on, the Pro); typed out per case, never built from the card.
        $script:lpConsiderBooked = @{
            'PBI_PREMIUM_PER_USER'                            = ' Consider whether its Power BI Premium Per User license is still needed.'
            'PBI_PREMIUM_PER_USER_ADDON'                      = ' Consider whether its Power BI Premium Per User Add-On is still needed.'
            'POWER_BI_PRO'                                    = ' Consider whether its Power BI Pro license is still needed.'
            'PBI_PREMIUM_PER_USER+PBI_PREMIUM_PER_USER_ADDON' = ' Consider whether its Power BI Premium Per User license and the Premium Per User add-on are still needed.'
            'PBI_PREMIUM_PER_USER+POWER_BI_PRO'               = ' Consider whether its Power BI Pro and Premium Per User licenses are still needed.'
            'PBI_PREMIUM_PER_USER_ADDON+POWER_BI_PRO'         = ' Consider whether its Power BI Pro license and the Premium Per User add-on are still needed.'
        }
        # The one sentence that closes the held-back sentences of a card: "The date" after one held-back leg, "Each date" after two or more. It names no
        # licence (the leg may be the add-on).
        $script:lpDisclosure1 = ' The date is the most recent state change to that assignment, which is not necessarily when it was first assigned.'
        $script:lpDisclosure2 = ' Each date is the most recent state change to its assignment, which is not necessarily when it was first assigned.'

        # -- seats and cards -----------------------------------------------------------------------------------------------------
        # A Power BI seat: this file's New-LgSeat plus a COMPLETE activity log (the grid's pbiNoEvents shape: the token, loaded and complete,
        # the window, days read = the window plus one, one shared workspace on an F64 capacity) in which the account has no events -- no
        # profile row, unless -ProfileEntry gives it one or -Rows give it events through the REAL profile builder. -Ages is New-LgSeat's:
        # not given, the seat is a context as it was before the evidence existed.
        function script:New-LpSeat {
            param(
                [string[]]$Skus,
                [hashtable]$Ages,
                [hashtable]$Set = @{},
                [int]$Window = 27,
                [object[]]$Rows = @(),
                [hashtable]$WorkspaceMap,
                [hashtable]$ProfileEntry,
                [bool]$Complete = $true,
                [switch]$OmitWindowKey,
                [switch]$OmitCompleteKey,
                [switch]$OmitToken,
                [hashtable]$TenantPatch = @{}
            )
            $pbiProfile = @{}
            if ($Rows.Count -gt 0) { $pbiProfile = ConvertTo-PbiUserProfile -Rows $Rows }
            if ($PSBoundParameters.ContainsKey('ProfileEntry')) { $pbiProfile[$script:lgUpn] = $ProfileEntry }
            $workspaces = @{ 'ws-f64' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = 'F64'; CapacityState = 'Active'; AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
            if ($PSBoundParameters.ContainsKey('WorkspaceMap')) { $workspaces = $WorkspaceMap }
            $setAll = @{ EmailTotal = 120 }
            foreach ($key in $Set.Keys) { $setAll[$key] = $Set[$key] }
            $daysRead = [math]::Min(12, $Window)
            if ($Complete) { $daysRead = $Window + 1 }
            $patch = @{
                PbiActivityLoaded = $true; PbiActivityComplete = $Complete; PbiActivityWindowDays = $Window; PbiActivityDaysRead = $daysRead
                PbiActivityProfile = $pbiProfile; PbiWorkspaceMap = $workspaces; PbiDatasetMap = @{}; PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $true
            }
            foreach ($key in $TenantPatch.Keys) { $patch[$key] = $TenantPatch[$key] }
            $remove = [System.Collections.Generic.List[string]]::new()
            if ($OmitWindowKey) { $remove.Add('PbiActivityWindowDays') }
            if ($OmitCompleteKey) { $remove.Add('PbiActivityComplete') }
            $seatArgs = @{ Skus = $Skus; Set = $setAll; TenantPatch = $patch; RemoveTenantKey = $remove.ToArray() }
            if ($PSBoundParameters.ContainsKey('Ages')) { $seatArgs.Ages = $Ages }
            $seat = New-LgSeat @seatArgs
            if (-not $OmitToken) { $seat.Tenant.AvailableData = [string[]]@(@($seat.Tenant.AvailableData) + 'PbiActivityData') }
            return $seat
        }
        # One scenario's REAL Evaluate on a seat: its cards, nothing but real cards ($null is no card). A throw is the test's failure.
        function script:Invoke-LpDef {
            param($Def, $Seat, [object[]]$Prior = @())
            return , @(& $Def.Evaluate $Seat.Ctx (New-LgPriorMap $Prior) $Seat.Tenant | Where-Object { $null -ne $_ })
        }
        # Several scenarios in the order given (priority order), through the engine, so each sees the cards before it and the
        # DependsOn gate decides which run.
        function script:Invoke-LpChain {
            param([string[]]$Tags, $Seat)
            $definitions = @($Tags | ForEach-Object { Get-LgDefinition $_ })
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $definitions -Context $Seat.Ctx -TenantContext $Seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw 'a scenario threw in the chain' }
            return , $recs
        }
        function script:Get-LpSum {
            param([string[]]$Parts)
            [decimal]$sum = 0
            foreach ($part in $Parts) { $sum += $script:lpAnnual[$part] }
            return $sum
        }

        # -- the texts, typed out ------------------------------------------------------------------------------------------------
        function script:Get-LpLead {
            param([int]$Window)
            return "No Power BI activity was recorded for this account in the last $Window days."
        }
        function script:Get-LpMoney {
            param([decimal]$Amount)
            return " Potential annual savings: $(Get-LgEur $Amount)."
        }
        # 176's booked card as it was before the rule.
        function script:Get-Lp176Text {
            param([int]$Window, [string]$Group = '')
            return (Get-LpLead $Window) + ' Consider whether its standalone Power BI Pro license is still needed.' + $Group + (Get-LpMoney $script:lpProAnnual)
        }
        # 178's booked card as it was before the rule: the lead, the stack's two advisory sentences, then what the caller splices
        # (the group note, the residual note), then the money sentence.
        function script:Get-Lp178Text {
            param([string]$Stack, [int]$Window, [string]$Spliced = '', [Nullable[decimal]]$Amount)
            $money = Get-LpSum $script:lpLegs[$Stack]
            if ($null -ne $Amount) { $money = [decimal]$Amount }
            return (Get-LpLead $Window) + $script:lpBody[$Stack] + $Spliced + (Get-LpMoney $money)
        }
        function script:Get-LpGroupNote {
            param([string]$Friendly, [string]$Group)
            return " The $Friendly license is assigned through the group $Group; change the group membership, not the user."
        }
        # How 178 names a licence in a sentence of its own, and in a list.
        function script:Get-Lp178Subject {
            param([string]$Part)
            switch ($Part) {
                'POWER_BI_PRO' { return 'The Power BI Pro license' }
                'PBI_PREMIUM_PER_USER_ADDON' { return 'The Premium Per User add-on' }
                default { return 'The Power BI Premium Per User license' }
            }
        }
        # The two sentences of a licence held back out of a card that still books others: when its state changed and that it may not yet
        # have been held for the window; that it is not counted, and when to look again.
        # -Where is what the second sentence points at: "in this figure" on a card that prints a Potential annual savings figure, "here" on one that prints none.
        function script:Get-Lp178HeldBack {
            param([string]$Part, [int]$Held, [int]$Remaining, [int]$Window, [string]$Where = 'in this figure')
            $ago = 'less than a day ago'
            if ($Held -gt 0) { $ago = "$(Get-LgDays $Held) ago" }
            return " $(Get-Lp178Subject $Part) changed state $ago, so it may not yet have been held for the whole $Window-day activity log window. $(Get-Lp178Subject $Part) is not counted $Where; consider reviewing it again in $(Get-LgDays $Remaining)."
        }
        # The held-back sentences of a card: the pair of each leg given (a part number and the age of its state in days; the days held and
        # left follow from the age and the window), then the closing sentence once.
        function script:Get-Lp178HeldBackNotes {
            param([hashtable[]]$Legs, [int]$Window = 27, [string]$Where = 'in this figure')
            $text = ''
            foreach ($leg in $Legs) {
                $text += Get-Lp178HeldBack -Part $leg.Part -Held ([int][math]::Floor([double]$leg.Age)) -Remaining ([int][math]::Ceiling([double]($Window - $leg.Age))) -Window $Window -Where $Where
            }
            return $text + (Get-Lp178Disclosure -Count @($Legs).Count)
        }
        # The closing sentence for the number of held-back legs it follows (one: "The date is", two or more: "Each date is").
        function script:Get-Lp178Disclosure {
            param([int]$Count)
            if ($Count -eq 1) { return $script:lpDisclosure1 }
            return $script:lpDisclosure2
        }
        # A sentence that points at "the figure" or "this figure" needs a figure to point at: a card that prints no Potential annual savings
        # sentence says neither word (a deferred card says "that amount"; a held-back or claimed-out card says "here").
        function script:Assert-LpNoFigureWithoutOne {
            param([string]$Text, [string]$What)
            $Text | Should -Not -BeNullOrEmpty -Because "$What : non-vacuity, the card has text"
            if (-not $Text.Contains(' Potential annual savings: ')) {
                $Text | Should -Not -Match 'figure' -Because "$What : the card prints no figure, so no sentence of it points at one"
            }
        }
        # The Consider sentence of a card that books only some of the stack's legs (the legs given, in the order a card names them).
        function script:Get-Lp178Consider {
            param([string[]]$Booked)
            $key = @($Booked | ForEach-Object { if ($_ -eq 'POWER_BI_PREMIUM_PER_USER') { 'PBI_PREMIUM_PER_USER' } else { $_ } }) -join '+'
            if (-not $script:lpConsiderBooked.ContainsKey($key)) { throw "no typed Consider sentence for the booked legs: $key" }
            return $script:lpConsiderBooked[$key]
        }
        # 178's card as it books when some legs are held back: the lead, the Consider sentence of the legs that book (and no alternative), what the
        # caller splices (group note, gap, residual, the held-back sentences), then the money sentence of the booked legs.
        function script:Get-Lp178PartText {
            param([string[]]$Booked, [int]$Window, [string]$Spliced = '', [decimal]$Amount)
            return (Get-LpLead $Window) + (Get-Lp178Consider $Booked) + $Spliced + (Get-LpMoney $Amount)
        }
        # How the deferral sentence names the licence its days are about (the name without the word license, which the sentence adds).
        function script:Get-Lp178LeadName {
            param([string]$Part)
            switch ($Part) {
                'POWER_BI_PRO' { return 'Power BI Pro' }
                'PBI_PREMIUM_PER_USER_ADDON' { return 'Premium Per User add-on' }
                default { return 'Power BI Premium Per User' }
            }
        }
        # The sentence of a deferred card for the legs held back WITH the add-on (they have no clock of their own, so "also changed state" would be false):
        # one leg "... is held back too, because the Premium Per User add-on needs it underneath; its cost ...", several "... are held back too, because the
        # Premium Per User add-on needs a license that includes Power BI Pro underneath; their cost ...".
        function script:Get-Lp178With {
            param([string[]]$Parts)
            $names = @($Parts | ForEach-Object { 'the' + (Get-Lp178Subject $_).Substring(3) }) -join ' and '
            $names = 'The' + $names.Substring(3)
            if ($Parts.Count -eq 1) { return " $names is held back too, because the Premium Per User add-on needs it underneath; its cost is included in that amount." }
            return " $names are held back too, because the Premium Per User add-on needs a license that includes Power BI Pro underneath; their cost is included in that amount."
        }
        # The one sentence of a deferred card that names the other held-back licences.
        function script:Get-Lp178Others {
            param([string[]]$Parts, [int]$Window)
            $names = @($Parts | ForEach-Object { 'the' + (Get-Lp178Subject $_).Substring(3) }) -join ' and '
            $names = 'The' + $names.Substring(3)
            if ($Parts.Count -eq 1) { return " $names also changed state within the last $(Get-LgDays $Window), so it is held back too and its cost is included in that amount." }
            return " $names also changed state within the last $(Get-LgDays $Window), so they are held back too and their cost is included in that amount."
        }

        # -- the assertions ------------------------------------------------------------------------------------------------------
        # The two bullets 178 wrote on master (not this lane's sentences): the holder's alternative and the claimed-out card's second sentence. Out of scope here.
        $script:lpMasterPronounLed = [string[]]@(
            'This account already holds a Power BI Pro license, which covers content on shared capacity.'
            'This reading covers the workspace evidence that the other does not.'
        )
        # The dashboards cut a body into bullets at a sentence end followed by a capital or a digit: every bullet must be a whole
        # sentence of at most 40 words, capitalised, closed by a full stop and not opening on a pronoun.
        function script:Assert-LpBullets {
            param([string]$Text, [string]$What, [int]$AtLeast = 1)
            $bullets = @([regex]::Split($Text.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])'))
            $bullets.Count | Should -BeGreaterOrEqual $AtLeast -Because "$What : the bullets the dashboards cut"
            foreach ($bullet in $bullets) {
                $bullet | Should -Match '^[A-Z0-9]' -Because "$What : every bullet begins with a capital or a digit: $bullet"
                $bullet | Should -Match '\.$' -Because "$What : every bullet ends with a full stop: $bullet"
                if ($script:lpMasterPronounLed -cnotcontains $bullet) {
                    $bullet | Should -Not -Match '^(It|Its|They|Their|This|That|These|Those)\b' -Because "$What : a pronoun subject must not become its own bullet, and the lane's sentences have no exception: $bullet"
                }
                @($bullet -split '\s+' | Where-Object { $_ }).Count | Should -BeLessOrEqual 40 -Because "$What : at most 40 words: $bullet"
            }
        }
        # The facts of a deferral, in words, independent of how the helper composes them.
        # -Assigned is the word the closing clause of the second sentence uses: the license, or the add-on when the card's licence is an add-on.
        function script:Assert-LpDeferralFacts {
            param([string]$Text, [int]$Held, [int]$Remaining, [int]$Window, [decimal]$Cost, [string]$What, [string]$Assigned = 'license')
            $heldWords = 'less than a day ago'
            if ($Held -gt 0) { $heldWords = "$(Get-LgDays $Held) ago" }
            $Text.Contains("last changed $heldWords") | Should -BeTrue -Because "$What : the days held"
            $Text.Contains("the whole $Window-day activity log window this check reads") | Should -BeTrue -Because "$What : the window in the card's words"
            $Text.Contains("again in $(Get-LgDays $Remaining)") | Should -BeTrue -Because "$What : the days left"
            $Text.Contains("$(Get-LgEur $Cost)/yr") | Should -BeTrue -Because "$What : what removing it would free"
            $Text.Contains("not necessarily when the $Assigned was first assigned") | Should -BeTrue -Because "$What : the date is a state change, not the first assignment"
            foreach ($booking in @('Annual cost', 'saves', 'Savings:', 'Option 1', 'Option 2', 'Potential', 'Consider whether')) {
                $Text.Contains($booking) | Should -BeFalse -Because "$What : no booking voice ($booking)"
            }
        }
        # 176's card as it booked before the rule.
        function script:Assert-Lp176Booked {
            param($Card, [string]$Text, [string]$What)
            $Card | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
            $Card.Text | Should -BeExactly $Text -Because "$What : the text"
            $Card.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
            $Card.Savings | Should -Be $script:lpProAnnual -Because "$What : the figure"
            $Card.Confidence | Should -BeExactly 'Review' -Because "$What : the confidence"
            $Card.Tier | Should -Be 2 -Because "$What : the tier"
            $Card.Tag | Should -BeExactly 'PBI_SHELFWARE' -Because "$What : the tag"
            (@($Card.Metadata.Keys) -join ',') | Should -BeExactly 'FlaggedSkus' -Because "$What : a booked card carries the stamp and no grace key"
            @($Card.Metadata['FlaggedSkus']) | Should -Be @('POWER_BI_PRO') -Because "$What : the stamp"
        }
        # 176's deferred card: Savings 0, Review, Tier 2, NO stamp but the grace facts, the lead, the three deferral sentences, the
        # group note; no booking voice; every bullet whole.
        function script:Assert-Lp176Deferred {
            param($Card, [int]$Window, [int]$Held, [int]$Remaining, [string]$Group = '', [string]$What)
            $Card | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
            $Card.Tag | Should -BeExactly 'PBI_SHELFWARE' -Because "$What : the tag"
            $Card.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
            $Card.Savings | Should -Be 0 -Because "$What : a deferred card books nothing"
            $Card.Confidence | Should -BeExactly 'Review' -Because "$What : the confidence"
            $Card.Tier | Should -Be 2 -Because "$What : the tier"
            $Card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because "$What : this file stamps only where money is booked"
            ((@($Card.Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly 'GraceDaysHeld,GraceDaysRemaining,GraceDeferred,GraceWindowDays' -Because "$What : the metadata keys"
            $Card.Metadata['GraceDeferred'] | Should -BeOfType ([bool]) -Because "$What : GraceDeferred is a real bool"
            $Card.Metadata['GraceDeferred'] | Should -Be $true -Because "$What : GraceDeferred"
            $Card.Metadata['GraceWindowDays'] | Should -BeOfType ([int]) -Because "$What : GraceWindowDays is an [int]"
            $Card.Metadata['GraceWindowDays'] | Should -Be $Window -Because "$What : the window"
            $Card.Metadata['GraceDaysHeld'] | Should -BeOfType ([int]) -Because "$What : GraceDaysHeld is an [int]"
            $Card.Metadata['GraceDaysHeld'] | Should -Be $Held -Because "$What : the days held"
            $Card.Metadata['GraceDaysRemaining'] | Should -BeOfType ([int]) -Because "$What : GraceDaysRemaining is an [int]"
            $Card.Metadata['GraceDaysRemaining'] | Should -Be $Remaining -Because "$What : the days remaining"
            $deferral = Get-LicenseGraceDeferralText -Grace @{ Deferred = $true; DaysHeld = $Held; DaysRemaining = $Remaining } -WindowPhrase "the whole $Window-day activity log window this check reads" -AnnualCost $script:lpProAnnual
            $deferral | Should -Not -BeNullOrEmpty -Because "$What : non-vacuity, the deferral text exists"
            $Card.Text | Should -BeExactly ((Get-LpLead $Window) + $deferral + $Group) -Because "$What : the lead, the deferral, the group note and nothing else"
            Assert-LpDeferralFacts -Text $Card.Text -Held $Held -Remaining $Remaining -Window $Window -Cost $script:lpProAnnual -What $What
            Assert-LpBullets -Text $Card.Text -What $What -AtLeast 4
            Test-SkuClaimedByPrior -PriorResults (New-LgPriorMap @($Card)) -Tags @('PBI_SHELFWARE') -Sku 'POWER_BI_PRO' | Should -BeFalse -Because "$What : with no stamp the card claims nothing"
        }
        # 178's card with the legs that book: the text, the figure, the stamp and, where legs were held back, the list of them.
        function script:Assert-Lp178Booked {
            param($Card, [string]$Text, [decimal]$Savings, [string[]]$Stamp, [string[]]$HeldBack = @(), [string]$What)
            $Card | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
            $Card.Text | Should -BeExactly $Text -Because "$What : the text"
            $Card.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
            $Card.Savings | Should -Be $Savings -Because "$What : the figure"
            $Card.Confidence | Should -BeExactly 'Review' -Because "$What : the confidence"
            $Card.Tier | Should -Be 2 -Because "$What : the tier"
            $Card.Tag | Should -BeExactly 'PBI_PPU_SHELFWARE' -Because "$What : the tag"
            $keys = 'FlaggedSkus'
            if ($HeldBack.Count -gt 0) { $keys = 'FlaggedSkus,GraceDeferredSkus' }
            ((@($Card.Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly $keys -Because "$What : the metadata keys"
            @($Card.Metadata['FlaggedSkus']) | Should -Be $Stamp -Because "$What : the stamp names only what is booked"
            if ($HeldBack.Count -gt 0) {
                $Card.Metadata['GraceDeferredSkus'] -is [string[]] | Should -BeTrue -Because "$What : GraceDeferredSkus is a [string[]]"
                @($Card.Metadata['GraceDeferredSkus']) | Should -Be $HeldBack -Because "$What : the licences held back"
                @($Card.Metadata['GraceDeferredSkus'] | Where-Object { $Stamp -contains $_ }).Count | Should -Be 0 -Because "$What : no licence is both stamped and held back"
            }
            $Card.Text.EndsWith((Get-LpMoney $Savings)) | Should -BeTrue -Because "$What : the money sentence comes last"
            Assert-LpBullets -Text $Card.Text -What $What
        }
        # 178's deferred card: Savings 0, Review, Tier 2, no stamp, the lead leg's grace facts, the lead, the three deferral sentences
        # (the first names the lead licence, -LeadPart; the amount is the cost of every deferred leg less the part another card already
        # books), the sentence naming the others, the sentence about that part (-Residual), the group note and the gap note.
        function script:Assert-Lp178Deferred {
            param($Card, [int]$Window, [int]$Held, [int]$Remaining, [decimal]$Cost, [string]$LeadPart, [string]$Others = '', [string]$Residual = '', [string]$Group = '', [string]$Gap = '', [string[]]$HeldBack = @(), [string[]]$WithAddOn = @(), [string]$What)
            $Card | Should -Not -BeNullOrEmpty -Because "$What : the card exists"
            $Card.Tag | Should -BeExactly 'PBI_PPU_SHELFWARE' -Because "$What : the tag"
            $Card.Savings | Should -BeOfType ([decimal]) -Because "$What : the figure is a [decimal]"
            $Card.Savings | Should -Be 0 -Because "$What : a deferred card books nothing"
            $Card.Confidence | Should -BeExactly 'Review' -Because "$What : the confidence"
            $Card.Tier | Should -Be 2 -Because "$What : the tier"
            $Card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because "$What : a deferred leg leaves the stamp, and every leg is deferred"
            # A card with legs held back WITH the add-on lists every held-back leg and, apart, the ones held by the add-on; every other deferred card carries neither key.
            $expectedKeys = 'GraceDaysHeld,GraceDaysRemaining,GraceDeferred,GraceWindowDays'
            if ($WithAddOn.Count -gt 0) { $expectedKeys = 'GraceDaysHeld,GraceDaysRemaining,GraceDeferred,GraceDeferredSkus,GraceHeldWithAddOnSkus,GraceWindowDays' }
            ((@($Card.Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly $expectedKeys -Because "$What : the metadata keys"
            if ($WithAddOn.Count -gt 0) {
                $Card.Metadata['GraceDeferredSkus'] -is [string[]] | Should -BeTrue -Because "$What : GraceDeferredSkus is a [string[]]"
                @($Card.Metadata['GraceDeferredSkus']) | Should -Be $HeldBack -Because "$What : every held-back leg, in the stack's order"
                $Card.Metadata['GraceHeldWithAddOnSkus'] -is [string[]] | Should -BeTrue -Because "$What : GraceHeldWithAddOnSkus is a [string[]]"
                @($Card.Metadata['GraceHeldWithAddOnSkus']) | Should -Be $WithAddOn -Because "$What : the legs held back with the add-on"
            }
            $Card.Metadata['GraceDeferred'] | Should -BeOfType ([bool]) -Because "$What : GraceDeferred is a real bool"
            $Card.Metadata['GraceDeferred'] | Should -Be $true -Because "$What : GraceDeferred"
            $Card.Metadata['GraceWindowDays'] | Should -BeOfType ([int]) -Because "$What : GraceWindowDays is an [int]"
            $Card.Metadata['GraceWindowDays'] | Should -Be $Window -Because "$What : the window"
            $Card.Metadata['GraceDaysHeld'] | Should -BeOfType ([int]) -Because "$What : GraceDaysHeld is an [int]"
            $Card.Metadata['GraceDaysHeld'] | Should -Be $Held -Because "$What : the days held (the lead leg's)"
            $Card.Metadata['GraceDaysRemaining'] | Should -BeOfType ([int]) -Because "$What : GraceDaysRemaining is an [int]"
            $Card.Metadata['GraceDaysRemaining'] | Should -Be $Remaining -Because "$What : the days remaining (the lead leg's)"
            $leadName = Get-Lp178LeadName $LeadPart
            $deferral = Get-LicenseGraceDeferralText -Grace @{ Deferred = $true; DaysHeld = $Held; DaysRemaining = $Remaining } -WindowPhrase "the whole $Window-day activity log window this check reads" -AnnualCost $Cost -LicenseName $leadName
            $deferral | Should -Not -BeNullOrEmpty -Because "$What : non-vacuity, the deferral text exists"
            $Card.Text | Should -BeExactly ((Get-LpLead $Window) + $deferral + $Others + $Residual + $Group + $Gap) -Because "$What : the lead, the deferral, the others, the residual sentence, the group note, the gap note and nothing else"
            # the facts in words, independent of how the helper composes them: the card says which licence its days are about
            if ($LeadPart -eq 'PBI_PREMIUM_PER_USER_ADDON') {
                # an add-on is not a license in its own right: the sentence names it without the word, and the closing clause says the add-on
                $Card.Text.Contains("The Premium Per User add-on's assignment state last changed") | Should -BeTrue -Because "$What : the first deferral sentence names the add-on without the word license"
                $Card.Text.Contains("add-on license's") | Should -BeFalse -Because "$What : the add-on is not called a license"
                $Card.Text.Contains('which is not necessarily when the add-on was first assigned.') | Should -BeTrue -Because "$What : the second deferral sentence says the add-on"
                $Card.Text.Contains('which is not necessarily when the license was first assigned.') | Should -BeFalse -Because "$What : and does not say the license"
            } else {
                $Card.Text.Contains("The $leadName license's assignment state last changed") | Should -BeTrue -Because "$What : the first deferral sentence names the lead licence ($leadName)"
                $Card.Text.Contains('which is not necessarily when the license was first assigned.') | Should -BeTrue -Because "$What : the second deferral sentence says the license"
            }
            $Card.Text.Contains("The license's assignment state") | Should -BeFalse -Because "$What : a card about several licences names the licence, never just 'The license'"
            Assert-LpNoFigureWithoutOne -Text $Card.Text -What $What
            $assignedWord = 'license'
            if ($LeadPart -eq 'PBI_PREMIUM_PER_USER_ADDON') { $assignedWord = 'add-on' }
            Assert-LpDeferralFacts -Text $Card.Text -Held $Held -Remaining $Remaining -Window $Window -Cost $Cost -What $What -Assigned $assignedWord
            Assert-LpBullets -Text $Card.Text -What $What -AtLeast 4
        }
    }

    Context '176 -- a licence that has not had its whole window is deferred' {
        It '176, <Variant>: a licence whose own state changed 5 days ago is deferred -- Savings 0, Review, Tier 2, no stamp, the lead and the three deferral sentences, the days held and left' -ForEach @(
            @{ Variant = 'no profile row for the account'; ProfileEntry = $null }
            @{ Variant = 'a profile row with EventCount 0'; ProfileEntry = @{ EventCount = 0; Role = 'None' } }
        ) {
            $seatArgs = @{ Skus = @('SPE_E3', 'POWER_BI_PRO'); Ages = @{ POWER_BI_PRO = 5 } }
            if ($null -ne $ProfileEntry) { $seatArgs.ProfileEntry = $ProfileEntry }
            $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat @seatArgs)
            $cards.Count | Should -Be 1 -Because '176 writes one card for the standalone Pro'
            Assert-Lp176Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -What "176, $Variant"
        }

        It '176: the deferred card, whole and typed -- the lead, the three deferral sentences with the days and the figure, nothing else' {
            $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus @('SPE_E3', 'POWER_BI_PRO') -Ages @{ POWER_BI_PRO = 5 })
            $cards.Count | Should -Be 1
            $expected = "No Power BI activity was recorded for this account in the last 27 days. The license's assignment state last changed 5 days ago, so it may not yet have been held for the whole 27-day activity log window this check reads. The change is the most recent one to the assignment, which is not necessarily when the license was first assigned. No saving is counted yet; consider reviewing it again in 22 days, and if it is still unused then, removing it would free about $(Get-LgEur $script:lpProAnnual)/yr."
            $cards[0].Text | Should -BeExactly $expected
        }

        It '176: a licence held for 400 days books the card it booked before, byte for byte as the same seat with no evidence (the control)' {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1 -Because 'the control seat gets one card'
            Assert-Lp176Booked -Card $control[0] -Text (Get-Lp176Text -Window 27) -What '176 control'
            $seat = New-LpSeat -Skus $skus -Ages @{ POWER_BI_PRO = 400 }
            $graceRead = Get-LicenseGraceForSku -Ctx $seat.Ctx -Sku 'POWER_BI_PRO' -WindowDays 27
            $graceRead.Quality | Should -BeExactly 'Valid' -Because 'non-vacuity: the 400-day date was read as a believable date'
            $graceRead.Deferred | Should -BeOfType ([bool])
            $graceRead.Deferred | Should -Be $false -Because 'non-vacuity: 400 days is past the 27-day window, so the evidence defers nothing and the card is today''s'
            $mature = Invoke-LpDef $script:lpDef176 $seat
            $mature.Count | Should -Be 1
            Assert-LgSameCard -Actual $mature[0] -Expected $control[0] -What '176 at 400 days'
        }

        It '176: one second inside the window it is still deferred, with 1 day remaining' {
            $age = [timespan]::FromDays(27) - [timespan]::FromSeconds(1)
            $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus @('SPE_E3', 'POWER_BI_PRO') -Ages @{ POWER_BI_PRO = $age })
            $cards.Count | Should -Be 1
            Assert-Lp176Deferred -Card $cards[0] -Window 27 -Held 26 -Remaining 1 -What '176 at the window less a second'
        }

        It '176: at the full window, and a second past it, the licence has had its whole window and is not deferred' {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            foreach ($age in @([timespan]::FromDays(27), ([timespan]::FromDays(27) + [timespan]::FromSeconds(1)))) {
                $seat = New-LpSeat -Skus $skus -Ages @{ POWER_BI_PRO = $age }
                $graceRead = Get-LicenseGraceForSku -Ctx $seat.Ctx -Sku 'POWER_BI_PRO' -WindowDays 27
                $graceRead.Quality | Should -BeExactly 'Valid' -Because "non-vacuity: the date at $age was read as a believable date"
                $graceRead.ElapsedDays | Should -BeGreaterOrEqual 27 -Because 'non-vacuity: the licence is exactly at, or a second past, the window'
                $cards = Invoke-LpDef $script:lpDef176 $seat
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "176 at $age"
            }
        }

        It '176: <Variant> keeps today''s decision -- the card of the same seat with no evidence' -ForEach $lgUnknown {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            $seat = New-LpSeat -Skus $skus -Ages @{ POWER_BI_PRO = $Spec }
            $seat.Ctx.LicenseStateBySku['POWER_BI_PRO'] | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the licence has a row in the evidence map'
            $seat.Ctx.LicenseStateBySku['POWER_BI_PRO'].Quality | Should -BeExactly $Quality -Because "non-vacuity: the real builder reads $Variant as $Quality"
            $cards = Invoke-LpDef $script:lpDef176 $seat
            $cards.Count | Should -Be 1
            Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "176 with $Variant"
            $cards[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because 'a date nobody can believe defers nothing'
        }

        It '176: a context that carries no licence-state evidence at all (no clock, an empty map) books the card it booked before' {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $withRows = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{})
            $legacy = New-LpSeat -Skus $skus
            $legacy.Ctx.LicenseStateAsOfUtc | Should -BeNullOrEmpty -Because 'non-vacuity: the class default is no clock'
            @($legacy.Ctx.LicenseStateBySku.Keys).Count | Should -Be 0 -Because 'non-vacuity: the class default is an empty map'
            $cards = Invoke-LpDef $script:lpDef176 $legacy
            $cards.Count | Should -Be 1
            Assert-LgSameCard -Actual $cards[0] -Expected $withRows[0] -What '176 on a legacy context'
        }

        It '176: another licence''s date never holds or releases the Pro -- a recent suite beside a mature Pro books, a mature suite beside a recent Pro defers, a recent suite with no row for the Pro books' {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            $released = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{ SPE_E3 = 5; POWER_BI_PRO = 400 })
            $released.Count | Should -Be 1
            Assert-LgSameCard -Actual $released[0] -Expected $control[0] -What '176, the suite recent and the Pro mature'
            $noRowSeat = New-LpSeat -Skus $skus -Ages @{ SPE_E3 = 5 }
            $noRowSeat.Ctx.LicenseStateBySku.ContainsKey('POWER_BI_PRO') | Should -Be $false -Because 'non-vacuity: the Pro has no row'
            $noRow = Invoke-LpDef $script:lpDef176 $noRowSeat
            $noRow.Count | Should -Be 1
            Assert-LgSameCard -Actual $noRow[0] -Expected $control[0] -What '176, the suite recent and no row for the Pro'
            $held = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{ SPE_E3 = 400; POWER_BI_PRO = 5 })
            $held.Count | Should -Be 1
            Assert-Lp176Deferred -Card $held[0] -Window 27 -Held 5 -Remaining 22 -What '176, the suite mature and the Pro recent'
            # the account-wide date of the last licence change is not this licence's date either
            $touched = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Set @{ LastLicenseChange = '2026-11-02' } -Ages @{ SPE_E3 = 1; POWER_BI_PRO = 400 })
            $touched.Count | Should -Be 1
            Assert-LgSameCard -Actual $touched[0] -Expected $control[0] -What '176, an account touched this week and a mature Pro'
        }

        It '176: a licence whose state changed half a day ago says "less than a day ago" and has the whole window to wait' {
            $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus @('SPE_E3', 'POWER_BI_PRO') -Ages @{ POWER_BI_PRO = 0.5 })
            $cards.Count | Should -Be 1
            Assert-Lp176Deferred -Card $cards[0] -Window 27 -Held 0 -Remaining 27 -What '176 at half a day'
        }

        It '176: the group note stays on the card -- after the deferral sentences on the deferred card, before the money sentence on the booked one' {
            $set = @{ LicenseGroupsBySku = @{ POWER_BI_PRO = @('Contoso Pro Users') } }
            $note = Get-LpGroupNote 'Power BI Pro' 'Contoso Pro Users'
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Set $set -Ages @{})
            $control.Count | Should -Be 1
            Assert-Lp176Booked -Card $control[0] -Text (Get-Lp176Text -Window 27 -Group $note) -What '176 control with a group'
            $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Set $set -Ages @{ POWER_BI_PRO = 5 })
            $cards.Count | Should -Be 1
            Assert-Lp176Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Group $note -What '176 deferred with a group'
        }
    }

    Context '176 -- the window is the one the collector read' {
        It '176 at <Setting>, a licence <Age> days old: <Expect> (the window is <Window> days)' -ForEach $lpWindowRows {
            $seatArgs = @{ Skus = @('SPE_E3', 'POWER_BI_PRO'); Window = $Window; OmitWindowKey = $OmitKey }
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat @seatArgs -Ages @{})
            $control.Count | Should -Be 1
            Assert-Lp176Booked -Card $control[0] -Text (Get-Lp176Text -Window $Window) -What "176 control at $Setting"
            $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat @seatArgs -Ages @{ POWER_BI_PRO = $Age })
            $cards.Count | Should -Be 1
            if ($Expect -eq 'deferred') {
                Assert-Lp176Deferred -Card $cards[0] -Window $Window -Held ([int][math]::Floor([double]$Age)) -Remaining ([int][math]::Ceiling([double]($Window - $Age))) -What "176 at $Setting"
            } else {
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "176 at $Setting"
            }
        }
    }

    Context '176 -- what the rule leaves exactly as it was' {
        It '176, <Variant>: a recent licence is the Savings-0 truncated card of the same seat with no evidence -- grace does not touch the completeness gate' -ForEach @(
            @{ Variant = 'a truncated log'; Complete = $false; OmitComplete = $false; Read = 12 }
            @{ Variant = 'a log with no completeness answer'; Complete = $true; OmitComplete = $true; Read = 28 }
        ) {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Complete $Complete -OmitCompleteKey:$OmitComplete -Ages @{})
            $control.Count | Should -Be 1
            $truncated = "No Power BI activity was recorded for this account in the $Read days read before the collection was cut short. The activity log for this run was truncated, so absence of use cannot be confirmed. Consider verifying in the Power BI admin usage metrics before acting. Annual cost: $(Get-LgEur $script:lpProAnnual)."
            $control[0].Text | Should -BeExactly $truncated -Because 'non-vacuity: the control is the truncated card'
            $control[0].Savings | Should -BeOfType ([decimal])
            $control[0].Savings | Should -Be 0
            foreach ($age in @(5, 400)) {
                $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Complete $Complete -OmitCompleteKey:$OmitComplete -Ages @{ POWER_BI_PRO = $age })
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "176 with $Variant at $age days"
                @($cards[0].Metadata.Keys).Count | Should -Be 0 -Because 'a truncated card carries no stamp and no grace key'
            }
        }

        It '176: an unpriced Pro books no figure at any age -- the recent licence has the card of the same seat with no evidence' {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $control = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{}) }
            $control.Count | Should -Be 1
            $unpriced = (Get-LpLead 27) + ' Consider whether its standalone Power BI Pro license is still needed.' + ' Power BI Pro is not in the current price list, so no saving is quoted.'
            $control[0].Text | Should -BeExactly $unpriced -Because 'non-vacuity: the control is the unpriced card'
            $control[0].Savings | Should -BeOfType ([decimal])
            $control[0].Savings | Should -Be 0
            foreach ($age in @(5, 400)) {
                $cards = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{ POWER_BI_PRO = $age }) }
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "176 unpriced at $age days"
                $cards[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
            }
        }

        It '176, <Name>: the arm is not absence-based and is untouched -- the recent licence has the card of the same seat with no evidence' -ForEach @(
            @{ Name = 'a view-only account on qualifying capacity'; Activity = 'ViewReport'; Workspace = 'ws-f64'; Map = $null; Tag = 'PBI_VIEWER_FREE'; Books = $true }
            @{ Name = 'a view-only account on shared capacity'; Activity = 'ViewReport'; Workspace = 'ws-pro'
               Map = @{ 'ws-pro' = @{ Name = 'Contoso Shared'; CapacityId = 'cap-2'; Sku = 'Pro'; CapacityState = 'Active'; AllowsFreeViewers = $false; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
               Tag = 'PBI_VIEWER_BLOCKED'; Books = $false }
            @{ Name = 'an author'; Activity = 'EditReport'; Workspace = 'ws-f64'; Map = $null; Tag = ''; Books = $false }
        ) {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $rows = @(1..3 | ForEach-Object { [PSCustomObject]@{ UserId = $script:lgUpn; Activity = $Activity; CreationTime = '2026-10-20T10:00:00Z'; WorkspaceId = $Workspace } })
            $seatArgs = @{ Skus = $skus; Rows = $rows }
            if ($null -ne $Map) { $seatArgs.WorkspaceMap = $Map }
            $control = Invoke-LpDef $script:lpDef176 (New-LpSeat @seatArgs -Ages @{})
            if ($Tag -eq '') {
                $control.Count | Should -Be 0 -Because 'an author keeps the Pro silently, as before'
            } else {
                $control.Count | Should -Be 1
                $control[0].Tag | Should -BeExactly $Tag -Because 'non-vacuity: the seat reaches the arm this row names'
                if ($Books) {
                    $control[0].Savings | Should -BeOfType ([decimal])
                    $control[0].Savings | Should -Be $script:lpProAnnual -Because 'non-vacuity: the viewer arm books the Pro today'
                }
            }
            foreach ($age in @(5, 400)) {
                $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat @seatArgs -Ages @{ POWER_BI_PRO = $age })
                $cards.Count | Should -Be $control.Count -Because "$Name at $age days"
                if ($control.Count -eq 1) {
                    Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "176, $Name at $age days"
                    $cards[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because 'this arm is never deferred'
                }
            }
        }

        It '176: after <Name> no card is written, however new the licence is' -ForEach $lpStandDownRows {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $prior = @(New-LgPrior -Tag $PriorTag -Savings $PriorSavings)
            $alone = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages @{ POWER_BI_PRO = 5 })
            $alone.Count | Should -Be 1 -Because 'non-vacuity: the same recent seat writes its card when nothing stands in the way'
            foreach ($ages in @(@{}, @{ POWER_BI_PRO = 5 }, @{ POWER_BI_PRO = 400 })) {
                $cards = Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages $ages) -Prior $prior
                $cards.Count | Should -Be 0 -Because "$Name stands the card down before any arm runs"
            }
        }

        It '176, a claim by <Tag> on the Pro: no card is written at any age, and a claim on another licence leaves the card alone' -ForEach @(
            @{ Tag = 'DUPLICATE'; Savings = 100d }
            @{ Tag = 'INACTIVE_ADDON'; Savings = 145.20d }
            @{ Tag = 'PBI_OVERLAP'; Savings = 145.20d }
            @{ Tag = 'NON_HUMAN_ADDON'; Savings = 145.20d }
        ) {
            $skus = @('SPE_E3', 'POWER_BI_PRO')
            $claim = @(New-LgPrior -Tag $Tag -Savings $Savings -Skus @('POWER_BI_PRO'))
            $elsewhere = @(New-LgPrior -Tag $Tag -Savings $Savings -Skus @('SPE_E3'))
            foreach ($ages in @(@{}, @{ POWER_BI_PRO = 5 }, @{ POWER_BI_PRO = 400 })) {
                (Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages $ages) -Prior $claim).Count | Should -Be 0 -Because "a claim by $Tag on the Pro comes first"
                (Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages $ages) -Prior $elsewhere).Count | Should -Be 1 -Because 'a claim on another licence is no claim on the Pro'
            }
        }

        It '176: a Premium Per User holder (<Part>) gets no card at any age -- 178 owns that seat' -ForEach @(
            @{ Part = 'PBI_PREMIUM_PER_USER' }
            @{ Part = 'POWER_BI_PREMIUM_PER_USER' }
            @{ Part = 'PBI_PREMIUM_PER_USER_ADDON' }
        ) {
            $skus = @('SPE_E3', 'POWER_BI_PRO', $Part)
            foreach ($ages in @(@{}, @{ POWER_BI_PRO = 5 }, @{ POWER_BI_PRO = 400 })) {
                (Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus $skus -Ages $ages)).Count | Should -Be 0
            }
            (Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus @('SPE_E3', 'POWER_BI_PRO') -Ages @{ POWER_BI_PRO = 5 })).Count | Should -Be 1 -Because 'non-vacuity: the same Pro without the Premium Per User licence writes its card'
        }

        It '176: a Pro beside a Pro-bearing suite gets no card at any age -- 240 owns that seat' {
            foreach ($ages in @(@{}, @{ POWER_BI_PRO = 5 }, @{ POWER_BI_PRO = 400 })) {
                (Invoke-LpDef $script:lpDef176 (New-LpSeat -Skus @('SPE_E5', 'POWER_BI_PRO') -Ages $ages)).Count | Should -Be 0
            }
        }
    }

    Context '178 -- one licence' {
        It '178, <Ppu> alone: a licence whose own state changed 5 days ago is deferred -- Savings 0, Review, Tier 2, no stamp, the lead and the three deferral sentences, the days held and left' -ForEach $lpPpuRows {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', $Ppu) -Ages @{ $Ppu = 5 })
            $cards.Count | Should -Be 1 -Because '178 writes one card for the seat'
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $script:lpAnnual[$Ppu] -LeadPart $Ppu -What "178 $Ppu, recent"
        }

        It '178: the deferred card, whole and typed -- the lead, the three deferral sentences naming the licence, with the days and the figure, nothing else' {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER') -Ages @{ PBI_PREMIUM_PER_USER = 5 })
            $cards.Count | Should -Be 1
            $expected = "No Power BI activity was recorded for this account in the last 27 days. The Power BI Premium Per User license's assignment state last changed 5 days ago, so it may not yet have been held for the whole 27-day activity log window this check reads. The change is the most recent one to the assignment, which is not necessarily when the license was first assigned. No saving is counted yet; consider reviewing it again in 22 days, and if it is still unused then, removing it would free about $(Get-LgEur $script:lpAnnual['PBI_PREMIUM_PER_USER'])/yr."
            $cards[0].Text | Should -BeExactly $expected
        }

        It '178, <Ppu> alone: a licence held for 400 days books the card it booked before, byte for byte as the same seat with no evidence (the control)' -ForEach $lpPpuRows {
            $skus = @('SPE_E3', $Ppu)
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1 -Because 'the control seat gets one card'
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack 'ppu' -Window 27) -Savings $script:lpAnnual[$Ppu] -Stamp @($Ppu) -What "178 control, $Ppu"
            $seat = New-LpSeat -Skus $skus -Ages @{ $Ppu = 400 }
            $graceRead = Get-LicenseGraceForSku -Ctx $seat.Ctx -Sku $Ppu -WindowDays 27
            $graceRead.Quality | Should -BeExactly 'Valid' -Because 'non-vacuity: the 400-day date was read as a believable date'
            $graceRead.Deferred | Should -BeOfType ([bool])
            $graceRead.Deferred | Should -Be $false -Because 'non-vacuity: 400 days is past the 27-day window, so the evidence defers nothing and the card is today''s'
            $mature = Invoke-LpDef $script:lpDef178 $seat
            $mature.Count | Should -Be 1
            Assert-LgSameCard -Actual $mature[0] -Expected $control[0] -What "178 $Ppu at 400 days"
        }

        It '178: one second inside the window it is still deferred, with 1 day remaining' {
            $age = [timespan]::FromDays(27) - [timespan]::FromSeconds(1)
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER') -Ages @{ PBI_PREMIUM_PER_USER = $age })
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 26 -Remaining 1 -Cost $script:lpAnnual['PBI_PREMIUM_PER_USER'] -LeadPart 'PBI_PREMIUM_PER_USER' -What '178 at the window less a second'
        }

        It '178: at the full window, and a second past it, the licence has had its whole window and is not deferred' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            foreach ($age in @([timespan]::FromDays(27), ([timespan]::FromDays(27) + [timespan]::FromSeconds(1)))) {
                $seat = New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = $age }
                $graceRead = Get-LicenseGraceForSku -Ctx $seat.Ctx -Sku 'PBI_PREMIUM_PER_USER' -WindowDays 27
                $graceRead.Quality | Should -BeExactly 'Valid' -Because "non-vacuity: the date at $age was read as a believable date"
                $graceRead.ElapsedDays | Should -BeGreaterOrEqual 27 -Because 'non-vacuity: the licence is exactly at, or a second past, the window'
                $cards = Invoke-LpDef $script:lpDef178 $seat
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 at $age"
            }
        }

        It '178: <Variant> keeps today''s decision -- the card of the same seat with no evidence' -ForEach $lgUnknown {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            $seat = New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = $Spec }
            $seat.Ctx.LicenseStateBySku['PBI_PREMIUM_PER_USER'] | Should -Not -BeNullOrEmpty -Because 'non-vacuity: the licence has a row in the evidence map'
            $seat.Ctx.LicenseStateBySku['PBI_PREMIUM_PER_USER'].Quality | Should -BeExactly $Quality -Because "non-vacuity: the real builder reads $Variant as $Quality"
            $cards = Invoke-LpDef $script:lpDef178 $seat
            $cards.Count | Should -Be 1
            Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 with $Variant"
            $cards[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because 'a date nobody can believe defers nothing'
        }

        It '178: a context that carries no licence-state evidence at all (no clock, an empty map) books the card it booked before' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $withRows = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $legacy = New-LpSeat -Skus $skus
            $legacy.Ctx.LicenseStateAsOfUtc | Should -BeNullOrEmpty -Because 'non-vacuity: the class default is no clock'
            @($legacy.Ctx.LicenseStateBySku.Keys).Count | Should -Be 0 -Because 'non-vacuity: the class default is an empty map'
            $cards = Invoke-LpDef $script:lpDef178 $legacy
            $cards.Count | Should -Be 1
            Assert-LgSameCard -Actual $cards[0] -Expected $withRows[0] -What '178 on a legacy context'
        }

        It '178: a licence whose state changed half a day ago says "less than a day ago" and has the whole window to wait' {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER') -Ages @{ PBI_PREMIUM_PER_USER = 0.5 })
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 0 -Remaining 27 -Cost $script:lpAnnual['PBI_PREMIUM_PER_USER'] -LeadPart 'PBI_PREMIUM_PER_USER' -What '178 at half a day'
        }

        It '178: the group note stays on the card -- after the deferral sentences on the deferred card, before the money sentence on the booked one' {
            $set = @{ LicenseGroupsBySku = @{ PBI_PREMIUM_PER_USER = @('Contoso PPU Users') } }
            $note = Get-LpGroupNote 'Power BI Premium Per User' 'Contoso PPU Users'
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{})
            $control.Count | Should -Be 1
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack 'ppu' -Window 27 -Spliced $note) -Savings $script:lpAnnual['PBI_PREMIUM_PER_USER'] -Stamp @('PBI_PREMIUM_PER_USER') -What '178 control with a group'
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{ PBI_PREMIUM_PER_USER = 5 })
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $script:lpAnnual['PBI_PREMIUM_PER_USER'] -LeadPart 'PBI_PREMIUM_PER_USER' -Group $note -What '178 deferred with a group'
        }
    }

    Context '178 -- each leg has its own clock' {
        It '178: the Premium Per User licence recent and the standalone Pro mature books the Pro leg only, stamps only the Pro, and names the Premium Per User licence as held back' {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 })
            $cards.Count | Should -Be 1
            # The advice names the Pro alone (the leg that books) and offers no alternative; the held-back licence gets its two sentences
            # with the days left to wait, and the closing sentence follows them once.
            $expected = "No Power BI activity was recorded for this account in the last 27 days. Consider whether its Power BI Pro license is still needed. The Power BI Premium Per User license changed state 5 days ago, so it may not yet have been held for the whole 27-day activity log window. The Power BI Premium Per User license is not counted in this figure; consider reviewing it again in 22 days. The date is the most recent state change to that assignment, which is not necessarily when it was first assigned. Potential annual savings: $(Get-LgEur $script:lpProAnnual)."
            Assert-Lp178Booked -Card $cards[0] -Text $expected -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER') -What '178 PPU recent, Pro mature'
            foreach ($gone in @('keeping', 'smaller step', 'removing only', 'Premium Per User licenses', 'Premium Per User license is still needed')) {
                $cards[0].Text.Contains($gone) | Should -BeFalse -Because "the card books the Pro alone, so it neither offers to keep the Pro nor names the held-back licence as a licence to review ($gone)"
            }
        }

        It '178: the standalone Pro recent and the Premium Per User licence mature books the Premium Per User leg only, stamps only that licence, and names the Pro as held back' {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 })
            $cards.Count | Should -Be 1
            $expected = "No Power BI activity was recorded for this account in the last 27 days. Consider whether its Power BI Premium Per User license is still needed. The Power BI Pro license changed state 5 days ago, so it may not yet have been held for the whole 27-day activity log window. The Power BI Pro license is not counted in this figure; consider reviewing it again in 22 days. The date is the most recent state change to that assignment, which is not necessarily when it was first assigned. Potential annual savings: $(Get-LgEur $script:lpAnnual['PBI_PREMIUM_PER_USER'])."
            Assert-Lp178Booked -Card $cards[0] -Text $expected -Savings $script:lpAnnual['PBI_PREMIUM_PER_USER'] -Stamp @('PBI_PREMIUM_PER_USER') -HeldBack @('POWER_BI_PRO') -What '178 PPU mature, Pro recent'
            foreach ($gone in @('keeping', 'smaller step', 'removing only', 'Power BI Pro and Premium Per User licenses')) {
                $cards[0].Text.Contains($gone) | Should -BeFalse -Because "the card books the Premium Per User licence alone, so it does not offer to keep the Pro that is held back ($gone)"
            }
        }

        It '178: both recent gives the deferred card -- the Premium Per User licence''s days, the cost of both, one sentence naming the Pro, no stamp' {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 12 })
            $cards.Count | Should -Be 1
            $both = [math]::Round($script:lpAnnual['PBI_PREMIUM_PER_USER'] + $script:lpProAnnual, 2)
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $both -LeadPart 'PBI_PREMIUM_PER_USER' -Others (Get-Lp178Others -Parts @('POWER_BI_PRO') -Window 27) -What '178 both recent'
            $expected = "No Power BI activity was recorded for this account in the last 27 days. The Power BI Premium Per User license's assignment state last changed 5 days ago, so it may not yet have been held for the whole 27-day activity log window this check reads. The change is the most recent one to the assignment, which is not necessarily when the license was first assigned. No saving is counted yet; consider reviewing it again in 22 days, and if it is still unused then, removing it would free about $(Get-LgEur $both)/yr. The Power BI Pro license also changed state within the last 27 days, so it is held back too and its cost is included in that amount."
            $cards[0].Text | Should -BeExactly $expected
        }

        It '178: both mature books the whole figure it booked before, byte for byte as the same seat with no evidence (the control)' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            $both = Get-LpSum @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack 'ppu+pro' -Window 27) -Savings $both -Stamp @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -What '178 control, PPU + Pro'
            $mature = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 400 })
            $mature.Count | Should -Be 1
            Assert-LgSameCard -Actual $mature[0] -Expected $control[0] -What '178 PPU + Pro, both mature'
        }

        It '178: the add-on spelling on the Pro -- the add-on recent holds the Pro back with it (nothing else under the add-on carries Power BI Pro), the Pro recent books the add-on, and both recent lead with the Pro' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $addon = $script:lpAnnual['PBI_PREMIUM_PER_USER_ADDON']
            $held = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 400 })
            $held.Count | Should -Be 1
            # The Pro is a Pro-bearing licence under the add-on, and the add-on is held back: removing the Pro would leave the add-on with nothing to upgrade, so the Pro is held back WITH it.
            # The card is the deferred one (Savings 0, no stamp), led by the add-on (the only leg with a clock), with a sentence of its own for the Pro.
            $both2 = Get-LpSum @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $expected = "No Power BI activity was recorded for this account in the last 27 days. The Premium Per User add-on's assignment state last changed 5 days ago, so it may not yet have been held for the whole 27-day activity log window this check reads. The change is the most recent one to the assignment, which is not necessarily when the add-on was first assigned. No saving is counted yet; consider reviewing it again in 22 days, and if it is still unused then, removing it would free about $(Get-LgEur $both2)/yr. The Power BI Pro license is held back too, because the Premium Per User add-on needs it underneath; its cost is included in that amount."
            $held[0].Text | Should -BeExactly $expected
            Assert-Lp178Deferred -Card $held[0] -Window 27 -Held 5 -Remaining 22 -Cost $both2 -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others (Get-Lp178With -Parts @('POWER_BI_PRO')) -HeldBack @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -WithAddOn @('POWER_BI_PRO') -What '178 add-on recent, Pro mature'
            $reverse = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 400; POWER_BI_PRO = 5 })
            $reverse.Count | Should -Be 1
            $expected = "No Power BI activity was recorded for this account in the last 27 days. Consider whether its Power BI Premium Per User Add-On is still needed. The Power BI Pro license changed state 5 days ago, so it may not yet have been held for the whole 27-day activity log window. The Power BI Pro license is not counted in this figure; consider reviewing it again in 22 days. The date is the most recent state change to that assignment, which is not necessarily when it was first assigned. Potential annual savings: $(Get-LgEur $addon)."
            Assert-Lp178Booked -Card $reverse[0] -Text $expected -Savings $addon -Stamp @('PBI_PREMIUM_PER_USER_ADDON') -HeldBack @('POWER_BI_PRO') -What '178 add-on mature, Pro recent'
            # Both recent: the Pro has more days to wait (24 against 18), so it leads the deferred card and the add-on is the one named as held back too.
            $both = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 9; POWER_BI_PRO = 3 })
            $both.Count | Should -Be 1
            Assert-Lp178Deferred -Card $both[0] -Window 27 -Held 3 -Remaining 24 -Cost (Get-LpSum @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')) -LeadPart 'POWER_BI_PRO' -Others (Get-Lp178Others -Parts @('PBI_PREMIUM_PER_USER_ADDON') -Window 27) -What '178 add-on and Pro recent'
        }

        It '178, the legacy spelling (POWER_BI_PREMIUM_PER_USER) beside a Pro: its own clock decides, and the card stamps and names the spelling the account holds' {
            $skus = @('SPE_E3', 'POWER_BI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ POWER_BI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 })
            $cards.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('POWER_BI_PRO') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PREMIUM_PER_USER'; Age = 5 })) -Amount $script:lpProAnnual
            Assert-Lp178Booked -Card $cards[0] -Text $text -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('POWER_BI_PREMIUM_PER_USER') -What '178 legacy PPU recent, Pro mature'
            $reverse = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ POWER_BI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 })
            $reverse.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('POWER_BI_PREMIUM_PER_USER') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = 5 })) -Amount $script:lpAnnual['POWER_BI_PREMIUM_PER_USER']
            Assert-Lp178Booked -Card $reverse[0] -Text $text -Savings $script:lpAnnual['POWER_BI_PREMIUM_PER_USER'] -Stamp @('POWER_BI_PREMIUM_PER_USER') -HeldBack @('POWER_BI_PRO') -What '178 legacy PPU mature, Pro recent'
        }

        It '178 <Name>: the recent legs are held back out of the figure and the stamp, the mature legs book, and every leg is read on its own clock' -ForEach $lpComboRows {
            $skus = @('SPE_E3') + $Legs
            # The recent legs are 5, 12 and 20 days old and every other leg 400, so a clock taken from the wrong leg shows in the days.
            $recentAges = @(5, 12, 20)
            $ages = @{}
            $next = 0
            foreach ($leg in $Legs) {
                if ($Recent -contains $leg) { $ages[$leg] = $recentAges[$next]; $next++ } else { $ages[$leg] = 400 }
            }
            $heldLegs = @($Legs | Where-Object { $Recent -contains $_ })
            $bookedLegs = @($Legs | Where-Object { $Recent -notcontains $_ })
            # The add-on held back on its own clock, a leg that would book, and no Pro-bearing licence (the Premium Per User licence, the Pro) held back to stay under it:
            # the legs that would book are held back WITH the add-on, and the card is the deferred one.
            $withAddOn = @()
            if (($heldLegs -contains 'PBI_PREMIUM_PER_USER_ADDON') -and $bookedLegs.Count -gt 0 -and @($heldLegs | Where-Object { $_ -ne 'PBI_PREMIUM_PER_USER_ADDON' }).Count -eq 0) { $withAddOn = $bookedLegs }
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack $Stack -Window 27) -Savings (Get-LpSum $Legs) -Stamp $Legs -What "178 control, $Stack"
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages)
            $cards.Count | Should -Be 1
            if ($bookedLegs.Count -eq 0) {
                # Every leg is held back; the first recent leg has the most days left (age 5), so it leads, as the stack's order would have it too.
                $leadAge = $ages[$heldLegs[0]]
                $others = @($heldLegs | Select-Object -Skip 1)
                $othersText = ''
                if ($others.Count -gt 0) { $othersText = Get-Lp178Others -Parts $others -Window 27 }
                Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held $leadAge -Remaining (27 - $leadAge) -Cost (Get-LpSum $heldLegs) -LeadPart $heldLegs[0] -Others $othersText -What "178 $Name"
            } elseif ($withAddOn.Count -gt 0) {
                $addonAge = $ages['PBI_PREMIUM_PER_USER_ADDON']
                Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held $addonAge -Remaining (27 - $addonAge) -Cost (Get-LpSum $Legs) -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others (Get-Lp178With -Parts $withAddOn) -HeldBack $Legs -WithAddOn $withAddOn -What "178 $Name"
            } else {
                # Some legs book: the card says what the legs that book are worth, names only those in its advice, offers no alternative, and
                # gives each held-back leg its two sentences (with the days left) and the closing sentence once.
                $heldBackText = Get-Lp178HeldBackNotes -Legs @(foreach ($leg in $heldLegs) { @{ Part = $leg; Age = $ages[$leg] } }) -Window 27
                $text = Get-Lp178PartText -Booked $bookedLegs -Window 27 -Spliced $heldBackText -Amount (Get-LpSum $bookedLegs)
                Assert-Lp178Booked -Card $cards[0] -Text $text -Savings (Get-LpSum $bookedLegs) -Stamp $bookedLegs -HeldBack $heldLegs -What "178 $Name"
                foreach ($gone in @('smaller step', 'keeping', 'removing only', 'If Power BI is still used occasionally', 'already holds a Power BI Pro license')) {
                    $cards[0].Text.Contains($gone) | Should -BeFalse -Because "$Name : a card with a held-back leg offers no alternative ($gone)"
                }
                ([regex]::Matches($cards[0].Text, [regex]::Escape((Get-Lp178Disclosure -Count $heldLegs.Count)))).Count | Should -Be 1 -Because "$Name : the closing sentence appears once, however many legs are held back"
                ([regex]::Matches($cards[0].Text, 'The date is|Each date is')).Count | Should -Be 1 -Because "$Name : and it is the one form for this many held-back legs"
            }
        }

        It '178 <Name>: the held-back leg with the MOST days left leads the deferred card, whatever its place in the stack -- its days, its name, the others in the stack''s order' -ForEach $lpAllRecentRows {
            $skus = @('SPE_E3') + $Legs
            # The first leg is the oldest and the last the newest (20, 13 or 6 days), so the stack's order and the days left disagree: the last leg has the most days left.
            $ages = @{}
            for ($i = 0; $i -lt $Legs.Count; $i++) { $ages[$Legs[$i]] = 20 - 7 * $i }
            $lead = $Legs[$Legs.Count - 1]
            $others = @($Legs | Select-Object -First ($Legs.Count - 1))
            $othersText = ''
            if ($others.Count -gt 0) { $othersText = Get-Lp178Others -Parts $others -Window 27 }
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages)
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held $ages[$lead] -Remaining (27 - $ages[$lead]) -Cost (Get-LpSum $Legs) -LeadPart $lead -Others $othersText -What "178 $Name, reverse ages"
        }

        It '178 <Name>: held back at the same age, the leg that comes first in the stack leads (the Premium Per User licence, then the add-on, then the Pro)' -ForEach $lpAllRecentRows {
            $skus = @('SPE_E3') + $Legs
            $ages = @{}
            foreach ($leg in $Legs) { $ages[$leg] = 8 }
            $others = @($Legs | Select-Object -Skip 1)
            $othersText = ''
            if ($others.Count -gt 0) { $othersText = Get-Lp178Others -Parts $others -Window 27 }
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages)
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 8 -Remaining 19 -Cost (Get-LpSum $Legs) -LeadPart $Legs[0] -Others $othersText -What "178 $Name, a tie"
        }

        It '178: ages 9 (licence), 3 (add-on) and 20 (Pro) at a 27-day window -- the add-on has the most days left (24) and leads, so the review date covers every leg' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 9; PBI_PREMIUM_PER_USER_ADDON = 3; POWER_BI_PRO = 20 })
            $cards.Count | Should -Be 1
            $all = Get-LpSum @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $expected = "No Power BI activity was recorded for this account in the last 27 days. The Premium Per User add-on's assignment state last changed 3 days ago, so it may not yet have been held for the whole 27-day activity log window this check reads. The change is the most recent one to the assignment, which is not necessarily when the add-on was first assigned. No saving is counted yet; consider reviewing it again in 24 days, and if it is still unused then, removing it would free about $(Get-LgEur $all)/yr. The Power BI Premium Per User license and the Power BI Pro license also changed state within the last 27 days, so they are held back too and their cost is included in that amount."
            $cards[0].Text | Should -BeExactly $expected
            $cards[0].Metadata['GraceDaysHeld'] | Should -BeOfType ([int])
            $cards[0].Metadata['GraceDaysHeld'] | Should -Be 3 -Because 'the lead leg''s days held'
            $cards[0].Metadata['GraceDaysRemaining'] | Should -BeOfType ([int])
            $cards[0].Metadata['GraceDaysRemaining'] | Should -Be 24 -Because 'the lead leg''s days left: the most any held-back leg has to wait'
            $cards[0].Text.Contains('again in 24 days') | Should -BeTrue
            $cards[0].Text.Contains('again in 18 days') | Should -BeFalse -Because 'the licence''s own 18 days would end the review before the add-on has had its window'
            $cards[0].Text.Contains('again in 7 days') | Should -BeFalse
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 3 -Remaining 24 -Cost $all -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others (Get-Lp178Others -Parts @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Window 27) -What '178 ages 9, 3 and 20'
        }

        It '178: two held-back legs on a card that still books the third -- each gets its two sentences with its own days left, and the closing sentence appears once, after the last of them' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 9; PBI_PREMIUM_PER_USER_ADDON = 3; POWER_BI_PRO = 400 })
            $cards.Count | Should -Be 1
            $expected = "No Power BI activity was recorded for this account in the last 27 days. Consider whether its Power BI Pro license is still needed. " +
            "The Power BI Premium Per User license changed state 9 days ago, so it may not yet have been held for the whole 27-day activity log window. The Power BI Premium Per User license is not counted in this figure; consider reviewing it again in 18 days. " +
            "The Premium Per User add-on changed state 3 days ago, so it may not yet have been held for the whole 27-day activity log window. The Premium Per User add-on is not counted in this figure; consider reviewing it again in 24 days. " +
            "Each date is the most recent state change to its assignment, which is not necessarily when it was first assigned. " +
            "Potential annual savings: $(Get-LgEur $script:lpProAnnual)."
            Assert-Lp178Booked -Card $cards[0] -Text $expected -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON') -What '178 two legs held back'
            ([regex]::Matches($cards[0].Text, [regex]::Escape("Each date is"))).Count | Should -Be 1
            # the dashboards cut the body into these bullets, each a whole sentence
            $bullets = @([regex]::Split($cards[0].Text.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])'))
            $bullets.Count | Should -Be 8 -Because 'the lead, the advice, two sentences for each held-back licence, the closing sentence and the money sentence'
            ($bullets -ccontains "Each date is the most recent state change to its assignment, which is not necessarily when it was first assigned.") | Should -BeTrue
        }

        It '178, <Variant>: a leg whose date nobody can believe is not held -- the licence recent beside a Pro with that date books the Pro, and the Pro recent beside a licence with that date books the licence' -ForEach $lgUnknown {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = $Spec })
            $cards.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('POWER_BI_PRO') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER'; Age = 5 })) -Amount $script:lpProAnnual
            Assert-Lp178Booked -Card $cards[0] -Text $text -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER') -What "178, the Pro with $Variant"
            $reverse = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = $Spec; POWER_BI_PRO = 5 })
            $reverse.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('PBI_PREMIUM_PER_USER') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = 5 })) -Amount $ppu
            Assert-Lp178Booked -Card $reverse[0] -Text $text -Savings $ppu -Stamp @('PBI_PREMIUM_PER_USER') -HeldBack @('POWER_BI_PRO') -What "178, the licence with $Variant"
        }

        It '178: the suite''s date holds no Power BI leg and releases none' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{})
            $control.Count | Should -Be 1
            $released = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ SPE_E3 = 5; PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 400 })
            $released.Count | Should -Be 1
            Assert-LgSameCard -Actual $released[0] -Expected $control[0] -What '178, the suite recent and both legs mature'
            $held = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ SPE_E3 = 400; PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 })
            $held.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('POWER_BI_PRO') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER'; Age = 5 })) -Amount $script:lpProAnnual
            Assert-Lp178Booked -Card $held[0] -Text $text -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER') -What '178, the suite mature and the licence recent'
        }

        It '178: the group note follows the card''s lead leg -- the licence that books, or the lead of the held-back legs on the deferred card' {
            $set = @{ LicenseGroupsBySku = @{ PBI_PREMIUM_PER_USER = @('Contoso PPU Users'); POWER_BI_PRO = @('Contoso Pro Users') } }
            $ppuNote = Get-LpGroupNote 'Power BI Premium Per User' 'Contoso PPU Users'
            $proNote = Get-LpGroupNote 'Power BI Pro' 'Contoso Pro Users'
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $both = Get-LpSum @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{})
            $control.Count | Should -Be 1
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack 'ppu+pro' -Window 27 -Spliced $ppuNote) -Savings $both -Stamp @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -What '178 control with groups'
            $proBooks = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 })
            $proBooks.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('POWER_BI_PRO') -Window 27 -Spliced ($proNote + (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER'; Age = 5 }))) -Amount $script:lpProAnnual
            Assert-Lp178Booked -Card $proBooks[0] -Text $text -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER') -What '178, the Pro books: the Pro''s group, not the held-back licence''s'
            $ppuBooks = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 })
            $ppuBooks.Count | Should -Be 1
            $text = Get-Lp178PartText -Booked @('PBI_PREMIUM_PER_USER') -Window 27 -Spliced ($ppuNote + (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = 5 }))) -Amount $ppu
            Assert-Lp178Booked -Card $ppuBooks[0] -Text $text -Savings $ppu -Stamp @('PBI_PREMIUM_PER_USER') -HeldBack @('POWER_BI_PRO') -What '178, the licence books: its own group'
            # Both recent: the licence has the most days left (22 against 15), so it leads and its group is the one named ...
            $deferred = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 12 })
            $deferred.Count | Should -Be 1
            Assert-Lp178Deferred -Card $deferred[0] -Window 27 -Held 5 -Remaining 22 -Cost $both -LeadPart 'PBI_PREMIUM_PER_USER' -Others (Get-Lp178Others -Parts @('POWER_BI_PRO') -Window 27) -Group $ppuNote -What '178 deferred with groups: the lead leg''s group'
            # ... and when the Pro has the most days left (24 against 7) the Pro leads and the group note is the Pro's.
            $flipped = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{ PBI_PREMIUM_PER_USER = 20; POWER_BI_PRO = 3 })
            $flipped.Count | Should -Be 1
            Assert-Lp178Deferred -Card $flipped[0] -Window 27 -Held 3 -Remaining 24 -Cost $both -LeadPart 'POWER_BI_PRO' -Others (Get-Lp178Others -Parts @('PBI_PREMIUM_PER_USER') -Window 27) -Group $proNote -What '178 deferred with groups: the Pro leads and its group is named'
        }

        It '178: when the Premium Per User licence has no price the Pro leads the deferred card -- its days, its group note, and the gap sentence naming the licence that is not counted' {
            $set = @{ LicenseGroupsBySku = @{ PBI_PREMIUM_PER_USER = @('Contoso PPU Users'); POWER_BI_PRO = @('Contoso Pro Users') } }
            $proNote = Get-LpGroupNote 'Power BI Pro' 'Contoso Pro Users'
            # The deferred card has no figure, so the gap sentence points at "that amount"; a card that books keeps "the figure".
            $gap = ' Power BI Premium Per User is not in the current price list, so that cost is not included in that amount.'
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $cards = Use-LgNoPrice -Sku 'PBI_PREMIUM_PER_USER' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Set $set -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 }) }
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $script:lpProAnnual -LeadPart 'POWER_BI_PRO' -Group $proNote -Gap $gap -What '178 the Pro leads, the licence unpriced'
            $cards[0].Text.EndsWith('so that cost is not included in that amount.') | Should -BeTrue
            $cards[0].Text.Contains('the figure') | Should -BeFalse -Because 'a card that quotes no figure does not point at one'
            # The same seat with the licence mature books the Pro, and that card does have a figure.
            $booked = Use-LgNoPrice -Sku 'PBI_PREMIUM_PER_USER' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 400 }) }
            $booked.Count | Should -Be 1
            $booked[0].Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: this card books the Pro'
            $booked[0].Text.Contains(' Power BI Premium Per User is not in the current price list, so that cost is not included in the figure.') | Should -BeTrue
            $booked[0].Text.Contains('that amount') | Should -BeFalse
        }

        It '178: the held-back sentence says how long ago the state changed and how long is left to wait -- "less than a day ago" under a day, "1 day" at one, whole days after' -ForEach @(
            @{ Age = 0.5; Held = 0; Remaining = 27 }
            @{ Age = 1.5; Held = 1; Remaining = 26 }
            @{ Age = 25.5; Held = 25; Remaining = 2 }
            @{ Age = 26.9; Held = 26; Remaining = 1 }
        ) {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = $Age; POWER_BI_PRO = 400 })
            $cards.Count | Should -Be 1
            $words = 'less than a day ago'
            if ($Held -eq 1) { $words = '1 day ago' } elseif ($Held -gt 1) { $words = "$Held days ago" }
            $left = "$Remaining days"
            if ($Remaining -eq 1) { $left = '1 day' }
            $cards[0].Text.Contains("changed state $words, so it may not yet have been held") | Should -BeTrue -Because "the sentence for a leg $Age days old"
            $cards[0].Text.Contains("The Power BI Premium Per User license is not counted in this figure; consider reviewing it again in $left.") | Should -BeTrue -Because "a leg $Age days old has $left left of its 27-day window"
            Assert-Lp178Booked -Card $cards[0] -Text (Get-Lp178PartText -Booked @('POWER_BI_PRO') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER'; Age = $Age })) -Amount $script:lpProAnnual) -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER') -What "178, the licence $Age days old"
        }
    }

    Context '178 -- the add-on held back holds the Pro-bearing licence under it' {
        It '178, <Name>: the add-on recent and the rest mature -- the legs that would book are held back WITH it: the deferred card, Savings 0, no stamp, every leg listed, the sentence for them, the review date the add-on''s' -ForEach $lpWithRows {
            # non-vacuity: the same seat with no evidence books the whole stack and stamps it
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $Skus -Ages @{})
            $control.Count | Should -Be 1
            $control[0].Savings | Should -Be (Get-LpSum $Legs) -Because 'the control books every leg'
            @($control[0].Metadata['FlaggedSkus']) | Should -Be $Legs
            foreach ($addonAge in @(5, 20)) {
                $ages = @{}
                foreach ($leg in $Legs) { $ages[$leg] = 400 }
                $ages['PBI_PREMIUM_PER_USER_ADDON'] = $addonAge
                $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $Skus -Ages $ages)
                $cards.Count | Should -Be 1
                Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held $addonAge -Remaining (27 - $addonAge) -Cost (Get-LpSum $Legs) -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others (Get-Lp178With -Parts $With) -HeldBack $Legs -WithAddOn $With -What "178 $Name, add-on $addonAge days"
                $cards[0].Text.Contains('also changed state') | Should -BeFalse -Because 'a leg held with the add-on has no change of its own to speak of'
                $cards[0].Text.Contains('is held back too, because the Premium Per User add-on needs') -or $cards[0].Text.Contains('are held back too, because the Premium Per User add-on needs') | Should -BeTrue
                $cards[0].Text.Contains("again in $(Get-LgDays (27 - $addonAge))") | Should -BeTrue -Because 'the review date is the add-on''s'
            }
        }

        It '178, the three seats of the finding, whole and typed (the finding''s figures: 247.20, 496.80 and 351.60 a year)' {
            $window = 'the whole 27-day activity log window this check reads'
            $seatText = {
                param([decimal]$Cost, [string]$With)
                "No Power BI activity was recorded for this account in the last 27 days. The Premium Per User add-on's assignment state last changed 5 days ago, so it may not yet have been held for $window. The change is the most recent one to the assignment, which is not necessarily when the add-on was first assigned. No saving is counted yet; consider reviewing it again in 22 days, and if it is still unused then, removing it would free about $(Get-LgEur $Cost)/yr.$With"
            }
            $one = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 400 })
            $one.Count | Should -Be 1
            $one[0].Text | Should -BeExactly (& $seatText (Get-LpSum @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')) ' The Power BI Pro license is held back too, because the Premium Per User add-on needs it underneath; its cost is included in that amount.')
            $two = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 400 })
            $two.Count | Should -Be 1
            $two[0].Text | Should -BeExactly (& $seatText (Get-LpSum @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')) ' The Power BI Premium Per User license and the Power BI Pro license are held back too, because the Premium Per User add-on needs a license that includes Power BI Pro underneath; their cost is included in that amount.')
            $three = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON') -Ages @{ PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5 })
            $three.Count | Should -Be 1
            $three[0].Text | Should -BeExactly (& $seatText (Get-LpSum @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')) ' The Power BI Premium Per User license is held back too, because the Premium Per User add-on needs it underneath; its cost is included in that amount.')
            foreach ($card in @($one[0], $two[0], $three[0])) {
                $card.Savings | Should -BeOfType ([decimal])
                $card.Savings | Should -Be 0
                $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
                $card.Metadata['GraceDaysHeld'] | Should -Be 5
                $card.Metadata['GraceDaysRemaining'] | Should -Be 22
            }
            @($one[0].Metadata['GraceHeldWithAddOnSkus']) | Should -Be @('POWER_BI_PRO')
            @($two[0].Metadata['GraceHeldWithAddOnSkus']) | Should -Be @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            @($three[0].Metadata['GraceHeldWithAddOnSkus']) | Should -Be @('PBI_PREMIUM_PER_USER')
            @($two[0].Metadata['GraceDeferredSkus']) | Should -Be @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
        }

        It '178, <Name>: something that carries Power BI Pro stays under the add-on -- nothing is held with it and the card is what it was' -ForEach @(
            # a Pro-bearing licence held back on its own clock stays under the add-on, so the other leg still books
            @{ Name = 'the licence and the add-on recent, the Pro mature'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'); Ages = @{ PBI_PREMIUM_PER_USER = 5; PBI_PREMIUM_PER_USER_ADDON = 12; POWER_BI_PRO = 400 }
               Booked = @('POWER_BI_PRO'); Held = @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON') }
            @{ Name = 'the Pro and the add-on recent, the licence mature'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO'); Ages = @{ PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 12 }
               Booked = @('PBI_PREMIUM_PER_USER'); Held = @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') }
            # a Pro-bearing suite stays under the add-on
            @{ Name = 'Microsoft 365 E5 beside the licence (mature) and the add-on (recent)'; Skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON'); Ages = @{ PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }
               Booked = @('PBI_PREMIUM_PER_USER'); Held = @('PBI_PREMIUM_PER_USER_ADDON') }
        ) {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $Skus -Ages $Ages)
            $cards.Count | Should -Be 1
            $heldLegs = @($Held | ForEach-Object { @{ Part = $_; Age = $Ages[$_] } })
            $text = Get-Lp178PartText -Booked $Booked -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs $heldLegs -Window 27) -Amount (Get-LpSum $Booked)
            Assert-Lp178Booked -Card $cards[0] -Text $text -Savings (Get-LpSum $Booked) -Stamp $Booked -HeldBack $Held -What "178 $Name"
            $cards[0].Metadata.ContainsKey('GraceHeldWithAddOnSkus') | Should -BeFalse -Because 'nothing is held back with the add-on'
            $cards[0].Text.Contains('is held back too') | Should -BeFalse
        }

        It '178: Microsoft 365 E5 beside the add-on (recent) and a Pro -- the Pro is no leg (240 owns it), so the add-on defers alone, as it did before' {
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E5', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 400 })
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $script:lpAnnual['PBI_PREMIUM_PER_USER_ADDON'] -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -What '178 E5 + add-on recent + Pro'
            $cards[0].Metadata.ContainsKey('GraceHeldWithAddOnSkus') | Should -BeFalse
        }

        It '178: the reverse -- the Pro (or the licence) recent and the add-on mature books the add-on, naming the other as held back, as before' {
            $addon = $script:lpAnnual['PBI_PREMIUM_PER_USER_ADDON']
            $proRecent = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 400; POWER_BI_PRO = 5 })
            $proRecent.Count | Should -Be 1
            Assert-Lp178Booked -Card $proRecent[0] -Text (Get-Lp178PartText -Booked @('PBI_PREMIUM_PER_USER_ADDON') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = 5 })) -Amount $addon) -Savings $addon -Stamp @('PBI_PREMIUM_PER_USER_ADDON') -HeldBack @('POWER_BI_PRO') -What '178 Pro recent, add-on mature'
            $ppuRecent = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON') -Ages @{ PBI_PREMIUM_PER_USER = 5; PBI_PREMIUM_PER_USER_ADDON = 400 })
            $ppuRecent.Count | Should -Be 1
            Assert-Lp178Booked -Card $ppuRecent[0] -Text (Get-Lp178PartText -Booked @('PBI_PREMIUM_PER_USER_ADDON') -Window 27 -Spliced (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER'; Age = 5 })) -Amount $addon) -Savings $addon -Stamp @('PBI_PREMIUM_PER_USER_ADDON') -HeldBack @('PBI_PREMIUM_PER_USER') -What '178 licence recent, add-on mature'
        }

        It '178: a paid licence the catalogue cannot answer for is no Pro under the add-on -- unknown never lets the Pro''s euros through' {
            $unknown = 'CONTOSO_UNKNOWN_PAID_LICENCE'
            (Test-SkuGrantsPowerBiPro -Sku $unknown -SkuData $null -SkuList @($unknown)) | Should -BeExactly 'Unknown' -Because 'non-vacuity: the catalogue has no answer for it'
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO', $unknown) -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 400 })
            $cards.Count | Should -Be 1
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost (Get-LpSum @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')) -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others (Get-Lp178With -Parts @('POWER_BI_PRO')) -HeldBack @('PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -WithAddOn @('POWER_BI_PRO') -What '178 an unknown paid licence beside the add-on'
        }

        It '178: the closing sentence names no licence -- "The date" after one held-back leg, "Each date" after two, and neither says "the license''s"' {
            $one = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER_ADDON = 400; POWER_BI_PRO = 5 })
            $one.Count | Should -Be 1
            $bulletsOne = @([regex]::Split($one[0].Text.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])'))
            ($bulletsOne -ccontains 'The date is the most recent state change to that assignment, which is not necessarily when it was first assigned.') | Should -BeTrue
            $one[0].Text.Contains('Each date') | Should -BeFalse
            $two = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 9; PBI_PREMIUM_PER_USER_ADDON = 3; POWER_BI_PRO = 400 })
            $two.Count | Should -Be 1
            $bulletsTwo = @([regex]::Split($two[0].Text.Trim(), '(?<=[.!?])\s+(?=[A-Z0-9])'))
            ($bulletsTwo -ccontains 'Each date is the most recent state change to its assignment, which is not necessarily when it was first assigned.') | Should -BeTrue
            $two[0].Text.Contains('The date is') | Should -BeFalse
            foreach ($card in @($one[0], $two[0])) { $card.Text.Contains("license's most recent state change") | Should -BeFalse }
        }

        It '178: 175''s partial claim on the licence is taken off the amount the card quotes, and the sentence about it follows the sentence for the legs held with the add-on' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings 147.60d -Skus @('PBI_PREMIUM_PER_USER'))
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }) -Prior $prior
            $cards.Count | Should -Be 1
            $net = [math]::Round((Get-LpSum @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')) - 147.60, 2)
            $residual = ' A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for the Power BI Premium Per User license, so only the remainder is included in that amount.'
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $net -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others (Get-Lp178With -Parts @('PBI_PREMIUM_PER_USER')) -Residual $residual -HeldBack $skus[1..2] -WithAddOn @('PBI_PREMIUM_PER_USER') -What '178 add-on recent, a claim on the licence'
        }
    }

    Context '178 -- the kept set counts only licences that really stay as a Pro base under the held-back add-on' {
        # Three licences answer 'Yes' to Test-SkuGrantsPowerBiPro and still are no Pro base under the held-back add-on: one an earlier card
        # claims, one whose Power BI Pro plan is switched off, and the free trial. Each seat is run through the WHOLE catalogue (the
        # engine's own entry point, the audit's order), so the earlier card, the overlap card and every later card are real.
        # Every row carries every key (strict mode): OffSku = the licence whose Power BI plan is off and OffPlans the plan names, '' / @() for none.
        $lkActive = @{ EmailTotal = 120; TeamsTotal = 80; TeamsPrivateMsg = 30; UsesDesktop = $true; TeamsUsesDesktop = $true }
        $lkWebOnly = @{ EmailTotal = 120; UsesWeb = $true; UsesMobile = $true }
        $lkE5 = [string[]]@('SPE_E5', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON')
        $lkE5Ages = @{ SPE_E5 = 400; PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }
        $lkProAges = @{ POWER_BI_INDIVIDUAL_USER = 400; POWER_BI_PRO = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }
        $lkRecentPpuAges = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }
        $lkHeldWithRows = @(
            @{ Name = 'an earlier card claims the Pro-bearing suite (080 books Microsoft 365 E5 down to F3 on a web-only seat)'; Skus = $lkE5; Ages = $lkE5Ages; Set = $lkWebOnly; OffSku = ''; OffPlans = [string[]]@()
               Claim = 'FRONTLINE'; ClaimSku = 'SPE_E5'; With = @('PBI_PREMIUM_PER_USER') }
            @{ Name = 'the Pro-bearing suite has its Power BI Pro plan switched off'; Skus = $lkE5; Ages = $lkE5Ages; Set = $lkActive; OffSku = 'SPE_E5'; OffPlans = [string[]]@('POWER_BI_PRO', 'BI_AZURE_P2')
               Claim = ''; ClaimSku = ''; With = @('PBI_PREMIUM_PER_USER') }
            @{ Name = 'the only Pro-bearing licence is the self-service free trial'; Skus = [string[]]@('SPE_E3', 'POWER_BI_INDIVIDUAL_USER', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON'); Ages = $lkProAges; Set = $lkActive; OffSku = ''; OffPlans = [string[]]@()
               Claim = ''; ClaimSku = ''; With = @('POWER_BI_PRO') }
        )
        $lkStaysRows = @(
            @{ Name = 'the same suite, nothing claims it and its plan is on'; Skus = $lkE5; Ages = $lkE5Ages; Set = $lkActive; OffSku = ''; OffPlans = [string[]]@()
               Booked = @('PBI_PREMIUM_PER_USER'); Held = @('PBI_PREMIUM_PER_USER_ADDON') }
            @{ Name = 'the same suite with a DIFFERENT plan switched off (an observed switch-off of another plan removes nothing)'; Skus = $lkE5; Ages = $lkE5Ages; Set = $lkActive; OffSku = 'SPE_E5'; OffPlans = [string[]]@('EXCHANGEENTERPRISE')
               Booked = @('PBI_PREMIUM_PER_USER'); Held = @('PBI_PREMIUM_PER_USER_ADDON') }
            @{ Name = 'a Premium Per User licence held back on its own clock stays under the add-on'; Skus = [string[]]@('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON'); Ages = $lkRecentPpuAges; Set = $lkActive; OffSku = ''; OffPlans = [string[]]@()
               Booked = @('POWER_BI_PRO'); Held = @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON') }
            @{ Name = 'the same seat with the free trial beside it: the trial changes nothing while a real base stays'; Skus = [string[]]@('SPE_E3', 'POWER_BI_INDIVIDUAL_USER', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON'); Ages = @{ POWER_BI_INDIVIDUAL_USER = 400; PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }; Set = $lkActive; OffSku = ''; OffPlans = [string[]]@()
               Booked = @('POWER_BI_PRO'); Held = @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON') }
        )

        BeforeAll {
            # The whole catalogue on a seat, as the audit runs it. A scenario that threw would be counted and swallowed by the engine, so the count is part of the answer.
            function script:Invoke-LkCatalogue {
                param($Seat)
                Reset-ScenarioErrorTotal
                $recs = @(Invoke-Scenarios -Scenarios $script:lgScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
                if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $($Seat.Ctx.SkuList -join '+')" }
                return , $recs
            }
            # A Power BI seat whose per-licence switched-off map says what the row says. The effective set is rebuilt from that map the way
            # Build-UserContext builds it, so the seat's other cards see the plan off too (New-LgSeat builds it without any).
            function script:New-LkSeat {
                param($Row)
                $patch = @{}
                # 080 books Microsoft 365 E5 down to F3 only where the telephone service does not need it (finding 32): its Phone System plan is off here.
                if ($Row.ContainsKey('Claim') -and $Row.Claim -eq 'FRONTLINE') { $patch.UserLicenseOffTokensMap = @{ $script:lgUpn = @{ 'SPE_E5' = [string[]]@('MCOEV') } }; $patch.UserDisabledPlansMap = @{} }
                if ($Row.OffSku) {
                    $off = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
                    foreach ($plan in $Row.OffPlans) { [void]$off.Add($plan) }
                    $patch.UserLicenseOffTokensMap = @{ $script:lgUpn = @{ $Row.OffSku = $off } }
                }
                $seat = New-LpSeat -Skus $Row.Skus -Ages $Row.Ages -Set $Row.Set -TenantPatch $patch
                if ($Row.OffSku) {
                    $seat.Ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Row.Skus -SuiteIncludes $script:lgSkuData.SuiteIncludes -DisabledPlans $null -LicenseOffTokens $patch.UserLicenseOffTokensMap[$script:lgUpn]
                }
                return $seat
            }
            function script:Get-LkCard {
                param([object[]]$Recs)
                $cards = @($Recs | Where-Object { $_.Tag -eq 'PBI_PPU_SHELFWARE' })
                $cards.Count | Should -Be 1 -Because 'the catalogue writes one Premium Per User activity card on the seat'
                return $cards[0]
            }
        }

        It '178, <Name>: the add-on is held back and nothing that stays is a Pro base -- the card is the deferred one, Savings 0, no stamp, the booked leg held WITH the add-on' -ForEach $lkHeldWithRows {
            $seat = New-LkSeat $_
            # non-vacuity: the suite or trial the rule must not count really answers 'Yes' to the test the rule asks
            $held = @($seat.Ctx.SkuList)
            $answers = @($held | Where-Object { $_ -notin @('PBI_PREMIUM_PER_USER_ADDON', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO', 'SPE_E3') } | ForEach-Object { Test-SkuGrantsPowerBiPro -Sku $_ -SkuData $script:lgSkuData -SkuList $held })
            $answers.Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the seat holds the licence the rule must not count'
            foreach ($answer in $answers) { $answer | Should -BeExactly 'Yes' -Because 'the licence answers Yes, which is why today''s rule counted it' }
            if ($OffSku) {
                @(Get-LicensesWithPlanSwitchedOff -Ctx $seat.Ctx -Tenant $seat.Tenant -Token 'POWER_BI_PRO' -SkuData $script:lgSkuData) | Should -Be @($OffSku) -Because 'non-vacuity: the per-licence reader names the licence whose Power BI plan is off'
            }
            $recs = Invoke-LkCatalogue $seat
            if ($Claim) {
                $claims = @($recs | Where-Object { $_.Tag -eq $Claim -and $_.Savings -gt 0 -and @($_.Metadata['FlaggedSkus']) -contains $ClaimSku })
                $claims.Count | Should -Be 1 -Because "non-vacuity: an earlier card ($Claim) really books $ClaimSku on this seat"
            }
            $card = Get-LkCard $recs
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be 0 -Because 'nothing Pro-bearing stays, so no leg books'
            $card.Metadata['GraceDeferred'] | Should -Be $true
            $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a deferred card stamps nothing'
            @($card.Metadata['GraceHeldWithAddOnSkus']) | Should -Be $With -Because 'the booked leg is held back WITH the add-on'
            $card.Metadata['GraceDaysHeld'] | Should -Be 5
            $card.Text.Contains(' Potential annual savings: ') | Should -BeFalse
            # and nobody else books the held-back leg's euros under it
            foreach ($rec in $recs) {
                if ($rec.Tag -ne 'PBI_OVERLAP' -and $rec.Savings -gt 0) { @($rec.Metadata['FlaggedSkus']) | Should -Not -Contain $With[0] -Because "$($rec.Tag) books the held-back leg" }
            }
        }

        It '178, <Name>: a free-trial part number polluted with a zero-width character is still no Pro base -- the add-on is held back and the Pro is held WITH it' -ForEach @(@{
                Name = 'the only Pro-bearing licence is the self-service free trial, its part number carrying a zero-width space'
                Skus = [string[]]@('SPE_E3', ('POWER_BI_INDIVIDUAL_USER' + [char]0x200B), 'POWER_BI_PRO', 'PBI_PREMIUM_PER_USER_ADDON')
                Ages = @{ ('POWER_BI_INDIVIDUAL_USER' + [char]0x200B) = 400; POWER_BI_INDIVIDUAL_USER = 400; POWER_BI_PRO = 400; PBI_PREMIUM_PER_USER_ADDON = 5 }
                Set = @{ EmailTotal = 120; TeamsTotal = 80; TeamsPrivateMsg = 30; UsesDesktop = $true; TeamsUsesDesktop = $true }
                OffSku = ''; OffPlans = [string[]]@() }) {
            $seat = New-LkSeat $_
            # non-vacuity: the polluted name still answers 'Yes' (the helper strips the character itself), so only 178's own strip keeps it out of the kept set
            $held = @($seat.Ctx.SkuList)
            $polluted = @($held | Where-Object { $_ -match 'INDIVIDUAL_USER' })
            $polluted.Count | Should -Be 1
            # compared by length: PowerShell's own string comparison ignores a zero-width character, so -BeExactly would call the two names equal
            $polluted[0].Length | Should -Be ('POWER_BI_INDIVIDUAL_USER'.Length + 1) -Because 'non-vacuity: the part number really carries the zero-width character'
            [int]$polluted[0][-1] | Should -Be 0x200B
            Test-SkuGrantsPowerBiPro -Sku $polluted[0] -SkuData $script:lgSkuData -SkuList $held | Should -BeExactly 'Yes'
            $card = Get-LkCard (Invoke-LkCatalogue $seat)
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -Be 0 -Because 'the trial is no Pro base, so no leg books'
            $card.Metadata['GraceDeferred'] | Should -Be $true
            $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a deferred card stamps nothing'
            @($card.Metadata['GraceHeldWithAddOnSkus']) | Should -Be @('POWER_BI_PRO') -Because 'the Pro is held back WITH the add-on'
        }

        It '178, <Name>: a licence that really stays keeps today''s card -- the legs that remain book, the add-on is held back on its clock, nothing is held with it' -ForEach $lkStaysRows {
            $recs = Invoke-LkCatalogue (New-LkSeat $_)
            $card = Get-LkCard $recs
            $card.Savings | Should -BeOfType ([decimal])
            $card.Savings | Should -BeGreaterThan 0 -Because 'the legs that remain book'
            # 175's partial claim on the licence is subtracted while the licence itself books
            $overlap = [decimal]0
            foreach ($rec in @($recs | Where-Object { $_.Tag -eq 'PBI_OVERLAP' -and $_.Savings -gt 0 })) { $overlap += $rec.Savings }
            $expected = Get-LpSum $Booked
            if ($Booked -contains 'PBI_PREMIUM_PER_USER') { $expected = $expected - $overlap }
            $card.Savings | Should -Be $expected
            @($card.Metadata['FlaggedSkus']) | Should -Be $Booked
            @($card.Metadata['GraceDeferredSkus']) | Should -Be $Held
            $card.Metadata.ContainsKey('GraceHeldWithAddOnSkus') | Should -BeFalse
            $card.Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
        }

        It '178: an earlier claim stamped HoldBlocked, or one that books nothing, is no claim -- the suite stays under the add-on and the legs that remain book (the same seat, 178 alone)' -ForEach @(@{ Row = $lkStaysRows[0] }) {
            $seat = New-LkSeat $Row
            $claim = { param([decimal]$Savings, [bool]$Blocked) $rec = New-LgPrior -Tag 'FRONTLINE' -Savings $Savings -Skus @('SPE_E5'); if ($Blocked) { $rec.Metadata['HoldBlocked'] = $true }; $rec }
            # non-vacuity: a booked, unstamped claim on the suite holds the leg back with the add-on
            $claimed = Invoke-LpDef $script:lpDef178 $seat -Prior @(& $claim 623.40d $false)
            $claimed.Count | Should -Be 1
            $claimed[0].Savings | Should -Be 0
            @($claimed[0].Metadata['GraceHeldWithAddOnSkus']) | Should -Be @('PBI_PREMIUM_PER_USER')
            foreach ($case in @(@{ Savings = 623.40d; Blocked = $true; What = 'booked but waiting on a confirmed hold' }, @{ Savings = 0d; Blocked = $false; What = 'at Savings 0' })) {
                $cards = Invoke-LpDef $script:lpDef178 $seat -Prior @(& $claim $case.Savings $case.Blocked)
                $cards.Count | Should -Be 1 -Because $case.What
                $cards[0].Savings | Should -BeGreaterThan 0 -Because "a claim $($case.What) leaves the suite on the seat"
                @($cards[0].Metadata['FlaggedSkus']) | Should -Be @('PBI_PREMIUM_PER_USER') -Because $case.What
                $cards[0].Metadata.ContainsKey('GraceHeldWithAddOnSkus') | Should -BeFalse -Because $case.What
            }
        }
    }

    Context '178 -- the prior-claim residual is subtracted only while the Premium Per User leg itself books' {
        It '178: 175''s partial claim on the licence (<Case>)' -ForEach @(
            @{ Case = 'control, no evidence'; Ages = @{} }
            @{ Case = 'both legs mature'; Ages = @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 400 } }
            @{ Case = 'the licence recent: no subtraction from the Pro leg'; Ages = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 } }
            @{ Case = 'the Pro recent: the licence books net of the claim'; Ages = @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 } }
            @{ Case = 'both recent: the deferred card'; Ages = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 12 } }
        ) {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $claimed = 147.60d
            $remainder = [math]::Round($ppu - $claimed, 2)
            $residualNote = ' A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for this license, so only the remainder is counted here.'
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings $claimed -Skus @('PBI_PREMIUM_PER_USER'))
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $Ages) -Prior $prior
            $cards.Count | Should -Be 1
            $whole = Get-LpSum @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            switch ($Case) {
                'control, no evidence' {
                    $net = [math]::Round($whole - $claimed, 2)
                    Assert-Lp178Booked -Card $cards[0] -Text (Get-Lp178Text -Stack 'ppu+pro' -Window 27 -Spliced $residualNote -Amount $net) -Savings $net -Stamp @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -What "178 $Case"
                }
                'both legs mature' {
                    $net = [math]::Round($whole - $claimed, 2)
                    Assert-Lp178Booked -Card $cards[0] -Text (Get-Lp178Text -Stack 'ppu+pro' -Window 27 -Spliced $residualNote -Amount $net) -Savings $net -Stamp @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -What "178 $Case"
                }
                'the licence recent: no subtraction from the Pro leg' {
                    $held = Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER'; Age = 5 })
                    Assert-Lp178Booked -Card $cards[0] -Text (Get-Lp178PartText -Booked @('POWER_BI_PRO') -Window 27 -Spliced $held -Amount $script:lpProAnnual) -Savings $script:lpProAnnual -Stamp @('POWER_BI_PRO') -HeldBack @('PBI_PREMIUM_PER_USER') -What "178 $Case"
                    $cards[0].Text.Contains('only the remainder is') | Should -BeFalse -Because 'nothing is subtracted, so the card does not say it was'
                }
                'the Pro recent: the licence books net of the claim' {
                    $held = Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = 5 })
                    Assert-Lp178Booked -Card $cards[0] -Text (Get-Lp178PartText -Booked @('PBI_PREMIUM_PER_USER') -Window 27 -Spliced ($residualNote + $held) -Amount $remainder) -Savings $remainder -Stamp @('PBI_PREMIUM_PER_USER') -HeldBack @('POWER_BI_PRO') -What "178 $Case"
                    ($claimed + $cards[0].Savings) | Should -Be $ppu -Because '147.60 + 102.00 is the licence price: the two cards together count it once'
                }
                default {
                    # Both recent: nothing is booked, and the amount the card quotes is what removing both would free LESS the 147.60 the
                    # overlap assessment already books on the licence -- quoting the whole price would overlap euros another card counts.
                    $net = [math]::Round($whole - $claimed, 2)
                    $deferredResidual = ' A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for the Power BI Premium Per User license, so only the remainder is included in that amount.'
                    Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $net -LeadPart 'PBI_PREMIUM_PER_USER' -Others (Get-Lp178Others -Parts @('POWER_BI_PRO') -Window 27) -Residual $deferredResidual -What "178 $Case"
                    $cards[0].Text.Contains('only the remainder is counted here') | Should -BeFalse -Because 'the booked card''s ending says counted; this card counts nothing'
                    $cards[0].Text.Contains((Get-LgEur $whole)) | Should -BeFalse -Because 'the gross sum overlaps the euros the overlap assessment books'
                }
            }
        }

        It '178, Microsoft 365 E5 and a Premium Per User licence, the overlap assessment books 147.60 of it and the licence is recent: the deferred card quotes the remainder, not the whole price, and says the rest is counted on another card' {
            $skus = @('SPE_E5', 'PBI_PREMIUM_PER_USER')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $claimed = 147.60d
            $net = [math]::Round($ppu - $claimed, 2)
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings $claimed -Skus @('PBI_PREMIUM_PER_USER'))
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 5 }) -Prior $prior
            $cards.Count | Should -Be 1
            $expected = "No Power BI activity was recorded for this account in the last 27 days. The Power BI Premium Per User license's assignment state last changed 5 days ago, so it may not yet have been held for the whole 27-day activity log window this check reads. The change is the most recent one to the assignment, which is not necessarily when the license was first assigned. No saving is counted yet; consider reviewing it again in 22 days, and if it is still unused then, removing it would free about $(Get-LgEur $net)/yr. A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for the Power BI Premium Per User license, so only the remainder is included in that amount."
            $cards[0].Text | Should -BeExactly $expected
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 5 -Remaining 22 -Cost $net -LeadPart 'PBI_PREMIUM_PER_USER' -Residual ' A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for the Power BI Premium Per User license, so only the remainder is included in that amount.' -What '178 E5 + PPU, a partial claim, the licence recent'
            $cards[0].Text.Contains((Get-LgEur $ppu)) | Should -BeFalse -Because 'the licence''s whole price is never quoted beside a claim on it'
            # The words are the booked card's own, with the one ending a card that counts nothing needs: the same seat, licence mature, books the remainder.
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400 }) -Prior $prior
            $control.Count | Should -Be 1
            $residualNote = ' A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for this license, so only the remainder is counted here.'
            # (the suite already carries the Pro, so the alternative sentence is the one for a seat that holds it)
            $booked = (Get-LpLead 27) + ' Consider whether its Power BI Premium Per User license is still needed. This account already holds a Power BI Pro license, which covers content on shared capacity.' + $residualNote + (Get-LpMoney $net)
            Assert-Lp178Booked -Card $control[0] -Text $booked -Savings $net -Stamp @('PBI_PREMIUM_PER_USER') -What '178 E5 + PPU, a partial claim, the licence mature'
            # The same seat with no claim says nothing about another card.
            $alone = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 5 })
            $alone.Count | Should -Be 1
            Assert-Lp178Deferred -Card $alone[0] -Window 27 -Held 5 -Remaining 22 -Cost $ppu -LeadPart 'PBI_PREMIUM_PER_USER' -What '178 E5 + PPU, no claim, the licence recent'
            $alone[0].Text.Contains('overlap assessment') | Should -BeFalse
        }

        It '178: the claim on the licence beside two other recent legs -- the add-on leads with the most days left, the amount is all three less the claim, and the sentence about the claim names the licence it is on' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $claimed = 147.60d
            $all = Get-LpSum @('PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $net = [math]::Round($all - $claimed, 2)
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings $claimed -Skus @('PBI_PREMIUM_PER_USER'))
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 9; PBI_PREMIUM_PER_USER_ADDON = 3; POWER_BI_PRO = 20 }) -Prior $prior
            $cards.Count | Should -Be 1
            $others = Get-Lp178Others -Parts @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Window 27
            $residual = ' A separate Power BI overlap assessment already carries the swap to the Premium Per User add-on for the Power BI Premium Per User license, so only the remainder is included in that amount.'
            Assert-Lp178Deferred -Card $cards[0] -Window 27 -Held 3 -Remaining 24 -Cost $net -LeadPart 'PBI_PREMIUM_PER_USER_ADDON' -Others $others -Residual $residual -What '178 three legs recent, a claim on the licence'
            # the order of the closing sentences: the deferral, the others, the sentence about the claim
            $cards[0].Text.IndexOf($others.Trim()) | Should -BeLessThan $cards[0].Text.IndexOf($residual.Trim())
        }

        It '178: a claim on a licence that is not one of the held-back legs takes nothing from the amount a deferred card quotes' {
            # The licence has no price: it is no leg, the Pro is the only leg and is recent. The claim (10.00) is on a licence that is not in the amount.
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings 10d -Skus @('PBI_PREMIUM_PER_USER'))
            $cards = Use-LgNoPrice -Sku 'PBI_PREMIUM_PER_USER' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 }) -Prior $prior }
            $cards.Count | Should -Be 1
            $cards[0].Savings | Should -Be 0
            $cards[0].Text.Contains('only the remainder is') | Should -BeFalse -Because 'the licence is not in the amount, so there is nothing to take the claim from'
            $cards[0].Text.Contains("$(Get-LgEur $script:lpProAnnual)/yr") | Should -BeTrue -Because 'the Pro''s whole cost is quoted'
        }

        It '178: a claim that swallows the licence''s whole figure leaves a zero card -- the Pro recent beside it adds the held-back sentence and nothing is booked' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings $ppu -Skus @('PBI_PREMIUM_PER_USER'))
            $claimedOut = ' A separate Power BI overlap assessment already proposes a larger change for this seat, so no saving is counted here. This reading covers the workspace evidence that the other does not.'
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 }) -Prior $prior
            $cards.Count | Should -Be 1
            # The card books nothing and offers no alternative: its advice names the licence that stays booked (claimed out), and the Pro, held
            # back, gets its two sentences and the closing sentence.
            # It prints no Potential annual savings figure, so the held-back sentence does not say "in this figure" (it says "here").
            $cards[0].Text | Should -BeExactly ((Get-LpLead 27) + (Get-Lp178Consider @('PBI_PREMIUM_PER_USER')) + $claimedOut + (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = 5 }) -Where 'here'))
            $cards[0].Text.Contains('The Power BI Pro license is not counted here; consider reviewing it again in 22 days.') | Should -BeTrue -Because 'the held-back leg is not counted, and the sentence says where without pointing at a figure'
            $cards[0].Text.Contains('in this figure') | Should -BeFalse
            Assert-LpNoFigureWithoutOne -Text $cards[0].Text -What '178 claimed out, the Pro held back'
            foreach ($gone in @('keeping', 'smaller step', 'removing only')) {
                $cards[0].Text.Contains($gone) | Should -BeFalse -Because "no alternative beside a held-back leg ($gone)"
            }
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be 0
            $cards[0].Confidence | Should -BeExactly 'Review'
            $cards[0].Tier | Should -Be 2
            $cards[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card that books nothing stamps nothing'
            ((@($cards[0].Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly 'GraceDeferredSkus'
            @($cards[0].Metadata['GraceDeferredSkus']) | Should -Be @('POWER_BI_PRO')
            Assert-LpBullets -Text $cards[0].Text -What '178 claimed out, the Pro held back'
        }
    }

    Context '178 -- a card that books nothing prints no figure and points at none' {
        It '178: the claimed-out card with a held-back add-on and an unpriced Pro says "here" in the held-back sentence and in the gap sentence, never "figure"' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'PBI_PREMIUM_PER_USER_ADDON', 'POWER_BI_PRO')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings $ppu -Skus @('PBI_PREMIUM_PER_USER'))
            $claimedOut = ' A separate Power BI overlap assessment already proposes a larger change for this seat, so no saving is counted here. This reading covers the workspace evidence that the other does not.'
            $gapHere = ' Power BI Pro is not in the current price list, so that cost is not counted here.'
            $ages = @{ PBI_PREMIUM_PER_USER = 400; PBI_PREMIUM_PER_USER_ADDON = 5; POWER_BI_PRO = 400 }
            # Control: the add-on mature books what the claim leaves (the add-on), and that card has a figure, so it keeps both "the figure" words.
            $booked = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{}) -Prior $prior }
            $booked.Count | Should -Be 1
            $booked[0].Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the same seat with nothing held back books the add-on beside the claim'
            $booked[0].Text.Contains(' Power BI Pro is not in the current price list, so that cost is not included in the figure.') | Should -BeTrue
            # The add-on recent: the leg that remains is claimed in full, so the card books nothing and prints no figure.
            $cards = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages) -Prior $prior }
            $cards.Count | Should -Be 1
            $cards[0].Savings | Should -BeOfType ([decimal])
            $cards[0].Savings | Should -Be 0
            $cards[0].Text | Should -BeExactly ((Get-LpLead 27) + (Get-Lp178Consider @('PBI_PREMIUM_PER_USER')) + $gapHere + $claimedOut + (Get-Lp178HeldBackNotes -Legs @(@{ Part = 'PBI_PREMIUM_PER_USER_ADDON'; Age = 5 }) -Where 'here'))
            $cards[0].Text.Contains('so that cost is not counted here.') | Should -BeTrue
            $cards[0].Text.Contains('The Premium Per User add-on is not counted here; consider reviewing it again in 22 days.') | Should -BeTrue
            $cards[0].Text.Contains('figure') | Should -BeFalse -Because 'a card that prints no figure points at none'
            $cards[0].Text.Contains(' Potential annual savings: ') | Should -BeFalse
            Assert-LpNoFigureWithoutOne -Text $cards[0].Text -What '178 claimed out, the add-on held back, the Pro unpriced'
            ((@($cards[0].Metadata.Keys) | Sort-Object) -join ',') | Should -BeExactly 'GraceDeferredSkus'
            @($cards[0].Metadata['GraceDeferredSkus']) | Should -Be @('PBI_PREMIUM_PER_USER_ADDON')
            Assert-LpBullets -Text $cards[0].Text -What '178 claimed out, the add-on held back, the Pro unpriced'
        }
    }

    Context '178 -- the window is the one the collector read' {
        It '178 at <Setting>, a licence <Age> days old: <Expect> (the window is <Window> days)' -ForEach $lpWindowRows {
            $seatArgs = @{ Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Window = $Window; OmitWindowKey = $OmitKey }
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat @seatArgs -Ages @{})
            $control.Count | Should -Be 1
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack 'ppu' -Window $Window) -Savings $script:lpAnnual['PBI_PREMIUM_PER_USER'] -Stamp @('PBI_PREMIUM_PER_USER') -What "178 control at $Setting"
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat @seatArgs -Ages @{ PBI_PREMIUM_PER_USER = $Age })
            $cards.Count | Should -Be 1
            if ($Expect -eq 'deferred') {
                Assert-Lp178Deferred -Card $cards[0] -Window $Window -Held ([int][math]::Floor([double]$Age)) -Remaining ([int][math]::Ceiling([double]($Window - $Age))) -Cost $script:lpAnnual['PBI_PREMIUM_PER_USER'] -LeadPart 'PBI_PREMIUM_PER_USER' -What "178 at $Setting"
            } else {
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 at $Setting"
            }
        }

        It '178 at <Setting>, the Pro <Age> days old beside a mature licence: held back <HeldBack> (the window is <Window> days), and the sentence prints the window actually read' -ForEach @(
            @{ Setting = 'a 14-day window'; Window = 14; OmitKey = $false; Age = 20; HeldBack = $false }
            @{ Setting = 'a 14-day window'; Window = 14; OmitKey = $false; Age = 10; HeldBack = $true }
            @{ Setting = 'a 27-day window'; Window = 27; OmitKey = $false; Age = 20; HeldBack = $true }
            @{ Setting = 'no window key on the tenant (the default of 27)'; Window = 27; OmitKey = $true; Age = 20; HeldBack = $true }
            @{ Setting = 'a 40-day window'; Window = 40; OmitKey = $false; Age = 35; HeldBack = $true }
            @{ Setting = 'a 40-day window'; Window = 40; OmitKey = $false; Age = 41; HeldBack = $false }
        ) {
            $seatArgs = @{ Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO'); Window = $Window; OmitWindowKey = $OmitKey }
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat @seatArgs -Ages @{})
            $control.Count | Should -Be 1
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat @seatArgs -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = $Age })
            $cards.Count | Should -Be 1
            if ($HeldBack) {
                $held = Get-Lp178HeldBackNotes -Legs @(@{ Part = 'POWER_BI_PRO'; Age = $Age }) -Window $Window
                Assert-Lp178Booked -Card $cards[0] -Text (Get-Lp178PartText -Booked @('PBI_PREMIUM_PER_USER') -Window $Window -Spliced $held -Amount $ppu) -Savings $ppu -Stamp @('PBI_PREMIUM_PER_USER') -HeldBack @('POWER_BI_PRO') -What "178 at $Setting, the Pro $Age days old"
            } else {
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 at $Setting"
            }
        }

        It '178 at a <Window>-day window, both legs recent (the licence <PpuAge> days old, the Pro <ProAge>): the leg with more days left leads, and the card prints the window in its deferral and in the sentence naming the other leg' -ForEach @(
            @{ Window = 14; PpuAge = 10; ProAge = 3; Lead = 'POWER_BI_PRO'; Other = 'PBI_PREMIUM_PER_USER' }
            @{ Window = 14; PpuAge = 3; ProAge = 10; Lead = 'PBI_PREMIUM_PER_USER'; Other = 'POWER_BI_PRO' }
            @{ Window = 40; PpuAge = 35; ProAge = 20; Lead = 'POWER_BI_PRO'; Other = 'PBI_PREMIUM_PER_USER' }
            @{ Window = 40; PpuAge = 20; ProAge = 35; Lead = 'PBI_PREMIUM_PER_USER'; Other = 'POWER_BI_PRO' }
        ) {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Window $Window -Ages @{ PBI_PREMIUM_PER_USER = $PpuAge; POWER_BI_PRO = $ProAge })
            $cards.Count | Should -Be 1
            $leadAge = $PpuAge
            if ($Lead -eq 'POWER_BI_PRO') { $leadAge = $ProAge }
            Assert-Lp178Deferred -Card $cards[0] -Window $Window -Held $leadAge -Remaining ($Window - $leadAge) -Cost (Get-LpSum @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')) -LeadPart $Lead -Others (Get-Lp178Others -Parts @($Other) -Window $Window) -What "178 both recent at $Window days"
            $cards[0].Text.Contains("also changed state within the last $Window days") | Should -BeTrue -Because 'the sentence naming the other leg prints the window actually read'
        }
    }

    Context '178 -- what the rule leaves exactly as it was' {
        It '178, <Name>: the recent legs have the Savings-0 truncated card of the same seat with no evidence -- grace does not touch the completeness gate' -ForEach @(
            @{ Name = 'the licence alone'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Ages = @{ PBI_PREMIUM_PER_USER = 5 }; Included = ''; Total = @('PBI_PREMIUM_PER_USER') }
            @{ Name = 'the licence beside a Pro'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO'); Ages = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 5 }; Included = ' The annual cost includes its Power BI Pro license.'; Total = @('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') }
        ) {
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $Skus -Complete $false -Ages @{})
            $control.Count | Should -Be 1
            $truncated = "No Power BI activity was recorded for this account in the 12 days read before the collection was cut short. The activity log for this run was truncated, so absence of use cannot be confirmed. Consider verifying in the Power BI admin usage metrics before acting.$Included Annual cost: $(Get-LgEur (Get-LpSum $Total))."
            $control[0].Text | Should -BeExactly $truncated -Because 'non-vacuity: the control is the truncated card'
            $control[0].Savings | Should -BeOfType ([decimal])
            $control[0].Savings | Should -Be 0
            foreach ($withAges in @($Ages, @{})) {
                $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $Skus -Complete $false -Ages $withAges)
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 truncated, $Name"
                @($cards[0].Metadata.Keys).Count | Should -Be 0 -Because 'a truncated card carries no stamp and no grace key'
            }
            $absent = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $Skus -OmitCompleteKey -Ages $Ages)
            $absent.Count | Should -Be 1
            $absent[0].Savings | Should -BeOfType ([decimal])
            $absent[0].Savings | Should -Be 0 -Because 'an absent completeness key reads as unmeasured'
            $absent[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
        }

        It '178: a Pro with no price is no leg -- the recent licence defers alone and the card names the gap; the Pro recent beside a mature licence changes nothing' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $gap = ' Power BI Pro is not in the current price list, so that cost is not included in the figure.'
            $control = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{}) }
            $control.Count | Should -Be 1
            Assert-Lp178Booked -Card $control[0] -Text (Get-Lp178Text -Stack 'ppu+pro' -Window 27 -Spliced $gap -Amount $ppu) -Savings $ppu -Stamp @('PBI_PREMIUM_PER_USER') -What '178 control, Pro unpriced'
            $recent = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 }) }
            $recent.Count | Should -Be 1
            # The deferred card quotes an amount, not a figure, so its gap sentence points at "that amount".
            Assert-Lp178Deferred -Card $recent[0] -Window 27 -Held 5 -Remaining 22 -Cost $ppu -LeadPart 'PBI_PREMIUM_PER_USER' -Gap ' Power BI Pro is not in the current price list, so that cost is not included in that amount.' -What '178 licence recent, Pro unpriced'
            $unpricedRecent = Use-LgNoPrice -Sku 'POWER_BI_PRO' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 }) }
            $unpricedRecent.Count | Should -Be 1
            Assert-LgSameCard -Actual $unpricedRecent[0] -Expected $control[0] -What '178 licence mature, Pro unpriced and recent'
        }

        It '178: a licence with no price books no figure at any age -- the recent licence has the card of the same seat with no evidence' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $control = Use-LgNoPrice -Sku 'PBI_PREMIUM_PER_USER' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{}) }
            $control.Count | Should -Be 1
            $control[0].Text.Contains('is not in the current price list, so no saving is quoted.') | Should -BeTrue -Because 'non-vacuity: the control is the unpriced card'
            $control[0].Savings | Should -BeOfType ([decimal])
            $control[0].Savings | Should -Be 0
            foreach ($age in @(5, 400)) {
                $cards = Use-LgNoPrice -Sku 'PBI_PREMIUM_PER_USER' -Run { Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = $age }) }
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 unpriced at $age days"
                $cards[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
            }
        }

        It '178: a claim that swallows the whole figure leaves the zero card of the same seat with no evidence, however new the licence is' {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            $prior = @(New-LgPrior -Tag 'PBI_OVERLAP' -Savings $ppu -Skus @('PBI_PREMIUM_PER_USER'))
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{}) -Prior $prior
            $control.Count | Should -Be 1
            $control[0].Text.Contains('already proposes a larger change for this seat, so no saving is counted here.') | Should -BeTrue -Because 'non-vacuity: the control is the claimed-out card'
            $control[0].Savings | Should -BeOfType ([decimal])
            $control[0].Savings | Should -Be 0
            foreach ($age in @(5, 400)) {
                $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = $age }) -Prior $prior
                $cards.Count | Should -Be 1
                Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178 claimed out at $age days"
                @($cards[0].Metadata.Keys).Count | Should -Be 0 -Because 'a claimed-out card carries no stamp and no grace key'
            }
        }

        It '178, <Name>: the verdict is not absence-based and is untouched -- the recent licence has the card of the same seat with no evidence' -ForEach @(
            @{ Name = 'work in a shared workspace that is not Premium Per User (PBI_PPU_TO_PRO)'; Workspace = 'ws-pro'; Tag = 'PBI_PPU_TO_PRO'; Books = $true
               Map = @{ 'ws-pro' = @{ Name = 'Contoso Shared'; CapacityId = 'cap-2'; Sku = 'Pro'; CapacityState = 'Active'; AllowsFreeViewers = $false; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } } }
            @{ Name = 'work in a workspace the inventory does not know (PBI_PPU_UNRESOLVED)'; Workspace = 'ws-unknown'; Tag = 'PBI_PPU_UNRESOLVED'; Books = $false; Map = @{} }
            @{ Name = 'work in a Premium Per User workspace (justified, no card)'; Workspace = 'ws-ppu'; Tag = ''; Books = $false
               Map = @{ 'ws-ppu' = @{ Name = 'Contoso PPU'; CapacityId = 'cap-3'; Sku = 'PPU'; CapacityState = 'Active'; AllowsFreeViewers = $false; IsPpu = $true; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } } }
        ) {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $rows = @(1..3 | ForEach-Object { [PSCustomObject]@{ UserId = $script:lgUpn; Activity = 'ViewReport'; CreationTime = '2026-10-20T10:00:00Z'; WorkspaceId = $Workspace } })
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Rows $rows -WorkspaceMap $Map -Ages @{})
            if ($Tag -eq '') {
                $control.Count | Should -Be 0 -Because 'a Premium Per User workspace justifies the seat, silently, as before'
            } else {
                $control.Count | Should -Be 1
                $control[0].Tag | Should -BeExactly $Tag -Because 'non-vacuity: the seat reaches the verdict this row names'
                if ($Books) {
                    $control[0].Savings | Should -BeOfType ([decimal])
                    $control[0].Savings | Should -BeGreaterThan 0 -Because 'non-vacuity: the verdict books the swap today'
                }
            }
            foreach ($age in @(5, 400)) {
                $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Rows $rows -WorkspaceMap $Map -Ages @{ PBI_PREMIUM_PER_USER = $age })
                $cards.Count | Should -Be $control.Count -Because "$Name at $age days"
                if ($control.Count -eq 1) {
                    Assert-LgSameCard -Actual $cards[0] -Expected $control[0] -What "178, $Name at $age days"
                    $cards[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse -Because 'this verdict is never deferred'
                }
            }
        }

        It '178: after <Name> no card is written, however new the licence is' -ForEach $lpStandDownRows {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $prior = @(New-LgPrior -Tag $PriorTag -Savings $PriorSavings)
            $alone = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages @{ PBI_PREMIUM_PER_USER = 5 })
            $alone.Count | Should -Be 1 -Because 'non-vacuity: the same recent seat writes its card when nothing stands in the way'
            foreach ($ages in @(@{}, @{ PBI_PREMIUM_PER_USER = 5 }, @{ PBI_PREMIUM_PER_USER = 400 })) {
                $cards = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages) -Prior $prior
                $cards.Count | Should -Be 0 -Because "$Name stands the card down before any arm runs"
            }
        }

        It '178, a whole-licence claim by <Tag> on the licence: no card is written at any age, and the same card at Savings 0 is no claim' -ForEach @(
            @{ Tag = 'INACTIVE_ADDON' }
            @{ Tag = 'NON_HUMAN_ADDON' }
            @{ Tag = 'NON_HUMAN_PREMIUM' }
            @{ Tag = 'DUPLICATE' }
            @{ Tag = 'DUPLICATE_REVIEW' }
        ) {
            $skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER')
            $claim = @(New-LgPrior -Tag $Tag -Savings 200d -Skus @('PBI_PREMIUM_PER_USER'))
            # 178 reads these tags SAVINGS-AWARE (a card that books nothing has claimed nothing): a stamped card at 0 stands nothing down.
            # 095 writes such a card (its deferred card, its hedge cards), but never for this licence beside the Power BI log -- see the
            # chain Describe below for the hand-over that makes that safe.
            $zero = @(New-LgPrior -Tag $Tag -Savings 0d -Skus @('PBI_PREMIUM_PER_USER'))
            $elsewhere = @(New-LgPrior -Tag $Tag -Savings 200d -Skus @('SPE_E3'))
            foreach ($ages in @(@{}, @{ PBI_PREMIUM_PER_USER = 5 }, @{ PBI_PREMIUM_PER_USER = 400 })) {
                (Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages) -Prior $claim).Count | Should -Be 0 -Because "a claim by $Tag on the licence comes first"
                (Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages) -Prior $elsewhere).Count | Should -Be 1 -Because 'a claim on another licence is no claim on this one'
                (Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $skus -Ages $ages) -Prior $zero).Count | Should -Be 1 -Because 'a card at Savings 0 is no claim in 178''s savings-aware read'
            }
        }

        It '178: a Pro a prior card claimed, or a Pro-bearing suite beside it, is no leg -- its clock holds nothing and releases nothing' {
            $ppu = $script:lpAnnual['PBI_PREMIUM_PER_USER']
            # a Pro that 095 or 070 claimed (a stamp at Savings above 0)
            $claim = @(New-LgPrior -Tag 'INACTIVE_ADDON' -Savings 100d -Skus @('POWER_BI_PRO'))
            $claimedSkus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $control = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $claimedSkus -Ages @{}) -Prior $claim
            $control.Count | Should -Be 1
            $control[0].Savings | Should -BeOfType ([decimal])
            $control[0].Savings | Should -Be $ppu -Because 'non-vacuity: the claimed Pro is outside the figure'
            @($control[0].Metadata['FlaggedSkus']) | Should -Be @('PBI_PREMIUM_PER_USER')
            $recentPro = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $claimedSkus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 }) -Prior $claim
            $recentPro.Count | Should -Be 1
            Assert-LgSameCard -Actual $recentPro[0] -Expected $control[0] -What '178, a claimed Pro that is recent'
            $recentPro[0].Metadata.ContainsKey('GraceDeferredSkus') | Should -BeFalse
            # a Pro-bearing suite beside it (240 owns the Pro there)
            $suiteSkus = @('SPE_E5', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO')
            $suiteControl = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $suiteSkus -Ages @{})
            $suiteControl.Count | Should -Be 1
            @($suiteControl[0].Metadata['FlaggedSkus']) | Should -Be @('PBI_PREMIUM_PER_USER') -Because 'non-vacuity: the Pro is outside the figure beside a Pro-bearing suite'
            $suiteRecent = Invoke-LpDef $script:lpDef178 (New-LpSeat -Skus $suiteSkus -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 })
            $suiteRecent.Count | Should -Be 1
            Assert-LgSameCard -Actual $suiteRecent[0] -Expected $suiteControl[0] -What '178, a Pro-bearing suite and a recent Pro'
            $suiteRecent[0].Metadata.ContainsKey('GraceDeferredSkus') | Should -BeFalse
        }
    }

    Context 'the hand-over between 095 and 176 / 178, and between 175 and 178' {
        It '176 and 178 declare the Power BI activity token as their dependency -- the premise of the hand-over below' {
            @($script:lpDef176.DependsOn) | Should -Contain 'PbiActivityData'
            @($script:lpDef178.DependsOn) | Should -Contain 'PbiActivityData'
        }

        It '<Part>: with the Power BI log read, 095 writes no card for it however new it is and the Power BI scenario answers alone; without the log 095 answers and 176 / 178 are skipped' -ForEach @(
            @{ Part = 'POWER_BI_PRO'; Tag = 'PBI_SHELFWARE' }
            @{ Part = 'PBI_PREMIUM_PER_USER'; Tag = 'PBI_PPU_SHELFWARE' }
            @{ Part = 'POWER_BI_PREMIUM_PER_USER'; Tag = 'PBI_PPU_SHELFWARE' }
        ) {
            $skus = @('SPE_E3', $Part)
            $tags = @('INACTIVE_ADDON', 'PBI_SHELFWARE', 'PBI_PPU_SHELFWARE')
            foreach ($age in @(5, 400)) {
                $with = Invoke-LpChain -Tags $tags -Seat (New-LpSeat -Skus $skus -Ages @{ $Part = $age })
                @($with | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' }).Count | Should -Be 0 -Because "095 skips $Part whenever the Power BI activity token is present, so it never writes the card 176 and 178 read as a claim"
                $own = @($with | Where-Object { $_.Tag -eq $Tag })
                $own.Count | Should -Be 1 -Because "the Power BI scenario answers at $age days"
                $own[0].Savings | Should -BeOfType ([decimal])
                if ($age -eq 5) {
                    $own[0].Savings | Should -Be 0
                    $own[0].Metadata['GraceDeferred'] | Should -Be $true
                } else {
                    $own[0].Savings | Should -BeGreaterThan 0
                    $own[0].Metadata.ContainsKey('GraceDeferred') | Should -BeFalse
                }
                $without = Invoke-LpChain -Tags $tags -Seat (New-LpSeat -Skus $skus -Ages @{ $Part = $age } -OmitToken)
                @($without | Where-Object { $_.Tag -in @('PBI_SHELFWARE', 'PBI_PPU_SHELFWARE') }).Count | Should -Be 0 -Because 'without the token the engine skips 176 and 178'
                $addon = @($without | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
                $addon.Count | Should -Be 1 -Because "without the token 095 answers for $Part at $age days"
                @($addon[0].Metadata['FlaggedSkus']) | Should -Be @($Part)
                if ($age -eq 5) {
                    $addon[0].Savings | Should -BeOfType ([decimal])
                    $addon[0].Savings | Should -Be 0 -Because 'the recent licence is deferred by 095 when it answers'
                    $addon[0].Metadata['GraceDeferred'] | Should -Be $true
                }
            }
        }

        It '175 then 178 on a Premium Per User licence beside a Pro with no events (<Case>): 175 Path 3 stands down on every clock, and the Power BI euros are booked once or deferred, never twice' -ForEach @(
            @{ Case = 'no evidence (the control)'; Ages = @{}; Booked = [string[]]@('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') }
            @{ Case = 'both mature'; Ages = @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 400 }; Booked = [string[]]@('PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') }
            @{ Case = 'the licence recent'; Ages = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 }; Booked = [string[]]@('POWER_BI_PRO') }
            @{ Case = 'the Pro recent'; Ages = @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 5 }; Booked = [string[]]@('PBI_PREMIUM_PER_USER') }
            @{ Case = 'both recent'; Ages = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 12 }; Booked = [string[]]@() }
        ) {
            $recs = Invoke-LpChain -Tags @('PBI_REVIEW', 'PBI_PPU_SHELFWARE') -Seat (New-LpSeat -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Ages $Ages)
            @($recs | Where-Object { $_.Tag -eq 'PBI_OVERLAP' }).Count | Should -Be 0 -Because '175 Path 3 stands down on a complete log with no events, whatever the licences'' dates'
            $card = @($recs | Where-Object { $_.Tag -eq 'PBI_PPU_SHELFWARE' })
            $card.Count | Should -Be 1
            [decimal]$sum = 0
            foreach ($rec in $recs) {
                $rec.Savings | Should -BeOfType ([decimal]) -Because "$($rec.Tag) : a figure is a [decimal]"
                $sum += $rec.Savings
            }
            $sum | Should -Be (Get-LpSum $Booked) -Because 'the stack''s Power BI euros are counted once for the legs that book, and not at all for the legs held back'
            $card[0].Savings | Should -Be (Get-LpSum $Booked)
        }
    }
}

# =====================================================================================================================
# No sibling rebooks a deferred licence -- the WHOLE catalogue, in the audit's own order (Lane D, step D3 part 3)
#
# The chain Its above run the one or two scenarios that read a deferred card's stamp. This Describe runs EVERY scenario, the way the
# audit and tools/SeatSweep.Worker.ps1 do (Import-Scenarios of the real folder, then Invoke-Scenarios over all of it, in priority order,
# each seeing the cards before it), on a seat where one licence is held back, and asks the money question of the whole seat: the held-back
# licence's euros leave the seat's total and nothing replaces them. Two views of that, both against the SAME seat read as it was before the
# evidence existed (the control, where the licence books):
#   * the seat's total over every card is the control's total less the held-back licence's figure (not a cent more, not a cent less);
#   * no card that books money names the held-back licence in its stamp, and no tag books money on the deferred seat that did not on the
#     control (a sibling that rebooked the licence under a tag of its own would be a NEW tag, or would raise the total).
# The seats are quiet (120 emails) and the base suite brings its own cards (Teams unbundling books on a Teams-quiet Microsoft 365 E3), which
# are the same on both runs; that is why the Its compare against the control instead of against zero.
#
# Which later scenario can book the removal of each licence, read from scenarios/ (a grep of the SKU's name and of the stamp readers):
#   Teams Premium .......... 100 (AI_ADDON_OVERLAP: Copilot beside Teams Premium; reads 095's stamp through Test-SkuClaimedByPrior)
#   Audio Conferencing ..... 180 and 250 (the E5 spellings that BUNDLE it, never a standalone holder), 185 (BUNDLE, its own stack), 190
#                            (it is in the E5 add-on list that blocks a downgrade, not a removal it books)
#   Visio Plan 2 / Project . 215 (the Windows pick, not Visio), 125 (guests only); 026 and 050 run before 095
#   Visio Plan 1 ........... 220 (VISIO_SEEDED: a Plan 1 beside a suite that seeds the Visio web app; reads 095's stamp)
#   Power BI Pro ........... 175 (stands down on the Power BI token), 177 (a compliance gap, not a removal), 190, 240 (a Pro beside an
#                            E5-family suite; 176 exits on the same stacks), 160 (rooms and equipment)
#   Premium Per User ....... 175 (stands down on the token), 177, 160 (rooms); 178 prices the licence itself
# Of those, 100 and 220 are the two that read 095's stamp and can book a seat this file builds (rows 2 and 6 below), which is what the
# last It proves by taking the stamp off by hand; every other row's sibling list is empty on its seat.
# =====================================================================================================================

# One row per held-back licence. Held is the licence; Ages its evidence (and the clocks of the legs that book); Figure the euros the
# licence books on the control seat (the same typed figures as the arms above), or HeldParts the part numbers whose list prices make it
# (the Power BI seats, priced from the live list in the run phase); Card the tag of the card that carries the licence; Partly marks the
# seat where one leg of the card is held back and another books.
$lcRows = @(
    @{ Name = 'Teams Premium, 095 organiser arm'; Skus = @('SPE_E3', 'M365_TEAMS_PREMIUM'); Pstn = $false; Power = $false; Held = 'M365_TEAMS_PREMIUM'; Ages = @{ M365_TEAMS_PREMIUM = 5 }; Figure = 104.40d; HeldParts = [string[]]@(); Card = 'INACTIVE_ADDON'; Partly = $false }
    @{ Name = 'Teams Premium beside Copilot Business (100 reads the stamp)'; Skus = @('SPB', 'MICROSOFT_365_COPILOT_FOR_BUSINESS', 'M365_TEAMS_PREMIUM'); Pstn = $false; Power = $false; Held = 'M365_TEAMS_PREMIUM'; Ages = @{ M365_TEAMS_PREMIUM = 5 }; Figure = 104.40d; HeldParts = [string[]]@(); Card = 'INACTIVE_ADDON'; Partly = $false }
    @{ Name = 'Audio Conferencing, authoritative call log'; Skus = @('SPE_E3', 'MCOMEETADV'); Pstn = $true; Power = $false; Held = 'MCOMEETADV'; Ages = @{ MCOMEETADV = 5 }; Figure = 27.72d; HeldParts = [string[]]@(); Card = 'INACTIVE_ADDON'; Partly = $false }
    @{ Name = 'Visio Plan 2, activation arm'; Skus = @('EXCHANGESTANDARD', 'VISIOCLIENT'); Pstn = $false; Power = $false; Held = 'VISIOCLIENT'; Ages = @{ VISIOCLIENT = 5 }; Figure = 104.40d; HeldParts = [string[]]@(); Card = 'INACTIVE_ADDON'; Partly = $false }
    @{ Name = 'Project Plan 3, activation arm'; Skus = @('EXCHANGESTANDARD', 'PROJECTPROFESSIONAL'); Pstn = $false; Power = $false; Held = 'PROJECTPROFESSIONAL'; Ages = @{ PROJECTPROFESSIONAL = 5 }; Figure = 241.92d; HeldParts = [string[]]@(); Card = 'INACTIVE_ADDON'; Partly = $false }
    @{ Name = 'Visio Plan 1 beside a suite that seeds Visio, generic arm (220 reads the stamp)'; Skus = @('SPE_E3', 'VISIOONLINE_PLAN1'); Pstn = $false; Power = $false; Held = 'VISIOONLINE_PLAN1'; Ages = @{ VISIOONLINE_PLAN1 = 5 }; Figure = 51.60d; HeldParts = [string[]]@(); Card = 'INACTIVE_ADDON'; Partly = $false }
    @{ Name = 'Power BI Pro, 176 (Power BI log read and complete)'; Skus = @('SPE_E3', 'POWER_BI_PRO'); Pstn = $false; Power = $true; Held = 'POWER_BI_PRO'; Ages = @{ POWER_BI_PRO = 5 }; Figure = 0d; HeldParts = [string[]]@('POWER_BI_PRO'); Card = 'PBI_SHELFWARE'; Partly = $false }
    @{ Name = 'Premium Per User alone, 178 fully deferred'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER'); Pstn = $false; Power = $true; Held = 'PBI_PREMIUM_PER_USER'; Ages = @{ PBI_PREMIUM_PER_USER = 5 }; Figure = 0d; HeldParts = [string[]]@('PBI_PREMIUM_PER_USER'); Card = 'PBI_PPU_SHELFWARE'; Partly = $false }
    @{ Name = 'Premium Per User held, Pro booked, 178 partly deferred'; Skus = @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO'); Pstn = $false; Power = $true; Held = 'PBI_PREMIUM_PER_USER'; Ages = @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 }; Figure = 0d; HeldParts = [string[]]@('PBI_PREMIUM_PER_USER'); Card = 'PBI_PPU_SHELFWARE'; Partly = $true }
)
# The two seats where a later scenario reads 095's stamp, and what it would book without it.
$lcStampRows = @(
    @{ Name = 'Teams Premium beside Copilot Business: 100'; Row = $lcRows[1]; Sibling = 'AI_ADDON_OVERLAP'; Figure = 104.40d }
    @{ Name = 'Visio Plan 1 beside Microsoft 365 E3: 220'; Row = $lcRows[5]; Sibling = 'VISIO_SEEDED'; Figure = 51.60d }
)

Describe 'No sibling rebooks a deferred licence -- every scenario of the catalogue, in the audit''s own order, on seats where the licence is held back' {
    BeforeAll {
        # The seats of this Describe, built from this file's New-LgSeat. A Power BI seat is the grid's pbiNoEvents shape: the token, a
        # complete log over the default 27-day window in which the account did nothing (no profile row), one workspace on an F64 capacity.
        function script:New-LcSeat {
            param($Row, [switch]$Control)
            $seatArgs = @{ Skus = $Row.Skus; Set = $script:lgQuietSet; Pstn = $Row.Pstn }
            if (-not $Control) { $seatArgs.Ages = $Row.Ages }
            if ($Row.Power) {
                $workspaces = @{ 'ws-f64' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = 'F64'; CapacityState = 'Active'; AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
                $seatArgs.TenantPatch = @{
                    PbiActivityLoaded = $true; PbiActivityComplete = $true; PbiActivityWindowDays = 27; PbiActivityDaysRead = 28
                    PbiActivityProfile = @{}; PbiWorkspaceMap = $workspaces; PbiDatasetMap = @{}; PbiWorkspaceMapComplete = $true; HasQualifyingPbiCapacity = $true
                }
            }
            $seat = New-LgSeat @seatArgs
            if ($Row.Power) { $seat.Tenant.AvailableData = [string[]]@(@($seat.Tenant.AvailableData) + 'PbiActivityData') }
            return $seat
        }
        # The WHOLE catalogue on a seat: the real scenario list and the engine's own entry point (the one the audit and the seat sweep call).
        # A scenario that threw would be counted and swallowed by the engine, so the count is part of the answer.
        function script:Invoke-LcCatalogue {
            param($Seat)
            Reset-ScenarioErrorTotal
            $recs = @(Invoke-Scenarios -Scenarios $script:lgScenarios -Context $Seat.Ctx -TenantContext $Seat.Tenant)
            if ((Get-ScenarioErrorTotal) -gt 0) { throw "a scenario threw on $($Seat.Ctx.SkuList -join '+')" }
            return , $recs
        }
        function script:Get-LcTotal {
            param([object[]]$Recs)
            [decimal]$total = 0
            foreach ($rec in $Recs) {
                $rec.Savings | Should -BeOfType ([decimal]) -Because "$($rec.Tag) : a figure is a [decimal]"
                $total += $rec.Savings
            }
            return $total
        }
        function script:Get-LcMoneyTags {
            param([object[]]$Recs)
            return , @($Recs | Where-Object { $_.Savings -gt 0 } | ForEach-Object { $_.Tag } | Sort-Object -Unique)
        }
        # What the held-back licence books on the control seat, in euros.
        function script:Get-LcHeldFigure {
            param($Row)
            if ($Row.HeldParts.Count -eq 0) { return [decimal]$Row.Figure }
            [decimal]$sum = 0
            foreach ($part in $Row.HeldParts) { $sum += [math]::Round([decimal](Get-SkuMonthlyPrice $part) * 12, 2) }
            return $sum
        }
    }

    It 'the catalogue the Its run is the real one: one definition for every scenario file in the folder, and every sibling named above in it' {
        $files = @(Get-ChildItem -LiteralPath (Join-Path $script:lgRoot 'scenarios') -Filter '*.ps1')
        $files.Count | Should -BeGreaterThan 60 -Because 'non-vacuity: the folder holds the whole catalogue'
        $script:lgScenarios.Count | Should -Be $files.Count -Because 'a hand-picked list is the thing this Describe exists to avoid'
        $tags = @($script:lgScenarios | ForEach-Object { $_.Tag })
        foreach ($tag in @('INACTIVE_ADDON', 'COPILOT', 'PBI_SHELFWARE', 'PBI_PPU_SHELFWARE', 'VISIO_SEEDED', 'PBI_REVIEW', 'PBI_PRO_WASTE', 'AUDIO_CONF_SHELFWARE', 'E5_VOICE', 'BUNDLE', 'ARBITRAGE', 'WINDOWS_WASTE', 'ROOM_EQUIPMENT', 'GUEST_REVIEW')) {
            $tags | Should -Contain $tag -Because "scenario $tag is part of the catalogue"
        }
    }

    It '<Name>: on the control seat the licence books, and holding it back removes exactly its euros from the seat''s total -- nothing else moves, and no scenario books anything in its place' -ForEach $lcRows {
        $control = Invoke-LcCatalogue (New-LcSeat $_ -Control)
        $deferred = Invoke-LcCatalogue (New-LcSeat $_)
        $figure = Get-LcHeldFigure $_
        $figure | Should -BeGreaterThan 0 -Because 'non-vacuity: the licence has a figure to lose'

        # non-vacuity: the control seat books the licence under the card's own tag
        $controlCards = @($control | Where-Object { $_.Tag -eq $Card })
        $controlCards.Count | Should -Be 1 -Because "the control seat has one $Card card"
        $controlCards[0].Savings | Should -BeOfType ([decimal])
        $controlCards[0].Savings | Should -BeGreaterOrEqual $figure -Because 'the control card books the licence'
        @($controlCards[0].Metadata['FlaggedSkus']) | Should -Contain $Held -Because 'the control card stamps the licence it books'

        # the deferred seat: the card is there and holds the licence back (or, for the stack, books only the legs that remain)
        $deferredCards = @($deferred | Where-Object { $_.Tag -eq $Card })
        $deferredCards.Count | Should -Be 1 -Because "the deferred seat still has its $Card card"
        $deferredCards[0].Savings | Should -BeOfType ([decimal])
        if ($Partly) {
            $deferredCards[0].Savings | Should -BeGreaterThan 0 -Because 'the Pro leg still books'
            @($deferredCards[0].Metadata['GraceDeferredSkus']) | Should -Be @($Held) -Because 'the Premium Per User leg is the one held back'
        } else {
            $deferredCards[0].Savings | Should -Be 0 -Because 'the only priced licence of the card is held back'
            $deferredCards[0].Metadata['GraceDeferred'] | Should -Be $true
        }

        # the seat's total over every card the catalogue wrote
        $controlTotal = Get-LcTotal $control
        $deferredTotal = Get-LcTotal $deferred
        $deferredTotal | Should -Be ($controlTotal - $figure) -Because 'the deferred seat books the control seat''s total less the held-back licence''s figure: not a cent more (a sibling rebooking it), not a cent less'

        # nobody who books money names the held-back licence in a stamp
        foreach ($rec in $deferred) {
            if ($rec.Savings -gt 0) {
                @($rec.Metadata['FlaggedSkus']) | Should -Not -Contain $Held -Because "$($rec.Tag) books $($rec.Savings) and names $Held in its stamp, beside the card that holds it back"
            }
        }
        # and no tag books money on the deferred seat that the control seat did not
        $controlMoney = Get-LcMoneyTags $control
        foreach ($tag in (Get-LcMoneyTags $deferred)) {
            $controlMoney | Should -Contain $tag -Because "$tag books money beside the deferred card and booked none on the control seat"
        }
    }

    It '<Name>: the deferred card''s stamp is what holds the sibling off -- the same seat, with 095''s card handed on WITHOUT its stamp, makes the sibling book the licence' -ForEach $lcStampRows {
        $seat = New-LcSeat $Row
        # the engine's own run: the sibling stands down
        $whole = Invoke-LcCatalogue $seat
        @($whole | Where-Object { $_.Tag -eq $Sibling }).Count | Should -Be 0 -Because "$Sibling stands down on the stamp"
        # the same seat by hand: everything up to and including 095 through the engine, then the card handed on with its stamp taken off
        $ordered = @($script:lgScenarios | Sort-Object { $_.Priority })
        Reset-ScenarioErrorTotal
        $early = @(Invoke-Scenarios -Scenarios @($ordered | Where-Object { $_.Priority -le 95 }) -Context $seat.Ctx -TenantContext $seat.Tenant)
        (Get-ScenarioErrorTotal) | Should -Be 0
        $card = @($early | Where-Object { $_.Tag -eq 'INACTIVE_ADDON' })
        $card.Count | Should -Be 1 -Because '095 wrote its deferred card'
        $card[0].Savings | Should -Be 0
        $card[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeTrue -Because 'the stamp is on the card before it is taken off'
        $card[0].Metadata.Remove('FlaggedSkus')
        $card[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $prior = New-LgPriorMap $early
        $books = [System.Collections.Generic.List[object]]::new()
        foreach ($definition in @($ordered | Where-Object { $_.Tag -eq $Sibling -or ($Sibling -eq 'AI_ADDON_OVERLAP' -and $_.Tag -eq 'COPILOT') })) {
            foreach ($rec in @(& $definition.Evaluate $seat.Ctx $prior $seat.Tenant)) {
                # (the engine gives a card the tag of its scenario when the scenario left it blank; do the same)
                if ($null -ne $rec -and (($rec.Tag, $definition.Tag | Where-Object { $_ } | Select-Object -First 1) -eq $Sibling)) { $books.Add($rec) }
            }
        }
        $books.Count | Should -Be 1 -Because "$Sibling books the licence once nothing claims it"
        $books[0].Savings | Should -BeOfType ([decimal])
        $books[0].Savings | Should -Be $Figure
    }
}
