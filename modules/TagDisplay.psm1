# modules/TagDisplay.psm1 -- single source of truth for tag display labels and colors,
# shared by M365-Heatmap.ps1 and M365-RemediationPlan.ps1.
# Keep in lockstep with every rec.Tag emitted by scenarios/*.ps1: a tag missing from
# DisplayMap renders no bubble; a tag missing from ColorAssignment gets the fallback style.
#Requires -Version 7.0

function Get-LoaTagDisplay {
    <#
    .SYNOPSIS
        Returns the shared tag display data: @{ DisplayMap; Palette; ColorAssignment; StyleMap }.
    #>
    [CmdletBinding()]
    param()

    # Tag -> friendly display name (for tag bubbles). Moved verbatim from M365-Heatmap.ps1.
    $_tagDisplayMap = @{
        'INACTIVE_HOLD'        = 'Inactive Hold'
        'DISABLED_ACCOUNT'     = 'Disabled Account'
        'DISABLED_ACCOUNT_REVIEW' = 'Disabled Account'
        'SHARED_MAILBOX'       = 'Shared Mailbox'
        'SHARED_MAILBOX_HOLD'  = 'Shared Mailbox'
        # DR-016/D3 (2026-07-19): 020's retain-only branches (mailbox size unknown, over
        # 50 GB, active archive -- all Savings=0) split off SHARED_MAILBOX (which now means
        # "books real euros") onto this dedicated Hygiene:true tag.
        'SHARED_MAILBOX_RETAIN'= 'Shared Mailbox (Retain)'
        'NON_HUMAN_PREMIUM'    = 'Non-Human Account Review'
        'NON_HUMAN_ADDON'      = 'Non-Human Add-On'
        'NEVER_SIGNED_IN'      = 'Never Signed In'
        'AUTOMATION_ACCOUNT'   = 'Automation Account'
        'DORMANT'              = 'Dormant'
        'DORMANT_ADMIN'        = 'Dormant Admin Review'
        'STALE_SIGNIN'         = 'Stale Sign-In'
        'NO_ACTIVITY'          = 'No Activity'
        'BACKGROUND_SYNC'      = 'Background Sync Only'
        'COLD_STORAGE'         = 'Expensive Cold Storage'
        'ADMIN_REVIEW'         = 'Admin Review'
        'DUPLICATE'            = 'Duplicate Assignment'
        'DUPLICATE_REVIEW'     = 'Duplicate Review'
        'DUPLICATE_PERSON'     = 'Duplicate Person Review'
        # EX-10 (2026-08-29): 274-UnattendedRpaReview -- unattended/RPA license on a
        # human-style account. COHOLD = states 1/silent-bot (Savings-0 Review hygiene);
        # HUMAN_USE = state 2 (compliance lane, ComplianceCost 0 by design).
        'UNATTENDED_COHOLD'    = 'Unattended License'
        'UNATTENDED_HUMAN_USE' = 'Unattended Compliance'
        'FRONTLINE'            = 'Frontline Review'
        'FRONTLINE_RESCUE'     = 'Frontline Rescue'
        'FRONTLINE_BLOCKED'    = 'Frontline Review'
        'FRONTLINE_DOWNGRADE'  = 'Frontline Downgrade'
        'FRONTLINE_COMPLIANCE' = 'Frontline Compliance'
        'SUITE_INVERSION'      = 'Suite Inversion'
        'TEAMS_UNBUNDLING'     = 'Inactive Teams Entitlement'
        'TEAMS_STANDALONE_SHELFWARE' = 'Teams Standalone Shelfware'
        'INACTIVE_ADDON'       = 'Inactive Add-On'
        'COPILOT_PREREQUISITE' = 'Copilot Prerequisite'
        'COPILOT_RECLAIM'      = 'Copilot Reclaim'
        'COPILOT_WATCHLIST'    = 'Copilot Watchlist'
        'COPILOT_ACTIVE'       = 'Copilot Active'
        'COPILOT_STUDIO'       = 'Copilot Studio'
        'COPILOT_SECURITY'     = 'Copilot Security'
        'AI_ADDON_OVERLAP'     = 'AI Add-On Overlap'
        'AI_OVERLAP_REVIEW'    = 'AI Overlap Review'
        'TEAMS_PHONE'          = 'Teams Phone Review'
        'TEAMS_PHONE_RIGHTSIZE'= 'Teams Phone Right-Sizing'
        'CALLING_PLAN_SHELFWARE' = 'Calling Plan Review'
        'PSTN_RIGHTSIZE'       = 'Calling Plan Right-Sizing'
        'COMPLIANCE_GAP'       = 'Licensing Compliance Gap'
        'PIM_COMPLIANCE'       = 'Licensing Compliance Gap'
        'CA_COMPLIANCE'        = 'Licensing Compliance Gap'
        'MDO_COMPLIANCE'       = 'Licensing Compliance Gap'
        'CA_MDO_COMBINED'      = 'Licensing Compliance Gap'
        'RISK_CA_COMPLIANCE'   = 'Licensing Compliance Gap'
        'OVERLAPPING'          = 'Duplicate Assignment'
        'EXO_RIGHTSIZE'        = 'EXO Plan 2 Review'
        'GUEST_REVIEW'         = 'Guest User'
        # 125-GuestReview's Savings-0 classification card: a guest directory type beside a room mailbox that holds a Teams Rooms licence. Named like its category.
        'GUEST_ROOM_REVIEW'    = 'Guest Room Classification Review'
        'WORKLOAD_DATA_RISK'   = 'Workload Data Risk'
        'LEGACY_SERVICE'       = 'Legacy Service Account'
        'FORWARDING_MAILBOX'   = 'Forwarding Mailbox Review'
        'SECURITY_GAP'         = 'Security Gap'
        'DEFENDER_REVIEW'      = 'Defender Coverage Review'
        'COMPLIANCE_COVERAGE'  = 'Compliance Coverage Review'
        'BIZ_DOWNGRADE'        = 'Business Downgrade'
        'BIZ_BASIC_REVIEW'     = 'Business Downgrade'
        'CPC_NEVER_SIGNED_IN'  = 'Dormant Cloud PC'
        'CPC_LOW_USAGE'        = 'Cloud PC Review'
        'CPC_DORMANT'          = 'Dormant Cloud PC'
        'CPC_PREREQUISITE'     = 'Cloud PC Prerequisite'
        'DATA_GAP'             = 'Data Gap'
        'UNLICENSED_DATA'      = 'Unlicensed With Data'
        'INACTIVE_MAILBOX_FREE'= 'Inactive Mailbox'
        'UNLICENSED_OD_DATA'   = 'Unlicensed With Data'
        'ROOM_EQUIPMENT'       = 'Room/Equipment Review'
        'VIRAL_CLEANUP'        = 'Free License Overlap'
        'TEAMS_TRIAL_TRANSITION' = 'Teams Trial Transition'
        'MAILBOX_STORAGE'      = 'Mailbox Storage Warning'
        'ARCHIVE_STORAGE'      = 'Archive Storage Warning'
        'ONEDRIVE_STORAGE'     = 'OneDrive Storage Warning'
        'PBI_REVIEW'           = 'Power BI Pro Review'
        'PBI_OVERLAP'          = 'PBI PPU Overlap'
        'PBI_SHELFWARE'        = 'Power BI Pro Unused'
        'PBI_VIEWER_FREE'      = 'Power BI Viewer on Capacity'
        'PBI_VIEWER_BLOCKED'   = 'Power BI Viewer Not Free-Eligible'
        'PBI_UNLICENSED_CONSUMER' = 'Power BI Unlicensed Consumer'
        # 174: a Power BI Pro holder with confirmed use of Premium Per User content. Its cost is an estimate for continued access, not a proven gap.
        'PBI_PPU_ACCESS_REVIEW' = 'Power BI PPU Access Review'
        # B1 (178-PowerBiPpuActivityReview): the Premium Per User verdicts. Named apart from
        # the Pro ones above -- a PPU seat is a different licence at a different price, and
        # 'PBI PPU Overlap' (175) is a SKU overlap rather than an activity reading.
        'PBI_PPU_SHELFWARE'    = 'Power BI PPU Unused'
        'PBI_PPU_TO_PRO'       = 'Power BI PPU to Pro'
        'PBI_PPU_UNRESOLVED'   = 'Power BI PPU Unclassified'
        # 283-PowerAppsActivityReview (audit-log lane PR 4): a Savings-0 review of Power Apps Premium, the price shown for comparison only.
        'POWER_APPS_REVIEW'    = 'Power Apps Review'
        'E5_VOICE'             = 'Inactive Audio Conferencing'
        'BUNDLE'               = 'Bundle Consolidation'
        'ARBITRAGE'            = 'E1 to Business Basic'
        'E1_TO_BASIC'          = 'E1 to Business Basic'
        'APPS_ARBITRAGE'       = 'App Arbitrage'
        'FRANKENSTEIN'         = 'Frontline Add-On Stacking'
        'FRANKENSTEIN_FRONTLINE'= 'Frontline Add-On Stacking'
        'FRANKENSTEIN_BUNDLE'  = 'Business Premium Inversion'
        'ENTRA_P2_DOWNGRADE'   = 'Entra P2 Downgrade'
        'EXO_KIOSK'            = 'Web-Only Mailbox'
        'ARCHIVE_WASTE'        = 'Redundant Archive'
        'REDUNDANT_ARCHIVE'    = 'Redundant Archive'
        'OVER_LICENSED_ARCHIVE'= 'Over-Licensed Archive'
        'WINDOWS_WASTE'        = 'Windows License Review'
        'VISIO_SEEDED'         = 'Seeded Visio Overlap'
        'INTUNE_SHELFWARE'     = 'Intune Review'
        'INTUNE_ENROLLMENT_GAP'= 'Intune Compliance Gap'
        'DEFENDER_OVERLAP'     = 'Defender Overlap'
        'ENTRA_SUITE_OVERLAP'  = 'Entra Suite Overlap'
        'ENTRA_BUNDLE'         = 'Entra Suite Overlap'
        'INTUNE_SUITE_OVERLAP' = 'Intune Suite Overlap'
        'OD_KIOSK_WASTE'       = 'OneDrive Kiosk Warning'
        'PBI_PRO_WASTE'        = 'Power BI Pro Overlap'
        'SPO_PLAN_MISMATCH'    = 'SharePoint Underutilization'
        'AUDIO_CONF_SHELFWARE' = 'Inactive Audio Conferencing'
        'E3_TO_E1'             = 'E3 to E1 Review'
        'EXO_ONLY_DOWNGRADE'   = 'Exchange-Only Downgrade'
        'BIZ_PREMIUM_WASTE'    = 'Business Premium Review'
        'F3_TO_F1'             = 'F3 to F1 Review'
        'STALE_ACTIVATION'     = 'Stale Activation'
        'NEVER_ACTIVATED'      = 'Never Activated'
        'EXTERNAL_SHARING'     = 'External Sharing Review'
        'EXO_SHELFWARE'        = 'Exchange Shelfware'
        'STANDALONE_APPS'      = 'Standalone Apps Review'
        'BUNDLE_OPPORTUNITY'   = 'Bundle Opportunity'
        'USAGE_OBSERVATION'    = 'Usage Observation'
        'NO_APP_CLIENT'        = 'Usage Observation'
        'WEB_MOBILE_ONLY'      = 'Usage Observation'
        'LOW_EXCHANGE'         = 'Usage Observation'
        'LOW_TEAMS'            = 'Usage Observation'
        'PURVIEW_UNDERUTILIZED'= 'Compliance Posture Review'
        'PURVIEW_DLP_OVERLAP'  = 'Compliance Posture Review'
        'PURVIEW_DLP_SCOPE'    = 'Compliance Posture Review'
        'PURVIEW_DLP_EXCLUDED' = 'Compliance Posture Review'
        # 2026-06-12 audit: tags below were emitted by scenarios but missing here, so their
        # bubbles silently did not render. Keep in lockstep with $_tagColorAssignment AND with
        # every rec.Tag (or scenario-level fallback Tag) in scenarios/*.ps1.
        'DEVICE_ACCOUNT'       = 'Device Account Review'
        'DISABLED_SHARED_MAILBOX' = 'Disabled Shared Mailbox'
        'SHARED_MBX_CANDIDATE' = 'Shared Mailbox Candidate'
        'INTUNE_DEVICE_STALE'  = 'Stale Intune Device'
        'INTUNE_DEVICE_NEVER_SYNCED' = 'Never-Synced Intune Device'
        'E5_CONSOLIDATION'     = 'E5 Consolidation'
        'E3_TO_BP'             = 'E3 to Business Premium'
        'BIZ_PREMIUM_INVERSION'= 'Business Premium Inversion'
        'BIZ_PURVIEW_WASTE'    = 'Purview Add-On Review'
        'BIZ_PURVIEW_REVIEW'   = 'Purview Add-On Review'
        'DUPLICATE_NOTE'       = 'Duplicate Review'
        'LICENSE_ERROR'        = 'License Error'
        # 2026-07-16: 030's 30-59-day new-account watch tier (savings-0 informational)
        'ONBOARDING_WATCH'     = 'Onboarding Watch'
        # Scenario-level fallback tags (used when a rec path leaves rec.Tag unset)
        'COPILOT'              = 'Copilot Adoption'
        'CLOUD_PC'             = 'Cloud PC Review'
        'STORAGE_WARNING'      = 'Storage Warning'
    }

    # Colour palette + tag -> palette-key assignment. Moved verbatim from M365-Heatmap.ps1.
    $_colorPalette = @{
        # Teal — dormant / inactive / removal candidates (Tier 1 quick wins)
        teal    = @{ border='#3ddad7'; bg='rgba(61,218,215,.12)'; text='#3ddad7' }
        # Peach/orange — compliance / security / warnings (Tier 3)
        peach   = @{ border='#ff9f80'; bg='rgba(255,159,128,.12)'; text='#ff9f80' }
        # Purple — right-sizing / frontline / downgrades (Tier 2)
        purple  = @{ border='#8b7ed8'; bg='rgba(139,126,216,.12)'; text='#8b7ed8' }
        # Deep teal — Copilot
        dteal   = @{ border='#2ec4b6'; bg='rgba(46,196,182,.12)'; text='#2ec4b6' }
        # Steel blue — admin / duplicates / overlaps / bundles
        steel   = @{ border='#5b89b6'; bg='rgba(91,137,182,.12)'; text='#5b89b6' }
        # Pink — storage / data risk
        pink    = @{ border='#ef6ea7'; bg='rgba(239,110,167,.12)'; text='#ef6ea7' }
        # Slate — usage observations / reviews
        gold    = @{ border='#5b89b6'; bg='rgba(91,137,182,.12)'; text='#5b89b6' }
        # Muted — data gaps / informational
        muted   = @{ border='#6a6a8e'; bg='rgba(106,106,142,.12)'; text='#6a6a8e' }
    }
    $_tagColorAssignment = @{
        # Tier 1 — teal (removal candidates)
        'DISABLED_ACCOUNT'='teal'; 'DISABLED_ACCOUNT_REVIEW'='teal'; 'DISABLED_SHARED_MAILBOX'='teal'
        'DORMANT'='teal'; 'DORMANT_ADMIN'='teal'; 'STALE_SIGNIN'='teal'
        'NEVER_SIGNED_IN'='teal'; 'NO_ACTIVITY'='teal'; 'BACKGROUND_SYNC'='teal'; 'COLD_STORAGE'='teal'
        'INACTIVE_HOLD'='teal'; 'GUEST_REVIEW'='teal'
        'UNLICENSED_DATA'='teal'; 'INACTIVE_MAILBOX_FREE'='teal'; 'UNLICENSED_OD_DATA'='teal'
        'EXO_SHELFWARE'='teal'; 'COPILOT_RECLAIM'='dteal'
        # Tier 1 — steel (admin/automation/shared)
        'ADMIN_REVIEW'='steel'; 'AUTOMATION_ACCOUNT'='steel'; 'NON_HUMAN_PREMIUM'='steel'; 'NON_HUMAN_ADDON'='steel'
        'SHARED_MAILBOX'='steel'; 'SHARED_MAILBOX_HOLD'='steel'; 'SHARED_MAILBOX_RETAIN'='steel'
        'LEGACY_SERVICE'='steel'; 'FORWARDING_MAILBOX'='steel'
        # Tier 2 — purple (right-sizing / frontline / downgrades)
        'FRONTLINE'='purple'; 'FRONTLINE_RESCUE'='purple'; 'FRONTLINE_BLOCKED'='purple'
        'FRONTLINE_DOWNGRADE'='purple'
        'FRONTLINE_COMPLIANCE'='purple'; 'FRANKENSTEIN'='purple'; 'FRANKENSTEIN_FRONTLINE'='purple'
        'FRANKENSTEIN_BUNDLE'='purple'; 'INACTIVE_ADDON'='purple'
        'BIZ_DOWNGRADE'='purple'; 'BIZ_BASIC_REVIEW'='purple'; 'BIZ_PREMIUM_WASTE'='purple'
        'E3_TO_E1'='purple'; 'F3_TO_F1'='purple'; 'EXO_RIGHTSIZE'='purple'; 'EXO_KIOSK'='purple'
        'EXO_ONLY_DOWNGRADE'='purple'
        'ENTRA_P2_DOWNGRADE'='purple'; 'STANDALONE_APPS'='purple'
        'STALE_ACTIVATION'='purple'; 'NEVER_ACTIVATED'='purple'
        # Tier 2 — steel (duplicates / overlaps / bundles)
        'DUPLICATE'='steel'; 'DUPLICATE_REVIEW'='steel'; 'OVERLAPPING'='steel'
        'SUITE_INVERSION'='steel'; 'BUNDLE'='steel'; 'BUNDLE_OPPORTUNITY'='steel'
        'ARBITRAGE'='steel'; 'E1_TO_BASIC'='steel'; 'APPS_ARBITRAGE'='steel'
        'DEFENDER_OVERLAP'='steel'; 'ENTRA_SUITE_OVERLAP'='steel'; 'ENTRA_BUNDLE'='steel'
        'INTUNE_SUITE_OVERLAP'='steel'; 'PBI_PRO_WASTE'='steel'; 'PBI_OVERLAP'='steel'
        'ARCHIVE_WASTE'='steel'; 'REDUNDANT_ARCHIVE'='steel'; 'OVER_LICENSED_ARCHIVE'='steel'
        'VIRAL_CLEANUP'='steel'
        # Tier 2 — gold (reviews / observations / usage)
        'TEAMS_UNBUNDLING'='gold'; 'TEAMS_STANDALONE_SHELFWARE'='gold'; 'E5_VOICE'='gold'; 'AUDIO_CONF_SHELFWARE'='gold'
        'TEAMS_PHONE'='gold'; 'TEAMS_PHONE_RIGHTSIZE'='gold'; 'CALLING_PLAN_SHELFWARE'='gold'; 'PSTN_RIGHTSIZE'='gold'
        'WINDOWS_WASTE'='gold'; 'VISIO_SEEDED'='gold'; 'INTUNE_SHELFWARE'='gold'
        'SPO_PLAN_MISMATCH'='gold'; 'PBI_REVIEW'='gold'; 'E5_CONSOLIDATION'='gold'
        'PBI_SHELFWARE'='purple'; 'PBI_VIEWER_FREE'='purple'; 'PBI_VIEWER_BLOCKED'='gold'
        # B1: the two money-bearing PPU verdicts share the Pro verdicts' right-sizing purple;
        # the evidence-gap one shares PBI_VIEWER_BLOCKED's review gold.
        'PBI_PPU_SHELFWARE'='purple'; 'PBI_PPU_TO_PRO'='purple'; 'PBI_PPU_UNRESOLVED'='gold'
        # 174: always Savings 0, and never above Medium. It asks for a check, so it takes PBI_VIEWER_BLOCKED's review gold.
        'PBI_PPU_ACCESS_REVIEW'='gold'
        # 283: a Savings-0 review card, the review colour 175's PBI_REVIEW takes.
        'POWER_APPS_REVIEW'='gold'
        # 125's guest-typed room classification card: Savings 0, a review, the same colour.
        'GUEST_ROOM_REVIEW'='gold'
        'WORKLOAD_DATA_RISK'='gold'
        'TEAMS_TRIAL_TRANSITION'='gold'
        'USAGE_OBSERVATION'='gold'; 'NO_APP_CLIENT'='gold'; 'WEB_MOBILE_ONLY'='gold'
        'LOW_EXCHANGE'='gold'; 'LOW_TEAMS'='gold'; 'EXTERNAL_SHARING'='gold'
        'DUPLICATE_PERSON'='gold'
        # EX-10: state 1 / silent-bot = steel-blue review family (gold maps to #5b89b6)
        'UNATTENDED_COHOLD'='gold'
        # Copilot — deep teal
        'COPILOT_WATCHLIST'='dteal'; 'COPILOT_PREREQUISITE'='dteal'; 'COPILOT_ACTIVE'='dteal'
        'COPILOT_STUDIO'='dteal'; 'COPILOT_SECURITY'='dteal'
        'AI_ADDON_OVERLAP'='dteal'; 'AI_OVERLAP_REVIEW'='dteal'
        # Tier 3 — peach (compliance / security)
        'COMPLIANCE_GAP'='peach'; 'PIM_COMPLIANCE'='peach'; 'CA_COMPLIANCE'='peach'
        'MDO_COMPLIANCE'='peach'; 'CA_MDO_COMBINED'='peach'; 'RISK_CA_COMPLIANCE'='peach'
        'SECURITY_GAP'='peach'; 'DEFENDER_REVIEW'='peach'; 'COMPLIANCE_COVERAGE'='peach'
        'INTUNE_ENROLLMENT_GAP'='peach'
        # A4: 177's Power BI licensing breach is the same Tier-3 compliance family
        'PBI_UNLICENSED_CONSUMER'='peach'
        # EX-10: state 2 = compliance family
        'UNATTENDED_HUMAN_USE'='peach'
        'PURVIEW_UNDERUTILIZED'='peach'; 'PURVIEW_DLP_OVERLAP'='peach'
        'PURVIEW_DLP_SCOPE'='peach'; 'PURVIEW_DLP_EXCLUDED'='peach'
        # Tier 3 — pink (storage / data risk)
        'MAILBOX_STORAGE'='pink'; 'ARCHIVE_STORAGE'='pink'; 'ONEDRIVE_STORAGE'='pink'
        'OD_KIOSK_WASTE'='pink'
        # Cloud PC — teal
        'CPC_NEVER_SIGNED_IN'='teal'; 'CPC_LOW_USAGE'='gold'; 'CPC_DORMANT'='teal'; 'CPC_PREREQUISITE'='peach'
        # Room/equipment
        'ROOM_EQUIPMENT'='steel'
        # Data gaps
        'DATA_GAP'='muted'
        # 2026-06-12 audit additions -- keep in lockstep with $_tagDisplayMap
        'DEVICE_ACCOUNT'='steel'; 'SHARED_MBX_CANDIDATE'='steel'; 'DUPLICATE_NOTE'='steel'
        'INTUNE_DEVICE_STALE'='gold'; 'INTUNE_DEVICE_NEVER_SYNCED'='gold'
        'E3_TO_BP'='purple'; 'BIZ_PREMIUM_INVERSION'='purple'
        'BIZ_PURVIEW_WASTE'='steel'; 'BIZ_PURVIEW_REVIEW'='steel'
        'LICENSE_ERROR'='peach'
        'ONBOARDING_WATCH'='gold'
        'COPILOT'='dteal'; 'CLOUD_PC'='gold'; 'STORAGE_WARNING'='pink'
    }

    # Savings-vs-compliance route classification (2026-07-16), consumed by the heatmap's
    # route-choice badge (M365-Heatmap.ps1). See docs/superpowers/plans/2026-07-16-route-
    # coherence-batch1-tasks.md Task 4 for the derivation method and cross-check against the
    # reference tenant. Kept in lockstep with RemediationActions.json's Lane/Hygiene fields
    # and with every scenario-emitted tag by tests/TagDisplay.Tests.ps1.
    $_tagRouteMap = @{
        # Savings-route: tags with a real remediation package outside Lane:Compliance and
        # Hygiene:true (RemediationActions.json) -- carries actionable, non-zero money in
        # at least one branch of the emitting scenario. Tier-derived, cross-checked against
        # RemediationEngine's own Hygiene/Lane classification (see the lockstep tests below).
        'AI_ADDON_OVERLAP'='savings'
        'APPS_ARBITRAGE'='savings'
        'ARCHIVE_WASTE'='savings'
        'AUDIO_CONF_SHELFWARE'='savings'
        'AUTOMATION_ACCOUNT'='savings'
        'BACKGROUND_SYNC'='savings'
        'BIZ_DOWNGRADE'='savings'
        'BIZ_PREMIUM_INVERSION'='savings'
        'BIZ_PREMIUM_WASTE'='savings'
        'BIZ_PURVIEW_WASTE'='savings'
        'BUNDLE'='savings'
        'BUNDLE_OPPORTUNITY'='savings'
        'CALLING_PLAN_SHELFWARE'='savings'
        'COPILOT_RECLAIM'='savings'
        'CPC_DORMANT'='savings'
        'CPC_LOW_USAGE'='savings'
        'CPC_NEVER_SIGNED_IN'='savings'
        'DEFENDER_OVERLAP'='savings'
        'DEFENDER_REVIEW'='savings'
        'DISABLED_ACCOUNT'='savings'
        'DISABLED_ACCOUNT_REVIEW'='savings'
        'DISABLED_SHARED_MAILBOX'='savings'
        'DORMANT'='savings'
        'DORMANT_ADMIN'='savings'
        'DUPLICATE'='savings'
        'DUPLICATE_REVIEW'='savings'
        'E1_TO_BASIC'='savings'
        'E3_TO_BP'='savings'
        'E3_TO_E1'='savings'
        'E5_VOICE'='savings'
        'ENTRA_BUNDLE'='savings'
        'ENTRA_P2_DOWNGRADE'='savings'
        'ENTRA_SUITE_OVERLAP'='savings'
        'EXO_KIOSK'='savings'
        'EXO_ONLY_DOWNGRADE'='savings'
        'EXO_RIGHTSIZE'='savings'
        'EXO_SHELFWARE'='savings'
        'F3_TO_F1'='savings'
        'FORWARDING_MAILBOX'='savings'
        'FRANKENSTEIN'='savings'
        'FRANKENSTEIN_BUNDLE'='savings'
        'FRONTLINE'='savings'
        'FRONTLINE_RESCUE'='savings'
        'FRONTLINE_DOWNGRADE'='savings'
        'GUEST_REVIEW'='savings'
        'INACTIVE_ADDON'='savings'
        'INACTIVE_HOLD'='savings'
        'INTUNE_DEVICE_NEVER_SYNCED'='savings'
        'INTUNE_DEVICE_STALE'='savings'
        'INTUNE_SUITE_OVERLAP'='savings'
        'LEGACY_SERVICE'='savings'
        'NEVER_SIGNED_IN'='savings'
        'NON_HUMAN_ADDON'='savings'
        'NON_HUMAN_PREMIUM'='savings'
        'NO_ACTIVITY'='savings'
        'OVER_LICENSED_ARCHIVE'='savings'
        'PBI_OVERLAP'='savings'
        'PBI_PRO_WASTE'='savings'
        'PBI_SHELFWARE'='savings'
        'PBI_VIEWER_FREE'='savings'
        # B1: both PPU money verdicts have their own RemediationActions.json savings package.
        'PBI_PPU_SHELFWARE'='savings'
        'PBI_PPU_TO_PRO'='savings'
        'PSTN_RIGHTSIZE'='savings'
        'REDUNDANT_ARCHIVE'='savings'
        'ROOM_EQUIPMENT'='savings'
        'SHARED_MAILBOX'='savings'
        'SHARED_MBX_CANDIDATE'='savings'
        'SUITE_INVERSION'='savings'
        'TEAMS_PHONE_RIGHTSIZE'='savings'
        'TEAMS_STANDALONE_SHELFWARE'='savings'
        'TEAMS_UNBUNDLING'='savings'
        'VISIO_SEEDED'='savings'
        'WINDOWS_WASTE'='savings'
        # Compliance-route: RemediationActions.json Lane:Compliance tags, plus Tier-3
        # upgrade-advisory tags with no formal remediation package (SECURITY_GAP-family --
        # an investment ask the audit surfaces but does not book as a savings package).
        'CA_COMPLIANCE'='compliance'
        'CA_MDO_COMBINED'='compliance'
        'COMPLIANCE_COVERAGE'='compliance'
        'COMPLIANCE_GAP'='compliance'
        'CPC_PREREQUISITE'='compliance'
        'EXTERNAL_SHARING'='compliance'
        'FRONTLINE_COMPLIANCE'='compliance'
        'INTUNE_ENROLLMENT_GAP'='compliance'
        'MDO_COMPLIANCE'='compliance'
        # 174: compliance cost where the add-on is priced and Power BI Pro stays; a withheld card is excluded per row.
        'PBI_PPU_ACCESS_REVIEW'='compliance'
        'PBI_UNLICENSED_CONSUMER'='compliance'
        'PIM_COMPLIANCE'='compliance'
        'RISK_CA_COMPLIANCE'='compliance'
        'SECURITY_GAP'='compliance'
        # EX-10: RemediationActions.json Lane:Compliance entry (forward lockstep)
        'UNATTENDED_HUMAN_USE'='compliance'
        # Info-route: Hygiene:true (always-savings-0 review) tags and Tier-1/2 tags with no
        # remediation package -- no real money on this route, excluded from the route-choice
        # badge (a co-fired info-route tag is not a genuine savings-vs-compliance decision).
        'ADMIN_REVIEW'='info'
        'AI_OVERLAP_REVIEW'='info'
        'ARBITRAGE'='info'
        'BIZ_BASIC_REVIEW'='info'
        'BIZ_PURVIEW_REVIEW'='info'
        'CLOUD_PC'='info'
        'COLD_STORAGE'='info'
        'COPILOT'='info'
        'COPILOT_ACTIVE'='info'
        'COPILOT_PREREQUISITE'='info'
        'COPILOT_SECURITY'='info'
        'COPILOT_STUDIO'='info'
        'COPILOT_WATCHLIST'='info'
        'DATA_GAP'='info'
        'DEVICE_ACCOUNT'='info'
        'DUPLICATE_NOTE'='info'
        'DUPLICATE_PERSON'='info'
        # EX-10: Savings-0 Review hygiene, no RemediationActions.json entry (273's precedent)
        'UNATTENDED_COHOLD'='info'
        'E5_CONSOLIDATION'='info'
        'FRANKENSTEIN_FRONTLINE'='info'
        'FRONTLINE_BLOCKED'='info'
        # 125: always Savings 0 and no removal claim (a classification review), so no RemediationActions.json entry.
        'GUEST_ROOM_REVIEW'='info'
        'WORKLOAD_DATA_RISK'='info'
        'INACTIVE_MAILBOX_FREE'='info'
        'INTUNE_SHELFWARE'='info'
        'LICENSE_ERROR'='info'
        'LOW_EXCHANGE'='info'
        'LOW_TEAMS'='info'
        'MAILBOX_STORAGE'='info'
        'ARCHIVE_STORAGE'='info'
        'NEVER_ACTIVATED'='info'
        'NO_APP_CLIENT'='info'
        'OD_KIOSK_WASTE'='info'
        'ONBOARDING_WATCH'='info'
        'ONEDRIVE_STORAGE'='info'
        'OVERLAPPING'='info'
        'PBI_REVIEW'='info'
        'PBI_VIEWER_BLOCKED'='info'
        # B1: always Savings 0 -- an evidence gap, so Hygiene:true in RemediationActions.json.
        'PBI_PPU_UNRESOLVED'='info'
        # 283: always Savings 0 (comparison figure only), so no RemediationActions.json entry.
        'POWER_APPS_REVIEW'='info'
        'PURVIEW_DLP_EXCLUDED'='info'
        'PURVIEW_DLP_OVERLAP'='info'
        'PURVIEW_DLP_SCOPE'='info'
        'PURVIEW_UNDERUTILIZED'='info'
        'SHARED_MAILBOX_HOLD'='info'
        'SHARED_MAILBOX_RETAIN'='info'
        'SPO_PLAN_MISMATCH'='info'
        'STALE_ACTIVATION'='info'
        'STALE_SIGNIN'='info'
        'STANDALONE_APPS'='info'
        'STORAGE_WARNING'='info'
        'TEAMS_PHONE'='info'
        'UNLICENSED_DATA'='info'
        'UNLICENSED_OD_DATA'='info'
        'USAGE_OBSERVATION'='info'
        'VIRAL_CLEANUP'='info'
        # 165: always Savings 0 and no removal (audit finding 45), so no RemediationActions.json entry.
        'TEAMS_TRIAL_TRANSITION'='info'
        'WEB_MOBILE_ONLY'='info'
    }

    # Tag -> the 'Assessment Category' value(s) a rec carrying that tag can have: the scenario-level Category, or a
    # rec-level override (110's compliance tags vary by licence state, and only its three CA tags can be 'Unlicensed CA
    # Scope'; SHARED_MAILBOX_HOLD is emitted by 010 AND 020). Get-LoaPrimaryTag -Category resolves a CSV row's WINNING tag with it: the
    # row's category IS the winner's category by construction (OutputWriter and Get-PrimaryCategory share
    # Get-WinningRecommendation), so the first 'All Tags' entry whose categories contain it is the primary -- exact
    # where emission order is not Priority order (150 emits DATA_GAP at Priority 282 before 176 emits PBI_SHELFWARE
    # at 176; Codex on PR #402). GENERATED from scenarios\*.ps1 by tests\ScenarioTagScanner.psm1's
    # Get-ScenarioTagCategoryPairs (arm-aware: a .Tag in one if/else arm never meets the other arm's .Category;
    # argument-aware for 110's `& $categoryFor 'TAG'`), so an entry is a category that tag's rec CAN carry, not a
    # superset -- the resolution below is only as exact as this map; tests/TagDisplay.Tests.ps1 keeps it in lockstep
    # in both directions and pins the two narrowings.
    $_tagCategoryMap = @{
        'ADMIN_REVIEW'                 = @('Admin Review')
        'AI_ADDON_OVERLAP'             = @('Copilot Adoption')
        'AI_OVERLAP_REVIEW'            = @('Copilot Adoption')
        'APPS_ARBITRAGE'               = @('License Arbitrage')
        'ARBITRAGE'                    = @('License Arbitrage')
        'ARCHIVE_STORAGE'              = @('Archive Storage Warning')
        'ARCHIVE_WASTE'                = @('Archive Waste')
        'AUDIO_CONF_SHELFWARE'         = @('Inactive Audio Conferencing')
        'AUTOMATION_ACCOUNT'           = @('Automation Account')
        'BACKGROUND_SYNC'              = @('Background Sync Only')
        'BIZ_BASIC_REVIEW'             = @('Business Downgrade')
        'BIZ_DOWNGRADE'                = @('Business Downgrade')
        'BIZ_PREMIUM_INVERSION'        = @('Frankenstein Suite')
        'BIZ_PREMIUM_WASTE'            = @('Business Premium Review')
        'BIZ_PURVIEW_REVIEW'           = @('Business Premium Review')
        'BIZ_PURVIEW_WASTE'            = @('Business Premium Review')
        'BUNDLE'                       = @('Bundle Consolidation')
        'BUNDLE_OPPORTUNITY'           = @('Bundle Opportunity')
        'CA_COMPLIANCE'                = @('Compliance Gap', 'Shared Mailbox Compliance', 'Unlicensed CA Scope')
        'CA_MDO_COMBINED'              = @('Compliance Gap', 'Shared Mailbox Compliance', 'Unlicensed CA Scope')
        'CALLING_PLAN_SHELFWARE'       = @('Teams Phone Review')
        'CLOUD_PC'                     = @('Cloud PC Review')
        'COLD_STORAGE'                 = @('No Activity')
        'COMPLIANCE_COVERAGE'          = @('Compliance Coverage Review')
        'COMPLIANCE_GAP'               = @('Compliance Gap')
        'COPILOT'                      = @('Copilot Adoption')
        'COPILOT_ACTIVE'               = @('Copilot Active')
        'COPILOT_PREREQUISITE'         = @('Copilot Adoption')
        'COPILOT_RECLAIM'              = @('Copilot Reclaim')
        'COPILOT_SECURITY'             = @('Copilot Adoption')
        'COPILOT_STUDIO'               = @('Copilot Adoption')
        'COPILOT_WATCHLIST'            = @('Copilot At Risk')
        'CPC_DORMANT'                  = @('Dormant Cloud PC')
        'CPC_LOW_USAGE'                = @('Cloud PC Review')
        'CPC_NEVER_SIGNED_IN'          = @('Dormant Cloud PC')
        'CPC_PREREQUISITE'             = @('Licensing Compliance Gap')
        'DATA_GAP'                     = @('Data Gap')
        'DEFENDER_OVERLAP'             = @('Defender Overlap')
        'DEFENDER_REVIEW'              = @('Defender Coverage Review')
        'DEVICE_ACCOUNT'               = @('Device Account Review')
        'DISABLED_ACCOUNT'             = @('Disabled Account')
        'DISABLED_ACCOUNT_REVIEW'      = @('Disabled Account')
        'DISABLED_SHARED_MAILBOX'      = @('Disabled Account')
        'DORMANT'                      = @('Dormant')
        'DORMANT_ADMIN'                = @('Dormant Admin Review')
        'DUPLICATE'                    = @('Duplicate Coverage')
        'DUPLICATE_NOTE'               = @('Duplicate Coverage', 'Duplicate Review')
        'DUPLICATE_PERSON'             = @('Duplicate Person Review')
        'DUPLICATE_REVIEW'             = @('Duplicate Coverage')
        'E1_TO_BASIC'                  = @('License Arbitrage')
        'E3_TO_BP'                     = @('License Arbitrage')
        'E3_TO_E1'                     = @('E3 to E1 Review', 'License Arbitrage')
        'E5_CONSOLIDATION'             = @('Suite Inversion')
        'E5_VOICE'                     = @('E5 Voice Review')
        'ENTRA_BUNDLE'                 = @('Entra Suite Overlap')
        'ENTRA_P2_DOWNGRADE'           = @('Entra P2 Downgrade')
        'ENTRA_SUITE_OVERLAP'          = @('Entra Suite Overlap')
        'EXO_KIOSK'                    = @('Exchange Kiosk Candidate')
        'EXO_ONLY_DOWNGRADE'           = @('Exchange-Only Downgrade')
        'EXO_RIGHTSIZE'                = @('EXO Right-Sizing')
        'EXO_SHELFWARE'                = @('Exchange Shelfware')
        'EXTERNAL_SHARING'             = @('External Sharing Review')
        'F3_TO_F1'                     = @('F3 to F1 Review')
        'FORWARDING_MAILBOX'           = @('Forwarding Mailbox')
        'FRANKENSTEIN'                 = @('Frankenstein Suite')
        'FRANKENSTEIN_BUNDLE'          = @('Frankenstein Suite')
        'FRANKENSTEIN_FRONTLINE'       = @('Frankenstein Suite')
        'FRONTLINE'                    = @('Frontline Right-Sizing')
        'FRONTLINE_BLOCKED'            = @('Frontline Right-Sizing')
        'FRONTLINE_COMPLIANCE'         = @('Licensing Compliance Gap')
        'FRONTLINE_DOWNGRADE'          = @('Frontline Downgrade')
        'FRONTLINE_RESCUE'             = @('Frontline Right-Sizing')
        'GUEST_REVIEW'                 = @('Guest Account Review')
        'GUEST_ROOM_REVIEW'            = @('Guest Room Classification Review')
        'WORKLOAD_DATA_RISK'           = @('Workload Data Risk')
        'INACTIVE_ADDON'               = @('Shelfware')
        'INACTIVE_HOLD'                = @('Disabled Account')
        'INACTIVE_MAILBOX_FREE'        = @('Inactive Mailbox')
        'INTUNE_DEVICE_NEVER_SYNCED'   = @('Intune Device Reclaim')
        'INTUNE_DEVICE_STALE'          = @('Intune Device Reclaim')
        'INTUNE_ENROLLMENT_GAP'        = @('Compliance Gap')
        'INTUNE_SHELFWARE'             = @('Intune Shelfware')
        'INTUNE_SUITE_OVERLAP'         = @('Intune Suite Overlap')
        'LEGACY_SERVICE'               = @('Legacy Service Account')
        'LICENSE_ERROR'                = @('Overlapping License')
        'LOW_EXCHANGE'                 = @('Usage Observation')
        'LOW_TEAMS'                    = @('Usage Observation')
        'MAILBOX_STORAGE'              = @('Mailbox Storage Warning')
        'MDO_COMPLIANCE'               = @('Compliance Gap', 'Shared Mailbox Compliance')
        'NEVER_ACTIVATED'              = @('Never Activated')
        'NEVER_SIGNED_IN'              = @('Never Signed In')
        'NO_ACTIVITY'                  = @('No Activity')
        'NO_APP_CLIENT'                = @('Usage Observation')
        'NON_HUMAN_ADDON'              = @('Non-Human Add-On')
        'NON_HUMAN_PREMIUM'            = @('Non-Human Account Review')
        'OD_KIOSK_WASTE'               = @('OneDrive Kiosk Risk')
        'ONBOARDING_WATCH'             = @('Onboarding Watch')
        'ONEDRIVE_STORAGE'             = @('OneDrive Storage Warning')
        'OVER_LICENSED_ARCHIVE'        = @('Archive Waste')
        'OVERLAPPING'                  = @('Overlapping License')
        'PBI_OVERLAP'                  = @('Power BI Review')
        'PBI_PPU_ACCESS_REVIEW'        = @('Power BI PPU Access Review')
        'PBI_PPU_SHELFWARE'            = @('Power BI PPU Activity Review')
        'PBI_PPU_TO_PRO'               = @('Power BI PPU Activity Review')
        'PBI_PPU_UNRESOLVED'           = @('Power BI PPU Activity Review')
        'PBI_PRO_WASTE'                = @('Power BI Pro Overlap')
        'PBI_REVIEW'                   = @('Power BI Review')
        'PBI_SHELFWARE'                = @('Power BI Activity Review')
        'PBI_UNLICENSED_CONSUMER'      = @('Licensing Compliance Gap')
        'PBI_VIEWER_BLOCKED'           = @('Power BI Activity Review')
        'PBI_VIEWER_FREE'              = @('Power BI Activity Review')
        'PIM_COMPLIANCE'               = @('Compliance Gap', 'Shared Mailbox Compliance')
        'POWER_APPS_REVIEW'            = @('Power Apps Review')
        'PSTN_RIGHTSIZE'               = @('Calling Plan Right-Sizing')
        'PURVIEW_DLP_EXCLUDED'         = @('Compliance Posture Review')
        'PURVIEW_DLP_OVERLAP'          = @('Compliance Posture Review')
        'PURVIEW_DLP_SCOPE'            = @('Compliance Posture Review')
        'PURVIEW_UNDERUTILIZED'        = @('Compliance Posture Review')
        'REDUNDANT_ARCHIVE'            = @('Archive Waste')
        'RISK_CA_COMPLIANCE'           = @('Compliance Gap', 'Shared Mailbox Compliance', 'Unlicensed CA Scope')
        'ROOM_EQUIPMENT'               = @('Room/Equipment')
        'SECURITY_GAP'                 = @('Security Gap')
        'SHARED_MAILBOX'               = @('Shared Mailbox')
        'SHARED_MAILBOX_HOLD'          = @('Disabled Account', 'Shared Mailbox')
        'SHARED_MAILBOX_RETAIN'        = @('Shared Mailbox')
        'SHARED_MBX_CANDIDATE'         = @('Shared Mailbox Candidate')
        'SPO_PLAN_MISMATCH'            = @('SharePoint Underutilization')
        'STALE_ACTIVATION'             = @('Stale App Activation')
        'STALE_SIGNIN'                 = @('Stale Sign-In')
        'STANDALONE_APPS'              = @('Standalone Apps Review')
        'STORAGE_WARNING'              = @('Storage Warning')
        'SUITE_INVERSION'              = @('Suite Inversion')
        'TEAMS_PHONE'                  = @('Teams Phone Review')
        'TEAMS_PHONE_RIGHTSIZE'        = @('Teams Phone Review')
        'TEAMS_STANDALONE_SHELFWARE'   = @('Teams Standalone Shelfware')
        'TEAMS_UNBUNDLING'             = @('Teams Unbundling')
        'UNATTENDED_COHOLD'            = @('Unattended License Review')
        'UNATTENDED_HUMAN_USE'         = @('Unattended License Compliance')
        'UNLICENSED_DATA'              = @('Unlicensed Data Risk')
        'UNLICENSED_OD_DATA'           = @('Unlicensed Data Risk')
        'USAGE_OBSERVATION'            = @('Usage Observation')
        'VIRAL_CLEANUP'                = @('Viral Cleanup')
        'TEAMS_TRIAL_TRANSITION'       = @('Teams Trial Transition')
        'VISIO_SEEDED'                 = @('Visio Overlap')
        'WEB_MOBILE_ONLY'              = @('Usage Observation')
        'WINDOWS_WASTE'                = @('Windows License Waste')
    }

    # Computed tag -> style map (same computation the heatmap performed inline).
    $_tagStyleMap = @{}
    foreach ($tag in $_tagColorAssignment.Keys) {
        $colorKey = $_tagColorAssignment[$tag]
        if ($_colorPalette.ContainsKey($colorKey)) {
            $_tagStyleMap[$tag] = $_colorPalette[$colorKey]
        }
    }

    return @{
        DisplayMap            = $_tagDisplayMap
        Palette               = $_colorPalette
        ColorAssignment       = $_tagColorAssignment
        StyleMap              = $_tagStyleMap
        RouteMap              = $_tagRouteMap
        CategoryMap           = $_tagCategoryMap
        NeverPrimaryWithPeers = Get-LoaNeverPrimaryWithPeersTags
    }
}

function Get-LoaNeverPrimaryWithPeersTags {
    <#
    .SYNOPSIS
        Tags that lose the PRIMARY (winning) slot to an ordinary co-fired finding. Equal
        deferred-group tags preserve their first emission when no ordinary tag is present.
    .DESCRIPTION
        Membership rule (structural, not a taste call): a tag qualifies when its lowest
        emitted rec Priority is in the HIGHEST priority group. The primary category is
        the LOWEST-Priority fired rec (ScenarioEngine's Get-PrimaryCategory / Helpers'
        Get-WinningRecommendation), so a deferred-group tag loses to every ordinary peer.
        When only deferred-group tags fire, their equal priority deliberately preserves
        emission order and the first tag remains primary. This is enforced mechanically:
        tests/TagDisplay.Tests.ps1 re-derives the group straight from scenarios\*.ps1
        and fails if it drifts from this declared list.

        The group has five members. 030-NeverSignedIn.ps1 emits ONBOARDING_WATCH at
        Priority 9999 while sitting at FILE position 030; 170-StorageWarnings emits
        ARCHIVE_STORAGE at the same deferred priority, and 155-UnlicensedData emits
        WORKLOAD_DATA_RISK there too (audit finding 24), as do 165-ViralCleanup with its
        TEAMS_TRIAL_TRANSITION (audit finding 45) and 174-PowerBiPpuAccessReview with
        PBI_PPU_ACCESS_REVIEW (finding 34 follow-up, which can book a compliance cost
        but no savings). Their Savings=0 cards cannot outrank a co-fired money finding,
        but remain the primary category
        when either fires alone. Every other rec-level Priority override in the catalogue
        was checked and is safe:
        030's SHARED_MBX_CANDIDATE (42) and 040's sub-tags (38/39/42/45) cannot be
        followed by a lower-Priority peer (030 requires no sign-in record, 040
        requires IsDormant which needs one -- mutually exclusive; and within 040 the
        STALE_SIGNIN branch implies $clearlyActive, which suppresses the card), and
        260's BIZ_PURVIEW_* (261) always trails its own unconditional base rec (260).
    .OUTPUTS
        [string[]] -- tag names, uppercase, matching the CSV 'All Tags' spelling.
    #>
    [CmdletBinding()]
    param()
    return @('ONBOARDING_WATCH','ARCHIVE_STORAGE','WORKLOAD_DATA_RISK','TEAMS_TRIAL_TRANSITION','PBI_PPU_ACCESS_REVIEW')
}

function Get-LoaPrimaryTag {
    <#
    .SYNOPSIS
        SINGLE SOURCE OF TRUTH for deriving a CSV row's primary (winning) tag from its
        raw 'All Tags' cell. Consumed by modules/ExcelWriter.psm1's Assessments pivot
        and M365-Heatmap.ps1's tile-savings gate (its inline JS twin mirrors this in
        routeOf(), fed by the same injected data -- see that file).
    .DESCRIPTION
        'All Tags' lists a user's fired tags in EMISSION order (scenario file order),
        which is a proxy for Priority order -- the primary category is the lowest-rec-
        Priority finding. The proxy breaks for tags in the deferred highest-priority
        group (Get-LoaNeverPrimaryWithPeersTags), skipped below, AND for any rec-level
        Priority override that parks a tag above a LATER file's tag (150 emits DATA_GAP
        at 282 before 176 emits PBI_SHELFWARE at 176; Codex on PR #402): those can appear
        first while a later ordinary tag genuinely owns the primary slot. A caller that
        has the row's 'Assessment Category' passes it as -Category and gets the exact
        winner (see the parameter); the order proxy is the fallback. Taking 'All Tags'[0]
        verbatim then classified the row under a tag that is provably NOT its primary --
        and because those tags route 'info', a route gate keyed on the result blanked
        real, EARNED savings that belonged to the row's actual primary finding (cubic PR #114 P1;
        reproduced end-to-end: a 30-59-day-old never-signed-in account holding a suite
        plus a suite-covered standalone yields 'ONBOARDING_WATCH; DUPLICATE', primary
        category 'Duplicate Coverage', EUR 271.80 earned -- and hidden).

        Deliberately NOT keyed on the 'Savings Breakdown' column (the reviewer's
        suggested fix, "use the actual earning tag"): that answers "did ANY tag on this
        row earn money", not "did the row's PRIMARY finding earn it". Applying it would
        credit 'STALE_SIGNIN; INACTIVE_ADDON' (breakdown INACTIVE_ADDON=27.72) to the
        Stale Sign-In category -- precisely the defect PR #114 exists to remove. Only a
        Priority-derived signal separates the two cases, so that is what this uses; it
        reads nothing but 'All Tags', so a legacy CSV predating 'Savings Breakdown'
        behaves identically.
    .PARAMETER AllTags
        The raw 'All Tags' cell value (semicolon-separated, emission order). Empty,
        whitespace-only, $null and single-tag values are all safe.
    .PARAMETER Category
        Optional: the row's 'Assessment Category'. The row's category is its WINNING rec's
        category by construction, so the first emitted tag whose CategoryMap categories
        contain it IS the primary, whatever the emission order. Two tags of that category
        on one row (020's SHARED_MAILBOX beside 010's SHARED_MAILBOX_HOLD) keep emission
        order, the winner rule's own tie-break. Blank, or matched by no tag (a legacy CSV
        whose category names have since changed), falls through to the order proxy.
    .OUTPUTS
        [string] -- the primary tag, or '' when the row carries no usable tag. Never $null.
    #>
    [CmdletBinding()]
    param(
        [Parameter()][AllowNull()][AllowEmptyString()][string]$AllTags,
        [Parameter()][AllowNull()][AllowEmptyString()][string]$Category
    )

    # Filtered split (drops empty/whitespace-only segments -- a stray leading ';' left a
    # blank first segment that fell through to callers' fail-open 'savings' default even
    # though a real tag followed it) then trimmed.
    $tags = @("$AllTags" -split '\s*;\s*' | ForEach-Object { "$_".Trim() } | Where-Object { $_ })
    if ($tags.Count -eq 0) { return '' }

    # The row's own category names the winner exactly (see .PARAMETER Category); the map is built once per session.
    if (-not [string]::IsNullOrWhiteSpace($Category)) {
        if (-not $script:_loaCategoryMapCache) { $script:_loaCategoryMapCache = (Get-LoaTagDisplay).CategoryMap }
        $wanted = $Category.Trim()
        foreach ($t in $tags) {
            if ($script:_loaCategoryMapCache.ContainsKey($t) -and (@($script:_loaCategoryMapCache[$t]) -contains $wanted)) { return $t }
        }
    }

    # Skip deferred-group leading tags -- but ONLY while an ordinary peer remains. When all
    # tags belong to the group, priority ties preserve first emission, so the fallback below
    # returns the genuine primary (including a lone Archive Storage or Onboarding Watch row).
    $neverPrimary = @(Get-LoaNeverPrimaryWithPeersTags)
    foreach ($t in $tags) {
        if ($neverPrimary -notcontains $t) { return $t }
    }
    return $tags[0]
}

# Order report copies only. Never change which package earned a saving, the
# user/tag association, or the order of steps, prerequisites and findings.
function Get-LoaOrderedReportPlan {
    param([Parameter(Mandatory)][hashtable]$Plan, [switch]$ForMatching)

    # A reviewed archive may already have been re-ordered by display title.
    # Align it with the original by the underlying action before checking the
    # package signature and copying wording. Never pair packages by rank alone.
    $title = { if (!$ForMatching -and $_.Display.Title) { $_.Display.Title } else { $_.Action } }
    $tags = { (@($_.Tags | Sort-Object -Culture en-US -CaseSensitive) -join '|') }
    $savingsOrder = @(@{Expression='SavingsEUR';Descending=$true}, $title, 'Action', $tags)
    $coverageOrder = @(@{Expression='ComplianceCostEUR';Descending=$true}, $title, 'Action', $tags)
    $view = $Plan.Clone()
    $view.Phases = @(foreach ($phase in $Plan.Phases) {
        $copy = $phase.PSObject.Copy()
        $copy.Packages = @($phase.Packages | Sort-Object -Stable -Culture en-US -CaseSensitive -Property $savingsOrder)
        $copy
    })
    $view.ComplianceLane = @($Plan.ComplianceLane | Sort-Object -Stable -Culture en-US -CaseSensitive -Property $coverageOrder)
    $view.Unplanned = @($Plan.Unplanned | Sort-Object -Stable -Culture en-US -CaseSensitive -Property @{Expression='SavingsEUR';Descending=$true},Tag)
    $view
}

function Set-LoaDeadlineLabels {
    param($Plan, [datetime]$AuditDate)
    $AuditDate = $AuditDate.Date
    foreach ($phase in $plan.Phases) {
        foreach ($package in $phase.Packages) {
            if (!$package.DeadlineDate) { continue }
            $deadline = [datetime]::MinValue
            $label = 'Check renewal date with procurement'
            if ([datetime]::TryParseExact($package.DeadlineDate, [string[]]@('dd/MM/yyyy','yyyy-MM-dd'),
                    [cultureinfo]::InvariantCulture, [Globalization.DateTimeStyles]::None, [ref]$deadline)) {
                $day = $deadline.ToString('dd MMM yyyy', [cultureinfo]::InvariantCulture)
                $label = if ($deadline -lt $auditDate) { "Recorded deadline passed · $day" }
                         elseif ($deadline -eq $auditDate) { "Deadline on audit date · $day" }
                         else { "Request seat reductions before $day" }
            }
            $package | Add-Member NoteProperty DeadlineLabel $label -Force
        }
    }
}

function Get-LoaReportAuditDate {
    param([Parameter(Mandatory)][string]$ReportCsv)
    # A copied or regenerated CSV can have a much newer modification time.
    $name = [IO.Path]::GetFileName($ReportCsv)
    $date = [datetime]::MinValue
    if ($name -match '_(\d{8})_\d{6}\.csv$' -and
        [datetime]::TryParseExact($Matches[1], 'yyyyMMdd', [cultureinfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::None, [ref]$date)) {
        return $date
    }
    return (Get-Item -LiteralPath $ReportCsv).LastWriteTime.Date
}

function Get-LoaAssessmentStyles {
    # The heatmap's assessment card is also used in remediation user details.
    @'
.modal-field{margin-bottom:14px}
.modal-field .mf-label{font-size:11px;text-transform:uppercase;letter-spacing:.5px;color:var(--text-dim);margin-bottom:3px;font-weight:600}
.modal-field .mf-value{font-size:13px;color:var(--text-primary);line-height:1.5}
.modal-rec{background:var(--navy-surface);border:1px solid var(--navy-border);border-radius:8px;padding:14px;font-size:13px;line-height:1.6;color:var(--text-secondary);white-space:pre-wrap;word-break:break-word}
.modal-rec p{margin:0 0 12px}
.assessment-summary{line-height:1.55;white-space:normal;overflow-wrap:anywhere;margin-bottom:10px}
.assessment-summary p{margin:0 0 8px}
.assessment-summary p:first-child{font-weight:600;color:var(--text-primary)}
.assessment-summary ul{padding-left:18px;margin:6px 0 10px;list-style:disc}
.assessment-summary li{margin:0 0 5px}
.assessment-summary li::marker{color:var(--p-teal)}
.assessment-summary .assessment-estimate{border-top:1px solid var(--navy-border);padding-top:8px}
.assessment-summary strong{color:var(--text-primary);white-space:nowrap}
.modal-rec summary{cursor:pointer;color:var(--p-teal);font-weight:600;padding:6px 0}
.modal-rec details[open] summary{margin-bottom:8px}
.modal-rec details{cursor:auto}
'@
}

function Get-LoaAssessmentSummaryScript {
    # Embedded in both standalone HTML reports. Preserve authored paragraph boundaries,
    # sentence order and qualifiers. Never interpret customer text as markup.
    @'
function formatSupportingFindings(summary, tags, cards) {
  // Secondary Copilot activity is context, so it has no separate card.
  const count = tags.filter((t, i) => i === 0 || t !== 'COPILOT_ACTIVE').length;
  return formatAssessmentSummary(summary) + '<details><summary>Supporting findings (' + count + ')</summary>' + cards + '</details>';
}
function formatAssessmentField(body) {
  return '<div class="modal-field"><div class="mf-label">Assessments</div>'
    + '<div class="modal-rec" style="margin-top:6px">' + body + '</div></div>';
}
function formatAssessmentAmounts(value) {
  // Current summaries use invariant N2. Archived detail cards can use decimal commas.
  // Match a complete price, never a partial thousands group. Keep monthly rates precise.
  return value.replace(/€(\d{1,3}(?:[.,\u00a0\u202f]\d{3})+|\d+)[.,](\d{2})(?!\d|[.,]\d)/g,
    (price, units, cents, offset, source) => {
      if (/^\s*(?:\/\s*mo|(?:per|a|each) month|monthly)/i.test(source.slice(offset + price.length)) ||
          /\bmonthly (?:cost|price|rate)(?: is|:)?\s*$/i.test(source.slice(0, offset))) return price;
      const amount = Number(units.replace(/\D/g, '') + '.' + cents);
      return '€' + amount.toLocaleString('en-GB', {maximumFractionDigits:0});
    });
}
function formatAssessmentSummary(summary) {
  function text(s) {
    return escHtml(formatAssessmentAmounts(s)).replace(/€\d+(?:[.,]\d+)*/g, '<strong>$&</strong>');
  }
  const blocks = [];
  for (const paragraph of summary.split(/\r?\n\s*\r?\n/)) {
    const sentences = paragraph.trim().split(/(?<=[.!?])\s+(?=[A-Z0-9])/);
    if (!sentences[0]) continue;
    blocks.push('<p>' + text(sentences.shift()) + '</p>');
    let points = [];
    function flush() {
      if (points.length > 1) blocks.push('<ul>' + points.map(s => '<li>' + text(s) + '</li>').join(' ') + '</ul>');
      else if (points.length) blocks.push('<p>' + text(points[0]) + '</p>');
      points = [];
    }
    for (const s of sentences) {
      // Separate the authored financial conclusion, keeping excluded comparisons
      // and conditions in their original context. Never infer savings from a price.
      if (/^(?:The €[\d,.]+ annual estimate\b|The (?:conditional )?annual estimate is\b|The selected alternative could save\b|Estimated annual coverage cost is\b|No savings are included\.)/.test(s)) {
        flush();
        blocks.push('<p class="assessment-estimate">' + text(s) + '</p>');
      } else {
        points.push(s);
      }
    }
    flush();
  }
  return '<div class="assessment-summary">' + blocks.join(' ') + '</div>';
}
'@
}

Export-ModuleMember -Function Get-LoaOrderedReportPlan, Set-LoaDeadlineLabels, Get-LoaReportAuditDate, Get-LoaAssessmentStyles, Get-LoaAssessmentSummaryScript, Get-LoaTagDisplay, Get-LoaNeverPrimaryWithPeersTags, Get-LoaPrimaryTag
