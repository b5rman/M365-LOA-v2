# SharedComputerActivation.Tests.ps1 -- audit finding 36: shared computer activation reaches the decisions it belongs to.
#
# Before: the activation report's 'Activated On Shared Computer' column was downloaded and never read. An account that uses Office on a
# shared computer (its individual device counts are zero by design) was booked for a move to Apps for business or Business Standard, which
# have no shared computer activation, and got the never-activated card.
# Now: Build-UserContext keeps a nullable reading of the column, one engine step holds cards 190, 260 and 278 where the right would be
# lost, and 271 stands down. A failed, incomplete or unjoined report keeps the booking and says what was not checked.
#
# Driven from report rows through Build-ReportLookups and Build-UserContext into the ordered scenario set, the CSV row and the
# remediation plan. Synthetic data only.
using module ..\modules\Classes.psm1

BeforeAll {
    $script:saRoot = Split-Path -Parent $PSScriptRoot
    foreach ($name in 'Helpers', 'GraphCollection', 'UserContext', 'ScenarioEngine', 'OutputWriter', 'AssessmentText', 'TargetLicense', 'RemediationEngine') {
        Import-Module "$script:saRoot\modules\$name.psm1" -Force -DisableNameChecking
    }
    $script:saSku = Initialize-SkuData -ScriptRoot $script:saRoot -WarningAction SilentlyContinue 6> $null
    $script:saScenarios = @(Import-Scenarios -Path (Join-Path $script:saRoot 'scenarios'))
    $script:saActions = Import-RemediationActions -Path (Join-Path $script:saRoot 'remediation\RemediationActions.json')
    $script:saUpn = 'user@contoso.com'
    $script:saOther = 'colleague@contoso.com'
    $script:saTokens = @('SignInData', 'ActivityData', 'ActivationsData', 'CopilotData', 'M365AppUsageData', 'EmailAppUsageData', 'TeamsDeviceData')
    # One Intune app protection policy, completely read, that reaches the account.
    $script:saMam = @{ Family = 'IntuneAppProtection'; Loaded = $true; Complete = $true; FailureReason = ''; PolicyCount = 1; ScopeComplete = $true; UnresolvedAllExcept = @(); AllUsersPolicyExclusions = @() }
    foreach ($key in 'CoveredUpns', 'PossiblyCoveredUpns', 'UnresolvedUpns') { $script:saMam[$key] = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase) }
    [void]$script:saMam.CoveredUpns.Add($script:saUpn)
    $script:saDisclosure = 'Shared computer activation could not be checked for this account'

    # One activation report row. -Shared '<absent>' leaves the COLUMN out; '' is a blank cell.
    function script:New-SaRow {
        param($Shared = 'No', [string]$Upn = $script:saUpn, [string]$Product = 'MICROSOFT 365 APPS FOR ENTERPRISE', [int]$Windows = 0)
        $row = [ordered]@{ 'User Principal Name' = $Upn; 'Product Type' = $Product; 'Windows' = "$Windows"; 'Mac' = '0'; 'Windows 10 Mobile' = '0'; 'iOS' = '0'; 'Android' = '0' }
        if ("$Shared" -ne '<absent>') { $row['Activated On Shared Computer'] = $Shared }
        [PSCustomObject]$row
    }

    # The orchestrator's per-user path for one person who uses Word on Windows: report rows -> lookups -> context -> every scenario -> row.
    function script:Invoke-SaSeat {
        param(
            [string]$Skus, [object[]]$Activations = @(), [hashtable]$OffPlans = @{}, [hashtable]$TenantExtra, [string]$WordOnWindows = 'Yes',
            [string[]]$Tags, [object[]]$Stubs = @(), [scriptblock]$Set
        )
        $upn = $script:saUpn
        $reports = @{
            activeUserDetail = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Is Deleted' = 'False' })
            m365AppDetail    = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Windows' = $WordOnWindows; 'Word (Windows)' = $WordOnWindows; 'Word (Web)' = 'Yes' })
            emailActivity    = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Send Count' = '40'; 'Receive Count' = '90'; 'Read Count' = '80'; 'Meeting Created Count' = '1'; 'Meeting Interacted Count' = '2' })
            teamsActivity    = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Private Chat Message Count' = '20'; 'Team Chat Message Count' = '5'; 'Call Count' = '1'; 'Meeting Count' = '2' })
            mailboxUsage     = @([PSCustomObject]@{ 'User Principal Name' = $upn; 'Storage Used (Byte)' = '1073741824'; 'Item Count' = '100' })
            oneDriveUsage    = @([PSCustomObject]@{ 'Owner Principal Name' = $upn; 'Is Deleted' = 'False'; 'Storage Used (Byte)' = '0'; 'File Count' = '0' })
            activations      = @($Activations)
        }
        $lookups = Build-ReportLookups -Reports $reports 6> $null 3> $null
        $held = @($Skus -split ';' | Where-Object { $_ })
        $offMap = @{}; foreach ($key in $OffPlans.Keys) { $offMap[$key] = [System.Collections.Generic.HashSet[string]]::new([string[]]@($OffPlans[$key]), [StringComparer]::OrdinalIgnoreCase) }
        $person = [PSCustomObject]@{ DisplayName = 'Test User'; Department = 'IT'; UserType = 'Member'; AccountEnabled = $true }
        $inv = @{
            LkpUserObj = @{ $upn = $person; $script:saOther = $person }
            UserLicenseMap = @{ $upn = $Skus }; UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $upn = $offMap }
            LkpSignIn = @{ $upn = @{ lastSignInDateTime = [datetime]::UtcNow.AddDays(-2).ToString('o'); lastNonInteractiveSignInDateTime = $null } }; SignInDataLoaded = $true
            LkpMailboxType = @{ $upn = 'UserMailbox' }; LkpLitigationHold = @{}; LkpArchiveStatus = @{ $upn = 'None' }
            LkpAutoExpandingArchive = @{}; LkpForwardingTarget = @{}; LkpDeliverAndForward = @{}
            LkpCloudPcUsageHours = @{}; LkpCloudPcDaysSinceSignIn = @{}; LkpCloudPcNeverSignedIn = @{}; LkpCloudPcStatus = @{}
            HighPrivRoles = [System.Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
            LkpLicAssignment = @{}; SkuIdToPartNumber = @{}; GroupNameCache = @{}; SubscribedSkus = @()
        }
        $ctx = Build-UserContext -UPN $upn -Lookups $lookups -SkuInventoryData $inv `
            -EntraData @{ AdminRoles = @{}; AdminRolesLoaded = $true; AdminRolesComplete = $true; PimEligibleRoles = $null; PimActiveRoles = $null; CaDataLoaded = $true } `
            -ExoData @{ MdoCoverageByUpn = @{}; MdoPolicyDomains = @{}; MdoAllTenantSources = @{} } `
            -SkuData $script:saSku -Thresholds @{ ExchangeLow = 5; ExchangeHigh = 50; TeamsLow = 5; TeamsHigh = 50; OneDriveLow = 3; OneDriveHigh = 30; SharePointLow = 3; SharePointHigh = 30; InactiveSignInDays = 90 }
        $ctx.CaPolicies = ''; $ctx.RiskPolicies = ''; $ctx.MdoPolicyCoverage = ''
        $ctx.LastLicenseChange = [datetime]::UtcNow.AddDays(-200).ToString('o')
        if ($Set) { & $Set $ctx }
        $ctx.AvdEvidence = 'Not set up'   # what the orchestrator writes for the tenant below: no Azure Virtual Desktop app
        $tenant = @{
            AvdEvidence = @{ Loaded = $true; AppPresent = $false }; SkuData = $script:saSku; Lookups = $lookups
            AvailableData = $script:saTokens
            ReportPeriod = 'D90'; InactiveSignInDays = 30; MdoCoverageChecked = $true; ManagedDevicesLoaded = $true; CaDataLoaded = $true
            TenantFamily = 'Business'; BusinessFamilyConsumed = 10; BusinessFamilyProvisioned = 10; AppsEntToBizEligible = $true
            UserDisabledPlansMap = @{}; UserLicenseOffTokensMap = @{ $upn = $offMap }; ExoConnected = $true; ExoDataPopulated = $true
            IncludeAssessmentText = $true
            ComplianceData = @{ Loaded = $true; DlpPoliciesLoaded = $true; DlpReadState = 'Complete'; DlpPolicies = @(); DlpPolicyCount = 0; DlpUserScope = @{}; DlpSenderGroups = @{}
                                DlpIdentityUpns = [System.Collections.Generic.HashSet[string]]::new([string[]]@($upn), [StringComparer]::OrdinalIgnoreCase) }
        }
        if ($TenantExtra) { foreach ($key in $TenantExtra.Keys) { $tenant[$key] = $TenantExtra[$key] } }
        # -Tags names cards: APPS_ARBITRAGE is written by the scenario whose own tag is ARBITRAGE. The silent stub keeps the list from being empty.
        $wanted = @($Tags | ForEach-Object { if ($_ -eq 'APPS_ARBITRAGE') { 'ARBITRAGE' } else { $_ } })
        $run = if ($Tags) { @($script:saScenarios | Where-Object { $_.Tag -in $wanted }) } else { $script:saScenarios }
        $silent = @{ Tag = 'STUB_SILENT'; Category = 'Stub'; Tier = 2; Confidence = 'Medium'; Priority = 999; DependsOn = @(); Evaluate = { param($ctx, $priorResults, $tenant) $null } }
        $recs = @(Invoke-Scenarios -Scenarios (@($run) + @($Stubs | Where-Object { $_ }) + @($silent)) -Context $ctx -TenantContext $tenant)
        $row = Build-UserRow -Context $ctx -Recommendations ([Recommendation[]]$recs) -PrimaryCategory (Get-PrimaryCategory -Results ([Recommendation[]]$recs)) -SkuInventoryData $inv
        $csv = @(@($row) | ConvertTo-Csv -NoTypeInformation | ConvertFrom-Csv)
        @{ Ctx = $ctx; Recs = $recs; Row = $row; Csv = $csv[0]; Tenant = $tenant }
    }
    function script:Get-SaCard($Seat, [string]$Tag) { @($Seat.Recs | Where-Object { $_.Tag -eq $Tag }) }
    function script:Get-SaRowSavings($Seat) {
        $value = $Seat.Row.'Estimated Annual Savings (EUR)'
        $value | Should -BeOfType ([decimal])
        $value
    }
    function script:Assert-SaBooked($Card, $Amount) {
        $Card.Count | Should -Be 1
        $Card[0].Savings | Should -BeOfType ([decimal])
        [Math]::Round($Card[0].Savings, 2) | Should -Be $Amount
        $Card[0].Metadata['RemediationIneligible'] | Should -Not -BeTrue
        $Card[0].Metadata.ContainsKey('SharedActivationBlockedSkus') | Should -BeFalse
    }
    function script:Assert-SaHeld($Card, [string]$Amount, [string]$Source, [string]$Target) {
        $Card.Count | Should -Be 1
        $rec = $Card[0]
        $rec.Savings | Should -BeOfType ([decimal])
        $rec.Savings | Should -Be 0d
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -BeExactly 'Review'
        $rec.Metadata['RemediationIneligible'] | Should -BeTrue
        $rec.Metadata.ContainsKey('FlaggedSkus') | Should -BeFalse -Because 'a card at zero claims no license'
        @($rec.Metadata['SharedActivationBlockedSkus']).Count | Should -Be 1
        $rec.Text | Should -BeLikeExactly "*$Source includes shared computer activation; $Target does not, and no other license on this account is shown to keep it.*"
        $rec.Text | Should -Match "would otherwise save about .$([regex]::Escape($Amount))/yr -- shown for comparison only and not booked here"
        $rec.Text | Should -Not -Match 'Potential (annual )?savings|\bsaves\b|NOTE: keep'
    }
    # A one-account export through the remediation plan: the packages that hold the account.
    function script:Get-SaPackages($Seat) {
        $plan = Build-RemediationPlan -UserRows @($Seat.Csv) -ActionData $script:saActions -Config @{ HourlyRateEUR = [decimal]125 } -SkuData $script:saSku
        @(@($plan.Phases | ForEach-Object { $_.Packages }) + @($plan.ComplianceLane) | Where-Object { $_ -and @($_.Users | Where-Object { $_.UPN -eq $script:saUpn }).Count -gt 0 })
    }
    # A booked card that takes a license, to put behind the card under test.
    function script:New-SaTaker([string]$Sku, [int]$Priority = 300) {
        $body = [scriptblock]::Create("param(`$ctx, `$priorResults, `$tenant) `$r = [Recommendation]::new(); `$r.Tag = 'STUB_TAKER'; `$r.Savings = 10; `$r.Tier = 2; `$r.Confidence = 'Medium'; `$r.Text = 'Stub.'; `$r.Metadata['FlaggedSkus'] = [string[]]@('$Sku'); `$r")
        @{ Tag = 'STUB_TAKER'; Category = 'Stub'; Tier = 2; Confidence = 'Medium'; Priority = $Priority; DependsOn = @(); Evaluate = $body }
    }
    $script:saProject = 'PROJECT ONLINE DESKTOP CLIENT'
}

Describe 'Finding 36 -- one cell of the shared computer column reads Yes, No or nothing' {
    It 'reads <Label> as <Expected>' -ForEach @(
        @{ Label = 'Yes'; Value = 'Yes'; Expected = $true }, @{ Label = 'True'; Value = 'True'; Expected = $true }, @{ Label = 'a Boolean true'; Value = $true; Expected = $true }
        @{ Label = 'No'; Value = 'No'; Expected = $false }, @{ Label = 'False'; Value = 'False'; Expected = $false }, @{ Label = 'a Boolean false'; Value = $false; Expected = $false }
        @{ Label = 'padded lower case'; Value = ' yes '; Expected = $true }, @{ Label = 'upper case'; Value = 'NO'; Expected = $false }
    ) {
        $read = ConvertTo-LoaYesNo $Value
        $read | Should -BeOfType ([bool])
        $read | Should -Be $Expected
    }
    It 'reads <Label> as nothing' -ForEach @(
        @{ Label = 'null'; Value = $null }, @{ Label = 'a blank'; Value = '' }, @{ Label = 'spaces'; Value = '  ' }, @{ Label = 'n/a'; Value = 'n/a' }, @{ Label = 'one'; Value = '1' }, @{ Label = 'the number 0'; Value = 0 }
    ) {
        $null -eq (ConvertTo-LoaYesNo $Value) | Should -BeTrue
    }
}

Describe 'Finding 36 -- Build-UserContext keeps the shared computer reading as measured' {
    It 'a new context measures nothing' {
        $ctx = [UserContext]::new()
        $null -eq $ctx.SharedComputerActivated | Should -BeTrue
        $ctx.SharedActivationUnreadable | Should -BeFalse
    }
    It 'reads <Name>, in both row orders' -ForEach @(
        @{ Name = 'Yes beside No as Yes'; Cells = @('Yes', 'No'); Expected = $true; Unreadable = $false }
        @{ Name = 'Yes beside a blank as Yes'; Cells = @('Yes', ''); Expected = $true; Unreadable = $false }
        @{ Name = 'No beside No as No'; Cells = @('No', 'No'); Expected = $false; Unreadable = $false }
        @{ Name = 'No beside a blank as unknown for the account'; Cells = @('No', ''); Expected = $null; Unreadable = $true }
        @{ Name = 'No beside an invalid value as unknown for the account'; Cells = @('False', 'maybe'); Expected = $null; Unreadable = $true }
        @{ Name = 'a Boolean Yes beside the text No as Yes'; Cells = @($true, 'No'); Expected = $true; Unreadable = $false }
        @{ Name = 'the text False twice as No'; Cells = @('False', 'False'); Expected = $false; Unreadable = $false }
    ) {
        $rows = @((script:New-SaRow $Cells[0]), (script:New-SaRow $Cells[1] -Product $script:saProject))
        foreach ($order in @($rows[0], $rows[1]), @($rows[1], $rows[0])) {
            $ctx = (script:Invoke-SaSeat -Skus 'SPB' -Activations $order -Tags 'NONE').Ctx
            if ($null -eq $Expected) { $null -eq $ctx.SharedComputerActivated | Should -BeTrue }
            else { $ctx.SharedComputerActivated | Should -BeOfType ([bool]); $ctx.SharedComputerActivated | Should -Be $Expected }
            $ctx.SharedActivationUnreadable | Should -Be $Unreadable
            $ctx.ActivatedPlatforms | Should -BeExactly ''
            $ctx.ActivatedProducts | Should -BeExactly "MICROSOFT 365 APPS FOR ENTERPRISE; $script:saProject"
        }
    }
    It 'keeps the platforms beside a shared activation' {
        $ctx = (script:Invoke-SaSeat -Skus 'SPB' -Activations @((script:New-SaRow 'Yes' -Windows 2)) -Tags 'NONE').Ctx
        $ctx.ActivatedPlatforms | Should -BeExactly 'Windows'
        $ctx.SharedComputerActivated | Should -BeTrue
    }
    It 'reads an account without a row in a complete report as No' {
        $ctx = (script:Invoke-SaSeat -Skus 'SPB' -Activations @((script:New-SaRow 'Yes' -Upn $script:saOther)) -Tags 'NONE').Ctx
        $ctx.SharedComputerActivated | Should -BeOfType ([bool])
        $ctx.SharedComputerActivated | Should -BeFalse
        $ctx.SharedActivationUnreadable | Should -BeFalse
    }
    It 'measures nothing where <Name>' -ForEach @(
        @{ Name = 'the report failed or is empty'; Rows = { @() } }
        @{ Name = 'the column is missing on the row of the account'; Rows = { @(script:New-SaRow '<absent>') } }
        @{ Name = 'the column is missing and the account has no row'; Rows = { @(script:New-SaRow '<absent>' -Upn $script:saOther) } }
        @{ Name = 'every name in the report is concealed'; Rows = { @((script:New-SaRow 'Yes' -Upn 'A1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4'), (script:New-SaRow 'No' -Upn 'B1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4')) } }
        @{ Name = 'one row matches no account'; Rows = { @((script:New-SaRow 'No' -Upn $script:saOther), (script:New-SaRow 'Yes' -Upn 'renamed@contoso.com')) } }
        @{ Name = 'one row has no name'; Rows = { @((script:New-SaRow 'No' -Upn $script:saOther), (script:New-SaRow 'Yes' -Upn '')) } }
    ) {
        $ctx = (script:Invoke-SaSeat -Skus 'SPB' -Activations @(& $Rows) -Tags 'NONE').Ctx
        $null -eq $ctx.SharedComputerActivated | Should -BeTrue
        $ctx.SharedActivationUnreadable | Should -BeFalse -Because 'no cell of this account was read, so nothing about it is unreadable'
    }
    It 'still reads the row of an account that is there, beside rows that match nobody' {
        $ctx = (script:Invoke-SaSeat -Skus 'SPB' -Activations @((script:New-SaRow 'No'), (script:New-SaRow 'Yes' -Upn 'renamed@contoso.com')) -Tags 'NONE').Ctx
        $ctx.SharedComputerActivated | Should -BeOfType ([bool])
        $ctx.SharedComputerActivated | Should -BeFalse
    }
}

Describe 'Finding 36 -- cards 190, 260 and 278 where the move loses shared computer activation' {
    BeforeDiscovery {
        $script:saMoves = @(
            @{ Card = '190'; Tag = 'APPS_ARBITRAGE'; Skus = 'OFFICESUBSCRIPTION'; Amount = 55.44d; Text = '55.44'; Source = 'Microsoft 365 Apps for Enterprise'; Target = 'Microsoft 365 Apps for Business' }
            @{ Card = '260'; Tag = 'BIZ_PREMIUM_WASTE'; Skus = 'SPB'; Amount = 76.32d; Text = '76.32'; Source = 'Microsoft 365 Business Premium'; Target = 'Microsoft 365 Business Standard' }
            @{ Card = '278 beside the Kiosk plan'; Tag = 'BUNDLE_OPPORTUNITY'; Skus = 'EXCHANGEDESKLESS;OFFICESUBSCRIPTION'; Amount = 61.92d; Text = '61.92'; Source = 'Microsoft 365 Apps for Enterprise'; Target = 'Microsoft 365 Business Standard' }
            @{ Card = '278 beside Exchange Online Plan 1'; Tag = 'BUNDLE_OPPORTUNITY'; Skus = 'EXCHANGESTANDARD;OFFICESUBSCRIPTION'; Amount = 83.16d; Text = '83.16'; Source = 'Microsoft 365 Apps for Enterprise'; Target = 'Microsoft 365 Business Standard' }
        )
    }
    Context 'card <Card>' -ForEach $script:saMoves {
        BeforeAll {
            # 190 books first on the Apps license; without its seat gate 278 is the card that books it.
            $script:saGate = if ($Tag -eq 'BUNDLE_OPPORTUNITY') { @{ AppsEntToBizEligible = $false } } else { @{} }
        }
        It 'keeps its amount on an explicit No' {
            $seat = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'No') -TenantExtra $script:saGate
            script:Assert-SaBooked (script:Get-SaCard $seat $Tag) $Amount
            (script:Get-SaCard $seat $Tag)[0].Text | Should -Not -Match 'Shared computer activation could not|shown to keep it'
            script:Get-SaRowSavings $seat | Should -Be $Amount
        }
        It 'keeps its amount where a complete report has no row for the account' {
            $seat = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'Yes' -Upn $script:saOther) -TenantExtra $script:saGate
            script:Assert-SaBooked (script:Get-SaCard $seat $Tag) $Amount
            (script:Get-SaCard $seat $Tag)[0].Text | Should -Not -Match $script:saDisclosure
        }
        It 'books nothing on Yes with zero individual activations, whatever the row order, and enters no package' {
            $yes = script:New-SaRow 'Yes'; $no = script:New-SaRow 'No' -Product $script:saProject
            foreach ($order in @($yes, $no), @($no, $yes)) {
                $seat = script:Invoke-SaSeat -Skus $Skus -Activations $order -TenantExtra $script:saGate
                script:Assert-SaHeld (script:Get-SaCard $seat $Tag) $Text $Source $Target
                (script:Get-SaCard $seat $Tag)[0].Text | Should -Match 'The activation report shows shared computer activation for this account\.'
                script:Get-SaRowSavings $seat | Should -Be 0d
                @($seat.Csv.'Remediation Ineligible Tags' -split '\s*;\s*') | Should -Contain $Tag
                @(script:Get-SaPackages $seat | Where-Object { $_.Tags -contains $Tag }).Count | Should -Be 0
            }
        }
        It 'files the held card alone in no package at all' {
            $seat = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'Yes') -TenantExtra $script:saGate -Tags $Tag
            $seat.Recs.Count | Should -Be 1
            @(script:Get-SaPackages $seat | ForEach-Object { $_.Action }) | Should -BeNullOrEmpty
            $open = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'No') -TenantExtra $script:saGate -Tags $Tag
            @(script:Get-SaPackages $open).Count | Should -BeGreaterThan 0 -Because 'non-vacuity: the booked card does enter a package'
        }
        It 'asks for a check, at zero, where the value of this account is <Label>' -ForEach @(@{ Label = 'blank'; Cell = '' }, @{ Label = 'invalid'; Cell = 'unknown' }) {
            $seat = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow $Cell) -TenantExtra $script:saGate
            script:Assert-SaHeld (script:Get-SaCard $seat $Tag) $Text $Source $Target
            (script:Get-SaCard $seat $Tag)[0].Text | Should -Match 'At least one row of this account in the activation report has no readable shared computer activation value\. .*Verify whether this user works on a shared computer'
            (script:Get-SaCard $seat $Tag)[0].Text | Should -Not -Match 'report shows shared computer activation'
        }
        It 'keeps its amount and says so where <Label>' -ForEach @(
            @{ Label = 'the report failed'; Rows = { @() }; Failed = $true }
            @{ Label = 'the report is empty'; Rows = { @() } }
            @{ Label = 'the column is missing'; Rows = { @(script:New-SaRow '<absent>') } }
            @{ Label = 'every name is concealed'; Rows = { @(script:New-SaRow 'Yes' -Upn 'A1B2C3D4E5F6A1B2C3D4E5F6A1B2C3D4') } }
            @{ Label = 'the account has no row and another row matches nobody'; Rows = { @((script:New-SaRow 'No' -Upn $script:saOther), (script:New-SaRow 'Yes' -Upn 'renamed@contoso.com')) } }
        ) {
            # A failed download also withdraws the token, which a card that depended on it would not survive.
            $extra = $script:saGate.Clone()
            if ($Failed) { $extra.AvailableData = @($script:saTokens | Where-Object { $_ -ne 'ActivationsData' }) }
            $seat = script:Invoke-SaSeat -Skus $Skus -Activations @(& $Rows) -TenantExtra $extra
            $card = script:Get-SaCard $seat $Tag
            script:Assert-SaBooked $card $Amount
            $card[0].Text | Should -BeLikeExactly "*$script:saDisclosure, and $Target does not include it.*"
            script:Get-SaRowSavings $seat | Should -Be $Amount
        }
    }

    It 'holds 190 and then 278 on one account, so the released bundle does not book the same license' {
        $yes = script:Invoke-SaSeat -Skus 'EXCHANGESTANDARD;OFFICESUBSCRIPTION' -Activations @(script:New-SaRow 'Yes')
        script:Assert-SaHeld (script:Get-SaCard $yes 'APPS_ARBITRAGE') '55.44' 'Microsoft 365 Apps for Enterprise' 'Microsoft 365 Apps for Business'
        script:Assert-SaHeld (script:Get-SaCard $yes 'BUNDLE_OPPORTUNITY') '83.16' 'Microsoft 365 Apps for Enterprise' 'Microsoft 365 Business Standard'
        script:Get-SaRowSavings $yes | Should -Be 0d
        $no = script:Invoke-SaSeat -Skus 'EXCHANGESTANDARD;OFFICESUBSCRIPTION' -Activations @(script:New-SaRow 'No')
        script:Assert-SaBooked (script:Get-SaCard $no 'APPS_ARBITRAGE') 55.44d
        (script:Get-SaCard $no 'BUNDLE_OPPORTUNITY').Count | Should -Be 0
    }
    It 'holds 260 on the edition without Teams against its own target' {
        $seat = script:Invoke-SaSeat -Skus 'Microsoft_365_Business_Premium_(no_Teams)' -Activations @(script:New-SaRow 'Yes')
        $card = script:Get-SaCard $seat 'BIZ_PREMIUM_WASTE'
        $card[0].Savings | Should -Be 0d
        $card[0].Text | Should -Match 'includes shared computer activation; [^.]*Business Standard[^.]*no Teams[^.]* does not'
        $card[0].Text | Should -Match 'save about .65\.40/yr'
    }
    It 'asks nothing of 278 where the bundled license is Apps for business' {
        $seat = script:Invoke-SaSeat -Skus 'EXCHANGESTANDARD;O365_BUSINESS' -Activations @(script:New-SaRow 'Yes')
        $card = script:Get-SaCard $seat 'BUNDLE_OPPORTUNITY'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -BeGreaterThan 0
        $card[0].Text | Should -Not -Match 'shared computer activation;'
    }
    It 'leaves the Defender Suite card of 260 as it is beside the held downgrade' {
        $seat = script:Invoke-SaSeat -Skus 'SPB;M365_DEFENDER_SUITE_BUSINESS' -Activations @(script:New-SaRow 'Yes') -Tags 'BIZ_PREMIUM_WASTE'
        $cards = script:Get-SaCard $seat 'BIZ_PREMIUM_WASTE'
        $cards.Count | Should -Be 2
        @($cards | Where-Object { $_.Metadata.ContainsKey('SharedActivationBlockedSkus') }).Count | Should -Be 1
        @($cards | Where-Object { $_.Text -match 'Defender Suite adds' -and -not $_.Metadata.ContainsKey('RemediationIneligible') }).Count | Should -Be 1
        # The package under this tag IS the move that is held: the add-on card beside it does not bring the account in.
        @($seat.Csv.'Remediation Ineligible Tags' -split '; ') | Should -Contain 'BIZ_PREMIUM_WASTE'
        @(script:Get-SaPackages $seat | Where-Object { $_.Action -eq 'Downgrade Business Premium to Standard' }).Count | Should -Be 0
        $clear = script:Invoke-SaSeat -Skus 'SPB;M365_DEFENDER_SUITE_BUSINESS' -Activations @(script:New-SaRow 'No') -Tags 'BIZ_PREMIUM_WASTE'
        @(script:Get-SaPackages $clear | Where-Object { $_.Action -eq 'Downgrade Business Premium to Standard' }).Count | Should -Be 1
    }
    It 'says what the comparison amount of 260 allows for, where Defender coverage was not checked' {
        $extra = @{ MdoCoverageChecked = $false }
        $held = (script:Get-SaCard (script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'Yes') -TenantExtra $extra -Tags 'BIZ_PREMIUM_WASTE') 'BIZ_PREMIUM_WASTE')[0]
        $open = (script:Get-SaCard (script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'No') -TenantExtra $extra -Tags 'BIZ_PREMIUM_WASTE') 'BIZ_PREMIUM_WASTE')[0]
        [Math]::Round($open.Savings, 2) | Should -Be '55.56'
        $held.Savings | Should -Be 0d
        $held.Text | Should -Match 'the MDO P1 replacement cost .* has been netted out as a precaution .*would otherwise save about \u20AC55\.56/yr -- shown for comparison only'
    }
    It 'keeps that explanation where the Azure Virtual Desktop hold comes first' {
        $extra = @{ MdoCoverageChecked = $false; AvdEvidence = @{ Loaded = $false } }
        $held = (script:Get-SaCard (script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'Yes') -TenantExtra $extra -Tags 'BIZ_PREMIUM_WASTE') 'BIZ_PREMIUM_WASTE')[0]
        $held.Savings | Should -Be 0d
        $held.Metadata.ContainsKey('AvdRightsBlockedSkus') | Should -BeTrue
        $held.Metadata.ContainsKey('SharedActivationBlockedSkus') | Should -BeTrue
        $held.Text | Should -Match 'has been netted out as a precaution .*would otherwise save about \u20AC55\.56/yr -- shown for comparison only'
        [regex]::Matches($held.Text, 'netted out as a precaution').Count | Should -Be 1
    }
    It 'keeps the Intune Plan 1 cost in the explanation where the amount allows for it' {
        $prices = $script:saSku.MonthlyPrices; $price = $prices['INTUNE_A']; $price | Should -BeGreaterThan 0
        try {
            $prices['INTUNE_A'] = [decimal]1
            $extra = @{ IntuneAppProtection = $script:saMam }
            $open = (script:Get-SaCard (script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'No') -TenantExtra $extra -Tags 'BIZ_PREMIUM_WASTE') 'BIZ_PREMIUM_WASTE')[0]
            $held = (script:Get-SaCard (script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'Yes') -TenantExtra $extra -Tags 'BIZ_PREMIUM_WASTE') 'BIZ_PREMIUM_WASTE')[0]
        } finally { $prices['INTUNE_A'] = $price }
        [Math]::Round($open.Savings, 2) | Should -Be '64.32'
        $held.Savings | Should -Be 0d
        $held.Text | Should -Match 'Intune Plan 1.*would otherwise save about \u20AC64\.32/yr -- shown for comparison only'
    }
    It 'asks the question on 260 where the edition without Teams has no Business Standard price: <Shared>' -ForEach @(@{ Shared = 'Yes'; Asked = $true }, @{ Shared = ''; Asked = $true }, @{ Shared = 'No'; Asked = $false }) {
        $prices = $script:saSku.MonthlyPrices; $target = 'MICROSOFT_365_BUSINESS_STANDARD_NO_TEAMS'; $price = $prices[$target]; $price | Should -BeGreaterThan 0
        try {
            $prices[$target] = [decimal]0
            $card = script:Get-SaCard (script:Invoke-SaSeat -Skus 'Microsoft_365_Business_Premium_(no_Teams)' -Activations @(script:New-SaRow $Shared) -Tags 'BIZ_PREMIUM_WASTE') 'BIZ_PREMIUM_WASTE'
        } finally { $prices[$target] = $price }
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0d
        $card[0].Text | Should -Match 'A downgrade to .* may be worth considering' -Because 'this is the card without a price'
        ($card[0].Text -match 'includes shared computer activation; Microsoft 365 Business Standard[^;]* does not') | Should -Be $Asked
        [bool]$card[0].Metadata['RemediationIneligible'] | Should -Be $Asked
    }
    It 'keeps a Tier 1 card that books nothing out of the annual cost' {
        # No card has this shape today. The row builder reads a Tier 1 zero as the whole annual cost.
        $rec = [Recommendation]::new(); $rec.Tag = 'BUNDLE_OPPORTUNITY'; $rec.Tier = 1; $rec.Confidence = 'High'; $rec.Text = 'A move without a figure.'
        $rec.Metadata['SharedActivationMove'] = @{ Source = 'OFFICESUBSCRIPTION'; Target = 'O365_BUSINESS_PREMIUM' }
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION' -Activations @(script:New-SaRow 'Yes') -Tags 'BUNDLE_OPPORTUNITY'
        Set-LoaSharedActivationHold -Rec $rec -Ctx $seat.Ctx -Tenant $seat.Tenant -PriorResults @{}
        $rec.Tier | Should -Be 2
        $rec.Confidence | Should -BeExactly 'Review'
    }
    It 'adds the question to a card that already books nothing but still quotes the amount' {
        $seat = script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'Yes') -TenantExtra @{ ExoConnected = $false; ExoDataPopulated = $false } -Tags 'BIZ_PREMIUM_WASTE' -Set { param($c) $c.MissingDataSources = @('EXOConfig'); $c.MailboxType = '' }
        $card = script:Get-SaCard $seat 'BIZ_PREMIUM_WASTE'
        $card[0].Savings | Should -Be 0d
        $card[0].Text | Should -Match 'Once the hold and archive state is confirmed clear.*includes shared computer activation; Microsoft 365 Business Standard does not'
        $card[0].Metadata['RemediationIneligible'] | Should -BeTrue
        $clear = script:Invoke-SaSeat -Skus 'SPB' -Activations @(script:New-SaRow 'No') -TenantExtra @{ ExoConnected = $false; ExoDataPopulated = $false } -Tags 'BIZ_PREMIUM_WASTE' -Set { param($c) $c.MissingDataSources = @('EXOConfig'); $c.MailboxType = '' }
        (script:Get-SaCard $clear 'BIZ_PREMIUM_WASTE')[0].Text | Should -Not -Match 'shared computer activation'
    }
}

Describe 'Finding 36 -- another license that keeps shared computer activation releases the move' {
    It 'books 190 beside Business Premium and names it, for a <Label> value' -ForEach @(@{ Label = 'Yes'; Cell = 'Yes' }, @{ Label = 'blank'; Cell = '' }) {
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB' -Activations @(script:New-SaRow $Cell) -Tags 'ARBITRAGE'
        $card = script:Get-SaCard $seat 'APPS_ARBITRAGE'
        script:Assert-SaBooked $card 55.44d
        $card[0].Metadata['SharedActivationKeeperSku'] | Should -Be 'SPB'
        $card[0].Text | Should -Match 'NOTE: keep Microsoft 365 Business Premium -- it keeps shared computer activation for this user\. Potential savings: '
    }
    It 'holds 260 once 190 has taken the Apps license, so one license is not counted on twice' {
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB' -Activations @(script:New-SaRow 'Yes') -Tags 'ARBITRAGE', 'BIZ_PREMIUM_WASTE'
        script:Assert-SaBooked (script:Get-SaCard $seat 'APPS_ARBITRAGE') 55.44d
        script:Assert-SaHeld (script:Get-SaCard $seat 'BIZ_PREMIUM_WASTE') '76.32' 'Microsoft 365 Business Premium' 'Microsoft 365 Business Standard'
    }
    It 'holds 190 after all where a later card takes the license it relied on' {
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB' -Activations @(script:New-SaRow 'Yes') -Tags 'ARBITRAGE' -Stubs @(script:New-SaTaker 'SPB')
        script:Assert-SaHeld (script:Get-SaCard $seat 'APPS_ARBITRAGE') '55.44' 'Microsoft 365 Apps for Enterprise' 'Microsoft 365 Apps for Business'
        (script:Get-SaCard $seat 'APPS_ARBITRAGE')[0].Metadata.ContainsKey('SharedActivationKeeperSku') | Should -BeFalse
    }
    It 'names the next license where a later card takes the first' {
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB;Microsoft_365_Business_Premium_(no_Teams)' -Activations @(script:New-SaRow 'Yes') -Tags 'ARBITRAGE' -Stubs @(script:New-SaTaker 'SPB')
        $card = script:Get-SaCard $seat 'APPS_ARBITRAGE'
        script:Assert-SaBooked $card 55.44d
        $card[0].Metadata['SharedActivationKeeperSku'] | Should -Be 'Microsoft_365_Business_Premium_(no_Teams)'
        [regex]::Matches($card[0].Text, 'NOTE: keep').Count | Should -Be 1
        $card[0].Text | Should -Match 'NOTE: keep [^.]*no Teams'
    }
    It 'adds the disclosure where a later card takes the license and the report was not read' {
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB' -Tags 'ARBITRAGE' -Stubs @(script:New-SaTaker 'SPB')
        $card = script:Get-SaCard $seat 'APPS_ARBITRAGE'
        script:Assert-SaBooked $card 55.44d
        $card[0].Text | Should -Match $script:saDisclosure
        $kept = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB' -Tags 'ARBITRAGE'
        (script:Get-SaCard $kept 'APPS_ARBITRAGE')[0].Text | Should -Not -Match $script:saDisclosure -Because 'the right stays whatever the report would have said'
    }
    It 'answers <Expected> for <Name>' -ForEach @(
        @{ Name = 'Office 365 E3'; Sku = 'ENTERPRISEPACK'; Off = @(); Expected = $true }
        @{ Name = 'Microsoft 365 E5 without Teams'; Sku = 'Microsoft_365_E5_(no_Teams)'; Off = @(); Expected = $true }
        @{ Name = 'Business Premium'; Sku = 'SPB'; Off = @(); Expected = $true }
        @{ Name = 'Apps for enterprise for faculty'; Sku = 'OFFICESUBSCRIPTION_FACULTY'; Off = @(); Expected = $true }
        @{ Name = 'Office 365 E3 with its Office plan off'; Sku = 'ENTERPRISEPACK'; Off = @('OFFICESUBSCRIPTION'); Expected = $false }
        @{ Name = 'Business Premium with its Office plan off'; Sku = 'SPB'; Off = @('OFFICE_BUSINESS'); Expected = $false }
        @{ Name = 'Office 365 E3 with another plan off'; Sku = 'ENTERPRISEPACK'; Off = @('SWAY'); Expected = $true }
        @{ Name = 'Business Standard'; Sku = 'O365_BUSINESS_PREMIUM'; Off = @(); Expected = $false }
        @{ Name = 'Apps for business'; Sku = 'O365_BUSINESS'; Off = @(); Expected = $false }
        @{ Name = 'a device license'; Sku = 'OFFICE_PROPLUS_DEVICE1'; Off = @(); Expected = $false }
        @{ Name = 'Visio Plan 2'; Sku = 'VISIOCLIENT'; Off = @(); Expected = $false }
        @{ Name = 'an unattended Microsoft 365 E3'; Sku = 'Microsoft_365_E3_EEA_(no_Teams)_Unattended_License'; Off = @(); Expected = $false }
        @{ Name = 'an unattended RPA license'; Sku = 'SPE_E3_RPA1'; Off = @(); Expected = $false }
        @{ Name = 'an unknown part number'; Sku = 'ZZ_NOT_A_LICENSE'; Off = @(); Expected = $false }
    ) {
        $offPlans = @{}; if ($Off.Count) { $offPlans[$Sku] = $Off }
        $ctx = @{ UPN = $script:saUpn; SkuList = [string[]]@('OFFICESUBSCRIPTION', $Sku) }
        $keeper = Get-LoaSharedActivationSurvivor -Ctx $ctx -Tenant @{ SkuData = $script:saSku; UserLicenseOffTokensMap = @{ $script:saUpn = $offPlans } } -PriorResults @{} -RemovedSku 'OFFICESUBSCRIPTION'
        $keeper | Should -Be $(if ($Expected) { $Sku } else { $null })
    }
    It 'verifies no license where <Name>' -ForEach @(
        @{ Name = 'the tenant has no switched-off plan map'; NoMap = $true; Prior = $null }
        @{ Name = 'an earlier card booked without naming its license'; NoMap = $false; Prior = 'Unnamed' }
        @{ Name = 'an earlier card took the license'; NoMap = $false; Prior = 'Named' }
    ) {
        $tenant = @{ SkuData = $script:saSku }; if (-not $NoMap) { $tenant.UserLicenseOffTokensMap = @{} }
        $earlier = @{}
        if ($Prior) {
            $rec = [Recommendation]::new(); $rec.Tag = 'LEGACY_SERVICE'; $rec.Savings = 10
            if ($Prior -eq 'Named') { $rec.Metadata['FlaggedSkus'] = [string[]]@('SPB') }
            $earlier['LEGACY_SERVICE'] = @($rec)
        }
        $ctx = @{ UPN = $script:saUpn; SkuList = [string[]]@('OFFICESUBSCRIPTION', 'SPB') }
        Get-LoaSharedActivationSurvivor -Ctx $ctx -Tenant $tenant -PriorResults $earlier -RemovedSku 'OFFICESUBSCRIPTION' | Should -BeNullOrEmpty
        if ($Prior) {
            $rec.Savings = 0
            Get-LoaSharedActivationSurvivor -Ctx $ctx -Tenant $tenant -PriorResults $earlier -RemovedSku 'OFFICESUBSCRIPTION' | Should -Be 'SPB' -Because 'a card at zero takes nothing'
        }
    }
}

Describe 'Finding 36 -- card 271 and an account that uses Office on a shared computer' {
    It 'writes no card on Yes, with or without Windows app use' -ForEach @(@{ Word = 'Yes' }, @{ Word = 'No' }) {
        $seat = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow 'Yes') -WordOnWindows $Word
        (script:Get-SaCard $seat 'NEVER_ACTIVATED').Count | Should -Be 0
    }
    It 'keeps the card at EUR 0 on a measured No' {
        $seat = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow 'No') -WordOnWindows 'No'
        $card = script:Get-SaCard $seat 'NEVER_ACTIVATED'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0d
        $card[0].Text | Should -Not -Match $script:saDisclosure
    }
    It 'names a shared computer among what is left to verify beside an unused Cloud PC, where it was not checked' {
        $idle = { param($c) $c.UsesWeb = $false; $c.UsesMobile = $false; $c.CpcNeverSignedIn = $true }
        $asked = 'verify shared computer use, and Citrix or web/mobile usage'
        foreach ($case in @{ Row = script:New-SaRow '<absent>'; Text = $asked }, @{ Row = script:New-SaRow ''; Text = $asked }, @{ Row = script:New-SaRow 'No'; Text = 'verify only Citrix or web/mobile usage' }) {
            $seat = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM;CPC_B_2C_8RAM_128GB' -Activations @($case.Row) -WordOnWindows 'No' -TenantExtra @{ CloudPcUsageLoaded = $true } -Tags 'NEVER_ACTIVATED' -Set $idle
            $card = script:Get-SaCard $seat 'NEVER_ACTIVATED'
            $card.Count | Should -Be 1
            $card[0].Text | Should -BeLikeExactly "*$($case.Text) outside the report window*"
        }
    }
    It 'needs the activation report: a failed download writes no card, an empty report does' {
        foreach ($case in @{ Tokens = $script:saTokens; Cards = 1 }, @{ Tokens = @($script:saTokens | Where-Object { $_ -ne 'ActivationsData' }); Cards = 0 }) {
            $seat = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @() -WordOnWindows 'No' -TenantExtra @{ AvailableData = $case.Tokens }
            (script:Get-SaCard $seat 'NEVER_ACTIVATED').Count | Should -Be $case.Cards
        }
    }
    It 'writes no card on one Windows activation' {
        $seat = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow 'No' -Windows 1) -WordOnWindows 'No'
        (script:Get-SaCard $seat 'NEVER_ACTIVATED').Count | Should -Be 0
    }
    It 'stands down on an unreadable value beside Windows app use, and only there' {
        $used = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow '') -WordOnWindows 'Yes'
        (script:Get-SaCard $used 'NEVER_ACTIVATED').Count | Should -Be 0
        $quiet = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow '') -WordOnWindows 'No'
        $card = script:Get-SaCard $quiet 'NEVER_ACTIVATED'
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match "$($script:saDisclosure)\."
    }
    It 'keeps the card and says so where the report was not complete' {
        $seat = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow '<absent>') -WordOnWindows 'Yes'
        $card = script:Get-SaCard $seat 'NEVER_ACTIVATED'
        $card.Count | Should -Be 1
        $card[0].Text | Should -Match "$($script:saDisclosure)\."
    }
    It 'files the card with the disclosure in the same package as the card without it' {
        $plain = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow 'No') -WordOnWindows 'No' -Tags 'NEVER_ACTIVATED'
        $noted = script:Invoke-SaSeat -Skus 'O365_BUSINESS_PREMIUM' -Activations @(script:New-SaRow '') -WordOnWindows 'No' -Tags 'NEVER_ACTIVATED'
        $want = @(script:Get-SaPackages $plain | ForEach-Object { $_.Action })
        $want.Count | Should -BeGreaterThan 0
        @(script:Get-SaPackages $noted | ForEach-Object { $_.Action }) | Should -Be $want
    }
}

Describe 'Finding 36 -- the short summary and the right-sizing view follow the held card' {
    It 'defers the change of card <Tag> in the short summary' -ForEach @(@{ Tag = 'APPS_ARBITRAGE'; Skus = 'OFFICESUBSCRIPTION' }, @{ Tag = 'BIZ_PREMIUM_WASTE'; Skus = 'SPB' }) {
        $held = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'Yes') -Tags $Tag, 'ARBITRAGE'
        $text = New-LoaAssessmentPresentation -Context $held.Ctx -Row $held.Row -Recommendations $held.Recs
        "$($text.Summary)" | Should -Match 'Defer .*Confirm that the user does not need shared computer activation, or that another license covers it\.'
        $open = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'No') -Tags $Tag, 'ARBITRAGE'
        "$((New-LoaAssessmentPresentation -Context $open.Ctx -Row $open.Row -Recommendations $open.Recs).Summary)" | Should -Not -Match 'shared computer'
    }
    It 'keeps Business Premium in the right-sizing view beside the held card of <Skus>' -ForEach @(@{ Skus = 'SPB' }, @{ Skus = 'SPB;M365_DEFENDER_SUITE_BUSINESS' }) {
        # Web apps only and a 60 GB mailbox: no Frontline card applies, card 260 is the live one and this view would name Business Basic.
        $big = { param($c) $c.MailboxSizeMB = 60000; $c.OneDrive = [PSCustomObject]@{ 'Viewed Or Edited File Count' = '0' }; $c.SharePoint = $c.OneDrive; $c.MissingDataSources = @(); $c.MissingDataSourcesStr = '' }
        $held = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'Yes') -WordOnWindows 'No' -Set $big
        $heldModel = Build-TargetLicenseModel -UserRow $held.Csv -SkuData $script:saSku
        @($heldModel.BlockCodes) | Should -Contain 'SHARED_ACTIVATION'
        $heldModel.TargetTier | Should -Be 'BusinessPremium'
        $held.Csv.'Remediation Ineligible Tags' = ''
        @((Build-TargetLicenseModel -UserRow $held.Csv -SkuData $script:saSku).BlockCodes) | Should -Contain 'SHARED_ACTIVATION' -Because 'the sentence decides, not the tag list'
        $open = script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow 'No') -WordOnWindows 'No' -Set $big
        @($open.Recs | Where-Object { $_.Tag -eq 'BIZ_PREMIUM_WASTE' }).Count | Should -BeGreaterThan 0
        $openModel = Build-TargetLicenseModel -UserRow $open.Csv -SkuData $script:saSku
        @($openModel.BlockCodes) | Should -Not -Contain 'SHARED_ACTIVATION'
        $openModel.TargetTier | Should -Be 'BusinessBasic' -Because 'without the hold this view names a plan without the right'
    }
    It 'names the license to keep in the short summary' {
        $seat = script:Invoke-SaSeat -Skus 'OFFICESUBSCRIPTION;SPB' -Activations @(script:New-SaRow 'Yes') -Tags 'APPS_ARBITRAGE'
        "$((New-LoaAssessmentPresentation -Context $seat.Ctx -Row $seat.Row -Recommendations $seat.Recs).Summary)" | Should -Match 'Keep Microsoft 365 Business Premium, which covers shared computer activation\.'
    }
    It 'says in the short summary of <Tag> what could not be checked' -ForEach @(@{ Tag = 'APPS_ARBITRAGE'; Skus = 'OFFICESUBSCRIPTION' }, @{ Tag = 'BIZ_PREMIUM_WASTE'; Skus = 'SPB' }, @{ Tag = 'NEVER_ACTIVATED'; Skus = 'OFFICESUBSCRIPTION' }) {
        foreach ($case in @{ Row = script:New-SaRow '<absent>'; Said = $true }, @{ Row = script:New-SaRow 'No'; Said = $false }) {
            $seat = script:Invoke-SaSeat -Skus $Skus -Activations @($case.Row) -WordOnWindows 'No' -Tags $Tag
            (script:Get-SaCard $seat $Tag).Count | Should -Be 1
            ("$((New-LoaAssessmentPresentation -Context $seat.Ctx -Row $seat.Row -Recommendations $seat.Recs).Summary)" -match 'shared computer activation') | Should -Be $case.Said
        }
    }
}

# Register item 40. The package of a held move IS that move: a second card of the same tag that books nothing does not bring the account in,
# whichever question holds the move.
Describe 'Finding 36 and register item 40 -- a held move stays out of its package beside an add-on card' {
    It 'keeps the account out of the Business Standard package where <Hold> holds the move' -ForEach @(
        @{ Hold = 'Azure Virtual Desktop'; Stamp = 'AvdRightsBlockedSkus'; Extra = @{ AvdEvidence = @{ Loaded = $false } } }
        @{ Hold = 'Exchange data loss prevention'; Stamp = 'ExchangeDlpBlockedSkus'; Extra = @{ ComplianceData = @{ Loaded = $false } } }
    ) {
        $seat = script:Invoke-SaSeat -Skus 'SPB;M365_DEFENDER_SUITE_BUSINESS' -Activations @(script:New-SaRow 'No') -TenantExtra $Extra -Tags 'BIZ_PREMIUM_WASTE'
        $cards = script:Get-SaCard $seat 'BIZ_PREMIUM_WASTE'
        $cards.Count | Should -Be 2
        @($cards | Where-Object { $_.Metadata.ContainsKey($Stamp) -and $_.Savings -eq 0 }).Count | Should -Be 1
        @($cards | Where-Object { -not $_.Metadata.ContainsKey('RemediationIneligible') }).Count | Should -Be 1 -Because 'the control is an unmarked add-on card'
        @($cards | Where-Object { $_.Metadata.ContainsKey('SharedActivationBlockedSkus') }).Count | Should -Be 0 -Because 'shared computer activation is not what holds it here'
        @($seat.Csv.'Remediation Ineligible Tags' -split '; ') | Should -Contain 'BIZ_PREMIUM_WASTE'
        @(script:Get-SaPackages $seat | Where-Object { $_.Action -eq 'Downgrade Business Premium to Standard' }).Count | Should -Be 0
    }
    It 'keeps a package whose second card books: <Name>' -ForEach @(@{ Name = 'a saving'; Field = 'Savings' }, @{ Name = 'a cost'; Field = 'ComplianceCost' }) {
        $seat = script:Invoke-SaSeat -Skus 'SPB;M365_DEFENDER_SUITE_BUSINESS' -Activations @(script:New-SaRow 'No') -TenantExtra @{ AvdEvidence = @{ Loaded = $false } } -Tags 'BIZ_PREMIUM_WASTE'
        $recs = [Recommendation[]]@($seat.Recs)
        @($recs | Where-Object { -not $_.Metadata.ContainsKey('RemediationIneligible') })[0].$Field = [decimal]12
        $row = Build-UserRow -Context $seat.Ctx -Recommendations $recs -PrimaryCategory (Get-PrimaryCategory -Results $recs) -SkuInventoryData @{}
        @($row.'Remediation Ineligible Tags' -split '; ') | Should -Not -Contain 'BIZ_PREMIUM_WASTE'
    }
}

Describe 'Register item 40 -- card 279 and an account that uses Office on a shared computer' {
    BeforeAll {
        $script:saNoPlan = 'The activation report shows shared computer activation for this account, so no smaller plan is named. Confirm how Office is deployed for this user before any change.'
        $script:saPlan = 'may be worth exploring if no desktop dependency exists.'
        function script:Get-Sa279([string]$Skus = 'OFFICESUBSCRIPTION', $Shared = 'Yes', [hashtable]$Off = @{}) {
            script:Invoke-SaSeat -Skus $Skus -Activations @(script:New-SaRow $Shared) -WordOnWindows 'No' -Tags 'STANDALONE_APPS' -OffPlans $Off
        }
    }
    It 'names no smaller plan where the report says Yes' {
        $card = script:Get-SaCard (script:Get-Sa279) 'STANDALONE_APPS'
        $card.Count | Should -Be 1
        $card[0].Savings | Should -Be 0
        $card[0].Text | Should -BeLikeExactly "*(no desktop app usage detected in the last 90 days). $script:saNoPlan Annual cost: *"
        $card[0].Text | Should -Not -Match 'downgrade|worth exploring'
        $card[0].Metadata['SharedActivationReview'] | Should -BeTrue
    }
    It 'says so in the short summary as well' {
        $read = { param($Seat) "$((New-LoaAssessmentPresentation -Context $Seat.Ctx -Row $Seat.Row -Recommendations $Seat.Recs).Summary)" }
        $text = & $read (script:Get-Sa279)
        $text | Should -BeLike '*The activation report shows shared computer activation. Confirm how Office is deployed before considering a different plan.*'
        $text | Should -Not -BeLike '*Consider a plan without desktop apps*'
        & $read (script:Get-Sa279 -Shared 'No') | Should -BeLike '*Consider a plan without desktop apps*'
    }
    It 'keeps the smaller plan where <Name>' -ForEach @(
        @{ Name = 'the report says No'; Skus = 'OFFICESUBSCRIPTION'; Shared = 'No' }
        @{ Name = 'the report has no such column'; Skus = 'OFFICESUBSCRIPTION'; Shared = '<absent>' }
        @{ Name = 'the license is Apps for business, which has no such right'; Skus = 'O365_BUSINESS'; Shared = 'Yes' }
        @{ Name = 'another license keeps the right'; Skus = 'OFFICESUBSCRIPTION;SPE_E3'; Shared = 'Yes' }
    ) {
        $card = script:Get-SaCard (script:Get-Sa279 -Skus $Skus -Shared $Shared) 'STANDALONE_APPS'
        $card.Count | Should -Be 1
        $card[0].Text | Should -BeLike "*$script:saPlan*"
        $card[0].Text | Should -Not -Match 'no smaller plan is named'
        $card[0].Metadata.ContainsKey('SharedActivationReview') | Should -BeFalse
    }
    It 'names no smaller plan where the other license has its Office apps switched off' {
        $card = script:Get-SaCard (script:Get-Sa279 -Skus 'OFFICESUBSCRIPTION;SPE_E3' -Off @{ SPE_E3 = @('OFFICESUBSCRIPTION') }) 'STANDALONE_APPS'
        $card[0].Text | Should -BeLikeExactly "*$script:saNoPlan*"
    }
}
