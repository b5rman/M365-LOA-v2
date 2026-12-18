# WorkloadDataRisk.Tests.ps1 -- audit finding 24: a licensed account without the right to keep its mailbox or OneDrive data.
#
# Before: 155-UnlicensedData returned for every licensed account, every shared mailbox and every room, so an account
# holding only an identity licence beside a 1 GB mailbox, or a standalone Exchange plan beside 5 GB in OneDrive, got no
# warning at all.
# Now: a licensed account gets ONE advisory card (WORKLOAD_DATA_RISK: Tier 2, Review, priority 9999, EUR 0, marked
# ineligible for remediation) naming each store whose licence right is absent or could not be established. A fully
# unlicensed shared mailbox or room keeps its mailbox exemption and gets the existing OneDrive-only warning.
#
# Driven from report rows through Build-ReportLookups and Build-UserContext into the ordered scenario set, the CSV row
# and the remediation plan. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:wdRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:wdRoot\modules\Helpers.psm1" -Force
    Import-Module "$script:wdRoot\modules\GraphCollection.psm1" -Force
    Import-Module "$script:wdRoot\modules\UserContext.psm1" -Force
    Import-Module "$script:wdRoot\modules\SkuInventory.psm1" -Force
    Import-Module "$script:wdRoot\modules\ScenarioEngine.psm1" -Force
    Import-Module "$script:wdRoot\modules\OutputWriter.psm1" -Force
    Import-Module "$script:wdRoot\modules\RemediationEngine.psm1" -Force
    Import-Module "$script:wdRoot\modules\TagDisplay.psm1" -Force

    $script:wdSkuData = Initialize-SkuData -ScriptRoot $script:wdRoot -WarningAction SilentlyContinue 6> $null
    $script:wdScenarios = @(Import-Scenarios -Path (Join-Path $script:wdRoot 'scenarios'))
    $script:wdTag = 'WORKLOAD_DATA_RISK'
    $script:wdUpn = 'user@contoso.com'
    $script:wdOneGb = '1073741824'
    $script:wdActions = Import-RemediationActions -Path (Join-Path $script:wdRoot 'remediation\RemediationActions.json')
    $script:wdConfig = Get-EngagementConfig -ScriptRoot $script:wdRoot
    $script:wdNoMailboxPlan = 'on an account whose licenses include no enabled Exchange Online mailbox plan\.'
    $script:wdNoOneDrivePlan = 'on an account whose licenses include no enabled OneDrive plan\.'
    $script:wdExchangeOff = @('EXCHANGE_S_ENTERPRISE', 'EXCHANGEENTERPRISE', 'EXCHANGESTANDARD')

    # A oneDriveUsage report row. $null for a value leaves the COLUMN out; '' is a blank cell.
    function script:New-WdUsageRow {
        param($Bytes = '0', $Files = '0')
        $row = [ordered]@{ 'Owner Principal Name' = $script:wdUpn; 'Is Deleted' = 'False' }
        if ($null -ne $Bytes) { $row['Storage Used (Byte)'] = $Bytes }
        if ($null -ne $Files) { $row['File Count'] = $Files }
        [PSCustomObject]$row
    }

    # The orchestrator's per-user path for one seat: report rows -> lookups -> context -> every scenario -> CSV row.
    function script:Invoke-WdSeat {
        param(
            [string]$Skus = 'AAD_PREMIUM', [object]$UsageRow, $MailboxBytes = $script:wdOneGb, [string]$MailboxType = 'UserMailbox',
            [hashtable]$LicenseOff, [switch]$NoLicenseOffMap, [string]$HoldState = '', [string[]]$HoldKinds = @(),
            [scriptblock]$Mutate, [bool]$Enabled = $true, [string]$UserType = 'Member', [switch]$Without155
        )
        $upn = $script:wdUpn
        $reports = @{
            activeUserDetail = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' })
            emailActivity    = @()
            mailboxUsage     = @(if ($null -ne $MailboxBytes) { [PSCustomObject]@{ 'User Principal Name' = $upn; 'Storage Used (Byte)' = "$MailboxBytes"; 'Item Count' = '100' } })
            oneDriveUsage    = @(if ($UsageRow) { $UsageRow })
            oneDriveActivity = @()
        }
        $lookups = Build-ReportLookups -Reports $reports 6> $null
        $lookups.Activations = @{}
        $offMap = @{}
        if ($LicenseOff) { foreach ($key in $LicenseOff.Keys) { $offMap[$key] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($LicenseOff[$key]), [StringComparer]::OrdinalIgnoreCase) } }
        $offTokens = if ($NoLicenseOffMap) { @{} } else { @{ $upn = $offMap } }
        $inv = @{
            LkpUserObj = @{ $upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = $UserType; AccountEnabled = $Enabled } }
            UserLicenseMap = $(if ($Skus) { @{ $upn = $Skus } } else { @{} }); UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $offTokens
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-2).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = $(if ($MailboxType) { @{ $upn = $MailboxType } } else { @{} }); LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
            MailboxSweepLoaded = $true; RecipientSweepLoaded = $true; LkpRecipientType = @{}
        }
        if ($HoldState) {
            $inv.LkpLitigationHold[$upn] = $true
            $inv.LkpMailboxHoldEvidence = @{ $upn = @{ State = $HoldState; Kinds = [string[]]$HoldKinds } }
        } else {
            $inv.LkpMailboxHoldEvidence = @{ $upn = @{ State = 'None'; Kinds = [string[]]@() } }
        }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:wdSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        if ($Mutate) { & $Mutate $ctx }
        $tenant = @{
            SkuData = $script:wdSkuData
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; TenantFamily = 'Enterprise'
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @() }
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = $offTokens; CaDataLoaded = $true; ExoConnected = $true; ExoDataPopulated = $true
            Lookups = @{ Activations = @{} }
        }
        $run = if ($Without155) { @($script:wdScenarios | Where-Object { $_.Tag -ne 'UNLICENSED_DATA' }) } else { $script:wdScenarios }
        Clear-LoaWorkloadDataDiagnostic
        $recs = @(Invoke-Scenarios -Scenarios $run -Context $ctx -TenantContext $tenant)
        $row = Build-UserRow -Context $ctx -Recommendations ([Recommendation[]]$recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$recs)) -SkuInventoryData $inv
        $own = @('WORKLOAD_DATA_RISK', 'UNLICENSED_DATA', 'UNLICENSED_OD_DATA', 'INACTIVE_MAILBOX_FREE')
        @{
            Ctx = $ctx; Recs = $recs; Row = $row
            Card = @($recs | Where-Object { $_.Tag -eq $script:wdTag })
            From155 = @($recs | Where-Object { $own -contains $_.Tag })
            Diagnostics = Get-LoaWorkloadDataDiagnostic
        }
    }

    # The advisory's fixed shape: it can never book, win the row or reach the remediation plan.
    function script:Assert-WdAdvisory {
        param($Seat)
        $Seat.Card.Count | Should -Be 1 -Because 'one card per affected account, whatever the number of stores'
        $card = $Seat.Card[0]
        $card.Category | Should -BeExactly 'Workload Data Risk'
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Priority | Should -Be 9999
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'an advisory claims no licence'
        $card.Text | Should -Not -Match 'Potential annual savings|Annual cost:|EUR'
        $card.Text | Should -Not -Match '(?i)delet|purge|30 days|60 days|93 days' -Because 'the advisory gives no deletion advice and no countdown'
        $card.Text | Should -Not -Match ';'
        @($Seat.From155 | Where-Object { $_.Tag -ne $script:wdTag }).Count | Should -Be 0 -Because 'a licensed account never takes the unlicensed cards'
    }

    function script:Get-WdPlan {
        param([object[]]$Rows)
        $folder = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $csv = Export-LicenseOptimizationCsv -Rows $Rows -OutputFolder $folder -Timestamp '20261204_000000' 6> $null
        $imported = @(Import-Csv -LiteralPath $csv -Encoding UTF8)
        $plan = Build-RemediationPlan -UserRows $imported -ActionData $script:wdActions -Config $script:wdConfig
        $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane))
        @{
            Imported = $imported
            Actions  = @($packages | Where-Object { @($_.Users | Where-Object { $_.UPN -eq $script:wdUpn }).Count -gt 0 } | ForEach-Object { $_.Action })
        }
    }
}

Describe 'Finding 24 -- the OneDrive evidence rule of a partly licensed account' {
    It 'reads <Label> as <Kind>, count unmeasured <Unmeasured>' -ForEach @(
        @{ Label = 'one file, size unread';               Bytes = $null;              Files = [long]1; Row = $true;  Kind = 'Count'; Unmeasured = $false }
        @{ Label = 'one file, size 0';                    Bytes = [long]0;            Files = [long]1; Row = $true;  Kind = 'Count'; Unmeasured = $false }
        @{ Label = 'no files, one byte under the bar';    Bytes = [long]104857599;    Files = [long]0; Row = $true;  Kind = 'None';  Unmeasured = $false }
        @{ Label = 'no files, exactly the bar';           Bytes = [long]104857600;    Files = [long]0; Row = $true;  Kind = 'None';  Unmeasured = $false }
        @{ Label = 'no files, one byte over the bar';     Bytes = [long]104857601;    Files = [long]0; Row = $true;  Kind = 'Bytes'; Unmeasured = $false }
        @{ Label = 'count unread, exactly the bar';       Bytes = [long]104857600;    Files = $null;   Row = $true;  Kind = 'None';  Unmeasured = $true }
        @{ Label = 'count unread, one byte over the bar'; Bytes = [long]104857601;    Files = $null;   Row = $true;  Kind = 'Bytes'; Unmeasured = $false }
        @{ Label = 'nothing read on a matched row';       Bytes = $null;              Files = $null;   Row = $true;  Kind = 'None';  Unmeasured = $true }
        @{ Label = 'an explicit empty drive';             Bytes = [long]0;            Files = [long]0; Row = $true;  Kind = 'None';  Unmeasured = $false }
        @{ Label = 'no usage row';                        Bytes = $null;              Files = $null;   Row = $false; Kind = 'None';  Unmeasured = $false }
    ) {
        $ctx = [UserContext]::new()
        if ($null -ne $Bytes) { $ctx.ODUsedBytes = $Bytes }
        if ($null -ne $Files) { $ctx.ODFileCount = $Files }
        if ($Row) { $ctx.ODUsage = [PSCustomObject]@{ 'Storage Used (Byte)' = '' } }
        $evidence = Get-LoaWorkloadOneDriveEvidence -Ctx $ctx
        $evidence.Kind | Should -BeExactly $Kind
        $evidence.CountUnmeasured | Should -BeOfType ([bool])
        $evidence.CountUnmeasured | Should -Be $Unmeasured
    }

    It 'never throws on a null context' {
        (Get-LoaWorkloadOneDriveEvidence -Ctx $null).Kind | Should -BeExactly 'None'
    }
}

Describe 'Finding 24 -- the mailbox right is read per licence' {
    It 'cannot establish the right without a catalogue' {
        $ctx = [UserContext]::new(); $ctx.UPN = $script:wdUpn; $ctx.SkuList = @('EXCHANGESTANDARD')
        Get-LoaExchangeMailboxRight -Ctx $ctx -Tenant @{} | Should -BeExactly 'Unknown'
    }

    It 'reads <Skus> as <Expected>' -ForEach @(
        @{ Skus = 'EXCHANGESTANDARD'; Off = $null; Expected = 'Entitled' }
        @{ Skus = 'SPE_E3'; Off = $null; Expected = 'Entitled' }
        @{ Skus = 'EMS'; Off = $null; Expected = 'Absent' }
        @{ Skus = 'O365_BUSINESS'; Off = $null; Expected = 'Absent' }
        @{ Skus = 'M365_F1'; Off = $null; Expected = 'Absent' }
        # A price row says what a licence costs, not what it contains: no suite row, no capability profile.
        @{ Skus = 'AAD_PREMIUM'; Off = $null; Expected = 'Unknown' }
        @{ Skus = 'POWER_BI_PRO'; Off = $null; Expected = 'Unknown' }
        @{ Skus = 'TEAMS_COMMERCIAL_TRIAL'; Off = $null; Expected = 'Unknown' }
        @{ Skus = 'FLOW_FREE'; Off = $null; Expected = 'Unknown' }
        @{ Skus = 'EMS;AAD_PREMIUM'; Off = $null; Expected = 'Unknown' }
        @{ Skus = 'EXCHANGEARCHIVE_ADDON'; Off = $null; Expected = 'Absent' }
        @{ Skus = 'ZZ_NOT_IN_CATALOGUE'; Off = $null; Expected = 'Unknown' }
        @{ Skus = 'EXCHANGESTANDARD'; Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD', 'EXCHANGESTANDARD') }; Expected = 'Absent' }
        @{ Skus = 'SPE_E3'; Off = @{ SPE_E3 = @('EXCHANGE_S_ENTERPRISE', 'EXCHANGEENTERPRISE', 'EXCHANGESTANDARD') }; Expected = 'Absent' }
        @{ Skus = 'SPE_E3;EXCHANGESTANDARD'; Off = @{ SPE_E3 = @('EXCHANGE_S_ENTERPRISE', 'EXCHANGEENTERPRISE', 'EXCHANGESTANDARD') }; Expected = 'Entitled' }
        @{ Skus = 'SPE_E3;ZZ_NOT_IN_CATALOGUE'; Off = @{ SPE_E3 = @('EXCHANGE_S_ENTERPRISE', 'EXCHANGEENTERPRISE', 'EXCHANGESTANDARD') }; Expected = 'Unknown' }
        # The service-plan spelling alone switches the plan off: the part number always stays in the licence's slice.
        @{ Skus = 'EXCHANGESTANDARD'; Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD') }; Expected = 'Absent' }
        @{ Skus = 'EXCHANGEENTERPRISE'; Off = @{ EXCHANGEENTERPRISE = @('EXCHANGE_S_ENTERPRISE') }; Expected = 'Absent' }
        @{ Skus = 'EXCHANGEDESKLESS'; Off = @{ EXCHANGEDESKLESS = @('EXCHANGE_S_DESKLESS') }; Expected = 'Absent' }
        @{ Skus = 'SPE_E3'; Off = @{ SPE_E3 = @('EXCHANGE_S_ENTERPRISE') }; Expected = 'Absent' }
        @{ Skus = 'EXCHANGESTANDARD'; Off = @{ EXCHANGESTANDARD = @('EXCHANGE_S_FOUNDATION') }; Expected = 'Entitled' }
        # A mailbox licence under a spelling outside the token list, with only an unrelated plan off elsewhere.
        @{ Skus = 'EXCHANGEENTERPRISE_FACULTY;EMS'; Off = @{ EMS = @('RMS_S_ENTERPRISE') }; Expected = 'Unknown' }
        @{ Skus = 'EXCHANGEENTERPRISE_FACULTY'; Off = @{ EXCHANGEENTERPRISE_FACULTY = @('EXCHANGE_S_ENTERPRISE') }; Expected = 'Absent' }
    ) {
        $seat = Invoke-WdSeat -Skus $Skus -LicenseOff $Off -MailboxBytes $null
        $tenant = @{ SkuData = $script:wdSkuData; UserLicenseOffTokensMap = @{ $script:wdUpn = @{} }; UserDisabledPlansMap = @{} }
        if ($Off) { $tenant.UserLicenseOffTokensMap[$script:wdUpn] = $Off }
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant $tenant | Should -BeExactly $Expected
    }

    It 'reads the archive add-on beside an identity license as Absent without a per-licence map' {
        # The add-on reads as mailbox-granting elsewhere on purpose; it gives no primary mailbox, so it must
        # not turn a plain Absent into an Unknown where no map says which plans are off.
        $seat = Invoke-WdSeat -Skus 'EMS;EXCHANGEARCHIVE_ADDON' -NoLicenseOffMap -MailboxBytes $null
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData } | Should -BeExactly 'Absent'
    }

    It 'reads <Skus> without a per-licence entry as <Expected>' -ForEach @(
        @{ Skus = 'EXCHANGESTANDARD'; Expected = 'Entitled' }
        @{ Skus = 'SPE_E3'; Expected = 'Entitled' }
        @{ Skus = 'EMS'; Expected = 'Absent' }
        @{ Skus = 'AAD_PREMIUM'; Expected = 'Unknown' }
        @{ Skus = 'EXCHANGEENTERPRISE_FACULTY'; Expected = 'Unknown' }
    ) {
        # The shape of the commonest account: nothing switched off, so the inventory holds no entry for it.
        $seat = Invoke-WdSeat -Skus $Skus -NoLicenseOffMap -MailboxBytes $null
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{} } | Should -BeExactly $Expected
    }

    It 'does not let the account-wide flag speak when the flat set has a mailbox plan off and no map says where' {
        # An inventory from before the map: Microsoft 365 F1's calendar-only token keeps the flag true while the
        # E3's mailbox plan is off. The flag is carried by the wrong licence, so the answer is unestablished.
        $seat = Invoke-WdSeat -Skus 'SPE_E3;M365_F1' -NoLicenseOffMap -MailboxBytes $null
        $seat.Ctx.HasExchangeEntitlement = $true
        $flat = [System.Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGE_S_ENTERPRISE'), [StringComparer]::OrdinalIgnoreCase)
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData; UserDisabledPlansMap = @{ $script:wdUpn = $flat } } | Should -BeExactly 'Unknown'
        $other = [System.Collections.Generic.HashSet[string]]::new([string[]]@('SWAY'), [StringComparer]::OrdinalIgnoreCase)
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData; UserDisabledPlansMap = @{ $script:wdUpn = $other } } | Should -BeExactly 'Entitled' -Because 'the control: an unrelated plan off in the flat set changes nothing'
    }

    It 'reads <Sku> as Absent from the entry the real inventory code writes when <Plan> is switched off' -ForEach @(
        @{ Sku = 'EXCHANGESTANDARD'; Plan = 'EXCHANGE_S_STANDARD' }
        @{ Sku = 'EXCHANGEENTERPRISE'; Plan = 'EXCHANGE_S_ENTERPRISE' }
        @{ Sku = 'EXCHANGEDESKLESS'; Plan = 'EXCHANGE_S_DESKLESS' }
        @{ Sku = 'SPE_E3'; Plan = 'EXCHANGE_S_ENTERPRISE' }
    ) {
        $skuId = 'aaaaaaaa-0000-0000-0000-000000000001'
        $planId = 'bbbbbbbb-0000-0000-0000-000000000001'
        $suiteIncludes = $script:wdSkuData.SuiteIncludes
        $entry = & (Get-Module SkuInventory) {
            param($skuId, $planId, $sku, $plan, $suiteIncludes)
            $names = Get-LoaPlanNameToStringIdMap -ServicePlanNames @($plan) -SuiteIncludes $suiteIncludes
            Get-LoaUserLicenseOffTokenMap -AssignedLicenses @(@{ skuId = $skuId; disabledPlans = @($planId) }) `
                -SkuIdToServicePlans @{ $skuId = @([PSCustomObject]@{ ServicePlanId = $planId; ServicePlanName = $plan }) } `
                -PlanNameToStringId $names -SkuIdToPartNumber @{ $skuId = $sku } -SuiteIncludes $suiteIncludes
        } $skuId $planId $Sku $Plan $suiteIncludes
        $entry.Contains($Sku) | Should -BeTrue -Because 'the inventory must record the switched-off plan on its licence'
        $seat = Invoke-WdSeat -Skus $Sku -MailboxBytes $null
        $tenant = @{ SkuData = $script:wdSkuData; UserLicenseOffTokensMap = @{ $script:wdUpn = $entry }; UserDisabledPlansMap = @{} }
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant $tenant | Should -BeExactly 'Absent'
        $tenant.UserLicenseOffTokensMap[$script:wdUpn] = @{}
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant $tenant | Should -BeExactly 'Entitled' -Because 'the control: the same licence with nothing switched off'
    }

    It 'reads a suite whose mailbox plan is off in the flat set as Unknown when no per-licence entry says on which licence' {
        # An inventory from before the map: a mailbox plan is off somewhere, and nothing says on which licence.
        # That is unestablished, never a determined Absent and never Entitled.
        $seat = Invoke-WdSeat -Skus 'SPE_E3' -NoLicenseOffMap -MailboxBytes $null
        $flat = [System.Collections.Generic.HashSet[string]]::new([string[]]@('EXCHANGE_S_ENTERPRISE'), [StringComparer]::OrdinalIgnoreCase)
        foreach ($flag in $false, $true) {
            $seat.Ctx.HasExchangeEntitlement = $flag
            Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData; UserDisabledPlansMap = @{ $script:wdUpn = $flat } } | Should -BeExactly 'Unknown'
            Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData } | Should -BeExactly 'Entitled' -Because 'the control: nothing off, and the E3 row itself shows the mailbox plan'
        }
    }

    It 'never reads the account-wide flag: <Skus> with the flag forced true is <Expected>' -ForEach @(
        # Microsoft 365 F1's calendar-only token keeps the flag true beside a licence that only looks like a mailbox.
        # The first row is the guard (it read Entitled while the flag was the reading); the other three are controls.
        @{ Skus = 'M365_F1;EXCHANGEENTERPRISE_FACULTY'; Expected = 'Unknown' }
        @{ Skus = 'M365_F1;EXCHANGEARCHIVE_ADDON'; Expected = 'Absent' }
        @{ Skus = 'M365_F1;EMS'; Expected = 'Absent' }
        @{ Skus = 'M365_F1;EXCHANGESTANDARD'; Expected = 'Entitled' }
    ) {
        $seat = Invoke-WdSeat -Skus $Skus -NoLicenseOffMap -MailboxBytes $null
        $seat.Ctx.HasExchangeEntitlement = $true
        Get-LoaExchangeMailboxRight -Ctx $seat.Ctx -Tenant @{ SkuData = $script:wdSkuData; UserLicenseOffTokensMap = @{}; UserDisabledPlansMap = @{} } | Should -BeExactly $Expected
    }

    It 'cannot establish the right of an account with no licence to read' {
        $ctx = [UserContext]::new(); $ctx.UPN = $script:wdUpn; $ctx.SkuList = [string[]]@()
        Get-LoaExchangeMailboxRight -Ctx $ctx -Tenant @{ SkuData = $script:wdSkuData } | Should -BeExactly 'Unknown'
        $ctx.SkuList = [string[]]@('EXCHANGEARCHIVE_ADDON')
        Get-LoaExchangeMailboxRight -Ctx $ctx -Tenant @{ SkuData = $script:wdSkuData } | Should -BeExactly 'Absent' -Because 'the control: an archive add-on is determined to give no primary mailbox'
    }

    It 'leaves the account-wide flag as it was: a standalone plan switched off still reads entitled there' {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -LicenseOff @{ EXCHANGESTANDARD = @('EXCHANGE_S_STANDARD', 'EXCHANGESTANDARD') }
        $seat.Ctx.HasExchangeEntitlement | Should -BeTrue -Because '170, 210 and 280 keep the reading they had'
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Match $script:wdNoMailboxPlan
    }
}

Describe 'Finding 24 -- mailbox data on a licensed account without the mailbox right' {
    It 'warns on an account whose only license is listed without a mailbox plan (<Shape>)' -ForEach @(
        @{ Shape = 'an empty per-licence entry'; NoMap = $false }
        @{ Shape = 'no per-licence entry'; NoMap = $true }
    ) {
        $seat = Invoke-WdSeat -Skus 'EMS' -NoLicenseOffMap:$NoMap
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match "^Mailbox: 1 GB of data $($script:wdNoMailboxPlan)"
        $seat.Card[0].Text | Should -Not -Match 'OneDrive'
        $seat.Card[0].Text | Should -Not -Match 'hold'
    }

    It 'never says "no plan" for a license the catalogue only prices (<Shape>)' -ForEach @(
        @{ Shape = 'an empty per-licence entry'; NoMap = $false }
        @{ Shape = 'no per-licence entry'; NoMap = $true }
    ) {
        $seat = Invoke-WdSeat -Skus 'AAD_PREMIUM' -NoLicenseOffMap:$NoMap
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match '^Mailbox: 1 GB of data on an account whose Exchange Online mailbox right could not be established from its licenses\.'
        $seat.Card[0].Text | Should -Not -Match 'no enabled Exchange Online mailbox plan'
    }

    It 'writes a mailbox under 1 MB as "under 1 MB", never as 0 MB' {
        $seat = Invoke-WdSeat -Skus 'EMS' -MailboxBytes '300000'
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Match '^Mailbox: under 1 MB of data on an account'
        $seat.Card[0].Text | Should -Not -Match '\b0 MB'
    }

    It 'stays silent without a per-licence entry when a held licence supplies the mailbox' {
        (Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -NoLicenseOffMap).From155.Count | Should -Be 0
        (Invoke-WdSeat -Skus 'SPE_E3' -NoLicenseOffMap).From155.Count | Should -Be 0
    }

    It 'stays silent when a held licence supplies an enabled mailbox plan' {
        (Invoke-WdSeat -Skus 'EXCHANGESTANDARD').From155.Count | Should -Be 0
        (Invoke-WdSeat -Skus 'SPE_E3').From155.Count | Should -Be 0
    }

    It 'stays silent beside a switched-off supplier when another licence supplies the mailbox' {
        (Invoke-WdSeat -Skus 'SPE_E3;EXCHANGESTANDARD' -LicenseOff @{ SPE_E3 = $script:wdExchangeOff }).From155.Count | Should -Be 0
    }

    It 'warns when the only supplier has its mailbox plan switched off' {
        $seat = Invoke-WdSeat -Skus 'SPE_E3' -LicenseOff @{ SPE_E3 = $script:wdExchangeOff }
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match $script:wdNoMailboxPlan
    }

    It 'asks to verify when a held licence cannot be placed' {
        $seat = Invoke-WdSeat -Skus 'ZZ_NOT_IN_CATALOGUE'
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match 'Mailbox: 1 GB of data on an account whose Exchange Online mailbox right could not be established from its licenses\.'
        $seat.Card[0].Text | Should -Not -Match 'no enabled Exchange Online mailbox plan'
    }

    It 'stays silent without measured mailbox data: <Label>' -ForEach @(
        @{ Label = 'no usage row'; Bytes = $null }
        @{ Label = 'a size of 0'; Bytes = '0' }
    ) {
        (Invoke-WdSeat -MailboxBytes $Bytes).From155.Count | Should -Be 0
    }

    It 'names a confirmed <Kind> hold' -ForEach @(
        @{ Kind = 'LitigationHold'; Words = 'The mailbox is on litigation hold\.' }
        @{ Kind = 'eDiscovery'; Words = 'The mailbox is on an eDiscovery hold\.' }
        @{ Kind = 'Retention'; Words = 'The mailbox is on a retention policy hold\.' }
    ) {
        $seat = Invoke-WdSeat -HoldState 'Affirmative' -HoldKinds @($Kind)
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match $Words
    }

    It 'names no hold on a marker that is <State>' -ForEach @(
        @{ State = 'Exclusion' }
        @{ State = 'Ambiguous' }
    ) {
        $seat = Invoke-WdSeat -HoldState $State
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match 'The mailbox carries a hold or retention marker that does not establish what is preserved\.'
        $seat.Card[0].Text | Should -Not -Match 'litigation hold|eDiscovery hold|retention policy hold'
    }

    It 'gives no Exchange warning for a mailbox confirmed on-premises, and still checks OneDrive' {
        $onPrem = { param($c) $c.MailboxLocation = 'OnPremises' }
        (Invoke-WdSeat -Mutate $onPrem).From155.Count | Should -Be 0
        $seat = Invoke-WdSeat -Mutate $onPrem -UsageRow (New-WdUsageRow -Bytes '2048' -Files '3')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Not -Match 'Mailbox'
        $seat.Card[0].Text | Should -Match '^OneDrive: 3 files'
    }

    It 'asks to verify the mailbox type when it was not established, and says nothing of it when it was' {
        $unread = Invoke-WdSeat -Skus 'EMS' -MailboxType ''
        [string]::IsNullOrWhiteSpace([string]$unread.Ctx.MailboxType) | Should -BeTrue -Because 'the fixture must leave the type unread'
        Assert-WdAdvisory -Seat $unread
        $unread.Card[0].Text | Should -Match 'The mailbox type was not established, so verify that it is a user mailbox before assigning a license\.'
        $read = Invoke-WdSeat -Skus 'EMS'
        $read.Card.Count | Should -Be 1
        $read.Card[0].Text | Should -Not -Match 'mailbox type'
    }

    It 'runs the same check on an account holding a Teams Rooms license (<Skus>, mailbox type <Label>)' -ForEach @(
        @{ Skus = 'Microsoft_Teams_Rooms_Pro'; Type = ''; Label = 'not established'; Sentence = $true }
        @{ Skus = 'EMS;Microsoft_Teams_Rooms_Pro'; Type = ''; Label = 'not established'; Sentence = $true }
        @{ Skus = 'Microsoft_Teams_Rooms_Pro'; Type = 'UserMailbox'; Label = 'a user mailbox'; Sentence = $false }
    ) {
        # No stand-down for a device license: the card asks to verify the type instead of deciding it.
        $seat = Invoke-WdSeat -Skus $Skus -MailboxType $Type
        [string]::IsNullOrWhiteSpace([string]$seat.Ctx.MailboxType) | Should -Be ($Type -eq '')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match "^Mailbox: 1 GB of data $($script:wdNoMailboxPlan)"
        ($seat.Card[0].Text -match 'mailbox type was not established') | Should -Be $Sentence
    }

    It 'keeps the exemption of a room mailbox that holds a Teams Rooms license' {
        (Invoke-WdSeat -Skus 'Microsoft_Teams_Rooms_Pro' -MailboxType 'RoomMailbox').Card.Count | Should -Be 0
    }

    It 'asks to verify the host when the mailbox location was not read' {
        $seat = Invoke-WdSeat -Mutate { param($c) $c.MailboxLocation = 'Unknown' }
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match 'Where the mailbox is hosted was not read, so verify that it is an Exchange Online mailbox\.'
    }

    It 'never takes activity for stored data when the location was not read' {
        $seat = Invoke-WdSeat -MailboxBytes $null -Mutate { param($c) $c.MailboxLocation = 'Unknown'; $c.EmailTotal = 40 }
        $seat.From155.Count | Should -Be 0
    }

    It 'keeps the mailbox exemption of a licensed <Type>' -ForEach @(
        @{ Type = 'SharedMailbox' }
        @{ Type = 'RoomMailbox' }
        @{ Type = 'EquipmentMailbox' }
    ) {
        (Invoke-WdSeat -MailboxType $Type).Card.Count | Should -Be 0
        $seat = Invoke-WdSeat -MailboxType $Type -UsageRow (New-WdUsageRow -Bytes '2048' -Files '3')
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Not -Match 'Mailbox'
        $seat.Card[0].Text | Should -Match '^OneDrive: 3 files'
    }

    It 'runs the same check on a <Label>' -ForEach @(
        @{ Label = 'disabled account'; Enabled = $false; UserType = 'Member' }
        @{ Label = 'guest'; Enabled = $true; UserType = 'Guest' }
    ) {
        $seat = Invoke-WdSeat -Skus 'EMS' -Enabled $Enabled -UserType $UserType
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Match $script:wdNoMailboxPlan
        $seat.Card[0].Tier | Should -Be 2
        $seat.Card[0].Priority | Should -Be 9999
    }
}

Describe 'Finding 24 -- OneDrive data on a licensed account without the OneDrive right' {
    # A standalone Exchange plan: the mailbox is covered, OneDrive is not.
    It 'one file with the size unread warns on the count and says the size was not measured' {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '' -Files '1')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match "^OneDrive: 1 file \(size not measured\) $($script:wdNoOneDrivePlan)"
        $seat.Card[0].Text | Should -Not -Match 'reported size 0'
    }

    It 'one file with a reported size of 0 warns on the count and says so' {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '0' -Files '1')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match "^OneDrive: 1 file \(reported size 0\) $($script:wdNoOneDrivePlan)"
        $seat.Card[0].Text | Should -Not -Match 'not measured'
    }

    It 'files with a measured size name both' {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match "^OneDrive: 1200 files \(5 GB\) $($script:wdNoOneDrivePlan)"
    }

    It 'stays silent on <Label>, with <Diag> unmeasured count(s) recorded' -ForEach @(
        @{ Label = '0 files at 104,857,599 bytes'; Bytes = '104857599'; Files = '0'; Diag = 0 }
        @{ Label = '0 files at 104,857,600 bytes'; Bytes = '104857600'; Files = '0'; Diag = 0 }
        @{ Label = 'a blank count at 104,857,600 bytes'; Bytes = '104857600'; Files = ''; Diag = 1 }
        @{ Label = 'an explicit empty drive'; Bytes = '0'; Files = '0'; Diag = 0 }
    ) {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes $Bytes -Files $Files)
        $seat.From155.Count | Should -Be 0
        $seat.Diagnostics.OneDriveCountUnmeasured | Should -BeOfType ([int])
        $seat.Diagnostics.OneDriveCountUnmeasured | Should -Be $Diag
    }

    It 'no usage row gives no warning and no diagnostic' {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD'
        $seat.From155.Count | Should -Be 0
        $seat.Diagnostics.OneDriveCountUnmeasured | Should -Be 0
    }

    It 'a <Label> count at 104,857,601 bytes warns on the bytes as stored data, never as files' -ForEach @(
        @{ Label = 'zero'; Files = '0' }
        @{ Label = 'blank'; Files = '' }
    ) {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '104857601' -Files $Files)
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match "^OneDrive: 100 MB of stored data $($script:wdNoOneDrivePlan)"
        $seat.Card[0].Text | Should -Not -Match '(?i)\bfiles?\b'
        $seat.Diagnostics.OneDriveCountUnmeasured | Should -Be 0
    }

    It 'the bar is read from the raw bytes, not the rounded megabytes' {
        # 104,857,601 and 104,857,600 both display as 100 MB.
        $over = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '104857601' -Files '0')
        $at = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '104857600' -Files '0')
        $over.Ctx.ODStorageMB | Should -Be $at.Ctx.ODStorageMB
        $over.Card.Count | Should -Be 1
        $at.Card.Count | Should -Be 0
    }

    It 'stays silent when a held licence supplies OneDrive' {
        (Invoke-WdSeat -Skus 'SPE_E3' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')).From155.Count | Should -Be 0
    }

    It 'warns when the only supplier has its SharePoint plan switched off' {
        $seat = Invoke-WdSeat -Skus 'SPE_E3' -LicenseOff @{ SPE_E3 = @('SHAREPOINTENTERPRISE') } -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match $script:wdNoOneDrivePlan
        $seat.Card[0].Text | Should -Not -Match 'Mailbox'
    }

    It 'asks to verify when no held licence can be placed' {
        $seat = Invoke-WdSeat -Skus 'AAD_PREMIUM' -MailboxBytes $null -UsageRow (New-WdUsageRow -Bytes '2048' -Files '3')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match '^OneDrive: 3 files \(2048 bytes\) on an account whose OneDrive right could not be established from its licenses\.'
        $seat.Card[0].Text | Should -Not -Match 'no enabled OneDrive plan'
    }

    It 'is evaluated whatever the mailbox hold state: <State>' -ForEach @(
        @{ State = 'Affirmative'; Kinds = @('LitigationHold') }
        @{ State = 'Exclusion'; Kinds = @() }
        @{ State = 'Ambiguous'; Kinds = @() }
    ) {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -HoldState $State -HoldKinds $Kinds -UsageRow (New-WdUsageRow -Bytes '2048' -Files '3')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match '^OneDrive: 3 files'
        $seat.Card[0].Text | Should -Not -Match 'hold' -Because 'the mailbox is covered, so its hold is not this card''s subject'
    }
}

Describe 'Finding 24 -- one card for an account with both stores affected' {
    It 'names the mailbox and OneDrive on a single card' {
        $seat = Invoke-WdSeat -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        Assert-WdAdvisory -Seat $seat
        $seat.Card[0].Text | Should -Match '^Mailbox: 1 GB of data on an account whose Exchange Online mailbox right could not be established from its licenses\. OneDrive: 1200 files \(5 GB\) on an account whose OneDrive right could not be established from its licenses\.'
    }

    It 'every sentence is capitalised, ends in a period and stays within 40 words' {
        $seat = Invoke-WdSeat -HoldState 'Exclusion' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200') -Mutate { param($c) $c.MailboxLocation = 'Unknown' }
        $seat.Card.Count | Should -Be 1
        $seat.Card[0].Text | Should -Match '\.$'
        $sentences = @($seat.Card[0].Text -split '(?<=[.!?])\s+(?=[A-Z0-9])')
        $sentences.Count | Should -BeGreaterThan 3
        foreach ($sentence in $sentences) {
            $sentence | Should -MatchExactly '^[A-Z]'
            $sentence | Should -Not -MatchExactly '^(This|It) '
            @($sentence -split '\s+').Count | Should -BeLessOrEqual 40
        }
    }
}

Describe 'Finding 24 -- a fully unlicensed account keeps the cards it had' {
    It 'a 0.1 MB OneDrive still warns at Tier 1 under the old tag' {
        $seat = Invoke-WdSeat -Skus '' -MailboxBytes $null -MailboxType '' -UsageRow (New-WdUsageRow -Bytes '104858' -Files '0')
        $seat.Card.Count | Should -Be 0
        $seat.From155.Count | Should -Be 1
        $seat.From155[0].Tag | Should -BeExactly 'UNLICENSED_DATA'
        $seat.From155[0].Tier | Should -Be 1
        $seat.From155[0].Confidence | Should -BeExactly 'High'
        $seat.From155[0].Category | Should -BeExactly 'Unlicensed Data Risk'
        $seat.From155[0].Text | Should -Match '^OneDrive: 0 MB present on an unlicensed account\.'
    }

    It 'a held user mailbox with OneDrive data keeps the held-mailbox card and its OneDrive companion' {
        $seat = Invoke-WdSeat -Skus '' -HoldState 'Affirmative' -HoldKinds @('LitigationHold') -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        @($seat.From155 | ForEach-Object { $_.Tag }) | Should -Be @('INACTIVE_MAILBOX_FREE', 'UNLICENSED_OD_DATA')
        $seat.From155[0].Category | Should -BeExactly 'Inactive Mailbox'
        $seat.From155[1].Tier | Should -Be 1
    }

    It 'a user mailbox with data keeps the generic card' {
        $seat = Invoke-WdSeat -Skus ''
        $seat.From155.Count | Should -Be 1
        $seat.From155[0].Tag | Should -BeExactly 'UNLICENSED_DATA'
        $seat.From155[0].Text | Should -Match '^Mailbox: 1 GB present on an unlicensed account\. Mailbox data is permanently deleted 30 days after license removal\.'
    }

    It 'a <Type> with mailbox data, a hold marker and an occupied OneDrive gets the OneDrive-only warning and nothing else' -ForEach @(
        @{ Type = 'SharedMailbox' }
        @{ Type = 'RoomMailbox' }
        @{ Type = 'EquipmentMailbox' }
    ) {
        $seat = Invoke-WdSeat -Skus '' -MailboxType $Type -HoldState 'Affirmative' -HoldKinds @('LitigationHold') -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        $seat.From155.Count | Should -Be 1
        $card = $seat.From155[0]
        $card.Tag | Should -BeExactly 'UNLICENSED_DATA'
        $card.Tier | Should -Be 1
        $card.Confidence | Should -BeExactly 'High'
        $card.Text | Should -Match '^OneDrive: 5 GB \(1200 files\) present on an unlicensed account\.'
        $card.Text | Should -Not -Match '(?i)mailbox|hold'
        $seat.Diagnostics.SharedResourceOneDriveWarnings | Should -BeOfType ([int])
        $seat.Diagnostics.SharedResourceOneDriveWarnings | Should -Be 1
    }

    It 'a <Type> without OneDrive data stays exempt' -ForEach @(
        @{ Type = 'SharedMailbox' }
        @{ Type = 'RoomMailbox' }
    ) {
        $seat = Invoke-WdSeat -Skus '' -MailboxType $Type
        $seat.From155.Count | Should -Be 0
        $seat.Diagnostics.SharedResourceOneDriveWarnings | Should -Be 0
    }

    It 'a user account counts no shared or resource warning' {
        (Invoke-WdSeat -Skus '' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')).Diagnostics.SharedResourceOneDriveWarnings | Should -Be 0
    }

    It 'the 100 MB bar never applies to an unlicensed account' {
        $seat = Invoke-WdSeat -Skus '' -MailboxBytes $null -MailboxType '' -UsageRow (New-WdUsageRow -Bytes '52428800' -Files '0')
        $seat.From155.Count | Should -Be 1
        $seat.From155[0].Tag | Should -BeExactly 'UNLICENSED_DATA'
    }
}

Describe 'Finding 24 -- the advisory moves no money and reaches no remediation package' {
    It 'alone on a row: no saving, listed as ineligible, no package after a CSV round trip' {
        $seat = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        $twin = Invoke-WdSeat -Skus 'EXCHANGESTANDARD' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200') -Without155
        $seat.Card.Count | Should -Be 1
        $seat.Row.PSObject.Properties['Estimated Annual Savings (EUR)'] | Should -Not -BeNullOrEmpty
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $twin.Row.'Estimated Annual Savings (EUR)'
        @("$($seat.Row.'Remediation Ineligible Tags')" -split ';\s*') | Should -Contain $script:wdTag
        $plan = Get-WdPlan -Rows @($seat.Row)
        @("$($plan.Imported[0].'Remediation Ineligible Tags')" -split ';\s*') | Should -Contain $script:wdTag
        $twinPlan = Get-WdPlan -Rows @($twin.Row)
        @($plan.Actions) | Should -Be @($twinPlan.Actions) -Because 'the advisory adds no package'
    }

    It 'beside a priced card on a <Label>: the earner keeps every money field and its action' -ForEach @(
        @{ Label = 'disabled account'; Enabled = $false; UserType = 'Member' }
        @{ Label = 'guest'; Enabled = $true; UserType = 'Guest' }
    ) {
        $with = Invoke-WdSeat -Skus 'SPE_E3' -LicenseOff @{ SPE_E3 = $script:wdExchangeOff } -Enabled $Enabled -UserType $UserType
        $without = Invoke-WdSeat -Skus 'SPE_E3' -LicenseOff @{ SPE_E3 = $script:wdExchangeOff } -Enabled $Enabled -UserType $UserType -Without155
        $with.Card.Count | Should -Be 1
        $without.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $without.Row.'Estimated Annual Savings (EUR)' | Should -BeGreaterThan 0 -Because 'the control must book, or the comparison proves nothing'
        $differing = @($with.Row.PSObject.Properties | Where-Object { "$($_.Value)" -cne "$($without.Row.PSObject.Properties[$_.Name].Value)" } | ForEach-Object { $_.Name })
        foreach ($name in $differing) {
            $name | Should -Not -Match '(?i)saving|EUR|tier|confidence|primary|category|cost' -Because "the advisory may add its own text and tag, never change '$name'"
        }
        $differing | Should -Contain 'Remediation Ineligible Tags'
        $controlActions = @((Get-WdPlan -Rows @($without.Row)).Actions)
        $controlActions | Should -Not -BeNullOrEmpty -Because 'the control must reach a package, or the comparison proves nothing'
        @((Get-WdPlan -Rows @($with.Row)).Actions) | Should -Be $controlActions
        $earner = Get-WinningRecommendation -Recommendations $with.Recs
        $earner.Tag | Should -Not -Be $script:wdTag
        $earner.Tag | Should -BeExactly (Get-WinningRecommendation -Recommendations $without.Recs).Tag
    }
}

Describe 'Finding 24 -- what keeps the advisory out of the plan and off the row' {
    It 'the ineligible mark alone keeps a tag that has an action out of every package' {
        # WORKLOAD_DATA_RISK has no action of its own, so its absence from the plan would prove nothing about
        # the mark. This takes a row whose earner does reach a package and lists that tag as ineligible.
        $seat = Invoke-WdSeat -Skus 'SPE_E3' -LicenseOff @{ SPE_E3 = $script:wdExchangeOff } -Enabled $false -Without155
        $earnerTag = (Get-WinningRecommendation -Recommendations $seat.Recs).Tag
        @((Get-WdPlan -Rows @($seat.Row)).Actions) | Should -Not -BeNullOrEmpty
        $marked = $seat.Row.PSObject.Copy()
        $marked.'Remediation Ineligible Tags' = $earnerTag
        @((Get-WdPlan -Rows @($marked)).Actions).Count | Should -Be 0
    }

    It 'the category function puts the advisory before the archive storage note when the two tie at 9999, and 155 is defined before 170' {
        # Disclosed in the PR: a row that read "Archive Storage Warning" alone reads "Workload Data Risk" when both fire.
        # Every fixture seat tried here drew a third, real finding, which then names the row. So the two cards come
        # from the real scenarios on two seats, are put in the order the engine emits them (the scenario order is
        # asserted) and go through Get-PrimaryCategory, the function the row's category is read from.
        $order = @($script:wdScenarios | ForEach-Object { $_.Tag })
        $order.IndexOf('STORAGE_WARNING') | Should -BeGreaterThan -1 -Because 'scenario 170 writes the archive storage note'
        $order.IndexOf('UNLICENSED_DATA') | Should -BeGreaterThan -1
        $order.IndexOf('UNLICENSED_DATA') | Should -BeLessThan $order.IndexOf('STORAGE_WARNING')
        $advisory = (Invoke-WdSeat -Skus 'EMS').Card
        $advisory.Count | Should -Be 1
        $nearFull = { param($c) $c.ArchiveSizeMB = [decimal]95000; $c.HasArchiveMailbox = $true; $c.ArchiveStatus = 'Active' }
        $archive = @((Invoke-WdSeat -Skus 'EXCHANGEENTERPRISE' -Mutate $nearFull).Recs | Where-Object { $_.Tag -eq 'ARCHIVE_STORAGE' })
        $archive.Count | Should -Be 1 -Because 'the control seat must produce the real archive note'
        $archive[0].Priority | Should -Be 9999
        Get-PrimaryCategory -Results ([Recommendation[]]@($advisory[0], $archive[0])) | Should -BeExactly 'Workload Data Risk'
        Get-PrimaryCategory -Results ([Recommendation[]]@($archive[0])) | Should -BeExactly 'Archive Storage Warning'
    }
}

Describe 'Finding 24 -- the tag has its own bucket on every surface' {
    It 'is registered beside, not inside, the unlicensed tags' {
        $display = Get-LoaTagDisplay
        $display.DisplayMap['WORKLOAD_DATA_RISK'] | Should -BeExactly 'Workload Data Risk'
        $display.DisplayMap['UNLICENSED_DATA'] | Should -BeExactly 'Unlicensed With Data'
        $display.RouteMap['WORKLOAD_DATA_RISK'] | Should -BeExactly 'info'
        @($display.CategoryMap['WORKLOAD_DATA_RISK']) | Should -Be @('Workload Data Risk')
        $display.ColorAssignment.ContainsKey('WORKLOAD_DATA_RISK') | Should -BeTrue
        @(Get-LoaNeverPrimaryWithPeersTags) | Should -Contain 'WORKLOAD_DATA_RISK' -Because 'its only priority is the deferred one, so it never names the row beside another card'
    }

    It 'the dashboard tile and its subtitle cover the unestablished accounts they count, within 55 characters' {
        $heatmap = Get-Content -LiteralPath (Join-Path $script:wdRoot 'postprocess\M365-Heatmap.ps1') -Raw -Encoding UTF8
        $tile = [regex]::Match($heatmap, "Label='Workload Data Risk';\s+Desc='([^']*)'")
        $tile.Success | Should -BeTrue
        $subtitle = [regex]::Match($heatmap, "'Workload Data Risk'\s+= '([^']*)'")
        $subtitle.Success | Should -BeTrue
        foreach ($text in @($tile.Groups[1].Value, $subtitle.Groups[1].Value)) {
            $text | Should -Match 'absent or not established'
            $text.Length | Should -BeLessOrEqual 55
        }
    }

    It 'the summary counts a partly licensed account once under its own row, apart from the unlicensed row' {
        Import-Module "$script:wdRoot\modules\SummaryEngine.psm1" -Force
        $both = Invoke-WdSeat -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        $unlicensed = Invoke-WdSeat -Skus '' -UsageRow (New-WdUsageRow -Bytes '5368709120' -Files '1200')
        $unlicensed.Row.'User Principal Name' = 'other@contoso.com'
        $rows = [PSCustomObject[]]@($both.Row, $unlicensed.Row)
        $inventory = @{ FreeSkuSet = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase); LkpSubscription = @{} }
        $summary = @(Build-ExecutiveSummary -UserRows $rows -SkuInventoryData $inventory -SubscribedSkus @())
        $risk = @($summary | Where-Object { $_.Category -like 'Workload Data Risk*' })
        $risk.Count | Should -Be 1
        "$($risk[0].Users)" | Should -BeExactly '1'
        # The counted account is one whose right could not be established: the label must not call that "no right".
        $both.Card[0].Text | Should -Match 'could not be established'
        $risk[0].Category | Should -Match 'absent or not established'
        $old = @($summary | Where-Object { $_.Category -like 'Unlicensed Data Risk*' })
        $old.Count | Should -Be 1
        "$($old[0].Users)" | Should -BeExactly '1'
        $folder = Join-Path $TestDrive "sum-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $text = Export-OptimizationSummaryText -UserRows $rows -SummaryRows $summary -SubscribedSkus @() -OutputFolder $folder -Timestamp '20261204_000000' -SkuInventoryData $inventory 6> $null
        $body = Get-Content -LiteralPath $text -Raw -Encoding UTF8
        $body | Should -Match 'Workload data risk\s*: 1 <- .*absent or not established'
        $body | Should -Match 'Unlicensed with data\s*: 1 '
    }
}
