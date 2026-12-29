# Loaded only by the disposable capture worker. Supply inventory and observations,
# never question keys, eligibility, report text, prices or a safety verdict.
function Set-IndividualFixture($Fixture,$Tree,[ValidateSet('Pair','Measured','Access','Complete','Withheld','Dependent','Membership')]$Case) {
    $id=$Fixture.Users[7]
    if ($Case -eq 'Membership') {
        # Three active accounts share a single unread exclusion. Neither their
        # findings nor any outcome are injected. Leave the unrelated seats alone.
        $inv=$Fixture.Inventory
        $Fixture.Policies[0].conditions.users.excludeUsers=@(
            $Fixture.Policies[0].conditions.users.excludeUsers | Where-Object { $_ -ne $inv.LkpUserObj[$id].Id }
        )
        foreach ($i in 3,4) {
            $other=$Fixture.Users[$i]
            $inv.UserLicenseMap[$other]='STANDARDPACK'
            $inv.LkpUserObj[$other].UserType='Member'
            foreach ($kind in 'M365App','Email','Teams','Mailbox') {
                $Fixture.Lookups[$kind][$other]=$Fixture.Lookups[$kind][$id].PSObject.Copy()
            }
        }
        foreach ($sku in $inv.SubscribedSkus) {
            if ($sku.SkuPartNumber -in 'POWER_BI_PRO','STANDARDPACK') {
                $sku.ConsumedUnits=3
                $sku.PrepaidUnits.Enabled=3
            }
        }
        return
    }
    if ($Case -in 'Pair','Measured') {
        # Isolate a zero-cost routing question on the existing synthetic suite.
        # This is a test of the review path, not evidence that the actual suite includes voice.
        # The real add-on on the third seat stays subject to the normal safeguards.
        function global:Get-PilotCatalogue {
            param($ScriptRoot)
            $data=Helpers\Initialize-SkuData -ScriptRoot $ScriptRoot
            if (!$data.TeamsPhoneSkus.Add('STANDARDPACK')) { throw 'Synthetic phone input already present' }
            $data
        }
        Set-Alias Initialize-SkuData Get-PilotCatalogue -Scope Global
        if ($Case -eq 'Measured') {
            $Fixture.Lookups.SharePoint[$id]=[pscustomobject]@{
                'Viewed Or Edited File Count'=0;'Shared Internally File Count'=0
                'Shared Externally File Count'=0;'Visited Page Count'=0
            }
            function global:Get-PilotReports {
                @{ReportLoadStatus=@{emailActivity=$true;teamsActivity=$true;oneDriveActivity=$true
                    sharePointActivity=$true;m365AppDetail=$true;activeUserDetail=$true};copilotTrend=@()}
            }
            function global:Get-PilotCalls {
                @{UserPstnProfile=@{};PstnDataLoaded=$true;PstnDataComplete=$true
                    DirectRoutingLoaded=$true;PstnDirectRoutingComplete=$true;PstnWindowDays=90}
            }
            Set-Alias Get-GraphReports Get-PilotReports -Scope Global
            Set-Alias Get-PstnData Get-PilotCalls -Scope Global
        }
        return
    }

    $Fixture.Inventory.UserLicenseMap[$id]='SPE_E5'
    $Fixture.Inventory.SubscribedSkus[-1].SkuPartNumber='SPE_E5'
    $Fixture.Lookups.M365App[$id]=[pscustomobject]@{'Word (Windows)'='Yes'}
    $Fixture.Lookups.Teams[$id]|Add-Member -NotePropertyName 'Call Count' -NotePropertyValue 1
    # One observed label distinguishes this from the unrelated Purview advice control.
    $Fixture.PilotLabel=$Case -ne 'Dependent'
    $Fixture.AccessComplete=$Case -eq 'Complete'
    function global:Get-PilotAccess {
        $pbi=Get-ReviewPowerBi
        $events=foreach ($index in 0,7) {
            [pscustomobject]@{UserId=$global:CaTest.Users[$index];Activity='ViewReport';IsSuccess=$true
                WorkspaceId='fixture';DatasetId='';CreationTime='2026-12-01T10:00:00Z'}
        }
        $pbi.PbiActivityProfile=ConvertTo-PbiUserProfile -Rows $events
        if ($global:CaTest.AccessComplete) {
            $pbi.PbiActivityComplete=$true
            $pbi.PbiActivityDaysRead=27
        }
        $pbi
    }
    Set-Alias Get-PbiData Get-PilotAccess -Scope Global
    if ($Case -eq 'Withheld') {
        # Omit an input from the disposable copy only. Neither viewer may be charged.
        $path="$Tree/data/M365SkuPricing.csv"
        $lines=Get-Content $path
        if (@($lines -cmatch '^PBI_PREMIUM_PER_USER_ADDON,').Count -ne 1) {throw 'Expected one price'}
        $lines -cnotmatch '^PBI_PREMIUM_PER_USER_ADDON,'|Set-Content $path
    }
}
