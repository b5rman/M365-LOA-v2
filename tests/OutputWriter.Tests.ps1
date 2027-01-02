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

    # The six money columns of a row, for the zero-versus-blank tests of the row and of the CSV.
    function Get-MoneyColumnNames {
        return @('Monthly License Cost (EUR)', 'Annual License Cost (EUR)', 'Estimated Annual Savings (EUR)',
            'Estimated Compliance Cost (EUR)', 'Unassessed Licence Cost (EUR)', 'Unassessed Licence Claimed (EUR)')
    }

    # Two real rows: one with nothing to price, where every money column is a zero, and one where every money column holds a
    # figure (a Tier-1 removal that claims a Dynamics 365 licence, beside a compliance cost). The figures keep two decimals, which
    # is what the CSV then writes: they are parsed with [decimal]::Parse, because a PowerShell cast drops the trailing zeros
    # ([decimal]'72.30' is 72.3).
    function New-MoneyColumnRows {
        $inv = [System.Globalization.CultureInfo]::InvariantCulture
        $zeroCtx = New-MinimalUserContext -AnnualCost ([decimal]0) -MonthlyCost ([decimal]0)
        $zero = Build-UserRow -Context $zeroCtx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)

        $pricedCtx = New-MinimalUserContext -AnnualCost ([decimal]::Parse('432.00', $inv)) -MonthlyCost ([decimal]::Parse('36.00', $inv))
        $pricedCtx.UnassessedAnnualCost = [decimal]::Parse('1092.00', $inv)
        $removal = [Recommendation]::new()
        $removal.Tag = 'DORMANT'; $removal.Text = 'DORMANT - test removal'; $removal.Tier = 1; $removal.Priority = 40; $removal.Confidence = 'High'
        $removal.Savings = [decimal]::Parse('1524.00', $inv)
        $removal.Metadata = @{ ClaimsUnassessedCost = [decimal]::Parse('1092.00', $inv) }
        $compliance = [Recommendation]::new()
        $compliance.Tag = 'CA_COMPLIANCE'; $compliance.Text = 'CA_COMPLIANCE - test compliance cost'; $compliance.Tier = 3; $compliance.Priority = 110; $compliance.Confidence = 'High'
        $compliance.ComplianceCost = [decimal]::Parse('72.30', $inv)
        $priced = Build-UserRow -Context $pricedCtx -Recommendations @($removal, $compliance) -PrimaryCategory 'Dormant' -SkuInventoryData (New-MinimalSkuInventoryData)

        $cells = [ordered]@{
            'Monthly License Cost (EUR)'       = '36.00'
            'Annual License Cost (EUR)'        = '432.00'
            'Estimated Annual Savings (EUR)'   = '1524.00'
            'Estimated Compliance Cost (EUR)'  = '72.30'
            'Unassessed Licence Cost (EUR)'    = '1092.00'
            'Unassessed Licence Claimed (EUR)' = '1092.00'
        }
        $expected = @{}
        foreach ($column in $cells.Keys) { $expected[$column] = [decimal]::Parse($cells[$column], $inv) }
        return @{ Zero = $zero; Priced = $priced; Expected = $expected; ExpectedCells = $cells }
    }
}

Describe 'Build-UserRow' {
    Context 'Column contract' {
        It 'Returns PSCustomObject with 129 properties' {
            # 103 -> 104 in spec D item D3: column 104 'Power BI Entitlement'.
            # 104 -> 105 on 2026-09-07: column 105 'Guest Invitation'.
            # 105 -> 106: column 106 'Archive Size (MB)'.
            # 106 -> 107 on 2026-10-12 (tenant spend): column 107 'Unassessed Licence Cost (EUR)'.
            # 107 -> 108 on 2026-10-12 (the second owner decision): column 108 'Unassessed Licence Claimed (EUR)'.
            # 108 -> 121 on 2026-10-19 (audit-log collector PR 1): columns 109-121, the thirteen audit-log evidence columns.
            # 121 -> 122 on 2026-10-24 (the Copilot identity fix): column 122 'Microsoft First-Party Agent Interactions'.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $propCount = ($row.PSObject.Properties | Measure-Object).Count
            $propCount | Should -Be 129 -Because '127 -> 129 (2027-01-01): columns 128 ''Booked Move Plans'' and 129 ''Shared Computer Activation Evidence'''
        }

        It 'Emits Unassessed Licence Cost (EUR) as column 107: the context''s UnassessedAnnualCost, unconditionally, 0 for an account that holds no Dynamics 365 app licence' {
            # The CSV header is derived from ROW ZERO only, so a conditional column would vanish from the whole file
            # depending on which row sorted first. 'Annual License Cost (EUR)' keeps its name and is the ASSESSABLE
            # cost; this column carries what the audit counts in spend and never assesses.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.PSObject.Properties.Name | Should -Contain 'Unassessed Licence Cost (EUR)'
            # The type first: `'' | Should -Be 0` passes on both Pester engines, so a blank cell would hide behind the 0.
            $row.'Unassessed Licence Cost (EUR)' | Should -BeOfType ([decimal])
            $row.'Unassessed Licence Cost (EUR)' | Should -Be 0
            [array]::IndexOf($row.PSObject.Properties.Name, 'Unassessed Licence Claimed (EUR)') | Should -Be ([array]::IndexOf($row.PSObject.Properties.Name, 'Unassessed Licence Cost (EUR)') + 1) -Because 'column 108 follows column 107 directly: nothing is wedged between them'
            # CONTROL: the same builder, a context that holds a Dynamics 365 app licence.
            $held = New-MinimalUserContext
            $held.AnnualCost = 476.04d
            $held.UnassessedAnnualCost = [decimal]1092.00
            $heldRow = Build-UserRow -Context $held -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $heldRow.'Unassessed Licence Cost (EUR)' | Should -BeOfType ([decimal])
            $heldRow.'Unassessed Licence Cost (EUR)' | Should -Be 1092.00
            $heldRow.'Annual License Cost (EUR)' | Should -Be 476.04d -Because 'the assessable cost is its own figure, not the sum of the two'
        }

        It 'Emits Unassessed Licence Claimed (EUR) as column 108: unconditionally, 0 on a row that claims nothing, with the audit-log columns appended after it (2026-10-12, the second owner decision)' {
            # Same row-zero rule as every column since 99: the CSV header comes from the first row alone, so a conditional column would vanish from the whole
            # file when the first row to sort claimed nothing. Column 107 keeps the whole Dynamics cost (it is still in the spend); column 108 is the part of it
            # the row BOOKS, which is what lifts the cap.
            $ctx = New-MinimalUserContext
            $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.PSObject.Properties.Name | Should -Contain 'Unassessed Licence Claimed (EUR)'
            $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
            $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
            $row.PSObject.Properties.Name[107] | Should -Be 'Unassessed Licence Claimed (EUR)' -Because 'column 108 is the 108th property: the audit-log columns are appended after it, nothing is inserted before it'
            # CONTROL: an account that holds a Dynamics licence but whose cards claim none still reads 0 here, and 1,092.00 in column 107.
            $held = New-MinimalUserContext
            $held.UnassessedAnnualCost = [decimal]1092.00
            $heldRow = Build-UserRow -Context $held -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
            $heldRow.'Unassessed Licence Cost (EUR)' | Should -Be 1092.00
            $heldRow.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
            $heldRow.'Unassessed Licence Claimed (EUR)' | Should -Be 0 -Because 'a Dynamics licence that no card claims is counted in the spend and booked nowhere'
        }

        It 'Emits the six money columns as [decimal] numbers: a zero is the number 0, never a blank, a null or a missing column, and a priced row is the control' {
            # A bare `Should -Be 0` passes on the empty text, and `[decimal]$value | Should -Be 0` passes on the empty text, on $null and on a
            # missing column, on both Pester engines. So each column is read as it is: present, of type [decimal], then its value.
            $rows = New-MoneyColumnRows
            foreach ($column in (Get-MoneyColumnNames)) {
                $rows.Zero.PSObject.Properties.Name | Should -Contain $column
                $rows.Zero.$column | Should -BeOfType ([decimal]) -Because "$column on a row with nothing to price is the number 0"
                $rows.Zero.$column | Should -Be 0 -Because $column
                $rows.Priced.$column | Should -BeOfType ([decimal]) -Because "$column on the priced row"
                $rows.Priced.$column | Should -Be $rows.Expected[$column] -Because "$column on the priced row"
            }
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
            # And these nine are followed by exactly the fourteen audit-log columns (the thirteen of 2026-10-19, audit-log collector PR 1, and column 122 of the
            # Copilot identity fix, 2026-10-24) and nothing else, so this stays an append rather than an insert.
            $names.Count | Should -Be ($base + 10 + 14 + 7) -Because 'and only the routing marker of audit finding 01, the evidence columns and the booked plans close the row'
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
            $rec.Savings = 253.6d
            $rec.Tier = 2
            $rec.Priority = 125
            $rec.Confidence = 'Review'
            $row = Build-UserRow -Context $ctx -Recommendations @($rec) -PrimaryCategory 'Guest Account Review' -SkuInventoryData (New-MinimalSkuInventoryData)
            $row.'Estimated Annual Savings (EUR)' | Should -Be 253.60d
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
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because 'the capped zero is the number 0, not a blank'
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
            # This branch assigns the integer literal 0; the cap below it turns the figure back into a [decimal].
            $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because 'the hatch''s exact zero is the number 0, not a blank'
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

Describe 'Build-UserRow -- the fourteen audit-log evidence columns, 109-122 (audit-log collector PR 1, 2026-10-19; column 122 the Copilot identity fix, 2026-10-24)' {
    BeforeAll {
        # Test-HoldsCopilotLicence reads the module-scope catalogue Initialize-SkuData loaded, and nothing else in this file loads one. The seven Copilot columns are
        # surfaced for a Copilot licence HOLDER, so this Describe loads the real catalogue and gives the module-scope variable back afterwards (Initialize-SkuData
        # sets that one variable and nothing else; the Helpers.Tests Context 'without -SkuData' relies on the same).
        $script:alSavedCatalogue = & (Get-Module Helpers) { $script:SkuData }
        $script:alRepoRoot = (Resolve-Path "$PSScriptRoot\..").Path
        Initialize-SkuData -ScriptRoot $script:alRepoRoot -WarningAction SilentlyContinue | Out-Null
        # The fourteen columns in the plan's order (the thirteen of audit-log PR 1, then column 122 of the Copilot identity fix), each with the context field it reads. The
        # context holds FIFTEEN audit-log fields: CopilotLastInteractionUtc has NO column (the plan names thirteen, and the last-interaction date is not among them).
        $script:alColumns = [ordered]@{
            'Power Apps Launches'           = 'PpAppLaunches'
            'Power Apps Distinct'           = 'PpAppsDistinct'
            'Power Apps Last Launch'        = 'PpAppLastLaunchUtc'
            'Flow Authoring Events'         = 'PpFlowAuthoringEvents'
            'Agent Interactions'            = 'PpAgentInteractions'
            'Agent Authoring Events'        = 'PpAgentAuthoringEvents'
            'Copilot Interactions'          = 'CopilotInteractions'
            'Copilot Prompts'               = 'CopilotPrompts'
            'Copilot Days Active'           = 'CopilotDaysActive'
            'Copilot Hosts'                 = 'CopilotHosts'
            'Copilot Grounded Interactions' = 'CopilotGroundedInteractions'
            'Copilot Plugins Enabled'       = 'CopilotPluginsEnabled'
            'Copilot Other Interactions'    = 'CopilotOtherInteractions'
            # Column 122 is NOT a Copilot-licence column (it is not in $script:alCopilotColumns below): it is written for every account, a Copilot holder or not (DC).
            'Microsoft First-Party Agent Interactions' = 'MicrosoftAgentInteractions'
        }
        $script:alCopilotColumns = @('Copilot Interactions', 'Copilot Prompts', 'Copilot Days Active', 'Copilot Hosts', 'Copilot Grounded Interactions', 'Copilot Plugins Enabled', 'Copilot Other Interactions')
        $script:alTextFields = @('PpAppLastLaunchUtc', 'CopilotLastInteractionUtc', 'CopilotHosts')
        # Every field at its own distinct positive value (the text fields as text), so a column read from the wrong field shows.
        $script:alValues = [ordered]@{
            PpAppLaunches = 41; PpAppsDistinct = 42; PpAppLastLaunchUtc = '2026-10-10T08:30:15Z'; PpFlowAuthoringEvents = 44; PpAgentInteractions = 45
            PpAgentAuthoringEvents = 46; CopilotInteractions = 47; CopilotPrompts = 48; CopilotDaysActive = 49; CopilotLastInteractionUtc = '2026-10-17T09:15:00Z'
            CopilotHosts = 'Teams 47; Word 3'; CopilotGroundedInteractions = 51; CopilotPluginsEnabled = 52; CopilotOtherInteractions = 53; MicrosoftAgentInteractions = 54
        }
        function script:New-AlContext {
            param([string[]]$Skus = @('SPE_E3'), [switch]$Filled, [switch]$Zeros)
            $ctx = New-MinimalUserContext
            $ctx.SkuList = $Skus
            foreach ($field in $script:alValues.Keys) {
                if ($Filled) { $ctx.$field = $script:alValues[$field] }
                elseif ($Zeros -and $field -notin $script:alTextFields) { $ctx.$field = 0 }
            }
            return $ctx
        }
        function script:Get-AlRow {
            param($Context)
            Build-UserRow -Context $Context -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        }
        # Pester 5.7.1: `Should -Be` compares Expected -eq Actual, so '' | Should -Be 0 PASSES and a blank could hide behind a 0; a blank and a zero are pinned by type.
        function script:Assert-AlBlank($Value, [string]$What) {
            $Value | Should -BeOfType ([string]) -Because "$What is unread and must be the empty text, not `$null and not a number"
            ([string]$Value).Length | Should -Be 0 -Because "$What is unread"
        }
        function script:Assert-AlZero($Value, [string]$What) {
            $Value | Should -BeOfType ([int]) -Because "$What is a measured zero and must be the number 0, not blank text"
            $Value | Should -Be 0 -Because "$What is a measured zero"
        }
    }
    AfterAll {
        & (Get-Module Helpers) { param($saved) $script:SkuData = $saved } $script:alSavedCatalogue
    }

    It 'Emits the fourteen audit-log columns unconditionally, blank at their unread defaults, after column 108, column 122 closing them' {
        $ctx = New-MinimalUserContext
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        $names = $row.PSObject.Properties.Name
        $cols = @('Power Apps Launches','Power Apps Distinct','Power Apps Last Launch','Flow Authoring Events','Agent Interactions','Agent Authoring Events','Copilot Interactions','Copilot Prompts','Copilot Days Active','Copilot Hosts','Copilot Grounded Interactions','Copilot Plugins Enabled','Copilot Other Interactions','Microsoft First-Party Agent Interactions')
        $cols.Count | Should -Be 14 -Because 'non-vacuity: the thirteen of audit-log PR 1 and the first-party agent column'
        [array]::IndexOf($names, $cols[0]) | Should -Be ([array]::IndexOf($names, 'Unassessed Licence Claimed (EUR)') + 1)
        for ($i = 1; $i -lt $cols.Count; $i++) { [array]::IndexOf($names, $cols[$i]) | Should -Be ([array]::IndexOf($names, $cols[$i-1]) + 1) }
        [array]::IndexOf($names, 'Microsoft First-Party Agent Interactions') | Should -Be 121 -Because 'column 122 is the 122nd property'
        $names[$names.Count - 7] | Should -BeExactly 'Remediation Ineligible Tags' -Because 'column 123 (audit finding 01) follows column 122'
        $names[$names.Count - 6] | Should -BeExactly 'Mailbox Hold Evidence' -Because 'column 124 (hold wording)'
        $names[$names.Count - 5] | Should -BeExactly 'Telephone Activity Evidence' -Because 'column 125 (audit finding 32)'
        $names[$names.Count - 4] | Should -BeExactly 'Copilot Plan Evidence' -Because 'column 126 (audit finding 31)'
        $names[$names.Count - 3] | Should -BeExactly 'Azure Virtual Desktop Evidence' -Because 'column 127'
        $names[$names.Count - 2] | Should -BeExactly 'Booked Move Plans' -Because 'column 128'
        $names[$names.Count - 1] | Should -BeExactly 'Shared Computer Activation Evidence' -Because 'column 129 closes the row'
        foreach ($c in $cols) { $row.$c | Should -Be '' }
    }
    It 'Round-trips Power Platform values for any holder, and Copilot values only for a Copilot licence holder' {
        $ctx = New-MinimalUserContext; $ctx.PpAppLaunches = 0; $ctx.PpFlowAuthoringEvents = 3; $ctx.CopilotInteractions = 12; $ctx.CopilotHosts = 'Teams 12'; $ctx.CopilotPrompts = ''
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Power Apps Launches' | Should -Be 0; $row.'Flow Authoring Events' | Should -Be 3
        $row.'Copilot Interactions' | Should -Be '' -Because 'the minimal context holds SPE_E3 only: Copilot metrics are surfaced for licence holders alone'
        $row.'Copilot Hosts' | Should -Be ''
        $ctx.SkuList = @('SPE_E3', 'Microsoft_365_Copilot')
        $row2 = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory '' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row2.'Copilot Interactions' | Should -Be 12; $row2.'Copilot Hosts' | Should -Be 'Teams 12'; $row2.'Copilot Prompts' | Should -Be ''
    }

    # ---- strengthening: what the two plan assertions above cannot see ---------------------------------------------------------------------
    It 'types every unread cell: the empty string, never $null and never a number, for a holder and a non-holder alike' {
        foreach ($skus in @(@('SPE_E3'), @('SPE_E3', 'Microsoft_365_Copilot'))) {
            $row = Get-AlRow (New-AlContext -Skus $skus)
            foreach ($column in $script:alColumns.Keys) { Assert-AlBlank $row.$column "$column ($($skus -join '+'))" }
        }
    }
    It 'reads each column from its own context field and keeps the type of the value, for a Copilot holder (distinct values, so a column read from the wrong field shows)' {
        $row = Get-AlRow (New-AlContext -Skus @('SPE_E3', 'Microsoft_365_Copilot') -Filled)
        foreach ($column in $script:alColumns.Keys) {
            $field = $script:alColumns[$column]
            $expected = $script:alValues[$field]
            $row.$column | Should -BeOfType $expected.GetType() -Because "$column keeps the type of $field"
            $row.$column | Should -BeExactly $expected -Because "$column reads $field"
        }
        # CopilotLastInteractionUtc has no column: neither its value nor a column named for it appears in the row.
        @($row.PSObject.Properties | Where-Object { [string]$_.Value -eq $script:alValues.CopilotLastInteractionUtc }).Count | Should -Be 0 -Because 'the last-interaction date has no column'
        @($row.PSObject.Properties.Name | Where-Object { $_ -match 'Last Interaction' }).Count | Should -Be 0
    }
    It 'keeps a measured zero a real 0 in every count column of a holder, and the text columns blank' {
        $row = Get-AlRow (New-AlContext -Skus @('SPE_E3', 'Microsoft_365_Copilot') -Zeros)
        foreach ($column in $script:alColumns.Keys) {
            if ($script:alColumns[$column] -in $script:alTextFields) { Assert-AlBlank $row.$column $column } else { Assert-AlZero $row.$column $column }
        }
    }
    It 'surfaces the seven licence-independent columns (the six Power Platform ones and column 122) for any account and blanks the seven Copilot columns for one without a Copilot licence, whatever the context holds: <Name>' -ForEach @(
        @{ Name = 'a suite alone'; Skus = @('SPE_E3') }
        @{ Name = 'Copilot Studio alone'; Skus = @('SPE_E3', 'COPILOT_STUDIO') }
        @{ Name = 'Security Copilot alone'; Skus = @('SPE_E3', 'MICROSOFT_SECURITY_COPILOT') }
        @{ Name = 'Copilot for Sales alone'; Skus = @('SPE_E3', 'Microsoft_Copilot_for_Sales') }
        @{ Name = 'an account that holds no licence at all'; Skus = @('[UNLICENSED]'); Licensed = $false }
    ) {
        $ctx = New-AlContext -Skus $Skus -Filled
        # The six Power Platform columns are audit-log evidence about a PERSON, not a licence fact: they show on an unlicensed account too.
        if ($false -eq $Licensed) { $ctx.IsLicensed = $false; $ctx.AssignedSkus = '[UNLICENSED]'; $ctx.LicenseFriendly = '' }
        $row = Get-AlRow $ctx
        foreach ($column in $script:alColumns.Keys) {
            $field = $script:alColumns[$column]
            if ($column -in $script:alCopilotColumns) { Assert-AlBlank $row.$column "$column ($Name)" }
            else {
                $row.$column | Should -BeOfType $script:alValues[$field].GetType() -Because "$column ($Name) keeps the type of $field"
                $row.$column | Should -BeExactly $script:alValues[$field] -Because "$column ($Name) never depends on a licence"
            }
        }
    }
    It 'keeps a measured zero of a non-holder in the six Power Platform columns and in column 122, and blanks the Copilot ones' {
        $row = Get-AlRow (New-AlContext -Skus @('SPE_E3') -Zeros)
        foreach ($column in $script:alColumns.Keys) {
            $field = $script:alColumns[$column]
            if ($column -in $script:alCopilotColumns -or $field -in $script:alTextFields) { Assert-AlBlank $row.$column $column } else { Assert-AlZero $row.$column $column }
        }
    }
    It 'treats a missing or an empty licence list as no holder' {
        foreach ($skus in @($null, [string[]]@())) {
            $ctx = New-AlContext -Filled
            $ctx.SkuList = $skus
            $row = Get-AlRow $ctx
            foreach ($column in $script:alCopilotColumns) { Assert-AlBlank $row.$column "$column (no licence list)" }
            $row.'Power Apps Launches' | Should -BeExactly $script:alValues.PpAppLaunches
        }
    }
    It 'shows the Copilot columns for every kind of holder scenario 100 counts, the COPILOT residual included: <Name>' -ForEach @(
        @{ Name = 'Microsoft 365 Copilot (the productivity list)'; Skus = @('SPE_E3', 'Microsoft_365_Copilot') }
        @{ Name = 'Copilot Business (the business list)'; Skus = @('SPE_E3', 'MICROSOFT_365_COPILOT_FOR_BUSINESS') }
        @{ Name = 'a Copilot part number on no list (the residual)'; Skus = @('SPE_E3', 'Microsoft_365_Copilot_EDU') }
        @{ Name = 'a holder that also holds Copilot Studio'; Skus = @('COPILOT_STUDIO', 'Microsoft_365_Copilot') }
    ) {
        $row = Get-AlRow (New-AlContext -Skus $Skus -Filled)
        foreach ($column in $script:alColumns.Keys) {
            $expected = $script:alValues[$script:alColumns[$column]]
            $row.$column | Should -BeExactly $expected -Because "$column ($Name)"
        }
    }
    It 'surfaces no Copilot column when no catalogue is loaded (this module keeps no list of its own), and still shows the six Power Platform columns' {
        & (Get-Module Helpers) { $script:SkuData = $null }
        try {
            $row = Get-AlRow (New-AlContext -Skus @('SPE_E3', 'Microsoft_365_Copilot') -Filled)
            foreach ($column in $script:alCopilotColumns) { Assert-AlBlank $row.$column "$column (no catalogue)" }
            $row.'Power Apps Launches' | Should -BeExactly $script:alValues.PpAppLaunches
            $row.'Agent Interactions' | Should -BeExactly $script:alValues.PpAgentInteractions
        }
        finally { Initialize-SkuData -ScriptRoot $script:alRepoRoot -WarningAction SilentlyContinue | Out-Null }
        # CONTROL: with the catalogue back, the same account is a holder.
        (Get-AlRow (New-AlContext -Skus @('SPE_E3', 'Microsoft_365_Copilot') -Filled)).'Copilot Interactions' | Should -BeExactly $script:alValues.CopilotInteractions
    }
    It 'asks Test-HoldsCopilotLicence once per row, with the context''s own licence list, and lets its answer decide all seven Copilot columns' {
        Mock Test-HoldsCopilotLicence { $true } -ModuleName OutputWriter
        $row = Get-AlRow (New-AlContext -Skus @('SPE_E3', 'ENTERPRISEPACK') -Filled)
        Should -Invoke Test-HoldsCopilotLicence -ModuleName OutputWriter -Times 1 -Exactly
        Should -Invoke Test-HoldsCopilotLicence -ModuleName OutputWriter -Times 1 -Exactly -ParameterFilter { (@($SkuList) -join ',') -eq 'SPE_E3,ENTERPRISEPACK' }
        foreach ($column in $script:alCopilotColumns) {
            $row.$column | Should -BeExactly $script:alValues[$script:alColumns[$column]] -Because "$column shows because the (mocked) holder answer is true, which only the helper can supply for this stack"
        }
    }
    It 'reads every audit-log column through a property guard: the shipped expression gives the empty text, under strict mode, for a context that lacks the field, and its value otherwise' {
        # A [UserContext] built in a test always has the fifteen fields, so the guard's else branch cannot be reached through Build-UserRow itself (the same is true of
        # 'Archive Size (MB)'); it exists for a class loaded from before the field, where an unguarded read throws under StrictMode. So the expression of each column is
        # LIFTED from the shipped source and evaluated here against a bare object, under Set-StrictMode, with the holder flag as the only other input.
        $tokens = $null; $parseErrors = $null
        $ast = [System.Management.Automation.Language.Parser]::ParseFile((Join-Path $script:alRepoRoot 'modules\OutputWriter.psm1'), [ref]$tokens, [ref]$parseErrors)
        @($parseErrors).Count | Should -Be 0
        $functions = @($ast.FindAll({ param($node) $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq 'Build-UserRow' }, $true))
        $functions.Count | Should -Be 1
        $tables = @($functions[0].FindAll({ param($node) $node -is [System.Management.Automation.Language.HashtableAst] -and @($node.KeyValuePairs | Where-Object { $_.Item1.Value -eq 'Power Apps Launches' }).Count -gt 0 }, $true))
        $tables.Count | Should -Be 1 -Because 'the row literal is the one table that names Power Apps Launches'
        foreach ($column in $script:alColumns.Keys) {
            $field = $script:alColumns[$column]
            $pairs = @($tables[0].KeyValuePairs | Where-Object { $_.Item1.Value -eq $column })
            $pairs.Count | Should -Be 1 -Because "the row literal names $column exactly once"
            $variables = @($pairs[0].Item2.FindAll({ param($node) $node -is [System.Management.Automation.Language.VariableExpressionAst] }, $true) | ForEach-Object { $_.VariablePath.UserPath } | Sort-Object -Unique)
            $isCopilot = $column -in $script:alCopilotColumns
            $wanted = @('ctx'); if ($isCopilot) { $wanted = @('ctx', 'holdsCopilot') }
            ($variables -join ',') | Should -Be ($wanted -join ',') -Because "$column reads the context and, for a Copilot column, the once-per-row holder flag, nothing else"
            $evaluate = [scriptblock]::Create('param($ctx, $holdsCopilot) Set-StrictMode -Version Latest; ' + $pairs[0].Item2.Extent.Text)
            $value = if ($field -in $script:alTextFields) { 'text' } else { 7 }
            $bare = [pscustomobject]@{}
            $withField = [pscustomobject]@{ $field = $value }
            Assert-AlBlank (& $evaluate $bare $true) "$column (a context without $field)"
            if ($isCopilot) {
                (& $evaluate $withField $true) | Should -BeExactly $value -Because "$column for a holder"
                Assert-AlBlank (& $evaluate $withField $false) "$column (not a holder)"
            }
            else {
                (& $evaluate $withField $true) | Should -BeExactly $value -Because "$column for a holder"
                (& $evaluate $withField $false) | Should -BeExactly $value -Because "$column never depends on a licence"
            }
        }
    }
    It 'writes all fourteen headers to the CSV even when row zero is a non-holder that read nothing, and each cell survives the CSV: blank, a measured 0, a count, a date, a host list' {
        $folder = Join-Path $TestDrive 'audit-log-columns'
        $zeroRow = Get-AlRow (New-AlContext -Skus @('SPE_E3'))
        $holder = New-AlContext -Skus @('SPE_E3', 'Microsoft_365_Copilot') -Filled
        $holder.PpAppsDistinct = 0
        $holder.CopilotPluginsEnabled = 0
        $holderRow = Get-AlRow $holder
        $path = Export-LicenseOptimizationCsv -Rows @($zeroRow, $holderRow) -OutputFolder $folder -Timestamp '20261019_100000'
        $header = [System.IO.File]::ReadAllLines($path)[0]
        $quoted = ($script:alColumns.Keys | ForEach-Object { '"' + [regex]::Escape($_) + '"' }) -join ','
        $header | Should -Match ('"Unassessed Licence Claimed \(EUR\)",' + $quoted + ',"Remediation Ineligible Tags","Mailbox Hold Evidence","Telephone Activity Evidence","Copilot Plan Evidence","Azure Virtual Desktop Evidence","Booked Move Plans","Shared Computer Activation Evidence"$') -Because 'the fourteen headers follow column 108 in order, and only the routing marker and the three evidence columns follow them'
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 2
        foreach ($column in $script:alColumns.Keys) { $back[0].$column | Should -BeExactly '' -Because "row zero read nothing in $column" }
        foreach ($column in $script:alColumns.Keys) {
            $field = $script:alColumns[$column]
            $expected = [string]$script:alValues[$field]
            if ($field -in 'PpAppsDistinct', 'CopilotPluginsEnabled') { $expected = '0' }
            $back[1].$column | Should -BeExactly $expected -Because "$column of the holder row, written as text"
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

    It 'writes a money zero as the cell 0, never as an empty cell, and every figure with a decimal point whatever the host culture (de-DE writes 72,30)' {
        # The cells are compared as the text the file holds: a cast to a number before the assertion would read an empty cell as 0.
        $outFolder = Join-Path $TestDrive 'csv-money-cells'
        $before = [cultureinfo]::CurrentCulture
        try {
            [cultureinfo]::CurrentCulture = [cultureinfo]::GetCultureInfo('de-DE')
            $rows = New-MoneyColumnRows
            $rows.Priced.'Estimated Compliance Cost (EUR)'.ToString() | Should -BeExactly '72,30' -Because 'non-vacuity: under de-DE a bare ToString writes a decimal comma, so the culture really is in effect'
            $path = Export-LicenseOptimizationCsv -Rows @($rows.Zero, $rows.Priced) -OutputFolder $outFolder -Timestamp '20261026_120000'
        } finally {
            [cultureinfo]::CurrentCulture = $before
        }
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 2
        foreach ($column in (Get-MoneyColumnNames)) {
            $back[0].PSObject.Properties.Name | Should -Contain $column -Because "the header names $column"
            $back[0].$column | Should -BeExactly '0' -Because "$column on the row with nothing to price is written as 0, not left empty"
            $back[1].$column | Should -BeExactly $rows.ExpectedCells[$column] -Because "$column on the priced row"
        }
    }

    It 'CSV starts with a UTF-8 BOM so Windows Excel keeps the euro sign' {
        $outFolder = Join-Path $TestDrive 'bom-test'
        $path = Export-LicenseOptimizationCsv -Rows @($script:testRow) -OutputFolder $outFolder -Timestamp '20260329_120001'
        $bytes = [System.IO.File]::ReadAllBytes($path)
        @($bytes[0], $bytes[1], $bytes[2]) | Should -Be @(0xEF, 0xBB, 0xBF)
    }

    It 'Header row has 129 columns' {
        # 103 -> 104 in spec D item D3: column 104 'Power BI Entitlement'.
        # 104 -> 105 on 2026-09-07: column 105 'Guest Invitation'.
        # 105 -> 106: column 106 'Archive Size (MB)'.
        # 106 -> 107 on 2026-10-12 (tenant spend): column 107 'Unassessed Licence Cost (EUR)'.
        # 107 -> 108 on 2026-10-12 (the second owner decision): column 108 'Unassessed Licence Claimed (EUR)'.
        # 108 -> 121 on 2026-10-19 (audit-log collector PR 1): columns 109-121, the thirteen audit-log evidence columns.
        # 121 -> 122 on 2026-10-24 (the Copilot identity fix): column 122 'Microsoft First-Party Agent Interactions'.
        $outFolder = Join-Path $TestDrive 'header-test'
        $path = Export-LicenseOptimizationCsv -Rows @($script:testRow) -OutputFolder $outFolder -Timestamp '20260329_120002'
        $firstLine = [System.IO.File]::ReadAllLines($path)[0]
        # Count quoted column headers
        $columnCount = ($firstLine -split '","').Count
        $columnCount | Should -Be 129
        $firstLine | Should -Match '"Microsoft First-Party Agent Interactions","Remediation Ineligible Tags","Mailbox Hold Evidence","Telephone Activity Evidence","Copilot Plan Evidence","Azure Virtual Desktop Evidence","Booked Move Plans","Shared Computer Activation Evidence"$' -Because 'columns 122 to 129 close the header even when row zero holds no Copilot licence and nothing was read from the audit log'
        $firstLine | Should -Match '"Copilot Other Interactions","Microsoft First-Party Agent Interactions",' -Because 'column 122 follows column 121 directly: nothing is wedged between them'
        $firstLine | Should -Match '"Unassessed Licence Cost \(EUR\)","Unassessed Licence Claimed \(EUR\)","Power Apps Launches"' -Because 'columns 107 and 108 stay where they were, and column 109 follows 108 directly, even when row zero claims no Dynamics licence'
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

    It 'Output has 24 columns' {
        # 19 -> 20 on 2026-10-13: Retired. 20 -> 24: Paid Seats, Trial Seats, Seat Split, Paid Next Lifecycle Date.
        $outFolder = Join-Path $TestDrive 'sku-cols-test'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20260329_130000'
        $csv = Import-Csv $path
        $colCount = ($csv[0].PSObject.Properties | Measure-Object).Count
        $colCount | Should -Be 24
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
        [decimal]::Parse(($csv | Where-Object { $_.SkuPartNumber -eq 'SPE_E3' }).'Annual Total Cost (EUR)', $inv) | Should -Be 28562.40d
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
        [decimal]::Parse($userCsv[0].'Annual Total Cost (EUR)', $inv) | Should -Be 580.80d -Because '12.10 x 12 x 4 assigned'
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

    It 'Retired follows Pricing Known: the catalogue date as yyyy-MM-dd on a retired licence, empty on a live one (2026-10-13)' {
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
        @($csv[0].PSObject.Properties.Name)[19] | Should -BeExactly 'Retired'
        @($csv[0].PSObject.Properties.Name)[18] | Should -BeExactly 'Pricing Known' -Because 'an append: every column before it keeps its place'
        (Get-Content -LiteralPath $path -TotalCount 1) | Should -BeLike '*,"Pricing Known","Retired",*' -Because 'the later columns are appended after it'
    }

    It 'the Retired column is present, and empty, when NO row is retired (one SPE_E3 row alone): the header never depends on the licences held' {
        $outFolder = Join-Path $TestDrive 'sku-retired-none'
        New-Item -Path $outFolder -ItemType Directory -Force | Out-Null
        $path = Export-SkuInventoryCsv -SubscribedSkus @($script:mockSku) -SkuInventoryData $script:mockSkuInventoryData -OutputFolder $outFolder -Timestamp '20261013_130001'
        $csv = Import-Csv $path
        @($csv[0].PSObject.Properties.Name) | Should -Contain 'Retired'
        @($csv[0].PSObject.Properties.Name)[19] | Should -BeExactly 'Retired'
        $csv[0].Retired | Should -BeExactly ''
        (Get-Content -LiteralPath $path -TotalCount 1) | Should -BeLike '*,"Pricing Known","Retired",*'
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
        $r2 = [Recommendation]::new(); $r2.Tag = 'INACTIVE_ADDON'; $r2.Savings = 27.72d; $r2.Tier = 2; $r2.Category = 'Shelfware';     $r2.Priority = 95
        $row = Build-UserRow -Context $ctx -Recommendations @($r1, $r2) -PrimaryCategory 'Shelfware' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Savings Breakdown' | Should -Be 'INACTIVE_ADDON=27.72'
    }

    It 'pins relative order across two savings-bearing recs (would fail if reversed)' {
        # Arrange: hygiene-0 rec + two savings-bearing recs in a specific order.
        # This exercises the ordering claim the prior test never actually tested
        # (it only ever supplied one savings-bearing rec).
        $ctx = New-MinimalUserContext
        $r1 = [Recommendation]::new(); $r1.Tag = 'STALE_SIGNIN';    $r1.Savings = 0;     $r1.Tier = 2; $r1.Category = 'Stale Sign-In'; $r1.Priority = 45
        $r2 = [Recommendation]::new(); $r2.Tag = 'INACTIVE_ADDON';  $r2.Savings = 27.72d; $r2.Tier = 2; $r2.Category = 'Shelfware';     $r2.Priority = 95
        $r3 = [Recommendation]::new(); $r3.Tag = 'TEAMS_PHONE';     $r3.Savings = 55.44d; $r3.Tier = 2; $r3.Category = 'Teams Phone';   $r3.Priority = 105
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
        $r = [Recommendation]::new(); $r.Tag = 'DORMANT'; $r.Savings = 104.4d; $r.Tier = 1; $r.Category = 'Dormant'; $r.Priority = 40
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
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0 `
            -Because 'the exact-zero hatch REPLACES the row total whenever a Tier-1 rec exists -- the reason the arm had to move to Tier 2'
        $row.'Assessment Category' | Should -Be 'No Activity' -Because 'at Priority 50 the moneyless suite review also held the primary slot'
    }

    It 'THE ROW: the released card alone still books nothing -- the hand-off adds no money of its own' {
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations @((New-R2ReleasedRec)) `
            -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0 `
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
        $booked.Metadata['NoActRightsizeSave'] = 123.45d
        $booked.Savings = 123.45d
        $row = Build-UserRow -Context (New-R2Ctx) -Recommendations @($booked, (New-R2CpcRec)) `
            -PrimaryCategory 'No Activity' -SkuInventoryData (New-MinimalSkuInventoryData)
        [decimal]$row.'Estimated Annual Savings (EUR)' | Should -Be (123.45d) `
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
    # column of the same export) is the third, and the guard is an -or over all three. 2026-10-19: Test-HoldsCopilotLicence (Build-UserRow
    # blanks the Copilot audit-log columns of an account that holds no Copilot licence) is the fourth, and the guard is an -or over all four.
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

    It 'the guard asks about Get-WinningRecommendation, Test-SkuIsTenantLevel, Get-SkuRetiredDate AND Test-HoldsCopilotLicence, joined by -or, so a stale Helpers missing any one is reloaded' {
        $guard = @(Get-OwImportGuard -Ast $script:owAst)[0]
        $names = @(Get-OwGuardNames -Guard $guard)
        $names | Should -Contain 'Get-WinningRecommendation'
        $names | Should -Contain 'Test-SkuIsTenantLevel'
        $names | Should -Contain 'Get-SkuRetiredDate'
        $names | Should -Contain 'Test-HoldsCopilotLicence'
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

    It 'every Helpers function the module calls is named by the guard, or is older than the first function the guard names' {
        # These six were in Helpers before Get-WinningRecommendation, so a Helpers that has that function has them too. A new call to
        # any other Helpers function fails here until the guard names it (Codex on PR #435: Get-LoaHoldEvidenceLabel was left out).
        $older = 'ConvertTo-CsvLine', 'ConvertTo-CsvSafeRows', 'Get-CopilotActiveApps', 'Get-SkuMonthlyPrice', 'Resolve-SkuFriendlyName', 'Write-Log'
        $exports = @((Get-Module Helpers).ExportedFunctions.Keys)
        $called = @($script:owAst.FindAll({ param($n) $n -is [System.Management.Automation.Language.CommandAst] }, $true) |
            ForEach-Object { $_.GetCommandName() } | Where-Object { $_ -and $exports -contains $_ } | Sort-Object -Unique)
        $called | Should -Contain 'Get-LoaHoldEvidenceLabel' -Because 'non-vacuity: the scan sees the module''s calls'
        $named = @(Get-OwGuardNames -Guard @(Get-OwImportGuard -Ast $script:owAst)[0])
        $uncovered = @($called | Where-Object { $named -notcontains $_ -and $older -notcontains $_ })
        $uncovered -join ', ' | Should -BeExactly ''
    }

    It 'a session holding a Helpers without Get-LoaHoldEvidenceLabel gets the module''s own Helpers loaded by the guard (child pwsh)' {
        $repo = (Resolve-Path "$PSScriptRoot\..").Path
        $staleRoot = Join-Path $TestDrive 'stale-helpers'
        Copy-Item -Path "$repo\modules" -Destination $staleRoot -Recurse
        $staleFile = Join-Path $staleRoot 'Helpers.psm1'
        $text = [System.IO.File]::ReadAllText($staleFile)
        $exportLine = [regex]"(?m)^[ \t]*'Get-LoaHoldEvidenceLabel',[ \t]*\r?\n"
        $exportLine.Matches($text).Count | Should -Be 1 -Because 'the stale copy is made by dropping exactly this export'
        [System.IO.File]::WriteAllText($staleFile, $exportLine.Replace($text, ''))
        $script = @"
Import-Module '$staleFile' -Force -DisableNameChecking 3>`$null
'STALE_IN_SESSION=' + (-not (Get-Command Get-LoaHoldEvidenceLabel -ErrorAction SilentlyContinue))
'HASOLDER=' + [bool](Get-Command Get-LoaPaidPool -ErrorAction SilentlyContinue)
Import-Module '$repo\modules\OutputWriter.psm1' -Force -DisableNameChecking 3>`$null
'RESOLVES=' + (& (Get-Module OutputWriter) { [bool](Get-Command Get-LoaHoldEvidenceLabel -ErrorAction SilentlyContinue) })
"@
        $out = @(pwsh -NoProfile -NonInteractive -Command $script 2>&1 | ForEach-Object { "$_" })
        $joined = $out -join "`n"
        $joined | Should -Match 'STALE_IN_SESSION=True' -Because "non-vacuity: the session's Helpers lacks the function; child output: $($out -join ' | ')"
        $joined | Should -Match 'HASOLDER=True' -Because "the session's Helpers passes every older name the guard asks about; child output: $($out -join ' | ')"
        $joined | Should -Match 'RESOLVES=True' -Because "the guard loads the module's own Helpers; child output: $($out -join ' | ')"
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
        $row.'Annual License Cost (EUR)' | Should -BeOfType ([decimal])
        $row.'Annual License Cost (EUR)' | Should -Be 0 -Because 'the per-user cost column stays the ASSESSABLE cost'
    }

    It 'CONTROL: without the marker the same rec on the same row books 0 -- the cap is the assessable AnnualCost, which is all a Dynamics-only account has' {
        $row = New-ClaimTestRow -AnnualCost 0 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1092.00)
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'a claim beside an assessable cost books AnnualCost + the claimed amount, and a competing Tier-2 delta does not add to it' {
        $claim = New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00)
        $delta = New-ClaimTestRec -Savings 200.00 -Tier 2 -Tag 'TEAMS_UNBUNDLING' -Priority 90
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @($claim, $delta)
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1568.04d -Because 'the Tier-1 MAX replaces the Tier-2 sum, and 1,568.04 is exactly the ceiling'
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 1092.00
        $row.'Annual License Cost (EUR)' | Should -Be 476.04
    }

    It 'CONTROL: the same two recs without the marker are capped at the assessable cost, as before' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @((New-ClaimTestRec -Savings 1568.04), (New-ClaimTestRec -Savings 200.00 -Tier 2 -Tag 'TEAMS_UNBUNDLING' -Priority 90))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04d
        $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'the ceiling is AnnualCost plus the marker and not a cent more: 1,568.05 on 476.04 + 1,092.00 is capped at 1,568.04' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.05 -Claim ([decimal]1092.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1568.04d
    }

    It 'a claim that is smaller than the Dynamics cost on the row lifts the ceiling by its own amount only' {
        # A partial claim (the marker names what the card added, not what the account holds): the ceiling follows the marker.
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1000.00 -Claim ([decimal]500.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 976.04d -Because 'the figure 1,000.00 is capped at 476.04 + 500.00'
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 500.00
    }

    It 'the marker is read from Tier-1 recs only: a Tier-2 rec that carries one lifts nothing and column 108 stays 0' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Tier 2 -Claim ([decimal]1092.00))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04d
        $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'the marker is the MAX over the Tier-1 recs' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @((New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00)), (New-ClaimTestRec -Savings 1000.00 -Claim ([decimal]100.00) -Tag 'NEVER_SIGNED_IN' -Priority 30))
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 1092.00
        $row.'Estimated Annual Savings (EUR)' | Should -Be 1568.04d
    }

    It 'a claim is not in a figure the right-size hatch decided: the row books the hatch figure and column 108 is 0' {
        # NoActRightsizeSave is 050-NoActivity's exact-figure escape; the Tier-1 MAX rule is not what decides the row then, so no claim reaches it.
        $hatch = New-ClaimTestRec -Savings 0 -Tag 'NO_ACTIVITY' -Priority 50 -Hatch ([decimal]100.00)
        $claim = New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00)
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @($hatch, $claim)
        $row.'Estimated Annual Savings (EUR)' | Should -Be 100.00
        $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0 -Because 'the claim is not in that figure, so it must not be reported as booked'
    }

    It 'a marker that is not a number claims nothing' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Claim 'not-a-number')
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04d
        $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'a negative marker claims nothing' {
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]-5))
        $row.'Estimated Annual Savings (EUR)' | Should -Be 476.04d
        $row.'Unassessed Licence Claimed (EUR)' | Should -BeOfType ([decimal])
        $row.'Unassessed Licence Claimed (EUR)' | Should -Be 0
    }

    It 'column 108 survives the CSV: the header carries it and the value round-trips for a claiming row' {
        $folder = Join-Path $TestDrive 'claimed-column'
        $row = New-ClaimTestRow -AnnualCost 476.04 -Unassessed 1092.00 -Recs @(New-ClaimTestRec -Savings 1568.04 -Claim ([decimal]1092.00))
        $path = Export-LicenseOptimizationCsv -Rows @($row) -OutputFolder $folder -Timestamp '20261012_130100'
        $back = @(Import-Csv -LiteralPath $path)[0]
        [array]::IndexOf($back.PSObject.Properties.Name, 'Unassessed Licence Claimed (EUR)') | Should -Be 107 -Because 'column 108 keeps its place: the audit-log columns follow it'
        [decimal]::Parse($back.'Unassessed Licence Claimed (EUR)', [System.Globalization.CultureInfo]::InvariantCulture) | Should -Be 1092.00
    }
}

Describe 'Build-UserRow -- the Intune app-protection leg reaches the row as booked: the net counts, a withheld or consumed saving counts as 0 (Lane B, B2, 2026-11-03)' {
    BeforeAll {
        # 255 (Microsoft 365 E3 to Office 365 E1) and 260 (Business Premium to Business Standard) run for real; the cards they write go through Build-UserRow and the CSV writer.
        # The evidence is the collector's shape (Lane B, B1); the states are the ones whose money differs: NOT RUN (master's figure), PRESENT and reaching the account (the net, or the
        # zero card), UNKNOWN (nothing booked, the figure only as prose).
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        $null = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:lbwScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
        $script:lbwInv = [System.Globalization.CultureInfo]::InvariantCulture

        function script:New-LbwEvidence {
            param([Parameter(Mandatory)][string]$Shape)
            $ci = [StringComparer]::OrdinalIgnoreCase
            $ev = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                RegistrationsRead = $true
            }
            switch ($Shape) {
                'Absent'       { $ev.PolicyCount = 0 }
                'Covered'      { [void]$ev.CoveredUpns.Add('test@contoso.com') }
                'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false }
                default { throw "unknown evidence shape $Shape" }
            }
            return $ev
        }
        # A seat, a tenant, the real scenario, the real row.
        function script:Get-LbwRow {
            param([Parameter(Mandatory)][ValidateSet('E3_TO_E1', 'BIZ_PREMIUM_WASTE')][string]$Tag, [string]$Evidence = '')
            $sku = if ($Tag -eq 'E3_TO_E1') { 'SPE_E3' } else { 'SPB' }
            $annual = [math]::Round(([decimal](Get-SkuMonthlyPrice $sku)) * 12, 2)
            $ctx = New-MinimalUserContext -AssignedSkus $sku -AnnualCost $annual -MonthlyCost ([decimal](Get-SkuMonthlyPrice $sku)) -LicenseFriendly (Resolve-SkuFriendlyName $sku)
            $ctx.IsAccountEnabled = $true; $ctx.UsesDesktop = $false; $ctx.MailboxSizeMB = 5000; $ctx.ManagedDeviceCount = 0; $ctx.MatchedScopedCaPolicy = $false
            $tenant = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = (& (Get-Module Helpers) { $script:SkuData })
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }; ManagedDevicesLoaded = $true
                # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
            }
            if ($Evidence) { $tenant.IntuneAppProtection = New-LbwEvidence $Evidence }
            $scenario = @($script:lbwScenarios | Where-Object { $_.Tag -eq $Tag })
            $scenario.Count | Should -Be 1
            $recs = @(Invoke-Scenarios -Scenarios $scenario -Context $ctx -TenantContext $tenant)
            $recs.Count | Should -Be 1 -Because "the $Tag card is visible in every state, the zero card included"
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData (New-MinimalSkuInventoryData)
            return @{ Row = $row; Recs = $recs; Annual = $annual }
        }
        $script:lbwE3Gross = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2)
        $script:lbwE3Net = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'STANDARDPACK') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
        $script:lbwBpGross = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'O365_BUSINESS_PREMIUM')) * 12, 2)
    }

    It '255 before the collector ran books master''s figure: the whole pair (the control every other row is read against)' {
        $r = Get-LbwRow -Tag 'E3_TO_E1'
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:lbwE3Gross
        $script:lbwE3Gross | Should -BeGreaterThan $script:lbwE3Net -Because 'non-vacuity: the deduction moves the figure'
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Medium'
    }

    It '255 PRESENT and reaching the account books the NET on the row (Intune Plan 1 deducted once), at Review, in the card''s own category' {
        $r = Get-LbwRow -Tag 'E3_TO_E1' -Evidence 'Covered'
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:lbwE3Net
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeLessThan $r.Annual -Because 'the net is inside the account''s cost, so the row cap does not cut it'
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Review'
        $r.Row.'Assessment Category' | Should -BeExactly 'E3 to E1 Review'
        $r.Row.'All Tags' | Should -BeLike '*E3_TO_E1*'
        $r.Recs[0].Savings | Should -BeOfType ([decimal])
        $r.Recs[0].Savings | Should -Be $script:lbwE3Net
        (@($r.Recs[0].Metadata.FlaggedSkus) -join '|') | Should -BeExactly 'SPE_E3' -Because 'a booked card keeps its claim stamp'
    }

    It '255 ABSENT books master''s figure at master''s confidence (the card states the bounded absence and nothing moves)' {
        $r = Get-LbwRow -Tag 'E3_TO_E1' -Evidence 'Absent'
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:lbwE3Gross
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Medium'
    }

    It '255 UNKNOWN books nothing: the row counts 0 (a decimal), the card stays visible at Review, and it claims nothing' {
        $r = Get-LbwRow -Tag 'E3_TO_E1' -Evidence 'UnknownScope'
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Review'
        $r.Row.'Assessment Category' | Should -BeExactly 'E3 to E1 Review'
        $r.Recs[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r.Row.Assessment | Should -BeLike '*shown for comparison only, not booked here.*'
    }

    It '260 before the collector ran books master''s figure; PRESENT and reaching the account is the visible zero card (the shipped pair saves less a month than Intune Plan 1 costs): the row counts 0; UNKNOWN counts 0 too' {
        $before = Get-LbwRow -Tag 'BIZ_PREMIUM_WASTE'
        $before.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $before.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:lbwBpGross
        foreach ($shape in @('Covered', 'UnknownScope')) {
            $r = Get-LbwRow -Tag 'BIZ_PREMIUM_WASTE' -Evidence $shape
            $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because $shape
            $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 0 -Because $shape
            $r.Row.'Assessment Confidence' | Should -BeExactly 'Review' -Because $shape
            $r.Row.'Assessment Category' | Should -BeExactly 'Business Premium Review' -Because "$shape : the card stays visible"
            $r.Row.Assessment | Should -Not -Match 'Potential annual savings' -Because $shape
        }
    }

    It 'the figures survive the CSV: the net is written as text 288.84-shaped (two decimals, invariant), the zero cards as 0, and a header-less money column does not appear' {
        $folder = Join-Path $TestDrive 'lane-b-b2'
        $rows = @(
            (Get-LbwRow -Tag 'E3_TO_E1' -Evidence 'Covered').Row
            (Get-LbwRow -Tag 'BIZ_PREMIUM_WASTE' -Evidence 'UnknownScope').Row
        )
        $rows[0].'User Principal Name' = 'netted@contoso.com'
        $rows[1].'User Principal Name' = 'withheld@contoso.com'
        $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $folder -Timestamp '20261103_120000'
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 2
        $back[0].'Estimated Annual Savings (EUR)' | Should -BeExactly $script:lbwE3Net.ToString('0.00', $script:lbwInv)
        $back[1].'Estimated Annual Savings (EUR)' | Should -BeExactly '0'
        [decimal]::Parse($back[0].'Estimated Annual Savings (EUR)', $script:lbwInv) | Should -Be $script:lbwE3Net
    }
}

Describe 'Build-UserRow -- the Intune app-protection leg of the 256 card reaches the row as booked: the net counts, a withheld or consumed saving counts as 0 (Lane B, B2 round 2, 2026-11-03)' {
    BeforeAll {
        # 256 (an email-only holder of an Intune-bearing suite swapped for a standalone Exchange plan) runs for real; its card goes through Build-UserRow and the CSV writer. The evidence is the
        # collector's shape (Lane B, B1); the states are the ones whose money differs: NOT RUN (master's figure), ABSENT (master's figure), PRESENT and reaching the account (the net, or the zero
        # card on a synthetic price), UNKNOWN (nothing booked, the figure only as prose).
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        $script:lbxSku = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.." -WarningAction SilentlyContinue
        $script:lbxScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios")
        $script:lbxInv = [System.Globalization.CultureInfo]::InvariantCulture

        function script:New-LbxEvidence {
            param([Parameter(Mandatory)][string]$Shape)
            $ci = [StringComparer]::OrdinalIgnoreCase
            $ev = @{
                Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
                PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
                AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
                CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
                RegistrationsRead = $true
            }
            switch ($Shape) {
                'Absent'       { $ev.PolicyCount = 0 }
                'Covered'      { [void]$ev.CoveredUpns.Add('test@contoso.com') }
                'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false }
                default { throw "unknown evidence shape $Shape" }
            }
            return $ev
        }
        # A seat that shows email activity only, a tenant, the real scenario, the real row.
        function script:Get-LbxRow {
            param([string]$Sku = 'SPE_E3', [string]$Evidence = '')
            $annual = [math]::Round(([decimal](Get-SkuMonthlyPrice $Sku)) * 12, 2)
            $ctx = New-MinimalUserContext -AssignedSkus $Sku -AnnualCost $annual -MonthlyCost ([decimal](Get-SkuMonthlyPrice $Sku)) -LicenseFriendly (Resolve-SkuFriendlyName $Sku)
            $ctx.IsAccountEnabled = $true
            $ctx.ActiveUser = 'row'; $ctx.TeamsTotal = 0; $ctx.UsesDesktop = $false; $ctx.UsesWeb = $false; $ctx.UsesMobile = $false
            $ctx.SPTotal = 0; $ctx.ODTotal = 0; $ctx.EmailTotal = 20; $ctx.HasAnyActivity = $true
            $ctx.HasArchiveMailbox = $false; $ctx.IsLitigationHold = $false; $ctx.ArchiveStatus = 'None'; $ctx.MailboxSizeMB = 1000
            $tenant = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = (& (Get-Module Helpers) { $script:SkuData })
                AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
                ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
                UserDisabledPlansMap = @{}; Lookups = @{ Activations = @{} }
                # A complete, empty DLP read: without one a move that removes the Exchange DLP right is held (audit finding 37).
                ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            }
            if ($Evidence) { $tenant.IntuneAppProtection = New-LbxEvidence $Evidence }
            $scenario = @($script:lbxScenarios | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' })
            $scenario.Count | Should -Be 1
            $recs = @(Invoke-Scenarios -Scenarios $scenario -Context $ctx -TenantContext $tenant)
            $recs.Count | Should -Be 1 -Because 'the 256 card is visible in every state, the zero card included'
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData (New-MinimalSkuInventoryData)
            return @{ Row = $row; Recs = $recs; Annual = $annual }
        }
        $script:lbxE3Gross = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2)
        $script:lbxE3Net = [math]::Round(((Get-SkuMonthlyPrice 'SPE_E3') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
        $script:lbxBpGross = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD')) * 12, 2)
        $script:lbxBpNet = [math]::Round(((Get-SkuMonthlyPrice 'SPB') - (Get-SkuMonthlyPrice 'EXCHANGESTANDARD') - (Get-SkuMonthlyPrice 'INTUNE_A')) * 12, 2)
    }

    It '256 before the collector ran books master''s figure: the whole swap (the control every other row is read against)' {
        $r = Get-LbxRow
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:lbxE3Gross
        $script:lbxE3Gross | Should -BeGreaterThan $script:lbxE3Net -Because 'non-vacuity: the deduction moves the figure'
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Medium'
        $r.Row.'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade'
    }

    It '256 PRESENT and reaching the account books the NET on the row (Intune Plan 1 deducted once) for a Microsoft 365 E3 and a Business Premium holder, at Review, in the card''s own category, still claiming the suite' {
        foreach ($spec in @(@{ Sku = 'SPE_E3'; Net = $script:lbxE3Net }, @{ Sku = 'SPB'; Net = $script:lbxBpNet })) {
            $r = Get-LbxRow -Sku $spec.Sku -Evidence 'Covered'
            $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because $spec.Sku
            $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $spec.Net -Because $spec.Sku
            $r.Row.'Estimated Annual Savings (EUR)' | Should -BeLessThan $r.Annual -Because "$($spec.Sku) : the net is inside the account's cost, so the row cap does not cut it"
            $r.Row.'Assessment Confidence' | Should -BeExactly 'Review' -Because $spec.Sku
            $r.Row.'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade' -Because $spec.Sku
            $r.Row.'All Tags' | Should -BeLike '*EXO_ONLY_DOWNGRADE*'
            $r.Recs[0].Savings | Should -BeOfType ([decimal])
            $r.Recs[0].Savings | Should -Be $spec.Net
            (@($r.Recs[0].Metadata.FlaggedSkus) -join '|') | Should -BeExactly $spec.Sku -Because 'a booked card keeps its claim stamp'
        }
    }

    It '256 ABSENT books master''s figure at master''s confidence (the card states the bounded absence and nothing moves)' {
        $r = Get-LbxRow -Evidence 'Absent'
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be $script:lbxE3Gross
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Medium'
    }

    It '256 UNKNOWN books nothing: the row counts 0 (a decimal), the card stays visible at Review, it claims nothing and its text quotes the figure as a comparison only' {
        $r = Get-LbxRow -Evidence 'UnknownScope'
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Review'
        $r.Row.'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade'
        $r.Recs[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r.Row.Assessment | Should -BeLike '*shown for comparison only, not booked here.*'
        $r.Row.Assessment | Should -Not -Match 'Potential annual savings'
    }

    It '256 PRESENT where the deduction consumes the whole saving (a SYNTHETIC price for Intune Plan 1): the row counts 0, the card stays visible, it claims nothing and quotes no figure' {
        $saved = $script:lbxSku.MonthlyPrices['INTUNE_A']
        try {
            $script:lbxSku.MonthlyPrices['INTUNE_A'] = [decimal]100.00
            $r = Get-LbxRow -Evidence 'Covered'
        } finally { $script:lbxSku.MonthlyPrices['INTUNE_A'] = $saved }
        $r.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $r.Row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $r.Row.'Assessment Confidence' | Should -BeExactly 'Review'
        $r.Row.'Assessment Category' | Should -BeExactly 'Exchange-Only Downgrade' -Because 'the zero card stays visible'
        $r.Recs[0].Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse
        $r.Row.Assessment | Should -Not -Match 'Potential annual savings|Annual cost'
        $script:lbxSku.MonthlyPrices['INTUNE_A'] | Should -Be $saved -Because 'the price list is put back'
    }

    It 'the figures survive the CSV: the net is written as text (two decimals, invariant), the zero card as 0' {
        $folder = Join-Path $TestDrive 'lane-b-b2-256'
        $rows = @(
            (Get-LbxRow -Evidence 'Covered').Row
            (Get-LbxRow -Evidence 'UnknownScope').Row
        )
        $rows[0].'User Principal Name' = 'netted@contoso.com'
        $rows[1].'User Principal Name' = 'withheld@contoso.com'
        $path = Export-LicenseOptimizationCsv -Rows $rows -OutputFolder $folder -Timestamp '20261103_130000'
        $back = @(Import-Csv -LiteralPath $path)
        $back.Count | Should -Be 2
        $back[0].'Estimated Annual Savings (EUR)' | Should -BeExactly $script:lbxE3Net.ToString('0.00', $script:lbxInv)
        $back[1].'Estimated Annual Savings (EUR)' | Should -BeExactly '0'
        [decimal]::Parse($back[0].'Estimated Annual Savings (EUR)', $script:lbxInv) | Should -Be $script:lbxE3Net
    }
}

# =====================================================================================================================
# Build-UserRow -- the rows of the cards a licence's per-window grace holds back (Lane D, 2026-11-03, D3 part 3)
#
# 095 (and 176 and 178) hold a recently changed licence back: the card stays at Savings 0, Review, Tier 2, with its tag and (095) its
# FlaggedSkus stamp. Build-UserRow adds up the Tier 1-2 figures of a row and writes 'Savings Breakdown' (column 98) from the cards that book
# money (Savings above 0), so a deferred card must add nothing to the row, appear in no breakdown pair, and still be listed in 'All Tags'.
# The cards here are the REAL Evaluate of 095 and 178 on seats whose licence dates come from the REAL Get-LoaLicenseStateEvidence (one fixed
# instant), then Build-UserRow's row. Every control is the same seat with the licence 400 days old: it books, so the zeros below are not a
# row that never booked. The booked figures are the live price list's (Teams Premium 104.40 a year, Visio Plan 2 beside a suite 104.40 as
# the downgrade delta, Project Plan 3 241.92 as the downgrade delta, the 178 legs 249.60 and 145.20), so every pin that matters is a
# different number from its neighbour: a row that booked the wrong card's figure shows.
# =====================================================================================================================
Describe 'Build-UserRow -- the row of a card a licence''s per-window grace holds back books nothing, names no figure and keeps its tag (Lane D, 2026-11-03)' {
    BeforeAll {

        # -- the kit: REAL cards of 095, 176 and 178 on seats whose licence dates come from the REAL Get-LoaLicenseStateEvidence, through the real Build-UserRow --
        # (a test file that imported none of the modules below gets Helpers here; one that did keeps its own instance)
        if (-not (Get-Command Initialize-SkuData -ErrorAction SilentlyContinue)) { Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -DisableNameChecking }
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force -DisableNameChecking
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force -DisableNameChecking
        $script:gdRoot = (Resolve-Path "$PSScriptRoot\..").Path
        $script:gdSku = Initialize-SkuData -ScriptRoot $script:gdRoot -WarningAction SilentlyContinue
        $script:gdDefs = @(Import-Scenarios -Path (Join-Path $script:gdRoot 'scenarios') | Where-Object { $_._SourceFile -like '*095-Shelfware.ps1' -or $_._SourceFile -like '*176-PowerBiActivityRightsize.ps1' -or $_._SourceFile -like '*178-PowerBiPpuActivityReview.ps1' })
        if ($script:gdDefs.Count -ne 3) { throw "expected scenarios 095, 176 and 178, found $($script:gdDefs.Count)" }
        # The audit run's one instant: every licence's age is measured back from it.
        $script:gdRun = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)

        # A licensed, enabled member who is active elsewhere (120 emails, 45 Teams actions), holding $Skus. $Ages: part number -> how many days ago that licence's own
        # state changed, written into the evidence by the real builder (a licence without an age has no row: its date is unknown).
        function script:New-GdSeat {
            param([string]$Upn, [string[]]$Skus, [hashtable]$Ages)
            $ctx = [UserContext]::new()
            $ctx.UPN = $Upn; $ctx.DisplayName = 'Contoso User'; $ctx.IsLicensed = $true; $ctx.IsAccountEnabled = $true; $ctx.UserType = 'Member'
            [decimal]$monthly = 0
            foreach ($sku in $Skus) { $monthly += [decimal](Get-SkuMonthlyPrice $sku) }
            $ctx.SkuList = [string[]]$Skus
            $ctx.AssignedSkus = ($Skus -join '; ')
            $ctx.MonthlyCost = [math]::Round($monthly, 2); $ctx.AnnualCost = [math]::Round($monthly * 12, 2)
            $ctx.LicenseFriendly = ($Skus -join '+')
            $ctx.EffectiveSkuSet = Get-LoaEffectiveSkuSet -SkuList $Skus -SuiteIncludes $script:gdSku.SuiteIncludes -DisabledPlans $null
            $ctx.Capabilities = Merge-UserCapabilities -SkuList $ctx.SkuList
            $ctx.UnknownSkus = [string[]]@(Get-LoaUnknownSkus -SkuList $Skus -SkuData $script:gdSku)
            $ctx.HasUnknownSku = $ctx.UnknownSkus.Count -gt 0
            $ctx.SignInDataLoaded = $true; $ctx.LastSignIn = '2026-10-25'; $ctx.DaysSinceSignIn = 9
            $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''; $ctx.ForwardingTarget = ''
            $ctx.MailboxType = 'UserMailbox'; $ctx.MailboxLocation = 'Cloud'; $ctx.MailboxSizeMB = 1500
            $ctx.HasExchangeEntitlement = $true; $ctx.HasTeamsEntitlement = $true
            $ctx.HasAnyActivity = $true; $ctx.EmailTotal = 120; $ctx.TeamsTotal = 45
            $ctx.ActiveUser = [PSCustomObject]@{ 'User Principal Name' = $Upn }
            $ctx.MissingDataSources = [string[]]@()
            $rows = [System.Collections.Generic.List[object]]::new()
            $partOf = @{}
            $number = 0
            foreach ($part in $Ages.Keys) {
                $number++
                $skuId = '00000000-0000-0000-0000-{0:D12}' -f $number
                $partOf[$skuId] = $part
                $stamp = $script:gdRun.Subtract([timespan]::FromTicks([long][math]::Round([double]$Ages[$part] * [timespan]::TicksPerDay))).ToString('o', [System.Globalization.CultureInfo]::InvariantCulture)
                $rows.Add(@{ skuId = $skuId; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = $stamp })
            }
            $ctx.LicenseStateAsOfUtc = $script:gdRun
            $ctx.LicenseStateBySku = (Get-LoaLicenseStateEvidence -AssignmentStates $rows.ToArray() -SkuIdToPartNumber $partOf -AsOfUtc $script:gdRun)
            return $ctx
        }
        # The tenant: the reports 095 reads; -Pbi adds the Power BI activity token and a COMPLETE 27-day log in which this account did nothing (176's and 178's shape).
        function script:New-GdTenant {
            param([string]$Upn, [switch]$Pbi, [string[]]$DropToken = @(), [switch]$Truncated)
            $t = @{
                AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:gdSku; TenantFamily = 'Enterprise'; ReportPeriod = 'D90'; InactiveSignInDays = 30
                AvailableData = [string[]]@('SignInData', 'ActivityData', 'ActivationsData', 'M365AppUsageData')
                Lookups = @{ Activations = @{} }; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{ $Upn = @() }
                ExoConnected = $true; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0
            }
            if ($Pbi) {
                $t.AvailableData = [string[]]@(@($t.AvailableData) + 'PbiActivityData')
                $t.PbiActivityLoaded = $true; $t.PbiActivityComplete = $true; $t.PbiActivityWindowDays = 27; $t.PbiActivityDaysRead = 28
                $t.PbiActivityProfile = @{}; $t.PbiDatasetMap = @{}; $t.PbiWorkspaceMapComplete = $true; $t.HasQualifyingPbiCapacity = $true
                $t.PbiWorkspaceMap = @{ 'ws-f64' = @{ Name = 'Contoso Sales'; CapacityId = 'cap-1'; Sku = 'F64'; CapacityState = 'Active'; AllowsFreeViewers = $true; IsPpu = $false; IsTrial = $false; IsUnresolvedCapacity = $false; Type = 'Workspace'; IsShared = $true } }
            }
            if ($Truncated) { $t.PbiActivityComplete = $false; $t.PbiActivityDaysRead = 12 }
            $t.AvailableData = [string[]]@($t.AvailableData | Where-Object { $_ -notin $DropToken })
            return $t
        }
        # One seat through the real chain: the scenario's REAL Evaluate (via the engine), then the row Build-UserRow writes for what it returned.
        function script:New-GdUser {
            param([string]$Upn, [string[]]$Skus, [hashtable]$Ages, [ValidateSet('095', '176', '178')][string]$Scenario, [string[]]$DropToken = @(), [switch]$Truncated, [object[]]$ExtraRecs = @())
            $ctx = New-GdSeat -Upn $Upn -Skus $Skus -Ages $Ages
            $tenant = New-GdTenant -Upn $Upn -Pbi:($Scenario -ne '095') -DropToken $DropToken -Truncated:$Truncated
            $def = @($script:gdDefs | Where-Object { $_._SourceFile -like "*$Scenario-*" })
            $recs = @(Invoke-Scenarios -Scenarios $def -Context $ctx -TenantContext $tenant)
            if ($recs.Count -eq 0) { throw "$Upn : scenario $Scenario wrote no card" }
            $recs = @($recs) + @($ExtraRecs | Where-Object { $null -ne $_ })
            $row = Build-UserRow -Context $ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
            return [PSCustomObject]@{ Recs = $recs; Row = $row; Ctx = $ctx }
        }
        # The seats of this Describe, each once.
        $script:gwUser = @{}
        $script:gwUser['gwTpRecent'] = New-GdUser -Upn 'tp-recent@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium') -Ages @{ Microsoft_Teams_Premium = 5 } -Scenario '095'
        $script:gwUser['gwTpMature'] = New-GdUser -Upn 'tp-mature@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium') -Ages @{ Microsoft_Teams_Premium = 400 } -Scenario '095'
        $script:gwUser['gwTpVisio'] = New-GdUser -Upn 'tp-visio@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium', 'VISIOCLIENT') -Ages @{ Microsoft_Teams_Premium = 5; VISIOCLIENT = 400 } -Scenario '095'
        $script:gwUser['gwTpVisioBoth'] = New-GdUser -Upn 'tp-visio-both@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium', 'VISIOCLIENT') -Ages @{ Microsoft_Teams_Premium = 400; VISIOCLIENT = 400 } -Scenario '095'
        $script:gwUser['gwTpProject'] = New-GdUser -Upn 'tp-project@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium', 'PROJECTPROFESSIONAL') -Ages @{ Microsoft_Teams_Premium = 5; PROJECTPROFESSIONAL = 400 } -Scenario '095'
        $script:gwUser['gwProjectTp'] = New-GdUser -Upn 'project-tp@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium', 'PROJECTPROFESSIONAL') -Ages @{ Microsoft_Teams_Premium = 400; PROJECTPROFESSIONAL = 5 } -Scenario '095'
        $script:gwUser['gwBothRecent'] = New-GdUser -Upn 'tp-visio-recent@contoso.com' -Skus @('SPE_E3', 'Microsoft_Teams_Premium', 'VISIOCLIENT') -Ages @{ Microsoft_Teams_Premium = 5; VISIOCLIENT = 5 } -Scenario '095'
        $script:gwUser['gwPpuRecent'] = New-GdUser -Upn 'ppu-recent@contoso.com' -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER') -Ages @{ PBI_PREMIUM_PER_USER = 5 } -Scenario '178'
        $script:gwUser['gwPpuProPart'] = New-GdUser -Upn 'ppu-pro-part@contoso.com' -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 5; POWER_BI_PRO = 400 } -Scenario '178'
        $script:gwUser['gwPpuProMature'] = New-GdUser -Upn 'ppu-pro-mature@contoso.com' -Skus @('SPE_E3', 'PBI_PREMIUM_PER_USER', 'POWER_BI_PRO') -Ages @{ PBI_PREMIUM_PER_USER = 400; POWER_BI_PRO = 400 } -Scenario '178'
        $script:gwProAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'POWER_BI_PRO') * 12, 2)
        $script:gwPpuAnnual = [math]::Round([decimal](Get-SkuMonthlyPrice 'PBI_PREMIUM_PER_USER') * 12, 2)
    }

    It 'the harness: every seat wrote the cards it is named for, and the deferred cards are deferred and the controls are not (non-vacuity of every pin below)' {
        foreach ($case in @(
                @{ Seat = $script:gwUser['gwTpRecent']; Recs = 1; Deferred = 1 }
                @{ Seat = $script:gwUser['gwTpMature']; Recs = 1; Deferred = 0 }
                @{ Seat = $script:gwUser['gwTpVisio']; Recs = 2; Deferred = 1 }
                @{ Seat = $script:gwUser['gwTpVisioBoth']; Recs = 2; Deferred = 0 }
                @{ Seat = $script:gwUser['gwTpProject']; Recs = 2; Deferred = 1 }
                @{ Seat = $script:gwUser['gwProjectTp']; Recs = 2; Deferred = 1 }
                @{ Seat = $script:gwUser['gwBothRecent']; Recs = 2; Deferred = 2 }
                @{ Seat = $script:gwUser['gwPpuRecent']; Recs = 1; Deferred = 1 }
                @{ Seat = $script:gwUser['gwPpuProPart']; Recs = 1; Deferred = 0 }
                @{ Seat = $script:gwUser['gwPpuProMature']; Recs = 1; Deferred = 0 })) {
            @($case.Seat.Recs).Count | Should -Be $case.Recs -Because "$($case.Seat.Row.'User Principal Name') : the cards the scenario wrote"
            @($case.Seat.Recs | Where-Object { $_.Metadata.ContainsKey('GraceDeferred') -and $_.Metadata['GraceDeferred'] }).Count | Should -Be $case.Deferred -Because "$($case.Seat.Row.'User Principal Name') : the deferred cards"
        }
        @($script:gwUser['gwPpuProPart'].Recs[0].Metadata['GraceDeferredSkus']) | Should -Be @('PBI_PREMIUM_PER_USER') -Because 'the partly deferred 178 card holds the Premium Per User leg back'
    }

    It 'a row with ONE deferred card (<Name>) books a typed 0, names no figure in Savings Breakdown, and still lists the tag in All Tags' -ForEach @(
        @{ Name = 'Teams Premium, 095'; Seat = 'gwTpRecent'; Tag = 'INACTIVE_ADDON'; Control = 'gwTpMature'; ControlSavings = 104.40d; ControlBreakdown = 'INACTIVE_ADDON=104.40' }
        @{ Name = 'Premium Per User alone, 178 fully deferred'; Seat = 'gwPpuRecent'; Tag = 'PBI_PPU_SHELFWARE'; Control = ''; ControlSavings = 0d; ControlBreakdown = '' }
    ) {
        $row = $script:gwUser[$Seat].Row
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal]) -Because 'the cell is present and typed: a blank would pass a bare "Should -Be 0"'
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $row.'Savings Breakdown' | Should -BeOfType ([string]) -Because 'the cell is present and typed'
        $row.'Savings Breakdown' | Should -BeExactly '' -Because 'a card that books nothing is in no TAG=amount pair'
        $row.'Savings Breakdown' | Should -Not -BeLike "*$Tag=*" -Because 'the deferred tag is named with no figure, not even 0.00'
        $row.'All Tags' | Should -BeExactly $Tag -Because 'the card is still on the row, in All Tags'
        $row.'Assessment' | Should -Not -BeNullOrEmpty -Because 'and its text is on the row'
        $row.'Assessment' | Should -BeLike '*assignment state last changed*' -Because 'it is the deferred text, not a booked one'
        $row.'Assessment Tier' | Should -Be 2
        $row.'Assessment Confidence' | Should -BeExactly 'Review'
        if ($Control) {
            # CONTROL: the same seat with the licence 400 days old books the figure and names it in the breakdown, so the empty cell above is the deferral
            $controlRow = $script:gwUser[$Control].Row
            $controlRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $controlRow.'Estimated Annual Savings (EUR)' | Should -Be $ControlSavings
            $controlRow.'Savings Breakdown' | Should -BeExactly $ControlBreakdown
            $controlRow.'All Tags' | Should -BeExactly $Tag
        }
    }

    It 'a row with two deferred cards books a typed 0 and no pair, and lists the tag once per card' {
        $row = $script:gwUser['gwBothRecent'].Row
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0
        $row.'Savings Breakdown' | Should -BeOfType ([string])
        $row.'Savings Breakdown' | Should -BeExactly ''
        @($row.'All Tags' -split ';\s*').Count | Should -Be 2 -Because 'one INACTIVE_ADDON entry per card'
        @($row.'All Tags' -split ';\s*' | Where-Object { $_ -ceq 'INACTIVE_ADDON' }).Count | Should -Be 2
    }

    It 'a deferred Teams Premium card beside a booked <Booked> card books exactly the booked card''s figure: the deferred card adds nothing, and names no pair' -ForEach @(
        @{ Booked = 'Visio Plan 2'; Seat = 'gwTpVisio'; Stamp = 'VISIOCLIENT'; Figure = 104.40d; Both = 'gwTpVisioBoth'; BothFigure = 208.80d; BothBreakdown = 'INACTIVE_ADDON=104.40;INACTIVE_ADDON=104.40' }
        @{ Booked = 'Project Plan 3'; Seat = 'gwTpProject'; Stamp = 'PROJECTPROFESSIONAL'; Figure = 241.92d; Both = ''; BothFigure = 0d; BothBreakdown = '' }
    ) {
        $user = $script:gwUser[$Seat]
        $row = $user.Row
        $booked = @($user.Recs | Where-Object { @($_.Metadata['FlaggedSkus']) -contains $Stamp })
        $held = @($user.Recs | Where-Object { @($_.Metadata['FlaggedSkus']) -contains 'Microsoft_Teams_Premium' })
        $booked.Count | Should -Be 1 -Because "the $Booked card"
        $held.Count | Should -Be 1 -Because 'the Teams Premium card'
        $booked[0].Savings | Should -BeOfType ([decimal])
        $booked[0].Savings | Should -Be $Figure -Because "the $Booked card books its figure"
        $held[0].Savings | Should -BeOfType ([decimal])
        $held[0].Savings | Should -Be 0 -Because 'the Teams Premium card is held back'
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be $Figure -Because "the row books exactly the $Booked figure and not a cent for the held-back Teams Premium"
        $row.'Savings Breakdown' | Should -BeExactly ('INACTIVE_ADDON={0}' -f $Figure.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture)) -Because 'one pair, the booked card; the held-back card is in none'
        @($row.'All Tags' -split ';\s*').Count | Should -Be 2 -Because 'both cards are listed'
        if ($Both) {
            # CONTROL: with the Teams Premium licence mature as well, both book and the row is their sum
            $bothRow = $script:gwUser[$Both].Row
            $bothRow.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
            $bothRow.'Estimated Annual Savings (EUR)' | Should -Be $BothFigure
            $bothRow.'Savings Breakdown' | Should -BeExactly $BothBreakdown
        }
    }

    It 'the other way round: a deferred Project card beside a booked Teams Premium card books the Teams Premium figure (104.40) and not the Project one (241.92)' {
        $user = $script:gwUser['gwProjectTp']
        $row = $user.Row
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be 104.40d
        $row.'Savings Breakdown' | Should -BeExactly 'INACTIVE_ADDON=104.40'
        $projectCard = @($user.Recs | Where-Object { @($_.Metadata['FlaggedSkus']) -contains 'PROJECTPROFESSIONAL' })
        $projectCard.Count | Should -Be 1
        $projectCard[0].Savings | Should -BeOfType ([decimal])
        $projectCard[0].Savings | Should -Be 0
        $projectCard[0].Metadata['GraceDeferred'] | Should -Be $true
    }

    It 'the 178 row with a held-back leg books only the legs that book: the Pro leg, not the Premium Per User leg, in the cell and in the breakdown' {
        $row = $script:gwUser['gwPpuProPart'].Row
        $script:gwPpuAnnual | Should -BeGreaterThan 0 -Because 'non-vacuity: the held-back leg has a price'
        $script:gwProAnnual | Should -BeGreaterThan 0
        $row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $row.'Estimated Annual Savings (EUR)' | Should -Be $script:gwProAnnual -Because 'only the Pro leg books'
        $row.'Savings Breakdown' | Should -BeExactly ('PBI_PPU_SHELFWARE={0}' -f $script:gwProAnnual.ToString('0.00', [System.Globalization.CultureInfo]::InvariantCulture))
        $row.'All Tags' | Should -BeExactly 'PBI_PPU_SHELFWARE'
        @($script:gwUser['gwPpuProPart'].Recs[0].Metadata['FlaggedSkus']) | Should -Be @('POWER_BI_PRO') -Because 'and the card''s stamp names only that leg'
        # CONTROL: both legs mature, the row books both
        $control = $script:gwUser['gwPpuProMature'].Row
        $control.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $control.'Estimated Annual Savings (EUR)' | Should -Be ($script:gwPpuAnnual + $script:gwProAnnual)
        ($control.'Estimated Annual Savings (EUR)' - $row.'Estimated Annual Savings (EUR)') | Should -Be $script:gwPpuAnnual -Because 'the difference is exactly the held-back leg'
    }
}
