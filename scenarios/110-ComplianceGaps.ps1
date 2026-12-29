# 110-ComplianceGaps.ps1 - CA/MDO/PIM licensing compliance gaps
# Source: M365-LOA.ps1 lines 4486-4535
@{
    Tag = 'COMPLIANCE_GAP'; Category = 'Compliance Gap'; Tier = 3; Confidence = 'High'; Priority = 110
    DependsOn = @()
    ReviewEvidence = $true
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant, [hashtable]$ReviewFacts)
        $protectSignIn = ($ctx.IsAdmin -and -not $ctx.IsLowPrivAdmin) -or
            (Test-LoaAdminStatusUnresolved -Ctx $ctx -HighPrivilegeOnly)
        $protectionAdvice = 'Consider covering the licensing gap while keeping existing sign-in protection in place.'
        $mailProtectionAdvice = 'Consider how to maintain existing mail protection while resolving the licensing gap.'
        # Batch 3 Item 1: shared name-list formatter -- 1-3 names inline after a colon,
        # 4+ shows the first three plus an ellipsis (the count itself is already in the
        # sentence).
        #
        # PR-A (G2) introduced this colon form for the three PIM ROLE call sites below,
        # which were rendering "N role(s) (A, B)" -- an ungrammatical count-1 case wrapped
        # in a redundant nested paren (the outer PIM sentence already supplies its own
        # parens). Task F (2026-08-28) then moved the CA POLICY call sites -- the only
        # users of the old parenthesised form -- onto Helpers' Format-PolicyNameBulletSentences,
        # so that branch and its -AsColonList switch are gone rather than left as dead code.
        # PIM roles deliberately stay on this form: they are a short parenthetical inside
        # one sentence, not the run-on list the owner flagged.
        function Format-PolicyNameList {
            param([string[]]$Names)
            if (-not $Names -or $Names.Count -eq 0) { return "" }
            if ($Names.Count -le 3) { return ": $($Names -join ', ')" }
            return ": $($Names[0..2] -join ', '), ..."
        }
        if ($ctx.IsRoomOrEquipment) { return $null }
        if ($ctx.IsPhoneResource) { return $null }
        # Skip disabled licensed accounts (handled by 010-DisabledAccount); keep unlicensed
        # users because CA/MDO policy coverage on unlicensed users is a compliance gap
        if (-not $ctx.IsAccountEnabled -and $ctx.IsLicensed) { return $null }
        # Device-managed accounts: 028-DeviceAccount's DEVICE_ACCOUNT card speaks to the
        # policy scope. It names scope exclusion after an administrator's security review,
        # or the licence the account needs if it stays in scope. This scenario books no
        # compliance cost for such an account, because exclusion is the typical path.
        if ($priorResults.ContainsKey('DEVICE_ACCOUNT')) { return $null }

        # Unlicensed regular users still get assessed for compliance gaps -- the customer
        # needs to know if an unlicensed user is in CA/MDO/PIM scope (informational, savings=0)
        # Unlicensed shared mailboxes get a distinct category so customers see the mailbox context
        # Unlicensed CA on a regular account must not win primary 'Compliance Gap' --
        # the reference tenant 20260901_104006 had 85 of 97 Compliance Gap primaries with no licence,
        # so the category read as a P1-buy backlog. Shared-mailbox unlicensed stays on
        # its own category. MDO-only unlicensed stays Compliance Gap (mail still flows).
        # RISK_CA is the same buy-P2-for-a-license-less-account trap as CA/P1.
        $categoryFor = {
            param([string]$tag)
            if ($ctx.IsSharedMailbox -and -not $ctx.IsLicensed) { return 'Shared Mailbox Compliance' }
            if (-not $ctx.IsLicensed -and $tag -in @('CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE')) { return 'Unlicensed CA Scope' }
            return 'Compliance Gap'
        }

        $results = [System.Collections.Generic.List[Recommendation]]::new()
        $hasEntraP1 = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM") -or $ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2"))
        # WHO HOLDS THE ENTRA ID P1 (owner ruling 2026-11-21, rooms follow-up 2). $hasEntraP1 reads the set of the whole account, which holds the plans of every held licence, a Teams
        # Rooms licence included: Teams Rooms Pro's row names Entra ID P1, so a person holding it beside a mailbox plan read as having P1 and got no card. A Teams Rooms licence is a
        # DEVICE licence, and on an account that is not a room device it is not evidence that a PERSON holds P1; Helpers' Get-LoaPersonalEffectiveSkuSet is the reading without it. The
        # Conditional Access test below therefore has three states for an account in CA scope:
        #   1. a licence that covers the person supplies P1 or P2 -> no gap, as always;
        #   2. no licence on the account supplies it -> the gap card, unchanged;
        #   3. only a Teams Rooms licence supplies it -> a Teams Rooms licence is a DEVICE licence, so whom that Entra ID P1 covers depends on whether the account is a room device. Where the audit
        #      KNOWS it is not ($deviceKnown110 below) the account has state 2's gap and gets state 2's card, with one sentence naming the Rooms licence; where it cannot tell, the card is emitted
        #      under the tag state 2 would give it, at Review, with the Entra ID P1 amount WITHHELD (ComplianceCost carries no P1 figure -- on the combined card the MDO part stays -- and the
        #      figure appears only in conditional prose).
        # A room device never gets here (the exit at the top). No Teams Rooms row names Entra ID P2, Governance, the Suite or Defender for Office 365 (pinned against the catalogue in
        # tests/RoomsFollowupsGapsAndPlan.Tests.ps1), so the PIM, risk-based and MDO predicates below keep reading the account's own set.
        $personalSet110 = Get-LoaPersonalEffectiveSkuSet -Ctx $ctx -Tenant $tenant
        $personHasEntraP1 = ($personalSet110.Contains("AAD_PREMIUM") -or $personalSet110.Contains("AAD_PREMIUM_P2"))
        # The held Teams Rooms licences that carry the P1 live on this account (each licence's own plans: Get-LoaLicenseEffectiveSet when the inventory says which plans are off on it,
        # else its whole row, which is what remains when nothing is switched off), for the card's sentence. Read only in state 3, where the account's set has P1 and the person's has not.
        $roomsP1Skus110 = @()
        if ($hasEntraP1 -and -not $personHasEntraP1) {
            $skuData110 = if ($tenant) { $tenant.SkuData } else { $null }
            $rows110 = if ($skuData110 -is [System.Collections.IDictionary] -and $skuData110.Contains('SuiteIncludes')) { $skuData110['SuiteIncludes'] } else { $null }
            $roomsP1Skus110 = @($ctx.SkuList | Where-Object { Test-SkuIsTeamsRoomsLicense -Sku $_ } | Select-Object -Unique | Where-Object {
                    $slice110 = if ($tenant) { Get-LoaLicenseEffectiveSet -Ctx $ctx -Tenant $tenant -Sku $_ -SkuData $skuData110 } else { $null }
                    if ($null -eq $slice110) { $slice110 = Get-LoaEffectiveSkuSet -SkuList @($_) -SuiteIncludes $rows110 }
                    $slice110.Contains("AAD_PREMIUM") -or $slice110.Contains("AAD_PREMIUM_P2")
                })
        }
        # PIM licensing (learn.microsoft.com/entra/id-governance/licensing-fundamentals#privileged-identity-management):
        # requires Entra ID P2 OR Entra ID Governance OR Entra Suite (Governance and Suite both include PIM).
        $hasPimEntitlement = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or $ctx.EffectiveSkuSet.Contains("ENTRA_ID_GOVERNANCE") -or $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        # Identity Protection / risk-based CA licensing (learn.microsoft.com/entra/id-protection/overview-identity-protection#license-requirements):
        # requires Entra ID P2 OR Entra Suite ONLY -- Entra ID Governance does NOT include Identity Protection.
        $hasIdProtection = ($ctx.EffectiveSkuSet.Contains("AAD_PREMIUM_P2") -or $ctx.EffectiveSkuSet.Contains("ENTRA_SUITE"))
        $hasDefenderForO365 = ($ctx.EffectiveSkuSet.Contains("ATP_ENTERPRISE") -or $ctx.EffectiveSkuSet.Contains("THREAT_INTELLIGENCE") -or $ctx.EffectiveSkuSet.Contains("MDO_P1_FLW") -or $ctx.EffectiveSkuSet.Contains("MDO_P2_FLW"))

        # PIM without P2/Governance/Suite
        if (($ctx.PimEligibleRoles -or $ctx.PimActiveRoles) -and -not $hasPimEntitlement) {
            $p2Cost = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $p2Annual = [math]::Round($p2Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'PIM_COMPLIANCE'; $rec.Category = & $categoryFor 'PIM_COMPLIANCE'
            $pimEligRoles = @($ctx.PimEligibleRoles -split ';\s*' | Where-Object { $_.Trim() })
            $pimActRoles  = @($ctx.PimActiveRoles  -split ';\s*' | Where-Object { $_.Trim() })
            $pimEligCount = $pimEligRoles.Count
            $pimActCount  = $pimActRoles.Count
            # PR-A (G2): count-1 pluralization + drop the nested-parens double-wrap. The
            # both-lists branch keeps the two halves separated by "; " (not ", ") so a reader
            # can tell an eligible count from an active count instead of reading one run-on
            # count list -- each half still caps at 3 names via Format-PolicyNameList's
            # existing, unchanged cap (which since Task F serves these PIM role lists only;
            # the CA branches further down bullet their policy names one per sentence).
            $pimDetail = if ($pimEligCount -gt 0 -and $pimActCount -gt 0) {
                $pimEligPhrase = "eligible for $(Get-LoaCountPhrase -Count $pimEligCount -Singular 'role')$(Format-PolicyNameList -Names $pimEligRoles)"
                $pimActPhrase  = "$(Get-LoaCountPhrase -Count $pimActCount -Singular 'active role')$(Format-PolicyNameList -Names $pimActRoles)"
                "$pimEligPhrase; $pimActPhrase"
            } elseif ($pimEligCount -gt 0) {
                "eligible for $(Get-LoaCountPhrase -Count $pimEligCount -Singular 'role')$(Format-PolicyNameList -Names $pimEligRoles)"
            } else {
                "$(Get-LoaCountPhrase -Count $pimActCount -Singular 'active role')$(Format-PolicyNameList -Names $pimActRoles)"
            }
            $rec.Text = "PIM role assignments detected ($pimDetail) but the account has no Entra ID P2, Entra ID Governance, or Entra Suite entitlement. PIM requires Entra ID P2 or Entra ID Governance (standalone P2: $([char]0x20AC)$($p2Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($p2Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr, or included in M365 E5). Review whether assigning Entra ID P2 (or Entra ID Governance) or removing the PIM-eligible assignment is appropriate. P2 also covers Conditional Access (P1) requirements."
            $rec.ComplianceCost = $p2Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        # C2: Risk-based CA without P2/Suite (Identity Protection requires P2 or Suite -- NOT Governance)
        # Only fire for scoped risk policies (not tenant-wide) to avoid noise
        $scopeView = Get-LoaCaEvidenceView $ctx
        if ($ctx.IsAccountEnabled -and $ctx.MatchedScopedRiskPolicy -and $ctx.RiskPolicies -and -not $hasIdProtection) {
            # NOTE: do NOT suppress this on "PIM already recommends P2" -- PIM_COMPLIANCE's
            # own remediation text offers Entra ID Governance as an equally valid alternative
            # to P2, and Governance does not cover Identity Protection. Suppressing here would
            # silently drop the CA/Identity-Protection gap for a customer who follows the PIM
            # rec down the Governance-only path.
            $p2Cost = Get-SkuMonthlyPrice "AAD_PREMIUM_P2"
            $p2Annual = [math]::Round($p2Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'RISK_CA_COMPLIANCE'; $rec.Category = & $categoryFor 'RISK_CA_COMPLIANCE'
            # PR S6: the headline carries the COUNT (bounded whatever the tenant's policy
            # names look like) and the names get their own sentence. Task F (2026-08-28)
            # replaced S6's single packed name sentence with the shared bullet formatter:
            # this branch names the SAME kind of data as the CA_COMPLIANCE branch below
            # (Conditional Access policy names off a ';'-joined UserContext field) and had
            # the same run-on symptom, so rendering the two differently on adjacent cards
            # would be a visible inconsistency. Both bounds S6 added survive: no name is
            # ever truncated, and past the cap the remainder is disclosed as a COUNT.
            $riskNames = @($scopeView.Risk.Labels -split ';\s*' | Where-Object { $_.Trim() })
            $riskWord  = if ($riskNames.Count -eq 1) { 'policy' } else { 'policies' }
            $riskNameSentence = Format-PolicyNameBulletSentences -Names $riskNames -PolicyKind 'risk-based CA'
            $rec.Text = "Targeted by $($riskNames.Count) risk-based Conditional Access $riskWord but has no Entra ID P2 entitlement. ${riskNameSentence}Identity Protection requires Entra ID P2 ($([char]0x20AC)$($p2Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo standalone, or included in M365 E5); Entra ID Governance alone does not include it. $(if ($protectSignIn) { $protectionAdvice } else { 'Review whether assigning Entra ID P2 or excluding this user from the risk-based CA policy is the appropriate action.' })"
            $rec.ComplianceCost = $p2Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        # CA gap (P1) + MDO gap
        $b2bGuestsCovered = if ($tenant -and $tenant.ContainsKey('B2bGuestsCovered')) { $tenant.B2bGuestsCovered } else { $false }
        $guestCoveredByRatio = ($ctx.IsGuest -and $b2bGuestsCovered)
        # NOTE: PIM needing P2 is NOT used to suppress the CA gap here -- see the C2 comment
        # above. PIM_COMPLIANCE's remediation may resolve via Governance alone, which does not
        # cover Conditional Access, so a PIM gap can't be assumed to bring CA coverage with it.
        # P2 is a superset of P1 -- if RISK_CA_COMPLIANCE recommends P2, the customer
        # gets CA coverage for free. Charging P1 again on top is double-counting.
        $riskCaAlreadyNeedsP2 = ($ctx.MatchedScopedRiskPolicy -and $ctx.RiskPolicies -and -not $hasIdProtection)
        $_hasCaGap = ($ctx.CaPolicies -and -not $hasEntraP1 -and -not $guestCoveredByRatio -and -not $riskCaAlreadyNeedsP2)
        # Sign-in blocked: Conditional Access never evaluates, so a CA (or combined CA+MDO)
        # finding is noise -- Entra P1 cannot be enforced. MDO still filters inbound mail
        # on a disabled mailbox and stays. Disabled+licensed is already skipped at the
        # top of Evaluate; this closes the disabled+unlicensed hole (planting.results).
        if (-not $ctx.IsAccountEnabled) { $_hasCaGap = $false }
        # State 3: every other term of the CA gap holds, the account's set has P1 and the person's has not, and a held Teams Rooms licence really carries it live (the last term keeps
        # a hand-built context whose set was written apart from its SkuList out of state 3). Exclusive with the state-2 test above, which needs the account's set WITHOUT P1. It carries no
        # sign-in-blocked term of its own: a licensed account whose sign-in is blocked has left at the top of Evaluate, and state 3 needs a held licence.
        $_hasCaRoomsOnly = ($ctx.CaPolicies -and $hasEntraP1 -and -not $personHasEntraP1 -and $roomsP1Skus110.Count -gt 0 -and -not $guestCoveredByRatio -and -not $riskCaAlreadyNeedsP2)
        # CAN THE AUDIT TELL A ROOM DEVICE FROM THIS ACCOUNT? (owner ruling 2026-11-22, and the review finding on the first draft of this predicate.) State 3 is the account whose only Entra ID P1
        # comes with a Teams Rooms licence, and a Teams Rooms licence is a DEVICE licence: its P1 covers a room device's sign-ins and nobody else's. The ruling prices the gap of an account the audit
        # KNOWS to be a person's or a shared mailbox exactly as the same account without the licence, and keeps the Review card where the audit cannot establish whom the policy protects. The audit
        # establishes it one way: ctx.MailboxType is filled only by the Exchange Online mailbox sweep, so a value there means Exchange was connected and the sweep returned this account with a mailbox
        # type, and IsRoomOrEquipment is derived from that same field, so for a room it is already true and the scenario has left at the top. Where the type was read and the account is no room, a
        # Rooms licence alone is no reason to withhold anything: the account has the same Conditional Access gap as the same account without the licence and gets that gap's card (state 2's: tag,
        # tier, confidence, ComplianceCost and Priority), plus one sentence naming the Rooms licence.
        # NO MAILBOX OBJECT ESTABLISHES NOTHING, and that is the one reading this predicate does not make. The catalogue row of Teams Rooms Pro names no Exchange plan, so holding that licence gives an
        # account no mailbox, and a missing mailbox object does not separate a device account from a person's; Helpers' Get-LoaMailboxLocation also says 'None' for a Microsoft 365 Group's mailbox, for a
        # recipient that is not a mailbox, and for an account with no record at all once the recipient sweep loaded. So a 'None' names no beneficiary. Everywhere the mailbox type was not read,
        # IsRoomOrEquipment is false for want of evidence, not for lack of a room: a run without Exchange (-SkipEXO, a failed connection, an empty sweep), an account the sweep did not return, an account
        # with no mailbox object, and a mailbox the recipient sweep places on-premises (a hybrid room mailbox reaches Exchange Online as a MailUser, which Get-LoaMailboxLocation records as not separable
        # from a person's). There the card stays the Review card of state 3 -- P1 withheld, ComplianceCost 0, Priority 282 -- as it was before the 2026-11-22 ruling.
        $deviceKnown110 = [bool](("$($ctx.MailboxType)").Trim())
        $_hasCaReview = ($_hasCaRoomsOnly -and -not $deviceKnown110)
        # The known case takes state 2's branches below. It needs no sign-in-blocked term of its own, for the reason state 3 has none: it needs a held licence, and a licensed account whose sign-in is blocked has left at the top.
        if ($_hasCaRoomsOnly -and $deviceKnown110) { $_hasCaGap = $true }

        # C3: Suppress MDO gap when shared mailbox scenarios (010/020) already handled MDO
        # guidance. SHARED_MAILBOX_RETAIN (DR-016/D3) keeps the pre-split suppression
        # behavior byte-identical: these branches emitted SHARED_MAILBOX before the tag
        # split, so the MDO gap was already suppressed for them; revisiting whether
        # retain-only mailboxes should get their own MDO_COMPLIANCE card is a tracked
        # follow-up, not this PR.
        $sharedMbxMdoHandled = ($ctx.IsSharedMailbox -and (
            $priorResults.ContainsKey('DISABLED_ACCOUNT') -or
            $priorResults.ContainsKey('SHARED_MAILBOX') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_HOLD') -or
            $priorResults.ContainsKey('SHARED_MAILBOX_RETAIN') -or
            $priorResults.ContainsKey('DISABLED_SHARED_MAILBOX')))
        # B2B guests don't have a home-tenant mailbox; the DomainScope:*.onmicrosoft.com
        # fallback in MdoPolicyCoverage matches their synthetic #ext#@onmicrosoft.com UPN
        # but represents nothing to protect. Exclude guests from MDO-gap assessment.
        $_hasMdoGap = ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage -and -not $hasDefenderForO365 -and $ctx.MdoSharedDomainOk -and -not $sharedMbxMdoHandled -and -not $ctx.IsGuest)

        # Batch 3 Item 1: the joined strings already carry the names -- render them.
        # MDO names use the customer-friendly MdoPolicySummary TYPES (", "-joined,
        # precedent: 285-PurviewUnderutilized.ps1:118), filtered of BuiltInProtection
        # consistently with the RC6 ord-40 count exclusion.
        $caNames  = @($scopeView.General.Labels -split ';\s*' | Where-Object { $_ })
        $mdoSummaryItems = @($ctx.MdoPolicySummary -split ',\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' -and $_ -ne 'Built-in Protection' })
        $mdoSummaryNote = if ($mdoSummaryItems.Count -gt 0) { " (policy types: $($mdoSummaryItems -join ', '))" } else { "" }
        # Task F (owner request 2026-08-28): the CA policy NAMES no longer ride inside the
        # headline sentence as a parenthesised list. On a tenant with six CA policies that
        # produced one ~60-word bullet, because both dashboards bullet a body ONE BULLET PER
        # SENTENCE -- so the only way to get bullets is to make each policy its own sentence.
        # The COUNT stays in the headline; the names follow it, spliced immediately after
        # that sentence's terminal period and BEFORE the requirement/cost sentences, so the
        # rest of each card's sentence order (and its money behaviour) is untouched.
        # The MDO "(policy types: ...)" parenthetical deliberately STAYS inline: it is a
        # short fixed vocabulary (Safe Links, Safe Attachments, Anti-Phish), not the
        # data-driven run-on the owner flagged.
        $caNameSentences = Format-PolicyNameBulletSentences -Names $caNames -PolicyKind 'CA'
        # A gap card for an account whose only Entra ID P1 comes with a Teams Rooms licence says where that P1 comes from and whom it covers, in one sentence between the policy names and the requirement.
        # Empty for every other gap card, which therefore reads as it always did.
        $roomsClause110 = ''
        if ($_hasCaGap -and $_hasCaRoomsOnly) {
            $roomsClause110 = "The only Entra ID P1 on the account comes with Teams Rooms licensing ($(Format-LicenseNameList -Skus $roomsP1Skus110)), which covers the room device and not this account. "
        }

        if ($_hasCaGap -and $_hasMdoGap) {
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $combinedAnnual = [math]::Round($p1Annual + $mdoP1Annual, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_MDO_COMBINED'; $rec.Category = & $categoryFor 'CA_MDO_COMBINED'
            $caCount = $scopeView.General.Count
            # RC6 ord 40: BuiltInProtection is Microsoft's free, automatic preset applied to
            # every mailbox -- it creates no MDO P1 licensing requirement, so it must not
            # inflate the count used to justify buying the add-on (mirrors the exclusion
            # already applied at :134 and in 010/028/030/040/135/271).
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
            $rec.Text = "User is targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) and $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })$mdoSummaryNote but has no Entra ID P1 or MDO P1 entitlement. ${caNameSentences}${roomsClause110}Entra ID P1 ($([char]0x20AC)$($p1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) and MDO P1 ($([char]0x20AC)$($mdoP1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) are required -- combined compliance cost: $([char]0x20AC)$($combinedAnnual.ToString('N2', [cultureinfo]::InvariantCulture))/yr. $(if ($protectSignIn) { $protectionAdvice } else { 'Review whether assigning the required licenses or excluding this user from policy scope is the appropriate action.' })$($ctx.MdoUpnNote)"
            $rec.ComplianceCost = $combinedAnnual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasCaGap) {
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_COMPLIANCE'; $rec.Category = & $categoryFor 'CA_COMPLIANCE'
            $caCount = $scopeView.General.Count
            $rec.Text = "User is targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) but has no Entra ID P1 entitlement. ${caNameSentences}${roomsClause110}Conditional Access requires Entra ID P1 ($([char]0x20AC)$($p1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($p1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr). $(if ($protectSignIn) { $protectionAdvice } else { 'Review whether assigning Entra ID P1 or excluding this user from the CA policies is the appropriate action.' })"
            $rec.ComplianceCost = $p1Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasCaReview -and $_hasMdoGap) {
            # STATE 3, combined (see the note at $personalSet110): the MDO half is what it always was and keeps its price; the Entra ID P1 half is withheld. The card is at Review
            # as a whole and its cost is the MDO annual figure alone, so the state-2 combined figure less the P1 annual figure is exactly what it carries.
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $roomsNames110 = Format-LicenseNameList -Skus $roomsP1Skus110
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_MDO_COMBINED'; $rec.Category = & $categoryFor 'CA_MDO_COMBINED'
            $caCount = $scopeView.General.Count
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
            $rec.Text = "User is targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }) and $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })$mdoSummaryNote but has no MDO P1 entitlement. ${caNameSentences}The only Entra ID P1 on the account comes with Teams Rooms licensing ($roomsNames110), so it can cover sign-ins of the room device but is not counted as a person's entitlement. MDO P1 ($([char]0x20AC)$($mdoP1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo) is required -- compliance cost: $([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr. Consider confirming whether a person uses this account -- if so, a user license with Entra ID P1 (about $([char]0x20AC)$($p1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($p1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) may be needed and is not counted here. $(if ($protectSignIn) { $protectionAdvice } else { 'Review whether assigning MDO P1 or excluding this user from policy scope is the appropriate action.' })$($ctx.MdoUpnNote)"
            $rec.ComplianceCost = $mdoP1Annual; $rec.Confidence = 'Review'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasCaReview) {
            # STATE 3 (see the note at $personalSet110): the Entra ID P1 amount is withheld, the card is a review and the figure sits in conditional prose.
            $p1Cost = Get-SkuMonthlyPrice "AAD_PREMIUM"; $p1Annual = [math]::Round($p1Cost * 12, 2)
            $roomsNames110 = Format-LicenseNameList -Skus $roomsP1Skus110
            $rec = [Recommendation]::new()
            $rec.Tag = 'CA_COMPLIANCE'; $rec.Category = & $categoryFor 'CA_COMPLIANCE'
            $caCount = $scopeView.General.Count
            $rec.Text = "User is targeted by $caCount Conditional Access $(if ($caCount -eq 1) { 'policy' } else { 'policies' }). ${caNameSentences}The only Entra ID P1 on the account comes with Teams Rooms licensing ($roomsNames110), so it can cover sign-ins of the room device but is not counted as a person's entitlement. Consider confirming whether a person uses this account -- if so, a user license with Entra ID P1 (about $([char]0x20AC)$($p1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($p1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) may be needed and is not counted here."
            # Priority 282 on the rec, the informational band after 281-OverlappingLicense (150-CloudPcUtilization's DATA_GAP card is the precedent): this card books no saving and no
            # compliance cost, so it must not win the row's primary category (and with it the row's tier) over a card that books money. The combined card above keeps the scenario's
            # priority: it carries the Defender for Office 365 cost, as the MDO-only card it replaces did.
            $rec.Priority = 282
            $rec.ComplianceCost = 0; $rec.Confidence = 'Review'; $rec.Tier = 3
            $results.Add($rec)
        } elseif ($_hasMdoGap) {
            $mdoP1Cost = Get-SkuMonthlyPrice "ATP_ENTERPRISE"; $mdoP1Annual = [math]::Round($mdoP1Cost * 12, 2)
            $rec = [Recommendation]::new()
            $rec.Tag = 'MDO_COMPLIANCE'; $rec.Category = & $categoryFor 'MDO_COMPLIANCE'
            # RC6 ord 40: see the CA_MDO_COMBINED branch above -- BuiltInProtection excluded.
            $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
            $mailAdvice = if ($protectSignIn) { $mailProtectionAdvice } else { 'Review whether assigning MDO P1 or excluding this mailbox from policy scope is the appropriate action.' }
            $rec.Text = "Mailbox is covered by $mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })$mdoSummaryNote but has no MDO P1 entitlement. MDO P1 is required ($([char]0x20AC)$($mdoP1Cost.ToString('N2', [cultureinfo]::InvariantCulture))/mo, $([char]0x20AC)$($mdoP1Annual.ToString('N2', [cultureinfo]::InvariantCulture))/yr) -- note that M365 E3/E5, Office 365 E3/E5, and Business Premium already include MDO P1 (the E3 suites as of Microsoft's summer 2026 packaging update). $mailAdvice$($ctx.MdoUpnNote)"
            $rec.ComplianceCost = $mdoP1Annual; $rec.Confidence = 'High'; $rec.Tier = 3
            $results.Add($rec)
        }

        if ($results.Count -eq 0) { return $null }

        # AN UNENTITLED MAILBOX IS THE BIGGER FINDING, and buying MDO for it is not the
        # action. Live case (the reference tenant 20260901_172423): two M365_F1_COMM accounts hold a real
        # cloud mailbox -- Exchange reports UserMailbox / Cloud / 3.8 MB and 14.2 MB, and
        # they are genuinely in MDO policy scope, so the MDO sentence is NOT false and is
        # deliberately left standing. But M365_F1_COMM carries ExchangeTier 'None' and no
        # EXCHANGE* token at all: the licence entitles NO mailbox. The card named only the
        # smallest consequence ('assign MDO P1, EUR 20.76') while the mailbox's own
        # existence is unlicensed -- so the reader was being asked to pay to protect a
        # mailbox that the licence does not cover.
        #
        # ComplianceCost is zeroed for the same reason B1 zeroes it for unlicensed users
        # (below): pricing an add-on is not a realistic remedy when the underlying object
        # should not be there. The CARD STAYS -- the policy scope is real today -- and the
        # sentence is APPENDED, never a rewrite, so PIM/CA text is untouched.
        #
        # UNKNOWN IS NOT A 'NO'. Test-SkuGrantsMailbox is mailbox-assumed only where token
        # evidence EXISTS -- a spelling the catalogue has never seen carries no tokens and
        # so comes back $false, which is absence of evidence, not evidence of absence. This
        # accuses an account of holding an unlicensed mailbox, so it must fire only on a
        # DETERMINED answer: every held licence needs a catalogue entry that positively
        # says no mailbox. One unrecognised spelling in the stack and the claim stands down.
        # (My own guard test caught this: SOME_UNKNOWN_SKU_SPELLING produced the accusation.)
        $mbxSkuData110 = if ($tenant) { $tenant.SkuData } else { $null }
        $mbxCaps110 = if ($mbxSkuData110) { $mbxSkuData110.PlanCapabilities } else { $null }
        $mbxSuites110 = if ($mbxSkuData110) { $mbxSkuData110.SuiteIncludes } else { $null }
        # The knownness probe must resolve aliases exactly as Test-SkuGrantsMailbox does
        # (Helpers' Get-PlanCapabilities hops PlanCapabilityAliases first), or a held alias
        # whose data lives only under its canonical reads as "unknown" and silently suppresses
        # the disclosure. CodeRabbit #241 rated this Major; a local reviewer had rated the same
        # observation a low-confidence hunch on the grounds that PR #181's drift guard gives
        # essentially every alias its own SuiteIncludes row. Measured against the real
        # catalogue, TWO spellings reach it -- and they are the two documented exceptions to
        # that very guard: M365_E5_SUITE_COMPONENTS (the rowless component SKU on the
        # allowlist) and SMB_BUSINESS (excused by predicate, its canonical O365_BUSINESS being
        # rowless too). SMB_BUSINESS is Microsoft 365 Apps for business, which grants NO
        # mailbox -- exactly the population this finding is for, so the gap was suppressing a
        # real finding on a real product, not a theoretical one.
        $mbxKnown110 = $true
        foreach ($s110 in @($ctx.SkuList)) {
            $canon110 = Resolve-SkuCanonicalBase -Sku $s110 -SkuData $mbxSkuData110
            $known110 = $false
            foreach ($probe110 in @($s110, $canon110)) {
                if ([string]::IsNullOrWhiteSpace([string]$probe110)) { continue }
                $capKnown = ($null -ne $mbxCaps110 -and $mbxCaps110.ContainsKey($probe110) -and
                             $null -ne $mbxCaps110[$probe110].ExchangeTier)
                $rowKnown = ($null -ne $mbxSuites110 -and $mbxSuites110.ContainsKey($probe110))
                if ($capKnown -or $rowKnown) { $known110 = $true; break }
            }
            if (-not $known110) { $mbxKnown110 = $false; break }
        }
        $heldGrants110 = @($ctx.SkuList | ForEach-Object { Test-SkuGrantsMailbox -Sku $_ -SkuData $mbxSkuData110 })
        $mailboxUnentitled110 = ($ctx.IsLicensed -and $ctx.MailboxType -eq 'UserMailbox' -and $mbxKnown110 -and
            $heldGrants110.Count -gt 0 -and -not ($heldGrants110 -contains $true))
        if ($mailboxUnentitled110) {
            $mbxNames110 = ($ctx.SkuList | ForEach-Object { Resolve-SkuFriendlyName $_ }) -join '; '
            foreach ($r in $results) {
                if ($r.Tag -notin @('MDO_COMPLIANCE','CA_MDO_COMBINED')) { continue }
                if ($tenant -and $tenant['IncludeAssessmentText']) { $r.Metadata.Presentation = @{ MailboxUnlicensed=$true } }
                $r.ComplianceCost = 0
                $r.Confidence = 'Review'
                $r.Text += " NOTE: this account has an Exchange Online mailbox, but the license it holds ($mbxNames110) entitles no mailbox. The mailbox itself is therefore unlicensed. Buying Defender for Office 365 would pay to protect an object the license does not cover. Review whether this mailbox should be licensed for Exchange Online or removed, since the license held today does not cover it."
            }
        }

        # B1: For unlicensed users, the realistic remediation is to exclude them from
        # the policy scope, not buy them P1/MDO P1 add-ons. Zero out the ComplianceCost
        # for every fired rec (a license-less account shouldn't carry a compliance cost
        # figure regardless of which gap fired). The exclusion-focused text rewrite,
        # however, is built ONLY from CA/MDO scope counts -- it must NOT overwrite
        # PIM_COMPLIANCE / RISK_CA_COMPLIANCE text, or a PIM-only unlicensed user gets
        # a malformed "in scope of ." sentence with the PIM context lost entirely.
        if (-not $ctx.IsLicensed) {
            $caMdoTags = @('CA_COMPLIANCE', 'MDO_COMPLIANCE', 'CA_MDO_COMBINED')
            foreach ($r in $results) {
                $r.ComplianceCost = 0
                # PIM is emitted first at Priority 110. Get-WinningRecommendation is
                # lowest-Priority, then first-encountered -- without this, unlicensed
                # PIM+CA keeps primary Compliance Gap and lands on the P1-buy tile.
                if ($r.Category -eq 'Unlicensed CA Scope') { $r.Priority = 109 }
                if ($r.Tag -eq 'RISK_CA_COMPLIANCE') {
                    $riskNamesU = @($scopeView.Risk.Labels -split ';\s*' | Where-Object { $_.Trim() })
                    $riskWordU  = if ($riskNamesU.Count -eq 1) { 'policy' } else { 'policies' }
                    $riskSentU  = Format-PolicyNameBulletSentences -Names $riskNamesU -PolicyKind 'risk-based CA'
                    $r.Text = "Account is unlicensed but is targeted by $($riskNamesU.Count) risk-based Conditional Access $riskWordU. ${riskSentU}$(if ($protectSignIn) { "Consider Entra ID P2 coverage while keeping existing sign-in protection in place." } else { 'Purchasing Entra ID P2 for a license-less account is rarely realistic -- review whether excluding it from the risk-based CA policy or licensing the account is the appropriate action.' })"
                    continue
                }
                if ($caMdoTags -notcontains $r.Tag) { continue }
                $caCount  = $scopeView.General.Count
                $mdoCount = if ($ctx.MdoCoverageNonBuiltIn -and $ctx.MdoPolicyCoverage) {
                    @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_ -and $_ -ne 'BuiltInProtection' }).Count
                } else { 0 }
                # CodeRabbit (RC7 review): gate $parts by $r.Tag, mirroring $licenseNames below --
                # $mdoCount can be nonzero via the guest DomainScope:*.onmicrosoft.com fallback
                # even when a CA_COMPLIANCE-only rec fired (guests are excluded from the MDO-gap
                # branch upstream), which previously let the scope sentence mention Defender for
                # Office 365 on a CA-only remediation.
                $parts = @()
                # Task F: the CA policy NAMES leave the scope clause and become their own
                # sentences after it (see the $caNameSentences comment above). Gated on
                # exactly the same condition as the scope clause itself, so a CA-only card
                # can never name policies it did not claim scope for -- the CodeRabbit RC7
                # property this block already had for the MDO half.
                $caSentencesForRec = ''
                if ($r.Tag -in @('CA_COMPLIANCE', 'CA_MDO_COMBINED') -and $caCount -gt 0) {
                    $parts += "$caCount Conditional Access $(if ($caCount  -eq 1) { 'policy' } else { 'policies' })"
                    $caSentencesForRec = $caNameSentences
                }
                if ($r.Tag -in @('MDO_COMPLIANCE', 'CA_MDO_COMBINED') -and $mdoCount -gt 0) { $parts += "$mdoCount Defender for Office 365 $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })$mdoSummaryNote" }
                $scopeStr = $parts -join ' and '
                # RC7 ordinal 41: "the account carries no licenses to enforce policies on" is
                # functionally false -- Conditional Access is enforced at every sign-in
                # regardless of license state, and MDO (Safe Links/Safe Attachments/Anti-Phish)
                # filters the mailbox's mail flow regardless of license state too. The real gap
                # is CONTRACTUAL (no license purchased to legitimately cover the requirement),
                # not one of enforcement. Also restores the advisory tone ("review whether...")
                # used by every other branch in this file instead of the directive "the
                # realistic remediation is...". Names only the license(s) relevant to THIS
                # tag (matching how the licensed-branch texts at :109/:118 already do it),
                # rather than a blanket "Entra ID P1 / MDO P1" regardless of which gap fired.
                $licenseNames = switch ($r.Tag) {
                    'CA_COMPLIANCE'   { 'Entra ID P1' }
                    'MDO_COMPLIANCE'  { 'MDO P1' }
                    'CA_MDO_COMBINED' { 'Entra ID P1 and MDO P1' }
                }
                # SIG-01 (signal sweep 2026-08-28): the :30 gate returns only for disabled
                # AND licensed accounts, so a disabled + unlicensed account reaches this
                # rewrite -- and "The policies still apply" is the settled OPPOSITE of what
                # 010 states for that population (010:475: CA is not enforced while sign-in
                # is blocked), while MDO keeps filtering the mailbox's inbound mail
                # regardless of sign-in state (010's own CA/MDO split). Two determined
                # states off IsAccountEnabled -- the field has no load gate, so there is no
                # unmeasured arm. The enabled arm keeps today's sentence verbatim.
                $enforcementClause = if ($ctx.IsAccountEnabled) {
                    "The policies still apply to the account technically; however, purchasing $licenseNames for a license-less account is rarely realistic -- review whether excluding it from policy scope or licensing it is the appropriate action."
                } else {
                    $disabledFact = switch ($r.Tag) {
                        'CA_COMPLIANCE'   { "Sign-in is blocked, so the Conditional Access policies are not enforced while this account stays disabled." }
                        'MDO_COMPLIANCE'  { "Defender for Office 365 keeps filtering this mailbox's inbound mail regardless of the blocked sign-in." }
                        'CA_MDO_COMBINED' { "Sign-in is blocked, so the Conditional Access policies are not enforced while this account stays disabled; Defender for Office 365 keeps filtering its inbound mail regardless." }
                    }
                    # CA-only: licensing a sign-in-blocked account buys enforcement of
                    # nothing, so the scope review is the only lever offered. The MDO-bearing
                    # tags keep both options -- mail still flows, so licensing stays real.
                    $disabledTail = if ($r.Tag -eq 'CA_COMPLIANCE') {
                        "review the CA policy scope."
                    } else {
                        "review whether excluding it from policy scope or licensing it is the appropriate action."
                    }
                    "$disabledFact Purchasing $licenseNames for a disabled, license-less account is rarely realistic -- $disabledTail"
                }
                # SIG-02 (signal sweep 2026-08-28): "excluding it from policy scope" is a
                # different lever for a tenant-wide All-users policy (an explicit per-policy
                # exclusion) than for a scoped one (that policy's own assignment). PR #221
                # (CodeRabbit): MatchedScopedCaPolicy is ALSO true for a DIRECT user include
                # (EntraCollection feeds includeUsers into IncludedUpns), where no targeting
                # group exists -- so the scoped arm names both assignment shapes and never
                # prescribes a group removal that may not be available.
                # ctx.MatchedScopedCaPolicy is a measured determination whenever CaPolicies
                # is non-empty: the orchestrator's batch sets it on every scoped-policy match
                # (guest-include pass included, Invoke-M365LOA.ps1's $_scopedCa batch), so false + a
                # non-empty CaPolicies means every matched policy came from the include-all
                # pass. No unmeasured arm is needed HERE: a failed CA fetch empties
                # CaPolicies for everyone (the 200/255 CaDataLoaded idiom), so no CA-half
                # card exists on such a run. Spliced BEFORE the enforcement clause so the
                # rec's closing action sentence stays last (the Task-F tail pin).
                $caLeverSentence = if ($caSentencesForRec) {
                    if ($ctx.MatchedScopedCaPolicy) {
                        "At least one of the listed CA policies targets this account through its user or group assignment -- the lever is removing the account from the assigning group or from the policy's include list, depending on how it is targeted. "
                    } else {
                        "All of the listed CA policies target all users, so excluding this account requires an explicit per-policy exclusion rather than a group change. "
                    }
                } else { "" }
                if ($protectSignIn -and $r.Tag -eq 'MDO_COMPLIANCE') {
                    $enforcementClause = if ($ctx.IsAccountEnabled) { $mailProtectionAdvice } else { "$disabledFact $mailProtectionAdvice" }
                } elseif ($protectSignIn -and $r.Tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED') {
                    $caLeverSentence = ''
                    $enforcementClause = if ($ctx.IsAccountEnabled) {
                        "Consider $licenseNames coverage while keeping existing sign-in protection in place."
                    } else { "$disabledFact Consider $licenseNames coverage before restoring access, with sign-in protection in place." }
                }
                $r.Text = "Account is unlicensed but is in scope of $scopeStr. ${caSentencesForRec}${caLeverSentence}$enforcementClause$($ctx.MdoUpnNote)"
            }
        }

        # BF-030: a seat another scenario has already claimed for FULL license removal
        # (030/040's dormancy tags, or 050's flat-removal NO_ACTIVITY / BACKGROUND_SYNC) will
        # be unlicensed once that reclaim happens -- and B1 directly above is this file's own
        # settled position that buying P1/P2/MDO P1 for a license-less account is not a
        # realistic remediation. Pricing the add-on here therefore contradicts the same
        # report's reclaim advice on the same row.
        #
        # The FINDING stays: the scope gap is a real fact today, and the customer may well
        # decide not to reclaim. Only the euro figure goes. The disclosure is APPENDED, never
        # a text rewrite -- B1's own rewrite had to be narrowed to the CA/MDO tags after it
        # produced a malformed "in scope of ." sentence on a PIM-only user, and this note has
        # to sit on every tag. Gated on IsLicensed so it and B1 can never both touch a rec.
        #
        # A RIGHT-SIZE NO_ACTIVITY is deliberately NOT a claim here: Test-AnyFullRemovalClaimed
        # discriminates on Metadata.NoActRightsizeSave, and that account keeps a cheaper
        # license which still carries the same CA/MDO obligation -- its cost is still owed.
        #
        # The sentence is worded to fit ALL FIVE tags this file emits: PIM_COMPLIANCE's gap
        # comes from a ROLE ASSIGNMENT, not a policy, so "exclude from policy scope" would be
        # the wrong remediation there -- the same mismatch that forced B1's rewrite above to
        # be narrowed to the CA/MDO tags. It also starts with a capital after the preceding
        # period so both dashboards split it onto its own bullet.
        $fullRemoval110 = $ctx.IsLicensed -and (Test-AnyFullRemovalClaimed $priorResults)
        if ($fullRemoval110) {
            foreach ($r in $results) {
                if ($tenant -and $tenant['IncludeAssessmentText'] -and $r.ComplianceCost -gt 0) { $r.Metadata.Presentation = @{ ExcludedCost=$r.ComplianceCost } }
                $r.ComplianceCost = 0
                if ($protectSignIn -and $r.Tag -in 'CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE','MDO_COMPLIANCE') {
                    $r.Text += ' The savings estimate already includes license removal, so no compliance cost is included here.'
                    continue
                }
                $r.Text += " This account is also flagged for license removal elsewhere in this assessment, so no compliance cost is booked here -- if the license is reclaimed, removing the account from the policy or role assignment that creates this requirement is more realistic than purchasing the entitlement for it."
            }
        }

        # The financial and suppression legs above still use the original policy fields.
        # An allowance for uncertain coverage must never read as a confirmed entitlement gap.
        foreach ($finding in $results) {
            if ($finding.Tag -notin 'CA_COMPLIANCE','CA_MDO_COMBINED','RISK_CA_COMPLIANCE') { continue }
            $riskLeg = $finding.Tag -eq 'RISK_CA_COMPLIANCE'
            $dimension = if ($riskLeg) { $scopeView.ScopedRisk } else { $scopeView.General }
            $gap = $dimension.Note
            $verifiedExclusion = $dimension.RetainedExclusion -and $dimension.State -eq 'NotCovered'
            if ($verifiedExclusion) {
                $gap = 'The account is excluded from a policy whose group list was incomplete.'
            }
            if (-not $gap) { continue }
            $finding.Confidence = 'Review'
            if ($null -ne $ReviewFacts -and $dimension.State -eq 'Unknown') {
                $ReviewFacts[$finding] = @{ CaEntry=$dimension; CaReason='Coverage'
                    CaDimension=$(if ($riskLeg) { 'ScopedRisk' } else { 'General' }) }
            }
            $need = if ($riskLeg) { 'Risk-based Conditional Access may require Entra ID P2.' }
                    elseif ($_hasCaRoomsOnly) { 'The Teams Rooms entitlement may not cover personal sign-ins.' }
                    else { 'Conditional Access may require Entra ID P1.' }
            if ($finding.Tag -eq 'CA_MDO_COMBINED') {
                $need += ' The audit also found mail protection without Defender for Office 365 Plan 1 coverage.'
            }
            $finding.Text = "$need $gap"
            # Preserve the independent licensing and removal disclosures without
            # repeating an earlier sentence that assumes a confirmed CA match.
            if (-not $ctx.IsLicensed) {
                $finding.Text += ' This account is unlicensed.'
                if (-not $ctx.IsAccountEnabled) {
                    $finding.Text += ' Conditional Access is not enforced while sign-in is blocked.'
                    if ($finding.Tag -eq 'CA_MDO_COMBINED') { $finding.Text += ' Defender still filters incoming mail.' }
                }
                if (-not $protectSignIn) {
                    if ($ctx.IsAccountEnabled) {
                        $finding.Text += ' If the policy applies, consider whether licensing the account or excluding it from policy scope is appropriate.'
                    } else { $finding.Text += ' Consider whether the account still belongs in policy scope.' }
                }
            }
            if ($finding.Tag -eq 'CA_MDO_COMBINED') {
                if ($mailboxUnentitled110) {
                    $finding.Text += ' The Exchange Online mailbox is unlicensed. Consider whether it still needs a mailbox license before adding mail protection.'
                }
                $finding.Text += $ctx.MdoUpnNote
            }
            if ($protectSignIn) { $finding.Text += ' Existing sign-in protection should remain in place during the licensing review.' }
            if ($verifiedExclusion -and $finding.ComplianceCost -gt 0) { $finding.Text += ' The assessment retains a provisional compliance cost.' }
            elseif ($finding.ComplianceCost -gt 0) { $finding.Text += ' The estimated cost is provisional.' }
            elseif ($fullRemoval110) { $finding.Text += ' The savings estimate already includes license removal, so no compliance cost is included here.' }
        }
        return $results.ToArray()
    }
}
