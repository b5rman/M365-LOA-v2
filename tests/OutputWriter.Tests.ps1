# OutputWriter.Tests.ps1 -- Pester tests for OutputWriter.psm1
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force

    function New-MinimalUserContext {
        <#
        .SYNOPSIS
            Creates a minimal [UserContext] with sensible defaults for testing.
        #>
        param(
            [string]$UPN = 'test@contoso.com',
            [bool]$IsLicensed = $true,
            [decimal]$AnnualCost = 432.00,
            [decimal]$MonthlyCost = 36.00,
            [string]$AssignedSkus = 'SPE_E3',
            [string]$LicenseFriendly = 'Microsoft 365 E3'
        )
        $ctx = [UserContext]::new()
        $ctx.UPN = $UPN
        $ctx.DisplayName = 'Test User'
        $ctx.Department = 'IT'
        $ctx.UserType = 'Member'
        $ctx.IsAccountEnabled = $true
        $ctx.IsLicensed = $IsLicensed
        $ctx.AssignedSkus = $AssignedSkus
        $ctx.LicenseFriendly = $LicenseFriendly
        $ctx.SkuList = @($AssignedSkus)
        $ctx.MonthlyCost = $MonthlyCost
        $ctx.AnnualCost = $AnnualCost
        $ctx.LicenseAssignmentPath = 'Direct'
        $ctx.OverlappingSkus = ''
        $ctx.LicenseGroups = ''
        $ctx.LicenseErrors = ''
        $ctx.AdminRoles = ''
        $ctx.AdminPrivilegeLevel = ''
        $ctx.PimEligibleRoles = ''
        $ctx.PimActiveRoles = ''
        $ctx.RiskPolicies = ''
        $ctx.MdoPolicyCoverage = ''
        $ctx.DesktopApps = @()
        $ctx.WebApps = @()
        $ctx.MobileApps = @()
        $ctx.ActivatedPlatforms = ''
        $ctx.ActivatedProducts = ''
        $ctx.EmailClientsStr = ''
        $ctx.TeamsPlatStr = ''
        $ctx.ArchiveStatus = ''
        $ctx.AutoExpandingArchive = $false
        $ctx.MissingDataSourcesStr = ''
        $ctx.CopilotActiveApps = ''
        $ctx.CpcStatus = ''
        $ctx.MailboxType = ''
        $ctx.HasUnknownSku = $false
        return $ctx
    }

    function New-MinimalSkuInventoryData {
        @{
            LkpCloudPcType       = @{}
            LkpCloudPcLastActive = @{}
            LkpCloudPcDeviceName = @{}
            CloudLicensingData   = $null
            UserDisabledPlansMap = @{}
        }
    }
}

Describe 'Build-UserRow' {
    Context 'Column contract' {
        It 'Returns PSCustomObject with 108 properties' {
            # 103 -> 104 in spec D item D3: column 104 'Power BI Entitlement'.
            # 104 -> 105 on 2026-09-07: column 105 'Guest Invitation'.
            # 105 -> 106: column 106 'Archive Size (MB)'.
            # 106 -> 107 on 2026-10-12 (tenant spend): column 107 'Unassessed Licence Cost (EUR)'.
            # 107 -> 108 on 2026-10-12 (the second owner decision): column 108 'Unassessed Licence Claimed (EUR)'.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $propCount = ($row.PSObject.Properties | Measure-Object).Count
            $propCount | Should -Be 108
        }

        It 'Emits Unassessed Licence Cost (EUR) as column 107: the context''s UnassessedAnnualCost, unconditionally, 0 for an account that holds no Dynamics 365 app licence' {
            # The CSV header is derived from ROW ZERO only, so a conditional column would vanish from the whole file
            # depending on which row sorted first. 'Annual License Cost (EUR)' keeps its name and is the ASSESSABLE
            # cost; this column carries what the audit counts in spend and never assesses.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.PSObject.Properties.Name | Should -Contain 'Unassessed Licence Cost (EUR)'
            $row.'Unassessed Licence Cost (EUR)' | Should -Be 0
            $row.PSObject.Properties.Name[-2] | Should -Be 'Unassessed Licence Cost (EUR)' -Because 'column 107 is the last but one: column 108 appends after it'
            # CONTROL: the same builder, a context that holds a Dynamics 365 app licence.
            $held = New-MinimalUserContext
            $held.AnnualCost = [decimal]476.04
            $held.UnassessedAnnualCost = [decimal]1092.00
            $heldRow = Build-UserRow -Context $held -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $heldRow.'Unassessed Licence Cost (EUR)' | Should -Be 1092.00
            $heldRow.'Annual License Cost (EUR)' | Should -Be 476.04 -Because 'the assessable cost is its own figure, not the sum of the two'
        }

        It 'Emits Unassessed Licence Claimed (EUR) as column 108: unconditionally, 0 on a row that claims nothing, the last column (2026-10-12, the second owner decision)' {
            # Same row-zero rule as every column since 99: the CSV header comes from the first row alone, so a conditional column would vanish from the whole
            # file when the first row to sort claimed nothing. Column 107 keeps the whole Dynamics cost (it is still in the spend); column 108 is the part of it
            # the row BOOKS, which is what lifts the cap.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.PSObject.Properties.Name | Should -Contain 'Unassessed Licence Claimed (EUR)'
            $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
            $row.PSObject.Properties.Name[-1] | Should -Be 'Unassessed Licence Claimed (EUR)' -Because 'column 108 is the last one: an append'
            # CONTROL: an account that holds a Dynamics licence but whose cards claim none still reads 0 here, and 1,092.00 in column 107.
            $held = New-MinimalUserContext
            $held.UnassessedAnnualCost = [decimal]1092.00
            $heldRow = Build-UserRow -Context $held -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $heldRow.'Unassessed Licence Cost (EUR)' | Should -Be 1092.00
            $heldRow.'Unassessed Licence Claimed (EUR)' | Should -Be 0 -Because 'a Dynamics licence that no card claims is counted in the spend and booked nowhere'
        }

        It 'Emits a Mailbox Location column so the hybrid population is visible in the report' {
            <#
            The classification already drives whether a card asks about litigation hold, but it
            lived only in memory and was thrown away at the end of the run -- on the tenant that
            motivated this, 175 licensed users hold an Exchange entitlement with no Exchange
            Online mailbox and that fact reached no deliverable at all.

            It is also the structured replacement for RemediationEngine's prose-grep: keying a
            decision off a column rather than off a sentence is the PR #116 lesson.
            #>
            $ctx = New-MinimalUserContext
            $ctx.MailboxLocation = 'OnPremises'
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Mailbox Location' | Should -Be 'OnPremises'
        }

        It 'Emits Mailbox Location unconditionally, including the Unknown default' {
            # Export-LicenseOptimizationCsv derives the whole file's header from ROW ZERO only,
            # and the orchestrator sorts rows before export -- so a conditionally-emitted
            # property would vanish from the entire CSV, silently, depending on who sorts first.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.PSObject.Properties.Name | Should -Contain 'Mailbox Location'
            $row.'Mailbox Location' | Should -Be 'Unknown'
        }

        It 'Appends Mailbox Location after Savings Breakdown (append, never insert)' {
            # Every positional test in this file is relative-by-name for a reason: an INSERT
            # shifts them all. Pin the append so a future edit cannot quietly become an insert.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $names = $row.PSObject.Properties.Name
            [array]::IndexOf($names, 'Mailbox Location') | Should -Be ([array]::IndexOf($names, 'Savings Breakdown') + 1)
        }

        It 'Emits the four Power BI activity columns unconditionally, at their unmeasured defaults' {
            <#
            Same contract as 'Mailbox Location' above, and the same reason: the CSV header is
            derived from ROW ZERO only and the orchestrator sorts rows before export, so a
            conditionally-emitted property vanishes from the entire file depending on who
            sorts first.

            The DEFAULTS are the load-bearing part. 'Unmeasured' / '' is not the same fact as
            'None' / 0: the first means the Power BI activity log was never collected (the
            Fabric read-only-admin-API setting is off, the tenant has no Power BI, the
            collection failed, or -SkipPbiActivity), the second means the log WAS read and
            this account appears nowhere in it -- which is a finding. A default of 'None'/0
            here would let every -SkipPbiActivity run read as a tenant-wide measured absence.
            #>
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            foreach ($col in @('Power BI Role', 'Power BI Events', 'Power BI Last Activity', 'Power BI Clients')) {
                $row.PSObject.Properties.Name | Should -Contain $col
            }
            $row.'Power BI Role'          | Should -Be 'Unmeasured'
            $row.'Power BI Events'        | Should -Be ''
            $row.'Power BI Last Activity' | Should -Be ''
            $row.'Power BI Clients'       | Should -Be ''
        }

        It 'Round-trips measured Power BI values, including a measured ZERO event count' {
            # A measured zero must survive as 0 and never collapse to the unmeasured sentinel.
            # PbiEventCount is [object] ([int] or ''), so `-ne ''` is the wrong test for it in
            # production code -- PowerShell coerces '' to the left operand's type and
            # `0 -ne ''` is $false (PR #208's class). This pins the value the column carries.
            $ctx = New-MinimalUserContext
            $ctx.PbiRole = 'Viewer'
            $ctx.PbiEventCount = 14
            $ctx.PbiLastActivityUtc = '2026-08-20T10:00:00Z'
            $ctx.PbiClients = 'Power BI Mobile; Power BI Web'
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Power BI Role'          | Should -Be 'Viewer'
            $row.'Power BI Events'        | Should -Be 14
            $row.'Power BI Last Activity' | Should -Be '2026-08-20T10:00:00Z'
            $row.'Power BI Clients'       | Should -Be 'Power BI Mobile; Power BI Web'

            $measuredZero = New-MinimalUserContext
            $measuredZero.PbiRole = 'None'
            $measuredZero.PbiEventCount = 0
            $zeroRow = Build-UserRow -Context $measuredZero -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $zeroRow.'Power BI Role'   | Should -Be 'None'
            $zeroRow.'Power BI Events' | Should -Be 0
            $zeroRow.'Power BI Events' | Should -Not -Be ''
        }

        It 'Appends the Power BI columns after Mailbox Location, in order and consecutively' {
            # Relative-by-name (this file's convention) so an insert anywhere earlier cannot
            # quietly satisfy it, and consecutive so a later column cannot be wedged between.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $names = $row.PSObject.Properties.Name
            $base = [array]::IndexOf($names, 'Mailbox Location')
            $base | Should -BeGreaterThan -1
            [array]::IndexOf($names, 'Power BI Role')          | Should -Be ($base + 1)
            [array]::IndexOf($names, 'Power BI Events')        | Should -Be ($base + 2)
            [array]::IndexOf($names, 'Power BI Last Activity') | Should -Be ($base + 3)
            [array]::IndexOf($names, 'Power BI Clients')       | Should -Be ($base + 4)
            # Column 104 (spec D item D3) appends after them, keeping this an append.
            [array]::IndexOf($names, 'Power BI Entitlement')   | Should -Be ($base + 5)
            # Column 105 (2026-09-07) appends after that.
            [array]::IndexOf($names, 'Guest Invitation')       | Should -Be ($base + 6)
            [array]::IndexOf($names, 'Archive Size (MB)')       | Should -Be ($base + 7)
            # Column 107 (2026-10-12, tenant spend) appends after that.
            [array]::IndexOf($names, 'Unassessed Licence Cost (EUR)') | Should -Be ($base + 8)
            # Column 108 (2026-10-12, the second owner decision) appends after that.
            [array]::IndexOf($names, 'Unassessed Licence Claimed (EUR)') | Should -Be ($base + 9)
            # And they are the LAST nine, so this stays an append rather than an insert.
            $names.Count | Should -Be ($base + 10)
        }

        It 'emits Archive Size after Guest Invitation for a trimmed context that lacks the property' {
            $source = New-MinimalUserContext
            $trimmed = [ordered]@{}
            foreach ($property in $source.PSObject.Properties) {
                if ($property.Name -ne 'ArchiveSizeMB') { $trimmed[$property.Name] = $property.Value }
            }
            $trimmedContext = [pscustomobject]$trimmed
            $trimmedContext.PSObject.Properties.Name | Should -Not -Contain 'ArchiveSizeMB'

            $row = Build-UserRow -Context $trimmedContext -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)

            $names = $row.PSObject.Properties.Name
            [array]::IndexOf($names, 'Archive Size (MB)') | Should -Be ([array]::IndexOf($names, 'Guest Invitation') + 1)
            $row.'Archive Size (MB)' | Should -BeNullOrEmpty
        }

        It 'preserves known archive sizes on rows, including measured zero' {
            foreach ($value in @([decimal]0, [decimal]12.5)) {
                $ctx = New-MinimalUserContext
                $ctx.ArchiveSizeMB = $value
                $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
                $row.'Archive Size (MB)' | Should -BeOfType ([decimal])
                $row.'Archive Size (MB)' | Should -Be $value
            }
        }

        It 'Emits the Guest Invitation column unconditionally: B2B invited / Internal on a guest, blank on a member' {
            <#
            Column 105 (2026-09-07). The value is the ONLY place the CSV says whether a guest
            was invited from another organisation -- the fact 125-GuestReview reads to price,
            or not price, a replacement mailbox plan -- so all three states must reach the
            file as distinct values, and the column must exist on every row: the header is
            derived from row ZERO, and the orchestrator sorts rows before export.
            #>
            $b2b = New-MinimalUserContext
            $b2b.IsGuest = $true; $b2b.UserType = 'Guest'; $b2b.IsB2BInvitedGuest = $true
            $rowB2b = Build-UserRow -Context $b2b -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $rowB2b.PSObject.Properties.Name | Should -Contain 'Guest Invitation'
            $rowB2b.'Guest Invitation' | Should -BeExactly 'B2B invited'

            $internal = New-MinimalUserContext
            $internal.IsGuest = $true; $internal.UserType = 'Guest'; $internal.IsB2BInvitedGuest = $false
            $rowInt = Build-UserRow -Context $internal -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $rowInt.'Guest Invitation' | Should -BeExactly 'Internal'

            # A member is blank even when the flag is (wrongly) set: the column is a GUEST
            # classification, and IsGuest is the gate.
            $member = New-MinimalUserContext
            $member.IsGuest = $false; $member.IsB2BInvitedGuest = $true
            $rowMem = Build-UserRow -Context $member -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $rowMem.PSObject.Properties.Name | Should -Contain 'Guest Invitation' -Because 'the column exists on a member row too, or the header loses it'
            $rowMem.'Guest Invitation' | Should -BeExactly ''

            # The class default: a context nobody classified is a member, so blank.
            $bare = New-MinimalUserContext
            $bareRow = Build-UserRow -Context $bare -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $bareRow.'Guest Invitation' | Should -BeExactly ''
        }

        It 'Emits the Power BI Entitlement column unconditionally, in each of its three states' {
            <#
            Spec D item D3, CSV column 104. The three states are not decoration: both
            dashboards hide the Power BI activity block on the CONJUNCTION of a measured
            absence and a DETERMINED 'No', so 'Unknown' (an uncatalogued SKU) and 'No' (a
            real determination) must reach the CSV as different values or the gate cannot
            tell them apart.

            UNCONDITIONAL is the other half. Export-LicenseOptimizationCsv derives the whole
            file's header from row ZERO, and the orchestrator sorts rows before export -- so
            a property emitted only for some rows vanishes from the entire CSV depending on
            which row happened to sort first. That is why the column needs no Missing-Data
            token either: the undetermined state is carried IN the value.
            #>
            foreach ($state in @('Yes', 'No', 'Unknown')) {
                $ctx = New-MinimalUserContext
                $ctx.PbiEntitlement = $state
                $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
                $row.PSObject.Properties.Name | Should -Contain 'Power BI Entitlement'
                $row.'Power BI Entitlement' | Should -BeExactly $state
            }
            # The class default is 'Unknown', NOT 'No' -- a context nobody folded has
            # determined nothing, and 'No' is what makes a dashboard hide evidence.
            $bare = New-MinimalUserContext
            $bareRow = Build-UserRow -Context $bare -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $bareRow.'Power BI Entitlement' | Should -BeExactly 'Unknown'
        }

        It 'Archive Status and Auto-Expanding Archive appear after Compliance Coverage' {
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $names = $row.PSObject.Properties.Name
            $complianceIdx = [array]::IndexOf($names, 'Compliance Coverage')
            $archiveIdx    = [array]::IndexOf($names, 'Archive Status')
            $autoExpandIdx = [array]::IndexOf($names, 'Auto-Expanding Archive')
            # Archive Status and Auto-Expanding Archive must come after Compliance Coverage
            $archiveIdx    | Should -BeGreaterThan $complianceIdx
            $autoExpandIdx | Should -BeGreaterThan $complianceIdx
            # They should be immediately after Compliance Coverage (positions 88-89 in 0-indexed 87-88)
            $archiveIdx    | Should -Be ($complianceIdx + 1)
            $autoExpandIdx | Should -Be ($complianceIdx + 2)
        }

        It 'Emits a CA Policy Scope column sourced from ctx.CaPolicies (general/P1 CA, not Risk-based)' {
            $ctx = New-MinimalUserContext
            $ctx.CaPolicies  = 'Require MFA; Block legacy auth'
            $ctx.RiskPolicies = 'Risk-High-CA'   # must NOT leak into the new column
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $names = $row.PSObject.Properties.Name
            $names | Should -Contain 'CA Policy Scope'
            $row.'CA Policy Scope' | Should -Be 'Require MFA; Block legacy auth'
            # It is a DISTINCT column from the pre-existing Risk-based CA Policies column.
            $row.'Risk-based CA Policies' | Should -Be 'Risk-High-CA'
            $row.'CA Policy Scope' | Should -Not -Be $row.'Risk-based CA Policies'
        }

        It 'Places CA Policy Scope after Assessment Tier (appended, not inserted)' {
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $names = $row.PSObject.Properties.Name
            [array]::IndexOf($names, 'CA Policy Scope') | Should -Be ([array]::IndexOf($names, 'Assessment Tier') + 1)
        }

        It 'Emits a DLP User Scope column that is empty when no -ComplianceData is passed (measured-zero shape)' {
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.PSObject.Properties.Name | Should -Contain 'DLP User Scope'
            $row.'DLP User Scope' | Should -Be ''
        }

        It 'Formats DLP User Scope as policies then bracketed workloads for a UPN present in ComplianceData.DlpUserScope' {
            $ctx = New-MinimalUserContext   # UPN = test@contoso.com (lowercase, matches DlpUserScope keying)
            $pol = [System.Collections.Generic.List[string]]::new(); $pol.Add('DLP-Finance'); $pol.Add('DLP-HR')
            $wl  = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); [void]$wl.Add('Exchange'); [void]$wl.Add('Teams Chat')
            $compData = @{ DlpUserScope = @{ 'test@contoso.com' = @{ Policies = $pol; Workloads = $wl } } }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData) -ComplianceData $compData
            $row.'DLP User Scope' | Should -Match '^DLP-Finance; DLP-HR \['
            $row.'DLP User Scope' | Should -Match 'Exchange'
            $row.'DLP User Scope' | Should -Match 'Teams Chat'
            $row.'DLP User Scope' | Should -Match '\]$'
        }

        It 'Leaves DLP User Scope empty when the UPN is absent from a populated DlpUserScope (measured zero, not this user)' {
            $ctx = New-MinimalUserContext
            $compData = @{ DlpUserScope = @{ 'someone-else@contoso.com' = @{ Policies = @('DLP-X'); Workloads = @('OneDrive') } } }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData) -ComplianceData $compData
            $row.'DLP User Scope' | Should -Be ''
        }

        It 'Places DLP User Scope immediately after CA Policy Scope' {
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $names = $row.PSObject.Properties.Name
            [array]::IndexOf($names, 'DLP User Scope') | Should -Be ([array]::IndexOf($names, 'CA Policy Scope') + 1)
        }
    }

    Context 'Savings calculations' {
        It 'Caps per-user savings at AnnualCost' {
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec1 = [Recommendation]::new()
            $rec1.Tag = 'DUPLICATE'
            $rec1.Text = 'DUPLICATE - test overlap'
            $rec1.Savings = 300.00
            $rec1.Tier = 2
            $rec1.Priority = 70
            $rec1.Confidence = 'High'
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'FRONTLINE'
            $rec2.Text = 'FRONTLINE - test downgrade'
            $rec2.Savings = 250.00
            $rec2.Tier = 2
            $rec2.Priority = 80
            $rec2.Confidence = 'Medium'
            # Combined savings = 550, but AnnualCost = 432
            $row = Build-UserRow -Context $ctx -Recommendations @($rec1, $rec2) -PrimaryCategory 'Duplicate' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 432.00
        }

        It 'Tier 1 override sets savings to AnnualCost' {
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'DORMANT'
            $rec.Text = 'DORMANT - no sign-in beyond threshold'
            $rec.Savings = 0
            $rec.Tier = 1
            $rec.Priority = 40
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 432.00
        }

        It 'Tier 2 replace/right-size rec flows its netted delta through, not full AnnualCost' {
            # A Tier-2 rec (e.g. 125's guest alt-stack swap, 010's MDO-replacement) sums its
            # scenario-computed Savings straight into the money column -- no Tier-1 override
            # applies. (Since D5, a Tier-1 rec's explicit positive Savings is ALSO honored
            # verbatim -- see the 'Tier-1 savings override architecture (D5)' context below.)
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'GUEST_REVIEW'
            $rec.Text = 'Guest alt-stack swap -- Potential savings: 253.60/yr.'
            $rec.Savings = 253.60
            $rec.Tier = 2
            $rec.Priority = 125
            $rec.Confidence = 'Review'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Guest Account Review' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 253.60
        }

        It 'Tier 1 with NoActRightsizeSave uses right-size amount instead of full cost' {
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'NO_ACTIVITY'
            $rec.Text = 'NO ACTIVITY - consider right-sizing to E1'
            $rec.Savings = 0
            $rec.Tier = 1
            $rec.Priority = 50
            $rec.Confidence = 'High'
            $rec.Metadata = @{ NoActRightsizeSave = 240.00 }
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 240.00
        }

        It 'Caps savings at 0 (not the raw uncapped value) when AnnualCost is exactly 0 (Batch 3 FIX 1)' {
            # Regression: the old `if ($ctx.AnnualCost -gt 0)` gate SKIPPED the cap entirely
            # when AnnualCost was 0, letting an uncapped positive Savings value leak through
            # for an otherwise-free/unlicensed-cost user.
            $ctx = New-MinimalUserContext -AnnualCost 0 -MonthlyCost 0
            $rec = [Recommendation]::new()
            $rec.Tag = 'DUPLICATE'
            $rec.Text = 'DUPLICATE - test overlap'
            $rec.Savings = 150.00
            $rec.Tier = 2
            $rec.Priority = 70
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Duplicate' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        }

        It 'Still caps normally when AnnualCost is positive (regression guard for the unconditional cap)' {
            $ctx = New-MinimalUserContext -AnnualCost 100.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'DUPLICATE'
            $rec.Text = 'DUPLICATE - test overlap'
            $rec.Savings = 300.00
            $rec.Tier = 2
            $rec.Priority = 70
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Duplicate' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 100.00
        }
    }

    Context 'Tier-1 savings override architecture (D5 -- MAX/supersede rule)' {
        # The override no longer blanket-replaces the summed total with full AnnualCost for
        # every Tier-1 rec. New rule: a Tier-1 rec's explicitly positive .Savings is honored
        # verbatim; a Savings of 0/unset falls back to the full-removal AnnualCost; the booked
        # figure is the MAX across all Tier-1 recs and SUPERSEDES (replaces, never adds to)
        # any co-fired Tier-2 deltas. NoActRightsizeSave remains 050's exact-figure hatch.

        It 'Class-a (neutral): Tier-1 rec with explicit Savings == AnnualCost books AnnualCost' {
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'DORMANT'
            $rec.Text = 'DORMANT - full removal'
            $rec.Savings = 432.00
            $rec.Tier = 1
            $rec.Priority = 40
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 432.00
        }

        It 'Class-b (fallback): Tier-1 rec with Savings 0 and no metadata books full AnnualCost' {
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'DORMANT'
            $rec.Text = 'DORMANT - no sign-in beyond threshold'
            $rec.Savings = 0
            $rec.Tier = 1
            $rec.Priority = 40
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 432.00
        }

        It 'NEW: Tier-1 rec with an explicit partial/netted Savings books that figure, NOT full AnnualCost' {
            # Under the old blanket override this booked 500 (full AnnualCost) and silently
            # discarded the rec-computed 100. The approved rule honors the explicit figure.
            $ctx = New-MinimalUserContext -AnnualCost 500.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'DORMANT'
            $rec.Text = 'DORMANT - netted partial removal, Potential savings: 100.00/yr.'
            $rec.Savings = 100.00
            $rec.Tier = 1
            $rec.Priority = 40
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 100.00
        }

        It 'Supersede: Tier-1 (Savings 0, no meta) + co-fired Tier-2 (Savings 80) books full AnnualCost, not the Tier-2 delta' {
            # The Tier-1 full-removal figure REPLACES the summed Tier-2 delta -- a naive
            # "sum, and skip the override only when the sum is nonzero" rule would wrongly
            # keep the 80 here. The Tier-1 fallback (AnnualCost) must win.
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec1 = [Recommendation]::new()
            $rec1.Tag = 'DORMANT'
            $rec1.Text = 'DORMANT - full removal'
            $rec1.Savings = 0
            $rec1.Tier = 1
            $rec1.Priority = 40
            $rec1.Confidence = 'High'
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'EXO_RIGHTSIZE'
            $rec2.Text = 'EXO_RIGHTSIZE - Plan 2 to Plan 1 delta'
            $rec2.Savings = 80.00
            $rec2.Tier = 2
            $rec2.Priority = 120
            $rec2.Confidence = 'Medium'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec1, $rec2) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 432.00
        }

        It 'Supersede (discriminating): Tier-1 explicit partial (100) + co-fired Tier-2 (80) books 100, not 180/280 (final review PR6)' {
            # The sibling supersede test above cannot distinguish REPLACE from ADD: its Tier-1
            # fallback equals AnnualCost, so an additive regression (80 + 432 = 512) is clamped
            # back to 432 by the unconditional cap and the test still passes. This shape is the
            # only one where REPLACE (100) and ADD (180 pre-sum kept, or 280 summed) diverge
            # BELOW the cap -- it pins the '$userEstimatedSavings = [decimal]0' reset ahead of
            # the MAX loop and the supersede semantic itself.
            $ctx = New-MinimalUserContext -AnnualCost 500.00
            $rec1 = [Recommendation]::new()
            $rec1.Tag = 'DORMANT'
            $rec1.Text = 'DORMANT - netted partial, Potential savings: 100.00/yr.'
            $rec1.Savings = 100.00
            $rec1.Tier = 1
            $rec1.Priority = 40
            $rec1.Confidence = 'High'
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'EXO_RIGHTSIZE'
            $rec2.Text = 'EXO_RIGHTSIZE - Plan 2 to Plan 1 delta'
            $rec2.Savings = 80.00
            $rec2.Tier = 2
            $rec2.Priority = 120
            $rec2.Confidence = 'Medium'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec1, $rec2) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 100.00
        }

        It 'MAX: two Tier-1 recs (Savings 100 and Savings 0) with AnnualCost 500 books 500 (max of {100, 500})' {
            $ctx = New-MinimalUserContext -AnnualCost 500.00
            $rec1 = [Recommendation]::new()
            $rec1.Tag = 'DORMANT'
            $rec1.Text = 'DORMANT - netted partial, Potential savings: 100.00/yr.'
            $rec1.Savings = 100.00
            $rec1.Tier = 1
            $rec1.Priority = 40
            $rec1.Confidence = 'High'
            $rec2 = [Recommendation]::new()
            $rec2.Tag = 'DISABLED_ACCOUNT'
            $rec2.Text = 'DISABLED_ACCOUNT - full removal'
            $rec2.Savings = 0
            $rec2.Tier = 1
            $rec2.Priority = 10
            $rec2.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec1, $rec2) -PrimaryCategory 'Disabled Account' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 500.00
        }

        It 'NoActRightsizeSave =0 leg: books exactly 0 (the metadata hatch forces exact 0, not the AnnualCost fallback)' {
            $ctx = New-MinimalUserContext -AnnualCost 432.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'NO_ACTIVITY'
            $rec.Text = 'NO ACTIVITY - right-size evaluated, no savings available'
            $rec.Savings = 0
            $rec.Tier = 1
            $rec.Priority = 50
            $rec.Confidence = 'Review'
            $rec.Metadata = @{ NoActRightsizeSave = [decimal]0 }
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        }

        It 'Cap: a Tier-1 explicit Savings larger than AnnualCost is capped at AnnualCost' {
            $ctx = New-MinimalUserContext -AnnualCost 500.00
            $rec = [Recommendation]::new()
            $rec.Tag = 'DORMANT'
            $rec.Text = 'DORMANT - overshoot figure'
            $rec.Savings = 600.00
            $rec.Tier = 1
            $rec.Priority = 40
            $rec.Confidence = 'High'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 500.00
        }
    }

    # BF-172 (2026-08-28): this Context previously pinned the OPPOSITE invariant -- a
    # -ReportPeriod-derived '(Nd)' suffix on the Cloud PC hours header. That label was built on
    # a false premise: SkuInventory requests getTotalAggregatedRemoteConnectionReports with
    # select/top/skip ONLY (no timespan filter), so the hours follow neither -ReportPeriod nor
    # any window this tool picks, and Microsoft's own utilization doc describes the device-list
    # 'Time connected' column as covering the last four weeks. The header is now static and
    # window-less; these tests pin that no period can reintroduce a window claim.
    Context 'Cloud PC Total Hours column header is window-less (BF-172)' {
        It 'Emits the static "Cloud PC Total Hours" header for every -ReportPeriod value, and for none at all' {
            foreach ($period in @('D7', 'D30', 'D90', 'D180', 'garbage')) {
                $ctx = New-MinimalUserContext
                $ctx.CpcUsageHours = 12.3
                $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' `
                    -SkuInventoryData (New-MinimalSkuInventoryData) -ReportPeriod $period
                $row.PSObject.Properties.Name | Should -Contain 'Cloud PC Total Hours' -Because "-ReportPeriod $period must not reach the header"
                $row.'Cloud PC Total Hours' | Should -Be 12.3 -Because "the value must still land under the static name on -ReportPeriod $period"
            }
            $ctxDefault = New-MinimalUserContext
            $ctxDefault.CpcUsageHours = 12.3
            $rowDefault = Build-UserRow -Context $ctxDefault -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $rowDefault.PSObject.Properties.Name | Should -Contain 'Cloud PC Total Hours'
            $rowDefault.'Cloud PC Total Hours' | Should -Be 12.3
        }

        It 'No column header carries a period-derived "(Nd)" hours label on any -ReportPeriod' {
            # The discriminating half: a reintroduced label would still satisfy a bare
            # Should -Contain on some other name, so scan every header for the old shape.
            foreach ($period in @('D7', 'D30', 'D90', 'D180', 'garbage')) {
                $ctx = New-MinimalUserContext
                $ctx.CpcUsageHours = 12.3
                $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' `
                    -SkuInventoryData (New-MinimalSkuInventoryData) -ReportPeriod $period
                $offenders = @($row.PSObject.Properties.Name | Where-Object { $_ -match 'Total Hours \(\d+d\)' })
                $offenders | Should -BeNullOrEmpty -Because "-ReportPeriod $period must not produce a window-claiming header (got: $($offenders -join ', '))"
            }
        }
    }

    Context 'Assessment categories' {
        It 'Sets No Findings when no recommendations fired and user is licensed' {
            $ctx = New-MinimalUserContext -IsLicensed $true
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Assessment Category' | Should -Be 'No Findings'
            $row.'Assessment' | Should -Match 'No Findings'
        }

        It 'Sets Unlicensed when user is not licensed' {
            $ctx = New-MinimalUserContext -IsLicensed $false -AnnualCost 0 -MonthlyCost 0 -AssignedSkus '' -LicenseFriendly ''
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Assessment Category' | Should -Be 'Unlicensed'
        }
    }

    Context 'Security and Compliance coverage levels' {
        It 'Returns None when no capabilities set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = $null
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Security Coverage' | Should -Be 'None'
            $row.'Compliance Coverage' | Should -Be 'None'
        }

        It 'Returns Basic security when DefenderForO365 is set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $true; IntunePlan1 = $false
                MdoP1 = $false; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $false; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Security Coverage' | Should -Be 'Basic (entitlement)'
        }

        It 'Returns Advanced security when MdoP1 is set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $true; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $false; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Security Coverage' | Should -Be 'Advanced (entitlement)'
        }

        It 'Returns E5-equivalent security when all E5 security caps are set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $false; MdeP1 = $false; MdeP2OrBusiness = $true; Mdi = $true; MdcApps = $true; MdoP2 = $true
                DLP = $false; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Security Coverage' | Should -Be 'E5-equivalent (entitlement)'
        }

        It 'Returns Basic compliance when AuditStandard is set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $false; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $false; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $true
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Compliance Coverage' | Should -Be 'Basic (entitlement)'
        }

        It 'Returns Advanced compliance when DLP is set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $false; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $true; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Compliance Coverage' | Should -Be 'Advanced (entitlement)'
        }

        It 'Returns E5-equivalent compliance when all E5 compliance caps are set' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $false; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $false; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $true; AuditPremium = $true; InsiderRisk = $true; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Compliance Coverage' | Should -Be 'E5-equivalent (entitlement)'
        }

        # Run 20260831_081535 had 263 users reading a bare "Advanced" on a tenant with 0 DLP
        # policies, 0 sensitivity labels and 0 retention policies, and nothing anywhere
        # contradicted it. These cells report ENTITLEMENT, never deployment; the suffix is
        # what stops a customer reading them as coverage.
        It 'never emits a bare coverage level that could be read as deployed coverage' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $true; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $true; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Security Coverage'   | Should -Not -BeIn @('Basic','Advanced','E5-equivalent')
            $row.'Compliance Coverage' | Should -Not -BeIn @('Basic','Advanced','E5-equivalent')
            $row.'Compliance Coverage' | Should -Match '\(entitlement\)$'
        }

        It 'leaves None unsuffixed -- there is no entitlement to qualify' {
            $ctx = New-MinimalUserContext
            $ctx.Capabilities = @{
                DefenderForO365 = $false; IntunePlan1 = $false
                MdoP1 = $false; MdeP1 = $false; MdeP2OrBusiness = $false; Mdi = $false; MdcApps = $false; MdoP2 = $false
                DLP = $false; AIPPlan1 = $false; eDiscoveryStandard = $false
                eDiscoveryPremium = $false; AuditPremium = $false; InsiderRisk = $false; AuditStandard = $false
            }
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Security Coverage'   | Should -Be 'None'
            $row.'Compliance Coverage' | Should -Be 'None'
        }
    }
}

Describe 'Export-LicenseOptimizationCsv' {
    BeforeAll {
        # Build a single row for CSV export tests
        $script:testCtx = New-MinimalUserContext
        $script:testRow = Build-UserRow -Context $script:testCtx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
    }

    It 'Creates CSV file at expected path' {
        $outFolder = Join-Path $TestDrive 'csv-test'
        $ts = '20260329_120000'
        $path = Export-LicenseOptimizationCsv -Rows @($script:testRow) -OutputFolder $outFolder -Timestamp $ts
        $path | Should -Not -BeNullOrEmpty
        Test-Path $path | Should -BeTrue
        $path | Should -BeLike "*M365_LicenseOptimization_${ts}.csv"
    }

    It 'CSV starts with a UTF-8 BOM so Windows Excel keeps the euro sign' {
        $outFolder = Join-Path $TestDrive 'bom-test'
        $path = Export-LicenseOptimizationCsv -Rows @($script:testRow) -OutputFolder $outFolder -Timestamp '20260329_120001'
        $bytes = [System.IO.File]::ReadAllBytes($path)
        @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF)
    }

    It 'Header row has 108 columns' {
        # 103 -> 104 in spec D item D3: column 104 'Power BI Entitlement'.
        # 104 -> 105 on 2026-09-07: column 105 'Guest Invitation'.
        # 105 -> 106: column 106 'Archive Size (MB)'.
        # 106 -> 107 on 2026-10-12 (tenant spend): column 107 'Unassessed Licence Cost (EUR)'.
        # 107 -> 108 on 2026-10-12 (the second owner decision): column 108 'Unassessed Licence Claimed (EUR)'.
        $outFolder = Join-Path $TestDrive 'header-test'
        $path = Export-LicenseOptimizationCsv -Rows @($script:testRow) -OutputFolder $outFolder -Timestamp '20260329_120002'
        $firstLine = [System.IO.File]::ReadAllLines($path)[0]
        # Count quoted column headers
        $columnCount = ($firstLine -split '","').Count
        $columnCount | Should -Be 108
        $firstLine | Should -Match '"Unassessed Licence Claimed \(EUR\)"$' -Because 'column 108 is the last header even when row zero claims no Dynamics licence'
        $firstLine | Should -Match '"Unassessed Licence Cost \(EUR\)","Unassessed Licence Claimed \(EUR\)"$' -Because 'column 107 stays where it was, right before it'
        $firstLine | Should -Match '"Archive Size \(MB\)","Unassessed Licence Cost \(EUR\)"' -Because 'column 106 stays where it was'
    }

    It 'round-trips known archive values after an unknown row zero' {
        $unknown = New-MinimalUserContext
        $zero = New-MinimalUserContext -UPN 'zero@contoso.com'
        $zero.ArchiveSizeMB = [decimal]0
        $fraction = New-MinimalUserContext -UPN 'fraction@contoso.com'
        $fraction.ArchiveSizeMB = [decimal]12.5
        $rows = @($unknown, $zero, $fraction) | ForEach-Object {
            Build-UserRow -Context $_ -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        }
        $outFolder = Join-Path $TestDrive 'archive-size-roundtrip'
        $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $outFolder -Timestamp '20260329_120004'

        $csv = @(Import-Csv $path)
        $csv[0].PSObject.Properties.Name | Should -Contain 'Archive Size (MB)'
        $csv[0].'Archive Size (MB)' | Should -BeExactly ''
        $csv[1].'Archive Size (MB)' | Should -BeExactly '0'
        $csv[2].'Archive Size (MB)' | Should -BeExactly '12.5'
    }

    It 'Returns null for empty rows' {
        $outFolder = Join-Path $TestDrive 'empty-test'
        # Mandatory [PSCustomObject[]] rejects empty array, so test that it throws on empty input
        { Export-LicenseOptimizationCsv -Rows @() -OutputFolder $outFolder -Timestamp '20260329_120003' -WarningAction SilentlyContinue } | Should -Throw
    }
}

Describe 'Export-SkuInventoryCsv' {
    BeforeAll {
        # Initialize SkuData in Helpers module so Get-SkuMonthlyPrice and Resolve-SkuFriendlyName work
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." | Out-Null

        $script:mockSku = [PSCustomObject]@{
            SkuPartNumber    = 'SPE_E3'
            SkuId            = 'sku-id-e3'
            AppliesTo        = 'User'
            CapabilityStatus = 'Enabled'
            PrepaidUnits     = [PSCustomObject]@{ Enabled = 80; Warning = 0; Suspended = 0 }
            ConsumedUnits    = 60
        }
        $script:mockSkuZeroPrice = [PSCustomObject]@{
            SkuPartNumber    = 'TOTALLY_FAKE_SKU_XYZ_999'
            SkuId            = 'sku-id-unknown'
            AppliesTo        = 'User'
            CapabilityStatus = 'Enabled'
            PrepaidUnits     = [PSCustomObject]@{ Enabled = 10; Warning = 0; Suspended = 0 }
            ConsumedUnits    = 5
        }
        $script:mockSkuInventoryData = @{
            LkpSubscription = @{}
        }
    }

    It 'Output has 20 columns' {
        # 19 -> 20 on 2026-10-13: the last column, Retired.
        $outFolder = Join-Path $TestDrive 'sku-cols-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20260329_130000'
        $csv = Import-Csv $path
        $colCount = ($csv[0].PSObject.Properties | Measure-Object).Count
        $colCount | Should -Be 20
    }

    It 'CSV starts with a UTF-8 BOM so Windows Excel keeps the euro sign' {
        $outFolder = Join-Path $TestDrive 'sku-bom-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20260329_130003'
        $bytes = [System.IO.File]::ReadAllBytes($path)
        @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF)
    }

    It 'Capacity Utilization % calculated correctly (consumed/total * 100)' {
        $outFolder = Join-Path $TestDrive 'sku-util-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20260329_130001'
        $csv = Import-Csv $path
        # 60/80 * 100 = 75.0
        [double]$csv[0].'Capacity Utilization %' | Should -Be 75.0
    }

    It 'Pricing Known is True when price > 0, False when price = 0' {
        $outFolder = Join-Path $TestDrive 'sku-pricing-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku, $script:mockSkuZeroPrice) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20260329_130002'
        $csv = Import-Csv $path
        $e3Row = $csv | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' }
        $unknownRow = $csv | Where-Object { $_.SkuPartNumber -eq 'TOTALLY_FAKE_SKU_XYZ_999' }
        $e3Row.'Pricing Known' | Should -Be 'True'
        $unknownRow.'Pricing Known' | Should -Be 'False'
    }

    It 'a tenant-level subscription costs price x 12 x the units it HOLDS, not the units assigned (nobody consumes it); a user-level one keeps price x consumed (2026-10-12)' {
        # Extra file storage is sold per GB to the tenant; the Customer Insights plan is one subscription for the whole tenant.
        # Nothing is assigned to a person, so price x consumed read 0.00 for subscriptions the tenant pays for in full.
        $storage = [PSCustomObject]@{ SkuPartNumber = 'SHAREPOINTSTORAGE'; SkuId = 'sku-id-storage'; AppliesTo = 'Company'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 1000; Warning = 0; Suspended = 0 }; ConsumedUnits = 0 }
        $plan = [PSCustomObject]@{ SkuPartNumber = 'DYN365_CUSTOMER_INSIGHTS_BASE'; SkuId = 'sku-id-ci'; AppliesTo = 'Company'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 1; Warning = 0; Suspended = 0 }; ConsumedUnits = 0 }
        $outFolder = Join-Path $TestDrive 'sku-tenant-level'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($storage, $plan, $script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261012_130000'
        $csv = Import-Csv $path
        # Export-Csv writes a decimal in the host culture, so it is read back in the same one.
        $inv = [System.Globalization.CultureInfo]::CurrentCulture
        [decimal]::Parse(($csv | Where-Object { $_.SkuPartNumber -eq 'SHAREPOINTSTORAGE' }).'Annual Total Cost (EUR)', $inv) | Should -Be 2160.00 -Because '0.18 x 12 x 1000 GB'
        [decimal]::Parse(($csv | Where-Object { $_.SkuPartNumber -eq 'DYN365_CUSTOMER_INSIGHTS_BASE' }).'Annual Total Cost (EUR)', $inv) | Should -Be 17676.00 -Because '1,473.00 x 12 x 1 plan'
        # CONTROL: the user-level licence in the same file keeps price x consumed (39.67 x 12 x 60), not price x total (80).
        [decimal]::Parse(($csv | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' }).'Annual Total Cost (EUR)', $inv) | Should -Be 28562.40
    }

    It 'AppliesTo Company makes an unlisted part number tenant-level too; the same part number applied to users keeps price x consumed' {
        $company = [PSCustomObject]@{ SkuPartNumber = 'POWER_BI_PRO'; SkuId = 'sku-id-pbi'; AppliesTo = 'Company'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 10; Warning = 0; Suspended = 0 }; ConsumedUnits = 0 }
        $user = [PSCustomObject]@{ SkuPartNumber = 'POWER_BI_PRO'; SkuId = 'sku-id-pbi'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 10; Warning = 0; Suspended = 0 }; ConsumedUnits = 4 }
        $outFolder = Join-Path $TestDrive 'sku-tenant-flag'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        # Export-Csv writes a decimal in the host culture, so it is read back in the same one.
        $inv = [System.Globalization.CultureInfo]::CurrentCulture
        $companyCsv = Import-Csv (Export-SkuInventoryCsv -SubscribedSkus @($company) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261012_130001')
        [decimal]::Parse($companyCsv[0].'Annual Total Cost (EUR)', $inv) | Should -Be 1452.00 -Because '12.10 x 12 x 10 units held'
        $userCsv = Import-Csv (Export-SkuInventoryCsv -SubscribedSkus @($user) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261012_130002')
        [decimal]::Parse($userCsv[0].'Annual Total Cost (EUR)', $inv) | Should -Be 580.80 -Because '12.10 x 12 x 4 assigned'
    }

    It 'a Dynamics 365 app licence stays a user-level subscription here: its annual cost is price x consumed' {
        $dyn = [PSCustomObject]@{ SkuPartNumber = 'DYN365_ENTERPRISE_SALES'; SkuId = 'sku-id-dyn'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 5; Warning = 0; Suspended = 0 }; ConsumedUnits = 2 }
        $outFolder = Join-Path $TestDrive 'sku-dyn'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $csv = Import-Csv (Export-SkuInventoryCsv -SubscribedSkus @($dyn) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261012_130003')
        [decimal]::Parse($csv[0].'Annual Total Cost (EUR)', [System.Globalization.CultureInfo]::CurrentCulture) | Should -Be 2184.00 -Because '91.00 x 12 x 2 assigned'
        $csv[0].'Pricing Known' | Should -Be 'True' -Because 'the licence is priced now, so the heatmap''s Free & unpriced section no longer lists it'
    }

    It 'Retired is the LAST column: the catalogue date as yyyy-MM-dd on a retired licence, empty on a live one (2026-10-13)' {
        # M365SkuData.json retiredSkus names three licences Microsoft no longer sells; the date is the catalogue's, so the heatmap chip and
        # the executive summary agree with this file. The first row is the LIVE suite, so a column written only on a retired row is lost.
        $marketing = [PSCustomObject]@{ SkuPartNumber = 'D365_MARKETING_USER'; SkuId = 'sku-id-mkt'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 20; Warning = 0; Suspended = 0 }; ConsumedUnits = 6 }
        $room = [PSCustomObject]@{ SkuPartNumber = 'MEETING_ROOM'; SkuId = 'sku-id-room'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 4; Warning = 0; Suspended = 0 }; ConsumedUnits = 3 }
        $outFolder = Join-Path $TestDrive 'sku-retired'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku, $marketing, $room) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261013_130000'
        $csv = Import-Csv $path
        ($csv | Where-Object { $_.SkuPartNumber -eq 'D365_MARKETING_USER' }).Retired | Should -BeExactly '2023-09-01'
        ($csv | Where-Object { $_.SkuPartNumber -eq 'MEETING_ROOM' }).Retired | Should -BeExactly '2022-09-06'
        $live = $csv | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' }
        $live.Retired | Should -BeExactly '' -Because 'the catalogue does not name Microsoft 365 E3 as retired'
        @($csv[0].PSObject.Properties.Name)[-1] | Should -BeExactly 'Retired'
        @($csv[0].PSObject.Properties.Name)[-2] | Should -BeExactly 'Pricing Known' -Because 'an append: every column before it keeps its place'
        (Get-Content -LiteralPath $path -TotalCount 1) | Should -BeLike '*,"Pricing Known","Retired"' -Because 'the header line itself ends with the new column'
    }

    It 'the Retired column is present, and empty, when NO row is retired (one SPE_E3 row alone): the header never depends on the licences held' {
        $outFolder = Join-Path $TestDrive 'sku-retired-none'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261013_130001'
        $csv = Import-Csv $path
        @($csv[0].PSObject.Properties.Name) | Should -Contain 'Retired'
        @($csv[0].PSObject.Properties.Name)[-1] | Should -BeExactly 'Retired'
        $csv[0].Retired | Should -BeExactly ''
        (Get-Content -LiteralPath $path -TotalCount 1) | Should -BeLike '*,"Pricing Known","Retired"'
    }

    It 'the Retired date is written in the invariant culture: under fa-IR (the Persian calendar) a retired licence still reads 2023-09-01' {
        $marketing = [PSCustomObject]@{ SkuPartNumber = 'D365_MARKETING_USER'; SkuId = 'sku-id-mkt'; AppliesTo = 'User'; CapabilityStatus = 'Enabled'
            PrepaidUnits = [PSCustomObject]@{ Enabled = 20; Warning = 0; Suspended = 0 }; ConsumedUnits = 6 }
        $outFolder = Join-Path $TestDrive 'sku-retired-culture'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $before = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('fa-IR')
            ([datetime]::new(2023, 9, 1)).ToString('yyyy-MM-dd') | Should -Not -BeExactly '2023-09-01' -Because 'non-vacuity: under fa-IR a bare ToString prints the Persian-calendar year, so the culture really is in effect'
            $path = Export-SkuInventoryCsv -SubscribedSkus @($marketing) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261013_130002'
        } finally {
            [cultureinfo]::CurrentCulture = $before
        }
        (Import-Csv $path)[0].Retired | Should -BeExactly '2023-09-01'
    }
}

Describe 'Review 2026-07 -- Build-UserRow hardening (S8 NoActRightsizeSave, S10 segment parity)' {
    It 'NoActRightsizeSave: the WINNING (lowest-Priority) rec value is used, regardless of array order (S8)' {
        # Today only 050-NoActivity sets this metadata key; the loop previously took the
        # LAST matching rec in fire order, an implicit single-setter contract that a second
        # scenario adopting the key would silently break.
        $ctx = New-MinimalUserContext -AnnualCost 432.00
        $recWinner = [Recommendation]::new()
        $recWinner.Tag = 'NO_ACTIVITY'; $recWinner.Text = 'winner'; $recWinner.Tier = 1
        $recWinner.Priority = 50; $recWinner.Savings = 0
        $recWinner.Metadata = @{ NoActRightsizeSave = [decimal]120.00 }
        $recLoser = [Recommendation]::new()
        $recLoser.Tag = 'HYPOTHETICAL_LATER'; $recLoser.Text = 'loser'; $recLoser.Tier = 1
        $recLoser.Priority = 150; $recLoser.Savings = 0
        $recLoser.Metadata = @{ NoActRightsizeSave = [decimal]300.00 }

        $rowA = Build-UserRow -Context $ctx -Recommendations @($recWinner, $recLoser) -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$rowA.'Estimated Annual Savings (EUR)' | Should -Be 120.00 -Because 'the Priority-50 rec wins (winner first)'
        $rowB = Build-UserRow -Context $ctx -Recommendations @($recLoser, $recWinner) -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$rowB.'Estimated Annual Savings (EUR)' | Should -Be 120.00 -Because 'the Priority-50 rec wins even when it appears last (the old last-writer-wins order)'
    }

    It 'Assessment text and All Tags stay 1:1 by position when a rec carries an empty Tag (S10)' {
        # The heatmap/remediation renderers split 'Assessment' on ' | ' and 'All Tags'
        # on ';' and zip them pairwise. ScenarioEngine backfills every Tag today, but
        # Build-UserRow must not rely on that: an untagged rec has to drop from BOTH
        # columns, never shift every later tag against the wrong text segment.
        $ctx = New-MinimalUserContext
        $r1 = [Recommendation]::new(); $r1.Tag = 'DORMANT';   $r1.Text = 'first';  $r1.Tier = 2; $r1.Priority = 40
        $r2 = [Recommendation]::new(); $r2.Tag = '';          $r2.Text = 'untagged'; $r2.Tier = 2; $r2.Priority = 95
        $r3 = [Recommendation]::new(); $r3.Tag = 'EXO_KIOSK'; $r3.Text = 'third';  $r3.Tier = 2; $r3.Priority = 205

        $row = Build-UserRow -Context $ctx -Recommendations @($r1, $r2, $r3) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        $textSegments = @($row.'Assessment' -split ' \| ')
        $tagSegments  = @($row.'All Tags' -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $textSegments.Count | Should -Be $tagSegments.Count
        $textSegments.Count | Should -Be 2
        $tagSegments[0] | Should -Be 'DORMANT'
        $textSegments[1] | Should -Be 'third'
        $tagSegments[1] | Should -Be 'EXO_KIOSK'
    }

    It 'All-tagged recs keep byte-identical text/tag output (no behavior change on the normal path)' {
        $ctx = New-MinimalUserContext
        $r1 = [Recommendation]::new(); $r1.Tag = 'DORMANT';   $r1.Text = 'first'; $r1.Tier = 2; $r1.Priority = 40
        $r2 = [Recommendation]::new(); $r2.Tag = 'EXO_KIOSK'; $r2.Text = 'second'; $r2.Tier = 2; $r2.Priority = 205
        $row = Build-UserRow -Context $ctx -Recommendations @($r1, $r2) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Assessment' | Should -Be 'first | second'
        $row.'All Tags'       | Should -Be 'DORMANT; EXO_KIOSK'
    }
}

Describe 'Build-UserRow Savings Breakdown column' {
    It 'emits TAG=amount pairs for savings-bearing recs only, in All Tags order' {
        # Arrange: two recs, one with savings, one hygiene-0
        $ctx = New-MinimalUserContext
        $r1 = [Recommendation]::new(); $r1.Tag = 'STALE_SIGNIN';   $r1.Savings = 0;     $r1.Tier = 2; $r1.Category = 'Stale Sign-In'; $r1.Priority = 45
        $r2 = [Recommendation]::new(); $r2.Tag = 'INACTIVE_ADDON'; $r2.Savings = 27.72; $r2.Tier = 2; $r2.Category = 'Shelfware';     $r2.Priority = 95
        $row = Build-UserRow -Context $ctx -Recommendations @($r1, $r2) -PrimaryCategory 'Shelfware' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Savings Breakdown' | Should -Be 'INACTIVE_ADDON=27.72'
    }

    It 'pins relative order across two savings-bearing recs (would fail if reversed)' {
        # Arrange: hygiene-0 rec + two savings-bearing recs in a specific order.
        # This exercises the ordering claim the prior test never actually tested
        # (it only ever supplied one savings-bearing rec).
        $ctx = New-MinimalUserContext
        $r1 = [Recommendation]::new(); $r1.Tag = 'STALE_SIGNIN';    $r1.Savings = 0;     $r1.Tier = 2; $r1.Category = 'Stale Sign-In'; $r1.Priority = 45
        $r2 = [Recommendation]::new(); $r2.Tag = 'INACTIVE_ADDON';  $r2.Savings = 27.72; $r2.Tier = 2; $r2.Category = 'Shelfware';     $r2.Priority = 95
        $r3 = [Recommendation]::new(); $r3.Tag = 'TEAMS_PHONE';     $r3.Savings = 55.44; $r3.Tier = 2; $r3.Category = 'Teams Phone';   $r3.Priority = 105
        $row = Build-UserRow -Context $ctx -Recommendations @($r1, $r2, $r3) -PrimaryCategory 'Shelfware' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Savings Breakdown' | Should -Be 'INACTIVE_ADDON=27.72;TEAMS_PHONE=55.44'
    }

    It 'is empty when no rec books savings' {
        $ctx = New-MinimalUserContext
        $r1 = [Recommendation]::new(); $r1.Tag = 'STALE_SIGNIN'; $r1.Savings = 0; $r1.Tier = 2; $r1.Category = 'Stale Sign-In'; $r1.Priority = 45
        $row = Build-UserRow -Context $ctx -Recommendations @($r1) -PrimaryCategory 'Stale Sign-In' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Savings Breakdown' | Should -Be ''
    }

    It 'uses InvariantCulture decimals (dot separator)' {
        $ctx = New-MinimalUserContext
        $r = [Recommendation]::new(); $r.Tag = 'DORMANT'; $r.Savings = 104.4; $r.Tier = 1; $r.Category = 'Dormant'; $r.Priority = 40
        $row = Build-UserRow -Context $ctx -Recommendations @($r) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Savings Breakdown' | Should -Be 'DORMANT=104.40'
    }
}

Describe 'Export-CopilotTrendCsv' {
    BeforeAll {
        $script:trendRows = @(
            [PSCustomObject]@{ 'Report Date' = '20/07/2026'; 'Any App Enabled Users' = 500; 'Any App Active Users' = 120 }
            [PSCustomObject]@{ 'Report Date' = '21/07/2026'; 'Any App Enabled Users' = 500; 'Any App Active Users' = 130 }
        )
    }

    It 'Creates CSV file at expected path with one row per day' {
        $outFolder = Join-Path $TestDrive 'trend-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $ts = '20260329_120000'
        $path = Export-CopilotTrendCsv -TrendRows $script:trendRows -OutputFolder $outFolder -Timestamp $ts
        $path | Should -Not -BeNullOrEmpty
        Test-Path $path | Should -BeTrue
        $path | Should -BeLike "*M365_CopilotTrend_${ts}.csv"
        @(Import-Csv $path).Count | Should -Be 2
    }

    It 'CSV starts with a UTF-8 BOM so Windows Excel keeps the euro sign' {
        $outFolder = Join-Path $TestDrive 'trend-bom-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-CopilotTrendCsv -TrendRows $script:trendRows -OutputFolder $outFolder -Timestamp '20260329_120001'
        $bytes = [System.IO.File]::ReadAllBytes($path)
        @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF)
    }

    It 'Writes nothing and returns $null when TrendRows is empty (failed/unavailable collection)' {
        $outFolder = Join-Path $TestDrive 'trend-empty-test'
        $result = Export-CopilotTrendCsv -TrendRows @() -OutputFolder $outFolder -Timestamp '20260329_120002'
        $result | Should -BeNullOrEmpty
        (Get-ChildItem $outFolder -Filter '*.csv' -ErrorAction SilentlyContinue) | Should -BeNullOrEmpty
    }
}

# ============================================================
# Run 20260903_135829 finding 2, ROW LEVEL -- the released Cloud PC seat.
#
# 050-NoActivity's Cloud PC arm books nothing when no cheaper prerequisite-carrying suite
# exists (Business Premium 19.10/mo is below the E3 target's 39.67), and at Tier 1 with an
# exact-zero NoActRightsizeSave stamp it made this function replace the whole row total with
# zero -- so 150-CloudPcUtilization's Cloud PC figure had nowhere to land even once 150 was
# allowed to speak. The arm is now Tier 2 / Priority 151, which is what this Describe checks
# at the row boundary.
#
# The two recs below are hand-built MIRRORS of what 050 and 150 emit for that seat (the
# chain itself is asserted in tests/Scenarios.Tests.ps1 -- Invoke-Scenarios is not imported
# into this container, and Build-UserRow is not imported into that one). A mirror can drift
# away from the real emitters silently, so the last It in this Describe source-scans 050 for
# the three assignments the mirror depends on.
# ============================================================
Describe 'Run 20260903_135829 finding 2 -- the released Cloud PC seat books 150s figure at the row level' {
    BeforeAll {
        # Prices for the money assertions come from the real catalogue, never literals.
        Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." | Out-Null
        $script:r2rSpbMonthly = Get-SkuMonthlyPrice 'SPB'
        $script:r2rCpcMonthly = Get-SkuMonthlyPrice 'CPC_E_2C_8GB_128GB'
        $script:r2rStackAnnual = [math]::Round(($script:r2rSpbMonthly + $script:r2rCpcMonthly) * 12, 2)
        $script:r2rCpcAnnual = [math]::Round($script:r2rCpcMonthly * 12, 2)
        $script:r2rSrc050 = Get-Content -LiteralPath "$PSScriptRoot\..\scenarios\050-NoActivity.ps1" -Raw

        # 050's released card: NO_ACTIVITY, Tier 2, Priority 151, Savings 0, the exact-zero
        # right-size hatch RETAINED and the CpcSeatReleased hand-off stamped.
        function script:New-R2ReleasedRec {
            $r = [Recommendation]::new()
            $r.Tag = 'NO_ACTIVITY'; $r.Category = 'No Activity'
            $r.Text = 'mirror of 050s no-cheaper-target Cloud PC card'
            $r.Savings = 0; $r.Confidence = 'Medium'; $r.Tier = 2; $r.Priority = 151
            $r.Metadata = @{ NoActRightsizeSave = [decimal]0; CpcSeatReleased = $true }
            return $r
        }
        # 150's dormant Cloud PC card for the same seat.
        function script:New-R2CpcRec {
            $r = [Recommendation]::new()
            $r.Tag = 'CPC_DORMANT'; $r.Category = 'Dormant Cloud PC'
            $r.Text = 'mirror of 150s dormant Cloud PC card'
            $r.Savings = $script:r2rCpcAnnual; $r.Confidence = 'Medium'; $r.Tier = 2; $r.Priority = 150
            return $r
        }
        function script:New-R2Ctx {
            return New-MinimalUserContext -AnnualCost $script:r2rStackAnnual `
                -MonthlyCost ($script:r2rSpbMonthly + $script:r2rCpcMonthly) `
                -AssignedSkus 'SPB' -LicenseFriendly 'Microsoft 365 Business Premium'
        }
    }

    It 'CATALOGUE NON-VACUITY: the figures under test are real and distinct' {
        $script:r2rCpcAnnual | Should -BeGreaterThan 0
        $script:r2rStackAnnual | Should -BeGreaterThan $script:r2rCpcAnnual `
            -Because 'the Cloud PC figure must be a genuine PART of the stack, or the cap could mask a wrong total'
    }

    It 'THE ROW: the Cloud PC annual cost reaches Estimated Annual Savings, and 150s card leads the row' {
        $recs = @((New-R2ReleasedRec), (New-R2CpcRec))
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations $recs `
            -PrimaryCategory 'Dormant Cloud PC' -SkuInventoryData (New-MinimalSkuInventoryData)

        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be $script:r2rCpcAnnual `
            -Because 'with the 050 card at Tier 2 the exact-zero hatch is never read, so 150s Tier-2 figure sums instead of being discarded'
        $row.'Assessment Category' | Should -Be 'Dormant Cloud PC'
        $row.'Assessment Tier' | Should -Be 2 -Because 'the winning rec is 150s at Priority 150'
        $row.'Savings Breakdown' | Should -Be ('CPC_DORMANT={0}' -f $script:r2rCpcAnnual.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)) `
            -Because 'only the Cloud PC card books money -- the suite review books nothing and must not appear'
        # All Tags is in FIRE order, not priority order: nothing sorts the recs between
        # Invoke-Scenarios and Build-UserRow, and 050 runs first in the per-user loop.
        $row.'All Tags' | Should -Be 'NO_ACTIVITY; CPC_DORMANT'
    }

    It 'THE ROW, PRE-FIX CONTROL: the same pair with the 050 card back at Tier 1 books ZERO through the hatch' {
        # This is the defect in one assertion: a Tier-1 rec carrying an exact-zero
        # NoActRightsizeSave makes this function replace the row total, and 150s euros vanish.
        $released = New-R2ReleasedRec
        $released.Tier = 1; $released.Priority = 50
        $released.Metadata.Remove('CpcSeatReleased')
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations @($released, (New-R2CpcRec)) `
            -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be 0 `
            -Because 'the exact-zero hatch REPLACES the row total whenever a Tier-1 rec exists -- the reason the arm had to move to Tier 2'
        $row.'Assessment Category' | Should -Be 'No Activity' -Because 'at Priority 50 the moneyless suite review also held the primary slot'
    }

    It 'THE ROW: the released card alone still books nothing -- the hand-off adds no money of its own' {
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations @((New-R2ReleasedRec)) `
            -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be 0 `
            -Because 'the arm has no cheaper suite to offer; moving it to Tier 2 must not turn its silence into a claim'
        $row.'Savings Breakdown' | Should -Be ''
    }

    It 'REVIEW ROUND: a co-fired Tier-1 rec does not let the Tier-2 released hatch zero the row (Sol HIGH)' {
        # The co-fire this rule was written for: 050 had no guest gate and 125-GuestReview
        # fires Tier 1 on a licensed guest. Without the Tier-1 filter on the hatch carriers,
        # the released card's exact-zero hatch replaced the row total and BOTH the guest
        # figure and 150's Cloud PC figure vanished. A Tier-1 rec with Savings 0 takes the
        # full-AnnualCost fallback (the D5 convention), so the row books the whole stack.
        #
        # REBASELINED 2026-09-03 (same-seat sweep): that route is CLOSED at the source --
        # 050 now returns on IsGuest, so no released arm ever reaches a licensed guest, and
        # a sweep of 20 released-arm rows across six seat shapes and ten stacks found ZERO
        # remaining Tier-1 co-fires. This assertion is therefore LANDMINE-ONLY now, and is
        # kept deliberately and said plainly rather than left as unfalsifiable code: the
        # rule it pins ("a Tier-2 hatch carrier must never arm the exact-zero replacement")
        # is what makes the next Tier-1 co-fire safe, and the repo keeps this posture for
        # other measured-non-discriminating arithmetic (125's own Max floor, 232's Step-Up
        # gate). The hand-built $guest below is a landmine mirror, not a live shape.
        $guest = [Recommendation]::new()
        $guest.Tag = 'GUEST_REVIEW'; $guest.Category = 'Guest Account Review'
        $guest.Text = 'stand-in for 125s full-cost guest reclaim'
        $guest.Savings = 0; $guest.Confidence = 'High'; $guest.Tier = 1; $guest.Priority = 125
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations @((New-R2ReleasedRec), (New-R2CpcRec), $guest) `
            -PrimaryCategory 'Guest Account Review' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be $script:r2rStackAnnual `
            -Because 'the Tier-1 guest reclaim supersedes the Tier-2 deltas; a Tier-2 hatch carrier must never arm the exact-zero replacement'
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Not -Be 0
    }

    It 'REVIEW ROUND CONTROL: a Tier-1 hatch carrier with a positive figure still replaces the row total (the existing 050 semantic)' {
        # 050's booked E3 arm: Tier 1, hatch = its own delta. That figure, not the summed
        # Tier-2 Cloud PC card, must reach the row -- proves the Tier-1 filter kept the hatch
        # alive for its intended carrier.
        $booked = New-R2ReleasedRec
        $booked.Tier = 1; $booked.Priority = 50
        $booked.Metadata.Remove('CpcSeatReleased')
        $booked.Metadata['NoActRightsizeSave'] = [decimal]123.45
        $booked.Savings = [decimal]123.45
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations @($booked, (New-R2CpcRec)) `
            -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be ([decimal]123.45) `
            -Because 'a Tier-1 carrier arms the hatch exactly as before the review-round filter'
    }

    It 'MIRROR DRIFT GUARD: 050 really does stamp CpcSeatReleased and set Priority 151 on that arm' {
        # The two recs above are hand-built. Without this scan the whole Describe could keep
        # passing after 050 stopped emitting the shape it mirrors.
        $script:r2rSrc050 | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a scan that read nothing would pass while proving nothing'
        $script:r2rSrc050 | Should -Match ([regex]::Escape("Metadata['CpcSeatReleased'] = ") + '\$true')
        $script:r2rSrc050 | Should -Match ([regex]::Escape('$rec.Priority = 151'))
        $script:r2rSrc050 | Should -Match ([regex]::Escape('$cpcSeatReleased050') + '\) \{ 2 \} else \{ 1 \}') `
            -Because 'the released arm reaches Tier 2 through that flag, because the shared assignment at the end of the block would overwrite a direct one'
    }

    It 'MIRROR DRIFT GUARD, REBASELINED (same-seat sweep 2026-09-03): the guest route into the hatch is CLOSED, so the stand-in is a landmine mirror' {
        # WAS: 'the guest stand-in still mirrors a reachable 125 shape', which asserted
        # `$script:r2rSrc050 | Should -Not -Match 'IsGuest'` -- i.e. that 050 has NO guest
        # gate, which was true and was the whole reachability argument. The sweep added that
        # gate (050 hands licensed guests to 125-GuestReview, which owns them), so the
        # assertion inverts: the gate must be PRESENT, and the Describe above says in as
        # many words that its Tier-1-hatch assertion is now landmine-only.
        #
        # 125 staying Tier 1 is still pinned: it is the shape the stand-in mirrors, and if
        # 125 ever became Tier 2 the landmine would be mirroring nothing at all.
        $src125 = Get-Content -LiteralPath "$PSScriptRoot\..\scenarios\125-GuestReview.ps1" -Raw
        $src125 | Should -Match "Tag = 'GUEST_REVIEW'.*Tier = 1" -Because '125 reclaims at Tier 1 -- the shape the stand-in mirrors'
        $script:r2rSrc050 | Should -Not -BeNullOrEmpty -Because 'non-vacuity: a scan that read nothing would pass while proving nothing'
        $script:r2rSrc050 | Should -Match ([regex]::Escape('if ($ctx.IsGuest) { return $null }')) `
            -Because '050 hands licensed guests to 125, which is what closed the one reachable Tier-1 co-fire with the released arm'
    }
}

Describe 'Build-UserRow -- the no-findings sentence on an account with no licence (2026-10-01)' {
    It 'an enabled account with no licence reads "no license assigned"' {
        $ctx = New-MinimalUserContext -IsLicensed $false -AnnualCost 0 -MonthlyCost 0 -AssignedSkus '[UNLICENSED]' -LicenseFriendly ''
        $ctx.SkuList = @()
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory 'Unlicensed' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.Assessment | Should -BeExactly 'No Findings - no license assigned.'
    }

    It 'a sign-in-blocked account with no licence says both, never "active user"' {
        $ctx = New-MinimalUserContext -IsLicensed $false -AnnualCost 0 -MonthlyCost 0 -AssignedSkus '[UNLICENSED]' -LicenseFriendly ''
        $ctx.SkuList = @()
        $ctx.IsAccountEnabled = $false
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory 'Unlicensed' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.Assessment | Should -BeExactly 'No Findings - sign-in blocked and no license assigned.'
    }

    It 'the licence-list placeholders never count as a licence' {
        $ctx = New-MinimalUserContext -IsLicensed $false -AnnualCost 0 -MonthlyCost 0 -AssignedSkus '[UNLICENSED]' -LicenseFriendly ''
        $ctx.SkuList = @('[UNLICENSED]', '', '[NOT IN DIRECTORY]')
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory 'Unlicensed' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.Assessment | Should -BeExactly 'No Findings - no license assigned.'
    }

    It 'CONTROL -- a licensed account with no finding keeps its sentence' {
        $ctx = New-MinimalUserContext
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory 'No Findings' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.Assessment | Should -BeExactly 'No Findings - active user with matching license profile.'
    }
}

Describe 'OutputWriter.psm1 -- the standalone-import guard loads Helpers when ANY function it needs from it is missing (2026-10-12)' {
    # A long-lived pwsh session can hold a Helpers from before Test-SkuIsTenantLevel existed (Export-SkuInventoryCsv prices a tenant-level
    # subscription on its units) while it already has Get-WinningRecommendation: a guard that asks about the older function alone lets that
    # session through to a call that does not exist. The guard is an -or over BOTH functions. 2026-10-13: Get-SkuRetiredDate (the Retired
    # column of the same export) is the third, and the guard is an -or over all three.
    BeforeAll {
        function script:Get-OwImportGuard {
            param($Ast)
            $guards = @($Ast.EndBlock.Statements | Where-Object {
                $_ -is [System.Management.Automation.Language.IfStatementAst] -and
                @($_.Clauses[0].Item2.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Import-Module' -and $n.Extent.Text -match 'Helpers\.psm1' }, $true)).Count -gt 0
            })
            return $guards
        }
        function script:Get-OwGuardNames {
            param($Guard)
            $names = @($Guard.Clauses[0].Item1.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] -and $n.GetCommandName() -eq 'Get-Command' }, $true) |
                ForEach-Object { $_.CommandElements[1].Value })
            return $names
        }
        $script:owTokens = $null; $script:owErrors = $null
        $script:owAst = [System.Management.Automation.Language.Parser]::ParseFile("$PSScriptRoot\..\modules\OutputWriter.psm1", [ref]$script:owTokens, [ref]$script:owErrors)
    }

    It 'the module parses and has exactly one top-level guard that imports Helpers' {
        $script:owErrors.Count | Should -Be 0
        @(Get-OwImportGuard -Ast $script:owAst).Count | Should -Be 1
    }

    It 'the guard asks about Get-WinningRecommendation, Test-SkuIsTenantLevel AND Get-SkuRetiredDate, joined by -or, so a stale Helpers missing any one is reloaded' {
        $guard = @(Get-OwImportGuard -Ast $script:owAst)[0]
        $names = @(Get-OwGuardNames -Guard $guard)
        $names | Should -Contain 'Get-WinningRecommendation'
        $names | Should -Contain 'Test-SkuIsTenantLevel'
        $names | Should -Contain 'Get-SkuRetiredDate'
        $condition = $guard.Clauses[0].Item1.PipelineElements[0].Expression
        $condition | Should -BeOfType [System.Management.Automation.Language.BinaryExpressionAst]
        $condition.Operator | Should -Be ([System.Management.Automation.Language.TokenKind]::Or) -Because 'with -and a session missing only one function would skip the import'
        # Every Helpers function the module calls by name that the guard names must exist in the Helpers it loads (a typo would never reload).
        foreach ($name in $names) { (Get-Command -Module Helpers -Name $name -ErrorAction SilentlyContinue) | Should -Not -BeNullOrEmpty -Because "$name is exported by Helpers" }
    }

    It 'the scanner can fail: a guard that asks about one function only is read as naming one' {
        $text = "if (-not (Get-Command Get-WinningRecommendation -ErrorAction SilentlyContinue)) { Import-Module `"`$PSScriptRoot\Helpers.psm1`" -Force }"
        $synthetic = [System.Management.Automation.Language.Parser]::ParseInput($text, [ref]$null, [ref]$null)
        $guard = @(Get-OwImportGuard -Ast $synthetic)[0]
        @(Get-OwGuardNames -Guard $guard) | Should -Be @('Get-WinningRecommendation')
    }
}

Describe 'Build-UserRow -- a Tier-1 rec that CLAIMS the Dynamics 365 licence lifts the cap by exactly the claimed amount (2026-10-12, the second owner decision)' {
    BeforeAll {
        # A Tier-1 whole-account removal that rests on sign-in evidence alone (010 disabled, 030 never signed in, 040 dormant) adds the price of the Dynamics 365 app
        # licences the account holds to its own figure and says so in Metadata.ClaimsUnassessedCost (Helpers' Add-UnassessedLicenceClaim). AnnualCost does not hold that
        # cost, so the cap gains exactly the marker's amount; column 108 reports it. Everything else is capped as before.
        function script:New-ClaimTestRec {
            param([decimal]$Savings, [int]$Tier = 1, $Claim = $null, [string]$Tag = 'DORMANT', [int]$Priority = 40, $Hatch = $null)
            $rec = [Recommendation]::new()
            $rec.Tag = $Tag
            $rec.Text = "$Tag - test card"
            $rec.Savings = $Savings
            $rec.Tier = $Tier
            $rec.Priority = $Priority
            $rec.Confidence = 'High'
            if ($null -ne $Claim) { $rec.Metadata['ClaimsUnassessedCost'] = $Claim }
            if ($null -ne $Hatch) { $rec.Metadata['NoActRightsizeSave'] = $Hatch }
            return $rec
        }
        function script:New-ClaimTestRow {
            param([decimal]$AnnualCost, [decimal]$Unassessed, [object[]]$Recs)
            $ctx = New-MinimalUserContext -AnnualCost $AnnualCost -MonthlyCost ([math]::Round($AnnualCost / 12, 2))
            $ctx.UnassessedAnnualCost = $Unassessed
            return (Build-UserRow -Context $ctx -Recommendations $Recs -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData))
        }
    }

    It 'a Dynamics-only account books the claimed figure: the cap moved from 0 to the Dynamics cost, and column 108 says how much' {
        $row = New-ClaimTestRow -AnnualCost 0 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1092.00 -Claim ([decimal]1092.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1092.00
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 1092.00
        $row.'Unassessed Licence Cost (EUR)' | Should -Be 1092.00 -Because 'the licence is still counted in the spend'
        $row.'Annual License Cost (EUR)' | Should -Be 0 -Because 'the per-user cost column stays the ASSESSABLE cost'
    }

    It 'CONTROL: without the marker the same rec on the same row books 0 -- the cap is the assessable AnnualCost, which is all a Dynamics-only account has' {
        $row = New-ClaimTestRow -AnnualCost 0 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1092.00)
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'a claim beside an assessable cost books AnnualCost + the claimed amount, and a competing Tier-2 delta does not add to it' {
        $claim = New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00)
        $delta = New-ClaimTestRec -Savings 200.00 -Tier 2 -Tag 'TEAMS_UNBUNDLING' -Priority 90
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @($claim, $delta)
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1568.04 -Because 'the Tier-1 MAX replaces the Tier-2 sum, and 1,568.04 is exactly the ceiling'
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 1092.00
        $row.'Annual License Cost (EUR)' | Should -Be 476.04
    }

    It 'CONTROL: the same two recs without the marker are capped at the assessable cost, as before' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @((New-ClaimTestRec -Savings 1568.04), (New-ClaimTestRec -Savings 200.00 -Tier 2 -Tag 'TEAMS_UNBUNDLING' -Priority 90))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'the ceiling is AnnualCost plus the marker and not a cent more: 1,568.05 on 476.04 + 1,092.00 is capped at 1,568.04' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.05 -Claim ([decimal]1092.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1568.04
    }

    It 'a claim that is smaller than the Dynamics cost on the row lifts the ceiling by its own amount only' {
        # A partial claim (the marker names what the card added, not what the account holds): the ceiling follows the marker.
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1000.00 -Claim ([decimal]500.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 976.04 -Because 'the figure 1,000.00 is capped at 476.04 + 500.00'
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 500.00
    }

    It 'the marker is read from Tier-1 recs only: a Tier-2 rec that carries one lifts nothing and column 108 stays 0' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Tier 2 -Claim ([decimal]1092.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'the marker is the MAX over the Tier-1 recs' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @((New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00)), (New-ClaimTestRec -Savings 1000.00 -Claim ([decimal]100.00) -Tag 'NEVER_SIGNED_IN' -Priority 30))
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 1092.00
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1568.04
    }

    It 'a claim is not in a figure the right-size hatch decided: the row books the hatch figure and column 108 is 0' {
        # NoActRightsizeSave is 050-NoActivity's exact-figure escape; the Tier-1 MAX rule is not what decides the row then, so no claim reaches it.
        $hatch = New-ClaimTestRec -Savings 0 -Tag 'NO_ACTIVITY' -Priority 50 -Hatch ([decimal]100.00)
        $claim = New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00)
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @($hatch, $claim)
        $row.'Estimated Annual Savings (EUR)' | Should -Be 100.00
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0 -Because 'the claim is not in that figure, so it must not be reported as booked'
    }

    It 'a marker that is not a number claims nothing' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Claim 'not-a-number')
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'a negative marker claims nothing' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]-5))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'column 108 survives the CSV: the header carries it and the value round-trips for a claiming row' {
        $folder = Join-Path $TestDrive 'claimed-column'
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00))
        $path = Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder $folder -Timestamp '20261012_130100'
        $back = @(Import-Csv -LiteralPath $path)[0]
        $back.PSObject.Properties.Name[-1] | Should -Be 'Unassessed Licence Claimed (EUR)'
        [decimal]::Parse($back.'Unassessed Licence Claimed (EUR)', [System.Globalization.CultureInfo]::InvariantCulture) | Should -Be 1092.00
    }
}
