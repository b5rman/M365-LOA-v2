using module ./Classes.psm1

if (-not (Get-Command Format-LoaLicenseList -ErrorAction SilentlyContinue) -or -not (Get-Command Get-LoaCaEvidenceView -ErrorAction SilentlyContinue)) {
    if ($env:LOA_RUNTIME_HOST -eq 'MemoryV1') {
        Import-LoaMemoryModule 'modules/Helpers.psm1'
    } else {
        Import-Module "$PSScriptRoot/Helpers.psm1" -DisableNameChecking -Force
    }
}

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
    $formatted = if ("$Count" -match '^\d{4,}$') { ([decimal]$Count).ToString('N0',[cultureinfo]::InvariantCulture) } else { $Count }
    return "$formatted $Plural"
}
function Get-LoaScopeText($Value, $Name, $ConfirmedCount) {
    if ($null -ne $ConfirmedCount) {
        if ($ConfirmedCount) { return Format-LoaCount $ConfirmedCount "$Name policy" "$Name policies" }
        return
    }
    $count = 0
    foreach ($s in ($Value -split ';')) { if ($s.Trim() -and $s.Trim() -ne 'BuiltInProtection') { $count++ } }
    if ($count) { return Format-LoaCount $count "$Name policy" "$Name policies" }
}
# Same-run observations only. A null count, an unavailable source and a measured zero
# are deliberately distinct. No queries or changes to the evaluation context.
function Get-LoaTrialProductMap {
    # Use the same verified split even when every seat is assigned. A mixed
    # subscription cannot establish which account uses a trial seat.
    param($Inventory)
    $products=@{}
    foreach ($r in $Inventory) {
        if (!$r.SkuPartNumber -or $r.'Pricing Known' -eq 'False' -or
            "$($r.'Monthly Unit Price (EUR)')" -notmatch '^(?=.*[1-9])\d+(?:[.,]\d+)?$' -or
            "$($r.ConsumedUnits)" -notmatch '^\d+$' -or [int]$r.ConsumedUnits -le 0) { continue }
        $pool=Get-LoaPaidPool -InventoryRow $r
        if ($pool.Split -eq 'Verified' -and $pool.TrialSeats -gt 0 -and [int]$r.ConsumedUnits -le [int]$r.Total) {
            $products[$r.SkuPartNumber]=if ($pool.PaidSeats -eq 0) { 'Trial' } else { 'Mixed' }
        }
    }
    if ($products.Count) {
        # A recorded zero can also mean no price was available. Require the
        # catalogue's free classification as well, and honour archived prices.
        foreach ($r in $Inventory) {
            if ($r.SkuPartNumber -and "$($r.'Monthly Unit Price (EUR)')" -match '^0+(?:[.,]0+)?$' -and
                (Test-SkuRecognisedFree -Sku $r.SkuPartNumber)) {
                $products[$r.SkuPartNumber]='Free'
            }
        }
    }
    $products
}

function Get-LoaTrialEstimateKind {
    param($Row,[hashtable]$TrialProducts)
    if (!$TrialProducts.Count) { return }
    $amount=([string]$Row.'Estimated Annual Savings (EUR)' -replace '[\u20ac\s]','')
    if ($amount -notmatch '^(?=.*[1-9])\d+(?:[.,]\d+)*$') { return }

    # The export records amounts by finding, not by product. A paid add-on
    # beside a trial suite may account for the entire estimate. Only qualify
    # the estimate when every possible source has verified trial evidence.
    $kind=$null
    foreach ($product in ([string]$Row.'Assigned Licenses' -split ';')) {
        $split=$TrialProducts[$product.Trim()]
        if ($split -eq 'Free') { continue }
        if ($split -eq 'Mixed') { $kind='Mixed' }
        elseif ($split -ne 'Trial') { return }
        elseif (!$kind) { $kind='Trial' }
    }
    $kind
}

function New-LoaPresentationEvidence {
    param($Inventory, $Tenant, [bool]$SharePointLoaded)
    $seats = @{}
    $trialProducts = @{}
    foreach ($sku in $Inventory.SubscribedSkus) {
        $key = $sku.SkuPartNumber
        if (!$key) { continue }
        $subscription = if ($Inventory.LkpSubscription) { $Inventory.LkpSubscription[$key] }
        $units = $sku.PrepaidUnits
        if ($seats.ContainsKey($key) -or $subscription.Status -notin 'Enabled','Active' -or
            $sku.CapabilityStatus -in 'Suspended','Deleted','LockedOut' -or
            "$($units.Enabled)" -notmatch '^\d+$' -or "$($units.Warning)" -notmatch '^\d+$' -or
            "$($sku.ConsumedUnits)" -notmatch '^\d+$') {
            $seats[$key] = $null
        } else {
            $total = [long]$units.Enabled + [long]$units.Warning
            $seats[$key] = $total - [long]$sku.ConsumedUnits
            # A free trial beside a paid product cannot explain that product's
            # estimate. Use only a positive price already in the audit catalogue.
            if ($subscription.TrialLicenses -gt 0 -and $sku.ConsumedUnits -gt 0 -and $seats[$key] -ge 0 -and
                $Tenant.SkuData.MonthlyPrices -and $Tenant.SkuData.MonthlyPrices[$key] -gt 0) {
                $pool=Get-LoaPaidPool -Total $total -Consumed $sku.ConsumedUnits -Subscription $subscription
                if ($pool.Split -eq 'Verified' -and $pool.TrialSeats -gt 0) {
                    $trialProducts[$key]=if ($pool.PaidSeats -eq 0) { 'Trial' } else { 'Mixed' }
                }
            }
        }
    }
    if ($trialProducts.Count) {
        foreach ($key in $seats.Keys) {
            if (Test-SkuRecognisedFree -Sku $key -SkuData $Tenant.SkuData) { $trialProducts[$key]='Free' }
        }
    }
    return @{ Seats=$seats; Devices=$Tenant.ManagedDevicesLoaded; Apps=(@($Tenant.AvailableData) -contains 'M365AppUsageData'); Defender=$Tenant.MdoCoverageChecked
        SharePointLoaded=($SharePointLoaded -and $Tenant.AvailableData -contains 'ActivityData')
        Pim=$Tenant.PimDataLoaded; Exchange=$Tenant.ExoDataPopulated; TrialProducts=$trialProducts }
}

function Get-LoaAssignmentText($Errors, $Seats) {
    if (!$Errors) { return 'The assignment failed. The error and available seat count are unknown.' }
    $messages = foreach ($part in ($Errors -split ';')) {
        if (!$part.Trim()) { continue }
        $id, $reason = $part.Trim() -split '\s*:\s*',2
        if (!$reason) { 'The assignment failed. A product-specific cause and available seat count could not be established.'; continue }
        $name = Format-LoaLicenseList $id
        if ($reason -eq 'CountViolation') {
            $count = if ($Seats) { $Seats[$id] }
            if ($null -eq $count -or $count -lt 0) { "$name failed a license count check. An available seat could not be confirmed." }
            elseif (!$count) { "The $name assignment failed the license count check. No seats were available at the time of the audit." }
            else { "The $name assignment failed a count check. The inventory reported $(Format-LoaCount $count seat) available. Reservations and eligibility still apply." }
        } elseif ($reason -eq 'ProhibitedInUsageLocationViolation') {
            "The $name assignment failed because of a usage location restriction."
        } elseif ($reason -in 'MutuallyExclusiveViolation','DependencyViolation') {
            "The $name assignment conflicts with another service or lacks a prerequisite."
        } else { "The $name assignment failed. The recorded error does not establish a shortage." }
    }
    $messages -join ' '
}

function Get-LoaMailActivity($Context, $Days) {
    if ($Context.MissingDataSources -contains 'EmailActivity') { return ' Email activity was unavailable.' }
    $observations = foreach ($metric in 'Receive','Send','Read') {
        $value = $Context."Email$metric"
        if ($value -gt 0) {
            $verb = switch ($metric) { Send { 'sent' } Receive { 'received' } Read { 'read' } }
            "$(Format-LoaCount $value message) $verb"
        }
    }
    if ($observations) {
        $line = " The audit recorded $($observations -join ', ') in $Days days."
        if ($Context.EmailReceive -and !$Context.EmailSend -and !$Context.EmailRead) {
            $line += if ("$($Context.Email.'Send Count')" -match '^0+$' -and "$($Context.Email.'Read Count')" -match '^0+$') {
                ' No sends or reads were recorded.'
            } else { ' Receipt alone does not establish user activity.' }
        }
        return $line
    }
    if ($Context.EmailTotal) { return " The audit recorded $(Format-LoaCount $Context.EmailTotal message) sent or received in $Days days." }
    if ("$($Context.Email.'Receive Count')" -match '^0+$' -and "$($Context.Email.'Send Count')" -match '^0+$' -and "$($Context.Email.'Read Count')" -match '^0+$') {
        return " No messages were sent, received or read in $Days days."
    }
    return ''
}

function Get-LoaGuestComparison($Current, $Replacement) {
    if ($null -eq $Replacement -or $null -eq $Current) { return '' }
    $price = Format-LoaAmount $Replacement
    $now = Format-LoaAmount $Current
    if ($Replacement -eq $Current) { return " The replacement costs the same at $price a year." }
    if ($price -eq $now) { return " Both prices show $price per year. There is no difference at the displayed precision." }
    $direction = if ($Replacement -gt $Current) { 'more' } else { 'less' }
    return " The replacement costs $price a year, $direction than the current $now."
}

function Get-LoaActionName($Tag, $Products, $Target) {
    switch ($Tag) {
        'DUPLICATE' { if ($Products) { "the separate $Products assignment" } else { 'duplicate coverage' } }
        'DUPLICATE_REVIEW' { 'the potential duplicate' }
        'NON_HUMAN_ADDON' { if ($Products) { "the $Products add-on" } else { 'the resource add-on' } }
        'FRONTLINE' { if ($Target) { "the move to $Target" } else { 'the Frontline option' } }
        'FRONTLINE_DOWNGRADE' { if ($Target) { "the move to $Target" } else { 'the Frontline option' } }
        'FRONTLINE_RESCUE' { 'the alternative with archive coverage' }
        'E3_TO_E1' { 'the move to Office 365 E1' }
        'BIZ_DOWNGRADE' { 'the Business Basic option' }
        'BIZ_PREMIUM_INVERSION' { 'Business Premium consolidation' }
        'DORMANT_ADMIN' { 'the administrator license' }
        'TEAMS_UNBUNDLING' { 'the edition without Teams' }
        'EXO_ONLY_DOWNGRADE' { 'the email-only option' }
        'NEVER_ACTIVATED' { 'the desktop license change' }
        'LEGACY_SERVICE' { 'the email client change' }
        'FORWARDING_MAILBOX' { 'the change to a mail contact' }
        'SUITE_INVERSION' { 'E5 consolidation' }
        'PBI_SHELFWARE' { 'Power BI Pro reassignment' }
        'SHARED_MBX_CANDIDATE' { 'shared mailbox conversion' }
        'GUEST_REVIEW' { 'the guest license' }
        'TEAMS_PHONE_RIGHTSIZE' { 'the Teams Phone replacement' }
        'COPILOT_RECLAIM' { 'the Copilot assignment' }
        'INACTIVE_ADDON' { if ($Products) { "the $Products assignment" } else { 'the separate add-on' } }
        'DORMANT' { 'license reassignment' }
        'NEVER_SIGNED_IN' { 'license reassignment' }
        'DISABLED_ACCOUNT' { 'license reassignment' }
        'BACKGROUND_SYNC' { 'license reassignment' }
        'SHARED_MAILBOX' { 'the mailbox assignment' }
        'DISABLED_SHARED_MAILBOX' { 'the mailbox assignment' }
        { $_ -in 'CPC_DORMANT','CPC_LOW_USAGE','CPC_NEVER_SIGNED_IN' } { 'the Cloud PC option' }
        { $_ -in 'E5_VOICE','AUDIO_CONF_SHELFWARE' } { 'the Audio Conferencing option' }
    }
}

function Get-LoaArchiveGap([string]$Text) {
    # An unread expansion setting or an additional archive does not invalidate
    # positive evidence that an archive exists. Keep those gaps specific.
    @{
        Status = $Text -match ('(?<!auto-expanding )(?<!additional )\barchive (?:status|state) could not be (?:verified|checked)\b' +
            '|\bcould not verify the mailbox''s hold or archive (?:state|status)\b')
        Expansion = $Text -match '\bauto-expanding archive (?:state|status) could not be (?:verified|checked)\b'
        Additional = $Text -match '\badditional archive (?:state|status) could not be (?:verified|checked)\b'
    }
}

function Format-LoaDeviceDetail([string]$detail) {
    # Use only the options already selected by card 028. Do not infer scope from account activity.
    $path = ' Typical path: exclude the account from CA/MDO policy scope after an administrator has reviewed its security requirements; alternative: license up with (Entra ID P[12](?: \+ MDO P1)?|MDO P1) if scope exclusion isn''t feasible \(a plan that includes the same entitlement also qualifies\)\.'
    if ($detail -cmatch $path) {
        $plans = $Matches[1].Replace('MDO P1','Microsoft Defender for Office 365 Plan 1').Replace(' + ',' and ')
        $detail = $detail.Replace($Matches[0]," Consider $plans or equivalent coverage to maintain these protections.")
        $detail = $detail.Replace(' CA polic',' Conditional Access polic').Replace(' MDO polic',' Defender for Office 365 polic')
    }
    return $detail
}

# Apply the same evidence-preserving phrases on fresh and archived detail.
function Format-LoaCoverageDetail([string]$detail) {
    $detail = $detail -replace 'Review whether assigning (?:the required licenses|Entra ID P[12]|MDO P1) or excluding this (?:user|mailbox) from (?:policy scope|the risk-based CA policy|the CA policies) is the appropriate action\.', 'Consider how to close the licensing gap while maintaining protection.'
    $detail = $detail.Replace('Purchasing Entra ID P1 for a disabled, license-less account is rarely realistic -- review the CA policy scope.', 'Consider reviewing the policy scope.')
    $detail = $detail.Replace('The policies still apply to the account technically; however, purchasing ', 'The policies still apply to this account. Purchasing ')
    $detail = $detail.Replace('Purchasing Entra ID P1 for a license-less account is rarely realistic -- review whether the account can be excluded.', 'Consider licensing the account. Any approved exception must preserve the required protection.')
    $detail = $detail -replace 'Purchasing (?:Entra ID P[12](?: and MDO P1)?|MDO P1) for a (?:disabled, )?license-less account is rarely realistic -- review whether excluding it from [^.]+\.', 'Consider reviewing policy scope and licensing needs while maintaining protection.'
    $detail = $detail.Replace(" -- the lever is removing the account from the assigning group or from the policy's include list, depending on how it is targeted.", '.')
    $detail = $detail.Replace('All of the listed CA policies target all users, so excluding this account requires an explicit per-policy exclusion rather than a group change.', 'All listed Conditional Access policies target all users.')
    $detail = $detail.Replace('This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here -- if the license is reclaimed, removing the account from the policy or role assignment that creates this requirement is more realistic than purchasing the entitlement for it.', 'No compliance cost is included here because the account is also flagged for license removal. If the account stays in use, its protection still needs coverage.')
    $detail = $detail.Replace('This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here -- if the license is reclaimed, removing the enrollment is more realistic than purchasing an Intune entitlement for an unlicensed account.', 'No compliance cost is included here because the account is also flagged for license removal. Active devices still need management coverage.')
    $detail.Replace('If the policy applies, consider whether licensing the account or excluding it from policy scope is appropriate.', 'If the policy applies, consider how to cover it while preserving protection.')
}

function Format-LoaRecoveryDetail([string]$Text,[string]$Tag,[bool]$Recovery,[Nullable[bool]]$Booked = $null) {
    if ($Tag -eq 'DISABLED_ACCOUNT') {
        $decision = if ($Recovery) { 'Consider reassigning the license after protecting required data and services.' }
                    else { 'Reassignment depends on continued access to required services and data.' }
        return $Text.Replace('Account sign-in is blocked, no litigation hold detected.', 'Sign-in is blocked. The audit detected no litigation hold.').Replace('Review whether the license can be removed to reduce costs.', $decision)
    }
    $role = 'Consider whether these roles are still required for administration or emergency access.'
    if ($Recovery) { $role += ' Consider reassigning the license if required services can continue.' }
    $Text = $Text.Replace('This is an opportunity to tighten access controls. ', '')
    # The following Dynamics clause can refer to this card's own figure,
    # including when other findings contribute to the account estimate.
    $amount = if (!$Text.Contains('in this figure')) { '' }
              elseif ($Booked -eq $false -or $Text.Contains('No saving is claimed')) { 'For comparison only, the original figure is $1. ' }
              elseif ($Booked) { 'The estimate for this finding is $1. ' }
              else { 'The original figure for this finding is $1. ' }
    $Text = $Text -replace 'This represents both unused license spend \(([^)]+)\) and an opportunity to tighten access controls\. ', $amount
    $Text = $Text.Replace('Consider removing the admin role or reassigning the license once this mailbox, which received mail in the reporting period, is confirmed not to be an alert or notification address.', "Incoming mail may include alerts. Preserve alert delivery. $role")
    $Text.Replace('Consider removing the admin role or reassigning the license.', $role)
}

# Copy only a reminder already owned by this card. A quiet call log by
# itself says nothing about assigned numbers or a person's need for Teams.
function Test-LoaRemovalPhoneReminder($Recommendation,$Context,$Row) {
    if ($Recommendation.Tag -notin 'DISABLED_ACCOUNT','DORMANT','DORMANT_ADMIN','NEVER_SIGNED_IN' -or
        $Recommendation.Savings -le 0 -or $Recommendation.Confidence -ne 'Review' -or
        $Recommendation.Metadata.TeamsPhoneBlockedSkus -or $Recommendation.Metadata.Presentation.PhoneBlocked -or
        $Row.'Disabled Plans' -match '(?:^|;)\s*(?:MCOEV|TEAMS1)\s*(?:;|$)') { return $false }
    $stamps = @($Context.TelephoneActivityEvidence, $Row.'Telephone Activity Evidence' | Where-Object { $_ })
    if (!$stamps.Count -or ($stamps -cne "No calls recorded $([char]0x2014) complete")) { return $false }

    $text = [string]$Recommendation.Text
    $current = ' No PSTN or Direct Routing calls were recorded during the period checked, so before switching verify that no assigned telephone number or operational phone service depends on Teams.'
    $prior = ' No PSTN or Direct Routing calls were recorded during the period checked. Before switching, verify that no assigned telephone number or operational phone service depends on Teams.'
    if ([regex]::Matches($text,'No PSTN or Direct Routing calls were recorded').Count -ne 1) { return $false }
    foreach ($note in $current,$prior) {
        $at = $text.IndexOf($note,[StringComparison]::Ordinal)
        if ($at -lt 1 -or [char]::IsWhiteSpace($text[$at-1])) { continue }
        $body = $text.Remove($at,$note.Length)
        $mark = [regex]::Match($body,' (IMPORTANT: |CAUTION: |NOTE: |Potential (annual )?savings: )')
        if ($mark.Success) { return $at -eq $mark.Index }
        return $at -eq $body.TrimEnd().Length
    }
    return $false
}

function Get-LoaReleaseText($Release) {
    # A duplicate that cannot stay with the plan another card books either (Helpers' Set-LoaDuplicateClaimNotWithTarget).
    if (!$Release) { return '' }
    if (!$Release.Verified) { return "$($Release.List) cannot be kept with $($Release.Target)." }
    "Consider releasing $($Release.List): $(if ($Release.One) { 'it is' } else { 'they are' }) not needed today and cannot be kept with $($Release.Target)."
}

function Get-LoaFindingText {
    param([UserContext]$Context, [Recommendation]$Recommendation, [int]$Ordinal, [pscustomobject]$Row, [string]$ReportPeriod,
          [hashtable]$Evidence, [hashtable]$ArchiveGap = (Get-LoaArchiveGap ($Row.Assessment ?? $Recommendation.Text)))
    $c = $Context
    $rec = $Recommendation
    $tag = $rec.Tag
    $meta = $rec.Metadata ?? @{}
    $facts = $meta.Presentation ?? @{}
    # Cards without structured hold evidence still carry disclosures from
    # Get-HoldDisclosure and the scenario's own route. Match only explicit
    # gaps, never a routine reminder or a zero saving.
    $verifyHold = $facts.VerifyHold -or $rec.Text -match (
        '\bhold(?:, retention and archive| and (?:auto-expanding )?archive)? (?:status|state)(?: and (?:mailbox use|any additional archive state))? could not be (?:verified|checked)\b' +
        '|\bhold state cannot be read from Microsoft 365\b|\bcould not verify the mailbox''s hold or archive (?:state|status)\b')
    $target = $facts.Target
    # A later hold can withdraw the proposed move after the scenario recorded its display name.
    if ($facts.CloudPcTarget -and ($rec.Savings -le 0 -or $tag -eq 'FRONTLINE_BLOCKED')) { $target = $null }
    $days = $ReportPeriod.TrimStart('D','d')
    $mb = Format-LoaSize $c.MailboxSizeMB
    $archive = Format-LoaSize $c.ArchiveSizeMB
    $od = Format-LoaSize $c.ODStorageMB
    $caView = Get-LoaCaEvidenceView $c
    $ca = Get-LoaScopeText $caView.General.Labels 'Conditional Access' $caView.General.Count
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
    $data = if ($c.ODFileCount -gt 0) { " Protect $(Format-LoaCount $c.ODFileCount 'OneDrive file') through backup or transfer." }
            elseif ($c.ODStorageMB -gt 0) { " Preserve $od in OneDrive through backup or transfer." }
    $background = if ("$($c.DaysSinceNonInteractive)" -ne '') { " A background sign-in occurred $(Format-LoaCount $c.DaysSinceNonInteractive day) ago." }
    # Report the explicit archive warning at account level, even on a deferred
    # change. A negative usage-report flag cannot clear the Exchange warning.
    $archiveNote = if ($c.HasArchiveMailbox -or $c.HasCrossPremisesArchive -or $c.ArchiveSizeMB -gt 0 -or $c.ArchiveStatus -eq 'Active') {
        ' Any change would need to preserve the active archive.'
    } elseif ($ArchiveGap.Status -or $ArchiveGap.Expansion -or $ArchiveGap.Additional) { '' }
    elseif ($c.MailboxHasArchive -in 'False','No') { ' No active archive was reported.' }
    elseif ($c.MailboxLocation -ne 'None') { ' Archive status is unknown.' }
    $holdNote = if ($c.HoldEvidenceState -eq 'None' -and !$c.IsLitigationHold) { ' No hold marker was detected.' }
    # Audit finding 28: a card that names the calendar counts has its summary name them too. Only a positive count is use
    # (Get-LoaCalendarUseReading), and only the counts the card itself prints are repeated: a card that leaves the calendar
    # out (a blocked conversion, a quiet calendar) gets no sentence here.
    $calendarReading = Get-LoaCalendarUseReading -Ctx $c
    $calendarCounts = if ($calendarReading.Used) { Get-LoaCalendarUsePhrase -Reading $calendarReading }
    $calendar = if ($calendarCounts -and "$($rec.Text)".Contains($calendarCounts)) { " The calendar recorded $calendarCounts in $days days." } else { '' }
    $products = if ($meta.FlaggedSkus) { (Format-LoaLicenseList ($meta.FlaggedSkus -join '; ')) -replace '; ', ', ' }
    $detail = $rec.Text
    $otherTags = $Row.'All Tags' -split '; '
    # A zero-size usage row alone does not establish a guest mailbox.
    # Respect an explicit non-cloud location even on a reconstructed context.
    $guestSizeKnown = $mb -and $c.MailboxLocation -notin 'None','OnPremises' -and
        ($c.MailboxSizeMB -gt 0 -or ($c.MailboxType -and $c.MailboxType -ne 'None'))
    $combined = $otherTags.Count -gt 1
    $many = $otherTags.Count -ge 3
    if ($combined -and $otherTags -match '^(CA_COMPLIANCE|CA_MDO_COMBINED|MDO_COMPLIANCE)$') { $policies = '' }
    $rank = 4
    $supported = $true
    $comparison = $facts.Comparison
    $relation = ''
    $protectedRole = $tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE','MDO_COMPLIANCE','BUNDLE_OPPORTUNITY' -and
        (($c.IsAdmin -and -not $c.IsLowPrivAdmin) -or (Test-LoaAdminStatusUnresolved -Ctx $c -HighPrivilegeOnly))
    $protectSignIn = $protectedRole -and $tag -notin 'BUNDLE_OPPORTUNITY','MDO_COMPLIANCE'
    # A companion card's amount cannot justify this card's recovery advice.
    $recovery = $rec.Savings -gt 0 -and !$verifyHold -and !$c.IsLitigationHold -and !$meta.RemediationIneligible -and !$meta.ConversionBlocked
    if ($tag -in 'DORMANT_ADMIN','DISABLED_ACCOUNT') {
        $detail = Format-LoaRecoveryDetail $detail $tag ($recovery -and !$meta.TeamsPhoneBlockedSkus -and !$facts.PhoneBlocked) ($rec.Savings -gt 0)
    }
    if ($tag -eq 'INTUNE_ENROLLMENT_GAP') { $detail = Format-LoaCoverageDetail $detail }
    $message = switch ($tag) {
        'CA_COMPLIANCE' {
            if ($ca) { "The audit found $ca without detected Entra ID P1 coverage." }
            else { 'Conditional Access coverage requires review. The affected policy count is unavailable.' }
        }
        'CA_MDO_COMBINED' {
            if ($ca -and $mdo) { "The audit found $scope without detected Entra ID P1 and Defender for Office 365 Plan 1 coverage." }
            else { 'The audit flagged gaps in Conditional Access and incoming mail protection. The full policy scope is uncertain.' }
        }
        'MDO_COMPLIANCE' {
            $lead = if ($mdo) { "The audit identified $mdo covering incoming mail." } else { 'Incoming mail protection was flagged for review.' }
            "$lead Defender for Office 365 Plan 1 coverage was not detected."
        }
        'RISK_CA_COMPLIANCE' {
            $risk = Get-LoaScopeText $caView.Risk.Labels 'risk-based Conditional Access' $caView.Risk.Count
            if (!$risk) { $risk = 'risk-based Conditional Access' }
            "The audit found $risk without detected Entra ID P2 coverage."
        }
        'PIM_COMPLIANCE' {
            'The audit identified privileged access without detected licensing for Privileged Identity Management. Preserve emergency access while the role owner assesses continued eligibility.'
        }
        'SECURITY_GAP' {
            $devices = if ($Evidence.Devices -eq $true -or $c.ManagedDeviceCount -gt 0) {
                " The audit found $(Format-LoaCount $c.ManagedDeviceCount 'Intune-enrolled device')."
            } else { ' Device enrollment is unverified.' }
            $gap = if ($c.MailboxLocation -eq 'None') { 'endpoint protection' } else { 'email and endpoint protection' }
            if ($many) { "Business Premium is a separate option for $gap.$devices" }
            else { "The assigned plan leaves a gap in $gap.$devices Business Premium or separate Defender licenses may help if existing controls are insufficient." }
        }
        'DISABLED_ACCOUNT' {
            $rank = 1
            $protection = if ($mdo) { ' Defender protection for incoming mail still matters.' }
            $unmeasured = if (!$mb -and !$mail) { ' Mailbox size is unknown.' }
            $delivery = if ($c.EmailReceive -gt 0) { ' Incoming mail was recorded.' }
            $decision = if ($recovery) { 'Consider reassigning the license once required data and services are protected.' }
                        else { 'Keep coverage for required data and services.' }
            "Sign-in is blocked.$background$mail$unmeasured$delivery$holdNote$data$policies$protection $decision"
        }
        'DISABLED_ACCOUNT_REVIEW' {
            $rank = 0
            "Sign-in is blocked.$mail$data Keep the license until retention and service requirements are resolved."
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
            } elseif ($facts.TypeUnknown) {
                $storage = if ($c.MailboxSizeMB -gt 51200) { 'At this size even a shared or resource mailbox requires a license.' }
                           else { 'A shared or resource mailbox may already qualify for unlicensed use.' }
                $files = if ($facts.OneDrive) { ' Review retention for OneDrive files separately.' }
                "$lead The mailbox type is unknown. $storage Establish the type before assessing deletion risk or conversion.$files"
            } else {
                $both = if ($tag -eq 'UNLICENSED_DATA' -and $facts.Mail -ne $false -and ($c.ODFileCount -gt 0 -or $c.ODStorageMB -gt 0)) { ' Mailbox conversion would not protect OneDrive files.' }
                "$lead Data may be at risk of permanent deletion. Check retention, hold status and backup options urgently. The remaining time cannot be determined from this audit.$both"
            }
        }
        { $_ -in 'DORMANT','DORMANT_ADMIN','STALE_SIGNIN' } {
            $bg = $background
            if ($bg -and "$($c.DaysSinceNonInteractive)" -eq "$($c.DaysSinceSignIn)") {
                $signIn = "The last interactive and background sign-ins were $(Format-LoaCount $c.DaysSinceSignIn day) ago."
                $bg = ''
            }
            $history = if ("$($c.DaysSinceLastWorkloadActivity)" -ne '') {
                " The last recorded $($c.LastWorkloadActivitySource) activity was $(Format-LoaCount $c.DaysSinceLastWorkloadActivity day) ago."
            } elseif ($tag -eq 'STALE_SIGNIN') { " Workload activity continued during the $days-day review." }
            elseif ($null -eq $c.ActiveUser -and -not $c.EmailReceive) { ' Workload history was unavailable.' }
            else { '' }
            if ($tag -eq 'DORMANT_ADMIN') {
                $rank = 1
                $roles = @($c.AdminRoles -split '\s*[,;]\s*' | Where-Object { $_.Trim() })
                $role = if ($roles.Count) { $roles[0] } else { 'administrator' }
                $duty = if ($roles.Count -gt 1) {
                    $eligible = if ($c.AdminRoles -match '\(PIM-eligible\)$') { ' (PIM-eligible)' }
                    "the $($roles.Count) administrator roles$eligible"
                } else { "the $role role" }
                $alert = if ($c.EmailReceive -gt 0) { ' Check whether incoming mail includes alerts.' }
                $paid = if ($c.AnnualCost -eq 0 -and !$rec.Savings -and !$Row.'Estimated Annual Savings (EUR)') {
                    if ($c.LicenseFriendly -match 'Free' -and $c.SkuList.Count -eq 1) { " $($c.LicenseFriendly) carries no saving." }
                    else { ' No license saving is included.' }
                }
                if ($recovery) {
                    "$signIn$bg$alert$history Consider reassigning the license if services, $duty and emergency access remain covered."
                } else {
                    "$signIn$bg$alert Consider whether to retain $duty for administration or emergency access.$history$paid"
                }
            } elseif ($tag -eq 'STALE_SIGNIN') {
                $access = if ($c.EmailClientsStr -match 'Outlook Mobile' -or $c.MobileApps -contains 'Outlook') { ' Outlook mobile activity indicates continued access.' }
                          elseif ($c.MobileApps) { ' Mobile app activity indicates continued access.' }
                          else { ' The sign-in date alone cannot establish inactivity.' }
                "$signIn$bg$history$calendar$access Consider retaining access while that activity continues."
            } else {
                $next = if ($recovery) { 'Consider reassigning the license if seasonal and automated access are no longer needed.' }
                        else { 'Reassignment depends on whether seasonal or automated access is still needed.' }
                "$signIn$bg$history$calendar$data $next$policies"
            }
        }
        'NEVER_SIGNED_IN' {
            $created = if ("$($c.DaysSinceAccountCreated)" -ne '') { "The account was created $(Format-LoaCount $c.DaysSinceAccountCreated day) ago." }
                       else { 'The creation date is unknown and older sign-ins may be missing.' }
            $rank = 1
            $traffic = if ($c.EmailReceive -or $c.EmailSend -or $c.EmailRead) { Get-LoaMailActivity $c $days }
            if (!$c.AccountCreatedDate -and $null -ne $c.DaysSinceAccountCreated -and "$($c.DaysSinceAccountCreated)" -ne '') {
                $created = "Reported age is $(Format-LoaCount $c.DaysSinceAccountCreated day). The creation date is unverified."
            }
            $next = if ($recovery) { 'If onboarding was cancelled, consider reassigning the license after protecting required data and services.' }
                    else { 'Preserve required data and services if onboarding is no longer planned.' }
            "No interactive sign-in is on record. $created$background$traffic$calendar$mail$data $next$policies"
        }
        'ONBOARDING_WATCH' {
            $received = if ($c.EmailReceive) { " It received $(Format-LoaCount $c.EmailReceive message). Incoming mail alone does not establish use." }
            $timing = if ("$($c.DaysSinceAccountCreated)" -ne '') { " at $(Format-LoaCount $c.DaysSinceAccountCreated day)" }
            "This account may still be awaiting onboarding$timing.$received Allow time for onboarding and reassess access after the planned start date."
        }
        'AUTOMATION_ACCOUNT' {
            $rank = 1
            $roles = if ($c.AdminRoles) { " Its roles include $(($c.AdminRoles -split ';')[0])." }
            "$signIn$roles $($c.NiEvidence) The service owner can verify what depends on this account and whether a workload identity would work."
        }
        'BACKGROUND_SYNC' {
            $sync = if ($c.ODSynced -gt 0) { "OneDrive synced $(Format-LoaCount $c.ODSynced file) in the background." }
                    else { 'The audit flagged possible background sync.' }
            "$sync $signIn$(if (!$c.Email) { ' Email activity is unverified.' }) Sync alone cannot establish abandonment.$data"
        }
        'NO_ACTIVITY' {
            $option = if ($target) { " Review whether $target covers those needs." }
                      elseif ($meta.RightSizeTargetSku) { ' Check whether a smaller plan covers those needs.' }
            if ($Evidence.Apps -eq $false -or $rec.Text -like '*Microsoft 365 Apps usage report was not collected*') {
                "$signIn No email, Teams, OneDrive or SharePoint activity was recorded in $days days. Microsoft 365 app usage is unmeasured because the Apps report was not collected.$mail Any change depends on whether the account still needs those apps and services.$option"
            } else {
                "$signIn No Microsoft 365 workload activity was recorded in $days days.$mail Confirm which services and stored data are still needed.$option"
            }
        }
        'NO_APP_CLIENT' { 'Service activity was recorded without corresponding app use. Check whether delegated access, forwarding or background syncing explains it.' }
        'ADMIN_REVIEW' {
            $rank = 2
            $email = Get-LoaMailActivity $c $days
            $licenses = if ($c.LicenseFriendly -and $c.LicenseFriendly -notmatch '^[A-Z0-9_+]+$') { " ($($c.LicenseFriendly))" }
            if ($combined) { "Preserve administrator access and any mailbox used for alerts.$email" }
            elseif ($c.AdminRoles -match 'Directory Synchronization Accounts') { "This role suggests a directory synchronization dependency.$email Preserve required services and alerts." }
            else { "This administrator account has productivity licenses$licenses.$email Consider separating daily work from privileged access while preserving alerts and emergency access." }
        }
        'GUEST_REVIEW' {
            $rank = 1
            $cost = if ($c.AnnualCost -gt 0 -and $Row.'All Tags' -eq $tag) { " The estimated annual license value is $(Format-LoaAmount $c.AnnualCost)." }
            $unknown = if ($c.MailboxLocation -eq 'Unknown' -and !$guestSizeKnown) { ' Mailbox coverage is unverified.' }
            $pricing = Get-LoaGuestComparison $c.AnnualCost $facts.GuestReplacement
            if ($pricing) { $cost = '' }
            if (!$guestSizeKnown -or 'EXO_KIOSK' -in $otherTags -or 'SHARED_MAILBOX_RETAIN' -in $otherTags) { $mail = '' }
            $guestOption = 'The alternative with Exchange Online Plan 1 and a possible Entra ID P1 replacement would cost more.'
            if ('MAILBOX_STORAGE' -in $otherTags -and $c.MailboxSizeMB -gt 2048 -and
                $c.EffectiveSkuSet -and $c.EffectiveSkuSet.Contains('EXCHANGEDESKLESS') -and
                !$c.EffectiveSkuSet.Contains('EXCHANGESTANDARD') -and !$c.EffectiveSkuSet.Contains('EXCHANGEENTERPRISE') -and
                $rec.Text.Contains($guestOption)) {
                $mail = ''
                $pricing = " The mailbox exceeds the 2 GB limit. $guestOption"
            }
            $services = if ($c.MailboxLocation -eq 'None') { 'Power Platform' } else { 'mailbox and Power Platform' }
            $advice = if ($rec.Tier -eq 1 -and $recovery) {
                "Consider reassigning the license if the guest sponsor confirms required services can continue, including $services access."
            } else { "The guest sponsor can confirm ongoing access needs, including $services use." }
            "$advice$mail$unknown$cost$pricing"
        }
        { $_ -in 'SHARED_MAILBOX','SHARED_MAILBOX_RETAIN','DISABLED_SHARED_MAILBOX' } {
            $rank = 1
            $disabled = if (-not $c.IsAccountEnabled -or $tag -eq 'DISABLED_SHARED_MAILBOX') { 'Sign-in is blocked. ' }
            $incoming = if ($c.EmailReceive) { " The mailbox received $(Format-LoaCount $c.EmailReceive message) in $days days." }
            $security = if ($mdo) { " Preserve incoming mail protection under $mdo. Standalone Defender for Office 365 Plan 1 may provide coverage." }
                        elseif ($Evidence.Defender -eq $true -and $c.MdoSharedDomainOk) { ' No additional Defender policy was detected.' }
            $size = if ($mb) { " The shared mailbox uses $mb." } else { ' Shared mailbox size is unknown.' }
            if ($c.HasArchiveMailbox -or $c.HasCrossPremisesArchive -or $c.ArchiveSizeMB -gt 0 -or $c.ArchiveStatus -eq 'Active') {
                $amount = if ($archive) { " ($archive)" }
                "$($disabled)The shared mailbox has an active archive$amount. Keep archive coverage in place.$incoming$security$data"
            } elseif ($tag -eq 'SHARED_MAILBOX_RETAIN') { "$($disabled)Keep shared mailbox coverage until the restriction is resolved.$size$archiveNote$security" }
            else {
                $next = if ($recovery) { 'Consider reassigning the license if delegate access, retention and protection can continue.' }
                        else { 'Keep coverage for delegate access, retention and protection.' }
                "$disabled$($size.Trim())$incoming$archiveNote$holdNote$security$data $next"
            }
        }
        'SHARED_MBX_CANDIDATE' {
            $sizeGap = if ($c.MissingDataSources -contains 'MailboxUsage') { 'Mailbox size is unverified. ' }
            $alt = if ($facts.Alternative -gt 0) { " The alternative without Defender protection ($(Format-LoaAmount $facts.Alternative) a year) needs separate approval." }
            $traffic = if ($c.MissingDataSources -contains 'EmailActivity') { 'Email activity is unverified.' }
                       else { "The mailbox received $(Format-LoaCount $c.EmailReceive message) in $days days." }
            $basis = "$sizeGap$traffic$calendar$mail$archiveNote$data"
            if ($alt) { "$basis The shared mailbox estimate assumes continued Defender coverage.$alt" }
            else { "$basis Conversion depends on continued delegate access and protection without direct sign-in." }
        }
        'EXO_SHELFWARE' { "No mail activity was recorded in $days days. Check forwarding, delegated access and retention before considering conversion to a shared mailbox. License removal risks permanent deletion." }
        'FORWARDING_MAILBOX' {
            $route = if ($c.ForwardingIsExternal) { 'externally' } else { 'internally' }
            "This mailbox forwards mail $route.$activation Check the destination and preserve other required services before considering a mail contact."
        }
        'LEGACY_SERVICE' { "The recorded email client is $($c.EmailClientsStr). The application owner can confirm authentication and protocol needs before comparing Exchange plans." }
        'EXO_KIOSK' { $fit = if ($mb) { "The mailbox uses $mb against the proposed 2 GB limit." } else { 'Mailbox size is unknown against the proposed 2 GB limit.' }
            "$fit$archiveNote Exchange Kiosk may fit if web access is sufficient and the client and growth requirements are met." }
        'ROOM_EQUIPMENT' {
            $rank = 1
            'Confirm whether this account is used only for bookings or by a Teams Rooms device. Preserve any required mailbox coverage.'
        }
        'OD_KIOSK_WASTE' {
            $usage = if ($od) { "OneDrive uses $od against the 2 GB limit." } else { 'OneDrive usage is unknown against the 2 GB limit.' }
            "$usage Shared storage or a larger plan may suit future needs."
        }
        'INACTIVE_ADDON' {
            if ($facts.Product -eq 'Audio Conferencing') {
                if ($facts.Measured -eq $false) { 'Dial-in activity is unverified. Confirm the need for Audio Conferencing before considering any change.' }
                else { "No meeting dial-ins were recorded in $($facts.Days) days. Confirm whether participants still need to join meetings by phone." }
            } else {
                $product = if ($meta.FlaggedSkus) { (Format-LoaLicenseList ($meta.FlaggedSkus -join '; ')) -replace '; ', ', ' } else { 'the add-on' }
                "Review current and planned use of $product before considering reassignment."
            }
        }
        'TEAMS_PHONE' {
            if ($facts.Live -and $facts.Direct -le 0) { 'Phone calls were recorded. Preserve the active line and verify routing before any change.' }
            elseif ($facts.Measured -and $facts.Direct -gt 0) {
                "The log shows $(Format-LoaCount $facts.Direct 'Direct Routing call') in $($facts.Days) days. Teams Phone is in use."
            } elseif ($facts.Measured -and $facts.Calls -gt 0) {
                "The log shows $(Format-LoaCount $facts.Calls 'phone record') in $($facts.Days) days. Confirm whether these were meeting dial-ins or phone calls."
            } elseif ($otherTags -contains 'NEVER_SIGNED_IN') {
                'The phone records do not rule out Direct Routing. Preserve numbers, shared lines and conferencing before reassignment.'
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
            $meetings = if ($c.TeamsMeetings) { " The audit recorded $(Format-LoaCount $c.TeamsMeetings 'Teams meeting')." }
            $cost = if ($facts.AnnualCost -gt 0) { " Copilot costs $(Format-LoaAmount $facts.AnnualCost) annually." }
            $lead = if ($facts.Measured -eq $false) { 'The Copilot usage report was unavailable.' }
                    elseif ($facts.UsageState -eq 'Other') { 'The recorded Copilot activity does not establish use of the paid features.' }
                    elseif ($facts.UsageState -eq 'Uncertain') { 'The audit could not establish whether Copilot activity fell within the review period.' }
                    elseif ($facts.UsageState -eq 'NoRow') { 'The Copilot usage report has no entry for this account.' }
                    elseif ($facts.LastOldDate) { 'The last recorded Copilot activity predates the review period.' }
                    elseif ($facts.Measured) { 'The usage report shows no Copilot activity.' }
                    else { 'Copilot adoption is uncertain.' }
            $log = if ($facts.AuditUse) { ' The audit log shows interactions but no verified prompts.' }
            if ($facts.UsageState -in 'Other','Uncertain','NoRow' -or $facts.Measured -eq $false) {
                "$lead$log Clarify current use before changing the license.$cost"
            } else { "$lead$log$meetings Consider targeted training.$cost" }
        }
        'COPILOT_RECLAIM' {
            if ($facts.Measured -eq $false) { 'The Copilot usage report was unavailable. Verify actual use before considering reassignment.' }
            elseif ($facts.Onboarding) { 'Allow time for onboarding before reassessing Copilot usage.' }
            elseif ($facts.UsageState -eq 'NoRow') { 'The Copilot usage report has no entry for this account. Confirm current use before considering reassignment.' }
            elseif ($facts.LastOldDate) { 'The last recorded Copilot activity predates the review period. Check planned use before reassignment.' }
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
                $group = if ($c.LicenseGroups -or $c.LicenseGroupsBySku['POWER_BI_PRO'] -or $c.LicenseGroupsBySku['POWER_BI_PRO_DEPT']) { ' Check the group assignment and any other access it provides.' }
                "$($partial)No Power BI activity was recorded$window. Confirm whether the user still needs Power BI Pro.$group"
            } elseif ($tag -eq 'PBI_VIEWER_BLOCKED') {
                $condition = if ($facts.PpuCovered) { 'Keep Pro. The account also uses Premium Per User content, which is assessed separately.' }
                             else { 'Keep Pro until the workspace and underlying data model are confirmed on qualifying capacity.' }
                "$($partial)Power BI viewing was recorded$window. $condition"
            } else {
                $events = if ("$($c.PbiEventCount)" -ne '') { Format-LoaCount $c.PbiEventCount 'Power BI event' } else { 'Power BI use' }
                "$($partial)The audit recorded $events$window. Confirm the workspace requirements and whether Pro or Premium Per User coverage is needed."
            }
        }
        'PBI_PPU_ACCESS_REVIEW' {
            # 174. The renderer states a booked amount itself; a withheld one is named here as not available, never as zero.
            $partial = if ($facts.Complete -eq $false) { 'The activity log is incomplete. ' }
            $cost = if ($rec.ComplianceCost -le 0) { ' No cost is stated, because the add-on has no price or Power BI Pro may not remain.' }
            "$($partial)Power BI use was recorded in content that currently requires Premium Per User. This account has Power BI Pro. A trial or a change in licensing or workspace configuration may explain the activity. Consider checking whether continued access is needed and what entitlement covers it.$cost"
        }
        'PBI_OVERLAP' { 'Check whether Premium Per User includes Pro or is an add-on that depends on Pro. Review the assignment source before releasing either license.' }
        'OVERLAPPING' {
            # Audit finding 33: only the licences whose direct assignment is proven removable. OverlappingSkus is the descriptive list and can name one that is not.
            $product = if ($c.RemovableDirectSkus) { " for $(Format-LoaLicenseList $c.RemovableDirectSkus)" }
            # As on card 281, two groups can share a name. Count providers per license.
            $joint = $false
            foreach ($part in $c.RemovableDirectPartNums) {
                if ($c.RemovableDirectGroupsBySku -and $c.RemovableDirectGroupsBySku.ContainsKey($part) -and
                    @($c.RemovableDirectGroupsBySku[$part] | Where-Object { $_ }).Count -gt 1) {
                    $joint = $true
                    break
                }
            }
            if ($joint) {
                $direct = if ($c.RemovableDirectPartNums.Count -gt 1) { 'assignments' } else { 'assignment' }
                "The group assignments together cover the same services$product. Consider removing only the redundant direct $direct. This does not reduce license spend."
            } elseif ($c.RemovableDirectPartNums.Count -gt 1) {
                "Direct and group assignments overlap$product. For each license, consider keeping only the group assignment. This does not reduce license spend."
            } else {
                "Direct and group assignments overlap$product. Keeping only the group assignment could simplify administration if it enables every required service. This does not reduce license spend."
            }
        }
        'LICENSE_ERROR' { Get-LoaAssignmentText $c.LicenseErrors $Evidence.Seats }
        'VIRAL_CLEANUP' { 'A trial or self-service license could conflict with the assigned suite. Confirm whether it is still needed and who assigned it.' }
        'TEAMS_TRIAL_TRANSITION' { 'Verify or assign a license with Teams before considering removal of the Teams trial. Check which license provides OneDrive and SharePoint.' }
        { $_ -in 'DUPLICATE','DUPLICATE_REVIEW' } {
            $extra = if ($tag -eq 'DUPLICATE_REVIEW') { ' Some license coverage could not be verified.' }
            $product = if ($meta.NotWithMovedPlan.Verified) { $meta.NotWithMovedPlan.Others } elseif ($products) { $products } else { 'the separate license' }
            $release = Get-LoaReleaseText $meta.NotWithMovedPlan
            if ($meta.NotWithMovedPlan.All) { $release }
            else { "The audit found overlapping coverage for $product. Releasing it depends on keeping each required service enabled in the retained plan.$(if ($release) { " $release" })$extra" }
        }
        'SUITE_INVERSION' { 'Review whether one E5 license can replace the suite and its add-ons while preserving required features.' }
        'ENTRA_P2_DOWNGRADE' {
            $gaps = if (!$Evidence.Pim) { ' Privileged role data is incomplete.' }
            $risk = if ($caView.Risk.Count -or $c.PimEligibleRoles -or $c.PimActiveRoles) { ' Preserve existing privileged access and risk protection.' }
            if ($facts.Governance -eq 'Present') {
                "The account uses identity governance features. Retain Entra ID P2 or equivalent governance coverage.$risk"
            } elseif ($meta.GovernanceUnresolved -or $facts.Governance -eq 'Unknown') {
                "Governance data is incomplete. Defer replacing Entra ID P2 until the affected access requirements are clear.$risk"
            } else {
                $known = if ($facts.Governance -eq 'Absent') { 'The audit found no dependency in the governance features assessed. ' }
                "${known}Replacing Entra ID P2 with P1 depends on continued identity protection.$gaps$risk"
            }
        }
        'E5_CONSOLIDATION' { 'E5 consolidation could simplify administration without lowering the quoted cost. Check which add-ons would still be needed.' }
        'BIZ_PREMIUM_WASTE' { 'Compare Business Standard with Business Premium after accounting for replacement security and device protection. Confirm which policies and services must continue.' }
        'E3_TO_E1' {
            $rank = 2
            $fit = if ($c.MailboxLocation -eq 'OnPremises') { 'The mailbox is on premises. Cloud size is unverified.' }
                   elseif ($mb) { "Mailbox usage is $mb against the 50 GB limit." }
                   elseif ($c.MailboxLocation -eq 'None') { $mail.Trim() }
                   else { 'Mailbox size is unknown against the 50 GB limit.' }
            $usage = if (!$c.M365App -and !$c.WebApps -and !$c.MobileApps) { ' App usage is unknown.' }
            if ($c.WebApps -or $c.MobileApps) {
                $usage = $activation
                if (!$c.UsesDesktop) { $usage += ' No desktop use was recorded.' }
            }
            if ($c.ActivatedPlatforms -match 'Windows|Mac') { $usage += ' A desktop activation remains on record.' }
            "$fit$archiveNote$usage Office 365 E1 may fit if web and mobile apps suffice and retention, app protection and security continue."
        }
        'SPO_PLAN_MISMATCH' {
            # Desktop use bears on a suite only. Card 245 leaves it out for the standalone license; so does ConsultantReview.
            $desktop = if (([string]$rec.Text).StartsWith('Holds SharePoint Online (Plan 2),', [StringComparison]::Ordinal)) { $null }
            elseif ($Evidence.Apps -eq $false -or
                ($null -eq $Evidence.Apps -and ([string]$rec.Text).EndsWith(' Desktop Office app use could not be checked this run, so it is not known whether this user needs the suite for the desktop apps.', [StringComparison]::Ordinal))) {
                ' Desktop app use could not be verified.'
            }
            # Match the raw evidence checked by Add-LoaReviewOccurrence. The numeric
            # roll-up alone is also zero for a missing row or blank counter.
            $measured = $Evidence.SharePointLoaded -and $null -ne $c.SharePoint
            foreach ($column in 'Viewed Or Edited File Count','Shared Internally File Count','Shared Externally File Count','Visited Page Count') {
                if ([string]$c.SharePoint.$column -notmatch '^[0-9]+$') { $measured = $false }
            }
            if ($measured) {
                $history = "No SharePoint file activity was recorded in $days days."
            } else {
                $history = "SharePoint activity could not be verified for the last $days days."
                $lead = if ($rec.Text -cmatch '^(Holds [^|\r\n]+? which includes SharePoint Plan 2),') { "$($Matches[1]). " } else { 'SharePoint Plan 2 is included. ' }
                $detail = "$lead$history Consider a smaller plan only if the user can work without Plan 2 features.$desktop"
            }
            "$history$desktop Check whether the user needs SharePoint Plan 2 features."
        }
        'NEVER_ACTIVATED' {
            $age = if (!$c.LastLicenseChange) { ' Assignment timing is unknown.' }
            $missing = if ($facts.Unchecked.Count) { " The audit could not verify $($facts.Unchecked -join ', ')." }
            $remote = if ($c.CpcUsageHours -gt 0) { 'the active Cloud PC' } else { 'remote sessions' }
            if ($combined) {
                if ('E3_TO_E1' -in $otherTags -and !$c.M365App -and !$c.WebApps -and !$c.MobileApps) {
                    # The suite comparison already carries the app usage gap.
                    $activation = ''
                }
                $timing = if ($age) { ' Timing unknown.' }
                $access = if ($c.CpcUsageHours -gt 0) { 'The active Cloud PC may require desktop apps.' } else { 'Consider desktop needs during remote sessions.' }
                "No desktop activation recorded.$timing $access$activation$policies$missing"
            } else {
                "No desktop Office activation was recorded.$activation$age Consider retaining desktop rights where needed for $remote.$policies$missing"
            }
        }
        { $_ -in 'FRONTLINE','FRONTLINE_DOWNGRADE' } {
            if ($facts.CloudPcTarget -and $target) {
                "Consider $target to preserve Cloud PC access while reducing license costs."
            } elseif ($tag -eq 'FRONTLINE_DOWNGRADE' -and $c.ODStorageMB -gt 2048) {
                "OneDrive storage ($od) exceeds the proposed 2 GB limit. Review options that preserve the storage the user needs."
            } else {
                if ('GUEST_REVIEW' -in $otherTags -and !$guestSizeKnown) { $mail = '' }
                $plan = if ($target) { $target } else { 'The proposed plan' }
                $storage = if ($od) { " OneDrive uses $od." } else { ' OneDrive storage is unknown.' }
                $access = if ($plan -match '\bF1\b') { ' F1 provides no mailbox rights.' } else { ' Preserve required desktop access.' }
                $imap = if ($meta.MailProtocolUnchecked) { ' IMAP use could not be checked, and the plan does not include IMAP access.' }
                "$plan depends on eligibility, storage limits and continued protection.$mail$storage$access$imap"
            }
        }
        'FRONTLINE_RESCUE' {
            $size = if ($archive) { "The archive contains $archive." } else { 'Confirm the required archive capacity.' }
            $plan = if ($target) { $target } else { 'the alternative plan' }
            $cost = if ($facts.Monthly -gt 0) { " Proposed purchases cost $(Format-LoaAmount $facts.Monthly) a month." }
            if ($facts.CloudPcTarget -and $target) {
                "$size Consider $target to preserve archive coverage and Cloud PC access."
            } elseif ($facts.CloudPcProviders -and $rec.Savings -gt 0) {
                $names = $facts.CloudPcProviders -join ' and '
                $keep = "This option assumes continued use of $names for Cloud PC access."
                $archiving = switch ($facts.Basis) {
                    'PurchasedModernEoa' { ' with Exchange Online Archiving' }
                    'RetainedModernEoa' { " with the existing $(if ($facts.ArchiveKeeper) { $facts.ArchiveKeeper } else { 'Exchange Online Archiving add-on' })" }
                }
                $detail += " $keep"
                "$size Consider $plan$archiving if it meets the account's security and app needs. $keep$cost"
            } else {
                "$size Check whether $plan and the required add-ons preserve the archive, security coverage and app access.$cost"
            }
        }
        'F3_TO_F1' {
            'Before considering F1, verify mailbox and OneDrive needs, delegated access, forwarding and shared mailboxes. Preserve any required mailbox or Azure Virtual Desktop license.'
        }
        'EXO_ONLY_DOWNGRADE' {
            $rank = 1
            $plan = switch ($target) {
                'EXCHANGEENTERPRISE' { 'Exchange Online Plan 2' }
                'EXCHANGESTANDARD' { 'Exchange Online Plan 1' }
                default { 'An Exchange Online plan' }
            }
            $coverage = if ($facts.ReplacementCoverage) { ' The estimate includes replacement coverage.' }
            $files = if (!$od) { 'OneDrive storage is unknown.' } else { "OneDrive uses $od." }
            $traffic = Get-LoaMailActivity $c $days
            "$($traffic.Trim()) $files $plan may suit email-only use if files, archives and protection remain available.$coverage"
        }
        'BIZ_DOWNGRADE' {
            $usage = if ($c.WebApps -or $c.MobileApps) { 'Web or mobile app use was recorded.' }
                     elseif (!$c.M365App) { 'App usage is unknown.' } else { 'No desktop Office use was recorded.' }
            "$usage Business Basic may fit if desktop and remote apps are unnecessary and required protection continues."
        }
        'NON_HUMAN_PREMIUM' { 'Review whether Exchange Online Plan 2 can replace the suite while preserving archive access and policy coverage.' }
        'NON_HUMAN_ADDON' {
            if ($products -match 'Power BI') { "The $products assignment may support dataset ownership or scheduled refresh. Preserve those services before reassignment." }
            elseif ($products) { "The resource has $products. Reassignment depends on whether delegates or applications still use it." }
            else { 'The resource add-on may still support delegates or applications.' }
        }
        'PURVIEW_UNDERUTILIZED' { 'No configuration was found for the Purview controls assessed. Consider whether planned protections or other E5 features justify keeping the plan.' }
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
        'BIZ_PREMIUM_INVERSION' {
            $fork = if ($otherTags -contains 'BIZ_DOWNGRADE') { ' Business Basic and Business Premium are alternatives. Their savings cannot be combined.' }
            $covered = if ($facts.Included) { $facts.Included } else { 'covered add-ons' }
            $separate = if ($facts.Separate) { " The cost of $($facts.Separate) remains separate." }
            $plan = if ($target) { $target } else { 'Business Premium' }
            "$plan could replace Business Standard and $covered.$separate$fork"
        }
        'STALE_ACTIVATION' {
            $platform = if ($c.ActivatedPlatforms) { " on $($c.ActivatedPlatforms)" }
            $use = if ($Evidence.Apps -eq $true) { "No app use was recorded in $days days. Consider retiring obsolete activations." }
                   else { 'App usage is unverified. A current usage report could help identify obsolete activations.' }
            "Office was activated$platform. $use Retiring an activation alone does not release a license."
        }
        'DUPLICATE_PERSON' { 'Two licensed accounts share a display name. Consider consolidation only if ownership and purpose match and both workloads can continue.' }
        'AI_OVERLAP_REVIEW' {
            $meetings = if ($c.TeamsMeetingsOrganized) { " The user organized $(Format-LoaCount $c.TeamsMeetingsOrganized meeting)." }
            "Copilot and Teams Premium both offer meeting recap.$meetings Consider retaining Teams Premium if webinars or other premium meeting features are still needed."
        }
        'EXTERNAL_SHARING' {
            $shared = [int]$c.OneDrive.'Shared Externally File Count' + [int]$c.SharePoint.'Shared Externally File Count'
            $volume = if ($shared -eq 1) { '1 file was shared externally' }
                      elseif ($shared -gt 1) { "$shared files were shared externally" } else { 'External sharing was recorded' }
            "$volume in $days days. The data owner can assess whether the content and recipients warrant additional protection."
        }
        'INTUNE_SHELFWARE' {
            $activity = if ($Evidence.Devices -eq $true -and !$c.ManagedDeviceCount) { 'The audit found no enrolled devices.' }
                        else { 'The available device data cannot establish whether management is still needed.' }
            "$activity Consider retaining Intune if mobile app protection or other management features are still needed."
        }
        'INTUNE_SUITE_OVERLAP' { 'The base license overlaps with Intune Suite. Consider retaining the add-on for features outside the base plan, such as Microsoft Tunnel for mobile app management.' }
        'CPC_PREREQUISITE' { 'Required Cloud PC coverage could not be established. Preserve access while the owner resolves the missing prerequisites.' }
        'PBI_PPU_SHELFWARE' {
            $period = if ($facts.Complete -and $facts.WindowDays) { " in $($facts.WindowDays) days" } else { ' in the available records' }
            $gap = if ($facts.Complete -eq $false) { ' Incomplete logs cannot establish inactivity.' }
            "No Power BI Premium Per User activity was identified$period.$gap Consider reassignment only if model ownership, scheduled refresh and sharing can continue."
        }
        'STORAGE_WARNING' { "Low activity can coexist with substantial stored data.$calendar$mail$data Preserve access to required content." }
        'FRONTLINE_BLOCKED' {
            $rank = 0
            $why = switch ($facts.BlockReason) {
                'Hold' { 'Required preservation takes priority.' }
                'Size' { 'The mailbox size is unverified and the archive requires continued coverage.' }
                'Cloud' { 'Cloud PC prerequisites remain unverified.' }
                'CloudArchive' { 'Any alternative must cover both the Cloud PC and the archive.' }
                'Bundle' { 'The audit could not establish which security features the current edition includes.' }
                'ArchivePrice' { 'No priced alternative was established that preserves archive coverage and reduces cost.' }
                'ArchiveSize' { 'Both mailbox size and archive coverage limit the alternatives.' }
                'Desktop' { "Office has $($facts.Activations) Windows or Mac activations. Desktop access may require separate coverage." }
                'CloudPrice' { 'The price of the alternative that supports the Cloud PC is unavailable.' }
                'Storage' { 'Missing storage measurements prevent comparison with the 2 GB limit.' }
                'Price' { 'The target price is unavailable.' }
                'Protection' { 'Required protection costs may offset the license saving.' }
                default { if ($c.HasArchiveMailbox) { 'The archive needs continued coverage.' } else { 'Resolve the restriction described in the finding first.' } }
            }
            "The Frontline option is on hold. $why"
        }
        'AI_ADDON_OVERLAP' { 'Copilot includes meeting recap. Teams Premium may be unnecessary if no separate meeting or webinar features are required.' }
        'APPS_ARBITRAGE' { 'Microsoft 365 Apps for business may fit if enterprise controls are unnecessary and the organisation remains eligible.' }
        'ARBITRAGE' { 'A Business plan may fit if seat limits and required services permit the change.' }
        'E1_TO_BASIC' { 'Consider replacing Office 365 E1 with Business Basic if Business seat limits and service requirements permit the change.' }
        'E3_TO_BP' { 'Business Premium may fit if the tenant qualifies and E3 storage, security and desktop requirements remain covered.' }
        'ARCHIVE_STORAGE' {
            $size = if ($archive) { " The archive contains $archive." }
            "Archive growth could affect the license choice.$size Consider whether the retained plan and archive expansion settings can support continued growth and retention."
        }
        'ARCHIVE_WASTE' { 'Consider retaining the archiving add-on until another license provides the required archive and retention rights.' }
        'REDUNDANT_ARCHIVE' { 'Exchange Online Plan 2 includes archiving. Consider releasing the separate Archiving add-on only if Plan 2 stays assigned and retention requirements remain covered.' }
        'OVER_LICENSED_ARCHIVE' { 'Consider retaining Exchange Online Archiving for any current or planned preservation requirement. Reassignment depends on continued archive and hold coverage.' }
        'BIZ_BASIC_REVIEW' { 'Desktop Office requirements remain uncertain. A change to Business Basic depends on web and mobile apps meeting those needs.' }
        { $_ -in 'BIZ_PURVIEW_REVIEW','BIZ_PURVIEW_WASTE' } {
            if ($tag -eq 'BIZ_PURVIEW_WASTE' -and $rec.Savings -gt 0) {
                'The audit found no configured controls among those assessed. Consider reassigning Microsoft Purview Suite for Business if no other or planned protection depends on it.'
            } else {
                'Consider retaining Microsoft Purview Suite for Business until the compliance owner can establish which current or planned controls depend on it.'
            }
        }
        'BUNDLE' { 'Consider consolidating Office 365, Enterprise Mobility and Security, and Windows into the corresponding Microsoft 365 suite. Separate room and device licenses may still be required.' }
        'BUNDLE_OPPORTUNITY' {
            if ($protectedRole -and $rec.Confidence -eq 'Review' -and $rec.Savings -eq 0) {
                if ($c.IsAdmin -and !$c.IsLowPrivAdmin) {
                    'Business Standard could be reconsidered if administrative responsibilities move to a separate account. No consolidation savings are included.'
                } else {
                    'High-privilege access remains unconfirmed. Business Standard is under review with no consolidation savings included.'
                }
            } else { 'Business Standard may replace separate mail and Office licenses if mailbox, desktop and subscription requirements are met.' }
        }
        'CALLING_PLAN_SHELFWARE' { 'The calling plan may exceed measured needs. Preserve numbers, call routing and any usage outside the available records.' }
        'PSTN_RIGHTSIZE' { 'Consider a domestic calling plan if international calling is no longer needed and existing numbers and routing can be preserved.' }
        'CLOUD_PC' { 'The Cloud PC assignment warrants review against connection history and the workloads that depend on it.' }
        'COMPLIANCE_COVERAGE' { 'Endpoint or email protection alone cannot establish compliance coverage. The data owner can identify any additional retention or classification requirements.' }
        'COMPLIANCE_GAP' { 'The audit flagged a licensing gap. Preserve existing controls while the security owner resolves the affected entitlement.' }
        'COPILOT' { 'Copilot usage and the work it supports determine whether the assignment should continue.' }
        'COPILOT_PREREQUISITE' { 'The audit could not establish a qualifying base license for Copilot. Resolve that dependency before interpreting usage.' }
        'COPILOT_SECURITY' { 'The security team can identify which investigations depend on Security Copilot. Productivity app usage alone cannot justify reassignment.' }
        'COPILOT_STUDIO' { 'Consider retaining Copilot Studio for agent development or maintenance. Any transfer should preserve ownership of published agents and active projects.' }
        'DATA_GAP' { 'Cloud PC usage is unverified. Consider retaining the assignment until a complete connection report shows whether a smaller configuration would suffice.' }
        'DEFENDER_OVERLAP' { 'The suite may already cover separate Defender licenses. Reassignment depends on keeping each required protection active.' }
        'DEFENDER_REVIEW' { 'A Defender suite may replace separate add-ons if equivalent protection continues and the base license qualifies.' }
        'DEVICE_ACCOUNT' {
            if ($Evidence.Devices -eq $false) { 'The audit could not verify Intune enrollment. The device owner can establish whether the device is still in service before any license change.' }
            elseif ($Evidence.Devices -eq $true -and !$c.ManagedDeviceCount) { 'No enrolled device was found. The device owner can distinguish pending provisioning from a retired device.' }
            else { 'Consider retaining the device licenses while the devices are in service. Interactive sign-ins alone cannot establish device use.' }
        }
        'DUPLICATE_NOTE' { 'The audit could not establish which license supplies each service. Keep existing coverage until the dependency is resolved.' }
        'ENTRA_BUNDLE' { 'Consider Microsoft Entra Suite for consolidation only if the required Entra ID P2 and identity governance controls remain covered.' }
        'ENTRA_SUITE_OVERLAP' { 'Microsoft Entra Suite includes governance capabilities. Consider releasing the separate Entra ID Governance license only if the suite remains assigned and required controls continue.' }
        'EXO_RIGHTSIZE' {
            if ($meta.ArchiveCapacityBasis -eq 'RetainedEoa') {
                "Consider replacing Exchange Online Plan 2 with Plan 1 while retaining Exchange Online Archiving.$mail"
            } elseif (!$mb -or $verifyHold -or $ArchiveGap.Status) {
                "Consider retaining Exchange Online Plan 2 until storage, hold and archiving requirements are clear. A move to Plan 1 depends on all three.$mail$archiveNote"
            } else {
                "Consider replacing Exchange Online Plan 2 with Plan 1 only if capacity and retention needs are met.$mail$archiveNote"
            }
        }
        { $_ -in 'FRANKENSTEIN','FRANKENSTEIN_FRONTLINE' } { 'A suite could replace the Frontline license and some add-ons. Keep any services outside the proposed suite.' }
        'FRANKENSTEIN_BUNDLE' { 'Business Standard could consolidate Business Basic and desktop apps if all required services remain available.' }
        'FRONTLINE_COMPLIANCE' { 'Desktop Office was activated without a detected desktop entitlement. Consider licensing installations still in use or retiring obsolete ones.' }
        'GUEST_ROOM_REVIEW' { 'The guest account also appears to serve a room. Establish device and booking needs before changing access.' }
        'INTUNE_DEVICE_NEVER_SYNCED' { 'No sync was recorded after enrollment. The device owner can confirm whether to complete provisioning or retire the enrollment.' }
        'INTUNE_DEVICE_STALE' { 'No enrolled device is actively syncing. Consider restoring sync for devices still in service and closing enrollments for retired devices.' }
        'INTUNE_ENROLLMENT_GAP' { 'The audit found Intune enrollment without detected license coverage. Consider coverage for devices still in service or retirement of obsolete enrollments while keeping active management in place.' }
        'ONEDRIVE_STORAGE' {
            $size = if ($od) { " OneDrive uses $od." }
            "OneDrive capacity may constrain future uploads.$size Moving suitable files to shared storage could provide space."
        }
        'PBI_PPU_TO_PRO' { 'Power BI Pro may fit if publishing, sharing and scheduled refresh can continue without Premium Per User features.' }
        'PBI_PPU_UNRESOLVED' { 'The available evidence cannot establish whether Power BI Premium Per User is necessary. Preserve access until the workspace requirements are clear.' }
        'PBI_PRO_WASTE' { 'The E5 suite includes Power BI Pro. Consider releasing standalone Pro only if E5 stays assigned with Pro enabled and publishing and Premium access can continue.' }
        'PBI_REVIEW' { 'Consider retaining Power BI Pro for publishing or as a prerequisite for an add-on. Viewer access depends on workspace and data model capacity.' }
        'PBI_VIEWER_FREE' { 'Viewing may be possible with Microsoft Fabric (Free) while reports and their data models remain on qualifying capacity and no publishing rights are needed.' }
        'POWER_APPS_REVIEW' { 'The audit cannot measure model-driven app use. Consider reassigning Power Apps only if no apps, premium connectors or automated processes depend on it.' }
        'PURVIEW_DLP_EXCLUDED' { 'The audit found scoped data loss prevention policies without a confirmed match to this account. Other protection requirements may still justify coverage.' }
        'PURVIEW_DLP_OVERLAP' { 'Consider keeping E5 unless E3 covers all required controls, including data loss prevention.' }
        'PURVIEW_DLP_SCOPE' { 'The account falls within a data loss prevention policy. The workloads in scope determine the licensing needed to maintain protection.' }
        { $_ -eq 'STANDALONE_APPS' -and $meta.SharedActivationReview } { 'Only web or mobile app use was recorded. The activation report shows shared computer activation. Confirm how Office is deployed before considering a different plan.'; break }
        { $_ -in 'STANDALONE_APPS','WEB_MOBILE_ONLY' } { 'Only web or mobile app use was recorded. Consider a plan without desktop apps if remote sessions and offline work do not require desktop rights.' }
        'TEAMS_STANDALONE_SHELFWARE' { 'Consider retaining the separate Teams license for calling, meetings or bundled services. Reassignment depends on those needs being covered elsewhere or ending.' }
        'UNATTENDED_COHOLD' { 'The process owner can identify which licenses support the automation. Consider releasing only assignments the unattended process no longer needs.' }
        'UNATTENDED_HUMAN_USE' { 'User activity was detected on an unattended account. The owner should separate human access from automation and ensure both remain licensed.' }
        'USAGE_OBSERVATION' { 'This usage pattern alone does not justify a license change. The deciding factor is which workloads still require paid access.' }
        'VISIO_SEEDED' { 'The suite includes basic Visio web access. Consider releasing the separate plan if no advanced diagramming features are needed.' }
        'WINDOWS_WASTE' { 'No Windows activation was identified in the available records. Consider retaining Windows rights for any dependent Cloud PC, virtual desktop or managed device.' }
        default { $supported = $false; '' }
    }
    if ($tag -in 'CA_COMPLIANCE','MDO_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE','PIM_COMPLIANCE') {
        $rank = 2
        if ($protectSignIn) {
            $message += ' Existing sign-in protection should remain in place during the licensing review.'
        } elseif ($protectedRole -and $tag -eq 'MDO_COMPLIANCE') {
            $message += ' Existing mail protection should remain in place during the licensing review.'
        } elseif ($tag -ne 'PIM_COMPLIANCE' -and !$facts.MailboxUnlicensed) {
            if (!$c.IsAccountEnabled -and !$c.IsLicensed -and $tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED') {
                $message += ' Sign-in is blocked. Consider reviewing policy scope before restoring access.'
                if ($tag -eq 'CA_MDO_COMBINED') { $message += ' Incoming mail still needs protection.' }
            } elseif ($c.IsSharedMailbox) {
                $message += ' Consider how to provide license coverage without reducing protection.'
            } elseif ($facts.ExcludedCost -gt 0) {
                $message += ' If the account stays in use, consider adding any missing coverage while retaining protection.'
            } else {
                $message += ' Consider adding any missing license coverage while keeping protection in place.'
            }
        }
        if (-not $c.IsLicensed) {
            $subject = if ($c.IsSharedMailbox) { 'shared mailbox' } else { 'account' }
            $message = "This $subject is unlicensed. $message"
            if (!$protectSignIn -and $ca -and $caView.ScopedGeneral.State -eq 'NotCovered' -and $tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED') {
                $message += ' The Conditional Access policies cover all users. An approved exception requires a change to each policy, not just group membership.'
            }
        }
        if ($facts.MailboxUnlicensed) { $message = "The mailbox itself is unlicensed. Consider whether it is still needed before adding mail protection. $message" }
        $detail = Format-LoaCoverageDetail $detail
        if ($facts.ExcludedCost -gt 0) {
            if ($protectedRole) {
                $message += " The savings estimate already includes license removal, so the $(Format-LoaAmount $facts.ExcludedCost) annual coverage cost is excluded."
            } else {
                $message += " The $(Format-LoaAmount $facts.ExcludedCost) annual coverage cost is excluded pending review."
            }
        }
    }
    # Keep branch-specific warnings attached to the option even in a filtered package.
    $action = Get-LoaActionName $tag $products $target
    if ($tag -eq 'FRONTLINE_RESCUE' -and $facts.CloudPcTarget -and $target) { $action = "the move to $target with archive coverage" }
    if ($tag -in 'DORMANT_ADMIN','SHARED_MAILBOX','DISABLED_SHARED_MAILBOX' -and $c.SkuList.Count -eq 1 -and $c.LicenseFriendly) {
        $product = Format-LoaLicenseList $c.LicenseFriendly
        if ($product -and $product -ne $c.SkuList[0] -and $product -notmatch '[_;]') { $action = "the $product assignment" }
    }
    $phoneBlocked = $meta.TeamsPhoneBlockedSkus -or $facts.PhoneBlocked
    if ($phoneBlocked -and $tag -in 'DORMANT_ADMIN','SHARED_MAILBOX','DISABLED_SHARED_MAILBOX') {
        $action = "changes to $action"
    }
    $phoneCheck = 'Verify how phone service and Teams access would continue.'
    # A zero-value removal may have the original DLP verification
    # without a blocker code, including beside an independent hold.
    $openDlp = $meta.RemediationIneligible -and !$rec.Savings -and
        $rec.Text -cmatch 'Verify the remaining Exchange DLP licence before [^.]+\.'
    $dlpQuestion = 'Consider keeping the license until continued Exchange data loss prevention coverage is confirmed.'
    $blockers = @(
        if ($facts.CloudPcBlocked) { 'Preserve the Cloud PC prerequisites before changing the suite.' }
        if ($phoneBlocked) { $phoneCheck }
        if ($meta.CopilotUseHeld -or $facts.CopilotBlocked) { 'Review Copilot use and preserve the access it requires before changing licenses.' }
        if ($meta.ExchangeDlpBlockedSkus -or $facts.DlpBlocked) { 'Preserve Exchange data loss prevention coverage.' }
        if ($meta.OneDriveFitBlockedSku) { 'OneDrive storage exceeds the proposed limit.' }
        if ($meta.MailProtocolBlockedSkus) { 'The mailbox is used over IMAP, which a Frontline plan does not include.' }
        if ($meta.ArchiveBlockedSkus) { 'The mailbox has an archive, which a Frontline plan does not include.' }
        if ($meta.AvdRightsBlockedSkus) { 'Confirm that the user does not need Azure Virtual Desktop, or that another license covers it.' }
        if ($meta.SharedActivationBlockedSkus) { 'Confirm that the user does not need shared computer activation, or that another license covers it.' }
    )
    if ($blockers.Count -and $openDlp -and !$meta.ExchangeDlpBlockedSkus -and !$facts.DlpBlocked) {
        $blockers += $dlpQuestion
    }
    if ($blockers.Count) {
        $label = if ($action) { $action } elseif ($rec.Category) { "the $($rec.Category) option" } else { 'this license change' }
        $message = "Defer $label. " + ($blockers -join ' ')
        $detail = "$message $detail"
        $rank = 0
    } elseif (($meta.RemediationIneligible -and (!$facts.SummaryStands -or $openDlp)) -or $meta.ConversionBlocked) {
        # SummaryStands (050): the card only stays out of the remediation packages. What it says, and its place, do not change.
        $message = if ($meta.AdminEvidenceHeld) { 'This run could not confirm whether the account holds an administrator role. Verify its role assignments before this change.' }
                   elseif ($meta.CalendarUnreadHeld) {
                       $calendarStep = switch ($tag) { 'NO_ACTIVITY' { 'treating this account as unused' } 'FORWARDING_MAILBOX' { 'considering the change to a mail contact' } default { 'considering the removal of all licenses of this account' } }
                       "The email activity report gave no readable meeting count for this mailbox. Check its calendar before $calendarStep."
                   }
                   elseif ($tag -eq 'NEVER_ACTIVATED' -and $facts.ConsolidationShown) { 'No desktop activation was recorded. E5 consolidation is assessed separately.' }
                   elseif ($tag -eq 'NEVER_ACTIVATED') { 'No desktop activation was recorded. Verify policy and calling dependencies before any license change.' }
                   elseif ($tag -eq 'FORWARDING_MAILBOX') {
                       if ($c.EmailSend -gt 0 -or $c.EmailRead -gt 0) { 'The mailbox forwards mail and has send or read activity. Retain the mailbox until the source of that activity is clear.' }
                       elseif (!$c.ForwardingIsExternal) { 'The forwarding destination is internal. A mail contact cannot replace this mailbox.' }
                       else { 'Forwarding alone does not establish that the mailbox is unused. Keep the mailbox until its use is clear.' }
                   }
                   elseif ($tag -in 'WORKLOAD_DATA_RISK','TEAMS_TRIAL_TRANSITION','FRONTLINE_BLOCKED','DISABLED_ACCOUNT_REVIEW','PBI_PPU_ACCESS_REVIEW','PBI_VIEWER_BLOCKED') { $message }
                   elseif ($tag -eq 'NEVER_SIGNED_IN' -and !$openDlp) { $message }
                   elseif ($tag -eq 'EXO_ONLY_DOWNGRADE' -and $meta.RemediationIneligible -and $facts.Target -in 'EXCHANGESTANDARD','EXCHANGEENTERPRISE') {
                       'Consider retaining the current plan until OneDrive storage is covered under the email-only option.'
                   }
                   elseif ($tag -eq 'F3_TO_F1' -and $meta.RemediationIneligible) {
                       $forwarding = if ($c.ForwardingTarget) { ' Mail forwarding is active.' }
                       "Consider keeping F3.$forwarding A move to F1 depends on mailbox needs, Cloud PC access and Azure Virtual Desktop coverage."
                   }
                   elseif ($openDlp) {
                       $name = if ($rec.Category) { $rec.Category } elseif ($tag -eq 'NEVER_SIGNED_IN') { 'Never Signed In' }
                       if ($name) { "The $name finding depends on continued Exchange data loss prevention coverage. Consider retaining the license until coverage is confirmed." }
                       else { $dlpQuestion }
                   }
                   else { "Check the conditions in the $($rec.Category) finding before considering any change." }
        if ($openDlp -and $message -notmatch 'Exchange data loss prevention') { $message += " $dlpQuestion" }
        $rank = 0
    } elseif ($meta.GraceDeferred) {
        $message = "The license is too recent to assess the full period. Review $($rec.Category) again after the observation window."
        $rank = 1
    }
    # ADMIN_REVIEW is folded into this finding. Keep its decision when
    # a service condition takes the place of the usual recovery wording.
    if ($rank -eq 0 -and $tag -eq 'DORMANT_ADMIN') {
        $roleDecision = "$alert Consider whether to retain $duty for administration or emergency access."
        $message += $roleDecision
        # The account summary rebuilds deferred findings from their warnings.
        if ($blockers.Count) { $blockers += $roleDecision.Trim() }
    }
    if ($rank -gt 0 -and (Test-LoaRemovalPhoneReminder $rec $c $Row)) {
        $message += ' Could reassignment affect a phone number or calling service?'
        if ($tag -eq 'DORMANT_ADMIN' -and $action -eq 'the administrator license') { $action = 'license reassignment' }
    }
    if ($rank -eq 0 -and $tag -notin 'INACTIVE_MAILBOX_FREE','UNLICENSED_DATA','UNLICENSED_OD_DATA') { $comparison = $null }
    if ($comparison -gt 0 -and $rec.Savings -eq 0) {
        $message += " The $(Format-LoaAmount $comparison) annual comparison is excluded pending verification."
    }
    # Every other card that names the counts (a held forwarding mailbox, an automation or administrator account): the sentence closes the summary.
    # A deferred change prints its own line, which carries no evidence sentence.
    if ($calendar -and !$blockers.Count -and !"$message".Contains($calendar.Trim())) { $message = "$message$calendar" }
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
    } elseif ($tag -eq 'DEVICE_ACCOUNT') {
        $detail = Format-LoaDeviceDetail $detail
    } elseif ($tag -eq 'GUEST_ROOM_REVIEW') {
        $detail = $detail.Replace('Other paid licenses on the account','Other licenses on the account').Replace('The other paid licenses on the account','The other licenses on the account')
    } elseif ($tag -eq 'GUEST_REVIEW') {
        # The catalogue values the assignment. Only the account-level trial
        # evidence can qualify a booked estimate, including on a combined row.
        $detail = $detail.Replace('External/guest user holding a paid license (','Estimated license value for this guest (')
        $detail = $detail.Replace('This guest account costs ', 'The estimated license value for this guest is ').Replace('this guest still needs paid services','this guest still needs licensed services')
        $detail = $detail.Replace('UserMailbox mailbox','mailbox') -replace '\b1 Conditional Access policy/policies','1 Conditional Access policy' -replace 'policy/policies','policies'
    } elseif ($tag -eq 'ADMIN_REVIEW' -and ($Row.'All Tags' -match '(^|; )AUTOMATION_ACCOUNT(;|$)' -or $c.AdminRoles -match 'Directory Synchronization Accounts')) {
        # The role marks a synchronization account, not a person, also where its activity keeps it off the automation card.
        $detail = $detail.Replace("A common pattern is to fold low-priv roles into the user's primary account rather than maintain a separate licensed admin identity.", 'Verify privileged roles and service dependencies before any change.').Replace('Consider whether daily productivity work should run from a separate non-admin account.', 'Verify which services depend on this administrator account.')
    }
    if ($tag -eq 'LICENSE_ERROR' -and $c.LicenseErrors) {
        $errors = Format-LoaLicenseList $c.LicenseErrors -Errors
        $detail = $detail.Replace($c.LicenseErrors, $errors)
        if (!$detail.Contains($errors)) { $detail += " $errors" }
    }
    if ($tag -eq 'GUEST_REVIEW' -and $null -ne $facts.GuestReplacement) {
        $pricing = Get-LoaGuestComparison $c.AnnualCost $facts.GuestReplacement
        $detail = $detail.Replace('The only replacement this assessment can price -- ', 'The priced replacement is ')
        $detail = $detail.Replace(' -- costs more than the license itself, so no saving is put forward.', ".$pricing No additional saving is included.")
    }
    if ($tag -eq 'LICENSE_ERROR') {
        $detail = $detail -replace ' Typical path: .+$',''
    }
    if ($tag -in 'ADMIN_REVIEW','EXO_ONLY_DOWNGRADE','SECURITY_GAP') {
        $traffic = (Get-LoaMailActivity $c $days).Trim() -replace '^The audit recorded ','' -replace ' in \d+ days\..*$',''
        if (!$traffic) { $traffic = 'email activity unverified' }
        $traffic = $traffic.TrimEnd('.')
        $detail = $detail -replace '\b[\d,]+ email actions?\b', $traffic
    }
    if (Test-LoaIntuneReachGap $tag $rec.Text) {
        $message += ' Intune app protection could not be confirmed.'
    }
    $scopeNote = $rec.Metadata.CaScopeNote
    if (($tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED' -and $caView.General.Note) -or
        ($tag -eq 'RISK_CA_COMPLIANCE' -and $caView.ScopedRisk.Note)) {
        $message = Format-LoaCoverageDetail $rec.Text
        $dimension = if ($tag -eq 'RISK_CA_COMPLIANCE') { $caView.ScopedRisk } else { $caView.General }
        if ($dimension.RetainedExclusion -and $dimension.State -eq 'NotCovered') {
            $message += ' The policy owner can review the incomplete group list without changing protection.'
        } elseif ($rec.ComplianceCost -gt 0) {
            $message += ' The policy owner can confirm scope while keeping protection in place.'
        }
        $detail = $message
    } elseif ($scopeNote) {
        # Only describe an allowance on a priced route that actually nets it.
        # Keep independent holds and the role-specific wording intact.
        if ($tag -eq 'GUEST_REVIEW' -and 'DirectInclusion' -in $caView.General.Causes -and
            $scopeNote.StartsWith('The audit could not confirm whether a group includes this account in Conditional Access.')) {
            # Change only the cause. The producer's following sentence says
            # whether the selected route actually includes a P1 allowance.
            $scopeNote = $scopeNote.Replace('The audit could not confirm whether a group includes this account in Conditional Access.',
                'The audit could not confirm whether this account belongs to the group targeted by Conditional Access.')
            if ('NON_HUMAN_PREMIUM' -in $otherTags -and $rec.Savings -eq 0 -and $rec.Metadata.CaScopeNote -eq $caView.General.Note) {
                $scopeNote += ' The estimate remains subject to review.'
            }
            $detail = $detail.Replace($rec.Metadata.CaScopeNote, $scopeNote)
        } elseif ($rec.Savings -gt 0 -and $scopeNote -eq $caView.General.Note -and
            'RoleExclusion' -notin $caView.General.Causes) {
            if ('DirectExclusion' -in $caView.General.Causes -and $meta.CaReplacement) {
                $scopeNote = 'The audit could not confirm whether this account is excluded from Conditional Access. '
                $scopeNote += if ($tag -eq 'GUEST_REVIEW') {
                    'The estimate retains the replacement cost for Entra ID P1 pending review.'
                } else { 'The estimate retains the replacement cost for review.' }
            } elseif ($tag -eq 'GUEST_REVIEW' -and $rec.Tier -eq 1 -and
                      'DirectExclusion' -in $caView.General.Causes -and 'DirectInclusion' -notin $caView.General.Causes) {
                $scopeNote = 'The audit could not confirm whether this guest is excluded from Conditional Access. The estimate includes no replacement cost for Entra ID P1.'
            } elseif ('DirectInclusion' -in $caView.General.Causes) {
                $scopeNote = 'The audit could not confirm whether this account belongs to the group targeted by Conditional Access. The estimate remains subject to review.'
            }
            $detail = $detail.Replace($rec.Metadata.CaScopeNote, $scopeNote)
        }
        $message += ' ' + $scopeNote
    }
    if ($meta.AvdKeeperSku) { $message += " Keep $(Resolve-SkuFriendlyName $meta.AvdKeeperSku), which covers Azure Virtual Desktop access." }
    if ($meta.SharedActivationKeeperSku -and $rec.Savings -gt 0 -and ($c.SharedComputerActivated -or $c.SharedActivationUnreadable)) { $message += " Keep $(Resolve-SkuFriendlyName $meta.SharedActivationKeeperSku), which covers shared computer activation." }
    if ($meta.SharedActivationUnchecked -and $rec.Savings -gt 0) { $message += ' Shared computer activation could not be checked.' }
    if ($tag -eq 'DUPLICATE_PERSON') { $detail = $message }
    if ($tag -eq 'BIZ_DOWNGRADE' -and !$c.M365App -and !$c.WebApps -and !$c.MobileApps) {
        $detail = $detail -replace 'but shows no desktop Office app usage [^.]*(?=\.)','but the app report has no entry'
    }
    $moneyKind = if ($rec.ComplianceCost -gt 0) { 'Cost' } elseif ($rec.Savings -gt 0) { 'Candidate' } elseif ($comparison -gt 0) { 'Comparison' } else { 'None' }
    [pscustomobject]@{
        SupportingReview=$false; Ordinal=$Ordinal; Tag=$tag; Variant=$facts; VerifyHold=$verifyHold
        VerifyArchive=$ArchiveGap.Status; VerifyExpansion=$ArchiveGap.Expansion; VerifyAdditionalArchive=$ArchiveGap.Additional
        Subject=$(if ($tag -eq 'DUPLICATE' -and $meta.FlaggedSkus.Count -eq 1) { $meta.FlaggedSkus[0] } else { $facts.Source }); Target=$target
        Relation=$relation; Evidence=$rec.Text; Warnings=$blockers; PhoneBlocked=$phoneBlocked; PhoneCheck=$phoneCheck; Option=$rec.Category
        ActionName=$action; Tier=$rec.Tier; Products=$products; MoneyKind=$moneyKind; Summary=$message; Detail=$detail; Supported=$supported
        ScopeNote=$(if ($tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED') { $caView.General.Note }
                    elseif ($tag -eq 'RISK_CA_COMPLIANCE') { $caView.ScopedRisk.Note }
                    else { $scopeNote })
        Release=$meta.NotWithMovedPlan; Rank=$rank; Savings=$rec.Savings; Comparison=$comparison; Calendar=$calendar.Trim()
    }
}

function Get-LoaAccountText {
    param([object[]]$Findings, [pscustomobject]$Row, [UserContext]$Context, [hashtable]$ReviewLayout)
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
    $archiveStatusGap = if ($Findings.Where({$_.VerifyArchive}, 'First').Count) { 'Archive status could not be verified.' }
    $expansionGap = if ($Findings.Where({$_.VerifyExpansion}, 'First').Count) { 'Auto-expanding archive status could not be verified.' }
    $additionalGap = if ($Findings.Where({$_.VerifyAdditionalArchive}, 'First').Count) { 'The status of any additional archive could not be verified.' }
    if ($c.IsLitigationHold) {
        $evidence = $Row.'Mailbox Hold Evidence'
        if ($c.HoldEvidenceState -eq 'Affirmative' -and $c.HoldEvidenceKinds.Count) {
            $kind = if ($evidence -like 'Confirmed: *') { $evidence.Substring(11) }
                    elseif ($c.HoldEvidenceKinds -contains 'LitigationHold') { 'litigation hold' } else { 'hold' }
            $hold = "The mailbox is on $kind. Preserve coverage to prevent data loss."
        } else { $hold = 'A hold or retention marker does not establish what is preserved. Verify coverage first.' }
    } elseif ($Findings.Where({$_.VerifyHold -or $_.Variant.VerifyHold}, 'First').Count) {
        $hold = if ($c.HasCrossPremisesArchive) { 'Hold and retention status for the cloud archive could not be verified. Any change depends on preserving required coverage.' }
                elseif ($expansionGap) {
                    $expansionGap = $null
                    'Mailbox hold, retention and auto-expanding archive status could not be verified. Check coverage first.'
                }
                elseif ($archiveStatusGap) {
                    $archiveStatusGap = $null
                    'Mailbox hold, retention and archive status could not be verified. Check coverage first.'
                } else { 'Mailbox hold and retention status could not be verified. Check coverage first.' }
    }
    if (($c.HasArchiveMailbox -or $c.HasCrossPremisesArchive -or $c.ArchiveSizeMB -gt 0) -and ($tags -contains 'NEVER_SIGNED_IN' -or $tags -contains 'DORMANT' -or $tags -contains 'DISABLED_ACCOUNT')) {
        $size = Format-LoaSize $c.ArchiveSizeMB
        $backup = "Back up or migrate the $size archive before any license change." -replace '  ',' '
    }
    $phoneRisk = $Findings.Where({$_.PhoneBlocked}, 'First').Count
    if ($tags -contains 'GUEST_REVIEW' -and ($phoneRisk -or $tags -contains 'TEAMS_PHONE' -or $tags -contains 'TEAMS_PHONE_RIGHTSIZE')) {
        $phone = if ($Findings.Where({ $_.Tag -eq 'GUEST_REVIEW' -and $_.PhoneBlocked }, 'First').Count) {
            'Defer the guest license replacement until phone coverage is assured.'
        } else { 'Verify phone coverage under the guest replacement.' }
    }
    if ($Findings.Where({$_.Variant.Live}, 'First').Count -and $Findings.Count -gt 1) {
        $phone = "Phone service is in use. Preserve the active line before changing licenses. $phone".TrimEnd()
    }
    # A provisioned archive can have unknown size or entitlement even when the
    # mailbox hold was verified. Keep each gap once, including on deferred cards.
    $archiveSizeGap = if ($Findings.Evidence -match 'provisioned archive was detected, but its used size was not measured') {
        'The archive size was not measured.'
    }
    $archiveRightsGap = if ($Findings.Evidence -match '(?:disable|covers) the archive could not be confirmed') {
        'Archive coverage could not be verified from the available license data.'
    }
    $warnings = @($hold,$archiveStatusGap,$expansionGap,$additionalGap,$archiveSizeGap,$archiveRightsGap,$backup,$phone).Where({$_})
    foreach ($warning in $warnings) { $parts.Add($warning) }

    $overlap = ($tags -contains 'DUPLICATE' -or $tags -contains 'PBI_PRO_WASTE') -and
        ($tags -match '^(FRONTLINE|FRONTLINE_DOWNGRADE|E3_TO_E1|BIZ_DOWNGRADE|EXO_ONLY_DOWNGRADE|SUITE_INVERSION)$')
    $dependency = 'Reassignment depends on the new suite covering the service.'
    # Detail order is positional. Only the separate account narrative may change order.
    foreach ($f in $Findings) {
        $prefix = @()
        if ($hold -and $f.Tag -in 'AUTOMATION_ACCOUNT','BACKGROUND_SYNC','ROOM_EQUIPMENT','INACTIVE_HOLD','SHARED_MAILBOX_HOLD','DORMANT','DORMANT_ADMIN','GUEST_REVIEW','TEAMS_UNBUNDLING','E5_VOICE','AUDIO_CONF_SHELFWARE','NEVER_SIGNED_IN','NO_ACTIVITY','ADMIN_REVIEW','NON_HUMAN_PREMIUM','DUPLICATE','DUPLICATE_REVIEW','EXO_ONLY_DOWNGRADE') { $prefix += $hold }
        if ($phone -and $f.Tag -in 'GUEST_REVIEW','TEAMS_UNBUNDLING','E5_CONSOLIDATION','DORMANT','DORMANT_ADMIN','NEVER_SIGNED_IN','NO_ACTIVITY','AUTOMATION_ACCOUNT') { $prefix += $phone }
        if ($backup -and $f.Tag -in 'NEVER_SIGNED_IN','DORMANT','DISABLED_ACCOUNT') { $prefix += $backup }
        if ($overlap -and $f.Tag -in 'DUPLICATE','PBI_PRO_WASTE','FRONTLINE','FRONTLINE_DOWNGRADE','E3_TO_E1','BIZ_DOWNGRADE','EXO_ONLY_DOWNGRADE','SUITE_INVERSION') { $prefix += $dependency }
        $line = (@($prefix) + $f.Detail) -join ' '
        # Keep the status in the same sentence when the dashboard splits details into bullets.
        if ($f.SupportingReview -and $line -notmatch '\b(?:for|subject to|pending) review\b') {
            $line = "For review $([char]0x2014) $line"
        }
        $details.Add($line)
        if (-not $f.Supported) { $partial = $true }
    }
    if ($partial) { return @{ Summary=''; Details=$details.ToArray(); Status='Partial' } }

    $ordered = if ($Findings.Count -gt 1) { $Findings | Sort-Object Rank,Ordinal } else { $Findings }
    $alternative = $Findings.Where({$_.Variant.Consolidation -gt 0}, 'First')
    $selected = 0
    if ($alternative.Count -and !$alternative[0].Warnings.Count) {
        $option = $alternative[0].Variant
        $selected = if ($option.SwapPreferred) { $option.Swap } else { $option.Consolidation }
    }
    foreach ($f in $ordered) {
        # A deferred phone card omits the comparison. Keep the separate E5
        # assessment in that case, and never suppress a warning of its own.
        if ($f.Tag -eq 'SUITE_INVERSION' -and $alternative.Count -and !$alternative[0].Warnings.Count -and !$f.Warnings.Count) { continue }
        $line = $f.Summary
        if ($f.Variant.Consolidation -gt 0) {
            $route = if ($f.Variant.SwapPreferred) { 'the device license swap' } else { 'E5 consolidation' }
            $choice = if ($selected -gt 0 -and $selected -le $savings) { " The estimate uses $route." }
            $line = "E5 consolidation and a Teams Phone license swap are alternatives.$choice Verify device and calling requirements first."
        }
        if ($f.Relation -eq 'Audio' -and $f.Subject -and $f.Target) {
            $key = "$($f.Subject)/$($f.Target)/$($f.Comparison)/$($f.Variant.Proxy)"
            if ($seen[$key]) { continue }
            $seen[$key] = $true
        }
        if ($f.Warnings.Count) {
            $label = if ($f.ActionName) { $f.ActionName } elseif ($f.Option) { "the $($f.Option) option" } else { 'this license change' }
            # The account warning already covers a guest change held solely for calling.
            if ($phone -and $f.Tag -eq 'GUEST_REVIEW' -and $f.PhoneBlocked -and $f.Warnings.Count -eq 1) { continue }
            $line = "Defer $label."
            foreach ($risk in $f.Warnings) {
                if (!$seen[$risk] -and !($phone -and $risk -eq $f.PhoneCheck)) { $line += " $risk" }
                $seen[$risk] = $true
            }
        }
        if ($f.Rank -gt 0 -and !$f.Warnings.Count) {
            if ($Findings.Count -ge 3) {
                switch ($f.Tag) {
                    'E5_CONSOLIDATION' { $line = 'E5 consolidation offers no lower price.' }
                    'PURVIEW_UNDERUTILIZED' { $line = 'Consider keeping E5 for planned Purview protections or other required features.' }
                    'DUPLICATE' {
                        $services = if ($f.Release.Verified) { $f.Release.Others } else { $f.Products }
                        if ($services) { $line = "Keep services covered by $services enabled in the retained plan." }
                        if ($tags -contains 'SUITE_INVERSION' -and $f.Products) { $line = 'Preserve the overlapping services.' }
                        if ($f.Release) { $line = "$(if (!$f.Release.All) { "$line " })$(Get-LoaReleaseText $f.Release)" }
                    }
                    'ADMIN_REVIEW' {
                        if ($tags -contains 'SUITE_INVERSION' -and ($c.EmailSend -or $c.EmailRead)) { $line = 'Preserve administrator access and alerts.' }
                    }
                    'AI_OVERLAP_REVIEW' {
                        if ($tags -contains 'COPILOT_ACTIVE' -and $f.Comparison -gt 0 -and !$f.Savings) {
                            $line = "Meeting recap overlaps. The $(Format-LoaAmount $f.Comparison) annual Teams Premium comparison is excluded pending review of webinar needs."
                        }
                    }
                    'INTUNE_SUITE_OVERLAP' { $line = 'Preserve required Intune Suite features.' }
                    'SUITE_INVERSION' {
                        if ($tags -contains 'DUPLICATE' -and $f.Savings -gt 0) { $line = 'E5 consolidation requires equivalent coverage.' }
                    }
                    'TEAMS_PHONE' { if (!$f.Variant.Measured) { $line = 'Verify Teams Phone routing.' } }
                }
            }
            if ($hold -and $f.Tag -eq 'SHARED_MAILBOX_HOLD') { $line = 'Keep Exchange Online Plan 2 or Plan 1 with Archiving.' }
            if ($hold -and $f.Tag -eq 'ROOM_EQUIPMENT') { $line = 'Check whether a Teams Rooms device uses the account or the room is only used for bookings.' }
            if ($f.Tag -eq 'ADMIN_REVIEW' -and ($tags -contains 'DORMANT_ADMIN' -or $tags -contains 'AUTOMATION_ACCOUNT')) { continue }
            if ($f.Tag -eq 'TEAMS_UNBUNDLING' -and $tags -contains 'DORMANT_ADMIN' -and $f.Savings -gt 0) {
                $line = "Keeping the license without Teams could instead save $(Format-LoaAmount $f.Savings) a year."
            }
            if ($f.Tag -eq 'TEAMS_PHONE' -and $phone) {
                if ($f.Variant.Live -or $f.Variant.Direct -gt 0) { continue }
                $line = 'Check whether another provider handles calls.'
            }
            if ($f.Tag -eq 'E5_CONSOLIDATION' -and $phone) { $line = 'E5 consolidation offers no lower price.' }
        }
        # The same evidence gap can affect several options. Keep the caveat
        # on each standalone detail, but give it once in the account summary.
        if ($f.ScopeNote -and "$line".Contains($f.ScopeNote)) {
            if ($seen[$f.ScopeNote]) { $line = $line.Replace(" $($f.ScopeNote)", '') }
            $seen[$f.ScopeNote] = $true
        }
        # A deferred Frontline option may omit storage. Deduplicate only
        # sentences that survived both findings' individual safeguards.
        if ('GUEST_REVIEW' -in $tags -and $f.Tag -in 'GUEST_REVIEW','FRONTLINE','FRONTLINE_DOWNGRADE') {
            $sizeSentence = " The mailbox contains $(Format-LoaSize $c.MailboxSizeMB)."
            if ("$line".Contains($sizeSentence)) {
                if ($seen[$sizeSentence]) { $line = $line.Replace($sizeSentence, '') }
                $seen[$sizeSentence] = $true
            }
        }
        # One account has one calendar: where several cards name the counts, the first summary line carries the sentence.
        if ($f.Calendar -and "$line".Contains($f.Calendar)) {
            if ($seen[$f.Calendar]) { $line = $line.Replace(" $($f.Calendar)", '') }
            $seen[$f.Calendar] = $true
        }
        if ($null -ne $ReviewLayout) { $ReviewLayout.Owners[$parts.Count]=$f.Ordinal+1 }
        $parts.Add($line)
    }
    $reviewCount = @($Findings | Where-Object SupportingReview).Count
    if ($reviewCount -and $Row.'Assessment Confidence' -ne 'Review') {
        if ($null -ne $ReviewLayout) {
            $ReviewLayout.Supporting=$parts.Count
            $ReviewLayout.SupportingOrdinals=@($Findings|Where-Object SupportingReview|ForEach-Object { $_.Ordinal+1 })
        }
        $parts.Add($(if ($reviewCount -eq 1) { 'A supporting finding needs review.' } else { 'Some supporting findings need review.' }))
    }
    if ($savings -gt 0) {
        $amount = Format-LoaAmount $savings
        if ($hold -and $Findings.Where({ $_.Tag -eq 'DORMANT_ADMIN' -and $_.Savings -eq $savings -and !$_.Warnings.Count }, 'First').Count) { $parts.Add("The $amount annual estimate assumes the license can eventually be released.") }
        else {
            # Breakdown entries are candidates, never a new total. Tier 1, caps and
            # competing options can all change the amount the row actually carries.
            $earned = @($Findings.Where({ $_.Savings -gt 0 -and !$_.Warnings.Count }))
            $single = $earned.Count -eq 1 -and $earned[0].Savings -eq $savings -and $earned[0].ActionName
            if ($alternative.Count) {
                if ($selected -gt 0 -and $selected -lt $savings) {
                    $parts.Add("The selected option alone could save $(Format-LoaAmount $selected) a year.")
                }
                $parts.Add("The annual estimate for this account is $amount.")
            } elseif ($hold -or $backup -or $phone) {
                $source = if ($single) { " for $($earned[0].ActionName)" }
                $parts.Add("The $amount annual estimate$source depends on protecting services and data.")
            } elseif ($earned.Count -eq 1 -and $earned[0].Tag -eq 'EXO_KIOSK' -and
                      $earned[0].Savings -eq $savings -and 'GUEST_REVIEW' -in $tags) {
                $parts.Add("The $amount annual estimate applies only to the move to Exchange Online Kiosk.")
            } elseif ($single) {
                $parts.Add("The $amount annual estimate applies to $($earned[0].ActionName).")
            } elseif ($earned.Count -gt 1 -and !$earned.Where({$_.Tier -eq 1},'First').Count -and !$earned.Where({!$_.ActionName},'First').Count) {
                $components = @(foreach ($e in $earned) { "$(Format-LoaAmount $e.Savings) for $($e.ActionName)" })
                $parts.Add("The annual estimate is $amount. Individual comparisons include $($components -join ' and ').")
            } else { $parts.Add("The conditional annual estimate is $amount for this account.") }
        }
    } elseif ("$savings" -ne '' -and ($hold -or $tags -contains 'COPILOT_WATCHLIST' -or $tags -contains 'NEVER_SIGNED_IN')) {
        $parts.Add('No savings are included.')
    }
    if ($overlap) { $parts.Add($dependency) }
    if ($cost -gt 0) { $parts.Add("Estimated annual coverage cost is $(Format-LoaAmount $cost).") }
    if ($null -ne $ReviewLayout) { $ReviewLayout.Parts=$parts.ToArray() }
    return @{ Summary=($parts -join ' '); Details=$details.ToArray(); Status='Reviewed' }
}

function Test-LoaUsageGap([string]$Sources) {
    $usage = 'ActiveUserDetail','M365AppPlatform','EmailActivity','TeamsActivity','OneDriveActivity',
             'SharePointActivity','MailboxUsage','EmailAppUsage','OneDriveUsage','TeamsDeviceUsage','ArchiveSize'
    foreach ($token in ($Sources -split ';')) {
        if ($token.Trim() -cin $usage) { return $true }
    }
    return $false
}

function New-LoaAssessmentPresentation {
    [CmdletBinding()]
    param([UserContext]$Context, [AllowNull()][AllowEmptyCollection()][Recommendation[]]$Recommendations,
          [pscustomobject]$Row, [string]$ReportPeriod='D90', [hashtable]$Evidence)
    $fallback = @{Summary=''; Details=''; Status='Legacy'}
    try {
        $tagged = @(foreach ($r in $Recommendations) { if ($r.Tag) { $r } })
        if ($null -eq $Context -or $null -eq $Row -or ($tagged.Tag -join '; ') -cne $Row.'All Tags') { return $fallback }
        if (-not $tagged.Count) {
            $summary = if ($Context.IsLicensed) { 'The available data revealed no license issues for this account.' }
                       elseif ($Context.IsAccountEnabled) { 'No license is assigned to this account.' }
                       else { 'Sign-in is blocked and no license is assigned.' }
            if (Test-LoaUsageGap $Context.MissingDataSourcesStr) { $summary += ' Some usage or storage records were incomplete, limiting the assessment.' }
            return @{ Summary=$summary; Details=''; Status='NoFinding' }
        }
        $segments = $Row.Assessment -split ' \| '
        if ($segments.Count -ne $tagged.Count) { return $fallback }
        $archiveGap = Get-LoaArchiveGap $Row.Assessment
        $winner = Get-WinningRecommendation -Recommendations $Recommendations
        $findings = for ($i=0; $i -lt $tagged.Count; $i++) {
            if (-not $segments[$i].Trim() -or $segments[$i] -cne $tagged[$i].Text) { return $fallback }
            $finding = Get-LoaFindingText -Context $Context -Recommendation $tagged[$i] -Ordinal $i -Row $Row -ReportPeriod $ReportPeriod -Evidence $Evidence -ArchiveGap $archiveGap
            $finding.SupportingReview = $tagged[$i].Confidence -eq 'Review' -and
                -not [object]::ReferenceEquals($tagged[$i], $winner)
            $finding
        }
        $rendered = Get-LoaAccountText -Findings @($findings) -Row $Row -Context $Context -ReviewLayout $Evidence.ReviewLayout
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
# Run only on the customer copy. The original tag order, evidence and financial
# columns remain available to the engines and to historical comparisons.
function Set-LoaReviewedEvidence {
    param([Parameter(Mandatory)]$Row,[string]$ReportPeriod,[hashtable]$TrialProducts,[hashtable]$ReviewLayout)
    $summary = [string]$Row.'Assessment Summary'
    $detail = [string]$Row.'Assessment Details'
    if (!$Row.'All Tags') {
        if ($summary -match ' Unavailable data includes ([\w; ]+)\.$') {
            $suffix = if (Test-LoaUsageGap $Matches[1]) { ' Some usage or storage records were incomplete, limiting the assessment.' }
            $Row.'Assessment Summary' = $summary.Substring(0,$summary.Length - $Matches[0].Length) + $suffix
        }
        return
    }
    if (!$detail) { return }
    $tags = @($Row.'All Tags' -split '\s*;\s*')
    $parts = @($detail -split ' \| ')
    if ($parts.Count -ne $tags.Count) { return }
    $summary = $summary.Replace('Confirm future needs.', 'Consider whether upcoming work requires Teams.')
    # An archived summary may already include our previous generic caveat.
    # Reapply only this exact suffix using the same evidence as a fresh run.
    $mixedNote=' The subscription includes trial seats. Actual savings depend on which seats are billed.'
    if ($TrialProducts.Count -and $summary.EndsWith($mixedNote,[StringComparison]::Ordinal)) {
        $summary=$summary.Substring(0,$summary.Length-$mixedNote.Length)
    }
    if ($TrialProducts.Count -and $summary -notmatch 'trial license|trial seats') {
        $kind=Get-LoaTrialEstimateKind $Row $TrialProducts
        if ($kind -eq 'Trial') {
            if ($summary -match 'The (\u20ac[\d,.]+) annual estimate applies to license reassignment\.$') {
                $summary=$summary.Replace($Matches[0],"The $($Matches[1]) annual estimate reflects list-price value for trial licenses. Reassignment could reduce future purchases.")
            } else {
                $summary+=' This estimate reflects the list-price value of trial licenses. Any saving depends on future purchases.'
            }
        } elseif ($kind -eq 'Mixed') {
            $summary+=$mixedNote
        }
    }
    for ($i=0; $i -lt $tags.Count; $i++) {
        $text = $parts[$i]
        # A deferred card used to repeat the summary verbatim before the actual
        # evidence. Only remove the known prefix if the summary conveys the
        # same safeguards and non-empty evidence remains for the tag.
        $dlp='Preserve Exchange data loss prevention coverage.'
        $copilot='Review Copilot use and preserve the access it requires before changing licenses.'
        if ($text -match '^Defer (?<action>.+?)\. (?=Review Copilot use|Preserve Exchange data loss prevention)') {
            $prefix=$Matches[0]
            $action=$Matches.action
            $replacement="Whether $action is suitable depends on continued access to required services."
            if ($tags[$i] -eq 'NEVER_ACTIVATED') { $replacement='No desktop Office activation was recorded.' }
            if ($tags[$i] -eq 'SHARED_MAILBOX') {
                $replacement='The shared mailbox may still need its current license.'
                if ($text -match 'Shared mailbox \([^)]+\) is under 50 GB') {
                    $replacement='The shared mailbox is below 50 GB but may still need its current license.'
                }
            } elseif ($tags[$i] -eq 'AUTOMATION_ACCOUNT') {
                $replacement=if ($text.Contains('Directory Synchronization Accounts role detected')) {
                    'This account appears to support directory synchronization. A smaller license may be suitable if synchronization can continue.'
                } else { 'This account may support automation. A license change depends on maintaining that service.' }
            }
            $needsCopilot=$text.StartsWith($prefix+$copilot)
            if ($needsCopilot) {
                $prefix+=$copilot+' '
                if ($Row.'Copilot Plan Evidence' -eq 'Verified prompt in the audit log') {
                    $replacement+=' The audit recorded Copilot activity.'
                }
            }
            $needsDlp=$text.StartsWith($prefix+$dlp)
            if ($needsDlp) { $prefix+=$dlp+' ' }
            $requirements=@(
                if ($needsCopilot) { 'required Copilot access' }
                if ($needsDlp) { 'equivalent Exchange data loss prevention coverage' }
            )
            $replacement+=" Any alternative would need to maintain $($requirements -join ' and ')."
            if ($summary.Contains($prefix.TrimEnd()) -and $text.StartsWith($prefix) -and $text.Substring($prefix.Length).Trim()) {
                $summary=$summary.Replace($prefix.TrimEnd(),$replacement)
                $text=$text.Substring($prefix.Length)
            }
        }
        switch ($tags[$i]) {
            { $_ -in 'CA_COMPLIANCE','RISK_CA_COMPLIANCE','CA_MDO_COMBINED','MDO_COMPLIANCE','PIM_COMPLIANCE','INTUNE_ENROLLMENT_GAP' } {
                $text = Format-LoaCoverageDetail $text
            }
            DEVICE_ACCOUNT { $text = Format-LoaDeviceDetail $text }
            BACKGROUND_SYNC {
                $text = $text -replace 'This usually indicates an abandoned, powered-on device\.( Review device status and whether the account is actively used before considering license removal\.)?', 'Background sync alone cannot establish whether the device is still needed. Consider any service that depends on this account.'
                $text = $text -replace 'User shows 0 interactive M365 activity \([^)]+\), but OneDrive synced (\d+) file\(s\) in the background\.', 'OneDrive recorded background sync. Files synced: $1.'
            }
            { $_ -in 'DORMANT_ADMIN','DISABLED_ACCOUNT' } {
                # An archive lacks the original recovery decision. Preserve
                # any already-reviewed wording and default to neutral advice.
                $text = Format-LoaRecoveryDetail $text $tags[$i] $false
            }
            SHARED_MAILBOX {
                $text = $text -replace 'Shared mailbox \(([^)]+)\) typically does not require a user license under 50 GB\. A paid license is generally not needed for shared mailboxes within the 50 GB limit\.', 'The mailbox uses $1, below the 50 GB threshold.'
            }
            STALE_SIGNIN {
                $text = $text.Replace('days, however M365 workload activity','days. However, Microsoft 365 workload activity').Replace('background token refreshes keep this account working','background token refreshes may support continued access')
            }
            COPILOT_ACTIVE {
                $events = [regex]::Matches($text,'(?<app>[\w ]+?) \((?<age>\d+)d ago\)')
                if ($events.Count -and $ReportPeriod -match '^D(7|30|90|180)$') {
                    $days = [int]$Matches[1]
                    $recent = @($events | Where-Object { [int]$_.Groups['age'].Value -le $days } | ForEach-Object { $_.Groups['app'].Value.Trim() })
                    if ($recent.Count -lt $events.Count) {
                        $message = if ($recent.Count) { "Copilot activity in the last $days days included $($recent -join ', '). Other app records predate this period." }
                                   else { "The listed Copilot dates predate the $days-day review period." }
                        $summary = $summary -replace 'Copilot activity was recorded in [^.]+\.', $message
                        $text = $text.Replace('M365 Copilot license assigned, active in:', 'Last recorded Copilot activity by app, including earlier periods:')
                    }
                }
            }
            COPILOT_WATCHLIST {
                $text = $text.Replace('At-risk spend:', 'Existing expenditure:').Replace('Candidate for enablement/training before reclaiming.', 'Consider training before reassignment.')
            }
        }
        # Drop a repeated opening sentence only when a distinct supporting
        # statement remains. Never collapse a card or shift tag positions.
        if ($text -cmatch '^(.+?[.!?]) (\S.*)$' -and $summary.StartsWith($Matches[1]+' ',[StringComparison]::Ordinal)) {
            $text=$Matches[2]
        }
        $parts[$i] = $text.Replace('IMPORTANT: ', '').Replace('SKU(s)','licenses').Replace('SKU availability','license availability').Replace('Review whether the license can be removed to reduce costs.', 'Reassignment depends on continued access to required services and data.').Replace('already show as disabled','appear disabled')
    }
    # Archived prose has no safe boundary between an estimate and its conditions.
    # Keep positional ownership through the same evidence rewrites. A clause
    # never inherits an account-wide trial suffix from another clause.
    if ($ReviewLayout.Parts.Count) {
        for ($index=0; $index -lt $ReviewLayout.Parts.Count; $index++) {
            $clause=$Row.PSObject.Copy()
            $clause.'Assessment Summary'=$ReviewLayout.Parts[$index]
            $clause.'Assessment Details'=$detail
            $trial=if ($index -eq $ReviewLayout.Parts.Count-1 -and $clause.'Assessment Summary' -match 'annual estimate applies to license reassignment\.$') { $TrialProducts } else { @{} }
            Set-LoaReviewedEvidence $clause $ReportPeriod $trial
            $ReviewLayout.Parts[$index]=$clause.'Assessment Summary'
        }
    }
    $Row.'Assessment Summary' = $summary.Replace('Preserve administrator access and any mailbox used for alerts.', 'Administrator access and any mailbox used for alerts may still be needed.').Replace('Check whether the user needs SharePoint Plan 2 features.', 'A smaller plan depends on whether SharePoint Plan 2 features are needed.')
    $Row.'Assessment Details' = $parts -join ' | '
}

function Add-LoaAssessmentPresentation {
    param([UserContext]$Context, [AllowNull()][AllowEmptyCollection()][Recommendation[]]$Recommendations,
          [pscustomobject]$Row, [string]$ReportPeriod, [hashtable]$Evidence)
    foreach ($name in 'Assessment Summary','Assessment Details') {
        $Row.PSObject.Properties.Add([psnoteproperty]::new($name,''))
    }
    try {
        $copy = New-LoaAssessmentPresentation @PSBoundParameters
        $Row.'Assessment Summary' = $copy.Summary
        $Row.'Assessment Details' = $copy.Details
        Set-LoaReviewedEvidence $Row $ReportPeriod $Evidence.TrialProducts -ReviewLayout $Evidence.ReviewLayout
        return $copy.Status
    } catch { return 'Failed' }
}
Export-ModuleMember -Function Get-LoaTrialProductMap,Get-LoaTrialEstimateKind,Set-LoaReviewedEvidence,New-LoaPresentationEvidence,New-LoaAssessmentPresentation,Get-LoaFindingText,Get-LoaAccountText,Add-LoaAssessmentPresentation
