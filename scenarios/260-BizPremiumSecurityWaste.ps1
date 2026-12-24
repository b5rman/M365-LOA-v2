# 260-BizPremiumSecurityWaste.ps1 - Business Premium with no security feature usage
# Matrix: Business Premium = Standard + Intune Business + Defender for Business + Entra P1 + AIP
@{
    Tag = 'BIZ_PREMIUM_WASTE'; Category = 'Business Premium Review'; Tier = 2; Confidence = 'Medium'; Priority = 260
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }
        if ($ctx.IsSharedMailbox -or $ctx.IsRoomOrEquipment) { return $null }

        # Only Business Premium (bare partnumber + EEA/no-Teams variants)
        $bizPremSkus = $tenant.SkuData.BusinessPremiumSkus
        $userBizPrem = $ctx.SkuList | Where-Object { $_ -in $bizPremSkus } | Select-Object -First 1
        if (-not $userBizPrem) { return $null }

        # Check for security feature usage
        # 1. Intune managed devices. When device data was NOT loaded (collection failed or
        # skipped), the "no Intune usage" premise is unverifiable -- suppress rather than
        # fire a security-waste claim on missing data (same gating posture as 225).
        $managedDevicesLoaded = if ($tenant.ContainsKey('ManagedDevicesLoaded')) { $tenant.ManagedDevicesLoaded } else { $false }
        if (-not $managedDevicesLoaded) { return $null }
        if ($ctx.ManagedDeviceCount -gt 0) { return $null }
        # 2. Targeted by scoped CA policy (beyond tenant-wide)
        if ($ctx.MatchedScopedCaPolicy) { return $null }
        # 3. Standalone Defender / Entra add-ons stacked on top of Business Premium are
        # a deliberate security investment, not waste. A "downgrade to Business Standard"
        # rec contradicts that intent and pairs poorly with 140-SecurityGap's upgrade
        # advice. Suppress when any standalone Defender or Entra P2 add-on is present.
        $standaloneSecurityAddOns = @(
            'MDATP_XPLAT', 'WIN_DEF_ATP', 'MDE_LITE',                # Endpoint
            'ATP_ENTERPRISE', 'THREAT_INTELLIGENCE',                  # Office 365
            'ATA',                                                    # Identity
            'ADALLOM_STANDALONE', 'ADALLOM_O365',                     # Cloud Apps
            'AAD_PREMIUM_P2',                                         # Entra ID P2
            'DEFENDER_SUITE_FLW', 'IDENTITY_THREAT_PROTECTION'        # Bundles that imply intent
        )
        if (@($ctx.SkuList | Where-Object { $_ -in $standaloneSecurityAddOns }).Count -gt 0) { return $null }

        # 070-DuplicateDetection (Priority 70, runs first) puts a licence forward for removal when another held licence already covers it -- Business Premium beside the Business Premium
        # donation licence -- and stamps it. A Standard downgrade of a licence on its way out is void advice, whether or not the account uses Teams (without Teams use 090's no-Teams card
        # used to hold this one back, until 090 stood down on the same stamp). SKU-PRECISE, and a claim whatever it books: 070 stamps only a licence it advises removing.
        # THE DOWNGRADE ONLY, read at the base card's gate below: the add-on findings are about other licences and still report; the Purview Suite one reads the stamp for its own licence.
        $baseRemoved260 = Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku $userBizPrem

        # Suppress if already flagged. EXO_ONLY_DOWNGRADE (256, Priority 256, runs before this
        # scenario's Priority 260) added 2026-07-05: an email-only Business Premium user was
        # claimed by 256 (SPB -> Exchange Plan 1) and then again by this scenario (SPB ->
        # Business Standard) -- two contradictory downgrade targets double-booking the same
        # SPB euros.
        # 080-FrontlinePipeline (Priority 80, runs first) also treats Business Premium
        # (SPB) as a premium-suite trigger via Get-PremiumSuiteSet -IncludeBusinessFamily --
        # the same web/mobile-only Business Premium seat this scenario targets can
        # independently receive 080's F3/F1 (or rescue) downgrade, a different mutually
        # exclusive swap. Its sibling 145-BusinessDowngrade already defers to this trio
        # blanket-style for the identical reason; this scenario never gained the
        # equivalent guard. FRONTLINE_BLOCKED excluded on purpose (always Savings=0 -- a
        # blocked F3 candidate can still take this Standard downgrade). SAVINGS-AWARE.
        # SKU-PRECISE (code-review follow-up, cubic PR #142): a user could hold a SECOND,
        # different premium suite that 080 claimed instead of $userBizPrem -- match
        # against 080's own Metadata.FlaggedSkus, not the tag alone.
        $frontlineClaimedSkus260 = @()
        foreach ($frontKey260 in @('FRONTLINE', 'FRONTLINE_RESCUE')) {
            if ($priorResults.ContainsKey($frontKey260)) {
                $frontlineClaimedSkus260 += @($priorResults[$frontKey260] | Where-Object { $_.Savings -gt 0 } |
                    ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
            }
        }
        $frontlineClaimed = $frontlineClaimedSkus260 -contains $userBizPrem
        # Code-review follow-up: 090-TeamsUnbundling's own trigger list also includes bare
        # SPB (-> Microsoft_365_Business_Premium_(no_Teams)) -- the exact SKU this scenario
        # targets via BusinessPremiumSkus. A zero-Teams, zero-managed-device,
        # no-scoped-CA Business Premium seat satisfies both scenarios' gates at once.
        # SAVINGS-AWARE + SKU-PRECISE, same idiom as $frontlineClaimed above.
        $teamsUnbundlingClaimed260 = $priorResults.ContainsKey('TEAMS_UNBUNDLING') -and
            ((@($priorResults['TEAMS_UNBUNDLING'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })) -contains $userBizPrem)
        # BF-059: the EXO_ONLY_DOWNGRADE term below was a bare ContainsKey while its two
        # neighbours in the same expression were already savings-aware. Since PR #158, 256
        # emits Savings=0 EXO_ONLY_DOWNGRADE cards on several paths (the Cloud PC
        # prerequisite block, the uncertain-activations / unpriceable-MDO arm, and the
        # unverified-EXO zeroing) -- and per the PR #142 rule a hedged card is not a claim,
        # so it double-claims nothing and must leave this scenario's still-valid Business
        # Standard downgrade live.
        # The cubic review of PR #159 then found the savings-only form still wrong in the
        # other direction: 256 prices only the FIRST qualifying suite in SkuList, so on a
        # Business Premium + second-suite co-hold it can book real euros against the OTHER
        # suite while this scenario's separate SPB finding was suppressed anyway. 256 now
        # stamps Metadata.FlaggedSkus (producer half of the class-(b) contract), so this
        # term is SAVINGS-AWARE + SKU-PRECISE, same idiom as $frontlineClaimed /
        # $teamsUnbundlingClaimed260 above.
        $exoOnlyClaimed260 = $priorResults.ContainsKey('EXO_ONLY_DOWNGRADE') -and
            ((@($priorResults['EXO_ONLY_DOWNGRADE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })) -contains $userBizPrem)
        # SHARED_MBX_CANDIDATE (review round on PR #249, run 20260903_135829): 040-Dormant and
        # 030-NeverSignedIn emit this tag INSTEAD OF the DORMANT / NEVER_SIGNED_IN parents
        # named below, so a receive-only Business Premium mailbox whose conversion was booked
        # (Tier 2, MDO-netted 208.44) ALSO received this scenario's downgrade (55.56) -- 264.00
        # summed against a 229.20 stack, with incompatible advice (remove vs keep-and-downgrade).
        # STAMP-aware via -IncludeHedged, the 090 idiom: a candidate is a claim unless it carries
        # Metadata.ConversionBlocked (the archive-/oversize-BLOCKED arm keeps the licence, so
        # this downgrade is then a live alternative; a PSTN-HEDGED candidate books 0 but still
        # advises the conversion and must keep suppressing).
        #
        # 2026-09-03 same-seat sweep: the inline predicate moved to Helpers as
        # Test-SharedMbxConversionClaimed (eight more scenarios carried the same exposure,
        # and a private copy of a single-claimant check is the BF-008 drift). Same block,
        # same property guard, same stamp check -- behaviour unchanged.
        $sharedMbxConversionClaimed260 = Test-SharedMbxConversionClaimed $priorResults -IncludeHedged
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH') -or
            $priorResults.ContainsKey('BIZ_DOWNGRADE') -or
            $exoOnlyClaimed260 -or $sharedMbxConversionClaimed260 -or
            $frontlineClaimed -or $teamsUnbundlingClaimed260) { return $null }

        # GUEST_REVIEW (2026-09-03 same-seat sweep, 4 measured seats): 125-GuestReview books
        # the guest's residual whole stack and runs at Priority 125, BEFORE this scenario, so
        # its Get-PriorClaimedSkus netting cannot see this card's claim and it emits no tag the
        # chain above sees. The pair only became visible in this sweep, because 050-NoActivity
        # used to fire NO_ACTIVITY on an inactive licensed guest and suppress this file
        # through that chain; 125 owns those seats now.
        #
        # SAVINGS-AWARE, matching every other claim term in this file: 125's free-SKU and
        # unpriced-dependency arms book 0, and there the Business Standard downgrade stands.
        if ($priorResults.ContainsKey('GUEST_REVIEW') -and
            (@($priorResults['GUEST_REVIEW'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up; 288 measured seats on
        # master 8d15ced): 130 books this whole stack against one Exchange plan, Business Premium
        # and any co-held Defender or Purview Suite included, so the downgrade AND the add-on
        # findings below would book euros that replacement already counts. A whole-scenario
        # return, unlike the base-card-only gates further down. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { return $null }
        # Audit finding 37: a replacement 130 held back over the Exchange DLP right leaves this stack in place for that
        # reason, and Business Premium -> Business Standard would remove the same right. The card stands down as it does
        # beside a booked replacement.
        if ($priorResults.ContainsKey('LEGACY_SERVICE') -and
            @($priorResults['LEGACY_SERVICE'] | Where-Object { $_.Metadata -and $_.Metadata.ContainsKey('ExchangeDlpBlockedSkus') }).Count -gt 0) { return $null }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, Business Premium and its add-ons included, so the
        # downgrade and the add-on findings below would book euros the conversion already counts. A
        # whole-scenario return, like the term above. Savings-aware.
        if (Test-ForwardingReclaimBooked $priorResults) { return $null }

        # HOLD AND ARCHIVE (2026-10-02, the opposite-Exchange-routes follow-up). Business
        # Premium includes Exchange Online Archiving and Business Standard does not: Microsoft's
        # Exchange Online Archiving service description lists Business Standard among the plans
        # that need it as an add-on for litigation hold and auto-expanding archiving, a cloud
        # archive for an on-premises mailbox needs that licence too, and the Exchange Online
        # limits table caps Business Standard's archive at 50 GB (Business Premium: 1.5 TB). The
        # primary mailbox is 100 GB on both, so its size decides nothing here. This downgrade had
        # no such check while its siblings exclude these mailboxes silently: 255 (E3 -> E1,
        # 255:51-66) and 190 (E3 -> Business Premium, 190:619). Same silent exclusion, applied to
        # the BASE card only: the Defender Suite and Purview Suite findings below are about
        # co-held add-ons and still report (the netted-to-zero suppression's SCOPE rule, below).
        #
        # The archive bar is 130's (130:206): a bounded archive fits only when its retained
        # measurement is strictly below 51200 MB; exactly 50 GB or more does not. Unlike 130 the
        # two archive terms do not consult the no-cloud-mailbox determination: an archive signal
        # on an account that determination calls mailbox-less is contradictory data, and the
        # archive fact then wins -- the direction that never lets a saving through.
        $archiveReading260 = Get-ArchiveSizeReading -Ctx $ctx
        $archiveTooBig260 = ($archiveReading260.Measured -and $archiveReading260.Mb -ge 51200)
        $needsArchiving260 = ($ctx.IsLitigationHold -or $ctx.AutoExpandingArchive -or $ctx.HasCrossPremisesArchive -or $archiveTooBig260)
        # Unmeasured is not clear (RC2). Hold, auto-expanding archive and archive status are
        # Exchange-sourced and read "clear" when this user's mailbox data was never collected, and
        # an archive whose size was not read leaves the 50 GB fit open. Either way the card stays
        # but books nothing, with the figure as conditional prose -- 190's E3 -> Business Premium
        # shape (190:665-701), and 130's for an archive of unmeasured size (130:395-401). An
        # account with no Exchange Online mailbox has the hold question ANSWERED (Microsoft 365
        # cannot hold a mailbox it does not host), so it keeps the booked card, as in 190 and 255.
        $holdUnverified260 = -not ((Test-ExoDataVerified -Tenant $tenant -Ctx $ctx) -or (Test-HoldQuestionAnswered -Ctx $ctx))
        # Two-field archive presence, the 255/130 idiom: the mailbox-usage report and the Exchange
        # archive status populate independently.
        $archiveSizeOpen260 = (($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active') -and $archiveReading260.Unmeasured)

        $premPrice = Get-SkuMonthlyPrice $userBizPrem

        # BF-069: the Business Standard target was a hardcoded WITH-Teams literal while the
        # SOURCE price already came from the held spelling, so a no-Teams Business Premium
        # holder was quoted 16.28 - 12.74 = EUR 42.48/yr against a product that re-bundles
        # Teams, when the correct no-Teams Standard (10.83) gives EUR 65.40/yr -- an
        # UNDERSTATEMENT of EUR 22.92 per user per year on top of naming the wrong edition.
        # 145-BusinessDowngrade's RC4 fix is the precedent; this uses the shared name-based
        # predicate for consistency with BF-108/BF-091's consumers in the same batch.
        #
        # Family-matched rather than one literal: the EEA-named source keeps the EEA-named
        # target and the M365-named source keeps the M365-named target, so the card never
        # pairs "Business Premium EEA (no Teams)" with a differently-branded Standard. All
        # three no-Teams Standard spellings price identically (10.83), so the choice moves no
        # money -- only the printed name. Any future no-Teams SPB spelling falls to the
        # M365-named default rather than silently reverting to the with-Teams product.
        $stdNoTeamsMap260 = @{
            'Office_365_w/o_Teams_Bundle_Business_Premium' = 'Office_365_w/o_Teams_Bundle_Business_Standard'
            'Microsoft_365_Business_Premium_(no_Teams)'    = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'
        }
        if (Test-SkuIsNoTeams -Sku $userBizPrem -SkuData $tenant.SkuData) {
            $stdSku260 = if ($stdNoTeamsMap260.ContainsKey($userBizPrem)) { $stdNoTeamsMap260[$userBizPrem] } else { 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS' }
        } else {
            $stdSku260 = 'O365_BUSINESS_PREMIUM'   # the historic String ID for Business STANDARD
        }
        $stdPrice = Get-SkuMonthlyPrice $stdSku260
        if ($stdPrice -eq 0 -and $stdSku260 -eq 'O365_BUSINESS_PREMIUM') {
            $stdSku260 = 'M365_BUSINESS_STANDARD'
            $stdPrice = Get-SkuMonthlyPrice $stdSku260
        }
        # Price guard (R9) -- MANDATORY here, not optional. This scenario had none: the
        # pre-existing fallback above only fires for the one with-Teams literal, and the
        # $annualSave -le 0 test below only catches the NEGATIVE direction. An unpriced target
        # makes $delta equal $premPrice, so the card would book the ENTIRE Business Premium
        # cost as a saving. Every variant target is priced today, so this is defensive.
        $stdName260 = Resolve-SkuFriendlyName $stdSku260
        # Audit finding 37: Business Standard carries no Exchange DLP right, so the downgrade removes the one Business
        # Premium supplies unless a license that stays keeps it. Held, the base card quotes no figure.
        $dlpGate260 = Get-LoaExchangeDlpMoveGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus @($userBizPrem) -TargetSkus @($stdSku260)
        $dlpBlocked260 = [bool]$dlpGate260.Blocked
        # Never on a mailbox that needs Business Premium's archiving: this card suggests the very
        # downgrade the hold and archive check above rules out. Such a seat falls through to the
        # base card's gate below, which drops the downgrade and keeps the add-on findings.
        if ($stdPrice -le 0 -and -not $needsArchiving260) {
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $userBizPrem) ($([char]0x20AC)$($premPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) which includes Intune, Defender for Business, Entra ID P1, and Defender for Office 365 (MDO P1). No managed devices were found. A downgrade to $stdName260 may be worth considering, but that edition is not in the current price catalogue, so the saving could not be quantified. Review once current pricing is confirmed."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            $rec.Metadata.SharedActivationMove = @{ Source = $userBizPrem; Target = $stdSku260 }   # finding 36
            if ($dlpBlocked260) {
                $rec.Text = "Holds $(Resolve-SkuFriendlyName $userBizPrem) and no managed devices were found. A downgrade to $stdName260 is not proposed while the Exchange data loss prevention right is open.$($dlpGate260.Note)"
                $rec.Metadata['RemediationIneligible'] = $true
                $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userBizPrem)
            }
            return $rec
        }
        $delta = $premPrice - $stdPrice
        $annualSave = [math]::Round($delta * 12, 2)

        if ($annualSave -le 0) { return $null }

        # Downgrading Business Premium to Business Standard strips coverage SPB bundles that
        # Business Standard does not: Microsoft Entra ID P1 (which any Conditional Access policy
        # this user is in scope of relies on) and Defender for Office 365 P1 (MDO). Where the
        # user demonstrably depends on either, net the replacement add-on out of the delta so
        # the savings figure reflects the true reclaim (priced via the shared
        # Get-ComplianceNettingAddon helper). This only ADDS cost on a POSITIVE signal
        # (ctx.CaPolicies non-empty / ctx.MdoCoverageNonBuiltIn) -- it never asserts absence,
        # so it composes with the data-availability gating above (RC2's territory).
        #
        # BF-162 (= FU-02): "does the user demonstrably depend on it" was the ONLY question
        # either leg asked -- $addCa was a bare CaPolicies read and $addMdo a bare
        # MdoCoverageNonBuiltIn read, with no entitlement and no survivor reasoning at all.
        # Netting answers a different question: what does this seat LOSE by moving to Business
        # Standard? That takes THREE variables, and both legs plus the precaution below now read
        # the same three so they cannot disagree with each other:
        #   $addX = $inXScope -and $srcBundlesX260 -and -not $survivesX260
        #   (dependency)        (A) source grants it   (B) nothing else supplies it afterwards
        # Conjunct (A) reads the disabled-aware EffectiveSkuSet (the Conditional Access leg its copy without Teams Rooms licences, $personalSet260 below) with a canonical-row fallback
        # ONLY when the held spelling is rowless -- the PR #181 union shape: on a rowless
        # spelling EffectiveSkuSet holds just the partnumber, so a bare intersection would read
        # "grants nothing" and skip a netting that is genuinely owed (overstate); the fallback
        # keeps it (understate-safe). 080-rescue expresses the same rule the other way round
        # (row AND EffectiveSkuSet, with the EffectiveSkuSet conjunct exempted on a rowless
        # spelling) -- the two shapes are equivalent on every catalogue state; see the block
        # below. Conjunct (B) is Helpers' Test-ComplianceTokenSurvives.
        #
        # Both legs were wrong in the UNDERSTATING direction, and the CA leg was the larger
        # half: Entra ID P1 (6.41/mo) exceeds the whole SPB->Standard delta (6.36/mo), so a
        # netting that was not actually owed clamped the entire EUR 76.32/yr card to zero for
        # every Business Premium holder on a tenant with any tenant-wide CA policy.
        $inCaScope  = [bool]($ctx.CaPolicies -and $ctx.CaPolicies -ne '')
        $inMdoScope = [bool]$ctx.MdoCoverageNonBuiltIn
        # BF-140: ctx.MdoCoverageNonBuiltIn is EXO-POLICY-sourced, so when the MDO policy
        # collection fails (or the run was -SkipEXO) it reads FALSE for EVERY user in the
        # tenant -- and this scenario had no MdoCoverageChecked read of any kind, so an
        # unmeasured run silently skipped the MDO leg and booked the GROSS delta. Business
        # Premium bundles ATP_ENTERPRISE unconditionally while Business Standard does not, so
        # the replacement cost is genuinely owed on every affected seat.
        #
        # Owner decision (Bruno, 2026-08-17; 256:501-543 is the reference, 080:577-637 the
        # freshest implementation): net it as a PRECAUTION and STATE THE BASIS -- never route
        # the card to Savings 0 on this signal alone. Default $true on an absent key (020:195's
        # back-compat idiom) keeps every existing run and fixture byte-identical.
        $mdoChecked260 = if ($tenant -and $tenant.ContainsKey('MdoCoverageChecked')) { [bool]$tenant.MdoCoverageChecked } else { $true }
        # The precaution needs the entitlement gate the measured leg gets for free: netting the
        # MDO P1 replacement answers "what does this user LOSE by moving to Business Standard",
        # so it is owed only by a source suite that actually GRANTS ATP_ENTERPRISE to THIS user.
        #
        # cubic PR #181 P2: the held leg therefore reads the DISABLED-AWARE ctx.EffectiveSkuSet (the Conditional Access leg its copy without Teams Rooms licences),
        # never the raw suiteIncludes row -- an admin-disabled ATP_ENTERPRISE service plan
        # grants this user nothing, they lose nothing by the downgrade, and netting its
        # replacement would UNDERSTATE the saving by the MDO P1 price (050's BF-120 rule: a
        # disabled service plan is never re-admitted). The RAW canonical-family row is consulted
        # ONLY when the held spelling has no suiteIncludes row of its own -- the
        # future-rowless-spelling fallback (BF-120's other half), where EffectiveSkuSet holds
        # just the partnumber and no per-user disabled-plan information exists to respect.
        # Held-before-canonical is load-bearing per PR #153 rule (d): spellings sharing a
        # canonical base do NOT share its capabilities.
        #
        # An UNKNOWN bundle (neither spelling has a row) yields "does not bundle" and nets
        # NOTHING -- 050's BF-102 convention verbatim, and the safe direction because netting
        # SHRINKS the figure: a suite whose components cannot be established has no established
        # MDO to replace. Every Business Premium spelling in the catalogue has its own row
        # carrying ATP_ENTERPRISE today, so the canonical fallback is defensive (pinned
        # synthetically, exactly as 080's twin is).
        #
        # BF-162: the MDO read below is unchanged in shape; its CA twin is NEW. The CA leg had
        # no entitlement read whatsoever, even though the two legs strip the same suite and
        # face the identical question -- 080's rescue branch gates its CA leg on the source
        # row (080:323) and 255 on $srcBundlesEntraP1 (255:404); this scenario gated on nothing.
        $suiteMap260 = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.SuiteIncludes) { $tenant.SkuData.SuiteIncludes } else { $null }
        $heldRow260  = [bool]($suiteMap260 -and $suiteMap260.ContainsKey($userBizPrem))
        $family260   = if ($suiteMap260) { Resolve-SkuCanonicalBase -Sku $userBizPrem -SkuData $tenant.SkuData } else { $userBizPrem }
        # THE CONDITIONAL ACCESS LEG'S HELD READ IS THE PERSON'S (2026-11-22, the follow-up to PR #419; owner ruling 2026-11-21). A Teams Rooms licence is a DEVICE licence, and Teams Rooms Pro and
        # Premium name Entra ID P1 in their rows, so with Business Premium's own Entra ID P1 plan switched off the account's own set still holds AAD_PREMIUM, from the Rooms licence. Read from that set,
        # this term called the Rooms licence the source, conjunct (B) found no survivor (Test-ComplianceTokenSurvives skips a Rooms licence for a person) and a replacement was netted for a P1 this
        # downgrade does not take away: on the shipped price list that replacement exceeds the saving, so the card was withdrawn where the person without the Rooms licence keeps it. Helpers'
        # Get-LoaPersonalEffectiveSkuSet is the account's own set for a room device and for an account holding no Rooms licence, so only an account holding one reads differently. The Defender
        # leg below keeps the account's own set: no Teams Rooms row names ATP_ENTERPRISE (tests/RoomsWholeAccountReads.Tests.ps1 reads every Teams Rooms row in the catalogue).
        $personalSet260 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant
        $srcBundlesMdo260 = [bool](
            ($ctx.EffectiveSkuSet -and $ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE')) -or
            ((-not $heldRow260) -and $suiteMap260 -and $family260 -and $family260 -ne $userBizPrem -and
             $suiteMap260.ContainsKey($family260) -and
             (@($suiteMap260[$family260]) -contains 'ATP_ENTERPRISE'))
        )
        $srcBundlesCa260 = [bool](
            $personalSet260.Contains('AAD_PREMIUM') -or
            ((-not $heldRow260) -and $suiteMap260 -and $family260 -and $family260 -ne $userBizPrem -and
             $suiteMap260.ContainsKey($family260) -and
             (@($suiteMap260[$family260]) -contains 'AAD_PREMIUM'))
        )
        # Conjunct (B). A replacement add-on is owed only where the downgrade actually takes the
        # capability away -- a Business Premium seat that also holds EMS keeps Entra ID P1, and
        # one that also holds Office 365 E3 keeps MDO P1 (that spelling carries ATP_ENTERPRISE
        # and no AAD_PREMIUM, which is why the question is asked PER TOKEN rather than once for
        # "compliance"). The helper fails CLOSED to "no survivor" -- keep netting, understate --
        # so an unknown co-held SKU can never invent a saving. Disabled plans come from the
        # per-user UserDisabledPlansMap, the same flat set 070/225 read.
        $disabledPlans260 = if ($tenant -and $tenant.ContainsKey('UserDisabledPlansMap') -and $tenant.UserDisabledPlansMap -and
                                $tenant.UserDisabledPlansMap.ContainsKey($ctx.UPN)) { $tenant.UserDisabledPlansMap[$ctx.UPN] } else { $null }
        # A licence a prior card already books for REMOVAL cannot be a survivor (round-4 PR 3
        # verify-agent HIGH): 070-DuplicateDetection runs first and books a standalone
        # AAD_PREMIUM's full cost as redundant-with-suite -- counting that same licence as the
        # survivor would release this netting on top of 070's claim, and following both cards
        # leaves the seat with NO Entra ID P1 while the CA policy still applies. ASSIGN then
        # filter -- piping Get-PriorClaimedSkus nests the leading-comma array (PR #165 contract).
        # PRECISION NOTE: the claimed set is savings-aware but STAMP-wide -- a downgrade
        # producer's stamp (whose target may retain the token) also lands here. That can
        # only flip survives true->false, i.e. keep a netting (understate) -- money-safe,
        # never a release on unowed grounds.
        $claimedSkus260 = Get-PriorClaimedSkus -PriorResults $priorResults
        $survivorPool260 = @($ctx.SkuList | Where-Object { $_ -notin $claimedSkus260 })
        # 2026-10-03: per licence where the inventory says which licence has a plan off. Conjunct
        # (A) reads EffectiveSkuSet, built per licence, so Business Premium's own Entra ID P1 or
        # Defender plan switched off beside a live EMS or Office 365 E3 leaves the token there --
        # and the flat reading would then find no survivor and net a replacement the downgrade
        # never takes away. Read per licence, that live copy survives unless a prior card claims it.
        $licenseOff260 = Get-LoaUserLicenseOffEntry -Ctx $ctx -Tenant $tenant
        $survivesCa260  = Test-ComplianceTokenSurvives -SkuList $survivorPool260 -RemovedSku $userBizPrem -Token 'AAD_PREMIUM' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans260 -LicenseOffTokens $licenseOff260
        $survivesMdo260 = Test-ComplianceTokenSurvives -SkuList $survivorPool260 -RemovedSku $userBizPrem -Token 'ATP_ENTERPRISE' -SkuData $tenant.SkuData -DisabledPlans $disabledPlans260 -LicenseOffTokens $licenseOff260
        # Audit finding 07: a Conditional Access policy names a role whose holders are not all known, and this account is confirmed for no policy. Whether
        # it needs the Entra ID P1 this change takes away is unknown, so the base change is not proposed (the add-on findings below still are).
        $caScopeOpen260 = ((Test-LoaCaScopeUnresolved -Ctx $ctx) -and -not $inCaScope -and $srcBundlesCa260 -and -not $survivesCa260)
        $addCa  = $inCaScope  -and $srcBundlesCa260  -and -not $survivesCa260
        $addMdo = $inMdoScope -and $srcBundlesMdo260 -and -not $survivesMdo260
        $mdoPrecaution260 = ((-not $mdoChecked260) -and $srcBundlesMdo260 -and -not $survivesMdo260)
        # BOTH figures are kept, so the measured and precautionary legs can never stack: the
        # MEASURED one decides the prose that claims observed dependency, and the difference
        # between them is the amount the precaution actually moved.
        $netInfoMeasured260   = Get-ComplianceNettingAddon -AddCaLeg $addCa -AddMdoLeg $addMdo
        $netInfo              = Get-ComplianceNettingAddon -AddCaLeg $addCa -AddMdoLeg ($addMdo -or $mdoPrecaution260)
        $compAddonMeasured260 = $netInfoMeasured260.MonthlyAddon
        $compAddon            = $netInfo.MonthlyAddon
        # The clamp stays exactly as it was, but since the owner decision of 2026-08-28 a
        # delta the netting drives non-positive no longer RENDERS at all -- see the
        # suppression block below. A CA-scoped SPB seat reaches that state on the live price
        # list (EUR 6.36 delta against Entra ID P1 at EUR 6.41), and the precaution still
        # introduces no new rendering shape of its own.
        $netAnnualSave = [math]::Max([decimal]0, [math]::Round(($delta - $compAddon) * 12, 2))
        # LANE B (B2) -- the Intune leg is READ here, before the note below that points at the figure: whether the card will quote a figure at all is decided first (the zero-fork
        # rule). It is APPLIED further down, inside the card, after every gate, suppression and hedge; reading it earlier moves nothing and revives nothing.
        $mamLeg260 = Get-IntuneAppProtectionLeg -Ctx $ctx -Tenant $tenant -RemovedSku $userBizPrem -TargetSku $stdSku260 -SurvivorPool $survivorPool260 -DisabledPlans $disabledPlans260 -LicenseOffTokens $licenseOff260 -MonthlyBefore ($delta - $compAddon)
        $mamNoFigure260 = ($mamLeg260.Kind -eq 'Zero' -or $mamLeg260.Kind -eq 'NoPrice')
        # What the replacement cost was netted out of: "the savings figure below" where the card prints one (an UNKNOWN card prints its comparison figure, as master's own hedged cards do),
        # and the thing itself where the deduction has consumed the figure or Intune Plan 1 has no price, so the card prints none.
        $nettedOutOf260 = if ($mamNoFigure260) { 'what this downgrade would be worth' } else { 'the savings figure below' }
        # Gated on the MEASURED amount only -- "appears to depend on" is a claim about observed
        # policy scope, and a precautionary netting has none behind it.
        # PRICE NOTE (2026-08-28): the CA half of DepParts is unreachable on the SHIPPED price
        # list, because a netted CA leg always drives the delta non-positive and the card is
        # then suppressed -- in practice this sentence renders for the MDO leg alone. Kept
        # generic over DepParts on purpose: it is a price fact, not a logic one, and a cheaper
        # Entra ID P1 or a wider SPB->Standard gap re-opens it without a code change.
        $complianceNote = if ($compAddonMeasured260 -gt 0) {
            " This user appears to depend on $($netInfoMeasured260.DepParts -join ' and '), which $stdName260 does not include; the replacement add-on cost ($([char]0x20AC)$($compAddonMeasured260.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out of $nettedOutOf260."
        } else { "" }
        # A held card prints no figure, so nothing was netted out of one.
        if ($dlpBlocked260 -and $complianceNote) {
            $complianceNote = " This user appears to depend on $($netInfoMeasured260.DepParts -join ' and '), which $stdName260 does not include, so a replacement add-on would be needed to keep that."
        }
        # Derived from the amount ACTUALLY netted, never from the branch alone (256's rule, and
        # 050's BF-102 / 080's BF-135 narration rule verbatim): an unpriced ATP_ENTERPRISE row
        # moves no money, and narrating a precaution that changed no figure is the same class of
        # false statement the precaution exists to avoid. Capitalised -- both dashboards split
        # prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
        $mdoPrecautionAmount260 = $compAddon - $compAddonMeasured260
        $mdoPrecautionNote260 = if ($mdoPrecautionAmount260 -gt 0) {
            " Defender for Office 365 policy coverage could not be evaluated this run, so the MDO P1 replacement cost ($([char]0x20AC)$($mdoPrecautionAmount260.ToString('N2', [cultureinfo]::InvariantCulture))/mo) has been netted out as a precaution rather than on confirmed coverage."
        } else { "" }
        if ($dlpBlocked260 -and $mdoPrecautionNote260) {
            $mdoPrecautionNote260 = " Defender for Office 365 policy coverage could not be evaluated this run, so whether a replacement MDO P1 add-on is needed is open."
        }

        # BF-162: when a co-held licence is what released a netting, say so. Without this the
        # card states the dependency ("a tenant-wide Conditional Access policy applies to this
        # user") and then quotes the FULL delta, which reads as a contradiction to anyone who
        # knows Business Standard carries no Entra ID P1. Gated on the survivor actually being
        # the deciding term -- in scope, source grants it, and something else supplies it
        # afterwards -- so it can never narrate a release that did not happen. The MDO half
        # covers the precautionary basis too, since an unmeasured run reaches the same fork.
        # Capitalised: both dashboards split prose into bullets on (?<=[.!?])\s+(?=[A-Z0-9]).
        $survivorNote260 = ""
        if ($inCaScope -and $srcBundlesCa260 -and $survivesCa260) {
            $survivorNote260 += " Another license on this account already provides Microsoft Entra ID P1, so the Conditional Access dependency adds no replacement cost to this downgrade."
        }
        if (($inMdoScope -or -not $mdoChecked260) -and $srcBundlesMdo260 -and $survivesMdo260) {
            $survivorNote260 += " Another license on this account already provides Defender for Office 365 (MDO P1), so that protection is not lost by this downgrade."
        }

        # Batch 2 (co-held disclosure): the Defender/Purview Suite *for Business* add-ons
        # REQUIRE the Business Premium base license (repo-verified, PR #80 remediation
        # wording) -- the $standaloneSecurityAddOns suppression list above deliberately
        # omits both (they are SPB-native companions, not an independent-intent signal),
        # so this downgrade rec can fire while a co-held suite's licensing prerequisite
        # would break. Disclose the dependency on rec1 rather than suppressing it: rec2/
        # rec3 below already present the add-on options, and hiding the downgrade would
        # drop the savings route entirely. (Checks hoisted from the rec2/rec3 blocks
        # below, which now reuse these variables.)
        $hasDefSuite = @($ctx.SkuList | Where-Object { $_ -eq 'M365_DEFENDER_SUITE_BUSINESS' }).Count -gt 0
        $hasPurviewSuite = @($ctx.SkuList | Where-Object { $_ -eq 'M365_PURVIEW_SUITE_BUSINESS' }).Count -gt 0
        $spbBaseDependents = [System.Collections.Generic.List[string]]::new()
        if ($hasDefSuite)     { [void]$spbBaseDependents.Add((Resolve-SkuFriendlyName 'M365_DEFENDER_SUITE_BUSINESS')) }
        if ($hasPurviewSuite) { [void]$spbBaseDependents.Add((Resolve-SkuFriendlyName 'M365_PURVIEW_SUITE_BUSINESS')) }
        $spbBaseNote = if ($spbBaseDependents.Count -gt 0) {
            $spbReqVerb = if ($spbBaseDependents.Count -gt 1) { 'require' } else { 'requires' }
            $spbAddonRef = if ($spbBaseDependents.Count -gt 1) { 'those add-ons' } else { 'that add-on' }
            # Trimmed (S6 verify round, finding 4): the 41-word render loses only the
            # restated "this downgrade is only viable after" framing -- the decide-first
            # consequence carries it.
            " Note: the co-held $($spbBaseDependents -join ' and ') $spbReqVerb the Business Premium base license and cannot remain on $stdName260, so decide whether to remove or replace $spbAddonRef before this downgrade."
        } else { "" }
        # Held over the DLP right, there is no downgrade to decide the add-ons for.
        if ($dlpBlocked260 -and $spbBaseNote) {
            $spbBaseNote = " Note: the co-held $($spbBaseDependents -join ' and ') $spbReqVerb the Business Premium base license and cannot remain on $stdName260."
        }

        $results = [System.Collections.Generic.List[Recommendation]]::new()

        # The scenario only guards on MatchedScopedCaPolicy (line 25), so a tenant-wide
        # (include-all) CA policy can still apply -- and when it does ($addCa) the netting note
        # below says the user depends on Conditional Access. Keep the static CA sentence honest
        # so the rec does not contradict itself (CodeRabbit RC5 fix).
        # BF-038: mirrors 255-E3ToE1Downgrade.ps1's identical CaDataLoaded gate -- a failed
        # CA fetch empties ctx.CaPolicies for EVERY user, indistinguishable from
        # genuinely-unscoped (200-EntraP2Downgrade hedges on the same flag, same reason).
        # This scenario already gates its Intune claim on ManagedDevicesLoaded above; the
        # CA claim had no equivalent.
        # BF-162 PROSE SPLIT (the 255:395-397 lesson -- source capability and observed
        # dependency are separate variables, and PR #153 (4) burned this exact failure once):
        # this sentence states a SCOPE FACT, so it follows $inCaScope, not $addCa. A CA policy
        # that applies to the user goes on applying whether or not a co-held licence makes the
        # replacement cost unowed; keying it on $addCa would have made the card go silent about
        # a policy that still governs the account the moment the survivor released the netting.
        # Only the MONEY claim ($complianceNote above, gated on the netted amount) follows the
        # netting variables.
        $caLoaded260 = if ($tenant -and $tenant.ContainsKey('CaDataLoaded')) { [bool]$tenant.CaDataLoaded } else { $true }
        # Audit finding 07: a scope that is unknown for this account is not "no policy scope", and has its own sentence.
        $caUnchecked260 = Get-LoaCaUncheckedSentence -Ctx $ctx -CaLoaded $caLoaded260
        $caStatusNote = if ((Get-LoaCaEvidenceView $ctx).ScopedGeneral.Note -or (Get-LoaCaEvidenceView $ctx).General.Note) {
            ''
        } elseif ($inCaScope) {
            " A tenant-wide Conditional Access policy applies to this user, though none is individually scoped."
        } elseif ($caUnchecked260) {
            $caUnchecked260
        } else {
            " No Conditional Access policy scoped to this user was detected."
        }

        # OWNER DECISION (Bruno, 2026-08-28) -- the netted-to-zero card is SUPPRESSED, not
        # rendered. $netAnnualSave is Max(0, delta - compAddon) and the delta itself is
        # positive past the :142 guard, so $netAnnualSave -le 0 says exactly one thing: the
        # replacement add-ons this downgrade would force cost as much as, or more than, the
        # downgrade saves. Every sentence the card could then carry reduces to "the downgrade
        # we considered does not pay" -- which is the NO FINDINGS state, not a finding. The
        # seat is simply correctly licensed: Business Premium is what its own Conditional
        # Access / Defender for Office 365 dependencies already require. Roughly 92 seats on
        # the 20260828 reference run carried precisely that card and nothing else.
        #
        # BF-133 is the precedent (PR #133, 081-BusinessToFrontline): the owner reversed PR
        # #111's blocked-cases-stay-visible convention for NON-FINDING branches whose sole
        # content was "the swap we did not propose would not have worked", and those return
        # silently. Product-wide these seats are still accounted for -- the TargetLicense
        # engine counts them in its OffsetByCompliance cohort.
        #
        # SCOPE: only the base downgrade card is dropped. The Defender Suite (rec2) and
        # Purview (rec3) blocks below are independent findings about co-held add-ons and
        # still emit for the same user, so this skips the $results.Add rather than returning
        # $null here.
        #
        # WHY THERE IS NO SEPARATE UNMEASURED-DATA FORK (the 080/BF-135 question): the
        # PRECAUTIONARY MDO netting can never be the term that drives this to zero on the
        # shipped price list. Its entire amount is ATP_ENTERPRISE (1.73/mo) while the
        # smallest SPB->Standard delta is 5.45/mo (no-Teams 16.28 -> 10.83; with-Teams 19.10
        # -> 12.74 = 6.36). Only the CA leg (AAD_PREMIUM 6.41/mo) exceeds a delta at all, and
        # $addCa is MEASURED by construction (it requires $inCaScope). So every card this
        # suppresses rests on a measured "does not pay", never on an unmeasured hedge -- and
        # an unmeasured run whose figure survives still renders in full, precaution sentence
        # included (the BF-140 / BF-162 pins).
        #
        # HOLD AND ARCHIVE: a mailbox that needs Business Premium's archiving gets no base card
        # (see the check above the pricing). An unverified hold or an archive of unmeasured size
        # keeps the card at Savings 0 / Review: the figure is decided HERE, before the sentence
        # that quotes it, so the voice and the booking agree (the zero-fork rule). The money
        # sentence then carries no label the euro badge matches.
        if ($netAnnualSave -gt 0 -and -not $needsArchiving260 -and -not $baseRemoved260 -and -not $caScopeOpen260) {
            $archiveHedged260 = ($holdUnverified260 -or $archiveSizeOpen260)
            $archiveNote260 = if ($holdUnverified260) {
                " Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account). Before downgrading, check other holds and retention policies, and confirm the mailbox has no litigation hold, no auto-expanding archive and no archive of 50 GB or more, since $stdName260 supports none of these."
            } elseif ($archiveSizeOpen260) {
                " The archive size was not measured this run, so it is not known whether the archive fits $stdName260's 50 GB archive. Confirm its size before downgrading."
            } else { "" }
            # LANE B (B2) -- THE INTUNE APP-PROTECTION LEG. Intune app protection (MAM) works without device enrollment, so "No managed devices were
            # found" never showed Intune unused; where a policy reaches this account, a move to Business Standard ends its app protection or costs
            # Intune Plan 1 to keep. The leg is applied HERE, after every gate, suppression and hedge above and after the Conditional Access / Defender
            # for Office 365 netting, so it never revives a card another rule withholds (the netted-to-zero suppression, an enrolled device, scoped
            # Conditional Access and the archive gates all returned before this line). Helpers' Get-IntuneAppProtectionLeg (read above, so that the add-on note knows whether a figure follows) decides, from the evidence
            # and the licences, and Get-IntuneAppProtectionSentence words it: ONE reading and ONE wording, shared with 255 and 225.
            #   NOT RUN (no collector run): Kind is '' and nothing below differs from master -- byte for byte, pinned by test.
            #   Absent / NotCovered / Possible / Survivor: the figure is kept; Possible asks for Review; each adds its sentence.
            #   Netted:  PRESENT, reaching the account, nothing keeping Intune -> Intune Plan 1 (the loaded price) is deducted ONCE from the monthly
            #            saving after the netting above and the net is booked at Review (the shipped Business Premium pair saves less a month than
            #            Intune Plan 1 costs, so on the shipped list this is the Zero card; the booked arm is tested on a synthetic list).
            #   Zero / NoPrice: nothing is booked, the card stays VISIBLE at Review and says why, with no figure and no money label.
            #   UNKNOWN: Savings 0 at Review, no deduction on a guess, the pre-leg figure only as a comparison, and the reason named; a licence that
            #            keeps Intune leaves the route's own result standing (UnknownSurvivor).
            # THE ZERO-FORK RULE: the figure is decided HERE, before the sentence that quotes it, so the voice and the booking agree.
            # Held over the DLP right, a netted Intune leg reads its figure-free form (255's idiom).
            $mamLegShown260 = $mamLeg260
            if ($dlpBlocked260 -and $mamLeg260.Kind -eq 'Netted') { $mamLegShown260 = $mamLeg260.Clone(); $mamLegShown260.Kind = 'NeedsPlan1' }
            $mamNote260 = Get-IntuneAppProtectionSentence -Leg $mamLegShown260 -TargetName $stdName260
            $mamWithhold260 = [bool]$mamLeg260.Withhold
            $quotedAnnual260 = $netAnnualSave
            if ($mamLeg260.Kind -eq 'Netted') { $quotedAnnual260 = [decimal]$mamLeg260.NetAnnual }
            elseif ($mamNoFigure260) { $quotedAnnual260 = [decimal]0 }
            $moneyLine260 = if ($mamNoFigure260 -or $dlpBlocked260) {
                ""
            } elseif ($mamWithhold260 -and -not $archiveHedged260) {
                # Unknown on a card that would book: it books nothing, and its figure is the comparison sentence (no label the euro badge matches).
                Get-IntuneAppProtectionSentence -Leg $mamLeg260 -Form Conditional -Annual $netAnnualSave
            } elseif ($holdUnverified260) {
                " Once the hold and archive state is confirmed clear, this downgrade would be worth about $([char]0x20AC)$($quotedAnnual260.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only, not booked here."
            } elseif ($archiveSizeOpen260) {
                " Once the archive is confirmed to fit, this downgrade would be worth about $([char]0x20AC)$($quotedAnnual260.ToString('N2', [cultureinfo]::InvariantCulture))/yr -- shown for comparison only, not booked here."
            } else {
                " Potential annual savings: $([char]0x20AC)$($quotedAnnual260.ToString('N2', [cultureinfo]::InvariantCulture))"
            }
            $moveLine260 = if ($dlpBlocked260) {
                " $stdName260 carries no Exchange data loss prevention right, so the downgrade is not proposed while this is open.$($dlpGate260.Note)"
            } else { " If the security and device management features are not planned, $stdName260 may provide sufficient functionality." }
            # A booked card names the license that keeps the right; a held one has said why above.
            $dlpKept260 = if ($dlpBlocked260) { '' } else { $dlpGate260.Note }
            # Audit finding 31: Business Standard keeps the apps and the mailbox Copilot uses, and not the label inheritance.
            $copilotNote260 = if ($dlpBlocked260) { '' } else { Get-LoaCopilotLabelNote -Ctx $ctx -Tenant $tenant -TargetName $stdName260 }
            $rec = [Recommendation]::new()
            $rec.Text = "Holds $(Resolve-SkuFriendlyName $userBizPrem) ($([char]0x20AC)$($premPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) which includes Intune, Defender for Business, Entra ID P1, and Defender for Office 365 (MDO P1). No managed devices were found.$caStatusNote$mamNote260$moveLine260$complianceNote$mdoPrecautionNote260$survivorNote260$spbBaseNote$archiveNote260$dlpKept260$copilotNote260$moneyLine260"
            if ($dlpBlocked260) {
                $rec.Metadata['RemediationIneligible'] = $true
                $rec.Metadata['ExchangeDlpBlockedSkus'] = [string[]]@($userBizPrem)
            }
            # Batch 2 judgment call (flagged in the PR body): a downgrade that would break a
            # co-held add-on's licensing prerequisite needs a human decision on the pair.
            # BF-140: this reads the TOTAL amount on purpose, so a precautionary netting demotes
            # to Review exactly as a measured one already did. Confidence is EVIDENCE STRENGTH,
            # and a figure resting on an assumed dependency is weaker evidence than one resting
            # on an observed one -- never stronger. Pinned by test.
            #
            # Lane B (B2): an Intune Plan 1 deduction, a policy whose reach to this account is open, and an UNKNOWN read are each evidence of less strength
            # than the figure alone, so the card is at Review ($mamLeg260.Review covers the first two); the quoted figure is the net after the deduction,
            # and a withheld or fully consumed saving books nothing.
            $rec.Savings = if ($archiveHedged260 -or $mamWithhold260 -or $mamNoFigure260 -or $dlpBlocked260) { 0 } else { $quotedAnnual260 }
            $rec.Confidence = if ($archiveHedged260 -or $compAddon -gt 0 -or $spbBaseDependents.Count -gt 0 -or $mamLeg260.Review -or $mamWithhold260 -or $dlpBlocked260 -or $copilotNote260) { 'Review' } else { 'Medium' }
            $rec.Tier = 2
            $scopeView = Get-LoaCaEvidenceView $ctx
            $rec.Metadata.CaReplacement = $addCa -and (Get-SkuMonthlyPrice 'AAD_PREMIUM') -gt 0
            $rec.Metadata.CaScopeNote = if ($rec.Metadata.CaReplacement -and $scopeView.General.Note) {
                $scopeView.General.Note
            } else { $scopeView.ScopedGeneral.Note ?? $scopeView.General.Note }
            $rec.Metadata.SharedActivationMove = @{ Source = $userBizPrem; Target = $stdSku260; Basis = "$(if ($mamLeg260.Kind -eq 'Netted') { $mamNote260 })$complianceNote$mdoPrecautionNote260" }   # finding 36: the engine asks, of this card only
            $results.Add($rec)
        }

        # Defender Suite for Business add-on on top of Business Premium
        if ($hasDefSuite) {
            $defSuitePrice = Get-SkuMonthlyPrice 'M365_DEFENDER_SUITE_BUSINESS'
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'BIZ_PREMIUM_WASTE'
            $rec2.Text = "User has both Business Premium and Defender Suite for Business ($([char]0x20AC)$($defSuitePrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). Business Premium already includes Defender for Business and MDO P1 natively. The Defender Suite adds Endpoint P2, MDO P2, Defender for Identity, and Cloud App Security. If these advanced capabilities are not needed, the Defender Suite add-on may be removable."
            $rec2.Savings = 0; $rec2.Confidence = 'Review'; $rec2.Tier = 2
            $results.Add($rec2)
        }

        # Purview Suite for Business add-on -- check if Purview features are actually deployed. Not on an add-on 070 already puts forward for removal (an E5-class licence covers its
        # service plan): its price is claimed there, so booking it here would claim it twice, and every other arm below asks about a removal that card already proposes.
        if ($hasPurviewSuite -and -not (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('DUPLICATE', 'DUPLICATE_REVIEW') -Sku 'M365_PURVIEW_SUITE_BUSINESS')) {
            $purviewPrice = Get-SkuMonthlyPrice 'M365_PURVIEW_SUITE_BUSINESS'
            $purviewAnnual = [math]::Round($purviewPrice * 12, 2)
            $compData = if ($tenant.ContainsKey('ComplianceData')) { $tenant.ComplianceData } else { $null }
            # RC2 (finding #7, CRITICAL): $compData.Loaded distinguishes "we checked Purview
            # config and found nothing" from "we never checked" (-SkipCompliance, failed
            # Connect-IPPSSession, or missing credentials -- ComplianceCollection.psm1's every
            # early-return path returns Loaded=$false AND HasAnyPurviewConfig=$false). The
            # original two-way branch collapsed both into "not deployed," so an unmeasured run
            # asserted a specific "(0 DLP policies, 0 sensitivity labels, 0 retention
            # policies)" count that was never actually queried, and booked full add-on savings
            # at Medium confidence on it. Now a three-way split: genuinely-measured-empty stays
            # byte-identical; never-measured demotes to Review/Savings=0 with a verify note.
            # 2026-07-12 real-tenant audit finding: Get-DlpCompliancePolicy/Get-Label/
            # Get-RetentionCompliancePolicy each run in their own try/catch in
            # ComplianceCollection.psm1, so any ONE can fail (e.g. a Purview RBAC role
            # gap) while $compData.Loaded stays $true overall. Back-compat default $true
            # when a key is absent (mirrors Test-ExoDataVerified) -- a fixture/tenant
            # hashtable built before this fix, with no opinion on the three
            # sub-collections, is treated as fully measured.
            $dlpLoaded       = (-not $compData) -or (-not $compData.ContainsKey('DlpPoliciesLoaded'))       -or $compData.DlpPoliciesLoaded
            $labelsLoaded    = (-not $compData) -or (-not $compData.ContainsKey('SensitivityLabelsLoaded')) -or $compData.SensitivityLabelsLoaded
            $retentionLoaded = (-not $compData) -or (-not $compData.ContainsKey('RetentionPoliciesLoaded')) -or $compData.RetentionPoliciesLoaded
            $compLoaded      = ($compData -and $compData.Loaded)
            $fullyMeasured   = ($dlpLoaded -and $labelsLoaded -and $retentionLoaded)
            # Self-review caught the first draft of this fix ANDing the three sub-flags
            # into the same gate that decides whether a POSITIVE HasAnyPurviewConfig
            # reading gets reported -- a retention-only failure would have overridden a
            # genuinely confirmed "Purview IS deployed" finding into a false "could not
            # be measured" claim. The three-flag gate must only govern how a ZERO
            # reading is interpreted, never suppress an already-confirmed positive one.
            $purviewDeployed = ($compLoaded -and $compData.HasAnyPurviewConfig)

            if ($purviewDeployed) {
                # A real signal was found (DLP, labels, or retention) -- this reading is
                # trustworthy regardless of whether some OTHER sub-collection failed.
                # A tenant-wide premium policy in simulation mode enforces nothing: it does not justify the add-on by itself.
                if (-not $compData.DlpHasE5Coverage -or (Test-LoaDlpPremiumSimulationOnly -ComplianceData $compData)) {
                    # CodeRabbit (PR #47): "-not DlpHasE5Coverage" is true both when DLP
                    # genuinely has only E3-tier coverage AND when DLP itself never loaded
                    # (defaults false) -- the OLD text asserted "basic DLP exists" in both
                    # cases, a confirmed-positive claim about DLP this run may never have
                    # actually checked (exactly the bug class this PR exists to fix).
                    # Audit finding 37: a policy that was read and targets a premium location for some users is
                    # named, on a whole list or a partly read one. A partly read list cannot show that premium
                    # DLP is missing either, so without such a policy that arm states no deployment fact.
                    $named = Get-LoaDlpLimitedPremiumNote -ComplianceData $compData
                    # Basic DLP is stated only where a policy that is turned on targets an E3-level workload:
                    # labels or retention alone, or policies that are all off, show none.
                    $dlpClaim = if ($named) {
                        if ($dlpLoaded) { $named } else { "$named The audit read only part of the policy list, so additional coverage is unknown." }
                    } elseif ($dlpLoaded -and ($compData.DlpHasE3Any -or $compData.DlpHasE3Coverage)) {
                        "While basic DLP exists, premium Teams/Endpoint DLP is not deployed."
                    } elseif ($dlpLoaded -and $compData.DlpPolicyCount -eq 0) {
                        "The audit found no DLP policies."
                    } elseif ($dlpLoaded) {
                        "The audit found no active DLP policy for Exchange, SharePoint, OneDrive, Teams chat or Endpoint DLP."
                    } elseif ($compData.DlpPolicyCount -gt 0) {
                        "The audit read only part of the DLP policy list and could not confirm whether premium Teams or Endpoint DLP is deployed."
                    } else {
                        "DLP policies could not be measured this run, so premium Teams/Endpoint DLP deployment is not established."
                    }
                    $rec3 = [Recommendation]::new()
                    $rec3.Tag = 'BIZ_PURVIEW_REVIEW'
                    $rec3.Category = 'Business Premium Review'
                    $rec3.Text = "User has Purview Suite for Business ($([char]0x20AC)$($purviewPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). $dlpClaim Before removing to save costs, verify active use of other premium features (Insider Risk, advanced labels) or reactive forensic tools (eDiscovery Premium, Audit Premium)."
                    $rec3.Savings = 0; $rec3.Confidence = 'Review'; $rec3.Tier = 2
                    $rec3.Priority = 261
                    $results.Add($rec3)
                }
                # else: Purview IS deployed with E5 workloads -- no finding (justified).
            } elseif ($compLoaded -and $fullyMeasured) {
                $rec3 = [Recommendation]::new()
                $rec3.Tag = 'BIZ_PURVIEW_WASTE'
                $rec3.Category = 'Business Premium Review'
                $rec3.Text = "User has Microsoft Purview Suite for Business ($([char]0x20AC)$($purviewPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo) but no proactive compliance features are configured tenant-wide (0 DLP policies, 0 sensitivity labels, 0 retention policies). Warning: before removing this add-on to save $([char]0x20AC)$($purviewAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr, verify that your legal or security teams are not relying on reactive compliance tools -- specifically eDiscovery (Premium) and Audit (Premium) -- for ongoing investigations. If not, consider deploying proactive features to realize value, or removing the add-on."
                $rec3.Savings = $purviewAnnual; $rec3.Confidence = 'Medium'; $rec3.Tier = 2
                $rec3.Priority = 261
                $results.Add($rec3)
            } elseif ($compLoaded) {
                # Connected, but one or more sub-collections specifically failed while the
                # rest read zero -- name which part(s), rather than the blanket "compliance
                # data was not collected" claim (some of it genuinely WAS).
                $unmeasuredParts = [System.Collections.Generic.List[string]]::new()
                if (-not $dlpLoaded)       { [void]$unmeasuredParts.Add('DLP policies') }
                if (-not $labelsLoaded)    { [void]$unmeasuredParts.Add('sensitivity labels') }
                if (-not $retentionLoaded) { [void]$unmeasuredParts.Add('retention policies') }
                $rec3 = [Recommendation]::new()
                $rec3.Tag = 'BIZ_PURVIEW_WASTE'
                $rec3.Category = 'Business Premium Review'
                $rec3.Text = "User has Microsoft Purview Suite for Business ($([char]0x20AC)$($purviewPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). $($unmeasuredParts -join '/') could not be measured this run -- verify actual deployment before treating this add-on as unused. If confirmed unused, removing it would save approximately $([char]0x20AC)$($purviewAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                $rec3.Savings = 0; $rec3.Confidence = 'Review'; $rec3.Tier = 2
                $rec3.Priority = 261
                $results.Add($rec3)
            } else {
                # Never connected at all (-SkipCompliance, failed Connect-IPPSSession, or
                # missing credentials) -- the blanket "compliance data was not collected"
                # claim is accurate here since nothing was queried.
                $rec3 = [Recommendation]::new()
                $rec3.Tag = 'BIZ_PURVIEW_WASTE'
                $rec3.Category = 'Business Premium Review'
                $rec3.Text = "User has Microsoft Purview Suite for Business ($([char]0x20AC)$($purviewPrice.ToString('N2', [cultureinfo]::InvariantCulture))/mo). Purview configuration (DLP policies, sensitivity labels, retention policies) could not be measured this run (compliance data was not collected) -- verify actual deployment before treating this add-on as unused. If confirmed unused, removing it would save approximately $([char]0x20AC)$($purviewAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr."
                $rec3.Savings = 0; $rec3.Confidence = 'Review'; $rec3.Tier = 2
                $rec3.Priority = 261
                $results.Add($rec3)
            }
            # If Purview IS deployed with E5 workloads, no finding (justified) -- handled
            # inside the $purviewDeployed branch above.
        }

        return $results.ToArray()
    }
}
