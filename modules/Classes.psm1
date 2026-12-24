# Classes.psm1 - Core type definitions for M365-LOA v0.8
# UserContext replaces 50+ loose per-user variables with a single typed object.
# Recommendation is the standard return type from scenario Evaluate blocks.

class Recommendation {
    [string]$Tag                              # e.g., 'DORMANT'
    [string]$Category                         # e.g., 'Dormant'
    [string]$Text                             # Human-readable description
    [decimal]$Savings                         # Annual savings (EUR)
    [decimal]$ComplianceCost                  # Compliance cost (EUR)
    [string]$Confidence                       # High/Medium/Review
    [int]$Tier                                # 1=removal, 2=right-sizing, 3=compliance
    [int]$Priority                            # For primary category selection (lower = wins)
    [hashtable]$Metadata = @{}                # Extensible bag for inter-scenario data (e.g., FlaggedSkus)
}

class UserContext {
    # â”€â”€ Identity â”€â”€
    [string]$UPN
    [string]$DisplayName
    [string]$Department
    [string]$UserType                         # Member/Guest
    [bool]$IsAccountEnabled
    [bool]$IsGuest
    [bool]$IsGuestWithLicense
    # Was this account INVITED from another organisation (Graph creationType = 'Invitation',
    # the B2B collaboration path)? True on that value only; false for an internal guest, a
    # member, and a row the collector could not read the property from (an older CSV, a
    # failed page) -- the INTERNAL reading is the conservative one for a removal claim,
    # because it keeps 125-GuestReview's mailbox replacement leg priced (the dearer
    # replacement), and unknown must never be what lets a saving through. Learn's fact
    # behind the field: a B2B external user cannot be issued a token for Exchange Online
    # even when licensed, so the GUEST can never open the mailbox such a licence provisions.
    # That says nothing about the mailbox being unused -- delivery, server-side forwarding
    # and an internal delegate need no such token -- so 125 drops the replacement plan only
    # where the mailbox is also idle, unheld, unarchived and forwarding nowhere.
    # Registered in Invoke-M365LOA.ps1's $_requiredCtxProps like every field since PR #125.
    [bool]$IsB2BInvitedGuest
    # The raw Graph externalUserState ('PendingAcceptance' / 'Accepted'), '' when absent --
    # carried for review, read by nothing that decides a figure.
    [string]$ExternalUserState = ''

    # â”€â”€ Account classification â”€â”€
    [bool]$IsSharedMailbox
    [bool]$IsRoomOrEquipment
    [bool]$IsPhoneResource
    [bool]$IsAdmin
    [bool]$IsLowPrivAdmin
    [string]$AdminRoles                       # Raw role names (comma-joined)
    [string]$AdminRolesDisplay                # Filtered for display (no GUIDs)
    [string]$AdminPrivilegeLevel              # High/Low/''

    # â”€â”€ License state â”€â”€
    [bool]$IsLicensed
    [string]$AssignedSkus                     # Raw semicolon-joined SKU part numbers
    [string]$LicenseFriendly                  # Friendly name version
    [string[]]$SkuList                        # Parsed array of SKU part numbers
    [System.Collections.Generic.HashSet[string]]$EffectiveSkuSet  # Service-plan-level entitlements
    # MonthlyCost / AnnualCost are the ASSESSABLE cost: the price of every held part number except a
    # tenant-level subscription (Test-SkuIsTenantLevel: a tenant cost, never a per-user one) and a Dynamics
    # 365 app licence (Test-SkuIsUnassessedApp). Every whole-account card books AnnualCost, and the audit
    # collects no Dynamics usage, so a card that rests on Microsoft 365 activity alone must not book it.
    [decimal]$MonthlyCost
    [decimal]$AnnualCost
    # The Dynamics 365 app licences the audit COUNTS in spend and never ASSESSES: their yearly price
    # (CSV column 'Unassessed Licence Cost (EUR)') and the part numbers, in held order.
    [decimal]$UnassessedAnnualCost
    [string[]]$UnassessedSkus
    [string]$LicenseAssignmentPath            # Direct/Group/Both
    [bool]$HasOverlap                         # Direct+Group overlap detected
    [string]$OverlappingSkus                  # Friendly names of overlapping SKUs
    [System.Collections.Generic.List[string]]$OverlappingPartNums
    # Audit finding 33. The three fields above are DESCRIPTIVE: the same part number sits in the direct and
    # the group set, whatever the state of either leg. The three below are the PROVEN subset: the part
    # numbers whose direct assignment can go without the account losing a service plan, because a healthy,
    # named group assignment keeps every plan the direct one enables (Get-LoaRemovableDirectLicense).
    # Scenario 281 offers the removal for these only. RemovableDirectGroupsBySku maps each of them to the
    # group name(s) that keep it, sorted. All three are empty, never $null, where nothing is proven: an
    # errored or disabled group leg, a plan only the direct assignment enables, or rows that do not state
    # their disabled plans (an old or synthetic input).
    [System.Collections.Generic.List[string]]$RemovableDirectPartNums = [System.Collections.Generic.List[string]]::new()
    [string]$RemovableDirectSkus = ''         # Friendly names of the removable part numbers
    [hashtable]$RemovableDirectGroupsBySku = @{}
    [string]$LicenseGroups                    # Group names
    # Partnumber -> the group name(s) assigning THAT licence, sorted, an unresolved group id
    # kept verbatim when GroupNameCache could not name it. LicenseGroups above is the
    # STACK-WIDE list, which 281 and 165 read deliberately (direct+group overlap, viral
    # cleanup): a card proposing a change to ONE licence must name only the group(s) holding
    # that one, and printing all of them -- five, one an unresolved id, on the run that
    # surfaced this -- reads as five groups to change. Empty for a direct-only account.
    [hashtable]$LicenseGroupsBySku = @{}
    [string]$LicenseErrors                    # Assignment errors
    [string]$LastLicenseChange                # yyyy-MM-dd
    # Per held part number: the instant THAT licence's own assignment state last changed and how far it
    # can be believed (Get-LoaLicenseStateEvidence: @{ LastChangeUtc; Quality = Valid | Missing | Invalid |
    # Future }), keyed case-insensitively like LicenseGroupsBySku. LastLicenseChange above is the
    # account-wide maximum and is unchanged; a card about ONE licence reads this map through
    # Get-LicenseGraceForSku. Empty for an account with no assignment rows.
    [hashtable]$LicenseStateBySku = @{}
    [object]$LicenseStateAsOfUtc              # [datetime] UTC instant the evidence was read against; $null = no clock
    [bool]$HasUnknownSku
    [string[]]$UnknownSkus
    [hashtable]$Capabilities                  # From Merge-UserCapabilities

    # â”€â”€ Sign-in & activity â”€â”€
    [bool]$IsDormant
    [string]$LastSignIn
    [object]$DaysSinceSignIn                 # [int] or "" when no sign-in data
    [string]$LastNonInteractiveSignIn
    [object]$DaysSinceNonInteractive          # [int] or "" when no non-interactive sign-in data
    [string]$AccountCreatedDate              # yyyy-MM-dd or "" when null (pre-June-2018 / on-prem-synced)
    [object]$DaysSinceAccountCreated          # [int] or "" when AccountCreatedDate is empty
    [bool]$HasRecentNonInteractive
    [string]$NiSignatureVerdict = ''           # '' unqueried | 'Automation' | 'UserDevice' | 'Inconclusive' (SignInLogCollection)
    [string]$NiEvidence = ''                  # pre-built evidence sentence(s); scenarios append verbatim
    [bool]$HasAnyActivity
    [bool]$SignInDataLoaded
    [string]$LastWorkloadActivity              # yyyy-MM-dd, most recent of Exchange/Teams/OneDrive/SharePoint Last Activity Date (ActiveUserDetail); '' if none ever recorded
    [object]$DaysSinceLastWorkloadActivity      # [int] or '' when LastWorkloadActivity is empty
    [string]$LastWorkloadActivitySource         # Workload(s) sharing that most recent date, e.g. 'Teams/OneDrive'; '' if none

    # â”€â”€ Usage metrics (raw report rows) â”€â”€
    [object]$ActiveUser                       # $lkpActiveUser row
    [object]$M365App                          # $lkpM365App row
    [object]$Email                            # $lkpEmail row
    [object]$Teams                            # $lkpTeams row
    [object]$OneDrive                         # $lkpOneDrive row
    [object]$SharePoint                       # $lkpSharePoint row
    [object]$Mailbox                          # $lkpMailbox row
    [object]$EmailApp                         # $lkpEmailApp row
    [object]$ODUsage                          # $lkpODUsage row
    [object]$TeamsDevice                      # $lkpTeamsDevice row

    # â”€â”€ Derived activity flags â”€â”€
    [bool]$UsesDesktop
    [bool]$HasWindowsAppUsage                 # an affirmative Windows value in the M365 apps report: the aggregate Windows column or any per-app "(Windows)" column; UsesDesktop also counts Mac
    [bool]$UsesWeb
    [bool]$UsesMobile
    [bool]$NoDesktopApps                      # Web only (no desktop)
    [bool]$UsesMobileOnly
    [string[]]$DesktopApps
    [string[]]$WebApps
    [string[]]$MobileApps

    # â”€â”€ Email metrics â”€â”€
    [int]$EmailSend
    [int]$EmailReceive
    [int]$EmailRead
    [int]$EmailTotal
    [string]$EmailIntensity

    # â”€â”€ Teams metrics â”€â”€
    [int]$TeamsChatMsg
    [int]$TeamsPrivateMsg
    [int]$TeamsCalls
    [int]$TeamsMeetings
    [int]$TeamsMeetingsOrganized
    [int]$TeamsTotal
    [string]$TeamsIntensity

    # â”€â”€ OneDrive metrics â”€â”€
    [int]$ODViewed
    [int]$ODSynced
    [int]$ODShared
    [int]$ODTotal
    [string]$ODIntensity
    [object]$ODStorageMB                      # rounded to 0.1 MB: a drive under 52,429 bytes reads 0 here. Scenario 256 (finding 26) decides on ODUsedBytes; the other readers still use this field
    [Nullable[long]]$ODUsedBytes              # stored bytes from the matched usage row; null = not measured (no row, no column, a blank or invalid cell)
    [Nullable[long]]$ODFileCount              # file count from the same row; null = not measured, 0 = a measured zero

    # â”€â”€ SharePoint metrics â”€â”€
    [int]$SPViewed
    [int]$SPShared
    [int]$SPPages
    [int]$SPTotal
    [string]$SPIntensity

    # â”€â”€ Mailbox properties â”€â”€
    [string]$MailboxType
    # WHERE the mailbox lives: 'Cloud' | 'OnPremises' | 'None' | 'Unknown'. Stamped by
    # UserContext.psm1 from SkuInventory's Get-EXORecipient sweep; see Helpers.psm1
    # Get-LoaMailboxLocation for the classification rules. Defaults to 'Unknown' -- NOT '' and
    # never 'None' -- so a directly-constructed context (every fixture predating the sweep,
    # and any -SkipEXO run) can never accidentally satisfy the on-premises hold suppression.
    [string]$MailboxLocation = 'Unknown'
    # An Exchange Online archive provisioned for an account whose PRIMARY mailbox is not in
    # Exchange Online (Microsoft's "Exchange Online Archiving for Exchange Server" plan).
    # That archive is licensed and cloud-resident, so it is the one thing licence removal
    # genuinely endangers for an on-premises user -- it gates the hold suppression in
    # Helpers.psm1 Get-HoldDisclosure. Distinct from HasArchiveMailbox, which comes from the
    # Graph MailboxUsage report and has no row at all for these accounts.
    [bool]$HasCrossPremisesArchive
    [object]$MailboxSizeMB
    # Exact archive used size from EXO mailbox statistics, in MB. $null means unmeasured
    # or proven absent; MissingDataSources carries the distinction. [object] preserves a
    # measured decimal zero instead of forcing an unknown value to numeric zero.
    [object]$ArchiveSizeMB
    [int]$MailboxItemCount
    [string]$MailboxHasArchive
    [bool]$HasArchiveMailbox                  # Derived from MailboxHasArchive (True/Yes -> $true)
    [bool]$IsLitigationHold                  # Any mailbox-level hold or retention marker (the conservative guard)
    # What the marker was (SkuInventory Get-LoaMailboxHoldEvidence): 'Affirmative' | 'Exclusion' | 'Ambiguous' |
    # 'None', and '' when no evidence was collected. Defaults to '' so that nothing asserts preservation unmeasured.
    [string]$HoldEvidenceState = ''
    [string[]]$HoldEvidenceKinds = @()       # 'LitigationHold', 'eDiscovery', 'Retention'; Affirmative only
    [string]$TelephoneActivityEvidence = ''  # Get-LoaTelephoneActivityEvidence, stamped per user; '' = not stamped, never a zero
    [string]$CopilotPlanEvidence = ''        # Get-LoaCopilotPlanEvidence, stamped per user; '' = not stamped or report not collected
    [string]$AvdEvidence = ''                # Get-LoaAvdEvidenceLabel, the tenant's answer stamped per user; '' = nothing established
    [string]$ArchiveStatus
    [bool]$AutoExpandingArchive
    [string]$ForwardingTarget
    [bool]$DeliverAndForward
    # Whether the forward target is EXTERNAL to the tenant (a valid free-Mail-Contact reclaim
    # candidate) vs INTERNAL (forwards to another tenant recipient, where the Mail-Contact
    # conversion does not apply). Defaults true: absent proof of internal, treat as external
    # (miss = external), so direct-constructed contexts keep the pre-gate reclaim behaviour.
    [bool]$ForwardingIsExternal = $true

    # â”€â”€ Email client usage â”€â”€
    [string]$EmailClientsStr
    [bool]$UsesOutlookDesktop
    [bool]$UsesOutlookWeb
    [bool]$NoOutlookDesktop                   # OWA only (no desktop Outlook)

    # â”€â”€ Teams device platforms â”€â”€
    [string]$TeamsPlatStr
    [bool]$TeamsUsesDesktop
    [bool]$TeamsUsesWeb
    [bool]$TeamsUsesMobile
    [bool]$TeamsNoDesktop                     # Teams web/mobile only

    # â”€â”€ Activations â”€â”€
    [string]$ActivatedPlatforms
    [string]$ActivatedProducts
    [Nullable[bool]]$SharedComputerActivated  # Activation report: $null = not measured (finding 36)
    [bool]$SharedActivationUnreadable         # At least one own row has a blank or invalid value, and none says Yes

    # â”€â”€ Policy coverage â”€â”€
    [hashtable]$CaScopeEvidence               # Confirmed coverage and gaps for presentation
    [string]$CaPolicies                       # General CA (P1)
    [string]$RiskPolicies                     # Risk-based CA (P2)
    [bool]$MatchedScopedCaPolicy
    [bool]$MatchedScopedRiskPolicy
    [string]$MdoPolicyCoverage                # Raw MDO sources
    [string]$MdoPolicySummary                 # Customer-friendly MDO summary
    [bool]$MdoCoverageNonBuiltIn
    [bool]$MdoSharedDomainOk = $true
    [string]$MdoUpnNote
    [string]$DuplicateCandidateUpns              # semicolon-joined UPNs sharing this user's normalized DisplayName; empty when none

    # â”€â”€ Entitlement flags â”€â”€
    [bool]$HasExchangeEntitlement
    [bool]$HasTeamsEntitlement

    # â”€â”€ PIM â”€â”€
    [string]$PimEligibleRoles
    [string]$PimActiveRoles

    # â”€â”€ Intune â”€â”€
    [int]$ManagedDeviceCount                     # Enrolled Intune devices for this user
    [object]$ManagedDeviceOldestSync             # [datetime] of the user's least-recently-synced device, or $null
    [object]$ManagedDeviceNewestSync             # [datetime] of the user's most-recently-synced device, or $null
    [int]$ManagedDeviceStaleCount                # Devices not synced in the last 90 days (license-shelfware signal)
    [int]$ManagedDeviceNeverSyncedCount          # Devices where lastSync == enrolledDateTime (provisioned, never connected)

    # â”€â”€ Cloud PC â”€â”€
    [bool]$HasCpcEnterprise
    [object]$CpcUsageHours
    [object]$CpcDaysSinceSignIn
    [bool]$CpcNeverSignedIn
    [string]$CpcStatus

    # â”€â”€ Copilot â”€â”€
    [object]$CopilotUsage
    [string]$CopilotActiveApps

    # -- Power BI activity (admin/activityevents) --
    # Stamped by Invoke-M365LOA.ps1's per-user loop from TenantContext.PbiActivityProfile,
    # never by Build-UserContext (which receives no Power BI data). Three states, and the
    # difference between the last two is load-bearing: UNMEASURED (the PbiActivityData token
    # is absent -- the Fabric admin setting is off, the tenant has no Power BI, or the
    # collection failed) is NOT the same fact as MEASURED ZERO (the log loaded and this
    # account has no row in it), and a card that read one as the other would either accuse a
    # user on data nobody collected or credit activity that was never seen.
    #
    # Role: 'Unmeasured' (default) | 'None' | 'Viewer' | 'Author' | 'Unknown'. Defaults to
    # 'Unmeasured' -- NOT '' and never 'None' -- so a directly-constructed context (every
    # fixture, and every -SkipPbiActivity run) can never read as a measured absence.
    [string]$PbiRole = 'Unmeasured'
    # [int] when measured (0 is a MEASURED zero), '' when unmeasured -- the DaysSinceSignIn
    # idiom. Consumers MUST test it with [string]::IsNullOrWhiteSpace and never with
    # `-ne ''`: PowerShell coerces the empty string to the left operand's type, so
    # `0 -ne ''` is $false and a measured zero would read as unmeasured (PR #208's class).
    # The '' default is EXPLICIT, unlike DaysSinceSignIn's: Build-UserContext always assigns
    # that one, whereas this field is only assigned when the Power BI collection actually
    # loaded -- so on a -SkipPbiActivity run the default is what every consumer sees, and a
    # bare [object] would leave it $null and make the sentinel two different values.
    [object]$PbiEventCount = ''
    # Newest activity-log timestamp for this account, ISO-8601 'yyyy-MM-ddTHH:mm:ssZ'
    # (InvariantCulture, UTC), or '' when unmeasured or when the account has no events.
    [string]$PbiLastActivityUtc = ''
    # Distinct ConsumptionMethod values seen ('Power BI Web', 'Power BI Mobile', 'Teams',
    # ...), '; '-joined and sorted ordinal-ignore-case. Microsoft documents no closed set,
    # so the values are carried verbatim and never parsed into a category.
    [string]$PbiClients = ''
    # Does this ACCOUNT hold Power BI Pro (or better) rights: 'Yes' | 'No' | 'Unknown'.
    # A LICENCE fact, not an activity one -- it sits in this block because it is read
    # beside the four fields above, but it is folded from the held SKU list via Helpers'
    # Test-SkuGrantsPowerBiPro and is INDEPENDENT of whether the activity log loaded.
    #
    # Defaults to 'Unknown' -- NOT 'No' -- for the same reason 177 never accuses on an
    # uncatalogued SKU: 'No' is a determination, and a directly-constructed context (every
    # fixture, and any code path that does not fold the stack) has determined nothing. The
    # dashboards' Power BI evidence block hides itself only on the CONJUNCTION of a measured
    # absence and a determined 'No', so 'Unknown' keeps the block rather than suppressing it.
    [string]$PbiEntitlement = 'Unknown'

    # -- Audit-log evidence (Purview unified audit log, Graph Audit Search) --
    # Stamped by Invoke-M365LOA.ps1's per-user loop through Helpers' Set-AuditLogContextFields from
    # TenantContext.AuditLogProfile, never by Build-UserContext (which receives no audit-log
    # data) -- the Power BI block's arrangement above. Every count is an [object] holding an
    # [int] or '' and is tested with [string]::IsNullOrWhiteSpace, never with `-ne ''` (PR #208's
    # class: `0 -ne ''` is $false, so a measured zero would read as unread). A date is a [string]:
    # UTC ISO-8601 'yyyy-MM-ddTHH:mm:ssZ' (InvariantCulture), or ''.
    #
    # Three states per field, and the difference between the first two is load-bearing:
    #   ''  UNREAD. The default, so a directly-constructed context (every fixture, and every
    #       -SkipAuditLog run) can never read as a measured absence.
    #   0   a MEASURED zero. Written only when Helpers' Test-AuditLogAbsenceMeasurable says the
    #       field's family (powerapps, flow or copilot) may be read as measured.
    #   N   an observed positive. A lower bound when the collection was partial; it is copied
    #       whatever the coverage switch or the Copilot licence says.
    # The '' default is EXPLICIT on every field, like PbiEventCount's: a bare [object] would
    # default to $null and make the unread sentinel two different values.
    #
    # Power Apps (family powerapps): canvas-app launches, the distinct apps launched, the last launch.
    [object]$PpAppLaunches = ''
    [object]$PpAppsDistinct = ''
    [string]$PpAppLastLaunchUtc = ''
    # Power Automate (family flow): flows created, edited or shared by the account.
    [object]$PpFlowAuthoringEvents = ''
    # Copilot Studio (family copilot): interactions with agents (identity Copilot.Studio.*) and
    # agents created, published or shared. Neither is Microsoft 365 Copilot use.
    [object]$PpAgentInteractions = ''
    [object]$PpAgentAuthoringEvents = ''
    # Microsoft first-party agents (family copilot; the Copilot identity fix, 2026-10-24):
    # interactions with the agents Microsoft ships inside its own apps (identity
    # MicrosoftAgent.* on a CopilotInteraction record). Human workload activity ONLY: never a
    # Microsoft 365 Copilot interaction, prompt, day, host, grounded or plugin count, never
    # Copilot Studio use or authoring, and never evidence that a paid Copilot seat was
    # consumed. Stamped like the counts above (a readable positive is kept whatever the
    # confirmation and the licence, a zero only through the absence predicate) and written to
    # CSV column 122 for EVERY account, a Copilot holder or not: it is not a Copilot-licence fact.
    [object]$MicrosoftAgentInteractions = ''
    # Microsoft 365 Copilot (family copilot): interactions (identity-confirmed or by the host
    # fallback), the verified prompts among them, the distinct UTC days with one, the last one,
    # the per-host counts as "Teams 12; Word 3; Chat 40", the interactions that touched at least
    # one accessed resource, the plugins ENABLED on them (never "used") and the records of other
    # products or unknown identities (reporting only). CopilotPrompts is '' unless message
    # metadata exists; a positive count is kept whatever else the account's records carried.
    [object]$CopilotInteractions = ''
    [object]$CopilotPrompts = ''
    [object]$CopilotDaysActive = ''
    [string]$CopilotLastInteractionUtc = ''
    [string]$CopilotHosts = ''
    [object]$CopilotGroundedInteractions = ''
    [object]$CopilotPluginsEnabled = ''
    [object]$CopilotOtherInteractions = ''

    # â”€â”€ Missing data â”€â”€
    [string[]]$MissingDataSources
    [string]$MissingDataSourcesStr

    # â”€â”€ Per-user accumulators (set during scenario evaluation) â”€â”€
    [decimal]$EstimatedSavings
    [decimal]$EstimatedCompCost
    [decimal]$DupAnnualWaste
    [bool]$Tier1Savings                       # Set true when any full-cost-removal rec fires

    # â”€â”€ User object reference â”€â”€
    [object]$UserObj                          # Raw Entra user object
}

# Classes are exported via 'using module' - no function exports needed
