# 120-ExoRightSizing.ps1 - Exchange Online Plan 2 -> Plan 1 downgrade
# Source: M365-LOA.ps1 lines 5144-5160
# Guards: no suite with EXO, mailbox < 45 GB (matches 170's Plan 1 warning threshold),
#         not high intensity, not litigation hold, not in Exchange-workload DLP scope (Review)
# Data-absent fallback: EXO PLAN 2 REVIEW when mailbox/email data missing
@{
    Tag = 'EXO_RIGHTSIZE'; Category = 'EXO Right-Sizing'; Tier = 2; Confidence = 'Medium'; Priority = 120
    DependsOn = @('ActivityData')
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if (-not $ctx.IsLicensed) { return $null }
        if (-not $ctx.IsAccountEnabled) { return $null }

        # Detect EXO Plan 2 SKU
        $exoPlan2Skus = @("EXCHANGEENTERPRISE","EXCHANGE_S_ENTERPRISE")
        # Held spellings kept, not just a boolean: this scenario stamps them as
        # Metadata.FlaggedSkus on its rec below so later scenarios can defer SKU-precisely
        # (275-StandaloneExoShelfware). EVERY held Plan 2 spelling is named rather than the
        # first match -- the card's subject is "the Plan 2 entitlement on this seat", and a
        # consumer testing the spelling IT selected must not miss because the two files
        # reached for different partnumbers for the same plan.
        $exoPlan2Held = @($ctx.SkuList | Where-Object { $_ -in $exoPlan2Skus })
        $hasExoPlan2 = $exoPlan2Held.Count -gt 0
        if (-not $hasExoPlan2) { return $null }

        # Suppress when a Tier-1 removal/dormancy rec already covers this user -- right-sizing
        # a license that is being recommended for removal is contradictory noise. Matches the
        # standard suppression set used by peer right-sizers (275-StandaloneExoShelfware etc.).
        if ($priorResults.ContainsKey('DISABLED_ACCOUNT') -or $priorResults.ContainsKey('DORMANT') -or
            $priorResults.ContainsKey('DORMANT_ADMIN') -or $priorResults.ContainsKey('AUTOMATION_ACCOUNT') -or
            $priorResults.ContainsKey('NO_ACTIVITY') -or $priorResults.ContainsKey('BACKGROUND_SYNC') -or
            $priorResults.ContainsKey('NEVER_SIGNED_IN') -or $priorResults.ContainsKey('ONBOARDING_WATCH')) { return $null }

        # BF-064 (same-seat class a): 020-SharedMailbox (Priority 20) prices the WHOLE
        # account -- its netted MDO-in-scope branch books (AnnualCost - MDO P1) and its
        # oversize/archive branches retain the licence -- so a standalone Plan 2 held by a
        # shared mailbox is already inside 020's figure. Both are Tier 2, so OutputWriter
        # SUMS this Plan-2 -> Plan-1 delta on top of it and the same mailbox pays twice.
        # SAVINGS-AWARE: SHARED_MAILBOX_HOLD / SHARED_MAILBOX_RETAIN are separate,
        # always-Savings=0 tag keys, so a retain-only mailbox claims nothing and the
        # right-size question is still live for it. Tag-keyed by necessity (020 stamps no
        # Metadata.FlaggedSkus, and a whole-account claim names no single SKU).
        #
        # Placed at the TOP, ahead of the data-absent EXO PLAN 2 REVIEW branch below as well
        # as the priced one: asking the reader to go collect mailbox data for a seat whose
        # licence another card already claims is the same contradiction, just without euros.
        #
        # NON_HUMAN_PREMIUM is deliberately NOT checked: 025-NonHumanPremium fires only for
        # an account holding a PREMIUM USER SUITE (E3/E5/Business Premium), while this
        # scenario requires the mailbox to hold NO suite carrying Exchange at all (the
        # $noSuiteWithExo guard below). The two populations cannot intersect, so the check
        # would be dead code.
        if ($priorResults.ContainsKey('SHARED_MAILBOX') -and
            (@($priorResults['SHARED_MAILBOX'] | Where-Object { $_.Savings -gt 0 }).Count -gt 0)) { return $null }

        # Guard: must not have a productivity suite that already includes Exchange.
        # EXCHANGEENTERPRISE / EXCHANGE_S_ENTERPRISE are themselves registered as keys
        # in suiteIncludes (they bundle their own service plans), but they ARE the SKU
        # this rec is trying to right-size -- excluding them from the "suite with EXO"
        # check is essential, otherwise standalone-Plan-2 users never get the rec.
        $suiteIncludes = if ($tenant -and $tenant.SkuData) { $tenant.SkuData.SuiteIncludes } else { @{} }
        # HashSet fallback via New-Object, not [Type]::new() -- see 100-CopilotAdoption.ps1's
        # CopilotQualifyingSkus fallback for the PowerShell 7.6.2 quirk this avoids.
        $addOnBundles = if ($tenant -and $tenant.SkuData -and $tenant.SkuData.ContainsKey('AddOnBundles')) { $tenant.SkuData.AddOnBundles } else { New-Object -TypeName 'System.Collections.Generic.HashSet[string]' }
        $noSuiteWithExo = @($ctx.SkuList | Where-Object { $_ -notin $exoPlan2Skus -and $suiteIncludes.ContainsKey($_) -and -not $addOnBundles.Contains($_) }).Count -eq 0
        if (-not $noSuiteWithExo) { return $null }

        # Guard: require mailbox and email report rows (missing data != zero)
        $hasMailboxRow = [bool]$ctx.Mailbox
        $hasEmailRow   = [bool]$ctx.Email

        if ($hasMailboxRow -and $hasEmailRow) {
            $mbSizeMB = $ctx.MailboxSizeMB
            # Plan 2 includes auto-expanding archive (up to 1.5 TB per the EXO service
            # description); Plan 1 without the EXO Archiving add-on has a 50 GB archive.
            # An auto-expanding archive therefore exceeds Plan 1's entitlement outright --
            # hard suppress when auto-expanding is active (data loss risk).
            # Bounded archive capacity is decided below from the collector's retained reading.
            #
            # Size gate: 46080 MB (45 GB) -- matches 170-StorageWarnings.ps1's own Plan 1
            # "approaching ceiling" threshold EXACTLY (>=46080 triggers MAILBOX_STORAGE there).
            # Recommending a downgrade into Plan 1 at, say, 47 GB would land the user directly
            # inside 170's warning band on the very next audit run -- the two scenarios must
            # agree on where "fits Plan 1 comfortably" ends.
            if ($null -ne $mbSizeMB -and $mbSizeMB -lt 46080 -and $ctx.EmailIntensity -ne "High" -and -not $ctx.IsLitigationHold -and -not $ctx.AutoExpandingArchive) {
                $exo2Price = Get-SkuMonthlyPrice "EXCHANGEENTERPRISE"
                $exo1Price = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
                # Get-SkuMonthlyPrice returns 0 for both an absent row and an authored zero.
                # The loaded map preserves that distinction: an explicit zero is a known
                # price, while an absent target cannot support a monetary downgrade claim.
                $exo1PriceKnown = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
                    $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGESTANDARD')
                $exo2PriceKnown = $tenant -and $tenant.SkuData -and $tenant.SkuData.MonthlyPrices -and
                    $tenant.SkuData.MonthlyPrices.ContainsKey('EXCHANGEENTERPRISE')
                $exoSavings = [math]::Round($exo2Price - $exo1Price, 2)
                # Both prices being present is enough to decide whether a downgrade exists.
                # Equal and inverted prices are not opportunities, including an explicitly
                # authored zero source. Suppress before building ordinary savings prose or
                # stamping a claim. Missing prices continue into the zero-savings Review arm.
                if ($exo2PriceKnown -and $exo1PriceKnown -and $exoSavings -le 0) { return $null }
                $exoAnnualSavings = [math]::Round($exoSavings * 12, 2)
                # This branch is inside the `$mbSizeMB -lt 46080` gate, so a GB rounding that
                # reaches 45 can only mean the display climbed to the limit the sentence says
                # the mailbox is under. Name the side of the gate instead of a figure that
                # reads as the limit itself.
                $mbDisplay = if ($mbSizeMB -ge 1024) {
                    $mbGb120 = [math]::Round($mbSizeMB / 1024, 1)
                    if ($mbGb120 -ge 45) { 'below 46080 MB' } else { "$mbGb120 GB" }
                } else { "$([math]::Round($mbSizeMB, 0)) MB" }
                # The email row exists (the $hasEmailRow gate), so the total is measured, and a measured
                # zero is not "Low intensity": Get-Intensity puts a total of 0 in 'Low'. Positive totals
                # keep the old words.
                $emailNote = if ($ctx.EmailTotal -gt 0) {
                    "$(Get-LoaCountPhrase -Count $ctx.EmailTotal -Singular 'email' -Plural 'emails') in the report period ($($ctx.EmailIntensity) intensity)"
                } else {
                    'no email sent or received in the report period'
                }
                # RC2 (finding #43): IsLitigationHold/AutoExpandingArchive are EXO-sourced --
                # SkuInventory.psm1 populates them only inside "if ($exoConnected)", so on a
                # -SkipEXO run (or a failed EXO connection) both silently read false for every
                # user, and the outer gate above passes as if the hold/archive risk had been
                # confirmed clear. HasArchiveMailbox is NOT EXO-sourced (mailbox usage report),
                # so it stays reliable either way -- only the hold/auto-expanding-archive state
                # is unverifiable here, not archive presence in general.
                $exoDataVerified = Test-ExoDataVerified -Tenant $tenant -Ctx $ctx
                # Determined-inapplicable is not the same as unmeasured (PR #125 sweep): an
                # account with no Exchange Online mailbox cannot carry an M365 hold at all.
                $holdAnswered120 = Test-HoldQuestionAnswered -Ctx $ctx
                $holdNote120 = if ($holdAnswered120) { Get-NoCloudMailboxHoldNote } else { "" }
                # F2 (final whole-branch review, mirrors 130's $archiveQuestionOpen130): once the
                # recipient sweep has determined this account has no Exchange Online mailbox, no
                # cloud archive applies to it either -- ctx.HasArchiveMailbox on a determined
                # account is at best a stale/leftover value the real Build-UserContext pipeline
                # cannot produce (MailboxSizeMB/EmailTotal evidence forces 'Cloud' before recipient
                # type is ever consulted). Rendering "archive mailbox active" beside $holdNote120's
                # "no ... cloud archive applies to it" would self-contradict, and an inapplicable
                # archive question must not demote Confidence either. Suppressed unconditionally on
                # determination, not only when ctx.HasArchiveMailbox happens to be false.
                $archiveReading120 = Get-ArchiveSizeReading -Ctx $ctx
                # A valid archive reading is selected-mailbox evidence in its own right. It must
                # survive a stale presence flag and a later stage-wide collection failure.
                $hasAnyArchive120 = ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active' -or $archiveReading120.Measured)
                $archiveQuestionOpen120 = $hasAnyArchive120 -and -not $holdAnswered120

                # This scenario replaces only the held Plan 2. A co-held modern EOA may remain
                # beside the proposed Plan 1, but only when real 070 output did not positively
                # claim that exact add-on and enabled-plan provenance proves the component.
                $duplicatePrior120 = @{}
                foreach ($dupTag120 in @('DUPLICATE','DUPLICATE_REVIEW')) {
                    if ($priorResults.ContainsKey($dupTag120)) {
                        $duplicatePrior120[$dupTag120] = $priorResults[$dupTag120]
                    }
                }
                # Assign before filtering: Get-PriorClaimedSkus deliberately preserves a
                # one-element result as a string array.
                $duplicateClaimedSkus120 = Get-PriorClaimedSkus -PriorResults $duplicatePrior120
                $survivingEoa120 = [System.Collections.Generic.List[string]]::new()
                foreach ($eoaSku120 in @($ctx.SkuList | Where-Object { $_ -ieq 'EXCHANGEARCHIVE_ADDON' })) {
                    if ($duplicateClaimedSkus120 -notcontains $eoaSku120) { [void]$survivingEoa120.Add($eoaSku120) }
                }
                $retainedArchive120 = Get-RetainedArchiveEntitlement -Ctx $ctx -Tenant $tenant `
                    -SkuData $tenant.SkuData -RetainedSkus ([string[]]$survivingEoa120.ToArray())
                # EOA alone correctly reports aggregate State=None: it cannot host a mailbox by
                # itself. HasModernEoa is the independent component fact needed beside the new
                # Plan 1; aggregate State/Verified and HasPlan2 are deliberately not used here.
                $hasSurvivingEoa120 = [bool]$retainedArchive120.HasModernEoa
                $archiveCapacityBasis120 = 'NoArchive'
                $archiveCapacityConfirmed120 = $true
                if ($archiveQuestionOpen120) {
                    if ($archiveReading120.Measured -and $archiveReading120.Mb -lt 51200) {
                        $archiveCapacityBasis120 = 'MeasuredNative'
                        $archiveMbDisplay120 = if ($archiveReading120.Mb -gt 0 -and $archiveReading120.Mb -lt 0.01d) { '<0.01 MB' } elseif ([math]::Abs($archiveReading120.Mb - 51200) -lt 1) { 'below 51200 MB' } elseif ([math]::Abs($archiveReading120.Mb - 51200) -lt 1024) { "$([math]::Round($archiveReading120.Mb, 0)) MB" } elseif ($archiveReading120.Mb -ge 1024) { "$([math]::Round($archiveReading120.Mb / 1024, 1)) GB" } else { "$($archiveReading120.Mb.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)) MB" }
                        $archiveNote = ", archive mailbox active and measured at $archiveMbDisplay120 (within the under-50-GB Plan 1 downgrade gate)"
                        $exoConfidence = 'Medium'
                    } elseif ($hasSurvivingEoa120) {
                        $archiveCapacityBasis120 = 'RetainedEoa'
                        $archiveNote = ", archive mailbox active; the enabled Exchange Online Archiving add-on retained beside Plan 1 preserves expanded archive rights"
                        $exoConfidence = 'Medium'
                    } else {
                        $archiveCapacityConfirmed120 = $false
                        $exoConfidence = 'Review'
                        if (-not $archiveReading120.Measured) {
                            $archiveCapacityBasis120 = 'Unmeasured'
                            $archiveNote = ". The active archive size was not measured; retain the current Plan 2 until the archive is measured below the under-50-GB downgrade gate or expanded rights are independently preserved"
                        } elseif ($archiveReading120.Mb -eq 51200) {
                            $archiveCapacityBasis120 = 'Boundary'
                            $archiveNote = ". The archive mailbox is measured at 50 GB and does not meet the under-50-GB Plan 1 downgrade gate; retain the current Plan 2 unless expanded rights are independently preserved"
                        } else {
                            $archiveCapacityBasis120 = 'AboveNative'
                            $archiveMbDisplay120 = if ($archiveReading120.Mb -gt 0 -and $archiveReading120.Mb -lt 0.01d) { '<0.01 MB' } elseif ([math]::Abs($archiveReading120.Mb - 51200) -lt 1) { 'above 51200 MB' } elseif ([math]::Abs($archiveReading120.Mb - 51200) -lt 1024) { "$([math]::Round($archiveReading120.Mb, 0)) MB" } elseif ($archiveReading120.Mb -ge 1024) { "$([math]::Round($archiveReading120.Mb / 1024, 1)) GB" } else { "$($archiveReading120.Mb.ToString('0.##', [System.Globalization.CultureInfo]::InvariantCulture)) MB" }
                            $archiveNote = ". The archive mailbox is measured at $archiveMbDisplay120 and does not fit the under-50-GB Plan 1 downgrade gate; retain the current Plan 2 unless expanded rights are independently preserved"
                        }
                    }
                } else {
                    $archiveNote = if ($holdAnswered120) { "" } else { ", no archive mailbox" }
                    $exoConfidence = 'Medium'
                }

                # Guard (audit finding 37): Exchange Online Plan 1 does NOT include Microsoft
                # Purview DLP (Plan 2 does). Where a policy covers the mailbox, or coverage
                # cannot be shown to be absent, and no other held licence keeps the right, the
                # move is not booked. A confirmed clear mailbox gets an empty note.
                $dlpGate120 = Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus $exoPlan2Held
                $dlpNote = $dlpGate120.Note

                # Guard: Exchange Online Plan 1 is ABSENT from Microsoft's license list for
                # ORGANIZATION-WIDE Purview retention policies (Purview service description:
                # M365 E5/A5/G5/E3/A3/G3, Business Premium, ... O365 E5/A5/G5/E3/A3/G3, and
                # -- for an Exchange-mailbox location -- Exchange Plan 2 and Exchange Online
                # Archiving). A retention-covered mailbox downgraded to Plan 1 keeps its data
                # and its hold, but the seat is then unlicensed for a retention service it
                # still benefits from unless the Archiving add-on is bought alongside Plan 1.
                #
                # This is a LICENSING disclosure, not a data-loss risk -- NO arm's Savings OR
                # Confidence changes in any state; wording only. The helper returns Demote, but
                # this caller deliberately does not act on it: Confidence measures how well the
                # SAVING is evidenced, and that is untouched here (the PR #129 rule -- a note
                # changes what to conclude, not how well it is known). The audit also cannot see
                # WHICH mailboxes a policy covers (ComplianceCollection selects Name/Mode/
                # Enabled/Workload only), so demoting every Plan 2 seat on a narrowly-scoped
                # policy would weaken real findings for an unresolvable question.
                # The helper's gate is LOCATION-SCOPED (enabled + Exchange workload), so a
                # Teams-only or SharePoint-only retention policy correctly says nothing here --
                # those locations ARE licensed on Plan-1-class seats. See the docstring on
                # Helpers.psm1's Get-ExoRetentionLicenseNote for the verbatim Learn quotes.
                #
                # Computed once, before both priced arms; the note is spliced as a
                # sub-expression rather than inlined so the assessment-text ratchet keeps
                # counting these two Text literals at their existing length.
                # Exchange Online Archiving itself is on the retention-policy licence list.
                # When that enabled add-on is proven to survive this exact swap, repeating the
                # Plan-1-only licensing gap would contradict the target described above.
                $retentionInfo120 = if ($hasSurvivingEoa120) {
                    @{ State = 'Covered'; Note = ''; Demote = $false }
                } else { Get-ExoRetentionLicenseNote -Tenant $tenant }

                $rec = [Recommendation]::new()
                $mbSizeLead120 = if ($holdAnswered120) { "assigned;" } else { "assigned but mailbox is $mbDisplay (under 45 GB)," }
                # Single-claimant metadata (cubic PR #165): name the Plan 2 licence this
                # figure is computed from, so 275-StandaloneExoShelfware can test the SKU IT
                # selected instead of deferring on the bare EXO_RIGHTSIZE tag. That mattered
                # for a seat holding standalone Plan 1 AND Plan 2: 275 prices the Plan 1
                # (its own first match) while this card prices the Plan 2, two different
                # licences, and the tag-wide form deleted the Plan 1 finding outright.
                # The stamp is added only after a positive amount is booked. A zero-valued
                # Review is an opportunity to verify, not an explicit claim on the held SKU.
                if (-not $exo2PriceKnown -or -not $exo1PriceKnown) {
                    $priceContext120 = if ($exoDataVerified -or $holdAnswered120) {
                        "$mbSizeLead120 $emailNote$archiveNote.$holdNote120"
                    } else {
                        "assigned; mailbox is $mbDisplay (under 45 GB), $emailNote. Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies before downgrading."
                    }
                    $missingPriceSentence120 = if (-not $exo2PriceKnown -and -not $exo1PriceKnown) {
                        'Prices for the held Plan 2 and the Plan 1 target are not in the current price list.'
                    } elseif (-not $exo2PriceKnown) {
                        'The held Plan 2 price is not in the current price list.'
                    } else {
                        'The Plan 1 target price is not in the current price list.'
                    }
                    $capacityPriceText120 = if ($archiveCapacityConfirmed120) { 'Plan 1 may be a suitable downgrade target.' } else { 'Plan 1 is only a conditional comparison until archive capacity is verified.' }
                    $rec.Text = "Exchange Online Plan 2 $priceContext120 $capacityPriceText120 $missingPriceSentence120 A savings figure cannot be calculated; review the missing price information before quantifying this opportunity.$dlpNote$($retentionInfo120.Note)"
                    $rec.Savings = 0; $exoConfidence = 'Review'
                } else {
                    if (-not $archiveCapacityConfirmed120) {
                        $rec.Text = "Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) $mbSizeLead120 $emailNote$archiveNote. If archive capacity is later confirmed, Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo, 50 GB mailbox) would be $([char]0x20AC)$($exoSavings.ToString('N2', [cultureinfo]::InvariantCulture))/mo cheaper ($([char]0x20AC)$($exoAnnualSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr), but no savings are booked now.$dlpNote$($retentionInfo120.Note)"
                        $rec.Savings = 0
                        $exoConfidence = 'Review'
                    } elseif ($dlpGate120.Blocked -and ($exoDataVerified -or $holdAnswered120)) {
                        $rec.Text = "Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) $mbSizeLead120 $emailNote$archiveNote.$holdNote120 Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo, 50 GB mailbox) would be $([char]0x20AC)$($exoSavings.ToString('N2', [cultureinfo]::InvariantCulture))/mo cheaper ($([char]0x20AC)$($exoAnnualSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr), but no savings are booked now.$dlpNote$($retentionInfo120.Note)"
                        $rec.Savings = 0
                        $exoConfidence = 'Review'
                    } elseif ($exoDataVerified -or $holdAnswered120) {
                        # Coordinator catch (mirrors Task 2's fix in 255's $mbxNote three-way
                        # branch): the determined state must drop the mailbox-size clause
                        # UNCONDITIONALLY, not only when $mbSizeMB happens to be null. The
                        # determination itself is the reason the clause is inapplicable -- whether
                        # the report carried a real 2 GB, a stale 0 MB, or anything else for an
                        # account the sweep says has no cloud mailbox, rendering it as a measured
                        # fact contradicts the very next sentence ($holdNote120). $mbDisplay itself
                        # is untouched -- the hedge branch below still needs it unconditionally.
                        $rec.Text = "Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) $mbSizeLead120 $emailNote$archiveNote.$holdNote120 Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo, 50 GB mailbox) may suffice -- potential savings: $([char]0x20AC)$($exoSavings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($exoAnnualSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$dlpNote$($retentionInfo120.Note)"
                        $rec.Savings = $exoAnnualSavings
                    } else {
                        # RC2 (finding #43): litigation hold and auto-expanding archive state could
                        # not be checked this run (EXO was never connected) -- the premise "no hold,
                        # no auto-expanding archive" is unconfirmed, not just uncertain-but-safe, so
                        # Savings stays 0 rather than asserting the delta as a confirmed figure. The
                        # euro amount stays in prose as a conditional, matching the house pattern for
                        # a genuinely unverifiable blocker (e.g. 215-WindowsLicenseWaste's RC1 fix).
                        $rec.Text = "Exchange Online Plan 2 ($([char]0x20AC)$($exo2Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo) assigned; mailbox is $mbDisplay (under 45 GB), $emailNote. Hold and archive state could not be verified this run (Exchange Online mailbox data is not available for this account) -- confirm no hold, retention policy or active archive applies before downgrading. If clear, Plan 1 ($([char]0x20AC)$($exo1Price.ToString('N2', [cultureinfo]::InvariantCulture))/mo, 50 GB mailbox) would free approximately $([char]0x20AC)$($exoSavings.ToString('N2', [cultureinfo]::InvariantCulture))/mo ($([char]0x20AC)$($exoAnnualSavings.ToString('N2', [cultureinfo]::InvariantCulture))/yr).$dlpNote$($retentionInfo120.Note)"
                        $rec.Savings = 0
                        $exoConfidence = 'Review'
                    }
                }
                if ($rec.Savings -gt 0) {
                    $rec.Metadata['ExchangeTargetSkus'] = if ($archiveCapacityBasis120 -eq 'RetainedEoa') { [string[]]@('EXCHANGESTANDARD','EXCHANGEARCHIVE_ADDON') } else { [string[]]@('EXCHANGESTANDARD') }
                    $rec.Metadata['ArchiveCapacityBasis'] = $archiveCapacityBasis120
                }
                if ($rec.Savings -gt 0) { $rec.Metadata.FlaggedSkus = [string[]]$exoPlan2Held }
                # A move the DLP right blocks is no work for a remediation package, whatever else
                # also holds it at zero.
                if ($dlpGate120.Blocked) { $rec.Metadata['RemediationIneligible'] = $true; $exoConfidence = 'Review' }
                $rec.Confidence = $exoConfidence; $rec.Tier = 2
                return $rec
            }
        } else {
            # Data-absent fallback: review recommendation
            $dlpGate120 = Get-LoaExchangeDlpGate -Ctx $ctx -Tenant $tenant -PriorResults $priorResults -RemovedSkus $exoPlan2Held
            $rec = [Recommendation]::new()
            $rec.Tag = 'EXO_RIGHTSIZE'
            $rec.Text = "Exchange Online Plan 2 assigned but mailbox size and/or activity data is missing from reports. Review size and hold requirements before considering a downgrade to Plan 1.$($dlpGate120.Note)"
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
            if ($dlpGate120.Blocked) { $rec.Metadata['RemediationIneligible'] = $true }
            return $rec
        }

        return $null
    }
}
