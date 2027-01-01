# 271-NeverActivated.ps1 - License assigned but zero app activations
# Detects: licensed, enabled users who sign in but have never activated M365 Apps
# on any platform (Windows, Mac, iOS, Android). Different from 270-StaleActivation
# (which requires activations to exist) and from 050-NoActivity (which checks
# workload usage, not app activation). This catches users who got a license but
# never opened Word/Excel/Outlook/etc.
# Inverse boundary with 270: this fires when ActivatedPlatforms is EMPTY;
# 270 fires when ActivatedPlatforms is non-empty but usage is zero.
@{
    Tag = 'NEVER_ACTIVATED'; Category = 'Never Activated'; Tier = 2; Confidence = 'Medium'; Priority = 271
    # ActivationsData: this scenario fires on the ABSENCE of activations, so a failed
    # activations report download would flag every Apps-SKU user as NEVER_ACTIVATED.
    DependsOn = @('ActivityData', 'ActivationsData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsGuest) { return $null }

        # Must have an Apps-bearing SKU (no point flagging EXO-only or identity-only licenses)
        $appsSkus = @('SPE_E3','SPE_E5','MICROSOFT365_E3','MICROSOFT365_E5',
            'ENTERPRISEPACK','ENTERPRISEPREMIUM','OFFICESUBSCRIPTION',
            'O365_BUSINESS_PREMIUM','SPB','SMB_BUSINESS','O365_BUSINESS',
            'SMB_BUSINESS_PREMIUM','M365_BUSINESS_STANDARD')
        # BF-028: alias-resolve for the MEMBERSHIP TEST only. $naMatchedAppsSkus keeps the HELD
        # spellings because everything downstream needs them -- Get-SkuMonthlyPrice (:139) and
        # the SuiteIncludes TEAMS1 lookup (:122) both key on the partnumber the user actually
        # holds, and canonicalising here would price an EEA variant off its with-Teams base.
        # Held-OR-canonical so the test can only widen, never drop a previously-matching SKU.
        # cubic PR #153 (P2, raised against 270 -- this scenario shares the hop and had the
        # same defect): the unattended-automation licence aliases to SPE_E3, so the hop would
        # admit it and this scenario would conclude "never activated" about a seat whose
        # usage is intentionally unobservable. It matters MORE here than in 270, because this
        # card renders a euro reclaim figure (:149) -- a false positive quotes money.
        # Excluded BEFORE the hop, matching the permanent exclusions in 255 and 256.
        $naMatchedAppsSkus = @($ctx.SkuList | Where-Object {
            $_ -notmatch 'Unattended_License' -and (
                ($_ -in $appsSkus) -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $appsSkus)
            )
        })
        $hasAppsSku = $naMatchedAppsSkus.Count -gt 0
        if (-not $hasAppsSku) { return $null }

        # Core condition: zero activations on any platform
        if ($ctx.ActivatedPlatforms -and $ctx.ActivatedPlatforms -ne '') { return $null }

        # Finding 36: Office activated on a shared computer is not counted per device, so Yes contradicts "never activated". A value of this
        # account that cannot be read withholds the card beside Windows app use only; without a measured No the card says what is open.
        if ($ctx.SharedComputerActivated -eq $true) { return $null }
        if ($ctx.SharedActivationUnreadable -and $ctx.HasWindowsAppUsage) { return $null }
        $naSharedNote = if ($null -eq $ctx.SharedComputerActivated) { ' Shared computer activation could not be checked for this account.' } else { '' }

        # Must have signed in (otherwise dormant/never-signed-in scenarios already cover this)
        if ($ctx.IsDormant) { return $null }
        if (-not $ctx.LastSignIn -or $ctx.LastSignIn -eq '') { return $null }

        # Suppress if higher-priority scenarios already fired
        if ($priorResults.ContainsKey('DORMANT') -or $priorResults.ContainsKey('NO_ACTIVITY') -or
            $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('FRONTLINE') -or $priorResults.ContainsKey('FRONTLINE_RESCUE') -or
            $priorResults.ContainsKey('FRONTLINE_BLOCKED')) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's booked
        # Mail Contact conversion takes this licence away, so right-size candidates beside it are moot.
        # The E3 -> E1 and Business Standard cards now stand down beside it, so without this line the
        # closing below reverted to its generic E1 / Business Basic list beside the conversion on those
        # seats. Savings-aware (Helpers' Test-ForwardingReclaimBooked).
        # 2026-10-09 route ruling: the same stand-down now covers every booked whole-account route through the one
        # predicate (Helpers' Test-WholeAccountRouteBooked: the guest review, the legacy-protocol replacement, the
        # forward-only conversion, the shared-mailbox and non-human removals, the dormancy removals), because advice
        # about right-sizing a licence the route removes is void. The LEGACY_SERVICE term of the closing's target list
        # below needs a booked card, which this gate has already stood the whole card down on, so it can no longer trip;
        # it stays in the list unchanged.
        if (Test-WholeAccountRouteBooked $priorResults) { return $null }

        # Check how long ago the license was assigned (if available from LastLicenseChange).
        # BF-032: this used to fail OPEN in two places -- an EMPTY LastLicenseChange skipped the
        # outer `if` entirely, and an UNPARSEABLE one skipped the inner block -- so in both cases
        # the 14-day grace check simply never ran and a licence assigned yesterday was assessed
        # as though the window had passed. $naAgeUnknown makes the unmeasured state explicit so
        # the card can hedge instead of asserting. The field is normally populated (UserContext
        # fills it from licenseAssignmentStates.lastUpdatedDateTime), so this is an exception
        # path, which is why it hedges rather than suppressing the finding outright.
        $licenseAge = ""
        $naAgeUnknown = $true
        if ($ctx.LastLicenseChange -and $ctx.LastLicenseChange -ne '') {
            # InvariantCulture/RoundtripKind + UtcNow (matches UserContext sign-in parsing):
            # a culture-sensitive Parse against local Get-Date can misread the ISO date and
            # shift the 14-day grace window by the machine UTC offset.
            $changeDate = [datetime]::MinValue
            if ([datetime]::TryParse([string]$ctx.LastLicenseChange, [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind, [ref]$changeDate)) {
                # Full elapsed days: [int] alone rounds, and 13.5 days left the 14-day grace early.
                $daysAgo = [int][math]::Floor(([datetime]::UtcNow - $changeDate).TotalDays)
                if ($daysAgo -lt 14) { return $null }  # Recently assigned, give them time
                $licenseAge = " License was last changed $daysAgo days ago."
                $naAgeUnknown = $false
            }
        }
        # Sentence is capitalised on purpose: both dashboards split prose into bullets on
        # sentence boundaries, so a lowercase-initial sentence is silently glued onto the
        # previous bullet (the PR #107 class).
        $naAgeUnknownNote = if ($naAgeUnknown) {
            " Note: how recently the license was assigned could not be determined for this account, so the 14-day settling-in period normally applied to a new assignment could not be checked -- confirm this is not a recent hire before acting."
        } else { "" }

        # Trade-off list keyed to the recommended target (E1 or Business Basic).
        # Earlier versions of this list compared against F-series limits (2 GB mailbox,
        # F1/F3 OneDrive caps) even though the rec recommends E1/BB -- that produced
        # noise for users who fit E1/BB comfortably (E1: 50 GB mailbox; Business Basic: 100 GB mailbox; both: 1 TB OneDrive) but
        # tripped F-series thresholds. Thresholds now match the actual target.
        $tradeoffs = [System.Collections.Generic.List[string]]::new()
        if ($ctx.MailboxSizeMB -and [decimal]$ctx.MailboxSizeMB -gt 51200) {
            # Outer guard already requires > 51200 MB (50 GB), so this is always >= 1024 MB --
            # always display as GB (a MB-display branch here would be unreachable dead code).
            $mbDisp = "$([math]::Round([decimal]$ctx.MailboxSizeMB / 1024, 1)) GB"
            # Business Basic quota derived from SkuData.MailboxQuotaOverrideGB (CodeRabbit
            # PR24) rather than a hardcoded "100 GB" literal, matching the sibling scenarios.
            $bbQuotaGB = Get-MailboxQuotaGB -SkuData $tenant.SkuData -Skus @('O365_BUSINESS_ESSENTIALS')
            [void]$tradeoffs.Add("mailbox $mbDisp exceeds the 50 GB cap on E1 (Business Basic now allows up to $bbQuotaGB GB, so it may still fit there)")
        }
        # What this run could not read is named below instead of vanishing from the list. Nothing is asked of a mailbox that is not
        # in Exchange Online, or of an account without one.
        $naUnchecked = [System.Collections.Generic.List[string]]::new()
        $naMailboxOpen = (Test-HasMailboxEvidence -Ctx $ctx) -and -not (Test-NoCloudMailbox -Ctx $ctx)
        if ($naMailboxOpen -and $null -eq $ctx.MailboxSizeMB) { $naUnchecked.Add('mailbox size') }
        $naExoVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
        # Without the Exchange reading, the mailbox usage report can still show an archive; it cannot rule one out.
        $naArchive = $ctx.ArchiveStatus -eq 'Active' -or (-not $naExoVerified -and $ctx.HasArchiveMailbox)
        if ($naMailboxOpen -and -not $naExoVerified -and -not $naArchive) { $naUnchecked.Add('archive') }
        if ($naArchive)                       { [void]$tradeoffs.Add("archive is capped at 50 GB on E1/Business Basic (no auto-expanding archive) -- add Exchange Online Archiving or keep a plan with expandable archive if more capacity is needed") }
        if ($ctx.HasCpcEnterprise)            { [void]$tradeoffs.Add("Cloud PC Enterprise assigned (requires E3+ as base; downgrade would unbind it)") }
        # A smaller plan must not suggest withdrawing protection from a potential administrator.
        $protectPolicies = ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) -or
            (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly)
        if ((Get-LoaCaEvidenceView $ctx).General.Count) {
            $caCount = (Get-LoaCaEvidenceView $ctx).General.Count
            $requirement = if ($caCount -eq 1) { 'policy requires' } else { 'policies require' }
            if ($protectPolicies) {
                [void]$tradeoffs.Add("$caCount Conditional Access $requirement at least Microsoft Entra ID P1")
            } else {
                [void]$tradeoffs.Add("$caCount CA $requirement Entra ID P1 (add via EMS or scope-exclude)")
            }
        }
        if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
            # A partly read policy list shows this user in scope, but not of how many policies.
            $mdoAtLeast = if ($tenant.ContainsKey('MdoCoverageChecked') -and -not $tenant.MdoCoverageChecked) { 'at least ' } else { '' }
            if ($mdoCount -gt 0) {
                $requirement = if ($mdoCount -eq 1) { 'policy requires' } else { 'policies require' }
                if ($protectPolicies) {
                    [void]$tradeoffs.Add("$mdoAtLeast$mdoCount Defender for Office 365 $requirement Plan 1 coverage")
                } else {
                    [void]$tradeoffs.Add("$mdoAtLeast$mdoCount MDO $requirement MDO P1 (add standalone or scope-exclude)")
                }
            }
        }
        if ($tenant.ContainsKey('CaDataLoaded') -and -not $tenant.CaDataLoaded) { $naUnchecked.Add('Conditional Access policies') }
        # A partly read Defender policy list that shows this user in scope is the "at least" trade-off above.
        if ($tenant.ContainsKey('MdoCoverageChecked') -and -not $tenant.MdoCoverageChecked -and -not $ctx.MdoCoverageNonBuiltIn -and $ctx.MailboxLocation -ne 'None') {
            $naUnchecked.Add('Defender for Office 365 policies')
        }
        $naUncheckedNote = if ($naUnchecked.Count -gt 0) { " Trade-offs not checked for this account: $($naUnchecked -join ', '). Verify them before choosing a target." } else { "" }

        # Replace the generic "may still be active" hedge with the actual measured signal.
        # UsesWeb/UsesMobile + WebApps/MobileApps come from the M365 Apps Usage report,
        # which is a different source from the Activations report that ActivatedPlatforms
        # reads. So a NEVER_ACTIVATED user (no desktop activations) can still have
        # confirmed web/mobile usage, and we can report it as fact.
        $webMobileStatement = if (-not $ctx.M365App) {
            " M365 Apps Usage data is not present for this user in the report -- web/mobile use cannot be confirmed."
        } elseif ($ctx.UsesWeb -and $ctx.UsesMobile) {
            " Office apps used on web ($($ctx.WebApps -join ', ')) and mobile ($($ctx.MobileApps -join ', ')) in the report period."
        } elseif ($ctx.UsesWeb) {
            " Office apps used on web in the report period ($($ctx.WebApps -join ', '))."
        } elseif ($ctx.UsesMobile) {
            " Office apps used on mobile in the report period ($($ctx.MobileApps -join ', '))."
        } else {
            " No web or mobile Office app use detected in the report period either."
        }

        # The "verify another route" sentence is only useful when we don't already have a
        # confirmed route. If web/mobile use is measured, the route is proven; if it isn't,
        # the consultant still has to verify against out-of-band sources.
        #
        # SIG-05 (signal sweep 2026-08-28): the Cloud PC half of that ask is a fact this
        # run already holds -- for the HasCpcEnterprise population the trade-off list
        # above even STATES the Cloud PC on the same card (the reproduced reference-run
        # shape); the wider family filter below (Business/Frontline Cloud PC) is not
        # named there, but its SkuList evidence is just as measured. Three states:
        # a Cloud PC-class SKU held => state the measured connection picture instead of
        # asking (licence half needs no gate -- SkuList is always loaded); usage report not
        # loaded => the licence fact still renders and only the usage half stays an ask,
        # naming the cause; none held => Cloud PC leaves the ask (Citrix and out-of-window
        # use stay genuinely unmeasurable). The SKU predicate is the whole family filter
        # 050/150 share (Enterprise + Frontline + Business + shared-use), not the
        # Enterprise-only ctx.HasCpcEnterprise -- a Business Cloud PC is a route to Office
        # too. CpcUsageHours is [object] int-or-empty (PR #208 convention), hence the
        # IsNullOrWhiteSpace read.
        $hasConfirmedRoute = ($ctx.UsesWeb -or $ctx.UsesMobile)
        $naCpcHeld = @($ctx.SkuList | Where-Object { $_ -match '^(CPC_|Windows_365_)' }).Count -gt 0
        $naCpcUsageLoaded = ($tenant.ContainsKey('CloudPcUsageLoaded') -and [bool]$tenant.CloudPcUsageLoaded)
        $naCpcHours = if (-not [string]::IsNullOrWhiteSpace([string]$ctx.CpcUsageHours)) { [decimal]$ctx.CpcUsageHours } else { $null }
        # The per-user never-signed-in flag is true when ANY Cloud PC row says so. Beside a row with unread hours it
        # stands only when EVERY row says so: a Cloud PC that was signed into may still be the route to Office.
        $naCpcUnread = Get-LoaCpcUnreadHours -Ctx $ctx -Tenant $tenant
        $naCpcNeverSignedIn = $ctx.CpcNeverSignedIn -and ($null -eq $naCpcUnread -or $naCpcUnread.EveryNeverSignedIn -eq $true)
        $verifyClause = if ($hasConfirmedRoute) {
            ""
        } elseif ($naCpcHeld) {
            if (-not $naCpcUsageLoaded) {
                " A Cloud PC license is assigned but its connection data was not collected this run -- verify Cloud PC use (plus Citrix or web/mobile usage outside the report window) before any change."
            } elseif ($naCpcNeverSignedIn -or ($null -ne $naCpcHours -and $naCpcHours -le 0)) {
                " The assigned Cloud PC shows no connection in the report's window, so it is not a mitigating route -- verify $(if ($naSharedNote) { 'shared computer use, and' } else { 'only' }) Citrix or web/mobile usage outside the report window before any change."
            } elseif ($null -ne $naCpcHours) {
                $naCpcHoursDisp = if ($naCpcHours -eq 1) { '1 connected hour' } else { "$naCpcHours connected hours" }
                " The assigned Cloud PC shows $naCpcHoursDisp in the report's window -- Office use there would not appear as a local activation, so weigh that route before any change."
            } elseif ($null -ne $naCpcUnread) {
                " A Cloud PC license is assigned but the connection report returned no readable connected hours for at least one Cloud PC of this account -- verify Cloud PC use (plus Citrix or web/mobile usage outside the report window) before any change."
            } else {
                " A Cloud PC license is assigned but the connection report returned no usage row for it -- verify Cloud PC use (plus Citrix or web/mobile usage outside the report window) before any change."
            }
        } else {
            " Verify the user has another route to Office (Citrix, or any web/mobile usage outside the report window) before any change."
        }

        # Batch 3 Item 12 (271 variant): the closing proposes "E1 or Business Basic" --
        # if a Basic-family seat is already held, right-sizing means removing this
        # desktop-bearing seat, not acquiring a new Basic one.
        # cubic r2/r3 + r5: with-Teams Basics are always safe to name (never reduce the
        # Teams position); no-Teams Basics are named when removing the matched desktop-
        # bearing SKU(s) leaves the Teams position untouched -- either because no matched
        # subject bundles Teams, or because another RETAINED SKU still supplies TEAMS1
        # (direct, via SkuCoverageAliases, or bundled in a retained suite -- the same
        # retained-base check Helpers' Get-TeamsDependentAddonNote uses).
        $naSuiteIncludes = $tenant.SkuData.SuiteIncludes
        $naCovAliases = if ($tenant.SkuData.ContainsKey('SkuCoverageAliases')) { $tenant.SkuData.SkuCoverageAliases } else { @{} }
        $naSubjectBundlesTeams = @($naMatchedAppsSkus | Where-Object { $naSuiteIncludes.ContainsKey($_) -and $naSuiteIncludes[$_] -contains 'TEAMS1' }).Count -gt 0
        $naTeamsRetained = $false
        foreach ($naOther in @($ctx.SkuList | Where-Object { $_ -notin $naMatchedAppsSkus })) {
            $naCanonical = if ($naCovAliases.ContainsKey($naOther)) { $naCovAliases[$naOther] } else { $null }
            if ($naOther -eq 'TEAMS1' -or $naCanonical -eq 'TEAMS1') { $naTeamsRetained = $true; break }
            if ($naSuiteIncludes.ContainsKey($naOther) -and (@($naSuiteIncludes[$naOther]) -contains 'TEAMS1')) { $naTeamsRetained = $true; break }
        }
        # Hoisted into its own name (cubic PR #204 P2): this IS the Teams-preservation
        # condition, and the widened bridge below has to read the same one rather than a
        # second copy. Naming a no-Teams edition is only safe when removing the desktop-bearing
        # seat leaves the Teams position untouched.
        $naTeamsPositionSafe = (-not $naSubjectBundlesTeams -or $naTeamsRetained)
        $naBizBasicSkus = @('O365_BUSINESS_ESSENTIALS', 'SMB_BUSINESS_ESSENTIALS', 'M365_BUSINESS_BASIC')
        if ($naTeamsPositionSafe) { $naBizBasicSkus += @('Microsoft_365_Business_Basic_(no Teams)', 'Microsoft_365_Business_Basic_EEA_(no_Teams)') }
        $naHeldBasic = @($ctx.SkuList | Where-Object { $_ -in $naBizBasicSkus }) | Select-Object -First 1

        # A3 (PR-B): the bridge below -- "these are alternative resolutions of the same
        # overlap, not additive actions" -- fired only for a co-held Business BASIC, while this
        # card's own closing names TWO right-size candidates: Office 365 E1 and Business Basic.
        # A co-held E1 that 070-DuplicateDetection already claims as redundant is the same
        # overlap and needs the same bridge, or the reader is told to remove the desktop-bearing
        # seat here AND the E1 seat there, as if the two were additive.
        #
        # Held-OR-canonical (the PR #153 rule) so the test can only ever WIDEN, with the HELD
        # spelling kept for display. SKU-precise: only a seat a savings-bearing 070 rec actually
        # claims qualifies -- the same Test-SkuClaimedByPrior call the Basic arm makes.
        # TEAMS-GATED on the same $naTeamsPositionSafe as $naBizBasicSkus above (cubic PR #204
        # P2). An earlier draft argued the gate did not apply because this bridge only
        # DISCLOSES a seat the user already holds -- but the bridge does not stop at
        # disclosure: it says the held seat "may be the one to remove". So a no-Teams Basic
        # that :164 deliberately excluded, beside an Apps suite that supplies Teams, fell
        # through the canonical hop to O365_BUSINESS_ESSENTIALS and got named anyway --
        # precisely what that gate exists to prevent, and it reached the no-Teams E1 spellings
        # too.
        #
        # Applied WHOLESALE here, not per-spelling, and that is not a widening: a WITH-Teams
        # candidate is itself a retained non-subject SKU supplying TEAMS1, so it forces
        # $naTeamsRetained true and the gate open BY CONSTRUCTION. A per-spelling refinement
        # (Test-SkuIsNoTeams as a second disjunct) was written and removed for exactly that
        # reason -- it was unfalsifiable, and a guard that cannot fire is the drift this repo
        # bans. A test holds the construction: a with-Teams candidate keeps its bridge on a
        # subject that bundles Teams.
        #
        # Evaluated only when NO Basic is co-held, so with one the two arms below stay
        # byte-identical to what they have always rendered.
        #
        # The list is exactly the two CANONICAL bases this card's own closing names (see
        # $naE1Label / $naBasicLabel further down). Every EEA / no-Teams / SMB spelling of
        # either reaches them through PlanCapabilityAliases, which is what makes the
        # held-OR-canonical form below load-bearing rather than belt-and-braces -- a literal
        # list of all eight spellings would leave the alias leg unfalsifiable.
        #
        # THE TWO ENTRIES ARE NOT SYMMETRIC, and the asymmetry is why the alias leg must stay.
        # 'O365_BUSINESS_ESSENTIALS' can never match on the HELD leg here, nor via its aliases:
        # every Basic-family spelling that could reach it is in $naBizBasicSkus above (the
        # three with-Teams ones unconditionally, the two no-Teams ones exactly when
        # $naTeamsPositionSafe), so holding any of them either sets $naHeldBasic -- which
        # short-circuits this whole assignment to $null -- or is Teams-gated out here as well.
        # It is carried for completeness and as the canonical target the hop resolves to.
        # 'STANDARDPACK' is the live entry: it matches on the held leg directly, and its two
        # no-Teams spellings reach it ONLY through Resolve-SkuCanonicalBase. Deleting the
        # canonical hop as "belt-and-braces" would therefore delete every no-Teams E1 spelling
        # from this widening; a gate-open test fails exactly there.
        $naOverlapCandidateSkus = @('O365_BUSINESS_ESSENTIALS', 'STANDARDPACK')
        $naClaimedOverlapSku = if ($naHeldBasic) { $null } else {
            @($ctx.SkuList | Where-Object {
                (($_ -in $naOverlapCandidateSkus) -or ((Resolve-SkuCanonicalBase -Sku $_ -SkuData $tenant.SkuData) -in $naOverlapCandidateSkus)) -and
                $naTeamsPositionSafe -and
                (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $_)
            })[0]
        }
        # Which seat the bridge speaks about: the co-held Basic when 070 claimed it (today's
        # behaviour), otherwise the widened candidate.
        $naBridgeSku = if ($naHeldBasic -and (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $naHeldBasic)) {
            $naHeldBasic
        } else { $naClaimedOverlapSku }
        # The bridge's seat noun. 'Basic' on the Basic path keeps every existing string
        # byte-identical; a widened seat is named by its catalogue name, because there is no
        # "E1 seat" shorthand a reader would recognise the way "Basic seat" reads.
        $naBridgeSeatNoun = if ($naClaimedOverlapSku) { Resolve-SkuFriendlyName $naClaimedOverlapSku } else { 'Basic' }
        # "A Microsoft 365 Business Basic seat" but "An Office 365 E1 seat" -- the widened
        # names start with a vowel, so the article cannot stay a literal 'A'.
        $naBridgeArticle = if ("$(if ($naBridgeSku) { Resolve-SkuFriendlyName $naBridgeSku })" -match '^[AEIOU]') { 'An' } else { 'A' }

        # cubic r4 P2 (conf 10): freed-cost disclosure for the co-held-Basic branches below --
        # summed monthly price of the matched Apps-bearing SKUs, priced-only (price-guard
        # convention: omit the sentence rather than render a zero/garbage figure). Mirrors
        # 070-DuplicateDetection's own foreach-accumulator idiom rather than Measure-Object,
        # to keep the running total a real [decimal] end to end.
        [decimal]$naAppsMonthly = 0
        foreach ($naAppSku in $naMatchedAppsSkus) { $naAppsMonthly += Get-SkuMonthlyPrice $naAppSku }
        $naAppsAnnual = [math]::Round($naAppsMonthly * 12, 2)
        # BF-032: the price guard is joined by an assignment-age guard. This sentence is the one
        # place this scenario quotes a euro figure (rec.Savings is 0 on every path), and quoting
        # a removal figure for a seat that may have been assigned yesterday is exactly the false
        # claim the grace window exists to prevent -- so when the age is unmeasured the figure is
        # withheld rather than hedged in place.
        $naFreedCostNote = if ($naAppsMonthly -gt 0 -and -not $naAgeUnknown) {
            " Removing the desktop-bearing seat$(if ($naMatchedAppsSkus.Count -gt 1) { 's' }) would free $([char]0x20AC)$([math]::Round($naAppsAnnual, 2).ToString('N2', [cultureinfo]::InvariantCulture))/yr, and no new $naBridgeSeatNoun purchase is needed since one is already assigned."
        } else { "" }

        # cubic r4 P1 (conf 10): applying both cards as written would have removed BOTH
        # licenses (this card directed removing the desktop-bearing seat while the
        # duplicate-license card separately claims the Basic seat) -- reworded to present the
        # two findings as alternative resolutions of the same overlap, not additive actions.
        # PR S6 (assessment-text plan, Task 7): this was ONE 51-word rendered sentence -- the
        # live worst on the 20260824 run. Cut at the fact boundary into an OBSERVATION (there
        # is an overlap, and the two cards are alternatives -- 33 rendered words) and an
        # ACTION. No fact is dropped, and the action now leads with the renderers' closed
        # isAdvisory form ("Review "), so it floats to the end of the bullet list where this
        # card's advice belongs.
        # A3 (PR-B): the bridge arm is now reached by $naBridgeSku, which is the co-held Basic
        # when 070 claimed it and any other claimed right-size candidate otherwise -- the
        # wording is unchanged, only the seat it names is widened.
        $naCoHeldNote = if ($naBridgeSku) {
            " $naBridgeArticle $(Resolve-SkuFriendlyName $naBridgeSku) seat is already assigned to this user and is separately flagged as redundant by the duplicate-license assessment -- these are alternative resolutions of the same overlap, not additive actions. Review that finding's covering license first, as it may indicate the $naBridgeSeatNoun seat is the one to remove. If the existing $naBridgeSeatNoun seat is retained, right-sizing here means removing this desktop-bearing seat rather than acquiring another $naBridgeSeatNoun seat.$naFreedCostNote"
        } elseif ($naHeldBasic) {
            " A $(Resolve-SkuFriendlyName $naHeldBasic) seat is already assigned to this user -- right-sizing here means removing this desktop-bearing seat rather than acquiring a new Basic seat.$naFreedCostNote"
        } else { "" }

        # Item 6 (PR C 2026-07-24): when another scenario already named and priced a
        # concrete downgrade target for this user, 271's generic "E1 or Business Basic"
        # closing duplicated the advice with a vaguer list and no price -- the evidence
        # half (activation data) stays, the closing defers. Savings-aware where the
        # sibling hedges (a Review/0 prior does not suppress the generic option list) --
        # this is a tag-presence defer keyed to "did another scenario already price A
        # target for this user", not a SKU-precise claim on one specific SKU, so
        # Test-SkuClaimedByPrior is not the fitting idiom here.
        # LEGACY_SERVICE (2026-10-02): 130 names and prices a concrete target too -- the single
        # Exchange Online plan that replaces the whole stack -- and the E3 -> E1 / E1 -> Business
        # Basic / Business Premium -> Business Standard cards now stand down beside a booked one
        # (Helpers' Test-LegacyServiceReplacementBooked). Without it here, this closing reverted to
        # the generic "E1 or Business Basic" list on 126 legacy-protocol seats of the sweep, beside
        # a card proposing an Exchange-only plan.
        $naPriorTargetTags = @('BIZ_DOWNGRADE','E3_TO_E1','FRONTLINE_DOWNGRADE','E1_TO_BASIC','E3_TO_BP','EXO_ONLY_DOWNGRADE','STANDALONE_APPS','LEGACY_SERVICE')
        $naPriorTarget = $false
        foreach ($naPt in $naPriorTargetTags) {
            if ($priorResults.ContainsKey($naPt) -and @($priorResults[$naPt] | Where-Object { $_.Savings -gt 0 }).Count -gt 0) { $naPriorTarget = $true; break }
        }
        # AUDIT FINDING 27: an E3 to E1 card held back over the stored OneDrive data books nothing and is still the assessment of this account's target. The
        # generic closing below would name Office 365 E1 and Business Basic beside it, with no word of the data. Keyed on the card's marker, never on every
        # zeroed E3_TO_E1 card: a card that books nothing for another reason keeps the generic list.
        if (-not $naPriorTarget -and $priorResults.ContainsKey('E3_TO_E1') -and
            @($priorResults['E3_TO_E1'] | Where-Object { $_.Metadata -and $_.Metadata.ContainsKey('OneDriveFitBlockedSku') }).Count -gt 0) { $naPriorTarget = $true }
        # (STANDALONE_APPS recs are Savings=0 informational today -- it will never trip
        # this gate; kept in the list so a future savings-bearing branch is covered
        # automatically. It also runs at Priority 279, AFTER this scenario's Priority
        # 271, so it can never be present in priorResults at evaluation time either way
        # -- doubly inert today, harmless, kept for the same forward-looking reason.)

        # Price-guard (repo convention): resolve both closing targets' names/prices once
        # through the single source of truth (Resolve-SkuFriendlyName / Get-SkuMonthlyPrice
        # against M365SkuData.json / M365SkuPricing.csv -- never hand-written), omitting
        # the parenthetical price when a target is unpriced rather than rendering a false
        # EUR 0.00. STANDARDPACK resolves to "Office 365 E1" (there is no "Microsoft 365
        # E1" product); O365_BUSINESS_ESSENTIALS resolves to "Microsoft 365 Business Basic".
        $naE1Price = Get-SkuMonthlyPrice 'STANDARDPACK'
        $naE1Name  = Resolve-SkuFriendlyName 'STANDARDPACK'
        $naE1Label = if ($naE1Price -gt 0) { "$naE1Name ($([char]0x20AC)$($naE1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { $naE1Name }
        $naBasicPrice = Get-SkuMonthlyPrice 'O365_BUSINESS_ESSENTIALS'
        $naBasicName  = Resolve-SkuFriendlyName 'O365_BUSINESS_ESSENTIALS'
        $naBasicLabel = if ($naBasicPrice -gt 0) { "$naBasicName ($([char]0x20AC)$($naBasicPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo)" } else { $naBasicName }

        # PR S6 (assessment-text plan, Task 7). The trade-off list was joined on '; ', which
        # cleanBody turns into ', ' -- so the whole list rendered as ONE bullet, 58 words at
        # the five-trade-off maximum (oversize mailbox + active archive + Cloud PC + CA + MDO
        # together). Each trade-off is a DISTINCT blocker a consultant has to act on, so the
        # list is not capped or elided: every item becomes its own short bullet instead. This
        # is the same trade the plan accepted for 155 in PR S2 -- more bullets, each far
        # shorter -- and it is why this card's seeded sentence ceiling is above the generic
        # five (Task 8 records it). Items 4 and 5 already start with a digit, which the
        # renderers' splitter accepts as a sentence start just like a capital.
        $tradeoffSentences = @()
        for ($i = 0; $i -lt $tradeoffs.Count; $i++) {
            $item = [string]$tradeoffs[$i]
            if ($i -eq 0) {
                $tradeoffSentences += "Trade-offs vs. that class of target: $item."
            } else {
                # Sentence-case the fragment so the renderers' case-SENSITIVE splitter
                # actually breaks here; a lowercase initial silently glues onto the
                # previous bullet (the PR #107 class).
                $tradeoffSentences += ($item.Substring(0, 1).ToUpperInvariant() + $item.Substring(1) + '.')
            }
        }
        $tradeoffNote = if ($tradeoffSentences.Count -gt 0) { ' ' + ($tradeoffSentences -join ' ') } else { '' }

        # Audit finding 37: neither named target carries the Exchange data loss prevention right, so this card's own
        # right-size can take the only one away -- asked whether or not another card on the account is held.
        $naDlpGate = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus $naMatchedAppsSkus -Before 'right-sizing'

        # Audit finding 32: both named targets include Teams and neither includes Phone System, so the same question is asked about the
        # telephone service. The activation facts stay; the targets, their trade-offs and the co-held advice do not.
        $naPhoneGate = Get-LoaTeamsPhoneGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus $naMatchedAppsSkus -TargetSkus @('STANDARDPACK', 'O365_BUSINESS_ESSENTIALS')

        # Audit finding 31: neither named target has desktop apps. The question is the same for both, so one of them answers.
        $naCopilotGate = Get-LoaCopilotPlanGateForUser -Ctx $ctx -Tenant $tenant -TargetSku 'STANDARDPACK'

        # ONE CLAIM PER LICENSE (2026-12-19): 085's booked consolidation moves a license UP to E5, so it is no right-size target and
        # the prior-target sentence below ("the no-activation evidence supports that assessment") would be false beside it. Where
        # one booked SUITE_INVERSION card names a license this card matched and none of the three gates (telephone, Exchange DLP,
        # Copilot use) answers first, the closing is its own branch: no smaller plan, no co-held removal note, and the card stays
        # out of remediation packages (a blocked gate marks it too). It comes before the prior-target branch, so another card's
        # booked target does not bring the removal note back. (On Office 365 E3, 190's E3 to E1 arm and 255 stand down beside the
        # same claim.)
        $naConsolidationSkus = if ($priorResults.ContainsKey('SUITE_INVERSION')) {
            @($priorResults['SUITE_INVERSION'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        $naConsolidationClaimed = @($naMatchedAppsSkus | Where-Object { $naConsolidationSkus -contains $_ }).Count -gt 0

        # A separate assessment or a hold owns the decision on these paths.
        # The generic E1/Basic comparison only depends on CA if it loses P1.
        $naOffersPlan = -not ($naPhoneGate.Blocked -or $naDlpGate.Blocked -or $naCopilotGate.Blocked -or $naConsolidationClaimed -or $naPriorTarget)
        $naConsolidationShown = $false
        $closingText = if ($naPhoneGate.Blocked) {
            " No right-size to $naE1Name or $naBasicName is named while the telephone service is open.$($naPhoneGate.Note)$($naDlpGate.Note)"
        } elseif ($naDlpGate.Blocked) {
            " No right-size to $naE1Name or $naBasicName is named: neither carries the Exchange data loss prevention right.$($naDlpGate.Note)"
        } elseif ($naCopilotGate.Blocked) {
            " $(Get-LoaCopilotEvidenceSentence -Ctx $ctx -Tenant $tenant) No right-size to $naE1Name or $naBasicName is named until that use is reviewed: neither has desktop apps."
        } elseif ($naConsolidationClaimed) {
            $naConsolidationShown = $true
            " A consolidation of this suite and its add-ons into one E5 license is assessed separately on this user's card, so no smaller plan is named here. The no-activation evidence above is a separate observation -- consider it when reviewing that consolidation.$verifyClause"
        } elseif ($naPriorTarget) {
            " A specific right-size target for this user is assessed separately on this user's card -- the no-activation evidence above supports that assessment; review the two together rather than choosing a target from this finding alone.$verifyClause$naCoHeldNote"
        } elseif ($tradeoffs.Count -gt 0) {
            " Right-size candidates: $naE1Label or $naBasicLabel -- web apps only; the two differ in price and family, so compare both against current cost.$tradeoffNote$naUncheckedNote$verifyClause$naCoHeldNote"
        } else {
            " Right-size candidates, if desktop apps are not needed: $naE1Label or $naBasicLabel -- the two differ in price and family, so compare both against current cost.$naUncheckedNote$verifyClause$naCoHeldNote"
        }
        # A proven zero keeps the candidates, with the same request to check the numbers first as on the cards that book. Also where
        # another card names the target: not every one of those reads the telephone evidence (080 does not). The note follows
        # whichever closing was taken unless the telephone or the Exchange DLP gate blocked, so the Copilot and the consolidation
        # closings carry it too.
        $naPhoneQuiet = $naPhoneGate.State -eq 'Quiet' -and -not $naDlpGate.Blocked
        if ($naPhoneQuiet) { $closingText += $naPhoneGate.Note }

        $rec = [Recommendation]::new()
        $rec.Tag        = 'NEVER_ACTIVATED'
        $naGeneral = (Get-LoaCaEvidenceView $ctx).General
        if ($naOffersPlan -and $naGeneral.State -eq 'Unknown' -and $naGeneral.Note -and
            -not $naUnchecked.Contains('Conditional Access policies')) {
            $naKept = @($ctx.SkuList | Where-Object {
                $_ -notin $naMatchedAppsSkus -and
                -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE','DUPLICATE_REVIEW') -Sku $_)
            })
            $naCheck = @{Token='AAD_PREMIUM'; SkuData=$tenant.SkuData; RemovedSku=''
                LicenseOffTokens=(Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant)
                DisabledPlans=$(if ($tenant.UserDisabledPlansMap) { $tenant.UserDisabledPlansMap[$ctx.UPN] })}
            if ((Test-ComplianceTokenSurvives -SkuList $naMatchedAppsSkus @naCheck) -and
                -not (Test-ComplianceTokenSurvives -SkuList $naKept @naCheck)) {
                $rec.Metadata.CaScopeNote = $naGeneral.Note
            }
        }
        $rec.Category   = 'Never Activated'
        $rec.Text       = "No desktop Office activations on any tracked platform.$naSharedNote$webMobileStatement$licenseAge$naAgeUnknownNote$closingText"
        $rec.Savings    = 0
        # Audit finding 37: this tag's remediation step right-sizes to one of those two plans.
        if ($naDlpGate.Blocked -or $naPhoneGate.Blocked -or $naCopilotGate.Blocked -or $naConsolidationClaimed) { $rec.Metadata['RemediationIneligible'] = $true }
        if ($tenant -and $tenant['IncludeAssessmentText']) { $rec.Metadata.Presentation = @{ ConsolidationShown=$naConsolidationShown; DlpBlocked=$naDlpGate.Blocked; PhoneBlocked=$naPhoneGate.Blocked; CopilotBlocked=$naCopilotGate.Blocked; Unchecked=@($naUnchecked) + @(if ($naSharedNote) { 'shared computer activation' }) } }
        # BF-032: an unmeasured assignment age is an evidence gap, which is what Confidence
        # measures in this repo -- the finding may simply be premature.
        $rec.Confidence = if ($naAgeUnknown) { 'Review' } else { 'Medium' }
        $rec.Tier       = 2
        # cubic r4 P2 (conf 10): a co-held Basic seat is an overlap a human must resolve --
        # set AFTER the base Confidence assignment so it overrides only on this path.
        #
        # A3 fix round (PR-B): $naBridgeSku joins it. Keyed on $naHeldBasic alone the demotion
        # ran the wrong way round -- a co-held Basic with NO 070 claim demoted, while a co-held
        # E1 that 070 ACTIVELY flags as redundant stayed Medium, so the weaker signal demoted
        # and the stronger did not for structurally the same overlap. The Basic behaviour is
        # unchanged by construction (a co-held Basic always satisfies the second disjunct).
        # rec.Savings is 0 on every path in this file, so nothing moves financially.
        if ($naBridgeSku -or $naHeldBasic -or $naDlpGate.Blocked -or $naPhoneGate.Blocked -or $naCopilotGate.Blocked -or $naPhoneQuiet) { $rec.Confidence = 'Review' }
        return $rec
    }
}
