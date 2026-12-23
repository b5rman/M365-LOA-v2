# E3ToE1OneDriveFit.Tests.ps1 -- audit finding 27: the Office E3 to E1 downgrade is booked only when the account's stored
# OneDrive data is shown to fit what remains (owner decisions of 2026-12-03).
#
# Before: 190-Arbitrage's E3_TO_E1 arm and 255-E3ToE1Downgrade checked the mailbox and never the OneDrive: a web-only
# Office 365 E3 seat with 2 TB stored was booked at EUR 226.56 a year for a move to Office 365 E1 (1 TB).
# Now: Helpers' Get-LoaOneDriveFitAfterSwap decides on the raw stored bytes. Bytes that fit keep the booking; no
# measurement (no usage row, no bytes column) keeps it with a disclosure; an unreadable value for this account, or
# bytes that do not fit, give one Tier 2 / Review / EUR 0 card that no remediation package acts on.
#
# Driven from report rows through Build-ReportLookups and Build-UserContext into the real scenarios (190 alone, 255
# alone, both in order, the whole set), the CSV row and the remediation plan. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:fitRoot = Split-Path -Parent $PSScriptRoot
    Import-Module "$script:fitRoot\modules\Helpers.psm1" -Force
    Import-Module "$script:fitRoot\modules\GraphCollection.psm1" -Force
    Import-Module "$script:fitRoot\modules\UserContext.psm1" -Force
    Import-Module "$script:fitRoot\modules\ScenarioEngine.psm1" -Force
    Import-Module "$script:fitRoot\modules\OutputWriter.psm1" -Force
    Import-Module "$script:fitRoot\modules\RemediationEngine.psm1" -Force

    $script:fitSkuData = Initialize-SkuData -ScriptRoot $script:fitRoot -WarningAction SilentlyContinue 6> $null
    $script:fitScenarios = @(Import-Scenarios -Path (Join-Path $script:fitRoot 'scenarios'))
    $script:fitTag = 'E3_TO_E1'
    $script:fitUpn = 'user@contoso.com'
    $script:fitOneTb = [long]1099511627776
    $script:fitUnverified = 'OneDrive storage could not be verified for this account.'
    $script:fitExcess = "This account's stored OneDrive data exceeds E1's standard 1 TB allowance; verify that sufficient OneDrive capacity will remain before downgrading."
    # Office 365 E3 to Office 365 E1 at the loaded prices: the figure the plan names (226.56 at 27.58 and 8.70).
    $script:fitBooked = [math]::Round(((Get-SkuMonthlyPrice 'ENTERPRISEPACK') - (Get-SkuMonthlyPrice 'STANDARDPACK')) * 12, 2)
    $script:fitBookedNoTeams = [math]::Round(((Get-SkuMonthlyPrice 'Office_365_E3_(no_Teams)') - (Get-SkuMonthlyPrice 'Office_365_E1_(no_Teams)')) * 12, 2)
    $script:fitActions = Import-RemediationActions -Path (Join-Path $script:fitRoot 'remediation\RemediationActions.json')
    $script:fitConfig = Get-EngagementConfig -ScriptRoot $script:fitRoot
    $script:fitAction = $script:fitActions.Actions[$script:fitTag].Action

    # A oneDriveUsage report row. $null for a value leaves the COLUMN out; '' is a blank cell.
    function script:New-FitUsageRow {
        param($Bytes = '0', $Files = '0', [string]$Upn = $script:fitUpn)
        $row = [ordered]@{ 'Owner Principal Name' = $Upn; 'Is Deleted' = 'False' }
        if ($null -ne $Bytes) { $row['Storage Used (Byte)'] = $Bytes }
        if ($null -ne $Files) { $row['File Count'] = $Files }
        [PSCustomObject]$row
    }

    # The orchestrator's per-user path for one seat: report rows -> lookups -> context -> scenarios -> CSV row.
    # -Route: '190' or '255' alone, 'Both' in priority order, 'All' = the whole scenario set.
    # -EmailOnly leaves the Microsoft 365 Apps row out (no web use): the seat 256 offers a standalone Exchange plan.
    function script:Invoke-FitSeat {
        param(
            [string]$Skus = 'ENTERPRISEPACK', [object]$UsageRow, [string]$Route = 'Both', [string]$Upn = $script:fitUpn,
            [object[]]$ExtraRecs = @(), [hashtable]$SkuData = $script:fitSkuData, [switch]$EmailOnly, [hashtable]$TenantExtra,
            [object[]]$UsageReport, [switch]$MdoScoped, [switch]$CaScoped, [switch]$NoMailboxSize, [int]$Devices = 0
        )
        # On the whole scenario set a web-only Office 365 E3 seat is 080's (the frontline rescue claims the suite first), so the full run uses the
        # email-only seat: no earlier card claims it, an E3 to E1 route prices it, and 256 would offer it a standalone Exchange plan.
        if ($Route -eq 'All') { $EmailOnly = $true }
        $reports = @{
            activeUserDetail = @(@($Upn) + @($UsageReport | ForEach-Object { $_.'Owner Principal Name' } | Where-Object { $_ -and $_ -ne $Upn }) | ForEach-Object { [PSCustomObject]@{ 'User Principal Name' = $_; 'Is Deleted' = 'False' } })
            m365AppDetail    = @(if (-not $EmailOnly) { [PSCustomObject]@{ 'User Principal Name' = $Upn; 'Word (Web)' = 'Yes'; 'Outlook (Web)' = 'Yes' } })
            emailActivity    = @([PSCustomObject]@{ 'User Principal Name' = $Upn; 'Send Count' = '8'; 'Receive Count' = '12'; 'Read Count' = '0' })
            mailboxUsage     = @(if (-not $NoMailboxSize) { [PSCustomObject]@{ 'User Principal Name' = $Upn; 'Storage Used (Byte)' = '1073741824'; 'Item Count' = '100' } })
            # -UsageReport: the whole oneDriveUsage report (several accounts' rows) instead of this seat's one row.
            oneDriveUsage    = @(if ($UsageReport) { $UsageReport } elseif ($UsageRow) { $UsageRow })
        }
        $lookups = Build-ReportLookups -Reports $reports 6> $null
        $lookups.Activations = @{}
        # Audit finding 36: a complete activation report without a row for this account, a measured No for shared computer activation.
        $lookups.ActivationsFeed = @{ HasSharedColumn = $true; NamelessRows = 0; AllJoined = $true }
        # Every held licence has its Teams plans switched off: with Teams entitled, 090's no-Teams swap claims the suite first.
        $offMap = @{}
        foreach ($held in @($Skus -split ';' | Where-Object { $_ })) { $offMap[$held] = [System.Collections.Generic.HashSet[string]]::new([string[]]@('TEAMS1', 'TEAMS_EXPLORATORY', 'MCOSTANDARD'), [StringComparer]::OrdinalIgnoreCase) }
        $inv = @{
            LkpUserObj = @{ $Upn = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true } }
            UserLicenseMap = @{ $Upn = $Skus }; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $Upn = $offMap }
            LkpSignIn = @{ $Upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-2).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $Upn = 'UserMailbox' }; LkpLitigationHold = @{}; LkpArchiveStatus = @{ $Upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $ctx = Build-UserContext -UPN $Upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:fitSkuData -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        if ($MdoScoped) { $ctx.MdoPolicyCoverage = 'SafeLinks-Custom'; $ctx.MdoCoverageNonBuiltIn = $true }
        if ($CaScoped) { $ctx.CaPolicies = 'Require MFA'; $ctx.MatchedScopedCaPolicy = $true }
        if ($Devices -gt 0) { $ctx.ManagedDeviceCount = $Devices }
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $SkuData
            AvailableData = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; BusinessFamilyProvisioned = 0; TenantFamily = 'Enterprise'
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $Upn = $offMap }; CaDataLoaded = $true; ExoConnected = $true; ExoDataPopulated = $true
            ManagedDevicesLoaded = $true; Lookups = @{ Activations = @{} }
            # A completed DLP read with no policy: unread, a suite or Plan 2 downgrade is held (Get-LoaExchangeDlpGate).
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}; SensitivityLabelsLoaded = $false; RetentionPoliciesLoaded = $false }
        }
        if ($TenantExtra) { foreach ($key in $TenantExtra.Keys) { $tenant[$key] = $TenantExtra[$key] } }
        $run = switch ($Route) {
            '190'  { @($script:fitScenarios | Where-Object { $_.Priority -eq 190 }) }
            '255'  { @($script:fitScenarios | Where-Object { $_.Priority -eq 255 }) }
            'Both' { @($script:fitScenarios | Where-Object { $_.Priority -in 190, 255 }) }
            'All'  { $script:fitScenarios }
            default { throw "Unknown route '$Route'" }
        }
        if (@($run).Count -eq 0) { throw "Route '$Route' selected no scenario" }
        $recs = @(Invoke-Scenarios -Scenarios $run -Context $ctx -TenantContext $tenant) + @($ExtraRecs)
        $row = Build-UserRow -Context $ctx -Recommendations ([Recommendation[]]$recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$recs)) -SkuInventoryData $inv
        @{ Ctx = $ctx; Tenant = $tenant; Recs = $recs; Row = $row; Card = @($recs | Where-Object { $_.Tag -eq $script:fitTag }) }
    }

    # The Intune app-protection evidence for the seat's account, as EntraCollection's collector shapes it.
    function script:New-FitIntuneEvidence {
        param([Parameter(Mandatory)][string]$Shape)
        $ci = [StringComparer]::OrdinalIgnoreCase
        $ev = @{
            Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; UnreadSources = [string[]]@()
            PolicyCount = 1; TypeCounts = @{}; UnsupportedTypes = [string[]]@(); ScopeComplete = $true
            AllUsersPolicyExclusions = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
            CoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            PossiblyCoveredUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            UnresolvedUpns = [System.Collections.Generic.HashSet[string]]::new($ci)
            UnresolvedAllExcept = [System.Collections.Generic.List[System.Collections.Generic.HashSet[string]]]::new()
            RegistrationsRead = $true
        }
        switch ($Shape) {
            'Absent'       { $ev.PolicyCount = 0 }
            'NotCovered'   { $ev.PolicyCount = 2; [void]$ev.CoveredUpns.Add('someone.else@contoso.com') }
            'Possible'     { [void]$ev.PossiblyCoveredUpns.Add($script:fitUpn) }
            'Unresolved'   { $ev.ScopeComplete = $false; $ev.UnresolvedAllExcept.Add([System.Collections.Generic.HashSet[string]]::new($ci)) }
            'Covered'      { [void]$ev.CoveredUpns.Add($script:fitUpn) }
            'UnknownScope' { $ev.Complete = $false; $ev.FailureReason = 'MissingScope'; $ev.PolicyCount = 0; $ev.ScopeComplete = $false; $ev.UnreadSources = [string[]]@('managedAppPolicies', 'windowsManagedAppProtections') }
            'UnknownOther' { $ev.Complete = $false; $ev.FailureReason = 'PagingFailure'; $ev.PolicyCount = 3; $ev.ScopeComplete = $false; $ev.UnreadSources = [string[]]@('managedAppPolicies') }
            default        { throw "Unknown evidence shape '$Shape'" }
        }
        $ev
    }

    function script:Assert-FitBooked {
        param($Seat, [decimal]$Expected, [string]$Sku = 'ENTERPRISEPACK', [switch]$Disclosed)
        $Seat.Card.Count | Should -Be 1 -Because 'the delta is offered once'
        $card = $Seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be $Expected
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Medium'
        @($card.Metadata['FlaggedSkus']) | Should -Be @($Sku)
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -BeFalse
        $card.Metadata.ContainsKey('OneDriveFitBlockedSku') | Should -BeFalse
        $card.Text | Should -Match 'Potential (annual )?savings: '
        $card.Text | Should -Not -BeLike "*$script:fitExcess*"
        if ($Disclosed) {
            $card.Text | Should -BeLike "* $script:fitUnverified *Potential*" -Because 'the disclosure is its own sentence ahead of the money sentence'
        } else {
            $card.Text | Should -Not -BeLike "*$script:fitUnverified*"
            $card.Text | Should -Not -Match 'OneDrive storage|stored OneDrive' -Because 'a measured drive that fits adds nothing to the card'
        }
    }

    function script:Assert-FitBlocked {
        param($Seat, [string]$Sentence, [string]$Sku = 'ENTERPRISEPACK')
        $Seat.Card.Count | Should -Be 1 -Because 'one visible card across the overlapping routes'
        $card = $Seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Tier | Should -Be 2
        $card.Confidence | Should -BeExactly 'Review'
        $card.Metadata['RemediationIneligible'] | Should -BeTrue
        $card.Metadata['OneDriveFitBlockedSku'] | Should -BeExactly $Sku
        $card.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card the evidence zeroes claims no licence'
        $card.Text | Should -Not -Match 'Potential (annual )?savings|Annual cost:|/yr\)?\.' -Because 'a blocked card prints no figure'
        $card.Text.EndsWith(" $Sentence") | Should -BeTrue -Because "the card closes on the storage sentence: $($card.Text)"
        $other = if ($Sentence -eq $script:fitExcess) { $script:fitUnverified } else { $script:fitExcess }
        $card.Text | Should -Not -BeLike "*$other*"
    }

    function script:Assert-FitRowSavings {
        param($Seat, [decimal]$Expected)
        $Seat.Row.PSObject.Properties['Estimated Annual Savings (EUR)'] | Should -Not -BeNullOrEmpty
        $Seat.Row.'Estimated Annual Savings (EUR)' | Should -BeOfType ([decimal])
        $Seat.Row.'Estimated Annual Savings (EUR)' | Should -Be $Expected
    }

    function script:New-FitRec {
        param([string]$Tag, [decimal]$Savings, [int]$Priority = 40)
        $rec = [Recommendation]::new()
        $rec.Tag = $Tag; $rec.Category = 'Synthetic'; $rec.Text = "$Tag synthetic card."; $rec.Savings = $Savings; $rec.Tier = 2; $rec.Priority = $Priority; $rec.Confidence = 'Review'
        $rec
    }

    function script:Get-FitMemberships {
        param([object[]]$Rows, [string]$Upn)
        $folder = Join-Path $TestDrive "run-$([guid]::NewGuid().ToString('N'))"
        New-Item -ItemType Directory -Path $folder -Force | Out-Null
        $csv = Export-LicenseOptimizationCsv -Rows $Rows -OutputFolder $folder -Timestamp '20261203_000000' 6> $null
        $imported = @(Import-Csv -LiteralPath $csv -Encoding UTF8)
        $plan = Build-RemediationPlan -UserRows $imported -ActionData $script:fitActions -Config $script:fitConfig
        $packages = @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane))
        @{
            Imported = $imported
            Actions  = @($packages | Where-Object { @($_.Users | Where-Object { $_.UPN -eq $Upn }).Count -gt 0 } | ForEach-Object { $_.Action })
        }
    }

    # A catalogue copy whose capability profiles can be edited without touching the shared one.
    function script:New-FitCatalogue {
        param([hashtable]$OneDriveLabels)
        $copy = @{}; foreach ($key in $script:fitSkuData.Keys) { $copy[$key] = $script:fitSkuData[$key] }
        $profiles = @{}; foreach ($key in $script:fitSkuData.PlanCapabilities.Keys) { $profiles[$key] = $script:fitSkuData.PlanCapabilities[$key] }
        foreach ($sku in $OneDriveLabels.Keys) {
            $own = @{}; foreach ($key in $profiles[$sku].Keys) { $own[$key] = $profiles[$sku][$key] }
            $own['OneDriveStorage'] = $OneDriveLabels[$sku]
            $profiles[$sku] = $own
        }
        $copy['PlanCapabilities'] = $profiles
        $copy
    }
}

Describe 'Finding 27 -- the catalogue and the plan figure' {
    It 'the plan figure is 226.56 at the loaded prices, and the no-Teams pair has its own positive figure' {
        $script:fitBooked | Should -BeOfType ([decimal])
        $script:fitBooked | Should -Be 226.56d
        $script:fitBookedNoTeams | Should -BeOfType ([decimal])
        $script:fitBookedNoTeams | Should -BeGreaterThan 0d
        $script:fitBookedNoTeams | Should -Not -Be $script:fitBooked
    }

    It 'both Office 365 E1 targets supply exactly 1 TB (<_>)' -ForEach @('STANDARDPACK', 'Office_365_E1_(no_Teams)') {
        $supplier = Get-LoaOneDriveSupplier -SkuList @($_) -SkuData $script:fitSkuData
        $supplier.State | Should -BeExactly 'Entitled'
        $supplier.CapacityBytes | Should -Be $script:fitOneTb
        $supplier.CapacityIsFloor | Should -BeFalse
    }
}

Describe 'Finding 27 -- Get-LoaOneDriveFitAfterSwap' {
    BeforeAll {
        function script:Get-FitUnit {
            param($Bytes, $Row = @{ 'Storage Used (Byte)' = 'x'; 'File Count' = '1' }, [string[]]$Pool = @('ENTERPRISEPACK'), [string]$Target = 'STANDARDPACK', [hashtable]$Tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:fitSkuData })
            $ctx = [UserContext]::new(); $ctx.UPN = $script:fitUpn; $ctx.ODUsage = $Row; $ctx.ODUsedBytes = $Bytes
            Get-LoaOneDriveFitAfterSwap -Ctx $ctx -Tenant $Tenant -SurvivorPool $Pool -RemovedSku 'ENTERPRISEPACK' -TargetSku $Target
        }
    }

    It 'bytes <Bytes> read <Outcome>' -ForEach @(
        @{ Bytes = [long]0; Outcome = 'Fits'; Excess = $false }
        @{ Bytes = [long]1099511627775; Outcome = 'Fits'; Excess = $false }
        @{ Bytes = [long]1099511627776; Outcome = 'Fits'; Excess = $false }
        @{ Bytes = [long]1099511627777; Outcome = 'Blocked'; Excess = $true }
        @{ Bytes = [long]2199023255552; Outcome = 'Blocked'; Excess = $true }
    ) {
        $fit = Get-FitUnit -Bytes $Bytes
        $fit.Outcome | Should -BeExactly $Outcome
        $fit.ExcessMeasured | Should -Be $Excess
        $fit.Sentence | Should -BeExactly $(if ($Excess) { $script:fitExcess } else { '' })
    }

    It 'the two sentences are the owner-approved ones, in ASCII' {
        (Get-FitUnit -Bytes $null -Row $null).Sentence | Should -BeExactly 'OneDrive storage could not be verified for this account.'
        (Get-FitUnit -Bytes $null -Row @{ 'Storage Used (Byte)' = '' }).Sentence | Should -BeExactly 'OneDrive storage could not be verified for this account.'
        (Get-FitUnit -Bytes ([long]2199023255552)).Sentence | Should -BeExactly "This account's stored OneDrive data exceeds E1's standard 1 TB allowance; verify that sufficient OneDrive capacity will remain before downgrading."
        (Get-FitUnit -Bytes ([long]2199023255552)).Sentence | Should -Not -Match '[^\x20-\x7E]'
    }

    It 'no measurement keeps the booking open: <Name>' -ForEach @(
        @{ Name = 'no usage row'; Row = $null }
        @{ Name = 'a row without the bytes column (dictionary)'; Row = @{ 'File Count' = '5' } }
        @{ Name = 'a row without the bytes column (object)'; Row = [PSCustomObject]@{ 'File Count' = '5' } }
    ) {
        $fit = Get-FitUnit -Bytes $null -Row $Row
        $fit.Outcome | Should -BeExactly 'Unverified'
        $fit.Sentence | Should -BeExactly $script:fitUnverified
        $fit.ExcessMeasured | Should -BeFalse
    }

    It 'the bytes column with an unreadable value for this account is Blocked with the first sentence (<Name>)' -ForEach @(
        @{ Name = 'dictionary'; Row = @{ 'Storage Used (Byte)' = ''; 'File Count' = '0' } }
        @{ Name = 'object'; Row = [PSCustomObject]@{ 'Storage Used (Byte)' = 'n/a'; 'File Count' = '0' } }
    ) {
        $fit = Get-FitUnit -Bytes $null -Row $Row
        $fit.Outcome | Should -BeExactly 'Blocked'
        $fit.Sentence | Should -BeExactly $script:fitUnverified
        $fit.ExcessMeasured | Should -BeFalse
    }

    It 'a null context reads Unverified and never throws' {
        $fit = Get-LoaOneDriveFitAfterSwap -Ctx $null -Tenant $null -SurvivorPool $null -RemovedSku $null -TargetSku $null
        $fit.Outcome | Should -BeExactly 'Unverified'
    }

    It 'overlapping allowances are never added up: a kept 1 TB licence beside the 1 TB target does not hold 1 TB + 1 byte' {
        $fit = Get-FitUnit -Bytes ([long]1099511627777) -Pool @('ENTERPRISEPACK', 'SPE_E3')
        $fit.Outcome | Should -BeExactly 'Blocked'
        $fit.CapacityBytes | Should -Be $script:fitOneTb
        (Get-FitUnit -Bytes $script:fitOneTb -Pool @('ENTERPRISEPACK', 'SPE_E3')).Outcome | Should -BeExactly 'Fits' -Because 'control: the same pool holds exactly 1 TB'
    }

    It 'the removed suite never counts as its own keeper, however often it is listed' {
        $small = New-FitCatalogue -OneDriveLabels @{ STANDARDPACK = '2GB' }
        $fit = Get-FitUnit -Bytes ([long]53687091200) -Pool @('ENTERPRISEPACK', 'ENTERPRISEPACK') -Tenant @{ SkuData = $small }
        $fit.Outcome | Should -BeExactly 'Blocked'
        $fit.Sentence | Should -BeExactly $script:fitUnverified -Because 'the second sentence needs measured bytes above 1 TB'
    }

    It 'a licence that stays and holds the data keeps the booking where the target alone could not (synthetic catalogue)' {
        $small = New-FitCatalogue -OneDriveLabels @{ STANDARDPACK = '2GB' }
        $fit = Get-FitUnit -Bytes ([long]53687091200) -Pool @('ENTERPRISEPACK', 'SPE_E3') -Tenant @{ SkuData = $small }
        $fit.Outcome | Should -BeExactly 'Fits'
        $fit.SupplierSku | Should -BeExactly 'SPE_E3'
        $fit.CapacityBytes | Should -Be $script:fitOneTb
    }

    It 'a target whose allowance is not stated cannot justify the booking; a measured zero needs none' {
        $unstated = New-FitCatalogue -OneDriveLabels @{ STANDARDPACK = '5TB' }
        (Get-FitUnit -Bytes ([long]1000) -Tenant @{ SkuData = $unstated }).Outcome | Should -BeExactly 'Blocked'
        (Get-FitUnit -Bytes ([long]1000) -Tenant @{ SkuData = $null }).Outcome | Should -BeExactly 'Blocked'
        (Get-FitUnit -Bytes ([long]0) -Tenant @{ SkuData = $null }).Outcome | Should -BeExactly 'Fits'
    }

    It 'the target is a new assignment: the user''s flat switched-off SharePoint plans do not take its allowance away' {
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:fitSkuData; UserDisabledPlansMap = @{ $script:fitUpn = @('SHAREPOINTSTANDARD', 'SHAREPOINTENTERPRISE') } }
        (Get-FitUnit -Bytes ([long]1000) -Tenant $tenant).Outcome | Should -BeExactly 'Fits'
    }

    It 'a kept licence whose SharePoint plan is switched off supplies nothing (synthetic catalogue)' {
        $small = New-FitCatalogue -OneDriveLabels @{ STANDARDPACK = '2GB' }
        $off = @{ SPE_E3 = [System.Collections.Generic.HashSet[string]]::new([string[]]@('SHAREPOINTENTERPRISE', 'SHAREPOINTSTANDARD')) }
        $tenant = @{ AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $small; UserLicenseOffTokensMap = @{ $script:fitUpn = $off } }
        (Get-FitUnit -Bytes ([long]53687091200) -Pool @('ENTERPRISEPACK', 'SPE_E3') -Tenant $tenant).Outcome | Should -BeExactly 'Blocked'
    }
}

Describe 'Finding 27 -- the boundary through the real scenarios (Office 365 E3 to Office 365 E1)' {
    It 'route <Route>, <Bytes> bytes stored: <Outcome>' -ForEach @(
        foreach ($route in '190', '255', 'Both', 'All') {
            @{ Route = $route; Bytes = '0'; Outcome = 'booked' }
            @{ Route = $route; Bytes = '1099511627775'; Outcome = 'booked' }
            @{ Route = $route; Bytes = '1099511627776'; Outcome = 'booked' }
            @{ Route = $route; Bytes = '1099511627777'; Outcome = 'blocked' }
            @{ Route = $route; Bytes = '2199023255552'; Outcome = 'blocked' }
        }
    ) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes $Bytes -Files '100')
        $seat.Ctx.ODUsedBytes | Should -Be ([long]$Bytes)
        if ($Outcome -eq 'booked') { Assert-FitBooked -Seat $seat -Expected $script:fitBooked }
        else { Assert-FitBlocked -Seat $seat -Sentence $script:fitExcess }
        if ($Route -ne 'All') { Assert-FitRowSavings -Seat $seat -Expected $(if ($Outcome -eq 'booked') { $script:fitBooked } else { 0d }) }
    }

    It 'the table above is not empty and covers both outcomes on every route' {
        $measured = foreach ($route in '190', '255', 'Both') {
            (Invoke-FitSeat -Route $route -UsageRow (New-FitUsageRow -Bytes '1099511627776' -Files '1')).Card[0].Savings
            (Invoke-FitSeat -Route $route -UsageRow (New-FitUsageRow -Bytes '1099511627777' -Files '1')).Card[0].Savings
        }
        @($measured) | Should -Be @($script:fitBooked, 0d, $script:fitBooked, 0d, $script:fitBooked, 0d)
    }

    It 'on the whole scenario set a blocked seat shows one E3 to E1 card, no Exchange-only card, and books nothing on the row' {
        $seat = Invoke-FitSeat -Route 'All' -UsageRow (New-FitUsageRow -Bytes '2199023255552' -Files '100')
        Assert-FitBlocked -Seat $seat -Sentence $script:fitExcess
        @($seat.Recs | Where-Object { $_.Tag -eq 'EXO_ONLY_DOWNGRADE' }).Count | Should -Be 0
        Assert-FitRowSavings -Seat $seat -Expected 0d
        $seat.Row.'Remediation Ineligible Tags' | Should -Match '(^|;)\s*E3_TO_E1\s*(;|$)'
    }

    It 'the no-Teams source and target through 255: <Bytes> bytes are <Outcome>' -ForEach @(
        @{ Bytes = '0'; Outcome = 'booked' }
        @{ Bytes = '1099511627775'; Outcome = 'booked' }
        @{ Bytes = '1099511627776'; Outcome = 'booked' }
        @{ Bytes = '1099511627777'; Outcome = 'blocked' }
        @{ Bytes = '2199023255552'; Outcome = 'blocked' }
    ) {
        $seat = Invoke-FitSeat -Skus 'Office_365_E3_(no_Teams)' -Route 'Both' -UsageRow (New-FitUsageRow -Bytes $Bytes -Files '100')
        if ($Outcome -eq 'booked') {
            Assert-FitBooked -Seat $seat -Expected $script:fitBookedNoTeams -Sku 'Office_365_E3_(no_Teams)'
            $seat.Card[0].Text | Should -Match ([regex]::Escape((Resolve-SkuFriendlyName 'Office_365_E1_(no_Teams)')))
        } else { Assert-FitBlocked -Seat $seat -Sentence $script:fitExcess -Sku 'Office_365_E3_(no_Teams)' }
    }
}

Describe 'Finding 27 -- what the usage row does and does not measure' {
    It 'route <Route>: valid bytes with an unreadable file count decide on the bytes alone (<Bytes>)' -ForEach @(
        foreach ($route in '190', '255') {
            @{ Route = $route; Bytes = '0'; Files = ''; Outcome = 'booked' }
            @{ Route = $route; Bytes = '0'; Files = 'n/a'; Outcome = 'booked' }
            @{ Route = $route; Bytes = '53687091200'; Files = $null; Outcome = 'booked' }
            @{ Route = $route; Bytes = '2199023255552'; Files = ''; Outcome = 'blocked' }
        }
    ) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes $Bytes -Files $Files)
        $seat.Ctx.ODFileCount | Should -BeNullOrEmpty
        if ($Outcome -eq 'booked') { Assert-FitBooked -Seat $seat -Expected $script:fitBooked } else { Assert-FitBlocked -Seat $seat -Sentence $script:fitExcess }
    }

    It 'route <Route>: no usage row keeps the saving and says storage could not be verified' -ForEach @(@{ Route = '190' }, @{ Route = '255' }, @{ Route = 'Both' }, @{ Route = 'All' }) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow $null
        $seat.Ctx.ODUsage | Should -BeNullOrEmpty
        Assert-FitBooked -Seat $seat -Expected $script:fitBooked -Disclosed
    }

    It 'route <Route>: a report without the size column, with files, keeps the saving and discloses' -ForEach @(@{ Route = '190' }, @{ Route = '255' }, @{ Route = 'Both' }) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes $null -Files '5')
        $seat.Ctx.ODFileCount | Should -Be 5
        Assert-FitBooked -Seat $seat -Expected $script:fitBooked -Disclosed
    }

    It 'route <Route>: the size column with a <Name> value books nothing and uses the first sentence' -ForEach @(
        foreach ($route in '190', '255', 'Both', 'All') {
            @{ Route = $route; Name = 'blank'; Bytes = '' }
            @{ Route = $route; Name = 'malformed'; Bytes = 'n/a' }
            @{ Route = $route; Name = 'signed'; Bytes = '-1' }
            @{ Route = $route; Name = 'grouped'; Bytes = '1,024' }
        }
    ) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes $Bytes -Files '0')
        $seat.Ctx.ODUsedBytes | Should -BeNullOrEmpty
        Assert-FitBlocked -Seat $seat -Sentence $script:fitUnverified
    }

    It 'a second account in the same report is decided on its own bytes' {
        # ONE usage report holding three accounts' rows, in both orders: each seat is decided on the row that carries its own name.
        $second = 'second@contoso.com'; $third = 'third@contoso.com'
        $report = @(
            (New-FitUsageRow -Bytes '' -Files '0')
            (New-FitUsageRow -Bytes '1099511627776' -Files '3' -Upn $second)
            (New-FitUsageRow -Bytes '2199023255552' -Files '7' -Upn $third)
        )
        foreach ($order in @(0, 1, 2), @(2, 1, 0)) {
            $rows = @($order | ForEach-Object { $report[$_] })
            $rows.Count | Should -Be 3
            $a = Invoke-FitSeat -Route 'Both' -UsageReport $rows
            $b = Invoke-FitSeat -Route 'Both' -Upn $second -UsageReport $rows
            $c = Invoke-FitSeat -Route 'Both' -Upn $third -UsageReport $rows
            $a.Ctx.ODUsedBytes | Should -BeNullOrEmpty
            $b.Ctx.ODUsedBytes | Should -Be 1099511627776
            $c.Ctx.ODUsedBytes | Should -Be 2199023255552
            Assert-FitBlocked -Seat $a -Sentence $script:fitUnverified
            Assert-FitBooked -Seat $b -Expected $script:fitBooked
            Assert-FitBlocked -Seat $c -Sentence $script:fitExcess
        }
    }
}

Describe 'Finding 27 -- a licence that stays, and allowances that overlap' {
    It 'route 255: a kept licence that holds the data keeps the booking where the target alone could not (synthetic catalogue)' {
        $small = New-FitCatalogue -OneDriveLabels @{ STANDARDPACK = '2GB' }
        $alone = Invoke-FitSeat -Route '255' -SkuData $small -UsageRow (New-FitUsageRow -Bytes '53687091200' -Files '9')
        Assert-FitBlocked -Seat $alone -Sentence $script:fitUnverified
        $kept = Invoke-FitSeat -Route '255' -Skus 'ENTERPRISEPACK;SPE_E3' -SkuData $small -UsageRow (New-FitUsageRow -Bytes '53687091200' -Files '9')
        $kept.Card.Count | Should -Be 1
        $kept.Card[0].Savings | Should -BeGreaterThan 0d
        $kept.Card[0].Text | Should -Not -Match 'OneDrive storage could not|stored OneDrive'
    }

    It 'route <Route>: a kept 1 TB licence beside the 1 TB target is not 2 TB' -ForEach @(@{ Route = '190' }, @{ Route = '255' }) {
        $over = Invoke-FitSeat -Route $Route -Skus 'ENTERPRISEPACK;SPE_E3' -UsageRow (New-FitUsageRow -Bytes '1099511627777' -Files '9')
        Assert-FitBlocked -Seat $over -Sentence $script:fitExcess
        $at = Invoke-FitSeat -Route $Route -Skus 'ENTERPRISEPACK;SPE_E3' -UsageRow (New-FitUsageRow -Bytes '1099511627776' -Files '9')
        $at.Card.Count | Should -Be 1
        $at.Card[0].Savings | Should -BeGreaterThan 0d -Because 'control: the same stack books at exactly 1 TB'
    }
}

Describe 'Finding 27 -- the other legs and the other routes' {
    It 'a booked Exchange-only route is still offered beside a HEDGED E3 to E1 card: 256 stands down on the storage marker only' {
        $prior = @{ 'E3_TO_E1' = @((New-FitRec -Tag 'E3_TO_E1' -Savings 0 -Priority 255)) }
        $defs = @($script:fitScenarios | Where-Object { $_.Priority -eq 256 })
        $defs.Count | Should -Be 1
        $seat = Invoke-FitSeat -EmailOnly -Route 'All' -UsageRow (New-FitUsageRow -Bytes '0' -Files '0')
        $plain = & $defs[0].Evaluate $seat.Ctx $prior $seat.Tenant
        @($plain | Where-Object { $_ }).Count | Should -Be 1 -Because 'control: a zeroed E3 to E1 card without the marker leaves 256 live'
        $marked = New-FitRec -Tag 'E3_TO_E1' -Savings 0 -Priority 255
        $marked.Metadata['OneDriveFitBlockedSku'] = 'ENTERPRISEPACK'
        $blocked = & $defs[0].Evaluate $seat.Ctx @{ 'E3_TO_E1' = @($marked) } $seat.Tenant
        @($blocked | Where-Object { $_ }).Count | Should -Be 0
        $elsewhere = New-FitRec -Tag 'E3_TO_E1' -Savings 0 -Priority 255
        $elsewhere.Metadata['OneDriveFitBlockedSku'] = 'SPE_E3'
        $live = & $defs[0].Evaluate $seat.Ctx @{ 'E3_TO_E1' = @($elsewhere) } $seat.Tenant
        @($live | Where-Object { $_ }).Count | Should -Be 1 -Because 'the marker names another suite'
    }

    It 'the other legs of 190 are untouched by the stored data: Apps for enterprise beside Office 365 E3 reads the same with 0 bytes and with 2 TB' {
        $tags = { param($seat) @($seat.Recs | Where-Object { $_.Tag -ne $script:fitTag } | ForEach-Object { "$($_.Tag)|$($_.Savings)|$($_.Confidence)|$($_.Text)" }) }
        $small = @{ TenantFamily = 'Mixed'; E1ToBasicEligible = $true; E3ToBpEligible = $true; AppsEntToBizEligible = $true; CombinedArbitrageSeats = 10; BusinessFamilyProvisioned = 5 }
        $fits = Invoke-FitSeat -Route '190' -Skus 'ENTERPRISEPACK;OFFICESUBSCRIPTION' -TenantExtra $small -UsageRow (New-FitUsageRow -Bytes '0' -Files '0')
        $over = Invoke-FitSeat -Route '190' -Skus 'ENTERPRISEPACK;OFFICESUBSCRIPTION' -TenantExtra $small -UsageRow (New-FitUsageRow -Bytes '2199023255552' -Files '9')
        @(& $tags $fits).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: another leg of 190 fires on this seat'
        (& $tags $over) | Should -Be (& $tags $fits)
        $over.Card.Count | Should -Be 1
    }
}

Describe 'Finding 27 -- the never-activated card beside a held-back downgrade' {
    # 271 defers its closing to a card that BOOKED a target. A storage-blocked E3 to E1 card books nothing, and the generic closing would name
    # Office 365 E1 and Business Basic beside it with no word of the stored data (found by the seat sweep's downstream warning).
    It 'on the whole scenario set, <Name>: the closing defers to the card and names no candidate' -ForEach @(
        @{ Name = '2 TB stored'; Bytes = '2199023255552' }
        @{ Name = 'a blank size'; Bytes = '' }
        @{ Name = 'a measured zero (the booked control)'; Bytes = '0' }
    ) {
        $seat = Invoke-FitSeat -Route 'All' -UsageRow (New-FitUsageRow -Bytes $Bytes -Files '9')
        $never = @($seat.Recs | Where-Object { $_.Tag -eq 'NEVER_ACTIVATED' })
        $never.Count | Should -Be 1 -Because 'non-vacuity: the seat raises the never-activated card'
        $never[0].Text | Should -Match 'A specific right-size target for this user is assessed separately'
        $never[0].Text | Should -Not -Match 'Right-size candidates|Office 365 E1|Business Basic'
    }

    It 'a zeroed E3 to E1 card without the storage marker keeps the generic list, a marked one does not' {
        $defs = @($script:fitScenarios | Where-Object { $_.Priority -eq 271 })
        $defs.Count | Should -Be 1
        $seat = Invoke-FitSeat -Route 'All' -UsageRow (New-FitUsageRow -Bytes '0' -Files '0')
        $plain = New-FitRec -Tag 'E3_TO_E1' -Savings 0 -Priority 255
        $open = & $defs[0].Evaluate $seat.Ctx @{ 'E3_TO_E1' = @($plain) } $seat.Tenant
        $open.Text | Should -Match 'Right-size candidates' -Because 'a card zeroed for another reason is not the storage case'
        $marked = New-FitRec -Tag 'E3_TO_E1' -Savings 0 -Priority 255
        $marked.Metadata['OneDriveFitBlockedSku'] = 'ENTERPRISEPACK'
        $held = & $defs[0].Evaluate $seat.Ctx @{ 'E3_TO_E1' = @($marked) } $seat.Tenant
        $held.Text | Should -Match 'A specific right-size target for this user is assessed separately'
        $held.Text | Should -Not -Match 'Right-size candidates'
    }
}

Describe 'Finding 27 -- a card that already books nothing names the open storage condition' {
    It 'route <Route>: with the mailbox unread, <Name>' -ForEach @(
        foreach ($route in '190', '255') {
            @{ Route = $route; Name = 'a blank size is marked and closes the card on the first sentence'; Bytes = ''; Marked = $true; Sentence = 'unverified' }
            @{ Route = $route; Name = '2 TB is marked and closes the card on the second sentence'; Bytes = '2199023255552'; Marked = $true; Sentence = 'excess' }
            @{ Route = $route; Name = 'no usage row adds the first sentence and no marker'; Bytes = $null; Marked = $false; Sentence = 'unverified' }
            @{ Route = $route; Name = 'a measured zero adds nothing'; Bytes = '0'; Marked = $false; Sentence = '' }
        }
    ) {
        $row = if ($null -eq $Bytes) { $null } else { New-FitUsageRow -Bytes $Bytes -Files '0' }
        $seat = Invoke-FitSeat -Route $Route -UsageRow $row -TenantExtra @{ ExoConnected = $false; ExoDataPopulated = $false }
        $seat.Card.Count | Should -Be 1
        $card = $seat.Card[0]
        $card.Savings | Should -BeOfType ([decimal])
        $card.Savings | Should -Be 0
        $card.Confidence | Should -BeExactly 'Review'
        $card.Text | Should -Match 'Hold and archive state could not be verified this run' -Because 'this is the arm that books nothing on its own'
        $card.Metadata.ContainsKey('RemediationIneligible') | Should -Be $Marked
        $card.Metadata.ContainsKey('OneDriveFitBlockedSku') | Should -Be $Marked
        $expected = @{ unverified = $script:fitUnverified; excess = $script:fitExcess; '' = '' }[$Sentence]
        if ($expected) { $card.Text.EndsWith(" $expected") | Should -BeTrue -Because $card.Text }
        else { $card.Text | Should -Not -Match 'OneDrive storage could not|stored OneDrive' }
    }
}

Describe 'Finding 27 -- a storage-blocked card quotes no saving figure on any arm, and no netting against one' {
    It 'route <Route>, <Skus>, <Arm> arm, in Defender for Office 365 scope with no other provider: no figure and no "netted out"' -ForEach @(
        foreach ($arm in 'booked', 'mailbox unread', 'mailbox size unread') {
            if ($arm -ne 'mailbox size unread') { @{ Route = '190'; Skus = 'ENTERPRISEPACK'; Arm = $arm; Euros = 2 } }   # 190 prices only a measured mailbox
            @{ Route = '255'; Skus = 'ENTERPRISEPACK'; Arm = $arm; Euros = 1 }
            @{ Route = '255'; Skus = 'SPE_E3'; Arm = $arm; Euros = 1 }
        }
    ) {
        $shape = @{ Route = $Route; Skus = $Skus; MdoScoped = $true; CaScoped = ($Skus -eq 'SPE_E3') }
        if ($Arm -eq 'mailbox unread') { $shape.TenantExtra = @{ ExoConnected = $false; ExoDataPopulated = $false } }
        if ($Arm -eq 'mailbox size unread') { $shape.NoMailboxSize = $true }
        $marker = @{ 'booked' = 'Potential (annual )?savings: '; 'mailbox unread' = 'Hold and archive state could not be verified this run'; 'mailbox size unread' = 'If mailbox size is confirmed under 50 GB' }[$Arm]
        # The control: the same seat with an empty drive reaches the arm and quotes its figure, netted.
        $fits = Invoke-FitSeat @shape -UsageRow (New-FitUsageRow -Bytes '0' -Files '0')
        $fits.Card.Count | Should -Be 1
        $fits.Card[0].Text | Should -Match $marker -Because "non-vacuity, the seat reaches the $Arm arm: $($fits.Card[0].Text)"
        $fits.Card[0].Text | Should -Match 'netted out of the savings figure' -Because 'non-vacuity: the seat is in scope and the add-on is netted'
        $fits.Card[0].Text | Should -Match '/yr|Potential annual savings: '
        foreach ($bytes in '2199023255552', '') {
            $seat = Invoke-FitSeat @shape -UsageRow (New-FitUsageRow -Bytes $bytes -Files '0')
            Assert-FitBlocked -Seat $seat -Sentence $(if ($bytes) { $script:fitExcess } else { $script:fitUnverified }) -Sku $Skus
            $text = $seat.Card[0].Text
            if ($Arm -ne 'booked') { $text | Should -Match $marker }
            $text | Should -Not -Match 'netted out|savings figure|free approximately|freeing approximately|/yr' -Because $text
            $text | Should -Match 'would be needed to keep that' -Because 'the dependency is still named'
            @([regex]::Matches($text, [string][char]0x20AC)).Count | Should -Be $Euros -Because "only the licence price(s) carry an amount: $text"
        }
    }

    # The Microsoft 365 E3 card also folds in what Intune app protection reaches the account. Every kind the leg can take, on the three device
    # states, with the fitting seat as the control that proves the kind was reached. Euros counts the amounts on the BLOCKED card: the held
    # licence's price, plus the Intune Plan 1 price where the sentence states what keeping Intune takes.
    It 'route 255, Microsoft 365 E3 blocked, Intune <Name>: no figure and nothing "netted out"' -ForEach @(
        @{ Name = 'no policy'; Evidence = 'Absent'; Devices = 0; Unloaded = $false; Control = 'no Intune app protection or app configuration policy'; Euros = 1 }
        @{ Name = 'not assigned'; Evidence = 'NotCovered'; Devices = 0; Unloaded = $false; Control = 'none is assigned to this account'; Euros = 1 }
        @{ Name = 'possibly assigned'; Evidence = 'Possible'; Devices = 0; Unloaded = $false; Control = 'could not be determined'; Euros = 1 }
        @{ Name = 'reach unread'; Evidence = 'Unresolved'; Devices = 0; Unloaded = $false; Control = 'only partly read'; Euros = 1 }
        @{ Name = 'consent missing'; Evidence = 'UnknownScope'; Devices = 0; Unloaded = $false; Control = 'required permission has not been consented'; Euros = 1 }
        @{ Name = 'read failed'; Evidence = 'UnknownOther'; Devices = 0; Unloaded = $false; Control = 'could not be read completely'; Euros = 1 }
        @{ Name = 'netted, no devices'; Evidence = 'Covered'; Devices = 0; Unloaded = $false; Control = 'netted out of the savings figure\)'; Euros = 2 }
        @{ Name = 'netted, devices enrolled'; Evidence = 'Covered'; Devices = 3; Unloaded = $false; Control = 'netted out of the savings figure\)'; Euros = 2 }
        @{ Name = 'netted, device list unread'; Evidence = 'Covered'; Devices = 0; Unloaded = $true; Control = 'netted out of the savings figure\)'; Euros = 2 }
        @{ Name = 'costing the whole saving'; Evidence = 'Covered'; Devices = 0; Unloaded = $false; Price = '35.00'; Control = 'would cost at least as much'; Euros = 2 }
        @{ Name = 'with no price on file'; Evidence = 'Covered'; Devices = 0; Unloaded = $false; Price = '0'; Control = 'no list price on file'; Euros = 1 }
    ) {
        $saved = $script:fitSkuData.MonthlyPrices['INTUNE_A']
        try {
            if ($null -ne $Price) { $script:fitSkuData.MonthlyPrices['INTUNE_A'] = [decimal]::Parse($Price, [Globalization.CultureInfo]::InvariantCulture) }
            $extra = @{ IntuneAppProtection = (New-FitIntuneEvidence $Evidence) }
            if ($Unloaded) { $extra.ManagedDevicesLoaded = $false }
            $shape = @{ Route = '255'; Skus = 'SPE_E3'; MdoScoped = $true; CaScoped = $true; Devices = $Devices; TenantExtra = $extra }
            $fits = Invoke-FitSeat @shape -UsageRow (New-FitUsageRow -Bytes '0' -Files '0')
            $fits.Card.Count | Should -Be 1
            $fits.Card[0].Text | Should -Match $Control -Because "non-vacuity, the fitting seat reaches this Intune kind: $($fits.Card[0].Text)"
            $seat = Invoke-FitSeat @shape -UsageRow (New-FitUsageRow -Bytes '2199023255552' -Files '9')
            Assert-FitBlocked -Seat $seat -Sentence $script:fitExcess -Sku 'SPE_E3'
            $text = $seat.Card[0].Text
            $text | Should -Match 'Intune' -Because 'the dependency is still named'
            $text | Should -Not -Match 'netted out|savings figure|figure below|free approximately|freeing approximately|/yr|comparison' -Because $text
            @([regex]::Matches($text, [string][char]0x20AC)).Count | Should -Be $Euros -Because $text
        } finally { $script:fitSkuData.MonthlyPrices['INTUNE_A'] = $saved }
    }
}

Describe 'Finding 27 -- the blocked card alone, and beside an independent recommendation, through the remediation plan' {
    It 'route <Route>, <Name>: the card alone enters no downgrade package' -ForEach @(
        foreach ($route in '190', '255') {
            @{ Route = $route; Name = 'over 1 TB'; Bytes = '2199023255552' }
            @{ Route = $route; Name = 'blank bytes'; Bytes = '' }
        }
    ) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes $Bytes -Files '0')
        $seat.Recs.Count | Should -Be 1 -Because 'only the blocked card is in the row'
        $seat.Row.'All Tags' | Should -Match 'E3_TO_E1'
        $seat.Row.'Remediation Ineligible Tags' | Should -BeExactly 'E3_TO_E1'
        $plan = Get-FitMemberships -Rows @($seat.Row) -Upn $script:fitUpn
        $plan.Imported[0].'Remediation Ineligible Tags' | Should -BeExactly 'E3_TO_E1'
        $plan.Imported[0].'Estimated Annual Savings (EUR)' | Should -BeIn @('0', '0.00')
        $plan.Actions | Should -Not -Contain $script:fitAction
        $plan.Actions.Count | Should -Be 0
    }

    It 'route <Route>: the booked card enters the downgrade package (the control)' -ForEach @(@{ Route = '190' }, @{ Route = '255' }) {
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes '1099511627776' -Files '0')
        $seat.Row.'Remediation Ineligible Tags' | Should -BeNullOrEmpty
        $script:fitAction | Should -Not -BeNullOrEmpty
        (Get-FitMemberships -Rows @($seat.Row) -Upn $script:fitUpn).Actions | Should -Contain $script:fitAction
    }

    It 'route <Route>: an independent recommendation on the same account keeps its saving and its action' -ForEach @(@{ Route = '190' }, @{ Route = '255' }) {
        $extra = New-FitRec -Tag 'INACTIVE_ADDON' -Savings 100
        $seat = Invoke-FitSeat -Route $Route -UsageRow (New-FitUsageRow -Bytes '2199023255552' -Files '9') -ExtraRecs @($extra)
        Assert-FitBlocked -Seat $seat -Sentence $script:fitExcess
        Assert-FitRowSavings -Seat $seat -Expected 100d
        $plan = Get-FitMemberships -Rows @($seat.Row) -Upn $script:fitUpn
        $plan.Actions | Should -Contain $script:fitActions.Actions['INACTIVE_ADDON'].Action
        $plan.Actions | Should -Not -Contain $script:fitAction
    }
}
