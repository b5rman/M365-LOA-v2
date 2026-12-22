# ExoCollection.psm1 - Defender for Office 365 policy coverage evaluation
# Extracted from M365-LOA.ps1 lines 2319-2770
# Contains: MDO Built-in Protection, Preset policies, Safe Links/Attachments,
#           Anti-Phishing rules, per-UPN coverage mapping.
#           Also the unified audit log ingestion preflight (Get-UnifiedAuditLogIngestionState).

# FU-11 recipient-lookup classifier -- ONE definition, consumed only by the catch in
# Resolve-RecipientObjectId. A match means the lookup DETERMINED that the recipient does not
# exist (a measured negative, safe to cache and no reason to doubt the stage); anything else
# (throttle, transport, auth) is an UNMEASURED lookup. The default direction is deliberately
# FAILURE: a false "under-evaluated" flag only hedges wording, while a false "determinate
# negative" books silent zero coverage -- the money-worse direction.
# `.` stands in for the apostrophe so the ASCII-only source (house rule) still matches the
# Unicode right single quote Exchange uses in some locales.
# The uncontracted "could not be found" is deliberately ABSENT (Fable review, this branch):
# it is subject-agnostic -- "A valid certificate could not be found in the certificate
# store" would classify an infra failure as a determinate recipient negative, cache the
# null and skip the signal, resurrecting the exact silent-zero state FU-11 closes. EXO V3
# REST recipient not-founds use the contracted forms; localized messages are covered by
# the exception TYPE name leg.
$script:MdoRecipientNotFoundPattern = 'ManagementObjectNotFound|couldn.t be found|wasn.t found'

function Get-UnifiedAuditLogIngestionState {
    <#
    .SYNOPSIS
        Reads whether unified audit log ingestion is switched on for the tenant: the preflight of the audit-log collector.
    .DESCRIPTION
        Runs right after the connection and before Start-AuditLogQueries (modules/AuditLogCollection.psm1), which takes the answer as
        -IngestionEnabled. With an Exchange Online session it calls Get-AdminAuditLogConfig (organisation configuration) and reads
        UnifiedAuditLogIngestionEnabled. It must run BEFORE Connect-IPPSSession (the orchestrator's compliance stage) connects Security &
        Compliance PowerShell, because that session's copy of Get-AdminAuditLogConfig always reports UnifiedAuditLogIngestionEnabled = False
        (Microsoft Learn, Get-AdminAuditLogConfig) and would read as auditing switched off on every tenant.

        Returns $true (ingestion is on), $false (it is switched off) or $null (unread). The value is compared as TEXT, "$value" -eq 'True'
        or 'False' in any letter case, never cast: Exchange can hand the setting back as the text 'False', and [bool]'False' is $true,
        which would turn a switched-off audit log into a confirmed one (Get-ExoData reads EnableATPForSPOTeamsODB with -eq $true for the same
        reason). Anything else is unread, an answer that carries no value included: it says nothing about auditing, and reading it as off
        would stop the lane on a claim nobody measured. Unread is not a failure of the run: the searches are still submitted, and a drain
        that finds no record at all while ingestion is unconfirmed reads as unread, not as quiet.

        Unread comes with one WARN log line. When the cmdlet failed or answered without a usable value there is also one SkippedWarnings
        line with the same text. A failure is named by its exception type alone: an Exchange message can carry a user or tenant name.
        Without an Exchange session (-SkipEXO, or a connection that failed) the cmdlet is not called and only the WARN line is written: an
        absent session is no failure of this read (the operator skipped Exchange, or the connection stage already reported that it failed).
    .PARAMETER ExoConnected
        Whether the Exchange Online session is connected. Not connected, or omitted, reads as unread without any call.
    .PARAMETER SkippedWarnings
        The run's list of skipped-data warnings; none is written when it is not given.
    #>
    [CmdletBinding()]
    [OutputType([bool])]
    param(
        [bool]$ExoConnected,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    if (-not $ExoConnected) {
        Write-Log -Message 'Audit log - the unified audit log ingestion state was not read because Exchange Online is not connected; it is treated as unread.' -Level WARN
        return $null
    }

    $problem = ''
    try {
        $configuration = @(Get-AdminAuditLogConfig -ErrorAction Stop)
        $property = $null
        if ($configuration.Count -gt 0) { $property = $configuration[0].PSObject.Properties['UnifiedAuditLogIngestionEnabled'] }
        $text = ''
        if ($null -ne $property) { $text = "$($property.Value)".Trim() }
        if ($text -eq 'True') { return $true }
        if ($text -eq 'False') { return $false }
        $problem = 'the answer carried no True or False value'
    }
    catch {
        $problem = $_.Exception.GetType().Name
    }

    $message = "Audit log - the unified audit log ingestion state could not be read ($problem); it is treated as unread."
    Write-Log -Message $message -Level WARN
    # `$null -ne` guard, never bare truthiness: an empty [List[string]] coerces to $false (PR #56, swept by SkippedWarningsGuard.Tests.ps1).
    if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add($message) }
    return $null
}

function Get-ExoData {
    <#
    .SYNOPSIS
        Evaluates MDO (Defender for Office 365) policy coverage.
        Maps which mailboxes are covered by Safe Links, Safe Attachments, Anti-Phishing.
    .PARAMETER ExoConnected
        Whether Exchange Online is connected.
    .PARAMETER SkipEXO
        Whether -SkipEXO was specified.
    .PARAMETER SkuInventoryData
        Hashtable from Get-TenantSkuInventory (needs IdToUpn, LkpMailboxPrimarySmtp, LkpSmtpToUpn).
    .PARAMETER SkippedWarnings
        Skipped data warnings list.
    #>
    [CmdletBinding()]
    param(
        [bool]$ExoConnected,
        [bool]$SkipEXO,
        [hashtable]$SkuInventoryData,
        [System.Collections.Generic.List[string]]$SkippedWarnings
    )

    $lkpMdoCoverageByUpn  = @{}
    $mdoAllTenantSources  = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $mdoPolicyDomains     = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $mdoCoverageChecked   = $false

    # Per-stage fetch outcome flags (PR #47 ComplianceCollection precedent). Each of the five
    # MDO fetch stages below runs in its own try/catch, so one can fail (an RBAC role gap on a
    # single cmdlet) while the others succeed. All five start $false and only their own stage
    # flips them $true, so the early not-connected return below carries the same contract with
    # every flag reading "not evaluated" -- consumers read these keys without ContainsKey guards.
    $mdoBuiltInLoaded     = $false
    $mdoPresetLoaded      = $false
    $mdoSafeLinksLoaded   = $false
    $mdoSafeAttachLoaded  = $false
    $mdoAntiPhishLoaded   = $false

    # EX-15 (expert follow-up F9): the tenant-wide Safe Attachments for SharePoint/OneDrive/
    # Teams toggle (AtpPolicyForO365.EnableATPForSPOTeamsODB) -- ONE org-wide boolean with no
    # user/group/site scoping. Both keys start $false so the early not-connected return below
    # carries the same "not evaluated" contract as the five stage flags above.
    $atpSpoTeamsOdbEnabled = $false
    $atpPolicyLoaded       = $false

    if (-not $ExoConnected) {
        if ($SkipEXO) {
            Write-Host "  MDO policy coverage skipped (-SkipEXO)." -ForegroundColor DarkGray
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("MDO policy coverage - skipped (-SkipEXO)") }
        } else {
            Write-Host "  MDO policy coverage skipped (EXO not connected)." -ForegroundColor DarkGray
        }

        return @{
            MdoCoverageByUpn     = $lkpMdoCoverageByUpn
            MdoPolicyDomains     = $mdoPolicyDomains
            MdoAllTenantSources  = $mdoAllTenantSources
            MdoCoverageChecked   = $mdoCoverageChecked
            MdoBuiltInLoaded     = $mdoBuiltInLoaded
            MdoPresetLoaded      = $mdoPresetLoaded
            MdoSafeLinksLoaded   = $mdoSafeLinksLoaded
            MdoSafeAttachLoaded  = $mdoSafeAttachLoaded
            MdoAntiPhishLoaded   = $mdoAntiPhishLoaded
            AtpSpoTeamsOdbEnabled = $atpSpoTeamsOdbEnabled
            AtpPolicyLoaded      = $atpPolicyLoaded
        }
    }

    Write-Host "`n[7b/12] Evaluating Defender for Office 365 policy coverage ..." -ForegroundColor Cyan
    Write-Log "[7b/12] Evaluating Defender for Office 365 policy coverage"

    # -- 0) EX-15: tenant-wide Safe Attachments for SPO/OneDrive/Teams toggle --
    # Get-AtpPolicyForO365 returns the single org-wide ATP policy. While the toggle is on,
    # Microsoft's licensing terms (Defender service description, scenario 3) require every
    # user accessing SharePoint/OneDrive/Teams to hold MDO P1/P2 -- the exec-summary row
    # this feeds renders only when the read SUCCEEDED and the toggle is ON. Soft-fail like
    # the sibling stages: the cmdlet is absent on non-MDO tenants (the toggle ships with
    # MDO), so a failed read leaves both keys $false = "not evaluated", never a
    # determination in either direction.
    try {
        $atpPol = @(Get-AtpPolicyForO365 -ErrorAction Stop)
        if ($atpPol.Count -gt 0) {
            # `-eq $true`, NEVER `[bool]`. A cast reads ANY non-empty string as true, so a
            # property deserialized as the STRING 'False' -- the shape EXO's REST-backed
            # cmdlets can return -- would flip a measured OFF into a measured ON and accuse
            # the tenant of an exposure it does not have. This is BF-170's class exactly
            # (PS7 handed back a [datetime] where the code assumed a string), and the
            # comparison is total: native $true/$false pass through, 'True'/'False' compare
            # as strings and land correctly, and an absent property is $null -> $false.
            # That last case stays a measured OFF rather than "not evaluated" -- accepted,
            # because the exec row renders only on ON, so the safe direction for an
            # unreadable state is no notice rather than a false one.
            $atpSpoTeamsOdbEnabled = ($atpPol[0].EnableATPForSPOTeamsODB -eq $true)
            $atpPolicyLoaded       = $true
        } else {
            # LOW-9: a read that SUCCEEDS but returns zero objects was the one outcome
            # leaving NO trace -- both keys $false, identical to the throw path's state but
            # with no WARN and no SkippedWarnings entry, so an operator could not tell the
            # toggle had gone unevaluated. Give it the same trace as the throw path below
            # (the five FU-01 stage flags set the precedent: an under-evaluated stage says
            # so out loud).
            Write-Log "ATP policy (Safe Attachments SPO/OneDrive/Teams toggle) returned no policy object - toggle not evaluated" -Level WARN
            if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("ATP SPO/OneDrive/Teams toggle - no policy object returned") }
        }
    } catch {
        Write-Log "ATP policy (Safe Attachments SPO/OneDrive/Teams toggle) read failed: $($_.Exception.Message)" -Level WARN
        # `$null -ne` guard, never bare truthiness: an empty [List[string]] coerces to
        # $false (PR #56, swept by SkippedWarningsGuard.Tests.ps1).
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("ATP SPO/OneDrive/Teams toggle - $($_.Exception.Message)") }
    }

    # Unpack needed lookups from SkuInventory
    $idToUpn              = $SkuInventoryData.IdToUpn
    $lkpMailboxPrimarySmtp = $SkuInventoryData.LkpMailboxPrimarySmtp
    $lkpSmtpToUpn         = $SkuInventoryData.LkpSmtpToUpn

    $smtpCoverage = @{}

    # ── Helper: Add MDO coverage entry ──
    $script:__mdoAllTenantSources = $mdoAllTenantSources
    function Add-MdoCoverage {
        param([string]$Smtp, [string]$Source)
        if (-not $Smtp) { return }
        if ($Smtp -eq "[ALL_TENANT]") {
            [void]$script:__mdoAllTenantSources.Add($Source)
            return
        }
        $s = $Smtp.ToLower()
        if (-not $smtpCoverage.ContainsKey($s)) {
            $smtpCoverage[$s] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        }
        [void]$smtpCoverage[$s].Add($Source)
    }

    # FU-11 per-stage identity-resolution failure counter. The two resolvers below sit BELOW
    # the per-rule catches: they swallow their own failures and return an empty answer, so a
    # rule whose scope could not be resolved evaluates without throwing and contributes zero
    # coverage while its stage still reads "fully evaluated". Reset at the start of every
    # participating stage, read after that stage's rule loop.
    $script:__mdoResolutionFailures = 0
    $script:__mdoAccessGaps = 0

    # ── Group member resolution (delegates to shared cache in Helpers.psm1) ──
    function Get-GroupMemberUpns {
        param([string]$GroupId)
        $expansionFailed = $false
        $accessOnly = $false
        $members = Resolve-GroupMembersWithCache -GroupId $GroupId -CheckCount -ResolutionFailed ([ref]$expansionFailed) -AccessOnly ([ref]$accessOnly)
        if ($accessOnly) { $script:__mdoAccessGaps++ }
        if ($expansionFailed) { $script:__mdoResolutionFailures++ }
        return ,$members
    }

    function Get-RulePropArray {
        param($Rule, [string]$PropName)
        if ($null -eq $Rule) { return ,([string[]]@()) }
        $p = $null
        try { $p = $Rule.PSObject.Properties[$PropName] } catch { return ,([string[]]@()) }
        if (-not $p) { return ,([string[]]@()) }
        $v = $null
        try { $v = $p.Value } catch { return ,([string[]]@()) }
        if ($null -eq $v) { return ,([string[]]@()) }
        if ($v -is [string]) { return ,([string[]]@($v)) }
        if ($v -is [System.Array]) {
            $list = [System.Collections.Generic.List[string]]::new()
            for ($i = 0; $i -lt $v.Length; $i++) { if ($null -ne $v[$i]) { $list.Add($v[$i].ToString()) } }
            return ,($list.ToArray())
        }
        if ($v -is [System.Collections.ICollection]) {
            $list = [System.Collections.Generic.List[string]]::new()
            for ($i = 0; $i -lt $v.Count; $i++) { if ($null -ne $v[$i]) { $list.Add($v[$i].ToString()) } }
            return ,($list.ToArray())
        }
        try { return ,([string[]]@($v.ToString())) } catch { return ,([string[]]@()) }
    }

    $script:__recipientCache = @{}
    function Resolve-RecipientObjectId {
        param([string]$Identity)
        if ($script:__recipientCache.ContainsKey($Identity)) { return $script:__recipientCache[$Identity] }
        try {
            $r = Get-EXORecipient -Identity $Identity -ErrorAction Stop
            $result = if ($r.ExternalDirectoryObjectId) { $r.ExternalDirectoryObjectId.ToString() } else { $null }
            $script:__recipientCache[$Identity] = $result
            return $result
        } catch {
            $evidence = ''
            try { $evidence = "$($_.Exception.GetType().FullName) $($_.Exception.Message)" } catch { }
            if ($evidence -match $script:MdoRecipientNotFoundPattern) {
                # Determinate negative: the recipient provably does not exist. Measured, so
                # the $null is cached exactly as before.
                $script:__recipientCache[$Identity] = $null
                return $null
            }
            # Unmeasured (throttle / transport / auth). Deliberately NOT cached: a transient
            # blip must not poison every later lookup of the same identity in this run.
            $script:__mdoResolutionFailures++
            return $null
        }
    }

    function Resolve-IdentityToMailboxSmtps {
        param($Identity)
        $out = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        if ($null -eq $Identity) { return ,$out }
        $id = $Identity.ToString()
        if ($id -match '^[0-9a-fA-F-]{36}$' -and $idToUpn.ContainsKey($id)) {
            $u = $idToUpn[$id]; $uLower = $u.ToLower()
            $smtp = if ($lkpMailboxPrimarySmtp.ContainsKey($uLower)) { $lkpMailboxPrimarySmtp[$uLower] } else { $uLower }
            if ($smtp) { [void]$out.Add($smtp) }
            return ,$out
        }
        if ($id -match '@') {
            $smtp = $id.ToLower()
            if ($lkpSmtpToUpn.ContainsKey($smtp)) {
                $u = $lkpSmtpToUpn[$smtp]; $uLower = $u.ToLower()
                if ($lkpMailboxPrimarySmtp.ContainsKey($uLower)) { $smtp = $lkpMailboxPrimarySmtp[$uLower] }
                [void]$out.Add($smtp)
                return ,$out
            }
        }
        $objId = Resolve-RecipientObjectId -Identity $id
        if ($objId -and $objId -match '^[0-9a-fA-F-]{36}$') {
            $members = Get-GroupMemberUpns -GroupId $objId
            if ($members.Contains("[ALL_TENANT]")) { [void]$out.Add("[ALL_TENANT]"); return ,$out }
            if ($members.Count -gt 0) {
                foreach ($mUpnLower in $members) {
                    if ($lkpMailboxPrimarySmtp.ContainsKey($mUpnLower)) { [void]$out.Add($lkpMailboxPrimarySmtp[$mUpnLower]) }
                }
                if ($out.Count -gt 0) { return ,$out }
            }
            if ($idToUpn.ContainsKey($objId)) {
                $u = $idToUpn[$objId]; $uLower = $u.ToLower()
                $smtp = if ($lkpMailboxPrimarySmtp.ContainsKey($uLower)) { $lkpMailboxPrimarySmtp[$uLower] } else { $uLower }
                if ($smtp) { [void]$out.Add($smtp) }
            }
        }
        return ,$out
    }

    # Build all known mailbox SMTPs set
    $allMailboxSmtps = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($smtpVal in $lkpMailboxPrimarySmtp.Values) {
        if ($smtpVal) { [void]$allMailboxSmtps.Add($smtpVal) }
    }

    function Get-ScopedMailboxSmtpsFromRule {
        param($Rule)
        $included = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $sentToArr = Get-RulePropArray -Rule $Rule -PropName 'SentTo'
        for ($i = 0; $i -lt $sentToArr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $sentToArr[$i]; foreach ($smtp in $smtps) { [void]$included.Add($smtp) } }
        $sentToMemberArr = Get-RulePropArray -Rule $Rule -PropName 'SentToMemberOf'
        for ($i = 0; $i -lt $sentToMemberArr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $sentToMemberArr[$i]; foreach ($smtp in $smtps) { [void]$included.Add($smtp) } }

        $incDomains = Get-RulePropArray -Rule $Rule -PropName 'RecipientDomainIs'
        for ($d = 0; $d -lt $incDomains.Length; $d++) { if ($incDomains[$d]) { [void]$mdoPolicyDomains.Add($incDomains[$d].ToLower()) } }

        if ($included.Count -eq 0 -and $incDomains.Length -gt 0) {
            foreach ($smtp in $allMailboxSmtps) {
                for ($d = 0; $d -lt $incDomains.Length; $d++) {
                    if (-not $incDomains[$d]) { continue }
                    if ($smtp -like "*@$($incDomains[$d].ToLower())") { [void]$included.Add($smtp); break }
                }
            }
        }
        # A rule with NO recipient conditions at all (no SentTo / SentToMemberOf /
        # RecipientDomainIs) applies tenant-wide to every recipient -- not to nobody. Seed it
        # with all mailboxes so its coverage is recorded; otherwise a tenant-wide custom/preset
        # MDO rule reads as zero coverage and 110-ComplianceGaps falsely flags protected users.
        # When conditions WERE specified but matched no known mailbox, keep the empty result
        # (the rule genuinely scopes to recipients we cannot resolve), then apply exceptions.
        $hasScopeCondition = ($sentToArr.Length + $sentToMemberArr.Length + $incDomains.Length) -gt 0
        if ($included.Count -eq 0) {
            if ($hasScopeCondition) { return ,$included }
            foreach ($smtp in $allMailboxSmtps) { [void]$included.Add($smtp) }
        }

        $excluded = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $arr = Get-RulePropArray -Rule $Rule -PropName 'ExceptIfSentTo'
        for ($i = 0; $i -lt $arr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $arr[$i]; foreach ($smtp in $smtps) { [void]$excluded.Add($smtp) } }
        $arr = Get-RulePropArray -Rule $Rule -PropName 'ExceptIfSentToMemberOf'
        for ($i = 0; $i -lt $arr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $arr[$i]; foreach ($smtp in $smtps) { [void]$excluded.Add($smtp) } }
        $exDomains = Get-RulePropArray -Rule $Rule -PropName 'ExceptIfRecipientDomainIs'

        if ($excluded.Contains("[ALL_TENANT]")) {
            return ,([System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase))
        }

        $snapshot = [string[]]@($included)
        for ($i = 0; $i -lt $snapshot.Length; $i++) {
            $smtp = $snapshot[$i]
            if ($excluded.Contains($smtp)) { [void]$included.Remove($smtp); continue }
            for ($j = 0; $j -lt $exDomains.Length; $j++) {
                if (-not $exDomains[$j]) { continue }
                $dom = $exDomains[$j].ToLower()
                if ($smtp -like "*@$dom") { [void]$included.Remove($smtp); break }
            }
        }
        return ,$included
    }

    # FU-01 residual. The four per-rule inner catches below set their stage flag and WARN to
    # the log, but nothing reached $SkippedWarnings -- so on a per-rule-only failure the
    # end-of-run rollup, which is what the consultant actually reads back, said nothing at all
    # (the INCOMPLETE block itself only wrote to the console and the log). They must NOT append
    # directly: they sit inside a loop over every rule, so one systematically-failing property
    # read would flood the rollup with a line per rule -- the original author's reason for
    # leaving them flag-only. Instead each stage is recorded AT MOST ONCE here, and a SINGLE
    # entry is emitted from the INCOMPLETE block below for the stages that have no outer-catch
    # entry already (the outer entry names the cmdlet exception, which is the more specific
    # message; duplicating it adds noise, not information).
    $mdoInnerFailedStages = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $mdoOuterFailedStages = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)

    # ── 1) Built-in protection ──
    $mdoBuiltInLoaded = $true
    try {
        $bi = @(Get-ATPBuiltInProtectionRule -ErrorAction Stop)
        if ($bi.Count -gt 0) {
            $biRule = $bi[0]
            $covered = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            foreach ($smtp in $allMailboxSmtps) { [void]$covered.Add($smtp) }

            $exSmtps = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            $arr = Get-RulePropArray -Rule $biRule -PropName 'ExceptIfSentTo'
            for ($i = 0; $i -lt $arr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $arr[$i]; foreach ($smtp in $smtps) { [void]$exSmtps.Add($smtp) } }
            $arr = Get-RulePropArray -Rule $biRule -PropName 'ExceptIfSentToMemberOf'
            for ($i = 0; $i -lt $arr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $arr[$i]; foreach ($smtp in $smtps) { [void]$exSmtps.Add($smtp) } }
            $exDomains = Get-RulePropArray -Rule $biRule -PropName 'ExceptIfRecipientDomainIs'

            if ($exSmtps.Contains("[ALL_TENANT]")) { $covered.Clear() }

            $snapshot = [string[]]@($covered)
            for ($i = 0; $i -lt $snapshot.Length; $i++) {
                $smtp = $snapshot[$i]
                if ($exSmtps.Contains($smtp)) { [void]$covered.Remove($smtp); continue }
                for ($j = 0; $j -lt $exDomains.Length; $j++) {
                    if (-not $exDomains[$j]) { continue }
                    $dom = $exDomains[$j].ToLower()
                    if ($smtp -like "*@$dom") { [void]$covered.Remove($smtp); break }
                }
            }
            foreach ($smtp in $covered) { Add-MdoCoverage -Smtp $smtp -Source "BuiltInProtection" }
        }
    } catch {
        $mdoBuiltInLoaded = $false
        Write-Log "MDO Built-in Protection evaluation failed" -Level ERROR -ErrorRecord $_
        Write-Warning "    MDO Built-in Protection failed: $($_.Exception.Message)"
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Built-in Protection - $($_.Exception.Message)") }
    }

    # Built-in resolution is diagnostic only. Never let it demote the four
    # participating stages or silently report a complete built-in exception list.
    if ($script:__mdoResolutionFailures -gt 0) { $mdoBuiltInLoaded = $false }

    # ── 2) Preset security policy rules ──
    # The four stages below each reset the FU-11 counter first, so a resolution failure is
    # attributed to the stage that suffered it -- and Built-in Protection (stage 1, excluded
    # from MdoCoverageChecked) cannot leak its failures into a participating stage.
    $mdoPresetLoaded = $true
    $script:__mdoResolutionFailures = 0
    $script:__mdoAccessGaps = 0
    try {
        $presetRules = @(Get-ATPProtectionPolicyRule -ErrorAction Stop)
        for ($ri = 0; $ri -lt $presetRules.Count; $ri++) {
            $r = $presetRules[$ri]
            try {
                $isEnabled = $true
                $stP = $r.PSObject.Properties['State']
                if ($stP) { $isEnabled = ($stP.Value.ToString() -eq 'Enabled') }
                else { $enP = $r.PSObject.Properties['Enabled']; if ($enP) { $isEnabled = ($enP.Value.ToString() -eq 'True') } }
                if (-not $isEnabled) { continue }
                $scope = Get-ScopedMailboxSmtpsFromRule -Rule $r
                if ($scope.Count -eq 0) { continue }
                $rName = 'Preset'
                $polP = $r.PSObject.Properties['Policy']; $namP = $r.PSObject.Properties['Name']
                if ($polP -and $polP.Value) { $rName = "Preset:$($polP.Value.ToString())" }
                elseif ($namP -and $namP.Value) { $rName = "Preset:$($namP.Value.ToString())" }
                foreach ($smtp in $scope) { Add-MdoCoverage -Smtp $smtp -Source $rName }
            } catch {
                # An ENABLED rule whose scope evaluation threw leaves this stage's coverage
                # genuinely under-evaluated: a user reading as zero-coverage might be covered by
                # exactly this rule. So the stage is not "checked" either -- fail-safe direction,
                # consumers hedge / net precautionarily rather than booking savings.
                $mdoPresetLoaded = $false
                # Recorded once per STAGE (HashSet), never once per rule -- see the note above.
                [void]$mdoInnerFailedStages.Add('Preset Security Policies')
                Write-Log "MDO Preset rule evaluation failed: $($_.Exception.Message)" -Level WARN
            }
        }
    } catch {
        $mdoPresetLoaded = $false
        [void]$mdoOuterFailedStages.Add('Preset Security Policies')
        Write-Log "MDO Preset Security Policy evaluation failed" -Level ERROR -ErrorRecord $_
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Preset Security Policies - $($_.Exception.Message)") }
    }
    # FU-11: recorded once per STAGE (HashSet), never once per failed lookup -- the rollup
    # entry is emitted by the existing INCOMPLETE block, which is the only append site.
    if ($script:__mdoResolutionFailures -gt 0) {
        $mdoPresetLoaded = $false
        if ($script:__mdoResolutionFailures -gt $script:__mdoAccessGaps) {
            [void]$mdoInnerFailedStages.Add('Preset Security Policies')
            Write-Log "MDO Preset rule scope under-evaluated: $($script:__mdoResolutionFailures) identity resolution failure(s)" -Level WARN
        }
    }

    # ── 3) Custom Safe Links rules ──
    $mdoSafeLinksLoaded = $true
    $script:__mdoResolutionFailures = 0
    $script:__mdoAccessGaps = 0
    try {
        $slRules = @(Get-SafeLinksRule -ErrorAction Stop)
        for ($ri = 0; $ri -lt $slRules.Count; $ri++) {
            $r = $slRules[$ri]
            try {
                $stP = $r.PSObject.Properties['State']
                if ($stP -and $stP.Value.ToString() -ne 'Enabled') { continue }
                $scope = Get-ScopedMailboxSmtpsFromRule -Rule $r
                if ($scope.Count -eq 0) { continue }
                $rName = 'SafeLinks'; $namP = $r.PSObject.Properties['Name']
                if ($namP -and $namP.Value) { $rName = "SafeLinks:$($namP.Value.ToString())" }
                foreach ($smtp in $scope) { Add-MdoCoverage -Smtp $smtp -Source $rName }
            } catch {
                # Under-evaluated stage -- see the Preset stage's rationale above.
                $mdoSafeLinksLoaded = $false
                [void]$mdoInnerFailedStages.Add('Safe Links')
                Write-Log "MDO Safe Links rule evaluation failed: $($_.Exception.Message)" -Level WARN
            }
        }
    } catch {
        $mdoSafeLinksLoaded = $false
        [void]$mdoOuterFailedStages.Add('Safe Links')
        Write-Log "MDO Safe Links evaluation failed" -Level ERROR -ErrorRecord $_
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Safe Links rules - $($_.Exception.Message)") }
    }
    if ($script:__mdoResolutionFailures -gt 0) {
        $mdoSafeLinksLoaded = $false
        if ($script:__mdoResolutionFailures -gt $script:__mdoAccessGaps) {
            [void]$mdoInnerFailedStages.Add('Safe Links')
            Write-Log "MDO Safe Links rule scope under-evaluated: $($script:__mdoResolutionFailures) identity resolution failure(s)" -Level WARN
        }
    }

    # ── 4) Custom Safe Attachments rules ──
    $mdoSafeAttachLoaded = $true
    $script:__mdoResolutionFailures = 0
    $script:__mdoAccessGaps = 0
    try {
        $saRules = @(Get-SafeAttachmentRule -ErrorAction Stop)
        for ($ri = 0; $ri -lt $saRules.Count; $ri++) {
            $r = $saRules[$ri]
            try {
                $stP = $r.PSObject.Properties['State']
                if ($stP -and $stP.Value.ToString() -ne 'Enabled') { continue }
                $scope = Get-ScopedMailboxSmtpsFromRule -Rule $r
                if ($scope.Count -eq 0) { continue }
                $rName = 'SafeAttach'; $namP = $r.PSObject.Properties['Name']
                if ($namP -and $namP.Value) { $rName = "SafeAttach:$($namP.Value.ToString())" }
                foreach ($smtp in $scope) { Add-MdoCoverage -Smtp $smtp -Source $rName }
            } catch {
                # Under-evaluated stage -- see the Preset stage's rationale above.
                $mdoSafeAttachLoaded = $false
                [void]$mdoInnerFailedStages.Add('Safe Attachments')
                Write-Log "MDO Safe Attachments rule evaluation failed: $($_.Exception.Message)" -Level WARN
            }
        }
    } catch {
        $mdoSafeAttachLoaded = $false
        [void]$mdoOuterFailedStages.Add('Safe Attachments')
        Write-Log "MDO Safe Attachments evaluation failed" -Level ERROR -ErrorRecord $_
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Safe Attachments rules - $($_.Exception.Message)") }
    }
    if ($script:__mdoResolutionFailures -gt 0) {
        $mdoSafeAttachLoaded = $false
        if ($script:__mdoResolutionFailures -gt $script:__mdoAccessGaps) {
            [void]$mdoInnerFailedStages.Add('Safe Attachments')
            Write-Log "MDO Safe Attachments rule scope under-evaluated: $($script:__mdoResolutionFailures) identity resolution failure(s)" -Level WARN
        }
    }

    # ── 5) Custom Anti-Phishing rules ──
    $mdoAntiPhishLoaded = $true
    $script:__mdoResolutionFailures = 0
    $script:__mdoAccessGaps = 0
    try {
        $apRules = @(Get-AntiPhishRule -ErrorAction Stop)
        for ($ri = 0; $ri -lt $apRules.Count; $ri++) {
            $r = $apRules[$ri]
            try {
                $stP = $r.PSObject.Properties['State']
                if ($stP -and $stP.Value.ToString() -ne 'Enabled') { continue }
                $scope = Get-ScopedMailboxSmtpsFromRule -Rule $r
                if ($scope.Count -eq 0) { continue }
                $rName = 'AntiPhish'; $namP = $r.PSObject.Properties['Name']
                if ($namP -and $namP.Value) { $rName = "AntiPhish:$($namP.Value.ToString())" }
                foreach ($smtp in $scope) { Add-MdoCoverage -Smtp $smtp -Source $rName }
            } catch {
                # Under-evaluated stage -- see the Preset stage's rationale above.
                $mdoAntiPhishLoaded = $false
                [void]$mdoInnerFailedStages.Add('Anti-Phishing')
                Write-Log "MDO Anti-Phishing rule evaluation failed: $($_.Exception.Message)" -Level WARN
            }
        }
    } catch {
        $mdoAntiPhishLoaded = $false
        [void]$mdoOuterFailedStages.Add('Anti-Phishing')
        Write-Log "MDO Anti-Phishing evaluation failed" -Level ERROR -ErrorRecord $_
        if ($null -ne $SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Anti-Phishing rules - $($_.Exception.Message)") }
    }
    if ($script:__mdoResolutionFailures -gt 0) {
        $mdoAntiPhishLoaded = $false
        if ($script:__mdoResolutionFailures -gt $script:__mdoAccessGaps) {
            [void]$mdoInnerFailedStages.Add('Anti-Phishing')
            Write-Log "MDO Anti-Phishing rule scope under-evaluated: $($script:__mdoResolutionFailures) identity resolution failure(s)" -Level WARN
        }
    }

    # ── Convert SMTP coverage to UPN-keyed coverage ──
    foreach ($smtp in $smtpCoverage.Keys) {
        $covUpn = $null
        if ($lkpSmtpToUpn.ContainsKey($smtp)) { $covUpn = $lkpSmtpToUpn[$smtp] }
        elseif ($smtp -match '@') { $covUpn = $smtp.ToLower() }
        if (-not $covUpn) { continue }
        if (-not $lkpMdoCoverageByUpn.ContainsKey($covUpn)) {
            $lkpMdoCoverageByUpn[$covUpn] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        }
        foreach ($src in $smtpCoverage[$smtp]) { [void]$lkpMdoCoverageByUpn[$covUpn].Add($src) }
    }

    # MdoCoverageChecked answers "is this tenant's MDO policy scope fully evaluated", so it is
    # DERIVED from the stages that actually succeeded -- not from "the MDO stage ran". A partial
    # RBAC failure otherwise reads as a measured-zero-coverage tenant for every consumer.
    # Built-in Protection (stage 1) is deliberately EXCLUDED from this AND: every consumer's
    # question is about NON-built-in coverage (BuiltInProtection is excluded from the NonBuiltIn
    # computation and from every policy count, PR #147/RC6), so a failed built-in fetch cannot
    # change any gated answer. Folding it in would add precautionary MDO netting (understated
    # savings) and "not evaluated" hedges tenant-wide for a failure that provably affects nothing.
    $mdoCoverageChecked = $mdoPresetLoaded -and $mdoSafeLinksLoaded -and $mdoSafeAttachLoaded -and $mdoAntiPhishLoaded
    if ($env:LOA_OUTPUT_PROFILE -eq 'Secure') {
        Write-Verbose -Message "  MDO coverage mapped for $($lkpMdoCoverageByUpn.Count) mailbox(es)."
    } else {
        Write-Host "  MDO coverage mapped for $($lkpMdoCoverageByUpn.Count) mailbox(es)." -ForegroundColor Green
    }
    Write-Log "MDO coverage: $($lkpMdoCoverageByUpn.Count) total, $($mdoAllTenantSources.Count) tenant-wide source(s)"

    if (-not $mdoCoverageChecked) {
        $mdoFailedStages = @()
        if (-not $mdoPresetLoaded)     { $mdoFailedStages += 'Preset Security Policies' }
        if (-not $mdoSafeLinksLoaded)  { $mdoFailedStages += 'Safe Links' }
        if (-not $mdoSafeAttachLoaded) { $mdoFailedStages += 'Safe Attachments' }
        if (-not $mdoAntiPhishLoaded)  { $mdoFailedStages += 'Anti-Phishing' }
        $mdoIncompleteMsg = "MDO coverage INCOMPLETE (failed: $($mdoFailedStages -join ', ')) -- MDO policy scope treated as unmeasured for this run."
        if ($mdoInnerFailedStages.Count -or $mdoOuterFailedStages.Count) {
            Write-Host "  $mdoIncompleteMsg" -ForegroundColor Yellow
            Write-Log $mdoIncompleteMsg -Level WARN
        }
        # FU-01 residual: ONE rollup entry for the stages whose failure was per-rule only. A
        # stage that also failed at its outer catch already contributed a more specific entry
        # naming the cmdlet exception, so it is excluded rather than reported twice -- and the
        # rollup entry names ONLY the inner-only stages (cubic PR #188 P2: reusing the full
        # $mdoIncompleteMsg on a mixed run repeated the outer stage its own entry already
        # covers). `$null -ne` guard, never bare truthiness: an empty [List[string]] coerces
        # to $false (PR #56, swept by SkippedWarningsGuard.Tests.ps1).
        $mdoInnerOnlyStages = @($mdoFailedStages | Where-Object {
            $mdoInnerFailedStages.Contains($_) -and -not $mdoOuterFailedStages.Contains($_)
        })
        if ($mdoInnerOnlyStages.Count -gt 0 -and $null -ne $SkippedWarnings) {
            [void]$SkippedWarnings.Add("MDO coverage INCOMPLETE (failed: $($mdoInnerOnlyStages -join ', ')) -- MDO policy scope treated as unmeasured for this run.")
        }
    }

    return @{
        MdoCoverageByUpn     = $lkpMdoCoverageByUpn
        MdoPolicyDomains     = $mdoPolicyDomains
        MdoAllTenantSources  = $mdoAllTenantSources
        MdoCoverageChecked   = $mdoCoverageChecked
        MdoBuiltInLoaded     = $mdoBuiltInLoaded
        MdoPresetLoaded      = $mdoPresetLoaded
        MdoSafeLinksLoaded   = $mdoSafeLinksLoaded
        MdoSafeAttachLoaded  = $mdoSafeAttachLoaded
        MdoAntiPhishLoaded   = $mdoAntiPhishLoaded
        AtpSpoTeamsOdbEnabled = $atpSpoTeamsOdbEnabled
        AtpPolicyLoaded      = $atpPolicyLoaded
    }
}

# The function list is positional on purpose. PSScriptAnalyzer 1.25.0 resolves a named Export-ModuleMember parameter with
# CommandInfo.ResolveParameter from two rules that run in parallel, and one of them can then throw a NullReferenceException.
# The positional form exports the same functions (Function is the first positional parameter) and the analyzer still reads the names.
Export-ModuleMember Get-ExoData, Get-UnifiedAuditLogIngestionState
