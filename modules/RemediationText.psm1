# Aggregate copy only. Never inspect user recommendations or infer an action from its value.
$script:templates = @{
    OVERLAPPING = @{
        Title = 'Check direct license assignments'
        Lead = 'Compare the services enabled by the direct and group assignments.'
        Action = 'Remove the direct assignment only if the group keeps every required service enabled. This simplifies administration without reducing license spend.'
        Verify = 'Verify access through the group.'
        Question = 'Does any service depend on the direct assignment?'
    }
    GUEST_REVIEW = @{
        Title = 'Review guest licenses'
        Lead = 'Ask the sponsor which services the guest still needs.'
        Action = 'Check activity and paid dependencies, including Power Platform, mail and calling. Release only licenses the guest can do without.'
        Verify = 'Verify that shared access and required calls still work.'
    }
    DISABLED_ACCOUNT = @{
        Title = 'Review licenses on disabled accounts'
        Lead = 'Confirm the account can be retired and check current retention requirements.'
        Action = 'Release licenses only after the records owner confirms that no hold or retention requirement applies.'
        Verify = 'Record the approved change and verify the seats returned to the pool.'
    }
    DISABLED_ACCOUNT_REVIEW = @{
        Title = 'Check retention on disabled accounts'
        Lead = 'Keep the license while hold or retention status is uncertain or a restriction applies.'
        Action = 'Consider release only after the records owner clears this mailbox.'
        Verify = 'Document the evidence and any approved release.'
    }
    DISABLED_SHARED_MAILBOX = @{
        Title = 'Check disabled shared mailbox coverage'
        Lead = 'Keep the shared mailbox and any required Defender protection.'
        Action = 'Arrange separate protection first if needed. Release the paid license only below 50 GB with no active archive, hold or retention requirement.'
        Verify = 'Verify delegate access and mail protection.'
    }
    SHARED_MAILBOX = @{
        Title = 'Review shared mailbox licenses'
        Lead = 'Check size, archive, hold, retention and Defender for Office 365 requirements before any release.'
        Action = 'If mail protection depends on this license, arrange replacement coverage or obtain policy owner approval for reduced protection before release. Consider release only below 50 GB with no archive, hold or retention dependency.'
        Verify = 'Verify delegate access and the agreed mail protection.'
    }
    SHARED_MAILBOX_RETAIN = @{
        Title = 'Keep the shared mailbox license'
        Lead = 'Keep the license while mailbox size, archive or retention needs could prevent removal.'
        Action = 'Check the size, archive and hold status with the records owner.'
        Verify = 'Reassess at the next audit if the reason for keeping it has changed.'
    }
    SHARED_MBX_CANDIDATE = @{
        Title = 'Review shared mailbox conversion'
        Lead = 'Check holds and retention manually and confirm Defender for Office 365 requirements before conversion.'
        Action = 'If cleared and under 50 GB, convert the mailbox and assign the agreed delegates. If protection depends on this license, arrange replacement coverage or obtain policy owner approval for reduced protection before release.'
        Verify = 'Test delegate access and the agreed mail protection before releasing the license.'
    }
    NON_HUMAN_PREMIUM = @{
        Title = 'Review Exchange Online Plan 2 for resource accounts'
        Lead = 'The full estimate assumes all other paid licenses can also be removed.'
        Action = 'Consider Exchange Online Plan 2 only if it covers the mailbox and archive requirements. Keep every other license still needed.'
        Verify = 'Test the mailbox, archive and dependent services.'
    }
    ROOM_EQUIPMENT = @{
        Title = 'Check room and equipment services'
        Lead = 'Review related changes together, including mailbox holds, archives and calling.'
        Action = 'Remove a non-room license only if all required services will continue.'
        Verify = 'Test booking and any required calls.'
    }
    DUPLICATE = @{
        Title = 'Check suite coverage'
        Lead = 'Confirm the covering suite will stay assigned and required services are enabled.'
        Action = 'Remove the separate license only if the retained suite provides every required service.'
        Verify = 'Verify access through the retained suite.'
    }
    DUPLICATE_REVIEW = @{
        Title = 'Check possible duplicates'
        Lead = 'Keep the unrecognized license until coverage is confirmed.'
        Action = 'Compare its services with those enabled in the suite that will remain. Remove only a verified duplicate.'
        Verify = 'Test access to each affected service.'
    }
    VIRAL_CLEANUP = @{
        Title = 'Review trial and self-service licenses'
        Lead = 'Compare each trial or self-service license with the paid suite.'
        Action = 'Remove only redundant assignments to reduce provisioning conflicts.'
        Verify = 'Check provisioning and access through the suite.'
        Question = 'Which services would remain enabled?'
    }
    NEVER_SIGNED_IN = @{
        Title = 'Review accounts without a sign-in record'
        Lead = 'Missing sign-in history alone cannot rule out planned use.'
        Action = 'Check start dates with HR. Release or reassign a license only if no planned use, hold or retention requirement remains.'
        Verify = 'Record the clearance and confirm the seat is available.'
    }
    ONBOARDING_WATCH = @{
        Title = 'Check onboarding progress'
        Lead = 'Keep the license during onboarding.'
        Action = 'Ask the owner about setup, delegated access and shared use. Check account age and available activity in the assessment.'
        Verify = 'Reassess once the account passes 60 days.'
    }
    DORMANT = @{
        Title = 'Review inactive accounts'
        Lead = 'Ask HR or the manager about leave, seasonal work and departure.'
        Action = 'Consider offboarding or release only if the owner confirms the license is unnecessary and no hold or retention restriction applies.'
        Verify = 'Check the approved change against the account record.'
    }
    DORMANT_ADMIN = @{
        Title = 'Review administrator access'
        Lead = 'Ask security whether the account supports emergency access or a service.'
        Action = 'Check holds and retention. Seek separate approval for any unnecessary role removal or license reassignment.'
        Verify = 'Document each decision and verify emergency access.'
    }
    STALE_SIGNIN = @{
        Title = 'Review activity without a recent sign-in'
        Lead = 'Check whether delegation or background synchronization explains the activity.'
        Action = 'Keep the current license until the owner confirms which services are needed. Then consider a smaller plan.'
        Verify = 'Verify that the access route still works.'
    }
    NO_ACTIVITY = @{
        Title = 'Review accounts with no recorded activity'
        Lead = 'Ask the manager about work outside the reports, including Power Platform and Copilot on the web.'
        Action = 'Check holds and retention manually. Keep the license until usage and preservation needs are resolved, then consider a smaller plan or release.'
        Verify = 'Confirm continued access to any required services and records.'
    }
    BACKGROUND_SYNC = @{
        Title = 'Check devices with background activity'
        Lead = 'Ask the user whether the device is still needed.'
        Action = 'If retired, confirm the account has no remaining license needs before releasing the seat and decommissioning the device.'
        Verify = 'Verify device cleanup and seat availability.'
    }
    AUTOMATION_ACCOUNT = @{
        Title = 'Confirm who uses the account'
        Lead = 'Identify the owner and check whether a person, device or process uses the account.'
        Action = 'For automation, check holds and retention and test a managed identity or app registration. Release the license only after the process works without it.'
        Verify = 'Verify a complete scheduled run.'
    }
    NEVER_ACTIVATED = @{
        Title = 'Check desktop app requirements'
        Lead = 'Ask about Office on a Cloud PC, Citrix or another remote desktop.'
        Action = 'For web-only work, assess whether E1 or Business Basic covers all tasks.'
        Verify = 'Verify app access through the actual working environment.'
    }
    STALE_ACTIVATION = @{
        Title = 'Check older Office installations'
        Lead = 'Ask the user which devices are still in use.'
        Action = 'Deactivate only installations the user no longer needs.'
        Verify = 'If desktop use remains at zero, review whether a smaller plan fits.'
    }
    CPC_DORMANT = @{
        Title = 'Review Cloud PC retirement'
        Lead = 'Ask the user whether the Cloud PC is still needed and preserve required files and settings.'
        Action = 'If retirement is approved, deprovision the Cloud PC before releasing the license.'
        Verify = 'Verify file access and seat availability.'
    }
    CPC_NEVER_SIGNED_IN = @{
        Title = 'Review Cloud PCs without a sign-in record'
        Lead = 'Ask the user or manager about upcoming work.'
        Action = 'Preserve required files. If retirement is approved, deprovision the Cloud PC in Windows 365 before releasing its license.'
        Verify = 'Verify retirement in Windows 365.'
    }
    CPC_LOW_USAGE = @{
        Title = 'Review Cloud PC capacity'
        Lead = 'Review recorded hours and peak demand with the user.'
        Action = 'Keep the current capacity if needed. Otherwise consider a smaller Cloud PC or approved retirement if no longer needed.'
        Verify = 'Check performance or confirm retirement with the owner.'
    }
    COPILOT_WATCHLIST = @{
        Title = 'Review Copilot adoption'
        Lead = 'This adoption review includes no savings.'
        Action = 'Discuss the use case with the user and offer training if appropriate. Otherwise consider reassigning the seat.'
        Verify = 'Check adoption again with the owner.'
    }
    UNASSIGNED_POOL = @{
        Title = 'Review unused licenses at renewal'
        Lead = 'Reserve seats for onboarding and reuse available seats before buying more.'
        Action = 'Confirm the deadline with procurement and request a reduction only for seats that will still be unused at renewal.'
        Verify = 'Check renewed quantities against the approved request.'
        Question = 'How many seats will still be needed at renewal?'
    }
    INACTIVE_ADDON = @{
        Title = 'Review add-on usage'
        Lead = 'Ask about current and upcoming work with the add-on listed for each account.'
        Action = 'Consider release only if reporting covers that work and no current or planned use remains.'
        Verify = 'Verify the intended assignment was removed.'
    }
    BIZ_DOWNGRADE = @{
        Title = 'Compare Business Standard and Basic'
        Lead = 'Check web and mobile usage and any desktop Office needs.'
        Action = 'Consider Business Basic only if no desktop apps are required and it covers the remaining work.'
        Verify = 'Test mail and web apps.'
    }
    BIZ_PREMIUM_WASTE = @{
        Title = 'Review Business Premium protection'
        Lead = 'Ask about current and planned Intune, Defender for Business and Conditional Access needs.'
        Action = 'Check available seats. Consider Business Standard only if required protection and device management will continue.'
        Verify = 'Verify mail, apps and security coverage.'
    }
    E3_TO_E1 = @{
        Title = 'Compare E3 and E1'
        Lead = 'Confirm the mailbox is under 50 GB and desktop Office is unnecessary.'
        Action = 'Consider E1 only if all required services remain covered.'
        Verify = 'Verify mail and OneDrive access.'
    }
    EXO_ONLY_DOWNGRADE = @{
        Title = 'Check whether Exchange alone is sufficient'
        Lead = 'Check Teams, desktop apps, SharePoint and OneDrive needs.'
        Action = 'For email-only accounts, compare Exchange Plans 1 and 2 against archive, hold and security needs. Keep the suite if coverage would be lost.'
        Verify = 'Verify mailbox access and protection.'
    }
    EXO_KIOSK = @{
        Title = 'Review Exchange Kiosk coverage'
        Lead = 'Verify web-only mail access, mailbox size below 2 GB and required archive coverage.'
        Action = 'If a retained license includes Exchange Kiosk, enable that service if disabled as part of replacing Plan 1. Otherwise assess a switch to Kiosk.'
        Verify = 'Test webmail and any required archive access.'
    }
    LEGACY_SERVICE = @{
        Title = 'Review service mailbox connections'
        Lead = 'Identify the system and protocol that use this mailbox.'
        Action = 'Check size and archive needs before considering Kiosk or Plan 1. Review modern authentication separately.'
        Verify = 'Test the connection before changing the license.'
    }
    FRONTLINE = @{
        Title = 'Check Frontline eligibility'
        Lead = 'Confirm eligibility, storage requirements and desktop app needs.'
        Action = 'Compare F1 and F3 against actual tasks. Consider a switch only if all required services remain available.'
        Verify = 'Monitor access during the first month.'
    }
    FRONTLINE_DOWNGRADE = @{
        Title = 'Compare E1 or Basic with Frontline'
        Lead = 'Confirm web and mobile use only, mailbox and OneDrive below 2 GB each and no active archive, hold or retention requirement.'
        Action = 'Review F3 first. Consider F1 only if the user needs no mailbox and meets the other conditions.'
        Verify = 'Verify storage and app access.'
    }
    FRONTLINE_RESCUE = @{
        Title = 'Check archive coverage on E1 or Business Basic'
        Lead = 'Confirm the archive is needed, under 50 GB and fits the proposed plan.'
        Action = 'Check desktop apps and security requirements before considering E1 or Business Basic. The estimate already includes required compliance add-ons.'
        Verify = 'Verify archive access and protection.'
    }
    TEAMS_UNBUNDLING = @{
        Title = 'Review a suite without Teams'
        Lead = 'Ask about Teams access through other accounts and devices.'
        Action = 'If Teams is unnecessary here, confirm the matching suite without Teams is available under the agreement before switching.'
        Verify = 'Verify access to remaining services.'
    }
    SUITE_INVERSION = @{
        Title = 'Compare E3 plus add-ons with E5'
        Lead = 'Confirm add-on usage and contract pricing.'
        Action = 'If the switch is approved, verify E5 provides the required services before retiring any covered add-ons.'
        Verify = 'Check access and retain uncovered licenses.'
    }
    BIZ_PREMIUM_INVERSION = @{
        Title = 'Compare Business Standard plus add-ons with Business Premium'
        Lead = 'Check seat availability and the add-ons each account uses.'
        Action = 'If switching to Business Premium, remove only add-ons it replaces. Retain all other add-ons named in the assessment and include their costs in the comparison.'
        Verify = 'Verify remaining coverage and assignments.'
    }
    PBI_OVERLAP = @{
        Title = 'Review Power BI Pro and Premium Per User'
        Lead = 'Identify who assigned both licenses and coordinate any group change with its owner.'
        Action = 'Depending on existing coverage, consider the Premium Per User add-on or remove only a redundant Pro license.'
        Verify = 'Verify workspace access and group assignments.'
    }
    PBI_SHELFWARE = @{
        Title = 'Review Power BI Pro usage'
        Lead = 'Ask the workspace administrator about viewing and publishing outside the reporting period.'
        Action = 'If access is unnecessary, remove the direct Pro assignment or ask the group owner to update the assignment.'
        Verify = 'Verify the resulting workspace permissions.'
    }
    PBI_VIEWER_BLOCKED = @{
        Title = 'Keep paid Power BI coverage'
        Lead = 'Keep the paid license while required content remains outside eligible capacity.'
        Action = 'Consider Fabric (Free) only after confirming the viewed workspaces and data models are on qualifying F64+ or Premium P capacity.'
        Verify = 'Test viewer access before releasing the paid license.'
    }
    PBI_UNLICENSED_CONSUMER = @{
        Title = 'Review Power BI access'
        Lead = 'Check the workspaces and required license listed for each account.'
        Action = 'For required access, review Pro or Premium Per User as indicated. For viewers, consider moving content and models to eligible F64+ or Premium P capacity for Fabric (Free). Remove access only when unnecessary.'
        Verify = 'Test access to each required report.'
    }
    CA_COMPLIANCE = @{
        Title = 'Review Conditional Access coverage'
        Lead = 'Ask the policy owner whether Conditional Access must apply.'
        Action = 'If required, review Entra ID P1 coverage. Consider exclusion only if the owner accepts the loss of that policy''s enforcement.'
        Verify = 'Verify effective sign-in policies.'
    }
    MDO_COMPLIANCE = @{
        Title = 'Review Defender for Office 365 coverage'
        Lead = 'Confirm which mail protections the policy owner requires.'
        Action = 'Review Plan 1 coverage or, with approval, limit Safe Links, Safe Attachments and anti-phishing to entitled groups or use explicit exclusions.'
        Verify = 'Document lost protections and confirm baseline Exchange Online Protection remains.'
    }
    CA_MDO_COMBINED = @{
        Title = 'Review sign-in and mail protection separately'
        Lead = 'The policy owners must confirm both protection requirements.'
        Action = 'For sign-ins, review Entra ID P1 or obtain approval for loss of Conditional Access enforcement. For mail, review Defender for Office 365 Plan 1 or agree which protections may be removed. Scope each policy set to entitled groups or approved explicit exclusions.'
        Verify = 'Verify effective sign-in policies, Safe Links, Safe Attachments, anti-phishing and remaining baseline mail filtering.'
    }
    RISK_CA_COMPLIANCE = @{
        Title = 'Review risk-based Conditional Access'
        Lead = 'Ask whether risk-based conditions must apply.'
        Action = 'Review Entra ID P2 if needed. Change risk conditions only with policy owner approval for the resulting change in protection.'
        Verify = 'Verify the resulting risk policies.'
    }
    PIM_COMPLIANCE = @{
        Title = 'Review privileged role eligibility'
        Lead = 'Ask role owners who still needs eligibility through Privileged Identity Management.'
        Action = 'Check Entra ID P2 for those who need it. Remove eligibility only if the role owner confirms it is unnecessary.'
        Verify = 'Verify eligibility for each retained role.'
    }
    TEAMS_PHONE_RIGHTSIZE = @{
        Title = 'Review Teams Phone requirements'
        Lead = 'Confirm device type and preserve required outbound calling.'
        Action = 'For shared or resource mailboxes, review Teams Shared Devices. Do not use it on Teams Rooms hardware. For devices needing calls, review Rooms Basic or Pro with suitable calling connectivity. A booking-only resource may need no phone license.'
        Verify = 'Test booking and required inbound and outbound calling.'
    }
    CALLING_PLAN_SHELFWARE = @{
        Title = 'Review calling plans'
        Lead = 'Check the public telephone network (PSTN) call log. If unavailable, zero Teams calls alone cannot confirm the plan is unused.'
        Action = 'Verify other routes and planned calling needs before considering removal of the Microsoft Calling Plan add-on.'
        Verify = 'Test required calling routes.'
    }
    PBI_PPU_UNRESOLVED = @{
        Title = 'Identify Power BI workspace types'
        Lead = 'Keep the current license while workspace types are unknown. The activity log supplied IDs only.'
        Action = 'Ask the Power BI administrator to identify the workspaces and check capacity settings in the admin portal.'
        Verify = 'Review the license or rerun the assessment after classification.'
    }
    INACTIVE_HOLD = @{
        Title = 'Check inactive mailbox requirements'
        Lead = 'Do not delete the account without legal approval, a qualifying subscription and a hold confirmed active immediately before deletion. Without an active hold, deletion risks permanent data loss.'
        Action = 'Follow the approved inactive mailbox procedure only while the confirmed hold is active.'
        Verify = 'Verify the inactive mailbox in Purview or Exchange before releasing the license.'
    }
    PBI_VIEWER_FREE = @{
        Title = 'Check eligibility for Fabric (Free)'
        Lead = 'Confirm viewing only, with no publishing, editing or sharing.'
        Action = 'Check that each report and its underlying data model will stay on eligible F64+ or Premium P capacity.'
        Verify = 'Verify viewing access with Fabric (Free) before releasing Pro.'
    }
    TEAMS_ROOMS_BASIC = @{
        Title = 'Review Teams Rooms Basic eligibility'
        Lead = 'Check certified hardware, available Basic slots and required Pro features.'
        Action = 'If approved, assign Basic to the selected rooms and release Pro at renewal only if requirements are met.'
        Verify = 'Test meetings and required calls.'
        Question = 'Do the selected rooms need any Pro features?'
    }
    ARCHIVE_WASTE = @{
        Title = 'Check archive add-ons'
        Lead = 'Confirm retained Plan 2 archive rights cover each archive and hold.'
        Action = 'Release the Exchange Online Archiving add-on only where those rights remain enabled.'
        Verify = 'Check archive access and preservation.'
    }
    ENTRA_SUITE_OVERLAP = @{
        Title = 'Review Entra licensing'
        Lead = 'Verify Governance coverage and active Entra assignments.'
        Action = 'Remove a redundant Governance add-on only if the retained Entra Suite covers it.'
        Verify = 'Check governance access.'
    }
    ENTRA_BUNDLE = @{
        Title = 'Review Entra licensing'
        Lead = 'Compare the assigned P2 and Governance licenses with Entra Suite.'
        Action = 'Consider consolidating P2 and Governance only after confirming equivalent Entra Suite coverage.'
        Verify = 'Verify identity and governance services.'
    }
    FRANKENSTEIN = @{
        Title = 'Review stacked licenses'
        Lead = 'Compare each stack of add-ons with the proposed suite.'
        Action = 'Consider consolidation only where the suite provides the required services. Retain uncovered add-ons.'
        Verify = 'Verify access to the services listed in the assessment.'
    }
    DEFENDER_OVERLAP = @{
        Title = 'Check Defender add-ons'
        Lead = 'Check which Defender services remain enabled under E5.'
        Action = 'Release only add-ons fully covered by a retained E5 entitlement.'
        Verify = 'Verify effective protection.'
    }
    PBI_PRO_WASTE = @{
        Title = 'Review standalone Power BI Pro'
        Lead = 'Confirm the retained E5 assignment enables Power BI Pro.'
        Action = 'Only then consider releasing standalone Pro.'
        Verify = 'Test Power BI access.'
    }
    VISIO_SEEDED = @{
        Title = 'Review Visio Plan 1'
        Lead = 'Confirm the user needs only the included Visio web app.'
        Action = 'Release Plan 1 only if the retained web entitlement covers all tasks.'
        Verify = 'Test diagram access.'
    }
    INTUNE_SUITE_OVERLAP = @{
        Title = 'Review Intune Suite coverage'
        Lead = 'Check Tunnel for MAM and each required management feature.'
        Action = 'Consider removing the add-on only if Tunnel for MAM is unnecessary and retained E5 covers all required services.'
        Verify = 'Verify Intune Plan 2, Remote Help, Advanced Analytics, EPM, Cloud PKI and Enterprise Application Management as applicable.'
    }
    OVER_LICENSED_ARCHIVE = @{
        Title = 'Check archive requirements'
        Lead = 'Review archive and hold evidence with the records owner.'
        Action = 'Release unused Exchange Online Archiving only where retained rights are sufficient.'
        Verify = 'Verify access and preservation.'
    }
    PBI_PPU_SHELFWARE = @{
        Title = 'Review Premium Per User activity'
        Lead = 'Confirm reporting coverage with the workspace administrator.'
        Action = 'Release only the unused licenses named in the assessment, including any associated add-on and standalone Pro. Consider keeping Pro for occasional use.'
        Verify = 'Verify remaining Power BI access.'
    }
    PBI_PPU_TO_PRO = @{
        Title = 'Compare Premium Per User with Pro'
        Lead = 'Confirm workspace plans and Premium Per User dependencies with the administrator.'
        Action = 'If Pro suffices, assign Pro before releasing Premium Per User or remove just the add-on if Pro is already assigned.'
        Verify = 'Test report access and refresh.'
    }
    EXO_RIGHTSIZE = @{
        Title = 'Compare Exchange Plans 2 and 1'
        Lead = 'Check mailbox and archive capacity and preservation needs.'
        Action = 'Consider Plan 1 only with any required Archiving add-on retained.'
        Verify = 'Test mail and archive access.'
    }
    F3_TO_F1 = @{
        Title = 'Compare F3 and F1'
        Lead = 'Check delegates, forwarding and shared access.'
        Action = 'Consider F1 only if it meets requirements. Retain any separate mailbox license named in the assessment.'
        Verify = 'Test access and mail routing.'
    }
    ENTRA_P2_DOWNGRADE = @{
        Title = 'Check Entra ID P2 dependencies'
        Lead = 'Check risk policies and privileged role needs.'
        Action = 'Consider P1 only when no P2 features are required.'
        Verify = 'Verify resulting sign-in protection.'
    }
    WINDOWS_WASTE = @{
        Title = 'Review Windows licenses'
        Lead = 'Ask about current and planned Windows use.'
        Action = 'Consider releasing standalone Windows only if no device needs it.'
        Verify = 'Verify device entitlements.'
    }
    E5_VOICE = @{
        Title = 'Review E5 Audio Conferencing'
        Lead = 'The proposed change removes the Audio Conferencing entitlement for meeting dial-in and dial-out. Zero Teams calls alone cannot establish that it is unused.'
        Action = 'Check the PSTN call log. If it is incomplete or unavailable, verify usage with meeting owners. Consider the E5 variant without PSTN conferencing only if no current or planned meeting or calling needs depend on it.'
        Verify = 'Test meeting access and remaining calling routes.'
    }
    AUDIO_CONF_SHELFWARE = @{
        Title = 'Review audio conferencing'
        Lead = 'Check dial-in and dial-out needs with meeting owners.'
        Action = 'Consider the variant without PSTN conferencing only if unnecessary.'
        Verify = 'Verify meeting access.'
    }
    TEAMS_STANDALONE_SHELFWARE = @{
        Title = 'Review standalone Teams'
        Lead = 'Check Teams, mail, web apps, SharePoint and OneDrive use.'
        Action = 'Consider release only if none of these services depends on this license.'
        Verify = 'Test remaining collaboration access.'
    }
    COPILOT_RECLAIM = @{
        Title = 'Review Copilot reassignment'
        Lead = 'Ask whether training or upcoming work could support adoption.'
        Action = 'If no use is planned, consider reassignment to a waiting user.'
        Verify = 'Confirm the new assignment.'
    }
    FORWARDING_MAILBOX = @{
        Title = 'Check mailbox forwarding'
        Lead = 'Confirm the owner, forwarding destination and retention needs.'
        Action = 'Consider a mail contact for an external destination or an eligible shared mailbox.'
        Verify = 'Test forwarding before releasing any license.'
    }
    NON_HUMAN_ADDON = @{
        Title = 'Review resource add-ons'
        Lead = 'Confirm the account has no interactive user.'
        Action = 'Remove only add-ons unnecessary for the resource or process.'
        Verify = 'Test dependent services.'
    }
    INTUNE_DEVICE_STALE = @{
        Title = 'Check device retirement'
        Lead = 'Confirm device retirement in Intune.'
        Action = 'Only then release the per-device license and retire the stale record.'
        Verify = 'Verify the device inventory.'
    }
    INTUNE_DEVICE_NEVER_SYNCED = @{
        Title = 'Check incomplete enrollment'
        Lead = 'Confirm enrollment never completed.'
        Action = 'If the device no longer needs enrollment, release the per-device license and clean up its record.'
        Verify = 'Verify the enrollment inventory.'
    }
    EXO_SHELFWARE = @{
        Title = 'Review Exchange activity'
        Lead = 'Check holds, retention, archive status and actual use with the owner.'
        Action = 'Only if cleared and without an active archive, consider release or conversion to a shared mailbox under 50 GB.'
        Verify = 'Test any required delegate access before release.'
    }
    E1_TO_BASIC = @{
        Title = 'Compare E1 with Business Basic'
        Lead = 'Confirm web and mobile usage and available seats.'
        Action = 'Consider Business Basic if it covers remaining needs.'
        Verify = 'Verify mail and OneDrive access.'
    }
    E3_TO_BP = @{
        Title = 'Compare E3 with Business Premium'
        Lead = 'Check seat availability and user requirements.'
        Action = 'Consider Business Premium only if it preserves necessary services.'
        Verify = 'Verify apps and endpoint security.'
    }
    APPS_ARBITRAGE = @{
        Title = 'Compare Apps for Enterprise and Business'
        Lead = 'Check Enterprise-specific app requirements.'
        Action = 'Consider Apps for Business only if all dependencies are covered.'
        Verify = 'Test desktop apps.'
    }
    PSTN_RIGHTSIZE = @{
        Title = 'Review international calling needs'
        Lead = 'Verify international PSTN activity in the call log.'
        Action = 'If international calling is unnecessary, consider replacing the Domestic and International Calling Plan with the Domestic Calling Plan.'
        Verify = 'Test domestic calling.'
    }
    AI_ADDON_OVERLAP = @{
        Title = 'Review Teams Premium with Copilot'
        Lead = 'Check for Premium-only features.'
        Action = 'If none are needed, consider removing Teams Premium while retaining Copilot.'
        Verify = 'Verify Intelligent Recap access.'
    }
    BIZ_PURVIEW_WASTE = @{
        Title = 'Review Purview Suite for Business'
        Lead = 'Confirm both proactive and reactive compliance needs.'
        Action = 'Consider releasing the add-on only when neither depends on it.'
        Verify = 'Verify required controls with the compliance owner.'
    }
    DEFENDER_REVIEW = @{
        Title = 'Compare Defender coverage'
        Lead = 'Map each standalone add-on to the equivalent Defender Suite protection.'
        Action = 'If approved, activate the suite before retiring covered add-ons.'
        Verify = 'Check effective protection.'
    }
    BUNDLE = @{
        Title = 'Review Microsoft 365 consolidation'
        Lead = 'Confirm equivalent coverage and renewal terms.'
        Action = 'If approved at renewal, assign the bundle before retiring covered components.'
        Verify = 'Verify access and renewed quantities.'
    }
    BUNDLE_OPPORTUNITY = @{
        Title = 'Compare standalone plans with Business Standard'
        Lead = 'Check coverage and available seats.'
        Action = 'If approved, assign Business Standard before releasing equivalent standalone plans.'
        Verify = 'Test retained services.'
    }
    FRANKENSTEIN_BUNDLE = @{
        Title = 'Compare Business Basic plus Apps with Standard'
        Lead = 'Map each required app and service to Business Standard.'
        Action = 'If all are covered, assign Standard before retiring Basic and standalone Apps.'
        Verify = 'Verify desktop and online access.'
    }
    DEVICE_ACCOUNT = @{
        Title = 'Review policies for device accounts'
        Lead = 'Confirm required sign-in and mail protection separately.'
        Action = 'Use exclusion groups only if policy owners approve the loss of enforcement.'
        Verify = 'Document and verify the exception.'
    }
    COMPLIANCE_GAP = @{
        Title = 'Review licensing coverage'
        Lead = 'Confirm Conditional Access, Defender for Office and privileged role requirements separately.'
        Action = 'Review entitlement options or seek approval for the protection lost through any exclusion.'
        Verify = 'Check effective protection against approved scope.'
    }
    INTUNE_ENROLLMENT_GAP = @{
        Title = 'Review device enrollment coverage'
        Lead = 'Confirm whether the device must stay managed.'
        Action = 'Review Intune entitlement if needed. Remove enrollment only with approval for loss of management.'
        Verify = 'Verify the device state.'
    }
    FRONTLINE_COMPLIANCE = @{
        Title = 'Review Frontline desktop access'
        Lead = 'Check desktop Office needs and existing entitlements.'
        Action = 'Consider a desktop license if required or deactivate unneeded installations.'
        Verify = 'Check activations and app access.'
    }
    UNATTENDED_HUMAN_USE = @{
        Title = 'Review personal use of unattended licenses'
        Lead = 'Confirm which work a person performs.'
        Action = 'Review a standard user subscription for personal use. A dedicated automation identity is optional.'
        Verify = 'Check personal access and automation separately.'
    }
}
$script:templates.REDUNDANT_ARCHIVE = $script:templates.ARCHIVE_WASTE
$script:templates.BIZ_BASIC_REVIEW = $script:templates.BIZ_DOWNGRADE
$script:templates.FRANKENSTEIN_FRONTLINE = $script:templates.FRANKENSTEIN

function Get-LoaRemediationText {
    param(
        [Parameter(Mandatory)]$Package,
        [Parameter(Mandatory)][ValidateSet('Savings','Compliance')][string]$Track
    )
    $tags = @($Package.Tags | Sort-Object -Unique)
    $unit = if ($tags -contains 'UNASSIGNED_POOL') { 'license product' }
            elseif ($tags -contains 'TEAMS_ROOMS_BASIC') { 'room license' }
            else { 'account' }
    $evidence = $Package.DisplayEvidence
    $checks = [string[]]@($Package.Prerequisites)
    $question = [string]$Package.VerificationQuestion
    $templates = @($tags | ForEach-Object { $script:templates[$_] })
    $template = $templates[0]
    # Historical or unsupported variants retain the final instructions, including any
    # softened checks. Never reconstruct Exchange verification or pair attribution.
    if (!$template -or ($unit -eq 'account' -and $null -eq $evidence.ExchangeVerified) -or
        @($templates | Where-Object { !$_.Title -or $_.Title -ne $template.Title }).Count) {
        return [pscustomobject]@{
            Title = [string]$Package.Action
            Lead = 'Review the account requirements and confirm the prerequisites before any change.'
            Checks = $checks
            Question = $question
            Actions = [string[]]@($Package.Steps)
            Verify = 'Confirm the approved outcome with the owner.'
            ScopeUnit = $unit
            Status = 'Fallback'
        }
    }

    $lead = $template.Lead
    $actions = [string[]]@($templates.Action | Select-Object -Unique)
    $verify = $template.Verify
    if (!$question) { $question = [string]$template.Question }
    if ($checks.Count -eq 0) {
        # The catalogue has eleven empty checklists. Move the specific check here.
        $checks = @($lead)
        $lead = switch ($tags[0]) {
            OVERLAPPING { 'Keep the direct assignment if any required service depends on it.' }
            VIRAL_CLEANUP { 'Overlapping assignments can cause provisioning conflicts.' }
            CPC_NEVER_SIGNED_IN { 'Missing sign-in history alone cannot establish that the Cloud PC is unnecessary.' }
            STALE_ACTIVATION { 'A recorded installation may still be needed.' }
            ENTRA_BUNDLE { 'Review identity and governance needs before consolidation.' }
            ENTRA_SUITE_OVERLAP { 'Keep Governance until equivalent coverage is confirmed.' }
            DEFENDER_OVERLAP { 'Keep any protection that still depends on a separate license.' }
            PBI_PRO_WASTE { 'Keep Pro until equivalent access is confirmed.' }
            VISIO_SEEDED { 'Confirm the included web app can replace Plan 1.' }
            default { 'Keep archive coverage while any preservation requirement is unresolved.' }
        }
        if ($templates.Count -gt 1) { $checks = [string[]]@($templates.Lead | Select-Object -Unique) }
    }
    if ($tags -contains 'BIZ_BASIC_REVIEW') {
        $lead = 'Check desktop Office needs for each account. A review alone does not establish a saving.'
    }
    if ($tags -contains 'FRANKENSTEIN_FRONTLINE') {
        $lead = 'Compare each stack with the proposed suite, including any Frontline services still needed.'
    }
    if ($tags -contains 'DISABLED_ACCOUNT' -and $evidence.ExchangeVerified) {
        $lead = 'The audit found no hold or retention marker. Confirm the account can be retired and that this finding still applies.'
    }
    if ($evidence.ExchangeVerified -eq $false -and $tags[0] -in @(
        'DISABLED_ACCOUNT','SHARED_MBX_CANDIDATE','SHARED_MAILBOX','NEVER_SIGNED_IN','DORMANT','DORMANT_ADMIN',
        'NO_ACTIVITY','AUTOMATION_ACCOUNT','EXO_SHELFWARE','FRONTLINE_DOWNGRADE')) {
        $lead = 'The audit could not verify hold or retention status for every mailbox. Check each affected mailbox manually. Keep the license until the records owner confirms removal is safe. ' + $lead
    }
    if ($evidence.JointCount) {
        $n = $evidence.JointCount
        $who = if ($n -eq 1) { 'One room or equipment account has' } else { "$n room or equipment accounts have" }
        $lead = "$who two proposed removals. Check them together before removing either license."
        $joint = 'For those accounts, confirm that a license the account will retain provides every required service before removing either license.'
        $actions = if ($n -eq $Package.UserCount) { $joint } else { $joint; 'For other accounts, remove only a confirmed duplicate covered by the retained suite.' }
    }
    switch ($evidence.Pair) {
        TwoAction {
            $both, $own, $other = $evidence.Estimates
            $lead = "Each account has an estimated annual saving of EUR $both. This includes EUR $own for Teams Phone and EUR $other for moving from Entra ID P2 to P1. Count the total once."
            $checks += 'Confirm independently that no Entra ID P2 features are required.'
            $actions += 'Consider the separate move from Entra ID P2 to P1 only if all required identity features remain available.'
            $verify += ' Verify sign-in protection separately.'
        }
        Mixed { $lead = 'Some estimates include another change. Check each account assessment before relying on the package total.' }
        Fallback { $lead = 'This estimate includes more than the Teams Phone change. Check the account assessment before relying on the full estimate.' }
    }
    if ($Track -eq 'Compliance') { $verify += ' Keep any coverage costs separate from savings.' }
    [pscustomobject]@{
        Title = $template.Title
        Lead = $lead
        Checks = [string[]]$checks
        Question = $question
        Actions = [string[]]$actions
        Verify = $verify
        ScopeUnit = $unit
        Status = 'Reviewed'
    }
}

function Copy-LoaDisplayPackage {
    param($Package, $Track)
    $copy = $Package.PSObject.Copy()
    $copy.PSObject.Properties.Remove('DisplayEvidence')
    try {
        $text = Get-LoaRemediationText -Package $Package -Track $Track -ErrorAction Stop
        $copy | Add-Member NoteProperty Display $text
    } catch {
        Write-Warning 'Package wording unavailable. Showing the original instructions.'
    }
    $copy
}

function ConvertTo-LoaRemediationDisplayPlan {
    param([Parameter(Mandatory)][hashtable]$Plan)
    $view = $Plan.Clone()
    $view.AssessmentTextMode = 'Reviewed'
    $view.Phases = @(foreach ($phase in $Plan.Phases) {
        $copy = $phase.PSObject.Copy()
        $copy.Packages = @(foreach ($pkg in $phase.Packages) { Copy-LoaDisplayPackage $pkg Savings })
        $copy
    })
    $view.ComplianceLane = @(foreach ($pkg in $Plan.ComplianceLane) { Copy-LoaDisplayPackage $pkg Compliance })
    $view
}

Export-ModuleMember -Function Get-LoaRemediationText, ConvertTo-LoaRemediationDisplayPlan
