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
        if (Test-FullCostRemovalClaimed $priorResults) { return $null }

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
        # removal call to Review AND books Savings=0 (RC1 ord 72) -- an unconfirmed removal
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
        # prerequisite" for a Cloud PC that requires nothing -- a false catalogue claim. The
        # two hedge arms below now STATE the Business fact instead. POSITIVE Business
        # identification on purpose (not `-not Test-CpcRequiresSuitePrereq`): an unknown
        # future CPC spelling keeps today's conservative hedge rather than gaining a
        # "requires nothing" claim it never earned. Figures unchanged (both arms stay
        # Savings=0/Review): routing a Business-only holder to the confident booking arm
        # would RELEASE the reclaim -- a booked-figure move, escalated to the owner.
        $cpcAllBusiness215 = $hasCpcSku -and (@($cpcSkus215 | Where-Object { $_ -notmatch '^(CPC_B_|Windows_365_Business)' }).Count -eq 0)
        $cpcActivelyUsed = $false
        $cpcUnverifiedGap = $false
        if ($hasCpcSku -and -not $ctx.CpcNeverSignedIn) {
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
            } elseif ($cpcDaysMissing -and $cpcHoursMissing) {
                # CPC SKU is provisioned but no usage/connection data came back for this user --
                # unverifiable, not confirmed-idle (mirrors 150-CloudPcUtilization's DATA GAP path).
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
        $winCost = [math]::Round((Get-SkuMonthlyPrice $winSku) * 12, 2)
        if ($winCost -le 0) { return $null }
        $rec = [Recommendation]::new()
        # Task S5: the cost figure used to close $baseText and every branch then
        # dash-continued its hedge onto it ("Annual cost: EUR X -- this user's Cloud
        # PC ..."). cleanBody turns that ' -- ' into a comma, so the renderer saw ONE
        # merged sentence: the euro chip vanished (extractAmount strips only a TRAILING
        # money sentence) and two branches rendered a 46/53-word bullet. The lead and
        # the cost tail are now separate, with the branch hedge spliced BETWEEN them.
        $baseText = "Standalone $(Resolve-SkuFriendlyName $winSku) ($([char]0x20AC)$((Get-SkuMonthlyPrice $winSku).ToString('N2'))/mo) with no Windows platform activations -- user only active on: $($ctx.ActivatedPlatforms). The license may be a candidate for removal."
        $costTail215 = " Annual cost: $([char]0x20AC)$($winCost.ToString('N2'))."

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

        if ($cpcActivelyUsed) {
            # SIG-12: on an all-Business Cloud PC stack the prerequisite claim is false --
            # state the catalogue fact; the AVD/VDI residual keeps the verify ask honest.
            $rec.Text = if ($cpcAllBusiness215) {
                $baseText + " This user's Cloud PC shows recent use, but it is a Windows 365 Business Cloud PC, which has no licensing prerequisite -- the Cloud PC does not depend on this license. Verify no other virtual desktop dependency (Azure Virtual Desktop or on-premises VDI) exists before treating the license as removable -- if ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2'))/yr." + $costTail215
            } else {
                $baseText + " This user's Cloud PC shows recent use, so this license is likely the required VDA/Windows 365 Enterprise prerequisite for it. Verify the Cloud PC/AVD dependency before treating the license as removable -- if the dependency is ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2'))/yr." + $costTail215
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($cpcUnverifiedGap) {
            # SIG-12: for Business the missing usage data changes nothing about the
            # dependency question -- Business needs no prerequisite regardless of usage.
            $rec.Text = if ($cpcAllBusiness215) {
                $baseText + " This user also holds a Windows 365 Business Cloud PC; its usage data was unavailable in this run, but Windows 365 Business has no licensing prerequisite either way -- the Cloud PC does not depend on this license. Verify no other virtual desktop dependency (Azure Virtual Desktop or on-premises VDI) exists before treating the license as removable -- if ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2'))/yr." + $costTail215
            } else {
                $baseText + " This user also holds a Cloud PC SKU but its usage data was unavailable in this run, so the VDA/Windows 365 dependency could not be verified. Confirm the Cloud PC/AVD dependency before treating the license as removable -- if the dependency is ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2'))/yr." + $costTail215
            }
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($isE5ProductTermsVirt) {
            $rec.Text = $baseText + " $(Resolve-SkuFriendlyName $winSku) carries Windows virtualization use rights under its product terms -- Virtual Desktop Access, Azure Virtual Desktop, and local virtual instances. A zero-Windows-activation profile may therefore reflect a correctly-used virtual desktop seat rather than waste, and on-premises VDI/RDS/Citrix usage is not visible to any report this tool collects. Verify whether the user works through a virtual desktop before treating this license as removable -- if ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2'))/yr." + $costTail215
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } elseif ($isVdaChannelSku) {
            $rec.Text = $baseText + " $(Resolve-SkuFriendlyName $winSku) is a VDA-channel license, designed for Windows access from a non-Windows endpoint (Cloud PC, AVD, or an on-premises virtual desktop such as RDS/Citrix). A zero-Windows-activation profile is the expected pattern for a correctly-used VDA seat, not evidence of waste, and on-premises VDI/RDS/Citrix usage is not visible to any report this tool collects. Verify the on-premises/Cloud PC/AVD dependency before treating this license as removable -- if ruled out, removing it would free approximately $([char]0x20AC)$($winCost.ToString('N2'))/yr." + $costTail215
            $rec.Savings = 0; $rec.Confidence = 'Review'; $rec.Tier = 2
        } else {
            $rec.Text = $baseText + " Verify this license is not the VDA/Windows 365 prerequisite for an active Cloud PC or AVD deployment before removing it." + $costTail215
            $rec.Savings = $winCost; $rec.Confidence = 'Medium'; $rec.Tier = 2
        }

        return $rec
    }
}
