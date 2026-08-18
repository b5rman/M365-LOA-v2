# 205-ExchangeKiosk.ps1 - Exchange Plan 1 -> Kiosk downgrade for OWA-only users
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
        if ($ctx.IsAdmin) { return $null }
        # Exchange Kiosk (EXCHANGEDESKLESS) does not include in-place archive.
        # Recommending Plan 1 -> Kiosk for users with an active archive would
        # silently disable the archive on conversion -- data-loss risk.
        if ($ctx.HasArchiveMailbox -or $ctx.ArchiveStatus -eq 'Active') { return $null }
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

        if ($ctx.UsesOutlookDesktop) { return $null }
        $usesEmailMobile = ($ctx.EmailClientsStr -match 'Outlook Mobile|Other Mobile')
        if ($usesEmailMobile) { return $null }
        # Exchange Online Kiosk supports POP but explicitly does not support IMAP (EXO
        # service description feature table footnote). A user actively using IMAP4 would
        # lose that access on conversion.
        if ($ctx.EmailApp -and $ctx.EmailApp.'IMAP4 App') { return $null }
        # Kiosk's 2 GB cap: gate at 1843 MB (90%) to match 170-StorageWarnings.ps1's own
        # Kiosk storage-warning threshold -- recommending a user INTO a plan where they'd
        # already trip that warning on the very next run is not a sound downgrade target.
        if ($null -eq $ctx.MailboxSizeMB -or $ctx.MailboxSizeMB -ge 1843) { return $null }

        $exoP1Price   = Get-SkuMonthlyPrice "EXCHANGESTANDARD"
        $exoKioskPrice = Get-SkuMonthlyPrice "EXCHANGEDESKLESS"
        $savings = [math]::Round($exoP1Price - $exoKioskPrice, 2)
        if ($savings -le 0) { return $null }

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
        $kioskNeedsP1 = ($ctx.CaPolicies -and $ctx.CaPolicies -ne '' -and -not $_hasEntraP1Plus)
        $kioskNeedsMdo = ($ctx.MdoCoverageNonBuiltIn -and -not $_hasMdoP1Plus)
        if ($kioskNeedsP1 -or $kioskNeedsMdo) {
            $compParts = @()
            if ($kioskNeedsP1) {
                $caCount = @($ctx.CaPolicies -split ';' | Where-Object { $_.Trim() }).Count
                $p1Price = Get-SkuMonthlyPrice "AAD_PREMIUM"
                $compParts += "Entra P1 ($([char]0x20AC)$($p1Price.ToString('N2'))/mo) for $caCount CA $(if ($caCount -eq 1) { 'policy' } else { 'policies' })"
            }
            if ($kioskNeedsMdo) {
                # BuiltInProtection is Microsoft's free automatic preset applied to every
                # mailbox -- excluded so it doesn't inflate the justification for an MDO P1
                # add-on (mirrors the same exclusion in 010/028/030/040/110/135/271).
                $mdoCount = @($ctx.MdoPolicyCoverage -split ';\s*' | Where-Object { $_.Trim() -and $_.Trim() -ne 'BuiltInProtection' }).Count
                $mdoPrice = Get-SkuMonthlyPrice "ATP_ENTERPRISE"
                $compParts += "MDO P1 ($([char]0x20AC)$($mdoPrice.ToString('N2'))/mo) for $mdoCount Defender $(if ($mdoCount -eq 1) { 'policy' } else { 'policies' })"
            }
            $kioskCompNote = " Neither Exchange Plan 1 nor Exchange Kiosk includes $($compParts -join ' and ') -- this is a pre-existing gap the downgrade does not change; consider adding the missing license(s) or excluding the account from that policy scope."
        }

        $emailVolume = if ($ctx.EmailTotal -gt 0) { ", $($ctx.EmailTotal) emails ($($ctx.EmailSend) sent, $($ctx.EmailReceive) received)" } else { "" }

        # RC2 (finding #71): the client-usage claims (UsesOutlookDesktop/EmailClientsStr/
        # EmailApp, read at lines 45-51 above) all come from the emailAppUsage report, which
        # is NOT covered by this scenario's DependsOn=ActivityData token -- if that report
        # failed, every client field reads empty and the gates above pass vacuously, so the
        # rec would assert "no Outlook desktop client observed" as a confirmed fact on
        # unmeasured data. EmailAppUsageData (Helpers.psm1 Get-AvailableDataTokens) surfaces
        # whether that specific report actually downloaded.
        $emailAppMeasured = $tenant -and ($tenant.AvailableData -contains 'EmailAppUsageData')

        $rec = [Recommendation]::new()
        if ($emailAppMeasured) {
            $rec.Text = "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2'))/mo) but uses OWA only, $storageDisplay storage (< 2 GB)$emailVolume, web-only access -- no Outlook desktop client observed in the report period. Exchange Kiosk ($([char]0x20AC)$($exoKioskPrice.ToString('N2'))/mo) may be a better fit. Savings: $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr).$kioskCompNote"
            $rec.Savings = $annSavings
            $rec.Confidence = 'Medium'
        } else {
            $rec.Text = "Has Exchange Plan 1 ($([char]0x20AC)$($exoP1Price.ToString('N2'))/mo), $storageDisplay storage (< 2 GB)$emailVolume. Desktop/mobile client usage could not be measured this run (the email app usage report was unavailable) -- verify no Outlook desktop or mobile client is in use before downgrading. If confirmed OWA-only, Exchange Kiosk ($([char]0x20AC)$($exoKioskPrice.ToString('N2'))/mo) would free approximately $([char]0x20AC)$($savings.ToString('N2'))/mo ($([char]0x20AC)$($annSavings.ToString('N2'))/yr).$kioskCompNote"
            $rec.Savings = 0
            $rec.Confidence = 'Review'
        }

        # Deep-review Task 5 (DR-005), migrated onto the shared Get-HoldDisclosure helper
        # (Task B3, PR #93 tracked follow-up, 2026-07-20): both the litigation-hold guard
        # (:15) and the archive guard (:25) above read $ctx.IsLitigationHold/
        # $ctx.HasArchiveMailbox/$ctx.ArchiveStatus as confirmed-false to even reach this
        # point -- but on a run where Exchange Online was not connected, UserContext.psm1
        # defaults those fields to false/absent (the "not blocked" default), not a
        # confirmed clean read. Same money/hold policy as 030/040/050: Savings stays
        # whatever the client-usage branch above already booked, Confidence demotes to
        # Review. The helper's own confirmed-hold CAUTION branch can never fire here --
        # a confirmed-true hold already returned $null at the litigation-hold guard (:15)
        # before this point is reached -- so only its unverified-EXO NOTE is reachable.
        # Exchange Online Kiosk supports neither holds NOR archives (unlike the helper's
        # hold-only scope), so the archive half of this scenario's own disclosure is kept
        # as a supplemental sentence alongside the helper's Suffix, per the judgment rule
        # to preserve extra scenario-specific information.
        $hold205 = Get-HoldDisclosure -Ctx $ctx -Tenant $tenant
        if ($hold205.Demote) {
            $rec.Text += "$($hold205.Suffix) Archive status also could not be verified this run -- Exchange Online Kiosk supports neither holds nor archives; confirm both before downgrading."
            $rec.Confidence = 'Review'
        }

        $rec.Tier = 2
        # Single-claimant metadata (cubic PR #165): this scenario's subject licence is always
        # the standalone Exchange Online Plan 1 gated at :32, and its figure is the Plan 1 ->
        # Kiosk delta. Naming it lets 278-BundleOpportunity's Plan 1 consolidation test the
        # SKU instead of the bare EXO_KIOSK tag, which on a seat also holding a standalone
        # Plan 2 could not tell this claim apart from a claim on the other licence. Stamped
        # on the single rec exit -- the unmeasured-email-app branch books 0, and every
        # consumer filters on Savings before trusting a stamp.
        $rec.Metadata.FlaggedSkus = [string[]]@('EXCHANGESTANDARD')
        return $rec
    }
}
