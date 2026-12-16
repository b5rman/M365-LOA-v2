# 020-SharedMailbox.ps1 - Shared mailbox licensing
# Source: M365-LOA.ps1 lines 4394-4431
# Detects: shared mailboxes that may not need a paid license.
# Sub-cases: litigation hold, over 50 GB, MDO coverage, active archive, safe removal.
# DR-016 (decision D3, 2026-07-19): the 3 retain-only branches (mailbox size unknown,
# over 50 GB, active archive -- all Savings=0) emit SHARED_MAILBOX_RETAIN, a dedicated
# Hygiene:true tag distinct from SHARED_MAILBOX (which now means "books real euros" --
# safe-remove and the MDO-netted swap only).
#
# WHO READS WHICH, re-measured 2026-09-05 (the 2026-07-19 note said "the only 3 real
# consumers" and there are nine now, so the count is stated as a measurement rather than
# left to age). Nineteen scenarios outside this file read SHARED_MAILBOX on a code line
# (010 only writes it). Nine test ContainsKey('SHARED_MAILBOX') directly -- 025-NonHumanPremium,
# 095-Shelfware, 105-TeamsPhone, 110-ComplianceGaps, 120-ExoRightSizing, 125-GuestReview,
# 230-DefenderOverlap, 240-PowerBIProWaste and 250-AudioConfShelfware -- and ten more read it
# inside a savings-aware foreach over a whole-account claim tag set: 026, 070, 106, 170, 180,
# 185, 200, 210, 215 and 232. THREE read SHARED_MAILBOX_RETAIN live: 025 and 110 stand down
# on it outright (their advice is void while the licence stays) and 026 keys a disclosure
# sentence on a retain-only prior; 070 and 170 name it only inside their savings-aware loop,
# where a retain arm (Savings 0) can never trip it. The rest are savings-aware on
# SHARED_MAILBOX alone, which reaches the same place from the other side: a retain arm
# books 0, so a savings-aware filter never fires on it.
#
# 125-GuestReview is the deliberate exception and says so at its own filter: a retained
# mailbox keeps its licence, so the guest question about that licence is still open and
# the card must NOT stand down.

@{
    Tag        = 'SHARED_MAILBOX'
    Category   = 'Shared Mailbox'
    Tier       = 2
    Confidence = 'High'
    Priority   = 20
    DependsOn  = @()
    Evaluate   = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)

        if (-not $ctx.IsSharedMailbox) { return $null }

        # Audit finding 37: a shared mailbox keeps operating without a license, so it is never retired.
        $dlpGate020 = Get-LoaRemovalGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($ctx.SkuList)
        # Plan 1 carries no Exchange DLP right, so it is not offered while the mailbox may need one.
        $holdLicence020 = if ($dlpGate020.DlpBlocked) { 'a license that supports the hold, such as Exchange Online Plan 2,' } else { 'an active Exchange Online Plan 2 (or Plan 1 + Archive add-on) license' }
        $keepArchive020 = if ($dlpGate020.DlpBlocked) { 'a license that keeps the archive, such as Exchange Online Plan 2,' } else { 'an Exchange Online Plan 2 or Plan 1 + Archiving add-on' }
        if (-not $ctx.IsAccountEnabled) { return $null }  # Disabled shared handled by 010-DisabledAccount
        if (-not $ctx.IsLicensed) { return $null }
        # Guard: SHARED_MAILBOX recs assume the shared mailbox itself carries an Exchange
        # entitlement that could be replaced or removed. If the user only carries non-mailbox
        # add-ons (e.g. only MDATP_XPLAT or INTUNE_A_D), the "swap to MDO P1 add-on" math is
        # nonsensical -- the productive guidance there is "remove the non-mailbox SKU", which
        # is not in scope of this scenario. Bail.
        # BF-013: the pattern is applied to the ALIAS-RESOLVED base, not the raw held
        # partnumber. 20 Exchange-bearing suites failed this regex outright -- every
        # no-Teams / EEA / HUB spelling of E3, E5, Business Basic/Standard/Premium and
        # Office 365 E3/E5 -- so a shared mailbox licensed with one of them returned $null
        # here and fell through to 025-NonHumanPremium's EXO Plan 2 downgrade instead of
        # being assessed as the shared mailbox it is. 17 of the 20 alias to a base this
        # pattern already covers, so resolving closes the family generically rather than
        # growing the alternation forever (Get-TenantFamilyInfo precedent, PR #49).
        #
        # The remaining 3 (MEETING_ROOM, MTR_PREM, Microsoft_Teams_Rooms_Pro) are the Teams
        # Rooms licences. The catalogue then gave them Exchange tokens; since 2026-10-03 their
        # rows carry none (Microsoft Learn lists no Exchange plan in them), and they stay OUT
        # of scope BY DESIGN: a Teams Room resource belongs to 160-RoomEquipment /
        # 025-NonHumanPremium, and this scenario's "convert to a free shared mailbox" advice
        # would be wrong for a room device. A test pins that exclusion so widening it later
        # is a deliberate call, not an accident.
        # Known gap, NOT by design: Microsoft 365 Business Premium Donation (its row equals
        # SPB's, deliberately with no alias) bundles Exchange but misses this pattern, so a
        # shared mailbox holding only the donation is not assessed here. It has no price, so
        # no figure is lost; an Exchange plan held beside it enters by its own partnumber.
        $exchangeBearingPattern = '^(EXCHANGE|O365_BUSINESS|SMB_BUSINESS|SPB|SPE_E|SPE_F|M365_F|M365_BUSINESS|STANDARDPACK|DESKLESSPACK|ENTERPRISEPACK|ENTERPRISEPREMIUM|MICROSOFT365_E|DEVELOPERPACK_E|M365EDU)'
        $_skuData020 = if ($tenant) { $tenant.SkuData } else { $null }
        $hasExchangeBearingSku = @($ctx.SkuList | Where-Object {
            (Resolve-SkuCanonicalBase -Sku $_ -SkuData $_skuData020) -match $exchangeBearingPattern
        }).Count -gt 0
        if (-not $hasExchangeBearingSku) { return $null }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $mbSizeMB = $ctx.MailboxSizeMB
        $mbDisplay = if ($null -ne $mbSizeMB) { "${mbSizeMB} MB" } else { "unknown" }
        $userAnnualCost = $ctx.AnnualCost

        # Litigation hold on shared mailbox - license MUST be retained
        # Shared mailboxes on hold REQUIRE a license (cannot be unlicensed or deleted)
        # Savings=0 is deliberate, not inconsistent with 040/050/135 keeping full savings on
        # their own hold branches -- see the DESIGN NOTE in 010-DisabledAccount.ps1's
        # litigation-hold block for the full rationale (no reclaim path exists at all here,
        # vs. a path that exists today or once the hold lifts elsewhere).
        if ($ctx.IsLitigationHold) {
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX_HOLD'
            # A hold is asserted only on affirmative evidence (audit finding 01); the licence is kept either way.
            $holdKind020    = Get-LoaHoldKindPhrase -Ctx $ctx
            $rec.Text       = if ($holdKind020) {
                "Shared mailbox ($mbDisplay) is on $holdKind020 and requires $holdLicence020 to maintain the hold. Shared mailboxes on hold cannot be unlicensed or deleted -- doing so may result in data loss."
            } else {
                "Shared mailbox ($mbDisplay) has hold information from Exchange Online that does not establish what is preserved. Review with the records owner which holds apply, and keep the license until that is established."
            }
            $rec.Savings    = 0
            $rec.Confidence = if ($holdKind020) { 'High' } else { 'Review' }
            $rec.Tier       = 3
            if ($dlpGate020.DlpBlocked) { $rec.Text = $rec.Text.TrimEnd() + $dlpGate020.DlpNote; $rec.Metadata['RemediationIneligible'] = $true }
            $results.Add($rec)
            return $results.ToArray()
        }

        # Mailbox size unknown -- retain-only (DR-016/D3): this branch never books savings and
        # must not share a tag with the two branches below that DO (safe-remove, MDO-netted
        # swap) -- otherwise a row that also carries a real savings tag (e.g. 210-ArchiveWaste's
        # REDUNDANT_ARCHIVE) risks this $0 review winning the remediation engine's single-
        # claimant race just because it fires first (Priority 20). SHARED_MAILBOX_RETAIN is a
        # dedicated Hygiene:true tag (remediation/RemediationActions.json) for exactly this.
        if ($null -eq $mbSizeMB) {
            # Twin fix (cubic review follow-up on 010-DisabledAccount.ps1's identical
            # branch): this guard runs before the archive/MDO checks below, which is
            # correct for the SAVINGS decision, but must not silently drop those two
            # blockers from the REVIEW wording just because it intercepts first.
            $blockers020 = [System.Collections.Generic.List[string]]::new()
            if ($ctx.ArchiveStatus -eq 'Active') {
                [void]$blockers020.Add("this mailbox also has an active in-place archive -- if size is confirmed under 50 GB, $keepArchive020 is still needed to keep the archive")
            }
            # Archive-precedence exclusion (independent review follow-up, cubic round 3):
            # once size is confirmed, the real MDO branch below is never reached on an
            # active-archive account (its own -ne 'Active' gate) -- without this exclusion
            # here, an account with BOTH blockers would be told to expect an MDO P1 add-on
            # in this preview, but the real card it eventually gets only ever mentions the
            # archive.
            if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk -and $ctx.ArchiveStatus -ne 'Active') {
                # cubic round 4: MdoPolicyCoverage can list 'BuiltInProtection' (Microsoft's
                # free preset, no licensing dependency) alongside a real policy -- exclude it
                # so the count reflects only the licensable dependency, matching the
                # tenant-wide convention (110-ComplianceGaps and 010's own compliance note).
                $mdoCount020 = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                [void]$blockers020.Add("this mailbox is also covered by $mdoCount020 Defender for Office 365 $(if ($mdoCount020 -eq 1) { 'policy' } else { 'policies' }) -- if size is confirmed under 50 GB, a standalone Defender for Office 365 P1 add-on is still needed to keep that protection")
            }
            $blockerNote020 = if ($blockers020.Count -gt 0) { " Note: $($blockers020 -join '; ')." } else { "" }
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX_RETAIN'
            $rec.Text       = "Shared mailbox size unknown (usage report missing). Review whether the mailbox is under 50 GB and not on hold before removing the license.$blockerNote020"
            $rec.Confidence = 'Review'
            $rec.Tier       = 2
            # Audit finding 32: while the telephone service is open the card states what is known and no condition for a removal.
            if ($dlpGate020.Phone.Blocked) {
                $sizeKeep020 = "$(if ($ctx.ArchiveStatus -eq 'Active') { ' The mailbox has an active in-place archive.' })$(if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk) { ' A Defender for Office 365 policy covers the mailbox.' })"
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate020 -RemovedSkus @($ctx.SkuList) -Lead 'Shared mailbox size unknown (usage report missing).' -Keep $sizeKeep020
            }
            $results.Add($rec)
            return $results.ToArray()
        }

        # Over 50 GB - needs Plan 2
        if ($mbSizeMB -ge 51200) {
            # RC7 ordinal 11: the Business Basic/Standard/Premium clause this branch used to
            # carry was WRONG, not merely unverified -- Microsoft Learn (Exchange Online
            # limits; About shared mailboxes; Create/Convert a shared mailbox) consistently
            # ties the shared-mailbox 50->100 GB bump to an Exchange Online Plan 2 license (or
            # an E3/E5 suite that bundles it) ONLY. The Exchange Online limits storage table's
            # own "Shared mailboxes" row caps Business Basic/Standard/Premium at 50 GB; only
            # the Enterprise E3/E5 column carries the 100 GB footnote. Get-MailboxQuotaGB's
            # July 2026 100 GB override is documented (and used everywhere else in this repo)
            # as a PRIMARY/user-mailbox quota change -- it does not apply to shared mailboxes,
            # so a customer licensing this mailbox with Business Premium expecting 100 GB
            # would stay capped at 50 GB. Only the two Learn-confirmed targets remain.
            # Retain-only (DR-016/D3, see the mailbox-size-unknown branch above for the full
            # rationale): SHARED_MAILBOX_RETAIN, not SHARED_MAILBOX.
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX_RETAIN'
            $rec.Text       = "Shared mailbox over 50 GB ($mbDisplay) -- requires Exchange Online Plan 2 (100 GB + auto-expanding archive) or an E3/E5 suite. Exchange Plan 1 and Business Basic/Standard/Premium all cap shared mailboxes at 50 GB."
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # MDO coverage -- keeping Defender for Office 365 protection requires an MDO-bearing
        # license on the mailbox. This branch fires whether the coverage comes from a standalone
        # MDO P1 add-on OR is bundled in a suite the mailbox already holds (E3/E5 family, SPB):
        # in BOTH cases removing the current license drops the mailbox out of MDO scope, so it
        # must be routed here (to the netted right-size / both-options rec), NOT to the Tier-1
        # "safe to remove" fall-through. That mis-route was the CRITICAL RC5 defect -- a suite
        # already carrying ATP_ENTERPRISE was previously excluded via a -not $hasDefenderForO365
        # clause and booked as a full-cost removal with no MDO caveat.
        # Guard: an active in-place archive also needs the archive-preserving license (Plan 2,
        # or Plan 1 + Archive add-on) -- that requirement supersedes the "swap to standalone
        # MDO P1" math, so defer to the active-archive branch below when ArchiveStatus is Active.
        if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoSharedDomainOk -and $ctx.ArchiveStatus -ne 'Active') {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
            $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX'
            # BF-049: this count had NO BuiltInProtection filter at all, so Microsoft's free
            # automatic preset was counted as if it created a licensing dependency -- the error
            # RC6 ord 40 fixed in 110-ComplianceGaps. The split is ';\s*' + Trim because the
            # orchestrator joins coverage with "; " (a bare -split ';' leaves a leading space on
            # every token after the first, so the exclusion only bites when the preset happens to
            # sort first -- which is exactly what a hand-written fixture tends to produce).
            # The count cannot reach 0 here: this branch is gated on MdoCoverageNonBuiltIn, so at
            # least one non-preset policy exists by construction.
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ -and $_ -ne 'BuiltInProtection' -and $_ -ne 'Built-in Protection' }).Count
            $rec.Text       = "Shared mailbox ($mbDisplay) is under 50 GB but sits within the scope of $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' }), and keeping that protection requires an MDO-bearing license on the mailbox. Both directions are worth reviewing -- if this mailbox does not need Defender for Office 365 coverage, consider whether the license can be removed (the mailbox would then fall out of MDO scope); if the coverage should be retained, consider a standalone Defender for Office 365 P1 add-on ($([char]0x20AC)$($mdoP1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) in place of the current license so protection continues at lower cost. Current annual cost: $([char]0x20AC)$($userAnnualCost.ToString('N2', [cultureinfo]::InvariantCulture)).$($ctx.MdoUpnNote)"
            # NOTE: zero MUST be [decimal] -- a bare int 0 lets the .NET binder pick
            # Math.Max(int, int) and silently truncate the decimal result to a whole euro.
            $rec.Savings    = [math]::Max([decimal]0, $userAnnualCost - $mdoP1Annual)
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            if ($dlpGate020.Blocked) {
                Set-LoaRemovalHold -Rec $rec -Gate $dlpGate020 -RemovedSkus @($ctx.SkuList) `
                    -Lead "Shared mailbox ($mbDisplay) is under 50 GB but sits within the scope of $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })." -Keep "$($ctx.MdoUpnNote)"
            }
            $results.Add($rec)
            return $results.ToArray()
        }

        # Active archive - removing license disables it
        if ($ctx.ArchiveStatus -eq 'Active') {
            $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"
            $exo1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
            $eoaPrice  = Get-SkuMonthlyPrice "EXCHANGE_ARCHIVE"
            # RC7 ordinal 10: the second option previously quoted ONLY the EOA add-on price
            # as if it were the option's total cost, omitting the required Plan 1 base -- the
            # reader misread it as 62% cheaper than Plan 2 when it's actually ~12% cheaper.
            $exo1PlusEoa = $exo1Price + $eoaPrice
            # Retain-only (DR-016/D3, see the mailbox-size-unknown branch above for the full
            # rationale): SHARED_MAILBOX_RETAIN, not SHARED_MAILBOX.
            $rec = [Recommendation]::new()
            $rec.Tag        = 'SHARED_MAILBOX_RETAIN'
            $plan1Retain020 = if ($dlpGate020.DlpBlocked) { '' } else { " or Exchange Online Plan 1 + Archiving add-on ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture)) + $([char]0x20AC)$($eoaPrice.ToString('N2', [cultureinfo]::InvariantCulture)) = $([char]0x20AC)$($exo1PlusEoa.ToString('N2', [cultureinfo]::InvariantCulture))/mo combined)" }
            # Audit finding 32: no replacement is suggested while the telephone service is open.
            $retainAdvice020 = if ($dlpGate020.Phone.Blocked) { '' } else { " To maintain archive access, consider an Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$plan1Retain020." }
            $rec.Text       = "Shared mailbox ($mbDisplay) is under 50 GB but has an active in-place archive. Removing the license will disable the archive.$retainAdvice020"
            $rec.Savings    = 0
            $rec.Confidence = 'High'
            $rec.Tier       = 2
            $results.Add($rec)
            return $results.ToArray()
        }

        # Safe to remove license
        $mdoCoverageChecked = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { $tenant.MdoCoverageChecked } else { $true }
        $mdoWarning = if (-not $mdoCoverageChecked) {
            " Note: MDO policy scope was not evaluated -- verify this mailbox is not covered by Defender policies before removing license."
        } else { "" }
        $archiveWarning = if (-not $ctx.ArchiveStatus) {
            " Note: Archive status could not be verified -- confirm no in-place archive exists before making license changes."
        } else { "" }

        # Batch 3 Item 5: this branch is only reachable because the hold/archive/MDO-scope
        # guards all passed -- say so, but ONLY for checks that actually ran (RC2): on
        # -SkipEXO the hold/archive fields silently read clear, and the MDO half must not
        # claim "no scope" when coverage exists (guard can pass via the shared-domain
        # heuristic) or when MDO coverage was not checked at all.
        # -Ctx (2026-07-26 per-user depth gate): a structural no-op HERE -- this branch is
        # only reachable for a shared mailbox, and ctx.IsSharedMailbox derives from
        # MailboxType, so the account is always one the EXO sweep returned. Passed anyway so
        # every call site carries the same contract and a future non-shared branch cannot
        # silently inherit the tenant-wide check.
        $smExoVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
        # cubic r1: an empty ArchiveStatus means "not verified" (see $archiveWarning
        # above) -- the archive claim must not contradict that warning on the same card.
        $smArchiveKnown = [bool]$ctx.ArchiveStatus
        $smMdoClear = $mdoCoverageChecked -and -not $ctx.MdoCoverageNonBuiltIn
        $smCheckParts = @()
        if ($smExoVerified -and $smArchiveKnown) { $smCheckParts += 'no litigation hold and no active archive detected' }
        elseif ($smExoVerified) { $smCheckParts += 'no litigation hold detected' }
        if ($smMdoClear)    { $smCheckParts += 'no Defender for Office 365 policy scope detected' }
        $smChecksNote = if ($smCheckParts.Count -gt 0) { " Checks passed for this mailbox: $($smCheckParts -join '; ')." } else { "" }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'SHARED_MAILBOX'
        $rec.Text       = "A shared mailbox under 50 GB (this one: $mbDisplay) typically does not require a user license.$mdoWarning$archiveWarning$smChecksNote"
        $rec.Savings    = $userAnnualCost
        $rec.Confidence = 'High'
        $rec.Tier       = 1
        # Tier-1 stamping convention (tracker 2026-09-01-tier1-supersede-vs-partial-claim,
        # written down at OutputWriter's Tier-1 override): this arm books the account's whole
        # AnnualCost, so it claims the whole PAID stack -- name it. The netted MDO arm above
        # (:166) deliberately stays unstamped: it is Tier 2, so it never reaches that
        # override, and it keeps a licence on the seat rather than taking the stack away.
        if ($rec.Savings -gt 0) { $rec.Metadata['FlaggedSkus'] = [string[]](Get-PaidSkuStack -Ctx $ctx -Tenant $tenant) }
        if ($dlpGate020.Blocked) {
            Set-LoaRemovalHold -Rec $rec -Gate $dlpGate020 -RemovedSkus @($ctx.SkuList) `
                -Lead "Shared mailbox ($mbDisplay) is under 50 GB." -Keep "$mdoWarning$archiveWarning$smChecksNote"
        }
        $results.Add($rec)
        return $results.ToArray()
    }
}
