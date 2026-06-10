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
            # Explicit Category: the engine default would fill 'Unlicensed Data Risk', leaving
            # the heatmap's 'Inactive Mailbox' tile permanently empty.
            $rec.Category = 'Inactive Mailbox'
            $rec.Text = "Mailbox (${mbSizeMB} MB) is unlicensed and on Litigation Hold -- retained as an Inactive Mailbox for eDiscovery at no cost."
            $rec.Savings = 0
            $results = [System.Collections.Generic.List[Recommendation]]::new()
            $results.Add($rec)
            if ($hasOrphanedOD) {
                $rec2 = [Recommendation]::new()
                $rec2.Tag = 'UNLICENSED_OD_DATA'
                $rec2.Text = "OneDrive: ${odStorageMB} MB present. Litigation Hold protects the mailbox but not OneDrive -- unlicensed OneDrive accounts become read-only after 60 days and are archived after 93 days; without Microsoft 365 Archive billing the data then enters deletion (retention policies and holds are honored), and after 12 months of unpaid archive it may be deleted regardless of holds."
                $rec2.Savings = 0; $rec2.Confidence = 'High'; $rec2.Tier = 1
                $results.Add($rec2)
            }
            return $results.ToArray()
        }

        $dataDetails = @()
        if ($hasOrphanedMail) { $dataDetails += "Mailbox: ${mbSizeMB} MB" }
        if ($hasOrphanedOD)   { $dataDetails += "OneDrive: ${odStorageMB} MB" }
        $rec.Text = "$($dataDetails -join '; ') present on an unlicensed account. Mailbox data is permanently deleted 30 days after license removal; unlicensed OneDrive data becomes read-only after 60 days and is archived after 93 days, then enters deletion unless Microsoft 365 Archive billing is enabled. Options: back up the data, convert to a Shared Mailbox, or re-license."
        $rec.Savings = 0
        return $rec
    }
}
