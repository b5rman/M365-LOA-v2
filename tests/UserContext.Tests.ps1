# UserContext.Tests.ps1 — Pester tests for Build-UserContext
using module ..\modules\Classes.psm1

BeforeAll {
    Import-Module "$PSScriptRoot\..\modules\Helpers.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\GraphCollection.psm1" -Force
    Import-Module "$PSScriptRoot\..\modules\UserContext.psm1" -Force

    # Initialize minimal SkuData for price resolution
    $script:minimalSkuData = Initialize-SkuData -ScriptRoot "$PSScriptRoot\.."

    function New-MockLookups {
        @{
            ActiveUser = @{ 'user@contoso.com' = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'; 'Is Deleted' = 'False'
            }}
            M365App    = @{}; Email = @{}; Teams = @{}; OneDrive = @{}
            SharePoint = @{}; Mailbox = @{}; EmailApp = @{}; ODUsage = @{}
            TeamsDevice = @{}; Activations = @{}; CopilotUsage = @{}
        }
    }

    function New-MockSkuInventoryData {
        @{
            LkpUserObj = @{ 'user@contoso.com' = [PSCustomObject]@{
                DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true
            }}
            UserLicenseMap = @{ 'user@contoso.com' = 'SPE_E3' }
            UserDisabledPlansMap = @{}
            LkpSignIn = @{}; SignInDataLoaded = $true
            LkpMailboxType = @{}; LkpLitigationHold = @{}; LkpArchiveStatus = @{}
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}
            LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = & { $h = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); $h.Add('Global Administrator') | Out-Null; $h.Add('Security Administrator') | Out-Null; $h }
            LkpLicAssignment = @{}
            SkuIdToPartNumber = @{}; GroupNameCache = @{}
        }
    }

    function New-ProvenArchiveAbsenceEvidence {
        $lookups = New-MockLookups
        $lookups.Mailbox['user@contoso.com'] = [pscustomobject]@{
            'User Principal Name' = 'user@contoso.com'
            'Has Archive' = 'No'
            'Storage Used (Byte)' = 0
            'Item Count' = 0
        }
        $sku = New-MockSkuInventoryData
        $sku.LkpArchiveSizeMB = @{}
        $sku.ArchiveSizeLoaded = $true
        $sku.MailboxSweepLoaded = $true
        $sku.RecipientSweepLoaded = $true
        $sku.LkpArchiveStatus = @{ 'user@contoso.com' = 'None' }
        $sku.LkpRecipientArchiveStatus = @{ 'user@contoso.com' = 'None' }
        $sku.LkpCrossPremisesArchive = @{}
        return @{ Lookups = $lookups; Sku = $sku }
    }

    function Invoke-ArchiveEvidenceContext {
        param([hashtable]$Evidence)
        Build-UserContext -UPN 'user@contoso.com' -Lookups $Evidence.Lookups `
            -SkuInventoryData $Evidence.Sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
    }

    function New-MockEntraData {
        # CaDataLoaded=$true by default: production always supplies this key (EntraCollection.psm1:387-408).
        # Tests that need the EntraCA token set it $false or omit the key explicitly.
        @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true }
    }

    function New-MockExoData {
        @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} }
    }

    # BF-060 -- fixture for the teamsDeviceUsage platform-column parse (UserContext.psm1:253-274).
    # A real report row carries EVERY platform column, so the fixture mirrors that shape and
    # switches exactly ONE to 'Yes'; that isolates each column's boolean mapping instead of
    # letting a neighbouring column's flag mask a missing one. 'Yes'/'False' are both spellings
    # the parser's own -in @('True','Yes') test accepts/rejects.
    function New-TeamsDeviceRow {
        param(
            [string]$OnColumn,
            # The table-completeness invariant threads in the columns EXTRACTED from
            # UserContext.psm1 at discovery time, so a future eighth column is really PRESENT in
            # the fixture row -- which is what lets the invariant fail on the missing boolean
            # rather than on a column the fixture never carried. The default list serves the two
            # named product-fact tests below, which each pin one specific column's mapping.
            [string[]]$AllColumns = @('Used Windows','Used Mac','Used Web','Used iOS','Used Android Phone','Used Chrome OS','Used Linux')
        )
        $row = [ordered]@{ 'User Principal Name' = 'user@contoso.com' }
        foreach ($c in $AllColumns) {
            $row[$c] = if ($c -eq $OnColumn) { 'Yes' } else { 'False' }
        }
        return [PSCustomObject]$row
    }

    function New-MockThresholds {
        @{
            ExchangeLow = 5; ExchangeHigh = 50
            TeamsLow = 5; TeamsHigh = 50
            OneDriveLow = 3; OneDriveHigh = 30
            SharePointLow = 3; SharePointHigh = 30
            InactiveSignInDays = 90
        }
    }

    # Audit finding 33: the shared kit of direct + group seats (New-OrRow, New-OrContext, New-OrCaseContext), on this file's own catalogue.
    $script:orSkuData = $script:minimalSkuData
    . "$PSScriptRoot\OverlapRemovalFixtures.ps1"
}

Describe 'Build-UserContext -- UnknownSkus means the catalogue holds no DATA, not no name' {
    BeforeAll {
        function script:Get-UnknownCtx {
            param([string]$Licenses, $SkuData = $script:minimalSkuData)
            $sku = New-MockSkuInventoryData
            $sku.UserLicenseMap = @{ 'user@contoso.com' = $Licenses }
            Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $sku -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $SkuData -Thresholds (New-MockThresholds)
        }
    }

    It 'a named-but-unpriced, unrowed licence is UNKNOWN; a priced standalone and a rowed suite are not' {
        $cat = $script:minimalSkuData
        foreach ($named in @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3')) {
            $cat.FriendlyNames.ContainsKey($named) | Should -BeTrue -Because "non-vacuity: $named is named"
            $cat.MonthlyPrices.ContainsKey($named) | Should -BeFalse -Because "non-vacuity: $named has no price row"
            $cat.SuiteIncludes.ContainsKey($named) | Should -BeFalse
            $cat.PlanCapabilities.ContainsKey($named) | Should -BeFalse
        }
        $cat.MonthlyPrices.ContainsKey('POWER_BI_PRO') | Should -BeTrue -Because 'non-vacuity: the control is a priced standalone'
        $ctx = Get-UnknownCtx -Licenses 'SPE_E3; POWER_BI_PRO; DYN365_BUSCENTRAL_PREMIUM; Microsoft_365_E3'
        @($ctx.UnknownSkus) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM', 'Microsoft_365_E3')
        $ctx.HasUnknownSku | Should -BeTrue
    }

    It 'a recognised-free trial is NOT unknown (owner ruling 2026-10-09), by part number and by product name; a paid named-only licence is' {
        $cat = $script:minimalSkuData
        foreach ($s in @('TEAMS_COMMERCIAL_TRIAL', 'MS_TEAMS_IW')) {
            $cat.FriendlyNames.ContainsKey($s) | Should -BeTrue -Because "non-vacuity: $s is named"
            $cat.MonthlyPrices.ContainsKey($s) | Should -BeFalse -Because "non-vacuity: $s has no price row"
            Test-SkuUnderstood -Sku $s -SkuData $cat | Should -BeFalse -Because "non-vacuity: the catalogue holds no data about $s, so only the free leg keeps it off the list"
        }
        $ctx = Get-UnknownCtx -Licenses 'SPE_E3; TEAMS_COMMERCIAL_TRIAL; MS_TEAMS_IW; DYN365_BUSCENTRAL_PREMIUM'
        @($ctx.UnknownSkus) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
        $ctx.HasUnknownSku | Should -BeTrue
        $trialOnly = Get-UnknownCtx -Licenses 'SPE_E3; TEAMS_COMMERCIAL_TRIAL'
        @($trialOnly.UnknownSkus).Count | Should -Be 0
        $trialOnly.HasUnknownSku | Should -BeFalse
    }

    It 'a stack whose every licence the catalogue holds data about has no unknown SKU' {
        $ctx = Get-UnknownCtx -Licenses 'SPE_E3; POWER_BI_PRO; FLOW_FREE'
        @($ctx.UnknownSkus).Count | Should -Be 0
        $ctx.HasUnknownSku | Should -BeFalse
    }

    It 'a part number the catalogue does not list at all is still unknown' {
        $ctx = Get-UnknownCtx -Licenses 'SPE_E3; ZZ_NOT_IN_THE_CATALOGUE_AT_ALL'
        @($ctx.UnknownSkus) | Should -Be @('ZZ_NOT_IN_THE_CATALOGUE_AT_ALL')
    }

    It 'reads the catalogue the caller passes (not the module-scope one)' {
        $thin = $script:minimalSkuData.Clone()
        $thin.MonthlyPrices = @{ SPE_E3 = 39.67d }
        $ctx = Get-UnknownCtx -Licenses 'SPE_E3; POWER_BI_PRO' -SkuData $thin
        @($ctx.UnknownSkus) | Should -Be @('POWER_BI_PRO') -Because 'POWER_BI_PRO has no row in the PASSED catalogue'
    }
}

Describe 'Build-UserContext' {
    Context 'Basic user creation' {
        It 'Returns a UserContext for a valid licensed user' {
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx | Should -Not -BeNull
            $ctx.GetType().Name | Should -Be 'UserContext'
            $ctx.UPN | Should -Be 'user@contoso.com'
            $ctx.DisplayName | Should -Be 'Test User'
            $ctx.Department | Should -Be 'IT'
            $ctx.IsLicensed | Should -BeTrue
            $ctx.IsGuest | Should -BeFalse
        }

        It 'Returns null for soft-deleted user' {
            $lookups = New-MockLookups
            $lookups.ActiveUser['user@contoso.com'].'Is Deleted' = 'True'
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx | Should -BeNull
        }

        It 'Returns null for user not in directory' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj = @{}
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx | Should -BeNull
        }
    }

    Context 'Activity detection' {
        It 'HasAnyActivity is false when no activity' {
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.HasAnyActivity | Should -BeFalse
            $ctx.EmailTotal | Should -Be 0
            $ctx.TeamsTotal | Should -Be 0
        }

        It 'HasAnyActivity is true when email activity exists' {
            $lookups = New-MockLookups
            $lookups.Email['user@contoso.com'] = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'
                'Send Count' = '15'; 'Receive Count' = '30'; 'Read Count' = '25'
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.HasAnyActivity | Should -BeTrue
            $ctx.EmailSend | Should -Be 15
            $ctx.EmailReceive | Should -Be 30
            $ctx.EmailTotal | Should -Be 45
        }

        It 'HasAnyActivity is true when desktop app usage exists' {
            $lookups = New-MockLookups
            $lookups.M365App['user@contoso.com'] = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'
                'Outlook (Windows)' = 'True'; 'Outlook (Mac)' = 'False'
                'Outlook (Mobile)' = 'False'; 'Outlook (Web)' = 'False'
                'Word (Windows)' = 'False'; 'Word (Mac)' = 'False'
                'Word (Mobile)' = 'False'; 'Word (Web)' = 'False'
                'Excel (Windows)' = 'False'; 'Excel (Mac)' = 'False'
                'Excel (Mobile)' = 'False'; 'Excel (Web)' = 'False'
                'PowerPoint (Windows)' = 'False'; 'PowerPoint (Mac)' = 'False'
                'PowerPoint (Mobile)' = 'False'; 'PowerPoint (Web)' = 'False'
                'OneNote (Windows)' = 'False'; 'OneNote (Mac)' = 'False'
                'OneNote (Mobile)' = 'False'; 'OneNote (Web)' = 'False'
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.UsesDesktop | Should -BeTrue
            $ctx.HasAnyActivity | Should -BeTrue
        }
    }

    Context 'Email app truthiness' {
        It 'Only detects email clients when value is True or Yes' {
            $lookups = New-MockLookups
            $lookups.EmailApp['user@contoso.com'] = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'
                'Outlook For Windows' = 'Outlook for Microsoft 365'; 'Outlook For Mac' = ''
                'Outlook For Web' = ''; 'Outlook For Mobile' = ''
                'Other For Mobile' = ''; 'POP3 App' = 'POP3'
                'IMAP4 App' = ''; 'SMTP App' = 'SMTP'
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.UsesOutlookDesktop | Should -BeTrue
            $ctx.UsesOutlookWeb | Should -BeFalse
            $ctx.EmailClientsStr | Should -Match 'Outlook Windows'
            $ctx.EmailClientsStr | Should -Match 'POP3'
            $ctx.EmailClientsStr | Should -Match 'SMTP'
            $ctx.EmailClientsStr | Should -Not -Match 'Outlook Mac'
            $ctx.EmailClientsStr | Should -Not -Match 'OWA'
        }
    }

    Context 'Mailbox properties' {
        It 'Detects shared mailbox type' {
            $ski = New-MockSkuInventoryData
            $ski.LkpMailboxType['user@contoso.com'] = 'SharedMailbox'
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsSharedMailbox | Should -BeTrue
            $ctx.IsRoomOrEquipment | Should -BeFalse
        }

        It 'Detects room mailbox type' {
            $ski = New-MockSkuInventoryData
            $ski.LkpMailboxType['user@contoso.com'] = 'RoomMailbox'
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsRoomOrEquipment | Should -BeTrue
        }

        It 'Detects litigation hold' {
            $ski = New-MockSkuInventoryData
            $ski.LkpLitigationHold['user@contoso.com'] = $true
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsLitigationHold | Should -BeTrue
        }
    }

    Context 'License assignment timestamp' {
        It 'Populates LastLicenseChange from the most recent lastUpdatedDateTime' {
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'SPE_E3'; 'sku-2' = 'VISIOCLIENT' }
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = '2026-05-01T08:00:00Z' }
                @{ skuId = 'sku-2'; assignedByGroup = $null; state = 'Active'; error = 'None'; lastUpdatedDateTime = '2026-06-09T12:30:00Z' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.LastLicenseChange | Should -Be '2026-06-09'
        }

        It 'Leaves LastLicenseChange empty when no timestamp is present' {
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'SPE_E3' }
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = $null; state = 'Active'; error = 'None' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            # Unset [string] class field is $null; 271's guard treats $null and '' alike.
            $ctx.LastLicenseChange | Should -BeNullOrEmpty
        }
    }

    Context 'Per-licence state evidence' {
        BeforeAll {
            # The injected clock is Kind=Utc, so no expectation depends on the zone of the machine running the suite.
            $script:lscNow = [datetime]::new(2026, 11, 3, 12, 0, 0, [System.DateTimeKind]::Utc)
            function script:New-LscRow {
                param([string]$SkuId, $Updated, [string]$Group = '')
                $row = @{ skuId = $SkuId; assignedByGroup = $(if ($Group) { $Group } else { $null }); state = 'Active'; error = 'None' }
                if ($PSBoundParameters.ContainsKey('Updated')) { $row['lastUpdatedDateTime'] = $Updated }
                return $row
            }
            function script:New-LscContext {
                param($Rows, [datetime]$Now = $script:lscNow)
                $ski = New-MockSkuInventoryData
                $ski.SkuIdToPartNumber = @{ 'sku-1' = 'SPE_E3'; 'sku-2' = 'VISIOCLIENT' }
                $ski.UserLicenseMap['user@contoso.com'] = 'SPE_E3; VISIOCLIENT'
                if ($null -ne $Rows) { $ski.LkpLicAssignment['user@contoso.com'] = $Rows }
                return Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                    -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                    -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds) -Now $Now
            }
        }

        It 'keeps each licence''s own date, and LastLicenseChange stays the account-wide maximum it was' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-1' '2026-05-01T08:00:00Z'), (New-LscRow 'sku-2' '2026-06-09T12:30:00Z'))
            $ctx.LicenseStateBySku.Count | Should -Be 2
            $ctx.LicenseStateBySku['SPE_E3'].Quality | Should -Be 'Valid'
            $ctx.LicenseStateBySku['SPE_E3'].LastChangeUtc | Should -Be ([datetime]::new(2026, 5, 1, 8, 0, 0, [System.DateTimeKind]::Utc))
            $ctx.LicenseStateBySku['VISIOCLIENT'].LastChangeUtc | Should -Be ([datetime]::new(2026, 6, 9, 12, 30, 0, [System.DateTimeKind]::Utc))
            # The value the 'Populates LastLicenseChange' It above pins, beside the new map: the later of the two dates, as text.
            $ctx.LastLicenseChange | Should -BeExactly '2026-06-09'
        }

        It 'a recent change to one licence does not move another licence''s date (the account-wide maximum would)' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-1' '2024-01-01T00:00:00Z'), (New-LscRow 'sku-2' '2026-10-30T09:00:00Z'))
            $ctx.LicenseStateBySku['SPE_E3'].LastChangeUtc.Year | Should -Be 2024
            $ctx.LicenseStateBySku['VISIOCLIENT'].LastChangeUtc.Month | Should -Be 10
            $ctx.LastLicenseChange | Should -BeExactly '2026-10-30' -Because 'the account-wide date is the later of the two, which is why a card about ONE licence cannot read it'
            # CONTROL: with the dates the other way round the entries follow their own licences.
            $swapped = New-LscContext -Rows @((New-LscRow 'sku-1' '2026-10-30T09:00:00Z'), (New-LscRow 'sku-2' '2024-01-01T00:00:00Z'))
            $swapped.LicenseStateBySku['SPE_E3'].LastChangeUtc.Year | Should -Be 2026
            $swapped.LicenseStateBySku['VISIOCLIENT'].LastChangeUtc.Year | Should -Be 2024
            $swapped.LastLicenseChange | Should -BeExactly '2026-10-30'
        }

        It 'reads an offset as the instant it names' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-2' '2026-06-09T14:30:00+02:00'))
            $ctx.LicenseStateBySku['VISIOCLIENT'].LastChangeUtc | Should -Be ([datetime]::new(2026, 6, 9, 12, 30, 0, [System.DateTimeKind]::Utc))
            $ctx.LicenseStateBySku['VISIOCLIENT'].LastChangeUtc.Kind | Should -Be 'Utc'
        }

        It 'a direct row and a group row for one licence are one entry: the latest valid date wins' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-1' '2024-01-01T00:00:00Z'), (New-LscRow 'sku-1' '2026-11-01T00:00:00Z' 'group-1'))
            $ctx.LicenseStateBySku.Count | Should -Be 1
            $ctx.LicenseStateBySku['SPE_E3'].LastChangeUtc | Should -Be ([datetime]::new(2026, 11, 1, 0, 0, 0, [System.DateTimeKind]::Utc))
            $ctx.LicenseAssignmentPath | Should -Be 'Both'
        }

        It 'an unmapped skuId keeps the raw id as its key, exactly as the assignment loop keys the group map' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-1' '2026-05-01T08:00:00Z'), (New-LscRow 'unmapped-id' '2026-10-01T00:00:00Z' 'group-x'))
            $ctx.LicenseStateBySku.ContainsKey('unmapped-id') | Should -BeTrue
            $ctx.LicenseStateBySku.ContainsKey('SPE_E3') | Should -BeTrue
            # The loop above resolves the same way: its group map carries the same raw key.
            $ctx.LicenseGroupsBySku.ContainsKey('unmapped-id') | Should -BeTrue
        }

        It 'a licence with no date on any row is Missing, and the account-wide date stays empty' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-1'), (New-LscRow 'sku-2' ''))
            $ctx.LicenseStateBySku['SPE_E3'].Quality | Should -Be 'Missing'
            $ctx.LicenseStateBySku['VISIOCLIENT'].Quality | Should -Be 'Missing'
            ($null -eq $ctx.LicenseStateBySku['SPE_E3'].LastChangeUtc) | Should -BeTrue
            $ctx.LastLicenseChange | Should -BeNullOrEmpty
        }

        It 'a user with NO assignment rows gets an EMPTY map and the injected clock as a UTC instant' {
            $ctx = New-LscContext -Rows $null
            ($ctx.LicenseStateBySku -is [hashtable]) | Should -BeTrue
            $ctx.LicenseStateBySku.Count | Should -Be 0
            $ctx.LicenseStateAsOfUtc | Should -BeOfType ([datetime])
            $ctx.LicenseStateAsOfUtc | Should -Be $script:lscNow
            $ctx.LicenseStateAsOfUtc.Kind | Should -Be 'Utc'
            # CONTROL: a user with rows gets the same clock, and a map.
            $withRows = New-LscContext -Rows @((New-LscRow 'sku-1' '2026-05-01T08:00:00Z'))
            $withRows.LicenseStateAsOfUtc | Should -Be $script:lscNow
            $withRows.LicenseStateBySku.Count | Should -Be 1
        }

        It 'the clock is the injected Now as a UTC instant: Unspecified is read as UTC, Local is converted, and the map is read against it' {
            # A clock in the future of the real one, so a function that read the real time instead of the injected one cannot pass.
            $utc = [datetime]::new(2031, 5, 5, 12, 0, 0, [System.DateTimeKind]::Utc)
            foreach ($case in @(
                    @{ Name = 'Kind Utc'; Now = $utc },
                    @{ Name = 'Kind Unspecified'; Now = [datetime]::SpecifyKind($utc, [System.DateTimeKind]::Unspecified) },
                    @{ Name = 'Kind Local'; Now = $utc.ToLocalTime() })) {
                # Half an hour either side of the clock: the earlier row is Valid and the later one is Future.
                $ctx = New-LscContext -Rows @((New-LscRow 'sku-1' '2031-05-05T11:30:00Z'), (New-LscRow 'sku-2' '2031-05-05T12:30:00Z')) -Now $case.Now
                $ctx.LicenseStateAsOfUtc | Should -Be $utc -Because $case.Name
                $ctx.LicenseStateAsOfUtc.Kind | Should -Be 'Utc' -Because $case.Name
                $ctx.LicenseStateBySku['SPE_E3'].Quality | Should -Be 'Valid' -Because $case.Name
                $ctx.LicenseStateBySku['VISIOCLIENT'].Quality | Should -Be 'Future' -Because $case.Name
            }
        }

        It 'the class default is an empty map and no clock' {
            $blank = [UserContext]::new()
            ($blank.LicenseStateBySku -is [hashtable]) | Should -BeTrue
            $blank.LicenseStateBySku.Count | Should -Be 0
            ($null -eq $blank.LicenseStateAsOfUtc) | Should -BeTrue
        }

        It 'feeds the grace accessor on the real context: the licence assigned last week is deferred, the older one beside it is not' {
            $ctx = New-LscContext -Rows @((New-LscRow 'sku-1' '2024-03-01T00:00:00Z'), (New-LscRow 'sku-2' '2026-10-27T12:00:00Z'))
            $visio = Get-LicenseGraceForSku -Ctx $ctx -Sku 'VISIOCLIENT' -WindowDays '90'
            $visio.Deferred | Should -BeTrue
            $visio.DaysHeld | Should -Be 7
            $visio.DaysRemaining | Should -Be 83
            $e3 = Get-LicenseGraceForSku -Ctx $ctx -Sku 'SPE_E3' -WindowDays '90'
            $e3.Quality | Should -Be 'Valid'
            $e3.Deferred | Should -BeFalse
            # CONTROL: an account with no rows is Missing, so it keeps the booking the card made before.
            $none = Get-LicenseGraceForSku -Ctx (New-LscContext -Rows $null) -Sku 'VISIOCLIENT' -WindowDays '90'
            $none.Quality | Should -Be 'Missing'
            $none.Deferred | Should -BeFalse
        }
    }

    Context 'License overlap detection' {
        It 'Detects direct+group overlap for same SKU' {
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-id-1' = 'SPE_E3' }
            $ski.GroupNameCache = @{ 'group-id-1' = 'LicenseGroup-E3' }
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-id-1'; assignedByGroup = $null; state = 'Active'; error = 'None' }
                @{ skuId = 'sku-id-1'; assignedByGroup = 'group-id-1'; state = 'Active'; error = 'None' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.HasOverlap | Should -BeTrue
            $ctx.LicenseAssignmentPath | Should -Be 'Both'
            $ctx.LicenseGroups | Should -Match 'LicenseGroup-E3'
        }

        # ---- Audit finding 33: which direct assignments can be REMOVED is proven, separately from the descriptive overlap ----
        It 'finding 33, <Name>: removable = [<Removable>], kept by [<Groups>], errors = [<Errors>]; the descriptive overlap is unchanged' -ForEach @(
            @{ Name = 'GroupError';            Removable = '';       Groups = '';                  Errors = 'SPE_E3: DependencyViolation' }
            @{ Name = 'GroupActive';           Removable = 'SPE_E3'; Groups = 'LIC-E3-A';          Errors = '' }
            @{ Name = 'DirectErrorCovered';    Removable = 'SPE_E3'; Groups = 'LIC-E3-A';          Errors = 'SPE_E3: CountViolation' }
            @{ Name = 'DirectErrorNoEvidence'; Removable = '';       Groups = '';                  Errors = 'SPE_E3: CountViolation' }
            @{ Name = 'GroupActiveWithError';  Removable = '';       Groups = '';                  Errors = 'SPE_E3: MutuallyExclusiveViolation' }
            @{ Name = 'GroupDisablesExtra';    Removable = '';       Groups = '';                  Errors = '' }
            @{ Name = 'EqualDisabledSets';     Removable = 'SPE_E3'; Groups = 'LIC-E3-A';          Errors = '' }
            @{ Name = 'TwoComplementary';      Removable = 'SPE_E3'; Groups = 'LIC-E3-A; LIC-E3-B'; Errors = '' }
            @{ Name = 'NoEvidence';            Removable = '';       Groups = '';                  Errors = '' }
        ) {
            $ctx = New-OrCaseContext $Name
            # The raw path and overlap diagnostics say what they said before, whatever the state of either leg.
            $ctx.HasOverlap | Should -BeTrue
            $ctx.LicenseAssignmentPath | Should -Be 'Both'
            ($ctx.OverlappingPartNums -join '; ') | Should -Be 'SPE_E3'
            $ctx.OverlappingSkus | Should -Be 'Microsoft 365 E3'
            $ctx.LicenseGroupsBySku.ContainsKey('SPE_E3') | Should -BeTrue
            $ctx.LicenseErrors | Should -Be $Errors
            # The proven subset.
            ($ctx.RemovableDirectPartNums -join '; ') | Should -Be $Removable
            $ctx.RemovableDirectSkus | Should -Be $(if ($Removable) { 'Microsoft 365 E3' } else { '' })
            $ctx.RemovableDirectGroupsBySku.Count | Should -Be $(if ($Removable) { 1 } else { 0 })
            if ($Removable) { ($ctx.RemovableDirectGroupsBySku['SPE_E3'] -join '; ') | Should -Be $Groups }
        }

        It 'finding 33: changing ONLY the group leg from Error to Active is what makes the direct assignment removable' {
            $errorRows = Get-OrCaseRows 'GroupError'
            $activeRows = Get-OrCaseRows 'GroupActive'
            # The two seats differ in the group row's state and error, and in nothing else.
            $errorRows[0].Keys | ForEach-Object { $activeRows[0][$_] | Should -Be $errorRows[0][$_] }
            $activeRows[1].skuId | Should -Be $errorRows[1].skuId
            $activeRows[1].assignedByGroup | Should -Be $errorRows[1].assignedByGroup
            (New-OrContext -Rows $errorRows).RemovableDirectPartNums.Count | Should -Be 0
            (New-OrContext -Rows $activeRows).RemovableDirectPartNums.Count | Should -Be 1
        }

        It 'finding 33: one safe and one unsafe licence on the same account -- only the safe one is removable, both stay in the overlap' {
            $ctx = New-OrCaseContext 'SafePlusUnsafe'
            ($ctx.OverlappingPartNums | Sort-Object) -join '; ' | Should -Be 'SPE_E3; VISIOCLIENT'
            ($ctx.RemovableDirectPartNums -join '; ') | Should -Be 'SPE_E3'
            $ctx.RemovableDirectSkus | Should -Be 'Microsoft 365 E3'
            $ctx.RemovableDirectGroupsBySku.ContainsKey('VISIOCLIENT') | Should -BeFalse
            $ctx.LicenseErrors | Should -Be 'VISIOCLIENT: DependencyViolation'
        }

        It 'finding 33: a group leg is a provider only when <Why>' -ForEach @(
            @{ Why = 'its state is not Disabled';                  Row = @{ State = 'Disabled' } }
            @{ Why = 'its state is not Error (error cleared)';     Row = @{ State = 'Error' } }
            @{ Why = 'its state is not ActiveWithError';           Row = @{ State = 'ActiveWithError' } }
            @{ Why = 'its state is a known one';                   Row = @{ State = 'Pending' } }
            @{ Why = 'it states a state at all';                   Row = @{ NoState = $true } }
            @{ Why = 'an Active row carries no error code';        Row = @{ ErrorCode = 'CountViolation' } }
            @{ Why = 'it states its disabled plans';               Row = @{ NoPlans = $true } }
            @{ Why = 'the run could name the group';               Row = @{ Group = 'grp-unnamed' } }
        ) {
            $groupArgs = @{ Sku = 'sku-e3'; Group = 'grp-a' }
            foreach ($key in $Row.Keys) { $groupArgs[$key] = $Row[$key] }
            $ctx = New-OrContext -Rows @((New-OrRow 'sku-e3'), (New-OrRow @groupArgs))
            $ctx.HasOverlap | Should -BeTrue
            $ctx.RemovableDirectPartNums.Count | Should -Be 0
            # CONTROL: the same direct row beside a plain healthy group row is removable.
            (New-OrCaseContext 'GroupActive').RemovableDirectPartNums.Count | Should -Be 1
        }

        It 'finding 33: an explicit empty disabled-plan list is evidence, a missing or $null property is not' {
            $missing = New-OrContext -Rows @((New-OrRow 'sku-e3' -NoPlans), (New-OrRow 'sku-e3' -Group 'grp-a'))
            $missing.RemovableDirectPartNums.Count | Should -Be 0
            $nullRow = New-OrRow 'sku-e3'; $nullRow.disabledPlans = $null
            (New-OrContext -Rows @($nullRow, (New-OrRow 'sku-e3' -Group 'grp-a'))).RemovableDirectPartNums.Count | Should -Be 0
            $empty = New-OrContext -Rows @((New-OrRow 'sku-e3' -Disabled @()), (New-OrRow 'sku-e3' -Group 'grp-a' -Disabled @()))
            ($empty.RemovableDirectPartNums -join '; ') | Should -Be 'SPE_E3'
        }

        It 'finding 33: plan coverage -- <Why>' -ForEach @(
            @{ Why = 'a group that switches off FEWER plans than the direct assignment covers it'; Direct = @('plan-1', 'plan-2'); A = @('plan-1'); B = $null; Expect = 1 }
            @{ Why = 'plan ids compare without regard to case';                                  Direct = @('PLAN-1');           A = @('plan-1'); B = $null; Expect = 1 }
            @{ Why = 'two groups that switch off the SAME extra plan do not cover it';           Direct = @();                   A = @('plan-1'); B = @('plan-1'); Expect = 0 }
            @{ Why = 'two groups cover jointly only what the direct assignment enables';         Direct = @('plan-2');           A = @('plan-1', 'plan-2'); B = @('plan-2'); Expect = 1 }
        ) {
            $rows = [System.Collections.Generic.List[object]]::new()
            $rows.Add((New-OrRow 'sku-e3' -Disabled $Direct))
            $rows.Add((New-OrRow 'sku-e3' -Group 'grp-a' -Disabled $A))
            if ($null -ne $B) { $rows.Add((New-OrRow 'sku-e3' -Group 'grp-b' -Disabled $B)) }
            (New-OrContext -Rows $rows.ToArray()).RemovableDirectPartNums.Count | Should -Be $Expect
        }

        It 'finding 33: an errored group beside a healthy covering one -- removable, and only the healthy group is named' {
            $ctx = New-OrContext -Rows @((New-OrRow 'sku-e3'), (New-OrRow 'sku-e3' -Group 'grp-a' -State 'Error' -ErrorCode 'CountViolation'), (New-OrRow 'sku-e3' -Group 'grp-b'))
            ($ctx.RemovableDirectPartNums -join '; ') | Should -Be 'SPE_E3'
            ($ctx.RemovableDirectGroupsBySku['SPE_E3'] -join '; ') | Should -Be 'LIC-E3-B'
            # The stack-wide and per-licence group lists still name both.
            ($ctx.LicenseGroupsBySku['SPE_E3'] -join '; ') | Should -Be 'LIC-E3-A; LIC-E3-B'
            $ctx.LicenseErrors | Should -Be 'SPE_E3: CountViolation'
        }

        It 'finding 33: a group-only or direct-only licence is never removable, and an account with no rows has empty collections' {
            (New-OrContext -Rows @((New-OrRow 'sku-e3' -Group 'grp-a'))).RemovableDirectPartNums.Count | Should -Be 0
            (New-OrContext -Rows @((New-OrRow 'sku-e3'))).RemovableDirectPartNums.Count | Should -Be 0
            $none = New-OrContext -Rows $null
            $none.RemovableDirectPartNums.Count | Should -Be 0
            ($none.RemovableDirectGroupsBySku -is [hashtable]) | Should -BeTrue
            $none.RemovableDirectGroupsBySku.Count | Should -Be 0
            $none.RemovableDirectSkus | Should -Be ''
            $blank = [UserContext]::new()
            ($null -ne $blank.RemovableDirectPartNums) | Should -BeTrue
            $blank.RemovableDirectPartNums.Count | Should -Be 0
            $blank.RemovableDirectGroupsBySku.Count | Should -Be 0
        }

        It 'finding 33: the three proven-removable fields are in the orchestrator''s stale-class probe' {
            # A session that still holds the old [UserContext] must stop with "restart pwsh", not fail on every user at the first assignment.
            $source = Get-Content "$PSScriptRoot/../Invoke-M365LOA.ps1" -Raw
            $match = [regex]::Match($source, '\$_requiredCtxProps\s*=\s*@\((?<body>[^)]*)\)')
            $match.Success | Should -BeTrue
            $probe = @([regex]::Matches($match.Groups['body'].Value, "'(?<n>[^']+)'") | ForEach-Object { $_.Groups['n'].Value })
            foreach ($name in 'RemovableDirectPartNums', 'RemovableDirectSkus', 'RemovableDirectGroupsBySku') {
                $probe | Should -Contain $name
                ([UserContext]::new()).PSObject.Properties[$name] | Should -Not -BeNullOrEmpty
            }
        }

        It 'No overlap when different SKUs via direct and group' {
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'SPE_E3'; 'sku-2' = 'VISIOCLIENT' }
            $ski.GroupNameCache = @{ 'grp-1' = 'E3-Group' }
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = $null; state = 'Active'; error = 'None' }
                @{ skuId = 'sku-2'; assignedByGroup = 'grp-1'; state = 'Active'; error = 'None' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.HasOverlap | Should -BeFalse
            $ctx.LicenseAssignmentPath | Should -Be 'Both'
        }

        It 'Maps each SKU to the group(s) that assign IT, leaving a direct-only SKU absent' {
            # A6: ctx.LicenseGroups is the STACK-WIDE list, which 115 and 165 read on purpose.
            # A card proposing a change to ONE licence needs the group(s) holding that one, or
            # it tells the admin to touch five groups for one licence (run 20260902_201750).
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'SPB'; 'sku-2' = 'POWER_BI_PRO'; 'sku-3' = 'VISIOCLIENT' }
            $ski.GroupNameCache = @{ 'grp-spb' = 'LICP_Business_Premium'; 'grp-pbi' = 'LICP_PowerBI_Pro' }
            $ski.UserLicenseMap['user@contoso.com'] = 'SPB; POWER_BI_PRO; VISIOCLIENT'
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = 'grp-spb'; state = 'Active'; error = 'None' }
                @{ skuId = 'sku-2'; assignedByGroup = 'grp-pbi'; state = 'Active'; error = 'None' }
                @{ skuId = 'sku-3'; assignedByGroup = $null;     state = 'Active'; error = 'None' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.LicenseGroupsBySku | Should -Not -BeNullOrEmpty
            ([string[]]$ctx.LicenseGroupsBySku['POWER_BI_PRO']) | Should -Be @('LICP_PowerBI_Pro')
            ([string[]]$ctx.LicenseGroupsBySku['SPB']) | Should -Be @('LICP_Business_Premium')
            # The directly assigned SKU has no group to name, so it is ABSENT rather than
            # present-and-empty: Get-LicenseGroupNote returns '' on a missing key, and a
            # present-but-empty entry would be a second way to say the same thing.
            $ctx.LicenseGroupsBySku.ContainsKey('VISIOCLIENT') | Should -BeFalse
            # And the stack-wide string is untouched by the new map -- byte-identical to the
            # value this same fixture produced before A6 (sorted, '; '-joined).
            $ctx.LicenseGroups | Should -BeExactly 'LICP_Business_Premium; LICP_PowerBI_Pro'
            $ctx.LicenseAssignmentPath | Should -Be 'Both'
        }

        It 'Keeps two group names for one SKU, sorted, matching the stack-wide order' {
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'POWER_BI_PRO' }
            $ski.GroupNameCache = @{ 'g-b' = 'Zeta_Group'; 'g-a' = 'Alpha_Group' }
            $ski.UserLicenseMap['user@contoso.com'] = 'POWER_BI_PRO'
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = 'g-b'; state = 'Active'; error = 'None' }
                @{ skuId = 'sku-1'; assignedByGroup = 'g-a'; state = 'Active'; error = 'None' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            ([string[]]$ctx.LicenseGroupsBySku['POWER_BI_PRO']) | Should -Be @('Alpha_Group', 'Zeta_Group')
            $ctx.LicenseGroups | Should -BeExactly 'Alpha_Group; Zeta_Group'
        }

        It 'Keeps an unresolved group id RAW, exactly as the stack-wide string does' {
            # GroupNameCache had no name for it, so both surfaces carry the object id and the
            # rendering layer (Get-LicenseGroupNote) decides how to say "the lookup failed" --
            # this layer must not invent a name or drop the group.
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'POWER_BI_PRO' }
            $ski.GroupNameCache = @{}
            $ski.UserLicenseMap['user@contoso.com'] = 'POWER_BI_PRO'
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = 'efc62fa7-a028-4819-b519-73dbd720ee84'; state = 'Active'; error = 'None' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            ([string[]]$ctx.LicenseGroupsBySku['POWER_BI_PRO']) | Should -Be @('efc62fa7-a028-4819-b519-73dbd720ee84')
            $ctx.LicenseGroups | Should -BeExactly 'efc62fa7-a028-4819-b519-73dbd720ee84'
        }

        It 'Leaves the map EMPTY when the account has no assignment states at all' {
            # The no-licAssignment branch, where LicenseGroups is set to '': the map has to be
            # an empty hashtable there, not $null, or every reader needs its own guard.
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            # Tested as an OBJECT, never through the pipeline: an empty hashtable pipes as
            # nothing, so `Should -Not -BeNull` on the pipeline would fail on a correct value.
            ($null -eq $ctx.LicenseGroupsBySku) | Should -BeFalse
            $ctx.LicenseGroupsBySku.Count | Should -Be 0
            $ctx.LicenseGroups | Should -BeExactly ''
        }

        It 'Captures license assignment errors' {
            $ski = New-MockSkuInventoryData
            $ski.SkuIdToPartNumber = @{ 'sku-1' = 'SPE_E3' }
            $ski.LkpLicAssignment['user@contoso.com'] = @(
                @{ skuId = 'sku-1'; assignedByGroup = $null; state = 'Error'; error = 'CountViolation' }
            )
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.LicenseErrors | Should -Match 'CountViolation'
        }
    }

    Context 'Sign-in activity' {
        It 'Sets IsDormant when sign-in exceeds threshold' {
            $ski = New-MockSkuInventoryData
            $ski.LkpSignIn['user@contoso.com'] = @{
                lastSignInDateTime = (Get-Date).AddDays(-100).ToString('o')
                lastNonInteractiveSignInDateTime = $null
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsDormant | Should -BeTrue
            $ctx.DaysSinceSignIn | Should -BeGreaterOrEqual 99
        }

        It 'Not dormant for recent sign-in' {
            $ski = New-MockSkuInventoryData
            $ski.LkpSignIn['user@contoso.com'] = @{
                lastSignInDateTime = (Get-Date).AddDays(-5).ToString('o')
                lastNonInteractiveSignInDateTime = $null
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsDormant | Should -BeFalse
        }

        It 'DaysSinceSignIn is exact for a UTC (Z) timestamp against a UTC Now' {
            # Regression: Graph returns Kind=Utc 'Z' timestamps; $Now must be UTC too, else
            # TimeSpan subtraction inflates the count by the machine UTC offset. Exactly
            # 30 days apart -> exactly 30, not 30 +/- offset.
            $utcNow = [datetime]::Parse('2026-06-11T00:00:00Z', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $ski = New-MockSkuInventoryData
            $ski.LkpSignIn['user@contoso.com'] = @{
                lastSignInDateTime = '2026-05-12T00:00:00Z'
                lastNonInteractiveSignInDateTime = $null
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds) -Now $utcNow
            $ctx.DaysSinceSignIn | Should -Be 30
        }
    }

    Context 'Workload last-activity history (2026-07-12, 040-Dormant AUTOMATION_ACCOUNT evidence)' {
        It 'Leaves LastWorkloadActivity empty when ActiveUserDetail carries no activity dates' {
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.LastWorkloadActivity | Should -Be ''
            $ctx.DaysSinceLastWorkloadActivity | Should -Be ''
            $ctx.LastWorkloadActivitySource | Should -Be ''
        }

        It 'Picks up a single recorded workload activity date' {
            $utcNow = [datetime]::Parse('2026-07-12T00:00:00Z', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $lookups = New-MockLookups
            $lookups.ActiveUser['user@contoso.com'] = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'; 'Is Deleted' = 'False'
                'Teams Last Activity Date' = '2026-01-30'
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds) -Now $utcNow
            $ctx.LastWorkloadActivity | Should -Be '2026-01-30'
            $ctx.DaysSinceLastWorkloadActivity | Should -Be 163
            $ctx.LastWorkloadActivitySource | Should -Be 'Teams'
        }

        It 'Picks the MOST RECENT of several recorded workload dates, not the first field' {
            $utcNow = [datetime]::Parse('2026-07-12T00:00:00Z', [System.Globalization.CultureInfo]::InvariantCulture, [System.Globalization.DateTimeStyles]::RoundtripKind)
            $lookups = New-MockLookups
            $lookups.ActiveUser['user@contoso.com'] = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'; 'Is Deleted' = 'False'
                'Exchange Last Activity Date'   = '2025-11-01'
                'Teams Last Activity Date'      = '2026-01-30'
                'OneDrive Last Activity Date'   = '2026-01-30'
                'SharePoint Last Activity Date' = '2026-01-29'
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds) -Now $utcNow
            $ctx.LastWorkloadActivity | Should -Be '2026-01-30'
            # Tie between Teams and OneDrive on the same date -- both named, fixed field order
            $ctx.LastWorkloadActivitySource | Should -Be 'Teams/OneDrive'
        }

        It 'Does not assert "never recorded" when ActiveUserDetail itself is missing for the user' {
            $lookups = New-MockLookups
            $lookups.ActiveUser = @{}
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.LastWorkloadActivity | Should -Be ''
            $ctx.MissingDataSources | Should -Contain 'ActiveUserDetail'
        }
    }

    Context 'Missing data sources -- CloudLicensing marker (#24, tenant-wide flag mirrored per-row like EXOConfig)' {
        It 'Carries the CloudLicensing token when SkuInventoryData.CloudLicensingLoaded is $false' {
            $ski = New-MockSkuInventoryData
            $ski.CloudLicensingLoaded = $false
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Contain 'CloudLicensing'
        }

        It 'Does NOT carry the CloudLicensing token when SkuInventoryData.CloudLicensingLoaded is $true' {
            $ski = New-MockSkuInventoryData
            $ski.CloudLicensingLoaded = $true
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Not -Contain 'CloudLicensing'
        }

        It 'Treats an absent CloudLicensingLoaded key the same as $false (fails safe -- back-compat with trimmed fixtures)' {
            $ski = New-MockSkuInventoryData
            # Deliberately no CloudLicensingLoaded key at all.
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Contain 'CloudLicensing'
        }

        It 'Carries the token on a PARTIAL failure: allotments loaded but ClAssignmentErrorsLoaded is $false (cubic PR #101)' {
            # The assignmentErrors sub-fetch has its own catch in SkuInventory.psm1, so
            # CloudLicensingLoaded=$true does not prove the errors map was collected.
            $ski = New-MockSkuInventoryData
            $ski.CloudLicensingLoaded = $true
            $ski.ClAssignmentErrorsLoaded = $false
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Contain 'CloudLicensing'
        }

        It 'Does NOT carry the token when both flags are $true, and an ABSENT sub-flag key stays clean (null-guarded -- the primary flag owns fail-safe)' {
            $ski = New-MockSkuInventoryData
            $ski.CloudLicensingLoaded = $true
            $ski.ClAssignmentErrorsLoaded = $true
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Not -Contain 'CloudLicensing'
            # Absent sub-flag (pre-fix contract / trimmed fixture): must NOT add the marker
            # when the primary flag is $true -- pinned by the unchanged 'Does NOT carry' test
            # above, which sets only CloudLicensingLoaded.
        }
    }

    Context 'Missing data sources -- EntraCA marker (tenant-wide CA-fetch flag mirrored per-row like EXOConfig)' {
        It 'Carries the EntraCA token when EntraData.CaDataLoaded is $false' {
            $entra = New-MockEntraData
            $entra.CaDataLoaded = $false
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData $entra `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Contain 'EntraCA'
        }

        It 'Does NOT carry the EntraCA token when EntraData.CaDataLoaded is $true' {
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Not -Contain 'EntraCA'
        }

        It 'Treats an absent CaDataLoaded key the same as $false (fails safe -- CloudLicensing precedent)' {
            $entra = @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null }  # no CaDataLoaded key
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData $entra `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSources | Should -Contain 'EntraCA'
        }

        It 'EntraCA is stamped into MissingDataSourcesStr (the single Missing Data Sources CSV column), not a new column' {
            $entra = New-MockEntraData
            $entra.CaDataLoaded = $false
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData $entra `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.MissingDataSourcesStr | Should -Match 'EntraCA'
        }
    }

    Context 'Archive size evidence and missing-data marker' {
        It 'retains a valid reading when a later stage failure leaves ArchiveSizeLoaded false' {
            $evidence = New-ProvenArchiveAbsenceEvidence
            $evidence.Sku.ArchiveSizeLoaded = $false
            $evidence.Sku.LkpArchiveSizeMB['user@contoso.com'] = [decimal]73.25

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.ArchiveSizeMB | Should -BeOfType ([decimal])
            $ctx.ArchiveSizeMB | Should -Be ([decimal]73.25)
            $ctx.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        }

        It 'retains a measured zero without treating it as missing' {
            $evidence = New-ProvenArchiveAbsenceEvidence
            $evidence.Sku.ArchiveSizeLoaded = $false
            $evidence.Sku.LkpArchiveSizeMB['user@contoso.com'] = [decimal]0

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.ArchiveSizeMB | Should -BeOfType ([decimal])
            $ctx.ArchiveSizeMB | Should -Be ([decimal]0)
            $ctx.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        }

        It 'marks every archive-positive source without a size as unmeasured: <Cause>' -TestCases @(
            @{ Cause = 'Graph mailbox report' }
            @{ Cause = 'mailbox archive status' }
            @{ Cause = 'recipient archive status' }
            @{ Cause = 'cross-premises archive map' }
        ) {
            param($Cause)
            $evidence = New-ProvenArchiveAbsenceEvidence
            switch ($Cause) {
                'Graph mailbox report'        { $evidence.Lookups.Mailbox['user@contoso.com'].'Has Archive' = 'Yes' }
                'mailbox archive status'      { $evidence.Sku.LkpArchiveStatus['user@contoso.com'] = 'Active' }
                'recipient archive status'    { $evidence.Sku.LkpRecipientArchiveStatus['user@contoso.com'] = 'Active' }
                'cross-premises archive map'  { $evidence.Sku.LkpCrossPremisesArchive['user@contoso.com'] = $true }
            }

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.ArchiveSizeMB | Should -BeNullOrEmpty
            $ctx.MissingDataSources | Should -Contain 'ArchiveSize' -Because "$Cause proves an archive exists but supplies no measured total"
        }

        It 'accepts absence only when every independent evidence leg is present' {
            $evidence = New-ProvenArchiveAbsenceEvidence

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.ArchiveSizeMB | Should -BeNullOrEmpty
            $ctx.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        }

        It 'keeps proven absence unmarked when archive-size collection is incomplete because of <Cause>' -TestCases @(
            @{ Cause = 'size opt-out' }
            @{ Cause = 'population cap' }
            @{ Cause = 'failure breaker' }
            @{ Cause = 'organization preflight failure' }
        ) {
            param($Cause)
            $evidence = New-ProvenArchiveAbsenceEvidence
            $evidence.Sku.ArchiveSizeLoaded = $false

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.ArchiveSizeMB | Should -BeNullOrEmpty
            $ctx.MissingDataSources | Should -Not -Contain 'ArchiveSize' -Because "$Cause does not erase independent per-user absence evidence"
        }

        It 'marks a missing evidence leg as unmeasured: <Leg>' -TestCases @(
            @{ Leg = 'mailbox sweep'; Mutation = 'MailboxSweepLoaded' }
            @{ Leg = 'recipient sweep'; Mutation = 'RecipientSweepLoaded' }
            @{ Leg = 'mailbox status row'; Mutation = 'MailboxStatus' }
            @{ Leg = 'recipient status row'; Mutation = 'RecipientStatus' }
            @{ Leg = 'Graph mailbox row'; Mutation = 'GraphRow' }
            @{ Leg = 'Graph explicit Has Archive value'; Mutation = 'GraphValue' }
        ) {
            param($Leg, $Mutation)
            $evidence = New-ProvenArchiveAbsenceEvidence
            switch ($Mutation) {
                'MailboxSweepLoaded'   { $evidence.Sku.MailboxSweepLoaded = $false }
                'RecipientSweepLoaded' { $evidence.Sku.RecipientSweepLoaded = $false }
                'MailboxStatus'        { [void]$evidence.Sku.LkpArchiveStatus.Remove('user@contoso.com') }
                'RecipientStatus'      { [void]$evidence.Sku.LkpRecipientArchiveStatus.Remove('user@contoso.com') }
                'GraphRow'             { [void]$evidence.Lookups.Mailbox.Remove('user@contoso.com') }
                'GraphValue'           { $evidence.Lookups.Mailbox['user@contoso.com'] = [pscustomobject]@{ 'User Principal Name' = 'user@contoso.com' } }
            }

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.MissingDataSources | Should -Contain 'ArchiveSize' -Because "$Leg is required to prove absence"
        }

        It 'lets a positive source override conflicting None states' {
            $evidence = New-ProvenArchiveAbsenceEvidence
            $evidence.Sku.LkpCrossPremisesArchive['user@contoso.com'] = $true

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.MissingDataSources | Should -Contain 'ArchiveSize'
        }

        It 'keeps the ArchiveSize marker synchronized in the array and display string' {
            $evidence = New-ProvenArchiveAbsenceEvidence
            $evidence.Lookups.Mailbox['user@contoso.com'] = [pscustomobject]@{
                'User Principal Name' = 'user@contoso.com'
            }

            $ctx = Invoke-ArchiveEvidenceContext $evidence

            $ctx.MissingDataSources | Should -Contain 'ArchiveSize'
            $ctx.MissingDataSourcesStr | Should -Be ($ctx.MissingDataSources -join '; ')
            @($ctx.MissingDataSourcesStr -split '; ') | Should -Contain 'ArchiveSize'
        }
    }

    Context 'Admin detection' {
        It 'Detects admin user with roles' {
            $entra = New-MockEntraData
            $entra.AdminRoles = @{ 'user@contoso.com' = @('Global Administrator') }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData $entra `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsAdmin | Should -BeTrue
            $ctx.IsLowPrivAdmin | Should -BeFalse
            $ctx.AdminPrivilegeLevel | Should -Be 'High'
        }

        It 'Detects low-privilege admin' {
            $entra = New-MockEntraData
            $entra.AdminRoles = @{ 'user@contoso.com' = @('Helpdesk Administrator') }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData $entra `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsAdmin | Should -BeTrue
            $ctx.IsLowPrivAdmin | Should -BeTrue
            $ctx.AdminPrivilegeLevel | Should -Be 'Low'
        }
    }

    Context 'Unlicensed user' {
        It 'Marks unlicensed user correctly' {
            $ski = New-MockSkuInventoryData
            $ski.UserLicenseMap['user@contoso.com'] = '[UNLICENSED]'
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsLicensed | Should -BeFalse
            $ctx.AnnualCost | Should -Be 0
        }
    }

    Context 'DaysSinceAccountCreated floor semantics (cubic P3 on 030''s 60-day grace gate, 2026-07-16)' {
        It 'Floors partial days instead of rounding (an account 59.7 days old must read 59, not 60)' {
            # PowerShell's [int] cast on a double ROUNDS (banker's rounding) -- an account
            # created 59.5-59.99 days ago read as 60 and left 030's <60 grace window up to
            # ~12 hours early. "N days old" must mean N FULL elapsed days.
            $now = [datetime]::new(2026, 7, 16, 12, 0, 0, [System.DateTimeKind]::Utc)
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true
                CreatedDateTime = $now.AddDays(-59.7).ToString('o')
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds) -Now $now
            $ctx.DaysSinceAccountCreated | Should -Be 59
        }
    }

    Context 'Activity day counts are full elapsed days (register item 28)' {
        # PowerShell's [int] on a fraction rounds, so 29.5 days read as 30 and crossed a 30-day threshold up to twelve hours early.
        It '<Elapsed> days since both sign-ins reads <Days> (dormant: <Dormant>)' -ForEach @(
            @{ Elapsed = -0.2; Days = 0; Dormant = $false }    # a timestamp slightly ahead of this PC's clock: never "-1 days ago"
            @{ Elapsed = 29.4; Days = 29; Dormant = $false }
            @{ Elapsed = 29.5; Days = 29; Dormant = $false }
            @{ Elapsed = 29.9; Days = 29; Dormant = $false }
            @{ Elapsed = 30.0; Days = 30; Dormant = $true }
        ) {
            $now = [datetime]::new(2026, 7, 16, 12, 0, 0, [System.DateTimeKind]::Utc)
            $ski = New-MockSkuInventoryData
            $ski.LkpSignIn['user@contoso.com'] = @{
                lastSignInDateTime               = $now.AddDays(-$Elapsed).ToString('o')
                lastNonInteractiveSignInDateTime = $now.AddDays(-$Elapsed).ToString('o')
            }
            $thresholds = New-MockThresholds
            $thresholds.InactiveSignInDays = 30
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds $thresholds -Now $now
            $ctx.DaysSinceSignIn | Should -Be $Days
            $ctx.DaysSinceSignIn | Should -BeOfType [int]
            $ctx.IsDormant | Should -Be $Dormant
            $ctx.DaysSinceNonInteractive | Should -Be $Days
            $ctx.DaysSinceNonInteractive | Should -BeOfType [int]
            $ctx.HasRecentNonInteractive | Should -Be (-not $Dormant)
        }

        It '<Elapsed> days since the last workload date reads <Days>' -ForEach @(
            @{ Elapsed = -0.2; Days = 0 }
            @{ Elapsed = 29.4; Days = 29 }
            @{ Elapsed = 29.5; Days = 29 }
            @{ Elapsed = 29.9; Days = 29 }
            @{ Elapsed = 30.0; Days = 30 }
        ) {
            # The usage report carries a bare date, so the fraction is the time of day of the run.
            $lookups = New-MockLookups
            $lookups.ActiveUser['user@contoso.com'] = [PSCustomObject]@{
                'User Principal Name' = 'user@contoso.com'; 'Is Deleted' = 'False'
                'Teams Last Activity Date' = '2026-06-01'
            }
            $now = [datetime]::new(2026, 6, 1, 0, 0, 0, [System.DateTimeKind]::Utc).AddDays($Elapsed)
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
                -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds) -Now $now
            $ctx.DaysSinceLastWorkloadActivity | Should -Be $Days
            $ctx.DaysSinceLastWorkloadActivity | Should -BeOfType [int]
        }
    }

    Context 'CreatedDateTime parse failure logging (Batch 3 fix)' {
        It 'Logs a WARN naming the UPN and the bad raw value, and still degrades gracefully' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true
                CreatedDateTime = 'not-a-date'
            }
            Mock Write-Log -ModuleName UserContext {}
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)

            # Graceful degradation unchanged
            $ctx.AccountCreatedDate | Should -Be ''
            $ctx.DaysSinceAccountCreated | Should -Be ''

            Should -Invoke Write-Log -ModuleName UserContext -Times 1 -Exactly -ParameterFilter {
                $Level -eq 'WARN' -and $Message -like '*user@contoso.com*' -and $Message -like '*not-a-date*'
            }
        }

        It 'Does NOT log a CreatedDateTime-parse WARN on the happy path (well-formed date)' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true
                CreatedDateTime = '2024-01-15T00:00:00Z'
            }
            Mock Write-Log -ModuleName UserContext {}
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)

            $ctx.AccountCreatedDate | Should -Be '2024-01-15'
            Should -Invoke Write-Log -ModuleName UserContext -Times 0 -Exactly -ParameterFilter {
                $Level -eq 'WARN' -and $Message -like '*Failed to parse CreatedDateTime*'
            }
        }
    }

    Context 'Guest user' {
        It 'Detects guest with license' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Guest User'; Department = ''; UserType = 'Guest'; AccountEnabled = $true
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsGuest | Should -BeTrue
            $ctx.IsGuestWithLicense | Should -BeTrue
        }
    }

    Context 'B2B-invited guest classification (2026-09-07, creationType / externalUserState)' {
        # The collector selects creationType and externalUserState (SkuInventory.psm1) and
        # threads them into LkpUserObj as CreationType / ExternalUserState. Only the literal
        # 'Invitation' makes the account a B2B-invited guest; every other reading -- $null
        # (members and internal guests), an ABSENT property (a LkpUserObj built before the
        # collector selected it), another value -- is the INTERNAL reading, because that is
        # the direction that keeps 125-GuestReview's replacement mailbox leg priced.
        It 'creationType = Invitation marks the guest as B2B-invited and keeps the raw external state' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Guest User'; Department = ''; UserType = 'Guest'; AccountEnabled = $true
                CreationType = 'Invitation'; ExternalUserState = 'Accepted'
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsGuest | Should -BeTrue
            $ctx.IsB2BInvitedGuest | Should -BeTrue
            $ctx.ExternalUserState | Should -BeExactly 'Accepted'
        }

        It 'a guest with a null creationType (an internal guest) reads as NOT invited, with an empty external state' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Guest User'; Department = ''; UserType = 'Guest'; AccountEnabled = $true
                CreationType = $null; ExternalUserState = $null
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsGuest | Should -BeTrue
            $ctx.IsB2BInvitedGuest | Should -BeFalse
            $ctx.ExternalUserState | Should -BeExactly ''
        }

        It 'an ABSENT property (a directory row read before the collector selected it) reads as NOT invited -- the conservative direction' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Guest User'; Department = ''; UserType = 'Guest'; AccountEnabled = $true
            }
            $ski.LkpUserObj['user@contoso.com'].PSObject.Properties['CreationType'] | Should -BeNullOrEmpty -Because 'non-vacuity: the property really is absent on this row'
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsB2BInvitedGuest | Should -BeFalse
            $ctx.ExternalUserState | Should -BeExactly ''
        }

        It 'a member is never B2B-invited, whatever the collector returned' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true
                CreationType = $null; ExternalUserState = $null
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsGuest | Should -BeFalse
            $ctx.IsB2BInvitedGuest | Should -BeFalse
        }

        It 'only the exact Invitation value counts (another creationType value is not an invitation)' {
            $ski = New-MockSkuInventoryData
            $ski.LkpUserObj['user@contoso.com'] = [PSCustomObject]@{
                DisplayName = 'Guest User'; Department = ''; UserType = 'Guest'; AccountEnabled = $true
                CreationType = 'LocalAccount'; ExternalUserState = $null
            }
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $ski -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.IsB2BInvitedGuest | Should -BeFalse
        }
    }
}

Describe 'Build-UserContext -- forwarding target external/internal classification' {
    It 'defaults ForwardingIsExternal true when there is no forward target' {
        $ski = New-MockSkuInventoryData
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $ski -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.ForwardingIsExternal | Should -BeTrue
    }

    It 'classifies an SMTP target that is not a known tenant mailbox as external' {
        $ski = New-MockSkuInventoryData
        $ski.LkpForwardingTarget = @{ 'user@contoso.com' = 'outside@othertenant.com' }
        $ski.LkpSmtpToUpn = @{ 'user@contoso.com' = 'user@contoso.com' }
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $ski -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.ForwardingIsExternal | Should -BeTrue
    }

    It 'classifies a target that resolves to a tenant mailbox (LkpSmtpToUpn hit) as internal' {
        $ski = New-MockSkuInventoryData
        $ski.LkpForwardingTarget = @{ 'user@contoso.com' = 'colleague@contoso.com' }
        $ski.LkpSmtpToUpn = @{ 'colleague@contoso.com' = 'colleague@contoso.com' }
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $ski -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.ForwardingIsExternal | Should -BeFalse
    }

    It 'matches the tenant-mailbox SMTP case-insensitively (LkpSmtpToUpn keys are lowercased)' {
        $ski = New-MockSkuInventoryData
        $ski.LkpForwardingTarget = @{ 'user@contoso.com' = 'Colleague@Contoso.com' }
        $ski.LkpSmtpToUpn = @{ 'colleague@contoso.com' = 'colleague@contoso.com' }
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $ski -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.ForwardingIsExternal | Should -BeFalse
    }

    It 'classifies an unresolved GUID target (internal directory recipient) as internal' {
        $ski = New-MockSkuInventoryData
        $ski.LkpForwardingTarget = @{ 'user@contoso.com' = '12345678-1234-1234-1234-1234567890ab' }
        $ski.LkpSmtpToUpn = @{}
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $ski -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.ForwardingIsExternal | Should -BeFalse
    }
}

Describe 'Build-UserContext stamps MailboxLocation (hybrid on-premises detection)' {
    <#
    Wires the Get-EXORecipient sweep through to the per-user context so scenarios can tell a
    genuinely-absent Exchange Online mailbox (on-premises, or none at all) from one the
    audit simply failed to look at. See Helpers.psm1 Get-LoaMailboxLocation for the
    Learn-verified detection rules and the deliberate OnPremises/None distinction.
    #>
    It 'Stamps Cloud for a user with a mailbox record' {
        $sku = New-MockSkuInventoryData
        $sku.LkpMailboxType = @{ 'user@contoso.com' = 'UserMailbox' }
        $sku.LkpRecipientType = @{ 'user@contoso.com' = 'UserMailbox' }
        $sku.RecipientSweepLoaded = $true
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.MailboxLocation | Should -Be 'Cloud'
    }
    It 'Stamps OnPremises for a mail-enabled user with no cloud mailbox' {
        $sku = New-MockSkuInventoryData
        $sku.LkpRecipientType = @{ 'user@contoso.com' = 'MailUser' }
        $sku.RecipientSweepLoaded = $true
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.MailboxLocation | Should -Be 'OnPremises'
    }
    It 'Stamps None for an account absent from a successful recipient sweep' {
        $sku = New-MockSkuInventoryData
        $sku.LkpRecipientType = @{}
        $sku.RecipientSweepLoaded = $true
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.MailboxLocation | Should -Be 'None'
    }
    It 'Stamps Unknown when the recipient sweep failed, so a failed sweep is never read as on-premises' {
        $sku = New-MockSkuInventoryData
        $sku.LkpRecipientType = @{}
        $sku.RecipientSweepLoaded = $false
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.MailboxLocation | Should -Be 'Unknown'
    }
    It 'Survives an Exchange Online cmdlet of the same shape being present in the session' {
        <#
        REGRESSION, live run 20260726_230414: the helper was originally named
        Get-MailboxLocation, which is ALSO a real Exchange Online cmdlet. The suite was green
        because Pester never connects to Exchange Online, but in production
        Connect-ExchangeOnline generates that cmdlet into the session, it won command
        resolution, and Build-UserContext died with "A parameter cannot be found that matches
        parameter name 'MailboxType'" -- for all 3,388 users, aborting the whole run.

        A manifest-based collision check would NOT have caught this: EXO's module manifest
        exports only 33 commands and Get-MailboxLocation is not among them -- it is
        REST-backed and materialises at connect time. So this test reproduces the actual
        failure mode instead: define a same-named global function with an incompatible
        signature, exactly as the real cmdlet would, and require Build-UserContext to be
        unaffected. Fails against the pre-rename code, passes against Get-LoaMailboxLocation.
        #>
        function global:Get-MailboxLocation { param([string]$Identity) throw 'EXO cmdlet shadowed the helper' }
        try {
            $sku = New-MockSkuInventoryData
            $sku.LkpRecipientType = @{ 'user@contoso.com' = 'MailUser' }
            $sku.RecipientSweepLoaded = $true
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $sku -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx | Should -Not -BeNullOrEmpty
            $ctx.MailboxLocation | Should -Be 'OnPremises'
        } finally {
            Remove-Item -Path 'function:global:Get-MailboxLocation' -ErrorAction SilentlyContinue
        }
    }

    It 'Stamps Unknown when the contract keys are absent entirely (back-compat for pre-sweep fixtures)' {
        # New-MockSkuInventoryData deliberately carries neither key -- every fixture that
        # predates the sweep must keep behaving exactly as it did, i.e. never suppress.
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.MailboxLocation | Should -Be 'Unknown'
    }
}

Describe 'HasCpcEnterprise detector (PR #135 final review M-1/M-2)' {
    # Behavioral leg of the four-site lockstep: Build-UserContext must classify via the
    # shared Test-CpcEnterpriseSku predicate, so the level-based CPC_LVL Enterprise
    # (Preview) spellings set the flag and the Business/Shared ladders never do.
    It 'Sets HasCpcEnterprise for CPC_E_ and CPC_LVL_ spellings, never for Business/Shared Cloud PCs' {
        foreach ($case in @(
            @{ Lic = 'SPE_E3; CPC_E_2C_8GB_128GB';           Expected = $true }
            @{ Lic = 'SPE_E3; CPC_LVL_2';                    Expected = $true }
            @{ Lic = 'SPE_E3; CPC_B_2C_4GB_64GB';            Expected = $false }
            @{ Lic = 'SPE_E3; Windows_365_S_2vCPU_4GB_64GB'; Expected = $false }
        )) {
            $inv = New-MockSkuInventoryData
            $inv.UserLicenseMap['user@contoso.com'] = $case.Lic
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $inv -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.HasCpcEnterprise | Should -Be $case.Expected -Because "'$($case.Lic)'"
        }
    }
}

Describe 'HasExchangeEntitlement honours ExchangeTier (BF-047a -- Microsoft 365 F1 is calendar-only)' {
    <#
    OWNER DECISION, 2026-08-17. M365 F1's bundle contains EXCHANGEDESKLESS for calendar and
    free/busy, not for a mailbox, so an F1-only account has no mailbox rights. The four-token
    read here answered "yes" off that token alone, and three scenarios believed it: 170
    warned about a mailbox quota, 210 booked money for an "over-licensed archive" on a
    mailbox that does not exist, and 280 observed low email volume for an account that cannot
    receive any.

    The flag is now the AND of the unchanged token read and "at least one HELD sku actually
    grants a mailbox" (Test-SkuGrantsMailbox). AND-shaped so it can only ever narrow: the
    disabled-service-plan filtering applied when suiteIncludes is expanded a few lines above
    stays exactly as authoritative as it was.
    #>
    It 'Every F1 spelling reads $false; the real Kiosk SKU and every ordinary suite still read $true' {
        foreach ($case in @(
            # The decision itself. All three spellings resolve to M365_F1's capability profile.
            @{ Lic = 'M365_F1';                          Expected = $false }
            @{ Lic = 'M365_F1_COMM';                     Expected = $false }
            @{ Lic = 'Microsoft_365_F1_EEA_(no_Teams)';  Expected = $false }
            # The discriminating twin: same EXCHANGEDESKLESS token, real mailbox behind it.
            @{ Lic = 'EXCHANGEDESKLESS';                 Expected = $true }
            # SPE_F1 IS Microsoft 365 F3 (the naming trap) and has a genuine 2 GB mailbox.
            @{ Lic = 'SPE_F1';                           Expected = $true }
            @{ Lic = 'DESKLESSPACK';                     Expected = $true }
            @{ Lic = 'STANDARDPACK';                     Expected = $true }
            @{ Lic = 'SPE_E3';                           Expected = $true }
            @{ Lic = 'O365_BUSINESS_ESSENTIALS';         Expected = $true }
            # An F1 holder who separately holds a real mailbox keeps the entitlement.
            @{ Lic = 'M365_F1; EXCHANGESTANDARD';        Expected = $true }
            # Identity-only stays false, as it always was.
            @{ Lic = 'AAD_PREMIUM';                      Expected = $false }
        )) {
            $inv = New-MockSkuInventoryData
            $inv.UserLicenseMap['user@contoso.com'] = $case.Lic
            $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $inv -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
            $ctx.HasExchangeEntitlement | Should -Be $case.Expected -Because "'$($case.Lic)'"
        }
    }

    It 'An M365_F1 holder gets NO Exchange token in EffectiveSkuSet at all, and the flag agrees' {
        # BF-047b (owner decision 2026-08-17). This test used to assert the OPPOSITE first
        # line -- that EffectiveSkuSet DID contain EXCHANGEDESKLESS -- as non-vacuity proving
        # HasExchangeEntitlement=$false was an override of a present token rather than the
        # trivial consequence of an absent one. That was true while M365_F1's suiteIncludes
        # contradicted its own CalendarOnly profile. The contradiction has now been removed at
        # source, so for this SKU the answer genuinely IS an absence, and asserting otherwise
        # would pin a state the catalogue no longer has.
        # The discrimination that non-vacuity existed to protect has NOT been dropped: the
        # table above covers SPE_F1 (Microsoft 365 F3), which still carries EXCHANGEDESKLESS
        # and still reads $true -- so "everything reads false" cannot pass silently.
        $inv = New-MockSkuInventoryData
        $inv.UserLicenseMap['user@contoso.com'] = 'M365_F1'
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $inv -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.EffectiveSkuSet.Contains('EXCHANGEDESKLESS') | Should -BeFalse
        $ctx.HasExchangeEntitlement | Should -BeFalse
    }
}

# ---------------------------------------------------------------------------------------------
# BF-060 -- DISCOVERY-TIME extraction of the platform columns the implementation ACTUALLY parses.
#
# Plain script code at file scope runs during Pester's Discovery phase, which is the only phase
# that can shape a -ForEach data set, so the file read has to happen here rather than in a
# BeforeAll/BeforeDiscovery. Discovery-time variables are NOT visible inside an It body in Pester
# 5.7.1 (verified: they read as empty), so the extracted set is threaded into the tests as
# -ForEach data instead of being referenced directly from the It.
#
# The block is located by CONTENT anchors, never line numbers: the '-- Teams device usage --'
# region comment that opens it through the '$ctx.TeamsPlatStr' assignment that closes it. The
# anchors are ASCII substrings of the real markers, so the region comment's box-drawing glyphs
# are irrelevant, and the block may grow freely between them. Every distinct single-quoted
# 'Used <name>' literal in that span is a parsed column (each parse line names its column twice
# -- once for the -in $tdProps existence test, once for the $td.'...' value read -- hence
# -Unique). A 'Used ...' literal appearing in a COMMENT inside the block would be picked up as a
# phantom column; that fails LOUDLY on the TeamsPlatStr non-vacuity assertion rather than
# silently, which is the correct direction for a guard.
# ---------------------------------------------------------------------------------------------
$script:tdSourcePath = Join-Path $PSScriptRoot '..\modules\UserContext.psm1'
$script:tdParseBlock = ''
if ((Get-Content -LiteralPath $script:tdSourcePath -Raw) -match '(?s)Teams device usage(.*?)\$ctx\.TeamsPlatStr') {
    $script:tdParseBlock = $Matches[1]
}
$script:tdPlatformColumns = @(
    [regex]::Matches($script:tdParseBlock, "'(Used [^']+)'") |
        ForEach-Object { $_.Groups[1].Value } |
        Select-Object -Unique
)

Describe 'Teams device platform parse (BF-060)' {
    <#
    The teamsDeviceUsage platform block (UserContext.psm1:250-280) had no test at all, and the
    gap hid a real defect: 'Used Chrome OS' appended "ChromeOS" to TeamsPlatStr while setting
    NO TeamsUses* boolean -- the only one of the seven columns that did. HasAnyActivity (:640)
    reads the BOOLEANS and never the string, so a Chromebook-only Teams user read as having no
    activity whatsoever and was exposed to 050-NoActivity's Tier-1 full-AnnualCost NO_ACTIVITY
    path and 040-Dormant's DORMANT / AUTOMATION_ACCOUNT paths.

    The fix sets Web and deliberately NOT Desktop: Microsoft ships no ChromeOS desktop Teams
    client, so Desktop would render false sentences in 040/145, invert the CSV's
    'Teams No Desktop' column against its own glossary, and move money through 190's E3->BP
    desktop-usage gate. The assertions below pin that CHOICE, not merely the presence of a flag.
    #>

    It 'ChromeOS-only: sets TeamsUsesWeb (not Desktop), keeps TeamsNoDesktop, and counts as activity' {
        $lookups = New-MockLookups
        $lookups.TeamsDevice['user@contoso.com'] = New-TeamsDeviceRow -OnColumn 'Used Chrome OS'
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
            -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)

        $ctx.TeamsPlatStr     | Should -Be 'ChromeOS'
        $ctx.TeamsUsesWeb     | Should -BeTrue
        # Desktop is the REJECTED option, not merely an untested one -- see the block note.
        $ctx.TeamsUsesDesktop | Should -BeFalse
        $ctx.TeamsUsesMobile  | Should -BeFalse
        # Web-only, so the glossary's "no Teams desktop client in use" still reads true.
        $ctx.TeamsNoDesktop   | Should -BeTrue
        # THE money pin. Every counter in this fixture is zero and the M365App report is
        # absent, so HasAnyActivity here is decided by the Teams booleans alone: before the
        # fix this was $false and the account was reachable by the Tier-1 removal scenarios.
        $ctx.HasAnyActivity   | Should -BeTrue
    }

    It 'Linux-only: sets TeamsUsesDesktop (a real Teams desktop client ships for Linux)' {
        $lookups = New-MockLookups
        $lookups.TeamsDevice['user@contoso.com'] = New-TeamsDeviceRow -OnColumn 'Used Linux'
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
            -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)

        $ctx.TeamsPlatStr     | Should -Be 'Linux'
        $ctx.TeamsUsesDesktop | Should -BeTrue
        $ctx.TeamsUsesWeb     | Should -BeFalse
        $ctx.TeamsUsesMobile  | Should -BeFalse
        $ctx.TeamsNoDesktop   | Should -BeFalse
        $ctx.HasAnyActivity   | Should -BeTrue
    }

    <#
    Guard ON THE GUARD, and it must come first. The invariant below is driven entirely by the
    discovery-time extraction; a -ForEach over an EMPTY array creates ZERO tests while Pester
    still reports "0 failed", so a stale anchor or a broken regex would retire the whole
    invariant in total silence. Asserting the extracted set still contains the seven columns
    known today makes that failure loud, and makes an extraction that shrank (rather than the
    implementation that grew) distinguishable from a genuine invariant violation.
    #>
    It 'Extraction non-vacuity: the parse block was found and still yields every known platform column' -ForEach @(
        @{ Cols = $script:tdPlatformColumns; SrcPath = $script:tdSourcePath; BlockLen = $script:tdParseBlock.Length }
    ) {
        $SrcPath  | Should -Exist
        $BlockLen | Should -BeGreaterThan 0 -Because 'the content anchors must still bracket the teamsDeviceUsage parse block in UserContext.psm1'
        foreach ($known in @('Used Windows','Used Mac','Used Web','Used iOS','Used Android Phone','Used Chrome OS','Used Linux')) {
            $Cols | Should -Contain $known -Because "the extraction must still see '$known' -- if it does not, the invariant below is running against a short list and is no longer covering the table"
        }
    }

    <#
    THE INVARIANT BF-060 VIOLATED, stated as a rule rather than as seven separate facts: a
    platform column that reaches TeamsPlatStr must also set at least one TeamsUses* boolean.
    The cases are NOT a hand-written list -- they are generated from the 'Used <name>' literals
    extracted out of UserContext.psm1's own parse block at discovery (see the block note above
    this Describe), and the fixture row is built from that same extracted set. So a future
    eighth column wired into the implementation without its boolean is exercised here the moment
    it is added, with no edit to this file: it produces its own case, reaches TeamsPlatStr, and
    fails the boolean assertion. That is the whole point -- the string term that 090/091/256
    keep as a structural guard is a mitigation for this class, not a substitute for closing it
    at the source. Deliberately does NOT assert WHICH boolean (that is per-column product fact,
    pinned for ChromeOS and Linux above); it asserts only that the column is not silently
    invisible.
    #>
    It 'Platform column "<Col>" sets at least one TeamsUses* boolean, and is never invisible to HasAnyActivity' -ForEach @(
        $script:tdPlatformColumns | ForEach-Object { @{ Col = $_; AllCols = $script:tdPlatformColumns } }
    ) {
        $lookups = New-MockLookups
        $lookups.TeamsDevice['user@contoso.com'] = New-TeamsDeviceRow -OnColumn $Col -AllColumns $AllCols
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups $lookups `
            -SkuInventoryData (New-MockSkuInventoryData) -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)

        # Non-vacuity: the column really was parsed. Without this a typo in the fixture's
        # column name would make the boolean check below fail for the right reason by accident
        # -- or, worse, a future rename would make every case pass while parsing nothing.
        $ctx.TeamsPlatStr | Should -Not -BeNullOrEmpty -Because "'$Col' must reach TeamsPlatStr"

        $anyFlag = ($ctx.TeamsUsesDesktop -or $ctx.TeamsUsesWeb -or $ctx.TeamsUsesMobile)
        $anyFlag | Should -BeTrue -Because "'$Col' reaches TeamsPlatStr but sets no TeamsUses* boolean -- HasAnyActivity (UserContext.psm1:644) reads the booleans, so this user would read as having zero activity and be exposed to the Tier-1 removal scenarios (BF-060)"
        $ctx.HasAnyActivity | Should -BeTrue -Because "'$Col' is the only activity signal in this fixture"
    }
}

# ---------------------------------------------------------------------------------------------
# BF-135 / BF-144 -- EffectiveSkuSet is built from the HELD spelling's own suiteIncludes row
# (UserContext.psm1:588-596), and only from it. Ten aliased spellings had no row of their
# own (an eleventh, the EEA no-Teams F1, carried a wrong two-token row), so their holders
# arrived at every scenario with an entitlement set of little more than
# {their partnumber}: 080's MDO netting never fired, 110-ComplianceGaps priced Conditional
# Access / MDO / PIM the suite already bundles, 150 read its Cloud PC prerequisites as missing,
# and 235-OneDriveKioskWaste was dead for the EEA no-Teams F1 spelling.
#
# The fix is CATALOGUE DATA, not a runtime hop to the canonical row -- these spellings are
# no-Teams and without-Audio-Conferencing editions, so a wholesale canonical expansion would
# hand them TEAMS1 and MCOMEETADV they do not include. That is why the NEGATIVE pins below
# (no TEAMS1, no MCOMEETADV, HasTeamsEntitlement stays $false) are as load-bearing as the
# positive ones: they are what distinguishes the shipped fix from the rejected one.
# ---------------------------------------------------------------------------------------------
Describe 'BF-135 / BF-144 -- aliased suite spellings expand into a real EffectiveSkuSet' {
    BeforeAll {
        function script:New-Bf135Ctx {
            param([string]$Sku)
            $inv = New-MockSkuInventoryData
            $inv.UserLicenseMap['user@contoso.com'] = $Sku
            return Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $inv -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        }
    }

    It 'A no-Teams-without-Audio-Conferencing E5 holder gets the real entitlement set, NOT just their own partnumber' {
        $sku = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
        $ctx = New-Bf135Ctx $sku
        # The defect shape, asserted directly: before BF-135 the set was exactly this one entry.
        $ctx.EffectiveSkuSet.Count | Should -BeGreaterThan 1 -Because 'an entitlement set of just the partnumber is the whole defect'
        $ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE') | Should -BeTrue -Because '080 nets MDO P1 off this token and 110 stops pricing an MDO the suite already bundles'
        $ctx.EffectiveSkuSet.Contains('AAD_PREMIUM')    | Should -BeTrue -Because "110's Conditional Access leg and 150's Entra prerequisite both read this"
        $ctx.EffectiveSkuSet.Contains('INTUNE_A')       | Should -BeTrue -Because "150's Intune prerequisite reads this"
    }

    It 'THE REJECTED ALTERNATIVE: the same holder gets NO Teams and NO Audio Conferencing entitlement' {
        # A runtime fallback to the canonical SPE_E5 row would have granted both. 090 gates on
        # HasTeamsEntitlement, so TEAMS1 here would silently suppress a real Teams-unbundling
        # finding for every holder of a no-Teams edition.
        $ctx = New-Bf135Ctx 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
        $ctx.EffectiveSkuSet.Contains('TEAMS1')     | Should -BeFalse -Because 'this edition does not include the Teams client'
        $ctx.EffectiveSkuSet.Contains('MCOMEETADV') | Should -BeFalse -Because 'this edition does not include Audio Conferencing'
        $ctx.HasTeamsEntitlement                    | Should -BeFalse -Because '090-TeamsUnbundling gates on exactly this flag'
    }

    It 'The plain without-Audio-Conferencing E5 is NOT a no-Teams edition -- it keeps Teams, drops only Audio Conferencing' {
        # The discriminating pair for the name-derived derivation: same family, one clause of
        # difference in the spelling, opposite answer on the Teams axis.
        $ctx = New-Bf135Ctx 'Microsoft_365_E5_without_Audio_Conferencing'
        $ctx.EffectiveSkuSet.Contains('TEAMS1')     | Should -BeTrue -Because 'nothing in this spelling says no Teams'
        $ctx.HasTeamsEntitlement                    | Should -BeTrue
        $ctx.EffectiveSkuSet.Contains('MCOMEETADV') | Should -BeFalse -Because 'and the part that IS in the spelling must still be honoured'
    }

    It 'A no-Teams E1 bundle expands to Exchange + SharePoint + Skype, and grants no Entra or Intune it never had' {
        # The negative control for the whole change: filling rows in must not manufacture
        # entitlements. STANDARDPACK carries neither AAD_PREMIUM nor INTUNE_A, so neither may
        # appear here -- 110 would stop reporting a genuine Conditional Access gap if it did.
        foreach ($sku in @('Office_365_E1_(no_Teams)', 'Office_365_w/o_Teams_Bundle_E1')) {
            $ctx = New-Bf135Ctx $sku
            $ctx.EffectiveSkuSet.Contains('EXCHANGESTANDARD')   | Should -BeTrue -Because $sku
            $ctx.EffectiveSkuSet.Contains('SHAREPOINTSTANDARD') | Should -BeTrue -Because $sku
            $ctx.EffectiveSkuSet.Contains('TEAMS1')             | Should -BeFalse -Because $sku
            $ctx.EffectiveSkuSet.Contains('AAD_PREMIUM')        | Should -BeFalse -Because "$sku -- STANDARDPACK bundles no Entra ID P1"
            $ctx.EffectiveSkuSet.Contains('INTUNE_A')           | Should -BeFalse -Because "$sku -- STANDARDPACK bundles no Intune"
        }
    }

    It 'BF-144: an EEA no-Teams F1 holder gets SHAREPOINTDESKLESS -- and still no mailbox' {
        # SHAREPOINTDESKLESS is the token 235-OneDriveKioskWaste gates on; the old two-token row
        # omitted it, so that scenario was structurally dead for this spelling even though its
        # own header comment claims every F1/F3 variant is covered.
        # HasExchangeEntitlement must NOT move: M365_F1 is calendar-only (PR #130), the row
        # carries no Exchange token, and Test-SkuGrantsMailbox answers through the capability
        # hop rather than the token layer.
        $ctx = New-Bf135Ctx 'Microsoft_365_F1_EEA_(no_Teams)'
        $ctx.EffectiveSkuSet.Contains('SHAREPOINTDESKLESS') | Should -BeTrue -Because "235's OneDrive Kiosk gate reads exactly this token"
        $ctx.EffectiveSkuSet.Contains('RIGHTSMANAGEMENT')   | Should -BeTrue -Because 'M365 F1 includes Information Protection (PR #130)'
        $ctx.EffectiveSkuSet.Contains('TEAMS1')             | Should -BeFalse -Because 'a no-Teams edition must not gain the Teams client'
        $ctx.HasTeamsEntitlement                            | Should -BeFalse
        $ctx.HasExchangeEntitlement                         | Should -BeFalse -Because 'F1 is calendar-only -- the row change must not manufacture a mailbox'
        @($ctx.EffectiveSkuSet | Where-Object { $_ -like 'EXCHANGE*' }).Count | Should -Be 0
    }

    It 'A disabled service plan still wins over the catalogue row (the held-row read is not bypassed)' {
        # The rows are expanded through the SAME UserDisabledPlansMap subtraction every other
        # spelling goes through, so an admin who switched a plan off is still respected. This is
        # the property the rejected runtime-canonical fallback would have been indifferent to.
        $inv = New-MockSkuInventoryData
        $inv.UserLicenseMap['user@contoso.com'] = 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
        $inv.UserDisabledPlansMap['user@contoso.com'] = @('ATP_ENTERPRISE')
        $ctx = Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
            -SkuInventoryData $inv -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $ctx.EffectiveSkuSet.Contains('ATP_ENTERPRISE') | Should -BeFalse -Because 'the admin disabled it'
        $ctx.EffectiveSkuSet.Contains('AAD_PREMIUM')    | Should -BeTrue -Because 'non-vacuity: the rest of the row still expanded'
    }
}

# ---------------------------------------------------------------------------------------------
# FU-06 -- the CONSUMER side of the catalogue rows PR C completed.
#
# The drift-guard Describe in Helpers.Tests.ps1 asserts what the JSON says; this one asserts
# that a real holder's EffectiveSkuSet actually changes, because that expansion
# (UserContext.psm1:588-596) is the single mechanism every token consumer reads through. A
# catalogue edit that no context read would be a no-op dressed as a fix.
# (SPE_E3_RPA1's row stays absent PERMANENTLY -- FU-24 settled 2026-08-29, EX-09; see the
# FU-06 Describe in Helpers.Tests.ps1.)
# ---------------------------------------------------------------------------------------------
Describe 'FU-06 -- the completed rows reach a real EffectiveSkuSet' {
    BeforeAll {
        # LOCAL helper by design: a function parked in another Describe's BeforeAll is invisible
        # under -FullNameFilter (this repo's documented Pester trap).
        function script:New-FuCtx {
            param([string]$Sku, [string[]]$Disabled = @())
            $inv = New-MockSkuInventoryData
            $inv.UserLicenseMap['user@contoso.com'] = $Sku
            if ($Disabled.Count -gt 0) { $inv.UserDisabledPlansMap['user@contoso.com'] = $Disabled }
            return Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $inv -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        }
        $script:fuE5NoTeams = @(
            'Microsoft_365_E5_(no_Teams)'
            'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes'
            'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing'
            'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing_(500_seats_min)_HUB'
            'O365_w/o_Teams_Bundle_M5'
            'O365_w/o_Teams_Bundle_M5_(500_seats_min)_HUB'
        )
    }

    It 'FU-06: every no-Teams E5 holder now carries the four family tokens their edition never dropped' {
        # RIGHTSMANAGEMENT is the one that moves money: it is the token 070-DuplicateDetection
        # needs before it can see a co-held standalone Azure Information Protection P1 (a
        # priced row) as covered by the suite. The other three are free SKUs, so they change
        # coverage wording and 225's independent-provider disclosure, never a figure.
        foreach ($sku in $script:fuE5NoTeams) {
            $ctx = New-FuCtx $sku
            foreach ($t in @('RIGHTSMANAGEMENT', 'STREAM', 'FLOW_FREE', 'POWERAPPS_VIRAL')) {
                $ctx.EffectiveSkuSet.Contains($t) | Should -BeTrue -Because "$sku is Microsoft 365 E5 minus Teams -- it does not drop $t"
            }
        }
    }

    It 'FU-06 CONTROL: the four tokens arrived without a Teams client or Audio Conferencing entitlement' {
        # The whole reason BF-135 chose catalogue data over a runtime canonical hop. Adding
        # four tokens must not have quietly re-granted the two the editions exist to drop --
        # 090-TeamsUnbundling gates on HasTeamsEntitlement and would go silent for every one
        # of these holders.
        foreach ($sku in $script:fuE5NoTeams) {
            $ctx = New-FuCtx $sku
            $ctx.EffectiveSkuSet.Contains('TEAMS1') | Should -BeFalse -Because "$sku is a no-Teams edition"
            $ctx.HasTeamsEntitlement                | Should -BeFalse -Because "$sku -- 090 gates on exactly this flag"
        }
        # And the without-Audio-Conferencing members still have no MCOMEETADV, while the
        # with-Calling-Minutes member keeps it. Same-family pair, opposite answers.
        (New-FuCtx 'Microsoft_365_E5_EEA_(no_Teams)_without_Audio_Conferencing').EffectiveSkuSet.Contains('MCOMEETADV') | Should -BeFalse
        (New-FuCtx 'Microsoft_365_E5_EEA_(no_Teams)_with_Calling_Minutes').EffectiveSkuSet.Contains('MCOMEETADV')       | Should -BeTrue -Because 'non-vacuity: the negative above is a real distinction, not a blanket absence'
    }

    It 'FU-06 CONTROL: an Office 365 E5 no-Teams holder gains no Azure Rights Management' {
        # Office 365 E5 (ENTERPRISEPREMIUM) bundles none, so its no-Teams spellings must not
        # either -- otherwise 070 books a standalone AIP P1 as redundant against a suite that
        # does not cover it. The three free tokens ARE on that family and stay.
        foreach ($sku in @('Office_365_E5_EEA_(no_Teams)_without_Audio_Conferencing', 'Office_365_w/o_Teams_Bundle_E5')) {
            $ctx = New-FuCtx $sku
            $ctx.EffectiveSkuSet.Contains('RIGHTSMANAGEMENT') | Should -BeFalse -Because "$sku is on the Office 365 ladder"
            $ctx.EffectiveSkuSet.Contains('STREAM')           | Should -BeTrue -Because "non-vacuity: $sku did expand"
        }
    }

    It 'FU-24 PARKED: an SPE_E3_RPA1 holder still carries only the bare partnumber' {
        # The verifier pulled the built row from this PR: it makes the unattended RPA
        # licence a co-held SURVIVOR that releases other seats' compliance nettings
        # (Test-ComplianceTokenSurvives / Get-CpcPrereqSurvivors / Test-SkuGrantsMailbox
        # all read suiteIncludes generically). FU-24 CLOSED -- contractually settled
        # 2026-08-29 (expert ruling F7/A4, EX-09): unattended plans can never license a
        # human's sign-in, so the row and alias stay absent PERMANENTLY and must never
        # become survivor/netting credits. This pin makes the settled state deliberate
        # at the CONSUMER level too.
        $ctx = New-FuCtx 'SPE_E3_RPA1'
        # cubic PR #192 P3: the bare-partnumber COUNT is the pin -- ANY row, whatever
        # tokens it carries, expands the set past 1 and fails here (the AAD_PREMIUM line
        # below names the token the real FU-24 candidate row would carry, but the count is
        # what makes "adding a row without revisiting FU-24 fails here" true for every
        # possible row, matching the Helpers-level ContainsKey pin).
        $ctx.EffectiveSkuSet.Count | Should -Be 1 -Because 'a rowless holder carries exactly the bare partnumber -- any expansion means a row came back without revisiting FU-24'
        $ctx.EffectiveSkuSet.Contains('AAD_PREMIUM') | Should -BeFalse -Because 'the parked Learn-verified row (SPE_E3 minus ATP_ENTERPRISE) would carry this token'
    }
}

Describe 'Issue 277 UserContext-built archive absence matrix' {
    BeforeAll {
        Import-Module "$PSScriptRoot\..\modules\ScenarioEngine.psm1" -Force
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
        $script:ucaInventoryModule = Import-Module "$PSScriptRoot\..\modules\SkuInventory.psm1" -Force -PassThru
        $script:uca210 = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object { $_.Tag -eq 'ARCHIVE_WASTE' })[0]
        $script:ucaClaimScenarios = @(Import-Scenarios -Path "$PSScriptRoot\..\scenarios" | Where-Object { $_.Tag -in @('DUPLICATE','EXO_KIOSK','ARCHIVE_WASTE') })
    }

    function script:Invoke-UcaArchiveProviderClaimRun {
        param([switch]$MeasuredZero, [switch]$PartialExo, [switch]$LitigationHold, [switch]$CompletionOutputFailure)

        $evidence = New-ProvenArchiveAbsenceEvidence
        $evidence.Sku.UserLicenseMap['user@contoso.com'] = 'EXCHANGESTANDARD; EXCHANGEARCHIVE_ADDON'
        $evidence.Sku.UserDisabledPlansMap['user@contoso.com'] = @()
        $evidence.Sku.LkpMailboxType['user@contoso.com'] = if ($PartialExo) { '' } else { 'UserMailbox' }
        $evidence.Sku.LkpAutoExpandingArchive['user@contoso.com'] = $false
        if ($LitigationHold) { $evidence.Sku.LkpLitigationHold['user@contoso.com'] = $true }
        $evidence.Sku.LkpSignIn['user@contoso.com'] = [datetime]::UtcNow.AddDays(-1)
        $evidence.Lookups.Mailbox['user@contoso.com'].'Storage Used (Byte)' = 104857600
        $evidence.Lookups.Email['user@contoso.com'] = [pscustomobject]@{
            'User Principal Name' = 'user@contoso.com'; 'Send Count' = 5; 'Receive Count' = 5; 'Read Count' = 5
        }
        $evidence.Lookups.EmailApp['user@contoso.com'] = [pscustomobject]@{
            'User Principal Name' = 'user@contoso.com'; 'Outlook For Web' = 'True'
        }

        if ($MeasuredZero) {
            # This is the production collector selection path: recipient Active selects a
            # cloud archive statistics read even while historical Graph/EXO states say none.
            $evidence.Sku.LkpRecipientArchiveStatus['user@contoso.com'] = 'Active'
            $collected = & $script:ucaInventoryModule {
                param($Lookups, $MailboxState, $RecipientState, $CompletionOutputFailure)
                function Get-EXOMailboxStatistics {
                    [Diagnostics.CodeAnalysis.SuppressMessageAttribute(
                        'PSUseSingularNouns',
                        '',
                        Justification = 'Pester fixture must stub the exact Exchange Online cmdlet name called by the private collector.')]
                    [CmdletBinding()]
                    param([string]$Identity, [switch]$Archive)
                    if (-not $Archive.IsPresent -or $Identity -ne 'user@contoso.com') { throw 'The collector must request this user''s archive statistics.' }
                    $script:ucaStatisticsCalls++
                    [pscustomobject]@{ TotalItemSize = '0 B (0 bytes)' }
                }

                $script:ucaStatisticsCalls = 0
                function Get-OrganizationConfig { [CmdletBinding()] param(); [pscustomobject]@{ AutoExpandingArchiveEnabled = $false } }
                if ($CompletionOutputFailure) {
                    function Write-Progress { param([switch]$Completed); if ($Completed) { throw 'progress completion unavailable' } }
                }
                $reading = Invoke-LoaArchiveSizeCollection -Lookups $Lookups -LkpArchiveStatus $MailboxState `
                    -LkpRecipientArchiveStatus $RecipientState -LkpAutoExpandingArchiveKnown @{'user@contoso.com' = $false} -ExoConnected $true
                $reading['StatisticsCalls'] = $script:ucaStatisticsCalls
                $reading
            } $evidence.Lookups $evidence.Sku.LkpArchiveStatus $evidence.Sku.LkpRecipientArchiveStatus $CompletionOutputFailure
            $collected.StatisticsCalls | Should -Be 1
            $collected.LkpArchiveSizeMB.ContainsKey('user@contoso.com') | Should -BeTrue
            $evidence.Sku.LkpArchiveSizeMB = $collected.LkpArchiveSizeMB
            $evidence.Sku.ArchiveSizeLoaded = $collected.ArchiveSizeLoaded
        }

        $ctx = Invoke-ArchiveEvidenceContext $evidence
        $tenant = @{ SkuData = $script:minimalSkuData; AvailableData = @('ActivityData', 'EmailAppUsageData'); UserDisabledPlansMap = $evidence.Sku.UserDisabledPlansMap; ExoConnected = $true; ExoDataPopulated = $true }
        $results = @(Invoke-Scenarios -Scenarios $script:ucaClaimScenarios -Context $ctx -TenantContext $tenant)
        [pscustomobject]@{
            Context = $ctx
            Results = $results
            Row = Build-UserRow -Context $ctx -Recommendations $results -PrimaryCategory (Get-PrimaryCategory -Results $results)
        }
    }

    It 'allows only completed, explicit negative archive evidence to reach the existing absence route' {
        $evidence = New-ProvenArchiveAbsenceEvidence
        $evidence.Sku.UserLicenseMap['user@contoso.com'] = 'EXCHANGESTANDARD; EXCHANGEARCHIVE_ADDON'
        $evidence.Sku.UserDisabledPlansMap['user@contoso.com'] = @()
        $evidence.Sku.LkpMailboxType['user@contoso.com'] = 'UserMailbox'
        $evidence.Lookups.Mailbox['user@contoso.com'].'Storage Used (Byte)' = 1048576
        $ctx = Invoke-ArchiveEvidenceContext $evidence
        $tenant = @{ SkuData = $script:minimalSkuData; UserDisabledPlansMap = $evidence.Sku.UserDisabledPlansMap; ExoConnected = $true; ExoDataPopulated = $true }
        $rec = @(& $script:uca210.Evaluate $ctx @{} $tenant | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' })[0]

        $ctx.ArchiveSizeMB | Should -BeNullOrEmpty
        $ctx.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        $rec.Savings | Should -Be (31.2d)

        $unmeasured = New-ProvenArchiveAbsenceEvidence
        $unmeasured.Sku.UserLicenseMap['user@contoso.com'] = 'EXCHANGESTANDARD; EXCHANGEARCHIVE_ADDON'
        $unmeasured.Sku.UserDisabledPlansMap['user@contoso.com'] = @()
        $unmeasured.Sku.LkpMailboxType['user@contoso.com'] = 'UserMailbox'
        $unmeasured.Lookups.Mailbox['user@contoso.com'].'Storage Used (Byte)' = 1048576
        $unmeasured.Sku.RecipientSweepLoaded = $false
        $unmeasuredCtx = Invoke-ArchiveEvidenceContext $unmeasured
        $unmeasuredTenant = @{ SkuData = $script:minimalSkuData; UserDisabledPlansMap = $unmeasured.Sku.UserDisabledPlansMap; ExoConnected = $true; ExoDataPopulated = $true }
        @(& $script:uca210.Evaluate $unmeasuredCtx @{} $unmeasuredTenant | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }) | Should -BeNullOrEmpty
        $unmeasuredCtx.MissingDataSources | Should -Contain 'ArchiveSize'
    }

    It 'does not reclaim a measured-empty archive from the provider already claimed by Kiosk' {
        $run = Invoke-UcaArchiveProviderClaimRun -MeasuredZero
        $kiosk = @($run.Results | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0]

        $run.Context.ArchiveSizeMB | Should -BeOfType ([decimal])
        $run.Context.ArchiveSizeMB | Should -Be ([decimal]0)
        $run.Context.MailboxHasArchive | Should -BeExactly 'No'
        $run.Context.ArchiveStatus | Should -BeExactly 'None'
        $run.Context.HasCrossPremisesArchive | Should -BeFalse
        $kiosk.Savings | Should -Be (21.24d)
        $kiosk.Metadata.FlaggedSkus | Should -Contain 'EXCHANGESTANDARD'
        @($run.Results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' }) | Should -BeNullOrEmpty
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be (21.24d)
    }

    It 'carries measured archive evidence through UserContext and the output row when completion output fails' {
        $run = Invoke-UcaArchiveProviderClaimRun -MeasuredZero -CompletionOutputFailure

        $run.Context.ArchiveSizeMB | Should -BeOfType ([decimal])
        $run.Context.ArchiveSizeMB | Should -Be ([decimal]0)
        $run.Context.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        $run.Row.'Archive Size (MB)' | Should -Be ([decimal]0)
        @($run.Results | Where-Object { $_.Tag -eq 'EXO_KIOSK' }) | Should -HaveCount 1
    }

    It 'keeps measured and independently absent users distinct through collection, context, and rows after progress output fails' {
        $evidence = New-ProvenArchiveAbsenceEvidence
        $evidence.Lookups.ActiveUser['absent@contoso.com'] = [pscustomobject]@{
            'User Principal Name' = 'absent@contoso.com'; 'Is Deleted' = 'False'
        }
        $evidence.Lookups.Mailbox['user@contoso.com'].'Has Archive' = 'Yes'
        $evidence.Lookups.Mailbox['absent@contoso.com'] = [pscustomobject]@{
            'User Principal Name' = 'absent@contoso.com'; 'Has Archive' = 'No';
            'Storage Used (Byte)' = 0; 'Item Count' = 0
        }
        $evidence.Sku.LkpUserObj['absent@contoso.com'] = [pscustomobject]@{
            DisplayName = 'Absent Archive'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true
        }
        $evidence.Sku.UserLicenseMap['absent@contoso.com'] = 'SPE_E3'
        $evidence.Sku.LkpArchiveStatus = @{ 'user@contoso.com' = 'Active'; 'absent@contoso.com' = 'None' }
        $evidence.Sku.LkpRecipientArchiveStatus = @{ 'user@contoso.com' = 'Active'; 'absent@contoso.com' = 'None' }

        $collected = & $script:ucaInventoryModule {
            param($Lookups, $MailboxState, $RecipientState)
            function Get-OrganizationConfig { [CmdletBinding()] param(); [pscustomobject]@{ AutoExpandingArchiveEnabled = $false } }
            function Get-EXOMailboxStatistics {
                [Diagnostics.CodeAnalysis.SuppressMessageAttribute('PSUseSingularNouns', '', Justification = 'Offline fixture stubs the exact Exchange Online cmdlet.')]
                [CmdletBinding()]
                param([string]$Identity, [switch]$Archive)
                if ($Identity -ne 'user@contoso.com' -or -not $Archive) { throw 'Unexpected statistics request.' }
                [pscustomobject]@{ TotalItemSize = '1.25 MB' }
            }
            function Write-Progress { throw 'progress output unavailable' }
            Invoke-LoaArchiveSizeCollection -Lookups $Lookups -LkpArchiveStatus $MailboxState `
                -LkpRecipientArchiveStatus $RecipientState `
                -LkpAutoExpandingArchiveKnown @{ 'user@contoso.com' = $false } -ExoConnected $true
        } $evidence.Lookups $evidence.Sku.LkpArchiveStatus $evidence.Sku.LkpRecipientArchiveStatus
        $evidence.Sku.LkpArchiveSizeMB = $collected.LkpArchiveSizeMB
        $evidence.Sku.ArchiveSizeLoaded = $collected.ArchiveSizeLoaded

        $measured = Build-UserContext -UPN 'user@contoso.com' -Lookups $evidence.Lookups `
            -SkuInventoryData $evidence.Sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $absent = Build-UserContext -UPN 'absent@contoso.com' -Lookups $evidence.Lookups `
            -SkuInventoryData $evidence.Sku -EntraData (New-MockEntraData) `
            -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        $measuredRow = Build-UserRow -Context $measured -Recommendations @() -PrimaryCategory ''
        $absentRow = Build-UserRow -Context $absent -Recommendations @() -PrimaryCategory ''

        $collected.ArchiveSizeLoaded | Should -BeTrue
        $measured.ArchiveSizeMB | Should -Be ([decimal]1.25)
        $measured.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        $measuredRow.'Archive Size (MB)' | Should -Be ([decimal]1.25)
        $absent.ArchiveSizeMB | Should -BeNullOrEmpty
        $absent.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        $absentRow.'Archive Size (MB)' | Should -BeNullOrEmpty
    }

    It 'retains partial EXO archive observations for both hold inputs and Kiosk review without a hold' {
        foreach ($case in @(
            @{ LitigationHold = $false; HoldState = 'negative hold input' }
            @{ LitigationHold = $true; HoldState = 'positive hold input' }
        )) {
            $run = Invoke-UcaArchiveProviderClaimRun -MeasuredZero -PartialExo -LitigationHold:$case.LitigationHold
            $kiosk = @($run.Results | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0]
            $archive = @($run.Results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' })[0]

            $run.Context.MailboxType | Should -BeExactly '' -Because $case.HoldState
            $run.Context.IsLitigationHold | Should -Be ([bool]$case.LitigationHold) -Because $case.HoldState
            $run.Context.ArchiveSizeMB | Should -Be ([decimal]0) -Because $case.HoldState
            if ($case.LitigationHold) {
                $kiosk | Should -BeNullOrEmpty -Because 'a known hold prevents the Kiosk downgrade'
            } else {
                $kiosk.Savings | Should -Be 0 -Because $case.HoldState
                $kiosk.Confidence | Should -BeExactly 'Review' -Because $case.HoldState
            }
            $archive.Savings | Should -Be 0 -Because $case.HoldState
            $archive.Confidence | Should -BeExactly 'Review' -Because $case.HoldState
            $archive.Tier | Should -Be 2 -Because $case.HoldState
            $archive.Text | Should -Match 'hold status could not be verified' -Because $case.HoldState
            $archive.Text | Should -Match 'Confirm hold status before treating this as reclaimable' -Because $case.HoldState
            $archive.Text | Should -Not -Match 'CAUTION' -Because $case.HoldState
            # 210 prints the figure with the invariant culture ('N2').
            $archive.Text | Should -Match ([regex]::Escape("$([char]0x20AC)$((31.2d).ToString('N2', [cultureinfo]::InvariantCulture))/yr")) -Because $case.HoldState
            $archive.Metadata.Count | Should -Be 0 -Because $case.HoldState
            $run.Row.'Estimated Annual Savings (EUR)' | Should -Be 0 -Because $case.HoldState
        }
    }

    It 'keeps the independent confirmed-absence reclaim after the Kiosk downgrade' {
        $run = Invoke-UcaArchiveProviderClaimRun
        $kiosk = @($run.Results | Where-Object { $_.Tag -eq 'EXO_KIOSK' })[0]
        $archive = @($run.Results | Where-Object { $_.Tag -eq 'OVER_LICENSED_ARCHIVE' })[0]

        $run.Context.ArchiveSizeMB | Should -BeNullOrEmpty
        $run.Context.MissingDataSources | Should -Not -Contain 'ArchiveSize'
        $kiosk.Savings | Should -Be (21.24d)
        $archive.Savings | Should -Be (31.2d)
        $run.Row.'Estimated Annual Savings (EUR)' | Should -Be (52.44d)
    }
}

# ============================================================
# Tenant spend (owner decision 2026-10-12). A user's AnnualCost / MonthlyCost are the ASSESSABLE cost: a tenant-level part number
# (a tenant cost, never a per-user one) and a Dynamics 365 app licence (real spend the audit cannot assess -- it collects no Dynamics
# usage, so a whole-account card that rests on Microsoft 365 activity alone must not book it) stay out of them. The Dynamics price
# goes to UnassessedAnnualCost / UnassessedSkus instead; every other price is summed as before.
# ============================================================
Describe 'Build-UserContext -- AnnualCost is the assessable cost; the Dynamics 365 app licences are counted aside (2026-10-12)' {
    BeforeAll {
        function script:Get-CostCtx {
            param([string]$Licenses, [object[]]$SubscribedSkus = $null)
            $sku = New-MockSkuInventoryData
            $sku.UserLicenseMap = @{ 'user@contoso.com' = $Licenses }
            if ($null -ne $SubscribedSkus) { $sku.SubscribedSkus = $SubscribedSkus }
            Build-UserContext -UPN 'user@contoso.com' -Lookups (New-MockLookups) `
                -SkuInventoryData $sku -EntraData (New-MockEntraData) `
                -ExoData (New-MockExoData) -SkuData $script:minimalSkuData -Thresholds (New-MockThresholds)
        }
        function script:New-CostSub {
            param([string]$Part, [string]$AppliesTo)
            [PSCustomObject]@{ SkuPartNumber = $Part; AppliesTo = $AppliesTo; ConsumedUnits = 0; CapabilityStatus = 'Enabled'
                PrepaidUnits = [PSCustomObject]@{ Enabled = 1; Warning = 0; Suspended = 0 } }
        }
    }

    It 'a Dynamics 365 app licence and a tenant-level part number stay out of AnnualCost and MonthlyCost; the Dynamics prices go to UnassessedAnnualCost, in held order' {
        $priceList = $script:minimalSkuData.MonthlyPrices
        (ConvertTo-StableDecimal $priceList['DYN365_ENTERPRISE_SALES']) | Should -Be 91.00 -Because 'non-vacuity: the licences are priced'
        (ConvertTo-StableDecimal $priceList['DYN365_BUSCENTRAL_TEAM_MEMBER']) | Should -Be 6.90d
        (ConvertTo-StableDecimal $priceList['SHAREPOINTSTORAGE']) | Should -Be 0.18d
        (ConvertTo-StableDecimal $priceList['DYN365_CUSTOMER_INSIGHTS_BASE']) | Should -Be 1473.00
        $ctx = Get-CostCtx -Licenses 'SPE_E3; DYN365_ENTERPRISE_SALES; SHAREPOINTSTORAGE; DYN365_BUSCENTRAL_TEAM_MEMBER; DYN365_CUSTOMER_INSIGHTS_BASE'
        $ctx.AnnualCost | Should -Be 476.04d -Because 'Microsoft 365 E3 only: 39.67 x 12'
        $ctx.MonthlyCost | Should -Be 39.67d
        $ctx.UnassessedAnnualCost | Should -Be 1174.8d -Because '(91.00 + 6.90) x 12'
        @($ctx.UnassessedSkus) | Should -Be @('DYN365_ENTERPRISE_SALES', 'DYN365_BUSCENTRAL_TEAM_MEMBER')
        $ctx.SkuList.Count | Should -Be 5 -Because 'the SkuList still names every held part number: only the cost is split'
    }

    It 'CONTROL: an ordinary priced add-on is summed into AnnualCost exactly as before, and a seat with no Dynamics licence has no unassessed cost' {
        $ctx = Get-CostCtx -Licenses 'SPE_E3; POWER_BI_PRO'
        $ctx.AnnualCost | Should -Be 621.24d -Because '(39.67 + 12.10) x 12'
        $ctx.MonthlyCost | Should -Be 51.77d
        $ctx.UnassessedAnnualCost | Should -Be 0
        @($ctx.UnassessedSkus).Count | Should -Be 0
    }

    It 'a Dynamics-only seat has no assessable cost at all and carries the whole price as unassessed' {
        $ctx = Get-CostCtx -Licenses 'DYN365_BUSCENTRAL_ESSENTIAL'
        $ctx.AnnualCost | Should -Be 0
        $ctx.MonthlyCost | Should -Be 0
        $ctx.UnassessedAnnualCost | Should -Be 831.60d -Because '69.30 x 12'
        @($ctx.UnassessedSkus) | Should -Be @('DYN365_BUSCENTRAL_ESSENTIAL')
        $ctx.IsLicensed | Should -BeTrue
    }

    It 'an UNPRICED Dynamics app licence is listed as unassessed and adds nothing to either figure' {
        $ctx = Get-CostCtx -Licenses 'SPE_E3; DYN365_BUSCENTRAL_PREMIUM'
        $ctx.AnnualCost | Should -Be 476.04d
        $ctx.UnassessedAnnualCost | Should -Be 0
        @($ctx.UnassessedSkus) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM') -Because 'it is a Dynamics app licence the audit does not assess, priced or not'
    }

    It 'the inventory''s subscription list makes a part number the catalogue does not name tenant-level when Graph says Company; the same part number applied to users stays in the cost' {
        $unlisted = 'ZZ_UNLISTED_CAPACITY'
        $script:minimalSkuData.TenantLevelSkus.Contains($unlisted) | Should -BeFalse -Because 'non-vacuity: the catalogue list does not name it'
        InModuleScope Helpers { $script:SkuData.MonthlyPrices['ZZ_UNLISTED_CAPACITY'] = [decimal]5.00 }
        try {
            $company = Get-CostCtx -Licenses 'SPE_E3; ZZ_UNLISTED_CAPACITY' -SubscribedSkus @((New-CostSub 'ZZ_UNLISTED_CAPACITY' 'Company'), (New-CostSub 'SPE_E3' 'User'))
            $company.AnnualCost | Should -Be 476.04d -Because 'a subscription the tenant owns as a whole is a tenant cost'
            $company.UnassessedAnnualCost | Should -Be 0
            # CONTROLS: applied to users, and no subscription list at all (every fixture and every older caller).
            $user = Get-CostCtx -Licenses 'SPE_E3; ZZ_UNLISTED_CAPACITY' -SubscribedSkus @((New-CostSub 'ZZ_UNLISTED_CAPACITY' 'User'))
            $user.AnnualCost | Should -Be 536.04d -Because '(39.67 + 5.00) x 12: a per-user licence is summed'
            $none = Get-CostCtx -Licenses 'SPE_E3; ZZ_UNLISTED_CAPACITY'
            $none.AnnualCost | Should -Be 536.04d -Because 'without a subscription list only the catalogue list decides'
        } finally {
            InModuleScope Helpers { [void]$script:SkuData.MonthlyPrices.Remove('ZZ_UNLISTED_CAPACITY') }
        }
    }

    It 'a Dynamics subscription the tenant owns as a whole (Company) is not an app licence either: it is in neither figure' {
        $ctx = Get-CostCtx -Licenses 'SPE_E3; CRMSTORAGE' -SubscribedSkus @((New-CostSub 'CRMSTORAGE' 'Company'))
        $ctx.UnassessedAnnualCost | Should -Be 0
        @($ctx.UnassessedSkus).Count | Should -Be 0
        # CONTROL: the same part number applied to users is a Dynamics app licence (unpriced here, so listed and adding nothing).
        $user = Get-CostCtx -Licenses 'SPE_E3; CRMSTORAGE' -SubscribedSkus @((New-CostSub 'CRMSTORAGE' 'User'))
        @($user.UnassessedSkus) | Should -Be @('CRMSTORAGE')
    }

    It 'UnknownSkus changes by consequence only: a PRICED Dynamics licence is understood and no longer unknown; an unpriced one still is' {
        $priced = Get-CostCtx -Licenses 'SPE_E3; DYN365_BUSCENTRAL_TEAM_MEMBER'
        @($priced.UnknownSkus).Count | Should -Be 0 -Because 'the catalogue holds a price for it now'
        $priced.HasUnknownSku | Should -BeFalse
        $unpriced = Get-CostCtx -Licenses 'SPE_E3; DYN365_BUSCENTRAL_PREMIUM'
        @($unpriced.UnknownSkus) | Should -Be @('DYN365_BUSCENTRAL_PREMIUM')
        $unpriced.HasUnknownSku | Should -BeTrue
        # CONTROL: a priced licence that is not a Dynamics app was never unknown, and a licence the catalogue does not list at all still is.
        (Get-CostCtx -Licenses 'SPE_E3; POWER_BI_PRO').HasUnknownSku | Should -BeFalse
        (Get-CostCtx -Licenses 'SPE_E3; ZZ_NOT_IN_THE_CATALOGUE_AT_ALL').HasUnknownSku | Should -BeTrue
    }

    It 'the cost split reaches the CSV row: Annual License Cost is the assessable figure and Unassessed Licence Cost (EUR) carries the Dynamics price' {
        Import-Module "$PSScriptRoot\..\modules\OutputWriter.psm1" -Force
        $ctx = Get-CostCtx -Licenses 'SPE_E3; DYN365_ENTERPRISE_SALES'
        $row = Build-UserRow -Context $ctx -Recommendations @() -PrimaryCategory ''
        $row.'Annual License Cost (EUR)' | Should -Be 476.04d
        $row.'Monthly License Cost (EUR)' | Should -Be 39.67d
        $row.'Unassessed Licence Cost (EUR)' | Should -Be 1092.00
        $row.'Estimated Annual Savings (EUR)' | Should -Be 0
    }
}
