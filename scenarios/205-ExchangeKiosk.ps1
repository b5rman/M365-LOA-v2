# 205-ExchangeKiosk.ps1 - Exchange Plan 1 -> Kiosk downgrade for OWA-only users, or removal of the
# Plan 1 where a held licence (Microsoft 365 F3 and its kin) already provides Kiosk
# Source: M365-LOA.ps1 lines 4632-4660
@{
    Tag = 'EXO_KIOSK'; Category = 'Exchange Kiosk Candidate'; Tier = 2; Confidence = 'Medium'; Priority = 205
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsDormant) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        # Exchange Online Kiosk supports no holds at all (In-Place Hold / Litigation Hold
        # both unsupported per the EXO service description feature table). Recommending a
        # downgrade off a hold-bound Plan 1 mailbox would break the hold -- data-loss risk.
        if ($ctx.IsLitigationHold) { return $null }
        # Admin identities need full mail access for tenant management (alerts, signed
        # reports, vendor notifications). A small/OWA-only admin mailbox reflects that
        # the admin doesn't use the account for daily mail, not that Kiosk is the
        # right shape -- Kiosk's 2 GB cap and no-Outlook-desktop posture would block
        # legitimate admin operations. Suppress.
        # Audit finding 07: an account whose admin status this run could not confirm is not shown to be a non-admin, so the card stands down for it too.
        if ($ctx.IsAdmin -or (Test-LoaAdminStatusUnresolved -Ctx $ctx)) { return $null }
        # A trusted archive-size reading is direct provisioning evidence, including zero.
        # Bare Kiosk has no archive, so an archive-bearing seat can reach it only together
        # with Exchange Online Archiving. Presence flags remain independent evidence when
        # the retained per-mailbox size could not be measured.
        $archiveReading205 = Get-ArchiveSizeReading -Ctx $ctx
        $archiveProvisioned205 = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or
            $ctx.HasCrossPremisesArchive -or $ctx.AutoExpandingArchive -or $archiveReading205.Measured)
        $archiveMissingSources205 = @($ctx.PSObject.Properties['MissingDataSources'].Value)
        $archiveStateUnresolved205 = ($archiveReading205.Malformed -or
            ($archiveReading205.Unmeasured -and $archiveMissingSources205 -contains 'ArchiveSize'))
        $archiveProtectionRequired205 = ($archiveProvisioned205 -or $archiveStateUnresolved205)

        # GUEST_REVIEW (2026-09-03 same-seat sweep, fix round): 125-GuestReview books the
        # guest's residual whole stack and runs at Priority 125, BEFORE this scenario, so
        # its Get-PriorClaimedSkus netting cannot reach this card and it emits no tag the
        # chain above sees. Found by the reworked matrix guard rather than named in the
        # brief: a Kiosk downgrade of a plan 125 says the guest should not hold at all is
        # void advice, and the two summed EUR 194.04 + EUR 21.24 (with a third card) on an
        # EUR 236.04 licence.
        #
        # SAVINGS-AWARE (class-(a) rule): 125's free-SKU and unpriced-dependency arms book
        # 0, and there this card's own finding stands.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the first known limit of the v0.9.230 release): 135 runs
        # BEFORE this card and puts a forward-only mailbox forward for conversion to a free Mail
        # Contact, which frees the Exchange plan this card would step down to Kiosk, so the Kiosk
        # step beside it books euros the conversion already counts -- with or without 130's
        # legacy-protocol replacement, beside which 135 books exactly the Exchange plan 130 keeps.
        # Savings-aware (Helpers' Test-ForwardingReclaimBooked): an internal forward, measured
        # activity beyond the forward, or earlier cards that already count the whole licence leave
        # 135 at 0, and there the Kiosk step stays a live option.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }
        # Suppress when Tier-1 removal already recommended (downgrade is moot)
        if ($priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('NO_ACTIVITY') -or
            $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('AUTOMATION_ACCOUNT')) { return $null }

        $hasStandaloneExoPlan1 = @($ctx.SkuList | Where-Object { $_ -eq "EXCHANGESTANDARD" }).Count -gt 0
        if (-not $hasStandaloneExoPlan1) { return $null }
        # Skip if EXCHANGESTANDARD specifically was flagged as duplicate (not blanket tag
        # check). BF-041: was a verbatim re-implementation of Test-SkuClaimedByPrior's body;
        # the helper checks both 070 tags the same way, so this is a behaviour-preserving
        # consolidation onto the single source of truth.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku 'EXCHANGESTANDARD') { return $null }
        # Register item 74: 070 withdrew its claim because 080 moves the suite; this license stays with the new plan.
        if (Test-SkuKeptWithMovedPlan -PriorResults $priorResults -Sku 'EXCHANGESTANDARD') { return $null }

        # 130 publishes the complete source stack it removes when its legacy-protocol route
        # books money. That route and this Kiosk swap are alternative targets for the same
        # Plan 1; the add-on it removes also cannot be described here as retained coverage.
        if ($archiveProtectionRequired205 -and $priorResults.ContainsKey('LEGACY_SERVICE')) {
            foreach ($legacyRec205 in @($priorResults['LEGACY_SERVICE'] | Where-Object { $_.Savings -gt 0 })) {
                if ($legacyRec205.Metadata -and $legacyRec205.Metadata.ContainsKey('WholeStackRemovedSkus') -and
                    ([string[]]$legacyRec205.Metadata['WholeStackRemovedSkus']) -contains 'EXCHANGESTANDARD') { return $null }
            }
        }

        # A Kiosk downgrade is for a mailbox whose owner reads mail in the BROWSER. A
        # mailbox with no measured email at all is not "OWA-only usage", it is no usage --
        # and 275-StandaloneExoShelfware owns that seat, recommending the plan be removed
        # rather than shrunk.
        #
        # ROOT-CAUSE FIX for the pair the reworked matrix guard surfaced (2026-09-03): on a
        # non-guest zero-email web-only EXCHANGESTANDARD holder, this card booked EUR 21.24
        # to downgrade the very plan 275 booked EUR 42.00 to remove, so the savings
        # breakdown carried EUR 63.24 of slices against an EUR 42.00 licence and the two
        # cards contradicted each other. It could not be fixed with a defer in either
        # direction: 205 runs at Priority 205 and 275 at 275, so this scenario cannot see
        # 275's claim, and a defer inside 275 would make the STRONGER card (remove the
        # whole plan) stand down in favour of the weaker one (shrink it). The honest fix is
        # this gate -- the downgrade premise was never true on a zero-email mailbox.
        #
        # EmailRead is read as well as EmailTotal because EmailTotal is send+receive and
        # deliberately excludes reads (275 checks both for the same reason): a mailbox that
        # is only ever READ is exactly the OWA-only shape this scenario is for.
        if (-not ($ctx.EmailTotal -gt 0 -or $ctx.EmailRead -gt 0)) { return $null }

        if ($ctx.UsesOutlookDesktop) { return $null }
        $usesEmailMobile = ($ctx.EmailClientsStr -match 'Outlook Mobile|Other Mobile')
        if ($usesEmailMobile) { return $null }
        # Exchange Online Kiosk supports POP but explicitly does not support IMAP (EXO
        # service description feature table footnote). A user actively using IMAP4 would
        # lose that access on conversion.
        # Audit finding 10: the one reading 080 and 081 use. A cell holding False, 0 or No is not use.
        if ((Get-LoaMailProtocolReading -Ctx $ctx -Tenant $tenant -Protocol IMAP4) -eq 'Used') { return $null }
        # Kiosk's 2 GB cap: gate at 1843 MB (90%) to match 170-StorageWarnings.ps1's own
        # Kiosk storage-warning threshold -- recommending a user INTO a plan where they'd
        # already trip that warning on the very next run is not a sound downgrade target.
        if ($null -eq $ctx.MailboxSizeMB -or $ctx.MailboxSizeMB -ge 1843) { return $null }

        $exoP1Price   = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
        $exoKioskPrice = Get-SkuMonthlyPrice "EXCHANGEDESKLESS"
        $exoP1PriceKnown = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
            $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGESTANDARD')
        # The getter deliberately collapses absent and authored-zero rows to 0. The map
        # retains the distinction needed here: configured zero is a known target price;
        # an absent Kiosk row cannot support a monetary downgrade claim.
        $exoKioskPriceKnown = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
            $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGEDESKLESS')
        $kioskTargetEligible205 = $tenant -and $tenant.SkuData -and
            (Test-SkuInCatalogue -Sku 'EXCHANGEDESKLESS' -SkuData $tenant.SkuData) -and
            (Get-SkuMailboxGrant -Sku 'EXCHANGEDESKLESS' -SkuData $tenant.SkuData) -eq 'Yes'

        # The caller owns source removal. Only a held archive add-on that survives every
        # earlier positive claim is offered to the shared enabled-entitlement reader; raw
        # effective membership and a legacy EXCHANGEARCHIVE assignment are not proof.
        # 2026-10-03: "archive add-on" is Test-SkuIsArchiveAddOn -- the Exchange Online
        # Archiving add-on, or a licence whose own row carries its archive plan and no mailbox
        # plan (Microsoft 365 F5 Compliance, F5 Security + Compliance, Security and Compliance
        # for Firstline Workers). Those keep the archive beside Kiosk as the add-on does, so
        # pricing a NEW add-on beside one charged the holder for an archive already held.
        $priorClaimed205 = Get-PriorClaimedSkus -PriorResults $priorResults
        $archiveSkuData205 = if ($tenant) { $tenant.SkuData } else { $null }
        $retainedEoaSkus205 = @($ctx.SkuList | Where-Object {
            (Test-SkuIsArchiveAddOn -Sku $_ -SkuData $archiveSkuData205) -and $_ -notin $priorClaimed205
        })
        $retainedEoa205 = $false
        $retainedEoaSwitchedOff205 = $false
        # The held licence that keeps the archive; the archiving add-on when both kinds are held,
        # so its existing wording and price stay where it is one of them.
        $retainedArchiveSku205 = $null
        $pickArchiveSku205 = {
            param([string[]]$Candidates)
            $held = @($Candidates | Where-Object { $_ })
            if ($held -icontains 'EXCHANGEARCHIVE_ADDON') { return 'EXCHANGEARCHIVE_ADDON' }
            if ($held.Count -gt 0) { return [string]$held[0] }
            return $null
        }
        if ($retainedEoaSkus205.Count -gt 0) {
            $retainedArchive205 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant -RetainedSkus $retainedEoaSkus205
            $retainedEoa205 = $retainedArchive205.HasModernEoa
            # 2026-10-03: the held archive add-ons whose OWN archive plan is switched off, read per
            # licence (Test-LicenseArchivePlanOff). The per-user set shows the archive on while any
            # held licence keeps it live, so a licence it credits can still have its own plan off.
            $ownOff205 = @($retainedEoaSkus205 | Where-Object { Test-LicenseArchivePlanOff -Ctx $ctx -Tenant $tenant -Sku $_ })
            if ($retainedEoa205) {
                $providers205 = [string[]]@($retainedArchive205.ProviderSkus | Where-Object { $_ -in $retainedEoaSkus205 })
                $liveProviders205 = [string[]]@($providers205 | Where-Object { $_ -notin $ownOff205 })
                if ($liveProviders205.Count -gt 0) {
                    $retainedArchiveSku205 = & $pickArchiveSku205 $liveProviders205
                } else {
                    # Every licence the per-user set credits has its own plan off: kept as held, and
                    # the card says to switch it back on (the 2026-10-01 rule below).
                    $retainedArchiveSku205 = & $pickArchiveSku205 $providers205
                    $retainedEoaSwitchedOff205 = $true
                }
            } else {
                # 2026-10-01: the add-on is HELD with its archive plan switched off
                # (Get-SwitchedOffArchiveLicenses). It is still the retained archive license --
                # pricing a NEW one beside it charged the holder twice and wiped the saving -- so
                # it is kept as the archive-safe half of the target, and the card says to switch
                # it on. 2026-10-03: the same for a frontline compliance add-on, including one whose
                # own plan is off beside a live copy an earlier card removes (read per licence).
                $flatOff205 = @(Get-SwitchedOffArchiveLicenses -Ctx $ctx -Tenant $tenant -SkuData $archiveSkuData205)
                $switchedOff205 = @($retainedEoaSkus205 | Where-Object { $_ -in $flatOff205 -or $_ -in $ownOff205 })
                if ($switchedOff205.Count -gt 0) {
                    $retainedEoa205 = $true
                    $retainedEoaSwitchedOff205 = $true
                    $retainedArchiveSku205 = & $pickArchiveSku205 ([string[]]$switchedOff205)
                }
            }
        }
        $eoaPriceKnown205 = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
            $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGEARCHIVE_ADDON')
        $eoaPrice205 = if ($eoaPriceKnown205) { Get-SkuMonthlyPrice 'EXCHANGEARCHIVE_ADDON' } else { [decimal]0 }
        # A frontline compliance add-on keeping the archive is named as itself, without its price:
        # it is held for its compliance features, so quoting it beside the Kiosk price would read
        # as the cost of keeping the archive.
        $retainedAddOn205 = ($retainedEoa205 -and $retainedArchiveSku205 -and $retainedArchiveSku205 -ine 'EXCHANGEARCHIVE_ADDON')
        $purchaseEoa205 = ($archiveProtectionRequired205 -and -not $retainedEoa205)

        # 2026-11-01 (owner decision of 2026-10-03): a held licence that ALREADY provides Exchange Online Kiosk
        # -- Microsoft 365 F3, Office 365 F3, their EEA (no Teams) editions or a standalone Exchange Online
        # Kiosk (Test-SkuProvidesExchangeKiosk: the determined 'Yes' on the held row's EXCHANGEDESKLESS token)
        # -- makes the Kiosk mailbox free. This card used to price a NEW Kiosk beside it and book Plan 1 less
        # Kiosk (EUR 21.24/yr), suggesting a licence the holder already had, where removing the standalone
        # Plan 1 saves its whole price (EUR 42.00/yr). Plan 1 beside F3's Kiosk is an upgrade, not a duplicate,
        # so 070 never claims the Plan 1 first. The archive rules are unchanged: bare Kiosk has none, so an
        # archive still needs a retained archive licence or a priced Exchange Online Archiving add-on beside it.
        #
        # The provider must SURVIVE every earlier booked claim, as the retained archive does: a FlaggedSkus claim
        # (Get-PriorClaimedSkus, which names the whole paid stack of a Tier-1 removal) and 130's booked whole-stack
        # replacement, which keeps one Exchange plan and removes the rest of the stack (WholeStackRemovedSkus).
        # On an F3 + Plan 1 POP3 account 130 books F3's whole price, so F3's Kiosk is gone and the purchase-Kiosk
        # downgrade below stays the alternative that sums with that card.
        #
        # 2026-11-02 (owner decision D-K3 of PR #392): the one booked claim that does NOT take the Kiosk away is a 090
        # swap of the provider for a no-Teams edition that still provides it (Microsoft 365 F3 -> Microsoft 365 F3 EEA
        # (no Teams)): the Kiosk mailbox moves with the seat, so the whole Plan 1 still goes. 090 stamps the replacement
        # (Metadata.SwapTargetSku) and Helpers' Get-KioskKeepingSwapTarget answers it only when every booked card naming
        # the provider is such a swap and the replacement's row carries the Kiosk with the determined mailbox grant;
        # anything less (no stamp, a replacement without the Kiosk, a second claim) leaves the provider claimed, as
        # before. The card then names the replacement as where the Kiosk comes from, and asks to verify its Kiosk plan:
        # the switched-off reading below is about the licence being swapped away, not the one the seat moves to. 090's
        # own figure (the swap delta on its licence) stands beside this card's (the Plan 1): two licences, two claims.
        #
        # Microsoft does not allow Kiosk beside Plan 1, so the provider's own Kiosk plan is usually switched off
        # (Get-SwitchedOffKioskLicenses). The card says so only on PER-LICENCE evidence naming the provider it
        # chose; on the per-user set, whose evidence over-reads (a live plan can read as off), and where neither
        # map answers, it asks the reader to verify instead. Evidence decides WORDING only: the entitlement, not
        # the activation, decides the figure. A provider whose plan is live is named first.
        $kioskRemovedByPrior205 = [System.Collections.Generic.List[string]]::new()
        # provider -> the Kiosk-providing replacement a booked 090 moves it to (empty where no claim is such a swap)
        $kioskSwapTargets205 = @{}
        foreach ($claimed205 in $priorClaimed205) {
            $swapTarget205 = Get-KioskKeepingSwapTarget -PriorResults $priorResults -Sku $claimed205 -SkuData $archiveSkuData205
            if ([string]::IsNullOrWhiteSpace($swapTarget205)) {
                [void]$kioskRemovedByPrior205.Add($claimed205)
            } else {
                $kioskSwapTargets205[$claimed205] = [string]$swapTarget205
            }
        }
        if ($priorResults.ContainsKey('LEGACY_SERVICE')) {
            foreach ($legacyStackRec205 in @($priorResults['LEGACY_SERVICE'] | Where-Object { $_.Savings -gt 0 })) {
                if ($legacyStackRec205.Metadata -and $legacyStackRec205.Metadata.ContainsKey('WholeStackRemovedSkus')) {
                    foreach ($removed205 in [string[]]$legacyStackRec205.Metadata['WholeStackRemovedSkus']) { [void]$kioskRemovedByPrior205.Add($removed205) }
                }
            }
        }
        $heldKioskSkus205 = @($ctx.SkuList | Where-Object {
            $_ -ine 'EXCHANGESTANDARD' -and $_ -notin $kioskRemovedByPrior205 -and
            (Test-SkuProvidesExchangeKiosk -Sku $_ -SkuData $archiveSkuData205)
        })
        $heldKioskSku205 = $null
        $heldKioskSwapTarget205 = $null
        $heldKioskOff205 = $false
        $heldKioskVerify205 = $false
        if ($heldKioskSkus205.Count -gt 0) {
            $kioskOff205 = Get-SwitchedOffKioskLicenses -Ctx $ctx -Tenant $tenant -SkuData $archiveSkuData205
            $liveKioskSkus205 = @($heldKioskSkus205 | Where-Object { $_ -notin $kioskOff205.Licenses })
            $heldKioskSku205 = if ($liveKioskSkus205.Count -gt 0) { [string]$liveKioskSkus205[0] } else { [string]$heldKioskSkus205[0] }
            $heldKioskOff205 = ($kioskOff205.Evidence -eq 'PerLicence' -and $heldKioskSku205 -in $kioskOff205.Licenses)
            $heldKioskVerify205 = ($kioskOff205.Evidence -in @('PerUser', 'Unknown'))
            if ($kioskSwapTargets205.ContainsKey($heldKioskSku205)) {
                # The provider is being swapped for the replacement that keeps the Kiosk: the card names the replacement,
                # and the plan sentence asks to verify it -- an off reading belongs to the licence that leaves the seat.
                $heldKioskSwapTarget205 = [string]$kioskSwapTargets205[$heldKioskSku205]
                $heldKioskOff205 = $false
                $heldKioskVerify205 = $true
            }
        }

        $targetPriceKnown205 = if ($heldKioskSku205) {
            (-not $purchaseEoa205 -or $eoaPriceKnown205)
        } else {
            ($exoKioskPriceKnown -and $kioskTargetEligible205 -and
                (-not $purchaseEoa205 -or $eoaPriceKnown205))
        }
        $targetPrice205 = if ($heldKioskSku205) {
            # The Kiosk mailbox is already paid for inside the held licence.
            [math]::Round([decimal]$(if ($purchaseEoa205) { $eoaPrice205 } else { 0 }), 2)
        } else {
            [math]::Round($exoKioskPrice + $(if ($purchaseEoa205) { $eoaPrice205 } else { 0 }), 2)
        }
        if ($exoP1PriceKnown -and $exoP1Price -le 0) { return $null }
        $savings = [math]::Round($exoP1Price - $targetPrice205, 2)
        # A non-positive known delta is not an opportunity. When either price is absent,
        # the computed delta is incomplete and must reach the Review arm below instead of
        # using the getter's zero fallback as evidence to suppress it.
        # An archive-bearing seat is retained as a Review/zero observation because its
        # complete Kiosk+EOA alternative is relevant even when current pricing is not lower.
        if (-not $archiveProtectionRequired205 -and $exoP1PriceKnown -and $targetPriceKnown205 -and $savings -le 0) { return $null }

        $annSavings = [math]::Round($savings * 12, 2)
        $storageDisplay = if ($ctx.MailboxSizeMB -ge 1024) { "$([math]::Round($ctx.MailboxSizeMB / 1024, 1)) GB" } elseif ($ctx.MailboxSizeMB -gt 0) { "$([math]::Round($ctx.MailboxSizeMB, 1)) MB" } else { "0 MB" }

        # CA/MDO compliance note (RC7 ordinal 70): neither the SOURCE sku (standalone
        # Exchange Plan 1) nor the target (Kiosk) includes Entra P1 or MDO P1 -- this is a
        # PRE-EXISTING gap the downgrade does not create or worsen, not something the
        # downgrade "strips." It also only applies when no OTHER held SKU already supplies
        # the entitlement (e.g. an EMS co-hold bundles Entra P1 separately) -- same
        # $_hasEntraP1Plus/$_hasMdoP1Plus idiom already used by 030/040/125.
        $_hasEntraP1Plus = $ctx.Capabilities -and $ctx.Capabilities.ContainsKey('EntraIdTier') -and ($ctx.Capabilities['EntraIdTier'] -in @('P1','P2'))
        $_hasMdoP1Plus   = $ctx.Capabilities -and (($ctx.Capabilities['MdoP1'] -eq $true) -or ($ctx.Capabilities['MdoP2'] -eq $true))
        $kioskCompNote = ""
        # Where a held licence already provides Kiosk the action is removing the Plan 1, not a downgrade.
        $changeNoun205 = if ($heldKioskSku205) { 'removing Exchange Plan 1' } else { 'the downgrade' }
        $kioskNeedsP1 = ($ctx.CaPolicies -and $ctx.CaPolicies -ne '' -and -not $_hasEntraP1Plus)
        $kioskNeedsMdo = ($ctx.MdoCoverageNonBuiltIn -and -not $_hasMdoP1Plus)
        if ($kioskNeedsP1 -or $kioskNeedsMdo) {
            $compParts = @()
            if ($kioskNeedsP1) {
                $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $compParts += if ($caCount) { "Entra P1 ($([char]0x20AC)$($p1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) for $caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })" } else { 'a provisional Entra ID P1 allowance' }
            }
            if ($kioskNeedsMdo) {
                # BuiltInProtection is Microsoft's free automatic preset applied to every
                # mailbox -- excluded so it doesn't inflate the justification for an MDO P1
                # add-on (mirrors the same exclusion in 010/028/030/040/110/135/271).
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $compParts += "MDO P1 ($([char]0x20AC)$($mdoPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) for $mdoCount Defender $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })"
            }
            # Split (S6 verify round, finding 4): with both CA and MDO parts this rendered a
            # 46-word single bullet; two sentences keep the pinned wording intact.
            $kioskCompNote = " Neither Exchange Plan 1 nor Exchange Kiosk includes $($compParts -join ' and '). This is a pre-existing gap $changeNoun205 does not change -- consider adding the missing license(s) or excluding the account from that policy scope."
        }

        # Audit finding 29: on a forwarding mailbox whose send or receive count was not read, no volume is quoted (0 is the counter's
        # word for "not read"). This card speaks there once 135 holds its conversion, which an unread send count does.
        $mail205 = if ($ctx.ForwardingTarget) { Get-LoaMailCountReading -Ctx $ctx } else { $null }
        $mailUnread205 = $mail205 -and ($mail205.Send.State -ne 'Measured' -or $mail205.Receive.State -ne 'Measured')
        $emailVolume = if ($ctx.EmailTotal -gt 0 -and -not $mailUnread205) { ", $(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails') ($($ctx.EmailSend) sent, $($ctx.EmailReceive) received)" } else { "" }

        # RC2 (finding #71): the client-usage claims (UsesOutlookDesktop/EmailClientsStr/
        # EmailApp, read at lines 45-51 above) all come from the emailAppUsage report, which
        # is NOT covered by this scenario's DependsOn=ActivityData token -- if that report
        # failed, every client field reads empty and the gates above pass vacuously, so the
        # rec would assert "no Outlook desktop client observed" as a confirmed fact on
        # unmeasured data. EmailAppUsageData (Helpers.psm1 Get-AvailableDataTokens) surfaces
        # whether that specific report actually downloaded.
        $emailAppMeasured = $tenant -and ($tenant.AvailableData -contains 'EmailAppUsageData')

        # BF-086: hoisted above the text block. It used to be computed at the bottom, which
        # made the correct fix impossible: appending a zeroing after the text was built would
        # leave 'Savings: EUR 1,77/mo (EUR 21,24/yr)' asserted as fact in the sentence
        # immediately before the note saying the check could not be made -- the BF-046 defect
        # class. The text arm and the money must be chosen together.
        $hold205 = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant

        # BF-086 (the money change): the hold guard (:15) and the archive guard (:25) both read
        # EXO-sourced fields that UserContext defaults to the 'not blocked' value, so on a run
        # where Exchange Online data is unavailable for this account BOTH pass VACUOUSLY and
        # this scenario booked the full Kiosk delta anyway, demoting Confidence only.
        #
        # The discriminator is 025-NonHumanPremium:112-127 (BF-014, PR #144), which states the
        # rule explicitly: ZERO the figure when the complete proposed target has no hold/archive
        # rights, and keep the savings with a Confidence demotion only when the target preserves
        # them (025's own target, Exchange Online Plan 2, is the SKU 010/020 name as
        # hold-preserving). A bare Exchange Kiosk target has no archive entitlement; the archive
        # branches below therefore require a verified retained EOA or price a new EOA as part of
        # the target. 205 was not in PR #144's eight-file scope, so it had not applied that same
        # complete-target rule.
        #
        # PR #131's Option A is not at risk: Get-HoldDisclosure's no-cloud-mailbox suppression
        # leg returns Demote = $false, so a determined on-premises account books its savings
        # here by construction. Its HasCrossPremisesArchive leg requires the same complete
        # archive-safe target as every other provisioned archive.
        $rec = [Recommendation]::new()
        $archiveDetail205 = if ($archiveProvisioned205) {
            if ($archiveReading205.Measured) {
                "The archive is provisioned and measured at $($archiveReading205.Mb) MB."
            } else {
                'The archive is provisioned, but its size could not be measured this run.'
            }
        } elseif ($archiveStateUnresolved205) {
            'Archive presence and size could not be measured this run.'
        } else { '' }
        $archiveTarget205 = if ($archiveProtectionRequired205) {
            if ($retainedEoa205) {
                'Exchange Kiosk'
            } else {
                "Exchange Kiosk paired with Exchange Online Archiving"
            }
        } else { 'Exchange Kiosk without the Exchange Online Archiving add-on' }
        $retainedEoaCostDisclosure205 = if ($archiveProtectionRequired205 -and $retainedAddOn205) {
            " The retained $(Resolve-SkuFriendlyName $retainedArchiveSku205) includes Exchange Online Archiving, so no separate archiving add-on is needed."
        } elseif ($archiveProtectionRequired205 -and $retainedEoa205) {
            if ($eoaPriceKnown205) {
                " The retained Exchange Online Archiving add-on remains separately licensed at $([char]0x20AC)$($eoaPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo."
            } else {
                ' The retained Exchange Online Archiving add-on remains separately licensed; its price is unavailable.'
            }
        } else { '' }
        if ($archiveProtectionRequired205 -and $retainedEoaSwitchedOff205) {
            $retainedEoaCostDisclosure205 += ' Its archive plan is switched off for this account, and switching it back on is what keeps the archive protected on Exchange Kiosk.'
        }
        # The mail clients the email app report observed, named from its own fields (2026-10-05). The
        # gates above rule out Outlook desktop, Outlook or other mobile clients and IMAP, but not POP3 or
        # SMTP -- Exchange Kiosk supports both -- so "uses OWA only ... web-only access" was asserted on a
        # mailbox read only through POP3, beside 130's card saying no OWA was used, and on a mailbox the
        # report observed no client for at all. The OWA sentence now renders only where the report saw
        # OWA alone; elsewhere the card names what it saw, or that it saw no Outlook desktop client.
        $observed205 = @(([string]$ctx.EmailClientsStr) -split ';\s*' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $clientNames205 = @(@('OWA', 'POP3', 'SMTP') | Where-Object { $observed205 -contains $_ })
        $popNote205 = if ($clientNames205 -contains 'POP3') { ' Exchange Kiosk supports POP, though not IMAP.' } else { '' }
        $measuredUse205 = if ($clientNames205.Count -eq 1 -and $clientNames205[0] -eq 'OWA') {
            "uses OWA only, $storageDisplay storage (< 2 GB)$emailVolume, web-only access -- no Outlook desktop client observed in the report period."
        } elseif ($clientNames205.Count -gt 0) {
            "uses $($clientNames205 -join ' and ') only, $storageDisplay storage (< 2 GB)$emailVolume -- no Outlook desktop client observed in the report period.$popNote205"
        } else {
            ''
        }
        # The booked and hold arms read "Has Exchange Plan 1 (price) but uses ...": with no client observed
        # there is nothing to contrast, so that lead lists the mailbox facts instead.
        $clientLead205 = if ($measuredUse205) {
            " but $measuredUse205"
        } else {
            ", $storageDisplay storage (< 2 GB)$emailVolume -- no Outlook desktop client observed in the report period."
        }
        $verifyBefore205 = if ($heldKioskSku205) { 'before removing Exchange Plan 1' } else { 'before downgrading' }
        $clientContext205 = if ($emailAppMeasured -and $measuredUse205) {
            $measuredUse205
        } elseif ($emailAppMeasured) {
            "has $storageDisplay storage (< 2 GB)$emailVolume -- no Outlook desktop client observed in the report period."
        } else {
            "has $storageDisplay storage (< 2 GB)$emailVolume. Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use $verifyBefore205."
        }
        # The held-Kiosk wording (2026-11-01, above): name the licence whose Kiosk the mailbox moves onto, price
        # only an archiving add-on bought to keep an archive, and say what to do about the Kiosk plan.
        # Built as short literals of their own: an arm literal that carried them read, to the static-literal
        # ratchet (tests/AssessmentTextBudget.Tests.ps1), as one sentence glued to the client context, whose
        # closing period sits inside an interpolation.
        $heldKioskSource205 = ''
        $heldEoaWith205 = ''
        $heldKioskHas205 = ''
        $heldKioskMove205 = ''
        $heldKioskOffNote205 = ''
        if ($heldKioskSku205) {
            if ($heldKioskSwapTarget205) {
                # The Kiosk comes with the no-Teams edition the Teams-unbundling card proposes (2026-11-02, above).
                $heldKioskSource205 = "the $(Resolve-SkuFriendlyName $heldKioskSwapTarget205) license proposed in place of its $(Resolve-SkuFriendlyName $heldKioskSku205)"
                $heldKioskHas205 = "This account would keep Exchange Kiosk through $heldKioskSource205"
            } else {
                $heldKioskSource205 = "its $(Resolve-SkuFriendlyName $heldKioskSku205) license"
                $heldKioskHas205 = "This account already has Exchange Kiosk through $heldKioskSource205"
            }
            if ($purchaseEoa205) {
                $heldEoaWith205 = if ($eoaPriceKnown205) { " with Exchange Online Archiving at $([char]0x20AC)$($eoaPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo" } else { ' with Exchange Online Archiving' }
            }
            $heldKioskMove205 = "${heldKioskHas205}: moving the mailbox onto it$heldEoaWith205 and removing Exchange Plan 1"
            # One sentence about the Kiosk plan, by what the inventory can say (Get-SwitchedOffKioskLicenses): that
            # it IS switched off only on per-licence evidence naming the chosen licence; a request to verify where
            # the evidence over-reads or is absent; nothing where the plan reads live.
            if ($heldKioskOff205) {
                $heldKioskOffNote205 = ' Its Exchange Kiosk plan is switched off for this account, as Microsoft does not allow it beside Exchange Plan 1; switch it back on in the same change that removes Exchange Plan 1, or the mailbox has no Exchange plan.'
            } elseif ($heldKioskVerify205) {
                $heldKioskOffNote205 = " Verify that this license's Exchange Kiosk plan is enabled as part of removing Exchange Plan 1."
            }
        }

        if (-not $exoP1PriceKnown -or -not $targetPriceKnown205) {
            # Where a held licence provides the Kiosk, neither its price nor the catalogue's naming of it as a
            # purchasable target is an input of the figure, so neither is a missing price.
            $missingPriceSentence205 = if (-not $heldKioskSku205 -and -not $kioskTargetEligible205) {
                'The current catalogue does not establish Exchange Kiosk as an eligible mailbox target.'
            } else {
                $missingPriceParts205 = @()
                if (-not $exoP1PriceKnown) { $missingPriceParts205 += 'held Exchange Plan 1' }
                if (-not $heldKioskSku205 -and -not $exoKioskPriceKnown) { $missingPriceParts205 += 'Exchange Kiosk target' }
                if ($purchaseEoa205 -and -not $eoaPriceKnown205) { $missingPriceParts205 += 'required Exchange Online Archiving' }
                if ($missingPriceParts205.Count -eq 1) {
                    "The $($missingPriceParts205[0]) price is not in the current price list."
                } elseif ($missingPriceParts205.Count -eq 2) {
                    "Prices for the $($missingPriceParts205[0]) and the $($missingPriceParts205[1]) are not in the current price list."
                } else {
                    $missingPriceList205 = ($missingPriceParts205[0..($missingPriceParts205.Count - 2)] -join ', ') + ', and ' + $missingPriceParts205[-1]
                    "Missing prices: $missingPriceList205."
                }
            }
            $rec.Text = if ($heldKioskSku205) {
                "Has Exchange Plan 1 and $clientContext205 $archiveDetail205 $heldKioskMove205 may be suitable.$heldKioskOffNote205 $missingPriceSentence205$retainedEoaCostDisclosure205 A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.$kioskCompNote"
            } else {
                "Has Exchange Plan 1 and $clientContext205 $archiveDetail205 $archiveTarget205 may be a suitable downgrade target. $missingPriceSentence205$retainedEoaCostDisclosure205 A savings figure cannot be calculated; review the missing price information and confirm hold/archive requirements before quantifying this opportunity.$kioskCompNote"
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'
        } elseif ($archiveProtectionRequired205 -and $savings -le 0) {
            $targetPriceScope205 = if ($archiveProtectionRequired205 -and $retainedEoa205) { 'as the replacement license' } else { 'as a complete archive-safe target' }
            # Held Kiosk: reachable only with an archiving add-on to buy, priced at or above the Plan 1. No change is
            # proposed, so no sentence about the Kiosk plan.
            $rec.Text = if ($heldKioskSku205) {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and $clientContext205 $archiveDetail205 $heldKioskHas205, but keeping the archive on it needs Exchange Online Archiving at $([char]0x20AC)$($targetPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo.$retainedEoaCostDisclosure205 That combination produces no positive saving at current pricing, so no change is proposed.$kioskCompNote"
            } else {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and $clientContext205 $archiveDetail205 $archiveTarget205 costs $([char]0x20AC)$($targetPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo $targetPriceScope205.$retainedEoaCostDisclosure205 That combination produces no positive saving at current pricing, so no change is proposed.$kioskCompNote"
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'
        } elseif ($emailAppMeasured -and -not $hold205.Demote) {
            $retainedPriceScope205 = if ($archiveProtectionRequired205 -and $retainedEoa205) { ' as the replacement license' } else { '' }
            $rec.Text = if ($heldKioskSku205) {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$clientLead205 $archiveDetail205 $heldKioskMove205 may be a better fit.$heldKioskOffNote205$retainedEoaCostDisclosure205 Savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$kioskCompNote"
            } else {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$clientLead205 $archiveDetail205 $archiveTarget205 costs $([char]0x20AC)$($targetPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo$retainedPriceScope205 and may be a better fit.$retainedEoaCostDisclosure205 Savings: $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$kioskCompNote"
            }
            $rec.Savings = $annSavings
            $rec.Confidence = 'Medium'
        } elseif ($emailAppMeasured) {
            # Client usage IS measured, but hold/archive state is not -- so the OWA-only
            # premise can be asserted while the figure stays conditional. Same two-arm
            # text/savings shape as 120-ExoRightSizing:141-163 and 130:79-86, whose 'If clear,
            # would free approximately' phrasing this borrows: the euro figure stays visible in
            # prose as a conditional, out of the savings column. $hold205.Suffix below names
            # what could not be confirmed.
            $retainedPriceScope205 = if ($archiveProtectionRequired205 -and $retainedEoa205) { ' as the replacement license' } else { '' }
            $rec.Text = if ($heldKioskSku205) {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$clientLead205 $archiveDetail205 If hold state is clear, moving the mailbox onto the Exchange Kiosk included in $heldKioskSource205$heldEoaWith205 and removing Exchange Plan 1 would free approximately $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$heldKioskOffNote205$retainedEoaCostDisclosure205$kioskCompNote"
            } else {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)$clientLead205 $archiveDetail205 If hold state is clear, $archiveTarget205 at $([char]0x20AC)$($targetPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo$retainedPriceScope205 would free approximately $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$retainedEoaCostDisclosure205$kioskCompNote"
            }
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        } else {
            $retainedPriceScope205 = if ($archiveProtectionRequired205 -and $retainedEoa205) { ' as the replacement license' } else { '' }
            $rec.Text = if ($heldKioskSku205) {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo), $storageDisplay storage (< 2 GB)$emailVolume. Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use $verifyBefore205. $archiveDetail205 If confirmed OWA-only, moving the mailbox onto the Exchange Kiosk included in $heldKioskSource205$heldEoaWith205 and removing Exchange Plan 1 would free approximately $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$heldKioskOffNote205$retainedEoaCostDisclosure205$kioskCompNote"
            } else {
                "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo), $storageDisplay storage (< 2 GB)$emailVolume. Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use before downgrading. $archiveDetail205 If confirmed OWA-only, $archiveTarget205 at $([char]0x20AC)$($targetPrice205.ToString('N2', [cultureinfo]::InvariantCulture))/mo$retainedPriceScope205 would free approximately $([char]0x20AC)$($savings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($annSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$retainedEoaCostDisclosure205$kioskCompNote"
            }
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        }

        # Deep-review Task 5 (DR-005), migrated onto the shared Get-HoldDisclosure helper
        # (Task B3, PR #93 tracked follow-up, 2026-07-20). The helper's own confirmed-hold
        # CAUTION branch can never fire here -- a confirmed-true hold already returned $null at
        # the litigation-hold guard (:15) before this point is reached -- so only its
        # unverified-EXO NOTE and its cross-premises-archive NOTE are reachable. Exchange
        # Online Kiosk supports neither holds NOR archives (unlike the helper's hold-only
        # scope), so the archive half of this scenario's own disclosure is kept as a
        # supplemental sentence alongside the helper's Suffix.
        #
        # BF-086 also corrected the verb mismatch this pairing produced: the shared Suffix ends
        # 'before removing the license' (its callers are removal scenarios) while this card
        # proposes a plan change, so the supplemental sentence now names the action instead of
        # simply repeating a different one. The DR-005 note that used to sit here said Savings
        # stays and only Confidence demotes; that is no longer this scenario's policy -- see
        # the BF-014 target-rights argument above the text arms.
        # Keyed on the STATE that produces the helper's cross-premises leg, not on its
        # wording: an account whose primary mailbox is not in Exchange Online but which holds
        # a cloud archive gets a suffix that already NAMES the archive, so the unverified
        # wording would contradict it. Every other demoting path genuinely could not read it.
        #
        # Held Kiosk (2026-11-01): the action IS a licence removal -- of the Plan 1 -- which the shared Suffix's
        # 'before removing the license' already names, so the supplement names it too instead of a plan switch.
        $archiveSuppl205 = if ($archiveProtectionRequired205 -and $heldKioskSku205) {
            " The proposed target includes Exchange Online Archiving, but confirm the mailbox hold state before removing Exchange Plan 1."
        } elseif ($archiveProtectionRequired205) {
            " The proposed target includes Exchange Online Archiving, but confirm the mailbox hold state before switching plans."
        } elseif ($heldKioskSku205) {
            " Archive status also could not be verified this run. Exchange Online Kiosk without the Archiving add-on supports neither holds nor archives, so confirm both before removing Exchange Plan 1."
        } else {
            " Archive status also could not be verified this run. The action considered here is a plan downgrade rather than a license removal, but Exchange Online Kiosk without the Archiving add-on supports neither holds nor archives, so confirm both before switching plans."
        }
        if ($hold205.Demote) {
            $rec.Text += "$($hold205.Suffix)$archiveSuppl205"
            $rec.Confidence = 'Review'
        }

        $rec.Tier = 2
        # Single-claimant metadata (cubic PR #165): this scenario's subject licence is always
        # the standalone Exchange Online Plan 1 gated at :32, and its figure is the Plan 1 ->
        # Kiosk delta. Naming it lets 278-BundleOpportunity's Plan 1 consolidation test the
        # SKU instead of the bare EXO_KIOSK tag, which on a seat also holding a standalone
        # Plan 2 could not tell this claim apart from a claim on the other licence. Stamp only
        # when this card books a positive amount; a zero Review claims no source SKU.
        #
        # The stamps are the same where a held licence already provides the Kiosk (2026-11-01, owner decision):
        # FlaggedSkus stays the Plan 1 -- the licence this card removes, which 278's Plan 1 consolidation
        # and the same-seat matrix guard read -- and ExchangeTargetSkus stays EXCHANGEDESKLESS, the plan the
        # mailbox ends on whether it is bought or held. No stamp names the provider: nothing reads one, and a
        # later card that comes to read 205's claim adds the stamp together with its reader.
        if ($rec.Savings -gt 0) {
            $rec.Metadata.FlaggedSkus = [string[]]@('EXCHANGESTANDARD')
            $rec.Metadata.ExchangeTargetSkus = [string[]]@('EXCHANGEDESKLESS')
            if ($archiveProtectionRequired205) {
                $rec.Metadata.RequiredArchiveSkus = [string[]]@($(if ($retainedAddOn205) { $retainedArchiveSku205 } else { 'EXCHANGEARCHIVE_ADDON' }))
                $rec.Metadata.ArchiveCapacityBasis = if ($retainedEoa205) { 'RetainedModernEoa' } else { 'PurchasedModernEoa' }
            }
        }
        return $rec
    }
}
