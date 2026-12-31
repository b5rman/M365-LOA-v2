# 215-WindowsLicenseWaste.ps1 - Standalone Windows license on non-Windows users
# Source: M365-LOA.ps1 lines 4769-4799
@{
    Tag = 'WINDOWS_WASTE'; Category = 'Windows License Waste'; Tier = 2; Confidence = 'Medium'; Priority = 215
    # ActivationsData: the "no Windows platform activations" premise is unverifiable
    # when the activations report failed to download.
    DependsOn = @('ActivityData', 'ActivationsData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        # Task D2 (2026-07-20 deep review Slice 2): this scenario had ZERO priorResults
        # checks -- defer to 010 when it claimed this account for license removal, and
        # defer to a full-cost Tier-1 removal (030/040 via Test-FullCostRemovalClaimed)
        # so a partial Windows-license removal rec is never offered alongside a rec that
        # already removes the whole license stack.
        if (Test-DisabledForRemoval $priorResults) { return $null }
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-FullCostRemovalClaimed $priorResults -HoldSafe) { return $null }
        # 2026-10-09 route ruling: the virtual-desktop caveat added further down is worded onto the routes that remove a
        # licence STACK (the guest review, the legacy-protocol replacement, the forward-only conversion, the shared-mailbox
        # and non-human removals, and a dormancy removal that waits on a confirmed litigation hold). Beside an UNSTAMPED
        # booked dormancy removal -- the line above -- this card still stands down whole: those cards carry their own
        # data-backup and hold notes. A removal that waits on a hold (Metadata.HoldBlocked) passes the line above (-HoldSafe)
        # and is a route like the others, so the caveat renders beside it ($routeBooked215 below has no hold-safe reading).
        # Same-seat class (a) (2026-09-04, surfaced when 185-BundleConsolidation's stand-down
        # on these two tags released this scenario on the very seats it targeted): 020's
        # MDO-netted SHARED_MAILBOX arm and 125's netted GUEST_REVIEW arm each replace the
        # WHOLE license stack (Tier 2, so OutputWriter SUMS them with this reclaim: 607.56 /
        # 586.32 summed on a 545.16 a-la-carte trio, the row clamped to 545.16), and both
        # producers' Tier-1 arms remove it outright. Every one of those arms takes the Windows
        # license with it, so this partial reclaim is void beside them.
        #
        # TAG-LEVEL, not SKU-precise like the BUNDLE guard below, for two measured reasons.
        # First, both netted arms are deliberately UNSTAMPED (they keep a license on the seat),
        # so there is no stamp to compare a SKU against in the first place.
        #
        # Second -- and this is the half that needs stating, because 125 DOES net stamped
        # claims out of its own residual and Helpers.psm1's Get-PaidSkuStack makes a
        # whole-stack stamp name every priced licence a seat holds, this Windows one
        # included: a NETTED 125 arm is still never a claim that leaves this reclaim live.
        # (a) A PARTIAL pre-125 stamp can never take this licence out of 125's residual.
        # No suite's suiteIncludes carries a standalone Windows partnumber at all --
        # WIN10_PRO_ENT_SUB / WIN10_VDA_E5 / WIN10_VDA_E3 / E3_VDA_only / WIN_ENT_E5 score
        # zero hits across all 80 rows, and the only 'WIN' token in ANY suiteIncludes row is
        # WIN_DEF_ATP (Defender for Endpoint, not the OS). That is a claim about the BUNDLE
        # rows only: the catalogue itself carries 23 WIN-matching friendly names, four of these
        # five among them (E3_VDA_only carries no 'WIN'). And no pre-125 partial stamper names
        # one either -- 070's claims come
        # from suiteIncludes and skuCoverageAliases, neither of which holds a Windows
        # spelling, and 085's shared $e5AddOns list carries WIN_DEF_ATP and no Windows OS SKU.
        # (b) A WHOLE-ACCOUNT pre-125 stamp does name it, and cannot leave a claim behind
        # either. Two mechanisms produce one beside 125: the Tier-1 removal arms of
        # 020/030/040 stamp Get-PaidSkuStack, and 025-NonHumanPremium stamps every priced held
        # licence by its own filter (025:303) -- 010's and 050's Tier-1 arms stamp the same
        # stack but neither can reach a guest 125 assesses, since every 010 arm implies a
        # disabled account and 125 returns on Test-DisabledForRemoval (125:13) while 050
        # returns outright on IsGuest (050:38). Both name the whole stack, so 125:216's
        # Max(0, AnnualCost - priorClaimedCost) residual is 0, its netted figure goes
        # non-positive and the `-gt 0` filter below reads it as no claim. This scenario's
        # finding survives such a seat on the earlier Test-FullCostRemovalClaimed guard's
        # terms, or on the 025 term further down, not on this one's.
        #
        # WHERE THE SMALLER FIGURE CAME FROM, and why it is no longer the smaller one.
        # Measured across the round-3 grid (6,864 seats; the round-8 grid is 16,168) on both trees: on 52 of them this scenario stands down
        # behind a 125 figure that was smaller than its own 83.16, and 44 of those 52 were a
        # DEFECT IN 125, not a cheaper alternative. Its replacement stack priced an Exchange
        # Online Plan 1 leg (42.00/yr) off the mere existence of a mailbox, without asking
        # whether the licences it proposed to remove were the ones supplying it: 28 seats on
        # <suite>+Windows stacks where 090 SWAPS the suite for its no-Teams twin (which still
        # bundles Exchange, so the mailbox never loses its licence) and 16 on Windows-only
        # stacks that hold no mailbox plan at all. Both booked 41.16 against an 83.16 licence.
        #
        # THAT IS FIXED IN THIS SAME RELEASE. 125 now prices the Exchange leg only where a
        # licence on the seat may grant the mailbox AND the licences this card hands back are
        # among them, and it selects its ARM from the whole account rather than from the
        # residual -- so a seat with no dependency the removal would create books the account,
        # not a leftover. After the fix the 16 Windows-only seats book 83.16 from that
        # whole-account arm -- with or without a policy in scope -- and the 28 book 93.48 beside
        # 125's own figure. That figure was the Windows licence alone, 83.16, until the increment
        # model landed (v0.9.216): 125 now books the whole-account route less what the swap
        # already puts forward, so the pair reads 93.48 + 278.64 = 372.12 -- the value of
        # removing both licences and buying the mailbox plan the account still needs.
        #
        # ("round N" here = the PR #255 review rounds; the branch was squash-merged, so the per-round
        # history is the PR #255 thread and CHANGELOG.md's v0.9.213 entry.)
        #
        # WHAT THE STAND-DOWN STILL COSTS, re-measured on the round-7 head over the 11,352-seat
        # adversarial sweep. THE COUNT IS OF SWEEP SEATS, not of tenant users, and its rule is:
        # the stack holds a standalone Windows licence, this scenario books nothing, and a booked
        # GUEST_REVIEW figure is SMALLER than the Windows reclaim would be. It counts a seat
        # whether or not this scenario's other gates would have let it book, which is the
        # conservative direction. That grid is wider than the 6,864 above, so the counts are not
        # comparable to it -- only to the same sweep on other heads: 612 seats / 153 combos on
        # the round-5 head, 544 / 136 on the round-6 head, 1,328 / 332 on the head the PR
        # review bot first reviewed, and 996 / 249 on master.
        #
        # It was 464 seats across 116 stack/shape combinations on that grid, and they were ONE
        # population rather than two: every one of them holds a co-held licence that supplies the
        # mailbox 125's replacement leg prices -- an Exchange Kiosk, Plan 1 or Plan 2, the Archiving
        # add-on, or a suite the catalogue cannot classify, which keeps its leg for the same reason
        # unknown keeps every other one. That is 232's smaller-of-two-alternatives convention, not
        # a defect.
        #
        # RE-MEASURED ON THE 16,168-SEAT SWEEP GRID (v0.9.216, the increment model), where the same
        # rule counts 580 seats / 145 combinations on the release before it and 616 / 154 after --
        # a grid three times the size of the one above, so the pair to compare is those two and not
        # the 464. The increment is what moved it: a guest card that used to book 0 on a
        # fully-claimed seat now books the whole-account route, which on a stack holding a
        # co-held mailbox plan is still smaller than the Windows reclaim this scenario stands down
        # behind. Same population, same convention, 36 more seats of it.
        #
        # THE SECOND POPULATION IS GONE. On the round-6 head 68 of those seats were ones where
        # 125 priced an Entra ID P1 or MDO P1 leg instead, all on standalone-Exchange-plus-Windows
        # stacks with NO mailbox and a policy in scope: its whole-account shortcut was held off
        # because a standalone Exchange plan is a DETERMINED mailbox provider, so the licences
        # being handed back were not all determined to supply nothing -- an axis that account
        # does not use. Round 7 scoped that term to accounts that HAVE a mailbox (an unclassified
        # licence still vetoes either way), those seats take the whole-account arm, and this
        # scenario now stands down behind a figure that is not smaller than its own. The
        # remaining population also lost 12 seats / 3 combos where 125 no longer emits a card at
        # all: on a guest shared mailbox whose licence 020-SharedMailbox has already booked, 125
        # stands down to that owner.
        #
        # AND THE CLASS THAT DOES LAND BELOW THE PREVIOUS RELEASE, disclosed rather than left for
        # the reader to find. Where a co-held licence genuinely supplies the mailbox -- a guest
        # holding a standalone Exchange plan beside a Windows licence -- 125's figure is smaller
        # than the Windows reclaim it stands in for (a Kiosk-plus-Windows seat books 61.92 where
        # the Windows licence alone is 83.16), so the row reads LESS than the release before this
        # one. The smaller figure is the one kept: 232's convention, applied here because the
        # alternative is real rather than a defect. No retained run holds a standalone Windows
        # licence at all, so no delivered report moves.
        #
        # SAVINGS-AWARE, and genuinely LIVE here -- unlike 185's copy of the same term, which
        # is landmine-only. 125's not-cheaper arm books 0 under this very tag whenever the
        # replacement stack costs more than the licence it replaces, so the `-gt 0` has a real
        # discriminator and a real-chain control It runs one. 020's retain arms are NOT what
        # makes it live: they emit SHARED_MAILBOX_RETAIN / SHARED_MAILBOX_HOLD, which this tag
        # list never names, so the filter is not what protects them.
        #
        # 2026-10-09 route ruling (this gate, the legacy-protocol gate and the forwarding gate below): beside a booked
        # route this card no longer returns outright. $routeClaimsMoney215 records that one of the three gates fired,
        # and the MONEY arms -- the confident reclaim, both Cloud PC hedges and the all-Business arm -- stand down
        # exactly as before (see the block before the arm chain). Only the two virtualization hedges change: they are
        # worded onto the route there instead.
        $routeClaimsMoney215 = $false
        foreach ($wholeTag215 in @('SHARED_MAILBOX', 'GUEST_REVIEW')) {
            if ($priorResults.ContainsKey($wholeTag215) -and
                (@($priorResults[$wholeTag215] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { $routeClaimsMoney215 = $true }
        }
        # LEGACY_SERVICE (2026-10-02, the opposite-Exchange-routes follow-up): 130 books this whole
        # stack, the Windows licence included, against one Exchange plan, so a Windows reclaim
        # beside it books euros that replacement already counts -- and 185, whose BUNDLE stamp
        # this card defers to on a trio, now stands down beside a booked LEGACY_SERVICE (the PR
        # #255 released-consumer rule). No seat-sweep grid seat reaches it (the legacy-protocol
        # shapes carry no activations, which this card needs); the matrix guard's mobile-only
        # legacy shape does. A Mac activation would not: it is desktop Office use, which stands
        # 130 itself down. Savings-aware.
        if (Test-LegacyServiceReplacementBooked $priorResults) { $routeClaimsMoney215 = $true }
        # FORWARDING_MAILBOX (2026-10-05, the downgrades beside the forward-only reclaim): 135's Mail
        # Contact conversion frees this whole stack, the Windows licence included, and 185 now stands
        # down beside a booked one, which releases this card on a trio (the PR #255 rule). Savings-aware.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-ForwardingReclaimBooked $priorResults -HoldSafe) { $routeClaimsMoney215 = $true }

        # (185-BundleConsolidation's BUNDLE claim is deferred to further down, once this
        # scenario has resolved WHICH Windows licence it is talking about -- see BF-143 at
        # the $winSku pick. It cannot be answered here: there is nothing yet to compare
        # 185's stamp against.)

        # Task D3: centralized in Helpers.psm1's Get-WindowsStandaloneSkus (was this file's
        # own inline literal; also gained the Learn-verified WIN_ENT_E5 addition there).
        $windowsStandaloneSkus = Get-WindowsStandaloneSkus
        $hasWinStandalone = @($ctx.SkuList | Where-Object { $_ -in $windowsStandaloneSkus }).Count -gt 0
        if (-not $hasWinStandalone) { return $null }

        # Cloud PC / Azure Virtual Desktop guard: per-user Windows 10/11 Enterprise E3/E5
        # (incl. VDA-channel SKUs) carries Virtual Desktop Access rights and is the documented
        # licensing prerequisite for Windows 365 Enterprise / an eligible AVD entitlement.
        # Office inside a Cloud PC/AVD/RDS session typically runs under Shared Computer
        # Activation, which does NOT count against the tracked per-device activation limit --
        # so a Mac/mobile-endpoint user working entirely through a Cloud PC can show zero
        # "Windows" platform activations while still genuinely depending on this license.
        # An active Cloud PC (any CPC_/Windows_365_ SKU, recent connection, or non-zero usage
        # hours) or a CPC SKU with unverifiable usage data demotes this from a confident
        # removal call to Review AND books Savings=0 (RC1 ord 72; E2 exception: an
        # all-Business stack, which carries no prerequisite -- see below) -- an unconfirmed removal
        # premise must not be booked as money (080/095/100 house pattern); the conditional
        # reclaim figure stays visible in the rec text so no information is lost.
        $cpcSkus215 = @($ctx.SkuList | ForEach-Object { $_ -replace "[$([char]0x200B)$([char]0xFEFF)]", '' } | Where-Object { $_ -match '^(CPC_|Windows_365_)' })
        $hasCpcSku = $cpcSkus215.Count -gt 0
        # SIG-12 (signal sweep 2026-08-28): the broad detection pattern above also matches
        # Windows 365 BUSINESS (CPC_B_* / Windows_365_Business_*), which has NO licensing
        # prerequisite at all ("There are no licensing prerequisites to set up Windows 365
        # Business" -- Learn, the same catalogue fact Test-CpcRequiresSuitePrereq encodes by
        # EXCLUDING Business from its Enterprise/Frontline match). So a Business-only Cloud
        # PC holder was told this license is "likely the required VDA/Windows 365 Enterprise
        # prerequisite" for a Cloud PC that requires nothing -- a false catalogue claim.
        # POSITIVE Business identification on purpose (not `-not Test-CpcRequiresSuitePrereq`):
        # an unknown future CPC spelling keeps today's conservative hedge rather than
        # gaining a "requires nothing" claim it never earned. E2 (owner-ruled 2026-08-29,
        # completing SIG-12's escalation): a Business-only stack is epistemically a NO-CPC
        # stack for THIS license, so it bypasses the two Cloud PC hedge arms below and falls
        # through to the E5/VDA-channel legs (their on-premises-VDI premise is independent
        # of the Cloud PC edition and stays hedged unchanged) or -- for a genuine per-user
        # OS entitlement -- to a booked arm that states the Business fact and books the
        # reclaim at the held license's catalogue price. Mixed Business + Enterprise/unknown
        # stacks keep the conservative hedge (the discriminator requires EVERY CPC spelling
        # to be Business).
        $cpcAllBusiness215 = $hasCpcSku -and (@($cpcSkus215 | Where-Object { $_ -notmatch '^(CPC_B_|Windows_365_Business)' }).Count -eq 0)
        $cpcActivelyUsed = $false
        $cpcUnverifiedGap = $false
        # The per-user never-signed-in flag is true when ANY Cloud PC row says so. Beside a row with unread hours it
        # stands only when EVERY row says so (the rule card 150 books on): otherwise a Cloud PC that was signed into
        # and whose hours were not measured would skip both hedges below.
        $cpcUnread215 = Get-LoaCpcUnreadHours -Ctx $ctx -Tenant $tenant
        $cpcNeverSignedIn215 = $ctx.CpcNeverSignedIn -and ($null -eq $cpcUnread215 -or $cpcUnread215.EveryNeverSignedIn -eq $true)
        if ($hasCpcSku -and -not $cpcNeverSignedIn215) {
            # Missing-value semantics (CodeRabbit, PR #39): $null, '' and whitespace-only all
            # count as ABSENT data -- [int]'   ' casts to 0 in PowerShell, so an unguarded
            # cast would read a whitespace CpcDaysSinceSignIn as "0 days ago" and wrongly
            # classify the Cloud PC as actively used. Normalize once, use everywhere.
            $cpcDaysMissing  = [string]::IsNullOrWhiteSpace([string]$ctx.CpcDaysSinceSignIn)
            $cpcHoursMissing = [string]::IsNullOrWhiteSpace([string]$ctx.CpcUsageHours)
            $cpcRecentConnection = (-not $cpcDaysMissing -and [int]$ctx.CpcDaysSinceSignIn -lt 14)
            $cpcHasUsageHours = (-not $cpcHoursMissing -and [double]$ctx.CpcUsageHours -gt 0)
            if ($cpcRecentConnection -or $cpcHasUsageHours) {
                $cpcActivelyUsed = $true
            } elseif ($cpcHoursMissing -and ($cpcDaysMissing -or $null -ne $cpcUnread215)) {
                # CPC SKU is provisioned but no usage/connection data came back for this user --
                # unverifiable, not confirmed-idle (mirrors 150-CloudPcUtilization's DATA GAP path).
                # The same holds for a report row whose connected hours could not be read (a blank, text, a JSON null),
                # whatever its last connection date: the hours are not measured, so the Cloud PC is not shown to be idle.
                $cpcUnverifiedGap = $true
            }
        }
        # (no combined-risk aggregate: the three-way branch below keys on $cpcActivelyUsed /
        # $cpcUnverifiedGap directly -- the two hedge cases carry different text and must
        # never be conflated back into one flag)

        # Check activation data for Windows platform usage
        $usesWindows = $false; $usesMacOrMobile = $false; $hasActivationData = $false
        $lookups = $tenant.Lookups
        if ($lookups -and $lookups.Activations -and $lookups.Activations.ContainsKey($ctx.UPN)) {
            $hasActivationData = $true
            foreach ($ar in $lookups.Activations[$ctx.UPN]) {
                if ([int]($ar.'Windows' -as [int]) -gt 0) { $usesWindows = $true }
                if ([int]($ar.'Mac' -as [int]) -gt 0 -or [int]($ar.'iOS' -as [int]) -gt 0 -or [int]($ar.'Android' -as [int]) -gt 0) { $usesMacOrMobile = $true }
            }
        }
        # Also check Teams Device for Windows
        if (-not $usesWindows -and $ctx.TeamsDevice) {
            $tdProps = $ctx.TeamsDevice.PSObject.Properties.Name
            if ('Used Windows' -in $tdProps -and $ctx.TeamsDevice.'Used Windows' -in @('True','Yes')) { $usesWindows = $true }
            if (-not $hasActivationData) { $hasActivationData = ($ctx.TeamsPlatStr -ne '') }
        }

        # A Windows signal in the M365 apps report (Word on Windows, the aggregate Windows column) is Windows use
        # the activations report may not show, so it vetoes too. It only vetoes: its absence proves nothing.
        if ($ctx.HasWindowsAppUsage) { $usesWindows = $true }

        if (-not $hasActivationData -or $usesWindows -or -not $usesMacOrMobile) { return $null }

        $winSku = ($ctx.SkuList | Where-Object { $_ -in $windowsStandaloneSkus } |
                   Sort-Object -Property @{Expression={ [decimal](Get-SkuMonthlyPrice $_) };Descending=$true}, @{Expression={$_}} |
                   Select-Object -First 1)
        # BF-143: 185-BundleConsolidation (Priority 185, runs first) may already have
        # proposed folding a standalone Windows licence into a unified M365 E3/E5 bundle
        # (its a-la-carte O365 + EMS + Windows -> M365 consolidation KEEPS the Windows
        # entitlement); this scenario instead proposes REMOVING one outright -- mutually
        # exclusive advice, both Tier 2, summed by OutputWriter without this guard.
        #
        # SAVINGS-AWARE as it always was, and now SKU-PRECISE -- which is why it lives HERE
        # rather than at the top of the scriptblock. 185 stamps the three licences its
        # figure actually consumes ($stackMembers185), and its Windows leg is a one-member
        # allow-list per branch (WIN10_PRO_ENT_SUB for the E3 trio, WIN10_VDA_E5 for the
        # E5 one). This scenario picks the DEAREST held Windows spelling, so a seat carrying
        # an EXTRA Windows licence beside the stack's own -- e.g. WIN10_VDA_E3 at 15.12
        # alongside WIN10_PRO_ENT_SUB at 6.93 -- lands on a licence 185 never books, and the
        # old tag-wide form deleted that finding entirely rather than merely un-booking it.
        # $winSku does not exist before this line, so a guard placed earlier could only ever
        # compare against $null (an ordering pin in the tests holds it here).
        $bundleClaimedSkus215 = if ($priorResults.ContainsKey('BUNDLE')) {
            @($priorResults['BUNDLE'] | Where-Object { $_.Savings -gt 0 } |
                ForEach-Object { if ($_.Metadata -and $_.Metadata.ContainsKey('FlaggedSkus')) { $_.Metadata.FlaggedSkus } })
        } else { @() }
        if ($bundleClaimedSkus215 -contains $winSku) { return $null }
        # Same-seat class (a) again, and PRE-EXISTING on master rather than caused by 185's
        # stand-down (measured on both trees, 2026-09-04): 025-NonHumanPremium fires on 020's
        # determinate SHARED_MAILBOX_RETAIN arms (over 50 GB / active archive), books
        # (whole-account MonthlyCost minus Exchange Online Plan 2) x 12, and stamps EVERY
        # priced held licence (025:303, gated on its own booked figure) -- this Windows one
        # among them, since its figure assumes the whole account is replaced. Measured on the
        # a-la-carte trio: NON_HUMAN_PREMIUM 462.36 beside WINDOWS_WASTE 83.16, summed to
        # 545.52 on a 545.16 stack.
        #
        # SKU-PRECISE, and LANDMINE-ONLY on this path -- said plainly rather than dressed up
        # as a live discriminator (185:413-418's convention). 025 stamps EVERY priced held
        # licence (025:303) and this scenario picks the DEAREST PRICED Windows spelling
        # behind the $winCost -le 0 guard below, so whenever 025 books, its stamp NECESSARILY
        # contains the pick: the SKU-precise form can never diverge from a tag-level one
        # here, and its test reaches the divergence only with a synthetic VISIOCLIENT prior.
        # It is kept for consistency with the BUNDLE guard directly above -- which IS live,
        # because 185 prices three named licences rather than the account (BF-143) -- and as
        # a landmine should 025's stamp ever narrow to the suite it actually names.
        # 2026-10-09 hold ruling: a removal that waits on a litigation hold (Metadata.HoldBlocked) is not a claim against this card -- its remedy keeps the Exchange plan and archive.
        if (Test-SkuClaimedByPrior -PriorResults $priorResults -Tags @('NON_HUMAN_PREMIUM') -Sku $winSku -HoldSafe) { return $null }
        $winCost = [math]::Round((Get-SkuMonthlyPrice $winSku) * 12, 2)
        # Price guard for every arm below, including BOTH booked arms (the no-CPC arm and
        # E2's Business-only arm): an unpriced Windows pick never renders a zero-priced
        # booking. (Reachable today only via E3_VDA_only, the sole unpriced list member.)
        if ($winCost -le 0) { return $null }
        $rec = [Recommendation]::new()
        # Task S5: the cost figure used to close $baseText and every branch then
        # dash-continued its hedge onto it ("Annual cost: EUR X -- this user's Cloud
        # PC ..."). cleanBody turns that ' -- ' into a comma, so the renderer saw ONE
        # merged sentence: the euro chip vanished (extractAmount strips only a TRAILING
        # money sentence) and two branches rendered a 46/53-word bullet. The lead and
        # the cost tail are now separate, with the branch hedge spliced BETWEEN them.
        $baseText = "Standalone $(Resolve-SkuFriendlyName $winSku) ($([char]0x20AC)$((Get-SkuMonthlyPrice $winSku).ToString('N2', [cultureinfo]::InvariantCulture))/mo) with no Windows platform activations -- user only active on: $($ctx.ActivatedPlatforms). The license may be a candidate for removal."
        $costTail215 = " Annual cost: $([char]0x20AC)$($winCost.ToString('N2', [cultureinfo]::InvariantCulture))."

        # Cloud PC / AVD dependency verification -- three-way (RC1 ord 72): the base branch
        # and its verify sentence stay byte-identical (RC2 ord 73 owns that wording); the two
        # hedged sub-branches book Savings=0 with branch-specific text and keep the reclaim
        # figure as a conditional in prose.
        # RC2 (finding #73): three of the four matched SKUs are VDA-CHANNEL licenses, whose
        # designed purpose is Windows virtual-desktop access FROM a non-Windows endpoint --
        # "zero Windows activations, Mac/mobile activations present" is the EXPECTED profile
        # of a correctly-used VDA seat, not a waste signal. Classic VDA use is on-premises
        # RDS/Citrix/VMware VDI, which (unlike Cloud PC/AVD, covered by the two branches
        # above) has NO tenant-visible signal anywhere in this tool's reports -- so this
        # premise is exactly as unverifiable as the two CPC hedges, and gets the same
        # Savings=0/Review treatment for consistency. WIN10_PRO_ENT_SUB is not VDA-channel
        # (a genuine per-user OS entitlement) and keeps the confident path.
        $isVdaChannelSku = $winSku -in @('WIN10_VDA_E5', 'WIN10_VDA_E3', 'E3_VDA_only')
        # WIN_ENT_E5 (Bruno-confirmed 2026-07-21): Learn's service-plan table does NOT list
        # the e7c91390 VDA-rights token on this String ID (verified live), but Windows
        # Enterprise E5's PRODUCT TERMS grant virtualization use rights anyway -- VDA,
        # Azure Virtual Desktop, up to 4 local VM instances, access on up to 5 devices per
        # licensed user. Product terms govern over the token here: a zero-Windows-activation
        # holder may be a correctly-used VDI seat (invisible to every report this tool
        # collects), the exact unverifiable premise the VDA-channel demotion exists for.
        # Kept as its own branch so the text describes the E5 reality instead of
        # mislabeling it a VDA-channel SKU. NOTE: WIN10_PRO_ENT_SUB (E3) keeps the
        # confident path pending Bruno's explicit call on the E3 twin question.
        $isE5ProductTermsVirt = $winSku -eq 'WIN_ENT_E5'

        # 2026-10-09 route ruling (owner): beside a booked whole-account route (Helpers' Test-WholeAccountRouteBooked:
        # savings-aware, NO hold-safe reading) the two virtualization hedges are not advice about this licence's fit --
        # the route is already removing it -- but a RISK OF THE ROUTE: the licence may be serving an on-premises virtual
        # desktop that no report this assessment collects can see, and the route would take it away. That one caveat
        # stays, worded onto the route: Savings 0, Review, no figure (the route books the money, and a figure here would
        # be lifted by the dashboards' amount extractor), no FlaggedSkus (it claims nothing). The two Cloud PC hedges are
        # NOT a route risk -- 150 keeps its own card beside every route and states the Cloud PC facts -- and take
        # precedence in the chain below exactly as before, so a seat that reaches one gets no caveat. The confident
        # reclaim and the all-Business arm are money and stay stood down.
        #
        # HOW THE TWO GATES COMPOSE. The money arms read $routeClaimsMoney215: the three route gates above, with the
        # forwarding one still -HoldSafe, so a conversion that waits on a litigation hold does not stand the money arms
        # down. The caveat reads the hold-agnostic predicate, so it is worded onto that conversion as well.
        $routeBooked215 = Test-WholeAccountRouteBooked $priorResults
        $cpcHedgeFirst215 = ($cpcActivelyUsed -or $cpcUnverifiedGap) -and -not $cpcAllBusiness215
        if ($routeBooked215 -and -not $cpcHedgeFirst215 -and ($isE5ProductTermsVirt -or $isVdaChannelSku)) {
            $virtLicense215 = if ($isE5ProductTermsVirt) {
                'carries Windows virtualization use rights'
            } else {
                'is a VDA-channel license, designed for Windows access from a non-Windows endpoint'
            }
            $rec.Text = "A separate assessment puts this account's licenses forward for removal or replacement, which would also remove $(Resolve-SkuFriendlyName $winSku). The license $virtLicense215, and this account shows no Windows activation (user only active on: $($ctx.ActivatedPlatforms)). No report this assessment collects can see an on-premises virtual desktop (RDS, Citrix or VMware), so the license may be serving one. Verify that no virtual desktop depends on it before acting on that route."
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            return $rec
        }
        if ($routeClaimsMoney215) { return $null }

        if ($cpcActivelyUsed -and -not $cpcAllBusiness215) {
            # E2: the Business-only stack no longer reaches this arm -- Windows 365 Business
            # has no licensing prerequisite, so the dependency this hedge exists to verify
            # cannot exist there. Non-Business text byte-identical to the pre-E2 arm.
            $rec.Text = $baseText + " This user's Cloud PC shows recent use, so this license is likely the required VDA/Windows 365 Enterprise prerequisite for it. Verify the Cloud PC/AVD dependency before treating the license as removable -- if the dependency is ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr." + $costTail215
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($cpcUnverifiedGap -and -not $cpcAllBusiness215) {
            # E2: for Business the missing usage data changes nothing about the dependency
            # question (no prerequisite regardless of usage), so Business-only bypasses
            # this hedge too. Non-Business text byte-identical to the pre-E2 arm.
            $rec.Text = $baseText + " This user also holds a Cloud PC SKU but its usage data was unavailable in this run, so the VDA/Windows 365 dependency could not be verified. Confirm the Cloud PC/AVD dependency before treating the license as removable -- if the dependency is ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr." + $costTail215
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($isE5ProductTermsVirt) {
            $rec.Text = $baseText + " $(Resolve-SkuFriendlyName $winSku) carries Windows virtualization use rights under its product terms -- Virtual Desktop Access, Azure Virtual Desktop, and local virtual instances. A zero-Windows-activation profile may therefore reflect a correctly-used virtual desktop seat rather than waste, and on-premises VDI/RDS/Citrix usage is not visible to any report this tool collects. Verify whether the user works through a virtual desktop before treating this license as removable -- if ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr." + $costTail215
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($isVdaChannelSku) {
            $rec.Text = $baseText + " $(Resolve-SkuFriendlyName $winSku) is a VDA-channel license, designed for Windows access from a non-Windows endpoint (Cloud PC, AVD, or an on-premises virtual desktop such as RDS/Citrix). A zero-Windows-activation profile is the expected pattern for a correctly-used VDA seat, not evidence of waste, and on-premises VDI/RDS/Citrix usage is not visible to any report this tool collects. Verify the on-premises/Cloud PC/AVD dependency before treating this license as removable -- if ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2', [cultureinfo]::InvariantCulture))/yr." + $costTail215
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($cpcAllBusiness215) {
            # E2 (owner-ruled 2026-08-29): every Cloud PC on this stack is Windows 365
            # Business, which has no licensing prerequisite -- so for THIS license the
            # holder is epistemically a no-CPC holder, and the reclaim books at the held
            # license's catalogue price (Medium, the same posture as the no-CPC arm below).
            # Reached only PAST the WIN_ENT_E5/VDA-channel legs above -- their on-premises
            # VDI premise is independent of the Cloud PC edition, so those SKUs stay in
            # their Savings=0 hedges; the AVD/on-premises-VDI residual for THIS arm's SKU
            # stays as a verify ask in prose. Money sentence LAST so the euro badge chips;
            # FlaggedSkus stamped per the class-(b) producer contract (booked figure on a
            # specific SKU).
            $rec.Text = $baseText + " Every Cloud PC on this account is Windows 365 Business, which has no licensing prerequisite -- none of them depends on this license. Verify no other virtual desktop dependency (Azure Virtual Desktop or on-premises VDI) exists before treating this license as removable." + $costTail215
            $rec.Savings = $winCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
            $rec.Metadata.FlaggedSkus = [string[]]@($winSku)
        } else {
            $rec.Text = $baseText + " Verify this license is not the VDA/Windows 365 prerequisite for an active Cloud PC or AVD deployment before removing it." + $costTail215
            $rec.Savings = $winCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
        }

        return $rec
    }
}
