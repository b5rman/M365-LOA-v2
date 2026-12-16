using module ./Classes.psm1

# Pure rendering of an already evaluated account. No lookups, eligibility tests or pricing.
# Presentation metadata is optional branch evidence. Never parse a recommendation for money.
function Format-LoaAmount($Value) {
    return ([char]0x20ac).ToString() + ([decimal]$Value).ToString('N2',[cultureinfo]::InvariantCulture)
}
function Format-LoaSize($Value) {
    if ($null -ne $Value -and "$Value" -ne '') { return ([decimal]$Value).ToString('#,##0.##',[cultureinfo]::InvariantCulture) + ' MB' }
}
function Format-LoaCount($Count, $Noun, $Plural = ($Noun + 's')) {
    if ($Count -eq 1) { return "1 $Noun" }
    return "$Count $Plural"
}
function Get-LoaScopeText($Value, $Name) {
    $count = 0
    foreach ($s in ($Value -split ';')) { if ($s.Trim() -and $s.Trim() -ne 'BuiltInProtection') { $count++ } }
    if ($count) { return Format-LoaCount $count "$Name policy" "$Name policies" }
}
function Get-LoaFindingText {
    param([UserContext]$Context, [Recommendation]$Recommendation, [int]$Ordinal, [pscustomobject]$Row, [string]$ReportPeriod)
    $c = $Context
    $rec = $Recommendation
    $tag = $rec.Tag
    $meta = $rec.Metadata ?? @{}
    $facts = $meta.Presentation ?? @{}
    $target = $facts.Target
    $days = $ReportPeriod.TrimStart('D','d')
    $mb = Format-LoaSize $c.MailboxSizeMB
    $archive = Format-LoaSize $c.ArchiveSizeMB
    $od = Format-LoaSize $c.ODStorageMB
    $ca = Get-LoaScopeText $c.CaPolicies 'Conditional Access'
    $mdo = Get-LoaScopeText $c.MdoPolicyCoverage 'Defender for Office 365'
    $scope = @(if ($ca) { $ca }; if ($mdo) { $mdo }) -join ' and '
    $policies = if ($scope) { " Review coverage for $scope." } else { '' }
    $mail = if ($mb) { " The mailbox contains $mb." } elseif ($c.MailboxLocation -eq 'None') { ' No Exchange Online mailbox was found.' } else { '' }
    $signIn = if ("$($c.DaysSinceSignIn)" -ne '') {
        "The last interactive sign-in was $(Format-LoaCount $c.DaysSinceSignIn day) ago."
    } else { 'No interactive sign-in is on record.' }
    $activation = if ($c.WebApps -or $c.MobileApps) {
        $apps = @(if ($c.WebApps) { $c.WebApps }; if ($c.MobileApps) { $c.MobileApps })
        " Recorded web or mobile apps include $(($apps | Sort-Object -Unique) -join ', ')."
    } elseif ($null -eq $c.M365App) { ' Web and mobile use are unknown because the app report has no entry.' } else { '' }
    $age = if (-not $c.LastLicenseChange) { ' Check for a recent assignment.' } else { '' }
    $detail = $rec.Text
    $otherTags = $Row.'All Tags' -split '; '
    $combined = $otherTags.Count -gt 1
    $many = $otherTags.Count -ge 3
    if ($combined -and $otherTags -match '^(CA_COMPLIANCE|CA_MDO_COMBINED|MDO_COMPLIANCE)$') { $policies = '' }
    $rank = 4
    $supported = $true
    $comparison = $facts.Comparison
    $relation = ''
    $message = switch ($tag) {
        'CA_COMPLIANCE' {
            if (!$ca) { 'Check Conditional Access policies and Entra ID P1 requirements.' }
            else { "Verify Entra ID P1 coverage for $ca." }
        }
        'CA_MDO_COMBINED' {
            if ($many) { "Check Entra ID P1 and Defender Plan 1 requirements under $scope." }
            elseif ($scope) { "Verify Entra ID P1 and Defender for Office 365 Plan 1 coverage for $scope." }
            else { 'Check Conditional Access and Defender for Office 365 coverage.' }
        }
        'MDO_COMPLIANCE' { "Review whether incoming mail needs Defender for Office 365 Plan 1 coverage under $mdo." }
        'RISK_CA_COMPLIANCE' {
            $risk = Get-LoaScopeText $c.RiskPolicies 'risk-based Conditional Access'
            "The audit found $risk without Entra ID P2 coverage. The security team can verify the scope and required protection."
        }
        'PIM_COMPLIANCE' { 'Review privileged role eligibility and the licenses needed to retain it with the role owner.' }
        'SECURITY_GAP' {
            if ($many) { 'Check whether Business Premium is needed for device protection.' }
            elseif ($c.ManagedDeviceCount -eq 0) { 'Check whether unmanaged devices need protection. Options include Defender for Business or Business Premium with device management.' }
            else { 'Review endpoint protection for managed devices and whether Business Premium would cover the required services.' }
        }
        'DISABLED_ACCOUNT' {
            $rank = 1
            $data = if ($c.ODFileCount -gt 0 -or $c.ODStorageMB -gt 0) { " Check OneDrive backup or transfer needs before release." }
            $protection = if ($mdo) { ' Defender protection for incoming mail still matters.' }
            "Sign-in is blocked.$mail$data$policies$protection Confirm retention requirements before considering reassignment."
        }
        'INACTIVE_HOLD' {
            'Removing only the license risks permanent deletion. Legal and records owners should verify hold coverage and subscription eligibility before considering an inactive mailbox.'
        }
        'SHARED_MAILBOX_HOLD' {
            'The shared mailbox needs continued hold coverage through Exchange Online Plan 2 or Plan 1 with Archiving. Removing its license or deleting the mailbox risks data loss.'
        }
        { $_ -in 'UNLICENSED_DATA','UNLICENSED_OD_DATA','INACTIVE_MAILBOX_FREE' } {
            $rank = 0
            $data = @(
                if ($mb -and $c.MailboxSizeMB -gt 0 -and $tag -ne 'UNLICENSED_OD_DATA' -and $facts.Mail -ne $false) { "$mb of mail" }
                if ($c.ODFileCount -gt 0) { Format-LoaCount $c.ODFileCount 'OneDrive file' }
                elseif ($c.ODStorageMB -gt 0) { "$od in OneDrive" }
            ) -join ' and '
            $lead = if ($data) { "This unlicensed account still has $data." } else { 'This account is already unlicensed.' }
            if ($tag -eq 'INACTIVE_MAILBOX_FREE') {
                "$lead The records owner should verify which content is preserved and whether continued access requires a license."
            } else {
                $both = if ($tag -eq 'UNLICENSED_DATA' -and $facts.Mail -ne $false -and ($c.ODFileCount -gt 0 -or $c.ODStorageMB -gt 0)) { ' Mailbox conversion would not protect OneDrive files.' }
                "$lead Data may be at risk of permanent deletion. Check retention, hold status and backup options urgently. The remaining time cannot be determined from this audit.$both"
            }
        }
        { $_ -in 'DORMANT','DORMANT_ADMIN','STALE_SIGNIN' } {
            $bg = if ("$($c.DaysSinceNonInteractive)" -ne '') { " A background sign-in occurred $(Format-LoaCount $c.DaysSinceNonInteractive day) ago." }
            $history = if ("$($c.DaysSinceLastWorkloadActivity)" -ne '') {
                " The last recorded $($c.LastWorkloadActivitySource) activity was $(Format-LoaCount $c.DaysSinceLastWorkloadActivity day) ago."
            } elseif ($tag -eq 'STALE_SIGNIN') { " Workload activity continued during the $days-day review." }
            elseif ($null -eq $c.ActiveUser -and -not $c.EmailReceive) { ' Workload history was unavailable.' }
            else { '' }
            if ($tag -eq 'DORMANT_ADMIN') {
                $rank = 1
                $role = if ($c.AdminRoles) { ($c.AdminRoles -split ';')[0] } else { 'administrator' }
                $alert = if ($c.EmailReceive -gt 0) { ' Check whether incoming mail includes alerts.' }
                "$signIn$alert Review whether the $role role is still needed, including for emergency access.$history"
            } elseif ($tag -eq 'STALE_SIGNIN') { "$signIn$bg$history Check how access continues before changing the license." }
            else { "$signIn$bg$history Check for ongoing or automated use before reassignment.$policies" }
        }
        'NEVER_SIGNED_IN' {
            $created = if ("$($c.DaysSinceAccountCreated)" -ne '') { "The account was created $(Format-LoaCount $c.DaysSinceAccountCreated day) ago." }
                       else { 'The creation date is unknown and older sign-ins may be missing.' }
            $rank = 1
            "No sign-in is on record. $created$mail Check for planned use and back up any required data before reassignment.$policies"
        }
        'ONBOARDING_WATCH' {
            $received = if ($c.EmailReceive) { " It received $(Format-LoaCount $c.EmailReceive message). Incoming mail alone does not establish use." }
            "This account is still in onboarding after $($c.DaysSinceAccountCreated) days.$received Confirm whether setup is on track."
        }
        'AUTOMATION_ACCOUNT' {
            $rank = 1
            $roles = if ($c.AdminRoles) { " Its roles include $(($c.AdminRoles -split ';')[0])." }
            "$signIn$roles $($c.NiEvidence) The service owner can verify what depends on this account and whether a workload identity would work."
        }
        'BACKGROUND_SYNC' { "OneDrive synced $(Format-LoaCount $c.ODSynced file) in the background. $signIn Check whether the device is still needed." }
        'NO_ACTIVITY' {
            $option = if ($target) { " Review whether $target covers those needs." }
                      elseif ($meta.RightSizeTargetSku) { ' Check whether a smaller plan covers those needs.' }
            "$signIn No Microsoft 365 workload activity was recorded in $days days.$mail Confirm which services and stored data are still needed.$option"
        }
        'NO_APP_CLIENT' { 'Service activity was recorded without corresponding app use. Check whether delegated access, forwarding or background syncing explains it.' }
        'ADMIN_REVIEW' {
            $rank = 2
            $email = if ($c.EmailTotal) { " The audit recorded $(Format-LoaCount $c.EmailTotal 'email action')." }
            $licenses = if ($c.LicenseFriendly -and $c.LicenseFriendly -notmatch '^[A-Z0-9_+]+$') { " ($($c.LicenseFriendly))" }
            if ($combined) { "Verify which administrator tasks require productivity licenses.$email" }
            else { "This administrator account has productivity licenses$licenses.$email Confirm whether the mailbox supports administration and which tasks require these licenses." }
        }
        'GUEST_REVIEW' {
            $rank = 1
            $cost = if ($c.AnnualCost -gt 0 -and $Row.'All Tags' -eq $tag) { " The current annual cost is $(Format-LoaAmount $c.AnnualCost)." }
            $unknown = if ($c.MailboxLocation -eq 'Unknown' -and -not $mb) { ' Mailbox coverage is unverified.' }
            if ($combined) { "Confirm access, mailbox and Power Platform needs with the guest sponsor.$mail$unknown" }
            else { "Ask the guest sponsor to confirm access, mailbox and Power Platform needs before changing the assignment.$mail$unknown$cost" }
        }
        { $_ -in 'SHARED_MAILBOX','SHARED_MAILBOX_RETAIN','DISABLED_SHARED_MAILBOX' } {
            $rank = 1
            $disabled = if (-not $c.IsAccountEnabled) { 'Sign-in is blocked. ' }
            if ($c.HasArchiveMailbox -or $c.ArchiveSizeMB -gt 0) {
                $size = if ($archive) { " ($archive)" }
                "${disabled}The shared mailbox has an active archive$size. Keep archive coverage in place."
            } elseif ($tag -eq 'SHARED_MAILBOX_RETAIN') { 'Keep the shared mailbox license while size, retention or archive requirements remain unresolved.' }
            elseif ($mdo) { "The shared mailbox is covered by $mdo. Review standalone Defender for Office 365 Plan 1 if that protection must continue. Removing coverage would end that protection." }
            else { "$($disabled)Review whether the shared mailbox still needs its license.$mail Confirm size, archive, protection and hold requirements first." }
        }
        'SHARED_MBX_CANDIDATE' {
            $alt = if ($facts.Alternative -gt 0) { " The alternative without Defender protection ($(Format-LoaAmount $facts.Alternative) a year) needs separate approval." }
            if ($alt) { "The mailbox received $(Format-LoaCount $c.EmailReceive message) in $days days. The shared mailbox estimate assumes continued Defender coverage.$alt" }
            else { "The mailbox received $(Format-LoaCount $c.EmailReceive message) in $days days. Check delegated access and whether shared mailbox conversion would preserve required protection." }
        }
        'EXO_SHELFWARE' { "No mail activity was recorded in $days days. Check forwarding, delegated access and retention before considering conversion to a shared mailbox. License removal risks permanent deletion." }
        'FORWARDING_MAILBOX' {
            $route = if ($c.ForwardingIsExternal) { 'externally' } else { 'internally' }
            "This mailbox forwards mail $route.$activation Check the destination and preserve other required services before considering a mail contact."
        }
        'LEGACY_SERVICE' { "The recorded email client is $($c.EmailClientsStr). The application owner can confirm authentication and protocol needs before comparing Exchange plans." }
        'EXO_KIOSK' { "Check the proposed 2 GB Exchange Kiosk limit, archive coverage and client compatibility.$mail Verify that web access is sufficient." }
        'ROOM_EQUIPMENT' {
            $rank = 1
            'Confirm whether this account is used only for bookings or by a Teams Rooms device. Preserve any required mailbox coverage.'
        }
        'OD_KIOSK_WASTE' { "Review OneDrive storage ($od) against the 2 GB limit. Check whether shared storage or a larger plan would meet future needs." }
        'INACTIVE_ADDON' {
            if ($facts.Product -eq 'Audio Conferencing') {
                if ($facts.Measured -eq $false) { 'Dial-in activity is unverified. Confirm the need for Audio Conferencing before considering any change.' }
                else { "No meeting dial-ins were recorded in $($facts.Days) days. Confirm whether participants still need to join meetings by phone." }
            } else {
                $product = if ($meta.FlaggedSkus) { $meta.FlaggedSkus -join ', ' } else { 'the add-on' }
                "Review current and planned use of $product before considering reassignment."
            }
        }
        'TEAMS_PHONE' {
            if ($facts.Live -and $facts.Direct -le 0) { 'Phone calls were recorded. Preserve the active line and verify routing before any change.' }
            elseif ($facts.Measured -and $facts.Direct -gt 0) {
                "The log shows $(Format-LoaCount $facts.Direct 'Direct Routing call') in $($facts.Days) days. Teams Phone is in use."
            } elseif ($facts.Measured -and $facts.Calls -gt 0) {
                "The log shows $(Format-LoaCount $facts.Calls 'phone record') in $($facts.Days) days. Confirm whether these were meeting dial-ins or phone calls."
            } else { 'Teams Phone is a separate service. Ask the administrator whether another provider handles calls.' }
        }
        'TEAMS_PHONE_RIGHTSIZE' { 'Confirm the device type and any outbound calling needs before considering a different Teams Phone license.' }
        'TEAMS_UNBUNDLING' {
            $usage = if ($c.SPTotal -gt 0) { " The user recorded $(Format-LoaCount $c.SPTotal 'SharePoint action')." }
            if ($many) { "No Teams activity was recorded in $days days. Confirm future needs." }
            else { "No Teams activity was recorded in $days days.$usage Consider an edition without Teams only if the service is unnecessary." }
        }
        { $_ -in 'E5_VOICE','AUDIO_CONF_SHELFWARE' } {
            $relation = 'Audio'
            if ($many -and $facts.Proxy) { 'Call records are incomplete or missing. Verify dial-in needs before dropping Audio Conferencing.' }
            elseif ($facts.Proxy) { 'The call log is missing or incomplete. Verify meeting dial-in needs before considering E5 without Audio Conferencing.' }
            elseif ($facts.Days) { "No meeting dial-ins were recorded in $($facts.Days) days. Check whether E5 without Audio Conferencing would meet the user's needs." }
            else { 'Check meeting dial-in needs and confirm call log coverage before considering a different license.' }
        }
        'COPILOT_ACTIVE' {
            $apps = if ($c.CopilotActiveApps) { " in $($c.CopilotActiveApps)" }
            $gap = if ($c.MailboxLocation -eq 'None') { ' The lack of an Exchange Online mailbox limits Outlook and calendar features.' }
            "Copilot activity was recorded$apps.$gap"
        }
        'COPILOT_WATCHLIST' {
            $meetings = if ($c.TeamsMeetings) { " The user attended $(Format-LoaCount $c.TeamsMeetings 'Teams meeting')." }
            $cost = if ($facts.AnnualCost -gt 0) { " Copilot costs $(Format-LoaAmount $facts.AnnualCost) annually." }
            $lead = if ($facts.Measured -eq $false) { 'The Copilot usage report was unavailable.' } else { 'Review Copilot adoption with the user.' }
            $log = if ($facts.AuditUse) { ' The audit log shows interactions but no verified prompts.' }
            if ($many -and $facts.Measured -and !$facts.AuditUse) { "Review Copilot usage and training.$meetings$cost" }
            else { "$lead$log$meetings Verify usage and training needs before considering reassignment.$cost" }
        }
        'COPILOT_RECLAIM' {
            if ($facts.Measured -eq $false) { 'The Copilot usage report was unavailable. Verify actual use before considering reassignment.' }
            elseif ($facts.Onboarding) { 'Allow time for onboarding before reassessing Copilot usage.' }
            elseif ($many) { 'Check planned Copilot use before reassignment.' }
            else { 'No Copilot or Microsoft 365 workload activity was recorded. Check for planned use before considering reassignment.' }
        }
        { $_ -in 'CPC_DORMANT','CPC_NEVER_SIGNED_IN','CPC_LOW_USAGE' } {
            $usage = if ($tag -eq 'CPC_NEVER_SIGNED_IN') { 'The Cloud PC has no recorded connection.' }
                     elseif ("$($c.CpcUsageHours)" -ne '') { "The latest Cloud PC report shows $($c.CpcUsageHours) connected hours." }
                     else { 'Review the Cloud PC assignment.' }
            $last = if ("$($c.CpcDaysSinceSignIn)" -ne '') { " The last connection was $(Format-LoaCount $c.CpcDaysSinceSignIn day) ago." }
            if ($tag -eq 'CPC_LOW_USAGE' -and $facts.Alternative -gt 0 -and $facts.Complete -ne $false) {
                "$usage$last Review a smaller configuration. Releasing the Cloud PC entirely is a separate alternative worth $(Format-LoaAmount $facts.Alternative) a year."
            } else { "$usage$last Confirm whether the user still needs it." }
        }
        { $_ -in 'PBI_SHELFWARE','PBI_VIEWER_BLOCKED','PBI_UNLICENSED_CONSUMER' } {
            $window = if ($facts.Days -and $facts.Complete) { " in $($facts.Days) days" } else { '' }
            $partial = if ($facts.Complete -eq $false) { 'The activity log is incomplete. ' }
            if ($tag -eq 'PBI_SHELFWARE') {
                $group = if ($c.LicenseGroups -or $c.LicenseGroupsBySku['POWER_BI_PRO']) { ' Check the group assignment and any other access it provides.' }
                "$($partial)No Power BI activity was recorded$window. Confirm whether the user still needs Power BI Pro.$group"
            } elseif ($tag -eq 'PBI_VIEWER_BLOCKED') {
                "$($partial)Power BI viewing was recorded$window. Keep Pro until the workspace and underlying data model are confirmed on qualifying capacity."
            } else {
                $events = if ("$($c.PbiEventCount)" -ne '') { Format-LoaCount $c.PbiEventCount 'Power BI event' } else { 'Power BI use' }
                "$($partial)The audit recorded $events$window. Confirm the workspace requirements and whether Pro or Premium Per User coverage is needed."
            }
        }
        'PBI_OVERLAP' { 'Check whether Premium Per User includes Pro or is an add-on that depends on Pro. Review the assignment source before releasing either license.' }
        'OVERLAPPING' {
            $product = if ($c.OverlappingSkus) { " for $($c.OverlappingSkus)" }
            "Direct and group assignments overlap$product. Keeping only the group assignment could simplify administration if it enables every required service. This does not reduce license spend."
        }
        'LICENSE_ERROR' { 'The license assignment failed. Check the error details and available seats before considering a purchase.' }
        'VIRAL_CLEANUP' { 'A trial or self-service license could cause a provisioning conflict with the paid suite. Confirm whether it is still needed and who assigned it.' }
        { $_ -in 'DUPLICATE','DUPLICATE_REVIEW' } {
            $extra = if ($tag -eq 'DUPLICATE_REVIEW') { ' Some license coverage could not be verified.' }
            $product = if ($meta.FlaggedSkus -contains 'POWER_BI_PRO') { 'Power BI Pro' } else { 'the required services' }
            "Before releasing a separate license, confirm that $product will stay enabled in the suite.$extra"
        }
        'SUITE_INVERSION' { 'Review whether one E5 license can replace the suite and its add-ons while preserving required features.' }
        'ENTRA_P2_DOWNGRADE' { 'Verify privileged roles, identity governance and risk-based Conditional Access requirements before replacing Entra ID P2 with P1.' }
        'E5_CONSOLIDATION' { 'E5 consolidation could simplify administration without lowering the quoted cost. Check which add-ons would still be needed.' }
        'BIZ_PREMIUM_WASTE' { 'Compare Business Standard with Business Premium after accounting for replacement security and device protection. Confirm which policies and services must continue.' }
        'E3_TO_E1' {
            $rank = 2
            $fit = if (-not $mb) { ' Mailbox size needs verification.' } else { $mail }
            if ($many) { "For Office 365 E1, check the 50 GB limit, archive, retention, app protection and security.$fit" }
            else { "Office 365 E1 may fit if web and mobile apps are sufficient.$fit Check the 50 GB limit, archive, retention, Intune app protection and security requirements." }
        }
        'SPO_PLAN_MISMATCH' { "No SharePoint file activity was recorded in $days days. Check whether the user needs SharePoint Plan 2 features." }
        'NEVER_ACTIVATED' {
            if ($combined) {
                if ($otherTags -contains 'FORWARDING_MAILBOX') { $activation = '' }
                elseif (!$c.WebApps -and !$c.MobileApps -and !$c.M365App) { $activation = ' Web and mobile usage is unknown.' }
                "No desktop activation was recorded.$activation Check desktop and remote access.$policies"
            } else { "No desktop Office activations were recorded.$activation$age Confirm remote access and desktop needs.$policies" }
        }
        { $_ -in 'FRONTLINE','FRONTLINE_DOWNGRADE' } {
            if ($tag -eq 'FRONTLINE_DOWNGRADE' -and $c.ODStorageMB -gt 2048) {
                "OneDrive storage ($od) exceeds the proposed 2 GB limit. Review options that preserve the storage the user needs."
            } else {
                $plan = if ($target) { $target } else { 'the proposed plan' }
                if ($many) { "Check $plan eligibility, desktop needs, storage, archive and security requirements.$mail" }
                else { "Check eligibility for $plan, desktop app needs, storage limits and archive requirements.$mail Confirm that required security features would remain available." }
            }
        }
        'FRONTLINE_RESCUE' {
            $size = if ($archive) { "The archive contains $archive." } else { 'Confirm the required archive capacity.' }
            $plan = if ($target) { $target } else { 'the alternative plan' }
            $cost = if ($facts.Monthly -gt 0) { " Proposed purchases cost $(Format-LoaAmount $facts.Monthly) a month." }
            "$size Check whether $plan and the required add-ons preserve the archive, security coverage and app access.$cost"
        }
        'F3_TO_F1' {
            'Before considering F1, verify mailbox and OneDrive needs, delegated access, forwarding and shared mailboxes. Preserve any required mailbox license.'
        }
        'EXO_ONLY_DOWNGRADE' {
            $rank = 1
            $plan = switch ($target) {
                'EXCHANGEENTERPRISE' { 'Exchange Online Plan 2' }
                'EXCHANGESTANDARD' { 'Exchange Online Plan 1' }
                default { 'an Exchange Online plan' }
            }
            $coverage = if ($facts.ReplacementCoverage) { ' The estimate includes replacement coverage.' }
            $files = if (-not $od) { 'OneDrive storage could not be verified.' } else { 'Check OneDrive access.' }
            if ($many) { "Review $plan after $(Format-LoaCount $c.EmailTotal 'email action') in $days days. $files Verify archive and security needs.$coverage" }
            else { "The audit recorded $(Format-LoaCount $c.EmailTotal 'email action') in $days days. $files If only email is needed, review $plan and verify archive and security requirements.$coverage" }
        }
        'BIZ_DOWNGRADE' { 'Business Basic may fit if web apps are sufficient. Check desktop, device and security needs first.' }
        'NON_HUMAN_PREMIUM' { 'Review whether Exchange Online Plan 2 can replace the suite while preserving archive access and policy coverage.' }
        'NON_HUMAN_ADDON' { 'Check whether delegates still rely on the add-on assigned to this resource.' }
        'PURVIEW_UNDERUTILIZED' { 'Review advanced Purview needs alongside other E5 entitlements.' }
        'LOW_TEAMS' { "Review whether the Teams activity recorded in $days days justifies a separate license." }
        'LOW_EXCHANGE' { "Check whether the user still needs a mailbox given the low email volume in $days days." }
        'MAILBOX_STORAGE' {
            if ($otherTags -contains 'NO_ACTIVITY') { 'Check capacity and expected growth.' }
            else { "Review mailbox capacity and expected growth.$mail" }
        }
        'COLD_STORAGE' {
            if ($otherTags -contains 'NO_ACTIVITY') { 'Back up or migrate retained data first.' }
            else { "Review the data that must be retained despite limited activity.$mail" }
        }
        'WORKLOAD_DATA_RISK' { 'Verify storage entitlements and protect retained data before considering a license change.' }
        default { $supported = $false; '' }
    }
    if ($tag -in 'CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE','PIM_COMPLIANCE') {
        $rank = 2
        if (-not $c.IsLicensed) {
            $subject = if ($c.IsSharedMailbox) { 'shared mailbox' } else { 'account' }
            $message = "This $subject is unlicensed. $message"
            if ($ca -and -not $c.MatchedScopedCaPolicy -and $tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED') {
                $message += ' The policies cover all users. An approved exception requires a change to each policy, not just group membership.'
            }
        }
        if ($facts.MailboxUnlicensed) { $message = "Verify licensing for the mailbox itself first. $message" }
        if ($facts.ExcludedCost -gt 0) {
            $message += " The $(Format-LoaAmount $facts.ExcludedCost) annual coverage cost is excluded pending review."
        }
    }
    # Keep branch-specific warnings attached to the option even in a filtered package.
    $phoneBlocked = $meta.TeamsPhoneBlockedSkus -or $facts.PhoneBlocked
    $phoneCheck = 'Verify how phone service and Teams access would continue.'
    $blockers = @(
        if ($facts.CloudPcBlocked) { 'Preserve the Cloud PC prerequisites before changing the suite.' }
        if ($phoneBlocked) { $phoneCheck }
        if ($meta.ExchangeDlpBlockedSkus -or $facts.DlpBlocked) { 'Preserve Exchange data loss prevention coverage.' }
        if ($meta.OneDriveFitBlockedSku) { 'OneDrive storage exceeds the proposed limit.' }
    )
    if ($blockers.Count) {
        $message = 'This change is on hold. ' + ($blockers -join ' ')
        $rank = 0
    } elseif ($meta.RemediationIneligible -or $meta.ConversionBlocked) {
        $message = if ($tag -eq 'NEVER_ACTIVATED') { 'No desktop activation was recorded. Verify policy and calling dependencies before any license change.' }
                   elseif ($tag -eq 'WORKLOAD_DATA_RISK') { $message }
                   else { "Check the conditions in the $($rec.Category) finding before considering any change." }
        $rank = 0
    } elseif ($meta.GraceDeferred) {
        $message = "The license is too recent to assess the full period. Review $($rec.Category) again after the observation window."
        $rank = 1
    }
    if ($rank -eq 0 -and $tag -notin 'INACTIVE_MAILBOX_FREE','UNLICENSED_DATA','UNLICENSED_OD_DATA') { $comparison = $null }
    if ($comparison -gt 0 -and $rec.Savings -eq 0) {
        $message += " The $(Format-LoaAmount $comparison) annual comparison is excluded pending verification."
    }
    $message = ($message -replace ' {2,}',' ').Trim()
    # Contradictory instructions cannot be left in the expanded or filtered text.
    if ($tag -in 'UNLICENSED_DATA','UNLICENSED_OD_DATA','INACTIVE_MAILBOX_FREE') {
        # Retain the source's lifecycle windows and options without presuming a removal date.
        $detail = $detail.Replace('before removing the license','before changing the mailbox').Replace('before license removal','before changing the mailbox')
    } elseif ($tag -eq 'ROOM_EQUIPMENT' -and $c.IsLitigationHold) {
        $detail = $detail.Replace(' Booking-only resource mailboxes require no license at all.', '').Replace(' Booking-only resource mailboxes require no license.', '')
        $detail = $detail.Replace('Option 1: remove the license entirely if this is a booking-only resource with no device. Option 2: replace it with Teams Rooms Basic/Pro if a Teams Rooms device is in use.', 'Keep the required mailbox coverage for bookings. If a Teams Rooms device uses the account, review Teams Rooms Basic or Pro separately.')
    } elseif ($tag -eq 'E3_TO_E1' -and -not $c.M365App) {
        $detail = $detail.Replace('but uses only web/mobile apps (no desktop)', 'but app usage is unverified')
    } elseif ($tag -eq 'GUEST_REVIEW') {
        $detail = $detail.Replace('UserMailbox mailbox','mailbox') -replace '\b1 Conditional Access policy/policies','1 Conditional Access policy' -replace 'policy/policies','policies'
    } elseif ($tag -eq 'ADMIN_REVIEW' -and $Row.'All Tags' -match '(^|; )AUTOMATION_ACCOUNT(;|$)') {
        $detail = $detail.Replace("A common pattern is to fold low-priv roles into the user's primary account rather than maintain a separate licensed admin identity.", 'Verify privileged roles and service dependencies before any change.').Replace('Consider whether daily productivity work should run from a separate non-admin account.', 'Verify which services depend on this administrator account.')
    }
    if ($tag -eq 'LICENSE_ERROR' -and $c.LicenseErrors -and -not $detail.Contains($c.LicenseErrors)) { $detail += " $($c.LicenseErrors)" }
    $moneyKind = if ($rec.ComplianceCost -gt 0) { 'Cost' } elseif ($rec.Savings -gt 0) { 'Candidate' } elseif ($comparison -gt 0) { 'Comparison' } else { 'None' }
    [pscustomobject]@{
        Ordinal=$Ordinal; Tag=$tag; Variant=$facts; Subject=$(if ($tag -eq 'DUPLICATE' -and $meta.FlaggedSkus.Count -eq 1) { $meta.FlaggedSkus[0] } else { $facts.Source }); Target=$target
        Relation=$relation; Evidence=$rec.Text; Warnings=$blockers; PhoneBlocked=$phoneBlocked; PhoneCheck=$phoneCheck; Option=$rec.Category
        MoneyKind=$moneyKind; Summary=$message; Detail=$detail; Supported=$supported
        Rank=$rank; Savings=$rec.Savings; Comparison=$comparison
    }
}

function Get-LoaAccountText {
    param([object[]]$Findings, [pscustomobject]$Row, [UserContext]$Context)
    $tags = @($Findings.Tag)
    $c = $Context
    $savings = $Row.'Estimated Annual Savings (EUR)'
    $cost = $Row.'Estimated Compliance Cost (EUR)'
    $parts = [Collections.Generic.List[string]]::new()
    $details = [Collections.Generic.List[string]]::new()
    $seen = @{}
    $partial = $false
    $hold = ''
    $backup = ''
    $phone = ''
    if ($c.IsLitigationHold) {
        $evidence = $Row.'Mailbox Hold Evidence'
        if ($c.HoldEvidenceState -eq 'Affirmative' -and $c.HoldEvidenceKinds.Count) {
            $kind = if ($evidence -like 'Confirmed: *') { $evidence.Substring(11) }
                    elseif ($c.HoldEvidenceKinds -contains 'LitigationHold') { 'litigation hold' } else { 'hold' }
            $hold = "The mailbox is on $kind. Preserve coverage to prevent data loss."
        } else { $hold = 'A hold or retention marker does not establish what is preserved. Verify coverage first.' }
    } elseif ($Findings.Where({$_.Variant.VerifyHold}, 'First').Count) {
        $hold = if ($c.HasCrossPremisesArchive) { 'Verify hold coverage for the cloud archive before any change.' }
                else { 'Mailbox hold and retention status could not be verified. Check coverage first.' }
    }
    if ($c.HasArchiveMailbox -and ($tags -contains 'NEVER_SIGNED_IN' -or $tags -contains 'DORMANT' -or $tags -contains 'DISABLED_ACCOUNT')) {
        $size = Format-LoaSize $c.ArchiveSizeMB
        $backup = "Back up or migrate the $size archive before any license change." -replace '  ',' '
    }
    $phoneRisk = $Findings.Where({$_.PhoneBlocked}, 'First').Count
    if ($tags -contains 'GUEST_REVIEW' -and ($phoneRisk -or $tags -contains 'TEAMS_PHONE' -or $tags -contains 'TEAMS_PHONE_RIGHTSIZE')) {
        $phone = 'Verify phone coverage under the guest replacement.'
    }
    if ($Findings.Where({$_.Variant.Live}, 'First').Count -and $Findings.Count -gt 1) {
        $phone = 'Phone service is in use. Preserve the active line before changing licenses.'
    }
    $warnings = @($hold,$backup,$phone).Where({$_})
    foreach ($warning in $warnings) { $parts.Add($warning) }

    # Detail order is positional. Only the separate account narrative may change order.
    foreach ($f in $Findings) {
        $prefix = @()
        if ($hold -and $f.Tag -in 'AUTOMATION_ACCOUNT','BACKGROUND_SYNC','ROOM_EQUIPMENT','INACTIVE_HOLD','SHARED_MAILBOX_HOLD','DORMANT','DORMANT_ADMIN','GUEST_REVIEW','TEAMS_UNBUNDLING','E5_VOICE','AUDIO_CONF_SHELFWARE','NEVER_SIGNED_IN','NO_ACTIVITY','ADMIN_REVIEW','NON_HUMAN_PREMIUM','DUPLICATE','DUPLICATE_REVIEW','EXO_ONLY_DOWNGRADE') { $prefix += $hold }
        if ($phone -and $f.Tag -in 'GUEST_REVIEW','TEAMS_UNBUNDLING','E5_CONSOLIDATION','DORMANT','DORMANT_ADMIN','NEVER_SIGNED_IN','NO_ACTIVITY','AUTOMATION_ACCOUNT') { $prefix += $phone }
        if ($backup -and $f.Tag -in 'NEVER_SIGNED_IN','DORMANT','DISABLED_ACCOUNT') { $prefix += $backup }
        $details.Add((@($prefix) + $f.Detail) -join ' ')
        if (-not $f.Supported) { $partial = $true }
    }
    if ($partial) { return @{ Summary=''; Details=$details.ToArray(); Status='Partial' } }

    $ordered = if ($Findings.Count -gt 1) { $Findings | Sort-Object Rank,Ordinal } else { $Findings }
    $alternative = $Findings.Where({$_.Variant.Consolidation -gt 0}, 'First')
    foreach ($f in $ordered) {
        if ($alternative.Count -and $f.Tag -eq 'SUITE_INVERSION') { continue }
        $line = $f.Summary
        if ($f.Variant.Consolidation -gt 0) {
            $route = if ($f.Variant.SwapPreferred) { 'the device license swap' } else { 'E5 consolidation' }
            $line = "E5 consolidation and a Teams Phone license swap are alternatives. The estimate uses $route. Verify device and calling requirements first."
        }
        if ($f.Relation -eq 'Audio' -and $f.Subject -and $f.Target) {
            $key = "$($f.Subject)/$($f.Target)/$($f.Comparison)/$($f.Variant.Proxy)"
            if ($seen[$key]) { continue }
            $seen[$key] = $true
        }
        if ($f.Warnings.Count) {
            $label = switch ($f.Tag) {
                'TEAMS_UNBUNDLING' { 'the edition without Teams' }
                'EXO_ONLY_DOWNGRADE' { 'the email-only option' }
                'NEVER_ACTIVATED' { 'the desktop license change' }
                'E3_TO_E1' { 'the E1 downgrade' }
                'LEGACY_SERVICE' { 'the email client change' }
                default { 'this license change' }
            }
            $line = "Defer $label."
            foreach ($risk in $f.Warnings) {
                if (!$seen[$risk] -and !($phone -and $risk -eq $f.PhoneCheck)) { $line += " $risk" }
                $seen[$risk] = $true
            }
        }
        if ($f.Rank -gt 0) {
            if ($Findings.Count -ge 3) {
                switch ($f.Tag) {
                    'E5_CONSOLIDATION' { $line = 'E5 consolidation offers no lower price.' }
                    'SPO_PLAN_MISMATCH' { $line = 'Check whether SharePoint Plan 2 is needed.' }
                    'PURVIEW_UNDERUTILIZED' { $line = 'Review advanced Purview requirements.' }
                    'DUPLICATE' { if ($f.Subject -eq 'POWER_BI_PRO') { $line = 'Confirm Power BI Pro stays enabled.' } }
                    'TEAMS_PHONE' { if (!$f.Variant.Measured) { $line = 'Verify Teams Phone routing.' } }
                }
            }
            if ($hold -and $f.Tag -eq 'SHARED_MAILBOX_HOLD') { $line = 'Keep Exchange Online Plan 2 or Plan 1 with Archiving.' }
            if ($hold -and $f.Tag -eq 'ROOM_EQUIPMENT') { $line = 'Check whether a Teams Rooms device uses the account or the room is only used for bookings.' }
            if ($f.Tag -eq 'ADMIN_REVIEW' -and ($tags -contains 'DORMANT_ADMIN' -or $tags -contains 'AUTOMATION_ACCOUNT')) { continue }
            if ($f.Tag -eq 'SPO_PLAN_MISMATCH' -and ($tags -contains 'EXO_ONLY_DOWNGRADE' -or $tags -contains 'E3_TO_E1')) { continue }
            if ($f.Tag -eq 'TEAMS_UNBUNDLING' -and $tags -contains 'DORMANT_ADMIN' -and $f.Savings -gt 0) {
                $line = "Keeping the license without Teams could instead save $(Format-LoaAmount $f.Savings) a year."
            }
            if ($f.Tag -eq 'TEAMS_PHONE' -and $phone) {
                if ($f.Variant.Live -or $f.Variant.Direct -gt 0) { continue }
                $line = 'Check whether another provider handles calls.'
            }
            if ($f.Tag -eq 'E5_CONSOLIDATION' -and $phone) { $line = 'E5 consolidation offers no lower price.' }
            if ($f.Tag -eq 'SECURITY_GAP' -and $tags -contains 'DORMANT_ADMIN') { $line = 'Check security needs if retained.' }
        }
        $parts.Add($line)
    }
    if ($savings -gt 0) {
        $amount = Format-LoaAmount $savings
        if ($hold -and $tags -contains 'DORMANT_ADMIN') { $parts.Add("The $amount annual estimate assumes the license can eventually be released.") }
        elseif ($hold -or $backup -or $phone) { $parts.Add("The $amount annual estimate depends on these checks.") }
        elseif ($Findings.Where({$_.Warnings.Count}, 'First').Count) { $parts.Add("Other options could save $amount a year.") }
        else { $parts.Add("Potential annual savings are $amount.") }
    } elseif ("$savings" -ne '' -and ($hold -or $tags -contains 'COPILOT_WATCHLIST' -or $tags -contains 'NEVER_SIGNED_IN')) {
        $parts.Add('No savings are included.')
    }
    if ($cost -gt 0) { $parts.Add("Estimated annual coverage cost is $(Format-LoaAmount $cost).") }
    return @{ Summary=($parts -join ' '); Details=$details.ToArray(); Status='Reviewed' }
}

function New-LoaAssessmentPresentation {
    [CmdletBinding()]
    param([UserContext]$Context, [AllowNull()][AllowEmptyCollection()][Recommendation[]]$Recommendations,
          [pscustomobject]$Row, [string]$ReportPeriod='D90')
    $fallback = @{Summary=''; Details=''; Status='Legacy'}
    try {
        $tagged = @(foreach ($r in $Recommendations) { if ($r.Tag) { $r } })
        if ($null -eq $Context -or $null -eq $Row -or ($tagged.Tag -join '; ') -cne $Row.'All Tags') { return $fallback }
        if (-not $tagged.Count) {
            $summary = if ($Context.IsLicensed) { 'The available data revealed no license issues for this account.' }
                       elseif ($Context.IsAccountEnabled) { 'No license is assigned to this account.' }
                       else { 'Sign-in is blocked and no license is assigned.' }
            if ($Context.MissingDataSourcesStr) { $summary += " Unavailable data includes $($Context.MissingDataSourcesStr)." }
            return @{ Summary=$summary; Details=''; Status='NoFinding' }
        }
        $segments = $Row.Assessment -split ' \| '
        if ($segments.Count -ne $tagged.Count) { return $fallback }
        $findings = for ($i=0; $i -lt $tagged.Count; $i++) {
            if (-not $segments[$i].Trim() -or $segments[$i] -cne $tagged[$i].Text) { return $fallback }
            Get-LoaFindingText -Context $Context -Recommendation $tagged[$i] -Ordinal $i -Row $Row -ReportPeriod $ReportPeriod
        }
        $rendered = Get-LoaAccountText -Findings @($findings) -Row $Row -Context $Context
        if ($rendered.Details.Count -ne $tagged.Count -or $rendered.Summary.Contains(' | ')) { return $fallback }
        foreach ($segment in $rendered.Details) {
            if (-not $segment.Trim() -or $segment.Contains(' | ')) { return $fallback }
        }
        return @{Summary=$rendered.Summary; Details=($rendered.Details -join ' | '); Status=$rendered.Status}
    } catch {
        Write-Verbose "Assessment presentation unavailable at line $($_.InvocationInfo.ScriptLineNumber)."
        return $fallback
    }
}
# The only mutating operation. Establish the header contract even on a failed first row.
function Add-LoaAssessmentPresentation {
    param([UserContext]$Context, [AllowNull()][AllowEmptyCollection()][Recommendation[]]$Recommendations,
          [pscustomobject]$Row, [string]$ReportPeriod)
    foreach ($name in 'Assessment Summary','Assessment Details') {
        $Row.PSObject.Properties.Add([psnoteproperty]::new($name,''))
    }
    try {
        $copy = New-LoaAssessmentPresentation @PSBoundParameters
        $Row.'Assessment Summary' = $copy.Summary
        $Row.'Assessment Details' = $copy.Details
        return $copy.Status
    } catch { return 'Failed' }
}
Export-ModuleMember -Function New-LoaAssessmentPresentation,Get-LoaFindingText,Get-LoaAccountText,Add-LoaAssessmentPresentation
