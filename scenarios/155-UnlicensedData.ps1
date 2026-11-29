# 155-UnlicensedData.ps1 - Unlicensed user with orphaned data
# Source: M365-LOA.ps1 lines 4213-4260
@{
    Tag = 'UNLICENSED_DATA'; Category = 'Unlicensed Data Risk'; Tier = 1; Confidence = 'High'; Priority = 155
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if ($ctx.IsLicensed) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }

        $mbSizeMB = $ctx.MailboxSizeMB
        $odStorageMB = $ctx.ODStorageMB
        $hasOrphanedMail = ($null -ne $mbSizeMB -and $mbSizeMB -gt 0)
        $hasOrphanedOD   = ($null -ne $odStorageMB -and $odStorageMB -gt 0)
        if (-not $hasOrphanedMail -and -not $hasOrphanedOD) { return $null }

        # Batch 3 Item 10: GB rendering for large sizes (040:289 idiom), OneDrive file
        # count, and a last-sign-in anchor for the 60/93-day countdown. RC2: the sign-in
        # anchor gates on SignInDataLoaded (155 has no sign-in DependsOn).
        $mbSizeDisplay = if ($hasOrphanedMail) { if ([decimal]$mbSizeMB -ge 1024) { "$([math]::Round([decimal]$mbSizeMB / 1024, 1)) GB" } else { "$([int]$mbSizeMB) MB" } } else { "" }
        $odSizeDisplay = if ($hasOrphanedOD) { if ([decimal]$odStorageMB -ge 1024) { "$([math]::Round([decimal]$odStorageMB / 1024, 1)) GB" } else { "$([int]$odStorageMB) MB" } } else { "" }
        $odFilesSuffix = if ($hasOrphanedOD -and $ctx.ODFileCount -gt 0) { " ($(Get-LoaCountPhrase -Count $ctx.ODFileCount -Singular 'file'))" } else { "" }
        $udSignInAnchor = if ($ctx.SignInDataLoaded) {
            if ($ctx.LastSignIn) { " Last interactive sign-in: $($ctx.LastSignIn) ($(Get-LoaCountPhrase -Count $ctx.DaysSinceSignIn -Singular 'day') ago) -- staleness context only; the retention clocks above run from the license-removal date, which this audit does not capture." } else { " No interactive sign-in on record for this account." }
        } else { "" }

        # Deep-review Task 8 (DR-030), migrated onto the shared Get-HoldDisclosure helper
        # (Task B3, PR #93 tracked follow-up, 2026-07-20): the generic (non-litigation-
        # hold-known) branch below is reached whenever ctx.IsLitigationHold reads false --
        # but on a run where Exchange Online was not connected, UserContext.psm1 defaults
        # that field to false (the "not blocked" default), not a confirmed clean read.
        # Only relevant when a mailbox is actually in play (the OneDrive-only branch never
        # offers a mailbox-conversion option, so a hold caveat there would be a
        # non-sequitur) -- the helper call is gated on $hasOrphanedMail for exactly that
        # reason. That gate also makes the helper's confirmed-hold CAUTION branch
        # unreachable here: the EARLY RETURN above (line 43, `$hasOrphanedMail -and
        # $ctx.IsLitigationHold`) already handles every case where BOTH are true with its
        # own bespoke INACTIVE_MAILBOX_FREE finding, so by the time this generic branch is
        # reached with $hasOrphanedMail true, IsLitigationHold is guaranteed false and only
        # the helper's unverified-EXO NOTE can fire. Savings stays 0 (this scenario never
        # books a positive figure); only Confidence demotes (below) and the text gains a
        # disclosure. The "must not be treated as freely convertible" clause is this
        # scenario's own extra fact (ties directly to the $sharedMbxOption conversion
        # advice offered a few lines down) -- kept as a supplemental sentence per the
        # judgment rule to preserve information the shared helper's generic wording
        # ("before removing the license") does not carry.
        $hold155 = if ($hasOrphanedMail) { Get-HoldDisclosure -Ctx $ctx -Tenant $tenant } else { @{ Suffix = ''; Demote = $false } }
        $holdUnverifiedNote = if ($hold155.Suffix) { "$($hold155.Suffix) A hold-bound mailbox must not be treated as freely convertible." } else { "" }

        $rec = [Recommendation]::new()
        $rec.Tier = 1; $rec.Confidence = 'High'

        if ($hasOrphanedMail -and $ctx.IsLitigationHold) {
            $rec.Tag = 'INACTIVE_MAILBOX_FREE'
            # Explicit Category: the engine default would fill 'Unlicensed Data Risk', leaving
            # the heatmap's 'Inactive Mailbox' tile permanently empty.
            $rec.Category = 'Inactive Mailbox'
            # NOTE: an unlicensed-but-still-existing user account with an active hold is NOT a
            # true Inactive Mailbox -- Microsoft's Inactive Mailbox mechanism requires the user
            # ACCOUNT itself to be deleted while the hold is active (the mailbox is retained only
            # after deletion). A de-licensed account that still exists is a documented unsupported
            # state. Do not present this as a resolved, cost-free state (RC7 ordinal 57 below
            # corrects the search-ready/search-lost claim specifically -- see that comment).
            $rec.Confidence = 'Review'
            # RC7 ordinal 57: the old parenthetical asserted the mailbox "is also no longer
            # eDiscovery-searchable once the license was removed" as settled fact -- this is
            # the OPPOSITE of what Microsoft documents for exactly this branch's firing
            # condition (a hold placed BEFORE license removal, since this branch only fires
            # when ctx.IsLitigationHold is already true): per Learn's eDiscovery Content
            # Search reference, a hold placed before delicensing keeps the disconnected
            # mailbox searchable until the hold is removed. Exchange Online also refuses to
            # fully disable a held mailbox on license removal -- it persists in an
            # unsupported/error state rather than a clean "no longer searchable" outcome, so
            # search behavior is not guaranteed either way, not confirmed lost.
            # A hold is asserted, and named, only on affirmative evidence (audit finding 01). An unresolved marker
            # supports no deletion advice: nothing shows the content would survive it.
            $holdKind155 = Get-LoaHoldKindPhrase -Ctx $ctx
            $literalHold155 = ($holdKind155 -eq 'litigation hold')
            $holdLead155 = if ($literalHold155) { 'is unlicensed with an active Litigation Hold' } else { "is unlicensed and on $holdKind155 that may preserve only part of the mailbox" }
            $holdResult155 = if ($literalHold155) { 'a true Inactive Mailbox retained for eDiscovery' } else { 'an Inactive Mailbox that retains the content the hold covers' }
            $rec.Text = if ($holdKind155) {
                "Mailbox ($mbSizeDisplay) $holdLead155, but the user account still exists -- this is not a true Inactive Mailbox and Microsoft documents it as an unsupported/error state, where search behavior is not guaranteed. Consider either deleting the user account while the hold remains active, which converts the mailbox into $holdResult155 at no license cost, or re-licensing the account to restore normal hold and search functionality."
            } else {
                "Mailbox ($mbSizeDisplay) is unlicensed and has hold information from Exchange Online that does not establish what is preserved, while the user account still exists. Consider confirming with the records owner which holds apply before any change to the account, and re-licensing it if the content must stay available."
            }
            $rec.Savings = 0
            $results = [System.Collections.Generic.List[Recommendation]]::new()
            $results.Add($rec)
            if ($hasOrphanedOD) {
                $rec2 = [Recommendation]::new()
                $rec2.Tag = 'UNLICENSED_OD_DATA'
                # PR S6 (assessment-text plan, Task 7, filed item (c) from PR S2's review):
                # the hold path's OneDrive card still carried the ~76-word lifecycle run-on
                # that S2 split in the three generic branches below. Same reshape, same
                # sentence boundaries, and every fact kept in place: what the hold says of
                # OneDrive (a litigation hold covers the mailbox alone; no other hold or
                # marker read on the mailbox establishes it), the 60/93-day lifecycle, BOTH USD rates, that
                # retention policies and holds are honored, and this branch's own "12 months
                # of unpaid archive" fact. Nothing is folded onto
                # Get-UnlicensedOneDriveRetentionFact (plan D9 -- that helper is a separate,
                # count-pinned one-sentence contract). Text-only.
                $holdScope155 = if ($literalHold155) { 'Litigation Hold protects the mailbox but not OneDrive.' } elseif ($holdKind155) { 'The hold read on the mailbox does not establish whether OneDrive is covered.' } else { "The mailbox's hold or retention marker does not establish whether OneDrive is covered." }
                $rec2.Text = "OneDrive: $odSizeDisplay$odFilesSuffix present. $holdScope155 Unlicensed OneDrive data becomes read-only after 60 days and is archived after 93 days, then enters deletion unless Microsoft 365 Archive billing is enabled (retention policies and holds are honored). Archived data is billed at Microsoft's pay-as-you-go rate (USD 0.05/GB/month, plus a one-time USD 0.60/GB reactivation charge to restore access) when unlicensed-account billing is enabled. After 12 months of unpaid archive the data may be deleted regardless of holds.$udSignInAnchor"
                $rec2.Savings = 0; $rec2.Confidence = 'High'; $rec2.Tier = 1
                $results.Add($rec2)
            }
            return $results.ToArray()
        }

        $dataDetails = @()
        if ($hasOrphanedMail) { $dataDetails += "Mailbox: $mbSizeDisplay" }
        if ($hasOrphanedOD)   { $dataDetails += "OneDrive: $odSizeDisplay$odFilesSuffix" }
        # RC7 ordinal 56: this used to be ONE fixed sentence covering both data types and all
        # three remediation options regardless of which type actually fired. Every real
        # firing in the reference tenant was OneDrive-ONLY, where quoting the mailbox 30-day
        # deletion rule is irrelevant and "convert to a Shared Mailbox" (Learn: retains only
        # Exchange mail/calendar) preserves none of the OneDrive data at risk. Branch the
        # quoted lifecycle rule + options list by which data type(s) actually fired.
        # CodeRabbit (RC7 review): unlicensed Shared Mailboxes are capped at 50 GB (Microsoft
        # Learn -- About shared mailboxes / Create a shared mailbox), so converting an
        # orphaned mailbox already over that size is not a viable no-cost option. The
        # litigation-hold case is already handled separately above (this code only runs when
        # NOT on hold), so size is the remaining condition to qualify.
        $sharedMbxOption = if ($mbSizeMB -le 51200) {
            "convert to a Shared Mailbox"
        } else {
            "convert to a Shared Mailbox (not viable at this size -- unlicensed Shared Mailboxes are capped at 50 GB)"
        }
        # PR S2 (assessment-text plan, Task 2): the lifecycle clause and the options list
        # were one ~70-word run-on plus one "Options: A, B, or C." sentence -- neither of
        # which the dashboards' splitter -- ([.!?])\s+(?=[A-Z0-9]) -- can break, so the
        # whole retention story rendered as two oversized bullets. Split into real
        # sentences (mailbox rule / OneDrive rule / the pay-as-you-go rates) and numbered
        # option sentences, per PR C2's 140/095 shape. FACTS ARE UNCHANGED and each stays
        # in the branch it belongs to: the 30-day mailbox rule only where a mailbox fired,
        # the 60/93-day OneDrive lifecycle and BOTH USD rates only where OneDrive fired,
        # and the OneDrive-only branch still never mentions a Shared Mailbox (it preserves
        # no OneDrive data). Nothing is folded onto Get-UnlicensedOneDriveRetentionFact
        # (plan D9 -- that helper is a separate, count-pinned one-sentence contract).
        # Text-only -- Savings/Tier/Confidence unchanged.
        if ($hasOrphanedMail -and $hasOrphanedOD) {
            $rec.Text = "$($dataDetails -join '; ') present on an unlicensed account. Mailbox data is permanently deleted 30 days after license removal. Unlicensed OneDrive data becomes read-only after 60 days and is archived after 93 days, then enters deletion unless Microsoft 365 Archive billing is enabled. Archived data is billed at Microsoft's pay-as-you-go rate (USD 0.05/GB/month, plus a one-time USD 0.60/GB reactivation charge to restore access) when unlicensed-account billing is enabled. Option 1: back up the data. Option 2: $sharedMbxOption (mail/calendar only -- does not cover OneDrive). Option 3: re-license.$udSignInAnchor$holdUnverifiedNote"
        } elseif ($hasOrphanedMail) {
            $rec.Text = "$($dataDetails -join '; ') present on an unlicensed account. Mailbox data is permanently deleted 30 days after license removal. Option 1: back up the data. Option 2: $sharedMbxOption. Option 3: re-license.$udSignInAnchor$holdUnverifiedNote"
        } else {
            $rec.Text = "$($dataDetails -join '; ') present on an unlicensed account. Unlicensed OneDrive data becomes read-only after 60 days and is archived after 93 days, then enters deletion unless Microsoft 365 Archive billing is enabled. Archived data is billed at Microsoft's pay-as-you-go rate (USD 0.05/GB/month, plus a one-time USD 0.60/GB reactivation charge to restore access) when unlicensed-account billing is enabled. Option 1: transfer the files or grant another user access to them. Option 2: back up the data. Option 3: enable Microsoft 365 Archive billing. Option 4: re-license.$udSignInAnchor"
        }
        $rec.Savings = 0
        # cubic round-1 (P2): the unverified-hold NOTE above disclosed the gap in prose but
        # left Confidence at 'High' -- an unconfirmed hold is a safety-check gap on this
        # rec's "freely convertible" premise, so it must demote Confidence the same way
        # Get-HoldDisclosure does for 030/040/050 (money/hold policy: Savings is unaffected,
        # this scenario never books a positive Savings figure). Now reads $hold155.Demote
        # directly (Task B3) rather than the truthiness of the rendered note text.
        if ($hold155.Demote) { $rec.Confidence = 'Review' }
        return $rec
    }
}
