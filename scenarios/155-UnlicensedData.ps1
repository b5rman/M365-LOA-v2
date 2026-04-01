# 155-UnlicensedData.ps1 - Unlicensed user with orphaned data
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
            $rec.Text = "Mailbox (${mbSizeMB} MB) is unlicensed and on Litigation Hold -- retained as an Inactive Mailbox for eDiscovery at no cost."
            $rec.Savings = 0
            $results = [System.Collections.Generic.List[Recommendation]]::new()
            $results.Add($rec)
            if ($hasOrphanedOD) {
                $rec2 = [Recommendation]::new()
                $rec2.Tag = 'UNLICENSED_OD_DATA'
                $rec2.Text = "OneDrive: ${odStorageMB} MB present. Litigation Hold protects the mailbox but not OneDrive -- Microsoft deletes unlicensed OneDrive data after the tenant retention period (default: 30 days)."
                $rec2.Savings = 0; $rec2.Confidence = 'High'; $rec2.Tier = 1
                $results.Add($rec2)
            }
            return $results.ToArray()
        }

        $dataDetails = @()
        if ($hasOrphanedMail) { $dataDetails += "Mailbox: ${mbSizeMB} MB" }
        if ($hasOrphanedOD)   { $dataDetails += "OneDrive: ${odStorageMB} MB" }
        $rec.Text = "$($dataDetails -join '; ') present on an unlicensed account. Microsoft purges this data after the tenant retention period (default: 30 days). Options: back up the data, convert to a Shared Mailbox, or re-license."
        $rec.Savings = 0
        return $rec
    }
}
