# ExoCollection.psm1 - Defender for Office 365 policy coverage evaluation
# Extracted from M365-LOA.ps1 lines 2319-2770
# Contains: MDO Built-in Protection, Preset policies, Safe Links/Attachments,
#           Anti-Phishing rules, per-UPN coverage mapping.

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

    if (-not $ExoConnected) {
        if ($SkipEXO) {
            Write-Host "  MDO policy coverage skipped (-SkipEXO)." -ForegroundColor DarkGray
            if ($SkippedWarnings) { [void]$SkippedWarnings.Add("MDO policy coverage - skipped (-SkipEXO)") }
        } else {
            Write-Host "  MDO policy coverage skipped (EXO not connected)." -ForegroundColor DarkGray
        }

        return @{
            MdoCoverageByUpn     = $lkpMdoCoverageByUpn
            MdoPolicyDomains     = $mdoPolicyDomains
            MdoAllTenantSources  = $mdoAllTenantSources
            MdoCoverageChecked   = $mdoCoverageChecked
        }
    }

    Write-Host "`n[7b/12] Evaluating Defender for Office 365 policy coverage ..." -ForegroundColor Cyan
    Write-Log "[7b/12] Evaluating Defender for Office 365 policy coverage"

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

    # ── Group member cache with circuit breaker ──
    $script:__mdoGroupMemberCache = @{}
    function Get-GroupMemberUpns {
        param([string]$GroupId)
        if (-not $GroupId) { return ,[System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
        if ($script:__mdoGroupMemberCache.ContainsKey($GroupId)) { return ,$script:__mdoGroupMemberCache[$GroupId] }
        $set = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
        $success = $false
        try {
            $memberCount = $null
            try {
                $countUri = "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMembers/`$count"
                $memberCount = Invoke-MgGraphRequest -Method GET -Uri $countUri -Headers @{ 'ConsistencyLevel' = 'eventual' }
            } catch { }
            if ($null -ne $memberCount -and [int]$memberCount -gt 10000) {
                Write-Log "Group $GroupId is massive ($memberCount members). Using [ALL_TENANT] marker." -Level WARN
                [void]$set.Add("[ALL_TENANT]")
                $script:__mdoGroupMemberCache[$GroupId] = $set
                return ,$set
            }
            $uri = "https://graph.microsoft.com/v1.0/groups/$GroupId/transitiveMembers/microsoft.graph.user?`$select=userPrincipalName&`$top=999"
            while ($uri) {
                $resp = Invoke-GraphWithRetry -Method GET -Uri $uri
                foreach ($m in $resp['value']) {
                    $mUpn = $m['userPrincipalName']
                    if ($mUpn) { [void]$set.Add($mUpn.ToLower()) }
                }
                $uri = $resp['@odata.nextLink']
            }
            $success = $true
        } catch { }
        if ($success) { $script:__mdoGroupMemberCache[$GroupId] = $set }
        return ,$set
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

    function Resolve-RecipientObjectId {
        param([string]$Identity)
        try {
            $r = Get-EXORecipient -Identity $Identity -ErrorAction Stop
            if ($r.ExternalDirectoryObjectId) { return $r.ExternalDirectoryObjectId.ToString() }
        } catch { }
        return $null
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
        $arr = Get-RulePropArray -Rule $Rule -PropName 'SentTo'
        for ($i = 0; $i -lt $arr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $arr[$i]; foreach ($smtp in $smtps) { [void]$included.Add($smtp) } }
        $arr = Get-RulePropArray -Rule $Rule -PropName 'SentToMemberOf'
        for ($i = 0; $i -lt $arr.Length; $i++) { $smtps = Resolve-IdentityToMailboxSmtps -Identity $arr[$i]; foreach ($smtp in $smtps) { [void]$included.Add($smtp) } }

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
        if ($included.Count -eq 0) { return ,$included }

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

    # ── 1) Built-in protection ──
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
        Write-Log "MDO Built-in Protection evaluation failed" -Level ERROR -ErrorRecord $_
        Write-Warning "    MDO Built-in Protection failed: $($_.Exception.Message)"
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Built-in Protection - $($_.Exception.Message)") }
    }

    # ── 2) Preset security policy rules ──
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
            } catch { Write-Log "MDO Preset rule evaluation failed: $($_.Exception.Message)" -Level WARN }
        }
    } catch {
        Write-Log "MDO Preset Security Policy evaluation failed" -Level ERROR -ErrorRecord $_
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Preset Security Policies - $($_.Exception.Message)") }
    }

    # ── 3) Custom Safe Links rules ──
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
            } catch { Write-Log "MDO Safe Links rule evaluation failed: $($_.Exception.Message)" -Level WARN }
        }
    } catch {
        Write-Log "MDO Safe Links evaluation failed" -Level ERROR -ErrorRecord $_
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Safe Links rules - $($_.Exception.Message)") }
    }

    # ── 4) Custom Safe Attachments rules ──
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
            } catch { Write-Log "MDO Safe Attachments rule evaluation failed: $($_.Exception.Message)" -Level WARN }
        }
    } catch {
        Write-Log "MDO Safe Attachments evaluation failed" -Level ERROR -ErrorRecord $_
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Safe Attachments rules - $($_.Exception.Message)") }
    }

    # ── 5) Custom Anti-Phishing rules ──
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
            } catch { Write-Log "MDO Anti-Phishing rule evaluation failed: $($_.Exception.Message)" -Level WARN }
        }
    } catch {
        Write-Log "MDO Anti-Phishing evaluation failed" -Level ERROR -ErrorRecord $_
        if ($SkippedWarnings) { [void]$SkippedWarnings.Add("MDO Anti-Phishing rules - $($_.Exception.Message)") }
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

    $mdoCoverageChecked = $true
    Write-Host "  MDO coverage mapped for $($lkpMdoCoverageByUpn.Count) mailbox(es)." -ForegroundColor Green
    Write-Log "MDO coverage: $($lkpMdoCoverageByUpn.Count) total, $($mdoAllTenantSources.Count) tenant-wide source(s)"

    return @{
        MdoCoverageByUpn     = $lkpMdoCoverageByUpn
        MdoPolicyDomains     = $mdoPolicyDomains
        MdoAllTenantSources  = $mdoAllTenantSources
        MdoCoverageChecked   = $mdoCoverageChecked
    }
}

Export-ModuleMember -Function Get-ExoData
