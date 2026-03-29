# 155-UnlicensedData.ps1 — Unlicensed user with orphaned data
# Source: M365-LOA.ps1 lines 4213-4260
@{
    Tag = 'UNLICENSED_DATA'; Category = 'Unlicensed Data Risk'; Tier = 1; Confidence = 'High'; Priority = 155
    DependsOn = @()
    Evaluate = {
        param([UserContext]$ctx, $priorResults, [hashtable]$tenant)
        if ($ctx.IsLicensed) { return $null }
        if ($ctx.IsSharedMailbox) { return $null }
        if ($ctx.IsRoomOrEquipment) { return $null }

        $mbSizeMB = $ctx.MailboxSizeMB
        $odStorageMB = $ctx.ODStorageMB
        $hasOrphanedMail = ($null -ne $mbSizeMB -and $mbSizeMB -gt 0)
        $hasOrphanedOD   = ($null -ne $odStorageMB -and $odStorageMB -gt 0)
        if (-not $hasOrphanedMail -and -not $hasOrphanedOD) { return $null }

        $rec = [Recommendation]::new()
        $rec.Tier = 1; $rec.Confidence = 'High'

        if ($hasOrphanedMail -and $ctx.IsLitigationHold) {
            $rec.Tag = 'INACTIVE_MAILBOX_FREE'
            $rec.Text = "INACTIVE MAILBOX (FREE) - Mailbox (${mbSizeMB} MB) is unlicensed but on Litigation Hold. Safely archived as an 'Inactive Mailbox' for eDiscovery at no cost."
            $rec.Savings = 0
            $results = [System.Collections.Generic.List[Recommendation]]::new()
            $results.Add($rec)
            if ($hasOrphanedOD) {
                $rec2 = [Recommendation]::new()
                $rec2.Tag = 'UNLICENSED_OD_DATA'
                $rec2.Text = "UNLICENSED WITH DATA - OneDrive: ${odStorageMB} MB. Litigation Hold protects the mailbox but NOT OneDrive. Microsoft deletes unlicensed OneDrive data after the tenant retention period (default: 30 days)."
                $rec2.Savings = 0; $rec2.Confidence = 'High'; $rec2.Tier = 1
                $results.Add($rec2)
            }
            return $results.ToArray()
        }

        $dataDetails = @()
        if ($hasOrphanedMail) { $dataDetails += "Mailbox: ${mbSizeMB} MB" }
        if ($hasOrphanedOD)   { $dataDetails += "OneDrive: ${odStorageMB} MB" }
        $rec.Text = "UNLICENSED WITH DATA - $($dataDetails -join '; '). Microsoft deletes unlicensed mailbox and OneDrive data after the tenant retention period (default: 30 days). Consider backing up, converting to a Shared Mailbox, or re-licensing."
        $rec.Savings = 0
        return $rec
    }
}
